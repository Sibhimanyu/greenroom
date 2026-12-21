//! The running agent: listener, pairing, control sessions, media relay, the helper socket, the
//! admin socket and the safety ticker. The decisions live in the pure modules (pairing, shaping,
//! protocol); this file wires them to sockets. See PROTOCOL.md for the contract it implements.

use std::collections::HashMap;
use std::io;
use std::net::SocketAddr;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use anyhow::{anyhow, Result};
use base64::Engine;
use serde::{Deserialize, Serialize};
use tokio::io::{AsyncBufReadExt, AsyncRead, AsyncWrite, AsyncWriteExt, BufReader, WriteHalf};
use tokio::net::{TcpStream, UnixListener};
use tokio::sync::{broadcast, mpsc, watch, Notify};
use tokio::task::JoinHandle;

use crate::clock::MonotonicClock;
use crate::config::{DeviceInfo, StateDir};
use crate::discovery::{self, Advert, Advertisement};
use crate::framing::{read_frame, write_frame, Frame};
use crate::helper_ipc::{self, Capabilities, CaptureStatus, FromHelper, MediaStream, ToHelper};
use crate::identity::Identity;
use crate::media::{self, MediaText};
use crate::pairing::{self, PairingWindow, Role, Spake, Transcript};
use crate::protocol::{EndReason, Message, ShapingStatus, StreamKind, WiredStatus, PROTOCOL_VERSION};
use crate::shaping::{Action, Applied, CommandRunner, DryRunner, Event, SafetyGuard, Shaper, SystemRunner};
use crate::transport::{self, BindSpec};
use crate::trust::{TrustStore, TrustedPeer};

const HANDSHAKE_TIMEOUT: Duration = Duration::from_secs(10);
const FIRST_MESSAGE_TIMEOUT: Duration = Duration::from_secs(5);
const PAIR_STEP_TIMEOUT: Duration = Duration::from_secs(10);
const MEDIA_QUEUE: usize = 256;
pub const DEFAULT_LINK_SILENCE: Duration = Duration::from_secs(5);

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ShapingMode {
    /// Print the pf / dnctl commands instead of running them.
    DryRun,
    /// Run them (root only; the installed service).
    System,
}

#[derive(Debug, Clone)]
pub struct AgentConfig {
    pub state: StateDir,
    pub bind: BindSpec,
    /// The wired lab interface: reported to the host and the only one mDNS is enabled on. None in development.
    pub wired_interface: Option<String>,
    /// The Wi-Fi interface rules are applied to.
    pub wifi_interface: Option<String>,
    pub shaping: ShapingMode,
    pub device_name: Option<String>,
    pub helper_socket: PathBuf,
    pub admin_socket: PathBuf,
    /// The uid the session helper runs as.
    pub helper_uid: u32,
    pub advertise: bool,
    /// A control connection that sends nothing for this long is treated as a dead link (a pulled
    /// cable leaves TCP open). Hosts send `clock.ping` every second, so 5 s means missed pings.
    pub link_silence_limit: Duration,
}

impl AgentConfig {
    /// Everything under one folder, loopback, dry-run shaping, no Bonjour: what tests and `run --loopback --user` use.
    pub fn loopback(state: StateDir) -> AgentConfig {
        AgentConfig {
            helper_socket: state.helper_socket(),
            admin_socket: state.admin_socket(),
            state,
            bind: BindSpec::loopback(),
            wired_interface: None,
            wifi_interface: Some("en0".into()),
            shaping: ShapingMode::DryRun,
            device_name: None,
            helper_uid: helper_ipc::current_uid(),
            advertise: false,
            link_silence_limit: DEFAULT_LINK_SILENCE,
        }
    }
}

#[derive(Debug, Clone)]
enum Bus {
    SessionEnded,
    Revoked(String),
    Shutdown,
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
}

#[derive(Clone)]
struct Session {
    id: String,
    host_fp: String,
    streams: Vec<StreamKind>,
}

struct HelperLink {
    tx: mpsc::UnboundedSender<Frame>,
    capabilities: Capabilities,
}

struct Shared {
    cfg: AgentConfig,
    identity: Identity,
    device: DeviceInfo,
    clock: MonotonicClock,
    started: Instant,
    trust: Mutex<TrustStore>,
    pairing: Mutex<PairingWindow>,
    shaper: Mutex<Shaper>,
    guard: Mutex<SafetyGuard>,
    session: Mutex<Option<Session>>,
    control: Mutex<Option<ActiveControl>>,
    helper: Mutex<Option<HelperLink>>,
    last_text: Mutex<HashMap<StreamKind, MediaText>>,
    media: broadcast::Sender<MediaItem>,
    bus: broadcast::Sender<Bus>,
    next_conn: AtomicU64,
}

