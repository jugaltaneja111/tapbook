import Charts
import SwiftUI

private struct Drill: Identifiable {
    var id: String
    var title: String
    var range: DateRange
    var categoryID: String?
}

struct AnalyticsView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("tapbook.ring") private var showRing = false
    @AppStorage("mask") private var mask = false
    @State private var angle: Double?
    @State private var offset = 0
    @AppStorage("analyticsPeriod") private var period: AnalyticsPeriod = .month
    @State private var walletID: String?
    @State private var selectedMonth: Int?
    @State private var drill: Drill?

    var body: some View {
        let _ = model.revision
        let snapshot = model.analytics(period: period, walletID: walletID, now: anchor)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScreenHeader(title: "Spending", subtitle: nil)
                FilterPills(options: AnalyticsPeriod.allCases, selection: period, title: \.title) { choice in
                    period = choice
                    offset = 0
                }
                periodControl(snapshot)
                summaryGrid(snapshot)
                if offset == 0, period == .month, let left = snapshot.budgetLeft, let budget = snapshot.budget, budget > 0 {
                    dailyLimit(left, end: snapshot.range.end)
                }
                if period == .year {
                    yearChart(snapshot)
                }
                categorySection(snapshot)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .readable(maxWidth: 760)
        .overlay {
            GeometryReader { proxy in
                Theme.background
                    .frame(height: proxy.safeAreaInsets.top)
                    .offset(y: -proxy.safeAreaInsets.top)
            }.allowsHitTesting(false)
        }
        .onChange(of: selectedMonth) { _, month in
            guard let month, let bar = snapshot.bars.first(where: { $0.monthNumber == month }) else { return }
            drill = Drill(id: "\(bar.id)", title: bar.name, range: bar.range, categoryID: nil)
            selectedMonth = nil
        }
        .sheet(item: $drill) { item in
            DrillView(drill: item, walletID: walletID)
                .environment(model)
        }
    }

    private var anchor: Date {
        DisplayMetrics.anchor(period: period, offset: offset, day: model.settings.cycleStartDay,
                              now: Date(), calendar: Calendars.expense())
    }

    private func periodControl(_ snapshot: AnalyticsSnapshot) -> some View {
        HStack(spacing: 4) {
            walletMenu
            Spacer(minLength: 0)
            Button { offset -= 1 } label: {
                Image(systemName: "chevron.left").frame(width: 36, height: 44)
            }.accessibilityLabel("Previous period")
            Button { offset = 0 } label: {
                Text(rangeLabel(snapshot.range)).font(.caption.weight(.semibold))
                    .multilineTextAlignment(.center).minimumScaleFactor(0.8)
            }.accessibilityHint("Return to current period")
            Button { offset += 1 } label: {
                Image(systemName: "chevron.right").frame(width: 36, height: 44)
            }.disabled(offset == 0).accessibilityLabel("Next period")
        }
    }

    private var walletMenu: some View {
        Menu {
            Button("All wallets") { walletID = nil }
            ForEach(model.activeWallets) { wallet in
                Button("\(wallet.emoji) \(wallet.name)") { walletID = wallet.id }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "wallet.pass")
                Text(walletTitle).lineLimit(1).minimumScaleFactor(0.75)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.bold))
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Theme.text)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Theme.card, in: Capsule())
        }
    }

    private var walletTitle: String {
        guard let walletID, let wallet = model.wallet(id: walletID) else { return "All wallets" }
        return "\(wallet.emoji) \(wallet.name)"
    }

    private func dailyLimit(_ left: Decimal, end: Date) -> some View {
        let calendar = Calendars.expense()
        let days = max(1, calendar.dateComponents([.day], from: calendar.startOfDay(for: Date()), to: end).day ?? 1)
        return HStack {
            Image(systemName: "calendar").foregroundStyle(Theme.accent)
            VStack(alignment: .leading) {
                Text(left < 0 ? "Over budget" : "Available per day").font(.headline)
                Text("\(days) days including today").font(.caption).foregroundStyle(Theme.secondary)
            }
            Spacer()
            Text(money(left < 0 ? -left : left / Decimal(days)))
                .font(.headline.monospacedDigit()).foregroundStyle(left < 0 ? Theme.destructive : Theme.accent)
        }.tapbookCard()
    }

    private func summaryGrid(_ snapshot: AnalyticsSnapshot) -> some View {
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        let spentTitle = offset != 0 ? "Net spent" : period == .year ? "Spent this year" : (period == .month ? "Spent this month" : "Spent this week")
        return VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: columns, spacing: 10) {
                summaryCard(title: spentTitle, value: money(snapshot.spent), detail: nil, progress: nil, over: false)
                if period == .month {
                    if snapshot.budget == nil {
                        Button { model.showingSettings = true } label: {
                            Label("Set budget", systemImage: "plus.circle").font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 58).tapbookCard()
                        }
                    } else { budgetCard(snapshot) }
                } else if period == .year, let budget = snapshot.budget, budget > 0 {
                    let progress = Analytics.progress(net: snapshot.spent, budget: budget)
                    summaryCard(
                        title: "Budget left",
                        value: money(snapshot.budgetLeft ?? 0),
                        detail: "of \(money(budget))",
                        progress: progress.fraction,
                        over: progress.isOver
                    )
                } else {
                    summaryCard(
                        title: "Daily average",
                        value: "\(money(snapshot.dailyAverage))/day",
                        detail: "\(snapshotDays(snapshot)) days in",
                        progress: nil,
                        over: false
                    )
                }
            }
            if offset == 0 && period != .week { paceLine(snapshot) }
            if (snapshot.previousSpent ?? 0) > 0 { comparisonCard(snapshot) }
        }
    }

    private func budgetCard(_ snapshot: AnalyticsSnapshot) -> some View {
        let value = snapshot.budget == nil ? "Not set" : money(snapshot.budgetLeft ?? 0)
        let progress = Analytics.progress(net: snapshot.spent, budget: snapshot.budget)
        return summaryCard(
            title: "Budget left",
            value: value,
            detail: snapshot.budget.map { "of \(money($0))" },
            progress: snapshot.budget == nil ? nil : progress.fraction,
            over: progress.isOver
        )
    }

    private func paceLine(_ snapshot: AnalyticsSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("On pace for \(money(MoneyMath.round(snapshot.projected, scale: 0)))")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.pace)
            Text("\(money(snapshot.dailyAverage))/day average")
                .font(.subheadline)
                .foregroundStyle(Theme.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func comparisonCard(_ snapshot: AnalyticsSnapshot) -> some View {
        let previous = snapshot.previousSpent ?? 0
        switch Analytics.compare(current: snapshot.spent, previous: previous) {
        case .noEarlierSpending:
            EmptyView()
        case let .changed(delta, percent):
            HStack {
                Text(offset == 0 ? snapshot.comparisonTitle : "Vs prior period")
                Spacer()
                Text(mask ? "••••" : String(format: "%+.0f%%", percent) + " · " + money(delta))
                    .foregroundStyle(delta > 0 ? Theme.destructive : Theme.credit)
            }.font(.subheadline.weight(.medium))
        }
    }

    private func snapshotDays(_ snapshot: AnalyticsSnapshot) -> Int {
        let calendar = Calendars.expense()
        return snapshot.range.elapsedDays(now: Date(), calendar: calendar)
    }

    private func summaryCard(title: String, value: String, detail: String?, progress: Double?, over: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.secondary)
            Text(value)
                .font(.system(size: 24, weight: .bold, design: .rounded))
                .foregroundStyle(over ? Theme.destructive : Theme.text)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            if let detail {
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(Theme.tertiary)
            }
            if let progress {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.line)
                        Capsule()
                            .fill(over ? Theme.destructive : Theme.pace)
                            .frame(width: proxy.size.width * progress)
                    }
                }
                .frame(height: 6)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
        .tapbookCard()
    }

    private func yearChart(_ snapshot: AnalyticsSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Monthly totals · Tap a month")
                .font(.subheadline)
                .foregroundStyle(Theme.secondary)
            Chart(snapshot.bars) { bar in
                BarMark(
                    x: .value("Month", bar.monthNumber),
                    y: .value("Spent", max(bar.netDouble, 0))
                )
                .foregroundStyle(Theme.pace)
                .cornerRadius(4)
            }
            .accessibilityHidden(mask)
            .chartYAxis(.hidden)
            .chartXAxis {
                AxisMarks(values: Array(1...12)) { value in
                    AxisValueLabel {
                        if let month = value.as(Int.self), snapshot.bars.indices.contains(month - 1) {
                            Text(snapshot.bars[month - 1].label)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(Theme.secondary)
                        }
                    }
                }
            }
            .chartXSelection(value: $selectedMonth)
            .frame(height: 160)
            VStack(spacing: 0) {
                ForEach(snapshot.bars) { bar in
                    Button {
                        drill = Drill(id: "\(bar.id)", title: bar.name, range: bar.range, categoryID: nil)
                    } label: {
                        HStack {
                            Text(bar.name)
                                .foregroundStyle(Theme.text)
                            Spacer()
                            Text(money(bar.net))
                                .foregroundStyle(bar.net < 0 ? Theme.credit : Theme.secondary)
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.plain)
                }
            }
            if model.settings.cycleStartDay != 1 {
                Text("Each bar is a budget cycle starting on day \(model.settings.cycleStartDay).")
                    .font(.caption)
                    .foregroundStyle(Theme.tertiary)
            }
        }
        .tapbookCard()
    }

    private func categorySection(_ snapshot: AnalyticsSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("By category").font(.headline)
                Spacer()
                Picker("Category view", selection: $showRing) {
                    Text("List").tag(false)
                    Text("Chart").tag(true)
                }.pickerStyle(.segmented).frame(maxWidth: 146)
            }
            if snapshot.categories.isEmpty {
                Text("No expenses in this period.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
            } else {
                if showRing && snapshot.categories.contains(where: { $0.share > 0 }) {
                    Chart(snapshot.categories.filter { $0.share > 0 }) { row in
                        SectorMark(angle: .value("Share", row.share), innerRadius: .ratio(0.74), angularInset: 1.5)
                            .foregroundStyle(Color(hex: model.category(id: row.categoryID)?.colorHex ?? "8E8E93"))
                    }
                    .chartAngleSelection(value: $angle)
                    .onChange(of: angle) { _, selection in
                        guard var position = selection else { return }
                        angle = nil
                        for entry in snapshot.categories where entry.share > 0 {
                            position -= Double(entry.share)
                            if position <= 0, let category = model.category(id: entry.categoryID) {
                                drill = Drill(id: category.id, title: category.name, range: snapshot.range, categoryID: category.id)
                                break
                            }
                        }
                    }
                    .frame(height: 176)
                    .overlay {
                        VStack {
                            Text("Net spent").font(.caption).foregroundStyle(Theme.secondary)
                            Text(money(snapshot.spent)).font(.headline).lineLimit(1).minimumScaleFactor(0.6)
                        }.frame(width: 110).allowsHitTesting(false)
                    }
                    .accessibilityHidden(true)
                }
                ForEach(snapshot.categories) { row in
                    Button {
                        if let category = model.category(id: row.categoryID) {
                            drill = Drill(
                                id: category.id + String(snapshot.range.start.timeIntervalSince1970),
                                title: category.name,
                                range: snapshot.range,
                                categoryID: category.id
                            )
                        }
                    } label: {
                        categoryRow(row)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .tapbookCard()
    }

    private func categoryRow(_ row: CategoryBreakdown) -> some View {
        let category = model.category(id: row.categoryID)
        let color = Color(hex: category?.colorHex ?? "8E8E93")
        let percent = row.share <= 0 ? "0%" : (row.share < 0.01 ? "<1%" : "\(Int((row.share * 100).rounded()))%")
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(category?.emoji ?? "")
                Text(category?.name ?? "Category")
                    .foregroundStyle(Theme.text)
                Spacer()
                Text(money(row.net))
                    .foregroundStyle(row.net < 0 ? Theme.credit : Theme.text)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.secondary)
            }
            .font(.system(size: 15, weight: .semibold))
            HStack(spacing: 8) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.line)
                    Capsule()
                        .fill(color)
                        .frame(width: max(4, proxy.size.width * min(max(row.share, 0), 1)))
                }
            }
            .frame(height: 5)
            Text(percent).font(.caption.monospacedDigit()).foregroundStyle(Theme.secondary).frame(width: 42, alignment: .trailing)
            }
        }
        .padding(.vertical, 5)
    }

    private func money(_ amount: Decimal) -> String {
        mask ? "••••" : MoneyFormat.currency(amount, code: model.settings.currencyCode)
    }

    private func rangeLabel(_ range: DateRange) -> String {
        let start = range.start.formatted(.dateTime.day().month(.abbreviated))
        let end = range.end.addingTimeInterval(-1).formatted(.dateTime.day().month(.abbreviated))
        return "\(start) – \(end) " + range.end.addingTimeInterval(-1).formatted(.dateTime.year())
    }
}

