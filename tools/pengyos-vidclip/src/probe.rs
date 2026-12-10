//! ffprobe-backed media information (port of MediaProbe).
//!
//! Shells out to the system `ffprobe` with
//! `-v error -print_format json -show_format -show_streams` and parses the
//! JSON. The parsing half is pure (`parse_probe_json`) so it is unit-testable
//! without a binary.

use serde_json::Value;

use crate::resolve_binary;

/// Parsed metadata for a media file. Fields describe the *primary* video and
/// audio streams (the first of each). `valid` is false and `error` is set when
/// probing fails.
#[derive(Clone, Debug, Default)]
pub struct MediaInfo {
    pub valid: bool,
    pub file_path: String,

    /// Container duration, seconds.
    pub duration_seconds: f64,
    /// Video pixel width.
    pub width: u32,
    /// Video pixel height.
    pub height: u32,
    /// Video frame rate (0.0 when unknown).
    pub fps: f64,
    /// Audio sample rate, Hz.
    pub sample_rate: u32,
    /// Audio channel count.
    pub channels: u32,

    /// e.g. "h264", "hevc", "vp9" (empty when no video stream).
    pub video_codec: String,
    /// e.g. "aac", "opus" (empty when no audio stream).
    pub audio_codec: String,
    /// `format_name`, e.g. "mov,mp4,m4a,3gp,3g2,mj2".
    pub container: String,

    /// Populated when `valid == false`.
    pub error: String,
}

impl MediaInfo {
    pub fn has_video(&self) -> bool {
        !self.video_codec.is_empty()
    }

    pub fn has_audio(&self) -> bool {
        !self.audio_codec.is_empty()
    }

    /// Duration in whole milliseconds (0 when unknown).
    pub fn duration_ms(&self) -> i64 {
        (self.duration_seconds * 1000.0).round() as i64
    }
}

/// Absolute path to the `ffprobe` executable.
pub fn ffprobe_path() -> String {
    resolve_binary("ffprobe")
}

/// Absolute path to the `ffmpeg` executable.
pub fn ffmpeg_path() -> String {
    resolve_binary("ffmpeg")
}

/// Parse a `num/den` frame-rate string (e.g. "30/1", "24000/1001") into a
/// double. Returns 0.0 for empty/invalid input or a zero denominator.
pub fn parse_frame_rate(rate: &str) -> f64 {
    let mut parts = rate.split('/');
    let (Some(n), Some(d)) = (parts.next(), parts.next()) else {
        return 0.0;
    };
    if parts.next().is_some() {
        return 0.0;
    }
    let (Ok(n), Ok(d)) = (n.trim().parse::<f64>(), d.trim().parse::<f64>()) else {
        return 0.0;
    };
    if d == 0.0 {
        return 0.0;
    }
    n / d
}

fn json_f64(v: &Value, key: &str) -> f64 {
    v.get(key)
        .map(|x| match x {
            Value::String(s) => s.parse::<f64>().unwrap_or(0.0),
            Value::Number(n) => n.as_f64().unwrap_or(0.0),
            _ => 0.0,
        })
        .unwrap_or(0.0)
}

fn json_str(v: &Value, key: &str) -> String {
    v.get(key)
        .and_then(|x| x.as_str())
        .unwrap_or("")
        .to_string()
}

fn json_u32(v: &Value, key: &str) -> u32 {
    v.get(key)
        .map(|x| match x {
            Value::String(s) => s.parse::<u32>().unwrap_or(0),
            Value::Number(n) => n.as_u64().unwrap_or(0) as u32,
            _ => 0,
        })
        .unwrap_or(0)
}

