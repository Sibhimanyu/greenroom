//! Recording to disk (`src/record/`) with synthetic frames: H.264 and Opus that ffmpeg makes from test patterns and tones,
//! handed to the recorder as the helper would, then the package read back with ffprobe and ffmpeg.
//!
//! Tests that need ffmpeg skip without it. The one that checks sound needs the real converter too: LABHELPER_BIN.
//! Everything is under a temporary folder; nothing is captured from this computer.

#![cfg(unix)]

use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

use labagent::helper_ipc::MediaStream;
use labagent::media::{self, FrameKind, MediaText};
use labagent::protocol::StreamKind;
use labagent::record::{HelperTool, MediaTool, Options, Recorder, StartRequest, Want};
use serde_json::{json, Value};

const ZERO: u64 = 10_000_000;

fn has_ffmpeg() -> bool {
    let ok = Command::new("ffmpeg").arg("-version").output().is_ok_and(|o| o.status.success());
    if !ok {
        eprintln!("skipped: no ffmpeg");
    }
    ok
}

fn helper() -> Option<PathBuf> {
    let p = std::env::var_os("LABHELPER_BIN").map(PathBuf::from);
    if p.is_none() {
        eprintln!("skipped: LABHELPER_BIN is not set");
    }
    p
}

fn run(program: &str, args: &[&str]) -> Vec<u8> {
    let o = Command::new(program).args(args).output().expect(program);
    assert!(o.status.success(), "{program} {args:?}: {}", String::from_utf8_lossy(&o.stderr));
    o.stdout
}

/// Sound that is not sound: enough for the recorder's own tests, which never decode it.
struct FakeTool;
impl MediaTool for FakeTool {
    fn aac(&self, _input: &Path, output: &Path, channels: u16, samples: u64) -> Result<(), String> {
        let au: &[u8] = if channels == 1 { &[0x00, 0xC8, 0x00, 0x80, 0x23, 0x80] } else { &[0x21, 0x10, 0x04, 0x60, 0x8C, 0x1C] };
        let mut out = 0u32.to_be_bytes().to_vec();
        for _ in 0..samples.div_ceil(1024) {
            out.extend((au.len() as u32).to_be_bytes());
            out.extend(au);
        }
        std::fs::write(output, out).map_err(|e| e.to_string())
    }
    fn thumbnail(&self, _video: &Path, output: &Path, _seconds: f64) -> Result<(), String> {
        std::fs::write(output, b"jpg").map_err(|e| e.to_string())
    }
}

struct Clip {
    avcc: Vec<u8>,
    width: u32,
    height: u32,
    /// `(key, AVCC access unit)`.
    units: Vec<(bool, Vec<u8>)>,
}

/// H.264 as the helper sends it: no B-frames, length-prefixed, a key frame every second.
fn clip(dir: &Path, filter: &str, width: u32, height: u32) -> Clip {
    let out = dir.join(format!("{width}x{height}.h264"));
    run("ffmpeg", &["-y", "-v", "error", "-f", "lavfi", "-i", filter, "-pix_fmt", "yuv420p", "-c:v", "libx264", "-preset", "ultrafast", "-bf", "0", "-g", "30", "-keyint_min", "30",
        "-sc_threshold", "0", "-x264-params", "aud=1:repeat-headers=1:annexb=1", "-f", "h264", out.to_str().unwrap()]);
    let bytes = std::fs::read(out).unwrap();
    let mut nals = Vec::new();
    let mut i = 0;
    let mut start = None;
    while i + 3 <= bytes.len() {
        if bytes[i..i + 3] == [0, 0, 1] {
            if let Some(s) = start {
                let end = if bytes[i - 1] == 0 { i - 1 } else { i };
                nals.push(&bytes[s..end]);
            }
            start = Some(i + 3);
            i += 3;
        } else {
            i += 1;
        }
    }
    nals.push(&bytes[start.unwrap()..]);
    let (mut sps, mut pps, mut units, mut unit, mut key) = (Vec::new(), Vec::new(), Vec::new(), Vec::new(), false);
    for n in nals {
        match n[0] & 0x1F {
            9 => {
                if !unit.is_empty() {
                    units.push((key, std::mem::take(&mut unit)));
                    key = false;
                }
            }
            7 => sps = n.to_vec(),
            8 => pps = n.to_vec(),
            t @ (1 | 5) => {
                key |= t == 5;
                unit.extend((n.len() as u32).to_be_bytes());
                unit.extend(n);
            }
            _ => {}
        }
    }
    units.push((key, unit));
    Clip { avcc: media::build_avcc(&[sps], &[pps], 4).unwrap(), width, height, units }
}

/// 20 ms Opus packets out of an Ogg file.
fn opus(dir: &Path, name: &str, filter: &str, channels: &str) -> Vec<Vec<u8>> {
    let out = dir.join(format!("{name}.ogg"));
    run("ffmpeg", &["-y", "-v", "error", "-f", "lavfi", "-i", filter, "-ar", "48000", "-ac", channels, "-c:a", "libopus", "-frame_duration", "20", "-page_duration", "20000", out.to_str().unwrap()]);
    let b = std::fs::read(out).unwrap();
    let (mut at, mut packets, mut packet) = (0, Vec::new(), Vec::new());
    while at + 27 <= b.len() {
        assert_eq!(&b[at..at + 4], b"OggS");
        let n = b[at + 26] as usize;
        let table = b[at + 27..at + 27 + n].to_vec();
        at += 27 + n;
        for len in table {
            packet.extend(&b[at..at + len as usize]);
            at += len as usize;
            if len < 255 {
                packets.push(std::mem::take(&mut packet));
            }
        }
    }
    packets.split_off(2) // the two Ogg headers
}

struct Rig {
    dir: tempfile::TempDir,
    now: Arc<AtomicU64>,
    free: Arc<AtomicU64>,
    recorder: Arc<Recorder>,
}

