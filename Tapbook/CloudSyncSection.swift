import SwiftUI

/// Settings › Cloud sync: sign in with an emailed code, then sync on its own.
struct CloudSyncSection: View {
    @State private var cloud = CloudSync.shared
    @State private var address = ""
    @State private var code = ""
    @State private var confirmingSignOut = false
    @State private var confirmingReplace = false

    var body: some View {
        Section {
            switch cloud.phase {
            case .signedOut:
                TextField("Email", text: $address)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Email me a sign-in code") {
                    Task { await cloud.sendCode(to: address) }
                }
                .disabled(cloud.isWorking || address.isEmpty)
            case let .codeSent(sentTo):
                Text("Enter the code sent to \(sentTo).")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                TextField("Code", text: $code)
                    .keyboardType(.numberPad)
                    .textContentType(.oneTimeCode)
                Button("Sign in") {
                    Task {
                        await cloud.verify(code: code)
                        code = ""
                    }
                }
                .disabled(cloud.isWorking || code.filter(\.isNumber).count < 6)
                Button("Use another email") { cloud.startOver() }
            case .choosingFirstSync:
                Text("This device and your account both have expenses. TapBook saves a backup to Files first either way.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Merge both") { Task { await cloud.choose(.merge) } }
                Button("Use the cloud copy here", role: .destructive) { confirmingReplace = true }
                Button("Not now") { Task { await cloud.signOut() } }
            case .ready:
                LabeledContent("Account", value: cloud.email ?? "")
                LabeledContent("Status", value: status)
                Button("Sync now") { Task { await cloud.syncNow() } }
                    .disabled(cloud.isWorking)
                Button("Sign out", role: .destructive) { confirmingSignOut = true }
            }
            if let problem = cloud.problem {
                Text(problem)
                    .font(.footnote)
                    .foregroundStyle(Theme.destructive)
            }
        } header: {
            Text("Cloud sync")
        } footer: {
            Text("Copies your expenses to your own Supabase account, so a reinstall, a new signature or another iPhone or iPad gets them back after you sign in. TapBook keeps working offline.")
        }
        .listRowBackground(Theme.card)
        .alert("Sign out of cloud sync?", isPresented: $confirmingSignOut) {
            Button("Sign out", role: .destructive) { Task { await cloud.signOut() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your expenses stay on this device. Changes stop going to the cloud until you sign in again.")
        }
        .alert("Use the cloud copy here?", isPresented: $confirmingReplace) {
            Button("Use cloud copy", role: .destructive) { Task { await cloud.choose(.useCloud) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Expenses that are only on this device are hidden and kept in the backup TapBook saves to Files first.")
        }
    }

    private var status: String {
        if cloud.isWorking { return "Syncing…" }
        if let date = cloud.lastSynced {
            return "Synced at " + date.formatted(date: .omitted, time: .shortened)
        }
        return "Signed in"
    }
}
