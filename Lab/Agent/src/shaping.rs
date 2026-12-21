//! Network shaping on the tester's Wi-Fi interface: profiles, the pf + dummynet rule text for them
//! (pure functions), the commands that load and clear it, and the safety rules for when to clear.
//!
//! Nothing here runs a command by itself. `Shaper` hands `Command`s to a `CommandRunner`; the real
//! runner (`SystemRunner`) is used only by the installed service, `DryRunner` prints, and tests use
//! `RecordingRunner`. Tests never execute `pfctl` or `dnctl`.
//!
//! macOS mechanics (untested without root): `dnctl` defines dummynet pipes (rate, delay, loss);
//! `pfctl -a <anchor> -f -` loads rules into an anchor that send Wi-Fi traffic through them; the
//! anchor sits under `com.apple/` because Apple's stock `/etc/pf.conf` already evaluates
//! `com.apple/*`, so the system ruleset is never edited. dummynet has no jitter, so jitter is made
//! with two pipes (delay minus and plus the jitter) that a 50 % `probability` rule splits traffic
//! between.

use std::io::Write;
use std::process::{Command as Process, Stdio};

use anyhow::{anyhow, Result};
use serde::{Deserialize, Serialize};

pub const ANCHOR: &str = "com.apple/250.GreenroomLab";
/// dummynet pipe numbers this agent owns (it deletes only these, never `flush`).
pub const PIPE_DOWN: u32 = 7701;
pub const PIPE_UP: u32 = 7702;
pub const PIPE_DOWN_HI: u32 = 7703;
pub const PIPE_UP_HI: u32 = 7704;
pub const ALL_PIPES: [u32; 4] = [PIPE_DOWN, PIPE_UP, PIPE_DOWN_HI, PIPE_UP_HI];
/// The host link may be silent this long before shaping is cleared.
pub const LINK_LOSS_LIMIT_MS: u64 = 10_000;

#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq)]
pub enum Preset {
    #[serde(rename = "good_wifi")]
    GoodWifi,
    #[serde(rename = "slow_3g")]
    Slow3g,
    #[serde(rename = "patchy_wifi")]
    PatchyWifi,
    #[serde(rename = "offline")]
    Offline,
}

impl Preset {
    pub fn profile(self) -> Profile {
        let (name, down, up, delay, jitter, loss) = match self {
            Preset::GoodWifi => ("Good Wi-Fi", 30_000, 15_000, 10, 2, 0.0),
            Preset::Slow3g => ("Slow 3G", 400, 400, 400, 50, 0.5),
            Preset::PatchyWifi => ("Patchy Wi-Fi", 5_000, 2_000, 80, 60, 8.0),
            Preset::Offline => ("Offline", 0, 0, 0, 0, 100.0),
        };
        Profile { name: name.into(), down_kbps: down, up_kbps: up, delay_ms: delay, jitter_ms: jitter, loss_pct: loss }
    }
}

/// A resolved profile. Delay and jitter are added in EACH direction (a 400 ms profile adds about
/// 800 ms to a round trip). Rate 0 means unlimited; Offline is 100 % loss.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq)]
pub struct Profile {
    pub name: String,
    pub down_kbps: u32,
    pub up_kbps: u32,
    pub delay_ms: u32,
    pub jitter_ms: u32,
    pub loss_pct: f64,
}

/// What the host sends: a preset, a custom set of values, or a preset with some values overridden.
#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Default)]
pub struct ProfileSpec {
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub preset: Option<Preset>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub name: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub down_kbps: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub up_kbps: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub delay_ms: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub jitter_ms: Option<u32>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub loss_pct: Option<f64>,
}

impl ProfileSpec {
    pub fn preset(p: Preset) -> ProfileSpec {
        ProfileSpec { preset: Some(p), ..Default::default() }
    }

