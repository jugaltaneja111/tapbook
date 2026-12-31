import SwiftUI

struct MonthlyReview: View {
    @Environment(AppModel.self) private var model
    @AppStorage("mask") private var masked = false
    @State private var showLimits = false
    @State private var showChanges = false
    let snapshot: AnalyticsSnapshot
    let walletID: String?
    let open: (DateRange) -> Void

    private func money(_ value: Decimal) -> String {
        masked ? "••••" : MoneyFormat.currency(value, code: model.settings.currencyCode)
    }

    var body: some View {
        let _ = model.revision
        let cycles = SpendingInsights.cycles(endingIn: snapshot.range, startDay: model.settings.cycleStartDay, calendar: Calendars.expense())
        let window = DateRange(start: cycles[0].start, end: snapshot.range.end)
        let rows = model.transactions(in: window, walletID: walletID, categoryID: nil)
        let totals = cycles.map { cycle in Analytics.net(of: rows.filter { cycle.contains($0.occurredAt) }) }
        let peak = totals.map { abs($0) }.max() ?? 0
        let prior = Analytics.categories(transactions: rows.filter { cycles[4].contains($0.occurredAt) }, categoryOrder: model.categories)
        return VStack(alignment: .leading, spacing: 14) {
            Text("Monthly trend").font(.headline)
            Text("Six budget cycles ending with the selected month").font(.caption).foregroundStyle(.secondary)
            ForEach(cycles.indices, id: \.self) { i in
                Button { open(cycles[i]) } label: {
                    HStack {
                        Text(cycles[i].start.formatted(.dateTime.month(.abbreviated).year(.twoDigits)))
                            .font(.subheadline).frame(minWidth: 54, alignment: .leading)
                        if !masked {
                            ProgressView(value: Analytics.progress(net: abs(totals[i]), budget: peak).fraction)
                                .tint(totals[i] < 0 ? Theme.credit : Theme.accent)
                        }
                        Spacer(minLength: 0)
                        Text(money(totals[i])).font(.subheadline.weight(.semibold)).monospacedDigit()
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                    }.frame(minHeight: 32).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Divider()
            DisclosureGroup("Changes vs previous cycle", isExpanded: $showChanges) {
                changes(prior)
            }
            Divider()
            DisclosureGroup("Category budgets", isExpanded: $showLimits) {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Monthly limits · " + (walletID.flatMap { model.wallet(id: $0)?.name } ?? "All wallets"))
                        .font(.subheadline.bold())
                    Text("Limits repeat each cycle for this wallet selection. They are separate from your overall budget. With cloud sync on, they also go to your other devices.")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(model.categories) { category in
                        CategoryLimitRow(category: category, spent: snapshot.categories.first { $0.categoryID == category.id }?.net ?? 0,
                                         code: model.settings.currencyCode, wallet: walletID)
                    }
                }.padding(.top, 12)
            }
        }.tapbookCard()
    }

    private func changes(_ prior: [CategoryBreakdown]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Previous → Selected · Net change").font(.caption).foregroundStyle(.secondary)
            if prior.isEmpty && snapshot.categories.isEmpty { Text("No entries in either cycle.") }
            ForEach(model.categories) { category in
                let old = prior.first { $0.categoryID == category.id }
                let current = snapshot.categories.first { $0.categoryID == category.id }
                if old != nil || current != nil {
                    let a = old?.net ?? 0
                    let b = current?.net ?? 0
                    HStack {
                        VStack(alignment: .leading) {
                            Text(category.emoji + " " + category.name).font(.subheadline.bold())
                            Text(money(a) + " → " + money(b)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text((!masked && b > a ? "+" : "") + money(b - a)).monospacedDigit()
                    }
                }
            }
        }.padding(.top, 12)
    }
}

/// Settings › Category budgets: the same limits as Analytics › Category budgets, for all wallets
/// or one wallet, with this cycle's spending against each.
struct CategoryBudgetsView: View {
    @Environment(AppModel.self) private var model
    @State private var walletID: String?

    var body: some View {
        let _ = model.revision
        let code = model.settings.currencyCode
        let cycle = BudgetCycle.range(containing: Date(), startDay: model.settings.cycleStartDay, calendar: Calendars.expense())
        let spent = Analytics.categories(transactions: model.transactions(in: cycle, walletID: walletID, categoryID: nil),
                                         categoryOrder: model.categories)
        List {
            Section {
                Picker("Wallet", selection: $walletID) {
                    Text("All wallets").tag(String?.none)
                    ForEach(model.activeWallets) { wallet in
                        Text(wallet.emoji + " " + wallet.name).tag(Optional(wallet.id))
                    }
                }
            } footer: {
                Text("Each limit belongs to all wallets or to the one wallet chosen here. Analytics shows the same limits.")
            }
            .listRowBackground(Theme.card)
            Section {
                ForEach(model.categories) { category in
                    CategoryLimitRow(category: category,
                                     spent: spent.first { $0.categoryID == category.id }?.net ?? 0,
                                     code: code, wallet: walletID)
                        .id((walletID ?? "all") + "/" + category.id)
                }
            } header: {
                Text("Monthly limits")
            } footer: {
                Text("Limits repeat each cycle and are separate from your overall budget. With cloud sync on, they also go to your other devices.")
            }
            .listRowBackground(Theme.card)
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Category budgets")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct CategoryLimitRow: View {
    let category: Category
    let spent: Decimal
    let code: String
    @AppStorage private var saved: String
    @AppStorage("mask") private var masked = false
    @State private var editing = false
    @State private var input = ""

    init(category: Category, spent: Decimal, code: String, wallet: String?) {
        self.category = category
        self.spent = spent
        self.code = code
        _saved = AppStorage(wrappedValue: "", SpendingInsights.budgetKey(code: code, wallet: wallet, category: category.id))
    }

    private var limit: Decimal? { Decimal(string: saved, locale: Locale(identifier: "en_US_POSIX")) }
    private var parsed: Decimal? {
        let normalized = input.replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: ".")
        let parts = normalized.split(separator: ".", omittingEmptySubsequences: false)
        guard !normalized.isEmpty, normalized.count <= 16, parts.count <= 2,
              normalized.allSatisfy({ "0123456789.".contains($0) }),
              parts.count == 1 || (MoneyFormat.fractionDigits(for: code) > 0 && parts[1].count <= MoneyFormat.fractionDigits(for: code)),
              let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")), value > 0 else { return nil }
        return value
    }

    private func money(_ amount: Decimal) -> String { MoneyFormat.currency(amount, code: code) }

    var body: some View {
        Button {
            input = saved
            editing = true
        } label: {
            VStack(spacing: 6) {
                HStack {
                    Text(category.emoji + " " + category.name).font(.subheadline.weight(.medium))
                    Spacer()
                    Text(masked ? "••••" : (limit.map(money) ?? "Set limit")).font(.subheadline).foregroundStyle(Theme.accent)
                }
                if let limit, !masked {
                    ProgressView(value: Analytics.progress(net: spent, budget: limit).fraction)
                        .tint(spent > limit ? Theme.destructive : Color(hex: category.colorHex))
                    Text(money(spent) + " spent · " + money(abs(limit - spent)) + (spent > limit ? " over" : " left"))
                        .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
            }.frame(minHeight: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(masked)
        .sheet(isPresented: $editing) {
            NavigationStack {
                Form {
                    TextField("Monthly limit in " + code, text: $input).keyboardType(.decimalPad)
                    if !input.isEmpty && parsed == nil { Text("Enter a positive amount in " + code).foregroundStyle(Theme.destructive) }
                    if limit != nil {
                        Button("Remove limit", role: .destructive) {
                            saved = ""
                            editing = false
                            CloudSync.shared.preferencesMayHaveChanged()
                        }
                    }
                }
                .navigationTitle(category.emoji + " " + category.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editing = false } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Save") {
                            if let parsed {
                                saved = NSDecimalNumber(decimal: parsed).stringValue
                                editing = false
                                CloudSync.shared.preferencesMayHaveChanged()
                            }
                        }.disabled(parsed == nil)
                    }
                }
            }.presentationDetents([.medium, .large])
        }
    }
}

struct SpendingCalendar: View {
    @Environment(AppModel.self) private var model
    @AppStorage("mask") private var masked = false
    let range: DateRange
    let rows: [Transaction]
    let open: (Date) -> Void
    @State private var page: Date?
    private let calendar = Calendars.expense()

    private func money(_ amount: Decimal) -> String { MoneyFormat.currency(amount, code: model.settings.currencyCode) }

    var body: some View {
        let insights = SpendingInsights(rows, calendar: calendar)
        let focus = page ?? min(max(range.start, Date()), range.end.addingTimeInterval(-1))
        let month = calendar.dateInterval(of: .month, for: focus)!
        return VStack(alignment: .leading, spacing: 14) {
            Text("Daily spending").font(.headline)
            if !masked {
                if let high = insights.highest {
                    highlight("Highest net day", date: high, value: insights.days[high] ?? 0, detail: nil)
                }
                if let item = insights.largest {
                    let note = item.note.trimmingCharacters(in: .whitespacesAndNewlines)
                    highlight("Largest expense", date: item.occurredAt, value: item.amount,
                              detail: note.isEmpty ? model.category(id: item.categoryID)?.name : note)
                }
                if insights.largest == nil { Text("No expenses in this period.").font(.subheadline).foregroundStyle(.secondary) }
                Divider()
            }
            HStack {
                Button { page = month.start.addingTimeInterval(-1) } label: {
                    Image(systemName: "chevron.left").frame(width: 40, height: 40)
                }.disabled(month.start <= range.start).accessibilityLabel("Previous month")
                Spacer()
                Text(month.start.formatted(.dateTime.month(.wide).year())).font(.subheadline.bold())
                Spacer()
                Button { page = month.end } label: {
                    Image(systemName: "chevron.right").frame(width: 40, height: 40)
                }.disabled(month.end >= range.end).accessibilityLabel("Next month")
            }
            grid(month, insights: insights)
            if !masked {
                HStack {
                    Text("Less")
                    ForEach(1...5, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 3).fill(Theme.accent.opacity(Double(i) * 0.18)).frame(width: 16, height: 12)
                    }
                    Text("More")
                    Spacer()
                    Text("− Net credit")
                }.font(.caption).foregroundStyle(.secondary)
            }
        }.tapbookCard()
    }

    private func grid(_ month: DateInterval, insights: SpendingInsights) -> some View {
        let count = calendar.range(of: .day, in: .month, for: month.start)?.count ?? 0
        let blanks = (calendar.component(.weekday, from: month.start) - calendar.firstWeekday + 7) % 7
        let peak = insights.days.values.max() ?? 0
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 5) {
            ForEach(0..<7, id: \.self) { i in
                Text(calendar.veryShortWeekdaySymbols[(calendar.firstWeekday - 1 + i) % 7])
                    .font(.caption.bold()).foregroundStyle(.secondary)
            }
            ForEach(0..<(count + blanks), id: \.self) { index in
                if index >= blanks, let day = calendar.date(byAdding: .day, value: index - blanks, to: month.start) {
                    cell(day, amount: insights.days[day] ?? 0, peak: peak)
                } else { Color.clear.frame(height: 32) }
            }
        }
    }

    private func cell(_ day: Date, amount: Decimal, peak: Decimal) -> some View {
        let active = range.contains(day)
        let fraction = Analytics.progress(net: amount, budget: peak).fraction
        let strength = masked || amount <= 0 ? 0 : 0.18 + 0.72 * sqrt(fraction)
        return Button { open(day) } label: {
            Text(String(calendar.component(.day, from: day)))
                .font(.caption.weight(.semibold)).monospacedDigit()
                .foregroundStyle(strength > 0.55 ? Theme.onAccent : Theme.text)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(strength > 0 ? Theme.accent.opacity(strength) : Theme.raised, in: RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .bottom) {
                    if !masked && amount < 0 { Capsule().fill(Theme.credit).frame(width: 9, height: 2).padding(.bottom, 4) }
                }
        }
        .buttonStyle(.plain).disabled(!active).opacity(active ? 1 : 0.22)
        .accessibilityLabel(day.formatted(date: .long, time: .omitted))
        .accessibilityValue(masked || !active ? "" : money(amount))
    }

    private func highlight(_ title: String, date: Date, value: Decimal, detail: String?) -> some View {
        Button { open(date) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text((detail.map { $0 + " · " } ?? "") + date.formatted(date: .abbreviated, time: .omitted))
                        .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer()
                Text(money(value)).font(.headline).monospacedDigit()
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
