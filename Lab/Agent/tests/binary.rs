//! The built `grlab` itself, on every platform: run it on loopback, open a pairing window with `grlab pair` (the admin
//! socket, or pipe on Windows), pair the reference host and read its `hello`.

use std::io::{BufRead, BufReader};
use std::process::{Child, Command, Stdio};

use labagent::client::{self, Connection, HostIdentity};
use labagent::identity::Identity;
use labagent::protocol::{Message, StreamKind};

struct Killed(Child);

impl Drop for Killed {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

fn grlab(dir: &std::path::Path) -> Command {
    let mut c = Command::new(env!("CARGO_BIN_EXE_grlab"));
    c.arg("--state-dir").arg(dir);
    c
}

/// The first line holding `marker`.
fn line_with(child: &mut Child, marker: &str) -> (String, BufReader<std::process::ChildStdout>) {
    let mut lines = BufReader::new(child.stdout.take().unwrap());
    loop {
        let mut line = String::new();
        assert!(lines.read_line(&mut line).unwrap() > 0, "grlab ended before printing {marker:?}");
        if line.contains(marker) {
            return (line.trim().to_string(), lines);
        }
    }
}

#[tokio::test]
async fn the_binary_runs_pairs_through_the_admin_command_and_says_its_system() {
    let dir = tempfile::tempdir().unwrap();
    let mut agent = Killed(grlab(dir.path()).args(["run", "--loopback", "--port", "0"]).stdout(Stdio::piped()).spawn().unwrap());
    let (listening, _agent_out) = line_with(&mut agent.0, "listening on");
    let addr: std::net::SocketAddr = listening.rsplit(' ').next().unwrap().parse().unwrap();
    // The sockets are up once the last start-up line is out.
    let mut pair = Killed(grlab(dir.path()).arg("pair").stdout(Stdio::piped()).spawn().unwrap());
    let (offer, _pair_out) = line_with(&mut pair.0, "Pairing code for");
    let code = offer.rsplit(' ').next().unwrap().to_string();

    let host = HostIdentity { identity: Identity::generate("Control room").unwrap(), host_id: "host-1".into(), host_name: "Control room".into() };
    let peer = client::pair(addr, &host, &code).await.expect("pairing");
    assert!(pair.0.wait().unwrap().success(), "grlab pair says when the host is in");

    let mut control = Connection::connect(addr, &host, Some(&peer.fingerprint), StreamKind::Control, None).await.unwrap();
    match control.recv().await.unwrap() {
        Some(Message::Hello { os, .. }) => assert_eq!(os, std::env::consts::OS),
        other => panic!("{other:?}"),
    }

    let status = grlab(dir.path()).arg("status").output().unwrap();
    let text = String::from_utf8_lossy(&status.stdout);
    assert!(status.status.success() && text.contains("Control room"), "{text}");
}

#[tokio::test]
async fn its_log_names_no_host_and_no_device() {
    let dir = tempfile::tempdir().unwrap();
    let mut agent = Killed(grlab(dir.path()).args(["run", "--loopback", "--port", "0", "--name", "Zebra-Device"]).stdout(Stdio::piped()).stderr(Stdio::piped()).spawn().unwrap());
    let (listening, _out) = line_with(&mut agent.0, "listening on");
    let addr: std::net::SocketAddr = listening.rsplit(' ').next().unwrap().parse().unwrap();
    let mut pair = Killed(grlab(dir.path()).arg("pair").stdout(Stdio::piped()).spawn().unwrap());
    let (offer, _pair_out) = line_with(&mut pair.0, "Pairing code for");
    let code = offer.rsplit(' ').next().unwrap().to_string();
    let host = HostIdentity { identity: Identity::generate("Control room").unwrap(), host_id: "host-1".into(), host_name: "Yak-Host".into() };
    client::pair(addr, &host, &code).await.expect("pairing");
    let _ = client::request_pairing(addr, &host).await;
    assert!(pair.0.wait().unwrap().success());
    let _ = agent.0.kill();
    let mut log = String::new();
    std::io::Read::read_to_string(&mut agent.0.stderr.take().unwrap(), &mut log).unwrap();
    assert!(log.contains("paired with") && !log.contains("Yak-Host") && !log.contains("Zebra-Device"), "{log}");
}

#[cfg(unix)]
#[test]
fn sigterm_stops_it_in_order() {
    let dir = tempfile::tempdir().unwrap();
    let mut agent = Killed(grlab(dir.path()).args(["run", "--loopback", "--port", "0"]).stdout(Stdio::piped()).spawn().unwrap());
    let (_, mut out) = line_with(&mut agent.0, "admin socket");
    // SAFETY: signalling our own child.
    unsafe { libc::kill(agent.0.id() as i32, libc::SIGTERM) };
    let mut rest = String::new();
    std::io::Read::read_to_string(&mut out, &mut rest).unwrap();
    assert!(rest.contains("stopping") && agent.0.wait().unwrap().success(), "{rest}");
}

/// Against the INSTALLED Windows service (CI installs it first): `cargo test --test binary -- --ignored`.
#[cfg(windows)]
#[tokio::test]
#[ignore = "needs `grlab install` to have run, from an elevated prompt"]
async fn the_installed_service_pairs_over_the_network_port() {
    let grlab = || Command::new(r"C:\Program Files\Greenroom Lab\grlab.exe");
    let mut pair = Killed(grlab().arg("pair").stdout(Stdio::piped()).spawn().unwrap());
    let (offer, _out) = line_with(&mut pair.0, "Pairing code for");
    let code = offer.rsplit(' ').next().unwrap().to_string();
    let addr: std::net::SocketAddr = "127.0.0.1:8770".parse().unwrap();
    let host = HostIdentity { identity: Identity::generate("CI host").unwrap(), host_id: "host-ci".into(), host_name: "CI host".into() };
    let peer = client::pair(addr, &host, &code).await.expect("pairing with the service");
    assert!(pair.0.wait().unwrap().success());
    let mut control = Connection::connect(addr, &host, Some(&peer.fingerprint), StreamKind::Control, None).await.unwrap();
    match control.recv().await.unwrap() {
        Some(Message::Hello { os, capabilities, .. }) => {
            assert_eq!(os, "windows");
            assert!(capabilities.iter().any(|c| c == "power.restart"), "{capabilities:?}");
        }
        other => panic!("{other:?}"),
    }
    let out = grlab().args(["unpair", "host-ci"]).output().unwrap();
    assert!(out.status.success(), "{}", String::from_utf8_lossy(&out.stderr));
}
