//! The libcosmic window (port of MainWindow).
//!
//! Built on the same pinned libcosmic rev as the PengyOS default apps. Layout
//! mirrors the Qt original: header (Open · file · Export), video area,
//! timeline scrubber with IN/OUT markers, transport row. Playback/decode run
//! on worker threads (see [`crate::player`]); the UI polls them through a
//! frames/time tick subscription and a message inbox.

use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use cosmic::iced::widget::{canvas, column, container, row, text};
use cosmic::iced::{
    alignment, event, keyboard, mouse, Alignment, ContentFit, Event, Length, Limits, Point,
    Rectangle, Size, Subscription,
};
use cosmic::iced::widget::Action as CanvasAction;
use cosmic::widget::{button, checkbox, image, slider};
use cosmic::{dialog::file_chooser, prelude::*, task};

use crate::decode::{self, Frame};
use crate::export::{
    self, accels_for, audio_codecs_for_container, containers, default_output_path,
    filter_supported, video_codecs_for_container, Accel, AudioCodec, Container, ExportSettings,
    VideoCodec,
};
use crate::player::Player;
use crate::probe::{self, MediaInfo};
use crate::timeline::{self, Grab, TimelineModel};

pub const APP_ID: &str = "io.catbee.pengyos.VidClip";

/// Playback speed options (spec §2: 0.25x–2x).
const SPEEDS: [f32; 6] = [0.25, 0.5, 1.0, 1.25, 1.5, 2.0];

/// Resolution scale choices (mirrors the Qt dialog's combo).
const SCALES: [(f64, &str); 4] = [(1.0, "Original"), (0.75, "75%"), (0.5, "50%"), (0.25, "25%")];

/// Opens the app. `args` may contain one file path (opened at startup if it
/// exists, like the Qt original).
pub fn run(args: &[String]) -> Result<(), String> {
    let open_path = args
        .iter()
        .find(|a| !a.starts_with('-'))
        .cloned()
        .filter(|p| std::path::Path::new(p).is_file());

    let settings = cosmic::app::Settings::default()
        .size(Size::new(1100.0, 760.0))
        .size_limits(Limits::NONE.min_width(720.0).min_height(480.0));

    cosmic::app::run::<App>(settings, Flags { open_path }).map_err(|e| e.to_string())
}

pub struct Flags {
    open_path: Option<String>,
}

/// Export-dialog form state (port of ExportDialog's widget state).
#[derive(Clone, Debug)]
pub struct ExportForm {
    pub container: Container,
    pub video_codec: VideoCodec,
    pub audio_codec: AudioCodec,
    pub crf: u32,
    pub scale_idx: usize,
    pub bitrate: u32,
    pub normalize: bool,
    pub volume_db: f32,
    pub stream_copy: bool,
    /// CPU, or a GPU path that passed the hardware probe for this codec.
    pub accel: Accel,
    pub output_path: Option<PathBuf>,
}

impl Default for ExportForm {
    fn default() -> Self {
        Self {
            container: Container::Mp4,
            video_codec: VideoCodec::H264,
            audio_codec: AudioCodec::Aac,
            crf: 23,
            scale_idx: 0,
            bitrate: 192,
            normalize: true,
            volume_db: 0.0,
            stream_copy: false,
            accel: Accel::Software,
            output_path: None,
        }
    }
}

#[derive(Clone, Debug)]
pub enum FormChange {
    Container(Container),
    Video(VideoCodec),
    Audio(AudioCodec),
    Crf(u32),
    ScaleIdx(usize),
    Bitrate(u32),
    Normalize(bool),
    VolumeDb(f32),
    StreamCopy(bool),
    Accel(Accel),
}

#[derive(Clone, Debug)]
pub enum Message {
    /// Header Open button / Ctrl+O.
    OpenFile,
    /// The file chooser returned a path.
    OpenPath(PathBuf),
    /// Probe finished.
    Probed(Result<MediaInfo, String>),
    /// Encoder probe finished.
    EncodersProbed(Vec<String>),
    /// GPU encoder probe finished: the hardware encoders that encoded a frame.
    HwProbed(Vec<String>),
    /// Poll tick (frames/time subscription while busy).
    Tick,
    PlayPause,
    /// Scrub / seek to ms.
    Seek(i64),
    Nudge(i64),
    /// IN at the playhead (`I` key / button).
    MarkerIn,
    /// OUT at the playhead (`O` key / button).
    MarkerOut,
    /// IN dragged to an explicit ms (timeline handle).
    SetInMarker(i64),
    /// OUT dragged to an explicit ms (timeline handle).
    SetOutMarker(i64),
    ClearMarkers,
    /// Cut IN..OUT out of the clip, then reset IN/OUT to the whole video.
    Trim,
    /// Put back the last trimmed section (Ctrl+Z).
    UndoTrim,
    RateStep(i32),
    VolumeChanged(f32),
    /// A scrub-preview frame decoded.
    Previewed(Result<Frame, String>),
    ExportToggled,
    Form(FormChange),
    ChooseOutput,
    OutputChosen(Option<PathBuf>),
    StartExport,
    CancelExport,
    Exported(Result<export::ExportResult, String>),
    Status(String),
    Noop,
}

pub struct App {
    core: cosmic::Core,
    player: Player,
    timeline: TimelineModel,
    info: Option<MediaInfo>,
    info_line: String,
    frame: Option<image::Handle>,
    last_seq: u64,
    probing: bool,
    decode_inflight: bool,
    decode_target: i64,
    decode_last: i64,
    status: String,
    volume: f32,
    speed_idx: usize,
    /// Trimmed-out sections, source ms, sorted and merged (export::add_cut).
    cuts: Vec<(i64, i64)>,
    /// `cuts` before each Trim, for Undo.
    cut_history: Vec<Vec<(i64, i64)>>,
    // Export
    export_open: bool,
    exporting: bool,
    export_progress: f64,
    form: ExportForm,
    available_encoders: Vec<String>,
    /// Hardware encoders that passed a one-frame test encode.
    working_hw: Vec<String>,
    /// The GPU probe is still running.
    hw_probing: bool,
    // Worker plumbing
    inbox: Arc<Mutex<Vec<Message>>>,
    cancel: Arc<AtomicBool>,
    progress: Arc<Mutex<f64>>,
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

