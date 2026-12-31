//! The default camera through a Media Foundation source reader, delivered as RGB32 and encoded like the screen.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

use windows::core::PWSTR;
use windows::Win32::Foundation::E_ACCESSDENIED;
use windows::Win32::Media::MediaFoundation::*;
use windows::Win32::System::Com::CoTaskMemFree;

use super::video::Stage;
use super::{privacy_allowed, Privacy};
use crate::clock::now_seconds;
use crate::media::convert::Bgra;
use crate::media::rules::{self, Pacer};
use crate::media::sink::{SourceState, VideoSink};
use crate::media::VideoOptions;

const DENIED: &str = "Camera access is off (Settings, Privacy & security, Camera).";
const FIRST_VIDEO: u32 = MF_SOURCE_READER_FIRST_VIDEO_STREAM.0 as u32;

struct Camera {
    source: IMFMediaSource,
    reader: IMFSourceReader,
    name: String,
    width: u32,
    height: u32,
    /// Negative: the rows come bottom up.
    stride: i32,
}

impl Camera {
    fn open() -> windows::core::Result<Option<Camera>> {
        // SAFETY: the device array is owned here: each element is taken and the array freed.
        unsafe {
            let mut attributes = None;
            MFCreateAttributes(&mut attributes, 1)?;
            let Some(attributes) = attributes else { return Ok(None) };
            attributes.SetGUID(&MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE, &MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_GUID)?;
            let mut list: *mut Option<IMFActivate> = std::ptr::null_mut();
            let mut count = 0;
            MFEnumDeviceSources(&attributes, &mut list, &mut count)?;
            if list.is_null() {
                return Ok(None);
            }
            let devices: Vec<IMFActivate> = (0..count as usize).filter_map(|i| std::ptr::read(list.add(i))).collect();
            CoTaskMemFree(Some(list as *const _));
            let Some(device) = devices.first() else { return Ok(None) };

            let mut name = PWSTR::null();
            let mut length = 0;
            let name = if device.GetAllocatedString(&MF_DEVSOURCE_ATTRIBUTE_FRIENDLY_NAME, &mut name, &mut length).is_ok() {
                let text = name.to_string().unwrap_or_default();
                CoTaskMemFree(Some(name.0 as *const _));
                text
            } else {
                "Camera".into()
            };

            let source: IMFMediaSource = device.ActivateObject()?;
            let mut reading = None;
            MFCreateAttributes(&mut reading, 1)?;
            if let Some(a) = &reading {
                // Lets the reader decode and convert whatever the camera sends into RGB32.
                a.SetUINT32(&MF_SOURCE_READER_ENABLE_VIDEO_PROCESSING, 1)?;
            }
            let reader = MFCreateSourceReaderFromMediaSource(&source, reading.as_ref())?;
            choose_size(&reader);
            let wanted = MFCreateMediaType()?;
            wanted.SetGUID(&MF_MT_MAJOR_TYPE, &MFMediaType_Video)?;
            wanted.SetGUID(&MF_MT_SUBTYPE, &MFVideoFormat_RGB32)?;
            reader.SetCurrentMediaType(FIRST_VIDEO, None, &wanted)?;
            let mut camera = Camera { source, reader, name, width: 0, height: 0, stride: 0 };
            camera.read_format()?;
            Ok(Some(camera))
        }
    }

    fn read_format(&mut self) -> windows::core::Result<()> {
        // SAFETY: reading attributes of the current type.
        unsafe {
            let current = self.reader.GetCurrentMediaType(FIRST_VIDEO)?;
            let size = current.GetUINT64(&MF_MT_FRAME_SIZE)?;
            (self.width, self.height) = ((size >> 32) as u32, size as u32);
            self.stride = current.GetUINT32(&MF_MT_DEFAULT_STRIDE).map(|s| s as i32).unwrap_or((self.width * 4) as i32);
        }
        Ok(())
    }
}

