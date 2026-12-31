//! `crate::service` on Windows (lib.rs points here): install and uninstall of the "GreenroomLab" service. The same
//! names as the macOS `service.rs`, so `main.rs` treats both alike. A plan is a list of `Step`s, so `--dry-run` can
//! print it and tests can check it.

use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use anyhow::{anyhow, Context, Result};
use windows_service::service::{
    ServiceAccess, ServiceAction, ServiceActionType, ServiceErrorControl, ServiceFailureActions, ServiceFailureResetPeriod,
    ServiceInfo, ServiceStartType, ServiceState, ServiceType,
};
use windows_service::service_manager::{ServiceManager, ServiceManagerAccess};
use windows_sys::Win32::Foundation::ERROR_SUCCESS;
use windows_sys::Win32::System::Registry::{
    RegCloseKey, RegOpenKeyExW, RegQueryValueExW, RegSetValueExW, HKEY, HKEY_LOCAL_MACHINE, KEY_QUERY_VALUE, KEY_SET_VALUE, REG_EXPAND_SZ,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{SendMessageTimeoutW, HWND_BROADCAST, SMTO_ABORTIFHUNG, WM_SETTINGCHANGE};

use crate::commands::{Command, CommandRunner};
use crate::config::{DEFAULT_PORT, SERVICE_STATE_DIR};
use crate::win::{system32, wide};

pub const SERVICE_NAME: &str = "GreenroomLab";
pub const INSTALL_DIR: &str = r"C:\Program Files\Greenroom Lab";
pub const BIN_PATH: &str = r"C:\Program Files\Greenroom Lab\grlab.exe";
pub const HELPER_APP: &str = r"C:\Program Files\Greenroom Lab\grlab-helper.exe";
pub const DEFAULT_HELPER: &str = HELPER_APP;
/// The scheduled task that puts the previous agent back if the PC restarts during an update.
pub const WATCH_TASK: &str = "GreenroomLab Update";
const HELPER_EXE: &str = "grlab-helper.exe";
const FIREWALL_TCP: &str = "Greenroom Lab agent";
const FIREWALL_MDNS: &str = "Greenroom Lab discovery";
/// The browsers of a live web session (`PROTOCOL-live.md`).
const FIREWALL_LIVE: &str = "Greenroom Lab web sessions";
const ENVIRONMENT_KEY: &str = r"SYSTEM\CurrentControlSet\Control\Session Manager\Environment";

#[derive(Debug, Clone)]
pub struct InstallOptions {
    /// The grlab.exe to copy into place (normally `current_exe`).
    pub source_binary: PathBuf,
    /// `grlab-helper.exe` next to it (the unpacked release zip), if any.
    pub helper_bundle_source: Option<PathBuf>,
    pub helper_path: PathBuf,
    /// Unused on Windows: the service finds the signed-in person itself.
    pub console_uid: u32,
    pub device_name: Option<String>,
}

#[derive(Debug, Clone)]
pub enum Step {
    StopService,
    KillHelper,
    MakeDir(PathBuf),
    CopyFile { from: PathBuf, to: PathBuf },
    SecureDir(PathBuf),
    AddToPath(PathBuf),
    RemoveFromPath(PathBuf),
    CreateService { binary: PathBuf, args: Vec<String> },
    StartService,
    DeleteService,
    RemoveDir(PathBuf),
    RemoveFile(PathBuf),
    /// The install folder, which may hold the program doing the removing.
    RemoveInstallDir(PathBuf),
    /// Puts back what the network lock changed (6.21).
    ReleaseNetworkLock,
    Run(Command),
}

impl Step {
    pub fn display(&self) -> String {
        match self {
            Step::StopService => format!("stop the {SERVICE_NAME} service"),
            Step::KillHelper => format!("end {HELPER_EXE}"),
            Step::MakeDir(p) => format!("mkdir {}", p.display()),
            Step::CopyFile { from, to } => format!("copy {} -> {}", from.display(), to.display()),
            Step::SecureDir(p) => format!("allow only SYSTEM and Administrators into {}", p.display()),
            Step::AddToPath(p) => format!("add {} to the system PATH", p.display()),
            Step::RemoveFromPath(p) => format!("remove {} from the system PATH", p.display()),
            Step::CreateService { binary, args } => {
                format!("create the {SERVICE_NAME} service (automatic, LocalSystem, restart on failure): {} {}", binary.display(), args.join(" "))
            }
            Step::StartService => format!("start the {SERVICE_NAME} service"),
            Step::DeleteService => format!("delete the {SERVICE_NAME} service"),
            Step::RemoveDir(p) | Step::RemoveFile(p) | Step::RemoveInstallDir(p) => format!("remove {}", p.display()),
            Step::ReleaseNetworkLock => "remove the WLAN filters the network lock added".into(),
            Step::Run(c) => c.display(),
        }
    }
}

/// Where an update's files are staged: beside the install folder.
pub fn staged_dir(install: &Path) -> PathBuf {
    let mut name = install.file_name().unwrap_or_default().to_os_string();
    name.push(".staged");
    install.with_file_name(name)
}

fn netsh(args: &[&str]) -> Command {
    Command::new(&system32("netsh.exe"), args)
}

fn firewall_remove() -> Vec<Step> {
    [FIREWALL_TCP, FIREWALL_MDNS, FIREWALL_LIVE]
        .iter()
        .map(|name| Step::Run(netsh(&["advfirewall", "firewall", "delete", "rule", &format!("name={name}")]).tolerant()))
        .collect()
}

fn firewall_add() -> Vec<Step> {
    let program = format!("program={BIN_PATH}");
    let rule = |name: &str, protocol: &str, port: u16| {
        Step::Run(netsh(&[
            "advfirewall", "firewall", "add", "rule", &format!("name={name}"), "dir=in", "action=allow", &program,
            &format!("protocol={protocol}"), &format!("localport={port}"), "profile=any",
        ]))
    };
    let mut steps = firewall_remove();
    steps.push(rule(FIREWALL_TCP, "TCP", DEFAULT_PORT));
    steps.push(rule(FIREWALL_MDNS, "UDP", 5353));
    steps.push(rule(FIREWALL_LIVE, "UDP", crate::live::PORT));
    steps
}

/// Forgets any half-finished update, so its watchdog cannot put old files over a fresh install.
fn clear_update_steps() -> Vec<Step> {
    vec![
        Step::Run(Command::new(&system32("schtasks.exe"), &["/delete", "/tn", WATCH_TASK, "/f"]).tolerant()),
        Step::RemoveDir(Path::new(SERVICE_STATE_DIR).join("update")),
        Step::RemoveDir(staged_dir(Path::new(INSTALL_DIR))),
    ]
}

pub fn install_plan(o: &InstallOptions) -> Vec<Step> {
    let mut steps = vec![Step::StopService, Step::KillHelper];
    steps.extend(clear_update_steps());
    steps.push(Step::MakeDir(INSTALL_DIR.into()));
    if !same_file(&o.source_binary, Path::new(BIN_PATH)) {
        steps.push(Step::CopyFile { from: o.source_binary.clone(), to: BIN_PATH.into() });
    }
    if let Some(helper) = &o.helper_bundle_source {
        if !same_file(helper, Path::new(HELPER_APP)) {
            steps.push(Step::CopyFile { from: helper.clone(), to: HELPER_APP.into() });
        }
    }
    steps.push(Step::SecureDir(SERVICE_STATE_DIR.into()));
    steps.extend(firewall_add());
    steps.push(Step::AddToPath(INSTALL_DIR.into()));
    let mut args = vec!["run".to_string(), "--service".to_string()];
    if let Some(n) = &o.device_name {
        args.extend(["--name".to_string(), n.clone()]);
    }
    steps.push(Step::CreateService { binary: BIN_PATH.into(), args });
    steps.push(Step::StartService);
    steps
}

/// `purge` also deletes the identity, the trust store and the log (the host must pair again).
pub fn uninstall_plan(_console_uid: u32, purge: bool) -> Vec<Step> {
    let mut steps = vec![Step::StopService, Step::KillHelper, Step::DeleteService];
    // After the service stopped, so it cannot lock again; before the record of what it added can be purged.
    steps.push(Step::ReleaseNetworkLock);
    // The computer leaves its lab, whether or not the rest of the state is kept.
    steps.push(Step::RemoveFile(crate::config::StateDir::service().lab_file()));
    steps.push(Step::RemoveFile(crate::config::StateDir::service().care_file()));
    steps.extend(clear_update_steps());
    steps.extend(firewall_remove());
    steps.push(Step::RemoveFromPath(INSTALL_DIR.into()));
    if purge {
        steps.push(Step::RemoveDir(SERVICE_STATE_DIR.into()));
    }
    steps.push(Step::RemoveInstallDir(INSTALL_DIR.into()));
    steps
}

/// True when both paths exist and are the same file.
pub fn same_file(a: &Path, b: &Path) -> bool {
    match (std::fs::canonicalize(a), std::fs::canonicalize(b)) {
        (Ok(a), Ok(b)) => a == b,
        _ => false,
    }
}

/// `grlab-helper.exe` sitting next to the binary (the unpacked release zip), if any.
pub fn bundled_helper_next_to(binary: &Path) -> Option<PathBuf> {
    let helper = binary.parent()?.join(HELPER_EXE);
    helper.is_file().then_some(helper)
}

/// Windows has no console uid; the macOS callers pass it around.
pub fn console_uid() -> u32 {
    0
}

fn manager(access: ServiceManagerAccess) -> Result<ServiceManager> {
    ServiceManager::local_computer(None::<&str>, access).context("opening the service manager (use an administrator PowerShell)")
}

/// Stops the service and waits until it has. Fine when it is not installed or not running.
pub fn stop_service() -> Result<()> {
    let manager = manager(ServiceManagerAccess::CONNECT)?;
    let Ok(service) = manager.open_service(SERVICE_NAME, ServiceAccess::STOP | ServiceAccess::QUERY_STATUS) else { return Ok(()) };
    let started = Instant::now();
    let mut asked = false;
    loop {
        let state = service.query_status()?.current_state;
        if state == ServiceState::Stopped {
            return Ok(());
        }
        if !asked && state != ServiceState::StartPending {
            asked = service.stop().is_ok();
        }
        if started.elapsed() > Duration::from_secs(40) {
            return Err(anyhow!("the {SERVICE_NAME} service did not stop"));
        }
        std::thread::sleep(Duration::from_millis(200));
    }
}

pub fn start_service() -> Result<()> {
    let manager = manager(ServiceManagerAccess::CONNECT)?;
    let service = manager.open_service(SERVICE_NAME, ServiceAccess::START | ServiceAccess::QUERY_STATUS)?;
    if service.query_status()?.current_state == ServiceState::Stopped {
        service.start::<&str>(&[]).context("starting the service")?;
    }
    let started = Instant::now();
    loop {
        match service.query_status()?.current_state {
            ServiceState::Running => return Ok(()),
            ServiceState::Stopped => return Err(anyhow!("the {SERVICE_NAME} service stopped as it started; see `grlab logs`")),
            _ if started.elapsed() > Duration::from_secs(30) => return Err(anyhow!("the {SERVICE_NAME} service did not start in time")),
            _ => std::thread::sleep(Duration::from_millis(200)),
        }
    }
}

fn create_service(binary: &Path, args: &[String]) -> Result<()> {
    let manager = manager(ServiceManagerAccess::CONNECT | ServiceManagerAccess::CREATE_SERVICE)?;
    let info = ServiceInfo {
        name: SERVICE_NAME.into(),
        display_name: "Greenroom Lab".into(),
        service_type: ServiceType::OWN_PROCESS,
        start_type: ServiceStartType::AutoStart,
        error_control: ServiceErrorControl::Normal,
        executable_path: binary.to_path_buf(),
        launch_arguments: args.iter().map(Into::into).collect(),
        dependencies: vec![],
        account_name: None, // LocalSystem
        account_password: None,
    };
    let access = ServiceAccess::CHANGE_CONFIG | ServiceAccess::START | ServiceAccess::QUERY_STATUS;
    let service = match manager.open_service(SERVICE_NAME, access) {
        Ok(s) => {
            s.change_config(&info)?;
            s
        }
        Err(_) => manager.create_service(&info, access)?,
    };
    service.set_description("Lets the Greenroom Lab control room see and control this PC during a test.")?;
    let restart = |s: u64| ServiceAction { action_type: ServiceActionType::Restart, delay: Duration::from_secs(s) };
    service.update_failure_actions(ServiceFailureActions {
        reset_period: ServiceFailureResetPeriod::After(Duration::from_secs(86_400)),
        reboot_msg: None,
        command: None,
        actions: Some(vec![restart(2), restart(5), restart(30)]),
    })?;
    service.set_failure_actions_on_non_crash_failures(true)?;
    Ok(())
}

fn delete_service() -> Result<()> {
    let manager = manager(ServiceManagerAccess::CONNECT)?;
    if let Ok(service) = manager.open_service(SERVICE_NAME, ServiceAccess::DELETE) {
        service.delete()?;
    }
    Ok(())
}

/// The PATH value with `dir` added or taken out. None when nothing changes.
pub fn path_with(current: &str, dir: &str, present: bool) -> Option<String> {
    let same = |p: &str| p.trim_end_matches('\\').eq_ignore_ascii_case(dir.trim_end_matches('\\'));
    let has = current.split(';').any(same);
    if has == present {
        return None;
    }
    let mut parts: Vec<&str> = current.split(';').filter(|p| !p.is_empty() && !same(p)).collect();
    if present {
        parts.push(dir);
    }
    Some(parts.join(";"))
}

fn set_system_path(dir: &Path, present: bool) -> Result<()> {
    let name = wide("Path");
    let mut key: HKEY = std::ptr::null_mut();
    // SAFETY: a NUL-terminated key name; `key` is closed below.
    let rc = unsafe { RegOpenKeyExW(HKEY_LOCAL_MACHINE, wide(ENVIRONMENT_KEY).as_ptr(), 0, KEY_QUERY_VALUE | KEY_SET_VALUE, &mut key) };
    if rc != ERROR_SUCCESS {
        return Err(anyhow!("opening the system PATH: error {rc}"));
    }
    let result = (|| {
        let mut bytes = 0u32;
        // SAFETY: a size query, then a read into a buffer of that size.
        let rc = unsafe { RegQueryValueExW(key, name.as_ptr(), std::ptr::null(), std::ptr::null_mut(), std::ptr::null_mut(), &mut bytes) };
        if rc != ERROR_SUCCESS {
            return Err(anyhow!("reading the system PATH: error {rc}"));
        }
        let mut value = vec![0u16; (bytes as usize).div_ceil(2) + 1];
        let rc = unsafe { RegQueryValueExW(key, name.as_ptr(), std::ptr::null(), std::ptr::null_mut(), value.as_mut_ptr().cast(), &mut bytes) };
        if rc != ERROR_SUCCESS {
            return Err(anyhow!("reading the system PATH: error {rc}"));
        }
        let end = value.iter().position(|c| *c == 0).unwrap_or(value.len());
        let current = String::from_utf16(&value[..end]).context("the system PATH is not text")?;
        let Some(new) = path_with(&current, &dir.to_string_lossy(), present) else { return Ok(()) };
        let new = wide(new);
        // SAFETY: the buffer and its length in bytes.
        let rc = unsafe { RegSetValueExW(key, name.as_ptr(), 0, REG_EXPAND_SZ, new.as_ptr().cast(), (new.len() * 2) as u32) };
        if rc != ERROR_SUCCESS {
            return Err(anyhow!("writing the system PATH: error {rc}"));
        }
        // New windows see it without signing out.
        let what = wide("Environment");
        unsafe { SendMessageTimeoutW(HWND_BROADCAST, WM_SETTINGCHANGE, 0, what.as_ptr() as isize, SMTO_ABORTIFHUNG, 2000, std::ptr::null_mut()) };
        Ok(())
    })();
    // SAFETY: opened above.
    unsafe { RegCloseKey(key) };
    result
}

/// Copies, waiting for a program that is just ending to let go of the file.
pub fn copy_when_free(from: &Path, to: &Path) -> Result<()> {
    let started = Instant::now();
    loop {
        match std::fs::copy(from, to) {
            Ok(_) => return Ok(()),
            Err(e) if started.elapsed() > Duration::from_secs(20) => return Err(anyhow!("copying {} to {}: {e}", from.display(), to.display())),
            Err(_) => std::thread::sleep(Duration::from_millis(300)),
        }
    }
}

fn remove_dir(path: &Path) -> Result<()> {
    match std::fs::remove_dir_all(path) {
        Ok(()) => Ok(()),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(e) => Err(anyhow!("removing {}: {e}", path.display())),
    }
}

/// A running program cannot delete itself: a small command line does it a few seconds after we exit.
fn remove_after_exit(dir: &Path) -> Result<()> {
    use std::os::windows::process::CommandExt;
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    std::process::Command::new(system32("cmd.exe"))
        .raw_arg(format!("/d /c ping -n 4 127.0.0.1 >nul & rmdir /s /q \"{}\"", dir.display()))
        .current_dir(system32(""))
        .creation_flags(CREATE_NO_WINDOW)
        .spawn()
        .context("scheduling the removal of the install folder")?;
    Ok(())
}

/// A folder someone else made first may hold planted files (a trust list of their own): only an administrator's
/// folder is kept, then it is closed to everyone but SYSTEM and Administrators.
fn secure_dir(path: &Path) -> Result<()> {
    std::fs::create_dir_all(path)?;
    crate::win::own_by_admins(path).context("taking ownership of the data folder")?;
    crate::win::protect_dir(path).context("protecting the data folder")?;
    Ok(())
}

pub fn execute(steps: &[Step], runner: &mut dyn CommandRunner) -> Result<()> {
    for step in steps {
        match step {
            Step::StopService => stop_service()?,
            Step::KillHelper => {
                runner.run(&Command::new(&system32("taskkill.exe"), &["/F", "/IM", HELPER_EXE]).tolerant())?;
            }
            Step::MakeDir(p) => std::fs::create_dir_all(p).with_context(|| format!("making {}", p.display()))?,
            Step::CopyFile { from, to } => {
                if !same_file(from, to) {
                    copy_when_free(from, to)?;
                }
            }
            Step::SecureDir(p) => secure_dir(p)?,
            Step::AddToPath(p) => set_system_path(p, true)?,
            Step::RemoveFromPath(p) => set_system_path(p, false)?,
            Step::CreateService { binary, args } => create_service(binary, args)?,
            Step::StartService => start_service()?,
            Step::DeleteService => delete_service()?,
            Step::RemoveDir(p) => remove_dir(p)?,
            Step::RemoveFile(p) => match std::fs::remove_file(p) {
                Err(e) if e.kind() != std::io::ErrorKind::NotFound => return Err(e).with_context(|| format!("removing {}", p.display())),
                _ => {}
            },
            Step::RemoveInstallDir(p) => {
                if std::env::current_exe().is_ok_and(|exe| exe.parent().is_some_and(|d| same_file(d, p))) {
                    remove_after_exit(p)?;
                } else {
                    remove_dir(p)?;
                }
            }
            Step::ReleaseNetworkLock => crate::netlock::release_installed(),
            Step::Run(c) => {
                runner.run(c)?;
            }
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn opts() -> InstallOptions {
        InstallOptions {
            source_binary: PathBuf::from(r"C:\Temp\pkg\grlab.exe"),
            helper_bundle_source: Some(PathBuf::from(r"C:\Temp\pkg\grlab-helper.exe")),
            helper_path: PathBuf::from(DEFAULT_HELPER),
            console_uid: 0,
            device_name: Some("Lab PC".into()),
        }
    }

    #[test]
    fn install_stops_before_copying_and_starts_last() {
        let shown: Vec<String> = install_plan(&opts()).iter().map(Step::display).collect();
        let pos = |p: &str| shown.iter().position(|s| s.contains(p)).unwrap_or_else(|| panic!("missing {p}: {shown:#?}"));
        assert!(pos("stop the GreenroomLab service") < pos("copy "));
        assert!(pos("copy ") < pos("create the GreenroomLab service"));
        assert!(shown.last().unwrap().starts_with("start the GreenroomLab service"));
        assert!(shown.iter().any(|s| s.contains("localport=8770") && s.contains("protocol=TCP")));
        assert!(shown.iter().any(|s| s.contains("localport=5353") && s.contains("protocol=UDP")));
        assert!(shown.iter().any(|s| s.contains("localport=8771") && s.contains("protocol=UDP")));
        assert!(shown.iter().any(|s| s.contains("run --service --name Lab PC")));
    }

    #[test]
    fn uninstall_keeps_the_trust_store_without_purge() {
        let data = format!("remove {SERVICE_STATE_DIR}");
        let kept: Vec<String> = uninstall_plan(0, false).iter().map(Step::display).collect();
        assert!(!kept.contains(&data));
        assert_eq!(kept.last().unwrap(), &format!("remove {INSTALL_DIR}"));
        assert!(uninstall_plan(0, true).iter().any(|s| s.display() == data));
    }

    #[test]
    fn uninstall_unlocks_the_network_after_the_service_is_gone_and_before_purging() {
        let plan = uninstall_plan(0, true);
        let at = |s: Step| plan.iter().position(|x| x.display() == s.display()).unwrap();
        assert!(at(Step::DeleteService) < at(Step::ReleaseNetworkLock));
        assert!(at(Step::ReleaseNetworkLock) < at(Step::RemoveDir(SERVICE_STATE_DIR.into())));
    }

    #[test]
    fn the_path_gains_and_loses_one_folder() {
        assert_eq!(path_with(r"C:\a;C:\b", r"C:\x", true).as_deref(), Some(r"C:\a;C:\b;C:\x"));
        assert_eq!(path_with(r"C:\a;c:\X\;", r"C:\x", true), None);
        assert_eq!(path_with(r"C:\a;C:\x;C:\b", r"C:\x", false).as_deref(), Some(r"C:\a;C:\b"));
        assert_eq!(path_with(r"C:\a", r"C:\x", false), None);
        assert_eq!(staged_dir(Path::new(INSTALL_DIR)), Path::new(r"C:\Program Files\Greenroom Lab.staged"));
    }
}
