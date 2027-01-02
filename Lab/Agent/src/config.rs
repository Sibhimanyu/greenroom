//! Where things live, and the names the agent installs under. Nothing here touches the system.

#[cfg(unix)]
use std::path::Path;
use std::path::PathBuf;

use anyhow::Result;
use serde::{Deserialize, Serialize};

pub const DEFAULT_PORT: u16 = 8770; // clear of the phone camera's 8742 / 8743
pub const SERVICE_LABEL: &str = "com.sibhimanyu.greenroom.lab.agent";
pub const HELPER_LABEL: &str = "com.sibhimanyu.greenroom.lab.helper";
pub const SERVICE_TYPE: &str = "_greenroomlab._tcp.local.";
#[cfg(unix)]
pub const SERVICE_STATE_DIR: &str = "/Library/Application Support/Greenroom Lab Agent";
#[cfg(unix)]
pub const SERVICE_RUN_DIR: &str = "/var/run/greenroomlab";
#[cfg(unix)]
pub const SERVICE_LOG: &str = "/var/log/greenroomlab-agent.log";
#[cfg(windows)]
pub const SERVICE_STATE_DIR: &str = r"C:\ProgramData\Greenroom Lab";
#[cfg(windows)]
pub const SERVICE_LOG: &str = r"C:\ProgramData\Greenroom Lab\agent.log";

/// Everything the agent keeps, in one folder.
#[derive(Debug, Clone)]
pub struct StateDir {
    pub root: PathBuf,
}

impl StateDir {
    pub fn new(root: impl Into<PathBuf>) -> Self {
        StateDir { root: root.into() }
    }

    /// Running as the system service: a root-only folder.
    pub fn service() -> Self {
        StateDir::new(SERVICE_STATE_DIR)
    }

    /// Running as an ordinary user (development, tests): `%LOCALAPPDATA%\Greenroom Lab Agent\`.
    #[cfg(windows)]
    pub fn user() -> Self {
        let home = std::env::var_os("LOCALAPPDATA").map(PathBuf::from).unwrap_or_else(|| PathBuf::from("."));
        StateDir::new(home.join("Greenroom Lab Agent"))
    }

    /// Running as an ordinary user (development, tests): `~/Library/Application Support/Greenroom Lab Agent/`.
    #[cfg(unix)]
    pub fn user() -> Self {
        let home = std::env::var_os("HOME").map(PathBuf::from).unwrap_or_else(|| PathBuf::from("."));
        StateDir::new(home.join("Library/Application Support/Greenroom Lab Agent"))
    }

    pub fn trust_file(&self) -> PathBuf {
        self.root.join("trust.json")
    }
    /// Which lab this computer is in (`lab.rs`); no file means none.
    pub fn lab_file(&self) -> PathBuf {
        self.root.join("lab.json")
    }
    /// What the lab has asked of it, and was answered (`care.rs`); kept only while in a lab.
    pub fn care_file(&self) -> PathBuf {
        self.root.join("care.json")
    }
    pub fn device_file(&self) -> PathBuf {
        self.root.join("device.json")
    }
    /// A pipe of this folder's own (pipes are not files, so the folder is hashed into the name).
    #[cfg(windows)]
    fn pipe(&self, kind: &str) -> PathBuf {
        use sha2::Digest;
        let tag = hex::encode(&sha2::Sha256::digest(self.root.as_os_str().as_encoded_bytes())[..4]);
        PathBuf::from(format!(r"\\.\pipe\greenroomlab-{kind}-{tag}"))
    }
    #[cfg(windows)]
    pub fn helper_socket(&self) -> PathBuf {
        self.pipe("helper")
    }
    #[cfg(windows)]
    pub fn admin_socket(&self) -> PathBuf {
        self.pipe("admin")
    }
    /// Where the session helper connects.
    #[cfg(unix)]
    pub fn helper_socket(&self) -> PathBuf {
        self.root.join("helper.sock")
    }
    /// Where `grlab pair|status|unpair` talk to the running agent.
    #[cfg(unix)]
    pub fn admin_socket(&self) -> PathBuf {
        self.root.join("admin.sock")
    }
    /// Recordings (`record/`). The service's are beside its state folder, so `uninstall --purge` leaves them.
    pub fn recordings_dir(&self) -> PathBuf {
        if self.root == std::path::Path::new(SERVICE_STATE_DIR) {
            return PathBuf::from(format!("{SERVICE_STATE_DIR} Recordings"));
        }
        self.root.join("recordings")
    }
    pub fn log_file(&self) -> PathBuf {
        self.root.join("agent.log")
    }
    /// The lab's policy, written by hand (`key = value` lines).
    pub fn config_file(&self) -> PathBuf {
        self.root.join("config")
    }
}