fn log(msg: impl AsRef<str>) {
    eprintln!("[labagent] {}", msg.as_ref());
}

impl Shared {
    fn now_ms(&self) -> u64 {
        self.started.elapsed().as_millis() as u64
    }

    fn wired_status(&self) -> WiredStatus {
        match &self.cfg.wired_interface {
            None => WiredStatus { interface: None, ok: true },
            Some(name) => WiredStatus { interface: Some(name.clone()), ok: transport::interface_state(name).map(|(_, up)| up).unwrap_or(false) },
        }
    }

    fn shaping_status(&self) -> ShapingStatus {
        let s = self.shaper.lock().unwrap();
        ShapingStatus { interface: s.interface.clone(), available: s.available() }
    }

    fn helper_connected(&self) -> bool {
        self.helper.lock().unwrap().is_some()
    }

    fn session_id(&self) -> Option<String> {
        self.session.lock().unwrap().as_ref().map(|s| s.id.clone())
    }

    fn send_to_helper(&self, m: &ToHelper) -> bool {
        match self.helper.lock().unwrap().as_ref() {
            Some(h) => h.tx.send(Frame::Text(m.to_json())).is_ok(),
            None => false,
        }
    }

    fn send_to_host(&self, m: Message) {
        if let Some(c) = self.control.lock().unwrap().as_ref() {
            let _ = c.tx.send(m);
        }
    }

    fn status_message(&self) -> Message {
        Message::Status { wired: self.wired_status(), shaping: self.shaping_status(), helper_connected: self.helper_connected(), session_id: self.session_id() }
    }

    fn save_shaping_state(&self) {
        let token = self.shaper.lock().unwrap().pf_token().map(str::to_string);
        let body = serde_json::json!({ "pf_token": token });
        let _ = std::fs::write(self.cfg.state.shaping_state_file(), body.to_string());
    }

    fn clear_rules(&self) {
        if let Err(e) = self.shaper.lock().unwrap().clear() {
            log(format!("clearing network rules failed: {e}"));
        }
        self.save_shaping_state();
    }

    fn apply_profile(&self, p: &crate::shaping::Profile) -> Result<Applied> {
        let r = self.shaper.lock().unwrap().apply(p);
        self.save_shaping_state();
        r
    }

    /// Runs the actions the safety guard asked for (those without a reply to the host).
    fn run_actions(&self, actions: Vec<Action>) {
        for a in actions {
            match a {
                Action::ClearRules => self.clear_rules(),
                Action::ApplyProfile(p) => {
                    if let Err(e) = self.apply_profile(&p) {
                        log(format!("applying profile failed: {e}"));
                    }
                }
                Action::EndSession => {
                    self.end_session(EndReason::HostLinkLost);
                }
            }
        }
    }

    fn guard_event(&self, ev: Event) -> Vec<Action> {
        self.guard.lock().unwrap().handle(ev)
    }

    /// Ends the running session: rules off, capture off, media connections closed. Returns its id.
    fn end_session(&self, reason: EndReason) -> Option<String> {
        let sess = self.session.lock().unwrap().take()?;
        let actions = self.guard_event(Event::SessionEnded);
        for a in actions {
            if a == Action::ClearRules {
                self.clear_rules();
            }
        }
        self.send_to_helper(&ToHelper::CaptureStop {});
        self.last_text.lock().unwrap().clear();
        let _ = self.bus.send(Bus::SessionEnded);
        self.send_to_host(Message::SessionStopped { session_id: sess.id.clone(), reason });
        Some(sess.id)
    }

