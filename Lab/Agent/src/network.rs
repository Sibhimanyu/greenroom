//! Keeping a lab Mac reachable (PROTOCOL.md 6.21): when Wi-Fi is switched off, disabled or drops off its network, the
//! root service puts it back. `Watchdog::step` decides from what was observed; `observe` and `Action::command` are the
//! only places that know the macOS tools. Nothing here ever asks a person for a password.

use std::io::Read;
use std::process::{Command, Stdio};
use std::sync::Arc;
use std::time::{Duration, Instant};

#[cfg(unix)]
const NETWORKSETUP: &str = "/usr/sbin/networksetup";
#[cfg(unix)]
const IFCONFIG: &str = "/sbin/ifconfig";
#[cfg(unix)]
const IPCONFIG: &str = "/usr/sbin/ipconfig";

/// How often the service looks.
pub const INTERVAL: Duration = Duration::from_secs(3);
/// macOS gets this long to rejoin by itself before it is asked to.
pub const JOIN_GRACE_S: u64 = 8;
/// Waits after each request to join; the last one repeats.
pub const JOIN_BACKOFF_S: [u64; 4] = [10, 20, 30, 60];
/// A network lost for less than this, with Wi-Fi on all along, is not worth telling.
pub const NOTICE_AFTER_S: u64 = 10;
/// How many saved networks are tried when the name of the last one is not known.
const PREFERRED_TRIED: usize = 3;

/// What the Wi-Fi looks like now.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct WifiState {
    pub device: String,
    /// The network service's name (usually "Wi-Fi"); None when it is not in the service list.
    pub service: Option<String>,
    pub enabled: bool,
    pub powered: bool,
    /// The interface has a link to some network.
    pub joined: bool,
    /// The network's name, when macOS will say (newer versions often will not).
    pub ssid: Option<String>,
    /// The Mac's saved networks, most preferred first. Only read while not joined.
    pub preferred: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Action {
    EnableService(String),
    PowerOn(String),
    /// Off, then on again by the next action. macOS will not rejoin a network the person disconnected from by hand,
    /// and newer versions hide every network's name, so a fresh start of the Wi-Fi is the one rejoin that always works:
    /// macOS then joins its saved networks by itself, as it does when Wi-Fi is switched back on.
    PowerOff(String),
    Join { device: String, ssid: String },
}

#[cfg(windows)]
impl Action {
    /// The `netsh` call that carries it out. No password is ever passed: the saved profile holds it.
    pub fn command(&self) -> (&'static str, Vec<String>) {
        crate::netsh::command(self)
    }
}

#[cfg(unix)]
impl Action {
    /// The program and arguments that carry it out. No password is ever passed: `networksetup` uses the keychain's.
    pub fn command(&self) -> (&'static str, Vec<String>) {
        let args: Vec<&str> = match self {
            Action::EnableService(service) => vec!["-setnetworkserviceenabled", service, "on"],
            Action::PowerOn(device) => vec!["-setairportpower", device, "on"],
            Action::PowerOff(device) => vec!["-setairportpower", device, "off"],
            Action::Join { device, ssid } => vec!["-setairportnetwork", device, ssid],
        };
        (NETWORKSETUP, args.into_iter().map(str::to_string).collect())
    }
}

/// The network is back after the agent saw it go.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Restored {
    pub detail: String,
    pub off_seconds: u64,
}

#[derive(Debug, Default, PartialEq, Eq)]
pub struct Step {
    pub actions: Vec<Action>,
    pub restored: Option<Restored>,
}

#[derive(Debug, Default)]
struct Outage {
    since: u64,
    disabled: bool,
    powered_off: bool,
    next_join: Option<u64>,
    joins: usize,
}

impl Outage {
    fn restored(&self, now: u64) -> Option<Restored> {
        let off_seconds = now.saturating_sub(self.since);
        let detail = if self.disabled {
            "Wi-Fi was disabled in Network settings; enabled again"
        } else if self.powered_off {
            "Wi-Fi was turned off; turned back on"
        } else if off_seconds >= NOTICE_AFTER_S {
            "Wi-Fi left its network; connected again"
        } else {
            return None;
        };
        Some(Restored { detail: detail.into(), off_seconds })
    }
}

