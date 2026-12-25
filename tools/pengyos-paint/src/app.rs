//! Native COSMIC GUI for Pengy Paint (`pengyos-paint`).
//!
//! Fast screenshot-to-clipboard markup & lightweight image editor:
//! - Capture directly via XDG Screenshot portal (`ashpd`)
//! - Paste PNG from Wayland clipboard (`Ctrl+V`) or open any PNG/JPG/WebP
//! - Left vertical icon toolbar: Arrow, Box, Circle, Pen, Highlighter, Flood Fill,
//!   Text, Redact, 1-2-3 Step, Crop, and Pan
//! - 8 solid colors + Transparent swatch (erases / flood-fills to alpha 0 over a checkerboard)
//! - Smooth cursor-anchored zoom (scroll wheel, `Ctrl +/-/0`, footer buttons) and pan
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
use cosmic::iced::{
    Alignment, Color, Event, Length, Point as IcedPoint, Rectangle, Size, Subscription, clipboard,
    event,
};
use cosmic::widget::{button, column, container, divider, icon, row, text, tooltip};
use cosmic::{Action, Application, Element, Theme};

use crate::model::{
    Annotation, Document, PALETTE, Point, RgbaColor, StrokeSize, Tool, ViewportFit,
    normalized_rect,
};
use crate::render;

pub const APP_ID: &str = "io.catbee.pengyos.Paint";

const CANVAS_PAD: f32 = 16.0;
const MIN_ZOOM: f32 = 0.25;
const MAX_ZOOM: f32 = 16.0;
const FLOOD_FILL_TOLERANCE: u8 = 24;

// Crisp 24x24 symbolic SVG tool icons embedded directly (zero theme dependency).
const SVG_ARROW: &[u8] = br##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M5 19L19 5M19 5H10M19 5V14" fill="none" stroke="#fff" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"/></svg>"##;
const SVG_RECT: &[u8] = br##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><rect x="4" y="5" width="16" height="14" rx="2" fill="none" stroke="#fff" stroke-width="2.2"/></svg>"##;
const SVG_ELLIPSE: &[u8] = br##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><circle cx="12" cy="12" r="8" fill="none" stroke="#fff" stroke-width="2.2"/></svg>"##;
const SVG_PEN: &[u8] = br##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M4 20l4.5-1.2L19.5 7.8a2.1 2.1 0 0 0-3-3L5.5 15.8L4 20z" fill="none" stroke="#fff" stroke-width="2" stroke-linejoin="round"/><path d="M14.5 6.5l3 3" stroke="#fff" stroke-width="2"/></svg>"##;
const SVG_HIGHLIGHT: &[u8] = br##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M15 4l5 5-9 9H6v-5l9-9z" fill="none" stroke="#fff" stroke-width="2" stroke-linejoin="round"/><path d="M4 20h16" stroke="#fff" stroke-width="2.4" stroke-linecap="round"/></svg>"##;
const SVG_FILL: &[u8] = br##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M3 13l7-7 7 7-7 7-7-7z" fill="none" stroke="#fff" stroke-width="2" stroke-linejoin="round"/><path d="M8 4l2 2" stroke="#fff" stroke-width="2" stroke-linecap="round"/><path d="M19 14c0 0 2.5 2.7 2.5 4.2a2.5 2.5 0 1 1-5 0C16.5 16.7 19 14 19 14z" fill="#fff"/></svg>"##;
const SVG_TEXT: &[u8] = br##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M5 6h14M12 6v13M9 19h6" fill="none" stroke="#fff" stroke-width="2.3" stroke-linecap="round"/></svg>"##;
const SVG_REDACT: &[u8] = br##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><rect x="4" y="4" width="5" height="5" fill="#fff"/><rect x="14" y="4" width="6" height="5" fill="#fff" fill-opacity="0.45"/><rect x="9" y="9" width="5" height="6" fill="#fff"/><rect x="4" y="15" width="5" height="5" fill="#fff" fill-opacity="0.45"/><rect x="14" y="15" width="6" height="5" fill="#fff"/><rect x="4" y="4" width="16" height="16" fill="none" stroke="#fff" stroke-width="1.5"/></svg>"##;
const SVG_STEP: &[u8] = br##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><circle cx="12" cy="12" r="9" fill="none" stroke="#fff" stroke-width="2.1"/><path d="M10.5 9.5L12.5 8v8M10.5 16h4" fill="none" stroke="#fff" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg>"##;
const SVG_CROP: &[u8] = br##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M7 3v14h14M3 7h14v14" fill="none" stroke="#fff" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"/></svg>"##;
const SVG_PAN: &[u8] = br##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M12 3v18M3 12h18M12 3l-3 3M12 3l3 3M12 21l-3-3M12 21l3-3M3 12l3-3M3 12l3 3M21 12l-3-3M21 12l-3 3" fill="none" stroke="#fff" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg>"##;
const SVG_UNDO: &[u8] = br##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M9 14L4 9l5-5" fill="none" stroke="#fff" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"/><path d="M4 9h10.5a5.5 5.5 0 0 1 0 11H11" fill="none" stroke="#fff" stroke-width="2.2" stroke-linecap="round"/></svg>"##;
const SVG_REDO: &[u8] = br##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M15 14l5-5-5-5" fill="none" stroke="#fff" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"/><path d="M20 9H9.5a5.5 5.5 0 0 0 0 11H13" fill="none" stroke="#fff" stroke-width="2.2" stroke-linecap="round"/></svg>"##;
const SVG_CLEAR: &[u8] = br##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M4 7h16M9 7V4h6v3M7 7l1 13h8l1-13" fill="none" stroke="#fff" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"/></svg>"##;
const SVG_SAVE_AS: &[u8] = br##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M5 4h11l3 3v13H5V4z" fill="none" stroke="#fff" stroke-width="2" stroke-linejoin="round"/><path d="M8 4v6h7V4M8 20v-6h8v6" fill="none" stroke="#fff" stroke-width="1.8"/></svg>"##;
const SVG_CHECKER_SWATCH: &[u8] = br##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 18 18"><rect width="18" height="18" rx="9" fill="#e5e7eb"/><clipPath id="c"><circle cx="9" cy="9" r="9"/></clipPath><g clip-path="url(#c)" fill="#9ca3af"><rect x="0" y="0" width="6" height="6"/><rect x="12" y="0" width="6" height="6"/><rect x="6" y="6" width="6" height="6"/><rect x="0" y="12" width="6" height="6"/><rect x="12" y="12" width="6" height="6"/></g></svg>"##;

