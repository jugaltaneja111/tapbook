import Foundation
import Observation
import UIKit
import WidgetKit

enum AppTab: Hashable {
    case history
    case log
    case analytics
}

struct BannerState: Equatable, Identifiable {
    var id = UUID()
    var message: String
    var canUndo: Bool
}

@Observable
final class AppModel {
    private let store: ExpenseStore?
    var storage: StorageReport
    var activeWallets: [Wallet] = []
    var allWallets: [Wallet] = []
    var categories: [Category] = []
    var settings = AppSettings.fresh
    var revision = 0
    var todayRequest: UUID?
    var tab: AppTab = .log
    var showingSettings = false
    var banner: BannerState?
    var repeatDraft: Transaction?
    var logSeed = LogSeed()
    var logSeedID = UUID()
    var loadError: String?
    var favouritePicker = false
    private var undoAddition: Transaction?
    private var undoTransaction: Transaction?
    private var lastAutoSaveKey: String?
    private var lastAutoSaveAt: Date?

    init() {
        let location = StoreLocation.resolve()
        if let opened = try? StoreHub.openShared() {
            store = opened
            storage = StoreSync.status(for: location)
            loadError = nil
        } else if let opened = try? ExpenseStore(directory: StoreLocation.sandboxDirectory()) {
            store = opened
            storage = StorageReport(mode: .local, groupID: nil)
            loadError = nil
        } else {
            store = nil
            storage = StorageReport(mode: .local, groupID: nil)
            loadError = "Tapbook couldn't open a folder to save expenses."
        }
        if store != nil {
            StoreHub.onMutation = { [weak self] in
                self?.reload()
            }
            reload()
        }
    }

    func reload() {
        guard let store else { return }
        allWallets = store.wallets(includeArchived: true)
        activeWallets = allWallets.filter { !$0.isArchived }
        categories = store.categories()
        settings = store.settings()
        let snapshot = store.widgetSnapshot(now: Date(), calendar: Calendars.expense())
        StoreSync.publish(snapshot)
        publishOptions()
        revision += 1
    }

    func publishOptions() {
        let prefs = UserDefaults.standard
        let options = WidgetOptions(hidden: prefs.object(forKey: "hideWidget") as? Bool ?? true,
            todayOnly: prefs.bool(forKey: "todayOnly"),
            accent: prefs.string(forKey: "accent") ?? "Mint",
            appearance: prefs.string(forKey: "tapbook.appearance") ?? "system",
            startDay: settings.cycleStartDay)
        do {
            let data = try JSONEncoder().encode(options)
            KeychainVault.publishWidgetPreferences(data)
            try data.write(to: WidgetOptions.url, options: .atomic)
            WidgetCenter.shared.reloadAllTimelines()
        } catch { show(error) }
    }

    func open(_ url: URL) {
        if url.scheme == "tapbook", url.host == "today" {
            showingSettings = false
            favouritePicker = false
            todayRequest = UUID()
            tab = .history
            return
        }
        if url.scheme == "tapbook", url.host == "favourites" {
            tab = .log
            favouritePicker = true
            return
        }
        guard let handoff = LogLink.handoff(url, categories: categories, wallets: allWallets) else { return }
        switch handoff {
        case let .prefill(seed):
            tab = .log
            logSeed = seed
            logSeedID = UUID()
            if let hint = seed.hint {
                banner = BannerState(message: hint, canUndo: false)
            }
        case let .save(draft):
            let key = url.absoluteString
            let now = Date()
            guard LogSaveDeduper.accept(key: key, now: now, previousKey: lastAutoSaveKey, previousAt: lastAutoSaveAt) else { return }
            do {
                try add(draft)
                lastAutoSaveKey = key
                lastAutoSaveAt = now
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } catch {
                show(error)
                tab = .log
            }
        }
    }

    func dismissBanner() {
        banner = nil
    }

    func savedEntry(_ id: String) -> Transaction? { store?.transaction(id: id) }

    func wallet(id: String) -> Wallet? {
        allWallets.first { $0.id == id }
    }

    func category(id: String) -> Category? {
        categories.first { $0.id == id }
    }

    func activeWalletID() -> String? {
        store?.activeWalletID()
    }

    func history(scope: HistoryScope, walletID: String?, search: String, now: Date = Date()) -> [Transaction] {
        guard let store else { return [] }
        let range = scope.range(now: now, startDay: settings.cycleStartDay, calendar: Calendars.expense())
        return store.transactions(range: range, walletID: walletID, categoryID: nil, search: search)
    }

    func transactions(in range: DateRange, walletID: String?, categoryID: String?) -> [Transaction] {
        store?.transactions(range: range, walletID: walletID, categoryID: categoryID, search: nil) ?? []
    }

    func analytics(period: AnalyticsPeriod, walletID: String?, now: Date = Date()) -> AnalyticsSnapshot {
        let calendar = Calendars.expense()
        let window = Analytics.queryWindow(
            period: period,
            startDay: settings.cycleStartDay,
            now: now,
            calendar: calendar
        )
        let transactions = store?.transactions(range: window, walletID: walletID, categoryID: nil, search: nil) ?? []
        let budget = store?.resolvedBudget(walletID: walletID, settings: settings)
        return Analytics.snapshot(
            period: period,
            transactions: transactions,
            categories: categories,
            monthlyBudget: budget,
            startDay: settings.cycleStartDay,
            now: now,
            calendar: calendar
        )
    }

