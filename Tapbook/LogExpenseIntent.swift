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

    func perform() async throws -> some IntentResult & ProvidesDialog {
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
        let noteText = await resolveNote(for: resolvedCategory.name)
        if resolvedCategory.name.compare("Other", options: .caseInsensitive) == .orderedSame && noteText.isEmpty {
            return .result(dialog: IntentDialog("Add a note for Other"))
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

    /// Shortcuts does not ask for an optional parameter that was left empty. Ask after the category.
    private func resolveNote(for categoryName: String) async -> String {
        var text = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if note == nil || text.isEmpty {
            text = await promptNote("Note (optional)") ?? ""
        }
        let needsNote = categoryName.compare("Other", options: .caseInsensitive) == .orderedSame
        var attempts = 0
        while needsNote && text.isEmpty && attempts < 4 {
            attempts += 1
            guard let answer = await promptNote("Add a note for Other") else { return "" }
            text = answer
        }
        return text
    }

    private func promptNote(_ prompt: String) async -> String? {
        do {
            let value = try await $note.requestValue(IntentDialog(stringLiteral: prompt))
            return value.trimmingCharacters(in: .whitespacesAndNewlines)
        } catch {
            return nil
        }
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
