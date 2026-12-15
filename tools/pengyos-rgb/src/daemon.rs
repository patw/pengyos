//! `pengyos-rgb serve`: holds the connection to OpenRGB and draws the current scene.
//!
//! One engine thread owns the OpenRGB client and the frame loop; each control connection
//! gets a thread that reads one JSON request line, hands it to the engine and writes the
//! JSON answer line. Started by pengyos-rgb.socket on the first request; exits after ten
//! idle minutes when nothing is animating (the lights keep their last colours).

use crate::render::{self, Canvas};
use crate::scene::{self, Scene};
use crate::sdk::{self, Client, Device};
use anyhow::{Context, Result, anyhow, bail};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::io::{BufRead, BufReader, Write};
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::PathBuf;
use std::sync::mpsc::{RecvTimeoutError, Sender, channel};
use std::thread;
use std::time::{Duration, Instant};

pub struct Config {
    pub openrgb: String,
    pub state_dir: PathBuf,
    pub idle_exit: Option<Duration>,
}

type Reply = Sender<Value>;

/// How a device gets its colours.
#[derive(Clone)]
enum Drive {
    /// A per-LED (Direct) mode: every LED its own colour, as often as we like.
    PerLed,
    /// Only a mode with one colour for the whole device (some Static-only devices):
    /// the average colour, a few times a second.
    Single { mode_idx: usize, mode: sdk::Mode },
    /// Nothing we can drive.
    Unsupported,
}

fn choose_drive(d: &Device) -> (Drive, Option<usize>) {
    let per_led = d.find_mode("direct").or_else(|| {
        d.modes.iter().position(|m| {
            m.color_mode == sdk::COLOR_MODE_PER_LED
                || m.flags & sdk::MODE_FLAG_HAS_PER_LED_COLOR != 0
        })
    });
    if let Some(i) = per_led {
        return (Drive::PerLed, Some(i));
    }
    let single = d
        .find_mode("static")
        .filter(|&i| d.modes[i].colors_max >= 1)
        .or_else(|| {
            d.modes.iter().position(|m| {
                m.flags & sdk::MODE_FLAG_HAS_MODE_SPECIFIC_COLOR != 0 && m.colors_max >= 1
            })
        });
    if let Some(i) = single {
        let mut mode = d.modes[i].clone();
        mode.color_mode = sdk::COLOR_MODE_MODE_SPECIFIC;
        if mode.colors.is_empty() {
            mode.colors = vec![0; mode.colors_min.max(1) as usize];
        }
        return (Drive::Single { mode_idx: i, mode }, Some(i));
    }
    (Drive::Unsupported, None)
}

fn drive_name(d: &Drive) -> &'static str {
    match d {
        Drive::PerLed => "per-led",
        Drive::Single { .. } => "single-colour",
        Drive::Unsupported => "unsupported",
    }
}

struct Show {
    scene: Scene,
    text: String,
    canvases: Vec<Canvas>,
    started: Instant,
    until: Option<Instant>,
    finished: bool,
}

struct Engine {
    cfg: Config,
    client: Option<Client>,
    devices: Vec<Device>,
    drives: HashMap<u32, Drive>,
    /// Devices already switched to the mode we drive them in.
    prepared: HashMap<u32, bool>,
    last_sent: HashMap<u32, Vec<u32>>,
    last_time: HashMap<u32, Instant>,
    show: Option<Show>,
    last_activity: Instant,
    frames: u64,
}

fn keep_path(cfg: &Config) -> PathBuf {
    cfg.state_dir.join("keep.toml")
}

fn sizes_path(cfg: &Config) -> PathBuf {
    cfg.state_dir.join("zones.json")
}

/// A zone's identity across restarts: device name, where it is attached, zone name.
fn zone_key(d: &Device, zone: &str) -> String {
    format!("{}|{}|{}", d.name, d.location, zone)
}

