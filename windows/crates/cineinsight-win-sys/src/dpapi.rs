use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::RwLock;

use base64::engine::general_purpose::STANDARD as BASE64_STANDARD;
use base64::Engine as _;
use cineinsight_core::config::ClientConfig;
use cineinsight_core::error::ApiError;
use cineinsight_core::vault::CredentialVault;
use serde::{Deserialize, Serialize};

use crate::win_util::atomic_write_bytes;

pub const DPAPI_ENTROPY: &[u8] = b"CineInsight.Win.Creds.v1";
const SECRETS_FILE_NAME: &str = "secrets.dpapi.json";
const SECRETS_SCHEMA_VERSION: u32 = 1;

#[cfg(target_os = "windows")]
const FORMAT_TAG: &str = "win32_dpapi_v1";
#[cfg(not(target_os = "windows"))]
const FORMAT_TAG: &str = "dev_stub_non_windows";

#[derive(Debug, Clone, Serialize, Deserialize)]
struct SecretsFile {
    #[serde(default = "default_schema_version")]
    schema_version: u32,
    #[serde(default)]
    format: String,
    #[serde(default)]
    entries: BTreeMap<String, String>,
}

fn default_schema_version() -> u32 {
    SECRETS_SCHEMA_VERSION
}

impl Default for SecretsFile {
    fn default() -> Self {
        Self {
            schema_version: SECRETS_SCHEMA_VERSION,
            format: FORMAT_TAG.to_string(),
            entries: BTreeMap::new(),
        }
    }
}

/// Encrypted credential store implementing `cineinsight_core::vault::CredentialVault`.
///
/// - On Windows: encrypts every secret using Win32 DPAPI (`CryptProtectData` /
///   `CryptUnprotectData`, per-user scope, `CRYPTPROTECT_UI_FORBIDDEN`, entropy
///   `b"CineInsight.Win.Creds.v1"`) and persists base64 blobs atomically to
///   `%LOCALAPPDATA%\CineInsight\secrets.dpapi.json`.
/// - On non-Windows (local macOS/Linux dev & tests): persists base64 entries to the same path
///   with an in-memory cache so unit tests exercise full persistence semantics cleanly.
#[derive(Debug)]
pub struct DpapiVault {
    path: PathBuf,
    /// In-memory map of `account -> base64(ciphertext)` (persisted atomically on mutation).
    blobs: RwLock<BTreeMap<String, String>>,
    /// In-memory decrypted cache for fast reads & resilience.
    cache: RwLock<BTreeMap<String, String>>,
}

impl DpapiVault {
    /// Opens or initializes the default `%LOCALAPPDATA%\CineInsight\secrets.dpapi.json` store.
    pub fn open_default() -> Result<Self, ApiError> {
        let dir = ClientConfig::default_config_dir()?;
        Self::with_path(dir.join(SECRETS_FILE_NAME))
    }

    /// Opens or initializes a `DpapiVault` backed by a specific file path.
    pub fn with_path(path: PathBuf) -> Result<Self, ApiError> {
        let entries = load_raw_entries(&path)?;
        let mut decrypted = BTreeMap::new();
        for (account, b64) in &entries {
            match decode_and_unprotect(b64) {
                Ok(plain) if !plain.is_empty() => {
                    decrypted.insert(account.clone(), plain);
                }
                Ok(_) => {}
                Err(err) => {
                    tracing::warn!(
                        account = %account,
                        error = %err,
                        "Skipping unreadable DPAPI credential entry"
                    );
                }
            }
        }
        Ok(Self {
            path,
            blobs: RwLock::new(entries),
            cache: RwLock::new(decrypted),
        })
    }

    pub fn storage_path(&self) -> &Path {
        &self.path
    }

    fn persist_blobs(&self, blobs: &BTreeMap<String, String>) -> Result<(), ApiError> {
        let doc = SecretsFile {
            schema_version: SECRETS_SCHEMA_VERSION,
            format: FORMAT_TAG.to_string(),
            entries: blobs.clone(),
        };
        let json = serde_json::to_vec_pretty(&doc)
            .map_err(|e| ApiError::Serialization(e.to_string()))?;
        atomic_write_bytes(&self.path, &json)
    }
}

