//! What the tester's menu bar item says (CR35): one pure function from what is true now to the `indicator` message.
//! `agent.rs` gathers the facts, and sends the answer to the helper whenever it changes.

use serde::{Deserialize, Serialize};

use crate::protocol::StreamKind;
use crate::record::Want;

#[derive(Serialize, Deserialize, Debug, Clone, Copy, PartialEq, Eq, Default)]
#[serde(rename_all = "snake_case")]
pub enum IndicatorState {
    /// No item.
    #[default]
    None,
    /// A web session is on and nothing is recorded.
    Watched,
    Recording,
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct Indicator {
    pub state: IndicatorState,
    /// What is captured now: screen, camera, mic, sound.
    pub streams: Vec<StreamKind>,
    /// Of `streams`, what a recording in a web session leaves out: seen, not recorded.
    pub unrecorded: Vec<StreamKind>,
}

/// The recorder's running take.
#[derive(Debug, Clone, Copy)]
pub struct Take {
    pub want: Want,
    pub paused: bool,
}

/// `web`: a web session holds this computer. `captured`: the streams of the running capture that the helper says are
/// running. A paused take in a web session records nothing, so it is watched; one started at the computer itself keeps
/// its item until it stops. `host`: what the session's Mac says it records from its end.
pub fn indicator(web: bool, take: Option<Take>, host: Option<Want>, captured: &[StreamKind]) -> Indicator {
    // The take here that is recording now.
    let take = take.filter(|t| !t.paused || !web);
    let state = match (take, host) {
        (None, None) if web => IndicatorState::Watched,
        (None, None) => return Indicator::default(),
        _ => IndicatorState::Recording,
    };
    let order = [StreamKind::Screen, StreamKind::Camera, StreamKind::Mic, StreamKind::Sound];
    let streams: Vec<StreamKind> = order.into_iter().filter(|k| captured.contains(k)).collect();
    let recorded = |k: &StreamKind, w: Want| match k {
        StreamKind::Screen => w.screen,
        StreamKind::Camera => w.camera,
        StreamKind::Mic => w.mic,
        StreamKind::Sound => w.sound,
        _ => false,
    };
    // Said of a web session and of the Mac's recording; a take started at the computer itself is not explained.
    let unrecorded = if state == IndicatorState::Recording && (web || host.is_some()) {
        streams.iter().copied().filter(|k| ![take.map(|t| t.want), host].into_iter().flatten().any(|w| recorded(k, w))).collect()
    } else {
        Vec::new()
    };
    Indicator { state, streams, unrecorded }
}

#[cfg(test)]
mod tests {
    use super::*;
    use StreamKind::{Camera, Mic, Screen, Sound, Talk};

    fn take(paused: bool) -> Option<Take> {
        Some(Take { want: Want { screen: true, camera: true, mic: true, sound: true }, paused })
    }

    #[test]
    fn nothing_without_a_web_session_or_a_take() {
        // A paired host's session captures, and shows no item.
        assert_eq!(indicator(false, None, None, &[Screen, Camera, Mic]), Indicator::default());
    }

    #[test]
    fn watched_until_a_take_and_again_after_it() {
        assert_eq!(indicator(true, None, None, &[]), Indicator { state: IndicatorState::Watched, ..Indicator::default() });
        assert_eq!(indicator(true, None, None, &[Mic, Talk, Screen]).streams, [Screen, Mic], "in a fixed order, without talk");
        assert_eq!(indicator(true, take(false), None, &[Screen]).state, IndicatorState::Recording);
        assert_eq!(indicator(true, take(true), None, &[Screen]).state, IndicatorState::Watched);
    }

    #[test]
    fn a_take_without_a_web_session_shows_until_it_stops() {
        for paused in [false, true] {
            let i = indicator(false, take(paused), None, &[Screen, Sound]);
            assert_eq!((i.state, i.streams, i.unrecorded), (IndicatorState::Recording, vec![Screen, Sound], vec![]));
        }
    }

    #[test]
    fn what_a_web_take_leaves_out_is_not_called_recorded() {
        let without = Some(Take { want: Want { screen: true, camera: false, mic: true, sound: false }, paused: false });
        let i = indicator(true, without, None, &[Screen, Camera, Mic]);
        assert_eq!((i.streams, i.unrecorded), (vec![Screen, Camera, Mic], vec![Camera]));
    }

    #[test]
    fn what_the_sessions_mac_records_is_recording_too() {
        let host = Some(Want { screen: true, camera: false, mic: true, sound: false });
        // A paired Mac's session, and a lab Mac's (watched until then).
        for web in [false, true] {
            let i = indicator(web, None, host, &[Screen, Camera, Mic]);
            assert_eq!((i.state, i.streams, i.unrecorded), (IndicatorState::Recording, vec![Screen, Camera, Mic], vec![Camera]));
        }
        // With a take here as well, only what neither records is left out.
        let here = Some(Take { want: Want { screen: false, camera: true, mic: false, sound: false }, paused: false });
        assert_eq!(indicator(false, here, host, &[Screen, Camera, Mic]).unrecorded, []);
    }
}
