import Foundation

final class ExpenseStore {
    let directory: URL
    private let db: SQLiteConnection
    private let queue = DispatchQueue(label: "app.tapbook.store")

    static let migration1Statements: [String] = [
        """
        CREATE TABLE IF NOT EXISTS meta (
          key TEXT PRIMARY KEY,
          value TEXT NOT NULL
        )
        """,
        """
        CREATE TABLE IF NOT EXISTS wallets (
          id TEXT PRIMARY KEY,
          name TEXT NOT NULL,
          emoji TEXT NOT NULL,
          color_hex TEXT NOT NULL,
          sort_order INTEGER NOT NULL,
          is_archived INTEGER NOT NULL DEFAULT 0,
          is_default INTEGER NOT NULL DEFAULT 0,
          budget_amount TEXT,
          created_at REAL NOT NULL
        )
        """,
        """
        CREATE TABLE IF NOT EXISTS categories (
          id TEXT PRIMARY KEY,
          name TEXT NOT NULL,
          emoji TEXT NOT NULL,
          color_hex TEXT NOT NULL,
          sort_order INTEGER NOT NULL,
          created_at REAL NOT NULL
        )
        """,
        """
        CREATE TABLE IF NOT EXISTS transactions (
          id TEXT PRIMARY KEY,
          wallet_id TEXT NOT NULL REFERENCES wallets(id),
          category_id TEXT NOT NULL REFERENCES categories(id),
          amount TEXT NOT NULL,
          is_credit INTEGER NOT NULL DEFAULT 0,
          note TEXT NOT NULL DEFAULT '',
          occurred_at REAL NOT NULL,
          created_at REAL NOT NULL,
          updated_at REAL NOT NULL
        )
        """,
        "CREATE INDEX IF NOT EXISTS idx_tx_occurred ON transactions(occurred_at)",
        "CREATE INDEX IF NOT EXISTS idx_tx_wallet ON transactions(wallet_id)",
        "CREATE INDEX IF NOT EXISTS idx_tx_category ON transactions(category_id)"
    ]

    /// Schema 3 gets TapBook ready for cloud sync. Rows are hidden with `deleted_at` instead of
    /// being removed, wallets and categories get a change time, and every local change is noted in
    /// `sync_outbox` by triggers inside the same SQLite transaction as the change itself. While
    /// `meta.sync.applying` is set (rows arriving from the cloud), the triggers stay quiet.
    /// The triggers delete then insert instead of INSERT OR REPLACE, because an upsert that fires
    /// them would turn the trigger's REPLACE back into ABORT. A change time never moves backwards,
    /// even when this device's clock is behind the one that made the last edit.
    /// Raise `syncTriggerVersion` whenever these statements change, so stores that already have
    /// schema 3 get the new triggers.
    static let syncTriggerVersion = "2"
    static let syncTriggerStatements: [String] = {
        let quiet = "(SELECT value FROM meta WHERE key = 'sync.applying') IS NULL"
        let now = "((julianday('now') - 2440587.5) * 86400.0)"
        var statements: [String] = []
        let tables: [(String, String)] = [
            ("wallets", "NEW.name IS NOT OLD.name OR NEW.emoji IS NOT OLD.emoji OR NEW.color_hex IS NOT OLD.color_hex OR NEW.sort_order IS NOT OLD.sort_order OR NEW.is_archived IS NOT OLD.is_archived OR NEW.is_default IS NOT OLD.is_default OR NEW.budget_amount IS NOT OLD.budget_amount OR NEW.deleted_at IS NOT OLD.deleted_at"),
            ("categories", "NEW.name IS NOT OLD.name OR NEW.emoji IS NOT OLD.emoji OR NEW.color_hex IS NOT OLD.color_hex OR NEW.sort_order IS NOT OLD.sort_order OR NEW.deleted_at IS NOT OLD.deleted_at"),
            ("transactions", "NEW.wallet_id IS NOT OLD.wallet_id OR NEW.category_id IS NOT OLD.category_id OR NEW.amount IS NOT OLD.amount OR NEW.is_credit IS NOT OLD.is_credit OR NEW.note IS NOT OLD.note OR NEW.occurred_at IS NOT OLD.occurred_at OR NEW.source IS NOT OLD.source OR NEW.deleted_at IS NOT OLD.deleted_at")
        ]
        for (table, changed) in tables {
            statements.append("""
            CREATE TRIGGER IF NOT EXISTS sync_\(table)_insert AFTER INSERT ON \(table)
            WHEN \(quiet)
            BEGIN
              DELETE FROM sync_outbox WHERE entity = '\(table)' AND row_id = NEW.id;
              INSERT INTO sync_outbox (entity, row_id, changed_at) VALUES ('\(table)', NEW.id, \(now));
            END
            """)
            statements.append("""
            CREATE TRIGGER IF NOT EXISTS sync_\(table)_update AFTER UPDATE ON \(table)
            WHEN \(quiet) AND (\(changed))
            BEGIN
              UPDATE \(table) SET updated_at = MAX(\(now), OLD.updated_at + 0.001) WHERE id = NEW.id AND updated_at = OLD.updated_at;
              DELETE FROM sync_outbox WHERE entity = '\(table)' AND row_id = NEW.id;
              INSERT INTO sync_outbox (entity, row_id, changed_at) VALUES ('\(table)', NEW.id, \(now));
            END
            """)
            statements.append("""
            CREATE TRIGGER IF NOT EXISTS sync_\(table)_delete AFTER DELETE ON \(table)
            WHEN \(quiet)
            BEGIN
              DELETE FROM sync_outbox WHERE entity = '\(table)' AND row_id = OLD.id;
              INSERT INTO sync_outbox (entity, row_id, changed_at) VALUES ('\(table)', OLD.id, \(now));
            END
            """)
        }
        // Only the settings that sync count: the last wallet used belongs to each device.
        // A settings value that isn't valid JSON is compared as text, so a damaged row never
        // makes the write itself fail.
        let settingsFields = ["currencyCode", "monthlyBudget", "cycleStartDay", "budgetScope"]
            .map { "json_extract(NEW.value, '$.\($0)') IS NOT json_extract(OLD.value, '$.\($0)')" }
            .joined(separator: " OR ")
        let settingsChanged = "CASE WHEN json_valid(NEW.value) AND json_valid(OLD.value) THEN (\(settingsFields)) ELSE NEW.value IS NOT OLD.value END"
        statements.append("""
        CREATE TRIGGER IF NOT EXISTS sync_settings_insert AFTER INSERT ON meta
        WHEN NEW.key = 'settings' AND \(quiet)
        BEGIN
          DELETE FROM sync_outbox WHERE entity = 'settings' AND row_id = 'settings';
          INSERT INTO sync_outbox (entity, row_id, changed_at) VALUES ('settings', 'settings', \(now));
        END
        """)
        statements.append("""
        CREATE TRIGGER IF NOT EXISTS sync_settings_update AFTER UPDATE ON meta
        WHEN NEW.key = 'settings' AND \(quiet) AND (\(settingsChanged))
        BEGIN
          DELETE FROM sync_outbox WHERE entity = 'settings' AND row_id = 'settings';
          INSERT INTO sync_outbox (entity, row_id, changed_at) VALUES ('settings', 'settings', \(now));
        END
        """)
        return statements
    }()

