//! The recording (`record/`) in the running agent: it holds the capture, so a take goes on without a host. A child of
//! `agent.rs`. Only the admin socket asks for it; nothing from the network does.

use std::time::{SystemTime, UNIX_EPOCH};

use super::*;
use crate::record::{Command, HelperTool, MediaTool, Options, Recorder, Source, StartRequest, Want};

/// The capture a recording asks for when no host session is running.
const FPS: u32 = 30;
const MAX_SIDE: u32 = 1920;

pub(super) fn recorder(cfg: &AgentConfig, clock: MonotonicClock) -> Arc<Recorder> {
    let root = cfg.state.recordings_dir();
    #[cfg(windows)]
    let beside = root != cfg.state.root.join("recordings");
    let mut options = Options::new(root, Arc::new(move || clock.now_us()));
    // The service's folder is in ProgramData, where everyone may read unless it says otherwise.
    #[cfg(windows)]
    if beside {
        options.prepare_root = |path| {
            std::fs::create_dir_all(path)?;
            crate::win::own_by_admins(path)?;
            crate::win::protect_dir(path)
        };
    }
    options.tool = cfg.record_tool.clone().map(|p| Arc::new(HelperTool::new(p)) as Arc<dyn MediaTool>);
    options.faults = cfg.record_faults.clone();
    let faults = cfg.record_faults.clone();
    let real = options.free_bytes.clone();
    // A test says how much disk there is.
    options.free_bytes = Arc::new(move |p| match faults.free_bytes.load(Ordering::SeqCst) {
        0 => real(p),
        stub => Some(stub),
    });
    Recorder::new(options)
}

/// The session that holds the capture while a take runs and no host's does.
pub(super) fn own_session(want: Want) -> Session {
    let streams = [(want.screen, StreamKind::Screen), (want.camera, StreamKind::Camera), (want.mic, StreamKind::Mic), (want.sound, StreamKind::Sound)];
    Session { id: "recording".into(), host_fp: String::new(), streams: streams.iter().filter(|s| s.0).map(|s| s.1).collect(), preview: false, conn: 0, local: true, host_records: None, _awake: None }
}

/// Whether a host asking for these gets everything that is being recorded.
pub(super) fn covers(want: Want, screen: bool, camera: bool, mic: bool, sound: bool) -> bool {
    (screen || !want.screen) && (camera || !want.camera) && (mic || !want.mic) && (sound || !want.sound)
}

impl Shared {
    pub(super) fn start_own_capture(&self, session: &Session) {
        let has = |k| session.streams.contains(&k);
        self.send_to_helper(&self.start_capture_message(&session.id, has(StreamKind::Screen), has(StreamKind::Camera), has(StreamKind::Mic), Some(FPS), Some(MAX_SIDE), false, has(StreamKind::Sound)));
    }

    /// After a take stops: the capture goes too, unless a host's session is using it.
    pub(super) fn release_capture(&self) {
        let own = self.session.lock().unwrap().as_ref().filter(|s| s.local).map(|s| s.id.clone());
        // A web session keeps watching its own capture; one a recording started is ended, and it starts its own.
        let watched = self.live_on.load(Ordering::SeqCst) && own.as_deref() == Some("live");
        if own.is_some() && !watched && !self.recorder.is_recording() {
            self.stop_session();
            if self.control.lock().unwrap().is_none() && !self.live_on.load(Ordering::SeqCst) {
                self.send_to_helper(&ToHelper::HostGone {});
            }
        }
    }

