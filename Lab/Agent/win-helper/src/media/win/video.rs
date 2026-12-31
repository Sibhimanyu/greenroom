//! The part screen and camera share: convert to NV12, encode, hand the sink the result, start again on the software
//! encoder if the hardware one fails.

use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::Arc;

use super::h264::{Encoded, H264};
use crate::media::convert::{bgra_to_nv12, Bgra};
use crate::media::sink::VideoSink;

pub struct Stage {
    pub sink: VideoSink,
    fps: u32,
    encoder: Option<H264>,
    software_only: bool,
    /// The rate asked for, and what the encoder was last told.
    rate: Arc<AtomicU32>,
    told: u32,
    nv12: Vec<u8>,
    size: (u32, u32),
    /// Monotonic seconds of the last picture given to the encoder.
    pub submitted_at: f64,
    last_time: i64,
}

impl Stage {
    pub fn new(sink: VideoSink, fps: u32, rate: Arc<AtomicU32>) -> Stage {
        Stage { sink, fps, encoder: None, software_only: false, rate, told: 0, nv12: Vec::new(), size: (0, 0), submitted_at: 0.0, last_time: 0 }
    }

    pub fn has_picture(&self) -> bool {
        !self.nv12.is_empty()
    }

    /// A new picture, scaled to `width` x `height`, captured at `seconds`.
    pub fn picture(&mut self, image: &Bgra, width: u32, height: u32, seconds: f64, key: &AtomicBool) -> Result<(), String> {
        bgra_to_nv12(image, width as usize, height as usize, &mut self.nv12);
        if self.size != (width, height) {
            self.size = (width, height);
            self.encoder = None;
        }
        self.encode(seconds, key)
    }

    /// Encodes the picture held (again, for a screen that stopped changing).
    pub fn encode(&mut self, seconds: f64, key: &AtomicBool) -> Result<(), String> {
        if !self.has_picture() {
            return Ok(());
        }
        let (width, height) = self.size;
        // The encoder wants times that only go up, in 100 ns units; they come back with each output.
        let time = ((seconds * 1e7) as i64).max(self.last_time + 1);
        self.last_time = time;
        self.submitted_at = seconds;
        loop {
            if self.encoder.is_none() {
                let (encoder, header) = H264::new(width, height, self.fps, self.software_only)?;
                self.sink.encoder_restarted();
                if let Some(h) = header {
                    self.sink.sequence_header(&h);
                }
                self.encoder = Some(encoder);
                self.told = 0;
                key.store(true, Ordering::SeqCst);
            }
            let Some(encoder) = self.encoder.as_mut() else { return Ok(()) };
            let force = key.swap(false, Ordering::SeqCst);
            let wanted = self.rate.load(Ordering::SeqCst);
            if wanted != self.told {
                self.told = wanted;
                encoder.set_bitrate(crate::media::rules::asked(width, height, wanted));
            }
            let mut out: Vec<Encoded> = Vec::new();
            let result = encoder.encode(&self.nv12, time, force, &mut out);
            if let Some(h) = encoder.take_header() {
                self.sink.sequence_header(&h);
            }
            for e in out {
                self.sink.encoded(&e.data, e.time as f64 / 1e7, width, height);
            }
            match result {
                Ok(()) => return Ok(()),
                Err(e) if encoder.hardware => {
                    eprintln!("the hardware video encoder failed, using the software one: {e}");
                    self.software_only = true;
                    self.encoder = None;
                }
                Err(e) => return Err(format!("The video encoder failed: {e}")),
            }
        }
    }
}
