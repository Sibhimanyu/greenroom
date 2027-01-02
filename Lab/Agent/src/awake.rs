//! No idle sleep while this computer is wanted (docs/specs/lab-admin.md LA12).
//!
//! `hold` (a session, a recording) keeps the system and the display on and wakes a sleeping display when the first one
//! starts. `hold_system` (a control room merely linked, an upload) keeps the system only. Both end with the last guard,
//! and with the agent. Nothing in the energy settings is changed, and a closed lid or Sleep still sleeps.
//!
//! Nothing is done until `use_system` is called, which only the agent's own `run` and Windows service do: a test never
//! touches the machine it runs on.
//!
//! macOS: a `caffeinate` child tied to the agent (`-w`). Windows: `SetThreadExecutionState` for the system only: the
//! service has no screen, so the display is the helper's (`ToHelper::Awake`). Elsewhere: nothing.

use std::sync::Mutex;
use std::time::Duration;

/// How often what should be running is checked.
const LOOK: Duration = Duration::from_secs(5);

/// Something that keeps the computer on until it is dropped.
pub trait Keeping: Send {
    /// False when it stopped by itself.
    fn alive(&mut self) -> bool {
        true
    }
}

pub trait Backend: Send {
    fn start(&mut self, display: bool) -> std::io::Result<Box<dyn Keeping>>;
    /// Turns a sleeping display on.
    fn wake(&mut self) {}
}

/// Who holds what, and what runs for them.
#[derive(Default)]
pub struct Holder {
    system: usize,
    display: usize,
    backend: Option<Box<dyn Backend>>,
    /// Whether it holds the display too.
    running: Option<(bool, Box<dyn Keeping>)>,
    said_failure: bool,
}

impl Holder {
    pub const fn new() -> Holder {
        Holder { system: 0, display: 0, backend: None, running: None, said_failure: false }
    }

    pub fn install(&mut self, backend: Box<dyn Backend>) {
        self.running = None;
        self.backend = Some(backend);
        self.check();
    }

    pub fn take(&mut self, display: bool) {
        if display {
            self.display += 1;
        } else {
            self.system += 1;
        }
        self.check();
        if display && self.display == 1 {
            if let Some(b) = &mut self.backend {
                b.wake();
            }
        }
    }

    pub fn give(&mut self, display: bool) {
        let n = if display { &mut self.display } else { &mut self.system };
        *n = n.saturating_sub(1);
        self.check();
    }

    /// Makes what runs match what is held, and starts again what stopped by itself.
    pub fn check(&mut self) {
        let wanted = (self.display > 0).then_some(true).or((self.system > 0).then_some(false));
        let Some(display) = wanted else {
            self.running = None;
            return;
        };
        match &mut self.running {
            Some((d, k)) if *d == display => {
                if k.alive() {
                    return;
                }
                log("the keep-awake stopped by itself; starting it again");
            }
            _ => {}
        }
        let Some(backend) = &mut self.backend else { return };
        // Started before the old one is dropped, so nothing is unheld in between.
        match backend.start(display) {
            Ok(k) => {
                self.running = Some((display, k));
                self.said_failure = false;
            }
            Err(e) => {
                // The old one, if any still runs, is better than none.
                if !std::mem::replace(&mut self.said_failure, true) {
                    log(&format!("could not keep this computer awake ({}); trying again", e.kind()));
                }
            }
        }
    }
}

fn log(m: &str) {
    let _ = std::io::Write::write_fmt(&mut std::io::stderr(), format_args!("[grlab] {m}\n"));
}

static HOLD: Mutex<Holder> = Mutex::new(Holder::new());

fn holder() -> std::sync::MutexGuard<'static, Holder> {
    HOLD.lock().unwrap_or_else(|e| e.into_inner())
}

/// Held for as long as something wants this computer on.
pub struct AwakeGuard {
    display: bool,
}

/// System and display: a session or a recording.
pub fn hold() -> AwakeGuard {
    holder().take(true);
    AwakeGuard { display: true }
}

/// The system only: a linked control room, an upload.
pub fn hold_system() -> AwakeGuard {
    holder().take(false);
    AwakeGuard { display: false }
}

impl Drop for AwakeGuard {
    fn drop(&mut self) {
        holder().give(self.display);
    }
}

/// Whether somebody holds the display on.
pub fn display_held() -> bool {
    holder().display > 0
}

/// The agent that runs on a real computer: holds from now on act on it. `screen`: the installed service, which also
/// keeps the display on and wakes it. Without it (development, the control-room Mac, and so every test that starts
/// `grlab`) only the system is kept awake.
pub fn use_system(screen: bool) {
    holder().install(Box::new(System { screen }));
    std::thread::spawn(|| loop {
        std::thread::sleep(LOOK);
        holder().check();
    });
}

struct System {
    #[cfg_attr(not(target_os = "macos"), allow(dead_code))]
    screen: bool,
}

#[cfg(target_os = "macos")]
fn caffeinate_args(display: bool, pid: u32) -> Vec<String> {
    let mut args = vec!["-i".to_string()];
    if display {
        args.push("-d".into());
    }
    args.extend(["-w".into(), pid.to_string()]);
    args
}

#[cfg(target_os = "macos")]
struct Child(std::process::Child);

#[cfg(target_os = "macos")]
impl Keeping for Child {
    fn alive(&mut self) -> bool {
        matches!(self.0.try_wait(), Ok(None))
    }
}

#[cfg(target_os = "macos")]
impl Drop for Child {
    fn drop(&mut self) {
        self.0.kill().ok();
        self.0.wait().ok();
    }
}

