//! The "Camera" window (`libcosmic`).
//!
//! Shows a live mirrored webcam preview, a real-time microphone level meter
//! with clipping warning and PipeWire gain slider, a 3-second mic test, and
//! one-click Photo (`~/Pictures/`) and Video (`~/Videos/`) capture.

use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::Arc;
use std::time::{Duration, Instant};

use cosmic::iced::alignment::{Horizontal, Vertical};
use cosmic::iced::futures::channel::mpsc;
use cosmic::iced::widget::canvas::{self, Canvas, Frame, Path, Program};
use cosmic::iced::{Color, ContentFit, Length, Point, Rectangle, Size, Subscription};
use cosmic::prelude::*;
use cosmic::widget::{self, button, column, container, dropdown, icon, row, slider, text};

use crate::backend::{
    get_mic_volume, local_stamp, open_folder, probe_v4l2_formats, run_mic_test, save_photo_rgba,
    set_mic_volume, toggle_mic_mute, FrameBuffer, FrameNotify, MicMeterHandle, VideoSession,
};
use crate::{
    amplitude_to_dbfs, dbfs_to_meter, discover_cameras, format_duration, music_dir,
    pick_capture_mode, pictures_dir, preview_fit, recording_note, selftest_frame,
    timestamped_path, videos_dir, AudioLevel, CameraDevice, CaptureMode, CapturePurpose,
    MicVolume, RecordKind, RecordingEnd, APP_ID, PREVIEW_HEIGHT, PREVIEW_WIDTH,
};

/// Startup flags for the Camera window.
#[derive(Clone, Debug, Default)]
pub struct Flags {
    /// Drive the preview and mic meter with synthetic data (no hardware needed).
    pub selftest: bool,
}

#[derive(Debug, Clone)]
pub enum Message {
    Tick,
    /// The capture thread pushed a new preview frame.
    Frame,
    /// The preview area's size, in logical pixels.
    PreviewResized(Size),
    /// The window's scale factor (logical to physical pixels).
    ScaleFactor(f32),
    RefreshDevices,
    SelectCamera(usize),
    ToggleMirror,
    TakePhoto,
    PhotoSaved(Result<PathBuf, String>),
    ToggleRecord,
    /// A recording ended: the status line to show (`Err` shows as an error).
    RecordingStopped(Result<String, String>),
    MicVolumeChanged(f32),
    ToggleMute,
    MicVolumeLoaded(Option<MicVolume>),
    TestMic,
    MicTestDone(Result<(), String>),
    OpenVideos,
    OpenMusic,
    OpenPictures,
}

pub struct App {
    core: cosmic::Core,
    selftest: bool,
    selftest_step: u64,
    cameras: Vec<CameraDevice>,
    camera_labels: Vec<String>,
    selected_idx: Option<usize>,
    /// Probed V4L2 formats and sizes per device path.
    capture_modes: HashMap<String, Vec<(String, Vec<(u32, u32)>)>>,
    /// Logical size of the preview area, and the window's scale factor:
    /// together they say how big frames are drawn (see `preview_fit`).
    preview_area: Size,
    scale_factor: f32,
    mirror: bool,
    frames: Arc<FrameBuffer>,
    last_frame_seq: u64,
    current_handle: Option<widget::image::Handle>,
    video: Option<VideoSession>,
    recording_started: Option<Instant>,
    recording_path: Option<PathBuf>,
    recording_kind: RecordKind,
    mic_meter: Option<MicMeterHandle>,
    audio_level: AudioLevel,
    mic_vol: MicVolume,
    mic_testing: bool,
    status_note: Option<String>,
    error_note: Option<String>,
    tick_count: u64,
}

fn background(job: impl FnOnce(&dyn Fn(Message)) + Send + 'static) -> Task<cosmic::Action<Message>> {
    let (tx, rx) = mpsc::unbounded::<Message>();
    std::thread::spawn(move || {
        let send = |m: Message| {
            let _ = tx.unbounded_send(m);
        };
        job(&send);
    });
    cosmic::task::stream(rx)
}

fn scale_factor_task(id: cosmic::iced::window::Id) -> Task<cosmic::Action<Message>> {
    cosmic::iced::window::scale_factor(id).map(|f| cosmic::Action::App(Message::ScaleFactor(f)))
}

