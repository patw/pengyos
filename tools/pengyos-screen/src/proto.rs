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
    Shot { path: String },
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
        assert!(Request::Type { text: "x".into() }.is_input() && !Request::Shot { path: "/x".into() }.is_input());
    }

    #[test]
    fn responses() {
        assert_eq!(ok(json!({"width": 3})), json!({"ok": true, "width": 3}));
        assert_eq!(err("locked"), json!({"ok": false, "error": "locked"}));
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