    fn init(core: cosmic::Core, flags: Flags) -> (Self, Task<cosmic::Action<Message>>) {
        let mut app = App {
            core,
            player: Player::new(),
            timeline: TimelineModel::new(),
            info: None,
            info_line: "No video loaded".into(),
            frame: None,
            last_seq: 0,
            probing: false,
            decode_inflight: false,
            decode_target: 0,
            decode_last: -1,
            status: String::new(),
            volume: 1.0,
            speed_idx: 2, // 1.0x
            cuts: Vec::new(),
            cut_history: Vec::new(),
            export_open: false,
            exporting: false,
            export_progress: 0.0,
            form: ExportForm::default(),
            available_encoders: Vec::new(),
            working_hw: Vec::new(),
            hw_probing: false,
            inbox: Arc::new(Mutex::new(Vec::new())),
            cancel: Arc::new(AtomicBool::new(false)),
            progress: Arc::new(Mutex::new(0.0)),
        };
        app.set_header_title("VidClip".into());
        let title = match app.core.main_window_id() {
            Some(id) => app.set_window_title("VidClip".into(), id),
            None => Task::none(),
        };

        // Probe the installed FFmpeg's encoders in the background (spec §7),
        // then test-encode a frame on each listed GPU encoder (spec §7a).
        let inbox = Arc::clone(&app.inbox);
        app.hw_probing = true;
        std::thread::spawn(move || {
            let encs = export::probe_encoders();
            if let Ok(mut q) = inbox.lock() {
                q.push(Message::EncodersProbed(encs.clone()));
            }
            let hw = export::probe_hw_encoders(&encs);
            if let Ok(mut q) = inbox.lock() {
                q.push(Message::HwProbed(hw));
            }
        });

        // Optional startup file (spec §1: bad arg → empty state).
        if let Some(path) = flags.open_path {
            app.probing = true;
            app.spawn_probe(PathBuf::from(path));
        }

        (app, title)
    }

    fn update(&mut self, message: Message) -> Task<cosmic::Action<Message>> {
        match message {
            Message::OpenFile => {
                return task::future(async move {
                    // Under xdg-portal this FileFilter is ashpd's: one .glob()
                    // call per pattern — a ";"-joined string is passed to the
                    // portal as a single literal glob and silently hides
                    // everything (measured 2026-12-10: Downloads showed no
                    // files at all).
                    let filter = file_chooser::FileFilter::new("Videos")
                        .glob("*.mp4")
                        .glob("*.m4v")
                        .glob("*.mkv")
                        .glob("*.mov")
                        .glob("*.webm")
                        .glob("*.avi")
                        .glob("*.ts");
                    let dialog = file_chooser::open::Dialog::new()
                        .title("Open video".to_string())
                        .filter(filter);
                    match dialog.open_file().await {
                        Ok(response) => match response.url().to_file_path() {
                            Ok(path) => Message::OpenPath(path),
                            Err(()) => Message::Status("Could not read the chosen path".into()),
                        },
                        Err(file_chooser::Error::Cancelled) => Message::Noop,
                        Err(e) => Message::Status(format!("Open dialog failed: {e}")),
                    }
                });
            }
            Message::ChooseOutput => {
                let name = format!("clip.{}", self.form.container.extension());
                return task::future(async move {
                    let dialog = file_chooser::save::Dialog::new()
                        .title("Save clip as".to_string())
                        .file_name(name);
                    match dialog.save_file().await {
                        Ok(response) => {
                            // The save response carries an Option<Url>.
                            let path = response.url().and_then(|u| u.to_file_path().ok());
                            Message::OutputChosen(path)
                        }
                        Err(file_chooser::Error::Cancelled) => Message::Noop,
                        Err(_) => Message::Noop,
                    }
                });
            }
            other => {
                self.handle(other);
                Task::none()
            }
        }
    }

    fn subscription(&self) -> Subscription<Message> {
        let mut subs: Vec<Subscription<Message>> = Vec::new();

        // Poll while anything is in flight: playback, probe, decode, export.
        let busy = self.player.playing() || self.probing || self.decode_inflight || self.exporting;
        if busy {
            subs.push(cosmic::iced::window::frames().map(|_| Message::Tick));
            subs.push(
                cosmic::iced::time::every(Duration::from_millis(120)).map(|_| Message::Tick),
            );
        }

        // Keyboard shortcuts (spec §2/§4).
        subs.push(event::listen_with(|ev, status, _window| {
            if status != event::Status::Ignored {
                return None;
            }
            match ev {
                Event::Keyboard(keyboard::Event::KeyPressed {
                    key,
                    modifiers,
                    repeat,
                    ..
                }) => {
                    if repeat {
                        return None;
                    }
                    match key {
                        keyboard::Key::Named(keyboard::key::Named::Delete)
                        | keyboard::Key::Named(keyboard::key::Named::Backspace) => {
                            Some(Message::ClearMarkers)
                        }
                        keyboard::Key::Named(keyboard::key::Named::ArrowLeft) => {
                            Some(Message::Nudge(if modifiers.shift() { -5000 } else { -1000 }))
                        }
                        keyboard::Key::Named(keyboard::key::Named::ArrowRight) => {
                            Some(Message::Nudge(if modifiers.shift() { 5000 } else { 1000 }))
                        }
                        keyboard::Key::Character(c) => {
                            let c = c.to_ascii_lowercase();
                            match c.as_str() {
                                // Space arrives as a character key in this iced rev.
                                " " => Some(Message::PlayPause),
                                "o" if modifiers.control() => Some(Message::OpenFile),
                                "z" if modifiers.control() => Some(Message::UndoTrim),
                                "i" => Some(Message::MarkerIn),
                                "o" => Some(Message::MarkerOut),
                                "j" => Some(Message::RateStep(-1)),
                                "k" => Some(Message::RateStep(0)),
                                "l" => Some(Message::RateStep(1)),
                                _ => None,
                            }
                        }
                        _ => None,
                    }
                }
                _ => None,
            }
        }));

        Subscription::batch(subs)
    }

