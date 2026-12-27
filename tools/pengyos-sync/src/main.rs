//! `pengyos-sync` — PengyOS Sync CLI & libcosmic GUI.

use std::path::PathBuf;
use std::process::ExitCode;

use pengyos_sync::api::{
    service_disable, service_enable, CurlTransport, SyncClient,
};
use pengyos_sync::profiles::{
    default_home, find_profile, prepare_profile_dir, profile_path, share_folder_id, PROFILES,
};

const USAGE: &str = "\
pengyos-sync — first-class OS file & profile sync over Syncthing

  pengyos-sync                                  open the Sync window (COSMIC)
  pengyos-sync status [--json]                  show daemon, devices, folders, pending
  pengyos-sync id                               print this machine's Syncthing Device ID
  pengyos-sync enable | disable                 start/stop the pengyos-sync user service
  pengyos-sync devices [--json]                 list paired devices
  pengyos-sync pair <DEVICE_ID> [--name NAME]   pair a device & share enabled Profiles
  pengyos-sync unpair <DEVICE_ID|NAME>          remove a paired device
  pengyos-sync profiles [--json]                list Macro Profiles and status
  pengyos-sync profile enable <ID> [--path DIR] enable a Macro Profile (documents, pictures, browser, themes, skills)
  pengyos-sync profile disable <ID>             disable a Macro Profile (keeps local files)
  pengyos-sync folders [--json]                 list all synced folders
  pengyos-sync pending [--json]                 list pending devices & offered folders
  pengyos-sync publish <PATH> [--name LABEL] [--id ID]
                                                publish any folder (e.g. ~/Personal) to paired devices
  pengyos-sync subscribe <FOLDER_ID> <PATH> [--name LABEL]
                                                subscribe to a folder offered by a paired device
  pengyos-sync unsubscribe <FOLDER_ID>          stop syncing a folder (keeps local files)
";

fn connect() -> Result<SyncClient<CurlTransport>, String> {
    let t = CurlTransport::discover(&default_home())?;
    Ok(SyncClient::new(t))
}

fn cmd_status(json: bool) -> ExitCode {
    let client = match connect() {
        Ok(c) => c,
        Err(e) => {
            eprintln!("pengyos-sync: {e}");
            return ExitCode::FAILURE;
        }
    };
    let snap = match client.snapshot() {
        Ok(s) => s,
        Err(e) => {
            eprintln!("pengyos-sync: {e}");
            return ExitCode::FAILURE;
        }
    };
    if json {
        println!("{}", serde_json::to_string_pretty(&snap).unwrap_or_default());
        return ExitCode::SUCCESS;
    }
    println!("Syncthing {} — running", snap.version);
    println!("  Device ID: {}", snap.my_id);
    println!(
        "  Devices:   {} paired ({} connected), {} pending",
        snap.devices.len(),
        snap.devices.iter().filter(|d| d.connected).count(),
        snap.pending_devices.len()
    );
    println!(
        "  Folders:   {} active, {} pending offers",
        snap.folders.len(),
        snap.pending_folders.len()
    );
    for f in &snap.folders {
        let kind = if f.is_profile { "profile" } else { "shared" };
        println!("    [{kind:<7}] {:<24} {} ({}, {} files)", f.id, f.path, f.state, f.global_files);
    }
    ExitCode::SUCCESS
}

fn cmd_id() -> ExitCode {
    match connect().and_then(|c| c.snapshot()) {
        Ok(s) => {
            println!("{}", s.my_id);
            ExitCode::SUCCESS
        }
        Err(e) => {
            eprintln!("pengyos-sync: {e}");
            ExitCode::FAILURE
        }
    }
}

fn cmd_devices(json: bool) -> ExitCode {
    let snap = match connect().and_then(|c| c.snapshot()) {
        Ok(s) => s,
        Err(e) => {
            eprintln!("pengyos-sync: {e}");
            return ExitCode::FAILURE;
        }
    };
    if json {
        println!("{}", serde_json::to_string_pretty(&snap.devices).unwrap_or_default());
    } else if snap.devices.is_empty() {
        println!("No paired devices.");
    } else {
        for d in &snap.devices {
            let st = if d.connected { "connected" } else { "offline" };
            println!("{:<20} {:<10} {}", d.name, st, d.id);
        }
    }
    ExitCode::SUCCESS
}

