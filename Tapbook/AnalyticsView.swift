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
    @State private var period: AnalyticsPeriod = .month
    @State private var walletID: String?
    @State private var selectedMonth: String?
    @State private var drill: Drill?

    var body: some View {
        let _ = model.revision
        let snapshot = model.analytics(period: period, walletID: walletID)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ScreenHeader(title: "Spending", subtitle: rangeLabel(snapshot.range))
                FilterPills(options: AnalyticsPeriod.allCases, selection: period, title: \.title) { period = $0 }
                walletMenu
                summaryGrid(snapshot)
                if period == .year {
                    yearChart(snapshot)
                }
                categorySection(snapshot)
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 28)
        }
        .readable(maxWidth: 560)
        .onChange(of: selectedMonth) { _, name in
            guard let name, let bar = snapshot.bars.first(where: { $0.name == name }) else { return }
            drill = Drill(id: bar.name, title: bar.name, range: bar.range, categoryID: nil)
            selectedMonth = nil
        }
        .sheet(item: $drill) { item in
            DrillView(drill: item, walletID: walletID)
                .environment(model)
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
                Text(walletTitle)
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

    private func summaryGrid(_ snapshot: AnalyticsSnapshot) -> some View {
        let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return LazyVGrid(columns: columns, spacing: 10) {
            summaryCard(title: "Total spent", value: money(snapshot.spent), detail: nil, progress: nil, over: false)
            if snapshot.showsBudget, let budget = snapshot.budget, budget > 0 {
                let progress = Analytics.progress(net: snapshot.spent, budget: budget)
                summaryCard(
                    title: "Budget left",
                    value: money(snapshot.budgetLeft ?? 0),
                    detail: "of \(money(budget))",
                    progress: progress.fraction,
                    over: progress.isOver
                )
            }
            summaryCard(title: "Daily average", value: money(snapshot.dailyAverage), detail: nil, progress: nil, over: false)
            if snapshot.showsProjection {
                summaryCard(title: period == .year ? "Year-end projection" : "Month-end projection", value: money(snapshot.projected), detail: nil, progress: nil, over: false)
            }
            if let previous = snapshot.previousSpent {
                let delta = snapshot.spent - previous
                summaryCard(
                    title: snapshot.comparisonTitle,
                    value: money(delta),
                    detail: "was \(money(previous))",
                    progress: nil,
                    over: delta > 0
                )
            }
        }
    }

    private func summaryCard(title: String, value: String, detail: String?, progress: Double?, over: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.secondary)
            Text(value)
                .font(.system(size: 22, weight: .bold, design: .serif))
                .foregroundStyle(over ? Theme.accent : Theme.text)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            if let detail {
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(Theme.tertiary)
            }
            if let progress {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.08))
                        Capsule()
                            .fill(over ? Theme.accent : Theme.credit)
                            .frame(width: proxy.size.width * progress)
                    }
                }
                .frame(height: 6)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 96, alignment: .leading)
        .tapbookCard()
    }

    private func yearChart(_ snapshot: AnalyticsSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("By month")
                .font(.headline)
            Chart(snapshot.bars) { bar in
                BarMark(
                    x: .value("Month", bar.name),
                    y: .value("Spent", bar.netDouble)
                )
                .foregroundStyle(Theme.accent)
                .cornerRadius(5)
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .chartXSelection(value: $selectedMonth)
            .frame(height: 180)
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
            Text("By category")
                .font(.headline)
            if snapshot.categories.isEmpty {
                Text("No expenses in this period.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.secondary)
            } else {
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
                Text(percent)
                    .foregroundStyle(Theme.tertiary)
                    .frame(width: 44, alignment: .trailing)
            }
            .font(.system(size: 15, weight: .semibold))
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.06))
                    Capsule()
                        .fill(color)
                        .frame(width: max(4, proxy.size.width * min(max(row.share, 0), 1)))
                }
            }
            .frame(height: 6)
        }
        .padding(.vertical, 4)
    }

    private func money(_ amount: Decimal) -> String {
        MoneyFormat.currency(amount, code: model.settings.currencyCode)
    }

    private func rangeLabel(_ range: DateRange) -> String {
        let start = range.start.formatted(.dateTime.day().month(.abbreviated))
        let end = range.end.addingTimeInterval(-1).formatted(.dateTime.day().month(.abbreviated))
        return "\(start) – \(end)"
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
                                Text(model.category(id: transaction.categoryID)?.name ?? "Expense")
                                if !transaction.note.isEmpty {
                                    Text(transaction.note)
                                        .font(.caption)
                                        .foregroundStyle(Theme.secondary)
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
        .preferredColorScheme(.dark)
    }
}