    pub fn resolve(&self) -> Result<Profile, String> {
        let mut p = match self.preset {
            Some(preset) => preset.profile(),
            None => Profile { name: "Custom".into(), down_kbps: 0, up_kbps: 0, delay_ms: 0, jitter_ms: 0, loss_pct: 0.0 },
        };
        if let Some(n) = &self.name {
            p.name = n.chars().take(40).collect();
        } else if self.preset.is_some() && self.has_overrides() {
            p.name = format!("{} (custom)", p.name);
        }
        if let Some(v) = self.down_kbps { p.down_kbps = v }
        if let Some(v) = self.up_kbps { p.up_kbps = v }
        if let Some(v) = self.delay_ms { p.delay_ms = v }
        if let Some(v) = self.jitter_ms { p.jitter_ms = v }
        if let Some(v) = self.loss_pct { p.loss_pct = v }
        p.validate()?;
        Ok(p)
    }

    fn has_overrides(&self) -> bool {
        self.down_kbps.is_some() || self.up_kbps.is_some() || self.delay_ms.is_some() || self.jitter_ms.is_some() || self.loss_pct.is_some()
    }
}

impl Profile {
    pub fn validate(&self) -> Result<(), String> {
        for (what, kbps) in [("down_kbps", self.down_kbps), ("up_kbps", self.up_kbps)] {
            if kbps != 0 && !(8..=1_000_000).contains(&kbps) {
                return Err(format!("{what} must be 0 (unlimited) or 8 to 1000000"));
            }
        }
        if self.delay_ms > 10_000 { return Err("delay_ms must be at most 10000".into()) }
        if self.jitter_ms > 5_000 { return Err("jitter_ms must be at most 5000".into()) }
        if !(0.0..=100.0).contains(&self.loss_pct) || self.loss_pct.is_nan() { return Err("loss_pct must be 0 to 100".into()) }
        Ok(())
    }
}

/// An interface name that is safe to put in rule text (`en0`, `en12`, `bridge100`).
pub fn is_interface_name(s: &str) -> bool {
    let digits = s.trim_start_matches(|c: char| c.is_ascii_lowercase());
    let letters = s.len() - digits.len();
    (1..=8).contains(&letters) && (1..=3).contains(&digits.len()) && digits.chars().all(|c| c.is_ascii_digit())
}

/// One command to run, with optional standard input.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Command {
    pub program: String,
    pub args: Vec<String>,
    pub stdin: Option<String>,
    /// A failure of this step does not stop the plan (deleting a pipe that is not there).
    pub ignore_failure: bool,
}

impl Command {
    pub fn new(program: &str, args: &[&str]) -> Command {
        Command { program: program.into(), args: args.iter().map(|s| s.to_string()).collect(), stdin: None, ignore_failure: false }
    }
    pub fn with_stdin(mut self, s: String) -> Command {
        self.stdin = Some(s);
        self
    }
    pub fn tolerant(mut self) -> Command {
        self.ignore_failure = true;
        self
    }
    pub fn display(&self) -> String {
        let mut s = format!("{} {}", self.program, self.args.join(" "));
        if let Some(i) = &self.stdin {
            s.push_str("\n  <<'RULES'\n");
            for line in i.lines() {
                s.push_str("  ");
                s.push_str(line);
                s.push('\n');
            }
            s.push_str("  RULES");
        }
        s.trim_end().to_string()
    }
}

fn plr(loss_pct: f64) -> String {
    let v = loss_pct / 100.0;
    let s = format!("{v:.4}");
    s.trim_end_matches('0').trim_end_matches('.').to_string()
}

fn pipe_config(pipe: u32, kbps: u32, delay_ms: u32, loss_pct: f64, share: u32) -> Command {
    let mut args = vec!["pipe".to_string(), pipe.to_string(), "config".to_string()];
    if kbps > 0 {
        args.push("bw".into());
        args.push(format!("{}Kbit/s", (kbps / share).max(1)));
    }
    args.push("delay".into());
    args.push(delay_ms.to_string());
    args.push("plr".into());
    args.push(if loss_pct >= 100.0 { "1".to_string() } else { plr(loss_pct) });
    Command { program: "dnctl".into(), args, stdin: None, ignore_failure: false }
}

