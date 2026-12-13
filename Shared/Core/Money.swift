import Foundation

enum DecimalCoding {
    static let locale = Locale(identifier: "en_US_POSIX")

    static func encode(_ value: Decimal) -> String {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 8
        formatter.usesGroupingSeparator = false
        formatter.decimalSeparator = "."
        return formatter.string(from: value as NSDecimalNumber) ?? "0"
    }

    static func decode(_ text: String) -> Decimal? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return Decimal(string: trimmed, locale: locale)
    }
}

enum MoneyMath {
    static func round(_ value: Decimal, scale: Int = 2) -> Decimal {
        var input = value
        var output = Decimal()
        NSDecimalRound(&output, &input, scale, .plain)
        return output
    }

    static func decimal(from value: Double, scale: Int = 2) -> Decimal {
        round(Decimal(value), scale: scale)
    }
}

enum MoneyFormat {
    static func currency(_ amount: Decimal, code: String, locale: Locale = .current) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code
        formatter.locale = locale
        let scale = fractionDigits(for: code)
        let whole = amount == MoneyMath.round(amount, scale: 0)
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = whole ? 0 : scale
        return formatter.string(from: amount as NSDecimalNumber) ?? DecimalCoding.encode(amount)
    }

    static func fractionDigits(for code: String) -> Int {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code
        return max(0, min(formatter.maximumFractionDigits, 3))
    }

    /// Short label for a Lock Screen circle. Home Screen widgets use `currency`.
    static func compact(_ amount: Decimal, code: String) -> String {
        let symbol = CurrencyCatalog.symbol(for: code)
        let value = NSDecimalNumber(decimal: amount).doubleValue
        let absolute = abs(value)
        let number: String
        if absolute >= 100_000 {
            number = String(format: "%.0fk", value / 1_000)
        } else if absolute >= 1_000 {
            number = String(format: "%.1fk", value / 1_000)
        } else {
            number = String(format: "%.0f", value.rounded())
        }
        return symbol + number
    }
}

enum AmountKey: Equatable {
    case digit(Int)
    case decimal
    case backspace

    var id: String {
        switch self {
        case let .digit(value): return "d\(value)"
        case .decimal: return "dot"
        case .backspace: return "back"
        }
    }
}

enum AmountEntry {
    static func apply(_ key: AmountKey, to text: String, fractionDigits: Int) -> String {
        switch key {
        case let .digit(value):
            return appendDigit(value, to: text, fractionDigits: fractionDigits)
        case .decimal:
            guard fractionDigits > 0, !text.contains(".") else { return text }
            return text + "."
        case .backspace:
            guard text.count > 1 else { return "0" }
            let next = String(text.dropLast())
            return next.isEmpty ? "0" : next
        }
    }

    static func decimal(from text: String) -> Decimal {
        var normalized = text
        if normalized.hasSuffix(".") {
            normalized.removeLast()
        }
        if normalized.isEmpty || normalized == "." {
            return 0
        }
        return DecimalCoding.decode(normalized) ?? 0
    }

    static func sanitize(_ raw: String, fractionDigits: Int) -> String {
        var result = ""
        var seenDot = false
        var fraction = 0
        for character in raw {
            if character.isNumber {
                if seenDot {
                    if fraction >= max(fractionDigits, 0) { continue }
                    fraction += 1
                } else if result == "0" {
                    result = ""
                }
                if !seenDot && result.count >= 9 { continue }
                result.append(character)
            } else if (character == "." || character == ",") && fractionDigits > 0 && !seenDot {
                if result.isEmpty { result = "0" }
                result.append(".")
                seenDot = true
            }
        }
        return result.isEmpty ? "0" : result
    }

    private static func appendDigit(_ digit: Int, to text: String, fractionDigits: Int) -> String {
        let digit = min(9, max(0, digit))
        if let dot = text.firstIndex(of: ".") {
            let fraction = text[text.index(after: dot)...]
            if fraction.count >= fractionDigits { return text }
            return text + String(digit)
        }
        if text == "0" { return String(digit) }
        if text.count >= 9 { return text }
        return text + String(digit)
    }
}

enum CurrencyCatalog {
    static let codes: [String] = Locale.Currency.isoCurrencies.map(\.identifier).sorted()

    static func symbol(for code: String) -> String {
        if code == "INR" { return "₹" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code
        formatter.locale = Locale.current
        let symbol = formatter.currencySymbol?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return symbol.isEmpty ? code : symbol
    }

    static func name(for code: String, locale: Locale = .current) -> String {
        locale.localizedString(forCurrencyCode: code) ?? code
    }
}

enum LogLink {
    static func parse(_ url: URL) -> LogSeed? {
        guard url.scheme?.lowercased() == "tapbook" else { return nil }
        let host = url.host?.lowercased() ?? ""
        let path = url.path.lowercased()
        let isLog = host == "log" || path == "/log" || path == "log"
        guard isLog else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? {
            items.first { $0.name.lowercased() == name }?.value
        }
        let creditRaw = value("credit")?.lowercased()
        let credit = creditRaw == "1" || creditRaw == "true" || creditRaw == "yes"
        return LogSeed(
            amountText: value("amount"),
            note: value("note"),
            isCredit: creditRaw == nil ? nil : credit,
            category: value("category"),
            wallet: value("wallet")
        )
    }
}
