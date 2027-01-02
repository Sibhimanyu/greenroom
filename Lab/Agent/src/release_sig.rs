//! Signed agent releases (docs/specs/lab-admin.md LA16): what is signed, the keys this agent accepts, and the check.
//! The private key is on the release Mac only (`Lab/scripts/release-agent.sh`); nothing here holds one.

use base64::engine::general_purpose::STANDARD;
use base64::Engine;

/// The release key's public half: base64 of its SubjectPublicKeyInfo in DER, Ed25519. **Empty until the key is made, with
/// the owner present, at the release that first checks signatures.** A release build does not compile while it is empty,
/// and an agent with no key installs nothing.
pub const RELEASE_KEY: &str = "";
/// The one to change to, should the first be lost or shown. May stay empty.
pub const RELEASE_KEY_SPARE: &str = "";

#[cfg(feature = "release-build")]
const _: () = assert!(!RELEASE_KEY.is_empty(), "RELEASE_KEY in Lab/Agent/src/release_sig.rs is empty: make the release key first");

/// DER of an Ed25519 SubjectPublicKeyInfo up to the 32 key bytes.
const SPKI_ED25519: [u8; 12] = [0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00];
/// What the signature file is called: the archive's name and this.
pub const SUFFIX: &str = ".sig";
const TAG: &str = "greenroom-lab-release-v1";
const PRODUCT: &str = "greenroom-lab-agent";

/// The statement a signature is over: the product, the platform, the version and the archive's SHA-256, so that a signed
/// file cannot pass for another version or platform.
pub fn statement(platform: &str, version: &str, sha256: &str) -> String {
    format!("{TAG}\n{PRODUCT}\n{platform}\n{version}\n{}", sha256.to_ascii_lowercase())
}

/// (platform, version) of a release archive's file name; None for any other name.
pub fn of_archive(name: &str) -> Option<(&'static str, &str)> {
    let (platform, version) = if let Some(v) = name.strip_prefix("grlab-macos-").and_then(|n| n.strip_suffix(".tar.gz")) {
        ("macos", v)
    } else if let Some(v) = name.strip_prefix("grlab-windows-x86_64-").and_then(|n| n.strip_suffix(".zip")) {
        ("windows-x86_64", v)
    } else {
        ("windows-arm64", name.strip_prefix("grlab-windows-arm64-")?.strip_suffix(".zip")?)
    };
    crate::update::parse_version(version).map(|_| (platform, version))
}

/// The keys among these that are keys.
pub fn keys(texts: &[&str]) -> Vec<[u8; 32]> {
    texts.iter().filter_map(|t| STANDARD.decode(t).ok()?.strip_prefix(&SPKI_ED25519)?.try_into().ok()).collect()
}

/// The keys an installed agent accepts.
pub fn accepted() -> Vec<[u8; 32]> {
    keys(&[RELEASE_KEY, RELEASE_KEY_SPARE])
}

/// `signature_file` (base64 of the 64 bytes) over `statement`, by any of `keys`. No key accepts nothing.
pub fn signed(keys: &[[u8; 32]], statement: &str, signature_file: &str) -> bool {
    let Ok(signature) = STANDARD.decode(signature_file.trim()) else { return false };
    keys.iter().any(|k| ring::signature::UnparsedPublicKey::new(&ring::signature::ED25519, k).verify(statement.as_bytes(), &signature).is_ok())
}

/// The signature file for `statement`, with a private key as base64 PKCS#8 DER (`openssl genpkey -algorithm ed25519`,
/// or `lab_sign new`). For the release tool and tests; the agent never signs.
pub fn sign(private_key: &str, statement: &str) -> Option<String> {
    let der = STANDARD.decode(private_key.trim()).ok()?;
    let key = ring::signature::Ed25519KeyPair::from_pkcs8_maybe_unchecked(&der).ok()?;
    Some(STANDARD.encode(key.sign(statement.as_bytes()).as_ref()))
}

/// A key pair for tests only, from a fixed seed. A release build has no such thing.
#[cfg(debug_assertions)]
pub mod test_key {
    use ring::signature::{Ed25519KeyPair, KeyPair};

    fn pair() -> Ed25519KeyPair {
        Ed25519KeyPair::from_seed_unchecked(&[7; 32]).expect("32 bytes")
    }

    pub fn public() -> [u8; 32] {
        pair().public_key().as_ref().try_into().expect("32 bytes")
    }

    pub fn sign(statement: &str) -> String {
        use base64::Engine;
        super::STANDARD.encode(pair().sign(statement.as_bytes()).as_ref())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const SUM: &str = "ab12";

    #[test]
    fn only_this_version_for_this_platform_by_an_accepted_key() {
        let keys = [test_key::public()];
        let good = test_key::sign(&statement("macos", "1.2.3", SUM));
        assert!(signed(&keys, &statement("macos", "1.2.3", "AB12"), &format!("{good}\n")));
        for other in [statement("macos", "1.2.4", SUM), statement("windows-x86_64", "1.2.3", SUM), statement("macos", "1.2.3", "ab13")] {
            assert!(!signed(&keys, &other, &good), "{other}");
        }
        assert!(!signed(&[[9; 32]], &statement("macos", "1.2.3", SUM), &good), "another key");
        assert!(!signed(&[], &statement("macos", "1.2.3", SUM), &good), "no key accepts nothing");
        for bad in ["", "not base64", "AAAA"] {
            assert!(!signed(&keys, &statement("macos", "1.2.3", SUM), bad));
        }
    }

    #[test]
    fn a_key_made_as_the_release_tool_makes_it_signs_and_checks() {
        use ring::signature::KeyPair;
        let der = ring::signature::Ed25519KeyPair::generate_pkcs8(&ring::rand::SystemRandom::new()).unwrap();
        let pair = ring::signature::Ed25519KeyPair::from_pkcs8(der.as_ref()).unwrap();
        let public = STANDARD.encode([&SPKI_ED25519[..], pair.public_key().as_ref()].concat());
        let signature = sign(&STANDARD.encode(der.as_ref()), "x").unwrap();
        assert!(signed(&keys(&["", &public]), "x", &signature));
        assert_eq!(sign("nonsense", "x"), None);
    }

    #[test]
    fn archive_names() {
        assert_eq!(of_archive("grlab-macos-0.2.0.tar.gz"), Some(("macos", "0.2.0")));
        assert_eq!(of_archive("grlab-windows-x86_64-0.2.0.zip"), Some(("windows-x86_64", "0.2.0")));
        assert_eq!(of_archive("grlab-windows-arm64-0.2.0.zip"), Some(("windows-arm64", "0.2.0")));
        // What an ordinary CI run builds is no release: nothing signs it.
        assert_eq!(of_archive("grlab-dev-windows-x86_64-0.2.0.zip"), None);
        assert_eq!((of_archive("grlab-macos-x.tar.gz"), of_archive("other.zip")), (None, None));
    }
}