/// The pf rules for a profile on `interface`, one pair per direction (two pairs with a 50 % split when there is jitter).
pub fn rule_text(profile: &Profile, interface: &str) -> Result<String> {
    if !is_interface_name(interface) {
        return Err(anyhow!("not a usable interface name: {interface:?}"));
    }
    profile.validate().map_err(|e| anyhow!(e))?;
    let mut out = format!("# Greenroom Lab shaping: {} on {}\n", profile.name.replace(['\n', '\r'], " "), interface);
    let jitter = profile.jitter_ms > 0;
    for (dir, lo, hi) in [("in", PIPE_DOWN, PIPE_DOWN_HI), ("out", PIPE_UP, PIPE_UP_HI)] {
        if jitter {
            out.push_str(&format!("dummynet {dir} quick on {interface} all probability 50% pipe {lo}\n"));
            out.push_str(&format!("dummynet {dir} quick on {interface} all pipe {hi}\n"));
        } else {
            out.push_str(&format!("dummynet {dir} quick on {interface} all pipe {lo}\n"));
        }
    }
    Ok(out)
}

/// The commands that put a profile in force: define the pipes, load the anchor, make sure pf is on.
pub fn apply_plan(profile: &Profile, interface: &str) -> Result<Vec<Command>> {
    let rules = rule_text(profile, interface)?;
    let jitter = profile.jitter_ms > 0;
    let share = if jitter { 2 } else { 1 };
    let (lo, hi) = (profile.delay_ms.saturating_sub(profile.jitter_ms), profile.delay_ms + profile.jitter_ms);
    let mut cmds = vec![
        pipe_config(PIPE_DOWN, profile.down_kbps, if jitter { lo } else { profile.delay_ms }, profile.loss_pct, share),
        pipe_config(PIPE_UP, profile.up_kbps, if jitter { lo } else { profile.delay_ms }, profile.loss_pct, share),
    ];
    if jitter {
        cmds.push(pipe_config(PIPE_DOWN_HI, profile.down_kbps, hi, profile.loss_pct, share));
        cmds.push(pipe_config(PIPE_UP_HI, profile.up_kbps, hi, profile.loss_pct, share));
    }
    cmds.push(Command::new("pfctl", &["-a", ANCHOR, "-f", "-"]).with_stdin(rules));
    cmds.push(Command::new("pfctl", &["-E"]));
    Ok(cmds)
}

/// The commands that remove everything this agent put in: the anchor's rules, its pipes, and its hold on pf.
pub fn clear_plan(pf_token: Option<&str>) -> Vec<Command> {
    let mut cmds = vec![Command::new("pfctl", &["-a", ANCHOR, "-F", "all"]).tolerant()];
    for p in ALL_PIPES {
        cmds.push(Command::new("dnctl", &["pipe", "delete", &p.to_string()]).tolerant());
    }
    if let Some(t) = pf_token {
        cmds.push(Command::new("pfctl", &["-X", t]).tolerant());
    }
    cmds
}

/// `pfctl -E` prints `Token : 12345` on stderr (older versions, stdout); returns the number.
pub fn parse_pf_token(output: &str) -> Option<String> {
    output
        .lines()
        .find_map(|l| l.trim().strip_prefix("Token :").map(|t| t.trim().to_string()))
        .filter(|t| !t.is_empty() && t.chars().all(|c| c.is_ascii_digit()))
}

// ---- running commands ----

#[derive(Debug, Default, Clone)]
pub struct CommandOutput {
    pub success: bool,
    pub output: String,
}

pub trait CommandRunner: Send {
    fn run(&mut self, cmd: &Command) -> Result<CommandOutput>;
    fn is_dry_run(&self) -> bool {
        false
    }
}

/// Prints each command instead of running it.
pub struct DryRunner<W: Write + Send> {
    pub out: W,
}

impl<W: Write + Send> CommandRunner for DryRunner<W> {
    fn run(&mut self, cmd: &Command) -> Result<CommandOutput> {
        writeln!(self.out, "[dry-run] {}", cmd.display())?;
        Ok(CommandOutput { success: true, output: String::new() })
    }
    fn is_dry_run(&self) -> bool {
        true
    }
}

/// Remembers what it was asked to run and runs nothing. For tests.
#[derive(Default)]
pub struct RecordingRunner {
    pub log: std::sync::Arc<std::sync::Mutex<Vec<Command>>>,
}

