//! The tester-screen cards: pairing, Identify, set-up and the calibration's intro and done cards. The words, the
//! metrics and the state changes of `HelperPairingCardRules.swift` / `HelperCardRules.swift`, pure; render.rs
//! draws them.

pub const RADIUS: f32 = 14.0;
pub const PADDING: f32 = 32.0;
pub const MAX_WIDTH: f32 = 420.0;
pub const DISPLAY_MARGIN: f32 = 24.0;
pub const BRAND_NAME: &str = "Greenroom Lab";

pub const ENTER_SECONDS: f64 = 0.2;
pub const ENTER_SCALE: f32 = 0.98;
pub const LEAVE_SECONDS: f64 = 0.15;
pub const SHAKE_SECONDS: f64 = 0.36;
pub const SHAKE_OFFSETS: [f32; 7] = [0.0, -10.0, 10.0, -6.0, 6.0, -3.0, 0.0];

/// DESIGN.md tokens as the Swift helper writes them: `--accent-lime` (a fill, never text), `--brand-deep`,
/// `--net-text` on dark, and white text on dark.
pub mod palette {
    pub const LIME: u32 = 0x78C000;
    pub const DEEP: u32 = 0x00401C;
    pub const AMBER: u32 = 0xF0B24A;
    pub const WHITE: u32 = 0xFFFFFF;
    /// The card itself: the Mac's dark glass plus its wash, without the blur Windows' layered window does not give.
    pub const CARD: u32 = 0x1F2126;
    pub const CARD_ALPHA: f32 = 0.95;
    pub const SECONDARY_ALPHA: f32 = 0.8;
    pub const RING_TRACK_ALPHA: f32 = 0.18;
}

pub const PAIRING_TITLE: &str = "Your observer wants to pair";
pub const PAIRED_NOTE: &str = "You\u{2019}re all set.";
pub const CLOSED_LINE: &str = "Pairing closed";
pub const CLOSED_NOTE: &str = "Your observer can start again.";
pub const HINT: &str = "Not expecting this? Do nothing.";
pub const PAIRED_LINGER: f64 = 1.5;
pub const CLOSED_LINGER: f64 = 2.0;
pub const WINDOW_SECONDS: i64 = 300;

pub const IDENTIFY_SECONDS: f64 = 3.0;
pub const IDENTIFY_NOTE: &str = "Your observer is finding this PC.";

/// The set-up card stays this long: it is click-through, so it has no close button.
pub const SETUP_SECONDS: f64 = 10.0;
pub const SETUP_PAIRED: &str = "Paired. You\u{2019}re ready for a test.";
pub const SETUP_NOT_PAIRED: &str = "Not paired yet. Ask your observer to pair with this PC.";

/// Control characters out, trimmed, at most 60 characters.
pub fn clean(raw: &str) -> String {
    let kept: String = raw.chars().filter(|c| !c.is_control()).collect();
    kept.trim().chars().take(60).collect()
}

pub fn instruction(host_name: &str) -> String {
    let name = clean(host_name);
    if name.is_empty() {
        "Tell them this code.".into()
    } else {
        format!("Tell them this code to pair with {name}.")
    }
}

pub fn paired_line(host_name: &str) -> String {
    let name = clean(host_name);
    if name.is_empty() {
        "Paired".into()
    } else {
        format!("Paired with {name}")
    }
}

pub fn wrong_code_line(tries_left: u32) -> String {
    format!("That didn't match. Read it again. {tries_left} {} left.", if tries_left == 1 { "try" } else { "tries" })
}

/// Six digits show as two groups of three; anything else as it is.
pub fn code_groups(code: &str) -> (&str, Option<&str>) {
    if code.len() == 6 && code.bytes().all(|b| b.is_ascii_digit()) {
        (&code[..3], Some(&code[3..]))
    } else {
        (code, None)
    }
}

pub fn seconds_left(expires_at: i64, unix_now: f64) -> i64 {
    ((expires_at as f64 - unix_now).ceil() as i64).max(0)
}

pub fn countdown(seconds: i64) -> String {
    let s = seconds.max(0);
    format!("{}:{:02}", s / 60, s % 60)
}

