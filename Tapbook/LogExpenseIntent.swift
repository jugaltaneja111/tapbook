import AppIntents
import Foundation
import WidgetKit

struct CategoryEntity: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Category")
    static var defaultQuery = CategoryEntityQuery()

    var id: String
    var name: String
    var emoji: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: LocalizedStringResource(stringLiteral: "\(emoji) \(name)"))
    }

    init(_ category: Category) {
        id = category.id
        name = category.name
        emoji = category.emoji
    }
}

struct CategoryEntityQuery: EntityQuery, EntityStringQuery {
    func entities(for identifiers: [CategoryEntity.ID]) async throws -> [CategoryEntity] {
        let store = try StoreHub.openShared()
        return store.categories().filter { identifiers.contains($0.id) }.map(CategoryEntity.init)
    }

    func suggestedEntities() async throws -> [CategoryEntity] {
        try StoreHub.openShared().categories().map(CategoryEntity.init)
    }

    func entities(matching string: String) async throws -> [CategoryEntity] {
        let needle = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return try StoreHub.openShared().categories().filter { category in
            needle.isEmpty || category.name.lowercased().contains(needle)
        }.map(CategoryEntity.init)
    }
}

struct WalletEntity: AppEntity {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Wallet")
    static var defaultQuery = WalletEntityQuery()

    var id: String
    var name: String
    var emoji: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: LocalizedStringResource(stringLiteral: "\(emoji) \(name)"))
    }

    init(_ wallet: Wallet) {
        id = wallet.id
        name = wallet.name
        emoji = wallet.emoji
    }
}

struct WalletEntityQuery: EntityQuery, EntityStringQuery {
    func entities(for identifiers: [WalletEntity.ID]) async throws -> [WalletEntity] {
        let store = try StoreHub.openShared()
        return store.wallets(includeArchived: false).filter { identifiers.contains($0.id) }.map(WalletEntity.init)
    }

    func suggestedEntities() async throws -> [WalletEntity] {
        try StoreHub.openShared().wallets(includeArchived: false).map(WalletEntity.init)
    }

    func entities(matching string: String) async throws -> [WalletEntity] {
        let needle = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return try StoreHub.openShared().wallets(includeArchived: false).filter { wallet in
            needle.isEmpty || wallet.name.lowercased().contains(needle)
        }.map(WalletEntity.init)
    }
}

struct LogExpenseIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Expense"
    static var description = IntentDescription("Logs an expense without opening Tapbook.")
    static var openAppWhenRun: Bool = false
    static var isDiscoverable: Bool = true
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$amount) for \(\.$category)") {
            \.$wallet
            \.$note
        }
    }

    @Parameter(title: "Amount", description: "How much you spent.")
    var amount: Double

    @Parameter(title: "Category")
    var category: CategoryEntity

    @Parameter(title: "Wallet", description: "Uses your default wallet when this is left empty.")
    var wallet: WalletEntity?

    @Parameter(title: "Note")
    var note: String?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let message = try ExpenseLogger.commit(
            amount: amount,
            categoryID: category.id,
            walletID: wallet?.id,
            note: note
        )
        return .result(dialog: IntentDialog(stringLiteral: message))
    }
}

enum ExpenseLogger {
    static func commit(amount: Double, categoryID: String, walletID: String?, note: String?) throws -> String {
        let store = try StoreHub.openShared()
        let settings = store.settings()
        let scale = MoneyFormat.fractionDigits(for: settings.currencyCode)
        let decimal = MoneyMath.decimal(from: amount, scale: scale)
        guard decimal > 0 else {
            throw StoreError.invalid("Enter an amount greater than zero.")
        }
        let resolvedWallet = walletID ?? store.activeWalletID()
        guard let resolvedWallet else {
            throw StoreError.invalid("Add a wallet in Tapbook first.")
        }
        guard store.categories().contains(where: { $0.id == categoryID }) else {
            throw StoreError.invalid("That category is no longer in Tapbook.")
        }
        let draft = TransactionDraft(
            walletID: resolvedWallet,
            categoryID: categoryID,
            amount: decimal,
            isCredit: false,
            note: note ?? "",
            occurredAt: Date(),
            source: TransactionSource.siri
        )
        _ = try store.addTransaction(draft)
        StoreSync.publish(store.widgetSnapshot(now: Date(), calendar: Calendars.expense()))
        WidgetCenter.shared.reloadAllTimelines()
        let name = store.categories().first { $0.id == categoryID }?.name ?? "Tapbook"
        return "Logged \(MoneyFormat.currency(decimal, code: settings.currencyCode)) to \(name)"
    }
}

struct TapbookShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: LogExpenseIntent(),
            phrases: [
                "Log expense in \(.applicationName)",
                "Add expense in \(.applicationName)",
                "Log an expense with \(.applicationName)"
            ],
            shortTitle: "Log Expense",
            systemImageName: "plus.circle.fill"
        )
    }
}
