//! grlab-helper: the Windows session helper. The service (`grlab.exe`, a Windows service in session 0) starts it in
//! the signed-in user's session; it connects back over a named pipe and speaks PROTOCOL.md section 9, the same
//! contract the macOS Swift helper (`helper/`) speaks. Pure logic (framing, key names, clock, rules) builds and is
//! tested on any OS; everything that touches Windows lives behind `cfg(windows)`.
//!
//! Threads: a tokio runtime owns the pipe and the controller; the UI (overlay window, cards, marks, pointer,
//! calibration) runs its own Win32 message loop; input injection and the low-level input hooks run on their own
//! thread; the test browser (`web`) and what was clicked (`activity`, UI Automation) have their own; media capture and encoding run on their own threads. They talk through the channels in each module's
//! `mod.rs` and send everything outward through one `Outbox`.
//!
//!     grlab-helper [--pipe NAME]     serve the service
//!     grlab-helper --selftest        synthetic devices and a fake service in-process, prints SELFTEST lines
//!     grlab-helper --version

mod activity;
mod clock;
mod controller;
#[cfg(windows)]
mod fileinfo;
mod input;
mod ipc;
mod media;
mod selftest;
mod system;
mod ui;
mod web;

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

pub fn selftest_line(value: serde_json::Value) {
    println!("SELFTEST {value}");
}

/// Display sizes, pointer positions and window coordinates are all in real pixels.
#[cfg(windows)]
fn dpi_aware() {
    use windows::Win32::UI::HiDpi::{SetProcessDpiAwarenessContext, DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2};
    // SAFETY: called before any window exists.
    let _ = unsafe { SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2) };
}

fn main() -> anyhow::Result<()> {
    let args: Vec<String> = std::env::args().collect();
    if args.iter().any(|a| a == "--version") {
        println!("grlab-helper {HELPER_VERSION} ipc {}", ipc::IPC_VERSION);
        return Ok(());
    }
    #[cfg(windows)]
    dpi_aware();
    let rt = tokio::runtime::Runtime::new()?;
    if args.iter().any(|a| a == "--selftest") {
        let result = rt.block_on(selftest::run());
        selftest_line(serde_json::json!({"event": "done", "ok": result.is_ok()}));
        return result;
    }
    let pipe = args
        .iter()
        .position(|a| a == "--pipe")
        .and_then(|i| args.get(i + 1).cloned())
        .unwrap_or_else(|| ipc::DEFAULT_PIPE.to_string());
    rt.block_on(controller::run(pipe))
}

#[cfg(test)]
mod tests {
    #[tokio::test(flavor = "multi_thread")]
    async fn selftest_passes() {
        crate::selftest::run().await.unwrap();
    }
}