fn rig(change: impl FnOnce(&mut Options)) -> Rig {
    let dir = tempfile::tempdir().unwrap();
    let now = Arc::new(AtomicU64::new(ZERO));
    let free = Arc::new(AtomicU64::new(100_000_000_000));
    let (n, f) = (now.clone(), free.clone());
    let mut o = Options::new(dir.path().join("recordings"), Arc::new(move || n.load(Ordering::SeqCst)));
    o.free_bytes = Arc::new(move |_| Some(f.load(Ordering::SeqCst)));
    o.tool = Some(Arc::new(FakeTool));
    o.finish_margin = 0;
    o.check_every = Duration::from_millis(30);
    change(&mut o);
    Rig { dir, now, free, recorder: Recorder::new(o) }
}

impl Rig {
    fn start(&self, take: u32, want: Want) {
        let request = StartRequest { session: "s1".into(), take, name: Some("Checkout".into()), want };
        self.recorder.start(&request, "This Mac", "abc123", 1_700_000_000_000, true).unwrap();
    }

    fn config(&self, stream: StreamKind, clip: &Clip) {
        self.recorder.config(stream, &MediaText::config("avc1.64001f", clip.width, clip.height, &clip.avcc));
    }

    /// One frame at `ms` after the take's zero.
    fn send(&self, stream: MediaStream, kind: FrameKind, ms: u64, data: &[u8]) -> Option<StreamKind> {
        self.now.fetch_max(ZERO + ms * 1000, Ordering::SeqCst);
        self.recorder.frame(stream, &Arc::new(media::encode_frame(kind, ZERO + ms * 1000, data)))
    }

    fn video(&self, stream: MediaStream, clip: &Clip, i: usize, ms: u64) -> Option<StreamKind> {
        let (key, data) = &clip.units[i];
        self.send(stream, if *key { FrameKind::H264Key } else { FrameKind::H264Delta }, ms, data)
    }

    fn settle(&self) -> Value {
        let until = Instant::now() + Duration::from_secs(60);
        loop {
            let s = self.recorder.state();
            if s["recording"] == false && s["finishing"].as_array().unwrap().is_empty() {
                return s;
            }
            assert!(Instant::now() < until, "{s}");
            std::thread::sleep(Duration::from_millis(20));
        }
    }

    fn package(&self) -> PathBuf {
        self.dir.path().join("recordings/s1/package")
    }

    fn json(&self, path: &str) -> Value {
        serde_json::from_slice(&std::fs::read(self.package().join(path)).unwrap_or_else(|e| panic!("{path}: {e}"))).unwrap()
    }
}

/// The frames ffmpeg decodes, each `(seconds, width, height)`; any decode error fails.
fn frames(path: &Path) -> Vec<(f64, u64, u64)> {
    let o = Command::new("ffprobe").args(["-v", "error", "-select_streams", "v:0", "-show_entries", "frame=pts_time,width,height", "-of", "json"]).arg(path).output().unwrap();
    assert!(o.status.success() && o.stderr.is_empty(), "{}: {}", path.display(), String::from_utf8_lossy(&o.stderr));
    let v: Value = serde_json::from_slice(&o.stdout).unwrap();
    v["frames"].as_array().unwrap().iter().map(|f| (f["pts_time"].as_str().unwrap().parse().unwrap(), f["width"].as_u64().unwrap(), f["height"].as_u64().unwrap())).collect()
}

fn probe(path: &Path) -> Value {
    serde_json::from_slice(&run("ffprobe", &["-v", "error", "-show_entries", "format=duration:stream=codec_name,codec_type,width,height,channels,duration,nb_frames", "-of", "json", path.to_str().unwrap()])).unwrap()
}

fn seconds(path: &Path) -> f64 {
    probe(path)["format"]["duration"].as_str().unwrap().parse().unwrap()
}

/// `moov` comes before `mdat`.
fn moov_first(path: &Path) -> bool {
    let b = std::fs::read(path).unwrap();
    let mut at = 0;
    while at + 8 <= b.len() {
        match &b[at + 4..at + 8] {
            b"moov" => return true,
            b"mdat" => return false,
            _ => at += u32::from_be_bytes(b[at..at + 4].try_into().unwrap()).max(8) as usize,
        }
    }
    false
}

/// The first moment the decoded sound is loud.
fn onset(path: &Path) -> f64 {
    let raw = run("ffmpeg", &["-v", "error", "-i", path.to_str().unwrap(), "-map", "0:a:0", "-ac", "1", "-ar", "48000", "-f", "s16le", "-"]);
    let at = raw.as_chunks::<2>().0.iter().position(|s| i16::from_le_bytes(*s).unsigned_abs() > 1000).expect("a tone");
    at as f64 / 48_000.0
}

/// The first moment the picture is white.
fn flash(path: &Path) -> f64 {
    let raw = run("ffmpeg", &["-v", "error", "-i", path.to_str().unwrap(), "-map", "0:v:0", "-fps_mode", "passthrough", "-vf", "scale=1:1,format=gray", "-f", "rawvideo", "-"]);
    let at = raw.iter().position(|p| *p > 128).expect("a white picture");
    frames(path)[at].0
}

const BLACK_THEN_WHITE: &str = "color=c=black:s=640x360:r=30:d=4,drawbox=c=white:t=fill:enable='gte(t,2)'";

