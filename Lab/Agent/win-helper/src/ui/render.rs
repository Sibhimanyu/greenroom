//! Draws a `Frame` into a premultiplied RGBA bitmap (tiny-skia for shapes, fontdue for text), with no Windows in it:
//! the overlay copies the bitmap into its layered window, and `LAB_RENDER_DIR=... cargo test render` writes the same
//! pictures as PNGs on any OS. Sizes are given in points and multiplied by `scale` (DPI / 96).

use fontdue::{Font, FontSettings};
use tiny_skia::{
    Color, FillRule, LineCap, LineJoin, Paint, Path, PathBuilder, Pixmap, PixmapPaint, Rect, Stroke as SkStroke, Transform,
};

use super::calibration;
use super::cards::{self, palette, Card, PairingCard, PairingPhase};
use super::marks::{self, Tool};
use super::state::{CardView, Frame};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Weight {
    Regular,
    Semibold,
    Bold,
    Mono,
}

/// DESIGN.md's system stack on Windows is Segoe UI; the machine voice is mono. The Mac paths are for the renders.
fn candidates(weight: Weight) -> &'static [&'static str] {
    match weight {
        Weight::Regular => &["C:\\Windows\\Fonts\\segoeui.ttf", "C:\\Windows\\Fonts\\arial.ttf", "/System/Library/Fonts/Supplemental/Arial.ttf"],
        Weight::Semibold => &["C:\\Windows\\Fonts\\seguisb.ttf", "C:\\Windows\\Fonts\\arialbd.ttf", "/System/Library/Fonts/Supplemental/Arial Bold.ttf"],
        Weight::Bold => &["C:\\Windows\\Fonts\\segoeuib.ttf", "C:\\Windows\\Fonts\\arialbd.ttf", "/System/Library/Fonts/Supplemental/Arial Bold.ttf"],
        Weight::Mono => &["C:\\Windows\\Fonts\\consolab.ttf", "C:\\Windows\\Fonts\\courbd.ttf", "/System/Library/Fonts/Supplemental/Courier New Bold.ttf"],
    }
}

/// The faces, loaded once. A face that cannot be read leaves its text out rather than stopping the overlay.
#[derive(Default)]
pub struct Fonts {
    faces: [Option<Font>; 4],
}

impl Fonts {
    pub fn load() -> Fonts {
        let load = |w| {
            candidates(w)
                .iter()
                .find_map(|p| std::fs::read(p).ok())
                .and_then(|bytes| Font::from_bytes(bytes, FontSettings::default()).ok())
        };
        Fonts { faces: [load(Weight::Regular), load(Weight::Semibold), load(Weight::Bold), load(Weight::Mono)] }
    }

    fn face(&self, weight: Weight) -> Option<&Font> {
        self.faces[weight as usize].as_ref().or(self.faces[0].as_ref())
    }

    pub fn width(&self, text: &str, size: f32, weight: Weight) -> f32 {
        let Some(font) = self.face(weight) else { return 0.0 };
        text.chars().map(|c| font.metrics(c, size).advance_width).sum()
    }

    /// Greedy word wrap; `\n` always breaks, and a word wider than the line is cut.
    pub fn wrap(&self, text: &str, size: f32, weight: Weight, max: f32) -> Vec<String> {
        let mut lines = Vec::new();
        for paragraph in text.split('\n') {
            let mut line = String::new();
            for word in paragraph.split(' ') {
                let joined = if line.is_empty() { word.to_string() } else { format!("{line} {word}") };
                if self.width(&joined, size, weight) <= max {
                    line = joined;
                    continue;
                }
                if !line.is_empty() {
                    lines.push(std::mem::take(&mut line));
                }
                for c in word.chars() {
                    line.push(c);
                    if self.width(&line, size, weight) > max && line.chars().count() > 1 {
                        line.pop();
                        lines.push(std::mem::replace(&mut line, c.to_string()));
                    }
                }
            }
            lines.push(line);
        }
        lines
    }

    /// Draws one line with its left edge at `x` and its baseline at `baseline`.
    fn draw(&self, pm: &mut Pixmap, text: &str, x: f32, baseline: f32, size: f32, weight: Weight, rgb: u32, alpha: f32) {
        let Some(font) = self.face(weight) else { return };
        let (width, height) = (pm.width() as i32, pm.height() as i32);
        let mut pen = x;
        for c in text.chars() {
            let (m, coverage) = font.rasterize(c, size);
            let left = pen.round() as i32 + m.xmin;
            let top = baseline.round() as i32 - m.ymin - m.height as i32;
            let data = pm.data_mut();
            for row in 0..m.height as i32 {
                let py = top + row;
                if py < 0 || py >= height {
                    continue;
                }
                for col in 0..m.width as i32 {
                    let px = left + col;
                    if px < 0 || px >= width {
                        continue;
                    }
                    let a = coverage[(row * m.width as i32 + col) as usize] as f32 / 255.0 * alpha;
                    if a <= 0.0 {
                        continue;
                    }
                    let i = ((py * width + px) * 4) as usize;
                    let src = [(rgb >> 16) & 0xFF, (rgb >> 8) & 0xFF, rgb & 0xFF, 255];
                    for (k, s) in src.iter().enumerate() {
                        data[i + k] = (*s as f32 * a + data[i + k] as f32 * (1.0 - a)).round() as u8;
                    }
                }
            }
            pen += m.advance_width;
        }
    }
}

