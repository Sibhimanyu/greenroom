//! The WebRTC connections of one laptop: str0m, which does no I/O. The caller owns the one UDP
//! socket, hands in datagrams and the time, and sends what [`Engine::drain`] returns.
//!
//! The laptop is ICE-lite: it only answers checks, so it never sends to an address a page named.

use super::rules::Channel;
use super::{rate, MAX_PEERS, MAX_PEERS_PER_PERSON};
use std::collections::HashMap;
use std::net::SocketAddr;
use std::sync::Arc;
use std::time::{Duration, Instant};
use str0m::bwe::{Bitrate, BweKind};
use str0m::change::SdpOffer;
use str0m::channel::ChannelId;
use str0m::crypto::{CryptoProvider, Fingerprint};
use str0m::format::Codec;
use str0m::media::{Frequency, MediaTime, Mid, Pt};
use str0m::net::{Protocol, Receive};
use str0m::{Candidate, Event, IceConnectionState, Input, Output, Rtc};

/// A connection that never came up is dropped after this.
const HALF_OPEN: Duration = Duration::from_secs(20);
/// A connection that stays disconnected, or silent, this long is closed.
const LOST: Duration = Duration::from_secs(5);
const SILENT: Duration = Duration::from_secs(15);
/// What is queued for a browser (a `bye`) gets this long to leave before the connection closes.
const LINGER: Duration = Duration::from_millis(300);

/// The media lines, in the order the page makes them (`PROTOCOL-live.md` section 2).
const SCREEN: &str = "0";
const CAMERA: &str = "1";
const SOUND: &str = "2";
const TALK: &str = "3";

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Refused {
    Full,
    /// An offer the stack cannot take.
    Offer,
}

#[derive(Debug, Clone, PartialEq)]
pub enum Happened {
    /// The `keys` channel is open: say `ready`.
    Opened(u64),
    Message(u64, Channel, Vec<u8>),
    /// A packet of the page's microphone.
    Talk(u64, Vec<u8>, u64),
    /// A browser needs a key frame (`true`: the screen).
    Keyframe(bool),
    /// The path went quiet: let go of anything held, the connection may come back.
    Unsteady(u64),
    /// The connection is over.
    Closed(u64),
}

struct Peer {
    id: u64,
    person: String,
    conn: String,
    rtc: Rtc,
    created: Instant,
    heard: Instant,
    connected: bool,
    disconnected_since: Option<Instant>,
    channels: HashMap<ChannelId, Channel>,
    keys: Option<ChannelId>,
    timeout: Instant,
    closing: Option<Instant>,
    closed: bool,
    estimate: Option<u64>,
    /// Screen, camera, sound: what the page asked to be sent.
    wants: [bool; 3],
    /// Screen and camera start at a key frame.
    needs_key: [bool; 2],
}

pub struct Engine {
    provider: Arc<CryptoProvider>,
    peers: Vec<Peer>,
    next_id: u64,
    out: Vec<(SocketAddr, Vec<u8>)>,
    happened: Vec<Happened>,
}

fn provider() -> CryptoProvider {
    #[cfg(target_os = "macos")]
    return str0m_apple_crypto::default_provider();
    #[cfg(windows)]
    return str0m_wincrypto::default_provider();
}

/// The H.264 High profile in packetization mode 1, as our encoders make it; else any of the codec.
fn payload_type(rtc: &mut Rtc, mid: Mid, codec: Codec) -> Option<Pt> {
    let writer = rtc.writer(mid)?;
    let all: Vec<_> = writer.payload_params().filter(|p| p.spec().codec == codec).cloned().collect();
    all.iter()
        .find(|p| p.spec().format.profile_level_id.is_some_and(|l| l >> 16 == 0x64) && p.spec().format.packetization_mode == Some(1))
        .or_else(|| all.first())
        .map(|p| p.pt())
}

impl Engine {
    pub fn new() -> Engine {
        Engine { provider: Arc::new(provider()), peers: Vec::new(), next_id: 1, out: Vec::new(), happened: Vec::new() }
    }

    pub fn is_empty(&self) -> bool {
        self.peers.is_empty()
    }

    pub fn has_conn(&self, person: &str, conn: &str) -> bool {
        self.peers.iter().any(|p| p.person == person && p.conn == conn)
    }