#[test]
fn a_take_becomes_the_package_and_picture_and_sound_stay_together() {
    let (true, Some(bin)) = (has_ffmpeg(), helper()) else { return };
    let r = rig(|o| o.tool = Some(Arc::new(HelperTool::new(bin))));
    let screen = clip(r.dir.path(), BLACK_THEN_WHITE, 640, 360);
    let camera = clip(r.dir.path(), "testsrc2=s=320x240:r=30:d=3", 320, 240);
    // A tone from the second second on, in the microphone and in the machine's sound.
    let tone = "aevalsrc='if(gte(t,2),0.5*sin(2*PI*440*t),0)':s=48000:d=4";
    let mic = opus(r.dir.path(), "mic", tone, "1");
    let sound = opus(r.dir.path(), "sound", tone, "2");

    r.start(1, Want::default());
    r.config(StreamKind::Screen, &screen);
    r.config(StreamKind::Camera, &camera);
    r.recorder.web("w1", "https://example.com/", &json!({"t": ZERO, "kind": "visit.start", "visit": "v1", "url": "https://example.com/"}));
    r.recorder.activity(json!({"t": ZERO + 100_000, "kind": "app", "app": "Safari"}));
    for i in 0..screen.units.len() {
        let ms = i as u64 * 1000 / 30;
        r.video(MediaStream::Screen, &screen, i, ms);
        // The camera starts a second late.
        if i >= 30 && i - 30 < camera.units.len() {
            r.video(MediaStream::Camera, &camera, i - 30, ms);
        }
    }
    for (i, p) in mic.iter().enumerate().take(200) {
        // Two packets swapped and one missing: placed by their times, the gap silent.
        let i = match i { 10 => 11, 11 => 10, i => i };
        if i != 50 {
            r.send(MediaStream::Mic, FrameKind::Opus, i as u64 * 20, if i == 10 || i == 11 { &mic[i] } else { p });
        }
    }
    for (i, p) in sound.iter().enumerate().take(200) {
        r.send(MediaStream::Sound, FrameKind::Opus, i as u64 * 20, p);
    }
    r.recorder.input(json!({"type": "input.event", "t": ZERO + 1_000_000, "kind": "click", "x": 0.5, "y": 0.5, "button": "left"}));
    r.now.store(ZERO + 4_000_000, Ordering::SeqCst);
    r.recorder.stop().unwrap();
    let state = r.settle();
    assert_eq!(state["last"]["problems"], json!([]), "{state}");

    let p = r.package();
    let manifest = r.json("lab-web.json");
    let take = &manifest["takes"][0];
    assert_eq!((take["no"].as_u64(), take["name"].as_str(), take["seconds"].as_f64(), take["log"].as_str()), (Some(1), Some("Checkout"), Some(4.0), Some("Take 1.lab.json")));
    let device = &take["devices"][0];
    assert_eq!((device["name"].as_str(), device["screen"].as_str(), device["camera"].as_str()), (Some("This Mac"), Some("web/Take 1 - This Mac.mp4"), Some("web/cameras/Take 1 - This Mac.mp4")));
    assert_eq!(device["mic"], json!({"path": "Take 1 voices/This Mac mic.m4a", "offset": 0.0}));
    assert!(device.get("sound").is_none(), "it is inside the screen's file");
    for (key, file) in [("pointer", "Take 1.This Mac.pointer.json"), ("events", "Take 1.This Mac.events.json"), ("web", "Take 1.This Mac.web.json"), ("activity", "Take 1.This Mac.activity.json")] {
        assert_eq!(device["data"][key], file);
        r.json(file);
    }
    assert!(p.join("thumbnail.jpg").metadata().unwrap().len() > 500);
    assert!(p.join("Take 1 voices/voices.json").exists());
    for name in ["web/Take 1 - This Mac.mp4", "web/cameras/Take 1 - This Mac.mp4", "Take 1 voices/This Mac mic.m4a"] {
        let path = p.join(name);
        assert!(moov_first(&path), "{name}");
        assert!((seconds(&path) - 4.0).abs() < 0.05, "{name}: {}", seconds(&path));
        println!("{name}: {}", probe(&path));
        use std::os::unix::fs::PermissionsExt;
        assert_eq!(path.metadata().unwrap().permissions().mode() & 0o777, 0o600);
    }
    let screen_file = p.join("web/Take 1 - This Mac.mp4");
    assert_eq!(frames(&screen_file).len(), 120);
    assert_eq!(frames(&p.join("web/cameras/Take 1 - This Mac.mp4")).len(), 90);
    let (white, heard, mic_heard) = (flash(&screen_file), onset(&screen_file), onset(&p.join("Take 1 voices/This Mac mic.m4a")));
    println!("white at {white:.3} s, the machine's sound at {heard:.3} s, the microphone at {mic_heard:.3} s (all sent at 2.000)");
    for t in [white, heard, mic_heard] {
        assert!((t - 2.0).abs() < 0.045, "{t}");
    }
    // Nothing raw is left, and no live log went into the package.
    assert!(!r.dir.path().join("recordings/s1/raw").exists());
    assert!(!walk(&p).iter().any(|f| f.ends_with(".jsonl") || f.contains(".tmp-")), "{:?}", walk(&p));
    for f in walk(&p) {
        println!("{:>8}  {f}", p.join(&f).metadata().unwrap().len());
    }
}

fn walk(root: &Path) -> Vec<String> {
    let mut out = Vec::new();
    let mut todo = vec![root.to_path_buf()];
    while let Some(d) = todo.pop() {
        for e in std::fs::read_dir(d).unwrap().flatten() {
            if e.path().is_dir() {
                todo.push(e.path());
            } else {
                out.push(e.path().strip_prefix(root).unwrap().to_string_lossy().into_owned());
            }
        }
    }
    out.sort();
    out
}

