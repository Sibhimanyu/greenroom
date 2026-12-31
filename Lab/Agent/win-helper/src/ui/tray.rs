//! The notification-area icon (CR35), on the overlay's thread: an icon and its tooltip, no balloon, no menu, and a
//! click does nothing. It comes back when Explorer restarts, and goes with the helper. Its rectangle is kept so that a
//! click on it is written nowhere.

use std::cell::RefCell;
use std::ffi::c_void;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Mutex;

use windows::core::w;
use windows::Win32::Foundation::{HINSTANCE, HWND, LPARAM, LRESULT, WPARAM};
use windows::Win32::Graphics::Gdi::{
    CreateBitmap, CreateDIBSection, DeleteObject, BITMAPINFO, BITMAPINFOHEADER, BI_RGB, DIB_RGB_COLORS,
};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::UI::Shell::{
    Shell_NotifyIconGetRect, Shell_NotifyIconW, NIF_ICON, NIF_TIP, NIM_ADD, NIM_DELETE, NIM_MODIFY, NOTIFYICONDATAW, NOTIFYICONIDENTIFIER,
};
use windows::Win32::UI::WindowsAndMessaging::{
    CreateIconIndirect, CreateWindowExW, DefWindowProcW, DestroyIcon, DestroyWindow, GetClassNameW, GetSystemMetrics, KillTimer,
    RegisterClassExW, RegisterWindowMessageW, SetTimer, HICON, ICONINFO, SM_CXSMICON, WM_TIMER, WNDCLASSEXW, WS_EX_TOOLWINDOW, WS_POPUP,
};

use super::indicator::{self, Indicator};

const ID: u32 = 1;
const TIMER: usize = 1;

static RECT: Mutex<Option<(i32, i32, i32, i32)>> = Mutex::new(None);
/// The tester clicked the icon, so the taskbar coming to the front is not something they went to.
static CLICKED: AtomicBool = AtomicBool::new(false);

/// For the input hook: whether this press is on the icon. It only reads what was last looked up (a hook must not call
/// into Explorer).
pub fn click_is_ours(x: i32, y: i32) -> bool {
    let ours = RECT.lock().unwrap_or_else(|e| e.into_inner()).is_some_and(|r| indicator::covers(r, x, y));
    if ours {
        CLICKED.store(true, Ordering::SeqCst);
    }
    ours
}

/// For the activity recorder: this window is the taskbar in front only because the icon was clicked.
pub fn is_from_our_click(window: HWND) -> bool {
    if !CLICKED.load(Ordering::SeqCst) {
        return false;
    }
    let mut class = [0u16; 128];
    // SAFETY: the buffer's length is passed with it.
    let length = unsafe { GetClassNameW(window, &mut class) }.max(0) as usize;
    let taskbar = matches!(
        String::from_utf16_lossy(&class[..length]).as_str(),
        "Shell_TrayWnd" | "Shell_SecondaryTrayWnd" | "NotifyIconOverflowWindow" | "TopLevelWindowForOverflowXamlIsland"
    );
    if !taskbar {
        CLICKED.store(false, Ordering::SeqCst);
    }
    taskbar
}

#[derive(Default)]
struct State {
    wanted: Option<Indicator>,
    window: Option<HWND>,
    taskbar_created: u32,
    added: bool,
    icon: Option<HICON>,
}

thread_local! {
    static STATE: RefCell<State> = RefCell::default();
}

/// Shows, changes or removes the icon. On the thread whose messages are pumped.
pub fn show(wanted: Option<Indicator>) {
    if wanted.is_some() && STATE.with_borrow(|s| s.window.is_none()) {
        let made = create_window();
        STATE.with_borrow_mut(|s| match made {
            Ok((window, taskbar_created)) => (s.window, s.taskbar_created) = (Some(window), taskbar_created),
            Err(e) => eprintln!("no notification icon: its window could not be made ({e})"),
        });
    }
    STATE.with_borrow_mut(|s| s.wanted = wanted);
    apply();
}

/// Before the thread ends.
pub fn remove() {
    show(None);
    let window = STATE.with_borrow_mut(|s| s.window.take());
    if let Some(window) = window {
        // SAFETY: our own window, on its thread.
        let _ = unsafe { DestroyWindow(window) };
    }
}

fn data(window: HWND) -> NOTIFYICONDATAW {
    NOTIFYICONDATAW { cbSize: std::mem::size_of::<NOTIFYICONDATAW>() as u32, hWnd: window, uID: ID, ..Default::default() }
}

