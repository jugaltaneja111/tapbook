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
            resolvedAmount = try await $amount.requestValue(IntentDialog("How much did you spend?"))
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

enum ExpenseOperation: String, AppEnum {
    case proceed, add, subtract
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Next step")
    static var caseDisplayRepresentations: [ExpenseOperation: DisplayRepresentation] = [
        .proceed: "Continue to category",
        .add: "+ Add",
        .subtract: "− Subtract"
    ]
}

struct CalculatedExpenseIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Calculated Expense"
    static var description = IntentDescription("Enter an amount or add and subtract amounts before logging.")
    static var openAppWhenRun: Bool = false
    static var isDiscoverable: Bool = true
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    static var parameterSummary: some ParameterSummary {
        Summary("Calculate expense for \(\.$category) · \(\.$note)") {
            \.$expression
            \.$wallet
            \.$date
        }
    }

    @Parameter(title: "Amount")
    var firstAmount: Double?

    @Parameter(title: "Next step")
    var operation: ExpenseOperation?

    @Parameter(title: "Next amount")
    var operand: Double?

    @Parameter(title: "Preset calculation", description: "Leave empty for the numeric keypad.")
    var expression: String?

    private func checkedAmount(_ value: Double, digits: Int) throws -> Decimal {
        guard value.isFinite, value > 0, value < 1_000_000_000_000 else {
            throw StoreError.invalid("Enter a positive amount below one trillion.")
        }
        let amount = MoneyMath.decimal(from: value, scale: digits)
        guard NSDecimalNumber(decimal: amount).doubleValue == value else {
            throw StoreError.invalid("Too many decimal places for this currency.")
        }
        return amount
    }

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
        let currency = store.settings().currencyCode
        let digits = MoneyFormat.fractionDigits(for: currency)
        let resolvedAmount: Double
        if let expression, !expression.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedAmount = try ShortcutCalculation.amount(expression, digits: digits)
        } else {
            let first = try await $firstAmount.requestValue(IntentDialog("How much did you spend?"))
            var total = try checkedAmount(first, digits: digits)
            while true {
                try Task.checkCancellation()
                let formatted = MoneyFormat.currency(total, code: currency, locale: .current)
                let choice = try await $operation.requestValue(IntentDialog(stringLiteral: "Total: " + formatted))
                if choice == .proceed { break }
                let question: IntentDialog = choice == .add ? "How much would you like to add?" : "How much would you like to subtract?"
                let next = try await $operand.requestValue(question)
                let value = try checkedAmount(next, digits: digits)
                total += choice == .add ? value : -value
                guard total > 0, total < 1_000_000_000_000 else {
                    throw StoreError.invalid("The total must stay positive and below one trillion.")
                }
            }
            resolvedAmount = try ShortcutCalculation.amount(NSDecimalNumber(decimal: total).stringValue, digits: digits)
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
