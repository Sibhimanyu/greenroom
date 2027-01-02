//! Installing the agent as a macOS service: a LaunchDaemon (root; pairing, the network link to the host) and a
//! LaunchAgent for the session helper (in the logged-in user's session). Everything is built as a
//! list of `Step`s first, so `--dry-run` can print the plists and commands and tests can check them.
//! Executing a plan (`execute`) needs root and is NOT exercised by tests.

use std::fmt::Write as _;
use std::path::{Path, PathBuf};

use anyhow::{anyhow, Result};

use crate::config::{HELPER_LABEL, SERVICE_LABEL, SERVICE_LOG, SERVICE_STATE_DIR};
use crate::commands::{Command, CommandRunner};
use crate::control::PowerRunner;

/// Where `grlab` itself lives once installed (the LaunchDaemon runs this path).
pub const BIN_PATH: &str = "/usr/local/bin/grlab";
/// Where the session helper app lives.
pub const INSTALL_DIR: &str = "/usr/local/libexec/greenroomlab";
pub const HELPER_APP: &str = "/usr/local/libexec/greenroomlab/GreenroomLabHelper.app";
pub const DAEMON_PLIST: &str = "/Library/LaunchDaemons/com.sibhimanyu.greenroom.lab.agent.plist";
pub const AGENT_PLIST: &str = "/Library/LaunchAgents/com.sibhimanyu.greenroom.lab.helper.plist";
/// The one-shot job that puts the previous agent back when an update does not start (`update.rs`).
pub const WATCH_LABEL: &str = "com.sibhimanyu.greenroom.lab.update";
pub const WATCH_PLIST: &str = "/Library/LaunchDaemons/com.sibhimanyu.greenroom.lab.update.plist";
pub const DEFAULT_HELPER: &str = "/usr/local/libexec/greenroomlab/GreenroomLabHelper.app/Contents/MacOS/GreenroomLabHelper";

/// "Greenroom Lab" in Applications: the way a person opens the set-up window again. The helper itself is a program
/// with no Dock icon, where nobody would look.
pub const OPENER_APP: &str = "/Applications/Greenroom Lab.app";
const OPENER_ID: &str = "com.sibhimanyu.greenroom.lab.agent.open";

/// Writes the opener at `app`, unless something else has that name (Greenroom Lab itself, on the Mac of somebody who
/// runs tests): only our own is ever written over.
pub fn write_opener(app: &Path, helper: &str) -> std::io::Result<()> {
    use std::os::unix::fs::PermissionsExt;
    if app.symlink_metadata().is_ok() && !is_opener(app) {
        return Ok(());
    }
    let contents = app.join("Contents");
    std::fs::create_dir_all(contents.join("MacOS"))?;
    let plist = format!(
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<plist version=\"1.0\">\n<dict>\n    <key>CFBundleIdentifier</key>\n    <string>{OPENER_ID}</string>\n    <key>CFBundleName</key>\n    <string>Greenroom Lab</string>\n    <key>CFBundlePackageType</key>\n    <string>APPL</string>\n    <key>CFBundleExecutable</key>\n    <string>open</string>\n    <key>LSUIElement</key>\n    <true/>\n    <key>LSArchitecturePriority</key>\n    <array>\n        <string>arm64</string>\n        <string>x86_64</string>\n    </array>\n</dict>\n</plist>\n"
    );
    std::fs::write(contents.join("Info.plist"), plist)?;
    let run = contents.join("MacOS/open");
    std::fs::write(&run, format!("#!/bin/sh\nexec '{helper}' --show-setup\n"))?;
    std::fs::set_permissions(&run, std::fs::Permissions::from_mode(0o755))
}

/// Ours, by the bundle id in it. A link is never followed.
fn is_opener(app: &Path) -> bool {
    let real = app.symlink_metadata().is_ok_and(|m| m.is_dir());
    real && std::fs::read_to_string(app.join("Contents/Info.plist")).is_ok_and(|p| p.contains(OPENER_ID))
}

pub fn remove_opener(app: &Path) -> std::io::Result<()> {
    if is_opener(app) {
        std::fs::remove_dir_all(app)?;
    }
    Ok(())
}

