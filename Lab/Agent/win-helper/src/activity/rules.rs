//! What `activity.event` (PROTOCOL.md 6.24) says, decided without a PC. Names are sent only for things one presses or
//! opens and as a field's label; never text content, values, anything about a password field, or a window title.

use serde_json::{json, Value};

use crate::input::inject::Area;
use crate::input::log::unit_point;

/// Given up on an element after this.
pub const ELEMENT_LIMIT_MS: u128 = 250;
pub const IDLE_AFTER_US: u64 = 10_000_000;
const NAME_LIMIT: usize = 60;
/// A "name" longer than this, or of several lines, is somebody's text and not a label.
const NAME_IS_TEXT: usize = 120;
/// How far up a click on a label or picture looks for the thing that is pressed.
pub const CLIMB: usize = 3;

/// An app: the name it gives itself and its executable.
#[derive(Debug, Clone, PartialEq)]
pub struct App {
    pub name: String,
    pub id: String,
}

/// One accessibility element (the name is asked for separately, and only when it may be sent).
#[derive(Debug, Clone, PartialEq)]
pub struct Node {
    /// UI Automation's control type id.
    pub control_type: i32,
    pub password: bool,
    pub enabled: bool,
    /// It has a pattern that presses, toggles, selects or opens.
    pub invokable: bool,
    /// left, top, right, bottom in physical pixels of the virtual desktop.
    pub rect: (i32, i32, i32, i32),
}

/// The role words, from UI Automation's control types (50000...).
pub fn role(control_type: i32) -> &'static str {
    match control_type {
        50000 | 50031 => "button",
        50002 => "checkbox",
        50003 => "combobox",
        50004 | 50016 => "textbox",
        50005 => "link",
        50006 => "image",
        50007 | 50029 => "listitem",
        50011 => "menuitem",
        50013 => "radio",
        50015 => "slider",
        50019 => "tab",
        50020 => "text",
        50024 => "treeitem",
        50030 => "document",
        _ => "other",
    }
}

/// Pressed or opened (named), or a field (its label). A row, a cell, text and a document are content.
fn may_be_named(role: &str) -> bool {
    matches!(role, "button" | "link" | "menuitem" | "tab" | "checkbox" | "radio" | "textbox" | "combobox")
}

fn pressable(role: &str) -> bool {
    may_be_named(role) || matches!(role, "slider" | "listitem" | "treeitem")
}

fn contains(rect: (i32, i32, i32, i32), x: i32, y: i32) -> bool {
    x >= rect.0 && y >= rect.1 && x < rect.2 && y < rect.3
}

/// Which of the chain (the element hit, then its parents) the click was on: a label or picture inside a button is the
/// button. `None`: the element is not where the click was, so it cannot be told.
pub fn choose(chain: &[Node], x: i32, y: i32) -> Option<usize> {
    let hit = chain.first().filter(|n| contains(n.rect, x, y))?;
    if pressable(role(hit.control_type)) || hit.invokable || !matches!(role(hit.control_type), "text" | "image" | "other") {
        return Some(0);
    }
    let parent = chain.iter().enumerate().skip(1).take(CLIMB).find(|(_, n)| pressable(role(n.control_type)) && contains(n.rect, x, y));
    Some(parent.map_or(0, |(i, _)| i))
}

/// Taskbar buttons, thumbnails and the task switcher are named after windows.
pub fn shows_window_titles(class: &str) -> bool {
    const CLASSES: &[&str] = &[
        "Shell_TrayWnd",
        "Shell_SecondaryTrayWnd",
        "TaskListThumbnailWnd",
        "XamlExplorerHostIslandWindow",
        "MultitaskingViewFrame",
        "TaskSwitcherWnd",
        "NotifyIconOverflowWindow",
        "TopLevelWindowForOverflowXamlIsland",
    ];
    CLASSES.contains(&class)
}

/// Whether the name of this node may be asked for at all.
pub fn wants_name(node: &Node, class: &str) -> bool {
    !node.password && may_be_named(role(node.control_type)) && !shows_window_titles(class)
}

/// The label as sent: one line, at most 60 characters, and nothing that is the window's title (a browser or editor tab
/// is named after its page or file).
pub fn label(raw: &str, role: &str, title: &str) -> String {
    let raw = raw.trim();
    if raw.chars().count() > NAME_IS_TEXT || raw.contains(['\n', '\r']) {
        return String::new();
    }
    let name = raw.split_whitespace().collect::<Vec<_>>().join(" ");
    let (low, title) = (name.to_lowercase(), title.split_whitespace().collect::<Vec<_>>().join(" ").to_lowercase());
    if !low.is_empty() && (low == title || (role == "tab" && title.contains(&low))) {
        return String::new();
    }
    name.chars().take(NAME_LIMIT).collect()
}