fn load_sizes(cfg: &Config) -> serde_json::Map<String, Value> {
    std::fs::read_to_string(sizes_path(cfg))
        .ok()
        .and_then(|t| serde_json::from_str::<Value>(&t).ok())
        .and_then(|v| v.as_object().cloned())
        .unwrap_or_default()
}

impl Engine {
    fn connected(&mut self) -> Result<()> {
        if self.client.as_ref().is_some_and(|c| !c.is_closed()) {
            return Ok(());
        }
        self.client = None;
        self.prepared.clear();
        self.last_sent.clear();
        // OpenRGB may only just have been started (pengyos-rgb.service wants it): wait for it.
        let deadline = Instant::now() + Duration::from_secs(30);
        let client = loop {
            match Client::connect(&self.cfg.openrgb, "pengyos-rgb") {
                Ok(c) => break c,
                Err(e) if Instant::now() < deadline => {
                    let _ = e;
                    thread::sleep(Duration::from_millis(500));
                }
                Err(e) => {
                    return Err(e.context(
                        "is openrgb.service running? (systemctl status openrgb.service)",
                    ));
                }
            }
        };
        self.client = Some(client);
        self.settle()?;
        self.apply_sizes()?;
        Ok(())
    }

    /// Addressable headers start at 0 LEDs every time OpenRGB starts; give them the
    /// counts set with `pengyos-rgb resize`.
    fn apply_sizes(&mut self) -> Result<()> {
        let sizes = load_sizes(&self.cfg);
        if sizes.is_empty() {
            return Ok(());
        }
        let mut todo = Vec::new();
        for d in &self.devices {
            for (zi, z) in d.zones.iter().enumerate() {
                if let Some(n) = sizes.get(&zone_key(d, &z.name)).and_then(Value::as_u64)
                    && z.resizable
                    && z.leds as u64 != n
                {
                    todo.push((d.index, zi, n as u32));
                }
            }
        }
        if todo.is_empty() {
            return Ok(());
        }
        let c = self
            .client
            .as_mut()
            .ok_or_else(|| anyhow!("not connected"))?;
        for (dev, zi, n) in todo {
            c.resize_zone(dev, zi, n)?;
        }
        self.fetch_devices()?;
        Ok(())
    }

    fn resize(&mut self, target: &str, leds: u32) -> Result<Value> {
        let t = scene::parse_target(target)?;
        let Some(zname) = t.zone.clone() else {
            bail!(
                "resize needs a zone: DEVICE/ZONE, e.g. \"motherboard/header 1\" (pengyos-rgb devices shows the zone names)"
            );
        };
        self.connected()?;
        let mut hits = Vec::new();
        for d in &self.devices {
            if !render::device_matches(&t, d) {
                continue;
            }
            for (zi, z) in d.zones.iter().enumerate() {
                if z.name.to_ascii_lowercase().contains(zname.as_str()) {
                    if !z.resizable {
                        bail!(
                            "{} / {}: its LED count is fixed ({})",
                            d.name,
                            z.name,
                            z.leds
                        );
                    }
                    if leds > z.leds_max {
                        bail!("{} / {}: at most {} LEDs", d.name, z.name, z.leds_max);
                    }
                    hits.push((
                        d.index,
                        zi,
                        zone_key(d, &z.name),
                        format!("{} / {}", d.name, z.name),
                    ));
                }
            }
        }
        if hits.is_empty() {
            bail!("no zone matches {target:?} (pengyos-rgb devices shows the zone names)");
        }
        let mut sizes = load_sizes(&self.cfg);
        let c = self
            .client
            .as_mut()
            .ok_or_else(|| anyhow!("not connected"))?;
        for (dev, zi, key, _) in &hits {
            c.resize_zone(*dev, *zi, leds)?;
            sizes.insert(key.clone(), json!(leds));
        }
        std::fs::create_dir_all(&self.cfg.state_dir).ok();
        std::fs::write(
            sizes_path(&self.cfg),
            serde_json::to_string_pretty(&Value::Object(sizes))?,
        )
        .with_context(|| format!("saving {}", sizes_path(&self.cfg).display()))?;
        thread::sleep(Duration::from_millis(200));
        self.after_list_change();
        Ok(
            json!({"ok": true, "resized": hits.iter().map(|h| h.3.clone()).collect::<Vec<_>>(), "leds": leds}),
        )
    }

