//! A small MP4 writer for what a recording holds: H.264 access units as they came from the encoder (length-prefixed, no
//! B-frames) and AAC-LC. `moov` comes first, so a browser starts playing at once. Nothing is re-encoded.
//!
//! A screen that changes size mid-take gets one sample description per size, and its parameter sets again in front of
//! each of its key frames, so a player that only reads the first description still decodes.

use std::fs::File;
use std::io::{self, BufWriter, Read, Seek, SeekFrom, Write};
use std::path::Path;

use crate::media;

pub const VIDEO_SCALE: u64 = 90_000;
pub const AUDIO_SCALE: u64 = 48_000;
pub const AAC_FRAME: u64 = 1024;
const MOVIE_SCALE: u64 = 1000;

#[derive(Debug, Clone, PartialEq)]
pub struct VideoConfig {
    pub width: u32,
    pub height: u32,
    pub avcc: Vec<u8>,
}

#[derive(Debug, Clone, Copy)]
pub struct VideoSample {
    /// Microseconds after the take's zero.
    pub at_us: u64,
    pub offset: u64,
    pub len: u32,
    pub key: bool,
    pub config: usize,
}

pub struct Video {
    pub source: File,
    pub configs: Vec<VideoConfig>,
    pub samples: Vec<VideoSample>,
}

pub struct Audio {
    pub source: File,
    pub channels: u16,
    /// Samples at the start that are the encoder's own and are not to be heard.
    pub priming: u32,
    /// `(offset, length)` of each AAC access unit.
    pub samples: Vec<(u64, u32)>,
}

/// Presentation ticks: the first picture is held from zero, and each next one is after the one before.
pub fn video_ticks(at_us: &[u64]) -> Vec<u64> {
    let mut out: Vec<u64> = Vec::with_capacity(at_us.len());
    for (i, us) in at_us.iter().enumerate() {
        let t = if i == 0 { 0 } else { (us * VIDEO_SCALE / 1_000_000).max(out[i - 1] + 1) };
        out.push(t);
    }
    out
}

struct Chunk {
    track: usize,
    start_us: u64,
    first: usize,
    count: usize,
    description: u32,
    bytes: u64,
}

struct Track {
    video: bool,
    sizes: Vec<u32>,
    /// `(count, duration)` runs.
    durations: Vec<(u32, u32)>,
    keys: Vec<u32>,
    media_duration: u64,
}

fn run_length(durations: impl Iterator<Item = u32>) -> Vec<(u32, u32)> {
    let mut runs: Vec<(u32, u32)> = Vec::new();
    for d in durations {
        match runs.last_mut() {
            Some(r) if r.1 == d => r.0 += 1,
            _ => runs.push((1, d)),
        }
    }
    runs
}

/// The parameter sets of an `avcC`, length-prefixed as samples are (4 bytes only, which is what the encoders write).
fn in_band(avcc: &[u8]) -> Vec<u8> {
    let mut out = Vec::new();
    if let Some(c) = media::parse_avcc(avcc).filter(|_| avcc.len() > 4 && avcc[4] & 3 == 3) {
        for set in c.sps.iter().chain(&c.pps) {
            out.extend((set.len() as u32).to_be_bytes());
            out.extend(set);
        }
    }
    out
}

