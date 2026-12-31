//! Trial sender (CR18, CR31, CR34): pre-encoded H.264 and Opus to a headless Chrome over WebRTC on
//! loopback, with a data channel both ways. Prints one JSON line of measurements.

mod http;
mod media;
mod netsim;
mod permission;

use anyhow::{Context, Result};
use http::{epoch_ms, Mailbox};
use netsim::Link;
use serde_json::{json, Value};
use std::net::{TcpListener, UdpSocket};
use std::path::PathBuf;
use std::process::{Child, Command, Stdio};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use str0m::change::SdpOffer;
use str0m::crypto::Fingerprint;
use str0m::format::Codec;
use str0m::media::{Frequency, MediaKind, MediaTime, Mid, Pt};
use str0m::net::{Protocol, Receive};
use str0m::{Candidate, Event, IceConnectionState, Input, Output, Rtc};

const CHROME: &str = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";

struct Args {
    media: PathBuf,
    profile: PathBuf,
    loss: f64,
    delay: Duration,
    seconds: u64,
    case: String,
    /// Seconds of total silence towards the browser, ten seconds in, to provoke a key frame request.
    blackout: u64,
    jitter_ms: Option<u64>,
}

fn args() -> Result<Args> {
    let mut a = Args { media: "".into(), profile: "".into(), loss: 0.0, delay: Duration::ZERO, seconds: 30, case: "ok".into(), blackout: 0, jitter_ms: Some(0) };
    let mut it = std::env::args().skip(1);
    while let Some(flag) = it.next() {
        let v = it.next().with_context(|| format!("{flag} needs a value"))?;
        match flag.as_str() {
            "--media" => a.media = v.into(),
            "--profile" => a.profile = v.into(),
            "--loss" => a.loss = v.parse::<f64>()? / 100.0,
            "--delay" => a.delay = Duration::from_millis(v.parse()?),
            "--seconds" => a.seconds = v.parse()?,
            "--case" => a.case = v,
            "--blackout" => a.blackout = v.parse()?,
            "--jitter" => a.jitter_ms = v.parse().ok(),
            _ => anyhow::bail!("unknown flag {flag}"),
        }
    }
    anyhow::ensure!(!a.media.as_os_str().is_empty() && !a.profile.as_os_str().is_empty(), "--media and --profile are required");
    Ok(a)
}