fn paint(rgb: u32, alpha: f32) -> Paint<'static> {
    let mut p = Paint::default();
    p.set_color(Color::from_rgba8((rgb >> 16) as u8, (rgb >> 8) as u8, rgb as u8, (alpha.clamp(0.0, 1.0) * 255.0).round() as u8));
    p.anti_alias = true;
    p
}

fn line_style(width: f32, cap: LineCap) -> SkStroke {
    SkStroke { width, line_cap: cap, line_join: LineJoin::Round, ..SkStroke::default() }
}

fn circle(x: f32, y: f32, r: f32) -> Option<Path> {
    PathBuilder::from_circle(x, y, r.max(0.1))
}

fn rounded(x: f32, y: f32, w: f32, h: f32, r: f32) -> Option<Path> {
    let r = r.min(w / 2.0).min(h / 2.0);
    let k = r * 0.552_284_8;
    let mut b = PathBuilder::new();
    b.move_to(x + r, y);
    b.line_to(x + w - r, y);
    b.cubic_to(x + w - r + k, y, x + w, y + r - k, x + w, y + r);
    b.line_to(x + w, y + h - r);
    b.cubic_to(x + w, y + h - r + k, x + w - r + k, y + h, x + w - r, y + h);
    b.line_to(x + r, y + h);
    b.cubic_to(x + r - k, y + h, x, y + h - r + k, x, y + h - r);
    b.line_to(x, y + r);
    b.cubic_to(x, y + r - k, x + r - k, y, x + r, y);
    b.close();
    b.finish()
}

fn fill(pm: &mut Pixmap, path: Option<Path>, p: &Paint, at: Transform) {
    if let Some(path) = path {
        pm.fill_path(&path, p, FillRule::Winding, at, None);
    }
}

fn stroke(pm: &mut Pixmap, path: Option<Path>, p: &Paint, style: &SkStroke, at: Transform) {
    if let Some(path) = path {
        pm.stroke_path(&path, p, style, at, None);
    }
}

// MARK: - Cards

/// A card laid out: its height and what goes where, in pixels from its top left.
struct Layout {
    height: f32,
    items: Vec<Item>,
}

enum Item {
    Text { text: String, x: f32, baseline: f32, size: f32, weight: Weight, rgb: u32, alpha: f32 },
    Icon { x: f32, y: f32, size: f32 },
    Ring { x: f32, y: f32, radius: f32, fraction: f32 },
    Check { x: f32, y: f32, radius: f32 },
    Cross { x: f32, y: f32, radius: f32 },
}

struct Column<'a> {
    fonts: &'a Fonts,
    scale: f32,
    width: f32,
    y: f32,
    items: Vec<Item>,
}

