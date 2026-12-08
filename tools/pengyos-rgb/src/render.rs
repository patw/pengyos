//! Turning a scene into LED colours. Pure: devices in, colours out, no I/O, so every
//! effect is testable without hardware.

use crate::color::{BLACK, Rgb, palette, smooth};
use crate::scene::{Blend, Direction, Effect, Layer, Scene, Span, Target};
use crate::sdk::Device;
use std::f32::consts::PI;

/// Where an LED sits on its device's canvas: x left→right, y top→bottom, both 0..1.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Pos {
    pub x: f32,
    pub y: f32,
    pub zone: usize,
}

/// The LEDs of one device laid out from its zones: a matrix zone (a keyboard) keeps its
/// rows and columns; a strip or a single LED lies along the middle.
pub fn layout(d: &Device) -> Vec<Pos> {
    let mut out = Vec::with_capacity(d.leds);
    for (zi, z) in d.zones.iter().enumerate() {
        let n = z.leds as usize;
        let mut pos: Vec<Option<Pos>> = vec![None; n];
        if let Some(m) = &z.matrix {
            let (h, w) = (m.height as usize, m.width as usize);
            for r in 0..h {
                for c in 0..w {
                    let k = m.cells[r * w + c];
                    if (k as usize) < n && pos[k as usize].is_none() {
                        pos[k as usize] = Some(Pos {
                            x: if w > 1 {
                                c as f32 / (w - 1) as f32
                            } else {
                                0.5
                            },
                            y: if h > 1 {
                                r as f32 / (h - 1) as f32
                            } else {
                                0.5
                            },
                            zone: zi,
                        });
                    }
                }
            }
        }
        for (i, p) in pos.into_iter().enumerate() {
            out.push(p.unwrap_or(Pos {
                x: if n > 1 {
                    i as f32 / (n - 1) as f32
                } else {
                    0.5
                },
                y: 0.5,
                zone: zi,
            }));
        }
    }
    out
}

/// Words a person might use for a device type, mapped to OpenRGB's.
fn type_alias(t: &str) -> &str {
    match t {
        "keyboards" | "kbd" => "keyboard",
        "mice" | "mouses" => "mouse",
        "gpus" | "graphics" | "videocard" | "graphics-card" => "gpu",
        "memory" | "dram" | "dimm" | "dimms" => "ram",
        "mobo" | "mainboard" | "board" => "motherboard",
        "strip" | "strips" | "ledstrips" | "led-strip" => "ledstrip",
        "fans" | "fan" | "coolers" | "aio" => "cooler",
        "lights" | "lamp" | "lamps" | "bulb" => "light",
        "headsets" => "headset",
        "mousepad" | "mat" => "mousemat",
        other => other,
    }
}

pub fn device_matches(t: &Target, d: &Device) -> bool {
    let want = t.device.as_str();
    if want == "all" || want == "*" || want == "everything" {
        return true;
    }
    if crate::sdk::DEVICE_TYPES.contains(&type_alias(want)) {
        return d.kind == type_alias(want);
    }
    let hay = format!("{} {} {}", d.name, d.vendor, d.description).to_ascii_lowercase();
    hay.contains(want)
}

/// Which of a device's LEDs a target lights (all false when it names another device).
pub fn target_mask(t: &Target, d: &Device, pos: &[Pos]) -> Vec<bool> {
    if !device_matches(t, d) {
        return vec![false; pos.len()];
    }
    match &t.zone {
        None => vec![true; pos.len()],
        Some(z) => pos
            .iter()
            .map(|p| {
                d.zones[p.zone]
                    .name
                    .to_ascii_lowercase()
                    .contains(z.as_str())
            })
            .collect(),
    }
}

/// The LEDs a layer lights on a device, the device's place among the layer's devices, and
/// how many devices the layer lights.
type Hit = (Vec<bool>, usize, usize);

/// A device ready to draw on: its layout, and per step and layer which LEDs that layer lights
/// and where the device sits among the layer's devices (for span = "all").
pub struct Canvas {
    pub device: Device,
    pub pos: Vec<Pos>,
    /// [step][layer] → (mask, order, count) or None when the layer misses this device.
    hits: Vec<Vec<Option<Hit>>>,
    seed: u64,
}

impl Canvas {
    pub fn is_lit_by_scene(&self) -> bool {
        self.hits.iter().flatten().any(|h| h.is_some())
    }
}

