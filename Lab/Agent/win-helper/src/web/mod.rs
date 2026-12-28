//! The website test's browser (PROTOCOL.md 6.23): `web.launch` starts Chrome (or Edge) with a new profile of its own
//! and says where its debugging port is, `web.exited` says it was closed, `web.quit` ends it and deletes the profile.
//! One at a time; the tester's own browser is never touched. rules.rs decides, windows.rs does.

pub mod rules;
#[cfg(windows)]
pub mod windows;

use std::path::PathBuf;
use std::sync::mpsc::{Receiver, RecvTimeoutError, Sender};
use std::time::{Duration, Instant};

use crate::ipc::FromHelper;
use crate::Outbox;

/// How long a browser may take to open its debugging port.
const START_TIMEOUT: Duration = Duration::from_secs(20);
const POLL: Duration = Duration::from_millis(100);

#[derive(Debug)]
pub enum WebCmd {
    Launch { test_id: String },
    Quit { test_id: String },
    /// The session ended or the service is gone.
    QuitAll,
}

/// A browser this helper started. `end` ends every process of it, and nothing else.
pub trait Running {
    fn pid(&self) -> u32;
    fn alive(&mut self) -> bool;
    fn end(&mut self);
}

pub trait Launcher: Send {
    fn browser(&self) -> Option<rules::Browser>;
    /// The helper's own folder of test profiles.
    fn profiles(&self) -> Option<PathBuf>;
    fn version(&self, browser: &rules::Browser) -> String;
    fn start(&self, browser: &rules::Browser, arguments: &[String]) -> Result<Box<dyn Running>, String>;
}

struct Test {
    test_id: String,
    running: Box<dyn Running>,
    profile: PathBuf,
    version: String,
    /// `None` until the port has been said.
    port: Option<u16>,
    give_up: Instant,
}

struct Engine {
    launcher: Box<dyn Launcher>,
    out: Outbox,
    test: Option<Test>,
}

impl Engine {
    fn say(&self, message: FromHelper) {
        let _ = self.out.send(message.outgoing());
    }

    fn launched(&self, test: &Test, port: u16) {
        self.say(FromHelper::WebLaunched { test_id: test.test_id.clone(), port, pid: test.running.pid(), version: test.version.clone() });
    }

    /// Ends the browser, then deletes its profile (Windows lets go of the files a moment after the processes end).
    fn end(&mut self) {
        let Some(mut test) = self.test.take() else { return };
        test.running.end();
        let Some(root) = self.launcher.profiles() else { return };
        for _ in 0..20 {
            if rules::remove_profile(&root, &test.profile) || !test.profile.exists() {
                return;
            }
            std::thread::sleep(POLL);
        }
        eprintln!("a test profile could not be deleted yet; it goes with the next one");
    }

    fn start(&mut self, test_id: &str) -> Result<Test, String> {
        let browser = self.launcher.browser().ok_or("Neither Google Chrome nor Microsoft Edge is installed on this PC.")?;
        let root = self.launcher.profiles().ok_or("This PC has no folder for a test profile.")?;
        rules::sweep(&root);
        let profile = rules::new_profile(&root).map_err(|e| format!("A new browser profile could not be made ({e})."))?;
        let started = self.launcher.start(&browser, &rules::arguments(&profile.to_string_lossy()));
        match started {
            Ok(running) => Ok(Test {
                test_id: test_id.to_string(),
                running,
                profile,
                version: format!("{} {}", browser.kind.name, self.launcher.version(&browser)).trim().to_string(),
                port: None,
                give_up: Instant::now() + START_TIMEOUT,
            }),
            Err(reason) => {
                rules::remove_profile(&root, &profile);
                Err(reason)
            }
        }
    }

    fn command(&mut self, command: WebCmd) {
        match command {
            WebCmd::Launch { test_id } => {
                if let Some(test) = self.test.as_ref().filter(|t| t.test_id == test_id) {
                    // Asked again: say it again (or keep waiting).
                    if let Some(port) = test.port {
                        self.launched(test, port);
                    }
                    return;
                }
                self.end();
                match self.start(&test_id) {
                    Ok(test) => self.test = Some(test),
                    Err(reason) => self.say(FromHelper::WebFailed { test_id, reason }),
                }
            }
            WebCmd::Quit { test_id } => {
                if self.test.as_ref().is_some_and(|t| t.test_id == test_id) {
                    self.end();
                }
            }
            WebCmd::QuitAll => self.end(),
        }
    }

    fn tick(&mut self) {
        let Some(test) = &mut self.test else { return };
        let alive = test.running.alive();
        let test_id = test.test_id.clone();
        if test.port.is_some() {
            if !alive {
                self.end();
                self.say(FromHelper::WebExited { test_id });
            }
            return;
        }
        let port = std::fs::read_to_string(test.profile.join(rules::PORT_FILE)).ok().and_then(|t| rules::port(&t));
        let reason = match port {
            Some(port) if alive => {
                test.port = Some(port);
                if let Some(test) = &self.test {
                    self.launched(test, port);
                }
                return;
            }
            _ if !alive => "The browser closed before the test could start.",
            _ if Instant::now() >= test.give_up => "The browser did not open its debugging port (a company policy may forbid it).",
            _ => return,
        };
        self.end();
        self.say(FromHelper::WebFailed { test_id, reason: reason.into() });
    }

