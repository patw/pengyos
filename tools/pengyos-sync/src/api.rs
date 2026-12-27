//! Syncthing local REST API client (`127.0.0.1:8384`) and config discovery.
//!
//! Uses `curl` over loopback so the binary needs no extra HTTP/TLS crates and
//! every call is easily mockable in unit tests via the [`Transport`] trait.

use std::fs;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

pub const DEFAULT_API_URL: &str = "http://127.0.0.1:8384";
pub const SERVICE_NAME: &str = "pengyos-sync.service";

/// Where Syncthing stores `config.xml` (Syncthing v2 uses `$XDG_STATE_HOME/syncthing`,
/// v1 used `$XDG_CONFIG_HOME/syncthing`).
pub fn find_config_xml(home: &Path) -> Option<PathBuf> {
    let mut candidates = Vec::new();
    if let Ok(xdg_state) = std::env::var("XDG_STATE_HOME") {
        if !xdg_state.is_empty() {
            candidates.push(PathBuf::from(xdg_state).join("syncthing/config.xml"));
        }
    }
    candidates.push(home.join(".local/state/syncthing/config.xml"));
    if let Ok(xdg_cfg) = std::env::var("XDG_CONFIG_HOME") {
        if !xdg_cfg.is_empty() {
            candidates.push(PathBuf::from(xdg_cfg).join("syncthing/config.xml"));
        }
    }
    candidates.push(home.join(".config/syncthing/config.xml"));
    candidates.into_iter().find(|p| p.is_file())
}

/// Extract `<apikey>...</apikey>` and optional `<address>...</address>` from `config.xml`.
pub fn parse_config_xml(xml: &str) -> Result<(String, String), String> {
    let api_key = extract_tag(xml, "apikey")
        .filter(|s| !s.is_empty())
        .ok_or_else(|| "Syncthing config.xml has no <apikey>".to_string())?;
    let gui_section = extract_tag(xml, "gui").unwrap_or_default();
    let addr = extract_tag(&gui_section, "address")
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| "127.0.0.1:8384".into());
    let base_url = if addr.starts_with("http://") || addr.starts_with("https://") {
        addr
    } else {
        format!("http://{addr}")
    };
    Ok((api_key, base_url))
}

fn extract_tag(xml: &str, tag: &str) -> Option<String> {
    let open = format!("<{tag}>");
    let open_attrs = format!("<{tag} ");
    let start = if let Some(i) = xml.find(&open) {
        i + open.len()
    } else if let Some(i) = xml.find(&open_attrs) {
        let rest = &xml[i..];
        let close_gt = rest.find('>')?;
        i + close_gt + 1
    } else {
        return None;
    };
    let close = format!("</{tag}>");
    let end = xml[start..].find(&close)?;
    Some(xml[start..start + end].trim().to_string())
}

/// Abstract HTTP transport so tests can run offline with a fake Syncthing API.
pub trait Transport {
    fn request(
        &self,
        method: &str,
        path: &str,
        body: Option<&str>,
    ) -> Result<String, String>;
}

/// Real loopback `curl` transport talking to Syncthing's REST API.
#[derive(Clone, Debug)]
pub struct CurlTransport {
    pub base_url: String,
    pub api_key: String,
}

impl CurlTransport {
    pub fn discover(home: &Path) -> Result<Self, String> {
        let cfg_path = find_config_xml(home).ok_or_else(|| {
            "Syncthing is not initialized yet. Enable Sync (`pengyos-sync enable`) first."
                .to_string()
        })?;
        let xml = fs::read_to_string(&cfg_path)
            .map_err(|e| format!("Could not read {}: {e}", cfg_path.display()))?;
        let (api_key, base_url) = parse_config_xml(&xml)?;
        Ok(Self { base_url, api_key })
    }
}

