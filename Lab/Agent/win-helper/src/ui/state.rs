//! What is on the tester's screen: every `UiCmd` and the passage of time go in, a `Frame` to draw and the messages
//! for the service come out. The card logic follows `HelperController.swift`: a transient card (Identify, the
//! calibration's) shows over the pairing card, which comes back after it.

use serde_json::{json, Value};

use super::calibration::{self, DotState, GazeFrame, Run, Sequence};
use super::cards::{self, Card, PairingCard, PairingPhase, SetupCard};
use super::marks::MarkBoard;
use super::pointer::{PointerFrame, PointerTrail};
use super::{relay, UiCmd};

/// What the state needs to know about the moment.
#[derive(Debug, Clone, Copy, Default)]
pub struct Env {
    /// Monotonic seconds.
    pub now: f64,
    /// Unix seconds (the pairing card's expiry).
    pub unix: f64,
    /// The session clock at `now`, in agent microseconds. `None` without a session.
    pub agent_us: Option<i64>,
    /// Esc can be heard (the keyboard hook is in).
    pub can_skip: bool,
    /// Windows "Show animations" is off: fades only, no scale, no shake.
    pub reduce_motion: bool,
    /// The Windows privacy switches.
    pub camera_denied: bool,
    pub mic_denied: bool,
}

impl Env {
    #[cfg(any(test, not(windows)))]
    pub fn at(now: f64) -> Env {
        Env { now, ..Env::default() }
    }
}

#[derive(Debug, Clone)]
struct Shown {
    card: Card,
    since: f64,
    shook_at: f64,
}

/// A card as it should be drawn now.
#[derive(Debug, Clone, PartialEq)]
pub struct CardView {
    pub card: Card,
    pub alpha: f32,
    pub scale: f32,
    /// Sideways shake, in points.
    pub dx: f32,
    /// For the pairing countdown.
    pub seconds_left: i64,
}

#[derive(Debug, Clone, Default, PartialEq)]
pub struct Frame {
    /// Back to front.
    pub cards: Vec<CardView>,
    pub marks: MarkBoard,
    pub pointer: PointerFrame,
    /// The calibration's black dim, 0..1.
    pub dim: f32,
    pub dot: Option<DotState>,
    pub can_skip: bool,
}

impl Frame {
    pub fn is_empty(&self) -> bool {
        self.cards.is_empty() && self.marks.marks.is_empty() && self.pointer.is_empty() && self.dim <= 0.0 && self.dot.is_none()
    }
}

struct Gaze {
    run: Run,
    can_skip: bool,
    /// Turns this run's `now` into agent microseconds.
    agent_at_zero: i64,
}

#[derive(Default)]
pub struct UiState {
    board: MarkBoard,
    trail: PointerTrail,
    pairing: Option<PairingCard>,
    /// When an ended pairing card leaves (monotonic).
    pairing_ends: Option<f64>,
    transient: Option<(Card, Option<f64>)>,
    setup: Option<(SetupCard, f64)>,
    device: (String, bool),
    shown: Option<Shown>,
    leaving: Vec<(Card, f64)>,
    gaze: Option<Gaze>,
    dot: Option<DotState>,
    dot_can_skip: bool,
    /// The dim's target and when it last changed.
    dim_on: bool,
    dim_since: f64,
    /// The done card is up until then.
    done_until: Option<f64>,
}

fn agent_us(gaze: &Gaze, t: f64) -> i64 {
    gaze.agent_at_zero + (t * 1_000_000.0).round() as i64
}

#[derive(PartialEq, Clone, Copy)]
enum End {
    Completed,
    Skipped,
    Cut,
}

