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