impl Column<'_> {
    fn inner(&self) -> f32 {
        self.width - 2.0 * cards::PADDING * self.scale
    }

    fn gap(&mut self, points: f32) {
        self.y += points * self.scale;
    }

    /// Centred lines, wrapped to the card.
    fn text(&mut self, text: &str, points: f32, weight: Weight, rgb: u32, alpha: f32) {
        let size = points * self.scale;
        for line in self.fonts.wrap(text, size, weight, self.inner()) {
            let x = (self.width - self.fonts.width(&line, size, weight)) / 2.0;
            self.items.push(Item::Text { text: line, x, baseline: self.y + size * 0.98, size, weight, rgb, alpha });
            self.y += size * 1.32;
        }
    }

    /// One line that shrinks to fit rather than wrap.
    fn fitted(&mut self, text: &str, points: f32, weight: Weight) {
        let size = points * self.scale;
        let wide = self.fonts.width(text, size, weight);
        let size = if wide > self.inner() { size * (self.inner() / wide).max(0.6) } else { size };
        for line in self.fonts.wrap(text, size, weight, self.inner()).into_iter().take(2) {
            let x = (self.width - self.fonts.width(&line, size, weight)) / 2.0;
            self.items.push(Item::Text { text: line, x, baseline: self.y + size * 0.98, size, weight, rgb: palette::WHITE, alpha: 1.0 });
            self.y += size * 1.24;
        }
    }

    fn brand(&mut self) {
        let (icon, gap, size) = (20.0 * self.scale, 8.0 * self.scale, 13.0 * self.scale);
        let wide = icon + gap + self.fonts.width(cards::BRAND_NAME, size, Weight::Semibold);
        let x = (self.width - wide) / 2.0;
        self.items.push(Item::Icon { x, y: self.y, size: icon });
        self.items.push(Item::Text {
            text: cards::BRAND_NAME.into(),
            x: x + icon + gap,
            baseline: self.y + icon * 0.72,
            size,
            weight: Weight::Semibold,
            rgb: palette::WHITE,
            alpha: palette::SECONDARY_ALPHA,
        });
        self.y += icon;
    }

    /// The code is the hero: mono, 72 pt, 3 + 3 with a wide gap, never coloured.
    fn code(&mut self, code: &str) {
        let (a, b) = cards::code_groups(code);
        let mut size = 72.0 * self.scale;
        let mut gap = if b.is_some() { 28.0 * self.scale } else { 0.0 };
        let measure = |size: f32| self.fonts.width(a, size, Weight::Mono) + b.map_or(0.0, |b| self.fonts.width(b, size, Weight::Mono));
        let wide = measure(size) + gap;
        if wide > self.inner() {
            let k = self.inner() / wide;
            size *= k;
            gap *= k;
        }
        let mut x = (self.width - measure(size) - gap) / 2.0;
        let baseline = self.y + size * 0.82;
        for group in [Some(a), b].into_iter().flatten() {
            self.items.push(Item::Text { text: group.into(), x, baseline, size, weight: Weight::Mono, rgb: palette::WHITE, alpha: 1.0 });
            x += self.fonts.width(group, size, Weight::Mono) + gap;
        }
        self.y += 72.0 * self.scale * 1.1;
    }
}

fn waiting(col: &mut Column, p: &PairingCard, seconds_left: i64) {
    col.gap(16.0);
    col.text(cards::PAIRING_TITLE, 20.0, Weight::Semibold, palette::WHITE, 1.0);
    col.gap(8.0);
    col.text(&cards::instruction(&p.host_name), 15.0, Weight::Regular, palette::WHITE, palette::SECONDARY_ALPHA);
    col.gap(16.0);
    col.code(&p.code);
    col.gap(4.0);
    // The amber line has its place whether or not it shows, so the card keeps its height.
    match p.tries_left {
        Some(n) => col.text(&cards::wrong_code_line(n), 13.0, Weight::Semibold, palette::AMBER, 1.0),
        None => col.gap(13.0 * 1.32),
    }
    col.gap(16.0);
    col.text(cards::HINT, 13.0, Weight::Regular, palette::WHITE, palette::SECONDARY_ALPHA);
    col.gap(8.0);
    let (size, ring, gap) = (13.0 * col.scale, 16.0 * col.scale, 8.0 * col.scale);
    let label = format!("Expires in {}", cards::countdown(seconds_left));
    let wide = ring + gap + col.fonts.width(&label, size, Weight::Regular);
    let x = (col.width - wide) / 2.0;
    col.items.push(Item::Ring { x: x + ring / 2.0, y: col.y + ring / 2.0, radius: ring / 2.0 - col.scale, fraction: cards::ring_fraction(seconds_left) });
    col.items.push(Item::Text {
        text: label,
        x: x + ring + gap,
        baseline: col.y + size * 0.98,
        size,
        weight: Weight::Regular,
        rgb: palette::WHITE,
        alpha: palette::SECONDARY_ALPHA,
    });
    col.y += ring;
}