impl UiState {
    pub fn handle(&mut self, cmd: UiCmd, env: &Env) -> Vec<Value> {
        let mut out = Vec::new();
        match cmd {
            UiCmd::PairingShow { code, host_name, expires_at } => {
                if cards::seconds_left(expires_at, env.unix) > 0 {
                    self.pairing = Some(PairingCard::new(&code, &host_name, expires_at));
                    self.pairing_ends = None;
                }
            }
            UiCmd::PairingUpdate { state, tries_left } => self.update_pairing(&state, tries_left, env.now),
            UiCmd::PairingHide => {
                self.pairing = None;
                self.pairing_ends = None;
            }
            // A calibration is not interrupted.
            UiCmd::Identify { device_name, tester_label } => {
                if self.gaze.is_none() && self.done_until.is_none() {
                    let card = Card::identify(&device_name, tester_label.as_deref().unwrap_or(""));
                    self.transient = Some((card, Some(env.now + cards::IDENTIFY_SECONDS)));
                }
            }
            UiCmd::DeviceState { name, paired } => {
                self.device = (cards::clean(&name), paired);
                if let Some((setup, _)) = &mut self.setup {
                    setup.name = self.device.0.clone();
                    setup.paired = paired;
                }
            }
            UiCmd::SetupShow => {
                // Never over a test.
                if env.agent_us.is_none() {
                    let name = if self.device.0.is_empty() { "This PC".to_string() } else { self.device.0.clone() };
                    let card = SetupCard { name, paired: self.device.1, camera_denied: env.camera_denied, mic_denied: env.mic_denied };
                    self.setup = Some((card, env.now + cards::SETUP_SECONDS));
                }
            }
            UiCmd::Host(message) => self.host(&message, env, &mut out),
            // The tray icon is not drawn here (overlay.rs, tray.rs).
            UiCmd::Indicator(_) => {}
            UiCmd::Quit => {}
        }
        out.extend(self.tick(env));
        out
    }

    fn host(&mut self, message: &Value, env: &Env, out: &mut Vec<Value>) {
        let kind = message["type"].as_str().unwrap_or("");
        let point = || Some((message["x"].as_f64()?, message["y"].as_f64()?));
        match kind {
            "mark.begin" | "mark.points" | "mark.end" | "mark.erase" | "mark.clear" => {
                self.board.apply(message);
            }
            "pointer.move" => {
                if let Some((x, y)) = point() {
                    self.trail.move_to(x, y, env.now);
                }
            }
            "pointer.click" => {
                if let Some((x, y)) = point() {
                    self.trail.click(x, y, env.now);
                }
            }
            "pointer.hide" => self.trail.hide(),
            "gaze.calibrate" => self.start_gaze(message, env, out),
            _ => {}
        }
    }

    /// Needs a session (dot times are on the agent clock); without one the host gets an empty answer at once, so it
    /// never waits.
    fn start_gaze(&mut self, message: &Value, env: &Env, out: &mut Vec<Value>) {
        self.end_gaze(End::Cut, env, out);
        self.finish_done(env.now);
        let id = message["calibration_id"].as_str().unwrap_or("").to_string();
        let points: Vec<(f64, f64)> = message["points"]
            .as_array()
            .map(|list| list.iter().filter_map(|p| Some((p["x"].as_f64()?, p["y"].as_f64()?))).collect())
            .unwrap_or_default();
        let dwell = message["dwell_ms"].as_f64().unwrap_or(1500.0) as i64;
        match (env.agent_us, Sequence::new(&points, dwell)) {
            (Some(agent_now), Some(sequence)) => {
                let agent_at_zero = agent_now - (env.now * 1_000_000.0).round() as i64;
                self.gaze = Some(Gaze { run: Run::new(id, sequence, env.now), can_skip: env.can_skip, agent_at_zero });
                self.setup = None;
            }
            _ => out.push(relay(json!({"type":"gaze.calibrated","calibration_id":id,"dots":[],"completed":false}))),
        }
    }

    /// Finished: the dim stays for the done card, then lifts. Skipped (Esc): the host is told so, then the dim lifts.
    /// Cut (a new run, session stop): the same, quietly.
    fn end_gaze(&mut self, how: End, env: &Env, out: &mut Vec<Value>) {
        let Some(mut gaze) = self.gaze.take() else { return };
        if how != End::Completed {
            gaze.run.cut(env.now);
        }
        let dots: Vec<Value> = gaze
            .run
            .shown()
            .iter()
            .map(|d| json!({"x":d.x,"y":d.y,"start":agent_us(&gaze, d.start),"end":agent_us(&gaze, d.end)}))
            .collect();
        if how == End::Skipped {
            out.push(relay(json!({"type":"gaze.skipped","calibration_id":gaze.run.id})));
        }
        let completed = how == End::Completed && gaze.run.completed();
        out.push(relay(json!({"type":"gaze.calibrated","calibration_id":gaze.run.id,"dots":dots,"completed":completed})));
        self.dot = None;
        if how == End::Completed {
            self.transient = Some((Card::CalibrationDone, None));
            self.done_until = Some(env.now + calibration::DONE_CARD_MS as f64 / 1000.0);
        } else {
            self.transient = None;
            self.set_dim(false, env.now);
        }
    }

