//! Control-stream messages (JSON). One `Message` enum covers every connection type; the first
//! message on a connection is always `open`. See PROTOCOL.md, "Control messages".

use serde::{Deserialize, Serialize};

use crate::shaping::ProfileSpec;
use crate::shaping::Profile;

/// Bumped only for incompatible changes. Both sides send it in `open` / `hello`.
pub const PROTOCOL_VERSION: u32 = 1;

/// Which kind of connection this is. The host opens one TLS connection per stream.
#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[serde(rename_all = "snake_case")]
pub enum StreamKind {
    /// Pairing exchange (only while a pairing window is open).
    Pair,
    /// JSON control messages, both directions.
    Control,
    /// Agent to host: H.264 frames of the whole display.
    Screen,
    /// Agent to host: H.264 frames of the tester's camera.
    Camera,
    /// Agent to host: Opus blocks of the tester's microphone.
    Mic,
    /// Host to agent: Opus blocks of the control room's voice.
    Talk,
}

impl StreamKind {
    pub fn is_agent_to_host_media(self) -> bool {
        matches!(self, StreamKind::Screen | StreamKind::Camera | StreamKind::Mic)
    }
}

#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Tool {
    Pointer,
    Pen,
    Highlighter,
    Arrow,
    Eraser,
}

/// A point in device-normalised coordinates: 0..1 across the captured display, origin top-left.
#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

impl Point {
    pub fn is_normalised(&self) -> bool {
        (0.0..=1.0).contains(&self.x) && (0.0..=1.0).contains(&self.y)
    }
}

#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum MouseButton {
    Left,
    Right,
    Middle,
}

#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum ButtonAction {
    Down,
    Up,
    Click,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Default)]
pub struct WiredStatus {
    /// The lab interface the agent is bound to (for example `en5`); null when none is configured.
    pub interface: Option<String>,
    /// False when the wired link is missing: the host must not start a session on this device.
    pub ok: bool,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Default)]
pub struct ShapingStatus {
    /// The Wi-Fi interface rules are applied to (for example `en0`).
    pub interface: Option<String>,
    /// False when the agent cannot shape (not root, no interface): profile.set answers with an error.
    pub available: bool,
}

/// Why a session or a stream ended.
#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum EndReason {
    HostStopped,
    HostLinkLost,
    HelperLost,
    Replaced,
}

#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum InputKind {
    Click,
    Key,
    Scroll,
    Move,
}

/// Every control-stream message. `type` is the tag; unknown fields are ignored, unknown types are an
/// `error{code:"unknown_type"}` (not fatal).
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
#[serde(tag = "type")]
pub enum Message {
    // ---- connection ----
    /// Host to agent, first message of every connection.
    #[serde(rename = "open")]
    Open {
        v: u32,
        stream: StreamKind,
        host_id: String,
        host_name: String,
        /// Media and talk streams: the session they belong to.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        session_id: Option<String>,
    },
    /// Agent to host, first answer on a control connection.
    #[serde(rename = "hello")]
    Hello {
        v: u32,
        device_id: String,
        name: String,
        os: String,
        agent_version: String,
        wired: WiredStatus,
        shaping: ShapingStatus,
        helper_connected: bool,
        /// A session is running (the host is reconnecting to it).
        #[serde(default, skip_serializing_if = "Option::is_none")]
        session_id: Option<String>,
        /// The agent's monotonic clock now, microseconds (a first, rough offset sample).
        clock_us: u64,
    },
    #[serde(rename = "error")]
    Error {
        code: String,
        message: String,
        #[serde(default)]
        fatal: bool,
    },
    #[serde(rename = "status")]
    Status {
        wired: WiredStatus,
        shaping: ShapingStatus,
        helper_connected: bool,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        session_id: Option<String>,
    },

    // ---- pairing ----
    /// Both directions. Host (side A) sends first; the agent (side B) answers.
    #[serde(rename = "pair.spake")]
    PairSpake {
        /// SPAKE2 message, base64 (standard, padded).
        spake: String,
        /// SHA-256 of the sender's own TLS certificate, lowercase hex.
        fingerprint: String,
        /// Agent only: the opaque device id and name.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        device_id: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        name: Option<String>,
    },
    /// Key confirmation, host first, then agent. `mac` is lowercase hex HMAC-SHA256.
    #[serde(rename = "pair.confirm")]
    PairConfirm { mac: String },
    /// Host to agent: the host verified the agent's confirmation and stored the agent's fingerprint.
    #[serde(rename = "pair.done")]
    PairDone {},
    /// Agent to host: the host is stored; the connection closes next.
    #[serde(rename = "pair.paired")]
    PairPaired { device_id: String },
    #[serde(rename = "pair.failed")]
    PairFailed {
        /// `wrong_code`, `window_closed`, `expired`, `busy`, `protocol`.
        reason: String,
        tries_left: u32,
    },

    // ---- clock ----
    #[serde(rename = "clock.ping")]
    ClockPing { id: u64, t1: u64 },
    #[serde(rename = "clock.pong")]
    ClockPong { id: u64, t1: u64, t2: u64, t3: u64 },

