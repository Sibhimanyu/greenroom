//! The service's run entry (`grlab run --service` under the Service Control Manager): the same agent `run` as on
//! macOS, plus the session helper launcher.

use std::ffi::OsString;
use std::fs::OpenOptions;
use std::net::Ipv4Addr;
use std::os::windows::io::IntoRawHandle;
use std::sync::mpsc::{channel, Receiver, Sender};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::Duration;

use anyhow::{anyhow, Result};
use windows_service::service::{
    PowerEventParam, ServiceControl, ServiceControlAccept, ServiceExitCode, ServiceState, ServiceStatus, ServiceType,
};
use windows_service::service_control_handler::{self, ServiceControlHandlerResult};
use windows_service::{define_windows_service, service_dispatcher};
use windows_sys::Win32::System::Console::{SetStdHandle, STD_ERROR_HANDLE, STD_OUTPUT_HANDLE};

use super::session::{Event, Launcher};
use crate::agent::{self, AgentConfig};
use crate::commands::SystemRunner;
use crate::config::{self, StateDir, DEFAULT_PORT};
use crate::control::PowerRunner;
use crate::network::NetworkKeeper;
use crate::power::Notice;
use crate::service::{DEFAULT_HELPER, SERVICE_NAME};
use crate::transport::BindSpec;
use crate::update::UpdateEnv;

const LOG_LIMIT: u64 = 10 * 1024 * 1024;

static OPTIONS: OnceLock<(Option<String>, u16)> = OnceLock::new();

/// Hands this process to the Service Control Manager; returns when the service has stopped.
pub fn run(name: Option<String>, port: Option<u16>) -> Result<()> {
    let _ = OPTIONS.set((name, port.unwrap_or(DEFAULT_PORT)));
    service_dispatcher::start(SERVICE_NAME, ffi_service_main)
        .map_err(|e| anyhow!("--service is what the Windows service runs; use `grlab install` to set it up ({e})"))
}

define_windows_service!(ffi_service_main, service_main);

/// The service has no console: what is printed goes to the log file.
fn log_to_file() {
    let state = StateDir::service();
    let _ = std::fs::create_dir_all(&state.root);
    let path = state.log_file();
    crate::config::watch_log(path.clone());
    if std::fs::metadata(&path).is_ok_and(|m| m.len() > LOG_LIMIT) {
        let _ = std::fs::rename(&path, path.with_extension("log.old"));
    }
    if let Ok(file) = OpenOptions::new().create(true).append(true).open(&path) {
        let handle = file.into_raw_handle();
        // SAFETY: the handle stays open for the life of the process.
        unsafe {
            SetStdHandle(STD_ERROR_HANDLE, handle.cast());
            SetStdHandle(STD_OUTPUT_HANDLE, handle.cast());
        }
    }
}

fn service_main(_arguments: Vec<OsString>) {
    log_to_file();
    if let Err(e) = serve() {
        eprintln!("[grlab] service: {e}");
        // A non-zero exit so the recovery actions start it again.
        std::process::exit(1);
    }
}

enum Control {
    Stop,
}

fn serve() -> Result<()> {
    let (stop_tx, stop_rx): (Sender<Control>, Receiver<Control>) = channel();
    let (session_tx, session_rx) = channel::<Event>();
    let sessions = Arc::new(Mutex::new(session_tx.clone()));
    let power: Arc<OnceLock<Box<dyn Fn(Notice) + Send + Sync>>> = Default::default();
    let heard = power.clone();
    let handler = move |control| -> ServiceControlHandlerResult {
        match control {
            ServiceControl::Stop | ServiceControl::Shutdown => {
                let _ = stop_tx.send(Control::Stop);
                ServiceControlHandlerResult::NoError
            }
            ServiceControl::SessionChange(_) => {
                let _ = sessions.lock().unwrap().send(Event::SessionChanged);
                ServiceControlHandlerResult::NoError
            }
            // Answered only once the lab's server was told, or after a few seconds: the sleep is never refused.
            ServiceControl::PowerEvent(event) => {
                let notice = match event {
                    PowerEventParam::Suspend => Some(Notice::Sleeping),
                    PowerEventParam::ResumeAutomatic | PowerEventParam::ResumeSuspend => Some(Notice::Woke),
                    _ => None,
                };
                if let (Some(n), Some(on)) = (notice, heard.get()) {
                    on(n);
                }
                ServiceControlHandlerResult::NoError
            }
            ServiceControl::Interrogate => ServiceControlHandlerResult::NoError,
            _ => ServiceControlHandlerResult::NotImplemented,
        }
    };
    let status = service_control_handler::register(SERVICE_NAME, handler)?;
    let report = |state: ServiceState, accept: ServiceControlAccept, code: u32| {
        status.set_service_status(ServiceStatus {
            service_type: ServiceType::OWN_PROCESS,
            current_state: state,
            controls_accepted: accept,
            exit_code: ServiceExitCode::Win32(code),
            checkpoint: 0,
            wait_hint: Duration::from_secs(10),
            process_id: None,
        })
    };
    report(ServiceState::StartPending, ServiceControlAccept::empty(), 0)?;

    let state = StateDir::service();
    std::fs::create_dir_all(&state.root)?;
    if let Err(e) = super::protect_dir(&state.root) {
        eprintln!("[grlab] could not protect {}: {e}", state.root.display());
    }
    let (name, port) = OPTIONS.get().cloned().unwrap_or((None, DEFAULT_PORT));
    let pipe = config::service_helper_socket();
    let cfg = AgentConfig {
        state,
        bind: BindSpec { addr: (Ipv4Addr::UNSPECIFIED, port).into() },
        device_name: name,
        helper_socket: pipe.clone(),
        admin_socket: config::service_admin_socket(),
        helper_uid: 0,
        advertise: true,
        link_silence_limit: agent::DEFAULT_LINK_SILENCE,
        updater: Some(Arc::new(UpdateEnv::system(0))),
        power: Some(PowerRunner::new(SystemRunner)),
        energy: None,
        wake: Some(crate::reach::Sender(std::sync::Arc::new(crate::reach::broadcast))),
        network: Some(NetworkKeeper::system()),
        this_mac: None,
        lab: Some(Arc::new(crate::lab::LabClient::system())),
        admin_auth: std::sync::Arc::new(crate::admin_auth::SystemAuthorizer),
        // The Windows helper does not convert yet: takes stay unfinished until it does.
        record_tool: None,
        record_faults: Default::default(),
        live_bind: (Ipv4Addr::UNSPECIFIED, crate::live::PORT).into(),
        live_faults: Default::default(),
    };
    let runtime = tokio::runtime::Runtime::new()?;
    crate::awake::use_system(true);
    let running = runtime.block_on(agent::start(cfg))?;
    let _ = power.set(running.power_notices());
    eprintln!("[grlab] grlab {} listening on {}", env!("CARGO_PKG_VERSION"), running.local_addr);
    let launcher = Launcher::start(DEFAULT_HELPER.into(), pipe, session_tx, session_rx);
    report(ServiceState::Running, ServiceControlAccept::STOP | ServiceControlAccept::SHUTDOWN | ServiceControlAccept::SESSION_CHANGE | ServiceControlAccept::POWER_EVENT, 0)?;

    let _ = stop_rx.recv();
    eprintln!("[grlab] stopping");
    report(ServiceState::StopPending, ServiceControlAccept::empty(), 0)?;
    launcher.stop();
    runtime.block_on(running.shutdown());
    runtime.shutdown_timeout(Duration::from_secs(3));
    report(ServiceState::Stopped, ServiceControlAccept::empty(), 0)?;
    Ok(())
}