fn layout(view: &CardView, fonts: &Fonts, scale: f32, width: f32) -> Layout {
    let mut col = Column { fonts, scale, width, y: cards::PADDING * scale, items: Vec::new() };
    col.brand();
    match &view.card {
        Card::Pairing(p) if p.phase == PairingPhase::Waiting => waiting(&mut col, p, view.seconds_left),
        Card::Pairing(p) => {
            // The ended card sits in the middle of the waiting card's space, so the card does not jump.
            let mut full = Column { fonts, scale, width, y: col.y, items: Vec::new() };
            waiting(&mut full, p, 0);
            let paired = p.phase == PairingPhase::Paired;
            let mut body = Column { fonts, scale, width, y: 0.0, items: Vec::new() };
            let radius = 28.0 * scale;
            body.items.push(if paired { Item::Check { x: width / 2.0, y: radius, radius } } else { Item::Cross { x: width / 2.0, y: radius, radius } });
            body.y = 2.0 * radius;
            body.gap(16.0);
            let line = if paired { cards::paired_line(&p.host_name) } else { cards::CLOSED_LINE.into() };
            body.text(&line, 20.0, Weight::Semibold, palette::WHITE, 1.0);
            body.gap(8.0);
            let note = if paired { cards::PAIRED_NOTE } else { cards::CLOSED_NOTE };
            body.text(note, 15.0, Weight::Regular, palette::WHITE, palette::SECONDARY_ALPHA);
            let top = col.y + ((full.y - col.y - body.y) / 2.0).max(16.0 * scale);
            col.items.extend(body.items.into_iter().map(|i| moved(i, top)));
            col.y = full.y.max(top + body.y);
        }
        Card::Identify { device_name, tester_label } => {
            col.gap(16.0);
            col.fitted(device_name, 44.0, Weight::Bold);
            if !tester_label.is_empty() {
                col.gap(4.0);
                col.text(tester_label, 17.0, Weight::Semibold, palette::WHITE, 1.0);
            }
            col.gap(12.0);
            col.text(cards::IDENTIFY_NOTE, 13.0, Weight::Regular, palette::WHITE, palette::SECONDARY_ALPHA);
        }
        Card::Setup(s) => {
            col.gap(16.0);
            col.fitted(&s.name, 28.0, Weight::Semibold);
            col.gap(8.0);
            let status = if s.paired { cards::SETUP_PAIRED } else { cards::SETUP_NOT_PAIRED };
            col.text(status, 15.0, Weight::Regular, palette::WHITE, palette::SECONDARY_ALPHA);
            if let Some(step) = s.privacy_step() {
                col.gap(16.0);
                col.text(step, 13.0, Weight::Semibold, palette::AMBER, 1.0);
            }
        }
        Card::CalibrationIntro { seconds_left, can_skip } => {
            col.gap(16.0);
            col.text(calibration::INTRO_TITLE, 20.0, Weight::Semibold, palette::WHITE, 1.0);
            col.gap(8.0);
            col.text(calibration::INTRO_BODY, 15.0, Weight::Regular, palette::WHITE, palette::SECONDARY_ALPHA);
            col.gap(16.0);
            col.text(&seconds_left.to_string(), 64.0, Weight::Mono, palette::WHITE, 1.0);
            col.gap(8.0);
            if *can_skip {
                col.text(calibration::SKIP_HINT, 13.0, Weight::Regular, palette::WHITE, palette::SECONDARY_ALPHA);
            } else {
                col.gap(13.0 * 1.32);
            }
        }
        Card::CalibrationDone => {
            col.gap(24.0);
            let radius = 24.0 * scale;
            col.items.push(Item::Check { x: width / 2.0, y: col.y + radius, radius });
            col.y += 2.0 * radius;
            col.gap(12.0);
            col.text(calibration::DONE_LINE, 20.0, Weight::Semibold, palette::WHITE, 1.0);
        }
    }
    Layout { height: col.y + cards::PADDING * scale, items: col.items }
}

fn moved(item: Item, dy: f32) -> Item {
    match item {
        Item::Text { text, x, baseline, size, weight, rgb, alpha } => Item::Text { text, x, baseline: baseline + dy, size, weight, rgb, alpha },
        Item::Icon { x, y, size } => Item::Icon { x, y: y + dy, size },
        Item::Ring { x, y, radius, fraction } => Item::Ring { x, y: y + dy, radius, fraction },
        Item::Check { x, y, radius } => Item::Check { x, y: y + dy, radius },
        Item::Cross { x, y, radius } => Item::Cross { x, y: y + dy, radius },
    }
}

/// Room around a card for its shadow, in points.
const SHADOW: f32 = 48.0;