/// Writes `path` with what there is of the two, `duration_us` long.
pub fn write(path: &Path, mut video: Option<Video>, mut audio: Option<Audio>, duration_us: u64) -> io::Result<()> {
    let mut tracks: Vec<Track> = Vec::new();
    let mut chunks: Vec<Chunk> = Vec::new();
    let mut prefixes: Vec<Vec<u8>> = Vec::new();
    if let Some(v) = &video {
        if v.configs.len() > 1 {
            prefixes = v.configs.iter().map(|c| in_band(&c.avcc)).collect();
        }
        let ticks = video_ticks(&v.samples.iter().map(|s| s.at_us).collect::<Vec<_>>());
        let end = (duration_us * VIDEO_SCALE / 1_000_000).max(ticks.last().map_or(0, |t| t + 1));
        let size = |s: &VideoSample| s.len + if s.key { prefixes.get(s.config).map_or(0, |p| p.len() as u32) } else { 0 };
        tracks.push(Track {
            video: true,
            sizes: v.samples.iter().map(size).collect(),
            durations: run_length((0..ticks.len()).map(|i| (ticks.get(i + 1).copied().unwrap_or(end) - ticks[i]) as u32)),
            keys: v.samples.iter().enumerate().filter(|(_, s)| s.key).map(|(i, _)| i as u32 + 1).collect(),
            media_duration: end,
        });
        for (i, s) in v.samples.iter().enumerate() {
            let at = ticks[i] * 1_000_000 / VIDEO_SCALE;
            let description = s.config as u32 + 1;
            match chunks.last_mut() {
                Some(c) if c.description == description && at / 1_000_000 == c.start_us / 1_000_000 => {
                    c.count += 1;
                    c.bytes += u64::from(size(s));
                }
                _ => chunks.push(Chunk { track: tracks.len() - 1, start_us: at, first: i, count: 1, description, bytes: u64::from(size(s)) }),
            }
        }
    }
    if let Some(a) = &audio {
        let n = a.samples.len();
        tracks.push(Track { video: false, sizes: a.samples.iter().map(|s| s.1).collect(), durations: run_length((0..n).map(|_| AAC_FRAME as u32)), keys: Vec::new(), media_duration: n as u64 * AAC_FRAME });
        let per_chunk = (AUDIO_SCALE / AAC_FRAME) as usize;
        for (n, part) in a.samples.chunks(per_chunk).enumerate() {
            let first = n * per_chunk;
            chunks.push(Chunk { track: tracks.len() - 1, start_us: first as u64 * AAC_FRAME * 1_000_000 / AUDIO_SCALE, first, count: part.len(), description: 1, bytes: part.iter().map(|s| u64::from(s.1)).sum() });
        }
    }
    if tracks.iter().all(|t| t.sizes.is_empty()) {
        return Err(io::Error::new(io::ErrorKind::InvalidData, "nothing to write"));
    }
    chunks.sort_by_key(|c| (c.start_us, c.track));

    let data: u64 = chunks.iter().map(|c| c.bytes).sum();
    let wide = data > u64::from(u32::MAX) - (64 << 20);
    let ftyp = atom(b"ftyp", &[&b"isom"[..], &512u32.to_be_bytes(), b"isomiso2avc1mp41"].concat());
    let mdat_head: u64 = if wide { 16 } else { 8 };
    let head = |first_byte: u64| moov(&tracks, &chunks, video.as_ref().map(|v| &v.configs[..]), audio.as_ref().map(|a| (a.channels, a.priming)), duration_us, wide, first_byte);
    let start = ftyp.len() as u64 + head(0).len() as u64 + mdat_head;
    let moov = head(start);

    let mut out = BufWriter::with_capacity(1 << 20, super::private::create(path)?);
    out.write_all(&ftyp)?;
    out.write_all(&moov)?;
    if wide {
        out.write_all(&1u32.to_be_bytes())?;
        out.write_all(b"mdat")?;
        out.write_all(&(data + 16).to_be_bytes())?;
    } else {
        out.write_all(&(data as u32 + 8).to_be_bytes())?;
        out.write_all(b"mdat")?;
    }
    let mut buf = Vec::new();
    for c in &chunks {
        for i in c.first..c.first + c.count {
            let (source, offset, len, prefix) = match (tracks[c.track].video, video.as_mut(), audio.as_mut()) {
                (true, Some(v), _) => {
                    let s = v.samples[i];
                    (&mut v.source, s.offset, s.len, s.key.then(|| prefixes.get(s.config)).flatten())
                }
                (false, _, Some(a)) => (&mut a.source, a.samples[i].0, a.samples[i].1, None),
                _ => unreachable!("a chunk of a track that is there"),
            };
            if let Some(p) = prefix {
                out.write_all(p)?;
            }
            buf.resize(len as usize, 0);
            source.seek(SeekFrom::Start(offset))?;
            source.read_exact(&mut buf)?;
            out.write_all(&buf)?;
        }
    }
    out.into_inner().map_err(|e| e.into_error())?.sync_all()
}

