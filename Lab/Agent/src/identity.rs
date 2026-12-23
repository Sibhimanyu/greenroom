//! The agent's long-term identity: a self-signed ECDSA P-256 certificate, made once and kept. Its
//! SHA-256 fingerprint is what a paired host pins. (The host makes its own the way
//! App/WifiCam/WifiCamIdentity.swift does: self-signed, kept on disk, never in a CA.)

use std::fs;
use std::io::Write;
use std::path::Path;

use anyhow::{Context, Result};
use rustls::pki_types::pem::PemObject;
use rustls::pki_types::{CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer};
use sha2::{Digest, Sha256};

pub struct Identity {
    pub cert: CertificateDer<'static>,
    pub key: PrivateKeyDer<'static>,
    /// Lowercase hex SHA-256 of the DER certificate (64 characters).
    pub fingerprint: String,
}

impl Clone for Identity {
    fn clone(&self) -> Self {
        Identity { cert: self.cert.clone(), key: self.key.clone_key(), fingerprint: self.fingerprint.clone() }
    }
}

/// Lowercase hex SHA-256 of a DER certificate.
pub fn fingerprint(der: &[u8]) -> String {
    hex::encode(Sha256::digest(der))
}

pub fn is_fingerprint(s: &str) -> bool {
    s.len() == 64 && s.chars().all(|c| matches!(c, '0'..='9' | 'a'..='f'))
}

impl Identity {
    pub fn generate(common_name: &str) -> Result<Identity> {
        let key_pair = rcgen::KeyPair::generate_for(&rcgen::PKCS_ECDSA_P256_SHA256)?;
        let mut params = rcgen::CertificateParams::new(vec![common_name.to_string()])?;
        params.distinguished_name.push(rcgen::DnType::CommonName, common_name);
        params.not_before = rcgen::date_time_ymd(2025, 1, 1);
        params.not_after = rcgen::date_time_ymd(2125, 1, 1);
        let cert = params.self_signed(&key_pair)?;
        Self::from_parts(cert.der().clone(), PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(key_pair.serialize_der())))
    }

    fn from_parts(cert: CertificateDer<'static>, key: PrivateKeyDer<'static>) -> Result<Identity> {
        let fingerprint = fingerprint(cert.as_ref());
        Ok(Identity { cert, key, fingerprint })
    }

    /// Reads `cert.pem` and `key.pem` from `dir`, making them first when they are missing.
    pub fn load_or_create(dir: &Path, common_name: &str) -> Result<Identity> {
        let cert_path = dir.join("identity-cert.pem");
        let key_path = dir.join("identity-key.pem");
        if cert_path.exists() && key_path.exists() {
            let cert = CertificateDer::from_pem_file(&cert_path).with_context(|| format!("reading {}", cert_path.display()))?;
            let key = PrivateKeyDer::from_pem_file(&key_path).with_context(|| format!("reading {}", key_path.display()))?;
            return Self::from_parts(cert, key);
        }
        fs::create_dir_all(dir)?;
        let id = Self::generate(common_name)?;
        write_private(&cert_path, pem("CERTIFICATE", id.cert.as_ref()).as_bytes())?;
        match &id.key {
            PrivateKeyDer::Pkcs8(k) => write_private(&key_path, pem("PRIVATE KEY", k.secret_pkcs8_der()).as_bytes())?,
            _ => unreachable!("generate makes PKCS#8"),
        }
        Ok(id)
    }
}

fn pem(label: &str, der: &[u8]) -> String {
    use base64::Engine;
    let b64 = base64::engine::general_purpose::STANDARD.encode(der);
    let mut out = format!("-----BEGIN {label}-----\n");
    for chunk in b64.as_bytes().chunks(64) {
        out.push_str(std::str::from_utf8(chunk).unwrap());
        out.push('\n');
    }
    out.push_str(&format!("-----END {label}-----\n"));
    out
}

/// Writes a file only SYSTEM (and, in development, its owner) can read.
#[cfg(windows)]
pub fn write_private(path: &Path, bytes: &[u8]) -> Result<()> {
    let tmp = path.with_extension("tmp");
    let _ = fs::remove_file(&tmp);
    drop(fs::File::create(&tmp)?);
    // Closed to others before anything is in it.
    crate::win::protect_file(&tmp).with_context(|| format!("protecting {}", tmp.display()))?;
    let mut f = fs::OpenOptions::new().write(true).open(&tmp)?;
    f.write_all(bytes)?;
    f.sync_all()?;
    drop(f);
    fs::rename(&tmp, path)?;
    Ok(())
}

/// Writes a file only its owner can read.
#[cfg(unix)]
pub fn write_private(path: &Path, bytes: &[u8]) -> Result<()> {
    use std::os::unix::fs::OpenOptionsExt;
    let tmp = path.with_extension("tmp");
    let mut f = fs::OpenOptions::new().write(true).create(true).truncate(true).mode(0o600).open(&tmp)?;
    f.write_all(bytes)?;
    f.sync_all()?;
    fs::rename(&tmp, path)?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn fingerprint_is_sha256_hex() {
        // SHA-256("abc")
        assert_eq!(fingerprint(b"abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
        assert!(is_fingerprint(&fingerprint(b"x")));
        assert!(!is_fingerprint("ABC"));
    }

    #[test]
    fn identity_is_kept_between_runs_and_the_key_is_private() {
        let dir = tempfile::tempdir().unwrap();
        let a = Identity::load_or_create(dir.path(), "greenroom-lab-agent").unwrap();
        let b = Identity::load_or_create(dir.path(), "greenroom-lab-agent").unwrap();
        assert_eq!(a.fingerprint, b.fingerprint);
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            let mode = fs::metadata(dir.path().join("identity-key.pem")).unwrap().permissions().mode();
            assert_eq!(mode & 0o077, 0, "key readable by others: {mode:o}");
        }
    }

    #[test]
    fn two_identities_differ() {
        assert_ne!(Identity::generate("a").unwrap().fingerprint, Identity::generate("a").unwrap().fingerprint);
    }
}
