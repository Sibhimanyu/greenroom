//! Windows only (`cfg(windows)`, see lib.rs): the Win32 calls the agent needs. Security descriptors for the pipes and
//! the data folder, who is signed in at the console, and the elevated check that stands in for "is root".

pub mod host;
pub mod interface;
pub mod ipc;
pub mod session;

use std::ffi::OsStr;
use std::io;
use std::os::windows::ffi::OsStrExt;
use std::path::{Path, PathBuf};

use windows_sys::Win32::Foundation::{CloseHandle, LocalFree, HANDLE};
use windows_sys::Win32::Security::Authorization::{
    ConvertSidToStringSidW, ConvertStringSecurityDescriptorToSecurityDescriptorW, SDDL_REVISION_1,
};
use windows_sys::Win32::Security::{
    GetTokenInformation, SetFileSecurityW, TokenElevation, TokenUser, DACL_SECURITY_INFORMATION, OWNER_SECURITY_INFORMATION,
    PROTECTED_DACL_SECURITY_INFORMATION, PSECURITY_DESCRIPTOR, TOKEN_ELEVATION, TOKEN_QUERY, TOKEN_USER,
};
use windows_sys::Win32::System::RemoteDesktop::{
    WTSFreeMemory, WTSGetActiveConsoleSessionId, WTSQuerySessionInformationW, WTSQueryUserToken, WTSUserName,
};
use windows_sys::Win32::System::Threading::{GetCurrentProcess, OpenProcessToken};

/// The SID of LocalSystem, which the installed service runs as.
pub const SYSTEM_SID: &str = "S-1-5-18";

/// A NUL-terminated UTF-16 string for the `W` calls.
pub fn wide(s: impl AsRef<OsStr>) -> Vec<u16> {
    s.as_ref().encode_wide().chain(std::iter::once(0)).collect()
}

/// # Safety
/// `p` is null or a NUL-terminated UTF-16 string.
pub(crate) unsafe fn from_wide(p: *const u16) -> String {
    if p.is_null() {
        return String::new();
    }
    let mut n = 0;
    while unsafe { *p.add(n) } != 0 {
        n += 1;
    }
    String::from_utf16_lossy(unsafe { std::slice::from_raw_parts(p, n) })
}

/// A handle closed on drop.
pub struct Handle(pub HANDLE);

// SAFETY: a kernel handle is a process-wide value; it may be used and closed from any thread.
unsafe impl Send for Handle {}

impl Drop for Handle {
    fn drop(&mut self) {
        if !self.0.is_null() {
            // SAFETY: this value owns the handle.
            unsafe { CloseHandle(self.0) };
        }
    }
}

/// A security descriptor made from SDDL, freed on drop.
pub struct Descriptor(pub PSECURITY_DESCRIPTOR);

impl Descriptor {
    pub fn from_sddl(sddl: &str) -> io::Result<Descriptor> {
        let mut sd: PSECURITY_DESCRIPTOR = std::ptr::null_mut();
        // SAFETY: the input is NUL-terminated; `sd` receives a LocalAlloc'ed descriptor.
        let ok = unsafe { ConvertStringSecurityDescriptorToSecurityDescriptorW(wide(sddl).as_ptr(), SDDL_REVISION_1, &mut sd, std::ptr::null_mut()) };
        if ok == 0 { Err(io::Error::last_os_error()) } else { Ok(Descriptor(sd)) }
    }
}

impl Drop for Descriptor {
    fn drop(&mut self) {
        // SAFETY: allocated by the conversion above.
        unsafe { LocalFree(self.0) };
    }
}

fn process_token() -> io::Result<Handle> {
    let mut token: HANDLE = std::ptr::null_mut();
    // SAFETY: the current-process pseudo handle is always valid; `token` receives a handle we own.
    if unsafe { OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut token) } == 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(Handle(token))
}

/// `S-1-5-...` of the user a token belongs to.
pub fn token_sid(token: &Handle) -> io::Result<String> {
    // u64s, so the TOKEN_USER at the front is aligned.
    let mut buf = [0u64; 32];
    let mut used = 0u32;
    // SAFETY: the buffer's size is passed with it.
    if unsafe { GetTokenInformation(token.0, TokenUser, buf.as_mut_ptr().cast(), std::mem::size_of_val(&buf) as u32, &mut used) } == 0 {
        return Err(io::Error::last_os_error());
    }
    // SAFETY: filled with a TOKEN_USER just above.
    let user = unsafe { &*(buf.as_ptr() as *const TOKEN_USER) };
    let mut text: *mut u16 = std::ptr::null_mut();
    // SAFETY: a valid SID from the token; `text` is freed below.
    if unsafe { ConvertSidToStringSidW(user.User.Sid, &mut text) } == 0 {
        return Err(io::Error::last_os_error());
    }
    // SAFETY: NUL-terminated string from the call above.
    let s = unsafe { from_wide(text) };
    unsafe { LocalFree(text.cast()) };
    Ok(s)
}

