//! Updating the installed agent when a host asks (`agent.update`, PROTOCOL.md 6.11) or an admin runs `grlab update`.
//!
//! One path for both: check the request, download to a root-only folder, verify the SHA-256 and the packaged
//! `grlab --version`, keep the running files as `.previous`, place the new ones with the installer's own steps
//! (`service::place_files`), and restart. A separate one-shot LaunchDaemon that runs the PREVIOUS binary
//! (`grlab update-watch`) puts the old files back unless the new agent confirms itself within 30 s.

use std::path::{Path, PathBuf};
use std::sync::Mutex;
use std::time::{Duration, Instant};

use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

use crate::commands::{Command, CommandRunner, SystemRunner};
use crate::config::SERVICE_STATE_DIR;
use crate::release_sig;
use crate::service::{BIN_PATH, HELPER_APP};
#[cfg(unix)]
use crate::config::{HELPER_LABEL, SERVICE_LABEL, SERVICE_LOG};
#[cfg(unix)]
use crate::service::{self, Step, WATCH_LABEL, WATCH_PLIST};

#[cfg(windows)]
#[path = "win/update.rs"]
mod windows;

/// The only place a new agent may come from.
pub const RELEASE_BASE: &str = "https://github.com/Sibhimanyu/greenroom/releases/download";
pub const RELEASES_API: &str = "https://api.github.com/repos/Sibhimanyu/greenroom/releases?per_page=100";
pub const TAG_PREFIX: &str = "lab-agent-v";
/// A new agent that has not confirmed itself after this long is rolled back.
pub const WATCH_WINDOW: Duration = Duration::from_secs(30);
/// A new agent confirms itself after the first hello it sends a host, or after running this long.
pub const SETTLE: Duration = Duration::from_secs(10);
const MAX_DOWNLOAD_BYTES: u64 = 200 * 1024 * 1024;
/// Two of `apply`'s refusals that the caller tells apart.
pub const ALREADY: &str = "An update is already being applied on this device.";
pub const MISMATCH: &str = "The download did not match its checksum, so nothing was changed.";
pub const UNSIGNED: &str = "This update is not signed by Greenroom Lab, so it was not installed.";
/// An unconfirmed update older than this is stuck, not under way.
const UNDER_WAY: Duration = Duration::from_secs(5 * 60);

/// `x.y.z`, digits only, so a version can never carry a path or a query into the download URL.
pub fn parse_version(s: &str) -> Option<(u32, u32, u32)> {
    let mut parts = s.split('.');
    let mut next = || -> Option<u32> {
        let p = parts.next()?;
        if p.is_empty() || p.len() > 6 || !p.bytes().all(|b| b.is_ascii_digit()) {
            return None;
        }
        p.parse().ok()
    };
    let v = (next()?, next()?, next()?);
    parts.next().is_none().then_some(v)
}

/// Windows releases are one zip per processor.
#[cfg(windows)]
pub fn archive_name(version: &str) -> String {
    let arch = if cfg!(target_arch = "aarch64") { "arm64" } else { "x86_64" };
    format!("grlab-windows-{arch}-{version}.zip")
}

/// Whether a release listing's entry carries this platform's package. Every release has the Mac's.
#[cfg(unix)]
fn has_package(_release: &serde_json::Value, _version: &str) -> bool {
    true
}
#[cfg(windows)]
fn has_package(release: &serde_json::Value, version: &str) -> bool {
    let name = archive_name(version);
    release["assets"].as_array().is_some_and(|a| a.iter().any(|x| x["name"].as_str() == Some(name.as_str())))
}

/// This computer's name in a release's signed statement.
pub fn platform() -> &'static str {
    release_sig::of_archive(&archive_name("0.0.0")).expect("a release archive's name").0
}

#[cfg(unix)]
pub fn archive_name(version: &str) -> String {
    format!("grlab-macos-{version}.tar.gz")
}

fn archive_url(base: &str, version: &str) -> String {
    format!("{base}/{TAG_PREFIX}{version}/{}", archive_name(version))
}