/// The card on its own bitmap, with its shadow; `SHADOW` points of margin on every side.
fn card_bitmap(view: &CardView, fonts: &Fonts, scale: f32, width: f32) -> Option<Pixmap> {
    let layout = layout(view, fonts, scale, width);
    let m = (SHADOW * scale).round();
    let (w, h) = (width.ceil(), layout.height.ceil());
    let mut pm = Pixmap::new((w + 2.0 * m) as u32, (h + 2.0 * m) as u32)?;
    let at = Transform::from_translate(m, m);
    let radius = cards::RADIUS * scale;

    // A soft shadow: rounded rects stacked outwards.
    for i in (1..=16).rev() {
        let s = i as f32 * 2.0 * scale;
        let drop = (4.0 + i as f32 * 0.4) * scale;
        fill(&mut pm, rounded(-s, -s + drop, w + 2.0 * s, h + 2.0 * s, radius + s), &paint(0, 0.018), at);
    }
    fill(&mut pm, rounded(0.0, 0.0, w, h, radius), &paint(palette::CARD, palette::CARD_ALPHA), at);
    stroke(&mut pm, rounded(0.5, 0.5, w - 1.0, h - 1.0, radius), &paint(palette::WHITE, 0.18), &line_style(scale.max(1.0), LineCap::Butt), at);

    for item in layout.items {
        match item {
            Item::Text { text, x, baseline, size, weight, rgb, alpha } => fonts.draw(&mut pm, &text, x + m, baseline + m, size, weight, rgb, alpha),
            Item::Icon { x, y, size } => {
                if let Ok(icon) = Pixmap::decode_png(include_bytes!("assets/lab-icon.png")) {
                    let k = size / icon.width() as f32;
                    let p = PixmapPaint { quality: tiny_skia::FilterQuality::Bicubic, ..PixmapPaint::default() };
                    pm.draw_pixmap(0, 0, icon.as_ref(), &p, Transform::from_row(k, 0.0, 0.0, k, x + m, y + m), None);
                }
            }
            Item::Ring { x, y, radius, fraction } => {
                let style = line_style(2.5 * scale, LineCap::Round);
                stroke(&mut pm, circle(x, y, radius), &paint(palette::WHITE, palette::RING_TRACK_ALPHA), &style, at);
                let steps = (fraction * 48.0).ceil() as usize;
                if steps > 0 {
                    let mut b = PathBuilder::new();
                    for i in 0..=steps {
                        let a = -std::f32::consts::FRAC_PI_2 + std::f32::consts::TAU * fraction * i as f32 / steps as f32;
                        let p = (x + a.cos() * radius, y + a.sin() * radius);
                        if i == 0 {
                            b.move_to(p.0, p.1);
                        } else {
                            b.line_to(p.0, p.1);
                        }
                    }
                    stroke(&mut pm, b.finish(), &paint(palette::LIME, 1.0), &style, at);
                }
            }
            Item::Check { x, y, radius } => {
                // Lime is a fill here, with a deep tick on it.
                fill(&mut pm, circle(x, y, radius), &paint(palette::LIME, 1.0), at);
                let mut b = PathBuilder::new();
                b.move_to(x - radius * 0.42, y + radius * 0.02);
                b.line_to(x - radius * 0.12, y + radius * 0.32);
                b.line_to(x + radius * 0.44, y - radius * 0.3);
                stroke(&mut pm, b.finish(), &paint(palette::DEEP, 1.0), &line_style(radius * 0.17, LineCap::Round), at);
            }
            Item::Cross { x, y, radius } => {
                let p = paint(palette::WHITE, palette::SECONDARY_ALPHA);
                let style = line_style(2.5 * scale, LineCap::Round);
                stroke(&mut pm, circle(x, y, radius - scale), &p, &style, at);
                let d = radius * 0.3;
                let mut b = PathBuilder::new();
                b.move_to(x - d, y - d);
                b.line_to(x + d, y + d);
                b.move_to(x + d, y - d);
                b.line_to(x - d, y + d);
                stroke(&mut pm, b.finish(), &p, &style, at);
            }
        }
    }
    Some(pm)
}

/// Where a card goes: centred on the display.
struct Placed {
    pixmap: Pixmap,
    x: f32,
    y: f32,
    alpha: f32,
    zoom: f32,
}

fn place(view: &CardView, fonts: &Fonts, scale: f32, display: (f32, f32)) -> Option<Placed> {
    let width = (cards::MAX_WIDTH * scale).min((display.0 - 2.0 * cards::DISPLAY_MARGIN * scale).max(200.0)).round();
    let pixmap = card_bitmap(view, fonts, scale, width)?;
    let x = ((display.0 - pixmap.width() as f32) / 2.0 + view.dx * scale).round();
    let y = ((display.1 - pixmap.height() as f32) / 2.0).round();
    Some(Placed { pixmap, x, y, alpha: view.alpha, zoom: view.scale })
}

// MARK: - The frame

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PixelRect {
    pub x: i32,
    pub y: i32,
    pub width: u32,
    pub height: u32,
}

/// Grows to hold everything that will be drawn.
#[derive(Default)]
struct Extent(Option<(f32, f32, f32, f32)>);

impl Extent {
    fn add(&mut self, x0: f32, y0: f32, x1: f32, y1: f32) {
        self.0 = Some(match self.0 {
            None => (x0, y0, x1, y1),
            Some(e) => (e.0.min(x0), e.1.min(y0), e.2.max(x1), e.3.max(y1)),
        });
    }

    fn around(&mut self, p: (f32, f32), r: f32) {
        self.add(p.0 - r, p.1 - r, p.0 + r, p.1 + r);
    }
}

