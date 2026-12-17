//! Shaviyani Courts Support: built-in server settings and install on first run.

use hbb_common::{config, log};

const RENDEZVOUS_SERVER: &str = "217.216.38.123";
const SERVER_KEY: &str = "tCUvGIFO6SERVONEXcwBjHvvvS1mYEZQmYPTZcJ3sCU=";
/// scs-api: mCourts ID sign-in, court PC list and shared address book.
const API_SERVER: &str = "https://support.mcourts.link";
const INSTALL_ARG: &str = "--scs-install";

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
