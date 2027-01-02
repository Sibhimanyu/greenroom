//! Audio that is not tied to Windows: 20 ms Opus blocks out (the Swift helper's `OpusBlocker` and `OpusEncoder`),
//! and the talk-back packets in (decode, then a small jitter buffer in front of the speaker).

use std::collections::VecDeque;

use ropus::{Application, Bitrate, Channels, DecodeMode, Decoder, Encoder};

use super::rules::{shortened, talk_plan, TalkPlay, AUDIO_RATE, BLOCK_FRAMES};

const REANCHOR_SECONDS: f64 = 0.05;

/// Turns buffers of any length (interleaved floats, 48 kHz) into exact 20 ms blocks, each stamped with the capture
/// time of its first sample. A gap or overlap in the incoming stamps drops what was waiting and starts again.
pub struct OpusBlocker {
    channels: usize,
    pending: Vec<f32>,
    pending_start: Option<f64>,
}

impl OpusBlocker {
    pub fn new(channels: usize) -> OpusBlocker {
        OpusBlocker { channels, pending: Vec::new(), pending_start: None }
    }

    pub fn push(&mut self, samples: &[f32], seconds: f64) -> Vec<(Vec<f32>, f64)> {
        let mut out = Vec::new();
        if samples.is_empty() {
            return out;
        }
        let rate = AUDIO_RATE as f64;
        match self.pending_start {
            Some(start) => {
                let expected = start + (self.pending.len() / self.channels) as f64 / rate;
                if (seconds - expected).abs() > REANCHOR_SECONDS {
                    self.pending.clear();
                    self.pending_start = Some(seconds);
                }
            }
            None => self.pending_start = Some(seconds),
        }
        self.pending.extend_from_slice(samples);
        let mut start = self.pending_start.unwrap_or(seconds);
        let size = BLOCK_FRAMES * self.channels;
        while self.pending.len() >= size {
            out.push((self.pending.drain(..size).collect(), start));
            start += BLOCK_FRAMES as f64 / rate;
        }
        self.pending_start = (!self.pending.is_empty()).then_some(start);
        out
    }
}

fn channels(n: usize) -> Channels {
    if n == 2 {
        Channels::Stereo
    } else {
        Channels::Mono
    }
}

/// One Opus packet per 20 ms block.
pub struct OpusOut {
    encoder: Encoder,
    packet: Vec<u8>,
}

impl OpusOut {
    pub fn new(channel_count: usize, bitrate: u32) -> Option<OpusOut> {
        let mut encoder = Encoder::builder(AUDIO_RATE, channels(channel_count), Application::Audio).build().ok()?;
        encoder.set_bitrate(Bitrate::try_bits(bitrate).ok()?).ok()?;
        Some(OpusOut { encoder, packet: vec![0; 4000] })
    }

    pub fn encode(&mut self, block: &[f32]) -> Option<Vec<u8>> {
        let n = self.encoder.encode_float(block, &mut self.packet).ok()?;
        (n > 0).then(|| self.packet[..n].to_vec())
    }
}

/// The control room's voice: mono 48 kHz.
pub struct OpusIn {
    decoder: Decoder,
    pcm: Vec<f32>,
}

impl OpusIn {
    pub fn new() -> Option<OpusIn> {
        Some(OpusIn { decoder: Decoder::new(AUDIO_RATE, Channels::Mono).ok()?, pcm: vec![0.0; 5760] })
    }

    pub fn decode(&mut self, packet: &[u8]) -> Option<&[f32]> {
        let n = self.decoder.decode_float(packet, &mut self.pcm, DecodeMode::Normal).ok()?;
        Some(&self.pcm[..n])
    }
}

/// Holds back the first 60 ms so network jitter does not become crackle; runs dry, holds back again. Never grows past
/// `TALK_MAX_QUEUED_SECONDS`; `talk_plan` keeps what waits small.
#[derive(Default)]
pub struct JitterBuffer {
    queue: VecDeque<f32>,
    playing: bool,
    /// Pulls since the last push while not yet primed: a lone short word still plays.
    waited: usize,
    /// For the log: the most that waited, quiet left out and samples taken out, in samples.
    pub most_queued: usize,
    pub left_out: usize,
    pub cut: usize,
}

const PRIME_SAMPLES: usize = BLOCK_FRAMES * 3;
const MAX_WAIT_SAMPLES: usize = BLOCK_FRAMES * 6;

