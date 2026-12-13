import Foundation

struct SpendSummary: Equatable {
    var expense: Decimal
    var credit: Decimal
    var net: Decimal
    var budget: Decimal?
    var budgetLeft: Decimal?
    var daysElapsed: Int
    var daysInPeriod: Int
    var dailyAverage: Decimal
    var projected: Decimal
    var previousNet: Decimal?
    var comparedToPrevious: Decimal?
}

struct CategoryBreakdown: Equatable, Identifiable {
    var id: String { categoryID }
    var categoryID: String
    var expense: Decimal
    var credit: Decimal
    var net: Decimal
    var share: Double
}

enum PeriodComparison: Equatable {
    case noEarlierSpending
    case changed(delta: Decimal, percent: Double)
}

struct CycleBar: Equatable, Identifiable {
    var id: TimeInterval { range.start.timeIntervalSince1970 }
    var monthNumber: Int
    var label: String
    var name: String
    var range: DateRange
    var net: Decimal

    var netDouble: Double {
        let value = NSDecimalNumber(decimal: net).doubleValue
        return value.isNaN ? 0 : value
    }
}

struct AnalyticsSnapshot: Equatable {
    var spent: Decimal
    var budget: Decimal?
    var budgetLeft: Decimal?
    var dailyAverage: Decimal
    var projected: Decimal
    var previousSpent: Decimal?
    var categories: [CategoryBreakdown]
    var bars: [CycleBar]
    var range: DateRange
    var showsBudget: Bool
    var showsProjection: Bool
    var comparisonTitle: String
}

struct DayGroup: Equatable, Identifiable {
    var id: TimeInterval { day.timeIntervalSince1970 }
    var day: Date
    var transactions: [Transaction]
    var net: Decimal
}

enum Analytics {
    static func net(of transactions: [Transaction]) -> Decimal {
        transactions.reduce(Decimal(0)) { partial, transaction in
            partial + signed(transaction)
        }
    }

    static func signed(_ transaction: Transaction) -> Decimal {
        transaction.isCredit ? -transaction.amount : transaction.amount
    }

    static func summarize(
        transactions: [Transaction],
        budget: Decimal?,
        period: DateRange,
        now: Date,
        calendar: Calendar,
        previousNet: Decimal? = nil
    ) -> SpendSummary {
        let expense = transactions.filter { !$0.isCredit }.reduce(Decimal(0)) { $0 + $1.amount }
        let credit = transactions.filter(\.isCredit).reduce(Decimal(0)) { $0 + $1.amount }
        let net = expense - credit
        let daysInPeriod = max(period.dayCount(calendar: calendar), 1)
        let elapsed = max(period.elapsedDays(now: now, calendar: calendar), 1)
        let average = MoneyMath.round(net / Decimal(elapsed))
        let projected = now >= period.end
            ? MoneyMath.round(net)
            : MoneyMath.round((net / Decimal(elapsed)) * Decimal(daysInPeriod))
        return SpendSummary(
            expense: expense,
            credit: credit,
            net: net,
            budget: budget,
            budgetLeft: budget.map { MoneyMath.round($0 - net) },
            daysElapsed: elapsed,
            daysInPeriod: daysInPeriod,
            dailyAverage: average,
            projected: projected,
            previousNet: previousNet,
            comparedToPrevious: previousNet.map { net - $0 }
        )
    }

    static func progress(net: Decimal, budget: Decimal?) -> (fraction: Double, isOver: Bool) {
        guard let budget, budget > 0 else { return (0, false) }
        let value = NSDecimalNumber(decimal: net / budget).doubleValue
        if value.isNaN { return (0, false) }
        return (min(max(value, 0), 1), net > budget)
    }

    static func categories(transactions: [Transaction], categoryOrder: [Category]) -> [CategoryBreakdown] {
        var expenseByID: [String: Decimal] = [:]
        var creditByID: [String: Decimal] = [:]
        for transaction in transactions {
            if transaction.isCredit {
                creditByID[transaction.categoryID, default: 0] += transaction.amount
            } else {
                expenseByID[transaction.categoryID, default: 0] += transaction.amount
            }
        }
        let ids = Set(expenseByID.keys).union(creditByID.keys)
        var rows = ids.map { id in
            let expense = expenseByID[id] ?? 0
            let credit = creditByID[id] ?? 0
            return CategoryBreakdown(categoryID: id, expense: expense, credit: credit, net: expense - credit, share: 0)
        }
        let positive = rows.reduce(Decimal(0)) { $0 + max($1.net, 0) }
        if positive > 0 {
            rows = rows.map { row in
                var copy = row
                if row.net > 0 {
                    copy.share = NSDecimalNumber(decimal: row.net / positive).doubleValue
                }
                return copy
            }
        }
        let order = Dictionary(uniqueKeysWithValues: categoryOrder.map { ($0.id, $0.sortOrder) })
        return rows.sorted { lhs, rhs in
            if lhs.net != rhs.net { return lhs.net > rhs.net }
            return (order[lhs.categoryID] ?? Int.max) < (order[rhs.categoryID] ?? Int.max)
        }
    }

    static func cycleBars(
        transactions: [Transaction],
        year: Int,
        startDay: Int,
        calendar: Calendar
    ) -> [CycleBar] {
        let cycles = BudgetCycle.cyclesStarting(inYear: year, startDay: startDay, calendar: calendar)
        let short = calendar.veryShortMonthSymbols
        let full = calendar.monthSymbols
        return cycles.enumerated().map { index, range in
            let net = net(of: transactions.filter { range.contains($0.occurredAt) })
            return CycleBar(
                monthNumber: index + 1,
                label: short.indices.contains(index) ? short[index] : "\(index + 1)",
                name: full.indices.contains(index) ? full[index] : "Month \(index + 1)",
                range: range,
                net: net
            )
        }
    }

