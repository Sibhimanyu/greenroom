//! The network keeper on Windows (PROTOCOL.md 6.21): what `netsh` says mapped onto `WifiState`, and the `netsh` calls
//! for each `Action`. `service` and `device` are both the interface's name ("Wi-Fi"); "off and on again" is disable
//! then enable; a network is remembered by its profile name. `netsh` speaks the PC's language: these are the English
//! words, and on another language nothing is recognised, so nothing is changed.

use crate::network::{Action, NetworkTool, WifiState};

pub const NETSH: &str = "netsh.exe";

/// The arguments for one action.
pub fn command(action: &Action) -> (&'static str, Vec<String>) {
    let admin = |name: &str, state: &str| vec!["interface".into(), "set".into(), "interface".into(), format!("name={name}"), format!("admin={state}")];
    let args = match action {
        Action::EnableService(name) | Action::PowerOn(name) => admin(name, "enabled"),
        Action::PowerOff(name) => admin(name, "disabled"),
        Action::Join { device, ssid } => vec!["wlan".into(), "connect".into(), format!("name={ssid}"), format!("interface={device}")],
    };
    (NETSH, args)
}

/// `netsh interface show interface`: (enabled, name) for each row.
pub fn interfaces(text: &str) -> Vec<(bool, String)> {
    text.lines()
        .filter_map(|line| {
            let mut words = line.split_whitespace();
            let enabled = match words.next()? {
                "Enabled" => true,
                "Disabled" => false,
                _ => return None,
            };
            let _state = words.next()?;
            let _kind = words.next()?;
            let name = words.collect::<Vec<_>>().join(" ");
            (!name.is_empty()).then_some((enabled, name))
        })
        .collect()
}

#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub struct Wlan {
    pub name: String,
    pub connected: bool,
    pub ssid: Option<String>,
    pub profile: Option<String>,
    pub radio_off: bool,
}

/// `netsh wlan show interfaces`: one block per wireless interface, starting at `Name`.
pub fn wlan_interfaces(text: &str) -> Vec<Wlan> {
    let mut all: Vec<Wlan> = Vec::new();
    for line in text.lines() {
        let trimmed = line.trim();
        let (key, value) = trimmed.split_once(':').map_or((trimmed, ""), |(k, v)| (k.trim(), v.trim()));
        if key == "Name" {
            all.push(Wlan { name: value.into(), ..Default::default() });
            continue;
        }
        let Some(w) = all.last_mut() else { continue };
        // "Radio status : Hardware On", then "Software Off" on a line of its own.
        if trimmed.ends_with("Hardware Off") || trimmed.ends_with("Software Off") {
            w.radio_off = true;
        }
        match key {
            "State" => w.connected = value == "connected",
            "SSID" if !value.is_empty() => w.ssid = Some(value.into()),
            "Profile" if !value.is_empty() => w.profile = Some(value.into()),
            _ => {}
        }
    }
    all
}

/// `netsh wlan show profiles`: the saved networks, most preferred first.
pub fn profiles(text: &str) -> Vec<String> {
    text.lines()
        .filter_map(|line| {
            let (key, value) = line.split_once(':')?;
            (key.trim().ends_with("User Profile") && !value.trim().is_empty()).then(|| value.trim().to_string())
        })
        .collect()
}

fn looks_wireless(name: &str) -> bool {
    let n = name.to_ascii_lowercase();
    ["wi-fi", "wifi", "wireless", "wlan"].iter().any(|w| n.contains(w))
}

