//! Headless raster renderer, mosaic redaction, crop, and image file I/O for
//! Pengy Paint. Produces pixel-identical output for both live display and PNG
//! clipboard/file export.

use std::io::Cursor;
use std::path::Path;
use std::sync::OnceLock;

use ab_glyph::{Font, FontVec, PxScale, ScaleFont};
use anyhow::{Context, Result, anyhow};
use image::{ImageFormat, RgbaImage};
use tiny_skia::{
    BlendMode, Color, FillRule, LineCap, LineJoin, Paint, PathBuilder, PixmapMut, Rect, Stroke,
    Transform,
};

use crate::model::{Annotation, Document, Point, RgbaColor, normalized_rect};

pub fn load_image_bytes(bytes: &[u8]) -> Result<RgbaImage> {
    let dyn_img = image::load_from_memory(bytes).context("decoding image from memory")?;
    Ok(dyn_img.to_rgba8())
}

pub fn load_image_file(path: &Path) -> Result<RgbaImage> {
    let dyn_img = image::open(path).with_context(|| format!("opening image {}", path.display()))?;
    Ok(dyn_img.to_rgba8())
}

pub fn encode_png(img: &RgbaImage) -> Result<Vec<u8>> {
    let mut out = Cursor::new(Vec::new());
    image::DynamicImage::ImageRgba8(img.clone())
        .write_to(&mut out, ImageFormat::Png)
        .context("encoding PNG")?;
    Ok(out.into_inner())
}

pub fn save_image(img: &RgbaImage, path: &Path) -> Result<()> {
    let format = ImageFormat::from_path(path).unwrap_or(ImageFormat::Png);
    let dyn_img = image::DynamicImage::ImageRgba8(img.clone());
    if format == ImageFormat::Jpeg {
        dyn_img
            .to_rgb8()
            .save_with_format(path, ImageFormat::Jpeg)
            .with_context(|| format!("saving JPEG {}", path.display()))?;
    } else {
        dyn_img
            .save_with_format(path, format)
            .with_context(|| format!("saving image {}", path.display()))?;
    }
    Ok(())
}

pub fn crop_image(img: &RgbaImage, x: u32, y: u32, w: u32, h: u32) -> Option<RgbaImage> {
    if w == 0 || h == 0 || x >= img.width() || y >= img.height() {
        return None;
    }
    let cw = w.min(img.width() - x);
    let ch = h.min(img.height() - y);
    if cw == 0 || ch == 0 {
        return None;
    }
    Some(image::imageops::crop_imm(img, x, y, cw, ch).to_image())
}

/// Flatten all annotations onto a clone of the document's base image.
pub fn flatten(doc: &Document) -> RgbaImage {
    let mut img = doc.base().clone();
    let w = img.width();
    let h = img.height();
    if w == 0 || h == 0 {
        return img;
    }

    for ann in doc.annotations() {
        match ann {
            Annotation::Redact {
                start,
                end,
                block_size,
            } => {
                let (rx, ry, rw, rh) = normalized_rect(*start, *end, w, h);
                apply_pixelate(&mut img, rx, ry, rw, rh, (*block_size).max(4));
            }
            Annotation::Text {
                pos,
                text,
                color,
                font_px,
            } => {
                draw_text(&mut img, *pos, text, *color, *font_px);
            }
            Annotation::StepBadge {
                pos,
                number,
                color,
                radius,
            } => {
                draw_step_badge(&mut img, *pos, *number, *color, *radius);
            }
            Annotation::FloodFill {
                x,
                y,
                color,
                tolerance,
            } => {
                apply_flood_fill(&mut img, *x, *y, *color, *tolerance);
            }
            vector => {
                draw_vector_on_rgba(&mut img, vector);
            }
        }
    }

    img
}