/// Parse an ffprobe JSON document produced with
/// `-print_format json -show_format -show_streams`. `file_path` is stored
/// verbatim into the result.
pub fn parse_probe_json(doc: &Value, file_path: &str) -> MediaInfo {
    let mut info = MediaInfo {
        file_path: file_path.to_string(),
        ..Default::default()
    };

    if !doc.is_object() {
        info.error = "Invalid ffprobe JSON output.".into();
        return info;
    }

    let format = &doc["format"];
    info.container = json_str(format, "format_name");
    info.duration_seconds = json_f64(format, "duration");

    if let Some(streams) = doc.get("streams").and_then(|s| s.as_array()) {
        for s in streams {
            let ctype = json_str(s, "codec_type");
            if ctype == "video" && info.video_codec.is_empty() {
                info.video_codec = json_str(s, "codec_name");
                info.width = json_u32(s, "width");
                info.height = json_u32(s, "height");
                // Prefer the average frame rate; fall back to the nominal one.
                info.fps = parse_frame_rate(&json_str(s, "avg_frame_rate"));
                if info.fps <= 0.0 {
                    info.fps = parse_frame_rate(&json_str(s, "r_frame_rate"));
                }
            } else if ctype == "audio" && info.audio_codec.is_empty() {
                info.audio_codec = json_str(s, "codec_name");
                info.sample_rate = json_u32(s, "sample_rate");
                info.channels = json_u32(s, "channels");
            }
        }
    }

    if info.video_codec.is_empty() && info.audio_codec.is_empty() {
        info.error = "No video or audio stream found.".into();
        return info;
    }

    info.valid = true;
    info
}

/// Probe `file_path` and return parsed media info. On failure `info.valid` is
/// false and `info.error` is populated.
pub fn probe(file_path: &str) -> MediaInfo {
    let mut info = MediaInfo {
        file_path: file_path.to_string(),
        ..Default::default()
    };

    if !std::path::Path::new(file_path).exists() {
        info.error = format!("File does not exist: {file_path}");
        return info;
    }

    let output = std::process::Command::new(ffprobe_path())
        .args([
            "-v",
            "error",
            "-print_format",
            "json",
            "-show_format",
            "-show_streams",
            file_path,
        ])
        .output();

    let output = match output {
        Ok(o) => o,
        Err(e) => {
            info.error = format!("Failed to start ffprobe: {e}");
            return info;
        }
    };

    if !output.status.success() {
        info.error = format!(
            "ffprobe failed: {}",
            String::from_utf8_lossy(&output.stderr).trim()
        );
        return info;
    }

    let doc: Value = match serde_json::from_slice(&output.stdout) {
        Ok(d) => d,
        Err(e) => {
            info.error = format!("Failed to parse ffprobe output: {e}");
            return info;
        }
    };

    parse_probe_json(&doc, file_path)
}

/// Human-readable one-line summary of probe info for the info line
/// (resolution · fps · codecs · duration). Pure — testable without a file.
pub fn format_info(info: &MediaInfo) -> String {
    let mut parts = Vec::new();
    if info.has_video() {
        parts.push(format!("{}x{}", info.width, info.height));
        if info.fps > 0.0 {
            parts.push(format!("{:.3} fps", info.fps));
        }
        parts.push(info.video_codec.clone());
    }
    if info.has_audio() {
        parts.push(info.audio_codec.clone());
        if info.sample_rate > 0 {
            parts.push(format!("{} Hz", info.sample_rate));
        }
    }
    let dur = format_clock(info.duration_ms());
    parts.push(format!("duration {dur}"));
    parts.join(" · ")
}

/// Format a millisecond timestamp as "MM:SS.mmm" (no hours). Pure.
pub fn format_time(ms: i64) -> String {
    let ms = ms.max(0);
    let m = ms / 60000;
    let s = (ms % 60000) / 1000;
    let frac = ms % 1000;
    format!("{m:02}:{s:02}.{frac:03}")
}

/// Format a millisecond timestamp as "HH:MM:SS.mmm" (clock readout). Pure.
pub fn format_clock(ms: i64) -> String {
    let ms = ms.max(0);
    let h = ms / 3600000;
    let m = (ms / 60000) % 60;
    let s = (ms / 1000) % 60;
    let frac = ms % 1000;
    format!("{h:02}:{m:02}:{s:02}.{frac:03}")
}

/// Format a millisecond span as "Ss", "M:SSs" or "H:MM:SSs". Pure.
pub fn format_span(ms: i64) -> String {
    let ms = ms.max(0);
    let h = ms / 3600000;
    let m = (ms / 60000) % 60;
    let s = (ms / 1000) % 60;
    if h > 0 {
        format!("{h}:{m:02}:{s:02}s")
    } else if m > 0 {
        format!("{m}:{s:02}s")
    } else {
        format!("{s}s")
    }
}