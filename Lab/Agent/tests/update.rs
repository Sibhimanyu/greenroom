//! `agent.update` without root or network: a temp install root, a `file://` release folder, `launchctl` stubbed
//! (everything else, `curl`, `tar`, `ditto`, runs for real inside the temp folder).
#![cfg(all(unix, debug_assertions))]

use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

use labagent::commands::{Command, CommandOutput, CommandRunner, SystemRunner};
use labagent::release_sig;
use labagent::update::{Layout, Phase, Request, UpdateEnv};
use sha2::{Digest, Sha256};

struct StubLaunchctl {
    log: Arc<Mutex<Vec<String>>>,
    /// Make `launchctl bootstrap` fail, to check the roll back inside an update.
    fail_bootstrap: bool,
}

impl CommandRunner for StubLaunchctl {
    fn run(&mut self, cmd: &Command) -> anyhow::Result<CommandOutput> {
        if cmd.program == "launchctl" {
            self.log.lock().unwrap().push(cmd.display());
            if self.fail_bootstrap && cmd.args[0] == "bootstrap" {
                anyhow::bail!("bootstrap refused");
            }
            return Ok(CommandOutput { success: true, output: String::new() });
        }
        SystemRunner.run(cmd)
    }
}

struct Fixture {
    _dir: tempfile::TempDir,
    root: PathBuf,
    launchctl: Arc<Mutex<Vec<String>>>,
}

fn write_exe(path: &Path, text: &str) {
    use std::os::unix::fs::PermissionsExt;
    std::fs::create_dir_all(path.parent().unwrap()).unwrap();
    std::fs::write(path, text).unwrap();
    std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o755)).unwrap();
}

fn fake_grlab(version: &str) -> String {
    format!("#!/bin/sh\necho grlab {version}\n")
}

impl Fixture {
    /// An install of 0.1.0 and a release folder.
    fn new() -> Fixture {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().canonicalize().unwrap();
        write_exe(&root.join("install/bin/grlab"), &fake_grlab("0.1.0"));
        write_exe(&root.join("install/lib/GreenroomLabHelper.app/Contents/MacOS/helper"), "old helper");
        std::fs::create_dir_all(root.join("releases")).unwrap();
        Fixture { _dir: dir, root, launchctl: Arc::default() }
    }

    fn base(&self) -> String {
        format!("file://{}/releases", self.root.display())
    }

    fn layout(&self) -> Layout {
        Layout {
            bin: self.root.join("install/bin/grlab"),
            helper_app: self.root.join("install/lib/GreenroomLabHelper.app"),
            work: self.root.join("state/update"),
            watch_plist: self.root.join("watch.plist"),
        }
    }

    fn env_as(&self, current: &str, fail_bootstrap: bool) -> UpdateEnv {
        let runner = StubLaunchctl { log: self.launchctl.clone(), fail_bootstrap };
        UpdateEnv::for_tests(self.layout(), &self.base(), current, Box::new(runner))
    }

    fn env(&self) -> UpdateEnv {
        self.env_as("0.1.0", false)
    }

    /// Publishes `version` whose binary says it is `says`, and returns the request a host would send.
    fn publish(&self, version: &str, says: &str) -> Request {
        let pkg = self.root.join("pkg");
        let _ = std::fs::remove_dir_all(&pkg);
        write_exe(&pkg.join("grlab"), &fake_grlab(says));
        write_exe(&pkg.join("GreenroomLabHelper.app/Contents/MacOS/helper"), "new helper");
        let folder = self.root.join(format!("releases/lab-agent-v{version}"));
        std::fs::create_dir_all(&folder).unwrap();
        let name = format!("grlab-macos-{version}.tar.gz");
        let status = std::process::Command::new("/usr/bin/tar")
            .args(["-C", pkg.to_str().unwrap(), "-czf", folder.join(&name).to_str().unwrap(), "grlab", "GreenroomLabHelper.app"])
            .status()
            .unwrap();
        assert!(status.success());
        let sha256 = hex::encode(Sha256::digest(std::fs::read(folder.join(&name)).unwrap()));
        std::fs::write(folder.join(format!("{name}.sha256")), format!("{sha256}  {name}\n")).unwrap();
        std::fs::write(folder.join(format!("{name}.sig")), release_sig::test_key::sign(&release_sig::statement("macos", version, &sha256))).unwrap();
        Request { version: version.into(), url: format!("{}/lab-agent-v{version}/{name}", self.base()), sha256 }
    }

