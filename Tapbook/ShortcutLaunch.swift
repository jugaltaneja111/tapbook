import SwiftUI
import UIKit

enum ShortcutLink {
    /// Opens the iOS Add Shortcut preview. Nil falls back to the manual steps.
    static let iCloudURL: URL? = URL(string: "https://www.icloud.com/shortcuts/24900f61ad4e42b5b4a4b9b16412eb93")
}

struct QuickLaunchSection: View {
    @Environment(AppModel.self) private var model
    @State private var guide: LaunchGuide?
    @State private var showingSteps = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 14) {
                if !model.settings.shortcutInstalled {
                    Text("Add the shortcut first")
                        .font(.system(size: 20, weight: .bold))
                    Text("The shortcut asks for the amount, category, and an optional note, then Tapbook saves it and the shortcut returns to the Home Screen.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(action: addShortcut) {
                        Text("Add Shortcut")
                            .font(.system(size: 17, weight: .semibold))
                            .frame(maxWidth: .infinity)
                            .frame(height: 50)
                            .foregroundStyle(.black)
                            .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                Button("I've added it") {
                    model.markShortcutInstalled()
                }
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.pace)
                .frame(maxWidth: .infinity)
            } else {
                Text("Log Expense is ready to attach.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
                Button("Add Shortcut again", action: addShortcut)
                    .font(.subheadline.weight(.semibold))
            }
            Button("Build it manually") {
                showingSteps = true
            }
            .font(.footnote)
            .foregroundStyle(Theme.tertiary)
            .frame(maxWidth: .infinity)
        }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Theme.pace.opacity(0.85), lineWidth: 1.5)
            )
            setupRows
        }
        .sheet(isPresented: $showingSteps) {
            ShortcutRecipeSheet(categories: model.categories.map(\.name))
        }
        .sheet(item: $guide) { item in
            NavigationStack {
                LaunchGuideView(guide: item)
            }
            .preferredColorScheme(.dark)
        }
    }

    private var setupRows: some View {
        VStack(spacing: 8) {
            Button { guide = .backTap } label: { setupRow("Back Tap", systemImage: "hand.tap") }
            Button { guide = .lockScreen } label: { setupRow("Lock Screen", systemImage: "lock") }
            Button { guide = .siri } label: { setupRow("Siri", systemImage: "waveform") }
        }
    }

    private func setupRow(_ title: String, systemImage: String) -> some View {
        HStack {
            Image(systemName: systemImage)
                .frame(width: 28)
                .foregroundStyle(Theme.secondary)
            Text(title)
                .foregroundStyle(Theme.text)
            Spacer()
            Text("Set up")
                .font(.subheadline)
                .foregroundStyle(Theme.tertiary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Theme.raised, in: Capsule())
        }
        .padding(.vertical, 6)
    }

    private func addShortcut() {
        if let url = ShortcutLink.iCloudURL {
            UIApplication.shared.open(url)
        } else {
            showingSteps = true
        }
    }
}

struct ShortcutRecipeSheet: View {
    @Environment(\.dismiss) private var dismiss
    var categories: [String]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Add Shortcut opens the iCloud preview. These are the same actions if you build it here instead.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                }
                Section("Actions, in order") {
                    step(1, "Ask for Number, prompt “How much?”")
                    step(2, "List, with your category names")
                    step(3, "Choose from List, prompt “Category”")
                    step(4, "Ask for Input, type Text, prompt “Note (optional)”")
                    step(5, "URL Encode the note")
                    step(6, "URL: tapbook://log?amount=[Provided Input]&category=[Chosen Item]&note=[URL Encoded Text]")
                    step(7, "Open URLs")
                    step(8, "Wait 1 second")
                    step(9, "Go to Home Screen")
                }
                Section("Category names to put in the List") {
                    if categories.isEmpty {
                        Text("Add a category in Settings first.")
                    } else {
                        ForEach(categories, id: \.self) { name in
                            Text(name)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Build the shortcut")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.caption.weight(.bold))
                .frame(width: 22, height: 22)
                .background(Theme.raised, in: Circle())
            Text(text)
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
        }
        .listRowBackground(Theme.card)
    }
}

enum LaunchGuide: String, Identifiable, Hashable {
    case backTap, lockScreen, siri
    var id: String { rawValue }
    var title: String {
        switch self {
        case .backTap: return "Back Tap"
        case .lockScreen: return "Lock Screen"
        case .siri: return "Siri"
        }
    }
    var steps: [String] {
        switch self {
        case .backTap:
            return [
                "Add the Log Expense shortcut first.",
                "Open Settings → Accessibility → Touch → Back Tap.",
                "Choose Double Tap or Triple Tap.",
                "Under Shortcuts, tap Log Expense."
            ]
        case .lockScreen:
            return [
                "Touch and hold the Lock Screen, then tap Customize.",
                "Tap the widget area and add Shortcuts.",
                "Choose Log Expense.",
                "Tap the widget to be asked how much, then Tapbook opens with that amount filled in."
            ]
        case .siri:
            return [
                "Open the Shortcuts app and tap Log Expense.",
                "Tap the info button, then Add to Siri.",
                "Say the phrase you saved, for example “Log expense”.",
                "Siri asks how much, then opens Tapbook with the amount filled in. You still pick the category and tap Save."
            ]
        }
    }
}

struct LaunchGuideView: View {
    var guide: LaunchGuide

    var body: some View {
        List {
            ForEach(Array(guide.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .top, spacing: 12) {
                    Text("\(index + 1)")
                        .font(.caption.weight(.bold))
                        .frame(width: 22, height: 22)
                        .background(Theme.raised, in: Circle())
                    Text(step)
                        .foregroundStyle(Theme.text)
                }
                .listRowBackground(Theme.card)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle(guide.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
