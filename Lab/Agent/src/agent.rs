//! The running agent: listener, pairing, control sessions, media relay, the helper socket, the
//! admin socket and the link watchdog. The decisions live in the pure modules (pairing,
//! protocol); this file wires them to sockets. See PROTOCOL.md for the contract it implements.

use std::collections::HashMap;
use std::io;
use std::net::SocketAddr;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use anyhow::{anyhow, Result};
use base64::Engine;
use serde::{Deserialize, Serialize};
use tokio::io::{AsyncBufReadExt, AsyncRead, AsyncWrite, AsyncWriteExt, BufReader, WriteHalf};
use tokio::net::TcpStream;
use tokio::sync::{broadcast, mpsc, watch, Notify};
use tokio::task::JoinHandle;

use crate::clock::MonotonicClock;
use crate::config::{DeviceInfo, Policy, StateDir};
use crate::control::{self, CommandLimiter, PowerRunner};
use crate::discovery::{self, Advert, Advertisement};
use crate::framing::{read_frame, read_frame_max, write_frame, Frame};
use crate::protocol::{CommandOutcome, CommandRequest, Permissions, SystemInfo};
use crate::indicator::{self, Indicator};
use crate::helper_ipc::{self, Capabilities, CaptureStatus, FromHelper, LocalListener, LocalStream, MediaStream, PairingState, ToHelper};
use crate::identity::Identity;
use crate::media::{self, MediaText};
use crate::netlock;
use crate::network::{self, NetworkKeeper};
use crate::pairing::{self, PairingWindow, RequestLimiter, Role, Spake, Transcript};
use crate::protocol::{EndReason, Message, StreamKind, PROTOCOL_VERSION};
use crate::this_mac;
use crate::who;
use crate::admin_auth::{Authorize, SystemAuthorizer};
use crate::lab::{self, LabClient, LabService};
use crate::transport::{self, BindSpec};
use crate::usage;
use crate::trust::{TrustStore, TrustedPeer};
use crate::update::{self, UpdateEnv};
use crate::web;

#[path = "agent_care.rs"]
mod care_run;
#[path = "agent_record.rs"]
mod record_run;
#[cfg(any(target_os = "macos", windows))]
#[path = "agent_mac.rs"]
mod mac_run;
#[path = "agent_live.rs"]
mod live_run;
#[path = "agent_lab.rs"]
mod lab_run;

const HANDSHAKE_TIMEOUT: Duration = Duration::from_secs(10);
const FIRST_MESSAGE_TIMEOUT: Duration = Duration::from_secs(5);
const PAIR_STEP_TIMEOUT: Duration = Duration::from_secs(10);
const MEDIA_QUEUE: usize = 256;
pub const DEFAULT_LINK_SILENCE: Duration = Duration::from_secs(5);

#[derive(Debug, Clone)]
pub struct AgentConfig {
    pub state: StateDir,
    pub bind: BindSpec,
    pub device_name: Option<String>,
    pub helper_socket: PathBuf,
    pub admin_socket: PathBuf,
    /// The uid the session helper runs as.
    pub helper_uid: u32,
    pub advertise: bool,
    /// A control connection that sends nothing for this long is treated as a dead link (a pulled
    /// cable leaves TCP open). Hosts send `clock.ping` every second, so 5 s means missed pings.
    pub link_silence_limit: Duration,
    /// How this agent replaces itself (`agent.update`); None when it is not the installed service.
    pub updater: Option<Arc<UpdateEnv>>,
    /// Runs sleep, restart and shut down. None (the default) means the device does not offer them.
    pub power: Option<PowerRunner>,
    /// What runs `pmset` for the energy mode (6.28): the installed Mac service only.
    pub energy: Option<PowerRunner>,
    /// What puts a wake signal for another laptop on the network (LA15): the installed service only.
    pub wake: Option<crate::reach::Sender>,
    /// Keeps Wi-Fi on (`keep_network_on`). None (the default) means the device never touches its network.
    pub network: Option<NetworkKeeper>,
    /// `run --this-mac`: the one host that is trusted. Every pairing is refused and only `this_mac`'s allow list runs.
    pub this_mac: Option<TrustedPeer>,
    /// How this agent talks to a lab's server (`lab.rs`). None (the default) means it is in no lab and joins none.
    pub lab: Option<Arc<LabClient>>,
    /// Who says an administrator allowed a join or a leave asked for in the set-up window (`admin_auth.rs`).
    pub admin_auth: Arc<dyn Authorize>,
    /// The program that turns a recording's sound into AAC and takes its thumbnail (the session helper). None: takes
    /// stay unfinished until there is one.
    pub record_tool: Option<PathBuf>,
    /// A test's full or slow disk; all off otherwise.
    pub record_faults: Arc<crate::record::Faults>,
    /// The UDP address browsers in a web session reach (`PROTOCOL-live.md`).
    pub live_bind: SocketAddr,
    /// A test's lossy or slow path to the browsers; all off otherwise.
    pub live_faults: Arc<crate::live::Faults>,
}

impl AgentConfig {
    /// Everything under one folder, loopback, no Bonjour: what tests and `run --loopback --user` use.
    pub fn loopback(state: StateDir) -> AgentConfig {
        AgentConfig {
            helper_socket: state.helper_socket(),
            admin_socket: state.admin_socket(),
            state,
            bind: BindSpec::loopback(),
            device_name: None,
            helper_uid: helper_ipc::current_uid(),
            advertise: false,
            link_silence_limit: DEFAULT_LINK_SILENCE,
            updater: None,
            power: None,
            energy: None,
            wake: None,
            network: None,
            this_mac: None,
            lab: None,
            admin_auth: Arc::new(SystemAuthorizer),
            record_tool: None,
            record_faults: Arc::default(),
            live_bind: (std::net::Ipv4Addr::LOCALHOST, 0).into(),
            live_faults: Default::default(),
        }
    }
}

/// A write that takes this long is a dead connection: without a limit it would hold the loop (and the silence check) until
/// TCP gave up, minutes later.
const WRITE_LIMIT: Duration = Duration::from_secs(10);

/// Whether a control connection last heard from at `last_rx_ms` is to be dropped.
fn link_silent(now_ms: u64, last_rx_ms: u64, limit: Duration) -> bool {
    now_ms.saturating_sub(last_rx_ms) > limit.as_millis() as u64
}

async fn write_within<W: AsyncWrite + Unpin>(w: &mut W, frame: &Frame) -> io::Result<()> {
    tokio::time::timeout(WRITE_LIMIT, write_frame(w, frame)).await.unwrap_or_else(|_| Err(io::Error::new(io::ErrorKind::TimedOut, "the peer stopped reading")))
}

#[derive(Debug, Clone)]
enum Bus {
    SessionEnded,
    Revoked(String),
    /// This host's control link was replaced or dropped: its media and talk connections are left over.
    LinkReset(String),
    Shutdown,
    /// The Wi-Fi is about to change: the host link is closed so the host connects again.
    Switching,
    /// A Mac let in by the lab is not any more: every connection of that certificate closes.
    MacEnded(String),
}

/// How often the energy mode is read again, and looked at for putting back.
const POWER_LOOK: Duration = Duration::from_secs(5);

/// The energy mode (6.28): read for `device.info`, and the laptop's own put back when a session is over, when the service
/// starts (the first look) and when it stops.
async fn power_loop(shared: Arc<Shared>, mut stop: watch::Receiver<bool>) {
    let mut look = tokio::time::interval(POWER_LOOK);
    loop {
        tokio::select! {
            _ = stop.changed() => break,
            _ = look.tick() => {}
        }
        let shared = shared.clone();
        let _ = tokio::task::spawn_blocking(move || shared.power_tick()).await;
    }
    let _ = tokio::task::spawn_blocking(move || shared.power_modes.as_ref().is_some_and(|m| m.restore())).await;
}

/// How often the lab's word about staying reachable is looked at.
const REACH_LOOK: Duration = Duration::from_secs(5);

/// A lab laptop stays reachable (LA15): on while plugged in, and its own wake-ups before bookings. Leaving the lab ends
/// both within one look; stopping the agent ends the first, and the wake-ups stay for the next start.
async fn reach_loop(shared: Arc<Shared>, lab: Arc<LabService>, mut stop: watch::Receiver<bool>) {
    let wakes = shared.cfg.energy.clone().filter(|_| cfg!(target_os = "macos")).map(|r| Arc::new(crate::reach::Wakes::new(r, shared.cfg.state.root.join("wakes.json"))));
    let mut look = tokio::time::interval(REACH_LOOK);
    loop {
        tokio::select! {
            _ = stop.changed() => break,
            _ = look.tick() => {}
        }
        let (lab, wakes) = (lab.clone(), wakes.clone());
        let _ = tokio::task::spawn_blocking(move || {
            crate::awake::stay_plugged_in(lab.stays_online());
            if let Some(w) = wakes {
                w.sync(&lab.bookings(), std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_millis() as u64));
            }
        })
        .await;
    }
    crate::awake::stay_plugged_in(false);
}

/// Sends finished recordings of web sessions to the host's WorkDrive (`upload.rs`), one at a time, while nothing else is on.
async fn upload_loop(shared: Arc<Shared>, lab: Arc<LabService>, mut stop: watch::Receiver<bool>) {
    let busy: crate::upload::Busy = {
        let (shared, stop) = (shared.clone(), stop.clone());
        Arc::new(move || *stop.borrow() || shared.usage(shared.session.lock().unwrap().as_ref(), |u| u.uploads_wait()))
    };
    let tool = shared.cfg.record_tool.clone().map(|p| Arc::new(crate::record::HelperTool::new(p)) as Arc<dyn crate::record::MediaTool>);
    let uploader = crate::upload::Uploader::new(shared.cfg.state.recordings_dir(), lab, shared.recorder.clone(), tool, busy.clone());
    #[cfg(debug_assertions)]
    let uploader = match shared.cfg.record_faults.zoho.get() {
        Some(base) => uploader.via(base.clone()),
        None => uploader,
    };
    let mut uploader = Some(uploader);
    let mut awake = None;
    let finish_every = match shared.cfg.record_faults.finish_again_ms.load(Ordering::SeqCst) {
        0 => FINISH_AGAIN,
        ms => Duration::from_millis(ms),
    };
    let mut finished = Instant::now();
    loop {
        let mut again = false;
        tokio::select! {
            _ = stop.changed() => break,
            _ = tokio::time::sleep(UPLOAD_LOOK) => {}
            // Woke, or the network came back: no old back-off delays it.
            _ = shared.upload_again.notified() => again = true,
        }
        let Some(mut u) = uploader.take() else { break };
        if again {
            u.retry_now();
        }
        // Taken while a session still holds the computer, so it does not sleep between the two (LA12). Not the display.
        if !u.holds_awake() {
            awake = None;
        } else if awake.is_none() {
            awake = Some(crate::awake::hold_system());
        }
        // A take a full disk stopped is finished once there is room, not only at the next start.
        let finish = (finished.elapsed() >= finish_every).then(|| (shared.recorder.clone(), busy.clone()));
        if finish.is_some() {
            finished = Instant::now();
        }
        uploader = crate::lab::off_runtime(move || {
            if let Some((recorder, _)) = finish.filter(|(_, busy)| !busy()) {
                recorder.finish_pending();
            }
            u.step();
            u
        })
        .await;
    }
}

const UPLOAD_LOOK: Duration = Duration::from_secs(5);
const FINISH_AGAIN: Duration = Duration::from_secs(60);
const NETWORK_LOOK: Duration = Duration::from_secs(5);
/// In looks: a minute.
const ANNOUNCE_EVERY: u32 = 12;

/// This computer's addresses other computers could reach it at.
fn addresses() -> Vec<std::net::IpAddr> {
    #[cfg(any(target_os = "macos", windows))]
    let mut all: Vec<std::net::IpAddr> = if_addrs::get_if_addrs().unwrap_or_default().into_iter().filter(|i| !i.is_loopback() && !i.is_link_local()).map(|i| i.ip()).collect();
    #[cfg(not(any(target_os = "macos", windows)))]
    let mut all: Vec<std::net::IpAddr> = Vec::new();
    all.sort();
    all
}

/// What the host asked of the Wi-Fi (6.22); `network_loop` does it.
#[derive(Debug)]
enum NetRequest {
    Allow(u64),
    LockNow,
    Switch(String),
}

#[derive(Clone)]
enum MediaItem {
    Frame(MediaStream, Arc<Vec<u8>>),
    Text(StreamKind, MediaText),
}

struct ActiveControl {
    conn_id: u64,
    fp: String,
    tx: mpsc::UnboundedSender<Message>,
    kick: Arc<Notify>,
    host_name: String,
    /// The interface this connection arrived on and its MAC address.
    interface: Option<(String, String)>,
}

#[derive(Clone)]
struct Session {
    id: String,
    host_fp: String,
    streams: Vec<StreamKind>,
    /// Screen only, nothing logged, nothing shown to the tester.
    preview: bool,
    /// The frame rate and size the host asked for: a helper that comes back is asked for the same.
    asked: (Option<u32>, Option<u32>),
    /// The control connection that started or last resumed it.
    conn: u64,
    /// The recording's own capture: no host's session, and no host is told of it.
    local: bool,
    /// What the session's Mac says it records from its end (`recording.state`); forgotten with its link.
    host_records: Option<crate::record::Want>,
    /// The display stays on for a session, also between two links (LA12). Not for a preview.
    _awake: Option<Arc<crate::awake::AwakeGuard>>,
}

struct HelperLink {
    /// The last `indicator` this helper was told.
    indicator: Indicator,
    /// The last `awake` it was told (Windows).
    awake: bool,
    tx: mpsc::UnboundedSender<Frame>,
    capabilities: Capabilities,
    permissions: Option<Permissions>,
    /// Command names it says it can carry out.
    controls: Vec<String>,
    /// Hangs up on it (This Mac, when a newer helper takes its place).
    hang_up: Arc<Notify>,
}

/// The website test (6.23), from `web.open` until its Chrome is finished with.
struct WebTest {
    test_id: String,
    url: String,
    salt: String,
    /// `opening` or `open`, for a host that connects again.
    open: bool,
    /// Present once the engine runs (the helper has said `web.launched`).
    control: Option<mpsc::UnboundedSender<web::Control>>,
    /// Sent after the last web event: `session.stopped` when the session ending is what closed it.
    after: Arc<Mutex<Option<Message>>>,
}

/// What the helper says that only a web session hears.
#[cfg_attr(not(any(target_os = "macos", windows)), allow(dead_code))]
enum LiveSays {
    /// `command.result` or `test.progress` for a command the web session sent.
    Answer(Message),
    /// Where the tester pointed, and whether they clicked there (CR47). Nothing else of their input.
    Input { x: f64, y: f64, click: bool },
    Gaze(serde_json::Value),
    Voice(bool),
    /// A helper has connected: it knows nothing it was told before.
    HelperBack,
    /// The Mac app in the session (`agent_mac.rs`).
    Member(mac_run::MemberSays),
}

/// How long the helper has to start Chrome.
const WEB_LAUNCH_LIMIT: Duration = Duration::from_secs(30);

struct Shared {
    recorder: Arc<crate::record::Recorder>,
    cfg: AgentConfig,
    identity: Identity,
    lab: Option<Arc<LabService>>,
    device: Mutex<DeviceInfo>,
    /// The Mac's energy mode (6.28); only the installed service has one, and what it last saw.
    power_modes: Option<crate::power_mode::PowerModes>,
    power_seen: Mutex<Option<crate::power_mode::Seen>>,
    /// Wakes the upload loop to try everything again.
    upload_again: Notify,
    /// The Bonjour advertisement, replaced when the name or the set-up state changes. None in development.
    advert: Mutex<Option<Advertisement>>,
    /// Port being advertised (0: not advertising).
    advert_port: u16,
    clock: MonotonicClock,
    started: Instant,
    trust: Mutex<TrustStore>,
    pairing: Mutex<PairingWindow>,
    watch: Mutex<LinkWatch>,
    session: Mutex<Option<Session>>,
    control: Mutex<Option<ActiveControl>>,
    helper: Mutex<Option<HelperLink>>,
    /// Pairing started by the host's `pair.request` (the code is drawn by the helper), and the limits on asking.
    pair_request: Mutex<PairRequestState>,
    last_text: Mutex<HashMap<StreamKind, MediaText>>,
    /// The helper's latest `device.levels`, repeated to a host that connects or starts a session later.
    levels: Mutex<Option<Message>>,
    /// `device.notice`s waiting for a host to be heard from.
    notices: Mutex<network::Notices>,
    /// The device is locked to the lab's network now (6.21).
    network_locked: AtomicBool,
    /// The last `device.network`, repeated to a host that connects.
    network_report: Mutex<Option<Message>>,
    net_requests: Mutex<Option<mpsc::UnboundedSender<NetRequest>>>,
    /// When the host link last said anything (`now_ms`).
    heard_ms: AtomicU64,
    /// The helper's latest `device.info`.
    info: Mutex<Option<SystemInfo>>,
    web: Mutex<Option<WebTest>>,
    limiter: Mutex<CommandLimiter>,
    /// Take control is on (the helper said `control.started`).
    taken_control: AtomicBool,
    media: broadcast::Sender<MediaItem>,
    /// What is taken and by what (`usage.rs`).
    held: usage::Flags,
    /// The capture streams the helper says are running.
    captured: Mutex<Vec<StreamKind>>,
    /// What the helper says that only a web session hears.
    live_says: mpsc::UnboundedSender<LiveSays>,
    bus: broadcast::Sender<Bus>,
    next_conn: AtomicU64,
    /// The set-up window shows the lab, and is told when it changes.
    lab_watched: AtomicBool,
    /// Where the helper's answer to a lab's request goes, by its `request_id`.
    care_wait: Mutex<Option<(String, mpsc::UnboundedSender<Message>)>>,
    /// The step of the running update, repeated to a host that reconnects during it.
    update_step: Mutex<Option<update::Phase>>,
    /// Wakes the confirmation of a freshly updated agent: a paired host got our hello.
    said_hello: Notify,
    /// The Mac app's way into a lab's session (`agent_mac.rs`).
    door: mac_run::Door,
    /// Connections that have not yet said who they are.
    strangers: Arc<tokio::sync::Semaphore>,
    /// How many of those each address has.
    strangers_from: Arc<mac_run::PerAddress>,
}