    // ---- session ----
    #[serde(rename = "session.start")]
    SessionStart {
        session_id: String,
        #[serde(default = "yes")]
        screen: bool,
        #[serde(default)]
        camera: bool,
        #[serde(default = "yes")]
        mic: bool,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        fps: Option<u32>,
        /// Longest side in pixels the helper should encode the screen at.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        max_dimension: Option<u32>,
        /// Starting network profile.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        profile: Option<ProfileSpec>,
    },
    #[serde(rename = "session.started")]
    SessionStarted {
        session_id: String,
        /// The streams the host may now open: any of `screen`, `camera`, `mic`, `talk`.
        streams: Vec<StreamKind>,
        t_agent_us: u64,
    },
    #[serde(rename = "session.stop")]
    SessionStop { session_id: String },
    #[serde(rename = "session.stopped")]
    SessionStopped { session_id: String, reason: EndReason },

    // ---- network profile ----
    #[serde(rename = "profile.set")]
    ProfileSet { profile: ProfileSpec },
    #[serde(rename = "profile.clear")]
    ProfileClear {},
    #[serde(rename = "profile.confirmed")]
    ProfileConfirmed {
        /// What is in effect now; null after a clear.
        profile: Option<Profile>,
        interface: Option<String>,
        /// True when the rules were applied to the system; false in dry-run or when clearing nothing.
        applied: bool,
        dry_run: bool,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        note: Option<String>,
    },

    // ---- marks (host to agent) ----
    #[serde(rename = "mark.begin")]
    MarkBegin {
        id: String,
        tool: Tool,
        /// `#RRGGBB`.
        color: String,
        points: Vec<Point>,
    },
    /// More points on a stroke still being drawn.
    #[serde(rename = "mark.points")]
    MarkPoints { id: String, points: Vec<Point> },
    #[serde(rename = "mark.end")]
    MarkEnd { id: String },
    /// Remove one stroke.
    #[serde(rename = "mark.erase")]
    MarkErase { id: String },
    #[serde(rename = "mark.clear")]
    MarkClear {},

    // ---- talk-back ----
    #[serde(rename = "talk.on")]
    TalkOn {},
    #[serde(rename = "talk.off")]
    TalkOff {},

    // ---- take control ----
    #[serde(rename = "control.start")]
    ControlStart { control_id: String },
    #[serde(rename = "control.started")]
    ControlStarted { control_id: String },
    #[serde(rename = "control.denied")]
    ControlDenied { control_id: String, reason: String },
    #[serde(rename = "control.click")]
    ControlClick {
        x: f64,
        y: f64,
        button: MouseButton,
        #[serde(default = "click")]
        action: ButtonAction,
    },
    #[serde(rename = "control.move")]
    ControlMove { x: f64, y: f64 },
    #[serde(rename = "control.scroll")]
    ControlScroll { x: f64, y: f64, dx: f64, dy: f64 },
    #[serde(rename = "control.key")]
    ControlKey {
        /// Platform-neutral key name (`a`, `Return`, `ArrowLeft`, `F5`).
        key: String,
        down: bool,
        #[serde(default)]
        modifiers: Vec<String>,
    },
    #[serde(rename = "control.end")]
    ControlEnd {
        #[serde(default, skip_serializing_if = "Option::is_none")]
        control_id: Option<String>,
    },

    // ---- agent to host: what the tester did, what the device lost ----
    /// A click, key, scroll or move on the tester's device, stamped on the agent clock.
    #[serde(rename = "input.event")]
    InputEvent {
        t: u64,
        kind: InputKind,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        x: Option<f64>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        y: Option<f64>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        button: Option<MouseButton>,
        /// Keys: the key name only, never the typed text.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        key: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        down: Option<bool>,
        #[serde(default, skip_serializing_if = "Vec::is_empty")]
        modifiers: Vec<String>,
    },
    #[serde(rename = "device.connected")]
    DeviceConnected {
        /// `screen`, `camera`, `mic`, `speaker`, `wired`, `helper`.
        device: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        detail: Option<String>,
    },
    #[serde(rename = "device.lost")]
    DeviceLost { device: String, reason: String },
}

fn yes() -> bool {
    true
}
fn click() -> ButtonAction {
    ButtonAction::Click
}

impl Message {
    pub fn to_json(&self) -> String {
        serde_json::to_string(self).expect("messages always serialise")
    }

    pub fn from_json(s: &str) -> Result<Message, serde_json::Error> {
        serde_json::from_str(s)
    }

    pub fn error(code: &str, message: &str, fatal: bool) -> Message {
        Message::Error { code: code.into(), message: message.into(), fatal }
    }