private struct DrillView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var drill: Drill
    var walletID: String?

    var body: some View {
        let transactions = model.transactions(in: drill.range, walletID: walletID, categoryID: drill.categoryID)
        NavigationStack {
            List {
                if transactions.isEmpty {
                    Text("Nothing in this period.")
                        .foregroundStyle(Theme.secondary)
                        .listRowBackground(Theme.card)
                } else {
                    ForEach(transactions) { transaction in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                let note = transaction.note.trimmingCharacters(in: .whitespacesAndNewlines)
                                let category = model.category(id: transaction.categoryID)?.name ?? "Expense"
                                if drill.categoryID != nil {
                                    Text(note.isEmpty ? category : note)
                                        .font(.headline)
                                } else {
                                    Text(category)
                                    if !note.isEmpty {
                                        Text(note)
                                            .font(.caption)
                                            .foregroundStyle(Theme.secondary)
                                    }
                                }
                                Text(transaction.occurredAt.formatted(date: .abbreviated, time: .shortened))
                                    .font(.caption2)
                                    .foregroundStyle(Theme.tertiary)
                            }
                            Spacer()
                            MoneyText(
                                amount: transaction.amount,
                                code: model.settings.currencyCode,
                                credit: transaction.isCredit
                            )
                        }
                        .listRowBackground(Theme.card)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle(drill.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
