import SwiftUI

struct EditTransactionView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var amountText: String
    @State private var note: String
    @State private var isCredit: Bool
    @State private var walletID: String
    @State private var categoryID: String
    @State private var occurredAt: Date
    @State private var errorText: String?
    private let transactionID: String
    private let createdAt: Date
    private let source: String

    init(transaction: Transaction) {
        transactionID = transaction.id
        createdAt = transaction.createdAt
        source = transaction.source
        _amountText = State(initialValue: DecimalCoding.encode(transaction.amount))
        _note = State(initialValue: transaction.note)
        _isCredit = State(initialValue: transaction.isCredit)
        _walletID = State(initialValue: transaction.walletID)
        _categoryID = State(initialValue: transaction.categoryID)
        _occurredAt = State(initialValue: transaction.occurredAt)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Amount") {
                    TextField("Amount", text: $amountText)
                        .keyboardType(.decimalPad)
                    Toggle("Credit", isOn: $isCredit)
                        .tint(Theme.credit)
                }
                Section("Details") {
                    Picker("Category", selection: $categoryID) {
                        ForEach(model.categories) { category in
                            Text("\(category.emoji) \(category.name)").tag(category.id)
                        }
                    }
                    Picker("Wallet", selection: $walletID) {
                        ForEach(model.allWallets) { wallet in
                            Text("\(wallet.emoji) \(wallet.name)").tag(wallet.id)
                        }
                    }
                    TextField("Note (needed)", text: $note)
                    DatePicker("Date", selection: $occurredAt, displayedComponents: [.date, .hourAndMinute])
                }
                if let errorText {
                    Text(errorText)
                        .foregroundStyle(Theme.destructive)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                }
            }
        }
    }

    private func save() {
        let digits = MoneyFormat.fractionDigits(for: model.settings.currencyCode)
        let amount = AmountEntry.decimal(from: AmountEntry.sanitize(amountText, fractionDigits: digits))
        guard amount > 0 else {
            errorText = "Enter an amount greater than zero."
            return
        }
        // Every category needs a note, including entries saved before notes were required.
        guard NoteRule.isSatisfied(note) else {
            errorText = NoteRule.missingMessage
            return
        }
        let updated = Transaction(
            id: transactionID,
            walletID: walletID,
            categoryID: categoryID,
            amount: amount,
            isCredit: isCredit,
            note: NoteRule.cleaned(note),
            occurredAt: occurredAt,
            createdAt: createdAt,
            updatedAt: Date(),
            source: source
        )
        do {
            try model.update(updated)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}