#[derive(Debug, Clone)]
pub struct InstallOptions {
    /// The grlab binary to copy into place (normally `current_exe`). Not copied when it already is `BIN_PATH`.
    pub source_binary: PathBuf,
    /// A `GreenroomLabHelper.app` to copy to `HELPER_APP` (found next to the binary); None when it is already in
    /// place (the install script puts it there) or there is none.
    pub helper_bundle_source: Option<PathBuf>,
    pub helper_path: PathBuf,
    /// The logged-in user whose session gets the helper.
    pub console_uid: u32,
    pub device_name: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Step {
    MakeDir { path: PathBuf, mode: u32 },
    WriteFile { path: PathBuf, contents: String, mode: u32 },
    CopyFile { from: PathBuf, to: PathBuf, mode: u32 },
    RemoveFile { path: PathBuf },
    RemoveDir { path: PathBuf },
    /// Puts back what the network lock changed (6.21).
    ReleaseNetworkLock,
    /// The laptop's own power mode back, and no wake-up of ours left scheduled (`restore_power`).
    RestorePower,
    /// `OPENER_APP`, written or removed only when it is ours.
    WriteOpener,
    RemoveOpener,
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
            Step::WriteOpener => format!("write {OPENER_APP}, which opens the set-up window (left alone if another app has the name)"),
            Step::RemoveOpener => format!("rm -rf {OPENER_APP} if it is the set-up opener"),
            Step::RestorePower => "restore the power mode the service changed and cancel its scheduled wake-ups".into(),
            Step::ReleaseNetworkLock => "restore the Wi-Fi settings the network lock changed".into(),
            Step::Run(c) => c.display(),
        }
    }
}

fn xml_escape(s: &str) -> String {
    s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;").replace('"', "&quot;")
}

fn plist(label: &str, args: &[String], extra: &str) -> String {
    plist_with(label, args, true, extra)
}

fn plist_with(label: &str, args: &[String], keep_alive: bool, extra: &str) -> String {
    let mut s = String::from(
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n<plist version=\"1.0\">\n<dict>\n",
    );
    let _ = writeln!(s, "    <key>Label</key>\n    <string>{}</string>", xml_escape(label));
    s.push_str("    <key>ProgramArguments</key>\n    <array>\n");
    for a in args {
        let _ = writeln!(s, "        <string>{}</string>", xml_escape(a));
    }
    s.push_str("    </array>\n    <key>RunAtLoad</key>\n    <true/>\n");
    if keep_alive {
        s.push_str("    <key>KeepAlive</key>\n    <true/>\n");
    }
    s.push_str(extra);
    s.push_str("</dict>\n</plist>\n");
    s
}

