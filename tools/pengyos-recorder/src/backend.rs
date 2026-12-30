//! Live capture backend for `pengyos-recorder` (behind feature `cosmic`).
//!
//! Coordinates:
//! - XDG Desktop Portal `ScreenCast` (`ashpd`) to pick a monitor or window and
//!   obtain a PipeWire remote FD + stream node ID
//! - Native `libpipewire` (`pipewire-rs`) capture thread (identical to
//!   `pengyos-screen` and `pengyos-rdp-server`) receiving SHM RGBA/BGRA frames
//!   directly from `xdg-desktop-portal-cosmic` with zero GStreamer dependency
//! - `ffmpeg` (`rawvideo` -> `libx264` + `aac` + `amix`) for simultaneous
//!   desktop/app audio and optional microphone voiceover encoding into `.mp4`
//! - `pw-record` for real-time microphone RMS/peak metering and optional
//!   per-application PipeWire stream capture

use std::fs;
use std::io::{self, Read, Write};
use std::os::fd::OwnedFd;
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant};

use ashpd::desktop::screencast::{CursorMode, Screencast, SourceType};
use ashpd::desktop::PersistMode;
use cosmic::iced::core::Bytes;
use pipewire as pw;
use pw::spa;

use crate::{
    downsample_to_preview_rgba, ffmpeg_rawvideo_record_args, parse_pactl_sources,
    parse_pw_dump_app_streams, AudioCaptureSource, AudioLevel, AudioMeter, MicDevice,
    RecordingConfig, PREVIEW_HEIGHT, PREVIEW_WIDTH,
};

/// Single tightly-packed 4-bytes-per-pixel video frame captured from PipeWire.
#[derive(Clone)]
pub struct CapturedFrame {
    pub seq: u64,
    pub width: u32,
    pub height: u32,
    pub is_bgra: bool,
    pub data: Vec<u8>,
}

/// Active XDG ScreenCast portal capture handle with a single persistent
/// PipeWire video capture thread. Dropping closes the PipeWire stream and
/// portal session cleanly.
pub struct PortalCapture {
    pub node_id: u32,
    pub source_label: String,
    latest_frame: Arc<Mutex<Option<Arc<CapturedFrame>>>>,
    pw_error: Arc<Mutex<Option<String>>>,
    pw_quit: Mutex<Option<pw::channel::Sender<()>>>,
    _session_close_tx: tokio::sync::oneshot::Sender<()>,
}

impl PortalCapture {
    pub fn latest_frame(&self) -> Option<Arc<CapturedFrame>> {
        self.latest_frame.lock().ok()?.clone()
    }

    pub fn stream_error(&self) -> Option<String> {
        self.pw_error.lock().ok()?.clone()
    }
}

