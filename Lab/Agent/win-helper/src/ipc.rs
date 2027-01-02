//! The link to the service: framing (PROTOCOL.md section 3, the same bytes as `src/framing.rs`), the section-9
//! messages, the write queue with its back-pressure rule, and the named-pipe client.

use std::io;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::Arc;

use serde::{Deserialize, Serialize};
use serde_json::Value;
use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};
use tokio::sync::mpsc;

use crate::Outgoing;

/// The service's pipe. The service creates it with an ACL for the signed-in user only.
pub const DEFAULT_PIPE: &str = r"\\.\pipe\greenroomlab-helper";

pub const IPC_VERSION: u32 = 1;

// ---- framing ----

pub const MAX_MESSAGE_BYTES: usize = 8 * 1024 * 1024;
pub const KIND_TEXT: u8 = 1;
pub const KIND_BINARY: u8 = 2;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Frame {
    Text(String),
    Binary(Vec<u8>),
}

pub fn encode(frame: &Frame) -> Vec<u8> {
    let (kind, body): (u8, &[u8]) = match frame {
        Frame::Text(s) => (KIND_TEXT, s.as_bytes()),
        Frame::Binary(b) => (KIND_BINARY, b),
    };
    let mut out = Vec::with_capacity(5 + body.len());
    out.extend_from_slice(&((body.len() + 1) as u32).to_be_bytes());
    out.push(kind);
    out.extend_from_slice(body);
    out
}

/// `Ok(None)` on a clean end of stream between messages.
pub async fn read_frame<R: AsyncRead + Unpin>(r: &mut R) -> io::Result<Option<Frame>> {
    let mut len = [0u8; 4];
    match r.read_exact(&mut len).await {
        Ok(_) => {}
        Err(e) if e.kind() == io::ErrorKind::UnexpectedEof => return Ok(None),
        Err(e) => return Err(e),
    }
    let n = u32::from_be_bytes(len) as usize;
    if n == 0 || n > MAX_MESSAGE_BYTES + 1 {
        return Err(io::Error::new(io::ErrorKind::InvalidData, "bad message length"));
    }
    let mut buf = vec![0u8; n];
    r.read_exact(&mut buf).await?;
    let kind = buf[0];
    let body = buf.split_off(1);
    match kind {
        KIND_TEXT => String::from_utf8(body)
            .map(|s| Some(Frame::Text(s)))
            .map_err(|_| io::Error::new(io::ErrorKind::InvalidData, "text message is not UTF-8")),
        KIND_BINARY => Ok(Some(Frame::Binary(body))),
        _ => Err(io::Error::new(io::ErrorKind::InvalidData, "unknown message kind")),
    }
}

// ---- messages ----

fn yes() -> bool {
    true
}
fn is_true(b: &bool) -> bool {
    *b
}

/// Service to helper. `forward.message` stays JSON: it is a host message handed to whoever acts on it.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
#[serde(tag = "type")]
pub enum ToHelper {
    #[serde(rename = "service.hello")]
    ServiceHello { v: u32 },
    #[serde(rename = "capture.start")]
    CaptureStart {
        session_id: String,
        screen: bool,
        camera: bool,
        mic: bool,
        fps: Option<u32>,
        max_dimension: Option<u32>,
        agent_clock_us: u64,
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        preview: bool,
        #[serde(default = "yes", skip_serializing_if = "is_true")]
        resume_after_user_stop: bool,
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        sound: bool,
    },
    #[serde(rename = "capture.stop")]
    CaptureStop {},
    #[serde(rename = "keyframe")]
    Keyframe { stream: String },
    /// The average rate this video stream's encoder should make, for a web session (0: its own).
    #[serde(rename = "bitrate")]
    Bitrate { stream: String, bps: u32 },
    #[serde(rename = "forward")]
    Forward { message: Value },
    #[serde(rename = "pairing.show")]
    PairingShow { code: String, host_name: String, expires_at: u64 },
    #[serde(rename = "pairing.hide")]
    PairingHide {},
    #[serde(rename = "pairing.update")]
    PairingUpdate {
        state: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        tries_left: Option<u32>,
    },
    /// The tester's notification-area icon (CR35). `state`: `none`, `watched` or `recording`.
    #[serde(rename = "indicator")]
    Indicator {
        state: String,
        #[serde(default, skip_serializing_if = "Vec::is_empty")]
        streams: Vec<String>,
        #[serde(default, skip_serializing_if = "Vec::is_empty")]
        unrecorded: Vec<String>,
    },
    #[serde(rename = "identify")]
    Identify { device_name: String, tester_label: String },
    #[serde(rename = "setup.show")]
    SetupShow {},
    #[serde(rename = "host.gone")]
    HostGone {},
    /// Keep the display on, or stop: a session or a recording (LA12).
    #[serde(rename = "awake")]
    Awake { on: bool },
    #[serde(rename = "device.state")]
    DeviceState { name: String, paired: bool },
    /// macOS only (6.19); Windows never asks for it.
    #[serde(rename = "permission.reset_done")]
    PermissionResetDone { permission: String, ok: bool },
    /// 6.23: start the website test's browser.
    #[serde(rename = "web.launch")]
    WebLaunch { test_id: String },
    #[serde(rename = "web.quit")]
    WebQuit { test_id: String },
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

#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum CaptureStatus {
    Running,
    Stopped,
    Denied,
    Unavailable,
}

