//! The real `Machine`: Win32, Core Audio and WMI.

use std::ffi::c_void;
use std::os::windows::process::CommandExt;
use std::path::PathBuf;

use windows::Devices::Radios::{Radio, RadioAccessStatus, RadioKind, RadioState};
use windows::core::{w, BOOL, BSTR, HSTRING, PCWSTR, PWSTR};
use windows::Win32::Foundation::{CloseHandle, GlobalFree, HANDLE, HGLOBAL, HWND, LPARAM, RECT, WPARAM};
use windows::Win32::Graphics::Dwm::{DwmGetWindowAttribute, DWMWA_CLOAKED};
use windows::Win32::Graphics::Gdi::{EnumDisplayMonitors, GetMonitorInfoW, HDC, HMONITOR, MONITORINFO};
use windows::Win32::Media::Audio::Endpoints::IAudioEndpointVolume;
use windows::Win32::Media::Audio::{eCapture, eConsole, eRender, EDataFlow, IMMDeviceEnumerator, MMDeviceEnumerator};
use windows::Win32::Storage::FileSystem::GetDiskFreeSpaceExW;
use windows::Win32::System::Com::{
    CoCreateInstance, CoInitializeEx, CoSetProxyBlanket, CLSCTX_ALL, CLSCTX_INPROC_SERVER, COINIT_MULTITHREADED, EOAC_NONE,
    RPC_C_AUTHN_LEVEL_CALL, RPC_C_IMP_LEVEL_IMPERSONATE,
};
use windows::Win32::System::DataExchange::{
    CloseClipboard, EmptyClipboard, GetClipboardData, IsClipboardFormatAvailable, OpenClipboard, RegisterClipboardFormatW, SetClipboardData,
};
use windows::Win32::System::Memory::{GlobalAlloc, GlobalLock, GlobalSize, GlobalUnlock, GMEM_MOVEABLE};
use windows::Win32::System::Power::{
    GetSystemPowerStatus, SetSuspendState, SetThreadExecutionState, ES_CONTINUOUS, ES_DISPLAY_REQUIRED, ES_SYSTEM_REQUIRED, SYSTEM_POWER_STATUS,
};
use windows::Win32::System::Registry::{
    RegGetValueW, RegSetKeyValueW, HKEY, HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE, REG_DWORD, RRF_RT_REG_DWORD, RRF_RT_REG_SZ,
};
use windows::Win32::System::Rpc::{RPC_C_AUTHN_WINNT, RPC_C_AUTHZ_NONE};
use windows::Win32::System::Shutdown::LockWorkStation;
use windows::Win32::System::SystemInformation::{GetLocalTime, GlobalMemoryStatusEx, MEMORYSTATUSEX};
use windows::Win32::System::Threading::{
    OpenProcess, QueryFullProcessImageNameW, TerminateProcess, PROCESS_NAME_WIN32, PROCESS_QUERY_LIMITED_INFORMATION, PROCESS_TERMINATE,
};
use windows::Win32::System::Variant::VARIANT;
use windows::Win32::System::Wmi::{
    IWbemClassObject, IWbemLocator, IWbemServices, WbemLocator, WBEM_FLAG_FORWARD_ONLY, WBEM_FLAG_RETURN_IMMEDIATELY,
};
use windows::Win32::UI::HiDpi::{GetDpiForMonitor, MDT_EFFECTIVE_DPI};
use windows::Win32::UI::Input::KeyboardAndMouse::{GetLastInputInfo, SendInput, INPUT, INPUT_0, INPUT_MOUSE, LASTINPUTINFO, MOUSEEVENTF_MOVE, MOUSEINPUT};
use windows::Win32::UI::Shell::ShellExecuteW;
use windows::Win32::UI::WindowsAndMessaging::{
    EnumWindows, FindWindowExW, FindWindowW, GetForegroundWindow, GetWindow, GetWindowLongW, GetWindowTextW, GetWindowThreadProcessId,
    IsIconic, IsWindowVisible, PostMessageW, SendMessageTimeoutW, ShowWindow, GWL_EXSTYLE, GW_OWNER, HWND_BROADCAST, SC_MONITORPOWER,
    SMTO_ABORTIFHUNG, SW_HIDE, SW_SHOW, SW_SHOWNORMAL, WM_CLOSE, WM_SETTINGCHANGE, WM_SYSCOMMAND, WS_EX_TOOLWINDOW,
};

