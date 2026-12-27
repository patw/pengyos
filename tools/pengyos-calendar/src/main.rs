//! `pengyos-calendar` — Calendar CLI & libcosmic GUI.

use std::path::PathBuf;
use std::process::ExitCode;

use chrono::{Local, Utc};

use pengyos_calendar::caldav::{delete_remote_event, push_event, sync_calendar};
use pengyos_calendar::ics::{parse_ics, parse_user_datetime};
use pengyos_calendar::store::{
    default_config_path, default_db_path, load_calendars, save_calendars,
    send_reminder_notification, slug, CalendarConfig, CalendarDb, Event,
};

const USAGE: &str = "\
pengyos-calendar — Desktop calendar (local + CalDAV) and agent CLI

  pengyos-calendar                              open the Calendar window (COSMIC)
  pengyos-calendar today [--json]               list today's events
  pengyos-calendar upcoming [--days N] [--json] list upcoming events (default 7 days)
  pengyos-calendar search <QUERY> [--json]      search events by title, location, notes
  pengyos-calendar add --summary TITLE --start \"YYYY-MM-DD HH:MM\" [--end \"...\"]
                       [--duration MINS] [--location LOC] [--notes TEXT]
                       [--calendar ID] [--remind MINS]
  pengyos-calendar delete <UID>                 delete an event
  pengyos-calendar import <FILE.ics> [--calendar ID]
  pengyos-calendar calendars [--json]           list configured calendars
  pengyos-calendar calendar add --name NAME [--url CALDAV_URL --user U --secret KEY]
  pengyos-calendar sync                         sync all CalDAV calendars
  pengyos-calendar remind                       fire desktop notifications for due reminders
";

fn print_events(events: &[Event], json: bool) {
    if json {
        println!("{}", serde_json::to_string_pretty(events).unwrap_or_else(|_| "[]".into()));
    } else if events.is_empty() {
        println!("No events.");
    } else {
        for e in events {
            let loc = if e.location.is_empty() {
                String::new()
            } else {
                format!(" @ {}", e.location)
            };
            println!("{}  {:<22} {}{}  [{}]", e.uid, e.start_local_str(), e.summary, loc, e.calendar_id);
        }
    }
}

fn cmd_add(args: &[String]) -> ExitCode {
    let mut summary = String::new();
    let mut start_str = String::new();
    let mut end_str = String::new();
    let mut duration_mins: i64 = 60;
    let mut location = String::new();
    let mut notes = String::new();
    let mut calendar_id = "personal".to_string();
    let mut reminder_mins: i64 = 15;

    let mut i = 0;
    while i < args.len() {
        match args[i].as_str() {
            "--summary" | "--title" if i + 1 < args.len() => {
                summary = args[i + 1].clone();
                i += 2;
            }
            "--start" if i + 1 < args.len() => {
                start_str = args[i + 1].clone();
                i += 2;
            }
            "--end" if i + 1 < args.len() => {
                end_str = args[i + 1].clone();
                i += 2;
            }
            "--duration" if i + 1 < args.len() => {
                duration_mins = args[i + 1].parse().unwrap_or(60);
                i += 2;
            }
            "--location" if i + 1 < args.len() => {
                location = args[i + 1].clone();
                i += 2;
            }
            "--notes" | "--description" if i + 1 < args.len() => {
                notes = args[i + 1].clone();
                i += 2;
            }
            "--calendar" if i + 1 < args.len() => {
                calendar_id = args[i + 1].clone();
                i += 2;
            }
            "--remind" if i + 1 < args.len() => {
                reminder_mins = args[i + 1].parse().unwrap_or(15);
                i += 2;
            }
            other => {
                eprintln!("pengyos-calendar: unknown option {other}");
                return ExitCode::from(2);
            }
        }
    }
    if summary.trim().is_empty() || start_str.trim().is_empty() {
        eprintln!("usage: pengyos-calendar add --summary TITLE --start \"YYYY-MM-DD HH:MM\"");
        return ExitCode::from(2);
    }
    let (start_ts, all_day) = match parse_user_datetime(&start_str) {
        Ok(v) => v,
        Err(e) => {
            eprintln!("pengyos-calendar: {e}");
            return ExitCode::from(2);
        }
    };
    let end_ts = if !end_str.trim().is_empty() {
        match parse_user_datetime(&end_str) {
            Ok((t, _)) => t,
            Err(e) => {
                eprintln!("pengyos-calendar: {e}");
                return ExitCode::from(2);
            }
        }
    } else if all_day {
        start_ts + 86400
    } else {
        start_ts + duration_mins * 60
    };

    let uid = format!("pengyos-{}-{}", Utc::now().timestamp_millis(), std::process::id());
    let ev = Event {
        uid: uid.clone(),
        calendar_id: calendar_id.clone(),
        summary: summary.trim().to_string(),
        location: location.trim().to_string(),
        description: notes.trim().to_string(),
        start_ts,
        end_ts,
        all_day,
        reminder_mins,
        notified: false,
    };
    let db = match CalendarDb::open(&default_db_path()) {
        Ok(d) => d,
        Err(e) => {
            eprintln!("pengyos-calendar: {e}");
            return ExitCode::FAILURE;
        }
    };
    if let Err(e) = db.upsert_event(&ev) {
        eprintln!("pengyos-calendar: {e}");
        return ExitCode::FAILURE;
    }
    if let Ok(cals) = load_calendars(&default_config_path()) {
        if let Some(cal) = cals.iter().find(|c| c.id == calendar_id) {
            if let Err(e) = push_event(cal, &ev) {
                eprintln!("pengyos-calendar: saved locally, CalDAV push warning: {e}");
            }
        }
    }
    println!("Added event {uid}: {} ({})", ev.summary, ev.start_local_str());
    ExitCode::SUCCESS
}

