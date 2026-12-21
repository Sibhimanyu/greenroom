//! Installing the agent as a macOS service: a LaunchDaemon (root; pairing, network, shaping) and a
//! LaunchAgent for the session helper (in the logged-in user's session). Everything is built as a
//! list of `Step`s first, so `--dry-run` can print the plists and commands and tests can check them.
//! Executing a plan (`execute`) needs root and is NOT exercised by tests.

use std::fmt::Write as _;
use std::path::{Path, PathBuf};

use anyhow::{anyhow, Result};

use crate::config::{HELPER_LABEL, SERVICE_LABEL, SERVICE_LOG, SERVICE_STATE_DIR};
use crate::shaping::{clear_plan, Command, CommandRunner};

pub const INSTALL_DIR: &str = "/usr/local/libexec/greenroomlab";
pub const DAEMON_PLIST: &str = "/Library/LaunchDaemons/com.sibhimanyu.greenroom.lab.agent.plist";
pub const AGENT_PLIST: &str = "/Library/LaunchAgents/com.sibhimanyu.greenroom.lab.helper.plist";
pub const DEFAULT_HELPER: &str = "/usr/local/libexec/greenroomlab/GreenroomLabHelper.app/Contents/MacOS/GreenroomLabHelper";

#[derive(Debug, Clone)]
pub struct InstallOptions {
    /// The labagent binary to copy into place (normally `current_exe`).
    pub source_binary: PathBuf,
    pub helper_path: PathBuf,
    /// The logged-in user whose session gets the helper.
    pub console_uid: u32,
    /// Wired lab interface (`--wired`), Wi-Fi interface for shaping (`--wifi`).
    pub wired_interface: Option<String>,
    pub wifi_interface: Option<String>,
    pub device_name: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Step {
    MakeDir { path: PathBuf, mode: u32 },
    WriteFile { path: PathBuf, contents: String, mode: u32 },
    CopyFile { from: PathBuf, to: PathBuf, mode: u32 },
    RemoveFile { path: PathBuf },
    RemoveDir { path: PathBuf },
    Run(Command),
}

impl Step {
    pub fn display(&self) -> String {
        match self {
            Step::MakeDir { path, mode } => format!("mkdir -p {} (mode {:o})", path.display(), mode),
            Step::WriteFile { path, contents, mode } => {
                let mut s = format!("write {} (mode {:o}, root:wheel)\n", path.display(), mode);
                for l in contents.lines() {
                    let _ = writeln!(s, "    {l}");
                }
                s.trim_end().to_string()
            }
            Step::CopyFile { from, to, mode } => format!("copy {} -> {} (mode {:o})", from.display(), to.display(), mode),
            Step::RemoveFile { path } => format!("rm -f {}", path.display()),
            Step::RemoveDir { path } => format!("rm -rf {}", path.display()),
            Step::Run(c) => c.display(),
        }
    }
}

fn xml_escape(s: &str) -> String {
    s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;").replace('"', "&quot;")
}

fn plist(label: &str, args: &[String], extra: &str) -> String {
    let mut s = String::from(
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n<plist version=\"1.0\">\n<dict>\n",
    );
    let _ = writeln!(s, "    <key>Label</key>\n    <string>{}</string>", xml_escape(label));
    s.push_str("    <key>ProgramArguments</key>\n    <array>\n");
    for a in args {
        let _ = writeln!(s, "        <string>{}</string>", xml_escape(a));
    }
    s.push_str("    </array>\n    <key>RunAtLoad</key>\n    <true/>\n    <key>KeepAlive</key>\n    <true/>\n");
    s.push_str(extra);
    s.push_str("</dict>\n</plist>\n");
    s
}

/// The LaunchDaemon: `labagent run --service`, root, starts at boot, restarts if it dies.
pub fn daemon_plist(o: &InstallOptions) -> String {
    let mut args = vec![format!("{INSTALL_DIR}/labagent"), "run".to_string(), "--service".to_string()];
    if let Some(w) = &o.wired_interface {
        args.extend(["--wired".to_string(), w.clone()]);
    }
    if let Some(w) = &o.wifi_interface {
        args.extend(["--wifi".to_string(), w.clone()]);
    }
    if let Some(n) = &o.device_name {
        args.extend(["--name".to_string(), n.clone()]);
    }
    args.extend(["--console-uid".to_string(), o.console_uid.to_string()]);
    let extra = format!(
        "    <key>StandardOutPath</key>\n    <string>{SERVICE_LOG}</string>\n    <key>StandardErrorPath</key>\n    <string>{SERVICE_LOG}</string>\n    <key>ProcessType</key>\n    <string>Interactive</string>\n"
    );
    plist(SERVICE_LABEL, &args, &extra)
}

/// The LaunchAgent: the session helper, only in graphical (Aqua) sessions.
pub fn helper_plist(o: &InstallOptions) -> String {
    let args = vec![o.helper_path.to_string_lossy().into_owned(), "--socket".to_string(), crate::config::service_helper_socket().to_string_lossy().into_owned()];
    let extra = "    <key>LimitLoadToSessionType</key>\n    <string>Aqua</string>\n    <key>ProcessType</key>\n    <string>Interactive</string>\n";
    plist(HELPER_LABEL, &args, extra)
}

pub fn install_plan(o: &InstallOptions) -> Vec<Step> {
    let install_dir = PathBuf::from(INSTALL_DIR);
    vec![
        Step::MakeDir { path: install_dir.clone(), mode: 0o755 },
        Step::CopyFile { from: o.source_binary.clone(), to: install_dir.join("labagent"), mode: 0o755 },
        Step::MakeDir { path: PathBuf::from(SERVICE_STATE_DIR), mode: 0o700 },
        Step::WriteFile { path: PathBuf::from(DAEMON_PLIST), contents: daemon_plist(o), mode: 0o644 },
        Step::WriteFile { path: PathBuf::from(AGENT_PLIST), contents: helper_plist(o), mode: 0o644 },
        // Clear anything a previous install left, then start.
        Step::Run(Command::new("launchctl", &["bootout", &format!("system/{SERVICE_LABEL}")]).tolerant()),
        Step::Run(Command::new("launchctl", &["bootstrap", "system", DAEMON_PLIST])),
        Step::Run(Command::new("launchctl", &["bootout", &format!("gui/{}/{HELPER_LABEL}", o.console_uid)]).tolerant()),
        Step::Run(Command::new("launchctl", &["bootstrap", &format!("gui/{}", o.console_uid), AGENT_PLIST])),
    ]
}

/// Removes every rule, both launch jobs, and the installed files. `purge` also deletes the identity,
/// the trust store and the logs (a clean slate; the host must pair again).
pub fn uninstall_plan(console_uid: u32, pf_token: Option<&str>, purge: bool) -> Vec<Step> {
    let mut steps: Vec<Step> = clear_plan(pf_token).into_iter().map(Step::Run).collect();
    steps.push(Step::Run(Command::new("launchctl", &["bootout", &format!("gui/{console_uid}/{HELPER_LABEL}")]).tolerant()));
    steps.push(Step::Run(Command::new("launchctl", &["bootout", &format!("system/{SERVICE_LABEL}")]).tolerant()));
    // Booting the daemon out can leave rules if it died mid-session; clear once more.
    steps.extend(clear_plan(pf_token).into_iter().map(Step::Run));
    steps.push(Step::RemoveFile { path: PathBuf::from(AGENT_PLIST) });
    steps.push(Step::RemoveFile { path: PathBuf::from(DAEMON_PLIST) });
    steps.push(Step::RemoveDir { path: PathBuf::from(INSTALL_DIR) });
    if purge {
        steps.push(Step::RemoveDir { path: PathBuf::from(SERVICE_STATE_DIR) });
        steps.push(Step::RemoveFile { path: PathBuf::from(SERVICE_LOG) });
    }
    steps
}

/// Does what the steps say. Needs root. Not used by any test.
pub fn execute(steps: &[Step], runner: &mut dyn CommandRunner) -> Result<()> {
    use std::os::unix::fs::PermissionsExt;
    for step in steps {
        match step {
            Step::MakeDir { path, mode } => {
                std::fs::create_dir_all(path)?;
                std::fs::set_permissions(path, std::fs::Permissions::from_mode(*mode))?;
            }
            Step::WriteFile { path, contents, mode } => {
                std::fs::write(path, contents)?;
                std::fs::set_permissions(path, std::fs::Permissions::from_mode(*mode))?;
            }
            Step::CopyFile { from, to, mode } => {
                std::fs::copy(from, to)?;
                std::fs::set_permissions(to, std::fs::Permissions::from_mode(*mode))?;
            }
            Step::RemoveFile { path } => match std::fs::remove_file(path) {
                Ok(()) => {}
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => {}
                Err(e) => return Err(anyhow!("removing {}: {e}", path.display())),
            },
            Step::RemoveDir { path } => match std::fs::remove_dir_all(path) {
                Ok(()) => {}
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => {}
                Err(e) => return Err(anyhow!("removing {}: {e}", path.display())),
            },
            Step::Run(c) => {
                runner.run(c)?;
            }
        }
    }
    Ok(())
}

/// The uid of whoever is logged in at the console (owner of /dev/console), or 501.
pub fn console_uid() -> u32 {
    use std::os::unix::fs::MetadataExt;
    std::fs::metadata(Path::new("/dev/console")).map(|m| m.uid()).unwrap_or(501)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn opts() -> InstallOptions {
        InstallOptions {
            source_binary: PathBuf::from("/tmp/labagent"),
            helper_path: PathBuf::from(DEFAULT_HELPER),
            console_uid: 501,
            wired_interface: Some("en5".into()),
            wifi_interface: Some("en0".into()),
            device_name: Some("Lab <Mac> & co".into()),
        }
    }

    #[test]
    fn daemon_plist_runs_the_service_at_boot_and_keeps_it_alive() {
        let p = daemon_plist(&opts());
        assert!(p.contains("<key>Label</key>\n    <string>com.sibhimanyu.greenroom.lab.agent</string>"));
        assert!(p.contains("<string>/usr/local/libexec/greenroomlab/labagent</string>"));
        assert!(p.contains("<string>--service</string>"));
        assert!(p.contains("<string>--wired</string>\n        <string>en5</string>"));
        assert!(p.contains("<key>RunAtLoad</key>\n    <true/>"));
        assert!(p.contains("<key>KeepAlive</key>\n    <true/>"));
        assert!(p.contains(SERVICE_LOG));
        assert!(p.contains("Lab &lt;Mac&gt; &amp; co"), "names are XML-escaped");
    }

    #[test]
    fn helper_plist_is_limited_to_graphical_sessions() {
        let p = helper_plist(&opts());
        assert!(p.contains("<string>com.sibhimanyu.greenroom.lab.helper</string>"));
        assert!(p.contains("<key>LimitLoadToSessionType</key>\n    <string>Aqua</string>"));
        assert!(p.contains("/var/run/greenroomlab/helper.sock"));
    }

    #[test]
    fn install_plan_writes_both_plists_then_bootstraps_system_and_user() {
        let plan = install_plan(&opts());
        let shown: Vec<String> = plan.iter().map(Step::display).collect();
        assert!(shown.iter().any(|s| s.starts_with(&format!("write {DAEMON_PLIST} (mode 644"))));
        assert!(shown.iter().any(|s| s.starts_with(&format!("write {AGENT_PLIST} (mode 644"))));
        assert!(shown.contains(&format!("launchctl bootstrap system {DAEMON_PLIST}")));
        assert!(shown.contains(&format!("launchctl bootstrap gui/501 {AGENT_PLIST}")));
        let boot = shown.iter().position(|s| s.starts_with("launchctl bootstrap system")).unwrap();
        let write = shown.iter().position(|s| s.starts_with(&format!("write {DAEMON_PLIST}"))).unwrap();
        assert!(write < boot);
        assert!(shown.iter().any(|s| s.contains("mkdir -p /Library/Application Support/Greenroom Lab Agent (mode 700)")));
    }

    #[test]
    fn uninstall_clears_rules_before_anything_else_and_after_the_daemon_stops() {
        let plan = uninstall_plan(501, Some("99"), false);
        let shown: Vec<String> = plan.iter().map(Step::display).collect();
        assert!(shown[0].starts_with("pfctl -a com.apple/250.GreenroomLab -F all"));
        let bootout = shown.iter().position(|s| s == "launchctl bootout system/com.sibhimanyu.greenroom.lab.agent").unwrap();
        assert!(shown[bootout + 1..].iter().any(|s| s.starts_with("pfctl -a com.apple/250.GreenroomLab -F all")));
        assert!(shown.iter().any(|s| s == "pfctl -X 99"));
        assert!(shown.contains(&format!("rm -f {DAEMON_PLIST}")));
        assert!(!shown.iter().any(|s| s.contains(SERVICE_STATE_DIR)), "trust store kept without --purge");
    }

    #[test]
    fn purge_also_removes_identity_and_trust() {
        let shown: Vec<String> = uninstall_plan(501, None, true).iter().map(Step::display).collect();
        assert!(shown.contains(&format!("rm -rf {SERVICE_STATE_DIR}")));
    }
}
