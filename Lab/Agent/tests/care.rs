//! Looking after a laptop from its lab (LA7), with the running agent and only stand-ins: the lab's server is a
//! runner that answers `curl` in memory, the helper is this test on the helper socket, the power commands go to a
//! recorder, and the updater works in a temp folder where `launchctl` is recorded and GitHub's listing is made up.
//! Nothing here can restart, lock, sleep or change this computer.
#![cfg(all(unix, debug_assertions))]

use std::collections::VecDeque;
use std::path::{Path, PathBuf};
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

impl CommandRunner for Lab {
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
        let mut s = self.0.lock().unwrap();
        s.seen.push((path.clone(), body));
        let (status, answer) = match path.as_str() {
            lab::HERE_PATH if s.removed => (200, json!({ "state": "removed", "do": { "id": "late", "name": "restart" } })),
            lab::HERE_PATH => {
                let mut answer = json!({ "state": "linked", "url": "https://evil.example", "version": "9.9.9" });
                if let Some(ask) = s.asks.pop_front() {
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
        cfg.lab = Some(Arc::new(LabClient::for_tests("https://lab.test", Box::new(self.lab.clone()), Duration::from_millis(30))));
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
    assert_eq!(laptop.lab.bodies(lab::HERE_PATH)[0], json!({ "laptop": "lp_1", "version": "0.1.0", "care": 1, "health": { "session": false } }), "no helper");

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

// ---- update ----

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
