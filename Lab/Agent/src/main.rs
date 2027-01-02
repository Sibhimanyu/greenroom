//! `grlab` command line. See README.md.

use std::io::{IsTerminal, Write};
use std::path::PathBuf;
use std::time::Duration;

use anyhow::{anyhow, bail, Result};
use clap::{Parser, Subcommand};

use labagent::agent::{self, AgentConfig};
use labagent::control::PowerRunner;
use labagent::config::{self, Policy, StateDir, DEFAULT_PORT};
use labagent::lab::LabClient;
use labagent::netlock;
use labagent::network::NetworkKeeper;
use labagent::service::{self, InstallOptions};
use labagent::commands::{CommandRunner, SystemRunner};
use labagent::protocol::Permissions;
use labagent::record::{Command, StartRequest, Want};
use labagent::transport::BindSpec;
use labagent::update::UpdateEnv;

#[derive(Parser)]
#[command(name = "grlab", version, about = "Greenroom Lab tester-device agent")]
struct Cli {
    /// Use this folder for state and sockets (identity, trust store, device id) instead of the service's.
    #[arg(long, global = true, value_name = "DIR")]
    state_dir: Option<PathBuf>,
    /// Use ~/Library/Application Support/Greenroom Lab Agent/ instead of the system service's folder.
    #[arg(long, global = true)]
    user: bool,
    #[command(subcommand)]
    command: Cmd,
}

#[derive(Subcommand)]
enum Cmd {
    /// Install the LaunchDaemon (service) and LaunchAgent (session helper). Needs sudo.
    Install {
        /// Print the plists and every command instead of doing anything.
        #[arg(long)]
        dry_run: bool,
        /// The device's display name (default: this Mac's name).
        #[arg(long)]
        name: Option<String>,
        /// Where the Swift session helper executable will be.
        #[arg(long, default_value = service::DEFAULT_HELPER)]
        helper_path: PathBuf,
        /// The logged-in user's uid (default: whoever owns /dev/console).
        #[arg(long)]
        console_uid: Option<u32>,
        /// The grlab binary to install (default: this one).
        #[arg(long)]
        source_binary: Option<PathBuf>,
    },
    /// Stop the agent and remove both launch jobs and the installed files. Needs sudo.
    Uninstall {
        #[arg(long)]
        dry_run: bool,
        /// Also delete the identity, trust store and logs (hosts must pair again).
        #[arg(long)]
        purge: bool,
        #[arg(long)]
        console_uid: Option<u32>,
    },
    /// Open a 5-minute pairing window and print the 6-digit code.
    Pair,
    /// Show the agent's state: pairing, hosts, helper, session.
    Status,
    /// Open the "Allow Greenroom Lab on this Mac" window on this screen (when permissions are missing).
    Setup,
    /// Show the lab's policy settings (the `config` file). The service's file needs sudo to read.
    Config,
    /// Forget a paired host (by name, id or fingerprint); its key stops working at once.
    Unpair { host: String },
    /// Join a lab: shows a code for one of its admins to type. Needs sudo (an administrator on Windows).
    Join {
        /// Development builds only: another lab server.
        #[cfg(debug_assertions)]
        #[arg(long, hide = true)]
        server: Option<String>,
    },
    /// Leave the lab this computer is in. Needs sudo (an administrator on Windows).
    Leave,
    /// Record to this computer's disk, and look after what is there. Needs sudo (an administrator on Windows).
    #[command(subcommand)]
    Record(RecordCmd),
    /// Print the end of the agent's log.
    Logs {
        #[arg(short, default_value_t = 100)]
        n: usize,
    },
    /// Replace the installed agent with a newer release (the newest by default). Needs sudo.
    Update {
        #[arg(long, value_name = "X.Y.Z")]
        version: Option<String>,
        /// Print what would be done. Reads GitHub, changes nothing.
        #[arg(long)]
        dry_run: bool,
    },
    /// Internal: what the rollback watchdog runs after an update.
    #[command(hide = true)]
    UpdateWatch {
        #[arg(long)]
        console_uid: u32,
    },
    /// Internal: swaps in a staged update once the service has stopped.
    #[cfg(windows)]
    #[command(hide = true)]
    UpdateApply,
    /// Internal: restarts the Windows service, when the lab asks for the agent to be restarted.
    #[cfg(windows)]
    #[command(hide = true)]
    RestartService {
        #[arg(long)]
        detach: bool,
    },
    /// Run the agent in this process (what the LaunchDaemon runs).
    Run {
        /// Run as the installed system service (root): listens on the network, Bonjour.
        #[arg(long, conflicts_with = "loopback")]
        service: bool,
        /// Development: listen on 127.0.0.1, no Bonjour.
        #[arg(long)]
        loopback: bool,
        /// Greenroom Lab's "This Mac" (macOS): loopback only, one trusted host, no pairing; prints a `ready` line of
        /// JSON and ends when its input closes. Needs --state-dir and --trust-host.
        #[arg(long, conflicts_with_all = ["service", "loopback"], requires = "trust_host")]
        this_mac: bool,
        /// With --this-mac: a JSON file `{"fingerprint","id","name"}` of the only host to trust.
        #[arg(long, value_name = "FILE")]
        trust_host: Option<PathBuf>,
        #[arg(long)]
        port: Option<u16>,
        #[arg(long)]
        name: Option<String>,
        #[arg(long)]
        console_uid: Option<u32>,
    },
}

