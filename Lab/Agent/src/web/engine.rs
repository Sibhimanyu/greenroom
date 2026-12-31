//! Tabs, visits, clicks and page health, from Chrome's events (PROTOCOL.md 6.23). One task owns all of it, so the
//! order Chrome said things in is the order they are sent in. Nothing here waits on a page: set-up is pipelined,
//! clock measurements run on their own, and the only answers waited for come from the browser process.

use std::collections::{HashMap, HashSet};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use std::time::Duration;

use serde_json::{json, Map, Value};
use tokio::sync::mpsc::{UnboundedReceiver, UnboundedSender};
use tokio::time::Instant;

use super::cdp::{Cdp, Event};
use super::clean;
use super::pageclock::{PageClock, Sample, GOOD_RTT_US};
use crate::clock::MonotonicClock;

/// The recorder put into every page.
pub const RECORDER: &str = include_str!("../../web/recorder.js");
/// The isolated world it lives in: the page cannot see it, call it or break it.
pub const WORLD: &str = "greenroom-lab";
const BINDING: &str = "labSend";
/// The service's own listener: that a key was pressed in a field, never which.
const KEY_BINDING: &str = "labKey";
const KEYS: &str = "(()=>{if(window.__labKeys)return;window.__labKeys=1;addEventListener('keydown',e=>{const t=e.composedPath()[0];if(t&&(t.isContentEditable||/^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName)))labKey('')},true)})()";
/// A query or fragment that changes again this soon (or this soon after typing) is still being written.
const SETTLE_ADDRESS: Duration = Duration::from_millis(1500);

/// Waited for after a new page: its title and first view.
const SETTLE_LOAD: Duration = Duration::from_millis(1500);
/// After a route change or a page restored from the back-forward cache.
const SETTLE_ROUTE: Duration = Duration::from_millis(200);
/// A click's answer is held this long, in case a navigation shows it was one.
const ANSWER_HOLD: Duration = Duration::from_millis(300);
/// A navigation this soon after a click came from it.
const CLICK_NAVIGATES_US: u64 = 2_000_000;
/// A tab that closed waits this long, to know whether the whole browser is closing.
const CLOSE_HOLD: Duration = Duration::from_millis(600);
/// The first page is measured (so: fully set up) before the link is opened in it, but no longer than this.
const SET_UP_LIMIT: Duration = Duration::from_secs(8);
/// How often each page's clock is measured again.
const CLOCK_EVERY: Duration = Duration::from_secs(2);
/// A new page's messages wait this long for a measurement good enough to time them with.
const FIRST_OFFSET_LIMIT: Duration = Duration::from_millis(500);
/// Exchanges tried in a row while none is good.
const FIRST_TRIES: u32 = 10;
const HEALTH_PER_VISIT: u32 = 60;
const BROWSER_CALL: Duration = Duration::from_secs(1);
/// How long after going back or forward Chrome's history may still show the page that was left.
const HISTORY_CATCHES_UP: Duration = Duration::from_millis(500);

#[derive(Debug, Clone)]
pub struct Options {
    pub url: String,
    pub salt: String,
    pub clock: MonotonicClock,
    pub recorder: String,
    pub timing: Arc<Timing>,
}

/// How far the page times of a test can be out, for whoever wants to know.
#[derive(Debug, Default)]
pub struct Timing {
    /// The largest uncertainty (half the best round trip) any message was mapped with.
    pub worst_uncertainty_us: AtomicU64,
    /// Messages mapped before their page had any measurement.
    pub unmeasured: AtomicU64,
}

/// Why the test is over, told from outside.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Control {
    /// `web.close`, or the session ended.
    End,
    /// The helper saw its Chrome quit.
    BrowserGone,
    HelperLost,
}

#[derive(Debug, Clone, PartialEq)]
pub enum Out {
    /// The link is being opened.
    Open,
    /// The `e` of a `web.event`, already through the gate.
    Event(Value),
    /// The last thing said, with the reason when nobody asked for it.
    Closed(Option<String>),
    Failed(String),
}

/// Runs one test until Chrome goes or `control` says so (or is dropped).
pub async fn run(port: u16, opts: Options, mut control: UnboundedReceiver<Control>, out: UnboundedSender<Out>) {
    let fail = |out: &UnboundedSender<Out>| {
        let _ = out.send(Out::Failed("Chrome could not be reached.".into()));
    };
    let Ok((cdp, mut events)) = Cdp::connect(port).await else { return fail(&out) };
    cdp.send(None, "Target.setDiscoverTargets", json!({"discover": true}));
    let attach = json!({"autoAttach": true, "waitForDebuggerOnStart": true, "flatten": true});
    if cdp.call(None, "Target.setAutoAttach", attach, Duration::from_secs(10)).await.is_err() {
        return fail(&out);
    }
    let (samples_tx, mut samples) = tokio::sync::mpsc::unbounded_channel();
    let mut engine = Engine {
        cdp,
        opts,
        out: out.clone(),
        samples: samples_tx,
        sessions: HashMap::new(),
        tabs: HashMap::new(),
        visits: 0,
        tab_count: 0,
        opened: false,
        first_page: None,
        started: Instant::now(),
        asked_for_tab: false,
        closing: Vec::new(),
        offset: None,
        measured: Instant::now(),
    };
    let mut tick = tokio::time::interval(Duration::from_millis(25));
    tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
    let (how, reason) = loop {
        tokio::select! {
            e = events.recv() => match e {
                Some(e) => engine.event(e).await,
                // The helper closes Chrome when a session stops: that the test was ended is already waiting here.
                None => match control.try_recv() {
                    Ok(Control::End | Control::HelperLost) => break ("ended", None),
                    _ => break ("closed_browser", Some("Chrome was closed.")),
                },
            },
            c = control.recv() => {
                // What Chrome had already said is still part of the test.
                for _ in 0..5000 {
                    let Ok(e) = events.try_recv() else { break };
                    engine.event(e).await;
                }
                match c.unwrap_or(Control::End) {
                    Control::End => break ("ended", None),
                    Control::BrowserGone => break ("closed_browser", Some("Chrome was closed.")),
                    Control::HelperLost => {
                        engine.finish("ended").await;
                        engine.cdp.send(None, "Browser.close", json!({}));
                        break ("ended", Some("The session helper stopped."));
                    }
                }
            }
            Some((session, context, sample, last)) = samples.recv() => engine.sampled(&session, context, sample, last),
            _ = tick.tick() => engine.tick().await,
        }
    };
    engine.finish(how).await;
    let _ = out.send(Out::Closed(reason.map(str::to_string)));
}

