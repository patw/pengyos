//! `pengyos-lighting` — the "Lighting" app's logic, std + serde_json only.
//!
//! The app is a window over pengyos-rgb's daemon: it sends the same one-line JSON
//! requests as the `pengyos-rgb` command to `/run/pengyos-rgb.sock` (socket-activated;
//! the first request starts the daemon and OpenRGB). The built-in patterns are
//! pengyos-rgb's example scenes, compiled in from `tools/pengyos-rgb/examples`, so
//! the app, the command and an agent share one set.

use serde_json::{json, Value};
use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::UnixStream;
use std::path::PathBuf;
use std::time::Duration;

#[cfg(feature = "cosmic")]
pub mod app;

pub const APP_ID: &str = "io.catbee.pengyos.Lighting";
pub const SOCKET: &str = "/run/pengyos-rgb.sock";

pub fn socket_path() -> PathBuf {
    std::env::var_os("PENGYOS_RGB_SOCKET")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(SOCKET))
}

/// One request to the daemon, one answer back. Blocking: the app runs it off the UI
/// thread. Errors are sentences for the window.
pub fn request(req: &Value) -> Result<Value, String> {
    let p = socket_path();
    let mut s = UnixStream::connect(&p).map_err(|_| {
        "The lighting service is not running. In a terminal: systemctl status pengyos-rgb.socket".to_string()
    })?;
    // The first request may start OpenRGB and wait for its device detection.
    let _ = s.set_read_timeout(Some(Duration::from_secs(90)));
    writeln!(s, "{req}").map_err(|e| format!("Could not talk to the lighting service: {e}"))?;
    let mut line = String::new();
    BufReader::new(s)
        .read_line(&mut line)
        .map_err(|e| format!("No answer from the lighting service: {e}"))?;
    answer(&line)
}

/// Reads the daemon's answer line: Ok(the object) or Err(its error, as a sentence).
pub fn answer(line: &str) -> Result<Value, String> {
    if line.trim().is_empty() {
        return Err(
            "The lighting service stopped without answering (journalctl -u pengyos-rgb).".into(),
        );
    }
    let v: Value = serde_json::from_str(line.trim())
        .map_err(|e| format!("A garbled answer from the lighting service: {e}"))?;
    if v.get("ok").and_then(Value::as_bool) == Some(true) {
        Ok(v)
    } else {
        let e = v
            .get("error")
            .and_then(Value::as_str)
            .unwrap_or("it failed");
        Err(explain(e))
    }
}

/// The daemon's errors in words a person at the window can act on.
fn explain(e: &str) -> String {
    if e.contains("connecting to OpenRGB") {
        "OpenRGB did not start, so the lights cannot be reached. In a terminal: systemctl status openrgb.service".into()
    } else {
        let mut s = e.to_string();
        if let Some(first) = s.get(0..1) {
            s.replace_range(0..1, &first.to_uppercase());
        }
        s
    }
}

// ---------------------------------------------------------------------------------------
// The built-in patterns

pub struct Preset {
    /// The scene's `name`, so the window knows which card is playing.
    pub id: &'static str,
    pub title: &'static str,
    pub blurb: &'static str,
    /// For the card's preview: the pattern's colours, `#rrggbb`.
    pub colors: &'static [&'static str],
    pub scene: &'static str,
}

macro_rules! example {
    ($f:literal) => {
        include_str!(concat!("../../pengyos-rgb/examples/", $f, ".toml"))
    };
}