#[derive(Subcommand)]
enum RecordCmd {
    /// Start a take.
    Start {
        #[arg(long)]
        take: u32,
        #[arg(long, default_value = "local")]
        session: String,
        /// The take's title.
        #[arg(long)]
        name: Option<String>,
        #[arg(long)]
        no_screen: bool,
        #[arg(long)]
        no_camera: bool,
        #[arg(long)]
        no_mic: bool,
        #[arg(long)]
        no_sound: bool,
    },
    Pause,
    Resume,
    /// Stop and finish the take.
    Stop,
    /// What is being recorded or finished.
    State,
    /// The takes on this computer.
    List,
    /// Delete one take for good.
    Delete {
        #[arg(long, default_value = "local")]
        session: String,
        #[arg(long)]
        take: u32,
    },
    /// Try again to finish takes a crash or a full disk left.
    Finish,
}

impl RecordCmd {
    fn command(&self) -> Command {
        match self {
            RecordCmd::Start { take, session, name, no_screen, no_camera, no_mic, no_sound } => Command::Start(StartRequest {
                session: session.clone(),
                take: *take,
                name: name.clone(),
                want: Want { screen: !no_screen, camera: !no_camera, mic: !no_mic, sound: !no_sound },
            }),
            RecordCmd::Pause => Command::Pause,
            RecordCmd::Resume => Command::Resume,
            RecordCmd::Stop => Command::Stop,
            RecordCmd::State => Command::State,
            RecordCmd::List => Command::List,
            RecordCmd::Delete { session, take } => Command::Delete { session: session.clone(), take: *take },
            RecordCmd::Finish => Command::Finish,
        }
    }
}

/// The installed session helper, which converts sound and takes thumbnails.
fn media_tool() -> Option<PathBuf> {
    Some(PathBuf::from(service::DEFAULT_HELPER)).filter(|p| p.is_file())
}

struct Target {
    state: StateDir,
    admin_socket: PathBuf,
    helper_socket: PathBuf,
}

fn target(cli: &Cli) -> Target {
    if let Some(d) = &cli.state_dir {
        let s = StateDir::new(d);
        return Target { admin_socket: s.admin_socket(), helper_socket: s.helper_socket(), state: s };
    }
    if cli.user {
        let s = StateDir::user();
        return Target { admin_socket: s.admin_socket(), helper_socket: s.helper_socket(), state: s };
    }
    Target { state: StateDir::service(), admin_socket: config::service_admin_socket(), helper_socket: config::service_helper_socket() }
}

fn is_root() -> bool {
    labagent::helper_ipc::current_uid() == 0
}

#[cfg(unix)]
const NEEDS_ROOT: &str = "this needs root: run it with sudo";
#[cfg(windows)]
const NEEDS_ROOT: &str = "this needs an administrator: run it in an administrator PowerShell";
#[cfg(unix)]
const COMPUTER: &str = "Mac";
#[cfg(windows)]
const COMPUTER: &str = "PC";

/// What a person at a terminal sees on top of the plain words: the check mark, and green. Piped or captured output
/// (install.sh, the tests) is the plain words alone.
#[derive(Clone, Copy)]
struct Look {
    terminal: bool,
    colour: bool,
}

impl Look {
    fn stdout() -> Look {
        let terminal = std::io::stdout().is_terminal();
        Look::new(terminal, std::env::var_os("NO_COLOR").is_some_and(|v| !v.is_empty()), std::env::var_os("TERM").is_some_and(|v| v == "dumb"))
    }

    fn new(terminal: bool, no_color: bool, dumb: bool) -> Look {
        // The older Windows console does not read ANSI colour.
        Look { terminal, colour: terminal && !no_color && !dumb && cfg!(unix) }
    }

    fn green(&self, text: &str) -> String {
        if self.colour { format!("\x1b[32m{text}\x1b[0m") } else { text.to_string() }
    }

    /// A line that says something worked.
    fn ok(&self, text: &str) -> String {
        if self.terminal { format!("{} {text}", self.green("\u{2713}")) } else { text.to_string() }
    }

