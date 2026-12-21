//! Media framing. The agent's pictures and audio go out in exactly the frame format of
//! `WifiCamWire` (App/WifiCam/WifiCamWire.swift), so the host's `WifiCamDecoder` and `WifiMicIngest`
//! decode them with no new code:
//!
//! * binary message = 9-byte header + payload. Byte 0 the kind, bytes 1 to 8 the capture time in
//!   microseconds as an unsigned 64-bit big-endian number (here: on the agent's monotonic clock).
//! * kinds: 1 H.264 key frame, 2 H.264 delta frame, 3 JPEG (unused here), 4 Opus, 5 PCM16.
//! * H.264 payloads are length-prefixed NAL units (AVCC, not Annex B); the prefix size comes from the
//!   `avcC` record in the `config` text message.
//! * audio: one Opus packet per message (20 ms, 48 kHz mono) or 16-bit little-endian mono PCM.
//! * text messages are the phone page's: `config`, `audio`, `audioOff`, `keyframe`, `restart`,
//!   `ping`, `pong`, `note`, `bye`.
//!
//! The encoding itself is done by the session helper; this module only frames what it hands over.

use base64::Engine;
use serde::{Deserialize, Serialize};

/// WifiCamWire.FrameHeader.payloadOffset
pub const HEADER_LEN: usize = 9;
/// 20 ms Opus blocks at 48 kHz mono (PhoneMicRules.rate).
pub const OPUS_RATE: u32 = 48_000;
pub const OPUS_BLOCK_MS: u32 = 20;

/// WifiCamWire.FrameKind
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum FrameKind {
    H264Key = 1,
    H264Delta = 2,
    Jpeg = 3,
    Opus = 4,
    Pcm16 = 5,
}

