//! A live web session on this laptop (`PROTOCOL-live.md`, `server/lab/API-live.md`; a child of `agent.rs`): the poll,
//! the offers, the one UDP socket, the recording the server orders, and what the helper is told. The rules are in
//! `live/` (pure, tested there). Nothing here logs a permit, an SDP, a key, text or a name.
//!
//! **Who holds the capture.** One owner at a time: while a paired Mac host's real session (or a lab's request, or an
//! update) runs, a web session is refused (`busy`); while a web session is on, a host's session, preview, update,
//! power command and the lab's requests are refused. A recording started at the laptop itself (`grlab record`) stays,
//! and a web session watches the same capture.

use std::collections::{BTreeSet, HashMap, HashSet, VecDeque};
use std::net::{IpAddr, SocketAddr};

use serde_json::{json, Value};
use tokio::net::UdpSocket;

use super::mac_run::{MemberSays, Open, ToMember};
use super::*;
use crate::awake::AwakeGuard;
use crate::live::engine::{Engine, Happened, Refused};
use crate::live::heat::Heat;
use crate::live::media::annexb;
use crate::live::permit::{self, About, ServerKey};
use crate::live::{MAX_PEERS, MAX_PEERS_PER_PERSON};
use crate::live::rules::{Act, Channel, Link, Standing};
use crate::live::takes::{self, Takes};
use crate::live::talk::Hold;
use crate::live::rate;
use crate::media::{parse_avcc, parse_header, AvcConfig, FrameKind};
use crate::protocol::{CommandOutcome, CommandRequest, Point};
use crate::record::{Command as Record, StartRequest, Want};

/// The capture a web session holds.
const CAPTURE: &str = "live";
const IDLE_POLL: Duration = Duration::from_secs(5);
const SLOWEST_IDLE: Duration = Duration::from_secs(60);
const SLOWEST_IN_SESSION: Duration = Duration::from_secs(15);
/// A poll asked for early (control or talk just changed hands) still waits this long after the last.
const POLL_GAP: Duration = Duration::from_millis(250);
/// The calibration's dots, and how long each stays.
const DOTS: [f64; 3] = [0.1, 0.5, 0.9];
const DWELL_MS: u32 = 1_500;

/// How a member is reached: a browser through the engine, the Mac app on its own connection (`agent_mac.rs`).
enum Via {
    Browser,
    Mac { tx: mpsc::UnboundedSender<ToMember>, fp: String },
}

struct Conn {
    via: Via,
    person: String,
    role: String,
    fingerprint: [u8; 32],
    expires_ms: u64,
    link: Link,
    strokes: BTreeSet<String>,
    ready: bool,
    last_state: String,
    /// The volume and brightness last said to it; empty: none yet.
    last_levels: String,
    /// The `device.info` last said to it.
    last_info: String,
    /// It asked for the live heatmap.
    heat: bool,
    /// Its Talk, until the turn is theirs (CR50).
    hold: Hold,
}

/// What a page may ask for by `command` (PROTOCOL-live.md), when this laptop can.
const WEB_COMMANDS: &[&str] = &["power.lock", "power.sleep", "power.restart", "power.mode", "power.display_wake", "display.appearance", "display.night_shift", "focus.dnd", "audio.list_outputs", "audio.set_output", "audio.set_input_volume", "apps.list", "apps.open", "apps.open_url", "test.prepare", "test.finish"];
/// Commands whose answer is still awaited.
const ASKED: usize = 64;

/// The session the server says wants this laptop.
struct Session {
    id: String,
    laptop: String,
    key: ServerKey,
    crew: Vec<(String, String)>,
    control: String,
    talk: String,
    tester: String,
    /// The server's clock at the last answer.
    server_ms: u64,
    heard: tokio::time::Instant,
    newest_order_ms: u64,
    /// The end of the newest good order: Macs are let in up to then.
    ordered_until: u64,
    takes: Takes,
    /// A start or stop is with the recorder.
    recorder_busy: bool,
    round: Option<u64>,
    site: String,
    camera: bool,
    /// Something here is shown to a browser or recorded: the capture is ours to start.
    capture: bool,
    handled: HashSet<String>,
    got: VecDeque<String>,
    /// Open the browser, and calibrate, at these times.
    open_at: Option<tokio::time::Instant>,
    calibrate_at: Option<tokio::time::Instant>,
    calibration: Option<Value>,
    /// The tester's clicks and pointer since they began, and whether input may be read, as last said.
    heat: Heat,
    input_said: Option<bool>,
    _awake: AwakeGuard,
}

impl Session {
    fn now_ms(&self) -> u64 {
        self.server_ms + self.heard.elapsed().as_millis() as u64
    }

    fn about(&self) -> About<'_> {
        About { laptop: &self.laptop, session: &self.id, now_ms: self.now_ms() }
    }

    fn role(&self, person: &str) -> Option<&str> {
        self.crew.iter().find(|(p, _)| p == person).map(|(_, r)| r.as_str())
    }
}

enum Done {
    Polled(Vec<String>, lab::Live),
    Started(String, u64, Result<(), &'static str>),
    Stopped(String),
    Signalled,
}

struct Live {
    shared: Arc<Shared>,
    lab: Arc<LabService>,
    done: mpsc::UnboundedSender<Done>,
    engine: Engine,
    socket: Option<Arc<UdpSocket>>,
    /// Which of our addresses a browser's datagrams reach.
    routes: HashMap<SocketAddr, SocketAddr>,
    conns: HashMap<u64, Conn>,
    session: Option<Session>,
    /// Commands asked and not yet answered: our request id, the connection, theirs.
    asked: VecDeque<(String, u64, String)>,
    configs: HashMap<StreamKind, (AvcConfig, u32, u32)>,
    controlling: bool,
    talking: bool,
    speaking: bool,
    /// What the encoders were last told (screen, camera); 0 is their own rate.
    told: (u32, u32),
    /// What the server said last failed to be reached.
    failures: u32,
    polling: bool,
    last_poll: tokio::time::Instant,
    next_poll: tokio::time::Instant,
    clock: tokio::time::Instant,
    numbered: u64,
    said_refused: Option<permit::Refusal>,
    /// Datagrams a test's slow path is holding: when, which way (`true`: out), who, what.
    held: VecDeque<(tokio::time::Instant, bool, SocketAddr, Vec<u8>)>,
}

/// The addresses a browser on the same network can reach this laptop on.
fn addresses(socket: &UdpSocket) -> Vec<SocketAddr> {
    let Ok(local) = socket.local_addr() else { return Vec::new() };
    if !local.ip().is_unspecified() {
        return vec![local];
    }
    if_addrs::get_if_addrs()
        .unwrap_or_default()
        .into_iter()
        .filter_map(|i| match i.ip() {
            IpAddr::V4(ip) if !ip.is_loopback() && !ip.is_link_local() && !ip.is_unspecified() => Some(SocketAddr::new(ip.into(), local.port())),
            _ => None,
        })
        .collect()
}

/// The local address the system would answer `peer` from. Connecting a UDP socket sends nothing.
fn route_to(peer: SocketAddr) -> Option<IpAddr> {
    let socket = std::net::UdpSocket::bind("0.0.0.0:0").ok()?;
    socket.connect(peer).ok()?;
    Some(socket.local_addr().ok()?.ip())
}

/// A blocking call to the recorder or the server, off the runtime; its result comes back to the loop.
fn aside(done: &mpsc::UnboundedSender<Done>, f: impl FnOnce() -> Done + Send + 'static) {
    let done = done.clone();
    std::thread::spawn(move || {
        let _ = done.send(f());
    });
}

fn problem(shared: &Shared, why: &str) -> &'static str {
    if why.contains("disk") {
        "disk"
    } else if shared.permissions().is_some_and(|p| !p.screen) {
        "permission"
    } else {
        "other"
    }
}

