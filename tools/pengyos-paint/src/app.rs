//! Native COSMIC GUI for Pengy Paint (`pengyos-paint`).
//!
//! Fast screenshot-to-clipboard markup workflow:
//! - Capture directly via XDG Screenshot portal (`ashpd`)
//! - Paste PNG from Wayland clipboard (`Ctrl+V`) or open any PNG/JPG/WebP
//! - Annotate with Arrow, Box, Circle, Pen, Highlighter, Text, Redact, 1-2-3, Crop
//! - Copy flattened annotated PNG straight to Wayland clipboard (`Ctrl+C`) or Save (`Ctrl+S`)

use std::borrow::Cow;
use std::path::PathBuf;
use std::time::{SystemTime, UNIX_EPOCH};

use cosmic::app::{Core, Settings, Task};
use cosmic::dialog::file_chooser::{self, FileFilter};
use cosmic::iced::clipboard::mime::{AllowedMimeTypes, AsMimeTypes};
use cosmic::iced::keyboard::{self, Key, Modifiers};
use cosmic::iced::mouse;
use cosmic::iced::widget::{Id as WidgetId, Space, canvas, image as iced_image, stack, text_input};
use cosmic::iced::{Alignment, Color, Event, Length, Point as IcedPoint, Rectangle, Size, Subscription, clipboard, event};
use cosmic::widget::{button, column, container, divider, row, text};
use cosmic::{Action, Application, Element, Theme};

use crate::model::{
    Annotation, Document, PALETTE, Point, RgbaColor, StrokeSize, Tool, ViewportFit,
    normalized_rect,
};
use crate::render;

pub const APP_ID: &str = "io.catbee.pengyos.Paint";

fn text_input_id() -> WidgetId {
    WidgetId::new("pengyos-paint-text-input")
}

#[derive(Clone, Debug)]
pub struct LaunchFlags {
    pub initial_file: Option<PathBuf>,
    pub capture_on_start: bool,
}

pub fn run(initial_file: Option<PathBuf>, capture_on_start: bool) -> Result<(), String> {
    let settings = Settings::default()
        .size(Size::new(1040.0, 720.0))
        .size_limits(
            cosmic::iced::Limits::NONE
                .min_width(720.0)
                .min_height(520.0),
        );
    cosmic::app::run::<PaintApp>(
        settings,
        LaunchFlags {
            initial_file,
            capture_on_start,
        },
    )
    .map_err(|e| e.to_string())
}

/// Binary PNG payload for native Wayland clipboard read/write.
#[derive(Clone, Debug)]
struct ClipboardImage(Vec<u8>);

impl TryFrom<(Vec<u8>, String)> for ClipboardImage {
    type Error = ();

    fn try_from((data, _mime): (Vec<u8>, String)) -> Result<Self, Self::Error> {
        if data.is_empty() {
            Err(())
        } else {
            Ok(Self(data))
        }
    }
}

impl AllowedMimeTypes for ClipboardImage {
    fn allowed() -> Cow<'static, [String]> {
        Cow::Owned(vec![
            "image/png".to_string(),
            "image/jpeg".to_string(),
            "image/webp".to_string(),
            "image/bmp".to_string(),
        ])
    }
}

impl AsMimeTypes for ClipboardImage {
    fn available(&self) -> Cow<'static, [String]> {
        Cow::Owned(vec!["image/png".to_string()])
    }

    fn as_bytes(&self, mime_type: &str) -> Option<Cow<'static, [u8]>> {
        if mime_type == "image/png" {
            Some(Cow::Owned(self.0.clone()))
        } else {
            None
        }
    }
}

#[derive(Clone, Debug)]
enum ActiveGesture {
    None,
    Drag { start: Point, current: Point },
    Freehand { points: Vec<Point> },
    PendingCrop { start: Point, end: Point },
    PendingText { pos: Point, value: String },
}

#[derive(Clone, Debug)]
enum Message {
    // Capture / I/O
    TakeScreenshot,
    ScreenshotCaptured(Result<PathBuf, String>),
    PasteFromClipboard,
    ClipboardImageLoaded(Option<ClipboardImage>),
    CopyToClipboard,
    BrowseOpen,
    FileOpened(Option<PathBuf>),
    Save,
    BrowseSaveAs,
    FileSavedAs(Option<PathBuf>),
    NewBlankCanvas,

    // Tool & style
    SelectTool(Tool),
    SelectColor(RgbaColor),
    SelectStroke(StrokeSize),
    Undo,
    Redo,
    ClearAnnotations,

    // Canvas gestures
    CanvasPress(Point),
    CanvasMove(Point),
    CanvasRelease(Point),

    // Text & Crop confirmations
    TextInputChanged(String),
    TextInputSubmit,
    ApplyPendingCrop,
    CancelGesture,

    // Keyboard
    KeyEvent(Key, Modifiers),
}

struct PaintApp {
    core: Core,
    doc: Option<Document>,
    rendered_handle: Option<iced_image::Handle>,
    current_path: Option<PathBuf>,

    tool: Tool,
    color: RgbaColor,
    stroke: StrokeSize,
    gesture: ActiveGesture,

    status: String,
    error: String,
}

