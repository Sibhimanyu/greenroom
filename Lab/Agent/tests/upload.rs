//! The uploader (`upload.rs`) against a pretend lab server (in process) and a pretend Zoho on this computer, sent to
//! with the real `curl`. Nothing leaves this computer.

use std::collections::BTreeMap;
use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use labagent::record::{Options, Recorder};
use labagent::upload::{self, Server, Uploader};
use serde_json::{json, Value};

const CHUNK: usize = 1000;

#[derive(Default)]
struct Cloud {
    /// Upload session -> (name, bytes so far).
    sessions: BTreeMap<String, (String, Vec<u8>)>,
    /// Name in the folder -> bytes.
    files: BTreeMap<String, Vec<u8>>,
    /// Every request's first line and `content-range`.
    seen: Vec<String>,
    /// What the next chunk requests are answered with: 0 closes the connection.
    faults: Vec<u16>,
    /// A request is never answered.
    stall: bool,
    /// Each file is answered only after this long.
    slow: Option<Duration>,
    refuse_progress: bool,
    progress: Vec<(u64, u64)>,
    pass: u32,
    /// What the lab server was asked, and what it answers otherwise.
    asked: Vec<String>,
    upload_host: Option<String>,
    refuse_finish: Option<&'static str>,
    refuse_start: Option<&'static str>,
    done: bool,
}

type Shared = Arc<Mutex<Cloud>>;

struct Lab(Shared);

impl Server for Lab {
    fn call(&self, laptop: &str, body: Value) -> Option<(u16, Value)> {
        assert_eq!(laptop, "lap1");
        let mut c = self.0.lock().unwrap();
        let what = body["do"].as_str().unwrap().to_string();
        c.asked.push(format!("{what} {}", body["path"].as_str().unwrap_or("")));
        let pass = |c: &Cloud| {
            let host = c.upload_host.clone().unwrap_or_else(|| "https://upload.zoho.in".into());
            json!({"pass": format!("PASS-{}", c.pass), "expires_in": 3600, "dc": "in", "api": "https://www.zohoapis.in", "upload_host": host})
        };
        let ok = |mut v: Value| {
            v["state"] = "linked".into();
            Some((200, v))
        };
        let no = |code: &str| Some((409, json!({"state": "linked", "code": code})));
        let name = |path: &str| path.replace(['/', ' '], "-");
        match what.as_str() {
            "start" if c.refuse_start.is_some() => no(c.refuse_start.expect("just checked")),
            "start" if c.done => ok(json!({"done": true})),
            "start" => ok(json!({"folder": "FOLDER1"})),
            "progress" if c.refuse_progress => None,
            "progress" => {
                let n = |k: &str| body[k].as_u64().unwrap();
                c.progress.push((n("done"), n("total")));
                ok(json!({}))
            }
            "pass" => {
                if body["fresh"] == true {
                    c.pass += 1;
                }
                ok(pass(&c))
            }
            "file" => {
                let (path, size) = (body["path"].as_str().unwrap(), body["size"].as_u64().unwrap() as usize);
                let part = name(path);
                if c.files.get(&part).is_some_and(|f| f.len() == size) {
                    return ok(json!({"have": true}));
                }
                let mut v = pass(&c);
                v["folder"] = "FOLDER1".into();
                v["name"] = part.clone().into();
                if size < CHUNK {
                    v["whole"] = true.into();
                } else {
                    let id = format!("UP{}", c.sessions.len() + 1);
                    c.sessions.insert(id.clone(), (part, Vec::new()));
                    v["upload"] = id.into();
                    v["chunk"] = CHUNK.into();
                }
                ok(v)
            }
            "commit" => {
                let (part, bytes) = c.sessions[body["upload"].as_str().unwrap()].clone();
                if bytes.len() as u64 != body["size"].as_u64().unwrap() {
                    return no("incomplete");
                }
                c.files.insert(part, bytes);
                ok(json!({}))
            }
            "finish" => {
                if let Some(code) = c.refuse_finish.take() {
                    return no(code);
                }
                for f in body["files"].as_array().unwrap() {
                    let have = c.files.get(&name(f["path"].as_str().unwrap()));
                    assert_eq!(have.map(Vec::len), f["size"].as_u64().map(|n| n as usize), "{}", f["path"]);
                }
                c.done = true;
                ok(json!({"done": true}))
            }
            other => panic!("{other}"),
        }
    }
}

