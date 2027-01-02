//! Sending a finished recording of a web session straight to the host's WorkDrive (CR40; `server/lab/API-live.md`,
//! "Uploading"). The lab's server makes the folder and the upload sessions, commits and checks; this computer only sends
//! bytes, with a pass that can create files, and deletes its copy once the server says the recording is whole.
//!
//! Only takes a web session started are marked for it (`mark`): a `grlab record` take is never sent. What is kept on
//! disk beside a take is ids and progress, never the pass, which lives in memory. Nothing is sent while a recording or a
//! session is on. Nothing here logs a pass, an id, an address or a name.

use std::cell::Cell;
use std::collections::{BTreeMap, HashMap};
use std::fs::File;
use std::io::{self, Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::sync::atomic::{AtomicU8, Ordering};
use std::sync::Arc;
use std::time::{Duration, Instant};

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};

use crate::lab::{curl, quoted, LabService};
use crate::record::finish::{self, take_name, Summary};
use crate::record::{private, MediaTool, Recorder};

const MIB: u64 = 1024 * 1024;
/// A pass with less than this left is not started with.
const PASS_SPARE: Duration = Duration::from_secs(5 * 60);
const FIRST_WAIT: Duration = Duration::from_secs(5);
const LONGEST_WAIT: Duration = Duration::from_secs(10 * 60);
/// How long the computer is held awake for uploads that do not move (LA12). Time asleep does not count.
const AWAKE_WITHOUT_PROGRESS: Duration = Duration::from_secs(15 * 60);
/// The least between two reports from inside a piece.
const TELL_EVERY: Duration = Duration::from_secs(3);
/// How often the server hears of a recording that waits: it reads as stalled after 10 minutes of silence.
const KEEP_KNOWN: Duration = Duration::from_secs(4 * 60);

/// What a request in flight is part of.
struct Telling<'a> {
    who: (&'a str, &'a str, u32),
    /// Bytes of the recording up before this request, and in all.
    before: u64,
    total: u64,
    /// Of the request's body: what comes before the file's bytes, how many of those there are, and its whole length.
    head: u64,
    bytes: u64,
    body: u64,
}

impl Telling<'_> {
    /// The bytes of the recording sent, from curl's whole percent. Curl rounds that up by as much as one, so one is
    /// taken off: never more than was sent.
    fn sent(&self, percent: u8) -> u64 {
        let of_body = self.body / 100 * u64::from(percent.saturating_sub(1)) + self.body % 100 * u64::from(percent.saturating_sub(1)) / 100;
        self.before + of_body.saturating_sub(self.head).min(self.bytes)
    }
}

/// The "% Xferd" column of a line of curl's progress meter.
fn percent_sent(line: &str) -> Option<u8> {
    let f: Vec<&str> = line.split_whitespace().collect();
    (f.len() >= 12 && f[0].parse::<u8>().is_ok()).then(|| f[4].parse::<u8>().ok().filter(|p| *p <= 100)).flatten()
}
/// The most of Zoho's answer that is read.
const ANSWER_CAP: u64 = 64 * 1024;

/// Zoho's API and upload hosts by data centre (`server/questions/appsail/workdrive-rules.js`). A pass goes nowhere else.
const HOSTS: &[(&str, &str, &str)] = &[
    ("us", "https://www.zohoapis.com", "https://upload.zoho.com"),
    ("eu", "https://www.zohoapis.eu", "https://upload.zoho.eu"),
    ("in", "https://www.zohoapis.in", "https://upload.zoho.in"),
    ("au", "https://www.zohoapis.com.au", "https://upload.zoho.com.au"),
    ("jp", "https://www.zohoapis.jp", "https://upload.zoho.jp"),
    ("ca", "https://www.zohoapis.ca", "https://upload.zohocloud.ca"),
    ("cn", "https://www.zohoapis.com.cn", "https://upload.zoho.com.cn"),
    ("sa", "https://www.zohoapis.sa", "https://files.zoho.sa"),
    ("ae", "https://www.zohoapis.ae", "https://files.zoho.ae"),
];

fn log(m: impl AsRef<str>) {
    eprintln!("grlab: upload: {}, {}", m.as_ref(), crate::power::utc(std::time::SystemTime::now()));
}

/// The lab's server, as the uploader asks it.
pub trait Server: Send + Sync {
    /// One `upload` call for the laptop `laptop`: the status and body, or nothing when it was not reached.
    fn call(&self, laptop: &str, body: Value) -> Option<(u16, Value)>;
}

impl Server for LabService {
    fn call(&self, laptop: &str, body: Value) -> Option<(u16, Value)> {
        self.upload(laptop, body)
    }
}

