import SwiftUI

/// Placeholder view for the Phase 3 "换成高清" editor.
/// Uses `StudioDraftSession` so close/reopen, autosave, conflict handling, and quit guards work out of the box.
struct StudioHDEditorView: View {
    let request: StudioEditorRequest
    let onClose: () -> Void

    @Environment(AppState.self) private var appState
    @State private var draft = StudioDraftSession()

    var body: some View {
        ZStack {
            CinemaTheme.canvas.ignoresSafeArea()

            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    topBar
                    Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
                    StudioDraftStatusBanners(draft: draft) { msg, isErr in
                        appState.showToast(msg, isError: isErr)
                    }
                }
                .zIndex(1)

                if draft.isOpening {
                    loadingState
                } else if let openError = draft.openError {
                    errorState(openError)
                } else {
                    sourcesPlaceholderList
                }
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .task(id: request.id) {
            draft.openIfNeeded(request: request, api: appState.api)
        }
        .onAppear {
            appState.activeStudioSession = draft
            draft.openIfNeeded(request: request, api: appState.api)
        }
        .onDisappear {
            let retiring = draft
            if appState.activeStudioSession === retiring {
                appState.activeStudioSession = nil
            }
            retiring.handleViewDisappear { msg in
                appState.showToastOrDefer(msg, isError: false)
            }
            draft = StudioDraftSession()
        }
    }

    private var topBar: some View {
        ZStack {
            WindowDragStrip()

            HStack(spacing: 12) {
                Color.clear
                    .frame(width: appState.isWindowFullScreen ? 12 : 78, height: 1)
                    .allowsHitTesting(false)

                StudioIconButton(systemImage: "chevron.left", label: "返回", isDisabled: draft.isClosing) {
                    draft.closeCleanly(onFinished: onClose)
                }

                Text(draft.displayTitle)
                    .font(CinemaTheme.cardTitle(14))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(1)

                if let statusText = draft.saveStatusText {
                    Text(statusText)
                        .font(CinemaTheme.metadata(12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                }

                Spacer(minLength: 12)
            }
            .padding(.trailing, 20)
        }
        .frame(height: 54)
        .background(CinemaTheme.canvas, ignoresSafeAreaEdges: [])
    }

    private var sourcesPlaceholderList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text("已载入对比素材")
                        .font(CinemaTheme.cardTitle(13.5))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                    if draft.isLoadingSources {
                        ProgressView().controlSize(.small)
                        Text("正在读取来源信息…")
                            .font(CinemaTheme.caption(11.5))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                    }
                    Spacer()
                }

                if let sourcesError = draft.sourcesError {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(CinemaTheme.crimson)
                        Text(sourcesError)
                            .font(.system(size: 12.5))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                        Spacer()
                        StudioPillButton(title: "重试读取") {
                            draft.reloadSources()
                        }
                    }
                    .padding(10)
                    .background(CinemaTheme.crimson.opacity(0.10))
                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
                }

                ForEach(Array(draft.sources.enumerated()), id: \.element.id) { idx, source in
                    HStack(spacing: 12) {
                        Text(roleLabel(for: source, index: idx))
                            .font(CinemaTheme.caption(11.5))
                            .foregroundStyle(CinemaTheme.coralBright)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(CinemaTheme.coral.opacity(0.14))
                            .clipShape(Capsule())

                        Text(source.effectiveTitle)
                            .font(CinemaTheme.cardTitle(13.5))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .lineLimit(1)

                        Spacer()

                        if !source.isAvailable {
                            Text(source.errorMessage.isEmpty ? source.errorCode : source.errorMessage)
                                .font(CinemaTheme.caption(11.5))
                                .foregroundStyle(CinemaTheme.crimson)
                        } else {
                            Text(MediaFormatting.durationString(milliseconds: source.durationMS))
                                .font(CinemaTheme.metadata(12))
                                .foregroundStyle(CinemaTheme.inkSecondary)
                            if source.displayWidth > 0 && source.displayHeight > 0 {
                                Text("\(source.displayWidth) × \(source.displayHeight)")
                                    .font(CinemaTheme.caption(11.5))
                                    .foregroundStyle(CinemaTheme.inkSecondary)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                    Divider().overlay(CinemaTheme.hairline, ignoresSafeAreaEdges: [])
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 20)
        }
    }

    private func roleLabel(for source: EditSourceInfo, index: Int) -> String {
        if let hd = draft.recipe.hdReplace {
            if source.videoID == hd.longVideoID { return "长版" }
            if source.videoID == hd.hdVideoID { return "高清版" }
        }
        return index == 0 ? "长版" : "高清版"
    }

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.regular)
            Text("正在载入高清替换素材…")
                .font(.system(size: 13))
                .foregroundStyle(CinemaTheme.inkSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(CinemaTheme.crimson)
            Text("无法打开换成高清")
                .font(CinemaTheme.sectionTitle(17))
                .foregroundStyle(CinemaTheme.inkPrimary)
            Text(message)
                .font(.system(size: 13))
                .foregroundStyle(CinemaTheme.inkSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            HStack(spacing: 10) {
                StudioPillButton(title: "返回") {
                    onClose()
                }
                StudioPrimaryButton(title: "重试") {
                    draft.open(request: request, api: appState.api)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