/// A frame callback for a [`VideoSession`] and the task that turns each call
/// into [`Message::Frame`]. The task ends when the session's reader thread
/// exits and drops the callback.
fn frame_stream() -> (FrameNotify, Task<cosmic::Action<Message>>) {
    let (tx, rx) = mpsc::unbounded::<Message>();
    let notify: FrameNotify = Box::new(move || {
        let _ = tx.unbounded_send(Message::Frame);
    });
    (notify, cosmic::task::stream(rx))
}

impl App {
    fn selected_camera(&self) -> Option<&CameraDevice> {
        self.selected_idx.and_then(|i| self.cameras.get(i))
    }

    fn scan_hardware(&mut self) -> Task<cosmic::Action<Message>> {
        let prev_path = self.selected_camera().map(|c| c.path.clone());
        self.cameras = discover_cameras();
        self.camera_labels = self.cameras.iter().map(|c| c.name.clone()).collect();

        if self.cameras.is_empty() {
            // A laptop camera switch removes the device outright, so this is
            // a plain "there is no camera". The preview's ffmpeg error about
            // the lost device says nothing the empty state doesn't.
            if prev_path.is_some() {
                self.error_note = None;
            }
            self.selected_idx = None;
            if self.recording_started.is_none() {
                self.stop_video();
            }
            return Task::none();
        }

        let new_idx = prev_path
            .as_deref()
            .and_then(|p| self.cameras.iter().position(|c| c.path == p))
            .unwrap_or(0);
        // Also restart a preview whose ffmpeg died: a switch flipped off and
        // on between two scans brings the same /dev/videoN back.
        let changed = self.selected_idx != Some(new_idx)
            || self.video.as_ref().is_none_or(VideoSession::has_exited);
        self.selected_idx = Some(new_idx);
        if changed && self.recording_started.is_none() {
            return self.start_preview();
        }
        Task::none()
    }

    /// Tell the capture thread what size to show frames at.
    fn update_shown_size(&self) {
        let physical = (
            self.preview_area.width * self.scale_factor,
            self.preview_area.height * self.scale_factor,
        );
        self.frames
            .set_shown_size(preview_fit((PREVIEW_WIDTH, PREVIEW_HEIGHT), physical));
    }

    /// The mode to open `device` in for `purpose`; its formats are probed
    /// once and then remembered. `None` leaves the choice to ffmpeg.
    fn capture_mode(&mut self, device: &str, purpose: CapturePurpose) -> Option<CaptureMode> {
        let formats = self
            .capture_modes
            .entry(device.to_string())
            .or_insert_with(|| probe_v4l2_formats(device));
        pick_capture_mode(formats, purpose)
    }

    fn stop_video(&mut self) {
        if let Some(session) = self.video.take() {
            session.stop();
        }
        self.frames.clear();
        self.current_handle = None;
        self.last_frame_seq = 0;
    }

    fn start_preview(&mut self) -> Task<cosmic::Action<Message>> {
        self.stop_video();
        if self.selftest {
            return Task::none();
        }
        let Some(path) = self.selected_camera().map(|c| c.path.clone()) else {
            return Task::none();
        };
        let mode = self.capture_mode(&path, CapturePurpose::Preview);
        let (notify, frames_task) = frame_stream();
        match VideoSession::start_preview(
            &path,
            mode.as_ref(),
            self.mirror,
            Arc::clone(&self.frames),
            notify,
        ) {
            Ok(session) => {
                self.video = Some(session);
                self.error_note = None;
                frames_task
            }
            Err(e) => {
                self.error_note = Some(e);
                Task::none()
            }
        }
    }

    fn start_recording(&mut self) -> Task<cosmic::Action<Message>> {
        if self.selftest {
            self.recording_started = Some(Instant::now());
            self.status_note = Some("Selftest recording active.".into());
            return Task::none();
        }
        let Some(cam) = self.selected_camera().cloned() else {
            return self.start_audio_recording();
        };
        let mode = self.capture_mode(&cam.path, CapturePurpose::Record);
        let kind = RecordKind::Video;
        let out_path = timestamped_path(&kind.dir(), &local_stamp(), kind.extension());
        // Stop preview first so /dev/videoN is free for the dual-output ffmpeg.
        if let Some(session) = self.video.take() {
            session.stop();
        }
        let (notify, frames_task) = frame_stream();
        match VideoSession::start_recording(
            &cam.path,
            mode.as_ref(),
            self.mirror,
            out_path.clone(),
            Arc::clone(&self.frames),
            notify,
        ) {
            Ok(session) => {
                self.video = Some(session);
                self.recording_started = Some(Instant::now());
                self.recording_path = Some(out_path);
                self.recording_kind = kind;
                self.error_note = None;
                self.status_note = None;
                frames_task
            }
            Err(e) => {
                self.error_note = Some(e);
                self.start_preview()
            }
        }
    }