    /// Detection runs after OpenRGB starts listening; wait until the device list stops
    /// changing (2 s quiet, 25 s at most) so a fresh start does not miss devices.
    fn settle(&mut self) -> Result<()> {
        let start = Instant::now();
        let mut last = self.fetch_devices()?.len();
        let mut quiet = Instant::now();
        while quiet.elapsed() < Duration::from_secs(2) && start.elapsed() < Duration::from_secs(25)
        {
            thread::sleep(Duration::from_millis(250));
            let changed = self.client.as_ref().is_some_and(|c| c.take_list_changed());
            if changed {
                let n = self.fetch_devices()?.len();
                if n != last {
                    last = n;
                }
                quiet = Instant::now();
            }
        }
        if self.devices.is_empty() {
            // One more look: a server that had finished detecting long ago answers at once.
            self.fetch_devices()?;
        }
        Ok(())
    }

    fn fetch_devices(&mut self) -> Result<&Vec<Device>> {
        let c = self
            .client
            .as_mut()
            .ok_or_else(|| anyhow!("not connected"))?;
        self.devices = c.devices()?;
        self.drives = self
            .devices
            .iter()
            .map(|d| (d.index, choose_drive(d).0))
            .collect();
        self.prepared.clear();
        self.last_sent.clear();
        Ok(&self.devices)
    }

    fn devices_json(&self) -> Value {
        Value::Array(
            self.devices
                .iter()
                .map(|d| {
                    let mut v = serde_json::to_value(d).unwrap_or(Value::Null);
                    if let Some(o) = v.as_object_mut() {
                        o.insert(
                            "modes".into(),
                            json!(d.modes.iter().map(|m| m.name.clone()).collect::<Vec<_>>()),
                        );
                        o.insert(
                            "active_mode".into(),
                            json!(d.modes.get(d.active_mode as usize).map(|m| m.name.clone())),
                        );
                        o.insert(
                            "drive".into(),
                            json!(drive_name(
                                self.drives.get(&d.index).unwrap_or(&Drive::Unsupported)
                            )),
                        );
                    }
                    v
                })
                .collect(),
        )
    }

    fn play(&mut self, text: &str, keep: bool, seconds: Option<f64>) -> Result<Value> {
        let scene = scene::parse(text)?;
        self.connected()?;
        let canvases = render::canvases(&scene, &self.devices);
        let lit: Vec<String> = canvases
            .iter()
            .filter(|c| c.is_lit_by_scene())
            .map(|c| c.device.name.clone())
            .collect();
        let mut unmatched = Vec::new();
        for st in &scene.steps {
            for l in &st.layers {
                for t in &l.targets {
                    if !self.devices.iter().any(|d| render::device_matches(t, d)) {
                        let s = match &t.zone {
                            Some(z) => format!("{}/{}", t.device, z),
                            None => t.device.clone(),
                        };
                        if !unmatched.contains(&s) {
                            unmatched.push(s);
                        }
                    }
                }
            }
        }
        let unsupported: Vec<String> = canvases
            .iter()
            .filter(|c| {
                c.is_lit_by_scene()
                    && matches!(self.drives.get(&c.device.index), Some(Drive::Unsupported))
            })
            .map(|c| c.device.name.clone())
            .collect();
        if keep {
            std::fs::create_dir_all(&self.cfg.state_dir).ok();
            let p = keep_path(&self.cfg);
            std::fs::write(&p, text).with_context(|| format!("saving {}", p.display()))?;
        }
        let animated = scene.is_animated();
        let length = scene.length();
        let name = scene.name.clone();
        self.show = Some(Show {
            scene,
            text: text.to_string(),
            canvases,
            started: Instant::now(),
            until: seconds.map(|s| Instant::now() + Duration::from_secs_f64(s.max(0.0))),
            finished: false,
        });
        self.last_time.clear();
        self.tick(true)?;
        Ok(json!({
            "ok": true,
            "name": name,
            "lit": lit,
            "unmatched_targets": unmatched,
            "unsupported": unsupported,
            "animated": animated,
            "loop_seconds": length,
            "kept": keep,
        }))
    }

