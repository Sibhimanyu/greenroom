//! `control.click|move|scroll|key` as plain actions (testable anywhere), and `SendInput` to carry them out.

use serde_json::Value;

use super::keys;

/// Marks what this helper posts, so its own input is never logged as the tester's ("LAB1", as on the Mac).
pub const MARKER: usize = 0x4C41_4231;
pub const WHEEL_DELTA: i32 = 120;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Button {
    Left,
    Right,
    Middle,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Action {
    /// 0..1 of the captured display.
    Move { x: f64, y: f64 },
    Button { button: Button, down: bool },
    /// `SendInput` wheel data: positive vertical scrolls up, positive horizontal right.
    Wheel { vertical: i32, horizontal: i32 },
    Key { vk: u16, extended: bool, down: bool },
    /// One UTF-16 unit typed as itself, whatever the keyboard layout.
    Unicode { unit: u16, down: bool },
}

/// A rectangle of the virtual desktop, in physical pixels.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Area {
    pub left: i32,
    pub top: i32,
    pub width: i32,
    pub height: i32,
}

/// 0..1 on `display` to `MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK` coordinates (0..65535 across `desktop`).
pub fn absolute(x: f64, y: f64, display: Area, desktop: Area) -> (i32, i32) {
    let axis = |unit: f64, start: i32, length: i32, origin: i32, whole: i32| {
        let unit = if unit.is_finite() { unit.clamp(0.0, 1.0) } else { 0.0 };
        // One pixel inside the far edge, so the pointer stays on this display.
        let pixel = (start - origin) as i64 + ((unit * length as f64) as i64).min(length as i64 - 1).max(0);
        // The middle of the pixel, which Windows' own rounding brings back to the same pixel.
        ((pixel * 65536 + 32768) / whole.max(1) as i64).clamp(0, 65535) as i32
    };
    (
        axis(x, display.left, display.width, desktop.left, desktop.width),
        axis(y, display.top, display.height, desktop.top, desktop.height),
    )
}

/// What is held down, so nothing stays stuck when control ends.
#[derive(Debug, Default)]
pub struct Injector {
    modifiers: Vec<u16>,
    keys: Vec<(u16, bool)>,
    buttons: Vec<Button>,
}

/// Wheel units for `v` lines. Windows scrolls 3 lines per notch (WHEEL_DELTA) by default, so one line is a third of
/// a notch; precise wheels accept the fraction.
pub fn wheel_units(v: f64) -> i32 {
    if v.is_finite() {
        (v.clamp(-100.0, 100.0) * WHEEL_DELTA as f64 / 3.0).round() as i32
    } else {
        0
    }
}

impl Injector {
    /// What one host message means. Empty for anything else and for an unknown key name.
    pub fn actions(&mut self, message: &Value) -> Vec<Action> {
        let at = || Some(Action::Move { x: message["x"].as_f64()?, y: message["y"].as_f64()? });
        match message["type"].as_str().unwrap_or("") {
            "control.move" => at().into_iter().collect(),
            "control.click" => {
                let Some(mv) = at() else { return Vec::new() };
                let button = match message["button"].as_str().unwrap_or("left") {
                    "right" => Button::Right,
                    "middle" => Button::Middle,
                    _ => Button::Left,
                };
                // Modifiers held while clicking are pressed around it, as around a key.
                let mut out = vec![mv];
                let action = message["action"].as_str().unwrap_or("click");
                if action != "up" {
                    out.extend(self.hold(message));
                    out.push(self.press(button, true));
                }
                if action != "down" {
                    out.push(self.press(button, false));
                    out.extend(self.let_modifiers_go());
                }
                out
            }
            "control.scroll" => {
                let Some(mv) = at() else { return Vec::new() };
                // The wire: positive dy scrolls down, positive dx right.
                let vertical = -wheel_units(message["dy"].as_f64().unwrap_or(0.0));
                let horizontal = wheel_units(message["dx"].as_f64().unwrap_or(0.0));
                vec![mv, Action::Wheel { vertical, horizontal }]
            }
            "control.key" => self.key(message),
            _ => Vec::new(),
        }
    }

    fn press(&mut self, button: Button, down: bool) -> Action {
        self.buttons.retain(|b| *b != button);
        if down {
            self.buttons.push(button);
        }
        Action::Button { button, down }
    }

