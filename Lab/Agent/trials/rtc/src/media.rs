//! The synthetic stream in the shape the helper hands the agent (length-prefixed H.264 plus avcC, bare
//! Opus packets), and the one adapter the real agent would need: AVCC to the Annex B str0m packetizes.

pub struct Frame {
    /// The number burned into the picture.
    pub id: u32,
    pub is_key: bool,
    /// 4-byte length-prefixed NAL units, without parameter sets, as `H264Encoder.swift` emits them.
    pub avcc: Vec<u8>,
}

pub struct Video {
    pub sps: Vec<u8>,
    pub pps: Vec<u8>,
    pub frames: Vec<Frame>,
}

/// NAL units of an Annex B stream, start codes removed.
fn nals(data: &[u8]) -> Vec<&[u8]> {
    let mut starts = Vec::new();
    let mut i = 0;
    while i + 3 <= data.len() {
        if data[i..i + 3] == [0, 0, 1] {
            starts.push((i, i + 3));
            i += 3;
        } else {
            i += 1;
        }
    }
    (0..starts.len())
        .map(|n| {
            let mut end = starts.get(n + 1).map_or(data.len(), |s| s.0);
            while end > starts[n].1 && data[end - 1] == 0 {
                end -= 1;
            }
            &data[starts[n].1..end]
        })
        .filter(|n| !n.is_empty())
        .collect()
}

pub fn video(annexb: &[u8]) -> Video {
    let mut v = Video { sps: Vec::new(), pps: Vec::new(), frames: Vec::new() };
    for nal in nals(annexb) {
        match nal[0] & 0x1f {
            7 => v.sps = nal.to_vec(),
            8 => v.pps = nal.to_vec(),
            t @ (1 | 5) => {
                // first_mb_in_slice == 0 (a leading 1 bit) starts a new picture.
                if nal[1] & 0x80 != 0 {
                    v.frames.push(Frame { id: v.frames.len() as u32, is_key: t == 5, avcc: Vec::new() });
                }
                let f = v.frames.last_mut().expect("a stream starts with a first slice");
                f.avcc.extend_from_slice(&(nal.len() as u32).to_be_bytes());
                f.avcc.extend_from_slice(nal);
            }
            _ => {}
        }
    }
    v
}

/// What the agent would do per frame: start codes for lengths, parameter sets ahead of every key frame.
pub fn annexb(sps: &[u8], pps: &[u8], frame: &Frame) -> Vec<u8> {
    let mut out = Vec::with_capacity(frame.avcc.len() + 64);
    let mut put = |nal: &[u8]| {
        out.extend_from_slice(&[0, 0, 0, 1]);
        out.extend_from_slice(nal);
    };
    if frame.is_key {
        put(sps);
        put(pps);
    }
    let mut rest = &frame.avcc[..];
    while rest.len() >= 4 {
        let n = u32::from_be_bytes(rest[..4].try_into().unwrap()) as usize;
        let Some(nal) = rest.get(4..4 + n) else { break };
        put(nal);
        rest = &rest[4 + n..];
    }
    out
}

/// The packets of an Ogg Opus file, without its two header packets.
pub fn opus_packets(ogg: &[u8]) -> Vec<Vec<u8>> {
    let mut packets = Vec::new();
    let mut packet = Vec::new();
    let mut at = 0;
    while at + 27 <= ogg.len() && &ogg[at..at + 4] == b"OggS" {
        let count = ogg[at + 26] as usize;
        let lacing = &ogg[at + 27..at + 27 + count];
        let mut data = at + 27 + count;
        for &len in lacing {
            packet.extend_from_slice(&ogg[data..data + len as usize]);
            data += len as usize;
            if len < 255 {
                packets.push(std::mem::take(&mut packet));
            }
        }
        at = data;
    }
    packets.into_iter().skip(2).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn avcc_round_trip() {
        let stream = [
            0, 0, 0, 1, 0x67, 1, 0, 0, 0, 1, 0x68, 2, 0, 0, 1, 0x65, 0x88, 3, // key: SPS, PPS, slice
            0, 0, 0, 1, 0x41, 0x9a, 4, // delta
        ];
        let v = video(&stream);
        assert_eq!(v.frames.len(), 2);
        assert!(v.frames[0].is_key && !v.frames[1].is_key);
        assert_eq!(v.frames[0].avcc, [0, 0, 0, 3, 0x65, 0x88, 3]);
        assert_eq!(annexb(&v.sps, &v.pps, &v.frames[0]), [0, 0, 0, 1, 0x67, 1, 0, 0, 0, 1, 0x68, 2, 0, 0, 0, 1, 0x65, 0x88, 3]);
        assert_eq!(annexb(&v.sps, &v.pps, &v.frames[1]), [0, 0, 0, 1, 0x41, 0x9a, 4]);
    }
}
