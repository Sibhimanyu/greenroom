//! Gaze calibration on the tester's screen (PROTOCOL.md 6.9): an intro card with a 3-2-1 count, the screen dimmed,
//! one dot at a time with a white centre that shrinks over its dwell, a 300 ms glide between points, "4 of 9" at the
//! bottom, a done card, and Esc to skip. The same timeline and words as `HelperGazeRules.swift`, pure.

pub const INTRO_MS: i64 = 3000;
pub const LEAD_IN_MS: i64 = 600;
pub const GLIDE_MS: i64 = 300;
pub const DONE_CARD_MS: i64 = 1200;
pub const DIM_MS: i64 = 200;
pub const DIM_ALPHA: f32 = 0.7;
pub const DWELL_RANGE: (i64, i64) = (500, 5000);
pub const MAX_POINTS: usize = 25;

pub const DOT_DIAMETER: f32 = 28.0;
pub const DOT_RING: f32 = 3.0;
pub const DOT_HALO: f32 = 6.0;
pub const DOT_HALO_ALPHA: f32 = 0.2;
pub const CENTRE_START: f32 = 10.0;
pub const CENTRE_END: f32 = 3.0;

pub const INTRO_TITLE: &str = "Follow the dot";
pub const INTRO_BODY: &str =
    "So your observer can see where you look.\nLook at each dot until it moves. Keep your head still.\nIt takes about 15 seconds.";
pub const LEAD_IN_LINE: &str = "Look at the dot";
pub const SKIP_HINT: &str = "Esc to skip";
pub const DONE_LINE: &str = "Thanks, all done.";

/// The white centre's diameter at `progress` (0..1 through the dwell).
pub fn centre_diameter(progress: f64) -> f32 {
    CENTRE_START + (CENTRE_END - CENTRE_START) * progress.clamp(0.0, 1.0) as f32
}

/// 0..1, slow at both ends.
pub fn ease_in_out(t: f64) -> f64 {
    let t = t.clamp(0.0, 1.0);
    if t < 0.5 {
        2.0 * t * t
    } else {
        1.0 - (-2.0 * t + 2.0).powi(2) / 2.0
    }
}

pub fn counter_line(index: usize, total: usize, can_skip: bool, lead_in: bool) -> String {
    let mut line = if lead_in { LEAD_IN_LINE.to_string() } else { format!("{} of {total}", index + 1) };
    if can_skip {
        line.push_str(" \u{00B7} ");
        line.push_str(SKIP_HINT);
    }
    line
}

/// A run asked for: points cleaned (finite, inside 0..1), dwell inside 500..5000 ms.
#[derive(Debug, Clone, PartialEq)]
pub struct Sequence {
    pub points: Vec<(f64, f64)>,
    pub dwell_ms: i64,
}

impl Sequence {
    /// `None` when nothing usable is left.
    pub fn new(points: &[(f64, f64)], dwell_ms: i64) -> Option<Sequence> {
        let points: Vec<_> = points
            .iter()
            .filter(|p| p.0.is_finite() && p.1.is_finite())
            .map(|p| (p.0.clamp(0.0, 1.0), p.1.clamp(0.0, 1.0)))
            .take(MAX_POINTS)
            .collect();
        (!points.is_empty()).then(|| Sequence { points, dwell_ms: dwell_ms.clamp(DWELL_RANGE.0, DWELL_RANGE.1) })
    }
}