#[test]
fn a_screen_that_changes_size_and_frames_out_of_order_still_play() {
    if !has_ffmpeg() {
        return;
    }
    let r = rig(|_| {});
    let wide = clip(r.dir.path(), "testsrc2=s=640x360:r=30:d=2", 640, 360);
    let narrow = clip(r.dir.path(), "testsrc2=s=480x360:r=30:d=2", 480, 360);
    r.start(1, Want { camera: false, mic: false, sound: false, ..Want::default() });
    // A delta frame before any key frame is left out, and a key frame is asked for.
    assert_eq!(r.send(MediaStream::Screen, FrameKind::H264Delta, 0, &wide.units[1].1), Some(StreamKind::Screen));
    r.config(StreamKind::Screen, &wide);
    for i in 0..60 {
        // One stamp goes backwards; decode order is kept.
        let ms = if i == 20 { 500 } else { i as u64 * 1000 / 30 };
        r.video(MediaStream::Screen, &wide, i, ms);
    }
    r.config(StreamKind::Screen, &narrow);
    for i in 0..60 {
        r.video(MediaStream::Screen, &narrow, i, 2000 + i as u64 * 1000 / 30);
    }
    r.now.store(ZERO + 4_000_000, Ordering::SeqCst);
    r.recorder.stop().unwrap();
    assert_eq!(r.settle()["last"]["dropped"]["screen"], 0);
    let file = r.package().join("web/Take 1 - This Mac.mp4");
    let decoded = frames(&file);
    assert_eq!(decoded.len(), 120);
    assert!(decoded.windows(2).all(|w| w[1].0 > w[0].0));
    assert_eq!((decoded[0].1, decoded[59].1, decoded[60].1, decoded[119].1), (640, 640, 480, 480));
    if let Some(bin) = helper() {
        // Apple's own reader, on both sizes.
        for (at, name) in [(0.5, "a.jpg"), (3.0, "b.jpg")] {
            HelperTool::new(bin.clone()).thumbnail(&file, &r.dir.path().join(name), at).unwrap();
            assert!(r.dir.path().join(name).metadata().unwrap().len() > 500);
        }
    }
    // For a look in a browser.
    if let Some(keep) = std::env::var_os("GRLAB_KEEP_SIZE_CHANGE") {
        std::fs::copy(&file, keep).unwrap();
    }
}

#[test]
fn a_pause_is_taken_out_of_the_take() {
    if !has_ffmpeg() {
        return;
    }
    let r = rig(|_| {});
    let c = clip(r.dir.path(), "testsrc2=s=320x240:r=30:d=4", 320, 240);
    r.start(1, Want::default());
    r.config(StreamKind::Screen, &c);
    for i in 0..30 {
        r.video(MediaStream::Screen, &c, i, i as u64 * 1000 / 30);
    }
    r.now.store(ZERO + 1_000_000, Ordering::SeqCst);
    r.recorder.pause().unwrap();
    assert_eq!(r.recorder.state()["paused"], true);
    for i in 30..60 {
        r.video(MediaStream::Screen, &c, i, i as u64 * 1000 / 30);
    }
    r.now.store(ZERO + 2_500_000, Ordering::SeqCst);
    assert_eq!(r.recorder.resume().unwrap(), [StreamKind::Screen, StreamKind::Camera]);
    // Delta frames wait for a key frame (number 90).
    for i in 75..120 {
        r.video(MediaStream::Screen, &c, i, i as u64 * 1000 / 30);
    }
    r.now.store(ZERO + 4_000_000, Ordering::SeqCst);
    assert_eq!(r.recorder.state()["seconds"], 2.5);
    r.recorder.stop().unwrap();
    r.settle();
    let decoded = frames(&r.package().join("web/Take 1 - This Mac.mp4"));
    assert_eq!(decoded.len(), 60);
    assert!((decoded[30].0 - 1.5).abs() < 0.01, "{:?}", decoded[30]);
    let take = r.json("lab-web.json")["takes"][0].clone();
    assert_eq!(take["seconds"], 2.5);
    let kinds: Vec<String> = r.json("Take 1.lab.json").as_array().unwrap().iter().map(|e| e["kind"].as_str().unwrap().into()).collect();
    assert_eq!(kinds, ["recording.start", "input.state", "recording.pause", "recording.resume", "recording.stop"]);
}

#[test]
fn a_full_disk_and_a_slow_one_cost_recorded_frames_only() {
    if !has_ffmpeg() {
        return;
    }
    let faults = Arc::new(labagent::record::Faults::default());
    let f = faults.clone();
    let r = rig(|o| {
        o.faults = f;
        o.queue_limit = 256 * 1024;
    });
    let c = clip(r.dir.path(), "testsrc2=s=640x360:r=30:d=6", 640, 360);
    r.start(1, Want::default());
    r.config(StreamKind::Screen, &c);
    let wait = || std::thread::sleep(Duration::from_millis(150));
    for i in 0..30 {
        r.video(MediaStream::Screen, &c, i, i as u64 * 1000 / 30);
    }
    wait();
    faults.disk_full.store(true, Ordering::SeqCst);
    for i in 30..60 {
        r.video(MediaStream::Screen, &c, i, i as u64 * 1000 / 30);
    }
    wait();
    faults.disk_full.store(false, Ordering::SeqCst);
    let full = r.recorder.state()["dropped"]["screen"].as_u64().unwrap();
    assert!(full >= 30, "{full}");
    // Room again: nothing goes in before a key frame.
    for i in 60..120 {
        r.video(MediaStream::Screen, &c, i, i as u64 * 1000 / 30);
    }
    wait();
    // A disk that takes 200 ms a write: handing frames over never waits for it.
    faults.write_delay_ms.store(200, Ordering::SeqCst);
    let began = Instant::now();
    for i in 120..180 {
        r.video(MediaStream::Screen, &c, i, i as u64 * 1000 / 30);
    }
    let took = began.elapsed();
    assert!(took < Duration::from_millis(500), "the live path waited: {took:?}");
    let slow = r.recorder.state()["dropped"]["screen"].as_u64().unwrap() - full;
    assert!(slow > 0, "the queue is bounded");
    faults.write_delay_ms.store(0, Ordering::SeqCst);
    r.recorder.stop().unwrap();
    let state = r.settle();
    let dropped = state["last"]["dropped"]["screen"].as_u64().unwrap();
    let kept = frames(&r.package().join("web/Take 1 - This Mac.mp4")).len() as u64;
    println!("180 frames: {kept} kept, {dropped} counted as dropped ({full} to the full disk, {slow} to the slow one)");
    assert_eq!(kept + dropped, 180);
}