#[derive(Default)]
struct PairRequestState {
    /// The host that asked for the current window; only it may pair with that code, or cancel.
    requester_fp: Option<String>,
    card_shown: bool,
    /// Bumped on every request, so an expiry timer from an older request does nothing.
    generation: u64,
    limiter: RequestLimiter,
}

/// How the card for a host-requested pairing window ends.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum CardEnd {
    /// Gone at once (a new window replaced it).
    Hide,
    /// "Paired with ..." for a moment.
    Paired,
    /// "Pairing closed" for a moment (tries used up, timed out or cancelled).
    Closed,
}

/// A host that goes quiet for this long, during a session, ends it.
const LINK_LOSS_LIMIT_MS: u64 = 10_000;

/// Pure rule for the host link during a session: lost links are noticed by the 500 ms ticker and end the session
/// once, after `LINK_LOSS_LIMIT_MS`. A host that reconnects in time keeps the session.
#[derive(Debug, Default)]
struct LinkWatch {
    /// The certificate of the host that started the running session.
    owner: Option<String>,
    link_lost_at: Option<u64>,
}

impl LinkWatch {
    fn session_started(&mut self, owner: &str) {
        self.owner = Some(owner.to_string());
        self.link_lost_at = None;
    }
    fn session_ended(&mut self) {
        self.owner = None;
        self.link_lost_at = None;
    }
    fn link_lost(&mut self, now_ms: u64) {
        if self.owner.is_some() && self.link_lost_at.is_none() {
            self.link_lost_at = Some(now_ms);
        }
    }
    /// Only the session's own host counts: another paired host taking the free control slot must not keep a session
    /// (and its capture) running that nobody who started it is watching.
    fn link_restored(&mut self, host: &str) {
        if self.owner.as_deref() == Some(host) {
            self.link_lost_at = None;
        }
    }
    /// True once, when the session must end.
    fn tick(&mut self, now_ms: u64) -> bool {
        match self.link_lost_at {
            Some(at) if now_ms.saturating_sub(at) >= LINK_LOSS_LIMIT_MS => {
                self.owner = None;
                self.link_lost_at = None;
                true
            }
            _ => false,
        }
    }
}

#[cfg(unix)]
fn console_is_root() -> bool {
    use std::os::unix::fs::MetadataExt;
    std::fs::metadata("/dev/console").is_ok_and(|m| m.uid() == 0)
}

/// The sign-in screen: no one to run a helper for.
#[cfg(windows)]
fn console_is_root() -> bool {
    !crate::win::console_has_user()
}

fn log(msg: impl AsRef<str>) {
    // Not `eprintln!`: that panics when whoever read us is gone.
    let _ = std::io::Write::write_fmt(&mut std::io::stderr(), format_args!("[grlab] {}\n", msg.as_ref()));
}

impl Shared {
    fn now_ms(&self) -> u64 {
        self.started.elapsed().as_millis() as u64
    }

    fn this_mac(&self) -> bool {
        self.cfg.this_mac.is_some()
    }

    fn helper_connected(&self) -> bool {
        self.helper.lock().unwrap().is_some()
    }

    fn device_id(&self) -> String {
        self.device.lock().unwrap().device_id.clone()
    }

    fn device_name(&self) -> String {
        self.device.lock().unwrap().name.clone()
    }

    /// What the helper's set-up window needs to know: the name, and whether any host is paired.
    fn send_device_state(&self) {
        let paired = !self.trust.lock().unwrap().peers().is_empty();
        self.send_to_helper(&ToHelper::DeviceState { name: self.device_name(), paired });
    }

    /// (Re)publishes the Bonjour advertisement with the current name and set-up state.
    fn advertise(&self) {
        if self.advert_port == 0 {
            return;
        }
        let setup = self.permissions().is_some_and(|p| !p.required_allowed());
        let info = self.device.lock().unwrap().clone();
        let a = Advert { device_id: info.device_id, name: info.name, port: self.advert_port, setup };
        let mut slot = self.advert.lock().unwrap();
        slot.take(); // withdraw the old record before registering the new one
        match discovery::advertise(&a) {
            Ok(v) => *slot = Some(v),
            Err(e) => log(format!("could not advertise on the network: {e}")),
        }
    }

    /// Says the same advertisement again, with no goodbye first, so nobody sees it go. A host that has stopped asking
    /// often finds a laptop that slept.
    fn announce(&self) {
        if let Some(a) = self.advert.lock().unwrap().as_ref() {
            if let Err(e) = a.announce() {
                log(format!("could not announce on the network: {e}"));
            }
            return;
        }
        self.advertise();
    }

    /// Woke, or on a network again.
    fn network_back(&self) {
        self.announce();
        self.upload_again.notify_one();
    }

    /// The tester named this Mac in the set-up window.
    fn rename(&self, raw: &str) {
        let name = card_text(raw).trim().to_string();
        if name.is_empty() {
            return;
        }
        let changed = {
            let mut d = self.device.lock().unwrap();
            if d.name == name {
                false
            } else {
                d.name = name;
                if let Err(e) = d.save(&self.cfg.state) {
                    log(format!("could not save the new name: {e}"));
                }
                true
            }
        };
        if changed {
            self.advertise();
        }
        self.send_device_state();
    }

    fn permissions(&self) -> Option<Permissions> {
        self.helper.lock().unwrap().as_ref().and_then(|h| h.permissions)
    }

    /// `setup.show`, from the host or `grlab setup`: never during a session (the window would be in the recording).
    fn show_setup(&self) -> Result<(), (&'static str, &'static str)> {
        if self.real_session() {
            return Err(("session_active", "setup cannot show while a session is running"));
        }
        if self.send_to_helper(&ToHelper::SetupShow {}) { Ok(()) } else { Err(("helper_unavailable", "the session helper is not running on this device")) }
    }

    /// A host's session (or preview).
    fn session_id(&self) -> Option<String> {
        self.session.lock().unwrap().as_ref().filter(|s| !s.local).map(|s| s.id.clone())
    }

    /// The one place the picture of who is using this computer is gathered. `session` is what the session lock holds
    /// (nothing here takes it).
    fn usage<T>(&self, session: Option<&Session>, ask: impl FnOnce(usage::Use) -> T) -> T {
        ask(usage::Use {
            session: session.map(|s| usage::Session { local: s.local, preview: s.preview, host: &s.host_fp }),
            recording: self.recorder.is_recording(),
            web: self.held.web(),
            updating: self.held.updating(),
            installing: self.cfg.updater.as_ref().is_some_and(|u| u.busy()),
            caring: self.held.caring(),
        })
    }

    /// `usage`, of the session as it is now.
    fn usage_now<T>(&self, ask: impl FnOnce(usage::Use) -> T) -> T {
        self.usage(self.session.lock().unwrap().as_ref(), ask)
    }

    /// A host's test session is running: not a preview, not the recording's own capture.
    fn host_session(&self) -> bool {
        self.usage_now(|u| u.host_session())
    }

    fn real_session(&self) -> bool {
        self.usage_now(|u| u.real_session())
    }

    fn preview_session(&self) -> bool {
        self.usage_now(|u| u.preview())
    }

    /// Tells the helper what its menu bar item says, when that has changed (CR35).
    fn sync_indicator(&self) {
        let (session, host_records) = self.session.lock().unwrap().as_ref().map(|s| (s.streams.clone(), s.host_records)).unwrap_or_default();
        let captured: Vec<StreamKind> = self.captured.lock().unwrap().iter().copied().filter(|k| session.contains(k)).collect();
        // A lab's Mac session is watched from elsewhere, like a web session (CR35).
        let watched = self.held.web();
        let now = indicator::indicator(watched, self.recorder.take_now(), host_records, &captured);
        if let Some(h) = self.helper.lock().unwrap().as_mut().filter(|h| h.indicator != now) {
            let message = ToHelper::Indicator { state: now.state, streams: now.streams.clone(), unrecorded: now.unrecorded.clone() };
            if h.tx.send(Frame::Text(message.to_json())).is_ok() {
                h.indicator = now;
            }
        }
    }

    /// Windows: the service has no screen, so the helper keeps the display on (LA12). The Mac helper knows no `awake`.
    fn sync_awake(&self) {
        let on = crate::awake::display_held();
        if let Some(h) = self.helper.lock().unwrap().as_mut().filter(|h| h.awake != on) {
            if h.tx.send(Frame::Text(ToHelper::Awake { on }.to_json())).is_ok() {
                h.awake = on;
            }
        }
    }

    /// What kind of Mac is on the connection whose certificate is `fp`: paired, unless this computer is the control
    /// room's own. A Mac let in by a lab's permit never comes this way (`agent_mac.rs`).
    fn mac_kind(&self) -> who::Mac {
        if self.this_mac() {
            who::Mac::ThisMac
        } else {
            who::Mac::Paired
        }
    }

    /// Why the Mac on `fp` may only read now: the web, or another Mac by permit, has this computer.
    fn held_elsewhere(&self, fp: &str) -> Option<&'static str> {
        self.usage_now(|u| u.held_elsewhere(fp)).map(|_| "this device is in a lab's session")
    }

    /// The certificate of the Mac whose session is running, when it is not `fp`. It stays theirs while their link is
    /// down, until the session is over.
    fn session_of_another(&self, fp: &str) -> Option<String> {
        let session = self.session.lock().unwrap();
        session.as_ref().filter(|_| self.usage(session.as_ref(), |u| u.session_of_another(fp))).map(|s| s.host_fp.clone())
    }

    /// The link to the session's Mac is new or gone: what it said of recording goes with the old one.
    fn forget_host_records(&self) {
        if let Some(s) = self.session.lock().unwrap().as_mut() {
            s.host_records = None;
        }
    }

    /// `recording.state`, from the Mac on `fp`.
    fn host_records(&self, fp: &str, on: bool, want: crate::record::Want) -> Vec<Message> {
        match self.session.lock().unwrap().as_mut().filter(|s| !s.local && !s.preview && s.host_fp == fp) {
            Some(s) => {
                s.host_records = on.then_some(want);
                vec![]
            }
            None => vec![Message::error("no_session", "start a session first", false)],
        }
    }

    fn captured_now(&self, device: &str, running: bool) {
        let kind = [("screen", StreamKind::Screen), ("camera", StreamKind::Camera), ("mic", StreamKind::Mic), ("sound", StreamKind::Sound)].into_iter().find(|k| k.0 == device);
        if let Some((_, kind)) = kind {
            let mut captured = self.captured.lock().unwrap();
            captured.retain(|k| *k != kind);
            if running {
                captured.push(kind);
            }
        }
    }

    fn send_to_helper(&self, m: &ToHelper) -> bool {
        // A new capture has nothing running until the helper says so.
        if matches!(m, ToHelper::CaptureStart { .. } | ToHelper::CaptureStop {}) {
            self.captured.lock().unwrap().clear();
        }
        match self.helper.lock().unwrap().as_ref() {
            Some(h) => h.tx.send(Frame::Text(m.to_json())).is_ok(),
            None => false,
        }
    }

    /// `grlab pair`: a window with a code for the admin to read; replaces any window a host asked for.
    fn open_admin_window(&self) -> String {
        self.end_card(CardEnd::Hide);
        self.pair_request.lock().unwrap().requester_fp = None;
        let code = pairing::generate_code(&mut rand::thread_rng());
        self.pairing.lock().unwrap().open(self.now_ms(), code.clone());
        code
    }

    /// The window a host asked for has ended: tell the tester's screen how (the card shows "Paired with ..." or "Pairing
    /// closed" for a moment and then leaves; `Hide` takes it away at once).
    fn end_card(&self, how: CardEnd) {
        let mut st = self.pair_request.lock().unwrap();
        if st.card_shown {
            st.card_shown = false;
            st.requester_fp = None;
            drop(st);
            self.send_to_helper(&match how {
                CardEnd::Hide => ToHelper::PairingHide {},
                CardEnd::Paired => ToHelper::PairingUpdate { state: PairingState::Paired, tries_left: None },
                CardEnd::Closed => ToHelper::PairingUpdate { state: PairingState::Closed, tries_left: None },
            });
        }
    }

    /// A wrong code on the window a host asked for: the card shakes once and says how many tries are left.
    fn card_wrong_code(&self, tries_left: u32) {
        if self.pair_request.lock().unwrap().card_shown {
            self.send_to_helper(&ToHelper::PairingUpdate { state: PairingState::WrongCode, tries_left: Some(tries_left) });
        }
    }

    /// The pairing window closed for any reason other than expiry: stamp the time (cooldown) and end the card.
    fn pairing_closed(&self, how: CardEnd) {
        self.pairing.lock().unwrap().mark_closed(self.now_ms());
        self.end_card(how);
    }

    /// A helper is connected that can draw on the screen (so a pairing code can be shown there).
    fn display_available(&self) -> bool {
        self.helper.lock().unwrap().as_ref().is_some_and(|h| h.capabilities.overlay)
    }

    fn send_to_host(&self, m: Message) {
        if let Some(c) = self.control.lock().unwrap().as_ref() {
            let _ = c.tx.send(m);
        }
    }

    /// A web session's browser is not a paired host's business.
    fn tell_host_of_test(&self, m: Message) {
        if !self.held.web() {
            self.send_to_host(m);
        }
    }

    /// A session the energy mode may be changed for, and lasts for.
    fn in_a_session(&self) -> bool {
        self.usage(self.session.lock().unwrap().as_ref(), |u| u.in_a_session())
    }

    /// Reads the energy mode again, first putting the laptop's own back when no session runs. Runs `pmset`: off the runtime.
    fn power_tick(&self) {
        let Some(modes) = &self.power_modes else { return };
        if modes.changed() && !self.in_a_session() && !self.recorder.is_recording() && modes.restore() {
            log("power mode: the laptop's own is back");
        }
        self.power_said(modes.seen());
    }

    fn power_said(&self, seen: Option<crate::power_mode::Seen>) {
        let changed = std::mem::replace(&mut *self.power_seen.lock().unwrap(), seen.clone()) != seen;
        if changed {
            self.send_to_host(self.status_message());
            self.send_to_host(self.device_info());
        }
    }

    /// An answer to a command of the service's own: to the web session that asked, else to the host.
    fn answer(&self, m: Message) {
        match &m {
            Message::CommandResult(o) if o.request_id.starts_with("live-") => {
                let _ = self.live_says.send(LiveSays::Answer(m));
            }
            _ => self.send_to_host(m),
        }
    }

    fn levels(&self) -> Option<Message> {
        self.levels.lock().unwrap().clone()
    }

    fn status_message(&self) -> Message {
        Message::Status { helper_connected: self.helper_connected(), session_id: self.session_id(), permissions: self.permissions(), capabilities: self.capabilities() }
    }

    /// The command names this device supports now: the helper's, the service's own power commands, and `device.info`.
    fn capabilities(&self) -> Vec<String> {
        let mut all = self.helper.lock().unwrap().as_ref().map(|h| h.controls.clone()).unwrap_or_default();
        if self.cfg.power.is_some() {
            all.extend(control::SERVICE_COMMANDS.iter().filter(|c| control::power_command(c).is_some()).map(|s| s.to_string()));
        }
        if self.power_seen.lock().unwrap().is_some() {
            all.push("power.mode".into());
        }
        if self.cfg.network.is_some() && Policy::load(&self.cfg.state).keep_network_on {
            all.push(control::NETWORK_KEEPALIVE.to_string());
        }
        if self.network_locked.load(Ordering::SeqCst) {
            all.push(control::NETWORK_LOCK.to_string());
        }
        if self.network_report.lock().unwrap().is_some() {
            all.push(control::NETWORK_CONTROL.to_string());
        }
        if self.helper_connected() {
            all.push(control::RECORDING_STATE.to_string());
        }
        if self.this_mac() {
            all.retain(|c| this_mac::capability_allowed(c));
            all.push(this_mac::CAPABILITY.to_string());
        }
        all.sort();
        all.dedup();
        all
    }

    /// The helper's `device.info` with what only the service knows added.
    fn device_info(&self) -> Message {
        let mut info = self.info.lock().unwrap().clone().unwrap_or_default();
        if let Some(c) = self.control.lock().unwrap().as_ref() {
            info.controller = Some(c.host_name.clone());
            if let Some((name, mac)) = &c.interface {
                info.interface = Some(name.clone());
                info.mac = Some(mac.clone());
            }
        }
        info.control_active = Some(self.taken_control.load(Ordering::SeqCst));
        if let Some(seen) = self.power_seen.lock().unwrap().as_ref() {
            info.power_mode = Some(seen.mode.into());
            info.power_modes = Some(seen.modes.iter().map(|m| m.to_string()).collect());
        }
        // The console belongs to root while nobody is logged in (only then is there no helper to ask).
        info.at_login_window = Some(!self.helper_connected() && console_is_root());
        Message::DeviceInfo(Box::new(info))
    }

    /// A paired host's control link is up, and not over another interface (a cable) than the Wi-Fi.
    fn host_on(&self, wifi: &str) -> bool {
        self.control.lock().unwrap().as_ref().is_some_and(|c| c.interface.as_ref().is_none_or(|(name, _)| name == wifi))
    }

    fn host_heard_after(&self, ms: u64) -> bool {
        self.control.lock().unwrap().is_some() && self.heard_ms.load(Ordering::SeqCst) > ms
    }

    /// Kept until a host is heard from again: sent into a connection that died with the network it would be lost.
    fn take_notices(&self) -> Vec<Message> {
        self.notices.lock().unwrap().take(network::since_start())
    }

    fn keep_notice(&self, kind: &str, detail: String, off_seconds: u64) {
        // The detail names a Wi-Fi network: it goes to the host, never to the log.
        log(format!("network: {kind}"));
        self.notices.lock().unwrap().keep(network::since_start(), kind, detail, off_seconds);
    }

    fn set_taken_control(&self, on: bool) {
        if self.taken_control.swap(on, Ordering::SeqCst) != on {
            self.send_to_host(self.device_info());
        }
    }

    /// Ends the running session: capture off, media connections closed. Returns its id.
    fn end_session(&self, reason: EndReason) -> Option<String> {
        // A website test still has things to say: `session.stopped` follows them.
        let after = self.web.lock().unwrap().as_ref().filter(|w| w.control.is_some()).map(|w| w.after.clone());
        let id = self.session.lock().unwrap().as_ref()?.id.clone();
        let stopped = Message::SessionStopped { session_id: id.clone(), reason };
        if let Some(slot) = &after {
            *slot.lock().unwrap() = Some(stopped.clone());
        }
        self.stop_session()?;
        if after.is_none() {
            self.send_to_host(stopped);
        }
        Some(id)
    }

    fn web_state(&self, test_id: &str, state: &str, reason: Option<&str>) -> Message {
        Message::WebState { test_id: test_id.into(), state: state.into(), reason: reason.map(|r| r.chars().take(200).collect()) }
    }

    /// Ends the website test. A running one says its last events and `closed` itself; one still starting is told here.
    fn close_web(&self, how: web::Control) {
        let mut slot = self.web.lock().unwrap();
        let Some(w) = slot.take() else { return };
        match &w.control {
            // The forwarder sends the rest and then tells the helper to quit that Chrome.
            Some(c) => {
                let _ = c.send(how);
            }
            None => {
                drop(slot);
                self.send_to_helper(&ToHelper::WebQuit { test_id: w.test_id.clone() });
                self.send_to_host(self.web_state(&w.test_id, "closed", None));
            }
        }
    }

    /// `end_session` without telling the host. A take being recorded keeps its capture, started afresh as its own.
    fn stop_session(&self) -> Option<String> {
        let (sess, kept) = {
            let mut slot = self.session.lock().unwrap();
            let sess = slot.take()?;
            let kept = self.recorder.wanted().filter(|_| !sess.local && !sess.preview).map(record_run::own_session);
            slot.clone_from(&kept);
            (sess, kept)
        };
        self.close_web(web::Control::End);
        self.watch.lock().unwrap().session_ended();
        self.taken_control.store(false, Ordering::SeqCst);
        self.send_to_helper(&ToHelper::CaptureStop {});
        self.last_text.lock().unwrap().clear();
        self.recorder.session_ended();
        let _ = self.bus.send(Bus::SessionEnded);
        if let Some(own) = kept {
            self.start_own_capture(&own);
        }
        Some(sess.id)
    }

    #[allow(clippy::too_many_arguments)]
    fn start_capture_message(&self, id: &str, screen: bool, camera: bool, mic: bool, fps: Option<u32>, max_dimension: Option<u32>, preview: bool, sound: bool) -> ToHelper {
        ToHelper::CaptureStart { session_id: id.to_string(), screen, camera, mic, fps, max_dimension, agent_clock_us: self.clock.now_us(), preview, resume_after_user_stop: Policy::load(&self.cfg.state).resume_after_user_stop, sound }
    }
}

