//! pengyos-screen: an agent (or a script) sees and drives this desktop, after the
//! person allowed it. See spec.md.
//!
//! One binary, two roles. The CLI sends one JSON request per command over
//! $XDG_RUNTIME_DIR/pengyos-screen/sock; `pengyos-screen serve`, started on the
//! first request by pengyos-screen.socket (a user unit, enabled by `allow`),
//! holds the portal session, answers, and exits after 10 idle minutes.

mod keys;
mod portal;
mod proto;
mod windows;

use std::io::{BufRead, BufReader, Write};
use std::os::unix::fs::{MetadataExt, PermissionsExt};
use std::path::{Path, PathBuf};
use std::process::{Command, ExitCode};
use std::sync::Arc;
use std::time::{Duration, Instant};

use anyhow::{anyhow, Result};
use serde_json::{json, Value};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt};
use tokio::sync::Mutex;

use proto::{err, ok, Request, BTN_LEFT, BTN_MIDDLE, BTN_RIGHT};

const PROG: &str = "pengyos-screen";
/// How long an unused session stays open (PENGYOS_SCREEN_IDLE seconds overrides it, for tests).
fn idle() -> Duration {
    Duration::from_secs(std::env::var("PENGYOS_SCREEN_IDLE").ok().and_then(|v| v.parse().ok()).unwrap_or(600))
}
const SOCKET_UNIT: &str = "pengyos-screen.socket";
const SERVICE_UNIT: &str = "pengyos-screen.service";
// The portal's permission store, as `pengyos-remote approve` writes it.
const STORE: [&str; 3] = [
    "org.freedesktop.impl.portal.PermissionStore",
    "/org/freedesktop/impl/portal/PermissionStore",
    "org.freedesktop.impl.portal.PermissionStore",
];
const TABLE: &str = "remote-desktop";

const USAGE: &str = "usage: pengyos-screen COMMAND
  status [--json]             allowed? a session open? locked? which display
  allow [--output NAME]       the person's consent (at the desktop: COSMIC asks;
                              over SSH: --output names the display to share)
  revoke                      withdraw it
  shot [FILE] [--crop X Y W H] [--scale 0.5] [--json]
                              PNG of the screen (default ~/.cache/pengyos-screen/shot.png).
                              --scale is the picture's size as a fraction: 0.5 is half
                              size, 2 is twice (for reading small text). --json adds
                              scale (screen X = origin + x*scale), screen (the output
                              in its own pixels) and input (the size input takes:
                              differs from screen under display scaling)
  wait [--change] [--region X Y W H] [--settle 0.3] [--timeout 10]
                              until the screen (or region) stops changing; --change:
                              first until it changes at all
  click X Y [--right|--middle] [--double]
  move X Y
  drag X1 Y1 X2 Y2
  scroll X Y [--up N|--down N]
  type TEXT                   text as written, whatever the keyboard layout
  key COMBO...                ctrl+s  Return  alt+F4  super  shift+Tab
  windows [--json]            the open windows: title, app id, and on COSMIC the
                              focused one (the `*`): where `type` will land
  version                     the version this binary is
X Y are pixels of `shot`'s picture, 0 0 at the top left.

Where a window is comes from the picture. `focused` is null on a compositor
that does not offer COSMIC's toplevel protocol.";

