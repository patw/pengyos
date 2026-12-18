//! Desktop panel & dock layouts for COSMIC (`com.system76.CosmicPanel*`).
//!
//! Writes only the standard `cosmic-config` keys `cosmic-panel` watches, so
//! switching layouts takes effect immediately with zero restart, preserves
//! PengyOS tray applets (`FansApplet`, `SecretsApplet`) and pinned favorites,
//! and hooks into `desktop::snapshot` / `desktop::undo`.

use std::fs;

use crate::{desktop, io_at, write_atomic, Paths, Result, err};

const PANEL_ROOT: &str = "com.system76.CosmicPanel";
const PANEL_ID: &str = "com.system76.CosmicPanel.Panel";
const DOCK_ID: &str = "com.system76.CosmicPanel.Dock";

const WORKSPACES: &str = "com.system76.CosmicPanelWorkspacesButton";
const APPS: &str = "com.system76.CosmicPanelAppButton";
const LAUNCHER: &str = "com.system76.CosmicPanelLauncherButton";
const APP_LIST: &str = "com.system76.CosmicAppList";
const MINIMIZE: &str = "com.system76.CosmicAppletMinimize";
const TIME: &str = "com.system76.CosmicAppletTime";

const DEFAULT_TRAY: [&str; 12] = [
    "com.system76.CosmicAppletInputSources",
    "com.system76.CosmicAppletA11y",
    "com.system76.CosmicAppletStatusArea",
    "com.system76.CosmicAppletTiling",
    "io.catbee.pengyos.FansApplet",
    "io.catbee.pengyos.SecretsApplet",
    "com.system76.CosmicAppletAudio",
    "com.system76.CosmicAppletBluetooth",
    "com.system76.CosmicAppletNetwork",
    "com.system76.CosmicAppletBattery",
    "com.system76.CosmicAppletNotifications",
    "com.system76.CosmicAppletPower",
];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum PreviewKind {
    PengyDefault,
    ClassicTaskbar,
    CenteredTaskbar,
    FloatingDock,
    SideDock,
    TopBarOnly,
    BottomPanel,
}

#[derive(Clone, Copy, Debug)]
pub struct Layout {
    pub id: &'static str,
    pub name: &'static str,
    pub summary: &'static str,
    pub preview: PreviewKind,
}

pub const ALL: &[Layout] = &[
    Layout {
        id: "pengyos",
        name: "PengyOS Default",
        summary: "Top bar with a centered floating bottom dock — Launcher, Workspaces, and Applications right on the dock.",
        preview: PreviewKind::PengyDefault,
    },
    Layout {
        id: "classic-taskbar",
        name: "Classic Taskbar",
        summary: "Single full-width bottom taskbar with Applications, search, and open apps on the left; tray and clock on the right.",
        preview: PreviewKind::ClassicTaskbar,
    },
    Layout {
        id: "centered-taskbar",
        name: "Centered Taskbar",
        summary: "Single full-width bottom taskbar with centered app icons and launcher, Workspaces on the left, tray and clock on the right.",
        preview: PreviewKind::CenteredTaskbar,
    },
    Layout {
        id: "floating-dock",
        name: "Floating Dock",
        summary: "Slim top bar with a centered floating pill dock at the bottom for Applications, running apps, and minimized windows.",
        preview: PreviewKind::FloatingDock,
    },
    Layout {
        id: "side-dock",
        name: "Side Dock",
        summary: "Slim top bar paired with a full-height dock along the left edge — apps at top, Applications button at bottom.",
        preview: PreviewKind::SideDock,
    },
    Layout {
        id: "top-bar",
        name: "Clean Top Bar",
        summary: "Minimal single top bar with Workspaces and Applications on the left, clock in the center, and no bottom dock.",
        preview: PreviewKind::TopBarOnly,
    },
    Layout {
        id: "bottom-panel",
        name: "Compact Bottom Panel",
        summary: "Single bottom panel with Applications and task list on the left, Workspaces, system tray, and clock on the right.",
        preview: PreviewKind::BottomPanel,
    },
];

