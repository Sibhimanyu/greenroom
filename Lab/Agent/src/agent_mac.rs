//! A Lab Mac app that never paired, let in by the lab (`PROTOCOL.md` 18, CR39; a child of `agent.rs`). The server's
//! `macorder` says which one certificate a session may come from; that certificate's connections must each carry a
//! `mac` permit. Nothing is written to the trust store, and of a permit only its end time is kept. Nothing here logs a
//! permit or a fingerprint.

use serde_json::Value;

use super::*;
use crate::live::permit::{self, About, Refusal, ServerKey, ALLOWANCE_MS};

/// Connections that have not said who they are yet; more are dropped at once.
pub(super) const MAX_STRANGERS: usize = 32;

#[derive(Default)]
pub(super) struct Gate(Mutex<Option<Grant>>);

struct Grant {
    session: String,
    laptop: String,
    key: ServerKey,
    fp: String,
    /// The server's clock at the last answer, and when that was.
    server_ms: u64,
    heard: Instant,
    order_until: u64,
    /// The latest end of any permit shown; `None` while nothing is let in.
    permit_until: Option<u64>,
}

impl Grant {
    fn now_ms(&self) -> u64 {
        self.server_ms + self.heard.elapsed().as_millis() as u64
    }

    fn lapsed(&self, until: u64) -> bool {
        self.now_ms() > until.saturating_add(ALLOWANCE_MS)
    }

    /// Checks a permit shown by `fp` and, when it is good, moves the end of what it opens.
    fn take(&mut self, fp: &str, signed: &str) -> Result<(), Refusal> {
        let about = About { laptop: &self.laptop, session: &self.session, now_ms: self.now_ms() };
        let until = permit::mac_permit(&self.key, signed, about, fp)?;
        self.permit_until = Some(self.permit_until.map_or(until, |t| t.max(until)));
        Ok(())
    }
}

fn not_paired() -> Message {
    Message::error("not_paired", "this host is not paired with this device", true)
}

/// What a Mac let in by a permit may not ask for: what a web session is refused too, and what would install software or
/// move the laptop to another network. A paired Mac keeps all of it.
fn forbidden(name: &str) -> bool {
    control::DESTRUCTIVE.contains(&name) || control::ENDS_RECORDING.contains(&name) || name.starts_with("network.") || name.starts_with("agent.")
}

impl Shared {
    /// A Mac session is on.
    pub(super) fn mac_on(&self) -> bool {
        self.mac.0.lock().unwrap().is_some()
    }

    pub(super) fn mac_session(&self) -> Option<String> {
        self.mac.0.lock().unwrap().as_ref().map(|g| g.session.clone())
    }

    /// A test's grant to `fp`, as a poll would give it.
    #[cfg(test)]
    pub(super) fn mac_hold(&self, fp: &str) {
        let der = [&[0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00][..], &[7; 32]].concat();
        let key = ServerKey::parse(&base64::engine::general_purpose::STANDARD.encode(der)).expect("a key");
        *self.mac.0.lock().unwrap() = Some(Grant { session: "s".into(), laptop: "lp".into(), key, fp: fp.into(), server_ms: 0, heard: Instant::now(), order_until: 60_000, permit_until: None });
    }

    #[cfg(test)]
    pub(super) fn mac_release(&self) {
        *self.mac.0.lock().unwrap() = None;
    }

    /// A Mac session is on and `fp` is not its Mac.
    pub(super) fn mac_held_from(&self, fp: &str) -> bool {
        self.mac.0.lock().unwrap().as_ref().is_some_and(|g| g.fp != fp)
    }

    /// `open` from a certificate that never paired.
    pub(super) fn mac_admit(&self, fp: &str, signed: Option<&str>) -> Result<(), Message> {
        // One use at a time: another host's session is not interrupted.
        let taken = self.session.lock().unwrap().as_ref().is_some_and(|s| !s.local && !s.preview && s.host_fp != fp);
        let mut gate = self.mac.0.lock().unwrap();
        let (Some(g), Some(signed)) = (gate.as_mut(), signed) else { return Err(not_paired()) };
        if g.fp != fp || g.lapsed(g.order_until) || self.live_on.load(Ordering::SeqCst) {
            return Err(not_paired());
        }
        g.take(fp, signed).map_err(|why| {
            log(format!("mac permit refused: {why:?}"));
            not_paired()
        })?;
        if taken {
            return Err(Message::error("busy", "another host is controlling this device", true));
        }
        Ok(())
    }