/// Beside a take: `uploads/Take N.json`.
#[derive(Serialize, Deserialize, Default, Debug)]
pub struct State {
    /// The laptop this computer was when the take was made.
    pub laptop: String,
    /// The recording's own folder in WorkDrive.
    #[serde(default)]
    pub folder: String,
    #[serde(default)]
    pub files: BTreeMap<String, Progress>,
    /// The server said it is whole.
    #[serde(default)]
    pub done: bool,
}

#[derive(Serialize, Deserialize, Default, Debug, Clone)]
pub struct Progress {
    pub size: u64,
    #[serde(default)]
    pub done: bool,
    /// The upload session of a big file.
    #[serde(default)]
    pub upload: String,
    #[serde(default)]
    pub chunk: u64,
    #[serde(default)]
    pub sent: u64,
}

fn state_path(session_dir: &Path, take: u32) -> PathBuf {
    session_dir.join("uploads").join(format!("{}.json", take_name(take)))
}

fn save(path: &Path, state: &State) -> io::Result<()> {
    private::dir(path.parent().expect("a file in a folder"))?;
    private::write_atomic(path, &serde_json::to_vec(state)?)
}

/// The take a web session is about to record is to be uploaded.
pub fn mark(root: &Path, session: &str, take: u32, laptop: &str) {
    if save(&state_path(&root.join(session), take), &State { laptop: laptop.into(), ..State::default() }).is_err() {
        log("a recording could not be marked for upload; it stays on this computer");
    }
}

/// It did not start after all.
pub fn unmark(root: &Path, session: &str, take: u32) {
    let path = state_path(&root.join(session), take);
    let _ = std::fs::remove_file(&path);
    // Only what is now empty goes.
    let _ = std::fs::remove_dir(path.parent().expect("a file in a folder"));
    let _ = std::fs::remove_dir(root.join(session));
}

/// Why a try ended before the recording was up.
#[derive(Debug, PartialEq, Eq)]
pub enum Stop {
    /// A recording or a session is on.
    Busy,
    /// Its owner deleted it for good, and its copy here is gone.
    Removed,
    /// Try again later. A word for the log: never anything from an answer but the server's own code.
    Later(String),
}

fn later<T>(why: &str) -> Result<T, Stop> {
    Err(Stop::Later(why.into()))
}

/// The pass and where it may be used.
struct Pass {
    token: String,
    until: Instant,
    api: String,
    upload_host: String,
}

impl Drop for Pass {
    fn drop(&mut self) {
        // Safety: zeros are valid UTF-8.
        unsafe { self.token.as_bytes_mut() }.fill(0);
    }
}

impl Pass {
    /// From a server's answer. The hosts must be Zoho's own for that data centre.
    fn from(answer: &Value) -> Result<Pass, Stop> {
        let text = |k: &str| answer[k].as_str().unwrap_or("").to_string();
        let (token, dc) = (text("pass"), text("dc"));
        let Some((_, api, upload)) = HOSTS.iter().find(|h| h.0 == dc) else { return later("unknown data centre") };
        if text("api") != *api || text("upload_host") != *upload {
            return later("not a Zoho upload host");
        }
        if token.is_empty() || !token.bytes().all(|b| b.is_ascii_graphic()) {
            return later("no pass");
        }
        let life = Duration::from_secs(answer["expires_in"].as_u64().unwrap_or(0));
        Ok(Pass { token, until: Instant::now() + life, api: api.to_string(), upload_host: upload.to_string() })
    }
}

/// Something that goes in a header or a form: an id or a name the server made.
fn plain(s: &str) -> bool {
    !s.is_empty() && s.len() <= 200 && s.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-' | b'_'))
}

/// `next_chunk` ("from-to") anywhere in an answer.
fn next_chunk(v: &Value) -> Option<u64> {
    if let Some(s) = v["next_chunk"].as_str() {
        return s.split('-').next()?.trim().parse().ok();
    }
    match v {
        Value::Object(o) => o.values().find_map(next_chunk),
        Value::Array(a) => a.iter().find_map(next_chunk),
        _ => None,
    }
}

/// `sha256:` of a file of up to 16 MiB; bigger, `sample:` of its size and 1 MiB at the start, middle and end
/// (`Lab/Shared/Share/ShareManifestRules.swift`).
pub fn hash(path: &Path) -> io::Result<String> {
    let mut file = File::open(path)?;
    let size = file.metadata()?.len();
    let mut sum = Sha256::new();
    if size <= 16 * MIB {
        io::copy(&mut file, &mut sum)?;
        return Ok(format!("sha256:{}", hex::encode(sum.finalize())));
    }
    sum.update(size.to_string().as_bytes());
    for at in [0, size / 2 - MIB / 2, size - MIB] {
        file.seek(SeekFrom::Start(at))?;
        io::copy(&mut (&mut file).take(MIB), &mut sum)?;
    }
    Ok(format!("sample:{}", hex::encode(sum.finalize())))
}