#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
pub struct Permissions {
    pub screen: bool,
    pub camera: bool,
    pub mic: bool,
    pub accessibility: bool,
    pub input: bool,
}

/// The `stream.text` bodies this helper makes (section 8).
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
#[serde(tag = "type")]
pub enum MediaText {
    #[serde(rename = "config")]
    Config { codec: String, width: u32, height: u32, description: String },
    #[serde(rename = "audio")]
    Audio { codec: String, rate: u32, channels: u32 },
    #[serde(rename = "audioOff")]
    AudioOff { reason: String },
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
        display_width: u32,
        display_height: u32,
    },
    #[serde(rename = "capture.state")]
    CaptureState {
        device: String,
        status: CaptureStatus,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        detail: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        code: Option<String>,
        #[serde(default, skip_serializing_if = "std::ops::Not::not")]
        resuming: bool,
    },
    #[serde(rename = "stream.text")]
    StreamText { stream: String, text: MediaText },
    /// macOS only so far: this helper does not listen for speech yet.
    #[serde(rename = "voice")]
    Voice { speaking: bool },
    #[serde(rename = "relay")]
    Relay { message: Value },
    #[serde(rename = "helper.permissions")]
    Permissions(Permissions),
    #[serde(rename = "helper.controls")]
    Controls { controls: Vec<String> },
    #[serde(rename = "device.rename")]
    Rename { name: String },
    /// macOS only (6.19); this helper never sends it.
    #[serde(rename = "permission.reset")]
    PermissionReset { permission: String },
    #[serde(rename = "web.launched")]
    WebLaunched { test_id: String, port: u16, pid: u32, version: String },
    #[serde(rename = "web.failed")]
    WebFailed { test_id: String, reason: String },
    /// That browser was closed (by the tester, or it crashed).
    #[serde(rename = "web.exited")]
    WebExited { test_id: String },
}

impl FromHelper {
    pub fn outgoing(&self) -> Outgoing {
        Outgoing::Text(serde_json::to_value(self).expect("serialises"))
    }
}

// ---- the write queue ----

/// Back-pressure (section 9): a delta frame or audio block that would queue behind more than this is dropped.
pub const MAX_PENDING_BYTES: usize = 4 * 1024 * 1024;

#[derive(Debug, PartialEq, Eq)]
pub enum Sent {
    Queued,
    /// Dropped for backlog. `key_frame_needed` when it was a video delta frame of `stream`.
    Dropped { stream: u8, key_frame_needed: bool },
    Closed,
}

/// Queues messages for one connection; a task does the writing, so no producer ever blocks on the pipe.
#[derive(Clone)]
pub struct LinkWriter {
    tx: mpsc::UnboundedSender<Vec<u8>>,
    pending: Arc<AtomicUsize>,
    closed: Arc<AtomicBool>,
}

/// WifiCamWire kinds that may be dropped: 2 H.264 delta, 4 Opus, 5 PCM16. Key frames (1) never.
fn droppable(wire: &[u8]) -> bool {
    matches!(wire.first(), Some(2 | 4 | 5))
}

