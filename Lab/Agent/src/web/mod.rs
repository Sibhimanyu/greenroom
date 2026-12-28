//! A website under test (PROTOCOL.md 6.23): the service drives the Chrome the helper opened, over the DevTools
//! protocol on 127.0.0.1, puts the recorder in every page and frame, and turns what Chrome and the recorder say into
//! `web.event`s. `engine` is the state machine; `clean` is the gate every event leaves through.

pub mod cdp;
pub mod clean;
mod engine;
pub mod pageclock;
mod ws;

pub use engine::{run, Control, Options, Out, Timing, RECORDER, WORLD};
