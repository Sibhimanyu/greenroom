//! The control room's marks (PROTOCOL.md 6.4): the board of strokes, and their geometry in pixels as Greenroom's
//! `ScreenAnnotationModel` / `AnnotationPainter` draw them on a Mac (pen 4 pt, highlighter 22 pt at 35 %, arrow
//! with a 5 pt shaft and a 22 pt head, an eraser that rubs out what is under it).

use serde_json::Value;

/// More points than this on one stroke are ignored (the agent already caps one message at 4096).
pub const MAX_POINTS_PER_MARK: usize = 20_000;
pub const MAX_MARKS: usize = 500;
/// How far the eraser reaches, in display points.
pub const ERASER_RADIUS: f32 = 14.0;
pub const PEN_WIDTH: f32 = 4.0;
pub const HIGHLIGHTER_WIDTH: f32 = 22.0;
pub const HIGHLIGHTER_ALPHA: f32 = 0.35;
pub const ARROW_SHAFT: f32 = 5.0;
pub const ARROW_HEAD: f32 = 22.0;
/// Greenroom's record red, used when a colour cannot be read.
pub const DEFAULT_COLOUR: u32 = 0xFF4A4F;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Tool {
    Pointer,
    Pen,
    Highlighter,
    Arrow,
    Eraser,
}

impl Tool {
    fn parse(s: &str) -> Option<Tool> {
        Some(match s {
            "pointer" => Tool::Pointer,
            "pen" => Tool::Pen,
            "highlighter" => Tool::Highlighter,
            "arrow" => Tool::Arrow,
            "eraser" => Tool::Eraser,
            _ => return None,
        })
    }
}

pub type Point = (f32, f32);

#[derive(Debug, Clone, PartialEq)]
pub struct Mark {
    pub id: String,
    pub tool: Tool,
    pub colour: u32,
    /// 0..1 of the captured display, clamped.
    pub points: Vec<Point>,
}

/// One thing to paint, in pixels.
#[derive(Debug, Clone, PartialEq)]
pub struct Stroke {
    pub tool: Tool,
    pub colour: u32,
    pub points: Vec<Point>,
}

/// `#RRGGBB`.
pub fn parse_colour(s: &str) -> Option<u32> {
    let hex = s.strip_prefix('#')?;
    if hex.len() != 6 || !hex.bytes().all(|b| b.is_ascii_hexdigit()) {
        return None;
    }
    u32::from_str_radix(hex, 16).ok()
}

/// The `points` array of a message, each clamped to 0..1.
pub fn parse_points(v: &Value) -> Vec<Point> {
    let Some(list) = v.as_array() else { return Vec::new() };
    list.iter()
        .filter_map(|p| Some((p.get("x")?.as_f64()?, p.get("y")?.as_f64()?)))
        .filter(|(x, y)| x.is_finite() && y.is_finite())
        .map(|(x, y)| (x.clamp(0.0, 1.0) as f32, y.clamp(0.0, 1.0) as f32))
        .collect()
}

/// Every stroke on the tester's screen, in the order it was begun.
#[derive(Debug, Default, Clone, PartialEq)]
pub struct MarkBoard {
    pub marks: Vec<Mark>,
}

impl MarkBoard {
    /// Applies a `mark.*` message. True when the picture changed.
    pub fn apply(&mut self, message: &Value) -> bool {
        let kind = message["type"].as_str().unwrap_or("");
        let id = message["id"].as_str();
        match (kind, id) {
            ("mark.begin", Some(id)) => {
                let Some(tool) = message["tool"].as_str().and_then(Tool::parse) else { return false };
                let colour = message["color"].as_str().and_then(parse_colour).unwrap_or(DEFAULT_COLOUR);
                let mut points = parse_points(&message["points"]);
                points.truncate(MAX_POINTS_PER_MARK);
                self.marks.retain(|m| m.id != id);
                self.marks.push(Mark { id: id.to_string(), tool, colour, points });
                if self.marks.len() > MAX_MARKS {
                    self.marks.drain(..self.marks.len() - MAX_MARKS);
                }
                true
            }
            ("mark.points", Some(id)) => {
                let Some(mark) = self.marks.iter_mut().find(|m| m.id == id) else { return false };
                let more = parse_points(&message["points"]);
                let room = MAX_POINTS_PER_MARK.saturating_sub(mark.points.len());
                let changed = !more.is_empty();
                mark.points.extend(more.into_iter().take(room));
                changed
            }
            ("mark.erase", Some(id)) => {
                let before = self.marks.len();
                self.marks.retain(|m| m.id != id);
                self.marks.len() != before
            }
            ("mark.clear", _) => {
                let had = !self.marks.is_empty();
                self.marks.clear();
                had
            }
            _ => false,
        }
    }

