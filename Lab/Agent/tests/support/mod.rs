//! A hidden Chrome with a throw-away profile, and two small local sites, for the website-test tests. Chrome is told
//! to resolve nothing but this machine, and never touches anybody's profile or keychain.

#![allow(dead_code)]

use std::collections::HashMap;
use std::process::{Child, Command, Stdio};
use std::sync::Arc;
use std::time::Duration;

use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::TcpListener;

pub fn chrome_binary() -> Option<&'static str> {
    [
        "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
        r"C:\Program Files\Google\Chrome\Application\chrome.exe",
        r"C:\Program Files (x86)\Google\Chrome\Application\chrome.exe",
        "/usr/bin/google-chrome",
    ]
    .into_iter()
    .find(|p| std::path::Path::new(p).exists())
}

pub struct Chrome {
    child: Child,
    pub port: u16,
    profile: Option<tempfile::TempDir>,
}

impl Chrome {
    /// `None` (with a line saying so) where there is no Chrome.
    pub async fn launch() -> Option<Chrome> {
        let Some(binary) = chrome_binary() else {
            eprintln!("skipped: Google Chrome is not installed here");
            return None;
        };
        let profile = tempfile::Builder::new().prefix("labweb-test-").tempdir().unwrap();
        let child = Command::new(binary)
            .args(["--headless=new", "--remote-debugging-port=0", "--no-first-run", "--no-default-browser-check", "--use-mock-keychain", "--password-store=basic"])
            .args(["--disable-background-networking", "--disable-component-update", "--disable-sync", "--disable-default-apps", "--no-proxy-server"])
            .args(["--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE localhost, EXCLUDE 127.0.0.1", "--site-per-process", "--window-size=1200,800"])
            .args(["--disable-renderer-backgrounding", "--disable-backgrounding-occluded-windows", "--disable-background-timer-throttling"])
            .arg(format!("--user-data-dir={}", profile.path().display()))
            .arg("about:blank")
            .stdin(Stdio::null())
            .stdout(Stdio::null())
            .stderr(Stdio::null())
            .spawn()
            .unwrap();
        let mut chrome = Chrome { child, port: 0, profile: Some(profile) };
        let file = chrome.profile.as_ref().unwrap().path().join("DevToolsActivePort");
        for _ in 0..400 {
            if let Some(port) = std::fs::read_to_string(&file).ok().and_then(|s| s.lines().next().and_then(|l| l.parse().ok())) {
                chrome.port = port;
                return Some(chrome);
            }
            tokio::time::sleep(Duration::from_millis(50)).await;
        }
        panic!("Chrome did not open a debugging port");
    }

    pub fn kill(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

impl Drop for Chrome {
    fn drop(&mut self) {
        // Ask first, so the helper processes go with it and let go of the profile.
        #[cfg(unix)]
        {
            // SAFETY: signalling our own child.
            unsafe { libc::kill(self.child.id() as i32, libc::SIGTERM) };
            for _ in 0..100 {
                if matches!(self.child.try_wait(), Ok(Some(_))) {
                    break;
                }
                std::thread::sleep(Duration::from_millis(20));
            }
        }
        self.kill();
        if let Some(dir) = self.profile.take() {
            let path = dir.path().to_path_buf();
            drop(dir);
            for _ in 0..20 {
                if !path.exists() || std::fs::remove_dir_all(&path).is_ok() {
                    break;
                }
                std::thread::sleep(Duration::from_millis(100));
            }
        }
    }
}

pub struct Page {
    pub status: u16,
    pub headers: String,
    pub body: String,
}

pub fn html(body: &str) -> Page {
    Page { status: 200, headers: "Content-Type: text/html; charset=utf-8\r\n".into(), body: body.into() }
}

/// Serves the pages by path (the query is ignored); anything else is a 404. Returns the port.
pub async fn serve(pages: HashMap<&'static str, Page>) -> u16 {
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let port = listener.local_addr().unwrap().port();
    let pages = Arc::new(pages);
    tokio::spawn(async move {
        while let Ok((mut s, _)) = listener.accept().await {
            let pages = pages.clone();
            tokio::spawn(async move {
                let mut head = Vec::new();
                let mut buf = [0u8; 2048];
                while !head.windows(4).any(|w| w == b"\r\n\r\n") {
                    match s.read(&mut buf).await {
                        Ok(0) | Err(_) => return,
                        Ok(n) => head.extend_from_slice(&buf[..n]),
                    }
                }
                let head = String::from_utf8_lossy(&head);
                let path = head.split_whitespace().nth(1).unwrap_or("/").split('?').next().unwrap_or("/");
                let missing = Page { status: 404, headers: "Content-Type: text/plain\r\n".into(), body: "no".into() };
                let p = pages.get(path).unwrap_or(&missing);
                // `Cache-Control: no-cache` keeps reloads honest and still allows the back-forward cache.
                let answer = format!("HTTP/1.1 {} X\r\n{}Cache-Control: no-cache\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}", p.status, p.headers, p.body.len(), p.body);
                let _ = s.write_all(answer.as_bytes()).await;
            });
        }
    });
    port
}
