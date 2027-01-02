//! Machine controls (PROTOCOL.md 6.14 to 6.16): the command names, their checks, the rate limits and confirm
//! tokens, the power commands the service runs itself, and the MAC address of the interface the host reached
//! us on. Everything but `interface_of` is pure.

use std::collections::{HashMap, VecDeque};
#[cfg(not(windows))]
use std::net::IpAddr;
use std::sync::{Arc, Mutex};

use crate::commands::{Command, CommandRunner};
use crate::protocol::CommandRequest;
use crate::who::{Does, Who};

/// Every command a host may send (`command.name`), who may send it and whether it only reads. The same strings are
/// the capability names. A command is added here, with its senders, or it does not exist.
const COMMAND_TABLE: &[(&str, Who, Does)] = &[
    ("power.lock", Who::OtherMac, Does::Acts),
    ("power.display_sleep", Who::OtherMac, Does::Acts),
    ("power.sleep", Who::Paired, Does::Acts),
    ("power.mode", Who::OtherMac, Does::Acts),
    ("power.display_wake", Who::OtherMac, Does::Acts),
    ("power.restart", Who::Paired, Does::Acts),
    ("power.log_out", Who::Paired, Does::Acts),
    ("power.shutdown", Who::Paired, Does::Acts),
    ("power.keep_awake", Who::OtherMac, Does::Acts),
    ("apps.list", Who::AnyMac, Does::Reads),
    ("apps.open", Who::AnyMac, Does::Acts),
    ("apps.open_url", Who::AnyMac, Does::Acts),
    ("apps.quit", Who::OtherMac, Does::Acts),
    ("apps.force_quit", Who::OtherMac, Does::Acts),
    ("apps.hide_others", Who::OtherMac, Does::Acts),
    ("display.night_shift", Who::OtherMac, Does::Acts),
    ("display.appearance", Who::OtherMac, Does::Acts),
    ("display.select", Who::OtherMac, Does::Acts),
    ("audio.list_outputs", Who::OtherMac, Does::Reads),
    ("audio.set_output", Who::OtherMac, Does::Acts),
    ("audio.set_input_volume", Who::OtherMac, Does::Acts),
    ("focus.dnd", Who::OtherMac, Does::Acts),
    ("input.type_text", Who::OtherMac, Does::Acts),
    ("clipboard.set", Who::OtherMac, Does::Acts),
    // The tester's clipboard is not state.
    ("clipboard.get", Who::OtherMac, Does::Acts),
    ("test.prepare", Who::OtherMac, Does::Acts),
    ("test.finish", Who::OtherMac, Does::Acts),
    ("permissions.ask", Who::AnyMac, Does::Acts),
];