pub fn current_user_sid() -> io::Result<String> {
    token_sid(&process_token()?)
}

/// An administrator's elevated prompt, or the service itself. What "is root" means here.
pub fn is_elevated() -> bool {
    let Ok(token) = process_token() else { return false };
    let mut e = TOKEN_ELEVATION { TokenIsElevated: 0 };
    let mut used = 0u32;
    // SAFETY: the structure and its size.
    let ok = unsafe { GetTokenInformation(token.0, TokenElevation, (&mut e as *mut TOKEN_ELEVATION).cast(), std::mem::size_of::<TOKEN_ELEVATION>() as u32, &mut used) };
    ok != 0 && e.TokenIsElevated != 0
}

/// The session attached to the screen and keyboard; None while there is none (switching users).
pub fn console_session() -> Option<u32> {
    // SAFETY: no preconditions.
    let id = unsafe { WTSGetActiveConsoleSessionId() };
    (id != u32::MAX).then_some(id)
}

/// The signed-in user's token in `session`. Only LocalSystem may ask, and only while someone is signed in.
pub fn user_token(session: u32) -> io::Result<Handle> {
    let mut token: HANDLE = std::ptr::null_mut();
    // SAFETY: `token` receives a primary token we own.
    if unsafe { WTSQueryUserToken(session, &mut token) } == 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(Handle(token))
}

/// The session and SID of whoever is signed in at the console.
pub fn console_user() -> Option<(u32, String)> {
    let session = console_session()?;
    let sid = token_sid(&user_token(session).ok()?).ok()?;
    Some((session, sid))
}

/// False at the sign-in screen (then there is no helper to ask).
pub fn console_has_user() -> bool {
    let Some(session) = console_session() else { return false };
    let mut name: *mut u16 = std::ptr::null_mut();
    let mut bytes = 0u32;
    // SAFETY: the server handle 0 is this machine; `name` is freed below.
    if unsafe { WTSQuerySessionInformationW(std::ptr::null_mut(), session, WTSUserName, &mut name, &mut bytes) } == 0 {
        return false;
    }
    // SAFETY: a NUL-terminated name from the call above.
    let signed_in = !unsafe { from_wide(name) }.is_empty();
    unsafe { WTSFreeMemory(name.cast()) };
    signed_in
}

fn set_security(path: &Path, sddl: &str, what: u32) -> io::Result<()> {
    let sd = Descriptor::from_sddl(sddl)?;
    // SAFETY: a NUL-terminated path and a valid descriptor.
    if unsafe { SetFileSecurityW(wide(path).as_ptr(), what, sd.0) } == 0 { Err(io::Error::last_os_error()) } else { Ok(()) }
}

/// The access list of a private file: SYSTEM only when the service writes it. A development run (and an
/// administrator's `grlab update`) also keeps the account that wrote it.
fn private_sddl(inherit: &str, admins: bool) -> String {
    let me = current_user_sid().unwrap_or_else(|_| SYSTEM_SID.into());
    let mut s = format!("D:P(A;{inherit};FA;;;SY)");
    if admins {
        s.push_str(&format!("(A;{inherit};FA;;;BA)"));
    }
    if me != SYSTEM_SID {
        s.push_str(&format!("(A;{inherit};FA;;;{me})"));
    }
    s
}

/// The counterpart of mode 0600 (the identity key, the trust store).
pub fn protect_file(path: &Path) -> io::Result<()> {
    set_security(path, &private_sddl("", false), DACL_SECURITY_INFORMATION | PROTECTED_DACL_SECURITY_INFORMATION)
}

/// SYSTEM and Administrators only, inherited by everything inside: the counterpart of mode 0700.
pub fn protect_dir(path: &Path) -> io::Result<()> {
    set_security(path, &private_sddl("OICI", true), DACL_SECURITY_INFORMATION | PROTECTED_DACL_SECURITY_INFORMATION)
}

/// Makes Administrators the owner of `path` (needs elevation), so whoever made the folder first cannot reopen it.
pub fn own_by_admins(path: &Path) -> io::Result<()> {
    set_security(path, "O:BA", OWNER_SECURITY_INFORMATION)
}

fn env_dir(name: &str, fallback: &str) -> PathBuf {
    std::env::var_os(name).map(PathBuf::from).unwrap_or_else(|| PathBuf::from(fallback))
}

/// A program in `System32`, by full path so nothing earlier on PATH is run instead.
pub fn system32(program: &str) -> String {
    env_dir("SystemRoot", r"C:\Windows").join("System32").join(program).to_string_lossy().into_owned()
}
