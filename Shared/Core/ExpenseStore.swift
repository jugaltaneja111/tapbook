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

    init(directory: URL, seedIfEmpty: Bool = true) throws {
        self.directory = directory
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("tapbook.sqlite").path
        db = try SQLiteConnection(path: path)
        do {
            try migrate()
            if seedIfEmpty, try walletsUnlocked(includeArchived: true).isEmpty {
                guard try meta("settings") == nil, try categoriesUnlocked().isEmpty,
                      try count("SELECT COUNT(*) AS n FROM transactions", []) == 0 else {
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
            try insertWalletUnlocked(wallet)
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
            let count = try count("SELECT COUNT(*) AS n FROM transactions WHERE wallet_id = ?", [.text(id)])
            if count > 0 {
                throw StoreError.inUse("This wallet has expenses. Archive it, or delete those expenses first.")
            }
            try db.run("DELETE FROM wallets WHERE id = ?", [.text(id)])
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
            try insertCategoryUnlocked(category)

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
            let count = try count("SELECT COUNT(*) AS n FROM transactions WHERE category_id = ?", [.text(id)])
            if count > 0 {
                throw StoreError.inUse("This category has expenses. Move or delete them first.")
            }
            try db.run("DELETE FROM categories WHERE id = ?", [.text(id)])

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
            try db.run("DELETE FROM transactions WHERE id = ?", [.text(id)])

            return existing
        }
    }

    func restore(_ transaction: Transaction) throws {
        try mutate {
            try insertTransactionUnlocked(transaction)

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
                try db.execute("DELETE FROM transactions")
                try db.execute("DELETE FROM wallets")
                try db.execute("DELETE FROM categories")
                for wallet in upgraded.wallets {
                    try insertWalletUnlocked(wallet)
                }
                for category in upgraded.categories {
                    try insertCategoryUnlocked(category)
                }
                for transaction in upgraded.transactions {
                    try insertTransactionUnlocked(transaction)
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

    static let schemaVersionCurrent = 2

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
            if version < Self.schemaVersionCurrent {
                try setMeta("schema_version", String(Self.schemaVersionCurrent))
            }
        }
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
            ? "SELECT * FROM wallets ORDER BY sort_order ASC, name ASC"
            : "SELECT * FROM wallets WHERE is_archived = 0 ORDER BY sort_order ASC, name ASC"
        let rows = try db.query(sql)
        return rows.map(wallet(from:))
    }

    private func categoriesUnlocked() throws -> [Category] {
        let rows = try db.query("SELECT * FROM categories ORDER BY sort_order ASC, name ASC")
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
        var sql = "SELECT * FROM transactions WHERE 1=1"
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
            sql += " AND (LOWER(note) LIKE LOWER(?) ESCAPE '\\' OR category_id IN (SELECT id FROM categories WHERE LOWER(name) LIKE LOWER(?) ESCAPE '\\'))"
            bindings.append(.text(pattern))
            bindings.append(.text(pattern))
        }
        sql += " ORDER BY occurred_at DESC, created_at DESC"
        let rows = try db.query(sql, bindings)
        return rows.map(transaction(from:))
    }

    private func transactionUnlocked(id: String) throws -> Transaction? {
        let rows = try db.query("SELECT * FROM transactions WHERE id = ?", [.text(id)])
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

    private func insertWalletUnlocked(_ wallet: Wallet) throws {
        try db.run(
            """
            INSERT INTO wallets (id, name, emoji, color_hex, sort_order, is_archived, is_default, budget_amount, created_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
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
                .double(wallet.createdAt.timeIntervalSince1970)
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

    private func insertCategoryUnlocked(_ category: Category) throws {
        try db.run(
            """
            INSERT INTO categories (id, name, emoji, color_hex, sort_order, created_at)
            VALUES (?, ?, ?, ?, ?, ?)
            """,
            [
                .text(category.id),
                .text(category.name),
                .text(category.emoji),
                .text(category.colorHex),
                .int(Int64(category.sortOrder)),
                .double(category.createdAt.timeIntervalSince1970)
            ]
        )
    }

    private func insertTransactionUnlocked(_ transaction: Transaction) throws {
        try db.run(
            """
            INSERT INTO transactions (
              id, wallet_id, category_id, amount, is_credit, note, occurred_at, created_at, updated_at, source
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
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
        try db.execute("UPDATE wallets SET is_default = 0")
        try db.run("UPDATE wallets SET is_default = 1, is_archived = 0 WHERE id = ?", [.text(id)])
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
