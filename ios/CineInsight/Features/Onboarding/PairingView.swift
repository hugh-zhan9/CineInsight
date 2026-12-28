import AVFoundation
import SwiftUI
import UIKit

/// Obsidian Dark Cinema onboarding & LAN TLS-pinned pairing screen.
struct PairingView: View {
    var isPresentedAsSheet: Bool = false

    @Environment(MacFleet.self) private var fleet
    @Environment(AppRouter.self) private var router
    @Environment(\.dismiss) private var dismiss

    enum PairingMode: String, CaseIterable, Identifiable {
        case scan = "扫码配对"
        case paste = "粘贴配对链接"
        case manual = "手动填写"

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .scan: return "qrcode.viewfinder"
            case .paste: return "link"
            case .manual: return "slider.horizontal.3"
            }
        }
    }

    @State private var mode: PairingMode = .scan
    @State private var pasteInput: String = ""
    @State private var hostInput: String = ""
    @State private var portInput: String = "18445"
    @State private var tokenInput: String = ""
    @State private var fingerprintInput: String = ""
    @State private var serverNameInput: String = "Mac 析微影策"

    @State private var isConnecting: Bool = false
    @State private var errorMessage: String?
    @State private var torchEnabled: Bool = false
    @State private var scannerPaused: Bool = false
    @State private var cameraPermission: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)

    var body: some View {
        ZStack {
            obsidianBackdrop

            ScrollView(showsIndicators: false) {
                VStack(spacing: 24) {
                    headerBar
                    emblemHero
                    modeSwitcher

                    if let errorMessage {
                        errorBanner(errorMessage)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    Group {
                        switch mode {
                        case .scan:
                            scannerSection
                        case .paste:
                            pasteSection
                        case .manual:
                            manualSection
                        }
                    }
                    .animation(.easeInOut(duration: 0.22), value: mode)

                    securityFootnote
                }
                .padding(.horizontal, 20)
                .padding(.top, isPresentedAsSheet ? 16 : 28)
                .padding(.bottom, 36)
            }

            if isConnecting {
                connectingOverlay
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            cameraPermission = AVCaptureDevice.authorizationStatus(for: .video)
            if let existing = fleet.currentPairing, hostInput.isEmpty {
                hostInput = existing.host
                portInput = String(existing.port)
                tokenInput = existing.token
                fingerprintInput = existing.fingerprint
                serverNameInput = existing.serverName
            }
        }
    }

    // MARK: - Backdrop & Header

    private var obsidianBackdrop: some View {
        ZStack {
            CinemaTheme.canvas.ignoresSafeArea()
            RadialGradient(
                colors: [
                    CinemaTheme.amber.opacity(0.16),
                    CinemaTheme.terracotta.opacity(0.06),
                    .clear
                ],
                center: .top,
                startRadius: 20,
                endRadius: 420
            )
            .ignoresSafeArea()
        }
    }

    @ViewBuilder
    private var headerBar: some View {
        if isPresentedAsSheet {
            HStack {
                Text("连接 Mac 放映厅")
                    .font(CinemaTheme.cardTitle(15))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                Spacer()
                Button("取消") {
                    dismiss()
                }
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(CinemaTheme.amber)
            }
        }
    }

    private var emblemHero: some View {
        VStack(spacing: 14) {
            UnifiedDockEmblemView(size: 78)

            VStack(spacing: 6) {
                Text("析微影策")
                    .font(CinemaTheme.heroTitle(34))
                    .foregroundStyle(CinemaTheme.inkPrimary)
                    .tracking(2)
            }
        }
        .padding(.top, 4)
    }

    private var modeSwitcher: some View {
        HStack(spacing: 6) {
            ForEach(PairingMode.allCases) { item in
                let isSelected = (mode == item)
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        errorMessage = nil
                        mode = item
                        scannerPaused = (item != .scan)
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: item.icon)
                            .font(.system(size: 12, weight: .semibold))
                        Text(item.rawValue)
                            .font(.system(size: 12.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(isSelected ? CinemaTheme.amber : Color.clear)
                    .foregroundStyle(isSelected ? CinemaTheme.canvas : CinemaTheme.inkSecondary)
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(CinemaTheme.surface)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(CinemaTheme.hairline, lineWidth: 1))
    }

    private func errorBanner(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 15))
                .foregroundStyle(CinemaTheme.crimson)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(CinemaTheme.inkPrimary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button {
                withAnimation { errorMessage = nil }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(CinemaTheme.inkSecondary)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(CinemaTheme.crimson.opacity(0.14))
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                .stroke(CinemaTheme.crimson.opacity(0.45), lineWidth: 1)
        )
    }

    // MARK: - QR Scanner Section

    private var scannerSection: some View {
        VStack(spacing: 16) {
            ZStack {
                if cameraPermission == .authorized || cameraPermission == .notDetermined {
                    QRScannerView(
                        isPaused: scannerPaused || isConnecting,
                        torchEnabled: torchEnabled,
                        onPermissionResolved: { status in
                            cameraPermission = status
                        },
                        onCodeScanned: { payload in
                            handleScannedCode(payload)
                        }
                    )
                    .frame(height: 310)
                    .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusLG, style: .continuous))

                    ScannerReticleOverlay()
                        .frame(height: 310)
                        .allowsHitTesting(false)

                    VStack {
                        HStack {
                            Spacer()
                            Button {
                                torchEnabled.toggle()
                            } label: {
                                Image(systemName: torchEnabled ? "flashlight.on.fill" : "flashlight.off.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(torchEnabled ? CinemaTheme.canvas : CinemaTheme.inkPrimary)
                                    .padding(10)
                                    .background(torchEnabled ? CinemaTheme.amber : CinemaTheme.canvas.opacity(0.72))
                                    .clipShape(Circle())
                                    .overlay(Circle().stroke(CinemaTheme.hairlineBright, lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .padding(12)
                        }
                        Spacer()
                    }
                    .frame(height: 310)
                } else {
                    cameraDeniedCard
                        .frame(height: 310)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: CinemaTheme.radiusLG, style: .continuous)
                    .stroke(CinemaTheme.hairlineBright, lineWidth: 1)
            )

            VStack(spacing: 6) {
                Text("扫描 Mac 端「设置 › 手机端浏览」二维码")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(CinemaTheme.inkSecondary)
                    .multilineTextAlignment(.center)
            }
        }
    }

    private var cameraDeniedCard: some View {
        VStack(spacing: 14) {
            Image(systemName: "camera.fill")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(CinemaTheme.amber)
            Text("需要相机权限以扫描配对二维码")
                .font(CinemaTheme.cardTitle(15))
                .foregroundStyle(CinemaTheme.inkPrimary)
            Text("请在系统设置中开启相机权限，或切换上方「粘贴配对链接」/「手动填写」。")
                .font(.system(size: 12.5))
                .foregroundStyle(CinemaTheme.inkSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                Text("前往系统设置")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(CinemaTheme.canvas)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(CinemaTheme.amber)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CinemaTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusLG, style: .continuous))
    }

    // MARK: - Paste Link Section

    private var pasteSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("配对链接 URI")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(CinemaTheme.inkSecondary)

            TextField("cineinsight-ios://pair?host=...&port=18445&token=...&fp=...", text: $pasteInput, axis: .vertical)
                .font(.system(size: 13, design: .monospaced))
                .foregroundStyle(CinemaTheme.inkPrimary)
                .lineLimit(3...6)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(14)
                .background(CinemaTheme.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: CinemaTheme.radiusMD, style: .continuous)
                        .stroke(CinemaTheme.hairlineBright, lineWidth: 1)
                )

            HStack(spacing: 10) {
                Button {
                    if let clip = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !clip.isEmpty {
                        pasteInput = clip
                        errorMessage = nil
                    } else {
                        errorMessage = "剪贴板为空，请先在 Mac 端复制配对链接"
                    }
                } label: {
                    Label("从剪贴板读取", systemImage: "doc.on.clipboard")
                        .font(.system(size: 13.5, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .cinemaPill(active: false)
                .buttonStyle(.plain)

                Button {
                    connectFromURI(pasteInput)
                } label: {
                    Label("立即连接", systemImage: "bolt.horizontal.fill")
                        .font(.system(size: 13.5, weight: .bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .cinemaPill(active: true)
                .buttonStyle(.plain)
                .disabled(pasteInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isConnecting)
            }
        }
        .padding(18)
        .cinemaCard(cornerRadius: CinemaTheme.radiusLG)
    }

    // MARK: - Manual Entry Section

    private var manualSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            manualField(title: "Mac 局域网 IP / 主机名", placeholder: "例如 192.168.1.88", text: $hostInput, keyboard: .URL)
            HStack(spacing: 12) {
                manualField(title: "HTTPS 端口", placeholder: "18445", text: $portInput, keyboard: .numberPad)
                    .frame(width: 112)
                manualField(title: "放映厅名称", placeholder: "Mac 析微影策", text: $serverNameInput, keyboard: .default)
            }
            manualField(title: "配对令牌（64 位十六进制）", placeholder: "64 位 hex token", text: $tokenInput, keyboard: .asciiCapable)
            manualField(title: "TLS 证书 SHA-256 指纹（64 位十六进制）", placeholder: "64 位 SHA-256 fingerprint", text: $fingerprintInput, keyboard: .asciiCapable)

            Button {
                connectManually()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "lock.shield.fill")
                    Text("校验证书并连接")
                        .fontWeight(.bold)
                }
                .font(.system(size: 15))
                .foregroundStyle(CinemaTheme.canvas)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(CinemaTheme.amberGradient)
                .clipShape(Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
            .disabled(isConnecting)
        }
        .padding(18)
        .cinemaCard(cornerRadius: CinemaTheme.radiusLG)
    }

    private func manualField(
        title: String,
        placeholder: String,
        text: Binding<String>,
        keyboard: UIKeyboardType
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(CinemaTheme.inkSecondary)
            TextField(placeholder, text: text)
                .font(.system(size: 13.5, design: keyboard == .default ? .default : .monospaced))
                .foregroundStyle(CinemaTheme.inkPrimary)
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .background(CinemaTheme.surfaceElevated)
                .clipShape(RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: CinemaTheme.radiusSM + 2, style: .continuous)
                        .stroke(CinemaTheme.hairline, lineWidth: 1)
                )
        }
    }

    private var securityFootnote: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.shield.fill")
                .font(.system(size: 13))
                .foregroundStyle(CinemaTheme.emerald)
            Text("局域网固定证书加密 · 凭证仅存本机钥匙串")
                .font(.system(size: 11.5))
                .foregroundStyle(CinemaTheme.inkMuted)
        }
        .padding(.horizontal, 6)
    }

    private var connectingOverlay: some View {
        ZStack {
            CinemaTheme.canvas.opacity(0.76).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView()
                    .tint(CinemaTheme.amber)
                    .scaleEffect(1.15)
                Text("正在验证证书指纹并握手…")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(CinemaTheme.inkPrimary)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .cinemaCard(cornerRadius: CinemaTheme.radiusLG, elevated: true)
        }
    }

    // MARK: - Actions

    private func handleScannedCode(_ code: String) {
        guard !isConnecting, !scannerPaused else { return }
        scannerPaused = true
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        connectFromURI(code)
    }

    private func connectFromURI(_ rawURI: String) {
        errorMessage = nil
        do {
            let config = try PairingConfig.parse(uri: rawURI)
            Task {
                await performHandshake(with: config)
            }
        } catch {
            scannerPaused = false
            errorMessage = error.localizedDescription
        }
    }

    private func connectManually() {
        errorMessage = nil
        let host = hostInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard PairingConfig.isValidHost(host) else {
            errorMessage = PairingConfigError.invalidHost.errorDescription
            return
        }
        guard let port = Int(portInput.trimmingCharacters(in: .whitespacesAndNewlines)),
              (1...65535).contains(port) else {
            errorMessage = PairingConfigError.invalidPort.errorDescription
            return
        }
        let token = tokenInput.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard PairingConfig.isValidHex64(token) else {
            errorMessage = PairingConfigError.invalidToken.errorDescription
            return
        }
        let fp = fingerprintInput
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ":", with: "")
            .lowercased()
        guard PairingConfig.isValidHex64(fp) else {
            errorMessage = PairingConfigError.invalidFingerprint.errorDescription
            return
        }
        let rawName = serverNameInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let config = PairingConfig(
            host: host,
            port: port,
            token: token,
            fingerprint: fp,
            serverName: rawName.isEmpty ? "Mac 析微影策" : rawName
        )
        Task {
            await performHandshake(with: config)
        }
    }

    @MainActor
    private func performHandshake(with config: PairingConfig) async {
        isConnecting = true
        defer { isConnecting = false }

        let previousMacID = fleet.currentMacID
        do {
            _ = try await fleet.pairAndActivate(config)
            router.libraryRefreshToken += 1
            router.showMacSwitcherSheet = false
            let toastText: String
            if previousMacID == config.macID {
                toastText = "已重新配对 \(config.serverName)"
            } else if isPresentedAsSheet {
                toastText = "已添加并切换到 \(config.serverName)"
            } else {
                toastText = "已连接 \(config.serverName)"
            }
            router.showToast(toastText)
            if isPresentedAsSheet {
                dismiss()
            }
        } catch {
            scannerPaused = false
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Glowing Scanner Reticle

private struct ScannerReticleOverlay: View {
    @State private var scanProgress: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let boxSize = min(geo.size.width, geo.size.height) * 0.66
            let originX = (geo.size.width - boxSize) / 2
            let originY = (geo.size.height - boxSize) / 2

            ZStack {
                // Dark surround vignette
                Color.black.opacity(0.45)
                    .mask(
                        Rectangle()
                            .overlay(
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .frame(width: boxSize, height: boxSize)
                                    .blendMode(.destinationOut)
                            )
                            .compositingGroup()
                    )

                // Subtle scan line inside box
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [.clear, CinemaTheme.amberBright.opacity(0.85), .clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(width: boxSize - 24, height: 2)
                    .shadow(color: CinemaTheme.amber.opacity(0.8), radius: 6)
                    .position(
                        x: geo.size.width / 2,
                        y: originY + 14 + (boxSize - 28) * scanProgress
                    )

                // Glowing amber corner brackets
                CornerBracketsShape(cornerLength: 26, radius: 14)
                    .stroke(CinemaTheme.amberBright, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .frame(width: boxSize, height: boxSize)
                    .shadow(color: CinemaTheme.amber.opacity(0.7), radius: 8)
                    .position(x: originX + boxSize / 2, y: originY + boxSize / 2)
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 2.1).repeatForever(autoreverses: true)) {
                scanProgress = 1
            }
        }
    }
}

private struct CornerBracketsShape: Shape {
    let cornerLength: CGFloat
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let l = cornerLength
        let r = radius

        // Top-left
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + l))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        path.addQuadCurve(to: CGPoint(x: rect.minX + r, y: rect.minY), control: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX + l, y: rect.minY))

        // Top-right
        path.move(to: CGPoint(x: rect.maxX - l, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r), control: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + l))

        // Bottom-right
        path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - l))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r))
        path.addQuadCurve(to: CGPoint(x: rect.maxX - r, y: rect.maxY), control: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX - l, y: rect.maxY))

        // Bottom-left
        path.move(to: CGPoint(x: rect.minX + l, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + r, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r), control: CGPoint(x: rect.minX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - l))

        return path
    }
}

