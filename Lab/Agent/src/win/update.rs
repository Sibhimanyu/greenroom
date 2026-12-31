//! The Windows half of `update.rs` (its child module): the same checks, download, marker, confirmation and rollback
//! rules, with a zip for the package and a service instead of launch jobs. The new files are staged beside the install
//! folder; a detached copy of the OLD grlab (`update-apply`) stops the service, swaps them, starts it and then
//! watches, as the macOS watchdog does. A scheduled task runs `update-watch` if the PC restarts half-way.

use std::os::windows::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::Duration;

use super::{Layout, Marker, Request, UpdateEnv};
use crate::commands::Command;
use crate::config::SERVICE_LOG;
use crate::service::{self, WATCH_TASK};
use crate::win::system32;

const DETACHED_PROCESS: u32 = 0x0000_0008;
const CREATE_NEW_PROCESS_GROUP: u32 = 0x0000_0200;

fn log(msg: impl AsRef<str>) {
    eprintln!("[grlab] update: {}", msg.as_ref());
}

fn helper_name(layout: &Layout) -> PathBuf {
    layout.helper_app.file_name().map(PathBuf::from).unwrap_or_default()
}

fn same_contents(a: &Path, b: &Path) -> bool {
    matches!((std::fs::read(a), std::fs::read(b)), (Ok(a), Ok(b)) if a == b)
}

impl UpdateEnv {
    fn install_dir(&self) -> PathBuf {
        self.layout.bin.parent().map(PathBuf::from).unwrap_or_default()
    }

    fn staged(&self) -> (PathBuf, PathBuf) {
        let dir = service::staged_dir(&self.install_dir());
        (dir.join("grlab.exe"), dir.join(helper_name(&self.layout)))
    }

    /// Back up, stage, mark and register the boot-time watchdog. Nothing installed is touched yet.
    pub(super) fn install(&self, req: &Request, bin: &Path, app: &Path) -> Result<(), String> {
        let l = &self.layout;
        let failed = |e: String| format!("The files could not be replaced ({e}). The old version is still installed.");
        let copy = |from: &Path, to: &Path| std::fs::copy(from, to).map(|_| ()).map_err(|e| failed(format!("{}: {e}", to.display())));
        let (new_bin, new_app) = self.staged();
        std::fs::create_dir_all(service::staged_dir(&self.install_dir())).map_err(|e| failed(e.to_string()))?;
        copy(&l.bin, &l.previous_bin())?;
        let _ = std::fs::remove_file(l.previous_app());
        if l.helper_app.is_file() {
            copy(&l.helper_app, &l.previous_app())?;
        }
        copy(bin, &new_bin)?;
        copy(app, &new_app)?;
        let marker = Marker { from: self.current_version.clone(), to: req.version.clone(), console_uid: self.console_uid };
        crate::identity::write_private(&l.marker(), &serde_json::to_vec(&marker).expect("serialises")).map_err(|e| failed(e.to_string()))?;
        let command = format!("\"{}\" update-watch --console-uid 0", l.previous_bin().display());
        self.run(Command::new(&system32("schtasks.exe"), &["/create", "/tn", WATCH_TASK, "/sc", "onstart", "/ru", "SYSTEM", "/rl", "highest", "/f", "/tr", &command]))
            .map_err(failed)?;
        Ok(())
    }

    /// Hands over to a detached copy of the old grlab: this process is stopped by it.
    pub(super) fn restart_after_install(&self) -> Result<(), String> {
        std::process::Command::new(self.layout.previous_bin())
            .arg("update-apply")
            .current_dir(&self.layout.work)
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .creation_flags(DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP)
            .spawn()
            .map(|_| ())
            .map_err(|e| e.to_string())
    }

    pub(super) fn restart_after_rollback(&self) -> Result<(), String> {
        service::start_service().map_err(|e| e.to_string())
    }

    fn stop(&self) -> Result<(), String> {
        service::stop_service().map_err(|e| e.to_string())?;
        let _ = self.run(Command::new(&system32("taskkill.exe"), &["/F", "/IM", &helper_name(&self.layout).to_string_lossy()]).tolerant());
        Ok(())
    }