/// Destructive mosaic pixelation over `[x, y, w, h]`.
pub fn apply_pixelate(img: &mut RgbaImage, x: u32, y: u32, w: u32, h: u32, block: u32) {
    let iw = img.width();
    let ih = img.height();
    if w == 0 || h == 0 || x >= iw || y >= ih {
        return;
    }
    let x_end = (x + w).min(iw);
    let y_end = (y + h).min(ih);
    let step = block.max(2);

    let mut by = y;
    while by < y_end {
        let by_end = (by + step).min(y_end);
        let mut bx = x;
        while bx < x_end {
            let bx_end = (bx + step).min(x_end);
            let mut sum = [0u64; 4];
            let mut count = 0u64;
            for py in by..by_end {
                for px in bx..bx_end {
                    let p = img.get_pixel(px, py).0;
                    for i in 0..4 {
                        sum[i] += p[i] as u64;
                    }
                    count += 1;
                }
            }
            if count > 0 {
                let avg = image::Rgba([
                    (sum[0] / count) as u8,
                    (sum[1] / count) as u8,
                    (sum[2] / count) as u8,
                    (sum[3] / count) as u8,
                ]);
                for py in by..by_end {
                    for px in bx..bx_end {
                        img.put_pixel(px, py, avg);
                    }
                }
            }
            bx = bx_end;
        }
        by = by_end;
    }
}

/// Iterative 4-connected flood fill starting at `(start_x, start_y)` with per-channel tolerance.
/// Supports filling with `RgbaColor::TRANSPARENT` to clear regions to alpha=0.
pub fn apply_flood_fill(
    img: &mut RgbaImage,
    start_x: u32,
    start_y: u32,
    fill: RgbaColor,
    tolerance: u8,
) {
    let w = img.width();
    let h = img.height();
    if w == 0 || h == 0 || start_x >= w || start_y >= h {
        return;
    }
    let target = img.get_pixel(start_x, start_y).0;
    let rep = [fill.r, fill.g, fill.b, fill.a];
    if target == rep {
        return;
    }

    let tol = tolerance as i16;
    let matches = |px: [u8; 4]| -> bool {
        if target[3] == 0 && px[3] == 0 {
            return true;
        }
        (px[0] as i16 - target[0] as i16).abs() <= tol
            && (px[1] as i16 - target[1] as i16).abs() <= tol
            && (px[2] as i16 - target[2] as i16).abs() <= tol
            && (px[3] as i16 - target[3] as i16).abs() <= tol
    };

    let mut visited = vec![false; (w as usize) * (h as usize)];
    let mut stack: Vec<(u32, u32)> = Vec::with_capacity(2048);
    visited[(start_y as usize) * (w as usize) + (start_x as usize)] = true;
    stack.push((start_x, start_y));

    let rep_px = image::Rgba(rep);
    while let Some((cx, cy)) = stack.pop() {
        img.put_pixel(cx, cy, rep_px);
        let neighbors = [
            (cx > 0).then(|| (cx - 1, cy)),
            (cx + 1 < w).then(|| (cx + 1, cy)),
            (cy > 0).then(|| (cx, cy - 1)),
            (cy + 1 < h).then(|| (cx, cy + 1)),
        ];
        for (nx, ny) in neighbors.into_iter().flatten() {
            let idx = (ny as usize) * (w as usize) + (nx as usize);
            if !visited[idx] && matches(img.get_pixel(nx, ny).0) {
                visited[idx] = true;
                stack.push((nx, ny));
            }
        }
    }
}

fn premultiply_rgba(buf: &mut [u8]) {
    for px in buf.chunks_exact_mut(4) {
        let a = px[3] as u32;
        if a < 255 {
            px[0] = ((px[0] as u32 * a + 127) / 255) as u8;
            px[1] = ((px[1] as u32 * a + 127) / 255) as u8;
            px[2] = ((px[2] as u32 * a + 127) / 255) as u8;
        }
    }
}

fn unpremultiply_rgba(buf: &mut [u8]) {
    for px in buf.chunks_exact_mut(4) {
        let a = px[3] as u32;
        if a > 0 && a < 255 {
            px[0] = ((px[0] as u32 * 255 + a / 2) / a).min(255) as u8;
            px[1] = ((px[1] as u32 * 255 + a / 2) / a).min(255) as u8;
            px[2] = ((px[2] as u32 * 255 + a / 2) / a).min(255) as u8;
        }
    }
}

fn skia_paint(color: RgbaColor) -> Paint<'static> {
    let mut paint = Paint::default();
    if color.is_transparent() {
        paint.set_color(Color::from_rgba8(0, 0, 0, 255));
        paint.blend_mode = BlendMode::Clear;
    } else {
        paint.set_color(Color::from_rgba8(color.r, color.g, color.b, color.a));
    }
    paint.anti_alias = true;
    paint
}

