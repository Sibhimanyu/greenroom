//! Looking after a laptop from its lab's pages (docs/specs/lab-admin.md LA7; PROTOCOL.md 14): the six requests the
//! server may name, what is answered, and `care.json`, which remembers each request's id so it is carried out once,
//! also after a restart. Pure but for that file. Carrying a request out is `agent_care.rs`.

use std::path::PathBuf;

use anyhow::Result;
use serde::{Deserialize, Serialize};
use serde_json::Value;

use crate::identity::write_private;

/// Everything a lab may ask, and nothing else.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Verb {
    Update,
    RestartAgent,
    Restart,
    Lock,
    Sleep,
    Reset,
    ScreenOn,
    Wake,
}

impl Verb {
    pub fn parse(name: &str) -> Option<Verb> {
        Some(match name {
            "update" => Verb::Update,
            "restart_agent" => Verb::RestartAgent,
            "restart" => Verb::Restart,
            "lock" => Verb::Lock,
            "sleep" => Verb::Sleep,
            "reset" => Verb::Reset,
            "screen_on" => Verb::ScreenOn,
            "wake" => Verb::Wake,
            _ => return None,
        })
    }
}

/// `do` in the answer to `here`. The name is kept as sent: one that is not a `Verb` is answered `unknown`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Ask {
    pub id: String,
    pub name: String,
    /// `wake` only: the sleeping laptop's hardware address, already checked to be one device's.
    pub mac: Option<[u8; 6]>,
}

/// The `do` of a `here` answer: its `id` and `name` and nothing else in it. None without a usable id (there is then
/// nothing to answer).
pub fn ask_of(answer: &Value) -> Option<Ask> {
    let id = answer["do"]["id"].as_str()?;
    let plain = !id.is_empty() && id.len() <= 64 && id.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_');
    let name = answer["do"]["name"].as_str().unwrap_or("");
    let mac = answer["do"]["mac"].as_str().filter(|_| name == "wake").and_then(crate::reach::parse_mac);
    plain.then(|| Ask { id: id.into(), name: name.into(), mac })
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum State {
    Started,
    Done,
    Failed,
    Busy,
}

/// Why something failed, as the lab's pages know it.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Reason {
    Download,
    Checksum,
    /// Not signed by Greenroom Lab (LA16).
    Signature,
    /// Did not start, and the old version was put back.
    Start,
    /// Nothing newer.
    Newest,
    NotInstalled,
    NoHelper,
    Unknown,
    Other,
}

/// The most apps a reset names.
pub const LEFT_OPEN_MAX: usize = 5;

/// One `did`, less the laptop's id.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Report {
    pub id: String,
    pub state: State,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub reason: Option<Reason>,
    /// App names, so never written to disk: a report sent after a restart is without them.
    #[serde(skip)]
    pub left_open: Vec<String>,
}

impl Report {
    pub fn new(id: &str, state: State, reason: Option<Reason>) -> Report {
        Report { id: id.into(), state, reason, left_open: Vec::new() }
    }
}

/// The request being carried out.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct Doing {
    pub id: String,
    pub verb: Verb,
    /// The version that was running when it began.
    pub from: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
struct UpdateFailed {
    code: Reason,
    /// The version running after the failure; a different one means an update has worked since.
    version: String,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
struct Book {
    /// The laptop id this is about: another lab, or a new join, starts again.
    laptop: String,
    /// What was answered to each request that is finished with, newest last.
    finished: Vec<Report>,
    doing: Option<Doing>,
    /// Answers the server has not had yet, oldest first.
    unsent: Vec<Report>,
    update_failed: Option<UpdateFailed>,
}

const REMEMBERED: usize = 64;
const UNSENT_MAX: usize = 16;

#[derive(Debug, PartialEq, Eq)]
pub enum Seen {
    New,
    /// Under way now.
    Running,
    /// Finished with: its answer is queued again.
    Replayed,
}

/// `care.json`. A missing or damaged file is empty.
pub struct Ledger {
    path: PathBuf,
    book: Book,
}

impl Ledger {
    pub fn load(path: PathBuf) -> Ledger {
        let book = std::fs::read(&path).ok().and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default();
        Ledger { path, book }
    }

