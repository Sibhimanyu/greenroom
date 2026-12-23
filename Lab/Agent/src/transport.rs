//! Mutual TLS 1.3 with pinned, self-signed certificates, and the socket that carries it.
//!
//! Both ends present a certificate and both check the other's SHA-256 fingerprint against an
//! `Authoriser` instead of a certificate authority:
//!
//! * the host pins the agent's fingerprint it stored at pairing (or, while pairing, lets any
//!   through and compares what it saw to what the agent claims over SPAKE2);
//! * the agent's authoriser decides per fingerprint. The running agent lets any certificate through the handshake
//!   (a host asks for a pairing code before it is trusted) and then serves only the `pair` stream to hosts that are
//!   not in the trust store: see agent.rs.
//!
//! Signatures are still verified in full, so a fingerprint cannot be claimed without the key.

use std::io;
use std::net::{Ipv4Addr, SocketAddr};
use std::sync::Arc;
use std::time::Duration;

use anyhow::Result;
use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::crypto::{ring, CryptoProvider, WebPkiSupportedAlgorithms};
use rustls::pki_types::{CertificateDer, ServerName, UnixTime};
use rustls::server::danger::{ClientCertVerified, ClientCertVerifier};
use rustls::{ClientConfig, DigitallySignedStruct, DistinguishedName, Error as TlsError, ServerConfig, SignatureScheme};
use tokio::net::{TcpListener, TcpStream};

use crate::identity::{fingerprint, Identity};

/// Decides whether a peer certificate fingerprint may connect.
pub type Authoriser = Arc<dyn Fn(&str) -> bool + Send + Sync>;

/// The name the host puts in SNI. Certificates are not checked by name.
pub const SERVER_NAME: &str = "grlab.greenroomlab.invalid";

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

/// Where the agent listens: the normal network (all interfaces) in the installed service, 127.0.0.1 in development.
/// Traffic is protected by the pinned mutual TLS above, not by where the socket is bound.
#[derive(Debug, Clone)]
pub struct BindSpec {
    pub addr: SocketAddr,
}

impl BindSpec {
    /// Development and tests: 127.0.0.1 on a free port.
    pub fn loopback() -> BindSpec {
        BindSpec { addr: SocketAddr::from((Ipv4Addr::LOCALHOST, 0)) }
    }
}

/// How soon the OS gives up on a peer that vanished (Wi-Fi off): probes after this long idle, this far apart, this many.
pub const KEEPALIVE_IDLE: Duration = Duration::from_secs(5);
pub const KEEPALIVE_INTERVAL: Duration = Duration::from_secs(2);
pub const KEEPALIVE_RETRIES: u32 = 3;

/// For every accepted socket, so a dead media or talk connection does not linger.
pub fn keep_alive(tcp: &TcpStream) -> io::Result<()> {
    let k = socket2::TcpKeepalive::new().with_time(KEEPALIVE_IDLE).with_interval(KEEPALIVE_INTERVAL).with_retries(KEEPALIVE_RETRIES);
    socket2::SockRef::from(tcp).set_tcp_keepalive(&k)
}

pub fn bind_listener(spec: &BindSpec) -> io::Result<TcpListener> {
    let domain = if spec.addr.is_ipv4() { socket2::Domain::IPV4 } else { socket2::Domain::IPV6 };
    let sock = socket2::Socket::new(domain, socket2::Type::STREAM, None)?;
    // On Windows this would let another program take the port; a restart does not need it there.
    #[cfg(unix)]
    sock.set_reuse_address(true)?;
    sock.bind(&spec.addr.into())?;
    sock.listen(128)?;
    sock.set_nonblocking(true)?;
    TcpListener::from_std(sock.into())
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
    async fn accepted_sockets_probe_a_silent_peer() {
        let listener = bind_listener(&BindSpec::loopback()).unwrap();
        let _client = TcpStream::connect(listener.local_addr().unwrap()).await.unwrap();
        let (tcp, _) = listener.accept().await.unwrap();
        keep_alive(&tcp).unwrap();
        let s = socket2::SockRef::from(&tcp);
        assert!(s.keepalive().unwrap());
        // Windows has no way to read the timings back.
        #[cfg(unix)]
        assert_eq!((s.tcp_keepalive_time().unwrap(), s.tcp_keepalive_interval().unwrap(), s.tcp_keepalive_retries().unwrap()), (KEEPALIVE_IDLE, KEEPALIVE_INTERVAL, KEEPALIVE_RETRIES));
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
}
