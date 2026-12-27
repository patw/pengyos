//! Saved outgoing RDP/VNC connections, LAN discovery, `pengyos-secrets`
//! password lookup, and keyboard/coordinate mapping helpers.

use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use serde::{Deserialize, Serialize};

/// Supported outgoing remote desktop protocols.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Protocol {
    #[default]
    Rdp,
    Vnc,
}

impl Protocol {
    pub fn default_port(self) -> u16 {
        match self {
            Protocol::Rdp => 3389,
            Protocol::Vnc => 5900,
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            Protocol::Rdp => "RDP",
            Protocol::Vnc => "VNC",
        }
    }

    pub fn parse(s: &str) -> Result<Self, String> {
        match s.trim().to_ascii_lowercase().as_str() {
            "rdp" => Ok(Protocol::Rdp),
            "vnc" | "rfb" => Ok(Protocol::Vnc),
            other => Err(format!("unknown protocol {other:?} (expected rdp or vnc)")),
        }
    }
}

/// A saved outgoing remote desktop connection. Passwords are NEVER stored in
/// plaintext here: either reference a `pengyos-secrets` entry via `secret_key`
/// or enter the password at connect time.
#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Connection {
    pub id: String,
    pub name: String,
    pub protocol: Protocol,
    pub host: String,
    pub port: u16,
    #[serde(default)]
    pub username: String,
    #[serde(default)]
    pub domain: String,
    /// Optional `pengyos-secrets` entry title/id to look up the password from.
    #[serde(default)]
    pub secret_key: Option<String>,
    #[serde(default = "default_width")]
    pub width: u16,
    #[serde(default = "default_height")]
    pub height: u16,
    #[serde(default)]
    pub notes: String,
    #[serde(default)]
    pub last_connected: Option<u64>,
}

fn default_width() -> u16 {
    1280
}

fn default_height() -> u16 {
    800
}

impl Connection {
    pub fn new(name: impl Into<String>, protocol: Protocol, host: impl Into<String>) -> Self {
        let name = name.into();
        let host = host.into();
        let id = slug(&name);
        Self {
            id: if id.is_empty() { slug(&host) } else { id },
            name,
            protocol,
            host,
            port: protocol.default_port(),
            username: String::new(),
            domain: String::new(),
            secret_key: None,
            width: default_width(),
            height: default_height(),
            notes: String::new(),
            last_connected: None,
        }
    }

    pub fn endpoint(&self) -> String {
        let host = if self.host.contains(':') && !self.host.starts_with('[') {
            format!("[{}]", self.host)
        } else {
            self.host.clone()
        };
        if self.port == self.protocol.default_port() {
            host
        } else {
            format!("{host}:{}", self.port)
        }
    }

    pub fn socket_addr(&self) -> String {
        let host = if self.host.contains(':') && !self.host.starts_with('[') {
            format!("[{}]", self.host)
        } else {
            self.host.clone()
        };
        format!("{host}:{}", self.port)
    }
}

/// Parse a user-entered `host[:port]` or `rdp://user@host:port` / `vnc://host:port`.
pub fn parse_target(input: &str, default_proto: Protocol) -> Result<(Protocol, String, u16, Option<String>), String> {
    let raw = input.trim();
    if raw.is_empty() {
        return Err("Enter a host name or IP address.".into());
    }
    let (proto, rest) = if let Some(r) = raw.strip_prefix("rdp://") {
        (Protocol::Rdp, r)
    } else if let Some(r) = raw.strip_prefix("vnc://").or_else(|| raw.strip_prefix("rfb://")) {
        (Protocol::Vnc, r)
    } else {
        (default_proto, raw)
    };
    let rest = rest.trim_end_matches('/');
    let (user, hostport) = match rest.rsplit_once('@') {
        Some((u, hp)) if !u.is_empty() => (Some(u.to_string()), hp),
        _ => (None, rest),
    };
    let (host, port) = if let Some(after_bracket) = hostport.strip_prefix('[') {
        let Some((h, tail)) = after_bracket.split_once(']') else {
            return Err("Invalid IPv6 address (missing ']').".into());
        };
        let p = if let Some(ps) = tail.strip_prefix(':') {
            ps.parse::<u16>().map_err(|_| format!("Invalid port {ps:?}"))?
        } else {
            proto.default_port()
        };
        (h.to_string(), p)
    } else if let Some((h, ps)) = hostport.rsplit_once(':') {
        // Only treat as host:port if the part after ':' is a valid u16 and host has no ':'
        if !h.contains(':') {
            let p = ps.parse::<u16>().map_err(|_| format!("Invalid port {ps:?}"))?;
            (h.to_string(), p)
        } else {
            (hostport.to_string(), proto.default_port())
        }
    } else {
        (hostport.to_string(), proto.default_port())
    };
    if host.is_empty() {
        return Err("Enter a host name or IP address.".into());
    }
    Ok((proto, host, port, user))
}