    fn prepare(&mut self, idx: u32) -> Result<()> {
        if self.prepared.get(&idx).copied().unwrap_or(false) {
            return Ok(());
        }
        let Some(dev) = self.devices.iter().find(|d| d.index == idx) else {
            return Ok(());
        };
        let (drive, mode_idx) = choose_drive(dev);
        let c = self
            .client
            .as_mut()
            .ok_or_else(|| anyhow!("not connected"))?;
        if let (Drive::PerLed, Some(i)) = (&drive, mode_idx) {
            let mut m = dev.modes[i].clone();
            m.color_mode = sdk::COLOR_MODE_PER_LED;
            c.update_mode(idx, i, &m)?;
        }
        self.drives.insert(idx, drive);
        self.prepared.insert(idx, true);
        Ok(())
    }

    /// Draws the current frame on every device the scene lights, as often as each device
    /// takes (fast HID devices at the scene's rate, I2C ones at 10 a second at most,
    /// single-colour ones at 4) and only when the colours changed.
    fn tick(&mut self, force: bool) -> Result<()> {
        let Some(show) = self.show.as_mut() else {
            return Ok(());
        };
        if show.finished && !force {
            return Ok(());
        }
        let now = Instant::now();
        let mut t = now.duration_since(show.started).as_secs_f32();
        if let Some(u) = show.until
            && now >= u
        {
            t = u.duration_since(show.started).as_secs_f32();
            show.finished = true;
        }
        if !show.scene.is_animated() {
            show.finished = true;
        }
        let fps = show.scene.fps as f32;
        let mut work: Vec<(u32, Vec<crate::color::Rgb>)> = Vec::new();
        for c in &show.canvases {
            if !c.is_lit_by_scene() {
                continue;
            }
            let idx = c.device.index;
            let rate = match self.drives.get(&idx) {
                Some(Drive::Unsupported) | None => continue,
                Some(Drive::Single { .. }) => fps.min(4.0),
                Some(Drive::PerLed) if c.device.is_slow_bus() => fps.min(10.0),
                Some(Drive::PerLed) => fps,
            };
            if !force
                && let Some(last) = self.last_time.get(&idx)
                && now.duration_since(*last).as_secs_f32() < 1.0 / rate - 0.002
            {
                continue;
            }
            work.push((idx, render::frame(&show.scene, c, t)));
        }
        for (idx, colors) in work {
            self.prepare(idx)?;
            let packed: Vec<u32> = colors.iter().map(|c| sdk::pack(c.to_bytes())).collect();
            if !force && self.last_sent.get(&idx) == Some(&packed) {
                self.last_time.insert(idx, now);
                continue;
            }
            let c = self
                .client
                .as_mut()
                .ok_or_else(|| anyhow!("not connected"))?;
            match self.drives.get(&idx).cloned() {
                Some(Drive::PerLed) => c.update_leds(idx, &packed)?,
                Some(Drive::Single { mode_idx, mut mode }) => {
                    let n = colors.len().max(1) as f32;
                    let avg = colors
                        .iter()
                        .fold(crate::color::BLACK, |a, b| a.add(b.scale(1.0 / n)));
                    for slot in mode.colors.iter_mut() {
                        *slot = sdk::pack(avg.to_bytes());
                    }
                    c.update_mode(idx, mode_idx, &mode)?;
                }
                _ => {}
            }
            self.frames += 1;
            self.last_sent.insert(idx, packed);
            self.last_time.insert(idx, now);
        }
        Ok(())
    }