    /// Accepts a browser's offer. `fingerprint` is the permit's: DTLS holds the browser to it.
    /// `addrs` are this machine's own addresses on the live port.
    pub fn offer(&mut self, now: Instant, person: &str, conn: &str, sdp: &str, fingerprint: [u8; 32], addrs: &[SocketAddr]) -> Result<(u64, String), Refused> {
        let open = self.peers.iter().filter(|p| p.closing.is_none());
        if open.clone().count() >= MAX_PEERS || open.filter(|p| p.person == person).count() >= MAX_PEERS_PER_PERSON {
            return Err(Refused::Full);
        }
        let offer = SdpOffer::from_sdp_string(sdp).map_err(|_| Refused::Offer)?;
        let mut rtc = Rtc::builder()
            .set_crypto_provider(self.provider.clone())
            .clear_codecs()
            .enable_h264(true)
            .enable_opus(true, false)
            .set_ice_lite(true)
            .enable_bwe(Some(Bitrate::mbps(3)))
            .build(now);
        for &addr in addrs {
            let candidate = Candidate::host(addr, "udp").map_err(|_| Refused::Offer)?;
            rtc.add_local_candidate(candidate);
        }
        let answer = rtc.sdp_api().accept_offer(offer).map_err(|_| Refused::Offer)?;
        // DTLS now expects the certificate the permit names, not merely the one the SDP claims.
        rtc.direct_api().set_remote_fingerprint(Fingerprint { hash_func: "sha-256".into(), bytes: fingerprint.to_vec() });
        let id = self.next_id;
        self.next_id += 1;
        self.peers.push(Peer {
            id,
            person: person.to_string(),
            conn: conn.to_string(),
            rtc,
            created: now,
            heard: now,
            connected: false,
            disconnected_since: None,
            channels: HashMap::new(),
            keys: None,
            timeout: now,
            closing: None,
            closed: false,
            estimate: None,
            wants: [true; 3],
            needs_key: [true; 2],
        });
        let at = self.peers.len() - 1;
        self.pump(at, now);
        Ok((id, answer.to_sdp_string()))
    }

    /// Runs one peer's state machine until it only wants to wait.
    fn pump(&mut self, at: usize, now: Instant) {
        let peer = &mut self.peers[at];
        loop {
            match peer.rtc.poll_output() {
                Ok(Output::Timeout(t)) => {
                    peer.timeout = t;
                    return;
                }
                Ok(Output::Transmit(t)) => self.out.push((t.destination, t.contents.to_vec())),
                Ok(Output::Event(event)) => match event {
                    Event::Connected => {
                        peer.connected = true;
                        self.happened.extend([Happened::Keyframe(true), Happened::Keyframe(false)]);
                    }
                    Event::IceConnectionStateChange(IceConnectionState::Disconnected) => {
                        peer.disconnected_since.get_or_insert(now);
                        self.happened.push(Happened::Unsteady(peer.id));
                    }
                    Event::IceConnectionStateChange(_) => peer.disconnected_since = None,
                    Event::ChannelOpen(id, label) => {
                        let channel = match label.as_str() {
                            "keys" => Channel::Keys,
                            "pointer" => Channel::Pointer,
                            _ => continue,
                        };
                        peer.channels.insert(id, channel);
                        if channel == Channel::Keys {
                            peer.keys = Some(id);
                            self.happened.push(Happened::Opened(peer.id));
                        }
                    }
                    Event::ChannelData(d) => {
                        if let Some(&channel) = peer.channels.get(&d.id) {
                            self.happened.push(Happened::Message(peer.id, channel, d.data.to_vec()));
                        }
                    }
                    // Either channel closing ends the connection: input must not outlive it.
                    Event::ChannelClose(id) if peer.channels.contains_key(&id) => peer.closing = Some(now),
                    Event::MediaData(d) if d.mid == Mid::from(TALK) => {
                        let us = (u128::from(d.time.numer()) * 1_000_000 / u128::from(d.time.denom().max(1))) as u64;
                        self.happened.push(Happened::Talk(peer.id, d.data.to_vec(), us));
                    }
                    Event::KeyframeRequest(r) => self.happened.push(Happened::Keyframe(r.mid == Mid::from(SCREEN))),
                    Event::EgressBitrateEstimate(kind) => {
                        let bitrate = match kind {
                            BweKind::Twcc { estimate, .. } => Some(estimate),
                            _ => None,
                        };
                        if let Some(b) = bitrate {
                            peer.estimate = Some(b.as_u64());
                        }
                    }
                    Event::Closed => peer.closed = true,
                    _ => {}
                },
                Err(_) => {
                    peer.closed = true;
                    peer.rtc.disconnect();
                    peer.timeout = now + Duration::from_millis(100);
                    return;
                }
            }
        }
    }

    pub fn datagram(&mut self, now: Instant, source: SocketAddr, destination: SocketAddr, data: &[u8]) {
        let Ok(contents) = data.try_into() else { return };
        let input = Input::Receive(now, Receive { proto: Protocol::Udp, source, destination, contents });
        let Some(at) = self.peers.iter().position(|p| !p.closed && p.rtc.accepts(&input)) else { return };
        self.peers[at].heard = now;
        if self.peers[at].rtc.handle_input(input).is_err() {
            self.peers[at].closed = true;
        }
        self.pump(at, now);
    }

    /// Timers, and the connections that are over. Call at [`Engine::next`], or sooner.
    pub fn tick(&mut self, now: Instant) {
        for at in 0..self.peers.len() {
            let p = &mut self.peers[at];
            let over = (!p.connected && now.duration_since(p.created) >= HALF_OPEN)
                || p.disconnected_since.is_some_and(|t| now.duration_since(t) >= LOST)
                || (p.connected && now.duration_since(p.heard) >= SILENT);
            if over && p.closing.is_none() {
                p.closing = Some(now);
            }
            if p.closing.is_some_and(|t| now >= t + LINGER) && !p.closed {
                let _ = p.rtc.close();
                p.closed = true;
                self.pump(at, now);
                self.peers[at].rtc.disconnect();
            } else if !p.closed && p.timeout <= now {
                if p.rtc.handle_input(Input::Timeout(now)).is_err() {
                    p.closed = true;
                }
                self.pump(at, now);
            }
        }
        let happened = &mut self.happened;
        self.peers.retain(|p| {
            if p.closed {
                happened.push(Happened::Closed(p.id));
            }
            !p.closed
        });
    }