/// The socket paths when installed as a service (a root-owned run folder).
#[cfg(windows)]
pub fn service_helper_socket() -> PathBuf {
    PathBuf::from(r"\\.\pipe\greenroomlab-helper")
}
#[cfg(windows)]
pub fn service_admin_socket() -> PathBuf {
    PathBuf::from(r"\\.\pipe\greenroomlab-admin")
}
#[cfg(unix)]
pub fn service_helper_socket() -> PathBuf {
    Path::new(SERVICE_RUN_DIR).join("helper.sock")
}
#[cfg(unix)]
pub fn service_admin_socket() -> PathBuf {
    Path::new(SERVICE_RUN_DIR).join("admin.sock")
}

/// What the lab has decided for its machines, read from the `config` file each time a capture starts.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Policy {
    /// Start the screen and sound again after the person at the Mac presses "Stop Sharing".
    pub resume_after_user_stop: bool,
    /// Turn Wi-Fi back on and rejoin when it is switched off, disabled or dropped (6.21).
    pub keep_network_on: bool,
    /// Keep the device on the network it was on with its paired host (6.21).
    pub lock_network: bool,
}

impl Default for Policy {
    fn default() -> Self {
        Policy { resume_after_user_stop: true, keep_network_on: true, lock_network: true }
    }
}

impl Policy {
    pub fn load(dir: &StateDir) -> Policy {
        std::fs::read_to_string(dir.config_file()).map(|t| Policy::parse(&t)).unwrap_or_default()
    }

    /// `#` starts a comment; unknown keys are ignored. A value that is not a yes counts as a no: a mistyped setting
    /// must not override the choice of the person at the Mac.
    pub fn parse(text: &str) -> Policy {
        let mut p = Policy::default();
        for line in text.lines() {
            let line = line.split('#').next().unwrap_or("");
            if let Some((key, value)) = line.split_once('=') {
                let yes = matches!(value.trim().to_ascii_lowercase().as_str(), "true" | "yes" | "on" | "1");
                match key.trim() {
                    "resume_after_user_stop" => p.resume_after_user_stop = yes,
                    "keep_network_on" => p.keep_network_on = yes,
                    "lock_network" => p.lock_network = yes,
                    _ => {}
                }
            }
        }
        p
    }
}

/// What the agent calls itself. The id is random and meaningless; the name is the admin's label.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct DeviceInfo {
    pub device_id: String,
    pub name: String,
    /// The last `--name` applied, so a restart with the same flag does not undo a name the tester typed.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub flag_name: Option<String>,
}

impl DeviceInfo {
    pub fn load_or_create(dir: &StateDir, name_override: Option<&str>) -> Result<DeviceInfo> {
        let path = dir.device_file();
        if let Ok(bytes) = std::fs::read(&path) {
            let mut info: DeviceInfo = serde_json::from_slice(&bytes)?;
            if let Some(n) = name_override {
                if info.flag_name.as_deref() != Some(n) {
                    info.name = n.to_string();
                    info.flag_name = Some(n.to_string());
                    info.save(dir)?;
                }
            }
            return Ok(info);
        }
        std::fs::create_dir_all(&dir.root)?;
        let mut id = [0u8; 8];
        rand::RngCore::fill_bytes(&mut rand::thread_rng(), &mut id);
        let name = name_override.map(str::to_string).unwrap_or_else(|| gethostname::gethostname().to_string_lossy().into_owned());
        let info = DeviceInfo { device_id: hex::encode(id), name, flag_name: name_override.map(str::to_string) };
        info.save(dir)?;
        Ok(info)
    }

