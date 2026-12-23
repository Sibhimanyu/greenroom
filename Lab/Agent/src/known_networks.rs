//! macOS's saved networks (PROTOCOL.md 6.21). Newer macOS hides the joined network's name from `ipconfig` and
//! `networksetup`; the root service can still read this file, where the network joined last is the one it is on.
//! Key names differ between macOS versions, so every known one is accepted, at any depth of a network's entry.

use std::io::Cursor;
use std::time::SystemTime;

use plist::Value;

pub const PATH: &str = "/Library/Preferences/com.apple.wifi.known-networks.plist";

/// Times of a join. `AddedAt` and `UpdatedAt` are left out: iCloud sync moves them without any join.
const JOINED: [&str; 4] = ["JoinedBySystemAt", "JoinedByUserAt", "LastAssociatedAt", "LastConnected"];

fn latest(v: &Value) -> Option<SystemTime> {
    match v {
        Value::Dictionary(d) => d.iter().filter_map(|(k, v)| if JOINED.contains(&k.as_str()) { v.as_date().map(SystemTime::from) } else { latest(v) }).max(),
        Value::Array(a) => a.iter().filter_map(latest).max(),
        _ => None,
    }
}

fn name(key: &str, entry: &Value) -> Option<String> {
    let entry = entry.as_dictionary()?;
    let stored = ["SSID", "SSIDString", "SSID_STR"].iter().find_map(|k| match entry.get(k)? {
        Value::Data(bytes) => String::from_utf8(bytes.clone()).ok(),
        Value::String(s) => Some(s.clone()),
        _ => None,
    });
    stored
        .or_else(|| key.strip_prefix("wifi.network.ssid.").or_else(|| key.strip_prefix("wifi.ssid.")).map(str::to_string))
        .filter(|n| !n.is_empty())
}

/// The name of the network joined most recently. None when the file cannot be read or records no join.
pub fn most_recent_ssid(bytes: &[u8]) -> Option<String> {
    let root = Value::from_reader(Cursor::new(bytes)).ok()?;
    let mut top = root.as_dictionary()?;
    // The older `com.apple.airport.preferences.plist` shape keeps them one level down.
    if let Some(inner) = top.get("KnownNetworks").and_then(Value::as_dictionary) {
        top = inner;
    }
    top.iter().filter_map(|(k, v)| Some((latest(v)?, name(k, v)?))).max().map(|(_, n)| n)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_network_joined_last_wins() {
        // "Never joined" and Home were added or updated later, which is not a join.
        assert_eq!(most_recent_ssid(include_bytes!("../tests/fixtures/known-networks.plist")).as_deref(), Some("Lab 5G"));
    }

    #[test]
    fn the_name_can_come_from_the_key_and_the_file_can_be_binary() {
        let mut entry = plist::Dictionary::new();
        entry.insert("JoinedBySystemAt".into(), Value::Date(SystemTime::UNIX_EPOCH.into()));
        let mut root = plist::Dictionary::new();
        root.insert("wifi.network.ssid.Studio".into(), Value::Dictionary(entry));
        let mut bytes = Vec::new();
        plist::to_writer_binary(&mut bytes, &Value::Dictionary(root)).unwrap();
        assert_eq!(most_recent_ssid(&bytes).as_deref(), Some("Studio"));
    }

    #[test]
    fn junk_and_a_file_with_no_joins_give_nothing() {
        assert_eq!(most_recent_ssid(b"not a plist"), None);
        assert_eq!(most_recent_ssid(b"<plist version=\"1.0\"><dict/></plist>"), None);
    }
}