// ---- public handle ----

pub struct RunningAgent {
    shared: Arc<Shared>,
    pub local_addr: SocketAddr,
    pub fingerprint: String,
    pub device_id: String,
    pub device_name: String,
    shutdown: watch::Sender<bool>,
    tasks: Vec<JoinHandle<()>>,
}

impl RunningAgent {
    /// What to do with the system's sleep and wake notices, for the agent that watches them.
    pub fn power_notices(&self) -> Box<dyn Fn(crate::power::Notice) + Send + Sync> {
        let heard = crate::power::heard(self.shared.lab.clone(), |m| log(m));
        let shared = self.shared.clone();
        Box::new(move |notice| {
            heard(notice);
            if notice == crate::power::Notice::Woke {
                shared.network_back();
            }
        })
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PairingOffer {
    pub code: String,
    pub expires_in_ms: u64,
}

impl RunningAgent {
    /// Opens a 5-minute pairing window with a fresh 6-digit code (what `grlab pair` does).
    pub fn open_pairing(&self) -> PairingOffer {
        let code = self.shared.open_admin_window();
        PairingOffer { code, expires_in_ms: pairing::WINDOW_MS }
    }

    pub fn paired_hosts(&self) -> Vec<TrustedPeer> {
        self.shared.trust.lock().unwrap().peers().to_vec()
    }

    /// Forgets a host (by name, id or fingerprint) and cuts any live connection of it at once.
    pub fn unpair(&self, query: &str) -> Vec<TrustedPeer> {
        unpair(&self.shared, query)
    }

    pub fn is_pairing_open(&self) -> bool {
        self.shared.pairing.lock().unwrap().is_open(self.shared.now_ms())
    }

    pub async fn shutdown(self) {
        let _ = self.shutdown.send(true);
        let _ = self.shared.bus.send(Bus::Shutdown);
        for t in self.tasks {
            t.abort();
        }
        self.shared.advert.lock().unwrap().take();
        self.shared.end_card(CardEnd::Hide);
        // The loop that puts the energy mode back was stopped before it could.
        let shared = self.shared.clone();
        let _ = tokio::task::spawn_blocking(move || shared.power_modes.as_ref().is_some_and(|m| m.restore())).await;
        // A named pipe goes away with its listener; there is no file to remove.
        #[cfg(unix)]
        let _ = std::fs::remove_file(&self.shared.cfg.helper_socket);
        #[cfg(unix)]
        let _ = std::fs::remove_file(&self.shared.cfg.admin_socket);
    }
}

fn unpair(shared: &Shared, query: &str) -> Vec<TrustedPeer> {
    let gone = {
        let mut t = shared.trust.lock().unwrap();
        let gone = t.remove(query);
        if !gone.is_empty() {
            if let Err(e) = t.save() {
                log(format!("saving trust store failed: {e}"));
            }
        }
        gone
    };
    for p in &gone {
        let _ = shared.bus.send(Bus::Revoked(p.fingerprint.clone()));
    }
    if !gone.is_empty() {
        shared.send_device_state();
    }
    gone
}

pub async fn start(mut cfg: AgentConfig) -> Result<RunningAgent> {
    std::fs::create_dir_all(&cfg.state.root)?;
    if cfg.this_mac.is_some() {
        // Loopback only, whatever was asked for, and nothing that touches power, the software or the network.
        cfg.bind.addr.set_ip(std::net::Ipv4Addr::LOCALHOST.into());
        cfg.advertise = false;
        cfg.updater = None;
        cfg.power = None;
        cfg.network = None;
        cfg.lab = None;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            std::fs::set_permissions(&cfg.state.root, std::fs::Permissions::from_mode(0o700))?;
        }
    }
    let device = DeviceInfo::load_or_create(&cfg.state, cfg.device_name.as_deref())?;
    let identity = Identity::load_or_create(&cfg.state.root, "greenroom-lab-agent")?;
    let trust = match &cfg.this_mac {
        // Exactly this host: whatever a trust file says is neither read nor written.
        Some(host) => TrustStore::only(&cfg.state.trust_file(), host.clone()),
        None => TrustStore::load(&cfg.state.trust_file())?,
    };

    let version = cfg.updater.as_ref().map_or_else(|| env!("CARGO_PKG_VERSION").to_string(), |u| u.current_version.clone());
    let lab = cfg.lab.clone().and_then(|client| match LabService::new(client, &identity, cfg.state.lab_file()) {
        // The Lab Mac app can connect by a permit (macOS laptops only, PROTOCOL.md 18).
        Ok(l) if cfg!(target_os = "macos") => Some(Arc::new(l.running(&version).for_mac_hosts(&identity.fingerprint, &device.device_id))),
        Ok(l) => Some(Arc::new(l.running(&version))),
        Err(e) => {
            log(format!("labs are off: {e}"));
            None
        }
    });

    let clock = MonotonicClock::new();
    let recorder = record_run::recorder(&cfg, clock);

    let (media, _) = broadcast::channel(MEDIA_QUEUE);
    let (bus, _) = broadcast::channel(64);
    let listener = transport::bind_listener(&cfg.bind)?;
    let local_addr = listener.local_addr()?;
    let (live_says, live_hears) = mpsc::unbounded_channel();
    let shared = Arc::new(Shared {
        cfg: cfg.clone(),
        identity: identity.clone(),
        lab,
        device: Mutex::new(device.clone()),
        power_modes: cfg.energy.clone().filter(|_| cfg!(target_os = "macos")).map(|r| crate::power_mode::PowerModes::new(r, cfg.state.root.join("power-mode.json"))),
        power_seen: Mutex::default(),
        advert: Mutex::new(None),
        advert_port: if cfg.advertise { local_addr.port() } else { 0 },
        upload_again: Notify::new(),
        recorder: recorder.clone(),
        clock,
        started: Instant::now(),
        trust: Mutex::new(trust),
        pairing: Mutex::new(PairingWindow::default()),
        watch: Mutex::new(LinkWatch::default()),
        session: Mutex::new(None),
        control: Mutex::new(None),
        helper: Mutex::new(None),
        pair_request: Mutex::new(PairRequestState::default()),
        last_text: Mutex::new(HashMap::new()),
        levels: Mutex::new(None),
        notices: Default::default(),
        network_locked: AtomicBool::new(false),
        network_report: Mutex::new(None),
        net_requests: Mutex::new(None),
        heard_ms: AtomicU64::new(0),
        info: Mutex::new(None),
        web: Mutex::new(None),
        limiter: Mutex::new(CommandLimiter::default()),
        taken_control: AtomicBool::new(false),
        media,
        held: Default::default(),
        captured: Mutex::default(),
        live_says,
        bus,
        next_conn: AtomicU64::new(1),
        care_wait: Mutex::new(None),
        lab_watched: AtomicBool::new(false),
        update_step: Mutex::new(None),
        said_hello: Notify::new(),
        door: Default::default(),
        strangers: Arc::new(tokio::sync::Semaphore::new(mac_run::MAX_STRANGERS)),
        strangers_from: Arc::default(),
    });

    // TLS: the handshake admits any host certificate (a host asks for a code with `pair.request` before any window is
    // open). Everything after it is decided per message: only the `pair` stream is served to a host that is not
    // paired, and it is rate limited. The pinned mutual TLS is what protects traffic on a shared network.
    let authoriser: transport::Authoriser = Arc::new(|_fp| true);
    let tls = tokio_rustls::TlsAcceptor::from(transport::server_config(&identity, authoriser)?);

    let weak = Arc::downgrade(&shared);
    recorder.on_auto_stop(move || {
        if let Some(shared) = weak.upgrade() {
            shared.release_capture();
        }
    });
    // Takes a crash or a power cut left are finished now.
    if cfg.this_mac.is_none() {
        std::thread::spawn(move || {
            recorder.finish_pending();
        });
    }

    // Bonjour, on the normal network.
    shared.advertise();

    let (shutdown_tx, shutdown_rx) = watch::channel(false);
    let mut tasks = Vec::new();

    // Accept loop.
    {
        let shared = shared.clone();
        let mut stop = shutdown_rx.clone();
        tasks.push(tokio::spawn(async move {
            loop {
                tokio::select! {
                    _ = stop.changed() => break,
                    r = listener.accept() => {
                        let Ok((tcp, peer)) = r else { continue };
                        let Some(here) = shared.strangers_from.take(peer.ip()) else {
                            log(format!("connection from {peer} dropped: too many from there are waiting"));
                            continue;
                        };
                        let Ok(unknown) = shared.strangers.clone().try_acquire_owned() else {
                            log(format!("connection from {peer} dropped: too many are waiting to say who they are"));
                            continue;
                        };
                        let shared = shared.clone();
                        let tls = tls.clone();
                        if let Err(e) = transport::keep_alive(&tcp) {
                            log(format!("no keepalive for {peer}: {e}"));
                        }
                        tokio::spawn(async move {
                            if let Err(e) = handle_connection(shared, tls, tcp, peer, (unknown, here)).await {
                                log(format!("connection from {peer}: {e}"));
                            }
                        });
                    }
                }
            }
        }));
    }

    // Helper socket.
    {
        let l = helper_ipc::listen(&cfg.helper_socket)?;
        if cfg.helper_uid != helper_ipc::current_uid() {
            if let Err(e) = helper_ipc::give_to_uid(&cfg.helper_socket, cfg.helper_uid) {
                log(format!("could not hand the helper socket to uid {}: {e}", cfg.helper_uid));
            }
        }
        let shared = shared.clone();
        if shared.power_modes.is_some() {
            tasks.push(tokio::spawn(power_loop(shared.clone(), shutdown_rx.clone())));
        }
        tasks.push(tokio::spawn(helper_accept_loop(shared, l)));
    }

    // Admin socket (pair, status, unpair).
    {
        let l = helper_ipc::listen_admin(&cfg.admin_socket)?;
        let shared = shared.clone();
        tasks.push(tokio::spawn(admin_loop(shared, l)));
    }

    // "Here", to the lab this computer is in; nothing is sent while it is in none.
    if let Some(lab) = shared.lab.clone() {
        let (asks_tx, asks) = mpsc::unbounded_channel();
        let seen = shared.clone();
        #[cfg(any(target_os = "macos", windows))]
        tasks.push(tokio::spawn(live_run::live_loop(shared.clone(), lab.clone(), live_hears, shutdown_rx.clone())));
        #[cfg(not(any(target_os = "macos", windows)))]
        drop(live_hears);
        tasks.push(tokio::spawn(reach_loop(shared.clone(), lab.clone(), shutdown_rx.clone())));
        tasks.push(tokio::spawn(care_run::care_loop(shared.clone(), lab.clone(), asks, shutdown_rx.clone())));
        tasks.push(tokio::spawn(lab_run::watch_loop(shared.clone(), lab.clone(), shutdown_rx.clone())));
        if shared.cfg.this_mac.is_none() {
            tasks.push(tokio::spawn(upload_loop(shared.clone(), lab.clone(), shutdown_rx.clone())));
        }
        tasks.push(tokio::spawn(lab.here_loop(shutdown_rx.clone(), |m| log(m), Arc::new(move || care_run::health(&seen)), asks_tx)));
    }

    // Comms watchdog: Wi-Fi switched off, disabled or dropped is put back (6.21).
    if let Some(keeper) = cfg.network.clone() {
        let (tx, rx) = mpsc::unbounded_channel();
        *shared.net_requests.lock().unwrap() = Some(tx);
        tasks.push(tokio::spawn(network_loop(shared.clone(), keeper, rx, shutdown_rx.clone())));
    }

    // Bonjour again every minute; that and the uploads at once when this computer's addresses change.
    {
        let shared = shared.clone();
        tasks.push(tokio::spawn(async move {
            let mut t = tokio::time::interval(NETWORK_LOOK);
            let (mut last, mut looks) = (addresses(), 0u32);
            loop {
                t.tick().await;
                looks += 1;
                let now = addresses();
                if now != last && !now.is_empty() {
                    shared.network_back();
                } else if looks % ANNOUNCE_EVERY == 0 {
                    shared.announce();
                }
                last = now;
            }
        }));
    }

    // The tester's menu bar item follows what is true, whatever changed it.
    {
        let shared = shared.clone();
        tasks.push(tokio::spawn(async move {
            let mut t = tokio::time::interval(Duration::from_millis(200));
            loop {
                t.tick().await;
                shared.sync_indicator();
                if cfg!(windows) {
                    shared.sync_awake();
                }
            }
        }));
    }

    // Link watchdog: a host that stays silent for 10 s ends the session (nobody is watching the screen any more).
    {
        let shared = shared.clone();
        tasks.push(tokio::spawn(async move {
            let mut t = tokio::time::interval(Duration::from_millis(500));
            loop {
                t.tick().await;
                if shared.watch.lock().unwrap().tick(shared.now_ms()) {
                    log("host link silent for 10 s: session ended");
                    shared.end_session(EndReason::HostLinkLost);
                }
            }
        }));
    }

    // The first start after an update: confirm once we have greeted a host or stayed up for a while, so that a
    // version that dies on start is rolled back by the watchdog.
    if let Some(env) = cfg.updater.clone().filter(|e| e.awaits_confirmation()) {
        let shared = shared.clone();
        tasks.push(tokio::spawn(async move {
            tokio::select! {
                _ = shared.said_hello.notified() => {}
                _ = tokio::time::sleep(env.settle) => {}
            }
            let _ = tokio::task::spawn_blocking(move || env.confirm()).await;
        }));
    }

    log(format!("listening on {local_addr}, device {}", device.device_id));
    Ok(RunningAgent {
        shared,
        local_addr,
        fingerprint: identity.fingerprint.clone(),
        device_id: device.device_id,
        device_name: device.name,
        shutdown: shutdown_tx,
        tasks,
    })
}

// ---- keeping the network on, and on the lab's (6.21) ----

/// How often the lock's own settings are looked at again, so one removed by hand comes back.
const LOCK_CHECK: Duration = Duration::from_secs(30);

/// One `networksetup` / `netsh` call; what it said, or why it failed.
async fn run_action(keeper: &NetworkKeeper, action: network::Action) -> Result<String, String> {
    let tool = keeper.tool.clone();
    let (program, args) = action.command();
    // The action, and what the system says of it, name the network: neither is logged.
    let word = action.word();
    log(format!("network: {word}"));
    let said = tokio::task::spawn_blocking(move || tool.run(program, &args)).await.map_err(|e| e.to_string()).and_then(|r| r);
    match &said {
        // `networksetup` reports some failures (a join, above all) in words with a success status.
        Ok(said) if !said.trim().is_empty() => log(format!("network: {word} said something")),
        Err(_) => log(format!("network: {word} failed")),
        _ => {}
    }
    if matches!(action, network::Action::PowerOff(_)) {
        // Give the radio a moment to go down before it is switched back on.
        tokio::time::sleep(Duration::from_secs(2)).await;
    }
    said
}

fn unix_now() -> u64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_secs())
}

