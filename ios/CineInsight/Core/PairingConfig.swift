import Foundation

public enum PairingConfigError: LocalizedError, Equatable, Sendable {
    case invalidURI
    case invalidScheme(String)
    case invalidHost
    case invalidPort
    case invalidToken
    case invalidFingerprint

    public var errorDescription: String? {
        switch self {
        case .invalidURI:
            return "配对二维码格式无效"
        case .invalidScheme(let scheme):
            return "不支持的配对协议：\(scheme.isEmpty ? "空" : scheme)"
        case .invalidHost:
            return "服务器地址无效"
        case .invalidPort:
            return "服务器端口无效（需为 1–65535）"
        case .invalidToken:
            return "配对令牌无效（需为 64 位十六进制字符）"
        case .invalidFingerprint:
            return "证书指纹无效（需为 64 位 SHA-256 十六进制字符）"
        }
    }
}

public struct PairingConfig: Codable, Equatable, Hashable, Sendable {
    public var host: String
    public var port: Int
    public var token: String
    public var fingerprint: String
    public var serverName: String
    public var tailnetHosts: [String]
    public var lanHosts: [String]
    public var localHost: String?

    enum CodingKeys: String, CodingKey {
        case host
        case port
        case token
        case fingerprint
        case serverName
        case tailnetHosts
        case lanHosts
        case localHost
    }

    public init(
        host: String,
        port: Int,
        token: String,
        fingerprint: String,
        serverName: String,
        tailnetHosts: [String] = [],
        lanHosts: [String] = [],
        localHost: String? = nil
    ) {
        self.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        self.port = port
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        self.fingerprint = fingerprint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.serverName = serverName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.tailnetHosts = tailnetHosts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        self.lanHosts = Self.mergeLanHosts(newHosts: lanHosts, existing: [])
        self.localHost = Self.normalizedLocalHost(localHost)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.host = try container.decode(String.self, forKey: .host)
        self.port = try container.decode(Int.self, forKey: .port)
        self.token = try container.decode(String.self, forKey: .token)
        self.fingerprint = (try container.decode(String.self, forKey: .fingerprint))
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        self.serverName = try container.decode(String.self, forKey: .serverName)
        self.tailnetHosts = try container.decodeIfPresent([String].self, forKey: .tailnetHosts) ?? []
        self.lanHosts = try container.decodeIfPresent([String].self, forKey: .lanHosts) ?? []
        self.localHost = try container.decodeIfPresent(String.self, forKey: .localHost)
    }

    public var macID: String {
        fingerprint
    }

    public func baseURLString(host: String) -> String {
        if host.contains(":") && !host.hasPrefix("[") {
            return "https://[\(host)]:\(port)"
        }
        return "https://\(host):\(port)"
    }

    public var baseURLString: String {
        baseURLString(host: host)
    }

    public var baseURL: URL? {
        URL(string: baseURLString)
    }

    private static func ipv4Octets(_ host: String) -> [UInt8]? {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var octets: [UInt8] = []
        for part in parts {
            guard let value = UInt8(part), String(value) == part else { return nil }
            octets.append(value)
        }
        return octets
    }

    public static func isPrivateOrLinkLocalLANIPv4(_ host: String) -> Bool {
        guard let ip = ipv4Octets(host) else { return false }
        return ip[0] == 10 || (ip[0] == 172 && (16...31).contains(ip[1]))
            || (ip[0] == 192 && ip[1] == 168) || (ip[0] == 169 && ip[1] == 254)
    }

    public static func isTailnetIPv4(_ host: String) -> Bool {
        guard let ip = ipv4Octets(host) else { return false }
        return ip[0] == 100 && (64...127).contains(ip[1])
    }

    public func isTailnetHost(_ host: String) -> Bool {
        Self.isTailnetIPv4(host) || tailnetHosts.contains { $0.caseInsensitiveCompare(host) == .orderedSame }
    }

