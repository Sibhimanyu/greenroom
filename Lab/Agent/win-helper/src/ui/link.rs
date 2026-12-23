//! What the input thread and the overlay thread share without a message: that a session started or stopped (from
//! `InputCmd::LogStart` / `LogStop`; the time itself is `crate::clock::agent_now_us`), and Esc during a gaze
//! calibration.

use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};

/// Goes up on every session start and stop, so the overlay can tell it must clear.
static GENERATION: AtomicU64 = AtomicU64::new(0);
/// A calibration wants to hear Esc.
static ESC_LISTEN: AtomicBool = AtomicBool::new(false);
static ESC_HIT: AtomicBool = AtomicBool::new(false);
/// The keyboard hook is installed, so Esc can be heard.
static ESC_AVAILABLE: AtomicBool = AtomicBool::new(false);

pub fn session_changed() {
    GENERATION.fetch_add(1, Ordering::SeqCst);
}

pub fn generation() -> u64 {
    GENERATION.load(Ordering::SeqCst)
}

pub fn listen_for_escape(on: bool) {
    ESC_LISTEN.store(on, Ordering::SeqCst);
    if !on {
        ESC_HIT.store(false, Ordering::SeqCst);
    }
}

/// From the keyboard hook: the tester pressed Esc.
pub fn escape_pressed() {
    if ESC_LISTEN.load(Ordering::SeqCst) {
        ESC_HIT.store(true, Ordering::SeqCst);
    }
}

pub fn take_escape() -> bool {
    ESC_HIT.swap(false, Ordering::SeqCst)
}

pub fn set_escape_available(on: bool) {
    ESC_AVAILABLE.store(on, Ordering::SeqCst);
}

pub fn escape_available() -> bool {
    ESC_AVAILABLE.load(Ordering::SeqCst)
}