async fn network_loop(shared: Arc<Shared>, keeper: NetworkKeeper, mut requests: mpsc::UnboundedReceiver<NetRequest>, mut stop: watch::Receiver<bool>) {
    #[cfg(unix)]
    let mut watchdog = network::Watchdog::default();
    #[cfg(windows)]
    let mut watchdog = network::Watchdog::joining_while_off();
    let mut ticks = tokio::time::interval(keeper.interval);
    ticks.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
    let settle = keeper.settle.as_secs();
    let mut lock = netlock::LockRecord::load(&shared.cfg.state);
    let mut checked: Option<(netlock::LabNetwork, Instant)> = None;
    let mut told = String::new();
    let mut saved: Option<(Vec<String>, Instant)> = None;
    // The network the device is on and since when (`now_ms`); a host must be heard after that to be "there".
    let mut on: (Option<String>, u64) = (None, 0);
    let mut switched_at = 0;
    loop {
        let request = tokio::select! {
            _ = stop.changed() => break,
            Some(request) = requests.recv() => Some(request),
            _ = ticks.tick() => None,
        };
        let policy = Policy::load(&shared.cfg.state);
        let paired = !shared.trust.lock().unwrap().peers().is_empty();
        let tool = keeper.tool.clone();
        let state = tokio::task::spawn_blocking(move || network::observe(tool.as_ref())).await.ok().flatten();
        let current = state.as_ref().and_then(netlock::LabNetwork::of);
        let name = current.as_ref().map(|c| c.name().to_string());
        if name != on.0 {
            on = (name, shared.now_ms());
        }
        if let Some(s) = &state {
            if saved.as_ref().is_none_or(|(_, at)| at.elapsed() >= LOCK_CHECK) {
                let (tool, device) = (keeper.tool.clone(), s.device.clone());
                let list = tokio::task::spawn_blocking(move || network::saved_networks(tool.as_ref(), &device)).await.unwrap_or_default();
                saved = Some((list, Instant::now()));
            }
        }

        // What the observer asked for. A switch is only written down here; the join waits for the lock to be lifted.
        let mut switch_to: Option<String> = None;
        match request {
            _ if !paired => {}
            Some(NetRequest::Allow(seconds)) => lock.allow(&shared.cfg.state, unix_now(), seconds),
            Some(NetRequest::LockNow) => lock.lock_now(&shared.cfg.state, unix_now()),
            Some(NetRequest::Switch(to)) => {
                if !saved.as_ref().is_some_and(|(list, _)| list.contains(&to)) {
                    shared.keep_notice(network::NETWORK_SWITCH_FAILED, format!("{to} is not a saved network on this device"), 0);
                } else if current.as_ref().is_some_and(|c| c.name() == to) {
                    shared.keep_notice(network::NETWORK_SWITCHED, format!("Already on {to}"), 0);
                } else if state.is_none() {
                    shared.keep_notice(network::NETWORK_SWITCH_FAILED, "The Wi-Fi on this device cannot be read".into(), 0);
                } else {
                    lock.begin_switch(&shared.cfg.state, unix_now(), settle, &to, current.clone());
                    switched_at = shared.now_ms();
                    switch_to = Some(to);
                }
            }
            None => {}
        }

        // The lab network is where a paired host last reached this device; while locked it stays what it was.
        let mut changes = Vec::new();
        if !paired {
            lock.forget(&shared.cfg.state);
        } else if let Some(s) = &state {
            if switch_to.is_none() {
                let since = if lock.probation.as_ref().is_some_and(|p| p.to.is_some()) { on.1.max(switched_at) } else { on.1 };
                let host = netlock::Host { heard: shared.host_heard_after(since), on_wifi: shared.host_on(&s.device) };
                changes = lock.advance(&shared.cfg.state, unix_now(), settle, s.joined, current.as_ref(), host);
            }
            if !lock.holding() && lock.returning.is_none() && (lock.lab.is_none() || !policy.lock_network) && shared.host_on(&s.device) {
                lock.learn(&shared.cfg.state, s);
            }
        }
        let target = lock.lab.clone().filter(|_| paired && policy.lock_network && !lock.holding());

        // The layer that prevents a switch; without a lock, whatever it changed is put back.
        let due = match &target {
            Some(lab) => checked.as_ref().is_none_or(|(l, at)| l != lab || at.elapsed() >= LOCK_CHECK),
            None => lock.changed_something(),
        };
        // Locking needs the Wi-Fi's name; unlocking goes ahead even when the Wi-Fi cannot be read.
        if due && (target.is_none() || state.is_some()) {
            let device = state.as_ref().map(|s| s.device.clone()).unwrap_or_default();
            let (tool, dir, lab) = (keeper.tool.clone(), shared.cfg.state.clone(), target.clone());
            let mut record = lock.clone();
            if let Ok((record, result)) = tokio::task::spawn_blocking(move || {
                let result = match &lab {
                    Some(lab) => record.apply(&dir, tool.as_ref(), &device, lab),
                    None => record.release(&dir, tool.as_ref()),
                };
                (record, result)
            })
            .await
            {
                lock = record;
                checked = target.clone().map(|lab| (lab, Instant::now()));
                let why = result.err().unwrap_or_default();
                if why != told {
                    if !why.is_empty() {
                        log("network lock: it could not be applied");
                    }
                    told = why;
                }
            }
        }

        let device = state.as_ref().map(|s| s.device.clone()).unwrap_or_default();
        if let Some(to) = switch_to {
            // Close the link first, so the host hears it go and looks for the device at once.
            let _ = shared.bus.send(Bus::Switching);
            tokio::time::sleep(Duration::from_millis(200)).await;
            let said = run_action(&keeper, network::Action::Join { device: device.clone(), ssid: to.clone() }).await;
            // The host's time to follow starts once the device has moved.
            switched_at = shared.now_ms();
            lock.restart_clock(&shared.cfg.state, unix_now(), settle);
            if said.map_or(true, |said| network::join_refused(&said)) {
                shared.keep_notice(network::NETWORK_SWITCH_FAILED, format!("Could not join {to}"), 0);
                if let Some(back) = lock.switch_refused(&shared.cfg.state) {
                    let _ = run_action(&keeper, network::Action::Join { device: device.clone(), ssid: back.name().to_string() }).await;
                }
            }
            shared.advertise();
        }
        let failed = changes.iter().any(|c| matches!(c, netlock::Change::SwitchFailed(_) | netlock::Change::Back { .. }));
        for change in changes {
            match change {
                netlock::Change::Switched(to) => shared.keep_notice(network::NETWORK_SWITCHED, format!("Switched to {to}"), 0),
                netlock::Change::SwitchFailed(to) => {
                    shared.keep_notice(network::NETWORK_SWITCH_FAILED, format!("Lab could not reach it on {to}; going back"), 0)
                }
                netlock::Change::Join(back) => {
                    let _ = run_action(&keeper, network::Action::Join { device: device.clone(), ssid: back }).await;
                    shared.advertise();
                }
                netlock::Change::Back { tried, on } => {
                    watchdog.clear_outage();
                    shared.keep_notice(network::NETWORK_SWITCHED_BACK, format!("Back on {on} after trying {tried}"), 0);
                }
            }
        }

        // Tell the host what the Wi-Fi is like now.
        let report = state.as_ref().map(|_| Message::DeviceNetwork {
            ssid: on.0.clone(),
            saved: saved.as_ref().map(|(list, _)| list.clone()).unwrap_or_default(),
            locked: target.is_some(),
            allowed_until: lock.allowed_until,
            lab_ssid: lock.lab.as_ref().map(|l| l.name().to_string()),
        });
        let before = shared.capabilities();
        shared.network_locked.store(target.is_some(), Ordering::SeqCst);
        let changed = {
            let mut last = shared.network_report.lock().unwrap();
            let changed = report.is_some() && *last != report;
            if changed {
                *last = report.clone();
            }
            changed
        };
        if shared.capabilities() != before {
            shared.send_to_host(shared.status_message());
        }
        if let (true, Some(report)) = (changed, report) {
            shared.send_to_host(report);
        }

        let Some(state) = state else { continue };
        // While the tester may change the Wi-Fi, or a change is being tried, nothing is put back.
        if lock.holding() || (!policy.keep_network_on && target.is_none()) {
            watchdog.step(0, &Default::default(), false);
            continue;
        }
        let mut step = watchdog.step_locked(shared.started.elapsed().as_secs(), &state, policy.keep_network_on, target.as_ref().map(|l| l.name()));
        // macOS hides the network's name; the agent reads it from the known-networks file, which can lag. While a host
        // is connected the Mac is evidently on a working network, so a "wrong network" there only gets the gentle join
        // (a no-op when it is already on the lab network), never a Wi-Fi restart that would drop the observer.
        if cfg!(target_os = "macos") && target.is_some() && state.joined && shared.control.lock().unwrap().is_some() {
            step.actions.retain(|a| !matches!(a, network::Action::PowerOff(_) | network::Action::PowerOn(_)));
        }
        for action in step.actions {
            let _ = run_action(&keeper, action).await;
        }
        if let Some(restored) = step.restored.filter(|_| lock.returning.is_none() && !failed) {
            shared.keep_notice(restored.kind, restored.detail, restored.off_seconds);
            shared.advertise();
        }
    }
}

// ---- a TLS connection from a host ----

type Tls = tokio_rustls::server::TlsStream<TcpStream>;

/// The most a host that is not yet known may send in one message.
const FIRST_MAX_BYTES: usize = 16 * 1024;

/// One message from a host that has not yet said who it is, or is pairing.
async fn recv_timeout<R: AsyncRead + Unpin>(r: &mut R, secs: Duration) -> io::Result<Option<Frame>> {
    match tokio::time::timeout(secs, read_frame_max(r, FIRST_MAX_BYTES)).await {
        Ok(r) => r,
        Err(_) => Err(io::Error::new(io::ErrorKind::TimedOut, "timed out waiting for a message")),
    }
}

async fn send_msg<W: AsyncWrite + Unpin>(w: &mut W, m: &Message) -> io::Result<()> {
    write_within(w, &Frame::Text(m.to_json())).await
}

async fn handle_connection(shared: Arc<Shared>, tls: tokio_rustls::TlsAcceptor, tcp: TcpStream, peer: std::net::SocketAddr, unknown: (tokio::sync::OwnedSemaphorePermit, mac_run::Stranger)) -> Result<()> {
    tcp.set_nodelay(true).ok();
    let mut stream: Tls = tokio::time::timeout(HANDSHAKE_TIMEOUT, tls.accept(tcp)).await.map_err(|_| anyhow!("TLS handshake timed out"))??;
    let fp = transport::peer_fingerprint(stream.get_ref().1).ok_or_else(|| anyhow!("no client certificate"))?;

    let peer_ip = peer.ip();
    let first = recv_timeout(&mut stream, FIRST_MESSAGE_TIMEOUT).await?;
    let open = match first {
        Some(Frame::Text(t)) => Message::from_json(&t).map_err(|_| anyhow!("unreadable first message"))?,
        _ => return Err(anyhow!("first message must be text")),
    };
    let Message::Open { v, stream: kind, host_id, host_name, session_id, permit } = open else {
        send_msg(&mut stream, &Message::error("expected_open", "the first message must be open", true)).await.ok();
        return Err(anyhow!("first message was not open"));
    };
    if v != PROTOCOL_VERSION {
        send_msg(&mut stream, &Message::error("version", &format!("this agent speaks protocol {PROTOCOL_VERSION}"), true)).await.ok();
        return Ok(());
    }
    if kind == StreamKind::Pair {
        if shared.this_mac() {
            // Its message is read first, so closing does not reset the connection under the answer.
            let _ = recv_timeout(&mut stream, PAIR_STEP_TIMEOUT).await;
            refuse_pair(&mut stream, this_mac::CODE).await;
            return Ok(());
        }
        return handle_pair(shared, stream, fp, peer_ip, host_id, host_name).await;
    }
    // A Mac app with a good permit for the lab's session is a member of it, paired or not (PROTOCOL.md 18). Without one
    // a certificate must have paired.
    let member = permit.as_deref().map(|p| shared.door_admits(&fp, p));
    let paired = shared.trust.lock().unwrap().contains(&fp);
    let member = match member {
        Some(Ok(permit)) => Some(permit),
        Some(Err(refused)) if !paired => {
            send_msg(&mut stream, &refused).await.ok();
            return Ok(());
        }
        None if !paired => {
            send_msg(&mut stream, &Message::error("not_paired", "this host is not paired with this device", true)).await.ok();
            return Ok(());
        }
        _ => None,
    };
    drop(unknown);
    if shared.this_mac() && !who::stream(kind).may(who::Mac::ThisMac) {
        send_msg(&mut stream, &Message::error(this_mac::CODE, this_mac::REASON, true)).await.ok();
        stream.shutdown().await.ok();
        return Ok(());
    }
    let session_id = match &member {
        // A member's streams name the lab's session, and need its control connection.
        Some(_) if kind != StreamKind::Control && session_id != shared.door_session(&fp) => {
            send_msg(&mut stream, &Message::error("no_session", "no such session or stream", true)).await.ok();
            return Ok(());
        }
        _ => session_id,
    };
    match kind {
        StreamKind::Control => match member {
            Some(permit) => mac_run::handle_member(shared, stream, fp, permit).await,
            None => handle_control(shared, stream, fp, card_text(&host_name)).await,
        },
        StreamKind::Talk => handle_talk(shared, stream, fp, session_id).await,
        StreamKind::Screen | StreamKind::Camera | StreamKind::Mic | StreamKind::Sound => handle_media_out(shared, stream, fp, kind, session_id).await,
        StreamKind::Pair => unreachable!(),
    }
}

// ---- pairing ----

/// What a host may do on a `pair` stream: ask for a code (`pair.request`), withdraw the ask (`pair.cancel`), or run the
/// SPAKE2 exchange with the code it was shown (`pair.spake`).
async fn handle_pair(shared: Arc<Shared>, mut stream: Tls, host_fp: String, peer: std::net::IpAddr, host_id: String, host_name: String) -> Result<()> {
    let first = match recv_timeout(&mut stream, PAIR_STEP_TIMEOUT).await? {
        Some(Frame::Text(t)) => Message::from_json(&t).map_err(|_| anyhow!("unreadable pairing message"))?,
        _ => return Err(anyhow!("connection closed before the first pairing message")),
    };
    match first {
        Message::PairRequest { host_name: shown_name, host_fingerprint } => handle_pair_request(shared, stream, host_fp, peer, shown_name, host_fingerprint).await,
        Message::PairCancel {} => handle_pair_cancel(shared, stream, host_fp).await,
        spake @ Message::PairSpake { .. } => handle_pair_attempt(shared, stream, host_fp, host_id, host_name, spake).await,
        _ => {
            send_msg(&mut stream, &Message::PairFailed { reason: "protocol".into(), tries_left: 0 }).await.ok();
            Ok(())
        }
    }
}

/// The text the tester sees: no control characters, at most 60 characters.
fn card_text(s: &str) -> String {
    s.chars().filter(|c| !c.is_control()).take(60).collect::<String>().trim().to_string()
}

async fn refuse_pair(stream: &mut Tls, reason: &str) {
    send_msg(stream, &Message::PairFailed { reason: reason.into(), tries_left: 0 }).await.ok();
    stream.flush().await.ok();
    stream.shutdown().await.ok();
}

/// `pair.request`: open the window ourselves and have the helper draw the code on the tester's screen. The code is not
/// sent to the host.
async fn handle_pair_request(shared: Arc<Shared>, mut stream: Tls, host_fp: String, peer: std::net::IpAddr, shown_name: String, claimed_fp: String) -> Result<()> {
    let name = card_text(&shown_name);
    log(format!("pair request from {peer}"));
    if claimed_fp != host_fp {
        log("pair request refused: the host claimed a different certificate than it presented");
        refuse_pair(&mut stream, "protocol").await;
        return Ok(());
    }
    // Nobody unknown puts a card over a session or a recording.
    if shared.usage_now(|u| u.in_use()) {
        log(format!("pair request from {peer} refused: this computer is in use"));
        refuse_pair(&mut stream, "busy").await;
        return Ok(());
    }
    let now = shared.now_ms();
    let (reason, generation) = {
        let mut st = shared.pair_request.lock().unwrap();
        let mut w = shared.pairing.lock().unwrap();
        let open = w.is_open(now);
        // The host that asked for the open window may ask again (a fresh code, fresh tries); everyone else waits.
        let same_host = open && st.requester_fp.as_deref() == Some(host_fp.as_str());
        let closed_at = w.closed_at_ms();
        let held_by_other_host = open && !same_host && st.requester_fp.is_some();
        match st.limiter.check(peer, now, held_by_other_host, closed_at) {
            Err(r) => (Some(r.reason()), 0),
            Ok(()) if open && !same_host && st.requester_fp.is_none() => (Some("no_display"), 0), // `grlab pair` is showing a code: type that one
            Ok(()) if !shared.display_available() => (Some("no_display"), 0),
            Ok(()) => {
                let code = pairing::generate_code(&mut rand::thread_rng());
                w.open(now, code.clone());
                st.requester_fp = Some(host_fp.clone());
                st.generation += 1;
                st.card_shown = true;
                let expires_at = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0) + pairing::WINDOW_MS / 1000;
                let shown = shared.send_to_helper(&ToHelper::PairingShow { code, host_name: name.clone(), expires_at });
                if !shown {
                    w.close();
                    w.mark_closed(now);
                    st.requester_fp = None;
                    st.card_shown = false;
                    (Some("no_display"), 0)
                } else {
                    (None, st.generation)
                }
            }
        }
    };
    if let Some(r) = reason {
        log(format!("pair request from {peer} refused: {r}"));
        refuse_pair(&mut stream, r).await;
        return Ok(());
    }
    // If nobody pairs, the window runs out; take the card down then (the helper also counts down on its own).
    {
        let shared = shared.clone();
        tokio::spawn(async move {
            tokio::time::sleep(Duration::from_millis(pairing::WINDOW_MS + 500)).await;
            let current = shared.pair_request.lock().unwrap().generation == generation;
            if current {
                shared.end_card(CardEnd::Closed);
            }
        });
    }
    log(format!("pair request from {peer} accepted: the code is on this device's screen"));
    send_msg(&mut stream, &Message::PairWaiting { expires_in_s: pairing::WINDOW_MS / 1000 }).await.ok();
    stream.flush().await.ok();
    stream.shutdown().await.ok();
    Ok(())
}

