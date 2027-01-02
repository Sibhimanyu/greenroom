//! Who is using this laptop: a code-paired Mac's session, the web's, a lab Mac's, a recording, set-up, an update, uploads.
//! Every "may I?" about that is answered here, from one picture (`Use`), so that no two places can differ. The flags
//! that say it are here too (`Flags`). The picture is gathered in one place, `agent.rs` `Shared::usage`.

use std::sync::atomic::{AtomicBool, Ordering::SeqCst};

/// What the agent itself marks as taken. `web`, `updating` and `caring` are set only while the session lock is held.
#[derive(Default)]
pub struct Flags {
    web: AtomicBool,
    updating: AtomicBool,
    caring: AtomicBool,
    set_up: AtomicBool,
}

impl Flags {
    /// A web session has this computer.
    pub fn web(&self) -> bool {
        self.web.load(SeqCst)
    }
    pub fn web_begins(&self) {
        self.web.store(true, SeqCst);
    }
    /// True when one was on.
    pub fn web_ends(&self) -> bool {
        self.web.swap(false, SeqCst)
    }
    /// An update is being applied; no session may start.
    pub fn updating(&self) -> bool {
        self.updating.load(SeqCst)
    }
    /// False when one already is.
    pub fn take_update(&self) -> bool {
        !self.updating.swap(true, SeqCst)
    }
    pub fn update_over(&self) {
        self.updating.store(false, SeqCst);
    }
    /// A lab's request is being carried out; no session may start.
    pub fn caring(&self) -> bool {
        self.caring.load(SeqCst)
    }
    pub fn care_begins(&self) {
        self.caring.store(true, SeqCst);
    }
    pub fn care_over(&self) {
        self.caring.store(false, SeqCst);
    }
    /// The set-up window's password box or join. False when one is under way.
    pub fn take_set_up(&self) -> bool {
        !self.set_up.swap(true, SeqCst)
    }
    pub fn set_up_over(&self) {
        self.set_up.store(false, SeqCst);
    }
}

/// The agent's one capture session, as far as this is concerned.
#[derive(Clone, Copy, Debug)]
pub struct Session<'a> {
    /// The agent's own capture (a recording's, or a web session's).
    pub local: bool,
    pub preview: bool,
    /// The certificate of the Mac it is of.
    pub host: &'a str,
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Use<'a> {
    pub session: Option<Session<'a>>,
    pub recording: bool,
    pub web: bool,
    /// The certificate a lab's Mac session is for.
    pub mac: Option<&'a str>,
    pub updating: bool,
    /// An update applied by a `grlab update` run by hand, or waiting to be confirmed. Looked up only where it counts.
    pub installing: bool,
    pub caring: bool,
}

/// Why something is refused.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Taken {
    Web,
    Mac,
    Session,
    Updating,
    Caring,
}