    init(directory: URL, seedIfEmpty: Bool = true) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("tapbook.sqlite").path
        db = try SQLiteConnection(path: path)
        do {
            try migrate()
            try refreshSyncTriggersIfNeeded()
            if seedIfEmpty, try walletsUnlocked(includeArchived: true).isEmpty {
                guard try meta("settings") == nil, try categoriesUnlocked().isEmpty,
                      try count("SELECT COUNT(*) AS n FROM transactions WHERE deleted_at IS NULL", []) == 0 else {
                    throw StoreError.sqlite("Incomplete database. Restore a backup before continuing.")
                }
                try seedUnlocked()
            }
        } catch let error as StoreError {
            throw error
        } catch {
            throw StoreError.sqlite(error.localizedDescription)
        }
    }

    static func makeVersion1Database(at directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("tapbook.sqlite").path
        let connection = try SQLiteConnection(path: path)
        for sql in migration1Statements {
            try connection.execute(sql)
        }
        try connection.run(
            "INSERT INTO meta (key, value) VALUES ('schema_version', '1')",
            []
        )
        connection.close()
    }

    func schemaVersion() -> Int {
        sync { (try? schemaVersionUnlocked()) ?? 0 }
    }

    func wallets(includeArchived: Bool) -> [Wallet] {
        sync { (try? walletsUnlocked(includeArchived: includeArchived)) ?? [] }
    }

    func categories() -> [Category] {
        sync { (try? categoriesUnlocked()) ?? [] }
    }

    func settings() -> AppSettings {
        sync { (try? settingsUnlocked()) ?? .fresh }
    }

    func save(settings: AppSettings, now: Date = Date()) throws {
        try mutate {
            var next = settings.normalized()
            next.updatedAt = now
            try saveSettingsUnlocked(next)

        }
    }

    func activeWalletID() -> String? {
        sync { (try? activeWalletIDUnlocked()) }
    }

    func addWallet(name: String, emoji: String, colorHex: String, budget: Decimal?, now: Date = Date()) throws -> Wallet {
        try mutate {
            let wallet = Wallet(
                id: UUID().uuidString,
                name: try Self.cleanName(name),
                emoji: try Self.cleanEmoji(emoji),
                colorHex: Self.cleanHex(colorHex),
                sortOrder: try walletsUnlocked(includeArchived: true).count,
                isArchived: false,
                isDefault: try walletsUnlocked(includeArchived: true).isEmpty,
                budgetAmount: Self.cleanBudget(budget),
                createdAt: now
            )
            try insertWalletUnlocked(wallet, updatedAt: now)
            try ensureDefaultUnlocked()

            return try walletsUnlocked(includeArchived: true).first { $0.id == wallet.id } ?? wallet
        }
    }

    func updateWallet(_ wallet: Wallet) throws {
        try mutate {
            guard try walletsUnlocked(includeArchived: true).contains(where: { $0.id == wallet.id }) else {
                throw StoreError.invalid("That wallet is no longer here.")
            }
            let updated = Wallet(
                id: wallet.id,
                name: try Self.cleanName(wallet.name),
                emoji: try Self.cleanEmoji(wallet.emoji),
                colorHex: Self.cleanHex(wallet.colorHex),
                sortOrder: wallet.sortOrder,
                isArchived: wallet.isArchived,
                isDefault: wallet.isDefault && !wallet.isArchived,
                budgetAmount: Self.cleanBudget(wallet.budgetAmount),
                createdAt: wallet.createdAt
            )
            if updated.isArchived {
                let others = try walletsUnlocked(includeArchived: false).filter { $0.id != updated.id }
                if others.isEmpty {
                    throw StoreError.invalid("Keep at least one wallet.")
                }
            }
            try writeWalletUnlocked(updated)
            if updated.isDefault {
                try setDefaultUnlocked(id: updated.id)
            } else {
                try ensureDefaultUnlocked()
            }

        }
    }

    func reorderWallets(ids: [String]) throws {
        try mutate {
            for (index, id) in ids.enumerated() {
                try db.run(
                    "UPDATE wallets SET sort_order = ? WHERE id = ?",
                    [.int(Int64(index)), .text(id)]
                )
            }

        }
    }

    func setDefaultWallet(id: String) throws {
        try mutate {
            guard try walletsUnlocked(includeArchived: false).contains(where: { $0.id == id }) else {
                throw StoreError.invalid("Choose a wallet that isn't archived.")
            }
            try setDefaultUnlocked(id: id)

        }
    }

    func setWalletArchived(id: String, archived: Bool) throws {
        try mutate {
            let all = try walletsUnlocked(includeArchived: true)
            guard all.contains(where: { $0.id == id }) else {
                throw StoreError.invalid("That wallet is no longer here.")
            }
            if archived {
                let active = all.filter { !$0.isArchived && $0.id != id }
                if active.isEmpty {
                    throw StoreError.invalid("Keep at least one wallet.")
                }
            }
            try db.run(
                "UPDATE wallets SET is_archived = ? WHERE id = ?",
                [.int(archived ? 1 : 0), .text(id)]
            )
            try ensureDefaultUnlocked()

        }
    }

    func deleteWallet(id: String) throws {
        try mutate {
            let all = try walletsUnlocked(includeArchived: true)
            guard all.contains(where: { $0.id == id }) else { return }
            let remainingActive = all.filter { !$0.isArchived && $0.id != id }
            if remainingActive.isEmpty {
                throw StoreError.invalid("Keep at least one wallet.")
            }
            let count = try count("SELECT COUNT(*) AS n FROM transactions WHERE wallet_id = ? AND deleted_at IS NULL", [.text(id)])
            if count > 0 {
                throw StoreError.inUse("This wallet has expenses. Archive it, or delete those expenses first.")
            }
            try softDeleteUnlocked("wallets", id: id)
            try ensureDefaultUnlocked()

        }
    }

    func addCategory(name: String, emoji: String, colorHex: String, now: Date = Date()) throws -> Category {
        try mutate {
            let category = Category(
                id: UUID().uuidString,
                name: try Self.cleanName(name),
                emoji: try Self.cleanEmoji(emoji),
                colorHex: Self.cleanHex(colorHex),
                sortOrder: try categoriesUnlocked().count,
                createdAt: now
            )
            try insertCategoryUnlocked(category, updatedAt: now)

            return category
        }
    }

    func updateCategory(_ category: Category) throws {
        try mutate {
            guard try categoriesUnlocked().contains(where: { $0.id == category.id }) else {
                throw StoreError.invalid("That category is no longer here.")
            }
            let updated = Category(
                id: category.id,
                name: try Self.cleanName(category.name),
                emoji: try Self.cleanEmoji(category.emoji),
                colorHex: Self.cleanHex(category.colorHex),
                sortOrder: category.sortOrder,
                createdAt: category.createdAt
            )
            try db.run(
                """
                UPDATE categories
                SET name = ?, emoji = ?, color_hex = ?, sort_order = ?
                WHERE id = ?
                """,
                [
                    .text(updated.name),
                    .text(updated.emoji),
                    .text(updated.colorHex),
                    .int(Int64(updated.sortOrder)),
                    .text(updated.id)
                ]
            )

        }
    }

    func reorderCategories(ids: [String]) throws {
        try mutate {
            for (index, id) in ids.enumerated() {
                try db.run(
                    "UPDATE categories SET sort_order = ? WHERE id = ?",
                    [.int(Int64(index)), .text(id)]
                )
            }

        }
    }

    func deleteCategory(id: String) throws {
        try mutate {
            let all = try categoriesUnlocked()
            guard all.contains(where: { $0.id == id }) else { return }
            if all.count <= 1 {
                throw StoreError.invalid("Keep at least one category.")
            }
            let count = try count("SELECT COUNT(*) AS n FROM transactions WHERE category_id = ? AND deleted_at IS NULL", [.text(id)])
            if count > 0 {
                throw StoreError.inUse("This category has expenses. Move or delete them first.")
            }
            try softDeleteUnlocked("categories", id: id)

        }
    }

    @discardableResult
    func addTransaction(_ draft: TransactionDraft, now: Date = Date()) throws -> Transaction {
        try insertExpense(draft, now: now, shortcutKey: nil)
    }

    enum Duplicate: Error { case recent }

    func insertExpense(_ draft: TransactionDraft, now: Date, shortcutKey: String?) throws -> Transaction {
        try mutate {
            if let key = shortcutKey {
                let last = try meta("intent.key")
                let stamp = try meta("intent.time")
                let date = stamp.flatMap { Double($0) }.map { Date(timeIntervalSince1970: $0) }
                guard LogSaveDeduper.accept(key: key, now: now, previousKey: last, previousAt: date, window: 4) else {
                    throw Duplicate.recent
                }
                try setMeta("intent.key", key)
                try setMeta("intent.time", String(now.timeIntervalSince1970))
            }
            guard draft.amount > 0 else {
                throw StoreError.invalid("Enter an amount greater than zero.")
            }
            guard try walletsUnlocked(includeArchived: true).contains(where: { $0.id == draft.walletID }) else {
                throw StoreError.invalid("Choose a wallet.")
            }
            guard try categoriesUnlocked().contains(where: { $0.id == draft.categoryID }) else {
                throw StoreError.invalid("Choose a category.")
            }
            let transaction = Transaction(
                id: UUID().uuidString,
                walletID: draft.walletID,
                categoryID: draft.categoryID,
                amount: draft.amount,
                isCredit: draft.isCredit,
                note: Self.cleanNote(draft.note),
                occurredAt: draft.occurredAt,
                createdAt: now,
                updatedAt: now,
                source: draft.source
            )
            try insertTransactionUnlocked(transaction)
            var settings = try settingsUnlocked()
            settings.lastWalletID = draft.walletID
            settings.updatedAt = now
            try saveSettingsUnlocked(settings)

            return transaction
        }
    }

    func updateTransaction(_ transaction: Transaction) throws {
        try mutate {
            guard try transactionUnlocked(id: transaction.id) != nil else {
                throw StoreError.invalid("That expense is no longer here.")
            }
            guard transaction.amount > 0 else {
                throw StoreError.invalid("Enter an amount greater than zero.")
            }
            guard try walletsUnlocked(includeArchived: true).contains(where: { $0.id == transaction.walletID }) else {
                throw StoreError.invalid("Choose a wallet.")
            }
            guard try categoriesUnlocked().contains(where: { $0.id == transaction.categoryID }) else {
                throw StoreError.invalid("Choose a category.")
            }
            try db.run(
                """
                UPDATE transactions
                SET wallet_id = ?, category_id = ?, amount = ?, is_credit = ?, note = ?, occurred_at = ?, updated_at = ?
                WHERE id = ?
                """,
                [
                    .text(transaction.walletID),
                    .text(transaction.categoryID),
                    .text(DecimalCoding.encode(transaction.amount)),
                    .int(transaction.isCredit ? 1 : 0),
                    .text(Self.cleanNote(transaction.note)),
                    .double(transaction.occurredAt.timeIntervalSince1970),
                    .double(Date().timeIntervalSince1970),
                    .text(transaction.id)
                ]
            )

        }
    }

    func deleteTransaction(id: String) throws -> Transaction? {
        try mutate {
            guard let existing = try transactionUnlocked(id: id) else { return nil }
            try softDeleteUnlocked("transactions", id: id)

            return existing
        }
    }

    func restore(_ transaction: Transaction, now: Date = Date()) throws {
        try mutate {
            var restored = transaction
            restored.updatedAt = max(transaction.updatedAt, now)
            try insertTransactionUnlocked(restored)

        }
    }

    func transaction(id: String) -> Transaction? {
        sync { (try? transactionUnlocked(id: id)) }
    }

    func transactions(range: DateRange?, walletID: String?, categoryID: String?, search: String?) -> [Transaction] {
        sync { (try? transactionsUnlocked(range: range, walletID: walletID, categoryID: categoryID, search: search)) ?? [] }
    }

    func resolvedBudget(walletID: String?, settings: AppSettings) -> Decimal? {
        sync { (try? resolvedBudgetUnlocked(walletID: walletID, settings: settings)) }
    }

    func widgetSnapshot(now: Date = Date(), calendar: Calendar = Calendars.expense()) -> WidgetSnapshot {
        (try? checkedWidget(now: now, calendar: calendar)) ?? .placeholder
    }

    func checkedWidget(now: Date, calendar: Calendar = Calendars.expense()) throws -> WidgetSnapshot {
        try sync { try snapshotUnlocked(now: now, calendar: calendar) }
    }

    func checkedRows(range: DateRange?, walletID: String?, categoryID: String?, search: String?) throws -> [Transaction] {
        try sync { try transactionsUnlocked(range: range, walletID: walletID, categoryID: categoryID, search: search) }
    }

    func checkedLists() throws -> ([Wallet], [Category], AppSettings, WidgetSnapshot) {
        try sync {
            try inTransaction("BEGIN") {
                try (walletsUnlocked(includeArchived: true), categoriesUnlocked(), settingsUnlocked(),
                     snapshotUnlocked(now: Date(), calendar: Calendars.expense()))
            }
        }
    }

    /// Local changes not yet sent to the cloud, oldest first.
    func pendingSyncChanges(limit: Int = 500) throws -> [SyncChange] {
        try sync {
            let rows = try db.query(
                "SELECT entity, row_id, changed_at FROM sync_outbox ORDER BY changed_at ASC, entity ASC, row_id ASC LIMIT ?",
                [.int(Int64(max(1, limit)))]
            )
            return rows.compactMap { (row: SQLiteRow) -> SyncChange? in
                guard let entity = SyncEntity(rawValue: row.text("entity")) else { return nil }
                return SyncChange(entity: entity, rowID: row.text("row_id"), changedAt: row.double("changed_at"))
            }
        }
    }

    /// Clears changes the cloud accepted. A row changed again since it was read stays listed.
    func clearSyncChanges(_ changes: [SyncChange]) throws {
        guard !changes.isEmpty else { return }
        try sync {
            try inTransaction {
                for change in changes {
                    try db.run(
                        "DELETE FROM sync_outbox WHERE entity = ? AND row_id = ? AND changed_at <= ?",
                        [.text(change.entity.rawValue), .text(change.rowID), .double(change.changedAt)]
                    )
                }
            }
        }
    }

    func checkedSettings() throws -> AppSettings {
        try sync { try settingsUnlocked() }
    }

    private func archiveUnlocked(now: Date) throws -> TapbookArchive {
        TapbookArchive(format: TapbookArchive.formatName, version: TapbookArchive.currentVersion,
            exportedAt: now, settings: try settingsUnlocked(),
            wallets: try walletsUnlocked(includeArchived: true), categories: try categoriesUnlocked(),
            transactions: try transactionsUnlocked(range: nil, walletID: nil, categoryID: nil, search: nil))
    }

    // Consolidate committed WAL pages into a separate, closed database.
    func writeStandaloneCopy(to url: URL) throws {
        try sync { try db.run("VACUUM INTO ?", [.text(url.path)]) }
    }

    func checkedArchive(now: Date = Date()) throws -> TapbookArchive {
        try sync { try inTransaction("BEGIN") { try archiveUnlocked(now: now) } }
    }

    func replace(with archive: TapbookArchive, beforeReplace: ((TapbookArchive) throws -> Void)? = nil) throws {
        try Self.validate(archive)
        let upgraded = try ArchiveCoding.upgrade(archive)
        try sync {
            try inTransaction {
                try beforeReplace?(archiveUnlocked(now: Date()))
                // Rows are hidden rather than removed, so another device hears about each one.
                // The backup's rows are written as the newest copy, so the restore wins everywhere.
                let now = Date()
                for table in ["transactions", "wallets", "categories"] {
                    try db.run(
                        "UPDATE \(table) SET deleted_at = ?, updated_at = ? WHERE deleted_at IS NULL",
                        [.double(now.timeIntervalSince1970), .double(now.timeIntervalSince1970)]
                    )
                }
                for wallet in upgraded.wallets {
                    try insertWalletUnlocked(wallet, updatedAt: now)
                }
                for category in upgraded.categories {
                    try insertCategoryUnlocked(category, updatedAt: now)
                }
                for transaction in upgraded.transactions {
                    var fresh = transaction
                    fresh.updatedAt = max(transaction.updatedAt, now)
                    try insertTransactionUnlocked(fresh)
                }
                try saveSettingsUnlocked(upgraded.settings.normalized())
                try db.execute("DELETE FROM meta WHERE key IN ('intent.key', 'intent.time')")

            }
        }
        didMutate()
    }

    static func validate(_ archive: TapbookArchive) throws {
        guard archive.format == TapbookArchive.formatName else {
            throw StoreError.archive("This file is not a Tapbook backup.")
        }
        try TapbookArchive.checkRestorable(version: archive.version)
        guard !archive.wallets.isEmpty, !archive.categories.isEmpty else {
            throw StoreError.archive("Missing wallets or categories.")
        }
        let walletIDs = archive.wallets.map(\.id)
        let categoryIDs = archive.categories.map(\.id)
        if Set(walletIDs).count != walletIDs.count || Set(categoryIDs).count != categoryIDs.count {
            throw StoreError.archive("The backup contains duplicate records.")
        }
        let transactionIDs = archive.transactions.map(\.id)
        if Set(transactionIDs).count != transactionIDs.count {
            throw StoreError.archive("The backup contains duplicate expenses.")
        }
        let wallets = Set(walletIDs)
        let categories = Set(categoryIDs)
        for transaction in archive.transactions {
            if !wallets.contains(transaction.walletID) || !categories.contains(transaction.categoryID) {
                throw StoreError.archive("The backup is missing a wallet or category.")
            }
            if transaction.amount <= 0 {
                throw StoreError.archive("The backup contains an invalid amount.")
            }
        }
        if !archive.wallets.isEmpty && archive.wallets.filter(\.isDefault).count != 1 {
            throw StoreError.archive("The backup needs one default wallet.")
        }
    }

    private func snapshotUnlocked(now: Date, calendar: Calendar) throws -> WidgetSnapshot {
        let settings = try settingsUnlocked()
        let cycle = BudgetCycle.range(containing: now, startDay: settings.cycleStartDay, calendar: calendar)
        let today = BudgetCycle.dayRange(containing: now, calendar: calendar)
        let cycleTx = try transactionsUnlocked(range: cycle, walletID: nil, categoryID: nil, search: nil)
        let todayTx = try transactionsUnlocked(range: today, walletID: nil, categoryID: nil, search: nil)
        let budget = try resolvedBudgetUnlocked(walletID: nil, settings: settings)
        let summary = Analytics.summarize(
            transactions: cycleTx,
            budget: budget,
            period: cycle,
            now: now,
            calendar: calendar
        )
        return WidgetSnapshot(
            currencyCode: settings.currencyCode,
            cycleSpend: DecimalCoding.encode(summary.net),
            todaySpend: DecimalCoding.encode(Analytics.net(of: todayTx)),
            budget: budget.map(DecimalCoding.encode),
            budgetLeft: summary.budgetLeft.map(DecimalCoding.encode),
            updatedAt: now
        )
    }

    private func resolvedBudgetUnlocked(walletID: String?, settings: AppSettings) throws -> Decimal? {
        switch settings.budgetScope {
        case .overall:
            guard walletID == nil else { return nil }
            return settings.monthlyBudget
        case .perWallet:
            let active = try walletsUnlocked(includeArchived: false)
            if let walletID {
                return active.first { $0.id == walletID }?.budgetAmount
            }
            let amounts = active.compactMap(\.budgetAmount)
            guard !amounts.isEmpty else { return nil }
            return amounts.reduce(0, +)
        }
    }

    static let schemaVersionCurrent = 3

    private func migrate() throws {
        guard try storedSchemaVersion() < Self.schemaVersionCurrent else { return }
        // One transaction for every step and the version stamp, so a launch that is killed
        // part way leaves the database exactly as it was before.
        try inTransaction {
            // Read again inside the lock: the widget or the Shortcut may have upgraded it first.
            let version = try storedSchemaVersion()
            if version < 1 {
                for sql in Self.migration1Statements {
                    try db.execute(sql)
                }
            }
            // A 2.x build could stop after adding the column and before saving the version.
            // Skip the column when it is already there so those stores open again.
            if version < 2, try !columnExists("source", in: "transactions") {
                try db.execute("ALTER TABLE transactions ADD COLUMN source TEXT NOT NULL DEFAULT 'app'")
            }
            if version < 3 {
                try migrateToVersion3Unlocked()
            }
            if version < Self.schemaVersionCurrent {
                try setMeta("schema_version", String(Self.schemaVersionCurrent))
            }
        }
    }

    /// Adds change times, hidden-row markers and the change list. Each step checks first, so a
    /// database that already has part of it still opens.
    private func migrateToVersion3Unlocked() throws {
        for table in ["wallets", "categories"] {
            if try !columnExists("updated_at", in: table) {
                try db.execute("ALTER TABLE \(table) ADD COLUMN updated_at REAL NOT NULL DEFAULT 0")
                try db.execute("UPDATE \(table) SET updated_at = created_at")
            }
        }
        for table in ["wallets", "categories", "transactions"] {
            if try !columnExists("deleted_at", in: table) {
                try db.execute("ALTER TABLE \(table) ADD COLUMN deleted_at REAL")
            }
        }
        try db.execute("""
        CREATE TABLE IF NOT EXISTS sync_outbox (
          entity TEXT NOT NULL,
          row_id TEXT NOT NULL,
          changed_at REAL NOT NULL,
          PRIMARY KEY (entity, row_id)
        )
        """)
        try installSyncTriggersUnlocked()
        // Everything already here counts as a change, so the first upload sends all of it.
        let now = Date().timeIntervalSince1970
        for table in ["wallets", "categories", "transactions"] {
            try db.run(
                "INSERT OR IGNORE INTO sync_outbox (entity, row_id, changed_at) SELECT ?, id, ? FROM \(table)",
                [.text(table), .double(now)]
            )
        }
        if try meta("settings") != nil {
            try db.run(
                "INSERT OR IGNORE INTO sync_outbox (entity, row_id, changed_at) VALUES ('settings', 'settings', ?)",
                [.double(now)]
            )
        }
    }

    private func installSyncTriggersUnlocked() throws {
        for table in ["wallets", "categories", "transactions"] {
            for event in ["insert", "update", "delete"] {
                try db.execute("DROP TRIGGER IF EXISTS sync_\(table)_\(event)")
            }
        }
        try db.execute("DROP TRIGGER IF EXISTS sync_settings_insert")
        try db.execute("DROP TRIGGER IF EXISTS sync_settings_update")
        for sql in Self.syncTriggerStatements {
            try db.execute(sql)
        }
        try setMeta("sync.triggers", Self.syncTriggerVersion)
    }

    /// A store already at schema 3 picks up changed triggers here.
    private func refreshSyncTriggersIfNeeded() throws {
        guard try meta("sync.triggers") != Self.syncTriggerVersion else { return }
        try inTransaction {
            guard try meta("sync.triggers") != Self.syncTriggerVersion else { return }
            try installSyncTriggersUnlocked()
        }
    }

    private func softDeleteUnlocked(_ table: String, id: String, now: Date = Date()) throws {
        try db.run(
            "UPDATE \(table) SET deleted_at = ?, updated_at = ? WHERE id = ? AND deleted_at IS NULL",
            [.double(now.timeIntervalSince1970), .double(now.timeIntervalSince1970), .text(id)]
        )
    }

    private func storedSchemaVersion() throws -> Int {
        try tableExists("meta") ? schemaVersionUnlocked() : 0
    }

    private func columnExists(_ column: String, in table: String) throws -> Bool {
        let rows = try db.query(
            "SELECT 1 AS n FROM pragma_table_info(?) WHERE name = ?",
            [.text(table), .text(column)]
        )
        return !rows.isEmpty
    }

    private func seedUnlocked() throws {
        let now = Date(timeIntervalSince1970: 0)
        let wallets = [
            Wallet(id: SeedID.cash, name: "Cash", emoji: "💵", colorHex: "34C759", sortOrder: 0, isArchived: false, isDefault: true, budgetAmount: nil, createdAt: now),
            Wallet(id: SeedID.bank, name: "Bank / UPI", emoji: "🏦", colorHex: "4C8DFF", sortOrder: 1, isArchived: false, isDefault: false, budgetAmount: nil, createdAt: now),
            Wallet(id: SeedID.card, name: "Credit Card", emoji: "💳", colorHex: "FF5A7A", sortOrder: 2, isArchived: false, isDefault: false, budgetAmount: nil, createdAt: now)
        ]
        let categories = [
            Category(id: SeedID.food, name: "Food", emoji: "🍔", colorHex: "FF5A36", sortOrder: 0, createdAt: now),
            Category(id: SeedID.transport, name: "Transport", emoji: "🚕", colorHex: "F0B429", sortOrder: 1, createdAt: now),
            Category(id: SeedID.groceries, name: "Groceries", emoji: "🛒", colorHex: "3DDC97", sortOrder: 2, createdAt: now),
            Category(id: SeedID.shopping, name: "Shopping", emoji: "🛍️", colorHex: "FFD60A", sortOrder: 3, createdAt: now),
            Category(id: SeedID.bills, name: "Bills", emoji: "📄", colorHex: "A78BFA", sortOrder: 4, createdAt: now),
            Category(id: SeedID.health, name: "Health", emoji: "🌱", colorHex: "34C759", sortOrder: 5, createdAt: now),
            Category(id: SeedID.entertainment, name: "Entertainment", emoji: "🎬", colorHex: "FF9F0A", sortOrder: 6, createdAt: now),
            Category(id: SeedID.other, name: "Other", emoji: "✨", colorHex: "8E8E93", sortOrder: 7, createdAt: now)
        ]
        try inTransaction {
            for wallet in wallets { try insertWalletUnlocked(wallet) }
            for category in categories { try insertCategoryUnlocked(category) }
            var settings = AppSettings.fresh
            settings.lastWalletID = SeedID.cash
            settings.updatedAt = now
            try saveSettingsUnlocked(settings)
        }
    }

    private func walletsUnlocked(includeArchived: Bool) throws -> [Wallet] {
        let sql = includeArchived
            ? "SELECT * FROM wallets WHERE deleted_at IS NULL ORDER BY sort_order ASC, name ASC"
            : "SELECT * FROM wallets WHERE deleted_at IS NULL AND is_archived = 0 ORDER BY sort_order ASC, name ASC"
        let rows = try db.query(sql)
        return rows.map(wallet(from:))
    }

    private func categoriesUnlocked() throws -> [Category] {
        let rows = try db.query("SELECT * FROM categories WHERE deleted_at IS NULL ORDER BY sort_order ASC, name ASC")
        return rows.map(category(from:))
    }

    private func settingsUnlocked() throws -> AppSettings {
        guard let text = try meta("settings"), let data = text.data(using: .utf8) else {
            throw StoreError.sqlite("Settings cannot be read. Retry or restore a backup.")
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode(CodableSettingsBox.self, from: data) else {
            throw StoreError.sqlite("Settings cannot be read. Retry or restore a backup.")
        }
        return decoded.model
    }

    private func saveSettingsUnlocked(_ settings: AppSettings) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(CodableSettingsBox(settings.normalized()))
        guard let text = String(data: data, encoding: .utf8) else {
            throw StoreError.sqlite("Couldn't store settings")
        }
        try setMeta("settings", text)
    }

    private func transactionsUnlocked(range: DateRange?, walletID: String?, categoryID: String?, search: String?) throws -> [Transaction] {
        var sql = "SELECT * FROM transactions WHERE deleted_at IS NULL"
        var bindings: [SQLiteValue] = []
        if let range {
            sql += " AND occurred_at >= ? AND occurred_at < ?"
            bindings.append(.double(range.start.timeIntervalSince1970))
            bindings.append(.double(range.end.timeIntervalSince1970))
        }
        if let walletID {
            sql += " AND wallet_id = ?"
            bindings.append(.text(walletID))
        }
        if let categoryID {
            sql += " AND category_id = ?"
            bindings.append(.text(categoryID))
        }
        let trimmed = search?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty {
            let pattern = likePattern(trimmed)
            sql += " AND (LOWER(note) LIKE LOWER(?) ESCAPE '\\' OR category_id IN (SELECT id FROM categories WHERE deleted_at IS NULL AND LOWER(name) LIKE LOWER(?) ESCAPE '\\'))"
            bindings.append(.text(pattern))
            bindings.append(.text(pattern))
        }
        sql += " ORDER BY occurred_at DESC, created_at DESC"
        let rows = try db.query(sql, bindings)
        return rows.map(transaction(from:))
    }

    private func transactionUnlocked(id: String) throws -> Transaction? {
        let rows = try db.query("SELECT * FROM transactions WHERE id = ? AND deleted_at IS NULL", [.text(id)])
        return rows.first.map(transaction(from:))
    }

    private func activeWalletIDUnlocked() throws -> String? {
        let settings = try settingsUnlocked()
        let active = try walletsUnlocked(includeArchived: false)
        if let last = settings.lastWalletID, active.contains(where: { $0.id == last }) {
            return last
        }
        return active.first(where: \.isDefault)?.id ?? active.first?.id
    }

    private func insertWalletUnlocked(_ wallet: Wallet, updatedAt: Date? = nil) throws {
        try db.run(
            """
            INSERT INTO wallets (id, name, emoji, color_hex, sort_order, is_archived, is_default, budget_amount, created_at, updated_at, deleted_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL)
            ON CONFLICT(id) DO UPDATE SET
              name = excluded.name, emoji = excluded.emoji, color_hex = excluded.color_hex,
              sort_order = excluded.sort_order, is_archived = excluded.is_archived, is_default = excluded.is_default,
              budget_amount = excluded.budget_amount, created_at = excluded.created_at,
              updated_at = excluded.updated_at, deleted_at = NULL
            """,
            [
                .text(wallet.id),
                .text(wallet.name),
                .text(wallet.emoji),
                .text(wallet.colorHex),
                .int(Int64(wallet.sortOrder)),
                .int(wallet.isArchived ? 1 : 0),
                .int(wallet.isDefault ? 1 : 0),
                wallet.budgetAmount.map { .text(DecimalCoding.encode($0)) } ?? .null,
                .double(wallet.createdAt.timeIntervalSince1970),
                .double((updatedAt ?? wallet.createdAt).timeIntervalSince1970)
            ]
        )
    }

    private func writeWalletUnlocked(_ wallet: Wallet) throws {
        try db.run(
            """
            UPDATE wallets
            SET name = ?, emoji = ?, color_hex = ?, sort_order = ?, is_archived = ?, is_default = ?, budget_amount = ?
            WHERE id = ?
            """,
            [
                .text(wallet.name),
                .text(wallet.emoji),
                .text(wallet.colorHex),
                .int(Int64(wallet.sortOrder)),
                .int(wallet.isArchived ? 1 : 0),
                .int(wallet.isDefault ? 1 : 0),
                wallet.budgetAmount.map { .text(DecimalCoding.encode($0)) } ?? .null,
                .text(wallet.id)
            ]
        )
    }

    private func insertCategoryUnlocked(_ category: Category, updatedAt: Date? = nil) throws {
        try db.run(
            """
            INSERT INTO categories (id, name, emoji, color_hex, sort_order, created_at, updated_at, deleted_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, NULL)
            ON CONFLICT(id) DO UPDATE SET
              name = excluded.name, emoji = excluded.emoji, color_hex = excluded.color_hex,
              sort_order = excluded.sort_order, created_at = excluded.created_at,
              updated_at = excluded.updated_at, deleted_at = NULL
            """,
            [
                .text(category.id),
                .text(category.name),
                .text(category.emoji),
                .text(category.colorHex),
                .int(Int64(category.sortOrder)),
                .double(category.createdAt.timeIntervalSince1970),
                .double((updatedAt ?? category.createdAt).timeIntervalSince1970)
            ]
        )
    }

    private func insertTransactionUnlocked(_ transaction: Transaction) throws {
        try db.run(
            """
            INSERT INTO transactions (
              id, wallet_id, category_id, amount, is_credit, note, occurred_at, created_at, updated_at, source, deleted_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL)
            ON CONFLICT(id) DO UPDATE SET
              wallet_id = excluded.wallet_id, category_id = excluded.category_id, amount = excluded.amount,
              is_credit = excluded.is_credit, note = excluded.note, occurred_at = excluded.occurred_at,
              created_at = excluded.created_at, updated_at = excluded.updated_at, source = excluded.source,
              deleted_at = NULL
            """,
            [
                .text(transaction.id),
                .text(transaction.walletID),
                .text(transaction.categoryID),
                .text(DecimalCoding.encode(transaction.amount)),
                .int(transaction.isCredit ? 1 : 0),
                .text(transaction.note),
                .double(transaction.occurredAt.timeIntervalSince1970),
                .double(transaction.createdAt.timeIntervalSince1970),
                .double(transaction.updatedAt.timeIntervalSince1970),
                .text(transaction.source)
            ]
        )
    }

    private func setDefaultUnlocked(id: String) throws {
        try db.run("UPDATE wallets SET is_default = 0 WHERE is_default = 1 AND id <> ?", [.text(id)])
        try db.run(
            "UPDATE wallets SET is_default = 1, is_archived = 0 WHERE id = ? AND (is_default = 0 OR is_archived = 1)",
            [.text(id)]
        )
        var settings = try settingsUnlocked()
        settings.lastWalletID = id
        try saveSettingsUnlocked(settings)
    }

    private func ensureDefaultUnlocked() throws {
        let active = try walletsUnlocked(includeArchived: false)
        if active.contains(where: \.isDefault) { return }
        guard let first = active.first else { return }
        try setDefaultUnlocked(id: first.id)
    }

    private func schemaVersionUnlocked() throws -> Int {
        guard let text = try meta("schema_version"), let value = Int(text) else { return 0 }
        return value
    }

    private func tableExists(_ name: String) throws -> Bool {
        let rows = try db.query(
            "SELECT 1 AS n FROM sqlite_master WHERE type = 'table' AND name = ?",
            [.text(name)]
        )
        return !rows.isEmpty
    }

    private func meta(_ key: String) throws -> String? {
        let rows = try db.query("SELECT value FROM meta WHERE key = ?", [.text(key)])
        return rows.first?.text("value")
    }

    private func setMeta(_ key: String, _ value: String) throws {
        try db.run(
            "INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
            [.text(key), .text(value)]
        )
    }

    private func count(_ sql: String, _ bindings: [SQLiteValue]) throws -> Int {
        let rows = try db.query(sql, bindings)
        return Int(rows.first?.int("n") ?? 0)
    }

    private func mutate<T>(_ body: () throws -> T) throws -> T {
        let result = try sync { try inTransaction("BEGIN IMMEDIATE", body) }
        didMutate()
        return result
    }

    private func inTransaction<T>(_ begin: String = "BEGIN IMMEDIATE", _ body: () throws -> T) throws -> T {
        try db.execute(begin)
        do {
            let result = try body()
            try db.execute("COMMIT")
            return result
        } catch {
            try? db.execute("ROLLBACK")
            throw error
        }
    }

    private func likePattern(_ query: String) -> String {
        let escaped = query
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
        return "%\(escaped)%"
    }

    private func didMutate() {
        StoreHub.noteMutation()
    }

    @discardableResult
    private func sync<T>(_ work: () throws -> T) rethrows -> T {
        try queue.sync(execute: work)
    }

    private func wallet(from row: SQLiteRow) -> Wallet {
        Wallet(
            id: row.text("id"),
            name: row.text("name"),
            emoji: row.text("emoji"),
            colorHex: row.text("color_hex"),
            sortOrder: Int(row.int("sort_order")),
            isArchived: row.int("is_archived") != 0,
            isDefault: row.int("is_default") != 0,
            budgetAmount: row.optionalText("budget_amount").flatMap(DecimalCoding.decode),
            createdAt: Date(timeIntervalSince1970: row.double("created_at"))
        )
    }

    private func category(from row: SQLiteRow) -> Category {
        Category(
            id: row.text("id"),
            name: row.text("name"),
            emoji: row.text("emoji"),
            colorHex: row.text("color_hex"),
            sortOrder: Int(row.int("sort_order")),
            createdAt: Date(timeIntervalSince1970: row.double("created_at"))
        )
    }

    private func transaction(from row: SQLiteRow) -> Transaction {
        Transaction(
            id: row.text("id"),
            walletID: row.text("wallet_id"),
            categoryID: row.text("category_id"),
            amount: DecimalCoding.decode(row.text("amount")) ?? 0,
            isCredit: row.int("is_credit") != 0,
            note: row.text("note"),
            occurredAt: Date(timeIntervalSince1970: row.double("occurred_at")),
            createdAt: Date(timeIntervalSince1970: row.double("created_at")),
            updatedAt: Date(timeIntervalSince1970: row.double("updated_at")),
            source: row.optionalText("source") ?? TransactionSource.app
        )
    }

    private static func cleanName(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw StoreError.invalid("Enter a name.") }
        return String(trimmed.prefix(40))
    }

    private static func cleanEmoji(_ emoji: String) throws -> String {
        let trimmed = emoji.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw StoreError.invalid("Choose an emoji.") }
        return String(trimmed.prefix(16))
    }

    private static func cleanHex(_ hex: String) -> String {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted).uppercased()
        if cleaned.count == 6 { return cleaned }
        return "8E8E93"
    }

    private static func cleanBudget(_ budget: Decimal?) -> Decimal? {
        guard let budget, budget > 0 else { return nil }
        return budget
    }

    private static func cleanNote(_ note: String) -> String {
        String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2_000))
    }
}

