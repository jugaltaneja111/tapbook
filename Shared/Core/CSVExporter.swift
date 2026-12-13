import Foundation

enum CSVExporter {
    static let header = "date,wallet,category,type,amount,currency,note"

    static func render(
        transactions: [Transaction],
        wallets: [Wallet],
        categories: [Category],
        currencyCode: String,
        calendar: Calendar
    ) -> String {
        let walletNames = Dictionary(uniqueKeysWithValues: wallets.map { ($0.id, $0.name) })
        let categoryNames = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.name) })
        let sorted = transactions.sorted { lhs, rhs in
            if lhs.occurredAt != rhs.occurredAt { return lhs.occurredAt < rhs.occurredAt }
            return lhs.id < rhs.id
        }
        var lines = [header]
        for transaction in sorted {
            let fields = [
                dayString(transaction.occurredAt, calendar: calendar),
                walletNames[transaction.walletID] ?? "",
                categoryNames[transaction.categoryID] ?? "",
                transaction.isCredit ? "credit" : "expense",
                DecimalCoding.encode(transaction.amount),
                currencyCode,
                transaction.note
            ]
            lines.append(fields.map(escape).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func escape(_ value: String) -> String {
        if value.contains(",") || value.contains("\"") || value.contains("\n") || value.contains("\r") {
            return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return value
    }

    private static func dayString(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
