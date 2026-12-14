import SwiftUI
import UIKit

struct WalletListView: View {
    @Environment(AppModel.self) private var model
    @State private var editing: Wallet?
    @State private var creating = false
    @State private var reordering = false

    var body: some View {
        List {
            Section {
                ForEach(model.allWallets) { wallet in
                    Button {
                        editing = wallet
                    } label: {
                        HStack(spacing: 12) {
                            EmojiBadge(emoji: wallet.emoji, color: Color(hex: wallet.colorHex), size: 36)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(wallet.name)
                                    .foregroundStyle(Theme.text)
                                Text(walletLine(wallet))
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondary)
                            }
                            Spacer()
                            if wallet.isDefault {
                                Text("Default")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Theme.tertiary)
                            }
                        }
                    }
                    .listRowBackground(Theme.card)
                }
                .onMove { indices, destination in
                    var ids = model.allWallets.map(\.id)
                    ids.move(fromOffsets: indices, toOffset: destination)
                    model.reorderWallets(ids)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Wallets")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(reordering ? "Done" : "Reorder") { reordering.toggle() }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    creating = true
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .environment(\.editMode, .constant(reordering ? .active : .inactive))
        .sheet(item: $editing) { wallet in
            WalletEditor(wallet: wallet)
                .environment(model)
        }
        .sheet(isPresented: $creating) {
            WalletEditor(wallet: nil)
                .environment(model)
        }
    }

    private func walletLine(_ wallet: Wallet) -> String {
        var parts: [String] = []
        if wallet.isArchived { parts.append("Archived") }
        if let budget = wallet.budgetAmount {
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
                Section("Wallet") {
                    TextField("Name", text: $name)
                    IconChooser(emoji: $emoji, name: name, color: colorHex)
                    colorChoices
                    ColorPicker("Colour", selection: colorBinding, supportsOpacity: false)
                }
                Section("Budget") {
                    TextField("Monthly budget for this wallet", text: $budgetText)
                        .keyboardType(.decimalPad)
                    Toggle("Default wallet", isOn: $isDefault)
                    if walletID != nil {
                        Toggle("Archived", isOn: $isArchived)
                    }
                }
                if walletID != nil {
                    Section {
                        Button("Delete wallet", role: .destructive) { confirmingDelete = true }
                    }
                }
                if let errorText {
                    Text(errorText).foregroundStyle(Theme.destructive)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(walletID == nil ? "New wallet" : "Wallet")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            }
            .confirmationDialog("Delete this wallet?", isPresented: $confirmingDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive, action: delete)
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
            if let walletID, var wallet = model.wallet(id: walletID) {
                wallet.name = name
                wallet.emoji = emoji
                wallet.colorHex = colorHex
                wallet.budgetAmount = budget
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

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                IconChooser(emoji: $emoji, name: name, color: colorHex)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 38))], spacing: 6) {
                    ForEach(IconChooser.palette, id: \.self) { hex in
                        Button {
                            colorHex = hex
                        } label: {
                            Circle().fill(Color(hex: hex)).frame(width: 29, height: 29)
                                .overlay(Circle().stroke(Theme.text, lineWidth: colorHex == hex ? 2 : 0))
                                .frame(width: 38, height: 38).accessibilityLabel("Colour " + hex)
                        }
                        .buttonStyle(.plain)
                    }
                }
                ColorPicker("Colour", selection: Binding(
                    get: { Color(hex: colorHex) },
                    set: { colorHex = WalletEditorHex.string($0) }
                ), supportsOpacity: false)
                if categoryID != nil {
                    Button("Delete category", role: .destructive) { confirmingDelete = true }
                }
                if let errorText {
                    Text(errorText).foregroundStyle(Theme.destructive)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .onAppear {
                guard categoryID == nil, !suggested else { return }
                suggested = true
                colorHex = DisplayMetrics.suggestedColor(IconChooser.palette, used: model.categories.map(\.colorHex))
            }
            .navigationTitle(categoryID == nil ? "New category" : "Category")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            }
            .confirmationDialog("Delete this category?", isPresented: $confirmingDelete) {
                Button("Delete", role: .destructive, action: delete)
            }
        }
    }

    private func save() {
        do {
            if let categoryID, var category = model.category(id: categoryID) {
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
        custom.map { String($0) }.filter { symbol in
            symbol.unicodeScalars.contains { $0.properties.isEmojiPresentation || $0.value == 0xFE0F || $0.value == 0x20E3 }
        }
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
