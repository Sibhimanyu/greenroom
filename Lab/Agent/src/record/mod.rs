//! Recording to this computer's own disk (CR32, CR33): a copy of what the helper already sends, kept while it is made and
//! turned into a package (`finish.rs`) afterwards. Nothing is encoded twice.
//!
//! `frame`, `config` and the event calls are on the live path: they only look, count and put into a bounded queue. One
//! writer thread per take does every write, so a slow or full disk costs recorded frames (counted), never the live ones.
//!
//! Nothing here is reachable by a network peer: the agent calls it for its local admin socket. `Command` is the whole
//! of what can be asked, so a signed remote command can carry one later.

pub mod data;
pub mod finish;
pub mod mp4;
pub mod private;
pub mod raw;

use std::collections::{BTreeMap, BTreeSet};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering};
use std::sync::mpsc::{self, RecvTimeoutError};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

use crate::helper_ipc::MediaStream;
use crate::media::{self, FrameKind, MediaText};
use crate::protocol::StreamKind;
pub use finish::TakeMeta;

/// CR33.
pub const REFUSE_BELOW: u64 = 5_000_000_000;
pub const WARN_AT: u64 = 10_000_000_000;
pub const STOP_AT: u64 = 2_000_000_000;

/// Website pages open at once whose state is remembered.
const OPEN_VISITS: usize = 16;

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum Source {
    Screen,
    Camera,
    Mic,
    Sound,
    Events,
    /// What the crew said to the tester (CR48): every talker in one file, each block led by who.
    Talk,
}

impl Source {
    pub fn name(self) -> &'static str {
        match self {
            Source::Screen => "screen",
            Source::Camera => "camera",
            Source::Mic => "mic",
            Source::Sound => "sound",
            Source::Events => "events",
            Source::Talk => "talk",
        }
    }
    pub fn file(self) -> String {
        format!("{}.rec", self.name())
    }
}

/// Makes what only the operating system's codecs can: AAC from Opus, and a picture of a video. On a Mac and on Windows
/// it is the session helper, run as a program (`HelperTool`).
pub trait MediaTool: Send + Sync {
    /// `input`: `u64 sample position (48 kHz) | u32 length | Opus packet` in order. `output`: `u32 priming samples`, then
    /// `u32 length | AAC-LC access unit`, `samples` long plus the priming.
    fn aac(&self, input: &Path, output: &Path, channels: u16, samples: u64) -> Result<(), String>;
    /// A JPEG of `video` at `seconds`.
    fn thumbnail(&self, video: &Path, output: &Path, seconds: f64) -> Result<(), String>;
}

/// The helper as a converter. It is handed an open file to read and one to write and nothing else by name. When the
/// agent is root it is run as an unprivileged account, since what it reads came from the person's session: first on
/// fixed input of the agent's own, and if that does not work there, as the agent itself.
pub struct HelperTool {
    program: PathBuf,
    /// The account to run it as.
    lower: Option<(u32, u32)>,
    /// Whether it works there, for AAC and for the picture.
    works: [std::sync::OnceLock<bool>; 2],
}

/// A 64x64 H.264 MP4 of one frame.
const PROBE_VIDEO: &[u8] = include_bytes!("probe.mp4");

impl HelperTool {
    pub fn new(program: PathBuf) -> HelperTool {
        HelperTool { program, lower: unprivileged(), works: Default::default() }
    }

    /// Another account to try, for tests.
    pub fn lowered_to(mut self, uid: u32, gid: u32) -> HelperTool {
        self.lower = Some((uid, gid));
        self
    }

    fn run(&self, lower: bool, args: &[&str], input: &Path, output: &Path) -> Result<(), String> {
        let open = |e: std::io::Error| format!("a file for the media converter did not open ({})", e.kind());
        let mut command = std::process::Command::new(&self.program);
        command.args(args).stdin(std::fs::File::open(input).map_err(open)?).stdout(private::create(output).map_err(open)?).stderr(std::process::Stdio::null());
        #[cfg(unix)]
        if let Some((uid, gid)) = self.lower.filter(|_| lower) {
            use std::os::unix::process::CommandExt;
            command.uid(uid).gid(gid).current_dir("/");
        }
        #[cfg(not(unix))]
        let _ = lower;
        match command.status() {
            Ok(s) if s.success() && std::fs::metadata(output).is_ok_and(|m| m.len() > 0) => Ok(()),
            Ok(s) => Err(format!("the media converter failed ({s})")),
            Err(e) => Err(format!("the media converter did not start ({})", e.kind())),
        }
    }

    /// Whether this job can be done unprivileged, found out on the agent's own input so that nothing recorded can
    /// decide it. `beside`: a folder to try in.
    fn lowers(&self, job: usize, beside: &Path) -> bool {
        self.lower.is_some()
            && *self.works[job].get_or_init(|| {
                let dir = beside.parent().unwrap_or(Path::new("."));
                let (input, output) = (dir.join(".probe-in"), dir.join(".probe-out"));
                let (bytes, args): (&[u8], &[&str]) = match job {
                    0 => (&[], &["--encode-aac", "-", "-", "2", "4800"]),
                    _ => (PROBE_VIDEO, &["--thumbnail", "-", "-", "0"]),
                };
                let works = std::fs::write(&input, bytes).is_ok() && self.run(true, args, &input, &output).is_ok();
                let _ = std::fs::remove_file(input);
                let _ = std::fs::remove_file(output);
                if !works {
                    log("the media converter does not work as an unprivileged account here: it runs as the service");
                }
                works
            })
    }
}