/// The files of one take's package, by their path in it: those whose names begin "Take N." or "Take N ", and its voices.
fn files_of(package: &Path, take: u32) -> BTreeMap<String, PathBuf> {
    let name = take_name(take);
    let starts = [format!("{name}."), format!("{name} ")];
    let voices = format!("{name} voices");
    let mut out = BTreeMap::new();
    for dir in ["", "web", "web/cameras", voices.as_str()] {
        for e in std::fs::read_dir(package.join(dir)).into_iter().flatten().flatten() {
            let file = e.file_name().to_string_lossy().into_owned();
            if !e.path().is_file() || file.starts_with('.') || (dir != voices && !starts.iter().any(|s| file.starts_with(s))) {
                continue;
            }
            out.insert(if dir.is_empty() { file } else { format!("{dir}/{file}") }, e.path());
        }
    }
    out
}

pub type Busy = Arc<dyn Fn() -> bool + Send + Sync>;

/// The recordings that wait on this computer to be sent (CR33): how many, and their bytes on disk, raw files
/// included. Not the one being recorded, and not one that is up.
pub fn waiting_size(root: &Path, recorder: &Recorder) -> (u32, u64) {
    let recording = recorder.recording_take();
    let (mut count, mut bytes) = (0, 0);
    for session in std::fs::read_dir(root).into_iter().flatten().flatten() {
        let dir = session.path();
        let name = session.file_name().to_string_lossy().into_owned();
        for e in std::fs::read_dir(dir.join("uploads")).into_iter().flatten().flatten() {
            let file = e.file_name().to_string_lossy().into_owned();
            let Some(take) = file.strip_suffix(".json").and_then(finish::take_number) else { continue };
            let raw = dir.join("raw").join(take_name(take));
            let on_disk = raw.exists() || dir.join("takes").join(format!("{}.json", take_name(take))).exists();
            let up = std::fs::read(e.path()).ok().and_then(|b| serde_json::from_slice::<State>(&b).ok()).is_some_and(|s| s.done);
            if !on_disk || up || recording.as_ref().is_some_and(|(s, t)| *s == name && *t == take) {
                continue;
            }
            count += 1;
            bytes += files_of(&dir.join("package"), take).values().map(|at| size_of(at)).sum::<u64>() + size_of(&raw);
        }
    }
    (count, bytes)
}

/// A file's bytes, or a folder's with all in it. Links are not followed.
fn size_of(at: &Path) -> u64 {
    match std::fs::symlink_metadata(at) {
        Ok(m) if m.is_dir() => std::fs::read_dir(at).into_iter().flatten().flatten().map(|e| size_of(&e.path())).sum(),
        Ok(m) if m.is_file() => m.len(),
        _ => 0,
    }
}

pub struct Uploader {
    root: PathBuf,
    server: Arc<dyn Server>,
    recorder: Arc<Recorder>,
    tool: Option<Arc<dyn MediaTool>>,
    busy: Busy,
    /// Tests only: a stand-in for Zoho's hosts.
    via: Option<String>,
    /// Takes that did not go through, by (session, take): when to try again, and how often it has failed.
    waits: HashMap<(String, u32), (Instant, u32)>,
    /// What each was last said to be waiting for.
    said: HashMap<(String, u32), String>,
    /// The takes there were at the last look, and when something last moved.
    pending: Vec<(String, u32)>,
    moved: Cell<Instant>,
    limit: Duration,
    /// When each waiting take was last said to the server while something else was on.
    announced: HashMap<(String, u32), Instant>,
    told_at: Cell<Option<Instant>>,
    telling: Cell<Option<std::thread::JoinHandle<()>>>,
}

impl Uploader {
    pub fn new(root: PathBuf, server: Arc<dyn Server>, recorder: Arc<Recorder>, tool: Option<Arc<dyn MediaTool>>, busy: Busy) -> Uploader {
        Uploader { root, server, recorder, tool, busy, via: None, waits: HashMap::new(), said: HashMap::new(), pending: Vec::new(), moved: Cell::new(Instant::now()), limit: AWAKE_WITHOUT_PROGRESS, announced: HashMap::new(), told_at: Cell::new(None), telling: Cell::new(None) }
    }

