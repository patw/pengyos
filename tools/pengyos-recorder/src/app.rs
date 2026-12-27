//! Native COSMIC GUI for Screen Recorder (`pengyos-recorder`).

use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use cosmic::app::{Core, Task};
use cosmic::iced::alignment::{Horizontal, Vertical};
use cosmic::iced::widget::canvas::{self, Canvas, Frame, Geometry, Path as CanvasPath};
use cosmic::iced::{Color, Length, Point, Rectangle, Size, Subscription};
use cosmic::widget::{self, button, checkbox, container, divider, dropdown, image, text, toggler};
use cosmic::{Action, Application, Element, Renderer, Theme};

fn column<'a>() -> widget::Column<'a, Message, Theme, Renderer> {
    widget::column::with_capacity(6)
}

fn row<'a>() -> widget::Row<'a, Message, Theme, Renderer> {
    widget::row::with_capacity(6)
}

use crate::backend::{
    discover_audio_sources, open_screencast_portal, FrameBuffer, MicMeterRunner, PortalCapture,
    RecordingFinished, RecordingRunner, PreviewRunner,
};
use crate::{
    default_recording_path, default_videos_dir, format_bytes, format_duration, now_stamp,
    synthetic_test_card_rgba, AudioCaptureSource, AudioLevel, CountdownOption, FpsOption,
    MicDevice, MicGain, QualityOption, RecordingConfig, SystemAudioLevel, PREVIEW_HEIGHT,
    PREVIEW_WIDTH,
};

#[derive(Debug, Clone)]
pub struct Flags {
    pub selftest: bool,
}

#[derive(Debug, Clone)]
pub enum Message {
    Tick,
    SelectSource,
    SourceReady(Result<Arc<PortalCapture>, String>),
    RefreshAudio,
    ToggleSystemAudio(bool),
    SelectSystemAudio(usize),
    SetSystemLevel(SystemAudioLevel),
    ToggleMic(bool),
    SelectMic(usize),
    SetMicGain(MicGain),
    SetFps(FpsOption),
    SetQuality(QualityOption),
    SetCountdown(CountdownOption),
    ToggleCursor(bool),
    StartOrStop,
    CancelCountdown,
    RecordingStopped(RecordingFinished),
    OpenVideosDir,
    OpenInVidClip,
    CopySavedPath,
}

#[derive(Debug, Clone, PartialEq, Eq)]
enum RecorderState {
    Idle,
    PickingPortal,
    Countdown { remaining: u32, ticks_in_sec: u32 },
    Recording,
    Stopping,
}

pub struct App {
    core: Core,
    selftest: bool,
    selftest_tick: u64,
    state: RecorderState,
    cfg: RecordingConfig,

    audio_sources: Vec<AudioCaptureSource>,
    audio_source_labels: Vec<String>,
    selected_audio_idx: usize,

    mic_devices: Vec<MicDevice>,
    mic_labels: Vec<String>,
    selected_mic_idx: usize,

    portal: Option<Arc<PortalCapture>>,
    preview_frames: Arc<FrameBuffer>,
    preview_runner: Option<PreviewRunner>,
    preview_handle: Option<image::Handle>,
    preview_seq: u64,

    mic_level_shared: Arc<Mutex<AudioLevel>>,
    mic_level: AudioLevel,
    mic_meter_runner: Option<MicMeterRunner>,

    recording: Option<Arc<RecordingRunner>>,
    rec_elapsed_secs: u64,
    rec_bytes: u64,

    last_saved: Option<RecordingFinished>,
    status: String,
    error: String,
}

impl App {
    fn refresh_audio_devices(&mut self) {
        let (sources, mics) = if self.selftest {
            (
                vec![
                    AudioCaptureSource::DesktopDefault,
                    AudioCaptureSource::AppStream {
                        serial: 420,
                        app_name: "Waddle".into(),
                        media_name: "Arctic Documentary".into(),
                    },
                ],
                vec![
                    MicDevice::DefaultMic,
                    MicDevice::PulseSource {
                        name: "blue_snowball".into(),
                        label: "Blue Snowball USB".into(),
                    },
                ],
            )
        } else {
            discover_audio_sources()
        };

        let prev_sys = self.cfg.system_audio.clone();
        let prev_mic = self.cfg.mic_device.clone();

        self.audio_source_labels = sources.iter().map(|s| s.display_label()).collect();
        self.selected_audio_idx = sources.iter().position(|s| *s == prev_sys).unwrap_or(0);
        self.cfg.system_audio = sources
            .get(self.selected_audio_idx)
            .cloned()
            .unwrap_or(AudioCaptureSource::DesktopDefault);
        self.audio_sources = sources;

        self.mic_labels = mics.iter().map(|m| m.display_label()).collect();
        self.selected_mic_idx = mics.iter().position(|m| *m == prev_mic).unwrap_or(0);
        self.cfg.mic_device = mics
            .get(self.selected_mic_idx)
            .cloned()
            .unwrap_or(MicDevice::DefaultMic);
        self.mic_devices = mics;

        self.restart_mic_meter();
    }

