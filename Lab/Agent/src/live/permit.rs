//! What the server signs, and what the laptop checks before it obeys (`server/lab/API-live.md`,
//! "Signed permissions"). Pure: the clock, the pinned key and the session are handed in.

use base64::engine::general_purpose::{STANDARD, URL_SAFE_NO_PAD};
use base64::Engine;
use serde::Deserialize;
use sha2::{Digest, Sha256};

/// What goes before the payload in the signed text.
const SIGNED: &str = "greenroom-lab-permit-v1\n";
/// How far past `exp` a permit or order is still good (the server's clock, as last polled).
pub const ALLOWANCE_MS: u64 = 30_000;
/// DER of an Ed25519 SubjectPublicKeyInfo up to the 32 key bytes.
const SPKI_ED25519: [u8; 12] = [0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00];

/// The server's public key, as pinned in `lab.json`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ServerKey {
    raw: [u8; 32],
    kid: String,
}

impl ServerKey {
    /// `base64 SPKI DER, Ed25519`; `None` for anything else.
    pub fn parse(b64: &str) -> Option<ServerKey> {
        let der = STANDARD.decode(b64).ok()?;
        let raw: [u8; 32] = der.strip_prefix(&SPKI_ED25519)?.try_into().ok()?;
        Some(ServerKey { raw, kid: hex::encode(Sha256::digest(&der))[..16].to_string() })
    }

    pub fn kid(&self) -> &str {
        &self.kid
    }

    fn open(&self, signed: &str) -> Result<serde_json::Value, Refusal> {
        let (payload, signature) = signed.split_once('.').ok_or(Refusal::Malformed)?;
        let signature = URL_SAFE_NO_PAD.decode(signature).map_err(|_| Refusal::Malformed)?;
        ring::signature::UnparsedPublicKey::new(&ring::signature::ED25519, self.raw)
            .verify(format!("{SIGNED}{payload}").as_bytes(), &signature)
            .map_err(|_| Refusal::Signature)?;
        let bytes = URL_SAFE_NO_PAD.decode(payload).map_err(|_| Refusal::Malformed)?;
        serde_json::from_slice(&bytes).map_err(|_| Refusal::Malformed)
    }
}

/// Why something signed is not obeyed. The names are safe to log; the signed text is not.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Refusal {
    Malformed,
    Signature,
    Kind,
    Laptop,
    Session,
    Expired,
    Fingerprint,
    Person,
    Role,
    Replay,
}

/// What the signed thing must be about. `now_ms` is the server's time.
#[derive(Debug, Clone, Copy)]
pub struct About<'a> {
    pub laptop: &'a str,
    pub session: &'a str,
    pub now_ms: u64,
}

/// A browser's permission to connect.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Permit {
    pub person: String,
    pub role: String,
    /// SHA-256 of the browser's DTLS certificate.
    pub fingerprint: [u8; 32],
    pub expires_ms: u64,
}

/// What the server wants of this laptop now.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Order {
    pub record: bool,
    pub take: u64,
    pub round: u64,
    pub site: String,
    /// `false` records no camera.
    pub camera: bool,
    pub issued_ms: u64,
}

#[derive(Deserialize)]
struct Common {
    kind: String,
    laptop: String,
    session: String,
    person: String,
    role: String,
    iat: u64,
    exp: u64,
}

fn check(value: &serde_json::Value, kind: &str, about: About) -> Result<Common, Refusal> {
    let c = Common::deserialize(value).map_err(|_| Refusal::Malformed)?;
    if c.kind != kind {
        return Err(Refusal::Kind);
    }
    if c.laptop != about.laptop {
        return Err(Refusal::Laptop);
    }
    if c.session != about.session {
        return Err(Refusal::Session);
    }
    if about.now_ms > c.exp.saturating_add(ALLOWANCE_MS) {
        return Err(Refusal::Expired);
    }
    Ok(c)
}

/// What a lab says about a session of the Lab Mac app (`PROTOCOL.md` 18): the one certificate it may come from, and
/// until when. Its own kinds, so that nothing meant for a browser or a web session passes here, nor the reverse.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MacOrder {
    pub fingerprint: String,
    pub expires_ms: u64,
}

