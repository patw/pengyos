//! Pure-Rust PE32/PE32+ application icon extractor (zero external crates).
//!
//! Reads `RT_GROUP_ICON` (14) and `RT_ICON` (3) from a Windows `.exe` or `.dll`
//! resource section, picks the highest-resolution icon, and writes a standard
//! `.png` file suitable for XDG `.desktop` entries (handles both embedded PNG
//! Vista+ icons and classic 32-bit/24-bit DIB bitmaps).

use std::collections::HashMap;
use std::fs;
use std::path::Path;

const PNG_MAGIC: &[u8; 8] = b"\x89PNG\r\n\x1a\n";
const RT_ICON: u32 = 3;
const RT_GROUP_ICON: u32 = 14;

#[derive(Clone, Copy)]
struct Section {
    vaddr: u32,
    vsize: u32,
    rptr: u32,
    rsize: u32,
}

fn r16(b: &[u8], off: usize) -> Option<u16> {
    let s = b.get(off..off + 2)?;
    Some(u16::from_le_bytes([s[0], s[1]]))
}

fn r32(b: &[u8], off: usize) -> Option<u32> {
    let s = b.get(off..off + 4)?;
    Some(u32::from_le_bytes([s[0], s[1], s[2], s[3]]))
}

fn rva_to_off(sections: &[Section], rva: u32) -> Option<usize> {
    for s in sections {
        let span = s.vsize.max(s.rsize);
        if rva >= s.vaddr && rva < s.vaddr.saturating_add(span) {
            let delta = rva - s.vaddr;
            if delta < s.rsize {
                return Some((s.rptr + delta) as usize);
            }
        }
    }
    None
}

