//! Scene files: what an agent writes to describe a light show. TOML, checked strictly so a
//! typo is an error with a reason, never a silent default.

use crate::color::Rgb;
use anyhow::{Context, Result, bail};
use serde::Deserialize;

/// The effects, their parameters and defaults. `pengyos-rgb effects` prints this, and the
/// skill and spec point at that command rather than copy it.
pub const EFFECTS: &[(&str, &str)] = &[
    ("solid", "one colour. color"),
    ("off", "LEDs dark"),
    (
        "fade",
        "the whole target fades through colors in turn. colors (2+), period = seconds for one trip through all of them (default 2 s per colour)",
    ),
    (
        "breathe",
        "brightness rises and falls. color or colors (one per breath), period (default 4 s), min = lowest brightness 0..1 (default 0)",
    ),
    (
        "strobe",
        "flashes. color(s), background, speed = flashes per second (default 2, at most 3: faster flashing can trigger seizures), duty = lit share of each flash (default 0.3)",
    ),
    (
        "rainbow",
        "hues moving across the LEDs. speed (default 0.2 turns/s), scale = rainbows across the target (default 1; 0 = all LEDs one hue), direction",
    ),
    (
        "wave",
        "colours sliding across the LEDs. colors (1+; one colour pulses against background), speed (default 0.25), scale (default 1), direction",
    ),
    (
        "gradient",
        "a still spread of colors across the LEDs; give speed to make it scroll. colors (2+), scale, direction",
    ),
    (
        "chase",
        "a lit band with a fading tail runs across the LEDs. color(s) (next colour each lap), background, speed (default 0.5 laps/s), length = tail as a share of the target (default 0.25), direction",
    ),
    (
        "twinkle",
        "LEDs light up and fade at random. colors, background, speed (default 0.5), density = share lit at once (default 0.15)",
    ),
    (
        "fire",
        "warm flicker, hotter at the bottom. colors (default deep red, orange, yellow), speed (default 1)",
    ),
];