fn draw_vector_on_rgba(img: &mut RgbaImage, ann: &Annotation) {
    let w = img.width();
    let h = img.height();
    let buf = img.as_mut();
    premultiply_rgba(buf);
    if let Some(mut pixmap) = PixmapMut::from_bytes(buf, w, h) {
        match ann {
            Annotation::Arrow {
                start,
                end,
                color,
                stroke,
            } => draw_arrow(&mut pixmap, *start, *end, *color, *stroke),
            Annotation::Rect {
                start,
                end,
                color,
                stroke,
            } => draw_rect(&mut pixmap, *start, *end, *color, *stroke),
            Annotation::Ellipse {
                start,
                end,
                color,
                stroke,
            } => draw_ellipse(&mut pixmap, *start, *end, *color, *stroke),
            Annotation::Freehand {
                points,
                color,
                stroke,
                highlighter,
            } => draw_freehand(&mut pixmap, points, *color, *stroke, *highlighter),
            _ => {}
        }
    }
    unpremultiply_rgba(buf);
}

fn draw_arrow(pixmap: &mut PixmapMut<'_>, start: Point, end: Point, color: RgbaColor, stroke_w: f32) {
    let dx = end.x - start.x;
    let dy = end.y - start.y;
    let len = (dx * dx + dy * dy).sqrt();
    if len < 2.0 {
        return;
    }
    let ux = dx / len;
    let uy = dy / len;
    let head_len = (stroke_w * 3.8).max(14.0).min(len * 0.6);
    let head_half_w = head_len * 0.45;
    let base_x = end.x - ux * head_len * 0.72;
    let base_y = end.y - uy * head_len * 0.72;

    let paint = skia_paint(color);

    // Shaft
    let mut pb = PathBuilder::new();
    pb.move_to(start.x, start.y);
    pb.line_to(base_x, base_y);
    if let Some(path) = pb.finish() {
        let stroke = Stroke {
            width: stroke_w,
            line_cap: LineCap::Round,
            line_join: LineJoin::Round,
            ..Stroke::default()
        };
        pixmap.stroke_path(&path, &paint, &stroke, Transform::identity(), None);
    }

    // Crisp filled arrowhead
    let px = -uy;
    let py = ux;
    let left_x = end.x - ux * head_len + px * head_half_w;
    let left_y = end.y - uy * head_len + py * head_half_w;
    let right_x = end.x - ux * head_len - px * head_half_w;
    let right_y = end.y - uy * head_len - py * head_half_w;

    let mut hb = PathBuilder::new();
    hb.move_to(end.x, end.y);
    hb.line_to(left_x, left_y);
    hb.line_to(base_x, base_y);
    hb.line_to(right_x, right_y);
    hb.close();
    if let Some(head) = hb.finish() {
        pixmap.fill_path(&head, &paint, FillRule::Winding, Transform::identity(), None);
    }
}

fn draw_rect(pixmap: &mut PixmapMut<'_>, start: Point, end: Point, color: RgbaColor, stroke_w: f32) {
    let x = start.x.min(end.x);
    let y = start.y.min(end.y);
    let w = (end.x - start.x).abs();
    let h = (end.y - start.y).abs();
    let Some(rect) = Rect::from_xywh(x, y, w, h) else {
        return;
    };
    let path = PathBuilder::from_rect(rect);
    let paint = skia_paint(color);
    let stroke = Stroke {
        width: stroke_w,
        line_join: LineJoin::Round,
        ..Stroke::default()
    };
    pixmap.stroke_path(&path, &paint, &stroke, Transform::identity(), None);
}

fn draw_ellipse(
    pixmap: &mut PixmapMut<'_>,
    start: Point,
    end: Point,
    color: RgbaColor,
    stroke_w: f32,
) {
    let x = start.x.min(end.x);
    let y = start.y.min(end.y);
    let w = (end.x - start.x).abs();
    let h = (end.y - start.y).abs();
    let Some(rect) = Rect::from_xywh(x, y, w, h) else {
        return;
    };
    let Some(path) = PathBuilder::from_oval(rect) else {
        return;
    };
    let paint = skia_paint(color);
    let stroke = Stroke {
        width: stroke_w,
        ..Stroke::default()
    };
    pixmap.stroke_path(&path, &paint, &stroke, Transform::identity(), None);
}

