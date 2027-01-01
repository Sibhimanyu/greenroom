//! The set-up window's lab requests, through the running agent and its helper socket: a stand-in helper (which, like
//! any program of the person logged in, may say anything), a stand-in curl and a stand-in for macOS's password box.

#![cfg(unix)]

use std::collections::VecDeque;
use std::sync::{Arc, Mutex};
use std::time::Duration;

use labagent::admin_auth::{AdminAction, Authorize};
use labagent::agent::{self, AgentConfig};
use labagent::commands::{Command, CommandOutput, CommandRunner};
use labagent::config::StateDir;
use labagent::framing::{read_frame, write_frame, Frame};
use labagent::helper_ipc::{self, LocalStream};
use labagent::lab::{self, LabClient};
use serde_json::{json, Value};

/// Answers each path as a lab whose admin types the code at once, and remembers what was asked.
#[derive(Clone, Default)]
struct Server(Arc<Mutex<Vec<String>>>);

impl CommandRunner for Server {
    fn run(&mut self, cmd: &Command) -> anyhow::Result<CommandOutput> {
        if !cmd.program.ends_with("curl") && !cmd.program.ends_with("curl.exe") {
            anyhow::bail!("not here");
        }
        let config = cmd.input.clone().unwrap_or_default();
        let path = [lab::JOINED_PATH, lab::JOIN_PATH, lab::CONFIRM_PATH, lab::LEAVE_PATH, lab::HERE_PATH].into_iter().find(|p| config.contains(&format!("{p}\""))).unwrap_or("other");
        if path != lab::HERE_PATH {
            self.0.lock().unwrap().push(path.to_string());
        }
        let body = match path {
            lab::JOIN_PATH => r#"{"code":"482913","expires":0}"#,
            lab::JOINED_PATH => r#"{"state":"claimed","lab":"Northside Lab"}"#,
            lab::CONFIRM_PATH => r#"{"laptop":"lp_1"}"#,
            lab::HERE_PATH => r#"{"state":"linked"}"#,
            _ => "{}",
        };
        Ok(CommandOutput { success: true, output: format!("{body}\n200") })
    }
}

impl Server {
    fn asked(&self, path: &str) -> usize {
        self.0.lock().unwrap().iter().filter(|p| *p == path).count()
    }
}

/// What the next password boxes come to (default: cancelled), and what each was shown for.
#[derive(Debug, Default)]
struct Box_ {
    answers: Mutex<VecDeque<bool>>,
    shown: Mutex<Vec<(AdminAction, String, [u8; 32])>>,
}

impl Authorize for Box_ {
    fn allow(&self, form: &[u8; 32], action: AdminAction, lab: &str) -> bool {
        self.shown.lock().unwrap().push((action, lab.to_string(), *form));
        self.answers.lock().unwrap().pop_front().unwrap_or(false)
    }
}

struct Helper(LocalStream);

impl Helper {
    async fn say(&mut self, message: Value) {
        write_frame(&mut self.0, &Frame::Text(message.to_string())).await.unwrap();
    }

    /// The next `lab` message; everything else the service says is passed over.
    async fn news(&mut self) -> Value {
        tokio::time::timeout(Duration::from_secs(10), async {
            loop {
                let Some(Frame::Text(t)) = read_frame(&mut self.0).await.unwrap() else { panic!("the service hung up") };
                let v: Value = serde_json::from_str(&t).unwrap();
                if v["type"] == "lab" {
                    return v;
                }
            }
        })
        .await
        .expect("no answer about the lab")
    }

    /// News until one with this event: `state` also comes by itself.
    async fn until(&mut self, event: &str) -> Value {
        loop {
            let v = self.news().await;
            if v["event"] == event {
                return v;
            }
        }
    }
}

