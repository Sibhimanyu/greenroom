//! The release Mac's signing tool (docs/specs/lab-admin.md LA16), run by `Lab/scripts/release-agent.sh`.
//!
//!   lab_sign new <file>        makes a release key: the private half into <file> (0600, must not exist), the public
//!                              half printed, to be put into `src/release_sig.rs`.
//!   lab_sign sign <archive>    reads the private half on standard input, writes <archive>.sig, and checks it with the
//!                              public keys built into the agent.
//!
//! The private key is never an argument and never printed.

use std::io::{Read, Write};
use std::path::Path;

use base64::engine::general_purpose::STANDARD;
use base64::Engine;
use labagent::release_sig;
use ring::signature::{Ed25519KeyPair, KeyPair};
use sha2::{Digest, Sha256};

const SPKI: [u8; 12] = [0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00];

fn new(file: &str) -> Result<(), String> {
    let der = Ed25519KeyPair::generate_pkcs8(&ring::rand::SystemRandom::new()).map_err(|_| "no key could be made")?;
    let pair = Ed25519KeyPair::from_pkcs8(der.as_ref()).map_err(|_| "no key could be made")?;
    let mut options = std::fs::OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    std::os::unix::fs::OpenOptionsExt::mode(&mut options, 0o600);
    let mut out = options.open(file).map_err(|e| format!("{file}: {e}"))?;
    out.write_all(STANDARD.encode(der.as_ref()).as_bytes()).map_err(|e| e.to_string())?;
    println!("public half, for RELEASE_KEY: {}", STANDARD.encode([&SPKI[..], pair.public_key().as_ref()].concat()));
    Ok(())
}

fn sign(archive: &str) -> Result<(), String> {
    let name = Path::new(archive).file_name().and_then(|n| n.to_str()).ok_or("no file name")?;
    let (platform, version) = release_sig::of_archive(name).ok_or("that is not a release archive's name")?;
    let keys = release_sig::accepted();
    if keys.is_empty() {
        return Err("RELEASE_KEY is empty, so nothing could check the signature".into());
    }
    let mut private = String::new();
    std::io::stdin().read_to_string(&mut private).map_err(|e| e.to_string())?;
    let sha256 = hex::encode(Sha256::digest(std::fs::read(archive).map_err(|e| format!("{archive}: {e}"))?));
    let statement = release_sig::statement(platform, version, &sha256);
    let signature = release_sig::sign(&private, &statement).ok_or("no private key on standard input")?;
    if !release_sig::signed(&keys, &statement, &signature) {
        return Err("the signature does not check with the agent's public keys: this is not the release key".into());
    }
    std::fs::write(format!("{archive}{}", release_sig::SUFFIX), format!("{signature}\n")).map_err(|e| e.to_string())?;
    println!("signed {name}: {platform} {version}");
    Ok(())
}

fn main() {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let done = match args.iter().map(String::as_str).collect::<Vec<_>>()[..] {
        ["new", file] => new(file),
        ["sign", archive] => sign(archive),
        _ => Err("usage: lab_sign new <file> | lab_sign sign <archive>".into()),
    };
    if let Err(why) = done {
        eprintln!("lab_sign: {why}");
        std::process::exit(1);
    }
}
