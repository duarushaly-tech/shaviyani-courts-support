//! Shaviyani Courts Support: built-in server settings and install on first run.

use hbb_common::{config, log};

const RENDEZVOUS_SERVER: &str = "217.216.38.123";
const SERVER_KEY: &str = "tCUvGIFO6SERVONEXcwBjHvvvS1mYEZQmYPTZcJ3sCU=";
/// scs-api: mCourts ID sign-in, court PC list and shared address book.
const API_SERVER: &str = "https://support.mcourts.link";
const INSTALL_ARG: &str = "--scs-install";
const SERVICE_ARG: &str = "--scs-service";
/// Set for the installed app when the downloaded file opens it, so it never does so again.
const HANDED_OVER_ENV: &str = "SCS_HANDED_OVER";

/// Shaviyani Courts Support version, shown in About, in Windows "Installed apps" and on
/// support.mcourts.link. Change it with `bash /c/scs/bump.sh X.Y.Z` before each release;
/// installed PCs update themselves when version.json has a higher one.
/// The RustDesk base version (crate::VERSION, 1.5.5) is left alone: peers and the
/// server use it to decide which features the other side supports.
pub const VERSION: &str = "1.5.0";

/// VERSION as one number for comparing releases: 1.2.3 is 10203.
/// Builds before 1.0.3 compare only this "build" field (they were build 1 and 2).
pub fn build_number(version: &str) -> u64 {
    let p: Vec<u64> = version.split('.').map(|x| x.trim().parse().unwrap_or(0)).collect();
    p.first().copied().unwrap_or(0) * 10000 + p.get(1).copied().unwrap_or(0) * 100 + p.get(2).copied().unwrap_or(0)
}
const RELEASE_INFO_URL: &str = "https://support.mcourts.link/version.json";
const DOWNLOAD_URL: &str = "https://support.mcourts.link/download";
/// How often the installed service looks for a new release.
pub const UPDATE_CHECK_INTERVAL: std::time::Duration = std::time::Duration::from_secs(15 * 60);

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

/// Installs the app when the downloaded file is opened, instead of showing an Install
/// button: also over an older copy, or one whose background service is missing. With a good
/// copy already there it opens that one. An installed app without its service puts the
/// service back. Windows still asks for administrator approval (UAC); that cannot be
/// skipped. Returns true when this process should exit.
#[cfg(windows)]
pub fn install_on_first_run(args: &[String]) -> bool {
    use crate::platform::windows as w;
    match args.first().map(|a| a.as_str()) {
        Some(INSTALL_ARG) => {
            if let Err(e) = w::install_me(w::get_silent_install_options(None), String::new(), false, false) {
                log::error!("Install on first run failed: {}", e);
                w::open_installed_app();
            }
            return true;
        }
        Some(SERVICE_ARG) => {
            // Ends this process itself when it succeeds.
            w::install_service();
            log::error!("The service could not be installed");
            w::open_installed_app();
            return true;
        }
        Some(_) => return false,
        None => {}
    }
    if config::is_disable_installation() || std::env::var_os(HANDED_OVER_ENV).is_some() {
        return false;
    }
    // Someone may have stopped the service on purpose, in the settings.
    let service_missing =
        !w::is_installed_daemon() && config::Config::get_option("stop-service") != "Y";
    // If the person declines UAC, keep running; the Install card stays as a reminder.
    if w::is_cur_exe_the_installed() {
        return service_missing && matches!(w::elevate(SERVICE_ARG), Ok(true));
    }
    if !w::is_installed() || service_missing || crate::ui_interface::is_installed_lower_version() {
        return matches!(w::elevate(INSTALL_ARG), Ok(true));
    }
    let (_, _, _, exe) = w::get_install_info();
    std::process::Command::new(exe)
        .env(HANDED_OVER_ENV, "1")
        .env_remove(crate::common::PORTABLE_APPNAME_RUNTIME_ENV_KEY)
        .spawn()
        .is_ok()
}

/// While nobody is signed in, the tray opens the app: soon after Windows starts, then this often.
#[cfg(windows)]
const SIGN_IN_REMINDER: std::time::Duration = std::time::Duration::from_secs(30 * 60);
const INVITE_CHECK_INTERVAL: std::time::Duration = std::time::Duration::from_secs(8);