use super::commands::{bundle_id_from, App, Done, Failure, Machine, Power};
use super::info::{self, Display, Info};
use super::levels::Levels;
use crate::input::inject;

const CF_UNICODETEXT: u32 = 13;
const CREATE_NO_WINDOW: u32 = 0x0800_0000;
const PERSONALIZE: &str = "Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize";

fn com() {
    // SAFETY: a second call on a thread only counts up; a different mode already set is as good.
    let _ = unsafe { CoInitializeEx(None, COINIT_MULTITHREADED) };
}

fn failed(what: &str) -> impl Fn(windows::core::Error) -> Failure + '_ {
    move |e| Failure::new("failed", format!("{what} ({e})"))
}

pub(crate) fn registry_string(root: HKEY, path: &str, name: &str) -> Option<String> {
    let mut buffer = [0u16; 512];
    let mut size = std::mem::size_of_val(&buffer) as u32;
    // SAFETY: the buffer and its size in bytes.
    let status = unsafe {
        RegGetValueW(root, &HSTRING::from(path), &HSTRING::from(name), RRF_RT_REG_SZ, None, Some(buffer.as_mut_ptr() as *mut c_void), Some(&mut size))
    };
    status.is_ok().then(|| {
        let end = buffer.iter().position(|&c| c == 0).unwrap_or(buffer.len());
        String::from_utf16_lossy(&buffer[..end])
    })
}

fn registry_number(root: HKEY, path: &str, name: &str) -> Option<u32> {
    let mut value = 0u32;
    let mut size = 4u32;
    // SAFETY: a DWORD and its size.
    let status = unsafe {
        RegGetValueW(root, &HSTRING::from(path), &HSTRING::from(name), RRF_RT_REG_DWORD, None, Some(&mut value as *mut u32 as *mut c_void), Some(&mut size))
    };
    status.is_ok().then_some(value)
}

fn endpoint(flow: EDataFlow) -> windows::core::Result<IAudioEndpointVolume> {
    com();
    // SAFETY: standard COM creation and activation.
    unsafe {
        let devices: IMMDeviceEnumerator = CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL)?;
        devices.GetDefaultAudioEndpoint(flow, eConsole)?.Activate(CLSCTX_ALL, None)
    }
}

// MARK: Bluetooth (Windows.Devices.Radios)

/// How often a PC that showed no Bluetooth radio is asked again (a dongle may be plugged in).
const RADIO_RETRY: std::time::Duration = std::time::Duration::from_secs(30);

fn find_radio() -> windows::core::Result<Option<Radio>> {
    com();
    for radio in Radio::GetRadiosAsync()?.get()? {
        if radio.Kind()? == RadioKind::Bluetooth {
            return Ok(Some(radio));
        }
    }
    Ok(None)
}

/// This thread's radio, looked up once: its state is read every second.
fn radio() -> Option<Radio> {
    thread_local! {
        static FOUND: std::cell::RefCell<(Option<Radio>, Option<std::time::Instant>)> = const { std::cell::RefCell::new((None, None)) };
    }
    FOUND.with(|cell| {
        let mut found = cell.borrow_mut();
        // A radio that no longer answers was removed.
        if found.0.as_ref().is_some_and(|r| r.State().is_err()) {
            *found = (None, None);
        }
        if found.0.is_none() && found.1.is_none_or(|at| at.elapsed() >= RADIO_RETRY) {
            *found = (find_radio().ok().flatten(), Some(std::time::Instant::now()));
        }
        found.0.clone()
    })
}

/// `None`: no radio, or one that is disabled (a hardware switch or a policy) and cannot be switched from here.
fn bluetooth_power() -> Option<bool> {
    match radio()?.State().ok()? {
        RadioState::On => Some(true),
        RadioState::Off => Some(false),
        _ => None,
    }
}