    fn finish_done(&mut self, now: f64) {
        if self.done_until.take().is_some() {
            self.transient = None;
            self.set_dim(false, now);
        }
    }

    pub fn escape(&mut self, env: &Env) -> Vec<Value> {
        let mut out = Vec::new();
        if self.gaze.as_ref().is_some_and(|g| g.can_skip) {
            self.end_gaze(End::Skipped, env, &mut out);
        }
        out.extend(self.tick(env));
        out
    }

    /// A session started or ended: marks, pointer and calibration go; the pairing card stays.
    pub fn session_changed(&mut self, env: &Env) -> Vec<Value> {
        let mut out = Vec::new();
        self.end_gaze(End::Cut, env, &mut out);
        self.finish_done(env.now);
        self.board = MarkBoard::default();
        self.trail = PointerTrail::default();
        if env.agent_us.is_some() {
            self.setup = None;
        }
        out.extend(self.tick(env));
        out
    }

    /// Whether a calibration wants to hear Esc.
    pub fn wants_escape(&self) -> bool {
        self.gaze.as_ref().is_some_and(|g| g.can_skip)
    }

    fn update_pairing(&mut self, state: &str, tries_left: Option<u32>, now: f64) {
        let Some(card) = &mut self.pairing else { return };
        if card.apply(state, tries_left) {
            if let Some(linger) = card.linger() {
                self.pairing_ends = Some(now + linger);
            }
        }
    }

    /// Moves timers, the calibration and the card on to `env.now`.
    pub fn tick(&mut self, env: &Env) -> Vec<Value> {
        let mut out = Vec::new();
        let now = env.now;

        if let Some(card) = &self.pairing {
            if card.phase == PairingPhase::Waiting && cards::seconds_left(card.expires_at, env.unix) == 0 {
                self.update_pairing("closed", None, now);
            }
        }
        if self.pairing_ends.is_some_and(|t| now >= t) {
            self.pairing = None;
            self.pairing_ends = None;
        }
        if self.transient.as_ref().and_then(|t| t.1).is_some_and(|t| now >= t) {
            self.transient = None;
        }
        if self.setup.as_ref().is_some_and(|s| now >= s.1) {
            self.setup = None;
        }
        if self.done_until.is_some_and(|t| now >= t) {
            self.finish_done(now);
        }

        if let Some(gaze) = &mut self.gaze {
            let can_skip = gaze.can_skip;
            match gaze.run.advance(now) {
                GazeFrame::Intro { seconds_left } => {
                    self.transient = Some((Card::CalibrationIntro { seconds_left, can_skip }, None));
                }
                GazeFrame::Dot(dot) => {
                    if matches!(self.transient, Some((Card::CalibrationIntro { .. }, _))) {
                        self.transient = None;
                    }
                    self.dot = Some(dot);
                    self.dot_can_skip = can_skip;
                    self.set_dim(true, now);
                }
                GazeFrame::Over => self.end_gaze(End::Completed, env, &mut out),
            }
        }

        self.refresh_card(env);
        out
    }

    fn set_dim(&mut self, on: bool, now: f64) {
        if self.dim_on != on {
            self.dim_on = on;
            self.dim_since = now;
        }
    }

    fn dim(&self, now: f64) -> f32 {
        let t = ((now - self.dim_since) * 1000.0 / calibration::DIM_MS as f64).clamp(0.0, 1.0) as f32;
        calibration::DIM_ALPHA * if self.dim_on { t } else if self.dim_since > 0.0 { 1.0 - t } else { 0.0 }
    }

    fn refresh_card(&mut self, env: &Env) {
        let now = env.now;
        let wanted = self
            .transient
            .as_ref()
            .map(|t| t.0.clone())
            .or_else(|| self.pairing.clone().map(Card::Pairing))
            .or_else(|| self.setup.as_ref().map(|s| Card::Setup(s.0.clone())));
        self.leaving.retain(|(_, since)| now - since < cards::LEAVE_SECONDS);
        match (self.shown.take(), wanted) {
            (None, None) => {}
            (Some(old), None) => self.leaving.push((old.card, now)),
            (Some(mut old), Some(card)) if old.card.same_kind(&card) => {
                if let (Card::Pairing(a), Card::Pairing(b)) = (&old.card, &card) {
                    if a.shakes != b.shakes {
                        old.shook_at = now;
                    }
                }
                old.card = card;
                self.shown = Some(old);
            }
            (old, Some(card)) => {
                if let Some(old) = old {
                    self.leaving.push((old.card, now));
                }
                self.shown = Some(Shown { card, since: now, shook_at: -10.0 });
            }
        }
    }