    /// No camera: record the microphone alone to ~/Music.
    fn start_audio_recording(&mut self) -> Task<cosmic::Action<Message>> {
        let kind = RecordKind::Audio;
        let out_path = timestamped_path(&kind.dir(), &local_stamp(), kind.extension());
        match VideoSession::start_audio_recording(out_path.clone()) {
            Ok(session) => {
                self.video = Some(session);
                self.recording_started = Some(Instant::now());
                self.recording_path = Some(out_path);
                self.recording_kind = kind;
                self.error_note = None;
                self.status_note = None;
            }
            Err(e) => self.error_note = Some(e),
        }
        Task::none()
    }

    fn stop_recording(&mut self, end: RecordingEnd) -> Task<cosmic::Action<Message>> {
        self.recording_started = None;
        if self.selftest {
            self.status_note = Some("Selftest recording stopped.".into());
            return Task::none();
        }
        let kind = self.recording_kind;
        let saved = self.recording_path.take();
        let session = self.video.take();
        background(move |send| {
            if let Some(s) = session {
                s.stop();
            }
            // A file ffmpeg created but never wrote to is not a recording.
            let name = saved
                .as_ref()
                .filter(|p| std::fs::metadata(p).is_ok_and(|m| m.len() > 0))
                .and_then(|p| p.file_name())
                .map(|n| n.to_string_lossy().into_owned());
            let note = recording_note(kind, &end, name.as_deref());
            send(Message::RecordingStopped(match (&end, &name) {
                (RecordingEnd::Stopped | RecordingEnd::CameraLost, Some(_)) => Ok(note),
                _ => Err(note),
            }))
        })
    }

    /// The recording's ffmpeg exited without being asked to: say why.
    fn recording_ended_by_itself(&mut self) -> Task<cosmic::Action<Message>> {
        let err = self
            .video
            .as_ref()
            .and_then(|s| s.last_error.lock().ok().and_then(|mut g| g.take()));
        let camera_gone = self.recording_kind == RecordKind::Video
            && self.selected_camera().is_none_or(|cam| {
                !discover_cameras().iter().any(|c| c.path == cam.path)
            });
        let end = if camera_gone {
            RecordingEnd::CameraLost
        } else {
            RecordingEnd::Failed(err.unwrap_or_else(|| "ffmpeg exited".into()))
        };
        self.stop_recording(end)
    }
}

impl cosmic::Application for App {
    type Executor = cosmic::executor::Default;
    type Flags = Flags;
    type Message = Message;
    const APP_ID: &'static str = APP_ID;

    fn core(&self) -> &cosmic::Core {
        &self.core
    }

    fn core_mut(&mut self) -> &mut cosmic::Core {
        &mut self.core
    }

    fn nav_model(&self) -> Option<&cosmic::widget::nav_bar::Model> {
        None
    }

