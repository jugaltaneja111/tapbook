import SwiftUI
import UIKit

struct WalletListView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    @AppStorage("mask") private var mask = false
    @State private var editor: Editor?
    @State private var reordering = false

    private enum Editor: Identifiable {
        case new
        case existing(Wallet)

        var id: String {
            switch self {
            case .new: return "new"
            case .existing(let wallet): return "edit-" + wallet.id
            }
        }

        var wallet: Wallet? {
            if case .existing(let wallet) = self { return wallet }
            return nil
        }
    }

    private var background: Color { scheme == .dark ? .black : Theme.background }

    var body: some View {
        List {
            Section {
                if reordering {
                    ForEach(model.allWallets) { wallet in
                        walletRow(wallet)
                    }
                    .onMove { indices, destination in
                        var ids = model.allWallets.map(\.id)
                        ids.move(fromOffsets: indices, toOffset: destination)
                        model.reorderWallets(ids)
                    }
                } else {
                    ForEach(model.allWallets) { wallet in
                        Button { editor = .existing(wallet) } label: {
                            walletRow(wallet)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Edit wallet name, icon and budget")
                    }
                }
            } header: {
                HStack {
                    Text(reordering ? "Drag wallets to reorder" : "Tap a wallet to edit")
                        .font(.subheadline)
                    Spacer()
                    if model.allWallets.count > 1 {
                        Button(reordering ? "Done" : "Reorder") { reordering.toggle() }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Theme.accent)
                            .frame(minHeight: 44)
                    }
                }.textCase(nil)
            }
            .listRowBackground(Theme.card)
        }
        .scrollContentBackground(.hidden)
        .background(background.ignoresSafeArea())
        .toolbarBackground(background, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .navigationTitle("Wallets")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { editor = .new } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Add wallet")
                    .disabled(reordering)
            }
        }
        .environment(\.editMode, .constant(reordering ? .active : .inactive))
        .sheet(item: $editor) { route in
            WalletEditor(wallet: route.wallet).environment(model)
        }
    }

    private func walletRow(_ wallet: Wallet) -> some View {
        HStack(spacing: 12) {
            EmojiBadge(emoji: wallet.emoji, color: Color(hex: wallet.colorHex), size: 40)
            VStack(alignment: .leading, spacing: 3) {
                Text(wallet.name).font(.headline).foregroundStyle(Theme.text)
                Text(walletLine(wallet)).font(.caption).foregroundStyle(Theme.secondary)
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
            if wallet.isDefault {
                Text("Default").font(.caption.weight(.semibold)).foregroundStyle(Theme.secondary)
            }
            if !reordering {
                Image(systemName: "pencil").foregroundStyle(Theme.accent).accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func walletLine(_ wallet: Wallet) -> String {
        var parts: [String] = []
        if wallet.isArchived { parts.append("Archived") }
        if !mask, let budget = wallet.budgetAmount {
            parts.append(MoneyFormat.currency(budget, code: model.settings.currencyCode))
        }
        return parts.isEmpty ? "Active" : parts.joined(separator: " · ")
    }
}

struct CategoryListView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Category?
    @State private var creating = false
    @State private var reordering = false

    var body: some View {
        List {
            ForEach(model.categories) { category in
                Button {
                    editing = category
                } label: {
                    HStack(spacing: 12) {
                        EmojiBadge(emoji: category.emoji, color: Color(hex: category.colorHex), size: 36)
                        Text(category.name)
                            .foregroundStyle(Theme.text)
                        Spacer()
                    }
                }
                .listRowBackground(Theme.card)
            }
            .onMove { indices, destination in
                var ids = model.categories.map(\.id)
                ids.move(fromOffsets: indices, toOffset: destination)
                model.reorderCategories(ids)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Categories")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(reordering ? "Done" : "Reorder") { reordering.toggle() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { creating = true } label: { Image(systemName: "plus") }
            }
        }
        .environment(\.editMode, .constant(reordering ? .active : .inactive))
        .sheet(item: $editing) { category in
            CategoryEditor(category: category)
                .environment(model)
        }
        .sheet(isPresented: $creating) {
            CategoryEditor(category: nil)
                .environment(model)
        }
    }
}

private struct WalletEditor: View {
    @Environment(\.colorScheme) private var scheme
    private var background: Color { scheme == .dark ? .black : Theme.background }
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var emoji: String
    @State private var colorHex: String
    @State private var budgetText: String
    @State private var isDefault: Bool
    @State private var isArchived: Bool
    @State private var errorText: String?
    @State private var confirmingDelete = false
    private let walletID: String?

    init(wallet: Wallet?) {
        walletID = wallet?.id
        _name = State(initialValue: wallet?.name ?? "")
        _emoji = State(initialValue: wallet?.emoji ?? "👛")
        _colorHex = State(initialValue: wallet?.colorHex ?? "4C8DFF")
        _budgetText = State(initialValue: wallet?.budgetAmount.map(DecimalCoding.encode) ?? "")
        _isDefault = State(initialValue: wallet?.isDefault ?? false)
        _isArchived = State(initialValue: wallet?.isArchived ?? false)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Wallet name") {
                    TextField("Wallet name", text: $name)
                        .font(.headline)
                        .submitLabel(.done)
                        .accessibilityLabel("Wallet name")
                }
                .listRowBackground(Theme.card)
                Section("Appearance") {
                    IconChooser(emoji: $emoji, name: name, color: colorHex)
                    colorChoices
                    ColorPicker("Colour", selection: colorBinding, supportsOpacity: false)
                }
                .listRowBackground(Theme.card)
                Section("Budget") {
                    TextField("Monthly budget for this wallet", text: $budgetText)
                        .keyboardType(.decimalPad)
                    Toggle("Default wallet", isOn: $isDefault)
                    if walletID != nil {
                        Toggle("Archived", isOn: $isArchived)
                    }
                }
                .listRowBackground(Theme.card)
                if walletID != nil {
                    Section {
                        Button("Delete wallet", role: .destructive) { confirmingDelete = true }
                    }
                    .listRowBackground(Theme.card)
                }
                if let errorText {
                    Text(errorText).foregroundStyle(Theme.destructive)
                }
            }
            .scrollContentBackground(.hidden)
            .background(background.ignoresSafeArea())
            .toolbarBackground(background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .navigationTitle(walletID == nil ? "New wallet" : "Edit wallet")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .alert("Delete this wallet?", isPresented: $confirmingDelete) {
                Button("Delete", role: .destructive, action: delete)
                Button("Cancel", role: .cancel) {}
            }
        }
    }

    private var colorChoices: some View {
        let choices = ["34C759", "4C8DFF", "FF5A7A", "F0B429", "A78BFA", "FF5A36", "3DDC97", "8E8E93"]
        return HStack(spacing: 8) {
            ForEach(choices, id: \.self) { hex in
                Button {
                    colorHex = hex
                } label: {
                    Circle()
                        .fill(Color(hex: hex))
                        .frame(width: 26, height: 26)
                        .overlay(Circle().stroke(Theme.text, lineWidth: colorHex == hex ? 2 : 0))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var colorBinding: Binding<Color> {
        Binding(
            get: { Color(hex: colorHex) },
            set: { colorHex = Self.hex(from: $0) }
        )
    }

    private func save() {
        let budget = budgetText.trimmingCharacters(in: .whitespaces).isEmpty
            ? nil
            : AmountEntry.decimal(from: AmountEntry.sanitize(budgetText, fractionDigits: 2))
        do {
            if let walletID {
                guard var wallet = model.wallet(id: walletID) else {
                    errorText = "This wallet no longer exists."
                    return
                }
                wallet.name = name
                wallet.emoji = emoji
                wallet.colorHex = colorHex
                if budgetText != (wallet.budgetAmount.map(DecimalCoding.encode) ?? "") {
                    wallet.budgetAmount = budget
                }
                wallet.isDefault = isDefault
                wallet.isArchived = isArchived
                try model.updateWallet(wallet)
            } else {
                try model.addWallet(name: name, emoji: emoji, colorHex: colorHex, budget: budget)
                if isDefault, let created = model.activeWallets.last {
                    model.setDefaultWallet(created.id)
                }
            }
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func delete() {
        guard let walletID else { return }
        do {
            try model.deleteWallet(id: walletID)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }

    private static func hex(from color: Color) -> String {
        let ui = UIColor(color)
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard ui.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return "8E8E93" }
        return String(format: "%02X%02X%02X", Int(red * 255), Int(green * 255), Int(blue * 255))
    }
}

struct CategoryEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var emoji: String
    @State private var colorHex: String
    @State private var errorText: String?
    @State private var confirmingDelete = false
    @State private var suggested = false
    private let categoryID: String?

    init(category: Category?) {
        categoryID = category?.id
        _name = State(initialValue: category?.name ?? "")
        _emoji = State(initialValue: category?.emoji ?? "✨")
        _colorHex = State(initialValue: category?.colorHex ?? "FF5A36")
    }

    @State private var browsing = false
    @State private var emojiFocused = false
    private let colours = IconChooser.palette + ["FF6876", "13AB80", "B052DB", "62768F"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .bottom, spacing: 12) {
                        VStack(spacing: 8) {
                            caption("Emoji")
                            CategoryEmojiField(value: $emoji, focused: $emojiFocused)
                                .frame(width: 60, height: 56)
                                .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
                                .overlay(RoundedRectangle(cornerRadius: 16)
                                    .stroke(emojiFocused ? Theme.accent : Color(hex: colorHex), lineWidth: 2))
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            caption("Name")
                            TextField("Category name", text: $name)
                                .submitLabel(.done)
                                .padding(.horizontal, 14)
                                .frame(height: 56)
                                .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    HStack {
                        Button("Browse icons") { browsing = true }
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        ColorPicker("Custom colour", selection: Binding(
                            get: { Color(hex: colorHex) },
                            set: { colorHex = WalletEditorHex.string($0) }
                        ), supportsOpacity: false)
                        .font(.subheadline)
                        .fixedSize()
                    }
                    colourGrid
                    if let errorText { Text(errorText).foregroundStyle(Theme.destructive) }
                    Button(action: save) {
                        Text(categoryID == nil ? "Save Category" : "Save Changes")
                            .font(.headline).frame(maxWidth: .infinity, minHeight: 42)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || emoji.isEmpty)
                    if categoryID != nil {
                        Button("Delete category", role: .destructive) { confirmingDelete = true }
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.background)
            .onAppear {
                guard categoryID == nil, !suggested else { return }
                suggested = true
                colorHex = DisplayMetrics.suggestedColor(colours, used: model.categories.map(\.colorHex))
            }
            .navigationTitle(categoryID == nil ? "Add category" : "Edit category")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .sheet(isPresented: $browsing) { EmojiLibrary(selection: $emoji) }
            .alert("Delete this category?", isPresented: $confirmingDelete) {
                Button("Delete", role: .destructive, action: delete)
                Button("Cancel", role: .cancel) {}
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func caption(_ title: String) -> some View {
        Text(title.uppercased()).font(.caption.bold()).tracking(1).foregroundStyle(.secondary)
    }

    private var colourGrid: some View {
        VStack(alignment: .leading, spacing: 6) {
            caption("Colour")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 8), spacing: 4) {
                ForEach(colours, id: \.self) { hex in
                    Button { colorHex = hex } label: {
                        Circle().fill(Color(hex: hex))
                            .padding(4)
                            .overlay(Circle().stroke(Theme.text, lineWidth: colorHex == hex ? 2 : 0).padding(1))
                            .frame(maxWidth: 44, maxHeight: 44)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Colour " + hex)
                    .accessibilityAddTraits(colorHex == hex ? .isSelected : [])
                }
            }
        }
    }

    private func save() {
        do {
            if let categoryID {
                guard var category = model.category(id: categoryID) else {
                    errorText = "This category no longer exists."
                    return
                }
                category.name = name
                category.emoji = emoji
                category.colorHex = colorHex
                try model.updateCategory(category)
            } else {
                try model.addCategory(name: name, emoji: emoji, colorHex: colorHex)
            }
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func delete() {
        guard let categoryID else { return }
        do {
            try model.deleteCategory(id: categoryID)
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}

enum WalletEditorHex {
    static func string(_ color: Color) -> String {
        let ui = UIColor(color)
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard ui.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return "8E8E93" }
        return String(format: "%02X%02X%02X", Int(red * 255), Int(green * 255), Int(blue * 255))
    }
}


private struct IconChooser: View {
    @Binding var emoji: String
    let name: String
    let color: String
    @State private var presented = false
    static let palette = ["4C8DFF", "F0B429", "3DDC97", "EC6093", "A78BFA", "FF5A36", "28B9C9", "8E8E93", "FF9F0A", "86B841", "6962DB", "BB865C"]

    var body: some View {
        Button { presented = true } label: {
            HStack(spacing: 12) {
                EmojiBadge(emoji: emoji, color: Color(hex: color), size: 46)
                VStack(alignment: .leading, spacing: 3) {
                    Text(name.isEmpty ? "Choose emoji" : name).font(.headline).foregroundStyle(Theme.text)
                    Text("Change emoji").font(.caption).foregroundStyle(Theme.accent)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }
        }
        .sheet(isPresented: $presented) {
            EmojiLibrary(selection: $emoji)
        }
    }
}

private struct EmojiLibrary: View {
    @Binding var selection: String
    @Environment(\.dismiss) private var dismiss
    @AppStorage("emojiRecent") private var recent = ""
    @AppStorage("emojiCounts") private var counts = "{}"
    @State private var query = ""
    @State private var custom = ""
    private static let groups: [(String, String, String)] = [
        ("Food", "burger pizza lunch dining breakfast dinner snack restaurant", "🍔🍕🍟🍛🍜🥗🥪🍱🌮🍝🥘🥞🍰🍩🍦"),
        ("Drinks", "tea coffee habit beer whisky bar juice water", "☕🍵🥤🧋🍺🍻🍷🥃🍹🍾💧"),
        ("Groceries", "fruit vegetables market milk supermarket", "🛒🥛🍞🥚🥕🍎🥦🍌🍇🧀"),
        ("Transport", "fuel petrol diesel gas cab taxi travel train car flight bike parking", "⛽🚗🚕🛵🏍️🚌🚇🚆✈️🚲🅿️🛞🚢"),
        ("Wallets", "cash bank card credit debit upi money finance investment savings", "💵💳🏦👛💰🪙📈📉💸💼🧾🏧"),
        ("Shopping", "clothes shoes gifts fashion beauty electronics", "🛍️🎁👟👗👕🧥🕶️⌚💄💍🛒"),
        ("Home & bills", "house rent wifi mobile phone repair electricity utilities", "🏠🏢🛋️💡🔌📱💻🧰🔧🧹🧺🧾"),
        ("Health", "doctor gym pharmacy exercise medicine medical hospital sport", "💊🩺🏥🦷🏋️🧘🏃⚽🏏🏸"),
        ("Leisure", "entertainment film movie game music hobbies holiday hotel subscriptions", "🎬🎮🎧🎤🎨🎟️📺📷🏖️🏨🎸"),
        ("Family & learning", "kids pets dog cat books school fees education", "👶🧸🐶🐱🐾🎓📚📝✏️🎒"),
        ("Other", "miscellaneous stars favourite delivery package work", "✨⭐❤️🌱🌸🎯📦📄🗂️🔑🌈🔥")
    ]

    private var usage: [String: Int] {
        (try? JSONDecoder().decode([String: Int].self, from: Data(counts.utf8))) ?? [:]
    }

    private var icons: [String] {
        custom.compactMap { CategorySymbol.first(in: String($0)) }
    }

    private func select(_ item: String) {
        selection = item
        recent = ([item] + recent.split(separator: "|").map(String.init).filter { $0 != item }).prefix(12).joined(separator: "|")
        var values = usage
        values[item, default: 0] += 1
        if let data = try? JSONEncoder().encode(values) { counts = String(decoding: data, as: UTF8.self) }
        dismiss()
    }

    private func section(_ title: String, items: [String]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 46))]) {
                ForEach(items, id: \.self) { icon in
                    Button { select(icon) } label: {
                        Text(icon).font(.title2).frame(width: 46, height: 46)
                            .background(icon == selection ? Theme.accent.opacity(0.22) : Theme.card, in: Circle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    var body: some View {
        let matches = Self.groups.filter { group in
            query.isEmpty || (group.0 + " " + group.1 + group.2).localizedCaseInsensitiveContains(query)
        }
        let frequent = usage.filter { $0.value > 1 }.sorted { $0.value > $1.value }.prefix(6).map { $0.key }
        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack {
                        TextField("Type or paste an emoji", text: $custom)
                        Button("Use") { if let first = icons.first { select(first) } }
                            .disabled(icons.count != 1 || custom.count != 1)
                    }.tapbookCard()
                    if query.isEmpty && !recent.isEmpty {
                        section("Recent", items: recent.split(separator: "|").map(String.init))
                    }
                    if query.isEmpty && !frequent.isEmpty { section("Frequent", items: frequent) }
                    if matches.isEmpty { Text("No matches. Try the emoji keyboard above.").foregroundStyle(Theme.secondary) }
                    ForEach(matches.indices, id: \.self) { index in
                        section(matches[index].0, items: matches[index].2.map { String($0) })
                    }
                }.padding()
            }
            .background(Theme.background)
            .navigationTitle("Choose emoji")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Search food, fuel, travel…")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

// Use the system input switcher as a fallback if Emoji isn't installed.
private final class EmojiInput: UITextField {
    override var textInputContextIdentifier: String? { "tapbook.category.emoji" }
    override var textInputMode: UITextInputMode? {
        UITextInputMode.activeInputModes.first { $0.primaryLanguage == "emoji" } ?? super.textInputMode
    }
}

private struct CategoryEmojiField: UIViewRepresentable {
    @Binding var value: String
    @Binding var focused: Bool

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let field = EmojiInput()
        field.delegate = context.coordinator
        field.textAlignment = .center
        field.font = .systemFont(ofSize: 30)
        field.autocorrectionType = .no
        field.tintColor = .clear
        field.accessibilityLabel = "Category emoji"
        field.accessibilityHint = "Choose an emoji to replace the current one."
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        if field.text != value { field.text = value }
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: CategoryEmojiField
        init(_ parent: CategoryEmojiField) { self.parent = parent }
        func textFieldDidBeginEditing(_ field: UITextField) { parent.focused = true }
        func textFieldDidEndEditing(_ field: UITextField) { parent.focused = false }

        func textField(_ field: UITextField, shouldChangeCharactersIn range: NSRange,
                       replacementString string: String) -> Bool {
            guard let symbol = CategorySymbol.first(in: string) else { return false }
            parent.value = symbol
            field.text = symbol
            return false
        }
    }
}
