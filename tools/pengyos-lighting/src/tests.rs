use super::*;

#[test]
fn every_preset_is_a_named_scene_with_colours() {
    let mut ids = std::collections::HashSet::new();
    for p in PRESETS {
        assert!(ids.insert(p.id), "{} twice", p.id);
        assert!(
            p.scene.contains(&format!("name = \"{}\"", p.id)),
            "{}: the scene's name is its id, so the window can tell it is playing",
            p.id
        );
        assert!(
            !p.colors.is_empty() && p.colors.iter().all(|c| hex_rgb(c).is_some()),
            "{}: preview colours",
            p.id
        );
        assert!(!p.title.is_empty() && !p.blurb.is_empty());
    }
    assert!(PRESETS.len() >= 12);
    assert_eq!(preset("aurora").map(|p| p.title), Some("Aurora"));
}

#[test]
fn every_example_of_pengyos_rgb_is_offered() {
    let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("../pengyos-rgb/examples");
    for e in std::fs::read_dir(dir).unwrap() {
        let name = e.unwrap().file_name().into_string().unwrap();
        let id = name.trim_end_matches(".toml");
        assert!(
            preset(id).is_some(),
            "example {id} has no card in the window"
        );
    }
}

#[test]
fn brightness_scales_an_existing_key_or_adds_one() {
    let s = with_brightness(
        "name = \"x\"\nbrightness = 0.8\n\n[[layer]]\neffect = \"off\"\n",
        50,
    );
    assert!(s.contains("brightness = 0.4\n"), "{s}");
    assert_eq!(s.matches("brightness").count(), 1);
    let s = with_brightness(
        "# a comment\nname = \"x\"\n[[layer]]\neffect = \"off\"\n",
        30,
    );
    assert!(s.starts_with("brightness = 0.3\n"), "{s}");
    // a layer's keys are not the scene's
    let s = with_brightness(
        "[[layer]]\neffect = \"solid\"\ncolor = \"red\"\nbrightness = 1\n",
        100,
    );
    assert!(s.starts_with("brightness = 1\n"));
    for p in PRESETS {
        let s = with_brightness(p.scene, 40);
        assert_eq!(
            s.lines()
                .filter(|l| l.trim_start().starts_with("brightness"))
                .count(),
            1,
            "{}",
            p.id
        );
    }
}

#[test]
fn custom_scenes_name_their_colour_and_motion() {
    let s = custom_scene("#00ff99", Motion::Breathe);
    assert!(s.starts_with("name = \"teal breathe\""), "{s}");
    assert!(s.contains("effect = \"breathe\"") && s.contains("color = \"#00ff99\""));
    for (i, label) in MOTIONS.iter().enumerate() {
        let m = Motion::from_index(i);
        assert_eq!(m.index(), i);
        assert!(custom_scene("#ff0000", m).contains(&format!("red {}", label.to_lowercase())));
    }
    assert!(off_scene().contains("effect = \"off\""));
}

#[test]
fn answers_and_errors() {
    assert_eq!(answer("{\"ok\": true, \"x\": 1}\n").unwrap()["x"], 1);
    let e = answer("{\"ok\": false, \"error\": \"no zone matches \\\"x\\\"\"}").unwrap_err();
    assert!(e.starts_with("No zone matches"), "{e}");
    let e = answer("{\"ok\": false, \"error\": \"is openrgb.service running?: connecting to OpenRGB at 127.0.0.1:6742: refused\"}").unwrap_err();
    assert!(e.contains("OpenRGB did not start"), "{e}");
    assert!(answer("").unwrap_err().contains("stopped"));
    assert!(answer("garbage").is_err());
}

#[test]
fn reads_status_and_devices_as_the_daemon_writes_them() {
    let st = parse_status(&serde_json::json!({
        "ok": true, "playing": "aurora", "animating": true, "lit": ["K100", "GPU"], "kept_for_boot": null
    }));
    assert_eq!(st.playing.as_deref(), Some("aurora"));
    assert!(st.animating && st.kept.is_none());
    assert_eq!(st.lit, vec!["K100", "GPU"]);

    let devs = parse_devices(&serde_json::json!({"ok": true, "devices": [{
        "name": "ASUS PRIME Z790-P WIFI", "type": "motherboard", "leds": 12, "drive": "per-led",
        "zones": [
            {"name": "Aura Mainboard", "leds": 2, "resizable": false, "leds_max": 2, "matrix": null},
            {"name": "Addressable RGB Header 1", "leds": 10, "resizable": true, "leds_max": 500, "matrix": null}
        ]
    }]}));
    assert_eq!(devs.len(), 1);
    assert_eq!(kind_label(&devs[0].kind), "Motherboard");
    assert!(devs[0].zones[1].resizable && devs[0].zones[1].max == 500);
    assert_eq!(
        zone_target(&devs[0].name, &devs[0].zones[1].name),
        "ASUS PRIME Z790-P WIFI/Addressable RGB Header 1"
    );
}

#[test]
fn led_counts_are_checked() {
    assert_eq!(led_count_problem("10", 500), None);
    assert!(led_count_problem("ten", 500).is_some());
    assert!(led_count_problem("501", 500).unwrap().contains("500"));
    assert_eq!(leds(1), "1 LED");
    assert_eq!(leds(0), "0 LEDs");
    assert_eq!(capitalised("pink breathe"), "Pink breathe");
    assert_eq!(capitalised(""), "");
}

#[test]
fn requests_match_the_cli() {
    assert_eq!(
        play_request("x", true),
        serde_json::json!({"cmd": "play", "scene": "x", "keep": true})
    );
    assert_eq!(resize_request("a/b", 3)["cmd"], "resize");
}

#[test]
fn spots_openrgb_autostart_entries() {
    let flatpak = "[Desktop Entry]\nType=Application\nName=OpenRGB\nExec=flatpak run org.openrgb.OpenRGB --startminimized --server\n";
    assert!(autostart_starts_openrgb(flatpak));
    assert!(autostart_starts_openrgb(
        "[Desktop Entry]\nExec=/usr/bin/openrgb --startminimized\n"
    ));
    assert!(!autostart_starts_openrgb(&format!(
        "{flatpak}Hidden=true\n"
    )));
    assert!(!autostart_starts_openrgb(&format!(
        "{flatpak}X-GNOME-Autostart-enabled=false\n"
    )));
    assert!(!autostart_starts_openrgb(
        "[Desktop Entry]\nName=OpenRGB notes\nExec=cosmic-edit\n"
    ));
}

#[test]
fn disabling_autostart_renames_the_entry() {
    let dir = std::env::temp_dir().join(format!("lighting-test-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let f = dir.join("OpenRGB.desktop");
    std::fs::write(&f, "[Desktop Entry]\nExec=openrgb\n").unwrap();
    disable_autostart(std::slice::from_ref(&f)).unwrap();
    assert!(!f.exists() && dir.join("OpenRGB.desktop.off").exists());
    std::fs::remove_dir_all(&dir).unwrap();
    assert!(!Rival::default().any());
}