fn write_bluetooth(on: bool) -> windows::core::Result<bool> {
    let Some(radio) = radio() else { return Ok(false) };
    if Radio::RequestAccessAsync()?.get()? != RadioAccessStatus::Allowed {
        return Ok(false);
    }
    let state = if on { RadioState::On } else { RadioState::Off };
    Ok(radio.SetStateAsync(state)?.get()? == RadioAccessStatus::Allowed)
}

// MARK: Brightness (WMI, laptop panels only)

/// This thread's connection, made once: the brightness is read every second.
fn wmi() -> windows::core::Result<IWbemServices> {
    thread_local! {
        static SERVICES: std::cell::OnceCell<IWbemServices> = const { std::cell::OnceCell::new() };
    }
    SERVICES.with(|cell| match cell.get() {
        Some(services) => Ok(services.clone()),
        None => connect().map(|services| cell.get_or_init(|| services).clone()),
    })
}

fn connect() -> windows::core::Result<IWbemServices> {
    com();
    // SAFETY: standard WMI connection to the local root\wmi namespace.
    unsafe {
        let locator: IWbemLocator = CoCreateInstance(&WbemLocator, None, CLSCTX_INPROC_SERVER)?;
        let empty = BSTR::new();
        let services = locator.ConnectServer(&BSTR::from("ROOT\\WMI"), &empty, &empty, &empty, 0, &empty, None)?;
        CoSetProxyBlanket(
            &services,
            RPC_C_AUTHN_WINNT,
            RPC_C_AUTHZ_NONE,
            None,
            RPC_C_AUTHN_LEVEL_CALL,
            RPC_C_IMP_LEVEL_IMPERSONATE,
            None,
            EOAC_NONE,
        )?;
        Ok(services)
    }
}

fn first(services: &IWbemServices, class: &str) -> Option<IWbemClassObject> {
    // SAFETY: a WQL query; one row is read into a one-element slice.
    unsafe {
        let rows = services
            .ExecQuery(
                &BSTR::from("WQL"),
                &BSTR::from(format!("SELECT * FROM {class} WHERE Active=TRUE")),
                WBEM_FLAG_FORWARD_ONLY | WBEM_FLAG_RETURN_IMMEDIATELY,
                None,
            )
            .ok()?;
        let mut row = [None];
        let mut count = 0;
        let _ = rows.Next(2000, &mut row, &mut count);
        row[0].take()
    }
}

fn property(object: &IWbemClassObject, name: PCWSTR) -> Option<VARIANT> {
    let mut value = VARIANT::default();
    // SAFETY: the property is written into an empty VARIANT, which clears itself.
    unsafe { object.Get(name, 0, &mut value, None, None) }.ok().map(|()| value)
}

fn read_brightness() -> Option<f64> {
    let services = wmi().ok()?;
    let row = first(&services, "WmiMonitorBrightness")?;
    let value = property(&row, w!("CurrentBrightness"))?;
    u32::try_from(&value).ok().map(|v| v as f64 / 100.0)
}

fn write_brightness(level: f64) -> windows::core::Result<bool> {
    let services = wmi()?;
    let Some(row) = first(&services, "WmiMonitorBrightnessMethods") else { return Ok(false) };
    let Some(path) = property(&row, w!("__PATH")).and_then(|v| BSTR::try_from(&v).ok()) else { return Ok(false) };
    // SAFETY: the documented ExecMethod sequence: the class's in-parameters, filled, run on the instance.
    unsafe {
        let mut class = None;
        services.GetObject(&BSTR::from("WmiMonitorBrightnessMethods"), Default::default(), None, Some(&mut class), None)?;
        let Some(class) = class else { return Ok(false) };
        let mut signature = None;
        class.GetMethod(w!("WmiSetBrightness"), 0, &mut signature, std::ptr::null_mut())?;
        let Some(signature) = signature else { return Ok(false) };
        let parameters = signature.SpawnInstance(0)?;
        // WMI takes a uint32 as VT_I4 and a uint8 as VT_UI1.
        parameters.Put(w!("Timeout"), 0, &VARIANT::from(0i32), 0)?;
        parameters.Put(w!("Brightness"), 0, &VARIANT::from((level * 100.0).round() as u8), 0)?;
        services.ExecMethod(&path, &BSTR::from("WmiSetBrightness"), Default::default(), None, &parameters, None, None)?;
    }
    Ok(true)
}

