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
        Summary("Log \(\.$amount) for \(\.$category) · \(\.$note)") {
            \.$wallet
            \.$date
        }
    }

    @Parameter(title: "Amount", description: "How much you spent.")
    var amount: Double?

    @Parameter(title: "Category")
    var category: CategoryEntity?

    @Parameter(title: "Note")
    var note: String?

    @Parameter(title: "Wallet", description: "Uses your default wallet when this is left empty.")
    var wallet: WalletEntity?

    @Parameter(title: "Date", description: "Uses the current time when this is left empty.")
    var date: Date?

    func perform() async throws -> some IntentResult {
        let store = try StoreHub.openShared()
        // Ask here, in this order. Shortcuts asks an "Ask Each Time" field before perform,
        // so those fields must stay empty in the shortcut or the note can appear first.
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
        // A cancelled prompt must stop the action before any write.
        let supplied = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let needsNote = resolvedCategory.name.caseInsensitiveCompare("Other") == .orderedSame
        let noteText: String
        if supplied.isEmpty {
            let prompt: IntentDialog = needsNote ? "Add a note for Other" : "Note (optional)"
            noteText = try await $note.requestValue(prompt)
        } else {
            noteText = supplied
        }
        try Task.checkCancellation()
        try ExpenseLogger.commit(
            amount: resolvedAmount,
            categoryID: resolvedCategory.id,
            walletID: wallet?.id,
            note: noteText,
            occurredAt: date,
            store: store
        )
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

struct CalculatedExpenseIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Calculated Expense"
    static var description = IntentDescription("Enter an amount or add and subtract amounts before logging.")
    static var openAppWhenRun: Bool = false
    static var isDiscoverable: Bool = true
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$expression) for \(\.$category) · \(\.$note)") {
            \.$wallet
            \.$date
        }
    }

    @Parameter(title: "Expression", description: "For example, 250 + 180 - 30")
    var expression: String?

    @Parameter(title: "Category")
    var category: CategoryEntity?

    @Parameter(title: "Note")
    var note: String?

    @Parameter(title: "Wallet", description: "Uses your default wallet when this is left empty.")
    var wallet: WalletEntity?

    @Parameter(title: "Date", description: "Uses the current time when this is left empty.")
    var date: Date?

    func perform() async throws -> some IntentResult {
        let store = try StoreHub.openShared()
        let input: String
        if let expression, !expression.isEmpty {
            input = expression
        } else {
            input = try await $expression.requestValue(IntentDialog("Amount or calculation (250 + 180 - 30)"))
        }
        let resolvedAmount = try ShortcutCalculation.amount(input, digits: MoneyFormat.fractionDigits(for: store.settings().currencyCode))
        let resolvedCategory: CategoryEntity
        if let category {
            resolvedCategory = category
        } else {
            resolvedCategory = try await $category.requestValue(IntentDialog("Category"))
        }
        // A cancelled prompt must stop the action before any write.
        let supplied = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let needsNote = resolvedCategory.name.caseInsensitiveCompare("Other") == .orderedSame
        let noteText: String
        if supplied.isEmpty {
            let prompt: IntentDialog = needsNote ? "Add a note for Other" : "Note (optional)"
            noteText = try await $note.requestValue(prompt)
        } else {
            noteText = supplied
        }
        try Task.checkCancellation()
        try ExpenseLogger.commit(
            amount: resolvedAmount,
            categoryID: resolvedCategory.id,
            walletID: wallet?.id,
            note: noteText,
            occurredAt: date,
            store: store
        )
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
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
        AppShortcut(
            intent: CalculatedExpenseIntent(),
            phrases: ["Log calculated expense in \(.applicationName)"],
            shortTitle: "Log Calculated Expense",
            systemImageName: "plus.forwardslash.minus"
        )
    }
}