/// Settings JSON stored in `meta`, using the same field names as a backup.
private struct CodableSettingsBox: Codable {
    var currencyCode: String
    var monthlyBudget: String?
    var cycleStartDay: Int
    var budgetScope: String
    var lastWalletID: String?
    var updatedAt: Date
    var shortcutInstalled: Bool

    init(_ settings: AppSettings) {
        currencyCode = settings.currencyCode
        monthlyBudget = settings.monthlyBudget.map(DecimalCoding.encode)
        cycleStartDay = settings.cycleStartDay
        budgetScope = settings.budgetScope.rawValue
        lastWalletID = settings.lastWalletID
        updatedAt = settings.updatedAt
        shortcutInstalled = settings.shortcutInstalled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        currencyCode = try container.decode(String.self, forKey: .currencyCode)
        monthlyBudget = try container.decodeIfPresent(String.self, forKey: .monthlyBudget)
        cycleStartDay = try container.decode(Int.self, forKey: .cycleStartDay)
        budgetScope = try container.decode(String.self, forKey: .budgetScope)
        lastWalletID = try container.decodeIfPresent(String.self, forKey: .lastWalletID)
        updatedAt = try container.decode(Date.self, forKey: .updatedAt)
        shortcutInstalled = try container.decodeIfPresent(Bool.self, forKey: .shortcutInstalled) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(currencyCode, forKey: .currencyCode)
        try container.encodeIfPresent(monthlyBudget, forKey: .monthlyBudget)
        try container.encode(cycleStartDay, forKey: .cycleStartDay)
        try container.encode(budgetScope, forKey: .budgetScope)
        try container.encodeIfPresent(lastWalletID, forKey: .lastWalletID)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(shortcutInstalled, forKey: .shortcutInstalled)
    }

