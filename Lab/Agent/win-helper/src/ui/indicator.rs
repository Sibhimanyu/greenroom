//! What the tester's notification-area icon says and looks like (CR35), on any OS. The words are the Mac helper's
//! (`helper/Sources/Rules/HelperIndicatorRules.swift`). Never a name, a task or a label.

use tiny_skia::{FillRule, Paint, PathBuilder, Pixmap, Stroke, Transform};

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Indicator {
    pub recording: bool,
    /// What is captured now, and of that what a recording leaves out.
    pub streams: Vec<String>,
    pub unrecorded: Vec<String>,
}

impl Indicator {
    /// `None` for the state "none".
    pub fn from_message(state: &str, streams: Vec<String>, unrecorded: Vec<String>) -> Option<Indicator> {
        matches!(state, "watched" | "recording").then(|| Indicator { recording: state == "recording", streams, unrecorded })
    }

    pub fn title(&self) -> &'static str {
        if self.recording {
            "Recording"
        } else {
            "Watched"
        }
    }

    pub fn line(&self) -> String {
        let seen = if self.recording { &self.unrecorded } else { &self.streams };
        let recorded: Vec<&String> = self.streams.iter().filter(|s| self.recording && !self.unrecorded.contains(s)).collect();
        // Pictures are seen, sound is heard.
        let senses: Vec<String> = [("see", ["screen", "camera"]), ("hear", ["mic", "sound"])]
            .iter()
            .filter_map(|(verb, kinds)| list(&seen.iter().filter(|s| kinds.contains(&s.as_str())).collect::<Vec<_>>()).map(|what| format!("{verb} your {what}")))
            .collect();
        let watching = (!senses.is_empty()).then(|| format!("The test team can {}", senses.join(", and ")));
        match (list(&recorded), watching) {
            (Some(what), watching) => {
                let verb = if recorded.len() == 1 { "is" } else { "are" };
                let also = watching.map(|w| format!(". {w}")).unwrap_or_default();
                format!("Your {what} {verb} being recorded{also}")
            }
            (None, Some(watching)) => watching,
            (None, None) => "A test session is on".into(),
        }
    }

    /// The icon has no menu: its tooltip is the whole of it (Windows keeps 127 characters).
    pub fn tooltip(&self) -> String {
        format!("{}. {}", self.title(), self.line())
    }
}

fn list(streams: &[&String]) -> Option<String> {
    let words: Vec<&str> = streams
        .iter()
        .filter_map(|s| match s.as_str() {
            "screen" => Some("screen"),
            "camera" => Some("camera"),
            "mic" => Some("microphone"),
            "sound" => Some("computer sound"),
            _ => None,
        })
        .collect();
    let (last, rest) = words.split_last()?;
    Some(if rest.is_empty() { last.to_string() } else { format!("{} and {last}", rest.join(", ")) })
}

/// The icon, `size` pixels square: a red dot, or a white eye on a dark disc so that it shows on a light and a dark
/// taskbar. Premultiplied RGBA.
pub fn icon(recording: bool, size: u32) -> Option<Pixmap> {
    let mut map = Pixmap::new(size, size)?;
    // Drawn on a 16 by 16 grid.
    let scale = Transform::from_scale(size as f32 / 16.0, size as f32 / 16.0);
    let mut paint = Paint { anti_alias: true, ..Paint::default() };
    let circle = |x: f32, y: f32, r: f32| PathBuilder::from_circle(x, y, r);
    if recording {
        paint.set_color_rgba8(0xD9, 0x2D, 0x20, 255);
        map.fill_path(&circle(8.0, 8.0, 5.5)?, &paint, FillRule::Winding, scale, None);
        return Some(map);
    }
    paint.set_color_rgba8(0x1E, 0x21, 0x27, 255);
    map.fill_path(&circle(8.0, 8.0, 8.0)?, &paint, FillRule::Winding, scale, None);
    paint.set_color_rgba8(255, 255, 255, 255);
    let mut eye = PathBuilder::new();
    eye.move_to(2.0, 8.0);
    eye.quad_to(8.0, 1.5, 14.0, 8.0);
    eye.quad_to(8.0, 14.5, 2.0, 8.0);
    eye.close();
    map.stroke_path(&eye.finish()?, &paint, &Stroke { width: 1.3, ..Stroke::default() }, scale, None);
    map.fill_path(&circle(8.0, 8.0, 2.2)?, &paint, FillRule::Winding, scale, None);
    Some(map)
}