    fn init(core: cosmic::Core, flags: Flags) -> (Self, Task<cosmic::Action<Message>>) {
        let mut app = App {
            core,
            selftest: flags.selftest,
            selftest_step: 0,
            cameras: Vec::new(),
            camera_labels: Vec::new(),
            selected_idx: None,
            capture_modes: HashMap::new(),
            preview_area: Size::ZERO,
            scale_factor: 1.0,
            mirror: true,
            frames: Arc::new(FrameBuffer::new()),
            last_frame_seq: 0,
            current_handle: None,
            video: None,
            recording_started: None,
            recording_path: None,
            recording_kind: RecordKind::Video,
            mic_meter: None,
            audio_level: AudioLevel::default(),
            mic_vol: MicVolume::default(),
            mic_testing: false,
            status_note: None,
            error_note: None,
            tick_count: 0,
        };

        app.set_header_title("Camera".into());
        let title = match app.core.main_window_id() {
            Some(id) => Task::batch([
                app.set_window_title("Camera".into(), id),
                scale_factor_task(id),
            ]),
            None => Task::none(),
        };

        if app.selftest {
            app.cameras = vec![CameraDevice {
                path: "/dev/video-selftest".into(),
                sys: "video-selftest".into(),
                name: "Synthetic Test Camera".into(),
                number: 0,
            }];
            app.camera_labels = vec!["Synthetic Test Camera".into()];
            app.selected_idx = Some(0);
            let frame = selftest_frame(0);
            app.current_handle = Some(widget::image::Handle::from_rgba(
                PREVIEW_WIDTH,
                PREVIEW_HEIGHT,
                frame,
            ));
            return (app, title);
        }

        let preview = app.scan_hardware();
        app.mic_meter = Some(MicMeterHandle::start());
        let load_vol = background(|send| send(Message::MicVolumeLoaded(get_mic_volume())));
        (app, Task::batch([title, preview, load_vol]))
    }

    fn subscription(&self) -> Subscription<Message> {
        // The mic meter, the recording timer and the hotplug scan. Camera
        // frames do not wait for this: each one arrives as Message::Frame.
        cosmic::iced::time::every(Duration::from_millis(40)).map(|_| Message::Tick)
    }

