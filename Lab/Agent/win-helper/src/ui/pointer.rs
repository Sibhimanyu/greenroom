//! The observer's laser pointer (PROTOCOL.md 6.18): a soft dot with a short fading trail, and a ripple where they
//! click. The same timing as `HelperPointerRules.swift`. Times are seconds on any monotonic clock; positions are
//! 0..1 of the captured display. It only draws: it never moves the tester's cursor.

/// The dot goes this long after the last position; the last part is the fade.
pub const IDLE_SECONDS: f64 = 1.0;
pub const FADE_SECONDS: f64 = 0.3;
/// How long a position stays in the trail.
pub const TRAIL_SECONDS: f64 = 0.35;
pub const RIPPLE_SECONDS: f64 = 0.6;
pub const MAX_SAMPLES: usize = 64;

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Sample {
    pub t: f64,
    pub x: f64,
    pub y: f64,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Dot {
    pub x: f64,
    pub y: f64,
    pub alpha: f64,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Ripple {
    pub x: f64,
    pub y: f64,
    pub progress: f64,
}

/// What to draw at a moment. `trail` is oldest first and ends at the dot.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct PointerFrame {
    pub head: Option<Dot>,
    pub trail: Vec<Dot>,
    pub ripples: Vec<Ripple>,
}

impl PointerFrame {
    pub fn is_empty(&self) -> bool {
        self.head.is_none() && self.ripples.is_empty()
    }
}

#[derive(Debug, Clone, Default)]
pub struct PointerTrail {
    samples: Vec<Sample>,
    ripples: Vec<Sample>,
}

/// Full until the last `FADE_SECONDS` of `IDLE_SECONDS`, then straight down to nothing.
pub fn opacity(age: f64) -> f64 {
    if age < 0.0 {
        1.0
    } else {
        ((IDLE_SECONDS - age) / FADE_SECONDS).clamp(0.0, 1.0)
    }
}

impl PointerTrail {
    pub fn move_to(&mut self, x: f64, y: f64, t: f64) {
        if !x.is_finite() || !y.is_finite() {
            return;
        }
        // A jump after a pause starts a new trail: no line from where the pointer was a while ago.
        if self.samples.last().is_some_and(|last| t - last.t > TRAIL_SECONDS) {
            self.samples.clear();
        }
        self.samples.push(Sample { t, x: x.clamp(0.0, 1.0), y: y.clamp(0.0, 1.0) });
        if self.samples.len() > MAX_SAMPLES {
            self.samples.drain(..self.samples.len() - MAX_SAMPLES);
        }
    }

    pub fn click(&mut self, x: f64, y: f64, t: f64) {
        if !x.is_finite() || !y.is_finite() {
            return;
        }
        self.move_to(x, y, t);
        self.ripples.retain(|r| t - r.t < RIPPLE_SECONDS);
        self.ripples.push(Sample { t, x: x.clamp(0.0, 1.0), y: y.clamp(0.0, 1.0) });
    }

    /// The tool was turned off: gone at once.
    pub fn hide(&mut self) {
        self.samples.clear();
        self.ripples.clear();
    }

    pub fn frame(&self, now: f64) -> PointerFrame {
        let mut f = PointerFrame::default();
        f.ripples = self
            .ripples
            .iter()
            .filter_map(|r| {
                let progress = (now - r.t) / RIPPLE_SECONDS;
                (0.0..1.0).contains(&progress).then_some(Ripple { x: r.x, y: r.y, progress })
            })
            .collect();
        let Some(last) = self.samples.last() else { return f };
        let alpha = opacity(now - last.t);
        if alpha <= 0.0 {
            return f;
        }
        f.head = Some(Dot { x: last.x, y: last.y, alpha });
        f.trail = self
            .samples
            .iter()
            .filter_map(|s| {
                let age = now - s.t;
                (age < TRAIL_SECONDS).then(|| Dot { x: s.x, y: s.y, alpha: alpha * (1.0 - age / TRAIL_SECONDS).clamp(0.0, 1.0) })
            })
            .collect();
        f
    }

    pub fn is_visible(&self, now: f64) -> bool {
        !self.frame(now).is_empty()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_dot_stays_then_fades_then_goes() {
        let mut p = PointerTrail::default();
        p.move_to(0.5, 0.25, 10.0);
        assert_eq!(p.frame(10.5).head.unwrap().alpha, 1.0);
        let fading = p.frame(10.85).head.unwrap().alpha;
        assert!(fading > 0.0 && fading < 1.0);
        assert!(!p.is_visible(11.01));
    }

    #[test]
    fn a_pause_starts_a_new_trail() {
        let mut p = PointerTrail::default();
        p.move_to(0.1, 0.1, 1.0);
        p.move_to(0.2, 0.2, 1.1);
        assert_eq!(p.frame(1.1).trail.len(), 2);
        p.move_to(0.9, 0.9, 2.0);
        assert_eq!(p.frame(2.0).trail.len(), 1);
    }

    #[test]
    fn a_click_ripples_once_and_hide_takes_everything() {
        let mut p = PointerTrail::default();
        p.click(2.0, 0.5, 0.0);
        let f = p.frame(0.3);
        assert_eq!(f.ripples.len(), 1);
        assert!((f.ripples[0].progress - 0.5).abs() < 1e-9);
        assert_eq!(f.ripples[0].x, 1.0);
        assert!(p.frame(0.6).ripples.is_empty());
        p.click(0.5, 0.5, 1.0);
        p.hide();
        assert!(!p.is_visible(1.0));
    }
}
