import SwiftUI

/// Root tab host with separate NavigationStacks, custom Obsidian frosted bottom dock, and global overlays.
struct MainTabView: View {
    @Environment(MacFleet.self) private var fleet
    @Environment(APIClient.self) private var api
    @Environment(AppRouter.self) private var router

    var body: some View {
        @Bindable var bindableRouter = router

        ZStack(alignment: .bottom) {
            TabView(selection: $bindableRouter.selectedTab) {
                NavigationStack(path: $bindableRouter.homePath) {
                    HomeView()
                        .navigationDestination(for: CinemaRoute.self, destination: routeDestination)
                }
                .toolbar(.hidden, for: .tabBar)
                .tag(CinemaTab.home)

                NavigationStack(path: $bindableRouter.libraryPath) {
                    LibraryView()
                        .navigationDestination(for: CinemaRoute.self, destination: routeDestination)
                }
                .toolbar(.hidden, for: .tabBar)
                .tag(CinemaTab.library)

                NavigationStack(path: $bindableRouter.explorePath) {
                    ExploreView()
                        .navigationDestination(for: CinemaRoute.self, destination: routeDestination)
                }
                .toolbar(.hidden, for: .tabBar)
                .tag(CinemaTab.explore)

                NavigationStack(path: $bindableRouter.listsPath) {
                    ListsView()
                        .navigationDestination(for: CinemaRoute.self, destination: routeDestination)
                }
                .toolbar(.hidden, for: .tabBar)
                .tag(CinemaTab.lists)

                NavigationStack(path: $bindableRouter.consolePath) {
                    ConsoleView()
                        .navigationDestination(for: CinemaRoute.self, destination: routeDestination)
                }
                .toolbar(.hidden, for: .tabBar)
                .tag(CinemaTab.console)
            }
            .tint(CinemaTheme.amber)

            if shouldShowDock {
                CinemaDock(
                    selectedTab: router.selectedTab,
                    activeTaskCount: fleet.mode == .merged ? fleet.totalActiveTaskCount : api.activeTaskCount,
                    onSelect: handleTabTap
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .overlay(alignment: .top) {
            if let toast = router.toast {
                CinemaToastBanner(toast: toast)
                    .padding(.top, 8)
                    .padding(.horizontal, 18)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(50)
            }
        }
        .overlay {
            if fleet.mode == .single && api.pinRequired {
                PINLockView()
                    .transition(.opacity)
                    .zIndex(100)
            }
        }
        .sheet(isPresented: $bindableRouter.showSearchSheet) {
            UnifiedSearchView()
        }
        .sheet(isPresented: $bindableRouter.showPairingSheet) {
            PairingView(isPresentedAsSheet: true)
        }
        .sheet(isPresented: $bindableRouter.showMacSwitcherSheet) {
            MacSwitcherSheet()
        }
        .fullScreenCover(item: $bindableRouter.activePlayer) { req in
            CinemaPlayerView(request: req)
                .macSession(req.macID)
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: router.toast?.id)
        .animation(.easeInOut(duration: 0.22), value: fleet.mode == .single && api.pinRequired)
        .animation(.easeInOut(duration: 0.2), value: shouldShowDock)
        .onChange(of: fleet.mergedStatusIssues) { _, _ in
            fleet.pruneDismissedStatusIssues()
        }
        .task(id: autoDismissUnreachableIDs) {
            guard !autoDismissUnreachableIDs.isEmpty else { return }
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                for macID in autoDismissUnreachableIDs {
                    fleet.dismissStatusIssue(macID: macID, kind: .unreachable)
                }
            }
        }
    }

    private var autoDismissUnreachableIDs: [String] {
        guard fleet.mode == .merged, !fleet.onlineActiveSessions.isEmpty else { return [] }
        return fleet.visibleMergedStatusIssues
            .filter { $0.kind == .unreachable }
            .map(\.macID)
    }

    private var shouldShowDock: Bool {
        switch router.selectedTab {
        case .home: return router.homePath.isEmpty
        case .library: return router.libraryPath.isEmpty
        case .explore: return router.explorePath.isEmpty
        case .lists: return router.listsPath.isEmpty
        case .console: return router.consolePath.isEmpty
        }
    }

    @ViewBuilder
    private func routeDestination(_ route: CinemaRoute) -> some View {
        switch route {
        case .videoDetail(let key):
            VideoDetailView(videoID: key.id)
                .macSession(key.macID)
        case .personDetail(let key):
            PersonDetailView(personID: key.id)
                .macSession(key.macID)
        case .collectionDetail(let key):
            CollectionDetailView(collectionID: key.id)
                .macSession(key.macID)
        case .mergedPersonDetail(let entity):
            MergedPersonDetailView(entity: entity)
        case .mergedCollectionDetail(let entity):
            MergedCollectionDetailView(entity: entity)
        }
    }

    private func handleTabTap(_ tab: CinemaTab) {
        if router.selectedTab == tab {
            switch tab {
            case .home: router.homePath = NavigationPath()
            case .library: router.libraryPath = NavigationPath()
            case .explore: router.explorePath = NavigationPath()
            case .lists: router.listsPath = NavigationPath()
            case .console: router.consolePath = NavigationPath()
            }
        } else {
            router.selectedTab = tab
        }
    }
}

// MARK: - Floating Obsidian Frosted-Glass Bottom Dock

private struct CinemaDock: View {
    let selectedTab: CinemaTab
    let activeTaskCount: Int
    let onSelect: (CinemaTab) -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(CinemaTab.allCases) { tab in
                let isSelected = (selectedTab == tab)
                Button {
                    onSelect(tab)
                } label: {
                    VStack(spacing: 4) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: tab.icon)
                                .font(.system(size: 17, weight: isSelected ? .bold : .medium))
                                .foregroundStyle(isSelected ? CinemaTheme.amberBright : CinemaTheme.inkSecondary)

                            if tab == .console && activeTaskCount > 0 {
                                Circle()
                                    .fill(CinemaTheme.emerald)
                                    .frame(width: 7, height: 7)
                                    .overlay(Circle().stroke(CinemaTheme.canvas, lineWidth: 1))
                                    .offset(x: 5, y: -3)
                            }
                        }

                        Text(tab.title)
                            .font(.system(size: 10, weight: isSelected ? .bold : .medium))
                            .foregroundStyle(isSelected ? CinemaTheme.amberBright : CinemaTheme.inkSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(
                        Group {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(CinemaTheme.amber.opacity(0.14))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .stroke(CinemaTheme.amber.opacity(0.32), lineWidth: 0.8)
                                    )
                            }
                        }
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial)
        .background(CinemaTheme.surface.opacity(0.84))
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(CinemaTheme.hairlineBright, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.55), radius: 18, y: 8)
    }
}

// MARK: - Top Glass Toast Banner

private struct CinemaToastBanner: View {
    let toast: ToastMessage

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: toast.isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(toast.isError ? CinemaTheme.crimson : CinemaTheme.amberBright)

            Text(toast.text)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(CinemaTheme.inkPrimary)
                .lineLimit(2)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
        .background(CinemaTheme.surfaceElevated.opacity(0.85))
        .clipShape(Capsule())
        .overlay(
            Capsule()
                .stroke(
                    toast.isError ? CinemaTheme.crimson.opacity(0.45) : CinemaTheme.amber.opacity(0.38),
                    lineWidth: 1
                )
        )
        .shadow(color: Color.black.opacity(0.45), radius: 12, y: 4)
    }
}