    pub fn next(&self, now: Instant) -> Instant {
        self.peers.iter().map(|p| p.closing.map_or(p.timeout, |t| p.timeout.min(t + LINGER))).min().unwrap_or(now + Duration::from_secs(1))
    }

    /// Datagrams to send, and what happened, since the last call.
    pub fn drain(&mut self) -> (Vec<(SocketAddr, Vec<u8>)>, Vec<Happened>) {
        (std::mem::take(&mut self.out), std::mem::take(&mut self.happened))
    }

    /// One message on `keys`. False when the channel is not open.
    pub fn send(&mut self, now: Instant, id: u64, text: &str) -> bool {
        let Some(at) = self.peers.iter().position(|p| p.id == id && !p.closed) else { return false };
        let p = &mut self.peers[at];
        let Some(channel) = p.keys else { return false };
        let sent = p.rtc.channel(channel).is_some_and(|mut c| c.write(false, text.as_bytes()).unwrap_or(false));
        self.pump(at, now);
        sent
    }

    /// Closes after what is queued (a `bye`) has had a moment to leave.
    pub fn close(&mut self, now: Instant, id: u64) {
        if let Some(p) = self.peers.iter_mut().find(|p| p.id == id) {
            p.closing.get_or_insert(now);
        }
    }

    /// The page's `streams`. A picture turned on again starts at a new key frame.
    pub fn wants(&mut self, id: u64, screen: bool, camera: bool, sound: bool) {
        let Some(p) = self.peers.iter_mut().find(|p| p.id == id) else { return };
        for (line, on) in [screen, camera].into_iter().enumerate() {
            if on && !p.wants[line] {
                p.needs_key[line] = true;
                self.happened.push(Happened::Keyframe(line == 0));
            }
        }
        p.wants = [screen, camera, sound];
    }

    /// Whether anyone is taking this line.
    pub fn watching(&self, line: usize) -> bool {
        self.peers.iter().any(|p| p.connected && p.closing.is_none() && p.wants[line])
    }

    #[allow(clippy::too_many_arguments)]
    fn write(&mut self, now: Instant, line: usize, mid: &str, codec: Codec, time: MediaTime, data: &[u8], key: bool) {
        for at in 0..self.peers.len() {
            let p = &mut self.peers[at];
            if !p.connected || p.closing.is_some() || p.closed || !p.wants[line] {
                continue;
            }
            if line < 2 && p.needs_key[line] {
                if !key {
                    continue;
                }
                p.needs_key[line] = false;
            }
            let mid = Mid::from(mid);
            let Some(pt) = payload_type(&mut p.rtc, mid, codec) else { continue };
            if let Some(writer) = p.rtc.writer(mid) {
                if writer.write(pt, now, time, data.to_vec()).is_err() {
                    p.closing = Some(now);
                }
            }
            self.pump(at, now);
        }
    }

    /// An Annex B picture for the screen (`true`) or camera line.
    pub fn video(&mut self, now: Instant, screen: bool, data: &[u8], key: bool, time_us: u64) {
        let time = MediaTime::new(time_us / 100 * 9 + (time_us % 100) * 9 / 100, Frequency::NINETY_KHZ);
        let (line, mid) = if screen { (0, SCREEN) } else { (1, CAMERA) };
        self.write(now, line, mid, Codec::H264, time, data, key);
    }

    /// An Opus packet of the tester's microphone.
    pub fn sound(&mut self, now: Instant, data: &[u8], time_us: u64) {
        let time = MediaTime::new(time_us / 1000 * 48 + (time_us % 1000) * 48 / 1000, Frequency::FORTY_EIGHT_KHZ);
        self.write(now, 2, SOUND, Codec::Opus, time, data, false);
    }

    /// The lowest estimate among the healthy connections.
    pub fn estimate(&self) -> Option<u64> {
        self.peers
            .iter()
            .filter(|p| p.connected && p.closing.is_none() && p.disconnected_since.is_none() && p.wants[0])
            .filter_map(|p| p.estimate)
            .filter(|&e| e >= rate::HEALTHY_MIN)
            .min()
    }

    /// Tells each estimator what is being sent and what would be, so it probes no further than that.
    pub fn rates(&mut self, now: Instant, sending: u32, desired: u32) {
        for at in 0..self.peers.len() {
            if self.peers[at].connected && !self.peers[at].closed {
                self.peers[at].rtc.bwe().set_bitrate(Bitrate::from(u64::from(sending)), Bitrate::from(u64::from(desired)));
                self.pump(at, now);
            }
        }
    }
}

impl Default for Engine {
    fn default() -> Self {
        Engine::new()
    }
}