struct Ctx {
    frame: String,
    /// The recorder's world, not the page's.
    ours: bool,
    clock: PageClock,
    measuring: bool,
    /// Messages waiting for the first good measurement, and until when. `ready` once that has been decided.
    waiting: Vec<Recorded>,
    until: Option<Instant>,
    ready: bool,
}

/// One message from the recorder, not yet timed.
struct Recorded {
    kind: String,
    page_ms: f64,
    arrived: u64,
    body: Map<String, Value>,
}

/// One attached page or cross-site frame.
struct Session {
    tab: String,
    page: bool,
    contexts: HashMap<i64, Ctx>,
    /// Frame id to its address.
    frames: HashMap<String, String>,
    /// Request id to host and resource type, for health.
    requests: HashMap<String, (String, String)>,
}

struct Pending {
    due: Instant,
    via: &'static str,
    from: Option<String>,
    held: Vec<Value>,
}

struct Visit {
    id: String,
    url: String,
    start_us: u64,
    /// A route change: the same document as the visit before.
    same_document: bool,
    previous: Option<String>,
    /// Until `visit.start` has gone out.
    pending: Option<Pending>,
    health: u32,
}

struct Click {
    session: String,
    context: i64,
    page_ms: f64,
    t: u64,
    visit: String,
    navigated_ms: Option<u64>,
    download: bool,
    answer: Option<(String, u64)>,
    due: Option<Instant>,
    done: bool,
}

struct Tab {
    id: String,
    first: bool,
    visit: Option<Visit>,
    last_visit: Option<String>,
    opener_visit: Option<String>,
    had_visit: bool,
    /// History entry ids seen, and where the tab is.
    known: HashSet<i64>,
    index: i64,
    entry: i64,
    navigation_type: Option<String>,
    requested: Option<String>,
    clicks: Vec<Click>,
    /// The loading document: loader id, start (Chrome's monotonic seconds), status.
    document: Option<(String, f64, Option<u64>)>,
    /// A page that did not load, said once its error page is the visit.
    failed: Option<Value>,
    page_size: Option<Value>,
    /// The last finished visit's address, for the next title's sake.
    last_url: Option<String>,
    settling: Option<Settling>,
    /// The last change of only the query or fragment, and the last key press in a field.
    address_us: Option<u64>,
    key_us: Option<u64>,
}

/// An address still being written (search as you type): no visit until it stops changing.
struct Settling {
    url: String,
    /// When it last changed: where the new visit begins.
    changed_us: u64,
    due: Instant,
    /// What the visit saw since that change: the new one's, unless the address changes again.
    held: Vec<Value>,
}

/// Whether only a query (a route's included) or a fragment that is not a route differs. A route (`#/...`) is a path.
fn same_page(a: &str, b: &str) -> bool {
    fn path(u: &str) -> (&str, Option<&str>) {
        let (address, fragment) = u.split_once('#').unwrap_or((u, ""));
        let before_query = |s| str::split(s, '?').next().unwrap_or("");
        (before_query(address), fragment.starts_with('/').then(|| before_query(fragment)))
    }
    path(a) == path(b)
}

struct History {
    index: i64,
    entry: i64,
    all: Vec<i64>,
    transition: String,
    title: String,
}

struct Engine {
    cdp: Cdp,
    opts: Options,
    out: UnboundedSender<Out>,
    /// Session, context, the measurement, and whether it is the last of its run.
    samples: UnboundedSender<(String, i64, Option<Sample>, bool)>,
    sessions: HashMap<String, Session>,
    /// By target id, which is also the top frame's id.
    tabs: HashMap<String, Tab>,
    visits: u32,
    tab_count: u32,
    opened: bool,
    /// The first page's session while it is being set up, and since when.
    first_page: Option<(String, Instant)>,
    started: Instant,
    asked_for_tab: bool,
    closing: Vec<(Instant, String, u64)>,
    /// The latest measured offset of any page, for a page not yet measured.
    offset: Option<i64>,
    measured: Instant,
}

fn str_of(v: &Value) -> &str {
    v.as_str().unwrap_or("")
}

impl Engine {
    fn now(&self) -> u64 {
        self.opts.clock.now_us()
    }

    /// The gate: nothing reaches `out` any other way.
    fn send(&self, e: Value) {
        if let Some(e) = clean::event(&e, &self.opts.salt) {
            let _ = self.out.send(Out::Event(e));
        }
    }

    /// An event of a visit: held back while that visit's `visit.start` is.
    fn emit(&mut self, tab: &str, visit: &str, mut e: Value) {
        let Some(t) = self.tabs.get_mut(tab) else { return };
        e["tab"] = json!(t.id);
        e["visit"] = json!(visit);
        if let Some(s) = t.settling.as_mut().filter(|_| t.visit.as_ref().is_some_and(|v| v.id == visit)) {
            // An answer goes where its click went.
            if e.get("of").unwrap_or(&e["t"]).as_u64().is_some_and(|at| at >= s.changed_us) {
                s.held.push(e);
                return;
            }
        }
        if let Some(p) = t.visit.as_mut().filter(|v| v.id == visit).and_then(|v| v.pending.as_mut()) {
            p.held.push(e);
            return;
        }
        self.send(e);
    }

