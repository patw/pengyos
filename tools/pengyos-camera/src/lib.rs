//! `pengyos-camera` — decision logic for the "Camera" app.
//!
//! Pure `std`: no display, no `/dev`, and no subprocesses required to unit-test.
//! Handles V4L2 sysfs camera discovery, `wpctl` volume parsing, PCM audio metering
//! and clipping detection, timestamped output paths, `ffmpeg` command building,
//! and headless `--list` / `--json` output formatting.

#[cfg(feature = "cosmic")]
pub mod app;
#[cfg(feature = "cosmic")]
pub mod backend;

use std::fmt::Write as _;
use std::fs;
use std::path::{Path, PathBuf};

/// Desktop application ID, matching `io.catbee.pengyos.Camera.desktop`.
pub const APP_ID: &str = "io.catbee.pengyos.Camera";

/// Preview frame dimensions (16:9).
pub const PREVIEW_WIDTH: u32 = 640;
pub const PREVIEW_HEIGHT: u32 = 360;
/// Frame rate asked of the camera. The driver picks the nearest it supports.
pub const CAPTURE_FPS: u32 = 30;
pub const PREVIEW_FRAME_BYTES: usize = (PREVIEW_WIDTH as usize) * (PREVIEW_HEIGHT as usize) * 4;

/// A discovered V4L2 video capture device.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CameraDevice {
    /// Device node path, e.g. `/dev/video0`.
    pub path: String,
    /// Sysfs node name, e.g. `video0`.
    pub sys: String,
    /// Human-readable device name from sysfs, e.g. `Integrated Camera: Integrated C`.
    pub name: String,
    /// Numeric `videoN` index for stable sorting.
    pub number: u32,
}

/// Default PipeWire audio source volume and mute state from `wpctl`.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct MicVolume {
    /// Linear volume scalar (`0.0` ..= `1.5`, where `1.0` = 100%).
    pub volume: f32,
    pub muted: bool,
}

impl Default for MicVolume {
    fn default() -> Self {
        Self {
            volume: 0.40,
            muted: false,
        }
    }
}

impl MicVolume {
    /// Volume as an integer percentage (`0..=150`).
    pub fn percent(self) -> u32 {
        (self.volume * 100.0).round().clamp(0.0, 150.0) as u32
    }
}

/// Snapshot of system camera & microphone status for `--list` / `--json`.
#[derive(Clone, Debug, PartialEq)]
pub struct SystemStatus {
    pub cameras: Vec<CameraDevice>,
    pub mic: Option<MicVolume>,
}

/// Parse a `videoN` directory name into its numeric index `N`.
pub fn parse_video_number(name: &str) -> Option<u32> {
    let rest = name.strip_prefix("video")?;
    if rest.is_empty() || !rest.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    rest.parse().ok()
}

/// Clean up noisy UVC sysfs camera names like `"Integrated Camera: Integrated C"`.
pub fn clean_camera_name(raw: &str, fallback_sys: &str) -> String {
    let trimmed = raw.trim();
    if trimmed.is_empty() {
        return format!("Camera ({fallback_sys})");
    }
    if let Some((left, right)) = trimmed.split_once(':') {
        let left = left.trim();
        let right = right.trim();
        if !left.is_empty()
            && !right.is_empty()
            && (left.starts_with(right) || right.starts_with(left))
        {
            return left.to_string();
        }
    }
    trimmed.to_string()
}

/// Discover capture cameras from a `/sys/class/video4linux`-shaped directory.
///
/// UVC webcams expose multiple nodes per physical device (`index == 0` is the
/// main video capture node; `index == 1` is metadata). Only `index == 0` (or
/// nodes without an `index` file) are kept so each physical camera appears once.
pub fn discover_cameras_in(sys_v4l_dir: &Path) -> Vec<CameraDevice> {
    let Ok(entries) = fs::read_dir(sys_v4l_dir) else {
        return Vec::new();
    };
    let mut cams = Vec::new();
    for entry in entries.flatten() {
        let sys = entry.file_name().to_string_lossy().to_string();
        let Some(number) = parse_video_number(&sys) else {
            continue;
        };
        let dir = entry.path();
        // Filter out non-primary nodes (e.g. UVC metadata nodes with index=1).
        if let Ok(idx_raw) = fs::read_to_string(dir.join("index")) {
            if let Ok(idx) = idx_raw.trim().parse::<u32>() {
                if idx != 0 {
                    continue;
                }
            }
        }
        let raw_name = fs::read_to_string(dir.join("name")).unwrap_or_default();
        let name = clean_camera_name(&raw_name, &sys);
        cams.push(CameraDevice {
            path: format!("/dev/{sys}"),
            sys,
            name,
            number,
        });
    }
    cams.sort_by_key(|c| c.number);
    // Disambiguate duplicate camera names ("Integrated Camera (2)").
    let mut seen: Vec<(String, usize)> = Vec::new();
    for cam in &mut cams {
        if let Some((_, count)) = seen.iter_mut().find(|(n, _)| *n == cam.name) {
            *count += 1;
            cam.name = format!("{} ({})", cam.name, *count);
        } else {
            seen.push((cam.name.clone(), 1));
        }
    }
    cams
}

/// Discover cameras from the live `/sys/class/video4linux` tree.
pub fn discover_cameras() -> Vec<CameraDevice> {
    discover_cameras_in(Path::new("/sys/class/video4linux"))
}

/// Parse `wpctl get-volume @DEFAULT_AUDIO_SOURCE@` output.
///
/// Examples:
/// - `"Volume: 0.40"` -> `Some(MicVolume { volume: 0.40, muted: false })`
/// - `"Volume: 0.65 [MUTED]"` -> `Some(MicVolume { volume: 0.65, muted: true })`
pub fn parse_wpctl_volume(output: &str) -> Option<MicVolume> {
    let line = output.lines().find(|l| l.trim_start().starts_with("Volume:"))?;
    let rest = line.trim_start().strip_prefix("Volume:")?.trim();
    let mut parts = rest.split_whitespace();
    let vol: f32 = parts.next()?.parse().ok()?;
    if !vol.is_finite() || vol < 0.0 {
        return None;
    }
    let muted = rest.contains("[MUTED]");
    Some(MicVolume {
        volume: vol.clamp(0.0, 1.5),
        muted,
    })
}

