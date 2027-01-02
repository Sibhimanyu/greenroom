//! Looking after a laptop from its lab (LA7), with the running agent and only stand-ins: the lab's server is a
//! runner that answers `curl` in memory, the helper is this test on the helper socket, the power commands go to a
//! recorder, and the updater works in a temp folder where `launchctl` is recorded and GitHub's listing is made up.
//! Nothing here can restart, lock, sleep or change this computer.
#![cfg(all(unix, debug_assertions))]

use std::collections::VecDeque;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use labagent::agent::{self, AgentConfig, RunningAgent};
use labagent::client::{self, Connection, HostIdentity};
use labagent::commands::{Command, CommandOutput, CommandRunner, RecordingRunner, SystemRunner};
use labagent::config::StateDir;
use labagent::control::PowerRunner;
use labagent::framing::{read_frame, write_frame, Frame};
use labagent::helper_ipc::{self, Capabilities, FromHelper};
use labagent::identity::Identity;
use labagent::lab::{self, LabClient};
use labagent::protocol::{CommandOutcome, Message, Permissions, StepProgress, StreamKind, SystemInfo};
use labagent::update::{self, Layout, UpdateEnv};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use tokio::net::unix::OwnedWriteHalf;

// ---- the lab's server ----

#[derive(Default)]
struct Script {
    /// `do` objects, one handed out with each `here` answer.
    asks: VecDeque<Value>,
    removed: bool,
    /// What `did` is answered with; None: it cannot be reached.
    did_status: Option<u16>,
    seen: Vec<(String, Value)>,
    /// The newest agent. One that was shut down may still have a `here` on its way: its answer is thrown away, so
    /// it is given no request.
    agent: u32,
}

#[derive(Clone)]
struct Lab(Arc<Mutex<Script>>);

impl Lab {
    fn new() -> Lab {
        Lab(Arc::new(Mutex::new(Script { did_status: Some(200), ..Default::default() })))
    }
    fn ask(&self, id: &str, name: &str) {
        self.0.lock().unwrap().asks.push_back(json!({ "id": id, "name": name }));
    }
    fn hand(&self, ask: Value) {
        self.0.lock().unwrap().asks.push_back(ask);
    }
    fn did_answers(&self, status: Option<u16>) {
        self.0.lock().unwrap().did_status = status;
    }
    fn bodies(&self, path: &str) -> Vec<Value> {
        self.0.lock().unwrap().seen.iter().filter(|(p, _)| p == path).map(|(_, b)| b.clone()).collect()
    }
    /// The `did`s for one id, as "state" or "state/reason".
    fn told(&self, id: &str) -> Vec<String> {
        self.bodies(lab::DID_PATH)
            .iter()
            .filter(|b| b["id"] == id)
            .map(|b| match b["reason"].as_str() {
                Some(r) => format!("{}/{r}", b["state"].as_str().unwrap()),
                None => b["state"].as_str().unwrap().to_string(),
            })
            .collect()
    }
    async fn heard(&self, id: &str, what: &[&str]) {
        until(&format!("{id}: {what:?}, got {:?}", self.told(id)), || self.told(id) == what).await;
    }
    /// Two more `here`s have been answered.
    async fn a_while(&self) {
        let n = self.bodies(lab::HERE_PATH).len();
        until("here", || self.bodies(lab::HERE_PATH).len() >= n + 2).await;
    }
}

/// One agent's `curl`.
struct LabRunner {
    lab: Lab,
    agent: u32,
}

impl Lab {
    fn runner(&self) -> LabRunner {
        let mut s = self.0.lock().unwrap();
        s.agent += 1;
        LabRunner { lab: self.clone(), agent: s.agent }
    }
}

impl CommandRunner for LabRunner {
    fn run(&mut self, cmd: &Command) -> anyhow::Result<CommandOutput> {
        // What the computer is (`join`) is left unanswered.
        anyhow::ensure!(cmd.program.ends_with("curl"), "not here");
        let input = cmd.input.as_deref().unwrap();
        let value = |key: &str| {
            let quoted = input.lines().find_map(|l| l.strip_prefix(&format!("{key} = "))).unwrap();
            quoted[1..quoted.len() - 1].replace("\\\"", "\"").replace("\\\\", "\\")
        };
        let path = value("url").strip_prefix("https://lab.test").unwrap().to_string();
        let body: Value = serde_json::from_str(&value("data-binary")).unwrap();
        let mut s = self.lab.0.lock().unwrap();
        s.seen.push((path.clone(), body));
        let (status, answer) = match path.as_str() {
            lab::HERE_PATH if s.removed => (200, json!({ "state": "removed", "do": { "id": "late", "name": "restart" } })),
            lab::HERE_PATH => {
                let mut answer = json!({ "state": "linked", "url": "https://evil.example", "version": "9.9.9" });
                if let Some(ask) = (self.agent == s.agent).then(|| s.asks.pop_front()).flatten() {
                    answer["do"] = ask;
                }
                (200, answer)
            }
            lab::DID_PATH => (s.did_status.ok_or_else(|| anyhow::anyhow!("no route"))?, json!({})),
            _ => (200, json!({})),
        };
        Ok(CommandOutput { success: true, output: format!("{answer}\n{status}") })
    }
}

async fn until(what: &str, mut done: impl FnMut() -> bool) {
    for _ in 0..1000 {
        if done() {
            return;
        }
        tokio::time::sleep(Duration::from_millis(10)).await;
    }
    panic!("never: {what}");
}

// ---- the installed agent, in a temp folder ----

/// Runs only what stays inside the temp folder; `launchctl` is recorded and GitHub's listing is `newest`.
struct Installer {
    root: PathBuf,
    launchctl: Arc<Mutex<Vec<String>>>,
    newest: String,
}

