//! What the helper's encoders should make, from what the slowest healthy browser can take.
//!
//! The recording and the browsers share the same encoded frames, so **the recording comes first**:
//! while one runs the screen is never encoded below [`RECORDING_FLOOR`] of its normal rate, and the
//! camera never below its normal rate, however slow a browser is (that browser loses frames).

/// The share of the normal screen rate a recording is never taken below (2.45 Mbit/s at 1080p).
pub const RECORDING_FLOOR: f64 = 0.7;
/// The floors with no recording.
const SCREEN_FLOOR: u32 = 800_000;
const CAMERA_FLOOR: u32 = 400_000;
/// Sound, packet headers and retransmissions, taken off the estimate first.
const OVERHEAD: u32 = 150_000;
/// An estimate below this is a browser in trouble, not a measure of the network.
pub const HEALTHY_MIN: u64 = 500_000;

/// The normal average rate for a picture, as `StageEncoderRules.averageBitrate` in the helper.
pub fn normal(width: u32, height: u32) -> u32 {
    let scaled = (3_500_000.0 * f64::from(width) * f64::from(height) / (1920.0 * 1080.0)).round();
    (scaled as u32).clamp(1_000_000, 12_000_000)
}

/// The rates for the screen and camera encoders (`normal` rates in). `estimate`: the lowest among
/// healthy browsers, `None` with no browser to follow. Never above normal.
pub fn targets(estimate: Option<u64>, screen: u32, camera: u32, recording: bool) -> (u32, u32) {
    let Some(estimate) = estimate else { return (screen, camera) };
    let available = (estimate.min(u64::from(u32::MAX)) as f64 * 0.85) as u32;
    let available = available.saturating_sub(OVERHEAD);
    let (screen_floor, camera_floor) = if recording {
        (((f64::from(screen) * RECORDING_FLOOR) as u32).min(screen), camera)
    } else {
        (SCREEN_FLOOR.min(screen), CAMERA_FLOOR.min(camera))
    };
    // The camera gives way first: the screen is what is being tested.
    let camera_rate = available.saturating_sub(screen).clamp(camera_floor, camera);
    let screen_rate = available.saturating_sub(camera_rate).clamp(screen_floor, screen);
    (screen_rate, camera_rate)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_fast_network_gets_the_normal_rates_and_never_more() {
        assert_eq!(targets(Some(100_000_000), 3_500_000, 1_000_000, false), (3_500_000, 1_000_000));
        assert_eq!(targets(None, 3_500_000, 1_000_000, false), (3_500_000, 1_000_000));
    }

    #[test]
    fn a_slow_network_takes_from_the_camera_first() {
        let (screen, camera) = targets(Some(4_500_000), 3_500_000, 1_000_000, false);
        assert_eq!(camera, CAMERA_FLOOR);
        assert!(screen < 3_500_000 && screen > 3_000_000, "{screen}");
        assert_eq!(targets(Some(HEALTHY_MIN), 3_500_000, 1_000_000, false), (SCREEN_FLOOR, CAMERA_FLOOR));
    }

    #[test]
    fn a_recording_keeps_its_floor() {
        assert_eq!(targets(Some(HEALTHY_MIN), 3_500_000, 1_000_000, true), (2_450_000, 1_000_000));
    }

    #[test]
    fn normal_follows_the_helpers_rule() {
        assert_eq!(normal(1920, 1080), 3_500_000);
        assert_eq!(normal(640, 360), 1_000_000);
        assert_eq!(normal(3840, 2160), 12_000_000);
    }
}
