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
    private var store: ExpenseStore?
    @ObservationIgnored private var cache = [Query: [Transaction]]()
    private struct Query: Hashable {
        let start, end: Date?
        let wallet, category, search: String?
    }
    var restoreID = UUID()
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
    var canRecover: Bool { store == nil && !StoreContinuity.exists(StoreLocation.resolve().directory) }
    var favouritePicker = false
    private var undoAddition: Transaction?
    private var undoTransaction: Transaction?
    private var lastAutoSaveKey: String?
    private var lastAutoSaveAt: Date?

    init() {
        storage = StorageReport(mode: .local, groupID: nil)
        retry()
    }

    func retry() {
        do {
            store = try StoreHub.openShared()
            storage = StoreSync.status(for: StoreLocation.resolve())
            StoreHub.onMutation = { [weak self] in self?.reload() }
            reload()
        } catch { loadError = error.localizedDescription }
    }

    func reload() {
        guard let store else { return }
        do {
            let (wallets, groups, preferences, snapshot) = try store.checkedLists()
            cache.removeAll()
            allWallets = wallets
            activeWallets = wallets.filter { !$0.isArchived }
            categories = groups
            settings = preferences
            loadError = nil
            StoreSync.publish(snapshot)
            publishOptions()
            revision += 1
        } catch { loadError = error.localizedDescription }
    }

    private func rows(_ range: DateRange?, _ wallet: String?, _ category: String?, _ search: String?) -> [Transaction] {
        let _ = revision
        let key = Query(start: range?.start, end: range?.end, wallet: wallet, category: category, search: search)
        if let hit = cache[key] { return hit }
        guard let store else { return [] }
        do {
            let result = try store.checkedRows(range: range, walletID: wallet, categoryID: category, search: search)
            if cache.count >= 12 { cache.removeAll() }
            cache[key] = result
            return result
        } catch {
            DispatchQueue.main.async { [weak self] in self?.loadError = error.localizedDescription }
            return []
        }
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
        let range = scope.range(now: now, startDay: settings.cycleStartDay, calendar: Calendars.expense())
        return rows(range, walletID, nil, search)
    }

    func transactions(in range: DateRange, walletID: String?, categoryID: String?) -> [Transaction] {
        rows(range, walletID, categoryID, nil)
    }

    func analytics(period: AnalyticsPeriod, walletID: String?, now: Date = Date()) -> AnalyticsSnapshot {
        let calendar = Calendars.expense()
        let window = Analytics.queryWindow(
            period: period,
            startDay: settings.cycleStartDay,
            now: now,
            calendar: calendar
        )
        let transactions = rows(window, walletID, nil, nil)
        let budget: Decimal?
        if settings.budgetScope == .overall {
            budget = walletID == nil ? settings.monthlyBudget : nil
        } else if let walletID {
            budget = activeWallets.first { $0.id == walletID }?.budgetAmount
        } else {
            let amounts = activeWallets.compactMap(\.budgetAmount)
            budget = amounts.isEmpty ? nil : amounts.reduce(0, +)
        }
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
        } catch {
            show(error)
        }
    }

    @discardableResult
    func add(_ draft: TransactionDraft) throws -> Transaction {
        guard let store else { throw StoreError.invalid("Tapbook isn't ready.") }
        let transaction = try store.addTransaction(draft)
        let name = categories.first { $0.id == draft.categoryID }?.name ?? "expense"
        undoAddition = store.transaction(id: transaction.id)
        let formatted = UserDefaults.standard.bool(forKey: "mask") ? "••••" : MoneyFormat.currency(transaction.amount, code: settings.currencyCode)
        let title = transaction.isCredit ? "Credit saved" : "Saved"
        banner = BannerState(message: "\(title) \(formatted) · \(name)", canUndo: true)
        return transaction
    }

    func update(_ transaction: Transaction) throws {
        guard let store else { throw StoreError.invalid("Tapbook isn't ready.") }
        try store.updateTransaction(transaction)
        banner = BannerState(message: "Expense updated", canUndo: false)
    }

    func deleteTransaction(id: String) {
        guard let store else { return }
        let removed: Transaction
        do {
            guard let item = try store.deleteTransaction(id: id) else { return }
            removed = item
        } catch { show(error); return }
        undoAddition = nil
        undoTransaction = removed
        banner = BannerState(message: "Expense deleted", canUndo: true)
    }

    func undoDelete() {
        guard banner?.canUndo == true else { return }
        if let item = undoAddition, let store {
            undoAddition = nil
            guard store.transaction(id: item.id) == item else { dismissBanner(); return }
            do {
                _ = try store.deleteTransaction(id: item.id)
                banner = BannerState(message: "Save undone", canUndo: false)
            } catch { show(error) }
            return
        }
        guard let store, let transaction = undoTransaction else { return }
        do { try store.restore(transaction) } catch { show(error); return }
        undoTransaction = nil
        banner = BannerState(message: "Restored", canUndo: false)
    }

    func addWallet(name: String, emoji: String, colorHex: String, budget: Decimal?) throws {
        guard let store else { throw StoreError.invalid("Tapbook isn't ready.") }
        _ = try store.addWallet(name: name, emoji: emoji, colorHex: colorHex, budget: budget)
    }

    func updateWallet(_ wallet: Wallet) throws {
        guard let store else { throw StoreError.invalid("Tapbook isn't ready.") }
        try store.updateWallet(wallet)
    }

    func reorderWallets(_ ids: [String]) {
        guard let store else { return }
        do { try store.reorderWallets(ids: ids) } catch { show(error) }
    }

    func setDefaultWallet(_ id: String) {
        guard let store else { return }
        do { try store.setDefaultWallet(id: id) } catch { show(error) }
    }

    func setWalletArchived(id: String, archived: Bool) throws {
        guard let store else { throw StoreError.invalid("Tapbook isn't ready.") }
        try store.setWalletArchived(id: id, archived: archived)
    }

    func deleteWallet(id: String) throws {
        guard let store else { throw StoreError.invalid("Tapbook isn't ready.") }
        try store.deleteWallet(id: id)
    }

    func addCategory(name: String, emoji: String, colorHex: String) throws {
        guard let store else { throw StoreError.invalid("Tapbook isn't ready.") }
        _ = try store.addCategory(name: name, emoji: emoji, colorHex: colorHex)
    }

    func updateCategory(_ category: Category) throws {
        guard let store else { throw StoreError.invalid("Tapbook isn't ready.") }
        try store.updateCategory(category)
    }

    func reorderCategories(_ ids: [String]) {
        guard let store else { return }
        do { try store.reorderCategories(ids: ids) } catch { show(error) }
    }

    func deleteCategory(id: String) throws {
        guard let store else { throw StoreError.invalid("Tapbook isn't ready.") }
        try store.deleteCategory(id: id)
    }

    func makeCSV(span: ExportSpan, now: Date = Date()) throws -> URL {
        guard let store else { throw StoreError.invalid("Tapbook isn't ready.") }
        let calendar = Calendars.expense()
        let range = span.range(now: now, startDay: settings.cycleStartDay, calendar: calendar)
        let rows = try store.checkedRows(range: range, walletID: nil, categoryID: nil, search: nil)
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
        let data = try PortablePreferences.backup(store)
        return try ExportFiles.write(data: data, name: "Tapbook-\(Int(Date().timeIntervalSince1970)).tapbook")
    }

    func restore(from url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        try PortablePreferences.restore(data, store: store)
        showingSettings = false
        undoAddition = nil
        undoTransaction = nil
        restoreID = UUID()
        if store == nil { retry() }
        banner = BannerState(message: "Backup restored", canUndo: false)
    }

    func show(_ error: Error) {
        banner = BannerState(message: error.localizedDescription, canUndo: false)
    }
}