#[derive(Debug, Default)]
pub struct Watchdog {
    /// The agent has seen this Mac on a Wi-Fi network; without that it never asks to join one.
    seen_joined: bool,
    last_ssid: Option<String>,
    outage: Option<Outage>,
    /// Windows: switching the adapter on cannot turn a radio on, so a join is asked for too, with backoff.
    #[cfg(any(windows, test))]
    join_when_off: bool,
}

impl Watchdog {
    /// The Windows watchdog.
    #[cfg(any(windows, test))]
    pub fn joining_while_off() -> Watchdog {
        Watchdog { join_when_off: true, ..Watchdog::default() }
    }

    /// `now`: seconds on any steady clock. `keep_on`: the lab's `keep_network_on`.
    pub fn step(&mut self, now: u64, s: &WifiState, keep_on: bool) -> Step {
        let mut step = Step::default();
        if !keep_on {
            self.outage = None;
            return step;
        }
        if s.enabled && s.powered && s.joined {
            self.seen_joined = true;
            if s.ssid.is_some() {
                self.last_ssid = s.ssid.clone();
            }
            step.restored = self.outage.take().and_then(|o| o.restored(now));
            return step;
        }
        let o = self.outage.get_or_insert_with(|| Outage { since: now, ..Outage::default() });
        if !s.enabled {
            o.disabled = true;
            if let Some(service) = &s.service {
                step.actions.push(Action::EnableService(service.clone()));
            }
        }
        #[cfg(any(windows, test))]
        if !s.powered && self.join_when_off {
            o.powered_off = true;
            if o.next_join.is_none_or(|due| now >= due) {
                step.actions.push(Action::PowerOn(s.device.clone()));
                if let Some(ssid) = &self.last_ssid {
                    step.actions.push(Action::Join { device: s.device.clone(), ssid: ssid.clone() });
                }
                o.next_join = Some(now + JOIN_BACKOFF_S[o.joins.min(JOIN_BACKOFF_S.len() - 1)]);
                o.joins += 1;
            }
            return step;
        }
        if !s.powered {
            o.powered_off = true;
            step.actions.push(Action::PowerOn(s.device.clone()));
            o.next_join = Some(now + JOIN_GRACE_S);
        }
        if s.enabled && s.powered && !s.joined {
            if !self.seen_joined {
                // Nothing to rejoin (a Mac on a cable): on again is all there is to restore.
                if o.disabled || o.powered_off {
                    step.restored = o.restored(now);
                    self.outage = None;
                }
                return step;
            }
            let due = *o.next_join.get_or_insert(now + JOIN_GRACE_S);
            if now >= due {
                // Turns alternate: restart the Wi-Fi first (it works without a name), then ask for a saved network.
                let candidates: Vec<&String> = match &self.last_ssid {
                    Some(ssid) => vec![ssid],
                    None => s.preferred.iter().take(PREFERRED_TRIED).collect(),
                };
                if o.joins % 2 == 0 || candidates.is_empty() {
                    step.actions.push(Action::PowerOff(s.device.clone()));
                    step.actions.push(Action::PowerOn(s.device.clone()));
                } else {
                    let ssid = candidates[(o.joins / 2) % candidates.len()].clone();
                    step.actions.push(Action::Join { device: s.device.clone(), ssid });
                }
                o.next_join = Some(now + JOIN_BACKOFF_S[o.joins.min(JOIN_BACKOFF_S.len() - 1)]);
                o.joins += 1;
            }
        }
        step
    }
}

// ---- reading the tools' words ----

/// The Wi-Fi device (`en0`) from `networksetup -listallhardwareports`.
pub fn wifi_device(hardware_ports: &str) -> Option<String> {
    let mut wifi = false;
    for line in hardware_ports.lines() {
        if let Some(port) = line.strip_prefix("Hardware Port: ") {
            wifi = matches!(port.trim(), "Wi-Fi" | "AirPort");
        } else if wifi {
            if let Some(device) = line.strip_prefix("Device: ") {
                return Some(device.trim().to_string());
            }
        }
    }
    None
}

/// The service using `device` and whether it is enabled, from `networksetup -listnetworkserviceorder`
/// (`(1) Wi-Fi` or `(*) Wi-Fi` when disabled, then `(Hardware Port: Wi-Fi, Device: en0)`).
pub fn service_for(order: &str, device: &str) -> Option<(String, bool)> {
    let mut last: Option<(String, bool)> = None;
    for line in order.lines() {
        let line = line.trim();
        if line.starts_with("(Hardware Port:") {
            if line.trim_end_matches(')').rsplit("Device:").next().is_some_and(|d| d.trim() == device) {
                return last;
            }
        } else if let Some((mark, name)) = line.strip_prefix('(').and_then(|l| l.split_once(") ")) {
            last = Some((name.to_string(), mark != "*"));
        }
    }
    None
}

