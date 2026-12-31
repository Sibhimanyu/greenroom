//! The one window everything is drawn in: layered, topmost, click-through, never activated, not in the taskbar, and
//! left out of screen capture (`WDA_EXCLUDEFROMCAPTURE`, Windows 10 2004 and later). It covers only what is on it, on
//! the primary display (the one the screen stream shows). Its own thread runs the message loop.

use std::ffi::c_void;
use std::sync::mpsc::{Receiver, TryRecvError};
use std::time::{Instant, SystemTime, UNIX_EPOCH};

use windows::core::{w, BOOL};
use windows::Win32::Foundation::{COLORREF, HINSTANCE, HWND, LPARAM, LRESULT, POINT, SIZE, WPARAM};
use windows::Win32::Graphics::Gdi::{
    CreateCompatibleDC, CreateDIBSection, DeleteDC, DeleteObject, GetDC, ReleaseDC, SelectObject, AC_SRC_ALPHA, AC_SRC_OVER, BITMAPINFO,
    BITMAPINFOHEADER, BI_RGB, BLENDFUNCTION, DIB_RGB_COLORS,
};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::Threading::GetCurrentThreadId;
use windows::Win32::UI::HiDpi::GetDpiForWindow;
use windows::Win32::UI::WindowsAndMessaging::{
    CreateWindowExW, DefWindowProcW, DispatchMessageW, GetSystemMetrics, MsgWaitForMultipleObjects, PeekMessageW, PostThreadMessageW,
    RegisterClassExW, SetWindowDisplayAffinity, SetWindowPos, ShowWindow, SystemParametersInfoW, TranslateMessage, UpdateLayeredWindow,
    HTTRANSPARENT, HWND_TOPMOST, MSG, PM_NOREMOVE, PM_REMOVE, QS_ALLINPUT, SM_CXSCREEN, SM_CYSCREEN, SPI_GETCLIENTAREAANIMATION,
    SWP_NOACTIVATE, SWP_NOMOVE, SWP_NOSIZE, SW_HIDE, SW_SHOWNOACTIVATE, SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS, ULW_ALPHA,
    WDA_EXCLUDEFROMCAPTURE, WM_APP, WM_NCHITTEST, WNDCLASSEXW, WS_EX_LAYERED, WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW, WS_EX_TOPMOST,
    WS_EX_TRANSPARENT, WS_POPUP,
};

use super::render::{render, Fonts, PixelRect};
use super::state::{Env, Frame, UiState};
use super::{link, tray, UiCmd};
use crate::{Outbox, Outgoing};

pub fn start(rx: Receiver<UiCmd>, out: Outbox) {
    let (inner_tx, inner_rx) = std::sync::mpsc::channel();
    let (id_tx, id_rx) = std::sync::mpsc::channel();
    std::thread::spawn(move || run(inner_rx, out, id_tx));
    // Commands arrive on a plain channel; a posted message wakes the window thread.
    std::thread::spawn(move || {
        let Ok(thread) = id_rx.recv() else { return };
        while let Ok(cmd) = rx.recv() {
            if inner_tx.send(cmd).is_err() {
                break;
            }
            // SAFETY: posting to a thread's queue has no pointers; it fails harmlessly if the thread has gone.
            let _ = unsafe { PostThreadMessageW(thread, WM_APP, WPARAM(0), LPARAM(0)) };
        }
    });
}

unsafe extern "system" fn window_proc(window: HWND, message: u32, wparam: WPARAM, lparam: LPARAM) -> LRESULT {
    if message == WM_NCHITTEST {
        return LRESULT(HTTRANSPARENT as isize);
    }
    DefWindowProcW(window, message, wparam, lparam)
}

fn create_window() -> windows::core::Result<HWND> {
    // SAFETY: the class name and procedure live for the whole process.
    unsafe {
        let instance = HINSTANCE(GetModuleHandleW(None)?.0);
        let class = w!("GreenroomLabOverlay");
        let definition = WNDCLASSEXW {
            cbSize: std::mem::size_of::<WNDCLASSEXW>() as u32,
            lpfnWndProc: Some(window_proc),
            hInstance: instance,
            lpszClassName: class,
            ..Default::default()
        };
        RegisterClassExW(&definition);
        let window = CreateWindowExW(
            WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE,
            class,
            w!("Greenroom Lab"),
            WS_POPUP,
            0,
            0,
            1,
            1,
            None,
            None,
            Some(instance),
            None,
        )?;
        if let Err(e) = SetWindowDisplayAffinity(window, WDA_EXCLUDEFROMCAPTURE) {
            eprintln!("overlay: it will show in the screen recording ({e})");
        }
        Ok(window)
    }
}