    fn restart_mic_meter(&mut self) {
        self.mic_meter_runner = None;
        if self.selftest || !self.cfg.record_mic {
            if !self.cfg.record_mic {
                self.mic_level = AudioLevel::default();
            }
            return;
        }
        self.mic_meter_runner =
            MicMeterRunner::start(&self.cfg.mic_device, Arc::clone(&self.mic_level_shared));
    }

    fn start_preview(&mut self) {
        self.preview_runner = None;
        self.preview_frames.clear();
        self.preview_seq = 0;
        if self.selftest {
            return;
        }
        if let Some(ref portal) = self.portal {
            match PreviewRunner::start(portal, Arc::clone(&self.preview_frames)) {
                Ok(runner) => self.preview_runner = Some(runner),
                Err(e) => self.error = e,
            }
        }
    }

    fn begin_recording_now(&mut self) {
        self.error.clear();
        self.last_saved = None;
        if self.selftest {
            self.state = RecorderState::Recording;
            self.rec_elapsed_secs = 0;
            self.rec_bytes = 0;
            self.status = "Recording (self-test mode)".into();
            return;
        }
        let Some(ref portal) = self.portal else {
            self.error = "Choose a screen or window first.".into();
            self.state = RecorderState::Idle;
            return;
        };
        // Stop preview pipeline so GStreamer gives 100% of the portal stream to the encoder.
        self.preview_runner = None;

        let out_path = default_recording_path(&default_videos_dir(), &now_stamp());
        match RecordingRunner::start(portal, &self.cfg, out_path.clone()) {
            Ok(runner) => {
                self.recording = Some(Arc::new(runner));
                self.state = RecorderState::Recording;
                self.rec_elapsed_secs = 0;
                self.rec_bytes = 0;
                self.status = format!(
                    "Recording to {}",
                    out_path
                        .file_name()
                        .and_then(|n| n.to_str())
                        .unwrap_or("video.mp4")
                );
            }
            Err(e) => {
                self.error = e;
                self.state = RecorderState::Idle;
                self.start_preview();
            }
        }
    }

    fn stop_recording_async(&mut self) -> Task<Message> {
        if self.selftest {
            self.state = RecorderState::Idle;
            let fin = RecordingFinished {
                path: default_recording_path(&default_videos_dir(), &now_stamp()),
                size_bytes: 4_250_000,
                duration_secs: self.rec_elapsed_secs.max(1),
                warning: None,
            };
            self.last_saved = Some(fin);
            self.status = "Saved self-test clip".into();
            return Task::none();
        }
        let Some(rec) = self.recording.take() else {
            self.state = RecorderState::Idle;
            return Task::none();
        };
        self.state = RecorderState::Stopping;
        self.status = "Finalizing MP4…".into();
        Task::perform(
            async move {
                tokio::task::spawn_blocking(move || rec.stop())
                    .await
                    .unwrap_or_else(|_| RecordingFinished {
                        path: PathBuf::new(),
                        size_bytes: 0,
                        duration_secs: 0,
                        warning: Some("Recorder task aborted".into()),
                    })
            },
            |fin| Action::App(Message::RecordingStopped(fin)),
        )
    }

    fn open_portal_task(&mut self) -> Task<Message> {
        self.error.clear();
        self.preview_runner = None;
        self.portal = None;
        self.preview_handle = None;
        self.state = RecorderState::PickingPortal;
        self.status = "Waiting for COSMIC screen/window selection…".into();
        let show_cursor = self.cfg.show_cursor;
        Task::perform(
            async move { open_screencast_portal(show_cursor).await },
            |res| Action::App(Message::SourceReady(res)),
        )
    }

