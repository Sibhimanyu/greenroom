//! One connection's messages (`PROTOCOL-live.md` sections 3 and 4): who may do what, how late input
//! may be, and what is held down and must be let go. Pure; `now_ms` is any monotonic clock.

use crate::protocol::{CommandRequest, ButtonAction, Message, MouseButton, Point, Tool};
use serde_json::Value;
use std::collections::{BTreeSet, VecDeque};

/// Input more than this behind its own connection's best is dropped (releases never are).
pub const LATE_MS: i64 = 500;
/// How far back the best arrival is remembered.
const OFFSET_WINDOW_MS: u64 = 30_000;
/// With something held and no `control.hold` for this long, everything is let go.
pub const HOLD_MS: u64 = 1_000;
/// A message is at most this long.
pub const MAX_MESSAGE: usize = 16 * 1024;
/// A pointing dot with nothing said for this long is taken away.
pub const POINT_MS: u64 = 3_000;
const MAX_POINTS_A_SECOND: usize = 60;
const MAX_HELD: usize = 16;
const MODIFIERS: [&str; 4] = ["shift", "control", "alt", "command"];

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Channel {
    /// Unordered, never resent: `control.move` only.
    Pointer,
    /// Ordered and reliable: everything else.
    Keys,
}

/// The crew roles the server gives (`PROTOCOL-live.md` 3). Any other word is nobody.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Role {
    Host,
    Operator,
    Moderator,
}

impl Role {
    fn parse(word: &str) -> Option<Role> {
        Some(match word {
            "host" => Role::Host,
            "operator" => Role::Operator,
            "moderator" => Role::Moderator,
            _ => return None,
        })
    }
}

/// Every message the page may send. One that is not here is ignored.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Said {
    MarkBegin,
    MarkPoints,
    MarkEnd,
    MarkErase,
    MarkClear,
    PointerMove,
    PointerClick,
    PointerHide,
    ControlReleaseAll,
    ControlHold,
    ControlMove,
    ControlClick,
    ControlKey,
    ControlScroll,
    TalkOn,
    TalkOff,
    Permit,
    Streams,
    Keyframe,
    Calibrate,
    PermissionAsk,
    SetVolume,
    SetBrightness,
    SetBluetooth,
    Identify,
    Command,
    Heat,
}

impl Said {
    fn parse(kind: &str) -> Option<Said> {
        Some(match kind {
            "mark.begin" => Said::MarkBegin,
            "mark.points" => Said::MarkPoints,
            "mark.end" => Said::MarkEnd,
            "mark.erase" => Said::MarkErase,
            "mark.clear" => Said::MarkClear,
            "pointer.move" => Said::PointerMove,
            "pointer.click" => Said::PointerClick,
            "pointer.hide" => Said::PointerHide,
            "control.release_all" => Said::ControlReleaseAll,
            "control.hold" => Said::ControlHold,
            "control.move" => Said::ControlMove,
            "control.click" => Said::ControlClick,
            "control.key" => Said::ControlKey,
            "control.scroll" => Said::ControlScroll,
            "talk.on" => Said::TalkOn,
            "talk.off" => Said::TalkOff,
            "permit" => Said::Permit,
            "streams" => Said::Streams,
            "keyframe" => Said::Keyframe,
            "calibrate" => Said::Calibrate,
            "permission.ask" => Said::PermissionAsk,
            "device.set_volume" => Said::SetVolume,
            "device.set_brightness" => Said::SetBrightness,
            "device.set_bluetooth" => Said::SetBluetooth,
            "identify" => Said::Identify,
            "command" => Said::Command,
            "heat" => Said::Heat,
            _ => return None,
        })
    }

    /// Who may send it. The release of a key or a button is taken before this is asked.
    fn may(self, role: Option<Role>) -> bool {
        use Role::{Host, Moderator, Operator};
        match self {
            // These only undo what this connection did.
            Said::ControlReleaseAll | Said::ControlHold | Said::TalkOff => true,
            Said::MarkBegin
            | Said::MarkPoints
            | Said::MarkEnd
            | Said::MarkErase
            | Said::MarkClear
            | Said::PointerMove
            | Said::PointerClick
            | Said::PointerHide
            | Said::ControlMove
            | Said::ControlClick
            | Said::ControlKey
            | Said::ControlScroll
            | Said::Calibrate
            | Said::PermissionAsk
            | Said::SetVolume
            | Said::SetBrightness
            | Said::SetBluetooth
            | Said::Identify
            | Said::Command => matches!(role, Some(Host | Operator)),
            Said::TalkOn | Said::Permit | Said::Streams | Said::Keyframe | Said::Heat => matches!(role, Some(Host | Operator | Moderator)),
        }
    }
}

