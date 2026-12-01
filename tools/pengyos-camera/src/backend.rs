//! Live media backend for `pengyos-camera` (behind feature `cosmic`).
//!
//! Spawns and supervises the system tools already shipped in PengyOS Desktop:
//! - `ffmpeg` for live V4L2 RGBA preview, simultaneous preview + `.mp4`
//!   recording, and PNG photo saving
//! - `pw-record` for real-time microphone level metering and 3-second mic test
//! - `pw-play` for playing back the 3-second mic test
//! - `wpctl` for reading/setting the default PipeWire audio source volume/mute

use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Duration;

use crate::{
    ffmpeg_photo_args, ffmpeg_preview_args, ffmpeg_record_args, parse_wpctl_volume, AudioLevel,
    AudioMeter, MicVolume, PREVIEW_FRAME_BYTES, PREVIEW_HEIGHT, PREVIEW_WIDTH,
};

/// Latest RGBA frame shared between the reader thread and the UI timer.
pub struct FrameBuffer {
    inner: Mutex<Option<(u64, Vec<u8>)>>,
    seq: Mutex<u64>,
}

impl Default for FrameBuffer {
    fn default() -> Self {
        Self::new()
    }
}

impl FrameBuffer {
    pub fn new() -> Self {
        Self {
            inner: Mutex::new(None),
            seq: Mutex::new(0),
        }
    }

    pub fn push(&self, frame: Vec<u8>) {
        let next = {
            let mut s = self.seq.lock().unwrap();
            *s += 1;
            *s
        };
        if let Ok(mut guard) = self.inner.lock() {
            *guard = Some((next, frame));
        }
    }

    /// Return the latest frame if its sequence number is newer than `last_seq`.
    pub fn take_newer(&self, last_seq: u64) -> Option<(u64, Vec<u8>)> {
        let guard = self.inner.lock().ok()?;
        let (seq, data) = guard.as_ref()?;
        if *seq > last_seq {
            Some((*seq, data.clone()))
        } else {
            None
        }
    }

    /// Return a copy of the latest frame regardless of sequence number (for Take Photo).
    pub fn latest(&self) -> Option<Vec<u8>> {
        self.inner.lock().ok()?.as_ref().map(|(_, d)| d.clone())
    }

    pub fn clear(&self) {
        if let Ok(mut guard) = self.inner.lock() {
            *guard = None;
        }
    }
}

/// Active `ffmpeg` pipeline (either preview-only or preview + recording).
pub struct VideoSession {
    child: Mutex<Option<Child>>,
    stop_flag: Arc<AtomicBool>,
    pub recording_path: Option<PathBuf>,
    pub last_error: Arc<Mutex<Option<String>>>,
}

impl VideoSession {
    /// Start preview-only `ffmpeg` on `device`.
    pub fn start_preview(
        device: &str,
        mirror: bool,
        frames: Arc<FrameBuffer>,
    ) -> Result<Self, String> {
        let args = ffmpeg_preview_args(device, mirror);
        Self::spawn(args, frames, None)
    }

    /// Start simultaneous preview + `.mp4` recording on `device`.
    pub fn start_recording(
        device: &str,
        mirror: bool,
        output_path: PathBuf,
        frames: Arc<FrameBuffer>,
    ) -> Result<Self, String> {
        if let Some(parent) = output_path.parent() {
            std::fs::create_dir_all(parent)
                .map_err(|e| format!("could not create {}: {e}", parent.display()))?;
        }
        let args = ffmpeg_record_args(device, mirror, &output_path);
        Self::spawn(args, frames, Some(output_path))
    }