    fn audio_summary(&self) -> String {
        match (self.cfg.record_system_audio, self.cfg.record_mic) {
            (true, true) => format!(
                "{} ({}) + Mic ({})",
                self.cfg.system_audio.display_label(),
                self.cfg.system_level.label(),
                self.cfg.mic_gain.label()
            ),
            (true, false) => format!(
                "{} ({})",
                self.cfg.system_audio.display_label(),
                self.cfg.system_level.label()
            ),
            (false, true) => format!(
                "Mic only: {} ({})",
                self.cfg.mic_device.display_label(),
                self.cfg.mic_gain.label()
            ),
            (false, false) => "Video only (muted)".into(),
        }
    }
}

impl Application for App {
    type Executor = cosmic::executor::Default;
    type Flags = Flags;
    type Message = Message;

    const APP_ID: &'static str = "io.catbee.pengyos.Recorder";

    fn core(&self) -> &Core {
        &self.core
    }

    fn core_mut(&mut self) -> &mut Core {
        &mut self.core
    }

    fn init(core: Core, flags: Self::Flags) -> (Self, Task<Self::Message>) {
        let mut cfg = RecordingConfig::default();
        if flags.selftest {
            cfg.record_mic = true;
        }
        let mut app = Self {
            core,
            selftest: flags.selftest,
            selftest_tick: 0,
            state: RecorderState::Idle,
            cfg,
            audio_sources: Vec::new(),
            audio_source_labels: Vec::new(),
            selected_audio_idx: 0,
            mic_devices: Vec::new(),
            mic_labels: Vec::new(),
            selected_mic_idx: 0,
            portal: None,
            preview_frames: Arc::new(FrameBuffer::new()),
            preview_runner: None,
            preview_handle: None,
            preview_seq: 0,
            mic_level_shared: Arc::new(Mutex::new(AudioLevel::default())),
            mic_level: AudioLevel::default(),
            mic_meter_runner: None,
            recording: None,
            rec_elapsed_secs: 0,
            rec_bytes: 0,
            last_saved: None,
            status: if flags.selftest {
                "Self-test mode: Monitor (1920×1080) ready".into()
            } else {
                "Choose a screen or window to get started".into()
            },
            error: String::new(),
        };
        app.refresh_audio_devices();
        if app.selftest {
            let rgba = synthetic_test_card_rgba(PREVIEW_WIDTH, PREVIEW_HEIGHT, 0);
            app.preview_handle = Some(image::Handle::from_rgba(
                PREVIEW_WIDTH,
                PREVIEW_HEIGHT,
                rgba,
            ));
        }
        (app, Task::none())
    }