/// `macorder`: to the laptop, with each poll.
pub fn mac_order(key: &ServerKey, signed: &str, about: About) -> Result<MacOrder, Refusal> {
    let value = key.open(signed)?;
    let c = check(&value, "macorder", about)?;
    if c.role != "host" {
        return Err(Refusal::Role);
    }
    let fp = value["fp"].as_str().filter(|f| fingerprint_bytes(f).is_some()).ok_or(Refusal::Fingerprint)?;
    Ok(MacOrder { fingerprint: fp.to_string(), expires_ms: c.exp })
}

/// `mac`: presented by the Mac. `presented` is the certificate of the connection it came on, which TLS has proved the
/// Mac holds. Returns until when it is good.
pub fn mac_permit(key: &ServerKey, signed: &str, about: About, presented: &str) -> Result<u64, Refusal> {
    let value = key.open(signed)?;
    let c = check(&value, "mac", about)?;
    if c.role != "host" {
        return Err(Refusal::Role);
    }
    if value["fp"].as_str() != Some(presented) {
        return Err(Refusal::Fingerprint);
    }
    Ok(c.exp)
}

fn fingerprint_bytes(text: &str) -> Option<[u8; 32]> {
    if text.len() != 64 || !text.bytes().all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b)) {
        return None;
    }
    hex::decode(text).ok()?.try_into().ok()
}

/// A permit, as presented by a browser: good signature, for this laptop and session, not expired.
/// Who may present it is [`fits`]; that the browser holds `fingerprint` is DTLS's to prove.
pub fn permit(key: &ServerKey, signed: &str, about: About) -> Result<Permit, Refusal> {
    let value = key.open(signed)?;
    let c = check(&value, "permit", about)?;
    let fingerprint = value["fp"].as_str().and_then(fingerprint_bytes).ok_or(Refusal::Fingerprint)?;
    Ok(Permit { person: c.person, role: c.role, fingerprint, expires_ms: c.exp })
}

/// The permit is the signal's sender's, and that person is in the crew with that role.
pub fn fits<'a>(permit: &Permit, sender: &str, mut crew: impl Iterator<Item = (&'a str, &'a str)>) -> Result<(), Refusal> {
    if permit.person != sender {
        return Err(Refusal::Person);
    }
    match crew.find(|(person, _)| *person == sender) {
        None => Err(Refusal::Person),
        Some((_, role)) if role != permit.role => Err(Refusal::Role),
        Some(_) => Ok(()),
    }
}

/// An order. `newest_ms` is the `iat` of the newest order already obeyed: an older one is a replay.
pub fn order(key: &ServerKey, signed: &str, about: About, newest_ms: u64) -> Result<Order, Refusal> {
    let value = key.open(signed)?;
    let c = check(&value, "order", about)?;
    let _ = c.person;
    if c.role != "host" {
        return Err(Refusal::Role);
    }
    if c.iat < newest_ms {
        return Err(Refusal::Replay);
    }
    let record = value["record"].as_bool().ok_or(Refusal::Malformed)?;
    let take = value["take"].as_u64().ok_or(Refusal::Malformed)?;
    let round = value["round"].as_u64().ok_or(Refusal::Malformed)?;
    let site = value["site"].as_str().unwrap_or("").to_string();
    let camera = value["camera"].as_bool().unwrap_or(true);
    Ok(Order { record, take, round, site, camera, issued_ms: c.iat })
}

/// Every certificate the offer names is the permitted one (so a second one cannot slip past the one
/// the stack would pick), and none is named with a weaker hash.
pub fn offer_names_only(sdp: &str, fingerprint: &[u8; 32]) -> bool {
    let mut seen = false;
    for line in sdp.lines() {
        let Some(rest) = line.trim().strip_prefix("a=fingerprint:") else { continue };
        let Some((hash, value)) = rest.split_once(' ') else { return false };
        if !hash.eq_ignore_ascii_case("sha-256") || value.trim().replace(':', "").to_ascii_lowercase() != hex::encode(fingerprint) {
            return false;
        }
        seen = true;
    }
    seen
}