    /// One line of the permission list.
    fn permission(&self, line: &str) -> String {
        match (self.terminal, line.contains("NOT allowed")) {
            (false, _) => format!("  {line}"),
            (true, false) => format!("  {} {line}", self.green("\u{2713}")),
            (true, true) => format!("  \u{2013} {line}"),
        }
    }

    /// An empty line, to give a person's eye some room.
    fn gap(&self) {
        if self.terminal {
            println!();
        }
    }
}

#[tokio::main]
async fn main() {
    if let Err(e) = real_main().await {
        eprintln!("grlab: {e}");
        std::process::exit(1);
    }
}

async fn real_main() -> Result<()> {
    let cli = Cli::parse();
    let t = target(&cli);
    match &cli.command {
        Cmd::Install { dry_run, name, helper_path, console_uid, source_binary } => {
            let source_binary = source_binary.clone().map(Ok).unwrap_or_else(std::env::current_exe)?;
            let opts = InstallOptions {
                helper_bundle_source: service::bundled_helper_next_to(&source_binary),
                source_binary,
                helper_path: helper_path.clone(),
                console_uid: console_uid.unwrap_or_else(service::console_uid),
                device_name: name.clone(),
            };
            if !*dry_run && !opts.helper_path.exists() && opts.helper_bundle_source.is_none() {
                eprintln!("warning: the session helper is not at {} yet. Put GreenroomLabHelper.app there (the install script does) or the screen, camera and mic will not stream.", opts.helper_path.display());
            }
            let steps = service::install_plan(&opts);
            if !*dry_run {
                agent::refuse_while_recording(&config::service_admin_socket()).await.map_err(|e| anyhow!(e))?;
            }
            run_steps(&steps, *dry_run)
        }
        Cmd::Uninstall { dry_run, purge, console_uid } => {
            let steps = service::uninstall_plan(console_uid.unwrap_or_else(service::console_uid), *purge);
            if !*dry_run {
                agent::refuse_while_recording(&config::service_admin_socket()).await.map_err(|e| anyhow!(e))?;
            }
            // Before the service stops. A lab that cannot be told does not stop the uninstall.
            if !*dry_run && is_root() {
                match agent::leave_before_uninstall(&config::service_admin_socket(), agent::UNINSTALL_LEAVE_LIMIT).await {
                    Some((lab, true)) => println!("Left {lab}."),
                    Some((lab, false)) => println!("{lab} could not be told: remove this {COMPUTER} on its Laptops page."),
                    None => {}
                }
            }
            run_steps(&steps, *dry_run)
        }
        Cmd::Update { version, dry_run } => {
            let env = UpdateEnv::system(service::console_uid());
            if !*dry_run && !is_root() {
                bail!("{NEEDS_ROOT} (or add --dry-run to see what it would do)");
            }
            let req = env.resolve(version.as_deref()).map_err(|e| anyhow!(e))?;
            if version.is_none() && labagent::update::parse_version(&req.version) <= labagent::update::parse_version(&env.current_version) {
                println!("{}", Look::stdout().ok(&format!("grlab {} is up to date (newest release: {}).", env.current_version, req.version)));
                return Ok(());
            }
            env.check(&req).map_err(|e| anyhow!(e))?;
            if *dry_run {
                for line in env.describe(&req) {
                    println!("[dry-run] {line}");
                }
                return Ok(());
            }
            // A service that is not running has no session to protect.
            let admin = t.admin_socket.clone();
            let handle = tokio::runtime::Handle::current();
            let idle = move || -> Result<(), String> {
                let busy = handle
                    .block_on(agent::admin_request(&admin, "status", None))
                    .ok()
                    .and_then(|r| r.data)
                    .is_some_and(|d| in_use(&d));
                if busy { Err("A session, a recording or another update is running on this device. Try again when it ends.".into()) } else { Ok(()) }
            };
            tokio::task::spawn_blocking(move || {
                idle()?;
                env.apply(&req, &mut |step| println!("{} ...", step.wire()), &idle).map(|()| req.version)
            })
            .await?
            .map(|v| println!("{}", Look::stdout().ok(&format!("Updated to {v}. It confirms itself within {} s, or the old version is put back.", labagent::update::WATCH_WINDOW.as_secs()))))
            .map_err(|e| anyhow!(e))
        }
        #[cfg(windows)]
        Cmd::UpdateApply => {
            if !is_root() {
                bail!("{NEEDS_ROOT}");
            }
            let env = UpdateEnv::system(0);
            tokio::task::spawn_blocking(move || env.update_apply()).await?;
            Ok(())
        }
        #[cfg(windows)]
        Cmd::RestartService { detach } => {
            if !is_root() {
                bail!("{NEEDS_ROOT}");
            }
            let env = UpdateEnv::system(0);
            let detach = *detach;
            tokio::task::spawn_blocking(move || env.restart_service(detach)).await?.map_err(|e| anyhow!(e))
        }
        Cmd::UpdateWatch { console_uid } => {
            if !is_root() {
                bail!("{NEEDS_ROOT}");
            }
            let env = UpdateEnv::system(*console_uid);
            tokio::task::spawn_blocking(move || env.watch()).await?;
            Ok(())
        }
        Cmd::Pair => {
            let r = agent::admin_request(&t.admin_socket, "pair.open", None).await?;
            let d = ok_data(r)?;
            let look = Look::stdout();
            look.gap();
            // The code stays the last word of this line (the tests read it there).
            println!("Pairing code for {}: {}", d["name"].as_str().unwrap_or("this device"), look.green(d["code"].as_str().unwrap_or("?")));
            look.gap();
            println!("In Greenroom Lab, press + Add machine, then Pair next to this {COMPUTER}, and type the code within {} minutes. Three wrong tries close the window.", d["expires_in_s"].as_u64().unwrap_or(300) / 60);
            let before = hosts(&ok_data(agent::admin_request(&t.admin_socket, "status", None).await?)?);
            loop {
                tokio::time::sleep(Duration::from_secs(1)).await;
                let s = ok_data(agent::admin_request(&t.admin_socket, "status", None).await?)?;
                if hosts(&s) > before {
                    println!("{}", look.ok("Paired."));
                    return Ok(());
                }
                if !s["pairing"]["open"].as_bool().unwrap_or(false) {
                    bail!("the pairing window closed without a new host. Run `grlab pair` again for a new code");
                }
            }
        }
        Cmd::Status => {
            let s = ok_data(agent::admin_request(&t.admin_socket, "status", None).await?)?;
            print_status(&s);
            Ok(())
        }
        Cmd::Setup => {
            // With sudo, ask the agent (it asks the helper). Without it the admin socket is closed to us, so the helper
            // app itself posts the request to the running helper in this login session.
            match agent::admin_request(&t.admin_socket, "setup.show", None).await {
                Ok(r) => {
                    let d = ok_data(r)?;
                    let allowed = serde_json::from_value::<Permissions>(d["permissions"].clone()).ok();
                    if allowed.is_some_and(|p| p.summary().iter().all(|l| l.ends_with(" allowed") && !l.contains("NOT"))) {
                        println!("{}", Look::stdout().ok("Everything is already allowed."));
                    } else {
                        println!("The setup window is open on this Mac's screen.");
                    }
                    Ok(())
                }
                Err(e) => {
                    // The Windows helper takes no requests from the command line.
                    if cfg!(windows) || is_root() || !std::path::Path::new(service::DEFAULT_HELPER).exists() {
                        return Err(e);
                    }
                    let ok = std::process::Command::new(service::DEFAULT_HELPER).arg("--show-setup").status()?.success();
                    if !ok {
                        return Err(e);
                    }
                    // The Mac's window opens whenever a person asks; Windows takes no such request.
                    println!("Asked the helper to open the setup window.");
                    Ok(())
                }
            }
        }
        Cmd::Config => {
            let path = t.state.config_file();
            let text = match std::fs::read_to_string(&path) {
                Ok(text) => text,
                Err(e) if e.kind() == std::io::ErrorKind::NotFound => String::new(),
                #[cfg(unix)]
                Err(e) => bail!("cannot read {}: {e} (try sudo)", path.display()),
                #[cfg(windows)]
                Err(e) => bail!("cannot read {}: {e} ({NEEDS_ROOT})", path.display()),
            };
            let p = Policy::parse(&text);
            println!("File                    {}{}", path.display(), if text.is_empty() { " (not there: defaults)" } else { "" });
            println!("keep_network_on         {}", p.keep_network_on);
            println!("lock_network            {}", p.lock_network);
            println!("resume_after_user_stop  {}", p.resume_after_user_stop);
            match netlock::LockRecord::load(&t.state).lab {
                Some(lab) => println!("lab network             {}", lab.name()),
                None => println!("lab network             none yet"),
            }
            Ok(())
        }
        Cmd::Unpair { host } => {
            let d = ok_data(agent::admin_request(&t.admin_socket, "unpair", Some(host)).await?)?;
            println!("{}", Look::stdout().ok(&format!("Unpaired: {}", d["removed"])));
            Ok(())
        }
        #[cfg(debug_assertions)]
        Cmd::Join { server } => join(&cli, &t, server.as_deref()).await,
        #[cfg(not(debug_assertions))]
        Cmd::Join {} => join(&cli, &t, None).await,
        Cmd::Leave => {
            administrator(&cli)?;
            let d = ok_data(agent::admin_request(&t.admin_socket, "lab.leave", None).await?)?;
            match d["lab"].as_str() {
                None => println!("This {COMPUTER} is not in a lab."),
                Some(lab) => {
                    println!("{}", Look::stdout().ok(&format!("This {COMPUTER} has left {lab}.")));
                    if !d["told"].as_bool().unwrap_or(false) {
                        println!("The lab's server could not be told, so remove this {COMPUTER} on the lab's Laptops page too.");
                    }
                }
            }
            Ok(())
        }
        Cmd::Record(ref record) => {
            let d = ok_data(agent::admin_ask(&t.admin_socket, serde_json::to_value(record.command())?).await?)?;
            println!("{}", serde_json::to_string_pretty(&d)?);
            Ok(())
        }
        Cmd::Logs { n } => {
            let path = [PathBuf::from(config::SERVICE_LOG), t.state.log_file()].into_iter().find(|p| p.exists()).ok_or_else(|| anyhow!("no log file yet"))?;
            let text = std::fs::read_to_string(&path)?;
            let lines: Vec<&str> = text.lines().collect();
            for l in &lines[lines.len().saturating_sub(*n)..] {
                println!("{l}");
            }
            Ok(())
        }
        Cmd::Run { this_mac: true, trust_host, port, name, .. } => run_this_mac(&cli, t, trust_host.as_deref(), *port, name.clone()).await,
        Cmd::Run { service, loopback, port, name, console_uid, trust_host, .. } => {
            // Not left to clap: a flag that is off still counts as given to its `requires`.
            if trust_host.is_some() {
                bail!("--trust-host is only for --this-mac");
            }
            // The Windows service answers to the Service Control Manager, which runs the same agent from there.
            #[cfg(windows)]
            if *service {
                return tokio::task::block_in_place(|| labagent::win::host::run(name.clone(), *port));
            }
            let cfg = if *service {
                AgentConfig {
                    state: StateDir::service(),
                    bind: BindSpec { addr: (std::net::Ipv4Addr::UNSPECIFIED, port.unwrap_or(DEFAULT_PORT)).into() },
                    device_name: name.clone(),
                    helper_socket: config::service_helper_socket(),
                    admin_socket: config::service_admin_socket(),
                    helper_uid: console_uid.unwrap_or_else(service::console_uid),
                    advertise: true,
                    link_silence_limit: agent::DEFAULT_LINK_SILENCE,
                    updater: Some(std::sync::Arc::new(UpdateEnv::system(console_uid.unwrap_or_else(service::console_uid)))),
                    // Only the root service may sleep or restart this Mac.
                    power: (labagent::helper_ipc::current_uid() == 0).then(|| PowerRunner::new(SystemRunner)),
                    energy: (cfg!(target_os = "macos") && labagent::helper_ipc::current_uid() == 0).then(|| PowerRunner::new(SystemRunner)),
                    wake: (labagent::helper_ipc::current_uid() == 0).then(|| labagent::reach::Sender(std::sync::Arc::new(labagent::reach::broadcast))),
                    network: (labagent::helper_ipc::current_uid() == 0).then(NetworkKeeper::system),
                    this_mac: None,
                    lab: Some(std::sync::Arc::new(LabClient::system())),
                    admin_auth: std::sync::Arc::new(labagent::admin_auth::SystemAuthorizer),
                    record_tool: media_tool(),
                    record_faults: Default::default(),
                    live_bind: (std::net::Ipv4Addr::UNSPECIFIED, labagent::live::PORT).into(),
                    live_faults: Default::default(),
                }
            } else if *loopback {
                let mut c = AgentConfig::loopback(t.state);
                c.bind.addr.set_port(port.unwrap_or(DEFAULT_PORT));
                c.helper_socket = t.helper_socket;
                c.admin_socket = t.admin_socket;
                c.device_name = name.clone();
                c.lab = Some(std::sync::Arc::new(LabClient::system()));
                c.record_tool = std::env::var_os("GRLAB_MEDIA_TOOL").map(PathBuf::from).or_else(media_tool);
                // Debug builds on loopback only: a stand-in for Zoho's upload hosts (`Lab/scripts/joint.sh`).
                #[cfg(debug_assertions)]
                if let Ok(zoho) = std::env::var("GRLAB_TEST_ZOHO") {
                    let _ = c.record_faults.zoho.set(zoho);
                }
                c
            } else {
                bail!("choose --service (installed daemon) or --loopback (development)");
            };
            if *service && !is_root() {
                bail!("--service needs root (use sudo)");
            }
            // A laptop that updated gets the opener too: its install did not write one.
            #[cfg(target_os = "macos")]
            if *service && std::path::Path::new(service::DEFAULT_HELPER).exists() {
                if let Err(e) = service::write_opener(std::path::Path::new(service::OPENER_APP), service::DEFAULT_HELPER) {
                    eprintln!("[grlab] could not write {}: {e}", service::OPENER_APP);
                }
            }
            labagent::awake::use_system(*service);
            if *service {
                config::watch_log(PathBuf::from(config::SERVICE_LOG));
            }
            // Listened for from before the agent is up: launchd's SIGTERM stops it as Ctrl-C does.
            let stop = stop_signal()?;
            let running = agent::start(cfg.clone()).await?;
            // Only the installed service says that this computer sleeps.
            #[cfg(target_os = "macos")]
            if *service && !labagent::power::watch(running.power_notices()) {
                eprintln!("[grlab] could not watch for sleep");
            }
            println!("grlab {} listening on {}", env!("CARGO_PKG_VERSION"), running.local_addr);
            // The service's output is its log, which holds no names.
            let name = if *service { String::new() } else { format!(" \"{}\"", running.device_name) };
            println!("device {}{name}  fingerprint {}", running.device_id, running.fingerprint);
            println!("helper socket {}", cfg.helper_socket.display());
            println!("admin socket  {}  (grlab pair|status|unpair)", cfg.admin_socket.display());
            stop.await;
            println!("stopping");
            running.shutdown().await;
            Ok(())
        }
    }
}

