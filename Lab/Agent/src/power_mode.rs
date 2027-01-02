//! The Mac's energy mode: Low, Automatic, High (PROTOCOL.md 6.28, CR47). `pmset` keeps one value for the battery and one
//! for the charger, as `powermode` (0 automatic, 1 low, 2 high) where the Mac offers High Power, else as `lowpowermode`
//! (0 or 1). What the laptop had is written down before the first change and put back when no session runs any more.
//! Everything goes through the `CommandRunner` it is given, and only the installed service has the real one.

use std::path::PathBuf;
use std::sync::Mutex;

use serde::{Deserialize, Serialize};

use crate::commands::Command;
use crate::control::PowerRunner;

const PMSET: &str = "/usr/bin/pmset";

#[derive(Serialize, Deserialize, Debug, Clone, PartialEq, Eq)]
pub struct Settings {
    /// `powermode` or `lowpowermode`.
    pub key: String,
    /// None: this Mac has no battery, or says nothing for it.
    pub battery: Option<u8>,
    pub charger: Option<u8>,
}

/// `pmset -g custom`.
pub fn parse(text: &str) -> Option<Settings> {
    let mut source = None;
    let mut found = Settings { key: String::new(), battery: None, charger: None };
    for line in text.lines() {
        match line.trim_end().trim_end_matches(':') {
            "Battery Power" => source = Some(false),
            "AC Power" => source = Some(true),
            _ => {
                let mut words = line.split_whitespace();
                let (Some(key @ ("powermode" | "lowpowermode")), Some(value), Some(ac)) = (words.next(), words.next(), source) else { continue };
                let Some(value) = value.parse::<u8>().ok().filter(|v| *v <= 2) else { continue };
                found.key = key.into();
                *if ac { &mut found.charger } else { &mut found.battery } = Some(value);
            }
        }
    }
    (!found.key.is_empty()).then_some(found)
}

/// The modes a Mac with these settings can be put in.
pub fn modes(s: &Settings) -> &'static [&'static str] {
    if s.key == "powermode" {
        &["low", "auto", "high"]
    } else {
        &["low", "auto"]
    }
}

fn number(mode: &str) -> u8 {
    match mode {
        "low" => 1,
        "high" => 2,
        _ => 0,
    }
}

/// `low`, `auto` or `high`.
fn name(key: &str, value: u8) -> &'static str {
    match (key, value) {
        (_, 1) => "low",
        ("powermode", 2) => "high",
        _ => "auto",
    }
}

/// The mode in use now and what may be chosen.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Seen {
    pub mode: &'static str,
    pub modes: &'static [&'static str],
}

pub struct PowerModes {
    runner: PowerRunner,
    /// The laptop's own settings, while they are not what the laptop has.
    file: PathBuf,
    one_at_a_time: Mutex<()>,
}

impl PowerModes {
    pub fn new(runner: PowerRunner, file: PathBuf) -> PowerModes {
        PowerModes { runner, file, one_at_a_time: Mutex::new(()) }
    }

    fn run(&self, args: &[&str]) -> Option<String> {
        let out = self.runner.0.lock().unwrap().run(&Command::new(PMSET, args)).ok()?;
        out.success.then_some(out.output)
    }

    fn settings(&self) -> Option<Settings> {
        parse(&self.run(&["-g", "custom"])?)
    }

    fn on_charger(&self, s: &Settings) -> bool {
        s.battery.is_none() || self.run(&["-g", "ps"]).is_some_and(|t| t.lines().next().is_some_and(|l| l.contains("AC Power")))
    }

    pub fn seen(&self) -> Option<Seen> {
        let s = self.settings()?;
        let value = if self.on_charger(&s) { s.charger } else { s.battery }?;
        Some(Seen { mode: name(&s.key, value), modes: modes(&s) })
    }

    fn put(&self, charger: bool, key: &str, value: u8) -> bool {
        self.run(&[if charger { "-c" } else { "-b" }, key, &value.to_string()]).is_some()
    }