    /// Presses the message's modifiers that are not down yet.
    fn hold(&mut self, message: &Value) -> Vec<Action> {
        let wanted: Vec<u16> = message["modifiers"].as_array().map(|m| m.iter().filter_map(|v| v.as_str().and_then(keys::modifier)).collect()).unwrap_or_default();
        let mut out = Vec::new();
        for m in wanted {
            if !self.modifiers.contains(&m) {
                self.modifiers.push(m);
                out.push(Action::Key { vk: m, extended: false, down: true });
            }
        }
        out
    }

    /// Lets the modifiers go once no key or button needs them.
    fn let_modifiers_go(&mut self) -> Vec<Action> {
        if !self.keys.is_empty() || !self.buttons.is_empty() {
            return Vec::new();
        }
        self.modifiers.drain(..).rev().map(|m| Action::Key { vk: m, extended: false, down: false }).collect()
    }

    /// Windows has no flags on a key event: the modifiers are pressed before the key and let go after it.
    fn key(&mut self, message: &Value) -> Vec<Action> {
        let Some((vk, extended)) = message["key"].as_str().and_then(keys::key) else { return Vec::new() };
        let down = message["down"].as_bool().unwrap_or(true);
        let mut out = Vec::new();
        if down {
            out.extend(self.hold(message));
            if !self.keys.contains(&(vk, extended)) {
                self.keys.push((vk, extended));
            }
            out.push(Action::Key { vk, extended, down });
        } else {
            self.keys.retain(|k| *k != (vk, extended));
            out.push(Action::Key { vk, extended, down });
            out.extend(self.let_modifiers_go());
        }
        out
    }

    /// Lets go of everything still held.
    pub fn release_all(&mut self) -> Vec<Action> {
        let mut out: Vec<Action> = self.keys.drain(..).map(|(vk, extended)| Action::Key { vk, extended, down: false }).collect();
        out.extend(self.modifiers.drain(..).rev().map(|m| Action::Key { vk: m, extended: false, down: false }));
        out.extend(self.buttons.drain(..).map(|button| Action::Button { button, down: false }));
        out
    }
}

/// Text for `input.type_text`: one group per character (never split), with Return and Tab as the real keys and other
/// control characters left out.
pub fn typing(text: &str) -> Vec<Vec<Action>> {
    let key = |vk| vec![Action::Key { vk, extended: false, down: true }, Action::Key { vk, extended: false, down: false }];
    text.replace("\r\n", "\n")
        .chars()
        .filter_map(|c| match c {
            '\n' | '\r' => Some(key(0x0D)),
            '\t' => Some(key(0x09)),
            c if c.is_control() => None,
            c => {
                let mut units = [0u16; 2];
                let units = c.encode_utf16(&mut units);
                let mut out = Vec::new();
                for down in [true, false] {
                    out.extend(units.iter().map(|&unit| Action::Unicode { unit, down }));
                }
                Some(out)
            }
        })
        .collect()
}

