//! The live heatmap's sums (PROTOCOL-live.md "Live heatmap", CR47): where the tester's pointer has been and where they
//! clicked, since this tester began. In memory only, bounded, and nothing but positions and times goes in.

use std::collections::VecDeque;

use serde_json::{json, Value};

pub const COLUMNS: usize = 48;
pub const ROWS: usize = 27;
/// The newest clicks kept for a page that asks late.
pub const CLICKS: usize = 500;
/// A pointer sample at most this often: 10 a second.
const POINT_GAP_MS: u64 = 100;

pub struct Heat {
    began_ms: u64,
    grid: Vec<u32>,
    clicks: VecDeque<(f64, f64, u64)>,
    last_point_ms: Option<u64>,
}

fn place(v: f64) -> Option<f64> {
    (0.0..=1.0).contains(&v).then(|| (v * 1000.0).round() / 1000.0)
}

impl Heat {
    pub fn new(now_ms: u64) -> Heat {
        Heat { began_ms: now_ms, grid: vec![0; COLUMNS * ROWS], clicks: VecDeque::new(), last_point_ms: None }
    }

    fn since(&self, now_ms: u64) -> u64 {
        now_ms.saturating_sub(self.began_ms)
    }

    /// A pointer position: the live message, unless it is too soon after the last or not on the screen.
    pub fn point(&mut self, now_ms: u64, x: f64, y: f64) -> Option<Value> {
        let (x, y) = (place(x)?, place(y)?);
        if self.last_point_ms.is_some_and(|t| now_ms.saturating_sub(t) < POINT_GAP_MS) {
            return None;
        }
        self.last_point_ms = Some(now_ms);
        let cell = ((y * ROWS as f64) as usize).min(ROWS - 1) * COLUMNS + ((x * COLUMNS as f64) as usize).min(COLUMNS - 1);
        self.grid[cell] = self.grid[cell].saturating_add(1);
        Some(json!({"type": "heat.point", "t": self.since(now_ms), "x": x, "y": y}))
    }

    pub fn click(&mut self, now_ms: u64, x: f64, y: f64) -> Option<Value> {
        let (x, y) = (place(x)?, place(y)?);
        let t = self.since(now_ms);
        self.clicks.push_back((x, y, t));
        while self.clicks.len() > CLICKS {
            self.clicks.pop_front();
        }
        Some(json!({"type": "heat.click", "t": t, "x": x, "y": y}))
    }

    /// What a page that turns it on now is sent first.
    pub fn sums(&self, now_ms: u64) -> [Value; 2] {
        let pointer: Vec<[u32; 2]> = self.grid.iter().enumerate().filter(|(_, n)| **n > 0).map(|(c, n)| [c as u32, *n]).collect();
        [
            json!({"type": "heat.sum", "t": self.since(now_ms), "grid": [COLUMNS, ROWS], "pointer": pointer}),
            json!({"type": "heat.sum.clicks", "t": self.since(now_ms), "clicks": self.clicks.iter().map(|c| json!([c.0, c.1, c.2])).collect::<Vec<_>>()}),
        ]
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn counts_at_most_ten_pointer_samples_a_second() {
        let mut h = Heat::new(1_000);
        assert_eq!(h.point(1_000, 0.0, 0.0), Some(json!({"type": "heat.point", "t": 0, "x": 0.0, "y": 0.0})));
        assert_eq!(h.point(1_050, 0.5, 0.5), None);
        assert!(h.point(1_100, 1.0, 1.0).is_some());
        assert_eq!(h.sums(2_000)[0], json!({"type": "heat.sum", "t": 1000, "grid": [48, 27], "pointer": [[0, 1], [1295, 1]]}));
    }

    #[test]
    fn keeps_the_newest_clicks_and_nothing_off_the_screen() {
        let mut h = Heat::new(0);
        assert_eq!(h.click(5, 1.5, 0.5), None);
        assert_eq!(h.point(5, f64::NAN, 0.5), None);
        for i in 0..CLICKS as u64 + 3 {
            h.click(i, 0.12345, 0.9);
        }
        let clicks = h.sums(1_000)[1]["clicks"].as_array().unwrap().clone();
        assert_eq!((clicks.len(), clicks[0].clone()), (CLICKS, json!([0.123, 0.9, 3])));
    }

    #[test]
    fn the_largest_sum_fits_a_message_a_page_can_take() {
        let mut h = Heat::new(0);
        h.grid.iter_mut().for_each(|n| *n = 999_999);
        for _ in 0..CLICKS {
            h.click(86_400_000, 0.999, 0.999);
        }
        for m in h.sums(86_400_000) {
            assert!(m.to_string().len() < 20_000, "{}", m.to_string().len());
        }
    }
}
