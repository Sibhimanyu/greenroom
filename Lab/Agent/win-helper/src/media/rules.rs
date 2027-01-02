//! The pure decisions of capture and talk-back, the same numbers as the Swift helper's `Rules/`
//! (`HelperMediaRules`, `HelperResumeRules`, `HelperTalkRules`, `HelperSoundRules`) and `StageEncoderRules`.

pub const AUDIO_RATE: u32 = 48_000;
/// 20 ms at 48 kHz.
pub const BLOCK_FRAMES: usize = 960;
pub const MIC_BITRATE: u32 = 32_000;
pub const SOUND_CHANNELS: usize = 2;
pub const SOUND_BITRATE: u32 = 96_000;
pub const KEYFRAME_SECONDS: u32 = 2;

/// The long edge no more than `max_dimension`, both edges even, never larger than the source. None or 0 keeps the
/// native size.
pub fn fit(width: u32, height: u32, max_dimension: Option<u32>) -> (u32, u32) {
    if width == 0 || height == 0 {
        return (2, 2);
    }
    let scale = match max_dimension {
        Some(m) if m > 0 => (m as f64 / width.max(height) as f64).min(1.0),
        _ => 1.0,
    };
    let even = |v: u32| (((v as f64 * scale).round() as u32) & !1).max(2);
    (even(width), even(height))
}

pub fn clamped_fps(fps: Option<u32>) -> u32 {
    fps.unwrap_or(30).clamp(1, 60)
}
/// A preview is slow and small whatever was asked.
pub fn preview_fps(fps: Option<u32>) -> u32 {
    fps.unwrap_or(3).clamp(1, 5)
}
pub fn preview_dimension(side: Option<u32>) -> u32 {
    side.unwrap_or(640).min(960)
}

/// (average, peak) bits per second by pixel count.
pub fn bitrates(width: u32, height: u32) -> (u32, u32) {
    let ratio = width as f64 * height as f64 / (1920.0 * 1080.0);
    let average = (3_500_000.0 * ratio).clamp(1_000_000.0, 12_000_000.0);
    (average as u32, (average * 6_000_000.0 / 3_500_000.0) as u32)
}

/// The average and peak for a rate asked for while running (0: the normal ones); never above normal.
pub fn asked(width: u32, height: u32, bps: u32) -> (u32, u32) {
    let (average, peak) = bitrates(width, height);
    if bps == 0 {
        return (average, peak);
    }
    let wanted = bps.clamp(100_000, average);
    (wanted, (f64::from(wanted) * 6_000_000.0 / 3_500_000.0) as u32)
}

/// A screen that stops changing sends nothing: re-encode the last picture after 1 s idle, or after 250 ms when a key
/// frame is waiting.
pub fn should_repeat(idle_seconds: f64, key_frame_waiting: bool) -> bool {
    idle_seconds > 1.0 || (key_frame_waiting && idle_seconds > 0.25)
}

/// Caps a source to `fps`. A frame that arrives a little early (timer jitter) still counts.
pub struct Pacer {
    interval: f64,
    next: f64,
}

impl Pacer {
    pub fn new(fps: u32) -> Pacer {
        Pacer { interval: 1.0 / fps.max(1) as f64, next: f64::MIN }
    }
    pub fn take(&mut self, now: f64) -> bool {
        if now < self.next - self.interval * 0.25 {
            return false;
        }
        self.next = if now - self.next > self.interval { now + self.interval } else { self.next + self.interval };
        true
    }
}

/// Starting a capture again after it stopped by itself (section 6.20).
pub const RESUME_DELAYS: [f64; 4] = [1.0, 2.0, 5.0, 10.0];
const RESUME_MAX_PER_WINDOW: usize = 6;
const RESUME_WINDOW: f64 = 60.0;
const RESUME_STABLE_SECONDS: f64 = 30.0;

#[derive(Debug, Default, Clone)]
pub struct ResumeState {
    step: usize,
    attempts: Vec<f64>,
    running_since: Option<f64>,
}

impl ResumeState {
    pub fn running(&mut self, now: f64) {
        self.running_since = Some(now);
    }

    /// Seconds to wait before the next attempt, which this counts.
    pub fn next_delay(&mut self, now: f64) -> f64 {
        if self.running_since.take().is_some_and(|since| now - since >= RESUME_STABLE_SECONDS) {
            self.step = 0;
        }
        let mut fire = now + RESUME_DELAYS[self.step.min(RESUME_DELAYS.len() - 1)];
        self.step += 1;
        self.attempts.retain(|&a| a > now - RESUME_WINDOW);
        if self.attempts.len() >= RESUME_MAX_PER_WINDOW {
            fire = fire.max(self.attempts[self.attempts.len() - RESUME_MAX_PER_WINDOW] + RESUME_WINDOW);
        }
        self.attempts.push(fire);
        fire - now
    }
}

