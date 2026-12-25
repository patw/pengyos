//! Core document model, tools, annotations, undo/redo history, and viewport
//! coordinate mapping for Pengy Paint.

use image::RgbaImage;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Tool {
    Arrow,
    Rect,
    Ellipse,
    Pen,
    Highlighter,
    Fill,
    Text,
    Redact,
    Step,
    Crop,
    Pan,
}

impl Tool {
    pub const ALL: [Tool; 11] = [
        Tool::Arrow,
        Tool::Rect,
        Tool::Ellipse,
        Tool::Pen,
        Tool::Highlighter,
        Tool::Fill,
        Tool::Text,
        Tool::Redact,
        Tool::Step,
        Tool::Crop,
        Tool::Pan,
    ];

    pub fn label(self) -> &'static str {
        match self {
            Tool::Arrow => "Arrow",
            Tool::Rect => "Box",
            Tool::Ellipse => "Circle",
            Tool::Pen => "Pen",
            Tool::Highlighter => "Highlight",
            Tool::Fill => "Flood Fill",
            Tool::Text => "Text",
            Tool::Redact => "Redact",
            Tool::Step => "1-2-3 Step",
            Tool::Crop => "Crop",
            Tool::Pan => "Pan",
        }
    }

    pub fn shortcut(self) -> &'static str {
        match self {
            Tool::Arrow => "1",
            Tool::Rect => "2",
            Tool::Ellipse => "3",
            Tool::Pen => "4",
            Tool::Highlighter => "5",
            Tool::Fill => "6",
            Tool::Text => "7",
            Tool::Redact => "8",
            Tool::Step => "9",
            Tool::Crop => "0",
            Tool::Pan => "H",
        }
    }

    pub fn hint(self) -> &'static str {
        match self {
            Tool::Arrow => "Drag to draw an arrow",
            Tool::Rect => "Drag to draw a rectangle",
            Tool::Ellipse => "Drag to draw an ellipse",
            Tool::Pen => "Drag to sketch freehand (use Transparent swatch to erase)",
            Tool::Highlighter => "Drag to highlight with translucent ink",
            Tool::Fill => "Click a region to flood-fill (use Transparent swatch to knock out background)",
            Tool::Text => "Click anywhere on the image to place a text label",
            Tool::Redact => "Drag a box to pixelate sensitive text or areas",
            Tool::Step => "Click to drop numbered callout badges (1, 2, 3…)",
            Tool::Crop => "Drag a region, then press Enter or click Apply Crop",
            Tool::Pan => "Drag to pan around a zoomed image (scroll wheel zooms; middle/right-drag pans anytime)",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct RgbaColor {
    pub r: u8,
    pub g: u8,
    pub b: u8,
    pub a: u8,
}

impl RgbaColor {
    pub const TRANSPARENT: Self = Self { r: 0, g: 0, b: 0, a: 0 };

    pub const fn rgb(r: u8, g: u8, b: u8) -> Self {
        Self { r, g, b, a: 255 }
    }

    pub const fn with_alpha(self, a: u8) -> Self {
        Self { a, ..self }
    }

    pub const fn is_transparent(self) -> bool {
        self.a == 0
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct ColorSwatch {
    pub name: &'static str,
    pub color: RgbaColor,
}

pub const PALETTE: [ColorSwatch; 9] = [
    ColorSwatch { name: "Red", color: RgbaColor::rgb(239, 68, 68) },
    ColorSwatch { name: "Orange", color: RgbaColor::rgb(249, 115, 22) },
    ColorSwatch { name: "Yellow", color: RgbaColor::rgb(250, 204, 21) },
    ColorSwatch { name: "Green", color: RgbaColor::rgb(34, 197, 94) },
    ColorSwatch { name: "Blue", color: RgbaColor::rgb(59, 130, 246) },
    ColorSwatch { name: "Purple", color: RgbaColor::rgb(168, 85, 247) },
    ColorSwatch { name: "White", color: RgbaColor::rgb(255, 255, 255) },
    ColorSwatch { name: "Black", color: RgbaColor::rgb(17, 24, 39) },
    ColorSwatch { name: "Transparent", color: RgbaColor::TRANSPARENT },
];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StrokeSize {
    Small,
    Medium,
    Large,
}

impl StrokeSize {
    pub fn label(self) -> &'static str {
        match self {
            StrokeSize::Small => "S",
            StrokeSize::Medium => "M",
            StrokeSize::Large => "L",
        }
    }

    pub fn px(self) -> f32 {
        match self {
            StrokeSize::Small => 3.0,
            StrokeSize::Medium => 5.5,
            StrokeSize::Large => 10.0,
        }
    }

    pub fn font_px(self) -> f32 {
        match self {
            StrokeSize::Small => 20.0,
            StrokeSize::Medium => 30.0,
            StrokeSize::Large => 44.0,
        }
    }

    pub fn badge_radius(self) -> f32 {
        match self {
            StrokeSize::Small => 14.0,
            StrokeSize::Medium => 19.0,
            StrokeSize::Large => 26.0,
        }
    }

    pub fn redact_block(self) -> u32 {
        match self {
            StrokeSize::Small => 10,
            StrokeSize::Medium => 16,
            StrokeSize::Large => 24,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Point {
    pub x: f32,
    pub y: f32,
}

impl Point {
    pub const fn new(x: f32, y: f32) -> Self {
        Self { x, y }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub enum Annotation {
    Arrow {
        start: Point,
        end: Point,
        color: RgbaColor,
        stroke: f32,
    },
    Rect {
        start: Point,
        end: Point,
        color: RgbaColor,
        stroke: f32,
    },
    Ellipse {
        start: Point,
        end: Point,
        color: RgbaColor,
        stroke: f32,
    },
    Freehand {
        points: Vec<Point>,
        color: RgbaColor,
        stroke: f32,
        highlighter: bool,
    },
    Redact {
        start: Point,
        end: Point,
        block_size: u32,
    },
    Text {
        pos: Point,
        text: String,
        color: RgbaColor,
        font_px: f32,
    },
    StepBadge {
        pos: Point,
        number: u32,
        color: RgbaColor,
        radius: f32,
    },
    FloodFill {
        x: u32,
        y: u32,
        color: RgbaColor,
        tolerance: u8,
    },
}

#[derive(Clone)]
struct Snapshot {
    base: RgbaImage,
    annotations: Vec<Annotation>,
}

/// Editable image document with full undo/redo snapshots (including crop).
pub struct Document {
    base: RgbaImage,
    annotations: Vec<Annotation>,
    undo_stack: Vec<Snapshot>,
    redo_stack: Vec<Snapshot>,
    dirty: bool,
}

const MAX_UNDO: usize = 50;

impl Document {
    pub fn from_image(base: RgbaImage) -> Self {
        Self {
            base,
            annotations: Vec::new(),
            undo_stack: Vec::new(),
            redo_stack: Vec::new(),
            dirty: false,
        }
    }

    pub fn blank(width: u32, height: u32, bg: RgbaColor) -> Self {
        let mut img = RgbaImage::new(width.max(1), height.max(1));
        for p in img.pixels_mut() {
            *p = image::Rgba([bg.r, bg.g, bg.b, bg.a]);
        }
        Self::from_image(img)
    }

    pub fn width(&self) -> u32 {
        self.base.width()
    }

    pub fn height(&self) -> u32 {
        self.base.height()
    }

    pub fn base(&self) -> &RgbaImage {
        &self.base
    }

    pub fn annotations(&self) -> &[Annotation] {
        &self.annotations
    }

    pub fn is_dirty(&self) -> bool {
        self.dirty
    }

    pub fn mark_saved(&mut self) {
        self.dirty = false;
    }

    pub fn can_undo(&self) -> bool {
        !self.undo_stack.is_empty()
    }

    pub fn can_redo(&self) -> bool {
        !self.redo_stack.is_empty()
    }

    pub fn next_step_number(&self) -> u32 {
        self.annotations
            .iter()
            .filter_map(|a| match a {
                Annotation::StepBadge { number, .. } => Some(*number),
                _ => None,
            })
            .max()
            .unwrap_or(0)
            + 1
    }

    fn push_undo(&mut self) {
        if self.undo_stack.len() >= MAX_UNDO {
            self.undo_stack.remove(0);
        }
        self.undo_stack.push(Snapshot {
            base: self.base.clone(),
            annotations: self.annotations.clone(),
        });
        self.redo_stack.clear();
        self.dirty = true;
    }

    pub fn push_annotation(&mut self, ann: Annotation) {
        self.push_undo();
        self.annotations.push(ann);
    }

    pub fn clear_annotations(&mut self) {
        if self.annotations.is_empty() {
            return;
        }
        self.push_undo();
        self.annotations.clear();
    }

    /// Flatten current annotations onto the base image and crop to `[x, y, w, h]`.
    pub fn apply_crop(&mut self, x: u32, y: u32, w: u32, h: u32) -> bool {
        let Some(cropped) = crate::render::crop_image(&crate::render::flatten(self), x, y, w, h)
        else {
            return false;
        };
        self.push_undo();
        self.base = cropped;
        self.annotations.clear();
        true
    }

    pub fn undo(&mut self) -> bool {
        let Some(prev) = self.undo_stack.pop() else {
            return false;
        };
        self.redo_stack.push(Snapshot {
            base: std::mem::replace(&mut self.base, prev.base),
            annotations: std::mem::replace(&mut self.annotations, prev.annotations),
        });
        self.dirty = true;
        true
    }

    pub fn redo(&mut self) -> bool {
        let Some(next) = self.redo_stack.pop() else {
            return false;
        };
        self.undo_stack.push(Snapshot {
            base: std::mem::replace(&mut self.base, next.base),
            annotations: std::mem::replace(&mut self.annotations, next.annotations),
        });
        self.dirty = true;
        true
    }
}

/// Fitted image rectangle inside a canvas viewport, used for exact mouse-to-pixel
/// coordinate conversion and live preview drawing.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ViewportFit {
    pub offset_x: f32,
    pub offset_y: f32,
    pub draw_w: f32,
    pub draw_h: f32,
    pub scale: f32,
}

impl ViewportFit {
    /// Fit an `(img_w, img_h)` image into a `(view_w, view_h)` viewport with
    /// padding, centered, never upscaling tiny images beyond 4× at 100% zoom.
    pub fn compute(img_w: u32, img_h: u32, view_w: f32, view_h: f32, pad: f32) -> Self {
        Self::compute_with_zoom(img_w, img_h, view_w, view_h, pad, 1.0, 0.0, 0.0)
    }

    /// Compute viewport fit with interactive zoom multiplier (`zoom = 1.0` fits
    /// the viewport) and view-space pan offset `(pan_x, pan_y)`.
    pub fn compute_with_zoom(
        img_w: u32,
        img_h: u32,
        view_w: f32,
        view_h: f32,
        pad: f32,
        zoom: f32,
        pan_x: f32,
        pan_y: f32,
    ) -> Self {
        let avail_w = (view_w - pad * 2.0).max(1.0);
        let avail_h = (view_h - pad * 2.0).max(1.0);
        let iw = (img_w.max(1)) as f32;
        let ih = (img_h.max(1)) as f32;
        let base_scale = (avail_w / iw).min(avail_h / ih).min(4.0).max(0.01);
        let scale = (base_scale * zoom.clamp(0.25, 16.0)).clamp(0.02, 32.0);
        let draw_w = iw * scale;
        let draw_h = ih * scale;
        let offset_x = (view_w - draw_w) * 0.5 + pan_x;
        let offset_y = (view_h - draw_h) * 0.5 + pan_y;
        Self {
            offset_x,
            offset_y,
            draw_w,
            draw_h,
            scale,
        }
    }

    pub fn view_to_image(&self, vx: f32, vy: f32, img_w: u32, img_h: u32) -> Point {
        let ix = ((vx - self.offset_x) / self.scale).clamp(0.0, img_w as f32);
        let iy = ((vy - self.offset_y) / self.scale).clamp(0.0, img_h as f32);
        Point::new(ix, iy)
    }

    pub fn image_to_view(&self, p: Point) -> (f32, f32) {
        (self.offset_x + p.x * self.scale, self.offset_y + p.y * self.scale)
    }

    pub fn contains_view(&self, vx: f32, vy: f32) -> bool {
        vx >= self.offset_x
            && vx <= self.offset_x + self.draw_w
            && vy >= self.offset_y
            && vy <= self.offset_y + self.draw_h
    }
}

/// Normalize two drag endpoints into `(x, y, w, h)` clamped to image bounds.
pub fn normalized_rect(start: Point, end: Point, img_w: u32, img_h: u32) -> (u32, u32, u32, u32) {
    let x0 = start.x.min(end.x).clamp(0.0, img_w as f32).floor() as u32;
    let y0 = start.y.min(end.y).clamp(0.0, img_h as f32).floor() as u32;
    let x1 = start.x.max(end.x).clamp(0.0, img_w as f32).ceil() as u32;
    let y1 = start.y.max(end.y).clamp(0.0, img_h as f32).ceil() as u32;
    (x0, y0, x1.saturating_sub(x0), y1.saturating_sub(y0))
}