    fn start_recording(&self, mut request: StartRequest) -> Result<(), String> {
        const BUSY: &str = "This computer is being updated, restarted or reset.";
        let claimed = || self.updating.load(Ordering::SeqCst) || self.caring.load(Ordering::SeqCst);
        if !self.helper_connected() {
            return Err("The session helper is not running on this computer.".into());
        }
        if self.preview_session() {
            self.end_session(EndReason::Replaced);
        }
        let host = self.session.lock().unwrap().clone();
        if let Some(s) = host.as_ref().filter(|s| !s.local) {
            let has = |k| s.streams.contains(&k);
            let w = &mut request.want;
            *w = Want { screen: w.screen && has(StreamKind::Screen), camera: w.camera && has(StreamKind::Camera), mic: w.mic && has(StreamKind::Mic), sound: w.sound && has(StreamKind::Sound) };
            if !w.any() {
                return Err("The running session captures none of that.".into());
            }
        }
        if claimed() {
            return Err(BUSY.into());
        }
        let input_on = self.permissions().is_none_or(|p| p.input);
        self.recorder.start(&request, &self.device_name(), &self.device_id(), SystemTime::now().duration_since(UNIX_EPOCH).map_or(0, |d| d.as_millis() as u64), input_on)?;
        // A lab's request or an update may have been taken meanwhile: each looks for a recording under this lock.
        let mut session = self.session.lock().unwrap();
        if claimed() {
            drop(session);
            let _ = self.recorder.stop();
            return Err(BUSY.into());
        }
        match session.as_ref() {
            Some(_) => {
                drop(session);
                // Joining a capture already under way: its sizes are known, and it needs a fresh picture.
                let latest = self.last_text.lock().unwrap().clone();
                for (stream, text) in latest {
                    self.recorder.config(stream, &text);
                    if !stream.is_audio() {
                        self.send_to_helper(&ToHelper::Keyframe { stream });
                    }
                }
            }
            None => {
                let own = own_session(request.want);
                *session = Some(own.clone());
                drop(session);
                self.start_own_capture(&own);
            }
        }
        Ok(())
    }

    /// Everything that can be asked of the recording. Blocks on the disk: call it off the runtime.
    pub(super) fn record(&self, command: Command) -> Result<serde_json::Value, String> {
        if self.this_mac() {
            return Err("This Mac records through Greenroom Lab itself.".into());
        }
        match command {
            Command::Start(request) => self.start_recording(request)?,
            Command::Pause => self.recorder.pause()?,
            Command::Resume => {
                for stream in self.recorder.resume()? {
                    self.send_to_helper(&ToHelper::Keyframe { stream });
                }
            }
            Command::Stop => {
                self.recorder.stop()?;
                self.release_capture();
            }
            Command::State => {}
            Command::List => return Ok(self.recorder.list()),
            Command::Delete { session, take } => self.recorder.delete(&session, take)?,
            Command::Finish => return Ok(serde_json::Value::from(self.recorder.finish_pending())),
        }
        Ok(self.recorder.state())
    }

    /// One media frame from the helper, for the recording. Never waits for the disk.
    pub(super) fn record_frame(&self, stream: MediaStream, frame: &Arc<Vec<u8>>) {
        if let Some(stream) = self.recorder.frame(stream, frame) {
            self.send_to_helper(&ToHelper::Keyframe { stream });
        }
    }

    pub(super) fn record_capture_state(&self, device: &str, running: bool, code: Option<&str>) {
        if ![Source::Screen, Source::Camera, Source::Mic, Source::Sound].iter().any(|s| s.name() == device) {
            return;
        }
        if !running {
            self.recorder.note("capture.stopped", serde_json::json!({"source": device, "detail": code}));
        } else if code == Some("resumed") {
            self.recorder.note("capture.resumed", serde_json::json!({"source": device}));
        }
    }
}

#[cfg(all(test, unix))]
mod tests {
    use super::*;

