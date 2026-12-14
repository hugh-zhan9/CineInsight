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
            return "服务端地址无效"
        case .invalidPort:
            return "服务端端口无效（需为 1–65535）"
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

    enum CodingKeys: String, CodingKey {
        case host
        case port
        case token
        case fingerprint
        case serverName
        case tailnetHosts
    }

    public init(
        host: String,
        port: Int,
        token: String,
        fingerprint: String,
        serverName: String,
        tailnetHosts: [String] = []
    ) {
        self.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        self.port = port
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        self.fingerprint = fingerprint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.serverName = serverName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.tailnetHosts = tailnetHosts
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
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

    public static func candidateHosts(primary: String, tailnet: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in [primary] + tailnet {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
        }
        return result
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
        let serverName = rawName.isEmpty ? "Mac 析微影策" : rawName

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
