//! Frame + audio decode streams off FFmpeg (port of ScrubPreview, extended).
//!
//! The Qt original linked libav* directly for its instant-scrub decoder; this
//! port drives the system `ffmpeg` binary instead (same policy as
//! MediaProbe/ExportEngine — no FFmpeg build dependency):
//!
//! - [`decode_frame`] — one-shot "nearest frame" decode for instant scrub
//!   previews (`-ss` input seek + `-frames:v 1`, rawvideo out).
//! - [`VideoStream`] — continuous frame reader for playback.
//! - [`AudioStream`] — continuous PCM reader for playback (s16le out).

use std::io::{Read, Write};
use std::process::{Child, Command, Stdio};

use crate::probe::MediaInfo;

/// A decoded video frame as RGBA pixels.
#[derive(Clone, Debug)]
pub struct Frame {
    pub width: u32,
    pub height: u32,
    /// `width * height * 4` bytes, RGBA8.
    pub rgba: Vec<u8>,
    /// Presentation timestamp in ms (best-effort from fps).
    pub pts_ms: i64,
}

impl Frame {
    pub fn new(width: u32, height: u32, pts_ms: i64) -> Self {
        Self {
            width,
            height,
            rgba: vec![0u8; (width as usize) * (height as usize) * 4],
            pts_ms,
        }
    }
}

/// Preview frames must stay under the renderer's synchronous-upload limit.
///
/// This iced fork's wgpu image cache (`iced/wgpu/src/image/cache.rs`) uploads
/// images synchronously only while `image.len() < MAX_SYNC_SIZE` (2 MiB);
/// larger frames go to the async raster worker and `upload_raster` returns
/// `None` — the Image widget then draws *nothing* until the worker finishes
/// and the next redraw happens. With per-frame-unique handles that is a blank
/// (window-background) flash between every frame: unwatchable at 30 fps.
/// Capping previews at 480k pixels (≈1.83 MiB as RGBA) keeps every frame on
/// the synchronous path. The cap is on pixel COUNT, not width, so 4:3 and
/// portrait sources stay under the limit too.
pub const PREVIEW_PIXEL_BUDGET: u32 = 480_000;

/// Compute the preview geometry: capped to `max_width` (0 = native) AND to
/// [`PREVIEW_PIXEL_BUDGET`] pixels, preserving aspect (both at least 1px).
/// Returns (w, h).
pub fn preview_geometry(info: &MediaInfo, max_width: u32) -> (u32, u32) {
    let (w, h) = (info.width.max(1), info.height.max(1));
    let mut nw = w;
    let mut nh = h;
    if max_width > 0 && nw > max_width {
        nw = max_width;
        nh = ((h as u64 * nw as u64) / w as u64).max(1) as u32;
    }
    if nw.saturating_mul(nh) > PREVIEW_PIXEL_BUDGET {
        let scale =
            (PREVIEW_PIXEL_BUDGET as f64 / (nw as f64 * nh as f64)).sqrt();
        nw = ((nw as f64) * scale).floor().max(1.0) as u32;
        nh = ((nh as f64) * scale).floor().max(1.0) as u32;
    }
    (nw, nh)
}

fn frame_cmd() -> Command {
    let mut c = Command::new(crate::probe::ffmpeg_path());
    c.arg("-nostdin").args(["-v", "error"]);
    c
}

