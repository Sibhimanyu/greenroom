//! `command` from the host (PROTOCOL.md 6.14 to 6.16) over a `Machine`: checked here, carried out off the caller's
//! thread, answered with `command.result`. "Prepare for test" follows `HelperPrepareRules.swift`: the same order,
//! the same skipping, and apps are never force-quit by it.

use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

use serde_json::{json, Value};

use super::info::Info;
use super::levels::{self, Levels};

pub const QUIT_TIMEOUT: f64 = 5.0;
pub const QUIT_POLL: f64 = 0.1;
pub const MAX_TYPE_CHARS: usize = 4000;
pub const MAX_CLIPBOARD_BYTES: usize = 64 * 1024;

/// The command names this helper carries out on any PC.
const COMMANDS: &[&str] = &[
    "power.lock",
    "power.display_sleep",
    "power.sleep",
    "power.restart",
    "power.shutdown",
    "power.log_out",
    "power.keep_awake",
    "apps.list",
    "apps.open",
    "apps.open_url",
    "apps.quit",
    "apps.force_quit",
    "display.appearance",
    "input.type_text",
    "clipboard.set",
    "clipboard.get",
    "test.prepare",
    "test.finish",
    "permissions.ask",
];
/// Capabilities that are not commands.
const FEATURES: &[&str] = &["preview", "system_audio", "pointer", "activity"];

pub fn controls(input_volume: bool, bluetooth: bool) -> Vec<String> {
    let mut out: Vec<String> = COMMANDS.iter().chain(FEATURES).map(|s| s.to_string()).collect();
    if input_volume {
        out.push("audio.set_input_volume".into());
    }
    if bluetooth {
        out.push("bluetooth".into());
    }
    out
}

/// Why something could not be done: `code` for the host, `reason` for the person.
#[derive(Debug, Clone, PartialEq)]
pub struct Failure {
    pub code: &'static str,
    pub reason: String,
}

impl Failure {
    pub fn new(code: &'static str, reason: impl Into<String>) -> Failure {
        Failure { code, reason: reason.into() }
    }

    pub fn unsupported(reason: impl Into<String>) -> Failure {
        Failure::new("unsupported", reason)
    }

    fn invalid() -> Failure {
        Failure::new("invalid", "That request is missing something or has something odd in it.")
    }
}

pub type Done = Result<(), Failure>;

