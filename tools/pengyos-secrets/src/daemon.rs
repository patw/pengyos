//! Pengy Secrets unlock daemon, origin-scoped browser bridge, and WebExtensions native host.
//!
//! Security boundaries:
//! - Unix socket `$XDG_RUNTIME_DIR/pengyos-secrets/daemon.sock` is `0600` (user-only).
//! - While unlocked, entries + master password (`Zeroizing<String>`) live in daemon RAM only
//!   and are zeroized on explicit lock, idle timeout, or daemon exit.
//! - Browser autofill NEVER dumps the vault: both `native-host` and the authenticated
//!   loopback HTTP bridge (`127.0.0.1:17842`) only expose `status` and strict
//!   origin-scoped `lookup(origin)`.

use std::fs;
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::os::unix::fs::PermissionsExt;
use std::os::unix::net::{UnixListener, UnixStream};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use anyhow::{Context, Result, anyhow, bail};
use rand::{RngCore, rngs::OsRng};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use zeroize::{Zeroize, Zeroizing};

use crate::config;
use crate::vault::{self, Entry};

const DIR_NAME: &str = "pengyos-secrets";
const SOCK: &str = "daemon.sock";
const STATE: &str = "state.json";
const GUI_LOCK: &str = "gui.lock";
const BRIDGE_TOKEN_FILE: &str = "bridge-token";
pub const BRIDGE_PORT: u16 = 17842;

#[derive(Serialize, Deserialize, Clone, Debug, Default)]
pub struct DaemonStateFile {
    pub unlocked: bool,
    pub entries: usize,
    pub reason: String,
    pub ts: u64,
    pub pid: u32,
    pub idle_secs: u64,
    pub vault_path: String,
}

pub fn dir() -> PathBuf {
    if let Some(r) = std::env::var_os("XDG_RUNTIME_DIR") {
        if !r.is_empty() {
            return PathBuf::from(r).join(DIR_NAME);
        }
    }
    config::home_dir().join(".local/state").join(DIR_NAME)
}

pub fn sock_path() -> PathBuf {
    dir().join(SOCK)
}

pub fn state_path() -> PathBuf {
    dir().join(STATE)
}

pub fn bridge_token_path() -> PathBuf {
    dir().join(BRIDGE_TOKEN_FILE)
}

fn gui_lock_path() -> PathBuf {
    dir().join(GUI_LOCK)
}

pub fn pid_alive(pid: i32) -> bool {
    let stat = match fs::read_to_string(format!("/proc/{pid}/stat")) {
        Ok(s) => s,
        Err(_) => return false,
    };
    let after = match stat.rfind(')') {
        Some(i) => &stat[i + 1..],
        None => return false,
    };
    let state = after.trim_start().chars().next().unwrap_or('?');
    !matches!(state, 'Z' | 'X')
}

pub struct GuiLockGuard(PathBuf);

impl Drop for GuiLockGuard {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}

pub fn take_gui_lock() -> Option<GuiLockGuard> {
    let p = gui_lock_path();
    let _ = fs::create_dir_all(dir());
    if let Ok(s) = fs::read_to_string(&p) {
        if let Ok(pid) = s.trim().parse::<i32>() {
            if pid_alive(pid) {
                return None;
            }
        }
    }
    let _ = fs::write(&p, format!("{}\n", std::process::id()));
    Some(GuiLockGuard(p))
}

pub fn read_state_file() -> Option<DaemonStateFile> {
    fs::read_to_string(state_path())
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
}

pub fn read_bridge_token() -> Option<String> {
    fs::read_to_string(bridge_token_path())
        .ok()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
}

fn now_unix() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

fn gen_token_hex() -> String {
    let mut raw = [0u8; 32];
    OsRng.fill_bytes(&mut raw);
    raw.iter().map(|b| format!("{b:02x}")).collect()
}

