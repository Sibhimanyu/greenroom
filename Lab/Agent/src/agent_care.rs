//! Carrying out what a lab asks of this laptop (LA7, PROTOCOL.md 14; a child of `agent.rs`). Only six requests
//! exist (`care::Verb`). One is refused with `busy` while a session or an update runs, under the lock a session start
//! uses; its id is written down before anything is done; and every step goes through what the agent already has: the
//! power commands, the updater, and the helper's commands. App names are never logged.

use super::*;
use crate::care::{Ask, Doing, Reason, Report, Seen, State, Verb, LEFT_OPEN_MAX};
use crate::protocol::{CommandOutcome, CommandRequest, Preset};

/// A restart that has not happened after this long did not happen.
const RESTART_GRACE: Duration = Duration::from_secs(120);
const LOCK_LIMIT: Duration = Duration::from_secs(60);
const RESET_LIMIT: Duration = Duration::from_secs(5 * 60);
const CONFIRM_POLL: Duration = Duration::from_millis(100);

/// While held no session starts, and no other request or update is taken. Dropped, everything is as before.
pub(super) struct Claim {
    shared: Arc<Shared>,
    update: bool,
}

impl Drop for Claim {
    fn drop(&mut self) {
        let _session = self.shared.session.lock().unwrap();
        if self.update {
            self.shared.held.update_over();
        }
        self.shared.held.care_over();
    }
}

/// None while a session, a recording or an update runs. A preview is not a session, and is ended.
pub(super) fn claim(shared: &Arc<Shared>, update: bool) -> Option<Claim> {
    {
        let session = shared.session.lock().unwrap();
        let installing = shared.cfg.updater.as_ref().is_some_and(|u| u.busy());
        if !shared.usage(session.as_ref(), |u| usage::Use { installing, ..u }.may_care()) {
            return None;
        }
        shared.held.care_begins();
        if update {
            // Nothing else is updating: `may_care` said so under this lock.
            shared.held.take_update();
        }
    }
    if shared.preview_session() {
        shared.end_session(EndReason::Replaced);
    }
    Some(Claim { shared: shared.clone(), update })
}

/// The address this computer reaches the internet from. Nothing is sent: a UDP "connect" only picks the route.
fn own_address() -> Option<std::net::IpAddr> {
    let s = std::net::UdpSocket::bind("0.0.0.0:0").ok()?;
    s.connect("192.0.2.1:9").ok()?;
    Some(s.local_addr().ok()?.ip())
}

/// What `here` says of this computer. What it cannot know is left out.
pub(super) fn health(shared: &Shared) -> serde_json::Value {
    let mut health = serde_json::json!({ "session": shared.usage_now(|u| u.session_for_health()) });
    if let Some(p) = shared.permissions() {
        // A PC has a switch for the camera and the microphone only.
        health["permissions"] = if cfg!(windows) {
            serde_json::json!({ "camera": p.camera, "mic": p.mic })
        } else {
            serde_json::json!(p)
        };
    }
    if let Some(info) = shared.info.lock().unwrap().as_ref() {
        if let Some(v) = info.battery_percent {
            health["battery"] = v.into();
        }
        if let Some(v) = info.charging {
            health["charging"] = v.into();
        }
        if let Some(v) = info.disk_free_bytes {
            health["disk_free"] = v.into();
        }
        if let Some(v) = info.on_ac {
            health["on_battery"] = (!v).into();
        }
        if let Some(v) = info.screen_locked {
            health["locked"] = v.into();
        }
        if let Some(v) = info.display_asleep {
            health["screen"] = if v { "off" } else { "on" }.into();
        }
    }
    // Recordings not up yet (CR33), for the warning about the disk. Left out when there are none.
    let (count, bytes) = crate::upload::waiting_size(&shared.cfg.state.recordings_dir(), &shared.recorder);
    if count > 0 {
        health["waiting"] = serde_json::json!({ "count": count, "bytes": bytes });
    }
    // Nobody logged in: there is no helper to ask, and nothing is unlocked.
    if !shared.helper_connected() && console_is_root() {
        health["locked"] = true.into();
    }
    // The installed service says where a wake signal would find it.
    if shared.cfg.wake.is_some() {
        if let Some((_, mac)) = own_address().and_then(control::interface_of) {
            health["wake_mac"] = mac.into();
        }
    }
    health
}

fn flush(lab: &Arc<LabService>) -> impl std::future::Future<Output = ()> {
    let lab = lab.clone();
    async move {
        lab::off_runtime(move || lab.flush()).await;
    }
}