    /// Puts the previous files back and forgets the pending update. Does not start anything. False when the files
    /// could not be put back: the backup, the marker and the watchdog stay, so it is tried again at the next boot.
    pub(super) fn roll_back(&self) -> bool {
        let l = &self.layout;
        let app = l.previous_app();
        let changed = !same_contents(&l.previous_bin(), &l.bin) || (app.is_file() && !same_contents(&app, &l.helper_app));
        if changed {
            let put_back = self.stop().and_then(|()| {
                service::copy_when_free(&l.previous_bin(), &l.bin).map_err(|e| e.to_string())?;
                if app.is_file() {
                    service::copy_when_free(&app, &l.helper_app).map_err(|e| e.to_string())?;
                }
                Ok(())
            });
            if let Err(e) = put_back {
                log(format!("could not put the previous version back: {e}"));
                return false;
            }
        }
        let _ = std::fs::remove_dir_all(service::staged_dir(&self.install_dir()));
        let _ = std::fs::remove_file(l.marker());
        let _ = std::fs::remove_file(l.restoring());
        true
    }

    /// `grlab restart-service --detach` starts a copy that outlives the service; the copy stops and starts it.
    pub fn restart_service(&self, detach: bool) -> Result<(), String> {
        if detach {
            return std::process::Command::new(&self.layout.bin)
                .arg("restart-service")
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .creation_flags(DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP)
                .spawn()
                .map(|_| ())
                .map_err(|e| e.to_string());
        }
        // Let the `started` answer and this command's caller finish.
        std::thread::sleep(Duration::from_secs(1));
        self.stop()?;
        service::start_service().map_err(|e| e.to_string())
    }

    /// Removes the boot-time task.
    pub(super) fn drop_watchdog(&self) {
        let _ = self.run(Command::new(&system32("schtasks.exe"), &["/delete", "/tn", WATCH_TASK, "/f"]).tolerant());
    }

    fn swap(&self) -> Result<(), String> {
        let l = &self.layout;
        let (new_bin, new_app) = self.staged();
        self.stop()?;
        for (from, to) in [(&new_bin, &l.bin), (&new_app, &l.helper_app)] {
            service::copy_when_free(from, to).map_err(|e| e.to_string())?;
        }
        let _ = std::fs::remove_dir_all(service::staged_dir(&self.install_dir()));
        Ok(())
    }

    /// `grlab update-apply`, run detached from the previous binary: swap the staged files in once the service has
    /// stopped, start it, then watch for its confirmation.
    pub fn update_apply(&self) -> bool {
        // Let the `restarting` message reach the host.
        std::thread::sleep(Duration::from_secs(1));
        if let Err(e) = self.swap() {
            log(format!("could not install the new version: {e}"));
            self.roll_back();
            self.record_failure("The new version could not be installed, so the previous one was put back.");
            self.drop_watchdog();
            if let Err(e) = self.restart_after_rollback() {
                log(format!("restart failed: {e}"));
            }
            return false;
        }
        if let Err(e) = service::start_service() {
            // The watch below puts the previous version back.
            log(format!("the new version did not start: {e}"));
        }
        self.watch();
        true
    }

    /// What `grlab update --dry-run` prints.
    pub fn describe(&self, req: &Request) -> Vec<String> {
        let dir = self.layout.download();
        let (new_bin, _) = self.staged();
        vec![
            format!("download {} into {} (SYSTEM and Administrators only)", req.url, dir.display()),
            format!("check SHA-256 {}", req.sha256),
            format!("check that the packaged grlab --version says {}", req.version),
            format!("keep the installed files as {} and {}", self.layout.previous_bin().display(), self.layout.previous_app().display()),
            format!("stage the new files in {}", new_bin.parent().unwrap_or(&new_bin).display()),
            format!("stop the service, swap the files, start it; {} s rollback watch", self.watch_window.as_secs()),
            format!("log: {SERVICE_LOG}"),
        ]
    }
}