/// `Wi-Fi Power (en0): On`
pub fn power_is_on(text: &str) -> Option<bool> {
    match text.trim().rsplit(':').next()?.trim() {
        "On" => Some(true),
        "Off" => Some(false),
        _ => None,
    }
}

/// The network name from `ipconfig getsummary` (`SSID : name`) or `-getairportnetwork`
/// (`Current Wi-Fi Network: name`). None when macOS hides it.
pub fn ssid(text: &str) -> Option<String> {
    text.lines().find_map(|line| {
        let line = line.trim();
        let name = line.strip_prefix("SSID : ").or_else(|| line.strip_prefix("Current Wi-Fi Network: "))?;
        (!name.is_empty() && name != "<redacted>").then(|| name.to_string())
    })
}

/// `-listpreferredwirelessnetworks`: a heading, then one indented name per line.
pub fn preferred(text: &str) -> Vec<String> {
    text.lines().filter(|l| l.starts_with('\t')).map(|l| l.trim().to_string()).filter(|l| !l.is_empty()).collect()
}

// ---- running them ----

pub trait NetworkTool: Send + Sync {
    /// What the program printed, or why it could not be run.
    fn run(&self, program: &str, args: &[String]) -> Result<String, String>;
}

/// The real thing. A command that hangs is killed.
pub struct SystemNetwork;

impl NetworkTool for SystemNetwork {
    fn run(&self, program: &str, args: &[String]) -> Result<String, String> {
        let mut child = Command::new(program)
            .args(args)
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .map_err(|e| format!("{program}: {e}"))?;
        // A Windows pipe holds only a few kilobytes: read while the program runs, and never fail on its code page.
        #[cfg(windows)]
        let reader = child.stdout.take().map(|mut pipe| {
            std::thread::spawn(move || {
                let mut bytes = Vec::new();
                let _ = pipe.read_to_end(&mut bytes);
                String::from_utf8_lossy(&bytes).into_owned()
            })
        });
        let started = Instant::now();
        let status = loop {
            if let Some(status) = child.try_wait().map_err(|e| e.to_string())? {
                break status;
            }
            if started.elapsed() > Duration::from_secs(30) {
                let _ = child.kill();
                let _ = child.wait();
                return Err(format!("{program} took too long"));
            }
            std::thread::sleep(Duration::from_millis(50));
        };
        // These print a few lines at most, so reading after the exit cannot block on a full pipe.
        let mut out = String::new();
        #[cfg(windows)]
        if let Some(reader) = reader {
            out = reader.join().unwrap_or_default();
        }
        if let Some(mut pipe) = child.stdout.take() {
            let _ = pipe.read_to_string(&mut out);
        }
        if let Some(mut pipe) = child.stderr.take() {
            let _ = pipe.read_to_string(&mut out);
        }
        if status.success() {
            Ok(out)
        } else {
            Err(out.trim().to_string())
        }
    }
}

/// How the service looks after the network; `AgentConfig::network`.
#[derive(Clone)]
pub struct NetworkKeeper {
    pub tool: Arc<dyn NetworkTool>,
    pub interval: Duration,
}

impl NetworkKeeper {
    pub fn system() -> NetworkKeeper {
        NetworkKeeper { tool: Arc::new(SystemNetwork), interval: INTERVAL }
    }
}

impl std::fmt::Debug for NetworkKeeper {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("NetworkKeeper")
    }
}

#[cfg(windows)]
pub use crate::netsh::observe;

