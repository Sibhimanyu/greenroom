//! `labagent` command line. See README.md.

use std::io::Write;
use std::path::PathBuf;
use std::time::Duration;

use anyhow::{anyhow, bail, Result};
use clap::{Parser, Subcommand};

use labagent::agent::{self, AgentConfig, ShapingMode};
use labagent::config::{self, StateDir, DEFAULT_PORT};
use labagent::service::{self, InstallOptions};
use labagent::shaping::{CommandRunner, SystemRunner};
use labagent::transport::{self, BindSpec};

#[derive(Parser)]
#[command(name = "labagent", version, about = "Greenroom Lab tester-device agent")]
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
        /// The wired lab interface (for example en5).
        #[arg(long)]
        wired: String,
        /// The Wi-Fi interface to shape (for example en0).
        #[arg(long)]
        wifi: String,
        /// The device's display name (default: this Mac's name).
        #[arg(long)]
        name: Option<String>,
        /// Where the Swift session helper executable will be.
        #[arg(long, default_value = service::DEFAULT_HELPER)]
        helper_path: PathBuf,
        /// The logged-in user's uid (default: whoever owns /dev/console).
        #[arg(long)]
        console_uid: Option<u32>,
        /// The labagent binary to install (default: this one).
        #[arg(long)]
        source_binary: Option<PathBuf>,
    },
    /// Remove every network rule, both launch jobs and the installed files. Needs sudo.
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
    /// Show the agent's state: pairing, hosts, helper, session, shaping.
    Status,
    /// Forget a paired host (by name, id or fingerprint); its key stops working at once.
    Unpair { host: String },
    /// Network profile commands.
    Profile {
        #[command(subcommand)]
        action: ProfileCmd,
    },
    /// Print the end of the agent's log.
    Logs {
        #[arg(short, default_value_t = 100)]
        n: usize,
    },
    /// Run the agent in this process (what the LaunchDaemon runs).
    Run {
        /// Run as the installed system service (root): real shaping, wired interface, Bonjour.
        #[arg(long, conflicts_with = "loopback")]
        service: bool,
        /// Development: listen on 127.0.0.1, no Bonjour, shaping printed not applied.
        #[arg(long)]
        loopback: bool,
        #[arg(long)]
        port: Option<u16>,
        #[arg(long)]
        wired: Option<String>,
        #[arg(long)]
        wifi: Option<String>,
        #[arg(long)]
        name: Option<String>,
        #[arg(long)]
        console_uid: Option<u32>,
        /// Print shaping commands instead of running them (also in --service).
        #[arg(long)]
        dry_run: bool,
    },
}

