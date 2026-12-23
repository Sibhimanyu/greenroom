//! Keeping one `grlab-helper.exe` running in the console session, as the LaunchAgent does on macOS. The service lives
//! in session 0, which has no screen, so it starts the helper with the signed-in person's token. The helper is
//! restarted (with backoff) when it exits, ended when that person is no longer at the console, and ended with the
//! service (a job object also ends it if the service dies).

use std::io;
use std::path::{Path, PathBuf};
use std::sync::mpsc::{Receiver, RecvTimeoutError, Sender};
use std::thread::JoinHandle;
use std::time::{Duration, Instant};

use windows_sys::Win32::Foundation::WAIT_TIMEOUT;
use windows_sys::Win32::System::Environment::{CreateEnvironmentBlock, DestroyEnvironmentBlock};
use windows_sys::Win32::System::JobObjects::{
    AssignProcessToJobObject, CreateJobObjectW, JobObjectExtendedLimitInformation, SetInformationJobObject,
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION, JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE,
};
use windows_sys::Win32::System::Threading::{
    CreateProcessAsUserW, ResumeThread, TerminateProcess, WaitForSingleObject, CREATE_NO_WINDOW, CREATE_SUSPENDED,
    CREATE_UNICODE_ENVIRONMENT, PROCESS_INFORMATION, STARTUPINFOW,
};

use super::{console_session, user_token, wide, Handle};

const POLL: Duration = Duration::from_secs(2);
/// A helper that ran this long is healthy: the next restart starts from the shortest wait again.
const HEALTHY: Duration = Duration::from_secs(60);

pub enum Event {
    /// Someone signed in, unlocked or switched user: look now.
    SessionChanged,
    Stop,
}

pub struct Launcher {
    pub events: Sender<Event>,
    thread: Option<JoinHandle<()>>,
}

impl Launcher {
    pub fn start(helper: PathBuf, pipe: PathBuf, events: Sender<Event>, rx: Receiver<Event>) -> Launcher {
        let thread = std::thread::spawn(move || run(&helper, &pipe, rx));
        Launcher { events, thread: Some(thread) }
    }

    /// Ends the helper and the thread.
    pub fn stop(mut self) {
        let _ = self.events.send(Event::Stop);
        if let Some(t) = self.thread.take() {
            let _ = t.join();
        }
    }
}

struct Child {
    session: u32,
    process: Handle,
    since: Instant,
}

impl Child {
    fn running(&self) -> bool {
        // SAFETY: a process handle we own.
        unsafe { WaitForSingleObject(self.process.0, 0) == WAIT_TIMEOUT }
    }
    fn kill(&self) {
        // SAFETY: a process handle we own.
        unsafe {
            TerminateProcess(self.process.0, 0);
            WaitForSingleObject(self.process.0, 5000);
        }
    }
}

fn kill_on_close_job() -> Option<Handle> {
    // SAFETY: an unnamed job with default security.
    let job = unsafe { CreateJobObjectW(std::ptr::null(), std::ptr::null()) };
    if job.is_null() {
        return None;
    }
    let job = Handle(job);
    // SAFETY: zeroed is a valid value of this plain structure.
    let mut info: JOBOBJECT_EXTENDED_LIMIT_INFORMATION = unsafe { std::mem::zeroed() };
    info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    // SAFETY: the structure and its size.
    let ok = unsafe {
        SetInformationJobObject(job.0, JobObjectExtendedLimitInformation, (&info as *const JOBOBJECT_EXTENDED_LIMIT_INFORMATION).cast(), std::mem::size_of::<JOBOBJECT_EXTENDED_LIMIT_INFORMATION>() as u32)
    };
    (ok != 0).then_some(job)
}

