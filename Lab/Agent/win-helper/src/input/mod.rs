//! Input (owner: helper-ui). inject.rs: `control.click|move|scroll|key` through SendInput, only between
//! `control.start` and `control.end`. keys.rs: the platform-neutral key names of PROTOCOL.md 6.7 -> virtual keys;
//! `command` maps to Ctrl so a Mac host's shortcuts do the same thing. log.rs: WH_MOUSE_LL / WH_KEYBOARD_LL hooks ->
//! `input.event` (a key event never says which key).
//!
//! The controller sends `LogStart` / `LogStop` for every real session (never a preview); events are stamped with
//! `crate::clock::agent_now_us`, and the overlay is told the session changed (`ui::link`).

pub mod inject;
pub mod keys;
pub mod log;

use std::sync::atomic::{AtomicBool, Ordering};

use serde_json::{json, Value};

use inject::{Action, Injector};

#[derive(Debug)]
pub enum InputCmd {
    ControlStart { control_id: String },
    ControlEnd { control_id: String },
    /// `control.click|move|scroll|key`.
    Host(serde_json::Value),
    /// Start/stop the input log for a session (clock origin from `capture.start`).
    LogStart {
        /// Events are stamped with `crate::clock::agent_now_us`, so this is not needed.
        #[allow(dead_code)]
        agent_clock_us: i64,
    },
    LogStop,
}

pub struct InputHandle {
    pub tx: std::sync::mpsc::Sender<InputCmd>,
}

static CONTROL_ACTIVE: AtomicBool = AtomicBool::new(false);

/// The control room has taken control (`input.type_text` needs it).
pub fn control_active() -> bool {
    CONTROL_ACTIVE.load(Ordering::SeqCst)
}

pub const DENIED_REASON: &str = "the screen is locked or a Windows security prompt is up";

/// Take control: acts only between `control.start` (once `control.started` was said) and `control.end`.
#[derive(Debug, Default)]
pub struct Control {
    active: Option<String>,
    injector: Injector,
}

impl Control {
    pub fn is_active(&self) -> bool {
        self.active.is_some()
    }

    /// The message to relay. `desktop_open` is false on the lock screen and the UAC secure desktop.
    pub fn start(&mut self, control_id: String, desktop_open: bool) -> Value {
        if desktop_open {
            let message = json!({"type":"control.started","control_id":control_id});
            self.active = Some(control_id);
            message
        } else {
            self.active = None;
            json!({"type":"control.denied","control_id":control_id,"reason":DENIED_REASON})
        }
    }

    /// Ends the control with this id (`None`, or an empty one: whichever runs), letting go of anything held.
    pub fn end(&mut self, control_id: Option<&str>) -> Vec<Action> {
        if control_id.is_some_and(|id| !id.is_empty() && self.active.as_deref() != Some(id)) {
            return Vec::new();
        }
        self.active = None;
        self.injector.release_all()
    }

    /// Input outside a start...end pair is ignored.
    pub fn host(&mut self, message: &Value) -> Vec<Action> {
        if self.active.is_none() {
            return Vec::new();
        }
        self.injector.actions(message)
    }
}

/// `activity` is told of the tester's own mouse and keys (never the control room's).
pub fn spawn(out: crate::Outbox, activity: crate::activity::Activity) -> InputHandle {
    let (tx, rx) = std::sync::mpsc::channel();
    #[cfg(windows)]
    windows_thread::start(rx, out, activity);
    #[cfg(not(windows))]
    let _ = activity;
    #[cfg(not(windows))]
    std::thread::spawn(move || {
        // Nothing is injected or hooked off Windows; the messages still answer.
        let mut control = Control::default();
        while let Ok(cmd) = rx.recv() {
            match cmd {
                InputCmd::ControlStart { control_id } => send(&out, crate::ui::relay(control.start(control_id, false))),
                InputCmd::ControlEnd { control_id } => drop(control.end(Some(&control_id))),
                InputCmd::Host(message) => drop(control.host(&message)),
                InputCmd::LogStart { .. } => crate::ui::link::session_changed(),
                InputCmd::LogStop => {
                    control.end(None);
                    crate::ui::link::session_changed();
                }
            }
        }
    });
    InputHandle { tx }
}

