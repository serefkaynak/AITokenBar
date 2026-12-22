//! Updates through GitHub Releases: asks for the latest release, downloads the Windows installer and runs it.
//! No dependency. The download is made over HTTPS from this repository only; like the Mac app there is no
//! separate signature check.
use serde_json::Value;

pub const REPO: &str = "serefkaynak/AITokenBar";

#[derive(Debug, Clone, PartialEq)]
pub struct Release {
    pub version: String,
    pub url: String,
}

pub fn current() -> &'static str {
    env!("CARGO_PKG_VERSION")
}

/// Compares version numbers part by part: "1.10" is newer than "1.9".
pub fn is_newer(a: &str, b: &str) -> bool {
    let parts = |v: &str| v.split('.').map(|p| p.chars().take_while(char::is_ascii_digit).collect::<String>().parse::<u64>().unwrap_or(0)).collect::<Vec<_>>();
    let (mut a, mut b) = (parts(a), parts(b));
    let len = a.len().max(b.len());
    a.resize(len, 0);
    b.resize(len, 0);
    a > b
}

/// Reads the release info. Some when the release is newer than `current` and carries a Windows installer.
pub fn parse(data: &[u8], current: &str) -> Result<Option<Release>, String> {
    let root: Value = serde_json::from_slice(data).map_err(|_| crate::i18n::t("Could not read the release info."))?;
    let tag = root.get("tag_name").and_then(Value::as_str).ok_or_else(|| crate::i18n::t("Could not read the release info."))?;
    let latest = tag.strip_prefix('v').unwrap_or(tag);
    let prefix = format!("https://github.com/{REPO}/releases/download/");
    let installer = root.get("assets").and_then(Value::as_array).into_iter().flatten().find_map(|asset| {
        let name = asset.get("name")?.as_str()?.to_lowercase();
        let url = asset.get("browser_download_url")?.as_str()?;
        (name.ends_with("-setup.exe") && url.starts_with(&prefix)).then(|| url.to_string())
    });
    Ok(match installer {
        Some(url) if is_newer(latest, current) => Some(Release { version: latest.to_string(), url }),
        _ => None,
    })
}

/// Asks GitHub for the latest release. Blocks.
pub fn check() -> Result<Option<Release>, String> {
    let url = format!("https://api.github.com/repos/{REPO}/releases/latest");
    let data = crate::http::get(&url, &[("Accept", "application/vnd.github+json"), ("User-Agent", "AITokenBar")]).map_err(|e| e.to_string())?;
    parse(&data, current())
}

/// Downloads the installer and starts it; the caller then quits the app so the installer can replace it.
/// The installer runs without questions and starts the new version when it is done. Blocks.
pub fn install(release: &Release) -> Result<(), String> {
    if !cfg!(windows) {
        return Err("Updates are installed only on Windows.".into());
    }
    let data = crate::http::get(&release.url, &[("User-Agent", "AITokenBar")]).map_err(|_| crate::i18n::t("Download failed."))?;
    // A Windows program starts with "MZ"; anything else (an error page) is not run.
    if !data.starts_with(b"MZ") {
        return Err(crate::i18n::t("The downloaded package is not the expected app."));
    }
    let dir = std::env::temp_dir().join(format!("AITokenBar-update-{}", std::process::id()));
    std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let file = dir.join(format!("AI-Token-Bar-{}-setup.exe", release.version));
    std::fs::write(&file, data).map_err(|e| e.to_string())?;
    // /P: progress only, no questions. /R: start the app again afterwards.
    std::process::Command::new(&file).args(["/P", "/R"]).spawn().map(|_| ()).map_err(|e| e.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn compares_versions_numerically() {
        assert!(is_newer("1.10", "1.9"));
        assert!(is_newer("1.32.1", "1.32"));
        assert!(!is_newer("1.32", "1.32"));
        assert!(!is_newer("1.9", "1.10"));
        assert!(is_newer("2", "1.99"));
    }

    #[test]
    fn offers_only_a_newer_release_with_a_windows_installer() {
        let release = |tag: &str, asset: &str, url: &str| format!(r#"{{"tag_name":"{tag}","assets":[{{"name":"AITokenBar.dmg","browser_download_url":"https://github.com/serefkaynak/AITokenBar/releases/download/{tag}/AITokenBar.dmg"}},{{"name":"{asset}","browser_download_url":"{url}"}}]}}"#);
        let good = "https://github.com/serefkaynak/AITokenBar/releases/download/v1.40/AI.Token.Bar_1.40_x64-setup.exe";
        assert_eq!(parse(release("v1.40", "AI.Token.Bar_1.40_x64-setup.exe", good).as_bytes(), "1.32").unwrap(), Some(Release { version: "1.40".into(), url: good.into() }));
        assert_eq!(parse(release("v1.40", "AI.Token.Bar_1.40_x64-setup.exe", good).as_bytes(), "1.40").unwrap(), None);
        // Only a Mac download: nothing to offer on Windows.
        assert_eq!(parse(release("v1.40", "notes.txt", good).as_bytes(), "1.32").unwrap(), None);
        // An installer hosted somewhere else is not taken.
        assert_eq!(parse(release("v1.40", "x-setup.exe", "https://example.com/x-setup.exe").as_bytes(), "1.32").unwrap(), None);
        assert!(parse(b"{}", "1.0").is_err());
    }
}