#[test]
fn the_disk_rules() {
    if !has_ffmpeg() {
        return;
    }
    let r = rig(|_| {});
    let c = clip(r.dir.path(), "testsrc2=s=320x240:r=30:d=1", 320, 240);
    let request = StartRequest { session: "s1".into(), take: 1, name: None, want: Want::default() };
    r.free.store(4_999_999_999, Ordering::SeqCst);
    assert!(r.recorder.start(&request, "Mac", "a", 0, true).unwrap_err().contains("5 GB"));
    assert!(!r.recorder.is_recording());
    r.free.store(9_000_000_000, Ordering::SeqCst);
    let stopped = Arc::new(AtomicU64::new(0));
    let s = stopped.clone();
    r.recorder.on_auto_stop(move || {
        s.fetch_add(1, Ordering::SeqCst);
    });
    r.recorder.start(&request, "Mac", "a", 0, true).unwrap();
    assert_eq!(r.recorder.state()["disk_low"], true);
    r.config(StreamKind::Screen, &c);
    for i in 0..30 {
        r.video(MediaStream::Screen, &c, i, i as u64 * 1000 / 30);
    }
    std::thread::sleep(Duration::from_millis(200));
    assert!(r.recorder.is_recording(), "warned, not stopped");
    r.free.store(2_000_000_000, Ordering::SeqCst);
    let state = r.settle();
    assert_eq!((state["last"]["stopped_by_disk"].as_bool(), stopped.load(Ordering::SeqCst)), (Some(true), 1), "{state}");
    assert_eq!(frames(&r.package().join("web/Take 1 - Mac.mp4")).len(), 30);
}

#[test]
fn takes_share_a_package_and_only_delete_removes_one() {
    if !has_ffmpeg() {
        return;
    }
    let r = rig(|_| {});
    let c = clip(r.dir.path(), "testsrc2=s=320x240:r=30:d=1", 320, 240);
    for take in [1, 10] {
        r.now.store(ZERO, Ordering::SeqCst);
        r.start(take, Want::default());
        r.config(StreamKind::Screen, &c);
        for i in 0..30 {
            r.video(MediaStream::Screen, &c, i, i as u64 * 1000 / 30);
        }
        assert!(r.recorder.delete("s1", take).unwrap_err().contains("being recorded"));
        r.recorder.stop().unwrap();
        r.settle();
    }
    assert!(r.recorder.start(&StartRequest { session: "s1".into(), take: 1, name: None, want: Want::default() }, "Mac", "a", 0, true).unwrap_err().contains("already used"));
    for bad in ["..", "a/b", ""] {
        assert!(r.recorder.start(&StartRequest { session: bad.into(), take: 2, name: None, want: Want::default() }, "Mac", "a", 0, true).is_err());
        assert!(r.recorder.delete(bad, 1).is_err());
    }
    assert_eq!(r.recorder.list().as_array().unwrap().iter().map(|t| (t["take"].as_u64().unwrap(), t["state"].as_str().unwrap().to_string())).collect::<Vec<_>>(), [(1, "finished".to_string()), (10, "finished".to_string())]);
    r.recorder.delete("s1", 1).unwrap();
    assert_eq!(r.json("lab-web.json")["takes"].as_array().unwrap().len(), 1);
    let left = walk(&r.package());
    assert!(left.iter().all(|f| !f.contains("Take 1.") && !f.contains("Take 1 ")), "{left:?}");
    assert!(left.iter().any(|f| f == "web/Take 10 - This Mac.mp4") && left.iter().any(|f| f == "thumbnail.jpg"), "{left:?}");
    r.recorder.delete("s1", 10).unwrap();
    assert!(!r.dir.path().join("recordings/s1").exists());
    assert!(r.recorder.delete("s1", 10).is_err());
}

#[test]
fn what_cannot_be_converted_stays_and_is_finished_later() {
    if !has_ffmpeg() {
        return;
    }
    let r = rig(|o| o.tool = None);
    let c = clip(r.dir.path(), "testsrc2=s=320x240:r=30:d=1", 320, 240);
    r.start(1, Want::default());
    r.config(StreamKind::Screen, &c);
    for i in 0..30 {
        r.video(MediaStream::Screen, &c, i, i as u64 * 1000 / 30);
    }
    for i in 0..50 {
        r.send(MediaStream::Mic, FrameKind::Opus, i * 20, &[1, 2, 3]);
    }
    r.recorder.stop().unwrap();
    let state = r.settle();
    assert!(state["last"]["error"].as_str().unwrap().contains("converter"), "{state}");
    assert_eq!(r.recorder.list()[0]["state"], "unfinished");
    assert!(r.dir.path().join("recordings/s1/raw/Take 1/screen.rec").exists());

    // The same folder, later, with a converter.
    let n = r.now.clone();
    let mut o = Options::new(r.dir.path().join("recordings"), Arc::new(move || n.load(Ordering::SeqCst)));
    o.tool = Some(Arc::new(FakeTool));
    o.finish_margin = 0;
    let later = Recorder::new(o);
    let done = later.finish_pending();
    assert_eq!(done[0]["problems"], json!([]), "{done:?}");
    assert_eq!(later.list()[0]["state"], "finished");
    assert_eq!(frames(&r.package().join("web/Take 1 - This Mac.mp4")).len(), 30);
}

/// `FakeTool` that fails while told to, so a take stays unfinished long enough to be damaged.
struct Switched(Arc<std::sync::atomic::AtomicBool>);
impl MediaTool for Switched {
    fn aac(&self, input: &Path, output: &Path, channels: u16, samples: u64) -> Result<(), String> {
        if self.0.load(Ordering::SeqCst) {
            return Err("off".into());
        }
        FakeTool.aac(input, output, channels, samples)
    }
    fn thumbnail(&self, video: &Path, output: &Path, seconds: f64) -> Result<(), String> {
        FakeTool.thumbnail(video, output, seconds)
    }
}

impl Rig {
    fn raw(&self, take: u32) -> PathBuf {
        self.dir.path().join(format!("recordings/s1/raw/Take {take}"))
    }