/// The text the laptop signs for its answer (`PROTOCOL-live.md` section 1).
pub fn answer_text(session: &str, laptop: &str, conn: &str, sdp: &str) -> String {
    format!("greenroom-lab-answer-v1\n{session}\n{laptop}\n{conn}\n{sdp}")
}

#[cfg(test)]
pub(crate) mod tests {
    use super::*;
    use ring::signature::{Ed25519KeyPair, KeyPair};
    use serde_json::json;

    /// The stand-in for the server's key.
    pub(crate) struct Server(Ed25519KeyPair);

    impl Server {
        pub(crate) fn new() -> Server {
            let der = Ed25519KeyPair::generate_pkcs8(&ring::rand::SystemRandom::new()).unwrap();
            Server(Ed25519KeyPair::from_pkcs8(der.as_ref()).unwrap())
        }
        pub(crate) fn public_b64(&self) -> String {
            STANDARD.encode([&SPKI_ED25519[..], self.0.public_key().as_ref()].concat())
        }
        pub(crate) fn key(&self) -> ServerKey {
            ServerKey::parse(&self.public_b64()).unwrap()
        }
        pub(crate) fn sign(&self, body: serde_json::Value) -> String {
            let payload = URL_SAFE_NO_PAD.encode(body.to_string());
            let signature = self.0.sign(format!("{SIGNED}{payload}").as_bytes());
            format!("{payload}.{}", URL_SAFE_NO_PAD.encode(signature.as_ref()))
        }
    }

    const NOW: u64 = 1_800_000_000_000;
    const ABOUT: About = About { laptop: "lap", session: "ses", now_ms: NOW };

    fn permit_body() -> serde_json::Value {
        json!({"kind": "permit", "kid": "k", "laptop": "lap", "session": "ses", "person": "p1", "role": "operator",
               "fp": "ab".repeat(32), "iat": NOW, "exp": NOW + 120_000})
    }

    fn order_body() -> serde_json::Value {
        json!({"kind": "order", "kid": "k", "laptop": "lap", "session": "ses", "person": "p1", "role": "host",
               "record": true, "take": 2, "round": 3, "site": "https://example.test/", "iat": NOW, "exp": NOW + 120_000})
    }

    fn with(mut v: serde_json::Value, key: &str, to: serde_json::Value) -> serde_json::Value {
        v[key] = to;
        v
    }

    #[test]
    fn the_pinned_key_is_an_ed25519_spki_and_has_an_id() {
        let s = Server::new();
        assert_eq!(s.key().kid().len(), 16);
        assert_eq!(s.key(), s.key());
        assert!(ServerKey::parse("").is_none());
        assert!(ServerKey::parse(&STANDARD.encode([0u8; 44])).is_none());
    }

    #[test]
    fn a_good_permit_is_read() {
        let s = Server::new();
        let p = permit(&s.key(), &s.sign(permit_body()), ABOUT).unwrap();
        assert_eq!((p.person.as_str(), p.role.as_str(), p.fingerprint, p.expires_ms), ("p1", "operator", [0xab; 32], NOW + 120_000));
    }

    #[test]
    fn a_permit_is_refused_for_each_reason() {
        let s = Server::new();
        let k = s.key();
        let good = s.sign(permit_body());
        assert_eq!(permit(&Server::new().key(), &good, ABOUT), Err(Refusal::Signature), "another server's key");
        let (payload, sig) = good.split_once('.').unwrap();
        let tampered = URL_SAFE_NO_PAD.encode(with(permit_body(), "role", json!("host")).to_string());
        assert_eq!(permit(&k, &format!("{tampered}.{sig}"), ABOUT), Err(Refusal::Signature), "changed payload");
        assert_eq!(permit(&k, payload, ABOUT), Err(Refusal::Malformed));
        for (body, why) in [
            (with(permit_body(), "kind", json!("order")), Refusal::Kind),
            (with(permit_body(), "laptop", json!("other")), Refusal::Laptop),
            (with(permit_body(), "session", json!("other")), Refusal::Session),
            (with(permit_body(), "exp", json!(NOW - ALLOWANCE_MS - 1)), Refusal::Expired),
            (with(permit_body(), "fp", json!("AB".repeat(32))), Refusal::Fingerprint),
            (with(permit_body(), "fp", json!("abab")), Refusal::Fingerprint),
        ] {
            assert_eq!(permit(&k, &s.sign(body), ABOUT), Err(why));
        }
    }