    /// The board replayed in order for a display of `size` pixels at `scale` pixels per point.
    pub fn strokes(&self, size: (f32, f32), scale: f32) -> Vec<Stroke> {
        let mut out: Vec<Stroke> = Vec::new();
        for mark in &self.marks {
            let points: Vec<Point> = mark.points.iter().map(|p| (p.0 * size.0, p.1 * size.1)).collect();
            match mark.tool {
                Tool::Pointer => {}
                Tool::Eraser => {
                    for p in points {
                        erase(&mut out, p, ERASER_RADIUS * scale, scale);
                    }
                }
                tool => {
                    if !points.is_empty() {
                        out.push(Stroke { tool, colour: mark.colour, points });
                    }
                }
            }
        }
        out
    }
}

/// How wide a stroke is for erasing, in points.
fn line_width(tool: Tool) -> f32 {
    match tool {
        Tool::Highlighter => HIGHLIGHTER_WIDTH,
        Tool::Arrow => ARROW_HEAD,
        _ => PEN_WIDTH,
    }
}

/// Rubs out what is within `radius` of `at`: pen and highlighter lines lose that stretch (splitting in two where it is
/// mid-line), an arrow touched anywhere goes whole.
pub fn erase(strokes: &mut Vec<Stroke>, at: Point, radius: f32, scale: f32) {
    let mut out = Vec::with_capacity(strokes.len());
    for stroke in strokes.drain(..) {
        let reach = radius + line_width(stroke.tool) * scale / 2.0;
        if stroke.tool == Tool::Arrow {
            let ends = [stroke.points[0], stroke.points[stroke.points.len() - 1]];
            if distance_to_segment(at, ends[0], ends[1]) > reach {
                out.push(stroke);
            }
            continue;
        }
        for points in erase_polyline(&stroke.points, at, reach) {
            out.push(Stroke { tool: stroke.tool, colour: stroke.colour, points });
        }
    }
    *strokes = out;
}

/// What is left of a polyline after rubbing out a circle: the runs of points outside it (long segments are filled in
/// first, so a sparse line still breaks where the eraser crossed it).
pub fn erase_polyline(points: &[Point], centre: Point, radius: f32) -> Vec<Vec<Point>> {
    let Some(&first) = points.first() else { return Vec::new() };
    let mut dense = vec![first];
    let step = (radius / 3.0).max(1.0);
    for &p in &points[1..] {
        let last = dense[dense.len() - 1];
        let d = distance(p, last);
        if d > step {
            let count = (d / step) as usize;
            for i in 1..=count {
                let t = i as f32 / (count + 1) as f32;
                dense.push((last.0 + (p.0 - last.0) * t, last.1 + (p.1 - last.1) * t));
            }
        }
        dense.push(p);
    }
    let mut pieces = Vec::new();
    let mut run = Vec::new();
    for &p in &dense {
        if distance(p, centre) <= radius {
            if run.len() > 1 {
                pieces.push(std::mem::take(&mut run));
            }
            run.clear();
        } else {
            run.push(p);
        }
    }
    if run.len() > 1 {
        pieces.push(run);
    }
    // Nothing touched: hand back the original points, not the filled-in ones.
    if pieces.len() == 1 && pieces[0].len() == dense.len() {
        return vec![points.to_vec()];
    }
    pieces
}

pub fn distance(a: Point, b: Point) -> f32 {
    (a.0 - b.0).hypot(a.1 - b.1)
}

fn distance_to_segment(p: Point, a: Point, b: Point) -> f32 {
    let (dx, dy) = (b.0 - a.0, b.1 - a.1);
    let len = dx * dx + dy * dy;
    let t = if len == 0.0 { 0.0 } else { (((p.0 - a.0) * dx + (p.1 - a.1) * dy) / len).clamp(0.0, 1.0) };
    distance(p, (a.0 + t * dx, a.1 + t * dy))
}

