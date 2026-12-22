//! Control-stream messages (JSON). One `Message` enum covers every connection type; the first
//! message on a connection is always `open`. See PROTOCOL.md, "Control messages".

use serde::{Deserialize, Serialize};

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

/// The macOS permissions of the helper on the tester's Mac (`hello` and `status`, and `helper.permissions`).
/// Screen Recording, Camera and Microphone are required; Accessibility (take control) and Input Monitoring (the
/// click and key log, Esc to skip calibration) are not.
#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct Permissions {
    pub screen: bool,
    pub camera: bool,
    pub mic: bool,
    pub accessibility: bool,
    pub input: bool,
}

impl Permissions {
    /// One line per permission, in the order the setup window asks, for `grlab status`.
    pub fn summary(&self) -> Vec<String> {
        [
            ("Camera", self.camera, "required"),
            ("Microphone", self.mic, "required"),
            ("Screen Recording", self.screen, "required"),
            ("Accessibility", self.accessibility, "for take control"),
            ("Input Monitoring", self.input, "for the click log"),
        ]
        .iter()
        .map(|(name, ok, need)| {
            if *ok { format!("{name:<17} allowed") } else { format!("{name:<17} NOT allowed ({need})") }
        })
        .collect()
    }

    pub fn required_allowed(&self) -> bool {
        self.screen && self.camera && self.mic
    }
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
        helper_connected: bool,
        /// A session is running (the host is reconnecting to it).
        #[serde(default, skip_serializing_if = "Option::is_none")]
        session_id: Option<String>,
        /// The agent's monotonic clock now, microseconds (a first, rough offset sample).
        clock_us: u64,
        /// Absent until the helper has said (or when it is not running).
        #[serde(default, skip_serializing_if = "Option::is_none")]
        permissions: Option<Permissions>,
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
        helper_connected: bool,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        session_id: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        permissions: Option<Permissions>,
    },

    // ---- setup (PROTOCOL.md 6.12) ----
    /// Host to agent: open the permission window on the tester's screen. Refused during a session.
    #[serde(rename = "setup.show")]
    SetupShow {},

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
    /// Host to agent, first message on a `pair` stream: "show me a code on your screen". The agent opens the pairing
    /// window itself and has the session helper draw the code; the code is never sent to the host.
    #[serde(rename = "pair.request")]
    PairRequest {
        /// Shown on the tester's screen ("Pairing with <host_name>").
        host_name: String,
        /// The host's own certificate fingerprint; must equal the one it presented in TLS.
        host_fingerprint: String,
    },
    /// Agent to host: the window is open and the code is on the tester's screen; the connection closes next.
    #[serde(rename = "pair.waiting")]
    PairWaiting { expires_in_s: u64 },
    /// Host to agent (on a new `pair` stream): forget the request, close the window, hide the code.
    #[serde(rename = "pair.cancel")]
    PairCancel {},
    #[serde(rename = "pair.failed")]
    PairFailed {
        /// `wrong_code`, `window_closed`, `expired`, `busy`, `protocol`; for `pair.request`: `no_display`, `busy`, `rate_limited`.
        reason: String,
        tries_left: u32,
    },

    // ---- update on request (PROTOCOL.md 6.11) ----
    /// Host to agent: replace yourself with this release. `url` must be this version's asset on the project's GitHub releases.
    #[serde(rename = "agent.update")]
    AgentUpdate { version: String, url: String, sha256: String },
    /// Agent to host: `downloading`, `checking`, `installing` or `restarting`.
    #[serde(rename = "agent.update.progress")]
    AgentUpdateProgress { step: String },
    /// Agent to host: nothing changed (or the previous version was put back); `reason` is a sentence for the person.
    #[serde(rename = "agent.update.failed")]
    AgentUpdateFailed { reason: String },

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

    // ---- experimental gaze calibration (PROTOCOL.md 6.9) ----
    /// Host to agent to helper: show these dots one at a time on the tester's screen, `dwell_ms` each.
    #[serde(rename = "gaze.calibrate")]
    GazeCalibrate { calibration_id: String, points: Vec<Point>, dwell_ms: u32 },
    /// Helper to agent to host: the dots it showed with their times on the agent clock, and whether it got through them all.
    #[serde(rename = "gaze.calibrated")]
    GazeCalibrated { calibration_id: String, dots: Vec<GazeDot>, completed: bool },

    /// Helper to agent to host: the tester pressed Esc during the calibration, so the run was skipped. Followed by a
    /// `gaze.calibrated` with `completed: false`.
    #[serde(rename = "gaze.skipped")]
    GazeSkipped { calibration_id: String },

    // ---- identify (PROTOCOL.md 6.10) ----
    /// Host to agent: show this device's name (and the tester's label) on its screen for a few seconds, to tell which laptop is which.
    /// Needs the session helper, not a session.
    #[serde(rename = "identify")]
    Identify {
        #[serde(default)]
        tester_label: String,
    },

    #[serde(rename = "device.connected")]
    DeviceConnected {
        /// `screen`, `camera`, `mic`, `speaker`, `helper`.
        device: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        detail: Option<String>,
    },
    #[serde(rename = "device.lost")]
    DeviceLost { device: String, reason: String },

    // ---- volume and brightness (PROTOCOL.md 6.13); they need the session helper, not a session ----
    /// Host to agent to helper: the default output's volume (0..1) and mute.
    #[serde(rename = "device.set_volume")]
    DeviceSetVolume { level: f64, muted: bool },
    /// Host to agent to helper: the built-in display's brightness (0..1).
    #[serde(rename = "device.set_brightness")]
    DeviceSetBrightness { level: f64 },
    /// Helper to agent to host: the levels now. A value the Mac has no control for is absent.
    #[serde(rename = "device.levels")]
    DeviceLevels {
        #[serde(default, skip_serializing_if = "Option::is_none")]
        volume: Option<f64>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        muted: Option<bool>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        brightness: Option<f64>,
    },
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
                | Message::GazeCalibrate { .. }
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
        fn level(v: f64) -> Result<(), String> {
            if (0.0..=1.0).contains(&v) { Ok(()) } else { Err("levels must be within 0..1".into()) }
        }
        match self {
            Message::DeviceSetVolume { level: l, .. } | Message::DeviceSetBrightness { level: l } => level(*l),
            Message::DeviceLevels { volume, brightness, .. } => volume.iter().chain(brightness.iter()).try_for_each(|v| level(*v)),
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
            Message::GazeCalibrate { calibration_id, points, dwell_ms } => {
                id(calibration_id)?;
                if points.is_empty() || points.len() > GAZE_MAX_POINTS {
                    return Err(format!("a calibration has 1 to {GAZE_MAX_POINTS} points"));
                }
                if !GAZE_DWELL_MS.contains(dwell_ms) {
                    return Err("dwell_ms must be 500 to 5000".into());
                }
                pts(points)
            }
            _ => Ok(()),
        }
    }
}