/// Finishes what was under way when the agent last stopped, then takes requests until it stops.
pub(super) async fn care_loop(shared: Arc<Shared>, lab: Arc<LabService>, mut asks: mpsc::UnboundedReceiver<(String, Ask)>, mut stop: watch::Receiver<bool>) {
    tokio::select! {
        _ = stop.changed() => return,
        _ = after_restart(&shared, &lab) => {}
    }
    loop {
        tokio::select! {
            _ = stop.changed() => return,
            Some((laptop, ask)) = asks.recv() => take(&shared, &lab, laptop, ask),
        }
    }
}

async fn after_restart(shared: &Arc<Shared>, lab: &Arc<LabService>) {
    let rolled_back = shared.cfg.updater.as_ref().is_some_and(|u| u.rolled_back());
    if rolled_back {
        lab.with_care(None, |l, _| l.set_update_failed(Reason::Start, lab.version()));
    }
    let Some(doing) = lab.with_care(None, |l, _| l.doing()).flatten() else { return };
    let report = if doing.verb == Verb::Update {
        // The new version is not done until it has confirmed itself: until then it may still be put back.
        while shared.cfg.updater.as_ref().is_some_and(|u| u.awaits_confirmation()) {
            tokio::time::sleep(CONFIRM_POLL).await;
        }
        if update::parse_version(lab.version()) > update::parse_version(&doing.from) {
            Report::new(&doing.id, State::Done, None)
        } else {
            lab.with_care(None, |l, _| l.set_update_failed(Reason::Start, lab.version()));
            Report::new(&doing.id, State::Failed, Some(Reason::Start))
        }
    } else if matches!(doing.verb, Verb::Restart | Verb::RestartAgent) {
        Report::new(&doing.id, State::Done, None)
    } else {
        // A lock, sleep or reset that was under way: it is not known that it finished.
        Report::new(&doing.id, State::Failed, Some(Reason::Other))
    };
    log(format!("care: {:?} finished after a restart: {:?}", doing.verb, report.state));
    lab.with_care(None, |l, _| l.finish(report, true));
    flush(lab).await;
}

/// `screen_on` and `wake` (LA15): they stop nothing, so a session or a recording does not hold them back.
fn reachable(shared: &Arc<Shared>, lab: &Arc<LabService>, laptop: String, ask: Ask, verb: Verb) {
    let (shared, lab) = (shared.clone(), lab.clone());
    log(format!("care: {verb:?}"));
    tokio::spawn(async move {
        let done = tokio::task::spawn_blocking(move || match verb {
            Verb::ScreenOn => {
                let runner = shared.cfg.power.clone().ok_or(Reason::NotInstalled)?;
                let command = control::power_command("power.display_wake").ok_or(Reason::Other)?;
                let ran = runner.0.lock().unwrap().run(&command);
                ran.is_ok_and(|o| o.success).then_some(()).ok_or(Reason::Other)
            }
            _ => {
                let send = shared.cfg.wake.clone().ok_or(Reason::NotInstalled)?;
                (send.0)(&crate::reach::magic(ask.mac.ok_or(Reason::Other)?)).map_err(|_| Reason::Other)
            }
        })
        .await
        .unwrap_or(Err(Reason::Other));
        let report = match done {
            Ok(()) => Report::new(&ask.id, State::Done, None),
            Err(reason) => Report::new(&ask.id, State::Failed, Some(reason)),
        };
        log(format!("care: {verb:?} {:?} {:?}", report.state, report.reason));
        lab.with_care(Some(&laptop), |l, _| l.finish(report, true));
        flush(&lab).await;
    });
}

