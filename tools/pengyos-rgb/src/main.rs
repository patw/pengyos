//! pengyos-rgb: light shows on this computer's RGB devices (keyboards, mice, GPUs, RAM,
//! motherboards, strips...), described in a scene file a person or an agent writes.
//!
//! The CLI talks to `pengyos-rgb serve` over /run/pengyos-rgb.sock (socket-activated); the
//! daemon drives the devices through OpenRGB's SDK server (openrgb.service).

mod color;
mod daemon;
mod render;
mod scene;
mod sdk;

use anyhow::{Context, Result, anyhow, bail};
use serde_json::{Value, json};
use std::io::{BufRead, BufReader, Read, Write};
use std::os::unix::net::UnixStream;
use std::path::PathBuf;
use std::time::Duration;

pub const EXAMPLES: &[(&str, &str)] = &[
    ("aurora", include_str!("../examples/aurora.toml")),
    ("campfire", include_str!("../examples/campfire.toml")),
    ("starfield", include_str!("../examples/starfield.toml")),
    ("sunset", include_str!("../examples/sunset.toml")),
    ("party", include_str!("../examples/party.toml")),
    ("focus", include_str!("../examples/focus.toml")),
    ("ocean", include_str!("../examples/ocean.toml")),
    ("rainbow", include_str!("../examples/rainbow.toml")),
    ("lava", include_str!("../examples/lava.toml")),
    ("neon", include_str!("../examples/neon.toml")),
    ("code-rain", include_str!("../examples/code-rain.toml")),
    ("storm", include_str!("../examples/storm.toml")),
    ("christmas", include_str!("../examples/christmas.toml")),
    ("halloween", include_str!("../examples/halloween.toml")),
    ("calm", include_str!("../examples/calm.toml")),
];

const DEFAULT_SOCKET: &str = "/run/pengyos-rgb.sock";

