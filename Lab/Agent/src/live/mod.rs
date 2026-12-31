//! Live web sessions (`PROTOCOL-live.md`): the laptop's half. The rules are pure and tested here;
//! `engine` is the WebRTC connections (str0m, no I/O of its own); `agent_live.rs` drives both.

pub mod media;
pub mod permit;
pub mod rate;
pub mod rules;
pub mod takes;
#[cfg(any(target_os = "macos", windows))]
pub mod engine;

/// The one UDP port every browser connects to (`grlab install` opens it on Windows).
pub const PORT: u16 = 8771;
/// Connections at once on one laptop (the contract allows 64). Four crew with two tabs is eight.
pub const MAX_PEERS: usize = 16;
/// Connections at once from one person.
pub const MAX_PEERS_PER_PERSON: usize = 3;