/// How long the speaker stays open after `talk.off`, and how late a talk frame may still arrive.
pub const TALK_LINGER_SECONDS: f64 = 8.0;
pub const TALK_LATE_SECONDS: f64 = 0.5;
/// Voice waiting to be played past this is dropped.
pub const TALK_MAX_QUEUED_SECONDS: f64 = 3.0;
/// CR50, as on the Mac (`TalkRules`): past the target silence is left out, past `HIGH` voice is shortened by a fifth,
/// past `FAR` by a third.
pub const TALK_TARGET_SECONDS: f64 = 0.06;
pub const TALK_HIGH_SECONDS: f64 = 0.12;
pub const TALK_FAR_SECONDS: f64 = 0.6;
const TALK_SILENT_LEVEL: f32 = 0.01;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TalkPlay {
    All,
    Skip,
    /// Play it with this many samples taken out of its middle.
    Shorter(usize),
}

/// What to do with a block when `queued` samples already wait. With nothing waiting everything plays.
pub fn talk_plan(queued: usize, block: &[f32]) -> TalkPlay {
    let seconds = queued as f64 / 48_000.0;
    if seconds > TALK_MAX_QUEUED_SECONDS {
        return TalkPlay::Skip;
    }
    if seconds <= TALK_TARGET_SECONDS {
        return TalkPlay::All;
    }
    let level = (block.iter().map(|s| s * s).sum::<f32>() / block.len().max(1) as f32).sqrt();
    if level < TALK_SILENT_LEVEL {
        TalkPlay::Skip
    } else if seconds > TALK_FAR_SECONDS {
        TalkPlay::Shorter(block.len() / 3)
    } else if seconds > TALK_HIGH_SECONDS {
        TalkPlay::Shorter(block.len() / 5)
    } else {
        TalkPlay::All
    }
}

/// `block` without `remove` samples of its middle, cross-faded so nothing clicks.
pub fn shortened(block: &[f32], remove: usize) -> Vec<f32> {
    let fade = (block.len().saturating_sub(remove) / 2).min(240);
    if remove == 0 || fade == 0 {
        return block.to_vec();
    }
    let cut = (block.len() - remove - fade) / 2;
    let mut out = block[..cut].to_vec();
    out.extend((0..fade).map(|i| {
        let t = (i + 1) as f32 / (fade + 1) as f32;
        block[cut + i] * (1.0 - t) + block[cut + remove + i] * t
    }));
    out.extend(&block[cut + remove + fade..]);
    out
}
pub const TALK_SILENT_WORDS: &str = "The sound is muted or at zero, so the control room cannot be heard. Turn the volume up.";

/// The camera and microphone privacy switches (the registry's ConsentStore `Value`s): any "Deny" wins, nothing said
/// means allowed.
pub fn consent_allowed(values: &[Option<String>]) -> bool {
    !values.iter().flatten().any(|v| v.eq_ignore_ascii_case("deny"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_rate_asked_for_stays_at_or_under_the_normal_one() {
        assert_eq!(asked(1920, 1080, 0), bitrates(1920, 1080));
        assert_eq!(asked(1920, 1080, 9_000_000).0, 3_500_000);
        assert_eq!(asked(1920, 1080, 1_750_000), (1_750_000, 3_000_000));
    }

    #[test]
    fn sizes_are_even_and_never_grow() {
        assert_eq!(fit(2560, 1440, Some(1920)), (1920, 1080));
        assert_eq!(fit(1280, 800, Some(1920)), (1280, 800));
        assert_eq!(fit(1366, 768, None), (1366, 768));
        assert_eq!(fit(1001, 501, Some(0)), (1000, 500));
        assert_eq!(fit(0, 5, None), (2, 2));
    }

    #[test]
    fn fps_bitrate_and_repeat_rules() {
        assert_eq!((clamped_fps(None), clamped_fps(Some(0)), clamped_fps(Some(120))), (30, 1, 60));
        assert_eq!((preview_fps(None), preview_fps(Some(30))), (3, 5));
        assert_eq!((preview_dimension(None), preview_dimension(Some(4000))), (640, 960));
        assert_eq!(bitrates(1920, 1080), (3_500_000, 6_000_000));
        assert_eq!(bitrates(320, 200).0, 1_000_000);
        assert_eq!(bitrates(7680, 4320).0, 12_000_000);
        assert!(!should_repeat(0.9, false));
        assert!(should_repeat(1.1, false));
        assert!(should_repeat(0.3, true));
    }

    #[test]
    fn the_pacer_halves_a_sixty_hertz_source() {
        let mut p = Pacer::new(30);
        let taken = (0..60).filter(|i| p.take(*i as f64 / 60.0)).count();
        assert_eq!(taken, 30);
    }

    #[test]
    fn resume_waits_grow_are_capped_and_start_over_after_a_good_run() {
        let mut s = ResumeState::default();
        let mut now = 0.0;
        for expected in [1.0, 2.0, 5.0, 10.0, 10.0, 10.0] {
            let d = s.next_delay(now);
            assert_eq!(d, expected);
            now += d;
        }
        // The seventh within a minute waits for the window.
        assert!(s.next_delay(now) > 10.0);
        s.running(200.0);
        assert_eq!(s.next_delay(300.0), 1.0);
    }

    #[test]
    fn any_deny_wins() {
        let v = |s: &str| Some(s.to_string());
        assert!(consent_allowed(&[None, None]));
        assert!(consent_allowed(&[v("Allow"), None]));
        assert!(!consent_allowed(&[v("Allow"), v("Deny")]));
    }
}