// MARK: Windows and programs

struct Window {
    handle: HWND,
    pid: u32,
    title: String,
}

unsafe extern "system" fn collect(window: HWND, found: LPARAM) -> BOOL {
    let found = &mut *(found.0 as *mut Vec<Window>);
    let mut cloaked = 0u32;
    let _ = DwmGetWindowAttribute(window, DWMWA_CLOAKED, &mut cloaked as *mut u32 as *mut c_void, 4);
    let owned = GetWindow(window, GW_OWNER).is_ok_and(|o| !o.is_invalid());
    let tool = GetWindowLongW(window, GWL_EXSTYLE) as u32 & WS_EX_TOOLWINDOW.0 != 0;
    if IsWindowVisible(window).as_bool() && cloaked == 0 && !owned && !tool {
        let mut title = [0u16; 256];
        let length = GetWindowTextW(window, &mut title).max(0) as usize;
        if length > 0 {
            let mut pid = 0;
            GetWindowThreadProcessId(window, Some(&mut pid));
            found.push(Window { handle: window, pid, title: String::from_utf16_lossy(&title[..length]) });
        }
    }
    true.into()
}

fn windows_on_screen() -> Vec<Window> {
    let mut found: Vec<Window> = Vec::new();
    // SAFETY: the callback only runs during this call, with this vector.
    let _ = unsafe { EnumWindows(Some(collect), LPARAM(&mut found as *mut Vec<Window> as isize)) };
    found
}

pub(crate) fn program(pid: u32) -> Option<PathBuf> {
    // SAFETY: the handle is closed; the buffer's length is passed in and out.
    unsafe {
        let process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid).ok()?;
        let mut buffer = [0u16; 1024];
        let mut length = buffer.len() as u32;
        let read = QueryFullProcessImageNameW(process, PROCESS_NAME_WIN32, PWSTR(buffer.as_mut_ptr()), &mut length);
        let _ = CloseHandle(process);
        read.ok()?;
        Some(PathBuf::from(String::from_utf16_lossy(&buffer[..length as usize])))
    }
}

/// The shell's own processes, which are never quit (like the Finder on a Mac).
const SHELL: &[&str] = &["explorer.exe", "textinputhost.exe", "shellexperiencehost.exe", "searchhost.exe", "startmenuexperiencehost.exe", "lockapp.exe"];

/// Store apps all live in one host process: their window's title is their name.
const FRAME_HOST: &str = "applicationframehost.exe";

fn shell_open(target: &str) -> Done {
    // SAFETY: nul-terminated strings held across the call.
    let result = unsafe { ShellExecuteW(None, w!("open"), &HSTRING::from(target), None, None, SW_SHOWNORMAL) };
    // Values over 32 are success.
    if result.0 as usize > 32 {
        Ok(())
    } else {
        Err(Failure::new("not_found", "That app or address could not be opened."))
    }
}

fn shutdown(arguments: &[&str]) -> Done {
    match std::process::Command::new("shutdown").args(arguments).creation_flags(CREATE_NO_WINDOW).status() {
        Ok(s) if s.success() => Ok(()),
        _ => Err(Failure::new("failed", "Windows did not allow that.")),
    }
}