    /// Tests only: Zoho's hosts are somewhere else. What the server names is still checked against the real ones.
    #[cfg(debug_assertions)]
    pub fn via(mut self, base: String) -> Uploader {
        self.via = Some(base);
        self
    }

    /// Tests only: a shorter wait than `AWAKE_WITHOUT_PROGRESS`.
    #[cfg(debug_assertions)]
    pub fn awake_for(mut self, limit: Duration) -> Uploader {
        self.limit = limit;
        self
    }

    /// The finished takes still to be sent (or, once whole, removed), in order.
    fn waiting(&self) -> Vec<(String, u32)> {
        self.takes(false)
    }

    /// `unfinished`: also those whose package is not made yet.
    fn takes(&self, unfinished: bool) -> Vec<(String, u32)> {
        let mut out = Vec::new();
        for session in std::fs::read_dir(&self.root).into_iter().flatten().flatten() {
            let dir = session.path();
            let finished = finish::summaries(&dir);
            for e in std::fs::read_dir(dir.join("uploads")).into_iter().flatten().flatten() {
                let file = e.file_name().to_string_lossy().into_owned();
                let Some(take) = file.strip_suffix(".json").and_then(finish::take_number) else { continue };
                let summary = finished.get(&take);
                if summary.is_none() && !unfinished {
                    continue;
                }
                // Whole, and kept here because its raw files hold more than the package: nothing left to do.
                let settled = summary.is_some_and(|s| !s.kept.is_empty()) && std::fs::read(e.path()).ok().and_then(|b| serde_json::from_slice::<State>(&b).ok()).is_some_and(|s| s.done);
                if !settled {
                    out.push((session.file_name().to_string_lossy().into_owned(), take));
                }
            }
        }
        out.sort();
        out
    }

    /// Sends one recording, if there is one to send and nothing is on. Blocks for as long as that takes.
    pub fn step(&mut self) {
        if (self.busy)() {
            self.announce();
            return;
        }
        let now = Instant::now();
        let Some(key) = self.waiting().into_iter().find(|k| self.waits.get(k).is_none_or(|(at, _)| *at <= now)) else { return };
        match self.send(&key.0, key.1) {
            Ok(()) => {
                self.waits.remove(&key);
                self.said.remove(&key);
                self.moved.set(Instant::now());
                log("a recording is in WorkDrive");
            }
            Err(Stop::Busy) => {}
            Err(Stop::Removed) => {
                self.waits.remove(&key);
                self.said.remove(&key);
                log("a recording deleted for good is removed from here");
            }
            Err(Stop::Later(why)) => {
                let tries = self.waits.get(&key).map_or(0, |w| w.1);
                let wait = FIRST_WAIT.saturating_mul(1 << tries.min(10)).min(LONGEST_WAIT);
                if self.said.get(&key) != Some(&why) {
                    log(format!("a recording is waiting ({why})"));
                    self.said.insert(key.clone(), why);
                }
                self.waits.insert(key, (Instant::now() + wait, tries + 1));
            }
        }
    }

    /// Whether this computer is to stay awake for the uploads (LA12): while a take is not up yet, between tries and
    /// while its package is made, until nothing has moved for `AWAKE_WITHOUT_PROGRESS`. A new take, and any time
    /// something else is on, starts the count again.
    pub fn holds_awake(&mut self) -> bool {
        let takes = self.takes(true);
        if (self.busy)() || takes.iter().any(|t| !self.pending.contains(t)) {
            self.moved.set(Instant::now());
        }
        self.pending = takes;
        !self.pending.is_empty() && self.moved.get().elapsed() < self.limit
    }

    /// While something else is on, nothing is sent, but the server is told which recordings are on their way: "start"
    /// once for each, then now and then how far it got, so it does not read as stalled. The one answer acted on is
    /// that the recording is deleted for good.
    fn announce(&mut self) {
        for key in self.waiting() {
            let last = self.announced.get(&key).copied();
            if last.is_some_and(|at| at.elapsed() < KEEP_KNOWN) {
                continue;
            }
            let dir = self.root.join(&key.0);
            let Some(state) = std::fs::read(state_path(&dir, key.1)).ok().and_then(|b| serde_json::from_slice::<State>(&b).ok()).filter(|s| !s.done) else { continue };
            let package = dir.join("package");
            let files = files_of(&package, key.1);
            let size = |at: &Path| std::fs::metadata(at).map_or(0, |m| m.len());
            let total: u64 = files.values().map(|at| size(at)).sum();
            let sent: u64 = state.files.values().map(|p| if p.done { p.size } else { p.sent }).sum();
            // A "start" for one already begun would set it back to nothing.
            let (what, more) = if state.folder.is_empty() && last.is_none() { ("start", json!({ "bytes": total })) } else { ("progress", json!({ "done": sent.min(total), "total": total })) };
            // Its owner deleted it for good: that does not wait until nothing is on (CR33).
            match self.ask(&state.laptop, &key.0, key.1, what, more) {
                Err(Stop::Later(why)) if why == "deleted_for_good" && self.recorder.delete(&key.0, key.1).is_ok() => {}
                _ => {
                    self.announced.insert(key, Instant::now());
                }
            }
        }
    }

