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
    @State private var custom: DateRange?
    @State private var choosingDates = false
    @State private var from = Date()
    @State private var through = Date()

    var body: some View {
        NavigationStack {
            spending
                .navigationTitle("Spending")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(isPresented: Binding(
                    get: { drill != nil },
                    set: { if !$0 { drill = nil } }
                )) {
                    if let drill {
                        DrillView(drill: drill, walletID: walletID, periodLabel: rangeLabel(drill.range))
                    }
                }
        }
    }

    private var spending: some View {
        let _ = model.revision
        let snapshot = currentSnapshot()
        let rows = model.transactions(in: snapshot.range, walletID: walletID, categoryID: nil)
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScreenHeader(title: "Spending", subtitle: nil)
                if custom == nil {
                    FilterPills(options: AnalyticsPeriod.allCases, selection: period, title: \.title) { choice in
                        period = choice
                        offset = 0
                    }
                    periodControl(snapshot)
                } else {
                    HStack {
                        walletMenu
                        Spacer()
                        Button("Return to periods") { custom = nil }
                    }
                }
                Button {
                    from = min(snapshot.range.start, Date())
                    through = min(snapshot.range.end.addingTimeInterval(-1), Date())
                    choosingDates = true
                } label: {
                    Label(custom == nil ? "Custom dates" : rangeLabel(snapshot.range), systemImage: "calendar")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(Theme.card, in: Capsule())
                }
                if custom != nil {
                    HStack {
                        summaryCard(title: "Net spent", value: money(snapshot.spent), detail: nil, progress: nil, over: false)
                        summaryCard(title: "Daily average", value: money(snapshot.dailyAverage), detail: nil, progress: nil, over: false)
                    }
                } else {
                    summaryGrid(snapshot)
                    if offset == 0, period == .month, let left = snapshot.budgetLeft, let budget = snapshot.budget, budget > 0 {
                        dailyLimit(left, end: snapshot.range.end)
                    }
                    if period == .year { yearChart(snapshot) }
                }
                categorySection(snapshot)
                if custom == nil && period == .month {
                    MonthlyReview(snapshot: snapshot, walletID: walletID) { range in
                        drill = Drill(id: rangeLabel(range), title: "Spending", range: range, categoryID: nil)
                    }
                }
                SpendingCalendar(range: snapshot.range, rows: rows) { date in
                    let day = SpendingInsights.interval(date, date, calendar: Calendars.expense())
                    let title = date.formatted(date: .abbreviated, time: .omitted)
                    drill = Drill(id: title, title: title, range: day, categoryID: nil)
                }
                .id(snapshot.range.start.timeIntervalSince1970.description + "-" + snapshot.range.end.timeIntervalSince1970.description)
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
        .sheet(isPresented: $choosingDates) {
            NavigationStack {
                Form {
                    DatePicker("From", selection: $from, in: ...Date(), displayedComponents: .date)
                    DatePicker("Through", selection: $through, in: from...max(from, Date()), displayedComponents: .date)
                }
                .onChange(of: from) { if through < from { through = from } }
                .navigationTitle("Custom dates")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { choosingDates = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Apply") {
                            custom = SpendingInsights.interval(from, through, calendar: Calendars.expense())
                            choosingDates = false
                        }
                    }
                }
            }.presentationDetents([.medium, .large])
        }
        .onChange(of: selectedMonth) { _, month in
            guard let month, let bar = snapshot.bars.first(where: { $0.monthNumber == month }) else { return }
            drill = Drill(id: "\(bar.id)", title: bar.name, range: bar.range, categoryID: nil)
            selectedMonth = nil
        }
    }

    private func currentSnapshot() -> AnalyticsSnapshot {
        guard let range = custom else {
            return model.analytics(period: period, walletID: walletID, now: anchor)
        }
        let rows = model.transactions(in: range, walletID: walletID, categoryID: nil)
        let net = Analytics.net(of: rows)
        let days = max(1, range.dayCount(calendar: Calendars.expense()))
        return AnalyticsSnapshot(spent: net, budget: nil, budgetLeft: nil,
            dailyAverage: MoneyMath.round(net / Decimal(days)), projected: net, previousSpent: nil,
            categories: Analytics.categories(transactions: rows, categoryOrder: model.categories),
            bars: [], range: range, showsBudget: false, showsProjection: false, comparisonTitle: "")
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
            .font(.system(.footnote, weight: .semibold))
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
                .font(.system(.subheadline, weight: .semibold))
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
                .font(.system(.title, design: .rounded, weight: .bold))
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
                .accessibilityLabel(Text(bar.label))
                .accessibilityValue(Text(money(bar.net)))
                .cornerRadius(4)
            }
            .accessibilityHidden(mask)
            .chartYAxis(.hidden)
            .chartXAxis {
                AxisMarks(values: Array(1...12)) { value in
                    AxisValueLabel {
                        if let month = value.as(Int.self), snapshot.bars.indices.contains(month - 1) {
                            Text(snapshot.bars[month - 1].label)
                                .font(.system(.caption, weight: .medium))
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
                        .font(.system(.subheadline, weight: .semibold))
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
                            .accessibilityLabel(Text(model.category(id: row.categoryID)?.name ?? "Category"))
                            .accessibilityValue(Text("\(Int((row.share * 100).rounded()))%"))
                    }
                    .accessibilityHidden(mask)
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
            .font(.system(.subheadline, weight: .semibold))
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
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("mask") private var mask = false
    @State private var editing: Transaction?
    @State private var pending: Transaction?
    let drill: Drill
    let walletID: String?
    let periodLabel: String

    var body: some View {
        let _ = model.revision
        let rows = model.transactions(in: drill.range, walletID: walletID, categoryID: drill.categoryID)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                summary(DisplayMetrics(rows))
                    .padding(.vertical, 20)
                if rows.isEmpty {
                    ContentUnavailableView("No entries in this period", systemImage: "calendar")
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { row in
                            Button {
                                if mask { pending = row } else { editing = row }
                            } label: {
                                entry(row)
                            }
                            .buttonStyle(.plain)
                            .accessibilityHint("Edit transaction")
                            Divider()
                        }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 24)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .navigationTitle(drill.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .alert("Show this amount in the editor?", isPresented: Binding(
            get: { pending != nil },
            set: { if !$0 { pending = nil } }
        ), presenting: pending) { row in
            Button("Edit") { editing = row }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(item: $editing) { row in
            EditTransactionView(transaction: row).environment(model)
        }
    }

    private func summary(_ metrics: DisplayMetrics) -> some View {
        let category = drill.categoryID.flatMap { model.category(id: $0) }
        let color = category.map { Color(hex: $0.colorHex) } ?? Theme.accent
        let count = metrics.count == 1 ? "1 entry" : "\(metrics.count) entries"
        return HStack(spacing: 14) {
            ZStack {
                Circle().fill(color.opacity(0.16))
                if let category {
                    Text(category.emoji).font(.system(size: 30))
                } else {
                    Image(systemName: "calendar").font(.title2).foregroundStyle(color)
                }
            }
            .frame(width: 56, height: 56)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(mask ? "••••" : MoneyFormat.currency(metrics.net, code: model.settings.currencyCode))
                    .font(.system(.largeTitle, design: .rounded, weight: .bold))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.5)
                Text(count + " · " + periodLabel)
                    .font(.subheadline).foregroundStyle(Theme.secondary)
                if let walletID, let wallet = model.wallet(id: walletID) {
                    Text("\(wallet.emoji) \(wallet.name)").font(.subheadline).foregroundStyle(Theme.secondary)
                }
            }
        }
    }

    private func entry(_ row: Transaction) -> some View {
        let category = model.category(id: row.categoryID)
        let note = row.note.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = category?.name ?? "Expense"
        let date = row.occurredAt.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        let time = row.occurredAt.formatted(date: .omitted, time: .shortened)
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 12))
        return HStack(spacing: 12) {
            Circle().fill(Color(hex: category?.colorHex ?? "8E8E93"))
                .frame(width: 9, height: 9)
                .accessibilityHidden(true)
            layout {
                VStack(alignment: .leading, spacing: 4) {
                    Text(note.isEmpty ? name : note)
                        .font(.headline).foregroundStyle(Theme.text)
                        .multilineTextAlignment(.leading)
                    if drill.categoryID == nil && !note.isEmpty {
                        Text(name).font(.subheadline).foregroundStyle(Theme.secondary)
                    }
                    Text(date + " · " + time)
                        .font(.subheadline).foregroundStyle(Theme.secondary)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                MoneyText(amount: row.amount, code: model.settings.currencyCode, credit: row.isCredit)
                    .lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1)
            }
        }
        .padding(.vertical, 14)
        .contentShape(Rectangle())
    }
}