struct Session {
    vault_path: PathBuf,
    master: Option<Zeroizing<String>>,
    entries: Vec<Entry>,
    last_activity: Instant,
    reason: String,
    token: String,
}

impl Session {
    fn lock(&mut self, reason: &str) {
        self.master = None;
        for e in &mut self.entries {
            e.password.zeroize();
            e.totp.zeroize();
        }
        self.entries.clear();
        self.reason = reason.to_string();
        self.write_state();
    }

    fn write_state(&self) {
        let cfg = config::load();
        let st = DaemonStateFile {
            unlocked: self.master.is_some(),
            entries: self.entries.len(),
            reason: self.reason.clone(),
            ts: now_unix(),
            pid: std::process::id(),
            idle_secs: cfg.idle_secs,
            vault_path: self.vault_path.display().to_string(),
        };
        let p = state_path();
        let tmp = p.with_extension("json.tmp");
        if let Ok(text) = serde_json::to_string_pretty(&st) {
            if fs::write(&tmp, text).is_ok() {
                let _ = fs::rename(&tmp, &p);
            }
        }
    }

    fn lookup_origin(&mut self, origin: &str) -> Value {
        if self.master.is_none() {
            return json!({"ok": false, "locked": true, "error": "vault is locked"});
        }
        self.last_activity = Instant::now();
        let matches: Vec<Value> = self
            .entries
            .iter()
            .filter(|e| vault::matches_origin(&e.url, origin))
            .map(|e| {
                let totp = vault::current_totp(&e.totp).map(|t| t.code);
                json!({
                    "id": e.id,
                    "title": e.title,
                    "username": e.username,
                    "password": e.password,
                    "url": e.url,
                    "totp": totp,
                })
            })
            .collect();
        json!({"ok": true, "locked": false, "matches": matches})
    }
}

/// Run the background unlock daemon (foreground process; launch via systemd or autostart).
pub fn run_daemon(vault_override: Option<PathBuf>) -> Result<()> {
    let base = dir();
    fs::create_dir_all(&base)?;
    let _ = fs::set_permissions(&base, fs::Permissions::from_mode(0o700));

    let sp = sock_path();
    if sp.exists() {
        if UnixStream::connect(&sp).is_ok() {
            bail!("pengyos-secrets daemon is already running");
        }
        let _ = fs::remove_file(&sp);
    }

    let listener =
        UnixListener::bind(&sp).with_context(|| format!("binding {}", sp.display()))?;
    let _ = fs::set_permissions(&sp, fs::Permissions::from_mode(0o600));

    let token = gen_token_hex();
    let tp = bridge_token_path();
    fs::write(&tp, format!("{token}\n"))?;
    let _ = fs::set_permissions(&tp, fs::Permissions::from_mode(0o600));

    let initial_vault = config::resolved_vault_path(vault_override.as_deref());
    let shared = Arc::new(Mutex::new(Session {
        vault_path: initial_vault,
        master: None,
        entries: Vec::new(),
        last_activity: Instant::now(),
        reason: "started".into(),
        token: token.clone(),
    }));
    shared.lock().unwrap().write_state();

    // Idle auto-lock watcher thread.
    {
        let shared = Arc::clone(&shared);
        thread::spawn(move || loop {
            thread::sleep(Duration::from_secs(5));
            let idle_secs = config::load().idle_secs.max(10);
            let mut s = shared.lock().unwrap();
            if s.master.is_some() && s.last_activity.elapsed() >= Duration::from_secs(idle_secs) {
                s.lock("idle");
            }
        });
    }

    // Authenticated loopback HTTP bridge for Waddle / WebExtensions (`127.0.0.1:17842`).
    if config::load().browser_bridge {
        let shared = Arc::clone(&shared);
        thread::spawn(move || {
            if let Ok(http) = TcpListener::bind(("127.0.0.1", BRIDGE_PORT)) {
                for conn in http.incoming().flatten() {
                    let shared = Arc::clone(&shared);
                    thread::spawn(move || handle_http_bridge(conn, &shared));
                }
            }
        });
    }

    for stream in listener.incoming().flatten() {
        let shared = Arc::clone(&shared);
        thread::spawn(move || handle_unix_client(stream, &shared));
    }
    Ok(())
}

