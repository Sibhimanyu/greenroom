//! Audio through WASAPI shared mode: the default microphone, what the PC plays (`sound`) and the speaker for the
//! control room's voice. Everything is 48 kHz 16-bit; Windows converts from and to the devices' own formats.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{channel, Sender};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use windows::core::{implement, Interface, Ref};
use windows::Win32::Foundation::{CloseHandle, E_ACCESSDENIED, HANDLE};
use windows::Win32::Media::Audio::Endpoints::IAudioEndpointVolume;
use windows::Win32::Media::Audio::*;
use windows::Win32::System::Com::StructuredStorage::{PROPVARIANT, PROPVARIANT_0, PROPVARIANT_0_0, PROPVARIANT_0_0_0};
use windows::Win32::System::Com::{CoCreateInstance, BLOB, CLSCTX_ALL};
use windows::Win32::System::Threading::{CreateEventW, WaitForSingleObject};
use windows::Win32::System::Variant::VT_BLOB;

use super::{init_thread, privacy_allowed, Privacy};
use crate::clock::now_seconds;
use crate::media::audio::JitterBuffer;
use crate::media::sink::{AudioSink, SourceState};
use crate::media::Speaker;

const DENIED: &str = "Microphone access is off (Settings, Privacy & security, Microphone).";
const BUFFER_100NS: i64 = 2_000_000; // 200 ms

fn pcm16(channels: u16) -> WAVEFORMATEX {
    WAVEFORMATEX { wFormatTag: WAVE_FORMAT_PCM as u16, nChannels: channels, nSamplesPerSec: 48_000, nAvgBytesPerSec: 48_000 * 2 * channels as u32, nBlockAlign: 2 * channels, wBitsPerSample: 16, cbSize: 0 }
}

fn default_device(flow: EDataFlow) -> windows::core::Result<IMMDevice> {
    // SAFETY: standard COM creation.
    unsafe {
        let devices: IMMDeviceEnumerator = CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL)?;
        devices.GetDefaultAudioEndpoint(flow, eConsole)
    }
}

fn open_endpoint(flow: EDataFlow, flags: u32, channels: u16) -> windows::core::Result<IAudioClient> {
    let device = default_device(flow)?;
    // SAFETY: a shared-mode stream with a valid format.
    unsafe {
        let client: IAudioClient = device.Activate(CLSCTX_ALL, None)?;
        let flags = flags | AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM | AUDCLNT_STREAMFLAGS_SRC_DEFAULT_QUALITY;
        client.Initialize(AUDCLNT_SHAREMODE_SHARED, flags, BUFFER_100NS, 0, &pcm16(channels), None)?;
        Ok(client)
    }
}

#[implement(IActivateAudioInterfaceCompletionHandler)]
struct Activated(Sender<()>);

impl IActivateAudioInterfaceCompletionHandler_Impl for Activated_Impl {
    fn ActivateCompleted(&self, _: Ref<'_, IActivateAudioInterfaceAsyncOperation>) -> windows::core::Result<()> {
        let _ = self.0.send(());
        Ok(())
    }
}

/// Everything the PC plays except this process (Windows 10 2004 and newer), so the control room's own voice is not
/// sent back to it or recorded.
fn open_loopback_without_us() -> windows::core::Result<IAudioClient> {
    let mut params = AUDIOCLIENT_ACTIVATION_PARAMS {
        ActivationType: AUDIOCLIENT_ACTIVATION_TYPE_PROCESS_LOOPBACK,
        Anonymous: AUDIOCLIENT_ACTIVATION_PARAMS_0 {
            ProcessLoopbackParams: AUDIOCLIENT_PROCESS_LOOPBACK_PARAMS { TargetProcessId: std::process::id(), ProcessLoopbackMode: PROCESS_LOOPBACK_MODE_EXCLUDE_TARGET_PROCESS_TREE },
        },
    };
    let blob = BLOB { cbSize: std::mem::size_of_val(&params) as u32, pBlobData: std::ptr::addr_of_mut!(params).cast() };
    // Never dropped: the blob points at `params`, which clearing the variant would try to free.
    let variant = std::mem::ManuallyDrop::new(PROPVARIANT {
        Anonymous: PROPVARIANT_0 {
            Anonymous: std::mem::ManuallyDrop::new(PROPVARIANT_0_0 { vt: VT_BLOB, wReserved1: 0, wReserved2: 0, wReserved3: 0, Anonymous: PROPVARIANT_0_0_0 { blob } }),
        },
    });
    let (done, wait) = channel();
    let handler: IActivateAudioInterfaceCompletionHandler = Activated(done).into();
    // SAFETY: the variant and `params` outlive the activation, which is waited for.
    unsafe {
        let operation = ActivateAudioInterfaceAsync(VIRTUAL_AUDIO_DEVICE_PROCESS_LOOPBACK, &IAudioClient::IID, Some(&*variant), &handler)?;
        wait.recv_timeout(Duration::from_secs(5)).map_err(|_| windows::core::Error::from(windows::Win32::Foundation::E_FAIL))?;
        let mut result = windows::core::HRESULT(0);
        let mut unknown = None;
        operation.GetActivateResult(&mut result, &mut unknown)?;
        result.ok()?;
        let client: IAudioClient = unknown.ok_or_else(|| windows::core::Error::from(windows::Win32::Foundation::E_FAIL))?.cast()?;
        let flags = AUDCLNT_STREAMFLAGS_LOOPBACK | AUDCLNT_STREAMFLAGS_EVENTCALLBACK | AUDCLNT_STREAMFLAGS_AUTOCONVERTPCM;
        client.Initialize(AUDCLNT_SHAREMODE_SHARED, flags, BUFFER_100NS, 0, &pcm16(2), None)?;
        Ok(client)
    }
}

