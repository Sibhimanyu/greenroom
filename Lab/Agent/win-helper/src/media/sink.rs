//! Where a source puts what it captured: encoded pictures and raw audio come in, section-8 text messages and
//! WifiCamWire frames go to the Outbox. A sink that was torn down says nothing more.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::Sender;
use std::sync::Arc;

use base64::Engine as _;

use super::annexb;
use super::audio::{OpusBlocker, OpusOut};
use super::rules::{AUDIO_RATE, MIC_BITRATE, SOUND_BITRATE, SOUND_CHANNELS};
use super::{wire, Device, MediaCmd};
use crate::clock::AgentClockMap;
use crate::ipc::{FromHelper, MediaText};
use crate::{Outbox, Outgoing};

/// What a source says about itself.
#[derive(Debug)]
pub enum SourceState {
    Running(String),
    /// The camera or microphone privacy switch is off.
    Denied(String),
    /// It could not start.
    Unavailable(String),
    /// It was running (or starting) and broke; worth another try.
    Failed(String),
}

#[derive(Clone)]
pub struct SinkBase {
    pub device: Device,
    pub generation: u64,
    pub clock: AgentClockMap,
    pub outbox: Outbox,
    pub events: Sender<MediaCmd>,
    pub alive: Arc<AtomicBool>,
}

impl SinkBase {
    pub fn alive(&self) -> bool {
        self.alive.load(Ordering::SeqCst)
    }

    pub fn state(&self, state: SourceState) {
        if self.alive() {
            let _ = self.events.send(MediaCmd::Source { device: self.device, generation: self.generation, state });
        }
    }

    fn send(&self, message: Outgoing) {
        if self.alive() {
            let _ = self.outbox.send(message);
        }
    }

    fn text(&self, text: MediaText) {
        self.send(FromHelper::StreamText { stream: self.device.name().into(), text }.outgoing());
    }

    fn frame(&self, kind: u8, seconds: f64, payload: &[u8]) {
        if !payload.is_empty() {
            self.send(Outgoing::Media(self.device.tag(), wire::frame(kind, self.clock.agent_micros(seconds), payload)));
        }
    }
}

pub struct VideoSink {
    pub base: SinkBase,
    sps: Vec<Vec<u8>>,
    pps: Vec<Vec<u8>>,
    sent: Option<(Vec<u8>, u32, u32)>,
}

impl VideoSink {
    pub fn new(base: SinkBase) -> VideoSink {
        VideoSink { base, sps: Vec::new(), pps: Vec::new(), sent: None }
    }

    /// A new encoder: its parameter sets and `config` are sent afresh (section 8, "repeated after any encoder restart").
    #[cfg_attr(not(windows), allow(dead_code))]
    pub fn encoder_restarted(&mut self) {
        (self.sps, self.pps, self.sent) = (Vec::new(), Vec::new(), None);
    }

    /// Parameter sets an encoder publishes outside the stream (Media Foundation's sequence header), Annex B.
    #[cfg_attr(not(windows), allow(dead_code))]
    pub fn sequence_header(&mut self, data: &[u8]) {
        let au = annexb::access_unit(data);
        if !au.sps.is_empty() && !au.pps.is_empty() {
            (self.sps, self.pps) = (au.sps, au.pps);
        }
    }

    /// One encoded picture in Annex B. `config` goes out before the first key frame and whenever it changes; a delta
    /// frame before any config would be undecodable and is left out.
    pub fn encoded(&mut self, data: &[u8], seconds: f64, width: u32, height: u32) {
        let au = annexb::access_unit(data);
        if !au.sps.is_empty() {
            self.sps = au.sps;
        }
        if !au.pps.is_empty() {
            self.pps = au.pps;
        }
        if au.is_key {
            let (Some(record), Some(codec)) = (annexb::avcc_record(&self.sps, &self.pps), self.sps.first().and_then(|s| annexb::codec_string(s))) else { return };
            let next = (record, width, height);
            if self.sent.as_ref() != Some(&next) {
                let description = base64::engine::general_purpose::STANDARD.encode(&next.0);
                self.base.text(MediaText::Config { codec, width, height, description });
                self.sent = Some(next);
            }
        }
        if self.sent.is_some() {
            self.base.frame(if au.is_key { wire::H264_KEY } else { wire::H264_DELTA }, seconds, &au.avcc);
        }
    }
}