/// The newest non-draft `lab-agent-v*` version in a GitHub releases listing (pre-releases count).
pub fn newest_version(releases_json: &str) -> Option<String> {
    let list: serde_json::Value = serde_json::from_str(releases_json).ok()?;
    list.as_array()?
        .iter()
        .filter(|r| !r["draft"].as_bool().unwrap_or(false))
        .filter_map(|r| Some((r, r["tag_name"].as_str()?.strip_prefix(TAG_PREFIX)?)))
        .filter(|(r, v)| has_package(r, v))
        .filter_map(|(_, v)| parse_version(v).map(|n| (n, v.to_string())))
        .max()
        .map(|(_, v)| v)
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Request {
    pub version: String,
    pub url: String,
    pub sha256: String,
}

/// Everything that can be refused before anything is downloaded. The reasons are shown to the person at the host.
fn check(req: &Request, base: &str, current: &str) -> Result<(), String> {
    parse_version(&req.version).ok_or("That is not a version number.")?;
    if req.url != archive_url(base, &req.version) {
        return Err("The address is not this version's Greenroom Lab release, so it was refused.".into());
    }
    if req.sha256.len() != 64 || !req.sha256.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err("The checksum is not a SHA-256.".into());
    }
    check_version(&req.version, current)
}

/// A version number newer than the installed one.
fn check_version(version: &str, current: &str) -> Result<(), String> {
    let new = parse_version(version).ok_or("That is not a version number.")?;
    if Some(new) <= parse_version(current) {
        return Err(format!("Version {version} is not newer than the installed {current}."));
    }
    Ok(())
}

/// What a host asked for, refused before anything is downloaded. On Windows only the version counts: the host sends
/// the Mac package's `url` and `sha256` to every device, so this agent finds its own (`apply_asked`).
#[cfg(windows)]
pub fn check_asked_release(req: &Request) -> Result<(), String> {
    check_version(&req.version, env!("CARGO_PKG_VERSION"))
}

#[cfg(unix)]
pub fn check_asked_release(req: &Request) -> Result<(), String> {
    check_release(req)
}

/// `check` against the real release address and this build's version (also what an agent that cannot update says first).
pub fn check_release(req: &Request) -> Result<(), String> {
    check(req, RELEASE_BASE, env!("CARGO_PKG_VERSION"))
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Phase {
    Downloading,
    Checking,
    Installing,
    Restarting,
}

impl Phase {
    pub fn wire(self) -> &'static str {
        match self {
            Phase::Downloading => "downloading",
            Phase::Checking => "checking",
            Phase::Installing => "installing",
            Phase::Restarting => "restarting",
        }
    }
}

/// Where the installed files and the update's own files are.
#[derive(Debug, Clone)]
pub struct Layout {
    pub bin: PathBuf,
    pub helper_app: PathBuf,
    /// Root-only folder for the download, the previous files and the markers.
    pub work: PathBuf,
    pub watch_plist: PathBuf,
}

impl Layout {
    #[cfg(windows)]
    pub fn system() -> Layout {
        let work = Path::new(SERVICE_STATE_DIR).join("update");
        Layout { bin: BIN_PATH.into(), helper_app: HELPER_APP.into(), watch_plist: work.join("watch"), work }
    }
    #[cfg(unix)]
    pub fn system() -> Layout {
        Layout {
            bin: BIN_PATH.into(),
            helper_app: HELPER_APP.into(),
            work: Path::new(SERVICE_STATE_DIR).join("update"),
            watch_plist: WATCH_PLIST.into(),
        }
    }
    fn download(&self) -> PathBuf {
        self.work.join("download")
    }
    pub fn previous_bin(&self) -> PathBuf {
        self.work.join(PREVIOUS_BIN)
    }
    pub fn previous_app(&self) -> PathBuf {
        self.work.join(PREVIOUS_APP)
    }
    /// Present while a new agent has not yet proved itself.
    pub fn marker(&self) -> PathBuf {
        self.work.join("pending.json")
    }
    /// The marker once the watchdog has claimed it (a rename, so it and a confirming agent cannot both win).
    fn restoring(&self) -> PathBuf {
        self.work.join("restoring.json")
    }
    /// A failure no host has heard yet (a rollback, or an update whose link dropped).
    fn failure(&self) -> PathBuf {
        self.work.join("failed.txt")
    }
}