impl LinkWriter {
    pub fn new<W: AsyncWrite + Unpin + Send + 'static>(mut w: W) -> (LinkWriter, tokio::task::JoinHandle<()>) {
        let (tx, mut rx) = mpsc::unbounded_channel::<Vec<u8>>();
        let pending = Arc::new(AtomicUsize::new(0));
        let closed = Arc::new(AtomicBool::new(false));
        let (p, c) = (pending.clone(), closed.clone());
        let task = tokio::spawn(async move {
            while let Some(bytes) = rx.recv().await {
                if w.write_all(&bytes).await.is_err() || w.flush().await.is_err() {
                    break;
                }
                p.fetch_sub(bytes.len(), Ordering::SeqCst);
            }
            c.store(true, Ordering::SeqCst);
        });
        (LinkWriter { tx, pending, closed }, task)
    }

    pub fn is_closed(&self) -> bool {
        self.closed.load(Ordering::SeqCst)
    }

    pub fn send(&self, message: Outgoing) -> Sent {
        if self.is_closed() {
            return Sent::Closed;
        }
        let frame = match message {
            Outgoing::Text(v) => Frame::Text(v.to_string()),
            Outgoing::Media(stream, wire) => {
                if droppable(&wire) && self.pending.load(Ordering::SeqCst) > MAX_PENDING_BYTES {
                    return Sent::Dropped { stream, key_frame_needed: wire[0] == 2 };
                }
                let mut body = Vec::with_capacity(1 + wire.len());
                body.push(stream);
                body.extend_from_slice(&wire);
                Frame::Binary(body)
            }
        };
        let bytes = encode(&frame);
        if bytes.len() - 4 > MAX_MESSAGE_BYTES {
            return Sent::Dropped { stream: 0, key_frame_needed: false };
        }
        self.pending.fetch_add(bytes.len(), Ordering::SeqCst);
        match self.tx.send(bytes) {
            Ok(()) => Sent::Queued,
            Err(_) => Sent::Closed,
        }
    }
}

// ---- connecting ----

#[cfg(windows)]
pub type Link = tokio::net::windows::named_pipe::NamedPipeClient;
#[cfg(unix)]
pub type Link = tokio::net::UnixStream;

/// Connects to the service's pipe, waiting until there is one. With `service_only`, a pipe whose server is not in
/// session 0 (where Windows services run) is refused: another signed-in user cannot pose as the service.
#[cfg(windows)]
pub async fn connect(pipe: &str, service_only: bool) -> Link {
    use std::os::windows::io::AsRawHandle;
    use std::time::Duration;
    use tokio::net::windows::named_pipe::ClientOptions;
    use windows::Win32::Foundation::{ERROR_PIPE_BUSY, HANDLE};
    use windows::Win32::System::Pipes::GetNamedPipeServerSessionId;

    loop {
        match ClientOptions::new().open(pipe) {
            Ok(client) => {
                let mut session = u32::MAX;
                // SAFETY: a live pipe handle and a valid out pointer.
                let ok = unsafe { GetNamedPipeServerSessionId(HANDLE(client.as_raw_handle() as _), &mut session) }.is_ok();
                if !service_only || (ok && session == 0) {
                    return client;
                }
                eprintln!("ignored a pipe that is not the service's (session {session})");
                tokio::time::sleep(Duration::from_secs(1)).await;
            }
            Err(e) if e.raw_os_error() == Some(ERROR_PIPE_BUSY.0 as i32) => tokio::time::sleep(Duration::from_millis(50)).await,
            Err(_) => tokio::time::sleep(Duration::from_secs(1)).await,
        }
    }
}