/// Stops the take only if it is still the one this session started.
fn stop_take(shared: &Shared, session: &str, take: u64) {
    let now = shared.recorder.state();
    if now["session"] == session && now["take"] == take {
        let _ = shared.record(Record::Stop);
    }
}

impl Shared {
    pub(super) fn live_on(&self) -> bool {
        self.held.web()
    }

    /// The web session takes the laptop, unless a paired host, a lab's request or an update has it.
    fn begin_live(self: &Arc<Self>) -> bool {
        if self.preview_session() {
            self.end_session(EndReason::Replaced);
        }
        let session = self.session.lock().unwrap();
        let installing = self.cfg.updater.as_ref().is_some_and(|u| u.busy());
        if !self.usage(session.as_ref(), |u| usage::Use { installing, ..u }.may_web()) {
            return false;
        }
        self.held.web_begins();
        true
    }

    /// Starts the capture a web session shows and records, unless one is running.
    fn live_capture(&self) {
        if !self.helper_connected() {
            return;
        }
        let own = {
            let mut slot = self.session.lock().unwrap();
            if slot.is_some() {
                return;
            }
            let sound = self.capabilities().iter().any(|c| c == "system_audio");
            let mut own = record_run::own_session(Want { screen: true, camera: true, mic: true, sound });
            own.id = CAPTURE.into();
            *slot = Some(own.clone());
            own
        };
        self.start_own_capture(&own);
    }

    /// The web session is over: its capture goes, unless a recording still uses it.
    fn release_live(&self) {
        let own = self.session.lock().unwrap().as_ref().is_some_and(|s| s.local);
        if own && !self.recorder.is_recording() {
            self.stop_session();
            if self.control.lock().unwrap().is_none() {
                self.send_to_helper(&ToHelper::HostGone {});
            }
        }
    }

    fn forward(&self, message: Message) {
        self.send_to_helper(&ToHelper::Forward { message });
    }
}

/// `device.levels` for the page: only what there is a control for.
fn levels_message(volume: Option<f64>, muted: Option<bool>, brightness: Option<f64>, bluetooth: Option<bool>) -> Value {
    let mut m = json!({"type": "device.levels"});
    if let Some(on) = bluetooth {
        m["bluetooth"] = json!(on);
    }
    if let Some(v) = volume {
        m["volume"] = json!(v);
        m["muted"] = json!(muted.unwrap_or(false));
    }
    if let Some(v) = brightness {
        m["brightness"] = json!(v);
    }
    m
}

impl Live {
    fn ms(&self) -> u64 {
        self.clock.elapsed().as_millis() as u64
    }

    fn say(&mut self, id: u64, message: Value) {
        match self.conns.get(&id).map(|c| &c.via) {
            Some(Via::Mac { tx, .. }) => {
                let _ = tx.send(ToMember::Text(message.to_string()));
            }
            _ => {
                self.engine.send(std::time::Instant::now(), id, &message.to_string());
            }
        }
    }

    // ---- the Mac app's connections ----

    fn member(&mut self, said: MemberSays) {
        match said {
            MemberSays::Join { id, fp, permit, tx } => {
                // A newer link from the same Mac takes the older one's place.
                let old: Vec<u64> = self.conns.iter().filter(|(_, c)| matches!(&c.via, Via::Mac { fp: f, .. } if *f == fp)).map(|(&id, _)| id).collect();
                for old in old {
                    self.bye(old, "replaced");
                }
                let theirs = self.conns.values().filter(|c| c.person == permit.person).count();
                if self.session.is_none() || !self.shared.live_on() || self.conns.len() >= MAX_PEERS || theirs >= MAX_PEERS_PER_PERSON {
                    let _ = tx.send(ToMember::Close);
                    return;
                }
                let fingerprint = permit.fingerprint;
                self.conns.insert(id, Conn { via: Via::Mac { tx, fp }, person: permit.person, role: permit.role, fingerprint, expires_ms: permit.expires_ms, link: Link::default(), strokes: BTreeSet::new(), ready: false, last_state: String::new(), last_levels: String::new(), last_info: String::new(), heat: false, hold: Hold::default() });
                if let Some(s) = &mut self.session {
                    s.capture = true;
                }
                self.shared.live_capture();
                self.happened(Happened::Opened(id));
                self.control_state();
            }
            MemberSays::Said(id, bytes) => self.happened(Happened::Message(id, Channel::Keys, bytes)),
            MemberSays::Talk(id, opus, time_us) => self.talk(id, opus, time_us),
            MemberSays::Gone(id) => self.happened(Happened::Closed(id)),
        }
    }

    // ---- the poll ----

    fn poll(&mut self) {
        let now = tokio::time::Instant::now();
        let (rec, got) = match &self.session {
            Some(s) => (s.takes.report(&s.id), s.got.iter().cloned().collect::<Vec<_>>()),
            None => (None, Vec::new()),
        };
        let mut body = json!({});
        if let Some(rec) = rec {
            body["rec"] = json!(rec);
        }
        if !got.is_empty() {
            body["got"] = json!(got);
        }
        self.polling = true;
        self.last_poll = now;
        let lab = self.lab.clone();
        aside(&self.done, move || Done::Polled(got, lab.live(body)));
    }

    fn answered(&mut self, sent: Vec<String>, answer: lab::Live) {
        self.polling = false;
        let in_session = self.session.is_some();
        let (mut wait, slowest) = if in_session { (Duration::from_secs(1), SLOWEST_IN_SESSION) } else { (IDLE_POLL, SLOWEST_IDLE) };
        match answer {
            lab::Live::Failed => {
                if self.failures == 0 {
                    log("live: the lab's server did not answer");
                }
                self.failures = self.failures.saturating_add(1);
                wait = wait.saturating_mul(1 << self.failures.min(6)).min(slowest);
            }
            lab::Live::NotSent => {
                if self.lab.membership().is_none_or(|m| self.session.as_ref().is_some_and(|s| s.laptop != m.laptop)) {
                    self.end();
                }
                wait = IDLE_POLL;
            }
            lab::Live::Removed => {
                self.failures = 0;
                log("this computer was removed from its lab");
                self.end();
            }
            lab::Live::Linked { time_ms, every_ms, session } => {
                self.failures = 0;
                wait = Duration::from_millis(every_ms.clamp(500, 10_000));
                if let Some(s) = &mut self.session {
                    s.got.retain(|id| !sent.contains(id));
                }
                match session {
                    Some(v) => self.wanted(time_ms, &v),
                    None => self.end(),
                }
            }
        }
        let now = self.ms();
        let turn = self.session.as_ref().map(|s| s.talk.as_str());
        if self.conns.values().any(|c| c.hold.waiting(now) && Some(c.person.as_str()) != turn) {
            wait = wait.min(POLL_GAP);
        }
        self.next_poll = self.last_poll + wait;
    }