impl Application for PaintApp {
    type Executor = cosmic::executor::Default;
    type Flags = LaunchFlags;
    type Message = Message;
    const APP_ID: &'static str = APP_ID;

    fn core(&self) -> &Core {
        &self.core
    }

    fn core_mut(&mut self) -> &mut Core {
        &mut self.core
    }

    fn init(mut core: Core, flags: LaunchFlags) -> (Self, Task<Message>) {
        core.window.header_title = "Pengy Paint".into();

        let mut app = Self {
            core,
            doc: None,
            rendered_handle: None,
            current_path: None,
            tool: Tool::Arrow,
            color: PALETTE[0].color, // Red
            stroke: StrokeSize::Medium,
            gesture: ActiveGesture::None,
            status: String::new(),
            error: String::new(),
        };

        if let Some(path) = flags.initial_file {
            app.load_from_path(path);
        }

        let startup_task = if flags.capture_on_start {
            app.trigger_screenshot()
        } else {
            Task::none()
        };

        (app, startup_task)
    }

    fn header_center(&self) -> Vec<Element<'_, Message>> {
        let title = match (&self.current_path, &self.doc) {
            (Some(p), Some(d)) => {
                let name = p
                    .file_name()
                    .map(|n| n.to_string_lossy().to_string())
                    .unwrap_or_else(|| "Image".into());
                let star = if d.is_dirty() { "*" } else { "" };
                format!("Pengy Paint — {name}{star} ({}×{})", d.width(), d.height())
            }
            (None, Some(d)) => {
                let star = if d.is_dirty() { "*" } else { "" };
                format!("Pengy Paint — Untitled{star} ({}×{})", d.width(), d.height())
            }
            _ => "Pengy Paint".into(),
        };
        vec![text(title).size(14).into()]
    }

    fn header_end(&self) -> Vec<Element<'_, Message>> {
        let mut items: Vec<Element<'_, Message>> = vec![
            button::standard("Screenshot")
                .on_press(Message::TakeScreenshot)
                .into(),
            button::standard("Open")
                .on_press(Message::BrowseOpen)
                .into(),
            button::standard("Paste")
                .on_press(Message::PasteFromClipboard)
                .into(),
        ];
        if self.doc.is_some() {
            items.push(
                button::suggested("Copy PNG")
                    .on_press(Message::CopyToClipboard)
                    .into(),
            );
            items.push(
                button::standard("Save")
                    .on_press(Message::Save)
                    .into(),
            );
        }
        items
    }

    fn subscription(&self) -> Subscription<Message> {
        event::listen_with(|ev, _status, _id| match ev {
            Event::Keyboard(keyboard::Event::KeyPressed { key, modifiers, .. }) => {
                Some(Message::KeyEvent(key, modifiers))
            }
            _ => None,
        })
    }

    fn update(&mut self, msg: Message) -> Task<Message> {
        match msg {
            Message::TakeScreenshot => self.trigger_screenshot(),
            Message::ScreenshotCaptured(res) => {
                match res {
                    Ok(path) => {
                        self.load_from_path(path);
                        self.status = "Screenshot captured — annotate and press Ctrl+C to copy".into();
                    }
                    Err(e) => {
                        if !e.to_ascii_lowercase().contains("cancel") {
                            self.error = format!("Screenshot failed: {e}");
                        }
                    }
                }
                Task::none()
            }
            Message::PasteFromClipboard => {
                self.error.clear();
                clipboard::read_data::<ClipboardImage>()
                    .map(|opt| Action::App(Message::ClipboardImageLoaded(opt)))
            }
            Message::ClipboardImageLoaded(opt) => {
                match opt {
                    Some(ClipboardImage(bytes)) => match render::load_image_bytes(&bytes) {
                        Ok(img) => {
                            let (w, h) = img.dimensions();
                            self.set_document(Document::from_image(img), None);
                            self.status = format!("Pasted {w}×{h} image from clipboard");
                        }
                        Err(e) => self.error = format!("Clipboard image decode failed: {e:#}"),
                    },
                    None => {
                        self.error = "No image found in clipboard (take a screenshot or copy an image first).".into();
                    }
                }
                Task::none()
            }
            Message::CopyToClipboard => {
                let Some(doc) = &self.doc else {
                    return Task::none();
                };
                let flat = render::flatten(doc);
                match render::encode_png(&flat) {
                    Ok(bytes) => {
                        let kb = (bytes.len() + 1023) / 1024;
                        self.error.clear();
                        self.status = format!(
                            "Copied {}×{} annotated PNG ({kb} KiB) to clipboard",
                            flat.width(),
                            flat.height()
                        );
                        clipboard::write_data(ClipboardImage(bytes))
                    }
                    Err(e) => {
                        self.error = format!("Could not encode PNG: {e:#}");
                        Task::none()
                    }
                }
            }
            Message::BrowseOpen => Task::perform(
                async move {
                    let dialog = file_chooser::open::Dialog::new()
                        .title("Open image in Pengy Paint".to_string())
                        .filter(
                            FileFilter::new("Images (*.png, *.jpg, *.webp, *.bmp)")
                                .glob("*.png")
                                .glob("*.jpg")
                                .glob("*.jpeg")
                                .glob("*.webp")
                                .glob("*.bmp"),
                        );
                    match dialog.open_file().await {
                        Ok(resp) => resp.url().to_file_path().ok(),
                        Err(_) => None,
                    }
                },
                |p| Action::App(Message::FileOpened(p)),
            ),
            Message::FileOpened(opt) => {
                if let Some(path) = opt {
                    self.load_from_path(path);
                }
                Task::none()
            }
            Message::Save => {
                if let Some(path) = self.current_path.clone() {
                    self.save_to_path(&path);
                    Task::none()
                } else {
                    self.update(Message::BrowseSaveAs)
                }
            }
            Message::BrowseSaveAs => {
                let default_name = self
                    .current_path
                    .as_ref()
                    .and_then(|p| p.file_name())
                    .map(|n| n.to_string_lossy().to_string())
                    .unwrap_or_else(default_screenshot_filename);
                Task::perform(
                    async move {
                        let dialog = file_chooser::save::Dialog::new()
                            .title("Save annotated image".to_string())
                            .file_name(default_name)
                            .filter(FileFilter::new("PNG Image (*.png)").glob("*.png"))
                            .filter(FileFilter::new("JPEG Image (*.jpg)").glob("*.jpg"))
                            .filter(FileFilter::new("WebP Image (*.webp)").glob("*.webp"));
                        match dialog.save_file().await {
                            Ok(resp) => resp.url().and_then(|u| u.to_file_path().ok()),
                            Err(_) => None,
                        }
                    },
                    |p| Action::App(Message::FileSavedAs(p)),
                )
            }
            Message::FileSavedAs(opt) => {
                if let Some(mut path) = opt {
                    if path.extension().is_none() {
                        path.set_extension("png");
                    }
                    self.save_to_path(&path);
                }
                Task::none()
            }
            Message::NewBlankCanvas => {
                self.set_document(
                    Document::blank(1280, 720, RgbaColor::rgb(248, 250, 252)),
                    None,
                );
                self.status = "Created blank 1280×720 canvas".into();
                Task::none()
            }
            Message::SelectTool(t) => {
                self.tool = t;
                self.gesture = ActiveGesture::None;
                self.status = t.hint().into();
                Task::none()
            }
            Message::SelectColor(c) => {
                self.color = c;
                Task::none()
            }
            Message::SelectStroke(s) => {
                self.stroke = s;
                Task::none()
            }
            Message::Undo => {
                if let Some(doc) = &mut self.doc {
                    if doc.undo() {
                        self.gesture = ActiveGesture::None;
                        self.rebuild_handle();
                        self.status = "Undone".into();
                    }
                }
                Task::none()
            }
            Message::Redo => {
                if let Some(doc) = &mut self.doc {
                    if doc.redo() {
                        self.gesture = ActiveGesture::None;
                        self.rebuild_handle();
                        self.status = "Redone".into();
                    }
                }
                Task::none()
            }
            Message::ClearAnnotations => {
                if let Some(doc) = &mut self.doc {
                    doc.clear_annotations();
                    self.gesture = ActiveGesture::None;
                    self.rebuild_handle();
                    self.status = "Cleared annotations (Ctrl+Z to undo)".into();
                }
                Task::none()
            }
            Message::CanvasPress(pt) => {
                if self.doc.is_none() {
                    return Task::none();
                }
                self.error.clear();
                match self.tool {
                    Tool::Step => {
                        if let Some(doc) = &mut self.doc {
                            let number = doc.next_step_number();
                            doc.push_annotation(Annotation::StepBadge {
                                pos: pt,
                                number,
                                color: self.color,
                                radius: self.stroke.badge_radius(),
                            });
                            self.rebuild_handle();
                            self.status = format!("Placed step badge #{number}");
                        }
                        Task::none()
                    }
                    Tool::Text => {
                        self.gesture = ActiveGesture::PendingText {
                            pos: pt,
                            value: String::new(),
                        };
                        cosmic::widget::text_input::focus(text_input_id())
                    }
                    Tool::Pen | Tool::Highlighter => {
                        self.gesture = ActiveGesture::Freehand { points: vec![pt] };
                        Task::none()
                    }
                    Tool::Arrow | Tool::Rect | Tool::Ellipse | Tool::Redact | Tool::Crop => {
                        self.gesture = ActiveGesture::Drag {
                            start: pt,
                            current: pt,
                        };
                        Task::none()
                    }
                }
            }
            Message::CanvasMove(pt) => {
                match &mut self.gesture {
                    ActiveGesture::Drag { current, .. } => {
                        *current = pt;
                    }
                    ActiveGesture::Freehand { points } => {
                        if let Some(last) = points.last() {
                            let dx = pt.x - last.x;
                            let dy = pt.y - last.y;
                            if dx * dx + dy * dy >= 4.0 {
                                points.push(pt);
                            }
                        } else {
                            points.push(pt);
                        }
                    }
                    _ => {}
                }
                Task::none()
            }
            Message::CanvasRelease(pt) => {
                let gesture = std::mem::replace(&mut self.gesture, ActiveGesture::None);
                match gesture {
                    ActiveGesture::Drag { start, .. } => {
                        let dx = (pt.x - start.x).abs();
                        let dy = (pt.y - start.y).abs();
                        if dx < 3.0 && dy < 3.0 {
                            return Task::none();
                        }
                        if self.tool == Tool::Crop {
                            self.gesture = ActiveGesture::PendingCrop { start, end: pt };
                            self.status = "Press Enter or click Apply Crop to crop selection".into();
                            return Task::none();
                        }
                        if let Some(doc) = &mut self.doc {
                            let ann = match self.tool {
                                Tool::Arrow => Annotation::Arrow {
                                    start,
                                    end: pt,
                                    color: self.color,
                                    stroke: self.stroke.px(),
                                },
                                Tool::Rect => Annotation::Rect {
                                    start,
                                    end: pt,
                                    color: self.color,
                                    stroke: self.stroke.px(),
                                },
                                Tool::Ellipse => Annotation::Ellipse {
                                    start,
                                    end: pt,
                                    color: self.color,
                                    stroke: self.stroke.px(),
                                },
                                Tool::Redact => Annotation::Redact {
                                    start,
                                    end: pt,
                                    block_size: self.stroke.redact_block(),
                                },
                                _ => return Task::none(),
                            };
                            doc.push_annotation(ann);
                            self.rebuild_handle();
                        }
                    }
                    ActiveGesture::Freehand { mut points } => {
                        points.push(pt);
                        if let Some(doc) = &mut self.doc {
                            doc.push_annotation(Annotation::Freehand {
                                points,
                                color: self.color,
                                stroke: self.stroke.px(),
                                highlighter: self.tool == Tool::Highlighter,
                            });
                            self.rebuild_handle();
                        }
                    }
                    other => {
                        self.gesture = other;
                    }
                }
                Task::none()
            }
            Message::TextInputChanged(val) => {
                if let ActiveGesture::PendingText { value, .. } = &mut self.gesture {
                    *value = val;
                }
                Task::none()
            }
            Message::TextInputSubmit => {
                let gesture = std::mem::replace(&mut self.gesture, ActiveGesture::None);
                if let ActiveGesture::PendingText { pos, value } = gesture {
                    let trimmed = value.trim().to_string();
                    if !trimmed.is_empty() {
                        if let Some(doc) = &mut self.doc {
                            doc.push_annotation(Annotation::Text {
                                pos,
                                text: trimmed,
                                color: self.color,
                                font_px: self.stroke.font_px(),
                            });
                            self.rebuild_handle();
                            self.status = "Placed text label".into();
                        }
                    }
                }
                Task::none()
            }
            Message::ApplyPendingCrop => {
                let gesture = std::mem::replace(&mut self.gesture, ActiveGesture::None);
                if let ActiveGesture::PendingCrop { start, end } = gesture {
                    if let Some(doc) = &mut self.doc {
                        let (x, y, w, h) = normalized_rect(start, end, doc.width(), doc.height());
                        if w >= 4 && h >= 4 && doc.apply_crop(x, y, w, h) {
                            self.rebuild_handle();
                            self.status = format!("Cropped to {w}×{h} (Ctrl+Z to undo)");
                        }
                    }
                }
                Task::none()
            }
            Message::CancelGesture => {
                self.gesture = ActiveGesture::None;
                self.error.clear();
                Task::none()
            }
            Message::KeyEvent(key, mods) => self.handle_key(key, mods),
        }
    }

    fn view(&self) -> Element<'_, Message> {
        let main_area: Element<'_, Message> = if let (Some(doc), Some(handle)) =
            (&self.doc, &self.rendered_handle)
        {
            let toolbar = self.view_toolbar(doc);
            let base_el = canvas(BaseImageCanvas {
                handle: handle.clone(),
                img_w: doc.width(),
                img_h: doc.height(),
            })
            .width(Length::Fill)
            .height(Length::Fill);

            let overlay_el = canvas(OverlayCanvas {
                img_w: doc.width(),
                img_h: doc.height(),
                tool: self.tool,
                color: self.color,
                stroke: self.stroke,
                gesture: self.gesture.clone(),
            })
            .width(Length::Fill)
            .height(Length::Fill);

            let canvas_el = stack![base_el, overlay_el]
                .width(Length::Fill)
                .height(Length::Fill);

            let mut stack_col = column![toolbar, divider::horizontal::default()].spacing(0);

            // Contextual bar for Text input or Pending Crop confirmation
            match &self.gesture {
                ActiveGesture::PendingText { value, .. } => {
                    stack_col = stack_col
                        .push(
                            row![
                                text("Label:").size(13),
                                text_input("Type annotation text and press Enter…", value)
                                    .id(text_input_id())
                                    .on_input(Message::TextInputChanged)
                                    .on_submit(Message::TextInputSubmit)
                                    .width(Length::Fill),
                                button::suggested("Place").on_press(Message::TextInputSubmit),
                                button::standard("Cancel").on_press(Message::CancelGesture),
                            ]
                            .spacing(8)
                            .padding([6, 12])
                            .align_y(Alignment::Center),
                        )
                        .push(divider::horizontal::default());
                }
                ActiveGesture::PendingCrop { start, end } => {
                    let (_, _, w, h) = normalized_rect(*start, *end, doc.width(), doc.height());
                    stack_col = stack_col
                        .push(
                            row![
                                text(format!("Crop selection: {w}×{h} px"))
                                    .size(13)
                                    .width(Length::Fill),
                                button::suggested("Apply Crop").on_press(Message::ApplyPendingCrop),
                                button::standard("Cancel").on_press(Message::CancelGesture),
                            ]
                            .spacing(8)
                            .padding([6, 12])
                            .align_y(Alignment::Center),
                        )
                        .push(divider::horizontal::default());
                }
                _ => {}
            }

            stack_col = stack_col.push(
                container(canvas_el)
                    .width(Length::Fill)
                    .height(Length::Fill),
            );
            stack_col.height(Length::Fill).width(Length::Fill).into()
        } else {
            self.view_empty_state()
        };

        let footer_text = if !self.error.is_empty() {
            format!("Error: {}", self.error)
        } else if !self.status.is_empty() {
            self.status.clone()
        } else if self.doc.is_some() {
            "Ctrl+C copy PNG · Ctrl+V paste · Ctrl+S save · Ctrl+Z undo · 1–9 tools".into()
        } else {
            "Take a screenshot, paste from clipboard (Ctrl+V), or open an image to annotate".into()
        };

        let footer = row![text(footer_text).size(11).width(Length::Fill)].padding([6, 14]);

        column![main_area, divider::horizontal::default(), footer]
            .width(Length::Fill)
            .height(Length::Fill)
            .into()
    }
}

