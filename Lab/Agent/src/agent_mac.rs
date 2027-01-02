//! A Lab Mac app in a lab's session (`PROTOCOL.md` 18, CR39 step 2; a child of `agent.rs`). It is a member like a
//! browser: the live loop (`agent_live.rs`) holds it with the others and obeys it by the same rules (`live/rules.rs`).
//! Here is only its way in: the door (what the session is, as the server last said), the permit it shows, and its
//! connections. Nothing is written to the trust store, and nothing here logs a permit or a fingerprint.

use std::collections::HashMap;

use super::*;
use crate::live::permit::{self, About, Permit, ServerKey, ALLOWANCE_MS};
use crate::live::rules;

/// Connections that have not said who they are yet; more are dropped at once.
pub(super) const MAX_STRANGERS: usize = 32;
/// Of those, from one address: a host opens six connections at once.
const MAX_FROM_ONE: usize = 12;

/// The unknown connections of each address.
#[derive(Default)]
pub(super) struct PerAddress(Mutex<HashMap<std::net::IpAddr, usize>>);

/// One of them, until it is dropped.
pub(super) struct Stranger(Arc<PerAddress>, std::net::IpAddr);

impl PerAddress {
    pub(super) fn take(self: &Arc<Self>, from: std::net::IpAddr) -> Option<Stranger> {
        let mut all = self.0.lock().unwrap();
        let n = all.entry(from).or_insert(0);
        if *n >= MAX_FROM_ONE {
            return None;
        }
        *n += 1;
        Some(Stranger(self.clone(), from))
    }
}

impl Drop for Stranger {
    fn drop(&mut self) {
        let mut all = (self.0).0.lock().unwrap();
        if let Some(n) = all.get_mut(&self.1) {
            *n -= 1;
            if *n == 0 {
                all.remove(&self.1);
            }
        }
    }
}
/// A member's connection numbers, apart from the browsers'.
const MEMBER: u64 = 1 << 63;

/// The session a Mac's permit is checked against.
pub(super) struct Open {
    pub session: String,
    pub laptop: String,
    pub key: ServerKey,
    /// (person, role), as the server last said.
    pub crew: Vec<(String, String)>,
    /// The server's clock at the last answer, and when that was.
    pub server_ms: u64,
    pub heard: Instant,
    /// The end of the newest good order.
    pub ordered_until: u64,
    /// Nothing else has the laptop.
    pub free: bool,
}

#[derive(Default)]
pub(super) struct Door {
    open: Mutex<Option<Open>>,
    /// Certificate of each Mac with a control connection, and which one.
    members: Mutex<HashMap<String, u64>>,
}

/// What a member's connections tell the live loop.
pub(super) enum MemberSays {
    Join { id: u64, fp: String, permit: Permit, tx: mpsc::UnboundedSender<ToMember> },
    /// One of the messages a page sends.
    Said(u64, Vec<u8>),
    /// An Opus block and its time.
    Talk(u64, Vec<u8>, u64),
    Gone(u64),
}

/// What the live loop says back.
pub(super) enum ToMember {
    Text(String),
    /// Close the connection: this Mac is not let in any more.
    Close,
}

fn not_paired() -> Message {
    Message::error("not_paired", "this host is not paired with this device", true)
}

impl Shared {
    /// The live loop's word on the session, each poll; `None` when there is none.
    pub(super) fn door_set(&self, open: Option<Open>) {
        *self.door.open.lock().unwrap() = open;
    }

    /// Whether the permit `signed`, shown on the certificate `fp`, lets its holder in now.
    pub(super) fn door_admits(&self, fp: &str, signed: &str) -> Result<Permit, Message> {
        let open = self.door.open.lock().unwrap();
        let Some(o) = open.as_ref() else { return Err(not_paired()) };
        let now_ms = o.server_ms + o.heard.elapsed().as_millis() as u64;
        let permit = permit::mac_permit(&o.key, signed, About { laptop: &o.laptop, session: &o.session, now_ms }, fp).and_then(|p| permit::fits(&p, &p.person, o.crew.iter().map(|(a, b)| (a.as_str(), b.as_str()))).map(|()| p));
        let permit = permit.map_err(|why| {
            log(format!("mac permit refused: {why:?}"));
            not_paired()
        })?;
        if now_ms > o.ordered_until.saturating_add(ALLOWANCE_MS) {
            return Err(not_paired());
        }
        if !o.free {
            return Err(Message::error("busy", "something else has this device", true));
        }
        Ok(permit)
    }

    /// The lab's session, when `fp` is in it (its control connection is open).
    pub(super) fn door_session(&self, fp: &str) -> Option<String> {
        if !self.door.members.lock().unwrap().contains_key(fp) {
            return None;
        }
        self.door.open.lock().unwrap().as_ref().map(|o| o.session.clone())
    }

