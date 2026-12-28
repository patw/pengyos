//! `pengyos-proton` — GE-Proton runner manager, Steam `compatibilitytools.d`
//! installer, and isolated Windows prefix manager over `umu-launcher`.

#[cfg(feature = "cosmic")]
pub mod app;
pub mod pe_icon;
pub mod prefixes;
pub mod runners;

pub const APP_ID: &str = "io.catbee.pengyos.Proton";

#[cfg(test)]
mod tests {
    use super::prefixes::*;
    use super::runners::*;
    use std::collections::BTreeMap;

    #[test]
    fn parses_ge_proton_x86_64_and_legacy_releases() {
        let sample = r#"[
          {
            "tag_name": "GE-Proton11-20",
            "assets": [
              {"name": "GE-Proton11-20-aarch64.tar.gz", "browser_download_url": "https://example/arm.tar.gz", "size": 100},
              {"name": "GE-Proton11-20-x86_64.tar.gz", "browser_download_url": "https://example/x64.tar.gz", "size": 500},
              {"name": "GE-Proton11-20-x86_64.sha512sum", "browser_download_url": "https://example/x64.sha512sum", "size": 150}
            ]
          },
          {
            "tag_name": "GE-Proton9-27",
            "assets": [
              {"name": "GE-Proton9-27.tar.gz", "browser_download_url": "https://example/9.tar.gz", "size": 400},
              {"name": "GE-Proton9-27.sha512sum", "browser_download_url": "https://example/9.sha512sum", "size": 140}
            ]
          }
        ]"#;
        let rels = parse_ge_proton_releases(sample).unwrap();
        assert_eq!(rels.len(), 2);
        assert_eq!(rels[0].tag, "GE-Proton11-20");
        assert_eq!(rels[0].tarball_url, "https://example/x64.tar.gz");
        assert_eq!(rels[0].sha512_url.as_deref(), Some("https://example/x64.sha512sum"));
        assert_eq!(rels[1].tag, "GE-Proton9-27");
        assert_eq!(rels[1].tarball_url, "https://example/9.tar.gz");
    }

    #[test]
    fn creates_lists_builds_launch_and_exports_shortcut() {
        let dir = std::env::temp_dir().join(format!("pengyos-proton-test-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        std::fs::create_dir_all(runners_dir(&dir).join("GE-Proton11-20")).unwrap();

        let p = Prefix {
            id: "work-apps".into(),
            name: "Work Apps".into(),
            runner: "GE-Proton11-20".into(),
            game_id: "umu-0".into(),
            use_dgpu: true,
            use_gamemode: true,
            env: BTreeMap::new(),
            programs: vec![],
        };
        save_prefix(&dir, &p).unwrap();
        assert_eq!(list_prefixes(&dir).len(), 1);
        assert_eq!(find_prefix(&dir, "Work Apps").unwrap().id, "work-apps");

        let cmd = build_launch_command(
            &dir,
            &dir.join("umu-run"),
            &p,
            "C:\\app.exe",
            &["--flag".into()],
        )
        .unwrap();
        assert_eq!(cmd.get_program(), "gamemoderun");

        let shortcut = export_desktop_shortcut(&dir, &p, "My App", "/tmp/app.exe").unwrap();
        let text = std::fs::read_to_string(&shortcut).unwrap();
        assert!(text.contains("Exec=pengyos-proton run work-apps \"/tmp/app.exe\""));

        delete_prefix(&dir, "work-apps").unwrap();
        assert!(list_prefixes(&dir).is_empty());
        let _ = std::fs::remove_dir_all(&dir);
    }
}
