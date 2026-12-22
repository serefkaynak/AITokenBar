//! API keys the user enters, kept in the Windows Credential Manager (the Keychain on a Mac).
use crate::provider::ProviderId;
use std::collections::HashMap;
use std::sync::{Mutex, OnceLock};

const SERVICE: &str = "com.serefkaynak.aitokenbar";

/// Read once and kept in memory: the store is not asked again on every refresh.
fn cache() -> &'static Mutex<HashMap<ProviderId, Option<String>>> {
    static CACHE: OnceLock<Mutex<HashMap<ProviderId, Option<String>>>> = OnceLock::new();
    CACHE.get_or_init(|| Mutex::new(HashMap::new()))
}

pub fn get(id: ProviderId) -> Option<String> {
    let mut cache = cache().lock().unwrap();
    cache
        .entry(id)
        .or_insert_with(|| keyring::Entry::new(SERVICE, id.key()).ok()?.get_password().ok().filter(|s| !s.is_empty()))
        .clone()
}

/// Stores the key; an empty value removes it.
pub fn set(id: ProviderId, value: &str) -> Result<(), String> {
    let value = value.trim();
    let entry = keyring::Entry::new(SERVICE, id.key()).map_err(|e| e.to_string())?;
    if value.is_empty() {
        match entry.delete_credential() {
            Ok(()) | Err(keyring::Error::NoEntry) => {}
            Err(e) => return Err(e.to_string()),
        }
        cache().lock().unwrap().insert(id, None);
    } else {
        entry.set_password(value).map_err(|e| e.to_string())?;
        cache().lock().unwrap().insert(id, Some(value.to_string()));
    }
    Ok(())
}