    fn update(&mut self, message: Message) -> Task<cosmic::Action<Message>> {
        match message {
            Message::Tick => {
                self.tick_count = self.tick_count.wrapping_add(1);
                if self.selftest {
                    self.selftest_step = self.selftest_step.wrapping_add(1);
                    let frame = selftest_frame(self.selftest_step);
                    self.current_handle = Some(widget::image::Handle::from_rgba(
                        PREVIEW_WIDTH,
                        PREVIEW_HEIGHT,
                        frame,
                    ));
                    let t = (self.selftest_step as f32) * 0.15;
                    let peak = (t.sin().abs() * 0.78).clamp(0.0, 1.0);
                    self.audio_level = AudioLevel {
                        peak,
                        rms: peak * 0.7,
                        dbfs: amplitude_to_dbfs(peak),
                        level_db: amplitude_to_dbfs(peak * 0.7),
                        peak_hold: peak.max(self.audio_level.peak_hold - 0.015),
                        clipping: false,
                    };
                    return Task::none();
                }

                // A recording whose ffmpeg exited by itself: the camera went
                // away (-shortest ends the file with it) or ffmpeg failed.
                if self.recording_started.is_some()
                    && self.video.as_ref().is_some_and(VideoSession::has_exited)
                {
                    return self.recording_ended_by_itself();
                }

                // Surface any ffmpeg stderr error if the stream failed.
                if let Some(ref session) = self.video {
                    if let Ok(mut g) = session.last_error.lock() {
                        if let Some(err) = g.take() {
                            self.error_note = Some(err);
                        }
                    }
                }

                // Poll live microphone meter.
                if let Some(ref meter) = self.mic_meter {
                    self.audio_level = meter.current();
                }

                // Every ~2 seconds (50 ticks), rescan for hotplugged cameras or kill switch.
                if self.tick_count % 50 == 0 && self.recording_started.is_none() {
                    let preview = self.scan_hardware();
                    let vol = background(|send| send(Message::MicVolumeLoaded(get_mic_volume())));
                    return Task::batch([preview, vol]);
                }
                Task::none()
            }
            Message::Frame => {
                // Several wake-ups can queue behind one redraw; only a frame
                // newer than the one shown makes a new image.
                if let Some(f) = self.frames.take_newer(self.last_frame_seq) {
                    self.last_frame_seq = f.seq;
                    self.current_handle =
                        Some(widget::image::Handle::from_rgba(f.width, f.height, f.rgba));
                }
                Task::none()
            }
            Message::PreviewResized(size) => {
                self.preview_area = size;
                self.update_shown_size();
                // The window may have moved to a display with another scale.
                match self.core.main_window_id() {
                    Some(id) => scale_factor_task(id),
                    None => Task::none(),
                }
            }
            Message::ScaleFactor(f) => {
                if f.is_finite() && f > 0.0 {
                    self.scale_factor = f;
                    self.update_shown_size();
                }
                Task::none()
            }
            Message::RefreshDevices => {
                if !self.selftest && self.recording_started.is_none() {
                    // A replugged camera may offer other modes: probe again.
                    self.capture_modes.clear();
                    return self.scan_hardware();
                }
                Task::none()
            }
            Message::SelectCamera(idx) => {
                if idx < self.cameras.len() && self.recording_started.is_none() {
                    self.selected_idx = Some(idx);
                    return self.start_preview();
                }
                Task::none()
            }
            Message::ToggleMirror => {
                self.mirror = !self.mirror;
                if self.recording_started.is_none() {
                    return self.start_preview();
                }
                Task::none()
            }
            Message::TakePhoto => {
                let frame = if self.selftest {
                    Some(selftest_frame(self.selftest_step))
                } else {
                    self.frames.latest()
                };
                let Some(rgba) = frame else {
                    self.error_note = Some("No camera frame to capture yet.".into());
                    return Task::none();
                };
                let out = timestamped_path(&pictures_dir(), &local_stamp(), "png");
                self.status_note = Some("Saving photo…".into());
                background(move |send| send(Message::PhotoSaved(save_photo_rgba(&rgba, &out))))
            }
            Message::PhotoSaved(res) => {
                match res {
                    Ok(path) => {
                        self.error_note = None;
                        let name = path
                            .file_name()
                            .map(|n| n.to_string_lossy().into_owned())
                            .unwrap_or_else(|| path.display().to_string());
                        self.status_note = Some(format!("Photo saved to Pictures/{name}"));
                    }
                    Err(e) => {
                        self.status_note = None;
                        self.error_note = Some(e);
                    }
                }
                Task::none()
            }
            Message::ToggleRecord => {
                if self.recording_started.is_some() {
                    self.stop_recording(RecordingEnd::Stopped)
                } else {
                    self.start_recording()
                }
            }
            Message::RecordingStopped(res) => {
                match res {
                    Ok(note) => {
                        self.error_note = None;
                        self.status_note = Some(note);
                    }
                    Err(note) => {
                        self.status_note = None;
                        self.error_note = Some(note);
                    }
                }
                // Back to the live view if the camera is still there; the
                // next scan notices one that is gone or has come back.
                self.scan_hardware()
            }
            Message::MicVolumeChanged(pct) => {
                let vol = (pct / 100.0).clamp(0.0, 1.0);
                self.mic_vol.volume = vol;
                if !self.selftest {
                    background(move |_| {
                        let _ = set_mic_volume(vol);
                    })
                } else {
                    Task::none()
                }
            }
            Message::ToggleMute => {
                self.mic_vol.muted = !self.mic_vol.muted;
                if !self.selftest {
                    background(|send| {
                        let _ = toggle_mic_mute();
                        send(Message::MicVolumeLoaded(get_mic_volume()));
                    })
                } else {
                    Task::none()
                }
            }
            Message::MicVolumeLoaded(Some(v)) => {
                self.mic_vol = v;
                Task::none()
            }
            Message::MicVolumeLoaded(None) => Task::none(),
            Message::TestMic => {
                if self.mic_testing || self.recording_started.is_some() {
                    return Task::none();
                }
                self.mic_testing = true;
                self.status_note = Some("Recording 3-second mic test…".into());
                if self.selftest {
                    self.mic_testing = false;
                    self.status_note = Some("Selftest mic playback complete.".into());
                    return Task::none();
                }
                background(|send| send(Message::MicTestDone(run_mic_test())))
            }
            Message::MicTestDone(res) => {
                self.mic_testing = false;
                match res {
                    Ok(()) => {
                        self.error_note = None;
                        self.status_note = Some("Mic test playback finished.".into());
                    }
                    Err(e) => {
                        self.status_note = None;
                        self.error_note = Some(e);
                    }
                }
                Task::none()
            }
            Message::OpenVideos => {
                open_folder(&videos_dir());
                Task::none()
            }
            Message::OpenPictures => {
                open_folder(&pictures_dir());
                Task::none()
            }
            Message::OpenMusic => {
                open_folder(&music_dir());
                Task::none()
            }
        }
    }

    fn view(&self) -> Element<'_, Message> {
        let recording = self.recording_started.is_some();