    fn header_start(&self) -> Vec<Element<'_, Message>> {
        vec![button::standard("Open").on_press(Message::OpenFile).into()]
    }

    fn header_end(&self) -> Vec<Element<'_, Message>> {
        vec![button::suggested("Export Clip")
            .on_press_maybe((self.info.is_some() && !self.exporting).then_some(Message::ExportToggled))
            .into()]
    }

    fn view(&self) -> Element<'_, Message> {
        let video: Element<'_, Message> = if let Some(handle) = &self.frame {
            image::Image::new(handle.clone())
                .content_fit(ContentFit::Contain)
                .width(Length::Fill)
                .height(Length::Fill)
                .into()
        } else {
            container(
                text(if self.info.is_some() {
                    "Loading…"
                } else {
                    "Open a video to start — Ctrl+O or the Open button"
                })
                .size(16),
            )
            .width(Length::Fill)
            .height(Length::Fill)
            .center_x(Length::Fill)
            .center_y(Length::Fill)
            .into()
        };

        let info_line = text(if self.info.is_some() {
            self.info_line.clone()
        } else {
            String::new()
        })
        .size(13);

        let prog = TimelineProg {
            cuts: self.cuts.clone(),
            duration_ms: self.timeline.duration_ms,
            in_ms: self.timeline.markers.in_ms,
            out_ms: self.timeline.markers.out_ms,
            playhead_ms: self.timeline.playhead_ms,
        };
        let timeline_el =
            canvas::Canvas::new(prog).width(Length::Fill).height(timeline::DEFAULT_HEIGHT);

        let transport = self.transport_row();

        let status_line = text(self.status.clone()).size(12);

        column(vec![video, info_line.into(), timeline_el.into(), transport, status_line.into()])
            .spacing(6)
            .padding(8)
            .into()
    }

    fn dialog(&self) -> Option<Element<'_, Message>> {
        if !self.export_open {
            return None;
        }
        // The modal popover libcosmic wraps `dialog()` in draws NO backdrop,
        // and the default themed container style uses
        // `cosmic.background(theme.transparent)` — when the COSMIC
        // blur/transparency appearance setting is on, that color is
        // semi-transparent and the dialog blends into whatever is behind it
        // (over the video: unreadable; reported 2026-12-10). Force the
        // OPAQUE background here: a dialog over video must be readable
        // regardless of the shell's transparency setting.
        Some(
            cosmic::iced::widget::container(self.export_dialog_column())
                .padding(16)
                .max_width(900.0)
                .center_x(Length::Fill)
                .center_y(Length::Fill)
                .style(|theme: &cosmic::Theme| {
                    let cosmic = theme.cosmic();
                    let bg = cosmic.background(false); // false = ignore the transparency setting
                    cosmic::iced::widget::container::Style {
                        background: Some(cosmic::iced::Background::Color(bg.base.into())),
                        text_color: Some(bg.on.into()),
                        icon_color: Some(bg.on.into()),
                        border: cosmic::iced::Border {
                            radius: cosmic.corner_radii.radius_s.into(),
                            ..Default::default()
                        },
                        shadow: cosmic::iced::Shadow::default(),
                        snap: true,
                    }
                })
                .into(),
        )
    }
}

impl App {
    // --- Worker plumbing ---------------------------------------------------

    fn spawn_probe(&mut self, path: PathBuf) {
        let inbox = Arc::clone(&self.inbox);
        std::thread::spawn(move || {
            let info = probe::probe(&path.to_string_lossy());
            if let Ok(mut q) = inbox.lock() {
                q.push(Message::Probed(if info.valid {
                    Ok(info)
                } else {
                    Err(info.error)
                }));
            }
        });
    }

    fn spawn_preview_decode(&mut self, ms: i64) {
        if self.decode_inflight {
            // Single in-flight decoder: the newest target wins (port of
            // ScrubController's pending-target behaviour).
            self.decode_target = ms;
            return;
        }
        let Some(info) = self.info.clone() else {
            return;
        };
        self.decode_inflight = true;
        self.decode_target = ms;
        self.decode_last = ms;
        let inbox = Arc::clone(&self.inbox);
        let width = self.preview_width();
        std::thread::spawn(move || {
            let r = decode::decode_frame(&info.file_path, ms, &info, width);
            if let Ok(mut q) = inbox.lock() {
                q.push(Message::Previewed(r));
            }
        });
    }

    fn preview_width(&self) -> u32 {
        self.info
            .as_ref()
            .map(|i| i.width.min(1280).max(1))
            .unwrap_or(1280)
    }

    fn dispatch_inbox(&mut self) {
        let msgs: Vec<Message> = {
            let mut q = self.inbox.lock().unwrap_or_else(|e| e.into_inner());
            std::mem::take(&mut *q)
        };
        for m in msgs {
            self.handle(m);
        }
    }

    // --- Message handling ----------------------------------------------------