fn send(out: &crate::Outbox, message: Value) {
    let _ = out.send(crate::Outgoing::Text(message));
}

/// The captured (primary) display and the whole virtual desktop, in physical pixels.
#[cfg(windows)]
pub(crate) fn areas() -> (inject::Area, inject::Area) {
    use windows::Win32::UI::WindowsAndMessaging::{
        GetSystemMetrics, SM_CXSCREEN, SM_CXVIRTUALSCREEN, SM_CYSCREEN, SM_CYVIRTUALSCREEN, SM_XVIRTUALSCREEN, SM_YVIRTUALSCREEN,
    };
    // SAFETY: plain metrics; the process is per-monitor DPI aware (main.rs).
    unsafe {
        (
            inject::Area { left: 0, top: 0, width: GetSystemMetrics(SM_CXSCREEN), height: GetSystemMetrics(SM_CYSCREEN) },
            inject::Area {
                left: GetSystemMetrics(SM_XVIRTUALSCREEN),
                top: GetSystemMetrics(SM_YVIRTUALSCREEN),
                width: GetSystemMetrics(SM_CXVIRTUALSCREEN),
                height: GetSystemMetrics(SM_CYVIRTUALSCREEN),
            },
        )
    }
}

/// False on the lock screen and the UAC secure desktop, where `SendInput` reaches nothing.
#[cfg(windows)]
pub fn desktop_open() -> bool {
    use windows::Win32::System::StationsAndDesktops::{CloseDesktop, OpenInputDesktop, DESKTOP_CONTROL_FLAGS, DESKTOP_READOBJECTS};
    // SAFETY: the handle is closed at once.
    match unsafe { OpenInputDesktop(DESKTOP_CONTROL_FLAGS(0), false, DESKTOP_READOBJECTS) } {
        Ok(desktop) => {
            let _ = unsafe { CloseDesktop(desktop) };
            true
        }
        Err(_) => false,
    }
}

#[cfg(windows)]
mod windows_thread {
    use std::sync::atomic::Ordering;
    use std::sync::mpsc::{Receiver, TryRecvError};
    use std::time::Instant;

    use serde_json::json;
    use windows::Win32::Foundation::{LPARAM, WPARAM};
    use windows::Win32::System::Threading::GetCurrentThreadId;
    use windows::Win32::UI::WindowsAndMessaging::{
        DispatchMessageW, MsgWaitForMultipleObjects, PeekMessageW, PostThreadMessageW, TranslateMessage, MSG, PM_NOREMOVE, PM_REMOVE,
        QS_ALLINPUT, WM_APP,
    };

    use super::log::{hooks::Hooks, ignored, LogRules, Raw};
    use super::{inject, keys, send, Control, InputCmd, CONTROL_ACTIVE};
    use crate::activity::Activity;
    use crate::ui::{link, relay};
    use crate::Outbox;

    pub fn start(rx: Receiver<InputCmd>, out: Outbox, activity: Activity) {
        let (inner_tx, inner_rx) = std::sync::mpsc::channel();
        let (id_tx, id_rx) = std::sync::mpsc::channel();
        std::thread::spawn(move || run(inner_rx, out, activity, id_tx));
        std::thread::spawn(move || {
            let Ok(thread) = id_rx.recv() else { return };
            while let Ok(cmd) = rx.recv() {
                if inner_tx.send(cmd).is_err() {
                    break;
                }
                // SAFETY: a message with no pointers, only to wake the thread.
                let _ = unsafe { PostThreadMessageW(thread, WM_APP, WPARAM(0), LPARAM(0)) };
            }
        });
    }

