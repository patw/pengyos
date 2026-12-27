//! Live capture backend for `pengyos-recorder` (behind feature `cosmic`).
//!
//! Coordinates:
//! - XDG Desktop Portal `ScreenCast` (`ashpd`) to pick a monitor or window and
//!   obtain a PipeWire remote FD + stream node ID
//! - `gst-launch-1.0 pipewiresrc` for live 15 fps RGBA preview and full-rate
//!   raw I420 Matroska video piping
//! - `ffmpeg` (`libx264` + `aac` + `amix`) for simultaneous desktop/app audio
//!   and optional microphone voiceover encoding into `.mp4`
//! - `pw-record` for real-time microphone RMS/peak metering and optional
//!   per-application PipeWire stream capture

use std::fs;
use std::io::{self, Read};
use std::os::fd::{AsRawFd, OwnedFd, RawFd};
use std::os::unix::process::CommandExt;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use ashpd::desktop::screencast::{CursorMode, Screencast, SourceType};
use ashpd::desktop::PersistMode;
use cosmic::iced::core::Bytes;

use crate::{
    ffmpeg_record_args, gst_preview_args, gst_record_args, parse_pactl_sources,
    parse_pw_dump_app_streams, AudioCaptureSource, AudioLevel, AudioMeter, MicDevice,
    RecordingConfig, PREVIEW_FRAME_BYTES, PREVIEW_HEIGHT, PREVIEW_WIDTH,
};

/// Active XDG ScreenCast portal capture handle. Dropping closes the portal session.
pub struct PortalCapture {
    pub node_id: u32,
    pub source_label: String,
    /// First PipeWire remote FD opened during `open_screencast_portal`, consumed by
    /// the first pipeline (`PreviewRunner`), after which `open_pipewire_fd()` asks
    /// the live portal session for a fresh PipeWire client socket for each new
    /// GStreamer pipeline. Reusing a single PipeWire socket FD across two
    /// `gst-launch-1.0` processes breaks the PipeWire protocol handshake.
    initial_fd: Mutex<Option<OwnedFd>>,
    fd_req_tx: tokio::sync::mpsc::UnboundedSender<
        std::sync::mpsc::Sender<Result<OwnedFd, String>>,
    >,
}

impl PortalCapture {
    /// Obtain a fresh PipeWire remote FD for a new `gst-launch-1.0 pipewiresrc`
    /// process. Never reuse a PipeWire socket FD across processes.
    pub fn open_pipewire_fd(&self) -> Result<OwnedFd, String> {
        if let Ok(mut guard) = self.initial_fd.lock() {
            if let Some(fd) = guard.take() {
                return Ok(fd);
            }
        }
        let (reply_tx, reply_rx) = std::sync::mpsc::channel();
        self.fd_req_tx
            .send(reply_tx)
            .map_err(|_| "ScreenCast portal session closed".to_string())?;
        reply_rx
            .recv_timeout(Duration::from_secs(5))
            .map_err(|_| "Timed out opening PipeWire remote FD from portal".to_string())?
    }
}

impl std::fmt::Debug for PortalCapture {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("PortalCapture")
            .field("node_id", &self.node_id)
            .field("source_label", &self.source_label)
            .finish()
    }
}

