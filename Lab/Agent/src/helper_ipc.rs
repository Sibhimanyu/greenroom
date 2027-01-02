//! The local protocol between the service (this crate) and the macOS session helper, a Swift
//! program in the logged-in user's session that owns screen, camera, mic, speaker, overlay and
//! input. It reuses Greenroom's Swift (`AnnotationPainter` for marks, `InputEventTracker`,
//! `MicrophoneTap`) and does the encoding; the service owns the network, pairing and shaping.
//!
//! Transport: a Unix-domain stream socket the service listens on; the helper connects. Messages use
//! the same framing as the network (framing.rs): text = JSON below, binary = `stream tag` byte +
//! one WifiCamWire frame (media.rs). One helper at a time; a new one replaces the old.
//!
//! Access control: the socket is created mode 0600 owned by the service's user, then handed to the
//! console user (`allowed_uid`), and each connection's peer uid is checked (`peer_cred`).
//! On Windows the socket is a named pipe (`win/ipc.rs`), used through the same names.

#[cfg(unix)]
use std::io;
#[cfg(unix)]
use std::path::Path;

use serde::{Deserialize, Serialize};
#[cfg(unix)]
use tokio::net::UnixListener;

use crate::indicator::IndicatorState;
use crate::media::MediaText;
use crate::protocol::{Message, Permissions, StreamKind};

pub const IPC_VERSION: u32 = 1;

/// Which media stream a binary message belongs to.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[repr(u8)]
pub enum MediaStream {
    Screen = 1,
    Camera = 2,
    Mic = 3,
    /// Service to helper: the control room's voice (Opus frames, host take-clock stamps).
    Talk = 4,
    /// What the Mac itself plays (Opus stereo).
    Sound = 5,
}

impl MediaStream {
    pub fn from_u8(b: u8) -> Option<MediaStream> {
        Some(match b {
            1 => MediaStream::Screen,
            2 => MediaStream::Camera,
            3 => MediaStream::Mic,
            4 => MediaStream::Talk,
            5 => MediaStream::Sound,
            _ => return None,
        })
    }
    pub fn kind(self) -> StreamKind {
        match self {
            MediaStream::Screen => StreamKind::Screen,
            MediaStream::Camera => StreamKind::Camera,
            MediaStream::Mic => StreamKind::Mic,
            MediaStream::Talk => StreamKind::Talk,
            MediaStream::Sound => StreamKind::Sound,
        }
    }
    pub fn from_kind(k: StreamKind) -> Option<MediaStream> {
        Some(match k {
            StreamKind::Screen => MediaStream::Screen,
            StreamKind::Camera => MediaStream::Camera,
            StreamKind::Mic => MediaStream::Mic,
            StreamKind::Talk => MediaStream::Talk,
            StreamKind::Sound => MediaStream::Sound,
            _ => return None,
        })
    }
}

/// `[tag][wifi cam wire frame]`
pub fn encode_media(stream: MediaStream, frame: &[u8]) -> Vec<u8> {
    let mut v = Vec::with_capacity(1 + frame.len());
    v.push(stream as u8);
    v.extend_from_slice(frame);
    v
}

pub fn decode_media(body: &[u8]) -> Option<(MediaStream, &[u8])> {
    let (tag, rest) = body.split_first()?;
    Some((MediaStream::from_u8(*tag)?, rest))
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Default)]
pub struct Capabilities {
    pub screen: bool,
    pub camera: bool,
    pub mic: bool,
    pub speaker: bool,
    pub overlay: bool,
    pub input_log: bool,
    pub input_inject: bool,
}

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
#[serde(rename_all = "snake_case")]
pub enum CaptureStatus {
    Running,
    Stopped,
    /// The OS permission is missing (Screen Recording, Camera, Microphone, Accessibility).
    Denied,
    Unavailable,
}

