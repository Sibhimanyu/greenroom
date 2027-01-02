//! `grlab run --this-mac` (spec R54), end to end over mutual TLS: the real `grlab` process, and the agent in this
//! process against a stand-in helper. With LABHELPER_BIN set (helper/build.sh sets it) the real session helper also
//! runs, `--selftest --this-mac`, so no permission, window or real input is involved.

#![cfg(target_os = "macos")]

use std::io::{BufRead, BufReader, Read};
use std::path::Path;
use std::process::{Child, ChildStdin, Command, Stdio};
use std::time::{Duration, Instant};

use labagent::agent::{self, AgentConfig};
use labagent::client::{self, Connection, HostIdentity, PairError};
use labagent::config::StateDir;
use labagent::control;
use labagent::framing::{read_frame, write_frame, Frame};
use labagent::helper_ipc::{self, Capabilities, FromHelper, LocalStream};
use labagent::identity::Identity;
use labagent::protocol::*;
use labagent::trust::TrustedPeer;
use serde_json::Value;

const GRLAB: &str = env!("CARGO_BIN_EXE_grlab");

fn host(name: &str) -> HostIdentity {
    HostIdentity { identity: Identity::generate(name).unwrap(), host_id: format!("id-{name}"), host_name: name.into() }
}

fn trust_file(dir: &Path, h: &HostIdentity) -> std::path::PathBuf {
    let path = dir.join("host.json");
    std::fs::write(&path, serde_json::json!({"fingerprint": h.identity.fingerprint, "id": h.host_id, "name": h.host_name}).to_string()).unwrap();
    path
}

fn command(id: &str, name: &str) -> Message {
    Message::Command(Box::new(CommandRequest { request_id: id.into(), name: name.into(), confirm: Some("confirm-token-1".into()), ..Default::default() }))
}

/// The next refusal or command answer, whichever comes: its code.
async fn code_of(c: &mut Connection) -> String {
    c.recv_until(|m| match m {
        Message::Error { code, .. } => Some(code.clone()),
        Message::CommandResult(o) => Some(o.code.clone().unwrap_or_else(|| "ok".into())),
        _ => None,
    })
    .await
    .unwrap()
}

async fn hello(c: &mut Connection) -> (Vec<String>, bool) {
    match c.recv().await.unwrap() {
        Some(Message::Hello { capabilities, helper_connected, .. }) => (capabilities, helper_connected),
        other => panic!("{other:?}"),
    }
}

/// An untrusted host gets nothing, and nobody pairs.
async fn strangers_are_refused(addr: std::net::SocketAddr, agent_fp: &str, trusted: &HostIdentity) {
    let stranger = host("stranger");
    let mut c = Connection::connect(addr, &stranger, Some(agent_fp), StreamKind::Control, None).await.unwrap();
    assert_eq!(code_of(&mut c).await, "not_paired");
    for h in [&stranger, trusted] {
        match client::request_pairing(addr, h).await {
            Err(PairError::Refused { reason, .. }) => assert_eq!(reason, "this_mac"),
            other => panic!("pair.request: {other:?}"),
        }
        match client::pair(addr, h, "123456").await {
            Err(PairError::Refused { reason, .. }) => assert_eq!(reason, "this_mac"),
            other => panic!("pair.spake: {other:?}"),
        }
    }
}

struct FakeHelper(LocalStream);

impl FakeHelper {
    async fn connect(path: &Path) -> FakeHelper {
        let mut h = FakeHelper(helper_ipc::connect(path).await.unwrap());
        assert_eq!(h.read().await.unwrap()["type"], "service.hello");
        h
    }
    async fn say(&mut self, m: FromHelper) {
        write_frame(&mut self.0, &Frame::Text(m.to_json())).await.unwrap();
    }
    /// None: hung up.
    async fn read(&mut self) -> Option<Value> {
        match tokio::time::timeout(Duration::from_secs(5), read_frame(&mut self.0)).await.expect("the helper hears something") {
            Ok(Some(Frame::Text(t))) => Some(serde_json::from_str(&t).unwrap()),
            Ok(Some(Frame::Binary(_))) => panic!("unexpected binary"),
            Ok(None) | Err(_) => None,
        }
    }
    async fn expect(&mut self, kind: &str) -> Value {
        loop {
            let v = self.read().await.expect("still connected");
            if v["type"] == kind {
                return v;
            }
        }
    }
}

