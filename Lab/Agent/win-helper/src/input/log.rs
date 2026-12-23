//! What the tester does, as `input.event` (PROTOCOL.md 6.8), from `WH_MOUSE_LL` / `WH_KEYBOARD_LL`.
//!
//! Privacy: a key event never says which key, and never any text. Windows cannot tell us that a password field has
//! the focus, so nothing is named. An event is logged for the same presses the Mac logs (shortcuts and special keys,
//! not plain typing), with the placeholder name `Key` (the host drops a key event with no name).

use serde_json::{json, Value};

use super::inject::{Area, MARKER};
use super::keys;

pub const KEY_PLACEHOLDER: &str = "Key";
pub const MOVE_INTERVAL: f64 = 0.1;
pub const MOVE_DISTANCE: f64 = 0.004;

/// One thing the low-level hooks saw.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Raw {
    /// Physical pixels on the virtual desktop.
    Button { button: &'static str, x: i32, y: i32 },
    Wheel { x: i32, y: i32 },
    Move { x: i32, y: i32 },
    Key { vk: u16, down: bool },
}

/// Who made an event: the hook's "injected" flag and the extra information on it.
#[derive(Debug, Clone, Copy, Default)]
pub struct Origin {
    pub injected: bool,
    pub extra: usize,
}

/// The control room's own input is not the tester's: ours by its marker, and anything injected while it has control.
pub fn ignored(origin: Origin, control_active: bool) -> bool {
    origin.injected && (control_active || origin.extra == MARKER)
}

#[derive(Debug, Default)]
pub struct LogRules {
    /// Modifier keys held, by virtual key.
    held: Vec<u16>,
    last_move: Option<(f64, f64, f64)>,
}

fn modifier_name(vk: u16) -> Option<&'static str> {
    match vk {
        0x10 | 0xA0 | 0xA1 => Some("shift"),
        0x11 | 0xA2 | 0xA3 => Some("control"),
        0x12 | 0xA4 | 0xA5 => Some("alt"),
        0x5B | 0x5C => Some("command"),
        _ => None,
    }
}

/// 0..1 on the display, `None` off it.
pub fn unit_point(x: i32, y: i32, display: Area) -> Option<(f64, f64)> {
    let (dx, dy) = (x - display.left, y - display.top);
    (display.width > 0 && display.height > 0 && dx >= 0 && dy >= 0 && dx < display.width && dy < display.height)
        .then(|| (dx as f64 / display.width as f64, dy as f64 / display.height as f64))
}

impl LogRules {
    /// The held modifiers' wire names, in the Mac's order.
    fn modifiers(&self) -> Vec<&'static str> {
        ["shift", "control", "alt", "command"].into_iter().filter(|n| self.held.iter().any(|&vk| modifier_name(vk) == Some(n))).collect()
    }

    /// A shortcut (Ctrl or Windows held, but not AltGr, which types) or a key that is not typing.
    fn should_log(&self, vk: u16) -> bool {
        let Some(name) = keys::name(vk) else { return false };
        let m = self.modifiers();
        if m.contains(&"command") || (m.contains(&"control") && !m.contains(&"alt")) {
            return true;
        }
        name.chars().count() > 1 && name != "Space" && name != "Backspace"
    }

    /// The `input.event` message for `raw`, stamped `t` (agent microseconds). `seconds` is any monotonic clock.
    pub fn event(&mut self, raw: Raw, t: i64, seconds: f64, display: Area) -> Option<Value> {
        match raw {
            Raw::Key { vk, down } => {
                if modifier_name(vk).is_some() {
                    self.held.retain(|&h| h != vk);
                    if down {
                        self.held.push(vk);
                    }
                    return None;
                }
                (down && self.should_log(vk)).then(|| json!({"type":"input.event","t":t,"kind":"key","key":KEY_PLACEHOLDER,"down":true}))
            }
            Raw::Button { button, x, y } => {
                let (x, y) = unit_point(x, y, display)?;
                let mut e = json!({"type":"input.event","t":t,"kind":"click","x":x,"y":y,"button":button});
                let modifiers = self.modifiers();
                if !modifiers.is_empty() {
                    e["modifiers"] = json!(modifiers);
                }
                Some(e)
            }
            Raw::Wheel { x, y } => {
                let (x, y) = unit_point(x, y, display)?;
                Some(json!({"type":"input.event","t":t,"kind":"scroll","x":x,"y":y}))
            }
            Raw::Move { x, y } => {
                let (x, y) = unit_point(x, y, display)?;
                if let Some((lt, lx, ly)) = self.last_move {
                    if seconds - lt < MOVE_INTERVAL || (x - lx).hypot(y - ly) < MOVE_DISTANCE {
                        return None;
                    }
                }
                self.last_move = Some((seconds, x, y));
                Some(json!({"type":"input.event","t":t,"kind":"move","x":x,"y":y}))
            }
        }
    }
}

