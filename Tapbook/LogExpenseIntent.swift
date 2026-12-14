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
            \.$note
            \.$wallet
            \.$date
        }
    }

    @Parameter(title: "Amount", description: "How much you spent.", requestValueDialog: IntentDialog("How much?"))
    var amount: Double?

    @Parameter(title: "Category", requestValueDialog: IntentDialog("Category"))
    var category: CategoryEntity?

    @Parameter(title: "Note", requestValueDialog: IntentDialog("Note (optional)"))
    var note: String?

    @Parameter(title: "Wallet", description: "Uses your default wallet when this is left empty.")
    var wallet: WalletEntity?

    @Parameter(title: "Date", description: "Uses the current time when this is left empty.")
    var date: Date?

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = try StoreHub.openShared()
        let resolvedAmount: Double
        if let amount, amount > 0 {
            resolvedAmount = amount
        } else {
            resolvedAmount = try await $amount.requestValue(IntentDialog("How much?"))
        }
        let resolvedCategory: CategoryEntity
        if let category {
            resolvedCategory = category
        } else {
            resolvedCategory = try await $category.requestValue(IntentDialog("Category"))
        }
        var noteText = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let needsNote = resolvedCategory.name.compare("Other", options: .caseInsensitive) == .orderedSame
        if needsNote && noteText.isEmpty {
            noteText = try await $note.requestValue(IntentDialog("Note (optional)"))
            noteText = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let message = try ExpenseLogger.commit(
            amount: resolvedAmount,
            categoryID: resolvedCategory.id,
            walletID: wallet?.id,
            note: noteText,
            occurredAt: date,
            store: store
        )
        WidgetCenter.shared.reloadAllTimelines()
        return .result(dialog: IntentDialog(stringLiteral: message))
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
