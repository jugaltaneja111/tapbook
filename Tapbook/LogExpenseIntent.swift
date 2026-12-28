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

    @Parameter(title: "Wallet", description: "Leave empty to follow Tapbook’s wallet preference.")
    var wallet: WalletEntity?

    @Parameter(title: "Date", description: "Uses the current time when this is left empty.")
    var date: Date?

    func perform() async throws -> some IntentResult {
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
            resolvedCategory = try await $category.requestValue(IntentDialog("What did you spend on?"))
        }
        let store = try StoreHub.openShared()
        let available = store.wallets(includeArchived: false)
        let ask = UserDefaults.standard.object(forKey: "askWallet") as? Bool ?? true
        let walletID: String?
        switch WalletChoice.resolve(fixed: wallet?.id, active: available.map(\.id), ask: ask) {
        case .choose:
            let selection = try await $wallet.requestValue(IntentDialog("How did you pay?"))
            walletID = selection.id
        case .use(let id): walletID = id
        case .unavailable: throw StoreError.invalid("Choose an active wallet in Tapbook.")
        }
        // The Shortcut asks for a note on every category, but the note is optional, so a blank
        // answer saves. A cancelled prompt must stop the action before any write.
        var noteText = NoteRule.cleaned(note)
        if noteText.isEmpty {
            let answer: String = try await $note.requestValue(IntentDialog("Note (optional)"))
            noteText = NoteRule.cleaned(answer)
        }
        try Task.checkCancellation()
        let outcome = try ExpenseLogger.commit(
            amount: resolvedAmount,
            categoryID: resolvedCategory.id,
            walletID: walletID,
            note: noteText,
            occurredAt: date,
            store: store
        )
        // Success finishes silently. A repeat that was not written must not look like a save.
        guard outcome.saved else { throw StoreError.invalid(outcome.message) }
        WidgetCenter.shared.reloadAllTimelines()
        // Start the upload now. If iOS stops the app first, the expense waits in the change list.
        Task { @MainActor in CloudSync.shared.syncSoon(after: 0) }
        return .result()
    }
}

// Keep the identifier for existing user-created shortcuts only.
struct CalculatedExpenseIntent: AppIntent {
    static var title: LocalizedStringResource = "Log Expense (Legacy)"
    static var description = IntentDescription("Keeps previously saved calculator shortcuts working with numeric entry. Use Log Expense for new shortcuts.")
    static var openAppWhenRun: Bool = false
    static var isDiscoverable: Bool = true
    static var authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$firstAmount) for \(\.$category) · \(\.$note)") {
            \.$expression
            \.$wallet
            \.$date
        }
    }

    @Parameter(title: "Amount", description: "How much you spent.")
    var firstAmount: Double?

    // Preserve explicit presets saved by 2.1 without prompting for text.
    @Parameter(title: "Preset calculation")
    var expression: String?

    @Parameter(title: "Category")
    var category: CategoryEntity?

    @Parameter(title: "Note")
    var note: String?

    @Parameter(title: "Wallet", description: "Leave empty to follow Tapbook’s wallet preference.")
    var wallet: WalletEntity?

    @Parameter(title: "Date", description: "Uses the current time when this is left empty.")
    var date: Date?

    func perform() async throws -> some IntentResult {
        // Ask here, in this order. Shortcuts asks an "Ask Each Time" field before perform,
        // so those fields must stay empty in the shortcut or the note can appear first.
        let resolvedAmount: Double
        if let expression, !expression.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let code = try StoreHub.openShared().settings().currencyCode
            resolvedAmount = try ShortcutCalculation.amount(expression, digits: MoneyFormat.fractionDigits(for: code))
        } else if let firstAmount, firstAmount > 0 {
            resolvedAmount = firstAmount
        } else {
            resolvedAmount = try await $firstAmount.requestValue(IntentDialog("How much did you spend?"))
        }
        let resolvedCategory: CategoryEntity
        if let category {
            resolvedCategory = category
        } else {
            resolvedCategory = try await $category.requestValue(IntentDialog("What did you spend on?"))
        }
        let store = try StoreHub.openShared()
        let available = store.wallets(includeArchived: false)
        let ask = UserDefaults.standard.object(forKey: "askWallet") as? Bool ?? true
        let walletID: String?
        switch WalletChoice.resolve(fixed: wallet?.id, active: available.map(\.id), ask: ask) {
        case .choose:
            let selection = try await $wallet.requestValue(IntentDialog("How did you pay?"))
            walletID = selection.id
        case .use(let id): walletID = id
        case .unavailable: throw StoreError.invalid("Choose an active wallet in Tapbook.")
        }
        // The Shortcut asks for a note on every category, but the note is optional, so a blank
        // answer saves. A cancelled prompt must stop the action before any write.
        var noteText = NoteRule.cleaned(note)
        if noteText.isEmpty {
            let answer: String = try await $note.requestValue(IntentDialog("Note (optional)"))
            noteText = NoteRule.cleaned(answer)
        }
        try Task.checkCancellation()
        let outcome = try ExpenseLogger.commit(
            amount: resolvedAmount,
            categoryID: resolvedCategory.id,
            walletID: walletID,
            note: noteText,
            occurredAt: date,
            store: store
        )
        // Success finishes silently. A repeat that was not written must not look like a save.
        guard outcome.saved else { throw StoreError.invalid(outcome.message) }
        WidgetCenter.shared.reloadAllTimelines()
        // Start the upload now. If iOS stops the app first, the expense waits in the change list.
        Task { @MainActor in CloudSync.shared.syncSoon(after: 0) }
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
    }
}