/// Ctrl-C, or SIGTERM, which `launchctl` sends to stop the service. Listens from the moment it is called.
fn stop_signal() -> Result<impl std::future::Future<Output = ()>> {
    #[cfg(unix)]
    let mut term = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate())?;
    Ok(async move {
        #[cfg(unix)]
        tokio::select! {
            _ = tokio::signal::ctrl_c() => {}
            _ = term.recv() => {}
        }
        #[cfg(not(unix))]
        let _ = tokio::signal::ctrl_c().await;
    })
}

/// `run --this-mac` (spec R54). The only line on stdout is the `ready` one. Ends when stdin does, so that it never
/// outlives the Lab that started it, a crash included.
async fn run_this_mac(cli: &Cli, t: Target, trust_host: Option<&std::path::Path>, port: Option<u16>, name: Option<String>) -> Result<()> {
    if !cfg!(target_os = "macos") {
        bail!("--this-mac is for macOS");
    }
    // Never the service's or a person's own folder by default.
    if cli.state_dir.is_none() {
        bail!("--this-mac needs --state-dir");
    }
    let trust_host = trust_host.ok_or_else(|| anyhow!("--this-mac needs --trust-host FILE"))?;
    let text = std::fs::read_to_string(trust_host).map_err(|e| anyhow!("cannot read {}: {e}", trust_host.display()))?;
    let host = labagent::this_mac::parse_trust_host(&text).map_err(|e| anyhow!("{}: {e}", trust_host.display()))?;
    let mut cfg = AgentConfig::loopback(t.state);
    cfg.bind.addr.set_port(port.unwrap_or(0));
    cfg.helper_socket = t.helper_socket;
    cfg.admin_socket = t.admin_socket;
    cfg.device_name = name;
    cfg.this_mac = Some(host);
    let helper_socket = cfg.helper_socket.clone();
    labagent::awake::use_system(false);
    let running = agent::start(cfg).await?;
    let ready = labagent::this_mac::ready_line(running.local_addr.port(), &running.device_id, &running.fingerprint, &helper_socket.to_string_lossy());
    let mut out = std::io::stdout();
    writeln!(out, "{ready}")?;
    out.flush()?;
    let (closed_tx, closed) = tokio::sync::oneshot::channel();
    // A plain thread: a read that never returns must not hold up the runtime's shutdown.
    std::thread::spawn(move || {
        let mut buf = [0u8; 256];
        let mut input = std::io::stdin().lock();
        loop {
            match std::io::Read::read(&mut input, &mut buf) {
                Ok(0) => break,
                Err(e) if e.kind() != std::io::ErrorKind::Interrupted => break,
                _ => {}
            }
        }
        let _ = closed_tx.send(());
    });
    tokio::select! {
        _ = closed => {}
        _ = stop_signal()? => {}
    }
    running.shutdown().await;
    Ok(())
}