    async fn recording_agent() -> (tempfile::TempDir, RunningAgent, helper_ipc::LocalStream) {
        let dir = tempfile::tempdir().unwrap();
        let mut cfg = AgentConfig::loopback(crate::config::StateDir::new(dir.path()));
        // A stand-in: it only remembers what it was asked to run.
        cfg.power = Some(PowerRunner::new(crate::commands::RecordingRunner::default()));
        let socket = cfg.helper_socket.clone();
        let agent = start(cfg).await.unwrap();
        let helper = helper_ipc::connect(&socket).await.unwrap();
        for _ in 0..200 {
            if agent.shared.helper_connected() {
                break;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        (dir, agent, helper)
    }

    #[tokio::test]
    async fn a_hosts_power_commands_and_an_install_are_refused_while_recording() {
        let (dir, agent, _helper) = recording_agent().await;
        let shared = agent.shared.clone();
        let admin = crate::config::StateDir::new(dir.path()).admin_socket();
        let ask = |name: &str| {
            let request: CommandRequest = serde_json::from_value(serde_json::json!({"request_id": "r1", "name": name, "confirm": format!("confirm-{name}")})).unwrap();
            run_command(&shared, request)
        };
        let refused = |out: &[Message]| matches!(out, [Message::CommandResult(o)] if o.code.as_deref() == Some("busy") && !o.ok);
        assert!(refuse_while_recording(&admin).await.is_ok());
        shared.record(Command::Start(StartRequest { session: "s".into(), take: 1, name: None, want: Want::default() })).unwrap();
        for name in ["power.sleep", "power.restart", "power.log_out", "power.shutdown"] {
            assert!(refused(&ask(name)), "{name}");
        }
        assert!(refuse_while_recording(&admin).await.unwrap_err().contains("Stop the recording first"));
        shared.record(Command::Stop).unwrap();
        // Not refused for the recording any more, and the confirmation was not used up by the refusal.
        assert!(!refused(&ask("power.restart")));
        assert!(refuse_while_recording(&admin).await.is_ok());
        assert!(refuse_while_recording(&dir.path().join("nothing.sock")).await.is_ok());
        agent.shutdown().await;
    }

    /// Restart, sleep, lock, update and reset from the lab all go through `claim`.
    #[tokio::test]
    async fn the_lab_is_refused_while_recording_and_not_after() {
        let dir = tempfile::tempdir().unwrap();
        let cfg = AgentConfig::loopback(crate::config::StateDir::new(dir.path()));
        let socket = cfg.helper_socket.clone();
        let agent = start(cfg).await.unwrap();
        // Something on the helper's socket is enough for Start.
        let _helper = helper_ipc::connect(&socket).await.unwrap();
        for _ in 0..200 {
            if agent.shared.helper_connected() {
                break;
            }
            tokio::time::sleep(Duration::from_millis(10)).await;
        }
        let shared = agent.shared.clone();
        let start_take = Command::Start(StartRequest { session: "s".into(), take: 1, name: None, want: Want::default() });
        shared.record(start_take).unwrap();
        assert!(care_run::claim(&shared, false).is_none());
        assert!(care_run::claim(&shared, true).is_none());
        assert!(shared.session_id().is_none(), "no host is told of a session");
        shared.record(Command::Stop).unwrap();
        assert!(care_run::claim(&shared, false).is_some());
        // And a lab's request under way refuses a recording.
        let claim = care_run::claim(&shared, false);
        let again = Command::Start(StartRequest { session: "s".into(), take: 2, name: None, want: Want::default() });
        assert!(shared.record(again.clone()).is_err());
        drop(claim);
        shared.record(again).unwrap();
        shared.record(Command::Stop).unwrap();
        agent.shutdown().await;
    }

    #[tokio::test]
    async fn a_helper_that_connects_during_a_take_is_told_what_to_show() {
        let (dir, agent, mut helper) = recording_agent().await;
        let admin = crate::config::StateDir::new(dir.path()).admin_socket();
        let start = serde_json::json!({"cmd": "record.start", "take": 1});
        // A fake disk this full refuses; give it room.
        agent.shared.cfg.record_faults.free_bytes.store(u64::MAX, Ordering::SeqCst);
        let reply = admin_ask(&admin, start).await.unwrap();
        assert!(reply.ok, "{:?}", reply.error);
        async fn next_indicator(helper: &mut helper_ipc::LocalStream) -> String {
            let read = async {
                loop {
                    if let Some(Frame::Text(t)) = read_frame(helper).await.unwrap() {
                        if t.contains(r#""type":"indicator""#) {
                            return t;
                        }
                    }
                }
            };
            tokio::time::timeout(Duration::from_secs(10), read).await.expect("an indicator")
        }
        assert_eq!(next_indicator(&mut helper).await, r#"{"type":"indicator","state":"recording"}"#);
        let mut again = helper_ipc::connect(&agent.shared.cfg.helper_socket).await.unwrap();
        assert_eq!(next_indicator(&mut again).await, r#"{"type":"indicator","state":"recording"}"#);
        assert!(admin_ask(&admin, serde_json::json!({"cmd": "record.stop"})).await.unwrap().ok);
        assert_eq!(next_indicator(&mut again).await, r#"{"type":"indicator","state":"none"}"#);
        agent.shutdown().await;
    }
}
