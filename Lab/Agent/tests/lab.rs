//! Joining a lab, end to end: the built `grlab`, the running agent, the system curl and a stand-in lab server on
//! this computer. The server checks every signature the way LA5 says.

use std::io::{BufRead, BufReader, Read, Write};
use std::net::TcpListener;
use std::process::{Child, Command, Stdio};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use base64::Engine;
use labagent::agent::{self, AgentConfig};
use labagent::commands::{Command as Run, CommandOutput, CommandRunner};
use labagent::config::StateDir;
use labagent::lab::{self, LabClient};
use labagent::trust::TrustedPeer;
use serde_json::Value;

/// path -> (status, extra header lines, body)
type Script = Box<dyn Fn(&str) -> (u16, String, String) + Send>;

#[derive(Clone)]
struct Server {
    url: String,
    seen: Arc<Mutex<Vec<(String, Value)>>>,
    script: Arc<Mutex<Script>>,
}

impl Server {
    fn start(script: impl Fn(&str) -> (u16, String, String) + Send + 'static) -> Server {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let server = Server { url: format!("http://{}", listener.local_addr().unwrap()), seen: Default::default(), script: Arc::new(Mutex::new(Box::new(script))) };
        let s = server.clone();
        let key: Arc<Mutex<Vec<u8>>> = Default::default();
        std::thread::spawn(move || {
            for stream in listener.incoming() {
                let mut stream = stream.unwrap();
                let mut reader = BufReader::new(stream.try_clone().unwrap());
                let mut head = Vec::new();
                loop {
                    let mut line = String::new();
                    reader.read_line(&mut line).unwrap();
                    if line.trim().is_empty() {
                        break;
                    }
                    head.push(line.trim().to_string());
                }
                let header = |name: &str| head.iter().find_map(|l| l.to_ascii_lowercase().starts_with(&format!("{name}:")).then(|| l[name.len() + 1..].trim().to_string())).unwrap_or_default();
                let mut body = vec![0; header("content-length").parse().unwrap_or(0)];
                reader.read_exact(&mut body).unwrap();
                let path = head[0].split(' ').nth(1).unwrap().to_string();
                let json: Value = serde_json::from_slice(&body).unwrap();
                if let Some(k) = json["key"].as_str() {
                    let spki = base64::engine::general_purpose::STANDARD.decode(k).unwrap();
                    assert_eq!(json["fingerprint"].as_str().unwrap(), lab::key_fingerprint(&spki));
                    *key.lock().unwrap() = spki;
                }
                let text = lab::signed_text(&lab::signed_host(&header("host")), "POST", &path, header("x-lab-time").parse().unwrap(), &header("x-lab-nonce"), &body);
                let spki = key.lock().unwrap().clone();
                if !spki.is_empty() {
                    let sig = base64::engine::general_purpose::STANDARD.decode(header("x-lab-signature")).unwrap();
                    ring::signature::UnparsedPublicKey::new(&ring::signature::ECDSA_P256_SHA256_ASN1, &spki[spki.len() - 65..]).verify(text.as_bytes(), &sig).expect("signature");
                }
                s.seen.lock().unwrap().push((path.clone(), json));
                let (status, extra, answer) = (s.script.lock().unwrap())(&path);
                let _ = write!(stream, "HTTP/1.1 {status} X\r\n{extra}Content-Length: {}\r\nConnection: close\r\n\r\n{answer}", answer.len());
            }
        });
        server
    }

    fn asked(&self, path: &str) -> Vec<Value> {
        self.seen.lock().unwrap().iter().filter(|(p, _)| p == path).map(|(_, b)| b.clone()).collect()
    }
}

fn ok(body: &str) -> (u16, String, String) {
    (200, String::new(), body.to_string())
}

