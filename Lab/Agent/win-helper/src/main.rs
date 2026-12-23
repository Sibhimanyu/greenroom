//! grlab-helper: the Windows session helper. The service (`grlab.exe`, a Windows service in session 0) starts it in
//! the signed-in user's session; it connects back over a named pipe and speaks PROTOCOL.md section 9, the same
//! contract the macOS Swift helper (`helper/`) speaks. Pure logic (framing, key names, clock, rules) builds and is
//! tested on any OS; everything that touches Windows lives behind `cfg(windows)`.
//!
//! Threads: a tokio runtime owns the pipe and the controller; the UI (overlay window, cards, marks, pointer,
//! calibration) runs its own Win32 message loop; input injection and the low-level input hooks run on their own
//! thread; media capture and encoding run on their own threads. They talk through the channels in each module's
//! `mod.rs` and send everything outward through one `Outbox`.

mod clock;
mod controller;
mod input;
mod ipc;
mod media;
mod system;
mod ui;

/// What any part of the helper sends to the service.
#[derive(Debug)]
pub enum Outgoing {
    /// A section-9 JSON message (`helper.hello`, `capture.state`, `relay`, `stream.text`, ...).
    Text(serde_json::Value),
    /// `stream` byte (1 screen, 2 camera, 3 mic, 5 sound) + one WifiCamWire frame.
    Media(u8, Vec<u8>),
}

pub type Outbox = tokio::sync::mpsc::UnboundedSender<Outgoing>;

pub const HELPER_VERSION: &str = env!("CARGO_PKG_VERSION");

fn main() -> anyhow::Result<()> {
    let args: Vec<String> = std::env::args().collect();
    let pipe = args
        .iter()
        .position(|a| a == "--pipe")
        .and_then(|i| args.get(i + 1).cloned())
        .unwrap_or_else(|| ipc::DEFAULT_PIPE.to_string());
    let rt = tokio::runtime::Runtime::new()?;
    rt.block_on(controller::run(pipe))
}
