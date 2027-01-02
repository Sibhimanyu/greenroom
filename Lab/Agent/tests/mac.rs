//! A Lab Mac app in a lab's session (PROTOCOL.md 18, CR39 step 2): the running agent, a stand-in lab server on this
//! computer that signs as the real one does, a fake session helper and the test host of `src/client.rs`.

#![cfg(target_os = "macos")]

use std::io::{BufRead, BufReader, Read, Write};
use std::net::{SocketAddr, TcpListener};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use base64::engine::general_purpose::{STANDARD, URL_SAFE_NO_PAD};
use base64::Engine;
use labagent::agent::{self, AgentConfig, RunningAgent};
use labagent::client::{self, Connection, HostIdentity};
use labagent::config::StateDir;
use labagent::framing::{read_frame, write_frame, Frame};
use labagent::helper_ipc::{self, Capabilities, FromHelper};
use labagent::identity::Identity;
use labagent::lab::{self, LabClient};
use labagent::media;
use labagent::protocol::*;
use labagent::trust::TrustStore;
use ring::signature::{Ed25519KeyPair, KeyPair};
use serde_json::{json, Value};

const SPKI: [u8; 12] = [0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00];

fn now_ms() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_millis() as u64
}

fn signer() -> Ed25519KeyPair {
    let der = Ed25519KeyPair::generate_pkcs8(&ring::rand::SystemRandom::new()).unwrap();
    Ed25519KeyPair::from_pkcs8(der.as_ref()).unwrap()
}

fn sign(key: &Ed25519KeyPair, value: &Value) -> String {
    let payload = URL_SAFE_NO_PAD.encode(value.to_string());
    let signature = key.sign(format!("greenroom-lab-permit-v1\n{payload}").as_bytes());
    format!("{payload}.{}", URL_SAFE_NO_PAD.encode(signature.as_ref()))
}

/// What the server says of the session now.
#[derive(Clone)]
struct Said {
    id: String,
    /// (person, role)
    crew: Vec<(String, String)>,
    control: String,
    talk: String,
}

impl Said {
    fn new(id: &str) -> Said {
        let crew = [("1", "host"), ("2", "moderator")].map(|(p, r)| (p.to_string(), r.to_string())).to_vec();
        Said { id: id.into(), crew, control: "1".into(), talk: "2".into() }
    }
}

/// The lab's server: what it says of a session is whatever `session` holds.
struct Server {
    key: Arc<Ed25519KeyPair>,
    url: String,
    session: Arc<Mutex<Option<Said>>>,
    asked: Arc<Mutex<Vec<(String, Value)>>>,
}

impl Server {
    fn start() -> Server {
        let key = Arc::new(signer());
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let server = Server { url: format!("http://{}", listener.local_addr().unwrap()), key, session: Default::default(), asked: Default::default() };
        let (key, session, asked) = (server.key.clone(), server.session.clone(), server.asked.clone());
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
                asked.lock().unwrap().push((path.clone(), serde_json::from_slice(&body).unwrap()));
                let now = now_ms();
                let mut answer = json!({"state": "linked", "time": now, "every": 500, "session": null});
                if let Some(said) = session.lock().unwrap().clone() {
                    let order = json!({"kind": "order", "laptop": "lp_1", "session": said.id, "person": "1", "role": "host", "record": false, "take": 0, "round": 1, "site": "", "iat": now, "exp": now + 120_000});
                    let crew: Vec<Value> = said.crew.iter().map(|(p, r)| json!({"person": p, "role": r})).collect();
                    answer["session"] = json!({"id": said.id, "order": sign(&key, &order), "record": false, "take": 0, "tester": "", "crew": crew, "control": said.control, "talk": said.talk, "signals": []});
                }
                let answer = answer.to_string();
                let _ = write!(stream, "HTTP/1.1 200 X\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{answer}", answer.len());
            }
        });
        server
    }

    fn public_key(&self) -> String {
        STANDARD.encode([&SPKI[..], self.key.public_key().as_ref()].concat())
    }

    /// A good `mac` permit for `fp` that has `left` ms to run, changed by `spoil`.
    fn permit_with(&self, session: &str, fp: &str, left: i64, spoil: impl FnOnce(&mut Value)) -> String {
        let exp = (now_ms() as i64 + left) as u64;
        let mut p = json!({"kind": "mac", "laptop": "lp_1", "session": session, "person": "1", "role": "host", "fp": fp, "iat": exp - 120_000, "exp": exp});
        spoil(&mut p);
        sign(&self.key, &p)
    }

    fn permit(&self, session: &str, fp: &str, left: i64) -> String {
        self.permit_with(session, fp, left, |_| {})
    }

    /// The moderator's.
    fn moderator(&self, fp: &str) -> String {
        self.permit_with("s1", fp, 120_000, |p| {
            p["person"] = json!("2");
            p["role"] = json!("moderator");
        })
    }
}