    pub fn save(&self) -> Result<()> {
        write_private(&self.path, &serde_json::to_vec_pretty(&self.book)?)
    }

    /// Forgets everything about another laptop id.
    pub fn belongs_to(&mut self, laptop: &str) {
        if self.book.laptop != laptop {
            self.book = Book { laptop: laptop.into(), ..Book::default() };
        }
    }

    /// Leaving, or removed: nothing is kept.
    pub fn clear(&mut self) {
        self.book = Book::default();
        let _ = std::fs::remove_file(&self.path);
    }

    /// Has this id been acted on? An answer already given is queued again.
    pub fn seen(&mut self, id: &str) -> Seen {
        if self.book.doing.as_ref().is_some_and(|d| d.id == id) {
            return Seen::Running;
        }
        match self.book.finished.iter().find(|r| r.id == id).cloned() {
            Some(report) => {
                if !self.book.unsent.iter().any(|r| r.id == id) {
                    self.queue(report);
                    let _ = self.save();
                }
                Seen::Replayed
            }
            None => {
                // A `busy` nobody heard, for a request now handed out afresh: it is looked at again.
                self.book.unsent.retain(|r| r.id != id);
                Seen::New
            }
        }
    }

    fn queue(&mut self, report: Report) {
        self.book.unsent.push(report);
        let extra = self.book.unsent.len().saturating_sub(UNSENT_MAX);
        self.book.unsent.drain(..extra);
    }

    /// Written down before anything is done: an error means it must not be done.
    pub fn begin(&mut self, doing: Doing) -> Result<()> {
        let before = self.book.clone();
        self.queue(Report::new(&doing.id, State::Started, None));
        self.book.doing = Some(doing);
        self.save().inspect_err(|_| self.book = before)
    }

    /// The last answer for a request. `remember: false` (an update that was busy) lets the same id be carried out later.
    pub fn finish(&mut self, report: Report, remember: bool) {
        if self.book.doing.as_ref().is_some_and(|d| d.id == report.id) {
            self.book.doing = None;
        }
        if remember {
            self.book.finished.push(Report { left_open: Vec::new(), ..report.clone() });
            let extra = self.book.finished.len().saturating_sub(REMEMBERED);
            self.book.finished.drain(..extra);
        } else {
            // The same id comes again, so its `started` must not be sent after this.
            self.book.unsent.retain(|r| r.id != report.id);
        }
        self.queue(report);
        let _ = self.save();
    }

    pub fn doing(&self) -> Option<Doing> {
        self.book.doing.clone()
    }

    pub fn next_unsent(&self) -> Option<Report> {
        self.book.unsent.first().cloned()
    }

    /// The server has it, or never will take it.
    pub fn sent(&mut self, report: &Report) {
        if let Some(i) = self.book.unsent.iter().position(|r| r == report) {
            self.book.unsent.remove(i);
            let _ = self.save();
        }
    }

    pub fn set_update_failed(&mut self, code: Reason, version: &str) {
        self.book.update_failed = Some(UpdateFailed { code, version: version.into() });
        let _ = self.save();
    }

