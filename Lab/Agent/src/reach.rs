//! A lab laptop stays reachable (docs/specs/lab-admin.md LA15; PROTOCOL.md section 14): its own wake-ups before bookings,
//! and the wake signal for another laptop of the lab. Staying on while plugged in is `awake.rs`.
//!
//! `pmset` goes through the runner it is given, and the signal through the sender it is given: only the installed service
//! has real ones.

use std::io;
use std::net::{Ipv4Addr, SocketAddr, UdpSocket};
use std::path::PathBuf;
use std::sync::{Arc, Mutex};

use serde::{Deserialize, Serialize};

use crate::commands::Command;
use crate::control::PowerRunner;

const PMSET: &str = "/usr/bin/pmset";
/// Whose the scheduled wake-ups are.
const OWNER: &str = "com.sibhimanyu.greenroom.lab.agent";
/// How long before a booking the laptop wakes.
const AHEAD_MS: u64 = 10 * 60 * 1000;
/// Nothing is scheduled nearer than this, or farther than `FARTHEST_MS`.
const NEAREST_MS: u64 = 60 * 1000;
const FARTHEST_MS: u64 = 7 * 24 * 60 * 60 * 1000;
const MOST: usize = 5;

/// A wake-up this agent made: when, and the words `pmset` was given, which cancel it.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Eq)]
struct Made {
    at_ms: u64,
    stamp: String,
}

/// `MM/dd/yy HH:mm:ss` in this computer's own time, as `pmset` reads it.
#[cfg(unix)]
fn stamp(at_ms: u64) -> Option<String> {
    let secs = libc::time_t::try_from(at_ms / 1000).ok()?;
    // SAFETY: `tm` is plain numbers, filled by localtime_r from `secs`.
    let mut tm: libc::tm = unsafe { std::mem::zeroed() };
    if unsafe { libc::localtime_r(&secs, &mut tm) }.is_null() {
        return None;
    }
    Some(format!("{:02}/{:02}/{:02} {:02}:{:02}:{:02}", tm.tm_mon + 1, tm.tm_mday, tm.tm_year % 100, tm.tm_hour, tm.tm_min, tm.tm_sec))
}

#[cfg(not(unix))]
fn stamp(_at_ms: u64) -> Option<String> {
    None
}

pub struct Wakes {
    runner: PowerRunner,
    /// The wake-ups made and not yet cancelled or past.
    file: PathBuf,
    one_at_a_time: Mutex<()>,
}

impl Wakes {
    pub fn new(runner: PowerRunner, file: PathBuf) -> Wakes {
        Wakes { runner, file, one_at_a_time: Mutex::new(()) }
    }

    fn pmset(&self, args: &[&str]) -> bool {
        self.runner.0.lock().unwrap().run(&Command::new(PMSET, args)).is_ok_and(|o| o.success)
    }

    fn made(&self) -> Vec<Made> {
        std::fs::read(&self.file).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default()
    }

    /// Makes the scheduled wake-ups match these bookings' starts. An empty list removes every one of ours.
    pub fn sync(&self, bookings_ms: &[u64], now_ms: u64) {
        let _one = self.one_at_a_time.lock().unwrap();
        let mut wanted: Vec<u64> = bookings_ms.iter().map(|t| t.saturating_sub(AHEAD_MS)).filter(|t| *t > now_ms + NEAREST_MS && *t < now_ms + FARTHEST_MS).collect();
        wanted.sort_unstable();
        wanted.dedup();
        wanted.truncate(MOST);
        let before = self.made();
        let mut keep = Vec::new();
        for m in &before {
            // One that is past, or about to happen, has done its work. One that will not cancel is tried again.
            if m.at_ms <= now_ms {
                continue;
            }
            if wanted.contains(&m.at_ms) || !self.pmset(&["schedule", "cancel", "wake", &m.stamp, OWNER]) {
                keep.push(m.clone());
            }
        }
        for at_ms in wanted {
            if keep.iter().any(|m| m.at_ms == at_ms) {
                continue;
            }
            let Some(stamp) = stamp(at_ms) else { continue };
            if self.pmset(&["schedule", "wake", &stamp, OWNER]) {
                keep.push(Made { at_ms, stamp });
            }
        }
        if keep != before {
            if keep.is_empty() {
                let _ = std::fs::remove_file(&self.file);
            } else if let Ok(bytes) = serde_json::to_vec(&keep) {
                let _ = crate::record::private::write_atomic(&self.file, &bytes);
            }
        }
    }
}

/// `aa:bb:cc:dd:ee:ff` of one device: not zero, not a group or everybody's.
pub fn parse_mac(text: &str) -> Option<[u8; 6]> {
    let mut out = [0u8; 6];
    let mut parts = text.split(':');
    for b in &mut out {
        let p = parts.next().filter(|p| p.len() == 2 && p.bytes().all(|c| c.is_ascii_hexdigit()))?;
        *b = u8::from_str_radix(p, 16).ok()?;
    }
    (parts.next().is_none() && out != [0; 6] && out[0] & 1 == 0).then_some(out)
}

/// The magic packet (PROTOCOL.md 6.17).
pub fn magic(mac: [u8; 6]) -> Vec<u8> {
    let mut out = vec![0xFF; 6];
    (0..16).for_each(|_| out.extend(mac));
    out
}

/// What puts a wake signal on the network.
#[derive(Clone)]
pub struct Sender(pub Arc<dyn Fn(&[u8]) -> io::Result<()> + Send + Sync>);

impl std::fmt::Debug for Sender {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("Sender")
    }
}

