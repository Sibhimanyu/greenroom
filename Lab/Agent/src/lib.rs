//! `labagent`: the tester-device agent for Greenroom Lab.
//!
//! The wire contract lives in `PROTOCOL.md` next to this crate. Every module here is either a pure
//! state machine / rule set (tested without I/O) or a thin runtime that drives one.

pub mod admin_auth;
pub mod agent;
pub mod awake;
pub mod care;
pub mod client;
pub mod clock;
pub mod commands;
pub mod control;
pub mod config;
pub mod discovery;
pub mod framing;
pub mod helper_ipc;
pub mod indicator;
pub mod identity;
pub mod lab;
pub mod live;
pub mod media;
pub mod netlock;
#[cfg(target_os = "macos")]
pub mod known_networks;
pub mod network;
/// The Windows network keeper's words (`netsh`). Pure parsing, so it is also tested on macOS.
#[cfg(any(windows, test))]
pub mod netsh;
pub mod pairing;
pub mod power;
pub mod power_mode;
pub mod protocol;
pub mod release_sig;
pub mod reach;
pub mod record;
#[cfg_attr(windows, path = "win/service.rs")]
pub mod service;
pub mod tcc;
pub mod this_mac;
pub mod transport;
pub mod trust;
pub mod update;
pub mod upload;
pub mod usage;
pub mod web;
pub mod who;
#[cfg(windows)]
pub mod win;
