//! The real devices. Each source runs on its own thread with its own COM apartment.

mod camera;
mod h264;
mod screen;
mod video;
mod wasapi;

use std::sync::atomic::{AtomicBool, AtomicU32, Ordering};
use std::sync::Arc;

use windows::core::HSTRING;
use windows::Win32::Media::MediaFoundation::{MFStartup, MFSTARTUP_FULL, MF_VERSION};
use windows::Win32::System::Com::{CoInitializeEx, COINIT_MULTITHREADED};
use windows::Win32::System::Registry::{RegGetValueW, HKEY, HKEY_CURRENT_USER, HKEY_LOCAL_MACHINE, RRF_RT_REG_SZ};

use super::sink::{AudioSink, VideoSink};
use super::{rules, Backend, Device, Source, Speaker, VideoOptions};

pub struct Windows;

/// A source thread's controls; dropping it asks the thread to end (it is not joined: a camera read can hang).
struct Running {
    stop: Arc<AtomicBool>,
    key: Arc<AtomicBool>,
    /// The encoder's average rate asked for; 0 is its own.
    rate: Arc<AtomicU32>,
}

impl Source for Running {
    fn request_keyframe(&self) {
        self.key.store(true, Ordering::SeqCst);
    }
    fn set_bitrate(&self, bps: u32) {
        self.rate.store(bps, Ordering::SeqCst);
    }
}
impl Drop for Running {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::SeqCst);
    }
}

fn source(name: &str, run: impl FnOnce(Arc<AtomicBool>, Arc<AtomicBool>, Arc<AtomicU32>) + Send + 'static) -> Box<dyn Source> {
    let (stop, key) = (Arc::new(AtomicBool::new(false)), Arc::new(AtomicBool::new(true)));
    let rate = Arc::new(AtomicU32::new(0));
    let (s, k, r) = (stop.clone(), key.clone(), rate.clone());
    let spawned = std::thread::Builder::new().name(name.into()).spawn(move || {
        init_thread();
        run(s, k, r)
    });
    if let Err(e) = spawned {
        eprintln!("could not start a capture thread: {e}");
    }
    Box::new(Running { stop, key, rate })
}

/// COM (multithreaded) and Media Foundation for the current thread. Both may be asked more than once.
fn init_thread() {
    // SAFETY: plain initialisation calls; an "already initialised" result is fine.
    unsafe {
        let _ = CoInitializeEx(None, COINIT_MULTITHREADED);
        if let Err(e) = MFStartup(MF_VERSION, MFSTARTUP_FULL) {
            eprintln!("Media Foundation did not start: {e}");
        }
    }
}

impl Backend for Windows {
    fn video(&mut self, options: VideoOptions, sink: VideoSink) -> Box<dyn Source> {
        match sink.base.device {
            Device::Camera => source("camera", move |stop, key, rate| camera::run(options, sink, stop, key, rate)),
            _ => source("screen", move |stop, key, rate| screen::run(options, sink, stop, key, rate)),
        }
    }

    fn audio(&mut self, sink: AudioSink) -> Box<dyn Source> {
        match sink.base.device {
            Device::Sound => source("sound", move |stop, _, _| wasapi::run_loopback(sink, stop)),
            _ => source("mic", move |stop, _, _| wasapi::run_mic(sink, stop)),
        }
    }

    fn speaker(&mut self) -> Result<Box<dyn Speaker>, String> {
        wasapi::open_speaker()
    }
}

/// The primary display in pixels (the process is per-monitor DPI aware).
pub fn display_size() -> (u32, u32) {
    screen::primary_size()
}

#[derive(Clone, Copy)]
pub enum Privacy {
    Camera,
    Microphone,
}

/// The Windows privacy switches (Settings, Privacy & security). Desktop programs are under `NonPackaged`.
pub fn privacy_allowed(what: Privacy) -> bool {
    let name = match what {
        Privacy::Camera => "webcam",
        Privacy::Microphone => "microphone",
    };
    let base = format!(r"SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\{name}");
    let desktop = format!(r"{base}\NonPackaged");
    rules::consent_allowed(&[
        registry_string(HKEY_LOCAL_MACHINE, &base),
        registry_string(HKEY_CURRENT_USER, &base),
        registry_string(HKEY_CURRENT_USER, &desktop),
    ])
}

fn registry_string(root: HKEY, key: &str) -> Option<String> {
    let mut buffer = [0u16; 64];
    let mut bytes = std::mem::size_of_val(&buffer) as u32;
    // SAFETY: the buffer and its size in bytes match.
    let result = unsafe { RegGetValueW(root, &HSTRING::from(key), &HSTRING::from("Value"), RRF_RT_REG_SZ, None, Some(buffer.as_mut_ptr().cast()), Some(&mut bytes)) };
    if result.is_err() {
        return None;
    }
    let len = buffer.iter().position(|&c| c == 0).unwrap_or(buffer.len());
    Some(String::from_utf16_lossy(&buffer[..len]))
}