/// Decides, without waiting for anything, whether a request is carried out, and writes that down.
fn take(shared: &Arc<Shared>, lab: &Arc<LabService>, laptop: String, ask: Ask) {
    let refused = |state: State, reason: Option<Reason>, remember: bool| {
        log(format!("care: refused ({state:?} {reason:?})"));
        lab.with_care(Some(&laptop), |l, _| l.finish(Report::new(&ask.id, state, reason), remember));
        tokio::spawn(flush(lab));
    };
    // Not this laptop any more: nothing is taken.
    match lab.with_care(Some(&laptop), |l, _| l.seen(&ask.id)) {
        None | Some(Seen::Running) => return,
        Some(Seen::Replayed) => {
            tokio::spawn(flush(lab));
            return;
        }
        Some(Seen::New) => {}
    }
    let Some(verb) = Verb::parse(&ask.name) else { return refused(State::Failed, Some(Reason::Unknown), true) };
    if matches!(verb, Verb::ScreenOn | Verb::Wake) {
        return reachable(shared, lab, laptop, ask, verb);
    }
    // A busy update waits on the server and comes again; anything else busy is dropped.
    let Some(claim) = claim(shared, verb == Verb::Update) else { return refused(State::Busy, None, verb != Verb::Update) };
    let cannot = match verb {
        Verb::Update | Verb::RestartAgent => shared.cfg.updater.is_none().then_some(Reason::NotInstalled),
        // Answered above.
        Verb::ScreenOn | Verb::Wake => None,
        Verb::Restart | Verb::Sleep => shared.cfg.power.is_none().then_some(Reason::NotInstalled),
        Verb::Lock | Verb::Reset => {
            let needed = if verb == Verb::Lock { "power.lock" } else { "test.prepare" };
            if !shared.helper_connected() {
                Some(Reason::NoHelper)
            } else {
                (!shared.capabilities().iter().any(|c| c == needed)).then_some(Reason::Other)
            }
        }
    };
    if cannot.is_some() {
        return refused(State::Failed, cannot, true);
    }
    let doing = Doing { id: ask.id.clone(), verb, from: lab.version().into() };
    match lab.with_care(Some(&laptop), |l, _| l.begin(doing)) {
        Some(Ok(())) => {}
        Some(Err(_)) => return refused(State::Failed, Some(Reason::Other), true),
        None => return,
    }
    log(format!("care: {verb:?}"));
    let (shared, lab) = (shared.clone(), lab.clone());
    tokio::spawn(async move {
        // `started` goes first: what follows may take the agent with it.
        flush(&lab).await;
        if lab.with_care(Some(&laptop), |_, _| ()).is_none() {
            return;
        }
        let outcome = carry_out(&shared, verb, claim).await;
        let report = match outcome {
            Outcome::Done(left_open) => Report { left_open, ..Report::new(&ask.id, State::Done, None) },
            Outcome::Failed(reason, left_open) => Report { left_open, ..Report::new(&ask.id, State::Failed, Some(reason)) },
            Outcome::Busy => Report::new(&ask.id, State::Busy, None),
        };
        if verb == Verb::Update && report.state == State::Failed {
            lab.with_care(Some(&laptop), |l, _| l.set_update_failed(report.reason.unwrap_or(Reason::Other), lab.version()));
        }
        log(format!("care: {verb:?} {:?} {:?}", report.state, report.reason));
        let remember = !(verb == Verb::Update && report.state == State::Busy);
        lab.with_care(Some(&laptop), |l, _| l.finish(report, remember));
        flush(&lab).await;
    });
}

enum Outcome {
    Done(Vec<String>),
    Failed(Reason, Vec<String>),
    Busy,
}

fn failed(reason: Reason) -> Outcome {
    Outcome::Failed(reason, Vec::new())
}

/// The power commands, the updater, or the helper. A restart only returns if it did not happen.
async fn carry_out(shared: &Arc<Shared>, verb: Verb, claim: Claim) -> Outcome {
    match verb {
        Verb::ScreenOn | Verb::Wake => failed(Reason::Other),
        Verb::Restart | Verb::Sleep => {
            let name = if verb == Verb::Restart { "power.restart" } else { "power.sleep" };
            let (Some(runner), Some(command)) = (shared.cfg.power.clone(), control::power_command(name)) else { return failed(Reason::NotInstalled) };
            let ran = tokio::task::spawn_blocking(move || runner.0.lock().unwrap().run(&command)).await;
            match ran {
                Ok(Ok(o)) if o.success && verb == Verb::Restart => never_returned(claim).await,
                Ok(Ok(o)) if o.success => Outcome::Done(Vec::new()),
                _ => failed(Reason::Other),
            }
        }
        Verb::RestartAgent => {
            let Some(env) = shared.cfg.updater.clone() else { return failed(Reason::NotInstalled) };
            match tokio::task::spawn_blocking(move || env.restart_agent()).await {
                Ok(Ok(())) => never_returned(claim).await,
                _ => failed(Reason::Other),
            }
        }
        Verb::Update => update_now(shared, claim).await,
        Verb::Lock => match ask_helper(shared, "power.lock", None, LOCK_LIMIT).await {
            Ok((o, _)) if o.ok => Outcome::Done(Vec::new()),
            Ok((o, _)) if o.code.as_deref() == Some("busy") => Outcome::Busy,
            Ok(_) => failed(Reason::Other),
            Err(reason) => failed(reason),
        },
        Verb::Reset => {
            // Unsaved work is left open, Downloads and everything else on disk are left alone.
            let preset = Preset { quit_apps: true, skip_unsaved: true, clear_clipboard: true, ..Default::default() };
            match ask_helper(shared, "test.prepare", Some(preset), RESET_LIMIT).await {
                Ok((o, left_open)) if o.ok => Outcome::Done(left_open),
                Ok((o, _)) if o.code.as_deref() == Some("busy") => Outcome::Busy,
                Ok((_, left_open)) => Outcome::Failed(Reason::Other, left_open),
                Err(reason) => failed(reason),
            }
        }
    }
}

