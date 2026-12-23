//! The named pipes that stand in for the Unix sockets (`helper_ipc.rs`). The helper pipe admits SYSTEM and the person
//! signed in at the console; the admin pipe admits SYSTEM and elevated administrators. A development run also admits
//! the account running it.

use std::io;
use std::os::windows::io::{AsRawHandle, RawHandle};
use std::path::{Path, PathBuf};
use std::time::Duration;

use tokio::net::windows::named_pipe::{ClientOptions, NamedPipeClient, NamedPipeServer, ServerOptions};
use windows_sys::Win32::Foundation::{ERROR_ACCESS_DENIED, ERROR_PIPE_BUSY, HANDLE};
use windows_sys::Win32::Security::{SetKernelObjectSecurity, DACL_SECURITY_INFORMATION, SECURITY_ATTRIBUTES, TOKEN_QUERY};
use windows_sys::Win32::System::Pipes::{GetNamedPipeClientProcessId, GetNamedPipeClientSessionId};
use windows_sys::Win32::System::Threading::{OpenProcess, OpenProcessToken, PROCESS_QUERY_LIMITED_INFORMATION};

use super::{console_user, current_user_sid, token_sid, Descriptor, Handle, SYSTEM_SID};

/// An accepted connection.
pub type LocalStream = NamedPipeServer;

/// How often a waiting helper pipe checks whether someone else has signed in.
const USER_CHECK: Duration = Duration::from_secs(2);

pub struct LocalListener {
    path: PathBuf,
    admin: bool,
    /// The instance waiting for the next client. There is always one, so the name never becomes free to squat on.
    next: tokio::sync::Mutex<Option<NamedPipeServer>>,
}

fn sddl(admin: bool) -> String {
    let me = current_user_sid().unwrap_or_else(|_| SYSTEM_SID.into());
    let mut s = String::from("D:P(A;;GA;;;SY)");
    if admin {
        s.push_str("(A;;GA;;;BA)");
    }
    if me != SYSTEM_SID {
        s.push_str(&format!("(A;;GA;;;{me})"));
    }
    if !admin {
        if let Some((_, sid)) = console_user().filter(|(_, sid)| *sid != me) {
            s.push_str(&format!("(A;;GRGW;;;{sid})"));
        }
    }
    s
}

fn create(path: &Path, first: bool, sddl: &str) -> io::Result<NamedPipeServer> {
    let sd = Descriptor::from_sddl(sddl)?;
    let mut sa = SECURITY_ATTRIBUTES { nLength: std::mem::size_of::<SECURITY_ATTRIBUTES>() as u32, lpSecurityDescriptor: sd.0, bInheritHandle: 0 };
    let mut options = ServerOptions::new();
    options.first_pipe_instance(first).write_dac(true).reject_remote_clients(true);
    // SAFETY: `sa` and the descriptor it points at outlive the call.
    let server = unsafe { options.create_with_security_attributes_raw(path, (&mut sa as *mut SECURITY_ATTRIBUTES).cast()) }?;
    // A later instance inherits the first one's list, so set it again: the signed-in person may have changed.
    set_dacl(&server, &sd)?;
    Ok(server)
}

fn set_dacl(server: &NamedPipeServer, sd: &Descriptor) -> io::Result<()> {
    // SAFETY: the server's handle was opened with WRITE_DAC.
    if unsafe { SetKernelObjectSecurity(server.as_raw_handle() as HANDLE, DACL_SECURITY_INFORMATION, sd.0) } == 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(())
}

fn listen_as(path: &Path, admin: bool) -> io::Result<LocalListener> {
    let server = create(path, true, &sddl(admin))?;
    Ok(LocalListener { path: path.to_path_buf(), admin, next: tokio::sync::Mutex::new(Some(server)) })
}

/// The helper's pipe.
pub fn listen(path: &Path) -> io::Result<LocalListener> {
    listen_as(path, false)
}