const fn names<const N: usize, A: Copy, B: Copy>(table: &[(&'static str, A, B)]) -> [&'static str; N] {
    let mut out = [""; N];
    let mut i = 0;
    while i < N {
        out[i] = table[i].0;
        i += 1;
    }
    out
}

pub const COMMANDS: [&str; COMMAND_TABLE.len()] = names(COMMAND_TABLE);

/// Who may send a command, and what it does. `None`: no such command.
pub fn command(name: &str) -> Option<(Who, Does)> {
    COMMAND_TABLE.iter().find(|c| c.0 == name).map(|c| (c.1, c.2))
}

/// What `permissions.ask` may name: the fields of `permissions` in `hello` and `status`.
pub const PERMISSION_NAMES: &[&str] = &["screen", "camera", "mic", "accessibility", "input"];

/// Capability names that are not commands: `preview` (6.3), `system_audio` (6.3) and `pointer` (the laser pointer, 6.18) `bluetooth` (6.13), `web` (a website test, 6.23)
/// and `activity` (6.24). With each, the Macs it is offered to.
const FEATURE_TABLE: &[(&str, Who, ())] = &[
    ("preview", Who::AnyMac, ()),
    ("system_audio", Who::AnyMac, ()),
    ("pointer", Who::AnyMac, ()),
    ("capture.autoresume", Who::AnyMac, ()),
    ("bluetooth", Who::OtherMac, ()),
    ("web", Who::AnyMac, ()),
    ("activity", Who::AnyMac, ()),
];
pub const FEATURES: [&str; FEATURE_TABLE.len()] = names(FEATURE_TABLE);
/// Offered by the service itself while it keeps Wi-Fi on (6.21).
pub const NETWORK_KEEPALIVE: &str = "network.keepalive";
/// Offered while the device is locked to the lab's network (6.21).
pub const NETWORK_LOCK: &str = "network.lock";
/// The service reports its Wi-Fi and takes `network.allow_changes` and `network.switch` (6.22).
pub const NETWORK_CONTROL: &str = "network.control";
/// The service takes `recording.state` from the Mac whose session it is (6.25).
pub const RECORDING_STATE: &str = "recording.state";
/// The Macs a capability is offered to: the commands', the features' and the service's own. `None`: not one of them.
pub fn capability(name: &str) -> Option<Who> {
    let service = [(NETWORK_KEEPALIVE, Who::Paired), (NETWORK_LOCK, Who::Paired), (NETWORK_CONTROL, Who::Paired), (RECORDING_STATE, Who::OtherMac)];
    let feature = FEATURE_TABLE.iter().map(|f| (f.0, f.1));
    command(name).map(|c| c.0).or_else(|| feature.chain(service).find(|f| f.0 == name).map(|f| f.1))
}

pub const PREVIEW_DEFAULT_FPS: u32 = 3;
pub const PREVIEW_MAX_FPS: u32 = 5;
pub const PREVIEW_DEFAULT_DIMENSION: u32 = 640;
pub const PREVIEW_MAX_DIMENSION: u32 = 960;

/// Run by the root service itself; everything else is run by the session helper.
pub const SERVICE_COMMANDS: &[&str] = &["power.sleep", "power.restart", "power.shutdown", "power.mode", "power.display_wake"];

/// Need a `confirm` token: the host asked the person first.
pub const DESTRUCTIVE: &[&str] = &["power.restart", "power.shutdown", "power.log_out"];
/// Would end a recording to this computer's disk: refused while one runs.
pub const ENDS_RECORDING: &[&str] = &["power.sleep", "power.restart", "power.log_out", "power.shutdown"];

/// Only while a session runs (the tester knows the Mac is being watched).
pub const SESSION_ONLY: &[&str] = &["clipboard.set", "clipboard.get"];

pub const MAX_TYPE_CHARS: usize = 4000;
pub const MAX_CLIPBOARD_BYTES: usize = 64 * 1024;
pub const MAX_URL_BYTES: usize = 2048;
pub const MAX_LIST: usize = 50;

pub fn request_id_ok(s: &str) -> bool {
    !s.is_empty() && s.len() <= 64
}

pub fn url_ok(s: &str) -> bool {
    let lower = s.to_ascii_lowercase();
    s.len() <= MAX_URL_BYTES
        && (lower.starts_with("http://") || lower.starts_with("https://"))
        && s.len() > s.find("//").map_or(s.len(), |i| i + 2)
        && !s.chars().any(|c| c.is_control() || c.is_whitespace())
}

pub fn bundle_id_ok(s: &str) -> bool {
    !s.is_empty() && s.len() <= 255 && s.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | '_'))
}

fn level_ok(v: f64) -> bool {
    (0.0..=1.0).contains(&v)
}

/// The arguments each command needs. The message says what was wrong.
pub fn check_args(r: &CommandRequest) -> Result<(), String> {
    fn need<'a, T>(v: &'a Option<T>, what: &str) -> Result<&'a T, String> {
        v.as_ref().ok_or_else(|| format!("{what} is required"))
    }
    fn check(ok: bool, what: &str) -> Result<(), String> {
        if ok { Ok(()) } else { Err(what.to_string()) }
    }
    let bundle = |v: &Option<String>| -> Result<(), String> { check(bundle_id_ok(need(v, "bundle_id")?), "bundle_id is not a bundle identifier") };
    match r.name.as_str() {
        "permissions.ask" => check(PERMISSION_NAMES.contains(&need(&r.permission, "permission")?.as_str()), "permission must be screen, camera, mic, accessibility or input"),
        "power.keep_awake" | "display.night_shift" | "focus.dnd" => need(&r.on, "on").map(|_| ()),
        "apps.open" | "apps.quit" | "apps.force_quit" => bundle(&r.bundle_id),
        "apps.hide_others" => r.bundle_id.as_ref().map_or(Ok(()), |_| bundle(&r.bundle_id)),
        "apps.open_url" => check(url_ok(need(&r.url, "url")?), "url must be an http or https address"),
        "power.mode" => check(matches!(need(&r.mode, "mode")?.as_str(), "low" | "auto" | "high"), "mode must be low, auto or high"),
        "display.appearance" => check(matches!(need(&r.mode, "mode")?.as_str(), "dark" | "light"), "mode must be dark or light"),
        "display.select" => need(&r.display_id, "display_id").map(|_| ()),
        "audio.set_output" => check(need(&r.device, "device").map(|d| !d.is_empty() && d.len() <= 256)?, "device must be 1 to 256 characters"),
        "audio.set_input_volume" => check(level_ok(*need(&r.level, "level")?), "level must be within 0..1"),
        "input.type_text" => {
            let t = need(&r.text, "text")?;
            check(!t.is_empty() && t.chars().count() <= MAX_TYPE_CHARS, "text must be 1 to 4000 characters")
        }
        "clipboard.set" => check(need(&r.text, "text")?.len() <= MAX_CLIPBOARD_BYTES, "text is over 64 KiB"),
        "test.prepare" => {
            let p = need(&r.preset, "preset")?;
            check(p.volume.is_none_or(level_ok) && p.brightness.is_none_or(level_ok), "volume and brightness must be within 0..1")?;
            check(p.open_url.as_deref().is_none_or(url_ok), "open_url must be an http or https address")?;
            check(p.open_app.as_deref().is_none_or(bundle_id_ok), "open_app is not a bundle identifier")?;
            check(p.keep.len() <= MAX_LIST && p.keep.iter().all(|b| bundle_id_ok(b)), "keep holds up to 50 bundle identifiers")
        }
        "test.finish" => {
            let a = need(&r.after, "after")?;
            check(a.quit_apps.len() <= MAX_LIST && a.quit_apps.iter().all(|b| bundle_id_ok(b)), "quit_apps holds up to 50 bundle identifiers")
        }
        _ => Ok(()),
    }
}

