//! Shaviyani Courts Support: built-in server settings and install on first run.

use hbb_common::{config, log};

const RENDEZVOUS_SERVER: &str = "217.216.38.123";
const SERVER_KEY: &str = "tCUvGIFO6SERVONEXcwBjHvvvS1mYEZQmYPTZcJ3sCU=";
/// scs-api: mCourts ID sign-in, court PC list and shared address book.
const API_SERVER: &str = "https://support.mcourts.link";
const INSTALL_ARG: &str = "--scs-install";

/// Our own release number. Raise it for every installer published with publish.sh;
/// installed PCs update themselves when support.mcourts.link/version.json has a higher one.
/// (The RustDesk version, 1.5.5, stays as it is.)
pub const BUILD: u64 = 2;
const RELEASE_INFO_URL: &str = "https://support.mcourts.link/version.json";
const DOWNLOAD_URL: &str = "https://support.mcourts.link/download";
/// How often the installed service looks for a new release.
pub const UPDATE_CHECK_INTERVAL: std::time::Duration = std::time::Duration::from_secs(4 * 60 * 60);

/// A release newer than this build, as published in version.json.
pub struct Release {
    pub build: u64,
    pub size: u64,
    pub sha256: String,
    pub url: &'static str,
}

/// Reads version.json. Returns a release only when its build is newer than ours.
pub fn newer_release() -> hbb_common::ResultType<Option<Release>> {
    let client = crate::hbbs_http::create_http_client_with_url_strict(RELEASE_INFO_URL)?;
    let resp = client.get(RELEASE_INFO_URL).send()?;
    if !resp.status().is_success() {
        hbb_common::bail!("version.json: HTTP {}", resp.status());
    }
    let v: serde_json::Value = serde_json::from_str(&resp.text()?)?;
    let build = v["build"].as_u64().unwrap_or(1);
    if build <= BUILD {
        return Ok(None);
    }
    let size = v["size"].as_u64().unwrap_or(0);
    let sha256 = v["sha256"].as_str().unwrap_or_default().to_lowercase();
    if size == 0 || size > 512 * 1024 * 1024 || sha256.len() != 64 || !sha256.chars().all(|c| c.is_ascii_hexdigit()) {
        hbb_common::bail!("version.json has no valid size/sha256 for build {}", build);
    }
    Ok(Some(Release { build, size, sha256, url: DOWNLOAD_URL }))
}

/// Locks the client to the court server and hides what staff do not need.
/// Setting the server as an option (not only the compiled-in default) is what makes
/// the app stop treating itself as using the public RustDesk server.
pub fn apply_builtin_settings() {
    if let Ok(mut s) = config::OVERWRITE_SETTINGS.write() {
        s.insert("custom-rendezvous-server".to_owned(), RENDEZVOUS_SERVER.to_owned());
        s.insert("key".to_owned(), SERVER_KEY.to_owned());
        s.insert("api-server".to_owned(), API_SERVER.to_owned());
    }
    if let Ok(mut s) = config::BUILTIN_SETTINGS.write() {
        for k in [
            "hide-powered-by-me",
            "hide-server-settings",
            "hide-proxy-settings",
            "hide-websocket-settings",
            "hide-account-password-login",
        ] {
            s.insert(k.to_owned(), "Y".to_owned());
        }
    }
}

/// Installs the app the first time the downloaded file is opened, instead of showing
/// an Install button. Windows still asks once for administrator approval (UAC); that
/// cannot be skipped. Returns true when this process should exit.
#[cfg(windows)]
pub fn install_on_first_run(args: &[String]) -> bool {
    use crate::platform::windows as w;
    if args.first().map(|a| a == INSTALL_ARG).unwrap_or(false) {
        if let Err(e) = w::install_me(w::get_silent_install_options(None), String::new(), false, false) {
            log::error!("Install on first run failed: {}", e);
        }
        return true;
    }
    if !args.is_empty() || config::is_disable_installation() || w::is_installed() {
        return false;
    }
    // If the person declines UAC, keep running as a portable app.
    matches!(w::elevate(INSTALL_ARG), Ok(true))
}
