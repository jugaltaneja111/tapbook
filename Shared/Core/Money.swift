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
    static func entry(_ text: String, code: String) -> String {
        guard code == "INR" else { return text }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard let whole = parts.first, whole.count > 3 else { return text }
        var prefix = whole.dropLast(3)
        var result = String(whole.suffix(3))
        while !prefix.isEmpty {
            result = String(prefix.suffix(2)) + "," + result
            prefix = prefix.dropLast(2)
        }
        return result + (parts.count > 1 ? "." + String(parts[1]) : "")
    }

    static func currency(_ amount: Decimal, code: String, locale: Locale = .current) -> String {
        let whole = amount == MoneyMath.round(amount, scale: 0)
        let key = "tapbook.money.\(locale.identifier).\(code).\(whole)"
        let cache = Thread.current.threadDictionary
        if let formatter = cache[key] as? NumberFormatter {
            return formatter.string(from: amount as NSDecimalNumber) ?? DecimalCoding.encode(amount)
        }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = code == "INR" ? Locale(identifier: "en_IN") : locale
        formatter.currencyCode = code
        if code == "INR" { formatter.groupingSize = 3; formatter.secondaryGroupingSize = 2 }
        let scale = fractionDigits(for: code)
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = whole ? 0 : scale
        cache[key] = formatter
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
        guard let fields = fields(in: url) else { return nil }
        return seed(from: fields, categoryName: fields.category, hint: nil)
    }

    /// Decides whether a log link can be saved immediately or must open the keypad.
    static func handoff(
        _ url: URL,
        categories: [Category],
        wallets: [Wallet],
        now: Date = Date(),
        calendar: Calendar = Calendars.expense()
    ) -> LogHandoff? {
        guard let fields = fields(in: url) else { return nil }
        guard fields.specifiesCategory, let rawCategory = fields.category, !rawCategory.isEmpty else {
            return .prefill(seed(from: fields, categoryName: nil, hint: nil))
        }
        guard let category = matchCategory(rawCategory, in: categories) else {
            var prefilled = seed(from: fields, categoryName: nil, hint: "No category named \(normalizedName(rawCategory)).")
            prefilled.category = nil
            return .prefill(prefilled)
        }
        let note = NoteRule.cleaned(fields.note)
        guard let amount = fields.amount, amount > 0 else {
            return .prefill(seed(from: fields, categoryName: category.name, hint: "Enter an amount."))
        }
        let wallet = matchWallet(fields.wallet, in: wallets) ?? defaultWallet(in: wallets)
        guard let wallet else {
            return .prefill(seed(from: fields, categoryName: category.name, hint: "Add a wallet first."))
        }
        let draft = TransactionDraft(
            walletID: wallet.id,
            categoryID: category.id,
            amount: amount,
            isCredit: fields.isCredit == true,
            note: note,
            occurredAt: occurredAt(day: fields.day, now: now, calendar: calendar),
            source: "shortcut"
        )
        return .save(draft)
    }

    static func parseAmount(_ raw: String) -> Decimal? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        text = text.replacingOccurrences(of: "\u{00a0}", with: "")
        text = text.replacingOccurrences(of: " ", with: "")
        let allowed = text.trimmingCharacters(in: CharacterSet(charactersIn: "₹$€£¥"))
        let pattern = #"^-?(?:[0-9]+(?:[.,][0-9]+)?|[.,][0-9]+|[0-9]{1,3}(?:,[0-9]{2})*,[0-9]{3}(?:\.[0-9]+)?|[0-9]{1,3}(?:,[0-9]{3})+(?:\.[0-9]+)?|[0-9]{1,3}(?:\.[0-9]{3})+,[0-9]+)$"#
        guard allowed.range(of: pattern, options: .regularExpression) != nil else { return nil }
        guard allowed.contains(where: \.isNumber) else { return nil }
        let normalized = normalizeSeparators(allowed)
        return DecimalCoding.decode(normalized)
    }

    static func normalizedName(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "+", with: " ")
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let first = text.first, !first.isLetter, !first.isNumber {
            text.removeFirst()
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private struct Fields {
        var amountText: String?
        var amount: Decimal?
        var category: String?
        var specifiesCategory: Bool
        var note: String?
        var wallet: String?
        var day: String?
        var isCredit: Bool?
    }

    private static func fields(in url: URL) -> Fields? {
        guard url.scheme?.lowercased() == "tapbook" else { return nil }
        let host = url.host?.lowercased() ?? ""
        let path = url.path.lowercased()
        guard host == "log" || path == "/log" || path == "log" else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQueryItems ?? []
        func value(_ name: String) -> String? {
            guard let raw = items.first(where: { $0.name.lowercased() == name })?.value else { return nil }
            // Preserve literal C++ and encoded plus signs. Older links use a single + for spaces.
            let encoded = raw.contains("++") ? raw : raw.replacingOccurrences(of: "+", with: " ")
            return (encoded.removingPercentEncoding ?? encoded).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let amountRaw = value("amount")
        let amount = amountRaw.flatMap(parseAmount)
        let amountText = amount.map { DecimalCoding.encode($0) } ?? amountRaw
        let creditRaw = value("credit")?.lowercased()
        let dayRaw = value("date")?.lowercased()
        let day = (dayRaw == "today" || dayRaw == "yesterday") ? dayRaw : nil
        let category = value("category")
        return Fields(
            amountText: amountText,
            amount: amount,
            category: category,
            specifiesCategory: category != nil,
            note: value("note"),
            wallet: value("wallet"),
            day: day,
            isCredit: creditRaw == nil ? nil : (creditRaw == "1" || creditRaw == "true" || creditRaw == "yes")
        )
    }

    private static func seed(from fields: Fields, categoryName: String?, hint: String?) -> LogSeed {
        LogSeed(
            amountText: fields.amountText,
            note: fields.note,
            isCredit: fields.isCredit,
            category: categoryName ?? (fields.specifiesCategory ? nil : fields.category),
            wallet: fields.wallet,
            day: fields.day,
            hint: hint
        )
    }

    static func matchCategory(_ raw: String, in categories: [Category]) -> Category? {
        let wanted = normalizedName(raw)
        guard !wanted.isEmpty else { return nil }
        if let exact = categories.first(where: { category in
            same(category.name, wanted) || same(normalizedName("\(category.emoji) \(category.name)"), wanted) || same("\(category.emoji) \(category.name)", raw.trimmingCharacters(in: .whitespacesAndNewlines))
        }) {
            return exact
        }
        let folded = fold(wanted)
        if folded.count >= 4 {
            let prefixes = categories.filter { category in
                let name = fold(category.name)
                guard min(name.count, folded.count) >= 4 else { return false }
                return name.hasPrefix(folded) || folded.hasPrefix(name)
            }
            if prefixes.count == 1 { return prefixes[0] }
        }
        let close = categories.filter { editDistance(fold($0.name), folded) <= 1 }
        return close.count == 1 ? close[0] : nil
    }

    static func editDistance(_ left: String, _ right: String) -> Int {
        let a = Array(left)
        let b = Array(right)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var current = Array(repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en"))
    }

    private static func matchWallet(_ raw: String?, in wallets: [Wallet]) -> Wallet? {
        guard let raw else { return nil }
        let wanted = normalizedName(raw)
        guard !wanted.isEmpty else { return nil }
        return wallets.first { wallet in
            !wallet.isArchived && (same(wallet.name, wanted) || same("\(wallet.emoji) \(wallet.name)", raw.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
    }

    private static func defaultWallet(in wallets: [Wallet]) -> Wallet? {
        let active = wallets.filter { !$0.isArchived }
        return active.first(where: \.isDefault) ?? active.first
    }

    private static func same(_ lhs: String, _ rhs: String) -> Bool {
        lhs.compare(rhs, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    private static func occurredAt(day: String?, now: Date, calendar: Calendar) -> Date {
        guard day == "yesterday" else { return now }
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        return BudgetCycle.noon(on: yesterday, calendar: calendar)
    }

    private static func normalizeSeparators(_ text: String) -> String {
        let hasDot = text.contains(".")
        let hasComma = text.contains(",")
        if hasDot && hasComma {
            let dot = text.lastIndex(of: ".")!
            let comma = text.lastIndex(of: ",")!
            if comma > dot {
                return text.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
            }
            return text.replacingOccurrences(of: ",", with: "")
        }
        if hasComma {
            let parts = text.split(separator: ",", omittingEmptySubsequences: false)
            if parts.count == 2, let fraction = parts.last, (1...2).contains(fraction.count), fraction.allSatisfy(\.isNumber) {
                return parts[0] + "." + fraction
            }
            return text.replacingOccurrences(of: ",", with: "")
        }
        return text
    }
}
