//! GE-Proton runner discovery, SHA-512 verified installation, Steam
//! `compatibilitytools.d` integration, and `umu-launcher` zipapp bootstrap.

use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use serde::{Deserialize, Serialize};
use serde_json::Value;

const GE_PROTON_RELEASES_API: &str =
    "https://api.github.com/repos/GloriousEggroll/proton-ge-custom/releases?per_page=15";
const UMU_LATEST_API: &str =
    "https://api.github.com/repos/Open-Wine-Components/umu-launcher/releases/latest";

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ReleaseInfo {
    pub tag: String,
    pub tarball_url: String,
    pub sha512_url: Option<String>,
    pub size_bytes: u64,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct InstalledRunner {
    pub name: String,
    pub path: PathBuf,
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct SteamTarget {
    pub label: String,
    pub compat_dir: PathBuf,
    pub installed: Vec<String>,
}

pub fn default_home() -> PathBuf {
    PathBuf::from(std::env::var("HOME").unwrap_or_else(|_| "/tmp".into()))
}

pub fn default_data_dir() -> PathBuf {
    let base = std::env::var("XDG_DATA_HOME")
        .ok()
        .filter(|s| !s.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| default_home().join(".local/share"));
    base.join("pengyos-proton")
}

pub fn runners_dir(data_dir: &Path) -> PathBuf {
    data_dir.join("runners")
}

pub fn umu_dir(data_dir: &Path) -> PathBuf {
    data_dir.join("umu")
}

/// Parse GitHub Releases API JSON from `GloriousEggroll/proton-ge-custom` into
/// `x86_64` [`ReleaseInfo`] entries.
pub fn parse_ge_proton_releases(json: &str) -> Result<Vec<ReleaseInfo>, String> {
    let arr: Vec<Value> = serde_json::from_str(json)
        .map_err(|e| format!("Could not parse GE-Proton releases JSON: {e}"))?;
    let mut out = Vec::new();
    for rel in arr {
        let Some(tag) = rel.get("tag_name").and_then(Value::as_str) else {
            continue;
        };
        let Some(assets) = rel.get("assets").and_then(Value::as_array) else {
            continue;
        };
        // Prefer *-x86_64.tar.gz (GE-Proton 11+), else <tag>.tar.gz (GE-Proton 9/10).
        let tar = assets
            .iter()
            .find(|a| {
                let n = a.get("name").and_then(Value::as_str).unwrap_or("");
                n.ends_with("-x86_64.tar.gz")
            })
            .or_else(|| {
                assets.iter().find(|a| {
                    let n = a.get("name").and_then(Value::as_str).unwrap_or("");
                    n.ends_with(".tar.gz") && !n.contains("aarch64") && !n.contains("arm64")
                })
            });
        let Some(tar) = tar else { continue };
        let Some(tar_url) = tar.get("browser_download_url").and_then(Value::as_str) else {
            continue;
        };
        let tar_name = tar.get("name").and_then(Value::as_str).unwrap_or("");
        let expected_sha_name = tar_name.replace(".tar.gz", ".sha512sum");
        let sha_url = assets
            .iter()
            .find(|a| a.get("name").and_then(Value::as_str) == Some(expected_sha_name.as_str()))
            .and_then(|a| a.get("browser_download_url").and_then(Value::as_str))
            .map(String::from);
        let size_bytes = tar.get("size").and_then(Value::as_u64).unwrap_or(0);
        out.push(ReleaseInfo {
            tag: tag.to_string(),
            tarball_url: tar_url.to_string(),
            sha512_url: sha_url,
            size_bytes,
        });
    }
    Ok(out)
}

pub fn fetch_available_ge_proton() -> Result<Vec<ReleaseInfo>, String> {
    let text = curl_get(GE_PROTON_RELEASES_API)?;
    parse_ge_proton_releases(&text)
}

/// List unpacked GE-Proton / Wine runners in `runners_dir`.
pub fn installed_runners(data_dir: &Path) -> Vec<InstalledRunner> {
    let dir = runners_dir(data_dir);
    let Ok(rd) = fs::read_dir(&dir) else {
        return Vec::new();
    };
    let mut out = Vec::new();
    for entry in rd.flatten() {
        let p = entry.path();
        if p.is_dir() && (p.join("proton").is_file() || p.join("files/bin/wine").is_file() || p.join("bin/wine").is_file()) {
            out.push(InstalledRunner {
                name: entry.file_name().to_string_lossy().into_owned(),
                path: p,
            });
        }
    }
    out.sort_by(|a, b| b.name.cmp(&a.name));
    out
}

/// Download, SHA-512 verify, and extract a GE-Proton release into `runners_dir`.
pub fn install_runner(data_dir: &Path, rel: &ReleaseInfo) -> Result<InstalledRunner, String> {
    let rdir = runners_dir(data_dir);
    fs::create_dir_all(&rdir)
        .map_err(|e| format!("Could not create {}: {e}", rdir.display()))?;

    let cache = data_dir.join("cache");
    fs::create_dir_all(&cache)
        .map_err(|e| format!("Could not create {}: {e}", cache.display()))?;
    let archive = cache.join(format!("{}.tar.gz", rel.tag));
    let _ = fs::remove_file(&archive);

    curl_download(&rel.tarball_url, &archive)?;

    if let Some(ref sha_url) = rel.sha512_url {
        let expected_line = curl_get(sha_url)?;
        let expected = expected_line
            .split_whitespace()
            .next()
            .unwrap_or("")
            .to_ascii_lowercase();
        if expected.len() == 128 {
            let got = sha512_file(&archive)?;
            if got != expected {
                let _ = fs::remove_file(&archive);
                return Err(format!(
                    "SHA-512 mismatch for {}: expected {expected}, got {got}",
                    rel.tag
                ));
            }
        }
    }

    let staging = rdir.join(format!(".staging-{}", rel.tag));
    let _ = fs::remove_dir_all(&staging);
    fs::create_dir_all(&staging)
        .map_err(|e| format!("Could not create {}: {e}", staging.display()))?;

    let status = Command::new("tar")
        .args(["-xzf"])
        .arg(&archive)
        .arg("-C")
        .arg(&staging)
        .stdin(Stdio::null())
        .status()
        .map_err(|e| format!("Could not run tar: {e}"))?;
    let _ = fs::remove_file(&archive);
    if !status.success() {
        let _ = fs::remove_dir_all(&staging);
        return Err(format!("Failed to extract {} archive.", rel.tag));
    }

    // Move the single unpacked top-level folder into runners/<name>
    let unpacked = fs::read_dir(&staging)
        .ok()
        .and_then(|mut rd| rd.find_map(|e| e.ok().map(|x| x.path()).filter(|p| p.is_dir())))
        .ok_or_else(|| {
            let _ = fs::remove_dir_all(&staging);
            format!("Archive for {} contained no runner directory.", rel.tag)
        })?;
    let name = unpacked
        .file_name()
        .map(|n| n.to_string_lossy().into_owned())
        .unwrap_or_else(|| rel.tag.clone());
    let dest = rdir.join(&name);
    let _ = fs::remove_dir_all(&dest);
    fs::rename(&unpacked, &dest)
        .map_err(|e| format!("Could not install runner to {}: {e}", dest.display()))?;
    let _ = fs::remove_dir_all(&staging);
    Ok(InstalledRunner { name, path: dest })
}

pub fn remove_runner(data_dir: &Path, name: &str) -> Result<(), String> {
    if name.contains('/') || name.contains("..") || name.is_empty() {
        return Err("Invalid runner name.".into());
    }
    let dest = runners_dir(data_dir).join(name);
    if !dest.exists() {
        return Err(format!("Runner {name:?} is not installed."));
    }
    fs::remove_dir_all(&dest)
        .map_err(|e| format!("Could not remove {}: {e}", dest.display()))
}

/// Discover native and Flatpak Steam `compatibilitytools.d` directories on this machine.
pub fn steam_targets(home: &Path) -> Vec<SteamTarget> {
    let candidates = [
        (
            "Steam (Flatpak)",
            home.join(".var/app/com.valvesoftware.Steam/.local/share/Steam"),
        ),
        ("Steam (Native)", home.join(".local/share/Steam")),
    ];
    let mut out = Vec::new();
    for (label, steam_root) in candidates {
        if !steam_root.is_dir() {
            continue;
        }
        let compat_dir = steam_root.join("compatibilitytools.d");
        let mut installed = Vec::new();
        if let Ok(rd) = fs::read_dir(&compat_dir) {
            for e in rd.flatten() {
                if e.path().is_dir() {
                    installed.push(e.file_name().to_string_lossy().into_owned());
                }
            }
        }
        installed.sort();
        installed.reverse();
        out.push(SteamTarget {
            label: label.into(),
            compat_dir,
            installed,
        });
    }
    out
}

/// Link (or copy for Flatpak sandbox visibility) an installed runner into Steam's
/// `compatibilitytools.d`. Uses a symlink for native Steam and a hard-linked/copied
/// directory for Flatpak Steam (since Flatpak Steam cannot follow symlinks outside
/// its sandbox).
pub fn install_runner_to_steam(runner: &InstalledRunner, target: &SteamTarget) -> Result<(), String> {
    fs::create_dir_all(&target.compat_dir)
        .map_err(|e| format!("Could not create {}: {e}", target.compat_dir.display()))?;
    let dest = target.compat_dir.join(&runner.name);
    let _ = fs::remove_dir_all(&dest);
    let _ = fs::remove_file(&dest);

    let is_flatpak = target.compat_dir.to_string_lossy().contains(".var/app/");
    if is_flatpak {
        let status = Command::new("cp")
            .args(["-a"])
            .arg(&runner.path)
            .arg(&dest)
            .stdin(Stdio::null())
            .status()
            .map_err(|e| format!("Could not copy runner into Steam: {e}"))?;
        if !status.success() {
            return Err("Failed to copy runner into Flatpak Steam.".into());
        }
    } else {
        #[cfg(unix)]
        std::os::unix::fs::symlink(&runner.path, &dest)
            .map_err(|e| format!("Could not symlink runner into Steam: {e}"))?;
    }
    Ok(())
}

pub fn remove_runner_from_steam(name: &str, target: &SteamTarget) -> Result<(), String> {
    if name.contains('/') || name.contains("..") || name.is_empty() {
        return Err("Invalid runner name.".into());
    }
    let dest = target.compat_dir.join(name);
    if dest.is_symlink() || dest.is_file() {
        fs::remove_file(&dest).map_err(|e| e.to_string())
    } else if dest.is_dir() {
        fs::remove_dir_all(&dest).map_err(|e| e.to_string())
    } else {
        Ok(())
    }
}

/// Return path to `umu-run`, downloading the latest official `umu-launcher`
/// zipapp into `~/.local/share/pengyos-proton/umu/umu-run` on demand if needed.
pub fn ensure_umu_run(data_dir: &Path) -> Result<PathBuf, String> {
    if let Ok(out) = Command::new("which")
        .arg("umu-run")
        .stdin(Stdio::null())
        .output()
    {
        if out.status.success() {
            let p = PathBuf::from(String::from_utf8_lossy(&out.stdout).trim());
            if p.is_file() {
                return Ok(p);
            }
        }
    }
    let local_bin = umu_dir(data_dir).join("umu/umu-run");
    if local_bin.is_file() {
        return Ok(local_bin);
    }

    let json = curl_get(UMU_LATEST_API)?;
    let v: Value = serde_json::from_str(&json)
        .map_err(|e| format!("Could not parse umu-launcher release JSON: {e}"))?;
    let url = v
        .get("assets")
        .and_then(Value::as_array)
        .and_then(|arr| {
            arr.iter().find_map(|a| {
                let n = a.get("name").and_then(Value::as_str)?;
                if n.contains("zipapp") && n.ends_with(".tar") {
                    a.get("browser_download_url").and_then(Value::as_str)
                } else {
                    None
                }
            })
        })
        .ok_or_else(|| "Could not find umu-launcher zipapp asset on GitHub.".to_string())?;

    let udir = umu_dir(data_dir);
    fs::create_dir_all(&udir).map_err(|e| e.to_string())?;
    let tar_path = udir.join("umu-zipapp.tar");
    curl_download(url, &tar_path)?;
    let status = Command::new("tar")
        .args(["-xf"])
        .arg(&tar_path)
        .arg("-C")
        .arg(&udir)
        .stdin(Stdio::null())
        .status()
        .map_err(|e| format!("Could not extract umu-launcher: {e}"))?;
    let _ = fs::remove_file(&tar_path);
    if !status.success() || !local_bin.is_file() {
        return Err("Failed to bootstrap umu-launcher zipapp.".into());
    }
    Ok(local_bin)
}

fn curl_get(url: &str) -> Result<String, String> {
    let out = Command::new("curl")
        .args([
            "-fsSL",
            "--max-time",
            "20",
            "-H",
            "User-Agent: pengyos-proton/0.1",
            url,
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .output()
        .map_err(|e| format!("Could not run curl: {e}"))?;
    if out.status.success() {
        Ok(String::from_utf8_lossy(&out.stdout).into_owned())
    } else {
        Err(format!(
            "Network request failed: {}",
            String::from_utf8_lossy(&out.stderr).trim()
        ))
    }
}

fn curl_download(url: &str, dest: &Path) -> Result<(), String> {
    let status = Command::new("curl")
        .args([
            "-fSL",
            "--connect-timeout",
            "15",
            "-H",
            "User-Agent: pengyos-proton/0.1",
            "-o",
        ])
        .arg(dest)
        .arg(url)
        .stdin(Stdio::null())
        .status()
        .map_err(|e| format!("Could not run curl: {e}"))?;
    if status.success() {
        Ok(())
    } else {
        Err(format!("Download failed for {url}"))
    }
}

fn sha512_file(path: &Path) -> Result<String, String> {
    let out = Command::new("sha512sum")
        .arg(path)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .output()
        .map_err(|e| format!("Could not run sha512sum: {e}"))?;
    if !out.status.success() {
        return Err("sha512sum failed".into());
    }
    Ok(String::from_utf8_lossy(&out.stdout)
        .split_whitespace()
        .next()
        .unwrap_or("")
        .to_ascii_lowercase())
}
