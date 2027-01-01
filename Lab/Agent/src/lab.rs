//! The lab this computer is in (docs/specs/lab-admin.md LA5; PROTOCOL.md 14).
//!
//! The agent sends six signed requests to the lab's server. An answer can give a code to show, a lab name to ask
//! about, a laptop id to keep, say that this laptop was removed, or (to `here`) name one of the six requests of LA7
//! (`care.rs`). No address, version or text from the server is ever used.
//! HTTPS is the system `curl`, run through a `CommandRunner` with the body and headers on its standard input. The
//! requests are made by the service, which alone can read the identity key on every platform; `grlab join` and
//! `grlab leave` ask it over the admin socket. Nothing here logs a key, a signature, a code or an address.

use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use anyhow::Result;
use base64::Engine;
use rand::{Rng, RngCore};
use rcgen::{KeyPair, PublicKeyData, SigningKey};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use tokio::sync::{mpsc, watch, Notify};

use crate::care::{self, Ask, Ledger};
use crate::commands::{Command, CommandRunner, SystemRunner};
use crate::identity::{write_private, Identity};
use crate::live::permit::ServerKey;

/// Stands for "no server". `.invalid` never resolves, and nothing is sent to it anyway.
pub const PLACEHOLDER_SERVER: &str = "https://greenroom-lab.invalid";
/// The lab server's address: scheme and host, no path. Must be the server's own LAB_ORIGIN, which signatures name.
/// Lab is on Catalyst Development for now; the live address needs a new release, and laptops join again there.
/// A debug build has none, so that no test or trial run reaches the real server (`--server` names one).
pub const SERVER: &str = if cfg!(debug_assertions) { PLACEHOLDER_SERVER } else { LIVE_SERVER };
const LIVE_SERVER: &str = "https://greenroom-lab-50047860247.development.catalystappsail.in";
pub const NOT_YET: &str = "Labs are not available yet";

pub const JOIN_PATH: &str = "/api/labs/agent/join";
pub const JOINED_PATH: &str = "/api/labs/agent/joined";
pub const CONFIRM_PATH: &str = "/api/labs/agent/confirm";
pub const HERE_PATH: &str = "/api/labs/agent/here";
pub const LEAVE_PATH: &str = "/api/labs/agent/leave";
pub const DID_PATH: &str = "/api/labs/agent/did";
/// Live web sessions (`server/lab/API-live.md`).
pub const LIVE_PATH: &str = "/api/labs/agent/live";
pub const SIGNAL_PATH: &str = "/api/labs/agent/signal";
/// A recording on its way to WorkDrive (`upload.rs`).
pub const UPLOAD_PATH: &str = "/api/labs/agent/upload";
/// This build can run them: WebRTC is built for macOS and Windows.
const CAN_LIVE: bool = cfg!(any(target_os = "macos", windows));

const SIGNATURE_VERSION: &str = "greenroom-lab-agent-v1";
/// The largest answer read.
const ANSWER_CAP: usize = 8 * 1024;
/// The live poll's answer carries the offers.
const LIVE_ANSWER_CAP: usize = 64 * 1024;
const CONNECT_SECS: &str = "10";
const TOTAL_SECS: &str = "15";
/// An upload call: the server does its WorkDrive calls before it answers.
const UPLOAD_SECS: &str = "120";
/// A code is good for this long.
pub const CODE_LIFE: Duration = Duration::from_secs(10 * 60);
const HERE_EVERY: Duration = Duration::from_secs(60);
const HERE_SLOWEST: Duration = Duration::from_secs(10 * 60);
const NAME_LIMIT: usize = 60;

/// LA5's `fingerprint`: lower-case hex SHA-256 of the public key's SPKI DER. NOT `identity::fingerprint`, which is
/// that of the certificate and is what a paired host pins.
pub fn key_fingerprint(spki: &[u8]) -> String {
    hex::encode(Sha256::digest(spki))
}

/// The server's name as a signature covers it: lower case, with its port unless that is 443.
pub fn signed_host(server: &str) -> String {
    let host = server.split_once("://").map_or(server, |(_, rest)| rest).to_ascii_lowercase();
    host.strip_suffix(":443").unwrap_or(&host).to_string()
}

/// The exact text a request's signature covers. The host keeps a request signed for one server from being accepted
/// by another.
pub fn signed_text(host: &str, method: &str, path: &str, time_ms: u64, nonce: &str, body: &[u8]) -> String {
    format!("{SIGNATURE_VERSION}\n{host}\n{method}\n{path}\n{time_ms}\n{nonce}\n{}", hex::encode(Sha256::digest(body)))
}

/// The identity's own key, as the lab knows it.
pub struct LabKey {
    pair: KeyPair,
    spki: Vec<u8>,
}

impl LabKey {
    pub fn from_identity(identity: &Identity) -> Result<LabKey> {
        let pair = KeyPair::from_der_and_sign_algo(&identity.key, &rcgen::PKCS_ECDSA_P256_SHA256)?;
        let spki = pair.subject_public_key_info();
        Ok(LabKey { pair, spki })
    }

    pub fn public_key_base64(&self) -> String {
        base64::engine::general_purpose::STANDARD.encode(&self.spki)
    }

    pub fn fingerprint(&self) -> String {
        key_fingerprint(&self.spki)
    }

    /// Base64 of an ASN.1 DER ECDSA signature.
    pub fn sign(&self, text: &str) -> Result<String> {
        Ok(base64::engine::general_purpose::STANDARD.encode(self.pair.sign(text.as_bytes())?))
    }
}

/// A name that came from somewhere else, safe to print: no control or direction characters, not long.
pub fn clean_name(raw: &str) -> String {
    let hidden = |c: char| c.is_control() || matches!(c, '\u{ad}' | '\u{61c}' | '\u{180e}' | '\u{200b}'..='\u{200f}' | '\u{2028}'..='\u{202e}' | '\u{2060}'..='\u{206f}' | '\u{feff}' | '\u{e0000}'..='\u{e007f}');
    raw.chars().filter(|c| !hidden(*c)).take(NAME_LIMIT).collect::<String>().trim().to_string()
}

fn is_laptop_id(s: &str) -> bool {
    !s.is_empty() && s.len() <= 64 && s.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
}

/// `lab.json`: the lab this computer is in.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Eq)]
pub struct Membership {
    pub v: u32,
    pub laptop: String,
    pub lab: String,
    /// The `--server` of a debug build. A release build does not read it.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub server: Option<String>,
    /// The key the server signs permits and orders with (base64 SPKI DER, Ed25519). Taken once, never replaced.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub permit_key: Option<String>,
}