#[cfg(windows)]
pub fn send(actions: &[Action]) {
    use windows::Win32::UI::Input::KeyboardAndMouse::{
        MapVirtualKeyW, SendInput, INPUT, INPUT_0, INPUT_KEYBOARD, INPUT_MOUSE, KEYBDINPUT, KEYBD_EVENT_FLAGS, KEYEVENTF_EXTENDEDKEY,
        KEYEVENTF_KEYUP, KEYEVENTF_UNICODE, MAPVK_VK_TO_VSC, MOUSEEVENTF_ABSOLUTE, MOUSEEVENTF_HWHEEL, MOUSEEVENTF_LEFTDOWN,
        MOUSEEVENTF_LEFTUP, MOUSEEVENTF_MIDDLEDOWN, MOUSEEVENTF_MIDDLEUP, MOUSEEVENTF_MOVE, MOUSEEVENTF_RIGHTDOWN,
        MOUSEEVENTF_RIGHTUP, MOUSEEVENTF_VIRTUALDESK, MOUSEEVENTF_WHEEL, MOUSEINPUT, MOUSE_EVENT_FLAGS, VIRTUAL_KEY,
    };

    let mouse = |dx, dy, data: i32, flags: MOUSE_EVENT_FLAGS| INPUT {
        r#type: INPUT_MOUSE,
        Anonymous: INPUT_0 { mi: MOUSEINPUT { dx, dy, mouseData: data as u32, dwFlags: flags, time: 0, dwExtraInfo: MARKER } },
    };
    let keyboard = |vk: u16, scan: u16, flags: KEYBD_EVENT_FLAGS| INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 { ki: KEYBDINPUT { wVk: VIRTUAL_KEY(vk), wScan: scan, dwFlags: flags, time: 0, dwExtraInfo: MARKER } },
    };
    let (display, desktop) = super::areas();
    let mut inputs = Vec::with_capacity(actions.len());
    for &action in actions {
        match action {
            Action::Move { x, y } => {
                let (dx, dy) = absolute(x, y, display, desktop);
                inputs.push(mouse(dx, dy, 0, MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK));
            }
            Action::Button { button, down } => {
                let flags = match (button, down) {
                    (Button::Left, true) => MOUSEEVENTF_LEFTDOWN,
                    (Button::Left, false) => MOUSEEVENTF_LEFTUP,
                    (Button::Right, true) => MOUSEEVENTF_RIGHTDOWN,
                    (Button::Right, false) => MOUSEEVENTF_RIGHTUP,
                    (Button::Middle, true) => MOUSEEVENTF_MIDDLEDOWN,
                    (Button::Middle, false) => MOUSEEVENTF_MIDDLEUP,
                };
                inputs.push(mouse(0, 0, 0, flags));
            }
            Action::Wheel { vertical, horizontal } => {
                if vertical != 0 {
                    inputs.push(mouse(0, 0, vertical, MOUSEEVENTF_WHEEL));
                }
                if horizontal != 0 {
                    inputs.push(mouse(0, 0, horizontal, MOUSEEVENTF_HWHEEL));
                }
            }
            Action::Key { vk, extended, down } => {
                // SAFETY: a table lookup.
                let scan = unsafe { MapVirtualKeyW(vk as u32, MAPVK_VK_TO_VSC) } as u16;
                let mut flags = KEYBD_EVENT_FLAGS(0);
                if extended {
                    flags |= KEYEVENTF_EXTENDEDKEY;
                }
                if !down {
                    flags |= KEYEVENTF_KEYUP;
                }
                inputs.push(keyboard(vk, scan, flags));
            }
            Action::Unicode { unit, down } => {
                let flags = if down { KEYEVENTF_UNICODE } else { KEYEVENTF_UNICODE | KEYEVENTF_KEYUP };
                inputs.push(keyboard(0, unit, flags));
            }
        }
    }
    if !inputs.is_empty() {
        // SAFETY: a slice of fully initialised INPUT structures with their true size.
        unsafe { SendInput(&inputs, std::mem::size_of::<INPUT>() as i32) };
    }
}

#[cfg(test)]
mod tests {
    /// Windows needs no drag event: a move with the button down drags. Double clicks it counts itself, from two
    /// presses close in time and place, so nothing may come between them.
    #[test]
    fn a_move_with_a_button_held_keeps_it_down_and_two_clicks_are_just_two_presses() {
        use super::{Action, Button, Injector};
        use serde_json::json;
        let mut i = Injector::default();
        let click = |action: &str, x: f64| json!({"type": "control.click", "x": x, "y": 0.5, "button": "left", "action": action});
        assert_eq!(i.actions(&click("down", 0.2)), [Action::Move { x: 0.2, y: 0.5 }, Action::Button { button: Button::Left, down: true }]);
        assert_eq!(i.actions(&json!({"type": "control.move", "x": 0.6, "y": 0.5})), [Action::Move { x: 0.6, y: 0.5 }]);
        assert_eq!(i.actions(&click("up", 0.7)), [Action::Move { x: 0.7, y: 0.5 }, Action::Button { button: Button::Left, down: false }]);
        let twice: Vec<Action> = [click("click", 0.3), click("click", 0.3)].iter().flat_map(|m| i.actions(m)).collect();
        let once = [Action::Move { x: 0.3, y: 0.5 }, Action::Button { button: Button::Left, down: true }, Action::Button { button: Button::Left, down: false }];
        assert_eq!(twice, [once, once].concat());
        assert!(i.release_all().is_empty());
    }

    #[test]
    fn three_lines_is_one_notch() {
        assert_eq!(super::wheel_units(3.0), 120);
        assert_eq!(super::wheel_units(-1.0), -40);
        assert_eq!(super::wheel_units(f64::NAN), 0);
    }

    use super::*;
    use serde_json::json;

    const ONE: Area = Area { left: 0, top: 0, width: 1920, height: 1080 };