/// Real-time audio level measurement from a chunk of s16le PCM samples.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct AudioLevel {
    /// Instantaneous peak amplitude in `0.0..=1.0`.
    pub peak: f32,
    /// Root-mean-square amplitude in `0.0..=1.0`.
    pub rms: f32,
    /// Peak level in dBFS (`-60.0..=0.0`).
    pub dbfs: f32,
    /// What the meter bar shows: the RMS level in dBFS (`-60.0..=0.0`), rising
    /// at once and falling at [`AudioMeter::RELEASE_DB_PER_SEC`], like a VU
    /// meter. Peaks are the peak-hold marker's job.
    pub level_db: f32,
    /// Smoothed peak-hold indicator (`0.0..=1.0`).
    pub peak_hold: f32,
    /// True when the signal is clipping (`peak >= 0.95` sustained).
    pub clipping: bool,
}

/// Stateful audio meter that tracks peak hold and sustained clipping.
#[derive(Clone, Debug)]
pub struct AudioMeter {
    sample_rate: u32,
    level_db: f32,
    peak_hold: f32,
    clip_frames: u32,
    clip_hold_ticks: u32,
}

impl Default for AudioMeter {
    fn default() -> Self {
        Self::new()
    }
}

impl AudioMeter {
    pub const CLIP_THRESHOLD: f32 = 0.95;
    /// How fast the bar falls once the sound stops.
    pub const RELEASE_DB_PER_SEC: f32 = 24.0;
    /// The rate `MicMeterHandle` records at.
    pub const SAMPLE_RATE: u32 = 16_000;

    pub fn new() -> Self {
        Self::with_sample_rate(Self::SAMPLE_RATE)
    }

    pub fn with_sample_rate(sample_rate: u32) -> Self {
        Self {
            sample_rate: sample_rate.max(1),
            level_db: -60.0,
            peak_hold: 0.0,
            clip_frames: 0,
            clip_hold_ticks: 0,
        }
    }

    /// Process a buffer of little-endian signed 16-bit PCM bytes.
    pub fn push_s16le(&mut self, bytes: &[u8]) -> AudioLevel {
        let sample_count = bytes.len() / 2;
        if sample_count == 0 {
            return self.decay();
        }
        let mut peak_i: i32 = 0;
        let mut sum_sq: f64 = 0.0;
        for chunk in bytes.chunks_exact(2) {
            let s = i16::from_le_bytes([chunk[0], chunk[1]]) as i32;
            let abs = s.abs();
            if abs > peak_i {
                peak_i = abs;
            }
            let norm = (s as f64) / 32768.0;
            sum_sq += norm * norm;
        }
        let peak = (peak_i as f32 / 32768.0).clamp(0.0, 1.0);
        let rms = (sum_sq / (sample_count as f64)).sqrt().clamp(0.0, 1.0) as f32;
        let dbfs = amplitude_to_dbfs(peak);

        let release =
            Self::RELEASE_DB_PER_SEC * sample_count as f32 / self.sample_rate as f32;
        self.level_db = amplitude_to_dbfs(rms).max(self.level_db - release);

        if peak >= self.peak_hold {
            self.peak_hold = peak;
        } else {
            self.peak_hold = (self.peak_hold - 0.025).max(peak);
        }

        if peak >= Self::CLIP_THRESHOLD {
            self.clip_frames = self.clip_frames.saturating_add(1);
            if self.clip_frames >= 2 {
                // Keep the clipping warning visible for ~2.5 seconds (at 25 Hz).
                self.clip_hold_ticks = 60;
            }
        } else {
            self.clip_frames = 0;
            self.clip_hold_ticks = self.clip_hold_ticks.saturating_sub(1);
        }

        AudioLevel {
            peak,
            rms,
            dbfs,
            level_db: self.level_db,
            peak_hold: self.peak_hold,
            clipping: self.clip_hold_ticks > 0,
        }
    }

    /// Decay peak hold when no audio arrived.
    pub fn decay(&mut self) -> AudioLevel {
        self.peak_hold = (self.peak_hold - 0.03).max(0.0);
        self.level_db = -60.0;
        self.clip_frames = 0;
        self.clip_hold_ticks = self.clip_hold_ticks.saturating_sub(1);
        AudioLevel {
            peak: 0.0,
            rms: 0.0,
            dbfs: -60.0,
            level_db: -60.0,
            peak_hold: self.peak_hold,
            clipping: self.clip_hold_ticks > 0,
        }
    }
}

/// Convert linear amplitude `0.0..=1.0` to dBFS clamped to `[-60.0, 0.0]`.
pub fn amplitude_to_dbfs(amp: f32) -> f32 {
    if amp <= 0.001 {
        -60.0
    } else {
        (20.0 * amp.log10()).clamp(-60.0, 0.0)
    }
}

/// The level at the meter's empty end.
///
/// A laptop's internal mic in a quiet room sits around -50 dBFS RMS (beholaptop:
/// -48 with +23 dB of analog gain). With the old -60 dB floor and the bar
/// following peaks (~8 dB over RMS on noise), a silent room filled a third to
/// a half of the bar. At -50, room noise is a segment or two, speech (about
/// -30..-20 dBFS RMS) sits mid-bar, and yellow/red start at -15 and -6 dBFS.
pub const METER_FLOOR_DB: f32 = -50.0;

/// Map dBFS (`METER_FLOOR_DB..=0`) to a meter fill fraction `0.0..=1.0`.
pub fn dbfs_to_meter(dbfs: f32) -> f32 {
    ((dbfs - METER_FLOOR_DB) / -METER_FLOOR_DB).clamp(0.0, 1.0)
}

/// Format an elapsed duration in seconds as `MM:SS` (or `HH:MM:SS` if >= 1 hour).
pub fn format_duration(total_secs: u64) -> String {
    let h = total_secs / 3600;
    let m = (total_secs % 3600) / 60;
    let s = total_secs % 60;
    if h > 0 {
        format!("{h:02}:{m:02}:{s:02}")
    } else {
        format!("{m:02}:{s:02}")
    }
}

/// Resolve the user's Videos directory (`$XDG_VIDEOS_DIR` or `$HOME/Videos`).
pub fn videos_dir() -> PathBuf {
    if let Ok(v) = std::env::var("XDG_VIDEOS_DIR") {
        if !v.trim().is_empty() {
            return PathBuf::from(v);
        }
    }
    home_dir().join("Videos")
}

/// Resolve the user's Pictures directory (`$XDG_PICTURES_DIR` or `$HOME/Pictures`).
pub fn pictures_dir() -> PathBuf {
    if let Ok(p) = std::env::var("XDG_PICTURES_DIR") {
        if !p.trim().is_empty() {
            return PathBuf::from(p);
        }
    }
    home_dir().join("Pictures")
}