    fn animating(&self) -> bool {
        self.show.as_ref().is_some_and(|s| !s.finished)
    }

    fn status(&self) -> Value {
        let kept = std::fs::read_to_string(keep_path(&self.cfg))
            .ok()
            .and_then(|t| scene::parse(&t).ok())
            .map(|s| s.name);
        json!({
            "ok": true,
            "playing": self.show.as_ref().map(|s| s.scene.name.clone()),
            "animating": self.animating(),
            "seconds": self.show.as_ref().map(|s| s.started.elapsed().as_secs_f64().round()),
            "lit": self.show.as_ref().map(|s| s.canvases.iter().filter(|c| c.is_lit_by_scene()).map(|c| c.device.name.clone()).collect::<Vec<_>>()),
            "kept_for_boot": kept,
            "openrgb_connected": self.client.as_ref().is_some_and(|c| !c.is_closed()),
            "frames_sent": self.frames,
        })
    }

    fn handle(&mut self, req: &Value) -> Result<Value> {
        let cmd = req.get("cmd").and_then(Value::as_str).unwrap_or("");
        match cmd {
            "devices" => {
                self.connected()?;
                if req.get("rescan").and_then(Value::as_bool).unwrap_or(false) {
                    self.fetch_devices()?;
                }
                Ok(json!({"ok": true, "devices": self.devices_json()}))
            }
            "play" => {
                let text = req
                    .get("scene")
                    .and_then(Value::as_str)
                    .ok_or_else(|| anyhow!("play: no scene"))?;
                let keep = req.get("keep").and_then(Value::as_bool).unwrap_or(false);
                let secs = req.get("seconds").and_then(Value::as_f64);
                self.play(text, keep, secs)
            }
            "stop" => {
                let name = self.show.take().map(|s| s.scene.name);
                Ok(json!({"ok": true, "stopped": name}))
            }
            "restore" => {
                let p = keep_path(&self.cfg);
                match std::fs::read_to_string(&p) {
                    Ok(text) => self.play(&text, false, None),
                    Err(_) => Ok(json!({"ok": true, "restored": Value::Null})),
                }
            }
            "forget" => {
                let p = keep_path(&self.cfg);
                let had = std::fs::remove_file(&p).is_ok();
                Ok(json!({"ok": true, "forgotten": had}))
            }
            "status" => Ok(self.status()),
            "resize" => {
                let target = req
                    .get("target")
                    .and_then(Value::as_str)
                    .ok_or_else(|| anyhow!("resize: no target"))?;
                let n = req
                    .get("leds")
                    .and_then(Value::as_u64)
                    .ok_or_else(|| anyhow!("resize: no LED count"))?;
                self.resize(target, u32::try_from(n)?)
            }
            "current" => {
                Ok(json!({"ok": true, "scene": self.show.as_ref().map(|s| s.text.clone())}))
            }
            other => bail!("unknown request {other:?}"),
        }
    }

    fn after_list_change(&mut self) {
        if self.fetch_devices().is_ok() {
            if let Some(show) = self.show.as_mut() {
                show.canvases = render::canvases(&show.scene, &self.devices);
                show.finished = false;
            }
            let _ = self.tick(true);
        }
    }
}