fn handle_unix_client(stream: UnixStream, shared: &Arc<Mutex<Session>>) {
    let mut writer = match stream.try_clone() {
        Ok(w) => w,
        Err(_) => return,
    };
    let mut reader = BufReader::new(stream);
    let mut line = String::new();
    while reader.read_line(&mut line).map(|n| n > 0).unwrap_or(false) {
        let req: Value = serde_json::from_str(line.trim()).unwrap_or_else(|_| json!({}));
        line.clear();
        let resp = dispatch_command(&req, shared);
        if writeln!(writer, "{resp}").is_err() {
            break;
        }
    }
}

fn dispatch_command(req: &Value, shared: &Arc<Mutex<Session>>) -> Value {
    let cmd = req.get("cmd").and_then(Value::as_str).unwrap_or("");
    let mut s = shared.lock().unwrap();
    match cmd {
        "ping" => json!({"ok": true, "pong": true}),
        "status" => json!({
            "ok": true,
            "unlocked": s.master.is_some(),
            "entries": s.entries.len(),
            "reason": s.reason,
            "vault_path": s.vault_path.display().to_string(),
        }),
        "touch" => {
            if s.master.is_some() {
                s.last_activity = Instant::now();
            }
            json!({"ok": true})
        }
        "lock" => {
            s.lock("manual");
            json!({"ok": true})
        }
        "unlock" => {
            let Some(master) = req.get("master").and_then(Value::as_str) else {
                return json!({"ok": false, "error": "missing master"});
            };
            let vp = req
                .get("vault_path")
                .and_then(Value::as_str)
                .map(PathBuf::from)
                .unwrap_or_else(|| config::resolved_vault_path(None));
            match vault::load(&vp, master) {
                Ok(entries) => {
                    s.vault_path = vp;
                    s.master = Some(Zeroizing::new(master.to_string()));
                    s.entries = entries.clone();
                    s.last_activity = Instant::now();
                    s.reason = "unlocked".into();
                    s.write_state();
                    json!({"ok": true, "entries": entries})
                }
                Err(e) => json!({"ok": false, "error": format!("{e:#}")}),
            }
        }
        "list" => {
            if s.master.is_none() {
                return json!({"ok": false, "locked": true, "error": "vault is locked"});
            }
            s.last_activity = Instant::now();
            json!({
                "ok": true,
                "vault_path": s.vault_path.display().to_string(),
                "entries": s.entries,
            })
        }
        "save_entry" => {
            let Some(master) = s.master.clone() else {
                return json!({"ok": false, "locked": true, "error": "vault is locked"});
            };
            let entry: Entry = match req
                .get("entry")
                .cloned()
                .ok_or_else(|| anyhow!("missing entry"))
                .and_then(|v| serde_json::from_value(v).map_err(Into::into))
            {
                Ok(e) => e,
                Err(e) => return json!({"ok": false, "error": format!("{e:#}")}),
            };
            match vault::save_entry(&s.vault_path, &master, entry) {
                Ok(entries) => {
                    s.entries = entries.clone();
                    s.last_activity = Instant::now();
                    s.write_state();
                    json!({"ok": true, "entries": entries})
                }
                Err(e) => json!({"ok": false, "error": format!("{e:#}")}),
            }
        }
        "delete_entry" => {
            let Some(master) = s.master.clone() else {
                return json!({"ok": false, "locked": true, "error": "vault is locked"});
            };
            let Some(id) = req.get("id").and_then(Value::as_str) else {
                return json!({"ok": false, "error": "missing id"});
            };
            match vault::delete_entry(&s.vault_path, &master, id) {
                Ok(entries) => {
                    s.entries = entries.clone();
                    s.last_activity = Instant::now();
                    s.write_state();
                    json!({"ok": true, "entries": entries})
                }
                Err(e) => json!({"ok": false, "error": format!("{e:#}")}),
            }
        }
        "import_entries" => {
            let Some(master) = s.master.clone() else {
                return json!({"ok": false, "locked": true, "error": "vault is locked"});
            };
            let incoming: Vec<Entry> = match req
                .get("entries")
                .cloned()
                .ok_or_else(|| anyhow!("missing entries"))
                .and_then(|v| serde_json::from_value(v).map_err(Into::into))
            {
                Ok(e) => e,
                Err(e) => return json!({"ok": false, "error": format!("{e:#}")}),
            };
            match vault::import_entries(&s.vault_path, &master, incoming) {
                Ok((entries, summary)) => {
                    s.entries = entries.clone();
                    s.last_activity = Instant::now();
                    s.write_state();
                    json!({
                        "ok": true,
                        "entries": entries,
                        "imported": summary.imported,
                        "duplicates": summary.duplicates,
                    })
                }
                Err(e) => json!({"ok": false, "error": format!("{e:#}")}),
            }
        }
        "lookup" => {
            let origin = req.get("origin").and_then(Value::as_str).unwrap_or("");
            s.lookup_origin(origin)
        }
        "bridge_token" => json!({"ok": true, "token": s.token, "port": BRIDGE_PORT}),
        other => json!({"ok": false, "error": format!("unknown cmd {other:?}")}),
    }
}

