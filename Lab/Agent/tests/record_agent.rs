//! Recording in the running agent: the real Swift helper with synthetic devices (`--selftest`), the admin socket as
//! `grlab record` uses it, a test host, and the real `grlab` killed in the middle of a take.
//!
//! Skipped unless LABHELPER_BIN points at the built helper and ffprobe is there. Everything is in temporary folders;
//! nothing of this computer is captured.

#![cfg(unix)]

use std::io::{BufRead, BufReader};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::time::{Duration, Instant};

use labagent::agent::{self, AgentConfig};
use labagent::client::{self, Connection, HostIdentity};
use labagent::config::StateDir;
use labagent::identity::Identity;
use labagent::protocol::*;
use serde_json::{json, Value};

fn helper_bin() -> Option<PathBuf> {
    let bin = std::env::var_os("LABHELPER_BIN").map(PathBuf::from);
    let probe = Command::new("ffprobe").arg("-version").output().is_ok_and(|o| o.status.success());
    if bin.is_none() || !probe {
        eprintln!("skipped: LABHELPER_BIN or ffprobe is missing (helper/build.sh sets the first)");
        return None;
    }
    bin
}

struct Kill(Child);
impl Drop for Kill {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

fn selftest(bin: &Path, socket: &Path) -> Kill {
    Kill(Command::new(bin).arg("--selftest").arg("--socket").arg(socket).stdout(Stdio::null()).stderr(Stdio::inherit()).spawn().expect("the helper"))
}

async fn ask(socket: &Path, command: Value) -> Result<Value, String> {
    let reply = agent::admin_ask(socket, command).await.map_err(|e| e.to_string())?;
    match reply.ok {
        true => Ok(reply.data.unwrap_or_default()),
        false => Err(reply.error.unwrap_or_default()),
    }
}

async fn until(socket: &Path, what: &str, done: impl Fn(&Value) -> bool) -> Value {
    let end = Instant::now() + Duration::from_secs(60);
    loop {
        if let Ok(v) = ask(socket, json!({"cmd": what})).await {
            if done(&v) {
                return v;
            }
            assert!(Instant::now() < end, "{v}");
        }
        assert!(Instant::now() < end, "{what} never answered");
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
}

async fn helper_up(socket: &Path) {
    until(socket, "status", |v| v["helper_connected"] == true).await;
    // Its capabilities follow its hello.
    tokio::time::sleep(Duration::from_millis(300)).await;
}

fn idle(state: &Value) -> bool {
    state["recording"] == false && state["finishing"].as_array().is_some_and(Vec::is_empty)
}

/// Every media file of the take decodes, and each is as long as the take.
fn check_package(package: &Path, take: usize, at_least: f64) -> Value {
    let manifest: Value = serde_json::from_slice(&std::fs::read(package.join("lab-web.json")).unwrap()).unwrap();
    let t = manifest["takes"][take].clone();
    let seconds = t["seconds"].as_f64().unwrap();
    assert!(seconds >= at_least, "{t}");
    let device = &t["devices"][0];
    for path in [&device["screen"], &device["camera"], &device["mic"]["path"]] {
        let file = package.join(path.as_str().unwrap_or_else(|| panic!("{t}")));
        let o = Command::new("ffmpeg").args(["-v", "error", "-i"]).arg(&file).args(["-fps_mode", "passthrough", "-enc_time_base", "-1", "-f", "null", "-"]).output().unwrap();
        assert!(o.status.success() && o.stderr.is_empty(), "{}: {}", file.display(), String::from_utf8_lossy(&o.stderr));
        let p = Command::new("ffprobe").args(["-v", "error", "-show_entries", "format=duration:stream=codec_name,width,height,channels,duration,nb_frames", "-of", "json"]).arg(&file).output().unwrap();
        let v: Value = serde_json::from_slice(&p.stdout).unwrap();
        println!("{}: {v}", path.as_str().unwrap());
        for s in v["streams"].as_array().unwrap() {
            let d: f64 = s["duration"].as_str().unwrap().parse().unwrap();
            assert!((d - seconds).abs() < 0.07, "{path}: {d} of {seconds}");
        }
    }
    let log: Value = serde_json::from_slice(&std::fs::read(package.join(t["log"].as_str().unwrap())).unwrap()).unwrap();
    assert_eq!(log[0]["kind"], "recording.start");
    t
}

#[tokio::test]
async fn a_recording_holds_the_capture_and_shares_it_with_a_host() {
    let Some(bin) = helper_bin() else { return };
    let dir = tempfile::tempdir().unwrap();
    let mut cfg = AgentConfig::loopback(StateDir::new(dir.path()));
    cfg.record_tool = Some(bin.clone());
    let (admin, socket) = (cfg.admin_socket.clone(), cfg.helper_socket.clone());
    let agent = agent::start(cfg).await.unwrap();
    assert!(ask(&admin, json!({"cmd": "record.start", "take": 1})).await.unwrap_err().contains("helper"));
    let h = HostIdentity { identity: Identity::generate("Control room").unwrap(), host_id: "host-1".into(), host_name: "Control room".into() };
    let offer = agent.open_pairing();
    let peer = client::pair(agent.local_addr, &h, &offer.code).await.expect("pair");
    let mut helper = Kill(Command::new(&bin).arg("--selftest").arg("--socket").arg(&socket).stdout(Stdio::piped()).stderr(Stdio::inherit()).spawn().expect("the helper"));
    let out = BufReader::new(helper.0.stdout.take().unwrap());
    // What the menu bar item said, and whether any identify card was shown.
    let said = std::thread::spawn(move || {
        let (mut states, mut cards) = (Vec::<String>::new(), 0);
        for v in out.lines().map_while(Result::ok).filter_map(|l| serde_json::from_str::<Value>(l.strip_prefix("SELFTEST ")?).ok()) {
            match v["event"].as_str() {
                Some("indicator") if states.last().map(String::as_str) != v["state"].as_str() => states.push(v["state"].as_str().unwrap().into()),
                Some("identify.show") => cards += 1,
                _ => {}
            }
        }
        (states, cards)
    });
    helper_up(&admin).await;

    // Recording with nobody watching.
    let state = ask(&admin, json!({"cmd": "record.start", "take": 1, "session": "s1"})).await.unwrap();
    assert_eq!(state["recording"], true);
    assert!(ask(&admin, json!({"cmd": "record.start", "take": 2})).await.is_err());
    assert_eq!(ask(&admin, json!({"cmd": "status"})).await.unwrap()["recording"], true);
    tokio::time::sleep(Duration::from_secs(2)).await;

    // A host that connects sees no session, and cannot act on the recording's capture.
    let mut c = Connection::connect(agent.local_addr, &h, Some(&peer.fingerprint), StreamKind::Control, None).await.unwrap();
    match c.recv().await.unwrap() {
        Some(Message::Hello { session_id, .. }) => assert_eq!(session_id, None),
        other => panic!("{other:?}"),
    }
    let code = |m: &Message| if let Message::Error { code, .. } = m { Some(code.clone()) } else { None };
    c.send(&Message::SessionStop { session_id: "recording".into() }).await.unwrap();
    assert_eq!(c.recv_until(code).await.unwrap(), "no_session");
    c.send(&Message::TalkOn {}).await.unwrap();
    assert_eq!(c.recv_until(code).await.unwrap(), "no_session");
    let start = |id: &str, camera: bool| Message::SessionStart { session_id: id.into(), screen: true, camera, mic: true, fps: Some(30), max_dimension: Some(640), preview: false, sound: true };
    c.send(&start("h1", false)).await.unwrap();
    assert_eq!(c.recv_until(code).await.unwrap(), "session_active", "it asks for less than is being recorded");
    // One that asks for all of it takes the capture over, and the take goes on.
    c.send(&start("h1", true)).await.unwrap();
    c.recv_until(|m| matches!(m, Message::SessionStarted { .. }).then_some(())).await.unwrap();
    for _ in 0..20 {
        c.send(&Message::ClockPing { id: 1, t1: 1 }).await.unwrap();
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    c.send(&Message::SessionStop { session_id: "h1".into() }).await.unwrap();
    c.recv_until(|m| matches!(m, Message::SessionStopped { .. }).then_some(())).await.unwrap();
    tokio::time::sleep(Duration::from_secs(1)).await;
    assert_eq!(ask(&admin, json!({"cmd": "record.state"})).await.unwrap()["recording"], true, "the host's Stop does not end the take");
    assert_eq!(ask(&admin, json!({"cmd": "status"})).await.unwrap()["session"], Value::Null);

    ask(&admin, json!({"cmd": "record.pause"})).await.unwrap();
    tokio::time::sleep(Duration::from_secs(1)).await;
    ask(&admin, json!({"cmd": "record.resume"})).await.unwrap();
    tokio::time::sleep(Duration::from_millis(1500)).await;
    ask(&admin, json!({"cmd": "record.stop"})).await.unwrap();
    let state = until(&admin, "record.state", idle).await;
    assert_eq!(state["last"]["problems"], json!([]), "{state}");
    assert_eq!(state["last"]["dropped"], json!({"screen": 0, "camera": 0, "mic": 0, "sound": 0, "events": 0}));
    let package = dir.path().join("recordings/s1/package");
    let take = check_package(&package, 0, 5.5);
    assert!(take["devices"][0]["data"]["events"].is_string(), "the synthetic clicks: {take}");
    assert!(package.join("thumbnail.jpg").exists());
    assert_eq!(ask(&admin, json!({"cmd": "record.list"})).await.unwrap()[0]["state"], "finished");
    // The capture was let go with the take: a session starts as ever.
    c.send(&start("h2", true)).await.unwrap();
    c.recv_until(|m| matches!(m, Message::SessionStarted { .. }).then_some(())).await.unwrap();

    // Recording inside a host's session, which the host then ends.
    ask(&admin, json!({"cmd": "record.start", "take": 2, "session": "s1"})).await.unwrap();
    for _ in 0..15 {
        c.send(&Message::ClockPing { id: 2, t1: 1 }).await.unwrap();
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    c.send(&Message::SessionStop { session_id: "h2".into() }).await.unwrap();
    c.recv_until(|m| matches!(m, Message::SessionStopped { .. }).then_some(())).await.unwrap();
    tokio::time::sleep(Duration::from_millis(1500)).await;
    ask(&admin, json!({"cmd": "record.stop"})).await.unwrap();
    until(&admin, "record.state", idle).await;
    check_package(&package, 1, 2.8);
    ask(&admin, json!({"cmd": "record.delete", "session": "s1", "take": 1})).await.unwrap();
    assert_eq!(ask(&admin, json!({"cmd": "record.list"})).await.unwrap().as_array().unwrap().len(), 1);
    agent.shutdown().await;
    // One item per take, kept while a host comes, goes or the take is paused; none for a host's session alone.
    drop(helper);
    assert_eq!(said.join().unwrap(), (vec!["recording".to_string(), "none".into(), "recording".into(), "none".into()], 0));
}

fn grlab(state: &Path, tool: &Path) -> Kill {
    Kill(Command::new(env!("CARGO_BIN_EXE_grlab"))
        .arg("--state-dir")
        .arg(state)
        .args(["run", "--loopback", "--port", "0", "--name", "Lab Mac"])
        .env("GRLAB_MEDIA_TOOL", tool)
        .stdout(Stdio::null())
        .stderr(Stdio::inherit())
        .spawn()
        .expect("grlab"))
}

#[tokio::test]
async fn an_agent_killed_mid_take_finishes_it_at_the_next_start() {
    let Some(bin) = helper_bin() else { return };
    // A short path: a Unix socket's has little room.
    let dir = tempfile::Builder::new().prefix("grl").tempdir().unwrap();
    let state = StateDir::new(dir.path());
    let (admin, socket) = (state.admin_socket(), state.helper_socket());
    {
        let _agent = grlab(dir.path(), &bin);
        until(&admin, "status", |_| true).await;
        let _helper = selftest(&bin, &socket);
        helper_up(&admin).await;
        ask(&admin, json!({"cmd": "record.start", "take": 1})).await.unwrap();
        tokio::time::sleep(Duration::from_secs(4)).await;
        // Dropped: SIGKILL, with no chance to close anything.
    }
    let raw = dir.path().join("recordings/local/raw/Take 1");
    assert!(raw.join("screen.rec").metadata().unwrap().len() > 0);
    assert!(!dir.path().join("recordings/local/package/lab-web.json").exists());
    // And a torn last record, as a power cut leaves.
    let torn = std::fs::read(raw.join("camera.rec")).unwrap();
    std::fs::write(raw.join("camera.rec"), &torn[..torn.len() - 7]).unwrap();

    let _agent = grlab(dir.path(), &bin);
    let list = until(&admin, "record.list", |v| v[0]["state"] == "finished").await;
    assert_eq!(list.as_array().unwrap().len(), 1);
    // All but about the last second is kept.
    check_package(&dir.path().join("recordings/local/package"), 0, 3.0);
    assert!(!raw.exists());
}
