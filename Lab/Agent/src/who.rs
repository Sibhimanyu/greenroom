//! Who may send what to this computer: the one place that says so. Every message, stream and command names its
//! senders; nothing here, and nothing that asks here, decides by a wildcard, so a new variant does not compile until
//! somebody has decided. What the web page's people may send is `live/rules.rs`.

use crate::protocol::{Message, StreamKind};

/// The Mac on the other end of a connection.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Mac {
    /// It paired: it is in the trust store.
    Paired,
    /// A Lab Mac app let in by the lab's permit (PROTOCOL.md 18).
    Permitted,
    /// The control-room Mac itself (`run --this-mac`).
    ThisMac,
}

/// Which of them may send a thing.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Who {
    AnyMac,
    /// A paired or a permitted Mac; never This Mac, which somebody is sitting at.
    OtherMac,
    /// A paired Mac only: it installs software or moves the laptop to another network.
    Paired,
    /// Only the service or the helper says this.
    Nobody,
}

impl Who {
    pub fn may(self, mac: Mac) -> bool {
        match (self, mac) {
            (Who::AnyMac, Mac::Paired | Mac::Permitted | Mac::ThisMac) => true,
            (Who::OtherMac, Mac::Paired | Mac::Permitted) => true,
            (Who::OtherMac, Mac::ThisMac) => false,
            (Who::Paired, Mac::Paired) => true,
            (Who::Paired, Mac::Permitted | Mac::ThisMac) => false,
            (Who::Nobody, Mac::Paired | Mac::Permitted | Mac::ThisMac) => false,
        }
    }
}

/// Whether a thing changes something here, or only reads it. A Mac held off by the web or by another Mac may only read.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Does {
    Reads,
    Acts,
}

/// A message on the control stream. A `command` is then decided by its name (`control::command`).
pub fn message(m: &Message) -> (Who, Does) {
    use Does::{Acts, Reads};
    match m {
        Message::ClockPing { .. } | Message::ClockPong { .. } => (Who::AnyMac, Reads),
        Message::Command(_)
        | Message::Permit { .. }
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
        // Of This Mac only Newbie, the AI tester, uses these.
        | Message::ControlStart { .. }
        | Message::ControlEnd { .. }
        | Message::ControlClick { .. }
        | Message::ControlMove { .. }
        | Message::ControlScroll { .. }
        | Message::ControlKey { .. } => (Who::AnyMac, Acts),
        Message::TalkOn {}
        | Message::TalkOff {}
        | Message::Identify { .. }
        | Message::DeviceSetVolume { .. }
        | Message::DeviceSetBrightness { .. }
        | Message::DeviceSetBluetooth { .. }
        | Message::RecordingState { .. } => (Who::OtherMac, Acts),
        Message::AgentUpdate { .. } | Message::NetworkAllowChanges { .. } | Message::NetworkSwitch { .. } => (Who::Paired, Acts),
        Message::Open { .. }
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
        | Message::DeviceInfo(_) => (Who::Nobody, Acts),
    }
}