/// The frame as one bitmap and where it goes on a display of `display` pixels: only as large as what is on it, so a
/// card or a dot costs little. `None` when there is nothing to show.
pub fn render(frame: &Frame, display: (u32, u32), scale: f32, fonts: &Fonts) -> Option<(PixelRect, Pixmap)> {
    let size = (display.0 as f32, display.1 as f32);
    let strokes = frame.marks.strokes(size, scale);
    let placed: Vec<Placed> = frame.cards.iter().filter_map(|c| place(c, fonts, scale, size)).collect();

    let mut extent = Extent::default();
    if frame.dim > 0.0 || frame.dot.is_some() {
        extent.add(0.0, 0.0, size.0, size.1);
    }
    for s in &strokes {
        for &p in &s.points {
            extent.around(p, 40.0 * scale);
        }
    }
    for d in frame.pointer.head.iter().chain(&frame.pointer.trail) {
        extent.around((d.x as f32 * size.0, d.y as f32 * size.1), 24.0 * scale);
    }
    for r in &frame.pointer.ripples {
        extent.around((r.x as f32 * size.0, r.y as f32 * size.1), 50.0 * scale);
    }
    for c in &placed {
        extent.add(c.x, c.y, c.x + c.pixmap.width() as f32, c.y + c.pixmap.height() as f32);
    }

    let (x0, y0, x1, y1) = extent.0?;
    let (x0, y0) = (x0.floor().max(0.0), y0.floor().max(0.0));
    let (x1, y1) = (x1.ceil().min(size.0), y1.ceil().min(size.1));
    if x1 <= x0 || y1 <= y0 {
        return None;
    }
    let rect = PixelRect { x: x0 as i32, y: y0 as i32, width: (x1 - x0) as u32, height: (y1 - y0) as u32 };
    let mut pm = Pixmap::new(rect.width, rect.height)?;
    let at = Transform::from_translate(-x0, -y0);

    draw_marks(&mut pm, &strokes, scale, at);
    draw_pointer(&mut pm, frame, size, scale, at);
    if frame.dim > 0.0 {
        if let Some(all) = Rect::from_xywh(0.0, 0.0, size.0, size.1) {
            pm.fill_rect(all, &paint(0, frame.dim), at, None);
        }
    }
    draw_dot(&mut pm, frame, size, scale, fonts, (x0, y0), at);
    for c in placed {
        // Scale about the card's middle.
        let (w, h) = (c.pixmap.width() as f32, c.pixmap.height() as f32);
        let k = c.zoom;
        let t = Transform::from_row(k, 0.0, 0.0, k, c.x - x0 + w * (1.0 - k) / 2.0, c.y - y0 + h * (1.0 - k) / 2.0);
        let quality = if k == 1.0 { tiny_skia::FilterQuality::Nearest } else { tiny_skia::FilterQuality::Bilinear };
        pm.draw_pixmap(0, 0, c.pixmap.as_ref(), &PixmapPaint { opacity: c.alpha, quality, ..PixmapPaint::default() }, t, None);
    }
    Some((rect, pm))
}

fn polyline(points: &[(f32, f32)]) -> Option<Path> {
    let mut b = PathBuilder::new();
    let first = *points.first()?;
    b.move_to(first.0, first.1);
    if points.len() == 1 {
        // A single point still shows, as a dot the width of the line.
        b.line_to(first.0 + 0.01, first.1);
    } else {
        // Midpoint curves: a smooth line through the drag.
        for pair in points.windows(2) {
            let (a, p) = (pair[0], pair[1]);
            let mid = ((a.0 + p.0) / 2.0, (a.1 + p.1) / 2.0);
            b.cubic_to(a.0, a.1, a.0, a.1, mid.0, mid.1);
        }
        let last = points[points.len() - 1];
        b.line_to(last.0, last.1);
    }
    b.finish()
}

fn draw_marks(pm: &mut Pixmap, strokes: &[marks::Stroke], scale: f32, at: Transform) {
    for s in strokes {
        match s.tool {
            Tool::Pen => stroke(pm, polyline(&s.points), &paint(s.colour, 1.0), &line_style(marks::PEN_WIDTH * scale, LineCap::Round), at),
            Tool::Highlighter => stroke(
                pm,
                polyline(&s.points),
                &paint(s.colour, marks::HIGHLIGHTER_ALPHA),
                &line_style(marks::HIGHLIGHTER_WIDTH * scale, LineCap::Square),
                at,
            ),
            Tool::Arrow => {
                let (start, end) = (s.points[0], s.points[s.points.len() - 1]);
                let (base, head) = marks::arrow(start, end, scale);
                let shaft = || polyline(&[start, base]);
                let tip = || {
                    let mut b = PathBuilder::new();
                    b.move_to(head[0].0, head[0].1);
                    b.line_to(head[1].0, head[1].1);
                    b.line_to(head[2].0, head[2].1);
                    b.close();
                    b.finish()
                };
                // A thin dark edge keeps light colours readable on any screen.
                let edge = paint(0, 0.25);
                let under = at.pre_translate(0.0, scale);
                stroke(pm, shaft(), &edge, &line_style((marks::ARROW_SHAFT + 2.5) * scale, LineCap::Round), under);
                stroke(pm, tip(), &edge, &line_style(2.5 * scale, LineCap::Round), under);
                stroke(pm, shaft(), &paint(s.colour, 1.0), &line_style(marks::ARROW_SHAFT * scale, LineCap::Round), at);
                fill(pm, tip(), &paint(s.colour, 1.0), at);
            }
            Tool::Pointer | Tool::Eraser => {}
        }
    }
}

