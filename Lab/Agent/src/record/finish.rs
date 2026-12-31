//! Turning a take's raw copy into the package of LW4 (`docs/specs/lab-web.md`), after Stop or at the next start after a
//! crash. Every output is made beside and renamed, so what is there is whole; a raw stream goes as soon as what was made
//! from it is safely written, and a second run picks up where the first stopped.

use std::collections::BTreeMap;
use std::fs::File;
use std::io::{self, Write};
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

use super::data::{self, DataContext, Timeline};
use super::mp4::{self, Audio, Video, VideoConfig, VideoSample};
use super::{private, raw, MediaTool, Options, Source};
use crate::media::MediaText;

/// What `start` wrote down about a take.
#[derive(Serialize, Deserialize, Debug, Clone)]
pub struct TakeMeta {
    pub session: String,
    pub take: u32,
    pub title: Option<String>,
    pub device_name: String,
    pub device_id: String,
    /// The agent clock at Start, and the wall clock then.
    pub zero_us: u64,
    pub wall_ms: u64,
    pub input_on: bool,
}

/// A take that is finished, as `lab-web.json` lists it.
#[derive(Serialize, Deserialize, Debug, Clone)]
pub struct Summary {
    pub entry: Value,
    /// What could not be made.
    pub problems: Vec<String>,
}

pub fn take_name(take: u32) -> String {
    format!("Take {take}")
}

fn round3(seconds: f64) -> f64 {
    (seconds * 1000.0).round() / 1000.0
}

fn free(o: &Options, dir: &Path) -> u64 {
    (o.free_bytes)(dir).unwrap_or(u64::MAX)
}

/// Room for an output about as large as `source`, and a margin.
fn room(o: &Options, dir: &Path, sources: &[&Path]) -> Result<(), String> {
    let need: u64 = sources.iter().filter_map(|p| std::fs::metadata(p).ok()).map(|m| m.len()).sum();
    if free(o, dir) < need + need / 10 + o.finish_margin {
        return Err("waiting for disk space".into());
    }
    Ok(())
}

struct Events {
    timeline: Timeline,
    records: Vec<(u64, Value)>,
}

/// The pauses and the stop, and everything that happened. With no Stop (a crash) the take ends with the last thing kept.
fn events(dir: &Path, meta: &TakeMeta, last_media: u64) -> io::Result<Events> {
    let mut records = Vec::new();
    let (mut pauses, mut paused, mut stop, mut last) = (Vec::new(), None::<u64>, None, last_media.max(meta.zero_us));
    raw::read(&dir.join(Source::Events.file()), |r| {
        let Ok(v) = serde_json::from_slice::<Value>(&r.data) else { return };
        last = last.max(r.t);
        match v["k"].as_str() {
            Some("pause") => paused = paused.or(Some(r.t)),
            Some("resume") => pauses.extend(paused.take().map(|a| (a, r.t))),
            Some("stop") => stop = Some(r.t),
            _ => records.push((r.t, v)),
        }
    })?;
    let stop = stop.unwrap_or(last);
    pauses.extend(paused.map(|a| (a, stop.max(a))));
    Ok(Events { timeline: Timeline { zero: meta.zero_us, pauses, stop }, records })
}

/// The last capture time of a media file: the end of a take that never stopped.
fn last_time(dir: &Path) -> io::Result<u64> {
    let mut last = 0;
    for s in [Source::Screen, Source::Camera, Source::Mic, Source::Sound] {
        raw::read(&dir.join(s.file()), |r| {
            if r.kind != raw::CONFIG {
                // An audio block and a frame last about this long past their stamp.
                last = last.max(r.t + 20_000);
            }
        })?;
    }
    Ok(last)
}