/// `nobody`, when this is root and could become it.
fn unprivileged() -> Option<(u32, u32)> {
    #[cfg(unix)]
    {
        // Safety: a NUL-terminated name; the record is read at once, before anything else asks.
        unsafe {
            if libc::geteuid() != 0 {
                return None;
            }
            let user = libc::getpwnam(c"nobody".as_ptr());
            (!user.is_null()).then(|| ((*user).pw_uid, (*user).pw_gid))
        }
    }
    #[cfg(not(unix))]
    None
}

impl MediaTool for HelperTool {
    fn aac(&self, input: &Path, output: &Path, channels: u16, samples: u64) -> Result<(), String> {
        let lower = self.lowers(0, output);
        self.run(lower, &["--encode-aac", "-", "-", &channels.to_string(), &samples.to_string()], input, output)
    }
    fn thumbnail(&self, video: &Path, output: &Path, seconds: f64) -> Result<(), String> {
        let lower = self.lowers(1, output);
        self.run(lower, &["--thumbnail", "-", "-", &format!("{seconds:.3}")], video, output)
    }
}

/// A slow or a full disk, for tests. All off in the service.
#[derive(Debug, Default)]
pub struct Faults {
    pub disk_full: AtomicBool,
    pub write_delay_ms: AtomicU64,
    /// What the agent is told is free, instead of asking the disk; 0 asks.
    pub free_bytes: AtomicU64,
    /// How often unfinished takes are tried again; 0 is every minute.
    pub finish_again_ms: AtomicU64,
    /// A start that takes this long.
    pub start_delay_ms: AtomicU64,
    /// Not a disk: a stand-in for Zoho's upload hosts (`upload.rs`). Read only by a debug build.
    pub zoho: std::sync::OnceLock<String>,
}

pub type FreeBytes = Arc<dyn Fn(&Path) -> Option<u64> + Send + Sync>;

#[derive(Clone)]
pub struct Options {
    /// `<root>/<session>/{package,raw,takes}`.
    pub root: PathBuf,
    /// The agent clock.
    pub now: Arc<dyn Fn() -> u64 + Send + Sync>,
    pub free_bytes: FreeBytes,
    /// Makes the folder everything is kept in, closed to other accounts.
    pub prepare_root: fn(&Path) -> std::io::Result<()>,
    pub tool: Option<Arc<dyn MediaTool>>,
    /// Bytes that may wait for the disk.
    pub queue_limit: usize,
    pub check_every: Duration,
    pub sync_every: Duration,
    /// Kept free beyond what finishing needs.
    pub finish_margin: u64,
    pub faults: Arc<Faults>,
}

impl Options {
    pub fn new(root: PathBuf, now: Arc<dyn Fn() -> u64 + Send + Sync>) -> Options {
        Options {
            root,
            now,
            free_bytes: Arc::new(private::free_bytes),
            prepare_root: private::dir,
            tool: None,
            queue_limit: 32 << 20,
            check_every: Duration::from_secs(2),
            sync_every: Duration::from_secs(1),
            finish_margin: 200_000_000,
            faults: Arc::default(),
        }
    }
}

fn yes() -> bool {
    true
}

/// What to record. Left out means yes.
#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
pub struct Want {
    #[serde(default = "yes")]
    pub screen: bool,
    #[serde(default = "yes")]
    pub camera: bool,
    #[serde(default = "yes")]
    pub mic: bool,
    #[serde(default = "yes")]
    pub sound: bool,
}

impl Default for Want {
    fn default() -> Self {
        Want { screen: true, camera: true, mic: true, sound: true }
    }
}

impl Want {
    pub fn has(&self, s: Source) -> bool {
        match s {
            Source::Screen => self.screen,
            Source::Camera => self.camera,
            Source::Mic => self.mic,
            Source::Sound => self.sound,
            Source::Events | Source::Talk => true,
        }
    }
    pub fn any(&self) -> bool {
        self.screen || self.camera || self.mic || self.sound
    }
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Eq)]
pub struct StartRequest {
    /// The folder the take goes into; several takes of one session share a package.
    #[serde(default = "local")]
    pub session: String,
    pub take: u32,
    /// The take's title.
    #[serde(default)]
    pub name: Option<String>,
    #[serde(flatten)]
    pub want: Want,
}

fn local() -> String {
    "local".into()
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Eq)]
#[serde(tag = "cmd")]
pub enum Command {
    #[serde(rename = "record.start")]
    Start(StartRequest),
    #[serde(rename = "record.pause")]
    Pause,
    #[serde(rename = "record.resume")]
    Resume,
    #[serde(rename = "record.stop")]
    Stop,
    #[serde(rename = "record.state")]
    State,
    #[serde(rename = "record.list")]
    List,
    #[serde(rename = "record.delete")]
    Delete { session: String, take: u32 },
    /// Try again to finish what could not be finished.
    #[serde(rename = "record.finish")]
    Finish,
}

fn session_ok(s: &str) -> bool {
    !s.is_empty() && s.len() <= 64 && s.chars().all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_')
}

enum Item {
    Record { source: Source, kind: u8, t: u64, data: Arc<Vec<u8>>, skip: usize },
    Stop { t: u64 },
}

/// What the live path and the writer share about the running take.
#[derive(Default)]
struct Gate {
    queued: AtomicUsize,
    /// Frames and blocks that are not in the recording though they were meant to be: screen, camera, mic, sound, events.
    dropped: [AtomicU64; 6],
    /// Video: a config has arrived.
    configured: [AtomicBool; 2],
    /// Video: nothing but a key frame goes in until one has.
    need_key: [AtomicBool; 2],
    /// Video: that is because something was lost, so what is refused counts.
    lost: [AtomicBool; 2],
    asked: Mutex<[Option<Instant>; 2]>,
    warned: AtomicBool,
}

