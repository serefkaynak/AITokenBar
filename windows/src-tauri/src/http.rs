//! Blocking HTTP GET for the sources. Only ever called from a blocking task.
use crate::provider::ProviderError;
use std::sync::OnceLock;

fn client() -> &'static reqwest::blocking::Client {
    static CLIENT: OnceLock<reqwest::blocking::Client> = OnceLock::new();
    CLIENT.get_or_init(|| {
        reqwest::blocking::Client::builder().timeout(std::time::Duration::from_secs(30)).build().expect("HTTP client")
    })
}

pub fn get(url: &str, headers: &[(&str, &str)]) -> Result<Vec<u8>, ProviderError> {
    get_query(url, &[], headers)
}

/// `query`: parameters added to the URL, encoded as needed.
pub fn get_query(url: &str, query: &[(&str, String)], headers: &[(&str, &str)]) -> Result<Vec<u8>, ProviderError> {
    let mut request = client().get(url).query(query);
    for (name, value) in headers {
        request = request.header(*name, *value);
    }
    // `without_url`: an error message must never carry a URL with a key in it.
    let response = request.send().map_err(|e| ProviderError::Network(e.without_url().to_string()))?;
    let status = response.status().as_u16();
    let body = response.bytes().map_err(|e| ProviderError::Network(e.without_url().to_string()))?;
    if !(200..300).contains(&status) {
        return Err(ProviderError::Http(status, String::from_utf8_lossy(&body[..body.len().min(300)]).into_owned()));
    }
    Ok(body.to_vec())
}