impl FrameKind {
    pub fn from_u8(b: u8) -> Option<FrameKind> {
        Some(match b {
            1 => FrameKind::H264Key,
            2 => FrameKind::H264Delta,
            3 => FrameKind::Jpeg,
            4 => FrameKind::Opus,
            5 => FrameKind::Pcm16,
            _ => return None,
        })
    }
    pub fn is_audio(self) -> bool {
        matches!(self, FrameKind::Opus | FrameKind::Pcm16)
    }
    pub fn is_video(self) -> bool {
        !self.is_audio()
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct FrameHeader {
    pub kind: FrameKind,
    pub timestamp_us: u64,
}

/// WifiCamWire.frameHeaderBytes
pub fn header_bytes(kind: FrameKind, timestamp_us: u64) -> [u8; HEADER_LEN] {
    let mut h = [0u8; HEADER_LEN];
    h[0] = kind as u8;
    h[1..].copy_from_slice(&timestamp_us.to_be_bytes());
    h
}

/// WifiCamWire.parseFrameHeader: needs MORE than 9 bytes (an empty payload is refused).
pub fn parse_header(data: &[u8]) -> Option<FrameHeader> {
    if data.len() <= HEADER_LEN {
        return None;
    }
    let kind = FrameKind::from_u8(data[0])?;
    let mut t = [0u8; 8];
    t.copy_from_slice(&data[1..9]);
    Some(FrameHeader { kind, timestamp_us: u64::from_be_bytes(t) })
}

pub fn encode_frame(kind: FrameKind, timestamp_us: u64, payload: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(HEADER_LEN + payload.len());
    out.extend_from_slice(&header_bytes(kind, timestamp_us));
    out.extend_from_slice(payload);
    out
}

/// The `avcC` pieces: WifiCamWire.AVCConfig.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AvcConfig {
    pub sps: Vec<Vec<u8>>,
    pub pps: Vec<Vec<u8>>,
    pub nal_length_size: usize,
}

/// WifiCamWire.parseAVCC
pub fn parse_avcc(b: &[u8]) -> Option<AvcConfig> {
    if b.len() < 7 || b[0] != 1 {
        return None;
    }
    let nal_length_size = (b[4] & 0x03) as usize + 1;
    let mut pos = 5usize;
    fn read_sets(b: &[u8], pos: &mut usize, count: usize) -> Option<Vec<Vec<u8>>> {
        let mut out = Vec::new();
        for _ in 0..count {
            if *pos + 2 > b.len() {
                return None;
            }
            let n = ((b[*pos] as usize) << 8) | b[*pos + 1] as usize;
            *pos += 2;
            if n == 0 || *pos + n > b.len() {
                return None;
            }
            out.push(b[*pos..*pos + n].to_vec());
            *pos += n;
        }
        Some(out)
    }
    let sps_count = (b[pos] & 0x1F) as usize;
    pos += 1;
    let sps = read_sets(b, &mut pos, sps_count)?;
    if sps.is_empty() || pos >= b.len() {
        return None;
    }
    let pps_count = b[pos] as usize;
    pos += 1;
    let pps = read_sets(b, &mut pos, pps_count)?;
    if pps.is_empty() {
        return None;
    }
    Some(AvcConfig { sps, pps, nal_length_size })
}

/// Builds the AVCDecoderConfigurationRecord the helper's SPS/PPS go into (inverse of `parse_avcc`).
/// `sps[0]` must be a NAL unit with its header byte (profile/compat/level are bytes 1..4).
pub fn build_avcc(sps: &[Vec<u8>], pps: &[Vec<u8>], nal_length_size: usize) -> Option<Vec<u8>> {
    let first = sps.first()?;
    if first.len() < 4 || pps.is_empty() || sps.len() > 31 || pps.len() > 255 || !(1..=4).contains(&nal_length_size) {
        return None;
    }
    let mut out = vec![1, first[1], first[2], first[3], 0xFC | (nal_length_size as u8 - 1), 0xE0 | sps.len() as u8];
    for s in sps {
        out.extend_from_slice(&(s.len() as u16).to_be_bytes());
        out.extend_from_slice(s);
    }
    out.push(pps.len() as u8);
    for p in pps {
        out.extend_from_slice(&(p.len() as u16).to_be_bytes());
        out.extend_from_slice(p);
    }
    Some(out)
}

/// Text messages on a media stream, the same as the phone page's (`WifiCamWire.PhoneMessage` and the
/// replies the Mac sends it). `description` is the avcC record, base64.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
#[serde(tag = "type")]
pub enum MediaText {
    /// Agent to host, before the first video frame and again after any encoder restart.
    #[serde(rename = "config")]
    Config { codec: String, width: u32, height: u32, description: String },
    /// Agent to host, before the first audio block.
    #[serde(rename = "audio")]
    Audio { codec: String, rate: u32, channels: u32 },
    /// Agent to host: this source has nothing to send (`denied`, `unsupported`, `none`).
    #[serde(rename = "audioOff")]
    AudioOff { reason: String },
    /// Host to agent: send a key frame now.
    #[serde(rename = "keyframe")]
    Keyframe {},
    /// Host to agent: rebuild the encoder and start from a key frame.
    #[serde(rename = "restart")]
    Restart {},
    #[serde(rename = "ping")]
    Ping {},
    #[serde(rename = "pong")]
    Pong {},
    #[serde(rename = "note")]
    Note { text: String },
    #[serde(rename = "bye")]
    Bye { reason: String },
}

impl MediaText {
    pub fn config(codec: &str, width: u32, height: u32, avcc: &[u8]) -> MediaText {
        MediaText::Config {
            codec: codec.into(),
            width,
            height,
            description: base64::engine::general_purpose::STANDARD.encode(avcc),
        }
    }
    pub fn opus_audio() -> MediaText {
        MediaText::Audio { codec: "opus".into(), rate: OPUS_RATE, channels: 1 }
    }
    pub fn to_json(&self) -> String {
        serde_json::to_string(self).expect("media text serialises")
    }
    pub fn from_json(s: &str) -> Option<MediaText> {
        serde_json::from_str(s).ok()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn header_matches_wifi_cam_wire_byte_for_byte() {
        // kind 2, timestamp 0x0102030405060708 big-endian
        let h = header_bytes(FrameKind::H264Delta, 0x0102_0304_0506_0708);
        assert_eq!(h, [2, 1, 2, 3, 4, 5, 6, 7, 8]);
        let f = encode_frame(FrameKind::Opus, 1_000_000, &[0xAA, 0xBB]);
        assert_eq!(f.len(), 11);
        assert_eq!(parse_header(&f), Some(FrameHeader { kind: FrameKind::Opus, timestamp_us: 1_000_000 }));
        assert_eq!(&f[HEADER_LEN..], &[0xAA, 0xBB]);
    }

    #[test]
    fn header_parse_refuses_short_empty_and_unknown_kind() {
        assert!(parse_header(&[1, 0, 0, 0, 0, 0, 0, 0, 0]).is_none()); // exactly 9: no payload
        assert!(parse_header(&[9, 0, 0, 0, 0, 0, 0, 0, 0, 1]).is_none());
        assert!(parse_header(&[]).is_none());
    }

    #[test]
    fn kind_numbers_are_the_swift_raw_values() {
        assert_eq!(FrameKind::H264Key as u8, 1);
        assert_eq!(FrameKind::H264Delta as u8, 2);
        assert_eq!(FrameKind::Jpeg as u8, 3);
        assert_eq!(FrameKind::Opus as u8, 4);
        assert_eq!(FrameKind::Pcm16 as u8, 5);
        assert!(FrameKind::Opus.is_audio() && FrameKind::H264Key.is_video());
    }

    #[test]
    fn avcc_roundtrips_and_rejects_garbage() {
        let sps = vec![vec![0x67, 0x64, 0x00, 0x1F, 0xAC]];
        let pps = vec![vec![0x68, 0xEE, 0x3C, 0x80]];
        let rec = build_avcc(&sps, &pps, 4).unwrap();
        let cfg = parse_avcc(&rec).unwrap();
        assert_eq!(cfg, AvcConfig { sps, pps, nal_length_size: 4 });
        assert!(parse_avcc(&[]).is_none());
        assert!(parse_avcc(&[2, 0, 0, 0, 0xFF, 0xE1, 0, 0]).is_none());
        assert!(build_avcc(&[], &[vec![1]], 4).is_none());
    }

    #[test]
    fn config_text_matches_the_phone_page_shape() {
        let m = MediaText::config("avc1.64001f", 1920, 1080, &[1, 2, 3]);
        let v: serde_json::Value = serde_json::from_str(&m.to_json()).unwrap();
        assert_eq!(v["type"], "config");
        assert_eq!(v["description"], "AQID");
        assert_eq!(MediaText::from_json(r#"{"type":"keyframe"}"#), Some(MediaText::Keyframe {}));
        assert_eq!(MediaText::from_json(r#"{"type":"audio","codec":"opus","rate":48000,"channels":1}"#), Some(MediaText::opus_audio()));
        assert_eq!(MediaText::Keyframe {}.to_json(), r#"{"type":"keyframe"}"#);
    }
}