    fn handle(&mut self, msg: Message) {
        match msg {
            Message::OpenPath(path) => {
                self.probing = true;
                self.status = format!("Probing {}…", path.display());
                self.spawn_probe(path);
            }
            Message::Probed(Ok(info)) => {
                self.probing = false;
                let dur = info.duration_ms();
                let fps = info.fps;
                self.player.load(info.clone());
                self.player.set_volume(self.volume);
                self.player.set_rate(SPEEDS[self.speed_idx]);
                self.timeline = TimelineModel::new();
                self.timeline.set_duration(dur);
                self.cuts.clear();
                self.cut_history.clear();
                self.timeline.set_frame_rate(fps);
                self.info_line = probe::format_info(&info);
                self.info = Some(info);
                self.frame = None;
                self.last_seq = 0;
                self.status.clear();
                // Show the first frame immediately.
                self.spawn_preview_decode(0);
            }
            Message::Probed(Err(e)) => {
                self.probing = false;
                self.status = format!("Probe failed: {e}");
            }
            Message::EncodersProbed(encs) => {
                self.available_encoders = encs;
            }
            Message::HwProbed(hw) => {
                self.working_hw = hw;
                self.hw_probing = false;
            }
            Message::Tick => {
                self.dispatch_inbox();
                // Pull the latest playback frame + position.
                let st = self.player.state();
                if st.frame_seq != self.last_seq {
                    self.last_seq = st.frame_seq;
                    if let Some(f) = &st.frame {
                        self.frame = Some(image::Handle::from_rgba(
                            f.width,
                            f.height,
                            f.rgba.clone(),
                        ));
                    }
                }
                // Playback skips trimmed sections, so what plays is what the
                // export will hold (acted on once `st` is released below).
                let mut skip_to = None;
                if st.playing {
                    let pos = st.position_ms;
                    match export::cut_at(&self.cuts, pos) {
                        Some((_, end)) => skip_to = Some(end),
                        None => self.timeline.set_playhead(pos),
                    }
                }
                if !st.status.is_empty() && st.status != self.status {
                    self.status = st.status.clone();
                }
                if let Ok(p) = self.progress.lock() {
                    self.export_progress = *p;
                }
                drop(st);
                if let Some(end) = skip_to {
                    let dur = self.timeline.duration_ms;
                    if end >= dur {
                        // A trim runs to the end: stop there.
                        self.player.play_pause();
                        self.timeline.set_playhead(dur);
                    } else {
                        self.player.seek(end);
                        self.timeline.set_playhead(end);
                    }
                }
            }
            Message::PlayPause => {
                self.player.play_pause();
                if !self.player.playing() {
                    // Keep the picture in sync with the paused position.
                    let pos = self.player.position();
                    self.timeline.set_playhead(pos);
                    self.spawn_preview_decode(pos);
                }
            }
            Message::Seek(ms) => {
                self.timeline.set_playhead(ms);
                self.player.seek(ms);
                if !self.player.playing() {
                    self.spawn_preview_decode(ms);
                }
            }
            Message::Nudge(delta) => {
                let target = self.timeline.playhead_ms + delta;
                self.handle(Message::Seek(target));
            }
            Message::MarkerIn => {
                let ph = self.timeline.playhead_ms;
                self.timeline.set_in_point(ph);
            }
            Message::MarkerOut => {
                let ph = self.timeline.playhead_ms;
                self.timeline.set_out_point(ph);
            }
            Message::SetInMarker(ms) => {
                self.timeline.set_in_point(ms);
            }
            Message::SetOutMarker(ms) => {
                self.timeline.set_out_point(ms);
            }
            Message::ClearMarkers => {
                self.timeline.clear_markers();
            }
            Message::Trim => {
                let m = self.timeline.markers;
                let dur = self.timeline.duration_ms;
                if dur <= 0 {
                    return;
                }
                if m.in_ms <= 0 && m.out_ms >= dur {
                    self.status = "Set IN and OUT around the part to cut out, then Trim".into();
                    return;
                }
                let cuts = export::add_cut(&self.cuts, m.in_ms, m.out_ms);
                if export::kept_duration_ms(0, dur, &cuts) <= 0 {
                    self.status = "That would cut out the whole video".into();
                    return;
                }
                self.cut_history.push(std::mem::replace(&mut self.cuts, cuts));
                self.timeline.clear_markers();
                self.status = format!(
                    "Cut out {} → {} ({}). Ctrl+Z puts it back.",
                    probe::format_time(m.in_ms),
                    probe::format_time(m.out_ms),
                    probe::format_span(m.out_ms - m.in_ms)
                );
                // Off a trimmed section: the picture shows what stays.
                if let Some((_, end)) = export::cut_at(&self.cuts, self.timeline.playhead_ms) {
                    self.handle(Message::Seek(end.min(dur)));
                }
            }
            Message::UndoTrim => {
                if let Some(prev) = self.cut_history.pop() {
                    self.cuts = prev;
                    self.status = "Trim undone".into();
                }
            }
            Message::RateStep(delta) => {
                let idx = if delta == 0 {
                    SPEEDS
                        .iter()
                        .position(|s| (*s - 1.0).abs() < 1e-6)
                        .unwrap_or(2)
                } else {
                    (self.speed_idx as i32 + delta).clamp(0, SPEEDS.len() as i32 - 1) as usize
                };
                self.speed_idx = idx;
                self.player.set_rate(SPEEDS[idx]);
            }
            Message::VolumeChanged(v) => {
                self.volume = v;
                self.player.set_volume(v);
            }
            Message::Previewed(Ok(frame)) => {
                self.decode_inflight = false;
                self.frame = Some(image::Handle::from_rgba(
                    frame.width,
                    frame.height,
                    frame.rgba,
                ));
                self.last_seq = u64::MAX; // playback frames take over from here
                // A newer target arrived while we were decoding? Do it now.
                if self.decode_target != self.decode_last {
                    let t = self.decode_target;
                    self.decode_last = t;
                    self.decode_inflight = false;
                    self.spawn_preview_decode(t);
                }
            }
            Message::Previewed(Err(e)) => {
                self.decode_inflight = false;
                self.status = format!("Preview decode failed: {e}");
            }
            Message::ExportToggled => {
                self.export_open = !self.export_open;
                if self.export_open {
                    // Default the output path from the loaded clip (spec §5).
                    if let Some(info) = &self.info {
                        self.form.output_path = Some(default_output_path(
                            std::path::Path::new(&info.file_path),
                            self.form.container,
                        ));
                    }
                }
            }
            Message::Form(change) => self.apply_form(change),
            Message::OutputChosen(Some(path)) => {
                self.form.output_path = Some(path);
            }
            Message::OutputChosen(None) => {}
            Message::StartExport => {
                if let Err(e) = self.begin_export() {
                    self.status = e;
                }
            }
            Message::CancelExport => {
                self.cancel.store(true, Ordering::Relaxed);
            }
            Message::Exported(Ok(r)) => {
                self.exporting = false;
                if r.cancelled {
                    self.status = "Export cancelled".into();
                } else if r.success {
                    let path = self.form.output_path.clone().unwrap_or_default();
                    self.status = format!("Exported to {}", path.display());
                } else {
                    self.status = format!("Export failed: {}", r.error);
                }
            }
            Message::Exported(Err(e)) => {
                self.exporting = false;
                self.status = format!("Export failed: {e}");
            }
            Message::Status(s) => self.status = s,
            Message::Noop => {}
            // OpenFile/ChooseOutput are handled in update() (they need tasks).
            Message::OpenFile | Message::ChooseOutput => {}
        }
    }