/// Ask COSMIC's native ScreenCast portal to pick a monitor or window.
pub async fn open_screencast_portal(show_cursor: bool) -> Result<Arc<PortalCapture>, String> {
    let proxy = Screencast::new()
        .await
        .map_err(|e| format!("ScreenCast portal unavailable: {e}"))?;
    let session = proxy
        .create_session()
        .await
        .map_err(|e| format!("Failed to create ScreenCast session: {e}"))?;

    let cursor_mode = if show_cursor {
        CursorMode::Embedded
    } else {
        CursorMode::Hidden
    };

    proxy
        .select_sources(
            &session,
            cursor_mode,
            SourceType::Monitor | SourceType::Window,
            false,
            None,
            PersistMode::DoNot,
        )
        .await
        .map_err(|e| format!("Failed to configure ScreenCast sources: {e}"))?
        .response()
        .map_err(|e| format!("ScreenCast source selection rejected: {e}"))?;

    let streams = proxy
        .start(&session, None)
        .await
        .map_err(|e| format!("ScreenCast cancelled or failed: {e}"))?
        .response()
        .map_err(|e| format!("No screen or window selected: {e}"))?;

    let stream = streams
        .streams()
        .first()
        .ok_or_else(|| "Portal returned no video stream".to_string())?;

    let node_id = stream.pipe_wire_node_id();
    let kind = match stream.source_type() {
        Some(SourceType::Monitor) => "Monitor",
        Some(SourceType::Window) => "Window",
        Some(SourceType::Virtual) => "Virtual Display",
        None => "Screen",
    };
    let source_label = match stream.size() {
        Some((w, h)) if w > 0 && h > 0 => format!("{kind} ({w}×{h})"),
        _ => format!("{kind} (node {node_id})"),
    };

    let pw_fd = proxy
        .open_pipe_wire_remote(&session)
        .await
        .map_err(|e| format!("Failed to open PipeWire remote FD: {e}"))?;

    let (fd_req_tx, mut fd_req_rx) = tokio::sync::mpsc::unbounded_channel::<
        std::sync::mpsc::Sender<Result<OwnedFd, String>>,
    >();
    tokio::spawn(async move {
        while let Some(reply_tx) = fd_req_rx.recv().await {
            let res = proxy
                .open_pipe_wire_remote(&session)
                .await
                .map_err(|e| format!("Failed to open PipeWire remote FD: {e}"));
            let _ = reply_tx.send(res);
        }
        let _ = session.close().await;
        drop(proxy);
    });

    Ok(Arc::new(PortalCapture {
        node_id,
        source_label,
        initial_fd: Mutex::new(Some(pw_fd)),
        fd_req_tx,
    }))
}

/// Discover available system audio monitors, running per-app PipeWire streams,
/// and physical microphones.
pub fn discover_audio_sources() -> (Vec<AudioCaptureSource>, Vec<MicDevice>) {
    let mut sources = vec![AudioCaptureSource::DesktopDefault];
    let mut mics = vec![MicDevice::DefaultMic];

    if let Ok(out) = Command::new("pactl")
        .args(["list", "sources"])
        .stdin(Stdio::null())
        .output()
    {
        if out.status.success() {
            let (mons, physical_mics) = parse_pactl_sources(&String::from_utf8_lossy(&out.stdout));
            sources.extend(mons);
            mics.extend(physical_mics);
        }
    }

    if let Ok(out) = Command::new("pw-dump").stdin(Stdio::null()).output() {
        if out.status.success() {
            sources.extend(parse_pw_dump_app_streams(&String::from_utf8_lossy(
                &out.stdout,
            )));
        }
    }

    (sources, mics)
}

/// Latest RGBA preview frame shared between reader thread and UI.
pub struct FrameBuffer {
    inner: Mutex<Option<(u64, Bytes)>>,
    seq: AtomicU64,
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
            seq: AtomicU64::new(0),
        }
    }

    pub fn push(&self, rgba: Vec<u8>) {
        let seq = self.seq.fetch_add(1, Ordering::Relaxed) + 1;
        if let Ok(mut guard) = self.inner.lock() {
            *guard = Some((seq, Bytes::from(rgba)));
        }
    }

    pub fn take_newer(&self, last_seq: u64) -> Option<(u64, Bytes)> {
        let guard = self.inner.lock().ok()?;
        let (seq, bytes) = guard.as_ref()?;
        if *seq <= last_seq {
            return None;
        }
        Some((*seq, bytes.clone()))
    }

    pub fn clear(&self) {
        if let Ok(mut guard) = self.inner.lock() {
            *guard = None;
        }
    }
}