    /// Marks and take-control messages the service forwards to the session helper untouched.
    pub fn is_helper_bound(&self) -> bool {
        matches!(
            self,
            Message::MarkBegin { .. }
                | Message::MarkPoints { .. }
                | Message::MarkEnd { .. }
                | Message::MarkErase { .. }
                | Message::MarkClear {}
                | Message::TalkOn {}
                | Message::TalkOff {}
                | Message::ControlClick { .. }
                | Message::ControlMove { .. }
                | Message::ControlScroll { .. }
                | Message::ControlKey { .. }
        )
    }

    /// Checks the fields serde cannot: coordinate ranges, colour form, id lengths.
    pub fn validate(&self) -> Result<(), String> {
        fn pts(p: &[Point]) -> Result<(), String> {
            if p.len() > 4096 {
                return Err("too many points".into());
            }
            if p.iter().all(Point::is_normalised) { Ok(()) } else { Err("points must be within 0..1".into()) }
        }
        fn id(s: &str) -> Result<(), String> {
            if s.is_empty() || s.len() > 64 { Err("id must be 1 to 64 characters".into()) } else { Ok(()) }
        }
        match self {
            Message::MarkBegin { id: i, color, points, .. } => {
                id(i)?;
                if !is_hex_colour(color) {
                    return Err("color must be #RRGGBB".into());
                }
                pts(points)
            }
            Message::MarkPoints { id: i, points } => {
                id(i)?;
                pts(points)
            }
            Message::MarkEnd { id: i } | Message::MarkErase { id: i } => id(i),
            Message::ControlClick { x, y, .. } | Message::ControlMove { x, y } | Message::ControlScroll { x, y, .. } => {
                if (Point { x: *x, y: *y }).is_normalised() { Ok(()) } else { Err("x and y must be within 0..1".into()) }
            }
            Message::SessionStart { session_id, .. } | Message::SessionStop { session_id } => id(session_id),
            Message::ControlStart { control_id } => id(control_id),
            _ => Ok(()),
        }
    }
}

pub fn is_hex_colour(s: &str) -> bool {
    s.len() == 7 && s.starts_with('#') && s[1..].chars().all(|c| c.is_ascii_hexdigit())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn marks_roundtrip_with_documented_shape() {
        let m = Message::MarkBegin {
            id: "m1".into(),
            tool: Tool::Pen,
            color: "#FF3B30".into(),
            points: vec![Point { x: 0.1, y: 0.2 }],
        };
        let j = m.to_json();
        let v: serde_json::Value = serde_json::from_str(&j).unwrap();
        assert_eq!(v["type"], "mark.begin");
        assert_eq!(v["tool"], "pen");
        assert_eq!(v["points"][0]["x"], 0.1);
        assert_eq!(Message::from_json(&j).unwrap(), m);
    }

    #[test]
    fn every_tag_is_dotted_lowercase() {
        let samples = vec![
            Message::ClockPing { id: 1, t1: 2 },
            Message::TalkOn {},
            Message::MarkClear {},
            Message::ControlEnd { control_id: None },
            Message::ProfileClear {},
            Message::PairDone {},
        ];
        for m in samples {
            let v: serde_json::Value = serde_json::from_str(&m.to_json()).unwrap();
            let t = v["type"].as_str().unwrap();
            assert!(t.chars().all(|c| c.is_ascii_lowercase() || c == '.' || c == '_'), "{t}");
        }
    }

    #[test]
    fn defaults_fill_session_start_and_click() {
        let m = Message::from_json(r#"{"type":"session.start","session_id":"s1"}"#).unwrap();
        match m {
            Message::SessionStart { screen, camera, mic, profile, .. } => {
                assert!(screen && !camera && mic && profile.is_none());
            }
            _ => panic!(),
        }
        let c = Message::from_json(r#"{"type":"control.click","x":0.5,"y":0.5,"button":"left"}"#).unwrap();
        assert!(matches!(c, Message::ControlClick { action: ButtonAction::Click, .. }));
    }

    #[test]
    fn validation_rejects_out_of_range_points_and_bad_colours() {
        let bad = Message::MarkBegin { id: "a".into(), tool: Tool::Pen, color: "red".into(), points: vec![] };
        assert!(bad.validate().is_err());
        let off = Message::MarkPoints { id: "a".into(), points: vec![Point { x: 1.2, y: 0.0 }] };
        assert!(off.validate().is_err());
        let ok = Message::MarkPoints { id: "a".into(), points: vec![Point { x: 1.0, y: 0.0 }] };
        assert!(ok.validate().is_ok());
        assert!(Message::ControlMove { x: -0.1, y: 0.5 }.validate().is_err());
    }

    #[test]
    fn unknown_type_fails_to_parse_so_the_agent_can_answer_unknown_type() {
        assert!(Message::from_json(r#"{"type":"nope"}"#).is_err());
    }

    #[test]
    fn helper_bound_set_is_marks_talk_and_control_input() {
        assert!(Message::MarkClear {}.is_helper_bound());
        assert!(Message::TalkOn {}.is_helper_bound());
        assert!(!Message::ClockPing { id: 0, t1: 0 }.is_helper_bound());
        assert!(!Message::ControlStart { control_id: "c".into() }.is_helper_bound());
    }
}