#[derive(Debug, Clone, PartialEq)]
pub struct App {
    /// The program's file name ("chrome.exe"), in the characters a bundle id may have.
    pub bundle_id: String,
    pub name: String,
    pub pid: u32,
    pub active: bool,
    pub hidden: bool,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Power {
    Lock,
    DisplaySleep,
    Sleep,
    Restart,
    Shutdown,
    LogOut,
}

/// What a PC can be asked to do. `windows_machine.rs` is the real one.
pub trait Machine: std::marker::Send + std::marker::Sync {
    fn info(&self) -> Info;
    fn levels(&self) -> Levels;
    fn set_volume(&self, level: f64, muted: bool) -> Done;
    fn set_brightness(&self, level: f64) -> Done;
    fn set_bluetooth(&self, on: bool) -> Done;
    fn has_input_volume(&self) -> bool;
    fn set_input_volume(&self, level: f64) -> Done;
    fn power(&self, what: Power) -> Done;
    /// Called only from the system thread.
    fn apply_keep_awake(&self, on: bool);
    /// An input that moves nothing: the display comes on and no screen saver starts.
    fn nudge(&self) {}
    /// When somebody last used the PC, as Windows counts it.
    fn last_input(&self) -> u32 {
        0
    }
    /// Programs with a window, without the shell and this helper.
    fn apps(&self) -> Vec<App>;
    /// Asks its windows to close, never forcing.
    fn close(&self, pid: u32);
    fn force_quit(&self, pid: u32);
    fn is_running(&self, pid: u32) -> bool;
    fn pause(&self, seconds: f64);
    fn open_app(&self, bundle_id: &str) -> Done;
    fn open_url(&self, url: &str) -> Done;
    fn set_appearance(&self, dark: bool) -> Done;
    fn set_desktop_icons(&self, shown: bool) -> Done;
    fn downloads(&self) -> Option<std::path::PathBuf>;
    /// `stamp`, local time.
    fn timestamp(&self) -> String;
    fn read_clipboard(&self) -> Result<String, Failure>;
    fn write_clipboard(&self, text: &str) -> Done;
    fn type_text(&self, text: &str) -> Done;
    /// Opens the Settings page of the camera or microphone switch; `false` when it is already allowed.
    fn ask_privacy(&self, camera: bool) -> Result<bool, Failure>;
}

/// Off Windows: has nothing and does nothing.
#[cfg(not(windows))]
pub struct NoMachine;

#[cfg(not(windows))]
fn nothing() -> Done {
    Err(Failure::unsupported("This device cannot do that."))
}

#[cfg(not(windows))]
impl Machine for NoMachine {
    fn info(&self) -> Info {
        Info::default()
    }
    fn levels(&self) -> Levels {
        Levels::default()
    }
    fn set_volume(&self, _: f64, _: bool) -> Done {
        nothing()
    }
    fn set_brightness(&self, _: f64) -> Done {
        nothing()
    }
    fn set_bluetooth(&self, _: bool) -> Done {
        nothing()
    }
    fn has_input_volume(&self) -> bool {
        false
    }
    fn set_input_volume(&self, _: f64) -> Done {
        nothing()
    }
    fn power(&self, _: Power) -> Done {
        nothing()
    }
    fn apply_keep_awake(&self, _: bool) {}
    fn apps(&self) -> Vec<App> {
        Vec::new()
    }
    fn close(&self, _: u32) {}
    fn force_quit(&self, _: u32) {}
    fn is_running(&self, _: u32) -> bool {
        false
    }
    fn pause(&self, _: f64) {}
    fn open_app(&self, _: &str) -> Done {
        nothing()
    }
    fn open_url(&self, _: &str) -> Done {
        nothing()
    }
    fn set_appearance(&self, _: bool) -> Done {
        nothing()
    }
    fn set_desktop_icons(&self, _: bool) -> Done {
        nothing()
    }
    fn downloads(&self) -> Option<std::path::PathBuf> {
        None
    }
    fn timestamp(&self) -> String {
        String::new()
    }
    fn read_clipboard(&self) -> Result<String, Failure> {
        Err(Failure::unsupported("This device cannot do that."))
    }
    fn write_clipboard(&self, _: &str) -> Done {
        nothing()
    }
    fn type_text(&self, _: &str) -> Done {
        nothing()
    }
    fn ask_privacy(&self, _: bool) -> Result<bool, Failure> {
        Err(Failure::unsupported("This device cannot do that."))
    }
}

pub fn is_web_url(s: &str) -> bool {
    let lower = s.to_ascii_lowercase();
    let rest = lower.strip_prefix("http://").or_else(|| lower.strip_prefix("https://"));
    s.len() <= 2048 && rest.is_some_and(|r| !r.is_empty() && !r.starts_with('/')) && !s.chars().any(|c| c.is_control() || c.is_whitespace())
}

pub fn is_bundle_id(s: &str) -> bool {
    !s.is_empty() && s.len() <= 255 && s.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-' | b'_'))
}

/// A program or window name as a bundle id.
pub fn bundle_id_from(name: &str) -> String {
    let id: String = name.to_ascii_lowercase().chars().map(|c| if c.is_ascii_alphanumeric() || matches!(c, '.' | '-') { c } else { '_' }).collect();
    id.chars().take(255).collect()
}

/// Hidden files, earlier dated folders and downloads still in progress stay where they are.
pub fn should_move(name: &str) -> bool {
    let lower = name.to_ascii_lowercase();
    !name.starts_with('.')
        && !name.starts_with("Before test ")
        && lower != "desktop.ini"
        && ![".download", ".crdownload", ".part", ".partial", ".tmp"].iter().any(|e| lower.ends_with(e))
}

/// "2026-12-23 2.05.09 PM": a time a person reads is 12-hour.
pub fn stamp([year, month, day]: [u16; 3], [hour, minute, second]: [u16; 3]) -> String {
    let (half, of) = (if hour < 12 { "AM" } else { "PM" }, (hour + 11) % 12 + 1);
    format!("{year:04}-{month:02}-{day:02} {of}.{minute:02}.{second:02} {half}")
}

/// Moves what is in Downloads into `Before test <time>`. Nothing is deleted. Returns how many moved.
pub fn empty_folder(folder: &Path, timestamp: &str) -> Result<usize, Failure> {
    let cannot = |e: std::io::Error| Failure::new("failed", format!("Downloads could not be moved ({e})."));
    let names: Vec<_> = std::fs::read_dir(folder)
        .map_err(cannot)?
        .filter_map(|e| Some(e.ok()?.file_name()))
        .filter(|n| should_move(&n.to_string_lossy()))
        .collect();
    if names.is_empty() {
        return Ok(0);
    }
    let into = folder.join(format!("Before test {timestamp}"));
    std::fs::create_dir_all(&into).map_err(cannot)?;
    let mut moved = 0;
    for name in names {
        std::fs::rename(folder.join(&name), into.join(&name)).map_err(cannot)?;
        moved += 1;
    }
    Ok(moved)
}

#[derive(Debug, Clone, Copy, PartialEq)]
enum Quit {
    Done,
    StillRunning,
}

/// Asks the app to quit and waits up to `QUIT_TIMEOUT`.
fn wait_for_exit(machine: &dyn Machine, pid: u32) -> Quit {
    let mut left = (QUIT_TIMEOUT / QUIT_POLL).round() as u32;
    while machine.is_running(pid) {
        if left == 0 {
            return Quit::StillRunning;
        }
        left -= 1;
        machine.pause(QUIT_POLL);
    }
    Quit::Done
}

fn quit_politely(machine: &dyn Machine, app: &App) -> Quit {
    machine.close(app.pid);
    wait_for_exit(machine, app.pid)
}

pub type Send = Arc<dyn Fn(Value) + std::marker::Send + std::marker::Sync>;

struct Shared {
    machine: Arc<dyn Machine>,
    send: Send,
    preparing: AtomicBool,
    keep_awake: AtomicBool,
}

pub struct Runner(Arc<Shared>);

impl Runner {
    pub fn new(machine: Arc<dyn Machine>, send: Send) -> Runner {
        Runner(Arc::new(Shared { machine, send, preparing: AtomicBool::new(false), keep_awake: AtomicBool::new(false) }))
    }