// MARK: - Live AVCaptureSession QR Scanner

struct QRScannerView: UIViewControllerRepresentable {
    var isPaused: Bool
    var torchEnabled: Bool
    var onPermissionResolved: (AVAuthorizationStatus) -> Void
    var onCodeScanned: (String) -> Void

    func makeUIViewController(context: Context) -> QRScannerViewController {
        let vc = QRScannerViewController()
        vc.onPermissionResolved = onPermissionResolved
        vc.onCodeScanned = onCodeScanned
        return vc
    }

    func updateUIViewController(_ uiViewController: QRScannerViewController, context: Context) {
        uiViewController.onPermissionResolved = onPermissionResolved
        uiViewController.onCodeScanned = onCodeScanned
        uiViewController.setPaused(isPaused)
        uiViewController.setTorch(torchEnabled)
    }
}

final class QRScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onPermissionResolved: ((AVAuthorizationStatus) -> Void)?
    var onCodeScanned: ((String) -> Void)?

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.cineinsight.ios.qrscanner")
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var isConfigured = false
    private var isPaused = false
    private var lastPayload: String?
    private var lastScanAt: Date = .distantPast

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.05, green: 0.05, blue: 0.06, alpha: 1)

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        previewLayer = layer

        requestPermissionAndSetup()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updateRunningState()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        sessionQueue.async { [session] in
            if session.isRunning {
                session.stopRunning()
            }
        }
    }

    func setPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        isPaused = paused
        if !paused {
            lastPayload = nil
        }
        updateRunningState()
    }

    func setTorch(_ enabled: Bool) {
        sessionQueue.async {
            guard let device = AVCaptureDevice.default(for: .video), device.hasTorch else { return }
            do {
                try device.lockForConfiguration()
                device.torchMode = enabled ? .on : .off
                device.unlockForConfiguration()
            } catch {
                // Ignore torch failure on unsupported hardware.
            }
        }
    }

    private func requestPermissionAndSetup() {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        switch status {
        case .authorized:
            DispatchQueue.main.async { self.onPermissionResolved?(.authorized) }
            configureSessionIfNeeded()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                let resolved: AVAuthorizationStatus = granted ? .authorized : .denied
                DispatchQueue.main.async {
                    self?.onPermissionResolved?(resolved)
                }
                if granted {
                    self?.configureSessionIfNeeded()
                }
            }
        default:
            DispatchQueue.main.async { self.onPermissionResolved?(status) }
        }
    }

    private func configureSessionIfNeeded() {
        sessionQueue.async { [weak self] in
            guard let self, !self.isConfigured else { return }
            guard let videoDevice = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: videoDevice),
                  self.session.canAddInput(input)
            else {
                return
            }

            self.session.beginConfiguration()
            self.session.addInput(input)

            let metadataOutput = AVCaptureMetadataOutput()
            if self.session.canAddOutput(metadataOutput) {
                self.session.addOutput(metadataOutput)
                metadataOutput.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
                if metadataOutput.availableMetadataObjectTypes.contains(.qr) {
                    metadataOutput.metadataObjectTypes = [.qr]
                }
            }
            self.session.commitConfiguration()
            self.isConfigured = true
            self.updateRunningStateLocked()
        }
    }

    private func updateRunningState() {
        sessionQueue.async { [weak self] in
            self?.updateRunningStateLocked()
        }
    }

    private func updateRunningStateLocked() {
        guard isConfigured else { return }
        if isPaused {
            if session.isRunning {
                session.stopRunning()
            }
        } else if !session.isRunning {
            session.startRunning()
        }
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard !isPaused else { return }
        guard let object = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let value = object.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty
        else {
            return
        }

        let now = Date()
        if lastPayload == value && now.timeIntervalSince(lastScanAt) < 1.8 {
            return
        }
        lastPayload = value
        lastScanAt = now
        onCodeScanned?(value)
    }
}