/// Puts a premultiplied RGBA bitmap on screen at `rect`.
fn present(window: HWND, rect: PixelRect, rgba: &[u8]) -> windows::core::Result<()> {
    // SAFETY: every GDI object made here is selected out and deleted before returning; the DIB is `width * height * 4`
    // bytes, the same length as `rgba`.
    unsafe {
        let screen = GetDC(None);
        let memory = CreateCompatibleDC(Some(screen));
        let info = BITMAPINFO {
            bmiHeader: BITMAPINFOHEADER {
                biSize: std::mem::size_of::<BITMAPINFOHEADER>() as u32,
                biWidth: rect.width as i32,
                biHeight: -(rect.height as i32),
                biPlanes: 1,
                biBitCount: 32,
                biCompression: BI_RGB.0,
                ..Default::default()
            },
            ..Default::default()
        };
        let mut bits: *mut c_void = std::ptr::null_mut();
        let result = CreateDIBSection(Some(screen), &info, DIB_RGB_COLORS, &mut bits, None, 0).and_then(|bitmap| {
            let previous = SelectObject(memory, bitmap.into());
            let pixels = std::slice::from_raw_parts_mut(bits as *mut u8, rgba.len());
            for (to, from) in pixels.chunks_exact_mut(4).zip(rgba.chunks_exact(4)) {
                to.copy_from_slice(&[from[2], from[1], from[0], from[3]]);
            }
            let position = POINT { x: rect.x, y: rect.y };
            let size = SIZE { cx: rect.width as i32, cy: rect.height as i32 };
            let origin = POINT::default();
            let blend = BLENDFUNCTION { BlendOp: AC_SRC_OVER as u8, BlendFlags: 0, SourceConstantAlpha: 255, AlphaFormat: AC_SRC_ALPHA as u8 };
            let shown = UpdateLayeredWindow(
                window,
                Some(screen),
                Some(&position),
                Some(&size),
                Some(memory),
                Some(&origin),
                COLORREF(0),
                Some(&blend),
                ULW_ALPHA,
            );
            SelectObject(memory, previous);
            let _ = DeleteObject(bitmap.into());
            shown
        });
        let _ = DeleteDC(memory);
        ReleaseDC(None, screen);
        result
    }
}

/// Windows' "Animation effects" switch is off.
fn reduce_motion() -> bool {
    let mut on = BOOL(1);
    // SAFETY: the call writes one BOOL.
    let read = unsafe {
        SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, Some(&mut on as *mut BOOL as *mut c_void), SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0))
    };
    read.is_ok() && !on.as_bool()
}

fn run(rx: Receiver<UiCmd>, out: Outbox, ready: std::sync::mpsc::Sender<u32>) {
    let mut message = MSG::default();
    // SAFETY: PeekMessage makes this thread's queue before anyone posts to it.
    unsafe {
        let _ = PeekMessageW(&mut message, None, 0, 0, PM_NOREMOVE);
        let _ = ready.send(GetCurrentThreadId());
    }

    let fonts = Fonts::load();
    let started = Instant::now();
    let reduce = reduce_motion();
    let mut state = UiState::default();
    let mut window: Option<HWND> = None;
    let mut visible = false;
    let mut drawn: Option<(Frame, (u32, u32))> = None;
    let mut generation = link::generation();

    let environment = || Env {
        now: started.elapsed().as_secs_f64(),
        unix: SystemTime::now().duration_since(UNIX_EPOCH).map_or(0.0, |d| d.as_secs_f64()),
        agent_us: crate::clock::agent_now_us().map(|us| us as i64),
        can_skip: link::escape_available(),
        reduce_motion: reduce,
        ..Env::default()
    };

    loop {
        let mut messages = Vec::new();
        if generation != link::generation() {
            generation = link::generation();
            messages.extend(state.session_changed(&environment()));
        }
        loop {
            match rx.try_recv() {
                Ok(UiCmd::Quit) | Err(TryRecvError::Disconnected) => return tray::remove(),
                Ok(UiCmd::Indicator(indicator)) => tray::show(indicator),
                Ok(cmd) => {
                    let mut env = environment();
                    if matches!(cmd, UiCmd::SetupShow) {
                        let privacy = crate::system::privacy_denied();
                        env.camera_denied = privacy.camera;
                        env.mic_denied = privacy.microphone;
                    }
                    messages.extend(state.handle(cmd, &env));
                }
                Err(TryRecvError::Empty) => break,
            }
        }
        let env = environment();
        if link::take_escape() {
            messages.extend(state.escape(&env));
        }
        messages.extend(state.tick(&env));
        link::listen_for_escape(state.wants_escape());
        for m in messages {
            let _ = out.send(Outgoing::Text(m));
        }

        // SAFETY: plain metrics of the primary display, in physical pixels for this per-monitor-aware thread.
        let display = unsafe { (GetSystemMetrics(SM_CXSCREEN).max(1) as u32, GetSystemMetrics(SM_CYSCREEN).max(1) as u32) };
        let frame = state.frame(&env);
        if frame.is_empty() {
            if let (Some(w), true) = (window, visible) {
                // SAFETY: our own window.
                let _ = unsafe { ShowWindow(w, SW_HIDE) };
                visible = false;
            }
            drawn = None;
        } else if drawn.as_ref().is_none_or(|(f, d)| *f != frame || *d != display) {
            if window.is_none() {
                window = create_window().map_err(|e| eprintln!("overlay: no window ({e})")).ok();
            }
            if let Some(w) = window {
                // SAFETY: our own window.
                let dpi = unsafe { GetDpiForWindow(w) }.max(96);
                if let Some((rect, bitmap)) = render(&frame, display, dpi as f32 / 96.0, &fonts) {
                    if let Err(e) = present(w, rect, bitmap.data()) {
                        eprintln!("overlay: could not draw ({e})");
                    }
                    if !visible {
                        // SAFETY: our own window; shown and raised without taking focus.
                        unsafe {
                            let _ = ShowWindow(w, SW_SHOWNOACTIVATE);
                            let _ = SetWindowPos(w, Some(HWND_TOPMOST), 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
                        }
                        visible = true;
                    }
                }
            }
            drawn = Some((frame, display));
        }

        let wait = state.next_tick(&env).map_or(u32::MAX, |s| (s * 1000.0).ceil() as u32);
        // SAFETY: waits for this thread's own messages, then empties its queue.
        unsafe {
            MsgWaitForMultipleObjects(None, false, wait, QS_ALLINPUT);
            while PeekMessageW(&mut message, None, 0, 0, PM_REMOVE).as_bool() {
                let _ = TranslateMessage(&message);
                DispatchMessageW(&message);
            }
        }
    }
}
