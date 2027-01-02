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
    /// Agent to host: Opus blocks (stereo) of what the tester's Mac plays (`system_audio`, 0.1.4+).
    Sound,
    /// Host to agent: Opus blocks of the control room's voice.
    Talk,
}

impl StreamKind {
    pub fn is_agent_to_host_media(self) -> bool {
        matches!(self, StreamKind::Screen | StreamKind::Camera | StreamKind::Mic | StreamKind::Sound)
    }
    pub fn is_audio(self) -> bool {
        matches!(self, StreamKind::Mic | StreamKind::Sound | StreamKind::Talk)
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
/// A tester's laptop needs all five (lab-admin.md LA10). A PC has a switch for the camera and the microphone only,
/// and its helper reports the other three as allowed.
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
            ("Camera", self.camera),
            ("Microphone", self.mic),
            ("Screen Recording", self.screen),
            ("Accessibility", self.accessibility),
            ("Input Monitoring", self.input),
        ]
        .iter()
        .map(|(name, ok)| {
            // `install.sh` looks for these words.
            if *ok { format!("{name:<17} allowed") } else { format!("{name:<17} NOT allowed (required)") }
        })
        .collect()
    }

    pub fn required_allowed(&self) -> bool {
        self.screen && self.camera && self.mic && self.accessibility && self.input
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
        /// A host that never paired: the lab server's `mac` permit for the certificate of this connection (PROTOCOL.md 18).
        #[serde(default, skip_serializing_if = "Option::is_none")]
        permit: Option<String>,
    },
    /// Host to agent on the control stream: the renewed `mac` permit.
    #[serde(rename = "permit")]
    Permit { permit: String },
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
        /// The command names this device supports (PROTOCOL.md 6.14). Empty until the helper has said.
        #[serde(default, skip_serializing_if = "Vec::is_empty")]
        capabilities: Vec<String>,
    },
    #[serde(rename = "error")]
    Error {
        code: String,
        message: String,
        #[serde(default)]
        fatal: bool,
        /// With `busy`: the name of the host that holds the device.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        holder: Option<String>,
    },
    #[serde(rename = "status")]
    Status {
        helper_connected: bool,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        session_id: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        permissions: Option<Permissions>,
        #[serde(default, skip_serializing_if = "Vec::is_empty")]
        capabilities: Vec<String>,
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
        /// A glance at the screen, not a test: low rate and size, no camera, microphone, input log or anything on the
        /// tester's screen. Needs the `preview` capability. A real session replaces it.
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        preview: bool,
        /// Also send what the tester's Mac plays, on the `sound` stream. Needs the `system_audio` capability; never in a preview.
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        sound: bool,
    },
    #[serde(rename = "session.started")]
    SessionStarted {
        session_id: String,
        /// The streams the host may now open: any of `screen`, `camera`, `mic`, `sound`, `talk`.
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

    // ---- laser pointer (host to agent, PROTOCOL.md 6.18): drawn only, never moves or clicks the cursor ----
    #[serde(rename = "pointer.move")]
    PointerMove { x: f64, y: f64 },
    #[serde(rename = "pointer.click")]
    PointerClick { x: f64, y: f64 },
    #[serde(rename = "pointer.hide")]
    PointerHide {},

    // ---- the session's Mac records it (PROTOCOL.md 6.25) ----
    /// Host to agent, from the Mac whose session it is: it records these streams from its end, or (`on: false`) no longer.
    /// The tester's menu bar says so.
    #[serde(rename = "recording.state")]
    RecordingState {
        on: bool,
        #[serde(default)]
        screen: bool,
        #[serde(default)]
        camera: bool,
        #[serde(default)]
        mic: bool,
        #[serde(default)]
        sound: bool,
    },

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
        /// Modifier keys held while clicking (only a web session sends them).
        #[serde(default, skip_serializing_if = "Vec::is_empty")]
        modifiers: Vec<String>,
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

    // ---- a website under test (PROTOCOL.md 6.23); the service drives it, the helper only starts and ends Chrome ----
    /// Host to agent: open this link in a Chrome of its own. `salt` goes into the hashes of query values.
    #[serde(rename = "web.open")]
    WebOpen { test_id: String, url: String, salt: String },
    #[serde(rename = "web.close")]
    WebClose { test_id: String },
    /// Agent to host: `opening`, `open`, `closed` or `failed`.
    #[serde(rename = "web.state")]
    WebState {
        test_id: String,
        state: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        reason: Option<String>,
    },
    /// Agent to host: one thing that happened on the website. Built and cleaned by `web::clean`, the only source of `e`.
    #[serde(rename = "web.event")]
    WebEvent { test_id: String, e: serde_json::Value },

    // ---- which app is in front (PROTOCOL.md 6.24) ----
    /// Helper to agent to host, only during a session.
    #[serde(rename = "activity.event")]
    ActivityEvent(Box<Activity>),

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
        /// `resumed`: a stream that stopped by itself is back (6.20).
        #[serde(default, skip_serializing_if = "Option::is_none")]
        code: Option<String>,
    },
    #[serde(rename = "device.lost")]
    DeviceLost {
        device: String,
        /// The sentence a person reads.
        reason: String,
        /// Why it stopped by itself: `user_stopped`, `failed` or `interrupted` (6.20).
        #[serde(default, skip_serializing_if = "Option::is_none")]
        code: Option<String>,
        /// The device is starting it again.
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        resuming: bool,
    },

    /// Agent to host: something happened to the device while the host could not see it (6.21). `kind`: `network_restored` or `network_switched_back`.
    #[serde(rename = "device.notice")]
    DeviceNotice {
        kind: String,
        detail: String,
        off_seconds: u64,
        /// Whole seconds since it happened, time asleep counted.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        age_s: Option<u64>,
    },

    // ---- the observer and the Wi-Fi (PROTOCOL.md 6.22); the service handles these, never the helper ----
    /// Agent to host: the Wi-Fi now. Sent on connect and on change.
    #[serde(rename = "device.network")]
    DeviceNetwork {
        /// The network it is on, when known.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        ssid: Option<String>,
        /// The saved networks it can be switched to.
        saved: Vec<String>,
        locked: bool,
        /// Seconds since 1970 until which the tester may change the Wi-Fi.
        #[serde(default, skip_serializing_if = "Option::is_none")]
        allowed_until: Option<u64>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        lab_ssid: Option<String>,
    },
    /// Host to agent: let the tester change the Wi-Fi for `minutes`, or (`off`) stop now.
    #[serde(rename = "network.allow_changes")]
    NetworkAllowChanges {
        #[serde(default, skip_serializing_if = "Option::is_none")]
        minutes: Option<u32>,
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        off: bool,
    },
    /// Host to agent: join this saved network. Answered by a `device.notice`.
    #[serde(rename = "network.switch")]
    NetworkSwitch { ssid: String },

    // ---- volume, brightness and Bluetooth (PROTOCOL.md 6.13); they need the session helper, not a session ----
    /// Host to agent to helper: the default output's volume (0..1) and mute.
    #[serde(rename = "device.set_volume")]
    DeviceSetVolume { level: f64, muted: bool },
    /// Host to agent to helper: the built-in display's brightness (0..1).
    #[serde(rename = "device.set_brightness")]
    DeviceSetBrightness { level: f64 },
    /// Host to agent to helper: the Bluetooth controller's power.
    #[serde(rename = "device.set_bluetooth")]
    DeviceSetBluetooth { on: bool },
    /// Helper to agent to host: the levels now. A value the Mac has no control for is absent.
    #[serde(rename = "device.levels")]
    DeviceLevels {
        #[serde(default, skip_serializing_if = "Option::is_none")]
        volume: Option<f64>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        muted: Option<bool>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        brightness: Option<f64>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        bluetooth: Option<bool>,
    },

    // ---- machine controls and system information (PROTOCOL.md 6.14 to 6.17) ----
    /// Host to agent (to helper): do one thing on the device. Answered by `command.result` with the same `request_id`.
    #[serde(rename = "command")]
    Command(Box<CommandRequest>),
    #[serde(rename = "command.result")]
    CommandResult(Box<CommandOutcome>),
    /// Helper to agent to host: one step of `test.prepare` / `test.finish`.
    #[serde(rename = "test.progress")]
    TestProgress(Box<StepProgress>),
    /// Agent to host: what the device is and how it is doing. Every field is optional.
    #[serde(rename = "device.info")]
    DeviceInfo(Box<SystemInfo>),
}

