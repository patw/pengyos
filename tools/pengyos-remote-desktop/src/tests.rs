use super::*;

const ON: &str = r#"{
  "enabled": true, "state": "running", "user": "pat", "port": 3389, "host": "behoweather",
  "addresses": ["10.0.23.4", "fd00::4"], "password_set": true,
  "fingerprint": "AB:CD", "consent_saved": true, "log": ["rdp: listening on 0.0.0.0:3389"]
}"#;

#[test]
fn parses_status() {
    let s = Status::parse(ON).unwrap();
    assert!(s.enabled && s.running() && s.password_set && s.consent_saved);
    assert_eq!(s.user, "pat");
    assert_eq!(s.fingerprint.as_deref(), Some("AB:CD"));
    assert_eq!(s.log.len(), 1);
}

#[test]
fn missing_fields_are_defaults_not_errors() {
    let s = Status::parse(r#"{"enabled": false, "fingerprint": null}"#).unwrap();
    assert!(!s.enabled && !s.running());
    assert_eq!(s.port, 3389);
    assert_eq!(s.fingerprint, None);
    assert!(Status::parse("not json").is_err());
}

#[test]
fn connect_to_lists_the_name_first_and_brackets_ipv6() {
    let s = Status::parse(ON).unwrap();
    assert_eq!(s.connect_to(), vec!["behoweather", "10.0.23.4", "[fd00::4]"]);
    let s = Status { port: 3390, ..s };
    assert_eq!(s.connect_to(), vec!["behoweather:3390", "10.0.23.4:3390", "[fd00::4]:3390"]);
}

#[test]
fn headlines() {
    let s = Status::parse(ON).unwrap();
    assert_eq!(s.headline(), "Remote desktop is on");
    assert_eq!(Status { state: "stopped".into(), ..s.clone() }.headline(),
               "Remote desktop is on, and starts when you log in");
    assert_eq!(Status { state: "failed".into(), ..s.clone() }.headline(),
               "Remote desktop is on, but its server stopped");
    assert_eq!(Status { enabled: false, ..s }.headline(), "Remote desktop is off");
}

#[test]
fn password_rules_match_the_cli() {
    assert!(password_problem("short", "short").unwrap().contains("at least 8"));
    assert!(password_problem("longenough", "longenougH").unwrap().contains("different"));
    assert!(password_problem("line\nbreak!", "line\nbreak!").unwrap().contains("line break"));
    assert!(password_problem(&"x".repeat(129), &"x".repeat(129)).unwrap().contains("at most"));
    assert_eq!(password_problem("correct horse", "correct horse"), None);
}

#[test]
fn the_password_never_goes_on_the_command_line() {
    let argv = password_argv();
    assert_eq!(argv, vec![REMOTE, "password", "--stdin"]);
    for a in [on_argv(), off_argv(), forget_argv(), status_argv()] {
        assert_eq!(a[0], REMOTE);
    }
}

#[test]
fn failures_read_as_sentences() {
    assert_eq!(failure("pengyos-remote: set an RDP password first: pengyos-remote password\n"),
               "Set an RDP password first: pengyos-remote password");
    assert_eq!(failure(""), "Pengyos-remote failed");
}

#[test]
fn run_reports_the_tools_own_words() {
    let sh = |script: &str| vec!["/bin/sh".to_string(), "-c".into(), script.into()];
    assert_eq!(run(&sh("cat"), Some("hi")).unwrap(), "hi");
    assert_eq!(run(&sh("echo 'pengyos-remote: nope' >&2; exit 2"), None).unwrap_err(), "Nope");
}


#[test]
fn the_fingerprint_is_two_lines_of_16_bytes() {
    let fp = (0..32).map(|i| format!("{i:02X}")).collect::<Vec<_>>().join(":");
    let s = Status::parse(&format!(r#"{{"enabled": true, "fingerprint": "{fp}"}}"#)).unwrap();
    let lines = s.fingerprint_lines().unwrap();
    let lines: Vec<&str> = lines.lines().collect();
    assert_eq!(lines.len(), 2);
    assert_eq!(lines[0], "00:01:02:03:04:05:06:07:08:09:0A:0B:0C:0D:0E:0F");
    assert_eq!(lines[1].len(), 47);
    assert_eq!(lines.join(":"), fp, "nothing lost or reordered");
    assert_eq!(Status::parse(r#"{"enabled": false}"#).unwrap().fingerprint_lines(), None);
}

#[test]
fn parses_rdp_and_vnc_targets() {
    use crate::connections::{parse_target, Protocol};
    assert_eq!(
        parse_target("behopc.local", Protocol::Rdp).unwrap(),
        (Protocol::Rdp, "behopc.local".into(), 3389, None)
    );
    assert_eq!(
        parse_target("rdp://pat@10.0.0.5:3390", Protocol::Vnc).unwrap(),
        (Protocol::Rdp, "10.0.0.5".into(), 3390, Some("pat".into()))
    );
    assert_eq!(
        parse_target("vnc://macmini.local:5901", Protocol::Rdp).unwrap(),
        (Protocol::Vnc, "macmini.local".into(), 5901, None)
    );
    assert_eq!(
        parse_target("[fd00::1]:5902", Protocol::Vnc).unwrap(),
        (Protocol::Vnc, "fd00::1".into(), 5902, None)
    );
    assert!(parse_target("", Protocol::Rdp).is_err());
    assert!(parse_target("host:notaport", Protocol::Rdp).is_err());
}

#[test]
fn saves_loads_upserts_and_removes_connections() {
    use crate::connections::*;
    let dir = std::env::temp_dir().join(format!("pengyos-rdp-test-{}", std::process::id()));
    let path = dir.join("connections.json");
    let _ = std::fs::remove_dir_all(&dir);

    let mut list = load_connections(&path).unwrap();
    assert!(list.is_empty());

    let mut c1 = Connection::new("Beho PC", Protocol::Rdp, "behopc.local");
    c1.username = "beholder".into();
    c1.secret_key = Some("BehoPC RDP".into());
    upsert_connection(&mut list, c1);

    let mut c2 = Connection::new("Mac Mini", Protocol::Vnc, "10.0.0.22");
    c2.port = 5901;
    upsert_connection(&mut list, c2);

    save_connections(&path, &list).unwrap();
    let loaded = load_connections(&path).unwrap();
    assert_eq!(loaded.len(), 2);
    assert_eq!(find_connection(&loaded, "beho-pc").unwrap().endpoint(), "behopc.local");
    assert_eq!(find_connection(&loaded, "Mac Mini").unwrap().endpoint(), "10.0.0.22:5901");

    let mut list2 = loaded;
    assert!(remove_connection(&mut list2, "Mac Mini"));
    assert_eq!(list2.len(), 1);
    let _ = std::fs::remove_dir_all(&dir);
}

#[test]
fn parses_avahi_browse_rdp_and_vnc() {
    use crate::connections::{parse_avahi_browse, Protocol};
    let sample = "\
+;eth0;IPv4;behopc;_rdp._tcp;local
=;eth0;IPv4;behopc\\032Desktop;_rdp._tcp;local;behopc.local;192.168.1.50;3389;
=;eth0;IPv4;behopc\\032Desktop;_rdp._tcp;local;behopc.local;192.168.1.50;3389;
=;eth0;IPv4;Lab\\032VNC;_rfb._tcp;local;lab.local;192.168.1.60;5900;
";
    let found = parse_avahi_browse(sample);
    assert_eq!(found.len(), 2);
    assert_eq!(found[0].name, "behopc Desktop");
    assert_eq!(found[0].protocol, Protocol::Rdp);
    assert_eq!(found[0].host, "behopc.local");
    assert_eq!(found[1].protocol, Protocol::Vnc);
    assert_eq!(found[1].port, 5900);
}

#[test]
fn maps_letterboxed_viewport_coords_and_keys() {
    use crate::connections::{map_fit_coords, named_key_to_keysym, named_key_to_scancode};
    // 16:9 image inside a 1000x1000 square viewport -> letterboxed top/bottom (y in 218.75..781.25)
    assert_eq!(map_fit_coords(500.0, 500.0, 1000.0, 1000.0, 1600, 900), Some((800, 450)));
    assert_eq!(map_fit_coords(500.0, 10.0, 1000.0, 1000.0, 1600, 900), None);
    assert_eq!(named_key_to_keysym("Enter"), Some(0xff0d));
    assert_eq!(named_key_to_scancode("Delete"), Some((0x53, true)));
}
