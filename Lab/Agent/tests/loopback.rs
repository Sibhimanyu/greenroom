//! End to end on loopback, as a normal user: a test "host" (src/client.rs) pairs with the agent,
//! opens mutual TLS 1.3 connections, says hello, syncs clocks, sets a profile (dry run), draws
//! marks, streams media and takes control through a fake session helper. No root, no pf, no network
//! rules: shaping runs in dry-run mode.

use std::net::SocketAddr;
use std::time::Duration;

use labagent::agent::{self, AgentConfig, RunningAgent};
use labagent::client::{self, Connection, HostIdentity, PairError};
use labagent::clock::MonotonicClock;
use labagent::config::StateDir;
use labagent::framing::{read_frame, write_frame, Frame};
use labagent::helper_ipc::{self, Capabilities, FromHelper, MediaStream};
use labagent::identity::Identity;
use labagent::media::{self, encode_frame, FrameKind, MediaText};
use labagent::protocol::*;
use labagent::trust::TrustStore;
use tokio::net::UnixStream;

struct Lab {
    _dir: tempfile::TempDir,
    agent: RunningAgent,
    addr: SocketAddr,
    admin: std::path::PathBuf,
    helper_sock: std::path::PathBuf,
    state: StateDir,
}

async fn lab() -> Lab {
    let dir = tempfile::tempdir().unwrap();
    let state = StateDir::new(dir.path());
    let cfg = AgentConfig::loopback(state.clone());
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
    s: UnixStream,
}

impl FakeHelper {
    async fn connect(l: &Lab) -> FakeHelper {
        let mut s = UnixStream::connect(&l.helper_sock).await.unwrap();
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
    })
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
    c.send(&Message::ControlClick { x: 0.5, y: 0.25, button: MouseButton::Left, action: ButtonAction::Click }).await.unwrap();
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
    ca.send(&Message::SessionStart { session_id: "s".into(), screen: true, camera: false, mic: true, fps: None, max_dimension: None }).await.unwrap();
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

    helper.send(Frame::Text(FromHelper::Rename { name: "Shree's Mac".into() }.to_json())).await;
    let renamed = helper.next_text_matching("device.state").await;
    assert!(renamed.contains("Shree's Mac"), "{renamed}");

    let none = Permissions { screen: false, camera: false, mic: false, accessibility: false, input: false };
    helper.send(Frame::Text(FromHelper::Permissions(none).to_json())).await;

    let mut c = control(&l, &h, &peer.fingerprint).await;
    match c.recv().await.unwrap() {
        Some(Message::Hello { name, permissions, .. }) => {
            assert_eq!(name, "Shree's Mac");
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
    c.send(&Message::SessionStart { session_id: "s1".into(), screen: true, camera: false, mic: false, fps: None, max_dimension: None }).await.unwrap();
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
    let levels = Message::DeviceLevels { volume: Some(0.5), muted: Some(false), brightness: None };
    helper.send(Frame::Text(FromHelper::Relay { message: levels.clone() }.to_json())).await;
    tokio::time::sleep(Duration::from_millis(100)).await;

    // Said before the host connected: it comes right after hello.
    let mut c = control(&l, &h, &peer.fingerprint).await;
    assert!(matches!(c.recv().await.unwrap(), Some(Message::Hello { .. })));
    assert_eq!(c.recv().await.unwrap(), Some(levels.clone()));

    // A change reaches the connected host.
    let louder = Message::DeviceLevels { volume: Some(0.75), muted: Some(true), brightness: Some(0.25) };
    helper.send(Frame::Text(FromHelper::Relay { message: louder.clone() }.to_json())).await;
    assert_eq!(c.recv().await.unwrap(), Some(louder.clone()));

    // Sets go to the helper with no session; out of range never does.
    for bad in [Message::DeviceSetVolume { level: 1.5, muted: false }, Message::DeviceSetBrightness { level: -0.1 }] {
        c.send(&bad).await.unwrap();
        let code = c.recv_until(|m| if let Message::Error { code, .. } = m { Some(code.clone()) } else { None }).await.unwrap();
        assert_eq!(code, "invalid");
    }
    for set in [Message::DeviceSetVolume { level: 0.2, muted: false }, Message::DeviceSetBrightness { level: 0.9 }] {
        c.send(&set).await.unwrap();
        let t = helper.next_text_matching("\"forward\"").await;
        assert_eq!(serde_json::from_str::<serde_json::Value>(&t).unwrap()["message"], serde_json::to_value(&set).unwrap());
    }
    // A host cannot send the helper's message.
    c.send(&louder).await.unwrap();
    let code = c.recv_until(|m| if let Message::Error { code, .. } = m { Some(code.clone()) } else { None }).await.unwrap();
    assert_eq!(code, "unknown_type");

    // Repeated after session.started.
    c.send(&Message::SessionStart { session_id: "s1".into(), screen: true, camera: false, mic: false, fps: None, max_dimension: None }).await.unwrap();
    c.recv_until(|m| matches!(m, Message::SessionStarted { .. }).then_some(())).await.unwrap();
    assert_eq!(c.recv().await.unwrap(), Some(louder.clone()));

    // The helper goes: the host is told there are no levels, and a set is refused.
    drop(helper);
    let none = Message::DeviceLevels { volume: None, muted: None, brightness: None };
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
        c.send(&Message::SessionStart { session_id: id.into(), screen: true, camera: false, mic: false, fps: None, max_dimension: None }).await.unwrap();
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
