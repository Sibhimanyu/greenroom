//! Page time to agent time. A page stamps with `performance.timeOrigin + performance.now()` (milliseconds); the
//! service asks the page for that now and then. The page read its clock somewhere inside the round trip, so taking
//! the middle is wrong by at most half of it (the uncertainty): the quickest of the recent exchanges is the one to
//! trust, a slow one is not good enough to start a page on, and only recent ones count, so drift is followed.
//!
//! A page's times never run backwards: when a better measurement says it was ahead, it is walked back slowly, at a
//! tenth of the page's own time passing, never in one step.

use std::collections::VecDeque;

const KEEP: usize = 8;
/// A sample older than this no longer counts (unless it is all there is): the two clocks may have drifted.
const FRESH_US: u64 = 20_000_000;
/// A round trip this short (so wrong by 5 ms at most) is good enough to map a page's events with.
pub const GOOD_RTT_US: u64 = 10_000;
/// How much of the page's own time passing a backward correction may take away.
const SLEW: i64 = 10;

#[derive(Debug, Clone, Copy)]
pub struct Sample {
    /// Agent clock minus page clock, microseconds.
    pub offset_us: i64,
    pub rtt_us: u64,
    pub at_us: u64,
}

impl Sample {
    /// `sent` and `received` on the agent clock, `page_ms` what the page answered.
    pub fn new(sent: u64, received: u64, page_ms: f64) -> Sample {
        let middle = sent + (received.saturating_sub(sent)) / 2;
        Sample { offset_us: middle as i64 - page_us(page_ms), rtt_us: received.saturating_sub(sent), at_us: received }
    }
}

pub fn page_us(page_ms: f64) -> i64 {
    (page_ms * 1000.0).round() as i64
}

#[derive(Debug, Default, Clone)]
pub struct PageClock {
    samples: VecDeque<Sample>,
    /// The latest page stamp mapped and the offset it was given.
    applied: Option<(i64, i64)>,
}

impl PageClock {
    pub fn add(&mut self, s: Sample) {
        if self.samples.len() == KEEP {
            self.samples.pop_front();
        }
        self.samples.push_back(s);
    }

    pub fn len(&self) -> usize {
        self.samples.len()
    }

    pub fn is_empty(&self) -> bool {
        self.samples.is_empty()
    }

    pub fn best(&self) -> Option<Sample> {
        let latest = self.samples.back()?.at_us;
        self.samples.iter().filter(|s| latest - s.at_us <= FRESH_US).min_by_key(|s| s.rtt_us).copied()
    }
}

impl PageClock {
    pub fn good(&self) -> bool {
        self.best().is_some_and(|s| s.rtt_us <= GOOD_RTT_US)
    }

    /// How wrong the current offset can be at most; nothing without a measurement of this page.
    pub fn uncertainty_us(&self) -> Option<u64> {
        self.best().map(|s| s.rtt_us / 2)
    }

    /// The agent time of a page stamp that arrived at `arrived`. Without a measurement of this page, `fallback` (the
    /// offset of another page) is used, and without that the arrival itself. Nothing is ever later than it arrived,
    /// and a later stamp of the page never gets an earlier time.
    pub fn map(&mut self, fallback: Option<i64>, page_ms: f64, arrived: u64) -> u64 {
        let page = page_us(page_ms);
        let target = self.best().map(|s| s.offset_us).or(fallback).unwrap_or(arrived as i64 - page);
        let offset = match self.applied {
            Some((last, was)) if target < was => target.max(was - (page - last).max(0) / SLEW),
            _ => target,
        };
        if self.applied.is_none_or(|(last, _)| page >= last) {
            self.applied = Some((page, offset));
        }
        page.saturating_add(offset).clamp(0, arrived as i64) as u64
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_quickest_recent_exchange_wins_and_drift_is_followed() {
        let mut c = PageClock::default();
        // The page clock reads 1000 ms when the agent clock reads 5 s: offset 4 s.
        c.add(Sample::new(4_999_000, 5_001_000, 1000.0));
        c.add(Sample::new(5_900_000, 6_300_000, 2000.0)); // slow: ignored
        assert_eq!(c.best().unwrap().offset_us, 4_000_000);
        assert_eq!(c.clone().map(None, 1500.0, 9_000_000), 5_500_000);
        assert_eq!((c.good(), c.uncertainty_us()), (true, Some(1000)));
        // 30 s later the offset has drifted by 2 ms: the old quick sample no longer counts.
        c.add(Sample::new(35_000_000, 35_010_000, 31_003.0));
        assert_eq!(c.best().unwrap().offset_us, 4_002_000);
    }

    #[test]
    fn without_a_measurement_another_pages_or_the_arrival_is_used() {
        let new = PageClock::default;
        assert_eq!(new().map(Some(10), 1.0, 5000), 1010);
        assert_eq!(new().map(None, 1.0, 5000), 5000);
        assert_eq!(new().map(Some(1_000_000), 1.0, 5000), 5000, "never later than it arrived");
    }

    #[test]
    fn a_correction_backwards_is_walked_not_stepped() {
        let mut c = PageClock::default();
        // A slow exchange first: not good enough to start on, and 40 ms ahead of the truth (offset 0).
        c.add(Sample { offset_us: 40_000, rtt_us: 90_000, at_us: 1 });
        assert!(!c.good());
        let mut last = c.map(None, 1000.0, 10_000_000);
        assert_eq!(last, 1_040_000);
        c.add(Sample { offset_us: 0, rtt_us: 1000, at_us: 2 });
        for ms in 1001..1600 {
            let t = c.map(None, ms as f64, 10_000_000);
            assert!(t >= last && t - last <= 1000, "{ms}: {last} then {t}");
            last = t;
        }
        assert_eq!(last, 1_599_000, "and it arrives at the truth");
        // Forwards is taken at once.
        c.add(Sample { offset_us: 3000, rtt_us: 500, at_us: 3 });
        assert_eq!(c.map(None, 1600.0, 10_000_000), 1_603_000);
    }
}
