import SwiftUI

/// Sheet listing all paired Macs, allowing switching, removal, pairing a new Mac,
/// and (when `MergedViewFeature.isEnabled`) configuring display mode and main Mac.
struct MacSwitcherSheet: View {
    @Environment(MacFleet.self) private var fleet
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    @State private var showAddPairing: Bool = false
    @State private var pendingRemoval: PairingConfig?

    var body: some View {
        NavigationStack {
            Group {
                if fleet.pairedMacs.isEmpty {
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
                        if MergedViewFeature.isEnabled {
                            mergedSettingsCard
                                .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                        }

                        ForEach(fleet.pairedMacs, id: \.macID) { config in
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

    private var mergedSettingsCard: some View {
        let modeBinding = Binding<ViewMode>(
            get: { fleet.mode },
            set: { fleet.setMode($0) }
        )

        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("显示方式")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(CinemaTheme.inkSecondary)

                Picker("显示方式", selection: modeBinding) {
                    Text("单台切换").tag(ViewMode.single)
                    Text("合并视图").tag(ViewMode.merged)
                }
                .pickerStyle(.segmented)
            }

            if fleet.pairedMacs.count >= 2 {
                Divider().overlay(CinemaTheme.hairline)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("主 Mac")
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(CinemaTheme.inkPrimary)

                        Spacer(minLength: 8)

                        Menu {
                            ForEach(fleet.pairedMacs, id: \.macID) { config in
                                let name = config.serverName.isEmpty ? "Mac 析微影策" : config.serverName
                                Button {
                                    fleet.setMainMac(config.macID)
                                } label: {
                                    if config.macID == fleet.mainMacID {
                                        Label(name, systemImage: "checkmark")
                                    } else {
                                        Text(name)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text(fleet.mainMacID.flatMap { fleet.displayName(for: $0) } ?? "选择主 Mac")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(CinemaTheme.amberBright)
                                    .lineLimit(1)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(CinemaTheme.amber)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(CinemaTheme.amber.opacity(0.14))
                            .clipShape(Capsule())
                        }
                    }

                    Text("新加入的想看、标签、视图和下载会放到这台 Mac")
                        .font(.system(size: 11.5))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
        .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
    }

    private func macRow(_ config: PairingConfig) -> some View {
        let isCurrent = (config.macID == fleet.currentMacID)
        let isMain = (MergedViewFeature.isEnabled && fleet.pairedMacs.count >= 2 && config.macID == fleet.mainMacID)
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
                        HStack(spacing: 6) {
                            Text(displayName)
                                .font(CinemaTheme.cardTitle(15))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                                .lineLimit(1)

                            if isMain {
                                Text("主 Mac")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(CinemaTheme.amberBright)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(CinemaTheme.amber.opacity(0.16))
                                    .clipShape(Capsule())
                            }
                        }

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
        if config.macID == fleet.currentMacID {
            dismiss()
            return
        }
        let name = config.serverName.isEmpty ? "Mac" : config.serverName
        fleet.switchToMac(config.macID)
        dismiss()
        if fleet.mode == .merged {
            router.showToast("控制台已切换到 \(name)")
        } else {
            router.showToast("已切换到 \(name)")
        }
    }

    private func performRemoval(_ target: PairingConfig) {
        pendingRemoval = nil
        let wasCurrent = (target.macID == fleet.currentMacID)
        let targetName = target.serverName.isEmpty ? "Mac" : target.serverName
        fleet.removeMac(target.macID)

        if fleet.pairedMacs.isEmpty {
            dismiss()
        } else if wasCurrent {
            dismiss()
            if let nextName = fleet.currentPairing?.serverName, !nextName.isEmpty {
                router.showToast("已移除，已切换到 \(nextName)")
            }
        } else {
            router.showToast("已移除 \(targetName)")
        }
    }
}