impl CommandRunner for RecordingRunner {
    fn run(&mut self, cmd: &Command) -> Result<CommandOutput> {
        self.log.lock().unwrap().push(cmd.clone());
        Ok(CommandOutput { success: true, output: String::new() })
    }
    fn is_dry_run(&self) -> bool {
        true
    }
}

/// Runs the commands for real. Only the installed service builds this.
pub struct SystemRunner;

impl CommandRunner for SystemRunner {
    fn run(&mut self, cmd: &Command) -> Result<CommandOutput> {
        let mut p = Process::new(&cmd.program);
        p.args(&cmd.args).stdout(Stdio::piped()).stderr(Stdio::piped());
        if cmd.stdin.is_some() {
            p.stdin(Stdio::piped());
        }
        let mut child = p.spawn()?;
        if let (Some(input), Some(mut stdin)) = (&cmd.stdin, child.stdin.take()) {
            stdin.write_all(input.as_bytes())?;
        }
        let out = child.wait_with_output()?;
        let text = format!("{}{}", String::from_utf8_lossy(&out.stdout), String::from_utf8_lossy(&out.stderr));
        if !out.status.success() && !cmd.ignore_failure {
            return Err(anyhow!("{} failed: {}", cmd.program, text.trim()));
        }
        Ok(CommandOutput { success: out.status.success(), output: text })
    }
}

/// What `Shaper::apply` reports back to the host (`profile.confirmed`).
#[derive(Debug, Clone, PartialEq)]
pub struct Applied {
    pub profile: Profile,
    pub interface: String,
    pub dry_run: bool,
}

/// Holds the runner, the interface and what is in force.
pub struct Shaper {
    pub interface: Option<String>,
    runner: Box<dyn CommandRunner>,
    pf_token: Option<String>,
    active: Option<Profile>,
}

impl Shaper {
    pub fn new(interface: Option<String>, runner: Box<dyn CommandRunner>, pf_token: Option<String>) -> Shaper {
        Shaper { interface, runner, pf_token, active: None }
    }

    pub fn available(&self) -> bool {
        self.interface.is_some()
    }
    pub fn dry_run(&self) -> bool {
        self.runner.is_dry_run()
    }
    pub fn active(&self) -> Option<&Profile> {
        self.active.as_ref()
    }
    pub fn pf_token(&self) -> Option<&str> {
        self.pf_token.as_deref()
    }

    pub fn apply(&mut self, profile: &Profile) -> Result<Applied> {
        let iface = self.interface.clone().ok_or_else(|| anyhow!("no Wi-Fi interface is configured for shaping"))?;
        // Always start from nothing so a half-applied earlier profile cannot linger.
        self.clear()?;
        for cmd in apply_plan(profile, &iface)? {
            let out = self.runner.run(&cmd)?;
            if cmd.program == "pfctl" && cmd.args == ["-E"] {
                if let Some(t) = parse_pf_token(&out.output) {
                    self.pf_token = Some(t);
                }
            }
        }
        self.active = Some(profile.clone());
        Ok(Applied { profile: profile.clone(), interface: iface, dry_run: self.runner.is_dry_run() })
    }

    /// Removes every rule and pipe this agent owns. Safe to call when nothing is in force.
    pub fn clear(&mut self) -> Result<()> {
        for cmd in clear_plan(self.pf_token.as_deref()) {
            self.runner.run(&cmd)?;
        }
        self.pf_token = None;
        self.active = None;
        Ok(())
    }
}

// ---- the safety policy ----

#[derive(Debug, Clone, PartialEq)]
pub enum Event {
    /// The agent process started: whatever a crash left behind must go.
    AgentStarted,
    SessionStarted,
    ProfileRequested(Profile),
    ProfileCleared,
    SessionEnded,
    HostLinkLost { now_ms: u64 },
    HostLinkRestored,
    Tick { now_ms: u64 },
}

#[derive(Debug, Clone, PartialEq)]
pub enum Action {
    ClearRules,
    ApplyProfile(Profile),
    /// The host never came back: stop capturing too.
    EndSession,
}

