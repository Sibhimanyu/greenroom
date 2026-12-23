//! Media Foundation hands out Annex B (start codes, parameter sets in the stream). The host wants what the Swift
//! `H264Encoder` sends: length-prefixed NAL units (AVCC) and an `avcC` record plus codec string in `config`.

pub const NAL_IDR: u8 = 5;
pub const NAL_SPS: u8 = 7;
pub const NAL_PPS: u8 = 8;
pub const NAL_AUD: u8 = 9;

/// The NAL units of an Annex B buffer, without start codes (3 or 4 bytes) or trailing zeros.
pub fn split(data: &[u8]) -> Vec<&[u8]> {
    let mut starts = Vec::new();
    let mut i = 0;
    while i + 3 <= data.len() {
        if data[i] == 0 && data[i + 1] == 0 && data[i + 2] == 1 {
            starts.push(i + 3);
            i += 3;
        } else {
            i += 1;
        }
    }
    let mut out = Vec::with_capacity(starts.len());
    for (n, &s) in starts.iter().enumerate() {
        let mut end = starts.get(n + 1).map(|next| next - 3).unwrap_or(data.len());
        // A NAL unit never ends in a zero byte: these are padding or the first zero of a 4-byte start code.
        while end > s && data[end - 1] == 0 {
            end -= 1;
        }
        if end > s {
            out.push(&data[s..end]);
        }
    }
    out
}

pub fn nal_type(nal: &[u8]) -> u8 {
    nal.first().map(|b| b & 0x1F).unwrap_or(0)
}

/// One access unit, split into what goes in `config` and what goes on the wire.
#[derive(Debug, Default, PartialEq, Eq)]
pub struct AccessUnit {
    pub sps: Vec<Vec<u8>>,
    pub pps: Vec<Vec<u8>>,
    /// 4-byte length prefixed; parameter sets and access unit delimiters left out.
    pub avcc: Vec<u8>,
    pub is_key: bool,
}

pub fn access_unit(data: &[u8]) -> AccessUnit {
    let mut au = AccessUnit::default();
    for nal in split(data) {
        match nal_type(nal) {
            NAL_SPS => au.sps.push(nal.to_vec()),
            NAL_PPS => au.pps.push(nal.to_vec()),
            NAL_AUD => {}
            t => {
                au.is_key |= t == NAL_IDR;
                au.avcc.extend_from_slice(&(nal.len() as u32).to_be_bytes());
                au.avcc.extend_from_slice(nal);
            }
        }
    }
    au
}

/// The AVCDecoderConfigurationRecord (the same bytes as `build_avcc` in `src/media.rs`, 4-byte lengths).
pub fn avcc_record(sps: &[Vec<u8>], pps: &[Vec<u8>]) -> Option<Vec<u8>> {
    let first = sps.first()?;
    if first.len() < 4 || pps.is_empty() || sps.len() > 31 || pps.len() > 255 {
        return None;
    }
    let mut out = vec![1, first[1], first[2], first[3], 0xFF, 0xE0 | sps.len() as u8];
    for s in sps {
        out.extend_from_slice(&(s.len() as u16).to_be_bytes());
        out.extend_from_slice(s);
    }
    out.push(pps.len() as u8);
    for p in pps {
        out.extend_from_slice(&(p.len() as u16).to_be_bytes());
        out.extend_from_slice(p);
    }
    Some(out)
}

/// `avc1.` + profile, constraint flags and level as hex (RFC 6381), from the SPS.
pub fn codec_string(sps: &[u8]) -> Option<String> {
    match sps {
        [_, profile, compat, level, ..] => Some(format!("avc1.{profile:02x}{compat:02x}{level:02x}")),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const SPS: [u8; 5] = [0x67, 0x64, 0x00, 0x1F, 0xAC];
    const PPS: [u8; 4] = [0x68, 0xEE, 0x3C, 0x80];

    fn stream() -> Vec<u8> {
        let mut v = vec![0, 0, 0, 1, 0x09, 0xF0];
        v.extend([0, 0, 0, 1]);
        v.extend(SPS);
        v.extend([0, 0, 1]);
        v.extend(PPS);
        v.extend([0, 0, 1, 0x65, 0x88, 0x00, 0x00, 0x03, 0x01]);
        v
    }

    #[test]
    fn splits_on_three_and_four_byte_start_codes() {
        let s = stream();
        let nals = split(&s);
        assert_eq!(nals.len(), 4);
        assert_eq!(nals[1], SPS);
        assert_eq!(nals[2], PPS);
        // The emulation-prevention sequence 00 00 03 stays inside the slice.
        assert_eq!(nals[3], [0x65, 0x88, 0x00, 0x00, 0x03, 0x01]);
        assert!(split(&[]).is_empty());
        assert!(split(&[1, 2, 3]).is_empty());
        assert_eq!(split(&[0, 0, 1, 0x41, 9, 0, 0]), vec![&[0x41u8, 9][..]]);
    }

    #[test]
    fn a_key_frame_becomes_avcc_without_parameter_sets() {
        let au = access_unit(&stream());
        assert!(au.is_key);
        assert_eq!(au.sps, vec![SPS.to_vec()]);
        assert_eq!(au.pps, vec![PPS.to_vec()]);
        assert_eq!(au.avcc, [0, 0, 0, 6, 0x65, 0x88, 0x00, 0x00, 0x03, 0x01]);
        let delta = access_unit(&[0, 0, 0, 1, 0x41, 1, 2]);
        assert!(!delta.is_key);
        assert_eq!(delta.avcc, [0, 0, 0, 3, 0x41, 1, 2]);
    }

    #[test]
    fn avcc_record_and_codec_string_match_the_services() {
        let rec = avcc_record(&[SPS.to_vec()], &[PPS.to_vec()]).unwrap();
        assert_eq!(rec, [1, 0x64, 0x00, 0x1F, 0xFF, 0xE1, 0, 5, 0x67, 0x64, 0x00, 0x1F, 0xAC, 1, 0, 4, 0x68, 0xEE, 0x3C, 0x80]);
        assert_eq!(codec_string(&SPS).unwrap(), "avc1.64001f");
        assert!(avcc_record(&[], &[PPS.to_vec()]).is_none());
        assert!(avcc_record(&[SPS.to_vec()], &[]).is_none());
        assert!(codec_string(&[0x67]).is_none());
    }
}