fn draw_freehand(
    pixmap: &mut PixmapMut<'_>,
    points: &[Point],
    color: RgbaColor,
    stroke_w: f32,
    highlighter: bool,
) {
    if points.is_empty() {
        return;
    }
    let eff_color = if color.is_transparent() {
        RgbaColor::TRANSPARENT
    } else if highlighter {
        color.with_alpha(105)
    } else {
        color
    };
    let eff_width = if highlighter { stroke_w * 3.4 } else { stroke_w };
    let paint = skia_paint(eff_color);

    if points.len() == 1 {
        if let Some(dot) = PathBuilder::from_circle(points[0].x, points[0].y, eff_width * 0.5) {
            pixmap.fill_path(&dot, &paint, FillRule::Winding, Transform::identity(), None);
        }
        return;
    }

    let mut pb = PathBuilder::new();
    pb.move_to(points[0].x, points[0].y);
    for p in &points[1..] {
        pb.line_to(p.x, p.y);
    }
    if let Some(path) = pb.finish() {
        let stroke = Stroke {
            width: eff_width,
            line_cap: LineCap::Round,
            line_join: LineJoin::Round,
            ..Stroke::default()
        };
        pixmap.stroke_path(&path, &paint, &stroke, Transform::identity(), None);
    }
}

fn draw_step_badge(img: &mut RgbaImage, pos: Point, number: u32, color: RgbaColor, radius: f32) {
    let w = img.width();
    let h = img.height();
    let buf = img.as_mut();
    premultiply_rgba(buf);
    if let Some(mut pixmap) = PixmapMut::from_bytes(buf, w, h) {
        // Outer white ring for contrast on any background
        if let Some(outer) = PathBuilder::from_circle(pos.x, pos.y, radius + 2.5) {
            pixmap.fill_path(
                &outer,
                &skia_paint(RgbaColor::rgb(255, 255, 255)),
                FillRule::Winding,
                Transform::identity(),
                None,
            );
        }
        if let Some(inner) = PathBuilder::from_circle(pos.x, pos.y, radius) {
            pixmap.fill_path(
                &inner,
                &skia_paint(color),
                FillRule::Winding,
                Transform::identity(),
                None,
            );
        }
    }
    unpremultiply_rgba(buf);

    // Contrasting text color (dark on yellow/white, white on everything else)
    let luma = (color.r as u32 * 299 + color.g as u32 * 587 + color.b as u32 * 114) / 1000;
    let text_color = if luma > 180 {
        RgbaColor::rgb(17, 24, 39)
    } else {
        RgbaColor::rgb(255, 255, 255)
    };
    let label = number.to_string();
    let font_px = radius * 1.25;
    let (tw, th) = measure_text(&label, font_px);
    let tx = pos.x - tw * 0.5;
    let ty = pos.y - th * 0.5;
    draw_text_raw(img, Point::new(tx, ty), &label, text_color, font_px);
}

fn system_font() -> Option<&'static FontVec> {
    static FONT: OnceLock<Option<FontVec>> = OnceLock::new();
    FONT.get_or_init(|| {
        const CANDIDATES: &[&str] = &[
            "/usr/share/fonts/fira/FiraSans-SemiBold.ttf",
            "/usr/share/fonts/fira/FiraSans-Bold.ttf",
            "/usr/share/fonts/fira/FiraSans-Regular.ttf",
            "/usr/share/fonts/TTF/DejaVuSans-Bold.ttf",
            "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
            "/usr/share/fonts/dejavu/DejaVuSans-Bold.ttf",
            "/usr/share/fonts/noto/NotoSans-Bold.ttf",
            "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf",
        ];
        for p in CANDIDATES {
            if let Ok(bytes) = std::fs::read(p) {
                if let Ok(font) = FontVec::try_from_vec(bytes) {
                    return Some(font);
                }
            }
        }
        None
    })
    .as_ref()
}

fn measure_text(text: &str, font_px: f32) -> (f32, f32) {
    if let Some(font) = system_font() {
        let scale = PxScale::from(font_px);
        let scaled = font.as_scaled(scale);
        let mut w = 0.0f32;
        for ch in text.chars() {
            w += scaled.h_advance(font.glyph_id(ch));
        }
        let h = scaled.ascent() - scaled.descent();
        return (w.max(1.0), h.max(font_px * 0.7));
    }
    let scale = (font_px / 8.0).max(1.0).round();
    (text.chars().count() as f32 * 6.0 * scale, 7.0 * scale)
}

