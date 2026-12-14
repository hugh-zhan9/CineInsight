import SwiftUI

/// Sheet listing all paired Macs, allowing instant switching, removal, or pairing a new Mac.
struct MacSwitcherSheet: View {
    @Environment(APIClient.self) private var api
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var showAddPairing: Bool = false
    @State private var pendingRemoval: PairingConfig?

    var body: some View {
        NavigationStack {
            Group {
                if api.pairedMacs.isEmpty {
                    VStack {
                        Spacer()
                        CinemaEmptyState(
                            icon: "desktopcomputer",
                            title: "暂无已配对的 Mac",
                            message: "扫描 Mac 端析微影策的配对二维码即可添加。"
                        )
                        Spacer()
                    }
                    .background(CinemaTheme.canvas.ignoresSafeArea())
                } else {
                    List {
                        ForEach(api.pairedMacs, id: \.macID) { config in
                            macRow(config)
                                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button(role: .destructive) {
                                        pendingRemoval = config
                                    } label: {
                                        Label("移除", systemImage: "trash")
                                    }
                                }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .background(CinemaTheme.canvas.ignoresSafeArea())
                }
            }
            .navigationTitle("切换 Mac")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(CinemaTheme.amber)
                }
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 0) {
                    Divider().overlay(CinemaTheme.hairline)
                    Button {
                        showAddPairing = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "qrcode.viewfinder")
                                .font(.system(size: 15, weight: .semibold))
                            Text("配对新的 Mac")
                                .font(.system(size: 15, weight: .bold))
                        }
                        .foregroundStyle(CinemaTheme.canvas)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(CinemaTheme.amberGradient)
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 10)
                }
                .background(CinemaTheme.canvas.opacity(0.96))
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showAddPairing) {
            PairingView(isPresentedAsSheet: true)
        }
        .confirmationDialog(
            "移除「\(pendingRemoval?.serverName.isEmpty == false ? (pendingRemoval?.serverName ?? "这台 Mac") : "这台 Mac")」？",
            isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = pendingRemoval {
                Button("移除这台 Mac", role: .destructive) {
                    performRemoval(target)
                }
            }
            Button("取消", role: .cancel) {
                pendingRemoval = nil
            }
        } message: {
            Text("会删除这台 Mac 在手机上的缩略图和离线视频缓存，之后需要重新扫码才能再连。")
        }
    }

    private func macRow(_ config: PairingConfig) -> some View {
        let isCurrent = (config.macID == api.currentMacID)
        let displayName = config.serverName.isEmpty ? "Mac 析微影策" : config.serverName

        return HStack(spacing: 12) {
            Button {
                selectMac(config)
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(isCurrent ? CinemaTheme.amber.opacity(0.16) : CinemaTheme.surfaceElevated)
                            .frame(width: 40, height: 40)
                        Image(systemName: "desktopcomputer")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(isCurrent ? CinemaTheme.amberBright : CinemaTheme.inkSecondary)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text(displayName)
                            .font(CinemaTheme.cardTitle(15))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .lineLimit(1)

                        Text("\(config.host):\(config.port)")
                            .font(CinemaTheme.metadata(12.5))
                            .foregroundStyle(CinemaTheme.inkSecondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)

                    if isCurrent {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(CinemaTheme.amberBright)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                Button(role: .destructive) {
                    pendingRemoval = config
                } label: {
                    Label("移除这台 Mac", systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(isCurrent ? CinemaTheme.surfaceElevated : CinemaTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                .stroke(isCurrent ? CinemaTheme.amber.opacity(0.42) : CinemaTheme.hairline, lineWidth: 1)
        )
    }

    private func selectMac(_ config: PairingConfig) {
        if config.macID == api.currentMacID {
            dismiss()
            return
        }
        let name = config.serverName.isEmpty ? "Mac" : config.serverName
        api.switchToMac(config.macID)
        dismiss()
        router.showToast("已切换到 \(name)")
    }

    private func performRemoval(_ target: PairingConfig) {
        pendingRemoval = nil
        let wasCurrent = (target.macID == api.currentMacID)
        let targetName = target.serverName.isEmpty ? "Mac" : target.serverName
        api.removeMac(target.macID)

        if api.pairedMacs.isEmpty {
            dismiss()
        } else if wasCurrent {
            dismiss()
            if let nextName = api.pairing?.serverName, !nextName.isEmpty {
                router.showToast("已移除，已切换到 \(nextName)")
            }
        } else {
            router.showToast("已移除 \(targetName)")
        }
    }
}