    var model: AppSettings {
        AppSettings(
            currencyCode: currencyCode,
            monthlyBudget: monthlyBudget.flatMap(DecimalCoding.decode),
            cycleStartDay: cycleStartDay,
            budgetScope: BudgetScope(rawValue: budgetScope) ?? .overall,
            lastWalletID: lastWalletID,
            updatedAt: updatedAt,
            shortcutInstalled: shortcutInstalled
        ).normalized()
    }

    private enum CodingKeys: String, CodingKey {
        case currencyCode, monthlyBudget, cycleStartDay, budgetScope, lastWalletID, updatedAt, shortcutInstalled
    }
}

enum WidgetLoader {
    static func load(
        now: Date = Date(),
        calendar: Calendar = Calendars.expense(),
        directory: URL? = nil
    ) -> WidgetSnapshot {
        let folder = directory ?? StoreLocation.resolve().directory
        let database = folder.appendingPathComponent("tapbook.sqlite")
        if FileManager.default.fileExists(atPath: database.path),
           let store = try? ExpenseStore(directory: folder, seedIfEmpty: false),
           let snapshot = try? store.checkedWidget(now: now, calendar: calendar) {
            return snapshot
        }
        if directory == nil, let snapshot = KeychainVault.loadSnapshot() {
            return snapshot
        }
        return .placeholder
    }
}