    /// Everything a new page or frame needs, before it runs a line of its own. Sent without waiting: a paused page
    /// answers some of these only once it is let go.
    fn set_up(&self, session: &str) {
        let s = Some(session);
        self.cdp.send(s, "Page.enable", json!({}));
        self.cdp.send(s, "Runtime.enable", json!({}));
        self.cdp.send(s, "Runtime.addBinding", json!({"name": BINDING, "executionContextName": WORLD}));
        self.cdp.send(s, "Page.addScriptToEvaluateOnNewDocument", json!({"source": self.opts.recorder, "worldName": WORLD, "runImmediately": true}));
        self.cdp.send(s, "Runtime.addBinding", json!({"name": KEY_BINDING, "executionContextName": WORLD}));
        self.cdp.send(s, "Page.addScriptToEvaluateOnNewDocument", json!({"source": KEYS, "worldName": WORLD, "runImmediately": true}));
        self.cdp.send(s, "Network.enable", json!({"maxTotalBufferSize": 0, "maxResourceBufferSize": 0, "maxPostDataSize": 0}));
        self.cdp.send(s, "Inspector.enable", json!({}));
        self.cdp.send(s, "Target.setAutoAttach", json!({"autoAttach": true, "waitForDebuggerOnStart": true, "flatten": true}));
    }

    fn attached(&mut self, parent: Option<String>, p: &Value) {
        let session = str_of(&p["sessionId"]).to_string();
        let info = &p["targetInfo"];
        let (target, kind, url) = (str_of(&info["targetId"]).to_string(), str_of(&info["type"]), str_of(&info["url"]).to_string());
        let new = |tab: String, page: bool, frames: HashMap<String, String>| Session { tab, page, contexts: HashMap::new(), frames, requests: HashMap::new() };
        let frames = HashMap::from([(target.clone(), url.clone())]);
        let mut first = false;
        match kind {
            "page" if parent.is_none() && !url.starts_with("devtools:") && info["subtype"].as_str() != Some("prerender") => {
                if !self.tabs.contains_key(&target) {
                    self.tab_count += 1;
                    first = !self.opened;
                    let opener = info["openerId"].as_str().and_then(|o| self.tabs.get(o)).and_then(|t| t.visit.as_ref().map(|v| v.id.clone()));
                    if let Some(o) = info["openerId"].as_str() {
                        self.navigating(o, false);
                    }
                    self.tabs.insert(
                        target.clone(),
                        Tab {
                            id: format!("t{}", self.tab_count),
                            first,
                            visit: None,
                            last_visit: None,
                            opener_visit: opener,
                            had_visit: false,
                            known: HashSet::new(),
                            index: 0,
                            entry: -1,
                            navigation_type: None,
                            requested: None,
                            clicks: Vec::new(),
                            document: None,
                            failed: None,
                            page_size: None,
                            last_url: None,
                            settling: None,
                            address_us: None,
                            key_us: None,
                        },
                    );
                }
                self.sessions.insert(session.clone(), new(target.clone(), true, frames));
                self.set_up(&session);
            }
            "page" => self.set_up(&session),
            "iframe" => {
                if let Some(tab) = parent.as_ref().and_then(|p| self.sessions.get(p)).map(|s| s.tab.clone()) {
                    self.sessions.insert(session.clone(), new(tab, false, frames));
                    self.set_up(&session);
                }
            }
            _ => {}
        }
        // Whatever it is, it was paused for us and is let go.
        self.cdp.send(Some(&session), "Runtime.runIfWaitingForDebugger", json!({}));
        if first {
            self.opened = true;
            self.first_page = Some((session, Instant::now()));
        }
    }

    fn open_link(&mut self) {
        if let Some((session, _)) = self.first_page.take() {
            self.cdp.send(Some(&session), "Page.navigate", json!({"url": self.opts.url, "transitionType": "typed"}));
            let _ = self.out.send(Out::Open);
        }
    }

    async fn history(&self, session: &str) -> Option<History> {
        let r = self.cdp.call(Some(session), "Page.getNavigationHistory", json!({}), BROWSER_CALL).await.ok()?;
        let entries = r["entries"].as_array()?;
        let index = r["currentIndex"].as_i64()?;
        let current = entries.get(usize::try_from(index).ok()?)?;
        Some(History {
            index,
            entry: current["id"].as_i64()?,
            all: entries.iter().filter_map(|e| e["id"].as_i64()).collect(),
            transition: str_of(&current["transitionType"]).to_string(),
            title: str_of(&current["title"]).to_string(),
        })
    }

    fn session_of(&self, tab: &str) -> Option<String> {
        self.sessions.iter().find(|(_, s)| s.page && s.tab == tab).map(|(id, _)| id.clone())
    }