    /// A control message, before the usual handling: `Some` when it is answered here. A paired Mac's go on as ever.
    pub(super) fn mac_text(&self, fp: &str, text: &str) -> Option<Vec<Message>> {
        let msg = Message::from_json(text).ok();
        let paired = self.trust.lock().unwrap().contains(fp);
        if let Some(Message::Permit { permit }) = &msg {
            let mut gate = self.mac.0.lock().unwrap();
            return Some(match gate.as_mut().filter(|g| g.fp == fp).map(|g| g.take(fp, permit)) {
                Some(Err(why)) => {
                    log(format!("mac permit refused: {why:?}"));
                    vec![Message::error("permit", "that permit is not good", false)]
                }
                _ => Vec::new(),
            });
        }
        if paired {
            return None;
        }
        match msg? {
            Message::Command(req) if forbidden(&req.name) => Some(vec![crate::protocol::CommandOutcome::failed(&req, "not_allowed", "A lab session cannot do that.")]),
            Message::AgentUpdate { .. } | Message::NetworkAllowChanges { .. } | Message::NetworkSwitch { .. } => Some(vec![Message::error("not_allowed", "a lab session cannot do that", false)]),
            _ => None,
        }
    }

    /// `hello`'s capabilities: a Mac that was let in is not offered what it would be refused.
    pub(super) fn mac_capabilities(&self, fp: &str, mut all: Vec<String>) -> Vec<String> {
        if !self.trust.lock().unwrap().contains(fp) {
            all.retain(|c| !forbidden(c));
        }
        all
    }

    /// What a poll said: the session wanting this laptop, or none.
    pub(super) fn mac_said(self: &Arc<Self>, lab: &LabService, time_ms: u64, said: Option<&Value>) {
        let Some(said) = said else { return self.mac_end() };
        // An answer without a good order changes nothing: what is on runs out by itself.
        let (Some(id), Some(signed), Some(key), Some(m)) = (said["id"].as_str(), said["order"].as_str(), lab.server_key(), lab.membership()) else { return };
        let order = match permit::mac_order(&key, signed, About { laptop: &m.laptop, session: id, now_ms: time_ms }) {
            Ok(o) => o,
            Err(why) => return log(format!("mac order refused: {why:?}")),
        };
        if self.mac.0.lock().unwrap().as_ref().is_some_and(|g| g.session != id || g.fp != order.fingerprint) {
            self.mac_end();
        }
        let mut gate = self.mac.0.lock().unwrap();
        let permit_until = gate.as_ref().and_then(|g| g.permit_until);
        if gate.is_none() {
            log("a Mac session of the lab wants this computer");
        }
        *gate = Some(Grant { session: id.into(), laptop: m.laptop, key, fp: order.fingerprint, server_ms: time_ms, heard: Instant::now(), order_until: order.expires_ms, permit_until });
    }

    /// The session is over, taken away, or this computer left the lab.
    pub(super) fn mac_end(self: &Arc<Self>) {
        let Some(g) = self.mac.0.lock().unwrap().take() else { return };
        log("the lab's Mac session ended");
        self.mac_close(&g.fp);
    }

    /// Closes what a permit opened. A Mac that has also paired keeps its own way in.
    fn mac_close(self: &Arc<Self>, fp: &str) {
        if self.trust.lock().unwrap().contains(fp) {
            return;
        }
        if self.session.lock().unwrap().as_ref().is_some_and(|s| !s.local && s.host_fp == fp) {
            self.end_session(EndReason::HostStopped);
        }
        let _ = self.bus.send(Bus::MacEnded(fp.into()));
    }

    /// Several times a second: a permit or an order that ran out, with or without a word from the server.
    pub(super) fn mac_tick(self: &Arc<Self>) {
        let mut gate = self.mac.0.lock().unwrap();
        let Some(g) = gate.as_mut() else { return };
        let close = g.permit_until.is_some_and(|t| g.lapsed(t)).then(|| {
            g.permit_until = None;
            g.fp.clone()
        });
        if g.permit_until.is_none() && g.lapsed(g.order_until) {
            *gate = None;
        }
        drop(gate);
        if let Some(fp) = close {
            log("the lab's Mac session was not renewed");
            self.mac_close(&fp);
        }
    }
}