fn spawn_gst_with_pw_fd(args: &[String], pw_fd: RawFd) -> io::Result<Child> {
    let mut cmd = Command::new("gst-launch-1.0");
    cmd.args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    // SAFETY: dup2/fcntl are async-signal-safe POSIX calls before exec.
    unsafe {
        cmd.pre_exec(move || {
            if pw_fd != 3 {
                if libc::dup2(pw_fd, 3) < 0 {
                    return Err(io::Error::last_os_error());
                }
            } else if libc::fcntl(3, libc::F_SETFD, 0) < 0 {
                return Err(io::Error::last_os_error());
            }
            Ok(())
        });
    }
    cmd.spawn()
}

/// Live RGBA preview runner fed by `gst-launch-1.0 pipewiresrc`.
pub struct PreviewRunner {
    stop_flag: Arc<AtomicBool>,
    child: Arc<Mutex<Option<Child>>>,
}

impl PreviewRunner {
    pub fn start(capture: &PortalCapture, frames: Arc<FrameBuffer>) -> Result<Self, String> {
        let pw_fd = capture.open_pipewire_fd()?;
        let args = gst_preview_args(3, capture.node_id, PREVIEW_WIDTH, PREVIEW_HEIGHT, 15);
        let mut child = spawn_gst_with_pw_fd(&args, pw_fd.as_raw_fd())
            .map_err(|e| format!("Failed to start GStreamer preview: {e}"))?;
        drop(pw_fd);
        let mut stdout = child
            .stdout
            .take()
            .ok_or_else(|| "GStreamer preview stdout missing".to_string())?;
        // Drain stderr so GStreamer warnings can never block the pipe.
        if let Some(mut err_pipe) = child.stderr.take() {
            thread::spawn(move || {
                let mut sink = io::sink();
                let _ = io::copy(&mut err_pipe, &mut sink);
            });
        }

        let stop_flag = Arc::new(AtomicBool::new(false));
        let stop_bg = Arc::clone(&stop_flag);
        let child_arc = Arc::new(Mutex::new(Some(child)));

        thread::spawn(move || {
            let mut buf = vec![0u8; PREVIEW_FRAME_BYTES];
            while !stop_bg.load(Ordering::Relaxed) {
                if stdout.read_exact(&mut buf).is_err() {
                    break;
                }
                frames.push(buf.clone());
            }
        });

        Ok(Self {
            stop_flag,
            child: child_arc,
        })
    }

    pub fn stop(&self) {
        self.stop_flag.store(true, Ordering::Relaxed);
        if let Ok(mut guard) = self.child.lock() {
            if let Some(mut c) = guard.take() {
                let pid = c.id() as libc::pid_t;
                unsafe {
                    libc::kill(pid, libc::SIGINT);
                }
                let deadline = Instant::now() + Duration::from_millis(250);
                while Instant::now() < deadline {
                    if let Ok(Some(_)) = c.try_wait() {
                        return;
                    }
                    thread::sleep(Duration::from_millis(20));
                }
                let _ = c.kill();
                let _ = c.wait();
            }
        }
    }
}

impl Drop for PreviewRunner {
    fn drop(&mut self) {
        self.stop();
    }
}

/// Real-time microphone level meter using `pw-record`.
pub struct MicMeterRunner {
    stop_flag: Arc<AtomicBool>,
    child: Arc<Mutex<Option<Child>>>,
}