    /// What Windows does with an absolute coordinate.
    fn pixel(abs: i32, whole: i32, origin: i32) -> i32 {
        (abs as i64 * whole as i64 / 65536) as i32 + origin
    }

    #[test]
    fn coordinates_land_on_the_pixel_they_name() {
        for (x, want) in [(0.0, 0), (0.5, 960), (0.25, 480), (1.0, 1919), (-3.0, 0), (f64::NAN, 0)] {
            assert_eq!(pixel(absolute(x, 0.0, ONE, ONE).0, 1920, 0), want, "{x}");
        }
        for px in 0..1920 {
            assert_eq!(pixel(absolute((px as f64 + 0.5) / 1920.0, 0.0, ONE, ONE).0, 1920, 0), px);
        }
    }

    #[test]
    fn a_display_beside_another_uses_the_whole_desktop() {
        // A second screen to the left of the captured one.
        let desktop = Area { left: -1280, top: 0, width: 3200, height: 1080 };
        let (x, y) = absolute(0.0, 1.0, ONE, desktop);
        assert_eq!((pixel(x, 3200, -1280), pixel(y, 1080, 0)), (0, 1079));
        let (x, _) = absolute(1.0, 0.0, ONE, desktop);
        assert_eq!(pixel(x, 3200, -1280), 1919);
    }

    #[test]
    fn clicks_and_scrolls() {
        let mut i = Injector::default();
        let click = i.actions(&json!({"type":"control.click","x":0.5,"y":0.25,"button":"right","action":"click"}));
        assert_eq!(
            click,
            vec![
                Action::Move { x: 0.5, y: 0.25 },
                Action::Button { button: Button::Right, down: true },
                Action::Button { button: Button::Right, down: false }
            ]
        );
        let scroll = i.actions(&json!({"type":"control.scroll","x":0.5,"y":0.5,"dx":2.0,"dy":-3.0}));
        assert_eq!(scroll[1], Action::Wheel { vertical: 120, horizontal: 80 });
        assert!(i.release_all().is_empty());
    }

    #[test]
    fn a_click_with_a_modifier_holds_it_until_the_button_is_up() {
        let mut i = Injector::default();
        let down = i.actions(&json!({"type":"control.click","x":0,"y":0,"action":"down","modifiers":["shift"]}));
        assert_eq!(down[1], Action::Key { vk: 0x10, extended: false, down: true });
        let up = i.actions(&json!({"type":"control.click","x":0,"y":0,"action":"up"}));
        assert_eq!(up.last(), Some(&Action::Key { vk: 0x10, extended: false, down: false }));
        assert!(i.release_all().is_empty());
    }

    #[test]
    fn modifiers_wrap_the_key_and_nothing_stays_stuck() {
        let mut i = Injector::default();
        let down = i.actions(&json!({"type":"control.key","key":"c","down":true,"modifiers":["command"]}));
        assert_eq!(down, vec![Action::Key { vk: 0x11, extended: false, down: true }, Action::Key { vk: 0x43, extended: false, down: true }]);
        let up = i.actions(&json!({"type":"control.key","key":"c","down":false,"modifiers":["command"]}));
        assert_eq!(up, vec![Action::Key { vk: 0x43, extended: false, down: false }, Action::Key { vk: 0x11, extended: false, down: false }]);
        assert!(i.actions(&json!({"type":"control.key","key":"Nonsense","down":true,"modifiers":["shift"]})).is_empty());

        i.actions(&json!({"type":"control.key","key":"Tab","down":true,"modifiers":["alt"]}));
        i.actions(&json!({"type":"control.click","x":0,"y":0,"action":"down"}));
        assert_eq!(
            i.release_all(),
            vec![
                Action::Key { vk: 0x09, extended: false, down: false },
                Action::Key { vk: 0x12, extended: false, down: false },
                Action::Button { button: Button::Left, down: false }
            ]
        );
    }

    #[test]
    fn typing_keeps_a_character_whole_and_return_is_a_key() {
        let t = typing("a\r\n\u{1}\u{1F600}");
        assert_eq!(t.len(), 3);
        assert_eq!(t[0], vec![Action::Unicode { unit: 0x61, down: true }, Action::Unicode { unit: 0x61, down: false }]);
        assert_eq!(t[1][0], Action::Key { vk: 0x0D, extended: false, down: true });
        assert_eq!(t[2].len(), 4);
    }
}
