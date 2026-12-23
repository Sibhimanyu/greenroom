//! Everything the helper draws (owner: helper-ui). One topmost, click-through, layered window per display, excluded
//! from capture with `SetWindowDisplayAffinity(WDA_EXCLUDEFROMCAPTURE)`; it runs its own Win32 message loop thread.
//! overlay.rs (the window), cards.rs (pairing, identify, setup and permission cards), marks.rs (mark.*),
//! pointer.rs (pointer.*), calibration.rs (gaze.calibrate dots; replies gaze.calibrated / gaze.skipped via Outbox).

#[derive(Debug)]
pub enum UiCmd {
    PairingShow { code: String, host_name: String, expires_at: i64 },
    PairingUpdate { state: String, tries_left: Option<u32> },
    PairingHide,
    Identify { device_name: String, tester_label: Option<String> },
    DeviceState { name: String, paired: bool },
    SetupShow,
    /// A forwarded host message for the overlay: `mark.*`, `pointer.*`, `gaze.calibrate`.
    Host(serde_json::Value),
    Quit,
}