fn tool_svg(t: Tool) -> &'static [u8] {
    match t {
        Tool::Arrow => SVG_ARROW,
        Tool::Rect => SVG_RECT,
        Tool::Ellipse => SVG_ELLIPSE,
        Tool::Pen => SVG_PEN,
        Tool::Highlighter => SVG_HIGHLIGHT,
        Tool::Fill => SVG_FILL,
        Tool::Text => SVG_TEXT,
        Tool::Redact => SVG_REDACT,
        Tool::Step => SVG_STEP,
        Tool::Crop => SVG_CROP,
        Tool::Pan => SVG_PAN,
    }
}

fn sym_icon(bytes: &'static [u8], size: u16) -> Element<'static, Message> {
    icon::icon(icon::from_svg_bytes(bytes).symbolic(true))
        .size(size)
        .into()
}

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
        .size(Size::new(1120.0, 740.0))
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
    NewTransparentCanvas,

    // Tool & style
    SelectTool(Tool),
    SelectColor(RgbaColor),
    SelectStroke(StrokeSize),
    Undo,
    Redo,
    ClearAnnotations,

    // Zoom & pan
    ZoomIn,
    ZoomOut,
    ZoomReset,
    CanvasWheelZoom {
        factor: f32,
        cursor_x: f32,
        cursor_y: f32,
        view_w: f32,
        view_h: f32,
    },
    CanvasPan {
        dx: f32,
        dy: f32,
        view_w: f32,
        view_h: f32,
    },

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

    zoom: f32,
    pan_x: f32,
    pan_y: f32,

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
            zoom: 1.0,
            pan_x: 0.0,
            pan_y: 0.0,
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
                            "Copied {}×{} PNG ({kb} KiB) to clipboard",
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
            Message::NewTransparentCanvas => {
                self.set_document(Document::blank(1280, 720, RgbaColor::TRANSPARENT), None);
                self.status = "Created transparent 1280×720 canvas".into();
                Task::none()
            }
            Message::SelectTool(t) => {
                self.tool = t;
                self.gesture = ActiveGesture::None;
                self.status = format!("{}: {}", t.label(), t.hint());
                Task::none()
            }
            Message::SelectColor(c) => {
                self.color = c;
                if c.is_transparent() {
                    self.status = "Selected Transparent — Pen, Shapes, and Fill erase to alpha 0".into();
                }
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
            Message::ZoomIn => {
                self.zoom = (self.zoom * 1.25).clamp(MIN_ZOOM, MAX_ZOOM);
                self.status = format!("Zoom: {}%", (self.zoom * 100.0).round() as u32);
                Task::none()
            }
            Message::ZoomOut => {
                self.zoom = (self.zoom / 1.25).clamp(MIN_ZOOM, MAX_ZOOM);
                if self.zoom <= 1.01 {
                    self.pan_x = 0.0;
                    self.pan_y = 0.0;
                }
                self.status = format!("Zoom: {}%", (self.zoom * 100.0).round() as u32);
                Task::none()
            }
            Message::ZoomReset => {
                self.zoom = 1.0;
                self.pan_x = 0.0;
                self.pan_y = 0.0;
                self.status = "Zoom reset to Fit (100%)".into();
                Task::none()
            }
            Message::CanvasWheelZoom {
                factor,
                cursor_x,
                cursor_y,
                view_w,
                view_h,
            } => {
                if let Some(doc) = &self.doc {
                    let old_fit = ViewportFit::compute_with_zoom(
                        doc.width(),
                        doc.height(),
                        view_w,
                        view_h,
                        CANVAS_PAD,
                        self.zoom,
                        self.pan_x,
                        self.pan_y,
                    );
                    let new_zoom = (self.zoom * factor).clamp(MIN_ZOOM, MAX_ZOOM);
                    if (new_zoom - self.zoom).abs() > 0.0001 {
                        // Anchor zoom at the cursor so the pixel under the pointer stays put.
                        let ix = (cursor_x - old_fit.offset_x) / old_fit.scale;
                        let iy = (cursor_y - old_fit.offset_y) / old_fit.scale;
                        let unpanned_new = ViewportFit::compute_with_zoom(
                            doc.width(),
                            doc.height(),
                            view_w,
                            view_h,
                            CANVAS_PAD,
                            new_zoom,
                            0.0,
                            0.0,
                        );
                        self.zoom = new_zoom;
                        if new_zoom <= 1.0 {
                            self.pan_x = 0.0;
                            self.pan_y = 0.0;
                        } else {
                            self.pan_x = cursor_x - (unpanned_new.offset_x + ix * unpanned_new.scale);
                            self.pan_y = cursor_y - (unpanned_new.offset_y + iy * unpanned_new.scale);
                            self.clamp_pan(doc.width(), doc.height(), view_w, view_h);
                        }
                    }
                }
                Task::none()
            }
            Message::CanvasPan {
                dx,
                dy,
                view_w,
                view_h,
            } => {
                if let Some(doc) = &self.doc {
                    self.pan_x += dx;
                    self.pan_y += dy;
                    self.clamp_pan(doc.width(), doc.height(), view_w, view_h);
                }
                Task::none()
            }
            Message::CanvasPress(pt) => {
                if self.doc.is_none() {
                    return Task::none();
                }
                self.error.clear();
                match self.tool {
                    Tool::Pan => Task::none(),
                    Tool::Fill => {
                        if let Some(doc) = &mut self.doc {
                            let x = (pt.x.floor() as u32).min(doc.width().saturating_sub(1));
                            let y = (pt.y.floor() as u32).min(doc.height().saturating_sub(1));
                            doc.push_annotation(Annotation::FloodFill {
                                x,
                                y,
                                color: self.color,
                                tolerance: FLOOD_FILL_TOLERANCE,
                            });
                            self.rebuild_handle();
                            self.status = if self.color.is_transparent() {
                                format!("Flood-filled region to transparent at ({x}, {y})")
                            } else {
                                format!("Flood-filled region at ({x}, {y})")
                            };
                        }
                        Task::none()
                    }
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
                            if dx * dx + dy * dy >= 2.25 {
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
                        if dx < 2.0 && dy < 2.0 {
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
                            self.zoom = 1.0;
                            self.pan_x = 0.0;
                            self.pan_y = 0.0;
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
            let left_bar = self.view_left_toolbar(doc);
            let base_el = canvas(BaseImageCanvas {
                handle: handle.clone(),
                img_w: doc.width(),
                img_h: doc.height(),
                zoom: self.zoom,
                pan_x: self.pan_x,
                pan_y: self.pan_y,
            })
            .width(Length::Fill)
            .height(Length::Fill);

            let overlay_el = canvas(OverlayCanvas {
                img_w: doc.width(),
                img_h: doc.height(),
                zoom: self.zoom,
                pan_x: self.pan_x,
                pan_y: self.pan_y,
                tool: self.tool,
                color: self.color,
                stroke: self.stroke,
                gesture: self.gesture.clone(),
            })
            .width(Length::Fill)
            .height(Length::Fill);

            let canvas_el = container(
                stack![base_el, overlay_el]
                    .width(Length::Fill)
                    .height(Length::Fill),
            )
            .width(Length::Fill)
            .height(Length::Fill)
            .clip(true);

            let mut canvas_col = column![].spacing(0).width(Length::Fill).height(Length::Fill);

            // Contextual bar for Text input or Pending Crop confirmation
            match &self.gesture {
                ActiveGesture::PendingText { value, .. } => {
                    canvas_col = canvas_col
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
                    canvas_col = canvas_col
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

            canvas_col = canvas_col.push(canvas_el);

            row![left_bar, divider::vertical::default(), canvas_col]
                .width(Length::Fill)
                .height(Length::Fill)
                .into()
        } else {
            self.view_empty_state()
        };

        let footer_text = if !self.error.is_empty() {
            format!("Error: {}", self.error)
        } else if !self.status.is_empty() {
            self.status.clone()
        } else if self.doc.is_some() {
            "Scroll to zoom · Middle/Right-drag or H to pan · Ctrl+C copy PNG · Ctrl+Z undo".into()
        } else {
            "Take a screenshot, paste from clipboard (Ctrl+V), or open an image to edit".into()
        };

        let mut footer = row![text(footer_text).size(11).width(Length::Fill)]
            .spacing(6)
            .padding([5, 12])
            .align_y(Alignment::Center);

        if self.doc.is_some() {
            let pct = (self.zoom * 100.0).round() as u32;
            footer = footer
                .push(button::standard("−").on_press(Message::ZoomOut))
                .push(button::standard(format!("{pct}%")).on_press(Message::ZoomReset))
                .push(button::standard("+").on_press(Message::ZoomIn))
                .push(button::standard("Fit").on_press(Message::ZoomReset));
        }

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
        self.zoom = 1.0;
        self.pan_x = 0.0;
        self.pan_y = 0.0;
        self.error.clear();
        self.rebuild_handle();
    }

    fn clamp_pan(&mut self, img_w: u32, img_h: u32, view_w: f32, view_h: f32) {
        let fit = ViewportFit::compute_with_zoom(
            img_w,
            img_h,
            view_w,
            view_h,
            CANVAS_PAD,
            self.zoom,
            0.0,
            0.0,
        );
        let max_x = ((fit.draw_w * 0.5) + view_w * 0.35).max(80.0);
        let max_y = ((fit.draw_h * 0.5) + view_h * 0.35).max(80.0);
        self.pan_x = self.pan_x.clamp(-max_x, max_x);
        self.pan_y = self.pan_y.clamp(-max_y, max_y);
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
                    "+" | "=" => return self.update(Message::ZoomIn),
                    "-" => return self.update(Message::ZoomOut),
                    "0" => return self.update(Message::ZoomReset),
                    _ => {}
                }
            }
            return Task::none();
        }

        if !typing_text && self.doc.is_some() {
            if let Key::Character(c) = &key {
                match c.to_ascii_lowercase().as_str() {
                    "1" => return self.update(Message::SelectTool(Tool::Arrow)),
                    "2" => return self.update(Message::SelectTool(Tool::Rect)),
                    "3" => return self.update(Message::SelectTool(Tool::Ellipse)),
                    "4" => return self.update(Message::SelectTool(Tool::Pen)),
                    "5" => return self.update(Message::SelectTool(Tool::Highlighter)),
                    "6" | "b" | "g" => return self.update(Message::SelectTool(Tool::Fill)),
                    "7" | "t" => return self.update(Message::SelectTool(Tool::Text)),
                    "8" => return self.update(Message::SelectTool(Tool::Redact)),
                    "9" => return self.update(Message::SelectTool(Tool::Step)),
                    "0" => return self.update(Message::SelectTool(Tool::Crop)),
                    "h" => return self.update(Message::SelectTool(Tool::Pan)),
                    "+" | "=" => return self.update(Message::ZoomIn),
                    "-" => return self.update(Message::ZoomOut),
                    _ => {}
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
                    "Fast screenshot markup and image editor. Capture a region, paste from \
                     your clipboard, flood-fill or erase to transparency, zoom in to touch up, \
                     and press Ctrl+C to paste anywhere."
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
                    button::standard("Blank White").on_press(Message::NewBlankCanvas),
                    button::standard("Transparent").on_press(Message::NewTransparentCanvas),
                ]
                .spacing(10),
            ]
            .spacing(14)
            .padding(24)
            .align_x(Alignment::Center),
        )
        .max_width(520)
        .class(cosmic::theme::Container::Card);

        container(card)
            .width(Length::Fill)
            .height(Length::Fill)
            .center_x(Length::Fill)
            .center_y(Length::Fill)
            .padding(20)
            .into()
    }

    fn icon_tool_btn<'a>(
        &self,
        svg: &'static [u8],
        tip: String,
        active: bool,
        destructive: bool,
        msg: Option<Message>,
    ) -> Element<'a, Message> {
        let inner = container(sym_icon(svg, 18))
            .width(Length::Fixed(34.0))
            .height(Length::Fixed(32.0))
            .center_x(Length::Fixed(34.0))
            .center_y(Length::Fixed(32.0));

        let mut btn = button::custom(inner).padding(0);
        btn = if active {
            btn.class(cosmic::theme::Button::Suggested)
        } else if destructive {
            btn.class(cosmic::theme::Button::Destructive)
        } else {
            btn.class(cosmic::theme::Button::Standard)
        };
        if let Some(m) = msg {
            btn = btn.on_press(m);
        }
        tooltip::tooltip(btn, text(tip).size(12), tooltip::Position::Right).into()
    }

    fn view_left_toolbar(&self, doc: &Document) -> Element<'_, Message> {
        let mut col = column![text("TOOLS").size(10)]
            .spacing(6)
            .padding([10, 8])
            .width(Length::Fixed(96.0))
            .align_x(Alignment::Center);

        // 2-column compact icon grid for all 11 tools
        for pair in Tool::ALL.chunks(2) {
            let mut r = row![].spacing(6).align_y(Alignment::Center);
            for &t in pair {
                let tip = format!("{} ({})", t.label(), t.shortcut());
                r = r.push(self.icon_tool_btn(
                    tool_svg(t),
                    tip,
                    self.tool == t,
                    false,
                    Some(Message::SelectTool(t)),
                ));
            }
            col = col.push(r);
        }

        col = col.push(divider::horizontal::default()).push(text("SIZE").size(10));

        // Compact S / M / L stroke size selector
        let mut size_row = row![].spacing(4).align_y(Alignment::Center);
        for sz in [StrokeSize::Small, StrokeSize::Medium, StrokeSize::Large] {
            let lbl = container(text(sz.label()).size(11))
                .width(Length::Fixed(22.0))
                .height(Length::Fixed(24.0))
                .center_x(Length::Fixed(22.0))
                .center_y(Length::Fixed(24.0));
            let btn = button::custom(lbl)
                .padding(0)
                .class(if self.stroke == sz {
                    cosmic::theme::Button::Suggested
                } else {
                    cosmic::theme::Button::Standard
                })
                .on_press(Message::SelectStroke(sz));
            size_row = size_row.push(btn);
        }
        col = col.push(size_row);

        col = col.push(divider::horizontal::default()).push(text("COLOR").size(10));

        // 3x3 color palette (8 solid colors + Transparent checkerboard swatch)
        for chunk in PALETTE.chunks(3) {
            let mut r = row![].spacing(5).align_y(Alignment::Center);
            for sw in chunk {
                let selected = self.color == sw.color;
                let swatch_el: Element<'_, Message> = if sw.color.is_transparent() {
                    let checker = icon::icon(icon::from_svg_bytes(SVG_CHECKER_SWATCH)).size(18);
                    container(checker)
                        .width(Length::Fixed(20.0))
                        .height(Length::Fixed(20.0))
                        .center_x(Length::Fixed(20.0))
                        .center_y(Length::Fixed(20.0))
                        .style(move |_theme: &Theme| container::Style {
                            border: cosmic::iced::Border {
                                color: if selected {
                                    Color::from_rgb8(56, 189, 248)
                                } else {
                                    Color::from_rgba8(140, 140, 140, 0.7)
                                },
                                width: if selected { 2.5 } else { 1.0 },
                                radius: 10.0.into(),
                            },
                            ..Default::default()
                        })
                        .into()
                } else {
                    let swatch_color = Color::from_rgb8(sw.color.r, sw.color.g, sw.color.b);
                    container(Space::new().width(Length::Fixed(18.0)).height(Length::Fixed(18.0)))
                        .style(move |_theme: &Theme| container::Style {
                            background: Some(swatch_color.into()),
                            border: cosmic::iced::Border {
                                color: if selected {
                                    Color::from_rgb8(56, 189, 248)
                                } else {
                                    Color::from_rgba8(128, 128, 128, 0.55)
                                },
                                width: if selected { 2.5 } else { 1.0 },
                                radius: 9.0.into(),
                            },
                            ..Default::default()
                        })
                        .into()
                };
                let tip = if sw.color.is_transparent() {
                    "Transparent (Erase / Alpha 0)".to_string()
                } else {
                    sw.name.to_string()
                };
                let btn = button::custom(swatch_el)
                    .padding(1)
                    .on_press(Message::SelectColor(sw.color));
                r = r.push(tooltip::tooltip(btn, text(tip).size(12), tooltip::Position::Right));
            }
            col = col.push(r);
        }

        col = col.push(divider::horizontal::default()).push(text("EDIT").size(10));

        // 2x2 action icons: Undo, Redo, Clear, Save As
        let edit_row1 = row![
            self.icon_tool_btn(
                SVG_UNDO,
                "Undo (Ctrl+Z)".into(),
                false,
                false,
                doc.can_undo().then_some(Message::Undo),
            ),
            self.icon_tool_btn(
                SVG_REDO,
                "Redo (Ctrl+Y)".into(),
                false,
                false,
                doc.can_redo().then_some(Message::Redo),
            ),
        ]
        .spacing(6);

        let edit_row2 = row![
            self.icon_tool_btn(
                SVG_CLEAR,
                "Clear Annotations".into(),
                false,
                !doc.annotations().is_empty(),
                (!doc.annotations().is_empty()).then_some(Message::ClearAnnotations),
            ),
            self.icon_tool_btn(
                SVG_SAVE_AS,
                "Save As… (Ctrl+Shift+S)".into(),
                false,
                false,
                Some(Message::BrowseSaveAs),
            ),
        ]
        .spacing(6);

        col = col.push(edit_row1).push(edit_row2);

        container(col)
            .height(Length::Fill)
            .class(cosmic::theme::Container::Background)
            .into()
    }
}