impl Gate {
    fn drop_one(&self, source: Source) {
        self.dropped[source as usize].fetch_add(1, Ordering::SeqCst);
        if let Source::Screen | Source::Camera = source {
            self.need_key[source as usize].store(true, Ordering::SeqCst);
            self.lost[source as usize].store(true, Ordering::SeqCst);
        }
    }

    fn dropped(&self) -> Value {
        let n = |s: Source| self.dropped[s as usize].load(Ordering::SeqCst);
        let mut out = json!({"screen": n(Source::Screen), "camera": n(Source::Camera), "mic": n(Source::Mic), "sound": n(Source::Sound), "events": n(Source::Events)});
        if n(Source::Talk) > 0 {
            out["talk"] = n(Source::Talk).into();
        }
        out
    }
}

struct Active {
    session: String,
    take: u32,
    want: Want,
    gate: Arc<Gate>,
    tx: mpsc::Sender<Item>,
    zero: u64,
    /// The open pause's start, and the pauses before it added up.
    pause: Option<u64>,
    paused_total: u64,
    /// Who has talked in this take, at most `TALKERS`.
    talkers: Vec<Talker>,
    _awake: crate::awake::AwakeGuard,
}

/// Where one person's talk is on the recording's clock: their own stamps keep the spacing of a press, ours say when it was.
struct Talker {
    person: String,
    sender: u64,
    local: u64,
}

/// The most people a take keeps a track for.
pub const TALKERS: usize = 16;
/// A block whose place by the sender's stamps is this far from when it arrived begins anew: another press.
const TALK_DRIFT: u64 = 300_000;

#[derive(Default)]
struct Visit {
    start: Option<Value>,
    view: Option<Value>,
    layout: Option<Value>,
}

/// What is true now on the computer, recording or not, so a take does not begin blind.
#[derive(Default)]
struct Now {
    /// Website test id and link, and its open pages.
    web: Option<(String, String)>,
    visits: Vec<(String, Visit)>,
    app: Option<Value>,
    idle: Option<Value>,
}

type OnStop = Box<dyn Fn() + Send + Sync>;

pub struct Recorder {
    options: Options,
    active: Mutex<Option<Active>>,
    now_state: Mutex<Now>,
    /// Takes being finished, by (session, take).
    finishing: Mutex<BTreeSet<(String, u32)>>,
    finish_lock: Mutex<()>,
    /// Why each take last could not be finished: said once, not at every try.
    refused: Mutex<BTreeMap<(String, u32), String>>,
    /// How the last take ended.
    last: Mutex<Option<Value>>,
    on_auto_stop: Mutex<Option<OnStop>>,
}

fn log(m: impl AsRef<str>) {
    eprintln!("grlab: recording: {}", m.as_ref());
}

impl Recorder {
    pub fn new(options: Options) -> Arc<Recorder> {
        Arc::new(Recorder { options, active: Mutex::new(None), now_state: Mutex::default(), finishing: Mutex::default(), finish_lock: Mutex::new(()), refused: Mutex::default(), last: Mutex::new(None), on_auto_stop: Mutex::new(None) })
    }

    /// Called when the recorder stops by itself (the disk).
    pub fn on_auto_stop(&self, f: impl Fn() + Send + Sync + 'static) {
        *self.on_auto_stop.lock().unwrap() = Some(Box::new(f));
    }

    pub fn is_recording(&self) -> bool {
        self.active.lock().unwrap().is_some()
    }

    /// Whether anything of this take is on the disk: its number is used, and what is there is kept.
    pub fn has_take(&self, session: &str, take: u32) -> bool {
        let (dir, name) = (self.session_dir(session), finish::take_name(take));
        dir.join("raw").join(&name).exists() || dir.join("takes").join(format!("{name}.json")).exists()
    }

    /// The session and take being recorded now.
    pub fn recording_take(&self) -> Option<(String, u32)> {
        self.active.lock().unwrap().as_ref().map(|a| (a.session.clone(), a.take))
    }

    /// What the running take records.
    pub fn wanted(&self) -> Option<Want> {
        self.active.lock().unwrap().as_ref().map(|a| a.want)
    }

    /// The running take, for the tester's menu bar item.
    pub fn take_now(&self) -> Option<crate::indicator::Take> {
        self.active.lock().unwrap().as_ref().map(|a| crate::indicator::Take { want: a.want, paused: a.pause.is_some() })
    }

    fn session_dir(&self, session: &str) -> PathBuf {
        self.options.root.join(session)
    }