/// The names that differ between the platforms: the tools, and what the package holds.
#[cfg(unix)]
mod names {
    pub const PREVIOUS_BIN: &str = "grlab.previous";
    pub const PREVIOUS_APP: &str = "GreenroomLabHelper.app.previous";
    pub const PACKAGE_BIN: &str = "grlab";
    pub const PACKAGE_APP: &str = "GreenroomLabHelper.app";
    /// The helper is an app bundle (a folder).
    pub const APP_IS_DIR: bool = true;
    pub const UNPACK_FLAGS: &str = "-xzf";
    pub const COMPUTER: &str = "Mac";
    pub fn curl() -> String {
        "/usr/bin/curl".into()
    }
    pub fn tar() -> String {
        "/usr/bin/tar".into()
    }
}
#[cfg(windows)]
mod names {
    pub const PREVIOUS_BIN: &str = "grlab.previous.exe";
    pub const PREVIOUS_APP: &str = "grlab-helper.previous.exe";
    pub const PACKAGE_BIN: &str = "grlab.exe";
    pub const PACKAGE_APP: &str = "grlab-helper.exe";
    pub const APP_IS_DIR: bool = false;
    /// Windows' own tar (bsdtar) reads zips.
    pub const UNPACK_FLAGS: &str = "-xf";
    pub const COMPUTER: &str = "PC";
    pub fn curl() -> String {
        crate::win::system32("curl.exe")
    }
    pub fn tar() -> String {
        crate::win::system32("tar.exe")
    }
}
use names::*;

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Eq)]
pub struct Marker {
    pub from: String,
    pub to: String,
    pub console_uid: u32,
}

pub struct UpdateEnv {
    pub layout: Layout,
    pub current_version: String,
    pub console_uid: u32,
    release_base: String,
    /// Who may have signed what this installs (LA16).
    keys: Vec<[u8; 32]>,
    /// curl's `--proto`: https only outside tests.
    protocols: &'static str,
    pub settle: Duration,
    pub watch_window: Duration,
    /// Lets the `restarting` message reach the host before this process is killed.
    restart_delay: Duration,
    runner: Mutex<Box<dyn CommandRunner>>,
}

impl std::fmt::Debug for UpdateEnv {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("UpdateEnv").field("layout", &self.layout).field("current_version", &self.current_version).finish_non_exhaustive()
    }
}

fn log(msg: impl AsRef<str>) {
    eprintln!("[grlab] update: {}", msg.as_ref());
}

impl UpdateEnv {
    /// The installed service.
    pub fn system(console_uid: u32) -> UpdateEnv {
        UpdateEnv {
            layout: Layout::system(),
            current_version: env!("CARGO_PKG_VERSION").into(),
            console_uid,
            release_base: RELEASE_BASE.into(),
            keys: release_sig::accepted(),
            protocols: "=https",
            settle: SETTLE,
            watch_window: WATCH_WINDOW,
            restart_delay: Duration::from_millis(500),
            runner: Mutex::new(Box::new(SystemRunner)),
        }
    }

    /// Tests only: a temp install root, a `file://` release folder and a runner that stubs `launchctl`.
    /// Not compiled into release builds, so nothing shipped can point the updater anywhere but GitHub.
    #[cfg(debug_assertions)]
    pub fn for_tests(layout: Layout, release_base: &str, current_version: &str, runner: Box<dyn CommandRunner>) -> UpdateEnv {
        UpdateEnv {
            layout,
            current_version: current_version.into(),
            console_uid: 501,
            release_base: release_base.into(),
            keys: vec![release_sig::test_key::public()],
            protocols: "=file",
            settle: Duration::from_millis(200),
            watch_window: Duration::from_millis(400),
            restart_delay: Duration::ZERO,
            runner: Mutex::new(runner),
        }
    }

    pub fn check(&self, req: &Request) -> Result<(), String> {
        check(req, &self.release_base, &self.current_version)
    }

    /// `check` for a host's `agent.update` (see `check_asked_release`).
    #[cfg(unix)]
    pub fn check_asked(&self, req: &Request) -> Result<(), String> {
        self.check(req)
    }

    #[cfg(windows)]
    pub fn check_asked(&self, req: &Request) -> Result<(), String> {
        check_version(&req.version, &self.current_version)
    }

    /// `apply` for a host's `agent.update`.
    #[cfg(unix)]
    pub fn apply_asked(&self, req: &Request, progress: &mut dyn FnMut(Phase), may_install: &dyn Fn() -> Result<(), String>) -> Result<(), String> {
        self.apply(req, progress, may_install)
    }

