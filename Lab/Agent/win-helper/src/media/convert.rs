//! BGRA pictures to NV12 (BT.709, limited range) at the size that is streamed. A CPU converter: it works the same for
//! the screen, the camera and every encoder, and splits the rows over a few threads.

/// A BGRA picture. `stride` is bytes per row.
pub struct Bgra<'a> {
    pub data: &'a [u8],
    pub width: usize,
    pub height: usize,
    pub stride: usize,
}

pub fn nv12_len(width: usize, height: usize) -> usize {
    width * height * 3 / 2
}

/// `dst` becomes a `w` x `h` NV12 picture (both even), scaled bilinearly from `src`.
pub fn bgra_to_nv12(src: &Bgra, w: usize, h: usize, dst: &mut Vec<u8>) {
    dst.resize(nv12_len(w, h), 0);
    if src.width == 0 || src.height == 0 || src.stride < src.width * 4 || src.data.len() < (src.height - 1) * src.stride + src.width * 4 {
        dst[..w * h].fill(16);
        dst[w * h..].fill(128);
        return;
    }
    let columns = positions(src.width, w);
    let rows = positions(src.height, h);
    let (luma, chroma) = dst.split_at_mut(w * h);
    let threads = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(1).min(4);
    // Bands of whole row pairs, so each thread owns its chroma rows.
    let pairs = (h / 2).div_ceil(threads).max(1);
    std::thread::scope(|scope| {
        for (band, (y_band, uv_band)) in luma.chunks_mut(pairs * 2 * w).zip(chroma.chunks_mut(pairs * w)).enumerate() {
            let (columns, rows) = (&columns, &rows);
            scope.spawn(move || {
                let mut upper = vec![[0i32; 3]; w];
                let mut lower = vec![[0i32; 3]; w];
                for (pair, uv) in uv_band.chunks_mut(w).enumerate() {
                    let y = (band * pairs + pair) * 2;
                    sample_row(src, columns, rows[y], &mut upper);
                    sample_row(src, columns, rows[y + 1], &mut lower);
                    let out = &mut y_band[pair * 2 * w..(pair + 1) * 2 * w];
                    for (x, p) in upper.iter().chain(lower.iter()).enumerate() {
                        out[x] = luma_of(p);
                    }
                    for x in (0..w).step_by(2) {
                        let mut sum = [0i32; 3];
                        for c in 0..3 {
                            sum[c] = (upper[x][c] + upper[x + 1][c] + lower[x][c] + lower[x + 1][c] + 2) / 4;
                        }
                        let [b, g, r] = sum;
                        uv[x] = (((-26 * r - 87 * g + 112 * b + 128) >> 8) + 128).clamp(16, 240) as u8;
                        uv[x + 1] = (((112 * r - 102 * g - 10 * b + 128) >> 8) + 128).clamp(16, 240) as u8;
                    }
                }
            });
        }
    });
}

fn luma_of(p: &[i32; 3]) -> u8 {
    let [b, g, r] = *p;
    (((47 * r + 157 * g + 16 * b + 128) >> 8) + 16).clamp(16, 235) as u8
}

/// For each output coordinate: the two source samples and the weight (0..=256) of the second.
fn positions(source: usize, out: usize) -> Vec<(usize, usize, i32)> {
    (0..out)
        .map(|i| {
            let at = ((i as f64 + 0.5) * source as f64 / out as f64 - 0.5).clamp(0.0, (source - 1) as f64);
            let first = at.floor() as usize;
            (first, (first + 1).min(source - 1), ((at - first as f64) * 256.0) as i32)
        })
        .collect()
}

fn sample_row(src: &Bgra, columns: &[(usize, usize, i32)], row: (usize, usize, i32), out: &mut [[i32; 3]]) {
    let (y0, y1, wy) = row;
    let a = &src.data[y0 * src.stride..][..src.width * 4];
    let b = &src.data[y1 * src.stride..][..src.width * 4];
    for (o, &(x0, x1, wx)) in out.iter_mut().zip(columns) {
        for c in 0..3 {
            let top = a[x0 * 4 + c] as i32 * (256 - wx) + a[x1 * 4 + c] as i32 * wx;
            let bottom = b[x0 * 4 + c] as i32 * (256 - wx) + b[x1 * 4 + c] as i32 * wx;
            o[c] = (top * (256 - wy) + bottom * wy + (1 << 15)) >> 16;
        }
    }
}

/// An arrow pointer drawn into a tightly packed BGRA picture at (`x`, `y`). Desktop duplication, unlike
/// Windows.Graphics.Capture, does not put the cursor in the picture.
#[cfg_attr(not(windows), allow(dead_code))]
pub fn draw_cursor(pixels: &mut [u8], width: usize, height: usize, x: i32, y: i32) {
    for row in 0..18i32 {
        let span = if row < 13 { row + 1 } else { 5 };
        for col in 0..span {
            let (px, py) = (x + col, y + row);
            if px < 0 || py < 0 || px >= width as i32 || py >= height as i32 {
                continue;
            }
            let edge = col == 0 || col == span - 1 || row == 17 || row == 12;
            let v = if edge { 0 } else { 255 };
            let at = (py as usize * width + px as usize) * 4;
            if let Some(p) = pixels.get_mut(at..at + 4) {
                p.copy_from_slice(&[v, v, v, 255]);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn solid(w: usize, h: usize, bgr: [u8; 3]) -> Vec<u8> {
        [bgr[0], bgr[1], bgr[2], 255].repeat(w * h)
    }

    fn convert(data: &[u8], sw: usize, sh: usize, w: usize, h: usize) -> Vec<u8> {
        let mut out = Vec::new();
        bgra_to_nv12(&Bgra { data, width: sw, height: sh, stride: sw * 4 }, w, h, &mut out);
        out
    }

    #[test]
    fn primaries_are_bt709_limited_range() {
        for (bgr, y, u, v) in [([0, 0, 0], 16, 128, 128), ([255, 255, 255], 235, 128, 128), ([0, 0, 255], 63, 102, 240), ([255, 0, 0], 32, 240, 118)] {
            let out = convert(&solid(8, 8, bgr), 8, 8, 4, 4);
            assert_eq!(out.len(), 24);
            for (got, want) in [(out[0], y), (out[16], u), (out[17], v)] {
                assert!((got as i32 - want).abs() <= 1, "{bgr:?}: {got} not {want}");
            }
        }
    }

    #[test]
    fn scaling_keeps_the_halves_where_they_were() {
        let (w, h) = (64, 66);
        let mut data = solid(w, h, [0, 0, 0]);
        for y in 0..h {
            for x in w / 2..w {
                data[(y * w + x) * 4..(y * w + x) * 4 + 3].fill(255);
            }
        }
        let out = convert(&data, w, h, 16, 18);
        for row in 0..18 {
            assert_eq!((out[row * 16], out[row * 16 + 15]), (16, 235), "row {row}");
        }
    }

    #[test]
    fn a_short_buffer_gives_black_instead_of_a_panic() {
        let out = convert(&[0; 10], 8, 8, 4, 4);
        assert_eq!((out[0], out[20]), (16, 128));
    }

    #[test]
    fn the_cursor_stays_inside_the_picture() {
        let mut p = solid(20, 20, [9, 9, 9]);
        draw_cursor(&mut p, 20, 20, 18, 18);
        draw_cursor(&mut p, 20, 20, -5, -5);
        assert_eq!(&p[(18 * 20 + 18) * 4..][..3], [0, 0, 0]);
    }
}