/// Decode and return the video frame nearest to `target_ms` (port of
/// ScrubPreview::frameAt, via fast input seek). `max_width` caps the returned
/// frame width (0 = native).
pub fn decode_frame(
    path: &str,
    target_ms: i64,
    info: &MediaInfo,
    max_width: u32,
) -> Result<Frame, String> {
    let (w, h) = preview_geometry(info, max_width);
    // -ss before -i: fast input seek; ffmpeg decodes forward to the target.
    let mut cmd = frame_cmd();
    cmd.arg("-ss")
        .arg(crate::format_seconds(target_ms as f64 / 1000.0))
        .arg("-i")
        .arg(path)
        .args(["-map", "0:v:0", "-frames:v", "1"])
        .args(["-f", "rawvideo", "-pix_fmt", "rgba"]);
    if w != info.width || h != info.height {
        cmd.args(["-vf", &format!("scale={w}:{h}")]);
    }
    cmd.arg("-")
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());

    let mut child = cmd.spawn().map_err(|e| format!("failed to start ffmpeg: {e}"))?;
    let mut out = Vec::with_capacity((w as usize) * (h as usize) * 4);
    let mut buf = [0u8; 65536];
    if let Some(mut stdout) = child.stdout.take() {
        loop {
            match stdout.read(&mut buf) {
                Ok(0) => break,
                Ok(n) => {
                    out.extend_from_slice(&buf[..n]);
                    if out.len() >= out.capacity() {
                        break;
                    }
                }
                Err(ref e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
                Err(e) => {
                    let _ = child.kill();
                    let _ = child.wait();
                    return Err(format!("frame read failed: {e}"));
                }
            }
        }
    }
    let status = child.wait();
    let need = (w as usize) * (h as usize) * 4;
    if out.len() < need {
        let mut err = String::new();
        if let Some(mut e) = child.stderr.take() {
            let _ = e.read_to_string(&mut err);
        }
        // A frame past EOF is not an error: return the last good frame if we
        // have one, otherwise report the decode failure.
        if out.is_empty() {
            return Err(format!(
                "no frame decoded (got {} of {need} bytes){}",
                out.len(),
                if err.trim().is_empty() {
                    String::new()
                } else {
                    format!(": {}", err.trim())
                }
            ));
        }
        // Partial frame: pad/truncate to the expected size.
        out.resize(need, 0);
    }
    let _ = status;

    Ok(Frame {
        width: w,
        height: h,
        rgba: out,
        pts_ms: target_ms,
    })
}

/// Continuous video frame reader for playback.
pub struct VideoStream {
    /// `None` once the child has been taken (see `take_child`).
    child: Option<Child>,
    stdout: std::io::BufReader<std::process::ChildStdout>,
    width: u32,
    height: u32,
    frame_size: usize,
    fps: f64,
    start_ms: i64,
    index: u64,
}

impl VideoStream {
    /// Spawn ffmpeg streaming rawvideo RGBA frames from `start_ms`.
    /// `max_width` caps the decode resolution (0 = native).
    pub fn spawn(
        path: &str,
        start_ms: i64,
        info: &MediaInfo,
        max_width: u32,
    ) -> Result<Self, String> {
        let (w, h) = preview_geometry(info, max_width);
        let mut cmd = Command::new(crate::probe::ffmpeg_path());
        cmd.arg("-nostdin")
            .args(["-v", "error"])
            .arg("-ss")
            .arg(crate::format_seconds(start_ms as f64 / 1000.0))
            .arg("-i")
            .arg(path)
            .args(["-map", "0:v:0"])
            .args(["-f", "rawvideo", "-pix_fmt", "rgba"]);
        if w != info.width || h != info.height {
            cmd.args(["-vf", &format!("scale={w}:{h}")]);
        }
        cmd.arg("-")
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null());

        let mut child = cmd
            .spawn()
            .map_err(|e| format!("failed to start ffmpeg video stream: {e}"))?;
        let stdout = child
            .stdout
            .take()
            .ok_or("no stdout from ffmpeg video stream")?;
        Ok(Self {
            child: Some(child),
            stdout: std::io::BufReader::with_capacity(
                (w as usize) * (h as usize) * 4 * 4,
                stdout,
            ),
            width: w,
            height: h,
            frame_size: (w as usize) * (h as usize) * 4,
            fps: if info.fps > 0.0 { info.fps } else { 30.0 },
            start_ms,
            index: 0,
        })
    }

    /// Read the next frame; `Ok(None)` at clean EOF.
    pub fn read_frame(&mut self) -> Result<Option<Frame>, String> {
        let mut buf = vec![0u8; self.frame_size];
        match self.stdout.read_exact(&mut buf) {
            Ok(()) => {}
            Err(ref e) if e.kind() == std::io::ErrorKind::UnexpectedEof => return Ok(None),
            Err(ref e) if e.kind() == std::io::ErrorKind::Interrupted => {
                return self.read_frame()
            }
            Err(e) => return Err(format!("video stream read failed: {e}")),
        }
        let frame_ms = 1000.0 / self.fps;
        let pts_ms = self.start_ms + (self.index as f64 * frame_ms) as i64;
        self.index += 1;
        Ok(Some(Frame {
            width: self.width,
            height: self.height,
            rgba: buf,
            pts_ms,
        }))
    }

    pub fn kill(&mut self) {
        if let Some(child) = self.child.as_mut() {
            let _ = child.kill();
            let _ = child.wait();
        }
    }

    /// Take ownership of the ffmpeg child so an outside stopper can kill it
    /// (the stream's Drop then becomes a no-op). Used by the player to unblock
    /// a thread that is parked in `read_frame`.
    pub fn take_child(&mut self) -> Option<Child> {
        self.child.take()
    }
}

