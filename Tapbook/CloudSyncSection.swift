import SwiftUI

/// Settings › Cloud sync: one row that opens setup, or the account once signed in.
struct CloudSyncSection: View {
    @Binding var settingUp: Bool
    @State private var cloud = CloudSync.shared

    var body: some View {
        Section {
            if cloud.phase == .ready {
                NavigationLink {
                    CloudAccountView()
                } label: {
                    row(symbol: cloud.problem == nil ? "checkmark.icloud.fill" : "exclamationmark.icloud.fill",
                        title: cloud.email ?? "Signed in",
                        detail: cloud.problem == nil ? cloud.statusText : "Needs attention",
                        warning: cloud.problem != nil)
                }
            } else {
                Button { settingUp = true } label: {
                    HStack {
                        setupRow
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Theme.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text("Cloud sync")
        } footer: {
            if cloud.phase != .ready {
                Text("Optional. TapBook keeps working offline without it.")
            }
        }
        .listRowBackground(Theme.card)
    }

    @ViewBuilder
    private var setupRow: some View {
        switch cloud.phase {
        case let .codeSent(address):
            row(symbol: "envelope.badge.fill", title: "Enter your code", detail: "Sent to \(address)")
        case .choosingFirstSync:
            row(symbol: "arrow.triangle.merge", title: "Finish setting up", detail: "Choose which expenses to keep")
        default:
            row(symbol: "icloud.fill",
                title: cloud.needsSignIn ? "Sign in again" : "Set up cloud sync",
                detail: cloud.needsSignIn ? "Syncing is paused" : "Back up and use TapBook on every device",
                warning: cloud.needsSignIn)
        }
    }

    private func row(symbol: String, title: String, detail: String, warning: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(.body, weight: .semibold))
                .foregroundStyle(warning ? Theme.destructive : Theme.accent)
                .frame(width: 38, height: 38)
                .background((warning ? Theme.destructive : Theme.accent).opacity(0.15), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(detail)
                    .font(.footnote)
                    .foregroundStyle(warning ? Theme.destructive : Theme.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// The signed-in account: sync status, a manual sync and signing out.
struct CloudAccountView: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @State private var cloud = CloudSync.shared
    @State private var confirmingSignOut = false

    var body: some View {
        List {
            Section {
                VStack(spacing: 10) {
                    CloudHero(symbol: cloud.problem == nil ? "checkmark.icloud.fill" : "exclamationmark.icloud.fill",
                              warning: cloud.problem != nil)
                    Text(cloud.email ?? "Signed in")
                        .font(.headline)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(cloud.statusText)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            }
            .listRowBackground(Theme.card)
            Section {
                Button { Task { await cloud.syncNow() } } label: {
                    HStack {
                        Text("Sync now")
                        Spacer()
                        if cloud.isWorking { ProgressView() }
                    }
                }
                .disabled(cloud.isWorking)
            } footer: {
                if let problem = cloud.problem {
                    Text(problem).foregroundStyle(Theme.destructive)
                } else {
                    Text("TapBook syncs on its own when you open it and after each change.")
                }
            }
            .listRowBackground(Theme.card)
            Section {
                Button("Sign out", role: .destructive) { confirmingSignOut = true }
            } footer: {
                Text("Your expenses stay on this device.")
            }
            .listRowBackground(Theme.card)
        }
        .scrollContentBackground(.hidden)
        .background((scheme == .dark ? Color.black : Theme.background).ignoresSafeArea())
        .navigationTitle("Cloud sync")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: cloud.phase) { _, phase in
            if phase != .ready { dismiss() }
        }
        .alert("Sign out of cloud sync?", isPresented: $confirmingSignOut) {
            Button("Sign out", role: .destructive) { Task { await cloud.signOut() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your expenses stay on this device. Changes stop going to the cloud until you sign in again.")
        }
    }
}

extension CloudSync {
    var statusText: String {
        if isWorking { return "Syncing…" }
        if problem != nil { return "Last sync didn't finish" }
        guard let lastSynced else { return "Signed in" }
        return "Synced at " + lastSynced.formatted(date: .omitted, time: .shortened)
    }
}

/// The round symbol at the top of the cloud screens.
struct CloudHero: View {
    var symbol: String
    var warning = false
    var size: CGFloat = 80

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(warning ? Theme.destructive : Theme.accent)
            .frame(width: size, height: size)
            .background((warning ? Theme.destructive : Theme.accent).opacity(0.15), in: Circle())
            .accessibilityHidden(true)
    }
}
