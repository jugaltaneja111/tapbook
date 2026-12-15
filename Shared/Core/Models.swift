import Foundation

enum SeedID {
    static let cash = "wallet.cash"
    static let bank = "wallet.bank"
    static let card = "wallet.card"
    static let food = "category.food"
    static let transport = "category.transport"
    static let groceries = "category.groceries"
    static let shopping = "category.shopping"
    static let bills = "category.bills"
    static let health = "category.health"
    static let entertainment = "category.entertainment"
    static let other = "category.other"
}

enum TransactionSource {
    static let app = "app"
    static let siri = "siri"
}

enum BudgetScope: String, Codable, Equatable, Hashable, CaseIterable {
    case overall
    case perWallet
}

enum StoreError: Error, Equatable, LocalizedError {
    case sqlite(String)
    case inUse(String)
    case invalid(String)
    case archive(String)

    var errorDescription: String? {
        switch self {
        case let .sqlite(message), let .inUse(message), let .invalid(message), let .archive(message):
            return message
        }
    }
}

struct Wallet: Equatable, Hashable, Identifiable {
    var id: String
    var name: String
    var emoji: String
    var colorHex: String
    var sortOrder: Int
    var isArchived: Bool
    var isDefault: Bool
    var budgetAmount: Decimal?
    var createdAt: Date
}

struct Category: Equatable, Hashable, Identifiable {
    var id: String
    var name: String
    var emoji: String
    var colorHex: String
    var sortOrder: Int
    var createdAt: Date
}

struct Transaction: Equatable, Hashable, Identifiable {
    var id: String
    var walletID: String
    var categoryID: String
    var amount: Decimal
    var isCredit: Bool
    var note: String
    var occurredAt: Date
    var createdAt: Date
    var updatedAt: Date
    var source: String
}

struct TransactionDraft: Equatable {
    var walletID: String
    var categoryID: String
    var amount: Decimal
    var isCredit: Bool
    var note: String
    var occurredAt: Date
    var source: String = TransactionSource.app
}

struct AppSettings: Equatable, Hashable {
    var currencyCode: String
    var monthlyBudget: Decimal?
    var cycleStartDay: Int
    var budgetScope: BudgetScope
    var lastWalletID: String?
    var updatedAt: Date
    var shortcutInstalled: Bool

    static let fresh = AppSettings(
        currencyCode: "INR",
        monthlyBudget: nil,
        cycleStartDay: 1,
        budgetScope: .overall,
        lastWalletID: nil,
        updatedAt: Date(timeIntervalSince1970: 0),
        shortcutInstalled: false
    )

    func normalized() -> AppSettings {
        var copy = self
        copy.cycleStartDay = BudgetCycle.clampedStartDay(cycleStartDay)
        let code = currencyCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        copy.currencyCode = code.count == 3 ? code : "INR"
        if let budget = copy.monthlyBudget, budget < 0 {
            copy.monthlyBudget = 0
        }
        return copy
    }
}

struct TapbookArchive: Equatable {
    var format: String
    var version: Int
    var exportedAt: Date
    var settings: AppSettings
    var wallets: [Wallet]
    var categories: [Category]
    var transactions: [Transaction]
    var personalisation: Data? = nil

    static let formatName = "tapbook"
    /// The format this build writes. When the format changes, raise this and add an upgrade
    /// step in `ArchiveCoding.upgrade` so backups made by earlier builds still restore.
    static let currentVersion = 1
    /// The oldest format this build can still read.
    static let oldestRestorableVersion = 1

    /// Accepts every format from `oldestRestorableVersion` up to `currentVersion`.
    static func checkRestorable(version: Int) throws {
        if version > currentVersion {
            throw StoreError.archive("This backup was made by a newer version of Tapbook. Update Tapbook, then restore it again.")
        }
        if version < oldestRestorableVersion {
            throw StoreError.archive("This backup uses an old format that this version of Tapbook can't restore.")
        }
    }
}

struct WidgetSnapshot: Equatable {
    var currencyCode: String
    var cycleSpend: String
    var todaySpend: String
    var budget: String?
    var budgetLeft: String?
    var updatedAt: Date

    static let placeholder = WidgetSnapshot(
        currencyCode: "INR",
        cycleSpend: "0",
        todaySpend: "0",
        budget: nil,
        budgetLeft: nil,
        updatedAt: Date(timeIntervalSince1970: 0)
    )

    var cycleSpendDecimal: Decimal { DecimalCoding.decode(cycleSpend) ?? 0 }
    var todaySpendDecimal: Decimal { DecimalCoding.decode(todaySpend) ?? 0 }
    var budgetDecimal: Decimal? { budget.flatMap(DecimalCoding.decode) }
    var budgetLeftDecimal: Decimal? { budgetLeft.flatMap(DecimalCoding.decode) }

    var progressFraction: Double {
        guard let budget = budgetDecimal, budget > 0 else { return 0 }
        let value = NSDecimalNumber(decimal: cycleSpendDecimal / budget).doubleValue
        if value.isNaN { return 0 }
        return min(max(value, 0), 1)
    }
}