fn cmd_pair(args: &[String]) -> ExitCode {
    let Some(id) = args.first() else {
        eprintln!("usage: pengyos-sync pair <DEVICE_ID> [--name NAME]");
        return ExitCode::from(2);
    };
    let mut name: Option<String> = None;
    let mut i = 1;
    while i < args.len() {
        if args[i] == "--name" && i + 1 < args.len() {
            name = Some(args[i + 1].clone());
            i += 2;
        } else {
            eprintln!("pengyos-sync: unknown option {}", args[i]);
            return ExitCode::from(2);
        }
    }
    match connect().and_then(|c| c.pair_device(id, name.as_deref())) {
        Ok(()) => {
            println!("Paired {id}");
            ExitCode::SUCCESS
        }
        Err(e) => {
            eprintln!("pengyos-sync: {e}");
            ExitCode::FAILURE
        }
    }
}

fn cmd_unpair(query: &str) -> ExitCode {
    let client = match connect() {
        Ok(c) => c,
        Err(e) => {
            eprintln!("pengyos-sync: {e}");
            return ExitCode::FAILURE;
        }
    };
    let snap = match client.snapshot() {
        Ok(s) => s,
        Err(e) => {
            eprintln!("pengyos-sync: {e}");
            return ExitCode::FAILURE;
        }
    };
    let target = snap
        .devices
        .iter()
        .find(|d| d.id == query || d.name.eq_ignore_ascii_case(query))
        .map(|d| d.id.clone())
        .unwrap_or_else(|| query.to_string());
    match client.unpair_device(&target) {
        Ok(()) => {
            println!("Unpaired {target}");
            ExitCode::SUCCESS
        }
        Err(e) => {
            eprintln!("pengyos-sync: {e}");
            ExitCode::FAILURE
        }
    }
}

fn cmd_profiles(json: bool) -> ExitCode {
    let snap = connect().and_then(|c| c.snapshot()).ok();
    let home = default_home();
    let rows: Vec<serde_json::Value> = PROFILES
        .iter()
        .map(|p| {
            let active = snap
                .as_ref()
                .and_then(|s| s.folders.iter().find(|f| f.id == p.folder_id));
            serde_json::json!({
                "id": p.id,
                "folder_id": p.folder_id,
                "name": p.name,
                "summary": p.summary,
                "path": active.map(|f| f.path.clone()).unwrap_or_else(|| profile_path(&home, p).to_string_lossy().into_owned()),
                "enabled": active.is_some(),
                "state": active.map(|f| f.state.as_str()).unwrap_or("disabled"),
            })
        })
        .collect();
    if json {
        println!("{}", serde_json::to_string_pretty(&rows).unwrap_or_default());
    } else {
        for r in &rows {
            let st = if r["enabled"].as_bool().unwrap_or(false) {
                r["state"].as_str().unwrap_or("active")
            } else {
                "off"
            };
            println!(
                "{:<12} {:<10} {:<18} {}",
                r["id"].as_str().unwrap_or(""),
                st,
                r["name"].as_str().unwrap_or(""),
                r["path"].as_str().unwrap_or("")
            );
        }
    }
    ExitCode::SUCCESS
}

fn cmd_profile(args: &[String]) -> ExitCode {
    match args.first().map(String::as_str) {
        Some("enable") => {
            let Some(id) = args.get(1) else {
                eprintln!("usage: pengyos-sync profile enable <ID> [--path DIR]");
                return ExitCode::from(2);
            };
            let Some(prof) = find_profile(id) else {
                eprintln!("pengyos-sync: unknown profile {id:?} (try: documents, pictures, browser, themes, skills)");
                return ExitCode::from(2);
            };
            let mut custom_path: Option<PathBuf> = None;
            let mut i = 2;
            while i < args.len() {
                if args[i] == "--path" && i + 1 < args.len() {
                    custom_path = Some(PathBuf::from(&args[i + 1]));
                    i += 2;
                } else {
                    eprintln!("pengyos-sync: unknown option {}", args[i]);
                    return ExitCode::from(2);
                }
            }
            let dir = custom_path.unwrap_or_else(|| profile_path(&default_home(), prof));
            if let Err(e) = prepare_profile_dir(&dir, prof.stignore) {
                eprintln!("pengyos-sync: {e}");
                return ExitCode::FAILURE;
            }
            let client = match connect() {
                Ok(c) => c,
                Err(e) => {
                    eprintln!("pengyos-sync: {e}");
                    return ExitCode::FAILURE;
                }
            };
            let snap = match client.snapshot() {
                Ok(s) => s,
                Err(e) => {
                    eprintln!("pengyos-sync: {e}");
                    return ExitCode::FAILURE;
                }
            };
            let peers: Vec<String> = snap.devices.iter().map(|d| d.id.clone()).collect();
            match client.upsert_folder(prof.folder_id, prof.name, &dir, &peers) {
                Ok(()) => {
                    println!("Enabled profile {} ({}) -> {}", prof.name, prof.folder_id, dir.display());
                    ExitCode::SUCCESS
                }
                Err(e) => {
                    eprintln!("pengyos-sync: {e}");
                    ExitCode::FAILURE
                }
            }
        }
        Some("disable") => {
            let Some(id) = args.get(1) else {
                eprintln!("usage: pengyos-sync profile disable <ID>");
                return ExitCode::from(2);
            };
            let Some(prof) = find_profile(id) else {
                eprintln!("pengyos-sync: unknown profile {id:?}");
                return ExitCode::from(2);
            };
            match connect().and_then(|c| c.remove_folder(prof.folder_id)) {
                Ok(()) => {
                    println!("Disabled profile {} (local files kept)", prof.name);
                    ExitCode::SUCCESS
                }
                Err(e) => {
                    eprintln!("pengyos-sync: {e}");
                    ExitCode::FAILURE
                }
            }
        }
        _ => {
            eprintln!("usage: pengyos-sync profile enable|disable <ID>");
            ExitCode::from(2)
        }
    }
}

