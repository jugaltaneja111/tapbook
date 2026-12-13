import SwiftUI
import WidgetKit

struct BudgetEntry: TimelineEntry {
    var date: Date
    var snapshot: WidgetSnapshot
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
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

struct BudgetWidgetView: View {
    @Environment(\.widgetFamily) private var family
    var entry: BudgetEntry

    var body: some View {
        content
            .widgetURL(URL(string: "tapbook://log"))
            .containerBackground(for: .widget) {
                switch family {
                case .accessoryCircular, .accessoryRectangular, .accessoryInline:
                    AccessoryWidgetBackground()
                default:
                    Color(red: 0.07, green: 0.07, blue: 0.08)
                }
            }
    }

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
                .foregroundStyle(.white.opacity(0.6))
            Text(MoneyFormat.currency(primaryAmount, code: entry.snapshot.currencyCode))
                .font(.system(size: 28, weight: .bold, design: .serif))
                .foregroundStyle(.white)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            Text("Today \(MoneyFormat.currency(entry.snapshot.todaySpendDecimal, code: entry.snapshot.currencyCode))")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.55))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var medium: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("This cycle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.6))
                Text(MoneyFormat.currency(entry.snapshot.cycleSpendDecimal, code: entry.snapshot.currencyCode))
                    .font(.system(size: 32, weight: .bold, design: .serif))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
                if hasBudget {
                    progress
                    Text("Left \(MoneyFormat.currency(entry.snapshot.budgetLeftDecimal ?? 0, code: entry.snapshot.currencyCode))")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                } else {
                    Text("Set a budget in Tapbook")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
            Spacer(minLength: 0)
            VStack {
                Spacer()
                Text("Log")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.white, in: Capsule())
            }
        }
    }

    private var progress: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule()
                    .fill(Color(red: 1, green: 0.42, blue: 0.29))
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
    }
}