/// Service to helper.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
#[serde(tag = "type")]
pub enum ToHelper {
    /// First message after the helper connects.
    #[serde(rename = "service.hello")]
    ServiceHello { v: u32 },
    /// Start capturing and encoding. The helper stamps frames with the agent clock: the service
    /// sends `clock_zero_offset_us` (agent-clock microseconds at the moment of this message,
    /// helper adds its own monotonic delta since receiving it), so both use one clock.
    #[serde(rename = "capture.start")]
    CaptureStart {
        session_id: String,
        screen: bool,
        camera: bool,
        mic: bool,
        fps: Option<u32>,
        max_dimension: Option<u32>,
        agent_clock_us: u64,
        /// Screen only; see `session.start.preview`.
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        preview: bool,
        /// The lab's policy (`resume_after_user_stop` in the config file); left out when true.
        #[serde(default = "yes", skip_serializing_if = "is_true")]
        resume_after_user_stop: bool,
        /// Capture what this Mac plays too (never the helper's own sound).
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        sound: bool,
    },
    #[serde(rename = "capture.stop")]
    CaptureStop {},
    /// Make the next frame of this stream a key frame.
    #[serde(rename = "keyframe")]
    Keyframe { stream: StreamKind },
    /// The average rate this video stream's encoder should make, for a web session (0: its own).
    #[serde(rename = "bitrate")]
    Bitrate { stream: StreamKind, bps: u32 },
    /// A host message for the helper to act on, unchanged: `mark.*` (draw on the overlay),
    /// `talk.on` / `talk.off` (open or close the speaker path), `control.start` / `control.end`
    /// (take control), and `control.click|move|scroll|key` (inject input).
    #[serde(rename = "forward")]
    Forward { message: Message },
    /// Draw the pairing code on the tester's screen (a centred card on the overlay): "Pairing with <host_name>", the
    /// code, and a countdown to `expires_at` (Unix seconds). The code reaches only this screen, never the host.
    #[serde(rename = "pairing.show")]
    PairingShow { code: String, host_name: String, expires_at: u64 },
    /// Take the pairing card down at once (a new window replaced it, or the link closed). The ordinary endings are
    /// `pairing.update`, which the card shows for a moment before it leaves.
    #[serde(rename = "pairing.hide")]
    PairingHide {},
    /// What happened to the open window: a wrong code (with the tries left), the pairing succeeded, or the window closed
    /// (tries used up, timed out or cancelled).
    #[serde(rename = "pairing.update")]
    PairingUpdate {
        state: PairingState,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        tries_left: Option<u32>,
    },
    /// The tester's menu bar item (CR35): sent on every change, and to a helper that connects while there is one.
    #[serde(rename = "indicator")]
    Indicator {
        state: IndicatorState,
        #[serde(default, skip_serializing_if = "Vec::is_empty")]
        streams: Vec<StreamKind>,
        #[serde(default, skip_serializing_if = "Vec::is_empty")]
        unrecorded: Vec<StreamKind>,
    },
    /// Show the identify card: this device's name and the tester's label, for 3 seconds.
    #[serde(rename = "identify")]
    Identify { device_name: String, tester_label: String },
    /// Windows only: keep the display on, or stop (a session or a recording; LA12).
    #[serde(rename = "awake")]
    Awake { on: bool },
    /// Open the helper's "Allow Greenroom Lab on this Mac" window. The helper ignores it during a session, and when
    /// nothing is missing.
    #[serde(rename = "setup.show")]
    SetupShow {},
    /// The control host is gone and no session runs: let go of anything held for it (keep awake).
    #[serde(rename = "host.gone")]
    HostGone {},
    /// This Mac's name and whether a host is paired with it, after `service.hello` and on change.
    #[serde(rename = "device.state")]
    DeviceState { name: String, paired: bool },
    /// Start a Chrome of its own, with a new empty profile and a debugging port, for a website test (6.23).
    #[serde(rename = "web.launch")]
    WebLaunch { test_id: String },
    /// End that Chrome and delete its profile.
    #[serde(rename = "web.quit")]
    WebQuit { test_id: String },
    /// The answer to `permission.reset`: `ok` false when the service did not or could not clear the entry, and the
    /// helper then tries itself.
    #[serde(rename = "permission.reset_done")]
    PermissionResetDone { permission: String, ok: bool },
    /// The lab, for the set-up window (PROTOCOL.md 14): only after `lab.watch`.
    #[serde(rename = "lab")]
    Lab(LabNews),
}