    /// `meta`: the take's zero, clocks and device; its session, take and title come from `request`.
    pub fn start(self: &Arc<Self>, request: &StartRequest, device_name: &str, device_id: &str, wall_ms: u64, input_on: bool) -> Result<(), String> {
        if !session_ok(&request.session) {
            return Err("The session name may use letters, digits, - and _ only (64 at most).".into());
        }
        if request.take == 0 || request.take > 9999 {
            return Err("The take number must be 1 to 9999.".into());
        }
        if !request.want.any() {
            return Err("There is nothing to record.".into());
        }
        std::thread::sleep(Duration::from_millis(self.options.faults.start_delay_ms.load(Ordering::SeqCst)));
        let mut active = self.active.lock().unwrap();
        if active.is_some() {
            return Err("A recording is already running.".into());
        }
        let root = &self.options.root;
        let io = |e: std::io::Error| format!("The recording folder cannot be written ({}).", e.kind());
        (self.options.prepare_root)(root).map_err(io)?;
        match (self.options.free_bytes)(root) {
            Some(free) if free < REFUSE_BELOW => return Err("Less than 5 GB of disk is free. Free some space first.".into()),
            _ => {}
        }
        let session = self.session_dir(&request.session);
        let name = finish::take_name(request.take);
        let dir = session.join("raw").join(&name);
        if dir.exists() || session.join("takes").join(format!("{name}.json")).exists() {
            return Err("That take number is already used in this session.".into());
        }
        private::dir(&dir).map_err(io)?;
        private::dir(&session).map_err(io)?;
        let zero = (self.options.now)();
        let title = request.name.as_ref().map(|n| n.trim().chars().take(80).collect::<String>()).filter(|n| !n.is_empty());
        let meta = TakeMeta { session: request.session.clone(), take: request.take, title, device_name: device_name.into(), device_id: device_id.into(), zero_us: zero, wall_ms, input_on };
        private::write_atomic(&dir.join("meta.json"), &serde_json::to_vec(&meta).map_err(|e| e.to_string())?).map_err(io)?;

        let gate = Arc::new(Gate::default());
        gate.need_key.iter().for_each(|k| k.store(true, Ordering::SeqCst));
        let (tx, rx) = mpsc::channel();
        *active = Some(Active { session: request.session.clone(), take: request.take, want: request.want, gate: gate.clone(), tx, zero, pause: None, paused_total: 0, talkers: Vec::new(), _awake: crate::awake::hold() });
        let me = self.clone();
        let (session_id, take) = (request.session.clone(), request.take);
        std::thread::Builder::new()
            .name("recording".into())
            .spawn(move || me.write_loop(rx, gate, dir, session_id, take))
            .map_err(|e| e.to_string())?;
        self.write_state(active.as_ref().expect("just stored"), zero);
        log(format!("take {take} started"));
        Ok(())
    }

    pub fn pause(&self) -> Result<(), String> {
        let mut active = self.active.lock().unwrap();
        let a = active.as_mut().ok_or("Nothing is being recorded.")?;
        if a.pause.is_some() {
            return Ok(());
        }
        let t = (self.options.now)();
        a.pause = Some(t);
        self.event(a, t, json!({"k": "pause"}));
        Ok(())
    }

    pub fn resume(&self) -> Result<Vec<StreamKind>, String> {
        let mut active = self.active.lock().unwrap();
        let a = active.as_mut().ok_or("Nothing is being recorded.")?;
        let Some(from) = a.pause.take() else { return Ok(Vec::new()) };
        let t = (self.options.now)();
        a.paused_total += t.saturating_sub(from);
        self.event(a, t, json!({"k": "resume"}));
        a.gate.need_key.iter().for_each(|k| k.store(true, Ordering::SeqCst));
        self.write_state(a, t);
        let mut keys = Vec::new();
        keys.extend(a.want.screen.then_some(StreamKind::Screen));
        keys.extend(a.want.camera.then_some(StreamKind::Camera));
        Ok(keys)
    }

    /// Ends the take; it is finished on the writer's thread.
    pub fn stop(&self) -> Result<(), String> {
        // Listed as finishing before it stops being the running one, so nothing else takes it up in between.
        let a = {
            let mut active = self.active.lock().unwrap();
            let a = active.take().ok_or("Nothing is being recorded.")?;
            self.finishing.lock().unwrap().insert((a.session.clone(), a.take));
            a
        };
        let _ = a.tx.send(Item::Stop { t: (self.options.now)() });
        log(format!("take {} stopped", a.take));
        Ok(())
    }

    // ---- the live path ----

    fn push(&self, a: &Active, source: Source, kind: u8, t: u64, data: Arc<Vec<u8>>, skip: usize) -> bool {
        let size = data.len();
        if a.gate.queued.load(Ordering::SeqCst) + size > self.options.queue_limit {
            a.gate.drop_one(source);
            return false;
        }
        a.gate.queued.fetch_add(size, Ordering::SeqCst);
        a.tx.send(Item::Record { source, kind, t, data, skip }).is_ok()
    }

    /// One media frame as the helper sent it. Returns a stream whose encoder should be asked for a key frame.
    pub fn frame(&self, stream: MediaStream, frame: &Arc<Vec<u8>>) -> Option<StreamKind> {
        let active = self.active.lock().unwrap();
        let a = active.as_ref()?;
        let source = match stream {
            MediaStream::Screen => Source::Screen,
            MediaStream::Camera => Source::Camera,
            MediaStream::Mic => Source::Mic,
            MediaStream::Sound => Source::Sound,
            MediaStream::Talk => return None,
        };
        if !a.want.has(source) || a.pause.is_some() {
            return None;
        }
        let h = media::parse_header(frame)?;
        let kind = match (h.kind, source) {
            (FrameKind::H264Key, Source::Screen | Source::Camera) => raw::KEY,
            (FrameKind::H264Delta, Source::Screen | Source::Camera) => raw::DELTA,
            (FrameKind::Opus, Source::Mic | Source::Sound) => raw::OPUS,
            _ => return None,
        };
        let video = matches!(source, Source::Screen | Source::Camera).then_some(source as usize);
        if let Some(v) = video {
            // Nothing can be made of a picture without its settings; they are on their way.
            if kind == raw::KEY && !a.gate.configured[v].load(Ordering::SeqCst) {
                return ask(&a.gate, v);
            }
            if kind == raw::DELTA && a.gate.need_key[v].load(Ordering::SeqCst) {
                if a.gate.lost[v].load(Ordering::SeqCst) {
                    a.gate.dropped[v].fetch_add(1, Ordering::SeqCst);
                }
                return ask(&a.gate, v);
            }
        }
        let pushed = self.push(a, source, kind, h.timestamp_us, frame.clone(), media::HEADER_LEN);
        let v = video?;
        if !pushed {
            return ask(&a.gate, v);
        }
        if kind == raw::KEY {
            a.gate.need_key[v].store(false, Ordering::SeqCst);
            a.gate.lost[v].store(false, Ordering::SeqCst);
        }
        None
    }

