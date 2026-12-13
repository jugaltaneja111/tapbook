import Foundation

/// An inclusive start and exclusive end.
struct DateRange: Equatable, Hashable {
    var start: Date
    var end: Date

    func contains(_ date: Date) -> Bool {
        date >= start && date < end
    }

    func dayCount(calendar: Calendar) -> Int {
        max(calendar.dateComponents([.day], from: start, to: end).day ?? 0, 0)
    }

    /// Days from the start through `now`, inclusive, capped at the length of the range.
    func elapsedDays(now: Date, calendar: Calendar) -> Int {
        if now < start { return 0 }
        let total = dayCount(calendar: calendar)
        if now >= end { return max(total, 1) }
        let today = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: start, to: today).day ?? 0
        return min(max(days + 1, 1), max(total, 1))
    }
}

enum Calendars {
    /// Gregorian, Monday-first. Salary-day math uses the day of this calendar, not the phone's calendar identifier.
    static func expense(timeZone: TimeZone = .current) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.firstWeekday = 2
        return calendar
    }
}

enum BudgetCycle {
    /// Salary day is capped at 28 so February always has a start day, including non-leap years.
    static func clampedStartDay(_ day: Int) -> Int {
        min(28, max(1, day))
    }

    static func range(containing date: Date, startDay: Int, calendar: Calendar) -> DateRange {
        let day = clampedStartDay(startDay)
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let year = parts.year ?? 1970
        let month = parts.month ?? 1
        let dayOfMonth = parts.day ?? 1
        let thisStart = dateOn(year: year, month: month, day: day, calendar: calendar)
        let start = dayOfMonth >= day
            ? thisStart
            : (calendar.date(byAdding: .month, value: -1, to: thisStart) ?? thisStart)
        let end = calendar.date(byAdding: .month, value: 1, to: start) ?? start
        return DateRange(start: start, end: end)
    }

    static func previous(containing date: Date, startDay: Int, calendar: Calendar) -> DateRange {
        let current = range(containing: date, startDay: startDay, calendar: calendar)
        let probe = current.start.addingTimeInterval(-1)
        return range(containing: probe, startDay: startDay, calendar: calendar)
    }

    /// Twelve cycles whose start day falls in the calendar year. A cycle that starts on 28 Dec runs into January.
    static func cyclesStarting(inYear year: Int, startDay: Int, calendar: Calendar) -> [DateRange] {
        let day = clampedStartDay(startDay)
        return (1...12).map { month in
            let start = dateOn(year: year, month: month, day: day, calendar: calendar)
            let end = calendar.date(byAdding: .month, value: 1, to: start) ?? start
            return DateRange(start: start, end: end)
        }
    }

    static func dayRange(containing date: Date, calendar: Calendar) -> DateRange {
        let start = calendar.startOfDay(for: date)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        return DateRange(start: start, end: end)
    }

    static func weekRange(containing date: Date, calendar: Calendar) -> DateRange {
        let startOfDay = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: startOfDay)
        let delta = (weekday - calendar.firstWeekday + 7) % 7
        let start = calendar.date(byAdding: .day, value: -delta, to: startOfDay) ?? startOfDay
        let end = calendar.date(byAdding: .day, value: 7, to: start) ?? start
        return DateRange(start: start, end: end)
    }

    static func calendarYear(containing date: Date, calendar: Calendar) -> DateRange {
        let year = calendar.component(.year, from: date)
        let start = dateOn(year: year, month: 1, day: 1, calendar: calendar)
        let end = dateOn(year: year + 1, month: 1, day: 1, calendar: calendar)
        return DateRange(start: start, end: end)
    }

    static func noon(on date: Date, calendar: Calendar) -> Date {
        var parts = calendar.dateComponents([.year, .month, .day], from: date)
        parts.hour = 12
        parts.minute = 0
        parts.second = 0
        return calendar.date(from: parts) ?? date
    }

    static func dateOn(year: Int, month: Int, day: Int, calendar: Calendar) -> Date {
        var parts = DateComponents()
        parts.calendar = calendar
        parts.timeZone = calendar.timeZone
        parts.year = year
        parts.month = month
        parts.day = day
        parts.hour = 0
        parts.minute = 0
        parts.second = 0
        return calendar.date(from: parts) ?? Date(timeIntervalSince1970: 0)
    }
}
