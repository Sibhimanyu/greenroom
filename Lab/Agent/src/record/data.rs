//! The data files and the event log of a take, in the Mac app's names and formats (`Lab/App`: `LabTakeFiles`,
//! `LabEvent`, `LabPointerRules`, `RecordingEvents`, `LabWebLog`, `LabWebCopyRules`), made from `events.rec`.

use std::collections::BTreeMap;
use std::io;
use std::path::Path;

use serde_json::{json, Map, Value};

use super::private;

/// Positions kept at most this often (`LabPointerRules.minGapMs`).
const POINTER_GAP_MS: u64 = 100;
/// The helper's clock can stamp a first frame or click a touch before the start was taken.
const EARLY_US: u64 = 500_000;

/// The take's time: the agent clock from the start, pauses taken out.
#[derive(Debug, Clone, Default, PartialEq)]
pub struct Timeline {
    pub zero: u64,
    /// `(from, to)` on the agent clock, in order.
    pub pauses: Vec<(u64, u64)>,
    pub stop: u64,
}

impl Timeline {
    /// Microseconds of the take at agent time `t`, a moment inside a pause reading as the moment it began.
    pub fn position(&self, t: u64) -> u64 {
        let t = t.clamp(self.zero, self.stop.max(self.zero));
        let paused: u64 = self.pauses.iter().map(|(a, b)| t.clamp(*a, *b) - a).sum();
        t - self.zero - paused
    }

    /// Where something that happened at `t` sits, or None: before the take, after it, or inside a pause.
    pub fn at(&self, t: u64) -> Option<u64> {
        if t + EARLY_US < self.zero || t > self.stop || self.pauses.iter().any(|(a, b)| t >= *a && t < *b) {
            return None;
        }
        Some(self.position(t))
    }

    pub fn duration_us(&self) -> u64 {
        self.position(self.stop)
    }
}

/// A device's name in file and folder names (`VoiceRules.safeName`).
pub fn folder_name(raw: &str) -> String {
    let replaced: String = raw.chars().map(|c| if "/:\\".contains(c) || c.is_control() { '-' } else { c }).collect();
    let collapsed = replaced.split_whitespace().collect::<Vec<_>>().join(" ");
    let cut: String = collapsed.chars().take(40).collect();
    let out = cut.trim_matches(|c: char| c.is_whitespace() || c == '.');
    if out.is_empty() { "Device".into() } else { out.into() }
}

/// A device's name in `web/` (`LabWebCopyRules.safeName`): a name WorkDrive takes and a URL can carry.
pub fn web_name(raw: &str) -> String {
    let mut out = String::new();
    for c in raw.chars() {
        if c.is_alphanumeric() || "-_.()".contains(c) {
            out.push(c);
        } else if c.is_whitespace() {
            out.push(' ');
        } else if !"'\u{2019}".contains(c) {
            out.push('-');
        }
    }
    let mut out = out.split_whitespace().collect::<Vec<_>>().join(" ");
    while out.contains("--") {
        out = out.replace("--", "-");
    }
    let out = out.trim_matches([' ', '.', '-']);
    if out.is_empty() { "Device".into() } else { out.into() }
}

/// The voice file of a device (`LabTakeFiles.micVoiceFile`, `soundVoiceFile`): `what` is "mic" or "sound".
pub fn voice_file(folder: &str, what: &str) -> String {
    let device: String = if what == "sound" && folder.chars().count() > 34 {
        let all: Vec<char> = folder.chars().collect();
        all[..28].iter().chain(&all[all.len() - 6..]).collect()
    } else {
        folder.into()
    };
    format!("{}.m4a", folder_name(&format!("{device} {what}")))
}

fn uuid() -> String {
    let mut b = [0u8; 16];
    rand::RngCore::fill_bytes(&mut rand::thread_rng(), &mut b);
    b[6] = b[6] & 0x0F | 0x40;
    b[8] = b[8] & 0x3F | 0x80;
    let h = hex::encode_upper(b);
    format!("{}-{}-{}-{}-{}", &h[..8], &h[8..12], &h[12..16], &h[16..20], &h[20..])
}

fn rounded(v: f64) -> f64 {
    (v.clamp(0.0, 1.0) * 10_000.0).round() / 10_000.0
}

pub struct DataContext<'a> {
    pub timeline: &'a Timeline,
    pub take: &'a str,
    pub folder: &'a str,
    pub device_id: &'a str,
    pub wall_ms: u64,
    pub input_on: bool,
}

