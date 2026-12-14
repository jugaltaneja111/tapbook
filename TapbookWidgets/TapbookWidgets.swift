import SwiftUI
import WidgetKit

struct BudgetEntry: TimelineEntry {
    var date: Date
    var snapshot: WidgetSnapshot
    var options = WidgetOptions.load()
}

struct BudgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> BudgetEntry {
        BudgetEntry(date: Date(), snapshot: .placeholder)
    }

    func getSnapshot(in context: Context, completion: @escaping (BudgetEntry) -> Void) {
        completion(BudgetEntry(date: Date(), snapshot: WidgetLoader.load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BudgetEntry>) -> Void) {
        let entry = BudgetEntry(date: Date(), snapshot: WidgetLoader.load())
        let next = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date().addingTimeInterval(1800)
        let midnight = BudgetCycle.dayRange(containing: entry.date, calendar: Calendars.expense()).end
        completion(Timeline(entries: [entry], policy: .after(min(next, midnight))))
    }
}

struct BudgetWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: BudgetEntry

    var body: some View {
        Group {
            if entry.options.hidden {
                Label("Log", systemImage: "plus.circle.fill").widgetAccentable()
            } else { content.privacySensitive() }
        }
            .environment(\.colorScheme, scheme)
            .widgetURL(URL(string: "tapbook://log"))
            .containerBackground(for: .widget) {
                switch family {
                case .accessoryCircular, .accessoryRectangular, .accessoryInline:
                    AccessoryWidgetBackground()
                default:
                    scheme == .dark ? Color.black : Color.white
                }
            }
    }

    @Environment(\.colorScheme) private var currentScheme
    private var scheme: ColorScheme { entry.options.appearance == "light" ? .light : (entry.options.appearance == "dark" ? .dark : currentScheme) }

    @ViewBuilder
    private var content: some View {
        switch family {
        case .accessoryCircular:
            circular
        case .accessoryRectangular:
            rectangular
        case .systemMedium:
            medium
        default:
            small
        }
    }

    private var circular: some View {
        VStack(spacing: 0) {
            Text(MoneyFormat.compact(primaryAmount, code: entry.snapshot.currencyCode))
                .font(.system(size: 14, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.5)
            Text(hasBudget ? "left" : "spent")
                .font(.system(size: 9, weight: .medium))
        }
        .widgetAccentable()
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("This cycle")
                .font(.caption2)
                .widgetAccentable()
            Text(MoneyFormat.currency(entry.snapshot.cycleSpendDecimal, code: entry.snapshot.currencyCode))
                .font(.headline)
            if let left = entry.snapshot.budgetLeftDecimal {
                Text("Left \(MoneyFormat.currency(left, code: entry.snapshot.currencyCode))")
                    .font(.caption)
            } else {
                Text("Today \(MoneyFormat.currency(entry.snapshot.todaySpendDecimal, code: entry.snapshot.currencyCode))")
                    .font(.caption)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(hasBudget ? "Left" : "Spent")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(MoneyFormat.currency(primaryAmount, code: entry.snapshot.currencyCode))
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(.primary)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            Text("Today \(MoneyFormat.currency(entry.snapshot.todaySpendDecimal, code: entry.snapshot.currencyCode))")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var medium: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("This cycle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(MoneyFormat.currency(entry.snapshot.cycleSpendDecimal, code: entry.snapshot.currencyCode))
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(.primary)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                if hasBudget {
                    progress
                    Text("Left \(MoneyFormat.currency(entry.snapshot.budgetLeftDecimal ?? 0, code: entry.snapshot.currencyCode))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Set a budget in Tapbook")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            VStack {
                Spacer()
                Text("Log")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(scheme == .dark ? Color.black : Color.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(entry.options.tint(scheme), in: Capsule())
            }
        }
    }

    private var progress: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule()
                    .fill(entry.options.tint(scheme))
                    .frame(width: proxy.size.width * entry.snapshot.progressFraction)
            }
        }
        .frame(height: 8)
    }

    private var hasBudget: Bool {
        (entry.snapshot.budgetDecimal ?? 0) > 0
    }

    private var primaryAmount: Decimal {
        if hasBudget, let left = entry.snapshot.budgetLeftDecimal {
            return left
        }
        return entry.snapshot.cycleSpendDecimal
    }
}