/// Whether `kind` is a message a member sends (`PROTOCOL-live.md` 3).
pub fn said(kind: &str) -> bool {
    Said::parse(kind).is_some()
}

/// What the laptop knows about the connection's person right now.
#[derive(Debug, Clone, Copy)]
pub struct Standing<'a> {
    pub role: &'a str,
    /// The server's `control` is this person.
    pub controller: bool,
    /// The server's `talk` is this person.
    pub talker: bool,
}

#[derive(Debug, Clone, PartialEq)]
pub enum Act {
    /// Inject this (`control.click|move|scroll|key`).
    Input(Message),
    /// Draw this on the overlay (`mark.*`).
    Mark(Message),
    /// Move, ripple or take away the pointing dot (`pointer.*`).
    Point(Message),
    /// Volume, brightness or Bluetooth, from the host or an operator.
    Device(Message),
    /// Show which laptop this is.
    Identify,
    /// `command`, as the session Mac sends it (PROTOCOL.md 6.14).
    Command(Box<CommandRequest>),
    /// Send the tester's clicks and pointer, or stop.
    Heat(bool),
    Denied { of: String, reason: &'static str },
    /// A renewed permit, to be checked.
    Permit(String),
    Streams { screen: bool, camera: bool, sound: bool },
    /// `screen` or `camera`.
    Keyframe(bool),
    Calibrate,
    /// One of `control::PERMISSION_NAMES`.
    Ask(&'static str),
    /// Ask the server now rather than at the next second: it may have just given this person control
    /// or talk.
    PollNow,
}

/// The least `arrival - at` over the last 30 seconds: the connection's clock offset at its best.
#[derive(Default)]
struct Lateness {
    least: VecDeque<(u64, i64)>,
}

impl Lateness {
    fn of(&mut self, now_ms: u64, at: i64) -> i64 {
        let diff = now_ms as i64 - at;
        while self.least.back().is_some_and(|&(_, d)| d >= diff) {
            self.least.pop_back();
        }
        self.least.push_back((now_ms, diff));
        while self.least.front().is_some_and(|&(t, _)| now_ms.saturating_sub(t) > OFFSET_WINDOW_MS) {
            self.least.pop_front();
        }
        diff - self.least.front().map_or(diff, |&(_, d)| d)
    }
}

#[derive(Default)]
pub struct Link {
    lateness: Lateness,
    newest_move: u64,
    keys: BTreeSet<String>,
    buttons: BTreeSet<u8>,
    at: (f64, f64),
    held_since_hold_ms: u64,
    /// The page holds "talk"; sound is played only while the server also says it is theirs.
    pub talk_wanted: bool,
    last_denied_ms: Option<u64>,
    /// When it last pointed, while its dot may be up; and its pointer messages of the last second.
    pointed_ms: Option<u64>,
    pointed: VecDeque<u64>,
    last_keyframe_ms: [Option<u64>; 2],
}

fn button(n: u8) -> MouseButton {
    match n {
        0 => MouseButton::Left,
        1 => MouseButton::Right,
        _ => MouseButton::Middle,
    }
}

fn button_number(v: &Value) -> Option<u8> {
    Some(match v.as_str()? {
        "left" => 0,
        "right" => 1,
        "middle" => 2,
        _ => return None,
    })
}

fn point(m: &Value) -> Option<(f64, f64)> {
    let p = Point { x: m["x"].as_f64()?, y: m["y"].as_f64()? };
    p.is_normalised().then_some((p.x, p.y))
}

fn modifiers(m: &Value) -> Vec<String> {
    m["modifiers"].as_array().map_or_else(Vec::new, |a| a.iter().filter_map(Value::as_str).filter(|s| MODIFIERS.contains(s)).map(str::to_string).collect())
}

fn key_name(v: &Value) -> Option<&str> {
    v.as_str().filter(|k| !k.is_empty() && k.len() <= 32)
}

impl Link {
    pub fn holds_anything(&self) -> bool {
        !self.keys.is_empty() || !self.buttons.is_empty()
    }

    /// Lets go of every key and button this connection holds.
    pub fn release_all(&mut self) -> Vec<Act> {
        let (x, y) = self.at;
        let mut out: Vec<Act> = std::mem::take(&mut self.keys)
            .into_iter()
            .map(|key| Act::Input(Message::ControlKey { key, down: false, modifiers: Vec::new() }))
            .collect();
        out.extend(std::mem::take(&mut self.buttons).into_iter().map(|b| Act::Input(click(x, y, button(b), ButtonAction::Up, Vec::new()))));
        out
    }

    /// Takes this connection's dot away, if it may have one.
    pub fn unpoint(&mut self) -> Vec<Act> {
        self.pointed_ms.take().map_or_else(Vec::new, |_| vec![Act::Point(Message::PointerHide {})])
    }

    /// Call often (at least every 250 ms).
    pub fn tick(&mut self, now_ms: u64) -> Vec<Act> {
        let mut out = if self.holds_anything() && now_ms.saturating_sub(self.held_since_hold_ms) >= HOLD_MS { self.release_all() } else { Vec::new() };
        if self.pointed_ms.is_some_and(|t| now_ms.saturating_sub(t) >= POINT_MS) {
            out.extend(self.unpoint());
        }
        out
    }

    fn point_at(&mut self, now_ms: u64, m: &Value, late: bool) -> Vec<Act> {
        let Ok(message) = serde_json::from_value::<Message>(m.clone()) else { return Vec::new() };
        if message == (Message::PointerHide {}) {
            return self.unpoint();
        }
        if late || message.validate().is_err() {
            return Vec::new();
        }
        if matches!(message, Message::PointerMove { .. }) {
            let n = m["n"].as_u64().unwrap_or(0);
            if n < self.newest_move {
                return Vec::new();
            }
            self.newest_move = n;
        }
        while self.pointed.front().is_some_and(|&t| now_ms.saturating_sub(t) >= 1_000) {
            self.pointed.pop_front();
        }
        if self.pointed.len() >= MAX_POINTS_A_SECOND {
            return Vec::new();
        }
        self.pointed.push_back(now_ms);
        self.pointed_ms = Some(now_ms);
        vec![Act::Point(message)]
    }

    fn denied(&mut self, now_ms: u64, of: &str, reason: &'static str) -> Vec<Act> {
        if self.last_denied_ms.is_some_and(|t| now_ms.saturating_sub(t) < 1_000) {
            return Vec::new();
        }
        self.last_denied_ms = Some(now_ms);
        vec![Act::Denied { of: of.to_string(), reason }]
    }

    /// One message from the page. Anything unreadable or unknown is ignored.
    pub fn message(&mut self, channel: Channel, now_ms: u64, standing: Standing, bytes: &[u8]) -> Vec<Act> {
        if bytes.len() > MAX_MESSAGE {
            return Vec::new();
        }
        let Ok(m) = serde_json::from_slice::<Value>(bytes) else { return Vec::new() };
        let Some(kind) = m["type"].as_str() else { return Vec::new() };
        if channel == Channel::Pointer && !matches!(kind, "control.move" | "pointer.move") {
            return Vec::new();
        }
        let Some(said) = Said::parse(kind) else { return Vec::new() };
        let late = m["at"].as_i64().map_or(0, |at| self.lateness.of(now_ms, at)) > LATE_MS;
        let allowed = said.may(Role::parse(standing.role));
        match said {
            // A release is taken there first, whoever sends it.
            Said::ControlReleaseAll | Said::ControlHold | Said::ControlMove | Said::ControlClick | Said::ControlKey | Said::ControlScroll => self.control(said, kind, &m, now_ms, standing, late),
            _ if !allowed => self.denied(now_ms, kind, "role"),
            Said::PointerMove | Said::PointerClick | Said::PointerHide => self.point_at(now_ms, &m, late),
            Said::MarkBegin | Said::MarkPoints | Said::MarkEnd | Said::MarkErase | Said::MarkClear => match serde_json::from_value::<Message>(m.clone()) {
                Ok(mark) if mark.validate().is_ok() && !matches!(mark, Message::MarkBegin { tool: Tool::Pointer, .. }) => vec![Act::Mark(mark)],
                _ => Vec::new(),
            },
            Said::Identify => vec![Act::Identify],
            Said::Command => match serde_json::from_value::<Message>(m.clone()) {
                Ok(Message::Command(c)) => vec![Act::Command(c)],
                _ => Vec::new(),
            },
            Said::Heat => m["on"].as_bool().map_or_else(Vec::new, |on| vec![Act::Heat(on)]),
            Said::SetVolume | Said::SetBrightness | Said::SetBluetooth => match serde_json::from_value::<Message>(m.clone()) {
                Ok(set) if set.validate().is_ok() => vec![Act::Device(set)],
                _ => Vec::new(),
            },
            Said::Calibrate => vec![Act::Calibrate],
            Said::PermissionAsk => crate::control::PERMISSION_NAMES.iter().find(|n| m["permission"].as_str() == Some(**n)).map_or_else(Vec::new, |n| vec![Act::Ask(n)]),
            Said::TalkOn => {
                self.talk_wanted = true;
                if standing.talker { Vec::new() } else { vec![Act::PollNow] }
            }
            Said::TalkOff => {
                self.talk_wanted = false;
                Vec::new()
            }
            Said::Permit => m["permit"].as_str().map_or_else(Vec::new, |p| vec![Act::Permit(p.to_string())]),
            Said::Streams => vec![Act::Streams {
                screen: m["screen"].as_bool().unwrap_or(true),
                camera: m["camera"].as_bool().unwrap_or(true),
                sound: m["sound"].as_bool().unwrap_or(true),
            }],
            Said::Keyframe => {
                let screen = match m["stream"].as_str() {
                    Some("screen") => true,
                    Some("camera") => false,
                    _ => return Vec::new(),
                };
                let last = &mut self.last_keyframe_ms[usize::from(screen)];
                if last.is_some_and(|t| now_ms.saturating_sub(t) < 1_000) {
                    return Vec::new();
                }
                *last = Some(now_ms);
                vec![Act::Keyframe(screen)]
            }
        }
    }

    fn control(&mut self, said: Said, kind: &str, m: &Value, now_ms: u64, standing: Standing, late: bool) -> Vec<Act> {
        // A release is obeyed whoever has control now and however late: it only undoes what this connection did.
        match said {
            Said::ControlReleaseAll => return self.release_all(),
            Said::ControlClick if m["action"] == "up" => {
                let Some(b) = button_number(&m["button"]) else { return Vec::new() };
                if !self.buttons.remove(&b) {
                    return Vec::new();
                }
                self.at = point(m).unwrap_or(self.at);
                return vec![Act::Input(click(self.at.0, self.at.1, button(b), ButtonAction::Up, modifiers(m)))];
            }
            Said::ControlKey if m["down"] == false => {
                let Some(key) = key_name(&m["key"]) else { return Vec::new() };
                if !self.keys.remove(key) {
                    return Vec::new();
                }
                return vec![Act::Input(Message::ControlKey { key: key.to_string(), down: false, modifiers: modifiers(m) })];
            }
            Said::ControlHold => {
                self.held_since_hold_ms = now_ms;
                let listed = |name: &str| m[name].as_array().cloned().unwrap_or_default();
                let keys: BTreeSet<String> = listed("keys").iter().filter_map(|k| k.as_str().map(str::to_string)).collect();
                let buttons: BTreeSet<u8> = listed("buttons").iter().filter_map(button_number).collect();
                // The page no longer lists it: its release is on the way or was missed.
                let mut gone = Link { at: self.at, ..Link::default() };
                gone.keys = self.keys.difference(&keys).cloned().collect();
                gone.buttons = self.buttons.difference(&buttons).copied().collect();
                self.keys.retain(|k| keys.contains(k));
                self.buttons.retain(|b| buttons.contains(b));
                return gone.release_all();
            }
            _ => {}
        }
        if !said.may(Role::parse(standing.role)) {
            return self.denied(now_ms, kind, "role");
        }
        if !standing.controller {
            let mut out = self.denied(now_ms, kind, "control");
            out.push(Act::PollNow);
            return out;
        }
        if late {
            return self.denied(now_ms, kind, "late");
        }
        let nothing_held = !self.holds_anything();
        match said {
            Said::ControlMove => {
                let (Some(p), n) = (point(m), m["n"].as_u64().unwrap_or(0)) else { return Vec::new() };
                if n < self.newest_move {
                    return Vec::new();
                }
                self.newest_move = n;
                self.at = p;
                vec![Act::Input(Message::ControlMove { x: p.0, y: p.1 })]
            }
            Said::ControlClick if m["action"] == "down" => {
                let (Some(p), Some(b)) = (point(m), button_number(&m["button"])) else { return Vec::new() };
                if nothing_held {
                    self.held_since_hold_ms = now_ms;
                }
                self.buttons.insert(b);
                self.at = p;
                vec![Act::Input(click(p.0, p.1, button(b), ButtonAction::Down, modifiers(m)))]
            }
            Said::ControlKey if m["down"] == true => {
                let Some(key) = key_name(&m["key"]) else { return Vec::new() };
                if !self.keys.contains(key) && self.keys.len() >= MAX_HELD {
                    return Vec::new();
                }
                if nothing_held {
                    self.held_since_hold_ms = now_ms;
                }
                self.keys.insert(key.to_string());
                vec![Act::Input(Message::ControlKey { key: key.to_string(), down: true, modifiers: modifiers(m) })]
            }
            Said::ControlScroll => {
                let (Some(p), Some(dx), Some(dy)) = (point(m), m["dx"].as_f64(), m["dy"].as_f64()) else { return Vec::new() };
                vec![Act::Input(Message::ControlScroll { x: p.0, y: p.1, dx: dx.clamp(-20.0, 20.0), dy: dy.clamp(-20.0, 20.0) })]
            }
            // A click or a key that says neither down nor up; nothing else comes here.
            Said::ControlReleaseAll
            | Said::ControlHold
            | Said::ControlClick
            | Said::ControlKey
            | Said::MarkBegin
            | Said::MarkPoints
            | Said::MarkEnd
            | Said::MarkErase
            | Said::MarkClear
            | Said::PointerMove
            | Said::PointerClick
            | Said::PointerHide
            | Said::TalkOn
            | Said::TalkOff
            | Said::Permit
            | Said::Streams
            | Said::Keyframe
            | Said::Calibrate
            | Said::PermissionAsk
            | Said::SetVolume
            | Said::SetBrightness
            | Said::SetBluetooth
            | Said::Identify
            | Said::Command
            | Said::Heat => Vec::new(),
        }
    }
}

fn click(x: f64, y: f64, button: MouseButton, action: ButtonAction, modifiers: Vec<String>) -> Message {
    Message::ControlClick { x, y, button, action, modifiers }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    const HOST: Standing = Standing { role: "host", controller: true, talker: false };

    fn send(link: &mut Link, now: u64, standing: Standing, m: Value) -> Vec<Act> {
        let channel = if m["type"] == "control.move" { Channel::Pointer } else { Channel::Keys };
        link.message(channel, now, standing, m.to_string().as_bytes())
    }

    fn key(k: &str, down: bool) -> Value {
        json!({"type": "control.key", "key": k, "down": down})
    }

    fn released(acts: &[Act]) -> usize {
        acts.iter()
            .filter(|a| matches!(a, Act::Input(Message::ControlKey { down: false, .. }) | Act::Input(Message::ControlClick { action: ButtonAction::Up, .. })))
            .count()
    }

    #[test]
    fn only_the_controller_with_a_working_role_gives_input() {
        let mut l = Link::default();
        let moderator = Standing { role: "moderator", controller: true, talker: false };
        assert_eq!(send(&mut l, 0, moderator, key("a", true)), [Act::Denied { of: "control.key".into(), reason: "role" }]);
        let other = Standing { controller: false, ..HOST };
        assert_eq!(send(&mut l, 2_000, other, key("a", true)), [Act::Denied { of: "control.key".into(), reason: "control" }, Act::PollNow]);
        assert_eq!(send(&mut l, 2_100, other, key("a", true)), [Act::PollNow], "one denial a second");
        assert!(!l.holds_anything());
        assert!(matches!(send(&mut l, 4_000, HOST, key("a", true))[..], [Act::Input(Message::ControlKey { down: true, .. })]));
    }

    #[test]
    fn only_the_host_and_an_operator_undo_a_mark_or_set_the_levels() {
        let sets = [
            json!({"type": "mark.erase", "id": "0123456789abcdef0123456789abcdef"}),
            json!({"type": "mark.begin", "id": "0123456789abcdef0123456789abcdef", "tool": "eraser", "color": "#FF4A4F", "points": [{"x": 0.5, "y": 0.5}]}),
            json!({"type": "device.set_volume", "level": 0.4, "muted": false}),
            json!({"type": "device.set_brightness", "level": 0.7}),
        ];
        for m in &sets {
            let of = m["type"].as_str().unwrap().to_string();
            let moderator = Standing { role: "moderator", controller: true, talker: false };
            assert_eq!(send(&mut Link::default(), 0, moderator, m.clone()), [Act::Denied { of, reason: "role" }]);
            for role in ["host", "operator"] {
                // Neither asks for control of the laptop.
                let s = Standing { role, controller: false, talker: false };
                assert!(matches!(send(&mut Link::default(), 0, s, m.clone())[..], [Act::Mark(_) | Act::Device(_)]), "{role} {m}");
            }
        }
        // Out of range, half a message, and what the page may not set at all.
        for m in [json!({"type": "device.set_volume", "level": 1.5, "muted": false}), json!({"type": "device.set_volume", "level": 0.5}), json!({"type": "device.set_brightness", "level": -1})] {
            assert!(send(&mut Link::default(), 0, HOST, m.clone()).is_empty(), "{m}");
        }
    }

    #[test]
    fn the_host_and_an_operator_point_without_control_and_the_dot_goes_by_itself() {
        let point = |kind: &str, n: u64| json!({"type": kind, "x": 0.5, "y": 0.25, "n": n});
        let hide = json!({"type": "pointer.hide"});
        let moderator = Standing { role: "moderator", controller: true, talker: false };
        assert_eq!(send(&mut Link::default(), 0, moderator, point("pointer.click", 1)), [Act::Denied { of: "pointer.click".into(), reason: "role" }]);
        for role in ["host", "operator"] {
            let s = Standing { role, controller: false, talker: false };
            let mut l = Link::default();
            let moved = l.message(Channel::Pointer, 100, s, point("pointer.move", 5).to_string().as_bytes());
            assert_eq!(moved, [Act::Point(Message::PointerMove { x: 0.5, y: 0.25 })]);
            assert!(l.message(Channel::Pointer, 110, s, point("pointer.move", 4).to_string().as_bytes()).is_empty(), "older");
            assert!(l.message(Channel::Pointer, 120, s, point("pointer.click", 9).to_string().as_bytes()).is_empty(), "wrong channel");
            assert!(!l.holds_anything(), "nothing is pressed");
            assert!(l.tick(100 + POINT_MS - 1).is_empty());
            assert_eq!(l.tick(100 + POINT_MS), [Act::Point(Message::PointerHide {})]);
            assert!(l.tick(100 + POINT_MS * 2).is_empty());
            assert!(l.unpoint().is_empty());
            assert_eq!(send(&mut l, 9_000, s, point("pointer.click", 10)).len(), 1);
            assert_eq!(send(&mut l, 9_001, s, hide.clone()), [Act::Point(Message::PointerHide {})]);
            assert!(send(&mut l, 9_002, s, hide.clone()).is_empty());
        }
        // Out of the picture, and more than a person's hand makes.
        assert!(send(&mut Link::default(), 0, HOST, json!({"type": "pointer.move", "x": 1.5, "y": 0.0})).is_empty());
        let mut l = Link::default();
        let obeyed = (0..200).filter(|i| !send(&mut l, 5_000 + i, HOST, point("pointer.move", *i)).is_empty()).count();
        assert_eq!(obeyed, MAX_POINTS_A_SECOND);
    }

    #[test]
    fn late_input_is_dropped_but_a_release_never_is() {
        let mut l = Link::default();
        let at = |mut m: Value, at: u64| {
            m["at"] = json!(at);
            m
        };
        assert_eq!(send(&mut l, 10_000, HOST, at(key("a", true), 1_000)).len(), 1, "sets the offset");
        assert_eq!(send(&mut l, 10_600, HOST, at(key("b", true), 1_100)).len(), 1, "500 ms behind is allowed");
        assert_eq!(send(&mut l, 10_800, HOST, at(key("c", true), 1_200)), [Act::Denied { of: "control.key".into(), reason: "late" }]);
        let move_late = json!({"type": "control.move", "x": 0.1, "y": 0.1, "at": 1_300, "n": 1});
        assert!(send(&mut l, 12_000, HOST, move_late).iter().all(|a| !matches!(a, Act::Input(_))));
        assert_eq!(released(&send(&mut l, 99_000, HOST, at(key("a", false), 1_400))), 1);
    }

    #[test]
    fn the_offset_forgets_after_thirty_seconds() {
        let mut l = Link::default();
        let m = |at: u64| json!({"type": "control.move", "x": 0.5, "y": 0.5, "at": at, "n": at});
        assert_eq!(send(&mut l, 1_000, HOST, m(1_000)).len(), 1);
        // The page's clock drifted 2 s behind: late at first, and then the new normal.
        assert!(send(&mut l, 5_000, HOST, m(3_000)).iter().all(|a| !matches!(a, Act::Input(_))));
        assert_eq!(send(&mut l, 40_000, HOST, m(38_000)).len(), 1);
    }

    #[test]
    fn an_older_move_is_dropped() {
        let mut l = Link::default();
        let m = |n: u64| json!({"type": "control.move", "x": 0.5, "y": 0.5, "n": n});
        assert_eq!(send(&mut l, 0, HOST, m(5)).len(), 1);
        assert!(send(&mut l, 0, HOST, m(4)).is_empty());
    }

    #[test]
    fn held_keys_and_buttons_go_when_the_holds_stop() {
        let mut l = Link::default();
        send(&mut l, 1_000, HOST, key("a", true));
        send(&mut l, 1_100, HOST, json!({"type": "control.click", "x": 0.2, "y": 0.3, "button": "left", "action": "down"}));
        assert!(l.tick(1_900).is_empty());
        send(&mut l, 1_900, HOST, json!({"type": "control.hold", "keys": ["a"], "buttons": ["left"]}));
        assert!(l.tick(2_800).is_empty());
        assert_eq!(released(&l.tick(2_900)), 2);
        assert!(!l.holds_anything() && l.tick(9_000).is_empty());
    }

    #[test]
    fn a_hold_that_leaves_something_out_releases_it() {
        let mut l = Link::default();
        send(&mut l, 0, HOST, key("a", true));
        send(&mut l, 0, HOST, key("b", true));
        let acts = send(&mut l, 100, HOST, json!({"type": "control.hold", "keys": ["b"], "buttons": []}));
        assert_eq!(acts, [Act::Input(Message::ControlKey { key: "a".into(), down: false, modifiers: vec![] })]);
    }

    #[test]
    fn release_all_is_obeyed_even_after_control_is_gone() {
        let mut l = Link::default();
        send(&mut l, 0, HOST, key("a", true));
        assert_eq!(released(&send(&mut l, 10, Standing { controller: false, ..HOST }, json!({"type": "control.release_all"}))), 1);
        assert!(send(&mut l, 20, HOST, key("z", false)).is_empty(), "an up for what was never down does nothing");
    }

    #[test]
    fn the_pointer_channel_carries_only_moves() {
        let mut l = Link::default();
        let m = key("a", true).to_string();
        assert!(l.message(Channel::Pointer, 0, HOST, m.as_bytes()).is_empty());
        assert!(l.message(Channel::Keys, 0, HOST, b"{nope").is_empty());
        assert!(l.message(Channel::Keys, 0, HOST, br#"{"type":"surprise"}"#).is_empty());
        assert!(l.message(Channel::Keys, 0, HOST, &vec![b' '; MAX_MESSAGE + 1]).is_empty());
    }

    #[test]
    fn points_outside_the_picture_and_wild_scrolls_are_not_passed_on() {
        let mut l = Link::default();
        assert!(send(&mut l, 0, HOST, json!({"type": "control.click", "x": 2.0, "y": 0.1, "button": "left", "action": "down"})).is_empty());
        let acts = send(&mut l, 0, HOST, json!({"type": "control.scroll", "x": 0.5, "y": 0.5, "dx": 0, "dy": -900}));
        assert_eq!(acts, [Act::Input(Message::ControlScroll { x: 0.5, y: 0.5, dx: 0.0, dy: -20.0 })]);
    }

    #[test]
    fn marks_calibration_and_asking_are_for_host_and_operator() {
        let mut l = Link::default();
        let moderator = Standing { role: "moderator", controller: false, talker: false };
        for (i, m) in [json!({"type": "mark.clear"}), json!({"type": "calibrate"}), json!({"type": "permission.ask", "permission": "camera"})].into_iter().enumerate() {
            assert!(matches!(send(&mut l, 2_000 * i as u64, moderator, m.clone())[..], [Act::Denied { reason: "role", .. }]));
            assert_eq!(send(&mut l, 2_000 * i as u64, Standing { role: "operator", ..HOST }, m).len(), 1);
        }
        let begin = json!({"type": "mark.begin", "id": "a", "tool": "pen", "color": "#B42318", "points": [{"x": 0.1, "y": 0.2}]});
        assert!(matches!(send(&mut l, 9_000, HOST, begin)[..], [Act::Mark(Message::MarkBegin { .. })]));
    }

    /// A session asks the tester nothing by itself (PROTOCOL.md 6.19), so the crew can ask for any of the five.
    #[test]
    fn the_crew_may_ask_for_any_of_the_five() {
        for name in crate::control::PERMISSION_NAMES {
            let acts = send(&mut Link::default(), 0, HOST, json!({"type": "permission.ask", "permission": name}));
            assert!(matches!(acts[..], [Act::Ask(asked)] if asked == *name), "{name}: {acts:?}");
        }
    }

    #[test]
    fn talk_is_wanted_until_let_go_and_asks_the_server_when_not_yet_theirs() {
        let mut l = Link::default();
        let moderator = Standing { role: "moderator", controller: false, talker: false };
        assert_eq!(send(&mut l, 0, moderator, json!({"type": "talk.on"})), [Act::PollNow]);
        assert!(l.talk_wanted);
        send(&mut l, 1, moderator, json!({"type": "talk.off"}));
        assert!(!l.talk_wanted);
    }

    #[test]
    fn one_key_frame_a_second_for_each_picture() {
        let mut l = Link::default();
        let m = json!({"type": "keyframe", "stream": "screen"});
        assert_eq!(send(&mut l, 5_000, HOST, m.clone()), [Act::Keyframe(true)]);
        assert!(send(&mut l, 5_900, HOST, m.clone()).is_empty());
        assert_eq!(send(&mut l, 5_900, HOST, json!({"type": "keyframe", "stream": "camera"})), [Act::Keyframe(false)]);
        assert_eq!(send(&mut l, 6_000, HOST, m).len(), 1);
    }

    /// Every message the page can send, from every role, and from one the server does not name.
    #[test]
    fn every_message_for_every_role() {
        let begin = json!({"type": "mark.begin", "id": "a", "tool": "pen", "color": "#B42318", "points": [{"x": 0.1, "y": 0.2}]});
        let crew = [
            begin,
            json!({"type": "mark.points", "id": "a", "points": [{"x": 0.1, "y": 0.2}]}),
            json!({"type": "mark.end", "id": "a"}),
            json!({"type": "mark.erase", "id": "a"}),
            json!({"type": "mark.clear"}),
            json!({"type": "control.move", "x": 0.5, "y": 0.5, "n": 1}),
            json!({"type": "control.click", "x": 0.5, "y": 0.5, "button": "left", "action": "down"}),
            key("a", true),
            json!({"type": "control.scroll", "x": 0.5, "y": 0.5, "dx": 0, "dy": 1}),
            json!({"type": "calibrate"}),
            json!({"type": "permission.ask", "permission": "mic"}),
            json!({"type": "device.set_volume", "level": 0.4, "muted": false}),
            json!({"type": "device.set_brightness", "level": 0.7}),
        ];
        let all_three = [json!({"type": "talk.on"}), json!({"type": "permit", "permit": "p"}), json!({"type": "streams"}), json!({"type": "keyframe", "stream": "screen"})];
        // These only undo what the connection did, so whoever sends them is obeyed.
        let releases = [json!({"type": "talk.off"}), json!({"type": "control.release_all"}), json!({"type": "control.hold", "keys": [], "buttons": []}), key("a", false)];
        for role in ["host", "operator", "moderator", "viewer", ""] {
            let standing = Standing { role, controller: true, talker: true };
            let refused = |m: &Value| matches!(send(&mut Link::default(), 0, standing, m.clone())[..], [Act::Denied { reason: "role", .. }]);
            for m in &crew {
                assert_eq!(refused(m), !matches!(role, "host" | "operator"), "{role} {m}");
            }
            for m in &all_three {
                assert_eq!(refused(m), !matches!(role, "host" | "operator" | "moderator"), "{role} {m}");
            }
            for m in &releases {
                assert!(!refused(m), "{role} {m}");
            }
        }
    }
}

#[cfg(test)]
mod side_panel_tests {
    use super::*;
    use serde_json::json;

    fn acts(role: &str, m: Value) -> Vec<Act> {
        let standing = Standing { role, controller: false, talker: false };
        Link::default().message(Channel::Keys, 5_000, standing, m.to_string().as_bytes())
    }

    #[test]
    fn the_panel_is_the_hosts_and_operators_and_the_heatmap_anybodys_who_watches() {
        let command = json!({"type": "command", "request_id": "w1", "name": "power.mode", "mode": "low"});
        for role in ["host", "operator"] {
            assert!(matches!(&acts(role, command.clone())[..], [Act::Command(c)] if c.name == "power.mode" && c.mode.as_deref() == Some("low")), "{role}");
            assert_eq!(acts(role, json!({"type": "identify"})), [Act::Identify]);
            assert_eq!(acts(role, json!({"type": "device.set_bluetooth", "on": false})), [Act::Device(Message::DeviceSetBluetooth { on: false })]);
        }
        for m in [command, json!({"type": "identify"}), json!({"type": "device.set_bluetooth", "on": false})] {
            assert!(matches!(&acts("moderator", m)[..], [Act::Denied { reason: "role", .. }]));
        }
        for role in ["host", "operator", "moderator"] {
            assert_eq!(acts(role, json!({"type": "heat", "on": true})), [Act::Heat(true)]);
        }
        assert!(matches!(&acts("viewer", json!({"type": "heat", "on": true}))[..], [Act::Denied { .. }]));
        assert_eq!(acts("host", json!({"type": "heat"})), []);
        assert_eq!(acts("host", json!({"type": "command"})), []);
    }
}
