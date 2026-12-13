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
                    TextField("Emoji", text: $emoji)
                    emojiChoices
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
                    Text(errorText).foregroundStyle(Theme.accent)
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
        .preferredColorScheme(.dark)
    }

    private var emojiChoices: some View {
        let choices = ["💵", "🏦", "💳", "👛", "🏠", "✈️", "🎁", "📱"]
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack {
                ForEach(choices, id: \.self) { choice in
                    Button(choice) { emoji = choice }
                        .buttonStyle(.plain)
                        .padding(6)
                        .background(emoji == choice ? Theme.raised : Color.clear, in: Circle())
                }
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
                        .overlay(Circle().stroke(Color.white, lineWidth: colorHex == hex ? 2 : 0))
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

private struct CategoryEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var emoji: String
    @State private var colorHex: String
    @State private var errorText: String?
    @State private var confirmingDelete = false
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
                TextField("Emoji", text: $emoji)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack {
                        ForEach(["🍔", "🚕", "🛒", "🛍️", "📄", "🌱", "🎬", "✨", "☕", "🐶"], id: \.self) { choice in
                            Button(choice) { emoji = choice }
                                .buttonStyle(.plain)
                                .padding(6)
                        }
                    }
                }
                HStack(spacing: 8) {
                    ForEach(["FF5A36", "F0B429", "3DDC97", "FFD60A", "A78BFA", "34C759", "FF9F0A", "8E8E93"], id: \.self) { hex in
                        Button {
                            colorHex = hex
                        } label: {
                            Circle().fill(Color(hex: hex)).frame(width: 26, height: 26)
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
                    Text(errorText).foregroundStyle(Theme.accent)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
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
        .preferredColorScheme(.dark)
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