/// Picks the camera's own mode closest to 1280x720.
fn choose_size(reader: &IMFSourceReader) {
    // SAFETY: enumerating native types until the reader says there are no more.
    unsafe {
        let mut best: Option<(u64, IMFMediaType)> = None;
        for index in 0.. {
            let Ok(t) = reader.GetNativeMediaType(FIRST_VIDEO, index) else { break };
            let Ok(size) = t.GetUINT64(&MF_MT_FRAME_SIZE) else { continue };
            let off = ((size >> 32) as i64 - 1280).unsigned_abs() + ((size as u32) as i64 - 720).unsigned_abs();
            if best.as_ref().is_none_or(|(b, _)| off < *b) {
                best = Some((off, t));
            }
        }
        if let Some((_, t)) = best {
            let _ = reader.SetCurrentMediaType(FIRST_VIDEO, None, &t);
        }
    }
}

impl Drop for Camera {
    fn drop(&mut self) {
        // SAFETY: releases the device so the camera light goes off.
        let _ = unsafe { self.source.Shutdown() };
    }
}

pub fn run(options: VideoOptions, sink: VideoSink, stop: Arc<AtomicBool>, key: Arc<AtomicBool>, rate: Arc<std::sync::atomic::AtomicU32>) {
    if !privacy_allowed(Privacy::Camera) {
        return sink.base.state(SourceState::Denied(DENIED.into()));
    }
    let mut camera = match Camera::open() {
        Ok(Some(c)) => c,
        Ok(None) => return sink.base.state(SourceState::Unavailable("No camera is connected.".into())),
        Err(e) if e.code() == E_ACCESSDENIED => return sink.base.state(SourceState::Denied(DENIED.into())),
        Err(e) => return sink.base.state(SourceState::Failed(format!("The camera did not start: {e}"))),
    };
    let mut stage = Stage::new(sink, options.fps, rate);
    let mut pacer = Pacer::new(options.fps);
    let mut running = false;
    let mut pixels = Vec::new();
    while !stop.load(Ordering::SeqCst) && stage.sink.base.alive() {
        match read(&mut camera, &mut pixels) {
            Ok(true) => {}
            Ok(false) => continue,
            Err(e) => return stage.sink.base.state(SourceState::Failed(format!("The camera stopped: {e}"))),
        }
        let now = now_seconds();
        if !pacer.take(now) {
            continue;
        }
        if !running {
            running = true;
            stage.sink.base.state(SourceState::Running(camera.name.clone()));
        }
        let (w, h) = rules::fit(camera.width, camera.height, options.max_dimension);
        let image = Bgra { data: &pixels, width: camera.width as usize, height: camera.height as usize, stride: camera.width as usize * 4 };
        if let Err(why) = stage.picture(&image, w, h, now, &key) {
            return stage.sink.base.state(SourceState::Unavailable(why));
        }
    }
}

/// The next picture, top row first and tightly packed. False when the read brought none.
fn read(camera: &mut Camera, pixels: &mut Vec<u8>) -> windows::core::Result<bool> {
    let mut flags = 0u32;
    let mut sample = None;
    // SAFETY: a synchronous read; the buffer is unlocked before returning.
    unsafe {
        camera.reader.ReadSample(FIRST_VIDEO, 0, None, Some(&mut flags), None, Some(&mut sample))?;
        if flags & (MF_SOURCE_READERF_ERROR.0 | MF_SOURCE_READERF_ENDOFSTREAM.0) as u32 != 0 {
            return Err(windows::core::Error::from(MF_E_END_OF_STREAM));
        }
        if flags & MF_SOURCE_READERF_CURRENTMEDIATYPECHANGED.0 as u32 != 0 {
            camera.read_format()?;
        }
        let Some(sample) = sample else { return Ok(false) };
        let buffer = sample.ConvertToContiguousBuffer()?;
        let (mut data, mut length) = (std::ptr::null_mut(), 0u32);
        buffer.Lock(&mut data, None, Some(&mut length))?;
        let row = camera.width as usize * 4;
        let step = (camera.stride.unsigned_abs() as usize).max(row);
        let height = camera.height as usize;
        let whole = height > 0 && length as usize >= step * (height - 1) + row;
        if whole {
            pixels.resize(row * height, 0);
            for y in 0..height {
                let from = if camera.stride < 0 { height - 1 - y } else { y };
                std::ptr::copy_nonoverlapping(data.add(from * step), pixels[y * row..].as_mut_ptr(), row);
            }
        }
        buffer.Unlock()?;
        Ok(whole)
    }
}