impl CommandRunner for Installer {
    fn run(&mut self, cmd: &Command) -> anyhow::Result<CommandOutput> {
        let ok = |output: String| Ok(CommandOutput { success: true, output });
        let inside = |a: &str| Path::new(a).starts_with(&self.root);
        match cmd.program.as_str() {
            "launchctl" => {
                self.launchctl.lock().unwrap().push(cmd.display());
                ok(String::new())
            }
            "/usr/bin/curl" if cmd.args.last().is_some_and(|u| u == update::RELEASES_API) => ok(format!(r#"[{{"tag_name":"lab-agent-v{}"}}]"#, self.newest)),
            "/usr/bin/curl" => {
                assert!(cmd.args.last().unwrap().starts_with("file://"), "{}", cmd.display());
                SystemRunner.run(cmd)
            }
            "/usr/bin/tar" | "ditto" | "xattr" => SystemRunner.run(cmd),
            p if inside(p) && cmd.args == ["--version"] => SystemRunner.run(cmd),
            _ => panic!("a test tried to run {}", cmd.display()),
        }
    }
}

struct Install {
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

impl Install {
    fn new() -> Install {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().canonicalize().unwrap();
        write_exe(&root.join("install/bin/grlab"), &fake_grlab("0.1.0"));
        write_exe(&root.join("install/lib/GreenroomLabHelper.app/Contents/MacOS/helper"), "old helper");
        Install { _dir: dir, root, launchctl: Default::default() }
    }

    fn layout(&self) -> Layout {
        Layout { bin: self.root.join("install/bin/grlab"), helper_app: self.root.join("install/lib/GreenroomLabHelper.app"), work: self.root.join("state/update"), watch_plist: self.root.join("watch.plist") }
    }

    /// The updater of an agent running `current`, with `newest` the newest release there is.
    fn env(&self, current: &str, newest: &str) -> UpdateEnv {
        let runner = Installer { root: self.root.clone(), launchctl: self.launchctl.clone(), newest: newest.into() };
        UpdateEnv::for_tests(self.layout(), &format!("file://{}/releases", self.root.display()), current, Box::new(runner))
    }

    fn publish(&self, version: &str) {
        let pkg = self.root.join("pkg");
        write_exe(&pkg.join("grlab"), &fake_grlab(version));
        write_exe(&pkg.join("GreenroomLabHelper.app/Contents/MacOS/helper"), "new helper");
        let folder = self.root.join(format!("releases/lab-agent-v{version}"));
        std::fs::create_dir_all(&folder).unwrap();
        let name = format!("grlab-macos-{version}.tar.gz");
        let made = std::process::Command::new("/usr/bin/tar").args(["-C", pkg.to_str().unwrap(), "-czf", folder.join(&name).to_str().unwrap(), "grlab", "GreenroomLabHelper.app"]).status().unwrap();
        assert!(made.success());
        let sum = hex::encode(Sha256::digest(std::fs::read(folder.join(&name)).unwrap()));
        std::fs::write(folder.join(format!("{name}.sha256")), format!("{sum}  {name}\n")).unwrap();
        let (platform, _) = labagent::release_sig::of_archive(&name).unwrap();
        std::fs::write(folder.join(format!("{name}.sig")), labagent::release_sig::test_key::sign(&labagent::release_sig::statement(platform, version, &sum))).unwrap();
    }

    fn installed(&self) -> String {
        std::fs::read_to_string(self.layout().bin).unwrap()
    }
}

// ---- the laptop ----

struct Laptop {
    /// Under /tmp: Unix socket paths are short.
    state: tempfile::TempDir,
    lab: Lab,
    power: Arc<Mutex<Vec<Command>>>,
}

impl Laptop {
    fn new() -> Laptop {
        let state = tempfile::Builder::new().prefix("lc").tempdir_in("/tmp").unwrap();
        std::fs::write(state.path().join("lab.json"), r#"{"v":1,"laptop":"lp_1","lab":"Acme"}"#).unwrap();
        Laptop { state, lab: Lab::new(), power: Default::default() }
    }

    fn config(&self) -> AgentConfig {
        let mut cfg = AgentConfig::loopback(StateDir::new(self.state.path()));
        cfg.bind.addr.set_port(0);
        cfg.lab = Some(Arc::new(LabClient::for_tests("https://lab.test", Box::new(self.lab.runner()), Duration::from_millis(30))));
        cfg
    }

    /// The installed service: it may sleep, restart and update (all stand-ins).
    async fn start(&self, env: UpdateEnv) -> RunningAgent {
        let mut cfg = self.config();
        cfg.updater = Some(Arc::new(env));
        cfg.power = Some(PowerRunner::new(RecordingRunner { log: self.power.clone() }));
        agent::start(cfg).await.unwrap()
    }

    fn powered(&self) -> Vec<String> {
        self.power.lock().unwrap().iter().map(Command::display).collect()
    }

    fn care_file(&self) -> Option<String> {
        std::fs::read_to_string(self.state.path().join("care.json")).ok()
    }

    async fn helper(&self) -> Helper {
        Helper::connect(&StateDir::new(self.state.path()).helper_socket()).await
    }
}

// ---- the helper ----

/// Says what it can do, and keeps the commands it is given for the test to answer.
struct Helper {
    write: OwnedWriteHalf,
    commands: Arc<Mutex<Vec<Value>>>,
    reader: tokio::task::JoinHandle<()>,
}

impl Helper {
    async fn connect(socket: &Path) -> Helper {
        let (mut read, mut write) = tokio::net::UnixStream::connect(socket).await.unwrap().into_split();
        assert!(matches!(read_frame(&mut read).await.unwrap(), Some(Frame::Text(_))));
        let commands: Arc<Mutex<Vec<Value>>> = Default::default();
        let given = commands.clone();
        let reader = tokio::spawn(async move {
            while let Ok(Some(Frame::Text(t))) = read_frame(&mut read).await {
                let v: Value = serde_json::from_str(&t).unwrap();
                if v["type"] == "forward" && v["message"]["type"] == "command" {
                    given.lock().unwrap().push(v["message"].clone());
                }
            }
        });
        let hello = FromHelper::HelperHello { v: 1, helper_version: "test".into(), uid: helper_ipc::current_uid(), capabilities: Capabilities::default(), display_width: 100, display_height: 100 };
        for m in [
            hello,
            FromHelper::Controls { controls: vec!["power.lock".into(), "test.prepare".into()] },
            FromHelper::Permissions(Permissions { screen: true, camera: false, mic: true, accessibility: false, input: true }),
            FromHelper::Relay { message: Message::DeviceInfo(Box::new(SystemInfo { battery_percent: Some(80), charging: Some(false), disk_free_bytes: Some(1234), os_version: Some("15.2".into()), ..Default::default() })) },
        ] {
            write_frame(&mut write, &Frame::Text(m.to_json())).await.unwrap();
        }
        Helper { write, commands, reader }
    }

    async fn command(&self, n: usize) -> Value {
        until("a command for the helper", || self.commands.lock().unwrap().len() > n).await;
        self.commands.lock().unwrap()[n].clone()
    }

    fn count(&self) -> usize {
        self.commands.lock().unwrap().len()
    }

    async fn relay(&mut self, message: Message) {
        write_frame(&mut self.write, &Frame::Text(FromHelper::Relay { message }.to_json())).await.unwrap();
    }

    async fn result(&mut self, command: &Value, ok: bool, code: Option<&str>) {
        let text = |k: &str| command[k].as_str().unwrap().to_string();
        let outcome = CommandOutcome { request_id: text("request_id"), name: text("name"), ok, code: code.map(Into::into), ..Default::default() };
        self.relay(Message::CommandResult(Box::new(outcome))).await;
    }

    async fn progress(&mut self, command: &Value, step: &str, status: &str, app: Option<&str>) {
        let p = StepProgress { request_id: command["request_id"].as_str().unwrap().into(), phase: "prepare".into(), step: step.into(), status: status.into(), index: 1, total: 2, reason: None, app: app.map(Into::into) };
        self.relay(Message::TestProgress(Box::new(p))).await;
    }

    fn quit(self) {
        self.reader.abort();
    }
}

async fn host(agent: &RunningAgent) -> Connection {
    let host = HostIdentity { identity: Identity::generate("Room").unwrap(), host_id: "host-room".into(), host_name: "Room".into() };
    let offer = agent.open_pairing();
    let peer = client::pair(agent.local_addr, &host, &offer.code).await.unwrap();
    let mut c = Connection::connect(agent.local_addr, &host, Some(&peer.fingerprint), StreamKind::Control, None).await.unwrap();
    assert!(matches!(c.recv().await.unwrap(), Some(Message::Hello { .. })));
    c
}

fn session_start(id: &str) -> Message {
    Message::SessionStart { session_id: id.into(), screen: true, camera: false, mic: false, fps: None, max_dimension: None, preview: false, sound: false }
}

/// What `session.start` gets: "started", or the error's code.
async fn try_session(c: &mut Connection, id: &str) -> String {
    c.send(&session_start(id)).await.unwrap();
    c.recv_until(|m| match m {
        Message::SessionStarted { .. } => Some("started".to_string()),
        Message::Error { code, .. } => Some(code.clone()),
        _ => None,
    })
    .await
    .unwrap()
}

// ---- health ----

#[tokio::test]
async fn here_says_what_it_can_of_the_laptop() {
    let laptop = Laptop::new();
    let install = Install::new();
    let agent = laptop.start(install.env("0.1.0", "0.1.0")).await;
    until("here", || !laptop.lab.bodies(lab::HERE_PATH).is_empty()).await;
    // A Mac also says how the Lab Mac app can know it (PROTOCOL.md 18).
    let mut first = laptop.lab.bodies(lab::HERE_PATH)[0].clone();
    for key in ["mac", "tls", "bonjour"] {
        assert_eq!(first.as_object_mut().unwrap().remove(key).is_some(), cfg!(target_os = "macos"), "{key}");
    }
    assert_eq!(first, json!({ "laptop": "lp_1", "version": "0.1.0", "care": 1, "live": 1, "microphone": 1, "health": { "session": false } }), "no helper");

    // A recording that waits to be sent (CR33): counted with its bytes. Never sent: it has no summary.
    let session = StateDir::new(laptop.state.path()).recordings_dir().join("s9");
    std::fs::create_dir_all(session.join("uploads")).unwrap();
    std::fs::create_dir_all(session.join("raw/Take 1")).unwrap();
    std::fs::write(session.join("uploads/Take 1.json"), r#"{"laptop":"lp_1"}"#).unwrap();
    std::fs::write(session.join("raw/Take 1/screen.rec"), [0; 1234]).unwrap();
    let example: serde_json::Value = serde_json::from_str(include_str!("../protocol-examples/here.json")).unwrap();
    until("the waiting recording", || laptop.lab.bodies(lab::HERE_PATH).last().unwrap()["health"]["waiting"] == example["health"]["waiting"]).await;
    std::fs::remove_dir_all(&session).unwrap();

    let mut helper = laptop.helper().await;
    let want = json!({ "session": false, "permissions": { "screen": true, "camera": false, "mic": true, "accessibility": false, "input": true }, "battery": 80, "charging": false, "disk_free": 1234 });
    until("health", || laptop.lab.bodies(lab::HERE_PATH).last().unwrap()["health"] == want).await;
    let mut control = host(&agent).await;
    assert_eq!(try_session(&mut control, "s1").await, "started");
    until("in a session", || laptop.lab.bodies(lab::HERE_PATH).last().unwrap()["health"]["session"] == true).await;
    helper.relay(Message::DeviceInfo(Box::default())).await;
    until("nothing known", || laptop.lab.bodies(lab::HERE_PATH).last().unwrap()["health"].get("battery").is_none()).await;
    agent.shutdown().await;
    helper.quit();
}

// ---- each request ----

#[tokio::test]
async fn lock_and_sleep_are_the_existing_commands() {
    let laptop = Laptop::new();
    let install = Install::new();
    let agent = laptop.start(install.env("0.1.0", "0.1.0")).await;
    let mut helper = laptop.helper().await;
    laptop.lab.a_while().await;

    laptop.lab.ask("c1", "lock");
    let command = helper.command(0).await;
    assert_eq!(command["name"], "power.lock");
    laptop.lab.heard("c1", &["started"]).await;
    helper.result(&command, true, None).await;
    laptop.lab.heard("c1", &["started", "done"]).await;
    assert_eq!(laptop.lab.bodies(lab::DID_PATH)[1], json!({ "laptop": "lp_1", "id": "c1", "state": "done" }));

    laptop.lab.ask("c2", "lock");
    let command = helper.command(1).await;
    helper.result(&command, false, Some("unsupported")).await;
    laptop.lab.heard("c2", &["started", "failed/other"]).await;

    laptop.lab.ask("c3", "sleep");
    laptop.lab.heard("c3", &["started", "done"]).await;
    assert_eq!(laptop.powered(), ["/usr/bin/pmset sleepnow"]);
    assert!(install.launchctl.lock().unwrap().is_empty());
    agent.shutdown().await;
    helper.quit();
}

#[tokio::test]
async fn a_restart_is_done_when_the_agent_is_back() {
    for (name, id) in [("restart", "r1"), ("restart_agent", "a1")] {
        let laptop = Laptop::new();
        let install = Install::new();
        let agent = laptop.start(install.env("0.1.0", "0.1.0")).await;
        laptop.lab.ask(id, name);
        laptop.lab.heard(id, &["started"]).await;
        until("acted", || !laptop.powered().is_empty() || install.launchctl.lock().unwrap().len() == 2).await;
        if name == "restart" {
            assert_eq!(laptop.powered(), ["/sbin/shutdown -r now"]);
        } else {
            assert_eq!(
                *install.launchctl.lock().unwrap(),
                ["launchctl kickstart -k gui/501/com.sibhimanyu.greenroom.lab.helper", "launchctl kickstart -k system/com.sibhimanyu.greenroom.lab.agent"]
            );
            assert!(laptop.powered().is_empty());
        }
        assert!(laptop.care_file().unwrap().contains(id), "written before acting");
        // The same id again while it is under way: nothing more.
        laptop.lab.ask(id, name);
        laptop.lab.a_while().await;
        assert_eq!(laptop.lab.told(id), ["started"]);
        agent.shutdown().await;

        let agent = laptop.start(install.env("0.1.0", "0.1.0")).await;
        laptop.lab.heard(id, &["started", "done"]).await;
        laptop.lab.ask(id, name);
        laptop.lab.heard(id, &["started", "done", "done"]).await;
        assert_eq!(laptop.powered().len() + install.launchctl.lock().unwrap().len() / 2, 1, "carried out once");
        agent.shutdown().await;
    }
}

#[tokio::test]
async fn a_lock_or_reset_cut_short_by_a_restart_of_the_agent_failed() {
    for (name, id) in [("lock", "l1"), ("reset", "l2")] {
        let laptop = Laptop::new();
        let install = Install::new();
        let agent = laptop.start(install.env("0.1.0", "0.1.0")).await;
        let helper = laptop.helper().await;
        laptop.lab.a_while().await;
        laptop.lab.ask(id, name);
        helper.command(0).await;
        laptop.lab.heard(id, &["started"]).await;
        agent.shutdown().await;

        let agent = laptop.start(install.env("0.1.0", "0.1.0")).await;
        laptop.lab.heard(id, &["started", "failed/other"]).await;
        agent.shutdown().await;
        // Only now: the first agent's end of this connection closes with the helper's, not with its shutdown.
        helper.quit();
    }
}

#[tokio::test]
async fn reset_quits_apps_politely_empties_the_clipboard_and_names_five_left_open() {
    let laptop = Laptop::new();
    let install = Install::new();
    let agent = laptop.start(install.env("0.1.0", "0.1.0")).await;
    let mut helper = laptop.helper().await;
    let mut control = host(&agent).await;
    laptop.lab.a_while().await;

    laptop.lab.ask("x1", "reset");
    let command = helper.command(0).await;
    assert_eq!(command["name"], "test.prepare");
    // Nothing that touches a file, and no forced quit.
    assert_eq!(command["preset"], json!({ "quit_apps": true, "skip_unsaved": true, "clear_clipboard": true, "dnd": false, "hide_desktop_icons": false, "keep_awake": false, "empty_downloads": false }));
    assert_eq!(try_session(&mut control, "s1").await, "busy", "no session starts in the middle");
    laptop.lab.ask("x2", "lock");
    laptop.lab.heard("x2", &["busy"]).await;

    helper.progress(&command, "quit_apps", "ok", Some("Gone")).await;
    let long = "N".repeat(200);
    for app in ["Notes\u{1b}[2J", &long, "C", "D", "E", "F", "G"] {
        helper.progress(&command, "quit_apps", "skipped", Some(app)).await;
    }
    helper.progress(&command, "clear_clipboard", "ok", None).await;
    helper.result(&command, true, None).await;
    laptop.lab.heard("x1", &["started", "done"]).await;
    let done = laptop.lab.bodies(lab::DID_PATH).into_iter().find(|b| b["id"] == "x1" && b["state"] == "done").unwrap();
    assert_eq!(done, json!({ "laptop": "lp_1", "id": "x1", "state": "done", "left_open": ["Notes[2J", "N".repeat(60), "C", "D", "E"] }));
    assert!(!laptop.care_file().unwrap().contains("Notes"), "app names stay off the disk");
    assert_eq!(try_session(&mut control, "s2").await, "started", "and afterwards one does");
    // The host never saw the helper's lines about this.
    assert_eq!(helper.count(), 1);

    control.send(&Message::SessionStop { session_id: "s2".into() }).await.unwrap();
    laptop.lab.a_while().await;
    laptop.lab.ask("x3", "reset");
    helper.command(1).await;
    helper.quit();
    laptop.lab.heard("x3", &["started", "failed/no_helper"]).await;
    assert!(laptop.powered().is_empty());
    agent.shutdown().await;
}

// ---- refusals ----

#[tokio::test]
async fn nothing_is_taken_during_a_session_and_only_an_update_comes_again() {
    let laptop = Laptop::new();
    let install = Install::new();
    install.publish("0.2.0");
    let agent = laptop.start(install.env("0.1.0", "0.2.0")).await;
    let helper = laptop.helper().await;
    let mut control = host(&agent).await;
    until("helper", || laptop.lab.bodies(lab::HERE_PATH).last().is_some_and(|h| h["health"].get("permissions").is_some())).await;
    assert_eq!(try_session(&mut control, "s1").await, "started");
    for (i, name) in ["update", "restart_agent", "restart", "lock", "sleep", "reset"].iter().enumerate() {
        laptop.lab.ask(&format!("b{i}"), name);
        laptop.lab.heard(&format!("b{i}"), &["busy"]).await;
    }
    assert!(laptop.powered().is_empty() && install.launchctl.lock().unwrap().is_empty());
    assert_eq!((helper.count(), install.installed()), (0, fake_grlab("0.1.0")));

    control.send(&Message::SessionStop { session_id: "s1".into() }).await.unwrap();
    laptop.lab.a_while().await;
    // A dropped request stays dropped; an update that waited is carried out.
    laptop.lab.ask("b2", "restart");
    laptop.lab.heard("b2", &["busy", "busy"]).await;
    assert!(laptop.powered().is_empty());
    laptop.lab.ask("b0", "update");
    laptop.lab.heard("b0", &["busy", "started"]).await;
    until("installed", || install.installed() == fake_grlab("0.2.0")).await;
    assert_eq!(try_session(&mut control, "s2").await, "updating");
    agent.shutdown().await;
    helper.quit();
}

#[tokio::test]
async fn an_update_by_hand_keeps_out_a_host_session_and_a_local_recording() {
    let laptop = Laptop::new();
    let install = Install::new();
    let agent = laptop.start(install.env("0.1.0", "0.1.0")).await;
    let helper = laptop.helper().await;
    let mut control = host(&agent).await;
    std::fs::create_dir_all(&install.layout().work).unwrap();
    // What a `grlab update` run by hand leaves while it puts the previous files back.
    std::fs::write(install.layout().work.join("restoring.json"), "{}").unwrap();
    assert_eq!(try_session(&mut control, "s1").await, "updating");
    let want = json!({ "cmd": "record.start", "session": "r1", "take": 1 });
    let reply = agent::admin_ask(&StateDir::new(laptop.state.path()).admin_socket(), want).await.unwrap();
    assert!(!reply.ok && reply.error.as_deref().unwrap_or_default().contains("being updated"), "{:?}", reply.error);
    agent.shutdown().await;
    helper.quit();
}

#[tokio::test]
async fn an_update_by_hand_is_busy_too() {
    let laptop = Laptop::new();
    let install = Install::new();
    std::fs::create_dir_all(&install.layout().work).unwrap();
    std::fs::write(install.layout().marker(), r#"{"from":"0.1.0","to":"0.3.0","console_uid":501}"#).unwrap();
    let agent = laptop.start(install.env("0.1.0", "0.2.0")).await;
    laptop.lab.ask("m1", "restart");
    laptop.lab.heard("m1", &["busy"]).await;
    assert!(laptop.powered().is_empty());
    agent.shutdown().await;
}

#[tokio::test]
async fn unknown_names_and_everything_else_in_the_answer_do_nothing() {
    let laptop = Laptop::new();
    let install = Install::new();
    let agent = laptop.start(install.env("0.1.0", "0.1.0")).await;
    for (id, name) in [("u1", "shutdown"), ("u2", "power.restart"), ("u3", "run")] {
        laptop.lab.hand(json!({ "id": id, "name": name, "command": "rm -rf /" }));
        laptop.lab.heard(id, &["failed/unknown"]).await;
    }
    laptop.lab.hand(json!({ "id": "../../etc", "name": "restart" }));
    laptop.lab.hand(json!("restart"));
    laptop.lab.a_while().await;
    assert_eq!(laptop.lab.bodies(lab::DID_PATH).len(), 3);
    assert!(laptop.powered().is_empty() && install.launchctl.lock().unwrap().is_empty());
    agent.shutdown().await;
}

#[tokio::test]
async fn a_laptop_that_cannot_says_why() {
    let laptop = Laptop::new();
    // Not the installed service: no updater, no power commands, and no helper.
    let agent = agent::start(laptop.config()).await.unwrap();
    for (id, name, why) in [("n1", "update", "not_installed"), ("n2", "restart_agent", "not_installed"), ("n3", "restart", "not_installed"), ("n4", "sleep", "not_installed"), ("n5", "lock", "no_helper"), ("n6", "reset", "no_helper")] {
        laptop.lab.ask(id, name);
        laptop.lab.heard(id, &[&format!("failed/{why}")]).await;
    }
    agent.shutdown().await;
}

/// LA15: neither request stops anything, so a session does not hold them back. The wake signal goes to a stand-in.
#[cfg(target_os = "macos")]
#[tokio::test]
async fn the_screen_and_another_laptop_can_be_woken_even_in_a_session() {
    let laptop = Laptop::new();
    let sent: Arc<Mutex<Vec<Vec<u8>>>> = Default::default();
    let mut cfg = laptop.config();
    cfg.power = Some(PowerRunner::new(RecordingRunner { log: laptop.power.clone() }));
    let to = sent.clone();
    cfg.wake = Some(labagent::reach::Sender(Arc::new(move |p: &[u8]| {
        to.lock().unwrap().push(p.to_vec());
        Ok(())
    })));
    let agent = agent::start(cfg).await.unwrap();
    let helper = laptop.helper().await;
    let mut control = host(&agent).await;
    until("helper", || laptop.lab.bodies(lab::HERE_PATH).last().is_some_and(|h| h["health"].get("permissions").is_some())).await;
    assert_eq!(try_session(&mut control, "s1").await, "started");

    laptop.lab.ask("w1", "screen_on");
    laptop.lab.heard("w1", &["done"]).await;
    assert_eq!(laptop.powered(), ["/usr/bin/caffeinate -u -t 5"]);

    // Only one device's address, and only as six bytes: nothing else reaches the network.
    for (i, mac) in ["ff:ff:ff:ff:ff:ff", "192.168.1.255", ""].iter().enumerate() {
        laptop.lab.hand(json!({ "id": format!("x{i}"), "name": "wake", "mac": mac }));
        laptop.lab.heard(&format!("x{i}"), &["failed/other"]).await;
    }
    assert!(sent.lock().unwrap().is_empty());
    laptop.lab.hand(json!({ "id": "w2", "name": "wake", "mac": "aa:bb:cc:00:11:22" }));
    laptop.lab.heard("w2", &["done"]).await;
    assert_eq!(*sent.lock().unwrap(), [labagent::reach::magic([0xaa, 0xbb, 0xcc, 0, 0x11, 0x22])]);
    agent.shutdown().await;
    helper.quit();
}

#[tokio::test]
async fn only_the_installed_service_wakes_anything() {
    let laptop = Laptop::new();
    let agent = agent::start(laptop.config()).await.unwrap();
    laptop.lab.ask("y1", "screen_on");
    laptop.lab.heard("y1", &["failed/not_installed"]).await;
    laptop.lab.hand(json!({ "id": "y2", "name": "wake", "mac": "aa:bb:cc:00:11:22" }));
    laptop.lab.heard("y2", &["failed/not_installed"]).await;
    agent.shutdown().await;
}

// ---- update ----

#[tokio::test]
async fn an_unsigned_release_asked_for_by_the_lab_is_not_installed_and_says_signature() {
    let laptop = Laptop::new();
    let install = Install::new();
    install.publish("0.2.0");
    std::fs::remove_file(install.root.join("releases/lab-agent-v0.2.0/grlab-macos-0.2.0.tar.gz.sig")).unwrap();
    let agent = laptop.start(install.env("0.1.0", "0.2.0")).await;
    laptop.lab.ask("sg1", "update");
    laptop.lab.heard("sg1", &["started", "failed/signature"]).await;
    assert_eq!(install.installed(), fake_grlab("0.1.0"));
    agent.shutdown().await;
}

#[tokio::test]
async fn update_installs_the_newest_release_and_is_done_once_it_has_confirmed() {
    let laptop = Laptop::new();
    let install = Install::new();
    install.publish("0.2.0");
    let agent = laptop.start(install.env("0.1.0", "0.2.0")).await;
    laptop.lab.hand(json!({ "id": "up1", "name": "update", "version": "9.9.9", "url": "https://evil.example/x.tar.gz", "sha256": "0" }));
    laptop.lab.heard("up1", &["started"]).await;
    until("installed", || install.installed() == fake_grlab("0.2.0")).await;
    until("restarted", || install.launchctl.lock().unwrap().iter().any(|c| c.ends_with("lab.agent"))).await;
    agent.shutdown().await;
    assert!(install.layout().marker().exists());

    let agent = laptop.start(install.env("0.2.0", "0.2.0")).await;
    laptop.lab.heard("up1", &["started", "done"]).await;
    assert!(!install.layout().marker().exists(), "only once confirmed");
    assert_eq!(laptop.lab.bodies(lab::HERE_PATH).last().unwrap()["version"], "0.2.0");
    agent.shutdown().await;
}

#[tokio::test]
async fn an_update_that_was_rolled_back_failed_to_start() {
    let laptop = Laptop::new();
    let install = Install::new();
    install.publish("0.2.0");
    let agent = laptop.start(install.env("0.1.0", "0.2.0")).await;
    laptop.lab.ask("up1", "update");
    laptop.lab.heard("up1", &["started"]).await;
    until("installed", || install.installed() == fake_grlab("0.2.0")).await;
    agent.shutdown().await;
    // The new one never confirms: the watchdog puts the old one back.
    assert!(install.env("0.1.0", "0.2.0").watch());
    assert_eq!(install.installed(), fake_grlab("0.1.0"));

    let agent = laptop.start(install.env("0.1.0", "0.2.0")).await;
    laptop.lab.heard("up1", &["started", "failed/start"]).await;
    until("health", || laptop.lab.bodies(lab::HERE_PATH).last().unwrap()["health"]["update_failed"] == "start").await;
    agent.shutdown().await;
}

#[tokio::test]
async fn update_failures_have_their_reasons() {
    let laptop = Laptop::new();
    let install = Install::new();
    // Nothing newer.
    let agent = laptop.start(install.env("0.2.0", "0.2.0")).await;
    install.publish("0.2.0");
    laptop.lab.ask("f1", "update");
    laptop.lab.heard("f1", &["started", "failed/newest"]).await;
    agent.shutdown().await;

    // No checksum to read; then a package that is not there.
    let agent = laptop.start(install.env("0.1.0", "0.3.0")).await;
    laptop.lab.ask("f2", "update");
    laptop.lab.heard("f2", &["started", "failed/download"]).await;
    install.publish("0.3.0");
    let package = install.root.join("releases/lab-agent-v0.3.0/grlab-macos-0.3.0.tar.gz");
    std::fs::write(&package, "not that").unwrap();
    laptop.lab.ask("f3", "update");
    laptop.lab.heard("f3", &["started", "failed/checksum"]).await;
    until("health", || laptop.lab.bodies(lab::HERE_PATH).last().unwrap()["health"]["update_failed"] == "checksum").await;
    std::fs::remove_file(&package).unwrap();
    laptop.lab.ask("f4", "update");
    laptop.lab.heard("f4", &["started", "failed/download"]).await;
    assert_eq!(install.installed(), fake_grlab("0.1.0"));
    assert!(install.launchctl.lock().unwrap().is_empty());
    agent.shutdown().await;
}

// ---- telling the server, and leaving ----

#[tokio::test]
async fn a_did_that_cannot_be_sent_is_sent_with_a_later_here() {
    let laptop = Laptop::new();
    let install = Install::new();
    let agent = laptop.start(install.env("0.1.0", "0.1.0")).await;
    for status in [None, Some(500), Some(401), Some(429)] {
        laptop.lab.did_answers(status);
        laptop.lab.0.lock().unwrap().seen.clear();
        let id = format!("d{}", status.unwrap_or(0));
        laptop.lab.ask(&id, "sleep");
        until("tried again and again", || laptop.lab.told(&id).len() >= 3).await;
        assert!(laptop.lab.told(&id).iter().all(|s| s == "started"), "in order: {:?}", laptop.lab.told(&id));
        laptop.lab.did_answers(Some(200));
        until("sent", || laptop.lab.told(&id).last().is_some_and(|s| s == "done")).await;
    }
    assert_eq!(laptop.powered().len(), 4, "each carried out once");

    // One the server will not take is not sent again.
    laptop.lab.did_answers(Some(404));
    laptop.lab.ask("gone", "sleep");
    laptop.lab.heard("gone", &["started", "done"]).await;
    laptop.lab.a_while().await;
    assert_eq!(laptop.lab.told("gone"), ["started", "done"]);
    agent.shutdown().await;
}

#[tokio::test]
async fn a_removed_or_departed_laptop_takes_nothing_and_forgets() {
    let laptop = Laptop::new();
    let install = Install::new();
    let agent = laptop.start(install.env("0.1.0", "0.1.0")).await;
    laptop.lab.ask("k1", "sleep");
    laptop.lab.heard("k1", &["started", "done"]).await;
    assert!(laptop.care_file().is_some());
    laptop.lab.0.lock().unwrap().removed = true;
    until("forgotten", || laptop.care_file().is_none() && !laptop.state.path().join("lab.json").exists()).await;
    tokio::time::sleep(Duration::from_millis(150)).await;
    assert_eq!(laptop.powered().len(), 1, "the request in the `removed` answer is ignored");
    assert!(laptop.lab.told("late").is_empty());
    agent.shutdown().await;

    let laptop = Laptop::new();
    let agent = laptop.start(install.env("0.1.0", "0.1.0")).await;
    laptop.lab.ask("k2", "restart");
    laptop.lab.heard("k2", &["started"]).await;
    let socket = StateDir::new(laptop.state.path()).admin_socket();
    assert!(agent::admin_request(&socket, "lab.leave", None).await.unwrap().ok);
    assert!(laptop.care_file().is_none());
    agent.shutdown().await;
}

// ---- the real Swift helper ----

/// The built helper in `--selftest` mode, whose machine exists only in memory. Skipped unless LABHELPER_BIN is set.
#[tokio::test]
async fn swift_helper_carries_out_lock_and_reset() {
    let Some(bin) = std::env::var_os("LABHELPER_BIN") else {
        eprintln!("skipped: LABHELPER_BIN is not set (helper/build.sh sets it)");
        return;
    };
    use std::io::{BufRead, BufReader};
    let laptop = Laptop::new();
    let install = Install::new();
    let agent = laptop.start(install.env("0.1.0", "0.1.0")).await;
    let mut child = std::process::Command::new(bin)
        .arg("--selftest")
        .arg("--socket")
        .arg(StateDir::new(laptop.state.path()).helper_socket())
        .stdout(std::process::Stdio::piped())
        .spawn()
        .unwrap();
    let out = child.stdout.take().unwrap();
    let lines = std::thread::spawn(move || {
        BufReader::new(out).lines().map_while(Result::ok).filter_map(|l| serde_json::from_str::<Value>(l.strip_prefix("SELFTEST ")?).ok()).filter(|v| v["event"] == "machine").map(|v| v["action"].as_str().unwrap().to_string()).collect::<Vec<_>>()
    });
    // It has said what it can do once it has said its permissions, a moment before.
    until("the helper", || laptop.lab.bodies(lab::HERE_PATH).last().is_some_and(|h| h["health"].get("battery").is_some())).await;
    laptop.lab.a_while().await;

    laptop.lab.ask("s1", "reset");
    laptop.lab.heard("s1", &["started", "done"]).await;
    let done = laptop.lab.bodies(lab::DID_PATH).into_iter().find(|b| b["state"] == "done").unwrap();
    assert_eq!(done["left_open"], json!(["Notes"]), "unsaved work is left open");
    // Stopping the agent leaves the helper's connection open here (the test is still running), so it is ended.
    child.kill().unwrap();
    child.wait().unwrap();
    agent.shutdown().await;
    let actions = tokio::task::spawn_blocking(move || lines.join().unwrap()).await.unwrap();
    assert_eq!(actions, ["terminate 101", "clipboard_set"], "one polite quit and the clipboard: no force, no files");
}

// ---- the real lab server ----

/// `server/lab` itself on 127.0.0.1 (tests/server/lab_server.js). Stopped when dropped.
struct LabServer {
    node: std::process::Child,
    base: String,
}

impl Drop for LabServer {
    fn drop(&mut self) {
        let _ = self.node.kill();
        let _ = self.node.wait();
    }
}

impl LabServer {
    fn start(newest: &str) -> LabServer {
        use std::io::BufRead;
        use std::process::{Command, Stdio};
        let here = Path::new(env!("CARGO_MANIFEST_DIR"));
        // Lab's server runs some of Greenroom's modules, copied in by its build (not in git).
        assert!(Command::new("bash").arg(here.join("../../server/lab/build.sh")).stdout(Stdio::null()).status().unwrap().success(), "server/lab/build.sh");
        let mut node = Command::new("node").arg(here.join("tests/server/lab_server.js")).env("LAB_NEWEST", newest).stdin(Stdio::piped()).stdout(Stdio::piped()).spawn().expect("node");
        let mut lines = std::io::BufReader::new(node.stdout.take().unwrap()).lines();
        let port = lines.find_map(|l| l.unwrap().strip_prefix("PORT ").map(str::to_string)).expect("the lab server did not start");
        std::thread::spawn(move || lines.for_each(drop));
        LabServer { node, base: format!("http://127.0.0.1:{port}") }
    }

    /// A page's call, signed in as the made-up owner: (status, body).
    async fn admin(&self, method: &str, path: &str, body: Option<Value>) -> (u16, Value) {
        let mut curl = std::process::Command::new("/usr/bin/curl");
        curl.args(["-q", "-s", "--noproxy", "*", "--max-time", "10", "-X", method, "-H", "x-test-user: ada", "-H", "x-greenroom: 1", "-H", "content-type: application/json", "--write-out", r"\n%{http_code}"]);
        if let Some(body) = body {
            curl.args(["--data-binary", &body.to_string()]);
        }
        curl.arg(format!("{}{path}", self.base));
        let out = tokio::task::spawn_blocking(move || curl.output().unwrap()).await.unwrap();
        let text = String::from_utf8(out.stdout).unwrap();
        let (body, status) = text.rsplit_once('\n').unwrap();
        (status.parse().unwrap(), serde_json::from_str(body).unwrap_or(Value::Null))
    }

    async fn page(&self, path: &str) -> Value {
        let (status, body) = self.admin("GET", path, None).await;
        assert_eq!(status, 200, "{path}: {body}");
        body
    }

    /// Reads `path` until `want` says so.
    async fn until(&self, path: &str, what: &str, want: impl Fn(&Value) -> bool) -> Value {
        let mut last = Value::Null;
        for _ in 0..600 {
            last = self.page(path).await;
            if want(&last) {
                return last;
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        panic!("never: {what}: {last}");
    }

    async fn ask(&self, laptop: &str, verb: &str) -> String {
        let (status, body) = self.admin("POST", &format!("{laptop}/care"), Some(json!({ "verb": verb }))).await;
        assert_eq!(status, 200, "{verb}: {body}");
        body["id"].as_str().unwrap().into()
    }

    /// Waits for a request to be in `state` on the laptop's page, and returns it.
    async fn request(&self, laptop: &str, id: &str, state: &str) -> Value {
        let found = |page: &Value| page["requests"].as_array().unwrap().iter().find(|r| r["id"] == id).cloned();
        let page = self.until(laptop, &format!("{id} {state}"), |p| found(p).is_some_and(|r| r["state"] == state)).await;
        found(&page).unwrap()
    }
}

/// The agent's real curl, to 127.0.0.1 only. While `hold`, an answer that carries a request waits before the agent
/// sees it, so that a session can begin in between.
#[derive(Clone, Default)]
struct Wire {
    hold: Arc<AtomicBool>,
    held: Arc<AtomicBool>,
}

impl CommandRunner for Wire {
    fn run(&mut self, cmd: &Command) -> anyhow::Result<CommandOutput> {
        // What the computer is (`join`) is left unanswered.
        anyhow::ensure!(cmd.program.ends_with("curl"), "not here");
        assert!(cmd.input.as_deref().unwrap().contains("url = \"http://127.0.0.1:"), "a test tried to leave this computer");
        let out = SystemRunner.run(cmd)?;
        if self.hold.load(Ordering::SeqCst) && out.output.contains("\"do\":") {
            self.held.store(true, Ordering::SeqCst);
            for _ in 0..1000 {
                if !self.hold.load(Ordering::SeqCst) {
                    break;
                }
                std::thread::sleep(Duration::from_millis(10));
            }
        }
        Ok(out)
    }
}

/// The real Swift helper with its pretend machine. Ended when dropped.
struct SwiftHelper(std::process::Child);

impl SwiftHelper {
    fn start(state: &Path) -> SwiftHelper {
        let bin = std::env::var_os("LABHELPER_BIN").expect("set LABHELPER_BIN to the built helper (README.md)");
        let child = std::process::Command::new(bin).arg("--selftest").arg("--socket").arg(StateDir::new(state).helper_socket()).stdout(std::process::Stdio::null()).spawn().unwrap();
        SwiftHelper(child)
    }
}

impl Drop for SwiftHelper {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

/// Both real halves of looking after a laptop: run with `-- --ignored` (needs node and LABHELPER_BIN).
#[tokio::test(flavor = "multi_thread")]
#[ignore = "needs node, server/lab and LABHELPER_BIN"]
async fn the_real_server_and_the_real_agent() {
    let server = LabServer::start("0.2.0");
    let wire = Wire::default();
    let laptop = Laptop::new();
    std::fs::remove_file(laptop.state.path().join("lab.json")).unwrap();
    let install = Install::new();
    install.publish("0.2.0");
    let socket = StateDir::new(laptop.state.path()).admin_socket();
    let start = |current: &'static str| {
        let mut cfg = laptop.config();
        cfg.lab = Some(Arc::new(LabClient::for_tests(&server.base, Box::new(wire.clone()), Duration::from_millis(200))));
        cfg.updater = Some(Arc::new(install.env(current, "0.2.0")));
        cfg.power = Some(PowerRunner::new(RecordingRunner { log: laptop.power.clone() }));
        async move { agent::start(cfg).await.unwrap() }
    };
    let kickstarts = || install.launchctl.lock().unwrap().iter().filter(|c| c.contains(" kickstart ")).count();

    // ---- joining: a code, typed by an admin, and a yes on the laptop ----
    let mut agent = start("0.1.0").await;
    let link = server.page("/test/link").await["link"].clone();
    let (status, made) = server.admin("POST", "/api/labs", Some(json!({ "name": "Design lab", "link": link }))).await;
    assert_eq!(status, 200, "{made}");
    let lab_at = format!("/api/labs/{}", made["place"].as_str().unwrap());
    let laptops = format!("{lab_at}/laptops");
    let admin = |cmd: Value| {
        let socket = socket.clone();
        async move {
            let r = agent::admin_ask(&socket, cmd).await.unwrap();
            assert!(r.ok, "{:?}", r.error);
            r.data.unwrap()
        }
    };
    let join = async || {
        let code = admin(json!({ "cmd": "lab.join" })).await["code"].as_str().unwrap().to_string();
        assert_eq!(admin(json!({ "cmd": "lab.joined" })).await["state"], "waiting");
        let (status, claimed) = server.admin("POST", &format!("{laptops}/claim"), Some(json!({ "code": code }))).await;
        assert_eq!(status, 200, "{claimed}");
        assert_eq!(admin(json!({ "cmd": "lab.joined" })).await, json!({ "state": "claimed", "lab": "Design lab" }));
        assert_eq!(admin(json!({ "cmd": "lab.confirm", "yes": true })).await["lab"], "Design lab");
        let list = server.until(&laptops, "the laptop", |l| l["laptops"].as_array().unwrap().len() == 1).await;
        format!("{laptops}/{}", list["laptops"][0]["laptop"].as_str().unwrap())
    };
    let at = join().await;

    // ---- health ----
    let mut helper = SwiftHelper::start(laptop.state.path());
    let page = server.until(&at, "health", |p| p["health"]["battery"].is_number() && p["health"]["permissions"].is_object()).await;
    assert_eq!(page["health"]["session"], false, "{page}");
    assert!(page["health"]["disk_free"].is_number() && page["health"]["charging"].is_boolean(), "{page}");
    assert_eq!((&page["laptop"]["care"], &page["laptop"]["behind"], &page["laptop"]["version"]), (&json!(true), &json!(true), &json!("0.1.0")), "{page}");

    // ---- lock, sleep, reset ----
    let id = server.ask(&at, "lock").await;
    server.request(&at, &id, "done").await;
    let id = server.ask(&at, "sleep").await;
    server.request(&at, &id, "done").await;
    assert_eq!(laptop.powered(), ["/usr/bin/pmset sleepnow"]);
    let id = server.ask(&at, "reset").await;
    assert_eq!(server.request(&at, &id, "done").await["leftOpen"], json!(["Notes"]));

    // ---- restart, restart_agent: done once the agent is back ----
    let id = server.ask(&at, "restart").await;
    server.request(&at, &id, "started").await;
    until("restart", || laptop.powered().len() == 2).await;
    assert_eq!(laptop.powered()[1], "/sbin/shutdown -r now");
    drop(helper);
    agent.shutdown().await;
    agent = start("0.1.0").await;
    helper = SwiftHelper::start(laptop.state.path());
    server.request(&at, &id, "done").await;

    let id = server.ask(&at, "restart_agent").await;
    server.request(&at, &id, "started").await;
    until("kickstart", || kickstarts() == 2).await;
    drop(helper);
    agent.shutdown().await;
    agent = start("0.1.0").await;
    helper = SwiftHelper::start(laptop.state.path());
    server.request(&at, &id, "done").await;
    server.until(&at, "the helper again", |p| p["health"]["permissions"].is_object()).await;

    // ---- busy during a session: the request was handed out just before the session began ----
    let mut control = host(&agent).await;
    let handed_then_session = async |verb: &str, control: &mut Connection, session: &str| {
        wire.held.store(false, Ordering::SeqCst);
        wire.hold.store(true, Ordering::SeqCst);
        let id = server.ask(&at, verb).await;
        until("handed out", || wire.held.load(Ordering::SeqCst)).await;
        assert_eq!(try_session(control, session).await, "started");
        wire.hold.store(false, Ordering::SeqCst);
        id
    };
    let id = handed_then_session("lock", &mut control, "s1").await;
    assert_eq!(server.request(&at, &id, "dropped").await["reason"], "busy");
    server.until(&at, "in a session", |p| p["health"]["session"] == true).await;
    let (status, refused) = server.admin("POST", &format!("{at}/care"), Some(json!({ "verb": "restart" }))).await;
    assert_eq!((status, &refused["code"]), (409, &json!("session")), "{refused}");
    control.send(&Message::SessionStop { session_id: "s1".into() }).await.unwrap();
    server.until(&at, "out of the session", |p| p["health"]["session"] == false).await;

    // ---- an update: busy, waiting through the session, then carried out ----
    let update = handed_then_session("update", &mut control, "s2").await;
    server.request(&at, &update, "waiting").await;
    server.until(&at, "in a session", |p| p["health"]["session"] == true).await;
    tokio::time::sleep(Duration::from_millis(600)).await;
    server.request(&at, &update, "waiting").await;
    assert_eq!(install.installed(), fake_grlab("0.1.0"));
    control.send(&Message::SessionStop { session_id: "s2".into() }).await.unwrap();
    server.request(&at, &update, "started").await;
    until("installed", || install.installed() == fake_grlab("0.2.0") && kickstarts() == 4).await;
    drop(helper);
    agent.shutdown().await;
    agent = start("0.2.0").await;
    helper = SwiftHelper::start(laptop.state.path());
    server.request(&at, &update, "done").await;
    let page = server.until(&at, "the new version", |p| p["laptop"]["version"] == "0.2.0").await;
    assert_eq!((&page["laptop"]["behind"], &page["health"]["update_failed"]), (&json!(false), &Value::Null), "{page}");

    // ---- History ----
    let history = server.page(&format!("{lab_at}/history")).await;
    let care: Vec<String> = history["items"].as_array().unwrap().iter().filter(|i| i["what"] == "care").map(|i| format!("{} {} {}", i["about"]["verb"].as_str().unwrap(), i["about"]["result"].as_str().unwrap(), i["about"]["reason"].as_str().unwrap_or("")).trim_end().to_string()).collect();
    let count = |line: &str| care.iter().filter(|l| *l == line).count();
    for (line, times) in [("lock asked", 2), ("lock done", 1), ("lock dropped busy", 1), ("sleep done", 1), ("reset done", 1), ("restart done", 1), ("restart_agent done", 1), ("update asked", 1), ("update done", 1)] {
        assert_eq!(count(line), times, "{line}: {care:?}");
    }
    assert!(!history.to_string().contains("Notes"), "app names are never kept");

    // ---- a request for a laptop that is then removed ----
    drop(helper);
    agent.shutdown().await;
    let id = server.ask(&at, "restart").await;
    assert!(!id.is_empty());
    assert_eq!(server.admin("DELETE", &at, None).await.0, 200);
    let (status, gone) = server.admin("POST", &format!("{at}/care"), Some(json!({ "verb": "lock" }))).await;
    assert_eq!((status, &gone["code"]), (404, &json!("not_found")), "{gone}");
    agent = start("0.2.0").await;
    until("forgotten", || !laptop.state.path().join("lab.json").exists() && laptop.care_file().is_none()).await;
    assert_eq!(laptop.powered().len(), 2, "nothing was carried out");

    // ---- joining again, and leaving ----
    let at = join().await;
    server.until(&at, "health", |p| p["health"].is_object()).await;
    let id = server.ask(&at, "sleep").await;
    server.request(&at, &id, "done").await;
    assert_eq!(admin(json!({ "cmd": "lab.leave" })).await["told"], true);
    assert!(laptop.care_file().is_none());
    assert_eq!(server.page(&laptops).await["laptops"], json!([]));
    assert_eq!(server.admin("POST", &format!("{at}/care"), Some(json!({ "verb": "lock" }))).await.0, 404);
    let history = server.page(&format!("{lab_at}/history")).await;
    assert!(history["items"].as_array().unwrap().iter().any(|i| i["what"] == "laptop_left"), "{history}");
    agent.shutdown().await;
}
