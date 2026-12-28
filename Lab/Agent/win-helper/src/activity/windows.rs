//! Looking at the PC: the window in front (with a WinEvent hook to say when it changes) and UI Automation for what is
//! under a click. Only control types, states and places are read for every element; a name is read only when
//! `rules::wants_name` allows it. Coordinates are physical pixels (the process is per-monitor DPI aware, main.rs).

use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::OnceLock;

use windows::core::{Interface, BOOL};
use windows::Win32::Foundation::{HWND, LPARAM, POINT};
use windows::Win32::System::Com::{CoCreateInstance, CoInitializeEx, CLSCTX_INPROC_SERVER, COINIT_MULTITHREADED};
use windows::Win32::UI::Accessibility::{
    CUIAutomation8, IUIAutomation, IUIAutomation2, IUIAutomationCacheRequest, IUIAutomationElement, IUIAutomationTreeWalker, SetWinEventHook,
    UIA_BoundingRectanglePropertyId, UIA_ControlTypePropertyId, UIA_IsEnabledPropertyId, UIA_IsExpandCollapsePatternAvailablePropertyId,
    UIA_IsInvokePatternAvailablePropertyId, UIA_IsPasswordPropertyId, UIA_IsSelectionItemPatternAvailablePropertyId,
    UIA_IsTogglePatternAvailablePropertyId, UIA_PROPERTY_ID, HWINEVENTHOOK,
};
use windows::Win32::UI::WindowsAndMessaging::{
    DispatchMessageW, EnumChildWindows, GetAncestor, GetClassNameW, GetForegroundWindow, GetMessageW, GetWindowTextW,
    GetWindowThreadProcessId, TranslateMessage, WindowFromPoint, EVENT_SYSTEM_FOREGROUND, GA_ROOT, MSG, WINEVENT_OUTOFCONTEXT,
};

use super::rules::{App, Node, CLIMB, ELEMENT_LIMIT_MS};
use super::{Activity, Hit, Screen};
use crate::input::inject::Area;
use crate::system::commands::bundle_id_from;
use crate::system::windows_machine::program;

/// Store apps all live in this one; the app itself owns a child window.
const FRAME_HOST: &str = "applicationframehost.exe";

const PATTERNS: [UIA_PROPERTY_ID; 4] = [
    UIA_IsInvokePatternAvailablePropertyId,
    UIA_IsTogglePatternAvailablePropertyId,
    UIA_IsSelectionItemPatternAvailablePropertyId,
    UIA_IsExpandCollapsePatternAvailablePropertyId,
];

// ---- the foreground hook ----

static HOOKED: OnceLock<Activity> = OnceLock::new();

unsafe extern "system" fn foreground(_: HWINEVENTHOOK, _: u32, _: HWND, _: i32, _: i32, _: u32, _: u32) {
    if let Some(activity) = HOOKED.get() {
        activity.front_changed();
    }
}

/// A thread that only hears when another window comes to the front.
pub fn watch_foreground(activity: Activity) {
    if HOOKED.set(activity).is_err() {
        return;
    }
    std::thread::spawn(|| {
        // SAFETY: an out-of-context hook, called on this thread from its message loop, for as long as the process runs.
        unsafe {
            let hook = SetWinEventHook(EVENT_SYSTEM_FOREGROUND, EVENT_SYSTEM_FOREGROUND, None, Some(foreground), 0, 0, WINEVENT_OUTOFCONTEXT);
            if hook.is_invalid() {
                eprintln!("the foreground hook could not be set; the window in front is still looked at");
                return;
            }
            let mut message = MSG::default();
            while GetMessageW(&mut message, None, 0, 0).as_bool() {
                let _ = TranslateMessage(&message);
                DispatchMessageW(&message);
            }
        }
    });
}

/// The window in front, as a number (also for the input hook at the moment of a press).
pub fn front_window() -> u64 {
    // SAFETY: no arguments.
    unsafe { GetForegroundWindow() }.0 as u64
}

// ---- windows and programs ----

fn process_of(window: HWND) -> u32 {
    let mut pid = 0;
    // SAFETY: a valid out pointer; a window that is gone leaves 0.
    unsafe { GetWindowThreadProcessId(window, Some(&mut pid)) };
    pid
}

struct Other {
    host: u32,
    found: u32,
}

unsafe extern "system" fn child(window: HWND, data: LPARAM) -> BOOL {
    let other = &mut *(data.0 as *mut Other);
    let pid = process_of(window);
    if pid != 0 && pid != other.host {
        other.found = pid;
        return false.into();
    }
    true.into()
}

fn file_name(path: &std::path::Path) -> String {
    path.file_name().map(|f| f.to_string_lossy().into_owned()).unwrap_or_default()
}

/// A window's process, looking through the Store apps' frame to the app inside it.
fn owner(window: HWND) -> Option<(u32, PathBuf)> {
    let pid = process_of(window);
    let path = program(pid)?;
    if file_name(&path).eq_ignore_ascii_case(FRAME_HOST) {
        let mut other = Other { host: pid, found: 0 };
        // SAFETY: the callback only runs during this call, with this value.
        let _ = unsafe { EnumChildWindows(Some(window), Some(child), LPARAM(&mut other as *mut Other as isize)) };
        if let Some(inside) = program(other.found) {
            return Some((other.found, inside));
        }
    }
    Some((pid, path))
}

pub struct WindowsScreen {
    names: HashMap<PathBuf, String>,
    automation: Option<Automation>,
    /// The elements of the last look, for `name`.
    found: Vec<IUIAutomationElement>,
}

struct Automation {
    root: IUIAutomation,
    cache: IUIAutomationCacheRequest,
    parents: IUIAutomationTreeWalker,
}