/// The body of `activity.event` (6.24). Fields the contract does not name are dropped by being left out here.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Default)]
pub struct Activity {
    pub t: u64,
    /// `app`, `element` or `idle`.
    pub kind: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub app: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub id: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub role: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub name: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub ctx: Option<String>,
    /// The element's box, 0 to 1 on the display.
    #[serde(default, rename = "box", skip_serializing_if = "Option::is_none")]
    pub bounds: Option<[f64; 4]>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub click: Option<[f64; 2]>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub active: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub on: Option<bool>,
}

impl Activity {
    /// The words `role` may be (6.24); anything else is `other`.
    const ROLES: &'static [&'static str] = &["button", "link", "menuitem", "tab", "checkbox", "radio", "textbox", "combobox", "slider", "listitem", "treeitem", "image", "text", "document", "other"];

    /// Cuts the words to the lengths the contract allows. `false`: not a kind the contract knows.
    pub fn trim(&mut self) -> bool {
        for (field, max) in [(&mut self.app, 100), (&mut self.id, 200), (&mut self.role, 20), (&mut self.name, 60), (&mut self.ctx, 60)] {
            if let Some(s) = field {
                *s = s.chars().filter(|c| !c.is_control()).take(max).collect();
            }
        }
        if self.role.as_deref().is_some_and(|r| !Self::ROLES.contains(&r)) {
            self.role = Some("other".into());
        }
        matches!(self.kind.as_str(), "app" | "element" | "idle")
    }
}