    /// Screen (three key frames) and microphone, three seconds.
    fn three_seconds(&self, take: u32, screen: &Clip) {
        self.now.store(ZERO, Ordering::SeqCst);
        self.start(take, Want { camera: false, sound: false, ..Want::default() });
        self.config(StreamKind::Screen, screen);
        for i in 0..90 {
            self.video(MediaStream::Screen, screen, i, i as u64 * 1000 / 30);
            self.send(MediaStream::Mic, FrameKind::Opus, i as u64 * 1000 / 30, &[0xF8; 64]);
        }
        self.now.store(ZERO + 3_000_000, Ordering::SeqCst);
        self.recorder.stop().unwrap();
    }
}

/// Flips bytes in the middle of a file.
fn damage(path: &Path) {
    let mut b = std::fs::read(path).unwrap();
    let mid = b.len() * 45 / 100;
    b[mid..mid + 4].iter_mut().for_each(|x| *x ^= 0x5A);
    std::fs::write(path, b).unwrap();
}

#[test]
fn pictures_with_no_readable_settings_are_kept_and_not_tried_again() {
    if !has_ffmpeg() {
        return;
    }
    let r = rig(|_| {});
    let c = clip(r.dir.path(), "testsrc2=s=320x240:r=30:d=2", 320, 240);
    r.start(1, Want { mic: false, sound: false, ..Want::default() });
    r.recorder.config(StreamKind::Screen, &MediaText::Config { codec: "avc1.64001f".into(), width: 320, height: 240, description: "not base64!".into() });
    r.config(StreamKind::Camera, &c);
    for i in 0..60 {
        r.video(MediaStream::Screen, &c, i, i as u64 * 1000 / 30);
        r.video(MediaStream::Camera, &c, i, i as u64 * 1000 / 30);
    }
    r.now.store(ZERO + 2_000_000, Ordering::SeqCst);
    r.recorder.stop().unwrap();
    let state = r.settle();
    assert_eq!(state["last"]["kept"], json!(["screen.rec"]), "{state}");
    assert!(state["last"]["problems"][0].as_str().unwrap().starts_with("screen: "), "{state}");
    assert!(r.raw(1).join("screen.rec").metadata().unwrap().len() > 1000);
    assert!(!r.raw(1).join("camera.rec").exists(), "what went into the package is gone");
    assert!(r.package().join("web/cameras/Take 1 - This Mac.mp4").exists());
    assert!(!r.package().join("web/Take 1 - This Mac.mp4").exists());
    let list = r.recorder.list();
    assert_eq!((list.as_array().unwrap().len(), list[0]["state"].as_str()), (1, Some("finished")));
    assert_eq!(list[0]["kept"], json!(["screen.rec"]));
    assert!(r.recorder.finish_pending().is_empty(), "not tried again");
    assert!(r.raw(1).join("screen.rec").exists());
    r.recorder.delete("s1", 1).unwrap();
    assert!(!r.raw(1).exists());
}

#[test]
fn damage_in_the_middle_of_a_file_is_told_and_the_file_is_kept() {
    if !has_ffmpeg() {
        return;
    }
    let off = Arc::new(std::sync::atomic::AtomicBool::new(true));
    let tool = off.clone();
    let r = rig(|o| o.tool = Some(Arc::new(Switched(tool))));
    let c = clip(r.dir.path(), "testsrc2=s=320x240:r=30:d=3", 320, 240);
    for (take, file) in [(1, "screen.rec"), (2, "mic.rec"), (3, "events.rec")] {
        off.store(true, Ordering::SeqCst);
        r.three_seconds(take, &c);
        let state = r.settle();
        assert_eq!(state["last"]["error"], "off", "{state}");
        if file == "events.rec" {
            // It holds only the stop: give it something before that to damage.
            let stop = std::fs::read(r.raw(take).join(file)).unwrap();
            let mut many = stop.repeat(5);
            many.extend(&stop);
            std::fs::write(r.raw(take).join(file), many).unwrap();
        }
        damage(&r.raw(take).join(file));
        off.store(false, Ordering::SeqCst);
        let done = r.recorder.finish_pending();
        assert_eq!(done.len(), 1, "{done:?}");
        let problems = done[0]["problems"].to_string();
        let name = file.trim_end_matches(".rec");
        assert!(problems.contains(&format!("{name}: part of it is damaged")), "{problems}");
        assert!(r.raw(take).join(file).exists(), "{file}");
        // With damaged events the pauses are in doubt, so everything stays.
        let all = file == "events.rec";
        assert_eq!(r.raw(take).join("screen.rec").exists(), all || file == "screen.rec");
        assert_eq!(r.raw(take).join("mic.rec").exists(), all || file == "mic.rec");
        // What could be read is in the package, and plays.
        let decoded = frames(&r.package().join(format!("web/Take {take} - This Mac.mp4")));
        if file == "screen.rec" {
            // Past the damage, from the next key frame on.
            assert!(decoded.len() >= 45 && decoded.len() < 90 && decoded.last().unwrap().0 > 2.8, "{}", decoded.len());
        } else {
            assert_eq!(decoded.len(), 90);
        }
        assert!(r.package().join(format!("Take {take} voices/This Mac mic.m4a")).exists());
        assert!(r.recorder.finish_pending().is_empty());
    }
}