/// Minimal HTTP/1.1 handler for the authenticated loopback browser bridge.
/// Rejects non-extension Origin headers and requires `X-Pengy-Token`.
fn handle_http_bridge(mut stream: TcpStream, shared: &Arc<Mutex<Session>>) {
    let _ = stream.set_read_timeout(Some(Duration::from_secs(5)));
    let mut buf = [0u8; 8192];
    let n = match stream.read(&mut buf) {
        Ok(n) if n > 0 => n,
        _ => return,
    };
    let req_str = String::from_utf8_lossy(&buf[..n]);
    let mut parts = req_str.splitn(2, "\r\n\r\n");
    let head = parts.next().unwrap_or("");
    let body = parts.next().unwrap_or("");

    let mut lines = head.lines();
    let req_line = lines.next().unwrap_or("");
    let mut rl = req_line.split_whitespace();
    let method = rl.next().unwrap_or("");
    let path = rl.next().unwrap_or("");

    let mut origin_hdr: Option<String> = None;
    let mut token_hdr: Option<String> = None;
    for l in lines {
        if let Some((k, v)) = l.split_once(':') {
            let k = k.trim().to_ascii_lowercase();
            let v = v.trim();
            if k == "origin" {
                origin_hdr = Some(v.to_string());
            } else if k == "x-pengy-token" {
                token_hdr = Some(v.to_string());
            }
        }
    }

    // Strict origin check: allow only browser extension origins (or no Origin for local tools).
    let origin_allowed = match origin_hdr.as_deref() {
        None => true,
        Some(o) => {
            o.starts_with("moz-extension://")
                || o.starts_with("chrome-extension://")
                || o.starts_with("ladybird-extension://")
        }
    };
    let cors_origin = origin_hdr.as_deref().unwrap_or("moz-extension://");

    if !origin_allowed {
        write_http(&mut stream, "403 Forbidden", cors_origin, &json!({"ok": false, "error": "origin forbidden"}));
        return;
    }

    if method == "OPTIONS" {
        let resp = format!(
            "HTTP/1.1 204 No Content\r\n\
             Access-Control-Allow-Origin: {cors_origin}\r\n\
             Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n\
             Access-Control-Allow-Headers: Content-Type, X-Pengy-Token\r\n\
             Content-Length: 0\r\n\
             Connection: close\r\n\r\n"
        );
        let _ = stream.write_all(resp.as_bytes());
        return;
    }

    let expected_token = shared.lock().unwrap().token.clone();
    if token_hdr.as_deref() != Some(expected_token.as_str()) {
        write_http(&mut stream, "401 Unauthorized", cors_origin, &json!({"ok": false, "error": "invalid bridge token"}));
        return;
    }

    match (method, path) {
        ("GET", "/status") => {
            let s = shared.lock().unwrap();
            write_http(
                &mut stream,
                "200 OK",
                cors_origin,
                &json!({"ok": true, "unlocked": s.master.is_some(), "entries": s.entries.len()}),
            );
        }
        ("POST", "/lookup") => {
            let parsed: Value = serde_json::from_str(body).unwrap_or_else(|_| json!({}));
            let page_origin = parsed.get("origin").and_then(Value::as_str).unwrap_or("");
            let ans = shared.lock().unwrap().lookup_origin(page_origin);
            write_http(&mut stream, "200 OK", cors_origin, &ans);
        }
        _ => write_http(&mut stream, "404 Not Found", cors_origin, &json!({"ok": false, "error": "not found"})),
    }
}