/// A lab whose admin has already typed the code.
fn willing(path: &str) -> (u16, String, String) {
    match path {
        lab::JOIN_PATH => ok(r#"{"code":"482913","expires":0}"#),
        lab::JOINED_PATH => ok("{\"state\":\"claimed\",\"lab\":\"Acme\\u001b[31m lab\"}"),
        lab::CONFIRM_PATH => ok(r#"{"laptop":"lp_1"}"#),
        lab::HERE_PATH => ok(r#"{"state":"linked"}"#),
        _ => ok("{}"),
    }
}

struct Killed(Child);

impl Drop for Killed {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

fn grlab(dir: &std::path::Path) -> Command {
    let mut c = Command::new(env!("CARGO_BIN_EXE_grlab"));
    c.arg("--state-dir").arg(dir);
    c
}

fn agent_in(dir: &std::path::Path) -> Killed {
    let mut agent = Killed(grlab(dir).args(["run", "--loopback", "--port", "0"]).stdout(Stdio::piped()).spawn().unwrap());
    let mut lines = BufReader::new(agent.0.stdout.take().unwrap());
    let mut line = String::new();
    while !line.contains("admin socket") {
        line.clear();
        assert!(lines.read_line(&mut line).unwrap() > 0, "the agent ended");
    }
    // Kept open, so the agent's last words do not fail.
    std::thread::spawn(move || std::io::copy(&mut lines, &mut std::io::sink()));
    agent
}

fn run(dir: &std::path::Path, args: &[&str], input: &str) -> (bool, String) {
    let mut child = grlab(dir).args(args).stdin(Stdio::piped()).stdout(Stdio::piped()).stderr(Stdio::piped()).spawn().unwrap();
    child.stdin.take().unwrap().write_all(input.as_bytes()).unwrap();
    let out = child.wait_with_output().unwrap();
    (out.status.success(), format!("{}{}", String::from_utf8_lossy(&out.stdout), String::from_utf8_lossy(&out.stderr)))
}

fn lab_line(dir: &std::path::Path) -> String {
    let (worked, status) = run(dir, &["status"], "");
    assert!(worked, "{status}");
    status.lines().find(|l| l.starts_with("Lab ")).unwrap().split_whitespace().skip(1).collect::<Vec<_>>().join(" ")
}

fn until(what: &str, mut done: impl FnMut() -> bool) {
    let start = Instant::now();
    while !done() {
        assert!(start.elapsed() < Duration::from_secs(20), "{what}");
        std::thread::sleep(Duration::from_millis(50));
    }
}

#[test]
fn until_there_is_a_server_join_says_so() {
    let dir = tempfile::tempdir().unwrap();
    let _agent = agent_in(dir.path());
    let (worked, out) = run(dir.path(), &["join"], "");
    assert!(!worked && out.contains("Labs are not available yet"), "{out}");
    let (worked, out) = run(dir.path(), &["leave"], "");
    assert!(worked && out.contains("is not in a lab"), "{out}");
}

// The hidden `--server` is a debug build's.
#[cfg(debug_assertions)]
#[test]
fn join_status_leave() {
    let server = Server::start(willing);
    let dir = tempfile::tempdir().unwrap();
    let _agent = agent_in(dir.path());
    assert_eq!(lab_line(dir.path()), "none");

    let (worked, out) = run(dir.path(), &["join", "--server", &server.url], "n\n");
    assert!(worked && out.contains("482913") && out.contains("within 10 minutes") && out.contains("Join Acme[31m lab? (y/n)") && out.contains("Not joined."), "{out}");
    assert!(!out.contains('\x1b'), "{out:?}");
    assert_eq!(server.asked(lab::CONFIRM_PATH)[0]["yes"], false);
    assert_eq!(lab_line(dir.path()), "none");
    assert!(server.asked(lab::HERE_PATH).is_empty(), "in no lab, nothing is said");

    let (worked, out) = run(dir.path(), &["join", "--server", &server.url], "maybe\ny\n");
    assert!(worked && out.contains("Type y or n.") && out.contains("is now in Acme[31m lab."), "{out}");
    assert_eq!(lab_line(dir.path()), "Acme[31m lab");
    until("here, straight after joining", || !server.asked(lab::HERE_PATH).is_empty());
    assert_eq!(server.asked(lab::HERE_PATH)[0]["laptop"], "lp_1");

    let joins = server.asked(lab::JOIN_PATH).len();
    let (worked, out) = run(dir.path(), &["join", "--server", &server.url], "");
    assert!(worked && out.contains("already in Acme[31m lab. Nothing changed."), "{out}");
    assert_eq!(server.asked(lab::JOIN_PATH).len(), joins);

    let (worked, out) = run(dir.path(), &["leave"], "");
    assert!(worked && out.contains("has left Acme[31m lab.") && !out.contains("could not be told"), "{out}");
    assert_eq!(server.asked(lab::LEAVE_PATH)[0]["laptop"], "lp_1");
    assert_eq!(lab_line(dir.path()), "none");
}

#[cfg(debug_assertions)]
#[test]
fn the_web_removing_a_laptop_forgets_the_lab() {
    let server = Server::start(|path| if path == lab::HERE_PATH { ok(r#"{"state":"removed"}"#) } else { willing(path) });
    let dir = tempfile::tempdir().unwrap();
    let _agent = agent_in(dir.path());
    let (worked, out) = run(dir.path(), &["join", "--server", &server.url], "y\n");
    assert!(worked, "{out}");
    until("removed", || lab_line(dir.path()) == "none");
}

#[cfg(debug_assertions)]
#[test]
fn an_expired_code_ends_cleanly_and_a_redirect_is_not_followed() {
    let server = Server::start(|path| if path == lab::JOINED_PATH { ok(r#"{"state":"expired"}"#) } else { willing(path) });
    let dir = tempfile::tempdir().unwrap();
    let _agent = agent_in(dir.path());
    let (worked, out) = run(dir.path(), &["join", "--server", &server.url], "");
    assert!(!worked && out.contains("the code ran out"), "{out}");

    let target = Server::start(willing);
    let location = format!("Location: {}{}\r\n", target.url, lab::JOIN_PATH);
    *server.script.lock().unwrap() = Box::new(move |_| (307, location.clone(), String::new()));
    let (worked, out) = run(dir.path(), &["join", "--server", &server.url], "");
    assert!(!worked && out.contains("error 307"), "{out}");
    assert!(target.seen.lock().unwrap().is_empty());

    *server.script.lock().unwrap() = Box::new(|_| ok(&format!(r#"{{"code":"123456","pad":"{}"}}"#, "x".repeat(20_000))));
    let (worked, out) = run(dir.path(), &["join", "--server", &server.url], "");
    assert!(!worked && !out.contains("123456"), "{out}");
}

#[cfg(all(unix, debug_assertions))]
#[test]
fn ctrl_c_stops_waiting_and_answers_no_at_the_question() {
    let waiting = Server::start(|path| if path == lab::JOINED_PATH { ok(r#"{"state":"waiting"}"#) } else { willing(path) });
    let asking = Server::start(willing);
    let dir = tempfile::tempdir().unwrap();
    let _agent = agent_in(dir.path());
    for (server, marker) in [(&waiting, "Ctrl-C stops."), (&asking, "(y/n)")] {
        let mut join = Killed(grlab(dir.path()).args(["join", "--server", &server.url]).stdin(Stdio::piped()).stdout(Stdio::piped()).spawn().unwrap());
        let mut out = join.0.stdout.take().unwrap();
        let mut said = String::new();
        let mut buf = [0u8; 256];
        while !said.contains(marker) {
            let n = out.read(&mut buf).unwrap();
            assert!(n > 0, "{said}");
            said.push_str(&String::from_utf8_lossy(&buf[..n]));
        }
        // SAFETY: signals the child this test started.
        unsafe { libc::kill(join.0.id() as i32, libc::SIGINT) };
        out.read_to_string(&mut said).unwrap();
        assert_eq!(join.0.wait().unwrap().code(), Some(130), "{said}");
        assert!(said.contains("did not join a lab"), "{said}");
    }
    assert!(waiting.asked(lab::CONFIRM_PATH).is_empty());
    assert_eq!(asking.asked(lab::CONFIRM_PATH)[0]["yes"], false);
}

/// A stand-in that must never be asked.
struct Never(Arc<Mutex<usize>>);

impl CommandRunner for Never {
    fn run(&mut self, _: &Run) -> anyhow::Result<CommandOutput> {
        *self.0.lock().unwrap() += 1;
        Ok(CommandOutput::default())
    }
}

#[cfg(debug_assertions)]
#[tokio::test]
async fn this_mac_never_joins_or_reports() {
    let dir = tempfile::tempdir().unwrap();
    let state = StateDir::new(dir.path());
    std::fs::write(state.lab_file(), r#"{"v":1,"laptop":"lp_1","lab":"Acme"}"#).unwrap();
    let asked = Arc::new(Mutex::new(0));
    let mut cfg = AgentConfig::loopback(state);
    cfg.this_mac = Some(TrustedPeer { fingerprint: "a".repeat(64), id: "h".into(), name: "Lab".into(), paired_at: 0 });
    cfg.lab = Some(Arc::new(LabClient::for_tests("https://lab.test", Box::new(Never(asked.clone())), Duration::from_millis(20))));
    let socket = cfg.admin_socket.clone();
    let running = agent::start(cfg).await.unwrap();
    for cmd in ["lab.join", "lab.leave"] {
        let reply = agent::admin_request(&socket, cmd, None).await.unwrap();
        assert!(!reply.ok, "{cmd}");
    }
    assert!(agent::admin_request(&socket, "status", None).await.unwrap().data.unwrap()["lab"].is_null());
    tokio::time::sleep(Duration::from_millis(150)).await;
    assert_eq!(*asked.lock().unwrap(), 0);
    running.shutdown().await;
}

#[cfg(debug_assertions)]
#[test]
fn uninstall_says_one_leave_and_never_waits_past_its_limit() {
    let server = Server::start(willing);
    let dir = tempfile::tempdir().unwrap();
    let _agent = agent_in(dir.path());
    let socket = StateDir::new(dir.path()).admin_socket();
    let leave = |limit| tokio::runtime::Runtime::new().unwrap().block_on(agent::leave_before_uninstall(&socket, limit));

    assert_eq!(leave(Duration::from_secs(5)), None, "in no lab");
    let (worked, out) = run(dir.path(), &["join", "--server", &server.url], "y\n");
    assert!(worked, "{out}");
    assert_eq!(leave(Duration::from_secs(5)), Some(("Acme[31m lab".into(), true)));
    assert_eq!(server.asked(lab::LEAVE_PATH).len(), 1);

    // A server that does not answer in time.
    let (worked, out) = run(dir.path(), &["join", "--server", &server.url], "y\n");
    assert!(worked, "{out}");
    *server.script.lock().unwrap() = Box::new(|_| {
        std::thread::sleep(Duration::from_secs(3));
        ok("{}")
    });
    let started = Instant::now();
    assert_eq!(leave(Duration::from_millis(500)), None);
    assert!(started.elapsed() < Duration::from_secs(2), "{:?}", started.elapsed());
}

#[tokio::test]
async fn uninstall_goes_on_when_no_service_answers() {
    let dir = tempfile::tempdir().unwrap();
    let socket = StateDir::new(dir.path()).admin_socket();
    assert_eq!(agent::leave_before_uninstall(&socket, Duration::from_secs(5)).await, None);
}