impl Drop for VideoStream {
    fn drop(&mut self) {
        self.kill();
    }
}

/// Build the atempo filter chain for a playback rate (0.5..2.0 per stage).
pub fn atempo_chain(rate: f64) -> String {
    if (rate - 1.0).abs() < 1e-6 {
        return String::new();
    }
    let r = rate.clamp(0.25, 4.0);
    let mut parts = Vec::new();
    let mut remaining = r;
    while remaining > 2.0 + 1e-6 {
        parts.push("atempo=2.0".to_string());
        remaining /= 2.0;
    }
    while remaining < 0.5 - 1e-6 {
        parts.push("atempo=0.5".to_string());
        remaining /= 0.5;
    }
    if (remaining - 1.0).abs() > 1e-6 {
        parts.push(format!("atempo={}", crate::format_seconds(remaining)));
    }
    parts.join(",")
}

/// Continuous PCM audio reader for playback (s16le, fixed rate/channels).
pub struct AudioStream {
    /// `None` once the child has been taken (see `take_child`).
    child: Option<Child>,
    stdout: std::io::BufReader<std::process::ChildStdout>,
    pub sample_rate: u32,
    pub channels: u32,
}

impl AudioStream {
    /// Spawn ffmpeg streaming s16le PCM from `start_ms`. `volume` is a linear
    /// factor (1.0 = unchanged, 0 = mute); `rate` applies atempo.
    pub fn spawn(
        path: &str,
        start_ms: i64,
        info: &MediaInfo,
        volume: f32,
        rate: f64,
    ) -> Result<Self, String> {
        let sample_rate = if info.sample_rate > 0 {
            info.sample_rate
        } else {
            48000
        };
        let channels = if info.channels > 0 { info.channels } else { 2 };

        let mut af_parts = Vec::new();
        if (volume - 1.0).abs() > 1e-6 {
            af_parts.push(format!("volume={}", crate::format_seconds(volume as f64)));
        }
        let tempo = atempo_chain(rate);
        if !tempo.is_empty() {
            af_parts.push(tempo);
        }

        let mut cmd = Command::new(crate::probe::ffmpeg_path());
        cmd.arg("-nostdin")
            .args(["-v", "error"])
            .arg("-ss")
            .arg(crate::format_seconds(start_ms as f64 / 1000.0))
            .arg("-i")
            .arg(path)
            .args(["-map", "0:a:0", "-vn"])
            .args(["-f", "s16le"])
            .args(["-ar", &sample_rate.to_string()])
            .args(["-ac", &channels.to_string()]);
        if !af_parts.is_empty() {
            cmd.args(["-af", &af_parts.join(",")]);
        }
        cmd.arg("-")
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null());

        let mut child = cmd
            .spawn()
            .map_err(|e| format!("failed to start ffmpeg audio stream: {e}"))?;
        let stdout = child
            .stdout
            .take()
            .ok_or("no stdout from ffmpeg audio stream")?;
        Ok(Self {
            child: Some(child),
            stdout: std::io::BufReader::with_capacity(65536, stdout),
            sample_rate,
            channels,
        })
    }

    /// Read up to `buf.len()` bytes of PCM; `Ok(0)` at clean EOF.
    pub fn read_chunk(&mut self, buf: &mut [u8]) -> Result<usize, String> {
        match self.stdout.read(buf) {
            Ok(n) => Ok(n),
            Err(ref e) if e.kind() == std::io::ErrorKind::Interrupted => {
                self.read_chunk(buf)
            }
            Err(e) => Err(format!("audio stream read failed: {e}")),
        }
    }

    pub fn kill(&mut self) {
        if let Some(child) = self.child.as_mut() {
            let _ = child.kill();
            let _ = child.wait();
        }
    }

    /// Take ownership of the ffmpeg child (see `VideoStream::take_child`).
    pub fn take_child(&mut self) -> Option<Child> {
        self.child.take()
    }
}

impl Drop for AudioStream {
    fn drop(&mut self) {
        self.kill();
    }
}

/// Write a whole buffer, retrying on Interrupted.
pub fn write_all(w: &mut impl Write, buf: &[u8]) -> std::io::Result<()> {
    let mut written = 0;
    while written < buf.len() {
        match w.write(&buf[written..]) {
            Ok(0) => return Err(std::io::Error::new(std::io::ErrorKind::WriteZero, "write zero")),
            Ok(n) => written += n,
            Err(ref e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
            Err(e) => return Err(e),
        }
    }
    Ok(())
}