fn write_http(stream: &mut TcpStream, status: &str, cors_origin: &str, payload: &Value) {
    let body = payload.to_string();
    let resp = format!(
        "HTTP/1.1 {status}\r\n\
         Content-Type: application/json\r\n\
         Access-Control-Allow-Origin: {cors_origin}\r\n\
         Content-Length: {}\r\n\
         Connection: close\r\n\r\n\
         {body}",
        body.len()
    );
    let _ = stream.write_all(resp.as_bytes());
}

// --- Unix socket client helpers ---------------------------------------------

pub fn client_request(req: &Value) -> Result<Value> {
    let mut s = UnixStream::connect(sock_path())
        .context("pengyos-secrets daemon is not running")?;
    let _ = s.set_read_timeout(Some(Duration::from_secs(10)));
    writeln!(s, "{req}")?;
    s.flush()?;
    let mut line = String::new();
    BufReader::new(s).read_line(&mut line)?;
    serde_json::from_str(line.trim()).context("invalid JSON from daemon")
}

pub fn ensure_daemon_running() {
    if client_request(&json!({"cmd": "ping"})).is_ok() {
        return;
    }
    if let Ok(exe) = std::env::current_exe() {
        let _ = std::process::Command::new(exe)
            .arg("daemon")
            .stdin(std::process::Stdio::null())
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .spawn();
        for _ in 0..20 {
            thread::sleep(Duration::from_millis(100));
            if client_request(&json!({"cmd": "ping"})).is_ok() {
                break;
            }
        }
    }
}

pub fn client_unlock(vault_path: &Path, master: &str) -> Result<Vec<Entry>> {
    ensure_daemon_running();
    let ans = client_request(&json!({
        "cmd": "unlock",
        "vault_path": vault_path.display().to_string(),
        "master": master,
    }))?;
    if !ans.get("ok").and_then(Value::as_bool).unwrap_or(false) {
        bail!(
            "{}",
            ans.get("error").and_then(Value::as_str).unwrap_or("unlock failed")
        );
    }
    let entries: Vec<Entry> = serde_json::from_value(
        ans.get("entries").cloned().unwrap_or_else(|| json!([])),
    )?;
    Ok(entries)
}

pub fn client_list() -> Result<(PathBuf, Vec<Entry>)> {
    let ans = client_request(&json!({"cmd": "list"}))?;
    if !ans.get("ok").and_then(Value::as_bool).unwrap_or(false) {
        bail!(
            "{}",
            ans.get("error").and_then(Value::as_str).unwrap_or("locked")
        );
    }
    let vp = PathBuf::from(ans.get("vault_path").and_then(Value::as_str).unwrap_or(""));
    let entries: Vec<Entry> = serde_json::from_value(
        ans.get("entries").cloned().unwrap_or_else(|| json!([])),
    )?;
    Ok((vp, entries))
}