/// A lime dot with a white edge and a thin dark one outside it, so it shows on a white page as well as a dark one.
fn draw_pointer(pm: &mut Pixmap, frame: &Frame, size: (f32, f32), scale: f32, at: Transform) {
    const DOT: f32 = 8.0;
    let on = |x: f64, y: f64| (x as f32 * size.0, y as f32 * size.1);
    for pair in frame.pointer.trail.windows(2) {
        let (a, b) = (pair[0], pair[1]);
        let alpha = 0.85 * (a.alpha as f32).sqrt();
        let width = (4.0 + 8.0 * b.alpha as f32) * scale;
        stroke(pm, polyline(&[on(a.x, a.y), on(b.x, b.y)]), &paint(palette::LIME, alpha), &line_style(width, LineCap::Round), at);
    }
    for r in &frame.pointer.ripples {
        let fade = 1.0 - r.progress as f32;
        let p = on(r.x, r.y);
        let ring = |w: f32, pm: &mut Pixmap, c: &Paint| {
            stroke(pm, circle(p.0, p.1, (10.0 + 34.0 * r.progress as f32) * scale), c, &line_style(w * scale, LineCap::Butt), at)
        };
        ring(5.0, pm, &paint(0, 0.25 * fade));
        ring(3.0, pm, &paint(palette::LIME, fade));
    }
    let Some(head) = frame.pointer.head else { return };
    let (p, alpha) = (on(head.x, head.y), head.alpha as f32);
    fill(pm, circle(p.0, p.1, 18.0 * scale), &paint(palette::LIME, 0.28 * alpha), at);
    stroke(pm, circle(p.0, p.1, (DOT + 2.0) * scale), &paint(0, 0.4 * alpha), &line_style(1.5 * scale, LineCap::Butt), at);
    fill(pm, circle(p.0, p.1, DOT * scale), &paint(palette::LIME, alpha), at);
    stroke(pm, circle(p.0, p.1, DOT * scale), &paint(palette::WHITE, alpha), &line_style(2.0 * scale, LineCap::Butt), at);
}

