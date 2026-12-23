//! Input (owner: helper-ui). inject.rs: `control.click|move|scroll|key` through SendInput, only between
//! `control.start` and `control.end`. keys.rs: the platform-neutral key names of PROTOCOL.md 6.7 -> virtual keys;
//! `command` maps to Ctrl so a Mac host's shortcuts do the same thing. log.rs: WH_MOUSE_LL / WH_KEYBOARD_LL hooks ->
//! `input.event` (typing logs only that a key was pressed, never which).

#[derive(Debug)]
pub enum InputCmd {
    ControlStart { control_id: String },
    ControlEnd { control_id: String },
    /// `control.click|move|scroll|key`.
    Host(serde_json::Value),
    /// Start/stop the input log for a session (clock origin from `capture.start`).
    LogStart { agent_clock_us: i64 },
    LogStop,
}

// STUB: helper-ui replaces this
pub struct InputHandle {
    pub tx: std::sync::mpsc::Sender<InputCmd>,
}

// STUB: helper-ui replaces this
pub fn spawn(_outbox: crate::Outbox) -> InputHandle {
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::spawn(move || rx.into_iter().for_each(drop));
    InputHandle { tx }
}