/// The body of `command`. Only `request_id` and `name` are always there; `control::check_args` says what each name needs.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Default)]
pub struct CommandRequest {
    pub request_id: String,
    pub name: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub on: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mode: Option<String>,
    /// An audio output id (`audio.list_outputs`).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub device: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub level: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub display_id: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub bundle_id: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub url: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub text: Option<String>,
    /// The host's token saying the person confirmed (restart, shut down, log out).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub confirm: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub preset: Option<Preset>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub after: Option<AfterTest>,
    /// `permissions.ask`: one of `control::PERMISSION_NAMES`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub permission: Option<String>,
}

/// `test.prepare`.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Default)]
pub struct Preset {
    #[serde(default)]
    pub quit_apps: bool,
    #[serde(default = "yes")]
    pub skip_unsaved: bool,
    /// Empties the clipboard (a lab's `reset`).
    #[serde(default)]
    pub clear_clipboard: bool,
    /// Bundle ids that `quit_apps` leaves running.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub keep: Vec<String>,
    #[serde(default)]
    pub dnd: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub volume: Option<f64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub brightness: Option<f64>,
    /// Absent leaves Bluetooth as it is.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub bluetooth: Option<bool>,
    #[serde(default)]
    pub hide_desktop_icons: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub open_app: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub open_url: Option<String>,
    #[serde(default)]
    pub keep_awake: bool,
    #[serde(default)]
    pub empty_downloads: bool,
}

/// `test.finish`.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Default)]
pub struct AfterTest {
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub quit_apps: Vec<String>,
    #[serde(default)]
    pub dnd_off: bool,
    #[serde(default)]
    pub release_keep_awake: bool,
    #[serde(default)]
    pub show_desktop_icons: bool,
}

/// The body of `command.result`.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Default)]
pub struct CommandOutcome {
    pub request_id: String,
    pub name: String,
    pub ok: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub code: Option<String>,
    /// A sentence for the person.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub reason: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub apps: Option<Vec<AppInfo>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub outputs: Option<Vec<AudioOutput>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub text: Option<String>,
}