impl Membership {
    /// A missing, unreadable or damaged file is "in no lab".
    pub fn load(path: &Path) -> Option<Membership> {
        let mut m: Membership = serde_json::from_slice(&std::fs::read(path).ok()?).ok()?;
        m.lab = clean_name(&m.lab);
        (m.v == 1 && is_laptop_id(&m.laptop) && !m.lab.is_empty()).then_some(m)
    }

    fn save(&self, path: &Path) -> Result<()> {
        write_private(path, &serde_json::to_vec_pretty(self)?)
    }
}

/// An address a `--server` may name: https, or plain http to this computer (debug builds only).
pub fn debug_server(raw: &str) -> Option<String> {
    let s = raw.trim_end_matches('/');
    let (rest, local_only) = match (s.strip_prefix("https://"), s.strip_prefix("http://")) {
        (Some(rest), _) => (rest, false),
        (None, Some(rest)) => (rest, true),
        _ => return None,
    };
    let plain = !rest.is_empty() && rest.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-' | b':'));
    let local = rest.split(':').next().is_some_and(|h| h == "127.0.0.1" || h == "localhost");
    (plain && (!local_only || local)).then(|| s.to_string())
}

/// The system's curl (the one `update` uses too).
pub(crate) fn curl() -> String {
    #[cfg(windows)]
    return crate::win::system32("curl.exe");
    #[cfg(not(windows))]
    "/usr/bin/curl".into()
}

/// The model and system as the lab's pages show them ("MacBook Air", "macOS 15.2"), or plain words.
fn machine(runner: &mut dyn CommandRunner) -> (String, String) {
    let mut ask = |program: &str, args: &[&str]| runner.run(&Command::new(program, args)).ok().filter(|o| o.success).map(|o| o.output);
    #[cfg(windows)]
    let found = {
        let reg = crate::win::system32("reg.exe");
        let mut value = |key: &str, name: &str| ask(&reg, &["query", key, "/v", name]).and_then(|t| reg_value(&t, name));
        let model = value(r"HKLM\HARDWARE\DESCRIPTION\System\BIOS", "SystemFamily");
        let build = value(r"HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion", "CurrentBuildNumber").and_then(|b| b.parse::<u32>().ok());
        (model, build.map(|b| if b >= 22000 { "Windows 11".to_string() } else { "Windows 10".to_string() }))
    };
    #[cfg(not(windows))]
    let found = {
        let model = ask("/usr/sbin/system_profiler", &["SPHardwareDataType"]).and_then(|t| Some(t.lines().find_map(|l| l.trim().strip_prefix("Model Name:"))?.to_string()));
        let version = ask("/usr/bin/sw_vers", &["-productVersion"]).map(|v| format!("macOS {}", v.trim())).filter(|v| v != "macOS ");
        (model, version)
    };
    let (kind, os) = if cfg!(windows) { ("PC", "Windows") } else { ("Mac", "macOS") };
    let or = |found: Option<String>, plain: &str| found.map(|f| clean_name(&f)).filter(|f| !f.is_empty()).unwrap_or_else(|| plain.into());
    (or(found.0, kind), or(found.1, os))
}

/// One value out of what `reg query` prints.
#[cfg(windows)]
fn reg_value(text: &str, name: &str) -> Option<String> {
    let line = text.lines().find_map(|l| l.trim().strip_prefix(name))?;
    Some(line.trim().split_once(char::is_whitespace)?.1.trim().to_string())
}

/// A value in a curl config file, quoted.
pub(crate) fn quoted(value: &str) -> String {
    format!("\"{}\"", value.replace('\\', "\\\\").replace('"', "\\\"").replace('\n', "\\n").replace('\r', "\\r"))
}

/// One POST. The arguments carry only limits; the address, headers and body go in on standard input.
fn curl_command(url: &str, headers: &[(&str, &str)], body: &str, cap: usize) -> Command {
    let local = url.starts_with("http://");
    // `-q` must be first: it stops a `.curlrc` changing where this goes or what is written down.
    // No `-L`: a redirect is an answer like any other, and is not followed.
    let max = cap.to_string();
    let mut c = Command::new(
        &curl(),
        &["-q", "-s", "--globoff", "--proto", if local { "=http" } else { "=https" }, "--connect-timeout", CONNECT_SECS, "--max-time", if url.ends_with(UPLOAD_PATH) { UPLOAD_SECS } else { TOTAL_SECS }, "--max-filesize", &max, "--write-out", r"\n%{http_code}", "--config", "-"],
    );
    let mut config = format!("url = {}\nrequest = \"POST\"\n", quoted(url));
    if local {
        config.push_str("noproxy = \"*\"\n");
    }
    for (name, value) in headers {
        config.push_str(&format!("header = {}\n", quoted(&format!("{name}: {value}"))));
    }
    config.push_str(&format!("data-binary = {}\n", quoted(body)));
    c.input = Some(config);
    // The status line that `--write-out` adds is on top of the answer's own limit.
    c.max_output = Some(cap + 8);
    c
}

/// How the lab server is reached. One per agent.
pub struct LabClient {
    server: String,
    runner: Mutex<Box<dyn CommandRunner>>,
    /// Upload calls take long: their own runner, so that nothing else waits. None: a test's one runner does both.
    long: Option<Mutex<Box<dyn CommandRunner>>>,
    here_every: Duration,
}

impl std::fmt::Debug for LabClient {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("LabClient").finish_non_exhaustive()
    }
}

impl LabClient {
    pub fn system() -> LabClient {
        LabClient { server: SERVER.into(), runner: Mutex::new(Box::new(SystemRunner)), long: Some(Mutex::new(Box::new(SystemRunner))), here_every: HERE_EVERY }
    }

    /// Tests only: a stand-in for curl.
    #[cfg(debug_assertions)]
    pub fn for_tests(server: &str, runner: Box<dyn CommandRunner>, here_every: Duration) -> LabClient {
        LabClient { server: server.into(), runner: Mutex::new(runner), long: None, here_every }
    }

    /// The status and body, or nothing when the server was not reached (or said too much).
    fn post(&self, server: &str, key: &LabKey, path: &str, body: &str) -> Option<(u16, String)> {
        // Only the live poll may be answered at length.
        let cap = if path == LIVE_PATH || path == UPLOAD_PATH { LIVE_ANSWER_CAP } else { ANSWER_CAP };
        let time = SystemTime::now().duration_since(UNIX_EPOCH).ok()?.as_millis() as u64;
        let mut nonce = [0u8; 16];
        rand::rngs::OsRng.fill_bytes(&mut nonce);
        let nonce = hex::encode(nonce);
        let signature = key.sign(&signed_text(&signed_host(server), "POST", path, time, &nonce, body.as_bytes())).ok()?;
        let time = time.to_string();
        let headers = [("content-type", "application/json"), ("x-lab-time", time.as_str()), ("x-lab-nonce", nonce.as_str()), ("x-lab-signature", signature.as_str())];
        let command = curl_command(&format!("{server}{path}"), &headers, body, cap);
        let runner = self.long.as_ref().filter(|_| path == UPLOAD_PATH).unwrap_or(&self.runner);
        let out = runner.lock().ok()?.run(&command).ok()?;
        if !out.success {
            return None;
        }
        let (answer, status) = out.output.rsplit_once('\n')?;
        (answer.len() <= cap).then_some(())?;
        Some((status.trim().parse().ok()?, answer.to_string()))
    }
}