/// `pair.cancel`: only the host that asked for the window can close it.
async fn handle_pair_cancel(shared: Arc<Shared>, mut stream: Tls, host_fp: String) -> Result<()> {
    let mine = shared.pair_request.lock().unwrap().requester_fp.as_deref() == Some(host_fp.as_str());
    if mine {
        shared.pairing.lock().unwrap().close();
        shared.pairing_closed(CardEnd::Closed);
        log("pairing cancelled by the host; the code is off the screen");
    }
    stream.shutdown().await.ok();
    Ok(())
}

async fn handle_pair_attempt(shared: Arc<Shared>, mut stream: Tls, host_fp: String, host_id: String, host_name: String, first: Message) -> Result<()> {
    // A window a host asked for belongs to that host: another host's guesses neither count nor get through.
    let requester = shared.pair_request.lock().unwrap().requester_fp.clone();
    if requester.is_some_and(|fp| fp != host_fp) {
        refuse_pair(&mut stream, "busy").await;
        return Ok(());
    }
    let attempt = shared.pairing.lock().unwrap().begin_attempt(shared.now_ms());
    let code = match attempt {
        Ok(c) => c,
        Err(r) => {
            send_msg(&mut stream, &Message::PairFailed { reason: r.reason().into(), tries_left: 0 }).await.ok();
            return Ok(());
        }
    };
    let result = pair_exchange(&shared, &mut stream, &code, &host_fp, first).await;
    let ok = result.is_ok();
    let outcome = shared.pairing.lock().unwrap().finish_attempt(ok);
    match (ok, outcome) {
        (true, _) => {
            {
                let mut t = shared.trust.lock().unwrap();
                t.add(TrustedPeer {
                    fingerprint: host_fp.clone(),
                    id: host_id.chars().take(64).collect(),
                    name: host_name.chars().take(60).collect(),
                    paired_at: std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0),
                });
                t.save()?;
            }
            shared.pairing_closed(CardEnd::Paired);
            log("paired with a host");
            shared.send_device_state();
            send_msg(&mut stream, &Message::PairPaired { device_id: shared.device_id().clone() }).await.ok();
        }
        (false, pairing::Outcome::WrongCode { tries_left }) => {
            log(format!("pairing failed: {}", result.unwrap_err()));
            shared.card_wrong_code(tries_left);
            send_msg(&mut stream, &Message::PairFailed { reason: "wrong_code".into(), tries_left }).await.ok();
        }
        (false, _) => {
            shared.pairing_closed(CardEnd::Closed);
            log("pairing failed; window closed");
            send_msg(&mut stream, &Message::PairFailed { reason: "window_closed".into(), tries_left: 0 }).await.ok();
        }
    }
    stream.flush().await.ok();
    stream.shutdown().await.ok();
    Ok(())
}

async fn next_text(stream: &mut Tls) -> Result<Message> {
    match recv_timeout(stream, PAIR_STEP_TIMEOUT).await? {
        Some(Frame::Text(t)) => Message::from_json(&t).map_err(|_| anyhow!("unreadable pairing message")),
        _ => Err(anyhow!("connection closed during pairing")),
    }
}

/// Runs the agent side of the SPAKE2 exchange. Ok only when the host proved the code and the
/// certificates, and acknowledged ours.
async fn pair_exchange(shared: &Shared, stream: &mut Tls, code: &str, observed_host_fp: &str, first: Message) -> Result<()> {
    let b64 = base64::engine::general_purpose::STANDARD;
    let Message::PairSpake { spake: host_spake_b64, fingerprint: claimed, .. } = first else {
        return Err(anyhow!("expected pair.spake"));
    };
    if claimed != observed_host_fp {
        return Err(anyhow!("host claimed a different certificate than it presented"));
    }
    let host_spake = b64.decode(host_spake_b64)?;
    let spake = Spake::start(Role::Agent, code);
    let agent_spake = spake.outbound.clone();
    send_msg(
        stream,
        &Message::PairSpake {
            spake: b64.encode(&agent_spake),
            fingerprint: shared.identity.fingerprint.clone(),
            device_id: Some(shared.device_id().clone()),
            name: Some(shared.device_name()),
        },
    )
    .await?;
    let key = spake.finish(&host_spake)?;
    let t = Transcript { host_fingerprint: observed_host_fp, agent_fingerprint: &shared.identity.fingerprint, spake_host: &host_spake, spake_agent: &agent_spake };
    let Message::PairConfirm { mac } = next_text(stream).await? else { return Err(anyhow!("expected pair.confirm")) };
    if !pairing::verify_confirm(&key, Role::Host, &t, &mac) {
        return Err(anyhow!("host confirmation did not verify (wrong code or wrong certificate)"));
    }
    send_msg(stream, &Message::PairConfirm { mac: pairing::confirm_mac(&key, Role::Agent, &t) }).await?;
    let Message::PairDone {} = next_text(stream).await? else { return Err(anyhow!("expected pair.done")) };
    Ok(())
}

// ---- control ----

async fn handle_control(shared: Arc<Shared>, stream: Tls, fp: String, host_name: String) -> Result<()> {
    let interface = stream.get_ref().0.local_addr().ok().and_then(|a| control::interface_of(a.ip()));
    let conn_id = shared.next_conn.fetch_add(1, Ordering::Relaxed);
    // No idle sleep while a control room is linked: a sleeping Mac drops off the network. The display is the session's.
    let _awake = crate::awake::hold_system();
    let (mut rd, mut wr) = tokio::io::split(stream);
    let (out_tx, mut out_rx) = mpsc::unbounded_channel::<Message>();
    let kick = Arc::new(Notify::new());

    // One active control connection: the same host replaces its old one, another host is turned away.
    let holder = {
        let mut c = shared.control.lock().unwrap();
        let theirs = shared.session_of_another(&fp).map(|owner| shared.trust.lock().unwrap().peers().iter().find(|p| p.fingerprint == owner).map_or_else(|| "another Mac".to_string(), |p| card_text(&p.name)));
        match c.as_ref() {
            Some(old) if old.fp != fp => Some(old.host_name.clone()),
            _ if theirs.is_some() => theirs,
            other => {
                if let Some(old) = other {
                    old.kick.notify_one();
                }
                // Before the new link's media can open, so only the old ones hear it.
                let _ = shared.bus.send(Bus::LinkReset(fp.clone()));
                *c = Some(ActiveControl { conn_id, fp: fp.clone(), tx: out_tx.clone(), kick: kick.clone(), host_name, interface });
                shared.forget_host_records();
                None
            }
        }
    };
    if let Some(holder) = holder {
        let busy = Message::Error { code: "busy".into(), message: "another host is controlling this device".into(), fatal: true, holder: Some(holder) };
        send_msg(&mut wr, &busy).await.ok();
        return Ok(());
    }
    shared.watch.lock().unwrap().link_restored(&fp);

    // The reader runs on its own so the select below only waits on cancel-safe channels.
    let (in_tx, mut in_rx) = mpsc::unbounded_channel::<io::Result<Option<(Frame, u64)>>>();
    let clock = shared.clock;
    let reader = tokio::spawn(async move {
        loop {
            match read_frame(&mut rd).await {
                Ok(Some(f)) => {
                    let t2 = clock.now_us();
                    if in_tx.send(Ok(Some((f, t2)))).is_err() {
                        break;
                    }
                }
                Ok(None) => {
                    let _ = in_tx.send(Ok(None));
                    break;
                }
                Err(e) => {
                    let _ = in_tx.send(Err(e));
                    break;
                }
            }
        }
    });

    let mut bus = shared.bus.subscribe();
    let hello = Message::Hello {
        v: PROTOCOL_VERSION,
        device_id: shared.device_id(),
        name: shared.device_name(),
        os: std::env::consts::OS.into(),
        agent_version: env!("CARGO_PKG_VERSION").into(),
        helper_connected: shared.helper_connected(),
        session_id: shared.session_id(),
        clock_us: shared.clock.now_us(),
        permissions: shared.permissions(),
        capabilities: shared.capabilities(),
    };
    let mut result: Result<()> = send_msg(&mut wr, &hello).await.map_err(Into::into);
    if result.is_ok() {
        shared.said_hello.notify_one();
        // An update in progress, or one that failed (or was rolled back) while nobody was listening.
        let step = *shared.update_step.lock().unwrap();
        if let Some(step) = step {
            result = send_msg(&mut wr, &Message::AgentUpdateProgress { step: step.wire().into() }).await.map_err(Into::into);
        } else if let Some(reason) = shared.cfg.updater.as_ref().and_then(|e| e.take_failure()) {
            result = send_msg(&mut wr, &Message::AgentUpdateFailed { reason }).await.map_err(Into::into);
        }
    }
    if result.is_ok() {
        if let Some(levels) = shared.levels() {
            result = send_msg(&mut wr, &levels).await.map_err(Into::into);
        }
    }
    if result.is_ok() {
        result = send_msg(&mut wr, &shared.device_info()).await.map_err(Into::into);
    }
    let report = shared.network_report.lock().unwrap().clone();
    if let (true, Some(report)) = (result.is_ok(), report) {
        result = send_msg(&mut wr, &report).await.map_err(Into::into);
    }
    let web = shared.web.lock().unwrap().as_ref().map(|w| shared.web_state(&w.test_id, if w.open { "open" } else { "opening" }, None));
    if let (true, Some(web)) = (result.is_ok(), web) {
        result = send_msg(&mut wr, &web).await.map_err(Into::into);
    }
    let mut last_rx_ms = shared.now_ms();
    let mut silent = false;
    let mut watchdog = tokio::time::interval(Duration::from_millis(250));

    while result.is_ok() {
        tokio::select! {
            _ = watchdog.tick() => {
                if link_silent(shared.now_ms(), last_rx_ms, shared.cfg.link_silence_limit) {
                    send_msg(&mut wr, &Message::error("silent", "no message from the host; treating the link as lost", true)).await.ok();
                    silent = true;
                    break;
                }
            }
            _ = kick.notified() => {
                send_msg(&mut wr, &Message::error("replaced", "another connection from this host took over", true)).await.ok();
                break;
            }
            b = bus.recv() => match b {
                Ok(Bus::Revoked(f)) if f == fp => {
                    send_msg(&mut wr, &Message::error("unpaired", "this host was unpaired", true)).await.ok();
                    break;
                }
                Ok(Bus::MacEnded(f)) if f == fp => {
                    send_msg(&mut wr, &Message::error("access_ended", "the lab no longer lets this Mac in", true)).await.ok();
                    break;
                }
                Ok(Bus::Shutdown | Bus::Switching) => break,
                _ => {}
            },
            out = out_rx.recv() => {
                let Some(m) = out else { break };
                result = send_msg(&mut wr, &m).await.map_err(Into::into);
            }
            inb = in_rx.recv() => match inb {
                None | Some(Ok(None)) => break,
                Some(Err(e)) => { result = Err(e.into()); }
                Some(Ok(Some((Frame::Text(t), t2)))) => {
                    last_rx_ms = shared.now_ms();
                    shared.heard_ms.store(last_rx_ms, Ordering::SeqCst);
                    let replies = on_control_text(&shared, &fp, &t, t2);
                    for reply in replies {
                        if let Err(e) = send_msg(&mut wr, &reply).await { result = Err(e.into()); break; }
                    }
                }
                Some(Ok(Some((Frame::Binary(_), _)))) => {
                    last_rx_ms = shared.now_ms();
                    result = send_msg(&mut wr, &Message::error("bad_message", "the control stream carries text only", false)).await.map_err(Into::into);
                }
            },
        }
    }

    reader.abort();
    // Only the current connection counts as the host link.
    let mut c = shared.control.lock().unwrap();
    if c.as_ref().map(|c| c.conn_id) == Some(conn_id) {
        *c = None;
        drop(c);
        shared.forget_host_records();
        // A silent link was lost when it went quiet, not when we noticed.
        let lost_at = if silent { last_rx_ms } else { shared.now_ms() };
        shared.watch.lock().unwrap().link_lost(lost_at);
        if silent {
            let _ = shared.bus.send(Bus::LinkReset(fp.clone()));
        }
        // A preview has nobody to show it to: it ends now. With a session running, the 10 s rule decides; without one
        // nothing should stay held for a host that left.
        if shared.preview_session() {
            shared.stop_session();
        }
        if shared.session_id().is_none() {
            shared.send_to_helper(&ToHelper::HostGone {});
        }
    }
    result
}

/// One text message from the host on the control stream; the messages to send back, in order.
fn on_control_text(shared: &Arc<Shared>, fp: &str, text: &str, t2: u64) -> Vec<Message> {
    let msg = match Message::from_json(text) {
        Ok(m) => m,
        Err(_) => {
            let known_json = serde_json::from_str::<serde_json::Value>(text).ok().and_then(|v| v["type"].as_str().map(str::to_string));
            return vec![match known_json {
                Some(t) => Message::error("unknown_type", &format!("unknown or malformed message: {t}"), false),
                None => Message::error("bad_message", "not a JSON message with a type", false),
            }];
        }
    };
    // Who may send it at all (`who.rs`), and then a command by its name; one nobody knows is answered by `run_command`.
    let mac = shared.mac_kind();
    let (mut senders, mut does) = who::message(&msg);
    if let Message::Command(req) = &msg {
        (senders, does) = control::command(&req.name).unwrap_or((senders, does));
    }
    if !senders.may(mac) {
        return vec![match (mac, senders, &msg) {
            (who::Mac::ThisMac, _, Message::Command(req)) => CommandOutcome::failed(req, this_mac::CODE, this_mac::REASON),
            (who::Mac::ThisMac, ..) => Message::error(this_mac::CODE, this_mac::REASON, false),
            (_, who::Who::Nobody, _) => Message::error("unknown_type", "this message is not accepted from a host", false),
            (_, _, Message::Command(req)) => CommandOutcome::failed(req, "not_allowed", "A lab session cannot do that."),
            _ => Message::error("not_allowed", "a lab session cannot do that", false),
        }];
    }
    if let Some(why) = shared.held_elsewhere(fp) {
        if does != who::Does::Reads {
            return vec![match &msg {
                Message::Command(req) => CommandOutcome::failed(req, "busy", why),
                Message::AgentUpdate { .. } => Message::AgentUpdateFailed { reason: "A session is running on this device. Try again when it ends.".into() },
                _ => Message::error("session_active", why, false),
            }];
        }
    }
    // Commands answer with `command.result`, so the host can match a refusal to what it asked for.
    let msg = match msg {
        Message::Command(req) => return run_command(shared, *req),
        other => other,
    };
    if let Err(why) = msg.validate() {
        return vec![Message::error("invalid", &why, false)];
    }
    match msg {
        Message::ClockPing { id, t1 } => {
            let mut replies = vec![Message::ClockPong { id, t1, t2, t3: shared.clock.now_us() }];
            replies.extend(shared.take_notices()); // a ping proves the link works
            replies
        }
        Message::ClockPong { .. } => vec![],
        m @ (Message::NetworkAllowChanges { .. } | Message::NetworkSwitch { .. }) => {
            let request = match m {
                Message::NetworkAllowChanges { off: true, .. } => NetRequest::LockNow,
                Message::NetworkAllowChanges { minutes, .. } => NetRequest::Allow(u64::from(minutes.unwrap_or(0)) * 60),
                Message::NetworkSwitch { ssid } => NetRequest::Switch(ssid),
                _ => return vec![],
            };
            let sent = shared.net_requests.lock().unwrap().as_ref().is_some_and(|tx| tx.send(request).is_ok());
            if sent { vec![] } else { vec![Message::error("invalid", "this device does not control its Wi-Fi", false)] }
        }
        Message::SessionStart { session_id, screen, camera, mic, fps, max_dimension, preview, sound } => {
            let mut replies = start_session(shared, session_id, screen, camera, mic, fps, max_dimension, preview, sound);
            if matches!(replies.last(), Some(Message::SessionStarted { .. })) {
                replies.extend(shared.levels());
            }
            replies
        }
        // No session needed: the observer may set a laptop up before one starts.
        m @ (Message::DeviceSetVolume { .. } | Message::DeviceSetBrightness { .. } | Message::DeviceSetBluetooth { .. }) => {
            if shared.send_to_helper(&ToHelper::Forward { message: m }) { vec![] } else { vec![Message::error("helper_unavailable", "the session helper is not running on this device", false)] }
        }
        Message::SessionStop { session_id } => {
            if shared.session_id().as_deref() == Some(session_id.as_str()) {
                // end_session already tells the host (session.stopped) through the control channel.
                shared.end_session(EndReason::HostStopped);
                vec![]
            } else {
                vec![Message::error("no_session", "that session is not running", false)]
            }
        }
        Message::RecordingState { on, screen, camera, mic, sound } => shared.host_records(fp, on, crate::record::Want { screen, camera, mic, sound }),
        Message::AgentUpdate { version, url, sha256 } => start_update(shared, update::Request { version, url, sha256 }),
        Message::WebOpen { test_id, url, salt } => open_web(shared, test_id, url, salt),
        Message::WebClose { test_id } => {
            let running = shared.web.lock().unwrap().as_ref().is_some_and(|w| w.test_id == test_id);
            if running {
                shared.close_web(web::Control::End);
                vec![]
            } else {
                vec![shared.web_state(&test_id, "closed", None)]
            }
        }
        Message::ControlEnd { .. } => {
            shared.set_taken_control(false);
            forward_to_helper(shared, msg)
        }
        m @ (Message::ControlStart { .. }
        | Message::TalkOn {}
        | Message::TalkOff {}
        | Message::MarkBegin { .. }
        | Message::MarkPoints { .. }
        | Message::MarkEnd { .. }
        | Message::MarkErase { .. }
        | Message::MarkClear {}
        | Message::PointerMove { .. }
        | Message::PointerClick { .. }
        | Message::PointerHide {}
        | Message::ControlClick { .. }
        | Message::ControlMove { .. }
        | Message::ControlScroll { .. }
        | Message::ControlKey { .. }
        | Message::GazeCalibrate { .. }) => forward_to_helper(shared, m),
        // Identify needs the helper's overlay, not a session: it is how the observer finds which laptop is which before one starts.
        Message::Identify { tester_label } => {
            let sent = shared.send_to_helper(&ToHelper::Identify { device_name: card_text(&shared.device_name()), tester_label: card_text(&tester_label) });
            if sent { vec![] } else { vec![Message::error("helper_unavailable", "the session helper is not running on this device", false)] }
        }
        Message::SetupShow {} => match shared.show_setup() {
            Ok(()) => vec![],
            Err((code, text)) => vec![Message::error(code, text, false)],
        },
        // Answered above: a command and a renewed permit, and what no Mac may send.
        Message::Command(_)
        | Message::Permit { .. }
        | Message::Open { .. }
        | Message::Hello { .. }
        | Message::Error { .. }
        | Message::Status { .. }
        | Message::PairSpake { .. }
        | Message::PairConfirm { .. }
        | Message::PairDone {}
        | Message::PairPaired { .. }
        | Message::PairRequest { .. }
        | Message::PairWaiting { .. }
        | Message::PairCancel {}
        | Message::PairFailed { .. }
        | Message::AgentUpdateProgress { .. }
        | Message::AgentUpdateFailed { .. }
        | Message::SessionStarted { .. }
        | Message::SessionStopped { .. }
        | Message::ControlStarted { .. }
        | Message::ControlDenied { .. }
        | Message::InputEvent { .. }
        | Message::GazeCalibrated { .. }
        | Message::GazeSkipped { .. }
        | Message::WebState { .. }
        | Message::WebEvent { .. }
        | Message::ActivityEvent(_)
        | Message::DeviceConnected { .. }
        | Message::DeviceLost { .. }
        | Message::DeviceNotice { .. }
        | Message::DeviceNetwork { .. }
        | Message::DeviceLevels { .. }
        | Message::CommandResult(_)
        | Message::TestProgress(_)
        | Message::DeviceInfo(_) => vec![],
    }
}