fn cmd_publish(args: &[String]) -> ExitCode {
    let Some(raw_path) = args.first() else {
        eprintln!("usage: pengyos-sync publish <PATH> [--name LABEL] [--id ID]");
        return ExitCode::from(2);
    };
    let path = expand_tilde(raw_path);
    let mut label: Option<String> = None;
    let mut id: Option<String> = None;
    let mut i = 1;
    while i < args.len() {
        match args[i].as_str() {
            "--name" if i + 1 < args.len() => {
                label = Some(args[i + 1].clone());
                i += 2;
            }
            "--id" if i + 1 < args.len() => {
                id = Some(args[i + 1].clone());
                i += 2;
            }
            other => {
                eprintln!("pengyos-sync: unknown option {other}");
                return ExitCode::from(2);
            }
        }
    }
    let label = label.unwrap_or_else(|| {
        path.file_name()
            .and_then(|n| n.to_str())
            .unwrap_or("Shared Folder")
            .to_string()
    });
    let folder_id = id.unwrap_or_else(|| share_folder_id(&label));
    if let Err(e) = std::fs::create_dir_all(&path) {
        eprintln!("pengyos-sync: could not create {}: {e}", path.display());
        return ExitCode::FAILURE;
    }
    let client = match connect() {
        Ok(c) => c,
        Err(e) => {
            eprintln!("pengyos-sync: {e}");
            return ExitCode::FAILURE;
        }
    };
    let snap = match client.snapshot() {
        Ok(s) => s,
        Err(e) => {
            eprintln!("pengyos-sync: {e}");
            return ExitCode::FAILURE;
        }
    };
    let peers: Vec<String> = snap.devices.iter().map(|d| d.id.clone()).collect();
    match client.upsert_folder(&folder_id, &label, &path, &peers) {
        Ok(()) => {
            println!("Published {label} ({folder_id}) at {}", path.display());
            ExitCode::SUCCESS
        }
        Err(e) => {
            eprintln!("pengyos-sync: {e}");
            ExitCode::FAILURE
        }
    }
}

fn cmd_subscribe(args: &[String]) -> ExitCode {
    if args.len() < 2 {
        eprintln!("usage: pengyos-sync subscribe <FOLDER_ID> <PATH> [--name LABEL]");
        return ExitCode::from(2);
    }
    let folder_id = &args[0];
    let path = expand_tilde(&args[1]);
    let mut label: Option<String> = None;
    let mut i = 2;
    while i < args.len() {
        if args[i] == "--name" && i + 1 < args.len() {
            label = Some(args[i + 1].clone());
            i += 2;
        } else {
            eprintln!("pengyos-sync: unknown option {}", args[i]);
            return ExitCode::from(2);
        }
    }
    if let Err(e) = std::fs::create_dir_all(&path) {
        eprintln!("pengyos-sync: could not create {}: {e}", path.display());
        return ExitCode::FAILURE;
    }
    let client = match connect() {
        Ok(c) => c,
        Err(e) => {
            eprintln!("pengyos-sync: {e}");
            return ExitCode::FAILURE;
        }
    };
    let snap = match client.snapshot() {
        Ok(s) => s,
        Err(e) => {
            eprintln!("pengyos-sync: {e}");
            return ExitCode::FAILURE;
        }
    };
    let pending = snap.pending_folders.iter().find(|f| &f.id == folder_id);
    let label = label
        .or_else(|| pending.map(|p| p.label.clone()))
        .unwrap_or_else(|| folder_id.clone());
    let peers: Vec<String> = if let Some(p) = pending {
        p.offered_by.clone()
    } else {
        snap.devices.iter().map(|d| d.id.clone()).collect()
    };
    match client.upsert_folder(folder_id, &label, &path, &peers) {
        Ok(()) => {
            println!("Subscribed to {label} ({folder_id}) -> {}", path.display());
            ExitCode::SUCCESS
        }
        Err(e) => {
            eprintln!("pengyos-sync: {e}");
            ExitCode::FAILURE
        }
    }
}

