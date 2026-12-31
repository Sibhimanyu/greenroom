//! H.264 through Media Foundation: a hardware encoder MFT first (asynchronous), the built-in software encoder as the
//! fallback (synchronous). NV12 in, Annex B out. Main profile, no B-frames, low latency, a key frame every two
//! seconds and on request.

use std::time::{Duration, Instant};

use windows::core::{Interface, GUID};
use windows::Win32::Media::MediaFoundation::*;
use windows::Win32::System::Com::{CoCreateInstance, CoTaskMemFree, CLSCTX_INPROC_SERVER};
use windows::Win32::System::Variant::VARIANT;

use crate::media::rules;

pub struct Encoded {
    pub data: Vec<u8>,
    /// The input's time, 100 ns.
    pub time: i64,
}

pub struct H264 {
    transform: IMFTransform,
    codec: Option<ICodecAPI>,
    /// Set for an asynchronous (hardware) transform.
    events: Option<IMFMediaEventGenerator>,
    pub hardware: bool,
    input_id: u32,
    output_id: u32,
    /// Inputs an asynchronous transform has asked for.
    wanted: u32,
    provides_samples: bool,
    output_bytes: u32,
    duration: i64,
    header: Option<Vec<u8>>,
    /// Inputs in a row that produced nothing.
    starved: u32,
}

fn pair(a: u32, b: u32) -> u64 {
    (a as u64) << 32 | b as u64
}

/// The hardware encoders, best first.
fn hardware_transforms() -> Vec<IMFTransform> {
    let input = MFT_REGISTER_TYPE_INFO { guidMajorType: MFMediaType_Video, guidSubtype: MFVideoFormat_NV12 };
    let output = MFT_REGISTER_TYPE_INFO { guidMajorType: MFMediaType_Video, guidSubtype: MFVideoFormat_H264 };
    let mut list: *mut Option<IMFActivate> = std::ptr::null_mut();
    let mut count = 0u32;
    // SAFETY: the out array is owned by us: each element is taken and the array freed.
    unsafe {
        let flags = MFT_ENUM_FLAG(MFT_ENUM_FLAG_HARDWARE.0 | MFT_ENUM_FLAG_SORTANDFILTER.0);
        if MFTEnumEx(MFT_CATEGORY_VIDEO_ENCODER, flags, Some(&input), Some(&output), &mut list, &mut count).is_err() || list.is_null() {
            return Vec::new();
        }
        let found = (0..count as usize)
            .filter_map(|i| std::ptr::read(list.add(i)))
            .filter_map(|a| a.ActivateObject::<IMFTransform>().ok())
            .collect();
        CoTaskMemFree(Some(list as *const _));
        found
    }
}

impl H264 {
    /// Changes the running encoder's average and peak rates. An encoder that will not is left as it is.
    pub fn set_bitrate(&self, (average, peak): (u32, u32)) {
        let Some(codec) = &self.codec else { return };
        // SAFETY: setting two properties on the codec interface of a transform we own.
        unsafe {
            let _ = codec.SetValue(&CODECAPI_AVEncCommonMeanBitRate, &VARIANT::from(average));
            let _ = codec.SetValue(&CODECAPI_AVEncCommonMaxBitRate, &VARIANT::from(peak));
        }
    }

    /// The encoder and its sequence header (SPS and PPS), when it has one before the first frame.
    pub fn new(width: u32, height: u32, fps: u32, software_only: bool) -> Result<(H264, Option<Vec<u8>>), String> {
        if !software_only {
            for transform in hardware_transforms() {
                match H264::configure(transform, true, width, height, fps) {
                    Ok(mut e) => {
                        let header = e.take_header();
                        return Ok((e, header));
                    }
                    Err(e) => eprintln!("a hardware video encoder would not start: {e}"),
                }
            }
        }
        // SAFETY: standard COM creation of the inbox encoder.
        let transform: IMFTransform = unsafe { CoCreateInstance(&CLSID_MSH264EncoderMFT, None, CLSCTX_INPROC_SERVER) }.map_err(|e| format!("There is no H.264 encoder on this PC ({e})."))?;
        let mut e = H264::configure(transform, false, width, height, fps).map_err(|e| format!("The video encoder could not start ({e})."))?;
        let header = e.take_header();
        Ok((e, header))
    }