/// A confirm token is 8 to 128 printable characters.
pub fn confirm_ok(s: &str) -> bool {
    (8..=128).contains(&s.len()) && s.chars().all(|c| c.is_ascii_graphic())
}

/// Rate limits for `command`, and the memory of confirm tokens so that one confirmation acts once.
#[derive(Debug)]
pub struct CommandLimiter {
    tokens: f64,
    last_ms: u64,
    by_name: HashMap<String, u64>,
    used_confirms: VecDeque<String>,
}

const BURST: f64 = 30.0;
const PER_SECOND: f64 = 10.0;

fn min_gap_ms(name: &str) -> u64 {
    match name {
        "power.lock" | "power.display_sleep" | "power.sleep" | "power.restart" | "power.log_out" | "power.shutdown" => 3_000,
        "power.mode" | "power.display_wake" => 1_000,
        "test.prepare" | "test.finish" => 2_000,
        "apps.list" | "audio.list_outputs" => 250,
        "clipboard.set" | "clipboard.get" => 200,
        _ => 0,
    }
}

impl Default for CommandLimiter {
    fn default() -> Self {
        CommandLimiter { tokens: BURST, last_ms: 0, by_name: HashMap::new(), used_confirms: VecDeque::new() }
    }
}

impl CommandLimiter {
    /// True when `name` may run now; a refused command does not count against the limit.
    pub fn allow(&mut self, name: &str, now_ms: u64) -> bool {
        let refill = now_ms.saturating_sub(self.last_ms) as f64 / 1000.0 * PER_SECOND;
        self.tokens = (self.tokens + refill).min(BURST);
        self.last_ms = now_ms;
        if self.tokens < 1.0 || self.by_name.get(name).is_some_and(|at| now_ms.saturating_sub(*at) < min_gap_ms(name)) {
            return false;
        }
        self.tokens -= 1.0;
        self.by_name.insert(name.to_string(), now_ms);
        true
    }

    /// False when this token has already been used.
    pub fn use_confirm(&mut self, token: &str) -> bool {
        if self.used_confirms.iter().any(|t| t == token) {
            return false;
        }
        self.used_confirms.push_back(token.to_string());
        if self.used_confirms.len() > 64 {
            self.used_confirms.pop_front();
        }
        true
    }
}

/// The command the service runs for one of `SERVICE_COMMANDS`.
#[cfg(windows)]
pub fn power_command(name: &str) -> Option<Command> {
    let shutdown = crate::win::system32("shutdown.exe");
    Some(match name {
        "power.sleep" => Command::new(
            &crate::win::system32(r"WindowsPowerShell\v1.0\powershell.exe"),
            &["-NoProfile", "-NonInteractive", "-Command", "Add-Type -AssemblyName System.Windows.Forms; [void][System.Windows.Forms.Application]::SetSuspendState('Suspend', $false, $false)"],
        ),
        "power.restart" => Command::new(&shutdown, &["/r", "/t", "0"]),
        "power.shutdown" => Command::new(&shutdown, &["/s", "/t", "0"]),
        _ => return None,
    })
}

