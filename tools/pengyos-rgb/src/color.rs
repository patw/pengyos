//! Colours: parsing what a person or an agent writes, and the arithmetic effects need.

use anyhow::{Result, bail};

/// A colour with channels in 0.0..=1.0 (linear in the device's own values, not gamma-corrected:
/// LED controllers take the bytes as they are).
#[derive(Clone, Copy, Debug, PartialEq, Default)]
pub struct Rgb {
    pub r: f32,
    pub g: f32,
    pub b: f32,
}

pub const BLACK: Rgb = Rgb {
    r: 0.0,
    g: 0.0,
    b: 0.0,
};

/// Named colours an agent can use instead of hex. Kept short and unsurprising.
pub const NAMES: &[(&str, &str)] = &[
    ("black", "000000"),
    ("off", "000000"),
    ("white", "ffffff"),
    ("warmwhite", "ffb46b"),
    ("red", "ff0000"),
    ("crimson", "dc143c"),
    ("orange", "ff6a00"),
    ("amber", "ffbf00"),
    ("gold", "ffd700"),
    ("yellow", "ffff00"),
    ("lime", "80ff00"),
    ("green", "00ff00"),
    ("teal", "00ff99"),
    ("cyan", "00ffff"),
    ("sky", "00a2ff"),
    ("blue", "0000ff"),
    ("indigo", "4b00ff"),
    ("purple", "8000ff"),
    ("violet", "b000ff"),
    ("magenta", "ff00ff"),
    ("pink", "ff3399"),
    ("rose", "ff0066"),
];

impl Rgb {
    pub fn new(r: f32, g: f32, b: f32) -> Rgb {
        Rgb { r, g, b }
    }

    /// `#rrggbb`, `rrggbb`, `#rgb`, a name from NAMES, or `hsv(H, S, V)` with H in degrees and
    /// S, V in 0..1 or 0..100.
    pub fn parse(s: &str) -> Result<Rgb> {
        let t = s.trim().to_ascii_lowercase();
        if let Some(inner) = t.strip_prefix("hsv(").and_then(|x| x.strip_suffix(')')) {
            let parts: Vec<&str> = inner.split(',').map(str::trim).collect();
            if parts.len() != 3 {
                bail!("colour {s:?}: hsv() takes three numbers, e.g. hsv(200, 1, 1)");
            }
            let mut v = [0f32; 3];
            for (i, p) in parts.iter().enumerate() {
                v[i] = p
                    .trim_end_matches('%')
                    .parse::<f32>()
                    .map_err(|_| anyhow::anyhow!("colour {s:?}: {p:?} is not a number"))?;
            }
            let sat = if v[1] > 1.0 { v[1] / 100.0 } else { v[1] };
            let val = if v[2] > 1.0 { v[2] / 100.0 } else { v[2] };
            return Ok(Rgb::hsv(v[0], sat.clamp(0.0, 1.0), val.clamp(0.0, 1.0)));
        }
        let name: String = t
            .chars()
            .filter(|c| !matches!(c, ' ' | '-' | '_'))
            .collect();
        if let Some((_, hex)) = NAMES.iter().find(|(n, _)| *n == name) {
            return Rgb::hex(hex);
        }
        let hex = t.strip_prefix('#').unwrap_or(&t);
        if (hex.len() == 3 || hex.len() == 6)
            && let Ok(c) = Rgb::hex(hex)
        {
            return Ok(c);
        }
        bail!(
            "colour {s:?} not understood: use #rrggbb, hsv(H, S, V) or a name ({})",
            NAMES
                .iter()
                .map(|(n, _)| *n)
                .filter(|n| *n != "off")
                .collect::<Vec<_>>()
                .join(", ")
        )
    }

    fn hex(hex: &str) -> Result<Rgb> {
        let expanded: String = if hex.len() == 3 {
            hex.chars().flat_map(|c| [c, c]).collect()
        } else {
            hex.to_string()
        };
        if expanded.len() != 6 || !expanded.chars().all(|c| c.is_ascii_hexdigit()) {
            bail!("not hex: {hex}");
        }
        let n = u32::from_str_radix(&expanded, 16)?;
        Ok(Rgb::from_bytes((n >> 16) as u8, (n >> 8) as u8, n as u8))
    }

    pub fn from_bytes(r: u8, g: u8, b: u8) -> Rgb {
        Rgb::new(r as f32 / 255.0, g as f32 / 255.0, b as f32 / 255.0)
    }

    pub fn to_bytes(self) -> [u8; 3] {
        let q = |x: f32| (x.clamp(0.0, 1.0) * 255.0).round() as u8;
        [q(self.r), q(self.g), q(self.b)]
    }