fn serve(cloud: &Shared, mut stream: TcpStream) {
    let mut head = Vec::new();
    let mut byte = [0];
    while !head.ends_with(b"\r\n\r\n") {
        if stream.read(&mut byte).unwrap_or(0) == 0 {
            return;
        }
        head.push(byte[0]);
    }
    let head = String::from_utf8_lossy(&head).into_owned();
    let header = |name: &str| head.lines().find_map(|l| l.split_once(": ").filter(|(k, _)| k.eq_ignore_ascii_case(name)).map(|(_, v)| v.to_string()));
    let length: usize = header("content-length").expect("a length").parse().unwrap();
    let mut body = vec![0; length];
    if stream.read_exact(&mut body).is_err() {
        return;
    }
    let first = head.lines().next().unwrap().to_string();
    let range = header("content-range").unwrap_or_default();
    let (status, answer) = {
        let mut c = cloud.lock().unwrap();
        c.seen.push(format!("{first} {range}").trim().to_string());
        let right = header("authorization") == Some(format!("Zoho-oauthtoken PASS-{}", c.pass));
        if c.stall {
            drop(c);
            std::thread::sleep(Duration::from_secs(20));
            return;
        }
        if first.contains("/workdrive/api/v1/upload ") {
            assert!(right);
            let text = String::from_utf8_lossy(&body).into_owned();
            assert!(text.contains("FOLDER1") && text.contains("name=\"override-name-exist\"\r\n\r\nfalse"));
            let name = text.split("filename=\"").nth(1).unwrap().split('"').next().unwrap().to_string();
            let from = text.find("application/octet-stream\r\n\r\n").unwrap() + "application/octet-stream\r\n\r\n".len();
            let to = body.len() - text.rsplit("\r\n--").next().unwrap().len() - 4;
            c.files.insert(name, body[from..to].to_vec());
            (200, json!({"data": [{"attributes": {"resource_id": "SECRETID"}}]}))
        } else {
            let id = header("upload-id").unwrap();
            let from: usize = range.trim_start_matches("bytes ").split('-').next().unwrap().parse().unwrap();
            let fault = (!c.faults.is_empty()).then(|| c.faults.remove(0)).filter(|f| *f != 200);
            if fault == Some(0) {
                return;
            }
            let session = c.sessions.get_mut(&id).unwrap();
            let have = session.1.len();
            match fault {
                Some(status) => (status, json!({})),
                None if !right => (401, json!({})),
                None if from != have => (412, json!({"errors": [{"id": "D9238"}], "next_chunk": format!("{have}-{}", have + CHUNK - 1)})),
                None => {
                    session.1.extend_from_slice(&body);
                    (200, json!({"next_chunk": format!("{}-{}", session.1.len(), session.1.len() + CHUNK - 1)}))
                }
            }
        }
    };
    let slow = cloud.lock().unwrap().slow;
    if let Some(wait) = slow {
        std::thread::sleep(wait);
    }
    let answer = answer.to_string();
    let _ = write!(stream, "HTTP/1.1 {status} X\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{answer}", answer.len());
}

struct Rig {
    _dir: tempfile::TempDir,
    root: PathBuf,
    cloud: Shared,
    base: String,
    busy: Arc<AtomicBool>,
}

const SCREEN: &str = "web/Take 1 - Mac.mp4";
const CAMERA: &str = "web/cameras/Take 1 - Mac.mp4";

impl Rig {
    fn new() -> Rig {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().join("recordings");
        let cloud: Shared = Arc::default();
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        let base = format!("http://127.0.0.1:{}", listener.local_addr().unwrap().port());
        let c = cloud.clone();
        std::thread::spawn(move || {
            for s in listener.incoming().flatten() {
                let c = c.clone();
                std::thread::spawn(move || serve(&c, s));
            }
        });
        let rig = Rig { _dir: dir, root, cloud, base, busy: Arc::default() };
        rig.take(&[]);
        upload::mark(&rig.root, "s1", 1, "lap1");
        rig
    }

    fn package(&self, path: &str) -> PathBuf {
        self.root.join("s1/package").join(path)
    }

