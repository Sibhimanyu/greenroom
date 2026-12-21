//! Mutual TLS 1.3 with pinned, self-signed certificates, and the socket that carries it.
//!
//! Both ends present a certificate and both check the other's SHA-256 fingerprint against an
//! `Authoriser` instead of a certificate authority:
//!
//! * the host pins the agent's fingerprint it stored at pairing (or, while pairing, lets any
//!   through and compares what it saw to what the agent claims over SPAKE2);
//! * the agent lets a certificate through when its fingerprint is in the trust store, or while a
//!   pairing window is open (and then only the `pair` stream is served: see agent.rs).
//!
//! Signatures are still verified in full, so a fingerprint cannot be claimed without the key.

use std::io;
use std::net::{Ipv4Addr, SocketAddr};
use std::num::NonZeroU32;
use std::sync::Arc;

use anyhow::Result;
use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::crypto::{ring, CryptoProvider, WebPkiSupportedAlgorithms};
use rustls::pki_types::{CertificateDer, ServerName, UnixTime};
use rustls::server::danger::{ClientCertVerified, ClientCertVerifier};
use rustls::{ClientConfig, DigitallySignedStruct, DistinguishedName, Error as TlsError, ServerConfig, SignatureScheme};
use tokio::net::TcpListener;

use crate::identity::{fingerprint, Identity};

/// Decides whether a peer certificate fingerprint may connect.
pub type Authoriser = Arc<dyn Fn(&str) -> bool + Send + Sync>;

/// The name the host puts in SNI. Certificates are not checked by name.
pub const SERVER_NAME: &str = "labagent.greenroomlab.invalid";

// The pre-quantum ring provider is deprecated for general use; this is a closed lab LAN between two
// programs we ship, both TLS 1.3 with X25519 / P-256, so it is what we want.
#[allow(deprecated)]
fn provider() -> Arc<CryptoProvider> {
    Arc::new(ring::default_provider())
}

fn algs() -> WebPkiSupportedAlgorithms {
    provider().signature_verification_algorithms
}

#[derive(Clone)]
struct Pin {
    authoriser: Authoriser,
}

impl std::fmt::Debug for Pin {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str("Pin")
    }
}

impl Pin {
    fn check(&self, cert: &CertificateDer<'_>) -> Result<(), TlsError> {
        if (self.authoriser)(&fingerprint(cert.as_ref())) {
            Ok(())
        } else {
            Err(TlsError::InvalidCertificate(rustls::CertificateError::ApplicationVerificationFailure))
        }
    }
}

impl ClientCertVerifier for Pin {
    fn root_hint_subjects(&self) -> &[DistinguishedName] {
        &[]
    }
    fn verify_client_cert(&self, end_entity: &CertificateDer<'_>, _intermediates: &[CertificateDer<'_>], _now: UnixTime) -> Result<ClientCertVerified, TlsError> {
        self.check(end_entity)?;
        Ok(ClientCertVerified::assertion())
    }
    fn verify_tls12_signature(&self, _m: &[u8], _c: &CertificateDer<'_>, _d: &DigitallySignedStruct) -> Result<HandshakeSignatureValid, TlsError> {
        Err(TlsError::PeerIncompatible(rustls::PeerIncompatible::Tls13RequiredForQuic))
    }
    fn verify_tls13_signature(&self, message: &[u8], cert: &CertificateDer<'_>, dss: &DigitallySignedStruct) -> Result<HandshakeSignatureValid, TlsError> {
        rustls::crypto::verify_tls13_signature(message, cert, dss, &algs())
    }
    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        algs().supported_schemes()
    }
}

impl ServerCertVerifier for Pin {
    fn verify_server_cert(&self, end_entity: &CertificateDer<'_>, _intermediates: &[CertificateDer<'_>], _name: &ServerName<'_>, _ocsp: &[u8], _now: UnixTime) -> Result<ServerCertVerified, TlsError> {
        self.check(end_entity)?;
        Ok(ServerCertVerified::assertion())
    }
    fn verify_tls12_signature(&self, _m: &[u8], _c: &CertificateDer<'_>, _d: &DigitallySignedStruct) -> Result<HandshakeSignatureValid, TlsError> {
        Err(TlsError::PeerIncompatible(rustls::PeerIncompatible::Tls13RequiredForQuic))
    }
    fn verify_tls13_signature(&self, message: &[u8], cert: &CertificateDer<'_>, dss: &DigitallySignedStruct) -> Result<HandshakeSignatureValid, TlsError> {
        rustls::crypto::verify_tls13_signature(message, cert, dss, &algs())
    }
    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        algs().supported_schemes()
    }
}

