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

/// A code that was emailed but not entered yet. Held in memory only, so closing TapBook cancels
/// the sign-in.
struct PendingSignIn: Equatable {
    static let resendDelay: TimeInterval = 60

    var email: String
    var sentAt: Date

    func secondsUntilResend(at now: Date) -> Int {
        let left = Self.resendDelay - now.timeIntervalSince(sentAt)
        return Int(min(max(left, 0), Self.resendDelay).rounded(.up))
    }
}

enum SignInMessage {
    static let noAccount = "No TapBook account uses this email. Check it for a typo."

    /// Plain words for an error Supabase Auth sent. Older servers send only a message, so the
    /// "signups not allowed" text counts as no account too.
    static func text(for code: String?, message: String?) -> String? {
        if let code, let text = text(for: code) { return text }
        if let message, message.lowercased().contains("signups not allowed") { return noAccount }
        return nil
    }

    /// Plain words for the Supabase Auth errors a person can meet while signing in.
    static func text(for code: String) -> String? {
        switch code {
        // TapBook asks for a code only for an account that already exists, so an unknown email
        // gets one of these (otp_disabled, or signup_disabled once sign-ups are off) and no mail.
        case "otp_disabled", "signup_disabled", "user_not_found":
            return noAccount
        case "otp_expired":
            return "That code didn't work. Check the digits, or send a new code. Opening a link in the email also uses the code up."
        case "over_email_send_rate_limit":
            return "Too many codes were requested. Wait a minute, then try again."
        case "over_request_rate_limit":
            return "Too many tries. Wait a few minutes, then try again."
        case "email_address_invalid", "validation_failed":
            return "That email address doesn't look right."
        case "email_provider_disabled":
            return "Email sign-in is turned off in the Supabase project."
        default:
            return nil
        }
    }
}