fn expand_tilde(s: &str) -> PathBuf {
    if let Some(rest) = s.strip_prefix("~/") {
        default_home().join(rest)
    } else if s == "~" {
        default_home()
    } else {
        PathBuf::from(s)
    }
}

fn launch_gui() -> ExitCode {
    #[cfg(feature = "cosmic")]
    {
        let settings = cosmic::app::Settings::default().size(cosmic::iced::Size::new(920.0, 680.0));
        match cosmic::app::run::<pengyos_sync::app::App>(settings, ()) {
            Ok(()) => ExitCode::SUCCESS,
            Err(e) => {
                eprintln!("pengyos-sync: {e}");
                ExitCode::FAILURE
            }
        }
    }
    #[cfg(not(feature = "cosmic"))]
    {
        cmd_status(false)
    }
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let json = args.iter().any(|a| a == "--json");
    match args.first().map(String::as_str) {
        None => launch_gui(),
        Some("-h" | "--help") => {
            print!("{USAGE}");
            ExitCode::SUCCESS
        }
        Some("status") => cmd_status(json),
        Some("id") => cmd_id(),
        Some("enable") => match service_enable() {
            Ok(()) => {
                println!("Sync service enabled and started.");
                ExitCode::SUCCESS
            }
            Err(e) => {
                eprintln!("pengyos-sync: {e}");
                ExitCode::FAILURE
            }
        },
        Some("disable") => match service_disable() {
            Ok(()) => {
                println!("Sync service stopped and disabled.");
                ExitCode::SUCCESS
            }
            Err(e) => {
                eprintln!("pengyos-sync: {e}");
                ExitCode::FAILURE
            }
        },
        Some("devices") => cmd_devices(json),
        Some("pair") => cmd_pair(&args[1..]),
        Some("unpair") => match args.get(1) {
            Some(q) => cmd_unpair(q),
            None => {
                eprintln!("usage: pengyos-sync unpair <DEVICE_ID|NAME>");
                ExitCode::from(2)
            }
        },
        Some("profiles") => cmd_profiles(json),
        Some("profile") => cmd_profile(&args[1..]),
        Some("folders") => match connect().and_then(|c| c.snapshot()) {
            Ok(s) => {
                if json {
                    println!("{}", serde_json::to_string_pretty(&s.folders).unwrap_or_default());
                } else if s.folders.is_empty() {
                    println!("No active synced folders.");
                } else {
                    for f in &s.folders {
                        println!("{:<28} {:<10} {}", f.id, f.state, f.path);
                    }
                }
                ExitCode::SUCCESS
            }
            Err(e) => {
                eprintln!("pengyos-sync: {e}");
                ExitCode::FAILURE
            }
        },
        Some("pending") => match connect().and_then(|c| c.snapshot()) {
            Ok(s) => {
                if json {
                    println!(
                        "{}",
                        serde_json::to_string_pretty(&serde_json::json!({
                            "devices": s.pending_devices,
                            "folders": s.pending_folders,
                        }))
                        .unwrap_or_default()
                    );
                } else {
                    for d in &s.pending_devices {
                        println!("device  {:<20} {}", d.name, d.id);
                    }
                    for f in &s.pending_folders {
                        println!("folder  {:<28} {}", f.id, f.label);
                    }
                    if s.pending_devices.is_empty() && s.pending_folders.is_empty() {
                        println!("Nothing pending.");
                    }
                }
                ExitCode::SUCCESS
            }
            Err(e) => {
                eprintln!("pengyos-sync: {e}");
                ExitCode::FAILURE
            }
        },
        Some("publish") => cmd_publish(&args[1..]),
        Some("subscribe") => cmd_subscribe(&args[1..]),
        Some("unsubscribe") => match args.get(1) {
            Some(fid) => match connect().and_then(|c| c.remove_folder(fid)) {
                Ok(()) => {
                    println!("Unsubscribed from {fid} (local files kept).");
                    ExitCode::SUCCESS
                }
                Err(e) => {
                    eprintln!("pengyos-sync: {e}");
                    ExitCode::FAILURE
                }
            },
            None => {
                eprintln!("usage: pengyos-sync unsubscribe <FOLDER_ID>");
                ExitCode::from(2)
            }
        },
        Some(other) => {
            eprintln!("pengyos-sync: unknown command {other}");
            eprint!("{USAGE}");
            ExitCode::from(2)
        }
    }
}