/// Resolve the user's Music directory (`$XDG_MUSIC_DIR` or `$HOME/Music`).
pub fn music_dir() -> PathBuf {
    if let Ok(m) = std::env::var("XDG_MUSIC_DIR") {
        if !m.trim().is_empty() {
            return PathBuf::from(m);
        }
    }
    home_dir().join("Music")
}

/// What a recording captures. With no camera (unplugged, or a laptop's
/// camera switch off, which removes the device), the app records audio only.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RecordKind {
    Video,
    Audio,
}

impl RecordKind {
    pub fn dir(self) -> PathBuf {
        match self {
            RecordKind::Video => videos_dir(),
            RecordKind::Audio => music_dir(),
        }
    }

    /// The folder's name as the status line shows it.
    pub fn folder_label(self) -> &'static str {
        match self {
            RecordKind::Video => "Videos",
            RecordKind::Audio => "Music",
        }
    }

    pub fn extension(self) -> &'static str {
        match self {
            RecordKind::Video => "mp4",
            RecordKind::Audio => "m4a",
        }
    }

    fn noun(self) -> &'static str {
        match self {
            RecordKind::Video => "Video",
            RecordKind::Audio => "Audio",
        }
    }
}

/// How a recording ended.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum RecordingEnd {
    /// The user pressed Stop.
    Stopped,
    /// ffmpeg exited by itself and the camera is gone (unplugged, or its
    /// switch flipped off): the file holds everything up to that moment.
    CameraLost,
    /// ffmpeg exited by itself for another reason (its last error line).
    Failed(String),
}

/// The status line after a recording ends. `saved` is the file name when the
/// file exists.
pub fn recording_note(kind: RecordKind, end: &RecordingEnd, saved: Option<&str>) -> String {
    let what = kind.noun();
    let folder = kind.folder_label();
    match (end, saved) {
        (RecordingEnd::Stopped, Some(name)) => format!("{what} saved to {folder}/{name}"),
        (RecordingEnd::CameraLost, Some(name)) => {
            format!("Camera disconnected. {what} saved to {folder}/{name}")
        }
        (RecordingEnd::CameraLost, None) => {
            "Camera disconnected before anything was recorded.".to_string()
        }
        (RecordingEnd::Failed(err), Some(name)) => {
            format!("Recording stopped ({err}). {what} saved to {folder}/{name}")
        }
        (RecordingEnd::Failed(err), None) => format!("Recording failed: {err}"),
        (RecordingEnd::Stopped, None) => "The recording produced no file.".to_string(),
    }
}

fn home_dir() -> PathBuf {
    std::env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/tmp"))
}

/// Build a timestamped filename like `Camera_2026-12-01_14-05-09.mp4`.
pub fn timestamped_path(dir: &Path, stamp: &str, ext: &str) -> PathBuf {
    dir.join(format!("Camera_{stamp}.{ext}"))
}

/// Format a UNIX timestamp (UTC) as `YYYY-MM-DD_HH-MM-SS` using pure `std`
/// (Howard Hinnant's civil-from-days algorithm, no chrono crate needed).
pub fn format_unix_stamp(unix_secs: i64) -> String {
    let days = unix_secs.div_euclid(86_400);
    let secs_of_day = unix_secs.rem_euclid(86_400);
    let hour = secs_of_day / 3600;
    let min = (secs_of_day % 3600) / 60;
    let sec = secs_of_day % 60;

    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097) as u64;
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365;
    let y = (yoe as i64) + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let year = if m <= 2 { y + 1 } else { y };

    format!("{year:04}-{m:02}-{d:02}_{hour:02}-{min:02}-{sec:02}")
}

/// Current UTC timestamp string `YYYY-MM-DD_HH-MM-SS` (the fallback when the
/// local time cannot be read; see `backend::local_stamp`).
pub fn now_stamp() -> String {
    let secs = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0);
    format_unix_stamp(secs)
}

/// Build the `ffmpeg` video filter string for the live preview stream.
pub fn preview_vf(mirror: bool) -> String {
    let scale = format!(
        "scale={PREVIEW_WIDTH}:{PREVIEW_HEIGHT}:force_original_aspect_ratio=decrease,\
         pad={PREVIEW_WIDTH}:{PREVIEW_HEIGHT}:(ow-iw)/2:(oh-ih)/2:color=black"
    );
    if mirror {
        format!("hflip,{scale}")
    } else {
        scale
    }
}

/// The size to show a `native`-sized frame at when the preview has `area`
/// physical pixels, or `None` to show it as it is.
///
/// iced resamples an image on the CPU (Lanczos, on the UI thread, for every
/// new frame) whenever it is drawn at less than 1/1.25 of its own size; at 30
/// frames a second that alone took ~40% of a core. So a frame that would be
/// shrunk that far is shrunk here first, to the size it is drawn at (fitted
/// like `ContentFit::Contain`), and iced then draws it 1:1 on the GPU.
pub fn preview_fit(native: (u32, u32), area: (f32, f32)) -> Option<(u32, u32)> {
    let (nw, nh) = native;
    let (aw, ah) = area;
    if nw == 0 || nh == 0 || !(aw >= 1.0 && ah >= 1.0) {
        return None;
    }
    let k = (aw / nw as f32).min(ah / nh as f32);
    // A little margin under iced's 1/1.25: it rounds the size it compares up.
    if k >= 0.85 {
        return None;
    }
    let w = ((nw as f32 * k).round() as u32).max(2);
    let h = ((nh as f32 * k).round() as u32).max(2);
    Some((w, h))
}

