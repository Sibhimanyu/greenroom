//! The PC itself (owner: helper-ui). levels.rs: volume (IAudioEndpointVolume) brightness (WMI
//! WmiMonitorBrightness; desktops without it say so), Bluetooth (Windows.Devices.Radios) + `device.levels` once a second on change. info.rs:
//! `device.info` (model, CPU name, memory, Windows version, disk, battery). commands.rs: section 6.14 commands that
//! make sense on Windows (apps, power, clipboard, prepare/after test); others answer unsupported. windows_machine.rs: the Windows calls behind commands.rs.
//!
//! The controller sends the host messages of a `forward` (`device.set_volume`, `device.set_brightness`, `device.set_bluetooth`, `command`),
//! `service.hello` (say the controls, levels and info on every connection), `host.gone` and `capture.stop` (let the PC
//! sleep again).

pub mod commands;
pub mod info;
pub mod levels;
pub mod staying;
#[cfg(windows)]
pub(crate) mod windows_machine;

use std::sync::mpsc::{Receiver, RecvTimeoutError};
use std::sync::Arc;
use std::time::{Duration, Instant};

use serde_json::Value;

use commands::{Machine, Runner};
use levels::Levels;

pub struct SystemHandle {
    pub tx: std::sync::mpsc::Sender<Value>,
}

pub fn spawn(out: crate::Outbox) -> SystemHandle {
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::spawn(move || run(machine(), rx, out));
    SystemHandle { tx }
}

#[cfg(windows)]
fn machine() -> Arc<dyn Machine> {
    Arc::new(windows_machine::WindowsMachine::default())
}

#[cfg(not(windows))]
fn machine() -> Arc<dyn Machine> {
    Arc::new(commands::NoMachine)
}

/// The `device.info` message. (The system thread also sends it by itself when it changes.)
#[allow(dead_code)]
pub fn device_info() -> Value {
    machine().info().message()
}

/// The capabilities for `helper.controls`.
#[allow(dead_code)]
pub fn controls() -> Vec<String> {
    let machine = machine();
    commands::controls(machine.has_input_volume(), machine.levels().bluetooth.is_some())
}

/// The Windows privacy switches that say no.
#[derive(Debug, Clone, Copy, Default)]
pub struct Denied {
    pub camera: bool,
    pub microphone: bool,
}

pub fn privacy_denied() -> Denied {
    #[cfg(windows)]
    {
        use crate::media::win::{privacy_allowed, Privacy};
        Denied { camera: !privacy_allowed(Privacy::Camera), microphone: !privacy_allowed(Privacy::Microphone) }
    }
    #[cfg(not(windows))]
    Denied::default()
}

fn run(machine: Arc<dyn Machine>, rx: Receiver<Value>, out: crate::Outbox) {
    let send: commands::Send = {
        let out = out.clone();
        Arc::new(move |message| {
            let _ = out.send(crate::Outgoing::Text(crate::ui::relay(message)));
        })
    };
    let runner = Runner::new(machine.clone(), send.clone());
    let mut sent_levels: Option<Levels> = None;
    let mut sent_info: Option<info::Info> = None;
    let mut next_poll = Instant::now();
    let mut polls = 0u32;
    let mut staying = staying::Staying::default();

    loop {
        match rx.recv_timeout(next_poll.saturating_duration_since(Instant::now())) {
            Ok(message) => {
                let message = if message["type"] == "forward" { message["message"].clone() } else { message };
                match message["type"].as_str().unwrap_or("") {
                    "device.set_volume" => {
                        if let Some(level) = message["level"].as_f64().and_then(levels::clamp) {
                            let _ = machine.set_volume(level, message["muted"].as_bool().unwrap_or(false));
                            publish_levels(&*machine, &mut sent_levels, &send);
                        }
                    }
                    "device.set_brightness" => {
                        if let Some(level) = message["level"].as_f64().and_then(levels::clamp) {
                            let _ = machine.set_brightness(level);
                            publish_levels(&*machine, &mut sent_levels, &send);
                        }
                    }
                    "device.set_bluetooth" => {
                        if let Some(on) = message["on"].as_bool() {
                            let _ = machine.set_bluetooth(on);
                            // Said even when nothing changed (refused): the host's switch must not keep a wish.
                            sent_levels = None;
                            publish_levels(&*machine, &mut sent_levels, &send);
                        }
                    }
                    "command" => {
                        if message["name"] == "power.display_sleep" {
                            staying.display_slept(machine.last_input());
                        }
                        runner.command(&message)
                    }
                    "awake" => staying.set(message["on"] == true),
                    "service.hello" => {
                        // Not a relay: the service reads it itself.
                        let mut names = commands::controls(machine.has_input_volume(), machine.levels().bluetooth.is_some());
                        if crate::web::available() {
                            names.push("web".into());
                        }
                        let controls = serde_json::json!({"type":"helper.controls","controls":names});
                        let _ = out.send(crate::Outgoing::Text(controls));
                        sent_levels = None;
                        sent_info = None;
                        next_poll = Instant::now();
                    }
                    "host.gone" | "capture.stop" => runner.release_keep_awake(),
                    _ => {}
                }
            }
            Err(RecvTimeoutError::Timeout) => {}
            Err(RecvTimeoutError::Disconnected) => return,
        }
        // Held by this thread: Windows ties it to the thread that asked.
        machine.apply_keep_awake(runner.keep_awake() || staying.on());
        if staying.nudge(Instant::now(), machine.last_input()) {
            machine.nudge();
        }
        if Instant::now() >= next_poll {
            next_poll = Instant::now() + Duration::from_secs_f64(levels::POLL_SECONDS);
            publish_levels(&*machine, &mut sent_levels, &send);
            // `device.info` every 5 s, sent when it changed.
            if polls % 5 == 0 || sent_info.is_none() {
                let mut now = machine.info();
                now.keep_awake = runner.keep_awake();
                if info::changed(sent_info.as_ref(), &now) {
                    send(now.message());
                    sent_info = Some(now);
                }
            }
            polls = polls.wrapping_add(1);
        }
    }
}

fn publish_levels(machine: &dyn Machine, sent: &mut Option<Levels>, send: &commands::Send) {
    let now = machine.levels();
    if levels::changed(sent.as_ref(), &now) {
        send(now.message());
        *sent = Some(now);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn levels_and_info_go_out_on_start_and_again_after_a_new_hello() {
        let (out, mut got) = tokio::sync::mpsc::unbounded_channel();
        let handle = spawn(out);
        let mut next = |want: &str| {
            let until = Instant::now() + Duration::from_secs(10);
            while Instant::now() < until {
                if let Ok(crate::Outgoing::Text(v)) = got.try_recv() {
                    let message = if v["type"] == "relay" { &v["message"] } else { &v };
                    if message["type"] == want {
                        return;
                    }
                }
                std::thread::sleep(Duration::from_millis(10));
            }
            panic!("no {want}");
        };
        next("device.levels");
        next("device.info");
        handle.tx.send(serde_json::json!({"type":"service.hello","v":1})).unwrap();
        next("helper.controls");
        next("device.levels");
        handle.tx.send(serde_json::json!({"type":"command","request_id":"r","name":"nope"})).unwrap();
        next("command.result");
    }
}