/// The fields of a 2xx answer; anything else is no answer.
fn ok_json(answer: &Option<(u16, String)>) -> Option<Value> {
    let (status, body) = answer.as_ref()?;
    (200..300).contains(status).then_some(())?;
    serde_json::from_str(body).ok()
}

/// The `permit_key` of an answer, when it is a key.
fn usable_key(answer: &Value) -> Option<String> {
    answer["permit_key"].as_str().filter(|k| CAN_LIVE && ServerKey::parse(k).is_some()).map(str::to_string)
}

/// The `code` of an error answer.
fn error_code(answer: &Option<(u16, String)>) -> Option<String> {
    serde_json::from_str::<Value>(&answer.as_ref()?.1).ok()?["code"].as_str().map(str::to_string)
}

/// What to tell the person when a request they are waiting on did not work. The server's own words are not shown.
fn trouble(answer: &Option<(u16, String)>) -> String {
    let clock = "This computer's date or time is wrong. Set them right, then try again.";
    match answer {
        Some(_) if error_code(answer).as_deref() == Some("clock") => clock.into(),
        Some(_) if error_code(answer).as_deref() == Some("expired") => "The code ran out. Start again for a new one.".into(),
        None => "Could not reach the lab's server. Check the internet connection and try again.".into(),
        Some((429, _)) => "Too many tries. Wait a few minutes and try again.".into(),
        Some((401 | 403, _)) => "The lab's server did not accept this computer.".into(),
        Some((status, _)) => format!("The lab's server could not do that (error {status}). Try again later."),
    }
}

/// How long until the next "here": about `every`, doubling with each failure up to ten minutes, never in step with
/// other laptops (`random` is in 0..1).
fn here_delay(every: Duration, failures: u32, random: f64) -> Duration {
    let slow = every.saturating_mul(1u32 << failures.min(10)).min(HERE_SLOWEST.max(every));
    slow.mul_f64(0.85 + 0.3 * random).min(HERE_SLOWEST.max(every))
}

/// A join that is under way.
struct Pending {
    server: String,
    until: Instant,
    /// Set once an admin has typed the code.
    lab: Option<String>,
}

#[derive(Debug, PartialEq, Eq)]
pub enum Here {
    /// In no lab: nothing was sent.
    NotSent,
    Linked,
    /// Linked, and the lab asks for something.
    Asked(Ask),
    /// The lab removed this computer, which has now forgotten it.
    Removed,
    Failed,
}

/// What the live poll said.
#[derive(Debug, PartialEq)]
pub enum Live {
    /// Nothing was sent: in no lab, or no key to check orders with.
    NotSent,
    /// The answer: the server's time, when to ask again, and the session that wants this laptop.
    /// `mac`: a session of the Lab Mac app that wants this laptop (`PROTOCOL.md` 18).
    Linked { time_ms: u64, every_ms: u64, session: Option<Value>, mac: Option<Value> },
    Removed,
    Failed,
}

/// The agent's side of labs. Every method blocks (curl); the service calls them off the runtime.
pub struct LabService {
    client: Arc<LabClient>,
    key: LabKey,
    file: PathBuf,
    /// Held while `lab.json` is read and changed.
    changing: Mutex<()>,
    pending: Mutex<Option<Pending>>,
    joined: Notify,
    /// `care.json`; taken only while `changing` is held.
    care: Mutex<Ledger>,
    /// One `did` at a time, in order.
    sending: Mutex<()>,
    /// The version this agent runs.
    version: String,
    /// This laptop's TLS certificate fingerprint and Bonjour id, when the Lab Mac app can connect to it by a permit.
    mac_hosts: Option<(String, String)>,
    /// The server offered a key that is not the pinned one: said once.
    other_key: std::sync::atomic::AtomicBool,
}

impl LabService {
    pub fn new(client: Arc<LabClient>, identity: &Identity, file: PathBuf) -> Result<LabService> {
        let care = Mutex::new(Ledger::load(file.with_file_name("care.json")));
        Ok(LabService { client, key: LabKey::from_identity(identity)?, file, changing: Mutex::new(()), pending: Mutex::new(None), joined: Notify::new(), care, sending: Mutex::new(()), version: env!("CARGO_PKG_VERSION").into(), mac_hosts: None, other_key: Default::default() })
    }

    /// The version `here` and the once-only record go by (the updater's, which tests set).
    pub fn running(mut self, version: &str) -> LabService {
        self.version = version.into();
        self
    }

    /// Tells the server this laptop lets a Lab Mac app in by a permit: its certificate and the id it advertises.
    pub fn for_mac_hosts(mut self, tls_fingerprint: &str, bonjour_id: &str) -> LabService {
        self.mac_hosts = Some((tls_fingerprint.into(), bonjour_id.into()));
        self
    }

    pub fn version(&self) -> &str {
        &self.version
    }

    /// The once-only record, only while this computer is still the laptop `laptop` (any laptop when None).
    pub fn with_care<T>(&self, laptop: Option<&str>, f: impl FnOnce(&mut Ledger, &str) -> T) -> Option<T> {
        let _guard = self.changing.lock().unwrap();
        let m = self.membership().filter(|m| laptop.is_none_or(|l| l == m.laptop))?;
        let mut ledger = self.care.lock().unwrap();
        ledger.belongs_to(&m.laptop);
        Some(f(&mut ledger, &m.laptop))
    }

    /// Sends the answers waiting to be sent, oldest first. What cannot be sent now stays for the next time.
    pub fn flush(&self) {
        let _one = self.sending.lock().unwrap();
        while let Some(m) = self.membership() {
            let server = self.server_for(m.server.as_deref());
            let Some(report) = self.with_care(Some(&m.laptop), |l, _| l.next_unsent()).flatten() else { return };
            if server == PLACEHOLDER_SERVER {
                return;
            }
            let mut body = json!({ "laptop": m.laptop, "id": report.id, "state": report.state });
            if let Some(reason) = report.reason {
                body["reason"] = json!(reason);
            }
            if !report.left_open.is_empty() {
                body["left_open"] = json!(report.left_open);
            }
            // A clock that is wrong, too many calls or a server in trouble pass; a request it will not take does not.
            match self.client.post(&server, &self.key, DID_PATH, &body.to_string()) {
                Some((200..=299 | 400 | 404 | 409 | 410 | 413, _)) => self.with_care(Some(&m.laptop), |l, _| l.sent(&report)),
                _ => return,
            };
        }
    }

