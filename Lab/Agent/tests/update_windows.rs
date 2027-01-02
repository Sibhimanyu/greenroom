//! `agent.update` on Windows without a service or the network: a temp install, a `file://` release folder and
//! `schtasks` stubbed (`curl` and `tar` run for real). The package holds the real built `grlab.exe`; the "installed"
//! one is not a program, so the hand-over fails and everything has to be put back.
#![cfg(all(windows, debug_assertions))]

use std::sync::{Arc, Mutex};

use labagent::commands::{Command, CommandOutput, CommandRunner, SystemRunner};
use labagent::update::{archive_name, Layout, Phase, Request, UpdateEnv};
use sha2::{Digest, Sha256};

struct StubTasks(Arc<Mutex<Vec<String>>>);

impl CommandRunner for StubTasks {
    fn run(&mut self, cmd: &Command) -> anyhow::Result<CommandOutput> {
        if cmd.program.ends_with("schtasks.exe") || cmd.program.ends_with("taskkill.exe") {
            self.0.lock().unwrap().push(cmd.display());
            return Ok(CommandOutput { success: true, output: String::new() });
        }
        SystemRunner.run(cmd)
    }
}

#[test]
fn a_download_is_checked_unpacked_and_staged_and_put_back_if_it_cannot_be_handed_over() {
    let dir = tempfile::tempdir().unwrap();
    let root = dir.path();
    let install = root.join("Greenroom Lab");
    std::fs::create_dir_all(&install).unwrap();
    std::fs::write(install.join("grlab.exe"), "not a program").unwrap();
    std::fs::write(install.join("grlab-helper.exe"), "old helper").unwrap();

    let version = env!("CARGO_PKG_VERSION");
    let pkg = root.join("pkg");
    std::fs::create_dir_all(&pkg).unwrap();
    std::fs::copy(env!("CARGO_BIN_EXE_grlab"), pkg.join("grlab.exe")).unwrap();
    std::fs::write(pkg.join("grlab-helper.exe"), "new helper").unwrap();
    let folder = root.join(format!("releases/lab-agent-v{version}"));
    std::fs::create_dir_all(&folder).unwrap();
    let zip = folder.join(archive_name(version));
    let tar = format!(r"{}\System32\tar.exe", std::env::var("SystemRoot").unwrap());
    let made = std::process::Command::new(tar).args(["-a", "-cf"]).arg(&zip).arg("-C").arg(&pkg).args(["grlab.exe", "grlab-helper.exe"]).status().unwrap();
    assert!(made.success());
    let sha256 = hex::encode(Sha256::digest(std::fs::read(&zip).unwrap()));

    let base = format!("file:///{}", root.join("releases").display().to_string().replace('\\', "/"));
    let layout = Layout { bin: install.join("grlab.exe"), helper_app: install.join("grlab-helper.exe"), work: root.join("update"), watch_plist: root.join("watch") };
    let tasks = Arc::new(Mutex::new(Vec::new()));
    let signature = labagent::release_sig::test_key::sign(&labagent::release_sig::statement(labagent::update::platform(), version, &sha256));
    std::fs::write(folder.join(format!("{}.sig", archive_name(version))), signature).unwrap();
    let env = UpdateEnv::for_tests(layout.clone(), &base, "0.0.1", Box::new(StubTasks(tasks.clone())));
    std::fs::write(folder.join(format!("{}.sha256", archive_name(version))), format!("{sha256}  {}\n", archive_name(version))).unwrap();
    // What a host really sends: the Mac package's address and checksum. Only the version may be used.
    let request = Request {
        version: version.into(),
        url: format!("{base}/lab-agent-v{version}/grlab-macos-{version}.tar.gz"),
        sha256: "b".repeat(64),
    };
    assert!(env.check_asked(&request).is_ok());
    assert!(env.check_asked(&Request { version: "0.0.1".into(), ..request.clone() }).unwrap_err().contains("not newer"));

    let mut phases = Vec::new();
    let error = env.apply_asked(&request, &mut |p| phases.push(p), &|| Ok(())).unwrap_err();
    assert_eq!(phases, [Phase::Downloading, Phase::Checking, Phase::Installing, Phase::Restarting], "{error}");
    assert!(error.contains("could not be started"), "{error}");
    assert_eq!(std::fs::read_to_string(&layout.bin).unwrap(), "not a program");
    assert_eq!(std::fs::read_to_string(&layout.helper_app).unwrap(), "old helper");
    assert_eq!(std::fs::read_to_string(layout.previous_app()).unwrap(), "old helper");
    assert!(!layout.marker().exists() && !root.join("Greenroom Lab.staged").exists());
    assert!(tasks.lock().unwrap().iter().any(|t| t.contains("/create") && t.contains("update-watch")));
}