/// Lowercase slug for connection IDs.
pub fn slug(s: &str) -> String {
    let mut out = String::new();
    for c in s.chars() {
        if c.is_ascii_alphanumeric() {
            out.push(c.to_ascii_lowercase());
        } else if !out.ends_with('-') && !out.is_empty() {
            out.push('-');
        }
    }
    while out.ends_with('-') {
        out.pop();
    }
    out.truncate(48);
    out
}

/// Default path for the saved connections file (`~/.config/pengyos-remote-desktop/connections.json`).
pub fn default_store_path() -> PathBuf {
    if let Ok(xdg) = std::env::var("XDG_CONFIG_HOME") {
        if !xdg.is_empty() {
            return PathBuf::from(xdg)
                .join("pengyos-remote-desktop")
                .join("connections.json");
        }
    }
    let home = std::env::var("HOME").unwrap_or_else(|_| "/tmp".into());
    PathBuf::from(home)
        .join(".config")
        .join("pengyos-remote-desktop")
        .join("connections.json")
}

#[derive(Clone, Debug, Default, Serialize, Deserialize)]
struct StoreFile {
    #[serde(default)]
    connections: Vec<Connection>,
}

/// Load saved connections from `path` (returns empty list if missing).
pub fn load_connections(path: &Path) -> Result<Vec<Connection>, String> {
    if !path.exists() {
        return Ok(Vec::new());
    }
    let text = fs::read_to_string(path)
        .map_err(|e| format!("Could not read {}: {e}", path.display()))?;
    let file: StoreFile = serde_json::from_str(&text)
        .map_err(|e| format!("Could not parse {}: {e}", path.display()))?;
    Ok(file.connections)
}

/// Save connections atomically to `path` with mode `0600`.
pub fn save_connections(path: &Path, connections: &[Connection]) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)
            .map_err(|e| format!("Could not create {}: {e}", parent.display()))?;
    }
    let payload = serde_json::to_string_pretty(&StoreFile {
        connections: connections.to_vec(),
    })
    .map_err(|e| format!("Could not encode connections: {e}"))?;
    let tmp = path.with_extension(format!("json.tmp-{}", std::process::id()));
    fs::write(&tmp, payload.as_bytes())
        .map_err(|e| format!("Could not write {}: {e}", tmp.display()))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = fs::set_permissions(&tmp, fs::Permissions::from_mode(0o600));
    }
    fs::rename(&tmp, path).map_err(|e| format!("Could not save {}: {e}", path.display()))
}

/// Add or replace a connection by `id`, returning the updated list.
pub fn upsert_connection(list: &mut Vec<Connection>, mut conn: Connection) {
    if conn.id.is_empty() {
        conn.id = slug(&conn.name);
        if conn.id.is_empty() {
            conn.id = slug(&conn.host);
        }
    }
    if let Some(existing) = list.iter_mut().find(|c| c.id == conn.id) {
        *existing = conn;
    } else {
        list.push(conn);
    }
}

/// Remove a connection by `id` or exact `name` (case-insensitive).
pub fn remove_connection(list: &mut Vec<Connection>, query: &str) -> bool {
    let q = query.trim().to_ascii_lowercase();
    let before = list.len();
    list.retain(|c| c.id.to_ascii_lowercase() != q && c.name.to_ascii_lowercase() != q);
    list.len() != before
}