impl PaintApp {
    fn set_document(&mut self, doc: Document, path: Option<PathBuf>) {
        self.doc = Some(doc);
        self.current_path = path;
        self.gesture = ActiveGesture::None;
        self.error.clear();
        self.rebuild_handle();
    }

    fn rebuild_handle(&mut self) {
        if let Some(doc) = &self.doc {
            let flat = render::flatten(doc);
            let (w, h) = flat.dimensions();
            self.rendered_handle = Some(iced_image::Handle::from_rgba(w, h, flat.into_raw()));
        } else {
            self.rendered_handle = None;
        }
    }

    fn load_from_path(&mut self, path: PathBuf) {
        match render::load_image_file(&path) {
            Ok(img) => {
                let (w, h) = img.dimensions();
                let name = path
                    .file_name()
                    .map(|n| n.to_string_lossy().to_string())
                    .unwrap_or_else(|| path.display().to_string());
                self.set_document(Document::from_image(img), Some(path));
                self.status = format!("Opened {name} ({w}×{h})");
            }
            Err(e) => {
                self.error = format!("Could not open image: {e:#}");
            }
        }
    }

    fn save_to_path(&mut self, path: &PathBuf) {
        let Some(doc) = &mut self.doc else {
            return;
        };
        let flat = render::flatten(doc);
        match render::save_image(&flat, path) {
            Ok(()) => {
                doc.mark_saved();
                self.current_path = Some(path.clone());
                self.error.clear();
                self.status = format!("Saved {}", path.display());
            }
            Err(e) => {
                self.error = format!("Save failed: {e:#}");
            }
        }
    }

