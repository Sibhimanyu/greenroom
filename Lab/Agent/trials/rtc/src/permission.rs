//! CR34: a permission the server signs, naming the browser's DTLS certificate. The agent checks the
//! signature, the laptop and the expiry, that the offer shows that certificate, and then makes DTLS
//! hold the browser to it.

use anyhow::{bail, ensure, Context, Result};
use base64::Engine;
use ring::signature::{EcdsaKeyPair, UnparsedPublicKey, ECDSA_P256_SHA256_ASN1, ECDSA_P256_SHA256_ASN1_SIGNING};
use serde_json::{json, Value};

pub const LAPTOP: &str = "laptop-trial";
const B64: base64::engine::GeneralPurpose = base64::engine::general_purpose::STANDARD;

/// The stand-in for the server's key.
pub struct Signer {
    pair: EcdsaKeyPair,
    rng: ring::rand::SystemRandom,
}

impl Signer {
    pub fn new() -> Self {
        let rng = ring::rand::SystemRandom::new();
        let der = EcdsaKeyPair::generate_pkcs8(&ECDSA_P256_SHA256_ASN1_SIGNING, &rng).expect("key");
        let pair = EcdsaKeyPair::from_pkcs8(&ECDSA_P256_SHA256_ASN1_SIGNING, der.as_ref(), &rng).expect("key");
        Self { pair, rng }
    }

    pub fn public_key(&self) -> Vec<u8> {
        ring::signature::KeyPair::public_key(&self.pair).as_ref().to_vec()
    }

    /// The signed text is carried verbatim, so there is no canonical form to agree on.
    pub fn issue(&self, fingerprint: &str, expires: u64) -> (String, String) {
        let text = json!({"laptop": LAPTOP, "session": "s1", "person": "p1", "role": "operator",
                          "fingerprint": fingerprint, "expires": expires})
        .to_string();
        let sig = self.pair.sign(&self.rng, text.as_bytes()).expect("sign");
        (text, B64.encode(sig.as_ref()))
    }
}

/// The `a=fingerprint:sha-256` values of an SDP, upper case.
pub fn offered(sdp: &str) -> Vec<String> {
    sdp.lines().filter_map(|l| l.trim().strip_prefix("a=fingerprint:sha-256 ")).map(|f| f.to_ascii_uppercase()).collect()
}

/// Everything the agent checks before answering. Returns the certificate hash DTLS must then see.
pub fn check(server_key: &[u8], text: &str, signature: &str, sdp: &str, now: u64) -> Result<Vec<u8>> {
    let sig = B64.decode(signature).context("signature is not base64")?;
    if UnparsedPublicKey::new(&ECDSA_P256_SHA256_ASN1, server_key).verify(text.as_bytes(), &sig).is_err() {
        bail!("bad signature");
    }
    let p: Value = serde_json::from_str(text)?;
    ensure!(p["laptop"] == LAPTOP, "for another laptop");
    let expires = p["expires"].as_u64().context("no expiry")?;
    ensure!(expires > now, "expired");
    ensure!(expires <= now + 120, "lives longer than 2 minutes");
    let want = p["fingerprint"].as_str().context("no fingerprint")?.to_ascii_uppercase();
    let found = offered(sdp);
    // Every fingerprint in the offer, so a second one cannot slip past the one str0m would pick.
    ensure!(!found.is_empty() && found.iter().all(|f| *f == want), "the offer is not from the permitted certificate");
    ensure!(!sdp.contains("a=fingerprint:sha-1"), "sha-1 fingerprint in the offer");
    let bytes: Vec<u8> = want.split(':').map(|h| u8::from_str_radix(h, 16)).collect::<Result<_, _>>().context("fingerprint")?;
    ensure!(bytes.len() == 32, "fingerprint is not SHA-256");
    Ok(bytes)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn fp(byte: &str) -> String {
        vec![byte; 32].join(":")
    }

    #[test]
    fn only_the_permitted_certificate() {
        let s = Signer::new();
        let key = s.public_key();
        let sdp = format!("v=0\r\na=fingerprint:sha-256 {}\r\n", fp("AA"));
        let (t, g) = s.issue(&fp("AA"), 1060);
        assert!(check(&key, &t, &g, &sdp, 1000).is_ok());
        assert!(check(&key, &t, &g, &sdp, 1061).is_err(), "expired");
        assert!(check(&key, &t.replace("operator", "host"), &g, &sdp, 1000).is_err(), "tampered");
        assert!(check(&Signer::new().public_key(), &t, &g, &sdp, 1000).is_err(), "another server");
        let two = format!("{sdp}a=fingerprint:sha-256 {}\r\n", fp("BB"));
        assert!(check(&key, &t, &g, &two, 1000).is_err(), "a second certificate");
        let (t, g) = s.issue(&fp("BB"), 1060);
        assert!(check(&key, &t, &g, &sdp, 1000).is_err(), "wrong certificate");
        let (t, g) = s.issue(&fp("AA"), 9000);
        assert!(check(&key, &t, &g, &sdp, 1000).is_err(), "too long-lived");
    }
}