enum SyncEntity: String, CaseIterable, Equatable {
    case wallets
    case categories
    case transactions
    case settings
}

struct SyncChange: Equatable, Hashable {
    var entity: SyncEntity
    var rowID: String
    /// Seconds since 1970, exactly as SQLite stored it, so clearing it matches the same row.
    var changedAt: Double
}

// MARK: - Cloud sync rows

/// A row as Supabase's REST API sends and receives it.
typealias CloudRow = [String: Any]

/// Times go to Postgres as UTC text with microseconds, so a round trip keeps the order of edits.
enum CloudTime {
    private static let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter
    }()

    static func string(_ seconds: Double) -> String {
        var whole = seconds.rounded(.down)
        var micros = Int(((seconds - whole) * 1_000_000).rounded())
        if micros >= 1_000_000 {
            whole += 1
            micros -= 1_000_000
        }
        let base = formatter.string(from: Date(timeIntervalSince1970: whole))
        return String(base.dropLast()) + String(format: ".%06dZ", micros)
    }

    static func seconds(_ text: String) -> Double? {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var fraction = 0.0
        if let dot = trimmed.firstIndex(of: ".") {
            var end = trimmed.index(after: dot)
            while end < trimmed.endIndex, trimmed[end].isASCII, trimmed[end].isNumber {
                end = trimmed.index(after: end)
            }
            let digits = trimmed[trimmed.index(after: dot)..<end]
            fraction = Double("0." + digits) ?? 0
            trimmed.removeSubrange(dot..<end)
        }
        // Postgres may send "+00" or "+0000"; the formatter wants "+00:00".
        if let sign = trimmed.lastIndex(where: { $0 == "+" || $0 == "-" }),
           sign > (trimmed.firstIndex(of: "T") ?? trimmed.startIndex) {
            let zone = trimmed[trimmed.index(after: sign)...]
            if zone.count == 2 { trimmed += ":00" }
            if zone.count == 4, !zone.contains(":") {
                trimmed.insert(":", at: trimmed.index(trimmed.endIndex, offsetBy: -2))
            }
        }
        guard let date = formatter.date(from: trimmed) else { return nil }
        return date.timeIntervalSince1970 + fraction
    }

    static func value(_ any: Any?) -> Double? {
        guard let text = any as? String else { return nil }
        return seconds(text)
    }
}

