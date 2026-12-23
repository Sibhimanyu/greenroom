//! Keeps the tester machine from idle sleep while a control room is linked.
//!
//! A sleeping Mac drops off Wi-Fi, so the control room loses it mid-session and shows "Reconnecting" or "No machine is
//! reachable". While at least one control link is open the agent holds `caffeinate -i` (idle system sleep only: the
//! display may still sleep, a closed lid still sleeps). The hold ends when the last link closes.

use std::process::Child;
use std::sync::Mutex;

struct Hold {
    links: usize,
    child: Option<Child>,
}

static HOLD: Mutex<Hold> = Mutex::new(Hold { links: 0, child: None });

/// Held for as long as one control link is open.
pub struct AwakeGuard(());

/// Counts one more linked control room; the first one starts the hold.
pub fn hold() -> AwakeGuard {
    let mut h = HOLD.lock().unwrap();
    h.links += 1;
    if h.links == 1 && h.child.is_none() {
        h.child = start();
    }
    AwakeGuard(())
}

impl Drop for AwakeGuard {
    fn drop(&mut self) {
        let mut h = HOLD.lock().unwrap();
        h.links = h.links.saturating_sub(1);
        if h.links == 0 {
            if let Some(mut c) = h.child.take() {
                c.kill().ok();
                c.wait().ok();
            }
        }
    }
}

#[cfg(target_os = "macos")]
fn start() -> Option<Child> {
    // -w: the hold also ends if the agent itself dies.
    let pid = std::process::id().to_string();
    std::process::Command::new("/usr/bin/caffeinate").args(["-i", "-w", &pid]).spawn().ok()
}

#[cfg(not(target_os = "macos"))]
fn start() -> Option<Child> {
    // Windows keeps its own power plan here for now.
    None
}

/// Control links counted now (tests).
pub fn links() -> usize {
    HOLD.lock().unwrap().links
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_hold_follows_the_links() {
        let base = links();
        let a = hold();
        let b = hold();
        assert_eq!(links(), base + 2);
        drop(a);
        assert_eq!(links(), base + 1);
        drop(b);
        assert_eq!(links(), base);
    }
}