pub const PRESETS: &[Preset] = &[
    Preset {
        id: "aurora",
        title: "Aurora",
        blurb: "Northern lights drifting across everything",
        colors: &["#00ff7f", "#00b3a4", "#3a00ff", "#8a2be2"],
        scene: example!("aurora"),
    },
    Preset {
        id: "ocean",
        title: "Ocean",
        blurb: "Slow blue and teal swells",
        colors: &["#001a4d", "#0066cc", "#00b3b3"],
        scene: example!("ocean"),
    },
    Preset {
        id: "calm",
        title: "Calm",
        blurb: "One soft blue, slowly breathing",
        colors: &["#00a2ff", "#003355"],
        scene: example!("calm"),
    },
    Preset {
        id: "focus",
        title: "Focus",
        blurb: "Still, soft warm white",
        colors: &["#ffb46b", "#996c40"],
        scene: example!("focus"),
    },
    Preset {
        id: "campfire",
        title: "Campfire",
        blurb: "Warm flicker, embers on the keys",
        colors: &["#8b0000", "#ff4500", "#ffb000"],
        scene: example!("campfire"),
    },
    Preset {
        id: "lava",
        title: "Lava lamp",
        blurb: "Reds and oranges slowly blending",
        colors: &["#ff1a00", "#ff7b00", "#b3003b"],
        scene: example!("lava"),
    },
    Preset {
        id: "sunset",
        title: "Sunset",
        blurb: "Day to dusk to night over two minutes",
        colors: &["#ffd27f", "#ff5e3a", "#c2185b", "#0a0a3a"],
        scene: example!("sunset"),
    },
    Preset {
        id: "starfield",
        title: "Starfield",
        blurb: "A night sky with twinkling stars",
        colors: &["#020018", "#ffffff", "#a0c8ff"],
        scene: example!("starfield"),
    },
    Preset {
        id: "storm",
        title: "Thunderstorm",
        blurb: "Dark clouds, lightning flickering through",
        colors: &["#0a0f2a", "#26304d", "#c8d8ff"],
        scene: example!("storm"),
    },
    Preset {
        id: "rainbow",
        title: "Rainbow",
        blurb: "The colour wheel rolling from device to device",
        colors: &[
            "#ff0000", "#ffff00", "#00ff00", "#00ffff", "#0000ff", "#ff00ff",
        ],
        scene: example!("rainbow"),
    },
    Preset {
        id: "neon",
        title: "Neon",
        blurb: "Pink and cyan, glowing",
        colors: &["#ff00aa", "#00e5ff"],
        scene: example!("neon"),
    },
    Preset {
        id: "code-rain",
        title: "Code rain",
        blurb: "Green streaks falling down the keys",
        colors: &["#001a00", "#00ff41"],
        scene: example!("code-rain"),
    },
    Preset {
        id: "party",
        title: "Party",
        blurb: "Rainbow sweeps, colour flashes, a chase",
        colors: &["#ff00ff", "#00ffff", "#ffff00"],
        scene: example!("party"),
    },
    Preset {
        id: "christmas",
        title: "Christmas",
        blurb: "Red and green with twinkling lights",
        colors: &["#d10000", "#00a832", "#ffd36b"],
        scene: example!("christmas"),
    },
    Preset {
        id: "halloween",
        title: "Halloween",
        blurb: "Purple shadows and orange flame",
        colors: &["#2a0040", "#7a00cc", "#ff6a00"],
        scene: example!("halloween"),
    },
];

pub fn preset(id: &str) -> Option<&'static Preset> {
    PRESETS.iter().find(|p| p.id == id)
}

/// `#rrggbb` → 0..1 channels, for drawing a swatch.
pub fn hex_rgb(s: &str) -> Option<[f32; 3]> {
    let h = s.strip_prefix('#')?;
    if h.len() != 6 {
        return None;
    }
    let n = u32::from_str_radix(h, 16).ok()?;
    Some([
        ((n >> 16) & 255) as f32 / 255.0,
        ((n >> 8) & 255) as f32 / 255.0,
        (n & 255) as f32 / 255.0,
    ])
}

// ---------------------------------------------------------------------------------------
// Scenes the window builds

/// Sets a scene's overall brightness to `pct`% of what the scene asks for: an existing
/// top-level `brightness = x` is scaled, otherwise the key is added at the top (top-level
/// keys must come before the first table).
pub fn with_brightness(scene: &str, pct: u8) -> String {
    let k = f32::from(pct.min(100)) / 100.0;
    let mut out = Vec::new();
    let mut found = false;
    let mut in_tables = false;
    for line in scene.lines() {
        let t = line.trim_start();
        if t.starts_with('[') {
            in_tables = true;
        }
        if !in_tables && !found {
            if let Some(rest) = t.strip_prefix("brightness") {
                let rest = rest.trim_start();
                if let Some(v) = rest.strip_prefix('=') {
                    let num: String = v
                        .trim()
                        .chars()
                        .take_while(|c| c.is_ascii_digit() || *c == '.')
                        .collect();
                    if let Ok(b) = num.parse::<f32>() {
                        out.push(format!("brightness = {}", round3(b * k)));
                        found = true;
                        continue;
                    }
                }
            }
        }
        out.push(line.to_string());
    }
    let mut text = out.join("\n");
    text.push('\n');
    if !found {
        text = format!("brightness = {}\n{text}", round3(k));
    }
    text
}

fn round3(x: f32) -> f32 {
    (x.clamp(0.0, 1.0) * 1000.0).round() / 1000.0
}

/// The "your own" row: one colour and how it moves.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Motion {
    Still,
    Breathe,
    Wave,
    Twinkle,
    Chase,
}

pub const MOTIONS: [&str; 5] = ["Still", "Breathe", "Wave", "Twinkle", "Chase"];

impl Motion {
    pub fn from_index(i: usize) -> Motion {
        [
            Motion::Still,
            Motion::Breathe,
            Motion::Wave,
            Motion::Twinkle,
            Motion::Chase,
        ][i.min(4)]
    }
    pub fn index(self) -> usize {
        self as usize
    }
}