    /// On Windows the address and checksum of that version's zip come from the release itself.
    #[cfg(windows)]
    pub fn apply_asked(&self, req: &Request, progress: &mut dyn FnMut(Phase), may_install: &dyn Fn() -> Result<(), String>) -> Result<(), String> {
        self.check_asked(req)?;
        let own = self.resolve(Some(&req.version))?;
        self.apply(&own, progress, may_install)
    }

    fn run(&self, cmd: Command) -> Result<String, String> {
        self.runner.lock().unwrap().run(&cmd).map(|o| o.output).map_err(|e| e.to_string())
    }

    #[cfg(unix)]
    fn execute(&self, steps: &[Step]) -> Result<(), String> {
        for s in steps {
            log(s.display().lines().next().unwrap_or(""));
        }
        service::execute(steps, self.runner.lock().unwrap().as_mut()).map_err(|e| e.to_string())
    }

    fn curl(&self, url: &str, out: &Path) -> Result<(), String> {
        let out = out.to_string_lossy();
        let max = MAX_DOWNLOAD_BYTES.to_string();
        self.run(Command::new(
            &curl(),
            &["-q", "-fsSL", "--proto", self.protocols, "--proto-redir", self.protocols, "--max-filesize", &max, "--max-time", "600", "-o", &out, url],
        ))
        .map(|_| ())
    }

    /// The request for `version` (the newest release when None), with the checksum read from the release.
    pub fn resolve(&self, version: Option<&str>) -> Result<Request, String> {
        let text = |url: &str| {
            self.run(Command::new(&curl(), &["-q", "-fsSL", "--proto", self.protocols, "--proto-redir", self.protocols, "--max-time", "60", url]))
        };
        let version = match version {
            Some(v) => v.to_string(),
            None => {
                let listing = text(RELEASES_API).map_err(|e| format!("Could not ask GitHub for the newest release ({e})."))?;
                newest_version(&listing).ok_or("No lab-agent-v* release was found.")?
            }
        };
        parse_version(&version).ok_or("That is not a version number.")?;
        let url = archive_url(&self.release_base, &version);
        let sum = text(&format!("{url}.sha256")).map_err(|e| format!("Could not read the release's checksum ({e})."))?;
        let sha256 = sum.split_whitespace().next().unwrap_or("").to_string();
        Ok(Request { version, url, sha256 })
    }

    /// The installer's file steps for the new (or the previous) pair of files.
    #[cfg(unix)]
    pub fn swap_steps(&self, binary: &Path, app: Option<&Path>) -> Vec<Step> {
        service::place_files(&self.layout.bin, &self.layout.helper_app, binary, app)
    }

    #[cfg(unix)]
    fn restart_after_install(&self) -> Result<(), String> {
        self.execute(&self.restart_steps())
    }

    #[cfg(unix)]
    fn restart_after_rollback(&self) -> Result<(), String> {
        self.execute(&self.restart_steps())
    }

    /// Removes the rollback watchdog's job.
    #[cfg(unix)]
    fn drop_watchdog(&self) {
        let _ = std::fs::remove_file(&self.layout.watch_plist);
        // Last: inside the watchdog this ends its own job.
        let _ = self.execute(&[Step::Run(Command::new("launchctl", &["bootout", &format!("system/{WATCH_LABEL}")]).tolerant())]);
    }

    #[cfg(unix)]
    fn restart_steps(&self) -> Vec<Step> {
        vec![
            Step::Run(Command::new("launchctl", &["kickstart", "-k", &format!("gui/{}/{HELPER_LABEL}", self.console_uid)]).tolerant()),
            // Last: inside the service this kills the process that runs it.
            Step::Run(Command::new("launchctl", &["kickstart", "-k", &format!("system/{SERVICE_LABEL}")])),
        ]
    }

    /// Downloads, checks, swaps and restarts. `may_install` is asked once more just before anything is replaced.
    pub fn apply(&self, req: &Request, progress: &mut dyn FnMut(Phase), may_install: &dyn Fn() -> Result<(), String>) -> Result<(), String> {
        self.check(req)?;
        log(format!("{} -> {} from {}", self.current_version, req.version, req.url));
        std::fs::create_dir_all(&self.layout.work).map_err(|e| format!("Could not make the update folder: {e}"))?;
        set_private(&self.layout.work)?;
        let _lock = lock(&self.layout.work.join("lock"))?;
        if self.layout.marker().exists() || self.layout.restoring().exists() {
            return Err(ALREADY.into());
        }
        let dir = self.layout.download();
        let _ = std::fs::remove_dir_all(&dir);
        let result = self.apply_in(req, &dir, progress, may_install);
        let _ = std::fs::remove_dir_all(&dir);
        match &result {
            Ok(()) => log("restart requested"),
            Err(e) => log(format!("failed: {e}")),
        }
        result
    }

