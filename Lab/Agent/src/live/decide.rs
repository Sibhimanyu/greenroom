//! What a web session's loop (`agent_live.rs`) decides, apart from the doing of it: when to ask the server again and when
//! the session is over, which order is obeyed, when a new tester begins, and what a change in the crew ends. Pure.

use std::time::Duration;

use serde_json::Value;

use super::permit::{Order, ALLOWANCE_MS};
use super::{MAX_PEERS, MAX_PEERS_PER_PERSON};
use crate::lab;

/// With no session.
const IDLE_POLL: Duration = Duration::from_secs(5);
const IN_SESSION_POLL: Duration = Duration::from_secs(1);
const SLOWEST_IDLE: Duration = Duration::from_secs(60);
const SLOWEST_IN_SESSION: Duration = Duration::from_secs(15);

/// After a poll.
#[derive(Debug, PartialEq, Eq)]
pub struct Next {
    pub wait: Duration,
    /// Polls in a row the server did not answer.
    pub failures: u32,
    /// The session (if any) is over.
    pub over: bool,
}

/// The server not answering ends nothing: the session goes on, asked for less often until it answers again. It is over
/// when the server names none, removed the laptop, or the laptop is no longer in the lab it was in (`left`).
pub fn after_poll(answer: &lab::Live, in_session: bool, failures: u32, left: bool) -> Next {
    let (base, slowest) = if in_session { (IN_SESSION_POLL, SLOWEST_IN_SESSION) } else { (IDLE_POLL, SLOWEST_IDLE) };
    match answer {
        lab::Live::Failed => {
            let failures = failures.saturating_add(1);
            Next { wait: base.saturating_mul(1 << failures.min(6)).min(slowest), failures, over: false }
        }
        lab::Live::NotSent => Next { wait: IDLE_POLL, failures, over: left },
        lab::Live::Removed => Next { wait: base, failures: 0, over: true },
        lab::Live::Linked { every_ms, session, .. } => Next { wait: Duration::from_millis((*every_ms).clamp(500, 10_000)), failures: 0, over: session.is_none() },
    }
}

/// `(record, take)` to obey: a good signed order's, or, without one, only `record: false` (stopping is always safe).
pub fn heed(order: Option<&Order>, answer: &Value) -> Option<(bool, u64)> {
    match order {
        Some(o) => Some((o.record, o.take)),
        None => (answer["record"] == false).then(|| (false, answer["take"].as_u64().unwrap_or(0))),
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Round {
    /// The first order this laptop can act on: open the website.
    Open,
    /// Next tester: a clean browser and a new calibration. No recording is touched.
    NextTester,
    Same,
}

/// What an order's round means, and the newest round seen after it.
pub fn round(seen: Option<u64>, ordered: u64) -> (Round, u64) {
    match seen {
        None => (Round::Open, ordered),
        Some(s) if ordered > s => (Round::NextTester, ordered),
        Some(s) => (Round::Same, s),
    }
}

/// Who may control, draw, point and run commands.
pub fn operates(role: &str) -> bool {
    matches!(role, "host" | "operator")
}

/// The names of `all` that this connection may ask for and this laptop can do.
pub fn commands<'a>(role: &str, all: &[&'a str], can: &[String]) -> Vec<&'a str> {
    if !operates(role) {
        return Vec::new();
    }
    all.iter().copied().filter(|n| can.iter().any(|c| c == n)).collect()
}

/// Room for one more connection of a person who has `theirs`.
pub fn has_room(connections: usize, theirs: usize) -> bool {
    connections < MAX_PEERS && theirs < MAX_PEERS_PER_PERSON
}

pub fn expired(server_now_ms: u64, expires_ms: u64) -> bool {
    server_now_ms > expires_ms.saturating_add(ALLOWANCE_MS)
}

#[derive(Debug, Clone, Copy)]
pub struct Member<'a> {
    pub id: u64,
    pub person: &'a str,
    pub role: &'a str,
    /// Holds a key or a button down on the laptop.
    pub holding: bool,
}

#[derive(Debug, PartialEq, Eq, Default)]
pub struct Change {
    /// Said `bye` to, and why.
    pub bye: Vec<(u64, &'static str)>,
    /// Keeps the connection, lets go of what it holds: control moved.
    pub let_go: Vec<u64>,
}

/// `crew` is `(person, role)` as the server has it now.
pub fn crew_changed(crew: &[(String, String)], control: &str, members: &[Member]) -> Change {
    let mut change = Change::default();
    for m in members {
        match crew.iter().find(|(p, _)| p == m.person) {
            None => change.bye.push((m.id, "removed")),
            Some((_, role)) if role != m.role => change.bye.push((m.id, "role")),
            Some(_) if m.person != control && m.holding => change.let_go.push(m.id),
            Some(_) => {}
        }
    }
    change
}

/// Whether the helper is to take input: whoever has control is connected and may use it.
pub fn controlling<'a>(control: &str, mut members: impl Iterator<Item = (&'a str, &'a str)>) -> bool {
    members.any(|(person, role)| person == control && operates(role))
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn linked(every_ms: u64, session: bool) -> lab::Live {
        lab::Live::Linked { time_ms: 1, every_ms, session: session.then(|| json!({"id": "s"})) }
    }

