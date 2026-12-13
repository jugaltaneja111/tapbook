import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let tapbookArchive = UTType(exportedAs: "app.tapbook.archive", conformingTo: .json)
}

private enum SettingsRoute: Hashable {
    case currency
    case wallets
    case categories
    case export
    case guide
}

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var budgetText = ""
    @State private var importing = false
    @State private var pendingURL: URL?
    @State private var confirmingRestore = false
    @State private var backupFile: ShareFile?

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                Section("Currency") {
                    NavigationLink(value: SettingsRoute.currency) {
                        LabeledContent("Currency", value: "\(CurrencyCatalog.symbol(for: model.settings.currencyCode)) \(model.settings.currencyCode)")
                    }
                }
                Section {
                    TextField("Monthly budget", text: $budgetText)
                        .keyboardType(.decimalPad)
                        .onSubmit(saveBudget)
                    Stepper(value: cycleDay, in: 1...28) {
                        Text("Cycle starts on day \(model.settings.cycleStartDay)")
                    }
                    Picker("Budget applies to", selection: scope) {
                        Text("All wallets").tag(BudgetScope.overall)
                        Text("Each wallet").tag(BudgetScope.perWallet)
                    }
                    Button("Save budget", action: saveBudget)
                } header: {
                    Text("Budget")
                } footer: {
                    Text("This Month, budget left, and the month-end projection follow this start day. Day 28 stays valid in February.")
                }
                Section("Library") {
                    NavigationLink("Wallets", value: SettingsRoute.wallets)
                    NavigationLink("Categories", value: SettingsRoute.categories)
                }
                Section("Export") {
                    NavigationLink("Export CSV", value: SettingsRoute.export)
                    Button("Back up to a file") { refreshBackup() }
                    if let backupFile {
                        ShareLink(item: backupFile.url, preview: SharePreview("Tapbook.tapbook", image: Image(systemName: "archivebox"))) {
                            Label("Share .tapbook backup", systemImage: "square.and.arrow.up")
                        }
                    }
                    Button("Restore from a file") { importing = true }
                }
                Section {
                    NavigationLink("Back Tap, Siri & Lock Screen", value: SettingsRoute.guide)
                } header: {
                    Text("Quick log")
                }
                Section("About") {
                    LabeledContent("Version", value: versionText)
                    LabeledContent("Storage", value: model.storage.mode.title)
                    LabeledContent("Detail", value: model.storage.mode.detail(group: model.storage.groupID))
                    Text(model.storage.mode.explanation)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("Expenses stay on this iPhone. Tapbook has no account and no subscription.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .navigationDestination(for: SettingsRoute.self) { route in
                switch route {
                case .currency: CurrencyPickerView()
                case .wallets: WalletListView()
                case .categories: CategoryListView()
                case .export: ExportView()
                case .guide: SetupGuideView()
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            budgetText = model.settings.monthlyBudget.map(DecimalCoding.encode) ?? ""
            refreshBackup()
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.tapbookArchive, .json, .data]) { result in
            if case let .success(url) = result {
                pendingURL = url
                confirmingRestore = true
            } else if case let .failure(error) = result {
                model.show(error)
            }
        }
        .confirmationDialog(
            "Replace everything in Tapbook with this backup?",
            isPresented: $confirmingRestore,
            titleVisibility: .visible
        ) {
            Button("Replace", role: .destructive) {
                guard let pendingURL else { return }
                do {
                    try model.restore(from: pendingURL)
                } catch {
                    model.show(error)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var cycleDay: Binding<Int> {
        Binding(
            get: { model.settings.cycleStartDay },
            set: { day in
                var next = model.settings
                next.cycleStartDay = day
                model.save(settings: next)
            }
        )
    }

    private var scope: Binding<BudgetScope> {
        Binding(
            get: { model.settings.budgetScope },
            set: { value in
                var next = model.settings
                next.budgetScope = value
                model.save(settings: next)
            }
        )
    }

    private var versionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(version) (\(build))"
    }

    private func saveBudget() {
        var next = model.settings
        let trimmed = budgetText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            next.monthlyBudget = nil
        } else {
            let amount = AmountEntry.decimal(from: AmountEntry.sanitize(trimmed, fractionDigits: 2))
            next.monthlyBudget = amount > 0 ? amount : nil
        }
        model.save(settings: next)
    }

    private func refreshBackup() {
        if let url = try? model.makeBackup() {
            backupFile = ShareFile(url: url)
        }
    }
}

struct CurrencyPickerView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""

    var body: some View {
        let codes = filtered
        List(codes, id: \.self) { code in
            Button {
                var next = model.settings
                next.currencyCode = code
                model.save(settings: next)
            } label: {
                HStack {
                    Text(CurrencyCatalog.symbol(for: code))
                        .frame(width: 36, alignment: .leading)
                    VStack(alignment: .leading) {
                        Text(code)
                        Text(CurrencyCatalog.name(for: code))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if model.settings.currencyCode == code {
                        Image(systemName: "checkmark")
                    }
                }
            }
            .foregroundStyle(Theme.text)
        }
        .searchable(text: $query, prompt: "Search currencies")
        .navigationTitle("Currency")
    }

    private var filtered: [String] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return CurrencyCatalog.codes }
        return CurrencyCatalog.codes.filter { code in
            code.lowercased().contains(needle) || CurrencyCatalog.name(for: code).lowercased().contains(needle)
        }
    }
}

struct ExportView: View {
    @Environment(AppModel.self) private var model
    @State private var choice = ExportChoice.thisCycle
    @State private var customStart = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
    @State private var customEnd = Date()
    @State private var file: ShareFile?
    @State private var errorText: String?

    var body: some View {
        Form {
            Picker("Range", selection: $choice) {
                ForEach(ExportChoice.allCases) { item in
                    Text(item.title).tag(item)
                }
            }
            if choice == .custom {
                DatePicker("From", selection: $customStart, displayedComponents: .date)
                DatePicker("To", selection: $customEnd, displayedComponents: .date)
            }
            if let file {
                ShareLink(item: file.url, preview: SharePreview("Tapbook.csv", image: Image(systemName: "tablecells"))) {
                    Label("Share CSV", systemImage: "square.and.arrow.up")
                }
            }
            if let errorText {
                Text(errorText).foregroundStyle(Theme.accent)
            }
        }
        .navigationTitle("Export CSV")
        .onAppear(perform: rebuild)
        .onChange(of: choice) { _, _ in rebuild() }
        .onChange(of: customStart) { _, _ in rebuild() }
        .onChange(of: customEnd) { _, _ in rebuild() }
    }

    private func rebuild() {
        do {
            let url = try model.makeCSV(span: choice.span(start: customStart, end: customEnd))
            file = ShareFile(url: url)
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
    }
}

private enum ExportChoice: String, CaseIterable, Identifiable {
    case thisCycle
    case lastCycle
    case thisYear
    case all
    case custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .thisCycle: return "This cycle"
        case .lastCycle: return "Last cycle"
        case .thisYear: return "This year"
        case .all: return "All time"
        case .custom: return "Custom range"
        }
    }

    func span(start: Date, end: Date) -> ExportSpan {
        switch self {
        case .thisCycle: return .thisCycle
        case .lastCycle: return .lastCycle
        case .thisYear: return .thisYear
        case .all: return .all
        case .custom: return .custom(start: start, end: end)
        }
    }
}