/// Find a connection by `id` or exact `name` (case-insensitive).
pub fn find_connection<'a>(list: &'a [Connection], query: &str) -> Option<&'a Connection> {
    let q = query.trim().to_ascii_lowercase();
    list.iter()
        .find(|c| c.id.to_ascii_lowercase() == q || c.name.to_ascii_lowercase() == q)
}

/// Look up a password from `pengyos-secrets` (only works when the user's vault
/// daemon is unlocked; never hangs on a TTY prompt).
pub fn lookup_secret(query: &str) -> Result<String, String> {
    let q = query.trim();
    if q.is_empty() {
        return Err("Empty secret name.".into());
    }
    let out = Command::new("pengyos-secrets")
        .args(["get", q])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .output()
        .map_err(|e| format!("Could not run pengyos-secrets: {e}"))?;
    if out.status.success() {
        let pw = String::from_utf8_lossy(&out.stdout)
            .trim_end_matches(['\r', '\n'])
            .to_string();
        if pw.is_empty() {
            Err(format!("No password returned by pengyos-secrets for {q:?}."))
        } else {
            Ok(pw)
        }
    } else {
        let err = String::from_utf8_lossy(&out.stderr).trim().to_string();
        Err(if err.is_empty() {
            format!("Unlock Pengy Secrets first to look up {q:?}.")
        } else {
            err
        })
    }
}

/// A remote desktop service discovered on the local network via mDNS/Avahi.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DiscoveredHost {
    pub name: String,
    pub protocol: Protocol,
    pub host: String,
    pub port: u16,
}

/// Parse `avahi-browse -rt -p` output lines for `_rdp._tcp` and `_rfb._tcp`.
pub fn parse_avahi_browse(output: &str) -> Vec<DiscoveredHost> {
    let mut out = Vec::new();
    for line in output.lines() {
        if !line.starts_with("=;") {
            continue;
        }
        let cols: Vec<&str> = line.split(';').collect();
        // =;iface;IPv4;Name;_rdp._tcp;local;hostname.local;192.168.1.10;3389;txt
        if cols.len() < 9 {
            continue;
        }
        let proto = match cols[4] {
            "_rdp._tcp" => Protocol::Rdp,
            "_rfb._tcp" => Protocol::Vnc,
            _ => continue,
        };
        let Ok(port) = cols[8].parse::<u16>() else {
            continue;
        };
        let name = cols[3].replace("\\032", " ");
        let host = if !cols[6].is_empty() {
            cols[6].to_string()
        } else {
            cols[7].to_string()
        };
        if host.is_empty() {
            continue;
        }
        let item = DiscoveredHost {
            name,
            protocol: proto,
            host,
            port,
        };
        if !out.iter().any(|d: &DiscoveredHost| d.protocol == item.protocol && d.host == item.host && d.port == item.port) {
            out.push(item);
        }
    }
    out
}

/// Discover RDP and VNC hosts on the LAN via `avahi-browse` (best-effort).
pub fn discover_lan_hosts() -> Vec<DiscoveredHost> {
    let mut found = Vec::new();
    for svc in ["_rdp._tcp", "_rfb._tcp"] {
        if let Ok(out) = Command::new("avahi-browse")
            .args(["-rt", "-p", svc])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null())
            .output()
        {
            if out.status.success() {
                found.extend(parse_avahi_browse(&String::from_utf8_lossy(&out.stdout)));
            }
        }
    }
    found
}

