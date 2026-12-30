//! The trust store: the certificate fingerprints this side has paired with. On the agent these are
//! hosts; the reference host client keeps the agent's the same way. One small JSON file, written
//! atomically and readable only by its owner (root, when the agent runs as the service).

use std::fs;
use std::path::{Path, PathBuf};

use anyhow::Result;
use serde::{Deserialize, Serialize};

use crate::identity::write_private;

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Eq)]
pub struct TrustedPeer {
    /// Lowercase hex SHA-256 of the peer's certificate.
    pub fingerprint: String,
    /// The peer's opaque id (the host's `host_id`, the agent's `device_id`).
    pub id: String,
    pub name: String,
    /// Unix seconds.
    pub paired_at: u64,
}

#[derive(Serialize, Deserialize, Default)]
struct File {
    v: u32,
    peers: Vec<TrustedPeer>,
}

#[derive(Debug, Clone)]
pub struct TrustStore {
    path: PathBuf,
    peers: Vec<TrustedPeer>,
}

impl TrustStore {
    /// A missing file is an empty store.
    pub fn load(path: &Path) -> Result<TrustStore> {
        let peers = match fs::read(path) {
            Ok(bytes) => serde_json::from_slice::<File>(&bytes)?.peers,
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Vec::new(),
            Err(e) => return Err(e.into()),
        };
        Ok(TrustStore { path: path.to_path_buf(), peers })
    }

    /// A store holding this one peer (`run --this-mac`): the file at `path` is never read.
    pub fn only(path: &Path, peer: TrustedPeer) -> TrustStore {
        TrustStore { path: path.to_path_buf(), peers: vec![peer] }
    }

    pub fn save(&self) -> Result<()> {
        if let Some(dir) = self.path.parent() {
            fs::create_dir_all(dir)?;
        }
        let file = File { v: 1, peers: self.peers.clone() };
        write_private(&self.path, &serde_json::to_vec_pretty(&file)?)
    }

    pub fn peers(&self) -> &[TrustedPeer] {
        &self.peers
    }

    pub fn contains(&self, fingerprint: &str) -> bool {
        self.peers.iter().any(|p| p.fingerprint == fingerprint)
    }

    pub fn get(&self, fingerprint: &str) -> Option<&TrustedPeer> {
        self.peers.iter().find(|p| p.fingerprint == fingerprint)
    }

    /// Adds a peer; a peer with the same id or fingerprint is replaced (re-pairing).
    pub fn add(&mut self, peer: TrustedPeer) {
        self.peers.retain(|p| p.fingerprint != peer.fingerprint && p.id != peer.id);
        self.peers.push(peer);
    }

    /// Removes every peer whose fingerprint, id or name equals `query`; returns what went.
    pub fn remove(&mut self, query: &str) -> Vec<TrustedPeer> {
        let (gone, kept): (Vec<_>, Vec<_>) =
            self.peers.drain(..).partition(|p| p.fingerprint == query || p.id == query || p.name == query);
        self.peers = kept;
        gone
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn peer(fp: &str, id: &str, name: &str) -> TrustedPeer {
        TrustedPeer { fingerprint: fp.into(), id: id.into(), name: name.into(), paired_at: 1 }
    }

    #[test]
    fn missing_file_is_empty_and_save_load_roundtrips() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("sub").join("trust.json");
        let mut s = TrustStore::load(&path).unwrap();
        assert!(s.peers().is_empty());
        s.add(peer("aa", "h1", "Control room"));
        s.save().unwrap();
        let again = TrustStore::load(&path).unwrap();
        assert!(again.contains("aa"));
        assert_eq!(again.get("aa").unwrap().name, "Control room");
    }

    #[test]
    fn repairing_replaces_instead_of_duplicating() {
        let mut s = TrustStore::load(Path::new("/nonexistent/x.json")).unwrap();
        s.add(peer("aa", "h1", "Old"));
        s.add(peer("bb", "h1", "New key, same host"));
        assert_eq!(s.peers().len(), 1);
        assert!(!s.contains("aa") && s.contains("bb"));
    }

    #[test]
    fn remove_matches_name_id_or_fingerprint() {
        let mut s = TrustStore::load(Path::new("/nonexistent/x.json")).unwrap();
        s.add(peer("aa", "h1", "Room A"));
        s.add(peer("bb", "h2", "Room B"));
        assert_eq!(s.remove("Room A").len(), 1);
        assert_eq!(s.remove("h2").len(), 1);
        assert!(s.remove("nobody").is_empty());
        assert!(s.peers().is_empty());
    }

    #[cfg(unix)]
    #[test]
    fn trust_file_is_owner_only() {
        use std::os::unix::fs::PermissionsExt;
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("trust.json");
        let mut s = TrustStore::load(&path).unwrap();
        s.add(peer("aa", "h", "n"));
        s.save().unwrap();
        assert_eq!(fs::metadata(&path).unwrap().permissions().mode() & 0o077, 0);
    }
}