fn draw_text(img: &mut RgbaImage, pos: Point, text: &str, color: RgbaColor, font_px: f32) {
    if text.trim().is_empty() {
        return;
    }
    if color.is_transparent() {
        draw_text_raw(img, pos, text, color, font_px);
        return;
    }
    // Subtle contrasting shadow for readability over bright or dark screenshots.
    let luma = (color.r as u32 * 299 + color.g as u32 * 587 + color.b as u32 * 114) / 1000;
    let shadow = if luma > 130 {
        RgbaColor { r: 0, g: 0, b: 0, a: 185 }
    } else {
        RgbaColor { r: 255, g: 255, b: 255, a: 195 }
    };
    let off = (font_px * 0.06).clamp(1.0, 3.0);
    for (dx, dy) in [(off, off), (-off * 0.5, off), (off, -off * 0.5)] {
        draw_text_raw(img, Point::new(pos.x + dx, pos.y + dy), text, shadow, font_px);
    }
    draw_text_raw(img, pos, text, color, font_px);
}

fn draw_text_raw(img: &mut RgbaImage, pos: Point, text: &str, color: RgbaColor, font_px: f32) {
    if let Some(font) = system_font() {
        let scale = PxScale::from(font_px);
        let scaled = font.as_scaled(scale);
        let mut cursor_x = pos.x;
        let baseline_y = pos.y + scaled.ascent();

        for ch in text.chars() {
            let gid = font.glyph_id(ch);
            let glyph = gid.with_scale_and_position(scale, ab_glyph::point(cursor_x, baseline_y));
            if let Some(outlined) = font.outline_glyph(glyph) {
                let bounds = outlined.px_bounds();
                outlined.draw(|gx, gy, cov| {
                    let px = bounds.min.x as i32 + gx as i32;
                    let py = bounds.min.y as i32 + gy as i32;
                    if px >= 0 && py >= 0 && (px as u32) < img.width() && (py as u32) < img.height()
                    {
                        if color.is_transparent() {
                            erase_pixel(img, px as u32, py as u32, cov.clamp(0.0, 1.0));
                        } else {
                            let alpha = (cov.clamp(0.0, 1.0) * (color.a as f32 / 255.0)).clamp(0.0, 1.0);
                            blend_pixel(img, px as u32, py as u32, color, alpha);
                        }
                    }
                });
            }
            cursor_x += scaled.h_advance(gid);
        }
        return;
    }

    // Crisp built-in 5x7 fallback bitmap font (used if no system TTF is installed).
    let scale = (font_px / 8.0).max(1.0).round() as i32;
    let mut cx = pos.x.round() as i32;
    let cy = pos.y.round() as i32;
    let alpha = color.a as f32 / 255.0;
    for ch in text.chars() {
        let bits = bitmap_glyph_5x7(ch);
        for (row_idx, row_bits) in bits.iter().enumerate() {
            for col in 0..5 {
                if (row_bits >> (4 - col)) & 1 == 1 {
                    for sy in 0..scale {
                        for sx in 0..scale {
                            let px = cx + col * scale + sx;
                            let py = cy + row_idx as i32 * scale + sy;
                            if px >= 0
                                && py >= 0
                                && (px as u32) < img.width()
                                && (py as u32) < img.height()
                            {
                                if color.is_transparent() {
                                    erase_pixel(img, px as u32, py as u32, 1.0);
                                } else {
                                    blend_pixel(img, px as u32, py as u32, color, alpha);
                                }
                            }
                        }
                    }
                }
            }
        }
        cx += 6 * scale;
    }
}

fn erase_pixel(img: &mut RgbaImage, x: u32, y: u32, coverage: f32) {
    if coverage <= 0.0 {
        return;
    }
    let dst = img.get_pixel(x, y).0;
    let keep = (1.0 - coverage.clamp(0.0, 1.0)).max(0.0);
    let a = (dst[3] as f32 * keep).round().clamp(0.0, 255.0) as u8;
    if a == 0 {
        img.put_pixel(x, y, image::Rgba([0, 0, 0, 0]));
    } else {
        img.put_pixel(x, y, image::Rgba([dst[0], dst[1], dst[2], a]));
    }
}

