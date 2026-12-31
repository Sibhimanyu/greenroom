//! The primary display: Windows.Graphics.Capture, with DXGI desktop duplication when that is not available. The
//! overlay windows mark themselves WDA_EXCLUDEFROMCAPTURE, so both leave them out.

use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::Duration;

use windows::core::{factory, Interface};
use windows::Graphics::Capture::{Direct3D11CaptureFramePool, GraphicsCaptureItem, GraphicsCaptureSession};
use windows::Graphics::DirectX::Direct3D11::IDirect3DDevice;
use windows::Graphics::DirectX::DirectXPixelFormat;
use windows::Win32::Foundation::{HMODULE, POINT};
use windows::Win32::Graphics::Direct3D::D3D_DRIVER_TYPE_HARDWARE;
use windows::Win32::Graphics::Direct3D11::*;
use windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT_B8G8R8A8_UNORM;
use windows::Win32::Graphics::Dxgi::*;
use windows::Win32::Graphics::Gdi::{GetMonitorInfoW, MonitorFromPoint, HMONITOR, MONITORINFO, MONITOR_DEFAULTTOPRIMARY};
use windows::Win32::System::WinRT::Direct3D11::{CreateDirect3D11DeviceFromDXGIDevice, IDirect3DDxgiInterfaceAccess};
use windows::Win32::System::WinRT::Graphics::Capture::IGraphicsCaptureItemInterop;
use windows::Win32::UI::WindowsAndMessaging::{GetCursorInfo, CURSORINFO, CURSOR_SHOWING};

use super::video::Stage;
use crate::clock::now_seconds;
use crate::media::convert::{draw_cursor, Bgra};
use crate::media::rules::{self, Pacer};
use crate::media::sink::{SourceState, VideoSink};
use crate::media::VideoOptions;

fn primary() -> HMONITOR {
    // SAFETY: no preconditions.
    unsafe { MonitorFromPoint(POINT { x: 0, y: 0 }, MONITOR_DEFAULTTOPRIMARY) }
}

pub fn primary_size() -> (u32, u32) {
    let mut info = MONITORINFO { cbSize: std::mem::size_of::<MONITORINFO>() as u32, ..Default::default() };
    // SAFETY: cbSize is set.
    if !unsafe { GetMonitorInfoW(primary(), &mut info) }.as_bool() {
        return (0, 0);
    }
    let r = info.rcMonitor;
    ((r.right - r.left).max(0) as u32, (r.bottom - r.top).max(0) as u32)
}

struct Gpu {
    device: ID3D11Device,
    context: ID3D11DeviceContext,
    staging: Option<(ID3D11Texture2D, u32, u32)>,
    pixels: Vec<u8>,
    width: u32,
    height: u32,
}

impl Gpu {
    fn new() -> windows::core::Result<Gpu> {
        let (mut device, mut context) = (None, None);
        // SAFETY: standard device creation with valid out pointers.
        unsafe {
            D3D11CreateDevice(None, D3D_DRIVER_TYPE_HARDWARE, HMODULE::default(), D3D11_CREATE_DEVICE_BGRA_SUPPORT, None, D3D11_SDK_VERSION, Some(&mut device), None, Some(&mut context))?;
        }
        let (Some(device), Some(context)) = (device, context) else { return Err(windows::core::Error::from(windows::Win32::Foundation::E_FAIL)) };
        Ok(Gpu { device, context, staging: None, pixels: Vec::new(), width: 0, height: 0 })
    }

    /// Copies the `width` x `height` top-left part of a captured texture into `pixels`.
    fn read(&mut self, texture: &ID3D11Texture2D, width: u32, height: u32) -> windows::core::Result<()> {
        // SAFETY: the staging texture matches the source's size and format; rows are copied within the mapped pitch.
        unsafe {
            let mut description = D3D11_TEXTURE2D_DESC::default();
            texture.GetDesc(&mut description);
            let (tw, th) = (description.Width, description.Height);
            if !matches!(&self.staging, Some((_, w, h)) if (*w, *h) == (tw, th)) {
                description.Usage = D3D11_USAGE_STAGING;
                description.BindFlags = 0;
                description.CPUAccessFlags = D3D11_CPU_ACCESS_READ.0 as u32;
                description.MiscFlags = 0;
                description.MipLevels = 1;
                description.ArraySize = 1;
                let mut staging = None;
                self.device.CreateTexture2D(&description, None, Some(&mut staging))?;
                self.staging = staging.map(|s| (s, tw, th));
            }
            let Some((staging, _, _)) = &self.staging else { return Ok(()) };
            self.context.CopyResource(staging, texture);
            let mut mapped = D3D11_MAPPED_SUBRESOURCE::default();
            self.context.Map(staging, 0, D3D11_MAP_READ, 0, Some(&mut mapped))?;
            (self.width, self.height) = (width.min(tw), height.min(th));
            let row = self.width as usize * 4;
            self.pixels.resize(row * self.height as usize, 0);
            for y in 0..self.height as usize {
                let from = (mapped.pData as *const u8).add(y * mapped.RowPitch as usize);
                std::ptr::copy_nonoverlapping(from, self.pixels[y * row..].as_mut_ptr(), row);
            }
            self.context.Unmap(staging, 0);
        }
        Ok(())
    }
}