fn automation() -> windows::core::Result<Automation> {
    // SAFETY: standard COM set-up on a thread of our own; UI Automation clients are meant to be in the MTA.
    unsafe {
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        let root: IUIAutomation = CoCreateInstance(&CUIAutomation8, None, CLSCTX_INPROC_SERVER)?;
        // A hung app must not hold the looking thread: each call gives up.
        let limited: IUIAutomation2 = root.cast()?;
        limited.SetConnectionTimeout(ELEMENT_LIMIT_MS as u32)?;
        limited.SetTransactionTimeout(ELEMENT_LIMIT_MS as u32)?;
        limited.SetAutoSetFocus(false)?;
        let cache = root.CreateCacheRequest()?;
        for property in [UIA_ControlTypePropertyId, UIA_IsPasswordPropertyId, UIA_IsEnabledPropertyId, UIA_BoundingRectanglePropertyId] {
            cache.AddProperty(property)?;
        }
        for property in PATTERNS {
            cache.AddProperty(property)?;
        }
        let parents = root.ControlViewWalker()?;
        Ok(Automation { root, cache, parents })
    }
}

/// Whether UI Automation can be used at all (`--selftest`).
pub fn automation_works() -> bool {
    std::thread::spawn(|| automation().is_ok()).join().unwrap_or(false)
}

fn node(element: &IUIAutomationElement) -> Option<Node> {
    // SAFETY: cached properties of an element that was built with this cache request.
    unsafe {
        let rect = element.CachedBoundingRectangle().ok()?;
        Some(Node {
            control_type: element.CachedControlType().ok()?.0,
            // Not knowing is treated as a password.
            password: element.CachedIsPassword().map_or(true, |p| p.as_bool()),
            enabled: element.CachedIsEnabled().is_ok_and(|e| e.as_bool()),
            invokable: PATTERNS.iter().any(|&p| element.GetCachedPropertyValue(p).ok().and_then(|v| bool::try_from(&v).ok()) == Some(true)),
            rect: (rect.left, rect.top, rect.right, rect.bottom),
        })
    }
}

impl WindowsScreen {
    pub fn new() -> WindowsScreen {
        WindowsScreen { names: HashMap::new(), automation: None, found: Vec::new() }
    }

    fn app(&mut self, path: &std::path::Path) -> App {
        let name = self.names.entry(path.to_path_buf()).or_insert_with(|| {
            crate::fileinfo::description(&path.to_string_lossy()).map(|d| d.chars().take(60).collect()).unwrap_or_else(|| {
                let stem = path.file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default();
                let mut letters = stem.chars();
                letters.next().map(|c| c.to_uppercase().collect::<String>() + letters.as_str()).unwrap_or_default()
            })
        });
        App { name: name.clone(), id: bundle_id_from(&file_name(path)) }
    }
}

impl Screen for WindowsScreen {
    fn prepare(&mut self) {
        self.automation = automation().ok();
    }

    fn front(&mut self) -> Option<(u64, App)> {
        // SAFETY: may be null (nothing in front), which has no process.
        let window = unsafe { GetForegroundWindow() };
        let (pid, path) = owner(window)?;
        // A Store app's frame without its app inside yet says nothing: it is looked at again in a moment. The helper's
        // own cards are not the tester's app.
        (pid != std::process::id() && !file_name(&path).eq_ignore_ascii_case(FRAME_HOST)).then(|| (window.0 as u64, self.app(&path)))
    }

    fn front_window(&mut self) -> u64 {
        front_window()
    }

    fn under(&mut self, x: i32, y: i32) -> Option<Hit> {
        // SAFETY: window queries; the buffers' lengths are passed with them.
        let (window, class, title) = unsafe {
            let at = WindowFromPoint(POINT { x, y });
            if at.is_invalid() {
                return None;
            }
            let window = GetAncestor(at, GA_ROOT);
            let mut class = [0u16; 128];
            let mut title = [0u16; 512];
            let c = GetClassNameW(window, &mut class).max(0) as usize;
            // For another process's window this reads the caption Windows keeps; no message is sent to the app.
            let t = GetWindowTextW(window, &mut title).max(0) as usize;
            (window, String::from_utf16_lossy(&class[..c]), String::from_utf16_lossy(&title[..t]))
        };
        let (pid, path) = owner(window)?;
        let skip = pid == std::process::id() || crate::web::windows::owns(process_of(window));
        Some(Hit { window: window.0 as u64, skip, class, title, app: self.app(&path) })
    }

    fn elements(&mut self, x: i32, y: i32) -> Vec<Node> {
        self.found.clear();
        if self.automation.is_none() {
            self.automation = automation().ok();
        }
        let Some(automation) = &self.automation else { return Vec::new() };
        let started = std::time::Instant::now();
        let mut chain = Vec::new();
        // SAFETY: live UI Automation objects on the thread that made them.
        let mut element = unsafe { automation.root.ElementFromPointBuildCache(POINT { x, y }, &automation.cache) }.ok();
        while let Some(current) = element.take() {
            let Some(read) = node(&current) else { break };
            chain.push(read);
            self.found.push(current.clone());
            if chain.len() > CLIMB || started.elapsed().as_millis() > ELEMENT_LIMIT_MS {
                break;
            }
            element = unsafe { automation.parents.GetParentElementBuildCache(&current, &automation.cache) }.ok();
        }
        chain
    }

    fn name(&mut self, index: usize) -> Option<String> {
        // SAFETY: an element from the last `elements`.
        unsafe { self.found.get(index)?.CurrentName() }.ok().map(|n| n.to_string())
    }

    fn display(&mut self) -> Area {
        crate::input::areas().0
    }
}