impl MicMeterRunner {
    pub fn start(mic: &MicDevice, level_out: Arc<Mutex<AudioLevel>>) -> Option<Self> {
        let mut cmd = Command::new("pw-record");
        if let MicDevice::PulseSource { name, .. } = mic {
            cmd.args(["--target", name]);
        }
        cmd.args([
            "--rate",
            "48000",
            "--channels",
            "1",
            "--format",
            "s16",
            "-",
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::null());

        let mut child = cmd.spawn().ok()?;
        let mut stdout = child.stdout.take()?;
        let stop_flag = Arc::new(AtomicBool::new(false));
        let stop_bg = Arc::clone(&stop_flag);
        let child_arc = Arc::new(Mutex::new(Some(child)));

        thread::spawn(move || {
            let mut meter = AudioMeter::new();
            // 48000 Hz * 2 bytes * 40 ms = 3840 bytes (~25 updates/sec)
            let mut buf = vec![0u8; 3840];
            while !stop_bg.load(Ordering::Relaxed) {
                if stdout.read_exact(&mut buf).is_err() {
                    break;
                }
                let lvl = meter.feed_s16le(&buf);
                if let Ok(mut g) = level_out.lock() {
                    *g = lvl;
                }
            }
            if let Ok(mut g) = level_out.lock() {
                *g = AudioLevel::default();
            }
        });

        Some(Self {
            stop_flag,
            child: child_arc,
        })
    }

    pub fn stop(&self) {
        self.stop_flag.store(true, Ordering::Relaxed);
        if let Ok(mut guard) = self.child.lock() {
            if let Some(mut c) = guard.take() {
                let _ = c.kill();
                let _ = c.wait();
            }
        }
    }
}

impl Drop for MicMeterRunner {
    fn drop(&mut self) {
        self.stop();
    }
}

/// Completed recording summary returned by `RecordingRunner::stop()`.
#[derive(Debug, Clone)]
pub struct RecordingFinished {
    pub path: PathBuf,
    pub size_bytes: u64,
    pub duration_secs: u64,
    pub warning: Option<String>,
}

/// Active screen + audio recording pipeline (`gst-launch-1.0` -> `ffmpeg`, plus
/// optional `pw-record` FIFO for single-app audio isolation).
pub struct RecordingRunner {
    gst: Mutex<Option<Child>>,
    ffmpeg: Mutex<Option<Child>>,
    app_audio: Mutex<Option<Child>>,
    fifo_path: Option<PathBuf>,
    pub output_path: PathBuf,
    pub started_at: Instant,
    gst_stderr: Arc<Mutex<String>>,
    ffmpeg_stderr: Arc<Mutex<String>>,
}

fn create_fifo(path: &Path) -> io::Result<()> {
    let _ = fs::remove_file(path);
    let c_path = std::ffi::CString::new(path.to_string_lossy().as_bytes())
        .map_err(|_| io::Error::new(io::ErrorKind::InvalidInput, "invalid fifo path"))?;
    // SAFETY: mkfifo with valid NUL-terminated path.
    let rc = unsafe { libc::mkfifo(c_path.as_ptr(), 0o600) };
    if rc != 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(())
}

impl RecordingRunner {
    pub fn start(
        capture: &PortalCapture,
        cfg: &RecordingConfig,
        output_path: PathBuf,
    ) -> Result<Self, String> {
        if let Some(parent) = output_path.parent() {
            fs::create_dir_all(parent)
                .map_err(|e| format!("Could not create {}: {e}", parent.display()))?;
        }

        // Optional per-app audio capture via PipeWire FIFO when targeting a single app stream.
        let mut fifo_path: Option<PathBuf> = None;
        let mut app_audio_child: Option<Child> = None;
        if cfg.record_system_audio {
            if let Some(serial) = cfg.system_audio.app_stream_serial() {
                let runtime = std::env::var("XDG_RUNTIME_DIR").unwrap_or_else(|_| "/tmp".into());
                let p = PathBuf::from(runtime).join(format!(
                    "pengyos-recorder-app-{}-{}.pcm",
                    std::process::id(),
                    serial
                ));
                create_fifo(&p).map_err(|e| format!("Could not create app audio FIFO: {e}"))?;

                let fifo_out = p.clone();
                // Spawn pw-record writing raw s16le 48kHz stereo into the FIFO.
                // Opening a FIFO for write blocks until ffmpeg opens it for read, so spawn via sh.
                let child = Command::new("sh")
                    .args([
                        "-c",
                        "exec pw-record --target \"$1\" --rate 48000 --channels 2 --format s16 - > \"$2\"",
                        "sh",
                        &serial.to_string(),
                        &fifo_out.to_string_lossy(),
                    ])
                    .stdin(Stdio::null())
                    .stdout(Stdio::null())
                    .stderr(Stdio::null())
                    .spawn()
                    .map_err(|e| format!("Failed to start app audio capture: {e}"))?;
                app_audio_child = Some(child);
                fifo_path = Some(p);
            }
        }

        let pw_fd = capture.open_pipewire_fd().inspect_err(|_| {
            if let Some(mut c) = app_audio_child.take() {
                let _ = c.kill();
                let _ = c.wait();
            }
            if let Some(ref p) = fifo_path {
                let _ = fs::remove_file(p);
            }
        })?;
        let gst_args = gst_record_args(3, capture.node_id, cfg.fps.as_u32());
        let mut gst = spawn_gst_with_pw_fd(&gst_args, pw_fd.as_raw_fd()).map_err(|e| {
            if let Some(mut c) = app_audio_child.take() {
                let _ = c.kill();
                let _ = c.wait();
            }
            if let Some(ref p) = fifo_path {
                let _ = fs::remove_file(p);
            }
            format!("Failed to start GStreamer screen capture: {e}")
        })?;
        drop(pw_fd);

        let gst_stderr = Arc::new(Mutex::new(String::new()));
        if let Some(mut err_pipe) = gst.stderr.take() {
            let err_store = Arc::clone(&gst_stderr);
            thread::spawn(move || {
                let mut text = String::new();
                let _ = err_pipe.read_to_string(&mut text);
                if let Ok(mut g) = err_store.lock() {
                    *g = text;
                }
            });
        }

        let gst_stdout = gst
            .stdout
            .take()
            .ok_or_else(|| "GStreamer stdout pipe unavailable".to_string())?;

        let ff_args = ffmpeg_record_args(cfg, &output_path, fifo_path.as_deref());
        let mut ffmpeg = Command::new("ffmpeg")
            .args(&ff_args)
            .stdin(Stdio::from(gst_stdout))
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .spawn()
            .map_err(|e| {
                let _ = gst.kill();
                let _ = gst.wait();
                if let Some(mut c) = app_audio_child.take() {
                    let _ = c.kill();
                    let _ = c.wait();
                }
                if let Some(ref p) = fifo_path {
                    let _ = fs::remove_file(p);
                }
                format!("Failed to start ffmpeg encoder: {e}")
            })?;

        let ffmpeg_stderr = Arc::new(Mutex::new(String::new()));
        if let Some(mut err_pipe) = ffmpeg.stderr.take() {
            let err_store = Arc::clone(&ffmpeg_stderr);
            thread::spawn(move || {
                let mut text = String::new();
                let _ = err_pipe.read_to_string(&mut text);
                if let Ok(mut g) = err_store.lock() {
                    *g = text;
                }
            });
        }

        Ok(Self {
            gst: Mutex::new(Some(gst)),
            ffmpeg: Mutex::new(Some(ffmpeg)),
            app_audio: Mutex::new(app_audio_child),
            fifo_path,
            output_path,
            started_at: Instant::now(),
            gst_stderr,
            ffmpeg_stderr,
        })
    }

