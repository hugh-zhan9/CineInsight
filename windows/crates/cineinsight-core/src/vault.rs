use std::collections::HashMap;
use std::sync::RwLock;

use crate::error::ApiError;

/// Platform-agnostic secure secret storage contract.
/// On Windows, implemented via Win32 DPAPI (`CryptProtectData` / `CryptUnprotectData`)
/// inside `cineinsight-win-sys`.
pub trait CredentialVault: Send + Sync {
    fn save(&self, account: &str, secret: &str) -> Result<(), ApiError>;
    fn load(&self, account: &str) -> Result<Option<String>, ApiError>;
    fn delete(&self, account: &str) -> Result<(), ApiError>;

    fn token_account(&self, profile_id: &str) -> String {
        format!("token.{profile_id}")
    }

    fn session_account(&self, profile_id: &str) -> String {
        format!("session.{profile_id}")
    }
}

/// Thread-safe in-memory vault used for tests and non-Windows dev builds.
#[derive(Debug, Default)]
pub struct InMemoryVault {
    entries: RwLock<HashMap<String, String>>,
}

impl InMemoryVault {
    pub fn new() -> Self {
        Self::default()
    }
}

impl CredentialVault for InMemoryVault {
    fn save(&self, account: &str, secret: &str) -> Result<(), ApiError> {
        let trimmed = secret.trim();
        let mut guard = self
            .entries
            .write()
            .map_err(|e| ApiError::Vault(e.to_string()))?;
        if trimmed.is_empty() {
            guard.remove(account);
        } else {
            guard.insert(account.to_string(), trimmed.to_string());
        }
        Ok(())
    }

    fn load(&self, account: &str) -> Result<Option<String>, ApiError> {
        let guard = self
            .entries
            .read()
            .map_err(|e| ApiError::Vault(e.to_string()))?;
        Ok(guard.get(account).cloned())
    }

    fn delete(&self, account: &str) -> Result<(), ApiError> {
        let mut guard = self
            .entries
            .write()
            .map_err(|e| ApiError::Vault(e.to_string()))?;
        guard.remove(account);
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn in_memory_vault_roundtrip() {
        let vault = InMemoryVault::new();
        let key = vault.token_account("remote-1");
        assert_eq!(key, "token.remote-1");
        assert_eq!(vault.load(&key).unwrap(), None);

        vault.save(&key, "  secret-abc  ").unwrap();
        assert_eq!(vault.load(&key).unwrap().as_deref(), Some("secret-abc"));

        vault.delete(&key).unwrap();
        assert_eq!(vault.load(&key).unwrap(), None);
    }
}
