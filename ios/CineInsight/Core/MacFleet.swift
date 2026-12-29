import Foundation
import Network
import Observation
import UIKit

/// Feature flag for merged-view settings; when false, settings are hidden and mode is forced to `.single`.
public enum MergedViewFeature {
    public static let isEnabled: Bool = true
}

public struct MacStatusIssue: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case pinRequired
        case unreachable
    }

    public let macID: String
    public let macName: String
    public let kind: Kind
    public let detail: String?

    public var id: String { macID }

    public var message: String {
        switch kind {
        case .pinRequired:
            return "\(macName) 需要输入 PIN"
        case .unreachable:
            return "\(macName) 暂时连不上，少了它的内容"
        }
    }
}

/// Owns the per-Mac `APIClient`, `LocalMediaProxy`, and `SSEService` lifecycle.
@MainActor
@Observable
public final class MacSession {
    public let macID: String
    public let api: APIClient
    public let proxy: LocalMediaProxy
    public let sse: SSEService

    public private(set) var isActive: Bool = false
    public private(set) var isInvalidated: Bool = false

    public init(
        pairing: PairingConfig,
        keychain: KeychainStore = .shared,
        initialSessionToken: String? = nil,
        onPairingUpdated: ((PairingConfig) -> Void)? = nil
    ) {
        self.macID = pairing.macID
        let apiClient = APIClient(
            pairing: pairing,
            keychain: keychain,
            initialSessionToken: initialSessionToken,
            onPairingUpdated: onPairingUpdated
        )
        self.api = apiClient
        self.proxy = LocalMediaProxy(apiClient: apiClient)
        self.sse = SSEService(apiClient: apiClient)
    }

    public func activate(probeConnection: Bool) {
        guard !isInvalidated, !isActive else { return }
        isActive = true
        proxy.start()
        sse.start()
        if probeConnection {
            api.probeConnection()
        }
    }

    public func deactivate() {
        guard isActive else { return }
        isActive = false
        sse.stop()
        proxy.stop()
        api.cancelBackgroundTasks()
    }

    public func invalidate(removeDiskCache: Bool) {
        guard !isInvalidated else { return }
        isInvalidated = true
        isActive = false
        sse.invalidate()
        proxy.invalidate(removeDiskCache: removeDiskCache)
        api.invalidate(removeDiskCache: removeDiskCache)
    }

    public func handleWillEnterForeground() {
        guard isActive, !isInvalidated else { return }
        proxy.ensureListeningIfActive()
        handleNetworkSatisfied()
    }

    public func handleNetworkSatisfied() {
        guard isActive, !isInvalidated else { return }
        Task { @MainActor [weak self] in
            guard let self, self.isActive, !self.isInvalidated else { return }
            let previousHost = self.api.activeHost
            let previousPort = self.api.pairing.port
            if await self.api.reselectHost(),
               self.api.activeHost != previousHost || self.api.pairing.port != previousPort || !self.sse.isConnected {
                self.sse.reconnect()
            }
        }
    }
}

/// App-level coordinator managing all paired Macs, view mode, main Mac selection, and per-Mac sessions.
@MainActor
@Observable
public final class MacFleet {
    public static let shared = MacFleet()

    public private(set) var pairedMacs: [PairingConfig] = []
    public private(set) var currentMacID: String?
    public private(set) var mainMacID: String?
    public private(set) var storedMode: ViewMode = .single
    public private(set) var sessions: [String: MacSession] = [:]
    public private(set) var dismissedStatusIssues: [String: MacStatusIssue.Kind] = [:]

    public static let currentMacIDKey = "com.cineinsight.ios.currentMacID"
    public static let viewModeKey = "com.cineinsight.ios.viewMode"
    public static let mainMacIDKey = "com.cineinsight.ios.mainMacID"

