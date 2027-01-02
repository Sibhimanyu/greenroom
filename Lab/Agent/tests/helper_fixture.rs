//! The shared fixture (tests/fixtures/helper_ipc.json) against the Rust side of the helper protocol: every message
//! parses and writes back out unchanged, and every media frame decodes to the stated stream, kind and stamp.
//! The Swift side runs the same file (helper/Tests/HelperMessagesTests.swift), so the two cannot drift.

use labagent::helper_ipc::{decode_media, FromHelper, ToHelper};
use labagent::media::parse_header;
use serde_json::Value;

fn fixture() -> Value {
    let path = concat!(env!("CARGO_MANIFEST_DIR"), "/tests/fixtures/helper_ipc.json");
    serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap()
}

#[test]
fn service_to_helper_messages_roundtrip() {
    let f = fixture();
    let items = f["to_helper"].as_array().unwrap();
    assert!(items.len() >= 20);
    for v in items {
        let m: ToHelper = serde_json::from_value(v.clone()).unwrap_or_else(|e| panic!("{v}: {e}"));
        assert_eq!(&serde_json::to_value(&m).unwrap(), v, "to_helper changed in a round trip: {v}");
    }
}

#[test]
fn helper_to_service_messages_roundtrip() {
    let f = fixture();
    let controls: Value = serde_json::from_str(include_str!("fixtures/helper_ipc_controls.json")).unwrap();
    let items: Vec<&Value> = f["from_helper"].as_array().unwrap().iter().chain(controls["from_helper"].as_array().unwrap()).collect();
    assert!(items.len() >= 25);
    for v in items {
        let m = FromHelper::from_json(&v.to_string()).unwrap_or_else(|e| panic!("{v}: {e}"));
        assert_eq!(&serde_json::from_str::<Value>(&m.to_json()).unwrap(), v, "from_helper changed in a round trip: {v}");
    }
}

/// What only a host sends the service, for the Mac app to copy (PROTOCOL.md 6.25).
#[test]
fn host_to_service_messages_roundtrip() {
    let f = fixture();
    let items = f["from_host"].as_array().unwrap();
    assert!(!items.is_empty());
    for v in items {
        let m = labagent::protocol::Message::from_json(&v.to_string()).unwrap_or_else(|e| panic!("{v}: {e}"));
        assert!(m.validate().is_ok(), "{v}");
        assert_eq!(&serde_json::from_str::<Value>(&m.to_json()).unwrap(), v, "from_host changed in a round trip: {v}");
    }
}

#[test]
fn media_frames_decode() {
    let f = fixture();
    for m in f["media"].as_array().unwrap() {
        let body = hex::decode(m["hex"].as_str().unwrap()).unwrap();
        let (stream, frame) = decode_media(&body).expect("stream tag");
        assert_eq!(stream as u64, m["stream"].as_u64().unwrap());
        let h = parse_header(frame).expect("wifi cam wire header");
        assert_eq!(h.kind as u64, m["kind"].as_u64().unwrap());
        assert_eq!(h.timestamp_us, m["t_us"].as_u64().unwrap());
        assert_eq!(&frame[9..], hex::decode(m["payload_hex"].as_str().unwrap()).unwrap().as_slice());
    }
}