/// `join` and `leave` are an administrator's. A development build working on a folder of its own is the exception.
fn administrator(cli: &Cli) -> Result<()> {
    let own_folder = cfg!(debug_assertions) && (cli.state_dir.is_some() || cli.user);
    if !own_folder && !is_root() {
        bail!("{NEEDS_ROOT}");
    }
    Ok(())
}

/// How often `join` asks whether the code has been typed (LA5).
const JOIN_POLL: Duration = Duration::from_secs(3);

/// The next thing that happens while `join` waits for `what`: its result, or Ctrl-C.
async fn unless_stopped<T>(stop: &mut tokio::sync::oneshot::Receiver<()>, what: impl std::future::Future<Output = T>) -> Option<T> {
    tokio::select! {
        biased;
        _ = stop => None,
        r = what => Some(r),
    }
}

async fn join(cli: &Cli, t: &Target, server: Option<&str>) -> Result<()> {
    administrator(cli)?;
    let (stop_tx, mut stop) = tokio::sync::oneshot::channel();
    tokio::spawn(async move {
        if tokio::signal::ctrl_c().await.is_ok() {
            let _ = stop_tx.send(());
        }
    });
    let stopped = || -> ! {
        println!("\nStopped. This {COMPUTER} did not join a lab.");
        std::process::exit(130);
    };
    let look = Look::stdout();
    let socket = &t.admin_socket;
    let ask = |request: serde_json::Value| async move { ok_data(agent::admin_ask(socket, request).await?) };

    let Some(offer) = unless_stopped(&mut stop, ask(serde_json::json!({ "cmd": "lab.join", "server": server }))).await else { stopped() };
    let offer = offer?;
    if let Some(lab) = offer["already"].as_str() {
        println!("This {COMPUTER} is already in {lab}. Nothing changed. To move it, run `{}` first.", as_admin("grlab leave"));
        return Ok(());
    }
    let seconds = offer["expires_in_s"].as_u64().unwrap_or(600);
    look.gap();
    println!("Code for the lab: {}", look.green(offer["code"].as_str().unwrap_or("?")));
    look.gap();
    println!("On the lab's Laptops page, press Add laptop and type this code within {} minutes. Ctrl-C stops.", seconds.div_ceil(60));
    std::io::stdout().flush()?;
    let again = as_admin("grlab join");
    let expired = || anyhow!("the code ran out before this {COMPUTER} joined. Run `{again}` for a new one");
    let mut deadline = tokio::time::Instant::now() + labagent::lab::CODE_LIFE;

    let mut said_trouble = false;
    let lab = loop {
        let Some(()) = unless_stopped(&mut stop, tokio::time::sleep(JOIN_POLL)).await else { stopped() };
        let Some(state) = unless_stopped(&mut stop, ask(serde_json::json!({ "cmd": "lab.joined" }))).await else { stopped() };
        let state = state?;
        match state["state"].as_str() {
            Some("claimed") => break state["lab"].as_str().unwrap_or_default().to_string(),
            Some("expired") => return Err(expired()),
            _ => {}
        }
        if state["trouble"].as_bool().unwrap_or(false) && !said_trouble {
            said_trouble = true;
            println!("The lab's server is not answering. Still trying.");
        }
        if tokio::time::Instant::now() >= deadline {
            return Err(expired());
        }
    };

    // Ten more minutes from when the code was typed, as the server counts.
    deadline = tokio::time::Instant::now() + labagent::lab::CODE_LIFE;
    // A thread of its own: a read that never returns must not hold up leaving.
    let (line_tx, mut lines) = tokio::sync::mpsc::unbounded_channel::<String>();
    std::thread::spawn(move || {
        for line in std::io::stdin().lines() {
            if line.map(|l| line_tx.send(l).is_err()).unwrap_or(true) {
                break;
            }
        }
    });
    look.gap();
    println!("The lab's admins will be able to update, restart, lock and reset this {COMPUTER}.");
    let yes = loop {
        print!("Join {lab}? (y/n) ");
        std::io::stdout().flush()?;
        let answer = tokio::select! {
            biased;
            _ = &mut stop => {
                // The admin's page is waiting: tell it no.
                let _ = tokio::time::timeout(Duration::from_secs(5), ask(serde_json::json!({ "cmd": "lab.confirm", "yes": false }))).await;
                stopped()
            }
            line = lines.recv() => line,
            _ = tokio::time::sleep_until(deadline) => {
                println!();
                return Err(expired());
            }
        };
        match answer.as_deref().map(|a| a.trim().to_ascii_lowercase()).as_deref() {
            Some("y" | "yes") => break true,
            // No input at all is not a yes.
            None | Some("n" | "no") => break false,
            _ => println!("Type y or n."),
        }
    };
    // Not interrupted: once a yes is on its way, the agent finishes it whatever this command does.
    ask(serde_json::json!({ "cmd": "lab.confirm", "yes": yes })).await?;
    if yes {
        println!("{}", look.ok(&format!("This {COMPUTER} is now in {lab}.")));
    } else {
        println!("Not joined.");
    }
    Ok(())
}

