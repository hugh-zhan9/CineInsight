import Foundation
import Network
import os

public struct DiscoveredBonjourService: Equatable, Sendable {
    public let host: String
    public let port: Int
}

public enum BonjourDiscovery {
    public static let serviceType = "_cineinsight._tcp"

    private struct Search {
        let continuation: CheckedContinuation<DiscoveredBonjourService?, Never>
        let browser: NWBrowser
        var connections: [NWEndpoint: NWConnection] = [:]
    }

    public static func discover(fingerprint: String, timeout: TimeInterval = 2.5) async -> DiscoveredBonjourService? {
        let target = fingerprint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard PairingConfig.isValidHex64(target) else { return nil }

        let queue = DispatchQueue(label: "com.cineinsight.ios.bonjour")
        let search = OSAllocatedUnfairLock<Search?>(initialState: nil)

        @Sendable func finish(_ service: DiscoveredBonjourService?) {
            // Taking the search out of the lock gives exactly one caller ownership of cleanup.
            let completed = search.withLock { current in
                defer { current = nil }
                return current
            }
            guard let completed else { return }
            completed.browser.cancel()
            for connection in completed.connections.values { connection.cancel() }
            completed.continuation.resume(returning: service)
        }

        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let params = NWParameters()
                params.includePeerToPeer = false
                let browser = NWBrowser(for: .bonjourWithTXTRecord(type: serviceType, domain: "local."), using: params)
                browser.stateUpdateHandler = { state in
                    if case .failed = state { finish(nil) }
                }
                browser.browseResultsChangedHandler = { results, _ in
                    for result in results {
                        guard case .service = result.endpoint,
                              case .bonjour(let txtRecord) = result.metadata,
                              txtRecord["fp"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == target
                        else { continue }

                        search.withLock { current in
                            guard current != nil, current?.connections[result.endpoint] == nil else { return }
                            let tcp = NWParameters.tcp
                            guard let ipOptions = tcp.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options else { return }
                            ipOptions.version = .v4
                            let connection = NWConnection(to: result.endpoint, using: tcp)
                            current?.connections[result.endpoint] = connection
                            connection.stateUpdateHandler = { [weak connection] state in
                                guard case .ready = state, let connection else { return }
                                guard case .hostPort(host: .ipv4(let ipv4), port: let port) = connection.currentPath?.remoteEndpoint,
                                      port.rawValue > 0 else {
                                    connection.cancel()
                                    return
                                }
                                let ip = ipv4.rawValue.map(String.init).joined(separator: ".")
                                guard PairingConfig.isPrivateOrLinkLocalLANIPv4(ip) else {
                                    connection.cancel()
                                    return
                                }
                                finish(DiscoveredBonjourService(host: ip, port: Int(port.rawValue)))
                            }
                            connection.start(queue: queue)
                        }
                    }
                }
                let started = search.withLock { current in
                    guard !Task.isCancelled else { return false }
                    current = Search(continuation: continuation, browser: browser)
                    browser.start(queue: queue)
                    return true
                }
                if started {
                    queue.asyncAfter(deadline: .now() + timeout) { finish(nil) }
                } else {
                    continuation.resume(returning: nil)
                }
            }
        } onCancel: {
            finish(nil)
        }
    }
}
