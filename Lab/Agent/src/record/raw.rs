//! The crash-safe copy of one stream: records appended one after another, each with its length and a CRC, so a file cut
//! short by a crash or a power cut reads up to the last whole record, and one damaged in the middle goes on at the next
//! record whose checksum is right.
//!
//! `u32 len | u32 crc32 | u8 kind | u64 t (agent clock, us) | data`, big endian; `len` covers kind, t and data.

use std::fs::File;
use std::io::{self, BufReader, Read, Seek, SeekFrom, Write};
use std::path::Path;

/// A `config` text (JSON) for a video stream.
pub const CONFIG: u8 = 0;
/// The media kinds are the wire's (`media::FrameKind`).
pub const KEY: u8 = 1;
pub const DELTA: u8 = 2;
pub const OPUS: u8 = 4;
/// One JSON object of `events.rec`.
pub const EVENT: u8 = 10;

const HEADER: u64 = 8;
const PREFIX: usize = 9;
const MAX_RECORD: u32 = 16 * 1024 * 1024;

pub fn crc32(parts: &[&[u8]]) -> u32 {
    static TABLE: std::sync::OnceLock<[u32; 256]> = std::sync::OnceLock::new();
    let table = TABLE.get_or_init(|| {
        let mut t = [0u32; 256];
        for (i, e) in t.iter_mut().enumerate() {
            let mut c = i as u32;
            for _ in 0..8 {
                c = if c & 1 == 1 { 0xEDB8_8320 ^ (c >> 1) } else { c >> 1 };
            }
            *e = c;
        }
        t
    });
    let mut c = !0u32;
    for p in parts {
        for b in *p {
            c = table[((c ^ u32::from(*b)) & 0xFF) as usize] ^ (c >> 8);
        }
    }
    !c
}

/// Appends records; a write that fails is cut back off, so what follows can still be read.
pub struct Writer {
    file: File,
    len: u64,
    dirty: bool,
}

impl Writer {
    pub fn create(path: &Path) -> io::Result<Writer> {
        Ok(Writer { file: super::private::create(path)?, len: 0, dirty: false })
    }

    pub fn append(&mut self, kind: u8, t: u64, data: &[u8], broken: bool) -> io::Result<()> {
        let mut prefix = [0u8; PREFIX];
        prefix[0] = kind;
        prefix[1..].copy_from_slice(&t.to_be_bytes());
        let mut head = [0u8; HEADER as usize];
        head[..4].copy_from_slice(&((PREFIX + data.len()) as u32).to_be_bytes());
        head[4..].copy_from_slice(&crc32(&[&prefix, data]).to_be_bytes());
        let wrote = (|| {
            self.file.write_all(&head)?;
            self.file.write_all(&prefix)?;
            // A test's full disk: part of the record lands, then the write fails.
            if broken {
                self.file.write_all(&data[..data.len() / 2])?;
                return Err(io::Error::new(io::ErrorKind::StorageFull, "no space left (test)"));
            }
            self.file.write_all(data)
        })();
        match wrote {
            Ok(()) => {
                self.len += HEADER + (PREFIX + data.len()) as u64;
                self.dirty = true;
                Ok(())
            }
            Err(e) => {
                let _ = self.file.set_len(self.len);
                let _ = self.file.seek(SeekFrom::Start(self.len));
                Err(e)
            }
        }
    }

    /// To the platter (`F_FULLFSYNC` on macOS), when something was written since the last time.
    pub fn sync(&mut self) {
        if std::mem::take(&mut self.dirty) && self.file.sync_data().is_err() {
            self.dirty = true;
        }
    }
}

/// How far `find` looks at a time.
const WINDOW: usize = 1 << 20;

fn known(kind: u8) -> bool {
    matches!(kind, CONFIG | KEY | DELTA | OPUS | EVENT)
}

/// The record at `at`, whole and with a right checksum: its bytes after the header.
fn record_at(r: &mut BufReader<File>, at: u64, len: u64) -> io::Result<Option<Vec<u8>>> {
    if at + HEADER + PREFIX as u64 > len {
        return Ok(None);
    }
    let mut head = [0u8; HEADER as usize];
    r.read_exact(&mut head)?;
    let n = u32::from_be_bytes(head[..4].try_into().unwrap());
    if (n as usize) < PREFIX || n > MAX_RECORD || at + HEADER + u64::from(n) > len {
        return Ok(None);
    }
    let mut body = vec![0u8; n as usize];
    r.read_exact(&mut body)?;
    Ok((crc32(&[&body]) == u32::from_be_bytes(head[4..].try_into().unwrap())).then_some(body))
}

/// Where the next good record starts, at `from` or after.
fn find(r: &mut BufReader<File>, mut from: u64, len: u64) -> io::Result<Option<u64>> {
    // Enough to tell a likely record before reading all of it: its length, its kind, and a time under 2^48 us.
    const LOOK: usize = HEADER as usize + 3;
    let mut window = vec![0u8; WINDOW + LOOK];
    while from + HEADER + PREFIX as u64 <= len {
        let n = window.len().min((len - from) as usize);
        r.seek(SeekFrom::Start(from))?;
        r.read_exact(&mut window[..n])?;
        for p in 0..n.saturating_sub(LOOK - 1) {
            let w = &window[p..p + LOOK];
            let claimed = u32::from_be_bytes(w[..4].try_into().unwrap());
            if claimed < PREFIX as u32 || claimed > MAX_RECORD || !known(w[8]) || w[9] != 0 || w[10] != 0 {
                continue;
            }
            let at = from + p as u64;
            r.seek(SeekFrom::Start(at))?;
            if record_at(r, at, len)?.is_some() {
                return Ok(Some(at));
            }
        }
        from += WINDOW as u64;
    }
    Ok(None)
}

