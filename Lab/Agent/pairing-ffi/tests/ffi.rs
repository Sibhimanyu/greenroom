//! The FFI host side driven against the agent's real pairing code (`labagent::pairing`): the window state
//! machine, `Spake` for the agent role, `confirm_mac` / `verify_confirm`. If the C ABI and the service ever
//! disagree, these fail.

use std::ffi::{c_char, CString};

use labagent::pairing::{self, Outcome, PairingWindow, Role, Spake, Transcript};
use labpairing::*;

struct Host(*mut LabPairing);

impl Host {
    fn new(role: i32, code: &str) -> Host {
        let c = CString::new(code).unwrap();
        let p = unsafe { lab_pairing_new(role, c.as_ptr()) };
        assert!(!p.is_null(), "code {code:?} should be accepted");
        Host(p)
    }
    fn message(&self) -> Vec<u8> {
        let mut buf = [0u8; 64];
        let mut n = 0usize;
        assert_eq!(unsafe { lab_pairing_message(self.0, buf.as_mut_ptr(), buf.len(), &mut n) }, LAB_PAIRING_OK);
        buf[..n].to_vec()
    }
    fn finish(&self, peer: &[u8], host_fp: &str, agent_fp: &str) -> i32 {
        let (h, a) = (CString::new(host_fp).unwrap(), CString::new(agent_fp).unwrap());
        unsafe { lab_pairing_finish(self.0, peer.as_ptr(), peer.len(), h.as_ptr(), a.as_ptr()) }
    }
    fn mac(&self) -> String {
        let mut buf = [0 as c_char; 65];
        assert_eq!(unsafe { lab_pairing_my_mac(self.0, buf.as_mut_ptr(), buf.len()) }, LAB_PAIRING_OK);
        unsafe { std::ffi::CStr::from_ptr(buf.as_ptr()) }.to_str().unwrap().to_string()
    }
    fn verify(&self, mac: &str) -> i32 {
        let c = CString::new(mac).unwrap();
        unsafe { lab_pairing_verify_peer_mac(self.0, c.as_ptr()) }
    }
}

impl Drop for Host {
    fn drop(&mut self) {
        unsafe { lab_pairing_free(self.0) }
    }
}

/// One pairing attempt: the FFI is the host, the agent is the crate's own code behind a `PairingWindow`.
/// Returns (the agent accepted the host's MAC, the host accepted the agent's MAC).
fn attempt(host_code: &str, window: &mut PairingWindow, host_sees_agent_fp: &str) -> (bool, bool) {
    let agent_code = window.begin_attempt(1).expect("window open");
    let host = Host::new(LAB_PAIRING_HOST, host_code);
    let agent = Spake::start(Role::Agent, &agent_code);
    let (host_msg, agent_msg) = (host.message(), agent.outbound.clone());
    assert_eq!(host_msg.len(), LAB_PAIRING_MESSAGE_LEN);
    let agent_key = agent.finish(&host_msg).unwrap();
    assert_eq!(host.finish(&agent_msg, "hostfp", host_sees_agent_fp), LAB_PAIRING_OK);

    let t = Transcript { host_fingerprint: "hostfp", agent_fingerprint: "agentfp", spake_host: &host_msg, spake_agent: &agent_msg };
    let agent_accepts_host = pairing::verify_confirm(&agent_key, Role::Host, &t, &host.mac());
    let host_accepts_agent = host.verify(&pairing::confirm_mac(&agent_key, Role::Agent, &t)) == 1;
    let both = agent_accepts_host && host_accepts_agent;
    let outcome = window.finish_attempt(both);
    assert_eq!(matches!(outcome, Outcome::Paired), both);
    (agent_accepts_host, host_accepts_agent)
}

#[test]
fn the_ffi_host_pairs_with_the_agents_state_machine() {
    let mut w = PairingWindow::default();
    w.open(0, "042917".into());
    assert_eq!(attempt("042917", &mut w, "agentfp"), (true, true));
    assert!(!w.is_open(2), "success closes the window");
}

