//! Macro Profiles for `pengyos-sync`.
//!
//! Each profile uses a fixed, well-known Syncthing folder ID (`pengyos-profile-*`)
//! so turning on a profile on any two paired PengyOS machines links them
//! automatically without manual folder-ID sharing.

use std::fs;
use std::path::{Path, PathBuf};

use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct ProfileDef {
    pub id: &'static str,
    pub folder_id: &'static str,
    pub name: &'static str,
    pub summary: &'static str,
    /// Relative to `$HOME`.
    pub rel_path: &'static str,
    /// Default `.stignore` patterns written once if the folder has none yet.
    pub stignore: &'static str,
}

pub const PROFILES: &[ProfileDef] = &[
    ProfileDef {
        id: "documents",
        folder_id: "pengyos-profile-documents",
        name: "Documents",
        summary: "Your ~/Documents folder across all paired machines.",
        rel_path: "Documents",
        stignore: ".DS_Store\n*.tmp\n~*\n",
    },
    ProfileDef {
        id: "pictures",
        folder_id: "pengyos-profile-pictures",
        name: "Pictures",
        summary: "Your ~/Pictures and screenshots across all paired machines.",
        rel_path: "Pictures",
        stignore: ".DS_Store\n*.tmp\n",
    },
    ProfileDef {
        id: "browser",
        folder_id: "pengyos-profile-waddle",
        name: "Waddle Browser",
        summary: "Waddle bookmarks, preferences, and site permissions (never live caches/DBs).",
        rel_path: ".config/Waddle",
        stignore: "*.db\n*.db-wal\n*.db-shm\n*.lock\n*.tmp\nCache*\n",
    },
    ProfileDef {
        id: "themes",
        folder_id: "pengyos-profile-themes",
        name: "Theme Settings",
        summary: "Saved PengyOS Looks, colour library, and active theme preferences.",
        rel_path: ".local/share/pengyos-themes",
        stignore: "undo\nundo/**\n.read-*\n.swatch-*\n*.tmp-*\n",
    },
    ProfileDef {
        id: "skills",
        folder_id: "pengyos-profile-skills",
        name: "Pengy Skills",
        summary: "Your ~/skills directory for Pengy agent skills and workflows.",
        rel_path: "skills",
        stignore: "__pycache__\n*.pyc\n.venv\nnode_modules\n",
    },
];

pub fn find_profile(id_or_folder_id: &str) -> Option<&'static ProfileDef> {
    let q = id_or_folder_id.trim().to_ascii_lowercase();
    PROFILES
        .iter()
        .find(|p| p.id == q || p.folder_id == q || p.name.to_ascii_lowercase() == q)
}

pub fn default_home() -> PathBuf {
    PathBuf::from(std::env::var("HOME").unwrap_or_else(|_| "/tmp".into()))
}

pub fn profile_path(home: &Path, profile: &ProfileDef) -> PathBuf {
    home.join(profile.rel_path)
}

/// Ensure the profile directory exists and seed `.stignore` if absent.
pub fn prepare_profile_dir(dir: &Path, stignore: &str) -> Result<(), String> {
    fs::create_dir_all(dir)
        .map_err(|e| format!("Could not create {}: {e}", dir.display()))?;
    if !stignore.is_empty() {
        let ig = dir.join(".stignore");
        if !ig.exists() {
            fs::write(&ig, stignore)
                .map_err(|e| format!("Could not write {}: {e}", ig.display()))?;
        }
    }
    Ok(())
}

/// Convert a label/name into a clean Syncthing folder ID (`pengyos-share-<slug>`).
pub fn share_folder_id(label: &str) -> String {
    let mut s = String::new();
    for c in label.chars() {
        if c.is_ascii_alphanumeric() {
            s.push(c.to_ascii_lowercase());
        } else if !s.ends_with('-') && !s.is_empty() {
            s.push('-');
        }
    }
    while s.ends_with('-') {
        s.pop();
    }
    s.truncate(40);
    if s.is_empty() {
        "pengyos-share-folder".into()
    } else {
        format!("pengyos-share-{s}")
    }
}