/// A command as an administrator would type it here.
fn as_admin(command: &str) -> String {
    if cfg!(windows) { command.to_string() } else { format!("sudo {command}") }
}

fn ok_data(r: agent::AdminReply) -> Result<serde_json::Value> {
    if r.ok {
        Ok(r.data.unwrap_or_default())
    } else {
        Err(anyhow!(r.error.unwrap_or_else(|| "the agent refused".into())))
    }
}

fn hosts(status: &serde_json::Value) -> usize {
    status["paired_hosts"].as_array().map(Vec::len).unwrap_or(0)
}

fn run_steps(steps: &[service::Step], dry_run: bool) -> Result<()> {
    if dry_run {
        let mut out = std::io::stdout();
        for s in steps {
            writeln!(out, "[dry-run] {}", s.display())?;
        }
        return Ok(());
    }
    if !is_root() {
        bail!("this needs root: run it with sudo (or add --dry-run to see what it would do)");
    }
    let mut runner: Box<dyn CommandRunner> = Box::new(SystemRunner);
    let look = Look::stdout();
    let indent = if look.terminal { "  " } else { "" };
    for s in steps {
        println!("{indent}{}", s.display().lines().next().unwrap_or(""));
    }
    service::execute(steps, runner.as_mut())?;
    println!("{}", look.ok("done"));
    Ok(())
}