    /// A finished take, as the recorder leaves it: a big screen video, a small camera video, a log.
    fn take(&self, kept: &[&str]) {
        let put = |path: &Path, bytes: &[u8]| {
            std::fs::create_dir_all(path.parent().unwrap()).unwrap();
            std::fs::write(path, bytes).unwrap();
        };
        put(&self.package(SCREEN), &(0..2500u32).map(|i| i as u8).collect::<Vec<_>>());
        put(&self.package(CAMERA), &[7; 300]);
        put(&self.package("Take 1.lab.json"), b"[]");
        put(&self.package("Take 10.lab.json"), b"[]");
        let entry = json!({"no": 1, "name": "T", "seconds": 5.0, "log": "Take 1.lab.json", "devices": [{"name": "Mac", "screen": SCREEN, "camera": CAMERA}]});
        put(&self.root.join("s1/takes/Take 1.json"), json!({"entry": entry, "problems": [], "kept": kept}).to_string().as_bytes());
    }

    fn uploader(&self) -> Uploader {
        let recorder = Recorder::new(Options::new(self.root.clone(), Arc::new(|| 0)));
        let busy = self.busy.clone();
        Uploader::new(self.root.clone(), Arc::new(Lab(self.cloud.clone())), recorder, None, Arc::new(move || busy.load(Ordering::SeqCst))).via(self.base.clone())
    }

    fn state(&self) -> Value {
        serde_json::from_slice(&std::fs::read(self.root.join("s1/uploads/Take 1.json")).unwrap()).unwrap()
    }

    fn chunks(&self) -> Vec<String> {
        self.cloud.lock().unwrap().seen.iter().filter_map(|s| s.split("bytes ").nth(1).map(str::to_string)).collect()
    }

    /// Nothing kept on disk holds a pass or a file's id.
    fn clean(&self) {
        let mut dirs = vec![self.root.clone()];
        while let Some(dir) = dirs.pop() {
            for e in std::fs::read_dir(dir).into_iter().flatten().flatten() {
                if e.path().is_dir() {
                    dirs.push(e.path());
                } else {
                    let text = String::from_utf8_lossy(&std::fs::read(e.path()).unwrap()).into_owned();
                    assert!(!text.contains("PASS-") && !text.contains("SECRETID"), "{}", e.path().display());
                    assert!(!e.file_name().to_string_lossy().starts_with(".piece"), "a piece was left");
                }
            }
        }
    }
}

#[test]
fn a_recording_goes_up_and_only_then_goes_from_here() {
    let rig = Rig::new();
    rig.cloud.lock().unwrap().refuse_finish = Some("verify");
    let mut up = rig.uploader();
    up.step();
    // The server has not said it is whole: everything is still here.
    assert!(rig.package(SCREEN).exists() && rig.package(CAMERA).exists());
    rig.clean();
    up.retry_now();
    up.step();
    assert!(!rig.root.join("s1/package").join(SCREEN).exists());
    assert!(!rig.root.join("s1/uploads/Take 1.json").exists());
    let c = rig.cloud.lock().unwrap();
    assert_eq!(c.files["web-Take-1---Mac.mp4"], (0..2500u32).map(|i| i as u8).collect::<Vec<_>>());
    assert_eq!(c.files["web-cameras-Take-1---Mac.mp4"], vec![7; 300]);
    assert_eq!(c.files.len(), 3, "never Take 10's: {:?}", c.files.keys());
}

#[test]
fn a_cut_connection_goes_on_where_it_was_after_a_restart() {
    let rig = Rig::new();
    rig.cloud.lock().unwrap().faults = vec![200, 0];
    rig.uploader().step();
    let sent = rig.state()["files"][SCREEN]["sent"].as_u64().unwrap();
    assert_eq!(sent, 1000);
    rig.clean();
    // A new uploader, as after a restart: the same session, from the second chunk.
    rig.uploader().step();
    assert_eq!(rig.chunks(), ["0-999/2500", "1000-1999/2500", "1000-1999/2500", "2000-2499/2500"]);
    assert!(rig.cloud.lock().unwrap().done);
}

#[test]
fn a_412_says_where_to_go_on_and_a_401_asks_for_a_new_pass() {
    let rig = Rig::new();
    // The answer to the first chunk is lost: the server has it, this computer does not know.
    rig.cloud.lock().unwrap().faults = vec![0];
    let mut up = rig.uploader();
    up.step();
    {
        let mut c = rig.cloud.lock().unwrap();
        let part = (0..1000u32).map(|i| i as u8).collect();
        c.sessions.get_mut("UP1").unwrap().1 = part;
        c.faults = vec![200, 401];
    }
    up.retry_now();
    up.step();
    assert_eq!(rig.chunks(), ["0-999/2500", "0-999/2500", "1000-1999/2500", "1000-1999/2500", "2000-2499/2500"]);
    let c = rig.cloud.lock().unwrap();
    assert!(c.done);
    assert_eq!(c.asked.iter().filter(|a| a.starts_with("pass")).count(), 2, "one to go on with, one fresh: {:?}", c.asked);
}