/// Whether what is left from `at` is what a crash or a power cut leaves: one record not all there, or zeros.
fn torn_tail(r: &mut BufReader<File>, at: u64, len: u64) -> io::Result<bool> {
    r.seek(SeekFrom::Start(at))?;
    let left = len - at;
    if left < HEADER {
        return Ok(true);
    }
    let mut head = [0u8; HEADER as usize];
    r.read_exact(&mut head)?;
    let n = u32::from_be_bytes(head[..4].try_into().unwrap());
    if n as usize >= PREFIX && n <= MAX_RECORD {
        return Ok(left <= HEADER + u64::from(n));
    }
    let mut rest = head.to_vec();
    let mut buf = vec![0u8; 64 * 1024];
    loop {
        if rest.iter().any(|b| *b != 0) {
            return Ok(false);
        }
        let got = r.read(&mut buf)?;
        if got == 0 {
            return Ok(true);
        }
        rest = buf[..got].to_vec();
    }
}

/// One record as read back: where its data sits in the file.
pub struct Record {
    pub kind: u8,
    pub t: u64,
    pub offset: u64,
    pub data: Vec<u8>,
    /// Something before this one could not be read.
    pub after_gap: bool,
}

/// Every good record of a file, in order; a file that is not there is empty. True when something other than a torn
/// last record could not be read.
pub fn read(path: &Path, mut each: impl FnMut(Record)) -> io::Result<bool> {
    let file = match File::open(path) {
        Ok(f) => f,
        Err(e) if e.kind() == io::ErrorKind::NotFound => return Ok(false),
        Err(e) => return Err(e),
    };
    let len = file.metadata()?.len();
    let mut r = BufReader::with_capacity(1 << 20, file);
    let (mut at, mut gap, mut damaged) = (0u64, false, false);
    while at < len {
        if let Some(mut body) = record_at(&mut r, at, len)? {
            let kind = body[0];
            let t = u64::from_be_bytes(body[1..PREFIX].try_into().unwrap());
            let n = body.len() as u64;
            body.drain(..PREFIX);
            each(Record { kind, t, offset: at + HEADER + PREFIX as u64, data: body, after_gap: std::mem::take(&mut gap) });
            at += HEADER + n;
            continue;
        }
        match find(&mut r, at + 1, len)? {
            Some(next) => {
                (at, gap, damaged) = (next, true, true);
                r.seek(SeekFrom::Start(at))?;
            }
            None => {
                damaged |= !torn_tail(&mut r, at, len)?;
                break;
            }
        }
    }
    Ok(damaged)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn all(path: &Path) -> Vec<(u8, u64, Vec<u8>)> {
        let mut v = Vec::new();
        read(path, |r| v.push((r.kind, r.t, r.data))).unwrap();
        v
    }

    #[test]
    fn the_checksum_is_crc32() {
        assert_eq!(crc32(&[b"1234", b"56789"]), 0xCBF4_3926);
    }

    #[test]
    fn a_torn_tail_and_a_failed_write_lose_only_themselves() {
        let d = tempfile::tempdir().unwrap();
        let p = d.path().join("a.rec");
        let mut w = Writer::create(&p).unwrap();
        w.append(KEY, 1, b"first", false).unwrap();
        assert!(w.append(DELTA, 2, b"half of this lands", true).is_err());
        w.append(DELTA, 3, b"third", false).unwrap();
        assert_eq!(all(&p), [(KEY, 1, b"first".to_vec()), (DELTA, 3, b"third".to_vec())]);
        let bytes = std::fs::read(&p).unwrap();
        for cut in [1, 3, 10] {
            std::fs::write(&p, &bytes[..bytes.len() - cut]).unwrap();
            assert_eq!(all(&p).len(), 1, "cut by {cut}");
        }
        let mut damaged = bytes.clone();
        *damaged.last_mut().unwrap() ^= 1;
        std::fs::write(&p, damaged).unwrap();
        assert_eq!(all(&p).len(), 1);
        assert!(!read(&p, |_| {}).unwrap(), "a bad last record is a torn tail");
        let mut zeros = bytes.clone();
        zeros.extend([0; 5000]);
        std::fs::write(&p, zeros).unwrap();
        assert!(!read(&p, |_| {}).unwrap());
        assert!(all(&d.path().join("none")).is_empty());
    }

    #[test]
    fn damage_in_the_middle_is_told_and_what_follows_is_read() {
        let d = tempfile::tempdir().unwrap();
        let p = d.path().join("a.rec");
        let mut w = Writer::create(&p).unwrap();
        for i in 0..6u64 {
            w.append(OPUS, i, &[i as u8; 300_000], false).unwrap();
        }
        let good = std::fs::read(&p).unwrap();
        let one = good.len() / 6;
        // A flipped byte, a destroyed length, and a stretch over two records' seam.
        for (from, n, lost) in [(one + 100, 1, vec![1]), (2 * one, 4, vec![2]), (3 * one - 10, 40, vec![2, 3])] {
            let mut bad = good.clone();
            bad[from..from + n].iter_mut().for_each(|b| *b ^= 0xA5);
            std::fs::write(&p, bad).unwrap();
            let (mut seen, mut gaps) = (Vec::new(), 0);
            assert!(read(&p, |r| {
                seen.push(r.t);
                gaps += u32::from(r.after_gap);
            })
            .unwrap());
            assert_eq!(seen, (0..6).filter(|i| !lost.contains(i)).collect::<Vec<u64>>(), "{from}");
            assert_eq!(gaps, 1);
        }
        // Rubbish at the end that no single record explains.
        let mut bad = good.clone();
        bad.extend([0xFF; 100]);
        std::fs::write(&p, bad).unwrap();
        assert!(read(&p, |_| {}).unwrap());
    }
}
