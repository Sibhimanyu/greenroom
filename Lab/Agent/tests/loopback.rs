//! End to end on loopback, as a normal user: a test "host" (src/client.rs) pairs with the agent,
//! opens mutual TLS 1.3 connections, says hello, syncs clocks, sets a profile (dry run), draws
//! marks, streams media and takes control through a fake session helper. No root, no pf, no network
//! rules: shaping runs in dry-run mode.

mod support;

use std::net::SocketAddr;
use std::time::Duration;

use labagent::agent::{self, AgentConfig, RunningAgent};
use labagent::client::{self, Connection, HostIdentity, PairError};
use labagent::clock::MonotonicClock;
use labagent::commands::RecordingRunner;
use labagent::control::PowerRunner;
use labagent::config::StateDir;
use labagent::framing::{read_frame, write_frame, Frame};
use labagent::helper_ipc::{self, Capabilities, FromHelper, MediaStream};
use labagent::identity::Identity;
use labagent::media::{self, encode_frame, FrameKind, MediaText};
use labagent::protocol::*;
use labagent::trust::TrustStore;
use labagent::network::{NetworkKeeper, NetworkTool};

#[cfg(unix)]
type ClientStream = tokio::net::UnixStream;
#[cfg(windows)]
type ClientStream = tokio::net::windows::named_pipe::NamedPipeClient;

struct Lab {
    _dir: tempfile::TempDir,
    agent: RunningAgent,
    addr: SocketAddr,
    admin: std::path::PathBuf,
    helper_sock: std::path::PathBuf,
    state: StateDir,
}

async fn lab() -> Lab {
    lab_with(None).await
}

/// `power`: what runs sleep, restart and shut down (only ever a recorder here).
async fn lab_with(power: Option<PowerRunner>) -> Lab {
    lab_full(power, None, None).await
}

async fn lab_full(power: Option<PowerRunner>, network: Option<NetworkKeeper>, energy: Option<PowerRunner>) -> Lab {
    let dir = tempfile::tempdir().unwrap();
    let state = StateDir::new(dir.path());
    let mut cfg = AgentConfig::loopback(state.clone());
    cfg.power = power;
    cfg.energy = energy;
    cfg.network = network;
    let (admin, helper_sock) = (cfg.admin_socket.clone(), cfg.helper_socket.clone());
    let agent = agent::start(cfg).await.unwrap();
    let addr = agent.local_addr;
    Lab { _dir: dir, agent, addr, admin, helper_sock, state }
}

fn host(name: &str) -> HostIdentity {
    HostIdentity { identity: Identity::generate(name).unwrap(), host_id: format!("host-{name}"), host_name: name.into() }
}

async fn pair_host(l: &Lab, h: &HostIdentity) -> labagent::trust::TrustedPeer {
    let offer = l.agent.open_pairing();
    client::pair(l.addr, h, &offer.code).await.expect("pairing with the right code")
}

struct FakeHelper {
    s: ClientStream,
}

impl FakeHelper {
    async fn connect(l: &Lab) -> FakeHelper {
        let mut s = helper_ipc::connect(&l.helper_sock).await.unwrap();
        // The agent greets first.
        match read_frame(&mut s).await.unwrap().unwrap() {
            Frame::Text(t) => assert!(t.contains("service.hello")),
            _ => panic!(),
        }
        let hello = FromHelper::HelperHello {
            v: 1,
            helper_version: "test".into(),
            uid: helper_ipc::current_uid(),
            capabilities: Capabilities { screen: true, mic: true, speaker: true, overlay: true, input_log: true, ..Default::default() },
            display_width: 1920,
            display_height: 1080,
        };
        write_frame(&mut s, &Frame::Text(hello.to_json())).await.unwrap();
        FakeHelper { s }
    }

    async fn next(&mut self) -> Frame {
        tokio::time::timeout(Duration::from_secs(5), read_frame(&mut self.s)).await.expect("helper read timed out").unwrap().expect("agent closed the helper socket")
    }

    async fn next_text_matching(&mut self, want: &str) -> String {
        loop {
            if let Frame::Text(t) = self.next().await {
                if t.contains(want) {
                    return t;
                }
            }
        }
    }

    async fn send(&mut self, f: Frame) {
        write_frame(&mut self.s, &f).await.unwrap();
    }

    /// Waits for the agent to hang up.
    async fn closed(&mut self) {
        let end = async { while let Ok(Some(_)) = read_frame(&mut self.s).await {} };
        tokio::time::timeout(Duration::from_secs(5), end).await.expect("still connected");
    }
}

async fn control(l: &Lab, h: &HostIdentity, agent_fp: &str) -> Connection {
    Connection::connect(l.addr, h, Some(agent_fp), StreamKind::Control, None).await.unwrap()
}