    fn spawn(
        args: Vec<String>,
        frames: Arc<FrameBuffer>,
        recording_path: Option<PathBuf>,
    ) -> Result<Self, String> {
        let mut child = Command::new("ffmpeg")
            .args(&args)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .spawn()
            .map_err(|e| format!("failed to launch ffmpeg: {e}"))?;

        let mut stdout = child
            .stdout
            .take()
            .ok_or_else(|| "ffmpeg stdout unavailable".to_string())?;
        let stderr = child.stderr.take();
        let stop_flag = Arc::new(AtomicBool::new(false));
        let stop_reader = Arc::clone(&stop_flag);
        let last_error: Arc<Mutex<Option<String>>> = Arc::new(Mutex::new(None));
        let err_slot = Arc::clone(&last_error);

        // Drain stderr in a small helper thread so ffmpeg never blocks on stderr.
        if let Some(mut se) = stderr {
            thread::spawn(move || {
                let mut msg = String::new();
                let _ = se.read_to_string(&mut msg);
                let trimmed = msg.trim();
                if !trimmed.is_empty() {
                    if let Ok(mut g) = err_slot.lock() {
                        *g = Some(trimmed.lines().last().unwrap_or(trimmed).to_string());
                    }
                }
            });
        }

        // Read fixed-size RGBA frames continuously from stdout.
        thread::spawn(move || {
            let mut buf = vec![0u8; PREVIEW_FRAME_BYTES];
            while !stop_reader.load(Ordering::Relaxed) {
                if read_exact_or_eof(&mut stdout, &mut buf) {
                    frames.push(buf.clone());
                } else {
                    break;
                }
            }
        });

        Ok(Self {
            child: Mutex::new(Some(child)),
            stop_flag,
            recording_path,
            last_error,
        })
    }

    /// Stop `ffmpeg`. When recording, sends `q\n` first so the `.mp4` moov atom
    /// finalizes cleanly before killing.
    pub fn stop(&self) {
        self.stop_flag.store(true, Ordering::Relaxed);
        let mut guard = match self.child.lock() {
            Ok(g) => g,
            Err(_) => return,
        };
        let Some(mut child) = guard.take() else {
            return;
        };
        if self.recording_path.is_some() {
            if let Some(mut stdin) = child.stdin.take() {
                let _ = stdin.write_all(b"q\n");
                let _ = stdin.flush();
            }
            // Wait up to 3 seconds for clean MP4 finalization.
            for _ in 0..60 {
                match child.try_wait() {
                    Ok(Some(_)) => return,
                    Ok(None) => thread::sleep(Duration::from_millis(50)),
                    Err(_) => break,
                }
            }
        }
        let _ = child.kill();
        let _ = child.wait();
    }
}

impl Drop for VideoSession {
    fn drop(&mut self) {
        self.stop();
    }
}

fn read_exact_or_eof(reader: &mut impl Read, buf: &mut [u8]) -> bool {
    let mut offset = 0;
    while offset < buf.len() {
        match reader.read(&mut buf[offset..]) {
            Ok(0) => return false,
            Ok(n) => offset += n,
            Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
            Err(_) => return false,
        }
    }
    true
}

/// Live microphone meter backed by `pw-record`.
pub struct MicMeterHandle {
    level: Arc<Mutex<AudioLevel>>,
    stop_flag: Arc<AtomicBool>,
    child: Arc<Mutex<Option<Child>>>,
}

impl MicMeterHandle {
    pub fn start() -> Self {
        let level = Arc::new(Mutex::new(AudioLevel::default()));
        let stop_flag = Arc::new(AtomicBool::new(false));
        let child_slot: Arc<Mutex<Option<Child>>> = Arc::new(Mutex::new(None));

        let lvl_ref = Arc::clone(&level);
        let stop_ref = Arc::clone(&stop_flag);
        let child_ref = Arc::clone(&child_slot);

        thread::spawn(move || {
            let mut child = match Command::new("pw-record")
                .args([
                    "--format=s16",
                    "--rate=16000",
                    "--channels=1",
                    "-",
                ])
                .stdout(Stdio::piped())
                .stderr(Stdio::null())
                .spawn()
            {
                Ok(c) => c,
                Err(_) => return,
            };
            let Some(mut stdout) = child.stdout.take() else {
                let _ = child.kill();
                return;
            };
            if let Ok(mut g) = child_ref.lock() {
                *g = Some(child);
            }

            // 16000 Hz * 2 bytes * 40 ms = 1280 bytes per update (25 Hz).
            let mut buf = [0u8; 1280];
            let mut meter = AudioMeter::new();
            while !stop_ref.load(Ordering::Relaxed) {
                match stdout.read(&mut buf) {
                    Ok(0) => break,
                    Ok(n) => {
                        let sample = meter.push_s16le(&buf[..n]);
                        if let Ok(mut g) = lvl_ref.lock() {
                            *g = sample;
                        }
                    }
                    Err(e) if e.kind() == std::io::ErrorKind::Interrupted => continue,
                    Err(_) => break,
                }
            }
        });

        Self {
            level,
            stop_flag,
            child: child_slot,
        }
    }

    pub fn current(&self) -> AudioLevel {
        self.level.lock().map(|g| *g).unwrap_or_default()
    }