    /// The top document committed, or its address changed without a load.
    async fn committed(&mut self, session: &str, tab: String, url: String, restored: bool, same_document: bool) {
        let now = self.now();
        let had_visit = self.tabs.get(&tab).is_some_and(|t| t.had_visit);
        if url == "about:blank" && !had_visit {
            return;
        }
        self.deliver_tab(&tab);
        let mut history = self.history(session).await;
        if !same_document {
            // On a slow PC Chrome says the page is back before its history does: read then, "back" looks like a reload.
            let was = self.tabs.get(&tab).filter(|t| t.had_visit && went_through_history(restored, t.navigation_type.as_deref())).map(|t| t.entry);
            let until = Instant::now() + HISTORY_CATCHES_UP;
            while was.is_some() && history.as_ref().map(|h| h.entry) == was && Instant::now() < until {
                tokio::time::sleep(Duration::from_millis(20)).await;
                history = self.history(session).await;
            }
        }
        let Some(t) = self.tabs.get_mut(&tab) else { return };
        let traversed = history.as_ref().filter(|h| h.entry != t.entry && t.known.contains(&h.entry)).map(|h| if h.index < t.index { "back" } else { "forward" });
        let via = if same_document {
            traversed.unwrap_or("route")
        } else if !had_visit {
            if t.first { "open" } else { "new_tab" }
        } else if t.navigation_type.as_deref().is_some_and(|n| n.starts_with("reload")) {
            "reload"
        } else if let Some(v) = traversed {
            v
        } else if history.as_ref().is_some_and(|h| h.entry == t.entry) || t.requested.as_deref() == Some("reload") {
            "reload"
        } else if t.requested.is_some() {
            "link"
        } else {
            match history.as_ref().map(|h| h.transition.as_str()) {
                Some("reload") => "reload",
                Some("typed" | "address_bar" | "generated" | "keyword" | "keyword_generated" | "auto_bookmark" | "auto_toplevel") => "typed",
                _ => "link",
            }
        };
        if let Some(h) = &history {
            t.known.extend(h.all.iter().copied());
            (t.index, t.entry) = (h.index, h.entry);
        }
        if same_document {
            let salt = &self.opts.salt;
            let Some(v) = t.visit.as_mut() else { return };
            let latest = t.settling.as_ref().map_or(&v.url, |s| &s.url).clone();
            // An anchor or a rewrite of the same address is not another page.
            if clean::url(&latest, salt) == clean::url(&url, salt) {
                if latest != url {
                    match t.settling.as_mut() {
                        Some(s) => s.url = url,
                        None => v.url = url,
                    }
                    self.navigating(&tab, false);
                }
                return;
            }
            // Back and forward are deliberate; a query or fragment rewritten in quick succession, or while typing, is not yet a place.
            let minor = traversed.is_none() && same_page(&latest, &url);
            let soon = |at: Option<u64>| at.is_some_and(|at| now.saturating_sub(at) <= SETTLE_ADDRESS.as_micros() as u64);
            let wait = minor && (t.settling.is_some() || soon(t.address_us) || soon(t.key_us));
            if minor {
                t.address_us = Some(now);
            }
            if wait {
                let held = t.settling.take().map(|s| s.held).unwrap_or_default();
                t.settling = Some(Settling { url, changed_us: now, due: Instant::now() + SETTLE_ADDRESS, held: Vec::new() });
                self.release(&tab, held);
                self.navigating(&tab, false);
                return;
            }
        } else {
            (t.navigation_type, t.requested, t.address_us, t.key_us) = (None, None, None, None);
        }
        self.navigating(&tab, false);
        self.end_visit(&tab, via, Some(&url), now).await;
        self.begin_visit(&tab, url, via, same_document, restored, now);
    }

    /// Events that waited for an address to settle stay with the visit they were seen in.
    fn release(&mut self, tab: &str, held: Vec<Value>) {
        for e in held {
            match self.tabs.get_mut(tab).and_then(|t| t.visit.as_mut()).filter(|v| e["visit"] == v.id.as_str()).and_then(|v| v.pending.as_mut()) {
                Some(p) => p.held.push(e),
                None => self.send(e),
            }
        }
    }

    fn begin_visit(&mut self, tab: &str, url: String, via: &'static str, same_document: bool, restored: bool, start_us: u64) {
        self.visits += 1;
        let Some(t) = self.tabs.get_mut(tab) else { return };
        let settle = if same_document || restored { SETTLE_ROUTE } else { SETTLE_LOAD };
        let failed = if same_document { None } else { t.failed.take() };
        t.visit = Some(Visit {
            id: format!("v{}", self.visits),
            url,
            start_us,
            same_document,
            previous: t.last_visit.clone(),
            pending: Some(Pending { due: Instant::now() + settle, via, from: t.last_visit.clone().or_else(|| t.opener_visit.clone()), held: Vec::new() }),
            health: 0,
        });
        t.had_visit = true;
        if let Some(f) = failed {
            self.health(tab, f);
        }
    }

    /// The address has stopped changing (or something else is about to happen): it is the next visit, from when it
    /// last changed.
    async fn settle(&mut self, tab: &str) {
        let Some(t) = self.tabs.get_mut(tab) else { return };
        let Some(s) = t.settling.take() else { return };
        let Some(old) = t.visit.as_ref().map(|v| (v.id.clone(), v.url.clone())) else { return };
        // Back where it started (the text was erased): still the same visit.
        if clean::url(&old.1, &self.opts.salt) == clean::url(&s.url, &self.opts.salt) {
            return self.release(tab, s.held);
        }
        let (mut moved, kept): (Vec<Click>, Vec<Click>) = std::mem::take(&mut t.clicks).into_iter().partition(|c| c.visit == old.0 && c.t >= s.changed_us);
        t.clicks = kept;
        self.close_visit(tab, "route", Some(&s.url), s.changed_us).await;
        self.begin_visit(tab, s.url, "route", true, false, s.changed_us);
        let Some(id) = self.tabs.get(tab).and_then(|t| t.visit.as_ref()).map(|v| v.id.clone()) else { return };
        moved.iter_mut().for_each(|c| c.visit = id.clone());
        if let Some(t) = self.tabs.get_mut(tab) {
            t.clicks.append(&mut moved);
        }
        for e in s.held {
            self.emit(tab, &id, e);
        }
    }

    /// Sends `visit.start`, then what waited for it.
    async fn start_visit(&mut self, tab: &str) {
        if self.tabs.get(tab).and_then(|t| t.visit.as_ref()).is_none_or(|v| v.pending.is_none()) {
            return;
        }
        let title = match self.session_of(tab) {
            Some(s) => self.history(&s).await.map(|h| h.title),
            None => None,
        };
        let Some(t) = self.tabs.get_mut(tab) else { return };
        let Some(v) = t.visit.as_mut() else { return };
        let Some(p) = v.pending.take() else { return };
        let mut e = json!({"t": v.start_us, "tab": t.id, "visit": v.id, "kind": "visit.start", "url": v.url, "title": title.unwrap_or_default(), "via": p.via});
        if let Some(from) = p.from {
            e["from"] = json!(from);
        }
        if let Some(previous) = &t.last_url {
            e["_previous"] = json!(previous);
        }
        let seen = p.held.iter().find(|h| h["kind"] == "view" && h.get("box").is_none()).map(|h| h["page"].clone());
        if let Some(page) = seen.or_else(|| t.page_size.clone().filter(|_| v.same_document)) {
            e["page"] = page;
        }
        self.send(e);
        p.held.into_iter().for_each(|h| self.send(h));
    }