    fn trigger_screenshot(&mut self) -> Task<Message> {
        self.error.clear();
        self.status = "Waiting for COSMIC screenshot selection…".into();
        Task::perform(
            async move {
                let resp = ashpd::desktop::screenshot::Screenshot::request()
                    .interactive(true)
                    .modal(true)
                    .send()
                    .await
                    .map_err(|e| e.to_string())?
                    .response()
                    .map_err(|e| e.to_string())?;
                resp.uri()
                    .to_file_path()
                    .map_err(|_| format!("non-file screenshot URI: {}", resp.uri()))
            },
            |res| Action::App(Message::ScreenshotCaptured(res)),
        )
    }

    fn handle_key(&mut self, key: Key, mods: Modifiers) -> Task<Message> {
        let typing_text = matches!(self.gesture, ActiveGesture::PendingText { .. });

        if matches!(key, Key::Named(keyboard::key::Named::Escape)) {
            return self.update(Message::CancelGesture);
        }

        if matches!(key, Key::Named(keyboard::key::Named::Enter))
            && matches!(self.gesture, ActiveGesture::PendingCrop { .. })
        {
            return self.update(Message::ApplyPendingCrop);
        }

        if mods.control() {
            if let Key::Character(c) = &key {
                match c.to_ascii_lowercase().as_str() {
                    "c" if !typing_text => return self.update(Message::CopyToClipboard),
                    "v" if !typing_text => return self.update(Message::PasteFromClipboard),
                    "s" if mods.shift() => return self.update(Message::BrowseSaveAs),
                    "s" => return self.update(Message::Save),
                    "o" => return self.update(Message::BrowseOpen),
                    "z" if mods.shift() => return self.update(Message::Redo),
                    "z" if !typing_text => return self.update(Message::Undo),
                    "y" if !typing_text => return self.update(Message::Redo),
                    _ => {}
                }
            }
            return Task::none();
        }

        if !typing_text && self.doc.is_some() {
            if let Key::Character(c) = &key {
                if let Some(idx) = c.chars().next().and_then(|ch| ch.to_digit(10)) {
                    if (1..=9).contains(&idx) {
                        return self.update(Message::SelectTool(Tool::ALL[(idx - 1) as usize]));
                    }
                }
            }
        }
        Task::none()
    }

