import SwiftUI

// MARK: - Per-Mac Environment Scope

private struct MacSessionScopeModifier: ViewModifier {
    let macID: String

    @Environment(MacFleet.self) private var fleet
    @Environment(\.dismiss) private var dismiss

    func body(content: Content) -> some View {
        if let session = fleet.session(for: macID) {
            content
                .environment(session.api)
                .environment(session.proxy)
                .environment(session.sse)
        } else {
            ZStack {
                CinemaTheme.canvas.ignoresSafeArea()
                CinemaEmptyState(
                    icon: "desktopcomputer.trianglebadge.exclamationmark",
                    title: "这台 Mac 已移除",
                    message: "该内容所属的 Mac 已从配对列表移除，如需查看请重新配对。",
                    actionTitle: "返回",
                    action: { dismiss() }
                )
            }
        }
    }
}

extension View {
    /// Injects the `APIClient`, `LocalMediaProxy`, and `SSEService` belonging to `macID`,
    /// or displays an empty state if that Mac has been removed.
    func macSession(_ macID: String) -> some View {
        modifier(MacSessionScopeModifier(macID: macID))
    }
}

// MARK: - Merged Mode Status Banner (Offline / PIN Required)

private struct PINPromptTarget: Identifiable {
    let id: String
}

/// Compact banner showing Macs that are unreachable or require PIN unlock in merged mode.
struct MergedStatusBanner: View {
    @Environment(MacFleet.self) private var fleet
    @State private var pinTarget: PINPromptTarget?

    var body: some View {
        let issues = fleet.visibleMergedStatusIssues
        if !issues.isEmpty {
            VStack(spacing: 8) {
                ForEach(issues) { issue in
                    issueRow(issue)
                }
            }
            .transition(.opacity.combined(with: .move(edge: .top)))
            .sheet(item: $pinTarget) { target in
                PINLockView(showsCloseButton: true) {
                    pinTarget = nil
                }
                .macSession(target.id)
            }
        }
    }

    @ViewBuilder
    private func issueRow(_ issue: MacStatusIssue) -> some View {
        switch issue.kind {
        case .pinRequired:
            HStack(spacing: 8) {
                Button {
                    pinTarget = PINPromptTarget(id: issue.macID)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(CinemaTheme.amberBright)

                        Text(issue.message)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        Spacer(minLength: 6)

                        Text("输入 PIN")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(CinemaTheme.canvas)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(CinemaTheme.amber)
                            .clipShape(Capsule())
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                dismissButton(for: issue)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(CinemaTheme.amber.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                    .stroke(CinemaTheme.amber.opacity(0.36), lineWidth: 1)
            )

        case .unreachable:
            HStack(spacing: 8) {
                Image(systemName: "wifi.slash")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(CinemaTheme.crimson)

                Text(issue.message)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .lineLimit(2)

                Spacer(minLength: 6)

                Button {
                    Task { await fleet.probeMac(issue.macID) }
                } label: {
                    Text("重试")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(CinemaTheme.surfaceElevated)
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(CinemaTheme.hairlineBright, lineWidth: 1))
                }
                .buttonStyle(.plain)

                dismissButton(for: issue)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(CinemaTheme.crimson.opacity(0.11))
            .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                    .stroke(CinemaTheme.crimson.opacity(0.35), lineWidth: 1)
            )
        }
    }

    private func dismissButton(for issue: MacStatusIssue) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.2)) {
                fleet.dismissStatusIssue(macID: issue.macID, kind: issue.kind)
            }
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(CinemaTheme.inkSecondary)
                .frame(width: 24, height: 24)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("关闭提示")
    }
}

struct MainMacUnavailableBanner: View {
    let actionTitle: String

    @Environment(MacFleet.self) private var fleet
    @Environment(AppRouter.self) private var router
    @State private var pinTarget: PINPromptTarget?

    var body: some View {
        if fleet.mode == .merged, fleet.isMainMacUnavailable, let mainMacID = fleet.mainMacID {
            let name = fleet.displayName(for: mainMacID) ?? "Mac"
            let locked = fleet.mainSession?.api.pinRequired == true
            let candidates = fleet.availableMainMacCandidates
            VStack(alignment: .leading, spacing: 8) {
                Text("\(actionTitle)需要写入主 Mac「\(name)」，\(locked ? "需要解锁 PIN" : "当前离线")。")
                    .font(CinemaTheme.caption(13))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    if locked {
                        Button("输入 PIN") { pinTarget = PINPromptTarget(id: mainMacID) }
                    }
                    if candidates.count == 1, let mac = candidates.first {
                        Button("将「\(fleet.displayName(for: mac.macID) ?? "Mac")」设为主 Mac") {
                            selectMainMac(mac.macID)
                        }
                    } else if !candidates.isEmpty {
                        Menu("切换主 Mac") {
                            ForEach(candidates, id: \.macID) { mac in
                                Button(fleet.displayName(for: mac.macID) ?? "Mac") {
                                    selectMainMac(mac.macID)
                                }
                            }
                        }
                    } else if !locked {
                        Button("重试连接") { Task { await fleet.probeMac(mainMacID) } }
                    }
                }
                .font(.system(size: 12, weight: .semibold))
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .tint(CinemaTheme.amber)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(CinemaTheme.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: CinemaTheme.radiusMD))
            .sheet(item: $pinTarget) { target in
                PINLockView(showsCloseButton: true) { pinTarget = nil }
                    .macSession(target.id)
            }
        }
    }

    private func selectMainMac(_ macID: String) {
        fleet.setMainMac(macID)
        router.showToast("已将「\(fleet.displayName(for: macID) ?? "Mac")」设为主 Mac")
    }
}

// MARK: - Card Origin Badge

/// Compact pill identifying which Mac owns a media card. Only rendered in merged mode with ≥ 2 paired Macs.
struct MacOriginBadge: View {
    let macID: String

    @Environment(MacFleet.self) private var fleet

    var body: some View {
        if fleet.mode == .merged,
           fleet.pairedMacs.count >= 2,
           let name = fleet.displayName(for: macID) {
            HStack(spacing: 3) {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 8.5, weight: .semibold))
                Text(name)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(CinemaTheme.inkPrimary.opacity(0.92))
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(CinemaTheme.canvas.opacity(0.76))
            .clipShape(Capsule())
            .overlay(
                Capsule().stroke(CinemaTheme.hairlineBright, lineWidth: 0.75)
            )
        }
    }
}