impl JitterBuffer {
    pub fn push(&mut self, samples: &[f32]) {
        self.most_queued = self.most_queued.max(self.queue.len());
        match talk_plan(self.queue.len(), samples) {
            TalkPlay::All => self.queue.extend(samples),
            TalkPlay::Skip => self.left_out += samples.len(),
            TalkPlay::Shorter(n) => {
                self.cut += n;
                self.queue.extend(shortened(samples, n));
            }
        }
        self.waited = 0;
    }

    /// Fills `out` (mono), with silence for what is not there.
    pub fn pull(&mut self, out: &mut [f32]) {
        if !self.playing && !self.queue.is_empty() {
            self.waited += out.len();
            self.playing = self.queue.len() >= PRIME_SAMPLES || self.waited > MAX_WAIT_SAMPLES;
        }
        for s in out.iter_mut() {
            *s = if self.playing { self.queue.pop_front().unwrap_or(0.0) } else { 0.0 };
        }
        if self.queue.is_empty() {
            self.playing = false;
            self.waited = 0;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn blocker_regroups_into_exact_stamped_blocks() {
        let mut b = OpusBlocker::new(1);
        assert!(b.push(&[0.0; 480], 10.0).is_empty());
        let out = b.push(&[0.0; 1440], 10.01);
        assert_eq!(out.len(), 2);
        assert_eq!(out[0].0.len(), 960);
        assert!((out[0].1 - 10.0).abs() < 1e-9 && (out[1].1 - 10.02).abs() < 1e-9);
        // A stall re-anchors: the leftover is dropped and the new stamp is used.
        b.push(&[0.0; 100], 10.04);
        let out = b.push(&[0.0; 960], 12.0);
        assert_eq!(out.len(), 1);
        assert_eq!(out[0].1, 12.0);
    }

    #[test]
    fn stereo_blocks_hold_960_frames_per_side() {
        let mut b = OpusBlocker::new(2);
        let out = b.push(&[0.0; 3840], 0.0);
        assert_eq!(out.len(), 2);
        assert_eq!(out[0].0.len(), 1920);
    }

    #[test]
    fn opus_round_trips_a_tone() {
        for n in [1, 2] {
            let mut enc = OpusOut::new(n, 32_000).unwrap();
            let block: Vec<f32> = (0..960 * n).map(|i| ((i / n) as f32 * 440.0 * std::f32::consts::TAU / 48_000.0).sin() * 0.3).collect();
            let packet = enc.encode(&block).unwrap();
            assert!(!packet.is_empty() && packet.len() < 1000);
            if n == 1 {
                let mut dec = OpusIn::new().unwrap();
                assert_eq!(dec.decode(&packet).unwrap().len(), 960);
            }
        }
    }

    #[test]
    fn jitter_buffer_primes_plays_in_order_and_is_bounded() {
        let mut j = JitterBuffer::default();
        let mut out = [9.0f32; 480];
        j.push(&[0.5; 960]);
        j.pull(&mut out);
        assert_eq!(out[0], 0.0, "not primed yet");
        j.push(&[0.25; 1920]);
        j.pull(&mut out);
        assert_eq!(out[0], 0.5);
        for _ in 0..10 {
            j.pull(&mut out);
        }
        assert_eq!(out[0], 0.0);
        // A single packet plays after a short wait.
        j.push(&[0.7; 960]);
        let mut heard = false;
        for _ in 0..20 {
            j.pull(&mut out);
            heard |= out[0] == 0.7;
        }
        assert!(heard);
        for _ in 0..200 {
            j.push(&[0.0; 960]);
        }
        assert!(j.queue.len() <= 48_000 * 3);
    }

    #[test]
    fn a_late_opening_is_caught_up_without_losing_the_first_word() {
        let mut j = JitterBuffer::default();
        let mut out = [0.0f32; 960];
        // A second of voice at once, then 20 ms in for every 20 ms out.
        for _ in 0..50 {
            j.push(&[0.3; 960]);
        }
        assert!(j.queue.len() > 24_000, "kept, only faster");
        for _ in 0..200 {
            j.pull(&mut out);
            j.push(&[0.3; 960]);
        }
        assert!(j.queue.len() <= (crate::media::rules::TALK_HIGH_SECONDS * 48_000.0) as usize + 960, "{}", j.queue.len());
        assert_eq!(talk_plan(9_600, &[0.0; 960]), TalkPlay::Skip, "quiet goes first");
        assert_eq!(talk_plan(0, &[0.0; 960]), TalkPlay::All);
        let cut = shortened(&(0..960).map(|i| i as f32 / 960.0).collect::<Vec<_>>(), 192);
        assert_eq!(cut.len(), 768);
        assert!(cut.windows(2).all(|w| (w[1] - w[0]).abs() < 0.01));
    }
}