/// `command`: check it, then run it here (power) or pass it to the helper. A refusal is answered at once; otherwise
/// whoever does the work answers. Command text and clipboard contents are never logged.
fn run_command(shared: &Arc<Shared>, req: CommandRequest) -> Vec<Message> {
    run_command_from(shared, req, false)
}

/// `run_command` for the web session's own, which may do what a Mac may not while it runs.
fn run_command_from(shared: &Arc<Shared>, req: CommandRequest, web: bool) -> Vec<Message> {
    if !control::request_id_ok(&req.request_id) {
        return vec![Message::error("invalid", "request_id must be 1 to 64 characters", false)];
    }
    let name = req.name.as_str();
    let no = |code: &str, why: &str| vec![CommandOutcome::failed(&req, code, why)];
    // Before anything else, so a command this agent has never heard of is refused the same way.
    if shared.this_mac() && !this_mac::command_allowed(name) {
        return no(this_mac::CODE, this_mac::REASON);
    }
    if !control::COMMANDS.contains(&name) {
        return no("unsupported", "This agent does not know that command.");
    }
    if let Err(why) = control::check_args(&req) {
        return no("invalid", &why);
    }
    let destructive = control::DESTRUCTIVE.contains(&name);
    if destructive && !req.confirm.as_deref().is_some_and(control::confirm_ok) {
        return no("confirm_required", "This needs a confirm token of 8 to 128 characters.");
    }
    if control::SESSION_ONLY.contains(&name) && !shared.host_session() {
        return no("no_session", "Start a session first.");
    }
    // Stopping the recording is for the person to choose; nothing ends it from outside.
    if control::ENDS_RECORDING.contains(&name) && shared.recorder.is_recording() {
        return no("busy", "This computer is recording. Stop the recording first.");
    }
    if destructive || control::ENDS_RECORDING.contains(&name) {
        if shared.usage_now(|u| u.command_refused(web)).is_some() {
            return no("busy", "A lab session has this computer.");
        }
    }
    let service = control::SERVICE_COMMANDS.contains(&name);
    if !service && !shared.helper_connected() {
        return no("helper_unavailable", "The session helper is not running on this device.");
    }
    if !shared.capabilities().iter().any(|c| c == name) {
        return no("unsupported", "This device cannot do that.");
    }
    {
        let mut limiter = shared.limiter.lock().unwrap();
        if !limiter.allow(name, shared.now_ms()) {
            return no("rate_limited", "Too many requests. Try again in a few seconds.");
        }
        if destructive && !limiter.use_confirm(req.confirm.as_deref().unwrap_or_default()) {
            return no("confirm_reused", "That confirmation was already used.");
        }
    }
    log(format!("command {name}"));
    if name == "power.mode" {
        if !shared.in_a_session() {
            return no("no_session", "Start a session first.");
        }
        let shared = shared.clone();
        tokio::task::spawn_blocking(move || {
            let Some(modes) = &shared.power_modes else { return };
            let done = modes.set(req.mode.as_deref().unwrap_or_default());
            shared.power_said(modes.seen());
            shared.answer(match done {
                Ok(()) => Message::CommandResult(Box::new(CommandOutcome { request_id: req.request_id, name: req.name, ok: true, ..Default::default() })),
                Err("unsupported") => CommandOutcome::failed(&req, "unsupported", "This device cannot do that."),
                Err(code) => CommandOutcome::failed(&req, code, "The system refused the request."),
            });
        });
        return vec![];
    }
    if service {
        let (Some(runner), Some(command)) = (shared.cfg.power.clone(), control::power_command(name)) else {
            return no("unsupported", "This device cannot do that.");
        };
        let shared = shared.clone();
        tokio::task::spawn_blocking(move || {
            let ran = runner.0.lock().unwrap().run(&command);
            let reply = match ran {
                Ok(o) if o.success => Message::CommandResult(Box::new(CommandOutcome { request_id: req.request_id, name: req.name, ok: true, ..Default::default() })),
                _ => CommandOutcome::failed(&req, "failed", "The system refused the request."),
            };
            shared.answer(reply);
        });
        return vec![];
    }
    let failed = CommandOutcome::failed(&req, "helper_unavailable", "The session helper is not running on this device.");
    if shared.send_to_helper(&ToHelper::Forward { message: Message::Command(Box::new(req)) }) { vec![] } else { vec![failed] }
}

/// For `grlab install` and `uninstall`, which stop the running service: an error while it is recording. A service that
/// is not there, or does not answer, is recording nothing that stopping it could lose more of.
pub async fn refuse_while_recording(socket: &std::path::Path) -> Result<(), String> {
    let answer = tokio::time::timeout(Duration::from_secs(5), admin_request(socket, "status", None)).await;
    let recording = answer.ok().and_then(Result::ok).and_then(|r| r.data).is_some_and(|d| d["recording"] == true);
    if recording {
        return Err("This computer is recording. Stop the recording first (grlab record stop), then run this again.".into());
    }
    Ok(())
}

/// `agent.update`: refuse at once what can be refused, else run the update on its own thread and report each step.
/// (Only a paired host reaches the control stream.)
fn start_update(shared: &Arc<Shared>, req: update::Request) -> Vec<Message> {
    log(format!("update to {:?} asked for", req.version));
    let refuse = |reason: String| {
        log(format!("update refused: {reason}"));
        vec![Message::AgentUpdateFailed { reason }]
    };
    let env = shared.cfg.updater.clone();
    if let Err(why) = env.as_ref().map_or_else(|| update::check_asked_release(&req), |e| e.check_asked(&req)) {
        return refuse(why);
    }
    // A preview never stands in the way of an update.
    if env.is_some() && shared.preview_session() {
        shared.end_session(EndReason::Replaced);
    }
    {
        let session = shared.session.lock().unwrap();
        // A preview was ended above; whatever holds the capture now is in the way.
        let refused = shared.usage(session.as_ref(), |u| u.update_refused());
        if refused == Some(usage::Taken::Session) {
            return refuse("A session is running on this device. Try again when it ends.".into());
        }
        if env.is_none() {
            return refuse("This agent is not installed as a service, so it cannot update itself.".into());
        }
        if refused == Some(usage::Taken::Caring) {
            return refuse("The lab is restarting or resetting this device. Try again shortly.".into());
        }
        if !shared.held.take_update() {
            return refuse("An update is already being applied on this device.".into());
        }
    }
    let env = env.expect("checked above");
    let shared = shared.clone();
    tokio::task::spawn_blocking(move || {
        let mut at = None;
        let result = env.apply_asked(
            &req,
            &mut |step| {
                at = Some(step);
                *shared.update_step.lock().unwrap() = Some(step);
                shared.send_to_host(Message::AgentUpdateProgress { step: step.wire().into() });
            },
            &|| Ok(()),
        );
        *shared.update_step.lock().unwrap() = None;
        shared.held.update_over();
        if let Err(reason) = result {
            if let Some(lab) = &shared.lab {
                let code = care_run::update_reason(at, &reason);
                lab.with_care(None, |l, _| l.set_update_failed(code, lab.version()));
            }
            let heard = shared.control.lock().unwrap().as_ref().is_some_and(|c| c.tx.send(Message::AgentUpdateFailed { reason: reason.clone() }).is_ok());
            if !heard {
                env.record_failure(&reason);
            }
        }
    });
    vec![]
}

fn forward_to_helper(shared: &Arc<Shared>, m: Message) -> Vec<Message> {
    match shared.session.lock().unwrap().as_ref() {
        None => return vec![Message::error("no_session", "start a session first", false)],
        Some(s) if s.local => return vec![Message::error("no_session", "start a session first", false)],
        // In a preview nothing is drawn on, asked of or typed into the tester's Mac; talking to them is allowed.
        Some(s) if s.preview && !matches!(m, Message::TalkOn {} | Message::TalkOff {} | Message::ControlEnd { .. }) => {
            return vec![Message::error("no_session", "a preview is not a session: start a session first", false)];
        }
        Some(_) => {}
    }
    if !shared.send_to_helper(&ToHelper::Forward { message: m }) {
        return vec![Message::error("helper_unavailable", "the session helper is not running on this device", false)];
    }
    vec![]
}

fn open_web(shared: &Arc<Shared>, test_id: String, url: String, salt: String) -> Vec<Message> {
    if !shared.host_session() {
        return vec![Message::error("no_session", "start a session first", false)];
    }
    if !shared.capabilities().iter().any(|c| c == "web") {
        return vec![Message::error("unsupported", "this device cannot test a website", false)];
    }
    launch_web(shared, test_id, url, salt)
}

/// Asks the helper for a Chrome of its own and drives it; the reply is what a host is told.
fn launch_web(shared: &Arc<Shared>, test_id: String, url: String, salt: String) -> Vec<Message> {
    {
        let mut slot = shared.web.lock().unwrap();
        if let Some(w) = slot.as_ref() {
            return vec![if w.test_id == test_id {
                shared.web_state(&test_id, if w.open { "open" } else { "opening" }, None)
            } else {
                shared.web_state(&test_id, "failed", Some("Another website test is already running on this computer."))
            }];
        }
        *slot = Some(WebTest { test_id: test_id.clone(), url, salt, open: false, control: None, after: Arc::default() });
    }
    if !shared.send_to_helper(&ToHelper::WebLaunch { test_id: test_id.clone() }) {
        shared.web.lock().unwrap().take();
        return vec![shared.web_state(&test_id, "failed", Some("The session helper is not running on this computer."))];
    }
    let (watched, id) = (shared.clone(), test_id.clone());
    tokio::spawn(async move {
        tokio::time::sleep(WEB_LAUNCH_LIMIT).await;
        web_failed(&watched, &id, "Chrome did not start in time.");
    });
    vec![shared.web_state(&test_id, "opening", None)]
}

/// The test never got as far as running.
fn web_failed(shared: &Shared, test_id: &str, reason: &str) {
    {
        let mut slot = shared.web.lock().unwrap();
        if !slot.as_ref().is_some_and(|w| w.test_id == test_id && w.control.is_none()) {
            return;
        }
        slot.take();
    }
    shared.send_to_helper(&ToHelper::WebQuit { test_id: test_id.into() });
    shared.tell_host_of_test(shared.web_state(test_id, "failed", Some(reason)));
}

/// The helper's Chrome is up: drive it, and pass on what happens until it is over.
fn web_launched(shared: &Arc<Shared>, test_id: String, port: u16) {
    let (options, control_rx, after) = {
        let mut slot = shared.web.lock().unwrap();
        // A helper asked twice answers twice.
        if slot.as_ref().is_some_and(|w| w.test_id == test_id && w.control.is_some()) {
            return;
        }
        let Some(w) = slot.as_mut().filter(|w| w.test_id == test_id) else {
            // Nobody wants it any more.
            drop(slot);
            shared.send_to_helper(&ToHelper::WebQuit { test_id });
            return;
        };
        let (tx, rx) = mpsc::unbounded_channel();
        w.control = Some(tx);
        let options = web::Options { url: w.url.clone(), salt: w.salt.clone(), clock: shared.clock, recorder: web::RECORDER.to_string(), timing: Default::default() };
        (options, rx, w.after.clone())
    };
    let link = options.url.clone();
    let (out_tx, mut out) = mpsc::unbounded_channel();
    tokio::spawn(web::run(port, options, control_rx, out_tx));
    let shared = shared.clone();
    tokio::spawn(async move {
        while let Some(o) = out.recv().await {
            let (state, reason) = match o {
                web::Out::Event(e) => {
                    shared.recorder.web(&test_id, &link, &e);
                    shared.tell_host_of_test(Message::WebEvent { test_id: test_id.clone(), e });
                    continue;
                }
                web::Out::Open => {
                    if let Some(w) = shared.web.lock().unwrap().as_mut().filter(|w| w.test_id == test_id) {
                        w.open = true;
                    }
                    ("open", None)
                }
                web::Out::Closed(reason) => ("closed", reason),
                web::Out::Failed(reason) => ("failed", Some(reason)),
            };
            let over = state != "open";
            if over {
                shared.recorder.web_ended();
                let mut slot = shared.web.lock().unwrap();
                if slot.as_ref().is_some_and(|w| w.test_id == test_id) {
                    slot.take();
                }
                drop(slot);
                shared.send_to_helper(&ToHelper::WebQuit { test_id: test_id.clone() });
            }
            shared.tell_host_of_test(shared.web_state(&test_id, state, reason.as_deref()));
            if over {
                if let Some(m) = after.lock().unwrap().take() {
                    shared.send_to_host(m);
                }
                break;
            }
        }
    });
}

#[allow(clippy::too_many_arguments)]
fn start_session(
    shared: &Arc<Shared>,
    id: String,
    screen: bool,
    camera: bool,
    mic: bool,
    fps: Option<u32>,
    max_dimension: Option<u32>,
    preview: bool,
    sound: bool,
) -> Vec<Message> {
    let (host_fp, conn) = match shared.control.lock().unwrap().as_ref() {
        Some(c) => (c.fp.clone(), c.conn_id),
        None => return vec![],
    };
    let running = shared.session.lock().unwrap().as_mut().map(|c| {
        // Its own host on a newer link: what an older link left running is not in the way.
        let left_over = c.host_fp == host_fp && c.conn != conn;
        if left_over && c.id == id && c.preview == preview {
            c.conn = conn;
        }
        (c.id.clone(), c.preview, c.streams.clone(), left_over, c.local)
    });
    if shared.held.web() {
        return vec![Message::error("session_active", "this device is in a session run from the web", false)];
    }
    // A recording holds the capture: a host takes it over if it asks for all that is being recorded.
    let taking_over = running.as_ref().is_some_and(|r| r.4);
    if taking_over {
        let hears = sound && shared.capabilities().iter().any(|c| c == "system_audio");
        if preview || !shared.recorder.wanted().is_none_or(|w| record_run::covers(w, screen, camera, mic, hears)) {
            return vec![Message::error("session_active", "this device is recording", false)];
        }
    }
    let mut replaces = false;
    if let Some((cur, cur_preview, streams, left_over, _)) = running.filter(|r| !r.4) {
        if cur == id && cur_preview == preview {
            return vec![Message::SessionStarted { session_id: id, streams, t_agent_us: shared.clock.now_us() }];
        }
        // Only a preview gives way, and only to a real session or to another preview.
        if !cur_preview && !left_over {
            return vec![Message::error("session_active", "another session is running on this device", false)];
        }
        replaces = true;
    }
    if !shared.helper_connected() {
        return vec![Message::error("helper_unavailable", "the session helper is not running on this device", false)];
    }
    // An older helper would ignore the flag and log input, so it never gets a preview.
    if preview && !shared.capabilities().iter().any(|c| c == "preview") {
        return vec![Message::error("unsupported", "this device cannot show a preview", false)];
    }
    let (screen, camera, mic, fps, max_dimension) = if preview {
        let fps = fps.unwrap_or(control::PREVIEW_DEFAULT_FPS).clamp(1, control::PREVIEW_MAX_FPS);
        let side = max_dimension.unwrap_or(control::PREVIEW_DEFAULT_DIMENSION).min(control::PREVIEW_MAX_DIMENSION);
        (true, false, false, Some(fps), Some(side))
    } else {
        (screen, camera, mic, fps, max_dimension)
    };
    // Only a helper that says it can, and never in a preview.
    let sound = sound && !preview && shared.capabilities().iter().any(|c| c == "system_audio");
    // The old preview goes first, and the host hears it before `session.started`.
    let mut replies = Vec::new();
    if replaces {
        if let Some(old) = shared.stop_session() {
            replies.push(Message::SessionStopped { session_id: old, reason: EndReason::Replaced });
        }
    }
    // Held until the session is stored, so an update or a lab's request cannot slip in between.
    let mut session = shared.session.lock().unwrap();
    match shared.usage(session.as_ref(), |u| u.start_refused()) {
        Some(usage::Taken::Web) => return vec![Message::error("session_active", "this device is in a session run from the web", false)],
        Some(usage::Taken::Updating) => return vec![Message::error("updating", "this device is installing an update", false)],
        Some(_) => return vec![Message::error("busy", "the lab is restarting or resetting this device", false)],
        None => {}
    }
    let mut streams = Vec::new();
    if screen {
        streams.push(StreamKind::Screen);
    }
    if camera {
        streams.push(StreamKind::Camera);
    }
    if mic {
        streams.push(StreamKind::Mic);
    }
    if sound {
        streams.push(StreamKind::Sound);
    }
    if !shared.this_mac() {
        streams.push(StreamKind::Talk);
    }

    shared.watch.lock().unwrap().session_started(&host_fp);
    *session = Some(Session { id: id.clone(), host_fp, streams: streams.clone(), preview, asked: (fps, max_dimension), conn, local: false, host_records: None, _awake: (!preview).then(|| Arc::new(crate::awake::hold())) });
    if taking_over {
        shared.last_text.lock().unwrap().clear();
    }
    drop(session);
    shared.send_to_helper(&shared.start_capture_message(&id, screen, camera, mic, fps, max_dimension, preview, sound));

    replies.push(Message::SessionStarted { session_id: id, streams, t_agent_us: shared.clock.now_us() });
    replies
}

