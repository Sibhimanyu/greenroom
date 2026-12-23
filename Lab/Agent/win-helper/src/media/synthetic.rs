//! Stand-in devices for `--selftest`: made-up H.264 NAL units at the frame rate, a tone for the microphone and the
//! PC's sound, and a speaker that only counts. No Windows API, no real picture.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::Duration;

use super::sink::{AudioSink, SourceState, VideoSink};
use super::{rules, Backend, Device, Source, Speaker, VideoOptions};
use crate::clock::now_seconds;

pub struct Synthetic;

struct Running {
    stop: Arc<AtomicBool>,
    key: Arc<AtomicBool>,
}

impl Source for Running {
    fn request_keyframe(&self) {
        self.key.store(true, Ordering::SeqCst);
    }
}
impl Drop for Running {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::SeqCst);
    }
}

const SPS: [u8; 6] = [0x67, 0x64, 0x00, 0x1F, 0xAC, 0x2B];
const PPS: [u8; 4] = [0x68, 0xEE, 0x3C, 0x80];

fn annex_b(key: bool, n: u64) -> Vec<u8> {
    let mut v = Vec::new();
    if key {
        v.extend([0, 0, 0, 1]);
        v.extend(SPS);
        v.extend([0, 0, 0, 1]);
        v.extend(PPS);
    }
    v.extend([0, 0, 0, 1, if key { 0x65 } else { 0x41 }, 0x88]);
    v.extend((n as u32 | 0x0101_0101).to_be_bytes());
    v
}

impl Backend for Synthetic {
    fn video(&mut self, options: VideoOptions, mut sink: VideoSink) -> Box<dyn Source> {
        let (stop, key) = (Arc::new(AtomicBool::new(false)), Arc::new(AtomicBool::new(true)));
        let (s, k) = (stop.clone(), key.clone());
        let (w, h) = if sink.base.device == Device::Camera { (640, 360) } else { rules::fit(1280, 800, options.max_dimension) };
        std::thread::spawn(move || {
            sink.base.state(SourceState::Running(format!("synthetic {w}x{h}")));
            let mut n = 0u64;
            while !s.load(Ordering::SeqCst) && sink.base.alive() {
                let is_key = k.swap(false, Ordering::SeqCst) || n.is_multiple_of((options.fps * rules::KEYFRAME_SECONDS).max(1) as u64);
                sink.encoded(&annex_b(is_key, n), now_seconds(), w, h);
                n += 1;
                std::thread::sleep(Duration::from_secs_f64(1.0 / options.fps as f64));
            }
        });
        Box::new(Running { stop, key })
    }

    fn audio(&mut self, mut sink: AudioSink) -> Box<dyn Source> {
        let (stop, key) = (Arc::new(AtomicBool::new(false)), Arc::new(AtomicBool::new(false)));
        let s = stop.clone();
        std::thread::spawn(move || {
            sink.state(SourceState::Running("synthetic tone".into()));
            let start = now_seconds();
            let mut frames = 0u64;
            while !s.load(Ordering::SeqCst) && sink.base.alive() {
                // 10 ms buffers on purpose: the blocker must regroup them.
                let samples: Vec<f32> = (0..480 * sink.channels as u64)
                    .map(|i| ((frames + i / sink.channels as u64) as f32 * 440.0 * std::f32::consts::TAU / 48_000.0).sin() * 0.3)
                    .collect();
                sink.samples(&samples, start + frames as f64 / 48_000.0);
                frames += 480;
                std::thread::sleep(Duration::from_millis(10));
            }
        });
        Box::new(Running { stop, key })
    }

    fn speaker(&mut self) -> Result<Box<dyn Speaker>, String> {
        crate::selftest_line(serde_json::json!({"event": "speaker.start"}));
        Ok(Box::new(Counter))
    }
}

struct Counter;

impl Speaker for Counter {
    fn play(&mut self, pcm: &[f32]) {
        crate::selftest_line(serde_json::json!({"event": "speaker.play", "decodedSamples": pcm.len()}));
    }
    fn silent(&self) -> bool {
        false
    }
}
impl Drop for Counter {
    fn drop(&mut self) {
        crate::selftest_line(serde_json::json!({"event": "speaker.stop"}));
    }
}
