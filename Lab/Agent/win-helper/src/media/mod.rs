//! Capture and encoding (owner: helper-core).
//! screen.rs: Windows.Graphics.Capture (or DXGI desktop duplication), excluding the helper's own windows.
//! camera.rs: Media Foundation source reader. h264.rs: Media Foundation H.264 encoder (hardware MFT first) -> avcC + frames.
//! audio.rs: WASAPI mic capture and loopback (what the PC plays, `sound`). opus.rs: Opus encode/decode.
//! talk.rs: plays the control room's voice (stream 4) through WASAPI render.

#[derive(Debug)]
pub enum MediaCmd {
    /// The whole `capture.start` message.
    Start(serde_json::Value),
    Stop,
    Keyframe(String),
    TalkOn,
    TalkOff,
    /// A stream-4 WifiCamWire frame (Opus block).
    TalkFrame(Vec<u8>),
}