    fn view_empty_state(&self) -> Element<'_, Message> {
        let card = container(
            column![
                text("Pengy Paint").size(24),
                text(
                    "Fast screenshot markup and image annotation. Capture a region, paste from \
                     your clipboard, mark it up, and press Ctrl+C to paste anywhere."
                )
                .size(13),
                divider::horizontal::default(),
                row![
                    button::suggested("Take Screenshot").on_press(Message::TakeScreenshot),
                    button::standard("Paste Clipboard (Ctrl+V)")
                        .on_press(Message::PasteFromClipboard),
                ]
                .spacing(10),
                row![
                    button::standard("Open Image…").on_press(Message::BrowseOpen),
                    button::standard("Blank Canvas (1280×720)").on_press(Message::NewBlankCanvas),
                ]
                .spacing(10),
            ]
            .spacing(14)
            .padding(24)
            .align_x(Alignment::Center),
        )
        .max_width(480)
        .class(cosmic::theme::Container::Card);

        container(card)
            .width(Length::Fill)
            .height(Length::Fill)
            .center_x(Length::Fill)
            .center_y(Length::Fill)
            .padding(20)
            .into()
    }

    fn view_toolbar(&self, doc: &Document) -> Element<'_, Message> {
        let mut tool_row = row![].spacing(4).align_y(Alignment::Center);
        for t in Tool::ALL {
            let btn = if self.tool == t {
                button::suggested(t.label()).on_press(Message::SelectTool(t))
            } else {
                button::standard(t.label()).on_press(Message::SelectTool(t))
            };
            tool_row = tool_row.push(btn);
        }

        let mut style_row = row![].spacing(6).align_y(Alignment::Center);
        for sw in PALETTE {
            let selected = self.color == sw.color;
            let swatch_color = Color::from_rgb8(sw.color.r, sw.color.g, sw.color.b);
            let dot = container(Space::new().width(Length::Fixed(18.0)).height(Length::Fixed(18.0)))
                .style(move |_theme: &Theme| container::Style {
                    background: Some(swatch_color.into()),
                    border: cosmic::iced::Border {
                        color: if selected {
                            Color::from_rgb8(255, 255, 255)
                        } else {
                            Color::from_rgba8(128, 128, 128, 0.5)
                        },
                        width: if selected { 2.5 } else { 1.0 },
                        radius: 9.0.into(),
                    },
                    ..Default::default()
                });
            style_row = style_row.push(
                button::custom(dot)
                    .padding(2)
                    .on_press(Message::SelectColor(sw.color)),
            );
        }

        style_row = style_row.push(Space::new().width(Length::Fixed(10.0)));
        for sz in [StrokeSize::Small, StrokeSize::Medium, StrokeSize::Large] {
            let btn = if self.stroke == sz {
                button::suggested(sz.label()).on_press(Message::SelectStroke(sz))
            } else {
                button::standard(sz.label()).on_press(Message::SelectStroke(sz))
            };
            style_row = style_row.push(btn);
        }

        style_row = style_row.push(Space::new().width(Length::Fill));

        let undo_btn = if doc.can_undo() {
            button::standard("Undo").on_press(Message::Undo)
        } else {
            button::standard("Undo")
        };
        let redo_btn = if doc.can_redo() {
            button::standard("Redo").on_press(Message::Redo)
        } else {
            button::standard("Redo")
        };
        let clear_btn = if !doc.annotations().is_empty() {
            button::destructive("Clear").on_press(Message::ClearAnnotations)
        } else {
            button::standard("Clear")
        };

        style_row = style_row
            .push(undo_btn)
            .push(redo_btn)
            .push(clear_btn)
            .push(button::standard("Save As…").on_press(Message::BrowseSaveAs));

        column![tool_row, style_row]
            .spacing(6)
            .padding([8, 12])
            .width(Length::Fill)
            .into()
    }
}