    pub fn membership(&self) -> Option<Membership> {
        Membership::load(&self.file)
    }

    #[cfg_attr(not(debug_assertions), allow(unused_variables))]
    fn server_for(&self, asked: Option<&str>) -> String {
        #[cfg(debug_assertions)]
        if let Some(s) = asked.and_then(debug_server) {
            return s;
        }
        self.client.server.clone()
    }

    fn forget(&self, laptop: &str) {
        let _guard = self.changing.lock().unwrap();
        // Not a lab joined while the question about the old one was out.
        if self.membership().is_some_and(|m| m.laptop == laptop) {
            let _ = std::fs::remove_file(&self.file);
            self.care.lock().unwrap().clear();
        }
    }

    /// Asks for a code. `{already}` when in a lab, else `{code, expires_in_s}`.
    pub fn join(&self, name: &str, server: Option<&str>) -> Result<Value, String> {
        if let Some(m) = self.membership() {
            return Ok(json!({ "already": m.lab }));
        }
        let server = self.server_for(server);
        if server == PLACEHOLDER_SERVER {
            return Err(NOT_YET.into());
        }
        let (kind, os) = machine(self.client.runner.lock().map_err(|_| "The lab request failed.")?.as_mut());
        let name = Some(clean_name(name)).filter(|n| !n.is_empty()).unwrap_or_else(|| kind.clone());
        let body = json!({
            "key": self.key.public_key_base64(),
            "fingerprint": self.key.fingerprint(),
            "name": name,
            "kind": kind,
            "os": os,
            "version": env!("CARGO_PKG_VERSION"),
        });
        *self.pending.lock().unwrap() = None;
        let answer = self.client.post(&server, &self.key, JOIN_PATH, &body.to_string());
        let fields = ok_json(&answer).ok_or_else(|| trouble(&answer))?;
        let code = fields["code"].as_str().filter(|c| c.len() == 6 && c.bytes().all(|b| b.is_ascii_digit())).ok_or("The lab's server sent an answer this version does not understand.")?;
        // By this computer's clock, which may be a little off the server's: never longer than a code lives.
        let now = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_millis() as u64).unwrap_or(0);
        let left = fields["expires"].as_u64().and_then(|at| at.checked_sub(now)).map(Duration::from_millis).filter(|d| !d.is_zero() && *d <= CODE_LIFE).unwrap_or(CODE_LIFE);
        *self.pending.lock().unwrap() = Some(Pending { server, until: Instant::now() + CODE_LIFE, lab: None });
        Ok(json!({ "code": code, "expires_in_s": left.as_secs() }))
    }

    fn pending_server(&self) -> Option<String> {
        self.pending.lock().unwrap().as_ref().filter(|p| Instant::now() < p.until).map(|p| p.server.clone())
    }

    /// Has an admin typed the code? `{state: "waiting" | "expired" | "claimed", lab?, trouble?}`.
    pub fn joined(&self) -> Value {
        let Some(server) = self.pending_server() else { return json!({ "state": "expired" }) };
        let answer = self.client.post(&server, &self.key, JOINED_PATH, &json!({ "fingerprint": self.key.fingerprint() }).to_string());
        let Some(fields) = ok_json(&answer) else { return json!({ "state": "waiting", "trouble": true }) };
        match fields["state"].as_str() {
            Some("expired") => {
                *self.pending.lock().unwrap() = None;
                json!({ "state": "expired" })
            }
            Some("claimed") => {
                let lab = clean_name(fields["lab"].as_str().unwrap_or(""));
                if lab.is_empty() {
                    return json!({ "state": "waiting" });
                }
                if let Some(p) = self.pending.lock().unwrap().as_mut() {
                    p.lab = Some(lab.clone());
                    // The server counts its ten minutes again from when the code was typed.
                    p.until = Instant::now() + CODE_LIFE;
                }
                json!({ "state": "claimed", "lab": lab })
            }
            _ => json!({ "state": "waiting" }),
        }
    }

    /// The person's answer to "Join <lab>?". Only a yes, answered with a laptop id, joins.
    pub fn confirm(&self, yes: bool) -> Result<Value, String> {
        let Some((server, lab)) = self.pending.lock().unwrap().as_ref().and_then(|p| Some((p.server.clone(), p.lab.clone()?))) else {
            return Err("There is no join waiting for an answer.".into());
        };
        if self.membership().is_some() {
            return Err("This computer is already in a lab.".into());
        }
        let mut body = json!({ "fingerprint": self.key.fingerprint(), "yes": yes });
        if CAN_LIVE && yes {
            body["live"] = json!(1);
        }
        let body = body.to_string();
        // The same yes twice answers the same laptop, so a lost answer is asked for once more.
        let answer = self.client.post(&server, &self.key, CONFIRM_PATH, &body).or_else(|| self.client.post(&server, &self.key, CONFIRM_PATH, &body));
        *self.pending.lock().unwrap() = None;
        if !yes {
            return Ok(json!({}));
        }
        let fields = ok_json(&answer).ok_or_else(|| trouble(&answer))?;
        let laptop = fields["laptop"].as_str().filter(|s| is_laptop_id(s)).ok_or("The lab's server sent an answer this version does not understand.")?;
        let permit_key = usable_key(&fields);
        let membership = Membership { v: 1, laptop: laptop.into(), lab: lab.clone(), server: (server != self.client.server).then_some(server), permit_key };
        let saved = {
            let _guard = self.changing.lock().unwrap();
            self.care.lock().unwrap().clear();
            membership.save(&self.file)
        };
        saved.map_err(|_| "Could not save the lab on this computer.")?;
        self.joined.notify_one();
        Ok(json!({ "lab": lab }))
    }

    /// Leaves, telling the server when it can be told. `{lab: null}` when in no lab.
    pub fn leave(&self) -> Result<Value, String> {
        let Some(m) = self.membership() else { return Ok(json!({ "lab": null })) };
        let server = self.server_for(m.server.as_deref());
        let told = server != PLACEHOLDER_SERVER && ok_json_status(&self.client.post(&server, &self.key, LEAVE_PATH, &json!({ "laptop": m.laptop }).to_string()));
        {
            let _guard = self.changing.lock().unwrap();
            match std::fs::remove_file(&self.file) {
                Err(e) if e.kind() != std::io::ErrorKind::NotFound => return Err("Could not remove the lab from this computer.".into()),
                _ => {}
            }
            self.care.lock().unwrap().clear();
        }
        Ok(json!({ "lab": m.lab, "told": told }))
    }

    /// One "here", with what `health` says of this computer; unsent answers go first. Only a 200 saying `removed`
    /// forgets the lab, and only a 200 saying `linked` can ask for something.
    pub fn say_here(&self, mut health: Value) -> Here {
        let Some(m) = self.membership() else { return Here::NotSent };
        let server = self.server_for(m.server.as_deref());
        if server == PLACEHOLDER_SERVER {
            return Here::NotSent;
        }
        self.flush();
        if let Some(code) = self.with_care(Some(&m.laptop), |l, _| l.update_failed(&self.version)).flatten() {
            health["update_failed"] = json!(code);
        }
        let mut body = json!({ "laptop": m.laptop, "version": self.version, "care": 1, "health": health });
        if CAN_LIVE {
            // With `care`, this is how the server learns this laptop can be put in a session.
            body["live"] = json!(1);
        }
        if let Some((tls, bonjour)) = &self.mac_hosts {
            body["mac"] = json!(1);
            body["tls"] = json!(tls);
            body["bonjour"] = json!(bonjour);
        }
        let body = body.to_string();
        let answer = self.client.post(&server, &self.key, HERE_PATH, &body);
        let state = answer.as_ref().filter(|(status, _)| *status == 200).and_then(|(_, b)| serde_json::from_str::<Value>(b).ok());
        match state.as_ref().and_then(|v| v["state"].as_str()) {
            Some("linked") => {
                if let Some(v) = &state {
                    self.pin(&m.laptop, v);
                }
                state.as_ref().and_then(care::ask_of).map_or(Here::Linked, Here::Asked)
            }
            Some("removed") => {
                self.forget(&m.laptop);
                Here::Removed
            }
            _ => Here::Failed,
        }
    }

    /// Keeps the first key the server names; a different one later changes nothing.
    fn pin(&self, laptop: &str, answer: &Value) {
        let Some(offered) = usable_key(answer) else { return };
        let _guard = self.changing.lock().unwrap();
        let Some(mut m) = self.membership().filter(|m| m.laptop == laptop) else { return };
        match &m.permit_key {
            None => {
                m.permit_key = Some(offered);
                let _ = m.save(&self.file);
            }
            Some(pinned) if *pinned != offered => self.other_key.store(true, std::sync::atomic::Ordering::SeqCst),
            Some(_) => {}
        }
    }

    /// The pinned key of the lab this computer is in.
    pub fn server_key(&self) -> Option<ServerKey> {
        ServerKey::parse(self.membership()?.permit_key.as_deref()?)
    }

    /// The live poll (`server/lab/API-live.md`). `body` is completed with the laptop's id.
    pub fn live(&self, mut body: Value) -> Live {
        let Some(m) = self.membership().filter(|m| m.permit_key.is_some()) else { return Live::NotSent };
        let server = self.server_for(m.server.as_deref());
        if server == PLACEHOLDER_SERVER {
            return Live::NotSent;
        }
        body["laptop"] = json!(m.laptop);
        body["live"] = json!(1);
        let answer = self.client.post(&server, &self.key, LIVE_PATH, &body.to_string());
        let Some(mut v) = answer.as_ref().filter(|(status, _)| *status == 200).and_then(|(_, b)| serde_json::from_str::<Value>(b).ok()) else { return Live::Failed };
        match v["state"].as_str() {
            Some("linked") => Live::Linked {
                time_ms: v["time"].as_u64().unwrap_or(0),
                every_ms: v["every"].as_u64().unwrap_or(5_000),
                session: Some(v["session"].take()).filter(|s| s.is_object()),
                mac: Some(v["mac"].take()).filter(|s| s.is_object()),
            },
            Some("removed") => {
                self.forget(&m.laptop);
                Live::Removed
            }
            _ => Live::Failed,
        }
    }

    /// One call of a recording's upload: the status and body, or nothing when the server was not reached. `laptop`:
    /// who this computer was when the recording was made.
    pub fn upload(&self, laptop: &str, mut body: Value) -> Option<(u16, Value)> {
        let m = self.membership().filter(|m| m.laptop == laptop)?;
        let server = self.server_for(m.server.as_deref());
        if server == PLACEHOLDER_SERVER {
            return None;
        }
        body["laptop"] = json!(m.laptop);
        let (status, answer) = self.client.post(&server, &self.key, UPLOAD_PATH, &body.to_string())?;
        Some((status, serde_json::from_str(&answer).ok()?))
    }

    /// One signal to a browser. False when the server did not take it.
    pub fn signal(&self, mut body: Value) -> bool {
        let Some(m) = self.membership() else { return false };
        let server = self.server_for(m.server.as_deref());
        if server == PLACEHOLDER_SERVER {
            return false;
        }
        body["laptop"] = json!(m.laptop);
        ok_json_status(&self.client.post(&server, &self.key, SIGNAL_PATH, &body.to_string()))
    }

    /// The laptop's signature over `text`, with the key it joined with.
    pub fn sign(&self, text: &str) -> Option<String> {
        self.key.sign(text).ok()
    }

    /// Says "here" until the agent stops. A thread of its own carries each request, so nothing else waits on the
    /// server and stopping the agent does not either.
    pub async fn here_loop(
        self: Arc<Self>,
        mut stop: watch::Receiver<bool>,
        log: fn(&str),
        health: Arc<dyn Fn() -> Value + Send + Sync>,
        asks: mpsc::UnboundedSender<(String, Ask)>,
    ) {
        let every = self.client.here_every;
        let mut failures = 0u32;
        let first = every.mul_f64(rand::thread_rng().gen::<f64>() / 10.0);
        let mut delay = first;
        loop {
            tokio::select! {
                _ = stop.changed() => return,
                _ = tokio::time::sleep(delay) => {}
                _ = self.joined.notified() => failures = 0,
            }
            let me = self.clone();
            let now = health();
            // The laptop id is read first: an answer to it is not acted on by a later join.
            let laptop = self.membership().map(|m| m.laptop);
            let said = off_runtime(move || me.say_here(now));
            let said = tokio::select! {
                _ = stop.changed() => return,
                r = said => r.unwrap_or(Here::Failed),
            };
            match said {
                Here::Failed => {
                    if failures == 0 {
                        log("the lab's server did not answer; trying less often until it does");
                    }
                    failures = failures.saturating_add(1);
                }
                Here::Removed => {
                    log("this computer was removed from its lab");
                    failures = 0;
                }
                Here::Linked | Here::NotSent => {
                    failures = 0;
                    if self.other_key.swap(false, std::sync::atomic::Ordering::SeqCst) {
                        log("the lab's server offered a different signing key; it is ignored (grlab leave and join again to change it)");
                    }
                }
                Here::Asked(ask) => {
                    failures = 0;
                    if let Some(laptop) = laptop {
                        let _ = asks.send((laptop, ask));
                    }
                }
            }
            delay = here_delay(every, failures, rand::thread_rng().gen());
        }
    }
}

