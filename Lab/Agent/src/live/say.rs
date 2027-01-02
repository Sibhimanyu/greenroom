//! What the laptop says to a page or a Lab Mac app, and what it reads of an offer (`PROTOCOL-live.md` 1 and 3). Pure.
//! `protocol-examples/` holds one of each, which the page's and the Mac app's tests read too.

use serde_json::{json, Value};

/// What of screen, camera and microphone there is to say something about.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Sources {
    pub screen: bool,
    pub camera: bool,
    pub mic: bool,
}

/// `ready`'s caps: what the page may offer.
pub fn caps(overlay: bool, pointer: bool, ask: bool, input_log: bool) -> Vec<&'static str> {
    [(overlay, "draw"), (overlay, "undo"), (overlay, "calibrate"), (overlay && pointer, "point"), (ask, "ask"), (overlay, "identify"), (input_log, "heat"), (true, "microphone")]
        .into_iter()
        .filter_map(|(has, name)| has.then_some(name))
        .collect()
}

pub fn ready(caps: &[&str], commands: &[&str]) -> Value {
    json!({"type": "ready", "caps": caps, "commands": commands})
}

/// `state`. No helper, or none of that kind: `missing`; not allowed: `denied`; what is not known is left out.
pub fn state(speaking: bool, has: Option<Sources>, allowed: Option<Sources>, browser_open: bool) -> Value {
    let mut m = json!({"type": "state", "speaking": speaking});
    let pick = |s: Option<Sources>| [s.map(|s| s.screen), s.map(|s| s.camera), s.map(|s| s.mic)];
    for ((name, has), allowed) in ["screen", "camera", "mic"].into_iter().zip(pick(has)).zip(pick(allowed)) {
        match (has, allowed) {
            (Some(false), _) | (None, _) => m[name] = json!("missing"),
            (_, Some(false)) => m[name] = json!("denied"),
            (_, Some(true)) => m[name] = json!("ok"),
            _ => {}
        }
    }
    m["browser"] = json!(if browser_open { "ok" } else { "missing" });
    m
}

/// `device.levels`: only what there is a control for.
pub fn levels(volume: Option<f64>, muted: Option<bool>, brightness: Option<f64>, bluetooth: Option<bool>) -> Value {
    let mut m = json!({"type": "device.levels"});
    if let Some(on) = bluetooth {
        m["bluetooth"] = json!(on);
    }
    if let Some(v) = volume {
        m["volume"] = json!(v);
        m["muted"] = json!(muted.unwrap_or(false));
    }
    if let Some(v) = brightness {
        m["brightness"] = json!(v);
    }
    m
}

pub fn denied(of: &str, reason: &str) -> Value {
    json!({"type": "denied", "of": of, "reason": reason})
}

pub fn bye(reason: &str) -> Value {
    json!({"type": "bye", "reason": reason})
}

pub fn alive() -> Value {
    json!({"type": "alive"})
}

pub fn heat_state(input_readable: bool) -> Value {
    json!({"type": "heat.state", "input": if input_readable { "ok" } else { "blocked" }})
}

pub fn heat_reset() -> Value {
    json!({"type": "heat.reset"})
}

/// An offer's `data`: its SDP and the permit that came with it.
pub fn offer(data: &str) -> Option<(String, String)> {
    let data: Value = serde_json::from_str(data).ok()?;
    let sdp = data["sdp"].as_str().filter(|_| data["v"] == 1)?;
    Some((sdp.to_string(), data["permit"].as_str().unwrap_or("").to_string()))
}

/// The answer's `data`, signed.
pub fn answer(sdp: &str, signature: &str) -> Value {
    json!({"v": 1, "sdp": sdp, "sig": signature})
}

pub fn refused(why: &str) -> Value {
    json!({"v": 1, "refused": why})
}