/// Bottom layer: renders the flattened image inside the fitted viewport.
struct BaseImageCanvas {
    handle: iced_image::Handle,
    img_w: u32,
    img_h: u32,
}

impl canvas::Program<Message, Theme, cosmic::Renderer> for BaseImageCanvas {
    type State = ();

    fn draw(
        &self,
        _state: &Self::State,
        renderer: &cosmic::Renderer,
        _theme: &Theme,
        bounds: Rectangle,
        _cursor: mouse::Cursor,
    ) -> Vec<canvas::Geometry<cosmic::Renderer>> {
        let mut frame = canvas::Frame::new(renderer, bounds.size());
        let fit = ViewportFit::compute(self.img_w, self.img_h, bounds.width, bounds.height, 16.0);
        let img_rect = Rectangle {
            x: fit.offset_x,
            y: fit.offset_y,
            width: fit.draw_w,
            height: fit.draw_h,
        };
        frame.stroke_rectangle(
            IcedPoint::new(img_rect.x - 1.0, img_rect.y - 1.0),
            Size::new(img_rect.width + 2.0, img_rect.height + 2.0),
            canvas::Stroke::default()
                .with_color(Color::from_rgba(0.5, 0.5, 0.5, 0.45))
                .with_width(1.0),
        );
        frame.draw_image(img_rect, &self.handle);
        vec![frame.into_geometry()]
    }
}