    fn start_capture_message(&self, id: &str, screen: bool, camera: bool, mic: bool, fps: Option<u32>, max_dimension: Option<u32>) -> ToHelper {
        ToHelper::CaptureStart { session_id: id.to_string(), screen, camera, mic, fps, max_dimension, agent_clock_us: self.clock.now_us() }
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
    _advert: Option<Advertisement>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct PairingOffer {
    pub code: String,
    pub expires_in_ms: u64,
}

impl RunningAgent {
    /// Opens a 5-minute pairing window with a fresh 6-digit code (what `labagent pair` does).
    pub fn open_pairing(&self) -> PairingOffer {
        let code = pairing::generate_code(&mut rand::thread_rng());
        self.shared.pairing.lock().unwrap().open(self.shared.now_ms(), code.clone());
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
        self.shared.clear_rules();
        let _ = std::fs::remove_file(&self.shared.cfg.helper_socket);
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
    gone
}

pub async fn start(cfg: AgentConfig) -> Result<RunningAgent> {
    std::fs::create_dir_all(&cfg.state.root)?;
    let device = DeviceInfo::load_or_create(&cfg.state, cfg.device_name.as_deref())?;
    let identity = Identity::load_or_create(&cfg.state.root, "greenroom-lab-agent")?;
    let trust = TrustStore::load(&cfg.state.trust_file())?;

    let runner: Box<dyn CommandRunner> = match cfg.shaping {
        ShapingMode::DryRun => Box::new(DryRunner { out: std::io::stderr() }),
        ShapingMode::System => Box::new(SystemRunner),
    };
    let pf_token = std::fs::read(cfg.state.shaping_state_file())
        .ok()
        .and_then(|b| serde_json::from_slice::<serde_json::Value>(&b).ok())
        .and_then(|v| v["pf_token"].as_str().map(str::to_string));
    let shaper = Shaper::new(cfg.wifi_interface.clone(), runner, pf_token);

    let (media, _) = broadcast::channel(MEDIA_QUEUE);
    let (bus, _) = broadcast::channel(64);
    let shared = Arc::new(Shared {
        cfg: cfg.clone(),
        identity: identity.clone(),
        device: device.clone(),
        clock: MonotonicClock::new(),
        started: Instant::now(),
        trust: Mutex::new(trust),
        pairing: Mutex::new(PairingWindow::default()),
        shaper: Mutex::new(shaper),
        guard: Mutex::new(SafetyGuard::default()),
        session: Mutex::new(None),
        control: Mutex::new(None),
        helper: Mutex::new(None),
        last_text: Mutex::new(HashMap::new()),
        media,
        bus,
        next_conn: AtomicU64::new(1),
    });

    // Stale rules from a crash go before anything is served.
    let actions = shared.guard_event(Event::AgentStarted);
    shared.run_actions(actions);

    // TLS: the handshake itself admits only paired hosts, or anyone while a pairing window is open.
    let auth_shared = shared.clone();
    let authoriser: transport::Authoriser = Arc::new(move |fp| {
        auth_shared.trust.lock().unwrap().contains(fp) || auth_shared.pairing.lock().unwrap().is_open(auth_shared.now_ms())
    });
    let tls = tokio_rustls::TlsAcceptor::from(transport::server_config(&identity, authoriser)?);

    let listener = transport::bind_listener(&cfg.bind)?;
    let local_addr = listener.local_addr()?;
    let (shutdown_tx, shutdown_rx) = watch::channel(false);
    let mut tasks = Vec::new();

    // Bonjour, on the wired interface only.
    let advert = if cfg.advertise {
        match &cfg.wired_interface {
            Some(name) => match transport::interface_state(name) {
                Some((ip, _)) => {
                    let a = Advert { device_id: device.device_id.clone(), name: device.name.clone(), port: local_addr.port() };
                    match discovery::advertise(&a, name, ip) {
                        Ok(h) => Some(h),
                        Err(e) => {
                            log(format!("Bonjour advert failed: {e}"));
                            None
                        }
                    }
                }
                None => {
                    log(format!("wired interface {name} has no address; not advertising"));
                    None
                }
            },
            None => None,
        }
    } else {
        None
    };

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
                        let shared = shared.clone();
                        let tls = tls.clone();
                        tokio::spawn(async move {
                            if let Err(e) = handle_connection(shared, tls, tcp).await {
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
        tasks.push(tokio::spawn(helper_accept_loop(shared, l)));
    }

    // Admin socket (pair, status, unpair, profile clear).
    {
        let l = helper_ipc::listen(&cfg.admin_socket)?;
        let shared = shared.clone();
        tasks.push(tokio::spawn(admin_loop(shared, l)));
    }

    // Safety ticker.
    {
        let shared = shared.clone();
        tasks.push(tokio::spawn(async move {
            let mut t = tokio::time::interval(Duration::from_millis(500));
            loop {
                t.tick().await;
                let actions = shared.guard_event(Event::Tick { now_ms: shared.now_ms() });
                if !actions.is_empty() {
                    log("host link silent for 10 s: network rules cleared, session ended");
                    shared.run_actions(actions);
                }
            }
        }));
    }

    log(format!("listening on {local_addr}, device {} ({})", device.device_id, device.name));
    Ok(RunningAgent {
        shared,
        local_addr,
        fingerprint: identity.fingerprint.clone(),
        device_id: device.device_id,
        device_name: device.name,
        shutdown: shutdown_tx,
        tasks,
        _advert: advert,
    })
}

// ---- a TLS connection from a host ----

type Tls = tokio_rustls::server::TlsStream<TcpStream>;

async fn recv_timeout<R: AsyncRead + Unpin>(r: &mut R, secs: Duration) -> io::Result<Option<Frame>> {
    match tokio::time::timeout(secs, read_frame(r)).await {
        Ok(r) => r,
        Err(_) => Err(io::Error::new(io::ErrorKind::TimedOut, "timed out waiting for a message")),
    }
}

async fn send_msg<W: AsyncWrite + Unpin>(w: &mut W, m: &Message) -> io::Result<()> {
    write_frame(w, &Frame::Text(m.to_json())).await
}

async fn handle_connection(shared: Arc<Shared>, tls: tokio_rustls::TlsAcceptor, tcp: TcpStream) -> Result<()> {
    tcp.set_nodelay(true).ok();
    let mut stream: Tls = tokio::time::timeout(HANDSHAKE_TIMEOUT, tls.accept(tcp)).await.map_err(|_| anyhow!("TLS handshake timed out"))??;
    let fp = transport::peer_fingerprint(stream.get_ref().1).ok_or_else(|| anyhow!("no client certificate"))?;

    let first = recv_timeout(&mut stream, FIRST_MESSAGE_TIMEOUT).await?;
    let open = match first {
        Some(Frame::Text(t)) => Message::from_json(&t).map_err(|e| anyhow!("first message: {e}"))?,
        _ => return Err(anyhow!("first message must be text")),
    };
    let Message::Open { v, stream: kind, host_id, host_name, session_id } = open else {
        send_msg(&mut stream, &Message::error("expected_open", "the first message must be open", true)).await.ok();
        return Err(anyhow!("first message was not open"));
    };
    if v != PROTOCOL_VERSION {
        send_msg(&mut stream, &Message::error("version", &format!("this agent speaks protocol {PROTOCOL_VERSION}"), true)).await.ok();
        return Ok(());
    }
    if kind == StreamKind::Pair {
        return handle_pair(shared, stream, fp, host_id, host_name).await;
    }
    if !shared.trust.lock().unwrap().contains(&fp) {
        send_msg(&mut stream, &Message::error("not_paired", "this host is not paired with this device", true)).await.ok();
        return Ok(());
    }
    match kind {
        StreamKind::Control => handle_control(shared, stream, fp).await,
        StreamKind::Talk => handle_talk(shared, stream, fp, session_id).await,
        StreamKind::Screen | StreamKind::Camera | StreamKind::Mic => handle_media_out(shared, stream, fp, kind, session_id).await,
        StreamKind::Pair => unreachable!(),
    }
}

// ---- pairing ----

async fn handle_pair(shared: Arc<Shared>, mut stream: Tls, host_fp: String, host_id: String, host_name: String) -> Result<()> {
    let attempt = shared.pairing.lock().unwrap().begin_attempt(shared.now_ms());
    let code = match attempt {
        Ok(c) => c,
        Err(r) => {
            send_msg(&mut stream, &Message::PairFailed { reason: r.reason().into(), tries_left: 0 }).await.ok();
            return Ok(());
        }
    };
    let result = pair_exchange(&shared, &mut stream, &code, &host_fp).await;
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
            log(format!("paired with {host_name}"));
            send_msg(&mut stream, &Message::PairPaired { device_id: shared.device.device_id.clone() }).await.ok();
        }
        (false, pairing::Outcome::WrongCode { tries_left }) => {
            log(format!("pairing failed: {}", result.unwrap_err()));
            send_msg(&mut stream, &Message::PairFailed { reason: "wrong_code".into(), tries_left }).await.ok();
        }
        (false, _) => {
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
        Some(Frame::Text(t)) => Message::from_json(&t).map_err(|e| anyhow!("bad pairing message: {e}")),
        _ => Err(anyhow!("connection closed during pairing")),
    }
}

/// Runs the agent side of the SPAKE2 exchange. Ok only when the host proved the code and the
/// certificates, and acknowledged ours.
async fn pair_exchange(shared: &Shared, stream: &mut Tls, code: &str, observed_host_fp: &str) -> Result<()> {
    let b64 = base64::engine::general_purpose::STANDARD;
    let Message::PairSpake { spake: host_spake_b64, fingerprint: claimed, .. } = next_text(stream).await? else {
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
            device_id: Some(shared.device.device_id.clone()),
            name: Some(shared.device.name.clone()),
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

async fn handle_control(shared: Arc<Shared>, stream: Tls, fp: String) -> Result<()> {
    let conn_id = shared.next_conn.fetch_add(1, Ordering::Relaxed);
    let (mut rd, mut wr) = tokio::io::split(stream);
    let (out_tx, mut out_rx) = mpsc::unbounded_channel::<Message>();
    let kick = Arc::new(Notify::new());

    // One active control connection: the same host replaces its old one, another host is turned away.
    let busy = {
        let mut c = shared.control.lock().unwrap();
        match c.as_ref() {
            Some(old) if old.fp != fp => true,
            other => {
                if let Some(old) = other {
                    old.kick.notify_one();
                }
                *c = Some(ActiveControl { conn_id, fp: fp.clone(), tx: out_tx.clone(), kick: kick.clone() });
                false
            }
        }
    };
    if busy {
        send_msg(&mut wr, &Message::error("busy", "another host is controlling this device", true)).await.ok();
        return Ok(());
    }
    let actions = shared.guard_event(Event::HostLinkRestored);
    shared.run_actions(actions);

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
        device_id: shared.device.device_id.clone(),
        name: shared.device.name.clone(),
        os: std::env::consts::OS.into(),
        agent_version: env!("CARGO_PKG_VERSION").into(),
        wired: shared.wired_status(),
        shaping: shared.shaping_status(),
        helper_connected: shared.helper_connected(),
        session_id: shared.session_id(),
        clock_us: shared.clock.now_us(),
    };
    let mut result: Result<()> = send_msg(&mut wr, &hello).await.map_err(Into::into);
    let mut last_rx_ms = shared.now_ms();
    let mut silent = false;
    let mut watchdog = tokio::time::interval(Duration::from_millis(250));

    while result.is_ok() {
        tokio::select! {
            _ = watchdog.tick() => {
                if shared.now_ms().saturating_sub(last_rx_ms) > shared.cfg.link_silence_limit.as_millis() as u64 {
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
                Ok(Bus::Shutdown) => break,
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
                    for reply in on_control_text(&shared, &t, t2) {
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
        // A silent link was lost when it went quiet, not when we noticed.
        let lost_at = if silent { last_rx_ms } else { shared.now_ms() };
        let actions = shared.guard_event(Event::HostLinkLost { now_ms: lost_at });
        shared.run_actions(actions);
    }
    result
}

/// One text message from the host on the control stream; the messages to send back, in order.
fn on_control_text(shared: &Arc<Shared>, text: &str, t2: u64) -> Vec<Message> {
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
    if let Err(why) = msg.validate() {
        return vec![Message::error("invalid", &why, false)];
    }
    match msg {
        Message::ClockPing { id, t1 } => vec![Message::ClockPong { id, t1, t2, t3: shared.clock.now_us() }],
        Message::ClockPong { .. } => vec![],
        Message::SessionStart { session_id, screen, camera, mic, fps, max_dimension, profile } => start_session(shared, session_id, screen, camera, mic, fps, max_dimension, profile),
        Message::SessionStop { session_id } => {
            if shared.session_id().as_deref() == Some(session_id.as_str()) {
                // end_session already tells the host (session.stopped) through the control channel.
                shared.end_session(EndReason::HostStopped);
                vec![]
            } else {
                vec![Message::error("no_session", "that session is not running", false)]
            }
        }
        Message::ProfileSet { profile } => set_profile(shared, Some(profile)),
        Message::ProfileClear {} => set_profile(shared, None),
        Message::ControlStart { .. } | Message::ControlEnd { .. } | Message::TalkOn {} | Message::TalkOff {} => forward_to_helper(shared, msg),
        m if m.is_helper_bound() => forward_to_helper(shared, m),
        _ => vec![Message::error("unknown_type", "this message is not accepted from a host", false)],
    }
}

fn forward_to_helper(shared: &Arc<Shared>, m: Message) -> Vec<Message> {
    if shared.session.lock().unwrap().is_none() {
        return vec![Message::error("no_session", "start a session first", false)];
    }
    if !shared.send_to_helper(&ToHelper::Forward { message: m }) {
        return vec![Message::error("helper_unavailable", "the session helper is not running on this device", false)];
    }
    vec![]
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
    profile: Option<crate::shaping::ProfileSpec>,
) -> Vec<Message> {
    let host_fp = match shared.control.lock().unwrap().as_ref() {
        Some(c) => c.fp.clone(),
        None => return vec![],
    };
    if let Some(cur) = shared.session.lock().unwrap().as_ref() {
        if cur.id == id {
            return vec![Message::SessionStarted { session_id: id, streams: cur.streams.clone(), t_agent_us: shared.clock.now_us() }];
        }
        return vec![Message::error("session_active", "another session is running on this device", false)];
    }
    let wired = shared.wired_status();
    if !wired.ok {
        return vec![Message::error("wired_link_missing", "the wired lab link is down; results from this device would not be valid", false)];
    }
    let resolved = match profile.as_ref().map(|p| p.resolve()) {
        Some(Err(e)) => return vec![Message::error("bad_profile", &e, false)],
        Some(Ok(p)) => Some(p),
        None => None,
    };
    if !shared.helper_connected() {
        return vec![Message::error("helper_unavailable", "the session helper is not running on this device", false)];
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
    streams.push(StreamKind::Talk);

    let actions = shared.guard_event(Event::SessionStarted);
    shared.run_actions(actions);
    *shared.session.lock().unwrap() = Some(Session { id: id.clone(), host_fp, streams: streams.clone() });
    shared.send_to_helper(&shared.start_capture_message(&id, screen, camera, mic, fps, max_dimension));

    let mut out = vec![Message::SessionStarted { session_id: id, streams, t_agent_us: shared.clock.now_us() }];
    if let Some(p) = resolved {
        out.extend(apply_requested_profile(shared, Some(p)));
    }
    out
}

fn set_profile(shared: &Arc<Shared>, spec: Option<crate::shaping::ProfileSpec>) -> Vec<Message> {
    match spec {
        None => apply_requested_profile(shared, None),
        Some(spec) => match spec.resolve() {
            Ok(p) => apply_requested_profile(shared, Some(p)),
            Err(e) => vec![Message::error("bad_profile", &e, false)],
        },
    }
}

fn apply_requested_profile(shared: &Arc<Shared>, profile: Option<crate::shaping::Profile>) -> Vec<Message> {
    let iface = shared.shaping_status().interface;
    match profile {
        None => {
            let actions = shared.guard_event(Event::ProfileCleared);
            shared.run_actions(actions);
            let dry = shared.shaper.lock().unwrap().dry_run();
            vec![Message::ProfileConfirmed { profile: None, interface: iface, applied: !dry, dry_run: dry, note: Some("network rules cleared".into()) }]
        }
        Some(p) => {
            if !shared.shaping_status().available {
                return vec![Message::error("shaping_unavailable", "this device has no Wi-Fi interface configured for shaping", false)];
            }
            let actions = shared.guard_event(Event::ProfileRequested(p));
            let Some(Action::ApplyProfile(p)) = actions.into_iter().next() else {
                return vec![Message::error("no_session", "start a session before setting a profile", false)];
            };
            match shared.apply_profile(&p) {
                Ok(a) => vec![Message::ProfileConfirmed {
                    profile: Some(a.profile),
                    interface: Some(a.interface),
                    applied: !a.dry_run,
                    dry_run: a.dry_run,
                    note: a.dry_run.then(|| "dry run: rules were printed, not applied".to_string()),
                }],
                Err(e) => vec![Message::error("shaping_failed", &e.to_string(), false)],
            }
        }
    }
}

// ---- media out, talk in ----

async fn handle_media_out(shared: Arc<Shared>, stream: Tls, fp: String, kind: StreamKind, session_id: Option<String>) -> Result<()> {
    let (mut rd, mut wr) = tokio::io::split(stream);
    let ok = shared.session.lock().unwrap().as_ref().map(|s| s.host_fp == fp && Some(&s.id) == session_id.as_ref() && s.streams.contains(&kind)).unwrap_or(false);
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
        write_frame(&mut wr, &Frame::Text(t.to_json())).await?;
    }
    if kind != StreamKind::Mic {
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
                Ok(MediaItem::Frame(s, bytes)) if s == which => write_frame(wr, &Frame::Binary((*bytes).clone())).await?,
                Ok(MediaItem::Text(k, t)) if k == kind => write_frame(wr, &Frame::Text(t.to_json())).await?,
                Ok(_) => {}
                // The host is not keeping up: frames were dropped, so the picture needs a fresh start.
                Err(broadcast::error::RecvError::Lagged(_)) => {
                    if kind != StreamKind::Mic { shared.send_to_helper(&ToHelper::Keyframe { stream: kind }); }
                }
                Err(broadcast::error::RecvError::Closed) => return Ok(()),
            },
            b = bus.recv() => match b {
                Ok(Bus::SessionEnded) | Ok(Bus::Shutdown) => return Ok(()),
                Ok(Bus::Revoked(f)) if f == fp => return Ok(()),
                _ => {}
            },
            inb = in_rx.recv() => match inb {
                None | Some(None) => return Ok(()),
                Some(Some(Frame::Text(t))) => match MediaText::from_json(&t) {
                    Some(MediaText::Keyframe {}) | Some(MediaText::Restart {}) => { shared.send_to_helper(&ToHelper::Keyframe { stream: kind }); }
                    Some(MediaText::Ping {}) => write_frame(wr, &Frame::Text(MediaText::Pong {}.to_json())).await?,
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
    let ok = shared.session.lock().unwrap().as_ref().map(|s| s.host_fp == fp && Some(&s.id) == session_id.as_ref()).unwrap_or(false);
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
                Ok(Bus::Revoked(f)) if f == fp => break,
                _ => {}
            },
            inb = in_rx.recv() => match inb {
                None | Some(None) => break,
                // Opus blocks (kind 4) in WifiCamWire framing, stamped on the host's take clock; the helper plays them in order.
                Some(Some(Frame::Binary(b))) => {
                    if matches!(media::parse_header(&b), Some(h) if h.kind == media::FrameKind::Opus) {
                        if let Some(h) = shared.helper.lock().unwrap().as_ref() {
                            let _ = h.tx.send(Frame::Binary(helper_ipc::encode_media(MediaStream::Talk, &b)));
                        }
                    }
                }
                Some(Some(Frame::Text(t))) => {
                    if let Some(MediaText::Ping {}) = MediaText::from_json(&t) {
                        write_frame(&mut wr, &Frame::Text(MediaText::Pong {}.to_json())).await?;
                    }
                }
            },
        }
    }
    reader.abort();
    Ok(())
}

// ---- the session helper ----

async fn helper_accept_loop(shared: Arc<Shared>, l: UnixListener) {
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

async fn handle_helper(shared: Arc<Shared>, sock: tokio::net::UnixStream) -> Result<()> {
    let (mut rd, mut wr) = tokio::io::split(sock);
    let (tx, mut rx) = mpsc::unbounded_channel::<Frame>();
    let writer = tokio::spawn(async move {
        while let Some(f) = rx.recv().await {
            if write_frame(&mut wr, &f).await.is_err() {
                break;
            }
        }
    });
    // A newer helper replaces the old one; remember which one this is so a late exit does not unregister its successor.
    let my_tx = tx.clone();
    *shared.helper.lock().unwrap() = Some(HelperLink { tx, capabilities: Capabilities::default() });
    my_tx.send(Frame::Text(ToHelper::ServiceHello { v: helper_ipc::IPC_VERSION }.to_json()))?;
    shared.send_to_host(Message::DeviceConnected { device: "helper".into(), detail: None });
    shared.send_to_host(shared.status_message());

    // A helper that comes back mid-session picks the capture up again.
    if let Some(s) = shared.session.lock().unwrap().clone() {
        let (screen, camera, mic) = (s.streams.contains(&StreamKind::Screen), s.streams.contains(&StreamKind::Camera), s.streams.contains(&StreamKind::Mic));
        shared.send_to_helper(&shared.start_capture_message(&s.id, screen, camera, mic, None, None));
    }

    let result: Result<()> = async {
        while let Some(frame) = read_frame(&mut rd).await? {
            match frame {
                Frame::Text(t) => match FromHelper::from_json(&t) {
                    Ok(m) => on_helper_message(&shared, m),
                    Err(e) => log(format!("bad helper message: {e}")),
                },
                Frame::Binary(b) => {
                    if let Some((stream, frame)) = helper_ipc::decode_media(&b) {
                        let _ = shared.media.send(MediaItem::Frame(stream, Arc::new(frame.to_vec())));
                    }
                }
            }
        }
        Ok(())
    }
    .await;

    writer.abort();
    let mut h = shared.helper.lock().unwrap();
    if h.as_ref().map(|l| l.tx.same_channel(&my_tx)).unwrap_or(false) {
        *h = None;
        drop(h);
        shared.send_to_host(Message::DeviceLost { device: "helper".into(), reason: "the session helper disconnected".into() });
        shared.send_to_host(shared.status_message());
    }
    result
}

fn on_helper_message(shared: &Arc<Shared>, m: FromHelper) {
    match m {
        FromHelper::HelperHello { capabilities, .. } => {
            if let Some(h) = shared.helper.lock().unwrap().as_mut() {
                h.capabilities = capabilities;
            }
        }
        FromHelper::CaptureState { device, status, detail } => match status {
            CaptureStatus::Running => shared.send_to_host(Message::DeviceConnected { device, detail }),
            other => {
                let reason = detail.unwrap_or_else(|| format!("{other:?}").to_lowercase());
                shared.send_to_host(Message::DeviceLost { device, reason });
            }
        },
        FromHelper::StreamText { stream, text } => {
            shared.last_text.lock().unwrap().insert(stream, text.clone());
            let _ = shared.media.send(MediaItem::Text(stream, text));
        }
        FromHelper::Relay { message } => {
            if matches!(message, Message::InputEvent { .. } | Message::ControlStarted { .. } | Message::ControlDenied { .. } | Message::DeviceConnected { .. } | Message::DeviceLost { .. }) {
                shared.send_to_host(message);
            }
        }
    }
}

// ---- the admin socket ----

#[derive(Deserialize)]
struct AdminRequest {
    cmd: String,
    #[serde(default)]
    host: Option<String>,
}

#[derive(Serialize, Deserialize, Debug, Default)]
pub struct AdminReply {
    pub ok: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub data: Option<serde_json::Value>,
}

async fn admin_loop(shared: Arc<Shared>, l: UnixListener) {
    loop {
        let Ok((sock, _)) = l.accept().await else { continue };
        // The admin socket is mode 0600 in the service's folder; only its owner (root) gets this far.
        let shared = shared.clone();
        tokio::spawn(async move {
            let (rd, mut wr) = tokio::io::split(sock);
            let mut line = String::new();
            if BufReader::new(rd).read_line(&mut line).await.is_err() {
                return;
            }
            let reply = admin_command(&shared, &line);
            let _ = wr.write_all(format!("{}\n", serde_json::to_string(&reply).unwrap()).as_bytes()).await;
        });
    }
}

fn admin_command(shared: &Arc<Shared>, line: &str) -> AdminReply {
    let Ok(req) = serde_json::from_str::<AdminRequest>(line) else {
        return AdminReply { ok: false, error: Some("bad request".into()), data: None };
    };
    let fail = |e: &str| AdminReply { ok: false, error: Some(e.into()), data: None };
    let ok = |d: serde_json::Value| AdminReply { ok: true, error: None, data: Some(d) };
    match req.cmd.as_str() {
        "pair.open" => {
            let code = pairing::generate_code(&mut rand::thread_rng());
            shared.pairing.lock().unwrap().open(shared.now_ms(), code.clone());
            ok(serde_json::json!({ "code": code, "expires_in_s": pairing::WINDOW_MS / 1000, "device_id": shared.device.device_id, "name": shared.device.name }))
        }
        "status" => {
            let (open, remaining) = {
                let mut p = shared.pairing.lock().unwrap();
                let now = shared.now_ms();
                (p.is_open(now), p.remaining_ms(now) / 1000)
            };
            let peers: Vec<_> = shared.trust.lock().unwrap().peers().iter().map(|p| serde_json::json!({"name": p.name, "id": p.id, "fingerprint": p.fingerprint})).collect();
            let active = shared.shaper.lock().unwrap().active().map(|p| p.name.clone());
            ok(serde_json::json!({
                "device_id": shared.device.device_id,
                "name": shared.device.name,
                "fingerprint": shared.identity.fingerprint,
                "version": env!("CARGO_PKG_VERSION"),
                "helper_connected": shared.helper_connected(),
                "host_connected": shared.control.lock().unwrap().is_some(),
                "session": shared.session_id(),
                "wired": shared.wired_status(),
                "shaping": { "interface": shared.shaping_status().interface, "active_profile": active, "dry_run": shared.shaper.lock().unwrap().dry_run() },
                "pairing": { "open": open, "remaining_s": remaining },
                "paired_hosts": peers,
            }))
        }
        "unpair" => match req.host {
            Some(h) => {
                let gone = unpair(shared, &h);
                if gone.is_empty() { fail("no paired host matches that name, id or fingerprint") } else { ok(serde_json::json!({ "removed": gone.iter().map(|p| &p.name).collect::<Vec<_>>() })) }
            }
            None => fail("host is required"),
        },
        "profile.clear" => {
            shared.clear_rules();
            ok(serde_json::json!({ "cleared": true }))
        }
        _ => fail("unknown command"),
    }
}

/// `labagent pair|status|unpair|profile clear` call this: one line out, one line back.
pub async fn admin_request(socket: &std::path::Path, cmd: &str, host: Option<&str>) -> Result<AdminReply> {
    let mut s = tokio::net::UnixStream::connect(socket).await.map_err(|e| anyhow!("cannot reach the agent at {} ({e}). Is it running?", socket.display()))?;
    let req = serde_json::json!({ "cmd": cmd, "host": host });
    s.write_all(format!("{req}\n").as_bytes()).await?;
    let mut line = String::new();
    BufReader::new(s).read_line(&mut line).await?;
    Ok(serde_json::from_str(&line)?)
}
