//! Just enough of a WebSocket client for Chrome's debugging port: text messages, fragments, ping and close, no
//! extensions, plain TCP to 127.0.0.1 only (the port is never anywhere else).

use std::io;

use base64::Engine as _;
use tokio::io::{AsyncBufRead, AsyncBufReadExt, AsyncReadExt, AsyncWrite, AsyncWriteExt, BufReader};
use tokio::net::tcp::{OwnedReadHalf, OwnedWriteHalf};
use tokio::net::TcpStream;

/// Larger than anything Chrome sends about a page; a bound so a broken peer cannot exhaust memory.
const MAX_MESSAGE: usize = 64 * 1024 * 1024;

pub const TEXT: u8 = 0x1;
pub const CLOSE: u8 = 0x8;
pub const PING: u8 = 0x9;
pub const PONG: u8 = 0xA;

pub type Reader = BufReader<OwnedReadHalf>;

fn bad(why: &str) -> io::Error {
    io::Error::new(io::ErrorKind::InvalidData, why.to_string())
}

async fn open(port: u16) -> io::Result<(Reader, OwnedWriteHalf)> {
    let s = TcpStream::connect(("127.0.0.1", port)).await?;
    s.set_nodelay(true)?;
    let (r, w) = s.into_split();
    Ok((BufReader::new(r), w))
}

/// Reads an HTTP response head: the status line and `Content-Length`.
async fn head<R: AsyncBufRead + Unpin>(r: &mut R) -> io::Result<(String, Option<usize>)> {
    let mut status = String::new();
    r.read_line(&mut status).await?;
    let mut length = None;
    for _ in 0..100 {
        let mut line = String::new();
        if r.read_line(&mut line).await? == 0 {
            return Err(bad("the response ended early"));
        }
        if line.trim().is_empty() {
            return Ok((status, length));
        }
        if let Some((k, v)) = line.split_once(':') {
            if k.eq_ignore_ascii_case("content-length") {
                length = v.trim().parse().ok();
            }
        }
    }
    Err(bad("too many headers"))
}

/// The path of the browser's own debugger socket, from `/json/version`.
pub async fn browser_path(port: u16) -> io::Result<String> {
    let (mut r, mut w) = open(port).await?;
    w.write_all(format!("GET /json/version HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nConnection: close\r\n\r\n").as_bytes()).await?;
    let (_, length) = head(&mut r).await?;
    let length = length.filter(|n| *n < 65536).ok_or_else(|| bad("no length"))?;
    let mut body = vec![0; length];
    r.read_exact(&mut body).await?;
    let v: serde_json::Value = serde_json::from_slice(&body)?;
    let url = v["webSocketDebuggerUrl"].as_str().ok_or_else(|| bad("no debugger address"))?;
    // Only the path is taken: the host is always this machine.
    url.find("/devtools/").map(|i| url[i..].to_string()).ok_or_else(|| bad("unexpected debugger address"))
}

pub async fn connect(port: u16, path: &str) -> io::Result<(Reader, OwnedWriteHalf)> {
    let (mut r, mut w) = open(port).await?;
    let key = base64::engine::general_purpose::STANDARD.encode(rand::random::<[u8; 16]>());
    let request = format!(
        "GET {path} HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n\r\n"
    );
    w.write_all(request.as_bytes()).await?;
    let (status, _) = head(&mut r).await?;
    if !status.contains(" 101 ") {
        return Err(bad("the debugger refused the connection"));
    }
    Ok((r, w))
}

/// One masked frame (a client must mask), written in one piece.
pub async fn write<W: AsyncWrite + Unpin>(w: &mut W, opcode: u8, payload: &[u8]) -> io::Result<()> {
    let mut f = Vec::with_capacity(payload.len() + 14);
    f.push(0x80 | opcode);
    match payload.len() {
        n if n < 126 => f.push(0x80 | n as u8),
        n if n <= 0xFFFF => {
            f.push(0x80 | 126);
            f.extend_from_slice(&(n as u16).to_be_bytes());
        }
        n => {
            f.push(0x80 | 127);
            f.extend_from_slice(&(n as u64).to_be_bytes());
        }
    }
    let mask: [u8; 4] = rand::random();
    f.extend_from_slice(&mask);
    f.extend(payload.iter().enumerate().map(|(i, b)| b ^ mask[i % 4]));
    w.write_all(&f).await
}

/// The next message: `(opcode, payload)`, fragments joined. A control frame between fragments is returned on its
/// own, so `partial` keeps what has arrived of the message.
pub async fn read<R: tokio::io::AsyncRead + Unpin>(r: &mut R, partial: &mut Vec<u8>) -> io::Result<(u8, Vec<u8>)> {
    loop {
        let mut h = [0u8; 2];
        r.read_exact(&mut h).await?;
        let (fin, opcode, masked) = (h[0] & 0x80 != 0, h[0] & 0x0F, h[1] & 0x80 != 0);
        let length = match h[1] & 0x7F {
            126 => r.read_u16().await? as u64,
            127 => r.read_u64().await?,
            n => n as u64,
        };
        if masked || length > (MAX_MESSAGE - partial.len().min(MAX_MESSAGE)) as u64 {
            return Err(bad("bad frame"));
        }
        let mut body = vec![0; length as usize];
        r.read_exact(&mut body).await?;
        if opcode >= CLOSE {
            return Ok((opcode, body));
        }
        if partial.is_empty() {
            *partial = body;
        } else {
            partial.extend_from_slice(&body);
        }
        if fin {
            return Ok((TEXT, std::mem::take(partial)));
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn fragments_are_joined_and_a_ping_in_between_is_handed_over() {
        // "he" (not final), ping, "llo" (final continuation).
        let wire: Vec<u8> = vec![0x01, 2, b'h', b'e', 0x89, 1, b'!', 0x80, 3, b'l', b'l', b'o'];
        let (mut r, mut partial) = (&wire[..], Vec::new());
        assert_eq!(read(&mut r, &mut partial).await.unwrap(), (PING, b"!".to_vec()));
        assert_eq!(read(&mut r, &mut partial).await.unwrap(), (TEXT, b"hello".to_vec()));
    }

    #[tokio::test]
    async fn written_frames_are_masked_and_carry_their_length() {
        for n in [0usize, 125, 126, 70_000] {
            let mut out = Vec::new();
            write(&mut out, TEXT, &vec![7; n]).await.unwrap();
            assert_eq!(out[0], 0x81);
            assert_eq!(out[1] & 0x80, 0x80);
            let (len, at) = match out[1] & 0x7F {
                126 => (u16::from_be_bytes([out[2], out[3]]) as usize, 4),
                127 => (u64::from_be_bytes(out[2..10].try_into().unwrap()) as usize, 10),
                l => (l as usize, 2),
            };
            assert_eq!(len, n);
            let mask = &out[at..at + 4];
            assert!(out[at + 4..].iter().enumerate().all(|(i, b)| b ^ mask[i % 4] == 7));
        }
    }
}
