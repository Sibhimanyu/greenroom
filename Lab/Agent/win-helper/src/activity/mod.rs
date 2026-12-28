//! `activity.event` (PROTOCOL.md 6.24), during a real session only: the app in front, what a tester's click was on
//! (UI Automation, on a thread of its own, never the input hook's), and `idle`. rules.rs decides, windows.rs looks.
//!
//! The controller says `start` / `stop`; the input hooks say `input` for every mouse or key of the tester's (never the
//! observer's) and `click` for a press. Only the newest click waits to be looked at.

pub mod rules;
#[cfg(windows)]
pub mod windows;

use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::mpsc::{Receiver, RecvTimeoutError, Sender};
use std::sync::{Arc, Condvar, Mutex, MutexGuard};
use std::time::{Duration, Instant};

use serde_json::Value;

use crate::input::inject::Area;
use crate::Outbox;
use rules::{App, Apps, Idle, Node};

/// The window in front is also looked at this often, in case the hook missed a change (and for `idle`).
const TICK: Duration = Duration::from_millis(250);

/// The window under a point.
#[derive(Debug, Clone, PartialEq)]
pub struct Hit {
    pub window: u64,
    /// The helper's own, or the web test's browser: not asked about.
    pub skip: bool,
    pub class: String,
    /// Read only to keep it out of a name; never sent.
    pub title: String,
    pub app: App,
}

/// What is looked at on the PC. Each thread makes its own.
pub trait Screen {
    /// Once, on the looking thread, so the first click does not pay for setting up.
    fn prepare(&mut self) {}
    /// The window in front and whose it is.
    fn front(&mut self) -> Option<(u64, App)>;
    /// The window in front, without asking whose.
    fn front_window(&mut self) -> u64;
    fn under(&mut self, x: i32, y: i32) -> Option<Hit>;
    /// The element at the point, then its parents (up to `rules::CLIMB`; up to `rules::MENU_DEPTH` from a menu item).
    fn elements(&mut self, x: i32, y: i32) -> Vec<Node>;
    /// The name of one of the elements last returned.
    fn name(&mut self, index: usize) -> Option<String>;
    /// Whether that tab has a button of its own inside it (to close it). Not knowing is yes.
    fn closable(&mut self, index: usize) -> bool;
    /// The titles of all windows of the program that owns this one. Only compared with, never sent.
    fn titles(&mut self, window: u64) -> Vec<String>;
    /// The captured display.
    fn display(&mut self) -> Area;
}

pub type MakeScreen = Arc<dyn Fn() -> Box<dyn Screen> + Send + Sync>;

#[derive(Debug, Clone, Copy)]
struct Click {
    x: i32,
    y: i32,
    t: u64,
    front: u64,
    at: Instant,
    session: u64,
}

enum Msg {
    Start,
    Stop,
    Front,
    /// An event made on another thread, for the session it names.
    Say(u64, Value),
}

struct Shared {
    /// Odd while a session runs; goes up at every start and stop.
    session: AtomicU64,
    /// The input hooks are in, so quiet means quiet.
    watching: AtomicBool,
    idle: Mutex<Idle>,
    click: (Mutex<Option<Click>>, Condvar),
}

fn lock<T>(m: &Mutex<T>) -> MutexGuard<'_, T> {
    m.lock().unwrap_or_else(|e| e.into_inner())
}

#[derive(Clone)]
pub struct Activity {
    tx: Sender<Msg>,
    shared: Arc<Shared>,
}

impl Activity {
    fn running(&self) -> Option<u64> {
        Some(self.shared.session.load(Ordering::SeqCst)).filter(|s| s % 2 == 1)
    }

    pub fn start(&self) {
        if self.running().is_none() {
            self.shared.session.fetch_add(1, Ordering::SeqCst);
            let _ = self.tx.send(Msg::Start);
        }
    }

    pub fn stop(&self) {
        if self.running().is_some() {
            self.shared.session.fetch_add(1, Ordering::SeqCst);
            *lock(&self.shared.click.0) = None;
            let _ = self.tx.send(Msg::Stop);
        }
    }

    /// From the input thread, once its hooks are in (or gone). `t`: agent microseconds.
    #[cfg_attr(not(windows), allow(dead_code))]
    pub fn watching(&self, on: bool, t: u64) {
        *lock(&self.shared.idle) = Idle::new(t);
        self.shared.watching.store(on, Ordering::SeqCst);
    }

    /// Any mouse or key of the tester's. Cheap: it is called from the input hook.
    #[cfg_attr(not(windows), allow(dead_code))]
    pub fn input(&self, t: u64) {
        let Some(session) = self.running() else { return };
        if let Some(event) = lock(&self.shared.idle).input(t) {
            let _ = self.tx.send(Msg::Say(session, event));
        }
    }

