//! Page time to agent time. A page stamps with `performance.timeOrigin + performance.now()` (milliseconds); the
//! service asks the page for that now and then, and takes the answer to be from the middle of the round trip. The
//! quickest round trip of the recent ones is the one to trust (the idea of `clock::OffsetEstimator`), and only recent
//! ones count, so drift is followed.

use std::collections::VecDeque;

const KEEP: usize = 8;
/// A sample older than this no longer counts (unless it is all there is): the two clocks may have drifted.
const FRESH_US: u64 = 20_000_000;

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

/// The agent time of a page stamp that arrived at `arrived`. Without a measurement of this page, `fallback` (the offset
/// of another page) is used, and without that the arrival itself. Nothing is ever later than it arrived.
pub fn map(clock: &PageClock, fallback: Option<i64>, page_ms: f64, arrived: u64) -> u64 {
    let page = page_us(page_ms);
    let offset = clock.best().map(|s| s.offset_us).or(fallback).unwrap_or(arrived as i64 - page);
    page.saturating_add(offset).clamp(0, arrived as i64) as u64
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
        assert_eq!(map(&c, None, 1500.0, 9_000_000), 5_500_000);
        // 30 s later the offset has drifted by 2 ms: the old quick sample no longer counts.
        c.add(Sample::new(35_000_000, 35_010_000, 31_003.0));
        assert_eq!(c.best().unwrap().offset_us, 4_002_000);
    }

    #[test]
    fn without_a_measurement_another_pages_or_the_arrival_is_used() {
        let c = PageClock::default();
        assert_eq!(map(&c, Some(10), 1.0, 5000), 1010);
        assert_eq!(map(&c, None, 1.0, 5000), 5000);
        assert_eq!(map(&c, Some(1_000_000), 1.0, 5000), 5000, "never later than it arrived");
    }
}
