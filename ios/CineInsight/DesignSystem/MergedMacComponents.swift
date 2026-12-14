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
        let issues = fleet.mergedStatusIssues
        if !issues.isEmpty {
            VStack(spacing: 8) {
                ForEach(issues) { issue in
                    issueRow(issue)
                }
            }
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
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(CinemaTheme.amber.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                        .stroke(CinemaTheme.amber.opacity(0.36), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)

        case .unreachable:
            HStack(spacing: 10) {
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