    pub fn frame(&self, env: &Env) -> Frame {
        let now = env.now;
        let seconds = |card: &Card| match card {
            Card::Pairing(p) => cards::seconds_left(p.expires_at, env.unix),
            _ => 0,
        };
        let mut views: Vec<CardView> = self
            .leaving
            .iter()
            .filter_map(|(card, since)| {
                let alpha = 1.0 - ((now - since) / cards::LEAVE_SECONDS).clamp(0.0, 1.0) as f32;
                (alpha > 0.0).then(|| CardView { card: card.clone(), alpha, scale: 1.0, dx: 0.0, seconds_left: seconds(card) })
            })
            .collect();
        if let Some(s) = &self.shown {
            let t = ((now - s.since) / cards::ENTER_SECONDS).clamp(0.0, 1.0) as f32;
            let eased = 1.0 - (1.0 - t) * (1.0 - t);
            let scale = if env.reduce_motion { 1.0 } else { cards::ENTER_SCALE + (1.0 - cards::ENTER_SCALE) * eased };
            let dx = if env.reduce_motion { 0.0 } else { cards::shake_offset(now - s.shook_at) };
            views.push(CardView { card: s.card.clone(), alpha: eased, scale, dx, seconds_left: seconds(&s.card) });
        }
        Frame {
            cards: views,
            marks: self.board.clone(),
            pointer: self.trail.frame(now),
            dim: self.dim(now),
            dot: self.dot,
            can_skip: self.dot_can_skip,
        }
    }