impl Drop for PortalCapture {
    fn drop(&mut self) {
        if let Ok(mut g) = self.pw_quit.lock() {
            if let Some(tx) = g.take() {
                let _ = tx.send(());
            }
        }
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

fn spawn_pipewire_capture(
    pw_fd: OwnedFd,
    node_id: u32,
    latest_frame: Arc<Mutex<Option<Arc<CapturedFrame>>>>,
    pw_error: Arc<Mutex<Option<String>>>,
) -> pw::channel::Sender<()> {
    let (quit_tx, quit_rx) = pw::channel::channel::<()>();
    thread::Builder::new()
        .name("recorder-pipewire".into())
        .spawn(move || {
            pw::init();
            if let Err(e) = run_pipewire_loop(pw_fd, node_id, latest_frame, quit_rx) {
                eprintln!("pengyos-recorder: pipewire capture error: {e}");
                if let Ok(mut g) = pw_error.lock() {
                    *g = Some(e);
                }
            }
        })
        .expect("spawn recorder-pipewire thread");
    quit_tx
}

fn run_pipewire_loop(
    pw_fd: OwnedFd,
    node_id: u32,
    latest_frame: Arc<Mutex<Option<Arc<CapturedFrame>>>>,
    quit: pw::channel::Receiver<()>,
) -> Result<(), String> {
    let mainloop = pw::main_loop::MainLoopRc::new(None).map_err(|e| format!("pw mainloop: {e}"))?;
    let context =
        pw::context::ContextRc::new(&mainloop, None).map_err(|e| format!("pw context: {e}"))?;
    let core = context
        .connect_fd_rc(pw_fd, None)
        .map_err(|e| format!("pw connect_fd: {e}"))?;
    let stream = pw::stream::StreamRc::new(
        core,
        "pengyos-recorder",
        pw::properties::properties! {
            *pw::keys::MEDIA_TYPE => "Video",
            *pw::keys::MEDIA_CATEGORY => "Capture",
            *pw::keys::MEDIA_ROLE => "Screen",
        },
    )
    .map_err(|e| format!("pw stream: {e}"))?;

    let seq_counter = Arc::new(AtomicU64::new(0));
    let seq_cb = Arc::clone(&seq_counter);
    let _listener = stream
        .add_local_listener_with_user_data(spa::param::video::VideoInfoRaw::default())
        .state_changed(|_, _, old, new| {
            eprintln!("pengyos-recorder: pipewire stream {old:?} -> {new:?}");
        })
        .param_changed(|_, info, id, param| {
            if let Some(param) = param {
                if id == spa::param::ParamType::Format.as_raw() && info.parse(param).is_ok() {
                    eprintln!(
                        "pengyos-recorder: pipewire format {:?} {}x{}",
                        info.format(),
                        info.size().width,
                        info.size().height
                    );
                }
            }
        })
        .process(move |stream, info| {
            let Some(mut buffer) = stream.dequeue_buffer() else {
                return;
            };
            let datas = buffer.datas_mut();
            let Some(d) = datas.first_mut() else {
                return;
            };
            let (offset, size, stride) = {
                let c = d.chunk();
                (c.offset() as usize, c.size() as usize, c.stride())
            };
            let (w, h) = (info.size().width, info.size().height);
            if size == 0 || stride <= 0 || w == 0 || h == 0 {
                return;
            }
            use spa::param::video::VideoFormat as V;
            let (is_bgra, force_opaque) = match info.format() {
                V::RGBA => (false, false),
                V::RGBx => (false, true),
                V::BGRA => (true, false),
                V::BGRx => (true, true),
                _ => return,
            };
            let Some(bytes) = d.data() else {
                return;
            };
            let stride = stride as usize;
            let row_bytes = (w as usize) * 4;
            let total_bytes = row_bytes * (h as usize);
            let mut packed = Vec::with_capacity(total_bytes);
            if stride == row_bytes && offset + total_bytes <= bytes.len() {
                packed.extend_from_slice(&bytes[offset..offset + total_bytes]);
            } else {
                for y in 0..(h as usize) {
                    let row_start = offset + y * stride;
                    let row_end = row_start + row_bytes;
                    if row_end <= bytes.len() {
                        packed.extend_from_slice(&bytes[row_start..row_end]);
                    } else {
                        packed.resize(packed.len() + row_bytes, 0);
                    }
                }
            }
            if force_opaque {
                for px in packed.chunks_exact_mut(4) {
                    px[3] = 255;
                }
            }
            let seq = seq_cb.fetch_add(1, Ordering::Relaxed) + 1;
            let frame = Arc::new(CapturedFrame {
                seq,
                width: w,
                height: h,
                is_bgra,
                data: packed,
            });
            if let Ok(mut g) = latest_frame.lock() {
                *g = Some(frame);
            }
        })
        .register()
        .map_err(|e| format!("pw listener: {e}"))?;

    use spa::param::video::VideoFormat;
    let obj = spa::pod::object!(
        spa::utils::SpaTypes::ObjectParamFormat,
        spa::param::ParamType::EnumFormat,
        spa::pod::property!(
            spa::param::format::FormatProperties::MediaType,
            Id,
            spa::param::format::MediaType::Video
        ),
        spa::pod::property!(
            spa::param::format::FormatProperties::MediaSubtype,
            Id,
            spa::param::format::MediaSubtype::Raw
        ),
        spa::pod::property!(
            spa::param::format::FormatProperties::VideoFormat,
            Choice,
            Enum,
            Id,
            // cosmic-portal offers SHM as RGBA (the modifier formats are DMA-BUF).
            VideoFormat::RGBA,
            VideoFormat::RGBA,
            VideoFormat::RGBx,
            VideoFormat::BGRA,
            VideoFormat::BGRx
        ),
        spa::pod::property!(
            spa::param::format::FormatProperties::VideoSize,
            Choice,
            Range,
            Rectangle,
            spa::utils::Rectangle {
                width: 1920,
                height: 1080
            },
            spa::utils::Rectangle {
                width: 1,
                height: 1
            },
            spa::utils::Rectangle {
                width: 8192,
                height: 8192
            }
        ),
        spa::pod::property!(
            spa::param::format::FormatProperties::VideoFramerate,
            Choice,
            Range,
            Fraction,
            spa::utils::Fraction { num: 60, denom: 1 },
            spa::utils::Fraction { num: 0, denom: 1 },
            spa::utils::Fraction { num: 240, denom: 1 }
        ),
    );
    let values: Vec<u8> = spa::pod::serialize::PodSerializer::serialize(
        std::io::Cursor::new(Vec::new()),
        &spa::pod::Value::Object(obj),
    )
    .map_err(|e| format!("pw pod serialize: {e:?}"))?
    .0
    .into_inner();
    let pod = spa::pod::Pod::from_bytes(&values).ok_or_else(|| "pw pod bytes".to_string())?;
    let mut params = [pod];
    stream
        .connect(
            spa::utils::Direction::Input,
            Some(node_id),
            pw::stream::StreamFlags::AUTOCONNECT | pw::stream::StreamFlags::MAP_BUFFERS,
            &mut params,
        )
        .map_err(|e| format!("pw stream connect: {e}"))?;

    let ml = mainloop.clone();
    let _quit = quit.attach(mainloop.loop_(), move |()| ml.quit());
    mainloop.run();
    Ok(())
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

    let latest_frame = Arc::new(Mutex::new(None));
    let pw_error = Arc::new(Mutex::new(None));
    let pw_quit = spawn_pipewire_capture(
        pw_fd,
        node_id,
        Arc::clone(&latest_frame),
        Arc::clone(&pw_error),
    );

    let (close_tx, close_rx) = tokio::sync::oneshot::channel::<()>();
    tokio::spawn(async move {
        let _ = close_rx.await;
        let _ = session.close().await;
        drop(proxy);
    });

    Ok(Arc::new(PortalCapture {
        node_id,
        source_label,
        latest_frame,
        pw_error,
        pw_quit: Mutex::new(Some(pw_quit)),
        _session_close_tx: close_tx,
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

/// Lightweight 15 fps RGBA preview downsampler reading directly from
/// `PortalCapture`'s live PipeWire frame buffer.
pub struct PreviewRunner {
    stop_flag: Arc<AtomicBool>,
}

impl PreviewRunner {
    pub fn start(capture: &Arc<PortalCapture>, frames: Arc<FrameBuffer>) -> Result<Self, String> {
        let stop_flag = Arc::new(AtomicBool::new(false));
        let stop_bg = Arc::clone(&stop_flag);
        let cap = Arc::clone(capture);

        thread::Builder::new()
            .name("recorder-preview".into())
            .spawn(move || {
                let mut last_seq = 0u64;
                while !stop_bg.load(Ordering::Relaxed) {
                    if let Some(frame) = cap.latest_frame() {
                        if frame.seq != last_seq {
                            last_seq = frame.seq;
                            let preview = downsample_to_preview_rgba(
                                &frame.data,
                                frame.width,
                                frame.height,
                                frame.is_bgra,
                                PREVIEW_WIDTH,
                                PREVIEW_HEIGHT,
                            );
                            frames.push(preview);
                        }
                    }
                    thread::sleep(Duration::from_millis(66));
                }
            })
            .map_err(|e| format!("Failed to start preview thread: {e}"))?;

        Ok(Self { stop_flag })
    }

    pub fn stop(&self) {
        self.stop_flag.store(true, Ordering::Relaxed);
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

/// Active screen + audio recording pipeline (native PipeWire frames -> `ffmpeg`,
/// plus optional `pw-record` FIFO for single-app audio isolation).
pub struct RecordingRunner {
    stop_flag: Arc<AtomicBool>,
    feeder: Mutex<Option<thread::JoinHandle<()>>>,
    ffmpeg: Mutex<Option<Child>>,
    app_audio: Mutex<Option<Child>>,
    fifo_path: Option<PathBuf>,
    pub output_path: PathBuf,
    pub started_at: Instant,
    ffmpeg_stderr: Arc<Mutex<String>>,
    frames_written: Arc<AtomicU64>,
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

/// Fit `frame` into the locked `(dst_w, dst_h)` rawvideo buffer (fast-path zero-copy
/// when dimensions match, nearest-neighbor letterbox if the user resizes a window mid-clip).
fn frame_bytes_for_encoder(
    frame: &CapturedFrame,
    dst_w: u32,
    dst_h: u32,
    dst_is_bgra: bool,
) -> Vec<u8> {
    if frame.width == dst_w && frame.height == dst_h && frame.is_bgra == dst_is_bgra {
        return frame.data.clone();
    }
    // Nearest-neighbor fit; swap R/B only if pixel layout differs from encoder's locked format.
    let swap_rb = frame.is_bgra != dst_is_bgra;
    downsample_to_preview_rgba(&frame.data, frame.width, frame.height, swap_rb, dst_w, dst_h)
}

impl RecordingRunner {
    pub fn start(
        capture: &Arc<PortalCapture>,
        cfg: &RecordingConfig,
        output_path: PathBuf,
    ) -> Result<Self, String> {
        if let Some(parent) = output_path.parent() {
            fs::create_dir_all(parent)
                .map_err(|e| format!("Could not create {}: {e}", parent.display()))?;
        }

        // Wait up to 3s for the first PipeWire frame so we know exact dimensions & pixel format.
        let wait_deadline = Instant::now() + Duration::from_secs(3);
        let first_frame = loop {
            if let Some(f) = capture.latest_frame() {
                break f;
            }
            if let Some(err) = capture.stream_error() {
                return Err(format!("Screen capture stream error: {err}"));
            }
            if Instant::now() >= wait_deadline {
                return Err("Timed out waiting for video frames from PipeWire".into());
            }
            thread::sleep(Duration::from_millis(25));
        };

        let width = first_frame.width;
        let height = first_frame.height;
        let is_bgra = first_frame.is_bgra;
        let pixel_format = if is_bgra { "bgra" } else { "rgba" };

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

        let ff_args = ffmpeg_rawvideo_record_args(
            cfg,
            width,
            height,
            pixel_format,
            &output_path,
            fifo_path.as_deref(),
        );
        let mut ffmpeg = Command::new("ffmpeg")
            .args(&ff_args)
            .stdin(Stdio::piped())
            .stdout(Stdio::null())
            .stderr(Stdio::piped())
            .spawn()
            .map_err(|e| {
                if let Some(mut c) = app_audio_child.take() {
                    let _ = c.kill();
                    let _ = c.wait();
                }
                if let Some(ref p) = fifo_path {
                    let _ = fs::remove_file(p);
                }
                format!("Failed to start ffmpeg encoder: {e}")
            })?;

        let mut ff_stdin = ffmpeg
            .stdin
            .take()
            .ok_or_else(|| "ffmpeg stdin pipe unavailable".to_string())?;

        let ffmpeg_stderr = Arc::new(Mutex::new(String::new()));
        if let Some(mut err_pipe) = ffmpeg.stderr.take() {
            let err_store = Arc::clone(&ffmpeg_stderr);
            thread::spawn(move || {
                let mut text = String::new();
                let _ = err_pipe.read_to_string(&mut text);
                if !text.trim().is_empty() {
                    eprintln!("pengyos-recorder ffmpeg: {}", text.trim());
                }
                if let Ok(mut g) = err_store.lock() {
                    *g = text;
                }
            });
        }

        let stop_flag = Arc::new(AtomicBool::new(false));
        let stop_bg = Arc::clone(&stop_flag);
        let cap = Arc::clone(capture);
        let frames_written = Arc::new(AtomicU64::new(0));
        let frames_written_bg = Arc::clone(&frames_written);
        let fps = cfg.fps.as_u32().max(1);
        let frame_interval = Duration::from_nanos(1_000_000_000 / u64::from(fps));

        let feeder = thread::Builder::new()
            .name("recorder-feeder".into())
            .spawn(move || {
                let mut last_frame = first_frame;
                let mut next_tick = Instant::now();
                while !stop_bg.load(Ordering::Relaxed) {
                    if let Some(newer) = cap.latest_frame() {
                        last_frame = newer;
                    }
                    let buf = if last_frame.width == width
                        && last_frame.height == height
                        && last_frame.is_bgra == is_bgra
                    {
                        if ff_stdin.write_all(&last_frame.data).is_err() {
                            break;
                        }
                    } else {
                        let fitted = frame_bytes_for_encoder(&last_frame, width, height, is_bgra);
                        if ff_stdin.write_all(&fitted).is_err() {
                            break;
                        }
                    };
                    let _ = buf;
                    frames_written_bg.fetch_add(1, Ordering::Relaxed);

                    next_tick += frame_interval;
                    let now = Instant::now();
                    if next_tick > now {
                        thread::sleep(next_tick - now);
                    } else if now.duration_since(next_tick) > Duration::from_millis(250) {
                        // Resync if encoder stalled briefly.
                        next_tick = now;
                    }
                }
                let _ = ff_stdin.flush();
                // Dropping ff_stdin closes pipe:0 cleanly so ffmpeg finalizes +faststart MP4.
            })
            .map_err(|e| format!("Failed to start video feeder thread: {e}"))?;

        Ok(Self {
            stop_flag,
            feeder: Mutex::new(Some(feeder)),
            ffmpeg: Mutex::new(Some(ffmpeg)),
            app_audio: Mutex::new(app_audio_child),
            fifo_path,
            output_path,
            started_at: Instant::now(),
            ffmpeg_stderr,
            frames_written,
        })
    }

    pub fn current_file_size(&self) -> u64 {
        fs::metadata(&self.output_path)
            .map(|m| m.len())
            .unwrap_or(0)
    }

    pub fn has_exited_unexpectedly(&self) -> Option<String> {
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

        // 1. Stop feeding raw video frames and close ffmpeg's stdin for clean EOF.
        self.stop_flag.store(true, Ordering::Relaxed);
        if let Ok(mut guard) = self.feeder.lock() {
            if let Some(handle) = guard.take() {
                let _ = handle.join();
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
                let deadline = Instant::now() + Duration::from_secs(8);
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
            let ff_err = self
                .ffmpeg_stderr
                .lock()
                .map(|s| s.trim().to_string())
                .unwrap_or_default();
            let detail = if !ff_err.is_empty() {
                ff_err.lines().last().unwrap_or(&ff_err).to_string()
            } else if self.frames_written.load(Ordering::Relaxed) == 0 {
                "No video frames were captured from the selected screen".to_string()
            } else {
                "Encoder produced an empty file".to_string()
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