/// The `element` event. `name` is the raw name, only given when `wants_name` said so. `None`: the click or the element
/// is not on the captured display.
#[allow(clippy::too_many_arguments)]
pub fn element(t: u64, app: &App, node: &Node, name: Option<&str>, class: &str, title: &str, x: i32, y: i32, display: Area) -> Option<Value> {
    let (cx, cy) = unit_point(x, y, display)?;
    let (l, top, r, b) = node.rect;
    let unit_x = |v: i32| (f64::from(v - display.left) / f64::from(display.width)).clamp(0.0, 1.0);
    let unit_y = |v: i32| (f64::from(v - display.top) / f64::from(display.height)).clamp(0.0, 1.0);
    let (bx, by) = (unit_x(l), unit_y(top));
    let role = role(node.control_type);
    let name = name.filter(|_| wants_name(node, class)).map(|n| label(n, role, title)).unwrap_or_default();
    Some(json!({
        "type": "activity.event", "t": t, "kind": "element", "app": app.name, "id": app.id,
        "role": role, "name": name, "ctx": "",
        "box": [bx, by, unit_x(r) - bx, unit_y(b) - by], "click": [cx, cy],
        "active": node.enabled && (pressable(role) || node.invokable),
    }))
}

/// The answer is only about the click if the screen under it did not change meanwhile: the same window is still under
/// the point, and the window in front is the one that was, or the clicked one (the click brought it forward).
pub fn still_there(front_at_click: u64, front_now: u64, clicked: u64, under_now: u64) -> bool {
    under_now == clicked && (front_now == front_at_click || front_now == clicked)
}

/// `app` on every change, and once at the start.
#[derive(Debug, Default)]
pub struct Apps(Option<App>);

impl Apps {
    pub fn front(&mut self, app: App, t: u64) -> Option<Value> {
        if self.0.as_ref() == Some(&app) {
            return None;
        }
        let event = json!({"type": "activity.event", "t": t, "kind": "app", "app": app.name, "id": app.id});
        self.0 = Some(app);
        Some(event)
    }
}

/// No mouse or key for 10 s, and the first one after that.
#[derive(Debug)]
pub struct Idle {
    last: u64,
    idle: bool,
}

fn idle_event(t: u64, on: bool) -> Value {
    json!({"type": "activity.event", "t": t, "kind": "idle", "on": on})
}

impl Idle {
    pub fn new(t: u64) -> Idle {
        Idle { last: t, idle: false }
    }

    pub fn input(&mut self, t: u64) -> Option<Value> {
        self.last = t;
        std::mem::take(&mut self.idle).then(|| idle_event(t, false))
    }

