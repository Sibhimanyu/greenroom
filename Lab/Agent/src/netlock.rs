//! The network lock (PROTOCOL.md 6.21): a tester must not leave the lab's network. Here: which network that is, and
//! the layer that prevents a switch (Windows: the WLAN filters; macOS: an administrator's password to change
//! networks). The layer that undoes one is `network::Watchdog`. What was changed is written down before it is changed,
//! so it can always be put back. Only network names are kept, never a password.

use std::path::PathBuf;

use serde::{Deserialize, Serialize};

use crate::config::StateDir;
use crate::network::{NetworkTool, WifiState};

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct LabNetwork {
    /// The name it broadcasts.
    pub ssid: String,
    /// Windows: the saved profile's name.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub profile: Option<String>,
}

impl LabNetwork {
    /// As `WifiState::ssid` shows it, and as it is joined by.
    pub fn name(&self) -> &str {
        self.profile.as_deref().unwrap_or(&self.ssid)
    }
}

/// The two settings of `airportd prefs` as they were before the lock.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct AdminPrefs {
    pub device: String,
    pub network_change: bool,
    pub ibss: bool,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
pub struct LockRecord {
    #[serde(default)]
    pub lab: Option<LabNetwork>,
    /// Windows: the filters this agent added. One that was there before is someone else's and is left alone.
    #[serde(default)]
    pub allowed: Vec<String>,
    #[serde(default)]
    pub denied_all: bool,
    /// macOS: what to restore.
    #[serde(default)]
    pub prefs: Option<AdminPrefs>,
}

fn file(dir: &StateDir) -> PathBuf {
    dir.root.join("network-lock.json")
}

impl LockRecord {
    pub fn load(dir: &StateDir) -> LockRecord {
        std::fs::read(file(dir)).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default()
    }

    fn save(&self, dir: &StateDir) -> Result<(), String> {
        let bytes = serde_json::to_vec_pretty(self).map_err(|e| e.to_string())?;
        std::fs::write(file(dir), bytes).map_err(|e| format!("could not write down the network lock: {e}"))
    }

    pub fn changed_something(&self) -> bool {
        !self.allowed.is_empty() || self.denied_all || self.prefs.is_some()
    }

    /// Remembers the network the device is on as the lab's, when it has a name.
    pub fn learn(&mut self, dir: &StateDir, s: &WifiState) {
        if !(s.enabled && s.powered && s.joined) {
            return;
        }
        let Some(ssid) = s.broadcast.clone().or_else(|| s.ssid.clone()) else { return };
        let lab = LabNetwork { ssid, profile: if cfg!(windows) { s.ssid.clone() } else { None } };
        if self.lab.as_ref() != Some(&lab) {
            self.lab = Some(lab);
            let _ = self.save(dir);
        }
    }

    /// No paired host is left: there is no lab network any more.
    pub fn forget(&mut self, dir: &StateDir) {
        if self.lab.take().is_some() {
            let _ = self.save(dir);
        }
    }

    /// Puts the preventing layer in place (again). Changes nothing that is already as it should be.
    pub fn apply(&mut self, dir: &StateDir, tool: &dyn NetworkTool, device: &str, lab: &LabNetwork) -> Result<(), String> {
        #[cfg(windows)]
        {
            let _ = device;
            filters::apply(self, dir, tool, &lab.ssid)
        }
        #[cfg(target_os = "macos")]
        {
            let _ = lab;
            airport::apply(self, dir, tool, device)
        }
        #[cfg(not(any(windows, target_os = "macos")))]
        {
            let _ = (dir, tool, device, lab);
            Ok(())
        }
    }

    /// Puts back everything `apply` changed, and nothing else.
    pub fn release(&mut self, dir: &StateDir, tool: &dyn NetworkTool) -> Result<(), String> {
        #[cfg(windows)]
        return filters::release(self, dir, tool);
        #[cfg(target_os = "macos")]
        return airport::release(self, dir, tool);
        #[cfg(not(any(windows, target_os = "macos")))]
        {
            let _ = (dir, tool);
            Ok(())
        }
    }
}