/// One calibration dot as the helper showed it: `start` and `end` are agent-clock microseconds.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct GazeDot {
    pub x: f64,
    pub y: f64,
    pub start: u64,
    pub end: u64,
}

pub const GAZE_MAX_POINTS: usize = 25;
pub const GAZE_DWELL_MS: std::ops::RangeInclusive<u32> = 500..=5000;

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
            Message::MarkClear {},
            Message::PairDone {},
            Message::PairRequest { host_name: "A".into(), host_fingerprint: "f".into() },
            Message::PairWaiting { expires_in_s: 300 },
            Message::PairCancel {},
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
            Message::SessionStart { screen, camera, mic, .. } => {
                assert!(screen && !camera && mic);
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
    fn identify_and_gaze_skipped_have_the_documented_shape() {
        let m = Message::Identify { tester_label: "Tester 2".into() };
        assert_eq!(m.to_json(), r#"{"type":"identify","tester_label":"Tester 2"}"#);
        assert_eq!(Message::from_json(r#"{"type":"identify"}"#).unwrap(), Message::Identify { tester_label: String::new() }, "the label is optional");
        assert!(m.validate().is_ok());
        let s = Message::GazeSkipped { calibration_id: "g1".into() };
        assert_eq!(s.to_json(), r#"{"type":"gaze.skipped","calibration_id":"g1"}"#);
        assert!(!m.is_helper_bound() && !s.is_helper_bound(), "identify goes to the helper in its own message, skipped only comes back");
    }

    #[test]
    fn gaze_calibration_roundtrips_and_validates() {
        let m = Message::GazeCalibrate { calibration_id: "g1".into(), points: vec![Point { x: 0.1, y: 0.1 }, Point { x: 0.5, y: 0.5 }], dwell_ms: 1500 };
        let v: serde_json::Value = serde_json::from_str(&m.to_json()).unwrap();
        assert_eq!(v["type"], "gaze.calibrate");
        assert_eq!(v["dwell_ms"], 1500);
        assert_eq!(Message::from_json(&m.to_json()).unwrap(), m);
        assert!(m.is_helper_bound());
        assert!(m.validate().is_ok());
        let none = Message::GazeCalibrate { calibration_id: "g".into(), points: vec![], dwell_ms: 1500 };
        assert!(none.validate().is_err());
        let fast = Message::GazeCalibrate { calibration_id: "g".into(), points: vec![Point { x: 0.0, y: 0.0 }], dwell_ms: 50 };
        assert!(fast.validate().is_err());
        let off = Message::GazeCalibrate { calibration_id: "g".into(), points: vec![Point { x: 1.5, y: 0.0 }], dwell_ms: 1500 };
        assert!(off.validate().is_err());
        let done = Message::GazeCalibrated { calibration_id: "g1".into(), dots: vec![GazeDot { x: 0.1, y: 0.1, start: 5, end: 9 }], completed: true };
        assert_eq!(Message::from_json(&done.to_json()).unwrap(), done);
        assert!(!done.is_helper_bound(), "a host must not be able to send the helper's answer");
    }

    #[test]
    fn setup_and_permissions_have_the_documented_shape() {
        assert_eq!(Message::SetupShow {}.to_json(), r#"{"type":"setup.show"}"#);
        assert!(!Message::SetupShow {}.is_helper_bound(), "it goes to the helper as its own message");
        let p = Permissions { screen: false, camera: true, mic: true, accessibility: false, input: false };
        let m = Message::Status { helper_connected: true, session_id: None, permissions: Some(p) };
        assert_eq!(m.to_json(), r#"{"type":"status","helper_connected":true,"permissions":{"screen":false,"camera":true,"mic":true,"accessibility":false,"input":false}}"#);
        assert_eq!(Message::from_json(&m.to_json()).unwrap(), m);
        let old = Message::from_json(r#"{"type":"status","helper_connected":true}"#).unwrap();
        assert!(matches!(old, Message::Status { permissions: None, .. }), "an older agent sends none");
    }

    #[test]
    fn permission_summary_names_each_and_says_why_it_matters() {
        let p = Permissions { screen: false, camera: true, mic: true, accessibility: false, input: true };
        assert_eq!(
            p.summary(),
            vec![
                "Camera            allowed",
                "Microphone        allowed",
                "Screen Recording  NOT allowed (required)",
                "Accessibility     NOT allowed (for take control)",
                "Input Monitoring  allowed",
            ]
        );
        assert!(!p.required_allowed());
        assert!(Permissions { screen: true, camera: true, mic: true, ..Default::default() }.required_allowed());
    }

    #[test]
    fn volume_and_brightness_have_the_documented_shape_and_range() {
        let v = Message::DeviceSetVolume { level: 0.5, muted: true };
        assert_eq!(v.to_json(), r#"{"type":"device.set_volume","level":0.5,"muted":true}"#);
        let b = Message::DeviceSetBrightness { level: 1.0 };
        assert_eq!(b.to_json(), r#"{"type":"device.set_brightness","level":1.0}"#);
        let all = Message::DeviceLevels { volume: Some(0.25), muted: Some(false), brightness: Some(0.75) };
        assert_eq!(all.to_json(), r#"{"type":"device.levels","volume":0.25,"muted":false,"brightness":0.75}"#);
        let none = Message::DeviceLevels { volume: None, muted: None, brightness: None };
        assert_eq!(none.to_json(), r#"{"type":"device.levels"}"#);
        for m in [v, b, all, none] {
            assert_eq!(Message::from_json(&m.to_json()).unwrap(), m);
            assert!(m.validate().is_ok());
            assert!(!m.is_helper_bound(), "forwarded without a session, so not in the session-bound set");
        }
        for bad in [-0.1, 1.01, f64::NAN, f64::INFINITY] {
            assert!(Message::DeviceSetVolume { level: bad, muted: false }.validate().is_err(), "{bad}");
            assert!(Message::DeviceSetBrightness { level: bad }.validate().is_err(), "{bad}");
            assert!(Message::DeviceLevels { volume: None, muted: None, brightness: Some(bad) }.validate().is_err(), "{bad}");
        }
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
