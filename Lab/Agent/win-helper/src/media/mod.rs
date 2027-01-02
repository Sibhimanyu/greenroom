//! Capture and encoding (owner: helper-core). One thread owns the session's sources and the talk-back speaker; each
//! source runs its own thread and writes through its sink (`sink.rs`) straight to the Outbox.
//!
//! `win/`: Windows.Graphics.Capture (or DXGI desktop duplication), Media Foundation camera and H.264, WASAPI
//! microphone, loopback (`sound`) and speaker. `annexb.rs`, `audio.rs`, `convert.rs`, `rules.rs`, `wire.rs` are pure
//! and tested on any OS; `synthetic.rs` stands in for the devices in `--selftest`.

pub mod annexb;
pub mod audio;
pub mod convert;
pub mod rules;
pub mod sink;
pub mod synthetic;
#[cfg(windows)]
pub mod win;
pub mod wire;

use std::collections::{HashMap, HashSet};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{channel, Receiver, RecvTimeoutError, Sender};
use std::sync::Arc;
use std::time::Duration;

use audio::OpusIn;
use sink::{AudioSink, SinkBase, SourceState, VideoSink};

use crate::clock::{now_seconds, AgentClockMap};
use crate::ipc::{CaptureStatus, FromHelper};
use crate::Outbox;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Device {
    Screen,
    Camera,
    Mic,
    Sound,
}

impl Device {
    pub fn name(self) -> &'static str {
        match self {
            Device::Screen => "screen",
            Device::Camera => "camera",
            Device::Mic => "mic",
            Device::Sound => "sound",
        }
    }
    /// The stream byte on the helper link.
    pub fn tag(self) -> u8 {
        match self {
            Device::Screen => 1,
            Device::Camera => 2,
            Device::Mic => 3,
            Device::Sound => 5,
        }
    }
    pub fn from_tag(tag: u8) -> Option<Device> {
        [Device::Screen, Device::Camera, Device::Mic, Device::Sound].into_iter().find(|d| d.tag() == tag)
    }
    pub fn from_name(name: &str) -> Option<Device> {
        [Device::Screen, Device::Camera, Device::Mic, Device::Sound].into_iter().find(|d| d.name() == name)
    }
}

/// What `capture.start` asks of the devices.
#[derive(Debug, Clone)]
pub struct StartCapture {
    pub screen: bool,
    pub camera: bool,
    pub mic: bool,
    pub sound: bool,
    pub fps: u32,
    pub max_dimension: Option<u32>,
    pub clock: AgentClockMap,
}

#[derive(Debug, Clone, Copy)]
pub struct VideoOptions {
    pub fps: u32,
    pub max_dimension: Option<u32>,
}

#[derive(Debug)]
pub enum MediaCmd {
    Start(StartCapture),
    Stop { announce: bool },
    Keyframe(Device),
    /// An encoder's average rate (0: its own).
    Bitrate(Device, u32),
    /// Privacy switches that are on now: whatever was refused starts again.
    Allowed { camera: bool, mic: bool },
    TalkOn,
    TalkOff,
    /// A stream-4 WifiCamWire frame (Opus block).
    TalkFrame(Vec<u8>),
    /// A source speaking (from its sink).
    Source { device: Device, generation: u64, state: SourceState },
}

/// A running capture; dropping it stops it.
pub trait Source: Send {
    fn request_keyframe(&self) {}
    fn set_bitrate(&self, _bps: u32) {}
}

/// The open talk-back path; dropping it closes it. Mono 48 kHz.
pub trait Speaker: Send {
    fn play(&mut self, pcm: &[f32]);
    /// Muted, or the volume all the way down.
    fn silent(&self) -> bool;
}

/// The devices: the real ones, or the selftest's.
pub trait Backend: Send + 'static {
    /// `sink.base.device` says screen or camera.
    fn video(&mut self, options: VideoOptions, sink: VideoSink) -> Box<dyn Source>;
    /// `sink.base.device` says microphone or what the PC plays.
    fn audio(&mut self, sink: AudioSink) -> Box<dyn Source>;
    fn speaker(&mut self) -> Result<Box<dyn Speaker>, String>;
}

#[derive(Clone)]
pub struct MediaHandle {
    pub tx: Sender<MediaCmd>,
}

impl MediaHandle {
    pub fn send(&self, cmd: MediaCmd) {
        let _ = self.tx.send(cmd);
    }
}

pub fn spawn(outbox: Outbox, backend: Box<dyn Backend>) -> MediaHandle {
    let (tx, rx) = channel();
    let events = tx.clone();
    std::thread::Builder::new()
        .name("media".into())
        .spawn(move || Engine::new(outbox, events, backend).run(rx))
        .expect("media thread");
    MediaHandle { tx }
}

/// The real devices of this system.
#[cfg(windows)]
pub fn real_backend() -> Box<dyn Backend> {
    Box::new(win::Windows)
}
/// Only Windows has real devices; elsewhere everything says so (development runs).
#[cfg(not(windows))]
pub fn real_backend() -> Box<dyn Backend> {
    Box::new(Unsupported)
}

