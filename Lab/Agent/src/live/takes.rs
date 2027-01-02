//! Which take a web session has this laptop recording, and what it reports about it
//! (`server/lab/API-live.md`, `rec`). Pure: the caller does the recording and says what happened.

use serde::Serialize;
use std::collections::HashSet;

/// `rec` in a poll.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct Report {
    pub session: String,
    pub take: u64,
    /// `on`, `off` or `failed`.
    pub state: &'static str,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub problem: Option<&'static str>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Act {
    Start(u64),
    Stop,
}

#[derive(Debug, Default)]
pub struct Takes {
    /// The take this session started and is recording.
    mine: Option<u64>,
    starting: Option<u64>,
    /// Stopped, and still being written out.
    ending: Option<(u64, Option<&'static str>)>,
    /// A take is started once: a take that failed or ended by itself is not started again.
    tried: HashSet<u64>,
    report: Option<(u64, &'static str, Option<&'static str>)>,
}

/// The recorder, as it is now.
#[derive(Debug, Clone, Copy)]
pub struct Seen {
    /// The take of this session being recorded.
    pub recording: Option<u64>,
    /// Whether that take of this session is still being written out.
    pub finishing: bool,
    pub stopped_by_disk: bool,
}

impl Takes {
    pub fn recording(&self) -> Option<u64> {
        self.mine
    }

    /// Nothing left to do before the session's capture can go.
    pub fn idle(&self) -> bool {
        self.mine.is_none() && self.starting.is_none()
    }

    /// The take being written out, for [`Seen::finishing`].
    pub fn ending(&self) -> Option<u64> {
        self.ending.map(|(take, _)| take)
    }

    pub fn report(&self, session: &str) -> Option<Report> {
        self.report.map(|(take, state, problem)| Report { session: session.into(), take, state, problem })
    }

    /// What the server wants: an order's `record` and `take`, or the unsigned `record: false`.
    pub fn want(&mut self, record: bool, take: u64) -> Option<Act> {
        if self.starting.is_some() {
            return None;
        }
        match (record, self.mine) {
            (true, Some(mine)) if mine == take => None,
            (_, Some(mine)) => {
                self.mine = None;
                self.ending = Some((mine, None));
                Some(Act::Stop)
            }
            (true, None) if self.ending.is_none() && take > 0 && !self.tried.contains(&take) => {
                self.tried.insert(take);
                self.starting = Some(take);
                Some(Act::Start(take))
            }
            (false, None) => {
                // Asked to stop a take it never recorded.
                if self.ending.is_none() && take > 0 && self.report.is_none_or(|(t, ..)| t != take) {
                    self.report = Some((take, "off", None));
                }
                None
            }
            _ => None,
        }
    }

    /// `want`, from where the session is: `ours` is whether it has the laptop's capture, `busy` whether a start or stop
    /// is still with the recorder. A take asked for while somebody else has the capture fails, and says so.
    pub fn heed(&mut self, record: bool, take: u64, ours: bool, busy: bool) -> Option<Act> {
        if record && !ours {
            if self.want(true, take) == Some(Act::Start(take)) {
                self.started(take, Err("other"));
            }
            return None;
        }
        if busy {
            return None;
        }
        self.want(record, take)
    }

    pub fn started(&mut self, take: u64, result: Result<(), &'static str>) {
        self.starting = None;
        match result {
            Ok(()) => {
                self.mine = Some(take);
                self.report = Some((take, "on", None));
            }
            Err(problem) => self.report = Some((take, "failed", Some(problem))),
        }
    }

    /// Asked to start a take that is already on the disk: it is over.
    pub fn ended(&mut self, take: u64) {
        self.starting = None;
        self.report = Some((take, "off", Some("other")));
    }

    /// The session is over, or the lab gone: stop what it started.
    pub fn over(&mut self) -> Option<Act> {
        let mine = self.mine.take()?;
        self.ending = Some((mine, None));
        Some(Act::Stop)
    }

    pub fn saw(&mut self, seen: Seen) {
        if let Some(mine) = self.mine {
            if seen.recording != Some(mine) {
                self.mine = None;
                self.ending = Some((mine, Some(if seen.stopped_by_disk { "disk" } else { "other" })));
                return;
            }
        }
        if let Some((take, problem)) = self.ending {
            if !seen.finishing {
                self.ending = None;
                self.report = Some((take, "off", problem));
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn seen(recording: Option<u64>, finishing: bool) -> Seen {
        Seen { recording, finishing, stopped_by_disk: false }
    }

    fn report(t: &Takes) -> Option<(u64, &'static str, Option<&'static str>)> {
        t.report("s").map(|r| (r.take, r.state, r.problem))
    }

    #[test]
    fn record_then_stop_reports_off_once_it_is_saved() {
        let mut t = Takes::default();
        assert_eq!(t.want(false, 1), None);
        assert_eq!(report(&t), Some((1, "off", None)));
        assert_eq!(t.want(true, 1), Some(Act::Start(1)));
        assert_eq!(t.want(true, 1), None, "one start at a time");
        t.started(1, Ok(()));
        assert_eq!(report(&t), Some((1, "on", None)));
        assert_eq!(t.want(true, 1), None);
        assert_eq!(t.want(false, 1), Some(Act::Stop));
        t.saw(seen(None, true));
        assert_eq!(report(&t), Some((1, "on", None)), "still being written");
        t.saw(seen(None, false));
        assert_eq!(report(&t), Some((1, "off", None)));
        assert_eq!(t.want(false, 1), None);
    }

    #[test]
    fn a_new_take_stops_the_old_one_first() {
        let mut t = Takes::default();
        t.want(true, 1);
        t.started(1, Ok(()));
        assert_eq!(t.want(true, 2), Some(Act::Stop));
        assert_eq!(t.want(true, 2), None, "the old one is still being saved");
        t.saw(seen(None, false));
        assert_eq!(t.want(true, 2), Some(Act::Start(2)));
    }

    #[test]
    fn a_take_that_fails_or_ends_by_itself_is_not_started_again() {
        let mut t = Takes::default();
        t.want(true, 1);
        t.started(1, Err("disk"));
        assert_eq!(report(&t), Some((1, "failed", Some("disk"))));
        assert_eq!(t.want(true, 1), None);
        t.want(true, 2);
        t.started(2, Ok(()));
        t.saw(Seen { recording: None, finishing: false, stopped_by_disk: true });
        t.saw(seen(None, false));
        assert_eq!(report(&t), Some((2, "off", Some("disk"))));
        assert_eq!(t.want(true, 2), None);
    }

    #[test]
    fn a_take_asked_for_while_somebody_else_has_the_laptop_fails_and_says_so() {
        let mut t = Takes::default();
        assert_eq!(t.heed(true, 1, false, false), None);
        assert_eq!(report(&t), Some((1, "failed", Some("other"))));
        assert_eq!(t.heed(true, 1, true, false), None, "not started later by itself");
        assert_eq!(t.heed(true, 2, true, true), None, "the recorder is still at the last one");
        assert_eq!(t.heed(true, 2, true, false), Some(Act::Start(2)));
        t.started(2, Ok(()));
        // Lost the laptop meanwhile: stopping is still obeyed.
        assert_eq!(t.heed(false, 2, false, false), Some(Act::Stop));
    }

    #[test]
    fn the_end_of_a_session_stops_what_it_started() {
        let mut t = Takes::default();
        assert_eq!(t.over(), None);
        t.want(true, 1);
        t.started(1, Ok(()));
        assert_eq!(t.over(), Some(Act::Stop));
        assert!(t.idle());
    }
}
