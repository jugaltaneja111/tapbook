import SwiftUI

struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @State private var scope: HistoryScope = .month
    @State private var walletID: String?
    @State private var search = ""
    @State private var editing: Transaction?
    @State private var pendingDelete: Transaction?

    var body: some View {
        let _ = model.revision
        let transactions = model.history(scope: scope, walletID: walletID, search: search)
        let groups = HistoryGrouping.groups(transactions, calendar: Calendars.expense())
        List {
            Section {
                ScreenHeader(title: "Expenses", subtitle: scopeSubtitle(transactions))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                FilterPills(options: HistoryScope.allCases, selection: scope, title: \.title) { scope = $0 }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                HStack(spacing: 8) {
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
                    walletMenu
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            if groups.isEmpty {
                Text(emptyTitle)
                    .font(.body)
                    .foregroundStyle(Theme.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .listRowBackground(Color.clear)
                    .padding(.top, 24)
            } else {
                ForEach(groups) { group in
                    Section {
                        ForEach(group.transactions) { transaction in
                            row(transaction)
                                .listRowBackground(Theme.card)
                                .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
                        }
                    } header: {
                        HStack {
                            Text(dayTitle(group.day).uppercased())
                                .font(.caption.weight(.bold))
                                .tracking(0.8)
                            Spacer()
                            Text(MoneyFormat.currency(group.net, code: model.settings.currencyCode))
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(group.net < 0 ? Theme.credit : Theme.tertiary)
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .readable()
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
        guard let walletID, let wallet = model.wallet(id: walletID) else { return "All" }
        return wallet.emoji + " " + wallet.name
    }

    private func scopeSubtitle(_ transactions: [Transaction]) -> String {
        let net = Analytics.net(of: transactions)
        return MoneyFormat.currency(net, code: model.settings.currencyCode) + " net"
    }

    private var emptyTitle: String {
        search.isEmpty ? "Nothing logged in this period." : "No matches."
    }

    private func row(_ transaction: Transaction) -> some View {
        let category = model.category(id: transaction.categoryID)
        let wallet = model.wallet(id: transaction.walletID)
        return HStack(spacing: 12) {
            EmojiBadge(emoji: category?.emoji ?? "•", color: Color(hex: category?.colorHex ?? "8E8E93"), size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(category?.name ?? "Expense")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.text)
                if !transaction.note.isEmpty {
                    Text(transaction.note)
                        .font(.subheadline)
                        .foregroundStyle(Theme.secondary)
                        .lineLimit(1)
                }
                if let wallet {
                    Text("\(wallet.emoji) \(wallet.name)")
                        .font(.caption2)
                        .foregroundStyle(Theme.tertiary)
                        .lineLimit(1)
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
