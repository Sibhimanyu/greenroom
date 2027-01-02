//! `protocol-examples/`: the agent reads every page's and Mac's message, and says what the files say it says.

use base64::engine::general_purpose::{STANDARD, URL_SAFE_NO_PAD};
use base64::Engine;
use labagent::live::heat::Heat;
use labagent::live::permit::{self, About, ServerKey};
use labagent::live::rules::{said, Act, Channel, Link, Standing};
use labagent::live::say::{self, Sources};
use labagent::protocol::Message;
use ring::signature::{Ed25519KeyPair, KeyPair};
use serde_json::{json, Value};

fn file(name: &str) -> Value {
    let path = format!("{}/protocol-examples/{name}", env!("CARGO_MANIFEST_DIR"));
    serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap()
}

fn list(v: &Value) -> &[Value] {
    v.as_array().expect("a list")
}

/// What the laptop does with one example, from the sender the example names.
fn obey(example: &Value) -> Vec<Act> {
    let standing = Standing { role: example["as"].as_str().unwrap_or("host"), controller: example["control"].as_bool().unwrap_or(true), talker: example["talker"].as_bool().unwrap_or(false) };
    let channel = if example["channel"] == "pointer" { Channel::Pointer } else { Channel::Keys };
    let mut link = Link::default();
    for earlier in example["before"].as_array().into_iter().flatten() {
        link.message(Channel::Keys, 10, standing, earlier.to_string().as_bytes());
    }
    let acts = link.message(channel, 20, standing, example["message"].to_string().as_bytes());
    if example["does"] == "talk" {
        assert_eq!(link.talk_wanted, example["message"]["type"] == "talk.on", "{example}");
    }
    acts
}

fn done(act: &Act) -> &'static str {
    match act {
        Act::Input(_) => "input",
        Act::Mark(_) => "mark",
        Act::Point(_) => "point",
        Act::Device(_) => "device",
        Act::Identify => "identify",
        Act::Command(_) => "command",
        Act::Heat(_) => "heat",
        Act::Denied { .. } => "denied",
        Act::Permit(_) => "permit",
        Act::Streams { .. } => "streams",
        Act::Keyframe(_) => "keyframe",
        Act::Calibrate => "calibrate",
        Act::Ask(_) => "ask",
        Act::PollNow => "poll",
    }
}

#[test]
fn every_good_message_of_a_page_is_obeyed_and_no_bad_one() {
    let examples = file("page-to-laptop.json");
    for example in list(&examples["good"]) {
        let name = &example["name"];
        assert!(said(example["message"]["type"].as_str().unwrap()), "{name}: a member's message");
        let acts = obey(example);
        match example["does"].as_str().unwrap() {
            // Nothing to hand on: the link only notes who holds Talk.
            "talk" => assert!(acts.is_empty(), "{name}: {acts:?}"),
            does => assert_eq!(acts.iter().map(done).collect::<Vec<_>>(), [does], "{name}"),
        }
    }
    for example in list(&examples["bad"]) {
        let (name, acts) = (&example["name"], obey(example));
        match example["answer"].as_str().unwrap().strip_prefix("denied:") {
            Some(why) => assert!(matches!(&acts[..], [Act::Denied { reason, .. }, ..] if *reason == why), "{name}: {acts:?}"),
            None => assert!(acts.is_empty(), "{name}: {acts:?}"),
        }
    }
}

#[test]
fn what_the_laptop_says_is_what_the_file_shows() {
    let good = file("laptop-to-page.json")["good"].clone();
    let all = |kind: &str| list(&good).iter().filter(|m| m["type"] == kind).cloned().collect::<Vec<_>>();
    let one = |kind: &str| all(kind).into_iter().next().unwrap_or_else(|| panic!("no {kind}"));

    assert_eq!(one("ready"), say::ready(&say::caps(true, true, true, true), &["power.mode", "apps.list"]));
    let has = Sources { screen: true, camera: true, mic: false };
    let allowed = Sources { screen: true, camera: false, mic: false };
    assert_eq!(one("state"), say::state(false, Some(has), Some(allowed), true));
    assert_eq!(one("device.levels"), say::levels(Some(0.5), Some(false), Some(0.8), Some(true)));
    assert_eq!(one("alive"), say::alive());
    assert_eq!(one("denied"), say::denied("control.key", "control"));
    assert_eq!(one("bye"), say::bye("permit_expired"));
    assert_eq!(one("heat.state"), say::heat_state(true));
    assert_eq!(one("heat.reset"), say::heat_reset());

    let mut heat = Heat::new(1_000);
    assert_eq!(one("heat.point"), heat.point(82_000, 0.0, 0.0).unwrap());
    assert_eq!(one("heat.click"), heat.click(82_200, 0.5, 0.25).unwrap());
    let sums = heat.sums(94_000);
    assert_eq!((one("heat.sum"), one("heat.sum.clicks")), (sums[0].clone(), sums[1].clone()));

    // The typed ones go through the type unchanged: no field the agent does not know, none it would leave out.
    for kind in ["device.info", "command.result", "test.progress"] {
        for m in all(kind) {
            let read = Message::from_json(&m.to_string()).unwrap_or_else(|e| panic!("{kind}: {e}"));
            assert_eq!(serde_json::from_str::<Value>(&read.to_json()).unwrap(), m, "{kind}");
        }
    }
    let kinds: std::collections::BTreeSet<&str> = list(&good).iter().filter_map(|m| m["type"].as_str()).collect();
    assert_eq!(kinds.len(), 15, "a kind was added without a check here: {kinds:?}");
}