/// `grlab uninstall`: unlocks the installed service's device. A failure is said and does not stop the uninstall.
pub fn release_installed() {
    let dir = StateDir::service();
    let mut record = LockRecord::load(&dir);
    if record.changed_something() {
        if let Err(why) = record.release(&dir, &crate::network::SystemNetwork) {
            eprintln!("warning: {why}");
        }
    }
}

/// Windows: allow the lab network, deny all others. Allow first and deny last, so the lab is never shut out.
#[cfg(any(windows, test))]
mod filters {
    use super::*;
    use crate::netsh::{self, filter_command, NETSH};

    pub fn apply(r: &mut LockRecord, dir: &StateDir, tool: &dyn NetworkTool, ssid: &str) -> Result<(), String> {
        // A name this PC's code page garbled would be allowed wrongly, and deny-all would then shut the lab out.
        if ssid.contains('\u{FFFD}') {
            return Err("the lab network's name cannot be read exactly; other networks are not hidden".into());
        }
        let shown = tool.run(NETSH, &netsh::show_filters())?;
        let now = netsh::filters(&shown).ok_or("the WLAN filters could not be read; other networks are not hidden")?;
        if !now.allowed.iter().any(|a| a == ssid) {
            if !r.allowed.iter().any(|a| a == ssid) {
                r.allowed.push(ssid.to_string());
                r.save(dir)?;
            }
            tool.run(NETSH, &filter_command("add", Some(ssid)))?;
        }
        if !now.deny_all {
            r.denied_all = true;
            r.save(dir)?;
            tool.run(NETSH, &filter_command("add", None))?;
        }
        // The lab network changed: the old one is no longer allowed.
        for old in r.allowed.clone().into_iter().filter(|a| a != ssid) {
            tool.run(NETSH, &filter_command("delete", Some(&old)))?;
            r.allowed.retain(|a| a != &old);
            r.save(dir)?;
        }
        Ok(())
    }

    pub fn release(r: &mut LockRecord, dir: &StateDir, tool: &dyn NetworkTool) -> Result<(), String> {
        // Deny-all goes first. A delete that fails is kept on record and tried again.
        if r.denied_all {
            tool.run(NETSH, &filter_command("delete", None))?;
            r.denied_all = false;
            r.save(dir)?;
        }
        while let Some(ssid) = r.allowed.first().cloned() {
            tool.run(NETSH, &filter_command("delete", Some(&ssid)))?;
            r.allowed.remove(0);
            r.save(dir)?;
        }
        Ok(())
    }
}

/// macOS: `airportd <dev> prefs` asks for an administrator to change networks.
#[cfg(target_os = "macos")]
mod airport {
    use super::*;

    pub const AIRPORTD: &str = "/usr/libexec/airportd";
    const CHANGE: &str = "RequireAdminNetworkChange";
    const IBSS: &str = "RequireAdminIBSS";
    const UNSUPPORTED: &str = "this macOS does not take airportd prefs; a switch is undone but not prevented";

    fn run(tool: &dyn NetworkTool, device: &str, set: &[(&str, bool)]) -> Result<String, String> {
        let mut args = vec![device.to_string(), "prefs".to_string()];
        args.extend(set.iter().map(|(k, v)| format!("{k}={}", if *v { "YES" } else { "NO" })));
        tool.run(AIRPORTD, &args)
    }

    /// One `Key=YES` line of what `airportd <dev> prefs` prints.
    pub fn pref(text: &str, key: &str) -> Option<bool> {
        text.lines().find_map(|line| {
            let (k, v) = line.split_once('=')?;
            if k.trim() != key {
                return None;
            }
            match v.trim().to_ascii_uppercase().as_str() {
                "YES" | "1" | "TRUE" => Some(true),
                "NO" | "0" | "FALSE" => Some(false),
                _ => None,
            }
        })
    }

