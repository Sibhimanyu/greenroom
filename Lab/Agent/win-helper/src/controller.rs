//! The helper's brain (section 9): reads service messages, hands them to media / ui / input / system, and writes what
//! they put in the Outbox to the pipe.
//!
//! Who answers what: media sends `capture.state` for screen, camera, mic, sound and speaker plus `stream.text`; input
//! answers `control.started` / `control.denied`, sends `input.event` and reports `capture.state` device `input`; ui
//! answers `gaze.*`; system sends `device.levels`, `helper.controls`, `device.info`, `command.result` and
//! `test.progress` (it is also handed `service.hello`, `capture.stop` and `host.gone`, to send its levels and
//! controls on every connection and to let go of keep-awake); web sends `web.launched|failed|exited` and
//! activity sends `activity.event`.

use std::sync::mpsc::Sender;
use std::time::Duration;

use serde_json::{json, Value};
use tokio::io::{AsyncRead, AsyncWrite};
use tokio::sync::mpsc::{unbounded_channel, UnboundedReceiver};

use crate::activity::{self, Activity};
use crate::clock::{self, AgentClockMap};
use crate::input::InputCmd;
use crate::ipc::{self, Capabilities, Frame, FromHelper, LinkWriter, Permissions, Sent, ToHelper, IPC_VERSION};
use crate::media::{self, rules, Device, MediaCmd, MediaHandle, StartCapture};
use crate::ui::indicator::Indicator;
use crate::ui::UiCmd;
use crate::web::{self, WebCmd};
use crate::{Outbox, Outgoing, HELPER_VERSION};

const PERMISSION_POLL: Duration = Duration::from_secs(2);

/// What the controller asks of this PC.
pub struct Host {
    pub display: (u32, u32),
    /// The Windows session id (the service only logs it).
    pub uid: u32,
    pub permissions: fn() -> Permissions,
}

pub struct Controller {
    pub outbox: Outbox,
    pub media: MediaHandle,
    pub ui: Sender<UiCmd>,
    pub input: Sender<InputCmd>,
    pub system: Sender<Value>,
    pub web: Sender<WebCmd>,
    pub activity: Activity,
    pub host: Host,
    /// Some(preview) while capturing.
    session: Option<bool>,
    control: Option<String>,
    permissions: Option<Permissions>,
}

impl Controller {
    #[allow(clippy::too_many_arguments)]
    pub fn new(outbox: Outbox, media: MediaHandle, ui: Sender<UiCmd>, input: Sender<InputCmd>, system: Sender<Value>, web: Sender<WebCmd>, activity: Activity, host: Host) -> Controller {
        Controller { outbox, media, ui, input, system, web, activity, host, session: None, control: None, permissions: None }
    }

    fn send(&self, message: FromHelper) {
        let _ = self.outbox.send(message.outgoing());
    }

    pub fn frame(&mut self, frame: Frame) {
        match frame {
            Frame::Text(text) => match serde_json::from_str::<ToHelper>(&text) {
                Ok(m) => self.message(m),
                Err(e) => eprintln!("ignored a service message that did not parse: {e}"),
            },
            Frame::Binary(body) => {
                if let Some((&4, frame)) = body.split_first() {
                    self.media.send(MediaCmd::TalkFrame(frame.to_vec()));
                }
            }
        }
    }

