import SwiftUI
import UIKit

enum ShortcutLaunch {
    /// Published next to Tapbook.ipa. `releases/latest` updates when 1.1.0 (and later) is published.
    static let hosted = URL(string: "https://github.com/jugaltaneja111/tapbook/releases/latest/download/LogExpense.shortcut")!

    static func importURL() -> URL? {
        var components = URLComponents()
        components.scheme = "shortcuts"
        components.host = "import-shortcut"
        components.queryItems = [
            URLQueryItem(name: "url", value: hosted.absoluteString),
            URLQueryItem(name: "name", value: "Log Expense"),
            URLQueryItem(name: "silent", value: "false")
        ]
        return components.url
    }

    static func bundledFile() -> URL? {
        Bundle.main.url(forResource: "LogExpense", withExtension: "shortcut")
    }

    /// Opens the Shortcuts import preview. Returns false when Shortcuts cannot take the link.
    @discardableResult
    static func openImport() -> Bool {
        guard let url = importURL(), UIApplication.shared.canOpenURL(url) else { return false }
        UIApplication.shared.open(url)
        return true
    }
}

struct QuickLaunchSection: View {
    @Environment(AppModel.self) private var model
    @State private var shareFile: ShareFile?
    @State private var guide: LaunchGuide?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !model.settings.shortcutInstalled {
                Text("Add the shortcut first")
                    .font(.system(size: 20, weight: .bold))
                Text("Tap the button, then press Add Shortcut on the preview that opens. The shortcut asks how much and opens Tapbook with that amount filled in.")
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
                if ShortcutLaunch.bundledFile() != nil {
                    Button("Share the shortcut file instead") {
                        if let file = ShortcutLaunch.bundledFile() {
                            shareFile = ShareFile(url: file)
                        }
                    }
                    .font(.footnote)
                    .foregroundStyle(Theme.tertiary)
                    .frame(maxWidth: .infinity)
                }
            } else {
                Text("Log Expense is ready to attach.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
                Button("Add Shortcut again", action: addShortcut)
                    .font(.subheadline.weight(.semibold))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Theme.pace.opacity(0.85), lineWidth: 1.5)
        )
        setupRows
        .sheet(item: $shareFile) { file in
            ShareLink(item: file.url, preview: SharePreview("Log Expense", image: Image(systemName: "square.and.arrow.up"))) {
                Label("Open in Shortcuts", systemImage: "square.and.arrow.up")
                    .font(.headline)
                    .padding()
            }
            .presentationDetents([.medium])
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
        if ShortcutLaunch.openImport() { return }
        if let file = ShortcutLaunch.bundledFile() {
            shareFile = ShareFile(url: file)
        } else {
            model.show(StoreError.invalid("The shortcut file isn’t in this build yet. Update Tapbook from the latest release, then try again."))
        }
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