/// Whether a point is on the icon's rectangle (left, top, right, bottom).
pub fn covers(rect: (i32, i32, i32, i32), x: i32, y: i32) -> bool {
    x >= rect.0 && y >= rect.1 && x < rect.2 && y < rect.3
}

#[cfg(test)]
mod tests {
    use super::*;

    fn of(state: &str, streams: &[&str], unrecorded: &[&str]) -> Indicator {
        let own = |a: &[&str]| a.iter().map(|s| s.to_string()).collect();
        Indicator::from_message(state, own(streams), own(unrecorded)).unwrap()
    }

    #[test]
    fn the_words_are_the_macs() {
        assert_eq!(of("recording", &["screen", "camera", "mic"], &[]).line(), "Your screen, camera and microphone are being recorded");
        assert_eq!(of("recording", &["screen"], &[]).line(), "Your screen is being recorded");
        assert_eq!(of("watched", &["screen", "camera", "mic", "sound"], &[]).line(), "The test team can see your screen and camera, and hear your microphone and computer sound");
        assert_eq!(of("recording", &["screen", "camera", "mic"], &["camera"]).line(), "Your screen and microphone are being recorded. The test team can see your camera");
        assert_eq!(of("recording", &["camera"], &["camera"]).line(), "The test team can see your camera");
        assert_eq!(of("watched", &[], &[]).tooltip(), "Watched. A test session is on");
        assert!(Indicator::from_message("none", vec![], vec![]).is_none());
    }

    #[test]
    fn every_tooltip_fits() {
        let all = ["screen", "camera", "mic", "sound"];
        for bits in 0..256u32 {
            let streams: Vec<&str> = all.iter().enumerate().filter(|(i, _)| bits & 1 << i != 0).map(|(_, s)| *s).collect();
            let left_out: Vec<&str> = all.iter().enumerate().filter(|(i, _)| bits & 1 << i != 0 && bits & 1 << (i + 4) != 0).map(|(_, s)| *s).collect();
            for state in ["watched", "recording"] {
                let tooltip = of(state, &streams, &left_out).tooltip();
                assert!(tooltip.encode_utf16().count() <= 127, "{tooltip}");
            }
        }
    }

    #[test]
    fn the_icons_draw_and_a_point_is_on_or_off() {
        let dot = icon(true, 32).unwrap();
        assert_eq!(dot.pixel(16, 16).map(|p| (p.red(), p.alpha())), Some((0xD9, 255)));
        assert_eq!(dot.pixel(0, 0).map(|p| p.alpha()), Some(0));
        let eye = icon(false, 32).unwrap();
        assert_eq!(eye.pixel(16, 16).map(|p| p.red()), Some(255));
        // For a look: GRLAB_RENDER_DIR=… cargo test the_icons_draw
        if let Some(dir) = std::env::var_os("GRLAB_RENDER_DIR") {
            let mut sheet = Pixmap::new(160, 48).unwrap();
            for (x, shade) in [(0, 0xF3u8), (80, 0x20)] {
                let mut paint = Paint::default();
                paint.set_color_rgba8(shade, shade, shade, 255);
                sheet.fill_rect(tiny_skia::Rect::from_xywh(x as f32, 0.0, 80.0, 48.0).unwrap(), &paint, Transform::identity(), None);
                for (at, map) in [(8, &dot), (48, &eye)] {
                    sheet.draw_pixmap(x + at, 8, map.as_ref(), &Default::default(), Transform::identity(), None);
                }
            }
            sheet.save_png(std::path::Path::new(&dir).join("windows-icons.png")).unwrap();
        }
        assert!(covers((10, 10, 34, 34), 10, 33) && !covers((10, 10, 34, 34), 34, 20));
    }
}