enum StorageMode: String, Equatable {
    case appGroup
    case keychain
    case local

    var title: String {
        switch self {
        case .appGroup: return "Shared folder"
        case .keychain: return "Keychain"
        case .local: return "This app only"
        }
    }

    func detail(group: String?) -> String {
        switch self {
        case .appGroup:
            return group ?? "App Group"
        case .keychain:
            return group ?? "Shared keychain"
        case .local:
            return "Tapbook's private folder on this iPhone"
        }
    }

    var explanation: String {
        switch self {
        case .appGroup:
            return "The app and widgets open the same database."
        case .keychain:
            return "Widgets show the latest totals from the shared keychain. The full history stays in Tapbook."
        case .local:
            return "This install has no shared App Group or keychain. Widgets may not see your expenses."
        }
    }
}

struct StorageReport: Equatable {
    var mode: StorageMode
    var groupID: String?
}

enum HistoryScope: String, CaseIterable, Identifiable {
    case today
    case week
    case month
    case all

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "Today"
        case .week: return "This Week"
        case .month: return "This Month"
        case .all: return "All"
        }
    }

    func range(now: Date, startDay: Int, calendar: Calendar) -> DateRange? {
        switch self {
        case .today:
            return BudgetCycle.dayRange(containing: now, calendar: calendar)
        case .week:
            return BudgetCycle.weekRange(containing: now, calendar: calendar)
        case .month:
            return BudgetCycle.range(containing: now, startDay: startDay, calendar: calendar)
        case .all:
            return nil
        }
    }
}

enum AnalyticsPeriod: String, CaseIterable, Identifiable {
    case week
    case month
    case year

    var id: String { rawValue }

    var title: String {
        switch self {
        case .week: return "Week"
        case .month: return "Month"
        case .year: return "Year"
        }
    }
}

enum ExportSpan: Equatable {
    case thisCycle
    case lastCycle
    case thisYear
    case all
    case custom(start: Date, end: Date)

    func range(now: Date, startDay: Int, calendar: Calendar) -> DateRange? {
        switch self {
        case .thisCycle:
            return BudgetCycle.range(containing: now, startDay: startDay, calendar: calendar)
        case .lastCycle:
            return BudgetCycle.previous(containing: now, startDay: startDay, calendar: calendar)
        case .thisYear:
            return BudgetCycle.calendarYear(containing: now, calendar: calendar)
        case .all:
            return nil
        case let .custom(start, end):
            let first = calendar.startOfDay(for: min(start, end))
            let lastDay = calendar.startOfDay(for: max(start, end))
            let endExclusive = calendar.date(byAdding: .day, value: 1, to: lastDay) ?? lastDay
            return DateRange(start: first, end: endExclusive)
        }
    }
}

struct LogSeed: Equatable {
    var amountText: String?
    var note: String?
    var isCredit: Bool?
    var category: String?
    var wallet: String?
    /// `today` or `yesterday` when the link asked for that day.
    var day: String? = nil
    /// Shown on the log screen when the link could not be saved on its own.
    var hint: String? = nil
}

enum LogHandoff: Equatable {
    case prefill(LogSeed)
    case save(TransactionDraft)
}

enum LogSaveDeduper {
    /// The same link can arrive twice from `onOpenURL` and a scene refresh. Ignore the second copy.
    static func accept(key: String, now: Date, previousKey: String?, previousAt: Date?, window: TimeInterval = 4) -> Bool {
        guard let previousKey, let previousAt, previousKey == key else { return true }
        return now.timeIntervalSince(previousAt) >= window
    }
}

enum ArchiveCoding {
    static func encode(_ archive: TapbookArchive) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(CodableArchive(archive))
    }

    /// Reads a backup made by this build or an earlier one and returns it in the current format.
    static func decode(_ data: Data) throws -> TapbookArchive {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        // Read the format and version first, so an older or newer backup gets a clear message
        // instead of failing on a field that moved.
        guard let header = try? decoder.decode(ArchiveHeader.self, from: data) else {
            throw StoreError.archive("Tapbook couldn't read that backup.")
        }
        guard header.format == TapbookArchive.formatName else {
            throw StoreError.archive("This file is not a Tapbook backup.")
        }
        try TapbookArchive.checkRestorable(version: header.version)
        let archive: TapbookArchive
        do {
            switch header.version {
            // Add a case here for each earlier format, decoding its own shape.
            default:
                archive = try decoder.decode(CodableArchive.self, from: data).model
            }
        } catch {
            throw StoreError.archive("Tapbook couldn't read that backup.")
        }
        return try upgrade(archive)
    }

    /// Brings an archive from any restorable version up to `TapbookArchive.currentVersion`.
    static func upgrade(_ archive: TapbookArchive) throws -> TapbookArchive {
        try TapbookArchive.checkRestorable(version: archive.version)
        var upgraded = archive
        while upgraded.version < TapbookArchive.currentVersion {
            switch upgraded.version {
            // Add one step per format change, for example:
            // case 1: upgraded = upgradeFrom1(upgraded); upgraded.version = 2
            default:
                upgraded.version += 1
            }
        }
        return upgraded
    }
}

