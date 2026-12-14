import UIKit
import SwiftUI

struct QuickLaunchSection: View {
    @Environment(AppModel.self) private var model
    @State private var guide: LaunchGuide?
    @State private var showingSteps = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    TapBookMark()
                    VStack(alignment: .leading, spacing: 3) {
                        Text("TapBook").font(.title3.bold())
                        Text("Log an expense from anywhere").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                ShortcutInstallButton()
                Text("Confirm Add Shortcut in Shortcuts. If your existing shortcut works, you can keep using it.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Manual setup and fallback link") { showingSteps = true }
                    .buttonStyle(.plain)
                    .font(.footnote.weight(.medium))
                    .frame(maxWidth: .infinity)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(Theme.pace.opacity(0.85), lineWidth: 1.5)
            )
            setupRows.buttonStyle(.plain)
        }
        .sheet(isPresented: $showingSteps) {
            ShortcutRecipeSheet(categories: model.categories.map(\.name))
        }
        .sheet(item: $guide) { item in
            NavigationStack {
                LaunchGuideView(guide: item)
            }
        }
    }

    private var setupRows: some View {
        VStack(spacing: 8) {
            Button { guide = .backTap } label: { setupRow("Back Tap", systemImage: "hand.tap") }
            Button { guide = .actionButton } label: { setupRow("Action Button", systemImage: "button.programmable") }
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
                    step(4, "Leave Wallet empty to follow your wallet preference. Other requires a note.")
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
    case backTap, actionButton, lockScreen, siri
    var id: String { rawValue }
    var title: String {
        switch self {
        case .actionButton: return "Action Button"
        case .backTap: return "Back Tap"
        case .lockScreen: return "Lock Screen"
        case .siri: return "Siri"
        }
    }
    var steps: [String] {
        switch self {
        case .backTap:
            return [
                "Add the TapBook shortcut or use your existing one.",
                "Go to Settings → Accessibility → Touch → Back Tap.",
                "Choose Double Tap or Triple Tap, then select your shortcut by name."
            ]
        case .actionButton:
            return [
                "On a supported iPhone, open Settings → Action Button.",
                "Swipe to Shortcut, tap Choose a Shortcut and select TapBook or your existing shortcut.",
                "Press and hold the Action Button to log an expense."
            ]
        case .lockScreen:
            return [
                "Touch and hold the Lock Screen, then tap Customize.",
                "Add a Shortcuts widget.",
                "Choose TapBook or your existing shortcut.",
                "Tapping it asks for the amount and category and saves in the background."
            ]
        case .siri:
            return [
                "Say “Siri, TapBook” or use the name you chose.",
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

struct TapBookMark: View {
    var body: some View {
        let icons = Bundle.main.infoDictionary?["CFBundleIcons"] as? [String: Any]
        let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
        let names = primary?["CFBundleIconFiles"] as? [String]
        Group {
            if let name = names?.last, let image = UIImage(named: name) {
                Image(uiImage: image).resizable()
            } else {
                Image(systemName: "circle.circle.fill").font(.largeTitle).foregroundStyle(Theme.accent)
            }
        }
        .frame(width: 48, height: 48)
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .accessibilityHidden(true)
    }
}

struct ShortcutInstallButton: View {
    static let link = URL(string: "https://www.icloud.com/shortcuts/9a2318b3a313404a932a2882ace0db6a")!
    @Environment(\.openURL) private var openURL
    @State private var failed = false

    var body: some View {
        Button {
            openURL(Self.link) { accepted in failed = !accepted }
        } label: {
            Label("Add to Shortcuts", systemImage: "plus.circle.fill")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 50)
                .foregroundStyle(Theme.onAccent)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 15))
        }
        .buttonStyle(.plain)
        .alert("Couldn’t open Shortcuts", isPresented: $failed) {
            Button("Copy link") { UIPasteboard.general.url = Self.link }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Open the copied link in Safari or use manual setup in Settings → Quick launch.")
        }
    }
}