/// Top layer (separate z-layer via `stack!`): captures pointer gestures and
/// draws live rubber-band vector previews strictly on top of the image.
struct OverlayCanvas {
    img_w: u32,
    img_h: u32,
    tool: Tool,
    color: RgbaColor,
    stroke: StrokeSize,
    gesture: ActiveGesture,
}

#[derive(Default)]
struct CanvasState {
    dragging: bool,
}

impl canvas::Program<Message, Theme, cosmic::Renderer> for OverlayCanvas {
    type State = CanvasState;

    fn update(
        &self,
        state: &mut Self::State,
        event: &canvas::Event,
        bounds: Rectangle,
        cursor: mouse::Cursor,
    ) -> Option<canvas::Action<Message>> {
        let fit = ViewportFit::compute(self.img_w, self.img_h, bounds.width, bounds.height, 16.0);

        match event {
            canvas::Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left)) => {
                let pos = cursor.position_in(bounds)?;
                if !fit.contains_view(pos.x, pos.y) {
                    return None;
                }
                let img_pt = fit.view_to_image(pos.x, pos.y, self.img_w, self.img_h);
                state.dragging = !matches!(self.tool, Tool::Step | Tool::Text);
                Some(canvas::Action::publish(Message::CanvasPress(img_pt)).and_capture())
            }
            canvas::Event::Mouse(mouse::Event::CursorMoved { .. }) => {
                if !state.dragging {
                    return None;
                }
                let pos = cursor.position_in(bounds)?;
                let img_pt = fit.view_to_image(pos.x, pos.y, self.img_w, self.img_h);
                Some(canvas::Action::publish(Message::CanvasMove(img_pt)).and_capture())
            }
            canvas::Event::Mouse(mouse::Event::ButtonReleased(mouse::Button::Left)) => {
                if !state.dragging {
                    return None;
                }
                state.dragging = false;
                let pos = cursor.position_in(bounds)?;
                let img_pt = fit.view_to_image(pos.x, pos.y, self.img_w, self.img_h);
                Some(canvas::Action::publish(Message::CanvasRelease(img_pt)).and_capture())
            }
            _ => None,
        }
    }

    fn draw(
        &self,
        _state: &Self::State,
        renderer: &cosmic::Renderer,
        _theme: &Theme,
        bounds: Rectangle,
        _cursor: mouse::Cursor,
    ) -> Vec<canvas::Geometry<cosmic::Renderer>> {
        let mut frame = canvas::Frame::new(renderer, bounds.size());
        let fit = ViewportFit::compute(self.img_w, self.img_h, bounds.width, bounds.height, 16.0);

        let img_rect = Rectangle {
            x: fit.offset_x,
            y: fit.offset_y,
            width: fit.draw_w,
            height: fit.draw_h,
        };

        // Live rubber-band preview while dragging or confirming crop/text
        let preview_color = if self.tool == Tool::Highlighter {
            Color::from_rgba8(self.color.r, self.color.g, self.color.b, 0.42)
        } else {
            Color::from_rgb8(self.color.r, self.color.g, self.color.b)
        };
        let stroke_w = (self.stroke.px() * fit.scale).max(1.5);

        match &self.gesture {
            ActiveGesture::Drag { start, current } => {
                let (x0, y0) = fit.image_to_view(*start);
                let (x1, y1) = fit.image_to_view(*current);
                let rx = x0.min(x1);
                let ry = y0.min(y1);
                let rw = (x1 - x0).abs();
                let rh = (y1 - y0).abs();

                match self.tool {
                    Tool::Arrow => {
                        let line = canvas::Path::line(IcedPoint::new(x0, y0), IcedPoint::new(x1, y1));
                        frame.stroke(
                            &line,
                            canvas::Stroke::default()
                                .with_color(preview_color)
                                .with_width(stroke_w),
                        );
                        let dx = x1 - x0;
                        let dy = y1 - y0;
                        let len = (dx * dx + dy * dy).sqrt();
                        if len > 4.0 {
                            let ux = dx / len;
                            let uy = dy / len;
                            let hl = (stroke_w * 3.8).max(10.0).min(len * 0.6);
                            let hw = hl * 0.45;
                            let head = canvas::Path::new(|b| {
                                b.move_to(IcedPoint::new(x1, y1));
                                b.line_to(IcedPoint::new(x1 - ux * hl - uy * hw, y1 - uy * hl + ux * hw));
                                b.line_to(IcedPoint::new(x1 - ux * hl + uy * hw, y1 - uy * hl - ux * hw));
                                b.close();
                            });
                            frame.fill(&head, preview_color);
                        }
                    }
                    Tool::Rect => {
                        frame.stroke_rectangle(
                            IcedPoint::new(rx, ry),
                            Size::new(rw, rh),
                            canvas::Stroke::default()
                                .with_color(preview_color)
                                .with_width(stroke_w),
                        );
                    }
                    Tool::Ellipse => {
                        let oval = canvas::Path::new(|b| {
                            let cx = rx + rw * 0.5;
                            let cy = ry + rh * 0.5;
                            let steps = 48;
                            for i in 0..=steps {
                                let a = (i as f32 / steps as f32) * std::f32::consts::TAU;
                                let px = cx + a.cos() * rw * 0.5;
                                let py = cy + a.sin() * rh * 0.5;
                                if i == 0 {
                                    b.move_to(IcedPoint::new(px, py));
                                } else {
                                    b.line_to(IcedPoint::new(px, py));
                                }
                            }
                            b.close();
                        });
                        frame.stroke(
                            &oval,
                            canvas::Stroke::default()
                                .with_color(preview_color)
                                .with_width(stroke_w),
                        );
                    }
                    Tool::Redact => {
                        frame.fill_rectangle(
                            IcedPoint::new(rx, ry),
                            Size::new(rw, rh),
                            Color::from_rgba(0.1, 0.1, 0.1, 0.55),
                        );
                        frame.stroke_rectangle(
                            IcedPoint::new(rx, ry),
                            Size::new(rw, rh),
                            canvas::Stroke::default()
                                .with_color(Color::WHITE)
                                .with_width(1.5),
                        );
                    }
                    Tool::Crop => {
                        draw_crop_overlay(&mut frame, img_rect, rx, ry, rw, rh);
                    }
                    _ => {}
                }
            }
            ActiveGesture::PendingCrop { start, end } => {
                let (x0, y0) = fit.image_to_view(*start);
                let (x1, y1) = fit.image_to_view(*end);
                draw_crop_overlay(
                    &mut frame,
                    img_rect,
                    x0.min(x1),
                    y0.min(y1),
                    (x1 - x0).abs(),
                    (y1 - y0).abs(),
                );
            }
            ActiveGesture::Freehand { points } if points.len() >= 2 => {
                let path = canvas::Path::new(|b| {
                    let (sx, sy) = fit.image_to_view(points[0]);
                    b.move_to(IcedPoint::new(sx, sy));
                    for p in &points[1..] {
                        let (vx, vy) = fit.image_to_view(*p);
                        b.line_to(IcedPoint::new(vx, vy));
                    }
                });
                let eff_w = if self.tool == Tool::Highlighter {
                    stroke_w * 3.4
                } else {
                    stroke_w
                };
                frame.stroke(
                    &path,
                    canvas::Stroke::default()
                        .with_color(preview_color)
                        .with_width(eff_w),
                );
            }
            ActiveGesture::PendingText { pos, .. } => {
                let (vx, vy) = fit.image_to_view(*pos);
                let marker = canvas::Path::circle(IcedPoint::new(vx, vy), 5.0);
                frame.fill(&marker, preview_color);
            }
            _ => {}
        }

        vec![frame.into_geometry()]
    }

    fn mouse_interaction(
        &self,
        _state: &Self::State,
        bounds: Rectangle,
        cursor: mouse::Cursor,
    ) -> mouse::Interaction {
        let fit = ViewportFit::compute(self.img_w, self.img_h, bounds.width, bounds.height, 16.0);
        if let Some(pos) = cursor.position_in(bounds) {
            if fit.contains_view(pos.x, pos.y) {
                return match self.tool {
                    Tool::Text => mouse::Interaction::Text,
                    _ => mouse::Interaction::Crosshair,
                };
            }
        }
        mouse::Interaction::default()
    }
}