/// The `grlab pair|status|unpair` pipe.
pub fn listen_admin(path: &Path) -> io::Result<LocalListener> {
    listen_as(path, true)
}

impl LocalListener {
    pub async fn accept(&self) -> io::Result<(LocalStream, ())> {
        let mut slot = self.next.lock().await;
        if slot.is_none() {
            match create(&self.path, false, &sddl(self.admin)) {
                Ok(s) => *slot = Some(s),
                Err(e) => {
                    // The accept loops try again at once; do not spin.
                    tokio::time::sleep(Duration::from_secs(1)).await;
                    return Err(e);
                }
            }
        }
        let mut allowed = sddl(self.admin);
        loop {
            let server = slot.as_ref().expect("filled above");
            match tokio::time::timeout(USER_CHECK, server.connect()).await {
                Ok(Ok(())) => break,
                Ok(Err(e)) => {
                    slot.take();
                    return Err(e);
                }
                Err(_) => {
                    let now = sddl(self.admin);
                    if now != allowed {
                        set_dacl(server, &Descriptor::from_sddl(&now)?)?;
                        allowed = now;
                    }
                }
            }
        }
        let connected = slot.take().expect("filled above");
        *slot = create(&self.path, false, &sddl(self.admin)).ok();
        Ok((connected, ()))
    }
}

pub async fn connect(path: &Path) -> io::Result<NamedPipeClient> {
    let mut tries = 0;
    loop {
        match ClientOptions::new().open(path) {
            Ok(c) => return Ok(c),
            Err(e) if e.raw_os_error() == Some(ERROR_PIPE_BUSY as i32) && tries < 50 => {
                tries += 1;
                tokio::time::sleep(Duration::from_millis(100)).await;
            }
            Err(e) if e.raw_os_error() == Some(ERROR_ACCESS_DENIED as i32) => {
                return Err(io::Error::new(io::ErrorKind::PermissionDenied, "access denied: use an administrator PowerShell"));
            }
            Err(e) => return Err(e),
        }
    }
}

/// The pipe's access list already decides who may connect; there is no file to hand over.
pub fn give_to_uid(_path: &Path, _uid: u32) -> io::Result<()> {
    Ok(())
}

fn client_sid(handle: RawHandle) -> io::Result<String> {
    let mut pid = 0u32;
    // SAFETY: a connected server pipe handle.
    if unsafe { GetNamedPipeClientProcessId(handle as HANDLE, &mut pid) } == 0 {
        return Err(io::Error::last_os_error());
    }
    // SAFETY: opening by id; the handle is checked and owned.
    let process = unsafe { OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid) };
    if process.is_null() {
        return Err(io::Error::last_os_error());
    }
    let process = Handle(process);
    let mut token: HANDLE = std::ptr::null_mut();
    // SAFETY: a valid process handle.
    if unsafe { OpenProcessToken(process.0, TOKEN_QUERY, &mut token) } == 0 {
        return Err(io::Error::last_os_error());
    }
    token_sid(&Handle(token))
}

/// Is this client the person at the console, in the console session (or SYSTEM, or the account running a
/// development agent)? The uid of the macOS check has no meaning here.
pub fn peer_is_allowed(stream: &LocalStream, _allowed_uid: u32) -> bool {
    let handle = stream.as_raw_handle();
    let Ok(sid) = client_sid(handle) else { return false };
    if sid == SYSTEM_SID || current_user_sid().is_ok_and(|me| me == sid) {
        return true;
    }
    let mut session = 0u32;
    // SAFETY: a connected server pipe handle.
    if unsafe { GetNamedPipeClientSessionId(handle as HANDLE, &mut session) } == 0 {
        return false;
    }
    console_user().is_some_and(|(s, user)| s == session && user == sid)
}

/// The macOS code asks "which user am I" to mean "am I root": 0 when elevated.
pub fn current_uid() -> u32 {
    if super::is_elevated() { 0 } else { 1000 }
}