    /// A previous period of zero is not a percentage change. The UI says there was no spending then.
    static func compare(current: Decimal, previous: Decimal) -> PeriodComparison {
        guard previous > 0 else { return .noEarlierSpending }
        let delta = current - previous
        let percent = NSDecimalNumber(decimal: (delta / previous) * 100).doubleValue
        return .changed(delta: delta, percent: percent)
    }

    static func queryWindow(
        period: AnalyticsPeriod,
        startDay: Int,
        now: Date,
        calendar: Calendar
    ) -> DateRange {
        switch period {
        case .week:
            let current = BudgetCycle.weekRange(containing: now, calendar: calendar)
            let previousStart = calendar.date(byAdding: .day, value: -7, to: current.start) ?? current.start
            return DateRange(start: previousStart, end: current.end)
        case .month:
            let current = BudgetCycle.range(containing: now, startDay: startDay, calendar: calendar)
            let previous = BudgetCycle.previous(containing: now, startDay: startDay, calendar: calendar)
            return DateRange(start: previous.start, end: current.end)
        case .year:
            let year = calendar.component(.year, from: now)
            let current = BudgetCycle.cyclesStarting(inYear: year, startDay: startDay, calendar: calendar)
            let previous = BudgetCycle.cyclesStarting(inYear: year - 1, startDay: startDay, calendar: calendar)
            let start = previous.first?.start ?? current[0].start
            let end = current.last?.end ?? current[0].end
            return DateRange(start: start, end: end)
        }
    }

    static func snapshot(
        period: AnalyticsPeriod,
        transactions: [Transaction],
        categories: [Category],
        monthlyBudget: Decimal?,
        startDay: Int,
        now: Date,
        calendar: Calendar
    ) -> AnalyticsSnapshot {
        switch period {
        case .week:
            let range = BudgetCycle.weekRange(containing: now, calendar: calendar)
            let previous = DateRange(
                start: calendar.date(byAdding: .day, value: -7, to: range.start) ?? range.start,
                end: range.start
            )
            return make(
                transactions: transactions,
                categories: categories,
                range: range,
                previous: previous,
                budget: nil,
                now: now,
                calendar: calendar,
                showsBudget: false,
                showsProjection: false,
                comparisonTitle: "Vs last week"
            )
        case .month:
            let range = BudgetCycle.range(containing: now, startDay: startDay, calendar: calendar)
            let previous = BudgetCycle.previous(containing: now, startDay: startDay, calendar: calendar)
            return make(
                transactions: transactions,
                categories: categories,
                range: range,
                previous: previous,
                budget: monthlyBudget,
                now: now,
                calendar: calendar,
                showsBudget: true,
                showsProjection: true,
                comparisonTitle: "Vs last cycle"
            )
        case .year:
            let year = calendar.component(.year, from: now)
            let cycles = BudgetCycle.cyclesStarting(inYear: year, startDay: startDay, calendar: calendar)
            let previousCycles = BudgetCycle.cyclesStarting(inYear: year - 1, startDay: startDay, calendar: calendar)
            let range = DateRange(start: cycles[0].start, end: cycles[11].end)
            let previous = DateRange(start: previousCycles[0].start, end: previousCycles[11].end)
            let yearBudget = monthlyBudget.map { $0 * 12 }
            var snapshot = make(
                transactions: transactions,
                categories: categories,
                range: range,
                previous: previous,
                budget: yearBudget,
                now: now,
                calendar: calendar,
                showsBudget: monthlyBudget != nil,
                showsProjection: true,
                comparisonTitle: "Vs last year"
            )
            snapshot.bars = cycleBars(transactions: transactions, year: year, startDay: startDay, calendar: calendar)
            return snapshot
        }
    }

    private static func make(
        transactions: [Transaction],
        categories: [Category],
        range: DateRange,
        previous: DateRange,
        budget: Decimal?,
        now: Date,
        calendar: Calendar,
        showsBudget: Bool,
        showsProjection: Bool,
        comparisonTitle: String
    ) -> AnalyticsSnapshot {
        let currentTx = transactions.filter { range.contains($0.occurredAt) }
        let previousTx = transactions.filter { previous.contains($0.occurredAt) }
        let summary = summarize(
            transactions: currentTx,
            budget: showsBudget ? budget : nil,
            period: range,
            now: now,
            calendar: calendar,
            previousNet: net(of: previousTx)
        )
        return AnalyticsSnapshot(
            spent: summary.net,
            budget: showsBudget ? budget : nil,
            budgetLeft: showsBudget ? summary.budgetLeft : nil,
            dailyAverage: summary.dailyAverage,
            projected: summary.projected,
            previousSpent: summary.previousNet,
            categories: self.categories(transactions: currentTx, categoryOrder: categories),
            bars: [],
            range: range,
            showsBudget: showsBudget,
            showsProjection: showsProjection,
            comparisonTitle: comparisonTitle
        )
    }
}

enum HistoryGrouping {
    static func groups(_ transactions: [Transaction], calendar: Calendar) -> [DayGroup] {
        let buckets = Dictionary(grouping: transactions) { transaction in
            calendar.startOfDay(for: transaction.occurredAt)
        }
        return buckets.keys.sorted(by: >).map { day in
            let items = (buckets[day] ?? []).sorted { lhs, rhs in
                if lhs.occurredAt != rhs.occurredAt { return lhs.occurredAt > rhs.occurredAt }
                return lhs.id > rhs.id
            }
            return DayGroup(day: day, transactions: items, net: Analytics.net(of: items))
        }
    }
}
