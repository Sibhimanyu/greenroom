//! A live web session end to end: the real `server/lab` code, the real agent, the real Swift helper in `--selftest`
//! mode (synthetic screen, camera, microphone, overlay, injector and speaker: nothing on this machine is captured or
//! typed into) and the real live page in a headless Chrome. Everything on loopback.
//!
//! Ignored by default (needs Node, Chrome and the built helper):
//! `LABHELPER_BIN=… cargo test --test live -- --ignored --nocapture`

#![cfg(target_os = "macos")]

use std::io::{BufRead, BufReader, Write};
use std::os::unix::fs::PermissionsExt;
use std::process::{Child, ChildStdin, Command, Stdio};
use std::sync::atomic::Ordering;
use std::sync::mpsc::{channel, Receiver};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use labagent::agent::{self, AgentConfig};
use labagent::config::StateDir;
use labagent::lab::LabClient;
use serde_json::{json, Value};

struct Killed(Child);
impl Drop for Killed {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

fn epoch_ms() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_millis() as u64
}

/// What the synthetic helper said it was asked to do, and when.
type Seen = Arc<Mutex<Vec<(u64, Value)>>>;

fn follow(out: impl std::io::Read + Send + 'static, seen: Seen) {
    std::thread::spawn(move || {
        for line in BufReader::new(out).lines().map_while(Result::ok) {
            if let Some(v) = line.strip_prefix("SELFTEST ").and_then(|j| serde_json::from_str::<Value>(j).ok()) {
                seen.lock().unwrap().push((epoch_ms(), v));
            }
        }
    });
}

fn events(seen: &Seen, name: &str) -> Vec<(u64, Value)> {
    seen.lock().unwrap().iter().filter(|(_, v)| v["event"] == name).cloned().collect()
}

/// The injected actions, as the synthetic injector printed them.
fn injected(seen: &Seen) -> Vec<(u64, String)> {
    events(seen, "inject").into_iter().map(|(t, v)| (t, v["action"].as_str().unwrap_or("").to_string())).collect()
}

/// `key(code: 0, down: true, …)`, with the Mac's key code for a letter.
fn key(code: u32, down: bool) -> String {
    format!("key(code: {code}, down: {down}")
}

fn presses(seen: &Seen, code: u32) -> (usize, usize) {
    let all = injected(seen);
    (all.iter().filter(|(_, a)| a.contains(&key(code, true))).count(), all.iter().filter(|(_, a)| a.contains(&key(code, false))).count())
}

fn cpu_seconds() -> f64 {
    // SAFETY: getrusage fills the struct it is given.
    let u = unsafe {
        let mut u: libc::rusage = std::mem::zeroed();
        libc::getrusage(libc::RUSAGE_SELF, &mut u);
        u
    };
    let t = |v: libc::timeval| v.tv_sec as f64 + v.tv_usec as f64 / 1e6;
    t(u.ru_utime) + t(u.ru_stime)
}

/// Another process's CPU time, from `ps` (`mm:ss.cc`).
fn process_seconds(pid: u32) -> f64 {
    let out = Command::new("/bin/ps").args(["-o", "time=", "-p", &pid.to_string()]).output().unwrap();
    String::from_utf8_lossy(&out.stdout).trim().split(':').fold(0.0, |a, p| a * 60.0 + p.parse::<f64>().unwrap_or(0.0))
}

struct Page {
    stdin: ChildStdin,
    lines: Receiver<String>,
}

impl Page {
    fn say(&mut self, line: &str) {
        writeln!(self.stdin, "{line}").unwrap();
    }
    async fn hear(&mut self) -> String {
        for _ in 0..6000 {
            if let Ok(l) = self.lines.try_recv() {
                assert!(!l.starts_with("FAIL"), "the page: {l}");
                return l;
            }
            tokio::time::sleep(Duration::from_millis(20)).await;
        }
        panic!("the page said nothing for two minutes");
    }
}

