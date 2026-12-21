//! C ABI over the pairing exchange in `labagent::pairing`, so the Swift host (which cannot do SPAKE2 on
//! Ed25519 with CryptoKit) runs the very same code the agent runs. Header: `include/labpairing.h`.
//! Swift wrapper: `swift/LabPairingFFI.swift`. Protocol: PROTOCOL.md section 5.
//!
//! One `LabPairing` is one attempt. Host flow: `new(HOST, code)`, send `message`, receive the agent's
//! message, `finish` (with the two certificate fingerprints the host OBSERVED), send `my_mac`, receive
//! the agent's MAC, `verify_peer_mac`. The agent role exists for tests and for tools; the service
//! itself uses `labagent::pairing` directly.
//!
//! No call panics across the boundary (each body runs under `catch_unwind`) and every pointer is checked.

use std::ffi::{c_char, c_int, CStr};
use std::panic::{catch_unwind, AssertUnwindSafe};

use labagent::pairing::{self, Role, Spake, Transcript};

pub const LAB_PAIRING_ABI_VERSION: u32 = 1;
pub const LAB_PAIRING_HOST: c_int = 0;
pub const LAB_PAIRING_AGENT: c_int = 1;

pub const LAB_PAIRING_OK: c_int = 0;
/// A null pointer, a bad role, text that is not UTF-8, or a code that is not six digits.
pub const LAB_PAIRING_ERR_ARG: c_int = -1;
/// Called out of order (`finish` twice, a MAC before `finish`).
pub const LAB_PAIRING_ERR_STATE: c_int = -2;
/// The peer's SPAKE2 message is not a valid point.
pub const LAB_PAIRING_ERR_PEER: c_int = -3;
/// The output buffer is too small.
pub const LAB_PAIRING_ERR_BUFFER: c_int = -4;
/// An internal failure (a panic was caught).
pub const LAB_PAIRING_ERR_INTERNAL: c_int = -5;

pub const LAB_PAIRING_MESSAGE_LEN: usize = 33;
pub const LAB_PAIRING_MAC_HEX_LEN: usize = 64;

enum Phase {
    Started(Spake),
    Finished { key: Vec<u8>, host_fp: String, agent_fp: String, peer_msg: Vec<u8> },
    /// `finish` failed or was consumed: nothing more can be done with this attempt.
    Dead,
}

pub struct LabPairing {
    role: Role,
    outbound: Vec<u8>,
    phase: Phase,
}

fn guarded(f: impl FnOnce() -> c_int) -> c_int {
    catch_unwind(AssertUnwindSafe(f)).unwrap_or(LAB_PAIRING_ERR_INTERNAL)
}

unsafe fn text<'a>(p: *const c_char) -> Option<&'a str> {
    if p.is_null() {
        return None;
    }
    CStr::from_ptr(p).to_str().ok()
}

/// Starts an attempt. Returns null for a bad role or a code that is not exactly six digits.
///
/// # Safety
/// `code` must be null or a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn lab_pairing_new(role: c_int, code: *const c_char) -> *mut LabPairing {
    catch_unwind(AssertUnwindSafe(|| {
        let role = match role {
            LAB_PAIRING_HOST => Role::Host,
            LAB_PAIRING_AGENT => Role::Agent,
            _ => return std::ptr::null_mut(),
        };
        let Some(code) = text(code) else { return std::ptr::null_mut() };
        if !pairing::is_code(code) {
            return std::ptr::null_mut();
        }
        let s = Spake::start(role, code);
        let outbound = s.outbound.clone();
        Box::into_raw(Box::new(LabPairing { role, outbound, phase: Phase::Started(s) }))
    }))
    .unwrap_or(std::ptr::null_mut())
}

/// Frees an attempt (and its key). Null is fine.
///
/// # Safety
/// `p` must be null or a pointer from `lab_pairing_new`, not freed before.
#[no_mangle]
pub unsafe extern "C" fn lab_pairing_free(p: *mut LabPairing) {
    if !p.is_null() {
        drop(Box::from_raw(p));
    }
}

/// Copies this side's SPAKE2 message (33 bytes) to `out`. `*len` receives the length.
///
/// # Safety
/// `p` from `lab_pairing_new`; `out` valid for `cap` bytes; `len` valid or null.
#[no_mangle]
pub unsafe extern "C" fn lab_pairing_message(p: *const LabPairing, out: *mut u8, cap: usize, len: *mut usize) -> c_int {
    guarded(|| {
        let Some(me) = p.as_ref() else { return LAB_PAIRING_ERR_ARG };
        if out.is_null() {
            return LAB_PAIRING_ERR_ARG;
        }
        if cap < me.outbound.len() {
            return LAB_PAIRING_ERR_BUFFER;
        }
        std::ptr::copy_nonoverlapping(me.outbound.as_ptr(), out, me.outbound.len());
        if !len.is_null() {
            *len = me.outbound.len();
        }
        LAB_PAIRING_OK
    })
}