/// The dot right now.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct DotState {
    pub x: f64,
    pub y: f64,
    pub progress: f64,
    pub lead_in: bool,
    pub index: usize,
    pub total: usize,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct ShownDot {
    pub x: f64,
    pub y: f64,
    /// Seconds on the caller's clock.
    pub start: f64,
    pub end: f64,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum GazeFrame {
    Intro { seconds_left: u32 },
    Dot(DotState),
    Over,
}

#[derive(Debug, Clone)]
pub struct Run {
    pub id: String,
    pub sequence: Sequence,
    started_at: f64,
    starts: Vec<Option<f64>>,
    ends: Vec<Option<f64>>,
    finished: bool,
}

impl Run {
    pub fn new(id: String, sequence: Sequence, started_at: f64) -> Run {
        let n = sequence.points.len();
        Run { id, sequence, started_at, starts: vec![None; n], ends: vec![None; n], finished: false }
    }

    /// Moves the run to `now`: what to show, and the dot times learnt on the way. A dot starts the first time
    /// `advance` finds it current and ends the first time it finds a later moment.
    pub fn advance(&mut self, now: f64) -> GazeFrame {
        let elapsed = ((now - self.started_at) * 1000.0 + 1e-6).floor() as i64;
        let dwell = self.sequence.dwell_ms;
        let total = self.sequence.points.len();
        if elapsed < INTRO_MS {
            return GazeFrame::Intro { seconds_left: (((INTRO_MS - elapsed) + 999) / 1000).max(1) as u32 };
        }
        let since_intro = elapsed - INTRO_MS;
        if since_intro < LEAD_IN_MS {
            let p = self.sequence.points[0];
            return GazeFrame::Dot(DotState { x: p.0, y: p.1, progress: 0.0, lead_in: true, index: 0, total });
        }
        let into = since_intro - LEAD_IN_MS;
        let index = (into / dwell) as usize;
        if index >= total {
            self.close_open_dot(now);
            self.finished = true;
            return GazeFrame::Over;
        }
        if self.starts[index].is_none() {
            // The dot before ends where this one begins, even if the timer was late.
            if index > 0 {
                self.ends[index - 1].get_or_insert(now);
            }
            self.starts[index] = Some(now);
        }
        let into_dot = into - index as i64 * dwell;
        let point = self.sequence.points[index];
        let (x, y) = if index > 0 {
            let from = self.sequence.points[index - 1];
            let t = ease_in_out(into_dot as f64 / GLIDE_MS as f64);
            (from.0 + (point.0 - from.0) * t, from.1 + (point.1 - from.1) * t)
        } else {
            point
        };
        GazeFrame::Dot(DotState { x, y, progress: into_dot as f64 / dwell as f64, lead_in: false, index, total })
    }

    /// The run is cut short (a new calibration, Esc, session stop): the dot on screen ends now.
    pub fn cut(&mut self, now: f64) {
        self.close_open_dot(now);
    }

    fn close_open_dot(&mut self, now: f64) {
        for (start, end) in self.starts.iter().zip(self.ends.iter_mut()) {
            if start.is_some() && end.is_none() {
                *end = Some(now);
            }
        }
    }

    /// The dots that were shown, in order.
    pub fn shown(&self) -> Vec<ShownDot> {
        self.sequence
            .points
            .iter()
            .enumerate()
            .filter_map(|(i, p)| Some(ShownDot { x: p.0, y: p.1, start: self.starts[i]?, end: self.ends[i]?.max(self.starts[i]?) }))
            .collect()
    }

    pub fn completed(&self) -> bool {
        self.finished && self.shown().len() == self.sequence.points.len()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn run() -> Run {
        Run::new("g1".into(), Sequence::new(&[(0.1, 0.1), (0.9, 0.9)], 1000).unwrap(), 100.0)
    }

    #[test]
    fn the_run_counts_in_leads_in_shows_each_dot_and_ends() {
        let mut r = run();
        assert_eq!(r.advance(100.0), GazeFrame::Intro { seconds_left: 3 });
        assert_eq!(r.advance(102.5), GazeFrame::Intro { seconds_left: 1 });
        assert!(matches!(r.advance(103.1), GazeFrame::Dot(d) if d.lead_in));
        assert!(r.shown().is_empty());
        assert!(matches!(r.advance(103.6), GazeFrame::Dot(d) if !d.lead_in && d.index == 0));
        assert!(matches!(r.advance(104.6), GazeFrame::Dot(d) if d.index == 1 && d.x == 0.1));
        assert!(matches!(r.advance(105.0), GazeFrame::Dot(d) if d.index == 1 && d.x == 0.9));
        assert_eq!(r.advance(105.6), GazeFrame::Over);
        assert!(r.completed());
        let shown = r.shown();
        assert_eq!((shown[0].start, shown[0].end), (103.6, 104.6));
        assert_eq!((shown[1].start, shown[1].end), (104.6, 105.6));
    }

    #[test]
    fn a_cut_run_reports_what_was_shown_and_is_not_complete() {
        let mut r = run();
        r.advance(103.7);
        r.cut(104.0);
        assert_eq!(r.shown().len(), 1);
        assert_eq!(r.shown()[0].end, 104.0);
        assert!(!r.completed());
    }

    #[test]
    fn bad_points_are_dropped_and_dwell_is_held_in_range() {
        assert!(Sequence::new(&[(f64::NAN, 0.0)], 1000).is_none());
        let s = Sequence::new(&[(2.0, -1.0)], 10).unwrap();
        assert_eq!(s.points, vec![(1.0, 0.0)]);
        assert_eq!(s.dwell_ms, 500);
        assert_eq!(Sequence::new(&vec![(0.5, 0.5); 40], 9000).unwrap().points.len(), MAX_POINTS);
    }

    #[test]
    fn words_and_sizes() {
        assert_eq!(counter_line(3, 9, true, false), "4 of 9 \u{00B7} Esc to skip");
        assert_eq!(counter_line(0, 9, false, true), "Look at the dot");
        assert_eq!(centre_diameter(0.0), 10.0);
        assert_eq!(centre_diameter(1.0), 3.0);
    }
}
