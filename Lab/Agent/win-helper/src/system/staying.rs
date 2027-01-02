//! The display in a session or a recording (docs/specs/lab-admin.md LA12; the service's `awake`).
//!
//! `SetThreadExecutionState` (`apply_keep_awake`) stops the display and the PC from sleeping by themselves, but not the
//! screen saver or the lock that follows it, and does not turn a dark display on. An input that moves nothing does
//! both, so one is sent at the start and then now and then. After the crew's "Sleep display" none is sent until
//! somebody uses the PC, or the display would come straight back.

use std::time::{Duration, Instant};

/// Well inside the shortest screen saver wait, a minute.
const EVERY: Duration = Duration::from_secs(30);

#[derive(Default)]
pub struct Staying {
    on: bool,
    next: Option<Instant>,
    /// The last input when the display was put to sleep.
    dark_since_input: Option<u32>,
}

impl Staying {
    pub fn on(&self) -> bool {
        self.on
    }

    pub fn set(&mut self, on: bool) {
        if on != self.on {
            *self = Staying { on, ..Staying::default() };
        }
    }

    pub fn display_slept(&mut self, last_input: u32) {
        self.dark_since_input = Some(last_input);
    }

    /// Whether to send the input now.
    pub fn nudge(&mut self, now: Instant, last_input: u32) -> bool {
        if !self.on || self.next.is_some_and(|at| now < at) {
            return false;
        }
        if self.dark_since_input.is_some_and(|then| then == last_input) {
            return false;
        }
        self.dark_since_input = None;
        self.next = Some(now + EVERY);
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn at_the_start_then_now_and_then_and_never_when_off() {
        let (mut s, t) = (Staying::default(), Instant::now());
        assert!(!s.nudge(t, 1));
        s.set(true);
        assert!(s.nudge(t, 1), "wakes a dark display");
        assert!(!s.nudge(t + Duration::from_secs(29), 2));
        assert!(s.nudge(t + EVERY, 2));
        s.set(true);
        assert!(!s.nudge(t + EVERY, 2), "the same again changes nothing");
        s.set(false);
        assert!(!s.nudge(t + EVERY * 3, 2));
    }

    #[test]
    fn a_display_put_to_sleep_stays_dark_until_somebody_uses_the_pc() {
        let (mut s, t) = (Staying::default(), Instant::now());
        s.set(true);
        assert!(s.nudge(t, 1));
        s.display_slept(5);
        assert!(!s.nudge(t + EVERY * 10, 5));
        assert!(s.nudge(t + EVERY * 11, 6));
    }
}