/// Waits for the restart to end this process. Still here after `RESTART_GRACE`: it failed.
async fn never_returned(claim: Claim) -> Outcome {
    tokio::time::sleep(RESTART_GRACE).await;
    drop(claim);
    failed(Reason::Other)
}

/// The newest release, found as `grlab update` finds it, then the one update path with its checks and rollback.
async fn update_now(shared: &Arc<Shared>, claim: Claim) -> Outcome {
    let Some(env) = shared.cfg.updater.clone() else { return failed(Reason::NotInstalled) };
    let host = shared.clone();
    let ran = tokio::task::spawn_blocking(move || {
        let req = env.resolve(None).map_err(|_| Some(Reason::Download))?;
        if update::parse_version(&req.version) <= update::parse_version(&env.current_version) {
            return Err(Some(Reason::Newest));
        }
        let mut at = None;
        let result = env.apply(
            &req,
            &mut |step| {
                at = Some(step);
                *host.update_step.lock().unwrap() = Some(step);
                host.send_to_host(Message::AgentUpdateProgress { step: step.wire().into() });
            },
            &|| Ok(()),
        );
        *host.update_step.lock().unwrap() = None;
        // `grlab update` run by hand holds the lock: that is busy, not a failure.
        result.map_err(|why| (why != update::ALREADY).then(|| update_reason(at, &why)))
    })
    .await;
    match ran {
        // The new version takes over, and says how it went (`after_restart`).
        Ok(Ok(())) => never_returned(claim).await,
        Ok(Err(Some(reason))) => failed(reason),
        Ok(Err(None)) => Outcome::Busy,
        Err(_) => failed(Reason::Other),
    }
}

/// An update's failure as the lab knows it, by how far it got.
pub(super) fn update_reason(at: Option<update::Phase>, why: &str) -> Reason {
    match at {
        Some(update::Phase::Downloading) => Reason::Download,
        Some(update::Phase::Checking) if why == update::MISMATCH => Reason::Checksum,
        Some(update::Phase::Checking) if why == update::UNSIGNED => Reason::Signature,
        Some(update::Phase::Restarting) => Reason::Start,
        _ => Reason::Other,
    }
}

/// One command to the helper and its answer, with the apps a reset could not quit.
async fn ask_helper(shared: &Arc<Shared>, name: &str, preset: Option<Preset>, limit: Duration) -> Result<(CommandOutcome, Vec<String>), Reason> {
    let mut id = [0u8; 8];
    rand::RngCore::fill_bytes(&mut rand::rngs::OsRng, &mut id);
    let request_id = format!("care-{}", hex::encode(id));
    let (tx, mut rx) = mpsc::unbounded_channel();
    *shared.care_wait.lock().unwrap() = Some((request_id.clone(), tx));
    let req = CommandRequest { request_id, name: name.into(), preset, ..Default::default() };
    if !shared.send_to_helper(&ToHelper::Forward { message: Message::Command(Box::new(req)) }) {
        shared.care_wait.lock().unwrap().take();
        return Err(Reason::NoHelper);
    }
    let mut left_open = Vec::new();
    let answer = tokio::time::timeout(limit, async {
        while let Some(m) = rx.recv().await {
            match m {
                Message::TestProgress(p) if p.step == "quit_apps" && p.status != "ok" => {
                    let name = p.app.map(|a| lab::clean_name(&a)).filter(|a| !a.is_empty());
                    left_open.extend(name.filter(|_| left_open.len() < LEFT_OPEN_MAX));
                }
                Message::CommandResult(o) => return Ok(*o),
                _ => {}
            }
        }
        // The sender was dropped: the helper went away.
        Err(Reason::NoHelper)
    })
    .await;
    shared.care_wait.lock().unwrap().take();
    Ok((answer.map_err(|_| Reason::Other)??, left_open))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::update::Phase;

    #[test]
    fn an_updates_failure_is_named_by_how_far_it_got() {
        assert_eq!(update_reason(Some(Phase::Downloading), "x"), Reason::Download);
        assert_eq!(update_reason(Some(Phase::Checking), update::MISMATCH), Reason::Checksum);
        assert_eq!(update_reason(Some(Phase::Checking), "it does not run"), Reason::Other);
        assert_eq!(update_reason(Some(Phase::Installing), "x"), Reason::Other);
        assert_eq!(update_reason(Some(Phase::Restarting), "x"), Reason::Start);
        assert_eq!(update_reason(None, "x"), Reason::Other);
    }
}
