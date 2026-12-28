use std::sync::Arc;
use std::time::Duration;

use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::crypto::{verify_tls12_signature, verify_tls13_signature};
use rustls::pki_types::{CertificateDer, ServerName, UnixTime};
use rustls::{CertificateError, ClientConfig, DigitallySignedStruct, Error as RustlsError, SignatureScheme};
use rustls_platform_verifier::BuilderVerifierExt;
use sha2::{Digest, Sha256};

use crate::error::ApiError;
use crate::init_crypto_provider;

/// Normalizes a SHA-256 hex fingerprint (trims whitespace, removes `:`, lowercases)
/// and decodes it into an exact 32-byte digest. Fails closed on malformed input.
pub fn normalize_fingerprint(raw: &str) -> Result<[u8; 32], ApiError> {
    let cleaned: String = raw
        .trim()
        .chars()
        .filter(|&c| c != ':')
        .map(|c| c.to_ascii_lowercase())
        .collect();
    if cleaned.len() != 64 {
        return Err(ApiError::Config(format!(
            "无效的 TLS SHA-256 证书指纹长度（需要 64 位十六进制字符，实际 {} 位）",
            cleaned.len()
        )));
    }
    let decoded = hex::decode(&cleaned)
        .map_err(|_| ApiError::Config("TLS 证书指纹包含非法十六进制字符".to_string()))?;
    let mut out = [0u8; 32];
    out.copy_from_slice(&decoded);
    Ok(out)
}

/// Constant-time byte slice equality using XOR fold.
pub fn constant_time_eq(lhs: &[u8], rhs: &[u8]) -> bool {
    if lhs.len() != rhs.len() || lhs.is_empty() {
        return false;
    }
    let mut diff: u8 = 0;
    for (&a, &b) in lhs.iter().zip(rhs.iter()) {
        diff |= a ^ b;
    }
    diff == 0
}

/// Strict leaf-certificate DER SHA-256 pinning verifier for self-signed LAN HTTPS servers (`:18445`).
/// Matches `macos/CineInsightMac/Core/TLSPinningDelegate.swift`.
#[derive(Debug)]
pub struct LeafPinVerifier {
    expected_digest: [u8; 32],
    supported_algs: rustls::crypto::WebPkiSupportedAlgorithms,
}

impl LeafPinVerifier {
    #[allow(deprecated)]
    pub fn from_hex(expected_fingerprint: &str) -> Result<Self, ApiError> {
        let expected_digest = normalize_fingerprint(expected_fingerprint)?;
        let supported_algs =
            rustls::crypto::ring::default_provider().signature_verification_algorithms;
        Ok(Self {
            expected_digest,
            supported_algs,
        })
    }

    pub fn expected_digest(&self) -> &[u8; 32] {
        &self.expected_digest
    }
}

impl ServerCertVerifier for LeafPinVerifier {
    fn verify_server_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        _intermediates: &[CertificateDer<'_>],
        _server_name: &ServerName<'_>,
        _ocsp_response: &[u8],
        _now: UnixTime,
    ) -> Result<ServerCertVerified, RustlsError> {
        let actual = Sha256::digest(end_entity.as_ref());
        if constant_time_eq(actual.as_slice(), &self.expected_digest) {
            Ok(ServerCertVerified::assertion())
        } else {
            Err(RustlsError::InvalidCertificate(
                CertificateError::BadSignature,
            ))
        }
    }