pub fn find(id: &str) -> Option<&'static Layout> {
    ALL.iter().find(|l| l.id.eq_ignore_ascii_case(id))
}

fn write_key(paths: &Paths, id: &str, key: &str, ron_val: &str) -> Result<()> {
    let dir = paths.cosmic().join(id).join("v1");
    io_at(fs::create_dir_all(&dir), "cannot create", &dir)?;
    write_atomic(&dir.join(key), ron_val.as_bytes())
}

fn format_vec(items: &[String]) -> String {
    let inner: Vec<String> = items.iter().map(|s| format!("{s:?}")).collect();
    format!("[{}]", inner.join(", "))
}

fn format_opt_vec(items: Option<&[String]>) -> String {
    match items {
        Some(v) => format!("Some({})", format_vec(v)),
        None => "None".to_string(),
    }
}

fn format_wings(wings: Option<(&[String], &[String])>) -> String {
    match wings {
        Some((l, r)) => format!("Some(({}, {}))", format_vec(l), format_vec(r)),
        None => "None".to_string(),
    }
}

fn s(slice: &[&str]) -> Vec<String> {
    slice.iter().map(|x| (*x).to_string()).collect()
}

/// Read the user's or system's current right-wing tray applets so switching
/// layouts preserves PengyOS applets (`FansApplet`, `SecretsApplet`) and any
/// custom tray applets the user added.
fn current_tray(paths: &Paths) -> Vec<String> {
    let raw = std::iter::once(paths.cosmic())
        .chain(paths.system_data.iter().map(|d| d.join("cosmic")))
        .find_map(|base| fs::read_to_string(base.join(PANEL_ID).join("v1/plugins_wings")).ok());

    if let Some(text) = raw {
        if let Ok(Some((_, right))) = ron::from_str::<Option<(Vec<String>, Vec<String>)>>(&text) {
            let filtered: Vec<String> = right
                .into_iter()
                .filter(|id| {
                    id != TIME
                        && id != WORKSPACES
                        && id != APPS
                        && id != LAUNCHER
                        && id != APP_LIST
                        && id != MINIMIZE
                })
                .collect();
            if !filtered.is_empty() {
                return filtered;
            }
        }
    }
    s(&DEFAULT_TRAY)
}

struct BarSpec {
    anchor: &'static str,
    expand_to_edges: bool,
    anchor_gap: bool,
    border_radius: u32,
    size: &'static str,
    margin: u32,
    wings: Option<(Vec<String>, Vec<String>)>,
    center: Option<Vec<String>>,
}

fn write_bar(paths: &Paths, id: &str, spec: &BarSpec) -> Result<()> {
    write_key(paths, id, "anchor", spec.anchor)?;
    write_key(paths, id, "expand_to_edges", if spec.expand_to_edges { "true" } else { "false" })?;
    write_key(paths, id, "anchor_gap", if spec.anchor_gap { "true" } else { "false" })?;
    write_key(paths, id, "border_radius", &spec.border_radius.to_string())?;
    write_key(paths, id, "size", spec.size)?;
    write_key(paths, id, "margin", &spec.margin.to_string())?;
    write_key(
        paths,
        id,
        "plugins_wings",
        &format_wings(spec.wings.as_ref().map(|(l, r)| (l.as_slice(), r.as_slice()))),
    )?;
    write_key(paths, id, "plugins_center", &format_opt_vec(spec.center.as_deref()))?;
    Ok(())
}