impl CredentialVault for DpapiVault {
    fn save(&self, account: &str, secret: &str) -> Result<(), ApiError> {
        let trimmed = secret.trim();
        if trimmed.is_empty() {
            return self.delete(account);
        }

        let protected = protect_bytes(trimmed.as_bytes())?;
        let encoded = BASE64_STANDARD.encode(protected);

        {
            let mut blobs = self
                .blobs
                .write()
                .map_err(|e| ApiError::Vault(e.to_string()))?;
            blobs.insert(account.to_string(), encoded);
            self.persist_blobs(&blobs)?;
        }
        {
            let mut cache = self
                .cache
                .write()
                .map_err(|e| ApiError::Vault(e.to_string()))?;
            cache.insert(account.to_string(), trimmed.to_string());
        }
        Ok(())
    }

    fn load(&self, account: &str) -> Result<Option<String>, ApiError> {
        {
            let cache = self
                .cache
                .read()
                .map_err(|e| ApiError::Vault(e.to_string()))?;
            if let Some(hit) = cache.get(account) {
                return Ok(Some(hit.clone()));
            }
        }

        let b64 = {
            let blobs = self
                .blobs
                .read()
                .map_err(|e| ApiError::Vault(e.to_string()))?;
            blobs.get(account).cloned()
        };

        let Some(b64) = b64 else {
            return Ok(None);
        };

        let plain = decode_and_unprotect(&b64)?;
        if plain.is_empty() {
            return Ok(None);
        }
        if let Ok(mut cache) = self.cache.write() {
            cache.insert(account.to_string(), plain.clone());
        }
        Ok(Some(plain))
    }

    fn delete(&self, account: &str) -> Result<(), ApiError> {
        {
            let mut blobs = self
                .blobs
                .write()
                .map_err(|e| ApiError::Vault(e.to_string()))?;
            if blobs.remove(account).is_some() {
                self.persist_blobs(&blobs)?;
            }
        }
        {
            let mut cache = self
                .cache
                .write()
                .map_err(|e| ApiError::Vault(e.to_string()))?;
            cache.remove(account);
        }
        Ok(())
    }
}

/// Runs an in-memory DPAPI encrypt/decrypt self-test without touching disk.
pub fn dpapi_self_test() -> Result<(), ApiError> {
    const PROBE: &[u8] = b"cineinsight-dpapi-probe-v1";
    let protected = protect_bytes(PROBE)?;
    let recovered = unprotect_bytes(&protected)?;
    if recovered != PROBE {
        return Err(ApiError::Vault("DPAPI 自检往返校验不匹配".to_string()));
    }
    Ok(())
}

fn load_raw_entries(path: &Path) -> Result<BTreeMap<String, String>, ApiError> {
    if !path.exists() {
        return Ok(BTreeMap::new());
    }
    let raw = fs::read_to_string(path).map_err(|e| ApiError::Io(e.to_string()))?;
    if raw.trim().is_empty() {
        return Ok(BTreeMap::new());
    }
    let parsed: SecretsFile =
        serde_json::from_str(&raw).map_err(|e| ApiError::Serialization(e.to_string()))?;
    Ok(parsed.entries)
}

fn decode_and_unprotect(b64: &str) -> Result<String, ApiError> {
    let raw = BASE64_STANDARD
        .decode(b64.trim())
        .map_err(|e| ApiError::Vault(format!("凭据 Base64 解码失败: {e}")))?;
    let plain = unprotect_bytes(&raw)?;
    String::from_utf8(plain).map_err(|e| ApiError::Vault(format!("凭据 UTF-8 解码失败: {e}")))
}