fn blend_pixel(img: &mut RgbaImage, x: u32, y: u32, src: RgbaColor, alpha: f32) {
    if alpha <= 0.0 {
        return;
    }
    let dst = img.get_pixel(x, y).0;
    let inv = 1.0 - alpha;
    let r = (src.r as f32 * alpha + dst[0] as f32 * inv).round().clamp(0.0, 255.0) as u8;
    let g = (src.g as f32 * alpha + dst[1] as f32 * inv).round().clamp(0.0, 255.0) as u8;
    let b = (src.b as f32 * alpha + dst[2] as f32 * inv).round().clamp(0.0, 255.0) as u8;
    let a = ((alpha * 255.0) + dst[3] as f32 * inv).round().clamp(0.0, 255.0) as u8;
    img.put_pixel(x, y, image::Rgba([r, g, b, a]));
}

fn bitmap_glyph_5x7(ch: char) -> [u8; 7] {
    match ch.to_ascii_uppercase() {
        '0' => [0x0E, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0E],
        '1' => [0x04, 0x0C, 0x04, 0x04, 0x04, 0x04, 0x0E],
        '2' => [0x0E, 0x11, 0x01, 0x02, 0x04, 0x08, 0x1F],
        '3' => [0x1F, 0x02, 0x04, 0x02, 0x01, 0x11, 0x0E],
        '4' => [0x02, 0x06, 0x0A, 0x12, 0x1F, 0x02, 0x02],
        '5' => [0x1F, 0x10, 0x1E, 0x01, 0x01, 0x11, 0x0E],
        '6' => [0x06, 0x08, 0x10, 0x1E, 0x11, 0x11, 0x0E],
        '7' => [0x1F, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08],
        '8' => [0x0E, 0x11, 0x11, 0x0E, 0x11, 0x11, 0x0E],
        '9' => [0x0E, 0x11, 0x11, 0x0F, 0x01, 0x02, 0x0C],
        'A' => [0x0E, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11],
        'B' => [0x1E, 0x11, 0x11, 0x1E, 0x11, 0x11, 0x1E],
        'C' => [0x0E, 0x11, 0x10, 0x10, 0x10, 0x11, 0x0E],
        'D' => [0x1C, 0x12, 0x11, 0x11, 0x11, 0x12, 0x1C],
        'E' => [0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x1F],
        'F' => [0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x10],
        'G' => [0x0E, 0x11, 0x10, 0x17, 0x11, 0x11, 0x0F],
        'H' => [0x11, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11],
        'I' => [0x0E, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0E],
        'J' => [0x07, 0x02, 0x02, 0x02, 0x02, 0x12, 0x0C],
        'K' => [0x11, 0x12, 0x14, 0x18, 0x14, 0x12, 0x11],
        'L' => [0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x1F],
        'M' => [0x11, 0x1B, 0x15, 0x15, 0x11, 0x11, 0x11],
        'N' => [0x11, 0x19, 0x15, 0x13, 0x11, 0x11, 0x11],
        'O' => [0x0E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E],
        'P' => [0x1E, 0x11, 0x11, 0x1E, 0x10, 0x10, 0x10],
        'Q' => [0x0E, 0x11, 0x11, 0x11, 0x15, 0x12, 0x0D],
        'R' => [0x1E, 0x11, 0x11, 0x1E, 0x14, 0x12, 0x11],
        'S' => [0x0F, 0x10, 0x10, 0x0E, 0x01, 0x01, 0x1E],
        'T' => [0x1F, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04],
        'U' => [0x11, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E],
        'V' => [0x11, 0x11, 0x11, 0x11, 0x11, 0x0A, 0x04],
        'W' => [0x11, 0x11, 0x11, 0x15, 0x15, 0x1B, 0x11],
        'X' => [0x11, 0x11, 0x0A, 0x04, 0x0A, 0x11, 0x11],
        'Y' => [0x11, 0x11, 0x0A, 0x04, 0x04, 0x04, 0x04],
        'Z' => [0x1F, 0x01, 0x02, 0x04, 0x08, 0x10, 0x1F],
        '-' => [0x00, 0x00, 0x00, 0x1F, 0x00, 0x00, 0x00],
        '.' => [0x00, 0x00, 0x00, 0x00, 0x00, 0x0C, 0x0C],
        '!' => [0x04, 0x04, 0x04, 0x04, 0x04, 0x00, 0x04],
        '?' => [0x0E, 0x11, 0x01, 0x02, 0x04, 0x00, 0x04],
        ':' => [0x00, 0x0C, 0x0C, 0x00, 0x0C, 0x0C, 0x00],
        ' ' => [0x00; 7],
        _ => [0x0E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E],
    }
}