    fn header_center(&self) -> Vec<Element<'_, Self::Message>> {
        let title = if self.state == RecorderState::Recording {
            format!("Screen Recorder — ● {}", format_duration(self.rec_elapsed_secs))
        } else {
            "Screen Recorder".into()
        };
        vec![text::body(title).into()]
    }

    fn header_end(&self) -> Vec<Element<'_, Self::Message>> {
        let busy = matches!(
            self.state,
            RecorderState::Recording | RecorderState::Stopping | RecorderState::PickingPortal
        );
        let select_btn = if busy {
            button::standard("Select Source")
        } else {
            button::standard("Select Source").on_press(Message::SelectSource)
        };
        let refresh_btn = if busy {
            button::standard("Refresh Audio")
        } else {
            button::standard("Refresh Audio").on_press(Message::RefreshAudio)
        };
        let folder_btn = button::standard("Videos").on_press(Message::OpenVideosDir);
        vec![select_btn.into(), refresh_btn.into(), folder_btn.into()]
    }

    fn subscription(&self) -> Subscription<Self::Message> {
        cosmic::iced::time::every(Duration::from_millis(66)).map(|_| Message::Tick)
    }

    fn update(&mut self, message: Self::Message) -> Task<Self::Message> {
        match message {
            Message::Tick => {
                if self.selftest {
                    self.selftest_tick = self.selftest_tick.wrapping_add(1);
                    if self.state != RecorderState::Recording {
                        let rgba = synthetic_test_card_rgba(
                            PREVIEW_WIDTH,
                            PREVIEW_HEIGHT,
                            self.selftest_tick,
                        );
                        self.preview_handle = Some(image::Handle::from_rgba(
                            PREVIEW_WIDTH,
                            PREVIEW_HEIGHT,
                            rgba,
                        ));
                    } else if self.selftest_tick % 15 == 0 {
                        self.rec_elapsed_secs += 1;
                        self.rec_bytes += 420_000;
                    }
                    if self.cfg.record_mic {
                        let t = (self.selftest_tick as f32) * 0.18;
                        let rms = (0.38 + 0.24 * t.sin().abs() + 0.12 * (t * 2.3).cos().abs())
                            .clamp(0.0, 0.95);
                        self.mic_level = AudioLevel {
                            rms,
                            peak: (rms + 0.08).min(0.96),
                            dbfs: 20.0 * rms.max(1e-4).log10(),
                            clipping: false,
                            active: true,
                        };
                    }
                } else {
                    if let Some((seq, bytes)) = self.preview_frames.take_newer(self.preview_seq) {
                        self.preview_seq = seq;
                        self.preview_handle = Some(image::Handle::from_rgba(
                            PREVIEW_WIDTH,
                            PREVIEW_HEIGHT,
                            bytes,
                        ));
                    }
                    if self.cfg.record_mic {
                        if let Ok(lvl) = self.mic_level_shared.lock() {
                            self.mic_level = *lvl;
                        }
                    }
                }

                // Countdown progression (~15 ticks/sec at 66ms)
                if let RecorderState::Countdown {
                    remaining,
                    ticks_in_sec,
                } = self.state
                {
                    if ticks_in_sec + 1 >= 15 {
                        if remaining <= 1 {
                            self.begin_recording_now();
                        } else {
                            self.state = RecorderState::Countdown {
                                remaining: remaining - 1,
                                ticks_in_sec: 0,
                            };
                        }
                    } else {
                        self.state = RecorderState::Countdown {
                            remaining,
                            ticks_in_sec: ticks_in_sec + 1,
                        };
                    }
                }

                // Live recording telemetry + early exit check
                if self.state == RecorderState::Recording {
                    if let Some(ref rec) = self.recording {
                        self.rec_elapsed_secs = rec.started_at.elapsed().as_secs();
                        self.rec_bytes = rec.current_file_size();
                        if let Some(err) = rec.has_exited_unexpectedly() {
                            self.error = err;
                            return self.stop_recording_async();
                        }
                    }
                }
            }
            Message::SelectSource => {
                if self.selftest {
                    self.status = "Self-test source active: Monitor (1920×1080)".into();
                    return Task::none();
                }
                return self.open_portal_task();
            }
            Message::SourceReady(res) => {
                self.state = RecorderState::Idle;
                match res {
                    Ok(capture) => {
                        self.status = format!("Ready: {}", capture.source_label);
                        self.portal = Some(capture);
                        self.start_preview();
                    }
                    Err(e) => {
                        self.error = e;
                        self.status = "No source selected".into();
                    }
                }
            }
            Message::RefreshAudio => {
                self.refresh_audio_devices();
                self.status = format!(
                    "Found {} audio source(s) and {} mic(s)",
                    self.audio_sources.len(),
                    self.mic_devices.len()
                );
            }
            Message::ToggleSystemAudio(on) => {
                self.cfg.record_system_audio = on;
            }
            Message::SelectSystemAudio(idx) => {
                if let Some(src) = self.audio_sources.get(idx).cloned() {
                    self.selected_audio_idx = idx;
                    self.cfg.system_audio = src;
                }
            }
            Message::SetSystemLevel(lvl) => {
                self.cfg.system_level = lvl;
            }
            Message::ToggleMic(on) => {
                self.cfg.record_mic = on;
                self.restart_mic_meter();
            }
            Message::SelectMic(idx) => {
                if let Some(mic) = self.mic_devices.get(idx).cloned() {
                    self.selected_mic_idx = idx;
                    self.cfg.mic_device = mic;
                    self.restart_mic_meter();
                }
            }
            Message::SetMicGain(g) => {
                self.cfg.mic_gain = g;
            }
            Message::SetFps(fps) => {
                self.cfg.fps = fps;
            }
            Message::SetQuality(q) => {
                self.cfg.quality = q;
            }
            Message::SetCountdown(c) => {
                self.cfg.countdown = c;
            }
            Message::ToggleCursor(on) => {
                self.cfg.show_cursor = on;
            }
            Message::StartOrStop => match self.state {
                RecorderState::Recording => {
                    return self.stop_recording_async();
                }
                RecorderState::Idle => {
                    if !self.selftest && self.portal.is_none() {
                        return self.open_portal_task();
                    }
                    let secs = self.cfg.countdown.seconds();
                    if secs > 0 {
                        self.state = RecorderState::Countdown {
                            remaining: secs,
                            ticks_in_sec: 0,
                        };
                        self.status = format!("Starting in {secs}s…");
                    } else {
                        self.begin_recording_now();
                    }
                }
                _ => {}
            },
            Message::CancelCountdown => {
                self.state = RecorderState::Idle;
                self.status = "Recording cancelled".into();
            }
            Message::RecordingStopped(fin) => {
                self.state = RecorderState::Idle;
                if let Some(ref w) = fin.warning {
                    self.error = w.clone();
                }
                if fin.size_bytes > 0 && fin.path.is_file() {
                    let name = fin
                        .path
                        .file_name()
                        .and_then(|n| n.to_str())
                        .unwrap_or("recording.mp4")
                        .to_string();
                    self.status = format!(
                        "Saved {} ({}, {})",
                        name,
                        format_duration(fin.duration_secs),
                        format_bytes(fin.size_bytes)
                    );
                    self.last_saved = Some(fin);
                } else {
                    self.last_saved = None;
                    self.status = "Recording failed — no file was saved".into();
                    if self.error.is_empty() {
                        self.error = "No video frames were written to disk.".into();
                    }
                }
                self.start_preview();
            }
            Message::OpenVideosDir => {
                let dir = default_videos_dir();
                let _ = std::fs::create_dir_all(&dir);
                let _ = Command::new("xdg-open")
                    .arg(&dir)
                    .stdin(Stdio::null())
                    .stdout(Stdio::null())
                    .stderr(Stdio::null())
                    .spawn();
            }
            Message::OpenInVidClip => {
                if let Some(ref fin) = self.last_saved {
                    let _ = Command::new("pengyos-vidclip")
                        .arg(&fin.path)
                        .stdin(Stdio::null())
                        .stdout(Stdio::null())
                        .stderr(Stdio::null())
                        .spawn();
                }
            }
            Message::CopySavedPath => {
                if let Some(ref fin) = self.last_saved {
                    let p = fin.path.to_string_lossy().to_string();
                    if let Ok(mut child) = Command::new("wl-copy")
                        .stdin(Stdio::piped())
                        .stdout(Stdio::null())
                        .stderr(Stdio::null())
                        .spawn()
                    {
                        if let Some(mut stdin) = child.stdin.take() {
                            let _ = std::io::Write::write_all(&mut stdin, p.as_bytes());
                        }
                        let _ = child.wait();
                        self.status = format!("Copied path: {p}");
                    }
                }
            }
        }
        Task::none()
    }

    fn view(&self) -> Element<'_, Self::Message> {
        let locked = !matches!(self.state, RecorderState::Idle);
        let has_source = self.selftest || self.portal.is_some();

        // --- 1. Preview / Recording Viewport ---
        let stage_inner: Element<'_, Message> = match &self.state {
            RecorderState::PickingPortal => column()
                .spacing(12)
                .align_x(Horizontal::Center)
                .push(text::title3("Select a Screen or Window"))
                .push(text::body(
                    "Choose the display or application window in the COSMIC portal dialog.",
                ))
                .into(),
            RecorderState::Countdown { remaining, .. } => column()
                .spacing(14)
                .align_x(Horizontal::Center)
                .push(text::title1(format!("{remaining}")))
                .push(text::body(format!(
                    "Recording starts in {remaining}s — {}",
                    self.audio_summary()
                )))
                .push(button::standard("Cancel").on_press(Message::CancelCountdown))
                .into(),
            RecorderState::Recording | RecorderState::Stopping => {
                let rec_badge = container(
                    text::body(if self.state == RecorderState::Stopping {
                        " FINALIZING "
                    } else {
                        " ● REC "
                    })
                    .size(14),
                )
                .padding([4, 10])
                .class(cosmic::theme::Container::custom(|_| container::Style {
                    background: Some(Color::from_rgb(0.84, 0.16, 0.22).into()),
                    text_color: Some(Color::WHITE),
                    border: cosmic::iced::Border {
                        radius: 8.0.into(),
                        ..Default::default()
                    },
                    ..Default::default()
                }));

                let stop_btn: Element<'_, Message> = if self.state == RecorderState::Stopping {
                    button::destructive("Finalizing MP4…").into()
                } else {
                    button::destructive("Stop Recording")
                        .on_press(Message::StartOrStop)
                        .into()
                };

                column()
                    .spacing(12)
                    .align_x(Horizontal::Center)
                    .push(rec_badge)
                    .push(text::title1(format_duration(self.rec_elapsed_secs)))
                    .push(text::body(format!(
                        "{} · {} · {}",
                        self.portal
                            .as_ref()
                            .map(|p| p.source_label.as_str())
                            .unwrap_or("Monitor (1920×1080)"),
                        self.cfg.fps.label(),
                        format_bytes(self.rec_bytes),
                    )))
                    .push(text::caption(self.audio_summary()))
                    .push(stop_btn)
                    .into()
            }
            RecorderState::Idle => {
                if let Some(ref handle) = self.preview_handle {
                    let source_name = self
                        .portal
                        .as_ref()
                        .map(|p| p.source_label.clone())
                        .unwrap_or_else(|| "Monitor (1920×1080)".into());
                    column()
                        .spacing(8)
                        .align_x(Horizontal::Center)
                        .push(
                            image(handle.clone())
                                .width(Length::Fill)
                                .height(Length::Fixed(270.0))
                                .content_fit(cosmic::iced::ContentFit::Contain),
                        )
                        .push(
                            row()
                                .spacing(10)
                                .align_y(Vertical::Center)
                                .push(text::caption(format!("Live preview · {source_name}")))
                                .push(
                                    button::standard("Change Source")
                                        .on_press(Message::SelectSource),
                                ),
                        )
                        .into()
                } else {
                    column()
                        .spacing(12)
                        .align_x(Horizontal::Center)
                        .push(text::title3("Ready to Record Your Screen"))
                        .push(text::body(
                            "Capture a display or window with system/app audio and optional mic voiceover.",
                        ))
                        .push(
                            button::suggested("Choose Screen or Window")
                                .on_press(Message::SelectSource),
                        )
                        .into()
                }
            }
        };

        let stage_card = container(stage_inner)
            .width(Length::Fill)
            .height(Length::Fixed(326.0))
            .center_x(Length::Fill)
            .center_y(Length::Fixed(326.0))
            .padding(14)
            .class(cosmic::theme::Container::Card);

        // --- 2. Audio Mixer Card (System/App Audio + Optional Mic Voiceover) ---
        let sys_dropdown = dropdown(
            &self.audio_source_labels,
            Some(self.selected_audio_idx),
            Message::SelectSystemAudio,
        )
        .width(Length::Fill);

        let sys_vol_row = row()
            .spacing(6)
            .align_y(Vertical::Center)
            .push(text::caption("Level:"))
            .push(pill_btn(
                SystemAudioLevel::Full.label(),
                self.cfg.system_level == SystemAudioLevel::Full,
                !locked && self.cfg.record_system_audio,
                Message::SetSystemLevel(SystemAudioLevel::Full),
            ))
            .push(pill_btn(
                SystemAudioLevel::Balanced.label(),
                self.cfg.system_level == SystemAudioLevel::Balanced,
                !locked && self.cfg.record_system_audio,
                Message::SetSystemLevel(SystemAudioLevel::Balanced),
            ))
            .push(pill_btn(
                SystemAudioLevel::Quiet.label(),
                self.cfg.system_level == SystemAudioLevel::Quiet,
                !locked && self.cfg.record_system_audio,
                Message::SetSystemLevel(SystemAudioLevel::Quiet),
            ));

        let mut sys_col = column()
            .spacing(8)
            .width(Length::FillPortion(1))
            .push(text::heading("System / App Audio"))
            .push(if locked {
                toggler(self.cfg.record_system_audio)
                    .label("Record audio from screen/app".to_string())
            } else {
                toggler(self.cfg.record_system_audio)
                    .label("Record audio from screen/app".to_string())
                    .on_toggle(Message::ToggleSystemAudio)
            });
        if self.cfg.record_system_audio {
            sys_col = sys_col
                .push(sys_dropdown)
                .push(sys_vol_row)
                .push(text::caption(
                    "Pick System Audio for everything, or choose an active app stream.",
                ));
        } else {
            sys_col = sys_col.push(text::caption("Desktop and app audio muted."));
        }

        let mic_dropdown = dropdown(
            &self.mic_labels,
            Some(self.selected_mic_idx),
            Message::SelectMic,
        )
        .width(Length::Fill);

        let mic_gain_row = row()
            .spacing(6)
            .align_y(Vertical::Center)
            .push(text::caption("Gain:"))
            .push(pill_btn(
                MicGain::Normal.label(),
                self.cfg.mic_gain == MicGain::Normal,
                !locked && self.cfg.record_mic,
                Message::SetMicGain(MicGain::Normal),
            ))
            .push(pill_btn(
                MicGain::Boost.label(),
                self.cfg.mic_gain == MicGain::Boost,
                !locked && self.cfg.record_mic,
                Message::SetMicGain(MicGain::Boost),
            ))
            .push(pill_btn(
                MicGain::Loud.label(),
                self.cfg.mic_gain == MicGain::Loud,
                !locked && self.cfg.record_mic,
                Message::SetMicGain(MicGain::Loud),
            ));

        let mut mic_col = column()
            .spacing(8)
            .width(Length::FillPortion(1))
            .push(text::heading("Microphone Voiceover"))
            .push(if locked {
                toggler(self.cfg.record_mic).label("Include microphone voiceover".to_string())
            } else {
                toggler(self.cfg.record_mic)
                    .label("Include microphone voiceover".to_string())
                    .on_toggle(Message::ToggleMic)
            });
        if self.cfg.record_mic {
            let db_label = if self.mic_level.clipping {
                "CLIP!".to_string()
            } else if self.mic_level.active {
                format!("{:.0} dB", self.mic_level.dbfs)
            } else {
                "Listening…".to_string()
            };
            let meter_widget = Canvas::new(MicMeterCanvas {
                level: self.mic_level,
            })
            .width(Length::Fill)
            .height(Length::Fixed(16.0));
            mic_col = mic_col
                .push(mic_dropdown)
                .push(mic_gain_row)
                .push(
                    row()
                        .spacing(8)
                        .align_y(Vertical::Center)
                        .push(meter_widget)
                        .push(text::caption(db_label).width(Length::Fixed(62.0))),
                );
        } else {
            mic_col = mic_col.push(text::caption(
                "Enable to narrate over your screen recording simultaneously.",
            ));
        }

        let audio_card = container(
            row()
                .spacing(16)
                .push(sys_col)
                .push(divider::vertical::default())
                .push(mic_col),
        )
        .width(Length::Fill)
        .padding(14)
        .class(cosmic::theme::Container::Card);

        // --- 3. Video Options & Record Action Bar ---
        let fps_group = row()
            .spacing(4)
            .align_y(Vertical::Center)
            .push(text::caption("FPS:"))
            .push(pill_btn(
                "30",
                self.cfg.fps == FpsOption::Fps30,
                !locked,
                Message::SetFps(FpsOption::Fps30),
            ))
            .push(pill_btn(
                "60",
                self.cfg.fps == FpsOption::Fps60,
                !locked,
                Message::SetFps(FpsOption::Fps60),
            ));

        let quality_group = row()
            .spacing(4)
            .align_y(Vertical::Center)
            .push(text::caption("Quality:"))
            .push(pill_btn(
                "Standard",
                self.cfg.quality == QualityOption::Standard,
                !locked,
                Message::SetQuality(QualityOption::Standard),
            ))
            .push(pill_btn(
                "High",
                self.cfg.quality == QualityOption::High,
                !locked,
                Message::SetQuality(QualityOption::High),
            ));

        let delay_group = row()
            .spacing(4)
            .align_y(Vertical::Center)
            .push(text::caption("Delay:"))
            .push(pill_btn(
                "0s",
                self.cfg.countdown == CountdownOption::None,
                !locked,
                Message::SetCountdown(CountdownOption::None),
            ))
            .push(pill_btn(
                "3s",
                self.cfg.countdown == CountdownOption::Three,
                !locked,
                Message::SetCountdown(CountdownOption::Three),
            ))
            .push(pill_btn(
                "5s",
                self.cfg.countdown == CountdownOption::Five,
                !locked,
                Message::SetCountdown(CountdownOption::Five),
            ));

        let cursor_chk: Element<'_, Message> = if locked {
            checkbox(self.cfg.show_cursor).label("Cursor").into()
        } else {
            checkbox(self.cfg.show_cursor)
                .label("Cursor")
                .on_toggle(Message::ToggleCursor)
                .into()
        };

        let action_btn: Element<'_, Message> = match self.state {
            RecorderState::Recording => button::destructive("Stop Recording")
                .on_press(Message::StartOrStop)
                .into(),
            RecorderState::Stopping => button::destructive("Finalizing…").into(),
            RecorderState::Countdown { .. } => button::standard("Cancel")
                .on_press(Message::CancelCountdown)
                .into(),
            RecorderState::PickingPortal => button::standard("Waiting…").into(),
            RecorderState::Idle => {
                let label = if has_source {
                    "Start Recording"
                } else {
                    "Choose & Record"
                };
                button::suggested(label)
                    .on_press(Message::StartOrStop)
                    .into()
            }
        };

        let controls_bar = container(
            row()
                .spacing(12)
                .align_y(Vertical::Center)
                .push(fps_group)
                .push(quality_group)
                .push(delay_group)
                .push(cursor_chk)
                .push(widget::space::horizontal())
                .push(action_btn),
        )
        .width(Length::Fill)
        .padding([10, 14])
        .class(cosmic::theme::Container::Card);

        // --- 4. Footer / Saved Clip Banner ---
        let mut root = column()
            .spacing(12)
            .padding(14)
            .width(Length::Fill)
            .height(Length::Fill)
            .push(stage_card)
            .push(audio_card)
            .push(controls_bar);

        if let Some(ref fin) = self.last_saved {
            let fname = fin
                .path
                .file_name()
                .and_then(|n| n.to_str())
                .unwrap_or("recording.mp4");
            let saved_row = container(
                row()
                    .spacing(10)
                    .align_y(Vertical::Center)
                    .push(text::body(format!(
                        "Saved {fname} ({} · {})",
                        format_duration(fin.duration_secs),
                        format_bytes(fin.size_bytes)
                    )))
                    .push(widget::space::horizontal())
                    .push(button::suggested("Edit in VidClip").on_press(Message::OpenInVidClip))
                    .push(button::standard("Copy Path").on_press(Message::CopySavedPath))
                    .push(button::standard("Open Folder").on_press(Message::OpenVideosDir)),
            )
            .width(Length::Fill)
            .padding([8, 12])
            .class(cosmic::theme::Container::Card);
            root = root.push(saved_row);
        }

        let footer_text = if !self.error.is_empty() {
            format!("Error: {}", self.error)
        } else {
            self.status.clone()
        };
        root = root.push(text::caption(footer_text));

        root.into()
    }
}