struct Event(HANDLE);

impl Drop for Event {
    fn drop(&mut self) {
        // SAFETY: the handle is ours.
        let _ = unsafe { CloseHandle(self.0) };
    }
}

/// Reads packets until told to stop. `fill_silence`: a loopback gives nothing while nothing plays, so silence is put
/// in, as the Mac's capture does.
fn capture(client: &IAudioClient, event: Option<&Event>, sink: &mut AudioSink, stop: &AtomicBool, fill_silence: bool) -> windows::core::Result<()> {
    let channels = sink.channels;
    // SAFETY: each GetBuffer is matched by ReleaseBuffer with the same frame count.
    unsafe {
        if let Some(e) = event {
            client.SetEventHandle(e.0)?;
        }
        let reader: IAudioCaptureClient = client.GetService()?;
        client.Start()?;
        let mut heard_until = now_seconds();
        let mut samples = Vec::new();
        while !stop.load(Ordering::SeqCst) && sink.base.alive() {
            match event {
                Some(e) => {
                    WaitForSingleObject(e.0, 20);
                }
                None => std::thread::sleep(Duration::from_millis(5)),
            }
            while reader.GetNextPacketSize()? > 0 {
                let mut data = std::ptr::null_mut();
                let (mut frames, mut flags, mut position) = (0u32, 0u32, 0u64);
                reader.GetBuffer(&mut data, &mut frames, &mut flags, None, Some(&mut position))?;
                let count = frames as usize * channels;
                samples.clear();
                if flags & AUDCLNT_BUFFERFLAGS_SILENT.0 as u32 != 0 || data.is_null() {
                    samples.resize(count, 0.0);
                } else {
                    let pcm = std::slice::from_raw_parts(data as *const i16, count);
                    samples.extend(pcm.iter().map(|&s| s as f32 / 32_768.0));
                }
                reader.ReleaseBuffer(frames)?;
                // The capture time of the first sample, on the performance counter; some streams do not give one.
                let now = now_seconds();
                let length = frames as f64 / 48_000.0;
                let stamped = position as f64 / 1e7;
                let time = if (now - stamped).abs() < 2.0 { stamped } else { now - length };
                heard_until = time + length;
                sink.samples(&samples, time);
            }
            if fill_silence {
                let gap = now_seconds() - heard_until;
                if gap > 0.2 {
                    let frames = ((gap - 0.1).min(1.0) * 48_000.0) as usize;
                    sink.samples(&vec![0.0; frames * channels], heard_until);
                    heard_until += frames as f64 / 48_000.0;
                }
            }
        }
        let _ = client.Stop();
    }
    Ok(())
}

pub fn run_mic(mut sink: AudioSink, stop: Arc<AtomicBool>) {
    if !privacy_allowed(Privacy::Microphone) {
        return sink.state(SourceState::Denied(DENIED.into()));
    }
    let client = match open_endpoint(eCapture, 0, 1) {
        Ok(c) => c,
        Err(e) if e.code() == E_ACCESSDENIED => return sink.state(SourceState::Denied(DENIED.into())),
        Err(e) => return sink.state(SourceState::Unavailable(format!("No microphone could be opened: {e}"))),
    };
    sink.state(SourceState::Running("Default microphone".into()));
    if let Err(e) = capture(&client, None, &mut sink, &stop, false) {
        sink.state(SourceState::Failed(format!("The microphone stopped: {e}")));
    }
}

