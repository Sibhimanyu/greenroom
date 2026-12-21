//! The agent side of a pairing, as a tiny program the Swift tests talk to over stdin/stdout, so a Swift host
//! using the C ABI is checked against the real `labagent::pairing` code. One attempt per run.
//!
//! stdin line 1:  `<code> <host_fp> <agent_fp> <host_spake_base64>`   stdout: `<agent_spake_base64>`
//! stdin line 2:  `<host_mac_hex>`                                    stdout: `OK <agent_mac_hex>` or `FAIL`
//!
//! The agent role runs `PairingWindow` + `Spake` + `verify_confirm` exactly as `src/agent.rs` does.

use std::io::{BufRead, Write};

use base64::Engine;
use labagent::pairing::{self, PairingWindow, Role, Spake, Transcript};

fn main() {
    let b64 = base64::engine::general_purpose::STANDARD;
    let stdin = std::io::stdin();
    let mut lines = stdin.lock().lines();
    let first = lines.next().expect("line 1").unwrap();
    let parts: Vec<&str> = first.split(' ').collect();
    let [code, host_fp, agent_fp, host_spake_b64] = parts[..] else { panic!("expected 4 fields") };

    let mut window = PairingWindow::default();
    window.open(0, code.to_string());
    let agent_code = window.begin_attempt(1).unwrap();
    let spake = Spake::start(Role::Agent, &agent_code);
    let agent_msg = spake.outbound.clone();
    let host_msg = b64.decode(host_spake_b64).expect("base64");
    let key = spake.finish(&host_msg).expect("spake");
    println!("{}", b64.encode(&agent_msg));
    std::io::stdout().flush().unwrap();

    let second = lines.next().expect("line 2").unwrap();
    let t = Transcript { host_fingerprint: host_fp, agent_fingerprint: agent_fp, spake_host: &host_msg, spake_agent: &agent_msg };
    if pairing::verify_confirm(&key, Role::Host, &t, second.trim()) {
        println!("OK {}", pairing::confirm_mac(&key, Role::Agent, &t));
    } else {
        println!("FAIL");
    }
}