    fn verify_tls12_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, RustlsError> {
        verify_tls12_signature(message, cert, dss, &self.supported_algs)
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, RustlsError> {
        verify_tls13_signature(message, cert, dss, &self.supported_algs)
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        self.supported_algs.supported_schemes()
    }
}

/// Builds a `rustls::ClientConfig` backed by `ring`:
/// - When `expected_fingerprint` is non-empty: enforces strict leaf DER SHA-256 pinning (fail-closed on bad hex).
/// - When `expected_fingerprint` is empty: uses OS platform certificate verification (`rustls-platform-verifier`), never disabling TLS checks.
#[allow(deprecated)]
pub fn build_tls_config(expected_fingerprint: &str) -> Result<ClientConfig, ApiError> {
    init_crypto_provider();
    let provider = Arc::new(rustls::crypto::ring::default_provider());
    let trimmed = expected_fingerprint.trim();

    let mut cfg = if trimmed.is_empty() {
        ClientConfig::builder_with_provider(provider)
            .with_safe_default_protocol_versions()
            .map_err(|e| ApiError::Config(format!("TLS 协议配置失败: {e}")))?
            .with_platform_verifier()
            .map_err(|e| ApiError::Config(format!("初始化系统证书校验器失败: {e}")))?
            .with_no_client_auth()
    } else {
        let verifier = LeafPinVerifier::from_hex(trimmed)?;
        ClientConfig::builder_with_provider(provider)
            .with_safe_default_protocol_versions()
            .map_err(|e| ApiError::Config(format!("TLS 协议配置失败: {e}")))?
            .dangerous()
            .with_custom_certificate_verifier(Arc::new(verifier))
            .with_no_client_auth()
    };

    cfg.alpn_protocols = vec![b"h2".to_vec(), b"http/1.1".to_vec()];
    Ok(cfg)
}

/// Builds a `reqwest::Client` using our preconfigured pinned (or platform-verified) `rustls::ClientConfig`.
pub fn build_http_client(
    expected_fingerprint: &str,
    request_timeout: Option<Duration>,
) -> Result<reqwest::Client, ApiError> {
    let tls_config = build_tls_config(expected_fingerprint)?;
    let mut builder = reqwest::Client::builder()
        .use_preconfigured_tls(tls_config)
        .connect_timeout(Duration::from_secs(15))
        .no_proxy();
    if let Some(timeout) = request_timeout {
        builder = builder.timeout(timeout);
    }
    builder
        .build()
        .map_err(|e| ApiError::Config(format!("初始化 HTTP 客户端失败: {e}")))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn normalize_fingerprint_accepts_colons_and_uppercase() {
        let sample_der = b"fake-certificate-der-bytes-for-unit-test";
        let digest = Sha256::digest(sample_der);
        let hex_upper = hex::encode_upper(digest);
        let with_colons: String = hex_upper
            .as_bytes()
            .chunks(2)
            .map(|c| std::str::from_utf8(c).unwrap())
            .collect::<Vec<_>>()
            .join(":");

        let parsed = normalize_fingerprint(&format!("  {with_colons}  ")).unwrap();
        assert_eq!(parsed.as_slice(), digest.as_slice());
    }

    #[test]
    fn normalize_fingerprint_fails_closed_on_invalid_hex_or_length() {
        assert!(normalize_fingerprint("").is_err());
        assert!(normalize_fingerprint("abcd").is_err());
        let bad_hex = "z".repeat(64);
        assert!(normalize_fingerprint(&bad_hex).is_err());
    }

    #[test]
    fn leaf_pin_verifier_accepts_matching_cert_and_rejects_mismatch() {
        let cert_bytes = b"cineinsight-self-signed-leaf-cert-der-payload";
        let digest_hex = hex::encode(Sha256::digest(cert_bytes));
        let verifier = LeafPinVerifier::from_hex(&digest_hex).unwrap();

        let cert = CertificateDer::from(cert_bytes.as_slice());
        let server_name = ServerName::try_from("192.168.0.161").unwrap();
        let now = UnixTime::now();

        assert!(verifier
            .verify_server_cert(&cert, &[], &server_name, &[], now)
            .is_ok());

        let wrong_cert = CertificateDer::from(&b"different-leaf-cert"[..]);
        assert!(verifier
            .verify_server_cert(&wrong_cert, &[], &server_name, &[], now)
            .is_err());
    }

    #[test]
    fn build_tls_config_supports_pinned_and_unpinned_and_sets_alpn() {
        let pin = hex::encode(Sha256::digest(b"pinned"));
        let pinned = build_tls_config(&pin).unwrap();
        assert_eq!(
            pinned.alpn_protocols,
            vec![b"h2".to_vec(), b"http/1.1".to_vec()]
        );

        let unpinned = build_tls_config("").unwrap();
        assert_eq!(
            unpinned.alpn_protocols,
            vec![b"h2".to_vec(), b"http/1.1".to_vec()]
        );

        assert!(build_tls_config("not-a-valid-pin").is_err());
    }
}