    /// The session the server names: take it on, or bring it up to date.
    fn wanted(&mut self, time_ms: u64, v: &Value) {
        let Some(id) = v["id"].as_str().filter(|i| !i.is_empty() && i.len() <= 64 && i.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')) else { return };
        if self.session.as_ref().is_some_and(|s| s.id != id) {
            self.end();
        }
        if self.session.is_none() {
            let (Some(key), Some(m)) = (self.lab.server_key(), self.lab.membership()) else { return };
            log("live: a session wants this computer");
            self.session = Some(Session {
                id: id.to_string(),
                laptop: m.laptop,
                key,
                crew: Vec::new(),
                control: String::new(),
                talk: String::new(),
                tester: String::new(),
                server_ms: time_ms,
                heard: tokio::time::Instant::now(),
                newest_order_ms: 0,
                ordered_until: 0,
                takes: Takes::default(),
                recorder_busy: false,
                round: None,
                site: String::new(),
                camera: true,
                capture: false,
                handled: HashSet::new(),
                got: VecDeque::new(),
                open_at: None,
                calibrate_at: None,
                calibration: None,
                heat: Heat::new(self.clock.elapsed().as_millis() as u64),
                input_said: None,
                _awake: crate::awake::hold(),
            });
        }
        let was_on = self.shared.live_on();
        let free = was_on || self.shared.begin_live();
        if free && !was_on {
            // The first order after being busy opens the site.
            if let Some(s) = &mut self.session {
                s.round = None;
            }
        }
        let text = |k: &str| v[k].as_str().unwrap_or("").to_string();
        let Some(s) = self.session.as_mut() else { return };
        s.server_ms = time_ms;
        s.heard = tokio::time::Instant::now();
        s.crew = v["crew"].as_array().into_iter().flatten().filter_map(|c| Some((c["person"].as_str()?.to_string(), c["role"].as_str()?.to_string()))).collect();
        s.control = text("control");
        s.talk = text("talk");
        // The tester is never shown the label or the tasks (CR35); the label is the recording's title.
        s.tester = crate::lab::clean_name(&text("tester"));
        self.order(v);
        self.crew_changed();
        if let Some(s) = &self.session {
            self.shared.door_set(Some(Open { session: s.id.clone(), laptop: s.laptop.clone(), key: s.key.clone(), crew: s.crew.clone(), server_ms: s.server_ms, heard: Instant::now(), ordered_until: s.ordered_until, free }));
        }
        for signal in v["signals"].as_array().cloned().unwrap_or_default() {
            self.signal(&signal, free);
        }
    }

    /// The signed order: what starts a recording, opens the site or clears the browser. Only `record: false` is obeyed
    /// without one.
    fn order(&mut self, v: &Value) {
        let Some(s) = self.session.as_mut() else { return };
        let order = permit::order(&s.key, v["order"].as_str().unwrap_or(""), s.about(), s.newest_order_ms);
        let (record, take) = match &order {
            Ok(o) => {
                s.newest_order_ms = o.issued_ms;
                s.ordered_until = o.expires_ms;
                s.camera = o.camera;
                s.site = o.site.clone();
                (o.record, o.take)
            }
            Err(why) => {
                if self.said_refused != Some(*why) {
                    self.said_refused = Some(*why);
                    log(format!("live: an order was not obeyed ({why:?})"));
                }
                if v["record"] != false {
                    return;
                }
                (false, v["take"].as_u64().unwrap_or(0))
            }
        };
        if let Ok(o) = &order {
            if self.shared.live_on() {
                let now = tokio::time::Instant::now();
                match s.round {
                    None => s.open_at = Some(now),
                    Some(seen) if o.round > seen => {
                        // Next tester: a clean browser, then a new calibration. No recording is touched.
                        s.calibration = None;
                        s.heat = Heat::new(self.clock.elapsed().as_millis() as u64);
                        for (&id, c) in &self.conns {
                            if c.heat {
                                self.engine.send(std::time::Instant::now(), id, r#"{"type":"heat.reset"}"#);
                            }
                        }
                        self.shared.close_web(web::Control::End);
                        s.open_at = Some(now + Duration::from_millis(1_500));
                        s.calibrate_at = Some(now + Duration::from_millis(3_000));
                    }
                    Some(_) => {}
                }
                s.round = Some(s.round.map_or(o.round, |seen| seen.max(o.round)));
            }
        }
        if record && !self.shared.live_on() {
            // Somebody else has the capture: said as a failure, not ignored.
            if s.takes.want(true, take) == Some(takes::Act::Start(take)) {
                s.takes.started(take, Err("other"));
            }
            return;
        }
        let act = if s.recorder_busy { None } else { s.takes.want(record, take) };
        if let Some(act) = act {
            self.record(act);
        }
    }

    fn record(&mut self, act: takes::Act) {
        let Some(s) = self.session.as_mut() else { return };
        let (shared, session) = (self.shared.clone(), s.id.clone());
        s.recorder_busy = true;
        match act {
            takes::Act::Start(take) => {
                s.capture = true;
                // Before the recorder, which would otherwise start a capture without what it does not record.
                shared.live_capture();
                let want = Want { camera: s.camera, ..Want::default() };
                let name = Some(s.tester.clone()).filter(|t| !t.is_empty());
                let request = StartRequest { session: session.clone(), take: u32::try_from(take).unwrap_or(0), name, want };
                let calibration = s.calibration.clone();
                // Marked before it starts: whatever happens from here, this take is one to upload (`upload.rs`).
                let (root, laptop, number) = (shared.cfg.state.recordings_dir(), s.laptop.clone(), request.take);
                aside(&self.done, move || {
                    crate::upload::mark(&root, &session, number, &laptop);
                    let result = shared.record(Record::Start(request)).map(|_| ()).map_err(|why| {
                        crate::upload::unmark(&root, &session, number);
                        log(format!("live: take {take} did not start"));
                        problem(&shared, &why)
                    });
                    if let (Ok(()), Some(c)) = (&result, calibration) {
                        shared.recorder.note("gaze.calibration", c);
                    }
                    Done::Started(session, take, result)
                });
            }
            takes::Act::Stop => {
                let take = s.takes.ending().unwrap_or(0);
                aside(&self.done, move || {
                    stop_take(&shared, &session, take);
                    Done::Stopped(session)
                });
            }
        }
    }

    /// Every second: what the recorder is doing now.
    fn watch_recorder(&mut self) {
        let Some(s) = self.session.as_mut().filter(|s| !s.recorder_busy) else { return };
        let state = self.shared.recorder.state();
        let ours = |v: &Value| v["session"] == s.id.as_str();
        let recording = state["take"].as_u64().filter(|_| ours(&state));
        let ending = s.takes.ending().or(s.takes.recording());
        let finishing = state["finishing"].as_array().is_some_and(|a| a.iter().any(|f| ours(f) && f["take"].as_u64() == ending));
        let stopped_by_disk = ours(&state["last"]) && state["last"]["take"].as_u64() == ending && state["last"]["stopped_by_disk"] == true;
        s.takes.saw(takes::Seen { recording, finishing, stopped_by_disk });
    }

    // ---- connections ----

    fn signal(&mut self, signal: &Value, free: bool) {
        let text = |k: &str| signal[k].as_str().unwrap_or("").to_string();
        let (signal_id, person, conn) = (text("id"), text("person"), text("conn"));
        let Some(s) = self.session.as_mut() else { return };
        if signal_id.is_empty() || !s.handled.insert(signal_id.clone()) {
            return;
        }
        s.got.push_back(signal_id);
        while s.got.len() > 64 {
            s.got.pop_front();
        }
        // The laptop is ICE-lite: it learns a browser's addresses from the checks that arrive, so `address` is not needed.
        if signal["kind"] != "offer" || conn.is_empty() || conn.len() > 64 || self.engine.has_conn(&person, &conn) {
            return;
        }
        let answer = match self.accept(&person, &conn, &text("data"), free) {
            Ok(sdp) => {
                let Some(s) = self.session.as_ref() else { return };
                match self.lab.sign(&permit::answer_text(&s.id, &s.laptop, &conn, &sdp)) {
                    Some(sig) => json!({"v": 1, "sdp": sdp, "sig": sig}),
                    None => return,
                }
            }
            Err(why) => {
                log(format!("live: a connection was refused ({why})"));
                json!({"v": 1, "refused": why})
            }
        };
        let Some(s) = self.session.as_ref() else { return };
        let body = json!({"session": s.id, "person": person, "conn": conn, "kind": "answer", "data": answer.to_string()});
        let lab = self.lab.clone();
        aside(&self.done, move || {
            if !lab.signal(body) {
                log("live: an answer did not reach the lab's server");
            }
            Done::Signalled
        });
    }

    fn accept(&mut self, person: &str, conn: &str, data: &str, free: bool) -> Result<String, &'static str> {
        if !free {
            return Err("busy");
        }
        let data: Value = serde_json::from_str(data).map_err(|_| "offer")?;
        let sdp = data["sdp"].as_str().filter(|_| data["v"] == 1).ok_or("offer")?;
        let s = self.session.as_mut().ok_or("permit")?;
        let permit = permit::permit(&s.key, data["permit"].as_str().unwrap_or(""), s.about()).map_err(|_| "permit")?;
        permit::fits(&permit, person, s.crew.iter().map(|(p, r)| (p.as_str(), r.as_str()))).map_err(|_| "permit")?;
        if !permit::offer_names_only(sdp, &permit.fingerprint) {
            return Err("permit");
        }
        s.capture = true;
        let socket = self.socket.as_ref().ok_or("network")?;
        let addrs = addresses(socket);
        if addrs.is_empty() {
            return Err("network");
        }
        let (id, answer) = self.engine.offer(std::time::Instant::now(), person, conn, sdp, permit.fingerprint, &addrs).map_err(|e| match e {
            Refused::Full => "full",
            Refused::Offer => "offer",
        })?;
        self.conns.insert(id, Conn { via: Via::Browser, person: person.into(), role: permit.role, fingerprint: permit.fingerprint, expires_ms: permit.expires_ms, link: Link::default(), strokes: BTreeSet::new(), ready: false, last_state: String::new(), last_levels: String::new(), last_info: String::new(), heat: false, hold: Hold::default() });
        self.shared.live_capture();
        Ok(answer)
    }

    /// What a connection does, carried out.
    fn act(&mut self, id: u64, acts: Vec<Act>) {
        for act in acts {
            match act {
                Act::Input(message) => {
                    self.control_state();
                    self.shared.forward(message);
                }
                Act::Mark(message) => {
                    if let Some(c) = self.conns.get_mut(&id) {
                        match &message {
                            Message::MarkBegin { id, .. } => {
                                c.strokes.insert(id.clone());
                            }
                            Message::MarkEnd { id } | Message::MarkErase { id } => {
                                c.strokes.remove(id);
                            }
                            Message::MarkClear {} => c.strokes.clear(),
                            _ => {}
                        }
                    }
                    self.shared.forward(message);
                }
                Act::Point(message) => self.shared.forward(message),
                Act::Identify => {
                    if self.shared.display_available() {
                        self.shared.send_to_helper(&ToHelper::Identify { device_name: card_text(&self.shared.device_name()), tester_label: String::new() });
                    }
                }
                Act::Command(request) => self.command(id, *request),
                Act::Heat(on) => self.heat(id, on),
                Act::Device(message) => {
                    // Only what the laptop has said it can set: on the person's own Mac (`this_mac`) it says nothing.
                    let has = match self.shared.levels() {
                        Some(Message::DeviceLevels { bluetooth, .. }) => !matches!(message, Message::DeviceSetBluetooth { .. }) || bluetooth.is_some(),
                        _ => false,
                    };
                    if has {
                        self.shared.forward(message);
                    }
                }
                Act::Denied { of, reason } => self.say(id, json!({"type": "denied", "of": of, "reason": reason})),
                Act::Permit(text) => self.renew(id, &text),
                Act::Streams { screen, camera, sound } => self.engine.wants(id, screen, camera, sound),
                Act::Keyframe(screen) => self.keyframe(screen),
                Act::Calibrate => self.calibrate(),
                Act::Ask(permission) => {
                    self.numbered += 1;
                    let request = CommandRequest { request_id: format!("live-{}", self.numbered), name: "permissions.ask".into(), permission: Some(permission.into()), ..Default::default() };
                    if self.shared.capabilities().iter().any(|c| c == "permissions.ask") {
                        self.shared.forward(Message::Command(Box::new(request)));
                    }
                }
                Act::PollNow => self.next_poll = self.next_poll.min(self.last_poll + POLL_GAP),
            }
        }
        self.talk_state();
    }

    // ---- the side panel's commands ----

    /// What this connection may ask for now: the host's and the operators' only.
    fn commands_for(&self, id: u64) -> Vec<&'static str> {
        if !self.conns.get(&id).is_some_and(|c| matches!(c.role.as_str(), "host" | "operator")) {
            return Vec::new();
        }
        let can = self.shared.capabilities();
        WEB_COMMANDS.iter().copied().filter(|n| can.iter().any(|c| c == n)).collect()
    }

