//! Loss and delay inside this program only; the Mac's network is never touched. Each direction drops a
//! datagram with probability `loss` and holds the rest for `delay`.

use std::collections::VecDeque;
use std::net::SocketAddr;
use std::time::{Duration, Instant};

pub struct Link {
    loss: f64,
    delay: Duration,
    state: u64,
    queue: VecDeque<(Instant, SocketAddr, Vec<u8>)>,
    pub seen: u64,
    pub dropped: u64,
}

impl Link {
    pub fn new(loss: f64, delay: Duration, seed: u64) -> Self {
        Self { loss, delay, state: seed | 1, queue: VecDeque::new(), seen: 0, dropped: 0 }
    }

    pub fn push(&mut self, now: Instant, peer: SocketAddr, data: &[u8]) {
        // xorshift64: enough for a repeatable loss pattern.
        self.state ^= self.state << 13;
        self.state ^= self.state >> 7;
        self.state ^= self.state << 17;
        self.seen += 1;
        if (self.state as f64 / u64::MAX as f64) < self.loss {
            self.dropped += 1;
            return;
        }
        self.queue.push_back((now + self.delay, peer, data.to_vec()));
    }

    pub fn due(&self) -> Option<Instant> {
        self.queue.front().map(|q| q.0)
    }

    pub fn pop(&mut self, now: Instant) -> Option<(SocketAddr, Vec<u8>)> {
        if self.due()? > now {
            return None;
        }
        self.queue.pop_front().map(|q| (q.1, q.2))
    }
}