/// The agent's side: presents its identity, requires and pins a client certificate. TLS 1.3 only.
pub fn server_config(identity: &Identity, authoriser: Authoriser) -> Result<Arc<ServerConfig>> {
    let cfg = ServerConfig::builder_with_provider(provider())
        .with_protocol_versions(&[&rustls::version::TLS13])?
        .with_client_cert_verifier(Arc::new(Pin { authoriser }))
        .with_single_cert(vec![identity.cert.clone()], identity.key.clone_key())?;
    Ok(Arc::new(cfg))
}

/// The host's side (reference implementation, used by tests and `client.rs`): presents its identity, pins the server.
pub fn client_config(identity: &Identity, authoriser: Authoriser) -> Result<Arc<ClientConfig>> {
    let cfg = ClientConfig::builder_with_provider(provider())
        .with_protocol_versions(&[&rustls::version::TLS13])?
        .dangerous()
        .with_custom_certificate_verifier(Arc::new(Pin { authoriser }))
        .with_client_auth_cert(vec![identity.cert.clone()], identity.key.clone_key())?;
    Ok(Arc::new(cfg))
}

/// The fingerprint of the certificate the peer presented, from a finished handshake.
pub fn peer_fingerprint(conn: &rustls::CommonState) -> Option<String> {
    conn.peer_certificates().and_then(|c| c.first()).map(|c| fingerprint(c.as_ref()))
}

// ---- sockets ----

/// Where the agent listens. `interface` pins the socket to one network interface
/// (`IP_BOUND_IF` on macOS) so lab traffic can only ever use the wired lab network.
#[derive(Debug, Clone)]
pub struct BindSpec {
    pub addr: SocketAddr,
    pub interface: Option<String>,
}

impl BindSpec {
    /// Development and tests: 127.0.0.1 on a free port, no interface pinning.
    pub fn loopback() -> BindSpec {
        BindSpec { addr: SocketAddr::from((Ipv4Addr::LOCALHOST, 0)), interface: None }
    }
}

#[cfg(target_os = "macos")]
fn bind_to_interface(sock: &socket2::Socket, name: &str) -> io::Result<()> {
    let cname = std::ffi::CString::new(name).map_err(|_| io::Error::new(io::ErrorKind::InvalidInput, "bad interface name"))?;
    // SAFETY: cname is a valid NUL-terminated string for the duration of the call.
    let idx = unsafe { libc::if_nametoindex(cname.as_ptr()) };
    let idx = NonZeroU32::new(idx).ok_or_else(|| io::Error::new(io::ErrorKind::NotFound, format!("no interface named {name}")))?;
    sock.bind_device_by_index_v4(Some(idx))
}

// Linux (SO_BINDTODEVICE) and Windows (IP_UNICAST_IF) are added with those ports; see PROTOCOL.md.
#[cfg(not(target_os = "macos"))]
fn bind_to_interface(_sock: &socket2::Socket, _name: &str) -> io::Result<()> {
    Err(io::Error::new(io::ErrorKind::Unsupported, "interface pinning is not implemented on this OS yet"))
}

pub fn bind_listener(spec: &BindSpec) -> io::Result<TcpListener> {
    let domain = if spec.addr.is_ipv4() { socket2::Domain::IPV4 } else { socket2::Domain::IPV6 };
    let sock = socket2::Socket::new(domain, socket2::Type::STREAM, None)?;
    sock.set_reuse_address(true)?;
    if let Some(name) = &spec.interface {
        bind_to_interface(&sock, name)?;
    }
    sock.bind(&spec.addr.into())?;
    sock.listen(128)?;
    sock.set_nonblocking(true)?;
    TcpListener::from_std(sock.into())
}