impl CommandOutcome {
    pub fn failed(req: &CommandRequest, code: &str, reason: &str) -> Message {
        Message::CommandResult(Box::new(CommandOutcome {
            request_id: req.request_id.clone(),
            name: req.name.clone(),
            ok: false,
            code: Some(code.into()),
            reason: Some(reason.into()),
            ..Default::default()
        }))
    }
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct AppInfo {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub bundle_id: Option<String>,
    pub name: String,
    pub pid: i32,
    pub active: bool,
    pub hidden: bool,
    /// Has unsaved changes. Absent: not known.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub unsaved: Option<bool>,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct AudioOutput {
    pub id: String,
    pub name: String,
    pub current: bool,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct StepProgress {
    pub request_id: String,
    /// `prepare` or `finish`.
    pub phase: String,
    pub step: String,
    /// `ok`, `skipped` or `failed`.
    pub status: String,
    /// 1-based, of `total` steps.
    pub index: u32,
    pub total: u32,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub reason: Option<String>,
    /// The app this line is about (`quit_apps`).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub app: Option<String>,
}

#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq)]
pub struct DisplayInfo {
    pub id: u32,
    /// Points.
    pub width: u32,
    pub height: u32,
    pub pixel_width: u32,
    pub pixel_height: u32,
    pub scale: f64,
    pub main: bool,
    pub builtin: bool,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Default)]
pub struct WifiInfo {
    /// Only when macOS lets the helper read it (it needs Location).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub ssid: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub rssi_dbm: Option<i32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub noise_dbm: Option<i32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tx_rate_mbps: Option<u32>,
}

/// `device.info`. The last block is filled in by the service, the rest by the helper.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Default)]
pub struct SystemInfo {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub model_name: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub model_id: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub chip: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub memory_bytes: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub os_version: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub disk_free_bytes: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub disk_total_bytes: Option<u64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub battery_percent: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub charging: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub on_ac: Option<bool>,
    /// `low`, `auto` or `high` (6.28): the one for the power source in use.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub power_mode: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub power_modes: Option<Vec<String>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub wifi: Option<WifiInfo>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub displays: Option<Vec<DisplayInfo>>,
    /// The display the screen stream shows.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub captured_display: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub screen_locked: Option<bool>,
    /// The display sleeps (LA15).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub display_asleep: Option<bool>,
    /// False: another user's session is in front (fast user switching).
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub on_console: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub secure_input: Option<bool>,
    /// `dark` or `light`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub appearance: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub night_shift: Option<bool>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub keep_awake: Option<bool>,
    /// The default input device's volume, 0...1.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub input_volume: Option<f64>,

    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub mac: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub interface: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub at_login_window: Option<bool>,
    /// The name of the host holding the control connection.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub controller: Option<String>,
    /// Take control is on.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub control_active: Option<bool>,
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
        Message::Error { code: code.into(), message: message.into(), fatal, holder: None }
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
            Message::NetworkAllowChanges { minutes, off } => {
                if *off || minutes.is_some_and(|m| (1..=240).contains(&m)) { Ok(()) } else { Err("minutes must be within 1..240, or off".into()) }
            }
            Message::RecordingState { on, screen, camera, mic, sound } => {
                if !on || *screen || *camera || *mic || *sound { Ok(()) } else { Err("on needs at least one of screen, camera, mic and sound".into()) }
            }
            Message::NetworkSwitch { ssid } => {
                if ssid.is_empty() || ssid.len() > 255 { Err("ssid must be 1 to 255 bytes".into()) } else { Ok(()) }
            }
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
            Message::ControlClick { x, y, .. }
            | Message::ControlMove { x, y }
            | Message::ControlScroll { x, y, .. }
            | Message::PointerMove { x, y }
            | Message::PointerClick { x, y } => {
                if (Point { x: *x, y: *y }).is_normalised() { Ok(()) } else { Err("x and y must be within 0..1".into()) }
            }
            Message::SessionStart { session_id, .. } | Message::SessionStop { session_id } => id(session_id),
            Message::ControlStart { control_id } => id(control_id),
            Message::WebOpen { test_id, url, salt } => {
                id(test_id)?;
                if salt.len() > 128 {
                    return Err("salt must be at most 128 characters".into());
                }
                let lower = url.to_ascii_lowercase();
                if url.len() > 2000 || !(lower.starts_with("http://") || lower.starts_with("https://")) {
                    return Err("url must be an http or https address".into());
                }
                Ok(())
            }
            Message::WebClose { test_id } => id(test_id),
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
            // Nothing here for serde to have missed. A command's arguments are `control::check_args`.
            Message::Open { .. }
            | Message::Permit { .. }
            | Message::Hello { .. }
            | Message::Error { .. }
            | Message::Status { .. }
            | Message::SetupShow {}
            | Message::PairSpake { .. }
            | Message::PairConfirm { .. }
            | Message::PairDone {}
            | Message::PairPaired { .. }
            | Message::PairRequest { .. }
            | Message::PairWaiting { .. }
            | Message::PairCancel {}
            | Message::PairFailed { .. }
            | Message::AgentUpdate { .. }
            | Message::AgentUpdateProgress { .. }
            | Message::AgentUpdateFailed { .. }
            | Message::ClockPing { .. }
            | Message::ClockPong { .. }
            | Message::SessionStarted { .. }
            | Message::SessionStopped { .. }
            | Message::MarkClear {}
            | Message::PointerHide {}
            | Message::TalkOn {}
            | Message::TalkOff {}
            | Message::ControlStarted { .. }
            | Message::ControlDenied { .. }
            | Message::ControlKey { .. }
            | Message::ControlEnd { .. }
            | Message::InputEvent { .. }
            | Message::GazeCalibrated { .. }
            | Message::GazeSkipped { .. }
            | Message::WebState { .. }
            | Message::WebEvent { .. }
            | Message::ActivityEvent(_)
            | Message::Identify { .. }
            | Message::DeviceConnected { .. }
            | Message::DeviceLost { .. }
            | Message::DeviceNotice { .. }
            | Message::DeviceNetwork { .. }
            | Message::DeviceSetBluetooth { .. }
            | Message::Command(_)
            | Message::CommandResult(_)
            | Message::TestProgress(_)
            | Message::DeviceInfo(_) => Ok(()),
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
    fn pointer_messages_have_the_documented_shape_and_stay_on_the_screen() {
        for (m, j) in [
            (Message::PointerMove { x: 0.25, y: 1.0 }, r#"{"type":"pointer.move","x":0.25,"y":1.0}"#),
            (Message::PointerClick { x: 0.5, y: 0.5 }, r#"{"type":"pointer.click","x":0.5,"y":0.5}"#),
            (Message::PointerHide {}, r#"{"type":"pointer.hide"}"#),
        ] {
            assert_eq!(m.to_json(), j);
            assert_eq!(Message::from_json(j).unwrap(), m);
            assert!(m.validate().is_ok());
        }
        assert!(Message::PointerMove { x: 1.1, y: 0.0 }.validate().is_err());
        assert!(Message::PointerClick { x: 0.0, y: -0.1 }.validate().is_err());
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
    }

    #[test]
    fn gaze_calibration_roundtrips_and_validates() {
        let m = Message::GazeCalibrate { calibration_id: "g1".into(), points: vec![Point { x: 0.1, y: 0.1 }, Point { x: 0.5, y: 0.5 }], dwell_ms: 1500 };
        let v: serde_json::Value = serde_json::from_str(&m.to_json()).unwrap();
        assert_eq!(v["type"], "gaze.calibrate");
        assert_eq!(v["dwell_ms"], 1500);
        assert_eq!(Message::from_json(&m.to_json()).unwrap(), m);
        assert!(m.validate().is_ok());
        let none = Message::GazeCalibrate { calibration_id: "g".into(), points: vec![], dwell_ms: 1500 };
        assert!(none.validate().is_err());
        let fast = Message::GazeCalibrate { calibration_id: "g".into(), points: vec![Point { x: 0.0, y: 0.0 }], dwell_ms: 50 };
        assert!(fast.validate().is_err());
        let off = Message::GazeCalibrate { calibration_id: "g".into(), points: vec![Point { x: 1.5, y: 0.0 }], dwell_ms: 1500 };
        assert!(off.validate().is_err());
        let done = Message::GazeCalibrated { calibration_id: "g1".into(), dots: vec![GazeDot { x: 0.1, y: 0.1, start: 5, end: 9 }], completed: true };
        assert_eq!(Message::from_json(&done.to_json()).unwrap(), done);
    }

    #[test]
    fn setup_and_permissions_have_the_documented_shape() {
        assert_eq!(Message::SetupShow {}.to_json(), r#"{"type":"setup.show"}"#);
        let p = Permissions { screen: false, camera: true, mic: true, accessibility: false, input: false };
        let m = Message::Status { helper_connected: true, session_id: None, permissions: Some(p), capabilities: vec![] };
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
                "Accessibility     NOT allowed (required)",
                "Input Monitoring  allowed",
            ]
        );
        assert!(!p.required_allowed());
        let all = Permissions { screen: true, camera: true, mic: true, accessibility: true, input: true };
        assert!(all.required_allowed());
        for missing in [Permissions { camera: false, ..all }, Permissions { mic: false, ..all }, Permissions { screen: false, ..all }, Permissions { accessibility: false, ..all }, Permissions { input: false, ..all }] {
            assert!(!missing.required_allowed(), "{missing:?}");
        }
    }

    #[test]
    fn volume_and_brightness_have_the_documented_shape_and_range() {
        let v = Message::DeviceSetVolume { level: 0.5, muted: true };
        assert_eq!(v.to_json(), r#"{"type":"device.set_volume","level":0.5,"muted":true}"#);
        let b = Message::DeviceSetBrightness { level: 1.0 };
        assert_eq!(b.to_json(), r#"{"type":"device.set_brightness","level":1.0}"#);
        assert_eq!(Message::DeviceSetBluetooth { on: false }.to_json(), r#"{"type":"device.set_bluetooth","on":false}"#);
        let all = Message::DeviceLevels { volume: Some(0.25), muted: Some(false), brightness: Some(0.75), bluetooth: Some(false) };
        assert_eq!(all.to_json(), r#"{"type":"device.levels","volume":0.25,"muted":false,"brightness":0.75,"bluetooth":false}"#);
        let none = Message::DeviceLevels { volume: None, muted: None, brightness: None, bluetooth: None };
        assert_eq!(none.to_json(), r#"{"type":"device.levels"}"#);
        for m in [v, b, all, none] {
            assert_eq!(Message::from_json(&m.to_json()).unwrap(), m);
            assert!(m.validate().is_ok());
        }
        for bad in [-0.1, 1.01, f64::NAN, f64::INFINITY] {
            assert!(Message::DeviceSetVolume { level: bad, muted: false }.validate().is_err(), "{bad}");
            assert!(Message::DeviceSetBrightness { level: bad }.validate().is_err(), "{bad}");
            assert!(Message::DeviceLevels { volume: None, muted: None, brightness: Some(bad), bluetooth: None }.validate().is_err(), "{bad}");
        }
    }

    #[test]
    fn commands_results_and_info_have_the_documented_shape() {
        let m = Message::from_json(r#"{"type":"command","request_id":"r1","name":"power.restart","confirm":"abcdefgh"}"#).unwrap();
        let Message::Command(r) = &m else { panic!("{m:?}") };
        assert_eq!((r.name.as_str(), r.confirm.as_deref()), ("power.restart", Some("abcdefgh")));
        assert_eq!(m.to_json(), r#"{"type":"command","request_id":"r1","name":"power.restart","confirm":"abcdefgh"}"#);
        let p = Message::from_json(r#"{"type":"command","request_id":"r2","name":"test.prepare","preset":{"quit_apps":true}}"#).unwrap();
        let Message::Command(r) = &p else { panic!() };
        assert!(r.preset.as_ref().unwrap().skip_unsaved, "unsaved apps are skipped unless the host says otherwise");
        let f = CommandOutcome::failed(r, "busy", "Already preparing.");
        assert_eq!(f.to_json(), r#"{"type":"command.result","request_id":"r2","name":"test.prepare","ok":false,"code":"busy","reason":"Already preparing."}"#);
        let i = Message::DeviceInfo(Box::new(SystemInfo { battery_percent: Some(80), mac: Some("aa:bb:cc:dd:ee:ff".into()), ..Default::default() }));
        assert_eq!(i.to_json(), r#"{"type":"device.info","battery_percent":80,"mac":"aa:bb:cc:dd:ee:ff"}"#);
        assert_eq!(Message::from_json(&i.to_json()).unwrap(), i);
    }

    #[test]
    fn unknown_type_fails_to_parse_so_the_agent_can_answer_unknown_type() {
        assert!(Message::from_json(r#"{"type":"nope"}"#).is_err());
    }

    #[test]
    fn helper_bound_set_is_marks_talk_and_control_input() {
    }
}