/// The command the service runs for one of `SERVICE_COMMANDS`.
#[cfg(unix)]
pub fn power_command(name: &str) -> Option<Command> {
    Some(match name {
        "power.sleep" => Command::new("/usr/bin/pmset", &["sleepnow"]),
        "power.restart" => Command::new("/sbin/shutdown", &["-r", "now"]),
        "power.shutdown" => Command::new("/sbin/shutdown", &["-h", "now"]),
        // "Somebody is here" for five seconds.
        "power.display_wake" => Command::new("/usr/bin/caffeinate", &["-u", "-t", "5"]),
        _ => return None,
    })
}

/// What runs the power commands. Only the installed root service is given the real one; everything else (tests,
/// `run --loopback`) has none, so it cannot sleep or restart the machine.
#[derive(Clone)]
pub struct PowerRunner(pub Arc<Mutex<dyn CommandRunner>>);

impl PowerRunner {
    pub fn new(r: impl CommandRunner + 'static) -> PowerRunner {
        PowerRunner(Arc::new(Mutex::new(r)))
    }
}

impl std::fmt::Debug for PowerRunner {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("PowerRunner")
    }
}

/// `aa:bb:cc:dd:ee:ff`
pub fn format_mac(b: &[u8]) -> Option<String> {
    (b.len() == 6 && b.iter().any(|x| *x != 0)).then(|| b.iter().map(|x| format!("{x:02x}")).collect::<Vec<_>>().join(":"))
}

/// The interface that carries `local` (our end of the host's connection) and its MAC address, for Wake-on-LAN.
/// None on loopback and on interfaces without a MAC.
#[cfg(target_os = "macos")]
pub fn interface_of(local: IpAddr) -> Option<(String, String)> {
    use std::ffi::CStr;
    let local = local.to_canonical();
    let mut list: *mut libc::ifaddrs = std::ptr::null_mut();
    // SAFETY: getifaddrs fills `list` on success; it is freed below and only read before that.
    if unsafe { libc::getifaddrs(&mut list) } != 0 {
        return None;
    }
    let mut name = None;
    let mut macs: HashMap<String, String> = HashMap::new();
    let mut cursor = list;
    while !cursor.is_null() {
        // SAFETY: a non-null node of the list returned by getifaddrs.
        let ifa = unsafe { &*cursor };
        cursor = ifa.ifa_next;
        if ifa.ifa_addr.is_null() || ifa.ifa_name.is_null() {
            continue;
        }
        // SAFETY: ifa_name is a C string; ifa_addr is read as the type its family says it is.
        unsafe {
            let ifname = CStr::from_ptr(ifa.ifa_name).to_string_lossy().into_owned();
            match i32::from((*ifa.ifa_addr).sa_family) {
                libc::AF_INET => {
                    let a = &*(ifa.ifa_addr as *const libc::sockaddr_in);
                    if local == IpAddr::from(a.sin_addr.s_addr.to_ne_bytes()) {
                        name = Some(ifname);
                    }
                }
                libc::AF_INET6 => {
                    let a = &*(ifa.ifa_addr as *const libc::sockaddr_in6);
                    if local == IpAddr::from(a.sin6_addr.s6_addr) {
                        name = Some(ifname);
                    }
                }
                libc::AF_LINK => {
                    let a = &*(ifa.ifa_addr as *const libc::sockaddr_dl);
                    if a.sdl_alen == 6 {
                        let start = a.sdl_data.as_ptr().add(a.sdl_nlen as usize) as *const u8;
                        if let Some(mac) = format_mac(std::slice::from_raw_parts(start, 6)) {
                            macs.insert(ifname, mac);
                        }
                    }
                }
                _ => {}
            }
        }
    }
    // SAFETY: the list getifaddrs gave us, not used after this.
    unsafe { libc::freeifaddrs(list) };
    let name = name?;
    let mac = macs.remove(&name)?;
    Some((name, mac))
}

#[cfg(windows)]
pub use crate::win::interface::interface_of;