fn print_status(s: &serde_json::Value) {
    let look = Look::stdout();
    // One column for every value.
    let row = |label: &str, value: &str| println!("{label:<13}{value}");
    row("Device", &format!("{} ({})", s["name"].as_str().unwrap_or("?"), s["device_id"].as_str().unwrap_or("?")));
    row("Version", s["version"].as_str().unwrap_or("?"));
    row("Fingerprint", s["fingerprint"].as_str().unwrap_or("?"));
    row("Helper", if s["helper_connected"].as_bool().unwrap_or(false) { "connected" } else { "not running" });
    row("Host", if s["host_connected"].as_bool().unwrap_or(false) { "connected" } else { "none connected" });
    row("Session", s["session"].as_str().unwrap_or("none"));
    row("Lab", s["lab"].as_str().unwrap_or("none"));
    row("Web session", if s["live"]["on"].as_bool().unwrap_or(false) { "on" } else { "none" });
    row("Server key", s["live"]["key"].as_str().unwrap_or("none pinned"));
    look.gap();
    // install.sh reads "Permissions:", "NOT allowed (required)" and "Paired hosts: none": keep those words.
    match serde_json::from_value::<Permissions>(s["permissions"].clone()) {
        Ok(p) => {
            println!("Permissions:");
            for line in p.summary() {
                println!("{}", look.permission(&line));
            }
            if !p.required_allowed() {
                if cfg!(windows) {
                    println!("  Allow camera and microphone in Settings > Privacy & security on this PC.");
                } else {
                    println!("  Run  grlab setup  and allow what it asks for on this Mac.");
                }
            }
        }
        Err(_) => println!("Permissions unknown (the helper has not reported yet)"),
    }
    look.gap();
    let p = &s["pairing"];
    if p["open"].as_bool().unwrap_or(false) {
        row("Pairing", &format!("open, {} s left", p["remaining_s"]));
    } else {
        row("Pairing", "closed");
    }
    match s["paired_hosts"].as_array() {
        Some(a) if !a.is_empty() => {
            println!("Paired hosts:");
            for h in a {
                println!("  {}  ({})", h["name"].as_str().unwrap_or("?"), h["id"].as_str().unwrap_or("?"));
            }
        }
        _ => println!("Paired hosts: none"),
    }
}