    /// A `command`, run as a session Mac's would be. The agent's own request id goes on, and the page's comes back.
    fn command(&mut self, id: u64, mut request: CommandRequest) {
        if !control::request_id_ok(&request.request_id) {
            return;
        }
        if !self.commands_for(id).contains(&request.name.as_str()) {
            let m = CommandOutcome::failed(&request, "unsupported", "This device cannot do that.");
            return self.say(id, serde_json::from_str(&m.to_json()).unwrap_or_default());
        }
        self.numbered += 1;
        let ours = format!("live-{}", self.numbered);
        self.asked.push_back((ours.clone(), id, std::mem::replace(&mut request.request_id, ours)));
        while self.asked.len() > ASKED {
            self.asked.pop_front();
        }
        for reply in run_command_from(&self.shared, request, true) {
            self.answer(&reply);
        }
    }

    /// `command.result` or `test.progress`, to whoever asked.
    fn answer(&mut self, message: &Message) {
        let Ok(mut v) = serde_json::from_str::<Value>(&message.to_json()) else { return };
        let Some(at) = self.asked.iter().position(|a| v["request_id"] == a.0.as_str()) else { return };
        let (id, theirs) = (self.asked[at].1, self.asked[at].2.clone());
        v["request_id"] = json!(theirs);
        if v["type"] == "command.result" {
            self.asked.remove(at);
        }
        if self.conns.contains_key(&id) {
            self.say(id, v);
        }
    }