// ---- media out, talk in ----

async fn handle_media_out(shared: Arc<Shared>, stream: Tls, fp: String, kind: StreamKind, session_id: Option<String>) -> Result<()> {
    let (mut rd, mut wr) = tokio::io::split(stream);
    let member = session_id.is_some() && shared.door_session(&fp) == session_id;
    let ok = member || shared.session.lock().unwrap().as_ref().map(|s| s.host_fp == fp && Some(&s.id) == session_id.as_ref() && s.streams.contains(&kind)).unwrap_or(false);
    if !ok {
        send_msg(&mut wr, &Message::error("no_session", "no such session or stream", true)).await.ok();
        return Ok(());
    }
    let which = MediaStream::from_kind(kind).expect("media kind");
    let mut media_rx = shared.media.subscribe();
    let mut bus = shared.bus.subscribe();
    // What the host needs before the first frame: the latest config, then a key frame.
    let latest = shared.last_text.lock().unwrap().get(&kind).cloned();
    if let Some(t) = latest {
        write_within(&mut wr, &Frame::Text(t.to_json())).await?;
    }
    if !kind.is_audio() {
        shared.send_to_helper(&ToHelper::Keyframe { stream: kind });
    }
    let (in_tx, mut in_rx) = mpsc::unbounded_channel::<Option<Frame>>();
    let reader = tokio::spawn(async move {
        while let Ok(Some(f)) = read_frame(&mut rd).await {
            if in_tx.send(Some(f)).is_err() {
                return;
            }
        }
        let _ = in_tx.send(None);
    });
    let result = media_out_loop(&shared, &mut wr, &mut media_rx, &mut bus, &mut in_rx, which, kind, &fp).await;
    reader.abort();
    result
}

#[allow(clippy::too_many_arguments)]
async fn media_out_loop(
    shared: &Arc<Shared>,
    wr: &mut WriteHalf<Tls>,
    media_rx: &mut broadcast::Receiver<MediaItem>,
    bus: &mut broadcast::Receiver<Bus>,
    in_rx: &mut mpsc::UnboundedReceiver<Option<Frame>>,
    which: MediaStream,
    kind: StreamKind,
    fp: &str,
) -> Result<()> {
    loop {
        tokio::select! {
            item = media_rx.recv() => match item {
                Ok(MediaItem::Frame(s, bytes)) if s == which => write_within(wr, &Frame::Binary((*bytes).clone())).await?,
                Ok(MediaItem::Text(k, t)) if k == kind => write_within(wr, &Frame::Text(t.to_json())).await?,
                Ok(_) => {}
                // The host is not keeping up: frames were dropped, so the picture needs a fresh start.
                Err(broadcast::error::RecvError::Lagged(_)) => {
                    if !kind.is_audio() { shared.send_to_helper(&ToHelper::Keyframe { stream: kind }); }
                }
                Err(broadcast::error::RecvError::Closed) => return Ok(()),
            },
            b = bus.recv() => match b {
                Ok(Bus::SessionEnded) | Ok(Bus::Shutdown) => return Ok(()),
                Ok(Bus::Revoked(f) | Bus::LinkReset(f) | Bus::MacEnded(f)) if f == fp => return Ok(()),
                _ => {}
            },
            inb = in_rx.recv() => match inb {
                None | Some(None) => return Ok(()),
                Some(Some(Frame::Text(t))) => match MediaText::from_json(&t) {
                    Some(MediaText::Keyframe {}) | Some(MediaText::Restart {}) => { shared.send_to_helper(&ToHelper::Keyframe { stream: kind }); }
                    Some(MediaText::Ping {}) => write_within(wr, &Frame::Text(MediaText::Pong {}.to_json())).await?,
                    Some(MediaText::Bye { .. }) => return Ok(()),
                    _ => {}
                },
                Some(Some(Frame::Binary(_))) => {}
            },
        }
    }
}

async fn handle_talk(shared: Arc<Shared>, stream: Tls, fp: String, session_id: Option<String>) -> Result<()> {
    let (mut rd, mut wr) = tokio::io::split(stream);
    let member = session_id.is_some() && shared.door_session(&fp) == session_id;
    let ok = member || shared.session.lock().unwrap().as_ref().map(|s| s.host_fp == fp && Some(&s.id) == session_id.as_ref()).unwrap_or(false);
    if !ok {
        send_msg(&mut wr, &Message::error("no_session", "no such session", true)).await.ok();
        return Ok(());
    }
    let mut bus = shared.bus.subscribe();
    let (in_tx, mut in_rx) = mpsc::unbounded_channel::<Option<Frame>>();
    let reader = tokio::spawn(async move {
        while let Ok(Some(f)) = read_frame(&mut rd).await {
            if in_tx.send(Some(f)).is_err() {
                return;
            }
        }
        let _ = in_tx.send(None);
    });
    loop {
        tokio::select! {
            b = bus.recv() => match b {
                Ok(Bus::SessionEnded) | Ok(Bus::Shutdown) => break,
                Ok(Bus::Revoked(f) | Bus::LinkReset(f) | Bus::MacEnded(f)) if f == fp => break,
                _ => {}
            },
            inb = in_rx.recv() => match inb {
                None | Some(None) => break,
                // Opus blocks (kind 4) in WifiCamWire framing, stamped on the host's take clock; the helper plays them in order.
                Some(Some(Frame::Binary(b))) => {
                    if let Some(head) = media::parse_header(&b).filter(|h| h.kind == media::FrameKind::Opus) {
                        // A lab's session says whose turn it is.
                        if member {
                            shared.member_talk(&fp, b[media::HEADER_LEN..].to_vec(), head.timestamp_us);
                        } else if let Some(h) = shared.helper.lock().unwrap().as_ref() {
                            shared.recorder.talk(crate::record::finish::MAC, head.timestamp_us, &b[media::HEADER_LEN..]);
                            let _ = h.tx.send(Frame::Binary(helper_ipc::encode_media(MediaStream::Talk, &b)));
                        }
                    }
                }
                Some(Some(Frame::Text(t))) => {
                    if let Some(MediaText::Ping {}) = MediaText::from_json(&t) {
                        write_within(&mut wr, &Frame::Text(MediaText::Pong {}.to_json())).await?;
                    }
                }
            },
        }
    }
    reader.abort();
    Ok(())
}

// ---- the session helper ----

async fn helper_accept_loop(shared: Arc<Shared>, l: LocalListener) {
    loop {
        let Ok((sock, _)) = l.accept().await else { continue };
        if !helper_ipc::peer_is_allowed(&sock, shared.cfg.helper_uid) {
            log("refused a helper connection from another user");
            continue;
        }
        let shared = shared.clone();
        tokio::spawn(async move {
            if let Err(e) = handle_helper(shared, sock).await {
                log(format!("helper connection ended: {e}"));
            }
        });
    }
}

async fn handle_helper(shared: Arc<Shared>, sock: LocalStream) -> Result<()> {
    let (mut rd, mut wr) = tokio::io::split(sock);
    let (tx, mut rx) = mpsc::unbounded_channel::<Frame>();
    let writer = tokio::spawn(async move {
        while let Some(f) = rx.recv().await {
            if write_within(&mut wr, &f).await.is_err() {
                break;
            }
        }
    });
    // A newer helper replaces the old one; remember which one this is so a late exit does not unregister its successor.
    let my_tx = tx.clone();
    // A helper that comes back knows nothing of its predecessor's Chrome.
    shared.close_web(web::Control::HelperLost);
    let hang_up = Arc::new(Notify::new());
    let replaced = shared.helper.lock().unwrap().replace(HelperLink { indicator: Indicator::default(), awake: false, tx, capabilities: Capabilities::default(), permissions: None, controls: Vec::new(), hang_up: hang_up.clone() });
    // Nothing starts a second bundled helper on purpose, and one left behind would go on capturing.
    if let (true, Some(old)) = (shared.this_mac(), replaced) {
        old.hang_up.notify_one();
    }
    shared.info.lock().unwrap().take();
    shared.care_wait.lock().unwrap().take(); // the old one will not answer
    shared.taken_control.store(false, Ordering::SeqCst);
    shared.levels.lock().unwrap().take(); // the new helper says its own
    shared.lab_watched.store(false, Ordering::SeqCst); // and asks about the lab if it shows it
    my_tx.send(Frame::Text(ToHelper::ServiceHello { v: helper_ipc::IPC_VERSION }.to_json()))?;
    shared.recorder.note("device.connected", serde_json::json!({}));
    shared.send_to_host(Message::DeviceConnected { device: "helper".into(), detail: None, code: None });
    shared.send_to_host(shared.status_message());

    // A helper that comes back mid-session picks the capture up again. It is told about this Mac after the capture
    // message, so its set-up window never opens over a running session.
    // A preview is not resumed: it ends, and the host asks again once this helper has said it can.
    if shared.preview_session() {
        shared.end_session(EndReason::HelperLost);
    }
    let held = shared.session.lock().unwrap().clone();
    if let Some(s) = held.as_ref().filter(|s| s.local) {
        shared.start_own_capture(s);
    } else if let Some(s) = held {
        let (screen, camera, mic) = (s.streams.contains(&StreamKind::Screen), s.streams.contains(&StreamKind::Camera), s.streams.contains(&StreamKind::Mic));
        let sound = s.streams.contains(&StreamKind::Sound);
        shared.send_to_helper(&shared.start_capture_message(&s.id, screen, camera, mic, s.asked.0, s.asked.1, false, sound));
    }
    // After the capture: control, talk and the video rate of a web session are said again.
    let _ = shared.live_says.send(LiveSays::HelperBack);
    shared.send_device_state();

    let reading = async {
        while let Some(frame) = read_frame(&mut rd).await? {
            match frame {
                Frame::Text(t) => match FromHelper::from_json(&t) {
                    Ok(m) => on_helper_message(&shared, m),
                    Err(e) => log(format!("bad helper message: {e}")),
                },
                Frame::Binary(b) => {
                    if let Some((stream, frame)) = helper_ipc::decode_media(&b) {
                        let frame = Arc::new(frame.to_vec());
                        shared.record_frame(stream, &frame);
                        let _ = shared.media.send(MediaItem::Frame(stream, frame));
                    }
                }
            }
        }
        Ok::<(), anyhow::Error>(())
    };
    let result: Result<()> = tokio::select! {
        r = reading => r,
        _ = hang_up.notified() => Ok(()),
    };

    writer.abort();
    let mut h = shared.helper.lock().unwrap();
    if h.as_ref().map(|l| l.tx.same_channel(&my_tx)).unwrap_or(false) {
        *h = None;
        drop(h);
        shared.captured.lock().unwrap().clear();
        shared.care_wait.lock().unwrap().take();
        shared.close_web(web::Control::HelperLost);
        // Nothing can be set any more: a host that showed levels is told there are none.
        if shared.levels.lock().unwrap().take().is_some() {
            shared.send_to_host(Message::DeviceLevels { volume: None, muted: None, brightness: None, bluetooth: None });
        }
        shared.recorder.note("device.lost", serde_json::json!({"reason": "the session helper disconnected"}));
        shared.send_to_host(Message::DeviceLost { device: "helper".into(), reason: "the session helper disconnected".into(), code: None, resuming: false });
        shared.send_to_host(shared.status_message());
        shared.info.lock().unwrap().take();
        shared.taken_control.store(false, Ordering::SeqCst);
        shared.send_to_host(shared.device_info());
    }
    result
}

fn on_helper_message(shared: &Arc<Shared>, m: FromHelper) {
    // An answer to the lab's request goes to whoever asked, never to a host: it can name apps.
    if let FromHelper::Relay { message } = &m {
        let id = match message {
            Message::CommandResult(o) => Some(&o.request_id),
            Message::TestProgress(p) => Some(&p.request_id),
            _ => None,
        };
        if let Some((waiting, tx)) = shared.care_wait.lock().unwrap().as_ref() {
            if id == Some(waiting) {
                let _ = tx.send(message.clone());
                return;
            }
        }
    }
    let live = shared.held.web();
    if let FromHelper::Relay { message } = &m {
        match message {
            Message::GazeCalibrated { .. } if live => {
                if let Ok(v) = serde_json::to_value(message) {
                    let _ = shared.live_says.send(LiveSays::Gaze(v));
                }
                return;
            }
            // Answers to what the web session asked, and take control under it, are no host's business.
            Message::CommandResult(o) if o.request_id.starts_with("live-") => {
                let _ = shared.live_says.send(LiveSays::Answer(message.clone()));
                return;
            }
            Message::TestProgress(p) if p.request_id.starts_with("live-") => {
                let _ = shared.live_says.send(LiveSays::Answer(message.clone()));
                return;
            }
            Message::ControlStarted { .. } | Message::ControlDenied { .. } | Message::GazeSkipped { .. } if live => return,
            _ => {}
        }
    }
    match m {
        FromHelper::Voice { speaking } => {
            let _ = shared.live_says.send(LiveSays::Voice(speaking));
        }
        FromHelper::HelperHello { capabilities, .. } => {
            if let Some(h) = shared.helper.lock().unwrap().as_mut() {
                h.capabilities = capabilities;
            }
        }
        FromHelper::CaptureState { device, status, detail, code, resuming } => match status {
            CaptureStatus::Running => {
                shared.captured_now(&device, true);
                shared.record_capture_state(&device, true, code.as_deref());
                shared.send_to_host(Message::DeviceConnected { device, detail, code })
            }
            other => {
                shared.captured_now(&device, false);
                shared.record_capture_state(&device, false, code.as_deref());
                let reason = detail.unwrap_or_else(|| format!("{other:?}").to_lowercase());
                if let Some(c) = &code {
                    log(format!("{device} stopped by itself ({c}){}", if resuming { ", starting it again" } else { "" }));
                }
                shared.send_to_host(Message::DeviceLost { device, reason, code, resuming });
            }
        },
        FromHelper::StreamText { stream, text } => {
            shared.recorder.config(stream, &text);
            shared.last_text.lock().unwrap().insert(stream, text.clone());
            let _ = shared.media.send(MediaItem::Text(stream, text));
        }
        FromHelper::Permissions(p) => {
            let changed = match shared.helper.lock().unwrap().as_mut() {
                Some(h) => h.permissions.replace(p) != Some(p),
                None => false,
            };
            if changed {
                shared.send_to_host(shared.status_message());
                shared.advertise();
            }
        }
        // This Mac keeps the name Lab gave it.
        FromHelper::Rename { .. } if shared.this_mac() => {}
        FromHelper::Rename { name } => shared.rename(&name),
        FromHelper::WebLaunched { test_id, port, .. } => web_launched(shared, test_id, port),
        FromHelper::WebFailed { test_id, reason } => web_failed(shared, &test_id, &reason),
        FromHelper::WebExited { test_id } => {
            let control = shared.web.lock().unwrap().as_ref().filter(|w| w.test_id == test_id).map(|w| w.control.clone());
            match control {
                Some(Some(c)) => {
                    let _ = c.send(web::Control::BrowserGone);
                }
                Some(None) => web_failed(shared, &test_id, "Chrome quit before the test began."),
                None => {}
            }
        }
        FromHelper::Relay { message: Message::ActivityEvent(mut a) } => {
            // Only during a test session: never in a preview, whatever the helper does.
            if shared.real_session() && a.trim() {
                if let Ok(v) = serde_json::to_value(&*a) {
                    shared.recorder.activity(v);
                }
                if shared.host_session() {
                    shared.send_to_host(Message::ActivityEvent(a));
                }
            }
        }
        // The bundled helper has its own bundle id: it clears its own entry. The installed one's is never touched.
        FromHelper::PermissionReset { permission } if shared.this_mac() => {
            shared.send_to_helper(&ToHelper::PermissionResetDone { permission, ok: false });
        }
        FromHelper::PermissionReset { permission } => reset_permission(shared, permission),
        m @ (FromHelper::LabWatch {} | FromHelper::LabJoin {} | FromHelper::LabCheck {} | FromHelper::LabCancel {} | FromHelper::LabConfirm { .. } | FromHelper::LabLeave { .. }) => lab_run::request(shared, m),
        // Volume and brightness are the person's own here.
        FromHelper::Relay { message: Message::DeviceLevels { .. } } if shared.this_mac() => {}
        FromHelper::Relay { message: message @ Message::DeviceLevels { .. } } => match message.validate() {
            Ok(()) => {
                *shared.levels.lock().unwrap() = Some(message.clone());
                shared.send_to_host(message);
            }
            Err(e) => log(format!("bad levels from the helper: {e}")),
        },
        FromHelper::Controls { controls } => {
            // Only names we know: the helper cannot add to what a host may ask for.
            let known: Vec<String> = controls
                .into_iter()
                .filter(|c| (control::COMMANDS.contains(&c.as_str()) || control::FEATURES.contains(&c.as_str())) && !control::SERVICE_COMMANDS.contains(&c.as_str()))
                .collect();
            if let Some(h) = shared.helper.lock().unwrap().as_mut() {
                h.controls = known;
            }
            shared.send_to_host(shared.status_message());
        }
        FromHelper::Relay { message: Message::DeviceInfo(info) } => {
            *shared.info.lock().unwrap() = Some(*info);
            shared.send_to_host(shared.device_info());
        }
        FromHelper::Relay { message } => {
            // Input reaches a host only inside a real session: never during a preview, whatever the helper does.
            if matches!(message, Message::InputEvent { .. } | Message::ControlStarted { .. }) && shared.preview_session() {
                return;
            }
            if live {
                if let Message::InputEvent { kind: kind @ (crate::protocol::InputKind::Move | crate::protocol::InputKind::Click), x: Some(x), y: Some(y), .. } = &message {
                    let _ = shared.live_says.send(LiveSays::Input { x: *x, y: *y, click: *kind == crate::protocol::InputKind::Click });
                }
            }
            if matches!(message, Message::InputEvent { .. }) && shared.real_session() {
                if let Ok(v) = serde_json::to_value(&message) {
                    shared.recorder.input(v);
                }
                // A recording's own capture is nobody's to watch.
                if !shared.host_session() {
                    return;
                }
            }
            match &message {
                Message::ControlStarted { .. } => shared.set_taken_control(true),
                Message::ControlDenied { .. } => shared.set_taken_control(false),
                _ => {}
            }
            if matches!(message, Message::CommandResult(_) | Message::TestProgress(_) | Message::InputEvent { .. } | Message::GazeCalibrated { .. } | Message::GazeSkipped { .. } | Message::ControlStarted { .. } | Message::ControlDenied { .. } | Message::DeviceConnected { .. } | Message::DeviceLost { .. }) {
                shared.send_to_host(message);
            }
        }
    }
}

