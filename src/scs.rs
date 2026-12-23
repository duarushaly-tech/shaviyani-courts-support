//! Shaviyani Courts Support: built-in server settings and install on first run.

use hbb_common::{config, log};

const RENDEZVOUS_SERVER: &str = "217.216.38.123";
const SERVER_KEY: &str = "tCUvGIFO6SERVONEXcwBjHvvvS1mYEZQmYPTZcJ3sCU=";
/// scs-api: mCourts ID sign-in, court PC list and shared address book.
const API_SERVER: &str = "https://support.mcourts.link";
const INSTALL_ARG: &str = "--scs-install";

/// Shaviyani Courts Support version, shown in About, in Windows "Installed apps" and on
/// support.mcourts.link. Change it with `bash /c/scs/bump.sh X.Y.Z` before each release;
/// installed PCs update themselves when version.json has a higher one.
/// The RustDesk base version (crate::VERSION, 1.5.5) is left alone: peers and the
/// server use it to decide which features the other side supports.
pub const VERSION: &str = "1.1.0";

/// VERSION as one number for comparing releases: 1.2.3 is 10203.
/// Builds before 1.0.3 compare only this "build" field (they were build 1 and 2).
pub fn build_number(version: &str) -> u64 {
    let p: Vec<u64> = version.split('.').map(|x| x.trim().parse().unwrap_or(0)).collect();
    p.first().copied().unwrap_or(0) * 10000 + p.get(1).copied().unwrap_or(0) * 100 + p.get(2).copied().unwrap_or(0)
}
const RELEASE_INFO_URL: &str = "https://support.mcourts.link/version.json";
const DOWNLOAD_URL: &str = "https://support.mcourts.link/download";
/// How often the installed service looks for a new release.
pub const UPDATE_CHECK_INTERVAL: std::time::Duration = std::time::Duration::from_secs(4 * 60 * 60);

/// A release newer than this build, as published in version.json.
pub struct Release {
    pub version: String,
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
    if build <= build_number(VERSION) {
        return Ok(None);
    }
    let size = v["size"].as_u64().unwrap_or(0);
    let sha256 = v["sha256"].as_str().unwrap_or_default().to_lowercase();
    if size == 0 || size > 512 * 1024 * 1024 || sha256.len() != 64 || !sha256.chars().all(|c| c.is_ascii_hexdigit()) {
        hbb_common::bail!("version.json has no valid size/sha256 for build {}", build);
    }
    let version = v["version"].as_str().unwrap_or_default().to_owned();
    Ok(Some(Release { version, build, size, sha256, url: DOWNLOAD_URL }))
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

/// Set to "Y" by the main window while someone is signed in with mCourts (lib/scs/scs_account.dart).
/// Anything else, also on a PC where nobody has signed in yet, means signed out.
const SIGNED_IN_OPTION: &str = "scs-signed-in";
/// What the person trying to connect sees when this PC is signed out.
pub const SIGNED_OUT_MSG: &str = "This PC is signed out of mCourts";

/// A signed-out PC takes no connections, whatever password is given.
pub fn is_signed_in() -> bool {
    config::Config::get_option(SIGNED_IN_OPTION) == "Y"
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
