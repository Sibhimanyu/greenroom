//! The PC itself (owner: helper-ui). levels.rs: volume (IAudioEndpointVolume) and brightness (WMI
//! WmiMonitorBrightness; desktops without it say so) + `device.levels` once a second on change. info.rs:
//! `device.info` (model, CPU name, memory, Windows version, disk, battery). commands.rs: section 6.14 commands that
//! make sense on Windows (lock, sleep, restart, apps.list/quit, prepare/after test); others answer unsupported.

// STUB: helper-ui replaces this
pub struct SystemHandle {
    pub tx: std::sync::mpsc::Sender<serde_json::Value>,
}

// STUB: helper-ui replaces this
pub fn spawn(_outbox: crate::Outbox) -> SystemHandle {
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::spawn(move || rx.into_iter().for_each(drop));
    SystemHandle { tx }
}