    /// Says how far it got, on a thread of its own: the upload never waits for this and never ends because of it.
    fn tell(&self, (laptop, session, take): (&str, &str, u32), done: u64, total: u64) {
        if self.told_at.get().is_some_and(|at| at.elapsed() < TELL_EVERY) {
            return;
        }
        if let Some(last) = self.telling.take() {
            if !last.is_finished() {
                self.telling.set(Some(last));
                return;
            }
        }
        self.told_at.set(Some(Instant::now()));
        let (server, laptop) = (self.server.clone(), laptop.to_string());
        let body = json!({ "session": session, "take": take, "do": "progress", "done": done, "total": total });
        self.telling.set(Some(std::thread::spawn(move || {
            let _ = server.call(&laptop, body);
        })));
    }

    /// Tries every take again at once.
    pub fn retry_now(&mut self) {
        self.waits.clear();
    }

    fn ask(&self, laptop: &str, session: &str, take: u32, what: &str, more: Value) -> Result<Value, Stop> {
        let mut body = more;
        body["session"] = session.into();
        body["take"] = take.into();
        body["do"] = what.into();
        match self.server.call(laptop, body) {
            Some((200, v)) if v["state"] == "linked" => Ok(v),
            Some((_, v)) => later(v["code"].as_str().filter(|c| plain(c)).unwrap_or("the server did not take it")),
            None => later("offline"),
        }
    }

    fn send(&mut self, session: &str, take: u32) -> Result<(), Stop> {
        let dir = self.root.join(session);
        let path = state_path(&dir, take);
        let summary: Summary = finish::summaries(&dir).remove(&take).ok_or(Stop::Later("no recording".into()))?;
        let mut state: State = std::fs::read(&path).ok().and_then(|b| serde_json::from_slice(&b).ok()).ok_or(Stop::Later("its upload state is damaged".into()))?;
        if state.done {
            return self.remove(session, take, &summary);
        }
        let package = dir.join("package");
        let mut files = files_of(&package, take);
        if let Some(thumbnail) = self.thumbnail(&package, &dir, take, &summary) {
            files.insert("thumbnail.jpg".into(), thumbnail);
        }
        let disk = |_| Stop::Later("a file of it could not be read".into());
        let mut list = Vec::new();
        for (name, at) in &files {
            list.push((name.clone(), at.clone(), std::fs::metadata(at).map_err(disk)?.len()));
        }
        let total: u64 = list.iter().map(|f| f.2).sum();
        let laptop = state.laptop.clone();

        let began = match self.ask(&laptop, session, take, "start", json!({ "bytes": total })) {
            // Its owner deleted it and nobody can bring it back: no copy stays on a tester's laptop.
            Err(Stop::Later(why)) if why == "deleted_for_good" => {
                return match self.recorder.delete(session, take) {
                    Ok(()) => Err(Stop::Removed),
                    Err(_) => later("the copy here could not be removed yet"),
                };
            }
            other => other?,
        };
        if began["done"] == true {
            return self.finished(session, take, &path, state, &summary);
        }
        let folder = began["folder"].as_str().filter(|f| plain(f)).ok_or(Stop::Later("no folder".into()))?.to_string();
        if folder != state.folder {
            // A new folder: nothing sent before is in it.
            state.folder = folder;
            state.files.clear();
            save(&path, &state).map_err(disk)?;
        }
        log("uploading a recording");

        let mut pass = None;
        let mut sent: u64 = list.iter().filter(|f| state.files.get(&f.0).is_some_and(|p| p.done)).map(|f| f.2).sum();
        for (name, at, size) in &list {
            if state.files.get(name).is_some_and(|p| p.done && p.size == *size) {
                continue;
            }
            if (self.busy)() {
                return Err(Stop::Busy);
            }
            self.send_file((&laptop, session, take), name, at, *size, &path, &mut state, &mut pass, (sent, total))?;
            sent += size;
            self.moved.set(Instant::now());
            state.files.insert(name.clone(), Progress { size: *size, done: true, ..Progress::default() });
            save(&path, &state).map_err(disk)?;
            let _ = self.ask(&laptop, session, take, "progress", json!({ "done": sent, "total": total }));
        }

        let mut named = Vec::new();
        for (name, at, size) in &list {
            named.push(json!({ "path": name, "size": size, "hash": hash(at).map_err(disk)? }));
        }
        match self.ask(&laptop, session, take, "finish", json!({ "entry": summary.entry, "files": named })) {
            Ok(v) if v["done"] == true => self.finished(session, take, &path, state, &summary),
            Ok(_) => later("not finished"),
            Err(why) => {
                // Something is not there as it was: every file is looked for again.
                if why == Stop::Later("missing".into()) || why == Stop::Later("verify".into()) {
                    state.files.clear();
                    let _ = save(&path, &state);
                }
                Err(why)
            }
        }
    }

