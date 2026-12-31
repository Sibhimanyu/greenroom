//! `grlab-helper --selftest`: the real controller, media engine, framing, converters and Opus against a fake service
//! in this process, with synthetic devices and recorders in place of the overlay, input and system threads. No pipe
//! and no Windows API (the test browser and the screen are pretend too; the last line but one says what this PC itself
//! has, by name only). Prints `SELFTEST {json}` lines; exits non-zero when something does not arrive.

use std::sync::mpsc::{channel, Sender};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use anyhow::{anyhow, bail, Result};
use serde_json::{json, Value};
use tokio::io::{AsyncWriteExt, DuplexStream};
use tokio::sync::mpsc::unbounded_channel;

use crate::activity::{self, synthetic::OneButton};
use crate::controller::{Controller, Host};
use crate::input::InputCmd;
use crate::ipc::{encode, read_frame, Frame, Permissions};
use crate::media::{self, audio::OpusOut, synthetic::Synthetic, wire};
use crate::selftest_line;
use crate::ui::UiCmd;
use crate::web;

type Seen = Arc<Mutex<Vec<String>>>;
type Matches = Box<dyn Fn(&Frame) -> bool + Send>;

/// Stands in for a module thread: remembers and prints what it was sent.
fn recorder<T: std::fmt::Debug + Send + 'static>(name: &'static str, seen: Seen) -> Sender<T> {
    let (tx, rx) = channel::<T>();
    std::thread::spawn(move || {
        for cmd in rx {
            let text = format!("{cmd:?}");
            selftest_line(json!({"event": name, "cmd": text}));
            seen.lock().unwrap().push(format!("{name} {text}"));
        }
    });
    tx
}

struct Service {
    link: DuplexStream,
}

impl Service {
    async fn send(&mut self, message: Value) -> Result<()> {
        Ok(self.link.write_all(&encode(&Frame::Text(message.to_string()))).await?)
    }

    async fn forward(&mut self, message: Value) -> Result<()> {
        self.send(json!({"type": "forward", "message": message})).await
    }