    // ---- the live heatmap ----

    fn can_read_input(&self) -> bool {
        self.shared.helper.lock().unwrap().as_ref().is_some_and(|h| h.permissions.is_none_or(|p| p.input))
    }

    fn logs_input(&self) -> bool {
        self.shared.helper.lock().unwrap().as_ref().is_some_and(|h| h.capabilities.input_log)
    }

    fn heat(&mut self, id: u64, on: bool) {
        let on = on && self.logs_input();
        let ok = self.can_read_input();
        let now = self.clock.elapsed().as_millis() as u64;
        let sums = self.session.as_ref().map(|s| s.heat.sums(now));
        let Some(c) = self.conns.get_mut(&id) else { return };
        c.heat = on;
        if let (true, Some(sums)) = (on, sums) {
            self.say(id, json!({"type": "heat.state", "input": if ok { "ok" } else { "blocked" }}));
            for message in sums {
                self.say(id, message);
            }
        }
    }

    /// To every connection that asked for the heatmap.
    fn tell_watching(&mut self, message: &Value) {
        let to: Vec<u64> = self.conns.iter().filter(|(_, c)| c.heat).map(|(&id, _)| id).collect();
        for id in to {
            self.say(id, message.clone());
        }
    }

    fn input(&mut self, x: f64, y: f64, click: bool) {
        let now = self.clock.elapsed().as_millis() as u64;
        let Some(s) = self.session.as_mut() else { return };
        let message = if click { s.heat.click(now, x, y) } else { s.heat.point(now, x, y) };
        if let Some(message) = message {
            self.tell_watching(&message);
        }
    }

    /// `device.info` to the host and operators: when they connect and when it changes.
    fn send_info(&mut self) {
        let Ok(mut info) = serde_json::from_str::<Value>(&self.shared.device_info().to_json()) else { return };
        if let Some(o) = info.as_object_mut() {
            for key in ["mac", "interface", "controller"] {
                o.remove(key);
            }
        }
        let text = info.to_string();
        let stale: Vec<u64> = self.conns.iter().filter(|(_, c)| c.ready && matches!(c.role.as_str(), "host" | "operator") && c.last_info != text).map(|(&id, _)| id).collect();
        for id in stale {
            self.say(id, info.clone());
            if let Some(c) = self.conns.get_mut(&id) {
                c.last_info = text.clone();
            }
        }
    }

    fn renew(&mut self, id: u64, text: &str) {
        let Some(s) = &self.session else { return };
        let Some(c) = self.conns.get_mut(&id) else { return };
        let permit = match &c.via {
            Via::Browser => permit::permit(&s.key, text, s.about()),
            Via::Mac { fp, .. } => permit::mac_permit(&s.key, text, s.about(), fp),
        };
        let Ok(permit) = permit else { return };
        // The same person on the same certificate. A new role is the crew's to say, and ends the connection there.
        if permit.person == c.person && permit.role == c.role && permit.fingerprint == c.fingerprint {
            c.expires_ms = c.expires_ms.max(permit.expires_ms);
        }
    }

    fn keyframe(&mut self, screen: bool) {
        let stream = if screen { StreamKind::Screen } else { StreamKind::Camera };
        self.shared.send_to_helper(&ToHelper::Keyframe { stream });
    }

    fn calibrate(&mut self) {
        if !self.shared.display_available() {
            return;
        }
        self.numbered += 1;
        let points = DOTS.iter().flat_map(|&y| DOTS.iter().map(move |&x| Point { x, y })).collect();
        self.shared.forward(Message::GazeCalibrate { calibration_id: format!("live-{}", self.numbered), points, dwell_ms: DWELL_MS });
    }

    /// Releases what a connection holds and ends its strokes.
    fn let_go(&mut self, id: u64) {
        let Some(c) = self.conns.get_mut(&id) else { return };
        c.link.talk_wanted = false;
        let mut acts = c.link.release_all();
        acts.extend(c.link.unpoint());
        let strokes = std::mem::take(&mut c.strokes);
        for act in acts {
            if let Act::Input(message) | Act::Point(message) = act {
                self.shared.forward(message);
            }
        }
        for stroke in strokes {
            self.shared.forward(Message::MarkEnd { id: stroke });
        }
    }

    fn bye(&mut self, id: u64, reason: &str) {
        self.let_go(id);
        self.say(id, json!({"type": "bye", "reason": reason}));
        match self.conns.remove(&id).map(|c| c.via) {
            Some(Via::Mac { tx, .. }) => {
                let _ = tx.send(ToMember::Close);
            }
            _ => self.engine.close(std::time::Instant::now(), id),
        }
        self.talk_state();
        self.control_state();
    }

    fn crew_changed(&mut self) {
        let Some(s) = &self.session else { return };
        let gone: Vec<(u64, &str)> = self
            .conns
            .iter()
            .filter_map(|(&id, c)| match s.role(&c.person) {
                None => Some((id, "removed")),
                Some(role) if role != c.role => Some((id, "role")),
                Some(_) => None,
            })
            .collect();
        for (id, reason) in gone {
            self.bye(id, reason);
        }
        // Control moved: what the last controller held is let go before anyone else types.
        let control = self.session.as_ref().map(|s| s.control.clone()).unwrap_or_default();
        let stale: Vec<u64> = self.conns.iter().filter(|(_, c)| c.person != control && c.link.holds_anything()).map(|(&id, _)| id).collect();
        for id in stale {
            self.let_go(id);
        }
        self.control_state();
        self.talk_state();
    }