    /// A block of a crew member's talk (CR48), accepted for playing. `person` is the server's id for them, or
    /// `finish::MAC`; `at` is the sender's clock in microseconds.
    pub fn talk(&self, person: &str, at: u64, opus: &[u8]) {
        self.talk_held(person, at, 0, opus);
    }

    /// `talk` for a block that arrived `ago` microseconds back and waited for the turn (CR50).
    pub fn talk_held(&self, person: &str, at: u64, ago: u64, opus: &[u8]) {
        let mut active = self.active.lock().unwrap();
        let Some(a) = active.as_mut() else { return };
        if a.pause.is_some() || opus.is_empty() || person.is_empty() || person.len() > 128 {
            return;
        }
        let now = (self.options.now)().saturating_sub(ago);
        let i = match a.talkers.iter().position(|t| t.person == person) {
            Some(i) => i,
            None if a.talkers.len() < TALKERS => {
                a.talkers.push(Talker { person: person.into(), sender: at, local: now });
                a.talkers.len() - 1
            }
            None => return a.gate.drop_one(Source::Talk),
        };
        let who = &mut a.talkers[i];
        let spaced = at.checked_sub(who.sender).and_then(|d| who.local.checked_add(d)).filter(|t| t.abs_diff(now) <= TALK_DRIFT);
        let t = spaced.unwrap_or_else(|| {
            who.sender = at;
            who.local = now;
            now
        });
        let mut data = Vec::with_capacity(1 + person.len() + opus.len());
        data.push(person.len() as u8);
        data.extend(person.as_bytes());
        data.extend(opus);
        self.push(a, Source::Talk, raw::OPUS, t, Arc::new(data), 0);
    }

    /// A video stream's `config`. Kept through a pause: the next frames need it.
    pub fn config(&self, stream: StreamKind, text: &MediaText) {
        let active = self.active.lock().unwrap();
        let Some(a) = active.as_ref() else { return };
        let source = match stream {
            StreamKind::Screen => Source::Screen,
            StreamKind::Camera => Source::Camera,
            _ => return,
        };
        if matches!(text, MediaText::Config { .. }) && a.want.has(source) {
            let t = (self.options.now)();
            // Never dropped: it is small, and every later picture needs it.
            let data = Arc::new(text.to_json().into_bytes());
            a.gate.queued.fetch_add(data.len(), Ordering::SeqCst);
            a.gate.configured[source as usize].store(true, Ordering::SeqCst);
            let _ = a.tx.send(Item::Record { source, kind: raw::CONFIG, t, data, skip: 0 });
        }
    }

    fn event(&self, a: &Active, t: u64, value: Value) {
        let control = matches!(value["k"].as_str(), Some("pause" | "resume"));
        let data = Arc::new(value.to_string().into_bytes());
        if control {
            // Never dropped: without them the take's times would be wrong.
            a.gate.queued.fetch_add(data.len(), Ordering::SeqCst);
            let _ = a.tx.send(Item::Record { source: Source::Events, kind: raw::EVENT, t, data, skip: 0 });
        } else {
            self.push(a, Source::Events, raw::EVENT, t, data, 0);
        }
    }

    fn happened(&self, value: Value) {
        let active = self.active.lock().unwrap();
        if let Some(a) = active.as_ref() {
            self.event(a, (self.options.now)(), value);
        }
    }

    /// An `input.event` as the helper relays it.
    pub fn input(&self, event: Value) {
        if self.active.lock().unwrap().as_ref().is_some_and(|a| a.pause.is_none()) {
            self.happened(json!({"k": "input", "e": event}));
        }
    }

    /// A line of the take's log (`device.lost`, `capture.stopped`, ...).
    pub fn note(&self, kind: &str, payload: Value) {
        self.happened(json!({"k": "log", "kind": kind, "payload": payload}));
    }

    pub fn activity(&self, event: Value) {
        {
            let mut now = self.now_state.lock().unwrap();
            match event["kind"].as_str() {
                Some("app") => now.app = Some(event.clone()),
                Some("idle") => now.idle = Some(event.clone()),
                _ => {}
            }
        }
        if self.active.lock().unwrap().as_ref().is_some_and(|a| a.pause.is_none()) {
            self.happened(json!({"k": "activity", "e": event}));
        }
    }

