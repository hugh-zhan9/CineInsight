pub mod config;
pub mod error;
pub mod models;
pub mod vault;

use std::sync::Once;

static CRYPTO_INIT: Once = Once::new();

/// Installs the `ring` rustls CryptoProvider once per process.
/// Must be called before constructing any `reqwest` or `rustls` TLS client.
/// Uses `ring` intentionally to avoid `aws-lc-sys` NASM/CMake build requirements on Windows MSVC.
#[allow(deprecated)]
pub fn init_crypto_provider() {
    CRYPTO_INIT.call_once(|| {
        let _ = rustls::crypto::ring::default_provider().install_default();
    });
}