fn atom(name: &[u8; 4], body: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(body.len() + 8);
    out.extend((body.len() as u32 + 8).to_be_bytes());
    out.extend(name);
    out.extend(body);
    out
}

/// An atom with a version and flags.
fn full(name: &[u8; 4], version: u8, flags: u32, body: &[u8]) -> Vec<u8> {
    atom(name, &[&(u32::from(version) << 24 | flags).to_be_bytes()[..], body].concat())
}

fn words(values: &[u32]) -> Vec<u8> {
    values.iter().flat_map(|v| v.to_be_bytes()).collect()
}

const MATRIX: [u32; 9] = [0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x4000_0000];

#[allow(clippy::too_many_arguments)]
fn moov(tracks: &[Track], chunks: &[Chunk], configs: Option<&[VideoConfig]>, audio: Option<(u16, u32)>, duration_us: u64, wide: bool, first_byte: u64) -> Vec<u8> {
    let duration = (duration_us / 1000) as u32;
    let mut mvhd = words(&[0, 0, MOVIE_SCALE as u32, duration, 0x10000]);
    mvhd.extend([1, 0]);
    mvhd.extend([0; 10]);
    mvhd.extend(words(&MATRIX));
    mvhd.extend([0; 24]);
    mvhd.extend((tracks.len() as u32 + 1).to_be_bytes());
    let mut body = full(b"mvhd", 0, 0, &mvhd);

    let mut offsets: Vec<Vec<u64>> = tracks.iter().map(|_| Vec::new()).collect();
    let mut at = first_byte;
    for c in chunks {
        offsets[c.track].push(at);
        at += c.bytes;
    }

    for (n, t) in tracks.iter().enumerate() {
        let (width, height) = configs.filter(|_| t.video).map_or((0, 0), |c| (c[0].width, c[0].height));
        let mut tkhd = words(&[0, 0, n as u32 + 1, 0, duration, 0, 0]);
        tkhd.extend([0, 0, 0, 0]); // layer, group
        tkhd.extend(if t.video { [0, 0, 0, 0] } else { [1, 0, 0, 0] }); // volume
        tkhd.extend(words(&MATRIX));
        tkhd.extend(words(&[width << 16, height << 16]));
        let mut trak = full(b"tkhd", 0, 3, &tkhd);

        if let (false, Some((_, priming))) = (t.video, audio) {
            let elst = words(&[1, duration, priming, 0x10000]);
            trak.extend(atom(b"edts", &full(b"elst", 0, 0, &elst)));
        }

        let scale = if t.video { VIDEO_SCALE } else { AUDIO_SCALE };
        let mut mdhd = words(&[0, 0, scale as u32, t.media_duration as u32]);
        mdhd.extend([0x55, 0xC4, 0, 0]); // "und"
        let mut mdia = full(b"mdhd", 0, 0, &mdhd);
        let mut hdlr = words(&[0]);
        hdlr.extend(if t.video { b"vide" } else { b"soun" });
        hdlr.extend([0; 12]);
        hdlr.push(0);
        mdia.extend(full(b"hdlr", 0, 0, &hdlr));

        let mut minf = if t.video { full(b"vmhd", 0, 1, &[0; 8]) } else { full(b"smhd", 0, 0, &[0; 4]) };
        let dref = [words(&[1]), full(b"url ", 0, 1, &[])].concat();
        minf.extend(atom(b"dinf", &full(b"dref", 0, 0, &dref)));

        let entries: Vec<Vec<u8>> = match (t.video, configs, audio) {
            (true, Some(c), _) => c.iter().map(avc1).collect(),
            (false, _, Some((channels, _))) => vec![mp4a(channels)],
            _ => Vec::new(),
        };
        let mut stbl = full(b"stsd", 0, 0, &[words(&[entries.len() as u32]), entries.concat()].concat());
        let mut stts = words(&[t.durations.len() as u32]);
        for (count, d) in &t.durations {
            stts.extend(words(&[*count, *d]));
        }
        stbl.extend(full(b"stts", 0, 0, &stts));
        if t.video {
            stbl.extend(full(b"stss", 0, 0, &[words(&[t.keys.len() as u32]), words(&t.keys)].concat()));
        }
        let mine: Vec<&Chunk> = chunks.iter().filter(|c| c.track == n).collect();
        let mut runs: Vec<[u32; 3]> = Vec::new();
        for (i, c) in mine.iter().enumerate() {
            if runs.last().is_none_or(|r| r[1] != c.count as u32 || r[2] != c.description) {
                runs.push([i as u32 + 1, c.count as u32, c.description]);
            }
        }
        stbl.extend(full(b"stsc", 0, 0, &[words(&[runs.len() as u32]), words(&runs.concat())].concat()));
        stbl.extend(full(b"stsz", 0, 0, &[words(&[0, t.sizes.len() as u32]), words(&t.sizes)].concat()));
        let count = words(&[offsets[n].len() as u32]);
        stbl.extend(if wide {
            full(b"co64", 0, 0, &[count, offsets[n].iter().flat_map(|o| o.to_be_bytes()).collect()].concat())
        } else {
            full(b"stco", 0, 0, &[count, words(&offsets[n].iter().map(|o| *o as u32).collect::<Vec<_>>())].concat())
        });
        minf.extend(atom(b"stbl", &stbl));
        mdia.extend(atom(b"minf", &minf));
        trak.extend(atom(b"mdia", &mdia));
        body.extend(atom(b"trak", &trak));
    }
    atom(b"moov", &body)
}