    /// One event of the website under test, as the engine built it.
    pub fn web(&self, test_id: &str, url: &str, event: &Value) {
        {
            let mut now = self.now_state.lock().unwrap();
            if now.web.as_ref().is_none_or(|w| w.0 != test_id) {
                now.web = Some((test_id.into(), url.into()));
                now.visits.clear();
            }
            let visit = event["visit"].as_str().unwrap_or_default();
            let at = now.visits.iter().position(|v| v.0 == visit);
            match event["kind"].as_str() {
                Some("visit.start") => {
                    now.visits.push((visit.into(), Visit { start: Some(event.clone()), ..Visit::default() }));
                    if now.visits.len() > OPEN_VISITS {
                        now.visits.remove(0);
                    }
                }
                Some("visit.end") => now.visits.retain(|v| v.0 != visit),
                Some("view") if event.get("box").is_none() => at.into_iter().for_each(|i| now.visits[i].1.view = Some(event.clone())),
                Some("layout") => at.into_iter().for_each(|i| now.visits[i].1.layout = Some(event.clone())),
                _ => {}
            }
        }
        if self.active.lock().unwrap().as_ref().is_some_and(|a| a.pause.is_none()) {
            self.happened(json!({"k": "web", "test": test_id, "url": url, "e": event}));
        }
    }

    /// The website test is over: nothing of it is carried into a later take.
    pub fn web_ended(&self) {
        let mut now = self.now_state.lock().unwrap();
        now.web = None;
        now.visits.clear();
    }

    /// The session is over: the helper says its app in front again in the next one.
    pub fn session_ended(&self) {
        self.web_ended();
        let mut now = self.now_state.lock().unwrap();
        now.app = None;
        now.idle = None;
    }

    /// The open pages and the app in front, written as of `at` (Start, and the end of a pause).
    fn write_state(&self, a: &Active, at: u64) {
        let now = self.now_state.lock().unwrap();
        if let Some((test, url)) = &now.web {
            self.event(a, at, json!({"k": "web", "test": test, "url": url, "e": {}}));
            for (_, v) in &now.visits {
                for e in [&v.start, &v.view, &v.layout].into_iter().flatten() {
                    self.event(a, at, json!({"k": "web", "test": test, "url": url, "at": at, "e": e}));
                }
            }
        }
        for e in [&now.app, &now.idle.clone().filter(|i| i["on"] == true)].into_iter().flatten() {
            self.event(a, at, json!({"k": "activity", "at": at, "e": e}));
        }
    }

    // ---- the writer ----

    fn write_loop(self: Arc<Self>, rx: mpsc::Receiver<Item>, gate: Arc<Gate>, dir: PathBuf, session: String, take: u32) {
        let mut files: BTreeMap<Source, raw::Writer> = BTreeMap::new();
        // Video whose last write failed, or whose settings changed: nothing but a key frame follows.
        let mut broken = BTreeSet::new();
        // Each video's latest config, written again before every key frame: one that could not be written, or that damage
        // takes later, is then not missed.
        let mut configs: BTreeMap<Source, Arc<Vec<u8>>> = BTreeMap::new();
        // Pauses and resumes that did not go in: without them the take's times are wrong, so they are tried again.
        let mut owed: Vec<(u64, Arc<Vec<u8>>)> = Vec::new();
        let (mut synced, mut checked) = (Instant::now(), Instant::now());
        let mut told = 0;
        let mut auto = false;
        let stop_t = loop {
            let item = rx.recv_timeout(Duration::from_millis(100));
            match item {
                Ok(Item::Record { source, kind, t, data, skip }) => {
                    let delay = self.options.faults.write_delay_ms.load(Ordering::SeqCst);
                    if delay > 0 {
                        std::thread::sleep(Duration::from_millis(delay));
                    }
                    gate.queued.fetch_sub(data.len(), Ordering::SeqCst);
                    if kind == raw::CONFIG {
                        if configs.insert(source, data.clone()).is_some_and(|before| before != data) {
                            broken.insert(source);
                        }
                        continue;
                    }
                    if broken.contains(&source) && kind == raw::DELTA {
                        gate.drop_one(source);
                        continue;
                    }
                    if let std::collections::btree_map::Entry::Vacant(v) = files.entry(source) {
                        if let Ok(w) = raw::Writer::create(&dir.join(source.file())) {
                            v.insert(w);
                        }
                    }
                    let full = self.options.faults.disk_full.load(Ordering::SeqCst);
                    let control = source == Source::Events && is_pause(&data);
                    let wrote = files.get_mut(&source).map(|w| {
                        if source == Source::Events && !pay(w, &mut owed, full) {
                            return false;
                        }
                        let config = configs.get(&source).filter(|_| kind == raw::KEY);
                        config.is_none_or(|c| w.append(raw::CONFIG, t, c, full).is_ok()) && w.append(kind, t, &data[skip..], full).is_ok()
                    });
                    if wrote != Some(true) && control {
                        owed.push((t, data.clone()));
                    } else if wrote == Some(true) {
                        if kind == raw::KEY {
                            broken.remove(&source);
                        }
                    } else {
                        gate.drop_one(source);
                        if matches!(source, Source::Screen | Source::Camera) {
                            broken.insert(source);
                        }
                    }
                }
                Ok(Item::Stop { t }) => break t,
                Err(RecvTimeoutError::Timeout) => {}
                Err(RecvTimeoutError::Disconnected) => break (self.options.now)(),
            }
            if synced.elapsed() >= self.options.sync_every {
                if let Some(w) = files.get_mut(&Source::Events) {
                    pay(w, &mut owed, self.options.faults.disk_full.load(Ordering::SeqCst));
                }
                files.values_mut().for_each(raw::Writer::sync);
                synced = Instant::now();
                let dropped: u64 = gate.dropped.iter().map(|d| d.load(Ordering::SeqCst)).sum();
                if dropped != told {
                    told = dropped;
                    log(format!("take {take}: {dropped} frames or events could not be written so far"));
                }
            }
            if !auto && checked.elapsed() >= self.options.check_every {
                checked = Instant::now();
                if let Some(free) = (self.options.free_bytes)(&dir) {
                    if free <= WARN_AT && !gate.warned.swap(true, Ordering::SeqCst) {
                        log("the disk has 10 GB or less free");
                    }
                    if free <= STOP_AT {
                        log("the disk has 2 GB or less free: the recording is stopped and saved");
                        auto = true;
                        // Stop sends the last item down this same queue.
                        let mine = self.active.lock().unwrap().as_ref().is_some_and(|a| a.session == session && a.take == take);
                        if mine && self.stop().is_ok() {
                            if let Some(f) = self.on_auto_stop.lock().unwrap().as_ref() {
                                f();
                            }
                        }
                    }
                }
            }
        };
        let stop = Arc::new(json!({"k": "stop"}).to_string().into_bytes());
        if let std::collections::btree_map::Entry::Vacant(v) = files.entry(Source::Events) {
            if let Ok(w) = raw::Writer::create(&dir.join(Source::Events.file())) {
                v.insert(w);
            }
        }
        if let Some(w) = files.get_mut(&Source::Events) {
            let full = self.options.faults.disk_full.load(Ordering::SeqCst);
            pay(w, &mut owed, full);
            let _ = w.append(raw::EVENT, stop_t, &stop, full);
        }
        files.values_mut().for_each(raw::Writer::sync);
        drop(files);
        let outcome = self.finish_one(&session, take);
        let mut last = json!({"session": session, "take": take, "dropped": gate.dropped(), "stopped_by_disk": auto});
        match outcome {
            Ok(done) => {
                last["problems"] = json!(done.problems);
                last["kept"] = json!(done.kept);
            }
            Err(e) => last["error"] = json!(e),
        }
        *self.last.lock().unwrap() = Some(last);
        self.finishing.lock().unwrap().remove(&(session, take));
    }