/// The hidden browser, killed when the run ends however it ends.
struct Browser(Child);
impl Drop for Browser {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

fn browser(profile: &std::path::Path, url: &str) -> Result<Browser> {
    let child = Command::new(CHROME)
        .args(["--headless=new", "--no-first-run", "--no-default-browser-check", "--use-mock-keychain", "--password-store=basic"])
        .args(["--mute-audio", "--autoplay-policy=no-user-gesture-required", "--disable-background-networking", "--disable-sync"])
        // Without this Chrome will not pair with a 127.0.0.1 candidate; it keeps the whole trial on loopback.
        .arg("--allow-loopback-in-peer-connection")
        .arg(format!("--user-data-dir={}", profile.display()))
        .arg(url)
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()?;
    Ok(Browser(child))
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

struct Session {
    rtc: Rtc,
    tracks: Vec<(Mid, MediaKind)>,
    connected: Option<(Instant, f64)>,
    keyframe_wanted: bool,
    keyframe_requests: u32,
    pointer_messages: u32,
    key_messages: u32,
    ended: Option<String>,
}

fn payload_type(rtc: &mut Rtc, mid: Mid, codec: Codec) -> Option<Pt> {
    let writer = rtc.writer(mid)?;
    let all: Vec<_> = writer.payload_params().filter(|p| p.spec().codec == codec).cloned().collect();
    // High profile, packetization mode 1, as our encoder makes it.
    all.iter()
        .find(|p| p.spec().format.profile_level_id.is_some_and(|l| l >> 16 == 0x64) && p.spec().format.packetization_mode == Some(1))
        .or_else(|| all.first())
        .map(|p| p.pt())
}

impl Session {
    /// str0m is sans-I/O: after every change, drain what it wants sent and what happened.
    fn drain(&mut self, out: &mut Link, now: Instant) -> Instant {
        loop {
            match self.rtc.poll_output() {
                Ok(Output::Timeout(t)) => return t,
                Ok(Output::Transmit(t)) => out.push(now, t.destination, &t.contents),
                Ok(Output::Event(e)) => self.event(e, now),
                Err(e) => {
                    self.ended = Some(e.to_string());
                    self.rtc.disconnect();
                    return now + Duration::from_millis(100);
                }
            }
        }
    }

    fn event(&mut self, e: Event, now: Instant) {
        match e {
            Event::Connected => self.connected = Some((now, cpu_seconds())),
            Event::MediaAdded(m) => self.tracks.push((m.mid, m.kind)),
            Event::KeyframeRequest(_) => {
                self.keyframe_wanted = true;
                self.keyframe_requests += 1;
            }
            Event::IceConnectionStateChange(IceConnectionState::Disconnected) => self.ended = Some("ice disconnected".into()),
            Event::ChannelData(d) => {
                // Echoed on the same channel: the page times the round trip.
                if let Some(mut c) = self.rtc.channel(d.id) {
                    if d.data.starts_with(b"{\"p\"") {
                        self.pointer_messages += 1;
                    } else {
                        self.key_messages += 1;
                    }
                    let _ = c.write(d.binary, &d.data);
                }
            }
            _ => {}
        }
    }
}

fn percentiles(mut v: Vec<f64>) -> Value {
    if v.is_empty() {
        return Value::Null;
    }
    v.sort_by(f64::total_cmp);
    let at = |q: f64| (v[((v.len() - 1) as f64 * q).round() as usize] * 10.0).round() / 10.0;
    json!({"n": v.len(), "p50": at(0.5), "p95": at(0.95), "p99": at(0.99), "max": at(1.0)})
}

fn main() -> Result<()> {
    let a = args()?;
    let video = media::video(&std::fs::read(a.media.join("video.h264"))?);
    let audio = media::opus_packets(&std::fs::read(a.media.join("audio.ogg"))?);
    let video_bytes: usize = video.frames.iter().map(|f| f.avcc.len()).sum();

    let signer = Arc::new(permission::Signer::new());
    let server_key = signer.public_key();
    let mail = Arc::new(Mutex::new(Mailbox::default()));
    let listener = TcpListener::bind("127.0.0.1:0")?;
    let jitter = a.jitter_ms.map_or("default".into(), |j| j.to_string());
    let url = format!("http://127.0.0.1:{}/?case={}&seconds={}&jitter={jitter}", listener.local_addr()?.port(), a.case, a.seconds);
    http::serve(listener, signer, mail.clone());

    let socket = UdpSocket::bind("127.0.0.1:0")?;
    let local = socket.local_addr()?;
    let _browser = browser(&a.profile, &url)?;

    // The agent side asks the "server" for work, as it would over its own short poll.
    let started = Instant::now();
    let (offer_json, offer_sdp) = loop {
        anyhow::ensure!(started.elapsed() < Duration::from_secs(30), "the page sent no offer");
        std::thread::sleep(Duration::from_millis(200));
        if let Some(o) = mail.lock().unwrap().offer.take() {
            let sdp = o["sdp"].as_str().context("offer without sdp")?.to_string();
            break (o, sdp);
        }
    };

    let now_s = (epoch_ms() / 1000.0) as u64;
    let text = offer_json["permission"].as_str().unwrap_or("");
    let signature = offer_json["signature"].as_str().unwrap_or("");
    let permitted = match permission::check(&server_key, text, signature, &offer_sdp, now_s) {
        Ok(f) => f,
        Err(e) => {
            mail.lock().unwrap().answer = Some(json!({ "refused": e.to_string() }));
            std::thread::sleep(Duration::from_millis(600));
            println!("{}", json!({"case": a.case, "refused_before_answer": e.to_string()}));
            return Ok(());
        }
    };

    #[cfg(target_os = "macos")]
    let provider = str0m_apple_crypto::default_provider();
    #[cfg(windows)]
    let provider = str0m_wincrypto::default_provider();
    let mut rtc = Rtc::builder()
        .set_crypto_provider(Arc::new(provider))
        .clear_codecs()
        .enable_h264(true)
        .enable_opus(true, false)
        .build(Instant::now());
    rtc.add_local_candidate(Candidate::host(local, "udp")?).context("candidate")?;
    let answer = rtc.sdp_api().accept_offer(SdpOffer::from_sdp_string(&offer_sdp)?)?;
    // DTLS now expects the certificate the permission names, not merely the one the SDP claims.
    rtc.direct_api().set_remote_fingerprint(Fingerprint { hash_func: "sha-256".into(), bytes: permitted });

    let mut s = Session { rtc, tracks: Vec::new(), connected: None, keyframe_wanted: false, keyframe_requests: 0, pointer_messages: 0, key_messages: 0, ended: None };
    let mut up = Link::new(a.loss, a.delay, 0x9e37_79b9_7f4a_7c15);
    let mut down = Link::new(a.loss, a.delay, 0xd1b5_4a32_d192_ed03);
    let mut timeout = s.drain(&mut up, Instant::now());
    mail.lock().unwrap().answer = Some(json!({ "sdp": answer.to_sdp_string() }));

    let mut buf = vec![0; 2000];
    let mut sent: Vec<(u32, f64)> = Vec::new();
    let (mut cursor, mut video_ticks, mut audio_ticks, mut jumps) = (0usize, 0u64, 0u64, 0u32);
    let deadline = Instant::now() + Duration::from_secs(a.seconds + 20);
    let mut report = None;
    let mut polled = Instant::now();
    let mut cpu_end = None;

    while Instant::now() < deadline {
        let now = Instant::now();
        let dark = s.connected.is_some_and(|(t0, _)| (Duration::from_secs(10)..Duration::from_secs(10 + a.blackout)).contains(&now.saturating_duration_since(t0)));
        while let Some((to, data)) = up.pop(now) {
            if !dark {
                let _ = socket.send_to(&data, to);
            }
        }
        while let Some((from, data)) = down.pop(now) {
            if let Ok(contents) = data.as_slice().try_into() {
                let input = Input::Receive(now, Receive { proto: Protocol::Udp, source: from, destination: local, contents });
                if s.rtc.is_alive() {
                    if let Err(e) = s.rtc.handle_input(input) {
                        s.ended = Some(e.to_string());
                    }
                    timeout = s.drain(&mut up, now);
                }
            }
        }
        if s.rtc.is_alive() && timeout <= now {
            if let Err(e) = s.rtc.handle_input(Input::Timeout(now)) {
                s.ended = Some(e.to_string());
            }
            timeout = s.drain(&mut up, now);
        }

        let mut next_media = None;
        if let Some((t0, _)) = s.connected.filter(|_| s.rtc.is_alive()) {
            let video_due = t0 + Duration::from_nanos(video_ticks * 1_000_000_000 / 30);
            if now >= video_due {
                if s.keyframe_wanted {
                    // The real agent asks the helper for a key frame; a recording can only skip to its next one.
                    while !video.frames[cursor].is_key {
                        cursor = (cursor + 1) % video.frames.len();
                    }
                    s.keyframe_wanted = false;
                    jumps += 1;
                }
                let frame = &video.frames[cursor];
                if let Some(&(mid, _)) = s.tracks.iter().find(|t| t.1 == MediaKind::Video) {
                    if let Some(pt) = payload_type(&mut s.rtc, mid, Codec::H264) {
                        let data = media::annexb(&video.sps, &video.pps, frame);
                        sent.push((frame.id, epoch_ms()));
                        let time = MediaTime::new(video_ticks * 3000, Frequency::NINETY_KHZ);
                        if let Some(w) = s.rtc.writer(mid) {
                            w.write(pt, now, time, data)?;
                        }
                        timeout = s.drain(&mut up, now);
                    }
                }
                cursor = (cursor + 1) % video.frames.len();
                video_ticks += 1;
            }
            let audio_due = t0 + Duration::from_millis(audio_ticks * 20);
            if now >= audio_due {
                if let Some(&(mid, _)) = s.tracks.iter().find(|t| t.1 == MediaKind::Audio) {
                    if let Some(pt) = payload_type(&mut s.rtc, mid, Codec::Opus) {
                        let data = audio[audio_ticks as usize % audio.len()].clone();
                        let time = MediaTime::new(audio_ticks * 960, Frequency::FORTY_EIGHT_KHZ);
                        if let Some(w) = s.rtc.writer(mid) {
                            w.write(pt, now, time, data)?;
                        }
                        timeout = s.drain(&mut up, now);
                    }
                }
                audio_ticks += 1;
            }
            next_media = Some(video_due.min(audio_due));
        }

        if polled.elapsed() > Duration::from_millis(100) {
            polled = Instant::now();
            report = mail.lock().unwrap().report.take();
            if report.is_some() {
                cpu_end = Some((Instant::now(), cpu_seconds()));
                break;
            }
        }

        // Sleep until something is due, or a datagram arrives.
        let wake = [Some(timeout), up.due(), down.due(), next_media].into_iter().flatten().min().unwrap_or(now);
        let wait = wake.saturating_duration_since(Instant::now()).clamp(Duration::from_micros(500), Duration::from_millis(20));
        socket.set_read_timeout(Some(wait))?;
        if let Ok((n, from)) = socket.recv_from(&mut buf) {
            down.push(Instant::now(), from, &buf[..n]);
        }
    }

    let page = report.context("the page sent no report")?;
    // Glass to glass minus capture and encode: from handing a frame to WebRTC to Chrome's expected display time.
    let mut delays = Vec::new();
    for f in page["frames"].as_array().into_iter().flatten() {
        let (id, shown) = (f[0].as_u64().unwrap_or(u64::MAX) as u32, f[1].as_f64().unwrap_or(0.0));
        if let Some(t) = sent.iter().rev().find(|x| x.0 == id && x.1 <= shown) {
            delays.push(shown - t.1);
        }
    }
    let delay_numbers = percentiles(delays.clone());
    let numbers = |v: &Value| v.as_array().into_iter().flatten().filter_map(Value::as_f64).collect::<Vec<_>>();
    let cpu = s.connected.zip(cpu_end).map(|((t0, c0), (t1, c1))| (100.0 * (c1 - c0) / (t1 - t0).as_secs_f64() * 10.0).round() / 10.0);
    println!(
        "{}",
        json!({
            "case": a.case, "loss_pct": a.loss * 100.0, "delay_ms_each_way": a.delay.as_millis() as u64, "seconds": a.seconds, "jitter_target": jitter,
            "clip_mbit": (video_bytes as f64 * 8.0 * 30.0 / video.frames.len() as f64 / 1e5).round() / 10.0,
            "blackout_s": a.blackout,
            // Frames the page actually put on screen; decoded frames that arrive in a burst are never shown.
            "shown_pct": (1000.0 * delays.len() as f64 / sent.len().max(1) as f64).round() / 10.0,
            "delay_ms": delay_numbers,
            "frames_sent": sent.len(), "audio_sent": audio_ticks, "keyframe_requests": s.keyframe_requests, "jumps": jumps,
            "rtt_pointer_ms": percentiles(numbers(&page["rttPointer"])), "rtt_keys_ms": percentiles(numbers(&page["rttKeys"])),
            "pointer_sent": page["pointerSent"], "pointer_echoed": numbers(&page["rttPointer"]).len(), "keys_sent": page["keysSent"],
            "agent_got_pointer": s.pointer_messages, "agent_got_keys": s.key_messages,
            "sender_cpu_pct_one_core": cpu,
            "datagrams_up": up.seen, "dropped_up": up.dropped, "datagrams_down": down.seen, "dropped_down": down.dropped,
            "timings": page["timings"], "video": page["video"], "audio": page["audio"], "refused": page["refused"], "failed": page["failed"],
            "agent_ended": s.ended,
        })
    );
    Ok(())
}