#[test]
fn a_config_lost_to_a_full_disk_is_written_again_before_the_next_key_frame() {
    if !has_ffmpeg() {
        return;
    }
    let faults = Arc::new(labagent::record::Faults::default());
    let f = faults.clone();
    let r = rig(|o| o.faults = f);
    let wide = clip(r.dir.path(), "testsrc2=s=640x360:r=30:d=1", 640, 360);
    let narrow = clip(r.dir.path(), "testsrc2=s=480x360:r=30:d=3", 480, 360);
    let wait = || std::thread::sleep(Duration::from_millis(150));
    r.start(1, Want { camera: false, mic: false, sound: false, ..Want::default() });
    r.config(StreamKind::Screen, &wide);
    for i in 0..30 {
        r.video(MediaStream::Screen, &wide, i, i as u64 * 1000 / 30);
    }
    wait();
    // The new size arrives while nothing can be written, and so does its first key frame.
    faults.disk_full.store(true, Ordering::SeqCst);
    r.config(StreamKind::Screen, &narrow);
    for i in 0..15 {
        r.video(MediaStream::Screen, &narrow, i, 1000 + i as u64 * 1000 / 30);
    }
    wait();
    faults.disk_full.store(false, Ordering::SeqCst);
    for i in 15..90 {
        r.video(MediaStream::Screen, &narrow, i, 1000 + i as u64 * 1000 / 30);
    }
    r.now.store(ZERO + 4_000_000, Ordering::SeqCst);
    r.recorder.stop().unwrap();
    let state = r.settle();
    assert_eq!(state["last"]["kept"], json!([]), "{state}");
    let decoded = frames(&r.package().join("web/Take 1 - This Mac.mp4"));
    // 30 wide, then narrow from its second key frame.
    assert_eq!(decoded.len(), 90);
    assert_eq!((decoded[29].1, decoded[30].1, decoded[89].1), (640, 480, 480));
}

#[test]
fn a_resume_that_could_not_be_written_is_written_later() {
    if !has_ffmpeg() {
        return;
    }
    let faults = Arc::new(labagent::record::Faults::default());
    let f = faults.clone();
    let r = rig(|o| o.faults = f);
    let c = clip(r.dir.path(), "testsrc2=s=320x240:r=30:d=6", 320, 240);
    let wait = || std::thread::sleep(Duration::from_millis(150));
    r.start(1, Want { camera: false, mic: false, sound: false, ..Want::default() });
    r.config(StreamKind::Screen, &c);
    for i in 0..30 {
        r.video(MediaStream::Screen, &c, i, i as u64 * 1000 / 30);
    }
    r.now.store(ZERO + 1_000_000, Ordering::SeqCst);
    r.recorder.pause().unwrap();
    wait();
    faults.disk_full.store(true, Ordering::SeqCst);
    r.now.store(ZERO + 3_000_000, Ordering::SeqCst);
    r.recorder.resume().unwrap();
    wait();
    faults.disk_full.store(false, Ordering::SeqCst);
    for i in 90..150 {
        r.video(MediaStream::Screen, &c, i, i as u64 * 1000 / 30);
    }
    r.now.store(ZERO + 5_000_000, Ordering::SeqCst);
    r.recorder.stop().unwrap();
    let state = r.settle();
    assert_eq!(state["last"]["kept"], json!([]), "{state}");
    assert_eq!(r.json("lab-web.json")["takes"][0]["seconds"], 3.0);
    assert_eq!(frames(&r.package().join("web/Take 1 - This Mac.mp4")).len(), 90);
}

/// Only root can become another account, so here the try fails to start, and the job is done as before.
#[test]
fn a_converter_that_cannot_be_lowered_still_converts() {
    let Some(bin) = helper() else { return };
    let d = tempfile::tempdir().unwrap();
    let (input, out) = (d.path().join("in"), d.path().join("out"));
    std::fs::write(&input, []).unwrap();
    let tool = HelperTool::new(bin).lowered_to(1, 1);
    tool.aac(&input, &out, 2, 4800).unwrap();
    assert!(out.metadata().unwrap().len() > 4);
    assert!(!d.path().join(".probe-in").exists() && !d.path().join(".probe-out").exists());
    // The picture too, of the video the probe itself uses.
    let video = d.path().join("v.mp4");
    std::fs::copy(concat!(env!("CARGO_MANIFEST_DIR"), "/src/record/probe.mp4"), &video).unwrap();
    tool.thumbnail(&video, &d.path().join("t.jpg"), 0.0).unwrap();
    assert!(std::fs::read(d.path().join("t.jpg")).unwrap().starts_with(&[0xFF, 0xD8]));
}

// ---- the crew's voices (CR48) ----

/// `(what was converted, [(milliseconds, the block)])` of each audio track handed to the converter.
type Heard = Arc<std::sync::Mutex<Vec<(String, Vec<(u64, Vec<u8>)>)>>>;

struct Listening(Heard);
impl MediaTool for Listening {
    fn aac(&self, input: &Path, output: &Path, channels: u16, samples: u64) -> Result<(), String> {
        let b = std::fs::read(input).unwrap();
        let (mut at, mut blocks) = (0, Vec::new());
        while at < b.len() {
            let pos = u64::from_be_bytes(b[at..at + 8].try_into().unwrap());
            let len = u32::from_be_bytes(b[at + 8..at + 12].try_into().unwrap()) as usize;
            blocks.push((pos / 48, b[at + 12..at + 12 + len].to_vec()));
            at += 12 + len;
        }
        self.0.lock().unwrap().push((input.file_stem().unwrap().to_string_lossy().into_owned(), blocks));
        FakeTool.aac(input, output, channels, samples)
    }
    fn thumbnail(&self, v: &Path, o: &Path, s: f64) -> Result<(), String> {
        FakeTool.thumbnail(v, o, s)
    }
}

fn listening() -> (Rig, Heard) {
    let heard = Heard::default();
    let tool = heard.clone();
    (rig(move |o| o.tool = Some(Arc::new(Listening(tool)))), heard)
}

impl Rig {
    /// `n` blocks, one every 20 ms from `ms`, stamped on a clock of the speaker's own.
    fn talk(&self, person: &str, ms: u64, n: u64, mark: u8) {
        for i in 0..n {
            self.now.fetch_max(ZERO + (ms + i * 20) * 1000, Ordering::SeqCst);
            self.recorder.talk(person, 7_000_000 + (ms + i * 20) * 1000, &[mark, i as u8]);
        }
    }

    fn end(&self, ms: u64) -> Value {
        self.now.fetch_max(ZERO + ms * 1000, Ordering::SeqCst);
        self.recorder.stop().unwrap();
        self.settle()
    }

    fn voices(&self) -> (Value, Value) {
        let entry = self.json("lab-web.json")["takes"][0].clone();
        (entry["voices"].clone(), self.json("Take 1 voices/voices.json"))
    }
}