    fn finished(&self, session: &str, take: u32, path: &Path, mut state: State, summary: &Summary) -> Result<(), Stop> {
        state.done = true;
        state.files.clear();
        save(path, &state).map_err(|_| Stop::Later("the disk could not be written".into()))?;
        self.remove(session, take, summary)
    }

    /// The copy here goes, now that the server has it whole. Not when raw files hold more than was sent.
    fn remove(&self, session: &str, take: u32, summary: &Summary) -> Result<(), Stop> {
        if !summary.kept.is_empty() {
            return Ok(());
        }
        self.recorder.delete(session, take).or_else(|_| later("the copy here could not be removed yet"))
    }

    /// Each recording has its own picture: the package's is of the first take only.
    fn thumbnail(&self, package: &Path, session_dir: &Path, take: u32, summary: &Summary) -> Option<PathBuf> {
        let own = session_dir.join("uploads").join(format!("{}.jpg", take_name(take)));
        if own.exists() {
            return Some(own);
        }
        let video = summary.entry["devices"][0]["screen"].as_str().map(|p| package.join(p));
        if let (Some(tool), Some(video)) = (&self.tool, video) {
            let tmp = private::temporary(&own);
            if tool.thumbnail(&video, &tmp, 1.0_f64.min(summary.entry["seconds"].as_f64().unwrap_or(0.0) - 0.1).max(0.0)).is_ok() && std::fs::rename(&tmp, &own).is_ok() {
                private::restrict(&own);
                return Some(own);
            }
        }
        Some(package.join("thumbnail.jpg")).filter(|p| p.exists())
    }

