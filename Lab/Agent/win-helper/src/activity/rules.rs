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

const MENU: i32 = 50009;
const MENU_ITEM: i32 = 50011;
/// How far up a menu item's menus are looked for.
pub const MENU_DEPTH: usize = 12;

/// Every tab of a web browser is named after its page, the ones behind too.
const BROWSERS: &[&str] = &[
    "chrome.exe", "msedge.exe", "firefox.exe", "brave.exe", "vivaldi.exe", "opera.exe", "chromium.exe", "arc.exe", "iexplore.exe",
    "waterfox.exe", "librewolf.exe", "thorium.exe",
];

/// Jump lists and notifications: documents and messages by name.
const CONTENT_APPS: &[&str] = &["shellexperiencehost.exe"];

/// What was read around the element. Window titles are only compared with, never sent.
#[derive(Debug, Default)]
pub struct Words {
    /// Only read when `wants_name` said so.
    pub name: Option<String>,
    /// The names of the menus above a menu item, nearest first; `None` when one could not be read.
    pub menus: Option<Vec<String>>,
    pub titles: Vec<String>,
    /// A tab with a close button of its own.
    pub closable: bool,
}

/// The menus and parent menu items above element `index`, nearest first.
pub fn menus_above(chain: &[Node], index: usize) -> Vec<usize> {
    chain.iter().enumerate().skip(index + 1).filter(|(_, n)| matches!(n.control_type, MENU | MENU_ITEM)).map(|(i, _)| i).collect()
}