#[test]
fn one_talker_gets_a_track_on_the_recordings_clock() {
    let (r, heard) = listening();
    r.start(1, Want::default());
    r.talk("p-1", 1_000, 3, 1);
    r.talk("p-1", 4_000, 2, 1);
    let state = r.end(6_000);
    assert_eq!(state["last"]["problems"], json!([]), "{state}");
    let (crew, list) = r.voices();
    assert_eq!(crew, json!([{"person": "p-1", "name": "Crew", "path": "Take 1 voices/Crew voice 1.m4a", "offset": 0.0}]));
    assert_eq!(list, json!([{"name": "Crew voice 1", "userID": 0, "file": "Crew voice 1.m4a", "firstHeardMs": 1000, "secondsHeard": 0.1, "person": "p-1"}]));
    assert!(r.package().join("Take 1 voices/Crew voice 1.m4a").exists());
    let heard = heard.lock().unwrap();
    assert_eq!(heard[0].1.iter().map(|b| b.0).collect::<Vec<_>>(), [1000, 1020, 1040, 4000, 4020]);
    assert_eq!(heard[0].1[0].1, [1, 0], "the block, without who said it");
    assert!(!r.raw(1).exists());
}

#[test]
fn a_take_without_the_microphone_has_the_crew_and_no_track_of_the_tester() {
    let (r, heard) = listening();
    r.start(1, Want { mic: false, ..Want::default() });
    let mut frame = vec![3u8]; // the capture still sends the microphone, for Listen
    frame.extend([0u8; 16]);
    r.recorder.frame(MediaStream::Mic, &Arc::new(frame));
    r.talk("p-1", 1_000, 3, 1);
    let state = r.end(3_000);
    assert_eq!(state["last"]["problems"], json!([]), "{state}");
    let (crew, _) = r.voices();
    assert_eq!(crew[0]["name"], "Crew");
    assert!(r.json("lab-web.json")["takes"][0]["devices"][0].get("mic").is_none_or(|m| m.is_null()));
    assert_eq!(heard.lock().unwrap().len(), 1, "only the crew's voice was converted");
}

#[test]
fn two_people_one_after_the_other_get_two_tracks() {
    let (r, heard) = listening();
    r.start(1, Want::default());
    r.talk("p-2", 500, 2, 2);
    r.talk("mac", 1_500, 2, 9);
    r.talk("p-1", 2_000, 2, 1);
    r.talk("p-2", 3_000, 1, 2);
    r.end(4_000);
    let (crew, list) = r.voices();
    let paths: Vec<_> = crew.as_array().unwrap().iter().map(|v| (v["person"].clone(), v["name"].clone(), v["path"].clone())).collect();
    assert_eq!(
        paths,
        [
            (json!("p-2"), json!("Crew"), json!("Take 1 voices/Crew voice 1.m4a")),
            (Value::Null, json!("Control room"), json!("Take 1 voices/Control room.m4a")),
            (json!("p-1"), json!("Crew"), json!("Take 1 voices/Crew voice 2.m4a")),
        ]
    );
    assert_eq!(list.as_array().unwrap().len(), 3);
    let heard = heard.lock().unwrap();
    assert_eq!(heard[0].1.iter().map(|b| (b.0, b.1[0])).collect::<Vec<_>>(), [(500, 2), (520, 2), (3000, 2)]);
    assert_eq!(heard[2].1.iter().map(|b| (b.0, b.1[0])).collect::<Vec<_>>(), [(2000, 1), (2020, 1)]);
}

#[test]
fn talk_across_a_pause_leaves_the_pause_out() {
    let (r, heard) = listening();
    r.start(1, Want::default());
    r.talk("p-1", 1_000, 2, 1);
    r.now.store(ZERO + 2_000_000, Ordering::SeqCst);
    r.recorder.pause().unwrap();
    r.talk("p-1", 3_000, 5, 1);
    r.now.store(ZERO + 5_000_000, Ordering::SeqCst);
    r.recorder.resume().unwrap();
    r.talk("p-1", 5_000, 2, 1);
    let state = r.end(6_000);
    assert_eq!(state["last"]["problems"], json!([]), "{state}");
    // Three seconds were paused, so what came at 5 s is at 2 s of the take.
    assert_eq!(heard.lock().unwrap()[0].1.iter().map(|b| b.0).collect::<Vec<_>>(), [1000, 1020, 2000, 2020]);
}

#[test]
fn a_crash_in_the_middle_keeps_the_talk() {
    let (r, _) = listening();
    r.start(1, Want::default());
    r.talk("p-1", 1_000, 10, 1);
    // What is on the disk when the power goes: the raw folder as it is now.
    let raw = r.raw(1);
    let until = Instant::now() + Duration::from_secs(20);
    while std::fs::metadata(raw.join("talk.rec")).map_or(0, |m| m.len()) < 10 * 20 {
        assert!(Instant::now() < until);
        std::thread::sleep(Duration::from_millis(20));
    }
    let (after, heard) = listening();
    let copy = after.raw(1);
    std::fs::create_dir_all(&copy).unwrap();
    for f in std::fs::read_dir(&raw).unwrap().flatten() {
        std::fs::copy(f.path(), copy.join(f.file_name())).unwrap();
    }
    let done = after.recorder.finish_pending();
    assert_eq!(done[0]["problems"], json!([]), "{done:?}");
    assert_eq!(after.voices().0[0]["person"], "p-1");
    assert_eq!(heard.lock().unwrap()[0].1.len(), 10);
}

#[test]
fn no_talk_adds_nothing() {
    let (r, heard) = listening();
    // Before the take, and after it: not recorded.
    r.talk("p-1", 0, 3, 1);
    r.start(1, Want::default());
    r.end(2_000);
    r.talk("p-1", 3_000, 3, 1);
    assert!(r.json("lab-web.json")["takes"][0].get("voices").is_none());
    assert!(!r.package().join("Take 1 voices").exists());
    assert!(heard.lock().unwrap().is_empty());
}