/// The frames of a video file that are in the take, from its first key frame on.
fn video(path: &Path, tl: &Timeline) -> io::Result<Option<Video>> {
    let mut configs: Vec<VideoConfig> = Vec::new();
    let mut samples: Vec<VideoSample> = Vec::new();
    let mut current = None;
    let mut need_key = true;
    let mut paused_before = 0;
    raw::read(path, |r| match r.kind {
        raw::CONFIG => {
            let text = std::str::from_utf8(&r.data).ok().and_then(MediaText::from_json);
            let Some(MediaText::Config { width, height, description, .. }) = text else { return };
            let Ok(avcc) = base64::Engine::decode(&base64::engine::general_purpose::STANDARD, description) else { return };
            let c = VideoConfig { width, height, avcc };
            let at = configs.iter().position(|x| *x == c).unwrap_or_else(|| {
                configs.push(c);
                configs.len() - 1
            });
            need_key |= current != Some(at);
            current = Some(at);
        }
        raw::KEY | raw::DELTA => {
            let Some(at_us) = tl.at(r.t) else { return };
            // What was cut out by a pause is what a later delta frame was built on.
            let paused = tl.pauses.iter().filter(|(a, _)| *a <= r.t).count();
            need_key |= paused != paused_before;
            paused_before = paused;
            let (Some(config), key) = (current, r.kind == raw::KEY) else { return };
            if need_key && !key {
                return;
            }
            need_key = false;
            samples.push(VideoSample { at_us, offset: r.offset, len: r.data.len() as u32, key, config });
        }
        _ => {}
    })?;
    if samples.is_empty() {
        return Ok(None);
    }
    // Sizes with no picture in the take are left out.
    let used: Vec<usize> = (0..configs.len()).filter(|i| samples.iter().any(|s| s.config == *i)).collect();
    for s in &mut samples {
        s.config = used.iter().position(|i| *i == s.config).unwrap_or(0);
    }
    let configs = used.iter().map(|i| configs[*i].clone()).collect();
    Ok(Some(Video { source: File::open(path)?, configs, samples }))
}

/// One audio stream as AAC, `seconds` long from the take's zero: the raw Opus packets placed by their times (gaps are
/// silence), then the converter. None when the stream has nothing.
fn aac(o: &Options, dir: &Path, source: Source, tl: &Timeline) -> Result<Option<PathBuf>, String> {
    let out = dir.join(format!("{}.aac", source.name()));
    if out.exists() {
        return Ok(Some(out));
    }
    let path = dir.join(source.file());
    let mut packets: Vec<(u64, u64, u32)> = Vec::new();
    raw::read(&path, |r| {
        if r.kind == raw::OPUS {
            if let Some(us) = tl.at(r.t) {
                packets.push((us * 48 / 1000, r.offset, r.data.len() as u32));
            }
        }
    })
    .map_err(|e| e.to_string())?;
    if packets.is_empty() {
        return Ok(None);
    }
    packets.sort_by_key(|p| p.0);
    room(o, dir, &[&path])?;
    let input = dir.join(format!("{}.opus", source.name()));
    (|| -> io::Result<()> {
        use std::io::{Read, Seek};
        let mut from = File::open(&path)?;
        let mut w = io::BufWriter::new(private::create(&input)?);
        for (at, offset, len) in &packets {
            let mut data = vec![0; *len as usize];
            from.seek(io::SeekFrom::Start(*offset))?;
            from.read_exact(&mut data)?;
            w.write_all(&at.to_be_bytes())?;
            w.write_all(&len.to_be_bytes())?;
            w.write_all(&data)?;
        }
        w.flush()
    })()
    .map_err(|e| e.to_string())?;
    let tool: &dyn MediaTool = o.tool.as_deref().ok_or("no media converter on this computer")?;
    let tmp = private::temporary(&out);
    let channels = if source == Source::Sound { 2 } else { 1 };
    tool.aac(&input, &tmp, channels, tl.duration_us() * 48 / 1000)?;
    private::restrict(&tmp);
    std::fs::rename(&tmp, &out).map_err(|e| e.to_string())?;
    let _ = std::fs::remove_file(input);
    Ok(Some(out))
}

/// The converter's output: `u32 priming`, then `u32 length | access unit` until the end.
fn audio(path: &Path, channels: u16) -> io::Result<Audio> {
    let bytes = std::fs::read(path)?;
    let bad = || io::Error::new(io::ErrorKind::InvalidData, "the converted audio is damaged");
    let word = |at: usize| bytes.get(at..at + 4).map(|b| u32::from_be_bytes(b.try_into().unwrap()));
    let priming = word(0).ok_or_else(bad)?;
    let (mut at, mut samples) = (4, Vec::new());
    while at < bytes.len() {
        let len = word(at).ok_or_else(bad)?;
        at += 4;
        if at + len as usize > bytes.len() {
            return Err(bad());
        }
        samples.push((at as u64, len));
        at += len as usize;
    }
    Ok(Audio { source: File::open(path)?, channels, priming, samples })
}