/// Runs in the tray program, which is there also while the app window is closed: shows a
/// Windows notification for every new invite and for everyone who wants to connect to this PC.
/// A click on it opens the app, where it waits. When the server no longer accepts the sign-in,
/// this PC becomes signed out, also while the app window is closed. While signed out it opens
/// the app now and then: there the sign-in of SFS or MEMS is taken over, or the person signs in.
#[cfg(windows)]
pub fn watch_invites() {
    std::thread::spawn(|| {
        if let Err(e) = register_notification_name() {
            log::error!("Notification name not registered: {}", e);
        }
        let mut seen = std::collections::HashSet::<String>::new();
        let mut ended_token = String::new();
        let mut remind_at = std::time::Instant::now() + std::time::Duration::from_secs(30);
        let mut told_sfs = String::new();
        loop {
            // From the file: the main window, another process, signs in and out.
            let token = config::LocalConfig::get_option_from_file("access_token");
            tell_sfs(!token.is_empty() && token != ended_token, &mut told_sfs);
            std::thread::sleep(INVITE_CHECK_INTERVAL);
            let token = config::LocalConfig::get_option_from_file("access_token");
            if token.is_empty() || token == ended_token {
                if std::time::Instant::now() >= remind_at {
                    remind_at = std::time::Instant::now() + SIGN_IN_REMINDER;
                    if let Err(e) = crate::run_me::<&str>(vec![]) {
                        log::error!("The app did not open for signing in: {}", e);
                    }
                }
                continue;
            }
            remind_at = std::time::Instant::now() + SIGN_IN_REMINDER;
            match waiting_for_me(&token) {
                Ok(Some(list)) => {
                    for w in &list {
                        if !seen.contains(&w.id) {
                            notify(w);
                        }
                    }
                    seen = list.into_iter().map(|w| w.id).collect();
                }
                Ok(None) => {
                    // Not when someone signed in again meanwhile.
                    if config::LocalConfig::get_option_from_file("access_token") == token {
                        log::info!("The mCourts sign-in has ended: this PC is signed out");
                        if crate::ipc::get_options().get(SIGNED_IN_OPTION).map(|v| v.as_str()) == Some("Y") {
                            crate::ipc::set_option(SIGNED_IN_OPTION, "N"); // checked again next time
                        } else {
                            ended_token = token;
                        }
                    }
                }
                Err(e) => log::debug!("invites: {}", e),
            }
        }
    });
}

/// Tells the server that this PC is about to lose the app, so that nobody invites its user in vain.
/// Uninstalling goes on whatever the answer; if it is refused, the next reports undo this.
#[cfg(windows)]
pub fn tell_uninstalled() {
    let url = format!("{}/api/mc/uninstalled", API_SERVER);
    let body = serde_json::json!({
        "id": crate::ipc::get_id(),
        "uuid": crate::encode64(hbb_common::get_uuid()),
    });
    let sent = crate::hbbs_http::create_http_client_with_url_strict(&url).and_then(|c| {
        Ok(c.post(&url)
            .header("Content-Type", "application/json")
            .body(body.to_string())
            .timeout(std::time::Duration::from_secs(5))
            .send()?)
    });
    if let Err(e) = sent {
        log::warn!("The server was not told about the uninstall: {}", e);
    }
}

/// People connected to this PC now (counted in tray.rs).
#[cfg(windows)]
pub static SESSIONS: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);

/// For the "Remote support" part of the SFS app (SupportState.cs there): who is signed in here and
/// how many people are connected. Written when it changes; that this app runs at all SFS sees from
/// the tray's own mutex.
#[cfg(windows)]
fn tell_sfs(signed_in: bool, told: &mut String) {
    let user: serde_json::Value = if signed_in {
        serde_json::from_str(&config::LocalConfig::get_option_from_file("user_info")).unwrap_or_default()
    } else {
        Default::default()
    };
    let field = |k: &str| user[k].as_str().unwrap_or_default().to_owned();
    let state = serde_json::json!({
        "signed_in": signed_in,
        "name": field("display_name"),
        "jin": field("name"),
        "sessions": SESSIONS.load(std::sync::atomic::Ordering::Relaxed),
    })
    .to_string();
    if state == *told {
        return;
    }
    let Some(dir) = std::env::var_os("LOCALAPPDATA") else {
        return;
    };
    let dir = std::path::Path::new(&dir).join("ShaviyaniCourtsSupport-offer");
    let tmp = dir.join("state.json.tmp");
    let written = std::fs::create_dir_all(&dir)
        .and_then(|_| std::fs::write(&tmp, &state))
        .and_then(|_| std::fs::rename(&tmp, dir.join("state.json")));
    match written {
        Ok(_) => *told = state,
        Err(e) => log::error!("State for SFS not written: {}", e),
    }
}

/// One icon beside the clock: while the SFS app shows this app in its own icon and window (it then
/// holds the mutex below), ours is hidden. Without SFS, or with an SFS from before 2.6.0, ours stays.
#[cfg(windows)]
pub struct SfsIcon {
    next: std::time::Instant,
    gone_since: std::time::Instant,
    shown: bool,
}

