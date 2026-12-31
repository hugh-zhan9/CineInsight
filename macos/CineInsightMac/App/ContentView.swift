import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

struct ContentView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openSettings) private var openSettings
    @Namespace private var topNavNamespace

    @State private var showMobilePopover = false
    @State private var showTasksPopover = false
    @State private var showServerPopover = false

    private var isHeroOverlayHeader: Bool {
        appState.selectedSection == .home && appState.activeDetailVideoID == nil
    }

    var body: some View {
        @Bindable var state = appState

        ZStack(alignment: .top) {
            CinemaTheme.canvas.ignoresSafeArea()

            // Main Stage Content
            Group {
                if let detailID = appState.activeDetailVideoID {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: 54)
                        VideoDetailView(videoID: detailID)
                    }
                    .transition(.opacity)
                } else {
                    switch appState.selectedSection {
                    case .home:
                        HomeView()
                    case .library:
                        LibraryView(lockedMediaTab: .videos)
                            .padding(.top, 54)
                    case .photos:
                        LibraryView(lockedMediaTab: .photos)
                            .padding(.top, 54)
                    case .explore:
                        ExploreView()
                            .padding(.top, 54)
                    case .peopleCollections:
                        PeopleCollectionsView()
                            .padding(.top, 54)
                    case .discoverDownloads:
                        DiscoverDownloadsView()
                            .padding(.top, 54)
                    case .inboxTasks:
                        InboxTasksView()
                            .padding(.top, 54)
                    case .studio:
                        StudioHubView()
                            .padding(.top, 54)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // STARVEIL Frameless Top Navigation Bar (sits seamlessly beside macOS traffic lights)
            topNavigationBar
                .zIndex(20)

            // Studio Editor Full-Window Overlay (routed by editor kind; preserves underlying library scroll state)
            if let studioRequest = appState.activeStudioEditor {
                Group {
                    switch studioRequest.kind {
                    case .crop:
                        StudioEditorView(request: studioRequest) {
                            appState.activeStudioEditor = nil
                        }
                    case .trimIntro:
                        StudioSeriesEditorView(request: studioRequest) {
                            appState.activeStudioEditor = nil
                        }
                    case .merge:
                        StudioMergeEditorView(request: studioRequest) {
                            appState.activeStudioEditor = nil
                        }
                    case .hdReplace:
                        StudioHDEditorView(request: studioRequest) {
                            appState.activeStudioEditor = nil
                        }
                    }
                }
                .transition(.opacity)
                .zIndex(45)
            }

            // Embedded Native libmpv Cinema Player Stage
            if let playerRequest = appState.activePlayer {
                CinemaPlayerOverlayView(request: playerRequest) {
                    appState.activePlayer = nil
                }
                .transition(.opacity)
                .zIndex(50)
            }

            // Top-center floating toast (never collides with traffic lights, top-right icons, or bottom-right player controls)
            if let toast = appState.toast {
                VStack {
                    HStack(spacing: 8) {
                        Image(systemName: toast.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(toast.isError ? CinemaTheme.crimson : CinemaTheme.emerald)
                        Text(toast.text)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(CinemaTheme.surfaceElevated.opacity(0.96))
                    .clipShape(Capsule())
                    .overlay(
                        Capsule().stroke(toast.isError ? CinemaTheme.crimson.opacity(0.45) : CinemaTheme.hairlineBright, lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.35), radius: 14, y: 6)
                    .padding(.top, 64)

                    Spacer()
                }
                .allowsHitTesting(false)
                .transition(.move(edge: .top).combined(with: .opacity))
                .zIndex(100)
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .preferredColorScheme(appState.appearanceMode.colorScheme)
        .animation(.easeInOut(duration: 0.18), value: appState.activePlayer != nil)
        .animation(.easeOut(duration: 0.18), value: appState.toast)
        .task {
            await appState.bootstrapIfNeeded()
        }
        .onAppear {
            appState.setMainWindowVisible(true)
        }
        .onDisappear {
            appState.setMainWindowVisible(false)
        }
        .sheet(isPresented: $state.showAuthSheet) {
            AuthGateSheet()
        }
        .sheet(isPresented: $state.showQuickSearchSheet) {
            QuickSpotlightSearchSheet()
                .environment(appState)
        }
        .sheet(item: $state.hdPickerLongVideo) { longVideo in
            StudioHDPickerSheet(
                longVideo: longVideo,
                onSelectHD: { hdVideo in
                    appState.hdPickerLongVideo = nil
                    appState.openStudioEditor(
                        kind: .hdReplace,
                        videoIDs: [longVideo.id, hdVideo.id],
                        title: longVideo.effectiveTitle
                    )
                },
                onCancel: {
                    appState.hdPickerLongVideo = nil
                }
            )
            .environment(appState)
        }
    }

    // MARK: - STARVEIL Seamless Top Navigation Bar

    private var topNavigationBar: some View {
        let onHero = isHeroOverlayHeader
        let activeTabColor = CinemaTheme.coralBright
        let inactiveTabColor: Color = onHero ? Color.white.opacity(0.88) : CinemaTheme.inkSecondary
        let brandTextColor: Color = onHero ? Color.white : CinemaTheme.inkPrimary
        let iconTint: Color = onHero ? Color.white.opacity(0.92) : CinemaTheme.inkSecondary

        return ZStack(alignment: .top) {
            if onHero {
                CinemaTheme.heroTopVignette
                    .frame(height: 112)
                    .allowsHitTesting(false)
            }

            ZStack {
                // Draggable window background strip
                WindowDragStrip()

                if !onHero {
                    ZStack(alignment: .bottom) {
                        Rectangle()
                            .fill(CinemaTheme.canvas.opacity(0.90))
                            .background(.ultraThinMaterial)
                        Rectangle()
                            .fill(CinemaTheme.hairline)
                            .frame(height: 1)
                    }
                    .allowsHitTesting(false)
                }

                HStack(spacing: 0) {
                    // Exact clearance for unified-toolbar inset macOS Red/Yellow/Green traffic lights (collapses in fullscreen)
                    Color.clear
                        .frame(width: appState.isWindowFullScreen ? 20 : 86, height: 1)
                        .allowsHitTesting(false)

                // Back button (when inside Video Detail) OR Brand Emblem + Title
                if appState.activeDetailVideoID != nil {
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            appState.activeDetailVideoID = nil
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 13, weight: .bold))
                            Text("返回")
                                .font(.system(size: 14, weight: .semibold))
                        }
                        .foregroundStyle(CinemaTheme.inkPrimary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(CinemaTheme.surfaceElevated)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 22)
                } else {
                    Button {
                        appState.selectedSection = .home
                    } label: {
                        HStack(spacing: 8) {
                            Image(nsImage: NSApp.applicationIconImage)
                                .resizable()
                                .interpolation(.high)
                                .frame(width: 30, height: 30)
                            Text("析微影策")
                                .font(.system(size: 15.5, weight: .bold))
                                .tracking(0.4)
                                .foregroundStyle(brandTextColor)
                                .shadow(color: onHero ? Color.black.opacity(0.45) : .clear, radius: 4, y: 1)
                        }
                    }
                    .buttonStyle(.plain)
                    .padding(.trailing, 32)
                }

                // Primary Left-Aligned Frameless Text Tabs with Coral Underline Indicator
                HStack(spacing: 26) {
                    ForEach(SidebarSection.primaryTopTabs) { tab in
                        let isSelected = (appState.selectedSection == tab && appState.activeDetailVideoID == nil)
                        Button {
                            withAnimation(.snappy(duration: 0.22)) {
                                appState.activeDetailVideoID = nil
                                appState.selectedSection = tab
                            }
                        } label: {
                            VStack(spacing: 5) {
                                Text(tab.title)
                                    .font(.system(size: 14.5, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? activeTabColor : inactiveTabColor)
                                    .shadow(color: onHero ? Color.black.opacity(0.5) : .clear, radius: 4, y: 1)

                                ZStack {
                                    Capsule()
                                        .fill(Color.clear)
                                        .frame(width: 22, height: 2.5)
                                    if isSelected {
                                        Capsule()
                                            .fill(activeTabColor)
                                            .frame(width: 22, height: 2.5)
                                            .matchedGeometryEffect(id: "topTabUnderline", in: topNavNamespace)
                                    }
                                }
                            }
                            .padding(.top, 6)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }

                Spacer(minLength: 24)

                // STARVEIL Right-Aligned Minimalist Frameless Action Icons
                HStack(spacing: 6) {
                    // 1. Search (🔍)
                    TopHeaderIconButton(
                        systemImage: "magnifyingglass",
                        tint: iconTint,
                        helpText: "快速搜索（⌘F）"
                    ) {
                        appState.showQuickSearchSheet = true
                    }

                    // 1.5 Studio Hub (✂️) — hidden when capabilities.video_edit is false
                    if appState.api.capabilities.videoEdit {
                        TopHeaderIconButton(
                            systemImage: "scissors",
                            tint: appState.selectedSection == .studio ? activeTabColor : iconTint,
                            badgeDot: appState.activeVideoEditCount > 0,
                            helpText: appState.activeVideoEditCount > 0
                                ? "剪辑（\(appState.activeVideoEditCount) 项进行中）"
                                : "剪辑"
                        ) {
                            appState.activeDetailVideoID = nil
                            appState.selectedSection = .studio
                        }
                    }

                    // 2. AI 整理台 (✦)
                    TopHeaderIconButton(
                        systemImage: "sparkles",
                        tint: appState.selectedSection == .inboxTasks ? activeTabColor : iconTint,
                        badgeDot: appState.pendingInboxCount > 0,
                        helpText: appState.pendingInboxCount > 0
                            ? "AI 整理台（\(appState.pendingInboxCount) 项待审标签）"
                            : "AI 整理台与废纸篓"
                    ) {
                        appState.activeDetailVideoID = nil
                        appState.selectedSection = .inboxTasks
                    }

                    // 3. Mobile / iPhone Pairing QR (📱)
                    TopHeaderIconButton(
                        systemImage: "iphone",
                        tint: iconTint,
                        helpText: "手机扫码连接（:18445）"
                    ) {
                        showMobilePopover.toggle()
                    }
                    .popover(isPresented: $showMobilePopover, arrowEdge: .bottom) {
                        MobilePairingQuickPopover()
                            .environment(appState)
                    }

                    // 4. Live Dark / Light Theme Switcher (☀️ / 🌙)
                    TopHeaderIconButton(
                        systemImage: appState.appearanceMode == .dark ? "sun.max" : "moon.stars",
                        tint: iconTint,
                        helpText: appState.appearanceMode == .dark ? "切换为浅色外观" : "切换为深色影院外观"
                    ) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            appState.toggleAppearance()
                        }
                    }

                    // 5. Tasks & 1-Click Quick Scan (🔔)
                    TopHeaderIconButton(
                        systemImage: "bell",
                        tint: iconTint,
                        badgeDot: appState.activeTaskCount > 0,
                        helpText: appState.activeTaskCount > 0
                            ? "后台任务运行中（\(appState.activeTaskCount)）"
                            : "任务与快速扫描"
                    ) {
                        showTasksPopover.toggle()
                    }
                    .popover(isPresented: $showTasksPopover, arrowEdge: .bottom) {
                        QuickTasksAndScanPopover(openFullInbox: {
                            showTasksPopover = false
                            appState.activeDetailVideoID = nil
                            appState.selectedSection = .inboxTasks
                        })
                        .environment(appState)
                    }

                    // 6. Server Status & Native Settings (⚙️)
                    Button {
                        showServerPopover.toggle()
                    } label: {
                        ZStack(alignment: .bottomTrailing) {
                            Circle()
                                .fill(onHero ? Color.white.opacity(0.14) : CinemaTheme.surfaceElevated)
                                .frame(width: 28, height: 28)
                                .overlay(
                                    Image(systemName: "slider.horizontal.3")
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(onHero ? Color.white : CinemaTheme.inkPrimary)
                                )
                            Circle()
                                .fill(statusDotColor)
                                .frame(width: 8, height: 8)
                                .overlay(Circle().stroke(CinemaTheme.canvas, lineWidth: 1.5))
                        }
                        .padding(.leading, 4)
                    }
                    .buttonStyle(.plain)
                    .help("设置（⌘,）与服务器切换")
                    .popover(isPresented: $showServerPopover, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 10) {
                            Button {
                                showServerPopover = false
                                openSettings()
                            } label: {
                                HStack {
                                    Label("偏好设置…", systemImage: "gearshape")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(CinemaTheme.inkPrimary)
                                    Spacer()
                                    Text("⌘,")
                                        .font(CinemaTheme.caption(11))
                                        .foregroundStyle(CinemaTheme.inkMuted)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(CinemaTheme.surfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)

                            ServerSwitcherPopover()
                        }
                        .padding(10)
                        .background(CinemaTheme.surface)
                    }
                }
                .padding(.horizontal, onHero ? 8 : 0)
                .padding(.vertical, onHero ? 3 : 0)
                .background(
                    Group {
                        if onHero {
                            Capsule()
                                .fill(Color.black.opacity(0.30))
                                .overlay(Capsule().stroke(Color.white.opacity(0.11), lineWidth: 0.8))
                        }
                    }
                )
                .padding(.trailing, 20)
            }
            }
            .frame(height: 54)
        }
    }

    private var statusDotColor: Color {
        if appState.api.isConnected { return CinemaTheme.emerald }
        if appState.daemon.state == .starting || appState.daemon.state == .checking { return CinemaTheme.coralBright }
        return CinemaTheme.crimson
    }
}

// MARK: - Minimalist Frameless Header Icon Button

private struct TopHeaderIconButton: View {
    let systemImage: String
    let tint: Color
    var badgeDot: Bool = false
    let helpText: String
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                Image(systemName: systemImage)
                    .font(.system(size: 15.5, weight: .medium))
                    .foregroundStyle(hovered ? CinemaTheme.inkPrimary : tint)
                    .frame(width: 32, height: 32)
                    .background(hovered ? Color.white.opacity(0.12) : Color.clear)
                    .clipShape(Circle())

                if badgeDot {
                    Circle()
                        .fill(CinemaTheme.coralBright)
                        .frame(width: 7, height: 7)
                        .offset(x: -4, y: 5)
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(helpText)
        .accessibilityLabel(helpText)
    }
}

// MARK: - Mobile Pairing Quick Popover (📱)

private struct MobilePairingQuickPopover: View {
    @Environment(AppState.self) private var appState
    @State private var pairing: IOSPairingInfo?
    @State private var isLoading = true

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Label("iPhone 扫码连接", systemImage: "iphone.radiowaves.left.and.right")
                    .font(.system(size: 13.5, weight: .bold))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                Spacer()
                if let pairing {
                    Toggle("", isOn: Binding(
                        get: { pairing.enabled },
                        set: { val in Task { await toggleMobile(val) } }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }
            }

            if isLoading {
                ProgressView()
                    .frame(height: 140)
            } else if let pairing, pairing.enabled {
                if let qrImg = makeQRImage(from: pairing.pairingURI), !pairing.pairingURI.isEmpty {
                    Image(nsImage: qrImg)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 156, height: 156)
                        .padding(10)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                Text("\(pairing.host):\(String(pairing.port))")
                    .font(CinemaTheme.metadata(12))
                    .foregroundStyle(CinemaTheme.inkSecondary)

                if !pairing.pairingURI.isEmpty {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(pairing.pairingURI, forType: .string)
                        appState.showToast("已复制手机配对链接")
                    } label: {
                        Label("复制配对链接", systemImage: "doc.on.doc")
                            .font(.system(size: 12, weight: .medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(CinemaTheme.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            } else {
                Text("手机访问未开启")
                    .font(.system(size: 12))
                    .foregroundStyle(CinemaTheme.inkMuted)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
            }
        }
        .padding(16)
        .frame(width: 246)
        .background(CinemaTheme.surface)
        .task {
            isLoading = true
            pairing = (try? await appState.api.fetchSettings())?.pairing
            isLoading = false
        }
    }

    private func toggleMobile(_ enabled: Bool) async {
        if let updated = try? await appState.api.updateMobileAccess(enabled: enabled) {
            pairing = updated
        }
    }

    private func makeQRImage(from text: String) -> NSImage? {
        guard !text.isEmpty else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let transformed = output.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let rep = NSCIImageRep(ciImage: transformed)
        let img = NSImage(size: rep.size)
        img.addRepresentation(rep)
        return img
    }
}

// MARK: - Quick Tasks & 1-Click Scan Popover (🔔)

private struct QuickTasksAndScanPopover: View {
    let openFullInbox: () -> Void
    @Environment(AppState.self) private var appState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("片库操作与后台任务")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                Spacer()
                if appState.activeTaskCount > 0 {
                    Text("\(appState.activeTaskCount) 运行中")
                        .font(CinemaTheme.caption(11))
                        .foregroundStyle(CinemaTheme.coralBright)
                }
            }

            Button {
                Task { await appState.triggerQuickScan() }
            } label: {
                Label("立即扫描片库与图库", systemImage: "arrow.triangle.2.circlepath")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(CinemaTheme.surfaceElevated)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)

            if appState.activeProfile.isLocal {
                HStack(spacing: 8) {
                    Button {
                        appState.promptAndAddLocalDirectory(kind: "video")
                    } label: {
                        Label("添加影片目录", systemImage: "folder.badge.plus")
                            .font(.system(size: 12, weight: .medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(CinemaTheme.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)

                    Button {
                        appState.promptAndAddLocalDirectory(kind: "image")
                    } label: {
                        Label("添加图片目录", systemImage: "photo.badge.plus")
                            .font(.system(size: 12, weight: .medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(CinemaTheme.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider().overlay(CinemaTheme.hairline)

            Button(action: openFullInbox) {
                HStack {
                    Text("打开整理台")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10))
                        .foregroundStyle(CinemaTheme.inkMuted)
                }
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(width: 280)
        .background(CinemaTheme.surface)
    }
}

// MARK: - Spotlight Quick Search Sheet (🔍 ⌘F)

private struct QuickSpotlightSearchSheet: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var results: [VideoCard] = []
    @State private var isSearching = false
    @State private var task: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                TextField("搜索影片标题、演员或标签…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 16))
                    .onSubmit { performSearchNow() }
                if !query.isEmpty {
                    Button {
                        query = ""
                        results = []
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(CinemaTheme.inkMuted)
                    }
                    .buttonStyle(.plain)
                }
                Button("关闭") { dismiss() }
                    .font(.system(size: 12.5))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 15)

            Divider().overlay(CinemaTheme.hairline)

            if isSearching {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 180)
            } else if results.isEmpty {
                VStack(spacing: 8) {
                    Text(query.isEmpty ? "输入关键词即时检索片库" : "未找到匹配「\(query)」的影片")
                        .font(.system(size: 13))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                    if !query.isEmpty {
                        Button("在资源搜索中查找「\(query)」") {
                            let q = query
                            dismiss()
                            appState.openBTSearch(query: q)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(CinemaTheme.coralBright)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 180)
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(results) { video in
                            Button {
                                dismiss()
                                appState.openVideoDetail(videoID: video.id)
                            } label: {
                                HStack(spacing: 12) {
                                    RemoteAsyncImage(path: video.landscapeThumbPath, contentMode: .fill) {
                                        CinemaTheme.surfaceElevated
                                    }
                                    .frame(width: 84, height: 48)
                                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(video.effectiveTitle)
                                            .font(.system(size: 13.5, weight: .semibold))
                                            .foregroundStyle(CinemaTheme.inkPrimary)
                                            .lineLimit(1)
                                        HStack(spacing: 8) {
                                            if !video.resolutionBadge.isEmpty {
                                                Text(video.resolutionBadge)
                                            }
                                            if video.duration > 0 {
                                                Text(video.formattedDuration)
                                            }
                                        }
                                        .font(CinemaTheme.caption(11.5))
                                        .foregroundStyle(CinemaTheme.inkSecondary)
                                    }
                                    Spacer()
                                    Image(systemName: "play.circle")
                                        .font(.system(size: 18))
                                        .foregroundStyle(CinemaTheme.inkSecondary)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(8)
                }
                .frame(maxHeight: 360)
            }
        }
        .frame(width: 560)
        .background(CinemaTheme.surface)
        .onChange(of: query) { _, newValue in
            task?.cancel()
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                results = []
                return
            }
            task = Task {
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled else { return }
                await runQuery(trimmed)
            }
        }
    }

    private func performSearchNow() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        Task { await runQuery(trimmed) }
    }

    private func runQuery(_ keyword: String) async {
        isSearching = true
        defer { isSearching = false }
        results = (try? await appState.api.queryVideos(keyword: keyword, limit: 20))?.videos ?? []
    }
}