struct TapbookBudgetWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TapbookBudget", provider: BudgetProvider()) { entry in
            BudgetWidgetView(entry: entry)
        }
        .configurationDisplayName("Tapbook")
        .description("Cycle spend, budget left, and a tap to log.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

@main
struct TapbookWidgets: WidgetBundle {
    var body: some Widget {
        TapbookBudgetWidget()
        QuickEntryWidget()
        TodayEntryWidget()
        PaceEntryWidget()
        FavouritesEntryWidget()
    }
}


private extension WidgetOptions {
    func tint(_ scheme: ColorScheme) -> Color {
        let dark = scheme == .dark
        switch accent {
        case "Ocean": return dark ? .cyan : .blue
        case "Iris": return dark ? .indigo.opacity(0.95) : .purple
        case "Coral": return dark ? .orange : .red
        case "Rose": return .pink
        case "Mono": return dark ? .white : .black
        default: return dark ? .mint : Color(red: 0.01, green: 0.40, blue: 0.32)
        }
    }
}

private enum ShortcutWidgetMode: String {
    case quick, today, pace, favourites
    var title: String {
        switch self {
        case .quick: return "Quick Log"
        case .today: return "Today"
        case .pace: return "Daily budget"
        case .favourites: return "Favourites"
        }
    }
    var icon: String {
        switch self {
        case .quick: return "plus.circle.fill"
        case .today: return "sun.max.fill"
        case .pace: return "calendar"
        case .favourites: return "star.fill"
        }
    }
}

private extension ShortcutWidgetMode {
    @MainActor var configuration: some WidgetConfiguration {
        let mode = self
        return StaticConfiguration(kind: "Tapbook." + mode.rawValue, provider: BudgetProvider()) { entry in
            ActionWidgetView(mode: mode, entry: entry)
        }
        .configurationDisplayName(Text(mode.title))
        .description(Text(mode == .today ? "Net spending today across all wallets. Tap for today’s history." : (mode == .favourites ? "Choose a saved favourite to review." : "Tap to open expense entry.")))
        .supportedFamilies([.systemSmall, .accessoryRectangular, .accessoryCircular])
    }
}

private struct QuickEntryWidget: Widget {
    var body: some WidgetConfiguration { ShortcutWidgetMode.quick.configuration }
}

private struct TodayEntryWidget: Widget {
    var body: some WidgetConfiguration { ShortcutWidgetMode.today.configuration }
}

private struct PaceEntryWidget: Widget {
    var body: some WidgetConfiguration { ShortcutWidgetMode.pace.configuration }
}

private struct FavouritesEntryWidget: Widget {
    var body: some WidgetConfiguration { ShortcutWidgetMode.favourites.configuration }
}

private struct ActionWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var current
    let mode: ShortcutWidgetMode
    let entry: BudgetEntry
    private var detail: String {
        let data = entry.snapshot
        if mode == .quick { return "Add expense" }
        if mode == .favourites { return "Choose entry" }
        if mode == .today ? !entry.options.showsToday : entry.options.hidden { return "Hidden" }
        if data.updatedAt.timeIntervalSince1970 <= 0 { return "Open Tapbook" }
        if mode == .today {
            guard Calendars.expense().isDate(data.updatedAt, inSameDayAs: entry.date) else { return "Refresh in app" }
            return MoneyFormat.currency(data.todaySpendDecimal, code: data.currencyCode)
        }
        guard let left = data.budgetLeftDecimal else { return "Set budget" }
        let days = WidgetOptions.remainingDays(now: entry.date, day: entry.options.startDay, calendar: Calendars.expense())
        return MoneyFormat.currency(max(0, left) / Decimal(days), code: data.currencyCode)
    }

    var body: some View {
        let scheme: ColorScheme = entry.options.appearance == "light" ? .light : (entry.options.appearance == "dark" ? .dark : current)
        VStack(alignment: .leading, spacing: 5) {
            Image(systemName: mode.icon).font(.title2).widgetAccentable().foregroundStyle(entry.options.tint(scheme))
            if family != .accessoryCircular {
                if family == .systemSmall { Spacer() }
                Text(mode.title).font(.caption.bold()).foregroundStyle(.secondary)
                Text(detail).font(family == .systemSmall ? .title3.bold() : .caption.bold())
                    .minimumScaleFactor(0.55).lineLimit(1)
                    .privacySensitive(mode == .today || mode == .pace)
            }
        }
        .frame(maxWidth: .infinity, alignment: family == .accessoryCircular ? .center : .leading)
        .environment(\.colorScheme, scheme)
        .widgetURL(URL(string: mode == .today ? "tapbook://today" : (mode == .favourites ? "tapbook://favourites" : "tapbook://log")))
        .containerBackground(for: .widget) {
            if family == .systemSmall { scheme == .dark ? Color.black : Color.white }
            else { AccessoryWidgetBackground() }
        }
    }
}