    fn apply_form(&mut self, change: FormChange) {
        match change {
            FormChange::Container(c) => {
                self.form.container = c;
                // Re-validate the codec choices against the new container.
                let vids = video_codecs_for_container(c);
                if !vids.contains(&self.form.video_codec) {
                    self.form.video_codec = vids.first().copied().unwrap_or(VideoCodec::H264);
                }
                let auds = audio_codecs_for_container(c);
                if !auds.contains(&self.form.audio_codec) {
                    self.form.audio_codec = auds.first().copied().unwrap_or(AudioCodec::Aac);
                }
                if let Some(info) = &self.info {
                    self.form.output_path = Some(default_output_path(
                        std::path::Path::new(&info.file_path),
                        c,
                    ));
                }
            }
            FormChange::Video(v) => self.form.video_codec = v,
            FormChange::Audio(a) => self.form.audio_codec = a,
            FormChange::Crf(n) => self.form.crf = n.clamp(0, 51),
            FormChange::ScaleIdx(i) => self.form.scale_idx = i.min(SCALES.len() - 1),
            FormChange::Bitrate(b) => self.form.bitrate = b.clamp(32, 512),
            FormChange::Normalize(n) => self.form.normalize = n,
            FormChange::VolumeDb(db) => self.form.volume_db = db.clamp(0.0, 24.0),
            FormChange::StreamCopy(on) => self.form.stream_copy = on,
            FormChange::Accel(a) => self.form.accel = a,
        }
        // A GPU path that cannot encode the (new) codec goes back to the CPU.
        if self.form.accel != Accel::Software
            && !accels_for(self.form.video_codec, &self.working_hw).contains(&self.form.accel)
        {
            self.form.accel = Accel::Software;
        }
    }

    fn begin_export(&mut self) -> Result<(), String> {
        let Some(info) = self.info.clone() else {
            return Err("No video loaded".into());
        };
        let in_ms = self.timeline.markers.in_ms;
        let out_ms = self.timeline.markers.out_ms;
        // Validate the range before anything starts (spec §5).
        if !(0 <= in_ms && in_ms < out_ms) {
            return Err("Invalid range: need 0 <= IN < OUT".into());
        }

        // Encoder reality check (spec §7): when the probe succeeded, refuse a
        // re-encode the installed FFmpeg cannot do, instead of letting ffmpeg
        // fail with an opaque exit code. (Before PengyOS 26.12's codec update
        // its FFmpeg had no libx264/libx265/libsvtav1.) A GPU encoder was
        // already proven by the hardware probe.
        if !self.form.stream_copy
            && self.form.accel == Accel::Software
            && !self.available_encoders.is_empty()
        {
            let vid = export::video_encoder_name(self.form.video_codec.as_str());
            if !self.available_encoders.contains(&vid) {
                return Err(format!(
                    "No {vid} encoder on this system — use Copy (stream copy) or MKV + VP9"
                ));
            }
            let aud = export::audio_encoder_name(self.form.audio_codec.as_str());
            if !self.available_encoders.contains(&aud) {
                return Err(format!("No {aud} audio encoder on this system"));
            }
        }

        let output = self.form.output_path.clone().unwrap_or_else(|| {
            default_output_path(std::path::Path::new(&info.file_path), self.form.container)
        });

        let settings = ExportSettings {
            input_path: PathBuf::from(&info.file_path),
            output_path: output,
            in_ms,
            out_ms,
            container: self.form.container,
            video_codec: self.form.video_codec,
            audio_codec: self.form.audio_codec,
            stream_copy: self.form.stream_copy,
            fast_seek: true,
            crf: self.form.crf as i32,
            accel: self.form.accel,
            scale: SCALES[self.form.scale_idx].0,
            audio_bitrate_kbps: self.form.bitrate,
            normalize: self.form.normalize,
            volume_boost_db: self.form.volume_db as f64,
            cuts: self.cuts.clone(),
        };
        export::check_cuts(&settings)?;

        self.exporting = true;
        self.export_progress = 0.0;
        self.cancel.store(false, Ordering::Relaxed);
        if let Ok(mut g) = self.progress.lock() {
            *g = 0.0;
        }

        let inbox = Arc::clone(&self.inbox);
        let progress = Arc::clone(&self.progress);
        let cancel = Arc::clone(&self.cancel);
        std::thread::spawn(move || {
            let r = export::run_export(&settings, &progress, &cancel);
            if let Ok(mut q) = inbox.lock() {
                q.push(Message::Exported(Ok(r)));
            }
        });
        Ok(())
    }

    // --- View pieces ----------------------------------------------------------

    fn transport_row(&self) -> Element<'_, Message> {
        let loaded = self.info.is_some();
        let playing = self.player.playing();
        let play = button::suggested(if playing { "Pause" } else { "Play" })
            .on_press_maybe(loaded.then_some(Message::PlayPause));