    fn apply_in(&self, req: &Request, dir: &Path, progress: &mut dyn FnMut(Phase), may_install: &dyn Fn() -> Result<(), String>) -> Result<(), String> {
        let pkg = dir.join("pkg");
        std::fs::create_dir_all(&pkg).map_err(|e| format!("Could not make the update folder: {e}"))?;
        set_private(dir)?;

        progress(Phase::Downloading);
        let tarball = dir.join(archive_name(&req.version));
        self.curl(&req.url, &tarball).map_err(|e| {
            log(e);
            "The download failed. Check that this device is online.".to_string()
        })?;

        progress(Phase::Checking);
        let bytes = std::fs::read(&tarball).map_err(|e| format!("Could not read the download: {e}"))?;
        let sha256 = hex::encode(Sha256::digest(&bytes));
        if !sha256.eq_ignore_ascii_case(&req.sha256) {
            return Err(MISMATCH.into());
        }
        // LA16: before anything of it is unpacked or run, whoever asked for it.
        let sig = dir.join("signature");
        let signed = self.curl(&format!("{}{}", req.url, release_sig::SUFFIX), &sig).is_ok()
            && std::fs::read_to_string(&sig).is_ok_and(|s| release_sig::signed(&self.keys, &release_sig::statement(platform(), &req.version, &sha256), &s));
        if !signed {
            return Err(UNSIGNED.into());
        }
        self.run(Command::new(&tar(), &[UNPACK_FLAGS, &tarball.to_string_lossy(), "-C", &pkg.to_string_lossy()]))
            .map_err(|_| "The download could not be unpacked, so nothing was changed.".to_string())?;
        let (bin, app) = (pkg.join(PACKAGE_BIN), pkg.join(PACKAGE_APP));
        // `symlink_metadata`: a link in the archive must not make root copy some other file into place.
        let is = |p: &Path, dir: bool| std::fs::symlink_metadata(p).map(|m| if dir { m.is_dir() } else { m.is_file() }).unwrap_or(false);
        if !is(&bin, false) || !is(&app, APP_IS_DIR) {
            return Err("The download does not hold grlab and its helper, so nothing was changed.".into());
        }
        let reported = self.run(Command::new(&bin.to_string_lossy(), &["--version"])).map_err(|_| format!("The new grlab does not run on this {COMPUTER}."))?;
        if reported.trim() != format!("grlab {}", req.version) {
            return Err(format!("The download is not version {}, so nothing was changed.", req.version));
        }

        may_install()?;
        progress(Phase::Installing);
        self.install(req, &bin, &app)?;

        progress(Phase::Restarting);
        std::thread::sleep(self.restart_delay);
        if let Err(e) = self.restart_after_install() {
            self.roll_back();
            return Err(format!("The new version could not be started ({e}). The old one was put back."));
        }
        Ok(())
    }

    /// Back up, mark, swap, start the watchdog. Anything that fails puts the old files back before returning.
    #[cfg(unix)]
    fn install(&self, req: &Request, bin: &Path, app: &Path) -> Result<(), String> {
        let l = &self.layout;
        let failed = |e: String| format!("The files could not be replaced ({e}). The old version is still installed.");
        let _ = std::fs::remove_dir_all(l.previous_app());
        let mut backup = vec![Step::CopyFile { from: l.bin.clone(), to: l.previous_bin(), mode: 0o700 }];
        if l.helper_app.is_dir() {
            backup.push(Step::Run(Command::new("ditto", &[&l.helper_app.to_string_lossy(), &l.previous_app().to_string_lossy()])));
        }
        self.execute(&backup).map_err(failed)?;

        let marker = Marker { from: self.current_version.clone(), to: req.version.clone(), console_uid: self.console_uid };
        let plist = service::watch_plist(&l.previous_bin(), self.console_uid);
        // The watchdog's plist is on disk before the swap: a power cut half-way still gets it run at the next boot.
        self.execute(&[
            Step::WriteFile { path: l.marker(), contents: serde_json::to_string(&marker).expect("serialises"), mode: 0o600 },
            Step::WriteFile { path: l.watch_plist.clone(), contents: plist, mode: 0o644 },
        ])
        .map_err(failed)?;

        let mut swap = self.swap_steps(bin, Some(app));
        swap.extend([
            Step::Run(Command::new("launchctl", &["bootout", &format!("system/{WATCH_LABEL}")]).tolerant()),
            Step::Run(Command::new("launchctl", &["bootstrap", "system", &l.watch_plist.to_string_lossy()])),
        ]);
        if let Err(e) = self.execute(&swap) {
            self.roll_back();
            return Err(failed(e));
        }
        Ok(())
    }

