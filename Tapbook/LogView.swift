import SwiftUI

private enum LogDay: Hashable {
    case today
    case yesterday
    case custom(Date)
}

struct LogView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("tapbook.stars") private var stars = ""
    @AppStorage("tapbook.calc") private var calculator = false
    @AppStorage("tap.order") private var order = "manual"
    @AppStorage("tap.recall") private var recall = false
    @AppStorage("tap.welcomeSeen") private var welcomeSeen = false
    @State private var welcome = false
    @State private var usage = TapUsage()
    @State private var explicitWallet = false
    @State private var templates: [TapTemplate] = []
    @State private var naming = false
    @State private var templateName = ""
    @State private var templateError: String?
    @State private var subtotal: Decimal?
    @State private var subtract = false
    @AppStorage("haptics") private var haptics = true
    @Environment(\.horizontalSizeClass) private var size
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
    @State private var notePrompt = false
    @State private var linkHint: String?
    @FocusState private var noteFocused: Bool

    var body: some View {
        let _ = model.revision
        let digits = MoneyFormat.fractionDigits(for: model.settings.currencyCode)
        VStack(spacing: 0) {
            HStack {
                walletMenu
                Button { model.favouritePicker = true } label: {
                    Image(systemName: stars.isEmpty && templates.isEmpty ? "star" : "star.fill").frame(width: 44, height: 44)
                }.accessibilityLabel("Favourites and templates")
                Spacer()
                Button { calculator.toggle() } label: {
                    Image(systemName: calculator ? "plus.forwardslash.minus" : "number")
                        .frame(width: 44, height: 44)
                        .foregroundStyle(calculator ? Theme.accent : Theme.secondary)
                }
                .disabled(subtotal != nil)
                .accessibilityLabel(calculator ? "Hide calculator" : "Show calculator")
                SettingsGear()
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            ScrollView {
                VStack(spacing: 12) {
                    VStack(spacing: 2) {
                        Text(isCredit ? "Credit amount" : "How much?")
                            .font(.subheadline)
                            .foregroundStyle(Theme.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text(CurrencyCatalog.symbol(for: model.settings.currencyCode))
                                .font(.system(size: 38, weight: .bold, design: .rounded))
                            Text(MoneyFormat.entry(amountText, code: model.settings.currencyCode))
                                .font(.system(size: 60, weight: .heavy, design: .rounded))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .minimumScaleFactor(0.45)
                                .lineLimit(1)
                        }
                        .foregroundStyle(isCredit ? Theme.credit : Theme.text)
                        if let linkHint {
                            Text(linkHint)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(Theme.destructive)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Amount \(amountText)")
                    Divider().padding(.vertical, 3)
                    categoryRow
                    dateRow
                    HStack(spacing: 12) {
                        HStack(spacing: 8) {
                            Image(systemName: "note.text").foregroundStyle(Theme.secondary)
                            noteRow
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
                        creditButton
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            if !noteFocused {
                if calculator || subtotal != nil { calculationBar }
                Keypad(fractionDigits: digits, keyHeight: size == .regular ? 62 : (calculator ? 51 : 62), clear: {
                    amountText = "0"
                    subtotal = nil
                    subtract = false
                }) { key in
                    amountText = AmountEntry.apply(key, to: amountText, fractionDigits: digits)
                    if haptics { keyCount += 1 }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
                saveButton
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
        }
        .readable(maxWidth: size == .regular ? 640 : 520)
        .sheet(isPresented: Binding(get: { model.favouritePicker }, set: { model.favouritePicker = $0 })) {
            favouritesSheet
        }
        .sensoryFeedback(.impact(weight: .light), trigger: keyCount)
        .sensoryFeedback(.success, trigger: saveCount)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { noteFocused = false }
            }
        }
        .onAppear {
            prepare()
            refreshUsage()
            loadTemplates()
        }
        .onChange(of: order) { refreshUsage() }
        .onChange(of: recall) { refreshUsage() }
        .sheet(isPresented: $welcome) {
            NavigationStack {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        TapBookMark()
                        Text("Welcome to TapBook").font(.largeTitle.bold())
                        Label("Enter an amount, choose a category and tap Save.", systemImage: "circle.circle.fill")
                        Label("Use the star to save a regular expense as a template.", systemImage: "star")
                        Label("Log from Back Tap or Siri with a shortcut.", systemImage: "hand.tap")
                        ShortcutInstallButton()
                        Text("You can set this up later in Settings → Quick launch.").font(.footnote).foregroundStyle(.secondary)
                    }.padding(24)
                }
                .toolbar { Button("Continue") { welcome = false } }
            }.presentationDetents([.large])
        }
        .onChange(of: model.logSeedID) { _, _ in applySeed() }
        .onChange(of: model.revision) { _, _ in keepSelection(); refreshUsage() }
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

    private var walletMenu: some View {
        Menu {
            ForEach(model.activeWallets) { wallet in
                Button("\(wallet.emoji)  \(wallet.name)") {
                    explicitWallet = true
                    walletID = wallet.id
                    model.selectWallet(wallet.id)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(selectedWallet.map { "\($0.emoji) \($0.name)" } ?? "Wallet")
                    .font(.system(size: 13, weight: .semibold))
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(Theme.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Theme.card, in: Capsule())
        }
    }

    private var selectedWallet: Wallet? {
        model.activeWallets.first { $0.id == walletID }
    }

    private var selectedCategory: Category? {
        model.categories.first { $0.id == categoryID }
    }

    /// Every category needs a note before the entry can be saved.
    private var noteMissing: Bool {
        !NoteRule.isSatisfied(noteText)
    }

    private var categoryRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(orderedCategories) { category in
                    let selected = category.id == categoryID
                    let color = Color(hex: category.colorHex)
                    Button {
                        categoryID = category.id
                        suggestWallet(for: category.id)
                        // Once the amount is in, move straight on to the note it still needs.
                        if noteMissing && AmountEntry.decimal(from: amountText) > 0 {
                            noteFocused = true
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Text(category.emoji).font(.title3)
                            Text(category.name)
                                .font(.system(size: 15, weight: .semibold))
                        }
                        .padding(.horizontal, 15)
                        .padding(.vertical, 10)
                        .foregroundStyle(selected ? Theme.text : Theme.secondary)
                        .background(selected ? color.opacity(0.17) : Theme.card, in: Capsule())
                        .overlay(Capsule().strokeBorder(selected ? color : Color.clear, lineWidth: 1.5))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var dateRow: some View {
        HStack(spacing: 12) {
            Spacer(minLength: 0)
            dateControl("Today", selected: isToday) { logDay = .today }
            dateControl("Yesterday", selected: isYesterday) { logDay = .yesterday }
            dateControl(customTitle, selected: isCustom) {
                if case let .custom(date) = logDay { customDate = date }
                pickingDate = true
            }
            Spacer(minLength: 0)
        }
    }

    private func dateControl(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? Theme.text : Theme.secondary)
                .padding(.horizontal, selected ? 14 : 0)
                .padding(.vertical, 8)
                .background(selected ? Theme.raised : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var noteRow: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("What was this?", text: $noteText)
                .focused($noteFocused)
                .font(.system(size: 16))
                .foregroundStyle(Theme.text)
            if noteMissing && (notePrompt || AmountEntry.decimal(from: amountText) > 0) {
                Text(notePrompt ? NoteRule.missingMessage : "Each entry needs a short note, like “Ironing”.")
                    .font(.caption)
                    .foregroundStyle(notePrompt ? Theme.destructive : Theme.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var creditButton: some View {
        Button {
            isCredit.toggle()
        } label: {
            Text("Credit")
                .font(.system(size: 15, weight: .semibold))
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .foregroundStyle(isCredit ? Theme.onAccent : Theme.secondary)
                .background(isCredit ? Theme.credit : Theme.raised, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isCredit ? .isSelected : [])
    }

    private var saveButton: some View {
        let enabled = canSave && subtotal == nil
        return Button(action: save) {
            Text(isCredit ? "Save credit" : "Save")
                .font(.system(size: 17, weight: .semibold))
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .foregroundStyle(enabled ? Theme.onAccent : Theme.secondary)
                .background(enabled ? Theme.accent : Theme.raised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .disabled(!enabled)
    }

    private var canSave: Bool {
        let amount = AmountEntry.decimal(from: amountText)
        let note = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
        return amount > 0 && walletID != nil && categoryID != nil && NoteRule.isSatisfied(note)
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
        return "Pick date"
    }

    private var total: Decimal {
        let value = AmountEntry.decimal(from: amountText)
        return (subtotal ?? 0) + (subtract ? -value : value)
    }

    private func refreshUsage() {
        guard !welcomeSeen || order != "manual" || recall else { return }
        let rows = model.history(scope: .all, walletID: nil, search: "")
        usage = TapUsage(rows)
        if !welcomeSeen {
            welcomeSeen = true
            welcome = rows.isEmpty && amountText == "0" && noteText.isEmpty && !model.favouritePicker && model.loadError == nil
        }
    }

    private var orderedCategories: [Category] {
        guard order != "manual" else { return model.categories }
        let ids = order == "recent" ? usage.recent : usage.frequent
        let used = Set(ids)
        return ids.compactMap { model.category(id: $0) } + model.categories.filter { !used.contains($0.id) }
    }

    private func suggestWallet(for id: String) {
        guard recall, !explicitWallet else { return }
        if let previous = usage.wallet[id], model.activeWallets.contains(where: { $0.id == previous }) {
            walletID = previous
        } else {
            walletID = model.activeWalletID() ?? model.activeWallets.first?.id
        }
    }

    private func templateFile() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true).appendingPathComponent("TapTemplates.json")
    }

    private func readTemplates() throws -> [TapTemplate] {
        let url = try templateFile()
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([TapTemplate].self, from: Data(contentsOf: url))
    }

    private func loadTemplates() {
        do { templates = try readTemplates() }
        catch { templateError = error.localizedDescription }
    }

    private func changeTemplates(_ change: (inout [TapTemplate]) -> Void) {
        do {
            var updated = try readTemplates()
            change(&updated)
            try JSONEncoder().encode(updated).write(to: templateFile(), options: [.atomic, .completeFileProtection])
            templates = updated
        } catch { templateError = error.localizedDescription }
    }

    private func createTemplate() {
        guard let categoryID, let walletID, total > 0 else { return }
        let title = templateName.trimmingCharacters(in: .whitespacesAndNewlines)
        let item = TapTemplate(title: title.isEmpty ? selectedCategory?.name ?? "Expense" : title,
                               categoryID: categoryID, walletID: walletID, amount: total,
                               code: model.settings.currencyCode, credit: isCredit, note: noteText)
        changeTemplates { $0.insert(item, at: 0) }
    }

    private var templateSection: some View {
        Section {
            Button {
                templateName = noteText.isEmpty ? selectedCategory?.name ?? "" : noteText
                naming = true
            } label: { Label("Save current entry as template", systemImage: "plus.circle") }
            .disabled(!canSave || subtotal != nil)
            ForEach(templates) { item in
                let available = model.category(id: item.categoryID) != nil &&
                    model.activeWallets.contains { $0.id == item.walletID } && item.code == model.settings.currencyCode
                Button {
                    explicitWallet = true
                    walletID = item.walletID
                    categoryID = item.categoryID
                    subtotal = nil
                    subtract = false
                    amountText = NSDecimalNumber(decimal: item.amount).stringValue
                    noteText = item.note
                    isCredit = item.credit
                    logDay = .today
                    notePrompt = false
                    linkHint = nil
                    model.favouritePicker = false
                } label: {
                    HStack {
                        VStack(alignment: .leading) {
                            Text(item.title).font(.headline)
                            Text(available ? (model.wallet(id: item.walletID)?.name ?? "") : "Check wallet, category or currency")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        MoneyText(amount: item.amount, code: item.code, credit: item.credit)
                    }
                }
                .disabled(!available)
                .swipeActions {
                    Button("Remove", role: .destructive) {
                        changeTemplates { items in items.removeAll { $0.id == item.id } }
                    }
                }
            }
        } header: { Text("Templates") }
        footer: { Text("Enter an amount on Tap first and finish any calculation. Selecting a template fills today’s entry for review. Templates stay on this device and are excluded from TapBook exports.") }
    }

    private var favouritesSheet: some View {
        let ids = stars.split(separator: ",").map(String.init)
        let items = ids.compactMap { model.savedEntry($0) }
        return NavigationStack {
            List {
                templateSection
                if items.isEmpty && templates.isEmpty {
                    ContentUnavailableView("No favourites yet", systemImage: "star", description: Text("Hold an entry in History and choose Add favourite."))
                }
                Section("Favourites") {
                ForEach(items) { item in
                    Button {
                        useDraft(item)
                        model.favouritePicker = false
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(model.category(id: item.categoryID)?.name ?? "Expense").font(.headline)
                                Text(model.wallet(id: item.walletID)?.name ?? "Unavailable").font(.caption).foregroundStyle(.secondary)
                                if !item.note.isEmpty { Text(item.note).lineLimit(1) }
                            }
                            Spacer()
                            MoneyText(amount: item.amount, code: model.settings.currencyCode, credit: item.isCredit)
                        }
                    }
                    .disabled(!model.activeWallets.contains { $0.id == item.walletID })
                    .swipeActions {
                        Button("Remove", role: .destructive) { stars = ids.filter { $0 != item.id }.joined(separator: ",") }
                    }
                }
                }
            }
            .navigationTitle("Favourites & templates")
            .navigationBarTitleDisplayMode(.inline)
            .alert("Save template", isPresented: $naming) {
                TextField("Template name", text: $templateName)
                Button("Cancel", role: .cancel) {}
                Button("Save") { createTemplate() }
            } message: {
                Text("Stores this amount, wallet, category and note on this device. No expense will be logged.")
            }
            .alert("Templates", isPresented: Binding(get: { templateError != nil }, set: { if !$0 { templateError = nil } })) {
                Button("OK") {}
            } message: { Text(templateError ?? "") }
            .toolbar { Button("Done") { model.favouritePicker = false } }
        }
        .presentationDetents([.medium, .large])
    }

    private var calculationBar: some View {
        HStack {
            Button("Clear") { subtotal = nil; subtract = false; amountText = "0" }
            Spacer()
            if let subtotal {
                Text(NSDecimalNumber(decimal: subtotal).stringValue + (subtract ? " −" : " +"))
                    .font(.caption.monospacedDigit()).lineLimit(1)
            }
            ForEach(["+", "−", "="], id: \.self) { symbol in
                Button {
                    let result = total
                    if symbol == "=" {
                        amountText = NSDecimalNumber(decimal: result).stringValue
                        subtotal = nil
                        subtract = false
                    } else {
                        subtotal = result
                        subtract = symbol == "−"
                        amountText = "0"
                    }
                } label: { Text(symbol).font(.title3.bold()).frame(width: 44, height: 44) }
                .disabled(total < 0 || total > 999999999999 || (symbol == "=" && subtotal == nil))
            }
        }.padding(.horizontal, 20)
    }

    private func useDraft(_ item: Transaction) {
        subtotal = nil
        subtract = false
        explicitWallet = true
        walletID = item.walletID
        categoryID = item.categoryID
        amountText = NSDecimalNumber(decimal: item.amount).stringValue
        noteText = item.note
        isCredit = item.isCredit
        logDay = .today
        notePrompt = false
        linkHint = nil
    }

    private func prepare() {
        if let draft = model.repeatDraft {
            model.repeatDraft = nil
            useDraft(draft)
            return
        }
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
        guard seed.amountText != nil || seed.category != nil || seed.note != nil || seed.wallet != nil || seed.day != nil || seed.isCredit != nil else { return }
        subtotal = nil
        subtract = false
        model.logSeed = LogSeed()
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
                explicitWallet = true
                walletID = match.id
            }
        }
        if seed.day?.lowercased() == "yesterday" {
            logDay = .yesterday
        } else if seed.day?.lowercased() == "today" {
            logDay = .today
        }
        linkHint = seed.hint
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
        let note = noteText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !NoteRule.isSatisfied(note) {
            notePrompt = true
            noteFocused = true
            return
        }
        let amount = AmountEntry.decimal(from: amountText)
        guard amount > 0 else { return }
        let draft = TransactionDraft(
            walletID: walletID,
            categoryID: categoryID,
            amount: amount,
            isCredit: isCredit,
            note: note,
            occurredAt: occurredAt(),
            source: TransactionSource.app
        )
        do {
            try model.add(draft)
            explicitWallet = false
            amountText = "0"
            noteText = ""
            isCredit = false
            logDay = .today
            notePrompt = false
            noteFocused = false
            if haptics { saveCount += 1 }
        } catch {
            model.show(error)
        }
    }
}