fn avc1(c: &VideoConfig) -> Vec<u8> {
    let mut e = vec![0; 6];
    e.extend(1u16.to_be_bytes()); // data reference
    e.extend([0; 16]);
    e.extend((c.width as u16).to_be_bytes());
    e.extend((c.height as u16).to_be_bytes());
    e.extend(words(&[0x0048_0000, 0x0048_0000, 0]));
    e.extend(1u16.to_be_bytes()); // frames per sample
    e.extend([0; 32]); // compressor name
    e.extend([0, 24, 0xFF, 0xFF]);
    e.extend(atom(b"avcC", &c.avcc));
    // Square pixels, said outright: with two sizes in a file a player would otherwise work a shape out of the track's.
    e.extend(atom(b"pasp", &words(&[1, 1])));
    atom(b"avc1", &e)
}

fn mp4a(channels: u16) -> Vec<u8> {
    let mut e = vec![0; 6];
    e.extend(1u16.to_be_bytes());
    e.extend([0; 8]);
    e.extend(channels.to_be_bytes());
    e.extend(16u16.to_be_bytes());
    e.extend([0; 4]);
    e.extend(((AUDIO_SCALE as u32) << 16).to_be_bytes());
    // AAC-LC, 48 kHz (index 3), the channel count.
    let asc = [0x11, 0x80 | (channels as u8) << 3];
    let mut dsi = vec![0x05, asc.len() as u8];
    dsi.extend(asc);
    let mut dcd = vec![0x40, 0x15, 0, 0, 0];
    dcd.extend(words(&[128_000, 128_000]));
    dcd.extend(&dsi);
    let mut es = vec![0, 0, 0, 0x04, dcd.len() as u8];
    es.extend(&dcd);
    es.extend([0x06, 1, 2]);
    let mut descriptor = vec![0x03, es.len() as u8];
    descriptor.extend(es);
    e.extend(full(b"esds", 0, 0, &descriptor));
    atom(b"mp4a", &e)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_first_picture_starts_at_zero_and_none_goes_back() {
        assert_eq!(video_ticks(&[400_000, 500_000, 500_000, 450_000, 1_000_000]), [0, 45_000, 45_001, 45_002, 90_000]);
        assert!(video_ticks(&[]).is_empty());
    }

    #[test]
    fn nothing_to_write_is_refused() {
        let d = tempfile::tempdir().unwrap();
        assert!(write(&d.path().join("x.mp4"), None, None, 1_000_000).is_err());
    }
}