unsafe extern "system" fn monitor(handle: HMONITOR, _: HDC, _: *mut RECT, found: LPARAM) -> BOOL {
    let found = &mut *(found.0 as *mut Vec<Display>);
    let mut info = MONITORINFO { cbSize: std::mem::size_of::<MONITORINFO>() as u32, ..Default::default() };
    if GetMonitorInfoW(handle, &mut info).as_bool() {
        let (mut x, mut y) = (96, 96);
        let _ = GetDpiForMonitor(handle, MDT_EFFECTIVE_DPI, &mut x, &mut y);
        let r = info.rcMonitor;
        let main = info.dwFlags & 1 != 0; // MONITORINFOF_PRIMARY
        found.push(Display {
            id: found.len() as u32 + 1,
            pixel_width: (r.right - r.left).max(0) as u32,
            pixel_height: (r.bottom - r.top).max(0) as u32,
            scale: x as f64 / 96.0,
            main,
            builtin: false,
        });
    }
    true.into()
}

/// The clipboard, open until dropped.
struct Clipboard;

impl Clipboard {
    fn open() -> Result<Clipboard, Failure> {
        // SAFETY: closed in `drop`.
        unsafe { OpenClipboard(None) }.map_err(failed("The clipboard is busy"))?;
        Ok(Clipboard)
    }
}

impl Drop for Clipboard {
    fn drop(&mut self) {
        // SAFETY: opened in `open`.
        let _ = unsafe { CloseClipboard() };
    }
}

/// The desktop's icon list view.
fn desktop_icons() -> Option<HWND> {
    // SAFETY: window lookups by class name.
    unsafe {
        let view = |parent: HWND| FindWindowExW(Some(parent), None, w!("SHELLDLL_DefView"), None).ok();
        let mut found = FindWindowW(w!("Progman"), None).ok().and_then(view);
        let mut worker = None;
        while found.is_none() {
            worker = FindWindowExW(None, worker, w!("WorkerW"), None).ok();
            let Some(w) = worker else { break };
            found = view(w);
        }
        FindWindowExW(Some(found?), None, w!("SysListView32"), None).ok()
    }
}

#[derive(Default)]
pub struct WindowsMachine {
    kept_awake: std::sync::atomic::AtomicBool,
}

impl Machine for WindowsMachine {
    fn info(&self) -> Info {
        let bios = "HARDWARE\\DESCRIPTION\\System\\BIOS";
        let version = "SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion";
        let machine = |path: &str, name: &str| registry_string(HKEY_LOCAL_MACHINE, path, name);
        let mut info = Info {
            model_name: info::model_name(machine(bios, "SystemManufacturer").as_deref(), machine(bios, "SystemProductName").as_deref()),
            chip: machine("HARDWARE\\DESCRIPTION\\System\\CentralProcessor\\0", "ProcessorNameString").and_then(|s| info::chip_name(&s)),
            os_version: info::os_version(
                machine(version, "ProductName").as_deref(),
                machine(version, "DisplayVersion").as_deref(),
                machine(version, "CurrentBuild").and_then(|b| b.parse().ok()),
            ),
            screen_locked: Some(!crate::input::desktop_open()),
            appearance: registry_number(HKEY_CURRENT_USER, PERSONALIZE, "AppsUseLightTheme").map(|v| if v == 0 { "dark" } else { "light" }.to_string()),
            ..Info::default()
        };
        // SAFETY: each call writes one structure of the declared size.
        unsafe {
            let mut memory = MEMORYSTATUSEX { dwLength: std::mem::size_of::<MEMORYSTATUSEX>() as u32, ..Default::default() };
            if GlobalMemoryStatusEx(&mut memory).is_ok() {
                info.memory_bytes = Some(memory.ullTotalPhys);
            }
            let drive = std::env::var("SystemDrive").unwrap_or_else(|_| "C:".into()) + "\\";
            let (mut free, mut total) = (0u64, 0u64);
            if GetDiskFreeSpaceExW(&HSTRING::from(drive), Some(&mut free), Some(&mut total), None).is_ok() {
                info.disk_free_bytes = Some(free);
                info.disk_total_bytes = Some(total);
            }
            let mut power = SYSTEM_POWER_STATUS::default();
            if GetSystemPowerStatus(&mut power).is_ok() {
                (info.battery_percent, info.charging, info.on_ac) = info::battery(power.ACLineStatus, power.BatteryFlag, power.BatteryLifePercent);
            }
            let _ = EnumDisplayMonitors(None, None, Some(monitor), LPARAM(&mut info.displays as *mut Vec<Display> as isize));
            info.input_volume = endpoint(eCapture).ok().and_then(|e| e.GetMasterVolumeLevelScalar().ok()).map(|v| v as f64);
        }
        info
    }