fn draw_dot(pm: &mut Pixmap, frame: &Frame, size: (f32, f32), scale: f32, fonts: &Fonts, origin: (f32, f32), at: Transform) {
    let Some(dot) = frame.dot else { return };
    let (x, y) = (dot.x as f32 * size.0, dot.y as f32 * size.1);
    let lime = calibration::DOT_DIAMETER / 2.0 * scale;
    let ring = lime + calibration::DOT_RING * scale;
    fill(pm, circle(x, y, ring + calibration::DOT_HALO * scale), &paint(palette::LIME, calibration::DOT_HALO_ALPHA), at);
    fill(pm, circle(x, y, ring), &paint(palette::DEEP, 1.0), at);
    fill(pm, circle(x, y, lime), &paint(palette::LIME, 1.0), at);
    fill(pm, circle(x, y, calibration::centre_diameter(dot.progress) / 2.0 * scale), &paint(palette::WHITE, 1.0), at);
    let text = calibration::counter_line(dot.index, dot.total, frame.can_skip, dot.lead_in);
    let px = 15.0 * scale;
    let left = (size.0 - fonts.width(&text, px, Weight::Semibold)) / 2.0;
    fonts.draw(pm, &text, left - origin.0, size.1 - 24.0 * scale - origin.1, px, Weight::Semibold, palette::WHITE, palette::SECONDARY_ALPHA);
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::ui::state::{Env, UiState};
    use crate::ui::UiCmd;
    use serde_json::json;

    const DISPLAY: (u32, u32) = (1440, 900);

    fn env(now: f64) -> Env {
        Env { now, unix: 1000.0, agent_us: Some(0), can_skip: true, ..Env::default() }
    }

    fn scenes() -> Vec<(&'static str, Frame)> {
        let pairing = |update: Option<&str>| {
            let mut s = UiState::default();
            s.handle(UiCmd::PairingShow { code: "482913".into(), host_name: "Sibhi's Mac".into(), expires_at: 1292 }, &env(1.0));
            if let Some(state) = update {
                s.handle(UiCmd::PairingUpdate { state: state.into(), tries_left: Some(2) }, &env(2.0));
            }
            s.frame(&env(3.0))
        };
        let one = |cmd: UiCmd, env: Env, later: f64| {
            let mut s = UiState::default();
            s.handle(cmd, &env);
            // In steps, as the overlay's timer does, so fades have finished.
            let mut at = env;
            while at.now < env.now + later {
                at.now += 0.1;
                s.tick(&at);
            }
            s.frame(&at)
        };
        let calibrate = || {
            UiCmd::Host(json!({"type":"gaze.calibrate","calibration_id":"g","points":[{"x":0.5,"y":0.5},{"x":0.92,"y":0.08}],"dwell_ms":1500}))
        };

        let mut marks = UiState::default();
        let ring: Vec<_> = (0..=40).map(|i| {
            let a = i as f64 / 40.0 * std::f64::consts::TAU;
            json!({"x":0.24 + 0.07 * a.cos(),"y":0.30 + 0.06 * a.sin()})
        }).collect();
        for m in [
            json!({"type":"mark.begin","id":"a","tool":"pen","color":"#FF3B30","points":ring}),
            json!({"type":"mark.begin","id":"b","tool":"arrow","color":"#FF3B30","points":[{"x":0.45,"y":0.45},{"x":0.33,"y":0.34}]}),
            json!({"type":"mark.begin","id":"c","tool":"highlighter","color":"#FFCC00","points":[{"x":0.12,"y":0.62},{"x":0.42,"y":0.62}]}),
        ] {
            marks.handle(UiCmd::Host(m), &env(1.0));
        }
        for i in 0..9 {
            let t = 2.0 + i as f64 * 0.03;
            marks.handle(UiCmd::Host(json!({"type":"pointer.move","x":0.56 + i as f64 * 0.012,"y":0.56 - i as f64 * 0.008})), &env(t));
        }
        marks.handle(UiCmd::Host(json!({"type":"pointer.click","x":0.66,"y":0.49})), &env(2.26));

        vec![
            ("pairing", pairing(None)),
            ("pairing-wrong-code", pairing(Some("wrong_code"))),
            ("pairing-paired", pairing(Some("paired"))),
            ("pairing-closed", pairing(Some("closed"))),
            ("identify", one(UiCmd::Identify { device_name: "Lab-04".into(), tester_label: Some("Tester 2".into()) }, env(1.0), 0.5)),
            ("setup-denied", one(UiCmd::SetupShow, Env { agent_us: None, camera_denied: true, mic_denied: true, ..env(1.0) }, 0.5)),
            ("calibration-intro", one(calibrate(), env(1.0), 0.5)),
            ("calibration-dot", one(calibrate(), env(1.0), 4.5)),
            ("marks-and-pointer", marks.frame(&env(2.42))),
        ]
    }

    #[test]
    fn every_scene_draws_inside_the_display() {
        let fonts = Fonts::load();
        let dir = std::env::var_os("LAB_RENDER_DIR").map(std::path::PathBuf::from);
        for (name, frame) in scenes() {
            let (rect, pm) = render(&frame, DISPLAY, 1.0, &fonts).unwrap_or_else(|| panic!("{name} drew nothing"));
            assert!(rect.x >= 0 && rect.y >= 0 && rect.x as u32 + rect.width <= DISPLAY.0 && rect.y as u32 + rect.height <= DISPLAY.1, "{name}: {rect:?}");
            assert!(pm.pixels().iter().any(|p| p.alpha() > 0), "{name} is blank");
            if let Some(dir) = &dir {
                // Over a light desktop with a white window, the hardest case.
                let mut shot = Pixmap::new(DISPLAY.0, DISPLAY.1).unwrap();
                shot.fill(Color::from_rgba8(0xBF, 0xD7, 0xF2, 255));
                fill(&mut shot, rounded(200.0, 110.0, 1040.0, 680.0, 10.0), &paint(0xFFFFFF, 1.0), Transform::identity());
                shot.draw_pixmap(rect.x, rect.y, pm.as_ref(), &PixmapPaint::default(), Transform::identity(), None);
                shot.save_png(dir.join(format!("{name}.png"))).unwrap();
            }
        }
    }

    #[test]
    fn a_small_thing_makes_a_small_window_and_nothing_makes_none() {
        let mut s = UiState::default();
        let fonts = Fonts::default();
        assert!(render(&s.frame(&env(1.0)), DISPLAY, 1.0, &fonts).is_none());
        s.handle(UiCmd::Host(json!({"type":"pointer.move","x":0.5,"y":0.5})), &env(1.0));
        let (rect, _) = render(&s.frame(&env(1.0)), DISPLAY, 2.0, &fonts).unwrap();
        assert_eq!((rect.x, rect.y, rect.width, rect.height), (672, 402, 96, 96));
    }

    #[test]
    fn long_words_wrap_without_looping() {
        let fonts = Fonts::load();
        if fonts.faces[0].is_none() {
            return;
        }
        let lines = fonts.wrap(&"x".repeat(100), 15.0, Weight::Regular, 100.0);
        assert!(lines.len() > 1 && lines.concat().len() == 100);
    }
}