/// What a cloud pass found when this device first syncs with an account.
enum FirstSyncSituation: Equatable {
    /// The account has nothing yet: upload this device.
    case cloudEmpty
    /// This device has only the starter lists and no expenses: take the account's copy.
    case deviceBlank
    /// Both have data: the person chooses.
    case bothHaveData
}

extension ExpenseStore {
    /// Columns read back from Supabase. Amounts come as text so no digit is lost.
    static let cloudSelect: [SyncEntity: String] = [
        .wallets: "id,name,emoji,color_hex,sort_order,is_archived,is_default,budget_amount::text,created_at,updated_at,deleted_at,server_rev",
        .categories: "id,name,emoji,color_hex,sort_order,created_at,updated_at,deleted_at,server_rev",
        .transactions: "id,wallet_id,category_id,amount::text,is_credit,note,occurred_at,created_at,updated_at,source,deleted_at,server_rev",
        .settings: "currency_code,monthly_budget::text,cycle_start_day,budget_scope,preferences,updated_at,server_rev"
    ]

    /// Pull order: lists before the expenses that use them.
    static let cloudOrder: [SyncEntity] = [.settings, .wallets, .categories, .transactions]

    private static func nullable(_ value: String?) -> Any {
        if let value { return value }
        return NSNull()
    }

