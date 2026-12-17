//! Persistent user settings (`~/.config/pengyos-secrets/config.json`),
//! default `.kdbx` vault location, XDG autostart, and COSMIC custom shortcut (`Super+P`).

use std::fs;
use std::path::{Path, PathBuf};

use anyhow::{Context, Result};
use serde::{Deserialize, Serialize};

pub const DEFAULT_IDLE_SECS: u64 = 300;
pub const DEFAULT_CLIPBOARD_CLEAR_SECS: u64 = 30;
pub const DEFAULT_HOTKEY_KEY: &str = "p";

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct Config {
    /// Path to the active `.kdbx` vault file (None before first-run setup).
    #[serde(default)]
    pub vault_path: Option<String>,
    /// Auto-lock daemon after this many seconds of inactivity.
    #[serde(default = "default_idle")]
    pub idle_secs: u64,
    /// Clear clipboard this many seconds after copying a secret (0 = disabled).
    #[serde(default = "default_clip")]
    pub clipboard_clear_secs: u64,
    /// Start the unlock daemon at login (XDG autostart).
    #[serde(default = "default_true")]
    pub autostart: bool,
    /// Global COSMIC shortcut modifiers (default: `["Super"]`).
    #[serde(default = "default_mods")]
    pub hotkey_modifiers: Vec<String>,
    /// Global COSMIC shortcut key (default: `"p"` -> `Super+P`).
    #[serde(default = "default_key")]
    pub hotkey_key: String,
    /// Enable the authenticated loopback HTTP bridge for Waddle extensions.
    #[serde(default = "default_true")]
    pub browser_bridge: bool,
}

fn default_idle() -> u64 {
    DEFAULT_IDLE_SECS
}
fn default_clip() -> u64 {
    DEFAULT_CLIPBOARD_CLEAR_SECS
}
fn default_true() -> bool {
    true
}
fn default_mods() -> Vec<String> {
    vec!["Super".into()]
}
fn default_key() -> String {
    DEFAULT_HOTKEY_KEY.into()
}

impl Default for Config {
    fn default() -> Self {
        Self {
            vault_path: None,
            idle_secs: DEFAULT_IDLE_SECS,
            clipboard_clear_secs: DEFAULT_CLIPBOARD_CLEAR_SECS,
            autostart: true,
            hotkey_modifiers: default_mods(),
            hotkey_key: default_key(),
            browser_bridge: true,
        }
    }
}

pub fn config_dir() -> PathBuf {
    if let Some(xdg) = std::env::var_os("XDG_CONFIG_HOME") {
        if !xdg.is_empty() {
            return PathBuf::from(xdg).join("pengyos-secrets");
        }
    }
    home_dir().join(".config/pengyos-secrets")
}

pub fn config_path() -> PathBuf {
    config_dir().join("config.json")
}

pub fn home_dir() -> PathBuf {
    std::env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/tmp"))
}

/// Reasonable default location for a newly created `.kdbx` vault.
/// Users can override this in first-run or Settings (e.g. Syncthing, NAS, GDrive).
pub fn default_vault_path() -> PathBuf {
    let docs = home_dir().join("Documents");
    if docs.is_dir() {
        docs.join("pengy-secrets.kdbx")
    } else {
        home_dir().join(".local/share/pengyos-secrets/vault.kdbx")
    }
}

pub fn config_exists() -> bool {
    config_path().is_file()
}

pub fn load() -> Config {
    fs::read_to_string(config_path())
        .ok()
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_default()
}

pub fn save(cfg: &Config) -> Result<()> {
    let dir = config_dir();
    fs::create_dir_all(&dir)?;
    let p = config_path();
    let tmp = p.with_extension("json.tmp");
    fs::write(&tmp, serde_json::to_string_pretty(cfg)?)?;
    fs::rename(&tmp, &p)?;
    Ok(())
}

pub fn resolved_vault_path(cli_override: Option<&Path>) -> PathBuf {
    if let Some(p) = cli_override {
        return p.to_path_buf();
    }
    if let Some(p) = load().vault_path {
        if !p.trim().is_empty() {
            return PathBuf::from(p);
        }
    }
    default_vault_path()
}

pub fn autostart_path() -> PathBuf {
    let base = std::env::var_os("XDG_CONFIG_HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".config"));
    base.join("autostart/io.catbee.pengyos.Secrets-daemon.desktop")
}

pub fn set_autostart(exe: &Path, enabled: bool) -> Result<()> {
    let path = autostart_path();
    if !enabled {
        let _ = fs::remove_file(&path);
        return Ok(());
    }
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)?;
    }
    let content = format!(
        "[Desktop Entry]\n\
         Type=Application\n\
         Name=Pengy Secrets Daemon\n\
         Comment=Keeps your KDBX vault unlocked across apps until idle\n\
         Exec={} daemon\n\
         Icon=io.catbee.pengyos.PengySecrets-symbolic\n\
         X-GNOME-Autostart-enabled=true\n\
         NoDisplay=true\n",
        exe.display()
    );
    fs::write(&path, content).with_context(|| format!("writing {}", path.display()))?;
    Ok(())
}

/// Format hotkey label for UI display (e.g. `Super + P`).
pub fn hotkey_label(cfg: &Config) -> String {
    let mut parts = cfg.hotkey_modifiers.clone();
    parts.push(cfg.hotkey_key.to_ascii_uppercase());
    parts.join(" + ")
}

/// Write/update the Pengy Secrets entry in COSMIC's custom shortcuts file
/// (`~/.config/cosmic/com.system76.CosmicSettings.Shortcuts/v1/custom`),
/// preserving all other user shortcuts.
pub fn install_cosmic_hotkey(cfg: &Config) -> Result<()> {
    let base = std::env::var_os("XDG_CONFIG_HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".config"));
    let dir = base.join("cosmic/com.system76.CosmicSettings.Shortcuts/v1");
    fs::create_dir_all(&dir)?;
    let path = dir.join("custom");

    let existing = fs::read_to_string(&path).unwrap_or_else(|_| "{\n}\n".into());
    // Strip any prior pengyos-secrets binding while keeping all other shortcuts.
    let mut kept: Vec<&str> = existing
        .lines()
        .filter(|l| {
            !l.contains("pengyos-secrets")
                && !l.contains("pengysecrets")
                && l.trim() != "{"
                && l.trim() != "}"
        })
        .collect();

    let mods = cfg.hotkey_modifiers.join(", ");
    let entry = format!(
        "    (modifiers: [{mods}], key: \"{}\"): Spawn(\"pengyos-secrets\"),",
        cfg.hotkey_key.to_ascii_lowercase()
    );
    let mut out = String::from("{\n");
    for line in kept.drain(..) {
        if !line.trim().is_empty() {
            out.push_str(line);
            out.push('\n');
        }
    }
    out.push_str(&entry);
    out.push_str("\n}\n");
    fs::write(&path, out).with_context(|| format!("writing {}", path.display()))?;
    Ok(())
}
