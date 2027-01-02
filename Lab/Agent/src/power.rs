//! The system is about to sleep, or woke (docs/specs/lab-admin.md LA12). The sleep is never refused: the caller's
//! handler returns within a few seconds and the notice is then let go.
//!
//! macOS: IOKit's `IORegisterForSystemPower`, which a root daemon gets too. Windows: the service control handler
//! (`win::host`) makes these itself.

use crate::lab::LabService;
use std::sync::Arc;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Notice {
    Sleeping,
    Woke,
}

/// The most the system is held while the lab's server is told.
pub const SLEEP_WAIT: Duration = Duration::from_secs(3);

/// Writes a notice to the log (times only) and, before a sleep, tells the lab's server, waiting `SLEEP_WAIT` at most.
pub fn heard(lab: Option<Arc<LabService>>, log: fn(String)) -> Box<dyn Fn(Notice) + Send + Sync> {
    Box::new(move |notice| match notice {
        Notice::Sleeping => {
            log(format!("going to sleep, {}", utc(SystemTime::now())));
            let Some(lab) = lab.clone() else { return };
            let (told, telling) = std::sync::mpsc::channel();
            std::thread::spawn(move || {
                lab.going_to_sleep();
                let _ = told.send(());
            });
            let _ = telling.recv_timeout(SLEEP_WAIT);
        }
        Notice::Woke => {
            log(format!("awake again, {}", utc(SystemTime::now())));
            if let Some(lab) = &lab {
                lab.woke();
            }
        }
    })
}

/// `2027-01-02 10:15:03 UTC`, for the log.
pub fn utc(at: SystemTime) -> String {
    let secs = at.duration_since(UNIX_EPOCH).map_or(0, |d| d.as_secs()) as i64;
    let (days, day) = (secs.div_euclid(86_400), secs.rem_euclid(86_400));
    // Days since 1970 to a date (Howard Hinnant's algorithm).
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z - era * 146_097;
    let yoe = (doe - doe / 1_460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = yoe + era * 400 + i64::from(m <= 2);
    format!("{y:04}-{m:02}-{d:02} {:02}:{:02}:{:02} UTC", day / 3600, day % 3600 / 60, day % 60)
}

#[cfg(target_os = "macos")]
pub use mac::watch;

#[cfg(target_os = "macos")]
mod mac {
    use super::Notice;
    use core_foundation::base::TCFType;
    use core_foundation::runloop::{kCFRunLoopCommonModes, CFRunLoop, CFRunLoopSource, CFRunLoopSourceRef};
    use std::ffi::c_void;

    // IOKit/IOMessage.h
    const CAN_SLEEP: u32 = 0xe000_0270;
    const WILL_SLEEP: u32 = 0xe000_0280;
    const HAS_POWERED_ON: u32 = 0xe000_0300;

    type Callback = extern "C" fn(*mut c_void, u32, u32, *mut c_void);

    #[link(name = "IOKit", kind = "framework")]
    extern "C" {
        fn IORegisterForSystemPower(refcon: *mut c_void, port: *mut *mut c_void, callback: Callback, notifier: *mut u32) -> u32;
        fn IONotificationPortGetRunLoopSource(port: *mut c_void) -> CFRunLoopSourceRef;
        fn IOAllowPowerChange(kernel_port: u32, notification: isize) -> i32;
    }

    struct Watcher {
        root: std::sync::atomic::AtomicU32,
        on: Box<dyn Fn(Notice) + Send + Sync>,
    }

    /// What a message asks: a notice to hand on, and whether the system waits for a yes (never a no).
    fn read(message: u32) -> (Option<Notice>, bool) {
        match message {
            CAN_SLEEP => (None, true),
            WILL_SLEEP => (Some(Notice::Sleeping), true),
            HAS_POWERED_ON => (Some(Notice::Woke), false),
            _ => (None, false),
        }
    }

    extern "C" fn heard(refcon: *mut c_void, _service: u32, message: u32, argument: *mut c_void) {
        // SAFETY: the Watcher leaked in `watch`, never freed.
        let watcher = unsafe { &*(refcon as *const Watcher) };
        let (notice, allow) = read(message);
        if let Some(n) = notice {
            (watcher.on)(n);
        }
        if allow {
            // SAFETY: the port of this registration and the id this message came with.
            unsafe { IOAllowPowerChange(watcher.root.load(std::sync::atomic::Ordering::SeqCst), argument as isize) };
        }
    }

    /// Hands every notice to `on`, on a thread of its own, until the process ends. False when macOS would not take it.
    pub fn watch(on: Box<dyn Fn(Notice) + Send + Sync>) -> bool {
        let (ready, readied) = std::sync::mpsc::channel();
        std::thread::spawn(move || {
            let watcher: &'static Watcher = Box::leak(Box::new(Watcher { root: Default::default(), on }));
            let (mut port, mut notifier) = (std::ptr::null_mut(), 0u32);
            // SAFETY: out-pointers that outlive the call; the refcon lives for the process.
            let root = unsafe { IORegisterForSystemPower(watcher as *const Watcher as *mut c_void, &mut port, heard, &mut notifier) };
            if root == 0 || port.is_null() {
                let _ = ready.send(false);
                return;
            }
            watcher.root.store(root, std::sync::atomic::Ordering::SeqCst);
            // SAFETY: a source owned by the port, which is never destroyed; retained for the wrapper.
            let source = unsafe { CFRunLoopSource::wrap_under_get_rule(IONotificationPortGetRunLoopSource(port)) };
            // SAFETY: a constant mode name.
            CFRunLoop::get_current().add_source(&source, unsafe { kCFRunLoopCommonModes });
            let _ = ready.send(true);
            CFRunLoop::run_current();
        });
        readied.recv().unwrap_or(false)
    }

    #[cfg(test)]
    mod tests {
        use super::*;

        #[test]
        fn a_sleep_is_always_allowed_and_only_a_real_one_is_passed_on() {
            assert_eq!(read(CAN_SLEEP), (None, true));
            assert_eq!(read(WILL_SLEEP), (Some(Notice::Sleeping), true));
            assert_eq!(read(HAS_POWERED_ON), (Some(Notice::Woke), false));
            assert_eq!(read(0xe000_0320), (None, false));
        }

        /// Registering changes nothing about this Mac.
        #[test]
        fn macos_takes_the_registration() {
            assert!(watch(Box::new(|_| {})));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_log_says_the_time() {
        assert_eq!(utc(UNIX_EPOCH), "1970-01-01 00:00:00 UTC");
        assert_eq!(utc(UNIX_EPOCH + Duration::from_secs(1_798_884_903)), "2027-01-02 10:15:03 UTC");
        assert_eq!(utc(UNIX_EPOCH + Duration::from_secs(951_827_696)), "2000-02-29 12:34:56 UTC");
    }
}