/// Apply a desktop layout live (with an undo snapshot taken first).
pub fn apply(paths: &Paths, id: &str) -> Result<&'static Layout> {
    let layout = find(id).ok_or_else(|| err!("unknown layout {id:?}"))?;
    desktop::snapshot(paths, &format!("layout {}", layout.name))?;

    let tray = current_tray(paths);
    let mut tray_with_time = tray.clone();
    tray_with_time.push(TIME.into());

    match layout.preview {
        PreviewKind::PengyDefault => {
            write_bar(
                paths,
                PANEL_ID,
                &BarSpec {
                    anchor: "Top",
                    expand_to_edges: true,
                    anchor_gap: false,
                    border_radius: 0,
                    size: "XS",
                    margin: 0,
                    wings: Some((s(&[WORKSPACES, APPS]), tray)),
                    center: Some(s(&[TIME])),
                },
            )?;
            write_bar(
                paths,
                DOCK_ID,
                &BarSpec {
                    anchor: "Bottom",
                    expand_to_edges: false,
                    anchor_gap: true,
                    border_radius: 160,
                    size: "M",
                    margin: 4,
                    wings: None,
                    center: Some(s(&[LAUNCHER, WORKSPACES, APPS, APP_LIST, MINIMIZE])),
                },
            )?;
            write_key(paths, PANEL_ROOT, "entries", "[\"Panel\", \"Dock\"]")?;
        }
        PreviewKind::ClassicTaskbar => {
            write_bar(
                paths,
                PANEL_ID,
                &BarSpec {
                    anchor: "Bottom",
                    expand_to_edges: true,
                    anchor_gap: false,
                    border_radius: 0,
                    size: "S",
                    margin: 0,
                    wings: Some((s(&[APPS, LAUNCHER, WORKSPACES, APP_LIST, MINIMIZE]), tray_with_time)),
                    center: None,
                },
            )?;
            write_key(paths, PANEL_ROOT, "entries", "[\"Panel\"]")?;
        }
        PreviewKind::CenteredTaskbar => {
            write_bar(
                paths,
                PANEL_ID,
                &BarSpec {
                    anchor: "Bottom",
                    expand_to_edges: true,
                    anchor_gap: false,
                    border_radius: 0,
                    size: "S",
                    margin: 0,
                    wings: Some((s(&[WORKSPACES]), tray_with_time)),
                    center: Some(s(&[APPS, LAUNCHER, APP_LIST, MINIMIZE])),
                },
            )?;
            write_key(paths, PANEL_ROOT, "entries", "[\"Panel\"]")?;
        }
        PreviewKind::FloatingDock => {
            write_bar(
                paths,
                PANEL_ID,
                &BarSpec {
                    anchor: "Top",
                    expand_to_edges: true,
                    anchor_gap: false,
                    border_radius: 0,
                    size: "XS",
                    margin: 0,
                    wings: Some((s(&[WORKSPACES]), tray)),
                    center: Some(s(&[TIME])),
                },
            )?;
            write_bar(
                paths,
                DOCK_ID,
                &BarSpec {
                    anchor: "Bottom",
                    expand_to_edges: false,
                    anchor_gap: true,
                    border_radius: 160,
                    size: "M",
                    margin: 4,
                    wings: None,
                    center: Some(s(&[APPS, APP_LIST, MINIMIZE])),
                },
            )?;
            write_key(paths, PANEL_ROOT, "entries", "[\"Panel\", \"Dock\"]")?;
        }
        PreviewKind::SideDock => {
            write_bar(
                paths,
                PANEL_ID,
                &BarSpec {
                    anchor: "Top",
                    expand_to_edges: true,
                    anchor_gap: false,
                    border_radius: 0,
                    size: "XS",
                    margin: 0,
                    wings: Some((s(&[WORKSPACES]), tray)),
                    center: Some(s(&[TIME])),
                },
            )?;
            write_bar(
                paths,
                DOCK_ID,
                &BarSpec {
                    anchor: "Left",
                    expand_to_edges: true,
                    anchor_gap: false,
                    border_radius: 0,
                    size: "M",
                    margin: 0,
                    wings: Some((s(&[APP_LIST, MINIMIZE]), s(&[APPS]))),
                    center: None,
                },
            )?;
            write_key(paths, PANEL_ROOT, "entries", "[\"Panel\", \"Dock\"]")?;
        }
        PreviewKind::TopBarOnly => {
            write_bar(
                paths,
                PANEL_ID,
                &BarSpec {
                    anchor: "Top",
                    expand_to_edges: true,
                    anchor_gap: false,
                    border_radius: 0,
                    size: "XS",
                    margin: 0,
                    wings: Some((s(&[WORKSPACES, APPS]), tray)),
                    center: Some(s(&[TIME])),
                },
            )?;
            write_key(paths, PANEL_ROOT, "entries", "[\"Panel\"]")?;
        }
        PreviewKind::BottomPanel => {
            let mut right = vec![WORKSPACES.to_string()];
            right.extend(tray_with_time);
            write_bar(
                paths,
                PANEL_ID,
                &BarSpec {
                    anchor: "Bottom",
                    expand_to_edges: true,
                    anchor_gap: false,
                    border_radius: 0,
                    size: "S",
                    margin: 0,
                    wings: Some((s(&[APPS, APP_LIST, MINIMIZE]), right)),
                    center: None,
                },
            )?;
            write_key(paths, PANEL_ROOT, "entries", "[\"Panel\"]")?;
        }
    }

    Ok(layout)
}

