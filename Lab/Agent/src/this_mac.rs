//! `grlab run --this-mac`: the control-room Mac itself as a machine (spec R54). One trusted host, no pairing, and an
//! allow list of what may be asked of it (`who.rs`): anything else is refused with code `this_mac` and not
//! advertised. Everything here is pure.

use anyhow::{bail, Result};

use crate::control;
use crate::trust::TrustedPeer;
use crate::who::Mac;

/// The capability that says so in `hello` and `status`, and the error code of every refusal.
pub const CAPABILITY: &str = "this_mac";
pub const CODE: &str = "this_mac";
pub const REASON: &str = "This Mac does not do that: you are sitting at it.";

pub fn command_allowed(name: &str) -> bool {
    control::command(name).is_some_and(|(who, _)| who.may(Mac::ThisMac))
}

pub fn capability_allowed(name: &str) -> bool {
    control::capability(name).is_some_and(|who| who.may(Mac::ThisMac))
}

/// The `--trust-host` file: `{"fingerprint","id","name"}`, public values only.
pub fn parse_trust_host(text: &str) -> Result<TrustedPeer> {
    #[derive(serde::Deserialize)]
    struct File {
        fingerprint: String,
        id: String,
        name: String,
    }
    let f: File = serde_json::from_str(text)?;
    if f.fingerprint.len() != 64 || !f.fingerprint.chars().all(|c| c.is_ascii_digit() || ('a'..='f').contains(&c)) {
        bail!("fingerprint must be 64 lowercase hex characters");
    }
    if f.id.is_empty() {
        bail!("id is empty");
    }
    Ok(TrustedPeer { fingerprint: f.fingerprint, id: f.id, name: f.name, paired_at: 0 })
}

/// The one line `grlab run --this-mac` prints on stdout when it is up.
pub fn ready_line(port: u16, device_id: &str, fingerprint: &str, helper_socket: &str) -> String {
    serde_json::json!({ "event": "ready", "port": port, "device_id": device_id, "fingerprint": fingerprint, "helper_socket": helper_socket }).to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_trust_file_holds_public_values_only_and_is_checked() {
        let fp = "ab".repeat(32);
        let p = parse_trust_host(&format!(r#"{{"fingerprint":"{fp}","id":"h1","name":"Lab"}}"#)).unwrap();
        assert_eq!((p.fingerprint.as_str(), p.id.as_str(), p.name.as_str()), (fp.as_str(), "h1", "Lab"));
        for bad in ["", "{}", r#"{"fingerprint":"xx","id":"h","name":"n"}"#, &format!(r#"{{"fingerprint":"{fp}","id":"","name":"n"}}"#)] {
            assert!(parse_trust_host(bad).is_err(), "{bad}");
        }
    }

    #[test]
    fn the_ready_line_is_one_line_of_json() {
        let l = ready_line(4242, "d1", "ff", "/tmp/a b/helper.sock");
        assert!(!l.contains('\n'));
        let v: serde_json::Value = serde_json::from_str(&l).unwrap();
        assert_eq!(v, serde_json::json!({"event":"ready","port":4242,"device_id":"d1","fingerprint":"ff","helper_socket":"/tmp/a b/helper.sock"}));
    }
}