    func markShortcutInstalled() {
        var next = settings
        next.shortcutInstalled = true
        save(settings: next)
    }

    func selectWallet(_ id: String) {
        var next = settings
        next.lastWalletID = id
        save(settings: next)
    }

    func save(settings: AppSettings) {
        guard let store else { return }
        do {
            try store.save(settings: settings)
            reload()
        } catch {
            show(error)
        }
    }

    @discardableResult
    func add(_ draft: TransactionDraft) throws -> Transaction {
        guard let store else { throw StoreError.invalid("Tapbook isn't ready.") }
        let transaction = try store.addTransaction(draft)
        let name = categories.first { $0.id == draft.categoryID }?.name ?? "expense"
        reload()
        undoAddition = store.transaction(id: transaction.id)
        let formatted = UserDefaults.standard.bool(forKey: "mask") ? "••••" : MoneyFormat.currency(transaction.amount, code: settings.currencyCode)
        let title = transaction.isCredit ? "Credit saved" : "Saved"
        banner = BannerState(message: "\(title) \(formatted) · \(name)", canUndo: true)
        return transaction
    }

    func update(_ transaction: Transaction) throws {
        guard let store else { throw StoreError.invalid("Tapbook isn't ready.") }
        try store.updateTransaction(transaction)
        reload()
        banner = BannerState(message: "Expense updated", canUndo: false)
    }

    func deleteTransaction(id: String) {
        guard let store, let removed = try? store.deleteTransaction(id: id) else { return }
        undoAddition = nil
        undoTransaction = removed
        banner = BannerState(message: "Expense deleted", canUndo: true)
        reload()
    }

    func undoDelete() {
        guard banner?.canUndo == true else { return }
        if let item = undoAddition, let store {
            undoAddition = nil
            guard store.transaction(id: item.id) == item else { dismissBanner(); return }
            do {
                _ = try store.deleteTransaction(id: item.id)
                reload()
                banner = BannerState(message: "Save undone", canUndo: false)
            } catch { show(error) }
            return
        }
        guard let store, let transaction = undoTransaction else { return }
        do { try store.restore(transaction) } catch { show(error); return }
        undoTransaction = nil
        banner = BannerState(message: "Restored", canUndo: false)
        reload()
    }

    func addWallet(name: String, emoji: String, colorHex: String, budget: Decimal?) throws {
        guard let store else { throw StoreError.invalid("Tapbook isn't ready.") }
        _ = try store.addWallet(name: name, emoji: emoji, colorHex: colorHex, budget: budget)
        reload()
    }

    func updateWallet(_ wallet: Wallet) throws {
        guard let store else { throw StoreError.invalid("Tapbook isn't ready.") }
        try store.updateWallet(wallet)
        reload()
    }

    func reorderWallets(_ ids: [String]) {
        guard let store else { return }
        try? store.reorderWallets(ids: ids)
        reload()
    }

    func setDefaultWallet(_ id: String) {
        guard let store else { return }
        try? store.setDefaultWallet(id: id)
        reload()
    }

    func setWalletArchived(id: String, archived: Bool) throws {
        guard let store else { throw StoreError.invalid("Tapbook isn't ready.") }
        try store.setWalletArchived(id: id, archived: archived)
        reload()
    }

    func deleteWallet(id: String) throws {
        guard let store else { throw StoreError.invalid("Tapbook isn't ready.") }
        try store.deleteWallet(id: id)
        reload()
    }

    func addCategory(name: String, emoji: String, colorHex: String) throws {
        guard let store else { throw StoreError.invalid("Tapbook isn't ready.") }
        _ = try store.addCategory(name: name, emoji: emoji, colorHex: colorHex)
        reload()
    }

    func updateCategory(_ category: Category) throws {
        guard let store else { throw StoreError.invalid("Tapbook isn't ready.") }
        try store.updateCategory(category)
        reload()
    }

    func reorderCategories(_ ids: [String]) {
        guard let store else { return }
        try? store.reorderCategories(ids: ids)
        reload()
    }

    func deleteCategory(id: String) throws {
        guard let store else { throw StoreError.invalid("Tapbook isn't ready.") }
        try store.deleteCategory(id: id)
        reload()
    }

    func makeCSV(span: ExportSpan, now: Date = Date()) throws -> URL {
        guard let store else { throw StoreError.invalid("Tapbook isn't ready.") }
        let calendar = Calendars.expense()
        let range = span.range(now: now, startDay: settings.cycleStartDay, calendar: calendar)
        let rows = store.transactions(range: range, walletID: nil, categoryID: nil, search: nil)
        let csv = CSVExporter.render(
            transactions: rows,
            wallets: allWallets,
            categories: categories,
            currencyCode: settings.currencyCode,
            calendar: calendar
        )
        return try ExportFiles.write(text: csv, name: "Tapbook.csv")
    }

    func makeBackup() throws -> URL {
        guard let store else { throw StoreError.invalid("Tapbook isn't ready.") }
        let data = try ArchiveCoding.encode(store.exportArchive())
        return try ExportFiles.write(data: data, name: "Tapbook.tapbook")
    }

    func restore(from url: URL) throws {
        guard let store else { throw StoreError.invalid("Tapbook isn't ready.") }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let archive = try ArchiveCoding.decode(data)
        try store.replace(with: archive)
        reload()
        banner = BannerState(message: "Backup restored", canUndo: false)
    }

    func show(_ error: Error) {
        banner = BannerState(message: error.localizedDescription, canUndo: false)
    }
}