fn pill_btn<'a>(
    label: &'a str,
    active: bool,
    enabled: bool,
    msg: Message,
) -> Element<'a, Message> {
    let b = if active {
        button::suggested(label)
    } else {
        button::standard(label)
    };
    if enabled {
        b.on_press(msg).into()
    } else {
        b.into()
    }
}

struct MicMeterCanvas {
    level: AudioLevel,
}

impl canvas::Program<Message, Theme, Renderer> for MicMeterCanvas {
    type State = ();

    fn draw(
        &self,
        _state: &Self::State,
        renderer: &Renderer,
        _theme: &Theme,
        bounds: Rectangle,
        _cursor: cosmic::iced::mouse::Cursor,
    ) -> Vec<Geometry<Renderer>> {
        let mut frame = Frame::new(renderer, bounds.size());
        let w = bounds.width;
        let h = bounds.height;

        // Track background
        frame.fill(
            &CanvasPath::rounded_rectangle(Point::ORIGIN, Size::new(w, h), 5.0.into()),
            Color::from_rgba(0.10, 0.14, 0.22, 0.9),
        );

        let fill_w = (self.level.rms.powf(0.55) * w).clamp(0.0, w);
        if fill_w > 1.0 {
            let color = if self.level.clipping || self.level.rms > 0.85 {
                Color::from_rgb(0.95, 0.26, 0.28)
            } else if self.level.rms > 0.60 {
                Color::from_rgb(0.96, 0.72, 0.20)
            } else {
                Color::from_rgb(0.20, 0.84, 0.54)
            };
            frame.fill(
                &CanvasPath::rounded_rectangle(Point::ORIGIN, Size::new(fill_w, h), 5.0.into()),
                color,
            );
        }

        // Peak hold marker
        let peak_x = (self.level.peak.powf(0.55) * w).clamp(2.0, (w - 2.0).max(2.0));
        if self.level.peak > 0.02 {
            frame.fill(
                &CanvasPath::rectangle(Point::new(peak_x - 1.5, 1.0), Size::new(3.0, h - 2.0)),
                Color::from_rgba(1.0, 1.0, 1.0, 0.88),
            );
        }

        vec![frame.into_geometry()]
    }
}