/// The LaunchDaemon: `grlab run --service`, root, starts at boot, restarts if it dies.
pub fn daemon_plist(o: &InstallOptions) -> String {
    let mut args = vec![BIN_PATH.to_string(), "run".to_string(), "--service".to_string()];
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

/// The update watchdog: runs the PREVIOUS grlab once (again at boot if the Mac went down mid-update).
pub fn watch_plist(previous_binary: &Path, console_uid: u32) -> String {
    let args = [previous_binary.to_string_lossy().into_owned(), "update-watch".into(), "--console-uid".into(), console_uid.to_string()];
    let extra = format!("    <key>StandardOutPath</key>\n    <string>{SERVICE_LOG}</string>\n    <key>StandardErrorPath</key>\n    <string>{SERVICE_LOG}</string>\n");
    plist_with(WATCH_LABEL, &args, false, &extra)
}

/// Puts `grlab` and the helper app in place. The one way files land, for install, reinstall, update and rollback.
pub fn place_files(bin: &Path, helper_app: &Path, source_binary: &Path, source_app: Option<&Path>) -> Vec<Step> {
    let mut steps = Vec::new();
    if let Some(dir) = helper_app.parent() {
        steps.push(Step::MakeDir { path: dir.to_path_buf(), mode: 0o755 });
    }
    let mut placed = Vec::new();
    if !same_file(source_binary, bin) {
        if let Some(dir) = bin.parent() {
            steps.push(Step::MakeDir { path: dir.to_path_buf(), mode: 0o755 });
        }
        steps.push(Step::CopyFile { from: source_binary.to_path_buf(), to: bin.to_path_buf(), mode: 0o755 });
        placed.push(bin.to_string_lossy().into_owned());
    }
    if let Some(app) = source_app {
        if !same_file(app, helper_app) {
            steps.push(Step::RemoveDir { path: helper_app.to_path_buf() });
            steps.push(Step::Run(Command::new("ditto", &[&app.to_string_lossy(), &helper_app.to_string_lossy()])));
            placed.push(helper_app.to_string_lossy().into_owned());
        }
    }
    if !placed.is_empty() {
        // A file saved by a browser carries a quarantine flag, which would stop it running.
        let mut args = vec!["-dr", "com.apple.quarantine"];
        args.extend(placed.iter().map(String::as_str));
        steps.push(Step::Run(Command::new("xattr", &args).tolerant()));
    }
    steps
}

/// Forgets any half-finished update, so its watchdog cannot put old files over a fresh install.
fn clear_update_steps() -> Vec<Step> {
    vec![
        Step::Run(Command::new("launchctl", &["bootout", &format!("system/{WATCH_LABEL}")]).tolerant()),
        Step::RemoveFile { path: PathBuf::from(WATCH_PLIST) },
        Step::RemoveDir { path: Path::new(SERVICE_STATE_DIR).join("update") },
    ]
}

pub fn install_plan(o: &InstallOptions) -> Vec<Step> {
    let mut steps = vec![
        // Stop both jobs first, so files can be replaced under them (an upgrade).
        Step::Run(Command::new("launchctl", &["bootout", &format!("gui/{}/{HELPER_LABEL}", o.console_uid)]).tolerant()),
        Step::Run(Command::new("launchctl", &["bootout", &format!("system/{SERVICE_LABEL}")]).tolerant()),
    ];
    steps.extend(clear_update_steps());
    steps.extend(place_files(Path::new(BIN_PATH), Path::new(HELPER_APP), &o.source_binary, o.helper_bundle_source.as_deref()));
    steps.extend([
        Step::MakeDir { path: PathBuf::from(SERVICE_STATE_DIR), mode: 0o700 },
        Step::WriteFile { path: PathBuf::from(DAEMON_PLIST), contents: daemon_plist(o), mode: 0o644 },
        Step::WriteFile { path: PathBuf::from(AGENT_PLIST), contents: helper_plist(o), mode: 0o644 },
        Step::Run(Command::new("launchctl", &["bootstrap", "system", DAEMON_PLIST])),
        Step::Run(Command::new("launchctl", &["bootstrap", &format!("gui/{}", o.console_uid), AGENT_PLIST])),
        Step::WriteOpener,
    ]);
    steps
}

/// True when both paths exist and are the same file (so a copy would be a file onto itself).
pub fn same_file(a: &Path, b: &Path) -> bool {
    match (std::fs::canonicalize(a), std::fs::canonicalize(b)) {
        (Ok(a), Ok(b)) => a == b,
        _ => false,
    }
}

/// A `GreenroomLabHelper.app` sitting next to the binary (the unpacked release tarball), if any.
pub fn bundled_helper_next_to(binary: &Path) -> Option<PathBuf> {
    let app = binary.parent()?.join("GreenroomLabHelper.app");
    app.is_dir().then_some(app)
}

/// Stops both launch jobs and removes the installed files. `purge` also deletes the identity, the trust store and
/// the logs (a clean slate; the host must pair again).
pub fn uninstall_plan(console_uid: u32, purge: bool) -> Vec<Step> {
    let mut steps = vec![
        Step::Run(Command::new("launchctl", &["bootout", &format!("gui/{console_uid}/{HELPER_LABEL}")]).tolerant()),
        Step::Run(Command::new("launchctl", &["bootout", &format!("system/{SERVICE_LABEL}")]).tolerant()),
        // After the service stopped, so it cannot lock again; before the record of what it changed can be purged.
        Step::ReleaseNetworkLock,
        Step::RestorePower,
        Step::RemoveFile { path: PathBuf::from(AGENT_PLIST) },
        Step::RemoveFile { path: PathBuf::from(DAEMON_PLIST) },
        Step::RemoveDir { path: PathBuf::from(INSTALL_DIR) },
        Step::RemoveOpener,
        Step::RemoveFile { path: PathBuf::from(BIN_PATH) },
        // The computer leaves its lab, whether or not the rest of the state is kept.
        Step::RemoveFile { path: crate::config::StateDir::service().lab_file() },
        Step::RemoveFile { path: crate::config::StateDir::service().care_file() },
    ];
    steps.extend(clear_update_steps());
    if purge {
        steps.push(Step::RemoveDir { path: PathBuf::from(SERVICE_STATE_DIR) });
        steps.push(Step::RemoveFile { path: PathBuf::from(SERVICE_LOG) });
        steps.push(Step::RemoveFile { path: PathBuf::from(format!("{SERVICE_LOG}.old")) });
    }
    steps
}

/// Undoes what the stopped service left changed in the power settings, from what it wrote down in `state`.
pub fn restore_power(state: &crate::config::StateDir, runner: PowerRunner) {
    crate::power_mode::PowerModes::new(runner.clone(), state.root.join("power-mode.json")).restore();
    let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_millis() as u64);
    crate::reach::Wakes::new(runner, state.root.join("wakes.json")).sync(&[], now);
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
                if same_file(from, to) {
                    continue;
                }
                // Copy beside, then rename: replacing a running binary in place can fail or crash it.
                let tmp = to.with_extension("new");
                std::fs::copy(from, &tmp)?;
                std::fs::rename(&tmp, to)?;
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
            Step::ReleaseNetworkLock => crate::netlock::release_installed(),
            Step::RestorePower => {
                if cfg!(target_os = "macos") {
                    restore_power(&crate::config::StateDir::service(), PowerRunner::new(crate::commands::SystemRunner));
                }
            }
            // Not worth failing an install or uninstall over.
            Step::WriteOpener => {
                if let Err(e) = write_opener(Path::new(OPENER_APP), DEFAULT_HELPER) {
                    eprintln!("could not write {OPENER_APP}: {e}");
                }
            }
            Step::RemoveOpener => {
                if let Err(e) = remove_opener(Path::new(OPENER_APP)) {
                    eprintln!("could not remove {OPENER_APP}: {e}");
                }
            }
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
            source_binary: PathBuf::from("/tmp/grlab"),
            helper_bundle_source: None,
            helper_path: PathBuf::from(DEFAULT_HELPER),
            console_uid: 501,
            device_name: Some("Lab <Mac> & co".into()),
        }
    }

    #[test]
    fn daemon_plist_runs_the_service_at_boot_and_keeps_it_alive() {
        let p = daemon_plist(&opts());
        assert!(p.contains("<key>Label</key>\n    <string>com.sibhimanyu.greenroom.lab.agent</string>"));
        assert!(p.contains("<string>/usr/local/bin/grlab</string>"));
        assert!(p.contains("<string>--service</string>"));
        assert!(!p.contains("--wired") && !p.contains("--wifi"));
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
    fn install_plan_stops_jobs_before_replacing_files_and_copies_binary_and_helper() {
        let mut o = opts();
        o.helper_bundle_source = Some(PathBuf::from("/tmp/pkg/GreenroomLabHelper.app"));
        let shown: Vec<String> = install_plan(&o).iter().map(Step::display).collect();
        let pos = |p: &str| shown.iter().position(|s| s.starts_with(p)).unwrap_or_else(|| panic!("missing {p}: {shown:#?}"));
        assert!(pos("launchctl bootout system/") < pos("copy /tmp/grlab -> /usr/local/bin/grlab"));
        assert!(pos("launchctl bootout gui/501/") < pos("copy /tmp/grlab"));
        assert!(pos("ditto /tmp/pkg/GreenroomLabHelper.app") > pos("rm -rf /usr/local/libexec/greenroomlab/GreenroomLabHelper.app"));
        assert!(pos("copy /tmp/grlab") < pos("launchctl bootstrap system"));
    }

    #[test]
    fn a_binary_already_in_place_is_not_copied_onto_itself() {
        let dir = tempfile::tempdir().unwrap();
        let f = dir.path().join("grlab");
        std::fs::write(&f, b"x").unwrap();
        assert!(same_file(&f, &f));
        assert!(!same_file(&f, Path::new("/nonexistent/grlab")));
        let mut r = crate::commands::RecordingRunner::default();
        execute(&[Step::CopyFile { from: f.clone(), to: f.clone(), mode: 0o755 }], &mut r).unwrap();
        assert_eq!(std::fs::read(&f).unwrap(), b"x");
    }

    #[test]
    fn finds_the_helper_app_next_to_the_binary() {
        let dir = tempfile::tempdir().unwrap();
        let bin = dir.path().join("grlab");
        assert_eq!(bundled_helper_next_to(&bin), None);
        std::fs::create_dir(dir.path().join("GreenroomLabHelper.app")).unwrap();
        assert_eq!(bundled_helper_next_to(&bin), Some(dir.path().join("GreenroomLabHelper.app")));
    }

    #[test]
    fn the_opener_runs_the_helper_and_never_touches_another_app_of_that_name() {
        use std::os::unix::fs::PermissionsExt;
        let dir = tempfile::tempdir().unwrap();
        let app = dir.path().join("Greenroom Lab.app");
        write_opener(&app, DEFAULT_HELPER).unwrap();
        write_opener(&app, DEFAULT_HELPER).unwrap();
        let script = std::fs::read_to_string(app.join("Contents/MacOS/open")).unwrap();
        assert_eq!(script, format!("#!/bin/sh\nexec '{DEFAULT_HELPER}' --show-setup\n"));
        assert_eq!(std::fs::metadata(app.join("Contents/MacOS/open")).unwrap().permissions().mode() & 0o777, 0o755);
        remove_opener(&app).unwrap();
        assert!(!app.exists());

        // The Mac app of the same name stays as it is.
        std::fs::create_dir_all(app.join("Contents")).unwrap();
        std::fs::write(app.join("Contents/Info.plist"), "<string>com.sibhimanyu.greenroom.lab</string>").unwrap();
        write_opener(&app, DEFAULT_HELPER).unwrap();
        assert!(!app.join("Contents/MacOS/open").exists());
        remove_opener(&app).unwrap();
        assert!(app.join("Contents/Info.plist").exists());

        // Nor is a link of that name followed.
        let link = dir.path().join("Linked.app");
        std::os::unix::fs::symlink(&app, &link).unwrap();
        write_opener(&link, DEFAULT_HELPER).unwrap();
        remove_opener(&link).unwrap();
        assert!(app.join("Contents/Info.plist").exists() && link.exists());
    }

    #[test]
    fn install_writes_the_opener_and_uninstall_removes_it() {
        assert!(install_plan(&opts()).contains(&Step::WriteOpener));
        assert!(uninstall_plan(501, false).contains(&Step::RemoveOpener));
    }

    #[test]
    fn uninstall_removes_the_binary_too() {
        let shown: Vec<String> = uninstall_plan(501, false).iter().map(Step::display).collect();
        assert!(shown.contains(&format!("rm -f {BIN_PATH}")));
    }

    #[test]
    fn uninstall_forgets_the_lab_with_or_without_purge() {
        let lab = Step::RemoveFile { path: crate::config::StateDir::service().lab_file() };
        for purge in [false, true] {
            assert!(uninstall_plan(501, purge).contains(&lab));
        }
        assert!(!install_plan(&opts()).contains(&lab), "an upgrade keeps it");
    }

    #[test]
    fn uninstall_stops_the_jobs_then_removes_the_files_and_keeps_trust_without_purge() {
        let shown: Vec<String> = uninstall_plan(501, false).iter().map(Step::display).collect();
        assert_eq!(shown[0], "launchctl bootout gui/501/com.sibhimanyu.greenroom.lab.helper");
        assert_eq!(shown[1], "launchctl bootout system/com.sibhimanyu.greenroom.lab.agent");
        assert!(shown.contains(&format!("rm -f {DAEMON_PLIST}")));
        assert!(!shown.contains(&format!("rm -rf {SERVICE_STATE_DIR}")), "trust store kept without --purge");
    }

    #[test]
    fn uninstall_unlocks_the_network_after_stopping_the_service_and_before_purging() {
        let plan = uninstall_plan(501, true);
        let at = |s: &Step| plan.iter().position(|x| x == s).unwrap();
        assert!(at(&Step::ReleaseNetworkLock) > 1);
        assert!(at(&Step::ReleaseNetworkLock) < at(&Step::RemoveDir { path: PathBuf::from(SERVICE_STATE_DIR) }));
        assert!(at(&Step::RestorePower) > 1 && at(&Step::RestorePower) < at(&Step::RemoveDir { path: PathBuf::from(SERVICE_STATE_DIR) }));
    }

    #[test]
    fn the_power_mode_comes_back_and_our_wake_ups_are_cancelled() {
        let dir = tempfile::tempdir().unwrap();
        std::fs::write(dir.path().join("power-mode.json"), r#"{"key":"powermode","battery":0,"charger":2}"#).unwrap();
        std::fs::write(dir.path().join("wakes.json"), format!(r#"[{{"at_ms":{},"stamp":"01/01/99 09:00:00"}}]"#, u64::MAX / 2)).unwrap();
        let log: std::sync::Arc<std::sync::Mutex<Vec<Command>>> = Default::default();
        restore_power(&crate::config::StateDir::new(dir.path()), PowerRunner::new(crate::commands::RecordingRunner { log: log.clone() }));
        let ran: Vec<String> = log.lock().unwrap().iter().map(Command::display).collect();
        assert_eq!(ran[..2], ["/usr/bin/pmset -b powermode 0", "/usr/bin/pmset -c powermode 2"]);
        assert!(ran[2].starts_with("/usr/bin/pmset schedule cancel wake"), "{ran:?}");
        assert!(!dir.path().join("power-mode.json").exists() && !dir.path().join("wakes.json").exists());
    }

    #[test]
    fn purge_also_removes_identity_and_trust() {
        let shown: Vec<String> = uninstall_plan(501, true).iter().map(Step::display).collect();
        assert!(shown.contains(&format!("rm -rf {SERVICE_STATE_DIR}")));
    }
}