private struct ArchiveHeader: Decodable {
    var format: String
    var version: Int
}

private struct CodableArchive: Codable {
    var format: String
    var version: Int
    var exportedAt: Date
    var settings: CodableSettings
    var wallets: [CodableWallet]
    var categories: [CodableCategory]
    var transactions: [CodableTransaction]
    var personalisation: Data?

    init(_ archive: TapbookArchive) {
        format = archive.format
        version = archive.version
        exportedAt = archive.exportedAt
        settings = CodableSettings(archive.settings)
        wallets = archive.wallets.map(CodableWallet.init)
        categories = archive.categories.map(CodableCategory.init)
        transactions = archive.transactions.map(CodableTransaction.init)
        personalisation = archive.personalisation
    }

    var model: TapbookArchive {
        TapbookArchive(
            format: format,
            version: version,
            exportedAt: exportedAt,
            settings: settings.model,
            wallets: wallets.map(\.model),
            categories: categories.map(\.model),
            transactions: transactions.map(\.model),
            personalisation: personalisation
        )
    }
}

private struct CodableSettings: Codable {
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

private struct CodableWallet: Codable {
    var id: String
    var name: String
    var emoji: String
    var colorHex: String
    var sortOrder: Int
    var isArchived: Bool
    var isDefault: Bool
    var budgetAmount: String?
    var createdAt: Date

    init(_ wallet: Wallet) {
        id = wallet.id
        name = wallet.name
        emoji = wallet.emoji
        colorHex = wallet.colorHex
        sortOrder = wallet.sortOrder
        isArchived = wallet.isArchived
        isDefault = wallet.isDefault
        budgetAmount = wallet.budgetAmount.map(DecimalCoding.encode)
        createdAt = wallet.createdAt
    }

    var model: Wallet {
        Wallet(
            id: id,
            name: name,
            emoji: emoji,
            colorHex: colorHex,
            sortOrder: sortOrder,
            isArchived: isArchived,
            isDefault: isDefault,
            budgetAmount: budgetAmount.flatMap(DecimalCoding.decode),
            createdAt: createdAt
        )
    }
}

private struct CodableCategory: Codable {
    var id: String
    var name: String
    var emoji: String
    var colorHex: String
    var sortOrder: Int
    var createdAt: Date

    init(_ category: Category) {
        id = category.id
        name = category.name
        emoji = category.emoji
        colorHex = category.colorHex
        sortOrder = category.sortOrder
        createdAt = category.createdAt
    }

    var model: Category {
        Category(id: id, name: name, emoji: emoji, colorHex: colorHex, sortOrder: sortOrder, createdAt: createdAt)
    }
}

private struct CodableTransaction: Codable {
    var id: String
    var walletID: String
    var categoryID: String
    var amount: String
    var isCredit: Bool
    var note: String
    var occurredAt: Date
    var createdAt: Date
    var updatedAt: Date
    var source: String?

    init(_ transaction: Transaction) {
        id = transaction.id
        walletID = transaction.walletID
        categoryID = transaction.categoryID
        amount = DecimalCoding.encode(transaction.amount)
        isCredit = transaction.isCredit
        note = transaction.note
        occurredAt = transaction.occurredAt
        createdAt = transaction.createdAt
        updatedAt = transaction.updatedAt
        source = transaction.source
    }

    var model: Transaction {
        Transaction(
            id: id,
            walletID: walletID,
            categoryID: categoryID,
            amount: DecimalCoding.decode(amount) ?? 0,
            isCredit: isCredit,
            note: note,
            occurredAt: occurredAt,
            createdAt: createdAt,
            updatedAt: updatedAt,
            source: source ?? TransactionSource.app
        )
    }
}

extension WidgetSnapshot: Codable {}

enum WalletChoice: Equatable {
    case choose, use(String?), unavailable
    static func resolve(fixed: String?, active: [String], ask: Bool) -> Self {
        guard !active.isEmpty else { return .unavailable }
        if let fixed { return active.contains(fixed) ? .use(fixed) : .unavailable }
        if active.count == 1 { return .use(active.first) }
        return ask ? .choose : .use(nil)
    }
}

struct WidgetOptions: Codable {
    var hidden = true
    var todayOnly: Bool? = nil
    var showsToday: Bool { !hidden || todayOnly == true }
    var accent = "Mint"
    var appearance = "system"
    var startDay = 1

    static var url: URL { StoreLocation.resolve().directory.appendingPathComponent("widget-options.json") }
    static func load() -> Self {
        let database = url.deletingLastPathComponent().appendingPathComponent("tapbook.sqlite")
        if FileManager.default.fileExists(atPath: database.path) {
            guard let data = try? Data(contentsOf: url) else { return Self() }
            return (try? JSONDecoder().decode(Self.self, from: data)) ?? Self()
        }
        return KeychainVault.widgetPreferences() ?? Self()
    }

    static func remainingDays(now: Date, day: Int, calendar: Calendar) -> Int {
        let cycle = BudgetCycle.range(containing: now, startDay: day, calendar: calendar)
        return max(1, calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: cycle.end).day ?? 1)
    }
}