pub fn client_save_entry(entry: &Entry) -> Result<Vec<Entry>> {
    let ans = client_request(&json!({"cmd": "save_entry", "entry": entry}))?;
    if !ans.get("ok").and_then(Value::as_bool).unwrap_or(false) {
        bail!(
            "{}",
            ans.get("error").and_then(Value::as_str).unwrap_or("save failed")
        );
    }
    Ok(serde_json::from_value(
        ans.get("entries").cloned().unwrap_or_else(|| json!([])),
    )?)
}

pub fn client_delete_entry(id: &str) -> Result<Vec<Entry>> {
    let ans = client_request(&json!({"cmd": "delete_entry", "id": id}))?;
    if !ans.get("ok").and_then(Value::as_bool).unwrap_or(false) {
        bail!(
            "{}",
            ans.get("error").and_then(Value::as_str).unwrap_or("delete failed")
        );
    }
    Ok(serde_json::from_value(
        ans.get("entries").cloned().unwrap_or_else(|| json!([])),
    )?)
}

pub fn client_import_entries(entries: &[Entry]) -> Result<(Vec<Entry>, usize, usize)> {
    let ans = client_request(&json!({"cmd": "import_entries", "entries": entries}))?;
    if !ans.get("ok").and_then(Value::as_bool).unwrap_or(false) {
        bail!(
            "{}",
            ans.get("error").and_then(Value::as_str).unwrap_or("import failed")
        );
    }
    let updated: Vec<Entry> = serde_json::from_value(
        ans.get("entries").cloned().unwrap_or_else(|| json!([])),
    )?;
    let imported = ans.get("imported").and_then(Value::as_u64).unwrap_or(0) as usize;
    let duplicates = ans.get("duplicates").and_then(Value::as_u64).unwrap_or(0) as usize;
    Ok((updated, imported, duplicates))
}

pub fn client_lock() {
    let _ = client_request(&json!({"cmd": "lock"}));
}

pub fn client_touch() {
    let _ = client_request(&json!({"cmd": "touch"}));
}

pub fn client_lookup(origin: &str) -> Result<Value> {
    client_request(&json!({"cmd": "lookup", "origin": origin}))
}

/// WebExtensions Native Messaging host (4-byte LE length + UTF-8 JSON on stdin/stdout).
/// Only forwards `status` and origin-scoped `lookup`.
pub fn run_native_host() -> Result<()> {
    let mut stdin = std::io::stdin().lock();
    let mut stdout = std::io::stdout().lock();
    loop {
        let mut len_buf = [0u8; 4];
        if stdin.read_exact(&mut len_buf).is_err() {
            break;
        }
        let len = u32::from_le_bytes(len_buf) as usize;
        if len == 0 || len > 1024 * 1024 {
            break;
        }
        let mut payload = vec![0u8; len];
        if stdin.read_exact(&mut payload).is_err() {
            break;
        }
        let req: Value = serde_json::from_slice(&payload).unwrap_or_else(|_| json!({}));
        let cmd = req.get("cmd").and_then(Value::as_str).unwrap_or("");
        let ans = match cmd {
            "status" => client_request(&json!({"cmd": "status"}))
                .unwrap_or_else(|e| json!({"ok": false, "locked": true, "error": e.to_string()})),
            "lookup" => {
                let origin = req.get("origin").and_then(Value::as_str).unwrap_or("");
                client_lookup(origin)
                    .unwrap_or_else(|e| json!({"ok": false, "locked": true, "error": e.to_string()}))
            }
            _ => json!({"ok": false, "error": "unsupported native-host command"}),
        };
        let bytes = ans.to_string().into_bytes();
        stdout.write_all(&(bytes.len() as u32).to_le_bytes())?;
        stdout.write_all(&bytes)?;
        stdout.flush()?;
    }
    Ok(())
}