/// Prepares every device for a scene. Devices no layer names come back with
/// `is_lit_by_scene() == false` and are left alone.
pub fn canvases(scene: &Scene, devices: &[Device]) -> Vec<Canvas> {
    let mut out: Vec<Canvas> = devices
        .iter()
        .map(|d| Canvas {
            device: d.clone(),
            pos: layout(d),
            hits: scene
                .steps
                .iter()
                .map(|s| vec![None; s.layers.len()])
                .collect(),
            seed: hash_str(&format!("{}|{}|{}", d.name, d.location, d.serial)),
        })
        .collect();
    for (si, step) in scene.steps.iter().enumerate() {
        for (li, layer) in step.layers.iter().enumerate() {
            let masks: Vec<Vec<bool>> = out
                .iter()
                .map(|c| {
                    let mut m = vec![false; c.pos.len()];
                    for t in &layer.targets {
                        for (a, b) in m.iter_mut().zip(target_mask(t, &c.device, &c.pos)) {
                            *a |= b;
                        }
                    }
                    m
                })
                .collect();
            let count = masks.iter().filter(|m| m.iter().any(|x| *x)).count();
            let mut order = 0;
            for (c, m) in out.iter_mut().zip(masks) {
                if m.iter().any(|x| *x) {
                    c.hits[si][li] = Some((m, order, count));
                    order += 1;
                }
            }
        }
    }
    out
}

/// Where in the timeline `t` seconds falls: (step, seconds into it).
pub fn locate(scene: &Scene, t: f32) -> (usize, f32) {
    let len = scene.length();
    let t = match len {
        Some(l) if scene.looping && l > 0.0 => t.rem_euclid(l),
        Some(l) => t.min(l - 1e-4).max(0.0),
        None => t.max(0.0),
    };
    let mut start = 0.0;
    for (i, s) in scene.steps.iter().enumerate() {
        match s.duration {
            Some(d) if t >= start + d && i + 1 < scene.steps.len() => start += d,
            _ => return (i, t - start),
        }
    }
    (scene.steps.len() - 1, t - start)
}

/// The colours of one device at `t` seconds into the scene.
pub fn frame(scene: &Scene, c: &Canvas, t: f32) -> Vec<Rgb> {
    let (si, local) = locate(scene, t);
    let mut cur = draw_step(scene, c, si, local);
    let fade = scene.steps[si].fade;
    if fade > 0.0 && local < fade {
        // The step before keeps running under the crossfade; the first step of a looping
        // scene fades in from the last one, and the very first pass fades in from dark.
        let prev = if si > 0 {
            Some(si - 1)
        } else if scene.looping && t >= scene.length().unwrap_or(f32::INFINITY) {
            Some(scene.steps.len() - 1)
        } else {
            None
        };
        let k = smooth(local / fade);
        let before = match prev {
            Some(p) => draw_step(scene, c, p, scene.steps[p].duration.unwrap_or(0.0) + local),
            None => vec![BLACK; cur.len()],
        };
        for (a, b) in cur.iter_mut().zip(before) {
            *a = b.lerp(*a, k);
        }
    }
    for a in cur.iter_mut() {
        *a = a.scale(scene.brightness);
    }
    cur
}

fn draw_step(scene: &Scene, c: &Canvas, si: usize, t: f32) -> Vec<Rgb> {
    let mut out = vec![BLACK; c.pos.len()];
    for (li, layer) in scene.steps[si].layers.iter().enumerate() {
        let Some((mask, order, count)) = &c.hits[si][li] else {
            continue;
        };
        for (i, p) in c.pos.iter().enumerate() {
            if !mask[i] {
                continue;
            }
            let x = match layer.span {
                Span::Device => p.x,
                Span::All => (*order as f32 + p.x) / (*count).max(1) as f32,
            };
            let u = coord(layer.direction, x, p.y);
            let key = c.seed ^ (i as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15);
            let col = shade(layer, t, u, p.y, key);
            out[i] = blend(out[i], col, layer);
        }
    }
    out
}

fn coord(d: Direction, x: f32, y: f32) -> f32 {
    let r = (2.0 * ((x - 0.5).powi(2) + (y - 0.5).powi(2)).sqrt()).min(1.0);
    match d {
        Direction::Right => x,
        Direction::Left => 1.0 - x,
        Direction::Down => y,
        Direction::Up => 1.0 - y,
        Direction::Out => r,
        Direction::In => 1.0 - r,
    }
}

