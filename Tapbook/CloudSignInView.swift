import SwiftUI
import UIKit

/// Cloud sync setup, one step at a time: email, code, which expenses to keep, done.
struct CloudSignInView: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var cloud = CloudSync.shared

    var body: some View {
        NavigationStack {
            ScrollView {
                Group {
                    switch cloud.phase {
                    case .signedOut: EmailStep()
                    case let .codeSent(address): CodeStep(address: address)
                    case .choosingFirstSync: FirstSyncStep()
                    case .ready: FinishStep { dismiss() }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 12)
                .padding(.bottom, 32)
                .readable(maxWidth: 440)
                .transition(.opacity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .background((scheme == .dark ? Color.black : Theme.background).ignoresSafeArea())
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: cloud.phase)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .font(.body)
        .tint(Theme.accent)
        .presentationDragIndicator(.visible)
        .onDisappear {
            // A typing slip shouldn't greet the next visit. A failed sync still shows in Settings.
            if cloud.phase != .ready { cloud.clearProblem() }
        }
    }
}

// MARK: - Steps

private struct EmailStep: View {
    @State private var cloud = CloudSync.shared
    @State private var address = CloudSync.shared.lastEmail
    @FocusState private var focused: Bool

    private var ready: Bool { SignInEmail.looksValid(address) }

    var body: some View {
        VStack(spacing: 24) {
            StepHeader(symbol: "icloud.fill", title: "Never lose an expense",
                       detail: "Sign in with your email. There's no password to remember.")
            VStack(alignment: .leading, spacing: 16) {
                benefit("arrow.clockwise", "Get everything back after a reinstall")
                benefit("ipad.and.iphone", "Same book on your iPhone and iPad")
                benefit("wifi.slash", "Still works offline, syncs later")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(4)
            .tapbookCard()
            VStack(alignment: .leading, spacing: 10) {
                TextField("Email address", text: $address)
                    .textContentType(.emailAddress)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.continue)
                    .focused($focused)
                    .onSubmit(send)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 54)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(focused ? Theme.accent : Theme.line, lineWidth: focused ? 2 : 1)
                    }
                    .onChange(of: address) { _, _ in cloud.clearProblem() }
                ProblemText(problem: cloud.problem)
            }
            PrimaryButton(title: "Email me a code", working: cloud.isWorking, enabled: ready, action: send)
            Text("Use the email of your TapBook account. Expenses are copied to your own Supabase project.")
                .font(.footnote)
                .foregroundStyle(Theme.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private func benefit(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol)
                .font(.system(.body, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(width: 28)
                .accessibilityHidden(true)
            Text(text)
                .font(.subheadline.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func send() {
        guard ready else { return }
        focused = false
        Task { await cloud.sendCode(to: address) }
    }
}

private struct CodeStep: View {
    let address: String
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("haptics") private var haptics = true
    @State private var cloud = CloudSync.shared
    @State private var code = ""
    @State private var resent = false
    @State private var shakes: CGFloat = 0
    @State private var failures = 0
    @State private var focused = true

    var body: some View {
        // Compact, so the button and the resend line stay above the keyboard.
        VStack(spacing: 16) {
            StepHeader(symbol: "envelope.badge.fill", title: "Check your email",
                       detail: "Enter the \(SignInCode.length)-digit code sent to\n\(address)", compact: true)
            VStack(spacing: 12) {
                CodeField(code: $code, focused: $focused, failed: cloud.problem != nil, locked: cloud.isWorking)
                    .modifier(Shake(travel: shakes))
                ProblemText(problem: cloud.problem)
            }
            HStack(spacing: 12) {
                PasteButton(payloadType: String.self) { items in
                    if let text = items.first { code = SignInCode.clean(text) }
                }
                .buttonBorderShape(.capsule)
                Button { openEmail() } label: {
                    Label("Open email", systemImage: "envelope")
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
            }
            .disabled(cloud.isWorking)
            PrimaryButton(title: "Sign in", working: cloud.isWorking,
                          enabled: code.count >= SignInCode.minimum, action: submit)
            VStack(spacing: 4) {
                resend
                Button("Use another email") { cloud.startOver() }
                    .frame(minHeight: 44)
            }
            .font(.subheadline.weight(.semibold))
            .disabled(cloud.isWorking)
        }
        .onChange(of: code) { _, new in
            if !new.isEmpty { cloud.clearProblem() }
            if new.count == SignInCode.length { submit() }
        }
        .sensoryFeedback(.error, trigger: failures)
    }

    private var resend: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let wait = cloud.pending?.secondsUntilResend(at: context.date) ?? 0
            if wait > 0 {
                Text(resent ? "New code sent. Send another in \(wait)s" : "Send a new code in \(wait)s")
                    .monospacedDigit()
                    .foregroundStyle(Theme.secondary)
                    .frame(minHeight: 44)
            } else {
                Button("Send a new code") {
                    Task {
                        if await cloud.sendCode(to: address) {
                            code = ""
                            resent = true
                            focused = true
                        }
                    }
                }
                .frame(minHeight: 44)
            }
        }
    }

    private func submit() {
        guard !cloud.isWorking else { return }
        let entered = code
        Task {
            let result = await cloud.verify(code: entered)
            guard result != .accepted else { return }
            if haptics { failures += 1 }
            if result == .rejected {
                code = ""
                if !reduceMotion { withAnimation(.linear(duration: 0.35)) { shakes += 1 } }
            }
            focused = true
        }
    }

    /// Gmail for a Gmail address when it is installed, otherwise Apple Mail.
    private func openEmail() {
        guard let mail = URL(string: "message://") else { return }
        guard address.hasSuffix("@gmail.com"), let gmail = URL(string: "googlegmail://") else {
            openURL(mail)
            return
        }
        openURL(gmail) { opened in
            if !opened { openURL(mail) }
        }
    }
}

private struct FirstSyncStep: View {
    @State private var cloud = CloudSync.shared
    @State private var choosing = false
    @State private var confirmingReplace = false

    var body: some View {
        VStack(spacing: 24) {
            StepHeader(symbol: "arrow.triangle.merge", title: "You have expenses in both places",
                       detail: "Choose what to keep. TapBook saves a backup to Files first.")
            VStack(spacing: 12) {
                option("arrow.triangle.merge", "Merge both",
                       "Keep everything from this device and the cloud.", recommended: true) { choose(.merge) }
                option("icloud.and.arrow.down", "Use the cloud copy",
                       "Hide expenses that are only on this device.", recommended: false) { confirmingReplace = true }
            }
            .disabled(choosing)
            ProblemText(problem: cloud.problem)
            Button("Not now") { Task { await cloud.signOut() } }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .disabled(choosing)
        }
        .alert("Use the cloud copy here?", isPresented: $confirmingReplace) {
            Button("Use cloud copy", role: .destructive) { choose(.useCloud) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Expenses that are only on this device are hidden and kept in the backup TapBook saves to Files first.")
        }
    }

    private func choose(_ choice: CloudSync.FirstSyncChoice) {
        choosing = true
        Task {
            await cloud.choose(choice)
            choosing = false
        }
    }

    private func option(_ symbol: String, _ title: String, _ detail: String, recommended: Bool,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(.title3, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 32)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline).foregroundStyle(Theme.text)
                    if recommended {
                        Text("Recommended").font(.caption.weight(.bold)).foregroundStyle(Theme.accent)
                    }
                    Text(detail).font(.subheadline).foregroundStyle(Theme.secondary)
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(4)
            .tapbookCard()
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(recommended ? Theme.accent : Theme.line, lineWidth: recommended ? 2 : 1)
            }
        }
        .buttonStyle(PressStyle())
    }
}

private struct FinishStep: View {
    var done: () -> Void
    @AppStorage("haptics") private var haptics = true
    @State private var cloud = CloudSync.shared
    @State private var successes = 0

    private var finished: Bool { cloud.lastSynced != nil && !cloud.isWorking && cloud.problem == nil }

    var body: some View {
        VStack(spacing: 24) {
            if let problem = cloud.problem, !cloud.isWorking {
                StepHeader(symbol: "exclamationmark.icloud.fill", title: "Signed in, not synced yet",
                           detail: "Your expenses are safe on this device.", warning: true)
                ProblemText(problem: problem)
                PrimaryButton(title: "Try again", working: false, enabled: true) { Task { await cloud.syncNow() } }
                Button("Later", action: done)
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: 44)
            } else if finished {
                StepHeader(symbol: "checkmark.icloud.fill", title: "You're all set",
                           detail: "TapBook now syncs on its own as\n\(cloud.email ?? "your account")")
                PrimaryButton(title: "Done", working: false, enabled: true, action: done)
            } else {
                StepHeader(symbol: "arrow.triangle.2.circlepath.icloud.fill", title: "Syncing your expenses",
                           detail: "The first sync can take a moment.")
                ProgressView().controlSize(.large)
            }
        }
        .padding(.top, 48)
        .onChange(of: finished) { _, now in
            if now, haptics { successes += 1 }
        }
        .sensoryFeedback(.success, trigger: successes)
    }
}

// MARK: - Pieces

private struct StepHeader: View {
    var symbol: String
    var title: String
    var detail: String
    var warning = false
    var compact = false

    var body: some View {
        VStack(spacing: compact ? 8 : 12) {
            CloudHero(symbol: symbol, warning: warning, size: compact ? 56 : 80)
                .padding(.bottom, compact ? 0 : 4)
            Text(title)
                .font(.system(.title, design: .rounded, weight: .bold))
                .foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(Theme.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }
}

private struct PrimaryButton: View {
    var title: String
    var working: Bool
    var enabled: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Text(title).opacity(working ? 0 : 1)
                if working { ProgressView().tint(Theme.onAccent) }
            }
            .font(.headline)
            .foregroundStyle(Theme.onAccent)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(Theme.accent, in: Capsule())
        }
        .buttonStyle(PressStyle())
        .disabled(!enabled || working)
        .opacity(enabled || working ? 1 : 0.4)
        .accessibilityLabel(working ? "Working" : title)
    }
}

private struct ProblemText: View {
    var problem: String?

    var body: some View {
        if let problem {
            Label(problem, systemImage: "exclamationmark.circle.fill")
                .font(.footnote.weight(.medium))
                .foregroundStyle(Theme.destructive)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// One plain system text field for the code. The keyboard's code suggestion only fills a field
/// that iOS can see and edit normally, so this field is not hidden behind digit boxes, has no
/// delegate, and its text is never rewritten while iOS is typing into it. The digits are read out
/// of whatever it holds; only Paste and clearing a wrong code write back into it.
private struct CodeField: View {
    @Binding var code: String
    @Binding var focused: Bool
    var failed: Bool
    var locked: Bool
    @State private var text = ""
    @FocusState private var fieldFocused: Bool

    var body: some View {
        TextField("", text: $text, prompt: Text(String(repeating: "–", count: SignInCode.length)))
            .keyboardType(.numberPad)
            .textContentType(.oneTimeCode)
            .autocorrectionDisabled()
            .font(.system(size: 28, weight: .semibold, design: .monospaced))
            .kerning(6)
            .multilineTextAlignment(.center)
            .foregroundStyle(Theme.text)
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(failed ? Theme.destructive : (fieldFocused ? Theme.accent : Theme.line),
                            lineWidth: failed || fieldFocused ? 2 : 1)
            }
            .focused($fieldFocused)
            .disabled(locked)
            .accessibilityLabel("Sign-in code")
            .onChange(of: text) { _, new in
                let digits = SignInCode.clean(new)
                if code != digits { code = digits }
            }
            .onChange(of: code) { _, new in
                if SignInCode.clean(text) != new { text = new }
            }
            .onChange(of: fieldFocused) { _, now in
                if focused != now { focused = now }
            }
            .onChange(of: focused) { _, now in
                if fieldFocused != now { fieldFocused = now }
            }
            .task {
                // Focus once the screen has finished appearing, so the keyboard and its
                // code suggestion come up with it.
                try? await Task.sleep(nanoseconds: 350_000_000)
                if focused { fieldFocused = true }
            }
    }
}

private struct Shake: GeometryEffect {
    var travel: CGFloat

    var animatableData: CGFloat {
        get { travel }
        set { travel = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 8 * sin(travel * .pi * 6), y: 0))
    }
}
