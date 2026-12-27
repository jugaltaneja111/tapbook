import Foundation

/// Reads the emailed sign-in code out of whatever was typed or pasted.
enum SignInCode {
    /// The code length set in the Supabase project (Auth › Email › OTP length).
    static let length = 8
    /// Supabase's shortest code. The Sign in button works from here if the project's length changes.
    static let minimum = 6

    static func clean(_ text: String) -> String {
        // A pasted email can hold other numbers, so a run of exactly the right length wins.
        let runs = text.split { !isDigit($0) }
        if runs.count > 1, let exact = runs.first(where: { $0.count == length }) { return String(exact) }
        return String(text.filter(isDigit).prefix(length))
    }

    private static func isDigit(_ character: Character) -> Bool {
        character.isASCII && character.isNumber
    }
}

enum SignInEmail {
    static func clean(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Catches slips before a code is wasted. Supabase does the real check.
    static func looksValid(_ text: String) -> Bool {
        let parts = clean(text).split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].contains(where: \.isWhitespace),
              !parts[0].contains(where: \.isWhitespace) else { return false }
        let labels = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        return labels.count >= 2 && labels.allSatisfy { !$0.isEmpty }
    }
}

/// A code that was emailed but not entered yet. Kept so that leaving for the email app and coming
/// back, even after iOS closed TapBook, returns to the code step. It never holds the code itself.
struct PendingSignIn: Equatable {
    static let resendDelay: TimeInterval = 60
    static let lifetime: TimeInterval = 3600

    var email: String
    var sentAt: Date

    func isUsable(at now: Date) -> Bool {
        let age = now.timeIntervalSince(sentAt)
        return age >= 0 && age < Self.lifetime
    }

    func secondsUntilResend(at now: Date) -> Int {
        let left = Self.resendDelay - now.timeIntervalSince(sentAt)
        return Int(min(max(left, 0), Self.resendDelay).rounded(.up))
    }

    private static let emailKey = "cloud.pendingEmail"
    private static let sentKey = "cloud.pendingSentAt"

    static func load(from defaults: UserDefaults = .standard, now: Date = Date()) -> PendingSignIn? {
        guard let email = defaults.string(forKey: emailKey) else { return nil }
        let pending = PendingSignIn(email: email, sentAt: Date(timeIntervalSince1970: defaults.double(forKey: sentKey)))
        return pending.isUsable(at: now) ? pending : nil
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(email, forKey: Self.emailKey)
        defaults.set(sentAt.timeIntervalSince1970, forKey: Self.sentKey)
    }

    static func clear(from defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: emailKey)
        defaults.removeObject(forKey: sentKey)
    }
}

enum SignInMessage {
    /// Plain words for the Supabase Auth errors a person can meet while signing in.
    static func text(for code: String) -> String? {
        switch code {
        case "otp_expired":
            return "That code didn't work. Check the digits, or send a new code. Opening a link in the email also uses the code up."
        case "over_email_send_rate_limit":
            return "Too many codes were requested. Wait a minute, then try again."
        case "over_request_rate_limit":
            return "Too many tries. Wait a few minutes, then try again."
        case "email_address_invalid", "validation_failed":
            return "That email address doesn't look right."
        case "signup_disabled", "otp_disabled", "email_provider_disabled":
            return "New sign-ins are turned off in the Supabase project."
        default:
            return nil
        }
    }
}