    @ObservationIgnored private let keychain: KeychainStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var macList = PairedMacList()
    @ObservationIgnored private weak var boundRouter: AppRouter?
    @ObservationIgnored private var hasStartedMonitoring: Bool = false
    @ObservationIgnored private let pathMonitor = NWPathMonitor()
    @ObservationIgnored private let pathMonitorQueue = DispatchQueue(label: "com.cineinsight.ios.fleet.pathmonitor")
    @ObservationIgnored private var failoverGeneration: UInt64 = 0
    @ObservationIgnored private var lastPathStatus: NWPath.Status?
    @ObservationIgnored private var lastInterfaceTypes: Set<NWInterface.InterfaceType> = []
    @ObservationIgnored private var lastGateways: Set<String> = []
    @ObservationIgnored private var lastInterfaceNames: Set<String> = []
    @ObservationIgnored private nonisolated(unsafe) var foregroundObserver: NSObjectProtocol?

    public var mode: ViewMode {
        MergedViewFeature.isEnabled ? storedMode : .single
    }

    public var currentSession: MacSession? {
        guard let currentMacID else { return nil }
        return sessions[currentMacID]
    }

    public var currentPairing: PairingConfig? {
        guard let currentMacID else { return nil }
        return pairedMacs.first { $0.macID == currentMacID }
    }

    public var mainSession: MacSession? {
        guard let mainMacID else { return nil }
        return sessions[mainMacID]
    }

    public var activeSessions: [MacSession] {
        let activeIDs = PairedMacList.activeSessionMacIDs(
            mode: mode,
            currentMacID: currentMacID,
            allMacIDs: pairedMacs.map(\.macID)
        )
        return pairedMacs.compactMap { config in
            activeIDs.contains(config.macID) ? sessions[config.macID] : nil
        }
    }

    public var queryableActiveSessions: [MacSession] {
        let active = activeSessions
        let available = active.filter { !$0.api.isUnavailableForQueries }
        return available.isEmpty ? active : available
    }

    public var onlineActiveSessions: [MacSession] {
        activeSessions.filter { !$0.api.isInvalidated && $0.api.isConnected && !$0.api.pinRequired }
    }

    public var isMainMacUnavailable: Bool {
        guard let main = mainSession else { return true }
        return main.api.isUnavailableForQueries
    }

    public var availableMainMacCandidates: [PairingConfig] {
        pairedMacs.filter { mac in
            mac.macID != mainMacID && sessions[mac.macID].map {
                !$0.api.isInvalidated && $0.api.isConnected && !$0.api.pinRequired
            } == true
        }
    }

    public var totalActiveTaskCount: Int {
        activeSessions.reduce(0) { $0 + $1.api.activeTaskCount }
    }

    public var mergedStatusIssues: [MacStatusIssue] {
        guard mode == .merged else { return [] }
        var result: [MacStatusIssue] = []
        for config in pairedMacs {
            guard let session = sessions[config.macID] else { continue }
            let name = config.serverName.isEmpty ? "析微影策服务器" : config.serverName
            if session.api.pinRequired {
                result.append(MacStatusIssue(macID: config.macID, macName: name, kind: .pinRequired, detail: nil))
            } else if !session.api.isConnected && session.api.lastError != nil {
                result.append(MacStatusIssue(macID: config.macID, macName: name, kind: .unreachable, detail: session.api.lastError))
            }
        }
        return result
    }

    public var visibleMergedStatusIssues: [MacStatusIssue] {
        mergedStatusIssues.filter { dismissedStatusIssues[$0.macID] != $0.kind }
    }

    public func dismissStatusIssue(macID: String, kind: MacStatusIssue.Kind) {
        dismissedStatusIssues[macID] = kind
    }

    public func pruneDismissedStatusIssues() {
        let currentByID = Dictionary(uniqueKeysWithValues: mergedStatusIssues.map { ($0.macID, $0.kind) })
        let pruned = dismissedStatusIssues.filter { currentByID[$0.key] == $0.value }
        if pruned != dismissedStatusIssues {
            dismissedStatusIssues = pruned
        }
    }

