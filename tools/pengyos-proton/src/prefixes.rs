//! Isolated Wine/Proton prefixes ("bottles"), launch command builder (via
//! `umu-run` + optional `prime-run` / `gamemoderun`), and `.desktop` shortcut export.

use std::collections::BTreeMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;

use serde::{Deserialize, Serialize};

use crate::runners::runners_dir;

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct PinnedProgram {
    pub name: String,
    pub exe: String,
    #[serde(default)]
    pub args: Vec<String>,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Prefix {
    pub id: String,
    pub name: String,
    /// Runner directory name under `runners/` (e.g. `GE-Proton11-20`).
    pub runner: String,
    /// `GAMEID` passed to `umu-run` (e.g. `umu-0` or a Steam AppID for automatic protonfixes).
    #[serde(default = "default_game_id")]
    pub game_id: String,
    #[serde(default)]
    pub use_dgpu: bool,
    #[serde(default)]
    pub use_gamemode: bool,
    #[serde(default)]
    pub env: BTreeMap<String, String>,
    #[serde(default)]
    pub programs: Vec<PinnedProgram>,
}

fn default_game_id() -> String {
    "umu-0".into()
}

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
    out.truncate(40);
    if out.is_empty() {
        "prefix".into()
    } else {
        out
    }
}

pub fn prefixes_dir(data_dir: &Path) -> PathBuf {
    data_dir.join("prefixes")
}

pub fn prefix_root(data_dir: &Path, id: &str) -> PathBuf {
    prefixes_dir(data_dir).join(id)
}

pub fn wineprefix_dir(data_dir: &Path, id: &str) -> PathBuf {
    prefix_root(data_dir, id).join("pfx")
}

pub fn manifest_path(data_dir: &Path, id: &str) -> PathBuf {
    prefix_root(data_dir, id).join("prefix.json")
}

pub fn list_prefixes(data_dir: &Path) -> Vec<Prefix> {
    let Ok(rd) = fs::read_dir(prefixes_dir(data_dir)) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    for e in rd.flatten() {
        let mp = e.path().join("prefix.json");
        if let Ok(text) = fs::read_to_string(&mp) {
            if let Ok(p) = serde_json::from_str::<Prefix>(&text) {
                out.push(p);
            }
        }
    }
    out.sort_by(|a, b| a.name.to_lowercase().cmp(&b.name.to_lowercase()));
    out
}

pub fn find_prefix(data_dir: &Path, query: &str) -> Option<Prefix> {
    let q = query.trim().to_ascii_lowercase();
    list_prefixes(data_dir)
        .into_iter()
        .find(|p| p.id.to_ascii_lowercase() == q || p.name.to_ascii_lowercase() == q)
}

pub fn save_prefix(data_dir: &Path, prefix: &Prefix) -> Result<(), String> {
    let root = prefix_root(data_dir, &prefix.id);
    fs::create_dir_all(root.join("pfx"))
        .map_err(|e| format!("Could not create {}: {e}", root.display()))?;
    let json = serde_json::to_string_pretty(prefix).map_err(|e| e.to_string())?;
    let mp = manifest_path(data_dir, &prefix.id);
    fs::write(&mp, json.as_bytes()).map_err(|e| format!("Could not write {}: {e}", mp.display()))
}

pub fn delete_prefix(data_dir: &Path, id: &str) -> Result<(), String> {
    if id.contains('/') || id.contains("..") || id.is_empty() {
        return Err("Invalid prefix id.".into());
    }
    let root = prefix_root(data_dir, id);
    if !root.exists() {
        return Err(format!("Prefix {id:?} does not exist."));
    }
    fs::remove_dir_all(&root).map_err(|e| format!("Could not delete {}: {e}", root.display()))
}

/// Build the argv + env needed to launch `exe` inside `prefix` using `umu-run`.
pub fn build_launch_command(
    data_dir: &Path,
    umu_run: &Path,
    prefix: &Prefix,
    exe: &str,
    extra_args: &[String],
) -> Result<Command, String> {
    let runner_name = if prefix.runner.trim().is_empty() {
        crate::runners::installed_runners(data_dir)
            .into_iter()
            .next()
            .map(|r| r.name)
            .ok_or_else(|| {
                "No GE-Proton runner is installed. Install one in Runners first (`pengyos-proton runner install latest`)."
                    .to_string()
            })?
    } else {
        prefix.runner.clone()
    };
    let runner_path = runners_dir(data_dir).join(&runner_name);
    if !runner_path.is_dir() {
        return Err(format!(
            "Runner {runner_name:?} is not installed. Install it first (`pengyos-proton runner install latest`)."
        ));
    }
    let exe_path = Path::new(exe);
    let is_linux_path = exe.starts_with('/') || exe.starts_with("./") || exe.starts_with("../");
    if is_linux_path && !exe_path.is_file() {
        return Err(format!("File not found: {exe}"));
    }

    let pfx = wineprefix_dir(data_dir, &prefix.id);
    fs::create_dir_all(&pfx).map_err(|e| e.to_string())?;

    let mut argv: Vec<String> = Vec::new();
    if prefix.use_gamemode {
        argv.push("gamemoderun".into());
    }
    if prefix.use_dgpu {
        argv.push("prime-run".into());
    }
    argv.push(umu_run.to_string_lossy().into_owned());
    argv.push(exe.to_string());
    argv.extend(extra_args.iter().cloned());

    let mut cmd = Command::new(&argv[0]);
    cmd.args(&argv[1..]);
    if is_linux_path {
        if let Some(parent) = exe_path.parent().filter(|p| p.is_dir()) {
            cmd.current_dir(parent);
        }
    }
    cmd.env("WINEPREFIX", &pfx);
    cmd.env("PROTONPATH", &runner_path);
    cmd.env("GAMEID", if prefix.game_id.is_empty() { "umu-0" } else { &prefix.game_id });
    for (k, v) in &prefix.env {
        cmd.env(k, v);
    }
    Ok(cmd)
}

/// Export a `.desktop` shortcut to `~/.local/share/applications/` so a Windows
/// app or game inside `prefix` appears in the COSMIC Applications grid.
/// Automatically extracts the `.exe`'s embedded PE icon into a `.png` when available.
pub fn export_desktop_shortcut(
    home: &Path,
    prefix: &Prefix,
    label: &str,
    exe: &str,
) -> Result<PathBuf, String> {
    let apps = home.join(".local/share/applications");
    fs::create_dir_all(&apps).map_err(|e| e.to_string())?;
    let slug_lbl = slug(label);
    let file = apps.join(format!("pengyos-proton-{}-{slug_lbl}.desktop", prefix.id));

    let icon_png = home
        .join(".local/share/pengyos-proton/icons")
        .join(format!("{}-{slug_lbl}.png", prefix.id));
    let icon_line = if crate::pe_icon::extract_pe_icon_to_png(Path::new(exe), &icon_png).is_ok() {
        icon_png.display().to_string()
    } else {
        "io.catbee.pengyos.Proton".to_string()
    };

    let escaped_exe = exe.replace('"', "\\\"");
    let content = format!(
        "[Desktop Entry]\n\
         Type=Application\n\
         Name={label}\n\
         Comment=Windows application in PengyOS Proton prefix ({})\n\
         Exec=pengyos-proton run {} \"{escaped_exe}\"\n\
         Icon={icon_line}\n\
         Terminal=false\n\
         Categories=Game;\n",
        prefix.name, prefix.id
    );
    fs::write(&file, content).map_err(|e| format!("Could not write {}: {e}", file.display()))?;
    Ok(file)
}
