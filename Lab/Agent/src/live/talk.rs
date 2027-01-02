//! A press of a page's Talk before the server has said it is that person's turn (CR50): what they say in that moment is
//! held, and played and recorded once the turn is theirs, so the first word is not lost. Nothing is played or recorded
//! that the server has not accepted; a turn that does not come in `HOLD_MS` drops what was held.

use std::collections::VecDeque;

/// How long after the press a turn may still arrive for what was said meanwhile.
pub const HOLD_MS: u64 = 1_500;
/// 20 ms blocks: `HOLD_MS` of them and some.
const HELD: usize = 100;

#[derive(Default)]
pub struct Hold {
    pressed_ms: Option<u64>,
    /// `(the page's stamp in microseconds, when it arrived, the block)`.
    held: VecDeque<(u64, u64, Vec<u8>)>,
}

/// A block to play and record now.
#[derive(Debug, PartialEq, Eq)]
pub struct Block {
    pub at_us: u64,
    /// How long ago it arrived.
    pub ago_ms: u64,
    pub opus: Vec<u8>,
}

impl Hold {
    /// Talk is held down, or let go.
    pub fn pressed(&mut self, down: bool, now_ms: u64) {
        if !down {
            *self = Hold::default();
        } else if self.pressed_ms.is_none() {
            self.pressed_ms = Some(now_ms);
        }
    }

    /// Held down and still in time for a turn to matter: the server is asked often.
    pub fn waiting(&self, now_ms: u64) -> bool {
        self.pressed_ms.is_some_and(|t| now_ms.saturating_sub(t) < HOLD_MS)
    }

    /// Milliseconds since the press.
    pub fn since(&self, now_ms: u64) -> u64 {
        self.pressed_ms.map_or(0, |t| now_ms.saturating_sub(t))
    }

    /// A block arrived while held down. What is returned is played, oldest first.
    pub fn block(&mut self, now_ms: u64, my_turn: bool, at_us: u64, opus: Vec<u8>) -> Vec<Block> {
        if !my_turn {
            if self.waiting(now_ms) {
                self.held.push_back((at_us, now_ms, opus));
                while self.held.len() > HELD {
                    self.held.pop_front();
                }
            } else {
                self.held.clear();
            }
            return Vec::new();
        }
        let mut out: Vec<Block> = self.held.drain(..).map(|(at_us, t, opus)| Block { at_us, ago_ms: now_ms.saturating_sub(t), opus }).collect();
        out.push(Block { at_us, ago_ms: 0, opus });
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn what_was_said_while_the_turn_was_asked_for_comes_first() {
        let mut h = Hold::default();
        h.pressed(true, 1_000);
        assert!(h.block(1_020, false, 20_000, vec![1]).is_empty());
        assert!(h.block(1_040, false, 40_000, vec![2]).is_empty());
        let out = h.block(1_300, true, 60_000, vec![3]);
        assert_eq!(out.iter().map(|b| (b.at_us, b.ago_ms, b.opus[0])).collect::<Vec<_>>(), [(20_000, 280, 1), (40_000, 260, 2), (60_000, 0, 3)]);
        assert_eq!(h.block(1_320, true, 80_000, vec![4]).len(), 1);
    }

    #[test]
    fn a_turn_that_does_not_come_drops_it_and_letting_go_forgets() {
        let mut h = Hold::default();
        h.pressed(true, 0);
        h.block(20, false, 0, vec![1]);
        h.pressed(true, 500);
        assert!(h.waiting(1_499) && !h.waiting(1_500), "from the first press");
        h.block(1_600, false, 0, vec![2]);
        assert_eq!(h.block(5_000, true, 0, vec![3]).len(), 1, "someone else had the turn: none of it");
        h.pressed(false, 5_100);
        h.pressed(true, 5_200);
        h.block(5_220, false, 0, vec![4]);
        h.pressed(false, 5_300);
        assert_eq!(h.block(5_400, true, 0, vec![5]).len(), 1);
    }
}