    async fn end_visit(&mut self, tab: &str, how: &str, to: Option<&str>, t_us: u64) {
        self.deliver_tab(tab);
        self.settle(tab).await;
        self.close_visit(tab, how, to, t_us).await;
    }

    async fn close_visit(&mut self, tab: &str, how: &str, to: Option<&str>, t_us: u64) {
        self.start_visit(tab).await;
        self.answers(tab, None);
        let Some(t) = self.tabs.get_mut(tab) else { return };
        let Some(v) = t.visit.take() else { return };
        t.last_visit = Some(v.id.clone());
        t.last_url = Some(v.url.clone());
        let mut e = json!({"t": t_us, "tab": t.id, "visit": v.id, "kind": "visit.end", "how": how});
        if let Some(to) = to {
            e["to"] = json!(to);
        }
        self.send(e);
    }

    /// Something in the tab is going somewhere (or opened something): the click just made is what did it.
    fn navigating(&mut self, tab: &str, download: bool) {
        self.deliver_tab(tab);
        let now = self.now();
        let Some(t) = self.tabs.get_mut(tab) else { return };
        if let Some(c) = t.clicks.last_mut().filter(|c| !c.done && c.navigated_ms.is_none() && now.saturating_sub(c.t) <= CLICK_NAVIGATES_US) {
            if download {
                c.download = true;
            } else {
                c.navigated_ms = Some(now.saturating_sub(c.t) / 1000);
            }
            c.due = Some(Instant::now() + ANSWER_HOLD);
        }
    }

    /// Sends the click answers that are due (all of them, without a `now`).
    fn answers(&mut self, tab: &str, now: Option<Instant>) {
        let Some(t) = self.tabs.get_mut(tab) else { return };
        let mut ready = Vec::new();
        for c in t.clicks.iter_mut().filter(|c| !c.done) {
            if now.is_some_and(|n| c.due.is_none_or(|d| d > n)) {
                continue;
            }
            let answer = match (c.navigated_ms, c.download, &c.answer) {
                (Some(ms), ..) => Some(("navigated".to_string(), ms)),
                (None, true, a) => Some(("changed".to_string(), a.as_ref().map_or(0, |a| a.1))),
                (None, false, a) => a.clone(),
            };
            if let Some((what, ms)) = answer {
                c.done = true;
                ready.push((c.visit.clone(), json!({"t": c.t + ms * 1000, "kind": "answer", "of": c.t, "what": what, "ms": ms})));
            }
        }
        for (visit, e) in ready {
            self.emit(tab, &visit, e);
        }
    }

    fn health(&mut self, tab: &str, mut e: Value) {
        let now = self.now();
        let Some(v) = self.tabs.get_mut(tab).and_then(|t| t.visit.as_mut()) else { return };
        if v.health >= HEALTH_PER_VISIT {
            return;
        }
        v.health += 1;
        let id = v.id.clone();
        e["t"] = json!(now);
        e["kind"] = json!("health");
        self.emit(tab, &id, e);
    }

    /// What the recorder said, from one frame.
    fn recorded(&mut self, session: &str, context: i64, payload: &str) {
        let arrived = self.now();
        if payload.len() > 4 * 1024 * 1024 {
            return;
        }
        let messages = match serde_json::from_str::<Value>(payload) {
            Ok(Value::Array(a)) => a,
            Ok(v) => vec![v],
            Err(_) => return,
        };
        for m in messages.into_iter().take(2000) {
            let Value::Object(mut m) = m else { continue };
            let Some(kind) = m.remove("k").and_then(|k| k.as_str().map(str::to_string)) else { continue };
            let Some(page_ms) = m.get("t").and_then(Value::as_f64) else { continue };
            // Visits are the service's to say, and of page health only the recorder's own `slow`.
            let allowed = match kind.as_str() {
                "view" | "layout" | "click" | "answer" | "hover" | "field" => true,
                "health" => m.get("what").and_then(Value::as_str) == Some("slow"),
                _ => false,
            };
            if !allowed {
                continue;
            }
            let Some(c) = self.sessions.get_mut(session).and_then(|s| s.contexts.get_mut(&context)) else { return };
            c.waiting.push(Recorded { kind, page_ms, arrived, body: m });
            if c.ready || c.clock.good() || c.waiting.len() > 4000 {
                self.deliver(session, context);
            } else {
                c.until.get_or_insert(Instant::now() + FIRST_OFFSET_LIMIT);
            }
        }
    }

    /// Times and passes on what a page said, in the order it said it.
    fn deliver(&mut self, session: &str, context: i64) {
        let Some(c) = self.sessions.get_mut(session).and_then(|s| s.contexts.get_mut(&context)) else { return };
        if c.waiting.is_empty() {
            return;
        }
        (c.ready, c.until) = (true, None);
        for r in std::mem::take(&mut c.waiting) {
            self.recorded_one(session, context, r);
        }
    }

    /// Everything waiting in a tab goes now, with the best there is: what comes next must come after it.
    fn deliver_tab(&mut self, tab: &str) {
        let waiting: Vec<(String, i64)> = self
            .sessions
            .iter()
            .filter(|(_, s)| s.tab == tab)
            .flat_map(|(id, s)| s.contexts.iter().filter(|(_, c)| !c.waiting.is_empty()).map(|(c, _)| (id.clone(), *c)))
            .collect();
        waiting.into_iter().for_each(|(s, c)| self.deliver(&s, c));
    }