    /// Puts the previous files back and forgets the pending update. Does not restart anything. False when the files
    /// could not be put back: the backup, the marker and the watchdog stay, so it is tried again at the next boot.
    #[cfg(unix)]
    fn roll_back(&self) -> bool {
        let l = &self.layout;
        let app = l.previous_app();
        if let Err(e) = self.execute(&self.swap_steps(&l.previous_bin(), app.is_dir().then_some(app.as_path()))) {
            log(format!("could not put the previous version back: {e}"));
            return false;
        }
        let _ = std::fs::remove_file(l.marker());
        let _ = std::fs::remove_file(l.restoring());
        let _ = std::fs::remove_file(&l.watch_plist);
        true
    }

    fn pending(&self) -> Option<Marker> {
        let text = std::fs::read_to_string(self.layout.marker()).ok()?;
        serde_json::from_str(&text).ok()
    }

    /// True when this agent is the new version of an update that still waits to be confirmed.
    pub fn awaits_confirmation(&self) -> bool {
        self.pending().is_some_and(|m| m.to == self.current_version)
    }

    /// The new agent is up: drop the previous files and the watchdog. False when there was nothing to confirm.
    pub fn confirm(&self) -> bool {
        let l = &self.layout;
        // Removing the marker is the claim: if the watchdog got there first, this fails and nothing else happens.
        if !self.awaits_confirmation() || std::fs::remove_file(l.marker()).is_err() {
            return false;
        }
        log(format!("{} started and is confirmed", self.current_version));
        let _ = std::fs::remove_file(l.previous_bin());
        remove_app(&l.previous_app());
        let _ = std::fs::remove_file(l.failure());
        self.drop_watchdog();
        true
    }

    /// `grlab update-watch`, run by the one-shot LaunchDaemon with the previous binary. True when it had to restore.
    pub fn watch(&self) -> bool {
        let l = &self.layout;
        let started = Instant::now();
        while l.marker().exists() && started.elapsed() < self.watch_window {
            std::thread::sleep(Duration::from_millis(100));
        }
        // `restoring` left over means a restore was itself interrupted: do it again.
        let claimed = std::fs::rename(l.marker(), l.restoring()).is_ok() || l.restoring().exists();
        if claimed {
            log("the new version did not start in time: putting the previous one back");
            let marker: Option<Marker> = std::fs::read_to_string(l.restoring()).ok().and_then(|t| serde_json::from_str(&t).ok());
            let version = marker.map(|m| m.to).unwrap_or_else(|| "The new version".into());
            let restored = self.roll_back();
            self.record_failure(&if restored {
                format!("Version {version} did not start, so the previous one was put back.")
            } else {
                format!("Version {version} did not start and the previous one could not be put back. Run the install command on the laptop.")
            });
            if let Err(e) = self.restart_after_rollback() {
                log(format!("restart after rollback failed: {e}"));
            }
            if !restored {
                return true;
            }
            let _ = std::fs::remove_file(l.previous_bin());
            remove_app(&l.previous_app());
        }
        self.drop_watchdog();
        claimed
    }

    /// An update is being applied, here or by a `grlab update` run by hand, or waits to be confirmed.
    pub fn busy(&self) -> bool {
        let l = &self.layout;
        let fresh = |p: PathBuf| std::fs::metadata(p).and_then(|m| m.modified()).is_ok_and(|at| at.elapsed().map_or(true, |age| age < UNDER_WAY));
        fresh(l.marker()) || fresh(l.restoring()) || (l.work.is_dir() && lock(&l.work.join("lock")).is_err())
    }

    /// The last update did not start and was undone, and no host has heard yet.
    pub fn rolled_back(&self) -> bool {
        std::fs::read_to_string(self.layout.failure()).is_ok_and(|t| t.contains("did not start"))
    }

