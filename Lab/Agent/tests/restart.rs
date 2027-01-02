//! A web session's take when the agent is restarted in the middle of it: the take is not started again, keeps its
//! upload mark, is reported as ended and goes up. A pretend lab server and a pretend helper, on this computer only.

#![cfg(unix)]

use std::io::{BufRead, BufReader, Read, Write};
use std::net::TcpListener;
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use base64::engine::general_purpose::{STANDARD, URL_SAFE_NO_PAD};
use base64::Engine as _;
use labagent::agent::{self, AgentConfig, RunningAgent};
use labagent::helper_ipc::{self, Capabilities, FromHelper};
use labagent::lab::{self, LabClient};
use labagent::protocol::*;
use labagent::config::StateDir;
use labagent::framing::{read_frame, write_frame, Frame};
use ring::signature::{Ed25519KeyPair, KeyPair};
use serde_json::{json, Value};

const SPKI: [u8; 12] = [0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00];

/// The lab's server: while `on`, a session `s1` that records take 3.
#[derive(Default)]
struct Script {
    on: bool,
    asked: Vec<(String, Value)>,
}

fn server() -> (String, String, Arc<Mutex<Script>>) {
    let der = Ed25519KeyPair::generate_pkcs8(&ring::rand::SystemRandom::new()).unwrap();
    let key = Ed25519KeyPair::from_pkcs8(der.as_ref()).unwrap();
    let public = STANDARD.encode([&SPKI[..], key.public_key().as_ref()].concat());
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let url = format!("http://{}", listener.local_addr().unwrap());
    let script: Arc<Mutex<Script>> = Default::default();
    let shared = script.clone();
    std::thread::spawn(move || {
        for stream in listener.incoming() {
            let mut stream = stream.unwrap();
            let mut reader = BufReader::new(stream.try_clone().unwrap());
            let (mut head, mut length) = (String::new(), 0);
            loop {
                let mut line = String::new();
                reader.read_line(&mut line).unwrap();
                if line.trim().is_empty() {
                    break;
                }
                if head.is_empty() {
                    head = line.clone();
                }
                if let Some(v) = line.to_ascii_lowercase().strip_prefix("content-length:") {
                    length = v.trim().parse().unwrap();
                }
            }
            let mut body = vec![0; length];
            reader.read_exact(&mut body).unwrap();
            let path = head.split(' ').nth(1).unwrap().to_string();
            let mut s = shared.lock().unwrap();
            s.asked.push((path.clone(), serde_json::from_slice(&body).unwrap()));
            let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).unwrap().as_millis() as u64;
            let mut answer = json!({"state": "linked", "time": now, "every": 300, "session": null, "done": true});
            if path == lab::LIVE_PATH && s.on {
                let order = json!({"kind": "order", "laptop": "lp_1", "session": "s1", "person": "1", "role": "host", "record": true, "take": 3, "round": 1, "site": "", "iat": now, "exp": now + 120_000});
                let payload = URL_SAFE_NO_PAD.encode(order.to_string());
                let signed = format!("{payload}.{}", URL_SAFE_NO_PAD.encode(key.sign(format!("greenroom-lab-permit-v1\n{payload}").as_bytes()).as_ref()));
                answer["session"] = json!({"id": "s1", "order": signed, "record": true, "take": 3, "tester": "", "crew": [], "control": "", "talk": "", "signals": []});
            }
            drop(s);
            let answer = answer.to_string();
            let _ = write!(stream, "HTTP/1.1 200 X\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{answer}", answer.len());
        }
    });
    (url, public, script)
}

/// A helper that may capture, and sends nothing.
async fn helper(state: &StateDir) -> tokio::task::JoinHandle<()> {
    let (mut read, mut write) = tokio::net::UnixStream::connect(state.helper_socket()).await.unwrap().into_split();
    assert!(matches!(read_frame(&mut read).await.unwrap(), Some(Frame::Text(_))));
    let hello = FromHelper::HelperHello { v: 1, helper_version: "test".into(), uid: helper_ipc::current_uid(), capabilities: Capabilities::default(), display_width: 100, display_height: 100 };
    for m in [hello, FromHelper::Permissions(Permissions { screen: true, camera: true, mic: true, accessibility: true, input: true })] {
        write_frame(&mut write, &Frame::Text(m.to_json())).await.unwrap();
    }
    tokio::spawn(async move {
        let _keep = write;
        while let Ok(Some(_)) = read_frame(&mut read).await {}
    })
}

async fn start(state: &StateDir) -> (RunningAgent, tokio::task::JoinHandle<()>) {
    let mut cfg = AgentConfig::loopback(state.clone());
    cfg.record_faults.finish_again_ms.store(200, std::sync::atomic::Ordering::SeqCst);
    cfg.bind.addr.set_port(0);
    cfg.lab = Some(Arc::new(LabClient::system()));
    let agent = agent::start(cfg).await.unwrap();
    let helper = helper(state).await;
    (agent, helper)
}