    public init(keychain: KeychainStore = .shared, defaults: UserDefaults = .standard) {
        self.keychain = keychain
        self.defaults = defaults

        if let rawMode = defaults.string(forKey: Self.viewModeKey),
           let parsedMode = ViewMode(rawValue: rawMode) {
            self.storedMode = parsedMode
        } else {
            self.storedMode = .single
        }

        let fallbackLegacy = migrateLegacyStorageIfNeeded()
        var initialTokens: [String: String] = [:]

        if let fallback = fallbackLegacy {
            self.macList = PairedMacList(
                items: [fallback.pairing],
                currentMacID: fallback.pairing.macID,
                mainMacID: fallback.pairing.macID
            )
            if let token = fallback.sessionToken {
                initialTokens[fallback.pairing.macID] = token
            }
        } else {
            let loadedItems = keychain.loadPairings() ?? []
            let savedCurrentID = defaults.string(forKey: Self.currentMacIDKey)
            let savedMainID = defaults.string(forKey: Self.mainMacIDKey)
            self.macList = PairedMacList(
                items: loadedItems,
                currentMacID: savedCurrentID,
                mainMacID: savedMainID
            )
            if macList.currentMacID != savedCurrentID {
                persistCurrentMacID(macList.currentMacID)
            }
            if macList.mainMacID != savedMainID {
                persistMainMacID(macList.mainMacID)
            }
        }

        for config in macList.items {
            let session = makeSession(for: config, initialSessionToken: initialTokens[config.macID])
            sessions[config.macID] = session
        }
        syncFromMacList()
    }