#[derive(Subcommand)]
enum ProfileCmd {
    /// Remove all network shaping now.
    Clear,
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

#[tokio::main]
async fn main() {
    if let Err(e) = real_main().await {
        eprintln!("labagent: {e}");
        std::process::exit(1);
    }
}

async fn real_main() -> Result<()> {
    let cli = Cli::parse();
    let t = target(&cli);
    match &cli.command {
        Cmd::Install { dry_run, wired, wifi, name, helper_path, console_uid, source_binary } => {
            let opts = InstallOptions {
                source_binary: source_binary.clone().map(Ok).unwrap_or_else(std::env::current_exe)?,
                helper_path: helper_path.clone(),
                console_uid: console_uid.unwrap_or_else(service::console_uid),
                wired_interface: Some(wired.clone()),
                wifi_interface: Some(wifi.clone()),
                device_name: name.clone(),
            };
            for (what, v) in [("--wired", wired), ("--wifi", wifi)] {
                if !labagent::shaping::is_interface_name(v) {
                    bail!("{what} {v:?} is not an interface name like en0");
                }
            }
            let steps = service::install_plan(&opts);
            run_steps(&steps, *dry_run)
        }
        Cmd::Uninstall { dry_run, purge, console_uid } => {
            let token = std::fs::read(StateDir::service().shaping_state_file())
                .ok()
                .and_then(|b| serde_json::from_slice::<serde_json::Value>(&b).ok())
                .and_then(|v| v["pf_token"].as_str().map(str::to_string));
            let steps = service::uninstall_plan(console_uid.unwrap_or_else(service::console_uid), token.as_deref(), *purge);
            run_steps(&steps, *dry_run)
        }
        Cmd::Pair => {
            let r = agent::admin_request(&t.admin_socket, "pair.open", None).await?;
            let d = ok_data(r)?;
            println!("Pairing code for {}: {}", d["name"].as_str().unwrap_or("this device"), d["code"].as_str().unwrap_or("?"));
            println!("Type it into Greenroom Lab's \"Pair a device\" sheet within {} minutes. Three wrong tries close the window.", d["expires_in_s"].as_u64().unwrap_or(300) / 60);
            let before = hosts(&ok_data(agent::admin_request(&t.admin_socket, "status", None).await?)?);
            loop {
                tokio::time::sleep(Duration::from_secs(1)).await;
                let s = ok_data(agent::admin_request(&t.admin_socket, "status", None).await?)?;
                if hosts(&s) > before {
                    println!("Paired.");
                    return Ok(());
                }
                if !s["pairing"]["open"].as_bool().unwrap_or(false) {
                    bail!("the pairing window closed without a new host. Run `labagent pair` again for a new code");
                }
            }
        }
        Cmd::Status => {
            let s = ok_data(agent::admin_request(&t.admin_socket, "status", None).await?)?;
            print_status(&s);
            Ok(())
        }
        Cmd::Unpair { host } => {
            let d = ok_data(agent::admin_request(&t.admin_socket, "unpair", Some(host)).await?)?;
            println!("Unpaired: {}", d["removed"]);
            Ok(())
        }
        Cmd::Profile { action: ProfileCmd::Clear } => {
            ok_data(agent::admin_request(&t.admin_socket, "profile.clear", None).await?)?;
            println!("Network rules cleared.");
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
        Cmd::Run { service, loopback, port, wired, wifi, name, console_uid, dry_run } => {
            let cfg = if *service {
                let wired = wired.clone().ok_or_else(|| anyhow!("--service needs --wired"))?;
                let (ip, _) = transport::interface_state(&wired).ok_or_else(|| anyhow!("wired interface {wired} has no IPv4 address"))?;
                AgentConfig {
                    state: StateDir::service(),
                    bind: BindSpec { addr: (ip, port.unwrap_or(DEFAULT_PORT)).into(), interface: Some(wired.clone()) },
                    wired_interface: Some(wired),
                    wifi_interface: wifi.clone(),
                    shaping: if *dry_run { ShapingMode::DryRun } else { ShapingMode::System },
                    device_name: name.clone(),
                    helper_socket: config::service_helper_socket(),
                    admin_socket: config::service_admin_socket(),
                    helper_uid: console_uid.unwrap_or_else(service::console_uid),
                    advertise: true,
                    link_silence_limit: agent::DEFAULT_LINK_SILENCE,
                }
            } else if *loopback {
                let mut c = AgentConfig::loopback(t.state);
                c.bind.addr.set_port(port.unwrap_or(DEFAULT_PORT));
                c.helper_socket = t.helper_socket;
                c.admin_socket = t.admin_socket;
                c.device_name = name.clone();
                if wifi.is_some() {
                    c.wifi_interface = wifi.clone();
                }
                c
            } else {
                bail!("choose --service (installed daemon) or --loopback (development)");
            };
            if *service && !is_root() && !*dry_run {
                bail!("--service needs root (use sudo, or --dry-run to print shaping commands instead)");
            }
            let running = agent::start(cfg.clone()).await?;
            println!("labagent {} listening on {}", env!("CARGO_PKG_VERSION"), running.local_addr);
            println!("device {} \"{}\"  fingerprint {}", running.device_id, running.device_name, running.fingerprint);
            println!("helper socket {}", cfg.helper_socket.display());
            println!("admin socket  {}  (labagent pair|status|unpair)", cfg.admin_socket.display());
            tokio::signal::ctrl_c().await?;
            println!("stopping; network rules are cleared on the way out");
            running.shutdown().await;
            Ok(())
        }
    }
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
    for s in steps {
        println!("{}", s.display().lines().next().unwrap_or(""));
    }
    service::execute(steps, runner.as_mut())?;
    println!("done");
    Ok(())
}

fn print_status(s: &serde_json::Value) {
    println!("Device     {} ({})", s["name"].as_str().unwrap_or("?"), s["device_id"].as_str().unwrap_or("?"));
    println!("Version    {}", s["version"].as_str().unwrap_or("?"));
    println!("Fingerprint {}", s["fingerprint"].as_str().unwrap_or("?"));
    let w = &s["wired"];
    println!("Wired      {} ({})", w["interface"].as_str().unwrap_or("not configured"), if w["ok"].as_bool().unwrap_or(false) { "link ok" } else { "LINK DOWN" });
    println!("Helper     {}", if s["helper_connected"].as_bool().unwrap_or(false) { "connected" } else { "not running" });
    println!("Host       {}", if s["host_connected"].as_bool().unwrap_or(false) { "connected" } else { "none connected" });
    println!("Session    {}", s["session"].as_str().unwrap_or("none"));
    let sh = &s["shaping"];
    println!("Shaping    interface {}, profile {}{}", sh["interface"].as_str().unwrap_or("none"), sh["active_profile"].as_str().unwrap_or("none"), if sh["dry_run"].as_bool().unwrap_or(false) { " (dry run)" } else { "" });
    let p = &s["pairing"];
    if p["open"].as_bool().unwrap_or(false) {
        println!("Pairing    open, {} s left", p["remaining_s"]);
    } else {
        println!("Pairing    closed");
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