impl Transport for CurlTransport {
    fn request(
        &self,
        method: &str,
        path: &str,
        body: Option<&str>,
    ) -> Result<String, String> {
        let url = format!("{}{}", self.base_url.trim_end_matches('/'), path);
        let mut cmd = Command::new("curl");
        cmd.args([
            "-sS",
            "--max-time",
            "5",
            "-X",
            method,
            "-H",
            &format!("X-API-Key: {}", self.api_key),
            "-H",
            "Content-Type: application/json",
            "-w",
            "\n%{http_code}",
        ]);
        if body.is_some() {
            cmd.args(["--data-binary", "@-"]);
        }
        cmd.arg(&url)
            .stdin(if body.is_some() {
                Stdio::piped()
            } else {
                Stdio::null()
            })
            .stdout(Stdio::piped())
            .stderr(Stdio::piped());

        let mut child = cmd
            .spawn()
            .map_err(|e| format!("Could not run curl: {e}"))?;
        if let (Some(b), Some(mut stdin)) = (body, child.stdin.take()) {
            let _ = stdin.write_all(b.as_bytes());
        }
        let out = child
            .wait_with_output()
            .map_err(|e| format!("curl failed: {e}"))?;
        if !out.status.success() {
            let err = String::from_utf8_lossy(&out.stderr).trim().to_string();
            return Err(if err.is_empty() {
                "Could not reach Syncthing daemon (is pengyos-sync.service running?)".into()
            } else {
                format!("Syncthing unreachable: {err}")
            });
        }
        let raw = String::from_utf8_lossy(&out.stdout);
        let (resp_body, code_str) = raw.rsplit_once('\n').unwrap_or((&raw, "200"));
        let code: u16 = code_str.trim().parse().unwrap_or(0);
        if (200..300).contains(&code) {
            Ok(resp_body.to_string())
        } else {
            Err(format!(
                "Syncthing API error ({code}): {}",
                resp_body.trim()
            ))
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct DeviceInfo {
    pub id: String,
    pub name: String,
    pub connected: bool,
    pub paused: bool,
    pub address: String,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct FolderInfo {
    pub id: String,
    pub label: String,
    pub path: String,
    pub paused: bool,
    pub devices: Vec<String>,
    pub state: String,
    pub need_files: u64,
    pub global_files: u64,
    pub is_profile: bool,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct PendingDevice {
    pub id: String,
    pub name: String,
    pub address: String,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct PendingFolder {
    pub id: String,
    pub label: String,
    pub offered_by: Vec<String>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct SyncSnapshot {
    pub running: bool,
    pub my_id: String,
    pub version: String,
    pub devices: Vec<DeviceInfo>,
    pub folders: Vec<FolderInfo>,
    pub pending_devices: Vec<PendingDevice>,
    pub pending_folders: Vec<PendingFolder>,
}

/// High-level Syncthing API wrapper.
pub struct SyncClient<T: Transport> {
    pub transport: T,
}

impl<T: Transport> SyncClient<T> {
    pub fn new(transport: T) -> Self {
        Self { transport }
    }

    pub fn get_json(&self, path: &str) -> Result<Value, String> {
        let text = self.transport.request("GET", path, None)?;
        serde_json::from_str(&text)
            .map_err(|e| format!("Invalid JSON from {path}: {e}"))
    }

    pub fn snapshot(&self) -> Result<SyncSnapshot, String> {
        let status = self.get_json("/rest/system/status")?;
        let my_id = status
            .get("myID")
            .and_then(Value::as_str)
            .unwrap_or_default()
            .to_string();
        let version = self
            .get_json("/rest/system/version")
            .ok()
            .and_then(|v| v.get("version").and_then(Value::as_str).map(String::from))
            .unwrap_or_default();

        let conns = self
            .get_json("/rest/system/connections")
            .unwrap_or_else(|_| json!({}));
        let cfg_devices = self
            .get_json("/rest/config/devices")
            .unwrap_or_else(|_| json!([]));
        let mut devices = Vec::new();
        if let Some(arr) = cfg_devices.as_array() {
            for d in arr {
                let id = d.get("deviceID").and_then(Value::as_str).unwrap_or_default();
                if id.is_empty() || id == my_id {
                    continue;
                }
                let name = d
                    .get("name")
                    .and_then(Value::as_str)
                    .filter(|s| !s.is_empty())
                    .unwrap_or(id)
                    .to_string();
                let paused = d.get("paused").and_then(Value::as_bool).unwrap_or(false);
                let conn_entry = conns.get("connections").and_then(|c| c.get(id));
                let connected = conn_entry
                    .and_then(|c| c.get("connected"))
                    .and_then(Value::as_bool)
                    .unwrap_or(false);
                let address = conn_entry
                    .and_then(|c| c.get("address"))
                    .and_then(Value::as_str)
                    .unwrap_or_default()
                    .to_string();
                devices.push(DeviceInfo {
                    id: id.to_string(),
                    name,
                    connected,
                    paused,
                    address,
                });
            }
        }

        let cfg_folders = self
            .get_json("/rest/config/folders")
            .unwrap_or_else(|_| json!([]));
        let mut folders = Vec::new();
        if let Some(arr) = cfg_folders.as_array() {
            for f in arr {
                let id = f.get("id").and_then(Value::as_str).unwrap_or_default();
                if id.is_empty() {
                    continue;
                }
                let label = f
                    .get("label")
                    .and_then(Value::as_str)
                    .filter(|s| !s.is_empty())
                    .unwrap_or(id)
                    .to_string();
                let path = f
                    .get("path")
                    .and_then(Value::as_str)
                    .unwrap_or_default()
                    .to_string();
                let paused = f.get("paused").and_then(Value::as_bool).unwrap_or(false);
                let devs: Vec<String> = f
                    .get("devices")
                    .and_then(Value::as_array)
                    .map(|a| {
                        a.iter()
                            .filter_map(|x| x.get("deviceID").and_then(Value::as_str))
                            .filter(|did| *did != my_id)
                            .map(String::from)
                            .collect()
                    })
                    .unwrap_or_default();
                let db = self
                    .get_json(&format!("/rest/db/status?folder={}", url_encode(id)))
                    .unwrap_or_else(|_| json!({}));
                let state = db
                    .get("state")
                    .and_then(Value::as_str)
                    .unwrap_or(if paused { "paused" } else { "idle" })
                    .to_string();
                let need_files = db.get("needFiles").and_then(Value::as_u64).unwrap_or(0);
                let global_files = db.get("globalFiles").and_then(Value::as_u64).unwrap_or(0);
                folders.push(FolderInfo {
                    id: id.to_string(),
                    label,
                    path,
                    paused,
                    devices: devs,
                    state,
                    need_files,
                    global_files,
                    is_profile: id.starts_with("pengyos-profile-"),
                });
            }
        }

        let pend_devs_json = self
            .get_json("/rest/cluster/pending/devices")
            .unwrap_or_else(|_| json!({}));
        let mut pending_devices = Vec::new();
        if let Some(obj) = pend_devs_json.as_object() {
            for (id, v) in obj {
                pending_devices.push(PendingDevice {
                    id: id.clone(),
                    name: v
                        .get("name")
                        .and_then(Value::as_str)
                        .filter(|s| !s.is_empty())
                        .unwrap_or(id)
                        .to_string(),
                    address: v
                        .get("address")
                        .and_then(Value::as_str)
                        .unwrap_or_default()
                        .to_string(),
                });
            }
        }

        let pend_folders_json = self
            .get_json("/rest/cluster/pending/folders")
            .unwrap_or_else(|_| json!({}));
        let mut pending_folders = Vec::new();
        if let Some(obj) = pend_folders_json.as_object() {
            for (id, v) in obj {
                let mut label = id.clone();
                let mut offered_by = Vec::new();
                if let Some(offers) = v.get("offeredBy").and_then(Value::as_object) {
                    for (dev_id, offer) in offers {
                        offered_by.push(dev_id.clone());
                        if let Some(l) = offer.get("label").and_then(Value::as_str) {
                            if !l.is_empty() {
                                label = l.to_string();
                            }
                        }
                    }
                }
                pending_folders.push(PendingFolder {
                    id: id.clone(),
                    label,
                    offered_by,
                });
            }
        }

        Ok(SyncSnapshot {
            running: true,
            my_id,
            version,
            devices,
            folders,
            pending_devices,
            pending_folders,
        })
    }

    /// Pair (add) a remote device and automatically share any active `pengyos-profile-*`
    /// folders with it so Macro Profiles link seamlessly across paired machines.
    pub fn pair_device(&self, device_id: &str, name: Option<&str>) -> Result<(), String> {
        let id = device_id.trim();
        if id.is_empty() {
            return Err("Device ID cannot be empty.".into());
        }
        let body = json!({
            "deviceID": id,
            "name": name.unwrap_or(""),
            "addresses": ["dynamic"],
            "autoAcceptFolders": false
        });
        self.transport
            .request("PUT", &format!("/rest/config/devices/{}", url_encode(id)), Some(&body.to_string()))?;

        // Share any active Macro Profiles with the newly paired device.
        if let Ok(Value::Array(folders)) = self.get_json("/rest/config/folders") {
            for mut f in folders {
                let fid = f.get("id").and_then(Value::as_str).unwrap_or_default().to_string();
                if !fid.starts_with("pengyos-profile-") {
                    continue;
                }
                if let Some(devs) = f.get_mut("devices").and_then(Value::as_array_mut) {
                    let already = devs
                        .iter()
                        .any(|d| d.get("deviceID").and_then(Value::as_str) == Some(id));
                    if !already {
                        devs.push(json!({ "deviceID": id }));
                        let _ = self.transport.request(
                            "PUT",
                            &format!("/rest/config/folders/{}", url_encode(&fid)),
                            Some(&f.to_string()),
                        );
                    }
                }
            }
        }
        Ok(())
    }

    pub fn unpair_device(&self, device_id: &str) -> Result<(), String> {
        self.transport
            .request("DELETE", &format!("/rest/config/devices/{}", url_encode(device_id)), None)?;
        Ok(())
    }

    /// Add or update a synced folder (used for Macro Profiles, Publish, and Subscribe).
    pub fn upsert_folder(
        &self,
        folder_id: &str,
        label: &str,
        path: &Path,
        share_with: &[String],
    ) -> Result<(), String> {
        let snap = self.snapshot()?;
        let mut dev_objs: Vec<Value> = vec![json!({ "deviceID": snap.my_id })];
        for did in share_with {
            if did != &snap.my_id && !dev_objs.iter().any(|v| v.get("deviceID").and_then(Value::as_str) == Some(did.as_str())) {
                dev_objs.push(json!({ "deviceID": did }));
            }
        }
        let body = json!({
            "id": folder_id,
            "label": label,
            "path": path.to_string_lossy(),
            "type": "sendreceive",
            "devices": dev_objs,
            "fsWatcherEnabled": true,
            "fsWatcherDelayS": 5,
            "rescanIntervalS": 3600
        });
        self.transport.request(
            "PUT",
            &format!("/rest/config/folders/{}", url_encode(folder_id)),
            Some(&body.to_string()),
        )?;
        Ok(())
    }

    pub fn remove_folder(&self, folder_id: &str) -> Result<(), String> {
        self.transport.request(
            "DELETE",
            &format!("/rest/config/folders/{}", url_encode(folder_id)),
            None,
        )?;
        Ok(())
    }
}

pub fn url_encode(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for b in s.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                out.push(b as char);
            }
            _ => out.push_str(&format!("%{b:02X}")),
        }
    }
    out
}

/// Enable and start `pengyos-sync.service` via `systemctl --user`.
pub fn service_enable() -> Result<(), String> {
    run_systemctl(&["--user", "enable", "--now", SERVICE_NAME])
}

/// Stop and disable `pengyos-sync.service` via `systemctl --user`.
pub fn service_disable() -> Result<(), String> {
    run_systemctl(&["--user", "disable", "--now", SERVICE_NAME])
}

pub fn service_is_active() -> bool {
    Command::new("systemctl")
        .args(["--user", "is-active", "--quiet", SERVICE_NAME])
        .status()
        .is_ok_and(|s| s.success())
}

fn run_systemctl(args: &[&str]) -> Result<(), String> {
    let out = Command::new("systemctl")
        .args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .output()
        .map_err(|e| format!("Could not run systemctl: {e}"))?;
    if out.status.success() {
        Ok(())
    } else {
        let err = String::from_utf8_lossy(&out.stderr).trim().to_string();
        Err(if err.is_empty() {
            format!("systemctl {:?} failed", args)
        } else {
            err
        })
    }
}