    fn install(out: Outbox, activity: Activity) -> windows::core::Result<Hooks> {
        let mut rules = LogRules::default();
        let started = Instant::now();
        let (display, _) = super::areas();
        Hooks::install(Box::new(move |raw, origin| {
            if ignored(origin, CONTROL_ACTIVE.load(Ordering::SeqCst)) {
                return;
            }
            if raw == (Raw::Key { vk: keys::VK_ESCAPE, down: true }) {
                link::escape_pressed();
            }
            let Some(t) = crate::clock::agent_now_us() else { return };
            activity.input(t);
            // A click on the helper's own icon is written nowhere (CR35).
            if matches!(raw, Raw::Button { x, y, .. } if crate::ui::tray::click_is_ours(x, y)) {
                return;
            }
            if let Raw::Button { x, y, .. } = raw {
                activity.click(x, y, crate::activity::windows::front_window(), t);
            }
            if let Some(event) = rules.event(raw, t as i64, started.elapsed().as_secs_f64(), display) {
                send(&out, relay(event));
            }
        }))
    }

    fn run(rx: Receiver<InputCmd>, out: Outbox, activity: Activity, ready: std::sync::mpsc::Sender<u32>) {
        let mut message = MSG::default();
        // SAFETY: makes this thread's message queue before anyone posts to it.
        unsafe {
            let _ = PeekMessageW(&mut message, None, 0, 0, PM_NOREMOVE);
            let _ = ready.send(GetCurrentThreadId());
        }
        let mut control = Control::default();
        let mut hooks: Option<Hooks> = None;
        let state = |device_status: &str| json!({"type":"capture.state","device":"input","status":device_status});

        loop {
            loop {
                match rx.try_recv() {
                    Ok(InputCmd::ControlStart { control_id }) => {
                        let reply = control.start(control_id, super::desktop_open());
                        send(&out, relay(reply));
                    }
                    Ok(InputCmd::ControlEnd { control_id }) => inject::send(&control.end(Some(&control_id))),
                    Ok(InputCmd::Host(m)) => inject::send(&control.host(&m)),
                    Ok(InputCmd::LogStart { .. }) => {
                        link::session_changed();
                        hooks = None;
                        match install(out.clone(), activity.clone()) {
                            Ok(h) => {
                                hooks = Some(h);
                                send(&out, state("running"));
                            }
                            Err(e) => {
                                let mut denied = state("unavailable");
                                denied["detail"] = json!(format!("Windows did not let the helper watch clicks and keys ({e})."));
                                send(&out, denied);
                            }
                        }
                        link::set_escape_available(hooks.is_some());
                        activity.watching(hooks.is_some(), crate::clock::agent_now_us().unwrap_or(0));
                    }
                    Ok(InputCmd::LogStop) => {
                        inject::send(&control.end(None));
                        if hooks.take().is_some() {
                            send(&out, state("stopped"));
                        }
                        link::set_escape_available(false);
                        activity.watching(false, 0);
                        link::session_changed();
                    }
                    Err(TryRecvError::Empty) => break,
                    Err(TryRecvError::Disconnected) => return,
                }
                CONTROL_ACTIVE.store(control.is_active(), Ordering::SeqCst);
            }
            // SAFETY: the hooks are called from inside this wait, on this thread.
            unsafe {
                MsgWaitForMultipleObjects(None, false, u32::MAX, QS_ALLINPUT);
                while PeekMessageW(&mut message, None, 0, 0, PM_REMOVE).as_bool() {
                    let _ = TranslateMessage(&message);
                    DispatchMessageW(&message);
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn input_outside_a_control_pair_is_ignored() {
        let click = json!({"type":"control.click","x":0.5,"y":0.5});
        let mut c = Control::default();
        assert!(c.host(&click).is_empty());
        assert_eq!(c.start("c1".into(), true), json!({"type":"control.started","control_id":"c1"}));
        assert_eq!(c.host(&click).len(), 3);
        c.end(Some("other"));
        assert!(c.is_active());
        c.end(Some("c1"));
        assert!(c.host(&click).is_empty());
    }

    #[test]
    fn a_locked_screen_denies_with_a_reason() {
        let mut c = Control::default();
        let reply = c.start("c2".into(), false);
        assert_eq!(reply["type"], "control.denied");
        assert!(reply["reason"].as_str().unwrap().contains("locked"));
        assert!(!c.is_active());
    }
}