    fn installed(&self) -> (String, String) {
        let l = self.layout();
        (std::fs::read_to_string(l.bin).unwrap(), std::fs::read_to_string(l.helper_app.join("Contents/MacOS/helper")).unwrap())
    }

    fn untouched(&self) -> bool {
        self.installed() == (fake_grlab("0.1.0"), "old helper".into()) && !self.layout().marker().exists()
    }
}

fn apply(env: &UpdateEnv, req: &Request) -> (Result<(), String>, Vec<Phase>) {
    let mut steps = Vec::new();
    let r = env.apply(req, &mut |p| steps.push(p), &|| Ok(()));
    (r, steps)
}

#[test]
fn a_good_update_swaps_the_files_keeps_the_previous_ones_marks_and_restarts() {
    let f = Fixture::new();
    let req = f.publish("0.2.0", "0.2.0");
    let env = f.env();
    assert_eq!(env.resolve(Some("0.2.0")).unwrap(), req, "grlab update reads the release's checksum");
    let (result, steps) = apply(&env, &req);
    result.unwrap();
    assert_eq!(steps, [Phase::Downloading, Phase::Checking, Phase::Installing, Phase::Restarting]);
    assert_eq!(f.installed(), (fake_grlab("0.2.0"), "new helper".into()));
    let l = f.layout();
    assert_eq!(std::fs::read_to_string(l.previous_bin()).unwrap(), fake_grlab("0.1.0"));
    assert!(l.previous_app().join("Contents/MacOS/helper").exists());
    assert!(std::fs::read_to_string(l.marker()).unwrap().contains(r#""to":"0.2.0""#));
    let plist = std::fs::read_to_string(&l.watch_plist).unwrap();
    assert!(plist.contains("update-watch") && plist.contains("grlab.previous") && !plist.contains("KeepAlive"));
    assert!(!l.work.join("download").exists(), "the download is cleared");
    let calls = f.launchctl.lock().unwrap().clone();
    assert_eq!(calls.last().unwrap(), "launchctl kickstart -k system/com.sibhimanyu.greenroom.lab.agent");
    assert!(calls.contains(&"launchctl kickstart -k gui/501/com.sibhimanyu.greenroom.lab.helper".to_string()));

    // The new agent starts and confirms: nothing left over, and the watchdog has nothing to do.
    let new = f.env_as("0.2.0", false);
    assert!(new.awaits_confirmation());
    assert!(new.confirm());
    assert!(!l.marker().exists() && !l.previous_bin().exists() && !l.previous_app().exists() && !l.watch_plist.exists());
    assert!(!env.watch());
    assert_eq!(f.installed().0, fake_grlab("0.2.0"));
}

#[test]
fn a_new_agent_that_never_confirms_is_rolled_back() {
    let f = Fixture::new();
    let req = f.publish("0.2.0", "0.2.0");
    let env = f.env();
    apply(&env, &req).0.unwrap();
    // Another update cannot start while this one is unproven.
    let again = f.publish("0.3.0", "0.3.0");
    assert!(apply(&env, &again).0.unwrap_err().contains("already"));

    assert!(env.watch(), "nobody confirmed");
    assert!(f.untouched());
    assert!(!f.layout().watch_plist.exists() && !f.layout().previous_bin().exists());
    assert!(env.take_failure().unwrap().contains("0.2.0 did not start"));
    assert_eq!(env.take_failure(), None, "told once");
    assert!(!f.env_as("0.2.0", false).confirm(), "too late to confirm");
}

#[test]
fn a_swap_that_fails_half_way_puts_the_old_files_back() {
    let f = Fixture::new();
    let req = f.publish("0.2.0", "0.2.0");
    let env = f.env_as("0.1.0", true);
    let (result, _) = apply(&env, &req);
    assert!(result.unwrap_err().contains("old version is still installed"));
    assert!(f.untouched());
}

#[test]
fn refused_requests_change_nothing() {
    let f = Fixture::new();
    let good = f.publish("0.2.0", "0.2.0");
    let env = f.env();

    let mut wrong_url = good.clone();
    wrong_url.url = format!("file://{}/releases/lab-agent-v0.2.0/../lab-agent-v0.2.0/grlab-macos-0.2.0.tar.gz", f.root.display());
    let (r, steps) = apply(&env, &wrong_url);
    assert!(r.unwrap_err().contains("refused") && steps.is_empty());

    let mut bad_sum = good.clone();
    bad_sum.sha256 = "0".repeat(64);
    let (r, steps) = apply(&env, &bad_sum);
    assert!(r.unwrap_err().contains("checksum"));
    assert_eq!(steps, [Phase::Downloading, Phase::Checking]);

    let old = f.publish("0.1.0", "0.1.0");
    assert!(apply(&env, &old).0.unwrap_err().contains("not newer"));

    let liar = f.publish("0.4.0", "0.3.9");
    assert!(apply(&env, &liar).0.unwrap_err().contains("not version 0.4.0"));

    let busy = env.apply(&good, &mut |_| {}, &|| Err("A session is running.".into()));
    assert!(busy.unwrap_err().contains("session"));

    assert!(f.untouched());
    assert!(f.launchctl.lock().unwrap().is_empty());
}

/// LA16: a missing signature, one for another version or platform, and one by another key all install nothing, before
/// anything of the download is unpacked or run.
#[test]
fn only_a_signed_release_is_installed() {
    let f = Fixture::new();
    let env = f.env();
    let req = f.publish("0.2.0", "0.2.0");
    let file = f.root.join("releases/lab-agent-v0.2.0/grlab-macos-0.2.0.tar.gz.sig");
    let other_version = release_sig::test_key::sign(&release_sig::statement("macos", "0.3.0", &req.sha256));
    let other_platform = release_sig::test_key::sign(&release_sig::statement("windows-x86_64", "0.2.0", &req.sha256));
    let another_key = {
        use ring::signature::Ed25519KeyPair;
        let der = Ed25519KeyPair::generate_pkcs8(&ring::rand::SystemRandom::new()).unwrap();
        let key = base64::Engine::encode(&base64::engine::general_purpose::STANDARD, der.as_ref());
        release_sig::sign(&key, &release_sig::statement("macos", "0.2.0", &req.sha256)).unwrap()
    };
    for (what, signature) in [("another version", Some(other_version)), ("another platform", Some(other_platform)), ("another key", Some(another_key)), ("rubbish", Some("x".into())), ("none", None)] {
        match signature {
            Some(s) => std::fs::write(&file, s).unwrap(),
            None => std::fs::remove_file(&file).unwrap(),
        }
        let (result, steps) = apply(&env, &req);
        assert_eq!(result.unwrap_err(), labagent::update::UNSIGNED, "{what}");
        assert_eq!(steps, [Phase::Downloading, Phase::Checking], "{what}");
        assert!(f.untouched(), "{what}");
    }
}

#[test]
fn a_rollback_that_cannot_restore_keeps_the_backup_and_says_so() {
    let f = Fixture::new();
    let req = f.publish("0.2.0", "0.2.0");
    let env = f.env();
    apply(&env, &req).0.unwrap();
    // Something makes the install folder unwritable to the restore: a folder where the new binary would be copied.
    std::fs::create_dir(f.layout().bin.with_extension("new")).unwrap();
    assert!(env.watch());
    assert!(env.take_failure().unwrap().contains("could not be put back"));
    assert!(f.layout().previous_bin().exists() && f.layout().watch_plist.exists(), "tried again at the next boot");
}

// ---- over the real connection ----

mod wire {
    use super::*;
    use labagent::agent::{self, AgentConfig};
    use labagent::client::{self, Connection, HostIdentity};
    use labagent::config::StateDir;
    use labagent::framing::{read_frame, write_frame, Frame};
    use labagent::helper_ipc::{self, Capabilities, FromHelper};
    use labagent::identity::Identity;
    use labagent::protocol::{Message, StreamKind};

    struct Running {
        agent: agent::RunningAgent,
        state: tempfile::TempDir,
    }

    async fn start(env: UpdateEnv) -> Running {
        // Unix socket paths are short: the state folder lives under /tmp, not the long temp folder.
        let state = tempfile::Builder::new().prefix("lu").tempdir_in("/tmp").unwrap();
        let mut cfg = AgentConfig::loopback(StateDir::new(state.path()));
        cfg.bind.addr.set_port(0);
        cfg.updater = Some(Arc::new(env));
        Running { agent: agent::start(cfg).await.unwrap(), state }
    }

    async fn paired_control(r: &Running) -> Connection {
        let host = HostIdentity { identity: Identity::generate("Room").unwrap(), host_id: "host-room".into(), host_name: "Room".into() };
        let offer = r.agent.open_pairing();
        let peer = client::pair(r.agent.local_addr, &host, &offer.code).await.unwrap();
        let mut c = Connection::connect(r.agent.local_addr, &host, Some(&peer.fingerprint), StreamKind::Control, None).await.unwrap();
        assert!(matches!(c.recv().await.unwrap(), Some(Message::Hello { .. })));
        c
    }

    /// A minimal session helper, so a session can start.
    async fn fake_helper(socket: &Path) -> tokio::net::UnixStream {
        let mut s = tokio::net::UnixStream::connect(socket).await.unwrap();
        assert!(matches!(read_frame(&mut s).await.unwrap(), Some(Frame::Text(_))));
        let hello = FromHelper::HelperHello { v: 1, helper_version: "test".into(), uid: helper_ipc::current_uid(), capabilities: Capabilities::default(), display_width: 100, display_height: 100 };
        write_frame(&mut s, &Frame::Text(hello.to_json())).await.unwrap();
        s
    }

    async fn next(c: &mut Connection) -> Message {
        c.recv_until(|m| matches!(m, Message::AgentUpdateProgress { .. } | Message::AgentUpdateFailed { .. } | Message::SessionStarted { .. }).then(|| m.clone()))
            .await
            .unwrap()
    }

    #[tokio::test]
    async fn a_paired_host_updates_an_idle_device_and_is_refused_during_a_session() {
        let f = Fixture::new();
        let req = f.publish("0.2.0", "0.2.0");
        let running = start(f.env()).await;
        let mut control = paired_control(&running).await;
        let _helper = fake_helper(&StateDir::new(running.state.path()).helper_socket()).await;
        // The helper's arrival is pushed as `status` once the agent has it.
        control.recv_until(|m| matches!(m, Message::Status { helper_connected: true, .. }).then_some(())).await.unwrap();
        let update = Message::AgentUpdate { version: req.version, url: req.url, sha256: req.sha256 };

        control.send(&Message::SessionStart { session_id: "s1".into(), screen: true, camera: false, mic: false, fps: None, max_dimension: None, preview: false, sound: false }).await.unwrap();
        assert!(matches!(next(&mut control).await, Message::SessionStarted { .. }));
        control.send(&update).await.unwrap();
        assert!(matches!(next(&mut control).await, Message::AgentUpdateFailed { reason } if reason.contains("session is running")));
        assert!(f.untouched());
        control.send(&Message::SessionStop { session_id: "s1".into() }).await.unwrap();

        control.send(&update).await.unwrap();
        for step in ["downloading", "checking", "installing", "restarting"] {
            assert_eq!(next(&mut control).await, Message::AgentUpdateProgress { step: step.into() });
        }
        assert_eq!(f.installed().0, fake_grlab("0.2.0"));
        running.agent.shutdown().await;
    }

    #[tokio::test]
    async fn after_a_rollback_the_host_is_told_why_on_its_next_connection() {
        let f = Fixture::new();
        f.env().record_failure("Version 0.2.0 did not start, so the previous one was put back.");
        let running = start(f.env()).await;
        let mut control = paired_control(&running).await;
        assert!(matches!(next(&mut control).await, Message::AgentUpdateFailed { reason } if reason.contains("put back")));
        running.agent.shutdown().await;
    }

    #[tokio::test]
    async fn a_freshly_updated_agent_confirms_itself() {
        let f = Fixture::new();
        let req = f.publish("0.2.0", "0.2.0");
        apply(&f.env(), &req).0.unwrap();
        let running = start(f.env_as("0.2.0", false)).await;
        for _ in 0..100 {
            if !f.layout().marker().exists() {
                break;
            }
            tokio::time::sleep(std::time::Duration::from_millis(50)).await;
        }
        assert!(!f.layout().marker().exists() && !f.layout().previous_bin().exists());
        running.agent.shutdown().await;
    }
}
