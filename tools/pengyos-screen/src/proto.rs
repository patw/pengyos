//! What the CLI and the daemon say to each other over the socket: one JSON
//! line each way. Plus the PNG writer for `shot`. No portal, no Wayland here,
//! so all of it is testable without a desktop.

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

pub const BTN_LEFT: i32 = 0x110;
pub const BTN_RIGHT: i32 = 0x111;
pub const BTN_MIDDLE: i32 = 0x112;

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "op", rename_all = "snake_case")]
pub enum Request {
    Status,
    /// Open the portal session (waiting up to `wait` seconds for the person to
    /// answer COSMIC's dialog when there is no stored grant).
    Start { wait: u64 },
    /// `crop`: a region of the screen; `scale`: the picture's size as a fraction
    /// of the screen's, 1 = full size. Below 1 it shrinks by a whole factor (a box
    /// average, so text stays readable); above 1 it grows by one (nearest
    /// neighbour, for reading small UI without guessing).
    Shot {
        path: String,
        #[serde(default)]
        crop: Option<Region>,
        #[serde(default = "one")]
        scale: f64,
    },
    /// Until the screen (or `region`) has not changed for `settle_ms`; with
    /// `change`, first until it changes at all. Fails after `timeout_ms`.
    Wait {
        #[serde(default)]
        region: Option<Region>,
        #[serde(default)]
        change: bool,
        settle_ms: u64,
        timeout_ms: u64,
    },
    Move { x: f64, y: f64 },
    Click { x: f64, y: f64, button: i32, count: u8 },
    Drag { x1: f64, y1: f64, x2: f64, y2: f64 },
    Scroll { x: f64, y: f64, steps: i32 },
    Keys { codes: Vec<i32> },
    Type { text: String },
    Windows,
    /// Close the session and exit (revoke).
    Stop,
}

fn one() -> f64 {
    1.0
}

/// A rectangle of the screen, in the picture's pixels.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub struct Region {
    pub x: u32,
    pub y: u32,
    pub w: u32,
    pub h: u32,
}

impl Region {
    /// The region, checked against a width x height screen.
    pub fn within(self, width: u32, height: u32) -> Result<Region, String> {
        if self.w == 0 || self.h == 0 || self.x.saturating_add(self.w) > width || self.y.saturating_add(self.h) > height {
            return Err(format!(
                "the region {}x{} at {},{} is not inside the {width}x{height} screen",
                self.w, self.h, self.x, self.y
            ));
        }
        Ok(self)
    }
}

impl Request {
    /// Input that a locked session must refuse.
    pub fn is_input(&self) -> bool {
        matches!(
            self,
            Request::Move { .. }
                | Request::Click { .. }
                | Request::Drag { .. }
                | Request::Scroll { .. }
                | Request::Keys { .. }
                | Request::Type { .. }
        )
    }
}

pub fn ok(data: Value) -> Value {
    let mut v = json!({ "ok": true });
    if let (Value::Object(m), Value::Object(d)) = (&mut v, data) {
        m.extend(d);
    }
    v
}

pub fn err(msg: impl Into<String>) -> Value {
    json!({ "ok": false, "error": msg.into() })
}

/// Pixel layout of a captured frame, as PipeWire delivered it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Layout {
    Rgba,
    Rgbx,
    Bgra,
    Bgrx,
}

/// A frame as RGB rows, for the PNG (alpha dropped: a screen is opaque).
pub fn to_rgb(width: usize, height: usize, stride: usize, layout: Layout, data: &[u8]) -> Result<Vec<u8>, String> {
    if stride < width * 4 || data.len() < stride * (height.saturating_sub(1)) + width * 4 {
        return Err(format!("frame of {} bytes is short for {width}x{height} (stride {stride})", data.len()));
    }
    let bgr = matches!(layout, Layout::Bgra | Layout::Bgrx);
    let mut out = Vec::with_capacity(width * height * 3);
    for row in 0..height {
        let line = &data[row * stride..row * stride + width * 4];
        for px in line.chunks_exact(4) {
            if bgr {
                out.extend_from_slice(&[px[2], px[1], px[0]]);
            } else {
                out.extend_from_slice(&px[..3]);
            }
        }
    }
    Ok(out)
}

/// RGB rows of a region of an RGB picture `width` wide.
pub fn crop(rgb: &[u8], width: u32, r: Region) -> Vec<u8> {
    let (w, x) = (r.w as usize * 3, r.x as usize * 3);
    let mut out = Vec::with_capacity(w * r.h as usize);
    for row in r.y as usize..(r.y + r.h) as usize {
        let start = row * width as usize * 3 + x;
        out.extend_from_slice(&rgb[start..start + w]);
    }
    out
}