/// Development and tests on other systems: a Unix socket.
#[cfg(unix)]
pub async fn connect(path: &str, _service_only: bool) -> Link {
    loop {
        if let Ok(s) = tokio::net::UnixStream::connect(path).await {
            return s;
        }
        tokio::time::sleep(std::time::Duration::from_secs(1)).await;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn framing_is_the_services() {
        assert_eq!(encode(&Frame::Text("ab".into())), vec![0, 0, 0, 3, 1, b'a', b'b']);
        assert_eq!(encode(&Frame::Binary(vec![9])), vec![0, 0, 0, 2, 2, 9]);
        let bytes = [encode(&Frame::Text("hi".into())), encode(&Frame::Binary(vec![1, 2, 3]))].concat();
        let mut r: &[u8] = &bytes;
        assert_eq!(read_frame(&mut r).await.unwrap(), Some(Frame::Text("hi".into())));
        assert_eq!(read_frame(&mut r).await.unwrap(), Some(Frame::Binary(vec![1, 2, 3])));
        assert_eq!(read_frame(&mut r).await.unwrap(), None);
    }

    #[tokio::test]
    async fn refuses_oversize_zero_and_unknown_kind() {
        for bad in [&[0xFF, 0xFF, 0xFF, 0xFF, 1][..], &[0, 0, 0, 0], &[0, 0, 0, 2, 7, 1]] {
            let mut r = bad;
            assert!(read_frame(&mut r).await.is_err());
        }
    }

    fn fixture() -> Value {
        let path = concat!(env!("CARGO_MANIFEST_DIR"), "/../tests/fixtures/helper_ipc.json");
        serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap()
    }

    #[test]
    fn every_service_message_in_the_fixture_round_trips() {
        let f = fixture();
        let items = f["to_helper"].as_array().unwrap();
        assert!(items.len() >= 20);
        for v in items {
            let m: ToHelper = serde_json::from_value(v.clone()).unwrap_or_else(|e| panic!("{v}: {e}"));
            assert_eq!(&serde_json::to_value(&m).unwrap(), v);
        }
    }

    #[test]
    fn every_helper_message_in_the_fixture_round_trips() {
        let f = fixture();
        let items = f["from_helper"].as_array().unwrap();
        assert!(items.len() >= 25);
        for v in items {
            let m: FromHelper = serde_json::from_str(&v.to_string()).unwrap_or_else(|e| panic!("{v}: {e}"));
            assert_eq!(&serde_json::to_value(&m).unwrap(), v);
        }
    }

    #[test]
    fn media_frames_in_the_fixture_are_written_byte_for_byte() {
        let f = fixture();
        let unhex = |s: &str| (0..s.len()).step_by(2).map(|i| u8::from_str_radix(&s[i..i + 2], 16).unwrap()).collect::<Vec<u8>>();
        for m in f["media"].as_array().unwrap() {
            let wire = crate::media::wire::frame(m["kind"].as_u64().unwrap() as u8, m["t_us"].as_u64().unwrap(), &unhex(m["payload_hex"].as_str().unwrap()));
            let mut body = vec![m["stream"].as_u64().unwrap() as u8];
            body.extend_from_slice(&wire);
            assert_eq!(body, unhex(m["hex"].as_str().unwrap()));
        }
    }

    #[tokio::test]
    async fn backlog_drops_deltas_and_audio_but_never_text_or_key_frames() {
        // Nobody reads the other end, so everything queued stays pending.
        let (near, _far) = tokio::io::duplex(64);
        let (w, task) = LinkWriter::new(near);
        let big = |kind: u8| {
            let mut v = vec![0u8; MAX_PENDING_BYTES + 100];
            v[0] = kind;
            v
        };
        assert_eq!(w.send(Outgoing::Media(1, big(1))), Sent::Queued);
        assert_eq!(w.send(Outgoing::Media(1, vec![2, 0])), Sent::Dropped { stream: 1, key_frame_needed: true });
        assert_eq!(w.send(Outgoing::Media(3, vec![4, 0])), Sent::Dropped { stream: 3, key_frame_needed: false });
        assert_eq!(w.send(Outgoing::Media(2, vec![1, 0])), Sent::Queued);
        assert_eq!(w.send(Outgoing::Text(serde_json::json!({"type":"x"}))), Sent::Queued);
        task.abort();
    }

    #[tokio::test]
    async fn a_drained_queue_takes_deltas_again() {
        let (near, mut far) = tokio::io::duplex(64);
        let (w, _task) = LinkWriter::new(near);
        assert_eq!(w.send(Outgoing::Media(1, vec![2, 7])), Sent::Queued);
        assert_eq!(read_frame(&mut far).await.unwrap(), Some(Frame::Binary(vec![1, 2, 7])));
        assert_eq!(w.send(Outgoing::Media(1, vec![2, 8])), Sent::Queued);
    }
}