/// Clears the helper's old privacy entry and tells it when that is done (6.19). Only a permission the helper last
/// reported as missing: a granted one is never touched.
fn reset_permission(shared: &Arc<Shared>, permission: String) {
    let allowed = crate::tcc::may_reset(&permission, shared.permissions());
    let shared = shared.clone();
    // `tccutil` blocks; keep it off the runtime.
    std::thread::spawn(move || {
        let ok = allowed
            && match crate::tcc::reset(&permission) {
                Ok(()) => true,
                Err(e) => {
                    log(format!("could not reset the {permission} permission: {e}"));
                    false
                }
            };
        shared.send_to_helper(&ToHelper::PermissionResetDone { permission, ok });
    });
}

// ---- the admin socket ----

#[derive(Deserialize)]
struct AdminRequest {
    cmd: String,
    #[serde(default)]
    host: Option<String>,
    /// `lab.confirm`: the person's answer.
    #[serde(default)]
    yes: Option<bool>,
    /// `lab.join`: a debug build's `--server`.
    #[serde(default)]
    server: Option<String>,
}

#[derive(Serialize, Deserialize, Debug, Default)]
pub struct AdminReply {
    pub ok: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub data: Option<serde_json::Value>,
}

async fn admin_loop(shared: Arc<Shared>, l: LocalListener) {
    loop {
        let Ok((sock, _)) = l.accept().await else { continue };
        // The admin socket is mode 0600 in the service's folder; only its owner (root) gets this far.
        let shared = shared.clone();
        tokio::spawn(async move {
            let (rd, mut wr) = tokio::io::split(sock);
            let mut line = String::new();
            let mut rd = BufReader::new(rd);
            if rd.read_line(&mut line).await.is_err() {
                return;
            }
            let reply = match serde_json::from_str::<AdminRequest>(&line) {
                Ok(req) if req.cmd.starts_with("lab.") => lab_command(&shared, req).await,
                Ok(req) if req.cmd.starts_with("record.") => record_command(&shared, &line).await,
                _ => admin_command(&shared, &line),
            };
            let _ = wr.write_all(format!("{}\n", serde_json::to_string(&reply).unwrap()).as_bytes()).await;
            // Closing a pipe can drop a reply not yet sent: wait for the caller to hang up first.
            #[cfg(windows)]
            let _ = tokio::time::timeout(Duration::from_secs(5), rd.read_line(&mut line)).await;
        });
    }
}

/// `grlab record`: `record::Command`, off the runtime.
async fn record_command(shared: &Arc<Shared>, line: &str) -> AdminReply {
    let fail = |e: String| AdminReply { ok: false, error: Some(e), data: None };
    let Ok(command) = serde_json::from_str::<crate::record::Command>(line) else { return fail("bad request".into()) };
    let shared = shared.clone();
    match tokio::task::spawn_blocking(move || shared.record(command)).await {
        Ok(Ok(data)) => AdminReply { ok: true, error: None, data: Some(data) },
        Ok(Err(e)) => fail(e),
        Err(_) => fail("The recording command failed.".into()),
    }
}

/// `grlab join` and `grlab leave`: the service makes the requests, off the runtime.
async fn lab_command(shared: &Arc<Shared>, req: AdminRequest) -> AdminReply {
    let fail = |e: String| AdminReply { ok: false, error: Some(e), data: None };
    if shared.this_mac() {
        return fail("This Mac never joins a lab.".into());
    }
    let Some(lab) = shared.lab.clone() else { return fail(lab::NOT_YET.into()) };
    let name = shared.device_name();
    let done = lab::off_runtime(move || match req.cmd.as_str() {
        "lab.join" => lab.join(&name, req.server.as_deref()),
        "lab.joined" => Ok(lab.joined()),
        "lab.confirm" => lab.confirm(req.yes == Some(true)),
        "lab.leave" => lab.leave(),
        _ => Err("unknown command".into()),
    });
    match done.await {
        Some(Ok(data)) => AdminReply { ok: true, error: None, data: Some(data) },
        Some(Err(e)) => fail(e),
        None => fail("The lab request failed.".into()),
    }
}

fn admin_command(shared: &Arc<Shared>, line: &str) -> AdminReply {
    let Ok(req) = serde_json::from_str::<AdminRequest>(line) else {
        return AdminReply { ok: false, error: Some("bad request".into()), data: None };
    };
    let fail = |e: &str| AdminReply { ok: false, error: Some(e.into()), data: None };
    let ok = |d: serde_json::Value| AdminReply { ok: true, error: None, data: Some(d) };
    match req.cmd.as_str() {
        "pair.open" | "unpair" if shared.this_mac() => fail("This Mac trusts one host and never pairs."),
        "pair.open" => {
            let code = shared.open_admin_window();
            ok(serde_json::json!({ "code": code, "expires_in_s": pairing::WINDOW_MS / 1000, "device_id": shared.device_id(), "name": shared.device_name() }))
        }
        "status" => {
            let (open, remaining) = {
                let mut p = shared.pairing.lock().unwrap();
                let now = shared.now_ms();
                (p.is_open(now), p.remaining_ms(now) / 1000)
            };
            let peers: Vec<_> = shared.trust.lock().unwrap().peers().iter().map(|p| serde_json::json!({"name": p.name, "id": p.id, "fingerprint": p.fingerprint})).collect();
            ok(serde_json::json!({
                "device_id": shared.device_id(),
                "name": shared.device_name(),
                "fingerprint": shared.identity.fingerprint,
                "version": env!("CARGO_PKG_VERSION"),
                "helper_connected": shared.helper_connected(),
                "host_connected": shared.control.lock().unwrap().is_some(),
                "session": shared.session_id(),
                "updating": shared.held.updating(),
                "care": shared.held.caring(),
                "recording": shared.recorder.is_recording(),
                "in_use": shared.usage_now(|u| u.in_use()),
                "permissions": shared.permissions(),
                "pairing": { "open": open, "remaining_s": remaining },
                "paired_hosts": peers,
                "lab": shared.lab.as_ref().and_then(|l| l.membership()).map(|m| m.lab),
                "live": { "on": shared.held.web(), "key": shared.lab.as_ref().and_then(|l| l.server_key()).map(|k| k.kid().to_string()) },
            }))
        }
        "setup.show" => match shared.show_setup() {
            Ok(()) => ok(serde_json::json!({ "permissions": shared.permissions() })),
            Err((_, text)) => fail(text),
        },
        "unpair" => match req.host {
            Some(h) => {
                let gone = unpair(shared, &h);
                if gone.is_empty() { fail("no paired host matches that name, id or fingerprint") } else { ok(serde_json::json!({ "removed": gone.iter().map(|p| &p.name).collect::<Vec<_>>() })) }
            }
            None => fail("host is required"),
        },
        _ => fail("unknown command"),
    }
}

/// How long `grlab uninstall` waits for the lab's server to hear that this computer is leaving.
pub const UNINSTALL_LEAVE_LIMIT: Duration = Duration::from_secs(5);

/// `grlab uninstall`'s one signed leave, asked of the running service (which holds the key). The lab's name and
/// whether its server was told; None when in no lab, or the service did not answer within `limit`.
pub async fn leave_before_uninstall(socket: &std::path::Path, limit: Duration) -> Option<(String, bool)> {
    let reply = tokio::time::timeout(limit, admin_request(socket, "lab.leave", None)).await.ok()?.ok()?;
    let data = reply.data.filter(|_| reply.ok)?;
    Some((data["lab"].as_str()?.to_string(), data["told"].as_bool().unwrap_or(false)))
}

/// `grlab pair|status|unpair` call this: one line out, one line back.
pub async fn admin_request(socket: &std::path::Path, cmd: &str, host: Option<&str>) -> Result<AdminReply> {
    admin_ask(socket, serde_json::json!({ "cmd": cmd, "host": host })).await
}

/// `admin_request` with whatever fields the command takes.
pub async fn admin_ask(socket: &std::path::Path, req: serde_json::Value) -> Result<AdminReply> {
    let mut s = helper_ipc::connect(socket).await.map_err(|e| anyhow!("cannot reach the agent at {} ({e}). Is it running?", socket.display()))?;
    s.write_all(format!("{req}\n").as_bytes()).await?;
    let mut line = String::new();
    BufReader::new(s).read_line(&mut line).await?;
    Ok(serde_json::from_str(&line)?)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// One of each thing a Mac can ask that does something.
    fn asks() -> Vec<Message> {
        let command = |name: &str| Message::Command(Box::new(CommandRequest { request_id: "r".into(), name: name.into(), text: Some("x".into()), bundle_id: Some("com.example.app".into()), confirm: Some("confirm-123".into()), ..Default::default() }));
        vec![
            command("input.type_text"),
            command("power.lock"),
            command("apps.force_quit"),
            command("clipboard.get"),
            command("power.restart"),
            Message::NetworkSwitch { ssid: "Lab".into() },
            Message::NetworkAllowChanges { minutes: Some(5), off: false },
            Message::DeviceSetVolume { level: 0.5, muted: false },
            Message::Identify { tester_label: "T".into() },
            Message::SetupShow {},
            Message::WebClose { test_id: "live-1".into() },
            Message::MarkClear {},
            Message::ControlStart { control_id: "c".into() },
            Message::TalkOn {},
            Message::SessionStop { session_id: "s".into() },
            Message::SessionStart { session_id: "s".into(), screen: true, camera: false, mic: true, fps: None, max_dimension: None, preview: false, sound: false },
            Message::AgentUpdate { version: "9.0.0".into(), url: "https://example.com/a".into(), sha256: "0".repeat(64) },
            Message::RecordingState { on: true, screen: true, camera: false, mic: false, sound: false },
        ]
    }

    /// The answer says somebody else has the computer.
    fn held(replies: &[Message]) -> bool {
        match replies {
            [Message::CommandResult(o)] => !o.ok && o.code.as_deref() == Some("busy"),
            [Message::Error { code, .. }] => code == "session_active",
            [Message::AgentUpdateFailed { .. }] => true,
            _ => false,
        }
    }

    async fn idle_agent() -> (tempfile::TempDir, RunningAgent) {
        let dir = tempfile::tempdir().unwrap();
        let agent = start(AgentConfig::loopback(crate::config::StateDir::new(dir.path()))).await.unwrap();
        (dir, agent)
    }

    /// What `who.rs` says a Mac may not send is what the control stream refuses it. Only refused ones are asked:
    /// nothing here is carried out.
    #[tokio::test]
    async fn a_mac_is_refused_what_it_may_not_send() {
        let (_dir, agent) = idle_agent().await;
        let shared = agent.shared.clone();
        shared.trust.lock().unwrap().add(crate::trust::TrustedPeer { fingerprint: "paired".into(), id: "h".into(), name: "H".into(), paired_at: 0 });
        let refused = |replies: &[Message]| match replies {
            [Message::CommandResult(o)] => o.code.as_deref() == Some("not_allowed"),
            [Message::Error { code, .. }] => code == "not_allowed" || code == "unknown_type",
            _ => false,
        };
        let commands = control::COMMANDS.map(|name| Message::Command(Box::new(CommandRequest { request_id: "r".into(), name: name.into(), ..Default::default() })));
        let all: Vec<(Message, who::Who)> = who::tests::every_message()
            .into_iter()
            .map(|(_, m)| (who::message(&m).0, m))
            .map(|(w, m)| (m, w))
            .chain(commands.into_iter().zip(control::COMMANDS.map(|n| control::command(n).unwrap().0)))
            .collect();
        let mut tried = 0;
        for (m, senders) in &all {
            // A command nobody knows is not refused for its sender: it is not supported.
            if matches!(m, Message::Command(c) if control::command(&c.name).is_none()) {
                continue;
            }
            if !senders.may(who::Mac::Paired) {
                let replies = on_control_text(&shared, "paired", &m.to_json(), 0);
                assert!(refused(&replies), "{m:?} got {replies:?}");
                tried += 1;
            }
        }
        assert!(tried > 30, "{tried}");
    }

    #[tokio::test]
    async fn while_a_lab_session_has_the_computer_a_paired_mac_may_only_read() {
        let (dir, agent) = idle_agent().await;
        let shared = agent.shared.clone();
        shared.trust.lock().unwrap().add(crate::trust::TrustedPeer { fingerprint: "paired".into(), id: "h".into(), name: "H".into(), paired_at: 0 });
        let ask = |m: &Message| on_control_text(&shared, "paired", &m.to_json(), 0);
        let admin = crate::config::StateDir::new(dir.path()).admin_socket();
        shared.held.web_begins();
        for m in asks() {
            assert!(held(&ask(&m)), "{m:?} got {:?}", ask(&m));
        }
        assert!(matches!(ask(&Message::ClockPing { id: 1, t1: 1 })[..], [Message::ClockPong { .. }, ..]));
        for name in ["apps.list", "audio.list_outputs"] {
            let read = Message::Command(Box::new(CommandRequest { request_id: "r".into(), name: name.into(), ..Default::default() }));
            assert!(!held(&ask(&read)), "{name} only reads");
        }
        // In use, by the one meaning: for an update from here or by hand, and for the lab.
        assert!(shared.usage(None, |u| u.in_use()));
        assert!(matches!(start_update(&shared, update::Request { version: "9.0.0".into(), url: "u".into(), sha256: "s".into() })[..], [Message::AgentUpdateFailed { .. }]));
        assert!(care_run::claim(&shared, false).is_none());
        let status = admin_ask(&admin, serde_json::json!({"cmd": "status"})).await.unwrap().data.unwrap();
        assert_eq!(status["in_use"], true);
        shared.held.web_ends();
        assert!(!shared.usage(None, |u| u.in_use()));
        agent.shutdown().await;
    }

    #[test]
    fn a_link_is_dropped_only_after_the_whole_silence_limit() {
        let limit = DEFAULT_LINK_SILENCE;
        assert!(!link_silent(1_000, 1_000, limit));
        assert!(!link_silent(6_000, 1_000, limit), "exactly the limit");
        assert!(link_silent(6_001, 1_000, limit));
        assert!(!link_silent(500, 1_000, limit), "a clock read before the last message");
        assert!(DEFAULT_LINK_SILENCE + WRITE_LIMIT <= Duration::from_secs(15), "even a stuck write is noticed in about 15 s");
    }

    #[test]
    fn ten_seconds_of_link_loss_ends_the_session_once() {
        let mut w = LinkWatch::default();
        w.session_started("a");
        w.link_lost(5_000);
        assert!(!w.tick(14_999));
        assert!(w.tick(15_000));
        assert!(!w.tick(99_000), "only once");
    }

    #[test]
    fn a_host_that_comes_back_in_time_keeps_the_session() {
        let mut w = LinkWatch::default();
        w.session_started("a");
        w.link_lost(0);
        w.link_restored("a");
        assert!(!w.tick(60_000));
    }

    #[test]
    fn a_second_loss_report_does_not_restart_the_clock_and_loss_outside_a_session_does_nothing() {
        let mut w = LinkWatch::default();
        w.link_lost(0);
        assert!(!w.tick(50_000));
        w.session_started("a");
        w.link_lost(0);
        w.link_lost(9_000);
        assert!(w.tick(10_000));
    }

    #[test]
    fn another_host_connecting_does_not_keep_a_lost_hosts_session_alive() {
        let mut w = LinkWatch::default();
        w.session_started("a");
        w.link_lost(0);
        w.link_restored("b");
        assert!(w.tick(10_000));
    }
}