#[cfg(windows)]
pub mod hooks {
    //! The two hooks. They are installed and called on the input thread, which must keep pumping messages.

    use std::cell::RefCell;

    use windows::Win32::Foundation::{HINSTANCE, LPARAM, LRESULT, WPARAM};
    use windows::Win32::System::LibraryLoader::GetModuleHandleW;
    use windows::Win32::UI::WindowsAndMessaging::{
        CallNextHookEx, SetWindowsHookExW, UnhookWindowsHookEx, HHOOK, KBDLLHOOKSTRUCT, LLKHF_INJECTED, LLMHF_INJECTED, MSLLHOOKSTRUCT,
        WH_KEYBOARD_LL, WH_MOUSE_LL, WM_KEYDOWN, WM_LBUTTONDOWN, WM_MBUTTONDOWN, WM_MOUSEHWHEEL, WM_MOUSEMOVE, WM_MOUSEWHEEL,
        WM_RBUTTONDOWN, WM_SYSKEYDOWN,
    };

    use super::{Origin, Raw};

    type Sink = Box<dyn FnMut(Raw, Origin)>;

    thread_local! {
        static SINK: RefCell<Option<Sink>> = const { RefCell::new(None) };
    }

    fn deliver(raw: Raw, origin: Origin) {
        SINK.with(|s| {
            if let Ok(mut s) = s.try_borrow_mut() {
                if let Some(sink) = s.as_mut() {
                    sink(raw, origin);
                }
            }
        });
    }

    unsafe extern "system" fn mouse(code: i32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
        if code >= 0 {
            let e = &*(lparam.0 as *const MSLLHOOKSTRUCT);
            let (x, y) = (e.pt.x, e.pt.y);
            let raw = match wparam.0 as u32 {
                WM_LBUTTONDOWN => Some(Raw::Button { button: "left", x, y }),
                WM_RBUTTONDOWN => Some(Raw::Button { button: "right", x, y }),
                WM_MBUTTONDOWN => Some(Raw::Button { button: "middle", x, y }),
                WM_MOUSEWHEEL | WM_MOUSEHWHEEL => Some(Raw::Wheel { x, y }),
                WM_MOUSEMOVE => Some(Raw::Move { x, y }),
                _ => None,
            };
            if let Some(raw) = raw {
                deliver(raw, Origin { injected: e.flags & LLMHF_INJECTED != 0, extra: e.dwExtraInfo });
            }
        }
        CallNextHookEx(None, code, wparam, lparam)
    }

    unsafe extern "system" fn keyboard(code: i32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
        if code >= 0 {
            let e = &*(lparam.0 as *const KBDLLHOOKSTRUCT);
            let down = matches!(wparam.0 as u32, WM_KEYDOWN | WM_SYSKEYDOWN);
            let injected = (e.flags & LLKHF_INJECTED).0 != 0;
            deliver(Raw::Key { vk: e.vkCode as u16, down }, Origin { injected, extra: e.dwExtraInfo });
        }
        CallNextHookEx(None, code, wparam, lparam)
    }