        // Top bar: camera selector, mirror toggle, refresh
        let cam_picker: Element<'_, Message> = if self.camera_labels.is_empty() {
            text::body("No camera detected").into()
        } else {
            dropdown(
                &self.camera_labels,
                self.selected_idx,
                Message::SelectCamera,
            )
            .into()
        };

        // A switch, not a button whose label reads back its own state.
        let mirror_toggle = widget::toggler(self.mirror)
            .label("Mirror".to_string())
            .spacing(8)
            .on_toggle_maybe((!recording).then_some(|_| Message::ToggleMirror));

        let refresh_btn = button::standard("Refresh")
            .on_press_maybe((!recording).then_some(Message::RefreshDevices));

        let top_bar = row::with_capacity(5)
            .spacing(12)
            .align_y(Vertical::Center)
            .push(text::body("Camera"))
            .push(cam_picker)
            .push(widget::Space::new().width(Length::Fill))
            .push(mirror_toggle)
            .push(refresh_btn);

        // Video preview area
        let preview: Element<'_, Message> = if let Some(ref handle) = self.current_handle {
            widget::image(handle.clone())
                .width(Length::Fill)
                .height(Length::Fill)
                .content_fit(ContentFit::Contain)
                .into()
        } else {
            // A laptop camera switch disconnects the camera outright, so
            // "no camera" is all the system can know. The mic still works.
            let empty_msg = if self.cameras.is_empty() {
                "No camera found.\n\nIf your laptop has a camera switch or shutter, check that it's on.\nThe microphone works without one: Record Audio saves to Music."
            } else {
                "Starting camera preview…"
            };
            container(
                column::with_capacity(2)
                    .spacing(12)
                    .align_x(Horizontal::Center)
                    .push(icon::from_name("camera-web-symbolic").size(48))
                    .push(text::body(empty_msg)),
            )
            .width(Length::Fill)
            .height(Length::Fill)
            .align_x(Horizontal::Center)
            .align_y(Vertical::Center)
            .into()
        };

        // The preview takes whatever height the controls leave, so they stay
        // on screen at any window size; the image keeps its aspect (Contain).
        // The sensor reports that size so frames can be shrunk to fit it.
        let preview = cosmic::iced::widget::sensor(preview)
            .on_show(Message::PreviewResized)
            .on_resize(Message::PreviewResized);
        let preview_box = container(preview)
            .width(Length::Fill)
            .height(Length::Fill)
            .padding(8)
            .class(cosmic::theme::Container::Card);

        // Action row: Take Photo, Record/Stop Video, Open Videos / Pictures
        let photo_btn = button::standard("Take Photo")
            .on_press_maybe(self.current_handle.is_some().then_some(Message::TakePhoto));

        // No camera: the same button records the microphone alone.
        let record_label = if let Some(started) = self.recording_started {
            format!("Stop Recording ({})", format_duration(started.elapsed().as_secs()))
        } else if self.cameras.is_empty() {
            "Record Audio".into()
        } else {
            "Record Video".into()
        };
        let record_btn = if recording {
            button::destructive(record_label).on_press(Message::ToggleRecord)
        } else {
            button::suggested(record_label).on_press(Message::ToggleRecord)
        };

        let pictures_btn = button::text("Open Pictures").on_press(Message::OpenPictures);
        let videos_btn = button::text("Open Videos").on_press(Message::OpenVideos);
        let music_btn = button::text("Open Music").on_press(Message::OpenMusic);

        let action_bar = row::with_capacity(6)
            .spacing(10)
            .align_y(Vertical::Center)
            .push(record_btn)
            .push(photo_btn)
            .push(widget::Space::new().width(Length::Fill))
            .push(pictures_btn)
            .push(videos_btn)
            .push(music_btn);

        // Microphone meter & controls card
        let meter_canvas: Element<'_, Message> = Canvas::new(MicMeterCanvas {
            level: self.audio_level,
            muted: self.mic_vol.muted,
        })
        .width(Length::Fill)
        .height(Length::Fixed(22.0))
        .into();

        let mute_btn = button::standard(if self.mic_vol.muted { "Unmute" } else { "Mute" })
            .on_press(Message::ToggleMute);

        let test_mic_btn = button::standard(if self.mic_testing {
            "Testing Mic…"
        } else {
            "Test Mic (3s)"
        })
        .on_press_maybe((!self.mic_testing && !recording).then_some(Message::TestMic));

        let vol_pct = (self.mic_vol.volume * 100.0).clamp(0.0, 100.0);
        let vol_slider = slider(0.0..=100.0, vol_pct, Message::MicVolumeChanged)
            .width(Length::Fill);

        let mut mic_col = column::with_capacity(4)
            .spacing(8)
            .push(
                row::with_capacity(3)
                    .spacing(10)
                    .align_y(Vertical::Center)
                    .push(text::title4("Microphone"))
                    // The bar's own value, so the number and the bar agree.
                    .push(text::caption(format!(
                        "{:.0} dBFS",
                        self.audio_level.level_db
                    )))
                    .push(widget::Space::new().width(Length::Fill))
                    .push(test_mic_btn),
            )
            .push(meter_canvas)
            .push(
                row::with_capacity(4)
                    .spacing(10)
                    .align_y(Vertical::Center)
                    .push(text::body("Input:"))
                    .push(vol_slider)
                    .push(text::body(format!("{:>3}%", self.mic_vol.percent())))
                    .push(mute_btn),
            );

        if self.audio_level.clipping {
            mic_col = mic_col.push(text::caption(
                "Mic is clipping (red) — try lowering Input volume below 50%.",
            ));
        }

        let mic_card = container(mic_col)
            .width(Length::Fill)
            .padding(12)
            .class(cosmic::theme::Container::Card);

        // The status line is always there (blank when idle), so a note
        // appearing does not shrink the preview under the user's eyes.
        let status = if let Some(ref err) = self.error_note {
            format!("Error: {err}")
        } else {
            self.status_note.clone().unwrap_or_default()
        };

        let root = column::with_capacity(5)
            .spacing(12)
            .padding(16)
            .height(Length::Fill)
            .push(top_bar)
            .push(preview_box)
            .push(action_bar)
            .push(mic_card)
            .push(text::body(status));

        container(root)
            .width(Length::Fill)
            .height(Length::Fill)
            .into()
    }
}