/// Map a viewport cursor position `(vx, vy)` inside a container `(vw, vh)` to
/// remote framebuffer pixel coordinates `(rx, ry)` for an aspect-fitted image
/// of size `(rw, rh)`. Returns `None` if the cursor is outside the letterboxed image.
pub fn map_fit_coords(
    vx: f32,
    vy: f32,
    vw: f32,
    vh: f32,
    rw: u32,
    rh: u32,
) -> Option<(u16, u16)> {
    if vw <= 0.0 || vh <= 0.0 || rw == 0 || rh == 0 {
        return None;
    }
    let rw_f = rw as f32;
    let rh_f = rh as f32;
    let scale = (vw / rw_f).min(vh / rh_f);
    let disp_w = rw_f * scale;
    let disp_h = rh_f * scale;
    let off_x = (vw - disp_w) * 0.5;
    let off_y = (vh - disp_h) * 0.5;
    if vx < off_x || vy < off_y || vx > off_x + disp_w || vy > off_y + disp_h {
        return None;
    }
    let rx = (((vx - off_x) / disp_w) * rw_f).clamp(0.0, rw_f - 1.0) as u16;
    let ry = (((vy - off_y) / disp_h) * rh_f).clamp(0.0, rh_f - 1.0) as u16;
    Some((rx, ry))
}

/// Map a US-layout ASCII character or named key to an X11 keysym (for VNC RFB).
pub fn named_key_to_keysym(name: &str) -> Option<u32> {
    Some(match name {
        "Enter" => 0xff0d,
        "Tab" => 0xff09,
        "Backspace" => 0xff08,
        "Escape" => 0xff1b,
        "Delete" => 0xffff,
        "Insert" => 0xff63,
        "Home" => 0xff50,
        "End" => 0xff57,
        "PageUp" => 0xff55,
        "PageDown" => 0xff56,
        "ArrowLeft" => 0xff51,
        "ArrowUp" => 0xff52,
        "ArrowRight" => 0xff53,
        "ArrowDown" => 0xff54,
        "Shift" | "ShiftLeft" => 0xffe1,
        "ShiftRight" => 0xffe2,
        "Control" | "ControlLeft" => 0xffe3,
        "ControlRight" => 0xffe4,
        "Alt" | "AltLeft" => 0xffe9,
        "AltRight" => 0xffea,
        "Super" | "Meta" | "SuperLeft" => 0xffeb,
        "Space" => 0x0020,
        "F1" => 0xffbe,
        "F2" => 0xffbf,
        "F3" => 0xffc0,
        "F4" => 0xffc1,
        "F5" => 0xffc2,
        "F6" => 0xffc3,
        "F7" => 0xffc4,
        "F8" => 0xffc5,
        "F9" => 0xffc6,
        "F10" => 0xffc7,
        "F11" => 0xffc8,
        "F12" => 0xffc9,
        _ => return None,
    })
}

/// Map a named key or ASCII character to a PC/AT Set-1 scancode `(code, extended)` for RDP.
pub fn named_key_to_scancode(name: &str) -> Option<(u8, bool)> {
    Some(match name {
        "Escape" => (0x01, false),
        "Backspace" => (0x0e, false),
        "Tab" => (0x0f, false),
        "Enter" => (0x1c, false),
        "Control" | "ControlLeft" => (0x1d, false),
        "ControlRight" => (0x1d, true),
        "Shift" | "ShiftLeft" => (0x2a, false),
        "ShiftRight" => (0x36, false),
        "Alt" | "AltLeft" => (0x38, false),
        "AltRight" => (0x38, true),
        "Space" => (0x39, false),
        "CapsLock" => (0x3a, false),
        "F1" => (0x3b, false),
        "F2" => (0x3c, false),
        "F3" => (0x3d, false),
        "F4" => (0x3e, false),
        "F5" => (0x3f, false),
        "F6" => (0x40, false),
        "F7" => (0x41, false),
        "F8" => (0x42, false),
        "F9" => (0x43, false),
        "F10" => (0x44, false),
        "F11" => (0x57, false),
        "F12" => (0x58, false),
        "Home" => (0x47, true),
        "ArrowUp" => (0x48, true),
        "PageUp" => (0x49, true),
        "ArrowLeft" => (0x4b, true),
        "ArrowRight" => (0x4d, true),
        "End" => (0x4f, true),
        "ArrowDown" => (0x50, true),
        "PageDown" => (0x51, true),
        "Insert" => (0x52, true),
        "Delete" => (0x53, true),
        "Super" | "Meta" | "SuperLeft" => (0x5b, true),
        _ => return None,
    })
}
