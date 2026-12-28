//! A small Chrome DevTools Protocol client over one socket, with flat sessions. A reader task takes everything off
//! the socket as it arrives, so waiting for one answer never holds up events (or Chrome). `send` does not wait at
//! all: page set-up is pipelined, because a paused or busy page may not answer until later.

use std::collections::HashMap;
use std::io;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use serde_json::{json, Value};
use tokio::sync::{mpsc, oneshot};
use tokio::task::JoinHandle;

use super::ws;

/// Something Chrome said by itself. `session` is absent for the browser's own events.
#[derive(Debug)]
pub struct Event {
    pub method: String,
    pub params: Value,
    pub session: Option<String>,
}

/// Events nobody here reads, dropped at once: a page that logs in a loop must not fill the queue.
const IGNORED: &[&str] = &["Runtime.consoleAPICalled", "Network.dataReceived", "Network.requestWillBeSentExtraInfo", "Network.responseReceivedExtraInfo"];

type Pending = Arc<Mutex<Option<HashMap<u64, oneshot::Sender<Result<Value, String>>>>>>;

struct Inner {
    tx: mpsc::UnboundedSender<(u8, Vec<u8>)>,
    next: AtomicU64,
    pending: Pending,
    tasks: [JoinHandle<()>; 2],
}

impl Drop for Inner {
    fn drop(&mut self) {
        self.tasks.iter().for_each(JoinHandle::abort);
    }
}

#[derive(Clone)]
pub struct Cdp(Arc<Inner>);

impl Cdp {
    /// Connects to the browser listening on 127.0.0.1:`port`. The event channel closes when Chrome goes.
    pub async fn connect(port: u16) -> io::Result<(Cdp, mpsc::UnboundedReceiver<Event>)> {
        let path = ws::browser_path(port).await?;
        let (mut reader, mut writer) = ws::connect(port, &path).await?;
        let (tx, mut rx) = mpsc::unbounded_channel::<(u8, Vec<u8>)>();
        let (event_tx, event_rx) = mpsc::unbounded_channel();
        let pending: Pending = Arc::new(Mutex::new(Some(HashMap::new())));
        let write = tokio::spawn(async move {
            while let Some((opcode, payload)) = rx.recv().await {
                if ws::write(&mut writer, opcode, &payload).await.is_err() {
                    break;
                }
            }
        });
        let (waiting, pong) = (pending.clone(), tx.clone());
        let read = tokio::spawn(async move {
            let mut partial = Vec::new();
            while let Ok((opcode, body)) = ws::read(&mut reader, &mut partial).await {
                match opcode {
                    ws::PING => {
                        let _ = pong.send((ws::PONG, body));
                    }
                    ws::CLOSE => break,
                    ws::TEXT => dispatch(&body, &waiting, &event_tx),
                    _ => {}
                }
            }
            // Whoever is waiting for an answer is told there will be none.
            waiting.lock().unwrap().take();
        });
        Ok((Cdp(Arc::new(Inner { tx, next: AtomicU64::new(1), pending, tasks: [write, read] })), event_rx))
    }

    fn post(&self, id: u64, method: &str, params: Value, session: Option<&str>) {
        let mut m = json!({"id": id, "method": method, "params": params});
        if let Some(s) = session {
            m["sessionId"] = json!(s);
        }
        let _ = self.0.tx.send((ws::TEXT, m.to_string().into_bytes()));
    }

    /// Sends and does not wait.
    pub fn send(&self, session: Option<&str>, method: &str, params: Value) {
        self.post(self.0.next.fetch_add(1, Ordering::Relaxed), method, params, session);
    }

    pub async fn call(&self, session: Option<&str>, method: &str, params: Value, limit: Duration) -> Result<Value, String> {
        let id = self.0.next.fetch_add(1, Ordering::Relaxed);
        let (tx, rx) = oneshot::channel();
        match self.0.pending.lock().unwrap().as_mut() {
            Some(p) => p.insert(id, tx),
            None => return Err("closed".into()),
        };
        self.post(id, method, params, session);
        let answer = tokio::time::timeout(limit, rx).await;
        if let Some(p) = self.0.pending.lock().unwrap().as_mut() {
            p.remove(&id);
        }
        match answer {
            Ok(Ok(r)) => r,
            Ok(Err(_)) => Err("closed".into()),
            Err(_) => Err("timed out".into()),
        }
    }
}

fn dispatch(body: &[u8], pending: &Pending, events: &mpsc::UnboundedSender<Event>) {
    let Ok(mut v) = serde_json::from_slice::<Value>(body) else { return };
    if let Some(id) = v["id"].as_u64() {
        let waiting = pending.lock().unwrap().as_mut().and_then(|p| p.remove(&id));
        if let Some(tx) = waiting {
            let _ = tx.send(match v.get("error") {
                Some(e) => Err(e["message"].as_str().unwrap_or("error").to_string()),
                None => Ok(v["result"].take()),
            });
        }
        return;
    }
    let Some(method) = v["method"].as_str().map(str::to_string) else { return };
    if IGNORED.contains(&method.as_str()) {
        return;
    }
    let session = v["sessionId"].as_str().map(str::to_string);
    let _ = events.send(Event { method, params: v["params"].take(), session });
}