/// Combines the peer's SPAKE2 message and records the two certificate fingerprints (lowercase hex, as each
/// side observed them in the TLS handshake). A wrong code still succeeds here; only the MACs tell.
///
/// # Safety
/// `p` from `lab_pairing_new`; `peer` valid for `peer_len` bytes; the fingerprints NUL-terminated strings.
#[no_mangle]
pub unsafe extern "C" fn lab_pairing_finish(
    p: *mut LabPairing,
    peer: *const u8,
    peer_len: usize,
    host_fingerprint: *const c_char,
    agent_fingerprint: *const c_char,
) -> c_int {
    guarded(|| {
        let Some(me) = p.as_mut() else { return LAB_PAIRING_ERR_ARG };
        if peer.is_null() {
            return LAB_PAIRING_ERR_ARG;
        }
        let (Some(h), Some(a)) = (text(host_fingerprint), text(agent_fingerprint)) else { return LAB_PAIRING_ERR_ARG };
        let peer_msg = std::slice::from_raw_parts(peer, peer_len).to_vec();
        match std::mem::replace(&mut me.phase, Phase::Dead) {
            Phase::Started(s) => match s.finish(&peer_msg) {
                Ok(key) => {
                    me.phase = Phase::Finished { key, host_fp: h.to_string(), agent_fp: a.to_string(), peer_msg };
                    LAB_PAIRING_OK
                }
                Err(_) => LAB_PAIRING_ERR_PEER,
            },
            other => {
                me.phase = other;
                LAB_PAIRING_ERR_STATE
            }
        }
    })
}

fn with_transcript<R>(me: &LabPairing, f: impl FnOnce(&[u8], &Transcript) -> R) -> Option<R> {
    let Phase::Finished { key, host_fp, agent_fp, peer_msg } = &me.phase else { return None };
    let (spake_host, spake_agent) = match me.role {
        Role::Host => (me.outbound.as_slice(), peer_msg.as_slice()),
        Role::Agent => (peer_msg.as_slice(), me.outbound.as_slice()),
    };
    let t = Transcript { host_fingerprint: host_fp, agent_fingerprint: agent_fp, spake_host, spake_agent };
    Some(f(key, &t))
}

/// Writes this side's confirmation MAC (64 lowercase hex characters plus a NUL, so `cap` >= 65) to `out`.
///
/// # Safety
/// `p` from `lab_pairing_new`; `out` valid for `cap` bytes.
#[no_mangle]
pub unsafe extern "C" fn lab_pairing_my_mac(p: *const LabPairing, out: *mut c_char, cap: usize) -> c_int {
    guarded(|| {
        let Some(me) = p.as_ref() else { return LAB_PAIRING_ERR_ARG };
        if out.is_null() {
            return LAB_PAIRING_ERR_ARG;
        }
        if cap < LAB_PAIRING_MAC_HEX_LEN + 1 {
            return LAB_PAIRING_ERR_BUFFER;
        }
        let Some(mac) = with_transcript(me, |k, t| pairing::confirm_mac(k, me.role, t)) else { return LAB_PAIRING_ERR_STATE };
        std::ptr::copy_nonoverlapping(mac.as_ptr(), out as *mut u8, mac.len());
        *out.add(mac.len()) = 0;
        LAB_PAIRING_OK
    })
}

/// Checks the other side's MAC in constant time. Returns 1 when it verifies, 0 when it does not,
/// a negative error otherwise. Call it only after `finish`.
///
/// # Safety
/// `p` from `lab_pairing_new`; `mac_hex` a NUL-terminated string.
#[no_mangle]
pub unsafe extern "C" fn lab_pairing_verify_peer_mac(p: *const LabPairing, mac_hex: *const c_char) -> c_int {
    guarded(|| {
        let Some(me) = p.as_ref() else { return LAB_PAIRING_ERR_ARG };
        let Some(mac) = text(mac_hex) else { return LAB_PAIRING_ERR_ARG };
        let peer_role = match me.role {
            Role::Host => Role::Agent,
            Role::Agent => Role::Host,
        };
        match with_transcript(me, |k, t| pairing::verify_confirm(k, peer_role, t, mac)) {
            Some(true) => 1,
            Some(false) => 0,
            None => LAB_PAIRING_ERR_STATE,
        }
    })
}

#[no_mangle]
pub extern "C" fn lab_pairing_abi_version() -> u32 {
    LAB_PAIRING_ABI_VERSION
}