/// Writes an MP4 beside `out` and renames it there.
fn put_mp4(out: &Path, video: Option<Video>, audio: Option<Audio>, duration_us: u64) -> Result<(), String> {
    private::dir(out.parent().expect("a file in a folder")).map_err(|e| e.to_string())?;
    let tmp = private::temporary(out);
    mp4::write(&tmp, video, audio, duration_us).map_err(|e| {
        let _ = std::fs::remove_file(&tmp);
        e.to_string()
    })?;
    std::fs::rename(&tmp, out).map_err(|e| e.to_string())
}

/// Finishes the take in `session_dir/raw/Take N`. An error leaves what is needed to try again.
pub fn finish(o: &Options, session_dir: &Path, take: u32) -> Result<Summary, String> {
    let name = take_name(take);
    let dir = session_dir.join("raw").join(&name);
    let package = session_dir.join("package");
    let io = |e: io::Error| e.to_string();
    let meta: TakeMeta = serde_json::from_slice(&std::fs::read(dir.join("meta.json")).map_err(io)?).map_err(|e| e.to_string())?;
    private::dir(&package).map_err(io)?;

    // Decided once, and kept: a later run may no longer have every raw stream to work it out from.
    let plan = dir.join("plan.json");
    let (events, plan_value) = match std::fs::read(&plan).ok().and_then(|b| serde_json::from_slice::<Value>(&b).ok()) {
        Some(v) => (events(&dir, &meta, v["stop"].as_u64().unwrap_or(0)).map_err(io)?, v),
        None => {
            let e = events(&dir, &meta, last_time(&dir).map_err(io)?).map_err(io)?;
            let v = json!({"stop": e.timeline.stop});
            private::write_atomic(&plan, v.to_string().as_bytes()).map_err(io)?;
            (e, v)
        }
    };
    let mut tl = events.timeline.clone();
    tl.stop = plan_value["stop"].as_u64().unwrap_or(tl.stop);
    let duration = tl.duration_us().max(1);

    let folder = data::folder_name(&meta.device_name);
    let web = data::web_name(&meta.device_name);
    let voices = format!("{name} voices");
    let screen_path = format!("web/{name} - {web}.mp4");
    let camera_path = format!("web/cameras/{name} - {web}.mp4");
    let mut device = serde_json::Map::from_iter([("name".to_string(), json!(folder))]);
    let mut problems = Vec::new();
    let mut voice_list = Vec::new();

    // `voices.json`, as the Mac writes it.
    let voice = |what: &str, voice_list: &mut Vec<Value>| {
        let file = data::voice_file(&folder, what);
        let label = file.trim_end_matches(".m4a").to_string();
        voice_list.push(json!({"name": label, "userID": 0, "file": file, "firstHeardMs": 0, "secondsHeard": round3(duration as f64 / 1e6)}));
    };

    // The microphone.
    let mic_rel = format!("{voices}/{}", data::voice_file(&folder, "mic"));
    let mic_raw = dir.join(Source::Mic.file());
    if !package.join(&mic_rel).exists() {
        if let Some(converted) = aac(o, &dir, Source::Mic, &tl)? {
            room(o, &package, &[&converted])?;
            put_mp4(&package.join(&mic_rel), None, Some(audio(&converted, 1).map_err(io)?), duration)?;
        }
    }
    if package.join(&mic_rel).exists() {
        voice("mic", &mut voice_list);
        device.insert("mic".into(), json!({"path": mic_rel, "offset": 0.0}));
        remove(&[&mic_raw, &dir.join("mic.aac")]);
    }

    // The screen, the machine's sound inside it.
    let screen_raw = dir.join(Source::Screen.file());
    let sound_raw = dir.join(Source::Sound.file());
    let sound_rel = format!("{voices}/{}", data::voice_file(&folder, "sound"));
    if !package.join(&screen_path).exists() && !package.join(&sound_rel).exists() {
        let sound = aac(o, &dir, Source::Sound, &tl)?;
        match video(&screen_raw, &tl).map_err(io)? {
            Some(v) => {
                room(o, &package, &[&screen_raw, &sound_raw])?;
                let sound = sound.as_deref().map(|p| audio(p, 2)).transpose().map_err(io)?;
                put_mp4(&package.join(&screen_path), Some(v), sound, duration)?;
            }
            // No picture: the sound stands alone.
            None => {
                if let Some(s) = sound {
                    put_mp4(&package.join(&sound_rel), None, Some(audio(&s, 2).map_err(io)?), duration)?;
                }
            }
        }
    }
    if package.join(&screen_path).exists() {
        device.insert("screen".into(), json!(screen_path));
        remove(&[&screen_raw, &sound_raw, &dir.join("sound.aac")]);
    } else if package.join(&sound_rel).exists() {
        voice("sound", &mut voice_list);
        device.insert("sound".into(), json!({"path": sound_rel, "offset": 0.0}));
        remove(&[&sound_raw, &dir.join("sound.aac")]);
    }

    // The camera.
    let camera_raw = dir.join(Source::Camera.file());
    if !package.join(&camera_path).exists() {
        if let Some(v) = video(&camera_raw, &tl).map_err(io)? {
            room(o, &package, &[&camera_raw])?;
            put_mp4(&package.join(&camera_path), Some(v), None, duration)?;
        }
    }
    if package.join(&camera_path).exists() {
        device.insert("camera".into(), json!(camera_path));
        remove(&[&camera_raw]);
    }

    if !voice_list.is_empty() {
        private::write_atomic(&package.join(&voices).join("voices.json"), &serde_json::to_vec_pretty(&voice_list).map_err(|e| e.to_string())?).map_err(io)?;
    }

    let context = DataContext { timeline: &tl, take: &name, folder: &folder, device_id: &meta.device_id, wall_ms: meta.wall_ms, input_on: meta.input_on };
    let (files, log) = data::write_files(&package, &context, &events.records).map_err(io)?;
    if !files.is_empty() {
        device.insert("data".into(), json!(files));
    }
    let devices: Vec<Value> = if device.len() > 1 { vec![Value::Object(device)] } else { Vec::new() };
    let entry = json!({
        "no": meta.take,
        "name": meta.title.as_deref().unwrap_or(&name),
        "seconds": round3(duration as f64 / 1e6),
        "log": log,
        "devices": devices,
    });
    if !package.join("thumbnail.jpg").exists() && package.join(&screen_path).exists() {
        let at = (duration as f64 / 1e6 - 0.1).clamp(0.0, 1.0);
        let out = package.join("thumbnail.jpg");
        let tmp = private::temporary(&out);
        match o.tool.as_deref().ok_or_else(|| "no media converter on this computer".to_string()).and_then(|t| t.thumbnail(&package.join(&screen_path), &tmp, at)) {
            Ok(()) => {
                private::restrict(&tmp);
                std::fs::rename(&tmp, &out).map_err(io)?;
            }
            Err(e) => problems.push(format!("thumbnail: {e}")),
        }
    }

    let summary = Summary { entry, problems };
    let takes = session_dir.join("takes");
    private::dir(&takes).map_err(io)?;
    private::write_atomic(&takes.join(format!("{name}.json")), &serde_json::to_vec(&summary).map_err(|e| e.to_string())?).map_err(io)?;
    write_manifest(session_dir).map_err(io)?;
    // Everything is in the package now.
    std::fs::remove_dir_all(&dir).map_err(io)?;
    let _ = std::fs::remove_dir(session_dir.join("raw"));
    Ok(summary)
}

fn remove(paths: &[&Path]) {
    for p in paths {
        let _ = std::fs::remove_file(p);
    }
}

/// The finished takes of a session, in number order.
pub fn summaries(session_dir: &Path) -> BTreeMap<u32, Summary> {
    let Ok(entries) = std::fs::read_dir(session_dir.join("takes")) else { return BTreeMap::new() };
    entries
        .flatten()
        .filter_map(|e| {
            let n = take_number(e.file_name().to_string_lossy().strip_suffix(".json")?)?;
            Some((n, serde_json::from_slice(&std::fs::read(e.path()).ok()?).ok()?))
        })
        .collect()
}

pub fn take_number(name: &str) -> Option<u32> {
    name.strip_prefix("Take ")?.parse().ok()
}

/// `lab-web.json` from the finished takes.
pub fn write_manifest(session_dir: &Path) -> io::Result<()> {
    let takes: Vec<Value> = summaries(session_dir).into_values().map(|s| s.entry).collect();
    let path = session_dir.join("package").join("lab-web.json");
    if takes.is_empty() {
        let _ = std::fs::remove_file(path);
        return Ok(());
    }
    private::write_atomic(&path, &serde_json::to_vec_pretty(&json!({"v": 1, "takes": takes}))?)
}