    fn configure(transform: IMFTransform, hardware: bool, width: u32, height: u32, fps: u32) -> windows::core::Result<H264> {
        let (average, peak) = rules::bitrates(width, height);
        // SAFETY: Media Foundation calls on a transform we own, in the order the H.264 encoder documents.
        unsafe {
            let mut events = None;
            if let Ok(attributes) = transform.GetAttributes() {
                if attributes.GetUINT32(&MF_TRANSFORM_ASYNC).unwrap_or(0) != 0 {
                    attributes.SetUINT32(&MF_TRANSFORM_ASYNC_UNLOCK, 1)?;
                    events = Some(transform.cast::<IMFMediaEventGenerator>()?);
                }
                let _ = attributes.SetUINT32(&MF_LOW_LATENCY, 1);
            }
            let (mut inputs, mut outputs) = ([0u32; 1], [0u32; 1]);
            if transform.GetStreamIDs(&mut inputs, &mut outputs).is_err() {
                (inputs, outputs) = ([0], [0]);
            }
            let codec = transform.cast::<ICodecAPI>().ok();
            if let Some(c) = &codec {
                let set = |key: &GUID, value: VARIANT| {
                    let _ = c.SetValue(key, &value);
                };
                set(&CODECAPI_AVLowLatencyMode, VARIANT::from(true));
                set(&CODECAPI_AVEncCommonRateControlMode, VARIANT::from(eAVEncCommonRateControlMode_PeakConstrainedVBR.0 as u32));
                set(&CODECAPI_AVEncCommonMeanBitRate, VARIANT::from(average));
                set(&CODECAPI_AVEncCommonMaxBitRate, VARIANT::from(peak));
                set(&CODECAPI_AVEncMPVGOPSize, VARIANT::from(fps * rules::KEYFRAME_SECONDS));
                set(&CODECAPI_AVEncMPVDefaultBPictureCount, VARIANT::from(0u32));
            }

            let output = MFCreateMediaType()?;
            output.SetGUID(&MF_MT_MAJOR_TYPE, &MFMediaType_Video)?;
            output.SetGUID(&MF_MT_SUBTYPE, &MFVideoFormat_H264)?;
            output.SetUINT32(&MF_MT_AVG_BITRATE, average)?;
            output.SetUINT32(&MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive.0 as u32)?;
            output.SetUINT32(&MF_MT_MPEG2_PROFILE, eAVEncH264VProfile_Main.0 as u32)?;
            output.SetUINT64(&MF_MT_FRAME_SIZE, pair(width, height))?;
            output.SetUINT64(&MF_MT_FRAME_RATE, pair(fps, 1))?;
            output.SetUINT64(&MF_MT_PIXEL_ASPECT_RATIO, pair(1, 1))?;
            describe_colour(&output)?;
            transform.SetOutputType(outputs[0], &output, 0)?;

            let input = MFCreateMediaType()?;
            input.SetGUID(&MF_MT_MAJOR_TYPE, &MFMediaType_Video)?;
            input.SetGUID(&MF_MT_SUBTYPE, &MFVideoFormat_NV12)?;
            input.SetUINT32(&MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive.0 as u32)?;
            input.SetUINT64(&MF_MT_FRAME_SIZE, pair(width, height))?;
            input.SetUINT64(&MF_MT_FRAME_RATE, pair(fps, 1))?;
            input.SetUINT64(&MF_MT_PIXEL_ASPECT_RATIO, pair(1, 1))?;
            input.SetUINT32(&MF_MT_DEFAULT_STRIDE, width)?;
            describe_colour(&input)?;
            transform.SetInputType(inputs[0], &input, 0)?;

            let info = transform.GetOutputStreamInfo(outputs[0])?;
            let provides = (MFT_OUTPUT_STREAM_PROVIDES_SAMPLES.0 | MFT_OUTPUT_STREAM_CAN_PROVIDE_SAMPLES.0) as u32;
            transform.ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0)?;
            transform.ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0)?;
            let mut encoder = H264 {
                transform,
                codec,
                events,
                hardware,
                input_id: inputs[0],
                output_id: outputs[0],
                wanted: 0,
                provides_samples: info.dwFlags & provides != 0,
                output_bytes: info.cbSize.max(width * height * 2),
                duration: 10_000_000 / fps.max(1) as i64,
                header: None,
                starved: 0,
            };
            encoder.read_header();
            Ok(encoder)
        }
    }

    pub fn take_header(&mut self) -> Option<Vec<u8>> {
        self.header.take()
    }

    fn read_header(&mut self) {
        // SAFETY: the blob is allocated by Media Foundation and freed here.
        unsafe {
            let Ok(t) = self.transform.GetOutputCurrentType(self.output_id) else { return };
            let (mut data, mut len) = (std::ptr::null_mut(), 0u32);
            if t.GetAllocatedBlob(&MF_MT_MPEG_SEQUENCE_HEADER, &mut data, &mut len).is_ok() && !data.is_null() {
                self.header = Some(std::slice::from_raw_parts(data, len as usize).to_vec());
                CoTaskMemFree(Some(data as *const _));
            }
        }
    }

    pub fn encode(&mut self, nv12: &[u8], time: i64, key_frame: bool, out: &mut Vec<Encoded>) -> windows::core::Result<()> {
        if key_frame {
            if let Some(c) = &self.codec {
                // SAFETY: a documented property of the encoder; refusing it is harmless.
                let _ = unsafe { c.SetValue(&CODECAPI_AVEncVideoForceKeyFrame, &VARIANT::from(1u32)) };
            }
        }
        let sample = self.input_sample(nv12, time)?;
        if self.events.is_some() {
            let before = out.len();
            self.encode_async(&sample, out)?;
            // A hardware encoder that takes pictures and never gives any back counts as broken.
            self.starved = if out.len() == before { self.starved + 1 } else { 0 };
            if self.starved > 30 {
                return Err(windows::core::Error::from(MF_E_TRANSFORM_NEED_MORE_INPUT));
            }
            Ok(())
        } else {
            // SAFETY: the sample is complete; output is drained before the next input.
            unsafe { self.transform.ProcessInput(self.input_id, &sample, 0)? };
            while self.pull(out)? {}
            Ok(())
        }
    }

    fn encode_async(&mut self, sample: &IMFSample, out: &mut Vec<Encoded>) -> windows::core::Result<()> {
        let deadline = Instant::now() + Duration::from_secs(2);
        while self.wanted == 0 {
            if !self.event(out)? {
                if Instant::now() > deadline {
                    return Err(windows::core::Error::from(MF_E_NOTACCEPTING));
                }
                std::thread::sleep(Duration::from_millis(1));
            }
        }
        // SAFETY: the transform asked for this input.
        unsafe { self.transform.ProcessInput(self.input_id, sample, 0)? };
        self.wanted -= 1;
        // Low latency: the output is usually ready within a frame. What is not comes with the next call.
        let before = out.len();
        let deadline = Instant::now() + Duration::from_millis(50);
        while out.len() == before && Instant::now() < deadline {
            if !self.event(out)? {
                std::thread::sleep(Duration::from_millis(1));
            }
        }
        Ok(())
    }

    /// One queued event of an asynchronous transform, if there is one.
    fn event(&mut self, out: &mut Vec<Encoded>) -> windows::core::Result<bool> {
        let Some(events) = self.events.clone() else { return Ok(false) };
        // SAFETY: non-blocking read of the transform's event queue.
        let event = match unsafe { events.GetEvent(MF_EVENT_FLAG_NO_WAIT) } {
            Ok(e) => e,
            Err(e) if e.code() == MF_E_NO_EVENTS_AVAILABLE => return Ok(false),
            Err(e) => return Err(e),
        };
        let kind = unsafe { event.GetType()? };
        if kind == METransformNeedInput.0 as u32 {
            self.wanted += 1;
        } else if kind == METransformHaveOutput.0 as u32 {
            self.pull(out)?;
        }
        Ok(true)
    }

    /// One output sample. False when the transform has nothing more.
    fn pull(&mut self, out: &mut Vec<Encoded>) -> windows::core::Result<bool> {
        // SAFETY: the buffer struct is filled in by ProcessOutput; its COM references are released here.
        unsafe {
            let mut buffer = MFT_OUTPUT_DATA_BUFFER { dwStreamID: self.output_id, ..Default::default() };
            if !self.provides_samples {
                let sample = MFCreateSample()?;
                sample.AddBuffer(&MFCreateMemoryBuffer(self.output_bytes)?)?;
                *buffer.pSample = Some(sample);
            }
            let mut status = 0u32;
            let result = self.transform.ProcessOutput(0, std::slice::from_mut(&mut buffer), &mut status);
            let sample = std::mem::ManuallyDrop::take(&mut buffer.pSample);
            drop(std::mem::ManuallyDrop::take(&mut buffer.pEvents));
            match result {
                Ok(()) => {}
                Err(e) if e.code() == MF_E_TRANSFORM_NEED_MORE_INPUT => return Ok(false),
                Err(e) if e.code() == MF_E_TRANSFORM_STREAM_CHANGE => {
                    let next = self.transform.GetOutputAvailableType(self.output_id, 0)?;
                    self.transform.SetOutputType(self.output_id, &next, 0)?;
                    self.read_header();
                    return Ok(true);
                }
                Err(e) => return Err(e),
            }
            let Some(sample) = sample else { return Ok(false) };
            let time = sample.GetSampleTime()?;
            let media = sample.ConvertToContiguousBuffer()?;
            let (mut data, mut len) = (std::ptr::null_mut(), 0u32);
            media.Lock(&mut data, None, Some(&mut len))?;
            let bytes = std::slice::from_raw_parts(data, len as usize).to_vec();
            media.Unlock()?;
            out.push(Encoded { data: bytes, time });
            Ok(true)
        }
    }

    fn input_sample(&self, nv12: &[u8], time: i64) -> windows::core::Result<IMFSample> {
        // SAFETY: the buffer is at least `nv12.len()` bytes and unlocked before use.
        unsafe {
            let buffer = MFCreateMemoryBuffer(nv12.len() as u32)?;
            let mut data = std::ptr::null_mut();
            buffer.Lock(&mut data, None, None)?;
            std::ptr::copy_nonoverlapping(nv12.as_ptr(), data, nv12.len());
            buffer.Unlock()?;
            buffer.SetCurrentLength(nv12.len() as u32)?;
            let sample = MFCreateSample()?;
            sample.AddBuffer(&buffer)?;
            sample.SetSampleTime(time)?;
            sample.SetSampleDuration(self.duration)?;
            Ok(sample)
        }
    }
}

fn describe_colour(t: &IMFMediaType) -> windows::core::Result<()> {
    // SAFETY: plain attribute setters.
    unsafe {
        t.SetUINT32(&MF_MT_YUV_MATRIX, MFVideoTransferMatrix_BT709.0 as u32)?;
        t.SetUINT32(&MF_MT_VIDEO_PRIMARIES, MFVideoPrimaries_BT709.0 as u32)?;
        t.SetUINT32(&MF_MT_TRANSFER_FUNCTION, MFVideoTransFunc_709.0 as u32)?;
        t.SetUINT32(&MF_MT_VIDEO_NOMINAL_RANGE, MFNominalRange_16_235.0 as u32)
    }
}

impl Drop for H264 {
    fn drop(&mut self) {
        // SAFETY: end of stream on a transform we own.
        unsafe {
            let _ = self.transform.ProcessMessage(MFT_MESSAGE_NOTIFY_END_OF_STREAM, 0);
            let _ = self.transform.ProcessMessage(MFT_MESSAGE_NOTIFY_END_STREAMING, 0);
        }
    }
}