    /// How soon to tick again, in seconds. `None`: nothing changes until the next command.
    pub fn next_tick(&self, env: &Env) -> Option<f64> {
        let now = env.now;
        let animating = self.gaze.is_some()
            || self.trail.is_visible(now)
            || !self.leaving.is_empty()
            || self.shown.as_ref().is_some_and(|s| now - s.since < cards::ENTER_SECONDS || now - s.shook_at < cards::SHAKE_SECONDS)
            || (self.dim_since > 0.0 && now - self.dim_since < calibration::DIM_MS as f64 / 1000.0);
        if animating {
            Some(1.0 / 30.0)
        } else if self.shown.is_some() || self.done_until.is_some() || !self.board.marks.is_empty() || self.dim_on {
            // Countdowns, lingers and noticing a session that ended.
            Some(0.2)
        } else {
            None
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn env(now: f64) -> Env {
        Env { now, unix: 1000.0 + now, agent_us: Some(48_000_000 + (now * 1e6) as i64), can_skip: true, ..Env::default() }
    }

    fn top(state: &UiState, env: &Env) -> Option<Card> {
        state.frame(env).cards.last().map(|c| c.card.clone())
    }

    fn pairing(state: &mut UiState, now: f64) {
        state.handle(UiCmd::PairingShow { code: "123456".into(), host_name: "Room".into(), expires_at: 1300 }, &env(now));
    }

    #[test]
    fn identify_shows_over_pairing_and_gives_it_back() {
        let mut s = UiState::default();
        pairing(&mut s, 1.0);
        s.handle(UiCmd::Identify { device_name: "Lab-04".into(), tester_label: Some("Tester 2".into()) }, &env(2.0));
        assert!(matches!(top(&s, &env(2.5)), Some(Card::Identify { .. })));
        s.tick(&env(5.1));
        assert!(matches!(top(&s, &env(5.5)), Some(Card::Pairing(_))));
    }

    #[test]
    fn paired_lingers_then_the_card_fades_away() {
        let mut s = UiState::default();
        pairing(&mut s, 1.0);
        s.handle(UiCmd::PairingUpdate { state: "paired".into(), tries_left: None }, &env(2.0));
        s.tick(&env(3.4));
        assert!(matches!(top(&s, &env(3.4)), Some(Card::Pairing(p)) if p.phase == PairingPhase::Paired));
        s.tick(&env(3.5));
        assert!(!s.frame(&env(3.55)).cards.is_empty());
        s.tick(&env(3.7));
        assert!(s.frame(&env(3.7)).is_empty());
        assert_eq!(s.next_tick(&env(3.7)), None);
    }

    #[test]
    fn a_pairing_card_closes_at_expiry_and_an_expired_one_never_shows() {
        let mut s = UiState::default();
        pairing(&mut s, 1.0);
        s.tick(&env(301.0));
        assert!(matches!(top(&s, &env(301.0)), Some(Card::Pairing(p)) if p.phase == PairingPhase::Closed));
        s.tick(&env(303.1));
        s.tick(&env(303.4));
        assert!(s.frame(&env(303.4)).is_empty());

        let mut s = UiState::default();
        pairing(&mut s, 400.0);
        assert!(s.frame(&env(400.0)).is_empty());
    }

    #[test]
    fn the_set_up_card_never_covers_a_test_and_leaves_by_itself() {
        let mut s = UiState::default();
        s.handle(UiCmd::DeviceState { name: "Lab-04".into(), paired: false }, &env(1.0));
        s.handle(UiCmd::SetupShow, &env(1.0));
        assert!(top(&s, &env(1.5)).is_none());
        let idle = Env { agent_us: None, mic_denied: true, ..env(2.0) };
        s.handle(UiCmd::SetupShow, &idle);
        assert!(matches!(top(&s, &idle), Some(Card::Setup(c)) if c.name == "Lab-04" && c.mic_denied));
        s.tick(&Env { agent_us: None, ..env(12.1) });
        s.tick(&Env { agent_us: None, ..env(12.4) });
        assert!(s.frame(&env(12.4)).is_empty());
    }

    fn calibrate() -> UiCmd {
        UiCmd::Host(json!({"type":"gaze.calibrate","calibration_id":"g1","points":[{"x":0.1,"y":0.1},{"x":0.5,"y":0.5}],"dwell_ms":1000}))
    }

    #[test]
    fn a_calibration_runs_and_answers_on_the_agent_clock() {
        let mut s = UiState::default();
        assert!(s.handle(calibrate(), &env(10.0)).is_empty());
        assert!(matches!(top(&s, &env(10.5)), Some(Card::CalibrationIntro { seconds_left: 3, .. })));
        s.tick(&env(13.6));
        assert!(s.frame(&env(14.0)).dot.is_some());
        assert_eq!(s.frame(&env(14.0)).dim, calibration::DIM_ALPHA);
        s.tick(&env(14.6));
        let out = s.tick(&env(15.6));
        let m = &out[0]["message"];
        assert_eq!(out[0]["type"], "relay");
        assert_eq!(m["completed"], true);
        assert_eq!(m["dots"][0]["start"], 61_600_000i64);
        assert_eq!(m["dots"][1]["end"], 63_600_000i64);
        assert!(matches!(top(&s, &env(15.7)), Some(Card::CalibrationDone)));
        s.tick(&env(16.9));
        s.tick(&env(17.2));
        assert!(s.frame(&env(17.2)).is_empty());
    }

    #[test]
    fn esc_skips_and_no_session_answers_at_once() {
        let mut s = UiState::default();
        s.handle(calibrate(), &env(10.0));
        s.tick(&env(13.6));
        let out = s.escape(&env(14.0));
        assert_eq!(out[0]["message"]["type"], "gaze.skipped");
        assert_eq!(out[1]["message"]["completed"], false);
        assert_eq!(out[1]["message"]["dots"].as_array().unwrap().len(), 1);

        let out = s.handle(calibrate(), &Env { agent_us: None, ..env(20.0) });
        assert_eq!(out[0]["message"]["dots"], json!([]));
    }

    #[test]
    fn a_session_ending_clears_marks_and_pointer() {
        let mut s = UiState::default();
        s.handle(UiCmd::Host(json!({"type":"mark.begin","id":"m","tool":"pen","color":"#FF0000","points":[{"x":0,"y":0}]})), &env(1.0));
        s.handle(UiCmd::Host(json!({"type":"pointer.move","x":0.5,"y":0.5})), &env(1.0));
        assert!(!s.frame(&env(1.0)).is_empty());
        s.session_changed(&Env { agent_us: None, ..env(1.1) });
        assert!(s.frame(&env(1.1)).is_empty());
    }
}