    fn read(tool: &dyn NetworkTool, device: &str) -> Option<(bool, bool)> {
        let text = run(tool, device, &[]).ok()?;
        Some((pref(&text, CHANGE)?, pref(&text, IBSS)?))
    }

    pub fn apply(r: &mut LockRecord, dir: &StateDir, tool: &dyn NetworkTool, device: &str) -> Result<(), String> {
        let (change, ibss) = read(tool, device).ok_or(UNSUPPORTED)?;
        if change && ibss {
            return Ok(());
        }
        // Only the first time: later readings are of our own setting.
        if r.prefs.is_none() {
            r.prefs = Some(AdminPrefs { device: device.to_string(), network_change: change, ibss });
            r.save(dir)?;
        }
        run(tool, device, &[(CHANGE, true), (IBSS, true)])?;
        Ok(())
    }

    pub fn release(r: &mut LockRecord, dir: &StateDir, tool: &dyn NetworkTool) -> Result<(), String> {
        let Some(was) = r.prefs.clone() else { return Ok(()) };
        run(tool, &was.device, &[(CHANGE, was.network_change), (IBSS, was.ibss)])?;
        r.prefs = None;
        r.save(dir)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Mutex;

    /// Answers reads from `shown` and records every other call.
    #[derive(Default)]
    struct Fake {
        shown: Mutex<String>,
        ran: Mutex<Vec<String>>,
    }
    impl NetworkTool for Fake {
        fn run(&self, _program: &str, args: &[String]) -> Result<String, String> {
            let words = args.join(" ");
            if words == "wlan show filters" || words.ends_with(" prefs") {
                return Ok(self.shown.lock().unwrap().clone());
            }
            self.ran.lock().unwrap().push(words);
            Ok(String::new())
        }
    }
    impl Fake {
        fn showing(text: &str) -> Fake {
            Fake { shown: Mutex::new(text.into()), ..Default::default() }
        }
        fn ran(&self) -> Vec<String> {
            std::mem::take(&mut self.ran.lock().unwrap())
        }
    }

    const NO_FILTERS: &str = "Allow list on the system (user)\n    <None>\nBlock list on the system (user)\n    <None>\n";

    fn state_dir() -> (tempfile::TempDir, StateDir) {
        let d = tempfile::tempdir().unwrap();
        let dir = StateDir::new(d.path());
        (d, dir)
    }

    #[test]
    fn windows_adds_allow_then_deny_all_and_removes_them_again() {
        let (_d, dir) = state_dir();
        let (tool, mut r) = (Fake::showing(NO_FILTERS), LockRecord::default());
        filters::apply(&mut r, &dir, &tool, "Lab").unwrap();
        assert_eq!(tool.ran(), ["wlan add filter permission=allow ssid=Lab networktype=infrastructure", "wlan add filter permission=denyall networktype=infrastructure"]);
        assert_eq!(LockRecord::load(&dir), r, "written down");
        *tool.shown.lock().unwrap() = include_str!("../tests/fixtures/netsh-filters.txt").replace("Lab 5G", "Lab");
        filters::apply(&mut r, &dir, &tool, "Lab").unwrap();
        assert!(tool.ran().is_empty(), "already in place");
        filters::apply(&mut r, &dir, &tool, "Studio").unwrap();
        assert_eq!(tool.ran(), ["wlan add filter permission=allow ssid=Studio networktype=infrastructure", "wlan delete filter permission=allow ssid=Lab networktype=infrastructure"]);
        filters::release(&mut r, &dir, &tool).unwrap();
        assert_eq!(tool.ran(), ["wlan delete filter permission=denyall networktype=infrastructure", "wlan delete filter permission=allow ssid=Studio networktype=infrastructure"]);
        assert!(!r.changed_something());
    }

    #[test]
    fn windows_leaves_an_admins_own_filters_alone_and_does_nothing_it_cannot_read() {
        let (_d, dir) = state_dir();
        let (tool, mut r) = (Fake::showing(include_str!("../tests/fixtures/netsh-filters.txt")), LockRecord::default());
        filters::apply(&mut r, &dir, &tool, "Lab 5G").unwrap();
        filters::release(&mut r, &dir, &tool).unwrap();
        assert!(tool.ran().is_empty(), "both were there already");
        *tool.shown.lock().unwrap() = "Der Dienst wird nicht ausgef\u{fc}hrt.".into();
        assert!(filters::apply(&mut r, &dir, &tool, "Lab").is_err());
        *tool.shown.lock().unwrap() = NO_FILTERS.into();
        assert!(filters::apply(&mut r, &dir, &tool, "Caf\u{FFFD}").is_err());
        assert!(tool.ran().is_empty());
    }

    /// CI only (it changes the PC's WLAN filters, which touch Wi-Fi alone): the real `netsh` takes our commands and
    /// what it then prints is read back. Needs the Wireless AutoConfig service.
    #[cfg(windows)]
    #[test]
    #[ignore]
    fn the_real_netsh_takes_the_filters_and_shows_them() {
        use crate::netsh::{filters as read, show_filters, NETSH};
        let tool = crate::network::SystemNetwork;
        let show = || {
            let text = tool.run(NETSH, &show_filters()).unwrap();
            println!("{text}");
            read(&text).expect("the list is read")
        };
        let (_d, dir) = state_dir();
        let mut r = LockRecord::default();
        filters::apply(&mut r, &dir, &tool, "Grlab CI 5G").unwrap();
        let locked = show();
        assert!(locked.deny_all && locked.allowed.iter().any(|a| a == "Grlab CI 5G"), "{locked:?}");
        filters::release(&mut r, &dir, &tool).unwrap();
        let open = show();
        assert!(!open.deny_all && !open.allowed.iter().any(|a| a == "Grlab CI 5G"), "{open:?}");
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn mac_prefs_are_set_and_restored_to_what_they_were() {
        let (_d, dir) = state_dir();
        let (tool, mut r) = (Fake::showing("RequireAdminNetworkChange=NO\nRequireAdminIBSS=YES\nRequireAdminPowerToggle=NO\n"), LockRecord::default());
        airport::apply(&mut r, &dir, &tool, "en0").unwrap();
        assert_eq!(tool.ran(), ["en0 prefs RequireAdminNetworkChange=YES RequireAdminIBSS=YES"]);
        // After a restart the settings read as ours; what was there before is not forgotten.
        *tool.shown.lock().unwrap() = "RequireAdminNetworkChange=YES\nRequireAdminIBSS=YES\n".into();
        let mut r = LockRecord::load(&dir);
        airport::apply(&mut r, &dir, &tool, "en0").unwrap();
        assert!(tool.ran().is_empty());
        airport::release(&mut r, &dir, &tool).unwrap();
        assert_eq!(tool.ran(), ["en0 prefs RequireAdminNetworkChange=NO RequireAdminIBSS=YES"]);
        airport::release(&mut r, &dir, &tool).unwrap();
        assert!(tool.ran().is_empty(), "nothing left to put back");
    }

    #[cfg(target_os = "macos")]
    #[test]
    fn mac_without_airportd_prefs_is_left_alone() {
        let (_d, dir) = state_dir();
        let (tool, mut r) = (Fake::showing(""), LockRecord::default());
        assert!(airport::apply(&mut r, &dir, &tool, "en0").is_err());
        assert!(tool.ran().is_empty() && !r.changed_something());
    }

    #[test]
    fn only_a_named_joined_network_is_learned_and_it_is_forgotten_without_hosts() {
        let (_d, dir) = state_dir();
        let mut r = LockRecord::default();
        let mut s = WifiState { device: "en0".into(), enabled: true, powered: true, joined: true, ..Default::default() };
        r.learn(&dir, &s);
        assert_eq!(r.lab, None);
        s.ssid = Some("Lab".into());
        r.learn(&dir, &s);
        assert_eq!(LockRecord::load(&dir).lab.map(|l| l.ssid), Some("Lab".into()));
        r.forget(&dir);
        assert_eq!(LockRecord::load(&dir).lab, None);
    }
}