/// The IPv4 address of an interface and whether it is up and running; None when it does not exist.
pub fn interface_state(name: &str) -> Option<(Ipv4Addr, bool)> {
    let mut head: *mut libc::ifaddrs = std::ptr::null_mut();
    // SAFETY: getifaddrs fills `head` with a list we free with freeifaddrs; entries are only read.
    unsafe {
        if libc::getifaddrs(&mut head) != 0 {
            return None;
        }
        let mut found = None;
        let mut cur = head;
        while !cur.is_null() {
            let ifa = &*cur;
            let this = std::ffi::CStr::from_ptr(ifa.ifa_name).to_string_lossy();
            if this == name && !ifa.ifa_addr.is_null() && (*ifa.ifa_addr).sa_family as i32 == libc::AF_INET {
                let sin = &*(ifa.ifa_addr as *const libc::sockaddr_in);
                let ip = Ipv4Addr::from(u32::from_be(sin.sin_addr.s_addr));
                let up = ifa.ifa_flags & (libc::IFF_UP as u32) != 0 && ifa.ifa_flags & (libc::IFF_RUNNING as u32) != 0;
                found = Some((ip, up));
                break;
            }
            cur = ifa.ifa_next;
        }
        libc::freeifaddrs(head);
        found
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};

    async fn handshake(server_allows: bool, client_allows: bool) -> (Result<String, String>, Result<String, String>) {
        let s_id = Identity::generate("server").unwrap();
        let c_id = Identity::generate("client").unwrap();
        let (s_fp, c_fp) = (s_id.fingerprint.clone(), c_id.fingerprint.clone());
        let server = server_config(&s_id, Arc::new(move |fp| server_allows && fp == c_fp)).unwrap();
        let client = client_config(&c_id, Arc::new(move |fp| client_allows && fp == s_fp)).unwrap();
        let listener = bind_listener(&BindSpec::loopback()).unwrap();
        let addr = listener.local_addr().unwrap();
        let srv = tokio::spawn(async move {
            let (tcp, _) = listener.accept().await.unwrap();
            let mut tls = tokio_rustls::TlsAcceptor::from(server).accept(tcp).await.map_err(|e| e.to_string())?;
            let fp = peer_fingerprint(tls.get_ref().1).ok_or("no peer cert")?;
            let mut b = [0u8; 4];
            tls.read_exact(&mut b).await.map_err(|e| e.to_string())?;
            tls.write_all(b"pong").await.map_err(|e| e.to_string())?;
            tls.flush().await.ok();
            Ok::<String, String>(fp)
        });
        let tcp = tokio::net::TcpStream::connect(addr).await.unwrap();
        let name = ServerName::try_from(SERVER_NAME).unwrap();
        let cli: Result<String, String> = async {
            let mut tls = tokio_rustls::TlsConnector::from(client).connect(name, tcp).await.map_err(|e| e.to_string())?;
            tls.write_all(b"ping").await.map_err(|e| e.to_string())?;
            let mut b = [0u8; 4];
            tls.read_exact(&mut b).await.map_err(|e| e.to_string())?;
            let v = tls.get_ref().1.protocol_version().map(|v| format!("{v:?}")).unwrap_or_default();
            Ok(v)
        }
        .await;
        (srv.await.unwrap(), cli)
    }

    #[tokio::test]
    async fn mutual_tls13_with_matching_pins_connects() {
        let (srv, cli) = handshake(true, true).await;
        assert_eq!(cli.unwrap(), "TLSv1_3");
        assert_eq!(srv.unwrap().len(), 64);
    }

    #[tokio::test]
    async fn a_client_the_agent_does_not_trust_is_refused_in_the_handshake() {
        let (srv, cli) = handshake(false, true).await;
        assert!(srv.is_err() || cli.is_err());
        assert!(cli.is_err(), "client must see the refusal: {cli:?}");
    }

    #[tokio::test]
    async fn a_server_with_the_wrong_fingerprint_is_refused_by_the_client() {
        let (_srv, cli) = handshake(true, false).await;
        assert!(cli.is_err());
    }

    #[test]
    fn loopback_interface_is_up_with_127_0_0_1() {
        let name = if cfg!(target_os = "macos") { "lo0" } else { "lo" };
        let (ip, up) = interface_state(name).unwrap();
        assert_eq!(ip, Ipv4Addr::LOCALHOST);
        assert!(up);
        assert!(interface_state("nonexistent9").is_none());
    }

    #[cfg(target_os = "macos")]
    #[tokio::test]
    async fn listener_can_be_pinned_to_an_interface_by_index() {
        let l = bind_listener(&BindSpec { addr: "127.0.0.1:0".parse().unwrap(), interface: Some("lo0".into()) }).unwrap();
        assert!(l.local_addr().unwrap().port() > 0);
        assert!(bind_listener(&BindSpec { addr: "127.0.0.1:0".parse().unwrap(), interface: Some("nope9".into()) }).is_err());
    }
}