/// Best-effort detection of which preset currently matches the desktop's panel/dock config.
pub fn current_id(paths: &Paths) -> Option<&'static str> {
    let read = |id: &str, key: &str| -> Option<String> {
        std::iter::once(paths.cosmic())
            .chain(paths.system_data.iter().map(|d| d.join("cosmic")))
            .find_map(|base| fs::read_to_string(base.join(id).join("v1").join(key)).ok())
            .map(|s| s.trim().to_string())
    };
    let entries: Vec<String> = read(PANEL_ROOT, "entries")
        .and_then(|s| ron::from_str(&s).ok())
        .unwrap_or_else(|| vec!["Panel".into(), "Dock".into()]);
    let has_dock = entries.iter().any(|e| e == "Dock");
    let panel_anchor = read(PANEL_ID, "anchor").unwrap_or_else(|| "Top".into());

    if !has_dock {
        if panel_anchor == "Top" {
            return Some("top-bar");
        }
        if panel_anchor == "Bottom" {
            let center = read(PANEL_ID, "plugins_center").unwrap_or_default();
            if center.contains(APP_LIST) {
                return Some("centered-taskbar");
            }
            let wings = read(PANEL_ID, "plugins_wings").unwrap_or_default();
            if wings.contains(LAUNCHER) {
                return Some("classic-taskbar");
            }
            return Some("bottom-panel");
        }
        return None;
    }

    let dock_anchor = read(DOCK_ID, "anchor").unwrap_or_else(|| "Bottom".into());
    if dock_anchor == "Left" {
        return Some("side-dock");
    }
    let dock_center = read(DOCK_ID, "plugins_center").unwrap_or_default();
    if dock_center.contains(LAUNCHER) {
        Some("pengyos")
    } else {
        Some("floating-dock")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_layout_applies_and_detects_back() {
        let dir = std::env::temp_dir().join(format!("pengyos-layouts-test-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let paths = Paths::under(&dir);
        for l in ALL {
            apply(&paths, l.id).unwrap();
            assert_eq!(current_id(&paths), Some(l.id), "layout {}", l.id);
        }
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn switching_layouts_preserves_pengyos_tray_applets() {
        let dir = std::env::temp_dir().join(format!("pengyos-layouts-tray-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let paths = Paths::under(&dir);
        apply(&paths, "classic-taskbar").unwrap();
        let wings = fs::read_to_string(paths.cosmic().join(PANEL_ID).join("v1/plugins_wings")).unwrap();
        assert!(wings.contains("io.catbee.pengyos.SecretsApplet"));
        assert!(wings.contains("io.catbee.pengyos.FansApplet"));
        let _ = fs::remove_dir_all(&dir);
    }
}