fn cmd_import(file: &str, calendar_id: &str) -> ExitCode {
    let raw = match std::fs::read_to_string(file) {
        Ok(s) => s,
        Err(e) => {
            eprintln!("pengyos-calendar: could not read {file}: {e}");
            return ExitCode::FAILURE;
        }
    };
    let parsed = parse_ics(&raw);
    let db = match CalendarDb::open(&default_db_path()) {
        Ok(d) => d,
        Err(e) => {
            eprintln!("pengyos-calendar: {e}");
            return ExitCode::FAILURE;
        }
    };
    for e in &parsed {
        let _ = db.upsert_event(&Event {
            uid: e.uid.clone(),
            calendar_id: calendar_id.to_string(),
            summary: e.summary.clone(),
            location: e.location.clone(),
            description: e.description.clone(),
            start_ts: e.start_ts,
            end_ts: e.end_ts,
            all_day: e.all_day,
            reminder_mins: e.reminder_mins,
            notified: false,
        });
    }
    println!("Imported {} event(s) from {file}", parsed.len());
    ExitCode::SUCCESS
}

fn launch_gui(import_file: Option<PathBuf>) -> ExitCode {
    #[cfg(feature = "cosmic")]
    {
        let settings = cosmic::app::Settings::default().size(cosmic::iced::Size::new(980.0, 680.0));
        match cosmic::app::run::<pengyos_calendar::app::App>(
            settings,
            pengyos_calendar::app::Flags { import_file },
        ) {
            Ok(()) => ExitCode::SUCCESS,
            Err(e) => {
                eprintln!("pengyos-calendar: {e}");
                ExitCode::FAILURE
            }
        }
    }
    #[cfg(not(feature = "cosmic"))]
    {
        let _ = import_file;
        let db = match CalendarDb::open(&default_db_path()) {
            Ok(d) => d,
            Err(e) => {
                eprintln!("pengyos-calendar: {e}");
                return ExitCode::FAILURE;
            }
        };
        let (a, b) = CalendarDb::today_bounds(Local::now());
        print_events(&db.range(a, b).unwrap_or_default(), false);
        ExitCode::SUCCESS
    }
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let json = args.iter().any(|a| a == "--json");
    match args.first().map(String::as_str) {
        None => launch_gui(None),
        Some("-h" | "--help") => {
            print!("{USAGE}");
            ExitCode::SUCCESS
        }
        Some(p) if p.ends_with(".ics") && std::path::Path::new(p).is_file() => {
            launch_gui(Some(PathBuf::from(p)))
        }
        Some("today") => {
            let db = match CalendarDb::open(&default_db_path()) {
                Ok(d) => d,
                Err(e) => {
                    eprintln!("pengyos-calendar: {e}");
                    return ExitCode::FAILURE;
                }
            };
            let (a, b) = CalendarDb::today_bounds(Local::now());
            print_events(&db.range(a, b).unwrap_or_default(), json);
            ExitCode::SUCCESS
        }
        Some("upcoming") => {
            let mut days: i64 = 7;
            if let Some(pos) = args.iter().position(|a| a == "--days") {
                if let Some(v) = args.get(pos + 1).and_then(|s| s.parse::<i64>().ok()) {
                    days = v.max(1);
                }
            }
            let db = match CalendarDb::open(&default_db_path()) {
                Ok(d) => d,
                Err(e) => {
                    eprintln!("pengyos-calendar: {e}");
                    return ExitCode::FAILURE;
                }
            };
            let now = Utc::now().timestamp();
            print_events(&db.range(now, now + days * 86400).unwrap_or_default(), json);
            ExitCode::SUCCESS
        }
        Some("search") => match args.get(1) {
            Some(q) => {
                let db = match CalendarDb::open(&default_db_path()) {
                    Ok(d) => d,
                    Err(e) => {
                        eprintln!("pengyos-calendar: {e}");
                        return ExitCode::FAILURE;
                    }
                };
                print_events(&db.search(q).unwrap_or_default(), json);
                ExitCode::SUCCESS
            }
            None => {
                eprintln!("usage: pengyos-calendar search <QUERY>");
                ExitCode::from(2)
            }
        },
        Some("add") => cmd_add(&args[1..]),
        Some("delete" | "rm") => match args.get(1) {
            Some(uid) => {
                let db = match CalendarDb::open(&default_db_path()) {
                    Ok(d) => d,
                    Err(e) => {
                        eprintln!("pengyos-calendar: {e}");
                        return ExitCode::FAILURE;
                    }
                };
                if let Ok(Some(ev)) = db.get_event(uid) {
                    if let Ok(cals) = load_calendars(&default_config_path()) {
                        if let Some(cal) = cals.iter().find(|c| c.id == ev.calendar_id) {
                            if cal.caldav_url.is_some() {
                                if let Err(e) = delete_remote_event(cal, uid) {
                                    eprintln!("pengyos-calendar: {e}");
                                    return ExitCode::FAILURE;
                                }
                            }
                        }
                    }
                }
                match db.delete_event(uid) {
                    Ok(true) => {
                        println!("Deleted {uid}");
                        ExitCode::SUCCESS
                    }
                    Ok(false) => {
                        eprintln!("pengyos-calendar: no event with UID {uid:?}");
                        ExitCode::FAILURE
                    }
                    Err(e) => {
                        eprintln!("pengyos-calendar: {e}");
                        ExitCode::FAILURE
                    }
                }
            }
            None => {
                eprintln!("usage: pengyos-calendar delete <UID>");
                ExitCode::from(2)
            }
        },
        Some("import") => match args.get(1) {
            Some(file) => {
                let cal = args
                    .iter()
                    .position(|a| a == "--calendar")
                    .and_then(|i| args.get(i + 1))
                    .map(String::as_str)
                    .unwrap_or("personal");
                cmd_import(file, cal)
            }
            None => {
                eprintln!("usage: pengyos-calendar import <FILE.ics>");
                ExitCode::from(2)
            }
        },
        Some("calendars") => match load_calendars(&default_config_path()) {
            Ok(list) => {
                if json {
                    println!("{}", serde_json::to_string_pretty(&list).unwrap_or_default());
                } else {
                    for c in &list {
                        let kind = c.caldav_url.as_deref().unwrap_or("local");
                        println!("{:<16} {:<18} {}", c.id, c.name, kind);
                    }
                }
                ExitCode::SUCCESS
            }
            Err(e) => {
                eprintln!("pengyos-calendar: {e}");
                ExitCode::FAILURE
            }
        },
        Some("calendar") if args.get(1).map(String::as_str) == Some("add") => {
            let mut name = String::new();
            let mut url: Option<String> = None;
            let mut user = String::new();
            let mut secret: Option<String> = None;
            let mut i = 2;
            while i < args.len() {
                match args[i].as_str() {
                    "--name" if i + 1 < args.len() => {
                        name = args[i + 1].clone();
                        i += 2;
                    }
                    "--url" if i + 1 < args.len() => {
                        url = Some(args[i + 1].clone());
                        i += 2;
                    }
                    "--user" if i + 1 < args.len() => {
                        user = args[i + 1].clone();
                        i += 2;
                    }
                    "--secret" if i + 1 < args.len() => {
                        secret = Some(args[i + 1].clone());
                        i += 2;
                    }
                    _ => i += 1,
                }
            }
            if name.trim().is_empty() {
                eprintln!("usage: pengyos-calendar calendar add --name NAME [--url URL --user U --secret KEY]");
                return ExitCode::from(2);
            }
            let cfg_path = default_config_path();
            let mut list = load_calendars(&cfg_path).unwrap_or_default();
            let id = slug(&name);
            list.retain(|c| c.id != id);
            list.push(CalendarConfig {
                id: id.clone(),
                name,
                color: "#3584e4".into(),
                caldav_url: url,
                username: user,
                secret_key: secret,
            });
            if let Err(e) = save_calendars(&cfg_path, &list) {
                eprintln!("pengyos-calendar: {e}");
                return ExitCode::FAILURE;
            }
            println!("Saved calendar {id}");
            ExitCode::SUCCESS
        }
        Some("sync") => {
            let db = match CalendarDb::open(&default_db_path()) {
                Ok(d) => d,
                Err(e) => {
                    eprintln!("pengyos-calendar: {e}");
                    return ExitCode::FAILURE;
                }
            };
            let cals = load_calendars(&default_config_path()).unwrap_or_default();
            let mut total = 0usize;
            for c in &cals {
                if c.caldav_url.is_some() {
                    match sync_calendar(&db, c) {
                        Ok(n) => {
                            total += n;
                            println!("Synced {}: {n} event(s)", c.name);
                        }
                        Err(e) => eprintln!("pengyos-calendar: {e}"),
                    }
                }
            }
            println!("Sync complete ({total} event(s)).");
            ExitCode::SUCCESS
        }
        Some("remind") => {
            let db = match CalendarDb::open(&default_db_path()) {
                Ok(d) => d,
                Err(e) => {
                    eprintln!("pengyos-calendar: {e}");
                    return ExitCode::FAILURE;
                }
            };
            let now = Utc::now().timestamp();
            for ev in db.due_reminders(now).unwrap_or_default() {
                send_reminder_notification(&ev);
                let _ = db.mark_notified(&ev.uid);
            }
            ExitCode::SUCCESS
        }
        Some(other) => {
            eprintln!("pengyos-calendar: unknown command {other}");
            eprint!("{USAGE}");
            ExitCode::from(2)
        }
    }
}