    /// A press by the tester. `front`: the window in front at that moment. Also from the input hook: it only leaves a
    /// note for the looking thread, over any older one.
    #[cfg_attr(not(windows), allow(dead_code))]
    pub fn click(&self, x: i32, y: i32, front: u64, t: u64) {
        let Some(session) = self.running() else { return };
        *lock(&self.shared.click.0) = Some(Click { x, y, t, front, at: Instant::now(), session });
        self.shared.click.1.notify_one();
    }

    /// The window in front changed (the WinEvent hook).
    #[cfg_attr(not(windows), allow(dead_code))]
    pub fn front_changed(&self) {
        let _ = self.tx.send(Msg::Front);
    }
}

pub fn spawn(out: Outbox, screen: MakeScreen) -> Activity {
    let (tx, rx) = std::sync::mpsc::channel();
    let shared = Arc::new(Shared {
        session: AtomicU64::new(0),
        watching: AtomicBool::new(false),
        idle: Mutex::new(Idle::new(0)),
        click: (Mutex::new(None), Condvar::new()),
    });
    let activity = Activity { tx, shared };
    let (engine, looker, make) = (activity.clone(), activity.clone(), screen.clone());
    std::thread::spawn(move || run(engine, rx, out, screen()));
    std::thread::spawn(move || look(looker, make()));
    activity
}

fn run(activity: Activity, rx: Receiver<Msg>, out: Outbox, mut screen: Box<dyn Screen>) {
    let send = |event: Value| {
        let _ = out.send(crate::Outgoing::Text(crate::ui::relay(event)));
    };
    let mut apps = None::<Apps>;
    loop {
        match rx.recv_timeout(TICK) {
            Ok(Msg::Start) => {
                apps = Some(Apps::default());
                if let Some(t) = crate::clock::agent_now_us() {
                    *lock(&activity.shared.idle) = Idle::new(t);
                }
            }
            Ok(Msg::Stop) => apps = None,
            Ok(Msg::Say(session, event)) => {
                if apps.is_some() && activity.running() == Some(session) {
                    send(event);
                }
                continue;
            }
            Ok(Msg::Front) | Err(RecvTimeoutError::Timeout) => {}
            Err(RecvTimeoutError::Disconnected) => return,
        }
        let (Some(apps), Some(t)) = (apps.as_mut(), crate::clock::agent_now_us()) else { continue };
        if activity.running().is_none() {
            continue;
        }
        if let Some(event) = screen.front().and_then(|(_, app)| apps.front(app, t)) {
            send(event);
        }
        if activity.shared.watching.load(Ordering::SeqCst) {
            // Held while sending, so an `on:false` cannot overtake this `on:true`.
            let mut idle = lock(&activity.shared.idle);
            if let Some(event) = idle.tick(t) {
                send(event);
            }
        }
    }
}

/// What one click was on, or nothing when that cannot be told in time.
fn element_at(click: Click, screen: &mut dyn Screen) -> Option<Value> {
    let hit = screen.under(click.x, click.y).filter(|h| !h.skip)?;
    let chain = screen.elements(click.x, click.y);
    let index = rules::choose(&chain, click.x, click.y)?;
    let words = words(&hit, &chain, index, screen);
    let event = rules::element(click.t, &hit.app, &chain[index], &words, &hit.class, click.x, click.y, screen.display())?;
    let (front, under) = (screen.front_window(), screen.under(click.x, click.y)?.window);
    (rules::still_there(click.front, front, hit.window, under) && click.at.elapsed().as_millis() <= rules::ELEMENT_LIMIT_MS).then_some(event)
}

/// The names around element `index`, read only when its own may be sent.
fn words(hit: &Hit, chain: &[Node], index: usize, screen: &mut dyn Screen) -> rules::Words {
    let node = &chain[index];
    if !rules::wants_name(node, &hit.class) {
        return rules::Words::default();
    }
    let role = rules::role(node.control_type);
    let name = screen.name(index);
    let menus = if role == "menuitem" { rules::menus_above(chain, index).into_iter().map(|i| screen.name(i)).collect() } else { Some(Vec::new()) };
    let mut titles = vec![hit.title.clone()];
    // A menu is a window without a title, and a menu item or a tab may be named after another window.
    if hit.title.is_empty() || matches!(role, "menuitem" | "tab") {
        titles.extend(screen.titles(hit.window));
    }
    let closable = role == "tab" && screen.closable(index);
    rules::Words { name, menus, titles, closable }
}

fn look(activity: Activity, mut screen: Box<dyn Screen>) {
    screen.prepare();
    loop {
        let click = {
            let (slot, woken) = &activity.shared.click;
            let mut waiting = lock(slot);
            loop {
                match waiting.take() {
                    Some(click) => break click,
                    None => waiting = woken.wait(waiting).unwrap_or_else(|e| e.into_inner()),
                }
            }
        };
        if activity.running() != Some(click.session) {
            continue;
        }
        if let Some(event) = element_at(click, screen.as_mut()) {
            let _ = activity.tx.send(Msg::Say(click.session, event));
        }
    }
}

#[cfg(windows)]
pub fn real_screen() -> MakeScreen {
    Arc::new(|| Box::new(windows::WindowsScreen::new()))
}