#[test]
fn a_pass_is_sent_nowhere_but_to_zoho() {
    let rig = Rig::new();
    rig.cloud.lock().unwrap().upload_host = Some("https://upload.zoho.in.example.com".into());
    rig.uploader().step();
    assert!(rig.cloud.lock().unwrap().seen.is_empty());
    assert!(rig.package(SCREEN).exists());
}

#[test]
fn the_computer_is_held_awake_until_the_recording_is_up_and_not_for_ever() {
    let rig = Rig::new();
    let limit = Duration::from_millis(300);
    let mut u = rig.uploader().awake_for(limit);
    assert!(u.holds_awake());
    // Nothing moves: let go, until something else is on, which starts the count again.
    std::thread::sleep(limit * 2);
    assert!(!u.holds_awake());
    rig.busy.store(true, Ordering::SeqCst);
    assert!(u.holds_awake());
    rig.busy.store(false, Ordering::SeqCst);
    assert!(u.holds_awake());
    std::thread::sleep(limit * 2);
    assert!(!u.holds_awake());
    // A take whose package is not made yet counts too; a new one starts the count again.
    upload::mark(&rig.root, "s2", 1, "lap1");
    assert!(u.holds_awake());
    upload::unmark(&rig.root, "s2", 1);
    // Up, and gone from here: nothing to stay awake for.
    let mut u = rig.uploader();
    assert!(u.holds_awake());
    u.step();
    assert!(!u.holds_awake());
}

#[test]
fn how_far_it_got_is_told_while_a_file_is_still_going_and_never_more_than_that() {
    let rig = Rig::new();
    rig.cloud.lock().unwrap().slow = Some(Duration::from_millis(2500));
    rig.uploader().step();
    let c = rig.cloud.lock().unwrap();
    let total = c.progress.iter().map(|p| p.1).max().unwrap();
    // The first file is the small camera video, whole in one request: something is said before it is answered.
    let first = c.progress[0].0;
    assert!(first > 0 && first <= 300, "{:?}", c.progress);
    assert!(c.progress.iter().all(|p| p.0 <= total));
    assert!(c.asked.iter().any(|a| a.starts_with("finish")), "{:?}", c.asked);
}

#[test]
fn a_progress_call_that_fails_stops_nothing() {
    let rig = Rig::new();
    rig.cloud.lock().unwrap().refuse_progress = true;
    rig.uploader().step();
    // Whole on the server, so the copy here is gone.
    assert!(!rig.package(SCREEN).exists());
    assert!(rig.cloud.lock().unwrap().asked.iter().any(|a| a.starts_with("finish")));
}

#[test]
fn nothing_is_sent_while_something_is_on() {
    let rig = Rig::new();
    rig.busy.store(true, Ordering::SeqCst);
    let mut waiting = rig.uploader();
    waiting.step();
    waiting.step();
    // Only that it is on its way, said once.
    assert_eq!(rig.cloud.lock().unwrap().asked, ["start "]);
    assert!(rig.cloud.lock().unwrap().seen.is_empty());
    // And what is on its way is stopped.
    rig.busy.store(false, Ordering::SeqCst);
    rig.cloud.lock().unwrap().stall = true;
    let (busy, cloud) = (rig.busy.clone(), rig.cloud.clone());
    std::thread::spawn(move || {
        while cloud.lock().unwrap().seen.is_empty() {
            std::thread::sleep(Duration::from_millis(20));
        }
        busy.store(true, Ordering::SeqCst);
    });
    let started = std::time::Instant::now();
    rig.uploader().step();
    assert!(started.elapsed() < Duration::from_secs(10), "{:?}", started.elapsed());
    assert!(rig.package(SCREEN).exists());
    rig.clean();
}

