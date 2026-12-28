import Foundation
import Observation

enum DaemonState: Equatable, Sendable {
    case idle
    case checking
    case starting
    case runningManaged(pid: Int32)
    case runningExternal
    case binaryMissing
    case failed(String)

    var isHealthy: Bool {
        switch self {
        case .runningManaged, .runningExternal: return true
        default: return false
        }
    }

    var label: String {
        switch self {
        case .idle: return "未启动"
        case .checking: return "正在检测本机引擎…"
        case .starting: return "正在启动本机引擎…"
        case .runningManaged: return "本机引擎运行中"
        case .runningExternal: return "已连接本机引擎"
        case .binaryMissing: return "未找到 cineinsightd"
        case .failed(let msg): return "引擎异常：\(msg)"
        }
    }
}

/// Manages the lifecycle of the bundled local `cineinsightd` process on `127.0.0.1:18090`.
/// Keeps running while windows are closed (MenuBarExtra 24/7 mode) and cleanly terminates
/// ONLY the process spawned by this app upon explicit Quit (`退出析微影策`).
@MainActor
@Observable
final class DaemonSupervisor {
    static let shared = DaemonSupervisor()

    private(set) var state: DaemonState = .idle
    private(set) var resolvedBinaryPath: String?
    private(set) var lastLogLine: String = ""

    @ObservationIgnored private var managedProcess: Process?
    @ObservationIgnored private var logFileHandle: FileHandle?
    @ObservationIgnored private var isTerminatingIntentionally = false

    private let listenAddr = "127.0.0.1:18090"
    private let pingURL = URL(string: "http://127.0.0.1:18090/api/ios/v1/ping")!

    private init() {}

    func ensureRunning() async -> Bool {
        state = .checking
        if await probePing(timeout: 1.5) {
            if let proc = managedProcess, proc.isRunning {
                state = .runningManaged(pid: proc.processIdentifier)
            } else {
                state = .runningExternal
            }
            return true
        }

        // Clean up any dead managed process handle before respawning.
        if let proc = managedProcess, !proc.isRunning {
            managedProcess = nil
        }

        guard let binaryPath = locateDaemonBinary() else {
            state = .binaryMissing
            return false
        }
        resolvedBinaryPath = binaryPath
        return await spawnAndWait(binaryPath: binaryPath)
    }

    func restartManagedDaemon() async -> Bool {
        terminateManagedDaemonSynchronously()
        try? await Task.sleep(for: .milliseconds(300))
        return await ensureRunning()
    }

    /// Synchronously stops the child `cineinsightd` if and only if we spawned it.
    nonisolated func terminateManagedDaemonSynchronously() {
        let block = {
            MainActor.assumeIsolated {
                self.stopManagedProcessNow()
            }
        }
        if Thread.isMainThread {
            block()
        } else {
            DispatchQueue.main.sync(execute: block)
        }
    }

    private func stopManagedProcessNow() {
        isTerminatingIntentionally = true
        defer { isTerminatingIntentionally = false }

        guard let proc = managedProcess else { return }
        managedProcess = nil

        if proc.isRunning {
            proc.terminate() // SIGTERM for graceful Go shutdown + database.Close()
            let deadline = Date().addingTimeInterval(3.0)
            while proc.isRunning && Date() < deadline {
                usleep(50_000)
            }
            if proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
            }
        }
        try? logFileHandle?.close()
        logFileHandle = nil
        state = .idle
    }

    private func spawnAndWait(binaryPath: String) async -> Bool {
        state = .starting
        isTerminatingIntentionally = false

        let process = Process()
        process.executableURL = URL(fileURLWithPath: binaryPath)
        process.arguments = ["--listen", listenAddr]

        var env = ProcessInfo.processInfo.environment
        if let resourceURL = Bundle.main.resourceURL {
            let nativePlayback = resourceURL.appendingPathComponent("native-playback").path
            if FileManager.default.fileExists(atPath: nativePlayback) {
                env["CINEINSIGHT_NATIVE_RUNTIME_DIR"] = nativePlayback
            }
        }
        process.environment = env

        let logHandle = openDaemonLogHandle()
        logFileHandle = logHandle
        if let logHandle {
            process.standardOutput = logHandle
            process.standardError = logHandle
        } else {
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
        }

        process.terminationHandler = { [weak self] terminated in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.managedProcess === terminated {
                    self.managedProcess = nil
                }
                if !self.isTerminatingIntentionally {
                    self.state = .failed("进程已退出（code \(terminated.terminationStatus)）")
                }
            }
        }

        do {
            try process.run()
            managedProcess = process
        } catch {
            state = .failed(error.localizedDescription)
            return false
        }

        // Poll /api/ios/v1/ping every 250ms for up to 8 seconds.
        let maxAttempts = 32
        for _ in 0..<maxAttempts {
            if !process.isRunning {
                state = .failed("启动后立即退出（code \(process.terminationStatus)）")
                return false
            }
            if await probePing(timeout: 0.8) {
                state = .runningManaged(pid: process.processIdentifier)
                return true
            }
            try? await Task.sleep(for: .milliseconds(250))
        }

        state = .failed("等待本机引擎响应超时（8 秒）")
        return false
    }

    private func probePing(timeout: TimeInterval) async -> Bool {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = timeout
        cfg.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: cfg)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: pingURL)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (_, resp) = try await session.data(for: request)
            guard let http = resp as? HTTPURLResponse else { return false }
            return (200...299).contains(http.statusCode)
        } catch {
            return false
        }
    }

    func locateDaemonBinary() -> String? {
        let fm = FileManager.default
        var candidates: [String] = []

        if let execDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            candidates.append(execDir.appendingPathComponent("cineinsightd").path)
        }
        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("cineinsightd").path)
        }
        if let envPath = ProcessInfo.processInfo.environment["CINEINSIGHTD_PATH"], !envPath.isEmpty {
            candidates.append(envPath)
        }
        candidates.append("/Users/zhangyukun/project/CineInsight/build/bin/cineinsightd")
        let cwd = fm.currentDirectoryPath
        if !cwd.isEmpty {
            candidates.append((cwd as NSString).appendingPathComponent("build/bin/cineinsightd"))
            candidates.append((cwd as NSString).appendingPathComponent("cineinsightd"))
        }
        candidates.append("/opt/homebrew/bin/cineinsightd")
        candidates.append("/usr/local/bin/cineinsightd")

        for path in candidates where fm.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    private func openDaemonLogHandle() -> FileHandle? {
        let fm = FileManager.default
        let logDir = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/CineInsight", isDirectory: true)
        try? fm.createDirectory(at: logDir, withIntermediateDirectories: true)
        let logURL = logDir.appendingPathComponent("cineinsightd.log")
        if !fm.fileExists(atPath: logURL.path) {
            fm.createFile(atPath: logURL.path, contents: nil)
        }
        guard let handle = try? FileHandle(forWritingTo: logURL) else { return nil }
        _ = try? handle.seekToEnd()
        return handle
    }
}