/// Bottom layer: renders the transparency checkerboard and flattened image at current zoom/pan.
struct BaseImageCanvas {
    handle: iced_image::Handle,
    img_w: u32,
    img_h: u32,
    zoom: f32,
    pan_x: f32,
    pan_y: f32,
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
        let fit = ViewportFit::compute_with_zoom(
            self.img_w,
            self.img_h,
            bounds.width,
            bounds.height,
            CANVAS_PAD,
            self.zoom,
            self.pan_x,
            self.pan_y,
        );
        let img_rect = Rectangle {
            x: fit.offset_x,
            y: fit.offset_y,
            width: fit.draw_w,
            height: fit.draw_h,
        };

        // Draw transparency checkerboard clipped to visible intersection of img_rect & bounds
        let vis_x0 = img_rect.x.max(0.0);
        let vis_y0 = img_rect.y.max(0.0);
        let vis_x1 = (img_rect.x + img_rect.width).min(bounds.width);
        let vis_y1 = (img_rect.y + img_rect.height).min(bounds.height);
        if vis_x1 > vis_x0 && vis_y1 > vis_y0 {
            let light = Color::from_rgb8(216, 222, 228);
            let dark = Color::from_rgb8(174, 182, 192);
            frame.fill_rectangle(
                IcedPoint::new(vis_x0, vis_y0),
                Size::new(vis_x1 - vis_x0, vis_y1 - vis_y0),
                light,
            );
            let cell = 12.0f32;
            let start_col = ((vis_x0 - img_rect.x) / cell).floor().max(0.0) as i32;
            let end_col = ((vis_x1 - img_rect.x) / cell).ceil().max(0.0) as i32;
            let start_row = ((vis_y0 - img_rect.y) / cell).floor().max(0.0) as i32;
            let end_row = ((vis_y1 - img_rect.y) / cell).ceil().max(0.0) as i32;
            for r in start_row..end_row {
                for c in start_col..end_col {
                    if (r + c) & 1 == 1 {
                        let x0 = (img_rect.x + c as f32 * cell).max(vis_x0);
                        let y0 = (img_rect.y + r as f32 * cell).max(vis_y0);
                        let x1 = (img_rect.x + (c + 1) as f32 * cell).min(vis_x1);
                        let y1 = (img_rect.y + (r + 1) as f32 * cell).min(vis_y1);
                        if x1 > x0 && y1 > y0 {
                            frame.fill_rectangle(
                                IcedPoint::new(x0, y0),
                                Size::new(x1 - x0, y1 - y0),
                                dark,
                            );
                        }
                    }
                }
            }
        }

