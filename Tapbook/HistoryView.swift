import SwiftUI

struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("tapbook.stars") private var stars = ""
    @State private var filterID: String?
    @State private var onlyStars = false
    private var favourites: Set<String> { Set(stars.split(separator: ",").map(String.init)) }
    @AppStorage("mask") private var mask = false
    @State private var custom = false
    @State private var from = Date()
    @State private var through = Date()
    @State private var collapsed: Set<Date> = []
    @State private var searching = false
    @State private var details = false
    @AppStorage("historyWalletLabels") private var showWallet = true
    @AppStorage("historyPeriod") private var scope: HistoryScope = .month
    @State private var walletID: String?
    @State private var search = ""
    @State private var editing: Transaction?
    @State private var pendingDelete: Transaction?

    var body: some View {
        let _ = model.revision
        let saved = favourites
        let calendar = Calendars.expense()
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: through)) ?? through
        let transactions = model.history(scope: custom ? .all : scope, walletID: walletID, search: search).filter {
            (!custom || ($0.occurredAt >= calendar.startOfDay(for: from) && $0.occurredAt < end)) &&
            (filterID == nil || filterID == $0.categoryID) && (!onlyStars || saved.contains($0.id))
        }
        let groups = HistoryGrouping.groups(transactions, calendar: Calendars.expense())
        List {
            controls
            if groups.isEmpty {
                Text(custom || onlyStars || filterID != nil ? "No matches. Try clearing filters." : emptyTitle)
                    .font(.body)
                    .foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .listRowBackground(Color.clear)
                    .padding(.top, 24)
            } else {
                ForEach(groups) { group in
                    Section {
                        if !collapsed.contains(group.day) {
                            ForEach(group.transactions) { transaction in
                                row(transaction)
                                    .listRowBackground(Color.clear)
                                    .listRowInsets(EdgeInsets(top: 2, leading: 20, bottom: 2, trailing: 20))
                            }
                        }
                    } header: {
                        Button {
                            if !collapsed.insert(group.day).inserted { collapsed.remove(group.day) }
                        } label: {
                        HStack {
                            Image(systemName: collapsed.contains(group.day) ? "chevron.right" : "chevron.down").font(.caption2)
                            Text(dayTitle(group.day).uppercased())
                                .font(.caption.weight(.bold))
                                .tracking(0.8)
                            Spacer()
                            Text(mask ? "••••" : MoneyFormat.currency(group.net, code: model.settings.currencyCode))
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(group.net < 0 ? Theme.credit : Theme.secondary)
                        .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
        .listStyle(.plain)
        .onChange(of: scope) { _, _ in collapsed.removeAll() }
        .onChange(of: filterID) { _, _ in collapsed.removeAll() }
        .onChange(of: walletID) { _, _ in collapsed.removeAll() }
        .onChange(of: search) { _, _ in collapsed.removeAll() }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button { details = true } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Net total").font(.headline)
                        Text("\(transactions.count) " + (transactions.count == 1 ? "entry" : "entries")).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(scopeSubtitle(transactions)).font(.title2.bold().monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6)
                    Image(systemName: "chevron.up").font(.caption).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 20).padding(.vertical, 10)
                .background(.regularMaterial).overlay(alignment: .top) { Divider() }
            }.buttonStyle(.plain)
        }
        .sheet(isPresented: $details) {
            PeriodSummary(rows: transactions, code: model.settings.currencyCode, hidden: mask)
                .presentationDetents([.medium, .large])
        }
        .onChange(of: model.todayRequest, initial: true) { _, request in
            guard request != nil else { return }
            collapsed.removeAll()
            searching = false
            details = false
            editing = nil
            pendingDelete = nil
            search = ""
            onlyStars = false
            filterID = nil
            walletID = nil
            custom = false
            scope = .today
            model.todayRequest = nil
        }
        .readable(maxWidth: 820)
        .scrollContentBackground(.hidden)
        .sheet(item: $editing) { transaction in
            EditTransactionView(transaction: transaction)
                .environment(model)
        }
        .confirmationDialog(
            "Delete this expense?",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: { if !$0 { pendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let pendingDelete {
                    model.deleteTransaction(id: pendingDelete.id)
                }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        }
    }

    private var controls: some View {
        Section {
            ScreenHeader(title: "Expenses", subtitle: nil)
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            if !custom {
                FilterPills(options: HistoryScope.allCases, selection: scope, title: { $0.title.replacingOccurrences(of: "This ", with: "") }) { scope = $0 }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            } else {
                DatePicker("From", selection: $from, in: ...through, displayedComponents: .date)
                DatePicker("Through", selection: $through, in: from..., displayedComponents: .date)
                Button("Return to periods") { custom = false }
            }
            HStack(spacing: 8) {
                Button {
                    searching.toggle()
                    if !searching { search = "" }
                } label: {
                    Image(systemName: searching ? "xmark.circle.fill" : "magnifyingglass")
                        .frame(width: 40, height: 40)
                }.accessibilityLabel(searching ? "Close search" : "Search expenses")
                if searching {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(Theme.tertiary)
                    TextField("Notes or categories", text: $search)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(Theme.card, in: Capsule())
                } else {
                    walletMenu
                    if onlyStars { Image(systemName: "star.fill").foregroundStyle(Theme.accent) }
                    if let id = filterID { Text(model.category(id: id)?.name ?? "").font(.caption).lineLimit(1) }
                    Spacer()
                }
                Menu {
                    Toggle("Custom dates", isOn: $custom)
                    Toggle("Favourites only", isOn: $onlyStars)
                    Toggle("Show wallet labels", isOn: $showWallet)
                    Picker("Category", selection: $filterID) {
                        Text("All categories").tag(nil as String?)
                        ForEach(model.categories) { Text($0.name).tag(Optional($0.id)) }
                    }
                    Button("Reset filters") { custom = false; filterID = nil; onlyStars = false; walletID = nil; search = "" }
                } label: { Image(systemName: custom || filterID != nil || onlyStars ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle").font(.title2) }
                .frame(width: 44, height: 44)
                .accessibilityLabel("Filter transactions")
            }
            .buttonStyle(.borderless)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        }
    }

    private var walletMenu: some View {
        Menu {
            Button("All wallets") { walletID = nil }
            ForEach(model.allWallets) { wallet in
                Button("\(wallet.emoji) \(wallet.name)") { walletID = wallet.id }
            }
        } label: {
            Text(walletTitle)
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .foregroundStyle(Theme.text)
                .background(Theme.card, in: Capsule())
        }
    }

    private var walletTitle: String {
        guard let walletID, let wallet = model.wallet(id: walletID) else { return "All wallets" }
        return wallet.emoji + " " + wallet.name
    }

    private func scopeSubtitle(_ transactions: [Transaction]) -> String {
        let net = Analytics.net(of: transactions)
        return mask ? "Amounts hidden" : MoneyFormat.currency(net, code: model.settings.currencyCode)
    }

    private var emptyTitle: String {
        search.isEmpty ? "Nothing logged in this period." : "No matches."
    }

    private func row(_ transaction: Transaction) -> some View {
        let category = model.category(id: transaction.categoryID)
        let wallet = model.wallet(id: transaction.walletID)
        return HStack(spacing: 12) {
            EmojiBadge(emoji: category?.emoji ?? "•", color: Color(hex: category?.colorHex ?? "8E8E93"), size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text((favourites.contains(transaction.id) ? "★ " : "") + (category?.name ?? "Expense"))
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.text)
                let metadata = [transaction.note, showWallet ? wallet?.name ?? "" : ""].filter { !$0.isEmpty }
                if !metadata.isEmpty {
                    Text(metadata.joined(separator: " · ")).font(.subheadline).foregroundStyle(Theme.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                MoneyText(amount: transaction.amount, code: model.settings.currencyCode, credit: transaction.isCredit)
                Text(transaction.occurredAt.formatted(date: .omitted, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(Theme.tertiary)
            }
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture { editing = transaction }
        .contextMenu {
            Button("Repeat today", systemImage: "doc.on.doc") {
                model.repeatDraft = transaction
                model.tab = .log
            }.disabled(!model.activeWallets.contains { $0.id == transaction.walletID })
            Button(favourites.contains(transaction.id) ? "Remove favourite" : "Add favourite", systemImage: "star") {
                var ids = favourites
                if !ids.insert(transaction.id).inserted { ids.remove(transaction.id) }
                stars = ids.sorted().joined(separator: ",")
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                pendingDelete = transaction
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button {
                editing = transaction
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            .tint(Theme.accent)
        }
        .accessibilityHint("Swipe right to edit, left to delete")
    }

    private func dayTitle(_ day: Date) -> String {
        let calendar = Calendars.expense()
        let now = Date()
        if calendar.isDate(day, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        return day.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
}


private struct PeriodSummary: View {
    let rows: [Transaction]
    let code: String
    let hidden: Bool
    @Environment(\.dismiss) private var dismiss

    private func money(_ amount: Decimal) -> String {
        hidden ? "••••" : MoneyFormat.currency(amount, code: code)
    }

    var body: some View {
        let metrics = DisplayMetrics(rows)
        return NavigationStack {
            List {
                Section {
                    LabeledContent("Expenses (\(metrics.expenseCount))", value: money(metrics.gross))
                    LabeledContent("Credits (\(metrics.count - metrics.expenseCount))", value: money(metrics.credits))
                    LabeledContent("Net total", value: money(metrics.net)).font(.headline)
                } footer: { Text("Includes all matching entries, even on collapsed days.") }
                LabeledContent("Average expense", value: metrics.average.map(money) ?? "—")
                LabeledContent("Transactions", value: String(rows.count))
            }
            .navigationTitle("Period summary")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