fn blend(base: Rgb, c: Rgb, l: &Layer) -> Rgb {
    let mixed = match l.blend {
        Blend::Over => c,
        Blend::Add => base.add(c),
        Blend::Max => base.max(c),
        Blend::Multiply => base.mul(c),
    };
    base.lerp(mixed, l.opacity)
}

fn pick(colors: &[Rgb], n: f32) -> Rgb {
    if colors.is_empty() {
        return BLACK;
    }
    colors[(n.floor() as i64).rem_euclid(colors.len() as i64) as usize]
}

/// One LED of one layer: `t` seconds into the step, `u` its 0..1 position along the
/// layer's direction, `y` its height (fire), `key` a per-LED random seed.
fn shade(l: &Layer, t: f32, u: f32, y: f32, key: u64) -> Rgb {
    let cyc = t * l.speed + l.phase;
    match l.effect {
        Effect::Off => BLACK,
        Effect::Solid => l.colors[0],
        Effect::Fade => palette(&l.colors, cyc, true),
        Effect::Breathe => {
            let lvl = l.min + (1.0 - l.min) * (0.5 - 0.5 * (2.0 * PI * cyc).cos());
            pick(&l.colors, cyc).scale(lvl)
        }
        Effect::Strobe => {
            if cyc.rem_euclid(1.0) < l.duty {
                pick(&l.colors, cyc)
            } else {
                l.background
            }
        }
        Effect::Rainbow => Rgb::hsv(360.0 * (u * l.scale - cyc), 1.0, 1.0),
        Effect::Wave => {
            let v = u * l.scale - cyc;
            if l.colors.len() == 1 {
                l.background
                    .lerp(l.colors[0], 0.5 + 0.5 * (2.0 * PI * v).cos())
            } else {
                palette(&l.colors, v, true)
            }
        }
        Effect::Gradient => {
            if l.speed == 0.0 && l.scale <= 1.0 {
                palette(&l.colors, u * l.scale + l.phase, false)
            } else {
                palette(&l.colors, u * l.scale - cyc, true)
            }
        }
        Effect::Chase => {
            let head = cyc.rem_euclid(1.0);
            let d = (head - u).rem_euclid(1.0);
            if d < l.length {
                l.background.lerp(pick(&l.colors, cyc), 1.0 - d / l.length)
            } else {
                l.background
            }
        }
        Effect::Twinkle => {
            let rate = l.speed * (0.6 + 0.8 * rand01(key, 1));
            let v = t * rate + rand01(key, 2);
            let w = (l.density * 2.0).clamp(0.02, 1.0);
            let f = v.rem_euclid(1.0);
            let lvl = if f < w { (PI * f / w).sin() } else { 0.0 };
            let c = pick(
                &l.colors,
                rand01(key ^ (v.floor() as i64 as u64), 3) * l.colors.len() as f32,
            );
            l.background.lerp(c, lvl)
        }
        Effect::Fire => {
            let s = t * l.speed;
            let heat = (0.65 * noise(key, s * 2.3) + 0.35 * y).clamp(0.0, 1.0);
            let flicker = 0.55 + 0.45 * noise(key ^ 0xF1, s * 5.0);
            palette(&l.colors, heat, false).scale(flicker)
        }
    }
}

fn hash_str(s: &str) -> u64 {
    // FNV-1a: stable across runs and builds, so a device keeps its twinkle pattern.
    s.bytes().fold(0xcbf2_9ce4_8422_2325, |h, b| {
        (h ^ b as u64).wrapping_mul(0x100_0000_01b3)
    })
}