/// One piece of news about the lab. `event`: `state`, `code`, `waiting`, `claimed`, `expired`, `joined`, `declined`,
/// `left`, `failed`.
#[derive(Serialize, Deserialize, Clone, PartialEq, Default)]
pub struct LabNews {
    pub event: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub lab: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub code: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub expires_in_s: Option<u64>,
    /// `waiting`: the lab's server did not answer.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub trouble: Option<bool>,
    /// `left`: the lab's server heard.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub told: Option<bool>,
    /// `failed`: `join`, `confirm` or `leave`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub what: Option<String>,
    /// `failed`: `offline`, `clock`, `too_many`, `refused`, `server`, `unavailable`, `busy`, `not_allowed`, `expired`.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub reason: Option<String>,
}

impl LabNews {
    pub fn of(event: &str) -> LabNews {
        LabNews { event: event.into(), ..Default::default() }
    }
}

/// The join code is never in a log, not even by way of a debug print.
impl std::fmt::Debug for LabNews {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("LabNews").field("event", &self.event).field("what", &self.what).field("reason", &self.reason).finish_non_exhaustive()
    }
}

/// An authorisation's external form (`admin_auth`), as hex. Never printed.
#[derive(Serialize, Deserialize, Clone, PartialEq, Default)]
#[serde(transparent)]
pub struct AuthForm(pub String);

impl std::fmt::Debug for AuthForm {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("AuthForm(..)")
    }
}

/// The outcome the pairing card shows (`pairing.update.state`).
#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum PairingState {
    WrongCode,
    Paired,
    Closed,
}

/// Helper to service.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
#[serde(tag = "type")]
pub enum FromHelper {
    #[serde(rename = "helper.hello")]
    HelperHello {
        v: u32,
        helper_version: String,
        uid: u32,
        capabilities: Capabilities,
        /// The captured display, in pixels.
        display_width: u32,
        display_height: u32,
    },
    #[serde(rename = "capture.state")]
    CaptureState {
        /// `screen`, `camera`, `mic`, `sound`, `speaker`, `input`.
        device: String,
        status: CaptureStatus,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        detail: Option<String>,
        /// Set for a stream that stopped by itself or came back (6.20).
        #[serde(default, skip_serializing_if = "Option::is_none")]
        code: Option<String>,
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        resuming: bool,
    },
    /// A `config` / `audio` / `audioOff` text message for a media stream, sent before frames and after any encoder restart.
    #[serde(rename = "stream.text")]
    StreamText { stream: StreamKind, text: MediaText },
    /// Whether the tester is talking now (from the microphone being captured), on change.
    #[serde(rename = "voice")]
    Voice { speaking: bool },
    /// The website test's Chrome is up, listening on 127.0.0.1:`port`.
    #[serde(rename = "web.launched")]
    WebLaunched { test_id: String, port: u16, pid: u32, version: String },
    #[serde(rename = "web.failed")]
    WebFailed { test_id: String, reason: String },
    /// That Chrome quit.
    #[serde(rename = "web.exited")]
    WebExited { test_id: String },
    /// A message for the host, passed through: `input.event`, `control.started`, `control.denied`, `activity.event`.
    #[serde(rename = "relay")]
    Relay { message: Message },
    /// Which macOS permissions are allowed: sent after `helper.hello` and on every change.
    #[serde(rename = "helper.permissions")]
    Permissions(Permissions),
    /// The command names this helper can carry out on this Mac (PROTOCOL.md 6.14), after `helper.hello`.
    #[serde(rename = "helper.controls")]
    Controls { controls: Vec<String> },
    /// The tester typed a new name for this Mac in the set-up window.
    #[serde(rename = "device.rename")]
    Rename { name: String },
    /// Clear this Mac's old privacy entry for the helper before it asks again (6.19). `permission`: `screen`,
    /// `accessibility` or `input`.
    #[serde(rename = "permission.reset")]
    PermissionReset { permission: String },
    /// The set-up window shows the lab: say which it is in now, and again when that changes.
    #[serde(rename = "lab.watch")]
    LabWatch {},
    /// Ask the lab's server for a code.
    #[serde(rename = "lab.join")]
    LabJoin {},
    /// Has an admin typed the code?
    #[serde(rename = "lab.check")]
    LabCheck {},
    /// Give up on the code or the question.
    #[serde(rename = "lab.cancel")]
    LabCancel {},
    /// The answer to "Join <lab>?". A yes carries the authorisation the service asks an administrator's password with.
    #[serde(rename = "lab.confirm")]
    LabConfirm {
        yes: bool,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        auth: Option<AuthForm>,
    },
    #[serde(rename = "lab.leave")]
    LabLeave { auth: AuthForm },
}