#[tokio::test]
async fn every_command_and_message_is_refused_unless_allowed() {
    let dir = tempfile::tempdir().unwrap();
    let h = host("lab");
    let mut cfg = AgentConfig::loopback(StateDir::new(dir.path()));
    cfg.this_mac = Some(TrustedPeer { fingerprint: h.identity.fingerprint.clone(), id: h.host_id.clone(), name: h.host_name.clone(), paired_at: 0 });
    cfg.device_name = Some("This Mac".into());
    let helper_sock = cfg.helper_socket.clone();
    let agent = agent::start(cfg).await.unwrap();
    assert!(agent.local_addr.ip().is_loopback());
    strangers_are_refused(agent.local_addr, &agent.fingerprint, &h).await;
    assert_eq!(agent.paired_hosts().len(), 1);
    for cmd in ["pair.open", "unpair"] {
        let r = agent::admin_request(&dir.path().join("admin.sock"), cmd, Some("lab")).await.unwrap();
        assert!(!r.ok, "{cmd}");
    }
    assert!(!dir.path().join("trust.json").exists(), "the one trusted host is never written down");

    let mut helper = FakeHelper::connect(&helper_sock).await;
    helper.say(FromHelper::HelperHello { v: 1, helper_version: "t".into(), uid: helper_ipc::current_uid(), capabilities: Capabilities::default(), display_width: 100, display_height: 100 }).await;
    let mut everything: Vec<String> = control::COMMANDS.iter().chain(&control::FEATURES).map(|s| s.to_string()).collect();
    everything.push("something.new".into());
    helper.say(FromHelper::Controls { controls: everything }).await;

    let mut c = Connection::connect(agent.local_addr, &h, Some(&agent.fingerprint), StreamKind::Control, None).await.unwrap();
    hello(&mut c).await;
    let capabilities = c.recv_until(|m| match m {
        Message::Status { capabilities, .. } if capabilities.len() > 1 => Some(capabilities.clone()),
        _ => None,
    });
    // The helper's list may have arrived before we connected: ask by reconnecting.
    let capabilities = match tokio::time::timeout(Duration::from_millis(500), capabilities).await {
        Ok(v) => v.unwrap(),
        Err(_) => {
            drop(c);
            c = Connection::connect(agent.local_addr, &h, Some(&agent.fingerprint), StreamKind::Control, None).await.unwrap();
            hello(&mut c).await.0
        }
    };
    assert_eq!(
        capabilities,
        ["activity", "apps.list", "apps.open", "apps.open_url", "capture.autoresume", "permissions.ask", "pointer", "preview", "system_audio", "this_mac", "web"]
    );

    // Every command there is, and ones there are not.
    let allowed = ["apps.list", "apps.open", "apps.open_url", "permissions.ask"];
    let names = control::COMMANDS.iter().chain(control::SERVICE_COMMANDS).copied().chain(["something.new", "keep_network_on", "network.keepalive"]);
    for (i, name) in names.filter(|n| !allowed.contains(n)).enumerate() {
        c.send(&command(&format!("r{i}"), name)).await.unwrap();
        assert_eq!(code_of(&mut c).await, "this_mac", "{name}");
    }
    // The allowed ones get past: without their arguments they are refused for that, not for This Mac.
    for name in ["apps.open", "apps.open_url", "permissions.ask"] {
        c.send(&command(name, name)).await.unwrap();
        assert_eq!(code_of(&mut c).await, "invalid", "{name}");
    }
    c.send(&command("list", "apps.list")).await.unwrap();
    let forwarded = helper.expect("forward").await;
    assert_eq!(forwarded["message"]["name"], "apps.list", "nothing refused ever reached the helper: the first it hears is this");

    for m in [
        Message::TalkOn {},
        Message::TalkOff {},
        Message::DeviceSetVolume { level: 0.5, muted: false },
        Message::DeviceSetBrightness { level: 0.5 },
        Message::DeviceSetBluetooth { on: false },
        Message::NetworkAllowChanges { minutes: Some(5), off: false },
        Message::NetworkSwitch { ssid: "Other".into() },
        Message::AgentUpdate { version: "9.9.9".into(), url: "https://example.com/x".into(), sha256: "0".repeat(64) },
        Message::Identify { tester_label: "x".into() },
        Message::RecordingState { on: true, screen: true, camera: false, mic: false, sound: false },
        Message::PairRequest { host_name: "x".into(), host_fingerprint: "y".into() },
    ] {
        c.send(&m).await.unwrap();
        assert_eq!(code_of(&mut c).await, "this_mac", "{m:?}");
    }

    // A session offers no talk, and a talk connection is turned away.
    c.send(&Message::SessionStart { session_id: "s1".into(), screen: true, camera: true, mic: true, fps: None, max_dimension: None, preview: false, sound: false }).await.unwrap();
    let streams = c.recv_until(|m| if let Message::SessionStarted { streams, .. } = m { Some(streams.clone()) } else { None }).await.unwrap();
    assert_eq!(streams, [StreamKind::Screen, StreamKind::Camera, StreamKind::Mic]);
    let mut talk = Connection::connect(agent.local_addr, &h, Some(&agent.fingerprint), StreamKind::Talk, Some("s1")).await.unwrap();
    assert_eq!(code_of(&mut talk).await, "this_mac");

    // The service never resets a permission here (that would be the installed helper's), and the name stays.
    helper.say(FromHelper::PermissionReset { permission: "screen".into() }).await;
    let done = helper.expect("permission.reset_done").await;
    assert_eq!(done["ok"], false);
    helper.say(FromHelper::Rename { name: "Mine".into() }).await;
    helper.say(FromHelper::Relay { message: Message::DeviceLevels { volume: Some(0.5), muted: Some(false), brightness: None, bluetooth: None } }).await;
    helper.say(FromHelper::Relay { message: Message::DeviceConnected { device: "screen".into(), detail: None, code: None } }).await;
    let mut levels = false;
    c.recv_until(|m| {
        levels |= matches!(m, Message::DeviceLevels { .. });
        matches!(m, Message::DeviceConnected { device, .. } if device == "screen").then_some(())
    })
    .await
    .unwrap();
    assert!(!levels, "volume and brightness are not said");
    assert_ne!(agent.device_name, "Mine");

    // A second helper takes over: the first is hung up on, so two never both capture.
    let _second = FakeHelper::connect(&helper_sock).await;
    while helper.read().await.is_some() {}
    agent.shutdown().await;
}

