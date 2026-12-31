//! Everything the helper draws (owner: helper-ui). One topmost, click-through, layered window on the captured (primary)
//! display, excluded from capture with `SetWindowDisplayAffinity(WDA_EXCLUDEFROMCAPTURE)`, on its own thread.
//! state.rs (what is on screen, pure), cards.rs (pairing, identify, setup and calibration cards), marks.rs (mark.*),
//! pointer.rs (pointer.*), calibration.rs (gaze.calibrate dots; replies gaze.calibrated / gaze.skipped via Outbox), indicator.rs
//! and tray.rs (the notification-area icon),
//! render.rs (draws a frame into a bitmap, on any OS), link.rs (what the input thread shares with this one),
//! overlay.rs (the Windows window).

pub mod calibration;
pub mod cards;
pub mod indicator;
pub mod link;
pub mod marks;
#[cfg(windows)]
mod overlay;
pub mod pointer;
pub mod render;
pub mod state;
#[cfg(windows)]
pub mod tray;

#[derive(Debug)]
pub enum UiCmd {
    PairingShow { code: String, host_name: String, expires_at: i64 },
    PairingUpdate { state: String, tries_left: Option<u32> },
    PairingHide,
    Identify { device_name: String, tester_label: Option<String> },
    DeviceState { name: String, paired: bool },
    /// The notification-area icon (CR35); `None` takes it away.
    Indicator(Option<indicator::Indicator>),
    SetupShow,
    /// A forwarded host message for the overlay: `mark.*`, `pointer.*`, `gaze.calibrate`.
    Host(serde_json::Value),
    /// Ends the overlay thread (the controller never needs it: the process ends instead).
    #[allow(dead_code)]
    Quit,
}

pub struct UiHandle {
    pub tx: std::sync::mpsc::Sender<UiCmd>,
}

/// Starts the overlay thread. The window itself is made the first time there is something to draw.
pub fn spawn(out: crate::Outbox) -> UiHandle {
    let (tx, rx) = std::sync::mpsc::channel();
    #[cfg(windows)]
    overlay::start(rx, out);
    #[cfg(not(windows))]
    std::thread::spawn(move || {
        // No screen to draw on off Windows: the messages still run, so the helper builds and behaves on any OS.
        let mut state = state::UiState::default();
        let started = std::time::Instant::now();
        while let Ok(cmd) = rx.recv() {
            if matches!(cmd, UiCmd::Quit) {
                break;
            }
            for message in state.handle(cmd, &state::Env::at(started.elapsed().as_secs_f64())) {
                let _ = out.send(crate::Outgoing::Text(message));
            }
        }
    });
    UiHandle { tx }
}

/// A section-9 `relay` wrapper.
pub(crate) fn relay(message: serde_json::Value) -> serde_json::Value {
    serde_json::json!({ "type": "relay", "message": message })
}