/// Shrink an RGB picture by `d` each way, each output pixel the average of a d x d
/// box (edge pixels that do not fill a box are dropped). Returns it and its size.
pub fn downscale(rgb: &[u8], width: u32, height: u32, d: u32) -> (Vec<u8>, u32, u32) {
    if d <= 1 {
        return (rgb.to_vec(), width, height);
    }
    let (ow, oh) = (width / d, height / d);
    let mut out = Vec::with_capacity((ow * oh * 3) as usize);
    let n = d * d;
    for oy in 0..oh {
        for ox in 0..ow {
            let mut sum = [0u32; 3];
            for dy in 0..d {
                let row = ((oy * d + dy) * width + ox * d) as usize * 3;
                for dx in 0..d as usize {
                    for c in 0..3 {
                        sum[c] += rgb[row + dx * 3 + c] as u32;
                    }
                }
            }
            out.extend(sum.iter().map(|v| ((v + n / 2) / n) as u8));
        }
    }
    (out, ow, oh)
}

/// Grow an RGB picture by `u` each way, nearest neighbour: no new colours and no
/// blur, so text stays crisp, and the mapping back to the screen stays exact
/// (screen X = origin + x / u). Returns it and its size.
pub fn upscale(rgb: &[u8], width: u32, height: u32, u: u32) -> (Vec<u8>, u32, u32) {
    if u <= 1 {
        return (rgb.to_vec(), width, height);
    }
    let (ow, oh) = (width * u, height * u);
    let (w, uw) = (width as usize, u as usize);
    let mut out = vec![0u8; ow as usize * oh as usize * 3];
    for y in 0..oh as usize {
        let row = (y / uw) * w * 3;
        for x in 0..ow as usize {
            let s = row + (x / uw) * 3;
            let d = (y * ow as usize + x) * 3;
            out[d..d + 3].copy_from_slice(&rgb[s..s + 3]);
        }
    }
    (out, ow, oh)
}

/// A fingerprint of a region of a raw frame (any byte layout): equal pictures,
/// equal hashes. FNV-1a over 8-byte words, so a full 1080p frame takes a few ms.
pub fn region_hash(data: &[u8], stride: usize, r: Region) -> u64 {
    let mut h: u64 = 0xcbf2_9ce4_8422_2325;
    for row in r.y as usize..(r.y + r.h) as usize {
        let start = row * stride + r.x as usize * 4;
        let end = (start + r.w as usize * 4).min(data.len());
        if start >= end {
            break;
        }
        let line = &data[start..end];
        let mut words = line.chunks_exact(8);
        for w in &mut words {
            h ^= u64::from_le_bytes(w.try_into().expect("8 bytes"));
            h = h.wrapping_mul(0x0100_0000_01b3);
        }
        for b in words.remainder() {
            h ^= *b as u64;
            h = h.wrapping_mul(0x0100_0000_01b3);
        }
    }
    h
}