    #[allow(clippy::too_many_arguments)]
    fn send_file(&self, who: (&str, &str, u32), name: &str, at: &Path, size: u64, state_at: &Path, state: &mut State, pass: &mut Option<Pass>, (before, total): (u64, u64)) -> Result<(), Stop> {
        let (laptop, session, take) = who;
        let piece = state_at.with_file_name(format!(".piece-{take}"));
        let _gone = Gone(piece.clone());
        let mut progress = state.files.get(name).filter(|p| p.size == size && !p.upload.is_empty()).cloned();
        if progress.is_none() {
            let v = self.ask(laptop, session, take, "file", json!({ "path": name, "size": size }))?;
            if v["have"] == true {
                return Ok(());
            }
            *pass = Some(Pass::from(&v)?);
            let text = |k: &str| v[k].as_str().filter(|s| plain(s)).map(str::to_string);
            // Only ever into the recording's own folder.
            if text("folder").as_deref() != Some(state.folder.as_str()) {
                return later("not this recording's folder");
            }
            if v["whole"] == true {
                let Some(part) = text("name") else { return later("no name") };
                let pass = pass.as_ref().expect("just made");
                return self.send_whole(pass, &state.folder, &part, at, size, &piece, Telling { who, before, total, head: 0, bytes: size, body: 0 });
            }
            let (Some(upload), Some(chunk)) = (text("upload"), v["chunk"].as_u64().filter(|c| (1..=256 * MIB).contains(c))) else { return later("no upload session") };
            let new = Progress { size, upload, chunk, ..Progress::default() };
            state.files.insert(name.to_string(), new.clone());
            save(state_at, state).map_err(|_| Stop::Later("the disk could not be written".into()))?;
            progress = Some(new);
        }
        let mut p = progress.expect("set above");
        // A refusal either moves us on (412) or is a new pass (401); anything that does neither ends the try.
        let (mut renewed, mut moved) = (false, 0);
        while p.sent < size {
            if (self.busy)() {
                return Err(Stop::Busy);
            }
            if pass.as_ref().is_none_or(|x| x.until.saturating_duration_since(Instant::now()) < PASS_SPARE) {
                *pass = Some(Pass::from(&self.ask(laptop, session, take, "pass", json!({}))?)?);
            }
            let to = (p.sent + p.chunk).min(size);
            cut(at, p.sent, to - p.sent, &[], &[], &piece).map_err(|_| Stop::Later("a file of it could not be read".into()))?;
            let current = pass.as_ref().expect("just checked");
            let headers = [
                ("authorization", format!("Zoho-oauthtoken {}", current.token)),
                ("content-type", "application/octet-stream".to_string()),
                ("upload-id", p.upload.clone()),
                ("content-range", format!("bytes {}-{}/{size}", p.sent, to - 1)),
                ("x-streammode", "1".to_string()),
            ];
            let telling = Telling { who, before: before + p.sent, total, head: 0, bytes: to - p.sent, body: to - p.sent };
            let (status, answer) = self.post(&format!("{}/workdrive-api/v1/stream/upload", current.upload_host), &headers, &piece, &telling)?;
            match status {
                200..=299 => {
                    p.sent = to;
                    (renewed, moved) = (false, 0);
                    self.moved.set(Instant::now());
                }
                401 if !renewed => {
                    renewed = true;
                    *pass = Some(Pass::from(&self.ask(laptop, session, take, "pass", json!({ "fresh": true }))?)?);
                    continue;
                }
                412 if moved < 3 && next_chunk(&answer).is_some_and(|n| n <= size && n != p.sent) => {
                    moved += 1;
                    p.sent = next_chunk(&answer).expect("just checked");
                }
                401 => return later("the pass was refused"),
                400..=499 => {
                    // The session is no good (they last seven days): the next try asks for another.
                    state.files.remove(name);
                    let _ = save(state_at, state);
                    return later("the upload session was refused");
                }
                _ => return later("WorkDrive did not answer"),
            }
            state.files.insert(name.to_string(), p.clone());
            save(state_at, state).map_err(|_| Stop::Later("the disk could not be written".into()))?;
            if p.sent < size {
                let _ = self.ask(laptop, session, take, "progress", json!({ "done": before + p.sent, "total": total }));
            }
        }
        match self.ask(laptop, session, take, "commit", json!({ "path": name, "size": size, "upload": p.upload })) {
            Ok(_) => Ok(()),
            Err(why) => {
                if why == Stop::Later("incomplete".into()) {
                    // The first chunk sent again is answered with the one wanted.
                    p.sent = 0;
                    state.files.insert(name.to_string(), p);
                } else if why == Stop::Later("expired".into()) || why == Stop::Later("size".into()) {
                    state.files.remove(name);
                }
                let _ = save(state_at, state);
                Err(why)
            }
        }
    }

    /// A file too small for a session, as one form. Not sent again on a lost answer: the server looks first.
    #[allow(clippy::too_many_arguments)]
    fn send_whole(&self, pass: &Pass, folder: &str, name: &str, at: &Path, size: u64, piece: &Path, mut telling: Telling) -> Result<(), Stop> {
        let edge = format!("greenroom-{:032x}", rand::random::<u128>());
        let head = format!(
            "--{edge}\r\nContent-Disposition: form-data; name=\"parent_id\"\r\n\r\n{folder}\r\n--{edge}\r\nContent-Disposition: form-data; name=\"override-name-exist\"\r\n\r\nfalse\r\n--{edge}\r\nContent-Disposition: form-data; name=\"content\"; filename=\"{name}\"\r\nContent-Type: application/octet-stream\r\n\r\n"
        );
        cut(at, 0, size, head.as_bytes(), format!("\r\n--{edge}--\r\n").as_bytes(), piece).map_err(|_| Stop::Later("a file of it could not be read".into()))?;
        let headers = [("authorization", format!("Zoho-oauthtoken {}", pass.token)), ("content-type", format!("multipart/form-data; boundary={edge}"))];
        telling.head = head.len() as u64;
        telling.body = std::fs::metadata(piece).map_or(0, |m| m.len());
        match self.post(&format!("{}/workdrive/api/v1/upload", pass.api), &headers, piece, &telling)?.0 {
            200..=299 => Ok(()),
            _ => later("WorkDrive did not take a file"),
        }
    }