pub fn ring_fraction(seconds: i64) -> f32 {
    (seconds as f32 / WINDOW_SECONDS as f32).clamp(0.0, 1.0)
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum PairingPhase {
    Waiting,
    Paired,
    Closed,
}

#[derive(Debug, Clone, PartialEq)]
pub struct PairingCard {
    pub code: String,
    pub host_name: String,
    /// Unix seconds.
    pub expires_at: i64,
    pub phase: PairingPhase,
    pub tries_left: Option<u32>,
    /// Counts wrong codes; the card shakes once each time it goes up.
    pub shakes: u32,
}

impl PairingCard {
    pub fn new(code: &str, host_name: &str, expires_at: i64) -> PairingCard {
        PairingCard { code: code.into(), host_name: clean(host_name), expires_at, phase: PairingPhase::Waiting, tries_left: None, shakes: 0 }
    }

    /// `pairing.update`. A card that already ended ignores it; a wrong code with no tries left is the window closing.
    pub fn apply(&mut self, state: &str, tries_left: Option<u32>) -> bool {
        if self.phase != PairingPhase::Waiting {
            return false;
        }
        match state {
            "paired" => self.phase = PairingPhase::Paired,
            "closed" => self.phase = PairingPhase::Closed,
            "wrong_code" => match tries_left {
                Some(n) if n > 0 => {
                    self.tries_left = Some(n);
                    self.shakes += 1;
                    return true;
                }
                _ => self.phase = PairingPhase::Closed,
            },
            _ => return false,
        }
        self.tries_left = None;
        true
    }

    pub fn linger(&self) -> Option<f64> {
        match self.phase {
            PairingPhase::Waiting => None,
            PairingPhase::Paired => Some(PAIRED_LINGER),
            PairingPhase::Closed => Some(CLOSED_LINGER),
        }
    }
}

#[derive(Debug, Clone, Default, PartialEq)]
pub struct SetupCard {
    pub name: String,
    pub paired: bool,
    pub camera_denied: bool,
    pub mic_denied: bool,
}

impl SetupCard {
    /// The one step left, only when Windows says no to the camera or the microphone.
    pub fn privacy_step(&self) -> Option<&'static str> {
        match (self.camera_denied, self.mic_denied) {
            (true, true) => Some("Allow camera and microphone in\nSettings \u{203A} Privacy & security."),
            (true, false) => Some("Allow the camera in\nSettings \u{203A} Privacy & security."),
            (false, true) => Some("Allow the microphone in\nSettings \u{203A} Privacy & security."),
            (false, false) => None,
        }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub enum Card {
    Pairing(PairingCard),
    Identify { device_name: String, tester_label: String },
    Setup(SetupCard),
    CalibrationIntro { seconds_left: u32, can_skip: bool },
    CalibrationDone,
}

impl Card {
    /// Cards of the same kind update in place; another kind crossfades.
    pub fn same_kind(&self, other: &Card) -> bool {
        std::mem::discriminant(self) == std::mem::discriminant(other)
    }

    pub fn identify(device_name: &str, tester_label: &str) -> Card {
        let name = clean(device_name);
        Card::Identify { device_name: if name.is_empty() { "This device".into() } else { name }, tester_label: clean(tester_label) }
    }
}

/// The shake's offset `t` seconds after it began, in points.
pub fn shake_offset(t: f64) -> f32 {
    if !(0.0..SHAKE_SECONDS).contains(&t) {
        return 0.0;
    }
    let p = (t / SHAKE_SECONDS) as f32 * (SHAKE_OFFSETS.len() - 1) as f32;
    let i = (p as usize).min(SHAKE_OFFSETS.len() - 2);
    SHAKE_OFFSETS[i] + (SHAKE_OFFSETS[i + 1] - SHAKE_OFFSETS[i]) * (p - i as f32)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn words_and_code() {
        assert_eq!(code_groups("123456"), ("123", Some("456")));
        assert_eq!(code_groups("12a456"), ("12a456", None));
        assert_eq!(instruction(" Control room A\n"), "Tell them this code to pair with Control room A.");
        assert_eq!(instruction(""), "Tell them this code.");
        assert_eq!(wrong_code_line(1), "That didn't match. Read it again. 1 try left.");
        assert_eq!(countdown(292), "4:52");
        assert_eq!(seconds_left(100, 99.2), 1);
        assert_eq!(seconds_left(100, 101.0), 0);
        assert_eq!(clean(&"x".repeat(80)).len(), 60);
    }

    #[test]
    fn a_pairing_card_goes_wrong_then_ends_once() {
        let mut c = PairingCard::new("123456", "A", 1000);
        assert!(c.apply("wrong_code", Some(2)));
        assert_eq!((c.tries_left, c.shakes, c.linger()), (Some(2), 1, None));
        assert!(c.apply("paired", None));
        assert_eq!(c.linger(), Some(1.5));
        assert!(!c.apply("closed", None));

        let mut c = PairingCard::new("123456", "A", 1000);
        assert!(c.apply("wrong_code", Some(0)));
        assert_eq!((c.phase, c.linger()), (PairingPhase::Closed, Some(2.0)));
    }

    #[test]
    fn the_set_up_card_names_only_what_is_denied() {
        let mut s = SetupCard::default();
        assert_eq!(s.privacy_step(), None);
        s.mic_denied = true;
        assert!(s.privacy_step().unwrap().contains("microphone"));
        assert!(!s.privacy_step().unwrap().contains("camera"));
    }

    #[test]
    fn the_shake_starts_and_ends_at_rest() {
        assert_eq!(shake_offset(0.0), 0.0);
        assert!(shake_offset(0.06) < -9.9);
        assert_eq!(shake_offset(1.0), 0.0);
    }
}