    pub fn tick(&mut self, now: u64) -> Option<Value> {
        if self.idle || now.saturating_sub(self.last) < IDLE_AFTER_US {
            return None;
        }
        self.idle = true;
        Some(idle_event(self.last + IDLE_AFTER_US, true))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const BUTTON: i32 = 50000;
    const TEXT: i32 = 50020;
    const PANE: i32 = 50033;
    const EDIT: i32 = 50004;

    fn node(control_type: i32, rect: (i32, i32, i32, i32)) -> Node {
        Node { control_type, password: false, enabled: true, invokable: false, rect }
    }

    fn app() -> App {
        App { name: "Notepad".into(), id: "notepad.exe".into() }
    }

    const D: Area = Area { left: 0, top: 0, width: 1000, height: 500 };

    #[test]
    fn a_button_is_named_with_its_place_as_unit_points() {
        let e = element(9, &app(), &node(BUTTON, (100, 50, 200, 100)), Some("  New   Note "), "Notepad", "a.txt - Notepad", 150, 75, D).unwrap();
        assert_eq!(
            e,
            json!({"type":"activity.event","t":9,"kind":"element","app":"Notepad","id":"notepad.exe","role":"button","name":"New Note","ctx":"",
                "box":[0.1,0.1,0.1,0.1],"click":[0.15,0.15],"active":true})
        );
    }

    #[test]
    fn content_passwords_and_titles_are_never_named() {
        let secret = "secret words";
        for control_type in [TEXT, PANE, 50007, 50029, 50024, 50030, 50032, 50037, 50006, 50015] {
            let n = node(control_type, (0, 0, 10, 10));
            assert!(!wants_name(&n, ""), "{control_type}");
            assert_eq!(element(0, &app(), &n, Some(secret), "", "", 1, 1, D).unwrap()["name"], "", "{control_type}");
        }
        let password = Node { password: true, ..node(EDIT, (0, 0, 10, 10)) };
        assert!(!wants_name(&password, ""));
        assert_eq!(element(0, &app(), &password, Some(secret), "", "", 1, 1, D).unwrap()["name"], "");
        assert_eq!(element(0, &app(), &node(EDIT, (0, 0, 10, 10)), Some("Email"), "", "", 1, 1, D).unwrap()["name"], "Email");
        assert!(!wants_name(&node(BUTTON, (0, 0, 1, 1)), "Shell_TrayWnd"));
        assert_eq!(label("Report.docx - Word", "button", "report.docx  - word"), "");
        assert_eq!(label("Bank statement", "tab", "Bank statement - Google Chrome"), "");
        assert_eq!(label("Save", "button", "Save changes?"), "Save");
        assert_eq!(label("two\nlines", "button", ""), "");
        assert_eq!(label(&"x".repeat(121), "link", ""), "");
        assert_eq!(label(&"é".repeat(90), "link", "").chars().count(), 60);
    }

    #[test]
    fn a_label_inside_a_button_is_the_button_and_a_wrong_box_is_nothing() {
        let chain = [node(TEXT, (10, 10, 20, 20)), node(PANE, (5, 5, 30, 30)), node(BUTTON, (0, 0, 40, 40))];
        assert_eq!(choose(&chain, 15, 15), Some(2));
        assert_eq!(choose(&chain[..2], 15, 15), Some(0));
        assert_eq!(choose(&chain, 100, 100), None);
        assert_eq!(choose(&[], 1, 1), None);
        let inactive = element(0, &app(), &chain[0], None, "", "", 15, 15, D).unwrap();
        assert_eq!((inactive["active"].as_bool(), inactive["role"].as_str()), (Some(false), Some("text")));
        let disabled = Node { enabled: false, ..node(BUTTON, (0, 0, 10, 10)) };
        assert_eq!(element(0, &app(), &disabled, None, "", "", 1, 1, D).unwrap()["active"], false);
    }

    #[test]
    fn other_displays_are_left_out_and_boxes_stay_on_this_one() {
        // A second display to the left has negative coordinates.
        assert!(element(0, &app(), &node(BUTTON, (-300, 0, -200, 10)), None, "", "", -250, 5, D).is_none());
        let e = element(0, &app(), &node(BUTTON, (-100, 450, 100, 600)), None, "", "", 50, 480, D).unwrap();
        assert_eq!(e["box"], json!([0.0, 0.9, 0.1, 0.09999999999999998]));
        // A 4K display at 200 %: physical pixels in, unit points out.
        let big = Area { left: 0, top: 0, width: 3840, height: 2160 };
        assert_eq!(element(0, &app(), &node(BUTTON, (0, 0, 3840, 2160)), None, "", "", 1920, 540, big).unwrap()["click"], json!([0.5, 0.25]));
    }

    #[test]
    fn an_answer_after_the_screen_changed_is_dropped() {
        assert!(still_there(1, 1, 1, 1));
        assert!(still_there(1, 2, 2, 2), "the click brought its window forward");
        assert!(still_there(1, 1, 7, 7), "a menu of the window in front");
        assert!(!still_there(1, 3, 1, 1), "another window came up");
        assert!(!still_there(1, 1, 7, 1), "the menu closed before it could be read");
    }

    #[test]
    fn app_is_said_on_change_only() {
        let mut apps = Apps::default();
        assert_eq!(apps.front(app(), 1).unwrap(), json!({"type":"activity.event","t":1,"kind":"app","app":"Notepad","id":"notepad.exe"}));
        assert!(apps.front(app(), 2).is_none());
        assert!(apps.front(App { name: "Paint".into(), id: "mspaint.exe".into() }, 3).is_some());
    }

    #[test]
    fn idle_after_ten_quiet_seconds_and_off_at_the_first_input() {
        let mut idle = Idle::new(1_000_000);
        assert!(idle.tick(10_999_999).is_none());
        assert_eq!(idle.tick(11_500_000).unwrap(), json!({"type":"activity.event","t":11_000_000,"kind":"idle","on":true}));
        assert!(idle.tick(30_000_000).is_none());
        assert_eq!(idle.input(31_000_000).unwrap(), json!({"type":"activity.event","t":31_000_000,"kind":"idle","on":false}));
        assert!(idle.input(31_100_000).is_none());
        assert!(idle.tick(40_000_000).is_none());
    }
}
