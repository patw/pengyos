//! Headless core for `pengyos-recorder` (Screen Recorder on COSMIC).
//!
//! Pure-Rust, display-independent logic for:
//! - Parsing PipeWire / PulseAudio desktop output monitors, running per-app
//!   audio streams (`pw-dump`), and physical microphones (`pactl list sources`)
//! - Building GStreamer (`pipewiresrc`) preview & recording pipelines and
//!   FFmpeg (`libx264` + `aac` + `amix`) command lines supporting simultaneous
//!   system/app audio + microphone voiceover
//! - Real-time microphone RMS / peak-hold / clipping metering
//! - Output file naming and synthetic self-test preview frames

use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

#[cfg(feature = "cosmic")]
pub mod app;
#[cfg(feature = "cosmic")]
pub mod backend;

pub const PREVIEW_WIDTH: u32 = 640;
pub const PREVIEW_HEIGHT: u32 = 360;
pub const PREVIEW_FRAME_BYTES: usize = (PREVIEW_WIDTH as usize) * (PREVIEW_HEIGHT as usize) * 4;

/// A selectable system or per-application audio source to record alongside video.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum AudioCaptureSource {
    /// Default desktop output monitor (`@DEFAULT_MONITOR@`).
    DesktopDefault,
    /// A specific PulseAudio / PipeWire output monitor device.
    PulseMonitor { name: String, label: String },
    /// A currently active PipeWire application playback stream (e.g., Waddle, Godot, Firefox).
    AppStream {
        serial: u32,
        app_name: String,
        media_name: String,
    },
}

impl AudioCaptureSource {
    pub fn display_label(&self) -> String {
        match self {
            Self::DesktopDefault => "System Audio (Default Output)".into(),
            Self::PulseMonitor { label, .. } => format!("Output: {label}"),
            Self::AppStream {
                app_name,
                media_name,
                ..
            } => {
                if media_name.is_empty() || media_name.eq_ignore_ascii_case(app_name) {
                    format!("App: {app_name}")
                } else {
                    let short: String = media_name.chars().take(36).collect();
                    format!("App: {app_name} — {short}")
                }
            }
        }
    }

    pub fn pulse_source_name(&self) -> Option<&str> {
        match self {
            Self::DesktopDefault => Some("@DEFAULT_MONITOR@"),
            Self::PulseMonitor { name, .. } => Some(name.as_str()),
            Self::AppStream { .. } => None,
        }
    }

    pub fn app_stream_serial(&self) -> Option<u32> {
        match self {
            Self::AppStream { serial, .. } => Some(*serial),
            _ => None,
        }
    }
}

/// A selectable microphone source for simultaneous voiceover recording.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum MicDevice {
    DefaultMic,
    PulseSource { name: String, label: String },
}

impl MicDevice {
    pub fn display_label(&self) -> String {
        match self {
            Self::DefaultMic => "Default Microphone".into(),
            Self::PulseSource { label, .. } => label.clone(),
        }
    }

