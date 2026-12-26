"""PengyOS custom icons and clean generic display names for the core COSMIC apps."""

from __future__ import annotations

import pathlib
import xml.etree.ElementTree as ET

ROOT = pathlib.Path(__file__).resolve().parents[2]
ICONS = ROOT / "buildroot-external" / "board" / "desktop" / "rootfs-overlay" / "usr" / "share" / "icons"
POST_BUILD = ROOT / "buildroot-external" / "board" / "desktop" / "post-build.sh"

CUSTOM_COSMIC_ICONS = (
    "com.system76.CosmicAppLibrary",
    "com.system76.CosmicLauncher",
    "com.system76.CosmicWorkspaces",
    "com.system76.CosmicFiles",
    "com.system76.CosmicPlayer",
    "com.system76.CosmicSettings",
    "com.system76.CosmicStore",
    "com.system76.CosmicTerm",
    "com.system76.CosmicEdit",
    "com.system76.CosmicViewer",
)

RENAMED_DESKTOP_ENTRIES = {
    "com.system76.CosmicFiles.desktop": "Files",
    "com.system76.CosmicPlayer.desktop": "Media Player",
    "com.system76.CosmicSettings.desktop": "PengyOS Settings",
    "com.system76.CosmicStore.desktop": "App Store",
    "com.system76.CosmicTerm.desktop": "Terminal",
    "com.system76.CosmicEdit.desktop": "Text Editor",
    "com.system76.CosmicViewer.desktop": "Image Viewer",
}


def test_modern_and_retro98_cosmic_svgs_exist_and_parse():
    for icon in CUSTOM_COSMIC_ICONS:
        for rel in (f"hicolor/scalable/apps/{icon}.svg", f"SE98/apps/48/{icon}.svg"):
            p = ICONS / rel
            assert p.is_file(), f"missing {rel}"
            root = ET.fromstring(p.read_text(encoding="utf-8"))
            assert root.tag.endswith("svg"), f"{rel} root is not <svg>"
            assert root.attrib.get("viewBox") == "0 0 128 128", f"{rel} viewBox mismatch"
    # SE98 overlay must NOT ship index.theme (pengyos-themes copies it only onto installed SE98)
    assert not (ICONS / "SE98" / "index.theme").exists()


def test_post_build_wires_all_custom_icons_and_display_names():
    post = POST_BUILD.read_text(encoding="utf-8")
    for icon in CUSTOM_COSMIC_ICONS:
        assert f'"{icon}' in post, f"post-build.sh missing icon override for {icon}"
    for desktop, label in RENAMED_DESKTOP_ENTRIES.items():
        assert f'"{desktop}": "{label}"' in post, f"post-build.sh missing rename {desktop} -> {label}"