pub fn write_png(path: &std::path::Path, width: u32, height: u32, rgb: &[u8]) -> Result<(), String> {
    let tmp = path.with_extension("png.part");
    let f = std::fs::File::create(&tmp).map_err(|e| format!("{}: {e}", tmp.display()))?;
    let mut enc = png::Encoder::new(std::io::BufWriter::new(f), width, height);
    enc.set_color(png::ColorType::Rgb);
    enc.set_depth(png::BitDepth::Eight);
    enc.set_compression(png::Compression::Fast);
    let mut w = enc.write_header().map_err(|e| e.to_string())?;
    w.write_image_data(rgb).map_err(|e| e.to_string())?;
    w.finish().map_err(|e| e.to_string())?;
    std::fs::rename(&tmp, path).map_err(|e| format!("{}: {e}", path.display()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn requests_round_trip_as_one_line_json() {
        for r in [
            Request::Status,
            Request::Click { x: 10.0, y: 20.5, button: BTN_LEFT, count: 2 },
            Request::Type { text: "héllo\n".into() },
            Request::Keys { codes: vec![29, 31] },
        ] {
            let line = serde_json::to_string(&r).unwrap();
            assert!(!line.contains('\n'));
            assert_eq!(serde_json::from_str::<Request>(&line).unwrap(), r);
        }
        assert_eq!(serde_json::to_string(&Request::Windows).unwrap(), r#"{"op":"windows"}"#);
        assert!(Request::Type { text: "x".into() }.is_input() && !Request::Shot { path: "/x".into(), crop: None, scale: 1.0 }.is_input());
        // An older CLI's shot (no crop, no scale) still reads, and a 0.2.0 CLI's
        // whole-number scale (there was no upscale) reads as the same factor.
        assert_eq!(serde_json::from_str::<Request>(r#"{"op":"shot","path":"/x"}"#).unwrap(),
                   Request::Shot { path: "/x".into(), crop: None, scale: 1.0 });
        assert_eq!(serde_json::from_str::<Request>(r#"{"op":"shot","path":"/x","scale":2}"#).unwrap(),
                   Request::Shot { path: "/x".into(), crop: None, scale: 2.0 });
    }

    #[test]
    fn responses() {
        assert_eq!(ok(json!({"width": 3})), json!({"ok": true, "width": 3}));
        assert_eq!(err("locked"), json!({"ok": false, "error": "locked"}));
    }

    #[test]
    fn crop_downscale_and_region_hash() {
        // 4x2 RGB: pixel i has the value 10*i in every channel.
        let rgb: Vec<u8> = (0..8u8).flat_map(|i| [i * 10; 3]).collect();
        let r = Region { x: 1, y: 0, w: 2, h: 2 };
        assert_eq!(crop(&rgb, 4, r), [10, 10, 10, 20, 20, 20, 50, 50, 50, 60, 60, 60]);
        assert!(Region { x: 3, y: 0, w: 2, h: 1 }.within(4, 2).is_err());
        assert!(Region { x: 0, y: 0, w: 0, h: 1 }.within(4, 2).is_err());
        assert_eq!(r.within(4, 2), Ok(r));
        // Halved: each output pixel averages a 2x2 box (0,10,40,50 -> 25; 20,30,60,70 -> 45).
        let (small, w, h) = downscale(&rgb, 4, 2, 2);
        assert_eq!((w, h), (2, 1));
        assert_eq!(small, [25, 25, 25, 45, 45, 45]);
        assert_eq!(downscale(&rgb, 4, 2, 1).0, rgb);
        // Doubled: nearest neighbour, so a 2x1 becomes 4x2 with each pixel repeated.
        let (big, w, h) = upscale(&[1, 2, 3, 4, 5, 6], 2, 1, 2);
        assert_eq!((w, h), (4, 2));
        assert_eq!(big, [1, 2, 3, 1, 2, 3, 4, 5, 6, 4, 5, 6, 1, 2, 3, 1, 2, 3, 4, 5, 6, 4, 5, 6]);
        assert_eq!(upscale(&rgb, 4, 2, 1).0, rgb);
        // Raw 4-byte pixels, stride 16 (4 px): a change outside the region keeps its hash.
        let mut raw = vec![0u8; 32];
        let left = Region { x: 0, y: 0, w: 2, h: 2 };
        let before = region_hash(&raw, 16, left);
        raw[12] = 1; // pixel (3,0): outside
        assert_eq!(region_hash(&raw, 16, left), before);
        raw[16] = 1; // pixel (0,1): inside
        assert_ne!(region_hash(&raw, 16, left), before);
    }

    #[test]
    fn frames_become_rgb_and_a_png_that_reads_back() {
        // 2x1, stride 12 (4 bytes of row padding): one red and one blue pixel, BGRx.
        let bgrx = [0, 0, 255, 0, 255, 0, 0, 0, 9, 9, 9, 9];
        let rgb = to_rgb(2, 1, 12, Layout::Bgrx, &bgrx).unwrap();
        assert_eq!(rgb, [255, 0, 0, 0, 0, 255]);
        assert_eq!(to_rgb(1, 1, 4, Layout::Rgba, &[1, 2, 3, 4]).unwrap(), [1, 2, 3]);
        assert!(to_rgb(2, 2, 8, Layout::Rgba, &[0; 12]).is_err());
        let dir = std::env::temp_dir().join(format!("pengyos-screen-png-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let p = dir.join("shot.png");
        write_png(&p, 2, 1, &rgb).unwrap();
        let dec = png::Decoder::new(std::io::BufReader::new(std::fs::File::open(&p).unwrap()));
        let mut r = dec.read_info().unwrap();
        let mut buf = vec![0; r.output_buffer_size()];
        let info = r.next_frame(&mut buf).unwrap();
        assert_eq!((info.width, info.height), (2, 1));
        assert_eq!(&buf[..6], &rgb[..]);
        std::fs::remove_dir_all(&dir).ok();
    }
}