    private static func isDNSLabel(_ label: String) -> Bool {
        (1...63).contains(label.utf8.count) && !label.hasPrefix("-") && !label.hasSuffix("-")
            && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    static func normalizedLocalHost(_ host: String?) -> String? {
        guard var name = host?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        if name.hasSuffix(".") { name.removeLast() }
        guard name.lowercased().hasSuffix(".local") else { return nil }
        let label = String(name.dropLast(".local".count))
        return isDNSLabel(label) ? "\(label).local" : nil
    }

    public static func inferredLocalHost(localHost: String?, serverName: String) -> String? {
        if let name = normalizedLocalHost(localHost) { return name }
        let label = serverName.trimmingCharacters(in: .whitespacesAndNewlines)
        return isDNSLabel(label) ? "\(label).local" : nil
    }

    private static func uniqueHosts(_ hosts: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in hosts {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            var key = trimmed.lowercased()
            if key.hasSuffix(".local.") { key.removeLast() }
            guard !trimmed.isEmpty, seen.insert(key).inserted else { continue }
            result.append(trimmed)
        }
        return result
    }

    public static func candidateHosts(primary: String, tailnet: [String]) -> [String] {
        uniqueHosts([primary] + tailnet)
    }

    public static func mergeLanHosts(newHosts: [String], existing: [String], limit: Int = 6) -> [String] {
        Array(uniqueHosts(newHosts + existing).filter(isPrivateOrLinkLocalLANIPv4).prefix(max(0, limit)))
    }

    public func lanCandidateHosts(extraLANHosts: [String] = []) -> [String] {
        var candidates = [host] + lanHosts
        if let local = Self.inferredLocalHost(localHost: localHost, serverName: serverName) {
            candidates.append(local)
        }
        return Self.uniqueHosts(candidates + extraLANHosts).filter { !isTailnetHost($0) }
    }

    public func tailnetCandidateHosts() -> [String] {
        Self.uniqueHosts((isTailnetHost(host) ? [host] : []) + tailnetHosts)
    }

    public func mergingPingResponse(_ response: PingResponse, activeHost: String) -> (config: PairingConfig, newlyLearnedLanHosts: [String]) {
        var config = self
        let name = response.serverName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { config.serverName = name }
        if let local = Self.normalizedLocalHost(response.localHost) { config.localHost = local }
        let tailnet = Self.uniqueHosts(response.tailnetHosts)
        if !tailnet.isEmpty { config.tailnetHosts = tailnet }

        let validResponseLanHosts = Self.uniqueHosts(response.lanHosts).filter(Self.isPrivateOrLinkLocalLANIPv4)
        let known = Set([host] + lanHosts)
        let newlyLearned = validResponseLanHosts.filter { !known.contains($0) }
        let activeIsLAN = Self.isPrivateOrLinkLocalLANIPv4(activeHost)
        let primaryIsLAN = Self.isPrivateOrLinkLocalLANIPv4(host)
        config.lanHosts = Self.mergeLanHosts(
            newHosts: (activeIsLAN ? [activeHost] : []) + validResponseLanHosts,
            existing: (primaryIsLAN ? [host] : []) + lanHosts
        )
        if activeIsLAN {
            config.host = activeHost
        } else if let first = validResponseLanHosts.first, !validResponseLanHosts.contains(host),
                  primaryIsLAN || Self.normalizedLocalHost(host) != nil || isTailnetHost(host) {
            config.host = first
        }
        return (config, newlyLearned)
    }

    /// Parses `cineinsight-ios://pair?host=<ip>&port=18445&token=<64-hex>&fp=<64-hex>&name=<name>`.
    public static func parse(uri: String) throws -> PairingConfig {
        let trimmed = uri.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let components = URLComponents(string: trimmed) else {
            throw PairingConfigError.invalidURI
        }

        let scheme = (components.scheme ?? "").lowercased()
        guard scheme == "cineinsight-ios" else {
            throw PairingConfigError.invalidScheme(scheme)
        }

        let action = (components.host ?? "").lowercased()
        guard action == "pair" else {
            throw PairingConfigError.invalidURI
        }

        var params: [String: String] = [:]
        for item in components.queryItems ?? [] {
            if let value = item.value {
                params[item.name.lowercased()] = value
            }
        }

        let host = (params["host"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidHost(host) else {
            throw PairingConfigError.invalidHost
        }

        guard let rawPort = params["port"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              let port = Int(rawPort),
              (1...65535).contains(port)
        else {
            throw PairingConfigError.invalidPort
        }

        let token = (params["token"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard isValidHex64(token) else {
            throw PairingConfigError.invalidToken
        }

        let fp = (params["fp"] ?? params["fingerprint"] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ":", with: "")
            .lowercased()
        guard isValidHex64(fp) else {
            throw PairingConfigError.invalidFingerprint
        }

        let rawName = (params["name"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let serverName = rawName.isEmpty ? "析微影策服务器" : rawName

        return PairingConfig(
            host: host,
            port: port,
            token: token,
            fingerprint: fp,
            serverName: serverName
        )
    }

    public static func isValidHost(_ host: String) -> Bool {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 253 else { return false }
        let forbidden = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "/?#@\\"))
        return trimmed.rangeOfCharacter(from: forbidden) == nil
    }

    public static func isValidHex64(_ value: String) -> Bool {
        guard value.utf8.count == 64 else { return false }
        for byte in value.utf8 {
            let isDigit = byte >= 48 && byte <= 57
            let isLower = byte >= 97 && byte <= 102
            let isUpper = byte >= 65 && byte <= 70
            if !(isDigit || isLower || isUpper) {
                return false
            }
        }
        return true
    }
}
