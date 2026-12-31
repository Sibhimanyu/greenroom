//! The connection itself, without the server or the helper: a str0m browser stand-in against [`Engine`], over two UDP
//! sockets on loopback. The whole thing with the real page is `tests/live.rs`.

#![cfg(any(target_os = "macos", windows))]

use std::net::UdpSocket;
use std::sync::Arc;
use std::time::{Duration, Instant};

use labagent::live::engine::{Engine, Happened};
use labagent::live::rules::Channel;
use str0m::channel::{ChannelConfig, ChannelId};
use str0m::change::SdpAnswer;
use str0m::crypto::CryptoProvider;
use str0m::media::{Direction, MediaKind};
use str0m::net::{Protocol, Receive};
use str0m::{Candidate, Event, Input, Output, Rtc};

fn provider() -> CryptoProvider {
    #[cfg(target_os = "macos")]
    return str0m_apple_crypto::default_provider();
    #[cfg(windows)]
    return str0m_wincrypto::default_provider();
}

struct Seen {
    opened: bool,
    heard_by_laptop: Vec<Vec<u8>>,
    heard_by_page: Vec<Vec<u8>>,
    closed: bool,
}

/// Runs a page and the laptop for up to `for_ms`, the page saying `hello` once its channel opens.
/// `lie`: the fingerprint the laptop is told to expect is not the page's.
fn run(lie: bool, for_ms: u64) -> Seen {
    let socket = |_: ()| {
        let s = UdpSocket::bind("127.0.0.1:0").unwrap();
        s.set_nonblocking(true).unwrap();
        s
    };
    let (page_socket, laptop_socket) = (socket(()), socket(()));
    let (page_addr, laptop_addr) = (page_socket.local_addr().unwrap(), laptop_socket.local_addr().unwrap());

    let mut page = Rtc::builder().set_crypto_provider(Arc::new(provider())).build(Instant::now());
    page.add_local_candidate(Candidate::host(page_addr, "udp").unwrap());
    let mut fingerprint: [u8; 32] = page.direct_api().local_dtls_fingerprint().bytes.clone().try_into().unwrap();
    if lie {
        fingerprint[0] ^= 1;
    }
    let mut change = page.sdp_api();
    change.add_media(MediaKind::Video, Direction::RecvOnly, None, None, None);
    change.add_media(MediaKind::Audio, Direction::SendOnly, None, None, None);
    let keys: ChannelId = change.add_channel_with_config(ChannelConfig { label: "keys".into(), ..Default::default() });
    let (offer, pending) = change.apply().unwrap();

    let mut laptop = Engine::new();
    let (id, answer) = laptop.offer(Instant::now(), "person", "conn", &offer.to_sdp_string(), fingerprint, &[laptop_addr]).unwrap();
    page.sdp_api().accept_answer(pending, SdpAnswer::from_sdp_string(&answer).unwrap()).unwrap();

    let mut seen = Seen { opened: false, heard_by_laptop: Vec::new(), heard_by_page: Vec::new(), closed: false };
    let start = Instant::now();
    let mut buffer = [0u8; 2000];
    let mut closing = false;
    while start.elapsed() < Duration::from_millis(for_ms) {
        let now = Instant::now();
        // The page
        loop {
            match page.poll_output() {
                Ok(Output::Timeout(_)) | Err(_) => break,
                Ok(Output::Transmit(t)) => drop(page_socket.send_to(&t.contents, t.destination)),
                Ok(Output::Event(Event::ChannelOpen(c, _))) if c == keys => {
                    page.channel(keys).unwrap().write(false, b"hello").unwrap();
                }
                Ok(Output::Event(Event::ChannelData(d))) => seen.heard_by_page.push(d.data.to_vec()),
                Ok(Output::Event(_)) => {}
            }
        }
        while let Ok((n, from)) = page_socket.recv_from(&mut buffer) {
            if let Ok(contents) = buffer[..n].try_into() {
                let _ = page.handle_input(Input::Receive(now, Receive { proto: Protocol::Udp, source: from, destination: page_addr, contents }));
            }
        }
        let _ = page.handle_input(Input::Timeout(now));
        // The laptop
        while let Ok((n, from)) = laptop_socket.recv_from(&mut buffer) {
            laptop.datagram(now, from, laptop_addr, &buffer[..n]);
        }
        laptop.tick(now);
        let (out, happened) = laptop.drain();
        for (to, data) in out {
            let _ = laptop_socket.send_to(&data, to);
        }
        for h in happened {
            match h {
                Happened::Opened(at) => {
                    assert_eq!(at, id);
                    seen.opened = true;
                    assert!(laptop.send(now, id, "ready"));
                }
                Happened::Message(_, Channel::Keys, data) => seen.heard_by_laptop.push(data),
                Happened::Closed(_) => seen.closed = true,
                _ => {}
            }
        }
        if !closing && !seen.heard_by_laptop.is_empty() && !seen.heard_by_page.is_empty() {
            laptop.close(now, id);
            closing = true;
        }
        if seen.closed {
            break;
        }
        std::thread::sleep(Duration::from_millis(2));
    }
    seen
}

#[test]
fn messages_go_both_ways_and_close_removes_the_connection() {
    let seen = run(false, 10_000);
    assert!(seen.opened);
    assert_eq!(seen.heard_by_laptop, vec![b"hello".to_vec()]);
    assert_eq!(seen.heard_by_page, vec![b"ready".to_vec()]);
    assert!(seen.closed);
}

#[test]
fn a_certificate_the_permit_does_not_name_never_gets_a_channel() {
    let seen = run(true, 3_000);
    assert!(!seen.opened);
    assert!(seen.heard_by_laptop.is_empty() && seen.heard_by_page.is_empty());
}
