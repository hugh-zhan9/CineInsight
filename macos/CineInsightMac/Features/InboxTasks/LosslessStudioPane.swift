import SwiftUI

struct LosslessStudioPane: View {
    @Environment(AppState.self) private var appState

    @State private var preview = ImageJXLPreview()
    @State private var jxlStatus = ImageJXLStatus()
    @State private var directoryOptions: [ImageJXLDirectorySummary] = []

    @State private var selectedDirectory: String = ""
    @State private var includeSubdirs: Bool = true
    @State private var minSizeMB: Int = 0
    @State private var allowPermanentDelete: Bool = false

    @State private var isLoadingPreview = false
    @State private var isStarting = false

    private let sizeThresholds: [(label: String, mb: Int)] = [
        ("不限", 0),
        ("≥ 1 MB", 1),
        ("≥ 2 MB", 2),
        ("≥ 5 MB", 5),
        ("≥ 10 MB", 10),
    ]

    private var effectiveToolAvailable: Bool {
        preview.toolAvailable && jxlStatus.toolAvailable
    }

    private var effectiveToolError: String {
        !preview.toolError.isEmpty ? preview.toolError : jxlStatus.toolError
    }

    private var savingsRangeText: String {
        let minText = MediaFormatting.fileSizeString(bytes: preview.estimatedSavingsMinBytes)
        let maxText = MediaFormatting.fileSizeString(bytes: preview.estimatedSavingsMaxBytes)
        if preview.candidateCount == 0 || preview.estimatedSavingsMaxBytes <= 0 {
            return "0 B"
        }
        return "\(minText) ~ \(maxText)"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                filterCard
                metricsGrid
                actionAndSafetyCard

                if jxlStatus.hasRunState {
                    runStatusCard
                }
            }
            .padding(24)
        }
        .task {
            await reloadAll()
        }
        .task(id: jxlStatus.isActive) {
            guard jxlStatus.isActive else { return }
            while !Task.isCancelled && jxlStatus.isActive {
                try? await Task.sleep(for: .milliseconds(1200))
                guard !Task.isCancelled else { break }
                let wasActive = jxlStatus.isActive
                await loadStatus()
                if wasActive && !jxlStatus.isActive {
                    await loadPreview()
                    appState.libraryRefreshToken += 1
                }
            }
        }
        .onChange(of: selectedDirectory) { _, _ in
            Task { await loadPreview() }
        }
        .onChange(of: includeSubdirs) { _, _ in
            Task { await loadPreview() }
        }
        .onChange(of: minSizeMB) { _, _ in
            Task { await loadPreview() }
        }
    }

    // MARK: - Filter Card

    private var filterCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Text("目标目录")
                    .font(CinemaTheme.cardTitle(13))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .frame(width: 68, alignment: .leading)

                Menu {
                    Button {
                        selectedDirectory = ""
                    } label: {
                        Label("全部图片目录", systemImage: selectedDirectory.isEmpty ? "checkmark" : "")
                    }
                    if !directoryOptions.isEmpty {
                        Divider()
                        ForEach(directoryOptions) { dir in
                            Button {
                                selectedDirectory = dir.directory
                            } label: {
                                Label(
                                    dir.displayLabel,
                                    systemImage: selectedDirectory == dir.directory ? "checkmark" : ""
                                )
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "folder")
                            .font(.system(size: 12))
                            .foregroundStyle(CinemaTheme.coralBright)
                        Text(selectedDirectoryDisplayTitle)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(CinemaTheme.inkMuted)
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 7)
                    .background(CinemaTheme.surfaceElevated)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(CinemaTheme.hairline, lineWidth: 1))
                }
                .menuStyle(.borderlessButton)
                .fixedSize(horizontal: false, vertical: true)

                if !selectedDirectory.isEmpty {
                    Toggle(isOn: $includeSubdirs) {
                        Text("包含子目录")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                }

                Spacer()

                if isLoadingPreview {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            HStack(spacing: 14) {
                Text("体积门槛")
                    .font(CinemaTheme.cardTitle(13))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .frame(width: 68, alignment: .leading)

                HStack(spacing: 8) {
                    ForEach(sizeThresholds, id: \.mb) { item in
                        Button {
                            minSizeMB = item.mb
                        } label: {
                            Text(item.label)
                                .font(CinemaTheme.metadata(12))
                                .fontWeight(minSizeMB == item.mb ? .semibold : .medium)
                                .padding(.horizontal, 13)
                                .padding(.vertical, 6)
                                .cinemaPill(active: minSizeMB == item.mb)
                        }
                        .buttonStyle(.plain)
                    }
                }

                Spacer()
            }
        }
        .padding(18)
        .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
    }

    private var selectedDirectoryDisplayTitle: String {
        guard !selectedDirectory.isEmpty else { return "全部图片目录" }
        if let found = directoryOptions.first(where: { $0.directory == selectedDirectory }) {
            return found.displayLabel
        }
        return (selectedDirectory as NSString).lastPathComponent
    }

    // MARK: - 3-Card Summary Metrics Grid

    private var metricsGrid: some View {
        HStack(spacing: 14) {
            metricCard(
                label: "候选 JPG",
                value: "\(preview.candidateCount) 张",
                accent: CinemaTheme.inkPrimary
            )
            metricCard(
                label: "当前总占用",
                value: MediaFormatting.fileSizeString(bytes: preview.totalBytes),
                accent: CinemaTheme.inkPrimary
            )
            metricCard(
                label: "预计无损立省",
                value: savingsRangeText,
                accent: CinemaTheme.emerald
            )
        }
    }

    private func metricCard(label: String, value: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .font(CinemaTheme.caption(12))
                .foregroundStyle(CinemaTheme.inkSecondary)
            Text(value)
                .font(.system(size: 21, weight: .bold, design: .default).monospacedDigit())
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .cinemaCard(cornerRadius: CinemaTheme.radiusMD, elevated: true)
    }

    // MARK: - Technical Note, Safety Toggle & Primary CTA

    private var actionAndSafetyCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 13.5))
                    .foregroundStyle(CinemaTheme.emerald)
                    .padding(.top, 1)
                Text("经 cjxl 无损重打包并由 djxl 逐字节 SHA-256 还原校验，保留全部标签/收藏/评分/EXIF，原 JPG 移入系统废纸篓（随时可无损还原）。")
                    .font(.system(size: 12.5))
                    .foregroundStyle(CinemaTheme.inkSecondary)
            }

            if !effectiveToolAvailable {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(CinemaTheme.crimson)
                    Text(effectiveToolError.isEmpty ? "未检测到 JPEG XL 无损组件（cjxl / djxl）" : effectiveToolError)
                        .font(.system(size: 12.5))
                        .foregroundStyle(CinemaTheme.crimson)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(CinemaTheme.crimson.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM, style: .continuous))
            }

            Divider().overlay(CinemaTheme.hairline)

            HStack(spacing: 16) {
                Toggle(isOn: $allowPermanentDelete) {
                    Text("外置盘不支持废纸篓时，校验通过后允许直接替换原图")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                }
                .toggleStyle(.switch)
                .controlSize(.small)

                Spacer()

                Button {
                    Task { await startBatch(repairCorruptJPEG: false, targetIDs: []) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .font(.system(size: 12, weight: .bold))
                        Text(jxlStatus.isActive ? "正在批量无损瘦身…" : "开始批量无损瘦身")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8.5)
                    .background(CinemaTheme.coral)
                    .clipShape(Capsule())
                    .opacity((!effectiveToolAvailable || preview.candidateCount == 0 || jxlStatus.isActive || isStarting) ? 0.45 : 1.0)
                }
                .buttonStyle(.plain)
                .disabled(!effectiveToolAvailable || preview.candidateCount == 0 || jxlStatus.isActive || isStarting)
            }
        }
        .padding(18)
        .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
    }

    // MARK: - Live / Last Run Status Card

    private var runStatusCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text(runTitleText)
                    .font(CinemaTheme.cardTitle(14))
                    .foregroundStyle(CinemaTheme.inkPrimary)

                Text(runBadgeText)
                    .font(CinemaTheme.caption(11))
                    .fontWeight(.semibold)
                    .foregroundStyle(jxlStatus.isActive ? CinemaTheme.coralBright : (jxlStatus.cancelled ? CinemaTheme.inkSecondary : CinemaTheme.emerald))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(jxlStatus.isActive ? CinemaTheme.coral.opacity(0.14) : CinemaTheme.surfaceHighlight)
                    .clipShape(Capsule())

                Spacer()

                Text("已节省 \(MediaFormatting.fileSizeString(bytes: jxlStatus.bytesSaved))")
                    .font(CinemaTheme.metadata(13))
                    .fontWeight(.bold)
                    .foregroundStyle(CinemaTheme.emerald)

                if jxlStatus.isActive {
                    Button {
                        Task { await cancelBatch() }
                    } label: {
                        Text("取消")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(CinemaTheme.crimson)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(CinemaTheme.crimson.opacity(0.14))
                            .clipShape(Capsule())
                            .overlay(Capsule().stroke(CinemaTheme.crimson.opacity(0.32), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }

            CinemaProgressBar(progress: jxlStatus.progressRatio, height: 5)

            HStack(spacing: 14) {
                Text("\(jxlStatus.processed) / \(jxlStatus.total)")
                    .font(CinemaTheme.metadata(12))
                    .foregroundStyle(CinemaTheme.inkPrimary)

                if !jxlStatus.currentName.isEmpty && jxlStatus.isActive {
                    Text(jxlStatus.currentName)
                        .font(CinemaTheme.caption(12))
                        .foregroundStyle(CinemaTheme.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer()

                HStack(spacing: 12) {
                    Text("成功 \(jxlStatus.succeeded)")
                        .foregroundStyle(CinemaTheme.emerald)
                    Text("跳过 \(jxlStatus.skipped)")
                        .foregroundStyle(CinemaTheme.inkSecondary)
                    Text("失败 \(jxlStatus.failed)")
                        .foregroundStyle(jxlStatus.failed > 0 ? CinemaTheme.crimson : CinemaTheme.inkSecondary)
                    if jxlStatus.trashUnsupportedCount > 0 {
                        Text("无废纸篓跳过 \(jxlStatus.trashUnsupportedCount)")
                            .foregroundStyle(CinemaTheme.coralBright)
                    }
                }
                .font(CinemaTheme.metadata(12))
            }

            if jxlStatus.hasCorruptJPEGFailures && !jxlStatus.isActive {
                HStack(spacing: 12) {
                    Image(systemName: "wrench.and.screwdriver.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(CinemaTheme.coralBright)
                    Text("检测到部分 JPG 含有多余损坏尾字节，可无损清理尾字节后重试转码。")
                        .font(.system(size: 12.5))
                        .foregroundStyle(CinemaTheme.inkPrimary)
                    Spacer()
                    Button {
                        Task {
                            await startBatch(
                                repairCorruptJPEG: true,
                                targetIDs: jxlStatus.corruptJPEGImageIDs
                            )
                        }
                    } label: {
                        Text("清理损坏尾字节并重试")
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .cinemaPill(active: true)
                    }
                    .buttonStyle(.plain)
                    .disabled(isStarting)
                }
                .padding(12)
                .cinemaCard(cornerRadius: CinemaTheme.radiusSM, elevated: true)
            }

            if !jxlStatus.failures.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(jxlStatus.failures.prefix(8)) { fail in
                        HStack(spacing: 8) {
                            Text(fail.name.isEmpty ? "#\(fail.imageID)" : fail.name)
                                .font(CinemaTheme.metadata(11.5))
                                .foregroundStyle(CinemaTheme.inkPrimary)
                                .lineLimit(1)
                            Text("·")
                                .foregroundStyle(CinemaTheme.inkMuted)
                            Text(fail.reason.isEmpty ? fail.code : fail.reason)
                                .font(CinemaTheme.caption(11.5))
                                .foregroundStyle(CinemaTheme.crimson)
                                .lineLimit(1)
                            Spacer()
                        }
                    }
                    if jxlStatus.failures.count > 8 {
                        Text("另有 \(jxlStatus.failures.count - 8) 条失败记录")
                            .font(CinemaTheme.caption(11))
                            .foregroundStyle(CinemaTheme.inkMuted)
                    }
                }
                .padding(.top, 2)
            }
        }
        .padding(18)
        .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
    }

    private var runTitleText: String {
        if jxlStatus.preparing { return "正在准备无损瘦身队列" }
        if jxlStatus.running { return "批量无损瘦身进行中" }
        if jxlStatus.cancelled { return "批量无损瘦身已取消" }
        return "最近一次无损瘦身结果"
    }

    private var runBadgeText: String {
        if jxlStatus.preparing { return "准备中" }
        if jxlStatus.running { return "运行中" }
        if jxlStatus.cancelled { return "已取消" }
        return "已完成"
    }

    // MARK: - API Calls

    private func reloadAll() async {
        await loadPreview()
        await loadStatus()
    }

    private func loadPreview() async {
        isLoadingPreview = true
        defer { isLoadingPreview = false }
        if let res = try? await appState.api.previewImageLossless(
            directory: selectedDirectory,
            minSizeMB: minSizeMB,
            imageIDs: [],
            includeSubdirs: includeSubdirs
        ) {
            preview = res
            if selectedDirectory.isEmpty || directoryOptions.isEmpty || res.directories.count >= directoryOptions.count {
                directoryOptions = res.directories
            }
        }
    }

    private func loadStatus() async {
        if let res = try? await appState.api.fetchImageLosslessStatus() {
            jxlStatus = res
        }
    }

    private func startBatch(repairCorruptJPEG: Bool, targetIDs: [Int]) async {
        isStarting = true
        defer { isStarting = false }
        do {
            let status = try await appState.api.startImageLossless(
                directory: selectedDirectory,
                minSizeMB: minSizeMB,
                imageIDs: targetIDs,
                includeSubdirs: includeSubdirs,
                allowPermanentDeleteWhenTrashUnavailable: allowPermanentDelete,
                effort: 7,
                repairCorruptJPEG: repairCorruptJPEG
            )
            jxlStatus = status
            appState.tasksRefreshToken += 1
            appState.showToast(repairCorruptJPEG ? "已开始清理损坏尾字节并重试无损转码" : "已启动批量无损 JXL 瘦身")
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func cancelBatch() async {
        do {
            try await appState.api.cancelImageLossless()
            appState.showToast("已发送取消请求")
            await loadStatus()
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }
}