trait Grabber {
    /// Reads a new picture into the GPU's `pixels` and returns its capture time, or None when nothing changed.
    fn grab(&mut self, gpu: &mut Gpu) -> windows::core::Result<Option<f64>>;
}

struct Graphics {
    pool: Direct3D11CaptureFramePool,
    session: GraphicsCaptureSession,
    device: IDirect3DDevice,
    size: windows::Graphics::SizeInt32,
}

impl Graphics {
    fn new(gpu: &Gpu) -> windows::core::Result<Graphics> {
        if !GraphicsCaptureSession::IsSupported()? {
            return Err(windows::core::Error::from(windows::Win32::Foundation::E_NOTIMPL));
        }
        let dxgi: IDXGIDevice = gpu.device.cast()?;
        // SAFETY: a live DXGI device and monitor handle.
        let (device, item) = unsafe {
            let device: IDirect3DDevice = CreateDirect3D11DeviceFromDXGIDevice(&dxgi)?.cast()?;
            let interop = factory::<GraphicsCaptureItem, IGraphicsCaptureItemInterop>()?;
            let item: GraphicsCaptureItem = interop.CreateForMonitor(primary())?;
            (device, item)
        };
        let size = item.Size()?;
        let pool = Direct3D11CaptureFramePool::CreateFreeThreaded(&device, DirectXPixelFormat::B8G8R8A8UIntNormalized, 2, size)?;
        let session = pool.CreateCaptureSession(&item)?;
        // Both are refused by older Windows: the cursor is on by default, and there the yellow border stays.
        let _ = session.SetIsCursorCaptureEnabled(true);
        let _ = session.SetIsBorderRequired(false);
        session.StartCapture()?;
        Ok(Graphics { pool, session, device, size })
    }
}

impl Grabber for Graphics {
    fn grab(&mut self, gpu: &mut Gpu) -> windows::core::Result<Option<f64>> {
        // Keep only the newest of what is waiting. An empty pool reads as an error with a success code.
        let mut latest = None;
        while let Ok(frame) = self.pool.TryGetNextFrame() {
            latest = Some(frame);
        }
        let Some(frame) = latest else { return Ok(None) };
        let content = frame.ContentSize()?;
        if (content.Width, content.Height) != (self.size.Width, self.size.Height) {
            self.size = content;
            self.pool.Recreate(&self.device, DirectXPixelFormat::B8G8R8A8UIntNormalized, 2, content)?;
            return Ok(None);
        }
        let access: IDirect3DDxgiInterfaceAccess = frame.Surface()?.cast()?;
        // SAFETY: the surface is a D3D11 texture.
        let texture: ID3D11Texture2D = unsafe { access.GetInterface()? };
        gpu.read(&texture, content.Width.max(0) as u32, content.Height.max(0) as u32)?;
        let time = frame.SystemRelativeTime()?.Duration as f64 / 1e7;
        let _ = frame.Close();
        Ok(Some(time))
    }
}

impl Drop for Graphics {
    fn drop(&mut self) {
        let _ = self.session.Close();
        let _ = self.pool.Close();
    }
}

struct Duplication {
    output: IDXGIOutputDuplication,
    /// The picture without the cursor, so the cursor can move over a still screen.
    clean: Vec<u8>,
    cursor: Option<(i32, i32)>,
}

impl Duplication {
    fn new(gpu: &Gpu) -> windows::core::Result<Duplication> {
        let dxgi: IDXGIDevice = gpu.device.cast()?;
        // SAFETY: enumerating the device's own adapter.
        unsafe {
            let adapter = dxgi.GetAdapter()?;
            let monitor = primary();
            let mut index = 0;
            loop {
                let output = adapter.EnumOutputs(index)?;
                if output.GetDesc()?.Monitor == monitor {
                    let output: IDXGIOutput1 = output.cast()?;
                    return Ok(Duplication { output: output.DuplicateOutput(&gpu.device)?, clean: Vec::new(), cursor: None });
                }
                index += 1;
            }
        }
    }

