//! The set-up window's lab requests, from the helper (PROTOCOL.md 14; a child of `agent.rs`).
//!
//! The helper is whatever the person logged in runs, so nothing it says is believed: a yes to "Join <lab>?" and a
//! leave are carried out only after macOS has taken an administrator's password from the person (`admin_auth.rs`),
//! asked for by this service. A code is asked for and checked without one: that joins nothing. Nothing here logs a
//! code, an authorisation or a lab's name.

use super::*;
use crate::admin_auth::{external_form, AdminAction};
use crate::helper_ipc::{AuthForm, LabNews};
use crate::lab::{By, Trouble};

/// One password box or join at a time. Dropped, the next may start.
struct Busy(Arc<Shared>);

impl Busy {
    fn take(shared: &Arc<Shared>) -> Option<Busy> {
        (!shared.lab_busy.swap(true, Ordering::SeqCst)).then(|| Busy(shared.clone()))
    }
}

impl Drop for Busy {
    fn drop(&mut self) {
        self.0.lab_busy.store(false, Ordering::SeqCst);
    }
}

fn failed(what: &str, reason: &str) -> LabNews {
    LabNews { what: Some(what.into()), reason: Some(reason.into()), ..LabNews::of("failed") }
}

fn tell(shared: &Shared, news: LabNews) {
    shared.send_to_helper(&ToHelper::Lab(news));
}

fn state(lab: &LabService) -> LabNews {
    LabNews { lab: lab.membership().map(|m| m.lab), ..LabNews::of("state") }
}

/// Tells a window that watches about every join and leave, whoever made it.
pub(super) async fn watch_loop(shared: Arc<Shared>, lab: Arc<LabService>, mut stop: watch::Receiver<bool>) {
    let mut changes = lab.watch();
    loop {
        tokio::select! {
            _ = stop.changed() => return,
            changed = changes.changed() => if changed.is_err() { return },
        }
        if shared.lab_watched.load(Ordering::SeqCst) {
            tell(&shared, state(&lab));
        }
    }
}

/// One `lab.*` message of the helper's. Answers are `lab` messages; requests run off the reading of the socket.
pub(super) fn request(shared: &Arc<Shared>, message: FromHelper) {
    let what = match message {
        FromHelper::LabConfirm { .. } => "confirm",
        FromHelper::LabLeave { .. } => "leave",
        _ => "join",
    };
    // The control-room Mac never joins, and only a Mac has this window.
    let Some(lab) = shared.lab.clone().filter(|_| !shared.this_mac() && cfg!(target_os = "macos")) else {
        tell(shared, failed(what, Trouble::Unavailable.code()));
        return;
    };
    let shared = shared.clone();
    tokio::spawn(async move {
        match message {
            FromHelper::LabWatch {} => {
                shared.lab_watched.store(true, Ordering::SeqCst);
                tell(&shared, state(&lab));
            }
            FromHelper::LabJoin {} => join(&shared, lab).await,
            FromHelper::LabCheck {} => check(&shared, lab).await,
            FromHelper::LabCancel {} => {
                lab::off_runtime(move || lab.cancel_window()).await;
            }
            FromHelper::LabConfirm { yes, auth } => confirm(&shared, lab, yes, auth).await,
            FromHelper::LabLeave { auth } => leave(&shared, lab, auth).await,
            _ => {}
        }
    });
}

async fn join(shared: &Arc<Shared>, lab: Arc<LabService>) {
    let Some(_busy) = Busy::take(shared) else { return tell(shared, failed("join", Trouble::Busy.code())) };
    let name = shared.device_name();
    let news = match lab::off_runtime(move || lab.join_as(By::Window, &name, None)).await {
        Some(Ok(offer)) => match offer["already"].as_str() {
            Some(already) => LabNews { lab: Some(already.into()), ..LabNews::of("joined") },
            None => LabNews { code: offer["code"].as_str().map(str::to_string), expires_in_s: offer["expires_in_s"].as_u64(), ..LabNews::of("code") },
        },
        Some(Err(e)) => failed("join", e.code()),
        None => failed("join", "server"),
    };
    tell(shared, news);
}

async fn check(shared: &Arc<Shared>, lab: Arc<LabService>) {
    let Some(state) = lab::off_runtime(move || lab.joined_as(By::Window)).await else { return };
    let news = match state["state"].as_str() {
        Some("claimed") => LabNews { lab: state["lab"].as_str().map(str::to_string), ..LabNews::of("claimed") },
        Some("expired") => LabNews::of("expired"),
        _ => LabNews { trouble: Some(state["trouble"].as_bool().unwrap_or(false)), ..LabNews::of("waiting") },
    };
    tell(shared, news);
}

/// macOS's password box, off the runtime. No form, or a poor one, is a no.
async fn allowed(shared: &Arc<Shared>, auth: Option<AuthForm>, action: AdminAction, name: String) -> bool {
    let Some(form) = auth.and_then(|a| external_form(&a.0)) else { return false };
    let authorizer = shared.cfg.admin_auth.clone();
    lab::off_runtime(move || authorizer.allow(&form, action, &name)).await.unwrap_or(false)
}

async fn confirm(shared: &Arc<Shared>, lab: Arc<LabService>, yes: bool, auth: Option<AuthForm>) {
    let Some(_busy) = Busy::take(shared) else { return tell(shared, failed("confirm", Trouble::Busy.code())) };
    // Which join is asked about is fixed before the password: another one started meanwhile is not confirmed.
    let Some((serial, name)) = lab.question(By::Window) else { return tell(shared, failed("confirm", Trouble::Expired.code())) };
    if yes && !allowed(shared, auth, AdminAction::Join, name).await {
        return tell(shared, failed("confirm", "not_allowed"));
    }
    let news = match lab::off_runtime(move || lab.confirm_as(serial, yes)).await {
        Some(Ok(done)) if yes => LabNews { lab: done["lab"].as_str().map(str::to_string), ..LabNews::of("joined") },
        Some(Ok(_)) => LabNews::of("declined"),
        Some(Err(e)) => failed("confirm", e.code()),
        None => failed("confirm", "server"),
    };
    tell(shared, news);
}

async fn leave(shared: &Arc<Shared>, lab: Arc<LabService>, auth: AuthForm) {
    let Some(_busy) = Busy::take(shared) else { return tell(shared, failed("leave", Trouble::Busy.code())) };
    let Some(m) = lab.membership() else { return tell(shared, LabNews { told: Some(true), ..LabNews::of("left") }) };
    if !allowed(shared, Some(auth), AdminAction::Leave, m.lab).await {
        return tell(shared, failed("leave", "not_allowed"));
    }
    let news = match lab::off_runtime(move || lab.leave_laptop(&m.laptop)).await {
        Some(Ok(done)) => LabNews { told: Some(done["told"].as_bool().unwrap_or(false)), ..LabNews::of("left") },
        _ => failed("leave", "server"),
    };
    tell(shared, news);
}