/// None when this PC has no Wi-Fi, or `netsh` did not answer (then nothing is changed).
pub fn observe(tool: &dyn NetworkTool) -> Option<WifiState> {
    let run = |args: &[&str]| tool.run(NETSH, &args.iter().map(|a| a.to_string()).collect::<Vec<_>>()).ok();
    let table = interfaces(&run(&["interface", "show", "interface"])?);
    // Fails on a PC without the wireless service: then only the table can name a (disabled) adapter.
    let wlan = run(&["wlan", "show", "interfaces"]).map(|t| wlan_interfaces(&t)).unwrap_or_default().into_iter().next();
    let name = wlan.as_ref().map(|w| w.name.clone()).or_else(|| table.iter().map(|(_, n)| n).find(|n| looks_wireless(n)).cloned())?;
    let enabled = table.iter().find(|(_, n)| *n == name).is_none_or(|(e, _)| *e);
    // A disabled adapter says nothing about its radio: enabling comes first.
    let powered = wlan.as_ref().is_none_or(|w| !w.radio_off);
    let joined = enabled && powered && wlan.as_ref().is_some_and(|w| w.connected);
    let network = wlan.and_then(|w| w.profile.or(w.ssid)).filter(|_| joined);
    let preferred = if joined { Vec::new() } else { run(&["wlan", "show", "profiles"]).map(|t| profiles(&t)).unwrap_or_default() };
    Some(WifiState { device: name.clone(), service: Some(name), enabled, powered, joined, ssid: network, preferred })
}

#[cfg(test)]
mod tests {
    use super::*;

    const TABLE: &str = "\nAdmin State    State          Type             Interface Name\n-------------------------------------------------------------------------\nEnabled        Connected      Dedicated        Ethernet 2\nDisabled       Disconnected   Dedicated        Wi-Fi\n\n";
    const JOINED: &str = "\nThere is 1 interface on the system:\n\n    Name                   : Wi-Fi\n    Description            : Intel(R) Wi-Fi 6\n    State                  : connected\n    SSID                   : Lab 5G\n    AP BSSID               : aa:bb:cc:dd:ee:ff\n    Radio status           : Hardware On\n                             Software On\n    Profile                : Lab\n";
    const OFF: &str = "    Name                   : Wi-Fi\n    State                  : disconnected\n    Radio status           : Hardware On\n                             Software Off\n";
    const PROFILES: &str = "Profiles on interface Wi-Fi:\n\nUser profiles\n-------------\n    All User Profile     : Lab\n    All User Profile     : Home Wi-Fi\n";

    struct Fake(&'static str, &'static str);
    impl NetworkTool for Fake {
        fn run(&self, _program: &str, args: &[String]) -> Result<String, String> {
            Ok(match args.join(" ").as_str() {
                "interface show interface" => self.0,
                "wlan show interfaces" => self.1,
                _ => PROFILES,
            }
            .to_string())
        }
    }

    #[test]
    fn a_joined_adapter_remembers_its_profile() {
        let s = observe(&Fake("Enabled  Connected  Dedicated  Wi-Fi\n", JOINED)).unwrap();
        assert!(s.enabled && s.powered && s.joined);
        assert_eq!((s.device.as_str(), s.ssid.as_deref()), ("Wi-Fi", Some("Lab")));
        assert!(s.preferred.is_empty());
    }

    #[test]
    fn a_disabled_adapter_is_found_in_the_table_and_a_radio_that_is_off_is_seen() {
        let s = observe(&Fake(TABLE, "There is no wireless interface on the system.\n")).unwrap();
        assert!(!s.enabled && s.powered && !s.joined);
        assert_eq!(s.service.as_deref(), Some("Wi-Fi"));
        let s = observe(&Fake("Enabled  Disconnected  Dedicated  Wi-Fi\n", OFF)).unwrap();
        assert!(s.enabled && !s.powered && !s.joined);
        assert_eq!(s.preferred, ["Lab", "Home Wi-Fi"]);
        assert_eq!(observe(&Fake("Enabled  Connected  Dedicated  Ethernet\n", "nothing")), None);
    }

    #[test]
    fn the_commands_are_these_and_carry_no_password() {
        let words = |a: Action| command(&a).1.join(" ");
        assert_eq!(words(Action::PowerOff("Wi-Fi".into())), "interface set interface name=Wi-Fi admin=disabled");
        assert_eq!(words(Action::EnableService("Wi-Fi".into())), "interface set interface name=Wi-Fi admin=enabled");
        assert_eq!(words(Action::Join { device: "Wi-Fi".into(), ssid: "Lab".into() }), "wlan connect name=Lab interface=Wi-Fi");
    }
}