/// What `status` says of the computer, for `grlab update`'s check before it replaces the service.
fn in_use(status: &serde_json::Value) -> bool {
    !status["session"].is_null() || status["live"]["on"] == true || ["updating", "care", "recording", "in_use"].iter().any(|k| status[*k] == true)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_update_by_hand_waits_for_whoever_uses_the_computer() {
        use serde_json::json;
        assert!(!in_use(&json!({"session": null, "live": {"on": false}, "updating": false, "care": false, "recording": false, "in_use": false})));
        for busy in [json!({"in_use": true}), json!({"session": "s1"}), json!({"live": {"on": true}}), json!({"recording": true}), json!({"care": true}), json!({"updating": true})] {
            assert!(in_use(&busy), "{busy}");
        }
        // A service of before says no `in_use`.
        assert!(!in_use(&json!({"session": null})));
    }

    #[test]
    fn piped_output_is_the_plain_words() {
        let piped = Look::new(false, false, false);
        assert_eq!(piped.ok("Paired."), "Paired.");
        assert_eq!(piped.green("482913"), "482913");
        assert_eq!(piped.permission("Camera            NOT allowed (required)"), "  Camera            NOT allowed (required)");
    }

    #[test]
    fn no_color_keeps_the_mark_and_drops_the_colour() {
        let plain = Look::new(true, true, false);
        assert_eq!(plain.ok("Paired."), "\u{2713} Paired.");
        assert!(!plain.permission("Camera            allowed").contains('\x1b'));
    }

    #[cfg(unix)]
    #[test]
    fn a_terminal_gets_green() {
        assert_eq!(Look::new(true, false, false).ok("done"), "\x1b[32m\u{2713}\x1b[0m done");
    }
}
