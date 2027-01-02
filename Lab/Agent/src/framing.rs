//! Message framing inside TLS. WifiCamWire rides a WebSocket, which already separates text from
//! binary messages; a raw TLS stream needs the same two things, so each message is:
//!
//! ```text
//! u32 big-endian length N (counts the kind byte and the body, so N >= 1)
//! u8  kind            1 = text (UTF-8 JSON), 2 = binary (a WifiCamWire frame)
//! [N-1] body
//! ```
//!
//! Largest message: 8 MiB, the same bound as `WebSocketParser.maxMessageBytes` in
//! App/WifiCam/WebSocketFraming.swift.

use std::io;

use tokio::io::{AsyncRead, AsyncReadExt, AsyncWrite, AsyncWriteExt};

pub const MAX_MESSAGE_BYTES: usize = 8 * 1024 * 1024;
pub const KIND_TEXT: u8 = 1;
pub const KIND_BINARY: u8 = 2;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Frame {
    Text(String),
    Binary(Vec<u8>),
}

pub fn encode(frame: &Frame) -> Vec<u8> {
    let (kind, body): (u8, &[u8]) = match frame {
        Frame::Text(s) => (KIND_TEXT, s.as_bytes()),
        Frame::Binary(b) => (KIND_BINARY, b),
    };
    let mut out = Vec::with_capacity(5 + body.len());
    out.extend_from_slice(&((body.len() + 1) as u32).to_be_bytes());
    out.push(kind);
    out.extend_from_slice(body);
    out
}

pub async fn write_frame<W: AsyncWrite + Unpin>(w: &mut W, frame: &Frame) -> io::Result<()> {
    let bytes = encode(frame);
    if bytes.len() - 4 > MAX_MESSAGE_BYTES {
        return Err(io::Error::new(io::ErrorKind::InvalidInput, "message too large"));
    }
    w.write_all(&bytes).await?;
    w.flush().await
}

/// `Ok(None)` on a clean end of stream between messages.
pub async fn read_frame<R: AsyncRead + Unpin>(r: &mut R) -> io::Result<Option<Frame>> {
    read_frame_max(r, MAX_MESSAGE_BYTES).await
}

/// `read_frame` with a smaller bound: nothing longer is read, or made room for.
pub async fn read_frame_max<R: AsyncRead + Unpin>(r: &mut R, max: usize) -> io::Result<Option<Frame>> {
    let mut len = [0u8; 4];
    match r.read_exact(&mut len).await {
        Ok(_) => {}
        Err(e) if e.kind() == io::ErrorKind::UnexpectedEof => return Ok(None),
        Err(e) => return Err(e),
    }
    let n = u32::from_be_bytes(len) as usize;
    if n == 0 || n > max + 1 {
        return Err(io::Error::new(io::ErrorKind::InvalidData, "bad message length"));
    }
    let mut buf = vec![0u8; n];
    r.read_exact(&mut buf).await?;
    let kind = buf[0];
    let body = buf.split_off(1);
    match kind {
        KIND_TEXT => String::from_utf8(body)
            .map(|s| Some(Frame::Text(s)))
            .map_err(|_| io::Error::new(io::ErrorKind::InvalidData, "text message is not UTF-8")),
        KIND_BINARY => Ok(Some(Frame::Binary(body))),
        _ => Err(io::Error::new(io::ErrorKind::InvalidData, "unknown message kind")),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn roundtrips_text_and_binary() {
        let (mut a, mut b) = tokio::io::duplex(1024);
        write_frame(&mut a, &Frame::Text("hi".into())).await.unwrap();
        write_frame(&mut a, &Frame::Binary(vec![1, 2, 3])).await.unwrap();
        drop(a);
        assert_eq!(read_frame(&mut b).await.unwrap(), Some(Frame::Text("hi".into())));
        assert_eq!(read_frame(&mut b).await.unwrap(), Some(Frame::Binary(vec![1, 2, 3])));
        assert_eq!(read_frame(&mut b).await.unwrap(), None);
    }

    #[test]
    fn layout_is_length_kind_body() {
        assert_eq!(encode(&Frame::Text("ab".into())), vec![0, 0, 0, 3, 1, b'a', b'b']);
        assert_eq!(encode(&Frame::Binary(vec![9])), vec![0, 0, 0, 2, 2, 9]);
    }

    #[tokio::test]
    async fn refuses_oversize_zero_and_unknown_kind() {
        let mut huge: &[u8] = &[0xFF, 0xFF, 0xFF, 0xFF, 1];
        assert!(read_frame(&mut huge).await.is_err());
        let mut zero: &[u8] = &[0, 0, 0, 0];
        assert!(read_frame(&mut zero).await.is_err());
        let mut odd: &[u8] = &[0, 0, 0, 2, 7, 1];
        assert!(read_frame(&mut odd).await.is_err());
    }
}