    fn message(&mut self, message: ToHelper) {
        match message {
            ToHelper::ServiceHello { v } => {
                let (display_width, display_height) = self.host.display;
                self.send(FromHelper::HelperHello {
                    v: IPC_VERSION,
                    helper_version: HELPER_VERSION.into(),
                    uid: self.host.uid,
                    capabilities: Capabilities { screen: true, camera: true, mic: true, speaker: true, overlay: true, input_log: true, input_inject: true },
                    display_width,
                    display_height,
                });
                self.permissions = None;
                self.check_permissions();
                let _ = self.system.send(json!({"type": "service.hello", "v": v}));
            }
            ToHelper::CaptureStart { screen, camera, mic, fps, max_dimension, agent_clock_us, preview, sound, .. } => {
                // `resume_after_user_stop` has no meaning here: Windows has no "Stop Sharing" button.
                self.end_session(false);
                self.session = Some(preview);
                let map = AgentClockMap::anchored_now(agent_clock_us);
                self.media.send(MediaCmd::Start(StartCapture {
                    screen,
                    camera: camera && !preview,
                    mic: mic && !preview,
                    sound: sound && !preview,
                    fps: if preview { rules::preview_fps(fps) } else { rules::clamped_fps(fps) },
                    max_dimension: if preview { Some(rules::preview_dimension(max_dimension)) } else { max_dimension },
                    clock: map,
                }));
                if !preview {
                    clock::set_session(Some(map));
                    self.activity.start();
                    let _ = self.input.send(InputCmd::LogStart { agent_clock_us: map.agent_micros(clock::now_seconds()) as i64 });
                }
            }
            ToHelper::CaptureStop {} => {
                self.end_session(true);
                // A website test ends with its session.
                let _ = self.web.send(WebCmd::QuitAll);
                let _ = self.system.send(json!({"type": "capture.stop"}));
            }
            ToHelper::Keyframe { stream } => {
                if let Some(device) = Device::from_name(&stream) {
                    self.media.send(MediaCmd::Keyframe(device));
                }
            }
            ToHelper::Bitrate { stream, bps } => {
                if let Some(device) = Device::from_name(&stream) {
                    self.media.send(MediaCmd::Bitrate(device, bps));
                }
            }
            ToHelper::Forward { message } => self.forward(message),
            ToHelper::PairingShow { code, host_name, expires_at } => {
                let _ = self.ui.send(UiCmd::PairingShow { code, host_name, expires_at: i64::try_from(expires_at).unwrap_or(i64::MAX) });
            }
            ToHelper::PairingHide {} => {
                let _ = self.ui.send(UiCmd::PairingHide);
            }
            ToHelper::PairingUpdate { state, tries_left } => {
                let _ = self.ui.send(UiCmd::PairingUpdate { state, tries_left });
            }
            ToHelper::Indicator { state, streams, unrecorded } => {
                let _ = self.ui.send(UiCmd::Indicator(Indicator::from_message(&state, streams, unrecorded)));
            }
            ToHelper::Identify { device_name, tester_label } => {
                let tester_label = Some(tester_label).filter(|l| !l.is_empty());
                let _ = self.ui.send(UiCmd::Identify { device_name, tester_label });
            }
            ToHelper::DeviceState { name, paired } => {
                let _ = self.ui.send(UiCmd::DeviceState { name, paired });
            }
            ToHelper::SetupShow {} => {
                // Never during a session.
                if self.session != Some(false) {
                    let _ = self.ui.send(UiCmd::SetupShow);
                }
            }
            ToHelper::PermissionResetDone { .. } => {}
            ToHelper::WebLaunch { test_id } => {
                let _ = self.web.send(WebCmd::Launch { test_id });
            }
            ToHelper::WebQuit { test_id } => {
                let _ = self.web.send(WebCmd::Quit { test_id });
            }
            ToHelper::Awake { on } => {
                let _ = self.system.send(json!({"type": "awake", "on": on}));
            }
            ToHelper::HostGone {} => {
                let _ = self.system.send(json!({"type": "host.gone"}));
            }
        }
    }

    fn forward(&mut self, message: Value) {
        let kind = message["type"].as_str().unwrap_or_default().to_string();
        // In a preview the PC is only looked at (and may be talked to). Levels and commands need no session.
        if self.session == Some(true) && !matches!(kind.as_str(), "talk.on" | "talk.off" | "control.end" | "device.set_volume" | "device.set_brightness" | "device.set_bluetooth" | "command") {
            return;
        }
        match kind.as_str() {
            "command" | "device.set_volume" | "device.set_brightness" | "device.set_bluetooth" => {
                let _ = self.system.send(message);
            }
            "talk.on" => self.media.send(MediaCmd::TalkOn),
            "talk.off" => self.media.send(MediaCmd::TalkOff),
            "control.start" => {
                let control_id = message["control_id"].as_str().unwrap_or_default().to_string();
                self.control = Some(control_id.clone());
                let _ = self.input.send(InputCmd::ControlStart { control_id });
            }
            "control.end" => {
                // Without an id it ends whatever is running.
                let id = message["control_id"].as_str().map(str::to_string).or_else(|| self.control.clone()).unwrap_or_default();
                if self.control.as_deref() == Some(id.as_str()) {
                    self.control = None;
                }
                let _ = self.input.send(InputCmd::ControlEnd { control_id: id });
            }
            "control.click" | "control.move" | "control.scroll" | "control.key" => {
                // Input outside a start...end pair is ignored.
                if self.control.is_some() {
                    let _ = self.input.send(InputCmd::Host(message));
                }
            }
            "gaze.calibrate" => {
                if self.session == Some(false) {
                    let _ = self.ui.send(UiCmd::Host(message));
                }
            }
            k if k.starts_with("mark.") || k.starts_with("pointer.") => {
                let _ = self.ui.send(UiCmd::Host(message));
            }
            _ => {}
        }
    }

    fn end_session(&mut self, announce: bool) {
        self.media.send(MediaCmd::Stop { announce });
        if let Some(control_id) = self.control.take() {
            let _ = self.input.send(InputCmd::ControlEnd { control_id });
        }
        let Some(preview) = self.session.take() else { return };
        clock::set_session(None);
        if !preview {
            self.activity.stop();
            let _ = self.input.send(InputCmd::LogStop);
            let _ = self.ui.send(UiCmd::Host(json!({"type": "mark.clear"})));
            let _ = self.ui.send(UiCmd::Host(json!({"type": "pointer.hide"})));
        }
    }