/// One line. Empty for what has several lines or is too long to be a name.
fn clean(raw: &str) -> String {
    let raw = raw.trim();
    if raw.chars().count() > NAME_IS_TEXT || raw.contains(['\n', '\r']) {
        return String::new();
    }
    raw.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// The name is a window's title or part of it, whatever the case (as on the Mac, however short it is).
fn in_a_title(name: &str, titles: &[String]) -> bool {
    let name = name.to_lowercase();
    !name.is_empty() && titles.iter().any(|t| t.split_whitespace().collect::<Vec<_>>().join(" ").to_lowercase().contains(&name))
}

/// A menu whose items are pages, documents and windows by name. English names only.
fn lists_content(menu: &str) -> bool {
    let menu = menu.replace('&', "").to_lowercase();
    let menu = menu.trim_end_matches(['.', '\u{2026}', ' ']);
    matches!(menu, "history" | "bookmarks" | "favorites" | "favourites" | "window" | "windows" | "tab" | "tabs")
        || menu.starts_with("jump list")
        || menu.split_whitespace().any(|w| w == "recent" || w == "recently")
}

/// The label as sent: at most 60 characters, and empty for anything that may be content or a title.
pub fn label(role: &str, app: &str, words: &Words) -> String {
    let name = clean(words.name.as_deref().unwrap_or_default());
    let tab = role == "tab" && (words.closable || BROWSERS.contains(&app));
    // A full path is a file, listed by name (a recent-files entry).
    let path = name.contains(":\\") || name.starts_with("\\\\");
    let listed = role == "menuitem" && words.menus.as_ref().is_none_or(|m| m.iter().any(|m| lists_content(m)));
    if tab || path || listed || CONTENT_APPS.contains(&app) || in_a_title(&name, &words.titles) {
        return String::new();
    }
    name.chars().take(NAME_LIMIT).collect()
}

/// A menu item's top menu: the outermost one that has a name. A right-click menu has none worth saying.
fn top_menu(words: &Words) -> String {
    let Some(menus) = &words.menus else { return String::new() };
    let top = menus.iter().rev().map(|m| clean(&m.replace('&', ""))).find(|m| !m.is_empty()).unwrap_or_default();
    let context = matches!(top.to_lowercase().as_str(), "context" | "context menu");
    let title = words.titles.iter().any(|t| t.to_lowercase() == top.to_lowercase());
    if context || title {
        return String::new();
    }
    top.chars().take(NAME_LIMIT).collect()
}

/// The `element` event. `None`: the click or the element is not on the captured display.
#[allow(clippy::too_many_arguments)]
pub fn element(t: u64, app: &App, node: &Node, words: &Words, class: &str, x: i32, y: i32, display: Area) -> Option<Value> {
    let (cx, cy) = unit_point(x, y, display)?;
    let (l, top, r, b) = node.rect;
    let unit_x = |v: i32| (f64::from(v - display.left) / f64::from(display.width)).clamp(0.0, 1.0);
    let unit_y = |v: i32| (f64::from(v - display.top) / f64::from(display.height)).clamp(0.0, 1.0);
    let (bx, by) = (unit_x(l), unit_y(top));
    let role = role(node.control_type);
    let name = if wants_name(node, class) { label(role, &app.id, words) } else { String::new() };
    let ctx = if role == "menuitem" && !node.password { top_menu(words) } else { String::new() };
    Some(json!({
        "type": "activity.event", "t": t, "kind": "element", "app": app.name, "id": app.id,
        "role": role, "name": name, "ctx": ctx,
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

    fn words(name: &str, titles: &[&str]) -> Words {
        Words { name: Some(name.into()), menus: Some(vec![]), titles: titles.iter().map(|t| t.to_string()).collect(), closable: false }
    }

    fn under(menus: &[&str]) -> Words {
        Words { menus: Some(menus.iter().map(|m| m.to_string()).collect()), ..words("Secret page", &[]) }
    }

    #[test]
    fn a_button_is_named_with_its_place_as_unit_points() {
        let e = element(9, &app(), &node(BUTTON, (100, 50, 200, 100)), &words("  New   Note ", &["a.txt - Notepad"]), "Notepad", 150, 75, D).unwrap();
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
            assert_eq!(element(0, &app(), &n, &words(secret, &[]), "", 1, 1, D).unwrap()["name"], "", "{control_type}");
        }
        let password = Node { password: true, ..node(EDIT, (0, 0, 10, 10)) };
        assert!(!wants_name(&password, ""));
        assert_eq!(element(0, &app(), &password, &words(secret, &[]), "", 1, 1, D).unwrap()["name"], "");
        assert_eq!(element(0, &app(), &node(EDIT, (0, 0, 10, 10)), &words("Email", &[]), "", 1, 1, D).unwrap()["name"], "Email");
        assert!(!wants_name(&node(BUTTON, (0, 0, 1, 1)), "Shell_TrayWnd"));
        assert_eq!(label("button", "a.exe", &words("two\nlines", &[])), "");
        assert_eq!(label("link", "a.exe", &words(&"x".repeat(121), &[])), "");
        assert_eq!(label("link", "a.exe", &words(&"é".repeat(90), &[])).chars().count(), 60);
    }

    #[test]
    fn nothing_that_is_part_of_a_window_title_whatever_its_role_or_length() {
        for role in ["button", "link", "menuitem", "tab", "checkbox", "radio", "textbox", "combobox"] {
            assert_eq!(label(role, "a.exe", &words("budget", &["Other", "BUDGET  2027 - Word"])), "", "{role}");
        }
        assert_eq!(label("button", "a.exe", &words("OK", &["Notebook"])), "", "short names too, as on the Mac");
        assert_eq!(label("button", "a.exe", &words("Save changes", &["Save"])), "Save changes");
        assert_eq!(label("button", "a.exe", &words("Save", &[""])), "Save");
    }

    #[test]
    fn a_browsers_tabs_and_closable_tabs_have_no_name() {
        let w = words("Network", &["Settings"]);
        assert_eq!(label("tab", "control.exe", &w), "Network");
        for browser in ["chrome.exe", "msedge.exe", "firefox.exe"] {
            assert_eq!(label("tab", browser, &w), "", "{browser}");
            assert_eq!(label("button", browser, &w), "Network");
        }
        let closable = Words { closable: true, ..words("Network", &[]) };
        assert_eq!(label("tab", "code.exe", &closable), "");
    }

    #[test]
    fn menu_items_that_are_pages_documents_or_windows_have_no_name() {
        for menu in ["History", "&Bookmarks", "Favorites", "Favourites", "Window", "Tab", "Open &Recent", "Recently closed", "Recent files", "Jump List for Word"] {
            assert_eq!(label("menuitem", "a.exe", &under(&[menu])), "", "{menu}");
            assert_eq!(label("menuitem", "a.exe", &under(&["More", menu])), "", "{menu} further up");
        }
        assert_eq!(label("menuitem", "a.exe", &under(&["File"])), "Secret page");
        assert_eq!(label("menuitem", "a.exe", &Words { menus: None, ..words("x", &[]) }), "", "a menu that could not be read");
        assert_eq!(label("menuitem", "a.exe", &words(r"1 C:\Users\t\a.txt", &[])), "");
        assert_eq!(label("button", "shellexperiencehost.exe", &words("Report.docx", &[])), "");
    }

    #[test]
    fn a_menu_item_says_its_top_menu() {
        let at = |t| node(t, (0, 0, 9, 9));
        let chain = [at(MENU_ITEM), at(MENU), at(MENU_ITEM), at(PANE), at(MENU)];
        assert_eq!(menus_above(&chain, 0), vec![1, 2, 4]);
        let ctx = |menus: &[&str], t| element(0, &app(), &at(t), &under(menus), "", 1, 1, D).unwrap()["ctx"].clone();
        assert_eq!(ctx(&["Export as", "Export as", "&File", ""], MENU_ITEM), "File");
        assert_eq!(ctx(&[], MENU_ITEM), "", "a menu bar item");
        assert_eq!(ctx(&["Context"], MENU_ITEM), "");
        assert_eq!(ctx(&["File"], BUTTON), "");
    }

    #[test]
    fn a_label_inside_a_button_is_the_button_and_a_wrong_box_is_nothing() {
        let chain = [node(TEXT, (10, 10, 20, 20)), node(PANE, (5, 5, 30, 30)), node(BUTTON, (0, 0, 40, 40))];
        assert_eq!(choose(&chain, 15, 15), Some(2));
        assert_eq!(choose(&chain[..2], 15, 15), Some(0));
        assert_eq!(choose(&chain, 100, 100), None);
        assert_eq!(choose(&[], 1, 1), None);
        let inactive = element(0, &app(), &chain[0], &Words::default(), "", 15, 15, D).unwrap();
        assert_eq!((inactive["active"].as_bool(), inactive["role"].as_str()), (Some(false), Some("text")));
        let disabled = Node { enabled: false, ..node(BUTTON, (0, 0, 10, 10)) };
        assert_eq!(element(0, &app(), &disabled, &Words::default(), "", 1, 1, D).unwrap()["active"], false);
    }

    #[test]
    fn other_displays_are_left_out_and_boxes_stay_on_this_one() {
        // A second display to the left has negative coordinates.
        assert!(element(0, &app(), &node(BUTTON, (-300, 0, -200, 10)), &Words::default(), "", -250, 5, D).is_none());
        let e = element(0, &app(), &node(BUTTON, (-100, 450, 100, 600)), &Words::default(), "", 50, 480, D).unwrap();
        assert_eq!(e["box"], json!([0.0, 0.9, 0.1, 0.09999999999999998]));
        // A 4K display at 200 %: physical pixels in, unit points out.
        let big = Area { left: 0, top: 0, width: 3840, height: 2160 };
        assert_eq!(element(0, &app(), &node(BUTTON, (0, 0, 3840, 2160)), &Words::default(), "", 1920, 540, big).unwrap()["click"], json!([0.5, 0.25]));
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