    /// Restarts the service and the helper. When it works, this process does not outlive it.
    #[cfg(unix)]
    pub fn restart_agent(&self) -> Result<(), String> {
        self.execute(&self.restart_steps())
    }

    #[cfg(windows)]
    pub fn restart_agent(&self) -> Result<(), String> {
        self.run(Command::new(&self.layout.bin.to_string_lossy(), &["restart-service", "--detach"])).map(|_| ())
    }

    pub fn record_failure(&self, reason: &str) {
        let _ = std::fs::create_dir_all(&self.layout.work);
        let _ = std::fs::write(self.layout.failure(), reason);
    }

    /// The failure nobody has heard, once.
    pub fn take_failure(&self) -> Option<String> {
        let reason = std::fs::read_to_string(self.layout.failure()).ok()?;
        let _ = std::fs::remove_file(self.layout.failure());
        Some(reason)
    }

    /// What `grlab update --dry-run` prints.
    #[cfg(unix)]
    pub fn describe(&self, req: &Request) -> Vec<String> {
        let dir = self.layout.download();
        let mut out = vec![
            format!("download {} into {} (root only)", req.url, dir.display()),
            format!("check SHA-256 {}", req.sha256),
            format!("check the release's signature in {}{}", req.url, release_sig::SUFFIX),
            format!("check that the packaged grlab --version says {}", req.version),
            format!("keep the installed files as {} and {}", self.layout.previous_bin().display(), self.layout.previous_app().display()),
            format!("write {} and start the {} s rollback watchdog", self.layout.marker().display(), self.watch_window.as_secs()),
        ];
        out.extend(self.swap_steps(&dir.join("pkg/grlab"), Some(&dir.join("pkg/GreenroomLabHelper.app"))).iter().map(Step::display));
        out.extend(self.restart_steps().iter().map(Step::display));
        out.push(format!("log: {SERVICE_LOG}"));
        out
    }
}

/// The backed-up helper: an app bundle on macOS, one file on Windows.
fn remove_app(path: &Path) {
    let _ = if APP_IS_DIR { std::fs::remove_dir_all(path) } else { std::fs::remove_file(path) };
}

#[cfg(windows)]
fn set_private(path: &Path) -> Result<(), String> {
    crate::win::protect_dir(path).map_err(|e| format!("Could not protect the update folder: {e}"))
}

/// One update at a time, across the service and a `grlab update` run by hand. Released when the file closes.
#[cfg(windows)]
fn lock(path: &Path) -> Result<std::fs::File, String> {
    use std::os::windows::io::AsRawHandle;
    use windows_sys::Win32::Storage::FileSystem::{LockFileEx, LOCKFILE_EXCLUSIVE_LOCK, LOCKFILE_FAIL_IMMEDIATELY};
    let f = std::fs::File::create(path).map_err(|e| format!("Could not lock the update folder: {e}"))?;
    // SAFETY: a handle this function owns; zeroed OVERLAPPED means offset 0.
    let locked = unsafe {
        let mut at = std::mem::zeroed();
        LockFileEx(f.as_raw_handle().cast(), LOCKFILE_EXCLUSIVE_LOCK | LOCKFILE_FAIL_IMMEDIATELY, 0, 1, 0, &mut at)
    };
    if locked == 0 {
        return Err(ALREADY.into());
    }
    Ok(f)
}

#[cfg(unix)]
fn set_private(path: &Path) -> Result<(), String> {
    use std::os::unix::fs::PermissionsExt;
    std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o700)).map_err(|e| format!("Could not protect the update folder: {e}"))
}