/// Colours offered for "your own", with names for the tooltip and the scene name.
pub const COLORS: &[(&str, &str)] = &[
    ("Red", "#ff0000"),
    ("Orange", "#ff6a00"),
    ("Amber", "#ffbf00"),
    ("Yellow", "#ffff00"),
    ("Lime", "#80ff00"),
    ("Green", "#00ff00"),
    ("Teal", "#00ff99"),
    ("Cyan", "#00ffff"),
    ("Sky", "#00a2ff"),
    ("Blue", "#0000ff"),
    ("Purple", "#8000ff"),
    ("Magenta", "#ff00ff"),
    ("Pink", "#ff3399"),
    ("Warm white", "#ffb46b"),
    ("White", "#ffffff"),
];

pub fn custom_scene(color: &str, motion: Motion) -> String {
    let name = COLORS
        .iter()
        .find(|(_, h)| *h == color)
        .map(|(n, _)| n.to_lowercase())
        .unwrap_or_else(|| color.to_string());
    let label = MOTIONS[motion.index()].to_lowercase();
    let layer = match motion {
        Motion::Still => format!("effect = \"solid\"\ncolor = \"{color}\"\n"),
        Motion::Breathe => format!("effect = \"breathe\"\ncolor = \"{color}\"\nperiod = 5\nmin = 0.1\n"),
        Motion::Wave => format!("effect = \"wave\"\ncolor = \"{color}\"\nbackground = \"#000000\"\nspeed = 0.3\nspan = \"all\"\n"),
        Motion::Twinkle => format!("effect = \"twinkle\"\ncolors = [\"{color}\"]\ndensity = 0.2\nspeed = 0.6\n"),
        Motion::Chase => format!("effect = \"chase\"\ncolors = [\"{color}\"]\nspeed = 0.6\nlength = 0.35\nspan = \"all\"\n"),
    };
    format!("name = \"{name} {label}\"\n\n[[layer]]\n{layer}")
}

pub fn off_scene() -> &'static str {
    "name = \"off\"\n\n[[layer]]\neffect = \"off\"\n"
}

// ---------------------------------------------------------------------------------------
// What the daemon reports

#[derive(Clone, Debug, Default, PartialEq)]
pub struct Status {
    pub playing: Option<String>,
    pub animating: bool,
    pub lit: Vec<String>,
    pub kept: Option<String>,
}