/// Shrink a `sw`x`sh` RGBA frame to `dw`x`dh` by averaging each output
/// pixel's box of source pixels. Every source pixel is read about once, so a
/// 640x360 frame costs well under a millisecond.
pub fn downscale_rgba(src: &[u8], sw: u32, sh: u32, dw: u32, dh: u32) -> Vec<u8> {
    let (sw, sh, dw, dh) = (sw as usize, sh as usize, dw as usize, dh as usize);
    let mut out = vec![0u8; dw * dh * 4];
    if sw == 0 || sh == 0 || dw == 0 || dh == 0 || src.len() < sw * sh * 4 {
        return out;
    }
    let span = |d: usize, s: usize, n: usize| {
        let a = d * s / n;
        (a, ((d + 1) * s / n).max(a + 1).min(s))
    };
    let xs: Vec<(usize, usize)> = (0..dw).map(|dx| span(dx, sw, dw)).collect();
    // Per output row: the column sums of its source rows, then each box.
    let mut cols = vec![0u32; sw * 4];
    for dy in 0..dh {
        let (y0, y1) = span(dy, sh, dh);
        cols.iter_mut().for_each(|c| *c = 0);
        for y in y0..y1 {
            let row = &src[y * sw * 4..(y + 1) * sw * 4];
            for (c, &b) in cols.iter_mut().zip(row) {
                *c += u32::from(b);
            }
        }
        let rows = (y1 - y0) as u32;
        let out_row = &mut out[dy * dw * 4..(dy + 1) * dw * 4];
        for (px, &(x0, x1)) in out_row.chunks_exact_mut(4).zip(&xs) {
            let mut sum = [0u32; 4];
            for col in cols[x0 * 4..x1 * 4].chunks_exact(4) {
                for c in 0..4 {
                    sum[c] += col[c];
                }
            }
            let n = rows * (x1 - x0) as u32;
            for c in 0..4 {
                px[c] = ((sum[c] + n / 2) / n) as u8;
            }
        }
    }
    out
}

/// The V4L2 format, size and rate `ffmpeg` asks the camera for.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CaptureMode {
    /// `ffmpeg -input_format` name, e.g. `mjpeg` or `yuyv422`.
    pub input_format: String,
    pub width: u32,
    pub height: u32,
}

/// Parse `ffmpeg -f v4l2 -list_formats all -i /dev/videoN` output into
/// `(format, discrete sizes)` pairs. Lines look like
/// `[in#0 @ 0x..] Compressed:       mjpeg :          Motion-JPEG : 1280x720 640x480`
/// or `[in#0 @ 0x..] Raw       :     yuyv422 :           YUYV 4:2:2 : 1280x720`.
/// Stepwise ranges (`{32-1920, 2}x{...}`) yield no sizes.
pub fn parse_v4l2_formats(output: &str) -> Vec<(String, Vec<(u32, u32)>)> {
    let mut formats = Vec::new();
    for line in output.lines() {
        let tokens: Vec<&str> = line.split_whitespace().collect();
        let Some(kind) = tokens
            .iter()
            .position(|t| *t == "Compressed:" || *t == "Raw" || *t == "Raw:")
        else {
            continue;
        };
        let Some((name_at, name)) = tokens
            .iter()
            .enumerate()
            .skip(kind + 1)
            .find(|(_, t)| **t != ":")
        else {
            continue;
        };
        let sizes = tokens[name_at + 1..]
            .iter()
            .filter_map(|t| {
                let (w, h) = t.split_once('x')?;
                Some((w.parse().ok()?, h.parse().ok()?))
            })
            .collect();
        formats.push((name.to_string(), sizes));
    }
    formats
}

/// What the camera is opened for.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CapturePurpose {
    /// The live view only: frames end up 640x360, so decode no more than that.
    Preview,
    /// Recording a video: the largest mode that keeps the full frame rate.
    Record,
}

/// Choose how to open the camera.
///
/// Raw YUYV at 720p does not fit in USB 2.0 at full rate (a UVC laptop camera
/// manages ~9 fps), and ffmpeg's default takes the driver's first mode, which
/// is often exactly that. So prefer MJPEG at up to 1280x720 (30 fps over USB
/// 2.0 and cheap to decode), and fall back to raw at up to 640x480. For the
/// preview, take the smallest of those modes that still covers the 640x360
/// preview frame, so ffmpeg decodes a quarter of the pixels of 720p. `None`
/// means nothing usable was listed: let ffmpeg pick, as before.
pub fn pick_capture_mode(
    formats: &[(String, Vec<(u32, u32)>)],
    purpose: CapturePurpose,
) -> Option<CaptureMode> {
    let pick = |name: &str, max_w: u32, max_h: u32| -> Option<CaptureMode> {
        let (fmt, sizes) = formats.iter().find(|(f, _)| f == name)?;
        let fits: Vec<(u32, u32)> = sizes
            .iter()
            .copied()
            .filter(|(w, h)| *w <= max_w && *h <= max_h)
            .collect();
        // On equal area, the 16:9 size (the preview's shape) wins.
        let key = |&(w, h): &(u32, u32)| (w * h, w * 9 == h * 16);
        let covers = |&(w, h): &(u32, u32)| w >= PREVIEW_WIDTH && h >= PREVIEW_HEIGHT;
        let chosen = match purpose {
            CapturePurpose::Preview => fits
                .iter()
                .copied()
                .filter(covers)
                // Smallest covering size; prefer 16:9 among equal areas.
                .min_by_key(|s| (s.0 * s.1, !key(s).1))
                .or_else(|| fits.iter().copied().max_by_key(key)),
            CapturePurpose::Record => fits.iter().copied().max_by_key(key),
        };
        let (width, height) = chosen?;
        Some(CaptureMode {
            input_format: fmt.clone(),
            width,
            height,
        })
    };
    pick("mjpeg", 1280, 720).or_else(|| pick("yuyv422", 640, 480))
}

/// `ffmpeg` input options that open `device` in `mode`.
fn v4l2_input_args(device: &str, mode: Option<&CaptureMode>) -> Vec<String> {
    let mut args: Vec<String> = vec!["-f".into(), "v4l2".into()];
    if let Some(m) = mode {
        args.extend([
            "-input_format".into(),
            m.input_format.clone(),
            "-video_size".into(),
            format!("{}x{}", m.width, m.height),
            "-framerate".into(),
            CAPTURE_FPS.to_string(),
        ]);
    }
    args.extend(["-i".into(), device.into()]);
    args
}

/// Build `ffmpeg` arguments for preview-only mode (V4L2 -> raw RGBA on stdout).
///
/// No `-r` on the output: every camera frame goes to the window as it comes,
/// rather than being duplicated or dropped to a fixed rate.
pub fn ffmpeg_preview_args(device: &str, mode: Option<&CaptureMode>, mirror: bool) -> Vec<String> {
    let mut args: Vec<String> = vec!["-hide_banner".into(), "-loglevel".into(), "error".into()];
    args.extend(v4l2_input_args(device, mode));
    args.extend([
        "-vf".into(),
        preview_vf(mirror),
        "-f".into(),
        "rawvideo".into(),
        "-pix_fmt".into(),
        "rgba".into(),
        "pipe:1".into(),
    ]);
    args
}