/// A connection of its own.
pub fn stream(kind: StreamKind) -> Who {
    match kind {
        StreamKind::Control | StreamKind::Screen | StreamKind::Camera | StreamKind::Mic | StreamKind::Sound => Who::AnyMac,
        // Talk would be an echo on This Mac, and it does not pair.
        StreamKind::Talk | StreamKind::Pair => Who::OtherMac,
    }
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use crate::control;
    use serde_json::json;

    const ANY: &[&str] = &[
        "clock.ping", "clock.pong", "command", "permit", "session.start", "session.stop", "setup.show", "mark.begin", "mark.points", "mark.end", "mark.erase", "mark.clear",
        "pointer.move", "pointer.click", "pointer.hide", "gaze.calibrate", "web.open", "web.close", "control.start", "control.end", "control.click", "control.move", "control.scroll", "control.key",
    ];
    const NOT_THIS_MAC: &[&str] = &["talk.on", "talk.off", "identify", "device.set_volume", "device.set_brightness", "device.set_bluetooth", "recording.state"];
    const PAIRED_ONLY: &[&str] = &["agent.update", "network.allow_changes", "network.switch"];

    /// One of every message, by the tag in `protocol.rs`: a message added there and not here fails this.
    pub(crate) fn every_message() -> Vec<(String, Message)> {
        let all: serde_json::Value = serde_json::from_str(
            r##"{
            "v": 1, "stream": "control", "host_id": "h", "host_name": "H", "permit": "p", "device_id": "d", "name": "n", "os": "macos", "agent_version": "1", "helper_connected": true, "clock_us": 1,
            "code": "c", "message": "m", "spake": "s", "fingerprint": "f", "mac": "m", "host_fingerprint": "f", "expires_in_s": 1, "reason": "host_stopped", "tries_left": 1,
            "version": "9.0.0", "url": "https://example.com/a", "sha256": "0", "step": "s", "id": 1, "t1": 1, "t2": 1, "t3": 1, "session_id": "s", "streams": ["screen"], "t_agent_us": 1,
            "tool": "pen", "color": "#000000", "points": [{"x": 0.1, "y": 0.1}], "x": 0.1, "y": 0.1, "control_id": "c", "button": "left", "dx": 0, "dy": 0, "key": "a", "down": true,
            "t": 1, "kind": "click", "calibration_id": "c", "dwell_ms": 1000, "dots": [], "completed": true, "test_id": "t", "salt": "s", "state": "open", "e": {},
            "device": "screen", "detail": "d", "off_seconds": 1, "saved": [], "locked": false, "ssid": "n", "level": 0.5, "muted": false, "on": true,
            "request_id": "r", "ok": true, "phase": "prepare", "status": "ok", "index": 1, "total": 1
        }"##,
        )
        .unwrap();
        // A Windows checkout ends its lines with CR LF.
        let source = include_str!("protocol.rs").replace("\r\n", "\n");
        let messages = &source[source.find("pub enum Message {").expect("the enum")..];
        let messages = &messages[..messages.find("\n}\n").expect("its end")];
        messages
            .split("#[serde(rename = \"")
            .skip(1)
            .map(|rest| rest.split('"').next().expect("a tag").to_string())
            .map(|tag| {
                let mut body = all.clone();
                body["type"] = json!(tag);
                // The two kinds of id: a number for the clock, a word for a stroke.
                if tag.starts_with("mark.") || tag.starts_with("activity.") {
                    body["id"] = json!("m1");
                }
                let m = serde_json::from_value(body).unwrap_or_else(|e| panic!("{tag}: {e}"));
                (tag, m)
            })
            .collect()
    }

    #[test]
    fn every_message_for_every_kind_of_mac() {
        let all = every_message();
        assert!(all.len() >= 55, "{}", all.len());
        for listed in ANY.iter().chain(NOT_THIS_MAC).chain(PAIRED_ONLY) {
            assert!(all.iter().any(|(tag, _)| tag == listed), "{listed} is not a message");
        }
        for (tag, m) in all {
            let tag = tag.as_str();
            let (who, does) = message(&m);
            let expected = [
                (Mac::Paired, ANY.contains(&tag) || NOT_THIS_MAC.contains(&tag) || PAIRED_ONLY.contains(&tag)),
                (Mac::Permitted, ANY.contains(&tag) || NOT_THIS_MAC.contains(&tag)),
                (Mac::ThisMac, ANY.contains(&tag)),
            ];
            for (mac, may) in expected {
                assert_eq!(who.may(mac), may, "{tag} from {mac:?}");
            }
            if who != Who::Nobody {
                assert_eq!(does == Does::Reads, tag.starts_with("clock."), "{tag}");
            }
        }
    }

    #[test]
    fn every_command_for_every_kind_of_mac() {
        let may = |mac: Mac| control::COMMANDS.iter().copied().filter(|n| control::command(n).is_some_and(|(who, _)| who.may(mac))).collect::<Vec<_>>();
        assert_eq!(may(Mac::Paired), control::COMMANDS.to_vec());
        let ending = ["power.sleep", "power.restart", "power.log_out", "power.shutdown"];
        assert_eq!(may(Mac::Permitted), control::COMMANDS.iter().copied().filter(|n| !ending.contains(n)).collect::<Vec<_>>());
        assert_eq!(may(Mac::ThisMac), ["apps.list", "apps.open", "apps.open_url", "permissions.ask"]);
        let reads: Vec<&str> = control::COMMANDS.iter().copied().filter(|n| control::command(n).is_some_and(|(_, does)| does == Does::Reads)).collect();
        assert_eq!(reads, ["apps.list", "audio.list_outputs"]);
        assert!(control::command("something.new").is_none());
    }

    #[test]
    fn every_capability_and_stream() {
        let offered = |mac: Mac| {
            let names = control::FEATURES.iter().copied().chain([control::NETWORK_KEEPALIVE, control::NETWORK_LOCK, control::NETWORK_CONTROL, control::RECORDING_STATE]);
            names.filter(|n| control::capability(n).is_some_and(|who| who.may(mac))).collect::<Vec<_>>()
        };
        assert_eq!(offered(Mac::Paired).len(), control::FEATURES.len() + 4);
        assert_eq!(offered(Mac::Permitted), ["preview", "system_audio", "pointer", "capture.autoresume", "bluetooth", "web", "activity", "recording.state"]);
        assert_eq!(offered(Mac::ThisMac), ["preview", "system_audio", "pointer", "capture.autoresume", "web", "activity"]);
        assert!(control::capability("something.new").is_none());
        use StreamKind::*;
        for (kind, this_mac) in [(Control, true), (Screen, true), (Camera, true), (Mic, true), (Sound, true), (Talk, false), (Pair, false)] {
            assert!(stream(kind).may(Mac::Paired) && stream(kind).may(Mac::Permitted), "{kind:?}");
            assert_eq!(stream(kind).may(Mac::ThisMac), this_mac, "{kind:?}");
        }
    }
}
