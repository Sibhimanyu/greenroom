//! `labagent`: the tester-device agent for Greenroom Lab.
//!
//! The wire contract lives in `PROTOCOL.md` next to this crate. Every module here is either a pure
//! state machine / rule set (tested without I/O) or a thin runtime that drives one.

pub mod agent;
pub mod client;
pub mod clock;
pub mod commands;
pub mod control;
pub mod config;
pub mod discovery;
pub mod framing;
pub mod helper_ipc;
pub mod identity;
pub mod media;
pub mod network;
pub mod pairing;
pub mod protocol;
pub mod service;
pub mod transport;
pub mod trust;
pub mod update;