    /// A member's Opus block: the live loop plays it if it is their turn.
    pub(super) fn member_talk(&self, fp: &str, opus: Vec<u8>, time_us: u64) {
        let Some(id) = self.door.members.lock().unwrap().get(fp).copied() else { return };
        let _ = self.live_says.send(LiveSays::Member(MemberSays::Talk(id, opus, time_us)));
    }
}

/// A member's control connection: the page's messages both ways, one JSON object a frame.
pub(super) async fn handle_member(shared: Arc<Shared>, stream: Tls, fp: String, permit: Permit) -> Result<()> {
    let id = MEMBER | shared.next_conn.fetch_add(1, Ordering::Relaxed);
    let (tx, mut out) = mpsc::unbounded_channel();
    let (mut rd, mut wr) = tokio::io::split(stream);
    let hello = Message::Hello {
        v: PROTOCOL_VERSION,
        device_id: shared.device_id(),
        name: shared.device_name(),
        os: std::env::consts::OS.into(),
        agent_version: env!("CARGO_PKG_VERSION").into(),
        helper_connected: shared.helper_connected(),
        session_id: shared.door.open.lock().unwrap().as_ref().map(|o| o.session.clone()),
        clock_us: shared.clock.now_us(),
        permissions: shared.permissions(),
        capabilities: Vec::new(),
    };
    send_msg(&mut wr, &hello).await?;
    shared.door.members.lock().unwrap().insert(fp.clone(), id);
    let _ = shared.live_says.send(LiveSays::Member(MemberSays::Join { id, fp: fp.clone(), permit, tx }));

    // The reader runs on its own so the select below only waits on cancel-safe channels.
    let (in_tx, mut in_rx) = mpsc::unbounded_channel::<Option<(Frame, u64)>>();
    let clock = shared.clock;
    let reader = tokio::spawn(async move {
        while let Ok(Some(f)) = read_frame(&mut rd).await {
            if in_tx.send(Some((f, clock.now_us()))).is_err() {
                return;
            }
        }
        let _ = in_tx.send(None);
    });
    let mut bus = shared.bus.subscribe();
    let mut heard = shared.now_ms();
    let mut watchdog = tokio::time::interval(Duration::from_millis(250));
    let result: Result<()> = loop {
        let sent = tokio::select! {
            _ = watchdog.tick() => {
                if link_silent(shared.now_ms(), heard, shared.cfg.link_silence_limit) {
                    send_msg(&mut wr, &Message::error("silent", "no message from the host; treating the link as lost", true)).await.ok();
                    break Ok(());
                }
                Ok(())
            }
            b = bus.recv() => match b {
                Ok(Bus::Shutdown) => break Ok(()),
                _ => Ok(()),
            },
            m = out.recv() => match m {
                Some(ToMember::Text(t)) => write_within(&mut wr, &Frame::Text(t)).await,
                Some(ToMember::Close) | None => {
                    send_msg(&mut wr, &Message::error("access_ended", "the lab no longer lets this Mac in", true)).await.ok();
                    break Ok(());
                }
            },
            f = in_rx.recv() => {
                let Some(Some((frame, t2))) = f else { break Ok(()) };
                heard = shared.now_ms();
                let Frame::Text(text) = frame else { continue };
                let value: serde_json::Value = serde_json::from_str(&text).unwrap_or_default();
                if value["type"].as_str().is_some_and(rules::said) {
                    let _ = shared.live_says.send(LiveSays::Member(MemberSays::Said(id, text.into_bytes())));
                    Ok(())
                } else {
                    match Message::from_json(&text) {
                        Ok(Message::ClockPing { id, t1 }) => send_msg(&mut wr, &Message::ClockPong { id, t1, t2, t3: shared.clock.now_us() }).await,
                        Ok(Message::ClockPong { .. }) => Ok(()),
                        // Control, talk and recording are the server's word in a lab's session.
                        Ok(_) => send_msg(&mut wr, &Message::error("not_allowed", "a lab session cannot do that", false)).await,
                        Err(_) => Ok(()),
                    }
                }
            }
        };
        if let Err(e) = sent {
            break Err(e.into());
        }
    };
    reader.abort();
    let current = {
        let mut members = shared.door.members.lock().unwrap();
        let current = members.get(&fp) == Some(&id);
        if current {
            members.remove(&fp);
        }
        current
    };
    // Its pictures and its voice go with it; a Mac that has paired keeps its own way in.
    if current {
        let _ = shared.bus.send(Bus::MacEnded(fp));
    }
    let _ = shared.live_says.send(LiveSays::Member(MemberSays::Gone(id)));
    result
}