const USAGE: &str = "\
pengyos-rgb — light shows on this computer's RGB devices

  pengyos-rgb devices [--json] [--rescan]   the devices, their zones and LED counts
  pengyos-rgb set COLOR [--target T]...     one colour (#rrggbb, a name, hsv(H,S,V))
  pengyos-rgb play FILE|-                   play a scene file (- reads it from stdin)
  pengyos-rgb validate FILE|-               check a scene without playing it
  pengyos-rgb off [--target T]...           LEDs dark
  pengyos-rgb stop                          stop animating; LEDs keep their colours
  pengyos-rgb status [--json]               what is playing, what plays at boot
  pengyos-rgb current                       the playing scene's file
  pengyos-rgb forget                        nothing plays at boot any more
  pengyos-rgb resize DEVICE/ZONE COUNT      how many LEDs are on an addressable header
                                            (OpenRGB cannot see it; 0 until set, kept)
  pengyos-rgb effects                       the effects and their settings
  pengyos-rgb example [NAME]                example scenes (list, or print one)
  pengyos-rgb version

  set, play and off take --keep (also play it after a restart) and --for SECONDS
  (play that long, then hold the last colours).
  Targets: all, a device type (keyboard, mouse, gpu, ram, motherboard, ledstrip,
  cooler, case, headset, mousemat, light, ...), part of a device's name (\"k100\"),
  and /ZONE to narrow to zones (\"motherboard/header 1\").

Scene files are TOML; `pengyos-rgb example aurora` shows one, and
/usr/share/doc/pengyos-rgb/scenes.md describes every key.
";

fn socket_path() -> PathBuf {
    std::env::var_os("PENGYOS_RGB_SOCKET")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(DEFAULT_SOCKET))
}

fn request(req: Value) -> Result<Value> {
    let p = socket_path();
    let mut s = UnixStream::connect(&p).with_context(|| {
        format!("cannot reach the pengyos-rgb daemon at {} (is pengyos-rgb.socket enabled? systemctl status pengyos-rgb.socket)", p.display())
    })?;
    // The first request may start OpenRGB and wait for its device detection.
    s.set_read_timeout(Some(Duration::from_secs(90)))?;
    writeln!(s, "{req}")?;
    let mut line = String::new();
    BufReader::new(s).read_line(&mut line)?;
    if line.trim().is_empty() {
        bail!("the daemon closed the connection without an answer (journalctl -u pengyos-rgb)");
    }
    let v: Value = serde_json::from_str(line.trim())?;
    if v.get("ok").and_then(Value::as_bool) != Some(true) {
        bail!(
            "{}",
            v.get("error").and_then(Value::as_str).unwrap_or("failed")
        );
    }
    Ok(v)
}

fn read_scene(arg: &str) -> Result<String> {
    if arg == "-" {
        let mut s = String::new();
        std::io::stdin().read_to_string(&mut s)?;
        return Ok(s);
    }
    if let Some((_, text)) = EXAMPLES.iter().find(|(n, _)| *n == arg)
        && !std::path::Path::new(arg).exists()
    {
        return Ok(text.to_string());
    }
    std::fs::read_to_string(arg).with_context(|| format!("reading {arg}"))
}

struct Opts {
    json: bool,
    keep: bool,
    rescan: bool,
    seconds: Option<f64>,
    targets: Vec<String>,
    socket: Option<PathBuf>,
    openrgb: Option<String>,
    state: Option<PathBuf>,
    rest: Vec<String>,
}

fn parse_opts(args: &[String]) -> Result<Opts> {
    let mut o = Opts {
        json: false,
        keep: false,
        rescan: false,
        seconds: None,
        targets: vec![],
        socket: None,
        openrgb: None,
        state: None,
        rest: vec![],
    };
    let mut it = args.iter();
    while let Some(a) = it.next() {
        let mut val = |name: &str| {
            it.next()
                .cloned()
                .ok_or_else(|| anyhow!("{name} needs a value"))
        };
        match a.as_str() {
            "--json" => o.json = true,
            "--keep" => o.keep = true,
            "--rescan" => o.rescan = true,
            "--for" => {
                let v = val("--for")?;
                let s: f64 = v
                    .trim_end_matches('s')
                    .parse()
                    .map_err(|_| anyhow!("--for {v}: seconds, e.g. --for 30"))?;
                if !(s > 0.0 && s.is_finite()) {
                    bail!("--for {v}: more than 0 seconds");
                }
                o.seconds = Some(s);
            }
            "--target" | "-t" => o.targets.push(val("--target")?),
            "--socket" => o.socket = Some(PathBuf::from(val("--socket")?)),
            "--openrgb" => o.openrgb = Some(val("--openrgb")?),
            "--state" => o.state = Some(PathBuf::from(val("--state")?)),
            "-h" | "--help" => {
                print!("{USAGE}");
                std::process::exit(0);
            }
            s if s.starts_with("--") => bail!("unknown option {s}\n\n{USAGE}"),
            s => o.rest.push(s.to_string()),
        }
    }
    Ok(o)
}

fn print_play(v: &Value, json_out: bool) {
    if json_out {
        println!("{v}");
        return;
    }
    let name = v["name"].as_str().unwrap_or("scene");
    let lit: Vec<&str> = v["lit"]
        .as_array()
        .map(|a| a.iter().filter_map(Value::as_str).collect())
        .unwrap_or_default();
    if lit.is_empty() {
        println!("{name}: no device matched the scene's targets (pengyos-rgb devices lists them)");
    } else {
        println!("{name} on: {}", lit.join(", "));
    }
    for t in v["unmatched_targets"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
    {
        println!("  note: target {t:?} matches no device here");
    }
    for d in v["unsupported"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
    {
        println!("  note: {d} has no mode that takes colours from software; left as it is");
    }
    if v["kept"].as_bool() == Some(true) {
        println!("  kept: it plays again after a restart (pengyos-rgb forget to undo)");
    }
}

fn main() {
    if let Err(e) = real_main() {
        eprintln!("pengyos-rgb: {e:#}");
        std::process::exit(1);
    }
}

fn real_main() -> Result<()> {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let Some(cmd) = args.first().cloned() else {
        print!("{USAGE}");
        return Ok(());
    };
    let o = parse_opts(&args[1..])?;
    match cmd.as_str() {
        "devices" | "list" => {
            let v = request(json!({"cmd": "devices", "rescan": o.rescan}))?;
            if o.json {
                println!("{}", v["devices"]);
                return Ok(());
            }
            let devs = v["devices"].as_array().cloned().unwrap_or_default();
            if devs.is_empty() {
                println!("no RGB devices found (OpenRGB detected nothing it supports)");
            }
            for d in devs {
                println!(
                    "{}  [{}]  {} LEDs  ({})",
                    d["name"].as_str().unwrap_or("?"),
                    d["type"].as_str().unwrap_or("?"),
                    d["leds"],
                    d["drive"].as_str().unwrap_or("?")
                );
                for z in d["zones"].as_array().into_iter().flatten() {
                    let m = match z.get("matrix") {
                        Some(m) if !m.is_null() => format!(", {}x{} grid", m["width"], m["height"]),
                        _ => String::new(),
                    };
                    let r = match (z["resizable"].as_bool(), z["leds"].as_u64()) {
                        (Some(true), Some(0)) => {
                            "  (addressable: set its LED count with pengyos-rgb resize)"
                        }
                        (Some(true), _) => "  (addressable)",
                        _ => "",
                    };
                    println!(
                        "    zone {:?}: {} LEDs{}{}",
                        z["name"].as_str().unwrap_or("?"),
                        z["leds"],
                        m,
                        r
                    );
                }
            }
        }
        "set" => {
            let color = o.rest.first().ok_or_else(|| {
                anyhow!("set COLOR, e.g. pengyos-rgb set purple --target keyboard")
            })?;
            let text = scene::solid(color, &o.targets)?;
            let v = request(
                json!({"cmd": "play", "scene": text, "keep": o.keep, "seconds": o.seconds}),
            )?;
            print_play(&v, o.json);
        }
        "off" => {
            let text = scene::solid("black", &o.targets)?
                .replace("name = \"set black\"", "name = \"off\"");
            let v = request(
                json!({"cmd": "play", "scene": text, "keep": o.keep, "seconds": o.seconds}),
            )?;
            print_play(&v, o.json);
        }
        "play" => {
            let f = o
                .rest
                .first()
                .ok_or_else(|| anyhow!("play FILE (or - for stdin, or an example name)"))?;
            let text = read_scene(f)?;
            scene::parse(&text)?;
            let v = request(
                json!({"cmd": "play", "scene": text, "keep": o.keep, "seconds": o.seconds}),
            )?;
            print_play(&v, o.json);
        }
        "validate" | "check" => {
            let f = o
                .rest
                .first()
                .ok_or_else(|| anyhow!("validate FILE (or -)"))?;
            let s = scene::parse(&read_scene(f)?)?;
            let len = match s.length() {
                Some(l) if s.looping => format!("{l} s, repeating"),
                Some(l) => format!("{l} s, then holds"),
                None => "until stopped".into(),
            };
            println!(
                "ok: {:?}, {} step(s), {}{}",
                s.name,
                s.steps.len(),
                len,
                if s.is_animated() {
                    ", animated"
                } else {
                    ", still"
                }
            );
        }
        "stop" => {
            let v = request(json!({"cmd": "stop"}))?;
            if o.json {
                println!("{v}");
            } else {
                match v["stopped"].as_str() {
                    Some(n) => println!("stopped {n}; the LEDs keep their colours"),
                    None => println!("nothing was playing"),
                }
            }
        }
        "status" => {
            let v = request(json!({"cmd": "status"}))?;
            if o.json {
                println!("{v}");
            } else {
                match v["playing"].as_str() {
                    Some(n) => println!(
                        "playing: {n}{}",
                        if v["animating"].as_bool() == Some(true) {
                            " (animating)"
                        } else {
                            ""
                        }
                    ),
                    None => println!("playing: nothing"),
                }
                if let Some(l) = v["lit"].as_array() {
                    let names: Vec<&str> = l.iter().filter_map(Value::as_str).collect();
                    if !names.is_empty() {
                        println!("devices: {}", names.join(", "));
                    }
                }
                println!(
                    "at boot: {}",
                    v["kept_for_boot"]
                        .as_str()
                        .unwrap_or("nothing (the devices' own default lighting)")
                );
            }
        }
        "current" => {
            let v = request(json!({"cmd": "current"}))?;
            match v["scene"].as_str() {
                Some(t) => print!("{t}"),
                None => bail!("nothing is playing"),
            }
        }
        "resize" => {
            let (Some(t), Some(n)) = (o.rest.first(), o.rest.get(1)) else {
                bail!(
                    "resize DEVICE/ZONE COUNT, e.g. pengyos-rgb resize \"motherboard/header 1\" 10"
                );
            };
            let n: u64 = n
                .parse()
                .map_err(|_| anyhow!("resize: {n:?} is not a number of LEDs"))?;
            let v = request(json!({"cmd": "resize", "target": t, "leds": n}))?;
            for z in v["resized"]
                .as_array()
                .into_iter()
                .flatten()
                .filter_map(Value::as_str)
            {
                println!("{z}: {n} LEDs (kept; applied whenever OpenRGB starts)");
            }
        }
        "forget" => {
            let v = request(json!({"cmd": "forget"}))?;
            println!(
                "{}",
                if v["forgotten"].as_bool() == Some(true) {
                    "forgotten: nothing plays at boot"
                } else {
                    "nothing was kept"
                }
            );
        }
        "restore" => {
            request(json!({"cmd": "restore"}))?;
        }
        "effects" => {
            for (n, d) in scene::EFFECTS {
                println!("{n:9} {d}");
            }
            println!(
                "\nevery layer also takes: target, opacity (0..1), blend (over, add, max, multiply),"
            );
            println!(
                "phase (shifts the cycle, 0..1), span (\"device\" or \"all\": devices side by side),"
            );
            println!(
                "and speed or period (seconds per cycle). direction: right, left, down, up, out, in."
            );
        }
        "example" | "examples" => match o.rest.first() {
            None => {
                for (n, t) in EXAMPLES {
                    let first = t
                        .lines()
                        .next()
                        .unwrap_or("")
                        .trim_start_matches('#')
                        .trim();
                    println!("{n:10} {first}");
                }
                println!("\npengyos-rgb example NAME prints one; pengyos-rgb play NAME plays it.");
            }
            Some(n) => {
                let (_, t) = EXAMPLES
                    .iter()
                    .find(|(e, _)| e == n)
                    .ok_or_else(|| anyhow!("no example {n:?}"))?;
                print!("{t}");
            }
        },
        "serve" => {
            let (listener, activated) = daemon::listener(o.socket.as_deref())?;
            daemon::run(
                daemon::Config {
                    openrgb: o.openrgb.unwrap_or_else(|| "127.0.0.1:6742".into()),
                    state_dir: o
                        .state
                        .or_else(|| std::env::var_os("STATE_DIRECTORY").map(PathBuf::from))
                        .unwrap_or_else(|| PathBuf::from("/var/lib/pengyos-rgb")),
                    idle_exit: activated.then(|| Duration::from_secs(600)),
                },
                listener,
            )?;
        }
        "version" | "--version" => println!("pengyos-rgb {}", env!("CARGO_PKG_VERSION")),
        "help" | "-h" | "--help" => print!("{USAGE}"),
        other => bail!("unknown command {other:?}\n\n{USAGE}"),
    }
    Ok(())
}