fn yes() -> bool {
    true
}
fn is_true(b: &bool) -> bool {
    *b
}

impl ToHelper {
    pub fn to_json(&self) -> String {
        serde_json::to_string(self).expect("serialises")
    }
}
impl FromHelper {
    pub fn to_json(&self) -> String {
        serde_json::to_string(self).expect("serialises")
    }
    pub fn from_json(s: &str) -> Result<FromHelper, serde_json::Error> {
        serde_json::from_str(s)
    }
}

#[cfg(windows)]
pub use crate::win::ipc::{connect, current_uid, give_to_uid, listen, listen_admin, peer_is_allowed, LocalListener, LocalStream};

#[cfg(unix)]
pub type LocalListener = UnixListener;
#[cfg(unix)]
pub type LocalStream = tokio::net::UnixStream;

/// The admin socket is made like the helper's (on Windows the two pipes admit different people).
#[cfg(unix)]
pub fn listen_admin(path: &Path) -> io::Result<LocalListener> {
    listen(path)
}

#[cfg(unix)]
pub async fn connect(path: &Path) -> io::Result<LocalStream> {
    tokio::net::UnixStream::connect(path).await
}

/// Listens on a Unix socket, replacing a stale file, mode 0600.
#[cfg(unix)]
pub fn listen(path: &Path) -> io::Result<UnixListener> {
    if let Some(dir) = path.parent() {
        std::fs::create_dir_all(dir)?;
    }
    match std::fs::remove_file(path) {
        Ok(()) => {}
        Err(e) if e.kind() == io::ErrorKind::NotFound => {}
        Err(e) => return Err(e),
    }
    let l = UnixListener::bind(path)?;
    use std::os::unix::fs::PermissionsExt;
    std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600))?;
    Ok(l)
}

#[cfg(unix)]
/// Hands the socket to the console user so the helper (running as them) can connect. Needs root.
pub fn give_to_uid(path: &Path, uid: u32) -> io::Result<()> {
    let c = std::ffi::CString::new(path.as_os_str().as_encoded_bytes()).map_err(|_| io::Error::new(io::ErrorKind::InvalidInput, "path"))?;
    // SAFETY: valid C string; chown with gid -1 leaves the group alone.
    if unsafe { libc::chown(c.as_ptr(), uid, u32::MAX) } == 0 { Ok(()) } else { Err(io::Error::last_os_error()) }
}

#[cfg(unix)]
/// Is this connection from the user we expect (or root)?
pub fn peer_is_allowed(stream: &tokio::net::UnixStream, allowed_uid: u32) -> bool {
    match stream.peer_cred() {
        Ok(c) => c.uid() == allowed_uid || c.uid() == 0,
        Err(_) => false,
    }
}