    pub fn keep_awake(&self) -> bool {
        self.0.keep_awake.load(Ordering::SeqCst)
    }

    pub fn release_keep_awake(&self) {
        self.0.keep_awake.store(false, Ordering::SeqCst);
    }

    /// Runs one `command` on its own thread.
    pub fn command(&self, request: &Value) {
        let shared = self.0.clone();
        let request = request.clone();
        std::thread::spawn(move || {
            let result = run(&shared, &request);
            (shared.send)(result);
        });
    }
}

#[derive(Default)]
struct Answer {
    apps: Option<Vec<App>>,
    text: Option<String>,
}

fn run(shared: &Shared, request: &Value) -> Value {
    let id = request["request_id"].as_str().unwrap_or("");
    let name = request["name"].as_str().unwrap_or("");
    let mut out = json!({"type":"command.result","request_id":id,"name":name,"ok":true});
    match carry_out(shared, name, request) {
        Ok(answer) => {
            if let Some(apps) = answer.apps {
                out["apps"] = apps
                    .iter()
                    .map(|a| json!({"bundle_id":a.bundle_id,"name":a.name,"pid":a.pid,"active":a.active,"hidden":a.hidden}))
                    .collect();
            }
            if let Some(text) = answer.text {
                out["text"] = json!(text);
            }
        }
        Err(f) => {
            out["ok"] = json!(false);
            out["code"] = json!(f.code);
            out["reason"] = json!(f.reason);
        }
    }
    out
}

fn carry_out(shared: &Shared, name: &str, r: &Value) -> Result<Answer, Failure> {
    let machine = &*shared.machine;
    let ok = |done: Done| done.map(|()| Answer::default());
    let on = || r["on"].as_bool().ok_or_else(Failure::invalid);
    let bundle = || r["bundle_id"].as_str().filter(|b| is_bundle_id(b)).ok_or_else(Failure::invalid);
    let confirmed = |what: Power| match r["confirm"].as_str() {
        Some(c) if !c.is_empty() => ok(machine.power(what)),
        _ => Err(Failure::new("confirm_required", "This needs a confirmation.")),
    };
    match name {
        "power.lock" => ok(machine.power(Power::Lock)),
        "power.display_sleep" => ok(machine.power(Power::DisplaySleep)),
        "power.sleep" => ok(machine.power(Power::Sleep)),
        "power.restart" => confirmed(Power::Restart),
        "power.shutdown" => confirmed(Power::Shutdown),
        "power.log_out" => confirmed(Power::LogOut),
        "power.keep_awake" => {
            shared.keep_awake.store(on()?, Ordering::SeqCst);
            Ok(Answer::default())
        }
        "apps.list" => Ok(Answer { apps: Some(machine.apps()), ..Answer::default() }),
        "apps.open" => ok(machine.open_app(bundle()?)),
        "apps.open_url" => ok(machine.open_url(r["url"].as_str().filter(|u| is_web_url(u)).ok_or_else(Failure::invalid)?)),
        "apps.quit" | "apps.force_quit" => {
            let id = bundle()?;
            for app in machine.apps().iter().filter(|a| a.bundle_id.eq_ignore_ascii_case(id)) {
                let quit = if name == "apps.force_quit" {
                    machine.force_quit(app.pid);
                    wait_for_exit(machine, app.pid)
                } else {
                    quit_politely(machine, app)
                };
                if quit == Quit::StillRunning {
                    return Err(Failure::new("still_running", format!("{} is still running. It may be asking about unsaved changes.", app.name)));
                }
            }
            Ok(Answer::default())
        }
        "display.appearance" => match r["mode"].as_str() {
            Some(mode @ ("dark" | "light")) => ok(machine.set_appearance(mode == "dark")),
            _ => Err(Failure::invalid()),
        },
        "audio.set_input_volume" => ok(machine.set_input_volume(r["level"].as_f64().and_then(levels::clamp).ok_or_else(Failure::invalid)?)),
        "input.type_text" => {
            let text = r["text"]
                .as_str()
                .filter(|t| !t.is_empty() && t.chars().count() <= MAX_TYPE_CHARS)
                .ok_or_else(|| Failure::new("invalid", "Type between 1 and 4000 characters."))?;
            if !crate::input::control_active() {
                return Err(Failure::new("no_control", "Take control first."));
            }
            ok(machine.type_text(text))
        }
        "clipboard.set" | "clipboard.get" => {
            if crate::clock::agent_now_us().is_none() {
                return Err(Failure::new("no_session", "Start a session first."));
            }
            if name == "clipboard.set" {
                ok(machine.write_clipboard(r["text"].as_str().filter(|t| t.len() <= MAX_CLIPBOARD_BYTES).ok_or_else(Failure::invalid)?))
            } else {
                Ok(Answer { text: Some(machine.read_clipboard()?), ..Answer::default() })
            }
        }
        "permissions.ask" => {
            // Screen and input need nothing on Windows; only the camera and microphone have a switch.
            let opened = match r["permission"].as_str() {
                Some("camera") => machine.ask_privacy(true)?,
                Some("mic") => machine.ask_privacy(false)?,
                Some("screen" | "accessibility" | "input") => false,
                _ => return Err(Failure::invalid()),
            };
            Ok(Answer { text: Some(if opened { "prompted" } else { "allowed" }.into()), ..Answer::default() })
        }
        "test.prepare" => steps(shared, r, "prepare", &r["preset"]),
        "test.finish" => steps(shared, r, "finish", &r["after"]),
        "focus.dnd" => Err(Failure::unsupported("Windows has no way to set Do Not Disturb from here.")),
        _ => Err(Failure::unsupported("This device does not know that command.")),
    }
}

enum Step<'a> {
    Quit { keep: Vec<String>, only: Option<Vec<String>> },
    EmptyDownloads,
    ClearClipboard,
    Volume(f64),
    Brightness(f64),
    Bluetooth(bool),
    Dnd,
    Icons(bool),
    OpenApp(&'a str),
    OpenUrl(&'a str),
    KeepAwake(bool),
}

fn strings(v: &Value) -> Vec<String> {
    v.as_array().map(|a| a.iter().filter_map(|s| s.as_str().map(str::to_string)).collect()).unwrap_or_default()
}

/// The wanted steps in their fixed order, by the names `test.progress` uses.
fn plan<'a>(phase: &str, p: &'a Value) -> Result<Vec<(&'static str, Step<'a>)>, Failure> {
    if !p.is_object() {
        return Err(Failure::invalid());
    }
    let flag = |k: &str| p[k].as_bool().unwrap_or(false);
    let mut steps = Vec::new();
    if phase == "prepare" {
        for k in ["volume", "brightness"] {
            if !p[k].is_null() && !p[k].as_f64().is_some_and(|v| (0.0..=1.0).contains(&v)) {
                return Err(Failure::new("invalid", "volume and brightness must be within 0 and 1"));
            }
        }
        let open_app = p["open_app"].as_str();
        if open_app.is_some_and(|b| !is_bundle_id(b)) {
            return Err(Failure::new("invalid", "open_app is not an app"));
        }
        let open_url = p["open_url"].as_str();
        if open_url.is_some_and(|u| !is_web_url(u)) {
            return Err(Failure::new("invalid", "open_url must be an http or https address"));
        }
        if flag("quit_apps") {
            let mut keep = strings(&p["keep"]);
            keep.extend(open_app.map(str::to_string));
            steps.push(("quit_apps", Step::Quit { keep, only: None }));
        }
        if flag("clear_clipboard") {
            steps.push(("clear_clipboard", Step::ClearClipboard));
        }
        if flag("empty_downloads") {
            steps.push(("empty_downloads", Step::EmptyDownloads));
        }
        if let Some(v) = p["volume"].as_f64() {
            steps.push(("volume", Step::Volume(v)));
        }
        if let Some(v) = p["brightness"].as_f64() {
            steps.push(("brightness", Step::Brightness(v)));
        }
        // Absent leaves it as it is.
        if let Some(on) = p["bluetooth"].as_bool() {
            steps.push(("bluetooth", Step::Bluetooth(on)));
        }
        if flag("dnd") {
            steps.push(("dnd", Step::Dnd));
        }
        if flag("hide_desktop_icons") {
            steps.push(("hide_desktop_icons", Step::Icons(false)));
        }
        if let Some(app) = open_app {
            steps.push(("open_app", Step::OpenApp(app)));
        }
        if let Some(url) = open_url {
            steps.push(("open_url", Step::OpenUrl(url)));
        }
        if flag("keep_awake") {
            steps.push(("keep_awake", Step::KeepAwake(true)));
        }
    } else {
        let only = strings(&p["quit_apps"]);
        if !only.is_empty() {
            steps.push(("quit_apps", Step::Quit { keep: Vec::new(), only: Some(only) }));
        }
        if flag("dnd_off") {
            steps.push(("dnd", Step::Dnd));
        }
        if flag("show_desktop_icons") {
            steps.push(("show_desktop_icons", Step::Icons(true)));
        }
        if flag("release_keep_awake") {
            steps.push(("keep_awake", Step::KeepAwake(false)));
        }
    }
    Ok(steps)
}

fn steps(shared: &Shared, request: &Value, phase: &str, body: &Value) -> Result<Answer, Failure> {
    let planned = plan(phase, body)?;
    if shared.preparing.swap(true, Ordering::SeqCst) {
        return Err(Failure::new("busy", "This device is already getting ready."));
    }
    let machine = &*shared.machine;
    let id = request["request_id"].as_str().unwrap_or("");
    let total = planned.len();
    let mut failed = 0;
    for (i, (step, action)) in planned.into_iter().enumerate() {
        let mut line = |status: &str, reason: Option<String>, app: Option<&str>| {
            if status == "failed" {
                failed += 1;
            }
            let mut m = json!({"type":"test.progress","request_id":id,"phase":phase,"step":step,"status":status,"index":i + 1,"total":total});
            if let Some(reason) = reason {
                m["reason"] = json!(reason);
            }
            if let Some(app) = app {
                m["app"] = json!(app);
            }
            (shared.send)(m);
        };
        let done: Done = match action {
            Step::Quit { keep, only } => {
                // Windows does not say which app has unsaved work (so `skip_unsaved` has nothing to act on): each is only
                // asked to close, so it can ask first.
                let has = |list: &[String], a: &App| list.iter().any(|b| b.eq_ignore_ascii_case(&a.bundle_id));
                let apps: Vec<App> = machine.apps().into_iter().filter(|a| !has(&keep, a) && only.as_ref().is_none_or(|o| has(o, a))).collect();
                if apps.is_empty() {
                    line("ok", Some("No apps to quit".into()), None);
                }
                for app in apps {
                    match quit_politely(machine, &app) {
                        Quit::Done => line("ok", None, Some(&app.name)),
                        Quit::StillRunning => {
                            let why = format!("Skipped {}: it did not quit (it may be asking about unsaved changes)", app.name);
                            line("skipped", Some(why), Some(&app.name))
                        }
                    }
                }
                continue;
            }
            Step::EmptyDownloads => match machine.downloads() {
                Some(folder) => match empty_folder(&folder, &machine.timestamp()) {
                    Ok(n) => {
                        let why = match n {
                            0 => "Nothing to move".to_string(),
                            1 => "Moved 1 item into a dated folder".to_string(),
                            n => format!("Moved {n} items into a dated folder"),
                        };
                        line("ok", Some(why), None);
                        continue;
                    }
                    Err(f) => Err(f),
                },
                None => Err(Failure::unsupported("There is no Downloads folder.")),
            },
            Step::ClearClipboard => machine.write_clipboard(""),
            Step::Volume(v) => machine.set_volume(v, false),
            Step::Brightness(v) => machine.set_brightness(v),
            Step::Bluetooth(on) => machine.set_bluetooth(on),
            Step::Dnd => Err(Failure::unsupported("Windows has no way to set Do Not Disturb from here.")),
            Step::Icons(shown) => machine.set_desktop_icons(shown),
            Step::OpenApp(app) => machine.open_app(app),
            Step::OpenUrl(url) => machine.open_url(url),
            Step::KeepAwake(on) => {
                shared.keep_awake.store(on, Ordering::SeqCst);
                Ok(())
            }
        };
        match done {
            Ok(()) => line("ok", None, None),
            Err(f) => line(if f.code == "unsupported" { "skipped" } else { "failed" }, Some(f.reason), None),
        }
    }
    shared.preparing.store(false, Ordering::SeqCst);
    if failed == 0 {
        Ok(Answer::default())
    } else {
        Err(Failure::new("failed", format!("{failed} step{} failed.", if failed == 1 { "" } else { "s" })))
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Mutex;

    /// Two apps; "Notes" never closes.
    #[derive(Default)]
    struct Fake {
        calls: Mutex<Vec<String>>,
        closed: Mutex<Vec<u32>>,
    }

    impl Fake {
        fn log(&self, s: String) -> Done {
            self.calls.lock().unwrap().push(s);
            Ok(())
        }
    }

    fn app(id: &str, name: &str, pid: u32) -> App {
        App { bundle_id: id.into(), name: name.into(), pid, active: false, hidden: false }
    }

    impl Machine for Fake {
        fn info(&self) -> Info {
            Info::default()
        }
        fn levels(&self) -> Levels {
            Levels::default()
        }
        fn set_volume(&self, level: f64, muted: bool) -> Done {
            self.log(format!("volume {level} {muted}"))
        }
        fn set_brightness(&self, _: f64) -> Done {
            Err(Failure::unsupported("This display's brightness cannot be set."))
        }
        fn set_bluetooth(&self, on: bool) -> Done {
            self.log(format!("bluetooth {on}"))
        }
        fn has_input_volume(&self) -> bool {
            true
        }
        fn set_input_volume(&self, level: f64) -> Done {
            self.log(format!("input {level}"))
        }
        fn power(&self, what: Power) -> Done {
            self.log(format!("{what:?}"))
        }
        fn apply_keep_awake(&self, _: bool) {}
        fn apps(&self) -> Vec<App> {
            vec![app("chrome.exe", "Chrome", 1), app("notes.exe", "Notes", 2)]
        }
        fn close(&self, pid: u32) {
            self.closed.lock().unwrap().push(pid);
        }
        fn force_quit(&self, pid: u32) {
            let _ = self.log(format!("force {pid}"));
        }
        fn is_running(&self, pid: u32) -> bool {
            pid == 2 || !self.closed.lock().unwrap().contains(&pid)
        }
        fn pause(&self, _: f64) {}
        fn open_app(&self, id: &str) -> Done {
            self.log(format!("open {id}"))
        }
        fn open_url(&self, url: &str) -> Done {
            self.log(format!("url {url}"))
        }
        fn set_appearance(&self, _: bool) -> Done {
            Ok(())
        }
        fn set_desktop_icons(&self, shown: bool) -> Done {
            self.log(format!("icons {shown}"))
        }
        fn downloads(&self) -> Option<std::path::PathBuf> {
            None
        }
        fn timestamp(&self) -> String {
            "now".into()
        }
        fn read_clipboard(&self) -> Result<String, Failure> {
            Ok("copied".into())
        }
        fn write_clipboard(&self, _: &str) -> Done {
            Ok(())
        }
        fn type_text(&self, text: &str) -> Done {
            self.log(format!("type {text}"))
        }
        fn ask_privacy(&self, camera: bool) -> Result<bool, Failure> {
            Ok(camera)
        }
    }

    fn setup() -> (Arc<Fake>, Shared, Arc<Mutex<Vec<Value>>>) {
        let fake = Arc::new(Fake::default());
        let sent = Arc::new(Mutex::new(Vec::new()));
        let into = sent.clone();
        let shared = Shared {
            machine: fake.clone(),
            send: Arc::new(move |v| into.lock().unwrap().push(v)),
            preparing: AtomicBool::new(false),
            keep_awake: AtomicBool::new(false),
        };
        (fake, shared, sent)
    }

    fn command(shared: &Shared, mut body: Value) -> Value {
        body["type"] = json!("command");
        body["request_id"] = json!("r1");
        run(shared, &body)
    }

    #[test]
    fn a_time_in_a_name_is_twelve_hour() {
        let at = |h, m| super::stamp([2027, 1, 2], [h, m, 9]);
        assert_eq!(at(0, 0), "2027-01-02 12.00.09 AM");
        assert_eq!(at(12, 30), "2027-01-02 12.30.09 PM");
        assert_eq!(at(16, 5), "2027-01-02 4.05.09 PM");
    }

    #[test]
    fn unknown_and_impossible_commands_say_unsupported() {
        let (_, s, _) = setup();
        for name in ["display.night_shift", "audio.set_output", "focus.dnd", "nope"] {
            let r = command(&s, json!({"name":name,"on":true}));
            assert_eq!((r["ok"].clone(), r["code"].clone()), (json!(false), json!("unsupported")), "{name}");
        }
    }

    #[test]
    fn every_listed_command_is_known() {
        let (_, s, _) = setup();
        for name in controls(true, false).iter().filter(|c| !FEATURES.contains(&c.as_str())) {
            assert_ne!(command(&s, json!({"name":name}))["code"], "unsupported", "{name}");
        }
        assert!(!controls(false, false).contains(&"audio.set_input_volume".to_string()));
        assert!(controls(false, true).contains(&"bluetooth".to_string()) && !controls(false, false).contains(&"bluetooth".to_string()));
    }

    #[test]
    fn destructive_commands_need_a_confirmation() {
        let (fake, s, _) = setup();
        assert_eq!(command(&s, json!({"name":"power.restart"}))["code"], "confirm_required");
        assert_eq!(command(&s, json!({"name":"power.restart","confirm":"token-123456"}))["ok"], true);
        assert_eq!(command(&s, json!({"name":"power.lock"}))["ok"], true);
        assert_eq!(*fake.calls.lock().unwrap(), vec!["Restart", "Lock"]);
    }

    #[test]
    fn apps_are_listed_and_quit_politely() {
        let (fake, s, _) = setup();
        assert_eq!(command(&s, json!({"name":"apps.list"}))["apps"][1]["bundle_id"], "notes.exe");
        assert_eq!(command(&s, json!({"name":"apps.quit","bundle_id":"CHROME.exe"}))["ok"], true);
        assert_eq!(command(&s, json!({"name":"apps.quit","bundle_id":"notes.exe"}))["code"], "still_running");
        assert!(fake.calls.lock().unwrap().is_empty());
        assert_eq!(command(&s, json!({"name":"apps.quit","bundle_id":"a b"}))["code"], "invalid");
    }

    #[test]
    fn prepare_runs_in_order_and_skips_what_it_cannot_do() {
        let (fake, s, sent) = setup();
        let r = command(&s, json!({"name":"test.prepare","preset":{"keep_awake":true,"open_url":"https://example.com","quit_apps":true,
            "keep":["chrome.exe"],"volume":0.5,"brightness":0.8,"bluetooth":false,"dnd":true,"hide_desktop_icons":true}}));
        assert_eq!(r["ok"], true);
        let lines: Vec<(String, String)> =
            sent.lock().unwrap().iter().map(|m| (m["step"].as_str().unwrap().into(), m["status"].as_str().unwrap().into())).collect();
        let want = [
            ("quit_apps", "skipped"),
            ("volume", "ok"),
            ("brightness", "skipped"),
            ("bluetooth", "ok"),
            ("dnd", "skipped"),
            ("hide_desktop_icons", "ok"),
            ("open_url", "ok"),
            ("keep_awake", "ok"),
        ];
        assert_eq!(lines, want.map(|(a, b)| (a.to_string(), b.to_string())));
        assert_eq!(sent.lock().unwrap()[0]["total"], 8);
        assert_eq!(fake.closed.lock().unwrap().as_slice(), &[2]);
        assert!(s.keep_awake.load(Ordering::SeqCst));

        sent.lock().unwrap().clear();
        let r = command(&s, json!({"name":"test.finish","after":{"release_keep_awake":true,"show_desktop_icons":true}}));
        assert_eq!(r["ok"], true);
        assert_eq!(sent.lock().unwrap()[0]["phase"], "finish");
        assert!(!s.keep_awake.load(Ordering::SeqCst));
        assert_eq!(command(&s, json!({"name":"test.prepare","preset":{"volume":2}}))["code"], "invalid");
    }

    #[test]
    fn downloads_are_moved_never_deleted() {
        let dir = std::env::temp_dir().join(format!("grlab-downloads-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(&dir).unwrap();
        for n in ["a.pdf", ".hidden", "b.crdownload", "desktop.ini"] {
            std::fs::write(dir.join(n), "x").unwrap();
        }
        assert_eq!(empty_folder(&dir, "2026-12-23"), Ok(1));
        assert!(dir.join("Before test 2026-12-23/a.pdf").exists());
        assert!(dir.join("b.crdownload").exists() && dir.join(".hidden").exists());
        assert_eq!(empty_folder(&dir, "later"), Ok(0));
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn names_become_bundle_ids_and_urls_are_checked() {
        assert_eq!(bundle_id_from("My App.EXE"), "my_app.exe");
        assert!(is_bundle_id(&bundle_id_from("Fotos — Éditeur")));
        assert!(is_web_url("https://example.com/a?b=1"));
        assert!(!is_web_url("file:///c:/x") && !is_web_url("https://") && !is_web_url("http://a b"));
    }
}