        let pos = self.timeline.playhead_ms;
        let dur = self.timeline.duration_ms;
        let time_label: Element<'_, Message> = text(format!(
            "{} / {}",
            probe::format_time(pos),
            probe::format_clock(dur)
        ))
        .size(13)
        .into();

        let speed: Element<'_, Message> = row(vec![
            button::standard("<<")
                .on_press_maybe(loaded.then_some(Message::RateStep(-1)))
                .into(),
            text(format!("{}x", SPEEDS[self.speed_idx]))
                .size(13)
                .into(),
            button::standard(">>")
                .on_press_maybe(loaded.then_some(Message::RateStep(1)))
                .into(),
        ])
        .spacing(4)
        .align_y(alignment::Vertical::Center)
        .into();

        let vol: Element<'_, Message> = row(vec![
            slider(0.0..=1.0, self.volume, Message::VolumeChanged)
                .width(120)
                .into(),
            text(format!("{:.0}%", self.volume * 100.0)).size(12).into(),
        ])
        .spacing(4)
        .align_y(alignment::Vertical::Center)
        .into();

        let m = self.timeline.markers;
        let kept = export::kept_duration_ms(m.in_ms, m.out_ms, &self.cuts);
        let span = m.out_ms.saturating_sub(m.in_ms);
        let mut items: Vec<Element<'_, Message>> = vec![
            button::standard("IN").on_press_maybe(loaded.then_some(Message::MarkerIn)).into(),
            button::standard("OUT").on_press_maybe(loaded.then_some(Message::MarkerOut)).into(),
            button::standard("Clear").on_press(Message::ClearMarkers).into(),
            button::standard("Trim").on_press(Message::Trim).into(),
        ];
        if !self.cut_history.is_empty() {
            items.push(button::standard("Undo trim").on_press(Message::UndoTrim).into());
        }
        let length = if kept != span {
            format!("{} after trims", probe::format_span(kept))
        } else {
            probe::format_span(span)
        };
        items.push(
            text(format!(
                "IN {} → OUT {} ({})",
                probe::format_time(m.in_ms),
                probe::format_time(m.out_ms),
                length
            ))
            .size(12)
            .into(),
        );
        let markers: Element<'_, Message> = row(items)
        .spacing(4)
        .align_y(alignment::Vertical::Center)
        .into();

        row(vec![play.into(), time_label, speed, vol, markers])
            .spacing(10)
            .align_y(alignment::Vertical::Center)
            .into()
    }

    fn export_dialog_column(&self) -> Element<'_, Message> {
        let f = &self.form;
        // Container buttons.
        let container_row: Element<'_, Message> = row(
            containers()
                .iter()
                .map(|c| {
                    let selected = *c == f.container;
                    let btn = if selected {
                        button::suggested(c.as_str().to_uppercase())
                    } else {
                        button::standard(c.as_str().to_uppercase())
                    };
                    btn.on_press(Message::Form(FormChange::Container(*c))).into()
                })
                .collect::<Vec<Element<'_, Message>>>(),
        )
        .spacing(4)
        .into();

        // Codec buttons, filtered by the probed encoder set (fail open).
        // When the filter leaves a list EMPTY the row says so (Qt's
        // "(none available)"): on PengyOS ffmpeg has no libx264/libx265, so
        // MP4/MOV offer no re-encode video codec at all — an empty row with
        // no explanation read as a bug (screenshot, 2026-12-10).
        let vid_codes: Vec<&str> =
            video_codecs_for_container(f.container).iter().map(|c| c.as_str()).collect();
        let vid_available = filter_supported(&vid_codes, &self.available_encoders, true);
        let video_row: Element<'_, Message> = if vid_available.is_empty() {
            no_codec_hint_el()
        } else {
            row(
            vid_available
                .iter()
                .map(|code| {
                    let selected = code == f.video_codec.as_str();
                    let btn = if selected {
                        button::suggested(export::codec_label(code, true))
                    } else {
                        button::standard(export::codec_label(code, true))
                    };
                    let vc = match code.as_str() {
                        "h264" => VideoCodec::H264,
                        "hevc" => VideoCodec::Hevc,
                        "vp9" => VideoCodec::Vp9,
                        _ => VideoCodec::Av1,
                    };
                    btn.on_press(Message::Form(FormChange::Video(vc))).into()
                })
                .collect::<Vec<Element<'_, Message>>>(),
            )
            .spacing(4)
            .into()
        };

        let aud_codes: Vec<&str> =
            audio_codecs_for_container(f.container).iter().map(|c| c.as_str()).collect();
        let aud_available = filter_supported(&aud_codes, &self.available_encoders, false);
        let audio_row: Element<'_, Message> = if aud_available.is_empty() {
            no_codec_hint_el()
        } else {
            row(
            aud_available
                .iter()
                .map(|code| {
                    let selected = code == f.audio_codec.as_str();
                    let btn = if selected {
                        button::suggested(export::codec_label(code, false))
                    } else {
                        button::standard(export::codec_label(code, false))
                    };
                    let ac = match code.as_str() {
                        "aac" => AudioCodec::Aac,
                        "opus" => AudioCodec::Opus,
                        _ => AudioCodec::Pcm,
                    };
                    btn.on_press(Message::Form(FormChange::Audio(ac))).into()
                })
                .collect::<Vec<Element<'_, Message>>>(),
            )
            .spacing(4)
            .into()
        };

        let scale_row: Element<'_, Message> = row(
            SCALES
                .iter()
                .enumerate()
                .map(|(i, (s, label))| {
                    let _ = s;
                    let btn = if i == f.scale_idx {
                        button::suggested(*label)
                    } else {
                        button::standard(*label)
                    };
                    btn.on_press(Message::Form(FormChange::ScaleIdx(i))).into()
                })
                .collect::<Vec<Element<'_, Message>>>(),
        )
        .spacing(4)
        .into();

        let crf_row: Element<'_, Message> = row(vec![
            slider(0.0..=51.0, f.crf as f32, |v| Message::Form(FormChange::Crf(v as u32)))
                .width(220)
                .into(),
            text(format!("CRF {}", f.crf)).size(12).into(),
        ])
        .spacing(8)
        .align_y(alignment::Vertical::Center)
        .into();

        let bitrate_row: Element<'_, Message> = row(vec![
            slider(32.0..=512.0, f.bitrate as f32, |v| {
                Message::Form(FormChange::Bitrate(v as u32))
            })
            .width(220)
            .into(),
            text(format!("Audio {} kbps", f.bitrate)).size(12).into(),
        ])
        .spacing(8)
        .align_y(alignment::Vertical::Center)
        .into();

        let vol_row: Element<'_, Message> = row(vec![
            slider(0.0..=24.0, f.volume_db, |v| Message::Form(FormChange::VolumeDb(v)))
                .width(220)
                .into(),
            text(format!("Boost {:.1} dB", f.volume_db)).size(12).into(),
        ])
        .spacing(8)
        .align_y(alignment::Vertical::Center)
        .into();

        // Where to encode: CPU always; a GPU only once it encoded a test frame
        // for this codec (spec §7a).
        let mut accel_items: Vec<Element<'_, Message>> = Vec::new();
        let mut choices = vec![Accel::Software];
        choices.extend(accels_for(f.video_codec, &self.working_hw));
        for a in choices {
            let btn = if a == f.accel {
                button::suggested(a.label())
            } else {
                button::standard(a.label())
            };
            accel_items.push(btn.on_press(Message::Form(FormChange::Accel(a))).into());
        }
        if self.hw_probing {
            accel_items.push(text("checking the GPU…").size(11).into());
        } else if accel_items.len() == 1 {
            accel_items.push(text("(no GPU encoder for this codec here)").size(11).into());
        }
        let accel_row: Element<'_, Message> = row(accel_items)
            .spacing(4)
            .align_y(alignment::Vertical::Center)
            .into();

        let normalize: Element<'_, Message> = checkbox(f.normalize)
            .label("Loudness-normalize (recommended)")
            .on_toggle(|v| Message::Form(FormChange::Normalize(v)))
            .into();
        let stream_copy: Element<'_, Message> = checkbox(f.stream_copy)
            .label("Copy (no re-encode, stream copy)")
            .on_toggle(|v| Message::Form(FormChange::StreamCopy(v)))
            .into();

        let output_text = f
            .output_path
            .as_ref()
            .map(|p| p.to_string_lossy().into_owned())
            .unwrap_or_else(|| "(default: <input>_clip.<ext>)".into());

        let progress_el: Element<'_, Message> = if self.exporting {
            row(vec![
                cosmic::iced::widget::ProgressBar::new(0.0..=1.0, self.export_progress as f32)
                    .length(Length::Fixed(300.0))
                    .into(),
                text(format!("{:.0}%", self.export_progress * 100.0))
                    .size(12)
                    .into(),
                button::standard("Cancel").on_press(Message::CancelExport).into(),
            ])
            .spacing(8)
            .align_y(alignment::Vertical::Center)
            .into()
        } else {
            row(vec![
                button::suggested("Export").on_press(Message::StartExport).into(),
                button::standard("Cancel").on_press(Message::ExportToggled).into(),
            ])
            .spacing(8)
            .into()
        };

        // Two columns, video left and audio right: one long column ran past
        // the bottom of the default 760 px window and hid Output and the
        // Export button (2026-12-11). The scrollable is the fallback for a
        // window shrunk below that.
        let video_col = column(vec![
            text("Container").size(12).into(),
            container_row,
            text("Video codec").size(12).into(),
            video_row,
            text("Encode on").size(12).into(),
            accel_row,
            text("Quality").size(12).into(),
            crf_row,
            text("Size").size(12).into(),
            scale_row,
        ])
        .spacing(6)
        .width(Length::FillPortion(1));
        let audio_col = column(vec![
            text("Audio codec").size(12).into(),
            audio_row,
            text("Audio bitrate").size(12).into(),
            bitrate_row,
            text("Audio processing").size(12).into(),
            normalize,
            vol_row,
            text("Fast path").size(12).into(),
            stream_copy,
        ])
        .spacing(6)
        .width(Length::FillPortion(1));

        let body = column(vec![
            text("Export clip").size(18).into(),
            row(vec![video_col.into(), audio_col.into()]).spacing(24).into(),
            text("Output").size(12).into(),
            row(vec![
                text(output_text).size(11).into(),
                button::standard("Choose…").on_press(Message::ChooseOutput).into(),
            ])
            .spacing(8)
            .align_y(alignment::Vertical::Center)
            .into(),
            progress_el,
        ])
        .spacing(8);
        cosmic::widget::scrollable(body).into()
    }
}

