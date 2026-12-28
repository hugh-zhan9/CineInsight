import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

struct SettingsView: View {
    @Environment(AppState.self) private var appState

    @State private var payload: SettingsPayload?
    @State private var directories: DirectoriesResponse?
    @State private var isLoading = true

    // Editable fields (bound to PUT /api/ios/v1/settings merge-patch)
    @State private var libraryWatchEnabled = false
    @State private var autoScanOnStartup = false
    @State private var playbackResumeMode = "resume"

    // AI Tab
    @State private var aiBaseURL = ""
    @State private var aiAPIKey = ""
    @State private var aiAPIKeyDirty = false
    @State private var aiModel = ""
    @State private var aiOutputLanguage = "zh-CN"
    @State private var contentAnalysisTier = "balanced"
    @State private var contentAnalysisEnabled = false
    @State private var aiSuggestNewTags = false
    @State private var revealAPIKey = false
    @State private var isProbingAI = false
    @State private var probeResult: AIConnectionProbeResult?

    // Connection Tab
    @State private var mobileAccessEnabled = false
    @State private var newPIN = ""
    @State private var showAddRemoteSheet = false

    // Remote FS browser sheet (when connected to remote NAS / Mac)
    @State private var fsBrowserKind: String?
    @State private var isCreatingBackup = false
    @State private var isSaving = false

    var body: some View {
        TabView {
            libraryTab
                .tabItem { Label("片库", systemImage: "folder") }
            playbackTab
                .tabItem { Label("播放", systemImage: "play.rectangle") }
            aiTab
                .tabItem { Label("AI", systemImage: "sparkles") }
            connectionTab
                .tabItem { Label("连接", systemImage: "network") }
            dataTab
                .tabItem { Label("数据", systemImage: "externaldrive") }
        }
        .frame(width: 680, height: 520)
        .background(CinemaTheme.canvas)
        .preferredColorScheme(appState.appearanceMode.colorScheme)
        .task { await loadAll() }
        .onChange(of: appState.activeProfile.id) { _, _ in
            Task { await loadAll() }
        }
        .sheet(isPresented: $showAddRemoteSheet) {
            AddRemoteServerSheet()
        }
        .sheet(isPresented: Binding(
            get: { fsBrowserKind != nil },
            set: { if !$0 { fsBrowserKind = nil } }
        )) {
            if let kind = fsBrowserKind {
                RemoteFolderPickerSheet(kind: kind) { selectedPath in
                    fsBrowserKind = nil
                    Task { await addDirectory(kind: kind, path: selectedPath) }
                }
            }
        }
    }

    // MARK: - 1. 片库 Tab

    private var libraryTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                directorySection(
                    title: "视频扫描目录",
                    kind: "video",
                    items: directories?.videoDirectories ?? []
                )

                directorySection(
                    title: "照片扫描目录",
                    kind: "image",
                    items: directories?.imageDirectories ?? []
                )

