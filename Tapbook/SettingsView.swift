import SwiftUI
import UIKit
import LocalAuthentication
import UniformTypeIdentifiers

extension UTType {
    static let tapbookArchive = UTType(exportedAs: "app.tapbook.archive", conformingTo: .json)
}

private enum SettingsRoute: Hashable {
    case currency
    case categoryBudgets
    case wallets
    case categories
    case export
    case guide
}

struct SettingsView: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage("tapbook.appearance") private var appearanceMode = "system"
    @AppStorage("tap.order") private var order = "manual"
    @AppStorage("tap.recall") private var recall = false
    @AppStorage("historyWalletLabels") private var walletLabels = true
    @AppStorage("tapbook.calc") private var calculator = false
    @AppStorage("tapbook.ring") private var showRing = false
    @State private var budgetText = ""
    @State private var backupError: String?
    @State private var editingCategory: Category?
    @State private var creatingCategory = false
    @State private var deletingCategory: Category?
    @State private var editingBudget = false
    @State private var editingCycle = false
    @State private var reorderingCategories = false
    @State private var settingUpCloud = false

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            List {
                Section("Currency") {
                    NavigationLink(value: SettingsRoute.currency) {
                        LabeledContent("Currency") {
                            Text("\(CurrencyCatalog.symbol(for: model.settings.currencyCode)) \(CurrencyCatalog.name(for: model.settings.currencyCode))")
                                .font(.subheadline).foregroundStyle(Theme.secondary)
                        }
                    }
                }
                .listRowBackground(Theme.card)
                Section {
                    Button { editingBudget = true } label: {
                        labeledRow("Monthly Budget", value: budgetLabel)
                    }
                    Button { editingCycle = true } label: {
                        labeledRow("Cycle starts on", value: ordinal(model.settings.cycleStartDay))
                    }
                    Picker("Budget applies to", selection: scope) {
                        Text("All wallets").tag(BudgetScope.overall)
                        Text("Each wallet").tag(BudgetScope.perWallet)
                    }
                    NavigationLink("Category budgets", value: SettingsRoute.categoryBudgets)
                } header: {
                    Text("Budget")
                } footer: {
                    Text("Monthly totals reset on the first day of each cycle.")
                }
                .listRowBackground(Theme.card)
                Section {
                    ForEach(model.categories) { category in
                        HStack(spacing: 12) {
                            Button { editingCategory = category } label: {
                                HStack(spacing: 12) {
                                    Text(category.emoji).font(.title2)
                                    Text(category.name)
                                        .foregroundStyle(Theme.text)
                                    Spacer()
                                    if !reorderingCategories {
                                        Image(systemName: "pencil").font(.subheadline).foregroundStyle(.secondary)
                                    }
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Edit \(category.name), \(category.emoji)")
                            Button { deletingCategory = category } label: {
                                Image(systemName: "xmark")
                                    .font(.system(.footnote, weight: .bold))
                                    .foregroundStyle(Theme.destructive)
                                    .frame(width: 44, height: 44).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Delete \(category.name)")
                        }
                    }
                    .onMove { indices, destination in
                        var ids = model.categories.map(\.id)
                        ids.move(fromOffsets: indices, toOffset: destination)
                        model.reorderCategories(ids)
                    }
                    .deleteDisabled(true)
                    Button { creatingCategory = true } label: {
                        Text("+ Add Category")
                            .font(.system(.subheadline, weight: .semibold))
                            .frame(maxWidth: .infinity)
                    }
                } header: {
                    HStack {
                        Text("Categories")
                        Spacer()
                        Button(reorderingCategories ? "Done" : "Reorder") {
                            reorderingCategories.toggle()
                        }
                        .font(.subheadline.weight(.semibold))
                        .textCase(nil)
                    }
                } footer: {
                    Text("Tap a category to change its emoji, name or colour.")
                }
                .listRowBackground(Theme.card)
                Section("Quick launch") {
                    QuickLaunchSection()
                }
                .listRowBackground(Theme.card)
                Section("Wallets") {
                    NavigationLink(value: SettingsRoute.wallets) {
                        LabeledContent("Wallets", value: "\(model.activeWallets.count)")
                    }
                }
                .listRowBackground(Theme.card)
                Section("Appearance") {
                    Picker("Theme", selection: $appearanceMode) {
                        Text("System").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }
                    .pickerStyle(.segmented)
                }
                .listRowBackground(Theme.card)
                Section {
                    Toggle(isOn: $walletLabels) { Label("Wallet labels in History", systemImage: "wallet.pass") }
                    Picker("Category order on Tap", selection: $order) {
                        Text("Manual").tag("manual")
                        Text("Recent").tag("recent")
                        Text("Frequent").tag("frequent")
                    }
                    Toggle("Remember wallet by category", isOn: $recall)
                    Toggle(isOn: $calculator) { Label("Calculator row", systemImage: "plus.forwardslash.minus") }
                    Toggle(isOn: $showRing) { Label("Category chart", systemImage: "chart.pie") }
                } header: {
                    Text("Display & entry")
                } footer: {
                    Text("On Tap, Recent and Frequent use expense history. A wallet you choose manually takes priority for that entry. Shortcut prompts stay the same.")
                }
                .listRowBackground(Theme.card)
                Section {
                    NavigationLink {
                        List { BookPreferences() }
                            .navigationTitle("Preferences")
                            .navigationBarTitleDisplayMode(.inline)
                    } label: {
                        Text("Shortcuts, accent & privacy")
                    }
                }
                .listRowBackground(Theme.card)
                if CloudSync.shared.isConfigured {
                    CloudSyncSection(settingUp: $settingUpCloud)
                }
                Section("Backup & export") {
                    Button("Export CSV") { shareExport() }
                    NavigationLink("Export a date range", value: SettingsRoute.export)
                    Button("Back up to a file") { shareBackup() }
                    Text("Before changing certificates or reinstalling, save a copy to iCloud Drive or another folder outside TapBook. Backups contain private financial data.")
                        .font(.footnote).foregroundStyle(.secondary)
                    BackupRestoreControls(recovering: false)
                    if let backupError { Text(backupError).foregroundStyle(Theme.destructive) }
                }
                .listRowBackground(Theme.card)
                Section("About") {
                    LabeledContent("Version", value: versionText)
                    LabeledContent("Storage", value: model.storage.mode.title)
                    LabeledContent("Detail", value: model.storage.mode.detail(group: model.storage.groupID))
                    Text(model.storage.mode.explanation)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text(CloudSync.shared.isConfigured
                         ? "Expenses stay on this device unless you sign in to cloud sync, which copies them to your own Supabase account. No subscription."
                         : "Expenses stay on this iPhone. Tapbook has no account and no subscription.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .listRowBackground(Theme.card)
            }
            .listSectionSpacing(18)
            .environment(\.defaultMinListRowHeight, 56)
            .font(.body.weight(.semibold))
            .scrollContentBackground(.hidden)
            .background((scheme == .dark ? Color.black : Theme.background).ignoresSafeArea())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left").font(.headline).foregroundStyle(Theme.text)
                    }.accessibilityLabel("Back")
                }
                ToolbarItem(placement: .principal) {
                    Text("Settings").font(.title.bold()).accessibilityAddTraits(.isHeader)
                }
            }
            .navigationDestination(for: SettingsRoute.self) { route in
                switch route {
                case .currency: CurrencyPickerView()
                case .categoryBudgets: CategoryBudgetsView()
                case .wallets: WalletListView()
                case .categories: CategoryListView()
                case .export: ExportView()
                case .guide: SetupGuideView()
                }
            }
            .environment(\.editMode, .constant(reorderingCategories ? .active : .inactive))
            .sheet(item: $editingCategory) { category in
                CategoryEditor(category: category).environment(model)
            }
            .sheet(isPresented: $creatingCategory) {
                CategoryEditor(category: nil).environment(model)
            }
            .sheet(isPresented: $editingBudget) {
                budgetSheet
            }
            .sheet(isPresented: $editingCycle) {
                cycleSheet
            }
            // Here rather than on the row, which changes when sign-in finishes and would close it.
            .sheet(isPresented: $settingUpCloud) {
                CloudSignInView()
            }
            .alert(
                "Delete \(deletingCategory?.name ?? "this category")?",
                isPresented: Binding(get: { deletingCategory != nil }, set: { if !$0 { deletingCategory = nil } })
            ) {
                Button("Delete", role: .destructive) {
                    if let deletingCategory {
                        do { try model.deleteCategory(id: deletingCategory.id) } catch { model.show(error) }
                    }
                    deletingCategory = nil
                }
                Button("Cancel", role: .cancel) { deletingCategory = nil }
            }
        }
        .onAppear {
            budgetText = model.settings.monthlyBudget.map(DecimalCoding.encode) ?? ""
        }
    }

    private var budgetLabel: String {
        guard let budget = model.settings.monthlyBudget, budget > 0 else { return "Not set" }
        return MoneyFormat.currency(budget, code: model.settings.currencyCode)
    }

    private func labeledRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(Theme.text)
            Spacer()
            Text(value).font(.subheadline).foregroundStyle(Theme.secondary)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(Theme.tertiary)
        }
    }

    private func ordinal(_ day: Int) -> String {
        let suffix: String
        switch day {
        case 1, 21: suffix = "st"
        case 2, 22: suffix = "nd"
        case 3, 23: suffix = "rd"
        default: suffix = "th"
        }
        return "\(day)\(suffix)"
    }

    private var budgetSheet: some View {
        NavigationStack {
            Form {
                TextField("Monthly budget", text: $budgetText)
                    .keyboardType(.decimalPad)
            }
            .navigationTitle("Monthly Budget")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editingBudget = false } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        saveBudget()
                        editingBudget = false
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var cycleSheet: some View {
        NavigationStack {
            Form {
                Picker("Day", selection: cycleDay) {
                    ForEach(1...28, id: \.self) { day in
                        Text(ordinal(day)).tag(day)
                    }
                }
                .pickerStyle(.wheel)
            }
            .navigationTitle("Cycle starts on")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { editingCycle = false } }
            }
        }
        .presentationDetents([.medium])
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

    private func shareExport() {
        do {
            SharePresenter.present(try model.makeCSV(span: .all))
        } catch {
            model.show(error)
        }
    }

    private func shareBackup() {
        do {
            SharePresenter.present(try model.makeBackup())
        } catch {
            backupError = error.localizedDescription
        }
    }
}