    /// Both hooks, gone when dropped.
    pub struct Hooks(Vec<HHOOK>);

    impl Hooks {
        pub fn install(sink: Sink) -> windows::core::Result<Hooks> {
            SINK.with(|s| *s.borrow_mut() = Some(sink));
            let mut hooks = Hooks(Vec::new());
            // SAFETY: the procedures live as long as the process; the hooks are removed in `drop`.
            unsafe {
                let instance = HINSTANCE(GetModuleHandleW(None)?.0);
                hooks.0.push(SetWindowsHookExW(WH_MOUSE_LL, Some(mouse), Some(instance), 0)?);
                hooks.0.push(SetWindowsHookExW(WH_KEYBOARD_LL, Some(keyboard), Some(instance), 0)?);
            }
            Ok(hooks)
        }
    }

    impl Drop for Hooks {
        fn drop(&mut self) {
            for hook in self.0.drain(..) {
                // SAFETY: a hook this value installed.
                let _ = unsafe { UnhookWindowsHookEx(hook) };
            }
            SINK.with(|s| *s.borrow_mut() = None);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const D: Area = Area { left: 0, top: 0, width: 1000, height: 500 };

    fn key(r: &mut LogRules, vk: u16, down: bool) -> Option<Value> {
        r.event(Raw::Key { vk, down }, 7, 0.0, D)
    }

    #[test]
    fn typing_is_not_logged_and_a_key_is_never_named() {
        let mut r = LogRules::default();
        for vk in [0x41, 0x31, 0x20, 0x08, 0xBE] {
            assert!(key(&mut r, vk, true).is_none(), "{vk:#x}");
        }
        for vk in [0x0D, 0x09, 0x1B, 0x25, 0x74] {
            let e = key(&mut r, vk, true).unwrap();
            assert_eq!(e, json!({"type":"input.event","t":7,"kind":"key","key":"Key","down":true}));
            assert!(key(&mut r, vk, false).is_none());
        }
    }

    #[test]
    fn a_shortcut_is_logged_but_altgr_typing_is_not() {
        let mut r = LogRules::default();
        assert!(key(&mut r, 0xA2, true).is_none());
        assert!(key(&mut r, 0x43, true).is_some());
        key(&mut r, 0xA5, true);
        assert!(key(&mut r, 0x45, true).is_none());
        key(&mut r, 0xA5, false);
        key(&mut r, 0xA2, false);
        assert!(key(&mut r, 0x43, true).is_none());
    }

    #[test]
    fn clicks_and_scrolls_are_unit_points_on_the_display() {
        let mut r = LogRules::default();
        key(&mut r, 0xA0, true);
        let e = r.event(Raw::Button { button: "left", x: 400, y: 300 }, 9, 0.0, D).unwrap();
        assert_eq!(e, json!({"type":"input.event","t":9,"kind":"click","x":0.4,"y":0.6,"button":"left","modifiers":["shift"]}));
        assert!(r.event(Raw::Button { button: "left", x: 1000, y: 0 }, 9, 0.0, D).is_none());
        assert_eq!(r.event(Raw::Wheel { x: 500, y: 250 }, 9, 0.0, D).unwrap()["kind"], "scroll");
    }

    #[test]
    fn moves_are_throttled_by_time_and_distance() {
        let mut r = LogRules::default();
        let mut at = |s: f64, x: i32| r.event(Raw::Move { x, y: 0 }, 0, s, D).is_some();
        assert!(at(0.0, 0));
        assert!(!at(0.05, 500));
        assert!(!at(0.2, 3));
        assert!(at(0.2, 4));
    }

    #[test]
    fn the_control_rooms_input_is_ignored() {
        let ours = Origin { injected: true, extra: MARKER };
        let other = Origin { injected: true, extra: 0 };
        let real = Origin::default();
        assert!(ignored(ours, false) && ignored(other, true));
        assert!(!ignored(other, false) && !ignored(real, true));
    }
}