#[tokio::test(flavor = "multi_thread")]
async fn joining_and_leaving_need_an_administrator_whatever_the_helper_says() {
    // Only a Mac has this window; elsewhere every request is refused, which the last lines check.
    let dir = tempfile::tempdir().unwrap();
    let server = Server::default();
    let password = Arc::new(Box_::default());
    let mut cfg = AgentConfig::loopback(StateDir::new(dir.path()));
    cfg.bind.addr.set_port(0);
    cfg.lab = Some(Arc::new(LabClient::for_tests("https://lab.example.com", Box::new(server.clone()), Duration::from_secs(600))));
    cfg.admin_auth = password.clone();
    let running = agent::start(cfg.clone()).await.unwrap();
    let mut helper = Helper(helper_ipc::connect(&cfg.helper_socket).await.unwrap());
    let joined = || cfg.state.lab_file().exists();

    helper.say(json!({"type": "lab.watch"})).await;
    if !cfg!(target_os = "macos") {
        helper.say(json!({"type": "lab.join"})).await;
        assert_eq!(helper.until("failed").await["reason"], "unavailable");
        running.shutdown().await;
        return;
    }
    assert_eq!(helper.until("state").await.get("lab"), None);

    // A yes with nothing asked about first goes nowhere, and shows no box.
    helper.say(json!({"type": "lab.confirm", "yes": true, "auth": "11".repeat(32)})).await;
    assert_eq!(helper.until("failed").await["reason"], "expired");

    helper.say(json!({"type": "lab.join"})).await;
    let code = helper.until("code").await;
    assert_eq!(code["code"], "482913");
    helper.say(json!({"type": "lab.check"})).await;
    assert_eq!(helper.until("claimed").await["lab"], "Northside Lab");

    // No authorisation, a poor one, and a cancelled box: nothing is sent and nothing joins.
    for (auth, boxes) in [(json!(null), 0), (json!("abcd"), 0), (json!("22".repeat(32)), 1)] {
        helper.say(json!({"type": "lab.confirm", "yes": true, "auth": auth})).await;
        let no = helper.until("failed").await;
        assert_eq!((no["what"].as_str(), no["reason"].as_str()), (Some("confirm"), Some("not_allowed")));
        assert_eq!(password.shown.lock().unwrap().len(), boxes);
    }
    assert_eq!(server.asked(lab::CONFIRM_PATH), 0);
    assert!(!joined());

    // The same question still stands, and an administrator's password answers it.
    password.answers.lock().unwrap().push_back(true);
    helper.say(json!({"type": "lab.confirm", "yes": true, "auth": "33".repeat(32)})).await;
    assert_eq!(helper.until("joined").await["lab"], "Northside Lab");
    assert!(joined());
    assert_eq!(server.asked(lab::CONFIRM_PATH), 1);
    assert_eq!(password.shown.lock().unwrap().last().unwrap(), &(AdminAction::Join, "Northside Lab".to_string(), [0x33; 32]));

    // Leaving: refused, then allowed.
    helper.say(json!({"type": "lab.leave", "auth": "44".repeat(32)})).await;
    assert_eq!(helper.until("failed").await["reason"], "not_allowed");
    assert!(joined());
    assert_eq!(server.asked(lab::LEAVE_PATH), 0);
    password.answers.lock().unwrap().push_back(true);
    helper.say(json!({"type": "lab.leave", "auth": "55".repeat(32)})).await;
    assert_eq!(helper.until("left").await["told"], true);
    assert!(!joined());
    assert_eq!(server.asked(lab::LEAVE_PATH), 1);
    assert_eq!(password.shown.lock().unwrap().last().unwrap().0, AdminAction::Leave);

    // "No" needs no password and joins nothing.
    let boxes = password.shown.lock().unwrap().len();
    helper.say(json!({"type": "lab.join"})).await;
    helper.until("code").await;
    helper.say(json!({"type": "lab.check"})).await;
    helper.until("claimed").await;
    helper.say(json!({"type": "lab.confirm", "yes": false})).await;
    helper.until("declined").await;
    assert_eq!(password.shown.lock().unwrap().len(), boxes);
    assert!(!joined());
    running.shutdown().await;
}
