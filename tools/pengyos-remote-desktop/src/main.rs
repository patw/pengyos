//! `pengyos-remote-desktop` — the unified "Remote Desktop" app & CLI.
//!
//! * `pengyos-remote-desktop` — launches the COSMIC window (Connect + Share This Desktop)
//! * `pengyos-remote-desktop --status` — prints incoming RDP server status as text
//! * `pengyos-remote-desktop list [--json]` — lists saved outgoing RDP/VNC connections
//! * `pengyos-remote-desktop add --name NAME --host HOST [--protocol rdp|vnc] [--port N] [--user U] [--secret KEY]`
//! * `pengyos-remote-desktop remove <name-or-id>`
//! * `pengyos-remote-desktop connect <name-or-uri>` — opens the window directly to that host

use std::process::ExitCode;

use pengyos_remote_desktop::connections::{
    default_store_path, load_connections, parse_target, remove_connection, save_connections,
    upsert_connection, Connection, Protocol,
};
use pengyos_remote_desktop::status;

const USAGE: &str = "\
pengyos-remote-desktop — connect to remote desktops (RDP/VNC) or share this desktop

  pengyos-remote-desktop                    open the Remote Desktop window (COSMIC)
  pengyos-remote-desktop connect <TARGET>   connect to a saved name/id or rdp:// / vnc:// URI
  pengyos-remote-desktop list [--json]      list saved RDP/VNC connections
  pengyos-remote-desktop add --name NAME --host HOST [--protocol rdp|vnc] [--port N] [--user U] [--secret KEY]
  pengyos-remote-desktop remove <NAME|ID>   delete a saved connection
  pengyos-remote-desktop --status           print incoming RDP server status
";

fn print_status() -> ExitCode {
    match status() {
        Ok(s) => {
            println!("{}", s.headline());
            for addr in s.connect_to() {
                println!("  connect: {addr}");
            }
            if !s.user.is_empty() {
                println!("  user:    {}", s.user);
            }
            println!(
                "  password: {}",
                if s.password_set { "set" } else { "not set" }
            );
            ExitCode::SUCCESS
        }
        Err(err) => {
            eprintln!("pengyos-remote-desktop: {err}");
            ExitCode::FAILURE
        }
    }
}

fn cmd_list(json: bool) -> ExitCode {
    let path = default_store_path();
    let list = match load_connections(&path) {
        Ok(v) => v,
        Err(e) => {
            eprintln!("pengyos-remote-desktop: {e}");
            return ExitCode::FAILURE;
        }
    };
    if json {
        println!("{}", serde_json::to_string_pretty(&list).unwrap_or_else(|_| "[]".into()));
    } else if list.is_empty() {
        println!("No saved connections.");
    } else {
        for c in &list {
            let user = if c.username.is_empty() {
                String::new()
            } else {
                format!(" ({})", c.username)
            };
            println!(
                "{:<20} {:<4} {}{}",
                c.id,
                c.protocol.label(),
                c.endpoint(),
                user
            );
        }
    }
    ExitCode::SUCCESS
}