enum SharePresenter {
    static func present(_ url: URL) {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        guard let root = topViewController() else { return }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = root.view
            popover.sourceRect = CGRect(x: root.view.bounds.midX, y: root.view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
        root.present(controller, animated: true)
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        guard let root = scene?.windows.first(where: \.isKeyWindow)?.rootViewController ?? scene?.windows.first?.rootViewController else {
            return nil
        }
        var top = root
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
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
            Button("Share CSV") {
                if let file {
                    SharePresenter.present(file.url)
                }
            }
            .disabled(file == nil)
            if let errorText {
                Text(errorText).foregroundStyle(Theme.destructive)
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


private struct BookPreferences: View {
    @AppStorage("askWallet") private var ask = true
    @AppStorage("accent") private var accent = "Mint"
    @AppStorage("todayOnly") private var todayOnly = false
    @AppStorage("hideWidget") private var hide = true
    @AppStorage("mask") private var mask = false
    @AppStorage("bookLock") private var lock = false
    @AppStorage("lockDelay") private var delay = 0
    @AppStorage("haptics") private var haptics = true
    @State private var error = false
    @State private var verifying = false

    var body: some View {
        Section {
            Toggle("Ask how I paid", isOn: $ask)
        } header: { Text("Shortcuts") } footer: {
            Text("Leave Wallet empty in Log Expense. With multiple wallets, Tapbook asks after category and before your note. Turn this off to use the default. A preset wallet always wins.")
        }
        Section("Personalise") {
            Picker("Accent", selection: $accent) {
                ForEach(["Mint", "Ocean", "Iris", "Coral", "Rose", "Mono"], id: \.self) { name in
                    Label { Text(name) } icon: { Circle().fill(Theme.swatch(name)).frame(width: 16, height: 16) }.tag(name)
                }
            }
            Label("Save Expense", systemImage: "checkmark.circle.fill")
                .font(.headline).frame(maxWidth: .infinity).padding(10)
                .foregroundStyle(Theme.onAccent).background(Theme.swatch(accent), in: Capsule())
                .accessibilityLabel("Accent preview, \(accent)")
            Toggle("Keypad and save haptics", isOn: $haptics)
        }
        Section {
            Toggle("Require device unlock", isOn: Binding(get: { lock }, set: { value in
                verifying = true
                Task { @MainActor in
                    defer { verifying = false }
                    let ok = try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Change Tapbook lock settings")
                    if ok == true { lock = value } else { error = true }
                }
            })).disabled(verifying)
            if lock {
                Picker("Lock after leaving", selection: $delay) {
                    Text("Immediately").tag(0)
                    Text("1 minute").tag(60)
                    Text("5 minutes").tag(300)
                }
            }
            Toggle("Hide History and Analytics amounts", isOn: $mask)
            Picker("Widget amounts", selection: Binding(
                get: { hide ? (todayOnly ? 1 : 0) : 2 },
                set: { value in
                    todayOnly = value == 1
                    hide = value != 2
                }
            )) {
                Text("Hidden").tag(0)
                Text("Today only").tag(1)
                Text("All widgets").tag(2)
            }
        } header: { Text("Privacy") } footer: {
            Text("Face ID, Touch ID or passcode protects the app. Shortcuts can still log expenses. The app switcher is covered automatically. Today shows spending less credits across all wallets. Widget amounts can be visible on your Home or Lock Screen after refresh.")
        }
        .alert("Device authentication was unsuccessful", isPresented: $error) { Button("OK") {} }
    }
}


// Import a copy while Files still owns the provider URL. Present review inline
// so dismissal of the document picker never competes with a second modal.
private struct BackupPicker: UIViewControllerRepresentable {
    let selected: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(selected) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.data], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let selected: (URL?) -> Void
        init(_ selected: @escaping (URL?) -> Void) { self.selected = selected }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            selected(urls.first)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { selected(nil) }
    }
}

struct BackupRestoreControls: View {
    @Environment(AppModel.self) private var model
    let recovering: Bool
    @State private var picking = false
    @State private var confirming = false
    @State private var selection: BackupSelection?
    @State private var problem: String?
    @State private var reading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if reading {
                ProgressView("Checking backup…")
            } else if let selection {
                Text(selection.name).font(.headline)
                Text("\(selection.entries) entries · \(selection.exportedAt.formatted())")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("Restore this backup", role: .destructive) { confirming = true }
                Button("Cancel") { self.selection = nil; problem = nil }
            } else {
                Button(recovering ? "Choose recovery backup" : "Restore from a file") {
                    problem = nil
                    picking = true
                }
                if !recovering && FileManager.default.fileExists(atPath: PortablePreferences.recovery.path) {
                    Button("Undo last restore") { read(PortablePreferences.recovery) }
                }
            }
            if let problem { Text(problem).font(.callout).foregroundStyle(Theme.destructive) }
        }
        .buttonStyle(.borderless)
        .sheet(isPresented: $picking) {
            BackupPicker { url in
                picking = false
                if let url { read(url) }
            }
        }
        .alert(recovering ? "Restore this backup?" : "Replace current TapBook data?", isPresented: $confirming) {
            Button("Restore", role: .destructive) {
                guard let selection else { return }
                do { try model.restore(selection) }
                catch { problem = error.localizedDescription }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(recovering ? "TapBook will import the selected backup. Anything already stored here is kept as a separate copy." : "TapBook will save a local safety copy first.")
        }
    }

    private func read(_ url: URL) {
        problem = nil
        reading = true
        Task { @MainActor in
            defer { reading = false }
            do {
                selection = try await Task.detached(priority: .userInitiated) {
                    try BackupSelection(file: url)
                }.value
            } catch {
                problem = "Couldn’t read \(url.lastPathComponent). \(error.localizedDescription) Choose a downloaded .tapbook backup."
            }
        }
    }
}
