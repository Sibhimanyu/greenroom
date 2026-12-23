//! What a `device.levels` says (PROTOCOL.md 6.13) and when it is worth saying. A `None` value means this PC has no
//! such control; `volume` and `muted` are always set together.

use serde_json::{json, Value};

pub const POLL_SECONDS: f64 = 1.0;
/// Smaller moves than this are hardware rounding.
pub const TOLERANCE: f64 = 0.005;

pub fn clamp(level: f64) -> Option<f64> {
    level.is_finite().then(|| level.clamp(0.0, 1.0))
}

#[derive(Debug, Clone, Copy, Default, PartialEq)]
pub struct Levels {
    pub volume: Option<f64>,
    pub muted: Option<bool>,
    pub brightness: Option<f64>,
    pub bluetooth: Option<bool>,
}

impl Levels {
    pub fn new(volume: Option<f64>, muted: Option<bool>, brightness: Option<f64>) -> Levels {
        let volume = volume.and_then(clamp);
        Levels { volume, muted: volume.map(|_| muted.unwrap_or(false)), brightness: brightness.and_then(clamp), bluetooth: None }
    }

    /// With the Bluetooth radio's power (`None`: no radio, or one this PC does not let be switched).
    pub fn with_bluetooth(self, bluetooth: Option<bool>) -> Levels {
        Levels { bluetooth, ..self }
    }

    pub fn message(&self) -> Value {
        let mut m = json!({"type":"device.levels"});
        if let (Some(v), Some(muted)) = (self.volume, self.muted) {
            m["volume"] = json!(v);
            m["muted"] = json!(muted);
        }
        if let Some(b) = self.brightness {
            m["brightness"] = json!(b);
        }
        if let Some(on) = self.bluetooth {
            m["bluetooth"] = json!(on);
        }
        m
    }
}

/// Whether `new` differs enough from the last one sent (so a slow drift is still reported in the end).
pub fn changed(last: Option<&Levels>, new: &Levels) -> bool {
    let moved = |a: Option<f64>, b: Option<f64>| match (a, b) {
        (None, None) => false,
        (Some(a), Some(b)) => (a - b).abs() > TOLERANCE,
        _ => true,
    };
    last.is_none_or(|l| l.muted != new.muted || l.bluetooth != new.bluetooth || moved(l.volume, new.volume) || moved(l.brightness, new.brightness))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_missing_control_is_left_out() {
        assert_eq!(Levels::new(None, Some(true), Some(0.25)).message(), json!({"type":"device.levels","brightness":0.25}));
        assert_eq!(Levels::new(Some(1.4), None, None).message(), json!({"type":"device.levels","volume":1.0,"muted":false}));
        assert_eq!(Levels::new(Some(f64::NAN), None, None).message(), json!({"type":"device.levels"}));
    }

    #[test]
    fn small_moves_are_not_changes() {
        let a = Levels::new(Some(0.5), Some(false), Some(0.8));
        assert!(changed(None, &a));
        assert!(!changed(Some(&a), &Levels::new(Some(0.504), Some(false), Some(0.8))));
        assert!(changed(Some(&a), &Levels::new(Some(0.506), Some(false), Some(0.8))));
        assert!(changed(Some(&a), &Levels::new(Some(0.5), Some(true), Some(0.8))));
        assert!(changed(Some(&a), &Levels::new(Some(0.5), Some(false), None)));
        assert!(changed(Some(&a), &a.with_bluetooth(Some(false))));
        assert_eq!(Levels::default().with_bluetooth(Some(false)).message(), json!({"type":"device.levels","bluetooth":false}));
    }
}