fn apply() {
    STATE.with_borrow_mut(|s| {
        let Some(window) = s.window else { return };
        let old = s.icon.take();
        match &s.wanted {
            None => {
                if s.added {
                    // SAFETY: a filled structure of the size it says.
                    let _ = unsafe { Shell_NotifyIconW(NIM_DELETE, &data(window)) };
                    s.added = false;
                }
                // SAFETY: our own window's timer.
                let _ = unsafe { KillTimer(Some(window), TIMER) };
            }
            Some(wanted) => {
                s.icon = make_icon(wanted.recording);
                let mut d = data(window);
                d.uFlags = NIF_TIP;
                if let Some(icon) = s.icon {
                    d.uFlags |= NIF_ICON;
                    d.hIcon = icon;
                }
                let tip: Vec<u16> = wanted.tooltip().encode_utf16().take(d.szTip.len() - 1).collect();
                d.szTip[..tip.len()].copy_from_slice(&tip);
                // SAFETY: as above. An add fails while Explorer is not there; the timer tries again.
                unsafe {
                    if !s.added || !Shell_NotifyIconW(NIM_MODIFY, &d).as_bool() {
                        s.added = Shell_NotifyIconW(NIM_ADD, &d).as_bool();
                    }
                    SetTimer(Some(window), TIMER, 250, None);
                }
            }
        }
        if let Some(old) = old {
            // SAFETY: Windows keeps its own copy of an icon it was given.
            let _ = unsafe { DestroyIcon(old) };
        }
    });
    look();
}

/// Where the icon is now.
fn look() {
    let window = STATE.with_borrow(|s| s.added.then_some(s.window).flatten());
    let rect = window.and_then(|window| {
        let id = NOTIFYICONIDENTIFIER { cbSize: std::mem::size_of::<NOTIFYICONIDENTIFIER>() as u32, hWnd: window, uID: ID, ..Default::default() };
        // SAFETY: a filled structure of the size it says.
        unsafe { Shell_NotifyIconGetRect(&id) }.ok().map(|r| (r.left, r.top, r.right, r.bottom))
    });
    *RECT.lock().unwrap_or_else(|e| e.into_inner()) = rect;
}

unsafe extern "system" fn window_proc(window: HWND, message: u32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    // `try_borrow`: a call into the shell may deliver messages while the state is in use.
    let restarted = STATE.with(|s| s.try_borrow().is_ok_and(|s| s.taskbar_created != 0 && message == s.taskbar_created));
    if restarted {
        STATE.with(|s| {
            if let Ok(mut s) = s.try_borrow_mut() {
                s.added = false;
            }
        });
        apply();
    } else if message == WM_TIMER {
        if STATE.with(|s| s.try_borrow().is_ok_and(|s| s.wanted.is_some() && !s.added)) {
            apply();
        } else {
            look();
        }
    }
    DefWindowProcW(window, message, wparam, lparam)
}

/// A hidden top-level window: a message-only one is not told that Explorer restarted.
fn create_window() -> windows::core::Result<(HWND, u32)> {
    // SAFETY: the class name and procedure live for the whole process.
    unsafe {
        let instance = HINSTANCE(GetModuleHandleW(None)?.0);
        let class = w!("GreenroomLabIndicator");
        let definition = WNDCLASSEXW {
            cbSize: std::mem::size_of::<WNDCLASSEXW>() as u32,
            lpfnWndProc: Some(window_proc),
            hInstance: instance,
            lpszClassName: class,
            ..Default::default()
        };
        RegisterClassExW(&definition);
        let taskbar_created = RegisterWindowMessageW(w!("TaskbarCreated"));
        let window = CreateWindowExW(WS_EX_TOOLWINDOW, class, w!("Greenroom Lab"), WS_POPUP, 0, 0, 0, 0, None, None, Some(instance), None)?;
        Ok((window, taskbar_created))
    }
}

fn make_icon(recording: bool) -> Option<HICON> {
    // SAFETY: a plain metric.
    let size = unsafe { GetSystemMetrics(SM_CXSMICON) }.clamp(16, 64);
    let map = indicator::icon(recording, size as u32)?;
    // SAFETY: the DIB is `size * size * 4` bytes, as many as the pixmap; both bitmaps are deleted here, and the icon
    // keeps copies.
    unsafe {
        let info = BITMAPINFO {
            bmiHeader: BITMAPINFOHEADER {
                biSize: std::mem::size_of::<BITMAPINFOHEADER>() as u32,
                biWidth: size,
                biHeight: -size,
                biPlanes: 1,
                biBitCount: 32,
                biCompression: BI_RGB.0,
                ..Default::default()
            },
            ..Default::default()
        };
        let mut bits: *mut c_void = std::ptr::null_mut();
        let color = CreateDIBSection(None, &info, DIB_RGB_COLORS, &mut bits, None, 0).ok()?;
        let pixels = std::slice::from_raw_parts_mut(bits as *mut u8, map.data().len());
        for (to, from) in pixels.chunks_exact_mut(4).zip(map.pixels()) {
            // An icon's colours are not premultiplied.
            let c = from.demultiply();
            to.copy_from_slice(&[c.blue(), c.green(), c.red(), c.alpha()]);
        }
        let mask = CreateBitmap(size, size, 1, 1, None);
        let icon = CreateIconIndirect(&ICONINFO { fIcon: true.into(), xHotspot: 0, yHotspot: 0, hbmMask: mask, hbmColor: color }).ok();
        let _ = DeleteObject(mask.into());
        let _ = DeleteObject(color.into());
        icon
    }
}