fn mix64(mut z: u64) -> u64 {
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

fn rand01(key: u64, salt: u64) -> f32 {
    (mix64(key ^ salt.wrapping_mul(0x9E37_79B9_7F4A_7C15)) >> 40) as f32 / (1u64 << 24) as f32
}

/// Smooth 1-D value noise in 0..1.
fn noise(key: u64, x: f32) -> f32 {
    let i = x.floor();
    let a = rand01(key, i as i64 as u64);
    let b = rand01(key, (i as i64 + 1) as u64);
    a + (b - a) * smooth(x - i)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::scene::parse;
    use crate::sdk::{parse_device, tests::fake_device};

    fn kb() -> Device {
        parse_device(
            0,
            &fake_device(
                5,
                "Corsair K100 RGB",
                "HID: /dev/hidraw8",
                &[("Keyboard", 6, Some((2, 3))), ("Logo", 1, None)],
            ),
            5,
        )
        .unwrap()
    }
    fn gpu() -> Device {
        parse_device(
            1,
            &fake_device(
                2,
                "ASUS TUF RTX 3060 Ti",
                "I2C: NVIDIA i2c adapter 1",
                &[("GPU", 1, None)],
            ),
            5,
        )
        .unwrap()
    }
    fn strip(i: u32) -> Device {
        parse_device(
            i,
            &fake_device(4, "Strip", "HID", &[("Strip", 10, None)]),
            5,
        )
        .unwrap()
    }

    fn bytes(v: &[Rgb]) -> Vec<[u8; 3]> {
        v.iter().map(|c| c.to_bytes()).collect()
    }

    #[test]
    fn matrix_layout_keeps_rows_and_columns() {
        let p = layout(&kb());
        assert_eq!(p.len(), 7);
        assert_eq!((p[0].x, p[0].y), (0.0, 0.0));
        assert_eq!((p[2].x, p[2].y), (1.0, 0.0));
        assert_eq!((p[5].x, p[5].y), (1.0, 1.0));
        assert_eq!((p[6].x, p[6].y, p[6].zone), (0.5, 0.5, 1)); // the single-LED logo
    }

    #[test]
    fn targets_by_type_name_and_zone() {
        let k = kb();
        let pos = layout(&k);
        let t = |s: &str| {
            let (d, z) = s
                .split_once('/')
                .map(|(a, b)| (a, Some(b.to_string())))
                .unwrap_or((s, None));
            Target {
                device: d.into(),
                zone: z,
            }
        };
        assert!(device_matches(&t("keyboard"), &k));
        assert!(device_matches(&t("keyboards"), &k));
        assert!(device_matches(&t("k100"), &k));
        assert!(device_matches(&t("all"), &k));
        assert!(!device_matches(&t("mouse"), &k));
        assert!(!device_matches(&t("gpu"), &k));
        assert_eq!(
            target_mask(&t("keyboard/logo"), &k, &pos),
            vec![false, false, false, false, false, false, true]
        );
    }

    #[test]
    fn untargeted_devices_are_left_alone() {
        let s =
            parse("[[layer]]\ntarget = \"keyboard\"\neffect = \"solid\"\ncolor = \"red\"").unwrap();
        let cs = canvases(&s, &[kb(), gpu()]);
        assert!(cs[0].is_lit_by_scene());
        assert!(!cs[1].is_lit_by_scene());
        assert!(
            bytes(&frame(&s, &cs[0], 0.0))
                .iter()
                .all(|c| *c == [255, 0, 0])
        );
    }

    #[test]
    fn later_layers_paint_over_earlier_ones() {
        let s = parse(
            "[[layer]]\neffect = \"solid\"\ncolor = \"blue\"\n[[layer]]\ntarget = \"keyboard/logo\"\neffect = \"solid\"\ncolor = \"white\"\n",
        )
        .unwrap();
        let cs = canvases(&s, &[kb()]);
        let f = bytes(&frame(&s, &cs[0], 0.0));
        assert_eq!(f[0], [0, 0, 255]);
        assert_eq!(f[6], [255, 255, 255]);
    }

    #[test]
    fn brightness_and_opacity_scale() {
        let s = parse(
            "brightness = 0.5\n[[layer]]\neffect = \"solid\"\ncolor = \"white\"\nopacity = 0.5",
        )
        .unwrap();
        let cs = canvases(&s, &[gpu()]);
        assert_eq!(bytes(&frame(&s, &cs[0], 0.0))[0], [64, 64, 64]);
    }

    #[test]
    fn breathe_goes_dark_and_bright() {
        let s = parse("[[layer]]\neffect = \"breathe\"\ncolor = \"red\"\nperiod = 4").unwrap();
        let cs = canvases(&s, &[gpu()]);
        assert_eq!(bytes(&frame(&s, &cs[0], 0.0))[0], [0, 0, 0]);
        assert_eq!(bytes(&frame(&s, &cs[0], 2.0))[0], [255, 0, 0]);
        assert_eq!(bytes(&frame(&s, &cs[0], 4.0))[0], [0, 0, 0]);
    }

    #[test]
    fn a_wave_moves_across_the_leds() {
        let s = parse("[[layer]]\neffect = \"rainbow\"\nspeed = 0.25").unwrap();
        let cs = canvases(&s, &[strip(0)]);
        let a = frame(&s, &cs[0], 0.0);
        let b = frame(&s, &cs[0], 1.0);
        assert_ne!(bytes(&a), bytes(&b));
        assert_ne!(
            a[0].to_bytes(),
            a[5].to_bytes(),
            "a rainbow differs along the strip"
        );
    }

    #[test]
    fn span_all_lays_devices_side_by_side() {
        let s = parse(
            "[[layer]]\neffect = \"gradient\"\ncolors = [\"black\", \"white\"]\nspan = \"all\"",
        )
        .unwrap();
        let cs = canvases(&s, &[strip(0), strip(1)]);
        let a = bytes(&frame(&s, &cs[0], 0.0));
        let b = bytes(&frame(&s, &cs[1], 0.0));
        assert_eq!(a[0], [0, 0, 0]);
        assert_eq!(b[9], [255, 255, 255]);
        assert!(
            a[9][0] < b[0][0] + 30,
            "the first strip ends near where the second begins"
        );
        assert!(a[9][0] < 200 && b[0][0] > 50);
    }

    #[test]
    fn steps_play_in_order_and_crossfade() {
        let s = parse(
            "[[step]]\nduration = 2\n[[step.layer]]\neffect = \"solid\"\ncolor = \"red\"\n[[step]]\nduration = 2\nfade = 1\n[[step.layer]]\neffect = \"solid\"\ncolor = \"blue\"\n",
        )
        .unwrap();
        let cs = canvases(&s, &[gpu()]);
        assert_eq!(locate(&s, 1.0), (0, 1.0));
        assert_eq!(locate(&s, 3.0), (1, 1.0));
        assert_eq!(bytes(&frame(&s, &cs[0], 1.0))[0], [255, 0, 0]);
        let mid = frame(&s, &cs[0], 2.5)[0].to_bytes();
        assert!(
            mid[0] > 50 && mid[2] > 50,
            "halfway through the fade: {mid:?}"
        );
        assert_eq!(bytes(&frame(&s, &cs[0], 3.5))[0], [0, 0, 255]);
        // looping: 4.5 s is the first step again (its fade is 0 unless the scene sets one)
        assert_eq!(locate(&s, 4.5), (0, 0.5));
        assert_eq!(bytes(&frame(&s, &cs[0], 4.5))[0], [255, 0, 0]);
        assert_eq!(bytes(&frame(&s, &cs[0], 5.5))[0], [255, 0, 0]);
    }

    #[test]
    fn a_scene_that_does_not_loop_holds_its_end() {
        let s = parse(
            "loop = false\n[[step]]\nduration = 1\n[[step.layer]]\neffect = \"solid\"\ncolor = \"red\"\n[[step]]\nduration = 1\nfade = 0\n[[step.layer]]\neffect = \"solid\"\ncolor = \"green\"\n",
        )
        .unwrap();
        let cs = canvases(&s, &[gpu()]);
        assert_eq!(bytes(&frame(&s, &cs[0], 60.0))[0], [0, 255, 0]);
    }

    #[test]
    fn every_effect_draws_something_in_range() {
        for (name, _) in crate::scene::EFFECTS {
            let text = format!("[[layer]]\neffect = \"{name}\"\ncolors = [\"red\", \"blue\"]\n");
            let s = parse(&text).unwrap();
            let cs = canvases(&s, &[kb(), strip(1)]);
            for t in [0.0, 0.37, 1.9, 12.5] {
                for c in &cs {
                    for px in frame(&s, c, t) {
                        assert!(
                            px.r.is_finite() && px.g.is_finite() && px.b.is_finite(),
                            "{name} at {t}"
                        );
                    }
                }
            }
        }
    }

    #[test]
    fn twinkle_is_the_same_every_run() {
        let s =
            parse("[[layer]]\neffect = \"twinkle\"\ncolors = [\"white\"]\ndensity = 0.5").unwrap();
        let a = canvases(&s, &[strip(0)]);
        let b = canvases(&s, &[strip(0)]);
        assert_eq!(bytes(&frame(&s, &a[0], 3.3)), bytes(&frame(&s, &b[0], 3.3)));
        assert!(frame(&s, &a[0], 3.3).iter().any(|c| c.r > 0.0));
    }
}