async fn admin(socket: &std::path::Path, request: Value) -> Value {
    let reply = agent::admin_ask(socket, request).await.unwrap();
    assert!(reply.ok, "{:?}", reply.error);
    reply.data.unwrap_or_default()
}

#[tokio::test(flavor = "multi_thread")]
#[ignore = "needs Node, Chrome and the built helper"]
async fn the_real_page_server_agent_and_helper_run_a_session() {
    let bin = std::env::var_os("LABHELPER_BIN").expect("LABHELPER_BIN (helper/build.sh builds it)");
    let dir = tempfile::Builder::new().prefix("lv").tempdir_in("/tmp").unwrap();
    // Chrome will not use a 127.0.0.1 candidate without being told to, and this stays on loopback.
    let chrome = dir.path().join("chrome");
    std::fs::write(&chrome, "#!/bin/sh\nexec \"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome\" --allow-loopback-in-peer-connection \"$@\"\n").unwrap();
    std::fs::set_permissions(&chrome, std::fs::Permissions::from_mode(0o700)).unwrap();

    // Lab's server runs some of Greenroom's modules, copied in by its build (not in git).
    let build = concat!(env!("CARGO_MANIFEST_DIR"), "/../../server/lab/build.sh");
    assert!(Command::new("bash").arg(build).stdout(Stdio::null()).status().unwrap().success(), "server/lab/build.sh");

    let mut node = Killed(
        Command::new("node")
            .arg(concat!(env!("CARGO_MANIFEST_DIR"), "/tests/server/live_server.js"))
            .env("CHROME_PATH", &chrome)
            .env("LAB_NEWEST", env!("CARGO_PKG_VERSION"))
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .spawn()
            .expect("node"),
    );
    let (tx, lines) = channel();
    let out = node.0.stdout.take().unwrap();
    std::thread::spawn(move || BufReader::new(out).lines().map_while(Result::ok).for_each(|l| drop(tx.send(l))));
    let mut page = Page { stdin: node.0.stdin.take().unwrap(), lines };
    let zoho = page.hear().await.strip_prefix("ZOHO ").expect("the pretend Zoho").to_string();
    let server = format!("http://127.0.0.1:{}", page.hear().await.strip_prefix("PORT ").expect("a port"));

    let state = StateDir::new(dir.path().join("state"));
    let mut cfg = AgentConfig::loopback(state.clone());
    cfg.bind.addr.set_port(0);
    cfg.lab = Some(Arc::new(LabClient::system()));
    // The helper converts a take's sound when it is finished.
    cfg.record_tool = Some(bin.clone().into());
    let faults = cfg.live_faults.clone();
    // Debug builds only: uploads go to the pretend Zoho instead of Zoho's hosts.
    cfg.record_faults.zoho.set(zoho).unwrap();
    let (helper_sock, admin_sock) = (cfg.helper_socket.clone(), cfg.admin_socket.clone());
    let running = agent::start(cfg).await.unwrap();

    let seen: Seen = Default::default();
    let mut helper = Killed(Command::new(&bin).arg("--selftest").arg("--socket").arg(&helper_sock).stdout(Stdio::piped()).stderr(Stdio::null()).spawn().expect("the helper"));
    follow(helper.0.stdout.take().unwrap(), seen.clone());

    // grlab join, as a person at the laptop does it
    let code = admin(&admin_sock, json!({"cmd": "lab.join", "server": server})).await["code"].as_str().unwrap().to_string();
    page.say(&format!("CODE {code}"));
    assert_eq!(page.hear().await, "CLAIMED");
    assert_eq!(admin(&admin_sock, json!({"cmd": "lab.joined"})).await["state"], "claimed");
    admin(&admin_sock, json!({"cmd": "lab.confirm", "yes": true})).await;
    let status = admin(&admin_sock, json!({"cmd": "status"})).await;
    let kid = status["live"]["key"].as_str().expect("the server's key is pinned at joining").to_string();
    assert_eq!(kid.len(), 16);
    tokio::time::sleep(Duration::from_secs(2)).await;
    page.say("READY");

    let (mut sent, mut delays, mut measured) = (Vec::new(), Vec::new(), String::new());
    let record = |request: Value| admin(&admin_sock, request);
    loop {
        let line = page.hear().await;
        let (word, rest) = line.split_once(' ').unwrap_or((&line, ""));
        match word {
            "STEP" => eprintln!("step: {rest}"),
            "STATS" => eprintln!("browser: {rest}"),
            "SENT" => sent.push(rest.parse::<u64>().unwrap()),
            "MEASURE" => {
                let pid = helper.0.id();
                let (at, agent0, helper0) = (Instant::now(), cpu_seconds(), process_seconds(pid));
                tokio::time::sleep(Duration::from_secs(10)).await;
                let s = at.elapsed().as_secs_f64();
                measured = format!("cpu while recording and sending to one browser, percent of one core: agent {:.1}, synthetic helper {:.1}", 100.0 * (cpu_seconds() - agent0) / s, 100.0 * (process_seconds(pid) - helper0) / s);
                page.say("OK");
            }
            "FAULT" => {
                let (loss, delay) = match rest {
                    "lossy" => (100, 60),
                    "black" => (1000, 0),
                    _ => (0, 0),
                };
                faults.loss_permille.store(loss, Ordering::SeqCst);
                faults.delay_ms.store(delay, Ordering::SeqCst);
                page.say("OK");
            }
            "CHECK" => {
                // The tester's menu bar item, once the agent has caught up.
                let expected = match rest {
                    "recording" => Some("recording"),
                    "stopped" => Some("watched"),
                    "ended" => Some("none"),
                    _ => None,
                };
                if let Some(state) = expected {
                    for _ in 0..100 {
                        if events(&seen, "indicator").last().is_some_and(|(_, v)| v["state"] == state) {
                            break;
                        }
                        tokio::time::sleep(Duration::from_millis(100)).await;
                    }
                }
                match rest {
                    "recording" => {
                        let r = record(json!({"cmd": "record.state"})).await;
                        assert_eq!((r["recording"].as_bool(), r["take"].as_u64()), (Some(true), Some(1)), "{r}");
                        assert_eq!(record(json!({"cmd": "status"})).await["live"]["on"], true);
                    }
                    "held" => {
                        // The Mac's key codes: a 0, x 7, q 12, z 6.
                        assert_eq!(presses(&seen, 0), (20, 20), "{:?}", injected(&seen));
                        assert_eq!(presses(&seen, 7), (1, 0), "held, and kept by its holds");
                        assert!(injected(&seen).iter().any(|(_, a)| a.starts_with("button(") && a.contains("down: true")));
                        let downs: Vec<u64> = injected(&seen).iter().filter(|(_, a)| a.contains(&key(0, true))).map(|(t, _)| *t).collect();
                        delays = sent.iter().zip(downs).map(|(s, d)| d.saturating_sub(*s)).collect();
                    }
                    "released" => assert_eq!(presses(&seen, 7), (1, 1), "losing the focus lets go"),
                    "talked-and-drew" => {
                        assert!(!events(&seen, "speaker.start").is_empty(), "the speaker opened");
                        assert!(!events(&seen, "speaker.play").is_empty(), "the page's microphone was played");
                        assert!(!events(&seen, "overlay.update").is_empty(), "a stroke was drawn");
                    }
                    "lossy" => {
                        let (down, up) = presses(&seen, 12);
                        eprintln!("10 % loss and 60 ms each way: 20 presses, {down} downs and {up} ups reached the helper");
                        assert!(down > 0 && down == up, "every key that went down came up: {down} {up}");
                    }
                    "pressed" => {
                        for _ in 0..150 {
                            if presses(&seen, 6).0 > 0 {
                                break;
                            }
                            tokio::time::sleep(Duration::from_millis(100)).await;
                        }
                        assert_eq!(presses(&seen, 6), (1, 0), "down, and kept by its holds");
                    }
                    "black" => {
                        let (down, up) = presses(&seen, 6);
                        assert_eq!((down, up), (1, 1), "a held key is let go when the holds stop");
                    }
                    "stopped" => {
                        for _ in 0..100 {
                            if record(json!({"cmd": "record.list"})).await[0]["state"] == "finished" {
                                break;
                            }
                            tokio::time::sleep(Duration::from_millis(100)).await;
                        }
                        let list = record(json!({"cmd": "record.list"})).await;
                        assert_eq!(list[0]["state"], "finished", "{list}");
                        assert!(list[0]["seconds"].as_f64().unwrap_or(0.0) > 5.0, "{list}");
                    }
                    "next-tester" => {
                        assert!(events(&seen, "web.launch").len() >= 2, "a fresh browser for the next tester");
                        assert!(!events(&seen, "gaze.show").is_empty() || seen.lock().unwrap().iter().any(|(_, v)| v["event"].as_str().is_some_and(|e| e.starts_with("gaze"))), "a new calibration");
                    }
                    "ended" => {
                        assert_eq!(record(json!({"cmd": "status"})).await["live"]["on"], false);
                        let r = record(json!({"cmd": "record.state"})).await;
                        assert_eq!(r["recording"], false, "{r}");
                        assert!(record(json!({"cmd": "record.list"})).await.as_array().unwrap().len() <= 1, "one take; it may already be uploaded");
                        let mut states: Vec<String> = events(&seen, "indicator").iter().filter_map(|(_, v)| v["state"].as_str().map(str::to_string)).collect();
                        states.dedup();
                        assert_eq!(states, ["watched", "recording", "watched", "none"]);
                        assert!(events(&seen, "identify.show").is_empty(), "no card at the start or the end");
                        let said = events(&seen, "indicator");
                        assert!(said.iter().all(|(_, v)| !v["line"].as_str().unwrap_or("").contains("Tester")), "the tester's label is not shown: {said:?}");
                    }
                    other => panic!("unknown check {other}"),
                }
                eprintln!("checked: {rest}");
                page.say("OK");
            }
            "DONE" => break,
            other => panic!("unexpected from the page: {other} {rest}"),
        }
    }
    // The session is over, so the take is sent, and the laptop's copy goes once the server has checked it.
    let began = Instant::now();
    while !record(json!({"cmd": "record.list"})).await.as_array().unwrap().is_empty() {
        assert!(began.elapsed() < Duration::from_secs(90), "the take was never uploaded: {}", record(json!({"cmd": "record.list"})).await);
        tokio::time::sleep(Duration::from_millis(500)).await;
    }
    page.say("UPLOADED");
    let has = loop {
        let line = page.hear().await;
        match line.strip_prefix("STEP ") {
            Some(step) => eprintln!("step: {step}"),
            None => break line,
        }
    };
    let has: Value = serde_json::from_str(has.strip_prefix("ZOHOHAS ").expect("what Zoho has")).unwrap();
    let names = has["names"].to_string();
    for name in ["Take 1 - ", "Take 1.lab.json", "lab-web.json", "greenroom-share.json"] {
        assert!(names.contains(name), "{name} is not in {names}");
    }
    eprintln!("uploaded: {has}");
    delays.sort_unstable();
    let at = |q: f64| delays.get(((delays.len().max(1) - 1) as f64 * q) as usize).copied().unwrap_or(0);
    eprintln!("key press, page to the helper's injector, ms: median {}, 95th {}, worst {} of {}", at(0.5), at(0.95), at(1.0), delays.len());
    eprintln!("{measured}");
    running.shutdown().await;
}