/// The broadcast addresses of this computer's own networks.
#[cfg(unix)]
fn broadcasts() -> Vec<Ipv4Addr> {
    let mut out = vec![Ipv4Addr::BROADCAST];
    let mut list: *mut libc::ifaddrs = std::ptr::null_mut();
    // SAFETY: getifaddrs fills `list` on success; it is freed below and only read before that.
    if unsafe { libc::getifaddrs(&mut list) } != 0 {
        return out;
    }
    let mut cursor = list;
    while !cursor.is_null() {
        // SAFETY: a non-null node of that list.
        let ifa = unsafe { &*cursor };
        cursor = ifa.ifa_next;
        let flags = ifa.ifa_flags as libc::c_int;
        if flags & libc::IFF_BROADCAST == 0 || flags & libc::IFF_UP == 0 || flags & libc::IFF_LOOPBACK != 0 {
            continue;
        }
        #[cfg(any(target_os = "macos", target_os = "ios"))]
        let to = ifa.ifa_dstaddr;
        #[cfg(not(any(target_os = "macos", target_os = "ios")))]
        let to = ifa.ifa_ifu;
        // SAFETY: for a broadcast interface this is its broadcast address, or null.
        if !to.is_null() && libc::c_int::from(unsafe { (*to).sa_family }) == libc::AF_INET {
            let a = unsafe { &*(to as *const libc::sockaddr_in) };
            out.push(Ipv4Addr::from(u32::from_be(a.sin_addr.s_addr)));
        }
    }
    // SAFETY: the list getifaddrs returned.
    unsafe { libc::freeifaddrs(list) };
    out.sort();
    out.dedup();
    out
}

#[cfg(not(unix))]
fn broadcasts() -> Vec<Ipv4Addr> {
    vec![Ipv4Addr::BROADCAST]
}

/// The real sender: this network only, port 9. Good when one of the sends went.
pub fn broadcast(packet: &[u8]) -> io::Result<()> {
    let socket = UdpSocket::bind((Ipv4Addr::UNSPECIFIED, 0))?;
    socket.set_broadcast(true)?;
    let mut sent = Err(io::Error::from(io::ErrorKind::NotConnected));
    for to in broadcasts() {
        match socket.send_to(packet, SocketAddr::from((to, 9))) {
            Ok(_) => sent = Ok(()),
            Err(e) if sent.is_err() => sent = Err(e),
            Err(_) => {}
        }
    }
    sent
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::commands::{CommandOutput, CommandRunner};

    struct Ran(Arc<Mutex<Vec<Vec<String>>>>, Arc<std::sync::atomic::AtomicBool>);
    impl CommandRunner for Ran {
        fn run(&mut self, cmd: &Command) -> anyhow::Result<CommandOutput> {
            assert_eq!(cmd.program, PMSET);
            assert!(!cmd.args.iter().any(|a| a == "cancelall" || a == "disablesleep"), "{:?}", cmd.args);
            self.0.lock().unwrap().push(cmd.args.clone());
            Ok(CommandOutput { success: !self.1.load(std::sync::atomic::Ordering::SeqCst), output: String::new() })
        }
    }

    const NOW: u64 = 1_800_000_000_000;
    const HOUR: u64 = 3_600_000;

    #[test]
    fn makes_its_own_wake_ups_and_cancels_only_those() {
        let dir = tempfile::tempdir().unwrap();
        let (ran, refuses) = (Arc::new(Mutex::new(Vec::new())), Arc::new(std::sync::atomic::AtomicBool::new(false)));
        let w = Wakes::new(PowerRunner::new(Ran(ran.clone(), refuses.clone())), dir.path().join("wakes.json"));
        let take = || std::mem::take(&mut *ran.lock().unwrap());
        // Too near, too far, and two good ones.
        w.sync(&[NOW + AHEAD_MS, NOW + 30 * 24 * HOUR, NOW + 5 * HOUR, NOW + 2 * HOUR, NOW + 2 * HOUR], NOW);
        let made = take();
        assert_eq!(made.len(), 2);
        assert!(made.iter().all(|a| a[..2] == ["schedule", "wake"] && a[3] == OWNER && a[2].len() == 17), "{made:?}");
        w.sync(&[NOW + 2 * HOUR, NOW + 5 * HOUR], NOW);
        assert!(take().is_empty(), "nothing new");
        // One booking is gone: exactly its wake-up is cancelled, by the words it was made with.
        w.sync(&[NOW + 5 * HOUR], NOW);
        assert_eq!(take(), [vec!["schedule".to_string(), "cancel".into(), "wake".into(), made[0][2].clone(), OWNER.into()]]);
        // A cancel the system refuses is kept and tried again.
        refuses.store(true, std::sync::atomic::Ordering::SeqCst);
        w.sync(&[], NOW);
        refuses.store(false, std::sync::atomic::Ordering::SeqCst);
        take();
        w.sync(&[], NOW);
        assert_eq!(take().len(), 1);
        assert!(!dir.path().join("wakes.json").exists());
        // A past one is just forgotten.
        w.sync(&[NOW + 2 * HOUR], NOW);
        take();
        w.sync(&[], NOW + 3 * HOUR);
        assert!(take().is_empty());
    }

    #[test]
    fn the_signal_is_for_one_device_only() {
        let mac = parse_mac("aa:bb:cc:00:11:22").unwrap();
        let p = magic(mac);
        assert_eq!((p.len(), &p[..6], &p[96..]), (102, &[0xFF; 6][..], &mac[..]));
        for bad in ["", "aa:bb:cc:00:11", "aa:bb:cc:00:11:22:33", "ff:ff:ff:ff:ff:ff", "01:00:5e:00:00:01", "00:00:00:00:00:00", "aa-bb-cc-00-11-22", "192.168.1.255", "+a:bb:cc:00:11:22"] {
            assert_eq!(parse_mac(bad), None, "{bad}");
        }
    }
}