    deinit {
        pathMonitor.cancel()
        if let observer = foregroundObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Queries

    public func session(for macID: String) -> MacSession? {
        sessions[macID]
    }

    public func displayName(for macID: String) -> String? {
        guard let config = pairedMacs.first(where: { $0.macID == macID }) else { return nil }
        return config.serverName.isEmpty ? "服务器" : config.serverName
    }

    // MARK: - App Lifecycle & SSE Wiring

    internal func bindRouter(_ router: AppRouter) {
        boundRouter = router
        for session in sessions.values {
            attachSSEHandler(to: session)
        }
    }

    public func activateOnLaunch() {
        startMonitoringIfNeeded()
        syncSessionActivations(probeNewlyActivated: true)
        scheduleSingleModeFailoverCheck()
    }

    // MARK: - Mode, Main Mac & Switching

    public func setMode(_ newMode: ViewMode) {
        guard storedMode != newMode else { return }
        storedMode = newMode
        dismissedStatusIssues.removeAll()
        defaults.set(newMode.rawValue, forKey: Self.viewModeKey)
        syncSessionActivations(probeNewlyActivated: true)
    }

    public func setMainMac(_ macID: String) {
        guard macList.setMainMac(macID) else { return }
        persistMainMacID(macList.mainMacID)
        mainMacID = macList.mainMacID
    }

    public func switchToMac(_ macID: String, probeNewlyActivated: Bool = true) {
        guard currentMacID != macID, macList.select(macID) else { return }
        persistCurrentMacID(macList.currentMacID)
        currentMacID = macList.currentMacID
        syncSessionActivations(probeNewlyActivated: probeNewlyActivated)
    }

    @discardableResult
    public func pairAndActivate(_ config: PairingConfig) async throws -> PingResponse {
        // 1. Validate connectivity & TLS pinning before mutating any shared state.
        let (response, elapsedMs) = try await APIClient.probePing(for: config)

        let resolvedConfig = config.mergingPingResponse(response, activeHost: config.host).config

        // 2. Persist updated list to Keychain before committing in-memory state.
        var nextList = macList
        nextList.upsertAndSelect(resolvedConfig)
        try keychain.savePairings(nextList.items)

        // 3. Commit shared state and replace any existing session for this Mac.
        keychain.clearSessionToken(macID: resolvedConfig.macID)
        macList = nextList
        persistCurrentMacID(macList.currentMacID)
        persistMainMacID(macList.mainMacID)

        if let oldSession = sessions.removeValue(forKey: resolvedConfig.macID) {
            oldSession.invalidate(removeDiskCache: false)
        }

        // Keep the verified endpoint active until a learned LAN address succeeds.
        let newSession = makeSession(for: config, initialSessionToken: nil)
        newSession.api.applyPingResponse(response, elapsedMs: elapsedMs)
        sessions[resolvedConfig.macID] = newSession
        dismissedStatusIssues.removeValue(forKey: resolvedConfig.macID)
        attachSSEHandler(to: newSession)

        syncFromMacList()
        if mode == .merged {
            boundRouter?.loadImageRotations(forMacID: resolvedConfig.macID)
        }
        syncSessionActivations(probeNewlyActivated: true, skipProbeFor: [resolvedConfig.macID])
        return response
    }

    public func removeMac(_ macID: String) {
        let (removed, _) = macList.remove(macID)
        guard removed != nil else { return }

        try? keychain.savePairings(macList.items)
        persistCurrentMacID(macList.currentMacID)
        persistMainMacID(macList.mainMacID)
        keychain.clearSessionToken(macID: macID)
        dismissedStatusIssues.removeValue(forKey: macID)
        AppRouter.clearPersistedState(forMacID: macID)
        boundRouter?.clearInMemoryState(forMacID: macID)

        if let oldSession = sessions.removeValue(forKey: macID) {
            oldSession.invalidate(removeDiskCache: true)
        } else {
            PinnedImageCache.removeDiskNamespace(macID)
            LocalMediaProxy.removeDiskCache(forMacID: macID)
        }

        syncFromMacList()
        syncSessionActivations(probeNewlyActivated: true)
    }

    public func probeMac(_ macID: String) async {
        guard let session = sessions[macID], session.isActive, !session.isInvalidated else { return }
        let ok = await session.api.reselectHost()
        guard ok, !session.isInvalidated else { return }
        if !session.api.isConnected {
            _ = try? await session.api.ping()
        }
        session.sse.reconnect()
    }

    public func probeOfflineActiveMacs() {
        for session in activeSessions where !session.api.isConnected && session.api.lastError != nil && !session.api.pinRequired {
            Task { await self.probeMac(session.macID) }
        }
    }

    private func scheduleSingleModeFailoverCheck() {
        guard mode == .single, pairedMacs.count >= 2, let targetSession = currentSession else { return }
        let targetMacID = targetSession.macID
        failoverGeneration &+= 1
        let generation = failoverGeneration
        Task { @MainActor in
            let ok = await targetSession.api.reselectHost()
            guard generation == failoverGeneration, mode == .single, currentMacID == targetMacID,
                  !Task.isCancelled, !ok, !targetSession.api.isConnected, !targetSession.api.pinRequired else { return }

            let candidates = pairedMacs.filter { $0.macID != targetMacID }
            let results = await withTaskGroup(of: (String, Bool, Bool).self) { group in
                for mac in candidates {
                    guard let api = sessions[mac.macID]?.api else { continue }
                    group.addTask { @MainActor in
                        let reachable = await api.reselectHost()
                        return (api.macID, reachable, api.pinRequired)
                    }
                }
                var results: [String: (reachable: Bool, pinRequired: Bool)] = [:]
                for await (id, reachable, pinRequired) in group {
                    results[id] = (reachable, pinRequired)
                }
                return results
            }

            guard generation == failoverGeneration, mode == .single, currentMacID == targetMacID,
                  !Task.isCancelled, !targetSession.api.isConnected, !targetSession.api.pinRequired,
                  let nextMacID = PairedMacList.pickFallbackOnlineMacID(
                      excluding: targetMacID, orderedMacIDs: candidates.map(\.macID), probeResults: results
                  ) else { return }
            let offlineName = displayName(for: targetMacID) ?? "服务器"
            let onlineName = displayName(for: nextMacID) ?? "服务器"
            switchToMac(nextMacID, probeNewlyActivated: false)
            boundRouter?.showToast("\(offlineName) 离线，已自动切换到 \(onlineName)")
        }
    }

    // MARK: - Internal Coordination

    private func makeSession(for config: PairingConfig, initialSessionToken: String?) -> MacSession {
        weak var sessionBox: MacSession?
        let session = MacSession(
            pairing: config,
            keychain: keychain,
            initialSessionToken: initialSessionToken,
            onPairingUpdated: { [weak self] updated in
                guard let self, let expected = sessionBox, self.sessions[updated.macID] === expected else { return }
                self.handlePairingUpdated(updated)
            }
        )
        sessionBox = session
        return session
    }

    private func handlePairingUpdated(_ updated: PairingConfig) {
        guard macList.update(updated) else { return }
        pairedMacs = macList.items
        try? keychain.savePairings(macList.items)
    }

    private func attachSSEHandler(to session: MacSession) {
        let macID = session.macID
        session.sse.onEvent = { [weak self, weak session] event in
            guard case .mediaState(let state) = event else { return }
            Task { @MainActor [weak self, weak session] in
                guard let self,
                      let session,
                      let router = self.boundRouter,
                      self.sessions[macID] === session
                else { return }
                if self.mode == .single && self.currentMacID != macID {
                    return
                }
                self.applyMediaStateEvent(state, macID: macID, session: session, router: router)
            }
        }
    }

    private func applyMediaStateEvent(
        _ state: MediaStateEvent,
        macID: String,
        session: MacSession,
        router: AppRouter
    ) {
        let removedKeys = state.removedIDs.map { MediaKey(macID: macID, id: $0) }
        let targetKeys = state.ids.map { MediaKey(macID: macID, id: $0) }
        let actionLower = state.action.lowercased()

        if !removedKeys.isEmpty {
            if state.kind == "image" {
                router.deletedImageIDs.formUnion(removedKeys)
            } else {
                router.deletedVideoIDs.formUnion(removedKeys)
            }
        }
        if actionLower.contains("delete") || actionLower.contains("trash") || actionLower.contains("remove") {
            if state.kind == "image" {
                router.deletedImageIDs.formUnion(targetKeys)
            } else {
                router.deletedVideoIDs.formUnion(targetKeys)
            }
        } else if actionLower.contains("restore") {
            if state.kind == "image" {
                router.deletedImageIDs.subtract(targetKeys)
            } else {
                router.deletedVideoIDs.subtract(targetKeys)
            }
        }
        if state.kind == "image", actionLower.contains("rotate"), !state.ids.isEmpty {
            for id in state.ids {
                let media = "/api/ios/v1/media/image/\(id)"
                let thumb = "/api/ios/v1/thumb/image/\(id)"
                session.api.imageCache.invalidate(paths: [
                    media, thumb,
                    router.versionedImagePath(media, imageID: id, macID: macID),
                    router.versionedImagePath(thumb, imageID: id, macID: macID),
                ])
                router.bumpImageVersion(for: id, version: nil, macID: macID)
            }
            return
        }
        router.libraryRefreshToken += 1
    }

    private func syncFromMacList() {
        pairedMacs = macList.items
        currentMacID = macList.currentMacID
        mainMacID = macList.mainMacID
    }

    private func syncSessionActivations(probeNewlyActivated: Bool, skipProbeFor: Set<String> = []) {
        // A mode, selection or pairing change supersedes any pending automatic switch.
        failoverGeneration &+= 1
        let desiredActive = PairedMacList.activeSessionMacIDs(
            mode: mode,
            currentMacID: currentMacID,
            allMacIDs: macList.items.map(\.macID)
        )

        // Deactivate inactive sessions first to release sockets and memory caches.
        for (macID, session) in sessions where !desiredActive.contains(macID) {
            session.deactivate()
        }

        // Activate desired sessions in paired order.
        for config in macList.items where desiredActive.contains(config.macID) {
            guard let session = sessions[config.macID] else { continue }
            let shouldProbe = probeNewlyActivated && !skipProbeFor.contains(config.macID)
            session.activate(probeConnection: shouldProbe)
        }
    }

    private func startMonitoringIfNeeded() {
        guard !hasStartedMonitoring else { return }
        hasStartedMonitoring = true

        pathMonitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor [weak self] in
                self?.handlePathUpdate(path)
            }
        }
        pathMonitor.start(queue: pathMonitorQueue)

        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                for session in self.activeSessions {
                    session.handleWillEnterForeground()
                }
                self.scheduleSingleModeFailoverCheck()
            }
        }
    }

    private func handlePathUpdate(_ path: NWPath) {
        let interfaceTypes = Set(path.availableInterfaces.map(\.type))
        let gateways = Set(path.gateways.map(\.debugDescription))
        let interfaceNames = Set(path.availableInterfaces.map(\.name))
        let previousStatus = lastPathStatus
        let changed = previousStatus != path.status || lastInterfaceTypes != interfaceTypes
            || lastGateways != gateways || lastInterfaceNames != interfaceNames
        lastPathStatus = path.status
        lastInterfaceTypes = interfaceTypes
        lastGateways = gateways
        lastInterfaceNames = interfaceNames

        guard path.status == .satisfied, changed else { return }
        for session in activeSessions {
            session.handleNetworkSatisfied()
        }
        if previousStatus != nil {
            scheduleSingleModeFailoverCheck()
        }
    }

    private func persistCurrentMacID(_ macID: String?) {
        if let macID, !macID.isEmpty {
            defaults.set(macID, forKey: Self.currentMacIDKey)
        } else {
            defaults.removeObject(forKey: Self.currentMacIDKey)
        }
    }

    private func persistMainMacID(_ macID: String?) {
        if let macID, !macID.isEmpty {
            defaults.set(macID, forKey: Self.mainMacIDKey)
        } else {
            defaults.removeObject(forKey: Self.mainMacIDKey)
        }
    }

    // MARK: - Legacy Single-Mac Migration (Phase 1 Compatibility)

    private func migrateLegacyStorageIfNeeded() -> (pairing: PairingConfig, sessionToken: String?)? {
        let hasV2 = keychain.hasPairingsV2()
        let legacyPairing = keychain.loadLegacyPairing()

        if !hasV2, let legacy = legacyPairing {
            let macID = legacy.macID
            let legacyToken = keychain.loadLegacySessionToken()
            do {
                if let legacyToken {
                    try keychain.saveSessionToken(legacyToken, macID: macID)
                }
                try keychain.savePairings([legacy])
            } catch {
                // Keep legacy entries untouched so a future launch can retry migration cleanly.
                return (legacy, legacyToken)
            }
            persistCurrentMacID(macID)
            persistMainMacID(macID)
            PinnedImageCache.migrateLegacyFiles(toMacID: macID)
            LocalMediaProxy.migrateLegacyCache(toMacID: macID)
            AppRouter.migrateLegacyStorage(toMacID: macID)
            keychain.clearLegacyPairing()
            keychain.clearLegacySessionToken()
            return nil
        }

        if hasV2, let legacy = legacyPairing {
            // Finish cleanup if a prior launch crashed after writing pairings_v2.
            let macID = legacy.macID
            if keychain.loadSessionToken(macID: macID) == nil,
               let legacyToken = keychain.loadLegacySessionToken() {
                try? keychain.saveSessionToken(legacyToken, macID: macID)
            }
            PinnedImageCache.migrateLegacyFiles(toMacID: macID)
            LocalMediaProxy.migrateLegacyCache(toMacID: macID)
            AppRouter.migrateLegacyStorage(toMacID: macID)
            keychain.clearLegacyPairing()
            keychain.clearLegacySessionToken()
            return nil
        }

        // No legacy pairing exists: purge any unowned legacy caches/UserDefaults keys.
        PinnedImageCache.migrateLegacyFiles(toMacID: nil)
        LocalMediaProxy.migrateLegacyCache(toMacID: nil)
        AppRouter.migrateLegacyStorage(toMacID: nil)
        keychain.clearLegacySessionToken()
        return nil
    }
}
