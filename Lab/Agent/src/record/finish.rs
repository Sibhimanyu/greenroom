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
    /// Raw files that hold more than the package got: they stay in `raw/Take N/`, and the take is not tried again.
    #[serde(default)]
    pub kept: Vec<String>,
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

/// A media frame this far from both ends of a pause means the pause's end was lost: the recorder takes none while
/// paused. Near its ends some are normal, since a frame captured just before Resume arrives just after it.
const PAUSE_SLACK: u64 = 1_000_000;

struct Events {
    timeline: Timeline,
    records: Vec<(u64, Value)>,
    damaged: bool,
}

/// The pauses and the stop, and everything that happened. With no Stop (a crash) the take ends with the last thing kept.
fn events(dir: &Path, meta: &TakeMeta, last_media: u64) -> io::Result<Events> {
    let mut records = Vec::new();
    let (mut pauses, mut paused, mut stop, mut last) = (Vec::new(), None::<u64>, None, last_media.max(meta.zero_us));
    let damaged = raw::read(&dir.join(Source::Events.file()), |r| {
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
    Ok(Events { timeline: Timeline { zero: meta.zero_us, pauses, stop }, records, damaged })
}

/// The last capture time of a media file: the end of a take that never stopped.
fn last_time(dir: &Path) -> io::Result<u64> {
    let mut last = 0;
    for s in [Source::Screen, Source::Camera, Source::Mic, Source::Sound, Source::Talk] {
        raw::read(&dir.join(s.file()), |r| {
            if r.kind != raw::CONFIG {
                // An audio block and a frame last about this long past their stamp.
                last = last.max(r.t + 20_000);
            }
        })?;
    }
    Ok(last)
}

/// What a raw media file holds, as far as keeping it goes.
#[derive(Default)]
struct Survey {
    /// Frames or blocks that fall in the take. Those a pause or the Stop cut out are not counted: they are not wanted.
    wanted: usize,
    /// Why the file must stay whatever was made from it.
    trouble: Option<&'static str>,
}

fn in_a_pause(tl: &Timeline, t: u64) -> bool {
    tl.pauses.iter().any(|(a, b)| t > a + PAUSE_SLACK && t + PAUSE_SLACK < *b)
}

/// The frames of a video file that are in the take, from its first key frame on. After anything unreadable, nothing
/// until the next config and key frame (the recorder writes the config before every key frame).
fn video(path: &Path, tl: &Timeline) -> io::Result<(Option<Video>, Survey)> {
    let mut configs: Vec<VideoConfig> = Vec::new();
    let mut samples: Vec<VideoSample> = Vec::new();
    let mut current = None;
    let mut need_key = true;
    let mut paused_before = 0;
    let mut survey = Survey::default();
    let (mut bad_config, mut without_config, mut cut_wrongly) = (false, false, false);
    let damaged = raw::read(path, |r| {
        if r.after_gap {
            (current, need_key) = (None, true);
        }
        match r.kind {
            raw::CONFIG => {
                let config = std::str::from_utf8(&r.data).ok().and_then(MediaText::from_json).and_then(|text| {
                    let MediaText::Config { width, height, description, .. } = text else { return None };
                    let avcc = base64::Engine::decode(&base64::engine::general_purpose::STANDARD, description).ok()?;
                    (avcc.len() > 6).then_some(VideoConfig { width, height, avcc })
                });
                let Some(c) = config else {
                    // What follows belongs to it, not to the one before.
                    (current, bad_config) = (None, true);
                    return;
                };
                let at = configs.iter().position(|x| *x == c).unwrap_or_else(|| {
                    configs.push(c);
                    configs.len() - 1
                });
                need_key |= current != Some(at);
                current = Some(at);
            }
            raw::KEY | raw::DELTA => {
                cut_wrongly |= in_a_pause(tl, r.t);
                let Some(at_us) = tl.at(r.t) else { return };
                survey.wanted += 1;
                // What was cut out by a pause is what a later delta frame was built on.
                let paused = tl.pauses.iter().filter(|(a, _)| *a <= r.t).count();
                need_key |= paused != paused_before;
                paused_before = paused;
                let Some(config) = current else {
                    without_config = true;
                    return;
                };
                let key = r.kind == raw::KEY;
                if need_key && !key {
                    return;
                }
                need_key = false;
                samples.push(VideoSample { at_us, offset: r.offset, len: r.data.len() as u32, key, config });
            }
            _ => {}
        }
    })?;
    survey.trouble = if damaged {
        Some("part of it is damaged")
    } else if cut_wrongly {
        Some("it has pictures from inside a pause")
    } else if bad_config && without_config {
        Some("some pictures have no readable settings")
    } else if survey.wanted > 0 && samples.is_empty() {
        Some("no picture could be made from it")
    } else {
        None
    };
    if samples.is_empty() {
        return Ok((None, survey));
    }
    // Sizes with no picture in the take are left out.
    let used: Vec<usize> = (0..configs.len()).filter(|i| samples.iter().any(|s| s.config == *i)).collect();
    for s in &mut samples {
        s.config = used.iter().position(|i| *i == s.config).unwrap_or(0);
    }
    let configs = used.iter().map(|i| configs[*i].clone()).collect();
    Ok((Some(Video { source: File::open(path)?, configs, samples }), survey))
}

/// `(sample position, offset, length)` of an Opus packet.
type Packet = (u64, u64, u32);

/// The Opus packets that are in the take, and what the file holds.
fn packets(path: &Path, tl: &Timeline) -> io::Result<(Vec<Packet>, Survey)> {
    let mut out = Vec::new();
    let mut cut_wrongly = false;
    let damaged = raw::read(path, |r| {
        if r.kind == raw::OPUS {
            cut_wrongly |= in_a_pause(tl, r.t);
            if let Some(us) = tl.at(r.t) {
                out.push((us * 48 / 1000, r.offset, r.data.len() as u32));
            }
        }
    })?;
    let trouble = if damaged { Some("part of it is damaged") } else if cut_wrongly { Some("it has sound from inside a pause") } else { None };
    let survey = Survey { wanted: out.len(), trouble };
    Ok((out, survey))
}

/// One audio stream as AAC, `seconds` long from the take's zero: the raw Opus packets placed by their times (gaps are
/// silence), then the converter. None when the stream has nothing.
fn aac(o: &Options, dir: &Path, source: Source, tl: &Timeline) -> Result<Option<PathBuf>, String> {
    let path = dir.join(source.file());
    let (packets, _) = packets(&path, tl).map_err(|e| e.to_string())?;
    let channels = if source == Source::Sound { 2 } else { 1 };
    aac_of(o, dir, source.name(), &path, packets, channels, tl)
}

/// `aac` of some of a raw file's packets, under its own name.
fn aac_of(o: &Options, dir: &Path, stem: &str, path: &Path, mut packets: Vec<Packet>, channels: u16, tl: &Timeline) -> Result<Option<PathBuf>, String> {
    let out = dir.join(format!("{stem}.aac"));
    if out.exists() {
        return Ok(Some(out));
    }
    if packets.is_empty() {
        return Ok(None);
    }
    packets.sort_by_key(|p| p.0);
    room(o, dir, &[path])?;
    let input = dir.join(format!("{stem}.opus"));
    (|| -> io::Result<()> {
        use std::io::{Read, Seek};
        let mut from = File::open(path)?;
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
    tool.aac(&input, &tmp, channels, tl.duration_us() * 48 / 1000)?;
    private::restrict(&tmp);
    std::fs::rename(&tmp, &out).map_err(|e| e.to_string())?;
    let _ = std::fs::remove_file(input);
    Ok(Some(out))
}

/// The person of a `talk` block that came from the session's Mac, which has no server id.
pub const MAC: &str = "mac";

/// What `talk.rec` holds for each person, in the order they first talked, and for the file as a whole.
fn talkers(path: &Path, tl: &Timeline) -> io::Result<(Vec<(String, Vec<Packet>)>, Survey)> {
    let mut out: Vec<(String, Vec<Packet>)> = Vec::new();
    let (mut wanted, mut cut_wrongly, mut unreadable) = (0, false, false);
    let damaged = raw::read(path, |r| {
        if r.kind != raw::OPUS {
            return;
        }
        cut_wrongly |= in_a_pause(tl, r.t);
        let Some(us) = tl.at(r.t) else { return };
        let len = r.data.first().map_or(0, |n| usize::from(*n));
        let Some(person) = r.data.get(1..1 + len).and_then(|b| std::str::from_utf8(b).ok()).filter(|p| !p.is_empty() && r.data.len() > 1 + len) else {
            unreadable = true;
            return;
        };
        wanted += 1;
        let i = out.iter().position(|(p, _)| p == person).unwrap_or_else(|| {
            out.push((person.into(), Vec::new()));
            out.len() - 1
        });
        out[i].1.push((us * 48 / 1000, r.offset + 1 + len as u64, (r.data.len() - 1 - len) as u32));
    })?;
    let trouble = if damaged || unreadable {
        Some("part of it is damaged")
    } else if cut_wrongly {
        Some("it has sound from inside a pause")
    } else {
        None
    };
    Ok((out, Survey { wanted, trouble }))
}

/// One person's track, as `talk.json` keeps it: the raw file may be gone by the time a second run reads this.
#[derive(Serialize, Deserialize)]
struct Track {
    person: String,
    file: String,
    first_ms: u64,
    seconds: f64,
}

/// The crew's tracks (CR48), made into `voices` if they are not there yet.
fn talk_tracks(o: &Options, dir: &Path, package: &Path, voices: &str, tl: &Timeline, duration: u64) -> Result<Vec<Track>, String> {
    let list = dir.join("talk.json");
    if let Some(done) = std::fs::read(&list).ok().and_then(|b| serde_json::from_slice(&b).ok()) {
        return Ok(done);
    }
    let path = dir.join(Source::Talk.file());
    let (people, _) = talkers(&path, tl).map_err(|e| e.to_string())?;
    let (mut out, mut crew) = (Vec::new(), 0);
    for (i, (person, packets)) in people.into_iter().enumerate() {
        let file = if person == MAC {
            "Control room.m4a".to_string()
        } else {
            crew += 1;
            format!("Crew voice {crew}.m4a")
        };
        let first_ms = packets.iter().map(|p| p.0).min().unwrap_or(0) / 48;
        // A packet is 20 ms.
        let seconds = round3(packets.len() as f64 * 0.02);
        let to = package.join(voices).join(&file);
        if !to.exists() {
            let Some(converted) = aac_of(o, dir, &format!("talk-{i}"), &path, packets, 1, tl)? else { continue };
            room(o, package, &[&converted])?;
            put_mp4(&to, None, Some(audio(&converted, 1).map_err(|e| e.to_string())?), duration)?;
            let _ = std::fs::remove_file(converted);
        }
        out.push(Track { person, file, first_ms, seconds });
    }
    if !out.is_empty() {
        private::write_atomic(&list, &serde_json::to_vec(&out).map_err(|e| e.to_string())?).map_err(|e| e.to_string())?;
    }
    Ok(out)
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
    // Finished before: either its raw files are kept, or removing them was cut short.
    if let Some(done) = summaries(session_dir).remove(&take) {
        if done.kept.is_empty() {
            let _ = std::fs::remove_dir_all(&dir);
            let _ = std::fs::remove_dir(session_dir.join("raw"));
        }
        write_manifest(session_dir).map_err(io)?;
        return Ok(done);
    }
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

    // Looked at before anything is removed: a raw file goes only if all it holds that is wanted has gone somewhere.
    let mut surveys = BTreeMap::new();
    for s in [Source::Screen, Source::Camera, Source::Mic, Source::Sound, Source::Talk] {
        let path = dir.join(s.file());
        let mut survey = match s {
            Source::Screen | Source::Camera => video(&path, &tl).map_err(io)?.1,
            Source::Talk => talkers(&path, &tl).map_err(io)?.1,
            _ => packets(&path, &tl).map_err(io)?.1,
        };
        if events.damaged {
            // The pauses may be wrong, and with them what was left out.
            survey.trouble = survey.trouble.or(Some("the take's events are damaged"));
        }
        surveys.insert(s, survey);
    }
    let clean = |s: Source| surveys[&s].trouble.is_none();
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
        if clean(Source::Mic) {
            remove(&[&mic_raw]);
        }
        remove(&[&dir.join("mic.aac")]);
    }

    // The screen, the machine's sound inside it.
    let screen_raw = dir.join(Source::Screen.file());
    let sound_raw = dir.join(Source::Sound.file());
    let sound_rel = format!("{voices}/{}", data::voice_file(&folder, "sound"));
    if !package.join(&screen_path).exists() && !package.join(&sound_rel).exists() {
        let sound = aac(o, &dir, Source::Sound, &tl)?;
        match video(&screen_raw, &tl).map_err(io)?.0 {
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
        if clean(Source::Screen) {
            remove(&[&screen_raw]);
        }
        if clean(Source::Sound) {
            remove(&[&sound_raw]);
        }
        remove(&[&dir.join("sound.aac")]);
    } else if package.join(&sound_rel).exists() {
        voice("sound", &mut voice_list);
        device.insert("sound".into(), json!({"path": sound_rel, "offset": 0.0}));
        if clean(Source::Sound) {
            remove(&[&sound_raw]);
        }
        remove(&[&dir.join("sound.aac")]);
    }

    // The camera.
    let camera_raw = dir.join(Source::Camera.file());
    if !package.join(&camera_path).exists() {
        if let Some(v) = video(&camera_raw, &tl).map_err(io)?.0 {
            room(o, &package, &[&camera_raw])?;
            put_mp4(&package.join(&camera_path), Some(v), None, duration)?;
        }
    }
    if package.join(&camera_path).exists() {
        device.insert("camera".into(), json!(camera_path));
        if clean(Source::Camera) {
            remove(&[&camera_raw]);
        }
    }

    // What the crew said.
    let talk = talk_tracks(o, &dir, &package, &voices, &tl, duration)?;
    let mut crew = Vec::new();
    for t in &talk {
        let label = t.file.trim_end_matches(".m4a");
        let mut heard = json!({"name": label, "userID": 0, "file": t.file, "firstHeardMs": t.first_ms, "secondsHeard": t.seconds});
        let mut track = json!({"name": "Control room", "path": format!("{voices}/{}", t.file), "offset": 0.0});
        if t.person != MAC {
            heard["person"] = json!(t.person);
            track["person"] = json!(t.person);
            track["name"] = json!("Crew");
        }
        voice_list.push(heard);
        crew.push(track);
    }
    if !talk.is_empty() && clean(Source::Talk) {
        remove(&[&dir.join(Source::Talk.file())]);
    }

    // What is still here either holds nothing wanted, or stays.
    let made = |s: Source| match s {
        Source::Screen => package.join(&screen_path).exists(),
        Source::Camera => package.join(&camera_path).exists(),
        Source::Mic => package.join(&mic_rel).exists(),
        Source::Sound => package.join(&screen_path).exists() || package.join(&sound_rel).exists(),
        Source::Events => true,
        Source::Talk => !talk.is_empty(),
    };
    let mut kept = Vec::new();
    for (s, survey) in &surveys {
        let path = dir.join(s.file());
        if !path.exists() {
            continue;
        }
        match survey.trouble {
            None if survey.wanted == 0 || made(*s) => remove(&[&path]),
            trouble => {
                problems.push(format!("{}: {}; the raw file is kept", s.name(), trouble.unwrap_or("nothing was made from it")));
                kept.push(s.file());
            }
        }
    }
    if events.damaged {
        problems.push("events: part of it is damaged; the raw file is kept".into());
        kept.push(Source::Events.file());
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
    let mut entry = json!({
        "no": meta.take,
        "name": meta.title.as_deref().unwrap_or(&name),
        "seconds": round3(duration as f64 / 1e6),
        "log": log,
        "devices": devices,
    });
    if !crew.is_empty() {
        entry["voices"] = json!(crew);
    }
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

    let summary = Summary { entry, problems, kept };
    let takes = session_dir.join("takes");
    private::dir(&takes).map_err(io)?;
    private::write_atomic(&takes.join(format!("{name}.json")), &serde_json::to_vec(&summary).map_err(|e| e.to_string())?).map_err(io)?;
    write_manifest(session_dir).map_err(io)?;
    if summary.kept.is_empty() {
        // Everything wanted is in the package now.
        std::fs::remove_dir_all(&dir).map_err(io)?;
        let _ = std::fs::remove_dir(session_dir.join("raw"));
    }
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_the_middle_of_a_pause_is_wrong() {
        let tl = Timeline { zero: 0, pauses: vec![(10_000_000, 20_000_000)], stop: 30_000_000 };
        assert!(in_a_pause(&tl, 15_000_000));
        // Captured just before Resume, and here just after it.
        for t in [9_000_000, 10_050_000, 19_950_000, 21_000_000] {
            assert!(!in_a_pause(&tl, t), "{t}");
        }
    }
}