    fn cursor() -> Option<(i32, i32)> {
        let mut info = CURSORINFO { cbSize: std::mem::size_of::<CURSORINFO>() as u32, ..Default::default() };
        // SAFETY: cbSize is set.
        unsafe { GetCursorInfo(&mut info) }.ok()?;
        (info.flags.0 & CURSOR_SHOWING.0 != 0).then_some((info.ptScreenPos.x, info.ptScreenPos.y))
    }
}

impl Grabber for Duplication {
    fn grab(&mut self, gpu: &mut Gpu) -> windows::core::Result<Option<f64>> {
        let mut info = DXGI_OUTDUPL_FRAME_INFO::default();
        let mut resource = None;
        let mut fresh = false;
        // SAFETY: every acquired frame is released before the next call.
        match unsafe { self.output.AcquireNextFrame(5, &mut info, &mut resource) } {
            Ok(()) => {
                let result = match resource.and_then(|r| r.cast::<ID3D11Texture2D>().ok()) {
                    Some(texture) if info.LastPresentTime != 0 || self.clean.is_empty() => {
                        let mut d = D3D11_TEXTURE2D_DESC::default();
                        unsafe { texture.GetDesc(&mut d) };
                        fresh = d.Format == DXGI_FORMAT_B8G8R8A8_UNORM;
                        if fresh { gpu.read(&texture, d.Width, d.Height) } else { Ok(()) }
                    }
                    _ => Ok(()),
                };
                unsafe { self.output.ReleaseFrame()? };
                result?;
            }
            Err(e) if e.code() == DXGI_ERROR_WAIT_TIMEOUT => {}
            Err(e) => return Err(e),
        }
        let cursor = Duplication::cursor();
        if fresh {
            self.clean.clone_from(&gpu.pixels);
        } else if cursor == self.cursor || self.clean.is_empty() {
            return Ok(None);
        } else {
            gpu.pixels.clone_from(&self.clean);
        }
        self.cursor = cursor;
        if let Some((x, y)) = cursor {
            draw_cursor(&mut gpu.pixels, gpu.width as usize, gpu.height as usize, x, y);
        }
        Ok(Some(now_seconds()))
    }
}

fn open() -> windows::core::Result<(Gpu, Box<dyn Grabber>, &'static str)> {
    let gpu = Gpu::new()?;
    match Graphics::new(&gpu) {
        Ok(g) => Ok((gpu, Box::new(g), "")),
        Err(e) => {
            eprintln!("Windows.Graphics.Capture is not available ({e}); using desktop duplication");
            let d = Duplication::new(&gpu)?;
            Ok((gpu, Box::new(d), ", desktop duplication"))
        }
    }
}

pub fn run(options: VideoOptions, sink: VideoSink, stop: Arc<AtomicBool>, key: Arc<AtomicBool>, rate: Arc<std::sync::atomic::AtomicU32>) {
    let (mut gpu, mut grabber, how) = match open() {
        Ok(v) => v,
        Err(e) => return sink.base.state(SourceState::Failed(format!("The screen capture did not start: {e}"))),
    };
    let mut stage = Stage::new(sink, options.fps, rate);
    let mut pacer = Pacer::new(options.fps);
    // A picture that came too soon for the frame rate waits here, so the last change is never lost.
    let mut waiting: Option<f64> = None;
    let mut running = false;
    while !stop.load(Ordering::SeqCst) && stage.sink.base.alive() {
        match grabber.grab(&mut gpu) {
            Ok(Some(time)) => waiting = Some(time),
            Ok(None) => {}
            Err(e) => return stage.sink.base.state(SourceState::Failed(format!("The screen capture stopped: {e}"))),
        }
        let now = now_seconds();
        let result = if let Some(time) = waiting.filter(|_| pacer.take(now)) {
            waiting = None;
            let (w, h) = rules::fit(gpu.width, gpu.height, options.max_dimension);
            if !running {
                running = true;
                stage.sink.base.state(SourceState::Running(format!("Display {}x{}{how}", gpu.width, gpu.height)));
            }
            let image = Bgra { data: &gpu.pixels, width: gpu.width as usize, height: gpu.height as usize, stride: gpu.width as usize * 4 };
            stage.picture(&image, w, h, time, &key)
        } else if stage.has_picture() && waiting.is_none() && rules::should_repeat(now - stage.submitted_at, key.load(Ordering::SeqCst)) {
            stage.encode(now, &key)
        } else {
            Ok(())
        };
        if let Err(why) = result {
            return stage.sink.base.state(SourceState::Unavailable(why));
        }
        std::thread::sleep(Duration::from_millis(4));
    }
}