    fn finish_one(&self, session: &str, take: u32) -> Result<finish::Summary, String> {
        let _one_at_a_time = self.finish_lock.lock().unwrap();
        match finish::finish(&self.options, &self.session_dir(session), take) {
            Ok(s) => {
                self.refused.lock().unwrap().remove(&(session.to_string(), take));
                let kept = if s.kept.is_empty() { "" } else { ", with raw files kept" };
                log(format!("take {take} is finished{kept}"));
                Ok(s)
            }
            Err(e) => {
                if self.refused.lock().unwrap().insert((session.to_string(), take), e.clone()).as_ref() != Some(&e) {
                    log(format!("take {take} could not be finished yet: {e}"));
                }
                Err(e)
            }
        }
    }

    // ---- what is kept ----

    /// `(session, take)` of every take whose raw copy is still there and is not being recorded or finished.
    fn unfinished(&self) -> Vec<(String, u32)> {
        let recording = self.active.lock().unwrap().as_ref().map(|a| (a.session.clone(), a.take));
        let finishing = self.finishing.lock().unwrap().clone();
        let mut out = Vec::new();
        for session in folders(&self.options.root) {
            let done = finish::summaries(&self.session_dir(&session));
            for take in folders(&self.session_dir(&session).join("raw")).iter().filter_map(|n| finish::take_number(n)) {
                let key = (session.clone(), take);
                if Some(&key) != recording.as_ref() && !finishing.contains(&key) && done.get(&take).is_none_or(|s| s.kept.is_empty()) {
                    out.push(key);
                }
            }
        }
        out.sort();
        out
    }

    /// Finishes what a crash, a power cut or a full disk left. Blocks: call it off the runtime.
    pub fn finish_pending(&self) -> Vec<Value> {
        let mut out = Vec::new();
        for (session, take) in self.unfinished() {
            if !self.finishing.lock().unwrap().insert((session.clone(), take)) {
                continue;
            }
            // A take that never got as far as its first line holds nothing.
            let dir = self.session_dir(&session).join("raw").join(finish::take_name(take));
            let outcome = if dir.join("meta.json").exists() || finish::summaries(&self.session_dir(&session)).contains_key(&take) {
                self.finish_one(&session, take).map(|s| s.problems)
            } else {
                let _ = std::fs::remove_dir(&dir);
                Ok(Vec::new())
            };
            out.push(match outcome {
                Ok(problems) => json!({"session": session, "take": take, "problems": problems}),
                Err(e) => json!({"session": session, "take": take, "error": e}),
            });
            self.finishing.lock().unwrap().remove(&(session, take));
        }
        out
    }

    pub fn state(&self) -> Value {
        let finishing: Vec<Value> = self.finishing.lock().unwrap().iter().map(|(s, t)| json!({"session": s, "take": t})).collect();
        let free = (self.options.free_bytes)(&self.options.root);
        let mut out = json!({"recording": false, "finishing": finishing, "free_bytes": free, "disk_low": free.is_some_and(|f| f <= WARN_AT), "last": *self.last.lock().unwrap()});
        if let Some(a) = self.active.lock().unwrap().as_ref() {
            let now = (self.options.now)();
            let paused = a.paused_total + a.pause.map_or(0, |p| now.saturating_sub(p));
            out["recording"] = true.into();
            out["paused"] = a.pause.is_some().into();
            out["session"] = a.session.clone().into();
            out["take"] = a.take.into();
            out["seconds"] = (now.saturating_sub(a.zero + paused) as f64 / 1e6).into();
            out["want"] = json!(a.want);
            out["dropped"] = a.gate.dropped();
        }
        out
    }