/// Extract the best icon from a Windows PE executable and write it as a PNG to `out_png`.
pub fn extract_pe_icon_to_png(exe_path: &Path, out_png: &Path) -> Result<(), String> {
    let data = fs::read(exe_path).map_err(|e| format!("read {}: {e}", exe_path.display()))?;
    let png = extract_pe_icon_png_bytes(&data).ok_or_else(|| "no extractable PE icon".to_string())?;
    if let Some(parent) = out_png.parent() {
        fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    fs::write(out_png, &png).map_err(|e| format!("write {}: {e}", out_png.display()))
}

/// Parse PE bytes and return PNG bytes for the largest/best icon resource.
pub fn extract_pe_icon_png_bytes(data: &[u8]) -> Option<Vec<u8>> {
    if data.get(0..2) != Some(b"MZ") {
        return None;
    }
    let pe_off = r32(data, 0x3c)? as usize;
    if data.get(pe_off..pe_off + 4) != Some(b"PE\0\0") {
        return None;
    }
    let n_sec = r16(data, pe_off + 6)? as usize;
    let opt_sz = r16(data, pe_off + 20)? as usize;
    let opt_off = pe_off + 24;
    let magic = r16(data, opt_off)?;
    // Resource table data directory is index 2 (each entry is 8 bytes).
    let dd_base = match magic {
        0x10b => opt_off + 96,  // PE32
        0x20b => opt_off + 112, // PE32+
        _ => return None,
    };
    let rsrc_rva = r32(data, dd_base + 2 * 8)?;
    if rsrc_rva == 0 {
        return None;
    }

    let sec_off = opt_off + opt_sz;
    let mut sections = Vec::with_capacity(n_sec);
    for i in 0..n_sec {
        let s = sec_off + i * 40;
        let vsize = r32(data, s + 8)?;
        let vaddr = r32(data, s + 12)?;
        let rsize = r32(data, s + 16)?;
        let rptr = r32(data, s + 20)?;
        sections.push(Section {
            vaddr,
            vsize,
            rptr,
            rsize,
        });
    }

    let rsrc_base = rva_to_off(&sections, rsrc_rva)?;

    // Walk level 1 (resource types).
    let mut icon_dir: Option<usize> = None;
    let mut group_dir: Option<usize> = None;
    for (id, off, is_dir) in dir_entries(data, rsrc_base, 0)? {
        if !is_dir {
            continue;
        }
        if id == RT_ICON {
            icon_dir = Some(off);
        } else if id == RT_GROUP_ICON {
            group_dir = Some(off);
        }
    }
    let icon_dir = icon_dir?;

    // Collect all RT_ICON leaf payloads by integer ID.
    let mut icons: HashMap<u16, &[u8]> = HashMap::new();
    for (id, name_off, is_dir) in dir_entries(data, rsrc_base, icon_dir)? {
        if !is_dir {
            continue;
        }
        if let Some(payload) = first_leaf_bytes(data, &sections, rsrc_base, name_off) {
            icons.insert(id as u16, payload);
        }
    }
    if icons.is_empty() {
        return None;
    }

    // Prefer the best entry from the first RT_GROUP_ICON; fall back to largest RT_ICON.
    let mut best_payload: Option<&[u8]> = None;
    if let Some(gdir) = group_dir {
        if let Some((_, first_group_off, true)) = dir_entries(data, rsrc_base, gdir)?.into_iter().next() {
            if let Some(grp) = first_leaf_bytes(data, &sections, rsrc_base, first_group_off) {
                if grp.len() >= 6 {
                    let count = r16(grp, 4).unwrap_or(0) as usize;
                    let mut best_score: u64 = 0;
                    for i in 0..count {
                        let e = 6 + i * 14;
                        if e + 14 > grp.len() {
                            break;
                        }
                        let w = match grp[e] {
                            0 => 256u64,
                            v => v as u64,
                        };
                        let h = match grp[e + 1] {
                            0 => 256u64,
                            v => v as u64,
                        };
                        let bpp = r16(grp, e + 6).unwrap_or(0) as u64;
                        let nid = r16(grp, e + 12).unwrap_or(0);
                        if let Some(&payload) = icons.get(&nid) {
                            let is_png = payload.starts_with(PNG_MAGIC) as u64;
                            let score = (w * h) * 1000 + bpp * 10 + is_png;
                            if score > best_score {
                                best_score = score;
                                best_payload = Some(payload);
                            }
                        }
                    }
                }
            }
        }
    }
    if best_payload.is_none() {
        best_payload = icons.values().copied().max_by_key(|p| p.len());
    }

    let payload = best_payload?;
    if payload.starts_with(PNG_MAGIC) {
        return Some(payload.to_vec());
    }
    dib_to_png(payload)
}

fn dir_entries(data: &[u8], rsrc_base: usize, rel_off: usize) -> Option<Vec<(u32, usize, bool)>> {
    let base = rsrc_base.checked_add(rel_off)?;
    let n_named = r16(data, base + 12)? as usize;
    let n_id = r16(data, base + 14)? as usize;
    let total = n_named.saturating_add(n_id).min(512);
    let mut out = Vec::with_capacity(total);
    for i in 0..total {
        let e = base + 16 + i * 8;
        let name_or_id = r32(data, e)?;
        let off_field = r32(data, e + 4)?;
        let is_dir = (off_field & 0x8000_0000) != 0;
        let target = (off_field & 0x7fff_ffff) as usize;
        out.push((name_or_id, target, is_dir));
    }
    Some(out)
}

fn first_leaf_bytes<'a>(
    data: &'a [u8],
    sections: &[Section],
    rsrc_base: usize,
    lang_dir_off: usize,
) -> Option<&'a [u8]> {
    for (_, leaf_off, is_dir) in dir_entries(data, rsrc_base, lang_dir_off)? {
        if is_dir {
            continue;
        }
        let d = rsrc_base.checked_add(leaf_off)?;
        let rva = r32(data, d)?;
        let size = r32(data, d + 4)? as usize;
        let foff = rva_to_off(sections, rva)?;
        return data.get(foff..foff.checked_add(size)?);
    }
    None
}