    pub fn pulse_name(&self) -> &str {
        match self {
            Self::DefaultMic => "@DEFAULT_SOURCE@",
            Self::PulseSource { name, .. } => name.as_str(),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FpsOption {
    Fps30,
    Fps60,
}

impl FpsOption {
    pub fn as_u32(self) -> u32 {
        match self {
            Self::Fps30 => 30,
            Self::Fps60 => 60,
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            Self::Fps30 => "30 fps",
            Self::Fps60 => "60 fps",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum QualityOption {
    Standard,
    High,
}

impl QualityOption {
    pub fn crf(self) -> &'static str {
        match self {
            Self::Standard => "22",
            Self::High => "18",
        }
    }

    pub fn preset(self) -> &'static str {
        match self {
            Self::Standard => "veryfast",
            Self::High => "fast",
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            Self::Standard => "Standard",
            Self::High => "High",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CountdownOption {
    None,
    Three,
    Five,
}

impl CountdownOption {
    pub fn seconds(self) -> u32 {
        match self {
            Self::None => 0,
            Self::Three => 3,
            Self::Five => 5,
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            Self::None => "0s",
            Self::Three => "3s",
            Self::Five => "5s",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SystemAudioLevel {
    Full,
    Balanced,
    Quiet,
}

impl SystemAudioLevel {
    pub fn gain(self) -> f32 {
        match self {
            Self::Full => 1.0,
            Self::Balanced => 0.70,
            Self::Quiet => 0.40,
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            Self::Full => "100%",
            Self::Balanced => "70%",
            Self::Quiet => "40%",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MicGain {
    Normal,
    Boost,
    Loud,
}

impl MicGain {
    pub fn gain(self) -> f32 {
        match self {
            Self::Normal => 1.0,
            Self::Boost => 1.5,
            Self::Loud => 2.0,
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            Self::Normal => "100%",
            Self::Boost => "+3.5 dB",
            Self::Loud => "+6 dB",
        }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct RecordingConfig {
    pub fps: FpsOption,
    pub quality: QualityOption,
    pub countdown: CountdownOption,
    pub show_cursor: bool,
    pub record_system_audio: bool,
    pub system_audio: AudioCaptureSource,
    pub system_level: SystemAudioLevel,
    pub record_mic: bool,
    pub mic_device: MicDevice,
    pub mic_gain: MicGain,
}

impl Default for RecordingConfig {
    fn default() -> Self {
        Self {
            fps: FpsOption::Fps30,
            quality: QualityOption::Standard,
            countdown: CountdownOption::None,
            show_cursor: true,
            record_system_audio: true,
            system_audio: AudioCaptureSource::DesktopDefault,
            system_level: SystemAudioLevel::Full,
            record_mic: false,
            mic_device: MicDevice::DefaultMic,
            mic_gain: MicGain::Normal,
        }
    }
}

/// Real-time audio level snapshot (0.0..=1.0).
#[derive(Debug, Clone, Copy, Default)]
pub struct AudioLevel {
    pub rms: f32,
    pub peak: f32,
    pub dbfs: f32,
    pub clipping: bool,
    pub active: bool,
}

/// Smooth RMS / peak-hold audio meter over signed 16-bit PCM samples.
#[derive(Debug, Clone)]
pub struct AudioMeter {
    peak_hold: f32,
    clip_ticks: u32,
}

impl Default for AudioMeter {
    fn default() -> Self {
        Self::new()
    }
}

impl AudioMeter {
    pub fn new() -> Self {
        Self {
            peak_hold: 0.0,
            clip_ticks: 0,
        }
    }

    pub fn feed_s16le(&mut self, bytes: &[u8]) -> AudioLevel {
        if bytes.len() < 2 {
            return AudioLevel::default();
        }
        let mut sum_sq = 0.0_f64;
        let mut max_abs = 0.0_f32;
        let mut count = 0usize;
        for chunk in bytes.chunks_exact(2) {
            let sample = i16::from_le_bytes([chunk[0], chunk[1]]);
            let norm = (sample as f32).abs() / 32768.0;
            sum_sq += (norm as f64) * (norm as f64);
            if norm > max_abs {
                max_abs = norm;
            }
            count += 1;
        }
        let rms = if count > 0 {
            (sum_sq / count as f64).sqrt() as f32
        } else {
            0.0
        };
        if max_abs >= self.peak_hold {
            self.peak_hold = max_abs;
        } else {
            self.peak_hold = (self.peak_hold - 0.035).max(max_abs);
        }
        if max_abs >= 0.98 {
            self.clip_ticks = 20;
        } else if self.clip_ticks > 0 {
            self.clip_ticks -= 1;
        }
        let dbfs = if rms > 1e-5 {
            (20.0 * rms.log10()).max(-60.0)
        } else {
            -60.0
        };
        AudioLevel {
            rms: rms.clamp(0.0, 1.0),
            peak: self.peak_hold.clamp(0.0, 1.0),
            dbfs,
            clipping: self.clip_ticks > 0,
            active: true,
        }
    }
}

/// Parse `pactl list sources` output into `(output_monitors, microphones)`.
pub fn parse_pactl_sources(output: &str) -> (Vec<AudioCaptureSource>, Vec<MicDevice>) {
    let mut monitors = Vec::new();
    let mut mics = Vec::new();

    let mut cur_name: Option<String> = None;
    let mut cur_desc: Option<String> = None;

    let flush = |name: &mut Option<String>,
                 desc: &mut Option<String>,
                 monitors: &mut Vec<AudioCaptureSource>,
                 mics: &mut Vec<MicDevice>| {
        if let Some(n) = name.take() {
            let d = desc.take().unwrap_or_else(|| n.clone());
            if n.ends_with(".monitor") {
                let clean = d.strip_prefix("Monitor of ").unwrap_or(&d).to_string();
                monitors.push(AudioCaptureSource::PulseMonitor {
                    name: n,
                    label: clean,
                });
            } else {
                mics.push(MicDevice::PulseSource { name: n, label: d });
            }
        } else {
            *desc = None;
        }
    };

    for line in output.lines() {
        let trimmed = line.trim();
        if trimmed.starts_with("Source #") {
            flush(&mut cur_name, &mut cur_desc, &mut monitors, &mut mics);
        } else if let Some(rest) = trimmed.strip_prefix("Name:") {
            cur_name = Some(rest.trim().to_string());
        } else if let Some(rest) = trimmed.strip_prefix("Description:") {
            cur_desc = Some(rest.trim().to_string());
        }
    }
    flush(&mut cur_name, &mut cur_desc, &mut monitors, &mut mics);

    (monitors, mics)
}

/// Parse `pw-dump` JSON output to discover currently active per-app playback streams
/// (`media.class == "Stream/Output/Audio"`).
pub fn parse_pw_dump_app_streams(json_str: &str) -> Vec<AudioCaptureSource> {
    let Ok(serde_json::Value::Array(objs)) = serde_json::from_str::<serde_json::Value>(json_str)
    else {
        return Vec::new();
    };
    let mut streams = Vec::new();
    let mut seen_serials = Vec::new();
    for obj in objs {
        if obj.get("type").and_then(|v| v.as_str()) != Some("PipeWire:Interface:Node") {
            continue;
        }
        let Some(props) = obj.get("info").and_then(|i| i.get("props")) else {
            continue;
        };
        if props.get("media.class").and_then(|v| v.as_str()) != Some("Stream/Output/Audio") {
            continue;
        }
        let Some(serial) = props
            .get("object.serial")
            .and_then(|v| v.as_u64())
            .and_then(|s| u32::try_from(s).ok())
        else {
            continue;
        };
        if seen_serials.contains(&serial) {
            continue;
        }
        seen_serials.push(serial);
        let app_name = props
            .get("application.name")
            .and_then(|v| v.as_str())
            .or_else(|| props.get("node.name").and_then(|v| v.as_str()))
            .unwrap_or("Application")
            .to_string();
        // Skip our own recorder/meter processes if ever listed
        if app_name.eq_ignore_ascii_case("pengyos-recorder") {
            continue;
        }
        let media_name = props
            .get("media.name")
            .and_then(|v| v.as_str())
            .unwrap_or("")
            .to_string();
        streams.push(AudioCaptureSource::AppStream {
            serial,
            app_name,
            media_name,
        });
    }
    streams
}

/// Build `gst-launch-1.0` arguments for lightweight live RGBA preview from a
/// ScreenCast portal PipeWire remote (`fd=3`, `path=<node_id>`).
pub fn gst_preview_args(pw_fd: i32, node_id: u32, width: u32, height: u32, fps: u32) -> Vec<String> {
    vec![
        "-q".into(),
        "pipewiresrc".into(),
        format!("fd={pw_fd}"),
        format!("path={node_id}"),
        "do-timestamp=true".into(),
        "keepalive-time=200".into(),
        "!".into(),
        "videoconvert".into(),
        "!".into(),
        "videoscale".into(),
        "!".into(),
        "videorate".into(),
        "!".into(),
        format!("video/x-raw,format=RGBA,width={width},height={height},framerate={fps}/1"),
        "!".into(),
        "fdsink".into(),
        "fd=1".into(),
    ]
}

/// Build `gst-launch-1.0` arguments for full-resolution native capture piped as
/// raw I420 inside a streamable Matroska container to FFmpeg (`stdout`).
pub fn gst_record_args(pw_fd: i32, node_id: u32, fps: u32) -> Vec<String> {
    vec![
        "-q".into(),
        "-e".into(),
        "pipewiresrc".into(),
        format!("fd={pw_fd}"),
        format!("path={node_id}"),
        "do-timestamp=true".into(),
        "keepalive-time=100".into(),
        "!".into(),
        "videoconvert".into(),
        "!".into(),
        "video/x-raw,format=I420".into(),
        "!".into(),
        "videorate".into(),
        "!".into(),
        format!("video/x-raw,framerate={fps}/1"),
        "!".into(),
        "matroskamux".into(),
        "streamable=true".into(),
        "!".into(),
        "fdsink".into(),
        "fd=1".into(),
    ]
}

/// Build `ffmpeg` arguments to encode raw RGBA/BGRA frames piped on `pipe:0`
/// from our native PipeWire capture stream, together with optional system/app
/// audio and optional microphone voiceover.
pub fn ffmpeg_rawvideo_record_args(
    cfg: &RecordingConfig,
    width: u32,
    height: u32,
    pixel_format: &str,
    output: &Path,
    app_audio_fifo: Option<&Path>,
) -> Vec<String> {
    let mut args: Vec<String> = vec![
        "-y".into(),
        "-hide_banner".into(),
        "-loglevel".into(),
        "warning".into(),
        "-thread_queue_size".into(),
        "128".into(),
        "-f".into(),
        "rawvideo".into(),
        "-pixel_format".into(),
        pixel_format.into(),
        "-video_size".into(),
        format!("{width}x{height}"),
        "-framerate".into(),
        cfg.fps.as_u32().to_string(),
        "-i".into(),
        "pipe:0".into(),
    ];

    let mut sys_idx: Option<usize> = None;
    let mut mic_idx: Option<usize> = None;
    let mut next_input = 1usize;

    if cfg.record_system_audio {
        if let Some(fifo) = app_audio_fifo {
            args.extend([
                "-thread_queue_size".into(),
                "128".into(),
                "-f".into(),
                "s16le".into(),
                "-ar".into(),
                "48000".into(),
                "-ac".into(),
                "2".into(),
                "-i".into(),
                fifo.to_string_lossy().into_owned(),
            ]);
            sys_idx = Some(next_input);
            next_input += 1;
        } else if let Some(pulse_name) = cfg.system_audio.pulse_source_name() {
            args.extend([
                "-thread_queue_size".into(),
                "128".into(),
                "-f".into(),
                "pulse".into(),
                "-ac".into(),
                "2".into(),
                "-ar".into(),
                "48000".into(),
                "-i".into(),
                pulse_name.to_string(),
            ]);
            sys_idx = Some(next_input);
            next_input += 1;
        }
    }

    if cfg.record_mic {
        args.extend([
            "-thread_queue_size".into(),
            "128".into(),
            "-f".into(),
            "pulse".into(),
            "-ac".into(),
            "2".into(),
            "-ar".into(),
            "48000".into(),
            "-i".into(),
            cfg.mic_device.pulse_name().to_string(),
        ]);
        mic_idx = Some(next_input);
    }

    match (sys_idx, mic_idx) {
        (Some(s), Some(m)) => {
            let filter = format!(
                "[{s}:a]aresample=async=1:first_pts=0,volume={:.2}[a1];[{m}:a]aresample=async=1:first_pts=0,volume={:.2}[a2];[a1][a2]amix=inputs=2:duration=longest:dropout_transition=2:normalize=0[aout]",
                cfg.system_level.gain(),
                cfg.mic_gain.gain()
            );
            args.extend([
                "-filter_complex".into(),
                filter,
                "-map".into(),
                "0:v:0".into(),
                "-map".into(),
                "[aout]".into(),
            ]);
        }
        (Some(s), None) => {
            let filter = format!(
                "[{s}:a]aresample=async=1:first_pts=0,volume={:.2}[aout]",
                cfg.system_level.gain()
            );
            args.extend([
                "-filter_complex".into(),
                filter,
                "-map".into(),
                "0:v:0".into(),
                "-map".into(),
                "[aout]".into(),
            ]);
        }
        (None, Some(m)) => {
            let filter = format!(
                "[{m}:a]aresample=async=1:first_pts=0,volume={:.2}[aout]",
                cfg.mic_gain.gain()
            );
            args.extend([
                "-filter_complex".into(),
                filter,
                "-map".into(),
                "0:v:0".into(),
                "-map".into(),
                "[aout]".into(),
            ]);
        }
        (None, None) => {
            args.extend(["-map".into(), "0:v:0".into(), "-an".into()]);
        }
    }

    // Pad odd window dimensions to even values so yuv420p/libx264 never fails.
    args.extend([
        "-vf".into(),
        "pad=ceil(iw/2)*2:ceil(ih/2)*2".into(),
        "-c:v".into(),
        "libx264".into(),
        "-preset".into(),
        cfg.quality.preset().into(),
        "-crf".into(),
        cfg.quality.crf().into(),
        "-pix_fmt".into(),
        "yuv420p".into(),
    ]);

    if sys_idx.is_some() || mic_idx.is_some() {
        args.extend(["-c:a".into(), "aac".into(), "-b:a".into(), "192k".into()]);
    }

    args.extend([
        "-shortest".into(),
        "-movflags".into(),
        "+faststart".into(),
        output.to_string_lossy().into_owned(),
    ]);

    args
}

/// Fast nearest-neighbor downsample (with letterbox centering) into RGBA preview buffer.
pub fn downsample_to_preview_rgba(
    src: &[u8],
    src_w: u32,
    src_h: u32,
    is_bgra: bool,
    dst_w: u32,
    dst_h: u32,
) -> Vec<u8> {
    let mut dst = vec![0u8; (dst_w as usize) * (dst_h as usize) * 4];
    for p in dst.chunks_exact_mut(4) {
        p[0] = 16;
        p[1] = 18;
        p[2] = 24;
        p[3] = 255;
    }
    if src_w == 0 || src_h == 0 || dst_w == 0 || dst_h == 0 {
        return dst;
    }
    let scale = (dst_w as f32 / src_w as f32).min(dst_h as f32 / src_h as f32);
    let fit_w = ((src_w as f32 * scale).round() as u32).clamp(1, dst_w);
    let fit_h = ((src_h as f32 * scale).round() as u32).clamp(1, dst_h);
    let off_x = (dst_w - fit_w) / 2;
    let off_y = (dst_h - fit_h) / 2;

    for dy in 0..fit_h {
        let sy = ((dy as u64 * src_h as u64) / fit_h as u64).min(src_h as u64 - 1) as usize;
        let dst_row = ((dy + off_y) as usize) * (dst_w as usize);
        let src_row = sy * (src_w as usize);
        for dx in 0..fit_w {
            let sx = ((dx as u64 * src_w as u64) / fit_w as u64).min(src_w as u64 - 1) as usize;
            let si = (src_row + sx) * 4;
            let di = (dst_row + (dx + off_x) as usize) * 4;
            if si + 3 < src.len() && di + 3 < dst.len() {
                if is_bgra {
                    dst[di] = src[si + 2];
                    dst[di + 1] = src[si + 1];
                    dst[di + 2] = src[si];
                    dst[di + 3] = 255;
                } else {
                    dst[di] = src[si];
                    dst[di + 1] = src[si + 1];
                    dst[di + 2] = src[si + 2];
                    dst[di + 3] = 255;
                }
            }
        }
    }
    dst
}

/// Build `ffmpeg` arguments to encode the Matroska raw-video pipe (`pipe:0`)
/// together with optional system/app audio and optional microphone voiceover.
pub fn ffmpeg_record_args(
    cfg: &RecordingConfig,
    output: &Path,
    app_audio_fifo: Option<&Path>,
) -> Vec<String> {
    let mut args: Vec<String> = vec![
        "-y".into(),
        "-hide_banner".into(),
        "-loglevel".into(),
        "warning".into(),
        "-thread_queue_size".into(),
        "128".into(),
        "-i".into(),
        "pipe:0".into(),
    ];

    let mut sys_idx: Option<usize> = None;
    let mut mic_idx: Option<usize> = None;
    let mut next_input = 1usize;

    if cfg.record_system_audio {
        if let Some(fifo) = app_audio_fifo {
            args.extend([
                "-thread_queue_size".into(),
                "128".into(),
                "-f".into(),
                "s16le".into(),
                "-ar".into(),
                "48000".into(),
                "-ac".into(),
                "2".into(),
                "-i".into(),
                fifo.to_string_lossy().into_owned(),
            ]);
            sys_idx = Some(next_input);
            next_input += 1;
        } else if let Some(pulse_name) = cfg.system_audio.pulse_source_name() {
            args.extend([
                "-thread_queue_size".into(),
                "128".into(),
                "-f".into(),
                "pulse".into(),
                "-ac".into(),
                "2".into(),
                "-ar".into(),
                "48000".into(),
                "-i".into(),
                pulse_name.to_string(),
            ]);
            sys_idx = Some(next_input);
            next_input += 1;
        }
    }

    if cfg.record_mic {
        args.extend([
            "-thread_queue_size".into(),
            "128".into(),
            "-f".into(),
            "pulse".into(),
            "-ac".into(),
            "2".into(),
            "-ar".into(),
            "48000".into(),
            "-i".into(),
            cfg.mic_device.pulse_name().to_string(),
        ]);
        mic_idx = Some(next_input);
    }

    match (sys_idx, mic_idx) {
        (Some(s), Some(m)) => {
            let filter = format!(
                "[{s}:a]aresample=async=1:first_pts=0,volume={:.2}[a1];[{m}:a]aresample=async=1:first_pts=0,volume={:.2}[a2];[a1][a2]amix=inputs=2:duration=longest:dropout_transition=2:normalize=0[aout]",
                cfg.system_level.gain(),
                cfg.mic_gain.gain()
            );
            args.extend([
                "-filter_complex".into(),
                filter,
                "-map".into(),
                "0:v:0".into(),
                "-map".into(),
                "[aout]".into(),
            ]);
        }
        (Some(s), None) => {
            let filter = format!(
                "[{s}:a]aresample=async=1:first_pts=0,volume={:.2}[aout]",
                cfg.system_level.gain()
            );
            args.extend([
                "-filter_complex".into(),
                filter,
                "-map".into(),
                "0:v:0".into(),
                "-map".into(),
                "[aout]".into(),
            ]);
        }
        (None, Some(m)) => {
            let filter = format!(
                "[{m}:a]aresample=async=1:first_pts=0,volume={:.2}[aout]",
                cfg.mic_gain.gain()
            );
            args.extend([
                "-filter_complex".into(),
                filter,
                "-map".into(),
                "0:v:0".into(),
                "-map".into(),
                "[aout]".into(),
            ]);
        }
        (None, None) => {
            args.extend(["-map".into(), "0:v:0".into(), "-an".into()]);
        }
    }

    // Pad odd window dimensions to even values so yuv420p/libx264 never fails.
    args.extend([
        "-vf".into(),
        "pad=ceil(iw/2)*2:ceil(ih/2)*2".into(),
        "-c:v".into(),
        "libx264".into(),
        "-preset".into(),
        cfg.quality.preset().into(),
        "-crf".into(),
        cfg.quality.crf().into(),
        "-pix_fmt".into(),
        "yuv420p".into(),
    ]);

    if sys_idx.is_some() || mic_idx.is_some() {
        args.extend(["-c:a".into(), "aac".into(), "-b:a".into(), "192k".into()]);
    }

    args.extend([
        "-shortest".into(),
        "-movflags".into(),
        "+faststart".into(),
        output.to_string_lossy().into_owned(),
    ]);

    args
}

/// Default recordings directory (`~/Videos`).
pub fn default_videos_dir() -> PathBuf {
    if let Ok(home) = std::env::var("HOME") {
        PathBuf::from(home).join("Videos")
    } else {
        PathBuf::from("/tmp")
    }
}

/// Build an output recording path like `~/Videos/Screen-2026-12-25_12-15-04.mp4`.
pub fn default_recording_path(videos_dir: &Path, stamp: &str) -> PathBuf {
    videos_dir.join(format!("Screen-{stamp}.mp4"))
}

/// Timestamp `YYYY-MM-DD_HH-MM-SS` (UTC/civil calendar without external crates).
pub fn now_stamp() -> String {
    let secs = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);
    format_unix_stamp(secs)
}

pub fn format_unix_stamp(secs: u64) -> String {
    let days = (secs / 86_400) as i64;
    let rem = secs % 86_400;
    let hh = rem / 3600;
    let mm = (rem % 3600) / 60;
    let ss = rem % 60;
    // Howard Hinnant civil-from-days algorithm
    let z = days + 719_468;
    let era = if z >= 0 { z } else { z - 146_096 } / 146_097;
    let doe = (z - era * 146_097) as u64;
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let y = (yoe as i64) + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = if m <= 2 { y + 1 } else { y };
    format!("{y:04}-{m:02}-{d:02}_{hh:02}-{mm:02}-{ss:02}")
}

pub fn format_duration(secs: u64) -> String {
    let h = secs / 3600;
    let m = (secs % 3600) / 60;
    let s = secs % 60;
    if h > 0 {
        format!("{h:02}:{m:02}:{s:02}")
    } else {
        format!("{m:02}:{s:02}")
    }
}

pub fn format_bytes(bytes: u64) -> String {
    const KIB: f64 = 1024.0;
    const MIB: f64 = 1024.0 * 1024.0;
    const GIB: f64 = 1024.0 * 1024.0 * 1024.0;
    let b = bytes as f64;
    if b >= GIB {
        format!("{:.2} GiB", b / GIB)
    } else if b >= MIB {
        format!("{:.1} MiB", b / MIB)
    } else if b >= KIB {
        format!("{:.0} KiB", b / KIB)
    } else {
        format!("{bytes} B")
    }
}

/// Generate a crisp animated aurora desktop mock frame for `--selftest`.
pub fn synthetic_test_card_rgba(w: u32, h: u32, tick: u64) -> Vec<u8> {
    let mut buf = vec![0u8; (w as usize) * (h as usize) * 4];
    let shift = (tick * 4) as i32;
    for y in 0..h {
        for x in 0..w {
            let idx = ((y as usize) * (w as usize) + (x as usize)) * 4;
            let gx = (x as f32) / (w as f32);
            let gy = (y as f32) / (h as f32);
            // Deep arctic twilight gradient + animated aurora wave
            let wave = ((gx * 5.0 + (tick as f32) * 0.08).sin() * 0.14 + 0.36 - gy).abs();
            let aurora = (1.0 - (wave * 7.5).min(1.0)).max(0.0);
            let mut r = (12.0 + gy * 18.0 + aurora * 32.0) as u8;
            let mut g = (24.0 + gy * 34.0 + aurora * 185.0) as u8;
            let mut b = (52.0 + gy * 46.0 + aurora * 145.0) as u8;

            // Mock floating app window inside the screen preview
            if x > 90 && x < w - 90 && y > 64 && y < h - 52 {
                if y < 90 {
                    r = 28;
                    g = 46;
                    b = 76;
                } else {
                    r = 18;
                    g = 30;
                    b = 50;
                    // Animated progress bar inside mock window
                    let bar_x = ((x as i32 + shift) % 240) as u32;
                    if y > 170 && y < 194 && x > 140 && x < w - 140 && bar_x < 110 {
                        r = 56;
                        g = 189;
                        b = 248;
                    }
                }
            }
            // Bottom COSMIC panel strip
            if y > h - 28 {
                r = 16;
                g = 22;
                b = 34;
            }
            buf[idx] = r;
            buf[idx + 1] = g;
            buf[idx + 2] = b;
            buf[idx + 3] = 255;
        }
    }
    buf
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_pactl_monitors_and_mics() {
        let sample = "\
Source #47
\tState: SUSPENDED
\tName: alsa_input.usb-Blue_Snowball.mono-fallback
\tDescription: Blue Snowball Mono
Source #48
\tState: RUNNING
\tName: alsa_output.usb-CSCTEK.analog-stereo.monitor
\tDescription: Monitor of USB Audio Analog Stereo
Source #49
\tState: SUSPENDED
\tName: alsa_input.usb-CSCTEK.mono-fallback
\tDescription: USB Audio Mono
";
        let (monitors, mics) = parse_pactl_sources(sample);
        assert_eq!(monitors.len(), 1);
        assert_eq!(
            monitors[0],
            AudioCaptureSource::PulseMonitor {
                name: "alsa_output.usb-CSCTEK.analog-stereo.monitor".into(),
                label: "USB Audio Analog Stereo".into(),
            }
        );
        assert_eq!(mics.len(), 2);
        assert_eq!(mics[0].display_label(), "Blue Snowball Mono");
        assert_eq!(mics[1].display_label(), "USB Audio Mono");
    }

    #[test]
    fn parses_pw_dump_active_app_streams() {
        let sample = r#"[
            {"id": 10, "type": "PipeWire:Interface:Node", "info": {"props": {
                "media.class": "Audio/Sink", "object.serial": 48, "node.name": "sink"
            }}},
            {"id": 77, "type": "PipeWire:Interface:Node", "info": {"props": {
                "media.class": "Stream/Output/Audio",
                "object.serial": 512,
                "application.name": "Waddle",
                "media.name": "YouTube — Arctic Penguins"
            }}},
            {"id": 78, "type": "PipeWire:Interface:Node", "info": {"props": {
                "media.class": "Stream/Output/Audio",
                "object.serial": 513,
                "application.name": "pengyos-recorder",
                "media.name": "self"
            }}}
        ]"#;
        let streams = parse_pw_dump_app_streams(sample);
        assert_eq!(streams.len(), 1);
        assert_eq!(
            streams[0],
            AudioCaptureSource::AppStream {
                serial: 512,
                app_name: "Waddle".into(),
                media_name: "YouTube — Arctic Penguins".into(),
            }
        );
        assert!(streams[0].display_label().contains("Waddle"));
    }

    #[test]
    fn ffmpeg_args_mix_system_and_mic_audio() {
        let cfg = RecordingConfig {
            fps: FpsOption::Fps60,
            quality: QualityOption::High,
            record_system_audio: true,
            system_audio: AudioCaptureSource::DesktopDefault,
            system_level: SystemAudioLevel::Balanced,
            record_mic: true,
            mic_device: MicDevice::DefaultMic,
            mic_gain: MicGain::Boost,
            ..Default::default()
        };
        let args = ffmpeg_record_args(&cfg, Path::new("/tmp/out.mp4"), None);
        let joined = args.join(" ");
        assert!(joined.contains("-i pipe:0"));
        assert!(joined.contains("-f pulse -ac 2 -ar 48000 -i @DEFAULT_MONITOR@"));
        assert!(joined.contains("-f pulse -ac 2 -ar 48000 -i @DEFAULT_SOURCE@"));
        assert!(joined.contains("amix=inputs=2"));
        assert!(joined.contains("volume=0.70"));
        assert!(joined.contains("volume=1.50"));
        assert!(joined.contains("pad=ceil(iw/2)*2:ceil(ih/2)*2"));
        assert!(joined.contains("-crf 18"));
        assert!(joined.contains("-c:a aac"));
    }

    #[test]
    fn ffmpeg_args_support_per_app_fifo_plus_mic() {
        let cfg = RecordingConfig {
            record_system_audio: true,
            system_audio: AudioCaptureSource::AppStream {
                serial: 512,
                app_name: "Waddle".into(),
                media_name: "Video".into(),
            },
            record_mic: true,
            ..Default::default()
        };
        let args = ffmpeg_record_args(&cfg, Path::new("/tmp/out.mp4"), Some(Path::new("/run/user/1000/app.pcm")));
        let joined = args.join(" ");
        assert!(joined.contains("-f s16le -ar 48000 -ac 2 -i /run/user/1000/app.pcm"));
        assert!(joined.contains("-i @DEFAULT_SOURCE@"));
        assert!(joined.contains("amix=inputs=2"));
    }

    #[test]
    fn ffmpeg_args_video_only_uses_an() {
        let cfg = RecordingConfig {
            record_system_audio: false,
            record_mic: false,
            ..Default::default()
        };
        let args = ffmpeg_record_args(&cfg, Path::new("/tmp/silent.mp4"), None);
        assert!(args.iter().any(|a| a == "-an"));
        assert!(!args.iter().any(|a| a == "-filter_complex"));
    }

    #[test]
    fn gst_args_include_fd_path_and_keepalive() {
        let prev = gst_preview_args(3, 42, 640, 360, 15).join(" ");
        assert!(prev.contains("fd=3"));
        assert!(prev.contains("path=42"));
        assert!(prev.contains("format=RGBA"));
        let rec = gst_record_args(3, 42, 60).join(" ");
        assert!(rec.contains("framerate=60/1"));
        assert!(rec.contains("matroskamux"));
        assert!(rec.contains("keepalive-time=100"));
    }

    #[test]
    fn audio_meter_detects_silence_signal_and_clipping() {
        let mut meter = AudioMeter::new();
        let silence = vec![0u8; 400];
        let lvl0 = meter.feed_s16le(&silence);
        assert!(lvl0.active);
        assert_eq!(lvl0.rms, 0.0);
        assert!(!lvl0.clipping);

        let loud: Vec<u8> = (0..200).flat_map(|_| i16::MAX.to_le_bytes()).collect();
        let lvl1 = meter.feed_s16le(&loud);
        assert!(lvl1.rms > 0.95);
        assert!(lvl1.clipping);
    }

    #[test]
    fn formatting_helpers_are_exact() {
        assert_eq!(format_duration(0), "00:00");
        assert_eq!(format_duration(65), "01:05");
        assert_eq!(format_duration(3661), "01:01:01");
        assert_eq!(format_unix_stamp(0), "1970-01-01_00-00-00");
        assert_eq!(format_bytes(512), "512 B");
        assert_eq!(format_bytes(2 * 1024 * 1024), "2.0 MiB");
    }
}