    private static func nullableTime(_ value: Double?) -> Any {
        if let value { return CloudTime.string(value) }
        return NSNull()
    }

    /// The rows behind these changes, hidden ones included, shaped for Supabase. The caller adds user_id.
    func cloudRows(for changes: [SyncChange]) throws -> [SyncEntity: [CloudRow]] {
        try sync {
            var result: [SyncEntity: [CloudRow]] = [:]
            for change in changes {
                switch change.entity {
                case .settings:
                    let settings = try settingsUnlocked()
                    var row: CloudRow = [
                        "currency_code": settings.currencyCode,
                        "monthly_budget": Self.nullable(settings.monthlyBudget.map(DecimalCoding.encode)),
                        "cycle_start_day": settings.cycleStartDay,
                        "budget_scope": settings.budgetScope.rawValue,
                        "updated_at": CloudTime.string(change.changedAt)
                    ]
                    // Left out until this device has noted its preferences, so an empty copy never
                    // replaces the account's limits and templates.
                    if let text = try meta("sync.preferences"),
                       let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) {
                        row["preferences"] = object
                    }
                    result[.settings] = [row]
                case .wallets:
                    guard let row = try db.query("SELECT * FROM wallets WHERE id = ?", [.text(change.rowID)]).first else { continue }
                    result[.wallets, default: []].append([
                        "id": row.text("id"),
                        "name": row.text("name"),
                        "emoji": row.text("emoji"),
                        "color_hex": row.text("color_hex"),
                        "sort_order": Int(row.int("sort_order")),
                        "is_archived": row.int("is_archived") != 0,
                        "is_default": row.int("is_default") != 0,
                        "budget_amount": Self.nullable(row.optionalText("budget_amount")),
                        "created_at": CloudTime.string(row.double("created_at")),
                        "updated_at": CloudTime.string(row.double("updated_at")),
                        "deleted_at": Self.nullableTime(row.optionalDouble("deleted_at"))
                    ])
                case .categories:
                    guard let row = try db.query("SELECT * FROM categories WHERE id = ?", [.text(change.rowID)]).first else { continue }
                    result[.categories, default: []].append([
                        "id": row.text("id"),
                        "name": row.text("name"),
                        "emoji": row.text("emoji"),
                        "color_hex": row.text("color_hex"),
                        "sort_order": Int(row.int("sort_order")),
                        "created_at": CloudTime.string(row.double("created_at")),
                        "updated_at": CloudTime.string(row.double("updated_at")),
                        "deleted_at": Self.nullableTime(row.optionalDouble("deleted_at"))
                    ])
                case .transactions:
                    guard let row = try db.query("SELECT * FROM transactions WHERE id = ?", [.text(change.rowID)]).first else { continue }
                    result[.transactions, default: []].append([
                        "id": row.text("id"),
                        "wallet_id": row.text("wallet_id"),
                        "category_id": row.text("category_id"),
                        "amount": row.text("amount"),
                        "is_credit": row.int("is_credit") != 0,
                        "note": row.text("note"),
                        "occurred_at": CloudTime.string(row.double("occurred_at")),
                        "created_at": CloudTime.string(row.double("created_at")),
                        "updated_at": CloudTime.string(row.double("updated_at")),
                        "source": row.optionalText("source") ?? TransactionSource.app,
                        "deleted_at": Self.nullableTime(row.optionalDouble("deleted_at"))
                    ])
                }
            }
            return result
        }
    }

    /// Writes rows that came from the cloud, quietly, so they are not sent back. A row with a newer
    /// unsent change on this device is skipped; the push sends that change instead. Returns the ids
    /// it saw, applied or not.
    @discardableResult
    func applyCloudRows(_ entity: SyncEntity, rows: [CloudRow]) throws -> [String] {
        guard !rows.isEmpty else { return [] }
        var seen: [String] = []
        var changed = false
        try sync {
            try inTransaction {
                try setMeta("sync.applying", "1")
                defer { try? db.run("DELETE FROM meta WHERE key = 'sync.applying'", []) }
                for row in rows {
                    if entity == .settings {
                        if try applyCloudSettingsUnlocked(row) { changed = true }
                        continue
                    }
                    guard let id = row["id"] as? String, !id.isEmpty,
                          let updated = CloudTime.value(row["updated_at"]),
                          let created = CloudTime.value(row["created_at"]) else { continue }
                    seen.append(id)
                    let pending = try db.query(
                        "SELECT changed_at FROM sync_outbox WHERE entity = ? AND row_id = ?",
                        [.text(entity.rawValue), .text(id)]
                    ).first
                    if pending != nil,
                       let local = try db.query("SELECT updated_at FROM \(entity.rawValue) WHERE id = ?", [.text(id)]).first,
                       local.double("updated_at") > updated {
                        continue
                    }
                    let deleted: SQLiteValue = CloudTime.value(row["deleted_at"]).map { SQLiteValue.double($0) } ?? SQLiteValue.null
                    switch entity {
                    case .wallets:
                        guard let name = row["name"] as? String, let emoji = row["emoji"] as? String,
                              let color = row["color_hex"] as? String else { continue }
                        let budget: SQLiteValue = (row["budget_amount"] as? String)
                            .flatMap(DecimalCoding.decode).map { SQLiteValue.text(DecimalCoding.encode($0)) } ?? SQLiteValue.null
                        try db.run(
                            """
                            INSERT INTO wallets (id, name, emoji, color_hex, sort_order, is_archived, is_default, budget_amount, created_at, updated_at, deleted_at)
                            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                            ON CONFLICT(id) DO UPDATE SET
                              name = excluded.name, emoji = excluded.emoji, color_hex = excluded.color_hex,
                              sort_order = excluded.sort_order, is_archived = excluded.is_archived, is_default = excluded.is_default,
                              budget_amount = excluded.budget_amount, created_at = excluded.created_at,
                              updated_at = excluded.updated_at, deleted_at = excluded.deleted_at
                            """,
                            [.text(id), .text(name), .text(emoji), .text(color), .int(Self.int(row["sort_order"])),
                             .int(Self.bool(row["is_archived"]) ? 1 : 0), .int(Self.bool(row["is_default"]) ? 1 : 0),
                             budget, .double(created), .double(updated), deleted]
                        )
                    case .categories:
                        guard let name = row["name"] as? String, let emoji = row["emoji"] as? String,
                              let color = row["color_hex"] as? String else { continue }
                        try db.run(
                            """
                            INSERT INTO categories (id, name, emoji, color_hex, sort_order, created_at, updated_at, deleted_at)
                            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                            ON CONFLICT(id) DO UPDATE SET
                              name = excluded.name, emoji = excluded.emoji, color_hex = excluded.color_hex,
                              sort_order = excluded.sort_order, created_at = excluded.created_at,
                              updated_at = excluded.updated_at, deleted_at = excluded.deleted_at
                            """,
                            [.text(id), .text(name), .text(emoji), .text(color), .int(Self.int(row["sort_order"])),
                             .double(created), .double(updated), deleted]
                        )
                    case .transactions:
                        guard let wallet = row["wallet_id"] as? String, let category = row["category_id"] as? String,
                              let amountText = row["amount"] as? String, let amount = DecimalCoding.decode(amountText),
                              let occurred = CloudTime.value(row["occurred_at"]) else { continue }
                        try db.run(
                            """
                            INSERT INTO transactions (id, wallet_id, category_id, amount, is_credit, note, occurred_at, created_at, updated_at, source, deleted_at)
                            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                            ON CONFLICT(id) DO UPDATE SET
                              wallet_id = excluded.wallet_id, category_id = excluded.category_id, amount = excluded.amount,
                              is_credit = excluded.is_credit, note = excluded.note, occurred_at = excluded.occurred_at,
                              created_at = excluded.created_at, updated_at = excluded.updated_at, source = excluded.source,
                              deleted_at = excluded.deleted_at
                            """,
                            [.text(id), .text(wallet), .text(category), .text(DecimalCoding.encode(amount)),
                             .int(Self.bool(row["is_credit"]) ? 1 : 0), .text(row["note"] as? String ?? ""),
                             .double(occurred), .double(created), .double(updated),
                             .text(row["source"] as? String ?? TransactionSource.app), deleted]
                        )
                    case .settings:
                        continue
                    }
                    try db.run("DELETE FROM sync_outbox WHERE entity = ? AND row_id = ?", [.text(entity.rawValue), .text(id)])
                    changed = true
                }
            }
        }
        if changed { didMutate() }
        return seen
    }

    private func applyCloudSettingsUnlocked(_ row: CloudRow) throws -> Bool {
        guard let updated = CloudTime.value(row["updated_at"]),
              let currency = row["currency_code"] as? String else { return false }
        if let pending = try db.query("SELECT changed_at FROM sync_outbox WHERE entity = 'settings' AND row_id = 'settings'").first,
           pending.double("changed_at") > updated {
            return false
        }
        var settings = try settingsUnlocked()
        settings.currencyCode = currency
        settings.monthlyBudget = (row["monthly_budget"] as? String).flatMap(DecimalCoding.decode)
        settings.cycleStartDay = Self.int(row["cycle_start_day"]).clamped(1, 31)
        settings.budgetScope = BudgetScope(rawValue: row["budget_scope"] as? String ?? "") ?? .overall
        try saveSettingsUnlocked(settings)
        if let preferences = row["preferences"] as? [String: Any], !preferences.isEmpty,
           let data = try? JSONSerialization.data(withJSONObject: preferences, options: [.sortedKeys, .withoutEscapingSlashes]) {
            try setMeta("sync.preferences", String(decoding: data, as: UTF8.self))
        }
        try db.execute("DELETE FROM sync_outbox WHERE entity = 'settings' AND row_id = 'settings'")
        return true
    }

    private static func int(_ any: Any?) -> Int64 {
        if let number = any as? NSNumber { return number.int64Value }
        if let text = any as? String { return Int64(text) ?? 0 }
        return 0
    }

    private static func bool(_ any: Any?) -> Bool {
        if let flag = any as? Bool { return flag }
        if let number = any as? NSNumber { return number.boolValue }
        return false
    }

    /// The highest revision in these rows, so the next pull starts after it.
    static func highestRevision(in rows: [CloudRow]) -> Int64? {
        rows.map { int($0["server_rev"]) }.max()
    }

    /// After a pull: one default wallet, at least one wallet and category, and no live expense
    /// that points at a hidden wallet or category. Repairs are local edits, so they sync out.
    func tidyAfterCloudPull() throws {
        try mutate {
            try db.execute("""
            UPDATE wallets SET deleted_at = NULL
            WHERE deleted_at IS NOT NULL
              AND id IN (SELECT wallet_id FROM transactions WHERE deleted_at IS NULL)
            """)
            try db.execute("""
            UPDATE categories SET deleted_at = NULL
            WHERE deleted_at IS NOT NULL
              AND id IN (SELECT category_id FROM transactions WHERE deleted_at IS NULL)
            """)
            for table in ["wallets", "categories"] {
                let live = try count("SELECT COUNT(*) AS n FROM \(table) WHERE deleted_at IS NULL", [])
                if live == 0 {
                    try db.execute("""
                    UPDATE \(table) SET deleted_at = NULL
                    WHERE id = (SELECT id FROM \(table) ORDER BY updated_at DESC LIMIT 1)
                    """)
                }
            }
            if try walletsUnlocked(includeArchived: false).isEmpty,
               let newest = try db.query("SELECT id FROM wallets WHERE deleted_at IS NULL ORDER BY updated_at DESC LIMIT 1").first {
                try db.run("UPDATE wallets SET is_archived = 0 WHERE id = ?", [.text(newest.text("id"))])
            }
            let defaults = try db.query("""
            SELECT id FROM wallets WHERE deleted_at IS NULL AND is_archived = 0 AND is_default = 1
            ORDER BY updated_at DESC
            """)
            if defaults.count > 1 {
                try setDefaultUnlocked(id: defaults[0].text("id"))
            } else {
                try ensureDefaultUnlocked()
            }
        }
    }

    // MARK: Sync bookkeeping, kept in this database so a new install starts fresh

    func syncValue(_ key: String) -> String? {
        sync { try? meta("sync." + key) }
    }

    func setSyncValue(_ key: String, _ value: String?) throws {
        try sync {
            if let value {
                try setMeta("sync." + key, value)
            } else {
                try db.run("DELETE FROM meta WHERE key = ?", [.text("sync." + key)])
            }
        }
    }

    func cloudCursor(_ entity: SyncEntity) -> Int64 {
        Int64(syncValue("cursor." + entity.rawValue) ?? "") ?? 0
    }

    func setCloudCursor(_ entity: SyncEntity, _ revision: Int64) throws {
        try setSyncValue("cursor." + entity.rawValue, String(revision))
    }

    func resetCloudCursors() throws {
        for entity in SyncEntity.allCases { try setSyncValue("cursor." + entity.rawValue, nil) }
    }

    /// True when this device holds only the starter wallets and categories and no expenses.
    func isBlankForCloud() throws -> Bool {
        try sync {
            let expenses = try count("SELECT COUNT(*) AS n FROM transactions WHERE deleted_at IS NULL", [])
            guard expenses == 0 else { return false }
            let seedWallets = [SeedID.cash, SeedID.bank, SeedID.card]
            let seedCategories = [SeedID.food, SeedID.transport, SeedID.groceries, SeedID.shopping,
                                  SeedID.bills, SeedID.health, SeedID.entertainment, SeedID.other]
            let wallets = try walletsUnlocked(includeArchived: true).map(\.id)
            let categories = try categoriesUnlocked().map(\.id)
            return Set(wallets).isSubset(of: seedWallets) && Set(categories).isSubset(of: seedCategories)
        }
    }

    /// Lists every row, hidden ones too, so the next push sends this whole device.
    func listEverythingForCloud(includeSettings: Bool) throws {
        try sync {
            try inTransaction {
                let now = Date().timeIntervalSince1970
                for table in ["wallets", "categories", "transactions"] {
                    try db.run("DELETE FROM sync_outbox WHERE entity = ?", [.text(table)])
                    try db.run(
                        "INSERT INTO sync_outbox (entity, row_id, changed_at) SELECT ?, id, ? FROM \(table)",
                        [.text(table), .double(now)]
                    )
                }
                try db.execute("DELETE FROM sync_outbox WHERE entity = 'settings'")
                if includeSettings {
                    try db.run(
                        "INSERT INTO sync_outbox (entity, row_id, changed_at) VALUES ('settings', 'settings', ?)",
                        [.double(now)]
                    )
                }
            }
        }
    }

    /// Notes this device's synced preferences (limits and templates, as canonical JSON). When they
    /// differ from the last noted copy, settings are listed for the next push. Returns whether they did.
    @discardableResult
    func notePreferences(_ json: String) throws -> Bool {
        try sync {
            try inTransaction {
                guard try meta("sync.preferences") != json else { return false }
                try setMeta("sync.preferences", json)
                try db.execute("DELETE FROM sync_outbox WHERE entity = 'settings'")
                try db.run(
                    "INSERT INTO sync_outbox (entity, row_id, changed_at) VALUES ('settings', 'settings', ?)",
                    [.double(Date().timeIntervalSince1970)]
                )
                return true
            }
        }
    }

    func clearAllSyncChanges() throws {
        try sync { try db.execute("DELETE FROM sync_outbox") }
    }

    /// After a full pull that replaces this device: hide, quietly, the rows the account doesn't have.
    func hideRowsMissingFromCloud(_ entity: SyncEntity, keeping ids: Set<String>) throws {
        guard entity != .settings else { return }
        var changed = false
        try sync {
            try inTransaction {
                try setMeta("sync.applying", "1")
                defer { try? db.run("DELETE FROM meta WHERE key = 'sync.applying'", []) }
                let now = Date().timeIntervalSince1970
                let live = try db.query("SELECT id FROM \(entity.rawValue) WHERE deleted_at IS NULL").map { $0.text("id") }
                for id in live where !ids.contains(id) {
                    try db.run(
                        "UPDATE \(entity.rawValue) SET deleted_at = ?, updated_at = ? WHERE id = ?",
                        [.double(now), .double(now), .text(id)]
                    )
                    changed = true
                }
            }
        }
        if changed { didMutate() }
    }
}

private extension Int64 {
    func clamped(_ low: Int64, _ high: Int64) -> Int {
        Int(Swift.min(Swift.max(self, low), high))
    }
}