    pub fn current_file_size(&self) -> u64 {
        fs::metadata(&self.output_path)
            .map(|m| m.len())
            .unwrap_or(0)
    }

    pub fn has_exited_unexpectedly(&self) -> Option<String> {
        if let Ok(mut guard) = self.gst.lock() {
            if let Some(gst) = guard.as_mut() {
                if let Ok(Some(status)) = gst.try_wait() {
                    let err = self
                        .gst_stderr
                        .lock()
                        .map(|s| s.trim().to_string())
                        .unwrap_or_default();
                    return Some(if err.is_empty() {
                        format!("Screen capture exited early ({status})")
                    } else {
                        format!("Screen capture stopped: {}", err.lines().last().unwrap_or(&err))
                    });
                }
            }
        }
        let mut guard = self.ffmpeg.lock().ok()?;
        let ff = guard.as_mut()?;
        if let Ok(Some(status)) = ff.try_wait() {
            let err = self
                .ffmpeg_stderr
                .lock()
                .map(|s| s.trim().to_string())
                .unwrap_or_default();
            return Some(if err.is_empty() {
                format!("Encoder exited early ({status})")
            } else {
                format!("Encoder stopped: {}", err.lines().last().unwrap_or(&err))
            });
        }
        None
    }

    pub fn stop(&self) -> RecordingFinished {
        let duration_secs = self.started_at.elapsed().as_secs();

        // 1. Send SIGINT to gst-launch-1.0 (-e sends clean EOS down matroskamux and closes stdout).
        if let Ok(mut guard) = self.gst.lock() {
            if let Some(mut gst) = guard.take() {
                let pid = gst.id() as libc::pid_t;
                unsafe {
                    libc::kill(pid, libc::SIGINT);
                }
                let deadline = Instant::now() + Duration::from_secs(3);
                loop {
                    if let Ok(Some(_)) = gst.try_wait() {
                        break;
                    }
                    if Instant::now() >= deadline {
                        let _ = gst.kill();
                        let _ = gst.wait();
                        break;
                    }
                    thread::sleep(Duration::from_millis(30));
                }
            }
        }

        // 2. Stop per-app pw-record stream if active.
        if let Ok(mut guard) = self.app_audio.lock() {
            if let Some(mut c) = guard.take() {
                let _ = c.kill();
                let _ = c.wait();
            }
        }

        // 3. Wait for ffmpeg to finalize +faststart MP4 moov atom.
        let mut warning = None;
        if let Ok(mut guard) = self.ffmpeg.lock() {
            if let Some(mut ff) = guard.take() {
                let deadline = Instant::now() + Duration::from_secs(6);
                loop {
                    match ff.try_wait() {
                        Ok(Some(status)) => {
                            if !status.success() {
                                let err = self
                                    .ffmpeg_stderr
                                    .lock()
                                    .map(|s| s.trim().to_string())
                                    .unwrap_or_default();
                                if !err.is_empty() {
                                    warning = Some(err.lines().last().unwrap_or(&err).to_string());
                                }
                            }
                            break;
                        }
                        Ok(None) => {
                            if Instant::now() >= deadline {
                                let pid = ff.id() as libc::pid_t;
                                unsafe {
                                    libc::kill(pid, libc::SIGINT);
                                }
                                thread::sleep(Duration::from_millis(400));
                                let _ = ff.kill();
                                let _ = ff.wait();
                                warning = Some("Encoder timed out during finalization".into());
                                break;
                            }
                            thread::sleep(Duration::from_millis(40));
                        }
                        Err(_) => break,
                    }
                }
            }
        }

        if let Some(ref p) = self.fifo_path {
            let _ = fs::remove_file(p);
        }

        let size_bytes = self.current_file_size();
        if size_bytes == 0 && warning.is_none() {
            let gst_err = self
                .gst_stderr
                .lock()
                .map(|s| s.trim().to_string())
                .unwrap_or_default();
            let ff_err = self
                .ffmpeg_stderr
                .lock()
                .map(|s| s.trim().to_string())
                .unwrap_or_default();
            let detail = if !gst_err.is_empty() {
                gst_err.lines().last().unwrap_or(&gst_err).to_string()
            } else if !ff_err.is_empty() {
                ff_err.lines().last().unwrap_or(&ff_err).to_string()
            } else {
                "No video frames were captured from the selected screen".to_string()
            };
            warning = Some(detail);
        }
        RecordingFinished {
            path: self.output_path.clone(),
            size_bytes,
            duration_secs,
            warning,
        }
    }
}

impl Drop for RecordingRunner {
    fn drop(&mut self) {
        let _ = self.stop();
    }
}
