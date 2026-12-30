//! `grlab run --this-mac`: the control-room Mac itself as a machine (spec R54). One trusted host, no pairing, and an
//! allow list of what may be asked of it: anything not named here is refused with code `this_mac` and not
//! advertised, so a command added later is refused until someone adds it. Everything here is pure.

use anyhow::{bail, Result};

use crate::protocol::{Message, StreamKind};
use crate::trust::TrustedPeer;

/// The capability that says so in `hello` and `status`, and the error code of every refusal.
pub const CAPABILITY: &str = "this_mac";
pub const CODE: &str = "this_mac";
pub const REASON: &str = "This Mac does not do that: you are sitting at it.";

/// The commands (6.14) that may run.
pub const COMMANDS: &[&str] = &["apps.list", "apps.open", "apps.open_url", "permissions.ask"];
/// The capabilities that are not commands, and may be advertised.
pub const FEATURES: &[&str] = &["preview", "system_audio", "pointer", "capture.autoresume", "web", "activity"];

pub fn command_allowed(name: &str) -> bool {
    COMMANDS.contains(&name)
}

pub fn capability_allowed(name: &str) -> bool {
    command_allowed(name) || FEATURES.contains(&name)
}

/// Control-stream messages a host may send. A `command` passes here and is then checked by name.
pub fn message_allowed(m: &Message) -> bool {
    matches!(
        m,
        Message::ClockPing { .. }
            | Message::ClockPong { .. }
            | Message::SessionStart { .. }
            | Message::SessionStop { .. }
            | Message::SetupShow {}
            | Message::MarkBegin { .. }
            | Message::MarkPoints { .. }
            | Message::MarkEnd { .. }
            | Message::MarkErase { .. }
            | Message::MarkClear {}
            | Message::PointerMove { .. }
            | Message::PointerClick { .. }
            | Message::PointerHide {}
            | Message::GazeCalibrate { .. }
            | Message::WebOpen { .. }
            | Message::WebClose { .. }
            // Only Newbie, the AI tester, uses these (Lab offers no Control of This Mac).
            | Message::ControlStart { .. }
            | Message::ControlEnd { .. }
            | Message::ControlClick { .. }
            | Message::ControlMove { .. }
            | Message::ControlScroll { .. }
            | Message::ControlKey { .. }
            | Message::Command(_)
    )
}

/// The connections a host may open. No talk-back (it would be an echo), no pairing.
pub fn stream_allowed(kind: StreamKind) -> bool {
    matches!(kind, StreamKind::Control | StreamKind::Screen | StreamKind::Camera | StreamKind::Mic | StreamKind::Sound)
}

/// The `--trust-host` file: `{"fingerprint","id","name"}`, public values only.
pub fn parse_trust_host(text: &str) -> Result<TrustedPeer> {
    #[derive(serde::Deserialize)]
    struct File {
        fingerprint: String,
        id: String,
        name: String,
    }
    let f: File = serde_json::from_str(text)?;
    if f.fingerprint.len() != 64 || !f.fingerprint.chars().all(|c| c.is_ascii_digit() || ('a'..='f').contains(&c)) {
        bail!("fingerprint must be 64 lowercase hex characters");
    }
    if f.id.is_empty() {
        bail!("id is empty");
    }
    Ok(TrustedPeer { fingerprint: f.fingerprint, id: f.id, name: f.name, paired_at: 0 })
}

/// The one line `grlab run --this-mac` prints on stdout when it is up.
pub fn ready_line(port: u16, device_id: &str, fingerprint: &str, helper_socket: &str) -> String {
    serde_json::json!({ "event": "ready", "port": port, "device_id": device_id, "fingerprint": fingerprint, "helper_socket": helper_socket }).to_string()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::control;
    use crate::protocol::CommandRequest;

    #[test]
    fn the_allow_list_over_every_command_the_agent_knows() {
        let allowed: Vec<&str> = control::COMMANDS.iter().copied().filter(|c| command_allowed(c)).collect();
        assert_eq!(allowed, ["apps.list", "apps.open", "apps.open_url", "permissions.ask"]);
        let features: Vec<&str> = control::FEATURES
            .iter()
            .chain([&control::NETWORK_KEEPALIVE, &control::NETWORK_LOCK, &control::NETWORK_CONTROL])
            .copied()
            .filter(|c| !capability_allowed(c))
            .collect();
        assert_eq!(features, ["bluetooth", "network.keepalive", "network.lock", "network.control"]);
        assert!(!command_allowed("something.new"));
    }

    #[test]
    fn talk_levels_network_update_and_pairing_are_not_allowed() {
        for m in [
            Message::TalkOn {},
            Message::TalkOff {},
            Message::DeviceSetVolume { level: 0.5, muted: false },
            Message::DeviceSetBrightness { level: 0.5 },
            Message::DeviceSetBluetooth { on: true },
            Message::NetworkAllowChanges { minutes: Some(1), off: false },
            Message::NetworkSwitch { ssid: "a".into() },
            Message::AgentUpdate { version: "9.9.9".into(), url: "u".into(), sha256: "s".into() },
            Message::Identify { tester_label: String::new() },
            Message::PairRequest { host_name: "h".into(), host_fingerprint: "f".into() },
            Message::PairCancel {},
            Message::PairDone {},
            Message::PairSpake { spake: "s".into(), fingerprint: "f".into(), device_id: None, name: None },
            Message::PairConfirm { mac: "m".into() },
        ] {
            assert!(!message_allowed(&m), "{m:?}");
        }
        assert!(message_allowed(&Message::Command(Box::default())));
        assert!(!stream_allowed(StreamKind::Talk) && !stream_allowed(StreamKind::Pair));
    }

    #[test]
    fn the_trust_file_holds_public_values_only_and_is_checked() {
        let fp = "ab".repeat(32);
        let p = parse_trust_host(&format!(r#"{{"fingerprint":"{fp}","id":"h1","name":"Lab"}}"#)).unwrap();
        assert_eq!((p.fingerprint.as_str(), p.id.as_str(), p.name.as_str()), (fp.as_str(), "h1", "Lab"));
        for bad in ["", "{}", r#"{"fingerprint":"xx","id":"h","name":"n"}"#, &format!(r#"{{"fingerprint":"{fp}","id":"","name":"n"}}"#)] {
            assert!(parse_trust_host(bad).is_err(), "{bad}");
        }
    }

    #[test]
    fn the_ready_line_is_one_line_of_json() {
        let l = ready_line(4242, "d1", "ff", "/tmp/a b/helper.sock");
        assert!(!l.contains('\n'));
        let v: serde_json::Value = serde_json::from_str(&l).unwrap();
        assert_eq!(v, serde_json::json!({"event":"ready","port":4242,"device_id":"d1","fingerprint":"ff","helper_socket":"/tmp/a b/helper.sock"}));
    }
}