    fn recorded_one(&mut self, session: &str, context: i64, r: Recorded) {
        let Recorded { kind, page_ms, arrived, body: mut m } = r;
        let Some(s) = self.sessions.get_mut(session) else { return };
        let Some(c) = s.contexts.get_mut(&context) else { return };
        match c.clock.uncertainty_us() {
            Some(u) => self.opts.timing.worst_uncertainty_us.fetch_max(u, Ordering::Relaxed),
            None => self.opts.timing.unmeasured.fetch_add(1, Ordering::Relaxed),
        };
        let tab = s.tab.clone();
        let mapped = c.clock.map(self.offset, page_ms, arrived);
        let c = &s.contexts[&context];
        if kind == "answer" {
            let Some(of) = m.get("of").and_then(Value::as_f64) else { return };
            let what = m.get("what").and_then(Value::as_str).unwrap_or("").to_string();
            let ms = m.get("ms").and_then(Value::as_f64).unwrap_or(0.0).max(0.0) as u64;
            let Some(t) = self.tabs.get_mut(&tab) else { return };
            if let Some(click) = t.clicks.iter_mut().find(|k| !k.done && k.session == session && k.context == context && (k.page_ms - of).abs() < 0.5) {
                click.answer = Some((what, ms));
                click.due.get_or_insert(Instant::now() + ANSWER_HOLD);
            }
            return;
        }
        // Inside a frame: its address goes on the element, and coordinates stay the frame's.
        if c.frame != tab {
            let frame = json!(s.frames.get(&c.frame).cloned().unwrap_or_default());
            let add = |v: Option<&mut Value>| {
                if let Some(Value::Object(o)) = v {
                    o.insert("frame".into(), frame.clone());
                }
            };
            add(m.get_mut("el"));
            add(m.get_mut("box"));
            if let Some(Value::Array(els)) = m.get_mut("els") {
                els.iter_mut().for_each(|x| add(x.get_mut("el")));
            }
            // A frame's own window is not the page's view.
            if kind == "view" && !m.contains_key("box") {
                return;
            }
        }
        let Some(t) = self.tabs.get_mut(&tab) else { return };
        let Some(v) = t.visit.as_ref() else { return };
        // Chrome's own pages (history, passwords, settings) and local files are the tester's: only that they were
        // there is said.
        if !v.url.starts_with("http:") && !v.url.starts_with("https:") {
            return;
        }
        // Batched by the recorder before a route change and delivered after it: the visit it happened in.
        let visit = match &v.previous {
            Some(p) if v.same_document && mapped < v.start_us => p.clone(),
            _ => v.id.clone(),
        };
        if kind == "click" {
            if t.clicks.len() >= 32 {
                t.clicks.remove(0);
            }
            t.clicks.push(Click { session: session.into(), context, page_ms, t: mapped, visit: visit.clone(), navigated_ms: None, download: false, answer: None, due: None, done: false });
        }
        if kind == "view" && !m.contains_key("box") {
            t.page_size = m.get("page").cloned().or(t.page_size.take());
        }
        m.insert("t".into(), json!(mapped));
        m.insert("kind".into(), json!(kind));
        self.emit(&tab, &visit, Value::Object(m));
    }

    /// Asks a page for its time, again and again (up to `tries`) until one exchange is quick enough.
    fn measure(&mut self, session: &str, context: i64, tries: u32) {
        let Some(c) = self.sessions.get_mut(session).and_then(|s| s.contexts.get_mut(&context)) else { return };
        if c.measuring {
            return;
        }
        c.measuring = true;
        let (cdp, clock, tx, session) = (self.cdp.clone(), self.opts.clock, self.samples.clone(), session.to_string());
        tokio::spawn(async move {
            for n in 1..=tries {
                let sent = clock.now_us();
                let ask = json!({"expression": "performance.timeOrigin+performance.now()", "contextId": context, "returnByValue": true});
                let r = cdp.call(Some(&session), "Runtime.evaluate", ask, Duration::from_secs(2)).await;
                let received = clock.now_us();
                let sample = r.ok().and_then(|r| r["result"]["value"].as_f64()).map(|page| Sample::new(sent, received, page));
                // At least three, so the first is rarely the one kept.
                let last = n == tries || sample.is_none_or(|s| n >= 3 && s.rtt_us <= GOOD_RTT_US);
                if tx.send((session.clone(), context, sample, last)).is_err() || last {
                    break;
                }
            }
        });
    }

    fn sampled(&mut self, session: &str, context: i64, sample: Option<Sample>, last: bool) {
        let Some(c) = self.sessions.get_mut(session).and_then(|s| s.contexts.get_mut(&context)) else { return };
        if last {
            c.measuring = false;
        }
        let Some(sample) = sample else { return };
        c.clock.add(sample);
        let good = c.clock.good();
        // Any answer shows the first page is set up.
        if self.first_page.as_ref().is_some_and(|f| f.0 == session) {
            self.open_link();
        }
        if !good {
            return;
        }
        let Some(c) = self.sessions.get(session).and_then(|s| s.contexts.get(&context)) else { return };
        // Only a good one is worth lending to another page.
        self.offset = c.clock.best().map(|s| s.offset_us);
        self.deliver(session, context);
    }

