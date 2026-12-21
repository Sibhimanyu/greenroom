//! The agent's clock and the host's way of measuring it.
//!
//! The agent stamps every frame, audio block and input event in microseconds on its own monotonic
//! clock (`MonotonicClock`, zero at process start). The host measures the offset with
//! `clock.ping` / `clock.pong` on the control stream and maps agent stamps onto its take clock.
//! Same idea as `PhoneAudioAligner` in App/WifiCam/PhoneMicRules.swift: the sample with the least
//! delay is the one to trust, because queueing only ever adds delay.

use std::collections::VecDeque;
use std::time::Instant;

/// Monotonic microseconds since the clock was created.
#[derive(Debug, Clone, Copy)]
pub struct MonotonicClock {
    start: Instant,
}

impl MonotonicClock {
    pub fn new() -> Self {
        MonotonicClock { start: Instant::now() }
    }
    pub fn now_us(&self) -> u64 {
        self.start.elapsed().as_micros() as u64
    }
}

impl Default for MonotonicClock {
    fn default() -> Self {
        Self::new()
    }
}

/// One ping exchange, all in microseconds. `t1` and `t4` are on the asker's clock, `t2` and `t3` on the answerer's.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Sample {
    /// answerer clock minus asker clock.
    pub offset_us: i64,
    /// Round trip minus the answerer's processing time.
    pub rtt_us: u64,
}

impl Sample {
    /// NTP's formulae: offset = ((t2 - t1) + (t3 - t4)) / 2, delay = (t4 - t1) - (t3 - t2).
    pub fn from_exchange(t1: u64, t2: u64, t3: u64, t4: u64) -> Option<Sample> {
        if t4 < t1 || t3 < t2 {
            return None;
        }
        let rtt = (t4 - t1).checked_sub(t3 - t2)?;
        let offset = ((t2 as i128 - t1 as i128) + (t3 as i128 - t4 as i128)) / 2;
        Some(Sample { offset_us: offset as i64, rtt_us: rtt })
    }
}

/// Keeps the last `capacity` samples and answers with the minimum-RTT one.
#[derive(Debug, Clone)]
pub struct OffsetEstimator {
    samples: VecDeque<Sample>,
    capacity: usize,
}

impl OffsetEstimator {
    pub fn new(capacity: usize) -> Self {
        OffsetEstimator { samples: VecDeque::new(), capacity: capacity.max(1) }
    }

    pub fn add(&mut self, s: Sample) {
        if self.samples.len() == self.capacity {
            self.samples.pop_front();
        }
        self.samples.push_back(s);
    }

    pub fn best(&self) -> Option<Sample> {
        self.samples.iter().copied().min_by_key(|s| s.rtt_us)
    }

    /// answerer clock minus asker clock, microseconds.
    pub fn offset_us(&self) -> Option<i64> {
        self.best().map(|s| s.offset_us)
    }

    /// Maps a stamp on the answerer's clock onto the asker's.
    pub fn to_asker(&self, answerer_us: u64) -> Option<i64> {
        self.offset_us().map(|o| answerer_us as i64 - o)
    }

    /// Maps a stamp on the asker's clock onto the answerer's.
    pub fn to_answerer(&self, asker_us: u64) -> Option<i64> {
        self.offset_us().map(|o| asker_us as i64 + o)
    }

    pub fn len(&self) -> usize {
        self.samples.len()
    }
    pub fn is_empty(&self) -> bool {
        self.samples.is_empty()
    }
}

/// Hands out ping ids and remembers when each left, so a pong can be turned into a `Sample`.
#[derive(Debug, Default)]
pub struct PingTracker {
    next: u64,
    pending: VecDeque<(u64, u64)>,
}

impl PingTracker {
    /// The `(id, t1)` for the next ping.
    pub fn next_ping(&mut self, now_us: u64) -> (u64, u64) {
        self.next += 1;
        self.pending.push_back((self.next, now_us));
        while self.pending.len() > 32 {
            self.pending.pop_front();
        }
        (self.next, now_us)
    }

    /// A pong came back at `t4`.
    pub fn on_pong(&mut self, id: u64, t2: u64, t3: u64, t4: u64) -> Option<Sample> {
        let pos = self.pending.iter().position(|(i, _)| *i == id)?;
        let (_, t1) = self.pending.remove(pos)?;
        Sample::from_exchange(t1, t2, t3, t4)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn symmetric_path_recovers_the_true_offset() {
        // Answerer clock is 1_000_000 us ahead; 5 ms each way; 0.2 ms processing.
        let off = 1_000_000i64;
        let t1 = 10_000u64;
        let t2 = (t1 as i64 + 5_000 + off) as u64;
        let t3 = t2 + 200;
        let t4 = (t3 as i64 - off + 5_000) as u64;
        let s = Sample::from_exchange(t1, t2, t3, t4).unwrap();
        assert_eq!(s.offset_us, off);
        assert_eq!(s.rtt_us, 10_000);
    }

    #[test]
    fn minimum_rtt_sample_wins() {
        let mut e = OffsetEstimator::new(8);
        e.add(Sample { offset_us: 900, rtt_us: 40_000 });
        e.add(Sample { offset_us: 100, rtt_us: 2_000 });
        e.add(Sample { offset_us: 500, rtt_us: 9_000 });
        assert_eq!(e.offset_us(), Some(100));
    }

    #[test]
    fn window_forgets_old_samples() {
        let mut e = OffsetEstimator::new(2);
        e.add(Sample { offset_us: 1, rtt_us: 1 });
        e.add(Sample { offset_us: 2, rtt_us: 50 });
        e.add(Sample { offset_us: 3, rtt_us: 60 });
        assert_eq!(e.len(), 2);
        assert_eq!(e.offset_us(), Some(2));
    }

    #[test]
    fn mapping_goes_both_ways() {
        let mut e = OffsetEstimator::new(4);
        e.add(Sample { offset_us: 1_000, rtt_us: 10 });
        assert_eq!(e.to_asker(5_000), Some(4_000));
        assert_eq!(e.to_answerer(4_000), Some(5_000));
        assert_eq!(OffsetEstimator::new(4).to_asker(1), None);
    }

    #[test]
    fn nonsense_exchanges_are_rejected() {
        assert!(Sample::from_exchange(100, 10, 20, 150).is_some());
        assert!(Sample::from_exchange(100, 10, 20, 90).is_none()); // t4 before t1
        assert!(Sample::from_exchange(0, 50, 10, 100).is_none()); // t3 before t2
        assert!(Sample::from_exchange(0, 0, 500, 100).is_none()); // processing longer than the trip
    }

    #[test]
    fn tracker_matches_pong_to_its_ping_once() {
        let mut t = PingTracker::default();
        let (id, t1) = t.next_ping(1_000);
        let s = t.on_pong(id, 51_000, 51_000, 1_000 + t1 - 1_000 + 20).unwrap();
        assert_eq!(s.rtt_us, 20);
        assert!(t.on_pong(id, 0, 0, 0).is_none());
        assert!(t.on_pong(99, 0, 0, 0).is_none());
    }

    #[test]
    fn monotonic_clock_never_goes_back() {
        let c = MonotonicClock::new();
        let a = c.now_us();
        let b = c.now_us();
        assert!(b >= a);
    }
}