#[test]
fn a_wrong_code_confirms_neither_way_and_costs_a_try() {
    let mut w = PairingWindow::default();
    w.open(0, "111111".into());
    assert_eq!(attempt("111112", &mut w, "agentfp"), (false, false));
    assert_eq!(w.tries_left(), 2);
}

#[test]
fn a_host_that_saw_another_agent_certificate_is_caught() {
    let mut w = PairingWindow::default();
    w.open(0, "222222".into());
    assert_eq!(attempt("222222", &mut w, "mitm-fp"), (false, false));
}

#[test]
fn the_ffi_agent_role_and_the_crate_host_role_agree_too() {
    let code = "314159";
    let agent = Host::new(LAB_PAIRING_AGENT, code);
    let host = Spake::start(Role::Host, code);
    let (agent_msg, host_msg) = (agent.message(), host.outbound.clone());
    let host_key = host.finish(&agent_msg).unwrap();
    assert_eq!(agent.finish(&host_msg, "h", "a"), LAB_PAIRING_OK);
    let t = Transcript { host_fingerprint: "h", agent_fingerprint: "a", spake_host: &host_msg, spake_agent: &agent_msg };
    assert_eq!(agent.verify(&pairing::confirm_mac(&host_key, Role::Host, &t)), 1);
    assert_eq!(agent.mac(), pairing::confirm_mac(&host_key, Role::Agent, &t));
}

#[test]
fn bad_arguments_and_misuse_are_errors_not_crashes() {
    unsafe {
        assert!(lab_pairing_new(LAB_PAIRING_HOST, std::ptr::null()).is_null());
        for bad in ["12345", "1234567", "12345a", "", " 12345"] {
            let c = CString::new(bad).unwrap();
            assert!(lab_pairing_new(LAB_PAIRING_HOST, c.as_ptr()).is_null(), "{bad:?}");
        }
        let six = CString::new("123456").unwrap();
        assert!(lab_pairing_new(7, six.as_ptr()).is_null());
        lab_pairing_free(std::ptr::null_mut());
    }
    let h = Host::new(LAB_PAIRING_HOST, "123456");
    // A MAC before finish is a state error; a small buffer is a buffer error; garbage is a peer error.
    let mut small = [0 as c_char; 10];
    assert_eq!(unsafe { lab_pairing_my_mac(h.0, small.as_mut_ptr(), small.len()) }, LAB_PAIRING_ERR_BUFFER);
    let mut mac = [0 as c_char; 65];
    assert_eq!(unsafe { lab_pairing_my_mac(h.0, mac.as_mut_ptr(), mac.len()) }, LAB_PAIRING_ERR_STATE);
    assert_eq!(h.verify("00"), LAB_PAIRING_ERR_STATE);
    let mut tiny = [0u8; 4];
    let mut n = 0usize;
    assert_eq!(unsafe { lab_pairing_message(h.0, tiny.as_mut_ptr(), tiny.len(), &mut n) }, LAB_PAIRING_ERR_BUFFER);
    assert_eq!(h.finish(&[0x42; 5], "h", "a"), LAB_PAIRING_ERR_PEER);
    // After a failed finish the attempt is dead.
    let agent = Spake::start(Role::Agent, "123456");
    assert_eq!(h.finish(&agent.outbound, "h", "a"), LAB_PAIRING_ERR_STATE);
    assert_eq!(lab_pairing_abi_version(), 1);
}

#[test]
fn macs_are_64_lowercase_hex() {
    let host = Host::new(LAB_PAIRING_HOST, "000000");
    let agent = Spake::start(Role::Agent, "000000");
    assert_eq!(host.finish(&agent.outbound, "h", "a"), LAB_PAIRING_OK);
    let m = host.mac();
    assert_eq!(m.len(), LAB_PAIRING_MAC_HEX_LEN);
    assert!(m.bytes().all(|b| b.is_ascii_hexdigit() && !b.is_ascii_uppercase()));
}