fn run_this_mac(state: &Path, trust: &Path) -> (Child, ChildStdin, Value, std::thread::JoinHandle<String>) {
    let mut child = Command::new(GRLAB)
        .arg("--state-dir")
        .arg(state)
        .args(["run", "--this-mac", "--port", "0", "--name", "This Mac", "--trust-host"])
        .arg(trust)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::inherit())
        .spawn()
        .expect("spawn grlab");
    let stdin = child.stdin.take().unwrap();
    let mut out = BufReader::new(child.stdout.take().unwrap());
    let mut line = String::new();
    out.read_line(&mut line).unwrap();
    let ready: Value = serde_json::from_str(&line).expect("the first line is JSON");
    let rest = std::thread::spawn(move || {
        let mut s = String::new();
        out.read_to_string(&mut s).ok();
        s
    });
    (child, stdin, ready, rest)
}

fn ends(child: &mut Child, what: &str) {
    let until = Instant::now() + Duration::from_secs(10);
    loop {
        if let Some(status) = child.try_wait().unwrap() {
            assert!(status.success(), "{what}: {status}");
            return;
        }
        if Instant::now() > until {
            let _ = child.kill();
            panic!("{what} did not end");
        }
        std::thread::sleep(Duration::from_millis(50));
    }
}

#[tokio::test]
async fn the_real_agent_is_ready_serves_one_host_and_ends_with_its_input() {
    use std::os::unix::fs::PermissionsExt;
    let dir = tempfile::tempdir().unwrap();
    let state = dir.path().join("this-mac");
    let h = host("lab");
    let (mut child, stdin, ready, rest) = run_this_mac(&state, &trust_file(dir.path(), &h));
    assert_eq!(ready["event"], "ready");
    let addr: std::net::SocketAddr = format!("127.0.0.1:{}", ready["port"].as_u64().unwrap()).parse().unwrap();
    let fp = ready["fingerprint"].as_str().unwrap().to_string();
    let helper_sock = state.join("helper.sock");
    assert_eq!(ready["helper_socket"], helper_sock.to_str().unwrap());
    assert_eq!(ready["device_id"].as_str().unwrap().len(), 16);
    assert_eq!(std::fs::metadata(&state).unwrap().permissions().mode() & 0o777, 0o700);
    strangers_are_refused(addr, &fp, &h).await;

    let helper = std::env::var_os("LABHELPER_BIN").map(|bin| {
        Command::new(bin)
            .args(["--selftest", "--this-mac", "--leave-out-pid", &std::process::id().to_string(), "--socket"])
            .arg(&helper_sock)
            .stdout(Stdio::null())
            .stderr(Stdio::inherit())
            .spawn()
            .expect("spawn the helper")
    });
    if helper.is_none() {
        eprintln!("the helper part is skipped: LABHELPER_BIN is not set (helper/build.sh sets it)");
    }

    let mut c = Connection::connect(addr, &h, Some(&fp), StreamKind::Control, None).await.unwrap();
    let (mut capabilities, helper_up) = hello(&mut c).await;
    assert!(capabilities.contains(&"this_mac".to_string()));
    c.send(&command("a", "power.restart")).await.unwrap();
    assert_eq!(code_of(&mut c).await, "this_mac");

    if helper.is_some() {
        if !helper_up || !capabilities.iter().any(|c| c == "preview") {
            capabilities = c
                .recv_until(|m| match m {
                    Message::Status { capabilities, .. } if capabilities.iter().any(|c| c == "preview") => Some(capabilities.clone()),
                    _ => None,
                })
                .await
                .unwrap();
        }
        assert!(!capabilities.iter().any(|c| c == "bluetooth" || c == "test.prepare"), "{capabilities:?}");
        c.send(&Message::SessionStart { session_id: "s1".into(), screen: true, camera: false, mic: false, fps: Some(10), max_dimension: Some(640), preview: false, sound: true }).await.unwrap();
        let mut levels = false;
        let streams = c
            .recv_until(|m| {
                levels |= matches!(m, Message::DeviceLevels { .. });
                if let Message::SessionStarted { streams, .. } = m { Some(streams.clone()) } else { None }
            })
            .await
            .unwrap();
        assert_eq!(streams, [StreamKind::Screen, StreamKind::Sound]);
        let mut screen = Connection::connect(addr, &h, Some(&fp), StreamKind::Screen, Some("s1")).await.unwrap();
        loop {
            if matches!(screen.recv_frame().await.unwrap().expect("screen open"), Frame::Binary(_)) {
                break;
            }
        }
        assert!(!levels, "a this-Mac helper reads no volume, brightness or Bluetooth");
    }

    // Lab goes away: both processes end.
    drop(stdin);
    ends(&mut child, "grlab");
    assert_eq!(rest.join().unwrap(), "", "`ready` is the only line on stdout");
    if let Some(mut helper) = helper {
        ends(&mut helper, "the helper");
    }
    assert!(!helper_sock.exists());
}

#[test]
fn the_flags_only_work_together() {
    let dir = tempfile::tempdir().unwrap();
    let trust = trust_file(dir.path(), &host("lab"));
    let trust = trust.to_str().unwrap();
    let state = dir.path().to_str().unwrap();
    for args in [
        vec!["--state-dir", state, "run", "--trust-host", trust],
        vec!["--state-dir", state, "run", "--loopback", "--trust-host", trust],
        vec!["--state-dir", state, "run", "--this-mac"],
        vec!["--state-dir", state, "run", "--this-mac", "--loopback", "--trust-host", trust],
        vec!["--state-dir", state, "run", "--this-mac", "--service", "--trust-host", trust],
        vec!["run", "--this-mac", "--trust-host", trust],
        vec!["--state-dir", state, "run", "--this-mac", "--trust-host", "/nonexistent"],
    ] {
        let out = Command::new(GRLAB).args(&args).stdin(Stdio::null()).output().unwrap();
        assert!(!out.status.success(), "{args:?}");
        assert!(out.stdout.is_empty(), "{args:?}");
    }
}