/// Whether `ffmpeg -encoders` output lists the libx264 encoder.
pub fn encoders_have_libx264(encoders: &str) -> bool {
    encoders
        .lines()
        .any(|l| l.split_whitespace().nth(1) == Some("libx264"))
}

/// The recording's video encoder. H.264 (libx264, `veryfast`: real time at
/// 720p30 on an old laptop core) when FFmpeg has it, which PengyOS's does since
/// 26.12.19; otherwise MPEG-4 Part 2, which every FFmpeg has. `yuv420p`
/// matters: a UVC camera's MJPEG decodes to 4:2:2, and x264 would keep it and
/// write High 4:2:2, which most players and sites refuse.
pub fn record_video_codec_args(has_libx264: bool) -> Vec<String> {
    let v: &[&str] = if has_libx264 {
        &["-c:v", "libx264", "-preset", "veryfast", "-crf", "23", "-pix_fmt", "yuv420p"]
    } else {
        &["-c:v", "mpeg4", "-q:v", "4"]
    };
    v.iter().map(|s| s.to_string()).collect()
}

/// Build `ffmpeg` arguments for simultaneous live preview + `.mp4` recording.
///
/// Uses a single V4L2 input so `/dev/videoN` is never opened by two processes.
/// Output 1 streams mirrored/scaled RGBA frames to stdout for the UI; output 2
/// writes unmirrored video + PipeWire default audio to `output_path`, in H.264
/// when `has_libx264` (see [`record_video_codec_args`]).
pub fn ffmpeg_record_args(
    device: &str,
    mode: Option<&CaptureMode>,
    mirror_preview: bool,
    output_path: &Path,
    has_libx264: bool,
) -> Vec<String> {
    let mut args: Vec<String> = vec![
        "-hide_banner".into(),
        "-loglevel".into(),
        "error".into(),
        "-y".into(),
    ];
    args.extend(v4l2_input_args(device, mode));
    args.extend([
        "-f".into(),
        "pulse".into(),
        "-i".into(),
        "default".into(),
        // Output 1: live RGBA preview to stdout
        "-map".into(),
        "0:v".into(),
        "-vf".into(),
        preview_vf(mirror_preview),
        "-f".into(),
        "rawvideo".into(),
        "-pix_fmt".into(),
        "rgba".into(),
        "pipe:1".into(),
        // Output 2: recorded video+audio file
        "-map".into(),
        "0:v".into(),
        "-map".into(),
        "1:a".into(),
    ]);
    args.extend(record_video_codec_args(has_libx264));
    args.extend([
        "-c:a".into(),
        "aac".into(),
        "-b:a".into(),
        "128k".into(),
        "-movflags".into(),
        "+faststart".into(),
        // End the file when the camera does (unplugged, or a laptop camera
        // switch flipped mid-recording), rather than recording on with a
        // frozen picture until the user notices; ffmpeg then exits.
        "-shortest".into(),
        output_path.to_string_lossy().into_owned(),
    ]);
    args
}

/// Build `ffmpeg` arguments to record the default microphone to `output_path`
/// (`.m4a`, AAC like a video's soundtrack), for when there is no camera.
pub fn ffmpeg_audio_record_args(output_path: &Path) -> Vec<String> {
    [
        "-hide_banner",
        "-loglevel",
        "error",
        "-y",
        "-f",
        "pulse",
        "-i",
        "default",
        "-c:a",
        "aac",
        "-b:a",
        "128k",
        "-movflags",
        "+faststart",
    ]
    .iter()
    .map(|s| s.to_string())
    .chain([output_path.to_string_lossy().into_owned()])
    .collect()
}

/// Build `ffmpeg` arguments to save a single raw RGBA frame as a PNG file.
pub fn ffmpeg_photo_args(width: u32, height: u32, output_path: &Path) -> Vec<String> {
    vec![
        "-hide_banner".into(),
        "-loglevel".into(),
        "error".into(),
        "-y".into(),
        "-f".into(),
        "rawvideo".into(),
        "-pix_fmt".into(),
        "rgba".into(),
        "-s".into(),
        format!("{width}x{height}"),
        "-i".into(),
        "pipe:0".into(),
        "-frames:v".into(),
        "1".into(),
        output_path.to_string_lossy().into_owned(),
    ]
}

/// Format system status for `pengyos-camera --list`.
pub fn format_status(status: &SystemStatus) -> String {
    let mut out = String::new();
    if status.cameras.is_empty() {
        let _ = writeln!(out, "No cameras detected.");
    } else {
        let _ = writeln!(out, "Cameras ({}):", status.cameras.len());
        for cam in &status.cameras {
            let _ = writeln!(out, "  {}  {}", cam.path, cam.name);
        }
    }
    match status.mic {
        Some(m) => {
            let muted = if m.muted { " [MUTED]" } else { "" };
            let _ = writeln!(out, "Default microphone: {}%{muted}", m.percent());
        }
        None => {
            let _ = writeln!(out, "Default microphone: unavailable");
        }
    }
    out
}