#[cfg(not(windows))]
struct Unsupported;
#[cfg(not(windows))]
impl Source for Unsupported {}
#[cfg(not(windows))]
impl Backend for Unsupported {
    fn video(&mut self, _: VideoOptions, sink: VideoSink) -> Box<dyn Source> {
        sink.base.state(SourceState::Unavailable("Capture needs Windows.".into()));
        Box::new(Unsupported)
    }
    fn audio(&mut self, mut sink: AudioSink) -> Box<dyn Source> {
        sink.state(SourceState::Unavailable("Capture needs Windows.".into()));
        Box::new(Unsupported)
    }
    fn speaker(&mut self) -> Result<Box<dyn Speaker>, String> {
        Err("The speaker needs Windows.".into())
    }
}

struct Live {
    source: Box<dyn Source>,
    alive: Arc<AtomicBool>,
}

impl Drop for Live {
    fn drop(&mut self) {
        // The source's late words and frames are ignored from here on.
        self.alive.store(false, Ordering::SeqCst);
    }
}

struct Session {
    start: StartCapture,
    live: HashMap<Device, Live>,
    generation: HashMap<Device, u64>,
    /// Devices that reported `denied`; started again when the switch is turned on.
    refused: HashSet<Device>,
    /// Devices that stopped by themselves and have not come back.
    lost: HashSet<Device>,
    resume: HashMap<Device, rules::ResumeState>,
    retry_at: HashMap<Device, f64>,
}

struct Engine {
    outbox: Outbox,
    events: Sender<MediaCmd>,
    backend: Box<dyn Backend>,
    session: Option<Session>,
    speaker: Option<Box<dyn Speaker>>,
    decoder: Option<OpusIn>,
    talk_on: bool,
    talk_off_at: f64,
    close_speaker_at: Option<f64>,
}

impl Engine {
    fn new(outbox: Outbox, events: Sender<MediaCmd>, backend: Box<dyn Backend>) -> Engine {
        Engine { outbox, events, backend, session: None, speaker: None, decoder: None, talk_on: false, talk_off_at: f64::MIN, close_speaker_at: None }
    }

    fn run(mut self, rx: Receiver<MediaCmd>) {
        loop {
            match rx.recv_timeout(Duration::from_millis(100)) {
                Ok(cmd) => self.handle(cmd),
                Err(RecvTimeoutError::Timeout) => {}
                Err(RecvTimeoutError::Disconnected) => break,
            }
            self.tick();
        }
    }

    fn state(&self, device: &str, status: CaptureStatus, detail: Option<String>, code: Option<&str>, resuming: bool) {
        let message = FromHelper::CaptureState { device: device.into(), status, detail, code: code.map(Into::into), resuming };
        let _ = self.outbox.send(message.outgoing());
    }

    fn handle(&mut self, cmd: MediaCmd) {
        match cmd {
            MediaCmd::Start(start) => self.start(start),
            MediaCmd::Stop { announce } => self.stop(announce),
            MediaCmd::Keyframe(device) => {
                if let Some(live) = self.session.as_ref().and_then(|s| s.live.get(&device)) {
                    live.source.request_keyframe();
                }
            }
            MediaCmd::Bitrate(device, bps) => {
                if let Some(live) = self.session.as_ref().and_then(|s| s.live.get(&device)) {
                    live.source.set_bitrate(bps);
                }
            }
            MediaCmd::Allowed { camera, mic } => {
                let again: Vec<Device> = self.session.iter().flat_map(|s| s.refused.iter().copied()).filter(|d| (*d == Device::Camera && camera) || (*d == Device::Mic && mic)).collect();
                for device in again {
                    if let Some(s) = self.session.as_mut() {
                        s.refused.remove(&device);
                    }
                    self.start_device(device);
                }
            }
            MediaCmd::TalkOn => self.talk_on(),
            MediaCmd::TalkOff => {
                if self.talk_on {
                    self.talk_on = false;
                    self.talk_off_at = now_seconds();
                    self.close_speaker_at = Some(self.talk_off_at + rules::TALK_LINGER_SECONDS);
                    self.state("speaker", CaptureStatus::Stopped, None, None, false);
                }
            }
            MediaCmd::TalkFrame(frame) => {
                let late = now_seconds() - self.talk_off_at < rules::TALK_LATE_SECONDS;
                if !(self.talk_on || late) {
                    return;
                }
                let (Some(speaker), Some(decoder)) = (self.speaker.as_mut(), self.decoder.as_mut()) else { return };
                if let Some((wire::OPUS, _, packet)) = wire::parse(&frame) {
                    if let Some(pcm) = decoder.decode(packet) {
                        speaker.play(pcm);
                    }
                }
            }
            MediaCmd::Source { device, generation, state } => self.source_state(device, generation, state),
        }
    }