#[test]
fn offers_and_answers() {
    let examples = file("signalling.json");
    for good in list(&examples["offer"]["good"]) {
        let (sdp, permit) = say::offer(&good.to_string()).expect("read");
        assert_eq!((&json!(sdp), &json!(permit)), (&good["sdp"], &good["permit"]));
    }
    for bad in list(&examples["offer"]["bad"]) {
        // With no permit it reads, and the permit check refuses it.
        let read = say::offer(bad.as_str().unwrap());
        assert!(read.is_none_or(|(_, permit)| permit.is_empty()), "{bad}");
    }
    let answer = &examples["answer"];
    assert_eq!(*answer, say::answer(answer["sdp"].as_str().unwrap(), answer["sig"].as_str().unwrap()));
    for refused in list(&examples["refused"]) {
        assert_eq!(*refused, say::refused(refused["refused"].as_str().unwrap()));
    }
}

/// A stand-in server's key and a signature as it makes them.
fn signer() -> (ServerKey, impl Fn(&Value) -> String) {
    let der = Ed25519KeyPair::generate_pkcs8(&ring::rand::SystemRandom::new()).unwrap();
    let pair = Ed25519KeyPair::from_pkcs8(der.as_ref()).unwrap();
    let spki = [&[0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00][..], pair.public_key().as_ref()].concat();
    let key = ServerKey::parse(&STANDARD.encode(spki)).unwrap();
    (key, move |value: &Value| {
        let payload = URL_SAFE_NO_PAD.encode(value.to_string());
        let signature = pair.sign(format!("greenroom-lab-permit-v1\n{payload}").as_bytes());
        format!("{payload}.{}", URL_SAFE_NO_PAD.encode(signature.as_ref()))
    })
}

#[test]
fn permits() {
    let (key, sign) = signer();
    let about = About { laptop: "lp_1", session: "s1", now_ms: 1_100_000 };
    let browser = file("signalling.json")["permit"].clone();
    assert_eq!(permit::permit(&key, &sign(&browser), about).unwrap().role, "host");
    let mac = file("mac-session.json")["permit"].clone();
    let fp = mac["payload"]["fp"].as_str().unwrap();
    assert_eq!(permit::mac_permit(&key, &sign(&mac["payload"]), about, fp).unwrap().person, "1");
    // Neither passes for the other.
    assert!(permit::permit(&key, &sign(&mac["payload"]), about).is_err());
    assert!(permit::mac_permit(&key, &sign(&browser), about, fp).is_err());
    for bad in list(&mac["bad"]) {
        let mut payload = mac["payload"].clone();
        for (k, v) in bad["change"].as_object().unwrap() {
            payload[k] = v.clone();
        }
        let refused = permit::mac_permit(&key, &sign(&payload), about, fp).expect_err("refused");
        assert_eq!(json!(format!("{refused:?}")), bad["refused"], "{}", bad["name"]);
    }
}

#[test]
fn what_a_macs_own_connection_carries() {
    let mac = file("mac-session.json");
    for open in list(&mac["open"]["good"]) {
        let read = Message::from_json(&open.to_string()).unwrap_or_else(|e| panic!("{open}: {e}"));
        assert!(matches!(read, Message::Open { permit: Some(_), .. }), "{open}");
        assert_eq!(serde_json::from_str::<Value>(&read.to_json()).unwrap(), *open);
    }
    for bad in list(&mac["open"]["bad"]) {
        assert!(!matches!(Message::from_json(&bad["message"].to_string()), Ok(Message::Open { .. })), "{}", bad["name"]);
    }
    // `agent_mac.rs` hands a member's message to the web session, answers the clock, and refuses the rest.
    for good in list(&mac["to_laptop"]["good"]) {
        let kind = good["type"].as_str().unwrap();
        assert!(said(kind) || matches!(Message::from_json(&good.to_string()), Ok(Message::ClockPing { .. })), "{good}");
    }
    for refused in list(&mac["to_laptop"]["not_allowed"]) {
        assert!(!said(refused["type"].as_str().unwrap()), "{refused}");
        assert!(Message::from_json(&refused.to_string()).is_ok(), "{refused}");
    }
    for told in list(&mac["to_mac"]) {
        let read = Message::from_json(&told.to_string()).unwrap_or_else(|e| panic!("{told}: {e}"));
        assert_eq!(serde_json::from_str::<Value>(&read.to_json()).unwrap(), *told);
    }
}

#[test]
fn orders_with_and_without_the_camera_and_microphone() {
    let (key, sign) = signer();
    let about = About { laptop: "lp_1", session: "s1", now_ms: 1_100_000 };
    let examples = file("signalling.json");
    let plain = permit::order(&key, &sign(&examples["order"]), about, 0).unwrap();
    assert!(plain.record && plain.camera && plain.microphone);
    let without = permit::order(&key, &sign(&examples["orderWithout"]), about, 0).unwrap();
    assert!(without.record && !without.camera && !without.microphone);
}
