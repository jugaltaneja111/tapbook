import Foundation

// Aggregates the filtered rows before any day is collapsed.
struct DisplayMetrics {
    let gross: Decimal
    let credits: Decimal
    let count: Int
    let expenseCount: Int
    var net: Decimal { gross - credits }
    var average: Decimal? { expenseCount == 0 ? nil : gross / Decimal(expenseCount) }

    init(_ rows: [Transaction]) {
        let expenses = rows.filter { !$0.isCredit }
        expenseCount = expenses.count
        count = rows.count
        gross = expenses.reduce(Decimal.zero) { $0 + $1.amount }
        credits = rows.filter(\.isCredit).reduce(Decimal.zero) { $0 + $1.amount }
    }

    static func anchor(period: AnalyticsPeriod, offset: Int, day: Int, now: Date, calendar: Calendar) -> Date {
        guard offset < 0 else { return now }
        switch period {
        case .week: return calendar.date(byAdding: .day, value: 7 * offset, to: now) ?? now
        case .month:
            let start = BudgetCycle.range(containing: now, startDay: day, calendar: calendar).start
            return calendar.date(byAdding: .month, value: offset + 1, to: start)?.addingTimeInterval(-1) ?? now
        case .year: return calendar.date(byAdding: .year, value: offset, to: now) ?? now
        }
    }

    static func suggestedColor(_ palette: [String], used: [String]) -> String {
        let counts = Dictionary(grouping: used.map { $0.uppercased() }, by: { $0 })
        return palette.min { (counts[$0]?.count ?? 0) < (counts[$1]?.count ?? 0) } ?? "4C8DFF"
    }
}

enum CategorySymbol {
    // Iterate grapheme clusters so flags, families and skin tones stay intact.
    static func first(in input: String) -> String? {
        for character in input {
            let scalars = character.unicodeScalars
            guard let base = scalars.first, base.properties.isEmoji else { continue }
            if base.properties.isEmojiPresentation || scalars.contains(where: { $0.value == 0xFE0F || $0.value == 0x20E3 }) {
                return String(character)
            }
        }
        return nil
    }
}

struct TapUsage {
    var recent: [String] = []
    var frequent: [String] = []
    var wallet: [String: String] = [:]

    init(_ rows: [Transaction] = []) {
        var counts: [String: Int] = [:]
        for row in rows where !row.isCredit {
            let id = row.categoryID
            if wallet[id] == nil {
                wallet[id] = row.walletID
                recent.append(id)
            }
            counts[id, default: 0] += 1
        }
        frequent = recent.sorted { counts[$0, default: 0] > counts[$1, default: 0] }
    }
}

struct TapTemplate: Identifiable, Codable {
    var id = UUID()
    let title: String
    let categoryID: String
    let walletID: String
    let amount: Decimal
    let code: String
    let credit: Bool
    let note: String
}