    fn tick(&mut self) {
        let now = now_seconds();
        if self.close_speaker_at.is_some_and(|at| now >= at) {
            self.close_speaker_at = None;
            self.speaker = None;
        }
        let due: Vec<Device> = self.session.iter().flat_map(|s| s.retry_at.iter()).filter(|(_, at)| now >= **at).map(|(d, _)| *d).collect();
        for device in due {
            self.start_device(device);
        }
    }

    fn talk_on(&mut self) {
        if self.talk_on {
            return;
        }
        self.close_speaker_at = None;
        if self.speaker.is_none() {
            self.decoder = OpusIn::new();
            let asked = now_seconds();
            let opened = self.backend.speaker();
            eprintln!("talk: speaker ready in {} ms", ((now_seconds() - asked) * 1000.0) as u64);
            match opened {
                Ok(s) => self.speaker = Some(s),
                Err(why) => return self.state("speaker", CaptureStatus::Unavailable, Some(format!("The speaker could not start. {why}")), None, false),
            }
        }
        self.talk_on = true;
        match self.speaker.as_ref().is_some_and(|s| s.silent()) {
            true => self.state("speaker", CaptureStatus::Unavailable, Some(rules::TALK_SILENT_WORDS.into()), None, false),
            false => self.state("speaker", CaptureStatus::Running, Some("Speaker".into()), None, false),
        }
    }

    fn start(&mut self, start: StartCapture) {
        self.stop(false);
        let wanted: Vec<Device> = [(Device::Screen, start.screen), (Device::Camera, start.camera), (Device::Mic, start.mic), (Device::Sound, start.sound)]
            .into_iter()
            .filter_map(|(d, on)| on.then_some(d))
            .collect();
        self.session = Some(Session {
            start,
            live: HashMap::new(),
            generation: HashMap::new(),
            refused: HashSet::new(),
            lost: HashSet::new(),
            resume: HashMap::new(),
            retry_at: HashMap::new(),
        });
        for device in wanted {
            self.start_device(device);
        }
    }

    /// A new source in place of whatever the device had.
    fn start_device(&mut self, device: Device) {
        let Some(s) = self.session.as_mut() else { return };
        s.retry_at.remove(&device);
        s.live.remove(&device);
        let generation = s.generation.entry(device).or_insert(0);
        *generation += 1;
        let alive = Arc::new(AtomicBool::new(true));
        let base = SinkBase { device, generation: *generation, clock: s.start.clock, outbox: self.outbox.clone(), events: self.events.clone(), alive: alive.clone() };
        let options = VideoOptions { fps: s.start.fps, max_dimension: s.start.max_dimension };
        let source = match device {
            Device::Screen => self.backend.video(options, VideoSink::new(base)),
            Device::Camera => self.backend.video(VideoOptions { fps: options.fps, max_dimension: options.max_dimension.map(|m| m.min(1280)) }, VideoSink::new(base)),
            Device::Mic | Device::Sound => self.backend.audio(AudioSink::new(base)),
        };
        s.live.insert(device, Live { source, alive });
    }

    fn source_state(&mut self, device: Device, generation: u64, state: SourceState) {
        let now = now_seconds();
        let Some(s) = self.session.as_mut() else { return };
        if s.generation.get(&device) != Some(&generation) {
            return;
        }
        let was_lost = s.lost.contains(&device);
        let retry = |s: &mut Session| {
            s.live.remove(&device);
            let delay = s.resume.entry(device).or_default().next_delay(now);
            s.retry_at.insert(device, now + delay);
        };
        let name = device.name();
        match state {
            SourceState::Running(detail) => {
                s.lost.remove(&device);
                s.resume.entry(device).or_default().running(now);
                self.state(name, CaptureStatus::Running, Some(detail), was_lost.then_some("resumed"), false);
            }
            SourceState::Denied(detail) => {
                s.refused.insert(device);
                s.live.remove(&device);
                self.state(name, CaptureStatus::Denied, Some(detail), None, false);
            }
            SourceState::Unavailable(detail) | SourceState::Failed(detail) if was_lost => {
                eprintln!("starting {name} again failed: {detail}");
                retry(s);
            }
            SourceState::Unavailable(detail) => {
                s.live.remove(&device);
                self.state(name, CaptureStatus::Unavailable, Some(detail), None, false);
            }
            SourceState::Failed(detail) => {
                s.lost.insert(device);
                retry(s);
                self.state(name, CaptureStatus::Unavailable, Some(detail), Some("failed"), true);
            }
        }
    }

    fn stop(&mut self, announce: bool) {
        if let Some(mut s) = self.session.take() {
            for device in [Device::Screen, Device::Camera, Device::Mic, Device::Sound] {
                let wanted = s.live.remove(&device).is_some() || s.retry_at.contains_key(&device) || s.refused.contains(&device);
                if wanted && announce {
                    self.state(device.name(), CaptureStatus::Stopped, None, None, false);
                }
            }
        }
        if self.talk_on && announce {
            self.state("speaker", CaptureStatus::Stopped, None, None, false);
        }
        self.talk_on = false;
        self.talk_off_at = f64::MIN;
        self.close_speaker_at = None;
        self.speaker = None;
    }
}
