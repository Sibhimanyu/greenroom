//! Pairing: a 6-digit code, a 5-minute window, SPAKE2 keyed by the code, then each side proves it
//! saw the same two certificates. The window is a pure state machine (`PairingWindow`); the crypto
//! helpers below are pure too. The network exchange lives in agent.rs (and client.rs for the host).
//!
//! Why this is safe on a lab LAN: the code is never sent; SPAKE2 lets each side derive the same key
//! only if both typed the same code, and one run gives an attacker exactly one guess. The key then
//! MACs the two TLS certificate fingerprints (channel binding), so a man in the middle, who sees
//! different certificates on each leg, cannot make either confirmation verify.

use anyhow::{anyhow, Result};
use hmac::{Hmac, Mac};
use rand::Rng;
use sha2::Sha256;
use spake2::{Ed25519Group, Identity, Password, Spake2};

pub const CODE_LEN: usize = 6;
pub const WINDOW_MS: u64 = 5 * 60 * 1000;
pub const MAX_FAILURES: u32 = 3;

pub fn generate_code<R: Rng>(rng: &mut R) -> String {
    (0..CODE_LEN).map(|_| char::from(b'0' + rng.gen_range(0..10u8))).collect()
}

pub fn is_code(s: &str) -> bool {
    s.len() == CODE_LEN && s.bytes().all(|b| b.is_ascii_digit())
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Refusal {
    /// No window is open.
    Closed,
    /// There was one; the five minutes ran out.
    Expired,
    /// Another attempt is in progress (attempts run one at a time, so tries cannot be raced).
    Busy,
}

impl Refusal {
    pub fn reason(&self) -> &'static str {
        match self {
            Refusal::Closed => "window_closed",
            Refusal::Expired => "expired",
            Refusal::Busy => "busy",
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Outcome {
    Paired,
    WrongCode { tries_left: u32 },
    /// The third wrong try: the window is shut and the code is void.
    WindowClosed,
}

#[derive(Debug, Clone, PartialEq, Eq)]
enum State {
    Closed,
    Open { code: String, deadline_ms: u64, failures: u32, attempt_active: bool },
}

#[derive(Debug, Clone)]
pub struct PairingWindow {
    state: State,
    expired: bool,
}

impl Default for PairingWindow {
    fn default() -> Self {
        PairingWindow { state: State::Closed, expired: false }
    }
}

impl PairingWindow {
    /// Opens (or reopens, with a fresh code and fresh tries) the window at `now_ms`.
    pub fn open(&mut self, now_ms: u64, code: String) {
        self.expired = false;
        self.state = State::Open { code, deadline_ms: now_ms + WINDOW_MS, failures: 0, attempt_active: false };
    }

    pub fn close(&mut self) {
        self.state = State::Closed;
        self.expired = false;
    }

    fn refresh(&mut self, now_ms: u64) {
        if let State::Open { deadline_ms, .. } = &self.state {
            if now_ms >= *deadline_ms {
                self.state = State::Closed;
                self.expired = true;
            }
        }
    }

    pub fn is_open(&mut self, now_ms: u64) -> bool {
        self.refresh(now_ms);
        matches!(self.state, State::Open { .. })
    }

    pub fn tries_left(&self) -> u32 {
        match &self.state {
            State::Open { failures, .. } => MAX_FAILURES - failures,
            State::Closed => 0,
        }
    }

    pub fn remaining_ms(&mut self, now_ms: u64) -> u64 {
        self.refresh(now_ms);
        match &self.state {
            State::Open { deadline_ms, .. } => deadline_ms - now_ms,
            State::Closed => 0,
        }
    }

    /// A host connected to pair. Returns the code the SPAKE2 run is keyed with.
    pub fn begin_attempt(&mut self, now_ms: u64) -> Result<String, Refusal> {
        self.refresh(now_ms);
        match &mut self.state {
            State::Closed if self.expired => Err(Refusal::Expired),
            State::Closed => Err(Refusal::Closed),
            State::Open { attempt_active: true, .. } => Err(Refusal::Busy),
            State::Open { code, attempt_active, .. } => {
                *attempt_active = true;
                Ok(code.clone())
            }
        }
    }

    /// The attempt ended. `ok` is true only when the host's confirmation verified and it acknowledged
    /// ours. An attempt that was dropped half-way counts as a wrong try.
    pub fn finish_attempt(&mut self, ok: bool) -> Outcome {
        let State::Open { failures, attempt_active, .. } = &mut self.state else {
            return Outcome::WindowClosed;
        };
        *attempt_active = false;
        if ok {
            self.state = State::Closed;
            self.expired = false;
            return Outcome::Paired;
        }
        *failures += 1;
        if *failures >= MAX_FAILURES {
            self.state = State::Closed;
            self.expired = false;
            Outcome::WindowClosed
        } else {
            Outcome::WrongCode { tries_left: MAX_FAILURES - *failures }
        }
    }
}

// ---- the cryptography ----

const ID_HOST: &[u8] = b"greenroom-lab/host";
const ID_AGENT: &[u8] = b"greenroom-lab/agent";

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Role {
    Host,
    Agent,
}

impl Role {
    fn label(self) -> &'static [u8] {
        match self {
            Role::Host => b"greenroom-lab/pair/confirm/host",
            Role::Agent => b"greenroom-lab/pair/confirm/agent",
        }
    }
}

/// An in-progress SPAKE2 run.
pub struct Spake {
    state: Spake2<Ed25519Group>,
    pub outbound: Vec<u8>,
}

impl Spake {
    /// The host is side A, the agent side B.
    pub fn start(role: Role, code: &str) -> Spake {
        let pw = Password::new(code.as_bytes());
        let (a, b) = (Identity::new(ID_HOST), Identity::new(ID_AGENT));
        let (state, outbound) = match role {
            Role::Host => Spake2::<Ed25519Group>::start_a(&pw, &a, &b),
            Role::Agent => Spake2::<Ed25519Group>::start_b(&pw, &a, &b),
        };
        Spake { state, outbound }
    }

    /// The shared key. A wrong code still "succeeds" here with a different key: only the confirmation shows it.
    pub fn finish(self, inbound: &[u8]) -> Result<Vec<u8>> {
        self.state.finish(inbound).map_err(|e| anyhow!("spake2: {e:?}"))
    }
}

/// Everything both sides MAC: who is confirming, the two certificate fingerprints as each side
/// observed them, and both SPAKE2 messages.
pub struct Transcript<'a> {
    pub host_fingerprint: &'a str,
    pub agent_fingerprint: &'a str,
    pub spake_host: &'a [u8],
    pub spake_agent: &'a [u8],
}

pub fn confirm_mac(key: &[u8], role: Role, t: &Transcript) -> String {
    let mut m = <Hmac<Sha256> as Mac>::new_from_slice(key).expect("hmac takes any key length");
    m.update(role.label());
    for part in [t.host_fingerprint.as_bytes(), t.agent_fingerprint.as_bytes(), t.spake_host, t.spake_agent] {
        m.update(&(part.len() as u32).to_be_bytes());
        m.update(part);
    }
    hex::encode(m.finalize().into_bytes())
}

pub fn verify_confirm(key: &[u8], role: Role, t: &Transcript, mac_hex: &str) -> bool {
    use subtle::ConstantTimeEq;
    let expected = confirm_mac(key, role, t);
    expected.as_bytes().ct_eq(mac_hex.as_bytes()).into()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn codes_are_six_digits_with_leading_zeros_allowed() {
        let mut rng = rand::thread_rng();
        for _ in 0..200 {
            assert!(is_code(&generate_code(&mut rng)));
        }
        assert!(is_code("004217"));
        assert!(!is_code("12345") && !is_code("12345a") && !is_code("1234567"));
    }

    #[test]
    fn window_is_five_minutes() {
        let mut w = PairingWindow::default();
        assert_eq!(w.begin_attempt(0), Err(Refusal::Closed));
        w.open(1_000, "123456".into());
        assert!(w.is_open(1_000 + WINDOW_MS - 1));
        assert_eq!(w.remaining_ms(1_000 + 10), WINDOW_MS - 10);
        assert!(!w.is_open(1_000 + WINDOW_MS));
        assert_eq!(w.begin_attempt(1_000 + WINDOW_MS + 5), Err(Refusal::Expired));
    }

    #[test]
    fn three_wrong_tries_close_the_window() {
        let mut w = PairingWindow::default();
        w.open(0, "123456".into());
        assert_eq!(w.begin_attempt(1).unwrap(), "123456");
        assert_eq!(w.finish_attempt(false), Outcome::WrongCode { tries_left: 2 });
        w.begin_attempt(2).unwrap();
        assert_eq!(w.finish_attempt(false), Outcome::WrongCode { tries_left: 1 });
        w.begin_attempt(3).unwrap();
        assert_eq!(w.finish_attempt(false), Outcome::WindowClosed);
        assert_eq!(w.begin_attempt(4), Err(Refusal::Closed));
        assert!(!w.is_open(4));
    }

    #[test]
    fn attempts_cannot_overlap() {
        let mut w = PairingWindow::default();
        w.open(0, "000000".into());
        w.begin_attempt(1).unwrap();
        assert_eq!(w.begin_attempt(2), Err(Refusal::Busy));
        w.finish_attempt(false);
        assert!(w.begin_attempt(3).is_ok());
    }

    #[test]
    fn success_closes_the_window_and_reopening_resets_tries() {
        let mut w = PairingWindow::default();
        w.open(0, "111111".into());
        w.begin_attempt(1).unwrap();
        w.finish_attempt(false);
        w.begin_attempt(2).unwrap();
        assert_eq!(w.finish_attempt(true), Outcome::Paired);
        assert!(!w.is_open(3));
        w.open(10, "222222".into());
        assert_eq!(w.tries_left(), MAX_FAILURES);
        assert_eq!(w.begin_attempt(11).unwrap(), "222222");
    }

    fn run(host_code: &str, agent_code: &str, host_sees_fp: &str, agent_sees_fp: &str) -> (bool, bool) {
        let h = Spake::start(Role::Host, host_code);
        let a = Spake::start(Role::Agent, agent_code);
        let (mh, ma) = (h.outbound.clone(), a.outbound.clone());
        let kh = h.finish(&ma).unwrap();
        let ka = a.finish(&mh).unwrap();
        let th = Transcript { host_fingerprint: "hostfp", agent_fingerprint: host_sees_fp, spake_host: &mh, spake_agent: &ma };
        let ta = Transcript { host_fingerprint: "hostfp", agent_fingerprint: agent_sees_fp, spake_host: &mh, spake_agent: &ma };
        let host_mac = confirm_mac(&kh, Role::Host, &th);
        let host_ok = verify_confirm(&ka, Role::Host, &ta, &host_mac);
        let agent_mac = confirm_mac(&ka, Role::Agent, &ta);
        let agent_ok = verify_confirm(&kh, Role::Agent, &th, &agent_mac);
        (host_ok, agent_ok)
    }

    #[test]
    fn same_code_and_same_certificates_confirm_both_ways() {
        assert_eq!(run("424242", "424242", "agentfp", "agentfp"), (true, true));
    }

    #[test]
    fn wrong_code_confirms_neither_way() {
        assert_eq!(run("424242", "424243", "agentfp", "agentfp"), (false, false));
    }

    #[test]
    fn a_man_in_the_middle_with_the_code_but_other_certificates_is_caught() {
        // Right code, but the agent saw a different host certificate / the host a different agent one.
        assert_eq!(run("424242", "424242", "agentfp", "mitm-fp"), (false, false));
    }

    #[test]
    fn host_and_agent_macs_are_not_interchangeable() {
        let h = Spake::start(Role::Host, "1");
        let a = Spake::start(Role::Agent, "1");
        let (mh, ma) = (h.outbound.clone(), a.outbound.clone());
        let k = h.finish(&ma).unwrap();
        let t = Transcript { host_fingerprint: "h", agent_fingerprint: "a", spake_host: &mh, spake_agent: &ma };
        let host_mac = confirm_mac(&k, Role::Host, &t);
        assert!(!verify_confirm(&k, Role::Agent, &t, &host_mac));
    }
}