/// An arrow from its first to its last point: where the shaft stops, and the head's three corners (tip first).
pub fn arrow(start: Point, end: Point, scale: f32) -> (Point, [Point; 3]) {
    let angle = (end.1 - start.1).atan2(end.0 - start.0);
    let head = ARROW_HEAD * scale;
    let back = |a: f32, l: f32| (end.0 - a.cos() * l, end.1 - a.sin() * l);
    let spread = std::f32::consts::PI / 7.0;
    (back(angle, head * 0.8), [end, back(angle - spread, head), back(angle + spread, head)])
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn begin(id: &str, tool: &str, points: Value) -> Value {
        json!({"type":"mark.begin","id":id,"tool":tool,"color":"#FF3B30","points":points})
    }

    #[test]
    fn the_board_follows_begin_points_erase_and_clear() {
        let mut board = MarkBoard::default();
        assert!(board.apply(&begin("m1", "pen", json!([{"x":0.1,"y":0.2}]))));
        assert!(board.apply(&json!({"type":"mark.points","id":"m1","points":[{"x":1.4,"y":-1.0}]})));
        assert_eq!(board.marks[0].points, vec![(0.1, 0.2), (1.0, 0.0)]);
        assert!(!board.apply(&json!({"type":"mark.points","id":"nope","points":[{"x":0.1,"y":0.1}]})));
        assert!(!board.apply(&json!({"type":"mark.end","id":"m1"})));
        assert!(board.apply(&begin("m2", "arrow", json!([{"x":0,"y":0},{"x":1,"y":1}]))));
        assert!(board.apply(&json!({"type":"mark.erase","id":"m1"})));
        assert_eq!(board.marks.len(), 1);
        assert!(board.apply(&json!({"type":"mark.clear"})));
        assert!(!board.apply(&json!({"type":"mark.clear"})));
    }

    #[test]
    fn strokes_are_in_pixels_and_the_pointer_draws_nothing() {
        let mut board = MarkBoard::default();
        board.apply(&begin("a", "pen", json!([{"x":0.5,"y":0.25},{"x":1,"y":1}])));
        board.apply(&begin("b", "pointer", json!([{"x":0.5,"y":0.5}])));
        let strokes = board.strokes((1000.0, 800.0), 2.0);
        assert_eq!(strokes.len(), 1);
        assert_eq!(strokes[0].points, vec![(500.0, 200.0), (1000.0, 800.0)]);
        assert_eq!(strokes[0].colour, 0xFF3B30);
    }

    #[test]
    fn the_eraser_splits_a_line_and_takes_a_whole_arrow() {
        let mut board = MarkBoard::default();
        board.apply(&begin("a", "pen", json!([{"x":0,"y":0.5},{"x":1,"y":0.5}])));
        board.apply(&begin("b", "arrow", json!([{"x":0.5,"y":0.1},{"x":0.5,"y":0.9}])));
        board.apply(&begin("e", "eraser", json!([{"x":0.5,"y":0.5}])));
        let strokes = board.strokes((1000.0, 1000.0), 1.0);
        assert_eq!(strokes.len(), 2);
        assert!(strokes.iter().all(|s| s.tool == Tool::Pen));
        assert!(strokes[0].points.last().unwrap().0 < 485.0);
        assert!(strokes[1].points[0].0 > 515.0);
    }

    #[test]
    fn an_untouched_line_keeps_its_own_points() {
        let points = vec![(0.0, 0.0), (500.0, 0.0)];
        assert_eq!(erase_polyline(&points, (250.0, 300.0), 16.0), vec![points.clone()]);
    }

    #[test]
    fn an_arrow_head_is_behind_its_tip() {
        let (base, head) = arrow((0.0, 0.0), (100.0, 0.0), 1.0);
        assert!((base.0 - 82.4).abs() < 0.01 && base.1.abs() < 0.01);
        assert_eq!(head[0], (100.0, 0.0));
        assert!(head[1].0 < 100.0 && head[2].0 < 100.0 && head[1].1 * head[2].1 < 0.0);
    }

    #[test]
    fn colours_are_hash_and_six_hex() {
        assert_eq!(parse_colour("#34C759"), Some(0x34C759));
        assert_eq!(parse_colour("34C759"), None);
        assert_eq!(parse_colour("#+4C759"), None);
    }
}
