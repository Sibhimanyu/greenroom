//! A reference host: the other end of the protocol, written in Rust so the contract is executable.
//! Tests use it to pair with and talk to the agent; the Swift host implements the same steps
//! against PROTOCOL.md. It is also handy for poking a real agent from a terminal.

use std::net::SocketAddr;
use std::sync::Arc;
use std::time::Duration;

use anyhow::{anyhow, Result};
use base64::Engine;
use rustls::pki_types::ServerName;
use tokio::net::TcpStream;

use crate::clock::{OffsetEstimator, PingTracker};
use crate::framing::{read_frame, write_frame, Frame};
use crate::identity::Identity;
use crate::pairing::{self, Role, Spake, Transcript};
use crate::protocol::{Message, StreamKind, PROTOCOL_VERSION};
use crate::transport::{self, Authoriser};
use crate::trust::TrustedPeer;

/// What a host is: an identity plus the opaque id and name it announces.
#[derive(Clone)]
pub struct HostIdentity {
    pub identity: Identity,
    pub host_id: String,
    pub host_name: String,
}

/// One TLS connection to the agent.
pub struct Connection {
    stream: tokio_rustls::client::TlsStream<TcpStream>,
    /// The agent's certificate fingerprint as presented in the handshake.
    pub agent_fingerprint: String,
}

const STEP: Duration = Duration::from_secs(10);

impl Connection {
    /// Connects with mutual TLS 1.3. `pinned` is the agent fingerprint to require; `None` accepts any
    /// (only for pairing, where the SPAKE2 exchange then vouches for the certificate).
    pub async fn connect(addr: SocketAddr, host: &HostIdentity, pinned: Option<&str>, stream: StreamKind, session_id: Option<&str>) -> Result<Connection> {
        Self::connect_with(addr, host, pinned, stream, session_id, None).await
    }

    /// `connect`, with a lab's `mac` permit in `open` (a host that never paired).
    pub async fn connect_with(addr: SocketAddr, host: &HostIdentity, pinned: Option<&str>, stream: StreamKind, session_id: Option<&str>, permit: Option<&str>) -> Result<Connection> {
        let pin = pinned.map(str::to_string);
        let auth: Authoriser = Arc::new(move |fp| pin.as_deref().map(|p| p == fp).unwrap_or(true));
        let cfg = transport::client_config(&host.identity, auth)?;
        let tcp = TcpStream::connect(addr).await?;
        tcp.set_nodelay(true).ok();
        let name = ServerName::try_from(transport::SERVER_NAME).unwrap();
        let tls = tokio::time::timeout(STEP, tokio_rustls::TlsConnector::from(cfg).connect(name, tcp)).await??;
        let agent_fingerprint = transport::peer_fingerprint(tls.get_ref().1).ok_or_else(|| anyhow!("agent presented no certificate"))?;
        let mut c = Connection { stream: tls, agent_fingerprint };
        c.send(&Message::Open { v: PROTOCOL_VERSION, stream, host_id: host.host_id.clone(), host_name: host.host_name.clone(), session_id: session_id.map(str::to_string), permit: permit.map(str::to_string) }).await?;
        Ok(c)
    }

    pub async fn send(&mut self, m: &Message) -> Result<()> {
        write_frame(&mut self.stream, &Frame::Text(m.to_json())).await?;
        Ok(())
    }

    pub async fn send_frame(&mut self, f: &Frame) -> Result<()> {
        write_frame(&mut self.stream, f).await?;
        Ok(())
    }

    pub async fn recv_frame(&mut self) -> Result<Option<Frame>> {
        Ok(tokio::time::timeout(STEP, read_frame(&mut self.stream)).await??)
    }

    /// The next text message, parsed. None when the agent closed the connection.
    pub async fn recv(&mut self) -> Result<Option<Message>> {
        match self.recv_frame().await? {
            Some(Frame::Text(t)) => Ok(Some(Message::from_json(&t)?)),
            Some(Frame::Binary(_)) => Err(anyhow!("unexpected binary message")),
            None => Ok(None),
        }
    }

    /// Reads until a message matching `pick` arrives, skipping others (status, device events).
    pub async fn recv_until<T>(&mut self, mut pick: impl FnMut(&Message) -> Option<T>) -> Result<T> {
        loop {
            match self.recv().await? {
                Some(m) => {
                    if let Some(v) = pick(&m) {
                        return Ok(v);
                    }
                }
                None => return Err(anyhow!("connection closed")),
            }
        }
    }

    /// Runs `n` clock pings and returns the estimator, as the host does after `hello` and then every few seconds.
    pub async fn sync_clock(&mut self, n: usize, host_clock: &crate::clock::MonotonicClock) -> Result<OffsetEstimator> {
        let mut est = OffsetEstimator::new(16);
        let mut tracker = PingTracker::default();
        for _ in 0..n {
            let (id, t1) = tracker.next_ping(host_clock.now_us());
            self.send(&Message::ClockPing { id, t1 }).await?;
            let (pid, t2, t3) = self.recv_until(|m| if let Message::ClockPong { id, t2, t3, .. } = m { Some((*id, *t2, *t3)) } else { None }).await?;
            let t4 = host_clock.now_us();
            if let Some(s) = tracker.on_pong(pid, t2, t3, t4) {
                est.add(s);
            }
        }
        Ok(est)
    }
}