/// Raw 48 kHz floats in (mono microphone, interleaved stereo sound), 20 ms Opus blocks out.
pub struct AudioSink {
    pub base: SinkBase,
    pub channels: usize,
    blocker: OpusBlocker,
    opus: Option<OpusOut>,
    announced: bool,
}

impl AudioSink {
    pub fn new(base: SinkBase) -> AudioSink {
        let (channels, bitrate) = if base.device == Device::Sound { (SOUND_CHANNELS, SOUND_BITRATE) } else { (1, MIC_BITRATE) };
        AudioSink { base, channels, blocker: OpusBlocker::new(channels), opus: OpusOut::new(channels, bitrate), announced: false }
    }

    fn announce(&mut self) {
        if !self.announced {
            self.announced = true;
            self.base.text(MediaText::Audio { codec: "opus".into(), rate: AUDIO_RATE, channels: self.channels as u32 });
        }
    }

    pub fn state(&mut self, state: SourceState) {
        match &state {
            SourceState::Running(_) => {
                if self.opus.is_none() {
                    self.base.text(MediaText::AudioOff { reason: "unsupported".into() });
                    return self.base.state(SourceState::Unavailable("The Opus encoder is not available.".into()));
                }
                self.announce();
            }
            SourceState::Denied(_) => self.base.text(MediaText::AudioOff { reason: "denied".into() }),
            SourceState::Unavailable(_) => self.base.text(MediaText::AudioOff { reason: "none".into() }),
            SourceState::Failed(_) => {}
        }
        self.base.state(state);
    }

    pub fn samples(&mut self, samples: &[f32], seconds: f64) {
        if self.opus.is_none() {
            return;
        }
        self.announce();
        for (block, start) in self.blocker.push(samples, seconds) {
            if let Some(packet) = self.opus.as_mut().and_then(|o| o.encode(&block)) {
                self.base.frame(wire::OPUS, start, &packet);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const KEY: &[u8] = &[0, 0, 0, 1, 0x67, 0x64, 0, 0x1F, 0, 0, 0, 1, 0x68, 0xEE, 0, 0, 0, 1, 0x65, 0x88];

    #[test]
    fn config_comes_before_the_first_key_frame_and_again_after_a_restart() {
        let (outbox, mut out) = tokio::sync::mpsc::unbounded_channel();
        let (events, _events) = std::sync::mpsc::channel();
        let clock = AgentClockMap { agent_at_anchor_us: 1000, anchor_seconds: 0.0 };
        let alive = Arc::new(AtomicBool::new(true));
        let mut sink = VideoSink::new(SinkBase { device: Device::Screen, generation: 1, clock, outbox, events, alive: alive.clone() });
        let mut kinds = move || {
            std::iter::from_fn(|| out.try_recv().ok())
                .map(|m| match m {
                    Outgoing::Text(v) => v["text"]["type"].as_str().unwrap().to_string(),
                    Outgoing::Media(_, wire) => wire[0].to_string(),
                })
                .collect::<Vec<_>>()
        };
        sink.encoded(&[0, 0, 0, 1, 0x41, 1], 0.0, 64, 64);
        assert!(kinds().is_empty(), "a delta frame before any config is left out");
        sink.encoded(KEY, 0.0, 64, 64);
        sink.encoded(KEY, 0.1, 64, 64);
        sink.encoded(&[0, 0, 0, 1, 0x41, 1], 0.2, 64, 64);
        assert_eq!(kinds(), ["config", "1", "1", "2"]);
        sink.encoder_restarted();
        sink.encoded(KEY, 0.3, 64, 64);
        assert_eq!(kinds(), ["config", "1"]);
        alive.store(false, Ordering::SeqCst);
        sink.encoded(KEY, 0.4, 64, 64);
        assert!(kinds().is_empty(), "a torn-down sink says nothing");
    }
}