    /// The helper takes input only between `control.start` and `control.end`.
    fn control_state(&mut self) {
        let on = self.session.as_ref().is_some_and(|s| self.conns.values().any(|c| c.person == s.control && matches!(c.role.as_str(), "host" | "operator")));
        if on == self.controlling {
            return;
        }
        self.controlling = on;
        if on {
            self.numbered += 1;
            self.shared.forward(Message::ControlStart { control_id: format!("live-{}", self.numbered) });
        } else {
            self.shared.forward(Message::ControlEnd { control_id: None });
        }
    }

    /// The speaker is open while somebody holds "talk": it is made ready while the server is still being asked whose
    /// turn it is (CR50). Only the talker's voice is ever played.
    fn talk_state(&mut self) {
        let now = self.ms();
        for c in self.conns.values_mut() {
            c.hold.pressed(c.link.talk_wanted, now);
        }
        let on = self.session.is_some() && self.conns.values().any(|c| c.link.talk_wanted);
        if on != self.talking {
            self.talking = on;
            self.shared.forward(if on { Message::TalkOn {} } else { Message::TalkOff {} });
        }
    }

    /// A block of a page's voice: played and recorded when it is that person's turn.
    fn talk(&mut self, id: u64, opus: Vec<u8>, time_us: u64) {
        let now = self.ms();
        let Some(s) = self.session.as_ref() else { return };
        let Some(c) = self.conns.get_mut(&id) else { return };
        if !c.link.talk_wanted || opus.is_empty() {
            return;
        }
        let since = c.hold.since(now);
        let blocks = c.hold.block(now, c.person == s.talk, time_us, opus);
        if blocks.len() > 1 {
            log(format!("live: talk: the turn came {since} ms after the press; {} ms of voice had waited", blocks[0].ago_ms));
        }
        if let Some(h) = self.shared.helper.lock().unwrap().as_ref() {
            for b in blocks {
                // CR48: what is played is what is recorded.
                self.shared.recorder.talk_held(&c.person, b.at_us, b.ago_ms * 1_000, &b.opus);
                let frame = crate::media::encode_frame(FrameKind::Opus, b.at_us, &b.opus);
                let _ = h.tx.send(Frame::Binary(helper_ipc::encode_media(MediaStream::Talk, &frame)));
            }
        }
    }

    fn happened(&mut self, happened: Happened) {
        match happened {
            Happened::Opened(id) => {
                let overlay = self.shared.display_available();
                let mut caps = Vec::new();
                if overlay {
                    caps.extend(["draw", "undo", "calibrate"]);
                }
                if overlay && self.shared.capabilities().iter().any(|c| c == "pointer") {
                    caps.push("point");
                }
                if self.shared.capabilities().iter().any(|c| c == "permissions.ask") {
                    caps.push("ask");
                }
                if overlay {
                    caps.push("identify");
                }
                if self.logs_input() {
                    caps.push("heat");
                }
                let commands = self.commands_for(id);
                self.say(id, json!({"type": "ready", "caps": caps, "commands": commands}));
                if let Some(c) = self.conns.get_mut(&id) {
                    c.ready = true;
                }
                self.send_state();
                self.send_levels();
                self.send_info();
            }
            Happened::Message(id, channel, bytes) => {
                let Some(s) = &self.session else { return };
                let Some(c) = self.conns.get_mut(&id) else { return };
                let standing = Standing { role: &c.role, controller: s.control == c.person, talker: s.talk == c.person };
                let now = self.clock.elapsed().as_millis() as u64;
                let acts = c.link.message(channel, now, standing, &bytes);
                self.act(id, acts);
            }
            Happened::Talk(id, opus, time_us) => self.talk(id, opus, time_us),
            Happened::Keyframe(screen) => self.keyframe(screen),
            Happened::Unsteady(id) => self.let_go(id),
            Happened::Closed(id) => {
                self.let_go(id);
                self.conns.remove(&id);
                self.talk_state();
                self.control_state();
            }
        }
    }

    // ---- what is said and sent ----

    fn state_message(&self) -> Value {
        let mut m = json!({"type": "state", "speaking": self.speaking});
        let (permissions, can) = {
            let h = self.shared.helper.lock().unwrap();
            (h.as_ref().and_then(|h| h.permissions), h.as_ref().map(|h| h.capabilities.clone()))
        };
        for (name, has, allowed) in [("screen", can.as_ref().map(|c| c.screen), permissions.map(|p| p.screen)), ("camera", can.as_ref().map(|c| c.camera), permissions.map(|p| p.camera)), ("mic", can.as_ref().map(|c| c.mic), permissions.map(|p| p.mic))] {
            match (has, allowed) {
                (Some(false), _) | (None, _) => m[name] = json!("missing"),
                (_, Some(false)) => m[name] = json!("denied"),
                (_, Some(true)) => m[name] = json!("ok"),
                _ => {}
            }
        }
        let open = self.shared.web.lock().unwrap().as_ref().is_some_and(|w| w.open);
        m["browser"] = json!(if open { "ok" } else { "missing" });
        m
    }

    fn send_state(&mut self) {
        let message = self.state_message();
        let text = message.to_string();
        let stale: Vec<u64> = self.conns.iter().filter(|(_, c)| c.ready && c.last_state != text).map(|(&id, _)| id).collect();
        for id in stale {
            self.say(id, message.clone());
            if let Some(c) = self.conns.get_mut(&id) {
                c.last_state = text.clone();
            }
        }
    }

    /// The laptop's volume and brightness, to the host and operators: when they connect and when they change. A value it
    /// has no control for is left out (PROTOCOL.md 6.13).
    fn send_levels(&mut self) {
        let message = match self.shared.levels() {
            Some(Message::DeviceLevels { volume, muted, brightness, bluetooth }) => levels_message(volume, muted, brightness, bluetooth),
            _ => levels_message(None, None, None, None),
        };
        let text = message.to_string();
        let none = levels_message(None, None, None, None).to_string();
        let stale: Vec<u64> = self.conns.iter()
            .filter(|(_, c)| c.ready && matches!(c.role.as_str(), "host" | "operator") && c.last_levels != text && !(c.last_levels.is_empty() && text == none))
            .map(|(&id, _)| id)
            .collect();
        for id in stale {
            self.say(id, message.clone());
            if let Some(c) = self.conns.get_mut(&id) {
                c.last_levels = text.clone();
            }
        }
    }

    fn frame(&mut self, stream: MediaStream, data: &[u8]) {
        let Some(header) = parse_header(data) else { return };
        let payload = &data[crate::media::HEADER_LEN..];
        let now = std::time::Instant::now();
        match (stream, header.kind) {
            (MediaStream::Screen | MediaStream::Camera, FrameKind::H264Key | FrameKind::H264Delta) => {
                let screen = stream == MediaStream::Screen;
                if !self.engine.watching(usize::from(!screen)) {
                    return;
                }
                let kind = if screen { StreamKind::Screen } else { StreamKind::Camera };
                let key = header.kind == FrameKind::H264Key;
                if let Some(data) = self.configs.get(&kind).and_then(|(c, ..)| annexb(c, payload, key)) {
                    self.engine.video(now, screen, &data, key, header.timestamp_us);
                }
            }
            (MediaStream::Mic, FrameKind::Opus) => self.engine.sound(now, payload, header.timestamp_us),
            _ => {}
        }
    }

