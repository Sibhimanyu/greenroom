//! The real Swift session helper (built by helper/build.sh) in `--selftest` mode against the real agent, end to end:
//! a paired test host starts a session over mutual TLS and receives H.264 and Opus produced by the helper's real
//! VideoToolbox and Opus encoders, sends marks, talk-back and take-control, and reads what the helper reports.
//! Synthetic devices stand in for the screen, camera, microphone, overlay window, event tap, CGEvent posting and
//! speaker: those paths are NOT exercised here (they need a window server and macOS permissions).
//!
//! Skipped (with a note) unless LABHELPER_BIN points at the helper executable.

#![cfg(unix)]

use std::io::{BufRead, BufReader};
use std::process::{Command, Stdio};
use std::time::Duration;

use labagent::agent::{self, AgentConfig};
use labagent::client::{self, Connection, HostIdentity};
use labagent::config::StateDir;
use labagent::framing::Frame;
use labagent::identity::Identity;
use labagent::media::{self, FrameKind, MediaText};
use labagent::protocol::*;
use serde_json::Value;

#[tokio::test]
async fn swift_helper_selftest_against_the_real_agent() {
    let Some(bin) = std::env::var_os("LABHELPER_BIN") else {
        eprintln!("skipped: LABHELPER_BIN is not set (helper/build.sh sets it)");
        return;
    };
    let dir = tempfile::tempdir().unwrap();
    let state = StateDir::new(dir.path());
    let cfg = AgentConfig::loopback(state);
    let helper_sock = cfg.helper_socket.clone();
    let agent = agent::start(cfg).await.unwrap();
    let h = HostIdentity { identity: Identity::generate("Control room").unwrap(), host_id: "host-1".into(), host_name: "Control room".into() };
    let offer = agent.open_pairing();
    let peer = client::pair(agent.local_addr, &h, &offer.code).await.expect("pair");

    // The helper, as the LaunchAgent would run it, but with synthetic devices.
    let mut child = Command::new(&bin).arg("--selftest").arg("--socket").arg(&helper_sock).stdout(Stdio::piped()).stderr(Stdio::inherit()).spawn().expect("spawn the helper");
    let stdout = child.stdout.take().unwrap();
    let lines = std::thread::spawn(move || BufReader::new(stdout).lines().map_while(Result::ok).filter_map(|l| l.strip_prefix("SELFTEST ").map(|j| serde_json::from_str::<Value>(j).unwrap())).collect::<Vec<_>>());

    let mut c = Connection::connect(agent.local_addr, &h, Some(&peer.fingerprint), StreamKind::Control, None).await.unwrap();
    // The helper may still be connecting: wait until the agent says it is there.
    let helper_up = match c.recv().await.unwrap() {
        Some(Message::Hello { helper_connected, .. }) => helper_connected,
        other => panic!("{other:?}"),
    };
    if !helper_up {
        c.recv_until(|m| matches!(m, Message::DeviceConnected { device, .. } if device == "helper").then_some(())).await.unwrap();
    }

    // Volume and brightness (synthetic ones): said on connect, settable with no session, reported back.
    let levels = |volume, muted, brightness| Message::DeviceLevels { volume: Some(volume), muted: Some(muted), brightness: Some(brightness), bluetooth: Some(true) };
    let first = levels(0.5, false, 0.8);
    c.recv_until(|m| (*m == first).then_some(())).await.unwrap();
    c.send(&Message::DeviceSetVolume { level: 0.25, muted: true }).await.unwrap();
    let quieter = levels(0.25, true, 0.8);
    c.recv_until(|m| (*m == quieter).then_some(())).await.unwrap();
    c.send(&Message::DeviceSetBrightness { level: 0.6 }).await.unwrap();
    let dimmer = levels(0.25, true, 0.6);
    c.recv_until(|m| (*m == dimmer).then_some(())).await.unwrap();
    c.send(&Message::DeviceSetBluetooth { on: false }).await.unwrap();
    c.recv_until(|m| matches!(m, Message::DeviceLevels { bluetooth: Some(false), .. }).then_some(())).await.unwrap();

    // Machine controls against the synthetic machine: what it can do, one command, then prepare for test step by step.
    let run = |id: &str, name: &str| CommandRequest { request_id: id.into(), name: name.into(), ..Default::default() };
    c.send(&Message::Command(Box::new(run("r1", "apps.list")))).await.unwrap();
    let apps = c.recv_until(|m| if let Message::CommandResult(o) = m { (o.request_id == "r1").then(|| (o.ok, o.apps.clone())) } else { None }).await.unwrap();
    assert!(apps.0, "the helper has said what it can do by now");
    assert_eq!(apps.1.unwrap().iter().map(|a| (a.name.as_str(), a.unsaved)).collect::<Vec<_>>(), [("Safari", Some(false)), ("Notes", Some(true))]);
    let preset = Preset { quit_apps: true, skip_unsaved: true, volume: Some(0.25), bluetooth: Some(false), open_url: Some("https://example.com".into()), ..Default::default() };
    c.send(&Message::Command(Box::new(CommandRequest { preset: Some(preset), ..run("r2", "test.prepare") }))).await.unwrap();
    let mut steps = vec![];
    let ready = c
        .recv_until(|m| match m {
            Message::TestProgress(p) => {
                steps.push((p.step.clone(), p.status.clone()));
                None
            }
            Message::CommandResult(o) if o.request_id == "r2" => Some(o.ok),
            _ => None,
        })
        .await
        .unwrap();
    assert!(ready);
    let want = [("quit_apps", "ok"), ("quit_apps", "skipped"), ("volume", "ok"), ("bluetooth", "ok"), ("open_url", "ok")];
    assert_eq!(steps, want.map(|(a, b)| (a.to_string(), b.to_string())));

    // A preview from the real helper: small screen pictures, and the scripted tester click is never logged.
    c.send(&Message::SessionStart { session_id: "p1".into(), screen: true, camera: false, mic: false, fps: Some(3), max_dimension: Some(320), preview: true, sound: false }).await.unwrap();
    c.recv_until(|m| matches!(m, Message::SessionStarted { session_id, .. } if session_id == "p1").then_some(())).await.unwrap();
    let mut glance = Connection::connect(agent.local_addr, &h, Some(&peer.fingerprint), StreamKind::Screen, Some("p1")).await.unwrap();
    while let Frame::Text(t) = glance.recv_frame().await.unwrap().expect("preview screen open") {
        if let Some(MediaText::Config { width, height, .. }) = MediaText::from_json(&t) {
            assert_eq!((width, height), (320, 200));
        }
    }
    tokio::time::sleep(Duration::from_millis(800)).await;     // the synthetic input log would have clicked by now
    c.send(&Message::SessionStop { session_id: "p1".into() }).await.unwrap();
    let mut logged = false;
    c.recv_until(|m| {
        logged |= matches!(m, Message::InputEvent { .. });
        matches!(m, Message::SessionStopped { .. }).then_some(())
    })
    .await
    .unwrap();
    assert!(!logged, "no input during a preview");

    c.send(&Message::SessionStart { session_id: "s1".into(), screen: true, camera: true, mic: true, fps: Some(30), max_dimension: Some(640), preview: false, sound: true }).await.unwrap();
    let (started_at, streams) = c.recv_until(|m| if let Message::SessionStarted { t_agent_us, streams, .. } = m { Some((*t_agent_us, streams.clone())) } else { None }).await.unwrap();
    assert!(streams.contains(&StreamKind::Screen) && streams.contains(&StreamKind::Mic));
    assert!(streams.contains(&StreamKind::Sound), "the helper lists system_audio: {streams:?}");

    // Devices come up as the helper reports them.
    for want in ["screen", "camera", "mic"] {
        let got = c.recv_until(|m| if let Message::DeviceConnected { device, .. } = m { (device == want).then_some(()) } else { None }).await;
        assert!(got.is_ok(), "{want} should be reported connected");
    }

    // Screen: config, then a key frame, then delta frames, all on the agent clock, in WifiCamWire shape.
    let mut screen = Connection::connect(agent.local_addr, &h, Some(&peer.fingerprint), StreamKind::Screen, Some("s1")).await.unwrap();
    let mut config = None;
    let mut kinds = vec![];
    let mut stamps = vec![];
    while kinds.len() < 8 {
        match screen.recv_frame().await.unwrap().expect("screen stream open") {
            Frame::Text(t) => {
                if let Some(MediaText::Config { codec, width, height, description }) = MediaText::from_json(&t) {
                    use base64::Engine;
                    let avcc = base64::engine::general_purpose::STANDARD.decode(description).unwrap();
                    let parsed = media::parse_avcc(&avcc).expect("the helper's avcC parses");
                    assert_eq!(parsed.nal_length_size, 4);
                    assert!(codec.starts_with("avc1.64"), "High profile, got {codec}");
                    assert_eq!((width, height), (640, 400), "1280x800 fitted to max_dimension 640");
                    config = Some(parsed);
                }
            }
            Frame::Binary(b) => {
                assert!(config.is_some(), "config comes before the first picture");
                let hd = media::parse_header(&b).expect("a WifiCamWire header");
                kinds.push(hd.kind);
                stamps.push(hd.timestamp_us);
                // length-prefixed NAL units that exactly fill the payload
                let mut p = &b[media::HEADER_LEN..];
                while !p.is_empty() {
                    let n = u32::from_be_bytes(p[..4].try_into().unwrap()) as usize;
                    assert!(n > 0 && 4 + n <= p.len());
                    p = &p[4 + n..];
                }
            }
        }
    }
    assert_eq!(kinds[0], FrameKind::H264Key);
    assert!(kinds.contains(&FrameKind::H264Delta));
    assert!(stamps.windows(2).all(|w| w[0] <= w[1]), "stamps never go backwards");
    assert!(stamps[0] + 1_000_000 >= started_at, "stamps are on the agent clock (first {} vs session start {})", stamps[0], started_at);
    assert!(stamps[0] < started_at + 30_000_000);

    // Mic: `audio` first, then 20 ms Opus packets.
    let mut mic = Connection::connect(agent.local_addr, &h, Some(&peer.fingerprint), StreamKind::Mic, Some("s1")).await.unwrap();
    let mut saw_audio = false;
    let mut opus = 0;
    while opus < 5 {
        match mic.recv_frame().await.unwrap().expect("mic stream open") {
            Frame::Text(t) => saw_audio |= matches!(MediaText::from_json(&t), Some(MediaText::Audio { ref codec, rate: 48000, channels: 1 }) if codec == "opus"),
            Frame::Binary(b) => {
                assert!(saw_audio, "audio config first");
                let hd = media::parse_header(&b).unwrap();
                assert_eq!(hd.kind, FrameKind::Opus);
                assert!(b.len() > media::HEADER_LEN + 2 && b.len() < media::HEADER_LEN + 400);
                opus += 1;
            }
        }
    }

    // What the Mac plays: its own stream, stereo Opus (the synthetic helper plays a tone).
    let mut sound = Connection::connect(agent.local_addr, &h, Some(&peer.fingerprint), StreamKind::Sound, Some("s1")).await.unwrap();
    let mut saw_stereo = false;
    let mut blocks = 0;
    while blocks < 5 {
        match sound.recv_frame().await.unwrap().expect("sound stream open") {
            Frame::Text(t) => saw_stereo |= matches!(MediaText::from_json(&t), Some(MediaText::Audio { ref codec, rate: 48000, channels: 2 }) if codec == "opus"),
            Frame::Binary(b) => {
                assert!(saw_stereo, "audio config first");
                assert_eq!(media::parse_header(&b).unwrap().kind, FrameKind::Opus);
                blocks += 1;
            }
        }
    }

    // The tester's click (scripted by the synthetic input log) arrives stamped on the agent clock.
    let t = c.recv_until(|m| if let Message::InputEvent { t, kind: InputKind::Click, .. } = m { Some(*t) } else { None }).await.unwrap();
    assert!(t >= started_at);

    // Marks: begin, more points, end, then clear.
    c.send(&Message::MarkBegin { id: "m1".into(), tool: Tool::Arrow, color: "#FF3B30".into(), points: vec![Point { x: 0.25, y: 0.5 }, Point { x: 0.75, y: 0.5 }] }).await.unwrap();
    c.send(&Message::MarkPoints { id: "m1".into(), points: vec![Point { x: 1.0, y: 1.0 }] }).await.unwrap();
    c.send(&Message::MarkEnd { id: "m1".into() }).await.unwrap();

    // Take control: denied-or-started answers come back; input only acts inside start..end.
    c.send(&Message::ControlClick { x: 0.1, y: 0.1, button: MouseButton::Left, action: ButtonAction::Click, modifiers: vec![] }).await.unwrap(); // before start: ignored
    c.send(&Message::ControlStart { control_id: "c1".into() }).await.unwrap();
    c.recv_until(|m| matches!(m, Message::ControlStarted { control_id } if control_id == "c1").then_some(())).await.unwrap();
    c.send(&Message::ControlClick { x: 0.5, y: 0.25, button: MouseButton::Left, action: ButtonAction::Click, modifiers: vec![] }).await.unwrap();
    c.send(&Message::ControlKey { key: "Return".into(), down: true, modifiers: vec!["shift".into()] }).await.unwrap();
    c.send(&Message::ControlEnd { control_id: Some("c1".into()) }).await.unwrap();

    // Talk-back: the standard Opus silence packet reaches the helper's speaker and decodes.
    c.send(&Message::TalkOn {}).await.unwrap();
    let mut talk = Connection::connect(agent.local_addr, &h, Some(&peer.fingerprint), StreamKind::Talk, Some("s1")).await.unwrap();
    tokio::time::sleep(Duration::from_millis(200)).await;
    talk.send_frame(&Frame::Binary(media::encode_frame(FrameKind::Opus, 1_000, &[0xF8, 0xFF, 0xFE]))).await.unwrap();
    tokio::time::sleep(Duration::from_millis(300)).await;
    c.send(&Message::TalkOff {}).await.unwrap();
    c.send(&Message::MarkClear {}).await.unwrap();
    tokio::time::sleep(Duration::from_millis(300)).await;

    c.send(&Message::SessionStop { session_id: "s1".into() }).await.unwrap();
    c.recv_until(|m| matches!(m, Message::SessionStopped { .. }).then_some(())).await.unwrap();
    tokio::time::sleep(Duration::from_millis(300)).await;
    agent.shutdown().await;

    // Everything the helper printed is already out (it writes unbuffered); stop it and read its report.
    // (The agent keeps a finished helper connection open until its runtime ends, so the helper's own
    // exit-on-close path is covered by HelperLinkTests, not here.)
    child.kill().ok();
    child.wait().ok();
    let report = lines.join().unwrap();
    let events: Vec<&str> = report.iter().filter_map(|v| v["event"].as_str()).collect();

    // Marks reached the overlay and were painted by Greenroom's model.
    let updates: Vec<&Value> = report.iter().filter(|v| v["event"] == "overlay.update").collect();
    assert!(updates.len() >= 3, "begin, points, then clear: {events:?}");
    let first = &updates[0]["marks"][0];
    assert_eq!((first["id"].as_str(), first["tool"].as_str(), first["color"].as_str(), first["count"].as_u64()), (Some("m1"), Some("arrow"), Some("#FF3B30"), Some(2)));
    let last_after_points = &updates[1]["marks"][0];
    assert_eq!(last_after_points["count"], 3);
    let far: Vec<f64> = last_after_points["last"].as_array().unwrap().iter().map(|n| n.as_f64().unwrap()).collect();
    assert_eq!(far, vec![1440.0, 900.0], "unit (1,1) is the display's far corner, in points");
    assert_eq!(updates[0]["painted"], 1);
    assert!(updates.last().unwrap()["marks"].as_array().unwrap().is_empty(), "mark.clear empties the overlay");
    assert!(events.contains(&"overlay.show") && events.contains(&"overlay.hide"));

    // Take control: the click before control.start never acted; the one inside did, as the display's pixel; keys too.
    let injected: Vec<&str> = report.iter().filter(|v| v["event"] == "inject").filter_map(|v| v["action"].as_str()).collect();
    assert!(injected.iter().any(|a| a.contains("720.0, 225.0")), "click at 0.5,0.25 of 1440x900: {injected:?}");
    assert!(!injected.iter().any(|a| a.contains("144.0, 90.0")), "input before control.start is ignored: {injected:?}");
    assert!(injected.iter().any(|a| a.starts_with("key(code: 36, down: true")), "{injected:?}");

    // Talk-back played and decoded.
    let played = report.iter().find(|v| v["event"] == "speaker.play").expect("the speaker was given the talk packet");
    assert_eq!(played["bytes"], 3);
    assert!(matches!(played["decodedSamples"].as_i64(), Some(840) | Some(960)));
    assert!(events.contains(&"speaker.start") && events.contains(&"speaker.stop"));
}