#[cfg(windows)]
impl SfsIcon {
    /// SFS is away for a moment when it updates itself, and starts later than we do with Windows.
    const WAIT: std::time::Duration = std::time::Duration::from_secs(20);
    const EVERY: std::time::Duration = std::time::Duration::from_secs(2);

    pub fn new() -> Self {
        let now = std::time::Instant::now();
        Self { next: now, gone_since: now, shown: false }
    }

    /// Whether our icon should be there now; None: nothing to do. Hiding is repeated, because
    /// Windows brings the icon back when its taskbar restarts.
    pub fn check(&mut self) -> Option<bool> {
        let now = std::time::Instant::now();
        if now < self.next {
            return None;
        }
        self.next = now + Self::EVERY;
        if Self::sfs_shows_us() {
            self.gone_since = now;
            self.shown = false;
            return Some(false);
        }
        // Shown once, or it would be added again and again.
        if self.shown || now.duration_since(self.gone_since) < Self::WAIT {
            return None;
        }
        self.shown = true;
        Some(true)
    }

    fn sfs_shows_us() -> bool {
        use winapi::um::{
            errhandlingapi::GetLastError, handleapi::CloseHandle, synchapi::OpenMutexW, winnt::SYNCHRONIZE,
        };
        let name: Vec<u16> = "Local\\mcourts-sfs-support\0".encode_utf16().collect();
        unsafe {
            let h = OpenMutexW(SYNCHRONIZE, 0, name.as_ptr());
            if h.is_null() {
                return GetLastError() == winapi::shared::winerror::ERROR_ACCESS_DENIED;
            }
            CloseHandle(h);
            true
        }
    }
}

#[cfg(windows)]
struct Waiting {
    id: String,
    title: &'static str,
    text: String,
}

/// Invites and connect requests for the person signed in here. None: the sign-in has ended.
#[cfg(windows)]
fn waiting_for_me(token: &str) -> hbb_common::ResultType<Option<Vec<Waiting>>> {
    let url = format!("{}/api/mc/invites", API_SERVER);
    let resp = crate::hbbs_http::create_http_client_with_url_strict(&url)?
        .get(&url)
        .header("Authorization", format!("Bearer {}", token))
        .timeout(std::time::Duration::from_secs(10))
        .send()?;
    if resp.status().as_u16() == 401 {
        return Ok(None);
    }
    if !resp.status().is_success() {
        hbb_common::bail!("HTTP {}", resp.status());
    }
    let v: serde_json::Value = serde_json::from_str(&resp.text()?)?;
    let field = |i: &serde_json::Value, k: &str| i[k].as_str().unwrap_or_default().to_owned();
    let mut list = vec![];
    for i in v["requests"].as_array().into_iter().flatten() {
        list.push(Waiting {
            id: field(i, "id"),
            title: "Someone wants to connect to this PC",
            text: format!("{} ({})", field(i, "name"), field(i, "jin")),
        });
    }
    for i in v["incoming"].as_array().into_iter().flatten() {
        list.push(Waiting {
            id: field(i, "id"),
            title: "Remote support invite",
            text: format!("{} ({}) invites you to PC {}", field(i, "name"), field(i, "jin"), field(i, "pc")),
        });
    }
    Ok(Some(list))
}

#[cfg(windows)]
fn notify(w: &Waiting) {
    use tauri_winrt_notification::{Duration, Sound, Toast};
    let shown = Toast::new(&crate::get_app_name())
        .title(w.title)
        .text1(&w.text)
        .text2("Click to open")
        .sound(Some(Sound::Default))
        .duration(Duration::Long)
        .on_activated(|| {
            crate::run_me::<&str>(vec![]).ok();
            Ok(())
        })
        .show();
    if let Err(e) = shown {
        log::error!("Notification not shown: {}", e);
    }
}

/// Windows shows this name and icon on the notifications.
#[cfg(windows)]
fn register_notification_name() -> std::io::Result<()> {
    let (key, _) = winreg::RegKey::predef(winreg::enums::HKEY_CURRENT_USER)
        .create_subkey(format!("Software\\Classes\\AppUserModelId\\{}", crate::get_app_name()))?;
    key.set_value("DisplayName", &"Shaviyani Courts Support")?;
    if let Some(dir) = std::env::current_exe()?.parent() {
        let icon = dir.join("data\\flutter_assets\\assets\\icon.png");
        key.set_value("IconUri", &icon.to_string_lossy().to_string())?;
    }
    Ok(())
}