#[cfg(not(windows))]
pub fn real_screen() -> MakeScreen {
    Arc::new(|| Box::new(synthetic::Blank))
}

/// Pretend screens for `--selftest`, the tests and other systems.
pub mod synthetic {
    use super::*;

    /// Nothing to see (off Windows).
    #[cfg_attr(windows, allow(dead_code))]
    pub struct Blank;

    impl Screen for Blank {
        fn front(&mut self) -> Option<(u64, App)> {
            None
        }
        fn front_window(&mut self) -> u64 {
            0
        }
        fn under(&mut self, _: i32, _: i32) -> Option<Hit> {
            None
        }
        fn elements(&mut self, _: i32, _: i32) -> Vec<Node> {
            Vec::new()
        }
        fn name(&mut self, _: usize) -> Option<String> {
            None
        }
        fn closable(&mut self, _: usize) -> bool {
            false
        }
        fn titles(&mut self, _: u64) -> Vec<String> {
            Vec::new()
        }
        fn display(&mut self) -> Area {
            Area { left: 0, top: 0, width: 0, height: 0 }
        }
    }

    /// One app in window 1 with a button that fills the left half; the right half is the web test's browser.
    pub struct OneButton;

    impl Screen for OneButton {
        fn front(&mut self) -> Option<(u64, App)> {
            Some((1, App { name: "Pretend".into(), id: "pretend.exe".into() }))
        }
        fn front_window(&mut self) -> u64 {
            1
        }
        fn under(&mut self, x: i32, _: i32) -> Option<Hit> {
            let app = self.front()?.1;
            Some(Hit { window: 1, skip: x >= 500, class: String::new(), title: "A title".into(), app })
        }
        fn elements(&mut self, _: i32, _: i32) -> Vec<Node> {
            vec![Node { control_type: 50000, password: false, enabled: true, invokable: true, rect: (0, 0, 500, 500) }]
        }
        fn name(&mut self, _: usize) -> Option<String> {
            Some("Go".into())
        }
        fn closable(&mut self, _: usize) -> bool {
            false
        }
        fn titles(&mut self, _: u64) -> Vec<String> {
            vec!["A title".into()]
        }
        fn display(&mut self) -> Area {
            Area { left: 0, top: 0, width: 1000, height: 500 }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn click(x: i32, front: u64) -> Click {
        Click { x, y: 10, t: 5, front, at: Instant::now(), session: 1 }
    }

    /// One element of a control type under a menu, in a program whose other window may be titled after it.
    struct Named(i32, &'static str);

    impl Screen for Named {
        fn front(&mut self) -> Option<(u64, App)> {
            synthetic::OneButton.front()
        }
        fn front_window(&mut self) -> u64 {
            1
        }
        fn under(&mut self, x: i32, y: i32) -> Option<Hit> {
            synthetic::OneButton.under(x, y)
        }
        fn elements(&mut self, _: i32, _: i32) -> Vec<Node> {
            let node = |control_type| Node { control_type, password: false, enabled: true, invokable: true, rect: (0, 0, 500, 500) };
            vec![node(self.0), node(50009)]
        }
        fn name(&mut self, index: usize) -> Option<String> {
            Some(if index == 0 { "Page" } else { self.1 }.into())
        }
        fn closable(&mut self, _: usize) -> bool {
            self.1 == "closable"
        }
        fn titles(&mut self, _: u64) -> Vec<String> {
            vec![if self.1 == "titled" { "Page - Browser".into() } else { String::new() }]
        }
        fn display(&mut self) -> Area {
            synthetic::OneButton.display()
        }
    }

    #[test]
    fn menus_close_buttons_and_every_window_title_are_looked_at() {
        let said = |control_type, around| {
            let e = element_at(click(10, 1), &mut Named(control_type, around)).unwrap();
            (e["name"].as_str().unwrap().to_string(), e["ctx"].as_str().unwrap().to_string())
        };
        assert_eq!(said(50011, "Edit"), ("Page".into(), "Edit".into()));
        assert_eq!(said(50011, "History"), (String::new(), "History".into()));
        assert_eq!(said(50011, "titled").0, "");
        assert_eq!(said(50019, "plain").0, "Page");
        assert_eq!(said(50019, "closable").0, "");
        assert_eq!(said(50019, "titled").0, "");
    }

    #[test]
    fn a_click_is_looked_up_except_in_the_web_test_or_when_too_late() {
        let mut screen = synthetic::OneButton;
        let e = element_at(click(10, 1), &mut screen).unwrap();
        assert_eq!((e["name"].as_str(), e["app"].as_str(), e["t"].as_u64()), (Some("Go"), Some("Pretend"), Some(5)));
        assert!(element_at(click(600, 1), &mut screen).is_none(), "the web test's browser");
        assert!(element_at(click(10, 9), &mut screen).is_some(), "the click brought its window forward");
        let late = Click { at: Instant::now() - Duration::from_millis(300), ..click(10, 1) };
        assert!(element_at(late, &mut screen).is_none());
    }
}