        frame.draw_image(img_rect, &self.handle);
        frame.stroke_rectangle(
            IcedPoint::new(img_rect.x - 1.0, img_rect.y - 1.0),
            Size::new(img_rect.width + 2.0, img_rect.height + 2.0),
            canvas::Stroke::default()
                .with_color(Color::from_rgba(0.5, 0.5, 0.5, 0.5))
                .with_width(1.0),
        );
        vec![frame.into_geometry()]
    }
}

/// Top layer (separate z-layer via `stack!`): captures pointer gestures, wheel zoom,
/// middle/right/hand panning, and draws live rubber-band vector previews on top.
struct OverlayCanvas {
    img_w: u32,
    img_h: u32,
    zoom: f32,
    pan_x: f32,
    pan_y: f32,
    tool: Tool,
    color: RgbaColor,
    stroke: StrokeSize,
    gesture: ActiveGesture,
}

#[derive(Default)]
struct CanvasState {
    dragging: bool,
    panning: bool,
    last_pan_pos: Option<IcedPoint>,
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
        let fit = ViewportFit::compute_with_zoom(
            self.img_w,
            self.img_h,
            bounds.width,
            bounds.height,
            CANVAS_PAD,
            self.zoom,
            self.pan_x,
            self.pan_y,
        );

        match event {
            canvas::Event::Mouse(mouse::Event::WheelScrolled { delta }) => {
                let pos = cursor.position_in(bounds)?;
                let dy = match delta {
                    mouse::ScrollDelta::Lines { y, .. } => *y,
                    mouse::ScrollDelta::Pixels { y, .. } => *y / 60.0,
                };
                if dy.abs() < 0.001 {
                    return None;
                }
                let factor = if dy > 0.0 { 1.2 } else { 1.0 / 1.2 };
                Some(
                    canvas::Action::publish(Message::CanvasWheelZoom {
                        factor,
                        cursor_x: pos.x,
                        cursor_y: pos.y,
                        view_w: bounds.width,
                        view_h: bounds.height,
                    })
                    .and_capture(),
                )
            }
            canvas::Event::Mouse(mouse::Event::ButtonPressed(
                mouse::Button::Middle | mouse::Button::Right,
            )) => {
                let pos = cursor.position_in(bounds)?;
                state.panning = true;
                state.last_pan_pos = Some(pos);
                Some(canvas::Action::capture())
            }
            canvas::Event::Mouse(mouse::Event::ButtonReleased(
                mouse::Button::Middle | mouse::Button::Right,
            )) => {
                if state.panning {
                    state.panning = false;
                    state.last_pan_pos = None;
                    return Some(canvas::Action::capture());
                }
                None
            }
            canvas::Event::Mouse(mouse::Event::ButtonPressed(mouse::Button::Left)) => {
                let pos = cursor.position_in(bounds)?;
                if self.tool == Tool::Pan {
                    state.panning = true;
                    state.last_pan_pos = Some(pos);
                    return Some(canvas::Action::capture());
                }
                if !fit.contains_view(pos.x, pos.y) {
                    return None;
                }
                let img_pt = fit.view_to_image(pos.x, pos.y, self.img_w, self.img_h);
                state.dragging = !matches!(self.tool, Tool::Step | Tool::Text | Tool::Fill);
                Some(canvas::Action::publish(Message::CanvasPress(img_pt)).and_capture())
            }
            canvas::Event::Mouse(mouse::Event::CursorMoved { .. }) => {
                if state.panning {
                    let pos = cursor.position_in(bounds)?;
                    let prev = state.last_pan_pos.replace(pos);
                    if let Some(p0) = prev {
                        let dx = pos.x - p0.x;
                        let dy = pos.y - p0.y;
                        if dx.abs() > 0.01 || dy.abs() > 0.01 {
                            return Some(
                                canvas::Action::publish(Message::CanvasPan {
                                    dx,
                                    dy,
                                    view_w: bounds.width,
                                    view_h: bounds.height,
                                })
                                .and_capture(),
                            );
                        }
                    }
                    return Some(canvas::Action::capture());
                }
                if !state.dragging {
                    return None;
                }
                let pos = cursor.position_in(bounds)?;
                let img_pt = fit.view_to_image(pos.x, pos.y, self.img_w, self.img_h);
                Some(canvas::Action::publish(Message::CanvasMove(img_pt)).and_capture())
            }
            canvas::Event::Mouse(mouse::Event::ButtonReleased(mouse::Button::Left)) => {
                if state.panning {
                    state.panning = false;
                    state.last_pan_pos = None;
                    return Some(canvas::Action::capture());
                }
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
        let fit = ViewportFit::compute_with_zoom(
            self.img_w,
            self.img_h,
            bounds.width,
            bounds.height,
            CANVAS_PAD,
            self.zoom,
            self.pan_x,
            self.pan_y,
        );

        let img_rect = Rectangle {
            x: fit.offset_x,
            y: fit.offset_y,
            width: fit.draw_w,
            height: fit.draw_h,
        };

        // Live rubber-band preview while dragging or confirming crop/text
        let preview_color = if self.color.is_transparent() {
            Color::from_rgba(0.22, 0.86, 0.98, 0.80)
        } else if self.tool == Tool::Highlighter {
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
                                b.line_to(IcedPoint::new(
                                    x1 - ux * hl - uy * hw,
                                    y1 - uy * hl + ux * hw,
                                ));
                                b.line_to(IcedPoint::new(
                                    x1 - ux * hl + uy * hw,
                                    y1 - uy * hl - ux * hw,
                                ));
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
        state: &Self::State,
        bounds: Rectangle,
        cursor: mouse::Cursor,
    ) -> mouse::Interaction {
        if state.panning {
            return mouse::Interaction::Grabbing;
        }
        let fit = ViewportFit::compute_with_zoom(
            self.img_w,
            self.img_h,
            bounds.width,
            bounds.height,
            CANVAS_PAD,
            self.zoom,
            self.pan_x,
            self.pan_y,
        );
        if let Some(pos) = cursor.position_in(bounds) {
            if self.tool == Tool::Pan {
                return mouse::Interaction::Grab;
            }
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