    #[test]
    fn lost_it_keeps_the_session_and_asks_less_often_and_back_it_is_as_before() {
        let mut failures = 0;
        let waits: Vec<u64> = (0..6).map(|_| {
            let next = after_poll(&lab::Live::Failed, true, failures, false);
            assert!(!next.over, "not answering ends nothing");
            failures = next.failures;
            next.wait.as_secs()
        }).collect();
        assert_eq!(waits, [2, 4, 8, 15, 15, 15]);
        assert_eq!(after_poll(&lab::Live::Failed, false, 40, false).wait, SLOWEST_IDLE);
        assert_eq!(after_poll(&linked(1_000, true), true, failures, false), Next { wait: Duration::from_secs(1), failures: 0, over: false });
        // The server's pace, within bounds.
        assert_eq!(after_poll(&linked(1, true), true, 0, false).wait, Duration::from_millis(500));
        assert_eq!(after_poll(&linked(600_000, true), true, 0, false).wait, Duration::from_secs(10));
    }

    #[test]
    fn the_end() {
        assert!(after_poll(&linked(1_000, false), true, 0, false).over, "the server names no session");
        assert!(after_poll(&lab::Live::Removed, true, 3, false).over);
        assert!(after_poll(&lab::Live::NotSent, true, 0, true).over, "left the lab");
        assert!(!after_poll(&lab::Live::NotSent, true, 0, false).over);
    }

    #[test]
    fn without_a_signed_order_only_stopping_is_obeyed() {
        let order = Order { record: true, take: 2, round: 1, site: String::new(), camera: true, microphone: true, issued_ms: 0, expires_ms: 0 };
        assert_eq!(heed(Some(&order), &json!({"record": false, "take": 9})), Some((true, 2)), "the order, not the words beside it");
        assert_eq!(heed(None, &json!({"record": false, "take": 2})), Some((false, 2)));
        assert_eq!(heed(None, &json!({"record": true, "take": 3})), None);
        assert_eq!(heed(None, &json!({})), None);
    }

    #[test]
    fn a_new_round_is_the_next_tester_and_an_old_one_is_nothing() {
        assert_eq!(round(None, 3), (Round::Open, 3));
        assert_eq!(round(Some(3), 3), (Round::Same, 3));
        assert_eq!(round(Some(3), 4), (Round::NextTester, 4));
        assert_eq!(round(Some(4), 3), (Round::Same, 4));
    }

    #[test]
    fn only_a_host_or_an_operator_operates() {
        let all = ["power.lock", "apps.list"];
        let can = vec!["apps.list".to_string(), "web".to_string()];
        for role in ["host", "operator"] {
            assert_eq!(commands(role, &all, &can), ["apps.list"]);
        }
        for role in ["moderator", "admin", ""] {
            assert!(!operates(role) && commands(role, &all, &can).is_empty(), "{role}");
        }
    }

    #[test]
    fn room_and_time() {
        assert!(has_room(MAX_PEERS - 1, MAX_PEERS_PER_PERSON - 1));
        assert!(!has_room(MAX_PEERS, 0) && !has_room(1, MAX_PEERS_PER_PERSON));
        assert!(!expired(10_000 + ALLOWANCE_MS, 10_000) && expired(10_001 + ALLOWANCE_MS, 10_000));
    }

    #[test]
    fn a_changed_crew_ends_only_whoever_changed_and_moved_control_is_let_go() {
        let crew = [("1", "host"), ("2", "operator"), ("3", "moderator")].map(|(p, r)| (p.to_string(), r.to_string()));
        let m = |id, person, role, holding| Member { id, person, role, holding };
        let members = [m(1, "1", "host", true), m(2, "2", "moderator", true), m(3, "4", "operator", false), m(4, "3", "moderator", false)];
        assert_eq!(crew_changed(&crew, "2", &members), Change { bye: vec![(2, "role"), (3, "removed")], let_go: vec![1] });
        assert_eq!(crew_changed(&crew, "1", &members[..1]), Change::default(), "whoever has control keeps what they hold");
        let as_crew = |list: &[(&'static str, &'static str)]| list.to_vec().into_iter();
        assert!(controlling("2", as_crew(&[("1", "host"), ("2", "operator")])));
        assert!(!controlling("3", as_crew(&[("3", "moderator")])), "a moderator gives no input");
        assert!(!controlling("2", as_crew(&[("1", "host")])), "not connected");
        assert!(!controlling("", as_crew(&[("1", "host")])));
    }
}