pub fn parse_status(v: &Value) -> Status {
    Status {
        playing: v["playing"].as_str().map(str::to_string),
        animating: v["animating"].as_bool().unwrap_or(false),
        lit: v["lit"]
            .as_array()
            .map(|a| {
                a.iter()
                    .filter_map(Value::as_str)
                    .map(str::to_string)
                    .collect()
            })
            .unwrap_or_default(),
        kept: v["kept_for_boot"].as_str().map(str::to_string),
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Zone {
    pub name: String,
    pub leds: u64,
    pub resizable: bool,
    pub max: u64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Device {
    pub name: String,
    pub kind: String,
    pub leds: u64,
    pub drive: String,
    pub zones: Vec<Zone>,
}

pub fn parse_devices(v: &Value) -> Vec<Device> {
    v["devices"]
        .as_array()
        .into_iter()
        .flatten()
        .map(|d| Device {
            name: d["name"].as_str().unwrap_or("?").to_string(),
            kind: d["type"].as_str().unwrap_or("device").to_string(),
            leds: d["leds"].as_u64().unwrap_or(0),
            drive: d["drive"].as_str().unwrap_or("").to_string(),
            zones: d["zones"]
                .as_array()
                .into_iter()
                .flatten()
                .map(|z| Zone {
                    name: z["name"].as_str().unwrap_or("?").to_string(),
                    leds: z["leds"].as_u64().unwrap_or(0),
                    resizable: z["resizable"].as_bool().unwrap_or(false),
                    max: z["leds_max"].as_u64().unwrap_or(0),
                })
                .collect(),
        })
        .collect()
}

/// A device type in words for the window.
pub fn kind_label(kind: &str) -> &str {
    match kind {
        "gpu" => "Graphics card",
        "ram" => "Memory",
        "motherboard" => "Motherboard",
        "keyboard" => "Keyboard",
        "mouse" => "Mouse",
        "ledstrip" => "LED strip",
        "cooler" => "Cooler",
        "mousemat" => "Mouse mat",
        "headset" => "Headset",
        "headset-stand" => "Headset stand",
        "light" => "Light",
        "case" => "Case",
        "speaker" => "Speaker",
        "gamepad" => "Gamepad",
        "keypad" => "Keypad",
        "monitor" => "Monitor",
        "laptop" => "Laptop",
        _ => "Device",
    }
}

/// "1 LED", "12 LEDs".
pub fn leds(n: u64) -> String {
    if n == 1 {
        "1 LED".into()
    } else {
        format!("{n} LEDs")
    }
}

/// A scene name as a heading: "pink breathe" → "Pink breathe".
pub fn capitalised(s: &str) -> String {
    let mut c = s.chars();
    c.next()
        .map(|f| f.to_uppercase().chain(c).collect())
        .unwrap_or_default()
}

/// The `DEVICE/ZONE` target the daemon's resize takes, from the names it reported.
pub fn zone_target(device: &str, zone: &str) -> String {
    format!("{device}/{zone}")
}

/// What is wrong with a typed LED count, if anything.
pub fn led_count_problem(typed: &str, max: u64) -> Option<String> {
    match typed.trim().parse::<u64>() {
        Err(_) => Some("Type how many LEDs, as a number.".into()),
        Ok(n) if n > max => Some(format!("At most {max} LEDs on this header.")),
        Ok(_) => None,
    }
}

// ---------------------------------------------------------------------------------------
// Another OpenRGB

/// The person's own OpenRGB (the OpenRGB app, often the Flatpak), running now or set to
/// start at login. It drives the same devices as the system's OpenRGB, so the two fight:
/// whichever writes last wins, and the lights stop following Lighting.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Rival {
    pub running: bool,
    /// Login-autostart entries that start it.
    pub autostart: Vec<PathBuf>,
}

impl Rival {
    pub fn any(&self) -> bool {
        self.running || !self.autostart.is_empty()
    }
}

/// Whether an autostart entry's text starts OpenRGB and is not switched off.
pub fn autostart_starts_openrgb(text: &str) -> bool {
    let mut exec = false;
    for line in text.lines() {
        let l = line.trim();
        let low = l.to_ascii_lowercase();
        if low.starts_with("exec=") && low.contains("openrgb") {
            exec = true;
        }
        if low == "hidden=true" || low == "x-gnome-autostart-enabled=false" {
            return false;
        }
    }
    exec
}

fn autostart_dir() -> Option<PathBuf> {
    let base = std::env::var_os("XDG_CONFIG_HOME")
        .map(PathBuf::from)
        .or_else(|| std::env::var_os("HOME").map(|h| PathBuf::from(h).join(".config")))?;
    Some(base.join("autostart"))
}

/// Looks for the person's own OpenRGB: a process of this user named `openrgb` (the
/// system's runs as the `openrgb` user, so it is never counted) and autostart entries.
pub fn find_rival() -> Rival {
    use std::os::unix::fs::MetadataExt;
    let me = std::fs::metadata("/proc/self").map(|m| m.uid()).ok();
    let running = std::fs::read_dir("/proc")
        .into_iter()
        .flatten()
        .flatten()
        .filter(|e| {
            e.file_name()
                .to_string_lossy()
                .bytes()
                .all(|b| b.is_ascii_digit())
        })
        .any(|e| {
            let p = e.path();
            let mine = std::fs::metadata(&p)
                .map(|m| Some(m.uid()) == me)
                .unwrap_or(false);
            mine && std::fs::read_to_string(p.join("comm"))
                .is_ok_and(|c| c.trim().eq_ignore_ascii_case("openrgb"))
        });
    let mut autostart: Vec<PathBuf> = autostart_dir()
        .and_then(|d| std::fs::read_dir(d).ok())
        .into_iter()
        .flatten()
        .flatten()
        .map(|e| e.path())
        .filter(|p| p.extension().is_some_and(|x| x == "desktop"))
        .filter(|p| std::fs::read_to_string(p).is_ok_and(|t| autostart_starts_openrgb(&t)))
        .collect();
    autostart.sort();
    Rival { running, autostart }
}

/// Stops OpenRGB starting at login: each entry is renamed `NAME.desktop.off` (autostart
/// only reads `.desktop` files), so it can be put back by renaming it again.
pub fn disable_autostart(entries: &[PathBuf]) -> Result<String, String> {
    for p in entries {
        let mut off = p.clone().into_os_string();
        off.push(".off");
        std::fs::rename(p, &off).map_err(|e| format!("Could not change {}: {e}", p.display()))?;
    }
    Ok(
        "OpenRGB no longer starts when you log in. Quit it now too (also from its tray icon)."
            .into(),
    )
}

pub fn play_request(scene: &str, keep: bool) -> Value {
    json!({"cmd": "play", "scene": scene, "keep": keep})
}

pub fn resize_request(target: &str, leds: u64) -> Value {
    json!({"cmd": "resize", "target": target, "leds": leds})
}

#[cfg(test)]
mod tests;