pub fn run_loopback(mut sink: AudioSink, stop: Arc<AtomicBool>) {
    let opened = open_loopback_without_us().and_then(|client| {
        // SAFETY: an unnamed auto-reset event.
        let event = Event(unsafe { CreateEventW(None, false, false, None)? });
        Ok((client, Some(event), "What this PC plays"))
    });
    let opened = opened.or_else(|e| {
        eprintln!("cannot leave this process out of the loopback ({e}); capturing the whole output");
        open_endpoint(eRender, AUDCLNT_STREAMFLAGS_LOOPBACK, 2).map(|c| (c, None, "What this PC plays, including the control room's voice"))
    });
    let (client, event, detail) = match opened {
        Ok(v) => v,
        Err(e) => return sink.state(SourceState::Unavailable(format!("The PC's sound could not be captured: {e}"))),
    };
    sink.state(SourceState::Running(detail.into()));
    if let Err(e) = capture(&client, event.as_ref(), &mut sink, &stop, true) {
        sink.state(SourceState::Failed(format!("The sound capture stopped: {e}")));
    }
}

struct Output {
    buffer: Arc<Mutex<JitterBuffer>>,
    stop: Arc<AtomicBool>,
    silent: bool,
}

impl Speaker for Output {
    fn play(&mut self, pcm: &[f32]) {
        self.buffer.lock().unwrap_or_else(|e| e.into_inner()).push(pcm);
    }
    fn silent(&self) -> bool {
        self.silent
    }
}

impl Drop for Output {
    fn drop(&mut self) {
        let b = self.buffer.lock().unwrap_or_else(|e| e.into_inner());
        if b.most_queued > 0 {
            eprintln!("talk: at most {} ms waiting, {} ms of quiet left out, shortened by {} ms", b.most_queued / 48, b.left_out / 48, b.cut / 48);
        }
        drop(b);
        self.stop.store(true, Ordering::SeqCst);
    }
}

fn output_is_silent() -> windows::core::Result<bool> {
    let device = default_device(eRender)?;
    // SAFETY: reading the endpoint's volume.
    unsafe {
        let volume: IAudioEndpointVolume = device.Activate(CLSCTX_ALL, None)?;
        Ok(volume.GetMute()?.as_bool() || volume.GetMasterVolumeLevelScalar()? <= 0.001)
    }
}

pub fn open_speaker() -> Result<Box<dyn Speaker>, String> {
    let buffer = Arc::new(Mutex::new(JitterBuffer::default()));
    let stop = Arc::new(AtomicBool::new(false));
    let (ready, wait) = channel();
    let (b, s) = (buffer.clone(), stop.clone());
    std::thread::Builder::new()
        .name("speaker".into())
        .spawn(move || {
            init_thread();
            let client = match open_endpoint(eRender, 0, 1) {
                Ok(c) => c,
                Err(e) => {
                    let _ = ready.send(Err(e.to_string()));
                    return;
                }
            };
            if let Err(e) = render(&client, &b, &s, || {
                let _ = ready.send(Ok(output_is_silent().unwrap_or(false)));
            }) {
                eprintln!("the speaker stopped: {e}");
                let _ = ready.send(Err(e.to_string()));
            }
        })
        .map_err(|e| e.to_string())?;
    let silent = wait.recv_timeout(Duration::from_secs(5)).map_err(|_| "It did not answer.".to_string())??;
    Ok(Box::new(Output { buffer, stop, silent }))
}

fn render(client: &IAudioClient, buffer: &Mutex<JitterBuffer>, stop: &AtomicBool, started: impl FnOnce()) -> windows::core::Result<()> {
    // SAFETY: each GetBuffer is matched by ReleaseBuffer with the same frame count.
    unsafe {
        let writer: IAudioRenderClient = client.GetService()?;
        let size = client.GetBufferSize()?;
        client.Start()?;
        started();
        let mut block = Vec::new();
        while !stop.load(Ordering::SeqCst) {
            // Keep about 40 ms ahead of the device.
            let padding = client.GetCurrentPadding()?;
            let frames = 1920u32.saturating_sub(padding).min(size - padding);
            if frames > 0 {
                block.resize(frames as usize, 0.0f32);
                buffer.lock().unwrap_or_else(|e| e.into_inner()).pull(&mut block);
                let data = writer.GetBuffer(frames)? as *mut i16;
                for (i, s) in block.iter().enumerate() {
                    *data.add(i) = (s.clamp(-1.0, 1.0) * 32_767.0) as i16;
                }
                writer.ReleaseBuffer(frames, 0)?;
            }
            std::thread::sleep(Duration::from_millis(10));
        }
        let _ = client.Stop();
    }
    Ok(())
}