async fn until(what: &str, done: impl Fn() -> bool) {
    let from = Instant::now();
    while !done() {
        assert!(from.elapsed() < Duration::from_secs(40), "never: {what}");
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
}

fn reported(script: &Mutex<Script>, state: &str) -> bool {
    script.lock().unwrap().asked.iter().any(|(p, b)| p == lab::LIVE_PATH && b["rec"]["take"] == 3 && b["rec"]["state"] == state)
}

#[tokio::test(flavor = "multi_thread")]
async fn a_take_cut_by_an_agent_restart_keeps_its_mark_and_goes_up() {
    let (url, public, script) = server();
    let dir = tempfile::Builder::new().prefix("rs").tempdir_in("/tmp").unwrap();
    let state = StateDir::new(dir.path());
    std::fs::write(state.lab_file(), json!({"v": 1, "laptop": "lp_1", "lab": "Lab", "server": url, "permit_key": public}).to_string()).unwrap();
    let session = state.recordings_dir().join("s1");
    let mark = session.join("uploads/Take 3.json");

    script.lock().unwrap().on = true;
    let (agent, first) = start(&state).await;
    until("recording", || reported(&script, "on")).await;
    assert!(mark.exists());
    agent.shutdown().await;
    first.abort();
    script.lock().unwrap().asked.clear();

    let (agent, second) = start(&state).await;
    until("reported as ended", || reported(&script, "off")).await;
    assert!(!reported(&script, "failed"));
    until("finished", || session.join("takes/Take 3.json").exists()).await;
    assert!(mark.exists(), "the mark of the recovered take stays");

    // The session is over: the take is sent.
    script.lock().unwrap().on = false;
    until("sent", || script.lock().unwrap().asked.iter().any(|(p, b)| p == lab::UPLOAD_PATH && b["take"] == 3 && b["do"] == "start")).await;
    agent.shutdown().await;
    second.abort();
}

#[tokio::test(flavor = "multi_thread")]
async fn a_take_left_unfinished_is_finished_without_a_restart() {
    let (url, public, _script) = server();
    let dir = tempfile::Builder::new().prefix("rf").tempdir_in("/tmp").unwrap();
    let state = StateDir::new(dir.path());
    std::fs::write(state.lab_file(), json!({"v": 1, "laptop": "lp_1", "lab": "Lab", "server": url, "permit_key": public}).to_string()).unwrap();
    let (agent, helper) = start(&state).await;
    // As a full disk leaves it: the raw copy, and no summary.
    let session = state.recordings_dir().join("s2");
    std::fs::create_dir_all(session.join("raw/Take 1")).unwrap();
    let meta = json!({"session": "s2", "take": 1, "title": null, "device_name": "Mac", "device_id": "d", "zero_us": 0, "wall_ms": 0, "input_on": true});
    std::fs::write(session.join("raw/Take 1/meta.json"), meta.to_string()).unwrap();
    until("finished", || session.join("takes/Take 1.json").exists()).await;
    agent.shutdown().await;
    helper.abort();
}

#[test]
fn the_service_log_is_started_again_when_it_is_long() {
    let dir = tempfile::tempdir().unwrap();
    let log = dir.path().join("agent.log");
    std::fs::write(&log, [b'a'; 100]).unwrap();
    labagent::config::keep_log_bounded(&log, 100);
    assert_eq!(std::fs::metadata(&log).unwrap().len(), 100);
    labagent::config::keep_log_bounded(&log, 99);
    assert_eq!((std::fs::metadata(&log).unwrap().len(), std::fs::metadata(dir.path().join("agent.log.old")).unwrap().len()), (0, 100));
}

#[tokio::test(flavor = "multi_thread")]
async fn a_start_that_outlives_its_session_is_stopped() {
    let (url, public, script) = server();
    let dir = tempfile::Builder::new().prefix("rl").tempdir_in("/tmp").unwrap();
    let state = StateDir::new(dir.path());
    std::fs::write(state.lab_file(), json!({"v": 1, "laptop": "lp_1", "lab": "Lab", "server": url, "permit_key": public}).to_string()).unwrap();
    let mut cfg = AgentConfig::loopback(state.clone());
    cfg.bind.addr.set_port(0);
    cfg.lab = Some(Arc::new(LabClient::system()));
    // Longer than the two seconds the end of a session waits for a start.
    cfg.record_faults.start_delay_ms.store(5_000, std::sync::atomic::Ordering::SeqCst);
    let agent = agent::start(cfg).await.unwrap();
    let helper = helper(&state).await;
    script.lock().unwrap().on = true;
    until("asked to record", || reported_session(&script)).await;
    tokio::time::sleep(Duration::from_millis(600)).await;
    script.lock().unwrap().on = false;
    let session = state.recordings_dir().join("s1");
    until("stopped and finished", || session.join("takes/Take 3.json").exists()).await;
    agent.shutdown().await;
    helper.abort();
}

/// The laptop has polled since the session was on.
fn reported_session(script: &Mutex<Script>) -> bool {
    script.lock().unwrap().asked.iter().any(|(p, _)| p == lab::LIVE_PATH)
}
