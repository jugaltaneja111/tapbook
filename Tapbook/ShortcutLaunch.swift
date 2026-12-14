import SwiftUI

struct QuickLaunchSection: View {
    @Environment(AppModel.self) private var model
    @State private var guide: LaunchGuide?
    @State private var showingSteps = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 14) {
                Text(model.settings.shortcutInstalled ? "Log Expense is ready" : "Log without opening Tapbook")
                    .font(.system(size: 20, weight: .bold))
                Text("Open Shortcuts, find Tapbook, then Log Expense. Assign that action to Back Tap or the Action Button. Tapbook saves in the background.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    guide = .backTap
                } label: {
                    Text("Back Tap steps")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .foregroundStyle(.black)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                if !model.settings.shortcutInstalled {
                    Button("I've added it") {
                        model.markShortcutInstalled()
                    }
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.pace)
                    .frame(maxWidth: .infinity)
                }
                Button("Use a link instead") {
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
}

struct ShortcutRecipeSheet: View {
    @Environment(\.dismiss) private var dismiss
    var categories: [String]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Log Expense is already in Shortcuts after you open Tapbook once. It asks how much, shows your categories, and saves without bringing Tapbook forward.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                }
                Section("Add the Tapbook action") {
                    step(1, "Open the Shortcuts app.")
                    step(2, "Find Tapbook, then tap Log Expense.")
                    step(3, "Leave Amount, Category, and Note empty. Do not set Note to Ask Each Time. Tapbook asks for the amount, then the category, then the note.")
                    step(4, "Other still needs a note. The wallet and date are optional and default to your default wallet and now.")
                    step(5, "Assign Log Expense to Back Tap or the Action Button. Shortcuts runs it in the background.")
                }
                Section("Your categories") {
                    if categories.isEmpty {
                        Text("Add a category in Settings first.")
                    } else {
                        ForEach(categories, id: \.self) { name in
                            Text(name)
                        }
                    }
                }
                Section("Link fallback") {
                    Text("A link still works if Shortcuts does not list Tapbook. It opens the app, saves when the amount and category are present, then you can go Home.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                    step(1, "Ask for Number, prompt “How much?”")
                    step(2, "Choose from List, using your category names above, prompt “Category”")
                    step(3, "Ask for Input, type Text, prompt “Note (optional)”")
                    step(4, "URL Encode the note")
                    step(5, "URL: tapbook://log?amount=[Provided Input]&category=[Chosen Item]&note=[URL Encoded Text]")
                    step(6, "Open URLs")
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
                "Open Tapbook once so Shortcuts can see Log Expense.",
                "Open the Shortcuts app and find Tapbook → Log Expense.",
                "On the iPhone: Settings → Accessibility → Touch → Back Tap.",
                "Choose Double Tap or Triple Tap.",
                "Under Shortcuts, choose Log Expense. The next tap asks how much and the category, then saves without opening Tapbook."
            ]
        case .lockScreen:
            return [
                "Touch and hold the Lock Screen, then tap Customize.",
                "Add a Shortcuts widget.",
                "Choose Tapbook’s Log Expense.",
                "Tapping it asks for the amount and category and saves in the background."
            ]
        case .siri:
            return [
                "Say “Log expense in Tapbook”.",
                "Siri asks how much, then shows your categories, then an optional note.",
                "Tapbook saves without coming to the front."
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