fn json_escape(s: &str) -> String {
    let mut out = String::with_capacity(s.len() + 2);
    out.push('"');
    for ch in s.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => {
                let _ = write!(out, "\\u{:04x}", c as u32);
            }
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

/// Format system status as JSON for `pengyos-camera --json`.
pub fn to_json(status: &SystemStatus) -> String {
    let mut out = String::from("{\n  \"cameras\": [");
    for (i, cam) in status.cameras.iter().enumerate() {
        if i > 0 {
            out.push(',');
        }
        let _ = write!(
            out,
            "\n    {{\"path\": {}, \"sys\": {}, \"name\": {}}}",
            json_escape(&cam.path),
            json_escape(&cam.sys),
            json_escape(&cam.name),
        );
    }
    if !status.cameras.is_empty() {
        out.push_str("\n  ");
    }
    out.push_str("],\n");
    match status.mic {
        Some(m) => {
            let _ = writeln!(
                out,
                "  \"mic\": {{\"volume\": {:.2}, \"percent\": {}, \"muted\": {}}}",
                m.volume,
                m.percent(),
                m.muted
            );
        }
        None => {
            let _ = writeln!(out, "  \"mic\": null");
        }
    }
    out.push_str("}\n");
    out
}

/// Generate a synthetic animated RGBA test card frame for `--selftest`.
pub fn selftest_frame(step: u64) -> Vec<u8> {
    let w = PREVIEW_WIDTH as usize;
    let h = PREVIEW_HEIGHT as usize;
    let mut buf = vec![0u8; w * h * 4];
    let bars: [[u8; 3]; 7] = [
        [235, 235, 235],
        [235, 235, 16],
        [16, 235, 235],
        [16, 235, 16],
        [235, 16, 235],
        [235, 16, 16],
        [16, 16, 235],
    ];
    let shift = ((step * 6) as usize) % w;
    for y in 0..h {
        let in_band = y >= h * 3 / 4;
        for x in 0..w {
            let idx = (y * w + x) * 4;
            let rgb = if in_band {
                let v = (((x + shift) * 255) / w) as u8;
                [v, v, v]
            } else {
                let bar = (x * bars.len()) / w;
                bars[bar]
            };
            buf[idx] = rgb[0];
            buf[idx + 1] = rgb[1];
            buf[idx + 2] = rgb[2];
            buf[idx + 3] = 255;
        }
    }
    buf
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_dir(tag: &str) -> PathBuf {
        let p = std::env::temp_dir().join(format!(
            "pengyos-camera-test-{}-{}",
            tag,
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&p);
        fs::create_dir_all(&p).unwrap();
        p
    }

    #[test]
    fn parse_video_number_filters_non_video_entries() {
        assert_eq!(parse_video_number("video0"), Some(0));
        assert_eq!(parse_video_number("video12"), Some(12));
        assert_eq!(parse_video_number("video"), None);
        assert_eq!(parse_video_number("vbi0"), None);
        assert_eq!(parse_video_number("video0a"), None);
    }

    #[test]
    fn clean_camera_name_dedups_uvc_suffix() {
        assert_eq!(
            clean_camera_name("Integrated Camera: Integrated C\n", "video0"),
            "Integrated Camera"
        );
        assert_eq!(
            clean_camera_name("HD Pro Webcam C920", "video2"),
            "HD Pro Webcam C920"
        );
        assert_eq!(clean_camera_name("   ", "video0"), "Camera (video0)");
    }

    #[test]
    fn discover_cameras_filters_metadata_nodes_and_sorts() {
        let root = temp_dir("v4l");
        // video0: primary capture
        fs::create_dir_all(root.join("video0")).unwrap();
        fs::write(root.join("video0/name"), "Integrated Camera: Integrated C\n").unwrap();
        fs::write(root.join("video0/index"), "0\n").unwrap();
        // video1: UVC metadata node (index=1) -> filtered out
        fs::create_dir_all(root.join("video1")).unwrap();
        fs::write(root.join("video1/name"), "Integrated Camera: Integrated C\n").unwrap();
        fs::write(root.join("video1/index"), "1\n").unwrap();
        // video10: second identical camera -> numbered "(2)", sorted after video2
        fs::create_dir_all(root.join("video10")).unwrap();
        fs::write(root.join("video10/name"), "Integrated Camera\n").unwrap();
        fs::write(root.join("video10/index"), "0\n").unwrap();
        // video2: USB webcam
        fs::create_dir_all(root.join("video2")).unwrap();
        fs::write(root.join("video2/name"), "Logitech C920\n").unwrap();
        fs::write(root.join("video2/index"), "0\n").unwrap();

        let cams = discover_cameras_in(&root);
        let _ = fs::remove_dir_all(&root);

        assert_eq!(cams.len(), 3);
        assert_eq!(cams[0].path, "/dev/video0");
        assert_eq!(cams[0].name, "Integrated Camera");
        assert_eq!(cams[1].path, "/dev/video2");
        assert_eq!(cams[1].name, "Logitech C920");
        assert_eq!(cams[2].path, "/dev/video10");
        assert_eq!(cams[2].name, "Integrated Camera (2)");
    }

    #[test]
    fn parse_wpctl_volume_handles_normal_and_muted() {
        assert_eq!(
            parse_wpctl_volume("Volume: 0.40\n"),
            Some(MicVolume {
                volume: 0.40,
                muted: false
            })
        );
        assert_eq!(
            parse_wpctl_volume("Volume: 1.00 [MUTED]\n"),
            Some(MicVolume {
                volume: 1.00,
                muted: true
            })
        );
        assert_eq!(parse_wpctl_volume("garbage"), None);
    }

    #[test]
    fn audio_meter_computes_peak_and_detects_clipping() {
        let mut meter = AudioMeter::new();
        // Silence
        let quiet = [0u8; 64];
        let lvl = meter.push_s16le(&quiet);
        assert_eq!(lvl.peak, 0.0);
        assert_eq!(lvl.dbfs, -60.0);
        assert!(!lvl.clipping);

        // One hot frame is not yet sustained clipping
        let hot: Vec<u8> = std::iter::repeat(i16::MAX.to_le_bytes())
            .take(32)
            .flatten()
            .collect();
        let lvl1 = meter.push_s16le(&hot);
        assert!(lvl1.peak > 0.99);
        assert!(!lvl1.clipping);

        // Second consecutive hot frame triggers clipping warning
        let lvl2 = meter.push_s16le(&hot);
        assert!(lvl2.clipping);
    }

    /// 40 ms of a square wave of amplitude `amp` at 16 kHz.
    fn square(amp: i16) -> Vec<u8> {
        (0..640)
            .flat_map(|i| (if i % 2 == 0 { amp } else { -amp }).to_le_bytes())
            .collect()
    }

    #[test]
    fn meter_bar_follows_rms_rising_at_once_and_falling_slowly() {
        let mut meter = AudioMeter::new();
        // A square wave's RMS equals its peak: 3277 is -20 dBFS.
        let loud = meter.push_s16le(&square(3277));
        assert!((loud.level_db + 20.0).abs() < 0.1, "{}", loud.level_db);

        // Silence: the bar falls 24 dB/s, so ~0.96 dB per 40 ms chunk.
        let after = meter.push_s16le(&square(0));
        assert!((after.level_db + 20.96).abs() < 0.1, "{}", after.level_db);
        for _ in 0..50 {
            meter.push_s16le(&square(0));
        }
        assert_eq!(meter.push_s16le(&square(0)).level_db, -60.0);

        // No audio at all drops it.
        meter.push_s16le(&square(3277));
        assert_eq!(meter.decay().level_db, -60.0);
    }

    #[test]
    fn meter_scale_keeps_a_quiet_room_near_empty() {
        // beholaptop's quiet room: -48 dBFS RMS. One of 32 segments, not half.
        assert!(dbfs_to_meter(-48.0) < 0.05);
        assert_eq!(dbfs_to_meter(-60.0), 0.0);
        assert_eq!(dbfs_to_meter(0.0), 1.0);
        // Speech mid-bar; the canvas's yellow (0.70) and red (0.88) zones.
        assert!((dbfs_to_meter(-25.0) - 0.5).abs() < 1e-6);
        assert!((dbfs_to_meter(-15.0) - 0.70).abs() < 1e-6);
        assert!((dbfs_to_meter(-6.0) - 0.88).abs() < 1e-6);
    }

    #[test]
    fn format_unix_stamp_and_duration() {
        assert_eq!(format_unix_stamp(0), "1970-01-01_00-00-00");
        // 2026-12-01 18:00:05 UTC
        assert_eq!(format_unix_stamp(1_796_148_005), "2026-12-01_18-00-05");
        assert_eq!(format_duration(5), "00:05");
        assert_eq!(format_duration(125), "02:05");
        assert_eq!(format_duration(3661), "01:01:01");
    }

    #[test]
    fn ffmpeg_args_build_expected_pipelines() {
        let prev = ffmpeg_preview_args("/dev/video0", None, true);
        assert!(prev.contains(&"v4l2".to_string()));
        assert!(prev.iter().any(|a| a.starts_with("hflip,scale=")));
        assert!(!prev.contains(&"-input_format".to_string()));
        // No output rate: frames pass through as the camera sends them.
        assert!(!prev.contains(&"-r".to_string()));

        let mode = CaptureMode {
            input_format: "mjpeg".into(),
            width: 1280,
            height: 720,
        };
        let prev = ffmpeg_preview_args("/dev/video0", Some(&mode), false);
        let at = |a: &[String], k: &str| a[a.iter().position(|x| x == k).unwrap() + 1].clone();
        assert_eq!(at(&prev, "-input_format"), "mjpeg");
        assert_eq!(at(&prev, "-video_size"), "1280x720");
        assert_eq!(at(&prev, "-framerate"), "30");
        // Input options must come before the -i they apply to.
        assert!(
            prev.iter().position(|x| x == "-input_format") < prev.iter().position(|x| x == "-i")
        );

        let rec = ffmpeg_record_args(
            "/dev/video0",
            Some(&mode),
            false,
            Path::new("/home/u/Videos/out.mp4"),
            true,
        );
        assert_eq!(at(&rec, "-input_format"), "mjpeg");
        // H.264 at 4:2:0, on the file output (after the second -map).
        assert_eq!(at(&rec, "-c:v"), "libx264");
        // The preview's -pix_fmt (rgba) comes first; the file's is the last one.
        assert_eq!(rec[rec.iter().rposition(|x| x == "-pix_fmt").unwrap() + 1], "yuv420p");
        assert!(rec.iter().position(|x| x == "-c:v") > rec.iter().rposition(|x| x == "-map"));
        let old = ffmpeg_record_args("/dev/video0", Some(&mode), false, Path::new("/v/o.mp4"), false);
        assert_eq!(at(&old, "-c:v"), "mpeg4");
        assert_eq!(at(&old, "-q:v"), "4");
        assert!(!old.contains(&"libx264".to_string()));
        assert!(!rec.contains(&"-r".to_string()));
        // -shortest belongs to the file output (the last one), not the preview.
        assert_eq!(at(&rec, "-shortest"), "/home/u/Videos/out.mp4");

        let aud = ffmpeg_audio_record_args(Path::new("/home/u/Music/a.m4a"));
        assert!(aud.contains(&"pulse".to_string()));
        assert!(!aud.contains(&"v4l2".to_string()));
        assert_eq!(aud.last().unwrap(), "/home/u/Music/a.m4a");
        assert!(rec.contains(&"pulse".to_string()));
        assert!(rec.contains(&"pipe:1".to_string()));
        assert!(rec.contains(&"/home/u/Videos/out.mp4".to_string()));
        assert!(!rec.iter().any(|a| a.starts_with("hflip,")));

        let photo = ffmpeg_photo_args(640, 360, Path::new("/home/u/Pictures/pic.png"));
        assert!(photo.contains(&"640x360".to_string()));
        assert!(photo.contains(&"/home/u/Pictures/pic.png".to_string()));
    }

    // Real output from the Integrated Camera on beholaptop (ffmpeg 8).
    const LIST_FORMATS: &str = "\
[in#0 @ 0x55f59840f610] Compressed:       mjpeg :          Motion-JPEG : 1280x720 960x540 848x480 640x480 640x360 352x288 320x240 320x180
[in#0 @ 0x55f59840f610] Raw       :     yuyv422 :           YUYV 4:2:2 : 1280x720 960x540 848x480 640x480 640x360 352x288 320x240 320x180
Error opening input file /dev/video0.
";

    #[test]
    fn preview_fit_only_shrinks_what_iced_would_resample() {
        // Big enough area: show as is.
        assert_eq!(preview_fit((640, 360), (800.0, 500.0)), None);
        assert_eq!(preview_fit((640, 360), (560.0, 315.0)), None); // k = 0.875
        // The beholaptop case: 450x254 physical for a 640x360 frame.
        assert_eq!(preview_fit((640, 360), (900.0, 254.0)), Some((452, 254)));
        // Width-bound.
        assert_eq!(preview_fit((640, 360), (320.0, 900.0)), Some((320, 180)));
        // Degenerate areas (not laid out yet) leave it alone.
        assert_eq!(preview_fit((640, 360), (0.0, 0.0)), None);
        assert_eq!(preview_fit((640, 360), (f32::NAN, 10.0)), None);
        assert_eq!(preview_fit((0, 0), (10.0, 10.0)), None);
        // Never below 2x2.
        assert_eq!(preview_fit((640, 360), (1.0, 1.0)), Some((2, 2)));
    }

    #[test]
    fn downscale_rgba_averages_boxes() {
        // 4x2 -> 2x1: each output pixel is the mean of a 2x2 block.
        #[rustfmt::skip]
        let src: Vec<u8> = vec![
            0, 0, 0, 255,    100, 0, 0, 255,   10, 20, 30, 255,  10, 20, 30, 255,
            0, 0, 0, 255,    100, 0, 0, 255,   10, 20, 30, 255,  10, 20, 30, 255,
        ];
        assert_eq!(downscale_rgba(&src, 4, 2, 2, 1), vec![50, 0, 0, 255, 10, 20, 30, 255]);

        // A full-size frame to an odd size keeps its length and a flat colour.
        let flat = vec![7u8; PREVIEW_FRAME_BYTES];
        let out = downscale_rgba(&flat, PREVIEW_WIDTH, PREVIEW_HEIGHT, 451, 254);
        assert_eq!(out.len(), 451 * 254 * 4);
        assert!(out.iter().all(|&b| b == 7));

        // A short buffer gives a black frame rather than a panic.
        assert_eq!(downscale_rgba(&[1, 2, 3], 4, 2, 2, 1), vec![0; 8]);
    }

    #[test]
    fn parse_v4l2_formats_reads_ffmpeg_listing() {
        let f = parse_v4l2_formats(LIST_FORMATS);
        assert_eq!(f.len(), 2);
        assert_eq!(f[0].0, "mjpeg");
        assert_eq!(f[1].0, "yuyv422");
        assert_eq!(f[1].1.len(), 8);
        assert_eq!(f[1].1[0], (1280, 720));
        // A stepwise range lists no discrete sizes.
        let step = parse_v4l2_formats(
            "[v4l2 @ 0x1] Raw       :     yuyv422 :  YUYV 4:2:2 : {32-1920, 2}x{32-1080, 2}",
        );
        assert_eq!(step, vec![("yuyv422".to_string(), vec![])]);
        assert!(parse_v4l2_formats("garbage\n").is_empty());
    }

    #[test]
    fn pick_capture_mode_prefers_mjpeg_720p_then_small_raw() {
        use CapturePurpose::{Preview, Record};
        let pick = |f: &[(String, Vec<(u32, u32)>)]| pick_capture_mode(f, Record);
        let mode = pick(&parse_v4l2_formats(LIST_FORMATS)).unwrap();
        assert_eq!(
            mode,
            CaptureMode {
                input_format: "mjpeg".into(),
                width: 1280,
                height: 720
            }
        );

        // A 1080p MJPEG camera is held to 720p.
        let big = vec![("mjpeg".to_string(), vec![(1920, 1080), (1280, 720), (640, 480)])];
        assert_eq!(pick(&big).unwrap().width, 1280);

        // Raw only: no bigger than 640x480, so USB 2.0 keeps up.
        let raw = vec![("yuyv422".to_string(), vec![(1280, 720), (640, 480), (640, 360)])];
        let m = pick(&raw).unwrap();
        assert_eq!((m.input_format.as_str(), m.width, m.height), ("yuyv422", 640, 480));

        // Equal area: the 16:9 size wins.
        let tie = vec![("mjpeg".to_string(), vec![(800, 450), (600, 600)])];
        assert_eq!(pick(&tie).unwrap().width, 800);

        // Nothing usable: let ffmpeg choose.
        assert_eq!(pick(&[]), None);
        assert_eq!(pick(&[("h264".into(), vec![(1280, 720)])]), None);
        assert_eq!(pick_capture_mode(&[], Preview), None);
    }

    #[test]
    fn pick_capture_mode_preview_decodes_no_more_than_it_shows() {
        use CapturePurpose::Preview;
        // beholaptop: 640x360 MJPEG is listed, so the preview uses it.
        let m = pick_capture_mode(&parse_v4l2_formats(LIST_FORMATS), Preview).unwrap();
        assert_eq!((m.input_format.as_str(), m.width, m.height), ("mjpeg", 640, 360));

        // No 640x360: the smallest that covers it (640x480 over 848x480).
        let f = vec![("mjpeg".to_string(), vec![(1280, 720), (848, 480), (640, 480), (320, 240)])];
        let m = pick_capture_mode(&f, Preview).unwrap();
        assert_eq!((m.width, m.height), (640, 480));

        // Nothing covers it: the largest there is.
        let f = vec![("mjpeg".to_string(), vec![(352, 288), (320, 240)])];
        assert_eq!(pick_capture_mode(&f, Preview).unwrap().width, 352);

        // Raw only: still capped at 640x480.
        let f = vec![("yuyv422".to_string(), vec![(1280, 720), (640, 480)])];
        assert_eq!(pick_capture_mode(&f, Preview).unwrap().width, 640);
    }

    #[test]
    fn record_kinds_and_notes() {
        assert_eq!(RecordKind::Audio.extension(), "m4a");
        assert_eq!(RecordKind::Video.folder_label(), "Videos");
        assert!(RecordKind::Audio.dir().ends_with("Music"));
        let name = Some("Camera_2026-12-02_09-30-00.m4a");
        assert_eq!(
            recording_note(RecordKind::Audio, &RecordingEnd::Stopped, name),
            "Audio saved to Music/Camera_2026-12-02_09-30-00.m4a"
        );
        assert_eq!(
            recording_note(RecordKind::Video, &RecordingEnd::CameraLost, Some("v.mp4")),
            "Camera disconnected. Video saved to Videos/v.mp4"
        );
        assert_eq!(
            recording_note(RecordKind::Video, &RecordingEnd::CameraLost, None),
            "Camera disconnected before anything was recorded."
        );
        let failed = RecordingEnd::Failed("default: Connection refused".into());
        assert_eq!(
            recording_note(RecordKind::Audio, &failed, None),
            "Recording failed: default: Connection refused"
        );
        assert!(recording_note(RecordKind::Audio, &failed, Some("a.m4a")).ends_with("Music/a.m4a"));
    }

    #[test]
    fn format_status_and_json_report_no_camera() {
        let status = SystemStatus {
            cameras: Vec::new(),
            mic: Some(MicVolume {
                volume: 0.40,
                muted: false,
            }),
        };
        let txt = format_status(&status);
        assert!(txt.contains("No cameras detected."));
        assert!(txt.contains("40%"));
        // camera_power is gone: it read 0 on beholaptop with the camera on.
        assert!(!txt.contains("switch"));

        let js = to_json(&status);
        assert!(js.contains("\"cameras\": []"));
        assert!(!js.contains("hardware_switch"));
        assert!(js.contains("\"percent\": 40"));
    }

    #[test]
    fn selftest_frame_has_exact_rgba_size() {
        let frame = selftest_frame(3);
        assert_eq!(frame.len(), PREVIEW_FRAME_BYTES);
    }

    #[test]
    fn libx264_detected_in_encoder_list() {
        let list = "Encoders:\n V..... = Video\n ------\n V....D libx264              libx264 H.264 (codec h264)\n V....D libx264rgb           libx264 RGB (codec h264)\n A....D aac                  AAC\n";
        assert!(encoders_have_libx264(list));
        assert!(!encoders_have_libx264(" V....D libx264rgb  x\n V....D mpeg4  MPEG-4 part 2\n"));
        assert!(!encoders_have_libx264(""));
    }
}
