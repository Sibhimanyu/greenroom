//! WifiCamWire frames (section 8), as `src/media.rs` builds them: kind, capture time (u64 big-endian microseconds on
//! the agent clock), payload.

pub const HEADER_LEN: usize = 9;
pub const H264_KEY: u8 = 1;
pub const H264_DELTA: u8 = 2;
pub const OPUS: u8 = 4;

pub fn frame(kind: u8, timestamp_us: u64, payload: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(HEADER_LEN + payload.len());
    out.push(kind);
    out.extend_from_slice(&timestamp_us.to_be_bytes());
    out.extend_from_slice(payload);
    out
}

/// (kind, stamp, payload). An empty payload is refused, as `WifiCamWire.parseFrameHeader` does.
pub fn parse(data: &[u8]) -> Option<(u8, u64, &[u8])> {
    if data.len() <= HEADER_LEN {
        return None;
    }
    let t = u64::from_be_bytes(data[1..9].try_into().ok()?);
    Some((data[0], t, &data[HEADER_LEN..]))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn header_is_kind_then_big_endian_time() {
        let f = frame(H264_DELTA, 0x0102_0304_0506_0708, &[0xAA]);
        assert_eq!(f, [2, 1, 2, 3, 4, 5, 6, 7, 8, 0xAA]);
        assert_eq!(parse(&f), Some((2, 0x0102_0304_0506_0708, &[0xAA][..])));
        assert_eq!(parse(&f[..9]), None);
    }
}
