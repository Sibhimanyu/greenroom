//! The signalling stand-in: plain HTTP on 127.0.0.1, short polls, no WebSocket. It plays the server
//! (serves the page, signs permissions, holds the offer and the answer until each side asks).

use crate::permission::Signer;
use serde_json::{json, Value};
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::{Arc, Mutex};
use std::time::{SystemTime, UNIX_EPOCH};

#[derive(Default)]
pub struct Mailbox {
    /// The browser's offer with its permission, until the agent takes it.
    pub offer: Option<Value>,
    pub answer: Option<Value>,
    pub report: Option<Value>,
}

pub fn epoch_ms() -> f64 {
    SystemTime::now().duration_since(UNIX_EPOCH).expect("clock").as_secs_f64() * 1000.0
}

pub fn serve(listener: TcpListener, signer: Arc<Signer>, mail: Arc<Mutex<Mailbox>>) {
    std::thread::spawn(move || {
        for stream in listener.incoming().flatten() {
            let (signer, mail) = (signer.clone(), mail.clone());
            std::thread::spawn(move || handle(stream, &signer, &mail));
        }
    });
}

fn handle(mut stream: TcpStream, signer: &Signer, mail: &Mutex<Mailbox>) -> Option<()> {
    let mut reader = BufReader::new(stream.try_clone().ok()?);
    let mut first = String::new();
    reader.read_line(&mut first).ok()?;
    let mut length = 0usize;
    loop {
        let mut line = String::new();
        reader.read_line(&mut line).ok()?;
        if line.trim().is_empty() {
            break;
        }
        if let Some(v) = line.to_ascii_lowercase().strip_prefix("content-length:") {
            length = v.trim().parse().ok()?;
        }
    }
    let mut body = vec![0; length.min(8 << 20)];
    reader.read_exact(&mut body).ok()?;
    let json_body: Value = serde_json::from_slice(&body).unwrap_or(Value::Null);
    let path = first.split_whitespace().nth(1)?.split('?').next()?;
    let (kind, out) = match path {
        "/" => ("text/html", include_str!("../receiver.html").to_string()),
        "/time" => ("application/json", json!({ "ms": epoch_ms() }).to_string()),
        "/permission" => {
            let now = (epoch_ms() / 1000.0) as u64;
            let mut fingerprint = json_body["fingerprint"].as_str()?.to_string();
            let case = json_body["case"].as_str().unwrap_or("ok");
            // The refusal cases: a permission naming someone else's certificate, or one that has run out.
            if case == "wrongfp" || case == "stolen" {
                fingerprint = vec!["AB"; 32].join(":");
            }
            let expires = if case == "expired" { now - 1 } else { now + 110 };
            let (text, signature) = signer.issue(&fingerprint, expires);
            ("application/json", json!({"permission": text, "signature": signature}).to_string())
        }
        "/offer" => {
            mail.lock().ok()?.offer = Some(json_body);
            ("application/json", "{}".into())
        }
        "/answer" => ("application/json", mail.lock().ok()?.answer.clone().unwrap_or(json!({})).to_string()),
        "/report" => {
            mail.lock().ok()?.report = Some(json_body);
            ("application/json", "{}".into())
        }
        _ => ("text/plain", String::new()),
    };
    write!(stream, "HTTP/1.1 200 OK\r\nContent-Type: {kind}\r\nContent-Length: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n{out}", out.len()).ok()
}
