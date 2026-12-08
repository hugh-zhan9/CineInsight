import CryptoKit
import Foundation
import Security

/// Strict DER leaf-certificate SHA-256 pinning delegate for self-signed LAN HTTPS servers.
public final class TLSPinningDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
    public let expectedFingerprint: String
    private let expectedDigestBytes: [UInt8]

    public init(expectedFingerprint: String) {
        let normalized = expectedFingerprint
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ":", with: "")
            .lowercased()
        self.expectedFingerprint = normalized
        self.expectedDigestBytes = Self.hexToBytes(normalized) ?? []
        super.init()
    }

    public func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }

        guard expectedDigestBytes.count == 32,
              let serverTrust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(serverTrust) as? [SecCertificate],
              let leafCert = chain.first
        else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }

        let derData = SecCertificateCopyData(leafCert) as Data
        let actualDigest = Array(SHA256.hash(data: derData))
        guard actualDigest.count == 32, Self.constantTimeEquals(actualDigest, expectedDigestBytes) else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }

        completionHandler(.useCredential, URLCredential(trust: serverTrust))
    }

    public static func sha256Hex(of certificate: SecCertificate) -> String {
        let derData = SecCertificateCopyData(certificate) as Data
        let digest = SHA256.hash(data: derData)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func constantTimeEquals(_ lhs: [UInt8], _ rhs: [UInt8]) -> Bool {
        guard lhs.count == rhs.count, !lhs.isEmpty else { return false }
        var diff: UInt8 = 0
        for index in 0..<lhs.count {
            diff |= lhs[index] ^ rhs[index]
        }
        return diff == 0
    }

    public static func hexToBytes(_ hex: String) -> [UInt8]? {
        let utf8 = Array(hex.utf8)
        guard utf8.count % 2 == 0, !utf8.isEmpty else { return nil }
        var result: [UInt8] = []
        result.reserveCapacity(utf8.count / 2)

        func nibble(_ byte: UInt8) -> UInt8? {
            switch byte {
            case 48...57: return byte - 48
            case 97...102: return byte - 87
            case 65...70: return byte - 55
            default: return nil
            }
        }

        var idx = 0
        while idx < utf8.count {
            guard let hi = nibble(utf8[idx]), let lo = nibble(utf8[idx + 1]) else {
                return nil
            }
            result.append((hi << 4) | lo)
            idx += 2
        }
        return result
    }
}