fn draw_crop_overlay(
    frame: &mut canvas::Frame<cosmic::Renderer>,
    img_rect: Rectangle,
    rx: f32,
    ry: f32,
    rw: f32,
    rh: f32,
) {
    let dim = Color::from_rgba(0.0, 0.0, 0.0, 0.55);
    // Top, bottom, left, right dimmed bands outside crop rect
    let top_h = (ry - img_rect.y).max(0.0);
    if top_h > 0.0 {
        frame.fill_rectangle(
            IcedPoint::new(img_rect.x, img_rect.y),
            Size::new(img_rect.width, top_h),
            dim,
        );
    }
    let bot_y = ry + rh;
    let bot_h = (img_rect.y + img_rect.height - bot_y).max(0.0);
    if bot_h > 0.0 {
        frame.fill_rectangle(
            IcedPoint::new(img_rect.x, bot_y),
            Size::new(img_rect.width, bot_h),
            dim,
        );
    }
    let left_w = (rx - img_rect.x).max(0.0);
    if left_w > 0.0 {
        frame.fill_rectangle(IcedPoint::new(img_rect.x, ry), Size::new(left_w, rh), dim);
    }
    let right_x = rx + rw;
    let right_w = (img_rect.x + img_rect.width - right_x).max(0.0);
    if right_w > 0.0 {
        frame.fill_rectangle(IcedPoint::new(right_x, ry), Size::new(right_w, rh), dim);
    }
    frame.stroke_rectangle(
        IcedPoint::new(rx, ry),
        Size::new(rw, rh),
        canvas::Stroke::default()
            .with_color(Color::WHITE)
            .with_width(2.0),
    );
}

fn default_screenshot_filename() -> String {
    let secs = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0);
    format!("pengy-paint-{secs}.png")
}
