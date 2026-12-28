//! Starting the test browser. It runs in a job object of its own that is closed with this helper (or killed with it),
//! so only what was started here is ever ended, and it never outlives the helper.

use std::path::PathBuf;
use std::sync::Mutex;
use std::time::Duration;

use windows::core::{HSTRING, PWSTR};
use windows::Win32::Foundation::{CloseHandle, HANDLE};
use windows::Win32::System::JobObjects::{
    AssignProcessToJobObject, CreateJobObjectW, IsProcessInJob, JobObjectBasicAccountingInformation, JobObjectExtendedLimitInformation,
    QueryInformationJobObject, SetInformationJobObject, TerminateJobObject, JOBOBJECT_BASIC_ACCOUNTING_INFORMATION,
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION, JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE,
};
use windows::Win32::System::Registry::{HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE};
use windows::Win32::System::Threading::{
    CreateProcessW, OpenProcess, ResumeThread, TerminateProcess, CREATE_SUSPENDED, PROCESS_INFORMATION, PROCESS_QUERY_LIMITED_INFORMATION,
    STARTUPINFOW,
};

use super::{rules, Launcher, Running};
use crate::system::windows_machine::registry_string;

/// The running test browser's job (a `HANDLE` as a number), for `owns`.
static JOB: Mutex<Option<isize>> = Mutex::new(None);

fn handle(value: isize) -> HANDLE {
    HANDLE(value as *mut std::ffi::c_void)
}

/// Whether a process belongs to the test browser (its clicks are the web test's, not `activity`'s).
pub fn owns(pid: u32) -> bool {
    let job = JOB.lock().unwrap_or_else(|e| e.into_inner());
    let Some(job) = *job else { return false };
    let mut inside = windows::core::BOOL(0);
    // SAFETY: a job we hold (the lock keeps it open) and a process handle that is closed again.
    unsafe {
        let Ok(process) = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, false, pid) else { return false };
        let asked = IsProcessInJob(process, Some(handle(job)), &mut inside);
        let _ = CloseHandle(process);
        asked.is_ok() && inside.as_bool()
    }
}

struct Process {
    job: isize,
    pid: u32,
}

impl Process {
    fn active(&self) -> u32 {
        let mut info = JOBOBJECT_BASIC_ACCOUNTING_INFORMATION::default();
        // SAFETY: one structure and its size, from a job we hold.
        let asked = unsafe {
            QueryInformationJobObject(
                Some(handle(self.job)),
                JobObjectBasicAccountingInformation,
                (&mut info as *mut JOBOBJECT_BASIC_ACCOUNTING_INFORMATION).cast(),
                std::mem::size_of_val(&info) as u32,
                None,
            )
        };
        if asked.is_ok() {
            info.ActiveProcesses
        } else {
            0
        }
    }
}

impl Running for Process {
    fn pid(&self) -> u32 {
        self.pid
    }

    /// Any of its processes: Chrome may hand over from the one that was started.
    fn alive(&mut self) -> bool {
        self.job != 0 && self.active() > 0
    }

    fn end(&mut self) {
        if self.job == 0 {
            return;
        }
        // SAFETY: a job we hold.
        let _ = unsafe { TerminateJobObject(handle(self.job), 0) };
        for _ in 0..30 {
            if self.active() == 0 {
                break;
            }
            std::thread::sleep(Duration::from_millis(100));
        }
        let mut shared = JOB.lock().unwrap_or_else(|e| e.into_inner());
        if *shared == Some(self.job) {
            *shared = None;
        }
        // SAFETY: closed once; `job` is zeroed.
        let _ = unsafe { CloseHandle(handle(self.job)) };
        self.job = 0;
    }
}

impl Drop for Process {
    fn drop(&mut self) {
        self.end();
    }
}

pub struct WindowsLauncher;

impl Launcher for WindowsLauncher {
    fn browser(&self) -> Option<rules::Browser> {
        rules::find(
            |exe| {
                let key = format!(r"SOFTWARE\Microsoft\Windows\CurrentVersion\App Paths\{exe}");
                [HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE].into_iter().filter_map(|root| registry_string(root, &key, "")).collect()
            },
            |name| std::env::var(name).ok(),
            |path| std::path::Path::new(path).is_file(),
        )
    }

    fn profiles(&self) -> Option<PathBuf> {
        Some(PathBuf::from(std::env::var_os("LOCALAPPDATA")?).join("Greenroom Lab").join("web-profiles"))
    }

    fn version(&self, browser: &rules::Browser) -> String {
        crate::fileinfo::version(&browser.path).unwrap_or_default()
    }

    fn start(&self, browser: &rules::Browser, arguments: &[String]) -> Result<Box<dyn Running>, String> {
        let cannot = |e: windows::core::Error| format!("{} could not be started ({e}).", browser.kind.name);
        // SAFETY: an unnamed job with default security; the structure and its size.
        let job = unsafe { CreateJobObjectW(None, None) }.map_err(cannot)?;
        let mut limits = JOBOBJECT_EXTENDED_LIMIT_INFORMATION::default();
        limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        let mut running = Process { job: job.0 as isize, pid: 0 };
        unsafe {
            SetInformationJobObject(
                job,
                JobObjectExtendedLimitInformation,
                (&limits as *const JOBOBJECT_EXTENDED_LIMIT_INFORMATION).cast(),
                std::mem::size_of_val(&limits) as u32,
            )
        }
        .map_err(cannot)?;

        let mut command: Vec<u16> = rules::command_line(&browser.path, arguments).encode_utf16().chain([0]).collect();
        let startup = STARTUPINFOW { cb: std::mem::size_of::<STARTUPINFOW>() as u32, ..Default::default() };
        let mut made = PROCESS_INFORMATION::default();
        // SAFETY: NUL-terminated buffers that outlive the call; no handles are inherited (the pipe stays ours). It is
        // made suspended so that nothing it starts can be outside the job.
        unsafe {
            CreateProcessW(
                &HSTRING::from(browser.path.as_str()),
                Some(PWSTR(command.as_mut_ptr())),
                None,
                None,
                false,
                CREATE_SUSPENDED,
                None,
                None,
                &startup,
                &mut made,
            )
            .map_err(cannot)?;
            let held = AssignProcessToJobObject(job, made.hProcess);
            if held.is_ok() {
                ResumeThread(made.hThread);
            } else {
                // Never run a browser that could not be ended again.
                let _ = TerminateProcess(made.hProcess, 1);
            }
            let _ = CloseHandle(made.hThread);
            let _ = CloseHandle(made.hProcess);
            held.map_err(cannot)?;
        }
        running.pid = made.dwProcessId;
        *JOB.lock().unwrap_or_else(|e| e.into_inner()) = Some(running.job);
        Ok(Box::new(running))
    }
}