/// Decides when rules come off. Pure: events in, actions out.
///
/// Clear on every agent start and every session start (stale rules from a crash), when a session
/// ends, and when the host link has been silent for `LINK_LOSS_LIMIT_MS`. A profile is only applied
/// while a session is running.
#[derive(Debug, Default)]
pub struct SafetyGuard {
    session_active: bool,
    link_lost_at: Option<u64>,
}

impl SafetyGuard {
    pub fn session_active(&self) -> bool {
        self.session_active
    }

    pub fn handle(&mut self, ev: Event) -> Vec<Action> {
        match ev {
            Event::AgentStarted => {
                *self = SafetyGuard::default();
                vec![Action::ClearRules]
            }
            Event::SessionStarted => {
                self.session_active = true;
                self.link_lost_at = None;
                vec![Action::ClearRules]
            }
            Event::ProfileRequested(p) if self.session_active => vec![Action::ApplyProfile(p)],
            Event::ProfileRequested(_) => vec![],
            Event::ProfileCleared => vec![Action::ClearRules],
            Event::SessionEnded => {
                self.session_active = false;
                self.link_lost_at = None;
                vec![Action::ClearRules]
            }
            Event::HostLinkLost { now_ms } => {
                if self.session_active && self.link_lost_at.is_none() {
                    self.link_lost_at = Some(now_ms);
                }
                vec![]
            }
            Event::HostLinkRestored => {
                self.link_lost_at = None;
                vec![]
            }
            Event::Tick { now_ms } => match self.link_lost_at {
                Some(at) if now_ms.saturating_sub(at) >= LINK_LOSS_LIMIT_MS => {
                    self.session_active = false;
                    self.link_lost_at = None;
                    vec![Action::ClearRules, Action::EndSession]
                }
                _ => vec![],
            },
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn presets_are_named_as_the_plan_says() {
        assert_eq!(Preset::GoodWifi.profile().name, "Good Wi-Fi");
        assert_eq!(Preset::Slow3g.profile().name, "Slow 3G");
        assert_eq!(Preset::PatchyWifi.profile().name, "Patchy Wi-Fi");
        assert_eq!(Preset::Offline.profile().name, "Offline");
        for p in [Preset::GoodWifi, Preset::Slow3g, Preset::PatchyWifi, Preset::Offline] {
            p.profile().validate().unwrap();
        }
    }

    #[test]
    fn spec_resolves_preset_custom_and_overrides() {
        let s: ProfileSpec = serde_json::from_str(r#"{"preset":"slow_3g"}"#).unwrap();
        assert_eq!(s.resolve().unwrap(), Preset::Slow3g.profile());
        let c: ProfileSpec = serde_json::from_str(r#"{"name":"Lab","down_kbps":1000,"up_kbps":500,"delay_ms":30,"jitter_ms":0,"loss_pct":1.5}"#).unwrap();
        let p = c.resolve().unwrap();
        assert_eq!((p.name.as_str(), p.down_kbps, p.loss_pct), ("Lab", 1000, 1.5));
        let o: ProfileSpec = serde_json::from_str(r#"{"preset":"good_wifi","delay_ms":200}"#).unwrap();
        let p = o.resolve().unwrap();
        assert_eq!((p.delay_ms, p.down_kbps, p.name.as_str()), (200, 30_000, "Good Wi-Fi (custom)"));
    }

    #[test]
    fn bad_values_are_refused() {
        for bad in [
            r#"{"down_kbps":3}"#,
            r#"{"loss_pct":101}"#,
            r#"{"loss_pct":-1}"#,
            r#"{"delay_ms":20000}"#,
            r#"{"jitter_ms":6000}"#,
        ] {
            let s: ProfileSpec = serde_json::from_str(bad).unwrap();
            assert!(s.resolve().is_err(), "{bad}");
        }
    }

    #[test]
    fn interface_names_cannot_smuggle_rule_text() {
        for ok in ["en0", "en12", "bridge100", "wlan0"] {
            assert!(is_interface_name(ok), "{ok}");
        }
        for bad in ["", "en", "0", "en0 all", "en0\npass all", "EN0", "en0;", "../en0", "en1234"] {
            assert!(!is_interface_name(bad), "{bad:?}");
        }
        assert!(rule_text(&Preset::Slow3g.profile(), "en0\npass all").is_err());
    }

    #[test]
    fn slow_3g_rules_and_commands_are_exact() {
        let p = Preset::Slow3g.profile();
        let plan = apply_plan(&p, "en0").unwrap();
        let shown: Vec<String> = plan.iter().map(|c| c.display()).collect();
        assert_eq!(shown[0], "dnctl pipe 7701 config bw 200Kbit/s delay 350 plr 0.005");
        assert_eq!(shown[1], "dnctl pipe 7702 config bw 200Kbit/s delay 350 plr 0.005");
        assert_eq!(shown[2], "dnctl pipe 7703 config bw 200Kbit/s delay 450 plr 0.005");
        assert_eq!(shown[3], "dnctl pipe 7704 config bw 200Kbit/s delay 450 plr 0.005");
        let rules = plan[4].stdin.clone().unwrap();
        assert_eq!(
            rules,
            "# Greenroom Lab shaping: Slow 3G on en0\n\
             dummynet in quick on en0 all probability 50% pipe 7701\n\
             dummynet in quick on en0 all pipe 7703\n\
             dummynet out quick on en0 all probability 50% pipe 7702\n\
             dummynet out quick on en0 all pipe 7704\n"
        );
        assert_eq!(plan[4].args, ["-a", ANCHOR, "-f", "-"]);
        assert_eq!(plan[5].display(), "pfctl -E");
    }

    #[test]
    fn no_jitter_means_one_pipe_per_direction_at_full_rate() {
        let p = ProfileSpec { down_kbps: Some(1000), up_kbps: Some(256), delay_ms: Some(20), ..Default::default() }.resolve().unwrap();
        let plan = apply_plan(&p, "en7").unwrap();
        assert_eq!(plan.len(), 4); // 2 pipes, anchor, enable
        assert_eq!(plan[0].display(), "dnctl pipe 7701 config bw 1000Kbit/s delay 20 plr 0");
        assert_eq!(plan[1].display(), "dnctl pipe 7702 config bw 256Kbit/s delay 20 plr 0");
        assert_eq!(plan[2].stdin.as_deref().unwrap(), "# Greenroom Lab shaping: Custom on en7\ndummynet in quick on en7 all pipe 7701\ndummynet out quick on en7 all pipe 7702\n");
    }

    #[test]
    fn offline_drops_everything_and_has_no_rate_limit_word() {
        let plan = apply_plan(&Preset::Offline.profile(), "en0").unwrap();
        assert_eq!(plan[0].display(), "dnctl pipe 7701 config delay 0 plr 1");
        assert!(!plan[0].display().contains("bw"));
    }

    #[test]
    fn rules_only_ever_name_the_wifi_interface_given() {
        let r = rule_text(&Preset::PatchyWifi.profile(), "en0").unwrap();
        assert!(r.lines().skip(1).all(|l| l.contains(" on en0 ")));
    }

    #[test]
    fn clear_plan_deletes_only_our_pipes_and_never_flushes() {
        let plan = clear_plan(Some("4242"));
        let shown: Vec<String> = plan.iter().map(|c| c.display()).collect();
        assert_eq!(shown[0], format!("pfctl -a {ANCHOR} -F all"));
        assert_eq!(shown[1], "dnctl pipe delete 7701");
        assert_eq!(shown[4], "dnctl pipe delete 7704");
        assert_eq!(shown[5], "pfctl -X 4242");
        assert!(plan.iter().all(|c| c.ignore_failure));
        assert!(!shown.iter().any(|s| s.contains("flush")));
        assert_eq!(clear_plan(None).len(), 5);
    }

    #[test]
    fn pf_token_is_read_from_pfctl_output() {
        assert_eq!(parse_pf_token("pfctl: pf already enabled\nToken : 1234567890\n"), Some("1234567890".into()));
        assert_eq!(parse_pf_token("nothing here"), None);
        assert_eq!(parse_pf_token("Token : abc"), None);
    }

    #[test]
    fn shaper_clears_then_applies_through_the_runner_only() {
        let runner = RecordingRunner::default();
        let log = runner.log.clone();
        let mut s = Shaper::new(Some("en0".into()), Box::new(runner), None);
        let applied = s.apply(&Preset::Slow3g.profile()).unwrap();
        assert!(applied.dry_run);
        assert_eq!(applied.interface, "en0");
        let programs: Vec<String> = log.lock().unwrap().iter().map(|c| c.display()).collect();
        assert!(programs[0].starts_with("pfctl -a"), "clear first: {programs:?}");
        assert!(programs.iter().any(|c| c == "pfctl -E"));
        assert_eq!(s.active().unwrap().name, "Slow 3G");
        s.clear().unwrap();
        assert!(s.active().is_none());
    }

    #[test]
    fn shaper_without_an_interface_refuses() {
        let mut s = Shaper::new(None, Box::new(RecordingRunner::default()), None);
        assert!(!s.available());
        assert!(s.apply(&Preset::Slow3g.profile()).is_err());
    }

    #[test]
    fn dry_runner_prints_and_reports_dry() {
        let mut r = DryRunner { out: Vec::<u8>::new() };
        r.run(&Command::new("dnctl", &["pipe", "delete", "1"])).unwrap();
        assert!(r.is_dry_run());
        assert_eq!(String::from_utf8(r.out).unwrap(), "[dry-run] dnctl pipe delete 1\n");
    }

    // ---- safety policy ----

    fn slow() -> Profile {
        Preset::Slow3g.profile()
    }

    #[test]
    fn rules_are_cleared_on_every_start() {
        let mut g = SafetyGuard::default();
        assert_eq!(g.handle(Event::AgentStarted), vec![Action::ClearRules]);
        assert_eq!(g.handle(Event::SessionStarted), vec![Action::ClearRules]);
    }

    #[test]
    fn a_profile_needs_a_running_session() {
        let mut g = SafetyGuard::default();
        assert!(g.handle(Event::ProfileRequested(slow())).is_empty());
        g.handle(Event::SessionStarted);
        assert_eq!(g.handle(Event::ProfileRequested(slow())), vec![Action::ApplyProfile(slow())]);
    }

    #[test]
    fn session_end_clears() {
        let mut g = SafetyGuard::default();
        g.handle(Event::SessionStarted);
        assert_eq!(g.handle(Event::SessionEnded), vec![Action::ClearRules]);
        assert!(!g.session_active());
    }

    #[test]
    fn ten_seconds_of_link_loss_clears_and_ends_the_session() {
        let mut g = SafetyGuard::default();
        g.handle(Event::SessionStarted);
        g.handle(Event::HostLinkLost { now_ms: 5_000 });
        assert!(g.handle(Event::Tick { now_ms: 14_999 }).is_empty());
        assert_eq!(g.handle(Event::Tick { now_ms: 15_000 }), vec![Action::ClearRules, Action::EndSession]);
        assert!(g.handle(Event::Tick { now_ms: 99_000 }).is_empty(), "only once");
        assert!(!g.session_active());
    }

    #[test]
    fn a_host_that_comes_back_in_time_keeps_its_shaping() {
        let mut g = SafetyGuard::default();
        g.handle(Event::SessionStarted);
        g.handle(Event::HostLinkLost { now_ms: 0 });
        g.handle(Event::HostLinkRestored);
        assert!(g.handle(Event::Tick { now_ms: 60_000 }).is_empty());
        assert!(g.session_active());
    }

    #[test]
    fn a_second_loss_report_does_not_restart_the_clock() {
        let mut g = SafetyGuard::default();
        g.handle(Event::SessionStarted);
        g.handle(Event::HostLinkLost { now_ms: 0 });
        g.handle(Event::HostLinkLost { now_ms: 9_000 });
        assert_eq!(g.handle(Event::Tick { now_ms: 10_000 }), vec![Action::ClearRules, Action::EndSession]);
    }

    #[test]
    fn link_loss_outside_a_session_does_nothing() {
        let mut g = SafetyGuard::default();
        g.handle(Event::HostLinkLost { now_ms: 0 });
        assert!(g.handle(Event::Tick { now_ms: 50_000 }).is_empty());
    }
}
