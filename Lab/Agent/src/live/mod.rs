//! Live web sessions (`PROTOCOL-live.md`): the laptop's half. The rules are pure and tested here;
//! `engine` is the WebRTC connections (str0m, no I/O of its own); `agent_live.rs` drives both.

pub mod decide;
pub mod heat;
pub mod media;
pub mod permit;
pub mod rate;
pub mod rules;
pub mod say;
pub mod takes;
pub mod talk;
#[cfg(any(target_os = "macos", windows))]
pub mod engine;

/// The one UDP port every browser connects to (`grlab install` opens it on Windows).
pub const PORT: u16 = 8771;
/// Connections at once on one laptop (the contract allows 64). Four crew with two tabs is eight.
pub const MAX_PEERS: usize = 16;
/// Connections at once from one person.
pub const MAX_PEERS_PER_PERSON: usize = 3;

/// A test's bad network, applied to the browsers' datagrams inside the agent: the machine's own network is never
/// touched. All off unless a test says so.
#[derive(Debug, Default)]
pub struct Faults {
    /// Datagrams dropped, in a thousand, each way.
    pub loss_permille: std::sync::atomic::AtomicU32,
    /// Held this long, each way.
    pub delay_ms: std::sync::atomic::AtomicU32,
}

impl Faults {
    /// `None`: dropped. Else how long to hold it.
    pub fn pass(&self) -> Option<std::time::Duration> {
        use std::sync::atomic::Ordering::Relaxed;
        let loss = self.loss_permille.load(Relaxed);
        if loss > 0 && rand::random::<u32>() % 1000 < loss {
            return None;
        }
        Some(std::time::Duration::from_millis(self.delay_ms.load(Relaxed).into()))
    }
}