    fn levels(&self) -> Levels {
        let output = endpoint(eRender).ok();
        // SAFETY: reads from a live endpoint.
        let (volume, muted) = match &output {
            Some(e) => unsafe { (e.GetMasterVolumeLevelScalar().ok().map(|v| v as f64), e.GetMute().ok().map(|m| m.as_bool())) },
            None => (None, None),
        };
        Levels::new(volume, muted, read_brightness()).with_bluetooth(bluetooth_power())
    }

    fn set_volume(&self, level: f64, muted: bool) -> Done {
        let output = endpoint(eRender).map_err(|_| Failure::unsupported("This output has no volume control."))?;
        // SAFETY: a live endpoint; no event context.
        unsafe {
            output.SetMasterVolumeLevelScalar(level as f32, std::ptr::null()).map_err(failed("The volume could not be set"))?;
            output.SetMute(muted, std::ptr::null()).map_err(failed("Mute could not be set"))
        }
    }

    fn set_bluetooth(&self, on: bool) -> Done {
        match write_bluetooth(on) {
            Ok(true) => Ok(()),
            _ => Err(Failure::unsupported("Bluetooth cannot be set on this PC.")),
        }
    }
    fn set_brightness(&self, level: f64) -> Done {
        match write_brightness(level) {
            Ok(true) => Ok(()),
            _ => Err(Failure::unsupported("This display's brightness cannot be set.")),
        }
    }

    fn has_input_volume(&self) -> bool {
        endpoint(eCapture).is_ok()
    }

    fn set_input_volume(&self, level: f64) -> Done {
        let input = endpoint(eCapture).map_err(|_| Failure::unsupported("There is no microphone."))?;
        // SAFETY: a live endpoint.
        unsafe { input.SetMasterVolumeLevelScalar(level as f32, std::ptr::null()) }.map_err(failed("The microphone level could not be set"))
    }

    fn power(&self, what: Power) -> Done {
        match what {
            // SAFETY: no arguments.
            Power::Lock => unsafe { LockWorkStation() }.map_err(failed("This PC could not be locked")),
            // SAFETY: a broadcast with no pointers; 2 is "off".
            Power::DisplaySleep => unsafe { PostMessageW(Some(HWND_BROADCAST), WM_SYSCOMMAND, WPARAM(SC_MONITORPOWER as usize), LPARAM(2)) }
                .map_err(failed("The display could not be turned off")),
            // SAFETY: sleep, not hibernate, not forced.
            Power::Sleep => match unsafe { SetSuspendState(false, false, false) } {
                true => Ok(()),
                false => Err(Failure::new("failed", "Windows did not allow sleep.")),
            },
            // No /f: apps may hold it up to ask about unsaved work.
            Power::Restart => shutdown(&["/r", "/t", "0"]),
            Power::Shutdown => shutdown(&["/s", "/t", "0"]),
            Power::LogOut => shutdown(&["/l"]),
        }
    }

    fn apply_keep_awake(&self, on: bool) {
        if self.kept_awake.swap(on, std::sync::atomic::Ordering::SeqCst) != on {
            let state = if on { ES_CONTINUOUS | ES_SYSTEM_REQUIRED | ES_DISPLAY_REQUIRED } else { ES_CONTINUOUS };
            // SAFETY: flags only; held by the calling (system) thread.
            unsafe { SetThreadExecutionState(state) };
        }
    }