struct MicMeterCanvas {
    level: AudioLevel,
    muted: bool,
}

impl Program<Message, cosmic::Theme> for MicMeterCanvas {
    type State = ();

    fn draw(
        &self,
        _state: &Self::State,
        renderer: &cosmic::Renderer,
        _theme: &cosmic::Theme,
        bounds: Rectangle,
        _cursor: cosmic::iced::mouse::Cursor,
    ) -> Vec<canvas::Geometry> {
        let mut frame = Frame::new(renderer, bounds.size());
        let w = bounds.width;
        let h = bounds.height;

        // Track background
        frame.fill_rectangle(
            Point::ORIGIN,
            Size::new(w, h),
            Color::from_rgba(0.15, 0.16, 0.18, 1.0),
        );

        let fill_frac = if self.muted {
            0.0
        } else {
            dbfs_to_meter(self.level.level_db)
        };
        let segments: usize = 32;
        let gap = 2.0;
        let seg_w = ((w - gap * (segments as f32 + 1.0)) / segments as f32).max(2.0);
        let lit = (fill_frac * segments as f32).round() as usize;

        for i in 0..segments {
            let x = gap + (i as f32) * (seg_w + gap);
            let frac = (i as f32 + 0.5) / segments as f32;
            let color = if i < lit {
                if frac >= 0.88 {
                    Color::from_rgb(0.92, 0.24, 0.24) // red: clipping zone
                } else if frac >= 0.70 {
                    Color::from_rgb(0.95, 0.72, 0.18) // yellow: hot
                } else {
                    Color::from_rgb(0.24, 0.78, 0.42) // green: good
                }
            } else {
                Color::from_rgba(0.26, 0.28, 0.31, 0.6)
            };
            frame.fill_rectangle(Point::new(x, 3.0), Size::new(seg_w, h - 6.0), color);
        }

        // Peak-hold marker
        if !self.muted && self.level.peak_hold > 0.01 {
            let hold_frac = dbfs_to_meter(amplitude_to_dbfs(self.level.peak_hold));
            let hx = (hold_frac * (w - 3.0)).clamp(0.0, w - 3.0);
            let line = Path::rectangle(Point::new(hx, 1.0), Size::new(2.5, h - 2.0));
            frame.fill(&line, Color::WHITE);
        }

        vec![frame.into_geometry()]
    }
}