struct Lab {
    dir: tempfile::TempDir,
    agent: RunningAgent,
    addr: SocketAddr,
    server: Server,
}

impl Lab {
    async fn start() -> Lab {
        let server = Server::start();
        let dir = tempfile::Builder::new().prefix("mc").tempdir_in("/tmp").unwrap();
        let state = StateDir::new(dir.path());
        std::fs::create_dir_all(dir.path()).unwrap();
        std::fs::write(state.lab_file(), json!({"v": 1, "laptop": "lp_1", "lab": "Lab", "server": server.url, "permit_key": server.public_key()}).to_string()).unwrap();
        let mut cfg = AgentConfig::loopback(state);
        cfg.lab = Some(Arc::new(LabClient::system()));
        let agent = agent::start(cfg).await.unwrap();
        let addr = agent.local_addr;
        Lab { dir, agent, addr, server }
    }

    /// The server says this of the session, and the laptop has heard it (two polls on).
    async fn say(&self, said: Option<Said>) {
        *self.server.session.lock().unwrap() = said;
        let polls = || self.server.asked.lock().unwrap().iter().filter(|(p, _)| p == lab::LIVE_PATH).count();
        let (start, from) = (Instant::now(), polls());
        while polls() < from + 2 {
            assert!(start.elapsed() < Duration::from_secs(20), "the laptop stopped asking");
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
    }

    /// A member's control connection, past its hello and `ready`.
    async fn member(&self, mac: &HostIdentity, permit: &str) -> Connection {
        let mut c = self.open(mac, StreamKind::Control, None, Some(permit)).await;
        assert!(matches!(first(&mut c).await, Message::Hello { session_id: Some(_), .. }));
        said(&mut c, "ready").await;
        c
    }

    async fn open(&self, mac: &HostIdentity, stream: StreamKind, session: Option<&str>, permit: Option<&str>) -> Connection {
        Connection::connect_with(self.addr, mac, Some(&self.agent.fingerprint), stream, session, permit).await.unwrap()
    }
}

fn host(name: &str) -> HostIdentity {
    HostIdentity { identity: Identity::generate(name).unwrap(), host_id: format!("host-{name}"), host_name: name.into() }
}

async fn first(c: &mut Connection) -> Message {
    c.recv().await.unwrap().expect("a message")
}

async fn send(c: &mut Connection, message: Value) {
    c.send_frame(&Frame::Text(message.to_string())).await.unwrap();
}

/// The next message of this type, as text: the page's messages are not all the protocol's.
async fn said(c: &mut Connection, kind: &str) -> Value {
    loop {
        let frame = tokio::time::timeout(Duration::from_secs(15), c.recv_frame()).await.unwrap_or_else(|_| panic!("never said {kind}")).unwrap().expect("open");
        if let Frame::Text(t) = frame {
            let v: Value = serde_json::from_str(&t).unwrap();
            if v["type"] == kind {
                return v;
            }
        }
    }
}

async fn code(c: &mut Connection) -> String {
    match first(c).await {
        Message::Error { code, .. } => code,
        other => panic!("expected a refusal, got {other:?}"),
    }
}

/// Reads until the agent closes; the `bye` reasons and error codes on the way.
async fn closed(c: &mut Connection) -> Vec<String> {
    let mut codes = Vec::new();
    let end = Instant::now() + Duration::from_secs(15);
    loop {
        assert!(Instant::now() < end, "still open");
        match tokio::time::timeout(Duration::from_secs(15), c.recv_frame()).await.expect("still open") {
            Ok(Some(Frame::Text(t))) => {
                let v: Value = serde_json::from_str(&t).unwrap_or_default();
                match v["type"].as_str() {
                    Some("bye") => codes.push(v["reason"].as_str().unwrap_or("").into()),
                    Some("error") => codes.push(v["code"].as_str().unwrap_or("").into()),
                    _ => {}
                }
            }
            Ok(Some(_)) => {}
            Ok(None) | Err(_) => return codes,
        }
    }
}

#[cfg(unix)]
async fn helper(dir: &std::path::Path) -> tokio::net::UnixStream {
    let mut s = helper_ipc::connect(&StateDir::new(dir).helper_socket()).await.unwrap();
    read_frame(&mut s).await.unwrap().unwrap();
    let hello = FromHelper::HelperHello {
        v: 1,
        helper_version: "test".into(),
        uid: helper_ipc::current_uid(),
        capabilities: Capabilities { screen: true, mic: true, speaker: true, overlay: true, ..Default::default() },
        display_width: 1920,
        display_height: 1080,
    };
    write_frame(&mut s, &Frame::Text(hello.to_json())).await.unwrap();
    s
}

async fn helper_hears(s: &mut tokio::net::UnixStream, want: &str) -> String {
    loop {
        match tokio::time::timeout(Duration::from_secs(10), read_frame(s)).await.expect("the helper heard nothing").unwrap().expect("open") {
            Frame::Text(t) if t.contains(want) => return t,
            _ => {}
        }
    }
}

/// What `grlab status` is told.
async fn status(dir: &std::path::Path) -> Value {
    let reply = agent::admin_ask(&StateDir::new(dir).admin_socket(), json!({"cmd": "status"})).await.unwrap();
    assert!(reply.ok, "{:?}", reply.error);
    reply.data.unwrap_or_default()
}

fn start_session(id: &str) -> Message {
    Message::SessionStart { session_id: id.into(), screen: true, camera: false, mic: true, fps: None, max_dimension: None, preview: false, sound: false }
}

#[tokio::test(flavor = "multi_thread")]
async fn nothing_without_a_session_or_with_a_permit_that_is_wrong_in_any_way() {
    let lab = Lab::start().await;
    let (mac, other) = (host("mac"), host("other"));
    let fp = mac.identity.fingerprint.clone();
    let good = lab.server.permit("s1", &fp, 120_000);
    assert_eq!(code(&mut lab.open(&mac, StreamKind::Control, None, Some(&good)).await).await, "not_paired", "no session");
    let _h = helper(lab.dir.path()).await;
    lab.say(Some(Said::new("s1"))).await;

    assert_eq!(code(&mut lab.open(&mac, StreamKind::Control, None, None).await).await, "not_paired", "no permit");
    assert_eq!(code(&mut lab.open(&other, StreamKind::Control, None, Some(&good)).await).await, "not_paired", "replayed from another certificate");
    let spoiled: [(&str, &str, Value); 8] = [
        ("a browser's permit", "kind", json!("permit")),
        ("the laptop's order", "kind", json!("order")),
        ("another laptop", "laptop", json!("lp_2")),
        ("another session", "session", json!("s2")),
        ("a role that is not theirs", "role", json!("operator")),
        ("no role there is", "role", json!("owner")),
        ("somebody not in the crew", "person", json!("9")),
        ("another certificate", "fp", json!(other.identity.fingerprint)),
    ];
    for (what, key, value) in spoiled {
        let bad = lab.server.permit_with("s1", &fp, 120_000, |p| p[key] = value);
        assert_eq!(code(&mut lab.open(&mac, StreamKind::Control, None, Some(&bad)).await).await, "not_paired", "{what}");
    }
    let old = lab.server.permit("s1", &fp, -31_000);
    assert_eq!(code(&mut lab.open(&mac, StreamKind::Control, None, Some(&old)).await).await, "not_paired", "expired");
    let forged = sign(&signer(), &serde_json::from_slice(&URL_SAFE_NO_PAD.decode(good.split('.').next().unwrap()).unwrap()).unwrap());
    assert_eq!(code(&mut lab.open(&mac, StreamKind::Control, None, Some(&forged)).await).await, "not_paired", "another signer");

    // No picture or voice without the control connection.
    assert_eq!(code(&mut lab.open(&mac, StreamKind::Screen, Some("s1"), Some(&good)).await).await, "no_session");
    let _c = lab.member(&mac, &good).await;
    // Every stream needs the permit, and names the lab's session.
    assert_eq!(code(&mut lab.open(&mac, StreamKind::Screen, Some("s1"), None).await).await, "not_paired");
    assert_eq!(code(&mut lab.open(&mac, StreamKind::Screen, Some("x"), Some(&good)).await).await, "no_session");
    // Never in the trust store.
    let trust = TrustStore::load(&StateDir::new(lab.dir.path()).trust_file()).unwrap();
    assert!(!trust.contains(&fp));
    lab.agent.shutdown().await;
}

/// No helper, so nothing is captured: the lab's session still holds the laptop (recordings wait to be uploaded for as
/// long as a browser's session is on), and a Mac is a member of it all the same.
#[tokio::test(flavor = "multi_thread")]
async fn without_a_capture_the_session_still_holds_the_laptop_and_takes_a_mac() {
    let lab = Lab::start().await;
    lab.say(Some(Said::new("s1"))).await;
    let s = status(lab.dir.path()).await;
    assert_eq!((&s["live"]["on"], &s["in_use"], &s["helper_connected"]), (&json!(true), &json!(true), &json!(false)), "{s}");
    let mac = host("mac");
    let mut c = lab.member(&mac, &lab.server.permit("s1", &mac.identity.fingerprint, 120_000)).await;
    send(&mut c, json!({"type": "clock.ping", "id": 1, "t1": 1})).await;
    said(&mut c, "clock.pong").await;
    assert_eq!(status(lab.dir.path()).await["live"]["on"], true);
    lab.say(None).await;
    closed(&mut c).await;
    tokio::time::sleep(Duration::from_secs(1)).await;
    assert_eq!(status(lab.dir.path()).await["live"]["on"], false);
    lab.agent.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_helper_that_comes_back_is_told_again_about_control_and_talk() {
    let lab = Lab::start().await;
    let (host_mac, moderator) = (host("mac"), host("moderator"));
    let mut h = helper(lab.dir.path()).await;
    lab.say(Some(Said::new("s1"))).await;
    let good = lab.server.permit("s1", &host_mac.identity.fingerprint, 120_000);
    let _a = lab.member(&host_mac, &good).await;
    helper_hears(&mut h, "control.start").await;
    let mut b = lab.member(&moderator, &lab.server.moderator(&moderator.identity.fingerprint)).await;
    send(&mut b, json!({"type": "talk.on", "n": 2})).await;
    helper_hears(&mut h, "talk.on").await;

    let mut again = helper(lab.dir.path()).await;
    drop(h);
    helper_hears(&mut again, "capture.start").await;
    helper_hears(&mut again, "control.start").await;
    helper_hears(&mut again, "talk.on").await;
}

#[tokio::test(flavor = "multi_thread")]
async fn two_macs_are_members_together_and_each_may_do_what_their_role_allows() {
    let lab = Lab::start().await;
    let (host_mac, moderator) = (host("mac"), host("moderator"));
    let mut h = helper(lab.dir.path()).await;
    lab.say(Some(Said::new("s1"))).await;
    helper_hears(&mut h, "watched").await;
    let good = lab.server.permit("s1", &host_mac.identity.fingerprint, 120_000);
    let mut a = lab.member(&host_mac, &good).await;
    // The one capture starts for a member as for a browser.
    helper_hears(&mut h, "capture.start").await;
    helper_hears(&mut h, "control.start").await;
    let second = lab.server.moderator(&moderator.identity.fingerprint);
    let mut b = lab.member(&moderator, &second).await;

    send(&mut a, json!({"type": "control.click", "n": 1, "x": 0.5, "y": 0.5, "button": "left", "action": "down"})).await;
    helper_hears(&mut h, "control.click").await;
    send(&mut b, json!({"type": "control.click", "n": 1, "x": 0.5, "y": 0.5, "button": "left", "action": "down"})).await;
    assert_eq!(said(&mut b, "denied").await["reason"], "role");
    // What is the server's to say is not a member's.
    for m in [json!({"type": "control.start", "control_id": "c"}), json!({"type": "recording.state", "on": true}), json!({"type": "session.stop", "session_id": "s1"})] {
        send(&mut a, m.clone()).await;
        assert_eq!(said(&mut a, "error").await["code"], "not_allowed", "{m}");
    }
    send(&mut a, json!({"type": "clock.ping", "id": 7, "t1": 1})).await;
    assert_eq!(said(&mut a, "clock.pong").await["id"], 7);
    // Voice: only whose turn the server says it is.
    send(&mut b, json!({"type": "talk.on", "n": 2})).await;
    helper_hears(&mut h, "talk.on").await;

    // The host holds Talk too; only the moderator's voice, whose turn it is, reaches the speaker.
    send(&mut a, json!({"type": "talk.on", "n": 2})).await;
    let mut voice_a = lab.open(&host_mac, StreamKind::Talk, Some("s1"), Some(&good)).await;
    let mut voice_b = lab.open(&moderator, StreamKind::Talk, Some("s1"), Some(&second)).await;
    let block = |byte: u8| Frame::Binary(media::encode_frame(media::FrameKind::Opus, 1, &[byte; 40]));
    voice_a.send_frame(&block(0xaa)).await.unwrap();
    tokio::time::sleep(Duration::from_millis(300)).await;
    voice_b.send_frame(&block(0xbb)).await.unwrap();
    loop {
        if let Frame::Binary(b) = tokio::time::timeout(Duration::from_secs(10), read_frame(&mut h)).await.expect("no voice").unwrap().expect("open") {
            assert!(b.ends_with(&[0xbb; 40]), "somebody else's voice");
            break;
        }
    }

    // A changed role ends that connection and its streams, and nobody else's.
    let mut screen = lab.open(&moderator, StreamKind::Screen, Some("s1"), Some(&second)).await;
    let mut said_now = Said::new("s1");
    said_now.crew[1].1 = "operator".into();
    lab.say(Some(said_now)).await;
    let why = closed(&mut b).await;
    assert!(why.contains(&"role".to_string()) && why.contains(&"access_ended".to_string()), "{why:?}");
    closed(&mut screen).await;
    send(&mut a, json!({"type": "clock.ping", "id": 8, "t1": 1})).await;
    said(&mut a, "clock.pong").await;
    lab.agent.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn renewed_it_stays_open_and_unrenewed_or_taken_away_it_closes() {
    let lab = Lab::start().await;
    let mac = host("mac");
    let fp = mac.identity.fingerprint.clone();
    let _h = helper(lab.dir.path()).await;
    lab.say(Some(Said::new("s1"))).await;

    // Three seconds left (the laptop allows 30 past the end).
    let mut c = lab.member(&mac, &lab.server.permit("s1", &fp, -27_000)).await;
    send(&mut c, json!({"type": "permit", "n": 1, "permit": lab.server.permit("s1", &fp, -24_000)})).await;
    tokio::time::sleep(Duration::from_secs(4)).await;
    send(&mut c, json!({"type": "clock.ping", "id": 1, "t1": 1})).await;
    said(&mut c, "clock.pong").await;
    // A bad renewal renews nothing.
    send(&mut c, json!({"type": "permit", "n": 2, "permit": lab.server.permit("s2", &fp, 120_000)})).await;
    assert!(closed(&mut c).await.contains(&"permit_expired".to_string()));

    // A fresh permit opens again. Then the server takes the session away.
    let fresh = lab.server.permit("s1", &fp, 120_000);
    let mut c = lab.member(&mac, &fresh).await;
    let mut mic = lab.open(&mac, StreamKind::Mic, Some("s1"), Some(&fresh)).await;
    lab.say(None).await;
    assert!(closed(&mut c).await.contains(&"session_over".to_string()));
    closed(&mut mic).await;
    assert_eq!(code(&mut lab.open(&mac, StreamKind::Control, None, Some(&fresh)).await).await, "not_paired");
    lab.agent.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn a_paired_mac_only_reads_while_the_lab_session_runs_and_has_the_laptop_after() {
    let lab = Lab::start().await;
    let paired = host("paired");
    let offer = lab.agent.open_pairing();
    client::pair(lab.addr, &paired, &offer.code).await.unwrap();
    let _h = helper(lab.dir.path()).await;
    lab.say(Some(Said::new("s1"))).await;
    let mut p = lab.open(&paired, StreamKind::Control, None, None).await;
    assert!(matches!(first(&mut p).await, Message::Hello { .. }));
    p.send(&start_session("mine")).await.unwrap();
    assert_eq!(p.recv_until(|m| if let Message::Error { code, .. } = m { Some(code.clone()) } else { None }).await.unwrap(), "session_active");
    lab.say(None).await;
    // The capture is given back a moment after the session.
    tokio::time::sleep(Duration::from_secs(1)).await;
    p.send(&start_session("mine")).await.unwrap();
    p.recv_until(|m| matches!(m, Message::SessionStarted { .. }).then_some(())).await.unwrap();

    // While it runs, the lab's session cannot have the laptop: a good permit hears so.
    lab.say(Some(Said::new("s3"))).await;
    let mac = host("mac");
    let good = lab.server.permit("s3", &mac.identity.fingerprint, 120_000);
    assert_eq!(code(&mut lab.open(&mac, StreamKind::Control, None, Some(&good)).await).await, "busy");
    lab.agent.shutdown().await;
}

#[tokio::test(flavor = "multi_thread")]
async fn only_so_many_connections_may_wait_to_say_who_they_are() {
    use tokio::io::AsyncReadExt;
    let lab = Lab::start().await;
    let mut waiting = Vec::new();
    // One address may hold twelve.
    for _ in 0..12 {
        waiting.push(tokio::net::TcpStream::connect(lab.addr).await.unwrap());
    }
    tokio::time::sleep(Duration::from_millis(500)).await;
    let mut one_more = tokio::net::TcpStream::connect(lab.addr).await.unwrap();
    let read = tokio::time::timeout(Duration::from_secs(2), one_more.read(&mut [0; 1])).await.expect("dropped at once");
    assert!(matches!(read, Ok(0) | Err(_)));
    drop(waiting);
    tokio::time::sleep(Duration::from_millis(500)).await;
    let mut c = lab.open(&host("mac"), StreamKind::Control, None, None).await;
    assert_eq!(code(&mut c).await, "not_paired");
    lab.agent.shutdown().await;
}