    fn nudge(&self) {
        // SAFETY: one complete input structure; a move by nothing.
        unsafe {
            let input = INPUT { r#type: INPUT_MOUSE, Anonymous: INPUT_0 { mi: MOUSEINPUT { dwFlags: MOUSEEVENTF_MOVE, dwExtraInfo: crate::input::inject::MARKER, ..Default::default() } } };
            SendInput(&[input], std::mem::size_of::<INPUT>() as i32);
        }
    }

    fn last_input(&self) -> u32 {
        let mut info = LASTINPUTINFO { cbSize: std::mem::size_of::<LASTINPUTINFO>() as u32, dwTime: 0 };
        // SAFETY: a valid out pointer with its size set.
        let _ = unsafe { GetLastInputInfo(&mut info) };
        info.dwTime
    }

    fn apps(&self) -> Vec<App> {
        // SAFETY: the foreground window handle may be null, which matches nothing.
        let front = unsafe { GetForegroundWindow() };
        let mut apps: Vec<App> = Vec::new();
        for window in windows_on_screen() {
            if window.pid == std::process::id() {
                continue;
            }
            let Some(path) = program(window.pid) else { continue };
            let file = path.file_name().map(|f| f.to_string_lossy().to_ascii_lowercase()).unwrap_or_default();
            if SHELL.contains(&file.as_str()) || file.starts_with("grlab") {
                continue;
            }
            let (bundle_id, name) = if file == FRAME_HOST {
                (bundle_id_from(&window.title), window.title.clone())
            } else {
                let stem = path.file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default();
                let mut letters = stem.chars();
                let name = letters.next().map(|c| c.to_uppercase().collect::<String>() + letters.as_str()).unwrap_or_default();
                (bundle_id_from(&file), name)
            };
            // SAFETY: a window handle just enumerated.
            let (active, hidden) = unsafe { (window.handle == front, IsIconic(window.handle).as_bool()) };
            match apps.iter_mut().find(|a| a.pid == window.pid && a.bundle_id == bundle_id) {
                Some(a) => {
                    a.active |= active;
                    a.hidden &= hidden;
                }
                None => apps.push(App { bundle_id, name, pid: window.pid, active, hidden }),
            }
        }
        apps
    }

    fn close(&self, pid: u32) {
        for window in windows_on_screen().iter().filter(|w| w.pid == pid) {
            // SAFETY: asks the window to close, as its own close button does.
            let _ = unsafe { PostMessageW(Some(window.handle), WM_CLOSE, WPARAM(0), LPARAM(0)) };
        }
    }

    fn force_quit(&self, pid: u32) {
        // SAFETY: the handle is closed.
        unsafe {
            if let Ok(process) = OpenProcess(PROCESS_TERMINATE, false, pid) {
                let _ = TerminateProcess(process, 1);
                let _ = CloseHandle(process);
            }
        }
    }

    /// Quit means no window is left: many programs keep a background process.
    fn is_running(&self, pid: u32) -> bool {
        windows_on_screen().iter().any(|w| w.pid == pid)
    }

    fn pause(&self, seconds: f64) {
        std::thread::sleep(std::time::Duration::from_secs_f64(seconds));
    }

    fn open_app(&self, bundle_id: &str) -> Done {
        shell_open(bundle_id)
    }

    fn open_url(&self, url: &str) -> Done {
        shell_open(url)
    }

    fn set_appearance(&self, dark: bool) -> Done {
        let value: u32 = u32::from(!dark);
        for name in ["AppsUseLightTheme", "SystemUsesLightTheme"] {
            // SAFETY: a DWORD and its size.
            let status = unsafe {
                RegSetKeyValueW(
                    HKEY_CURRENT_USER,
                    &HSTRING::from(PERSONALIZE),
                    &HSTRING::from(name),
                    REG_DWORD.0,
                    Some(&value as *const u32 as *const c_void),
                    4,
                )
            };
            status.ok().map_err(failed("The appearance could not be changed"))?;
        }
        // SAFETY: the string outlives the call, which waits at most a second.
        unsafe {
            SendMessageTimeoutW(
                HWND_BROADCAST,
                WM_SETTINGCHANGE,
                WPARAM(0),
                LPARAM(w!("ImmersiveColorSet").as_ptr() as isize),
                SMTO_ABORTIFHUNG,
                1000,
                None,
            );
        }
        Ok(())
    }

    /// Hidden until shown again or until Explorer restarts; nothing is written.
    fn set_desktop_icons(&self, shown: bool) -> Done {
        let icons = desktop_icons().ok_or_else(|| Failure::unsupported("The desktop icons could not be found."))?;
        // SAFETY: the desktop's own list view.
        let _ = unsafe { ShowWindow(icons, if shown { SW_SHOW } else { SW_HIDE }) };
        Ok(())
    }

    fn downloads(&self) -> Option<PathBuf> {
        Some(PathBuf::from(std::env::var_os("USERPROFILE")?).join("Downloads")).filter(|p| p.is_dir())
    }

    fn timestamp(&self) -> String {
        // SAFETY: returns a structure.
        let t = unsafe { GetLocalTime() };
        format!("{:04}-{:02}-{:02} {:02}.{:02}.{:02}", t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond)
    }

    fn read_clipboard(&self) -> Result<String, Failure> {
        let _open = Clipboard::open()?;
        // SAFETY: the clipboard is open; the data is locked while it is read, no further than its size.
        unsafe {
            // What password managers set to say "do not copy this elsewhere".
            let concealed = RegisterClipboardFormatW(w!("ExcludeClipboardContentFromMonitorProcessing"));
            if concealed != 0 && IsClipboardFormatAvailable(concealed).is_ok() {
                return Err(Failure::new("concealed", "The clipboard holds something marked private."));
            }
            let Ok(data) = GetClipboardData(CF_UNICODETEXT) else { return Ok(String::new()) };
            let memory = HGLOBAL(data.0);
            let pointer = GlobalLock(memory) as *const u16;
            if pointer.is_null() {
                return Err(Failure::new("failed", "The clipboard could not be read."));
            }
            let units = std::slice::from_raw_parts(pointer, GlobalSize(memory) / 2);
            let end = units.iter().position(|&c| c == 0).unwrap_or(units.len());
            let mut text = String::from_utf16_lossy(&units[..end]);
            let _ = GlobalUnlock(memory);
            let mut keep = text.len().min(super::commands::MAX_CLIPBOARD_BYTES);
            while !text.is_char_boundary(keep) {
                keep -= 1;
            }
            text.truncate(keep);
            Ok(text)
        }
    }

    fn write_clipboard(&self, text: &str) -> Done {
        let units: Vec<u16> = text.encode_utf16().chain([0]).collect();
        let _open = Clipboard::open()?;
        // SAFETY: the memory is filled while locked; the clipboard owns it once set, otherwise it is freed.
        unsafe {
            EmptyClipboard().map_err(failed("The clipboard could not be written"))?;
            let memory = GlobalAlloc(GMEM_MOVEABLE, units.len() * 2).map_err(failed("The clipboard could not be written"))?;
            let pointer = GlobalLock(memory) as *mut u16;
            if !pointer.is_null() {
                std::ptr::copy_nonoverlapping(units.as_ptr(), pointer, units.len());
                let _ = GlobalUnlock(memory);
                if SetClipboardData(CF_UNICODETEXT, Some(HANDLE(memory.0))).is_ok() {
                    return Ok(());
                }
            }
            let _ = GlobalFree(Some(memory));
        }
        Err(Failure::new("failed", "The clipboard could not be written."))
    }

    fn type_text(&self, text: &str) -> Done {
        if !crate::input::desktop_open() {
            return Err(Failure::new("secure_input", "Windows is blocking typed input here (the screen is locked or a security prompt is up)."));
        }
        for group in inject::typing(text) {
            inject::send(&group);
            self.pause(0.008); // apps drop characters that arrive all at once
        }
        Ok(())
    }

    fn ask_privacy(&self, camera: bool) -> Result<bool, Failure> {
        let denied = super::privacy_denied();
        if !(if camera { denied.camera } else { denied.microphone }) {
            return Ok(false);
        }
        shell_open(if camera { "ms-settings:privacy-webcam" } else { "ms-settings:privacy-microphone" })?;
        Ok(true)
    }
}
