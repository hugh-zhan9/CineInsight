import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var appState
    @State private var showServerPopover = false

    var body: some View {
        @Bindable var state = appState

        ZStack {
            NavigationSplitView {
                sidebarContent
                    .navigationSplitViewColumnWidth(min: 205, ideal: 224, max: 260)
            } detail: {
                detailContent
            }
            .tint(CinemaTheme.amber)

            // Embedded Native libmpv Cinema Player Stage
            if let playerRequest = appState.activePlayer {
                CinemaPlayerOverlayView(request: playerRequest) {
                    appState.activePlayer = nil
                }
                .transition(.opacity)
                .zIndex(50)
            }

            // Subtle bottom-right toast
            if let toast = appState.toast {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        HStack(spacing: 8) {
                            Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(toast.isError ? CinemaTheme.crimson : CinemaTheme.amberBright)
                            Text(toast.text)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(CinemaTheme.surfaceElevated.opacity(0.96))
                        .clipShape(Capsule())
                        .overlay(
                            Capsule().stroke(toast.isError ? CinemaTheme.crimson.opacity(0.45) : CinemaTheme.amberBorder, lineWidth: 1)
                        )
                        .shadow(color: Color.black.opacity(0.45), radius: 14, y: 6)
                        .padding(24)
                    }
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(100)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: appState.activePlayer != nil)
        .animation(.easeOut(duration: 0.2), value: appState.toast)
        .background(CinemaTheme.canvas)
        .preferredColorScheme(.dark)
        .task {
            await appState.bootstrapIfNeeded()
        }
        .sheet(isPresented: $state.showAuthSheet) {
            AuthGateSheet()
        }
    }

    private var sidebarContent: some View {
        @Bindable var state = appState

        return VStack(spacing: 0) {
            // App Cinema Brand Header
            HStack(spacing: 10) {
                Image(systemName: "film.stack.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(CinemaTheme.amberBright)
                Text("析微影策")
                    .font(CinemaTheme.sectionTitle(18))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            List(SidebarSection.allCases, selection: $state.selectedSection) { section in
                HStack(spacing: 9) {
                    Image(systemName: section.systemImage)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(appState.selectedSection == section ? CinemaTheme.amberBright : CinemaTheme.inkSecondary)
                        .frame(width: 18)
                    Text(section.title)
                        .font(.system(size: 13.5, weight: appState.selectedSection == section ? .semibold : .regular))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                    Spacer()

                    if section == .inboxTasks {
                        let count = appState.activeTaskCount + appState.pendingInboxCount
                        if count > 0 {
                            Text("\(count)")
                                .font(CinemaTheme.metadata(10.5))
                                .fontWeight(.bold)
                                .foregroundStyle(CinemaTheme.canvas)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(CinemaTheme.amber)
                                .clipShape(Capsule())
                        }
                    }
                }
                .padding(.vertical, 3)
                .tag(section)
            }
            .listStyle(.sidebar)
            .scrollContentBackground(.hidden)

            Divider().overlay(CinemaTheme.hairline)

            // Bottom Server Connection & Multi-Server Switcher Pill
            Button {
                showServerPopover.toggle()
            } label: {
                HStack(spacing: 9) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(appState.activeProfile.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .lineLimit(1)
                        Text(statusSubtitle)
                            .font(CinemaTheme.caption(10.5))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10))
                        .foregroundStyle(CinemaTheme.inkMuted)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showServerPopover, arrowEdge: .top) {
                ServerSwitcherPopover()
            }
        }
        .background(CinemaTheme.sidebar)
    }

    @ViewBuilder
    private var detailContent: some View {
        switch appState.selectedSection {
        case .home:
            HomeView()
        case .library:
            LibraryView()
        case .explore:
            ExploreView()
        case .peopleCollections:
            PeopleCollectionsView()
        case .discoverDownloads:
            DiscoverDownloadsView()
        case .inboxTasks:
            InboxTasksView()
        }
    }

    private var statusDotColor: Color {
        if appState.api.isConnected { return CinemaTheme.emerald }
        if appState.daemon.state == .starting || appState.daemon.state == .checking { return CinemaTheme.amberBright }
        return CinemaTheme.crimson
    }

    private var statusSubtitle: String {
        if appState.api.isConnected {
            return appState.activeProfile.addressSummary
        }
        if appState.activeProfile.isLocal {
            return appState.daemon.state.label
        }
        return "未连接 · \(appState.activeProfile.addressSummary)"
    }
}
