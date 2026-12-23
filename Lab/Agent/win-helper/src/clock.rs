//! One clock for every stamp (PROTOCOL.md section 9, `capture.start.agent_clock_us`), mirroring the Swift helper's
//! `AgentClockMap`: `agent_clock_us + (monotonic time at capture - monotonic time the message arrived)`.
//!
//! "Monotonic" is the performance counter on Windows, the clock that Windows.Graphics.Capture, desktop duplication
//! and WASAPI stamp their buffers with, so a buffer's own capture time is used.

use std::sync::RwLock;

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct AgentClockMap {
    pub agent_at_anchor_us: u64,
    pub anchor_seconds: f64,
}

impl AgentClockMap {
    pub fn anchored_now(agent_clock_us: u64) -> AgentClockMap {
        AgentClockMap { agent_at_anchor_us: agent_clock_us, anchor_seconds: now_seconds() }
    }

    /// The agent-clock microseconds of a moment on the monotonic clock. Never below zero.
    pub fn agent_micros(&self, seconds: f64) -> u64 {
        let v = self.agent_at_anchor_us as f64 + (seconds - self.anchor_seconds) * 1_000_000.0;
        if v <= 0.0 {
            0
        } else {
            v.round() as u64
        }
    }
}

#[cfg(windows)]
pub fn now_seconds() -> f64 {
    use windows::Win32::System::Performance::{QueryPerformanceCounter, QueryPerformanceFrequency};
    let (mut t, mut f) = (0i64, 0i64);
    // SAFETY: valid out pointers; neither call fails on any supported Windows.
    unsafe {
        let _ = QueryPerformanceCounter(&mut t);
        let _ = QueryPerformanceFrequency(&mut f);
    }
    t as f64 / f.max(1) as f64
}

#[cfg(not(windows))]
pub fn now_seconds() -> f64 {
    static START: std::sync::OnceLock<std::time::Instant> = std::sync::OnceLock::new();
    START.get_or_init(std::time::Instant::now).elapsed().as_secs_f64()
}

static SESSION: RwLock<Option<AgentClockMap>> = RwLock::new(None);

/// The controller sets this at `capture.start` and clears it at `capture.stop`.
pub fn set_session(map: Option<AgentClockMap>) {
    *SESSION.write().unwrap_or_else(|e| e.into_inner()) = map;
}

/// The agent clock now, during a session. For the input log and the calibration dots (`ui`, `input`).
#[allow(dead_code)]
pub fn agent_now_us() -> Option<u64> {
    SESSION.read().unwrap_or_else(|e| e.into_inner()).map(|m| m.agent_micros(now_seconds()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn maps_the_monotonic_clock_onto_the_agent_clock() {
        let m = AgentClockMap { agent_at_anchor_us: 48_300_000, anchor_seconds: 100.0 };
        assert_eq!(m.agent_micros(100.0), 48_300_000);
        assert_eq!(m.agent_micros(101.5), 49_800_000);
        assert_eq!(m.agent_micros(99.0), 47_300_000);
        assert_eq!(m.agent_micros(0.0), 0);
    }

    #[test]
    fn the_clock_only_goes_forward() {
        let a = now_seconds();
        assert!(now_seconds() >= a);
    }
}
