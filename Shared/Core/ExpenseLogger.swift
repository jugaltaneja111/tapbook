import Foundation

/// Every entry needs a short note, whatever its category. The Log screen, the edit screen,
/// log links and the Shortcut all check notes here, so the rule never depends on a category's name.
enum NoteRule {
    static let missingMessage = "Add a short note, like “Lunch” or “Auto to office”."

    static func cleaned(_ note: String?) -> String {
        (note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isSatisfied(_ note: String?) -> Bool {
        !cleaned(note).isEmpty
    }

    /// Returns the trimmed note, or throws when it is empty.
    static func require(_ note: String?) throws -> String {
        let text = cleaned(note)
        guard !text.isEmpty else { throw StoreError.invalid(missingMessage) }
        return text
    }
}

enum ExpenseLogger {
    struct Outcome: Equatable {
        /// False when the same save arrived a moment earlier and nothing new was written.
        var saved: Bool
        var message: String
    }

    /// Writes one expense into the shared store. A second identical save within a few seconds,
    /// for the same date, is not written again, and the outcome says so.
    @discardableResult
    static func commit(
        amount: Double,
        categoryID: String,
        walletID: String? = nil,
        note: String? = nil,
        occurredAt: Date? = nil,
        now: Date = Date(),
        store: ExpenseStore
    ) throws -> Outcome {
        let settings = store.settings()
        let scale = MoneyFormat.fractionDigits(for: settings.currencyCode)
        let decimal = MoneyMath.decimal(from: amount, scale: scale)
        guard decimal > 0 else {
            throw StoreError.invalid("Enter an amount greater than zero.")
        }
        guard let category = store.categories().first(where: { $0.id == categoryID }) else {
            throw StoreError.invalid("That category is no longer in Tapbook.")
        }
        let cleaned = try NoteRule.require(note)
        guard let resolvedWallet = walletID ?? store.activeWalletID() else {
            throw StoreError.invalid("Add a wallet in Tapbook first.")
        }
        guard store.wallets(includeArchived: false).contains(where: { $0.id == resolvedWallet }) else {
            throw StoreError.invalid("Choose a wallet.")
        }
        let when = occurredAt ?? now
        let formatted = MoneyFormat.currency(decimal, code: settings.currencyCode, locale: Locale(identifier: "en_IN"))
        // The date the Shortcut asked for is part of the key, so the same amount logged for two
        // different days is saved twice. An empty date means "now" and keeps catching repeats.
        let dateKey = occurredAt.map { String(Int64($0.timeIntervalSince1970.rounded())) } ?? "now"
        let key = [DecimalCoding.encode(decimal), categoryID, resolvedWallet, cleaned, dateKey].joined(separator: "|")
        guard ExpenseSaveGuard.accept(key: key, now: now, directory: store.directory) else {
            return Outcome(saved: false, message: duplicateMessage(formatted: formatted, name: category.name))
        }
        let draft = TransactionDraft(
            walletID: resolvedWallet,
            categoryID: categoryID,
            amount: decimal,
            isCredit: false,
            note: cleaned,
            occurredAt: when,
            source: TransactionSource.siri
        )
        _ = try store.addTransaction(draft, now: now)
        StoreSync.publish(store.widgetSnapshot(now: now, calendar: Calendars.expense()))
        return Outcome(saved: true, message: "Saved \(formatted) · \(category.name)")
    }

    static func duplicateMessage(formatted: String, name: String) -> String {
        "Tapbook saved \(formatted) · \(name) a moment ago, so this one wasn’t added again."
    }
}

enum ExpenseSaveGuard {
    private struct Stamp: Codable {
        var key: String
        var at: Date
    }

    static func accept(key: String, now: Date, directory: URL, window: TimeInterval = 4) -> Bool {
        let url = directory.appendingPathComponent("last-intent-save.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var previousKey: String?
        var previousAt: Date?
        if let data = try? Data(contentsOf: url), let stamp = try? decoder.decode(Stamp.self, from: data) {
            previousKey = stamp.key
            previousAt = stamp.at
        }
        guard LogSaveDeduper.accept(key: key, now: now, previousKey: previousKey, previousAt: previousAt, window: window) else {
            return false
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(Stamp(key: key, at: now)) {
            try? data.write(to: url, options: .atomic)
        }
        return true
    }
}

enum ShortcutCalculation {
    static func amount(_ input: String, digits: Int) throws -> Double {
        let invalid = StoreError.invalid("Enter a positive amount or a sum like 250 + 180 - 30. Use a decimal point and no grouping commas.")
        guard input.utf8.count <= 256 else { throw invalid }
        let expression = input.replacingOccurrences(of: "−", with: "-")
        var total = Decimal.zero
        var subtract = false
        var token = ""
        for character in expression + "+" {
            if character != "+" && character != "-" {
                token.append(character)
                continue
            }
            let term = token.trimmingCharacters(in: .whitespaces)
            let parts = term.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count == 1 || parts.count == 2,
                  parts[0].count <= 12,
                  parts.allSatisfy({ !$0.isEmpty && $0.utf8.allSatisfy { (48...57).contains($0) } }),
                  parts.count == 1 || parts[1].count <= digits,
                  let value = Decimal(string: term, locale: Locale(identifier: "en_US_POSIX")) else { throw invalid }
            total += subtract ? -value : value
            token = ""
            subtract = character == "-"
        }
        let result = NSDecimalNumber(decimal: total).doubleValue
        guard total > 0, total < 1_000_000_000_000,
              MoneyMath.decimal(from: result, scale: digits) == total else { throw invalid }
        return result
    }
}