    pub fn list(&self) -> Value {
        let recording = self.active.lock().unwrap().as_ref().map(|a| (a.session.clone(), a.take));
        let mut out = Vec::new();
        for session in folders(&self.options.root) {
            let dir = self.session_dir(&session);
            let done = finish::summaries(&dir);
            for (take, s) in &done {
                let mut line = json!({"session": session, "take": take, "state": "finished", "seconds": s.entry["seconds"], "package": dir.join("package")});
                if !s.kept.is_empty() {
                    line["kept"] = json!(s.kept);
                    line["problems"] = json!(s.problems);
                }
                out.push(line);
            }
            for take in folders(&dir.join("raw")).iter().filter_map(|n| finish::take_number(n)).filter(|t| !done.contains_key(t)) {
                let key = (session.clone(), take);
                let state = if Some(&key) == recording.as_ref() {
                    "recording"
                } else if self.finishing.lock().unwrap().contains(&key) {
                    "finishing"
                } else {
                    "unfinished"
                };
                out.push(json!({"session": session, "take": take, "state": state}));
            }
        }
        out.sort_by_key(|v| (v["session"].as_str().unwrap_or_default().to_string(), v["take"].as_u64()));
        json!(out)
    }

    /// Deletes one take, at a person's word only (CR33). Never one being recorded or finished.
    pub fn delete(&self, session: &str, take: u32) -> Result<(), String> {
        if !session_ok(session) {
            return Err("There is no such recording.".into());
        }
        if self.active.lock().unwrap().as_ref().is_some_and(|a| a.session == session && a.take == take) {
            return Err("That take is being recorded. Stop it first.".into());
        }
        let mut finishing = self.finishing.lock().unwrap();
        if !finishing.insert((session.to_string(), take)) {
            return Err("That take is being finished. Try again shortly.".into());
        }
        drop(finishing);
        let result = (|| {
            let _one_at_a_time = self.finish_lock.lock().unwrap();
            let dir = self.session_dir(session);
            let name = finish::take_name(take);
            let summary = dir.join("takes").join(format!("{name}.json"));
            let raw = dir.join("raw").join(&name);
            if !summary.exists() && !raw.exists() {
                return Err("There is no such recording.".to_string());
            }
            let io = |e: std::io::Error| format!("It could not be deleted ({}).", e.kind());
            let package = dir.join("package");
            // "Take 1" and its files, never "Take 10"'s.
            let starts = [format!("{name}."), format!("{name} ")];
            let had_screen = package.join("web").read_dir().is_ok_and(|d| d.flatten().any(|e| e.file_name().to_string_lossy().starts_with(&starts[1])));
            for folder in [package.clone(), package.join("web"), package.join("web/cameras")] {
                for e in std::fs::read_dir(&folder).into_iter().flatten().flatten() {
                    let n = e.file_name().to_string_lossy().into_owned();
                    if !starts.iter().any(|s| n.starts_with(s)) {
                        continue;
                    }
                    if e.path().is_dir() { std::fs::remove_dir_all(e.path()) } else { std::fs::remove_file(e.path()) }.map_err(io)?;
                }
            }
            if raw.exists() {
                std::fs::remove_dir_all(&raw).map_err(io)?;
            }
            if summary.exists() {
                std::fs::remove_file(&summary).map_err(io)?;
            }
            // And what its upload noted (`upload.rs`).
            let _ = std::fs::remove_file(dir.join("uploads").join(format!("{name}.json")));
            let _ = std::fs::remove_file(dir.join("uploads").join(format!("{name}.jpg")));
            let rest = finish::summaries(&dir);
            if rest.is_empty() && folders(&dir.join("raw")).is_empty() {
                std::fs::remove_dir_all(&dir).map_err(io)?;
                return Ok(());
            }
            finish::write_manifest(&dir).map_err(io)?;
            if had_screen {
                let _ = std::fs::remove_file(package.join("thumbnail.jpg"));
                let next = rest.values().find_map(|s| s.entry["devices"][0]["screen"].as_str());
                if let (Some(screen), Some(tool)) = (next, &self.options.tool) {
                    let out = package.join("thumbnail.jpg");
                    let _ = tool.thumbnail(&package.join(screen), &out, 0.0);
                    private::restrict(&out);
                }
            }
            Ok(())
        })();
        self.finishing.lock().unwrap().remove(&(session.to_string(), take));
        if result.is_ok() {
            log(format!("take {take} deleted"));
        }
        result
    }
}

fn is_pause(data: &[u8]) -> bool {
    serde_json::from_slice::<Value>(data).is_ok_and(|v| matches!(v["k"].as_str(), Some("pause" | "resume")))
}

/// Writes the pauses and resumes still owed, in order. False while any is left.
fn pay(w: &mut raw::Writer, owed: &mut Vec<(u64, Arc<Vec<u8>>)>, full: bool) -> bool {
    while let Some((t, data)) = owed.first() {
        if w.append(raw::EVENT, *t, data, full).is_err() {
            return false;
        }
        owed.remove(0);
    }
    true
}

fn ask(gate: &Gate, video: usize) -> Option<StreamKind> {
    let mut asked = gate.asked.lock().unwrap();
    if asked[video].is_some_and(|t| t.elapsed() < Duration::from_millis(500)) {
        return None;
    }
    asked[video] = Some(Instant::now());
    Some(if video == 0 { StreamKind::Screen } else { StreamKind::Camera })
}

fn folders(path: &Path) -> Vec<String> {
    std::fs::read_dir(path).into_iter().flatten().flatten().filter(|e| e.path().is_dir()).map(|e| e.file_name().to_string_lossy().into_owned()).collect()
}