    /// Sends `helper.permissions` after `helper.hello` and on every change, and starts what was refused.
    pub fn check_permissions(&mut self) {
        let now = (self.host.permissions)();
        if self.permissions.replace(now) != Some(now) {
            self.send(FromHelper::Permissions(now));
            self.media.send(MediaCmd::Allowed { camera: now.camera, mic: now.mic });
        }
    }

    /// The pipe closed: nobody is listening, so nothing keeps running.
    pub fn link_closed(&mut self) {
        self.end_session(false);
        let _ = self.web.send(WebCmd::QuitAll);
        let _ = self.ui.send(UiCmd::PairingHide);
        let _ = self.system.send(json!({"type": "awake", "on": false}));
        // Nothing is true any more once the agent is gone.
        let _ = self.ui.send(UiCmd::Indicator(None));
        self.permissions = None;
    }

    /// One connection, until it ends.
    pub async fn serve<S>(&mut self, stream: S, outbox: &mut UnboundedReceiver<Outgoing>)
    where
        S: AsyncRead + AsyncWrite + Send + 'static,
    {
        // Whatever was queued while nobody listened is stale.
        while outbox.try_recv().is_ok() {}
        let (mut reader, writer) = tokio::io::split(stream);
        let (link, writing) = LinkWriter::new(writer);
        // Reading has its own task: a half-read message must survive the other branches of the loop.
        let (frames_tx, mut frames) = unbounded_channel();
        let reading = tokio::spawn(async move {
            while let Ok(Some(frame)) = ipc::read_frame(&mut reader).await {
                if frames_tx.send(frame).is_err() {
                    break;
                }
            }
        });
        let mut poll = tokio::time::interval(PERMISSION_POLL);
        loop {
            tokio::select! {
                frame = frames.recv() => match frame {
                    Some(f) => self.frame(f),
                    None => break,
                },
                Some(message) = outbox.recv() => match link.send(message) {
                    Sent::Queued => {}
                    Sent::Dropped { stream, key_frame_needed } => {
                        if let (true, Some(device)) = (key_frame_needed, Device::from_tag(stream)) {
                            self.media.send(MediaCmd::Keyframe(device));
                        }
                    }
                    Sent::Closed => break,
                },
                _ = poll.tick() => {
                    if link.is_closed() {
                        break;
                    }
                    if self.permissions.is_some() {
                        self.check_permissions();
                    }
                }
            }
        }
        reading.abort();
        writing.abort();
        self.link_closed();
    }
}

#[cfg(windows)]
fn host() -> Host {
    use windows::Win32::System::RemoteDesktop::ProcessIdToSessionId;
    let mut session = 0;
    // SAFETY: a valid out pointer.
    let _ = unsafe { ProcessIdToSessionId(std::process::id(), &mut session) };
    Host { display: media::win::display_size(), uid: session, permissions: windows_permissions }
}

/// Screen and input need nothing on Windows; camera and microphone follow the privacy switches.
#[cfg(windows)]
fn windows_permissions() -> Permissions {
    use media::win::{privacy_allowed, Privacy};
    Permissions { screen: true, camera: privacy_allowed(Privacy::Camera), mic: privacy_allowed(Privacy::Microphone), accessibility: true, input: true }
}

#[cfg(not(windows))]
fn host() -> Host {
    Host { display: (0, 0), uid: 0, permissions: || Permissions { screen: false, camera: false, mic: false, accessibility: false, input: false } }
}

/// Connects to the service and serves it, again and again.
pub async fn run(pipe: String) -> anyhow::Result<()> {
    let (outbox, mut queued) = unbounded_channel();
    let media = media::spawn(outbox.clone(), media::real_backend());
    let ui = crate::ui::spawn(outbox.clone());
    let activity = activity::spawn(outbox.clone(), activity::real_screen());
    #[cfg(windows)]
    activity::windows::watch_foreground(activity.clone());
    let input = crate::input::spawn(outbox.clone(), activity.clone());
    let system = crate::system::spawn(outbox.clone());
    let web = web::spawn(outbox.clone(), web::real_launcher());
    let mut controller = Controller::new(outbox, media, ui.tx.clone(), input.tx.clone(), system.tx.clone(), web, activity, host());
    loop {
        // Only the service (session 0) may answer on the service's own pipe name.
        let link = ipc::connect(&pipe, pipe == ipc::DEFAULT_PIPE).await;
        controller.serve(link, &mut queued).await;
        tokio::time::sleep(Duration::from_secs(1)).await;
    }
}