fn cmd_add(args: &[String]) -> ExitCode {
    let mut name = String::new();
    let mut host = String::new();
    let mut proto = Protocol::Rdp;
    let mut port: Option<u16> = None;
    let mut user = String::new();
    let mut domain = String::new();
    let mut secret: Option<String> = None;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--name" if i + 1 < args.len() => {
                name = args[i + 1].clone();
                i += 2;
            }
            "--host" if i + 1 < args.len() => {
                host = args[i + 1].clone();
                i += 2;
            }
            "--protocol" if i + 1 < args.len() => {
                match Protocol::parse(&args[i + 1]) {
                    Ok(p) => proto = p,
                    Err(e) => {
                        eprintln!("pengyos-remote-desktop: {e}");
                        return ExitCode::from(2);
                    }
                }
                i += 2;
            }
            "--port" if i + 1 < args.len() => {
                match args[i + 1].parse::<u16>() {
                    Ok(p) if p > 0 => port = Some(p),
                    _ => {
                        eprintln!("pengyos-remote-desktop: invalid port {:?}", args[i + 1]);
                        return ExitCode::from(2);
                    }
                }
                i += 2;
            }
            "--user" if i + 1 < args.len() => {
                user = args[i + 1].clone();
                i += 2;
            }
            "--domain" if i + 1 < args.len() => {
                domain = args[i + 1].clone();
                i += 2;
            }
            "--secret" if i + 1 < args.len() => {
                secret = Some(args[i + 1].clone());
                i += 2;
            }
            other => {
                eprintln!("pengyos-remote-desktop: unknown option {other}");
                return ExitCode::from(2);
            }
        }
    }

    let (parsed_proto, parsed_host, parsed_port, parsed_user) = match parse_target(&host, proto) {
        Ok(t) => t,
        Err(e) => {
            eprintln!("pengyos-remote-desktop: {e}");
            return ExitCode::from(2);
        }
    };

    let display_name = if name.trim().is_empty() {
        parsed_host.clone()
    } else {
        name.trim().to_string()
    };
    let mut conn = Connection::new(display_name, parsed_proto, parsed_host);
    conn.port = port.unwrap_or(parsed_port);
    conn.username = if !user.is_empty() {
        user
    } else {
        parsed_user.unwrap_or_default()
    };
    conn.domain = domain;
    conn.secret_key = secret;

    let path = default_store_path();
    let mut list = load_connections(&path).unwrap_or_default();
    upsert_connection(&mut list, conn.clone());
    if let Err(e) = save_connections(&path, &list) {
        eprintln!("pengyos-remote-desktop: {e}");
        return ExitCode::FAILURE;
    }
    println!("Saved {} ({} {})", conn.id, conn.protocol.label(), conn.endpoint());
    ExitCode::SUCCESS
}

fn cmd_remove(query: &str) -> ExitCode {
    let path = default_store_path();
    let mut list = match load_connections(&path) {
        Ok(v) => v,
        Err(e) => {
            eprintln!("pengyos-remote-desktop: {e}");
            return ExitCode::FAILURE;
        }
    };
    if !remove_connection(&mut list, query) {
        eprintln!("pengyos-remote-desktop: no saved connection matching {query:?}");
        return ExitCode::FAILURE;
    }
    if let Err(e) = save_connections(&path, &list) {
        eprintln!("pengyos-remote-desktop: {e}");
        return ExitCode::FAILURE;
    }
    println!("Removed {query}");
    ExitCode::SUCCESS
}

fn launch_gui(initial_target: Option<String>) -> ExitCode {
    #[cfg(feature = "cosmic")]
    {
        let settings = cosmic::app::Settings::default().size(cosmic::iced::Size::new(980.0, 680.0));
        let flags = pengyos_remote_desktop::app::Flags { initial_target };
        match cosmic::app::run::<pengyos_remote_desktop::app::App>(settings, flags) {
            Ok(()) => ExitCode::SUCCESS,
            Err(e) => {
                eprintln!("pengyos-remote-desktop: {e}");
                ExitCode::FAILURE
            }
        }
    }
    #[cfg(not(feature = "cosmic"))]
    {
        let _ = initial_target;
        print_status()
    }
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    match args.first().map(String::as_str) {
        None => launch_gui(None),
        Some("-h" | "--help") => {
            print!("{USAGE}");
            ExitCode::SUCCESS
        }
        Some("--status") => print_status(),
        Some("list") => cmd_list(args.iter().any(|a| a == "--json")),
        Some("add") => cmd_add(&args[1..]),
        Some("remove" | "rm") => match args.get(1) {
            Some(q) => cmd_remove(q),
            None => {
                eprintln!("usage: pengyos-remote-desktop remove <name-or-id>");
                ExitCode::from(2)
            }
        },
        Some("connect") => match args.get(1) {
            Some(target) => launch_gui(Some(target.clone())),
            None => {
                eprintln!("usage: pengyos-remote-desktop connect <name-or-uri>");
                ExitCode::from(2)
            }
        },
        Some(other) => {
            eprintln!("pengyos-remote-desktop: unknown option {other}");
            eprint!("{USAGE}");
            ExitCode::from(2)
        }
    }
}