pub fn state_dir() -> PathBuf {
    std::env::var_os("XDG_STATE_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(std::env::var("HOME").unwrap_or_default()).join(".local/state"))
        .join(PROG)
}

fn runtime_dir() -> PathBuf {
    std::env::var_os("XDG_RUNTIME_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(format!("/run/user/{}", uid())))
        .join(PROG)
}

fn socket_path() -> PathBuf {
    runtime_dir().join("sock")
}

fn uid() -> u32 {
    std::fs::metadata("/proc/self").map(|m| m.uid()).unwrap_or(0)
}

fn private_dir(d: &Path) -> Result<()> {
    std::fs::create_dir_all(d)?;
    std::fs::set_permissions(d, std::fs::Permissions::from_mode(0o700))?;
    Ok(())
}

/// Write a file only this user can read, by rename.
pub fn write_private(path: &Path, text: &str) -> Result<()> {
    if let Some(d) = path.parent() {
        private_dir(d)?;
    }
    let tmp = path.with_extension("tmp");
    std::fs::write(&tmp, text)?;
    std::fs::set_permissions(&tmp, std::fs::Permissions::from_mode(0o600))?;
    std::fs::rename(&tmp, path)?;
    Ok(())
}

fn run(argv: &[&str]) -> Result<String> {
    let out = Command::new(argv[0]).args(&argv[1..]).output().map_err(|e| anyhow!("{}: {e}", argv[0]))?;
    if out.status.success() {
        Ok(String::from_utf8_lossy(&out.stdout).trim().to_string())
    } else {
        Err(anyhow!("{}: {}", argv.join(" "), String::from_utf8_lossy(&out.stderr).trim()))
    }
}

/// Is the graphical session locked? COSMIC's locker (cosmic-greeter) does not set
/// logind's LockedHint: it keeps $XDG_RUNTIME_DIR/cosmic-greeter-SESSION.lock
/// while the screen is locked (behobasement, 2026-11-28: LockedHint stayed "no"
/// on the lock screen). Either one counts.
fn locked() -> bool {
    let Ok(session) = run(&["loginctl", "show-user", &uid().to_string(), "-p", "Display", "--value"]) else { return false };
    if session.is_empty() {
        return false;
    }
    let runtime = runtime_dir().parent().map(Path::to_path_buf).unwrap_or_default();
    runtime.join(format!("cosmic-greeter-{session}.lock")).exists()
        || run(&["loginctl", "show-session", &session, "-p", "LockedHint", "--value"]).is_ok_and(|v| v == "yes")
}

/// Connected display connectors (HDMI-A-1, eDP-1...): COSMIC names outputs after them.
fn displays() -> Vec<String> {
    let mut out = Vec::new();
    if let Ok(rd) = std::fs::read_dir("/sys/class/drm") {
        for e in rd.flatten() {
            let name = e.file_name().to_string_lossy().to_string();
            let Some((_, conn)) = name.split_once('-') else { continue };
            if !name.starts_with("card") {
                continue;
            }
            if std::fs::read_to_string(e.path().join("status")).is_ok_and(|s| s.trim() == "connected") {
                out.push(conn.to_string());
            }
        }
    }
    out.sort();
    out
}

// ------------------------------------------------------------------ the daemon

struct Daemon {
    live: Mutex<Option<portal::Live>>,
    last: std::sync::Mutex<Instant>,
}

impl Daemon {
    async fn session(&self, wait: Duration) -> Result<tokio::sync::MappedMutexGuard<'_, portal::Live>> {
        let mut g = self.live.lock().await;
        if g.is_none() {
            if !portal::token_path().is_file() && wait < Duration::from_secs(30) {
                return Err(anyhow!("not allowed yet: the person at this desktop runs `pengyos-screen allow` (or `allow --output NAME` over SSH)"));
            }
            let live = tokio::time::timeout(wait, portal::start())
                .await
                .map_err(|_| anyhow!("nobody answered COSMIC's question on the screen in {}s", wait.as_secs()))??;
            *g = Some(live);
        }
        Ok(tokio::sync::MutexGuard::map(g, |o| o.as_mut().expect("just set")))
    }

    async fn drop_session(&self) {
        if let Some(l) = self.live.lock().await.take() {
            l.close().await;
        }
    }

    async fn handle(&self, req: Request) -> Value {
        *self.last.lock().unwrap() = Instant::now();
        if req.is_input() && locked() {
            return err("the session is locked: input is refused until a person unlocks it");
        }
        let r = self.handle_once(&req).await;
        match r {
            // A session dies quietly when its output is replaced (a monitor
            // that blanks drops off HDMI): one fresh session, one retry. Only
            // while a grant is left: a start that dropped a bad grant says why,
            // and a retry would bury that under "not allowed yet".
            Err(e) if (req.is_input() || matches!(req, Request::Shot { .. })) && portal::token_path().is_file() => {
                eprintln!("request failed ({e:#}); reopening the session once");
                self.drop_session().await;
                self.handle_once(&req).await.unwrap_or_else(|e| err(format!("{e:#}")))
            }
            Err(e) => err(format!("{e:#}")),
            Ok(v) => v,
        }
    }

    async fn handle_once(&self, req: &Request) -> Result<Value> {
        let short = Duration::from_secs(20);
        Ok(match req {
            Request::Status => {
                let g = self.live.lock().await;
                ok(json!({"session": g.is_some(), "size": g.as_ref().map(|l| l.size), "locked": locked()}))
            }
            Request::Start { wait } => {
                let l = self.session(Duration::from_secs(*wait)).await?;
                ok(json!({"size": l.size}))
            }
            Request::Stop => {
                self.drop_session().await;
                ok(json!({}))
            }
            Request::Shot { path, crop, scale } => {
                let l = self.session(short).await?;
                let f = l.frame(Duration::from_secs(3)).await.ok_or_else(|| anyhow!("no picture from the screen (is the display off?)"))?;
                let mut rgb = proto::to_rgb(f.width as usize, f.height as usize, f.stride, f.layout, &f.data).map_err(|e| anyhow!(e))?;
                let (mut w, mut h) = (f.width, f.height);
                let at = match crop {
                    Some(r) => {
                        let r = r.within(f.width, f.height).map_err(|e| anyhow!(e))?;
                        rgb = proto::crop(&rgb, f.width, r);
                        (w, h) = (r.w, r.h);
                        (r.x, r.y)
                    }
                    None => (0, 0),
                };
                // One whole factor each way: below 1 shrinks, above 1 grows. `mul` is
                // the picture's pixel -> the screen's, and goes back to the caller so a
                // click can be turned into screen pixels (X = origin + x*mul).
                let factor = *scale;
                let mut mul = 1.0_f64;
                if factor < 1.0 {
                    let d = (1.0 / factor).round().clamp(1.0, 8.0) as u32;
                    if d > 1 {
                        (rgb, w, h) = proto::downscale(&rgb, w, h, d);
                        mul = d as f64;
                    }
                } else if factor > 1.0 {
                    let u = factor.round().clamp(1.0, 8.0) as u32;
                    if u > 1 {
                        (rgb, w, h) = proto::upscale(&rgb, w, h, u);
                        mul = 1.0 / u as f64;
                    }
                }
                let p = PathBuf::from(path);
                if let Some(dir) = p.parent() {
                    std::fs::create_dir_all(dir)?;
                }
                proto::write_png(&p, w, h, &rgb).map_err(|e| anyhow!(e))?;
                // To click what the picture shows: screen X = at.x + x * scale.
                // `screen` is the output in its own pixels; `input` is the coordinate
                // space a pointer is sent in, a different size when the desktop runs
                // scaled. It was named "pointer", which reads as the cursor's position:
                // it never was that (measured 2026-12-01, an agent drove a desktop).
                ok(json!({"path": path, "width": w, "height": h, "screen": [f.width, f.height],
                          "origin": [at.0, at.1], "scale": mul, "input": l.size,
                          "age_ms": f.at.elapsed().as_millis() as u64}))
            }
            Request::Wait { region, change, settle_ms, timeout_ms } => {
                let l = self.session(short).await?;
                let first = l.frame(Duration::from_secs(3)).await.ok_or_else(|| anyhow!("no picture from the screen (is the display off?)"))?;
                let r = match region {
                    Some(r) => r.within(first.width, first.height).map_err(|e| anyhow!(e))?,
                    None => proto::Region { x: 0, y: 0, w: first.width, h: first.height },
                };
                let hash = |f: &portal::Frame| proto::region_hash(&f.data, f.stride, r);
                let start = Instant::now();
                let (settle, timeout) = (Duration::from_millis(*settle_ms), Duration::from_millis(*timeout_ms));
                let base = hash(&first);
                let (mut cur, mut seen, mut since) = (base, first, Instant::now());
                let mut changed = false;
                loop {
                    pause(50).await;
                    if let Some(f) = l.latest() {
                        // A new frame is only a change when the pixels differ (the cursor
                        // blinking elsewhere, outside the region, is not).
                        if !Arc::ptr_eq(&f, &seen) {
                            let h = hash(&f);
                            seen = f;
                            if h != cur {
                                cur = h;
                                since = Instant::now();
                                changed |= h != base;
                            }
                        }
                    }
                    if (changed || !change) && since.elapsed() >= settle {
                        break ok(json!({"waited_ms": start.elapsed().as_millis() as u64, "changed": changed}));
                    }
                    if start.elapsed() >= timeout {
                        return Err(anyhow!(if *change && !changed {
                            format!("nothing changed in {}s", timeout.as_secs_f32())
                        } else {
                            format!("still changing after {}s (a video or animation? --region narrows it)", timeout.as_secs_f32())
                        }));
                    }
                }
            }
            Request::Move { x, y } => {
                self.session(short).await?.motion(*x, *y).await?;
                ok(json!({}))
            }
            Request::Click { x, y, button, count } => {
                let l = self.session(short).await?;
                l.motion(*x, *y).await?;
                pause(40).await;
                for i in 0..*count {
                    if i > 0 {
                        pause(60).await;
                    }
                    l.button(*button, true).await?;
                    pause(30).await;
                    l.button(*button, false).await?;
                }
                ok(json!({}))
            }
            Request::Drag { x1, y1, x2, y2 } => {
                let l = self.session(short).await?;
                l.motion(*x1, *y1).await?;
                pause(60).await;
                l.button(BTN_LEFT, true).await?;
                for i in 1..=20 {
                    let t = i as f64 / 20.0;
                    l.motion(x1 + (x2 - x1) * t, y1 + (y2 - y1) * t).await?;
                    pause(15).await;
                }
                pause(60).await;
                l.button(BTN_LEFT, false).await?;
                ok(json!({}))
            }
            Request::Scroll { x, y, steps } => {
                let l = self.session(short).await?;
                l.motion(*x, *y).await?;
                pause(30).await;
                l.scroll(*steps).await?;
                ok(json!({}))
            }
            Request::Keys { codes } => {
                let l = self.session(short).await?;
                for c in codes {
                    l.key(*c, true).await?;
                    pause(15).await;
                }
                for c in codes.iter().rev() {
                    l.key(*c, false).await?;
                    pause(15).await;
                }
                ok(json!({}))
            }
            Request::Type { text } => {
                let l = self.session(short).await?;
                for s in keys::strokes(text) {
                    match s {
                        keys::Stroke::Key(c) => {
                            l.key(c, true).await?;
                            l.key(c, false).await?;
                        }
                        keys::Stroke::Sym(k) => {
                            l.keysym(k, true).await?;
                            l.keysym(k, false).await?;
                        }
                    }
                    pause(8).await;
                }
                ok(json!({}))
            }
            Request::Windows => {
                let w = tokio::task::spawn_blocking(windows::list).await??;
                ok(json!({"windows": w}))
            }
        })
    }
}

async fn pause(ms: u64) {
    tokio::time::sleep(Duration::from_millis(ms)).await;
}

/// The listening socket: systemd's (socket activation), or our own for a manual run.
fn listener() -> Result<std::os::unix::net::UnixListener> {
    use std::os::fd::FromRawFd;
    let ours = std::env::var("LISTEN_PID").ok().and_then(|p| p.parse::<u32>().ok()) == Some(std::process::id());
    if ours && std::env::var("LISTEN_FDS").as_deref() == Ok("1") {
        // SAFETY: systemd passed exactly one listening socket as fd 3 to this process.
        let l = unsafe { std::os::unix::net::UnixListener::from_raw_fd(3) };
        l.set_nonblocking(true)?;
        return Ok(l);
    }
    let path = socket_path();
    private_dir(path.parent().expect("has a parent"))?;
    let _ = std::fs::remove_file(&path);
    let l = std::os::unix::net::UnixListener::bind(&path)?;
    std::fs::set_permissions(&path, std::fs::Permissions::from_mode(0o600))?;
    l.set_nonblocking(true)?;
    Ok(l)
}

async fn serve() -> Result<()> {
    let listener = tokio::net::UnixListener::from_std(listener()?)?;
    let d = Arc::new(Daemon { live: Mutex::new(None), last: std::sync::Mutex::new(Instant::now()) });
    eprintln!("serve: listening");
    loop {
        tokio::select! {
            conn = listener.accept() => {
                let (stream, _) = conn?;
                let d = d.clone();
                tokio::spawn(async move {
                    let (r, mut w) = stream.into_split();
                    let mut line = String::new();
                    if tokio::io::BufReader::new(r).read_line(&mut line).await.is_err() {
                        return;
                    }
                    let (resp, stop) = match serde_json::from_str::<Request>(&line) {
                        Ok(req) => {
                            let stop = req == Request::Stop;
                            (d.handle(req).await, stop)
                        }
                        Err(e) => (err(format!("bad request: {e}")), false),
                    };
                    let _ = w.write_all(format!("{resp}\n").as_bytes()).await;
                    let _ = w.flush().await;
                    if stop {
                        eprintln!("serve: stopped on request");
                        std::process::exit(0);
                    }
                });
            }
            _ = tokio::time::sleep(Duration::from_secs(5)) => {
                if d.last.lock().unwrap().elapsed() > idle() {
                    d.drop_session().await;
                    eprintln!("serve: idle for {}s, exiting", idle().as_secs());
                    return Ok(());
                }
            }
        }
    }
}

// ------------------------------------------------------------------ the CLI

enum Fail {
    Misuse(String),
    Failure(String),
}

fn misuse(s: impl Into<String>) -> Fail {
    Fail::Misuse(s.into())
}

fn failure(s: impl Into<String>) -> Fail {
    Fail::Failure(s.into())
}

fn socket_enabled() -> bool {
    run(&["systemctl", "--user", "is-enabled", SOCKET_UNIT]).is_ok_and(|s| s == "enabled")
}

fn request(req: &Request) -> Result<Value, Fail> {
    let path = socket_path();
    let mut s = match std::os::unix::net::UnixStream::connect(&path) {
        Ok(s) => s,
        Err(_) if !socket_enabled() => {
            return Err(misuse("not allowed: the person at this desktop runs `pengyos-screen allow` \
                               (over SSH: `pengyos-screen allow --output NAME`)"))
        }
        Err(e) => return Err(failure(format!("{}: {e} (is a desktop session running?)", path.display()))),
    };
    let line = serde_json::to_string(req).expect("serializes");
    s.write_all(format!("{line}\n").as_bytes()).map_err(|e| failure(e.to_string()))?;
    let mut answer = String::new();
    BufReader::new(s).read_line(&mut answer).map_err(|e| failure(e.to_string()))?;
    if answer.trim().is_empty() {
        return Err(failure("no answer from the screen service (journal: journalctl --user -u pengyos-screen)"));
    }
    let v: Value = serde_json::from_str(&answer).map_err(|e| failure(format!("bad answer: {e}")))?;
    if v["ok"] == json!(true) {
        Ok(v)
    } else {
        Err(failure(v["error"].as_str().unwrap_or("failed").to_string()))
    }
}

fn num(args: &[String], i: usize, what: &str) -> Result<f64, Fail> {
    args.get(i)
        .ok_or_else(|| misuse(format!("{what} is missing\n{USAGE}")))?
        .parse::<f64>()
        .map_err(|_| misuse(format!("{what}: {:?} is not a number", args[i])))
}

/// `--crop X Y W H` / `--region X Y W H`.
fn region_arg(args: &[String], f: &str) -> Result<Option<proto::Region>, Fail> {
    let Some(i) = args.iter().position(|a| a == f) else { return Ok(None) };
    let mut v = [0u32; 4];
    for (k, name) in ["X", "Y", "W", "H"].iter().enumerate() {
        let a = args.get(i + 1 + k).ok_or_else(|| misuse(format!("{f} takes X Y W H")))?;
        v[k] = a.parse().map_err(|_| misuse(format!("{f} {name}: {a:?} is not a whole number")))?;
    }
    Ok(Some(proto::Region { x: v[0], y: v[1], w: v[2], h: v[3] }))
}

fn flag(args: &[String], f: &str) -> bool {
    args.iter().any(|a| a == f)
}

fn value(args: &[String], f: &str) -> Option<String> {
    args.iter().position(|a| a == f).and_then(|i| args.get(i + 1)).cloned()
}

fn new_token() -> String {
    let mut b = [0u8; 16];
    if let Ok(mut f) = std::fs::File::open("/dev/urandom") {
        let _ = std::io::Read::read_exact(&mut f, &mut b);
    }
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    let h: String = b.iter().map(|x| format!("{x:02x}")).collect();
    format!("{}-{}-{}-{}-{}", &h[0..8], &h[8..12], &h[12..16], &h[16..20], &h[20..32])
}

fn store(args: &[&str]) -> Result<String> {
    let mut argv = vec!["busctl", "--user", "call", STORE[0], STORE[1], STORE[2]];
    argv.extend_from_slice(args);
    run(&argv)
}

/// Delete a grant: its permission-store entry and the token file.
pub fn forget_grant(token: &str) {
    let _ = store(&["Delete", "ss", TABLE, token]);
    let _ = std::fs::remove_file(portal::token_path());
}

fn cmd_allow(args: &[String]) -> Result<(), Fail> {
    let token_file = portal::token_path();
    if let Some(output) = value(args, "--output") {
        let shown = displays();
        if !shown.contains(&output) {
            return Err(misuse(format!("{output} is not a connected display (connected: {})", shown.join(", "))));
        }
        // The permission the portal stores when someone clicks Allow: keyboard + pointer
        // (3), no clipboard, a screencast of this one output (pengyos-remote approve).
        let token = new_token();
        store(&["Set", "sbsa{sas}v", TABLE, "true", &token, "1", "", "1", "yes",
                "(suv)", "COSMIC", "1", "(ubbasas)", "3", "false", "true", "1", &output, "0"])
            .map_err(|e| failure(format!("{e:#}")))?;
        if let Ok(old) = std::fs::read_to_string(&token_file) {
            let _ = store(&["Delete", "ss", TABLE, old.trim()]);
        }
        write_private(&token_file, &token).map_err(|e| failure(e.to_string()))?;
        let _ = request(&Request::Stop); // a running daemon picks the new grant up on its next start
        println!("allowed: {output} is shared with programs of yours that use pengyos-screen");
    } else {
        println!("asking: COSMIC shows a question on this desktop; the person at it answers Allow");
    }
    run(&["systemctl", "--user", "enable", "--now", SOCKET_UNIT]).map_err(|e| failure(format!("{e:#}")))?;
    let wait = if value(args, "--output").is_some() { 20 } else { 120 };
    let v = request(&Request::Start { wait })?;
    println!("  the screen is {}x{}; try: pengyos-screen shot", v["size"][0], v["size"][1]);
    Ok(())
}

fn cmd_revoke() -> Result<(), Fail> {
    let _ = request(&Request::Stop);
    let _ = run(&["systemctl", "--user", "disable", "--now", SOCKET_UNIT, SERVICE_UNIT]);
    let token_file = portal::token_path();
    if let Ok(t) = std::fs::read_to_string(&token_file) {
        forget_grant(t.trim());
    }
    println!("revoked: pengyos-screen is off and its grant deleted");
    Ok(())
}

fn cmd_status(json_out: bool) -> Result<(), Fail> {
    let enabled = socket_enabled();
    let granted = portal::token_path().is_file();
    let running = run(&["systemctl", "--user", "is-active", SERVICE_UNIT]).is_ok_and(|s| s == "active");
    let live = if running { request(&Request::Status).ok() } else { None };
    let st = json!({
        "allowed": enabled && granted,
        "version": env!("CARGO_PKG_VERSION"),
        "socket_enabled": enabled,
        "grant": granted,
        "session_open": live.as_ref().is_some_and(|v| v["session"] == json!(true)),
        "size": live.as_ref().map(|v| v["size"].clone()),
        "locked": locked(),
        "displays": displays(),
    });
    if json_out {
        println!("{st:#}");
        return Ok(());
    }
    println!("pengyos-screen: {}", if enabled && granted { "allowed" } else { "not allowed (pengyos-screen allow)" });
    if st["session_open"] == json!(true) {
        println!("  a session is open ({}x{}): COSMIC is sharing the screen", st["size"][0], st["size"][1]);
    } else {
        println!("  no session open (one opens on the next command, and closes after {} idle minutes)", idle().as_secs() / 60);
    }
    if st["locked"] == json!(true) {
        println!("  the desktop is locked: input is refused until a person unlocks it");
    }
    println!("  displays: {}", displays().join(", "));
    Ok(())
}

fn cli(args: &[String]) -> Result<(), Fail> {
    let cmd = args.first().map(String::as_str).unwrap_or("");
    let rest = &args[args.len().min(1)..];
    let json_out = flag(rest, "--json");
    let done = |v: Value| {
        if json_out {
            println!("{v}");
        }
        Ok(())
    };
    match cmd {
        "status" => cmd_status(json_out),
        "allow" => cmd_allow(rest),
        "revoke" => cmd_revoke(),
        "shot" => {
            let file = rest.iter().find(|a| !a.starts_with("--")).map(PathBuf::from).unwrap_or_else(|| {
                PathBuf::from(std::env::var("HOME").unwrap_or_default()).join(".cache/pengyos-screen/shot.png")
            });
            let file = if file.is_absolute() { file } else { std::env::current_dir().unwrap_or_default().join(file) };
            let crop = region_arg(rest, "--crop")?;
            let scale = match value(rest, "--scale") {
                None => 1.0,
                Some(v) => {
                    let f: f64 = v.parse().map_err(|_| misuse(format!("--scale: {v:?} is not a number (0.5 is half size, 2 is twice)")))?;
                    if !(f > 0.0 && f <= 8.0) {
                        return Err(misuse("--scale is the picture's size as a fraction, above 0 and up to 8: 0.5 is half size, 2 is twice"));
                    }
                    f
                }
            };
            let v = request(&Request::Shot { path: file.display().to_string(), crop, scale })?;
            if json_out {
                println!("{v}");
            } else {
                println!("{} {}x{}", file.display(), v["width"], v["height"]);
                // The picture's pixel -> the screen's: X = origin + x*scale. A whole
                // number prints without a decimal tail, so 2 and 0.5 read as they are.
                let mul = v["scale"].as_f64().unwrap_or(1.0);
                // `mul` is a whole number when shrinking and 1/u when magnifying, so
                // the term is always exact: x*2 or x/3, never x*0.3333333333333333.
                let term = |axis: char, m: f64| {
                    if m.fract() == 0.0 { format!("{axis}*{}", m as i64) } else { format!("{axis}/{}", (1.0 / m).round() as i64) }
                };
                if v["origin"] != json!([0, 0]) || mul != 1.0 {
                    println!(
                        "  a part of the screen: to click a point x,y of this picture, use X = {} + {}, Y = {} + {}",
                        v["origin"][0], term('x', mul), v["origin"][1], term('y', mul)
                    );
                }
                // `input` is the coordinate space a pointer is sent in; it matches the
                // output only when the desktop is not scaled.
                if v["input"] != v["screen"] {
                    let (iw, ih) = (&v["input"][0], &v["input"][1]);
                    let (sw, sh) = (&v["screen"][0], &v["screen"][1]);
                    println!("  note: the output is {sw}x{sh} but input takes {iw}x{ih} (display scaling): scale X Y to match");
                }
            }
            Ok(())
        }
        "wait" => {
            let ms = |f: &str, default: f64| -> Result<u64, Fail> {
                match value(rest, f) {
                    None => Ok((default * 1000.0) as u64),
                    Some(v) => v.parse::<f64>().ok().filter(|s| *s >= 0.0).map(|s| (s * 1000.0) as u64)
                        .ok_or_else(|| misuse(format!("{f}: {v:?} is not a number of seconds"))),
                }
            };
            let req = Request::Wait {
                region: region_arg(rest, "--region")?,
                change: flag(rest, "--change"),
                settle_ms: ms("--settle", 0.3)?,
                timeout_ms: ms("--timeout", 10.0)?,
            };
            let v = request(&req)?;
            if json_out {
                println!("{v}");
            } else {
                println!("settled after {} ms{}", v["waited_ms"], if v["changed"] == json!(true) { "" } else { " (nothing changed)" });
            }
            Ok(())
        }
        "move" => done(request(&Request::Move { x: num(rest, 0, "X")?, y: num(rest, 1, "Y")? })?),
        "click" => {
            let button = if flag(rest, "--right") { BTN_RIGHT } else if flag(rest, "--middle") { BTN_MIDDLE } else { BTN_LEFT };
            let count = if flag(rest, "--double") { 2 } else { 1 };
            done(request(&Request::Click { x: num(rest, 0, "X")?, y: num(rest, 1, "Y")?, button, count })?)
        }
        "drag" => done(request(&Request::Drag {
            x1: num(rest, 0, "X1")?,
            y1: num(rest, 1, "Y1")?,
            x2: num(rest, 2, "X2")?,
            y2: num(rest, 3, "Y2")?,
        })?),
        "scroll" => {
            let n = |f| value(rest, f).map(|v| v.parse::<i32>().map_err(|_| misuse(format!("{f}: {v:?} is not a number")))).transpose();
            let steps = match (n("--up")?, n("--down")?) {
                (Some(u), None) => -u,
                (None, Some(d)) => d,
                (None, None) => 3,
                _ => return Err(misuse("scroll: --up or --down, not both")),
            };
            done(request(&Request::Scroll { x: num(rest, 0, "X")?, y: num(rest, 1, "Y")?, steps })?)
        }
        "type" => {
            let text: Vec<&String> = rest.iter().filter(|a| *a != "--json").collect();
            if text.is_empty() {
                return Err(misuse("type: what text?"));
            }
            let text = text.iter().map(|s| s.as_str()).collect::<Vec<_>>().join(" ");
            done(request(&Request::Type { text })?)
        }
        "key" => {
            let combos: Vec<&String> = rest.iter().filter(|a| *a != "--json").collect();
            if combos.is_empty() {
                return Err(misuse("key: which? e.g. ctrl+s, Return, alt+F4"));
            }
            let mut last = json!({});
            for c in combos {
                let codes = keys::parse_combo(c).map_err(misuse)?;
                last = request(&Request::Keys { codes })?;
            }
            done(last)
        }
        "windows" => {
            let v = request(&Request::Windows)?;
            if json_out {
                println!("{}", v["windows"]);
            } else {
                for w in v["windows"].as_array().into_iter().flatten() {
                    // `*` is the window with the keyboard focus: where `type` goes.
                    let mark = if w["focused"] == json!(true) { "* " } else { "  " };
                    println!("{mark}{:<40} {}", w["app_id"].as_str().unwrap_or(""), w["title"].as_str().unwrap_or(""));
                }
            }
            Ok(())
        }
        "" | "-h" | "--help" | "help" => {
            println!("{USAGE}");
            Ok(())
        }
        "version" | "-V" | "--version" => {
            println!("{PROG} {}", env!("CARGO_PKG_VERSION"));
            Ok(())
        }
        other => Err(misuse(format!("{other:?} is not a command\n{USAGE}"))),
    }
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    if args.first().map(String::as_str) == Some("serve") {
        let rt = tokio::runtime::Builder::new_multi_thread().enable_all().build().expect("tokio runtime");
        return match rt.block_on(serve()) {
            Ok(()) => ExitCode::SUCCESS,
            Err(e) => {
                eprintln!("{PROG} serve: {e:#}");
                ExitCode::from(1)
            }
        };
    }
    match cli(&args) {
        Ok(()) => ExitCode::SUCCESS,
        Err(Fail::Misuse(m)) => {
            eprintln!("{PROG}: {m}");
            ExitCode::from(2)
        }
        Err(Fail::Failure(m)) => {
            eprintln!("{PROG}: {m}");
            ExitCode::from(1)
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tokens_look_like_uuids() {
        let t = new_token();
        assert_eq!(t.len(), 36);
        assert_eq!(t.as_bytes()[14], b'4');
        assert_ne!(t, new_token());
    }

    #[test]
    fn misuse_is_caught_before_any_request() {
        let a = |v: &[&str]| v.iter().map(|s| s.to_string()).collect::<Vec<_>>();
        assert!(matches!(cli(&a(&["click", "10"])), Err(Fail::Misuse(m)) if m.contains("Y is missing")));
        assert!(matches!(cli(&a(&["click", "x", "1"])), Err(Fail::Misuse(m)) if m.contains("not a number")));
        assert!(matches!(cli(&a(&["key", "hyper"])), Err(Fail::Misuse(m)) if m.contains("not a key name")));
        assert!(matches!(cli(&a(&["scroll", "1", "1", "--up", "2", "--down", "1"])), Err(Fail::Misuse(_))));
        assert!(matches!(cli(&a(&["fly"])), Err(Fail::Misuse(m)) if m.contains("not a command")));
        assert!(matches!(cli(&a(&["shot", "--crop", "1", "2", "3"])), Err(Fail::Misuse(m)) if m.contains("X Y W H")));
        assert!(matches!(cli(&a(&["shot", "--scale", "0"])), Err(Fail::Misuse(m)) if m.contains("fraction")));
        assert!(matches!(cli(&a(&["shot", "--scale", "9"])), Err(Fail::Misuse(m)) if m.contains("fraction")));
        assert!(matches!(cli(&a(&["wait", "--timeout", "soon"])), Err(Fail::Misuse(m)) if m.contains("seconds")));
    }
}