    fn text(&mut self, stream: StreamKind, text: &MediaText) {
        if let MediaText::Config { width, height, description, .. } = text {
            let config = base64::Engine::decode(&base64::engine::general_purpose::STANDARD, description).ok().and_then(|d| parse_avcc(&d));
            if let Some(config) = config {
                self.configs.insert(stream, (config, *width, *height));
            }
        }
    }

    /// Follows the slowest healthy browser, the recording first (`live/rate.rs`).
    fn rates(&mut self) {
        let size = |k| self.configs.get(&k).map(|&(_, w, h)| rate::normal(w, h));
        let Some(screen) = size(StreamKind::Screen) else { return };
        let camera = size(StreamKind::Camera).unwrap_or(1_000_000);
        let estimate = self.engine.estimate();
        let recording = self.shared.recorder.is_recording();
        let (mut s, mut c) = rate::targets(estimate, screen, camera, recording);
        let was = (if self.told.0 == 0 { screen } else { self.told.0 }, if self.told.1 == 0 { camera } else { self.told.1 });
        // Up a quarter at a time; down at once.
        s = s.min(was.0.saturating_add(was.0 / 4));
        c = c.min(was.1.saturating_add(was.1 / 4));
        for (stream, new, old, normal) in [(StreamKind::Screen, s, was.0, screen), (StreamKind::Camera, c, was.1, camera)] {
            if new.abs_diff(old) * 10 > old || (new == normal && old != normal) {
                let bps = if new == normal { 0 } else { new };
                self.shared.send_to_helper(&ToHelper::Bitrate { stream, bps });
                if stream == StreamKind::Screen {
                    self.told.0 = bps;
                } else {
                    self.told.1 = bps;
                }
            }
        }
        self.engine.rates(std::time::Instant::now(), s.saturating_add(c), (screen.saturating_add(camera)).saturating_mul(6) / 5);
    }

    /// Every second while in a session.
    fn second(&mut self) {
        self.watch_recorder();
        self.send_info();
        let ok = self.can_read_input();
        if self.session.as_mut().is_some_and(|s| s.input_said.replace(ok) == Some(!ok)) {
            self.tell_watching(&json!({"type": "heat.state", "input": if ok { "ok" } else { "blocked" }}));
        }
        let Some(s) = self.session.as_mut() else { return };
        let now = tokio::time::Instant::now();
        let capture = s.capture && self.shared.live_on();
        let open = s.open_at.filter(|&t| now >= t).map(|_| s.site.clone());
        if open.is_some() {
            s.open_at = None;
        }
        let calibrate = s.calibrate_at.is_some_and(|t| now >= t);
        if calibrate {
            s.calibrate_at = None;
        }
        let server_now = s.now_ms();
        if capture {
            self.shared.live_capture();
        }
        if let Some(site) = open.filter(|u| u.starts_with("https://") || u.starts_with("http://")) {
            if self.shared.capabilities().iter().any(|c| c == "web") {
                self.numbered += 1;
                let salt = hex::encode(rand::random::<[u8; 16]>());
                launch_web(&self.shared, format!("live-{}", self.numbered), site, salt);
            }
        }
        if calibrate {
            self.calibrate();
        }
        let expired: Vec<u64> = self.conns.iter().filter(|(_, c)| server_now > c.expires_ms.saturating_add(permit::ALLOWANCE_MS)).map(|(&id, _)| id).collect();
        for id in expired {
            self.bye(id, "permit_expired");
        }
        let ready: Vec<u64> = self.conns.iter().filter(|(_, c)| c.ready).map(|(&id, _)| id).collect();
        for id in ready {
            self.say(id, json!({"type": "alive"}));
        }
        self.send_state();
        self.send_levels();
        self.rates();
    }

    /// No session wants this laptop: stop and save its recording, close every connection, give everything back.
    fn end(&mut self) {
        if self.session.is_none() {
            return;
        }
        let ids: Vec<u64> = self.conns.keys().copied().collect();
        for id in ids {
            self.bye(id, "session_over");
        }
        self.shared.door_set(None);
        let Some(mut s) = self.session.take() else { return };
        log("live: the session is over");
        let stop = s.takes.over().map(|_| s.takes.ending().unwrap_or(0));
        let was_on = self.shared.held.web_ends();
        if was_on {
            self.shared.forward(Message::MarkClear {});
            self.shared.send_to_helper(&ToHelper::Bitrate { stream: StreamKind::Screen, bps: 0 });
            self.shared.send_to_helper(&ToHelper::Bitrate { stream: StreamKind::Camera, bps: 0 });
            let ours = self.shared.web.lock().unwrap().as_ref().is_some_and(|w| w.test_id.starts_with("live-"));
            if ours {
                self.shared.close_web(web::Control::End);
            }
        }
        (self.told, self.speaking) = ((0, 0), false);
        let (shared, id, starting) = (self.shared.clone(), s.id.clone(), s.recorder_busy);
        aside(&self.done, move || {
            // A start still on its way is waited for, so it is not left running.
            if starting {
                std::thread::sleep(Duration::from_secs(2));
            }
            let take = stop.or_else(|| shared.recorder.state()["take"].as_u64().filter(|_| shared.recorder.state()["session"] == id.as_str()));
            if let Some(take) = take {
                stop_take(&shared, &id, take);
            }
            if was_on {
                shared.release_live();
            }
            Done::Signalled
        });
    }

    fn done(&mut self, done: Done) {
        match done {
            Done::Polled(sent, answer) => self.answered(sent, answer),
            Done::Started(session, take, result) => {
                if let Some(s) = self.session.as_mut().filter(|s| s.id == session) {
                    s.recorder_busy = false;
                    s.takes.started(take, result);
                }
                self.next_poll = self.next_poll.min(self.last_poll + POLL_GAP);
            }
            Done::Stopped(session) => {
                if let Some(s) = self.session.as_mut().filter(|s| s.id == session) {
                    s.recorder_busy = false;
                }
            }
            Done::Signalled => {}
        }
    }

    /// A browser's datagram, through whatever a test puts in its way.
    fn arrived(&mut self, from: SocketAddr, data: &[u8]) {
        match self.shared.cfg.live_faults.pass() {
            None => {}
            Some(d) if d.is_zero() => self.datagram(from, data),
            Some(d) => self.held.push_back((tokio::time::Instant::now() + d, false, from, data.to_vec())),
        }
    }