    #[cfg(test)]
    pub fn to_hex(self) -> String {
        let [r, g, b] = self.to_bytes();
        format!("#{r:02x}{g:02x}{b:02x}")
    }

    /// Hue in degrees (any value, wraps), saturation and value in 0..1.
    pub fn hsv(h: f32, s: f32, v: f32) -> Rgb {
        let h = h.rem_euclid(360.0) / 60.0;
        let i = h.floor();
        let f = h - i;
        let p = v * (1.0 - s);
        let q = v * (1.0 - s * f);
        let t = v * (1.0 - s * (1.0 - f));
        match i as i32 {
            0 => Rgb::new(v, t, p),
            1 => Rgb::new(q, v, p),
            2 => Rgb::new(p, v, t),
            3 => Rgb::new(p, q, v),
            4 => Rgb::new(t, p, v),
            _ => Rgb::new(v, p, q),
        }
    }

    pub fn lerp(self, o: Rgb, t: f32) -> Rgb {
        let t = t.clamp(0.0, 1.0);
        Rgb::new(
            self.r + (o.r - self.r) * t,
            self.g + (o.g - self.g) * t,
            self.b + (o.b - self.b) * t,
        )
    }

    pub fn scale(self, k: f32) -> Rgb {
        Rgb::new(self.r * k, self.g * k, self.b * k)
    }

    pub fn add(self, o: Rgb) -> Rgb {
        Rgb::new(
            (self.r + o.r).min(1.0),
            (self.g + o.g).min(1.0),
            (self.b + o.b).min(1.0),
        )
    }

    pub fn max(self, o: Rgb) -> Rgb {
        Rgb::new(self.r.max(o.r), self.g.max(o.g), self.b.max(o.b))
    }

    pub fn mul(self, o: Rgb) -> Rgb {
        Rgb::new(self.r * o.r, self.g * o.g, self.b * o.b)
    }
}

/// A smooth palette: `t` in 0..1 walks through `colors` and, when `cyclic`, back to the first.
pub fn palette(colors: &[Rgb], t: f32, cyclic: bool) -> Rgb {
    match colors.len() {
        0 => BLACK,
        1 => colors[0],
        n => {
            let segments = if cyclic { n } else { n - 1 };
            let t = if cyclic {
                t.rem_euclid(1.0)
            } else {
                t.clamp(0.0, 1.0)
            };
            let x = t * segments as f32;
            let i = (x.floor() as usize).min(segments - 1);
            let f = x - i as f32;
            colors[i].lerp(colors[(i + 1) % n], smooth(f))
        }
    }
}

/// Smoothstep: eases a 0..1 ramp so fades start and end gently.
pub fn smooth(t: f32) -> f32 {
    let t = t.clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_hex_names_and_hsv() {
        assert_eq!(Rgb::parse("#ff0000").unwrap().to_bytes(), [255, 0, 0]);
        assert_eq!(Rgb::parse("00ff00").unwrap().to_bytes(), [0, 255, 0]);
        assert_eq!(Rgb::parse("#00f").unwrap().to_bytes(), [0, 0, 255]);
        assert_eq!(Rgb::parse("Warm White").unwrap().to_hex(), "#ffb46b");
        assert_eq!(
            Rgb::parse("hsv(120, 1, 1)").unwrap().to_bytes(),
            [0, 255, 0]
        );
        assert_eq!(
            Rgb::parse("hsv(240, 100, 50)").unwrap().to_bytes(),
            [0, 0, 128]
        );
    }

    #[test]
    fn rejects_nonsense_with_a_helpful_message() {
        let e = Rgb::parse("blurple").unwrap_err().to_string();
        assert!(e.contains("#rrggbb") && e.contains("purple"), "{e}");
        assert!(Rgb::parse("#12345").is_err());
        assert!(Rgb::parse("hsv(1,2)").is_err());
    }

    #[test]
    fn palette_walks_and_wraps() {
        let c = [Rgb::parse("red").unwrap(), Rgb::parse("blue").unwrap()];
        assert_eq!(palette(&c, 0.0, false).to_bytes(), [255, 0, 0]);
        assert_eq!(palette(&c, 1.0, false).to_bytes(), [0, 0, 255]);
        // cyclic: halfway is blue, a full turn is red again
        assert_eq!(palette(&c, 0.5, true).to_bytes(), [0, 0, 255]);
        assert_eq!(palette(&c, 1.0, true).to_bytes(), [255, 0, 0]);
    }
}