    /// One POST of a file with the system `curl`: address and headers on its standard input, TLS checked, no redirect
    /// followed. Stopped at once when a recording or session begins.
    fn post(&self, url: &str, headers: &[(&str, String)], body: &Path, telling: &Telling) -> Result<(u16, Value), Stop> {
        // A test's stand-in takes the path of any of Zoho's hosts.
        let url = match (&self.via, url.split_once("://").and_then(|(_, rest)| rest.split_once('/'))) {
            (Some(base), Some((_, path))) => format!("{base}/{path}"),
            _ => url.to_string(),
        };
        let local = cfg!(debug_assertions) && url.starts_with("http://127.0.0.1:");
        let mut config = format!("url = {}\nrequest = \"POST\"\nupload-file = {}\nheader = \"Expect:\"\n", quoted(&url), quoted(&body.to_string_lossy()));
        if local {
            config.push_str("noproxy = \"*\"\n");
        }
        for (name, value) in headers {
            config.push_str(&format!("header = {}\n", quoted(&format!("{name}: {value}"))));
        }
        let unable = |_| Stop::Later("curl did not run".into());
        let mut child = std::process::Command::new(curl())
            .args(["-q", "--globoff", "--proto", if local { "=http" } else { "=https" }, "--connect-timeout", "15", "--max-time", "3600"])
            .args(["--speed-limit", "1024", "--speed-time", "90", "--max-filesize", "65536", "--write-out", r"\n%{http_code}", "--config", "-"])
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            // Only its progress meter is read; nothing of it is kept or logged.
            .stderr(Stdio::piped())
            .spawn()
            .map_err(unable)?;
        let wrote = child.stdin.take().map(|mut i| i.write_all(config.as_bytes()));
        // Safety: zeros are valid UTF-8. The pass was in it.
        unsafe { config.as_bytes_mut() }.fill(0);
        let out = child.stdout.take().expect("piped");
        let read = std::thread::spawn(move || {
            let mut text = Vec::new();
            let _ = out.take(ANSWER_CAP).read_to_end(&mut text);
            text
        });
        let percent = Arc::new(AtomicU8::new(0));
        let (meter, seen) = (child.stderr.take().expect("piped"), percent.clone());
        std::thread::spawn(move || {
            // Each update starts with a carriage return. A line is a short one; a long one is something else.
            let mut line = String::new();
            for byte in std::io::BufReader::new(meter).bytes().map_while(Result::ok) {
                if byte == b'\r' || byte == b'\n' {
                    line.clear();
                } else if line.len() < 200 {
                    line.push(char::from(byte));
                    // The last column is the speed now; the line is whole once it is there.
                    if let Some(p) = percent_sent(&line) {
                        seen.store(p, Ordering::Relaxed);
                    }
                }
            }
        });
        loop {
            if child.try_wait().map_err(unable)?.is_some() {
                break;
            }
            let sent = telling.sent(percent.load(Ordering::Relaxed));
            if sent > telling.before {
                self.tell(telling.who, sent, telling.total);
            }
            if (self.busy)() {
                let _ = child.kill();
                let _ = child.wait();
                return Err(Stop::Busy);
            }
            std::thread::sleep(Duration::from_millis(100));
        }
        let text = String::from_utf8_lossy(&read.join().unwrap_or_default()).into_owned();
        let (answer, status) = text.rsplit_once('\n').unwrap_or(("", &text));
        let status: u16 = status.trim().parse().unwrap_or(0);
        // A server that refuses early closes while the body is still going: the status is what counts.
        if status == 0 || !matches!(wrote, Some(Ok(()))) {
            return later("offline");
        }
        Ok((status, serde_json::from_str(answer).unwrap_or(Value::Null)))
    }
}

/// The piece being sent, removed whatever happens.
struct Gone(PathBuf);
impl Drop for Gone {
    fn drop(&mut self) {
        let _ = std::fs::remove_file(&self.0);
    }
}

/// `head`, `len` bytes of `source` from `from`, and `tail`, as the file curl sends.
fn cut(source: &Path, from: u64, len: u64, head: &[u8], tail: &[u8], to: &Path) -> io::Result<()> {
    let mut file = File::open(source)?;
    file.seek(SeekFrom::Start(from))?;
    let mut out = private::create(to)?;
    out.write_all(head)?;
    if io::copy(&mut file.take(len), &mut out)? != len {
        return Err(io::ErrorKind::UnexpectedEof.into());
    }
    out.write_all(tail)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_crews_voices_go_with_the_take() {
        let dir = tempfile::tempdir().unwrap();
        let voices = dir.path().join("Take 1 voices");
        std::fs::create_dir_all(&voices).unwrap();
        for name in ["Crew voice 1.m4a", "Control room.m4a", "voices.json", ".partial"] {
            std::fs::write(voices.join(name), b"x").unwrap();
        }
        let files: Vec<String> = files_of(dir.path(), 1).into_keys().collect();
        assert_eq!(files, ["Take 1 voices/Control room.m4a", "Take 1 voices/Crew voice 1.m4a", "Take 1 voices/voices.json"]);
    }
}
