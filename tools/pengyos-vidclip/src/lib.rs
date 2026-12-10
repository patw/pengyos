//! vidclip — a native Rust video clipper for PengyOS.
//!
//! Port of VidClipQT (C++20/Qt6, see `~/Personal/VidClipQT/spec.md`): load a
//! video, drag IN/OUT markers on a timeline scrubber, export the selected
//! range re-encoded (or stream-copied) with loudness-normalized audio.
//!
//! Module map (mirrors the Qt `src/` layout):
//! - [`probe`]     — ffprobe-backed media info (MediaProbe)
//! - [`timeline`]  — scrubber math: markers, snapping, ms<->px (TimelineWidget)
//! - [`export`]    — FFmpeg export command builder + runner (ExportEngine)
//! - [`decode`]    — frame/audio decode streams off ffmpeg (ScrubPreview+)
//! - [`audio`]     — ALSA output via runtime dlopen (new; Qt used QAudioOutput)
//! - [`player`]    — playback engine: frame clock + audio + position (VideoController+)
//! - [`app`]       — the libcosmic window (MainWindow), behind the `cosmic` feature

pub mod audio;
pub mod decode;
pub mod export;
pub mod player;
pub mod probe;
pub mod timeline;

#[cfg(feature = "cosmic")]
pub mod app;

/// Locate `name` on `PATH`. Returns `name` itself when not found so callers
/// can still attempt to launch it and surface a clear error (same policy as
/// the Qt `resolveBinary`, minus the bundled-fallback path which this port
/// does not ship).
pub fn resolve_binary(name: &str) -> String {
    if let Ok(path) = std::env::var("PATH") {
        for dir in path.split(':') {
            if dir.is_empty() {
                continue;
            }
            let candidate = std::path::Path::new(dir).join(name);
            if candidate.is_file() {
                return candidate.to_string_lossy().into_owned();
            }
        }
    }
    name.to_string()
}

/// Format a seconds value for the ffmpeg command line: up to 3 decimals with
/// trailing zeros (and a trailing dot) trimmed — 1.5 → "1.5", 2.0 → "2",
/// 0 → "0". Mirrors the Qt `num()` helper in ExportEngine.cpp.
pub fn format_seconds(v: f64) -> String {
    let mut s = format!("{v:.3}");
    while s.ends_with('0') {
        s.pop();
    }
    if s.ends_with('.') {
        s.pop();
    }
    if s.is_empty() || s == "-" {
        s = "0".into();
    }
    s
}