#[cfg(target_os = "macos")]
impl Backend for System {
    fn start(&mut self, display: bool) -> std::io::Result<Box<dyn Keeping>> {
        let child = std::process::Command::new("/usr/bin/caffeinate").args(caffeinate_args(display && self.screen, std::process::id())).spawn()?;
        Ok(Box::new(Child(child)))
    }

    /// "Somebody is here" for a few seconds, which turns a sleeping display on.
    fn wake(&mut self) {
        if !self.screen {
            return;
        }
        match std::process::Command::new("/usr/bin/caffeinate").args(["-u", "-t", "5"]).spawn() {
            Ok(mut c) => {
                std::thread::spawn(move || c.wait());
            }
            Err(e) => log(&format!("could not wake the display ({})", e.kind())),
        }
    }
}

/// The thread that asked Windows to stay on; Windows drops the request with the thread.
#[cfg(windows)]
struct Thread(#[allow(dead_code)] std::sync::mpsc::Sender<()>);

#[cfg(windows)]
impl Keeping for Thread {}

#[cfg(windows)]
impl Backend for System {
    fn start(&mut self, _display: bool) -> std::io::Result<Box<dyn Keeping>> {
        use windows_sys::Win32::System::Power::{SetThreadExecutionState, ES_CONTINUOUS, ES_SYSTEM_REQUIRED};
        let (end, ended) = std::sync::mpsc::channel::<()>();
        std::thread::Builder::new().spawn(move || {
            // SAFETY: flags only; held by this thread until the sender is dropped.
            if unsafe { SetThreadExecutionState(ES_CONTINUOUS | ES_SYSTEM_REQUIRED) } == 0 {
                log("Windows did not take the keep-awake");
            }
            let _ = ended.recv();
            // SAFETY: flags only.
            unsafe { SetThreadExecutionState(ES_CONTINUOUS) };
        })?;
        Ok(Box::new(Thread(end)))
    }
}

#[cfg(not(any(target_os = "macos", windows)))]
impl Backend for System {
    fn start(&mut self, _display: bool) -> std::io::Result<Box<dyn Keeping>> {
        Err(std::io::ErrorKind::Unsupported.into())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::Arc;

    #[derive(Default, Clone)]
    struct Stub {
        said: Arc<Mutex<Vec<String>>>,
        dead: Arc<AtomicBool>,
        refuses: Arc<AtomicBool>,
    }

    struct Kept(Stub, bool);

    impl Keeping for Kept {
        fn alive(&mut self) -> bool {
            !self.0.dead.load(Ordering::SeqCst)
        }
    }

    impl Drop for Kept {
        fn drop(&mut self) {
            self.0.said.lock().unwrap().push(format!("stop {}", kind(self.1)));
        }
    }

    fn kind(display: bool) -> &'static str {
        if display { "display" } else { "system" }
    }

    impl Backend for Stub {
        fn start(&mut self, display: bool) -> std::io::Result<Box<dyn Keeping>> {
            if self.refuses.load(Ordering::SeqCst) {
                return Err(std::io::ErrorKind::NotFound.into());
            }
            self.dead.store(false, Ordering::SeqCst);
            self.said.lock().unwrap().push(format!("start {}", kind(display)));
            Ok(Box::new(Kept(self.clone(), display)))
        }

        fn wake(&mut self) {
            self.said.lock().unwrap().push("wake".into());
        }
    }

    impl Stub {
        fn said(&self) -> Vec<String> {
            std::mem::take(&mut self.said.lock().unwrap())
        }
    }

    fn holder() -> (Holder, Stub) {
        let (mut h, stub) = (Holder::new(), Stub::default());
        h.install(Box::new(stub.clone()));
        (h, stub)
    }

    #[test]
    fn a_session_holds_the_display_and_wakes_it_once() {
        let (mut h, stub) = holder();
        h.take(true);
        assert_eq!(stub.said(), ["start display", "wake"]);
        // A recording in the same session, and a second check: nothing new, and no second wake.
        h.take(true);
        h.check();
        h.give(true);
        assert_eq!(stub.said(), Vec::<String>::new());
        h.give(true);
        assert_eq!(stub.said(), ["stop display"]);
    }

    #[test]
    fn an_upload_or_a_link_holds_the_system_only() {
        let (mut h, stub) = holder();
        h.take(false);
        assert_eq!(stub.said(), ["start system"]);
        // A session on top, then over: the new one starts before the old one stops.
        h.take(true);
        assert_eq!(stub.said(), ["start display", "stop system", "wake"]);
        h.give(true);
        assert_eq!(stub.said(), ["start system", "stop display"]);
        h.give(false);
        assert_eq!(stub.said(), ["stop system"]);
    }

    #[test]
    fn one_that_stopped_or_would_not_start_is_started_again_without_waking() {
        let (mut h, stub) = holder();
        stub.refuses.store(true, Ordering::SeqCst);
        h.take(true);
        assert_eq!(stub.said(), ["wake"]);
        stub.refuses.store(false, Ordering::SeqCst);
        h.check();
        assert_eq!(stub.said(), ["start display"]);
        stub.dead.store(true, Ordering::SeqCst);
        h.check();
        assert_eq!(stub.said(), ["start display", "stop display"]);
        h.give(true);
        h.check();
        assert_eq!(stub.said(), ["stop display"]);
    }

    #[test]
    #[cfg(target_os = "macos")]
    fn caffeinate_follows_the_agent_and_holds_the_display_only_when_asked() {
        assert_eq!(caffeinate_args(true, 7), ["-i", "-d", "-w", "7"]);
        assert_eq!(caffeinate_args(false, 7), ["-i", "-w", "7"]);
    }
}