fn spawn(session: u32, helper: &Path, pipe: &Path, job: Option<&Handle>) -> io::Result<Child> {
    let token = user_token(session)?;
    let mut environment = std::ptr::null_mut();
    // SAFETY: the user's own environment block, destroyed below.
    if unsafe { CreateEnvironmentBlock(&mut environment, token.0, 0) } == 0 {
        return Err(io::Error::last_os_error());
    }
    let application = wide(helper);
    let mut command = wide(format!("\"{}\" --pipe {}", helper.display(), pipe.display()));
    let folder = wide(helper.parent().unwrap_or(Path::new(r"C:\")));
    let mut desktop = wide(r"winsta0\default");
    // SAFETY: zeroed is valid for both structures.
    let mut startup: STARTUPINFOW = unsafe { std::mem::zeroed() };
    startup.cb = std::mem::size_of::<STARTUPINFOW>() as u32;
    startup.lpDesktop = desktop.as_mut_ptr();
    let mut made: PROCESS_INFORMATION = unsafe { std::mem::zeroed() };
    // SAFETY: every pointer is to a NUL-terminated buffer or structure that outlives the call.
    let ok = unsafe {
        CreateProcessAsUserW(
            token.0,
            application.as_ptr(),
            command.as_mut_ptr(),
            std::ptr::null(),
            std::ptr::null(),
            0,
            CREATE_UNICODE_ENVIRONMENT | CREATE_NO_WINDOW | CREATE_SUSPENDED,
            environment,
            folder.as_ptr(),
            &startup,
            &mut made,
        )
    };
    let error = io::Error::last_os_error();
    // SAFETY: created above.
    unsafe { DestroyEnvironmentBlock(environment) };
    if ok == 0 {
        return Err(error);
    }
    let process = Handle(made.hProcess);
    let thread = Handle(made.hThread);
    // SAFETY: handles to the suspended process we just made.
    unsafe {
        if let Some(job) = job {
            AssignProcessToJobObject(job.0, process.0);
        }
        ResumeThread(thread.0);
    }
    Ok(Child { session, process, since: Instant::now() })
}

fn run(helper: &Path, pipe: &Path, events: Receiver<Event>) {
    let job = kill_on_close_job();
    let mut child: Option<Child> = None;
    let mut failures = 0u32;
    let mut not_before = Instant::now();
    let mut said = String::new();
    loop {
        let session = console_session();
        if let Some(c) = &child {
            if !c.running() {
                failures = if c.since.elapsed() >= HEALTHY { 0 } else { failures + 1 };
                not_before = Instant::now() + backoff(failures);
                eprintln!("[grlab] the session helper exited");
                child = None;
            } else if session != Some(c.session) || user_token(c.session).is_err() {
                eprintln!("[grlab] the person at the console changed: ending the session helper");
                c.kill();
                child = None;
                failures = 0;
            }
        }
        if child.is_none() && Instant::now() >= not_before {
            // No token: nobody is signed in.
            if let Some(session) = session.filter(|s| user_token(*s).is_ok()) {
                match spawn(session, helper, pipe, job.as_ref()) {
                    Ok(c) => {
                        eprintln!("[grlab] started the session helper in session {session}");
                        said.clear();
                        child = Some(c);
                    }
                    Err(e) => {
                        let why = format!("could not start {}: {e}", helper.display());
                        if why != said {
                            eprintln!("[grlab] {why}");
                            said = why;
                        }
                        failures += 1;
                        not_before = Instant::now() + backoff(failures);
                    }
                }
            }
        }
        match events.recv_timeout(POLL) {
            Ok(Event::SessionChanged) => not_before = Instant::now(),
            Ok(Event::Stop) | Err(RecvTimeoutError::Disconnected) => break,
            Err(RecvTimeoutError::Timeout) => {}
        }
    }
    if let Some(c) = child {
        c.kill();
    }
}

/// 1, 2, 4, 8, 16 s, then every 30 s.
pub fn backoff(failures: u32) -> Duration {
    Duration::from_secs(1u64.checked_shl(failures.saturating_sub(1)).map_or(30, |s| s.min(30)))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_wait_doubles_and_stops_at_half_a_minute() {
        let s: Vec<u64> = (0..9).map(|n| backoff(n).as_secs()).collect();
        assert_eq!(s, [1, 1, 2, 4, 8, 16, 30, 30, 30]);
        assert_eq!(backoff(200).as_secs(), 30);
    }
}