fn serve_conn(stream: UnixStream, tx: Sender<(Value, Reply)>) {
    let mut w = match stream.try_clone() {
        Ok(w) => w,
        Err(_) => return,
    };
    let mut r = BufReader::new(stream);
    let mut line = String::new();
    while r.read_line(&mut line).map(|n| n > 0).unwrap_or(false) {
        let req: Value = match serde_json::from_str(line.trim()) {
            Ok(v) => v,
            Err(e) => json!({"cmd": "", "parse_error": e.to_string()}),
        };
        line.clear();
        let (rtx, rrx) = channel();
        if tx.send((req, rtx)).is_err() {
            return;
        }
        let ans = rrx
            .recv()
            .unwrap_or_else(|_| json!({"ok": false, "error": "daemon stopping"}));
        if writeln!(w, "{ans}").is_err() {
            return;
        }
    }
}

pub fn run(cfg: Config, listener: UnixListener) -> Result<()> {
    let (tx, rx) = channel::<(Value, Reply)>();
    {
        let tx = tx.clone();
        thread::spawn(move || {
            for s in listener.incoming().flatten() {
                let tx = tx.clone();
                thread::spawn(move || serve_conn(s, tx));
            }
        });
    }
    drop(tx);
    let mut e = Engine {
        cfg,
        client: None,
        devices: vec![],
        drives: HashMap::new(),
        prepared: HashMap::new(),
        last_sent: HashMap::new(),
        last_time: HashMap::new(),
        show: None,
        last_activity: Instant::now(),
        frames: 0,
    };
    loop {
        let wait = if e.animating() {
            Duration::from_millis(5)
        } else {
            Duration::from_millis(500)
        };
        match rx.recv_timeout(wait) {
            Ok((req, reply)) => {
                e.last_activity = Instant::now();
                let ans = match req.get("parse_error") {
                    Some(err) => {
                        json!({"ok": false, "error": format!("not a JSON request: {err}")})
                    }
                    None => e
                        .handle(&req)
                        .unwrap_or_else(|err| json!({"ok": false, "error": format!("{err:#}")})),
                };
                let _ = reply.send(ans);
            }
            Err(RecvTimeoutError::Timeout) => {}
            Err(RecvTimeoutError::Disconnected) => break,
        }
        if e.client.as_ref().is_some_and(|c| c.take_list_changed()) {
            e.after_list_change();
        }
        if e.client.as_ref().is_none_or(|c| c.is_closed()) && e.show.is_some() {
            // OpenRGB restarted (or a previous draw dropped the connection):
            // reconnect, wait for device detection, and carry on drawing.
            if e.connected().is_ok() {
                e.after_list_change();
            } else {
                thread::sleep(Duration::from_secs(1));
            }
        }
        if e.animating() && e.client.is_some() {
            if let Err(err) = e.tick(false) {
                eprintln!("pengyos-rgb: drawing failed: {err:#}");
                e.client = None;
            }
        } else if let Some(idle) = e.cfg.idle_exit
            && e.last_activity.elapsed() > idle
        {
            eprintln!("pengyos-rgb: idle, exiting (the lights keep their colours)");
            break;
        }
    }
    Ok(())
}

/// The listening socket: systemd's (socket activation), else bind `path` ourselves.
pub fn listener(path: Option<&std::path::Path>) -> Result<(UnixListener, bool)> {
    use std::os::fd::FromRawFd;
    let fds = std::env::var("LISTEN_FDS")
        .ok()
        .and_then(|v| v.parse::<i32>().ok())
        .unwrap_or(0);
    let pid_ok = std::env::var("LISTEN_PID")
        .ok()
        .and_then(|v| v.parse::<u32>().ok())
        == Some(std::process::id());
    if fds >= 1 && pid_ok && path.is_none() {
        // SAFETY: systemd passes the listening socket as fd 3 (SD_LISTEN_FDS_START).
        let l = unsafe { UnixListener::from_raw_fd(3) };
        return Ok((l, true));
    }
    let p = path.ok_or_else(|| anyhow!("no socket from systemd; pass --socket PATH"))?;
    let _ = std::fs::remove_file(p);
    Ok((
        UnixListener::bind(p).with_context(|| format!("binding {}", p.display()))?,
        false,
    ))
}