/// The `LabKeyDisplay` words: `LabInputWords.keyDisplay`.
fn key_display(key: &str, modifiers: &[&str]) -> String {
    let mut out: String = [("control", "\u{2303}"), ("alt", "\u{2325}"), ("shift", "\u{21E7}"), ("command", "\u{2318}")]
        .iter()
        .filter(|(m, _)| modifiers.contains(m))
        .map(|(_, s)| *s)
        .collect();
    out.push_str(match key {
        "Return" => "\u{21A9}",
        "Tab" => "\u{21E5}",
        "Backspace" => "\u{232B}",
        "Delete" => "\u{2326}",
        "Escape" => "Esc",
        "ArrowLeft" => "\u{2190}",
        "ArrowRight" => "\u{2192}",
        "ArrowDown" => "\u{2193}",
        "ArrowUp" => "\u{2191}",
        k if k.chars().count() == 1 => return out + &k.to_uppercase(),
        k => k,
    });
    out
}

/// Writes every data file and the log, and returns the manifest's `data` map and the log's path, relative to `package`.
pub fn write_files(package: &Path, c: &DataContext, records: &[(u64, Value)]) -> io::Result<(BTreeMap<String, String>, String)> {
    let tl = c.timeline;
    let ms = |us: u64| us / 1000;
    let wall = |t: u64| c.wall_ms + t.saturating_sub(tl.zero) / 1000;
    let mut log: Vec<(u64, Value)> = Vec::new();
    let mut add = |t: u64, kind: &str, actor: &str, device: Option<&str>, mut payload: Map<String, Value>| {
        payload.insert("wall".into(), wall(t).into());
        let at = ms(tl.position(t));
        let mut e = json!({"v": 1, "id": uuid(), "t": at, "kind": kind, "actor": actor, "payload": payload});
        if let Some(d) = device {
            e["device"] = d.into();
        }
        log.push((at, e));
    };
    add(tl.zero, "recording.start", "observer", None, Map::new());
    let status = if c.input_on { "on" } else { "off" };
    add(tl.zero, "input.state", "tester", Some(c.device_id), Map::from_iter([("status".to_string(), Value::from(status))]));
    for (a, b) in &tl.pauses {
        add(*a, "recording.pause", "observer", None, Map::new());
        if *b < tl.stop {
            add(*b, "recording.resume", "observer", None, Map::new());
        }
    }

    let (mut pointer_t, mut pointer_x, mut pointer_y) = (Vec::new(), Vec::new(), Vec::new());
    let mut clicks: Vec<(u64, f64, f64, String)> = Vec::new();
    let mut rec_clicks: Vec<Value> = Vec::new();
    let mut keys: Vec<Value> = Vec::new();
    let mut activity: Vec<(u64, Value)> = Vec::new();
    let mut web: Vec<(u64, Value)> = Vec::new();
    let mut link: Option<String> = None;
    // Each website test starts its visit ids again: later ones are told apart (`LabWebLog`).
    let mut tests: Vec<String> = Vec::new();
    let mut click_times: BTreeMap<(usize, u64), u64> = BTreeMap::new();

    for (t, v) in records {
        match v["k"].as_str() {
            Some("log") => {
                let kind = v["kind"].as_str().unwrap_or_default();
                add(*t, kind, "tester", Some(c.device_id), v["payload"].as_object().cloned().unwrap_or_default());
            }
            Some("input") => {
                let e = &v["e"];
                let Some(at) = e["t"].as_u64().and_then(|t| tl.at(t)) else { continue };
                let xy = e["x"].as_f64().zip(e["y"].as_f64()).filter(|(x, y)| x.is_finite() && y.is_finite());
                match (e["kind"].as_str(), xy) {
                    (Some("move"), Some((x, y))) => {
                        if pointer_t.last().is_none_or(|l| ms(at).saturating_sub(*l) >= POINTER_GAP_MS) {
                            pointer_t.push(ms(at));
                            pointer_x.push(rounded(x));
                            pointer_y.push(rounded(y));
                        }
                    }
                    (Some("click"), Some((x, y))) => {
                        rec_clicks.push(json!({"t": at as f64 / 1e6, "x": x, "y": y}));
                        clicks.push((ms(at), rounded(x), rounded(y), e["button"].as_str().unwrap_or("left").to_string()));
                    }
                    (Some("key"), _) if e["down"].as_bool().unwrap_or(true) => {
                        if let Some(key) = e["key"].as_str() {
                            let modifiers: Vec<&str> = e["modifiers"].as_array().map(|m| m.iter().filter_map(Value::as_str).collect()).unwrap_or_default();
                            keys.push(json!({"t": at as f64 / 1e6, "text": key_display(key, &modifiers)}));
                        }
                    }
                    _ => {}
                }
            }
            Some("activity") => {
                let mut e = v["e"].clone();
                // What is state (the app in front, idle) is said again at the start and after a pause: `at` is when.
                let Some(at) = v["at"].as_u64().or_else(|| e["t"].as_u64()).and_then(|t| tl.at(t)) else { continue };
                let Some(o) = e.as_object_mut() else { continue };
                o.remove("type");
                o.insert("t".into(), ms(at).into());
                activity.push((ms(at), e));
            }
            Some("web") => {
                let mut e = v["e"].clone();
                let test = v["test"].as_str().unwrap_or_default();
                let n = tests.iter().position(|x| x == test).unwrap_or_else(|| {
                    tests.push(test.to_string());
                    tests.len() - 1
                });
                link = link.or_else(|| v["url"].as_str().map(str::to_string));
                let agent = e["t"].as_u64();
                let Some(at) = v["at"].as_u64().or(agent).and_then(|t| tl.at(t)) else { continue };
                let answered = e["of"].as_u64();
                let Some(o) = e.as_object_mut() else { continue };
                if n > 0 {
                    for k in ["visit", "tab", "from"] {
                        if let Some(id) = o.get(k).and_then(Value::as_str).filter(|s| !s.is_empty()) {
                            let id = format!("o{}-{id}", n + 1);
                            o.insert(k.into(), id.into());
                        }
                    }
                }
                o.insert("t".into(), ms(at).into());
                if let Some(of) = answered {
                    // An answer to a click the log does not have answers nothing.
                    let Some(click) = click_times.get(&(n, of)).copied().or_else(|| tl.at(of).map(ms)) else { continue };
                    o.insert("of".into(), click.into());
                }
                if e["kind"] == "click" {
                    click_times.insert((n, agent.unwrap_or_default()), ms(at));
                }
                web.push((ms(at), e));
            }
            _ => {}
        }
    }
    add(tl.stop, "recording.stop", "observer", None, Map::new());

    let take = c.take;
    let folder = c.folder;
    let mut data = BTreeMap::new();
    let mut put = |key: &str, name: String, value: &Value| -> io::Result<()> {
        private::write_atomic(&package.join(&name), &serde_json::to_vec(value)?)?;
        data.insert(key.to_string(), name);
        Ok(())
    };
    if !pointer_t.is_empty() || !clicks.is_empty() {
        clicks.sort_by_key(|c| c.0);
        let value = json!({"v": 1, "t": pointer_t, "x": pointer_x, "y": pointer_y, "clicks": {
            "t": clicks.iter().map(|c| c.0).collect::<Vec<_>>(), "x": clicks.iter().map(|c| c.1).collect::<Vec<_>>(),
            "y": clicks.iter().map(|c| c.2).collect::<Vec<_>>(), "button": clicks.iter().map(|c| &c.3).collect::<Vec<_>>()}});
        put("pointer", format!("{take}.{folder}.pointer.json"), &value)?;
    }
    if !rec_clicks.is_empty() || !keys.is_empty() {
        put("events", format!("{take}.{folder}.events.json"), &json!({"clicks": rec_clicks, "keys": keys}))?;
    }
    web.sort_by_key(|e| e.0);
    if let Some(url) = link {
        put("web", format!("{take}.{folder}.web.json"), &json!({"url": url, "events": web.into_iter().map(|e| e.1).collect::<Vec<_>>(), "version": 1}))?;
    }
    activity.sort_by_key(|e| e.0);
    if !activity.is_empty() {
        put("activity", format!("{take}.{folder}.activity.json"), &json!({"events": activity.into_iter().map(|e| e.1).collect::<Vec<_>>(), "version": 1}))?;
    }

    log.sort_by_key(|e| e.0);
    let name = format!("{take}.lab.json");
    private::write_atomic(&package.join(&name), &serde_json::to_vec_pretty(&log.into_iter().map(|e| e.1).collect::<Vec<_>>())?)?;
    Ok((data, name))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn timeline() -> Timeline {
        Timeline { zero: 1_000_000, pauses: vec![(3_000_000, 5_000_000)], stop: 8_000_000 }
    }

    #[test]
    fn pauses_are_taken_out_of_take_time() {
        let t = timeline();
        assert_eq!(t.duration_us(), 5_000_000);
        assert_eq!((t.at(1_000_000), t.at(2_500_000), t.at(3_000_000), t.at(4_999_999), t.at(5_000_000), t.at(8_000_000)), (Some(0), Some(1_500_000), None, None, Some(2_000_000), Some(5_000_000)));
        assert_eq!(t.position(4_000_000), 2_000_000, "inside a pause reads as when it began");
        assert_eq!((t.at(900_000), t.at(100_000), t.at(9_000_000)), (Some(0), None, None));
    }

    #[test]
    fn names_are_the_macs() {
        assert_eq!(folder_name("  Lab/Mac:  1. "), "Lab-Mac- 1");
        assert_eq!(folder_name("..."), "Device");
        assert_eq!(web_name("Grace\u{2019}s Mac #2 / \u{1F600}"), "Graces Mac -2");
        assert_eq!(voice_file("This Mac", "mic"), "This Mac mic.m4a");
        let long = "A very long device name that goes on (2)";
        assert!(voice_file(long, "sound").ends_with(" (2) sound.m4a"), "{}", voice_file(long, "sound"));
    }

    #[test]
    fn the_data_files_have_the_apps_shapes() {
        let d = tempfile::tempdir().unwrap();
        let tl = timeline();
        let c = DataContext { timeline: &tl, take: "Take 1", folder: "Mac", device_id: "abc", wall_ms: 1000, input_on: true };
        let input = |t: u64, kind: &str, extra: Value| {
            let mut e = json!({"t": t, "kind": kind});
            e.as_object_mut().unwrap().extend(extra.as_object().unwrap().clone());
            (t, json!({"k": "input", "e": e}))
        };
        let records = vec![
            input(1_100_000, "move", json!({"x": 0.1, "y": 0.2})),
            input(1_150_000, "move", json!({"x": 0.3, "y": 0.2})),
            input(2_000_000, "click", json!({"x": 0.5, "y": 0.5, "button": "right"})),
            input(4_000_000, "click", json!({"x": 0.9, "y": 0.9})),
            input(6_000_000, "key", json!({"key": "s", "down": true, "modifiers": ["command"]})),
            (2_000_000, json!({"k": "web", "test": "a", "url": "https://x.test/", "e": {"t": 2_000_000u64, "kind": "click", "visit": "v1"}})),
            (2_100_000, json!({"k": "web", "test": "a", "e": {"t": 2_100_000u64, "kind": "answer", "visit": "v1", "of": 2_000_000u64, "what": "changed"}})),
            (7_000_000, json!({"k": "web", "test": "b", "url": "https://y.test/", "e": {"t": 7_000_000u64, "kind": "visit.start", "visit": "v1"}})),
            (500_000, json!({"k": "activity", "at": 1_000_000u64, "e": {"t": 500_000u64, "kind": "app", "app": "Notes"}})),
        ];
        let (data, log) = write_files(d.path(), &c, &records).unwrap();
        let read = |p: &str| serde_json::from_slice::<Value>(&std::fs::read(d.path().join(p)).unwrap()).unwrap();
        let p = read(&data["pointer"]);
        assert_eq!((p["t"].clone(), p["clicks"]["t"].clone(), p["clicks"]["button"].clone()), (json!([100]), json!([1000]), json!(["right"])));
        let e = read(&data["events"]);
        assert_eq!((e["clicks"][0]["t"].as_f64(), e["keys"][0]["text"].as_str()), (Some(1.0), Some("\u{2318}S")));
        let w = read(&data["web"]);
        assert_eq!((w["url"].as_str(), w["events"][1]["of"].as_u64(), w["events"][2]["visit"].as_str()), (Some("https://x.test/"), Some(1000), Some("o2-v1")));
        assert_eq!(read(&data["activity"])["events"][0]["t"], 0);
        let kinds: Vec<String> = read(&log).as_array().unwrap().iter().map(|e| format!("{} {}", e["kind"].as_str().unwrap(), e["t"])).collect();
        assert_eq!(kinds, ["recording.start 0", "input.state 0", "recording.pause 2000", "recording.resume 2000", "recording.stop 5000"]);
    }
}