    /// The last update's failure, while the version it left running is still the one running.
    pub fn update_failed(&self, version: &str) -> Option<Reason> {
        self.book.update_failed.as_ref().filter(|f| f.version == version).map(|f| f.code)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn ledger(dir: &std::path::Path) -> Ledger {
        let mut l = Ledger::load(dir.join("care.json"));
        l.belongs_to("lp_1");
        l
    }

    fn doing(id: &str) -> Doing {
        Doing { id: id.into(), verb: Verb::Reset, from: "0.1.0".into() }
    }

    fn unsent(l: &Ledger) -> Vec<(String, State)> {
        l.book.unsent.iter().map(|r| (r.id.clone(), r.state)).collect()
    }

    #[test]
    fn only_six_names_and_only_a_plain_id() {
        // An address is read for `wake` alone, and only one device's.
        let mac = |name: &str, mac: &str| ask_of(&json!({"do":{"id":"c","name":name,"mac":mac}})).unwrap().mac;
        assert_eq!(mac("wake", "aa:bb:cc:00:11:22"), Some([0xaa, 0xbb, 0xcc, 0, 0x11, 0x22]));
        assert_eq!((mac("wake", "ff:ff:ff:ff:ff:ff"), mac("lock", "aa:bb:cc:00:11:22")), (None, None));
        for name in ["update", "restart_agent", "restart", "lock", "sleep", "reset", "screen_on", "wake"] {
            assert!(Verb::parse(name).is_some(), "{name}");
            assert_eq!(serde_json::to_value(Verb::parse(name).unwrap()).unwrap(), name);
        }
        for name in ["shutdown", "Update", "update ", "power.restart", ""] {
            assert_eq!(Verb::parse(name), None, "{name}");
        }
        let ask = ask_of(&json!({"state":"linked","do":{"id":"c_1","name":"lock","url":"https://evil.example","version":"9.9.9"},"text":"x"}));
        assert_eq!(ask, Some(Ask { id: "c_1".into(), name: "lock".into(), mac: None }));
        for none in [json!({}), json!({"do":"lock"}), json!({"do":{"name":"lock"}}), json!({"do":{"id":"","name":"lock"}}), json!({"do":{"id":"a b","name":"lock"}}), json!({"do":{"id":7,"name":"lock"}}), json!({"do":{"id":"x".repeat(65)}})] {
            assert_eq!(ask_of(&none), None, "{none}");
        }
        assert_eq!(ask_of(&json!({"do":{"id":"c","name":7}})).unwrap().name, "");
    }

    #[test]
    fn an_id_is_acted_on_once_also_after_a_restart() {
        let dir = tempfile::tempdir().unwrap();
        let mut l = ledger(dir.path());
        assert_eq!(l.seen("a"), Seen::New);
        l.begin(doing("a")).unwrap();
        assert_eq!(l.seen("a"), Seen::Running);
        let mut l = ledger(dir.path());
        assert_eq!((l.seen("a"), l.doing()), (Seen::Running, Some(doing("a"))));
        l.finish(Report { left_open: vec!["Notes".into()], ..Report::new("a", State::Done, None) }, true);
        assert_eq!(unsent(&l), [("a".into(), State::Started), ("a".into(), State::Done)]);
        assert_eq!(l.next_unsent().unwrap().state, State::Started);
        let text = std::fs::read_to_string(dir.path().join("care.json")).unwrap();
        assert!(!text.contains("Notes"), "no app names on disk: {text}");
        while let Some(r) = l.next_unsent() {
            l.sent(&r);
        }
        let mut l = ledger(dir.path());
        assert_eq!(l.seen("a"), Seen::Replayed);
        assert_eq!(unsent(&l), [("a".into(), State::Done)]);
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;
            assert_eq!(std::fs::metadata(dir.path().join("care.json")).unwrap().permissions().mode() & 0o777, 0o600);
        }
    }

    #[test]
    fn a_busy_update_may_be_handed_out_again() {
        let dir = tempfile::tempdir().unwrap();
        let mut l = ledger(dir.path());
        l.finish(Report::new("u", State::Busy, None), false);
        assert_eq!(l.seen("u"), Seen::New);
        assert!(l.next_unsent().is_none(), "the old `busy` is dropped");
    }

    #[test]
    fn another_laptop_id_or_leaving_starts_again() {
        let dir = tempfile::tempdir().unwrap();
        let mut l = ledger(dir.path());
        l.finish(Report::new("a", State::Done, None), true);
        l.set_update_failed(Reason::Download, "0.1.0");
        assert_eq!((l.update_failed("0.1.0"), l.update_failed("0.2.0")), (Some(Reason::Download), None));
        l.belongs_to("lp_2");
        assert_eq!(l.seen("a"), Seen::New);
        assert_eq!(l.update_failed("0.1.0"), None);
        l.finish(Report::new("b", State::Done, None), true);
        l.clear();
        assert!(!dir.path().join("care.json").exists());
        std::fs::write(dir.path().join("care.json"), "{half").unwrap();
        assert!(ledger(dir.path()).next_unsent().is_none());
    }
}
