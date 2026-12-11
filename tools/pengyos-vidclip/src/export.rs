//! FFmpeg export command construction + runner (port of ExportEngine +
//! ExportDialog's pure helpers).
//!
//! All argv/filter construction is done by pure functions so the exact command
//! is unit-testable without touching a binary. FFmpeg runs as a subprocess
//! with progress parsed from its stderr `time=` field.

use std::io::Read;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

use crate::format_seconds;

// --- Containers & codecs ---------------------------------------------------

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Container {
    Mp4,
    Mov,
    Mkv,
}

impl Container {
    pub fn as_str(&self) -> &'static str {
        match self {
            Container::Mp4 => "mp4",
            Container::Mov => "mov",
            Container::Mkv => "mkv",
        }
    }

    pub fn extension(&self) -> &'static str {
        match self {
            Container::Mp4 => "mp4",
            Container::Mov => "mov",
            Container::Mkv => "mkv",
        }
    }
}

/// The supported containers, in display order.
pub fn containers() -> [Container; 3] {
    [Container::Mp4, Container::Mov, Container::Mkv]
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum VideoCodec {
    H264,
    Hevc,
    Vp9,
    Av1,
}

impl VideoCodec {
    pub fn as_str(&self) -> &'static str {
        match self {
            VideoCodec::H264 => "h264",
            VideoCodec::Hevc => "hevc",
            VideoCodec::Vp9 => "vp9",
            VideoCodec::Av1 => "av1",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AudioCodec {
    Aac,
    Opus,
    Pcm,
}

impl AudioCodec {
    pub fn as_str(&self) -> &'static str {
        match self {
            AudioCodec::Aac => "aac",
            AudioCodec::Opus => "opus",
            AudioCodec::Pcm => "pcm",
        }
    }
}

/// Video short-codes ("h264","hevc","vp9","av1") valid for a container.
pub fn video_codecs_for_container(container: Container) -> Vec<VideoCodec> {
    match container {
        Container::Mp4 => vec![VideoCodec::H264, VideoCodec::Hevc, VideoCodec::Av1],
        Container::Mov => vec![VideoCodec::H264, VideoCodec::Hevc],
        Container::Mkv => vec![VideoCodec::Hevc, VideoCodec::Vp9, VideoCodec::Av1],
    }
}

/// Audio short-codes ("aac","opus","pcm") valid for a container.
pub fn audio_codecs_for_container(container: Container) -> Vec<AudioCodec> {
    match container {
        Container::Mp4 => vec![AudioCodec::Aac],
        Container::Mov => vec![AudioCodec::Aac, AudioCodec::Pcm],
        Container::Mkv => vec![AudioCodec::Opus],
    }
}

/// Human-readable label for a short code, e.g. "h264" → "H.264".
pub fn codec_label(code: &str, video: bool) -> String {
    if video {
        match code {
            "h264" => "H.264",
            "hevc" => "H.265",
            "vp9" => "VP9",
            "av1" => "AV1",
            other => return other.to_string(),
        }
        .to_string()
    } else {
        match code {
            "aac" => "AAC",
            "opus" => "Opus",
            "pcm" => "PCM",
            other => return other.to_string(),
        }
        .to_string()
    }
}

// --- Hardware encoders ---------------------------------------------------------

/// Where the video is encoded. `Software` is always the default; a GPU path is
/// only offered once [`probe_hw_encoders`] has seen it encode a frame, because
/// `ffmpeg -encoders` lists `*_nvenc` and `*_vaapi` whether or not the machine
/// has the hardware.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Default)]
pub enum Accel {
    #[default]
    Software,
    /// NVIDIA NVENC (`h264_nvenc`, `hevc_nvenc`, `av1_nvenc`).
    Nvenc,
    /// VA-API: Intel (iHD) and AMD (Mesa) (`h264_vaapi`, …).
    Vaapi,
}

impl Accel {
    pub fn label(&self) -> &'static str {
        match self {
            Accel::Software => "CPU",
            Accel::Nvenc => "NVIDIA GPU (NVENC)",
            Accel::Vaapi => "GPU (VA-API)",
        }
    }
}

/// The DRM render node VA-API encodes on.
pub const VAAPI_DEVICE: &str = "/dev/dri/renderD128";

/// The FFmpeg encoder for `codec` on `accel`, or `None` when that hardware
/// path has no encoder for the codec (NVENC has no VP9). Software always maps.
pub fn encoder_for(codec: VideoCodec, accel: Accel) -> Option<String> {
    match accel {
        Accel::Software => Some(video_encoder_name(codec.as_str())),
        Accel::Nvenc => match codec {
            VideoCodec::Vp9 => None,
            c => Some(format!("{}_nvenc", c.as_str())),
        },
        Accel::Vaapi => Some(format!("{}_vaapi", codec.as_str())),
    }
}

/// Every hardware encoder worth probing, as `(codec, accel, encoder name)`.
pub fn hw_candidates() -> Vec<(VideoCodec, Accel, String)> {
    let mut v = Vec::new();
    for accel in [Accel::Nvenc, Accel::Vaapi] {
        for codec in [VideoCodec::H264, VideoCodec::Hevc, VideoCodec::Vp9, VideoCodec::Av1] {
            if let Some(enc) = encoder_for(codec, accel) {
                v.push((codec, accel, enc));
            }
        }
    }
    v
}

/// FFmpeg arguments that encode one small black frame with `encoder` and throw
/// it away: success means the GPU and its driver really can encode this codec
/// (e.g. Alder Lake-N lists `av1_vaapi` but has no AV1 encoder).
pub fn hw_probe_args(encoder: &str) -> Vec<String> {
    let mut a: Vec<String> = ["-hide_banner", "-loglevel", "error", "-nostdin"]
        .iter()
        .map(|s| s.to_string())
        .collect();
    let vaapi = encoder.ends_with("_vaapi");
    if vaapi {
        a.extend(["-vaapi_device".to_string(), VAAPI_DEVICE.to_string()]);
    }
    a.extend(
        ["-f", "lavfi", "-i", "color=c=black:s=320x240:r=30:d=0.2", "-frames:v", "1"]
            .iter()
            .map(|s| s.to_string()),
    );
    if vaapi {
        a.extend(["-vf".to_string(), "format=nv12,hwupload".to_string()]);
    }
    a.extend(["-c:v".to_string(), encoder.to_string(), "-f".to_string(), "null".to_string(), "-".to_string()]);
    a
}

/// Probe the hardware encoders this machine can actually use (blocking; a few
/// hundred ms per candidate, so run it off the UI thread). Only encoders in
/// `listed` (from [`probe_encoders`]) are tried.
pub fn probe_hw_encoders(listed: &[String]) -> Vec<String> {
    hw_candidates()
        .into_iter()
        .filter(|(_, _, enc)| listed.iter().any(|l| l == enc))
        .filter(|(_, _, enc)| {
            Command::new(crate::probe::ffmpeg_path())
                .args(hw_probe_args(enc))
                .stdin(Stdio::null())
                .stdout(Stdio::null())
                .stderr(Stdio::null())
                .status()
                .map(|st| st.success())
                .unwrap_or(false)
        })
        .map(|(_, _, enc)| enc)
        .collect()
}

/// The GPU paths that can encode `codec`, given the encoders that passed
/// [`probe_hw_encoders`]. NVENC first (it is the faster of the two where both
/// exist, i.e. an NVIDIA card in an Intel/AMD machine).
pub fn accels_for(codec: VideoCodec, working_hw: &[String]) -> Vec<Accel> {
    [Accel::Nvenc, Accel::Vaapi]
        .into_iter()
        .filter(|a| {
            encoder_for(codec, *a)
                .map(|e| working_hw.iter().any(|w| *w == e))
                .unwrap_or(false)
        })
        .collect()
}

// --- Export settings ---------------------------------------------------------

/// Everything needed to build (and run) a single FFmpeg export command.
///
/// The clip range is `[in_ms, out_ms)` in milliseconds.
#[derive(Clone, Debug)]
pub struct ExportSettings {
    pub input_path: PathBuf,
    pub output_path: PathBuf,

    /// Range start, ms.
    pub in_ms: i64,
    /// Range end (exclusive), ms.
    pub out_ms: i64,

    pub container: Container,
    pub video_codec: VideoCodec,
    pub audio_codec: AudioCodec,

    /// `-c copy`, no re-encode.
    pub stream_copy: bool,
    /// true: input seeking (`-ss` before `-i`) + `-t`;
    /// false: output seeking (`-ss` after `-i`) + `-to`.
    pub fast_seek: bool,

    /// Quality (H.264/H.265/VP9/AV1). A CRF for the software encoders; the GPU
    /// encoders get the nearest equivalent (NVENC `-cq`, VA-API `-qp`).
    pub crf: i32,
    /// Where the video is encoded (CPU unless a probed GPU path was chosen).
    pub accel: Accel,
    /// Resolution scale factor (1.0 = unchanged).
    pub scale: f64,
    /// Audio bitrate in kbps.
    pub audio_bitrate_kbps: u32,

    /// Apply the loudnorm filter.
    pub normalize: bool,
    /// Extra volume boost in dB (0 = none).
    pub volume_boost_db: f64,

    /// Sections cut out with Trim, as source `[start_ms, end_ms)` ranges. Only
    /// the parts inside `[in_ms, out_ms)` matter; see [`kept_segments`].
    pub cuts: Vec<(i64, i64)>,
}

impl Default for ExportSettings {
    fn default() -> Self {
        Self {
            input_path: PathBuf::new(),
            output_path: PathBuf::new(),
            in_ms: 0,
            out_ms: 0,
            container: Container::Mp4,
            video_codec: VideoCodec::H264,
            audio_codec: AudioCodec::Aac,
            stream_copy: false,
            fast_seek: true,
            crf: 23,
            accel: Accel::Software,
            scale: 1.0,
            audio_bitrate_kbps: 192,
            normalize: true,
            volume_boost_db: 0.0,
            cuts: Vec::new(),
        }
    }
}

// --- Codec name → real FFmpeg encoder name ----------------------------------

pub fn video_encoder_name(codec: &str) -> String {
    match codec {
        "h264" => "libx264".to_string(),
        "hevc" => "libx265".to_string(),
        "vp9" => "libvpx-vp9".to_string(),
        "av1" => "libsvtav1".to_string(),
        other => other.to_string(), // unknown: pass through unchanged
    }
}

pub fn audio_encoder_name(codec: &str) -> String {
    match codec {
        "aac" => "aac".to_string(),
        "opus" => "libopus".to_string(),
        "pcm" => "pcm_s16le".to_string(),
        other => other.to_string(), // unknown: pass through unchanged
    }
}

// --- Filter fragments (pure, exact strings) ---------------------------------

/// The fixed loudness-normalization filter (spec §6: -16 LUFS, -1.5 dB
/// true-peak, 11 LRA).
pub fn loudnorm_filter() -> String {
    "loudnorm=I=-16:TP=-1.5:LRA=11".to_string()
}

/// `volume=+<db>dB`; empty when `db <= 0`.
pub fn volume_filter(db: f64) -> String {
    if db <= 0.0 {
        return String::new();
    }
    format!("volume=+{}dB", format_seconds(db))
}

/// Comma-joined audio filter chain (loudnorm and/or volume). Empty when
/// neither is enabled.
pub fn audio_filter_chain(normalize: bool, volume_boost_db: f64) -> String {
    let mut parts: Vec<String> = Vec::new();
    if normalize {
        parts.push(loudnorm_filter());
    }
    let vol = volume_filter(volume_boost_db);
    if !vol.is_empty() {
        parts.push(vol);
    }
    parts.join(",")
}

/// Video filter chain; only a `scale=` term when `scale != 1.0`, else empty.
pub fn video_filter_chain(scale: f64) -> String {
    if (scale - 1.0).abs() < 1e-6 {
        return String::new();
    }
    // Keep both dimensions even (required by yuv420p etc.) via trunc(.../2)*2.
    let s = format_seconds(scale);
    format!("scale=trunc(iw*{s}/2)*2:trunc(ih*{s}/2)*2")
}

// --- Trim: cut-out sections (pure) --------------------------------------------

/// Add the cut `[a, b)` to `cuts`, kept sorted with overlapping or touching
/// cuts merged into one. An empty or reversed range changes nothing.
pub fn add_cut(cuts: &[(i64, i64)], a: i64, b: i64) -> Vec<(i64, i64)> {
    let mut all: Vec<(i64, i64)> = cuts.to_vec();
    if b > a {
        all.push((a, b));
    }
    all.sort();
    let mut out: Vec<(i64, i64)> = Vec::new();
    for (s, e) in all {
        match out.last_mut() {
            Some(last) if s <= last.1 => last.1 = last.1.max(e),
            _ => out.push((s, e)),
        }
    }
    out
}

/// The parts of `[in_ms, out_ms)` that survive the cuts, in source ms.
pub fn kept_segments(in_ms: i64, out_ms: i64, cuts: &[(i64, i64)]) -> Vec<(i64, i64)> {
    let mut out = Vec::new();
    let mut pos = in_ms;
    for &(a, b) in &add_cut(cuts, 0, 0) {
        if b <= pos || a >= out_ms {
            continue;
        }
        if a > pos {
            out.push((pos, a.min(out_ms)));
        }
        pos = pos.max(b);
        if pos >= out_ms {
            break;
        }
    }
    if pos < out_ms {
        out.push((pos, out_ms));
    }
    out
}

/// Length of the exported clip after the cuts, ms.
pub fn kept_duration_ms(in_ms: i64, out_ms: i64, cuts: &[(i64, i64)]) -> i64 {
    kept_segments(in_ms, out_ms, cuts).iter().map(|(a, b)| b - a).sum()
}

/// The cut containing `ms`, if any (playback jumps to its end).
pub fn cut_at(cuts: &[(i64, i64)], ms: i64) -> Option<(i64, i64)> {
    cuts.iter().copied().find(|&(a, b)| a <= ms && ms < b)
}

/// `select`/`aselect` + `setpts`/`asetpts` filters that keep `segs` and close
/// the gaps between them. `offset_ms` is the source time that filter time 0
/// stands for (the IN point under input seeking, 0 under output seeking).
///
/// Times are rebuilt from each frame's own timestamp minus the total length
/// of the gaps before it, so variable-frame-rate phone video and audio stay in
/// sync (`N/FRAME_RATE/TB` would drift). Empty when there is nothing to cut.
pub fn cut_filters(segs: &[(i64, i64)], offset_ms: i64) -> Option<(String, String)> {
    if segs.len() < 2 {
        return None;
    }
    let sec = |ms: i64| format_seconds((ms - offset_ms) as f64 / 1000.0);
    let keep = segs
        .iter()
        .map(|&(a, b)| format!("between(t,{},{})", sec(a), sec(b)))
        .collect::<Vec<_>>()
        .join("+");
    // Before segment k, the gaps total sum(seg[j].start - seg[j-1].end, j<=k).
    let shift = segs
        .windows(2)
        .map(|w| format!("gte(T,{})*{}", sec(w[1].0), format_seconds((w[1].0 - w[0].1) as f64 / 1000.0)))
        .collect::<Vec<_>>()
        .join("+");
    Some((
        format!("select='{keep}',setpts='PTS-({shift})/TB'"),
        format!("aselect='{keep}',asetpts='PTS-({shift})/TB'"),
    ))
}

/// A stream copy cannot drop trimmed sections (it can only cut at keyframes,
/// one range per run), and cuts that remove the whole range leave nothing.
pub fn check_cuts(s: &ExportSettings) -> Result<(), String> {
    let segs = kept_segments(s.in_ms, s.out_ms, &s.cuts);
    if segs.is_empty() {
        return Err("Nothing left to export: the trims remove the whole range".into());
    }
    if s.stream_copy && segs.len() > 1 {
        return Err("Copy (stream copy) cannot leave out trimmed sections: turn Copy off".into());
    }
    Ok(())
}

// --- Command construction (pure) --------------------------------------------

/// Build the full FFmpeg argument list (program name excluded).
pub fn build_args(s: &ExportSettings) -> Vec<String> {
    let mut a: Vec<String> = Vec::new();
    a.push("-y".into());

    // A GPU path with no encoder for this codec falls back to the CPU.
    let accel = if s.stream_copy || encoder_for(s.video_codec, s.accel).is_none() {
        Accel::Software
    } else {
        s.accel
    };
    if accel == Accel::Vaapi {
        a.push("-vaapi_device".into());
        a.push(VAAPI_DEVICE.into());
    }

    // Trims at either end just move the range: seek from the first kept part
    // to the end of the last. Only cuts in the middle need filters.
    let segs = kept_segments(s.in_ms, s.out_ms, &s.cuts);
    let (in_ms, out_ms) = match (segs.first(), segs.last()) {
        (Some(f), Some(l)) => (f.0, l.1),
        _ => (s.in_ms, s.out_ms),
    };
    let in_sec = in_ms as f64 / 1000.0;
    // Output seeking: -to applies after the cut filters closed the gaps.
    let gaps_ms = (out_ms - in_ms) - kept_duration_ms(in_ms, out_ms, &s.cuts);
    let end_sec = (out_ms - gaps_ms) as f64 / 1000.0;
    let dur_sec = (out_ms - in_ms) as f64 / 1000.0;

    // --- Seek + input ---
    if s.fast_seek {
        a.push("-ss".into());
        a.push(format_seconds(in_sec));
    }
    a.push("-i".into());
    a.push(s.input_path.to_string_lossy().into_owned());
    if !s.fast_seek {
        a.push("-ss".into());
        a.push(format_seconds(in_sec));
    }

    // --- Duration / end ---
    if s.fast_seek {
        a.push("-t".into());
        a.push(format_seconds(dur_sec));
    } else {
        a.push("-to".into());
        a.push(format_seconds(end_sec));
    }

    // --- Streams ---
    if s.stream_copy {
        a.push("-c".into());
        a.push("copy".into());
    } else {
        // Video
        a.push("-c:v".into());
        a.push(encoder_for(s.video_codec, accel).unwrap_or_default());
        a.extend(video_quality_args(s.video_codec, accel, s.crf));
        // H.264 at 4:2:0 8-bit: a 10-bit or 4:4:4 source would otherwise give a
        // High 10 / High 4:4:4 stream most players and sites refuse.
        if s.video_codec == VideoCodec::H264 && accel != Accel::Vaapi {
            a.push("-pix_fmt".into());
            a.push("yuv420p".into());
        }
        // Trimmed-out sections go first, before scaling and the GPU upload.
        let offset = if s.fast_seek { in_ms } else { 0 };
        let cut = cut_filters(&segs, offset);
        let mut vf = video_filter_chain(s.scale);
        if let Some((cv, _)) = &cut {
            vf = if vf.is_empty() { cv.clone() } else { format!("{cv},{vf}") };
        }
        if accel == Accel::Vaapi {
            // Frames go to the GPU after any (CPU) scaling.
            if !vf.is_empty() {
                vf.push(',');
            }
            vf.push_str("format=nv12,hwupload");
        }
        if !vf.is_empty() {
            a.push("-vf".into());
            a.push(vf);
        }

        // Audio
        a.push("-c:a".into());
        a.push(audio_encoder_name(s.audio_codec.as_str()));
        // PCM has no meaningful bitrate; skip -b:a for it.
        if s.audio_codec != AudioCodec::Pcm {
            a.push("-b:a".into());
            a.push(format!("{}k", s.audio_bitrate_kbps));
        }
        let mut af = audio_filter_chain(s.normalize, s.volume_boost_db);
        if let Some((_, ca)) = &cut {
            af = if af.is_empty() { ca.clone() } else { format!("{ca},{af}") };
        }
        if !af.is_empty() {
            a.push("-af".into());
            a.push(af);
        }
    }

    // MP4/MOV: put the index first so the clip starts playing before it has
    // fully downloaded (sharing in a browser or a chat app).
    if matches!(s.container, Container::Mp4 | Container::Mov) {
        a.push("-movflags".into());
        a.push("+faststart".into());
    }

    a.push(s.output_path.to_string_lossy().into_owned());
    a
}

/// Rate-control arguments for `codec` on `accel` from one quality number (a
/// CRF, lower = better; 23 is the default).
pub fn video_quality_args(codec: VideoCodec, accel: Accel, crf: i32) -> Vec<String> {
    let v: Vec<&str> = match accel {
        Accel::Software => {
            let q = software_crf(codec, crf).to_string();
            let v: Vec<&str> = match codec {
                // libvpx-vp9: a bare -crf is only a cap under its default bitrate
                // (constrained quality), so -b:v 0 for constant quality. Its
                // defaults are also its slowest settings (a 20 s 1080p clip took
                // 11 minutes): `good` with cpu-used 4 and row threading is the
                // usual speed/quality point.
                VideoCodec::Vp9 => vec!["-crf", &q, "-b:v", "0", "-deadline", "good", "-cpu-used", "4", "-row-mt", "1"],
                _ => vec!["-crf", &q],
            };
            return v.into_iter().map(String::from).collect();
        }
        // Constant-quality VBR with no bitrate cap.
        Accel::Nvenc => vec!["-preset", "p5", "-rc", "vbr", "-b:v", "0", "-cq"],
        Accel::Vaapi => vec!["-rc_mode", "CQP", "-qp"],
    };
    let mut out: Vec<String> = v.into_iter().map(String::from).collect();
    out.push(hw_quality(codec, accel, crf).to_string());
    out
}

/// The quality slider is on x264's CRF scale (0..51, 23 the default), the scale
/// x265 uses too. SVT-AV1 and libvpx-vp9 count 0..63, where 23 is near-lossless:
/// a 20 s 1080p phone clip came out 64 MB as AV1 against 28 MB as H.264.
/// Shifting by their usual defaults (SVT-AV1 35, VP9 31 for 1080p) keeps the
/// slider meaning about the same quality for every codec.
pub fn software_crf(codec: VideoCodec, crf: i32) -> i32 {
    match codec {
        VideoCodec::Av1 => (crf + 12).clamp(0, 63),
        VideoCodec::Vp9 => (crf + 8).clamp(0, 63),
        VideoCodec::H264 | VideoCodec::Hevc => crf.clamp(0, 51),
    }
}

/// A CRF on the GPU encoders' own scales: NVENC's -cq and VA-API's H.264/H.265
/// -qp are 0..51 like x264's CRF; VA-API's VP9/AV1 -qp is a 0..255 q-index.
///
/// VA-API's constant QP spends far more bits than a CRF of the same number
/// (it never relaxes on busy frames): at 23 an AMD H.265 export of a Pixel
/// clip came out bigger than the source. QP = CRF + 3 matched libx264 CRF 23
/// (VMAF ~94, same size) on both Intel iHD and AMD radeonsi (2026-12-11).
pub fn hw_quality(codec: VideoCodec, accel: Accel, crf: i32) -> i32 {
    match (accel, codec) {
        (Accel::Vaapi, VideoCodec::Vp9 | VideoCodec::Av1) => (crf * 4).clamp(0, 255),
        (Accel::Vaapi, VideoCodec::H264 | VideoCodec::Hevc) => (crf + 3).clamp(0, 51),
        _ => crf.clamp(0, 51),
    }
}

/// Default output path: `<input stem>_clip.<container ext>` in the input
/// file's directory.
pub fn default_output_path(input: &Path, container: Container) -> PathBuf {
    let stem = input
        .file_stem()
        .map(|s| s.to_string_lossy().into_owned())
        .unwrap_or_else(|| "clip".into());
    let mut out = input.with_file_name(format!("{stem}_clip.{}", container.extension()));
    if out == input {
        // Degenerate (no stem): fall back to a sibling name.
        out = input.with_file_name(format!("{}_clip.{}", stem, container.extension()));
    }
    out
}

// --- Progress parsing ---------------------------------------------------------

/// Latest `time=HH:MM:SS.mmm` value found in FFmpeg stderr, in seconds (0.0
/// when none). FFmpeg uses both ',' and '.' as the fractional separator. Pure:
/// this is the whole progress-parsing surface.
pub fn last_time_seconds(ffmpeg_stderr_text: &str) -> f64 {
    let bytes = ffmpeg_stderr_text.as_bytes();
    let mut last = 0.0;
    let mut i = 0;
    while i + 5 <= bytes.len() {
        if &bytes[i..i + 5] == b"time=" {
            // Word boundary: the char before must not be alphanumeric/_.
            let prev_ok = i == 0 || !matches!(bytes[i - 1], b'0'..=b'9' | b'a'..=b'z' | b'A'..=b'Z' | b'_');
            if prev_ok {
                if let Some((h, m, s, frac, next)) = parse_time_at(bytes, i + 5) {
                    last = h as f64 * 3600.0 + m as f64 * 60.0 + s as f64 + frac as f64 / 1000.0;
                    i = next;
                    continue;
                }
            }
        }
        i += 1;
    }
    last
}

/// Try to parse `HH:MM:SS<frac>` at `pos` in `bytes`. Returns
/// (h, m, s, frac_millis, next_index). The fractional part is 1..3 digits
/// preceded by ',' or '.'.
fn parse_time_at(bytes: &[u8], pos: usize) -> Option<(u32, u32, u32, u32, usize)> {
    let n = |start: usize| -> Option<u32> {
        if start + 2 > bytes.len() {
            return None;
        }
        let a = bytes[start];
        let b = bytes[start + 1];
        if !a.is_ascii_digit() || !b.is_ascii_digit() {
            return None;
        }
        Some(((a - b'0') * 10 + (b - b'0')) as u32)
    };
    let h = n(pos)?;
    if *bytes.get(pos + 2)? != b':' {
        return None;
    }
    let m = n(pos + 3)?;
    if *bytes.get(pos + 5)? != b':' {
        return None;
    }
    let s = n(pos + 6)?;
    let sep = *bytes.get(pos + 8)?;
    if sep != b',' && sep != b'.' {
        return None;
    }
    // 1..3 fractional digits.
    let mut frac = 0u32;
    let mut digits = 0;
    let mut j = pos + 9;
    while digits < 3 && j < bytes.len() && bytes[j].is_ascii_digit() {
        frac = frac * 10 + (bytes[j] - b'0') as u32;
        digits += 1;
        j += 1;
    }
    if digits == 0 {
        return None;
    }
    while digits < 3 {
        frac *= 10;
        digits += 1;
    }
    Some((h, m, s, frac, j))
}

// --- Encoder probing ----------------------------------------------------------

/// Run `ffmpeg -encoders` and return the list of available encoder names.
pub fn probe_encoders() -> Vec<String> {
    let output = Command::new(crate::probe::ffmpeg_path())
        .args(["-hide_banner", "-encoders"])
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .output();
    match output {
        Ok(o) if o.status.success() => parse_encoder_list(&String::from_utf8_lossy(&o.stdout)),
        _ => Vec::new(),
    }
}

/// Parse `ffmpeg -encoders` text into encoder names (pure, testable).
pub fn parse_encoder_list(text: &str) -> Vec<String> {
    let mut encs = std::collections::BTreeSet::new();
    for raw in text.lines() {
        if raw.contains(" = ") {
            continue; // legend line, e.g. " V..... = Video"
        }
        let tok: Vec<&str> = raw.split_whitespace().collect();
        if tok.len() < 2 {
            continue;
        }
        let flags = tok[0];
        if flags.len() != 6 {
            continue;
        }
        if !flags.chars().all(|c| "VASFXBD.".contains(c)) {
            continue;
        }
        encs.insert(tok[1].to_string());
    }
    encs.into_iter().collect()
}

/// Filter `codes` (short codec codes) down to those whose *real* FFmpeg
/// encoder name is present in `available` (from `probe_encoders`). When
/// `available` is empty — e.g. the probe failed or ffmpeg is missing — the
/// input is returned unchanged (fail open) so the UI still offers a sane
/// default set.
pub fn filter_supported(codes: &[&str], available: &[String], video: bool) -> Vec<String> {
    if available.is_empty() {
        return codes.iter().map(|s| s.to_string()).collect();
    }
    codes
        .iter()
        .filter(|code| {
            let enc = if video {
                video_encoder_name(code)
            } else {
                audio_encoder_name(code)
            };
            available.iter().any(|a| *a == enc)
        })
        .map(|code| code.to_string())
        .collect()
}

// --- Runner --------------------------------------------------------------------

/// The part of FFmpeg's stderr worth showing: the progress lines
/// (`frame=… time=…`, carriage-return separated) are dropped, and the last few
/// remaining lines are kept.
pub fn stderr_error_text(stderr: &str) -> String {
    let lines: Vec<&str> = stderr
        .split(['\n', '\r'])
        .map(str::trim)
        .filter(|l| !l.is_empty() && !(l.starts_with("frame=") || l.starts_with("size=")))
        .collect();
    let start = lines.len().saturating_sub(6);
    lines[start..].join("\n")
}

/// Result of an export run.
#[derive(Clone, Debug, Default)]
pub struct ExportResult {
    pub success: bool,
    pub exit_code: i32,
    /// 0..1, best-effort parse of the last `time=` seen.
    pub progress: f64,
    /// true when the user cancelled the export.
    pub cancelled: bool,
    /// Populated on failure.
    pub error: String,
}

/// Run a full export synchronously (blocking).
///
/// `progress` is updated (0..1) as FFmpeg's stderr reports time; `cancel`
/// kills the process when set (result carries `cancelled = true`). Progress is
/// relative to the requested clip duration.
pub fn run_export(
    s: &ExportSettings,
    progress: &Arc<Mutex<f64>>,
    cancel: &AtomicBool,
) -> ExportResult {
    let mut r = ExportResult::default();
    if let Err(e) = check_cuts(s) {
        r.error = e;
        return r;
    }
    let args = build_args(s);

    // -hide_banner here, not in build_args: the banner is only noise in the
    // error text, and build_args stays the exact command the tests pin.
    let mut child = match Command::new(crate::probe::ffmpeg_path())
        .arg("-hide_banner")
        .args(&args)
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
    {
        Ok(c) => c,
        Err(e) => {
            r.error = format!("Failed to start ffmpeg: {e}");
            return r;
        }
    };

    let stderr = child.stderr.take();
    // Progress is against the clip as exported: ffmpeg's time= is output time.
    let dur_sec = kept_duration_ms(s.in_ms, s.out_ms, &s.cuts) as f64 / 1000.0;

    // Keep the LAST ~8 KB of stderr for the error message: `acc` is that
    // window. (Earlier versions copied it into a separate tail only once it
    // passed 8 KB, so a short failure like "Unknown encoder 'libx264'" was
    // still lost and the UI showed a bare exit code.)
    let mut acc: Vec<u8> = Vec::new();
    if let Some(mut err) = stderr {
        let mut buf = [0u8; 4096];
        loop {
            if cancel.load(Ordering::Relaxed) {
                let _ = child.kill();
                r.cancelled = true;
                break;
            }
            match err.read(&mut buf) {
                Ok(0) => break,
                Ok(n) => {
                    acc.extend_from_slice(&buf[..n]);
                    // Keep the last ~8 KB.
                    if acc.len() > 8192 {
                        let cut = acc.len() - 8192;
                        acc.drain(..cut);
                    }
                    let text = String::from_utf8_lossy(&acc);
                    let t = last_time_seconds(&text);
                    if dur_sec > 0.0 {
                        let p = (t / dur_sec).clamp(0.0, 1.0);
                        if let Ok(mut g) = progress.lock() {
                            *g = p;
                        }
                    }
                }
                Err(ref e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
                Err(_) => break,
            }
        }
    }

    let status = child.wait();
    let exit_code = match status {
        Ok(st) => st.code().unwrap_or(-1),
        Err(_) => -1,
    };

    if dur_sec > 0.0 {
        if let Ok(mut g) = progress.lock() {
            *g = (*g).clamp(0.0, 1.0);
        }
    }

    if r.cancelled {
        return r;
    }

    r.exit_code = exit_code;
    if exit_code != 0 {
        // The stderr tail holds the real failure (e.g. "Unknown encoder
        // 'libx264'"); only fall back to the bare exit code when it is empty.
        let mut err_text = stderr_error_text(&String::from_utf8_lossy(&acc));
        if err_text.is_empty() {
            err_text = format!("ffmpeg exited with code {exit_code}");
        }
        r.error = format!("ffmpeg failed: {err_text}");
        return r;
    }

    if let Ok(mut g) = progress.lock() {
        *g = 1.0;
    }
    r.success = true;
    r
}