fn ok_json_status(answer: &Option<(u16, String)>) -> bool {
    answer.as_ref().is_some_and(|(status, _)| (200..300).contains(status))
}

/// Runs a blocking call on a thread nothing waits for. None when it panicked.
pub async fn off_runtime<T: Send + 'static>(f: impl FnOnce() -> T + Send + 'static) -> Option<T> {
    let (tx, rx) = tokio::sync::oneshot::channel();
    std::thread::spawn(move || {
        let _ = tx.send(f());
    });
    rx.await.ok()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::commands::CommandOutput;
    use std::collections::VecDeque;

    /// Answers each request with the next of `answers` (None: curl failed) and keeps what was asked.
    type Answers = VecDeque<Option<(u16, String)>>;

    #[derive(Clone, Default)]
    struct StandIn {
        answers: Arc<Mutex<Answers>>,
        asked: Arc<Mutex<Vec<Command>>>,
    }

    impl CommandRunner for StandIn {
        fn run(&mut self, cmd: &Command) -> Result<CommandOutput> {
            // Only curl is scripted; what the computer is, is left unanswered.
            if !cmd.program.ends_with("curl") && !cmd.program.ends_with("curl.exe") {
                anyhow::bail!("not here");
            }
            self.asked.lock().unwrap().push(cmd.clone());
            let (status, body) = self.answers.lock().unwrap().pop_front().flatten().ok_or_else(|| anyhow::anyhow!("no route"))?;
            Ok(CommandOutput { success: true, output: format!("{body}\n{status}") })
        }
    }

    impl StandIn {
        fn answer(&self, status: u16, body: &str) {
            self.answers.lock().unwrap().push_back(Some((status, body.into())));
        }
        fn fail(&self) {
            self.answers.lock().unwrap().push_back(None);
        }
        fn count(&self) -> usize {
            self.asked.lock().unwrap().len()
        }
    }

    const SERVER_UNDER_TEST: &str = "https://lab.test";

    fn service(dir: &Path, server: &str) -> (LabService, StandIn) {
        let stand_in = StandIn::default();
        let client = LabClient::for_tests(server, Box::new(stand_in.clone()), Duration::from_secs(60));
        let identity = Identity::generate("test").unwrap();
        (LabService::new(Arc::new(client), &identity, dir.join("lab.json")).unwrap(), stand_in)
    }

    fn member(dir: &Path) -> Membership {
        let m = Membership { v: 1, laptop: "lp_1".into(), lab: "Acme lab".into(), server: None, permit_key: None };
        m.save(&dir.join("lab.json")).unwrap();
        m
    }

    fn verifies(spki: &[u8], text: &str, signature: &str) -> bool {
        // The point is the last 65 bytes of a P-256 SPKI.
        let point = &spki[spki.len() - 65..];
        let sig = base64::engine::general_purpose::STANDARD.decode(signature).unwrap();
        ring::signature::UnparsedPublicKey::new(&ring::signature::ECDSA_P256_SHA256_ASN1, point).verify(text.as_bytes(), &sig).is_ok()
    }

    #[test]
    fn the_shared_vector_is_what_this_agent_signs() {
        let v: Value = serde_json::from_str(include_str!("../tests/data/lab-signature.json")).unwrap();
        let text = |k: &str| v[k].as_str().unwrap().to_string();
        let b64 = |k: &str| base64::engine::general_purpose::STANDARD.decode(text(k)).unwrap();
        let body = text("body");
        assert_eq!(signed_text(&text("host"), &text("method"), &text("path"), v["time"].as_u64().unwrap(), &text("nonce"), body.as_bytes()), text("signed_text"));
        assert_eq!(hex::encode(Sha256::digest(body.as_bytes())), text("body_sha256"));
        assert_eq!(key_fingerprint(&b64("public_key_spki")), text("fingerprint"));
        assert!(verifies(&b64("public_key_spki"), &text("signed_text"), &text("signature")));
        // The private key in the file is the same pair.
        let mut identity = Identity::generate("vector").unwrap();
        identity.key = rustls::pki_types::PrivateKeyDer::Pkcs8(b64("private_key_pkcs8").into());
        let key = LabKey::from_identity(&identity).unwrap();
        assert_eq!(key.public_key_base64(), text("public_key_spki"));
        assert!(verifies(&b64("public_key_spki"), &text("signed_text"), &key.sign(&text("signed_text")).unwrap()));
    }

    #[test]
    fn the_signed_host_is_lower_case_and_drops_only_port_443() {
        for (server, host) in [
            ("https://Lab.Example.com", "lab.example.com"),
            ("https://lab.example.com:443", "lab.example.com"),
            ("https://lab.example.com:8443", "lab.example.com:8443"),
            ("https://lab.example.com:4430", "lab.example.com:4430"),
            ("http://127.0.0.1:8080", "127.0.0.1:8080"),
        ] {
            assert_eq!(signed_host(server), host, "{server}");
        }
    }

    #[test]
    fn the_key_fingerprint_is_not_the_certificate_fingerprint() {
        let identity = Identity::generate("test").unwrap();
        let key = LabKey::from_identity(&identity).unwrap();
        assert_ne!(key.fingerprint(), identity.fingerprint);
        let cert = identity.cert.as_ref();
        assert!(cert.windows(key.spki.len()).any(|w| w == key.spki), "it is the key in the certificate");
    }

    #[test]
    fn a_request_is_signed_limited_and_keeps_its_body_and_headers_off_the_command_line() {
        let dir = tempfile::tempdir().unwrap();
        let (lab, stand_in) = service(dir.path(), SERVER_UNDER_TEST);
        stand_in.answer(200, r#"{"code":"123456","expires":0}"#);
        lab.join("Lab \"Mac\" \\ one", None).unwrap();
        let cmd = stand_in.asked.lock().unwrap()[0].clone();
        let shown = cmd.display();
        assert_eq!(cmd.args[0], "-q", "no .curlrc");
        for part in ["--proto =https", "--connect-timeout 10", "--max-time 15", "--max-filesize 8192", "--config -"] {
            assert!(shown.contains(part), "{shown}");
        }
        assert!(!cmd.args.iter().any(|a| a == "-L" || a == "--location"));
        for secret in ["lab.test", "x-lab", "fingerprint"] {
            assert!(!shown.contains(secret), "{shown}");
        }
        assert_eq!(cmd.max_output, Some(ANSWER_CAP + 8));

        let input = cmd.input.unwrap();
        let value = |line: &str| -> String {
            let quoted = line.split_once(" = ").unwrap().1;
            quoted[1..quoted.len() - 1].replace("\\\"", "\"").replace("\\\\", "\\")
        };
        let lines: Vec<&str> = input.lines().collect();
        assert_eq!(value(lines[0]), format!("{SERVER_UNDER_TEST}{JOIN_PATH}"));
        let header = |name: &str| lines.iter().filter(|l| l.starts_with("header")).map(|l| value(l)).find_map(|h| h.strip_prefix(&format!("{name}: ")).map(str::to_string)).unwrap();
        let body = value(lines.iter().find(|l| l.starts_with("data-binary")).unwrap());
        let sent: Value = serde_json::from_str(&body).unwrap();
        assert_eq!(sent["name"], "Lab \"Mac\" \\ one");
        assert_eq!(sent.as_object().unwrap().keys().map(String::as_str).collect::<std::collections::BTreeSet<_>>(), ["fingerprint", "key", "kind", "name", "os", "version"].into());
        assert_eq!(header("x-lab-nonce").len(), 32);
        let text = signed_text("lab.test", "POST", JOIN_PATH, header("x-lab-time").parse().unwrap(), &header("x-lab-nonce"), body.as_bytes());
        assert!(verifies(&lab.key.spki, &text, &header("x-lab-signature")));
    }

    #[test]
    fn with_no_server_yet_nothing_is_sent() {
        let dir = tempfile::tempdir().unwrap();
        let (lab, stand_in) = service(dir.path(), PLACEHOLDER_SERVER);
        assert_eq!(lab.join("x", None).unwrap_err(), NOT_YET);
        member(dir.path());
        assert_eq!(lab.say_here(json!({})), Here::NotSent);
        assert_eq!(lab.leave().unwrap()["told"], false);
        assert_eq!(stand_in.count(), 0);
        assert!(lab.membership().is_none());
    }

    #[test]
    fn joining_takes_a_code_a_name_a_yes_and_a_laptop_id() {
        let dir = tempfile::tempdir().unwrap();
        let (lab, stand_in) = service(dir.path(), SERVER_UNDER_TEST);
        assert_eq!(lab.joined()["state"], "expired", "nothing asked yet");
        assert!(lab.confirm(true).is_err());

        stand_in.answer(200, r#"{"code":"000123","expires":1}"#);
        let offer = lab.join("Mac", None).unwrap();
        assert_eq!((offer["code"].as_str(), offer["expires_in_s"].as_u64()), (Some("000123"), Some(600)));
        stand_in.answer(200, r#"{"state":"waiting"}"#);
        assert_eq!(lab.joined()["state"], "waiting");
        stand_in.fail();
        assert_eq!(lab.joined()["trouble"], true);
        assert!(lab.confirm(true).is_err(), "nobody has typed the code");
        stand_in.answer(200, "{\"state\":\"claimed\",\"lab\":\"\\u001b[2JAcme\\u202e lab\\r\\n\"}");
        assert_eq!(lab.joined()["lab"], "[2JAcme lab");
        stand_in.answer(200, r#"{"laptop":"../../etc"}"#);
        assert!(lab.confirm(true).is_err());
        assert!(lab.membership().is_none());

        for yes in [false, true] {
            stand_in.answer(200, r#"{"code":"000123"}"#);
            lab.join("Mac", None).unwrap();
            stand_in.answer(200, r#"{"state":"claimed","lab":"Acme"}"#);
            lab.joined();
            stand_in.answer(200, r#"{"laptop":"lp_9","extra":{"run":"rm"}}"#);
            lab.confirm(yes).unwrap();
            assert_eq!(lab.membership().is_some(), yes);
        }
        assert_eq!(lab.membership().unwrap(), Membership { v: 1, laptop: "lp_9".into(), lab: "Acme".into(), server: None, permit_key: None });
        let before = stand_in.count();
        assert_eq!(lab.join("Mac", None).unwrap()["already"], "Acme");
        assert_eq!(stand_in.count(), before, "already in a lab: nothing is sent");
    }

    #[test]
    fn odd_codes_and_refusals_are_not_shown() {
        let dir = tempfile::tempdir().unwrap();
        let (lab, stand_in) = service(dir.path(), SERVER_UNDER_TEST);
        stand_in.answer(401, r#"{"code":"clock","error":"x","time":1}"#);
        assert!(lab.join("Mac", None).unwrap_err().contains("date or time"));
        for (status, body) in [(200, r#"{"code":"12345"}"#), (200, r#"{"code":"1234567"}"#), (200, "<html>"), (302, r#"{"code":"123456"}"#), (429, "{}"), (401, "{}"), (500, "secret words")] {
            stand_in.answer(status, body);
            let e = lab.join("Mac", None).unwrap_err();
            assert!(!e.contains("secret") && lab.pending_server().is_none(), "{status} {body}: {e}");
        }
        stand_in.answer(200, &format!(r#"{{"code":"123456","pad":"{}"}}"#, "x".repeat(ANSWER_CAP)));
        assert!(lab.join("Mac", None).is_err(), "too long an answer");
    }

    #[test]
    fn a_lost_answer_to_yes_is_asked_for_again() {
        let dir = tempfile::tempdir().unwrap();
        let (lab, stand_in) = service(dir.path(), SERVER_UNDER_TEST);
        stand_in.answer(200, r#"{"code":"000123"}"#);
        lab.join("", None).unwrap();
        stand_in.answer(200, r#"{"state":"claimed","lab":"Acme"}"#);
        lab.joined();
        stand_in.fail();
        stand_in.answer(200, r#"{"laptop":"lp_9"}"#);
        lab.confirm(true).unwrap();
        assert_eq!((stand_in.count(), lab.membership().unwrap().laptop.as_str()), (4, "lp_9"));
    }

    #[test]
    fn the_computer_is_described_or_named_plainly() {
        struct Says(&'static str);
        impl CommandRunner for Says {
            fn run(&mut self, cmd: &Command) -> Result<CommandOutput> {
                let output = if cmd.program.ends_with("sw_vers") { "15.2\n".to_string() } else { self.0.to_string() };
                Ok(CommandOutput { success: true, output })
            }
        }
        #[cfg(not(windows))]
        assert_eq!(machine(&mut Says("Hardware:\n      Model Name: MacBook Air\n")), ("MacBook Air".into(), "macOS 15.2".into()));
        let (kind, _) = machine(&mut Says(""));
        assert_eq!(kind, if cfg!(windows) { "PC" } else { "Mac" });
    }

    #[test]
    fn only_a_200_saying_removed_forgets_the_lab() {
        let dir = tempfile::tempdir().unwrap();
        let (lab, stand_in) = service(dir.path(), SERVER_UNDER_TEST);
        assert_eq!(lab.say_here(json!({})), Here::NotSent);
        assert_eq!(stand_in.count(), 0);
        let m = member(dir.path());
        stand_in.fail();
        for (status, body) in [(201, r#"{"state":"removed"}"#), (404, r#"{"state":"removed"}"#), (500, ""), (200, ""), (200, "removed"), (200, r#"["removed"]"#), (200, r#"{"state":"Removed"}"#), (200, r#"{"removed":true}"#)] {
            stand_in.answer(status, body);
        }
        for _ in 0..9 {
            assert_eq!(lab.say_here(json!({})), Here::Failed);
            assert_eq!(lab.membership().as_ref(), Some(&m));
        }
        stand_in.answer(200, r#"{"state":"linked"}"#);
        assert_eq!(lab.say_here(json!({})), Here::Linked);
        stand_in.answer(200, r#"{"state":"removed","command":"restart"}"#);
        assert_eq!(lab.say_here(json!({})), Here::Removed);
        assert!(lab.membership().is_none());
    }

    #[test]
    fn leaving_forgets_the_lab_even_when_the_server_cannot_be_told() {
        let dir = tempfile::tempdir().unwrap();
        let (lab, stand_in) = service(dir.path(), SERVER_UNDER_TEST);
        assert!(lab.leave().unwrap()["lab"].is_null());
        for told in [true, false] {
            member(dir.path());
            if told {
                stand_in.answer(200, "{}");
            } else {
                stand_in.fail();
            }
            assert_eq!(lab.leave().unwrap(), json!({ "lab": "Acme lab", "told": told }));
            assert!(lab.membership().is_none());
        }
    }

    #[test]
    fn the_first_key_the_server_names_is_the_one_kept() {
        let dir = tempfile::tempdir().unwrap();
        let (lab, stand_in) = service(dir.path(), SERVER_UNDER_TEST);
        member(dir.path());
        assert_eq!(lab.live(json!({})), Live::NotSent, "no key to check an order with");
        assert_eq!(stand_in.count(), 0);
        let (first, second) = (crate::live::permit::tests::Server::new(), crate::live::permit::tests::Server::new());
        stand_in.answer(200, r#"{"state":"linked","permit_key":"not a key"}"#);
        lab.say_here(json!({}));
        assert!(lab.membership().unwrap().permit_key.is_none());
        for key in [&first, &second] {
            stand_in.answer(200, &json!({"state": "linked", "permit_key": key.public_b64()}).to_string());
            lab.say_here(json!({}));
        }
        if CAN_LIVE {
            assert_eq!(lab.server_key().unwrap().kid(), first.key().kid(), "a different key later changes nothing");
        }
    }

    #[cfg(any(target_os = "macos", windows))]
    #[test]
    fn only_the_live_poll_may_be_answered_at_length_and_it_can_remove_the_laptop() {
        let dir = tempfile::tempdir().unwrap();
        let (lab, stand_in) = service(dir.path(), SERVER_UNDER_TEST);
        let mut m = member(dir.path());
        m.permit_key = Some(crate::live::permit::tests::Server::new().public_b64());
        m.save(&dir.path().join("lab.json")).unwrap();
        let long = json!({"state": "linked", "time": 5, "every": 1000, "session": {"id": "s", "pad": "x".repeat(40_000)}}).to_string();
        stand_in.answer(200, &long);
        let Live::Linked { time_ms: 5, every_ms: 1000, session: Some(session), mac: None } = lab.live(json!({})) else { panic!("a long answer is read") };
        assert_eq!(session["id"], "s");
        assert!(stand_in.asked.lock().unwrap()[0].display().contains("--max-filesize 65536"));
        stand_in.answer(200, &format!(r#"{{"state":"linked","pad":"{}"}}"#, "x".repeat(LIVE_ANSWER_CAP)));
        assert_eq!(lab.live(json!({})), Live::Failed);
        stand_in.answer(200, r#"{"state":"linked","session":null}"#);
        assert!(matches!(lab.live(json!({})), Live::Linked { session: None, .. }));
        stand_in.answer(503, r#"{"state":"removed"}"#);
        assert_eq!(lab.live(json!({})), Live::Failed);
        stand_in.answer(200, r#"{"state":"removed"}"#);
        assert_eq!(lab.live(json!({})), Live::Removed);
        assert!(lab.membership().is_none());
    }

    #[test]
    fn a_damaged_file_means_in_no_lab() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("lab.json");
        assert!(Membership::load(&path).is_none());
        for text in ["", "{", "null", r#"{"v":2,"laptop":"a","lab":"b"}"#, r#"{"v":1,"laptop":"a b","lab":"b"}"#, r#"{"v":1,"laptop":"a","lab":""}"#, "\u{0}\u{1}"] {
            std::fs::write(&path, text).unwrap();
            assert!(Membership::load(&path).is_none(), "{text:?}");
        }
        std::fs::remove_file(&path).unwrap();
        member(dir.path());
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            assert_eq!(std::fs::metadata(&path).unwrap().permissions().mode() & 0o777, 0o600);
        }
    }

    #[test]
    fn names_are_made_safe_to_print() {
        assert_eq!(clean_name("  Acme\u{7}\u{9b}31m \u{2066}lab\u{feff}\n"), "Acme31m lab");
        assert_eq!(clean_name(&"é".repeat(500)).chars().count(), NAME_LIMIT);
    }

    #[test]
    fn a_debug_server_is_https_or_this_computer() {
        assert_eq!(debug_server("https://lab.example.com/").as_deref(), Some("https://lab.example.com"));
        assert_eq!(debug_server("http://127.0.0.1:8080").as_deref(), Some("http://127.0.0.1:8080"));
        for bad in ["http://lab.example.com", "http://127.0.0.1.example.com", "ftp://x", "https://", "https://a/b", "https://u@h", "https://a b", "lab.example.com"] {
            assert_eq!(debug_server(bad), None, "{bad}");
        }
    }

    #[test]
    fn here_slows_down_to_ten_minutes_with_jitter() {
        let at = |failures, random| here_delay(HERE_EVERY, failures, random);
        assert_eq!(at(0, 0.0), Duration::from_secs(51));
        assert!(at(0, 0.999) < Duration::from_secs(70));
        assert!(at(1, 0.0) > Duration::from_secs(100));
        for failures in [4, 10, 1000, u32::MAX] {
            assert!(at(failures, 0.999) <= HERE_SLOWEST);
            assert!(at(failures, 0.0) >= HERE_SLOWEST.mul_f64(0.85));
        }
    }
}
