import Foundation

enum ExportFiles {
    static func write(text: String, name: String, directory: URL? = nil) throws -> URL {
        try write(data: Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8), name: name, directory: directory)
    }

    static func write(data: Data, name: String, directory: URL? = nil) throws -> URL {
        let folder = directory ?? FileManager.default.temporaryDirectory
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }
}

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

    static func escape(_ input: String) -> String {
        let first = input.trimmingCharacters(in: .whitespacesAndNewlines).first
        let risky = first.map { "=+-@＝＋－＠".contains($0) } ?? false
        let value = risky ? "'" + input : input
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