/// Convert a classic Windows ICO DIB (32-bit BGRA or 24-bit BGR) into a PNG.
fn dib_to_png(dib: &[u8]) -> Option<Vec<u8>> {
    if dib.len() < 40 {
        return None;
    }
    let hdr_sz = r32(dib, 0)? as usize;
    if hdr_sz < 40 || dib.len() < hdr_sz {
        return None;
    }
    let width = r32(dib, 4)? as i32;
    let raw_h = r32(dib, 8)? as i32;
    let bpp = r16(dib, 14)?;
    let compression = r32(dib, 16)?;
    if width <= 0 || width > 512 || raw_h <= 0 || compression != 0 || (bpp != 32 && bpp != 24) {
        return None;
    }
    let w = width as usize;
    let h = (raw_h / 2) as usize;
    if h == 0 || h > 512 {
        return None;
    }

    let xor_stride = (w * (bpp as usize / 8)).div_ceil(4) * 4;
    let xor_size = xor_stride * h;
    let pixels = dib.get(hdr_sz..hdr_sz + xor_size)?;
    let and_stride = w.div_ceil(8).div_ceil(4) * 4;
    let and_mask = dib.get(hdr_sz + xor_size..hdr_sz + xor_size + and_stride * h);

    let mut rgba = vec![0u8; w * h * 4];
    let mut any_alpha = false;
    for y in 0..h {
        let src_row = h - 1 - y; // DIB is bottom-up
        for x in 0..w {
            let di = (y * w + x) * 4;
            if bpp == 32 {
                let si = src_row * xor_stride + x * 4;
                rgba[di] = pixels[si + 2];
                rgba[di + 1] = pixels[si + 1];
                rgba[di + 2] = pixels[si];
                rgba[di + 3] = pixels[si + 3];
                if pixels[si + 3] != 0 {
                    any_alpha = true;
                }
            } else {
                let si = src_row * xor_stride + x * 3;
                rgba[di] = pixels[si + 2];
                rgba[di + 1] = pixels[si + 1];
                rgba[di + 2] = pixels[si];
                rgba[di + 3] = 255;
            }
        }
    }
    // Apply 1-bit AND transparency mask for 24-bit icons or 32-bit icons with zeroed alpha.
    if (bpp == 24 || !any_alpha) && and_mask.is_some() {
        let mask = and_mask.unwrap();
        for y in 0..h {
            let src_row = h - 1 - y;
            for x in 0..w {
                let byte = mask[src_row * and_stride + x / 8];
                let transparent = (byte & (0x80 >> (x % 8))) != 0;
                rgba[(y * w + x) * 4 + 3] = if transparent { 0 } else { 255 };
            }
        }
    }

    Some(encode_rgba_png(w as u32, h as u32, &rgba))
}

/// Minimal dependency-free RGBA PNG encoder (zlib stored blocks).
pub fn encode_rgba_png(width: u32, height: u32, rgba: &[u8]) -> Vec<u8> {
    let mut raw = Vec::with_capacity((width as usize * 4 + 1) * height as usize);
    for y in 0..height as usize {
        raw.push(0); // filter type None
        let start = y * width as usize * 4;
        raw.extend_from_slice(&rgba[start..start + width as usize * 4]);
    }

    // Wrap raw scanlines in a valid zlib stream using uncompressed DEFLATE blocks.
    let mut z = Vec::with_capacity(raw.len() + (raw.len() / 65535 + 1) * 5 + 6);
    z.push(0x78);
    z.push(0x01);
    let mut pos = 0;
    while pos < raw.len() {
        let end = (pos + 65535).min(raw.len());
        let len = (end - pos) as u16;
        let is_last = u8::from(end == raw.len());
        z.push(is_last);
        z.extend_from_slice(&len.to_le_bytes());
        z.extend_from_slice(&(!len).to_le_bytes());
        z.extend_from_slice(&raw[pos..end]);
        pos = end;
    }
    let adler = adler32(&raw);
    z.extend_from_slice(&adler.to_be_bytes());

    let mut out = Vec::with_capacity(z.len() + 64);
    out.extend_from_slice(PNG_MAGIC);
    let mut ihdr = [0u8; 13];
    ihdr[0..4].copy_from_slice(&width.to_be_bytes());
    ihdr[4..8].copy_from_slice(&height.to_be_bytes());
    ihdr[8] = 8; // bit depth
    ihdr[9] = 6; // RGBA
    write_png_chunk(&mut out, b"IHDR", &ihdr);
    write_png_chunk(&mut out, b"IDAT", &z);
    write_png_chunk(&mut out, b"IEND", &[]);
    out
}

fn write_png_chunk(out: &mut Vec<u8>, kind: &[u8; 4], body: &[u8]) {
    out.extend_from_slice(&(body.len() as u32).to_be_bytes());
    out.extend_from_slice(kind);
    out.extend_from_slice(body);
    let mut crc = crc32_update(0xffff_ffff, kind);
    crc = crc32_update(crc, body);
    out.extend_from_slice(&(!crc).to_be_bytes());
}

fn crc32_update(mut crc: u32, data: &[u8]) -> u32 {
    for &b in data {
        crc ^= b as u32;
        for _ in 0..8 {
            crc = if (crc & 1) != 0 {
                (crc >> 1) ^ 0xedb8_8320
            } else {
                crc >> 1
            };
        }
    }
    crc
}

fn adler32(data: &[u8]) -> u32 {
    let mut a: u32 = 1;
    let mut b: u32 = 0;
    for &x in data {
        a = (a + x as u32) % 65521;
        b = (b + a) % 65521;
    }
    (b << 16) | a
}