/// Renders the exact unified macOS Dock icon (deep-teal squircle + white rounded | > + glowing cyan dot).
struct UnifiedDockEmblemView: View {
    var size: CGFloat = 78

    var body: some View {
        Canvas { ctx, canvasSize in
            let w = canvasSize.width
            let s = w / 1024.0
            let corner = 224.0 * s
            let bgRect = CGRect(origin: .zero, size: canvasSize)
            let bgPath = Path(roundedRect: bgRect, cornerRadius: corner, style: .continuous)

            ctx.fill(
                bgPath,
                with: .linearGradient(
                    Gradient(colors: [
                        Color(red: 15.0 / 255.0, green: 23.0 / 255.0, blue: 42.0 / 255.0),
                        Color(red: 13.0 / 255.0, green: 148.0 / 255.0, blue: 136.0 / 255.0),
                    ]),
                    startPoint: .zero,
                    endPoint: CGPoint(x: w, y: w)
                )
            )

            // Subtle top glass sheen
            var sheen = Path()
            sheen.move(to: CGPoint(x: 220 * s, y: 50 * s))
            sheen.addQuadCurve(to: CGPoint(x: 804 * s, y: 50 * s), control: CGPoint(x: 512 * s, y: 30 * s))
            sheen.addQuadCurve(to: CGPoint(x: 974 * s, y: 220 * s), control: CGPoint(x: 974 * s, y: 50 * s))
            sheen.addLine(to: CGPoint(x: 974 * s, y: 350 * s))
            sheen.addQuadCurve(to: CGPoint(x: 50 * s, y: 350 * s), control: CGPoint(x: 512 * s, y: 400 * s))
            sheen.addLine(to: CGPoint(x: 50 * s, y: 220 * s))
            sheen.addQuadCurve(to: CGPoint(x: 220 * s, y: 50 * s), control: CGPoint(x: 50 * s, y: 50 * s))
            ctx.fill(sheen, with: .color(.white.opacity(0.06)))

            let strokeStyle = StrokeStyle(lineWidth: 60 * s, lineCap: .round, lineJoin: .round)
            var glyph = Path()
            glyph.move(to: CGPoint(x: 380 * s, y: 312 * s))
            glyph.addLine(to: CGPoint(x: 700 * s, y: 512 * s))
            glyph.addLine(to: CGPoint(x: 380 * s, y: 712 * s))
            glyph.move(to: CGPoint(x: 350 * s, y: 412 * s))
            glyph.addLine(to: CGPoint(x: 350 * s, y: 612 * s))
            ctx.stroke(glyph, with: .color(.white.opacity(0.93)), style: strokeStyle)

            let dotCenter = CGPoint(x: 460 * s, y: 512 * s)
            let glowR = 45 * s
            let glowRect = CGRect(x: dotCenter.x - glowR, y: dotCenter.y - glowR, width: glowR * 2, height: glowR * 2)
            ctx.fill(
                Path(ellipseIn: glowRect),
                with: .radialGradient(
                    Gradient(colors: [
                        Color(red: 45.0 / 255.0, green: 212.0 / 255.0, blue: 191.0 / 255.0).opacity(0.85),
                        Color(red: 45.0 / 255.0, green: 212.0 / 255.0, blue: 191.0 / 255.0).opacity(0.0),
                    ]),
                    center: dotCenter,
                    startRadius: 0,
                    endRadius: glowR
                )
            )

            let coreR = 15 * s
            let coreRect = CGRect(x: dotCenter.x - coreR, y: dotCenter.y - coreR, width: coreR * 2, height: coreR * 2)
            ctx.fill(
                Path(ellipseIn: coreRect),
                with: .color(Color(red: 94.0 / 255.0, green: 234.0 / 255.0, blue: 212.0 / 255.0))
            )
        }
        .frame(width: size, height: size)
        .shadow(color: Color(red: 13.0 / 255.0, green: 148.0 / 255.0, blue: 136.0 / 255.0).opacity(0.28), radius: 18, y: 8)
    }
}
