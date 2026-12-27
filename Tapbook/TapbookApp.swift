import SwiftUI
import UIKit
import UniformTypeIdentifiers
import LocalAuthentication

@main
struct TapbookApp: App {
    @AppStorage("tapbook.appearance") private var appearanceMode = "system"
    @AppStorage("accent") private var accent = "Mint"
    @AppStorage("todayOnly") private var todayOnly = false
    @AppStorage("hideWidget") private var hideWidget = true
    @State private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let appearance = UITabBarAppearance()
        appearance.configureWithOpaqueBackground()
        appearance.backgroundColor = .systemGroupedBackground
        UITabBar.appearance().standardAppearance = appearance
        UITabBar.appearance().scrollEdgeAppearance = appearance
        let model = AppModel()
        _model = State(initialValue: model)
        TapbookShortcuts.updateAppShortcutParameters()
    }

    var body: some Scene {
        WindowGroup {
            ProtectedBook()
                .onChange(of: [accent, appearanceMode, String(hideWidget), String(todayOnly)]) { _, _ in model.publishOptions() }
                .environment(model)
                .preferredColorScheme(appearanceMode == "dark" ? .dark : (appearanceMode == "light" ? .light : nil))
                .tint(Theme.swatch(accent))
                .onOpenURL { model.open($0) }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        model.reload()
                        CloudSync.shared.syncSoon(after: 0)
                        TapbookShortcuts.updateAppShortcutParameters()
                    }
                }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        ZStack {
            Theme.background.ignoresSafeArea()
            // Full screen only when storage could not open. A failed read while the app is
            // open shows a banner instead, so the open tab and any edit in progress stay.
            if let loadError = model.loadError, !model.isOpen {
                VStack(spacing: 12) {
                    Text("Storage unavailable")
                        .font(.system(size: 34, weight: .bold))
                    Text(loadError)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.secondary)
                    Button("Retry") { model.retry() }
                    if model.canRecover {
                        BackupRestoreControls(recovering: true)
                    }
                }
                .padding(24)
            } else {
                TabView(selection: $model.tab) {
                    HistoryView()
                        .tag(AppTab.history)
                        .tabItem { Label("History", systemImage: "list.bullet") }
                    LogView()
                        .tag(AppTab.log)
                        .tabItem { Label("Tap", systemImage: "circle.circle") }
                    AnalyticsView()
                        .tag(AppTab.analytics)
                        .tabItem { Label("Analytics", systemImage: "chart.xyaxis.line") }
                }
                .id(model.restoreID)
                .toolbarBackground(.visible, for: .tabBar)
                .toolbarBackground(Theme.background, for: .tabBar)
            }
        }
        .overlay(alignment: .top) {
            if let loadError = model.loadError, model.isOpen {
                HStack(spacing: 12) {
                    Text(loadError)
                        .font(.footnote)
                        .foregroundStyle(Theme.destructive)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button("Retry") { model.retry() }
                        .font(.footnote.weight(.semibold))
                }
                .padding(12)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .accessibilityElement(children: .combine)
            }
        }
        .overlay(alignment: .bottom) {
            if let banner = model.banner {
                ToastBanner(banner: banner) {
                    model.undoDelete()
                }
                .padding(.bottom, 56)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.28), value: model.banner?.id)
        .sheet(isPresented: $model.showingSettings) {
            SettingsView()
                .environment(model)
        }
        .task(id: model.banner?.id) {
            guard model.banner != nil else { return }
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled, model.banner != nil {
                model.dismissBanner()
            }
        }
    }
}


private struct ProtectedBook: View {
    @Environment(\.scenePhase) private var phase
    @AppStorage("bookLock") private var enabled = false
    @AppStorage("lockDelay") private var delay = 0
    @State private var unlocked = !UserDefaults.standard.bool(forKey: "bookLock")
    @State private var away: Date?
    @State private var checking = false
    @State private var failed = false
    @State private var covers: [UIView] = []

    var body: some View {
        Group {
            if enabled && !unlocked {
                VStack(spacing: 20) {
                    Image(systemName: "lock.fill").font(.largeTitle)
                    Text("Tapbook is locked").font(.title2.bold())
                    Button("Unlock", action: authenticate).buttonStyle(.borderedProminent).disabled(checking)
                    if failed { Text("Unlock with your device passcode or biometrics.").font(.caption) }
                }
                .task { if phase == .active { authenticate() } }
            } else {
                RootView()
            }
        }
        .onChange(of: enabled) { _, value in unlocked = true }
        .onChange(of: phase) { _, next in
            if next == .background {
                away = Date()
                if enabled && delay == 0 { unlocked = false }
            }
            if next == .active {
                if enabled, let away, Date().timeIntervalSince(away) >= Double(delay) { unlocked = false }
                away = nil
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            guard covers.isEmpty else { return }
            for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
                for window in scene.windows where window.isKeyWindow {
                    let cover = UIView(frame: window.bounds)
                    cover.backgroundColor = .systemBackground
                    cover.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                    cover.isUserInteractionEnabled = false
                    window.addSubview(cover)
                    covers.append(cover)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            covers.forEach { $0.removeFromSuperview() }
            covers = []
        }
    }

    private func authenticate() {
        guard !checking else { return }
        checking = true
        Task { @MainActor in
            let ok = (try? await LAContext().evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "View your expenses")) == true
            checking = false
            failed = !ok
            if ok && phase != .background { unlocked = true }
        }
    }
}