#[tokio::test]
async fn pairing_then_mutual_tls_hello_clock_marks_and_media() {
    let l = lab().await;
    let h = host("Control room A");

    // 1. Before pairing there is nothing to talk to: an unknown host is told it is not paired and nothing more.
    let mut before = Connection::connect(l.addr, &h, None, StreamKind::Control, None).await.unwrap();
    match before.recv().await.unwrap() {
        Some(Message::Error { code, fatal, .. }) => assert_eq!((code.as_str(), fatal), ("not_paired", true)),
        other => panic!("an unpaired host must not get a control stream: {other:?}"),
    }

    // 2. A wrong code is refused with tries left, then the right code pairs.
    let offer = l.agent.open_pairing();
    assert_eq!(offer.code.len(), 6);
    let wrong = if offer.code == "000000" { "000001" } else { "000000" };
    match client::pair(l.addr, &h, wrong).await {
        Err(PairError::Refused { reason, tries_left }) => assert_eq!((reason.as_str(), tries_left), ("wrong_code", 2)),
        other => panic!("expected a refusal, got {other:?}"),
    }
    let agent_peer = client::pair(l.addr, &h, &offer.code).await.expect("right code pairs");
    assert_eq!(agent_peer.fingerprint, l.agent.fingerprint);
    assert_eq!(agent_peer.id, l.agent.device_id);
    assert!(!l.agent.is_pairing_open(), "success closes the window");
    // The agent stored the host's fingerprint on disk.
    let on_disk = TrustStore::load(&l.state.trust_file()).unwrap();
    assert!(on_disk.contains(&h.identity.fingerprint));
    assert_eq!(on_disk.get(&h.identity.fingerprint).unwrap().name, "Control room A");

    // 3. A fake session helper connects, then the paired host opens its control stream.
    let mut helper = FakeHelper::connect(&l).await;
    let mut c = control(&l, &h, &agent_peer.fingerprint).await;
    match c.recv().await.unwrap().unwrap() {
        Message::Hello { v, device_id, helper_connected, session_id, .. } => {
            assert_eq!(v, PROTOCOL_VERSION);
            assert_eq!(device_id, l.agent.device_id);
            assert!(helper_connected && session_id.is_none());
        }
        other => panic!("expected hello, got {other:?}"),
    }

    // 4. Clock ping/pong: the estimate maps an agent stamp onto the host clock within the round trip.
    let host_clock = MonotonicClock::new();
    let est = c.sync_clock(8, &host_clock).await.unwrap();
    let best = est.best().unwrap();
    assert!(best.rtt_us < 100_000, "loopback rtt {} us", best.rtt_us);
    let t1 = host_clock.now_us();
    c.send(&Message::ClockPing { id: 999, t1 }).await.unwrap();
    let (t2, t3) = c.recv_until(|m| if let Message::ClockPong { id: 999, t2, t3, .. } = m { Some((*t2, *t3)) } else { None }).await.unwrap();
    let t4 = host_clock.now_us();
    let mapped = est.to_asker(t2).unwrap();
    assert!(t3 >= t2);
    assert!(mapped >= t1 as i64 - 2_000 && mapped <= t4 as i64 + 2_000, "t2 {t2} mapped to {mapped}, expected within [{t1}, {t4}]");

    // 5. Session start: capture starts.
    c.send(&Message::SessionStart {
        session_id: "s1".into(),
        screen: true,
        camera: false,
        mic: true,
        fps: Some(30),
        max_dimension: None,
   preview: false, sound: false })
    .await
    .unwrap();
    let streams = c.recv_until(|m| if let Message::SessionStarted { streams, .. } = m { Some(streams.clone()) } else { None }).await.unwrap();
    assert_eq!(streams, vec![StreamKind::Screen, StreamKind::Mic, StreamKind::Talk]);
    let t = helper.next_text_matching("capture.start").await;
    assert!(t.contains(r#""session_id":"s1""#) && t.contains(r#""screen":true"#) && t.contains(r#""camera":false"#));
    let status = agent::admin_request(&l.admin, "status", None).await.unwrap().data.unwrap();
    assert_eq!(status["session"], "s1");

    // 6. Marks reach the helper, in order, unchanged. An out-of-range mark never does.
    let marks = vec![
        Message::MarkBegin { id: "m1".into(), tool: Tool::Pen, color: "#FF3B30".into(), points: vec![Point { x: 0.1, y: 0.2 }] },
        Message::MarkPoints { id: "m1".into(), points: vec![Point { x: 0.2, y: 0.3 }, Point { x: 0.3, y: 0.4 }] },
        Message::MarkEnd { id: "m1".into() },
        Message::MarkErase { id: "m1".into() },
        Message::MarkClear {},
    ];
    c.send(&Message::MarkPoints { id: "bad".into(), points: vec![Point { x: 1.5, y: 0.0 }] }).await.unwrap();
    let code = c.recv_until(|m| if let Message::Error { code, .. } = m { Some(code.clone()) } else { None }).await.unwrap();
    assert_eq!(code, "invalid");
    for m in &marks {
        c.send(m).await.unwrap();
    }
    for want in &marks {
        let t = helper.next_text_matching("\"forward\"").await;
        let v = serde_json::from_str::<serde_json::Value>(&t).unwrap();
        assert_eq!(v["message"], serde_json::to_value(want).unwrap());
    }

    // 7. Talk on/off and take control go to the helper too; its answers come back.
    c.send(&Message::TalkOn {}).await.unwrap();
    helper.next_text_matching("talk.on").await;
    c.send(&Message::ControlStart { control_id: "c1".into() }).await.unwrap();
    helper.next_text_matching("control.start").await;
    helper.send(Frame::Text(FromHelper::Relay { message: Message::ControlStarted { control_id: "c1".into() } }.to_json())).await;
    c.recv_until(|m| matches!(m, Message::ControlStarted { .. }).then_some(())).await.unwrap();
    c.send(&Message::ControlClick { x: 0.5, y: 0.25, button: MouseButton::Left, action: ButtonAction::Click, modifiers: vec![] }).await.unwrap();
    let t = helper.next_text_matching("control.click").await;
    assert!(t.contains("0.25"));
    c.send(&Message::ControlEnd { control_id: Some("c1".into()) }).await.unwrap();
    helper.next_text_matching("control.end").await;

    // A tester click on the device comes back stamped on the agent clock.
    helper.send(Frame::Text(FromHelper::Relay { message: Message::InputEvent { t: 1234, kind: InputKind::Click, x: Some(0.4), y: Some(0.6), button: Some(MouseButton::Left), key: None, down: None, modifiers: vec![] } }.to_json())).await;
    let t = c.recv_until(|m| if let Message::InputEvent { t, .. } = m { Some(*t) } else { None }).await.unwrap();
    assert_eq!(t, 1234);
    // Pointer moves come back too (they feed the pointer heatmap), and so does the gaze calibration answer; the host's
    // `gaze.calibrate` goes to the helper unchanged, and a host cannot send the helper's answer.
    helper.send(Frame::Text(FromHelper::Relay { message: Message::InputEvent { t: 1300, kind: InputKind::Move, x: Some(0.1), y: Some(0.9), button: None, key: None, down: None, modifiers: vec![] } }.to_json())).await;
    let t = c.recv_until(|m| if let Message::InputEvent { t, kind: InputKind::Move, .. } = m { Some(*t) } else { None }).await.unwrap();
    assert_eq!(t, 1300);
    let calibrate = Message::GazeCalibrate { calibration_id: "g1".into(), points: vec![Point { x: 0.1, y: 0.1 }, Point { x: 0.9, y: 0.9 }], dwell_ms: 1500 };
    c.send(&calibrate).await.unwrap();
    let t = helper.next_text_matching("gaze.calibrate").await;
    assert_eq!(serde_json::from_str::<serde_json::Value>(&t).unwrap()["message"], serde_json::to_value(&calibrate).unwrap());
    let answer = Message::GazeCalibrated { calibration_id: "g1".into(), dots: vec![GazeDot { x: 0.1, y: 0.1, start: 10, end: 20 }], completed: false };
    helper.send(Frame::Text(FromHelper::Relay { message: answer.clone() }.to_json())).await;
    let got = c.recv_until(|m| matches!(m, Message::GazeCalibrated { .. }).then(|| m.clone())).await.unwrap();
    assert_eq!(got, answer);
    c.send(&answer).await.unwrap();
    let code = c.recv_until(|m| if let Message::Error { code, .. } = m { Some(code.clone()) } else { None }).await.unwrap();
    assert_eq!(code, "unknown_type");

    // 8. Media: the screen stream gets the latest config first, then WifiCamWire frames byte for byte.
    let mut screen = Connection::connect(l.addr, &h, Some(&agent_peer.fingerprint), StreamKind::Screen, Some("s1")).await.unwrap();
    helper.next_text_matching("keyframe").await; // the agent asks for a key frame when a picture stream opens
    let avcc = media::build_avcc(&[vec![0x67, 0x64, 0x00, 0x1F, 0xAC]], &[vec![0x68, 0xEE, 0x3C, 0x80]], 4).unwrap();
    helper.send(Frame::Text(FromHelper::StreamText { stream: StreamKind::Screen, text: MediaText::config("avc1.64001f", 1920, 1080, &avcc) }.to_json())).await;
    let wire = encode_frame(FrameKind::H264Key, 5_000_000, &[0, 0, 0, 2, 0x65, 0x88]);
    helper.send(Frame::Binary(helper_ipc::encode_media(MediaStream::Screen, &wire))).await;
    match screen.recv_frame().await.unwrap().unwrap() {
        Frame::Text(t) => assert!(matches!(MediaText::from_json(&t), Some(MediaText::Config { width: 1920, .. }))),
        other => panic!("{other:?}"),
    }
    match screen.recv_frame().await.unwrap().unwrap() {
        Frame::Binary(b) => {
            assert_eq!(b, wire, "frame is relayed byte for byte");
            let hd = media::parse_header(&b).unwrap();
            assert_eq!((hd.kind, hd.timestamp_us), (FrameKind::H264Key, 5_000_000));
        }
        other => panic!("{other:?}"),
    }
    // A host that asks for a key frame gets one requested from the helper.
    screen.send_frame(&Frame::Text(r#"{"type":"keyframe"}"#.into())).await.unwrap();
    helper.next_text_matching("keyframe").await;

    // Talk-back: host Opus blocks reach the helper tagged as the talk stream.
    let mut talk = Connection::connect(l.addr, &h, Some(&agent_peer.fingerprint), StreamKind::Talk, Some("s1")).await.unwrap();
    let opus = encode_frame(FrameKind::Opus, 77, &[1, 2, 3, 4]);
    talk.send_frame(&Frame::Binary(opus.clone())).await.unwrap();
    loop {
        if let Frame::Binary(b) = helper.next().await {
            let (s, f) = helper_ipc::decode_media(&b).unwrap();
            assert_eq!(s, MediaStream::Talk);
            assert_eq!(f, &opus[..]);
            break;
        }
    }

    // A media stream for some other session is refused.
    let mut wrong = Connection::connect(l.addr, &h, Some(&agent_peer.fingerprint), StreamKind::Camera, Some("other")).await.unwrap();
    assert!(matches!(wrong.recv().await.unwrap(), Some(Message::Error { fatal: true, .. })));

    // 9. Stopping the session says so and closes the media streams.
    c.send(&Message::SessionStop { session_id: "s1".into() }).await.unwrap();
    let reason = c.recv_until(|m| if let Message::SessionStopped { reason, .. } = m { Some(*reason) } else { None }).await.unwrap();
    assert_eq!(reason, EndReason::HostStopped);
    helper.next_text_matching("capture.stop").await;
    assert!(screen.recv_frame().await.unwrap().is_none(), "media streams close with the session");
    let status = agent::admin_request(&l.admin, "status", None).await.unwrap().data.unwrap();
    assert!(status["session"].is_null());

    l.agent.shutdown().await;
}

#[tokio::test]
async fn three_wrong_codes_close_the_window() {
    let l = lab().await;
    let h = host("Guesser");
    let offer = l.agent.open_pairing();
    let wrong = if offer.code == "000000" { "000001" } else { "000000" };
    let mut seen = vec![];
    for _ in 0..3 {
        match client::pair(l.addr, &h, wrong).await {
            Err(PairError::Refused { reason, tries_left }) => seen.push((reason, tries_left)),
            other => panic!("{other:?}"),
        }
    }
    assert_eq!(seen, vec![("wrong_code".to_string(), 2), ("wrong_code".to_string(), 1), ("window_closed".to_string(), 0)]);
    assert!(!l.agent.is_pairing_open());
    // Even the right code is useless now.
    assert!(client::pair(l.addr, &h, &offer.code).await.is_err());
    assert!(l.agent.paired_hosts().is_empty());
    l.agent.shutdown().await;
}

#[tokio::test]
async fn an_unpaired_host_gets_nothing_even_while_a_window_is_open() {
    let l = lab().await;
    let h = host("Stranger");
    l.agent.open_pairing();
    // The handshake is allowed during pairing, but only the pair stream is served.
    let mut c = Connection::connect(l.addr, &h, None, StreamKind::Control, None).await.unwrap();
    match c.recv().await.unwrap() {
        Some(Message::Error { code, fatal, .. }) => assert_eq!((code.as_str(), fatal), ("not_paired", true)),
        other => panic!("{other:?}"),
    }
    l.agent.shutdown().await;
}

#[tokio::test]
async fn a_host_pinned_to_the_wrong_agent_certificate_does_not_connect() {
    let l = lab().await;
    let h = host("Careful");
    pair_host(&l, &h).await;
    let bogus = "0".repeat(64);
    assert!(Connection::connect(l.addr, &h, Some(&bogus), StreamKind::Control, None).await.is_err());
    l.agent.shutdown().await;
}

#[tokio::test]
async fn unpairing_cuts_the_live_connection_and_the_key_stops_working() {
    let l = lab().await;
    let h = host("Room B");
    let peer = pair_host(&l, &h).await;
    let mut c = control(&l, &h, &peer.fingerprint).await;
    assert!(matches!(c.recv().await.unwrap(), Some(Message::Hello { .. })));

    let r = agent::admin_request(&l.admin, "unpair", Some("Room B")).await.unwrap();
    assert!(r.ok);
    let code = c.recv_until(|m| if let Message::Error { code, .. } = m { Some(code.clone()) } else { None }).await.unwrap();
    assert_eq!(code, "unpaired");
    assert!(c.recv().await.unwrap().is_none(), "connection closed");

    // The key no longer opens anything: the agent answers "not paired" and hangs up.
    let mut again = Connection::connect(l.addr, &h, Some(&peer.fingerprint), StreamKind::Control, None).await.unwrap();
    assert!(matches!(again.recv().await.unwrap(), Some(Message::Error { fatal: true, .. })));
    assert!(!agent::admin_request(&l.admin, "unpair", Some("Room B")).await.unwrap().ok);
    l.agent.shutdown().await;
}

#[tokio::test]
async fn only_one_host_controls_a_device_and_a_session_needs_a_helper() {
    let l = lab().await;
    let (a, b) = (host("A"), host("B"));
    let pa = pair_host(&l, &a).await;
    let _pb = pair_host(&l, &b).await;
    let mut ca = control(&l, &a, &pa.fingerprint).await;
    assert!(matches!(ca.recv().await.unwrap(), Some(Message::Hello { .. })));

    let mut cb = control(&l, &b, &pa.fingerprint).await;
    match cb.recv().await.unwrap() {
        Some(Message::Error { code, .. }) => assert_eq!(code, "busy"),
        other => panic!("{other:?}"),
    }

    // No helper yet: a session cannot start.
    ca.send(&Message::SessionStart { session_id: "s".into(), screen: true, camera: false, mic: true, fps: None, max_dimension: None, preview: false, sound: false }).await.unwrap();
    let code = ca.recv_until(|m| if let Message::Error { code, .. } = m { Some(code.clone()) } else { None }).await.unwrap();
    assert_eq!(code, "helper_unavailable");
    // Marks outside a session are refused too.
    ca.send(&Message::MarkClear {}).await.unwrap();
    let code = ca.recv_until(|m| if let Message::Error { code, .. } = m { Some(code.clone()) } else { None }).await.unwrap();
    assert_eq!(code, "no_session");
    l.agent.shutdown().await;
}

#[tokio::test]
async fn a_host_that_goes_silent_is_dropped_as_a_lost_link() {
    let dir = tempfile::tempdir().unwrap();
    let mut cfg = AgentConfig::loopback(StateDir::new(dir.path()));
    cfg.link_silence_limit = Duration::from_millis(400);
    let admin = cfg.admin_socket.clone();
    let agent = agent::start(cfg).await.unwrap();
    let l = Lab { _dir: dir, addr: agent.local_addr, admin, helper_sock: Default::default(), state: StateDir::new("/unused"), agent };
    let h = host("Quiet");
    let peer = pair_host(&l, &h).await;
    let mut c = control(&l, &h, &peer.fingerprint).await;
    assert!(matches!(c.recv().await.unwrap(), Some(Message::Hello { .. })));
    // Say nothing. The agent gives up, says why, and no longer counts a host as connected.
    let code = c.recv_until(|m| if let Message::Error { code, fatal: true, .. } = m { Some(code.clone()) } else { None }).await.unwrap();
    assert_eq!(code, "silent");
    let mut connected = true;
    for _ in 0..20 {
        let status = agent::admin_request(&l.admin, "status", None).await.unwrap().data.unwrap();
        connected = status["host_connected"].as_bool().unwrap();
        if !connected {
            break;
        }
        tokio::time::sleep(Duration::from_millis(50)).await;
    }
    assert!(!connected);
    l.agent.shutdown().await;
}

// ---- pair.request: the code appears on the tester's screen ----

/// The pairing code the agent told the fake helper to draw.
async fn shown_code(helper: &mut FakeHelper) -> (String, String) {
    let t = helper.next_text_matching("pairing.show").await;
    let v: serde_json::Value = serde_json::from_str(&t).unwrap();
    assert!(v["expires_at"].as_u64().unwrap() > 0);
    (v["code"].as_str().unwrap().to_string(), v["host_name"].as_str().unwrap().to_string())
}

#[tokio::test]
async fn a_host_asks_for_a_code_it_is_drawn_on_the_screen_and_the_host_pairs_with_it() {
    let l = lab().await;
    let mut helper = FakeHelper::connect(&l).await;
    let h = host("Control room A");

    let expires = client::request_pairing(l.addr, &h).await.expect("request accepted");
    assert_eq!(expires, 300);
    let (code, name) = shown_code(&mut helper).await;
    assert_eq!(name, "Control room A");
    assert_eq!(code.len(), 6);
    assert!(l.agent.is_pairing_open());

    // A wrong code costs a try and the card hears of it; the right one pairs, closes the window and tells the card.
    let wrong = if code == "000000" { "000001" } else { "000000" };
    match client::pair(l.addr, &h, wrong).await {
        Err(PairError::Refused { reason, tries_left }) => assert_eq!((reason.as_str(), tries_left), ("wrong_code", 2)),
        other => panic!("{other:?}"),
    }
    let t = helper.next_text_matching("pairing.update").await;
    assert_eq!(t, r#"{"type":"pairing.update","state":"wrong_code","tries_left":2}"#);
    let peer = client::pair(l.addr, &h, &code).await.expect("the code on the screen pairs");
    assert_eq!(peer.fingerprint, l.agent.fingerprint);
    let t = helper.next_text_matching("pairing.update").await;
    assert_eq!(t, r#"{"type":"pairing.update","state":"paired"}"#);
    assert!(!l.agent.is_pairing_open());
    assert!(TrustStore::load(&l.state.trust_file()).unwrap().contains(&h.identity.fingerprint));
    l.agent.shutdown().await;
}

#[tokio::test]
async fn without_a_helper_there_is_no_display_and_no_window() {
    let l = lab().await;
    let h = host("Control room A");
    match client::request_pairing(l.addr, &h).await {
        Err(PairError::Refused { reason, .. }) => assert_eq!(reason, "no_display"),
        other => panic!("{other:?}"),
    }
    assert!(!l.agent.is_pairing_open());
    l.agent.shutdown().await;
}

#[tokio::test]
async fn cancel_closes_the_window_and_hides_the_code_but_only_for_the_host_that_asked() {
    let l = lab().await;
    let mut helper = FakeHelper::connect(&l).await;
    let (a, b) = (host("A"), host("B"));
    client::request_pairing(l.addr, &a).await.unwrap();
    shown_code(&mut helper).await;

    // Another host can neither cancel it, nor ask for its own code, nor guess at this one (no try is spent).
    client::cancel_pairing(l.addr, &b).await.unwrap();
    assert!(l.agent.is_pairing_open());
    match client::request_pairing(l.addr, &b).await {
        Err(PairError::Refused { reason, .. }) => assert_eq!(reason, "busy"),
        other => panic!("{other:?}"),
    }
    match client::pair(l.addr, &b, "000000").await {
        Err(PairError::Refused { reason, tries_left }) => assert_eq!((reason.as_str(), tries_left), ("busy", 0)),
        other => panic!("{other:?}"),
    }

    client::cancel_pairing(l.addr, &a).await.unwrap();
    let t = helper.next_text_matching("pairing.update").await;
    assert_eq!(t, r#"{"type":"pairing.update","state":"closed"}"#);
    assert!(!l.agent.is_pairing_open());
    // The ten second cooldown after a window closes.
    match client::request_pairing(l.addr, &a).await {
        Err(PairError::Refused { reason, .. }) => assert_eq!(reason, "rate_limited"),
        other => panic!("{other:?}"),
    }
    l.agent.shutdown().await;
}

#[tokio::test]
async fn requests_from_one_address_are_limited_to_five_a_minute() {
    let l = lab().await;
    let mut helper = FakeHelper::connect(&l).await;
    let h = host("Eager");
    client::request_pairing(l.addr, &h).await.unwrap();
    shown_code(&mut helper).await;
    // The same host asking again gets a fresh code (and counts); other hosts get "busy"; the sixth request is limited.
    let other = host("Other");
    for _ in 0..4 {
        match client::request_pairing(l.addr, &other).await {
            Err(PairError::Refused { reason, .. }) => assert_eq!(reason, "busy"),
            x => panic!("{x:?}"),
        }
    }
    match client::request_pairing(l.addr, &other).await {
        Err(PairError::Refused { reason, .. }) => assert_eq!(reason, "rate_limited"),
        x => panic!("{x:?}"),
    }
    l.agent.shutdown().await;
}

#[tokio::test]
async fn while_grlab_pair_is_showing_a_code_a_request_says_to_type_that_one() {
    let l = lab().await;
    let _helper = FakeHelper::connect(&l).await;
    l.agent.open_pairing();
    match client::request_pairing(l.addr, &host("A")).await {
        Err(PairError::Refused { reason, .. }) => assert_eq!(reason, "no_display"),
        other => panic!("{other:?}"),
    }
    l.agent.shutdown().await;
}

#[tokio::test]
async fn the_card_hears_each_wrong_code_and_the_third_closes_it() {
    let l = lab().await;
    let mut helper = FakeHelper::connect(&l).await;
    let h = host("Guesser");
    client::request_pairing(l.addr, &h).await.unwrap();
    let (code, _) = shown_code(&mut helper).await;
    let wrong = if code == "000000" { "000001" } else { "000000" };
    for left in [2, 1] {
        assert!(client::pair(l.addr, &h, wrong).await.is_err());
        let t = helper.next_text_matching("pairing.update").await;
        assert_eq!(t, format!(r#"{{"type":"pairing.update","state":"wrong_code","tries_left":{left}}}"#));
    }
    assert!(client::pair(l.addr, &h, wrong).await.is_err());
    let t = helper.next_text_matching("pairing.update").await;
    assert_eq!(t, r#"{"type":"pairing.update","state":"closed"}"#, "the third wrong try closes the window: no wrong_code update");
    assert!(!l.agent.is_pairing_open());
    l.agent.shutdown().await;
}

#[tokio::test]
async fn identify_reaches_the_helper_with_the_device_name_and_needs_no_session() {
    let l = lab().await;
    let h = host("Control room A");
    let peer = pair_host(&l, &h).await;
    let mut c = control(&l, &h, &peer.fingerprint).await;
    assert!(matches!(c.recv().await.unwrap(), Some(Message::Hello { .. })));

    // No helper: the host is told, nothing is queued.
    c.send(&Message::Identify { tester_label: "Tester 2".into() }).await.unwrap();
    let code = c.recv_until(|m| if let Message::Error { code, .. } = m { Some(code.clone()) } else { None }).await.unwrap();
    assert_eq!(code, "helper_unavailable");

    let mut helper = FakeHelper::connect(&l).await;
    c.send(&Message::Identify { tester_label: "Tester\n 2".into() }).await.unwrap();
    let t = helper.next_text_matching("identify").await;
    let v: serde_json::Value = serde_json::from_str(&t).unwrap();
    assert_eq!(v["type"], "identify");
    assert_eq!(v["device_name"], serde_json::Value::String(l.agent.device_name.clone()));
    assert_eq!(v["tester_label"], "Tester 2", "control characters never reach the screen");
    l.agent.shutdown().await;
}

#[tokio::test]
async fn gaze_skipped_comes_back_from_the_helper_to_the_host() {
    let l = lab().await;
    let mut helper = FakeHelper::connect(&l).await;
    let h = host("Control room A");
    let peer = pair_host(&l, &h).await;
    let mut c = control(&l, &h, &peer.fingerprint).await;
    assert!(matches!(c.recv().await.unwrap(), Some(Message::Hello { .. })));
    let skipped = Message::GazeSkipped { calibration_id: "g1".into() };
    helper.send(Frame::Text(FromHelper::Relay { message: skipped.clone() }.to_json())).await;
    let got = c.recv_until(|m| matches!(m, Message::GazeSkipped { .. }).then(|| m.clone())).await.unwrap();
    assert_eq!(got, skipped);
    // A host cannot send the helper's message.
    c.send(&skipped).await.unwrap();
    let code = c.recv_until(|m| if let Message::Error { code, .. } = m { Some(code.clone()) } else { None }).await.unwrap();
    assert_eq!(code, "unknown_type");
    l.agent.shutdown().await;
}

#[tokio::test]
async fn the_set_up_window_hears_the_name_and_pairing_and_reports_permissions_to_the_host() {
    let l = lab().await;
    let mut helper = FakeHelper::connect(&l).await;
    let first = helper.next_text_matching("device.state").await;
    assert!(first.contains(r#""paired":false"#), "{first}");

    let h = host("A");
    let peer = pair_host(&l, &h).await;
    let paired = helper.next_text_matching("device.state").await;
    assert!(paired.contains(r#""paired":true"#), "{paired}");

    helper.send(Frame::Text(FromHelper::Rename { name: "Grace's Mac".into() }.to_json())).await;
    let renamed = helper.next_text_matching("device.state").await;
    assert!(renamed.contains("Grace's Mac"), "{renamed}");

    let none = Permissions { screen: false, camera: false, mic: false, accessibility: false, input: false };
    helper.send(Frame::Text(FromHelper::Permissions(none).to_json())).await;

    let mut c = control(&l, &h, &peer.fingerprint).await;
    match c.recv().await.unwrap() {
        Some(Message::Hello { name, permissions, .. }) => {
            assert_eq!(name, "Grace's Mac");
            assert_eq!(permissions, Some(none));
        }
        other => panic!("{other:?}"),
    }
    c.send(&Message::SetupShow {}).await.unwrap();
    helper.next_text_matching("setup.show").await;

    // A change reaches a connected host.
    let all = Permissions { screen: true, camera: true, mic: true, accessibility: true, input: true };
    helper.send(Frame::Text(FromHelper::Permissions(all).to_json())).await;
    let got = c.recv_until(|m| if let Message::Status { permissions, .. } = m { (*permissions == Some(all)).then_some(()) } else { None }).await;
    assert!(got.is_ok());

    // Never during a session.
    c.send(&Message::SessionStart { session_id: "s1".into(), screen: true, camera: false, mic: false, fps: None, max_dimension: None, preview: false, sound: false }).await.unwrap();
    c.send(&Message::SetupShow {}).await.unwrap();
    let code = c.recv_until(|m| if let Message::Error { code, .. } = m { Some(code.clone()) } else { None }).await.unwrap();
    assert_eq!(code, "session_active");
    let reply = agent::admin_request(&l.admin, "setup.show", None).await.unwrap();
    assert!(!reply.ok);
}

#[tokio::test]
async fn volume_and_brightness_need_no_session_and_a_later_host_still_learns_the_levels() {
    let l = lab().await;
    let h = host("Control room A");
    let peer = pair_host(&l, &h).await;
    let mut helper = FakeHelper::connect(&l).await;
    let levels = Message::DeviceLevels { volume: Some(0.5), muted: Some(false), brightness: None, bluetooth: None };
    helper.send(Frame::Text(FromHelper::Relay { message: levels.clone() }.to_json())).await;
    tokio::time::sleep(Duration::from_millis(100)).await;

    // Said before the host connected: it comes right after hello.
    let mut c = control(&l, &h, &peer.fingerprint).await;
    assert!(matches!(c.recv().await.unwrap(), Some(Message::Hello { .. })));
    assert_eq!(c.recv().await.unwrap(), Some(levels.clone()));

    // A change reaches the connected host.
    let louder = Message::DeviceLevels { volume: Some(0.75), muted: Some(true), brightness: Some(0.25), bluetooth: Some(true) };
    helper.send(Frame::Text(FromHelper::Relay { message: louder.clone() }.to_json())).await;
    c.recv_until(|m| (*m == louder).then_some(())).await.unwrap();

    // Sets go to the helper with no session; out of range never does.
    for bad in [Message::DeviceSetVolume { level: 1.5, muted: false }, Message::DeviceSetBrightness { level: -0.1 }] {
        c.send(&bad).await.unwrap();
        let code = c.recv_until(|m| if let Message::Error { code, .. } = m { Some(code.clone()) } else { None }).await.unwrap();
        assert_eq!(code, "invalid");
    }
    for set in [Message::DeviceSetVolume { level: 0.2, muted: false }, Message::DeviceSetBrightness { level: 0.9 }, Message::DeviceSetBluetooth { on: false }] {
        c.send(&set).await.unwrap();
        let t = helper.next_text_matching("\"forward\"").await;
        assert_eq!(serde_json::from_str::<serde_json::Value>(&t).unwrap()["message"], serde_json::to_value(&set).unwrap());
    }
    // A host cannot send the helper's message.
    c.send(&louder).await.unwrap();
    let code = c.recv_until(|m| if let Message::Error { code, .. } = m { Some(code.clone()) } else { None }).await.unwrap();
    assert_eq!(code, "unknown_type");

    // Repeated after session.started.
    c.send(&Message::SessionStart { session_id: "s1".into(), screen: true, camera: false, mic: false, fps: None, max_dimension: None, preview: false, sound: false }).await.unwrap();
    c.recv_until(|m| matches!(m, Message::SessionStarted { .. }).then_some(())).await.unwrap();
    c.recv_until(|m| (*m == louder).then_some(())).await.unwrap();

    // The helper goes: the host is told there are no levels, and a set is refused.
    drop(helper);
    let none = Message::DeviceLevels { volume: None, muted: None, brightness: None, bluetooth: None };
    c.recv_until(|m| (*m == none).then_some(())).await.unwrap();
    c.send(&Message::DeviceSetBrightness { level: 0.5 }).await.unwrap();
    let code = c.recv_until(|m| if let Message::Error { code, .. } = m { Some(code.clone()) } else { None }).await.unwrap();
    assert_eq!(code, "helper_unavailable");
    l.agent.shutdown().await;
}

#[tokio::test]
async fn after_a_session_stops_and_the_link_drops_the_same_host_connects_and_starts_again() {
    let l = lab().await;
    let h = host("Control room A");
    let peer = pair_host(&l, &h).await;
    let mut helper = FakeHelper::connect(&l).await;
    for (round, id) in ["s1", "s2", "s3"].into_iter().enumerate() {
        let mut c = control(&l, &h, &peer.fingerprint).await;
        assert!(matches!(c.recv().await.unwrap(), Some(Message::Hello { session_id: None, .. })), "round {round}");
        c.send(&Message::SessionStart { session_id: id.into(), screen: true, camera: false, mic: false, fps: None, max_dimension: None, preview: false, sound: false }).await.unwrap();
        c.recv_until(|m| matches!(m, Message::SessionStarted { .. }).then_some(())).await.unwrap();
        c.send(&Message::SessionStop { session_id: id.into() }).await.unwrap();
        c.recv_until(|m| matches!(m, Message::SessionStopped { .. }).then_some(())).await.unwrap();
        helper.next_text_matching("capture.stop").await;
        // Round 0 closes cleanly; later ones leave the old connection open, as a half-open link would.
        if round > 0 {
            std::mem::forget(c);
        }
    }
    l.agent.shutdown().await;
}

// ---- machine controls (PROTOCOL.md 6.14 to 6.17) ----

fn command(id: &str, name: &str) -> CommandRequest {
    CommandRequest { request_id: id.into(), name: name.into(), ..Default::default() }
}

async fn send_command(c: &mut Connection, r: CommandRequest) {
    c.send(&Message::Command(Box::new(r))).await.unwrap();
}

async fn outcome(c: &mut Connection, id: &str) -> CommandOutcome {
    c.recv_until(|m| match m {
        Message::CommandResult(o) if o.request_id == id => Some((**o).clone()),
        _ => None,
    })
    .await
    .unwrap()
}

#[tokio::test]
async fn commands_are_checked_forwarded_and_answered() {
    let l = lab().await;
    let mut helper = FakeHelper::connect(&l).await;
    let h = host("Control room A");
    let peer = pair_host(&l, &h).await;
    let mut c = control(&l, &h, &peer.fingerprint).await;
    assert!(matches!(c.recv().await.unwrap(), Some(Message::Hello { .. })));

    // Nothing is offered until the helper says what it can do; unknown names it claims are dropped.
    send_command(&mut c, command("0", "power.lock")).await;
    assert_eq!(outcome(&mut c, "0").await.code.as_deref(), Some("unsupported"));
    let claims = ["power.lock", "power.log_out", "power.restart", "apps.list", "clipboard.get", "rm.rf"].map(String::from).to_vec();
    helper.send(Frame::Text(FromHelper::Controls { controls: claims }.to_json())).await;
    let caps = c.recv_until(|m| match m {
        Message::Status { capabilities, .. } if !capabilities.is_empty() => Some(capabilities.clone()),
        _ => None,
    })
    .await
    .unwrap();
    assert_eq!(caps, ["apps.list", "clipboard.get", "power.lock", "power.log_out", "recording.state"], "no rm.rf, and restart is the service's own");

    send_command(&mut c, command("1", "power.lock")).await;
    let forwarded = helper.next_text_matching("power.lock").await;
    assert!(forwarded.contains(r#""type":"forward""#) && forwarded.contains(r#""request_id":"1""#), "{forwarded}");
    let done = Message::CommandResult(Box::new(CommandOutcome { request_id: "1".into(), name: "power.lock".into(), ok: true, ..Default::default() }));
    helper.send(Frame::Text(FromHelper::Relay { message: done }.to_json())).await;
    assert!(outcome(&mut c, "1").await.ok);

    for (id, request, code) in [
        ("2", command("2", "power.lock"), "rate_limited"),
        ("3", command("3", "power.log_out"), "confirm_required"),
        ("4", command("4", "clipboard.get"), "no_session"),
        ("5", command("5", "power.restart"), "confirm_required"),
        ("6", CommandRequest { confirm: Some("token-000001".into()), ..command("6", "power.restart") }, "unsupported"),
        ("7", command("7", "apps.open"), "invalid"),
        ("8", command("8", "no.such"), "unsupported"),
    ] {
        send_command(&mut c, request).await;
        assert_eq!(outcome(&mut c, id).await.code.as_deref(), Some(code), "{id}");
    }

    // A confirmation acts once.
    let confirmed = CommandRequest { confirm: Some("token-000002".into()), ..command("9", "power.log_out") };
    send_command(&mut c, confirmed.clone()).await;
    helper.next_text_matching("power.log_out").await;
    tokio::time::sleep(Duration::from_millis(3100)).await;
    send_command(&mut c, CommandRequest { request_id: "10".into(), ..confirmed }).await;
    assert_eq!(outcome(&mut c, "10").await.code.as_deref(), Some("confirm_reused"));
    l.agent.shutdown().await;
}

#[tokio::test]
async fn power_commands_run_through_the_runner_only_when_confirmed() {
    let runner = RecordingRunner::default();
    let ran = runner.log.clone();
    let l = lab_with(Some(PowerRunner::new(runner))).await;
    let h = host("Control room A");
    let peer = pair_host(&l, &h).await;
    let mut c = control(&l, &h, &peer.fingerprint).await;
    match c.recv().await.unwrap() {
        Some(Message::Hello { capabilities, .. }) => assert_eq!(capabilities, ["power.display_wake", "power.restart", "power.shutdown", "power.sleep"], "no helper needed"),
        other => panic!("{other:?}"),
    }
    send_command(&mut c, command("1", "power.shutdown")).await;
    assert_eq!(outcome(&mut c, "1").await.code.as_deref(), Some("confirm_required"));
    assert!(ran.lock().unwrap().is_empty());
    send_command(&mut c, CommandRequest { confirm: Some("token-abcdef".into()), ..command("2", "power.restart") }).await;
    assert!(outcome(&mut c, "2").await.ok);
    send_command(&mut c, command("3", "power.sleep")).await;
    assert!(outcome(&mut c, "3").await.ok);
    let lines: Vec<String> = ran.lock().unwrap().iter().map(|c| c.display()).collect();
    #[cfg(unix)]
    assert_eq!(lines, ["/sbin/shutdown -r now", "/usr/bin/pmset sleepnow"]);
    #[cfg(windows)]
    assert!(lines.len() == 2 && lines[0].ends_with("shutdown.exe /r /t 0") && lines[1].contains("SetSuspendState"), "{lines:?}");
    l.agent.shutdown().await;
}

#[tokio::test]
async fn device_info_carries_what_the_service_knows_and_a_second_host_is_told_who_holds_the_device() {
    let l = lab().await;
    let mut helper = FakeHelper::connect(&l).await;
    let a = host("Control room A");
    let peer_a = pair_host(&l, &a).await;
    let mut c = control(&l, &a, &peer_a.fingerprint).await;
    assert!(matches!(c.recv().await.unwrap(), Some(Message::Hello { .. })));
    let info = Message::DeviceInfo(Box::new(SystemInfo { battery_percent: Some(55), mac: Some("forged".into()), ..Default::default() }));
    helper.send(Frame::Text(FromHelper::Relay { message: info }.to_json())).await;
    let got = c.recv_until(|m| match m {
        Message::DeviceInfo(i) if i.battery_percent == Some(55) => Some((**i).clone()),
        _ => None,
    })
    .await
    .unwrap();
    assert_eq!(got.controller.as_deref(), Some("Control room A"));
    assert_eq!(got.control_active, Some(false));
    assert_eq!(got.at_login_window, Some(false), "a helper is connected, so someone is logged in");

    helper.send(Frame::Text(FromHelper::Relay { message: Message::ControlStarted { control_id: "c".into() } }.to_json())).await;
    c.recv_until(|m| matches!(m, Message::DeviceInfo(i) if i.control_active == Some(true)).then_some(())).await.unwrap();

    let b = host("Control room B");
    let peer_b = pair_host(&l, &b).await;
    let mut other = control(&l, &b, &peer_b.fingerprint).await;
    match other.recv().await.unwrap() {
        Some(Message::Error { code, holder, .. }) => assert_eq!((code.as_str(), holder.as_deref()), ("busy", Some("Control room A"))),
        m => panic!("{m:?}"),
    }

    // The host leaves with no session: the helper lets go of what it held.
    drop(c);
    helper.next_text_matching("host.gone").await;
    l.agent.shutdown().await;
}

// ---- preview (PROTOCOL.md 6.3) ----

fn start(id: &str, preview: bool) -> Message {
    Message::SessionStart { session_id: id.into(), screen: true, camera: true, mic: true, fps: Some(30), max_dimension: Some(1920), preview, sound: false }
}

async fn error_code(c: &mut Connection) -> String {
    c.recv_until(|m| if let Message::Error { code, .. } = m { Some(code.clone()) } else { None }).await.unwrap()
}

#[tokio::test]
async fn a_preview_is_screen_only_logs_nothing_and_gives_way_to_a_real_session() {
    let l = lab().await;
    let mut helper = FakeHelper::connect(&l).await;
    let h = host("Control room A");
    let peer = pair_host(&l, &h).await;
    let mut c = control(&l, &h, &peer.fingerprint).await;
    assert!(matches!(c.recv().await.unwrap(), Some(Message::Hello { .. })));

    // A helper that does not know previews is never asked for one (it would log input).
    c.send(&start("p0", true)).await.unwrap();
    assert_eq!(error_code(&mut c).await, "unsupported");
    helper.send(Frame::Text(FromHelper::Controls { controls: vec!["preview".into(), "clipboard.get".into()] }.to_json())).await;
    c.recv_until(|m| matches!(m, Message::Status { capabilities, .. } if capabilities.iter().any(|x| x == "preview")).then_some(())).await.unwrap();

    c.send(&start("p1", true)).await.unwrap();
    let streams = c.recv_until(|m| if let Message::SessionStarted { streams, .. } = m { Some(streams.clone()) } else { None }).await.unwrap();
    assert_eq!(streams, [StreamKind::Screen, StreamKind::Talk], "asked for camera and mic, got neither");
    let capture: serde_json::Value = serde_json::from_str(&helper.next_text_matching("capture.start").await).unwrap();
    assert_eq!((&capture["preview"], &capture["camera"], &capture["mic"]), (&true.into(), &false.into(), &false.into()));
    assert_eq!((capture["fps"].as_u64(), capture["max_dimension"].as_u64()), (Some(5), Some(960)), "clamped");

    // Input from the helper never reaches the host, and nothing is drawn or controlled.
    let click = Message::InputEvent { t: 1, kind: InputKind::Click, x: Some(0.5), y: Some(0.5), button: Some(MouseButton::Left), key: None, down: None, modifiers: vec![] };
    helper.send(Frame::Text(FromHelper::Relay { message: click.clone() }.to_json())).await;
    helper.send(Frame::Text(FromHelper::Relay { message: Message::DeviceConnected { device: "screen".into(), detail: None, code: None } }.to_json())).await;
    let mut seen_input = false;
    c.recv_until(|m| {
        seen_input |= matches!(m, Message::InputEvent { .. });
        matches!(m, Message::DeviceConnected { device, .. } if device == "screen").then_some(())
    })
    .await
    .unwrap();
    assert!(!seen_input);
    for m in [Message::MarkClear {}, Message::ControlStart { control_id: "c".into() }] {
        c.send(&m).await.unwrap();
        assert_eq!(error_code(&mut c).await, "no_session", "{m:?}");
    }
    send_command(&mut c, command("1", "clipboard.get")).await;
    assert_eq!(outcome(&mut c, "1").await.code.as_deref(), Some("no_session"));

    // A real session replaces it, and the host hears the preview end first.
    c.send(&start("s1", false)).await.unwrap();
    let first = c.recv_until(|m| matches!(m, Message::SessionStopped { .. } | Message::SessionStarted { .. }).then(|| m.clone())).await.unwrap();
    assert_eq!(first, Message::SessionStopped { session_id: "p1".into(), reason: EndReason::Replaced });
    c.recv_until(|m| matches!(m, Message::SessionStarted { session_id, .. } if session_id == "s1").then_some(())).await.unwrap();
    helper.next_text_matching("capture.stop").await;
    let capture = helper.next_text_matching("capture.start").await;
    assert!(!capture.contains("preview"), "{capture}");

    // A preview never replaces a real session.
    c.send(&start("p2", true)).await.unwrap();
    assert_eq!(error_code(&mut c).await, "session_active");
    helper.send(Frame::Text(FromHelper::Relay { message: click.clone() }.to_json())).await;
    c.recv_until(|m| matches!(m, Message::InputEvent { .. }).then_some(())).await.unwrap();
    l.agent.shutdown().await;
}

#[tokio::test]
async fn a_helper_that_comes_back_captures_at_the_rate_and_size_the_host_asked_for() {
    let l = lab().await;
    let mut helper = FakeHelper::connect(&l).await;
    let h = host("Control room A");
    let peer = pair_host(&l, &h).await;
    let mut c = control(&l, &h, &peer.fingerprint).await;
    assert!(matches!(c.recv().await.unwrap(), Some(Message::Hello { .. })));
    c.send(&Message::SessionStart { session_id: "s1".into(), screen: true, camera: false, mic: false, fps: Some(12), max_dimension: Some(800), preview: false, sound: false }).await.unwrap();
    helper.next_text_matching("capture.start").await;

    let mut again = FakeHelper::connect(&l).await;
    let capture: serde_json::Value = serde_json::from_str(&again.next_text_matching("capture.start").await).unwrap();
    assert_eq!((capture["fps"].as_u64(), capture["max_dimension"].as_u64()), (Some(12), Some(800)));
    // Never two at once: the one it replaced is hung up on.
    helper.closed().await;
    l.agent.shutdown().await;
}

#[tokio::test]
async fn nobody_new_asks_to_pair_while_the_laptop_is_in_use_and_a_long_first_message_is_not_read() {
    let l = lab().await;
    let mut helper = FakeHelper::connect(&l).await;
    let h = host("Control room A");
    let peer = pair_host(&l, &h).await;
    let mut c = control(&l, &h, &peer.fingerprint).await;
    assert!(matches!(c.recv().await.unwrap(), Some(Message::Hello { .. })));
    c.send(&Message::SessionStart { session_id: "s1".into(), screen: true, camera: false, mic: false, fps: None, max_dimension: None, preview: false, sound: false }).await.unwrap();
    helper.next_text_matching("capture.start").await;
    let refused = client::request_pairing(l.addr, &host("stranger")).await;
    assert!(matches!(&refused, Err(PairError::Refused { reason, .. }) if reason == "busy"), "{refused:?}");

    let mut long = Connection::connect(l.addr, &host("stranger"), None, StreamKind::Pair, None).await.unwrap();
    let _ = long.send_frame(&Frame::Text("x".repeat(20_000))).await;
    let read = tokio::time::timeout(Duration::from_secs(5), long.recv_frame()).await.expect("closed at once");
    assert!(!matches!(read, Ok(Some(_))), "{read:?}");
    l.agent.shutdown().await;
}

#[tokio::test]
async fn a_preview_ends_as_soon_as_its_host_leaves() {
    let l = lab().await;
    let mut helper = FakeHelper::connect(&l).await;
    let h = host("Control room A");
    let peer = pair_host(&l, &h).await;
    let mut c = control(&l, &h, &peer.fingerprint).await;
    // Only once the agent has this link does the helper's news reach it.
    assert!(matches!(c.recv().await.unwrap(), Some(Message::Hello { .. })));
    helper.send(Frame::Text(FromHelper::Controls { controls: vec!["preview".into()] }.to_json())).await;
    c.recv_until(|m| matches!(m, Message::Status { capabilities, .. } if !capabilities.is_empty()).then_some(())).await.unwrap();
    c.send(&start("p1", true)).await.unwrap();
    helper.next_text_matching("capture.start").await;
    drop(c);
    helper.next_text_matching("capture.stop").await;
    helper.next_text_matching("host.gone").await;
    l.agent.shutdown().await;
}

// ---- the Mac's own sound (PROTOCOL.md 8, `system_audio`) ----

#[tokio::test]
async fn sound_is_its_own_stream_only_when_asked_of_a_helper_that_can() {
    let l = lab().await;
    let mut helper = FakeHelper::connect(&l).await;
    let h = host("Control room A");
    let peer = pair_host(&l, &h).await;
    let mut c = control(&l, &h, &peer.fingerprint).await;
    assert!(matches!(c.recv().await.unwrap(), Some(Message::Hello { .. })));
    let with_sound = |id: &str, preview: bool| Message::SessionStart { session_id: id.into(), screen: true, camera: false, mic: true, fps: None, max_dimension: None, preview, sound: true };
    let streams = |m: &Message| if let Message::SessionStarted { streams, .. } = m { Some(streams.clone()) } else { None };

    // A helper that does not list it is never asked: no stream is promised.
    c.send(&with_sound("s0", false)).await.unwrap();
    assert_eq!(c.recv_until(streams).await.unwrap(), [StreamKind::Screen, StreamKind::Mic, StreamKind::Talk]);
    assert!(!helper.next_text_matching("capture.start").await.contains("sound"));
    c.send(&Message::SessionStop { session_id: "s0".into() }).await.unwrap();
    helper.next_text_matching("capture.stop").await;

    helper.send(Frame::Text(FromHelper::Controls { controls: vec!["preview".into(), "system_audio".into()] }.to_json())).await;
    c.recv_until(|m| matches!(m, Message::Status { capabilities, .. } if capabilities.iter().any(|x| x == "system_audio")).then_some(())).await.unwrap();

    // Never in a preview.
    c.send(&with_sound("p1", true)).await.unwrap();
    assert_eq!(c.recv_until(streams).await.unwrap(), [StreamKind::Screen, StreamKind::Talk]);
    assert!(!helper.next_text_matching("capture.start").await.contains("sound"));

    c.send(&with_sound("s1", false)).await.unwrap();
    assert_eq!(c.recv_until(streams).await.unwrap(), [StreamKind::Screen, StreamKind::Mic, StreamKind::Sound, StreamKind::Talk]);
    assert!(helper.next_text_matching("capture.start").await.contains(r#""sound":true"#));

    let mut sound = Connection::connect(l.addr, &h, Some(&peer.fingerprint), StreamKind::Sound, Some("s1")).await.unwrap();
    let text = MediaText::Audio { codec: "opus".into(), rate: 48_000, channels: 2 };
    helper.send(Frame::Text(FromHelper::StreamText { stream: StreamKind::Sound, text: text.clone() }.to_json())).await;
    match sound.recv_frame().await.unwrap().unwrap() {
        Frame::Text(t) => assert_eq!(MediaText::from_json(&t), Some(text)),
        _ => panic!("the format comes first"),
    }
    let frame = media::encode_frame(FrameKind::Opus, 5_000, &[0xF8, 0xFF, 0xFE]);
    helper.send(Frame::Binary(helper_ipc::encode_media(MediaStream::Sound, &frame))).await;
    match sound.recv_frame().await.unwrap().unwrap() {
        Frame::Binary(b) => assert_eq!(b, frame, "byte for byte"),
        _ => panic!("expected the sound frame"),
    }
    l.agent.shutdown().await;
}

#[tokio::test]
async fn permissions_ask_is_listed_checked_and_forwarded_to_the_helper() {
    let l = lab().await;
    let mut helper = FakeHelper::connect(&l).await;
    let h = host("Control room A");
    let peer = pair_host(&l, &h).await;
    let mut c = control(&l, &h, &peer.fingerprint).await;
    assert!(matches!(c.recv().await.unwrap(), Some(Message::Hello { .. })));
    let ask = |id: &str, permission: Option<&str>| CommandRequest { request_id: id.into(), name: "permissions.ask".into(), permission: permission.map(Into::into), ..Default::default() };

    // A helper that does not list it is never asked.
    send_command(&mut c, ask("r0", Some("mic"))).await;
    assert_eq!(outcome(&mut c, "r0").await.code.as_deref(), Some("unsupported"));

    helper.send(Frame::Text(FromHelper::Controls { controls: vec!["permissions.ask".into()] }.to_json())).await;
    c.recv_until(|m| matches!(m, Message::Status { capabilities, .. } if capabilities.iter().any(|x| x == "permissions.ask")).then_some(())).await.unwrap();

    for (id, bad) in [("r1", None), ("r2", Some("microphone"))] {
        send_command(&mut c, ask(id, bad)).await;
        assert_eq!(outcome(&mut c, id).await.code.as_deref(), Some("invalid"), "{bad:?}");
    }

    // No session needed; it arrives as the host wrote it.
    send_command(&mut c, ask("r3", Some("mic"))).await;
    let got = helper.next_text_matching("permissions.ask").await;
    assert!(got.contains(r#""permission":"mic""#) && got.contains(r#""request_id":"r3""#), "{got}");
    let done = CommandOutcome { request_id: "r3".into(), name: "permissions.ask".into(), ok: true, text: Some("prompted".into()), ..Default::default() };
    helper.send(Frame::Text(FromHelper::Relay { message: Message::CommandResult(Box::new(done)) }.to_json())).await;
    assert_eq!(outcome(&mut c, "r3").await.text.as_deref(), Some("prompted"));
    l.agent.shutdown().await;
}

// ---- a stream that stopped by itself (PROTOCOL.md 6.20) ----

#[tokio::test]
async fn a_stopped_share_is_named_resumed_and_follows_the_policy_file() {
    let l = lab().await;
    let mut helper = FakeHelper::connect(&l).await;
    let h = host("Control room A");
    let peer = pair_host(&l, &h).await;
    let mut c = control(&l, &h, &peer.fingerprint).await;
    assert!(matches!(c.recv().await.unwrap(), Some(Message::Hello { .. })));
    helper.send(Frame::Text(FromHelper::Controls { controls: vec!["capture.autoresume".into()] }.to_json())).await;
    c.recv_until(|m| matches!(m, Message::Status { capabilities, .. } if capabilities.iter().any(|x| x == "capture.autoresume")).then_some(())).await.unwrap();

    c.send(&start("s1", false)).await.unwrap();
    let capture = helper.next_text_matching("capture.start").await;
    assert!(!capture.contains("resume_after_user_stop"), "on is left out: {capture}");

    let why = "The screen capture stopped: The user stopped the stream";
    helper.send(Frame::Text(r#"{"type":"capture.state","device":"screen","status":"unavailable","detail":"The screen capture stopped: The user stopped the stream","code":"user_stopped","resuming":true}"#.into())).await;
    let lost = c.recv_until(|m| matches!(m, Message::DeviceLost { .. }).then(|| m.clone())).await.unwrap();
    assert_eq!(lost, Message::DeviceLost { device: "screen".into(), reason: why.into(), code: Some("user_stopped".into()), resuming: true });
    helper.send(Frame::Text(r#"{"type":"capture.state","device":"screen","status":"running","detail":"Display 1","code":"resumed"}"#.into())).await;
    let back = c.recv_until(|m| matches!(m, Message::DeviceConnected { device, .. } if device == "screen").then(|| m.clone())).await.unwrap();
    assert_eq!(back.to_json(), r#"{"type":"device.connected","device":"screen","detail":"Display 1","code":"resumed"}"#);

    // The policy is read again at the next start.
    std::fs::write(l._dir.path().join("config"), "resume_after_user_stop = false\n").unwrap();
    c.send(&Message::SessionStop { session_id: "s1".into() }).await.unwrap();
    helper.next_text_matching("capture.stop").await;
    c.send(&start("s2", false)).await.unwrap();
    let capture: serde_json::Value = serde_json::from_str(&helper.next_text_matching("capture.start").await).unwrap();
    assert_eq!(capture["resume_after_user_stop"], false);
    l.agent.shutdown().await;
}

// ---- keeping Wi-Fi on (PROTOCOL.md 6.21) ----

/// A Mac whose Wi-Fi is off until told otherwise; records what would have been run.
#[derive(Default)]
struct FakeWifi {
    on: std::sync::atomic::AtomicBool,
    ran: std::sync::Mutex<Vec<String>>,
}

#[cfg(windows)]
impl NetworkTool for FakeWifi {
    fn run(&self, _program: &str, args: &[String]) -> Result<String, String> {
        use std::sync::atomic::Ordering::SeqCst;
        let on = self.on.load(SeqCst);
        Ok(match args.join(" ").as_str() {
            "interface show interface" => "Enabled        Connected      Dedicated        Wi-Fi\n".into(),
            "wlan show interfaces" => {
                let (state, radio) = if on { ("connected", "Software On") } else { ("disconnected", "Software Off") };
                format!("    Name                   : Wi-Fi\n    State                  : {state}\n    Radio status           : Hardware On\n                             {radio}\n")
            }
            set if set.starts_with("interface set interface") => {
                self.ran.lock().unwrap().push(set.to_string());
                self.on.store(true, SeqCst);
                String::new()
            }
            _ => String::new(),
        })
    }
}

#[cfg(unix)]
impl NetworkTool for FakeWifi {
    fn run(&self, _program: &str, args: &[String]) -> Result<String, String> {
        use std::sync::atomic::Ordering::SeqCst;
        let on = self.on.load(SeqCst);
        Ok(match args[0].as_str() {
            "-listallhardwareports" => "Hardware Port: Wi-Fi\nDevice: en0\n".into(),
            "-listnetworkserviceorder" => "(1) Wi-Fi\n(Hardware Port: Wi-Fi, Device: en0)\n".into(),
            "-getairportpower" => format!("Wi-Fi Power (en0): {}\n", if on { "On" } else { "Off" }),
            "-setairportpower" => {
                self.ran.lock().unwrap().push(args.join(" "));
                self.on.store(true, SeqCst);
                String::new()
            }
            "en0" => "\tstatus: active\n".into(),
            _ => String::new(),
        })
    }
}

#[tokio::test]
async fn wifi_is_turned_back_on_and_the_host_hears_of_it_at_its_next_ping() {
    let wifi = std::sync::Arc::new(FakeWifi::default());
    let l = lab_full(None, Some(NetworkKeeper { tool: wifi.clone(), interval: std::time::Duration::from_millis(30), settle: std::time::Duration::from_secs(2) }), None).await;
    let h = host("Control room A");
    let peer = pair_host(&l, &h).await;
    tokio::time::sleep(std::time::Duration::from_millis(300)).await; // the outage is over before the host is back
    #[cfg(unix)]
    assert_eq!(*wifi.ran.lock().unwrap(), ["-setairportpower en0 on"]);
    #[cfg(windows)]
    assert_eq!(*wifi.ran.lock().unwrap(), ["interface set interface name=Wi-Fi admin=enabled"]);
    let mut c = control(&l, &h, &peer.fingerprint).await;
    match c.recv().await.unwrap() {
        Some(Message::Hello { capabilities, .. }) => assert!(capabilities.iter().any(|x| x == "network.keepalive"), "{capabilities:?}"),
        m => panic!("{m:?}"),
    }
    c.send(&Message::ClockPing { id: 1, t1: 1 }).await.unwrap();
    let notice = c.recv_until(|m| matches!(m, Message::DeviceNotice { .. }).then(|| m.clone())).await.unwrap();
    assert!(matches!(&notice, Message::DeviceNotice { kind, detail, .. } if kind == "network_restored" && detail == "Wi-Fi was turned off; turned back on"), "{notice:?}");
    l.agent.shutdown().await;
}

/// A Mac on the Wi-Fi network named here; a join of the lab network takes it back. No real tool is ever run.
#[cfg(unix)]
struct RoamingWifi {
    network: std::sync::Mutex<&'static str>,
    ran: std::sync::Mutex<Vec<String>>,
}

#[cfg(unix)]
impl NetworkTool for RoamingWifi {
    fn run(&self, _program: &str, args: &[String]) -> Result<String, String> {
        let words = args.join(" ");
        Ok(match args.first().map(String::as_str).unwrap_or("") {
            "-listallhardwareports" => "Hardware Port: Wi-Fi\nDevice: en0\n".into(),
            "-listnetworkserviceorder" => "(1) Wi-Fi\n(Hardware Port: Wi-Fi, Device: en0)\n".into(),
            "-getairportpower" => "Wi-Fi Power (en0): On\n".into(),
            "getsummary" => format!("  SSID : {}\n", self.network.lock().unwrap()),
            "-listpreferredwirelessnetworks" => "Preferred networks on en0:\n\tLab\n\tStudio\n\tCafe\n".into(),
            _ if words == "en0" => "\tstatus: active\n".into(),
            _ => {
                if let Some(joined) = ["Lab", "Studio", "Cafe"].into_iter().find(|n| words == format!("-setairportnetwork en0 {n}")) {
                    *self.network.lock().unwrap() = joined;
                }
                if words.starts_with("-set") {
                    self.ran.lock().unwrap().push(words);
                }
                String::new()
            }
        })
    }
}

#[cfg(unix)]
#[tokio::test]
async fn a_switch_to_another_network_is_undone_and_the_host_hears_of_it() {
    let wifi = std::sync::Arc::new(RoamingWifi { network: "Lab".into(), ran: Default::default() });
    let l = lab_full(None, Some(NetworkKeeper { tool: wifi.clone(), interval: std::time::Duration::from_millis(100), settle: std::time::Duration::from_secs(2) }), None).await;
    let h = host("Control room A");
    let peer = pair_host(&l, &h).await;
    let mut c = control(&l, &h, &peer.fingerprint).await;
    assert!(matches!(c.recv().await.unwrap(), Some(Message::Hello { .. })));
    // The network the host reached it on is now the lab's.
    c.recv_until(|m| matches!(m, Message::Status { capabilities, .. } if capabilities.iter().any(|x| x == "network.lock")).then_some(())).await.unwrap();
    *wifi.network.lock().unwrap() = "Home";
    let mut id = 0;
    let started = std::time::Instant::now();
    let notice = loop {
        assert!(started.elapsed() < std::time::Duration::from_secs(20), "no notice; ran {:?}", wifi.ran.lock().unwrap());
        id += 1;
        c.send(&Message::ClockPing { id, t1: 1 }).await.unwrap();
        tokio::time::sleep(std::time::Duration::from_millis(500)).await;
        let m = c.recv().await.unwrap().unwrap();
        if matches!(m, Message::DeviceNotice { .. }) {
            break m;
        }
    };
    assert!(matches!(&notice, Message::DeviceNotice { kind, detail, .. } if kind == "network_switched_back" && detail == "Tried to join another network; back on Lab"), "{notice:?}");
    assert_eq!(*wifi.ran.lock().unwrap(), ["-setairportnetwork en0 Lab"]);
    l.agent.shutdown().await;
}

/// Sends pings and returns the first notice of `kind`, and the last `device.network` seen on the way.
#[cfg(unix)]
async fn notice_of(c: &mut Connection, kind: &str) -> (String, Option<Message>) {
    let started = std::time::Instant::now();
    let (mut id, mut report) = (100, None);
    loop {
        assert!(started.elapsed() < std::time::Duration::from_secs(20), "no {kind}; {report:?}");
        id += 1;
        c.send(&Message::ClockPing { id, t1: 1 }).await.unwrap();
        tokio::time::sleep(std::time::Duration::from_millis(100)).await;
        // Up to this ping's pong; queued notices follow a pong and are read on the next round.
        loop {
            match c.recv().await.unwrap().expect("the link stays") {
                Message::DeviceNotice { kind: k, detail, .. } if k == kind => return (detail, report),
                m @ Message::DeviceNetwork { .. } => report = Some(m),
                Message::ClockPong { id: answered, .. } if answered == id => break,
                _ => {}
            }
        }
    }
}

/// The agent hangs up (the Wi-Fi is about to change).
#[cfg(unix)]
async fn closed(c: &mut Connection) {
    while let Ok(Some(_)) = c.recv().await {}
}

/// The picked network is followed by the host (kept) or not (undone).
#[cfg(unix)]
#[tokio::test]
async fn a_switch_from_the_host_is_kept_when_it_follows_and_undone_when_it_does_not() {
    let wifi = std::sync::Arc::new(RoamingWifi { network: "Lab".into(), ran: Default::default() });
    let keeper = NetworkKeeper { tool: wifi.clone(), interval: std::time::Duration::from_millis(100), settle: std::time::Duration::from_secs(2) };
    let l = lab_full(None, Some(keeper), None).await;
    let h = host("Control room A");
    let peer = pair_host(&l, &h).await;
    let mut c = control(&l, &h, &peer.fingerprint).await;
    assert!(matches!(c.recv().await.unwrap(), Some(Message::Hello { .. })));
    c.recv_until(|m| matches!(m, Message::DeviceNetwork { locked: true, .. }).then_some(())).await.unwrap();

    c.send(&Message::NetworkSwitch { ssid: "Nowhere".into() }).await.unwrap();
    assert_eq!(notice_of(&mut c, "network_switch_failed").await.0, "Nowhere is not a saved network on this device");

    // The host follows.
    c.send(&Message::NetworkSwitch { ssid: "Studio".into() }).await.unwrap();
    closed(&mut c).await;
    let mut c = control(&l, &h, &peer.fingerprint).await;
    let (detail, report) = notice_of(&mut c, "network_switched").await;
    assert_eq!(detail, "Switched to Studio");
    assert!(matches!(report, Some(Message::DeviceNetwork { ssid: Some(ref s), lab_ssid: Some(ref l), .. }) if s == "Studio" && l == "Studio"), "{report:?}");

    // Nobody follows: back after the settle time.
    c.send(&Message::NetworkSwitch { ssid: "Cafe".into() }).await.unwrap();
    closed(&mut c).await;
    tokio::time::sleep(std::time::Duration::from_secs(4)).await;
    assert_eq!(*wifi.network.lock().unwrap(), "Studio", "{:?}", wifi.ran.lock().unwrap());
    let mut c = control(&l, &h, &peer.fingerprint).await;
    assert_eq!(notice_of(&mut c, "network_switched_back").await.0, "Back on Studio after trying Cafe");
    l.agent.shutdown().await;
}

#[tokio::test]
async fn a_host_that_comes_back_on_a_new_link_starts_fresh_and_its_old_media_is_closed() {
    let l = lab().await;
    let mut helper = FakeHelper::connect(&l).await;
    let h = host("Control room A");
    let peer = pair_host(&l, &h).await;
    let mut old = control(&l, &h, &peer.fingerprint).await;
    assert!(matches!(old.recv().await.unwrap(), Some(Message::Hello { .. })));
    old.send(&start("s1", false)).await.unwrap();
    old.recv_until(|m| matches!(m, Message::SessionStarted { .. }).then_some(())).await.unwrap();
    helper.next_text_matching("capture.start").await;
    let mut media = Connection::connect(l.addr, &h, Some(&peer.fingerprint), StreamKind::Talk, Some("s1")).await.unwrap();
    tokio::time::sleep(std::time::Duration::from_millis(100)).await;

    // The old link is still half-open (never closed) when the same host connects again.
    let mut new = control(&l, &h, &peer.fingerprint).await;
    assert!(matches!(new.recv().await.unwrap(), Some(Message::Hello { .. })));
    assert!(tokio::time::timeout(std::time::Duration::from_secs(2), media.recv_frame()).await.expect("old media is closed").map_or(true, |f| f.is_none()));
    new.send(&start("s2", false)).await.unwrap();
    let first = new.recv_until(|m| matches!(m, Message::SessionStopped { .. } | Message::SessionStarted { .. } | Message::Error { .. }).then(|| m.clone())).await.unwrap();
    assert_eq!(first, Message::SessionStopped { session_id: "s1".into(), reason: EndReason::Replaced });
    new.recv_until(|m| matches!(m, Message::SessionStarted { session_id, .. } if session_id == "s2").then_some(())).await.unwrap();
    l.agent.shutdown().await;
}

/// A website test's whole path through the service: the host asks, the (stand-in) helper starts Chrome, events come
/// back, and stopping the session ends the test before `session.stopped`.
#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn a_website_test_runs_from_web_open_to_the_end_of_the_session() {
    // Before the link: a cold Chrome can take longer to start than the agent lets a host stay silent.
    let chrome = support::Chrome::launch().await;
    let l = lab().await;
    let h = host("Control room W");
    let peer = pair_host(&l, &h).await;
    let mut c = control(&l, &h, &peer.fingerprint).await;
    let mut helper = FakeHelper::connect(&l).await;
    let open = |id: &str, url: &str| Message::WebOpen { test_id: id.into(), url: url.into(), salt: "s".into() };

    // The host pings while it waits, as a real one does, or the agent drops the link as silent.
    async fn next(c: &mut Connection, want: impl Fn(&Message) -> bool) -> Message {
        for _ in 0..40 {
            c.send(&Message::ClockPing { id: 0, t1: 0 }).await.unwrap();
            let until = tokio::time::Instant::now() + Duration::from_millis(500);
            while let Ok(m) = tokio::time::timeout_at(until, c.recv()).await {
                let m = m.unwrap().expect("closed");
                if want(&m) {
                    return m;
                }
            }
        }
        panic!("no answer");
    }
    let is_error = |code: &'static str| move |m: &Message| matches!(m, Message::Error { code: c, .. } if c == code);

    c.send(&open("w1", "https://example.invalid/")).await.unwrap();
    next(&mut c, is_error("no_session")).await;
    c.send(&start("s1", false)).await.unwrap();
    c.send(&open("w1", "https://example.invalid/")).await.unwrap();
    next(&mut c, is_error("unsupported")).await;
    helper.send(Frame::Text(FromHelper::Controls { controls: vec!["web".into(), "activity".into()] }.to_json())).await;
    next(&mut c, |m| matches!(m, Message::Status { capabilities, .. } if capabilities.iter().any(|c| c == "web") && capabilities.iter().any(|c| c == "activity"))).await;
    c.send(&open("w1", "file:///etc/passwd")).await.unwrap();
    next(&mut c, is_error("invalid")).await;

    // What is in front passes through, cut down to the contract.
    let activity = r#"{"type":"relay","message":{"type":"activity.event","t":5,"kind":"element","app":"Notes","role":"AXSecretThing","name":"New Note","value":"SECRET"}}"#;
    helper.send(Frame::Text(activity.into())).await;
    let m = next(&mut c, |m| matches!(m, Message::ActivityEvent(_))).await;
    assert_eq!(m.to_json(), r#"{"type":"activity.event","t":5,"kind":"element","app":"Notes","role":"other","name":"New Note"}"#);

    // Chrome that will not start.
    c.send(&open("w0", "https://example.invalid/")).await.unwrap();
    helper.next_text_matching("web.launch").await;
    helper.send(Frame::Text(FromHelper::WebFailed { test_id: "w0".into(), reason: "Google Chrome is not installed.".into() }.to_json())).await;
    next(&mut c, |m| matches!(m, Message::WebState { state, reason: Some(r), .. } if state == "failed" && r.contains("not installed"))).await;

    let Some(chrome) = chrome else { return };
    let site = support::serve(std::collections::HashMap::from([("/", support::html("<title>Here</title>hello"))])).await;
    c.send(&open("w1", &format!("http://127.0.0.1:{site}/?q=SECRET"))).await.unwrap();
    next(&mut c, |m| matches!(m, Message::WebState { state, .. } if state == "opening")).await;
    helper.next_text_matching("web.launch").await;
    let launched = FromHelper::WebLaunched { test_id: "w1".into(), port: chrome.port, pid: 1, version: "Chrome 1".into() }.to_json();
    helper.send(Frame::Text(launched.clone())).await;
    helper.send(Frame::Text(launched)).await; // asked twice, answered twice: still one test
    next(&mut c, |m| matches!(m, Message::WebState { state, .. } if state == "open")).await;
    let m = next(&mut c, |m| matches!(m, Message::WebEvent { .. })).await;
    let Message::WebEvent { test_id, e } = m else { unreachable!() };
    assert_eq!((test_id.as_str(), e["kind"].as_str(), e["via"].as_str(), e["title"].as_str()), ("w1", Some("visit.start"), Some("open"), Some("Here")));
    assert!(!e.to_string().contains("SECRET"), "{e}");

    c.send(&Message::SessionStop { session_id: "s1".into() }).await.unwrap();
    let mut seen = Vec::new();
    loop {
        let m = next(&mut c, |m| matches!(m, Message::WebEvent { .. } | Message::WebState { .. } | Message::SessionStopped { .. })).await;
        let done = matches!(m, Message::SessionStopped { .. });
        seen.push(m.to_json());
        if done {
            break;
        }
    }
    assert!(seen.iter().any(|m| m.contains("visit.end") && m.contains(r#""how":"ended""#)), "{seen:?}");
    assert!(seen[seen.len() - 2].contains(r#""state":"closed""#), "{seen:?}");
    helper.next_text_matching("web.quit").await;
}

/// The menu bar says Recording while the session's own Mac records it from its end (CR35, PROTOCOL.md 6.25).
#[tokio::test]
async fn the_menu_bar_says_recording_while_the_sessions_mac_records() {
    let l = lab().await;
    let (a, b) = (host("A"), host("B"));
    let peer = pair_host(&l, &a).await;
    pair_host(&l, &b).await;
    let mut helper = FakeHelper::connect(&l).await;
    let mut c = control(&l, &a, &peer.fingerprint).await;
    let Message::Hello { capabilities, .. } = c.recv().await.unwrap().unwrap() else { panic!("hello") };
    assert!(capabilities.iter().any(|c| c == "recording.state"), "{capabilities:?}");
    let on = Message::RecordingState { on: true, screen: true, camera: false, mic: true, sound: false };
    let off = Message::RecordingState { on: false, screen: false, camera: false, mic: false, sound: false };
    let recording = r#"{"type":"indicator","state":"recording","streams":["screen","camera","mic"],"unrecorded":["camera"]}"#;
    let none = r#"{"type":"indicator","state":"none"}"#;

    c.send(&on).await.unwrap();
    assert_eq!(error_code(&mut c).await, "no_session", "nothing to record yet");
    helper.send(Frame::Text(FromHelper::Controls { controls: vec!["preview".into()] }.to_json())).await;
    c.recv_until(|m| matches!(m, Message::Status { capabilities, .. } if capabilities.iter().any(|x| x == "preview")).then_some(())).await.unwrap();
    c.send(&start("p", true)).await.unwrap();
    c.recv_until(|m| matches!(m, Message::SessionStarted { .. }).then_some(())).await.unwrap();
    c.send(&on).await.unwrap();
    assert_eq!(error_code(&mut c).await, "no_session", "a preview is not a session");

    let session = |id: &str| Message::SessionStart { session_id: id.into(), screen: true, camera: true, mic: true, fps: None, max_dimension: None, preview: false, sound: false };
    async fn running(helper: &mut FakeHelper) {
        helper.next_text_matching(r#""session_id":"s1""#).await;
        for device in ["screen", "camera", "mic"] {
            let state = FromHelper::CaptureState { device: device.into(), status: helper_ipc::CaptureStatus::Running, detail: None, code: None, resuming: false };
            helper.send(Frame::Text(state.to_json())).await;
        }
    }
    c.send(&session("s1")).await.unwrap();
    running(&mut helper).await;
    // A paired Mac that is not recording gets no item.
    c.send(&on).await.unwrap();
    helper.next_text_matching(recording).await;
    c.send(&off).await.unwrap();
    assert_eq!(helper.next_text_matching("indicator").await, none);
    c.send(&Message::RecordingState { on: true, screen: false, camera: false, mic: false, sound: false }).await.unwrap();
    c.recv_until(|m| matches!(m, Message::Error { code, .. } if code == "invalid").then_some(())).await.unwrap();

    // It ends with the session, and a new session starts without it.
    c.send(&on).await.unwrap();
    helper.next_text_matching(recording).await;
    c.send(&Message::SessionStop { session_id: "s1".into() }).await.unwrap();
    assert_eq!(helper.next_text_matching("indicator").await, none);
    c.send(&session("s1")).await.unwrap();
    running(&mut helper).await;

    // And with the link: the session lives on a while, the item does not, and another Mac cannot bring it back.
    c.send(&on).await.unwrap();
    helper.next_text_matching(recording).await;
    drop(c);
    assert_eq!(helper.next_text_matching("indicator").await, none);
    let mut other = control(&l, &b, &peer.fingerprint).await;
    assert_eq!(error_code(&mut other).await, "busy");
    drop(other);
    tokio::time::sleep(Duration::from_millis(300)).await;
    let mut c = control(&l, &a, &peer.fingerprint).await;
    let _ = c.recv().await.unwrap();
    c.send(&on).await.unwrap();
    helper.next_text_matching(recording).await; // said again by the Mac
    l.agent.shutdown().await;
}

/// A session is its own Mac's: another is told the computer is busy, also while that Mac is away, and hears nothing.
#[tokio::test]
async fn only_the_mac_whose_session_it_is_acts_on_it_and_hears_the_tester() {
    let l = lab().await;
    let (a, b) = (host("A"), host("B"));
    let peer = pair_host(&l, &a).await;
    pair_host(&l, &b).await;
    let mut helper = FakeHelper::connect(&l).await;
    let mut c = control(&l, &a, &peer.fingerprint).await;
    let _ = c.recv().await.unwrap();
    c.send(&start("s1", false)).await.unwrap();
    c.recv_until(|m| matches!(m, Message::SessionStarted { .. }).then_some(())).await.unwrap();
    drop(c);
    tokio::time::sleep(Duration::from_millis(300)).await;

    let mut other = control(&l, &b, &peer.fingerprint).await;
    match other.recv().await.unwrap() {
        Some(Message::Error { code, fatal, holder, .. }) => assert_eq!((code.as_str(), fatal, holder.as_deref()), ("busy", true, Some("A"))),
        m => panic!("another Mac got in during A's session: {m:?}"),
    }

    // A comes back in time and goes on as before, with the tester's input.
    let mut c = control(&l, &a, &peer.fingerprint).await;
    let Some(Message::Hello { session_id, .. }) = c.recv().await.unwrap() else { panic!("hello") };
    assert_eq!(session_id.as_deref(), Some("s1"));
    let click = Message::InputEvent { t: 1, kind: InputKind::Click, x: Some(0.5), y: Some(0.5), button: None, key: None, down: None, modifiers: vec![] };
    helper.send(Frame::Text(FromHelper::Relay { message: click.clone() }.to_json())).await;
    c.recv_until(|m| (*m == click).then_some(())).await.unwrap();

    // Once it is over, the other Mac may come.
    c.send(&Message::SessionStop { session_id: "s1".into() }).await.unwrap();
    c.recv_until(|m| matches!(m, Message::SessionStopped { .. }).then_some(())).await.unwrap();
    drop(c);
    tokio::time::sleep(Duration::from_millis(300)).await;
    let mut other = control(&l, &b, &peer.fingerprint).await;
    assert!(matches!(other.recv().await.unwrap(), Some(Message::Hello { .. })));
    l.agent.shutdown().await;
}

/// A stand-in for `pmset`: two numbers in memory.
#[cfg(target_os = "macos")]
struct Energy(std::sync::Arc<std::sync::Mutex<Vec<String>>>);

#[cfg(target_os = "macos")]
impl labagent::commands::CommandRunner for Energy {
    fn run(&mut self, cmd: &labagent::commands::Command) -> anyhow::Result<labagent::commands::CommandOutput> {
        let args = cmd.args.join(" ");
        let output = match args.as_str() {
            "-g custom" => "Battery Power:\n powermode 0\nAC Power:\n powermode 2\n".to_string(),
            "-g ps" => "Now drawing from 'AC Power'\n".to_string(),
            _ => {
                self.0.lock().unwrap().push(args);
                String::new()
            }
        };
        Ok(labagent::commands::CommandOutput { success: true, output })
    }
}

#[cfg(target_os = "macos")]
#[tokio::test]
async fn the_energy_mode_comes_back_when_the_agent_stops() {
    let runner = RecordingRunner::default();
    let ran = runner.log.clone();
    let l = lab_full(None, None, Some(PowerRunner::new(runner))).await;
    let said = || ran.lock().unwrap().iter().map(|c| c.display()).collect::<Vec<_>>();
    // Past the first look, which would put it back itself.
    while said().is_empty() {
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    tokio::time::sleep(Duration::from_millis(200)).await;
    std::fs::write(l.state.root.join("power-mode.json"), r#"{"key":"powermode","battery":0,"charger":2}"#).unwrap();
    l.agent.shutdown().await;
    assert!(said().contains(&"/usr/bin/pmset -c powermode 2".to_string()), "{:?}", said());
}

#[cfg(target_os = "macos")]
#[tokio::test]
async fn the_energy_mode_is_for_a_session_and_comes_back_after_it() {
    let ran = std::sync::Arc::new(std::sync::Mutex::new(Vec::new()));
    let l = lab_full(None, None, Some(PowerRunner::new(Energy(ran.clone())))).await;
    let _helper = FakeHelper::connect(&l).await;
    let h = host("Control room A");
    let peer = pair_host(&l, &h).await;
    let mut c = control(&l, &h, &peer.fingerprint).await;
    // The first look has said what this Mac has.
    let modes = c.recv_until(|m| match m {
        Message::DeviceInfo(i) => i.power_modes.clone(),
        _ => None,
    });
    assert_eq!(modes.await.unwrap(), ["low", "auto", "high"]);
    let low = |id: &str| CommandRequest { mode: Some("low".into()), ..command(id, "power.mode") };
    send_command(&mut c, low("1")).await;
    assert_eq!(outcome(&mut c, "1").await.code.as_deref(), Some("no_session"));
    assert!(ran.lock().unwrap().is_empty());

    c.send(&Message::SessionStart { session_id: "s".into(), screen: true, camera: false, mic: false, fps: None, max_dimension: None, preview: false, sound: false }).await.unwrap();
    tokio::time::sleep(Duration::from_millis(1_100)).await;
    send_command(&mut c, low("2")).await;
    assert!(outcome(&mut c, "2").await.ok);
    assert_eq!(*ran.lock().unwrap(), ["-b powermode 1", "-c powermode 1"]);

    ran.lock().unwrap().clear();
    c.send(&Message::SessionStop { session_id: "s".into() }).await.unwrap();
    for _ in 0..150 {
        if ran.lock().unwrap().len() >= 2 {
            break;
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    assert_eq!(*ran.lock().unwrap(), ["-b powermode 0", "-c powermode 2"]);
    l.agent.shutdown().await;
}