    fn datagram(&mut self, from: SocketAddr, data: &[u8]) {
        let Some(socket) = &self.socket else { return };
        let Ok(local) = socket.local_addr() else { return };
        let to = if local.ip().is_unspecified() {
            if self.routes.len() > 256 {
                self.routes.clear();
            }
            match self.routes.get(&from) {
                Some(&to) => to,
                None => {
                    let Some(ip) = route_to(from) else { return };
                    let to = SocketAddr::new(ip, local.port());
                    self.routes.insert(from, to);
                    to
                }
            }
        } else {
            local
        };
        self.engine.datagram(std::time::Instant::now(), from, to, data);
    }

    /// Runs the connections' timers and sends what they want sent.
    async fn pump(&mut self) {
        while self.held.front().is_some_and(|h| h.0 <= tokio::time::Instant::now()) {
            let Some((_, out, addr, data)) = self.held.pop_front() else { break };
            match (out, &self.socket) {
                (true, Some(socket)) => {
                    let _ = socket.send_to(&data, addr).await;
                }
                (false, _) => self.datagram(addr, &data),
                _ => {}
            }
        }
        let now = self.ms();
        let held: Vec<(u64, Vec<Act>)> = self.conns.iter_mut().map(|(&id, c)| (id, c.link.tick(now))).filter(|(_, a)| !a.is_empty()).collect();
        for (id, acts) in held {
            self.act(id, acts);
        }
        self.engine.tick(std::time::Instant::now());
        loop {
            let (out, happened) = self.engine.drain();
            if out.is_empty() && happened.is_empty() {
                break;
            }
            for (to, data) in out {
                match self.shared.cfg.live_faults.pass() {
                    None => {}
                    Some(d) if d.is_zero() => {
                        if let Some(socket) = &self.socket {
                            let _ = socket.send_to(&data, to).await;
                        }
                    }
                    Some(d) => self.held.push_back((tokio::time::Instant::now() + d, true, to, data)),
                }
            }
            for h in happened {
                self.happened(h);
            }
        }
    }
}

pub(super) async fn live_loop(shared: Arc<Shared>, lab: Arc<LabService>, mut said: mpsc::UnboundedReceiver<LiveSays>, mut stop: watch::Receiver<bool>) {
    let (done, mut results) = mpsc::unbounded_channel();
    let start = tokio::time::Instant::now();
    let mut live = Live {
        shared: shared.clone(),
        lab,
        done,
        engine: Engine::new(),
        socket: None,
        routes: HashMap::new(),
        conns: HashMap::new(),
        session: None, asked: VecDeque::new(),
        configs: HashMap::new(),
        controlling: false,
        talking: false,
        speaking: false,
        told: (0, 0),
        failures: 0,
        polling: false,
        last_poll: start,
        next_poll: start + Duration::from_millis(500),
        clock: start,
        numbered: 0,
        said_refused: None,
        held: VecDeque::new(),
    };
    let mut media: Option<broadcast::Receiver<MediaItem>> = None;
    let mut second = tokio::time::interval(Duration::from_secs(1));
    second.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
    let mut buf = vec![0u8; 2048];
    loop {
        // The socket and the media are held only while there is a session or a connection still closing.
        if live.session.is_some() && media.is_none() {
            media = Some(shared.media.subscribe());
            let latest = shared.last_text.lock().unwrap().clone();
            latest.iter().for_each(|(k, t)| live.text(*k, t));
            match UdpSocket::bind(shared.cfg.live_bind).await {
                Ok(s) => live.socket = Some(Arc::new(s)),
                Err(e) => log(format!("live: the port for browsers is not free ({})", e.kind())),
            }
        } else if live.session.is_none() && live.engine.is_empty() && media.is_some() {
            media = None;
            live.socket = None;
            live.routes.clear();
            live.configs.clear();
        }
        let mut timer = tokio::time::Instant::from_std(live.engine.next(std::time::Instant::now())).min(tokio::time::Instant::now() + Duration::from_millis(if live.session.is_some() { 100 } else { 1_000 }));
        if let Some(h) = live.held.front() {
            timer = timer.min(h.0);
        }
        let poll_at = live.next_poll;
        let socket = live.socket.clone();
        tokio::select! {
            _ = stop.changed() => break,
            _ = tokio::time::sleep_until(timer) => {}
            _ = tokio::time::sleep_until(poll_at), if !live.polling => live.poll(),
            Some(result) = results.recv() => live.done(result),
            Some(word) = said.recv() => match word {
                LiveSays::Gaze(v) => {
                    if let Some(s) = live.session.as_mut() {
                        shared.recorder.note("gaze.calibration", v.clone());
                        s.calibration = Some(v);
                    }
                }
                LiveSays::Answer(m) => live.answer(&m),
                LiveSays::Member(m) => live.member(m),
                LiveSays::Input { x, y, click } => live.input(x, y, click),
                LiveSays::Voice(speaking) => {
                    live.speaking = speaking;
                    live.send_state();
                }
            },
            r = async { match &socket { Some(s) => s.recv_from(&mut buf).await, None => std::future::pending().await } } => {
                if let Ok((n, from)) = r {
                    live.arrived(from, &buf[..n]);
                }
            }
            item = async { match &mut media { Some(m) => m.recv().await, None => std::future::pending().await } } => match item {
                Ok(MediaItem::Frame(stream, data)) => live.frame(stream, &data),
                Ok(MediaItem::Text(stream, text)) => live.text(stream, &text),
                // Frames were lost on the way here: pictures start again at a key frame.
                Err(broadcast::error::RecvError::Lagged(_)) => {
                    live.keyframe(true);
                    live.keyframe(false);
                }
                Err(broadcast::error::RecvError::Closed) => break,
            },
            _ = second.tick() => live.second(),
        }
        live.pump().await;
    }
    // The agent is stopping: nothing stays held, and the browsers are told. A recording is left to the recorder.
    let ids: Vec<u64> = live.conns.keys().copied().collect();
    for id in ids {
        live.bye(id, "session_over");
    }
    live.pump().await;
}

#[cfg(test)]
mod levels_tests {
    use super::*;

    #[test]
    fn only_what_there_is_a_control_for_is_said_to_the_page() {
        assert_eq!(levels_message(Some(0.5), None, None, None), json!({"type": "device.levels", "volume": 0.5, "muted": false}));
        assert_eq!(levels_message(None, Some(true), Some(1.0), None), json!({"type": "device.levels", "brightness": 1.0}));
        assert_eq!(levels_message(None, None, None, None), json!({"type": "device.levels"}));
    }
}

#[cfg(test)]
mod panel_tests {
    use super::*;

    #[test]
    fn the_page_may_ask_only_for_commands_there_are_and_never_to_end_the_persons_login() {
        for name in WEB_COMMANDS {
            assert!(control::COMMANDS.contains(name), "{name}");
        }
        for name in ["power.shutdown", "power.log_out", "clipboard.get", "clipboard.set", "input.type_text", "permissions.ask"] {
            assert!(!WEB_COMMANDS.contains(&name), "{name}");
        }
    }
}