/// Parse `X,Y,W,H` rectangle argument for CLI `--crop` / `--redact`.
pub fn parse_rect_arg(s: &str) -> Result<(u32, u32, u32, u32)> {
    let parts: Vec<&str> = s.split(',').map(str::trim).collect();
    if parts.len() != 4 {
        return Err(anyhow!("expected X,Y,W,H (got {s:?})"));
    }
    Ok((
        parts[0].parse()?,
        parts[1].parse()?,
        parts[2].parse()?,
        parts[3].parse()?,
    ))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::{PALETTE, ViewportFit};

    #[test]
    fn flatten_draws_all_annotation_kinds_and_roundtrips_png() {
        let mut doc = Document::blank(320, 200, RgbaColor::rgb(30, 41, 59));
        doc.push_annotation(Annotation::Arrow {
            start: Point::new(20.0, 20.0),
            end: Point::new(140.0, 90.0),
            color: PALETTE[0].color,
            stroke: 5.0,
        });
        doc.push_annotation(Annotation::Rect {
            start: Point::new(160.0, 20.0),
            end: Point::new(280.0, 90.0),
            color: PALETTE[3].color,
            stroke: 4.0,
        });
        doc.push_annotation(Annotation::Ellipse {
            start: Point::new(20.0, 110.0),
            end: Point::new(120.0, 180.0),
            color: PALETTE[4].color,
            stroke: 4.0,
        });
        doc.push_annotation(Annotation::Freehand {
            points: vec![Point::new(140.0, 130.0), Point::new(200.0, 160.0)],
            color: PALETTE[2].color,
            stroke: 5.0,
            highlighter: true,
        });
        doc.push_annotation(Annotation::StepBadge {
            pos: Point::new(260.0, 150.0),
            number: 1,
            color: PALETTE[0].color,
            radius: 18.0,
        });
        doc.push_annotation(Annotation::Text {
            pos: Point::new(30.0, 140.0),
            text: "Bug here!".into(),
            color: RgbaColor::rgb(255, 255, 255),
            font_px: 24.0,
        });

        let flat = flatten(&doc);
        assert_eq!(flat.dimensions(), (320, 200));
        // Arrow tip should be red
        let tip = flat.get_pixel(138, 89).0;
        assert!(tip[0] > 180, "expected red arrow pixels, got {tip:?}");
        // Step badge center/ring should be drawn
        let badge = flat.get_pixel(260, 134).0;
        assert!(badge[0] > 180, "expected badge pixels, got {badge:?}");

        let png = encode_png(&flat).unwrap();
        let decoded = load_image_bytes(&png).unwrap();
        assert_eq!(decoded.dimensions(), (320, 200));
    }

    #[test]
    fn pixelate_redact_destroys_checkerboard_detail() {
        let mut img = RgbaImage::new(64, 64);
        for y in 0..64 {
            for x in 0..64 {
                let v = if (x + y) % 2 == 0 { 255 } else { 0 };
                img.put_pixel(x, y, image::Rgba([v, v, v, 255]));
            }
        }
        let mut doc = Document::from_image(img);
        doc.push_annotation(Annotation::Redact {
            start: Point::new(8.0, 8.0),
            end: Point::new(40.0, 40.0),
            block_size: 16,
        });
        let flat = flatten(&doc);
        // Inside redacted region, neighboring pixels in the same 16x16 block are identical mid-gray.
        let p1 = flat.get_pixel(10, 10).0;
        let p2 = flat.get_pixel(11, 10).0;
        assert_eq!(p1, p2);
        assert!((120..=135).contains(&p1[0]), "expected averaged gray, got {p1:?}");
        // Outside redacted region, checkerboard is preserved.
        assert_ne!(flat.get_pixel(0, 0).0, flat.get_pixel(1, 0).0);
    }

    #[test]
    fn crop_and_undo_redo_restore_exact_dimensions() {
        let mut doc = Document::blank(200, 100, RgbaColor::rgb(10, 20, 30));
        assert!(doc.apply_crop(20, 10, 80, 50));
        assert_eq!((doc.width(), doc.height()), (80, 50));
        assert!(doc.can_undo());
        assert!(doc.undo());
        assert_eq!((doc.width(), doc.height()), (200, 100));
        assert!(doc.redo());
        assert_eq!((doc.width(), doc.height()), (80, 50));
    }

    #[test]
    fn short_arrow_does_not_panic() {
        let mut doc = Document::blank(64, 64, RgbaColor::rgb(20, 20, 20));
        for len in [1.0f32, 2.5, 5.0, 10.0, 20.0] {
            doc.push_annotation(Annotation::Arrow {
                start: Point::new(10.0, 10.0),
                end: Point::new(10.0 + len, 10.0),
                color: PALETTE[0].color,
                stroke: 5.5,
            });
        }
        let flat = flatten(&doc);
        assert_eq!(flat.dimensions(), (64, 64));
    }

    #[test]
    fn viewport_fit_maps_coordinates_roundtrip() {
        let fit = ViewportFit::compute(1920, 1080, 960.0, 600.0, 16.0);
        let p = Point::new(960.0, 540.0);
        let (vx, vy) = fit.image_to_view(p);
        let back = fit.view_to_image(vx, vy, 1920, 1080);
        assert!((back.x - p.x).abs() < 0.5 && (back.y - p.y).abs() < 0.5);
    }

    #[test]
    fn viewport_fit_with_zoom_and_pan_roundtrips() {
        let fit = ViewportFit::compute_with_zoom(1280, 720, 900.0, 600.0, 16.0, 3.0, -120.0, 85.0);
        let p = Point::new(400.0, 300.0);
        let (vx, vy) = fit.image_to_view(p);
        let back = fit.view_to_image(vx, vy, 1280, 720);
        assert!((back.x - p.x).abs() < 0.5 && (back.y - p.y).abs() < 0.5);
    }

    #[test]
    fn flood_fill_fills_enclosed_region_and_respects_boundary() {
        let mut doc = Document::blank(64, 64, RgbaColor::rgb(255, 255, 255));
        doc.push_annotation(Annotation::Rect {
            start: Point::new(10.0, 10.0),
            end: Point::new(50.0, 50.0),
            color: RgbaColor::rgb(0, 0, 0),
            stroke: 4.0,
        });
        doc.push_annotation(Annotation::FloodFill {
            x: 30,
            y: 30,
            color: RgbaColor::rgb(59, 130, 246),
            tolerance: 24,
        });
        let flat = flatten(&doc);
        assert_eq!(flat.get_pixel(30, 30).0, [59, 130, 246, 255]);
        // Outside the box remains white
        assert_eq!(flat.get_pixel(2, 2).0, [255, 255, 255, 255]);
    }

    #[test]
    fn flood_fill_and_pen_with_transparent_clear_alpha() {
        let mut doc = Document::blank(64, 64, RgbaColor::rgb(240, 240, 240));
        doc.push_annotation(Annotation::Rect {
            start: Point::new(12.0, 12.0),
            end: Point::new(52.0, 52.0),
            color: RgbaColor::rgb(20, 20, 20),
            stroke: 4.0,
        });
        // Fill exterior with Transparent
        doc.push_annotation(Annotation::FloodFill {
            x: 2,
            y: 2,
            color: RgbaColor::TRANSPARENT,
            tolerance: 24,
        });
        // Erase a transparent stroke inside the box
        doc.push_annotation(Annotation::Freehand {
            points: vec![Point::new(25.0, 32.0), Point::new(40.0, 32.0)],
            color: RgbaColor::TRANSPARENT,
            stroke: 6.0,
            highlighter: false,
        });
        let flat = flatten(&doc);
        assert_eq!(flat.get_pixel(2, 2).0[3], 0, "exterior should be transparent");
        assert_eq!(flat.get_pixel(32, 32).0[3], 0, "erased stroke should be transparent");
        assert_eq!(flat.get_pixel(20, 20).0[3], 255, "untouched interior remains opaque");
    }
}