    async fn event(&mut self, e: Event) {
        let p = e.params;
        let session = e.session.unwrap_or_default();
        match e.method.as_str() {
            "Target.attachedToTarget" => return self.attached((!session.is_empty()).then_some(session), &p),
            "Target.detachedFromTarget" => return self.gone(str_of(&p["sessionId"])),
            "Target.targetDestroyed" => {
                let target = str_of(&p["targetId"]).to_string();
                return self.close_tab(target);
            }
            "Target.targetCrashed" => {
                let target = str_of(&p["targetId"]).to_string();
                let now = self.now();
                return self.end_visit(&target, "crashed", None, now).await;
            }
            _ => {}
        }
        let Some(s) = self.sessions.get_mut(&session) else { return };
        let (tab, page) = (s.tab.clone(), s.page);
        match e.method.as_str() {
            "Runtime.bindingCalled" if p["name"] == BINDING => {
                if let Some(context) = p["executionContextId"].as_i64() {
                    self.recorded(&session, context, str_of(&p["payload"]));
                }
            }
            "Runtime.bindingCalled" if p["name"] == KEY_BINDING => {
                let now = self.now();
                if let Some(t) = self.tabs.get_mut(&tab) {
                    t.key_us = Some(now);
                }
            }
            "Runtime.executionContextCreated" => {
                let c = &p["context"];
                let (Some(id), Some(frame)) = (c["id"].as_i64(), c["auxData"]["frameId"].as_str()) else { return };
                let ours = c["name"] == WORLD;
                s.contexts.insert(id, Ctx { frame: frame.to_string(), ours, clock: PageClock::default(), measuring: false, waiting: Vec::new(), until: None, ready: false });
                if ours {
                    self.measure(&session, id, FIRST_TRIES);
                }
            }
            "Runtime.executionContextDestroyed" => {
                if let Some(id) = p["executionContextId"].as_i64() {
                    self.deliver(&session, id);
                    if let Some(s) = self.sessions.get_mut(&session) {
                        s.contexts.remove(&id);
                    }
                }
            }
            "Runtime.executionContextsCleared" => {
                self.deliver_tab(&tab);
                if let Some(s) = self.sessions.get_mut(&session) {
                    s.contexts.clear();
                }
            }
            "Page.frameNavigated" => {
                let f = &p["frame"];
                let id = str_of(&f["id"]).to_string();
                let url = match f["unreachableUrl"].as_str() {
                    Some(u) => u.to_string(),
                    None => format!("{}{}", str_of(&f["url"]), str_of(&f["urlFragment"])),
                };
                s.frames.insert(id.clone(), url.clone());
                if page && id == tab {
                    self.committed(&session, tab, url, p["type"] == "BackForwardCacheRestore", false).await;
                }
            }
            "Page.navigatedWithinDocument" => {
                let id = str_of(&p["frameId"]).to_string();
                let url = str_of(&p["url"]).to_string();
                s.frames.insert(id.clone(), url.clone());
                if page && id == tab {
                    self.committed(&session, tab, url, false, true).await;
                }
            }
            "Page.frameStartedNavigating" => {
                if page && p["frameId"] == tab.as_str() {
                    if let Some(t) = self.tabs.get_mut(&tab) {
                        let kind = str_of(&p["navigationType"]);
                        if !kind.to_ascii_lowercase().contains("samedocument") {
                            t.navigation_type = Some(kind.to_string());
                        }
                    }
                }
            }
            "Page.frameRequestedNavigation" => {
                let disposition = str_of(&p["disposition"]);
                if page && p["frameId"] == tab.as_str() && disposition == "currentTab" {
                    if let Some(t) = self.tabs.get_mut(&tab) {
                        t.requested = Some(str_of(&p["reason"]).to_string());
                    }
                }
                if p["reason"] != "initialFrameNavigation" {
                    self.navigating(&tab, disposition == "download");
                }
            }
            "Page.domContentEventFired" if page => {
                if let Some(pending) = self.tabs.get_mut(&tab).and_then(|t| t.visit.as_mut()).and_then(|v| v.pending.as_mut()) {
                    pending.due = pending.due.min(Instant::now() + Duration::from_millis(50));
                }
            }
            "Page.loadEventFired" if page => {
                let Some((_, start, status)) = self.tabs.get_mut(&tab).and_then(|t| t.document.take()) else { return };
                if let Some(end) = p["timestamp"].as_f64() {
                    let mut h = json!({"what": "load", "ms": ((end - start) * 1000.0).round().max(0.0) as u64});
                    if let Some(status) = status {
                        h["status"] = json!(status);
                    }
                    self.health(&tab, h);
                }
            }
            "Network.requestWillBeSent" => {
                let id = str_of(&p["requestId"]).to_string();
                let res = str_of(&p["type"]);
                if page && res == "Document" && p["frameId"] == tab.as_str() && p.get("redirectResponse").is_none() {
                    if let (Some(t), Some(at)) = (self.tabs.get_mut(&tab), p["timestamp"].as_f64()) {
                        t.document = Some((str_of(&p["loaderId"]).to_string(), at, None));
                    }
                }
                let url = str_of(&p["request"]["url"]);
                if url.starts_with("http") && !url.ends_with("/favicon.ico") {
                    if s.requests.len() > 2000 {
                        s.requests.clear();
                    }
                    s.requests.insert(id, (clean::host(url), res.to_string()));
                }
            }
            "Network.responseReceived" => {
                let status = p["response"]["status"].as_u64().unwrap_or(0);
                let top = page && p["type"] == "Document" && p["frameId"] == tab.as_str();
                if top {
                    if let Some(d) = self.tabs.get_mut(&tab).and_then(|t| t.document.as_mut()).filter(|d| p["loaderId"] == d.0.as_str()) {
                        d.2 = Some(status);
                    }
                } else if status >= 400 {
                    if let Some((host, res)) = s.requests.get(str_of(&p["requestId"])).cloned() {
                        self.health(&tab, json!({"what": "request", "status": status, "host": host, "res": res}));
                    }
                }
            }
            "Network.loadingFinished" => {
                s.requests.remove(str_of(&p["requestId"]));
            }
            "Network.loadingFailed" => {
                let Some((host, res)) = s.requests.remove(str_of(&p["requestId"])) else { return };
                if p["canceled"] == true {
                    return;
                }
                // Only Chrome's own code for it; never a message.
                let code = str_of(&p["errorText"]);
                let code = if code.starts_with("net::ERR_") && code.bytes().all(|b| b.is_ascii_uppercase() || b"net:_0123456789".contains(&b)) { code } else { "failed" };
                let h = json!({"what": "request", "error": code, "host": host, "res": res});
                // The page itself (its request id is the loader's): said with the error page that follows.
                let top = page && self.tabs.get(&tab).is_some_and(|t| t.document.as_ref().is_some_and(|d| p["requestId"] == d.0.as_str()));
                match self.tabs.get_mut(&tab).filter(|_| top) {
                    Some(t) => (t.failed, t.document) = (Some(h), None),
                    None => self.health(&tab, h),
                }
            }
            "Runtime.exceptionThrown" => {
                let d = &p["exceptionDetails"];
                if d["executionContextId"].as_i64().and_then(|id| s.contexts.get(&id)).is_some_and(|c| c.ours) {
                    return;
                }
                // The class of the error, never what it says.
                let name = d["exception"]["className"].as_str().filter(|n| n.len() <= 60 && n.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'_')).unwrap_or("Error");
                let url = d["url"].as_str().or_else(|| d["stackTrace"]["callFrames"][0]["url"].as_str()).unwrap_or("");
                let h = json!({"what": "script", "name": name, "host": clean::host(url)});
                self.health(&tab, h);
            }
            "Inspector.targetCrashed" => {
                self.deliver_tab(&tab);
                if let Some(s) = self.sessions.get_mut(&session) {
                    s.contexts.clear();
                }
                if page {
                    let now = self.now();
                    self.end_visit(&tab, "crashed", None, now).await;
                }
            }
            _ => {}
        }
    }

    fn gone(&mut self, session: &str) {
        if let Some(s) = self.sessions.remove(session) {
            if s.page {
                self.close_tab(s.tab);
            }
        }
    }

    fn close_tab(&mut self, target: String) {
        if self.tabs.contains_key(&target) && !self.closing.iter().any(|(_, t, _)| *t == target) {
            let now = self.now();
            self.closing.push((Instant::now() + CLOSE_HOLD, target, now));
        }
    }

    async fn tick(&mut self) {
        let now = Instant::now();
        // A browser with no page to open the link in gets one.
        if !self.opened && !self.asked_for_tab && now - self.started > Duration::from_secs(2) {
            self.asked_for_tab = true;
            self.cdp.send(None, "Target.createTarget", json!({"url": "about:blank"}));
        }
        if self.first_page.as_ref().is_some_and(|f| now - f.1 > SET_UP_LIMIT) {
            self.open_link();
        }
        // A visit whose first messages are still being timed waits for them: its page size is among them.
        let timing: HashSet<&str> = self.sessions.values().filter(|s| s.contexts.values().any(|c| !c.waiting.is_empty())).map(|s| s.tab.as_str()).collect();
        let due: Vec<String> = self.tabs.iter().filter(|(id, t)| !timing.contains(id.as_str()) && t.visit.as_ref().and_then(|v| v.pending.as_ref()).is_some_and(|p| p.due <= now)).map(|(id, _)| id.clone()).collect();
        for tab in due {
            self.start_visit(&tab).await;
        }
        let overdue: Vec<(String, i64)> = self.sessions.iter().flat_map(|(s, v)| v.contexts.iter().filter(|(_, c)| c.until.is_some_and(|u| u <= now)).map(|(id, _)| (s.clone(), *id))).collect();
        overdue.into_iter().for_each(|(s, c)| self.deliver(&s, c));
        let settled: Vec<String> = self.tabs.iter().filter(|(_, t)| t.settling.as_ref().is_some_and(|s| s.due <= now)).map(|(id, _)| id.clone()).collect();
        for tab in settled {
            self.settle(&tab).await;
        }
        let tabs: Vec<String> = self.tabs.keys().cloned().collect();
        tabs.iter().for_each(|t| self.answers(t, Some(now)));
        while let Some(i) = self.closing.iter().position(|c| c.0 <= now) {
            let (_, tab, at) = self.closing.remove(i);
            self.end_visit(&tab, "closed_tab", None, at).await;
            self.tabs.remove(&tab);
        }
        if now - self.measured >= CLOCK_EVERY {
            self.measured = now;
            let pages: Vec<(String, i64)> = self.sessions.iter().flat_map(|(s, v)| v.contexts.iter().filter(|(_, c)| c.ours).map(|(id, _)| (s.clone(), *id))).collect();
            // One each, more while a page has no good one.
            pages.into_iter().for_each(|(s, c)| {
                let good = self.sessions.get(&s).and_then(|v| v.contexts.get(&c)).is_some_and(|c| c.clock.good());
                self.measure(&s, c, if good { 1 } else { FIRST_TRIES });
            });
        }
    }

    /// Every visit still open ends, the same way.
    async fn finish(&mut self, how: &str) {
        let now = self.now();
        let mut tabs: Vec<(String, String)> = self.tabs.iter().map(|(k, t)| (t.id.clone(), k.clone())).collect();
        tabs.sort();
        for (_, tab) in tabs {
            let at = self.closing.iter().find(|c| c.1 == tab).map_or(now, |c| c.2);
            self.end_visit(&tab, how, None, at).await;
        }
        self.tabs.clear();
        self.closing.clear();
    }
}