    fn run(mut self, commands: Receiver<WebCmd>) {
        if let Some(root) = self.launcher.profiles() {
            rules::sweep(&root);
        }
        loop {
            match commands.recv_timeout(POLL) {
                Ok(command) => self.command(command),
                Err(RecvTimeoutError::Timeout) => {}
                Err(RecvTimeoutError::Disconnected) => break,
            }
            self.tick();
        }
        self.end();
    }
}

pub fn spawn(out: Outbox, launcher: Box<dyn Launcher>) -> Sender<WebCmd> {
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::spawn(move || Engine { launcher, out, test: None }.run(rx));
    tx
}

/// Whether a browser this PC has can be used (capability `web`).
pub fn available() -> bool {
    real_launcher().browser().is_some()
}

#[cfg(windows)]
pub fn real_launcher() -> Box<dyn Launcher> {
    Box::new(windows::WindowsLauncher)
}

#[cfg(not(windows))]
pub fn real_launcher() -> Box<dyn Launcher> {
    Box::new(NoLauncher)
}

#[cfg(not(windows))]
pub struct NoLauncher;

#[cfg(not(windows))]
impl Launcher for NoLauncher {
    fn browser(&self) -> Option<rules::Browser> {
        None
    }
    fn profiles(&self) -> Option<PathBuf> {
        None
    }
    fn version(&self, _: &rules::Browser) -> String {
        String::new()
    }
    fn start(&self, _: &rules::Browser, _: &[String]) -> Result<Box<dyn Running>, String> {
        Err("This device cannot do that.".into())
    }
}

/// A pretend browser for `--selftest` and the tests: a real profile folder in a temporary place, a port written into
/// it as Chrome would, and no process.
pub mod synthetic {
    use std::path::PathBuf;
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::Arc;

    use super::{rules, Launcher, Running};

    pub struct Fake {
        pub root: PathBuf,
        /// Set to false: the tester closed it.
        pub open: Arc<AtomicBool>,
    }

    struct Process(Arc<AtomicBool>);

    impl Running for Process {
        fn pid(&self) -> u32 {
            4242
        }
        fn alive(&mut self) -> bool {
            self.0.load(Ordering::SeqCst)
        }
        fn end(&mut self) {
            self.0.store(false, Ordering::SeqCst);
        }
    }

    impl Launcher for Fake {
        fn browser(&self) -> Option<rules::Browser> {
            Some(rules::Browser { kind: rules::CHROME, path: r"C:\pretend\chrome.exe".into() })
        }
        fn profiles(&self) -> Option<PathBuf> {
            Some(self.root.clone())
        }
        fn version(&self, _: &rules::Browser) -> String {
            "1.2.3.4".into()
        }
        fn start(&self, _: &rules::Browser, arguments: &[String]) -> Result<Box<dyn Running>, String> {
            let profile = arguments.iter().find_map(|a| a.strip_prefix("--user-data-dir=")).ok_or("no profile")?;
            std::fs::write(PathBuf::from(profile).join(rules::PORT_FILE), "51234\n/devtools/browser/pretend").map_err(|e| e.to_string())?;
            self.open.store(true, Ordering::SeqCst);
            Ok(Box::new(Process(self.open.clone())))
        }
    }
}

#[cfg(test)]
mod tests {
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::Arc;

    use serde_json::{json, Value};

    use super::*;

    #[test]
    fn one_browser_at_a_time_and_its_profile_goes_with_it() {
        let root = std::env::temp_dir().join(format!("grlab-web-engine-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&root);
        let open = Arc::new(AtomicBool::new(false));
        let (out, mut said) = tokio::sync::mpsc::unbounded_channel();
        let mut engine = Engine { launcher: Box::new(synthetic::Fake { root: root.clone(), open: open.clone() }), out, test: None };
        let mut next = || match said.try_recv() {
            Ok(crate::Outgoing::Text(v)) => v,
            _ => Value::Null,
        };
        let profiles = || std::fs::read_dir(&root).map(|d| d.count()).unwrap_or(0);
        let launch = |id: &str| WebCmd::Launch { test_id: id.into() };

        engine.command(launch("w1"));
        engine.tick();
        assert_eq!(next(), json!({"type":"web.launched","test_id":"w1","port":51234,"pid":4242,"version":"Chrome 1.2.3.4"}));
        engine.command(launch("w1"));
        assert_eq!(next()["type"], "web.launched");
        engine.command(launch("w2"));
        engine.tick();
        assert_eq!(next()["test_id"], "w2");
        assert_eq!(profiles(), 1);
        engine.command(WebCmd::Quit { test_id: "w1".into() });
        assert!(open.load(Ordering::SeqCst), "another test's quit does nothing");
        engine.command(WebCmd::Quit { test_id: "w2".into() });
        assert!(!open.load(Ordering::SeqCst));
        assert_eq!((profiles(), next()), (0, Value::Null));

        engine.command(launch("w3"));
        engine.tick();
        next();
        open.store(false, Ordering::SeqCst);
        engine.tick();
        assert_eq!(next(), json!({"type":"web.exited","test_id":"w3"}));
        assert_eq!(profiles(), 0);
        engine.command(launch("w4"));
        open.store(false, Ordering::SeqCst);
        engine.tick();
        assert_eq!(next()["type"], "web.failed");
        assert_eq!(profiles(), 0);
        std::fs::remove_dir_all(&root).unwrap();
    }
}