#[cfg(target_os = "windows")]
fn protect_bytes(plaintext: &[u8]) -> Result<Vec<u8>, ApiError> {
    use std::ptr::{null, null_mut};
    use windows_sys::Win32::Foundation::{GetLastError, LocalFree, HLOCAL};
    use windows_sys::Win32::Security::Cryptography::{
        CryptProtectData, CRYPTPROTECT_UI_FORBIDDEN, CRYPT_INTEGER_BLOB,
    };

    if plaintext.len() > u32::MAX as usize {
        return Err(ApiError::Vault("凭据长度超出限制".to_string()));
    }

    let in_blob = CRYPT_INTEGER_BLOB {
        cbData: plaintext.len() as u32,
        pbData: plaintext.as_ptr() as *mut u8,
    };
    let entropy_blob = CRYPT_INTEGER_BLOB {
        cbData: DPAPI_ENTROPY.len() as u32,
        pbData: DPAPI_ENTROPY.as_ptr() as *mut u8,
    };
    let mut out_blob = CRYPT_INTEGER_BLOB {
        cbData: 0,
        pbData: null_mut(),
    };

    // SAFETY: `in_blob` and `entropy_blob` point to valid slices for the call; `CryptProtectData`
    // only reads their buffers and allocates `out_blob.pbData` via LocalAlloc.
    let ok = unsafe {
        CryptProtectData(
            &in_blob,
            null(),
            &entropy_blob,
            null(),
            null(),
            CRYPTPROTECT_UI_FORBIDDEN,
            &mut out_blob,
        )
    };
    if ok == 0 {
        let code = unsafe { GetLastError() };
        return Err(ApiError::Vault(format!(
            "DPAPI CryptProtectData 失败 (win32 error {code})"
        )));
    }

    let result = if !out_blob.pbData.is_null() {
        let copied = if out_blob.cbData > 0 {
            // SAFETY: `CryptProtectData` succeeded and returned `cbData` readable bytes.
            let slice =
                unsafe { std::slice::from_raw_parts(out_blob.pbData, out_blob.cbData as usize) };
            slice.to_vec()
        } else {
            Vec::new()
        };
        // SAFETY: Always free non-null buffer allocated by `CryptProtectData`, even when `cbData == 0`.
        unsafe {
            LocalFree(out_blob.pbData as HLOCAL);
        }
        copied
    } else {
        Vec::new()
    };
    Ok(result)
}

#[cfg(target_os = "windows")]
fn unprotect_bytes(ciphertext: &[u8]) -> Result<Vec<u8>, ApiError> {
    use std::ptr::{null, null_mut};
    use windows_sys::Win32::Foundation::{GetLastError, LocalFree, HLOCAL};
    use windows_sys::Win32::Security::Cryptography::{
        CryptUnprotectData, CRYPTPROTECT_UI_FORBIDDEN, CRYPT_INTEGER_BLOB,
    };

    if ciphertext.len() > u32::MAX as usize {
        return Err(ApiError::Vault("密文长度超出限制".to_string()));
    }

    let in_blob = CRYPT_INTEGER_BLOB {
        cbData: ciphertext.len() as u32,
        pbData: ciphertext.as_ptr() as *mut u8,
    };
    let entropy_blob = CRYPT_INTEGER_BLOB {
        cbData: DPAPI_ENTROPY.len() as u32,
        pbData: DPAPI_ENTROPY.as_ptr() as *mut u8,
    };
    let mut out_blob = CRYPT_INTEGER_BLOB {
        cbData: 0,
        pbData: null_mut(),
    };

    // SAFETY: Input blobs are valid for the duration of the call; `ppszdatadescr` is null.
    let ok = unsafe {
        CryptUnprotectData(
            &in_blob,
            null_mut(),
            &entropy_blob,
            null(),
            null(),
            CRYPTPROTECT_UI_FORBIDDEN,
            &mut out_blob,
        )
    };
    if ok == 0 {
        let code = unsafe { GetLastError() };
        return Err(ApiError::Vault(format!(
            "DPAPI CryptUnprotectData 失败 (win32 error {code})"
        )));
    }

    let result = if !out_blob.pbData.is_null() {
        let copied = if out_blob.cbData > 0 {
            // SAFETY: `CryptUnprotectData` succeeded and returned `cbData` readable/writable bytes.
            let slice = unsafe {
                std::slice::from_raw_parts_mut(out_blob.pbData, out_blob.cbData as usize)
            };
            let copied = slice.to_vec();
            for b in slice.iter_mut() {
                *b = 0;
            }
            copied
        } else {
            Vec::new()
        };
        // SAFETY: Always free non-null buffer allocated by `CryptUnprotectData`, even when `cbData == 0`.
        unsafe {
            LocalFree(out_blob.pbData as HLOCAL);
        }
        copied
    } else {
        Vec::new()
    };
    Ok(result)
}