                VStack(alignment: .leading, spacing: 10) {
                    Text("自动同步")
                        .font(CinemaTheme.cardTitle(14))
                        .foregroundStyle(CinemaTheme.inkPrimary)

                    Toggle("实时监听目录变化（FSEvents）", isOn: Binding(
                        get: { libraryWatchEnabled },
                        set: { val in
                            libraryWatchEnabled = val
                            Task { await patchSettings(["library_watch_enabled": .bool(val)]) }
                        }
                    ))

                    Toggle("启动引擎时自动增量扫描", isOn: Binding(
                        get: { autoScanOnStartup },
                        set: { val in
                            autoScanOnStartup = val
                            Task { await patchSettings(["auto_scan_on_startup": .bool(val)]) }
                        }
                    ))
                }
                .padding(14)
                .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
            }
            .padding(22)
        }
    }

    private func directorySection(title: String, kind: String, items: [ScanDirectoryItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(CinemaTheme.cardTitle(14))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                Spacer()
                Button {
                    pickFolder(kind: kind)
                } label: {
                    Label("添加目录…", systemImage: "folder.badge.plus")
                }
                .buttonStyle(.borderedProminent)
                .tint(CinemaTheme.amber)
                .controlSize(.small)
            }

            if items.isEmpty {
                Text("尚未添加目录")
                    .font(CinemaTheme.caption(12))
                    .foregroundStyle(CinemaTheme.inkMuted)
            } else {
                VStack(spacing: 6) {
                    ForEach(items) { dir in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(dir.alias.isEmpty ? (dir.path as NSString).lastPathComponent : dir.alias)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(CinemaTheme.inkPrimary)
                                Text(dir.path)
                                    .font(CinemaTheme.caption(11.5))
                                    .foregroundStyle(CinemaTheme.inkSecondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                Task { await removeDirectory(id: dir.id, kind: kind) }
                            } label: {
                                Image(systemName: "trash")
                                    .foregroundStyle(CinemaTheme.inkMuted)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(10)
                        .background(CinemaTheme.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }
        }
        .padding(14)
        .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
    }

    // MARK: - 2. 播放 Tab

    private var playbackTab: some View {
        @Bindable var state = appState
        return Form {
            Section("默认播放器") {
                Picker("点击影片播放时", selection: $state.preferredPlayer) {
                    ForEach(PreferredPlayerMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .pickerStyle(.radioGroup)
                .onChange(of: state.preferredPlayer) { _, newValue in
                    let backendValue = newValue == .externalIINA ? "iina_controlled" : ""
                    Task { await patchSettings(["desktop_player": .string(backendValue)]) }
                }

                HStack {
                    Text("内置 libmpv 状态")
                    Spacer()
                    if MPVNativePlayerView.resolveLibraryPath() != nil {
                        Label("已就绪（arm64 原生硬件解码）", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(CinemaTheme.emerald)
                    } else {
                        Label("未检测到 libmpv（将回退 AVKit）", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(CinemaTheme.amberBright)
                    }
                }
                .font(.system(size: 12.5))
            }

            Section("续播规则") {
                Picker("再次打开影片时", selection: Binding(
                    get: { playbackResumeMode },
                    set: { val in
                        playbackResumeMode = val
                        Task { await patchSettings(["playback_resume_mode": .string(val)]) }
                    }
                )) {
                    Text("自动续播上次进度").tag("resume")
                    Text("未看完续播，已看完从头播放").tag("restart_watched")
                    Text("始终从头播放").tag("restart")
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }

    // MARK: - 3. AI Tab

    private var aiTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    Text("OpenAI 兼容接口")
                        .font(CinemaTheme.cardTitle(14))
                        .foregroundStyle(CinemaTheme.inkPrimary)

                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                        GridRow {
                            Text("Base URL").foregroundStyle(CinemaTheme.inkSecondary)
                            TextField("https://api.openai.com/v1", text: $aiBaseURL)
                                .textFieldStyle(.roundedBorder)
                        }
                        GridRow {
                            Text("API Key").foregroundStyle(CinemaTheme.inkSecondary)
                            HStack(spacing: 6) {
                                let keyBinding = Binding<String>(
                                    get: { aiAPIKey },
                                    set: { newVal in
                                        aiAPIKey = newVal
                                        aiAPIKeyDirty = true
                                    }
                                )
                                if revealAPIKey {
                                    TextField("sk-...", text: keyBinding).textFieldStyle(.roundedBorder)
                                } else {
                                    SecureField("sk-...", text: keyBinding).textFieldStyle(.roundedBorder)
                                }
                                Button {
                                    revealAPIKey.toggle()
                                } label: {
                                    Image(systemName: revealAPIKey ? "eye.slash" : "eye")
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                        GridRow {
                            Text("模型名称").foregroundStyle(CinemaTheme.inkSecondary)
                            TextField("例如 gpt-4.1-mini / gemini-2.5-flash", text: $aiModel)
                                .textFieldStyle(.roundedBorder)
                        }
                    }
                    .font(.system(size: 13))

                    HStack(spacing: 12) {
                        Button(isProbingAI ? "正在测试…" : "测试连接") {
                            Task { await probeAI() }
                        }
                        .buttonStyle(.bordered)
                        .disabled(isProbingAI)

                        if let probeResult {
                            HStack(spacing: 6) {
                                Image(systemName: probeResult.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                                    .foregroundStyle(probeResult.ok ? CinemaTheme.emerald : CinemaTheme.crimson)
                                Text(probeResult.message)
                                    .font(CinemaTheme.caption(12))
                                    .foregroundStyle(probeResult.ok ? CinemaTheme.emerald : CinemaTheme.crimson)
                                    .lineLimit(2)
                            }
                        }
                        Spacer()
                    }
                }
                .padding(16)
                .cinemaCard(cornerRadius: CinemaTheme.radiusMD)

                VStack(alignment: .leading, spacing: 12) {
                    Text("内容分析与标签偏好")
                        .font(CinemaTheme.cardTitle(14))
                        .foregroundStyle(CinemaTheme.inkPrimary)

                    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                        GridRow {
                            Text("AI 产物语言").foregroundStyle(CinemaTheme.inkSecondary)
                            Picker("", selection: $aiOutputLanguage) {
                                Text("简体中文").tag("zh-CN")
                                Text("繁體中文").tag("zh-TW")
                                Text("English").tag("en")
                                Text("日本語").tag("ja")
                                Text("한국어").tag("ko")
                            }
                            .labelsHidden()
                            .frame(width: 180)
                        }

                        GridRow {
                            Text("分析精度档位").foregroundStyle(CinemaTheme.inkSecondary)
                            Picker("", selection: $contentAnalysisTier) {
                                Text("省流（economy）").tag("economy")
                                Text("均衡（balanced）").tag("balanced")
                                Text("精细（detailed）").tag("detailed")
                            }
                            .labelsHidden()
                            .frame(width: 180)
                        }
                    }
                    .font(.system(size: 13))

                    Toggle("启用视频内容分析（人文观影导览）", isOn: $contentAnalysisEnabled)
                    Toggle("AI 打标允许建议新标签", isOn: $aiSuggestNewTags)
                }
                .padding(16)
                .cinemaCard(cornerRadius: CinemaTheme.radiusMD)

                HStack {
                    Spacer()
                    Button(isSaving ? "保存中…" : "保存 AI 设置") {
                        Task { await saveAISettings() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CinemaTheme.amber)
                    .disabled(isSaving)
                }
            }
            .padding(22)
        }
    }

    // MARK: - 4. 连接 Tab

    private var connectionTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // iOS Mobile Pairing & PIN
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("iOS 手机端配对")
                            .font(CinemaTheme.cardTitle(14))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                        Spacer()
                        Toggle("开启局域网访问", isOn: Binding(
                            get: { mobileAccessEnabled },
                            set: { val in
                                mobileAccessEnabled = val
                                Task { await updateMobileAccess(enabled: val) }
                            }
                        ))
                            .toggleStyle(.switch)
                    }

                    if let pairing = payload?.pairing, pairing.enabled {
                        HStack(alignment: .top, spacing: 18) {
                            if let qrImage = decodeOrGenerateQR(qrDataURL: pairing.qrCode, uri: pairing.pairingURI) {
                                Image(nsImage: qrImage)
                                    .interpolation(.none)
                                    .resizable()
                                    .frame(width: 124, height: 124)
                                    .padding(6)
                                    .background(Color.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }

                            VStack(alignment: .leading, spacing: 8) {
                                Text("地址：\(pairing.host.isEmpty ? "等待局域网 IP" : "\(pairing.host):\(pairing.port)")")
                                    .font(CinemaTheme.metadata(12.5))
                                    .foregroundStyle(CinemaTheme.inkPrimary)

                                if !pairing.pairingURI.isEmpty {
                                    Button("复制配对链接") {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(pairing.pairingURI, forType: .string)
                                        appState.showToast("已复制配对链接")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }

                                HStack(spacing: 8) {
                                    SecureField(pairing.pinSet ? "更新 PIN（至少 4 位）" : "设置访问 PIN（可选）", text: $newPIN)
                                        .textFieldStyle(.roundedBorder)
                                        .frame(width: 170)
                                    Button("设置 PIN") {
                                        Task { await updateMobileAccess(enabled: true, pin: newPIN) }
                                    }
                                    .disabled(newPIN.count < 4)
                                    .controlSize(.small)

                                    if pairing.pinSet {
                                        Button("清除 PIN") {
                                            Task { await updateMobileAccess(enabled: true, clearPIN: true) }
                                        }
                                        .controlSize(.small)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(16)
                .cinemaCard(cornerRadius: CinemaTheme.radiusMD)

                // Multi-Server Switcher
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("已保存服务器（本机 / 远程 Mac / fnOS）")
                            .font(CinemaTheme.cardTitle(14))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                        Spacer()
                        Button {
                            showAddRemoteSheet = true
                        } label: {
                            Label("添加远程服务器…", systemImage: "plus")
                        }
                        .controlSize(.small)
                    }

                    ForEach(appState.allProfiles) { profile in
                        let isActive = profile.id == appState.activeProfile.id
                        HStack {
                            Image(systemName: profile.isLocal ? "desktopcomputer" : "server.rack")
                                .foregroundStyle(isActive ? CinemaTheme.amberBright : CinemaTheme.inkSecondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(profile.name)
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(CinemaTheme.inkPrimary)
                                Text("\(profile.scheme)://\(profile.addressSummary)")
                                    .font(CinemaTheme.caption(11))
                                    .foregroundStyle(CinemaTheme.inkSecondary)
                            }
                            Spacer()
                            if isActive {
                                Text("当前连接")
                                    .font(CinemaTheme.caption(11))
                                    .foregroundStyle(CinemaTheme.emerald)
                            } else {
                                Button("切换") { appState.selectProfile(profile) }
                                    .controlSize(.small)
                            }
                            if !profile.isLocal {
                                Button(role: .destructive) {
                                    appState.removeRemoteProfile(id: profile.id)
                                } label: {
                                    Image(systemName: "trash").foregroundStyle(CinemaTheme.inkMuted)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(10)
                        .background(CinemaTheme.surfaceElevated)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                .padding(16)
                .cinemaCard(cornerRadius: CinemaTheme.radiusMD)

                if let settings = payload?.settings {
                    HStack {
                        Text("Jellyfin 兼容服务")
                            .font(CinemaTheme.cardTitle(13))
                        Spacer()
                        Text(settings.jellyfinEnabled ? "已开启（端口 \(settings.jellyfinPort)）" : "未开启")
                            .font(CinemaTheme.caption(12))
                            .foregroundStyle(settings.jellyfinEnabled ? CinemaTheme.emerald : CinemaTheme.inkMuted)
                    }
                    .padding(14)
                    .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
                }
            }
            .padding(22)
        }
    }

    // MARK: - 5. 数据 Tab

    private var dataTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("当前数据库后端")
                            .font(CinemaTheme.cardTitle(14))
                            .foregroundStyle(CinemaTheme.inkPrimary)
                        Text((payload?.database?.backend ?? "sqlite").uppercased())
                            .font(CinemaTheme.metadata(13))
                            .foregroundStyle(CinemaTheme.amberBright)
                    }
                    Spacer()
                    Button(isCreatingBackup ? "正在备份…" : "立即备份") {
                        Task { await createBackupNow() }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CinemaTheme.amber)
                    .disabled(isCreatingBackup)
                }
                .padding(16)
                .cinemaCard(cornerRadius: CinemaTheme.radiusMD)

                VStack(alignment: .leading, spacing: 10) {
                    Text("历史备份快照")
                        .font(CinemaTheme.cardTitle(14))
                        .foregroundStyle(CinemaTheme.inkPrimary)

                    let backups = payload?.database?.backups ?? []
                    if backups.isEmpty {
                        Text("暂无备份文件")
                            .font(CinemaTheme.caption(12))
                            .foregroundStyle(CinemaTheme.inkMuted)
                    } else {
                        ForEach(backups) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.name)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(CinemaTheme.inkPrimary)
                                    Text("\(item.formattedSize) · \(MediaFormatting.shortDate(item.createdAt))")
                                        .font(CinemaTheme.caption(11.5))
                                        .foregroundStyle(CinemaTheme.inkSecondary)
                                }
                                Spacer()
                                if !item.manifestError.isEmpty {
                                    Text("校验异常")
                                        .font(CinemaTheme.caption(11))
                                        .foregroundStyle(CinemaTheme.crimson)
                                } else {
                                    Text("完好")
                                        .font(CinemaTheme.caption(11))
                                        .foregroundStyle(CinemaTheme.emerald)
                                }
                            }
                            .padding(10)
                            .background(CinemaTheme.surfaceElevated)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                }
                .padding(16)
                .cinemaCard(cornerRadius: CinemaTheme.radiusMD)
            }
            .padding(22)
        }
    }

    // MARK: - Actions

    private func loadAll() async {
        isLoading = true
        defer { isLoading = false }
        if let fetched = try? await appState.api.fetchSettings() {
            applyPayload(fetched)
        }
        directories = try? await appState.api.fetchDirectories()
    }

    private func applyPayload(_ fetched: SettingsPayload) {
        payload = fetched
        let s = fetched.settings
        libraryWatchEnabled = s.libraryWatchEnabled
        autoScanOnStartup = s.autoScanOnStartup
        playbackResumeMode = s.playbackResumeMode.isEmpty ? "resume" : s.playbackResumeMode
        aiBaseURL = s.aiTaggingBaseURL
        aiAPIKey = s.aiTaggingAPIKey
        aiAPIKeyDirty = false
        aiModel = s.aiTaggingModel
        aiOutputLanguage = s.aiOutputLanguage.isEmpty ? "zh-CN" : s.aiOutputLanguage
        contentAnalysisTier = s.contentAnalysisQualityTier.isEmpty ? "balanced" : s.contentAnalysisQualityTier
        contentAnalysisEnabled = s.contentAnalysisEnabled
        aiSuggestNewTags = s.aiTaggingSuggestNewTags
        mobileAccessEnabled = fetched.pairing?.enabled ?? s.shortFeedEnabled
    }

    private func patchSettings(_ patch: [String: JSONValue]) async {
        do {
            let updated = try await appState.api.updateSettingsPatch(patch)
            applyPayload(updated)
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func saveAISettings() async {
        isSaving = true
        defer { isSaving = false }
        var patch: [String: JSONValue] = [
            "ai_tagging_base_url": .string(aiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)),
            "ai_tagging_model": .string(aiModel.trimmingCharacters(in: .whitespacesAndNewlines)),
            "ai_output_language": .string(aiOutputLanguage),
            "content_analysis_quality_tier": .string(contentAnalysisTier),
            "content_analysis_enabled": .bool(contentAnalysisEnabled),
            "ai_tagging_suggest_new_tags": .bool(aiSuggestNewTags),
        ]
        if aiAPIKeyDirty {
            patch["ai_tagging_api_key"] = .string(aiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        do {
            let updated = try await appState.api.updateSettingsPatch(patch)
            applyPayload(updated)
            appState.showToast("AI 设置已保存")
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func probeAI() async {
        isProbingAI = true
        defer { isProbingAI = false }
        do {
            probeResult = try await appState.api.probeAIConnection(
                slot: "vision",
                baseURL: aiBaseURL.trimmingCharacters(in: .whitespacesAndNewlines),
                apiKey: aiAPIKey.trimmingCharacters(in: .whitespacesAndNewlines),
                model: aiModel.trimmingCharacters(in: .whitespacesAndNewlines),
                checkVision: true
            )
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func pickFolder(kind: String) {
        if appState.activeProfile.isLocal {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.allowsMultipleSelection = false
            panel.prompt = "添加到片库"
            if panel.runModal() == .OK, let url = panel.url {
                Task { await addDirectory(kind: kind, path: url.path) }
            }
        } else {
            fsBrowserKind = kind
        }
    }

    private func addDirectory(kind: String, path: String) async {
        do {
            let updated = try await appState.api.addDirectory(kind: kind, path: path)
            directories = updated
            appState.showToast("已添加目录并开始扫描")
            appState.libraryRefreshToken += 1
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func removeDirectory(id: Int, kind: String) async {
        do {
            try await appState.api.deleteDirectory(id: id, kind: kind)
            directories = try? await appState.api.fetchDirectories()
            appState.showToast("已移除扫描目录")
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func updateMobileAccess(enabled: Bool, pin: String = "", clearPIN: Bool = false) async {
        do {
            let info = try await appState.api.updateMobileAccess(enabled: enabled, pin: pin, clearPIN: clearPIN)
            payload?.pairing = info
            mobileAccessEnabled = info.enabled
            if !pin.isEmpty || clearPIN {
                newPIN = ""
                appState.showToast(clearPIN ? "已清除访问 PIN" : "访问 PIN 已更新")
            }
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func createBackupNow() async {
        isCreatingBackup = true
        defer { isCreatingBackup = false }
        do {
            let resp = try await appState.api.createBackup()
            payload?.database?.backups = resp.backups
            appState.showToast("数据库备份创建成功")
        } catch {
            appState.showToast(error.localizedDescription, isError: true)
        }
    }

    private func decodeOrGenerateQR(qrDataURL: String, uri: String) -> NSImage? {
        if let comma = qrDataURL.firstIndex(of: ",") {
            let b64 = String(qrDataURL[qrDataURL.index(after: comma)...])
            if let data = Data(base64Encoded: b64), let img = NSImage(data: data) {
                return img
            }
        }
        guard !uri.isEmpty else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(uri.utf8)
        filter.correctionLevel = "M"
        guard let ciImage = filter.outputImage else { return nil }
        let scaled = ciImage.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let rep = NSCIImageRep(ciImage: scaled)
        let nsImage = NSImage(size: rep.size)
        nsImage.addRepresentation(rep)
        return nsImage
    }
}

// MARK: - Server-Side Remote Folder Picker (/api/ios/v1/fs/browse)

private struct RemoteFolderPickerSheet: View {
    let kind: String
    let onSelect: (String) -> Void

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var currentPath = ""
    @State private var parentPath = ""
    @State private var entries: [FSBrowseEntry] = []
    @State private var isLoading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("选择远程服务器\(kind == "image" ? "照片" : "视频")目录")
                    .font(CinemaTheme.sectionTitle(17))
                Spacer()
                if !parentPath.isEmpty {
                    Button("上一级") { Task { await load(path: parentPath) } }
                }
            }

            Text(currentPath.isEmpty ? "…" : currentPath)
                .font(CinemaTheme.metadata(12))
                .foregroundStyle(CinemaTheme.amberBright)
                .lineLimit(1)
                .truncationMode(.middle)

            List(entries) { entry in
                HStack {
                    Image(systemName: "folder.fill")
                        .foregroundStyle(CinemaTheme.amber)
                    Text(entry.name)
                    Spacer()
                }
                .contentShape(Rectangle())
                .onTapGesture { Task { await load(path: entry.path) } }
            }
            .frame(height: 280)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("选择当前目录") { onSelect(currentPath) }
                    .buttonStyle(.borderedProminent)
                    .tint(CinemaTheme.amber)
                    .disabled(currentPath.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 500)
        .background(CinemaTheme.surface)
        .task { await load(path: nil) }
    }

    private func load(path: String?) async {
        isLoading = true
        defer { isLoading = false }
        if let res = try? await appState.api.browseServerFilesystem(path: path) {
            currentPath = res.currentPath
            parentPath = res.parentPath
            entries = res.entries
        }
    }
}