// --- Timeline scrubber canvas -------------------------------------------------

/// Canvas program for the scrubber: track, IN..OUT highlight, marker tags,
/// playhead, ruler ticks; mouse press/drag drives Seek / SetIn / SetOut.
struct TimelineProg {
    /// Trimmed-out sections, drawn dark and struck through.
    cuts: Vec<(i64, i64)>,
    duration_ms: i64,
    in_ms: i64,
    out_ms: i64,
    playhead_ms: i64,
}

/// Drag state kept in the canvas Program state (Default = none).
type TimelineState = Option<Grab>;

impl canvas::Program<Message, cosmic::Theme, cosmic::Renderer> for TimelineProg {
    type State = TimelineState;

    fn update(
        &self,
        state: &mut TimelineState,
        event: &Event,
        bounds: Rectangle,
        cursor: mouse::Cursor,
    ) -> Option<CanvasAction<Message>> {
        let width = bounds.width;
        if width <= 0.0 || self.duration_ms <= 0 {
            return None;
        }
        match event {
            Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left)) => {
                // Only a press ON the strip. iced hands every click in the
                // window to every widget, so with position() a click on IN,
                // OUT, Clear or Trim also seeked the playhead to that
                // button's x (found driving it with pengyos-screen,
                // 2026-12-11). A drag that starts here may still leave it.
                let Some(pos) = cursor.position_over(bounds) else {
                    return None;
                };
                let x = pos.x;
                // OUT wins on overlap, then IN, else the track (Qt semantics).
                let out_x = timeline::position_for_ms(self.out_ms, self.duration_ms, width);
                let in_x = timeline::position_for_ms(self.in_ms, self.duration_ms, width);
                let grab = if (x - out_x).abs() <= timeline::HIT_RADIUS {
                    Grab::Out
                } else if (x - in_x).abs() <= timeline::HIT_RADIUS {
                    Grab::In
                } else {
                    Grab::Track
                };
                *state = Some(grab);
                Some(CanvasAction::publish(self.drag_message(grab, x, width)))
            }
            Event::Mouse(mouse::Event::ButtonReleased(mouse::Button::Left)) => {
                *state = None;
                None
            }
            Event::Mouse(mouse::Event::CursorMoved { .. }) => {
                let Some(grab) = *state else {
                    return None;
                };
                let Some(pos) = cursor.position() else {
                    return None;
                };
                Some(CanvasAction::publish(self.drag_message(grab, pos.x, width)))
            }
            _ => None,
        }
    }

    fn draw(
        &self,
        _state: &TimelineState,
        renderer: &cosmic::Renderer,
        _theme: &cosmic::Theme,
        bounds: Rectangle,
        _cursor: mouse::Cursor,
    ) -> Vec<cosmic::iced::widget::canvas::Geometry<cosmic::Renderer>> {
        use cosmic::iced::widget::canvas::{Frame, Text};
        use cosmic::iced::{Color, Font, Pixels};

        let w = bounds.width;
        let h = bounds.height;
        let mut frame = Frame::new(renderer, bounds.size());

        // Empty state: flat strip with a hint.
        if self.duration_ms <= 0 {
            frame.fill_rectangle(
                Point::ORIGIN,
                Size::new(w, h),
                Color::from_rgb(0.2, 0.2, 0.2),
            );
            frame.fill_text(Text {
                content: "No video loaded".into(),
                position: Point::new(w / 2.0, h / 2.0),
                color: Color::from_rgb(0.55, 0.55, 0.55),
                size: Pixels(12.0),
                align_x: Alignment::Center.into(),
                align_y: alignment::Vertical::Center,
                ..Default::default()
            });
            return vec![frame.into_geometry()];
        }

        let x_of = |ms: i64| timeline::position_for_ms(ms, self.duration_ms, w);

        // Track background.
        frame.fill_rectangle(
            Point::ORIGIN,
            Size::new(w, h),
            Color::from_rgb(0.165, 0.165, 0.165),
        );

        // Ruler ticks + labels (~80px apart).
        let dur_sec = self.duration_ms as f64 / 1000.0;
        let dt = nice_tick_interval(dur_sec, w);
        let mut sec = 0.0;
        while sec <= dur_sec + 1e-6 {
            let x = x_of((sec * 1000.0).round() as i64);
            frame.fill_rectangle(
                Point::new(x, h - 14.0),
                Size::new(1.0, 14.0),
                Color::from_rgb(0.23, 0.23, 0.23),
            );
            if x > 12.0 && x < w - 12.0 {
                frame.fill_text(Text {
                    content: ruler_label((sec * 1000.0).round() as i64),
                    position: Point::new(x + 2.0, h - 30.0),
                    color: Color::from_rgb(0.45, 0.45, 0.45),
                    size: Pixels(9.0),
                    ..Default::default()
                });
            }
            sec += dt;
        }

        // Trimmed-out sections: near-black with a red strike line.
        for &(a, b) in &self.cuts {
            let (ca, cb) = (x_of(a), x_of(b));
            if cb > ca {
                frame.fill_rectangle(
                    Point::new(ca, 0.0),
                    Size::new(cb - ca, h),
                    Color::from_rgba(0.0, 0.0, 0.0, 0.75),
                );
                frame.fill_rectangle(
                    Point::new(ca, h / 2.0 - 1.0),
                    Size::new(cb - ca, 2.0),
                    Color::from_rgba(0.9, 0.2, 0.2, 0.8),
                );
            }
        }

        // Selected range highlight (IN..OUT).
        let x0 = x_of(self.in_ms);
        let x1 = x_of(self.out_ms);
        if x1 > x0 {
            frame.fill_rectangle(
                Point::new(x0, 0.0),
                Size::new(x1 - x0, h),
                Color::from_rgba(0.91, 0.36, 0.016, 0.18),
            );
        }

        // IN marker (green).
        frame.fill_rectangle(
            Point::new(x0 + 1.0, 0.0),
            Size::new(2.0, h),
            Color::from_rgb(0.0, 0.78, 0.33),
        );
        frame.fill_rectangle(
            Point::new(x0 + 1.0, 0.0),
            Size::new(20.0, 13.0),
            Color::from_rgb(0.0, 0.78, 0.33),
        );
        frame.fill_text(Text {
            content: "IN".into(),
            position: Point::new(x0 + 3.0, 1.0),
            color: Color::BLACK,
            size: Pixels(9.0),
            font: Font { weight: cosmic::iced::font::Weight::Bold, ..Default::default() },
            ..Default::default()
        });

        // OUT marker (red-orange).
        frame.fill_rectangle(
            Point::new(x1 - 1.0, 0.0),
            Size::new(2.0, h),
            Color::from_rgb(1.0, 0.24, 0.0),
        );
        frame.fill_rectangle(
            Point::new(x1 - 21.0, 0.0),
            Size::new(22.0, 13.0),
            Color::from_rgb(1.0, 0.24, 0.0),
        );
        frame.fill_text(Text {
            content: "OUT".into(),
            position: Point::new(x1 - 20.0, 1.0),
            color: Color::BLACK,
            size: Pixels(9.0),
            font: Font { weight: cosmic::iced::font::Weight::Bold, ..Default::default() },
            ..Default::default()
        });

        // Playhead (yellow).
        let px = x_of(self.playhead_ms);
        frame.fill_rectangle(
            Point::new(px - 2.0, 0.0),
            Size::new(5.0, h),
            Color::from_rgba(1.0, 0.92, 0.23, 0.24),
        );
        frame.fill_rectangle(
            Point::new(px - 1.0, 0.0),
            Size::new(2.0, h),
            Color::from_rgb(1.0, 0.92, 0.23),
        );

        vec![frame.into_geometry()]
    }
}