#[cfg(not(target_os = "windows"))]
fn protect_bytes(plaintext: &[u8]) -> Result<Vec<u8>, ApiError> {
    // Non-Windows dev/test reversible obfuscation with DPAPI_ENTROPY prefix check.
    let mut out = Vec::with_capacity(DPAPI_ENTROPY.len() + plaintext.len());
    out.extend_from_slice(DPAPI_ENTROPY);
    for (idx, &b) in plaintext.iter().enumerate() {
        out.push(b ^ DPAPI_ENTROPY[idx % DPAPI_ENTROPY.len()]);
    }
    Ok(out)
}

#[cfg(not(target_os = "windows"))]
fn unprotect_bytes(ciphertext: &[u8]) -> Result<Vec<u8>, ApiError> {
    let Some(body) = ciphertext.strip_prefix(DPAPI_ENTROPY) else {
        return Err(ApiError::Vault("非法的凭据密文格式".to_string()));
    };
    let mut out = Vec::with_capacity(body.len());
    for (idx, &b) in body.iter().enumerate() {
        out.push(b ^ DPAPI_ENTROPY[idx % DPAPI_ENTROPY.len()]);
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use rand::RngExt;

    fn temp_vault_path(name: &str) -> PathBuf {
        let suffix: u64 = rand::rng().random();
        std::env::temp_dir().join(format!("cineinsight-dpapi-test-{name}-{suffix}.json"))
    }

    #[test]
    fn dpapi_self_test_passes() {
        dpapi_self_test().expect("dpapi roundtrip");
    }

    #[test]
    fn dpapi_vault_persists_reloads_and_deletes() {
        let path = temp_vault_path("roundtrip");
        let vault = DpapiVault::with_path(path.clone()).unwrap();
        let token_key = vault.token_account("nas-1");
        let session_key = vault.session_account("nas-1");

        assert_eq!(vault.load(&token_key).unwrap(), None);
        vault.save(&token_key, "  pair-secret-123  ").unwrap();
        vault.save(&session_key, "sess-xyz").unwrap();
        assert_eq!(
            vault.load(&token_key).unwrap().as_deref(),
            Some("pair-secret-123")
        );

        // Verify plaintext is NOT written verbatim to disk.
        let disk_raw = fs::read_to_string(&path).unwrap();
        assert!(!disk_raw.contains("pair-secret-123"));
        assert!(!disk_raw.contains("sess-xyz"));

        // Reopen from disk to confirm atomic persistence.
        let reopened = DpapiVault::with_path(path.clone()).unwrap();
        assert_eq!(
            reopened.load(&token_key).unwrap().as_deref(),
            Some("pair-secret-123")
        );
        assert_eq!(
            reopened.load(&session_key).unwrap().as_deref(),
            Some("sess-xyz")
        );

        reopened.delete(&token_key).unwrap();
        assert_eq!(reopened.load(&token_key).unwrap(), None);

        let reopened2 = DpapiVault::with_path(path.clone()).unwrap();
        assert_eq!(reopened2.load(&token_key).unwrap(), None);
        assert_eq!(
            reopened2.load(&session_key).unwrap().as_deref(),
            Some("sess-xyz")
        );

        let _ = fs::remove_file(path);
    }
}