#[cfg(not(any(target_os = "macos", windows)))]
pub fn interface_of(_local: IpAddr) -> Option<(String, String)> {
    None
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::protocol::{AfterTest, Preset};

    fn req(name: &str) -> CommandRequest {
        CommandRequest { request_id: "r1".into(), name: name.into(), ..Default::default() }
    }

    #[test]
    fn urls_are_http_only_and_bundle_ids_are_plain() {
        for ok in ["http://a.test", "HTTPS://example.com/x?q=1"] {
            assert!(url_ok(ok), "{ok}");
        }
        for bad in ["file:///etc/passwd", "javascript:alert(1)", "https://", "https://a b", "x-apple.systempreferences:", ""] {
            assert!(!url_ok(bad), "{bad}");
        }
        assert!(bundle_id_ok("com.apple.Safari"));
        for bad in ["", "a b", "../x", "com.a/b"] {
            assert!(!bundle_id_ok(bad), "{bad}");
        }
    }

    #[test]
    fn each_command_checks_the_arguments_it_needs() {
        for name in ["power.lock", "apps.list", "clipboard.get", "power.restart", "apps.hide_others"] {
            assert!(check_args(&req(name)).is_ok(), "{name}");
        }
        for name in ["power.keep_awake", "apps.open", "apps.open_url", "display.appearance", "display.select", "audio.set_output",
            "audio.set_input_volume", "input.type_text", "clipboard.set", "test.prepare", "test.finish"] {
            assert!(check_args(&req(name)).is_err(), "{name} with no arguments");
        }
        assert!(check_args(&CommandRequest { mode: Some("sepia".into()), ..req("display.appearance") }).is_err());
        assert!(check_args(&CommandRequest { level: Some(f64::NAN), ..req("audio.set_input_volume") }).is_err());
        assert!(check_args(&CommandRequest { text: Some("x".repeat(MAX_TYPE_CHARS + 1)), ..req("input.type_text") }).is_err());
        let preset = |p: Preset| check_args(&CommandRequest { preset: Some(p), ..req("test.prepare") });
        assert!(preset(Preset { quit_apps: true, volume: Some(0.5), ..Default::default() }).is_ok());
        assert!(preset(Preset { volume: Some(2.0), ..Default::default() }).is_err());
        assert!(preset(Preset { open_url: Some("file:///x".into()), ..Default::default() }).is_err());
        assert!(preset(Preset { open_app: Some("a b".into()), ..Default::default() }).is_err());
        let after = AfterTest { quit_apps: vec!["ok.app".into(); MAX_LIST + 1], ..Default::default() };
        assert!(check_args(&CommandRequest { after: Some(after), ..req("test.finish") }).is_err());
    }

    #[test]
    fn power_commands_are_limited_and_a_confirm_token_acts_once() {
        let mut l = CommandLimiter::default();
        assert!(l.allow("power.restart", 10_000));
        assert!(!l.allow("power.restart", 12_999));
        assert!(l.allow("power.restart", 13_000));
        assert!(l.use_confirm("token-123"));
        assert!(!l.use_confirm("token-123"));
        assert!(confirm_ok("abcdefgh") && !confirm_ok("short") && !confirm_ok("has a space in it"));
        let mut l = CommandLimiter::default();
        let burst = (0..100).filter(|_| l.allow("apps.open", 0)).count();
        assert_eq!(burst, BURST as usize);
        assert!(l.allow("apps.open", 100), "refills with time");
    }

    #[test]
    fn destructive_and_service_commands_are_known() {
        for n in DESTRUCTIVE.iter().chain(SERVICE_COMMANDS).chain(SESSION_ONLY) {
            assert!(COMMANDS.contains(n), "{n}");
        }
        #[cfg(unix)]
        {
            assert_eq!(power_command("power.restart").unwrap().display(), "/sbin/shutdown -r now");
            assert_eq!(power_command("power.shutdown").unwrap().display(), "/sbin/shutdown -h now");
            assert_eq!(power_command("power.sleep").unwrap().display(), "/usr/bin/pmset sleepnow");
        }
        #[cfg(windows)]
        {
            assert!(power_command("power.restart").unwrap().display().ends_with("shutdown.exe /r /t 0"));
            assert!(power_command("power.shutdown").unwrap().display().ends_with("shutdown.exe /s /t 0"));
            assert!(power_command("power.sleep").is_some());
        }
        assert!(power_command("power.lock").is_none());
    }

    #[test]
    fn macs_are_formatted_and_loopback_has_none() {
        assert_eq!(format_mac(&[0, 0x1a, 0x2b, 0x3c, 0x4d, 0x5e]).as_deref(), Some("00:1a:2b:3c:4d:5e"));
        assert_eq!(format_mac(&[0; 6]), None);
        assert_eq!(format_mac(&[1, 2]), None);
        assert_eq!(interface_of("127.0.0.1".parse().unwrap()), None);
    }
}