pub const DIRECTIONS: &[&str] = &["right", "left", "down", "up", "out", "in"];
pub const BLENDS: &[&str] = &["over", "add", "max", "multiply"];

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Effect {
    Solid,
    Off,
    Fade,
    Breathe,
    Strobe,
    Rainbow,
    Wave,
    Gradient,
    Chase,
    Twinkle,
    Fire,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Direction {
    Right,
    Left,
    Down,
    Up,
    Out,
    In,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Blend {
    Over,
    Add,
    Max,
    Multiply,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Span {
    /// Each device is its own canvas: a wave crosses every device at once.
    Device,
    /// The targeted devices side by side, in device order: a wave travels from one to the next.
    All,
}

/// What a layer lights: every device, a device type, or devices whose name contains a text,
/// optionally narrowed to zones whose name contains a text ("motherboard/header 1").
#[derive(Clone, Debug, PartialEq)]
pub struct Target {
    pub device: String,
    pub zone: Option<String>,
}

#[derive(Clone, Debug)]
pub struct Layer {
    pub targets: Vec<Target>,
    pub effect: Effect,
    pub colors: Vec<Rgb>,
    pub background: Rgb,
    /// Cycles per second (its meaning per effect is in EFFECTS).
    pub speed: f32,
    pub scale: f32,
    pub direction: Direction,
    pub density: f32,
    pub length: f32,
    pub duty: f32,
    pub min: f32,
    pub opacity: f32,
    pub blend: Blend,
    pub phase: f32,
    pub span: Span,
}

#[derive(Clone, Debug)]
pub struct Step {
    /// Seconds; None = until the scene is stopped (only the last step).
    pub duration: Option<f32>,
    /// Seconds of crossfade from the step before.
    pub fade: f32,
    pub layers: Vec<Layer>,
}

#[derive(Clone, Debug)]
pub struct Scene {
    pub name: String,
    pub brightness: f32,
    pub looping: bool,
    pub fps: u32,
    pub steps: Vec<Step>,
}

impl Scene {
    /// One timeline pass in seconds, or None when it runs until stopped.
    pub fn length(&self) -> Option<f32> {
        self.steps.iter().map(|s| s.duration).sum()
    }

    pub fn is_animated(&self) -> bool {
        self.steps.len() > 1
            || self
                .steps
                .iter()
                .flat_map(|s| &s.layers)
                .any(|l| l.is_animated())
    }
}

impl Layer {
    pub fn is_animated(&self) -> bool {
        match self.effect {
            Effect::Solid | Effect::Off => false,
            Effect::Gradient => self.speed != 0.0,
            _ => true,
        }
    }
}

// ---------------------------------------------------------------------------------------
// The file as written

#[derive(Deserialize)]
#[serde(untagged)]
enum OneOrMany {
    One(String),
    Many(Vec<String>),
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct RawLayer {
    target: Option<OneOrMany>,
    effect: String,
    color: Option<String>,
    colors: Option<Vec<String>>,
    background: Option<String>,
    speed: Option<f32>,
    period: Option<f32>,
    scale: Option<f32>,
    direction: Option<String>,
    density: Option<f32>,
    length: Option<f32>,
    duty: Option<f32>,
    min: Option<f32>,
    opacity: Option<f32>,
    blend: Option<String>,
    phase: Option<f32>,
    span: Option<String>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct RawStep {
    duration: Option<f32>,
    fade: Option<f32>,
    layer: Vec<RawLayer>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct RawScene {
    name: Option<String>,
    brightness: Option<f32>,
    #[serde(rename = "loop")]
    looping: Option<bool>,
    fps: Option<u32>,
    layer: Option<Vec<RawLayer>>,
    step: Option<Vec<RawStep>>,
}

fn range(what: &str, v: f32, lo: f32, hi: f32) -> Result<f32> {
    if !v.is_finite() || v < lo || v > hi {
        bail!("{what} = {v} is outside {lo}..{hi}");
    }
    Ok(v)
}

pub fn parse_target(s: &str) -> Result<Target> {
    let s = s.trim();
    if s.is_empty() {
        bail!(
            "an empty target: use \"all\", a device type (keyboard, mouse, gpu, ram, motherboard, ledstrip, ...) or part of a device's name"
        );
    }
    let (dev, zone) = match s.split_once('/') {
        Some((d, z)) => (d.trim(), Some(z.trim().to_ascii_lowercase())),
        None => (s, None),
    };
    Ok(Target {
        device: dev.to_ascii_lowercase(),
        zone,
    })
}

fn compile_layer(r: RawLayer, where_: &str) -> Result<Layer> {
    let effect = match r.effect.trim().to_ascii_lowercase().as_str() {
        "solid" | "static" => Effect::Solid,
        "off" | "dark" => Effect::Off,
        "fade" | "cycle" => Effect::Fade,
        "breathe" | "breathing" | "pulse" => Effect::Breathe,
        "strobe" | "flash" => Effect::Strobe,
        "rainbow" => Effect::Rainbow,
        "wave" => Effect::Wave,
        "gradient" => Effect::Gradient,
        "chase" | "comet" => Effect::Chase,
        "twinkle" | "sparkle" => Effect::Twinkle,
        "fire" | "flame" => Effect::Fire,
        other => bail!(
            "{where_}: no effect {other:?}; the effects are {}",
            EFFECTS
                .iter()
                .map(|(n, _)| *n)
                .collect::<Vec<_>>()
                .join(", ")
        ),
    };
    let mut colors = Vec::new();
    if let Some(c) = &r.color {
        colors.push(Rgb::parse(c).with_context(|| where_.to_string())?);
    }
    for c in r.colors.iter().flatten() {
        colors.push(Rgb::parse(c).with_context(|| where_.to_string())?);
    }
    let need = match effect {
        Effect::Off | Effect::Rainbow | Effect::Fire => 0,
        Effect::Fade | Effect::Gradient => 2,
        _ => 1,
    };
    if colors.len() < need {
        bail!(
            "{where_}: {} needs {} (got {})",
            r.effect,
            if need == 1 {
                "a color".to_string()
            } else {
                format!("at least {need} colors")
            },
            colors.len()
        );
    }
    if effect == Effect::Fire && colors.is_empty() {
        colors = ["#8b0000", "#ff4500", "#ffb000"]
            .iter()
            .map(|c| Rgb::parse(c).unwrap())
            .collect();
    }
    let default_speed = match effect {
        Effect::Fade => 0.5 / colors.len().max(1) as f32,
        Effect::Breathe => 0.25,
        Effect::Strobe => 2.0,
        Effect::Rainbow => 0.2,
        Effect::Wave => 0.25,
        Effect::Gradient => 0.0,
        Effect::Chase | Effect::Twinkle => 0.5,
        Effect::Fire => 1.0,
        Effect::Solid | Effect::Off => 0.0,
    };
    let speed = match (r.speed, r.period) {
        (Some(_), Some(_)) => bail!("{where_}: give speed or period, not both"),
        (Some(s), None) => range(&format!("{where_}: speed"), s, -20.0, 20.0)?,
        (None, Some(p)) => 1.0 / range(&format!("{where_}: period"), p, 0.05, 3600.0)?,
        (None, None) => default_speed,
    };
    if effect == Effect::Strobe && speed.abs() > 3.0 {
        bail!(
            "{where_}: strobe speed {speed} is above 3 flashes a second; faster flashing can trigger seizures (WCAG's three-flash limit)"
        );
    }
    // Whole-target changes faster than 3 a second are flashing, whatever the effect is called.
    let changes_per_second = match effect {
        Effect::Breathe => speed.abs(),
        Effect::Fade => speed.abs() * colors.len() as f32,
        _ => 0.0,
    };
    if changes_per_second > 3.0 {
        bail!(
            "{where_}: {} changes {changes_per_second:.1} times a second; above 3 it is flashing, which can trigger seizures (WCAG's three-flash limit). Use a longer period.",
            r.effect
        );
    }
    let direction = match r
        .direction
        .as_deref()
        .map(|d| d.trim().to_ascii_lowercase())
    {
        None => Direction::Right,
        Some(d) => match d.as_str() {
            "right" => Direction::Right,
            "left" => Direction::Left,
            "down" => Direction::Down,
            "up" => Direction::Up,
            "out" | "outward" => Direction::Out,
            "in" | "inward" => Direction::In,
            _ => bail!(
                "{where_}: direction {d:?}; use one of {}",
                DIRECTIONS.join(", ")
            ),
        },
    };
    let blend = match r.blend.as_deref().map(|d| d.trim().to_ascii_lowercase()) {
        None => Blend::Over,
        Some(b) => match b.as_str() {
            "over" | "normal" => Blend::Over,
            "add" => Blend::Add,
            "max" | "lighten" => Blend::Max,
            "multiply" => Blend::Multiply,
            _ => bail!("{where_}: blend {b:?}; use one of {}", BLENDS.join(", ")),
        },
    };
    let span = match r.span.as_deref().map(|d| d.trim().to_ascii_lowercase()) {
        None => Span::Device,
        Some(s) => match s.as_str() {
            "device" | "each" => Span::Device,
            "all" | "across" => Span::All,
            _ => bail!(
                "{where_}: span {s:?}; use \"device\" (each device on its own) or \"all\" (devices side by side)"
            ),
        },
    };
    let targets = match r.target {
        None => vec![parse_target("all")?],
        Some(OneOrMany::One(s)) => vec![parse_target(&s).with_context(|| where_.to_string())?],
        Some(OneOrMany::Many(v)) => {
            if v.is_empty() {
                bail!("{where_}: target = [] lights nothing");
            }
            v.iter()
                .map(|s| parse_target(s).with_context(|| where_.to_string()))
                .collect::<Result<_>>()?
        }
    };
    Ok(Layer {
        targets,
        effect,
        background: match &r.background {
            Some(b) => Rgb::parse(b).with_context(|| where_.to_string())?,
            None => crate::color::BLACK,
        },
        colors,
        speed,
        scale: range(
            &format!("{where_}: scale"),
            r.scale.unwrap_or(1.0),
            0.0,
            50.0,
        )?,
        direction,
        density: range(
            &format!("{where_}: density"),
            r.density.unwrap_or(0.15),
            0.0,
            1.0,
        )?,
        length: range(
            &format!("{where_}: length"),
            r.length.unwrap_or(0.25),
            0.01,
            1.0,
        )?,
        duty: range(&format!("{where_}: duty"), r.duty.unwrap_or(0.3), 0.01, 1.0)?,
        min: range(&format!("{where_}: min"), r.min.unwrap_or(0.0), 0.0, 1.0)?,
        opacity: range(
            &format!("{where_}: opacity"),
            r.opacity.unwrap_or(1.0),
            0.0,
            1.0,
        )?,
        blend,
        phase: r.phase.unwrap_or(0.0),
        span,
    })
}

pub fn parse(text: &str) -> Result<Scene> {
    let raw: RawScene =
        toml::from_str(text).map_err(|e| anyhow::anyhow!("scene: {}", e.to_string().trim_end()))?;
    let mut steps = Vec::new();
    match (raw.layer, raw.step) {
        (Some(_), Some(_)) => {
            bail!("scene: use [[layer]] (one look) or [[step]] (a sequence), not both")
        }
        (None, None) => {
            bail!("scene: nothing to show; add [[layer]] or [[step]] with [[step.layer]]")
        }
        (Some(layers), None) => {
            if layers.is_empty() {
                bail!("scene: no layers");
            }
            let layers = layers
                .into_iter()
                .enumerate()
                .map(|(i, l)| compile_layer(l, &format!("layer {}", i + 1)))
                .collect::<Result<_>>()?;
            steps.push(Step {
                duration: None,
                fade: 0.0,
                layers,
            });
        }
        (None, Some(raw_steps)) => {
            let n = raw_steps.len();
            for (si, s) in raw_steps.into_iter().enumerate() {
                let w = format!("step {}", si + 1);
                let duration = match s.duration {
                    Some(d) => Some(range(&format!("{w}: duration"), d, 0.05, 86400.0)?),
                    None if si + 1 == n => None,
                    None => bail!(
                        "{w}: needs a duration (seconds); only the last step may run until stopped"
                    ),
                };
                if s.layer.is_empty() {
                    bail!("{w}: no [[step.layer]]");
                }
                let layers = s
                    .layer
                    .into_iter()
                    .enumerate()
                    .map(|(i, l)| compile_layer(l, &format!("{w}, layer {}", i + 1)))
                    .collect::<Result<_>>()?;
                let fade = range(
                    &format!("{w}: fade"),
                    s.fade.unwrap_or(if si == 0 { 0.0 } else { 0.5 }),
                    0.0,
                    3600.0,
                )?;
                if let Some(d) = duration
                    && fade > d
                {
                    bail!("{w}: fade {fade} s is longer than the step ({d} s)");
                }
                steps.push(Step {
                    duration,
                    fade,
                    layers,
                });
            }
        }
    }
    let looping = raw.looping.unwrap_or(true);
    let scene = Scene {
        name: raw.name.unwrap_or_else(|| "scene".into()),
        brightness: range("brightness", raw.brightness.unwrap_or(1.0), 0.0, 1.0)?,
        looping,
        fps: raw.fps.unwrap_or(30).clamp(1, 60),
        steps,
    };
    Ok(scene)
}

/// A one-colour scene, for `pengyos-rgb set`.
pub fn solid(color: &str, targets: &[String]) -> Result<String> {
    Rgb::parse(color)?;
    let t: Vec<String> = if targets.is_empty() {
        vec!["all".into()]
    } else {
        targets.to_vec()
    };
    let quoted: Vec<String> = t.iter().map(|s| toml_str(s)).collect();
    Ok(format!(
        "name = {}\n[[layer]]\ntarget = [{}]\neffect = \"solid\"\ncolor = {}\n",
        toml_str(&format!("set {color}")),
        quoted.join(", "),
        toml_str(color)
    ))
}

fn toml_str(s: &str) -> String {
    toml::Value::String(s.to_string()).to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_single_look() {
        let s = parse(
            r#"
            name = "calm"
            [[layer]]
            target = "keyboard"
            effect = "breathe"
            color = "teal"
            period = 5
            "#,
        )
        .unwrap();
        assert_eq!(s.name, "calm");
        assert_eq!(s.steps.len(), 1);
        assert_eq!(s.steps[0].duration, None);
        let l = &s.steps[0].layers[0];
        assert_eq!(l.effect, Effect::Breathe);
        assert!((l.speed - 0.2).abs() < 1e-6);
        assert_eq!(
            l.targets,
            vec![Target {
                device: "keyboard".into(),
                zone: None
            }]
        );
        assert!(s.is_animated());
        assert_eq!(s.length(), None);
    }

    #[test]
    fn a_sequence_with_fades() {
        let s = parse(
            r#"
            [[step]]
            duration = 3
            [[step.layer]]
            effect = "solid"
            color = "red"
            [[step]]
            duration = 2
            fade = 1
            [[step.layer]]
            target = ["gpu", "motherboard/header 1"]
            effect = "rainbow"
            "#,
        )
        .unwrap();
        assert_eq!(s.steps.len(), 2);
        assert_eq!(s.length(), Some(5.0));
        assert_eq!(s.steps[1].fade, 1.0);
        assert_eq!(
            s.steps[1].layers[0].targets[1],
            Target {
                device: "motherboard".into(),
                zone: Some("header 1".into())
            }
        );
        assert!(s.looping);
    }

    #[test]
    fn mistakes_are_explained() {
        let cases = [
            ("[[layer]]\neffect = \"sparkly\"", "no effect"),
            ("[[layer]]\neffect = \"solid\"", "needs a color"),
            (
                "[[layer]]\neffect = \"fade\"\ncolor = \"red\"",
                "at least 2 colors",
            ),
            (
                "[[layer]]\neffect = \"solid\"\ncolor = \"red\"\ncolour = \"blue\"",
                "unknown field",
            ),
            (
                "[[layer]]\neffect = \"strobe\"\ncolor = \"white\"\nspeed = 5",
                "above 3",
            ),
            (
                "[[layer]]\neffect = \"breathe\"\ncolor = \"white\"\nperiod = 0.2",
                "flashing",
            ),
            (
                "[[layer]]\neffect = \"fade\"\ncolors = [\"red\", \"blue\"]\nspeed = 2",
                "flashing",
            ),
            (
                "[[layer]]\neffect = \"wave\"\ncolor = \"red\"\ndirection = \"sideways\"",
                "direction",
            ),
            (
                "[[layer]]\neffect = \"wave\"\ncolor = \"red\"\nspeed = 1\nperiod = 2",
                "not both",
            ),
            (
                "[[step]]\n[[step.layer]]\neffect = \"off\"\n[[step]]\nduration = 1\n[[step.layer]]\neffect = \"off\"",
                "needs a duration",
            ),
            ("name = \"x\"", "nothing to show"),
            ("brightness = 2\n[[layer]]\neffect = \"off\"", "outside"),
        ];
        for (text, want) in cases {
            let e = format!("{:#}", parse(text).unwrap_err());
            assert!(e.contains(want), "{text:?}: {e}");
        }
    }

    #[test]
    fn solid_builds_a_valid_scene() {
        let s = parse(&solid("purple", &["keyboard".into(), "mouse".into()]).unwrap()).unwrap();
        assert_eq!(s.steps[0].layers[0].targets.len(), 2);
        assert!(!s.is_animated());
        assert!(solid("blurple", &[]).is_err());
    }

    #[test]
    fn the_shipped_examples_parse() {
        for (name, text) in crate::EXAMPLES {
            parse(text).unwrap_or_else(|e| panic!("example {name}: {e:#}"));
        }
    }
}