#[test]
fn one_deleted_for_good_goes_from_here_too_and_one_in_recently_deleted_stays() {
    let rig = Rig::new();
    rig.cloud.lock().unwrap().refuse_start = Some("deleted");
    rig.uploader().step();
    assert!(rig.package(SCREEN).exists(), "it can still be put back");
    rig.cloud.lock().unwrap().refuse_start = Some("deleted_for_good");
    rig.uploader().step();
    assert!(!rig.package(SCREEN).exists());
    assert!(rig.cloud.lock().unwrap().files.is_empty());
}

#[test]
fn a_take_never_begun_goes_when_it_is_deleted_for_good_even_while_something_is_on() {
    // Never begun, nothing else on: the first "start" removes it.
    let rig = Rig::new();
    assert!(rig.state()["folder"].as_str().unwrap_or_default().is_empty(), "never begun");
    rig.cloud.lock().unwrap().refuse_start = Some("deleted_for_good");
    rig.uploader().step();
    assert!(!rig.package(SCREEN).exists() && !rig.root.join("s1/uploads/Take 1.json").exists());

    // Something is on: nothing is sent, and it still goes.
    let rig = Rig::new();
    rig.busy.store(true, Ordering::SeqCst);
    rig.cloud.lock().unwrap().refuse_start = Some("deleted");
    rig.uploader().step();
    assert!(rig.package(SCREEN).exists(), "it can still be put back");
    rig.cloud.lock().unwrap().refuse_start = Some("deleted_for_good");
    rig.uploader().step();
    assert!(!rig.package(SCREEN).exists() && rig.cloud.lock().unwrap().seen.is_empty());
}

#[test]
fn one_being_recorded_is_never_asked_about_or_removed() {
    // As during a recording: marked for the upload, raw files only, no summary yet.
    let rig = Rig::new();
    std::fs::remove_file(rig.root.join("s1/takes/Take 1.json")).unwrap();
    std::fs::create_dir_all(rig.root.join("s1/raw/Take 1")).unwrap();
    std::fs::write(rig.root.join("s1/raw/Take 1/screen.rec"), [0; 10]).unwrap();
    rig.cloud.lock().unwrap().refuse_start = Some("deleted_for_good");
    for busy in [true, false] {
        rig.busy.store(busy, Ordering::SeqCst);
        rig.uploader().step();
    }
    assert!(rig.cloud.lock().unwrap().asked.is_empty());
    assert!(rig.root.join("s1/raw/Take 1/screen.rec").exists());
}

#[test]
fn what_waits_is_counted_with_its_bytes_until_it_is_up() {
    let rig = Rig::new();
    let recorder = Recorder::new(Options::new(rig.root.clone(), Arc::new(|| 0)));
    std::fs::create_dir_all(rig.root.join("s1/raw/Take 1")).unwrap();
    std::fs::write(rig.root.join("s1/raw/Take 1/screen.rec"), [0; 100]).unwrap();
    // The two videos, its log and the raw file; not "Take 10"'s.
    assert_eq!(upload::waiting_size(&rig.root, &recorder), (1, 2500 + 300 + 2 + 100));
    let rig = Rig::new();
    rig.take(&["screen.rec"]);
    upload::mark(&rig.root, "s1", 1, "lap1");
    rig.uploader().step();
    assert_eq!(upload::waiting_size(&rig.root, &recorder), (0, 0));
}

#[test]
fn a_take_no_web_session_made_is_never_sent_and_one_with_raw_files_kept_stays() {
    let rig = Rig::new();
    upload::unmark(&rig.root, "s1", 1);
    rig.uploader().step();
    assert!(rig.cloud.lock().unwrap().asked.is_empty());

    rig.take(&["screen.rec"]);
    upload::mark(&rig.root, "s1", 1, "lap1");
    let mut up = rig.uploader();
    up.step();
    assert!(rig.cloud.lock().unwrap().done && rig.package(SCREEN).exists());
    assert_eq!(rig.state()["done"], true);
    let asked = rig.cloud.lock().unwrap().asked.len();
    up.step();
    assert_eq!(rig.cloud.lock().unwrap().asked.len(), asked);
}

#[test]
fn big_files_are_hashed_by_samples() {
    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("f");
    std::fs::write(&path, b"abc").unwrap();
    assert_eq!(upload::hash(&path).unwrap(), "sha256:ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
    std::fs::File::create(&path).unwrap().set_len(20 << 20).unwrap();
    assert!(upload::hash(&path).unwrap().starts_with("sample:"));
}