    pub fn save(&self, dir: &StateDir) -> Result<()> {
        std::fs::write(dir.device_file(), serde_json::to_vec_pretty(self)?)?;
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn default_port_clears_the_phone_camera() {
        const { assert!(DEFAULT_PORT != 8742 && DEFAULT_PORT != 8743) };
    }

    #[test]
    fn the_resume_policy_is_on_unless_the_file_says_otherwise() {
        let d = tempfile::tempdir().unwrap();
        let dir = StateDir::new(d.path());
        assert!(Policy::load(&dir).resume_after_user_stop, "no file");
        for (text, expected) in [
            ("", true),
            ("# resume_after_user_stop = false\n", true),
            ("resume_after_user_stop = false\n", false),
            ("  resume_after_user_stop=OFF  # tester's choice\n", false),
            ("resume_after_user_stop = flase\n", false),
            ("resume_after_user_stop = false\nresume_after_user_stop = true\n", true),
            ("something_else = 1\n", true),
        ] {
            std::fs::write(dir.config_file(), text).unwrap();
            assert_eq!(Policy::load(&dir).resume_after_user_stop, expected, "{text:?}");
        }
    }

    #[test]
    fn keeping_the_network_on_is_the_default() {
        assert!(Policy::parse("").keep_network_on);
        let p = Policy::parse("keep_network_on = false\n");
        assert!(!p.keep_network_on && p.resume_after_user_stop && p.lock_network);
        assert!(!Policy::parse("lock_network=false\n").lock_network);
    }

    #[cfg(unix)]
    #[test]
    fn user_dir_is_under_application_support() {
        assert!(StateDir::user().root.ends_with("Library/Application Support/Greenroom Lab Agent"));
        assert_eq!(StateDir::service().root, Path::new(SERVICE_STATE_DIR));
    }

    #[test]
    fn device_info_is_stable_and_renamable() {
        let d = tempfile::tempdir().unwrap();
        let dir = StateDir::new(d.path());
        let a = DeviceInfo::load_or_create(&dir, Some("Lab Mac 1")).unwrap();
        let b = DeviceInfo::load_or_create(&dir, None).unwrap();
        assert_eq!(a, b);
        assert_eq!(a.device_id.len(), 16);
        let c = DeviceInfo::load_or_create(&dir, Some("Lab Mac 2")).unwrap();
        assert_eq!(c.device_id, a.device_id);
        assert_eq!(c.name, "Lab Mac 2");
    }

    #[test]
    fn a_name_the_tester_typed_survives_a_restart_with_the_same_flag() {
        let d = tempfile::tempdir().unwrap();
        let dir = StateDir::new(d.path());
        let mut a = DeviceInfo::load_or_create(&dir, Some("Lab Mac 1")).unwrap();
        a.name = "Grace\u{2019}s MacBook".into();
        a.save(&dir).unwrap();
        assert_eq!(DeviceInfo::load_or_create(&dir, Some("Lab Mac 1")).unwrap().name, a.name);
        assert_eq!(DeviceInfo::load_or_create(&dir, Some("Lab Mac 9")).unwrap().name, "Lab Mac 9", "a new flag wins");
    }

    #[test]
    fn the_services_recordings_are_not_inside_what_a_purge_removes() {
        let recordings = StateDir::new(SERVICE_STATE_DIR).recordings_dir();
        assert!(!recordings.starts_with(SERVICE_STATE_DIR), "{}", recordings.display());
        assert_eq!(recordings.parent(), std::path::Path::new(SERVICE_STATE_DIR).parent());
        assert_eq!(StateDir::new("/tmp/x").recordings_dir(), std::path::Path::new("/tmp/x/recordings"));
    }
}

/// The service's log is not left to grow: past this it is put beside as `.old` and started again.
pub const LOG_MAX_BYTES: u64 = 5_000_000;

/// Looks at `log` once. It is written by appending (launchd, or the Windows service), so emptying it is safe.
pub fn keep_log_bounded(log: &std::path::Path, max: u64) {
    if std::fs::metadata(log).is_ok_and(|m| m.is_file() && m.len() > max) {
        let mut old = log.as_os_str().to_owned();
        old.push(".old");
        let _ = std::fs::copy(log, old);
        let _ = std::fs::OpenOptions::new().write(true).open(log).and_then(|f| f.set_len(0));
    }
}

/// `keep_log_bounded`, now and every minute, for as long as the process runs.
pub fn watch_log(log: std::path::PathBuf) {
    std::thread::spawn(move || loop {
        keep_log_bounded(&log, LOG_MAX_BYTES);
        std::thread::sleep(std::time::Duration::from_secs(60));
    });
}