/// None when this Mac has no Wi-Fi, or a tool did not answer (then nothing is changed).
#[cfg(unix)]
pub fn observe(tool: &dyn NetworkTool) -> Option<WifiState> {
    let run = |program: &str, args: &[&str]| tool.run(program, &args.iter().map(|a| a.to_string()).collect::<Vec<_>>()).ok();
    let device = wifi_device(&run(NETWORKSETUP, &["-listallhardwareports"])?)?;
    let service = service_for(&run(NETWORKSETUP, &["-listnetworkserviceorder"])?, &device);
    let powered = power_is_on(&run(NETWORKSETUP, &["-getairportpower", &device])?)?;
    let joined = powered && run(IFCONFIG, &[&device]).is_some_and(|t| t.lines().any(|l| l.trim() == "status: active"));
    let name = if joined {
        run(IPCONFIG, &["getsummary", &device])
            .and_then(|t| ssid(&t))
            .or_else(|| run(NETWORKSETUP, &["-getairportnetwork", &device]).and_then(|t| ssid(&t)))
    } else {
        None
    };
    let saved = if joined { Vec::new() } else { run(NETWORKSETUP, &["-listpreferredwirelessnetworks", &device]).map(|t| preferred(&t)).unwrap_or_default() };
    let (service, enabled) = match service {
        Some((name, enabled)) => (Some(name), enabled),
        None => (None, true),
    };
    Some(WifiState { device, service, enabled, powered, joined, ssid: name, preferred: saved })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn up() -> WifiState {
        WifiState { device: "en0".into(), service: Some("Wi-Fi".into()), enabled: true, powered: true, joined: true, ssid: Some("Lab".into()), preferred: vec![] }
    }
    fn off() -> WifiState {
        WifiState { powered: false, joined: false, ssid: None, ..up() }
    }
    fn unjoined() -> WifiState {
        WifiState { joined: false, ssid: None, ..up() }
    }
    fn join(ssid: &str) -> Action {
        Action::Join { device: "en0".into(), ssid: ssid.into() }
    }

    #[test]
    fn powered_off_is_turned_on_and_told_once_it_is_back() {
        let mut w = Watchdog::default();
        assert_eq!(w.step(0, &up(), true), Step::default());
        assert_eq!(w.step(3, &off(), true).actions, [Action::PowerOn("en0".into())]);
        assert_eq!(w.step(6, &unjoined(), true), Step::default(), "macOS gets a moment to rejoin by itself");
        let step = w.step(9, &up(), true);
        assert_eq!(step.restored, Some(Restored { detail: "Wi-Fi was turned off; turned back on".into(), off_seconds: 6 }));
        assert_eq!(w.step(12, &up(), true), Step::default());
    }

    #[test]
    fn a_disabled_service_is_enabled() {
        let mut w = Watchdog::default();
        w.step(0, &up(), true);
        let disabled = WifiState { enabled: false, joined: false, ..up() };
        assert_eq!(w.step(3, &disabled, true).actions, [Action::EnableService("Wi-Fi".into())]);
        let both = WifiState { enabled: false, ..off() };
        assert_eq!(w.step(6, &both, true).actions, [Action::EnableService("Wi-Fi".into()), Action::PowerOn("en0".into())]);
        assert!(w.step(20, &up(), true).restored.unwrap().detail.contains("disabled"));
    }

    #[test]
    fn the_last_network_is_asked_for_again_with_backoff() {
        let mut w = Watchdog::default();
        w.step(0, &up(), true);
        let asked: Vec<u64> = (1..200).filter(|t| !w.step(*t, &unjoined(), true).actions.is_empty()).collect();
        assert_eq!(asked, [9, 19, 39, 69, 129, 189]);
        assert_eq!(w.step(250, &unjoined(), true).actions, restart(), "turns alternate: restart, then join");
        assert_eq!(w.step(310, &unjoined(), true).actions, [join("Lab")]);
    }

    fn restart() -> [Action; 2] {
        [Action::PowerOff("en0".into()), Action::PowerOn("en0".into())]
    }

    #[test]
    fn disconnected_by_hand_the_wifi_is_restarted_first() {
        // "Disconnect" in Control Center: Wi-Fi stays on, no network, and macOS will not rejoin by itself.
        let mut w = Watchdog::default();
        w.step(0, &WifiState { ssid: None, ..up() }, true);
        assert_eq!(w.step(3, &unjoined(), true), Step::default(), "macOS gets a moment first");
        assert_eq!(w.step(11, &unjoined(), true).actions, restart());
        let back = w.step(17, &WifiState { ssid: None, ..up() }, true).restored.unwrap();
        // 14 s after it went: long enough to tell the observer.
        assert!(back.detail.contains("left its network") && back.off_seconds == 14);
    }

    #[test]
    fn with_the_name_hidden_the_saved_networks_are_tried_in_turn() {
        let mut w = Watchdog::default();
        w.step(0, &WifiState { ssid: None, ..up() }, true);
        let lost = WifiState { preferred: ["a", "b", "c", "d"].map(String::from).to_vec(), ..unjoined() };
        let asked: Vec<Action> = (1..100).flat_map(|t| w.step(t, &lost, true).actions).collect();
        let r = restart();
        assert_eq!(asked, [r[0].clone(), r[1].clone(), join("a"), r[0].clone(), r[1].clone(), join("b")]);
    }

    #[test]
    fn a_mac_never_seen_on_wifi_is_not_joined_to_anything() {
        let mut w = Watchdog::default();
        let cable = WifiState { preferred: vec!["Home".into()], ..unjoined() };
        assert!((0..100).all(|t| w.step(t, &cable, true) == Step::default()));
        assert_eq!(w.step(100, &off(), true).actions, [Action::PowerOn("en0".into())]);
        assert!(w.step(103, &cable, true).restored.is_some());
        assert_eq!(w.step(106, &cable, true), Step::default());
    }

    #[test]
    fn a_blink_is_not_told_and_a_long_loss_is() {
        let mut w = Watchdog::default();
        w.step(0, &up(), true);
        w.step(3, &unjoined(), true);
        assert_eq!(w.step(6, &up(), true).restored, None);
        w.step(9, &unjoined(), true);
        assert_eq!(w.step(39, &up(), true).restored.unwrap().off_seconds, 30);
    }

    #[test]
    fn the_policy_off_means_hands_off() {
        let mut w = Watchdog::default();
        w.step(0, &up(), true);
        assert_eq!(w.step(3, &off(), false), Step::default());
        assert_eq!(w.step(6, &up(), true), Step::default());
    }

    #[test]
    fn on_windows_a_radio_that_is_off_is_switched_on_and_joined_with_backoff() {
        let mut w = Watchdog::joining_while_off();
        w.step(0, &up(), true);
        assert_eq!(w.step(3, &off(), true).actions, [Action::PowerOn("en0".into()), join("Lab")]);
        assert_eq!(w.step(6, &off(), true), Step::default());
        assert_eq!(w.step(13, &off(), true).actions, [Action::PowerOn("en0".into()), join("Lab")]);
        assert_eq!(w.step(16, &up(), true).restored.unwrap().detail, "Wi-Fi was turned off; turned back on");
    }

    #[cfg(unix)]
    #[test]
    fn commands_are_these_and_carry_no_password() {
        let words = |a: Action| {
            let (program, args) = a.command();
            assert_eq!(program, "/usr/sbin/networksetup");
            args.join(" ")
        };
        assert_eq!(words(Action::EnableService("Wi-Fi".into())), "-setnetworkserviceenabled Wi-Fi on");
        assert_eq!(words(Action::PowerOn("en0".into())), "-setairportpower en0 on");
        assert_eq!(words(join("Lab")), "-setairportnetwork en0 Lab");
    }

    #[test]
    fn the_tools_words_are_read() {
        let ports = "\nHardware Port: Ethernet\nDevice: en3\nEthernet Address: aa\n\nHardware Port: Wi-Fi\nDevice: en0\nEthernet Address: bb\n";
        assert_eq!(wifi_device(ports).as_deref(), Some("en0"));
        assert_eq!(wifi_device("Hardware Port: Ethernet\nDevice: en0\n"), None);
        let order = "An asterisk (*) denotes that a network service is disabled.\n(1) USB LAN\n(Hardware Port: USB LAN, Device: en5)\n\n(*) Wi-Fi\n(Hardware Port: Wi-Fi, Device: en0)\n";
        assert_eq!(service_for(order, "en0"), Some(("Wi-Fi".into(), false)));
        assert_eq!(service_for(order, "en5"), Some(("USB LAN".into(), true)));
        assert_eq!(service_for(order, "en9"), None);
        assert_eq!(power_is_on("Wi-Fi Power (en0): Off\n"), Some(false));
        assert_eq!(power_is_on("Wi-Fi Power (en0): On\n"), Some(true));
        assert_eq!(power_is_on("en9 is not a Wi-Fi interface.\n"), None);
        assert_eq!(ssid("  BSSID : aa:bb\n  SSID : Lab 5G\n").as_deref(), Some("Lab 5G"));
        assert_eq!(ssid("Current Wi-Fi Network: Lab\n").as_deref(), Some("Lab"));
        assert_eq!(ssid("  SSID : <redacted>\nYou are not associated with an AirPort network.\n"), None);
        assert_eq!(preferred("Preferred networks on en0:\n\tLab\n\tHome Wi-Fi\n"), ["Lab", "Home Wi-Fi"]);
    }
}