/// One update at a time, across the service and a `grlab update` run by hand. Released when the file closes.
#[cfg(unix)]
fn lock(path: &Path) -> Result<std::fs::File, String> {
    use std::os::fd::AsRawFd;
    let f = std::fs::File::create(path).map_err(|e| format!("Could not lock the update folder: {e}"))?;
    // SAFETY: flock on a descriptor this function owns.
    if unsafe { libc::flock(f.as_raw_fd(), libc::LOCK_EX | libc::LOCK_NB) } != 0 {
        return Err(ALREADY.into());
    }
    Ok(f)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn req(v: &str) -> Request {
        Request { version: v.into(), url: archive_url(RELEASE_BASE, v), sha256: "a".repeat(64) }
    }

    // `-q` only works as the first argument.
    #[cfg(debug_assertions)]
    #[test]
    fn curl_reads_no_curlrc() {
        let runner = crate::commands::RecordingRunner::default();
        let log = runner.log.clone();
        let env = UpdateEnv::for_tests(Layout::system(), "https://example.invalid", "0.0.1", Box::new(runner));
        env.resolve(None).unwrap_err();
        env.resolve(Some("9.9.9")).unwrap();
        env.curl("https://example.invalid/x", Path::new("x")).unwrap();
        let ran = log.lock().unwrap();
        assert_eq!(ran.len(), 3);
        for c in ran.iter() {
            assert_eq!(c.args[0], "-q", "{}", c.display());
        }
    }

    #[test]
    fn versions_are_three_numbers_and_compare_as_numbers() {
        assert!(parse_version("0.10.0") > parse_version("0.9.9"));
        assert!(parse_version("1.0.0") > parse_version("0.99.99"));
        for bad in ["", "1.0", "1.0.0.0", "1.0.0-beta", "v1.0.0", "1..0", "1.0.0/../x", "+1.0.0"] {
            assert_eq!(parse_version(bad), None, "{bad}");
        }
    }

    #[cfg(windows)]
    #[test]
    fn on_windows_only_a_release_with_this_processors_zip_counts() {
        let zip = archive_name("0.3.0");
        let json = format!(r#"[{{"tag_name":"lab-agent-v0.4.0","assets":[{{"name":"grlab-macos-0.4.0.tar.gz"}}]}},{{"tag_name":"lab-agent-v0.3.0","assets":[{{"name":"{zip}"}}]}}]"#);
        assert_eq!(newest_version(&json).as_deref(), Some("0.3.0"));
        let good = req("0.3.0");
        assert!(good.url.ends_with(&zip) && check(&good, RELEASE_BASE, "0.1.0").is_ok());
    }

    #[cfg(unix)]
    #[test]
    fn only_the_exact_release_address_is_accepted() {
        let good = req("0.2.0");
        assert_eq!(good.url, "https://github.com/Sibhimanyu/greenroom/releases/download/lab-agent-v0.2.0/grlab-macos-0.2.0.tar.gz");
        assert!(check(&good, RELEASE_BASE, "0.1.0").is_ok());
        for url in [
            "http://github.com/Sibhimanyu/greenroom/releases/download/lab-agent-v0.2.0/grlab-macos-0.2.0.tar.gz",
            "https://github.com/someone/greenroom/releases/download/lab-agent-v0.2.0/grlab-macos-0.2.0.tar.gz",
            "https://github.com.evil.example/Sibhimanyu/greenroom/releases/download/lab-agent-v0.2.0/grlab-macos-0.2.0.tar.gz",
            "https://github.com/Sibhimanyu/greenroom/releases/download/lab-agent-v0.3.0/grlab-macos-0.3.0.tar.gz",
            "https://github.com/Sibhimanyu/greenroom/releases/download/lab-agent-v0.2.0/grlab-macos-0.2.0.tar.gz?x=1",
            "file:///tmp/grlab-macos-0.2.0.tar.gz",
        ] {
            let mut r = good.clone();
            r.url = url.into();
            assert!(check(&r, RELEASE_BASE, "0.1.0").unwrap_err().contains("refused"), "{url}");
        }
    }

    #[test]
    fn same_or_older_versions_and_bad_checksums_are_refused() {
        assert!(check(&req("0.1.0"), RELEASE_BASE, "0.1.0").unwrap_err().contains("not newer"));
        assert!(check(&req("0.0.9"), RELEASE_BASE, "0.1.0").unwrap_err().contains("not newer"));
        let mut r = req("0.2.0");
        r.sha256 = "abc".into();
        assert!(check(&r, RELEASE_BASE, "0.1.0").is_err());
    }

    #[cfg(unix)]
    #[test]
    fn newest_release_skips_drafts_and_the_apps_own_tags() {
        let json = r#"[{"tag_name":"v9.0.0"},{"tag_name":"lab-agent-v0.2.0","prerelease":true},
            {"tag_name":"lab-agent-v0.10.0","draft":false},{"tag_name":"lab-agent-v0.11.0","draft":true},{"tag_name":"lab-agent-vnext"}]"#;
        assert_eq!(newest_version(json).as_deref(), Some("0.10.0"));
        assert_eq!(newest_version("[]"), None);
        assert_eq!(newest_version("{\"message\":\"rate limited\"}"), None);
    }
}