    /// Reads until every wanted thing has been seen, in any order.
    async fn expect(&mut self, what: &str, mut wanted: Vec<(&'static str, Matches)>) -> Result<()> {
        let all = async {
            while !wanted.is_empty() {
                let frame = read_frame(&mut self.link).await?.ok_or_else(|| anyhow!("the helper closed the link"))?;
                wanted.retain(|(name, matches)| {
                    let found = matches(&frame);
                    if found {
                        selftest_line(json!({"event": "got", "what": name}));
                    }
                    !found
                });
            }
            Ok::<(), anyhow::Error>(())
        };
        let done = tokio::time::timeout(Duration::from_secs(10), all).await;
        match done {
            Ok(result) => result,
            Err(_) => bail!("{what}: never got {}", wanted.iter().map(|w| w.0).collect::<Vec<_>>().join(", ")),
        }
    }
}

fn text(wanted: Value) -> Matches {
    Box::new(move |f| {
        let Frame::Text(t) = f else { return false };
        let Ok(got) = serde_json::from_str::<Value>(t) else { return false };
        contains(&got, &wanted)
    })
}

/// Every field named in `wanted` is in `got` with that value.
fn contains(got: &Value, wanted: &Value) -> bool {
    match (got, wanted) {
        (Value::Object(g), Value::Object(w)) => w.iter().all(|(k, v)| g.get(k).is_some_and(|x| contains(x, v))),
        _ => got == wanted,
    }
}

fn media_frame(stream: u8, kind: u8) -> Matches {
    Box::new(move |f| matches!(f, Frame::Binary(b) if b.first() == Some(&stream) && wire::parse(&b[1..]).is_some_and(|(k, t, _)| k == kind && t >= 48_000_000)))
}

fn state(device: &str, status: &str) -> Matches {
    text(json!({"type": "capture.state", "device": device, "status": status}))
}

fn stream_text(stream: &str, kind: &str) -> Matches {
    text(json!({"type": "stream.text", "stream": stream, "text": {"type": kind}}))
}

pub async fn run() -> Result<()> {
    let seen: Seen = Arc::default();
    let (outbox, mut queued) = unbounded_channel();
    let media = media::spawn(outbox.clone(), Box::new(Synthetic));
    let host = Host { display: (2880, 1800), uid: 0, permissions: || Permissions { screen: true, camera: true, mic: true, accessibility: true, input: true } };
    let profiles = std::env::temp_dir().join(format!("grlab-selftest-{}", std::process::id()));
    let open: Arc<AtomicBool> = Arc::default();
    let browser = web::spawn(outbox.clone(), Box::new(web::synthetic::Fake { root: profiles.clone(), open: open.clone() }));
    let activity = activity::spawn(outbox.clone(), Arc::new(|| Box::new(OneButton)));
    let tester = activity.clone();
    let mut controller = Controller::new(outbox, media, recorder::<UiCmd>("ui", seen.clone()), recorder::<InputCmd>("input", seen.clone()), recorder::<Value>("system", seen.clone()), browser, activity, host);
    let (near, far) = tokio::io::duplex(1 << 16);
    let helper = tokio::spawn(async move { controller.serve(near, &mut queued).await });
    let mut service = Service { link: far };

    script(&mut service).await?;
    web_and_activity(&mut service, &tester, &open).await?;
    let left = std::fs::read_dir(&profiles).map(|d| d.count()).unwrap_or(0);
    let _ = std::fs::remove_dir_all(&profiles);
    if left != 0 {
        bail!("a test profile was left behind");
    }
    this_pc();

    drop(service);
    tokio::time::timeout(Duration::from_secs(5), helper).await??;
    selftest_line(json!({"event": "link.closed"}));
    tokio::time::sleep(Duration::from_millis(200)).await;
    let seen = seen.lock().unwrap().join("\n");
    for wanted in [
        "input LogStart", "input ControlStart", "input Host", "input ControlEnd", "input LogStop", "ui PairingShow", "ui PairingUpdate",
        "ui PairingHide", "ui Indicator(Some", "ui Indicator(None)", "ui Identify", "ui DeviceState", "ui Host", "system Object", "set_volume", "power.lock",
    ] {
        if !seen.contains(wanted) {
            bail!("nothing received: {wanted}");
        }
    }
    if seen.contains("ui SetupShow") {
        bail!("the set-up window opened during a session");
    }
    Ok(())
}

/// What this PC itself has: names only, nothing on its screen is read.
fn this_pc() {
    let browser = web::real_launcher().browser().map(|b| b.kind.name);
    #[cfg(windows)]
    let automation = activity::windows::automation_works();
    #[cfg(not(windows))]
    let automation = false;
    selftest_line(json!({"event": "this_pc", "browser": browser, "ui_automation": automation}));
}

fn relayed(wanted: Value) -> Matches {
    text(json!({"type": "relay", "message": wanted}))
}

async fn web_and_activity(service: &mut Service, tester: &activity::Activity, open: &AtomicBool) -> Result<()> {
    service.send(json!({"type": "capture.start", "session_id": "s2", "screen": false, "camera": false, "mic": false, "fps": 30, "max_dimension": null, "agent_clock_us": 48_300_000u64})).await?;
    service.expect("app", vec![("activity app", relayed(json!({"type": "activity.event", "kind": "app", "id": "pretend.exe"})))]).await?;
    tester.click(100, 100, 1, 48_400_000);
    service.expect("element", vec![("activity element", relayed(json!({"type": "activity.event", "kind": "element", "role": "button", "t": 48_400_000u64})))]).await?;

    service.send(json!({"type": "web.launch", "test_id": "w1"})).await?;
    service.expect("launch", vec![("web launched", text(json!({"type": "web.launched", "test_id": "w1", "port": 51234})))]).await?;
    open.store(false, Ordering::SeqCst);
    service.expect("closed", vec![("web exited", text(json!({"type": "web.exited", "test_id": "w1"})))]).await?;
    service.send(json!({"type": "web.launch", "test_id": "w2"})).await?;
    service.expect("launch", vec![("web launched again", text(json!({"type": "web.launched", "test_id": "w2"})))]).await?;
    service.send(json!({"type": "web.quit", "test_id": "w2"})).await?;
    service.send(json!({"type": "capture.stop"})).await?;
    for _ in 0..100 {
        if !open.load(Ordering::SeqCst) {
            return Ok(());
        }
        tokio::time::sleep(Duration::from_millis(20)).await;
    }
    bail!("web.quit did not end the browser")
}

async fn script(service: &mut Service) -> Result<()> {
    service.send(json!({"type": "service.hello", "v": 1})).await?;
    service
        .expect("hello", vec![
            ("helper.hello", text(json!({"type": "helper.hello", "v": 1, "display_width": 2880}))),
            ("helper.permissions", text(json!({"type": "helper.permissions", "camera": true}))),
        ])
        .await?;

    service.send(json!({"type": "capture.start", "session_id": "s1", "screen": true, "camera": true, "mic": true, "fps": 30, "max_dimension": 1920, "agent_clock_us": 48_300_000u64, "sound": true})).await?;
    service
        .expect("capture", vec![
            ("screen running", state("screen", "running")),
            ("camera running", state("camera", "running")),
            ("mic running", state("mic", "running")),
            ("sound running", state("sound", "running")),
            ("screen config", text(json!({"type": "stream.text", "stream": "screen", "text": {"type": "config", "codec": "avc1.64001f", "width": 1280, "height": 800}}))),
            ("camera config", stream_text("camera", "config")),
            ("mic audio", stream_text("mic", "audio")),
            ("sound audio", text(json!({"type": "stream.text", "stream": "sound", "text": {"type": "audio", "channels": 2}}))),
            ("screen key frame", media_frame(1, wire::H264_KEY)),
            ("screen delta frame", media_frame(1, wire::H264_DELTA)),
            ("camera key frame", media_frame(2, wire::H264_KEY)),
            ("mic opus", media_frame(3, wire::OPUS)),
            ("sound opus", media_frame(5, wire::OPUS)),
        ])
        .await?;

    service.send(json!({"type": "keyframe", "stream": "screen"})).await?;
    service.expect("keyframe", vec![("forced key frame", media_frame(1, wire::H264_KEY))]).await?;

    service.forward(json!({"type": "mark.begin", "id": "m1", "tool": "pen", "color": "#FF3B30", "points": [{"x": 0.1, "y": 0.2}]})).await?;
    service.forward(json!({"type": "pointer.move", "x": 0.5, "y": 0.25})).await?;
    service.forward(json!({"type": "gaze.calibrate", "calibration_id": "g1", "points": [{"x": 0.5, "y": 0.5}], "dwell_ms": 1500})).await?;
    service.forward(json!({"type": "control.start", "control_id": "c1"})).await?;
    service.forward(json!({"type": "control.click", "x": 0.5, "y": 0.25, "button": "left", "action": "click"})).await?;
    service.forward(json!({"type": "control.end", "control_id": "c1"})).await?;
    service.forward(json!({"type": "device.set_volume", "level": 0.5, "muted": false})).await?;
    service.forward(json!({"type": "command", "request_id": "r1", "name": "power.lock"})).await?;

    service.forward(json!({"type": "talk.on"})).await?;
    service.expect("talk", vec![("speaker running", state("speaker", "running"))]).await?;
    let tone: Vec<f32> = (0..960).map(|i| (i as f32 * 440.0 * std::f32::consts::TAU / 48_000.0).sin() * 0.3).collect();
    let packet = OpusOut::new(1, 32_000).and_then(|mut o| o.encode(&tone)).ok_or_else(|| anyhow!("Opus did not encode"))?;
    let mut body = vec![4u8];
    body.extend(wire::frame(wire::OPUS, 1, &packet));
    service.link.write_all(&encode(&Frame::Binary(body))).await?;
    service.forward(json!({"type": "talk.off"})).await?;
    service.expect("talk off", vec![("speaker stopped", state("speaker", "stopped"))]).await?;

    service.send(json!({"type": "pairing.show", "code": "123456", "host_name": "Control room A", "expires_at": 1_766_400_000u64})).await?;
    service.send(json!({"type": "pairing.update", "state": "wrong_code", "tries_left": 2})).await?;
    service.send(json!({"type": "pairing.hide"})).await?;
    service.send(json!({"type": "identify", "device_name": "Lab-04", "tester_label": "Tester 2"})).await?;
    service.send(json!({"type": "device.state", "name": "Lab-04", "paired": true})).await?;
    service.send(json!({"type": "indicator", "state": "recording", "streams": ["screen"]})).await?;
    service.send(json!({"type": "setup.show"})).await?;

    service.send(json!({"type": "capture.stop"})).await?;
    service
        .expect("stop", vec![("screen stopped", state("screen", "stopped")), ("camera stopped", state("camera", "stopped")), ("mic stopped", state("mic", "stopped")), ("sound stopped", state("sound", "stopped"))])
        .await?;

    service.send(json!({"type": "capture.start", "session_id": "p1", "screen": true, "camera": false, "mic": false, "fps": 3, "max_dimension": 640, "agent_clock_us": 48_300_000u64, "preview": true})).await?;
    service
        .expect("preview", vec![("preview config", text(json!({"type": "stream.text", "stream": "screen", "text": {"width": 640, "height": 400}}))), ("preview frame", media_frame(1, wire::H264_KEY))])
        .await?;
    service.send(json!({"type": "capture.stop"})).await?;
    service.send(json!({"type": "host.gone"})).await?;
    service.expect("preview stop", vec![("screen stopped", state("screen", "stopped"))]).await?;
    Ok(())
}