#[cfg(unix)]
pub fn current_uid() -> u32 {
    // SAFETY: geteuid has no preconditions.
    unsafe { libc::geteuid() }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn media_tags_wrap_a_wifi_cam_wire_frame() {
        let frame = crate::media::encode_frame(crate::media::FrameKind::H264Key, 5, &[1, 2]);
        let wrapped = encode_media(MediaStream::Camera, &frame);
        assert_eq!(wrapped[0], 2);
        let (s, f) = decode_media(&wrapped).unwrap();
        assert_eq!(s, MediaStream::Camera);
        assert_eq!(f, &frame[..]);
        assert!(decode_media(&[9, 1]).is_none());
        assert!(decode_media(&[]).is_none());
    }

    #[test]
    fn forward_carries_a_host_message_untouched() {
        let m = Message::MarkClear {};
        let j = ToHelper::Forward { message: m.clone() }.to_json();
        assert_eq!(j, r#"{"type":"forward","message":{"type":"mark.clear"}}"#);
    }

    #[test]
    fn pairing_update_and_identify_have_the_documented_shape() {
        let w = ToHelper::PairingUpdate { state: PairingState::WrongCode, tries_left: Some(2) };
        assert_eq!(w.to_json(), r#"{"type":"pairing.update","state":"wrong_code","tries_left":2}"#);
        assert_eq!(ToHelper::PairingUpdate { state: PairingState::Paired, tries_left: None }.to_json(), r#"{"type":"pairing.update","state":"paired"}"#);
        assert_eq!(ToHelper::PairingUpdate { state: PairingState::Closed, tries_left: None }.to_json(), r#"{"type":"pairing.update","state":"closed"}"#);
        let i = ToHelper::Identify { device_name: "Lab-04".into(), tester_label: "Tester 2".into() };
        assert_eq!(i.to_json(), r#"{"type":"identify","device_name":"Lab-04","tester_label":"Tester 2"}"#);
    }

    #[test]
    fn the_lab_messages_have_the_documented_shape_and_hide_their_secrets() {
        let news = LabNews { code: Some("482913".into()), expires_in_s: Some(600), ..LabNews::of("code") };
        let sent = ToHelper::Lab(news.clone());
        assert_eq!(sent.to_json(), r#"{"type":"lab","event":"code","code":"482913","expires_in_s":600}"#);
        assert!(!format!("{sent:?}").contains("482913"));
        let yes = FromHelper::from_json(r#"{"type":"lab.confirm","yes":true,"auth":"abab"}"#).unwrap();
        assert_eq!(yes, FromHelper::LabConfirm { yes: true, auth: Some(AuthForm("abab".into())) });
        assert!(!format!("{yes:?}").contains("abab"));
        assert_eq!(FromHelper::from_json(r#"{"type":"lab.confirm","yes":false}"#).unwrap(), FromHelper::LabConfirm { yes: false, auth: None });
        assert!(FromHelper::from_json(r#"{"type":"lab.leave"}"#).is_err(), "leaving needs an authorisation");
        assert_eq!(FromHelper::from_json(r#"{"type":"lab.watch"}"#).unwrap(), FromHelper::LabWatch {});
    }

    #[test]
    fn helper_hello_and_relay_parse() {
        let h = FromHelper::from_json(
            r#"{"type":"helper.hello","v":1,"helper_version":"0.1","uid":501,"capabilities":{"screen":true,"camera":false,"mic":true,"speaker":true,"overlay":true,"input_log":true,"input_inject":false},"display_width":2560,"display_height":1440}"#,
        )
        .unwrap();
        assert!(matches!(h, FromHelper::HelperHello { uid: 501, display_width: 2560, .. }));
        let r = FromHelper::from_json(r#"{"type":"relay","message":{"type":"input.event","t":10,"kind":"click","x":0.5,"y":0.5,"button":"left"}}"#).unwrap();
        assert!(matches!(r, FromHelper::Relay { message: Message::InputEvent { t: 10, .. } }));
    }

    #[test]
    fn stream_text_reuses_the_media_text_shape() {
        let t = FromHelper::StreamText { stream: StreamKind::Screen, text: MediaText::config("avc1.64001f", 1280, 720, &[1, 2]) };
        let v: serde_json::Value = serde_json::from_str(&t.to_json()).unwrap();
        assert_eq!(v["stream"], "screen");
        assert_eq!(v["text"]["type"], "config");
    }

    #[cfg(unix)]
    #[tokio::test]
    async fn socket_is_private_and_peer_uid_is_checked() {
        use std::os::unix::fs::PermissionsExt;
        let d = tempfile::tempdir().unwrap();
        let p = d.path().join("h.sock");
        let l = listen(&p).unwrap();
        assert_eq!(std::fs::metadata(&p).unwrap().permissions().mode() & 0o777, 0o600);
        let c = tokio::net::UnixStream::connect(&p).await.unwrap();
        let (s, _) = l.accept().await.unwrap();
        assert!(peer_is_allowed(&s, current_uid()));
        assert!(!peer_is_allowed(&s, current_uid().wrapping_add(12345)) || current_uid() == 0);
        drop(c);
        // A second listen replaces the stale file.
        drop(l);
        assert!(listen(&p).is_ok());
    }
}
