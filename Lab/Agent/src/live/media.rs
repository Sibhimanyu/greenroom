//! The helper's H.264 (4-byte or shorter length-prefixed NAL units, parameter sets apart) in the
//! Annex B form the RTP packetizer takes. Nothing is encoded again.

use crate::media::AvcConfig;

/// Start codes for lengths, with the parameter sets ahead of every key frame. `None` for a frame
/// whose lengths do not add up.
pub fn annexb(config: &AvcConfig, frame: &[u8], key: bool) -> Option<Vec<u8>> {
    let mut out = Vec::with_capacity(frame.len() + 128);
    let mut put = |nal: &[u8]| {
        out.extend_from_slice(&[0, 0, 0, 1]);
        out.extend_from_slice(nal);
    };
    if key {
        config.sps.iter().chain(&config.pps).for_each(|set| put(set));
    }
    let n = config.nal_length_size;
    let mut rest = frame;
    while !rest.is_empty() {
        let len = rest.get(..n)?.iter().fold(0usize, |a, &b| (a << 8) | b as usize);
        let nal = rest.get(n..n + len)?;
        if len == 0 {
            return None;
        }
        put(nal);
        rest = &rest[n + len..];
    }
    Some(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn config(n: usize) -> AvcConfig {
        AvcConfig { sps: vec![vec![0x67, 1]], pps: vec![vec![0x68, 2]], nal_length_size: n }
    }

    #[test]
    fn a_key_frame_carries_the_parameter_sets_and_a_delta_does_not() {
        let frame = [0, 0, 0, 2, 0x65, 9, 0, 0, 0, 1, 0x06];
        assert_eq!(annexb(&config(4), &frame, true).unwrap(), [0, 0, 0, 1, 0x67, 1, 0, 0, 0, 1, 0x68, 2, 0, 0, 0, 1, 0x65, 9, 0, 0, 0, 1, 6]);
        assert_eq!(annexb(&config(4), &frame, false).unwrap(), [0, 0, 0, 1, 0x65, 9, 0, 0, 0, 1, 6]);
        assert_eq!(annexb(&config(2), &[0, 1, 0x41], false).unwrap(), [0, 0, 0, 1, 0x41]);
    }

    #[test]
    fn a_broken_frame_is_dropped() {
        for bad in [&[0, 0, 0, 9, 1][..], &[0, 0][..], &[0, 0, 0, 0][..]] {
            assert!(annexb(&config(4), bad, false).is_none());
        }
    }
}