impl Use<'_> {
    /// A host's test session: not a preview, not the agent's own capture.
    pub fn host_session(&self) -> bool {
        self.session.is_some_and(|s| !s.preview && !s.local)
    }

    /// The tester is being watched or recorded through the capture (a preview is neither).
    pub fn real_session(&self) -> bool {
        self.session.is_some_and(|s| !s.preview)
    }

    pub fn preview(&self) -> bool {
        self.session.is_some_and(|s| s.preview)
    }

    /// Watched from elsewhere without a paired host (CR35).
    pub fn watched(&self) -> bool {
        self.web || self.mac.is_some()
    }

    /// A session of any kind: what the energy mode may be changed for.
    pub fn in_a_session(&self) -> bool {
        self.watched() || self.host_session()
    }

    /// `here`'s `health.session`.
    pub fn session_for_health(&self) -> bool {
        self.watched() || self.real_session()
    }

    /// For whoever would restart, update or reset this computer.
    pub fn in_use(&self) -> bool {
        self.real_session() || self.recording || self.watched()
    }

    /// A lab Mac's session is on and `fp` is not its Mac.
    pub fn mac_holds_from(&self, fp: &str) -> bool {
        self.mac.is_some_and(|m| m != fp)
    }

    /// A host's session is running and it is not `fp`'s.
    pub fn session_of_another(&self, fp: &str) -> bool {
        self.host_session() && self.session.is_some_and(|s| s.host != fp)
    }

    /// Why the Mac on `fp` may only read now. Never said to the Mac whose session is running.
    pub fn held_elsewhere(&self, fp: &str) -> Option<Taken> {
        let why = if self.web {
            Taken::Web
        } else if self.mac_holds_from(fp) {
            Taken::Mac
        } else {
            return None;
        };
        let own = self.host_session() && !self.session_of_another(fp);
        (!own).then_some(why)
    }

    /// A command that would destroy something or end a recording, from a Mac (`web_asked` false) or the web session.
    pub fn command_refused(&self, web_asked: bool) -> Option<Taken> {
        if self.web && !web_asked {
            Some(Taken::Web)
        } else {
            self.mac.map(|_| Taken::Mac)
        }
    }

    /// A lab's request that stops things (LA7) is taken now.
    pub fn may_care(&self) -> bool {
        !(self.updating || self.installing || self.caring || self.in_use())
    }

    /// The web session may take the laptop: the agent's own capture is not in its way.
    pub fn may_web(&self) -> bool {
        !(self.session.is_some_and(|s| !s.local) || self.updating || self.installing || self.caring)
    }

    /// A host's `agent.update`: what is in the way, the first that counts.
    pub fn update_refused(&self) -> Option<Taken> {
        if self.session.is_some() || self.in_use() {
            Some(Taken::Session)
        } else if self.caring {
            Some(Taken::Caring)
        } else {
            None
        }
    }

    /// A host's session may be stored now (looked at again under the session lock).
    pub fn start_refused(&self) -> Option<Taken> {
        if self.web {
            Some(Taken::Web)
        } else if self.updating {
            Some(Taken::Updating)
        } else if self.caring {
            Some(Taken::Caring)
        } else {
            None
        }
    }

    /// The agent's own capture for a recording may not begin.
    pub fn no_new_capture(&self) -> bool {
        self.updating || self.caring
    }

    /// Finished recordings wait: uploading is only for when nothing else is on.
    pub fn uploads_wait(&self) -> bool {
        self.session.is_some() || self.recording || self.web || self.updating
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn s(local: bool, preview: bool, host: &str) -> Option<Session<'_>> {
        Some(Session { local, preview, host })
    }

    /// (host's session, preview, own capture, web, lab Mac, recording): what counts as what.
    #[test]
    fn what_each_use_counts_as() {
        let none = Use::default();
        let host = Use { session: s(false, false, "a"), ..none };
        let preview = Use { session: s(false, true, "a"), ..none };
        let own = Use { session: s(true, false, ""), recording: true, ..none };
        let web = Use { web: true, ..none };
        let mac = Use { mac: Some("b"), ..none };
        let row = |u: Use| [u.in_use(), u.in_a_session(), u.session_for_health(), u.watched(), u.uploads_wait(), u.may_web(), u.may_care()];
        let (y, n) = (true, false);
        assert_eq!(row(none), [n, n, n, n, n, y, y]);
        assert_eq!(row(host), [y, y, y, n, y, n, n]);
        assert_eq!(row(preview), [n, n, n, n, y, n, y]);
        assert_eq!(row(own), [y, n, y, n, y, y, n]);
        assert_eq!(row(web), [y, y, y, y, y, y, n]);
        // A lab Mac's grant alone holds no uploads and does not keep the web out: as it was; CR39 step 2 changes both.
        assert_eq!(row(mac), [y, y, y, y, n, y, n]);
    }

    #[test]
    fn an_update_or_a_request_under_way_keeps_new_things_out() {
        for u in [Use { updating: true, ..Default::default() }, Use { installing: true, ..Default::default() }, Use { caring: true, ..Default::default() }] {
            assert!(!u.may_web() && !u.may_care());
        }
        assert_eq!(Use { updating: true, caring: true, ..Default::default() }.start_refused(), Some(Taken::Updating));
        assert_eq!(Use { web: true, updating: true, ..Default::default() }.start_refused(), Some(Taken::Web));
        assert_eq!(Use { caring: true, ..Default::default() }.start_refused(), Some(Taken::Caring));
        assert!(Use { caring: true, ..Default::default() }.no_new_capture());
        assert_eq!(Use { caring: true, session: s(false, true, "a"), ..Default::default() }.update_refused(), Some(Taken::Session));
        assert_eq!(Use { caring: true, ..Default::default() }.update_refused(), Some(Taken::Caring));
        assert_eq!(Use::default().update_refused(), None);
    }

    #[test]
    fn whose_it_is() {
        let mine = Use { session: s(false, false, "a"), web: true, ..Default::default() };
        assert_eq!((mine.held_elsewhere("a"), mine.held_elsewhere("b")), (None, Some(Taken::Web)));
        let mac = Use { mac: Some("b"), ..Default::default() };
        assert_eq!((mac.held_elsewhere("b"), mac.held_elsewhere("a")), (None, Some(Taken::Mac)));
        assert!(mine.session_of_another("b") && !mine.session_of_another("a"));
        assert_eq!((mine.command_refused(false), mine.command_refused(true), mac.command_refused(true)), (Some(Taken::Web), None, Some(Taken::Mac)));
    }

    #[test]
    fn one_password_box_and_one_update_at_a_time() {
        let f = Flags::default();
        assert!(f.take_set_up() && !f.take_set_up());
        f.set_up_over();
        assert!(f.take_set_up());
        assert!(f.take_update() && !f.take_update() && f.updating());
        f.update_over();
        f.web_begins();
        assert!(f.web_ends() && !f.web_ends());
    }
}