    #[test]
    fn expiry_allows_thirty_seconds() {
        let s = Server::new();
        let signed = s.sign(with(permit_body(), "exp", json!(NOW - ALLOWANCE_MS)));
        assert!(permit(&s.key(), &signed, ABOUT).is_ok());
        assert_eq!(permit(&s.key(), &signed, About { now_ms: NOW + 1, ..ABOUT }), Err(Refusal::Expired));
    }

    #[test]
    fn a_permit_is_only_the_senders_with_their_role_in_the_crew() {
        let s = Server::new();
        let p = permit(&s.key(), &s.sign(permit_body()), ABOUT).unwrap();
        let crew = [("p1", "operator"), ("p2", "host")];
        assert_eq!(fits(&p, "p1", crew.into_iter()), Ok(()));
        assert_eq!(fits(&p, "p2", crew.into_iter()), Err(Refusal::Person), "somebody else's permit");
        assert_eq!(fits(&p, "p1", [("p2", "host")].into_iter()), Err(Refusal::Person), "no longer crew");
        assert_eq!(fits(&p, "p1", [("p1", "moderator")].into_iter()), Err(Refusal::Role), "a new role");
    }

    #[test]
    fn an_order_is_read_and_camera_is_on_unless_said() {
        let s = Server::new();
        let o = order(&s.key(), &s.sign(order_body()), ABOUT, 0).unwrap();
        assert_eq!((o.record, o.take, o.round, o.site.as_str(), o.camera, o.issued_ms), (true, 2, 3, "https://example.test/", true, NOW));
        let o = order(&s.key(), &s.sign(with(order_body(), "camera", json!(false))), ABOUT, 0).unwrap();
        assert!(!o.camera);
    }

    #[test]
    fn an_order_is_refused_for_each_reason() {
        let s = Server::new();
        let k = s.key();
        assert_eq!(order(&Server::new().key(), &s.sign(order_body()), ABOUT, 0), Err(Refusal::Signature));
        assert_eq!(order(&k, &s.sign(permit_body()), ABOUT, 0), Err(Refusal::Kind), "a permit is no order");
        for (body, why) in [
            (with(order_body(), "laptop", json!("other")), Refusal::Laptop),
            (with(order_body(), "session", json!("other")), Refusal::Session),
            (with(order_body(), "role", json!("operator")), Refusal::Role),
            (with(order_body(), "exp", json!(NOW - ALLOWANCE_MS - 1)), Refusal::Expired),
            (with(order_body(), "take", json!("2")), Refusal::Malformed),
        ] {
            assert_eq!(order(&k, &s.sign(body), ABOUT, 0), Err(why));
        }
    }

    #[test]
    fn an_older_order_is_a_replay() {
        let s = Server::new();
        let signed = s.sign(order_body());
        assert!(order(&s.key(), &signed, ABOUT, NOW).is_ok(), "the same order again");
        assert_eq!(order(&s.key(), &signed, ABOUT, NOW + 1), Err(Refusal::Replay));
    }

    #[test]
    fn the_offer_must_name_only_the_permitted_certificate() {
        let fp = [0xab; 32];
        let line = |hash: &str, b: &str| format!("a=fingerprint:{hash} {}\r\n", vec![b; 32].join(":"));
        let good = format!("v=0\r\n{}{}", line("sha-256", "AB"), line("sha-256", "ab"));
        assert!(offer_names_only(&good, &fp));
        assert!(!offer_names_only(&format!("{good}{}", line("sha-256", "BB")), &fp), "a second certificate");
        assert!(!offer_names_only(&format!("{good}{}", line("sha-1", "AB")), &fp), "a weaker hash");
        assert!(!offer_names_only("v=0\r\n", &fp), "none at all");
    }

    #[test]
    fn the_answer_text_is_the_contracts() {
        assert_eq!(answer_text("s", "l", "c", "v=0\r\n"), "greenroom-lab-answer-v1\ns\nl\nc\nv=0\r\n");
    }
}
