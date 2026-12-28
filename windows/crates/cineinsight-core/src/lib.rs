pub mod api;
pub mod config;
pub mod error;
pub mod image_cache;
pub mod media_relay;
pub mod models;
pub mod sse;
pub mod tls;
pub mod vault;

use std::sync::Once;

pub use api::{ApiClient, ClientStatusSnapshot};
pub use config::{
    AppearanceMode, ClientConfig, PreferredPlayer, ServerProfile, WindowBounds,
    CLIENT_CONFIG_SCHEMA_VERSION, LOCAL_PROFILE_ID,
};
pub use error::ApiError;
pub use image_cache::{
    DecodedImage, ImageCache, ImageCacheStats, DEFAULT_IMAGE_CACHE_MAX_BYTES,
    DEFAULT_IMAGE_CACHE_MAX_ITEMS,
};
pub use media_relay::{LocalMediaRelay, TempSubtitleFile};
pub use sse::{SseClient, SseEvent, SseHandle, SseParser};
pub use tls::{build_http_client, build_tls_config, constant_time_eq, normalize_fingerprint, LeafPinVerifier};
pub use vault::{CredentialVault, InMemoryVault};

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
