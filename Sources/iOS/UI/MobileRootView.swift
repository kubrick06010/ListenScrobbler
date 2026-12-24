import ListenScrobblerCore
import Network
import SwiftUI
import WidgetKit

struct MobileRootView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @EnvironmentObject private var listeningStore: MobileListeningStore
    @EnvironmentObject private var musicLibraryScanner: MusicLibraryScrobbleScanner
    @EnvironmentObject private var appIntentRouter: MobileAppIntentRouter
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("onboarding.openMusic.completed") private var didCompleteOpenMusicOnboarding = false
    @State private var selectedTab: MobileTab = .home
    @State private var manualScrobbleDraft: MobileManualScrobbleDraft?
    @State private var isOpenMusicOnboardingPresented = false

    var body: some View {
        Group {
            if horizontalSizeClass == .regular {
                regularLayout
            } else {
                compactLayout
            }
        }
        .task {
            musicLibraryScanner.migrateLegacyData(accountName: listeningStore.configuredUsername)
            await listeningStore.refresh()
            WidgetCenter.shared.reloadAllTimelines()
            presentOnboardingIfNeeded()
            await musicLibraryScanner.retryPending(using: listeningStore)
            if listeningStore.recommendedRecordings.isEmpty {
                // The discovery widget has nothing else to show.
                await listeningStore.refreshRecommendations()
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
        .task {
            var wasOffline = false
            for await path in NWPathMonitor() {
                if path.status == .satisfied {
                    if wasOffline {
                        await recover()
                    }
                    wasOffline = false
                } else {
                    wasOffline = true
                }
            }
        }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            guard newPhase == .active, oldPhase != .active else { return }
            Task { await recover() }
        }
        .sheet(item: $manualScrobbleDraft) { draft in
            MobileManualScrobbleView(draft: draft)
                .environmentObject(listeningStore)
        }
        .fullScreenCover(isPresented: $isOpenMusicOnboardingPresented) {
            MobileOpenMusicOnboardingView {
                didCompleteOpenMusicOnboarding = true
                isOpenMusicOnboardingPresented = false
            }
        }
        .onChange(of: appIntentRouter.pendingRoute, initial: true) { _, route in
            guard let route else { return }
            handle(route)
        }
    }

    private var compactLayout: some View {
        TabView(selection: $selectedTab) {
            NavigationStack {
                tabContent(.home)
            }
            .tabItem {
                Label(MobileTab.home.title, systemImage: MobileTab.home.symbolName)
                    .accessibilityIdentifier("tab.home")
            }
            .tag(MobileTab.home)

            NavigationStack {
                tabContent(.listens)
            }
            .tabItem {
                Label(MobileTab.listens.title, systemImage: MobileTab.listens.symbolName)
                    .accessibilityIdentifier("tab.listens")
            }
            .tag(MobileTab.listens)

            NavigationStack {
                tabContent(.discover)
            }
            .tabItem {
                Label(MobileTab.discover.title, systemImage: MobileTab.discover.symbolName)
                    .accessibilityIdentifier("tab.discover")
            }
            .tag(MobileTab.discover)

            NavigationStack {
                tabContent(.account)
            }
            .tabItem {
                Label(MobileTab.account.title, systemImage: MobileTab.account.symbolName)
                    .accessibilityIdentifier("tab.account")
            }
            .tag(MobileTab.account)
        }
    }

    private var regularLayout: some View {
        NavigationSplitView {
            List {
                ForEach(MobileTab.allCases) { tab in
                    MobileSidebarTabRow(tab: tab, isSelected: selectedTab == tab) {
                        selectedTab = tab
                    }
                }
            }
            .navigationTitle("ListenScrobbler")
        } detail: {
            NavigationStack {
                tabContent(selectedTab)
            }
            .id(selectedTab)
        }
        .navigationSplitViewStyle(.balanced)
    }

    @ViewBuilder
    private func tabContent(_ tab: MobileTab) -> some View {
        switch tab {
        case .home:
            MobileHomeView()
        case .listens:
            MobileListensView {
                manualScrobbleDraft = .empty
            }
        case .discover:
            MobileDiscoverView()
        case .account:
            MobileAccountView {
                isOpenMusicOnboardingPresented = true
            }
        }
    }

    /// Repeats what failed while the connection was away.
    private func recover() async {
        if listeningStore.connectionIssue != nil {
            await listeningStore.refresh()
            WidgetCenter.shared.reloadAllTimelines()
        }
        await musicLibraryScanner.retryPending(using: listeningStore)
    }

    private func presentOnboardingIfNeeded() {
        guard !ProcessInfo.processInfo.arguments.contains("--skip-onboarding") else { return }
        guard !didCompleteOpenMusicOnboarding else { return }
        guard case .disconnected = listeningStore.connectionState else { return }
        isOpenMusicOnboardingPresented = true
    }

    private func handle(_ route: MobileAppRoute) {
        switch route {
        case let .tab(tab):
            selectedTab = tab
        case let .manualScrobble(draft):
            selectedTab = .listens
            manualScrobbleDraft = draft
        case .refreshListenBrainz:
            selectedTab = .home
            Task {
                await listeningStore.refresh()
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
        appIntentRouter.clear()
    }
}

private struct MobileSidebarTabRow: View {
    let tab: MobileTab
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            Label(tab.title, systemImage: tab.symbolName)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
        .listRowBackground(isSelected ? Color.accentColor.opacity(0.12) : Color.clear)
        .accessibilityIdentifier("sidebar.\(tab.rawValue)")
    }
}