impl TimelineProg {
    fn drag_message(&self, grab: Grab, x: f32, width: f32) -> Message {
        let ms = timeline::ms_for_position(x, self.duration_ms, width);
        match grab {
            Grab::In => Message::SetInMarker(ms),
            Grab::Out => Message::SetOutMarker(ms),
            Grab::Track => Message::Seek(ms),
        }
    }
}

/// The "(none available)" hint shown where the probed-encoder filter left a
/// codec list empty (see the comment at the call sites).
fn no_codec_hint_el() -> Element<'static, Message> {
    text("(none available on this system — use Copy / stream copy)")
        .size(11)
        .into()
}

/// Choose a "nice" tick interval (seconds) so tick labels are ~80px apart
/// (port of TimelineWidget.cpp's niceTickInterval).
fn nice_tick_interval(duration_sec: f64, width: f32) -> f64 {
    const NICE: [f64; 12] = [
        1.0, 2.0, 5.0, 10.0, 15.0, 30.0, 60.0, 120.0, 300.0, 600.0, 1800.0, 3600.0,
    ];
    let min_tick = duration_sec / ((width as f64 / 80.0).max(1.0));
    for n in NICE {
        if n >= min_tick {
            return n;
        }
    }
    *NICE.last().unwrap()
}

/// Format milliseconds as "HH:MM:SS" for the timeline ruler labels.
fn ruler_label(ms: i64) -> String {
    let ms = ms.max(0);
    let h = ms / 3600000;
    let m = (ms / 60000) % 60;
    let s = (ms / 1000) % 60;
    format!("{h:02}:{m:02}:{s:02}")
}