#[derive(Debug)]
pub enum PairError {
    /// The agent said no: `wrong_code`, `window_closed`, `expired`, `busy`.
    Refused { reason: String, tries_left: u32 },
    Other(anyhow::Error),
}

impl From<anyhow::Error> for PairError {
    fn from(e: anyhow::Error) -> Self {
        PairError::Other(e)
    }
}

impl std::fmt::Display for PairError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            PairError::Refused { reason, tries_left } => write!(f, "refused: {reason} ({tries_left} tries left)"),
            PairError::Other(e) => write!(f, "{e}"),
        }
    }
}

/// Asks the agent to show a pairing code on its own screen (`pair.request`). Ok(expires_in_s) when the code is up; the
/// code itself is never sent here. Errors: `PairError::Refused` with `no_display`, `busy` or `rate_limited`.
pub async fn request_pairing(addr: SocketAddr, host: &HostIdentity) -> Result<u64, PairError> {
    let mut c = Connection::connect(addr, host, None, StreamKind::Pair, None).await?;
    c.send(&Message::PairRequest { host_name: host.host_name.clone(), host_fingerprint: host.identity.fingerprint.clone() }).await?;
    match c.recv().await? {
        Some(Message::PairWaiting { expires_in_s }) => Ok(expires_in_s),
        Some(Message::PairFailed { reason, tries_left }) => Err(PairError::Refused { reason, tries_left }),
        other => Err(PairError::Other(anyhow!("expected pair.waiting, got {other:?}"))),
    }
}

/// Withdraws a request: the agent closes the window and takes the code off its screen.
pub async fn cancel_pairing(addr: SocketAddr, host: &HostIdentity) -> Result<(), PairError> {
    let mut c = Connection::connect(addr, host, None, StreamKind::Pair, None).await?;
    c.send(&Message::PairCancel {}).await?;
    let _ = c.recv_frame().await; // the agent closes when it is done
    Ok(())
}

/// The host's side of pairing. On success returns the agent to store (its certificate fingerprint pinned from now on).
pub async fn pair(addr: SocketAddr, host: &HostIdentity, code: &str) -> Result<TrustedPeer, PairError> {
    let b64 = base64::engine::general_purpose::STANDARD;
    let mut c = Connection::connect(addr, host, None, StreamKind::Pair, None).await?;
    let spake = Spake::start(Role::Host, code);
    let host_spake = spake.outbound.clone();
    c.send(&Message::PairSpake { spake: b64.encode(&host_spake), fingerprint: host.identity.fingerprint.clone(), device_id: None, name: None }).await?;
    let (agent_spake_b64, claimed, device_id, name) = match c.recv().await? {
        Some(Message::PairSpake { spake, fingerprint, device_id, name }) => (spake, fingerprint, device_id.unwrap_or_default(), name.unwrap_or_default()),
        Some(Message::PairFailed { reason, tries_left }) => return Err(PairError::Refused { reason, tries_left }),
        other => return Err(PairError::Other(anyhow!("expected pair.spake, got {other:?}"))),
    };
    if claimed != c.agent_fingerprint {
        return Err(PairError::Other(anyhow!("the agent claimed a different certificate than it presented")));
    }
    let agent_spake = b64.decode(agent_spake_b64).map_err(|e| PairError::Other(e.into()))?;
    let key = spake.finish(&agent_spake)?;
    let agent_fp = c.agent_fingerprint.clone();
    let t = Transcript { host_fingerprint: &host.identity.fingerprint, agent_fingerprint: &agent_fp, spake_host: &host_spake, spake_agent: &agent_spake };
    c.send(&Message::PairConfirm { mac: pairing::confirm_mac(&key, Role::Host, &t) }).await?;
    match c.recv().await? {
        Some(Message::PairConfirm { mac }) => {
            if !pairing::verify_confirm(&key, Role::Agent, &t, &mac) {
                return Err(PairError::Other(anyhow!("the agent's confirmation did not verify")));
            }
        }
        Some(Message::PairFailed { reason, tries_left }) => return Err(PairError::Refused { reason, tries_left }),
        other => return Err(PairError::Other(anyhow!("expected pair.confirm, got {other:?}"))),
    }
    c.send(&Message::PairDone {}).await?;
    match c.recv().await? {
        Some(Message::PairPaired { .. }) => {}
        Some(Message::PairFailed { reason, tries_left }) => return Err(PairError::Refused { reason, tries_left }),
        other => return Err(PairError::Other(anyhow!("expected pair.paired, got {other:?}"))),
    }
    Ok(TrustedPeer {
        fingerprint: c.agent_fingerprint.clone(),
        id: device_id,
        name,
        paired_at: std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0),
    })
}