    /// Sets `mode` for the charger and the battery. A source that cannot do it keeps its own; the one in use must.
    pub fn set(&self, mode: &str) -> Result<(), &'static str> {
        let _one = self.one_at_a_time.lock().unwrap();
        let s = self.settings().ok_or("unsupported")?;
        if !modes(&s).contains(&mode) {
            return Err("unsupported");
        }
        if !self.file.exists() {
            let bytes = serde_json::to_vec(&s).map_err(|_| "failed")?;
            crate::record::private::write_atomic(&self.file, &bytes).map_err(|_| "failed")?;
        }
        let now_charger = self.on_charger(&s);
        let mut done = true;
        for (charger, has) in [(false, s.battery), (true, s.charger)] {
            if has.is_some() && !self.put(charger, &s.key, number(mode)) && charger == now_charger {
                done = false;
            }
        }
        done.then_some(()).ok_or("failed")
    }

    /// The laptop's own settings back, when they were changed. Kept for another try when the system refuses.
    pub fn restore(&self) -> bool {
        let _one = self.one_at_a_time.lock().unwrap();
        let Ok(bytes) = std::fs::read(&self.file) else { return false };
        let Ok(s) = serde_json::from_slice::<Settings>(&bytes) else {
            let _ = std::fs::remove_file(&self.file);
            return false;
        };
        let mut all = true;
        for (charger, had) in [(false, s.battery), (true, s.charger)] {
            if let Some(value) = had {
                all &= self.put(charger, &s.key, value);
            }
        }
        if all {
            let _ = std::fs::remove_file(&self.file);
        }
        all
    }

    pub fn changed(&self) -> bool {
        self.file.exists()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::commands::{CommandOutput, CommandRunner};
    use std::sync::Arc;

    const HIGH: &str = "Battery Power:\n Sleep On Power Button 1\n powermode            0\nAC Power:\n womp 1\n powermode            2\n";
    const PLAIN: &str = "Battery Power:\n lowpowermode         1\nAC Power:\n lowpowermode         0\n";

    /// A stand-in for `pmset`: it keeps two numbers and touches nothing.
    struct Pmset {
        text: Arc<Mutex<(String, bool)>>,
        ran: Arc<Mutex<Vec<String>>>,
        refuse: Arc<Mutex<Option<&'static str>>>,
    }

    impl CommandRunner for Pmset {
        fn run(&mut self, cmd: &Command) -> anyhow::Result<CommandOutput> {
            let args = cmd.args.join(" ");
            let ok = |output: String| Ok(CommandOutput { success: true, output });
            match args.as_str() {
                "-g custom" => ok(self.text.lock().unwrap().0.clone()),
                "-g ps" => ok(format!("Now drawing from '{}'\n", if self.text.lock().unwrap().1 { "AC Power" } else { "Battery Power" })),
                _ => {
                    self.ran.lock().unwrap().push(args.clone());
                    if self.refuse.lock().unwrap().is_some_and(|r| args.starts_with(r)) {
                        anyhow::bail!("not supported");
                    }
                    ok(String::new())
                }
            }
        }
    }

    type Handles = (PowerModes, Arc<Mutex<Vec<String>>>, Arc<Mutex<Option<&'static str>>>, tempfile::TempDir);

    fn mac(custom: &str, charger: bool) -> Handles {
        let dir = tempfile::tempdir().unwrap();
        let ran = Arc::new(Mutex::new(Vec::new()));
        let refuse = Arc::new(Mutex::new(None));
        let runner = PowerRunner::new(Pmset { text: Arc::new(Mutex::new((custom.into(), charger))), ran: ran.clone(), refuse: refuse.clone() });
        (PowerModes::new(runner, dir.path().join("power-mode.json")), ran, refuse, dir)
    }

    #[test]
    fn reads_what_pmset_says() {
        assert_eq!(parse(HIGH), Some(Settings { key: "powermode".into(), battery: Some(0), charger: Some(2) }));
        assert_eq!(parse(PLAIN), Some(Settings { key: "lowpowermode".into(), battery: Some(1), charger: Some(0) }));
        assert_eq!(parse("AC Power:\n sleep 1\n"), None);
        assert_eq!(mac(HIGH, true).0.seen(), Some(Seen { mode: "high", modes: &["low", "auto", "high"] }));
        assert_eq!(mac(HIGH, false).0.seen(), Some(Seen { mode: "auto", modes: &["low", "auto", "high"] }));
        assert_eq!(mac(PLAIN, false).0.seen(), Some(Seen { mode: "low", modes: &["low", "auto"] }));
    }

    #[test]
    fn sets_both_sources_and_puts_the_first_settings_back() {
        let (p, ran, _, _dir) = mac(HIGH, true);
        p.set("low").unwrap();
        p.set("high").unwrap();
        assert!(p.changed());
        ran.lock().unwrap().clear();
        assert!(p.restore());
        assert_eq!(*ran.lock().unwrap(), ["-b powermode 0", "-c powermode 2"]);
        assert!(!p.changed() && !p.restore(), "once");
    }

    #[test]
    fn a_mac_without_high_is_never_asked_for_it() {
        let (p, ran, _, _dir) = mac(PLAIN, true);
        assert_eq!(p.set("high"), Err("unsupported"));
        assert!(ran.lock().unwrap().is_empty() && !p.changed());
        p.set("low").unwrap();
        assert_eq!(*ran.lock().unwrap(), ["-b lowpowermode 1", "-c lowpowermode 1"]);
    }

    #[test]
    fn a_source_that_refuses_keeps_its_own_but_the_one_in_use_must_take_it() {
        let (p, _, refuse, _dir) = mac(HIGH, true);
        *refuse.lock().unwrap() = Some("-b");
        assert_eq!(p.set("high"), Ok(()));
        *refuse.lock().unwrap() = Some("-c");
        assert_eq!(p.set("high"), Err("failed"));
        assert!(!p.restore(), "refused: kept for another try");
        assert!(p.changed());
        *refuse.lock().unwrap() = None;
        assert!(p.restore());
    }

    #[test]
    fn a_restarted_service_still_knows_what_to_put_back() {
        let (p, ran, _, dir) = mac(PLAIN, false);
        p.set("auto").unwrap();
        let again = PowerModes::new(p.runner.clone(), dir.path().join("power-mode.json"));
        ran.lock().unwrap().clear();
        assert!(again.restore());
        assert_eq!(*ran.lock().unwrap(), ["-b lowpowermode 1", "-c lowpowermode 0"]);
    }
}