    pub fn stop(&self) {
        self.stop_flag.store(true, Ordering::Relaxed);
        if let Ok(mut g) = self.child.lock() {
            if let Some(mut c) = g.take() {
                let _ = c.kill();
                let _ = c.wait();
            }
        }
    }
}

impl Drop for MicMeterHandle {
    fn drop(&mut self) {
        self.stop();
    }
}

/// Save a single raw RGBA preview frame to `output_path` as a PNG via `ffmpeg`.
pub fn save_photo_rgba(rgba: &[u8], output_path: &Path) -> Result<PathBuf, String> {
    if rgba.len() != PREVIEW_FRAME_BYTES {
        return Err("no camera frame available yet".into());
    }
    if let Some(parent) = output_path.parent() {
        std::fs::create_dir_all(parent)
            .map_err(|e| format!("could not create {}: {e}", parent.display()))?;
    }
    let args = ffmpeg_photo_args(PREVIEW_WIDTH, PREVIEW_HEIGHT, output_path);
    let mut child = Command::new("ffmpeg")
        .args(&args)
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("failed to launch ffmpeg: {e}"))?;

    if let Some(mut stdin) = child.stdin.take() {
        stdin
            .write_all(rgba)
            .map_err(|e| format!("failed to write photo frame: {e}"))?;
    }
    let out = child
        .wait_with_output()
        .map_err(|e| format!("ffmpeg wait failed: {e}"))?;
    if !out.status.success() {
        let err = String::from_utf8_lossy(&out.stderr);
        return Err(format!("ffmpeg photo save failed: {}", err.trim()));
    }
    Ok(output_path.to_path_buf())
}

/// Query default PipeWire audio source volume and mute state via `wpctl`.
pub fn get_mic_volume() -> Option<MicVolume> {
    let out = Command::new("wpctl")
        .args(["get-volume", "@DEFAULT_AUDIO_SOURCE@"])
        .output()
        .ok()?;
    if !out.status.success() {
        return None;
    }
    parse_wpctl_volume(&String::from_utf8_lossy(&out.stdout))
}

/// Set default PipeWire audio source volume (`0.0..=1.0`) via `wpctl`.
pub fn set_mic_volume(vol: f32) -> Result<(), String> {
    let clamped = vol.clamp(0.0, 1.0);
    let out = Command::new("wpctl")
        .args([
            "set-volume",
            "@DEFAULT_AUDIO_SOURCE@",
            &format!("{clamped:.2}"),
        ])
        .output()
        .map_err(|e| format!("wpctl failed: {e}"))?;
    if !out.status.success() {
        return Err(String::from_utf8_lossy(&out.stderr).trim().to_string());
    }
    Ok(())
}

/// Toggle default PipeWire audio source mute via `wpctl`.
pub fn toggle_mic_mute() -> Result<(), String> {
    let out = Command::new("wpctl")
        .args(["set-mute", "@DEFAULT_AUDIO_SOURCE@", "toggle"])
        .output()
        .map_err(|e| format!("wpctl failed: {e}"))?;
    if !out.status.success() {
        return Err(String::from_utf8_lossy(&out.stderr).trim().to_string());
    }
    Ok(())
}

/// Record 3 seconds of default microphone audio and play it back via `pw-play`.
pub fn run_mic_test() -> Result<(), String> {
    let tmp = std::env::temp_dir().join(format!("pengyos-camera-mictest-{}.wav", std::process::id()));
    let _ = std::fs::remove_file(&tmp);

    let mut rec = Command::new("pw-record")
        .arg(&tmp)
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()
        .map_err(|e| format!("pw-record failed: {e}"))?;

    thread::sleep(Duration::from_secs(3));
    let _ = rec.kill();
    let _ = rec.wait();

    let play = Command::new("pw-play")
        .arg(&tmp)
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .output()
        .map_err(|e| format!("pw-play failed: {e}"))?;

    let _ = std::fs::remove_file(&tmp);
    if !play.status.success() {
        return Err(format!(
            "playback failed: {}",
            String::from_utf8_lossy(&play.stderr).trim()
        ));
    }
    Ok(())
}

/// Open a directory (e.g. `~/Videos` or `~/Pictures`) in the default file manager.
pub fn open_folder(dir: &Path) {
    let _ = std::fs::create_dir_all(dir);
    let _ = Command::new("xdg-open")
        .arg(dir)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn();
}
