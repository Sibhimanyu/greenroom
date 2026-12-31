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
/// its item until it stops.
pub fn indicator(web: bool, take: Option<Take>, captured: &[StreamKind]) -> Indicator {
    let state = match take {
        Some(t) if !t.paused || !web => IndicatorState::Recording,
        _ if web => IndicatorState::Watched,
        _ => return Indicator::default(),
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
    let unrecorded = match take {
        Some(t) if web && state == IndicatorState::Recording => streams.iter().copied().filter(|k| !recorded(k, t.want)).collect(),
        _ => Vec::new(),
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
        assert_eq!(indicator(false, None, &[Screen, Camera, Mic]), Indicator::default());
    }

    #[test]
    fn watched_until_a_take_and_again_after_it() {
        assert_eq!(indicator(true, None, &[]), Indicator { state: IndicatorState::Watched, ..Indicator::default() });
        assert_eq!(indicator(true, None, &[Mic, Talk, Screen]).streams, [Screen, Mic], "in a fixed order, without talk");
        assert_eq!(indicator(true, take(false), &[Screen]).state, IndicatorState::Recording);
        assert_eq!(indicator(true, take(true), &[Screen]).state, IndicatorState::Watched);
    }

    #[test]
    fn a_take_without_a_web_session_shows_until_it_stops() {
        for paused in [false, true] {
            let i = indicator(false, take(paused), &[Screen, Sound]);
            assert_eq!((i.state, i.streams, i.unrecorded), (IndicatorState::Recording, vec![Screen, Sound], vec![]));
        }
    }

    #[test]
    fn what_a_web_take_leaves_out_is_not_called_recorded() {
        let without = Some(Take { want: Want { screen: true, camera: false, mic: true, sound: false }, paused: false });
        let i = indicator(true, without, &[Screen, Camera, Mic]);
        assert_eq!((i.streams, i.unrecorded), (vec![Screen, Camera, Mic], vec![Camera]));
    }
}
