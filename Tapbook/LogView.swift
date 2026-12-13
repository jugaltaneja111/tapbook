import SwiftUI

private enum LogDay: Hashable {
    case today
    case yesterday
    case custom(Date)
}

struct LogView: View {
    @Environment(AppModel.self) private var model
    @State private var amountText = "0"
    @State private var noteText = ""
    @State private var isCredit = false
    @State private var walletID: String?
    @State private var categoryID: String?
    @State private var logDay: LogDay = .today
    @State private var customDate = Date()
    @State private var pickingDate = false
    @State private var keyCount = 0
    @State private var saveCount = 0
    @FocusState private var noteFocused: Bool

    var body: some View {
        let _ = model.revision
        let digits = MoneyFormat.fractionDigits(for: model.settings.currencyCode)
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Text("Tapbook")
                            .font(.system(size: 22, weight: .bold, design: .serif))
                        Spacer()
                        SettingsGear()
                    }
                    walletRow
                    VStack(spacing: 4) {
                        Text("How much?")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(Theme.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(CurrencyCatalog.symbol(for: model.settings.currencyCode))
                                .font(.system(size: 34, weight: .medium, design: .serif))
                            Text(amountText)
                                .font(.system(size: 68, weight: .semibold, design: .serif))
                                .contentTransition(.numericText())
                                .minimumScaleFactor(0.4)
                                .lineLimit(1)
                        }
                        .foregroundStyle(isCredit ? Theme.credit : Theme.text)
                        .frame(maxWidth: .infinity)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Amount \(amountText)")
                    categoryRow
                    TextField("Add a note", text: $noteText)
                        .focused($noteFocused)
                        .multilineTextAlignment(.center)
                        .font(.body)
                        .foregroundStyle(Theme.text)
                        .padding(.vertical, 8)
                    optionRow
                }
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.interactively)
            if !noteFocused {
                Keypad(fractionDigits: digits, keyHeight: 54) { key in
                    amountText = AmountEntry.apply(key, to: amountText, fractionDigits: digits)
                    keyCount += 1
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
                saveButton
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
            }
        }
        .readable()
        .sensoryFeedback(.impact(weight: .light), trigger: keyCount)
        .sensoryFeedback(.success, trigger: saveCount)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { noteFocused = false }
            }
        }
        .onAppear(perform: prepare)
        .onChange(of: model.logSeedID) { _, _ in applySeed() }
        .onChange(of: model.revision) { _, _ in keepSelection() }
        .sheet(isPresented: $pickingDate) {
            NavigationStack {
                DatePicker("Date", selection: $customDate, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .padding()
                    .navigationTitle("Date")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") {
                                logDay = .custom(customDate)
                                pickingDate = false
                            }
                        }
                    }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private var walletRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.activeWallets) { wallet in
                    let selected = wallet.id == walletID
                    Button {
                        walletID = wallet.id
                        model.selectWallet(wallet.id)
                    } label: {
                        HStack(spacing: 6) {
                            Text(wallet.emoji)
                            Text(wallet.name)
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .foregroundStyle(selected ? Color.black : Theme.text)
                        .background(selected ? Color.white : Theme.card, in: Capsule())
                        .overlay(
                            Capsule().stroke(Color(hex: wallet.colorHex).opacity(selected ? 0 : 0.8), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var categoryRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(model.categories) { category in
                    let selected = category.id == categoryID
                    let color = Color(hex: category.colorHex)
                    Button {
                        categoryID = category.id
                    } label: {
                        HStack(spacing: 6) {
                            Text(category.emoji)
                            Text(category.name)
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .foregroundStyle(Theme.text)
                        .background(selected ? color.opacity(0.22) : Theme.card, in: Capsule())
                        .overlay(Capsule().stroke(selected ? color : Color.clear, lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var optionRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
            dayButton("Today", selected: isToday) { logDay = .today }
            dayButton("Yesterday", selected: isYesterday) { logDay = .yesterday }
            dayButton(customTitle, selected: isCustom) {
                if case let .custom(date) = logDay { customDate = date }
                pickingDate = true
            }
            Button {
                isCredit.toggle()
            } label: {
                Text("Credit")
                    .font(.system(size: 14, weight: .bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .foregroundStyle(isCredit ? Color.black : Theme.credit)
                    .background(isCredit ? Theme.credit : Theme.card, in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isCredit ? .isSelected : [])
            }
        }
    }

    private var saveButton: some View {
        let enabled = AmountEntry.decimal(from: amountText) > 0 && walletID != nil && categoryID != nil
        return Button(action: save) {
            Text(isCredit ? "Save credit" : "Save")
                .font(.system(size: 18, weight: .bold))
                .frame(maxWidth: .infinity)
                .frame(height: 56)
                .foregroundStyle(Color.black)
                .background(Color.white, in: Capsule())
        }
        .buttonStyle(PressStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
    }

    private func dayButton(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .foregroundStyle(selected ? Color.black : Theme.secondary)
                .background(selected ? Color.white : Theme.card, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var isToday: Bool {
        if case .today = logDay { return true }
        return false
    }

    private var isYesterday: Bool {
        if case .yesterday = logDay { return true }
        return false
    }

    private var isCustom: Bool {
        if case .custom = logDay { return true }
        return false
    }

    private var customTitle: String {
        if case let .custom(date) = logDay {
            return date.formatted(.dateTime.day().month(.abbreviated))
        }
        return "Pick Date"
    }

    private func prepare() {
        if walletID == nil { walletID = model.activeWalletID() ?? model.activeWallets.first?.id }
        if categoryID == nil { categoryID = model.categories.first?.id }
        applySeed()
    }

    private func keepSelection() {
        if let walletID, model.activeWallets.contains(where: { $0.id == walletID }) == false {
            self.walletID = model.activeWalletID()
        }
        if let categoryID, model.categories.contains(where: { $0.id == categoryID }) == false {
            self.categoryID = model.categories.first?.id
        }
    }

    private func applySeed() {
        let seed = model.logSeed
        let digits = MoneyFormat.fractionDigits(for: model.settings.currencyCode)
        if let amount = seed.amountText {
            amountText = AmountEntry.sanitize(amount, fractionDigits: digits)
        }
        if let note = seed.note { noteText = note }
        if let credit = seed.isCredit { isCredit = credit }
        if let wanted = seed.category?.trimmingCharacters(in: .whitespacesAndNewlines), !wanted.isEmpty {
            if let match = model.categories.first(where: { $0.id == wanted || $0.name.compare(wanted, options: .caseInsensitive) == .orderedSame }) {
                categoryID = match.id
            }
        }
        if let wanted = seed.wallet?.trimmingCharacters(in: .whitespacesAndNewlines), !wanted.isEmpty {
            if let match = model.activeWallets.first(where: { $0.id == wanted || $0.name.compare(wanted, options: .caseInsensitive) == .orderedSame }) {
                walletID = match.id
            }
        }
    }

    private func occurredAt() -> Date {
        let calendar = Calendars.expense()
        let now = Date()
        switch logDay {
        case .today:
            return now
        case .yesterday:
            let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
            return BudgetCycle.noon(on: yesterday, calendar: calendar)
        case let .custom(date):
            return BudgetCycle.noon(on: date, calendar: calendar)
        }
    }

    private func save() {
        guard let walletID, let categoryID else { return }
        let amount = AmountEntry.decimal(from: amountText)
        guard amount > 0 else { return }
        let draft = TransactionDraft(
            walletID: walletID,
            categoryID: categoryID,
            amount: amount,
            isCredit: isCredit,
            note: noteText,
            occurredAt: occurredAt(),
            source: TransactionSource.app
        )
        do {
            try model.add(draft)
            amountText = "0"
            noteText = ""
            isCredit = false
            logDay = .today
            noteFocused = false
            saveCount += 1
        } catch {
            model.show(error)
        }
    }
}
