import SwiftUI
import UIKit

@main
struct TapbookApp: App {
    @AppStorage("tapbook.appearance") private var appearanceMode = "system"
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
            RootView()
                .environment(model)
                .preferredColorScheme(appearanceMode == "dark" ? .dark : (appearanceMode == "light" ? .light : nil))
                .tint(Theme.accent)
                .onOpenURL { model.open($0) }
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        model.reload()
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
            if let loadError = model.loadError, model.activeWallets.isEmpty {
                VStack(spacing: 12) {
                    Text("Tapbook")
                        .font(.system(size: 34, weight: .bold))
                    Text(loadError)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.secondary)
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
                .toolbarBackground(.visible, for: .tabBar)
                .toolbarBackground(Theme.background, for: .tabBar)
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
            if model.banner != nil {
                model.dismissBanner()
            }
        }
    }
}