/// Back or forward to another document: Chrome says so itself, or took the page out of its back-forward cache.
fn went_through_history(restored: bool, navigation_type: Option<&str>) -> bool {
    restored || navigation_type.is_some_and(|n| n.starts_with("history"))
}

#[cfg(test)]
mod tests {
    #[test]
    fn only_back_and_forward_wait_for_the_history() {
        assert!(super::went_through_history(true, None));
        assert!(super::went_through_history(false, Some("historyDifferentDocument")));
        for other in [None, Some("reload"), Some("reloadBypassingCache"), Some("differentDocument"), Some("restore")] {
            assert!(!super::went_through_history(false, other), "{other:?}");
        }
    }

    use super::same_page;

    #[test]
    fn only_a_query_or_fragment_change_waits_to_settle() {
        assert!(same_page("http://x.test/s", "http://x.test/s?q=a"));
        assert!(same_page("http://x.test/s?q=a#/one", "http://x.test/s?q=ab#/one"));
        assert!(same_page("http://x.test/#/find?q=a", "http://x.test/#/find?q=ab"));
        assert!(same_page("http://x.test/s#top", "http://x.test/s#end"));
        assert!(!same_page("http://x.test/#/a", "http://x.test/#/b"));
        assert!(!same_page("http://x.test/#/a?q=1", "http://x.test/#/b?q=1"));
        assert!(!same_page("http://x.test/", "http://x.test/#/a"));
        assert!(!same_page("http://x.test/s?q=a", "http://x.test/t?q=a"));
        assert!(!same_page("http://x.test/s", "http://y.test/s"));
    }
}
