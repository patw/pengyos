//! RFC 5545 iCalendar (`.ics`) parser and serializer for `VEVENT` entries.

use chrono::{DateTime, Local, NaiveDate, NaiveDateTime, TimeZone, Utc};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct IcsEvent {
    pub uid: String,
    pub summary: String,
    pub location: String,
    pub description: String,
    pub start_ts: i64,
    pub end_ts: i64,
    pub all_day: bool,
    pub reminder_mins: i64,
}

/// Unfold RFC 5545 folded lines (`CRLF` or `LF` followed by space or tab).
pub fn unfold_lines(raw: &str) -> Vec<String> {
    let mut out: Vec<String> = Vec::new();
    for line in raw.replace("\r\n", "\n").lines() {
        if let Some(rest) = line.strip_prefix(' ').or_else(|| line.strip_prefix('\t')) {
            if let Some(last) = out.last_mut() {
                last.push_str(rest);
                continue;
            }
        }
        out.push(line.to_string());
    }
    out
}

fn unescape_ics_text(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut chars = s.chars();
    while let Some(c) = chars.next() {
        if c == '\\' {
            match chars.next() {
                Some('n') | Some('N') => out.push('\n'),
                Some(',') => out.push(','),
                Some(';') => out.push(';'),
                Some('\\') => out.push('\\'),
                Some(other) => out.push(other),
                None => {}
            }
        } else {
            out.push(c);
        }
    }
    out
}

fn escape_ics_text(s: &str) -> String {
    s.replace('\\', "\\\\")
        .replace('\n', "\\n")
        .replace(',', "\\,")
        .replace(';', "\\;")
}

/// Parse an iCalendar `DTSTART` / `DTEND` value (`YYYYMMDD`, `YYYYMMDDTHHMMSSZ`,
/// or `YYYYMMDDTHHMMSS`). Returns `(unix_ts, all_day)`.
pub fn parse_ics_datetime(val: &str, params: &str) -> Option<(i64, bool)> {
    let v = val.trim();
    let is_date = params.to_ascii_uppercase().contains("VALUE=DATE") && !v.contains('T');
    if is_date || v.len() == 8 {
        let d = NaiveDate::parse_from_str(v, "%Y%m%d").ok()?;
        let dt = d.and_hms_opt(0, 0, 0)?;
        let ts = Local
            .from_local_datetime(&dt)
            .single()
            .map(|t| t.timestamp())
            .unwrap_or_else(|| dt.and_utc().timestamp());
        return Some((ts, true));
    }
    if let Some(utc_str) = v.strip_suffix('Z') {
        let dt = NaiveDateTime::parse_from_str(utc_str, "%Y%m%dT%H%M%S").ok()?;
        return Some((dt.and_utc().timestamp(), false));
    }
    let dt = NaiveDateTime::parse_from_str(v, "%Y%m%dT%H%M%S").ok()?;
    let ts = Local
        .from_local_datetime(&dt)
        .single()
        .map(|t| t.timestamp())
        .unwrap_or_else(|| dt.and_utc().timestamp());
    Some((ts, false))
}

/// Parse all `VEVENT` blocks from an `.ics` document.
pub fn parse_ics(raw: &str) -> Vec<IcsEvent> {
    let mut events = Vec::new();
    let mut in_event = false;
    let mut in_alarm = false;

    let mut uid = String::new();
    let mut summary = String::new();
    let mut location = String::new();
    let mut description = String::new();
    let mut start: Option<(i64, bool)> = None;
    let mut end: Option<(i64, bool)> = None;
    let mut reminder_mins: i64 = 15;

    for line in unfold_lines(raw) {
        let trimmed = line.trim();
        if trimmed.eq_ignore_ascii_case("BEGIN:VEVENT") {
            in_event = true;
            in_alarm = false;
            uid.clear();
            summary.clear();
            location.clear();
            description.clear();
            start = None;
            end = None;
            reminder_mins = 15;
            continue;
        }
        if trimmed.eq_ignore_ascii_case("END:VEVENT") {
            if in_event {
                if let Some((start_ts, all_day)) = start {
                    let end_ts = end
                        .map(|(t, _)| t)
                        .unwrap_or_else(|| if all_day { start_ts + 86400 } else { start_ts + 3600 });
                    let final_uid = if uid.is_empty() {
                        format!("pengyos-{start_ts}-{}", events.len())
                    } else {
                        uid.clone()
                    };
                    events.push(IcsEvent {
                        uid: final_uid,
                        summary: if summary.is_empty() {
                            "(Untitled event)".into()
                        } else {
                            summary.clone()
                        },
                        location: location.clone(),
                        description: description.clone(),
                        start_ts,
                        end_ts,
                        all_day,
                        reminder_mins,
                    });
                }
            }
            in_event = false;
            in_alarm = false;
            continue;
        }
        if !in_event {
            continue;
        }
        if trimmed.eq_ignore_ascii_case("BEGIN:VALARM") {
            in_alarm = true;
            continue;
        }
        if trimmed.eq_ignore_ascii_case("END:VALARM") {
            in_alarm = false;
            continue;
        }
        let Some((lhs, val)) = line.split_once(':') else {
            continue;
        };
        let (prop, params) = lhs.split_once(';').unwrap_or((lhs, ""));
        let prop_up = prop.trim().to_ascii_uppercase();
        if in_alarm {
            if prop_up == "TRIGGER" {
                if let Some(m) = parse_trigger_minutes(val.trim()) {
                    reminder_mins = m;
                }
            }
            continue;
        }
        match prop_up.as_str() {
            "UID" => uid = val.trim().to_string(),
            "SUMMARY" => summary = unescape_ics_text(val.trim()),
            "LOCATION" => location = unescape_ics_text(val.trim()),
            "DESCRIPTION" => description = unescape_ics_text(val.trim()),
            "DTSTART" => start = parse_ics_datetime(val, params),
            "DTEND" => end = parse_ics_datetime(val, params),
            _ => {}
        }
    }
    events
}

fn parse_trigger_minutes(v: &str) -> Option<i64> {
    // e.g. -PT15M, -PT1H, -P1D
    let s = v.trim().strip_prefix('-').unwrap_or(v.trim());
    if let Some(rest) = s.strip_prefix("PT") {
        if let Some(m) = rest.strip_suffix('M').and_then(|n| n.parse::<i64>().ok()) {
            return Some(m);
        }
        if let Some(h) = rest.strip_suffix('H').and_then(|n| n.parse::<i64>().ok()) {
            return Some(h * 60);
        }
    }
    if let Some(d) = s
        .strip_prefix('P')
        .and_then(|r| r.strip_suffix('D'))
        .and_then(|n| n.parse::<i64>().ok())
    {
        return Some(d * 1440);
    }
    None
}

/// Serialize a single event into a valid RFC 5545 `VCALENDAR` document.
pub fn to_ics(ev: &IcsEvent) -> String {
    let stamp = Utc::now().format("%Y%m%dT%H%M%SZ");
    let (dtstart, dtend) = if ev.all_day {
        let s = DateTime::from_timestamp(ev.start_ts, 0)
            .unwrap_or_else(Utc::now)
            .with_timezone(&Local)
            .format("%Y%m%d");
        let e = DateTime::from_timestamp(ev.end_ts.max(ev.start_ts + 86400), 0)
            .unwrap_or_else(Utc::now)
            .with_timezone(&Local)
            .format("%Y%m%d");
        (format!("DTSTART;VALUE=DATE:{s}"), format!("DTEND;VALUE=DATE:{e}"))
    } else {
        let s = DateTime::from_timestamp(ev.start_ts, 0)
            .unwrap_or_else(Utc::now)
            .format("%Y%m%dT%H%M%SZ");
        let e = DateTime::from_timestamp(ev.end_ts.max(ev.start_ts + 60), 0)
            .unwrap_or_else(Utc::now)
            .format("%Y%m%dT%H%M%SZ");
        (format!("DTSTART:{s}"), format!("DTEND:{e}"))
    };
    let mut out = format!(
        "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//PengyOS//Calendar//EN\r\nBEGIN:VEVENT\r\nUID:{}\r\nDTSTAMP:{stamp}\r\n{dtstart}\r\n{dtend}\r\nSUMMARY:{}\r\n",
        ev.uid,
        escape_ics_text(&ev.summary)
    );
    if !ev.location.is_empty() {
        out.push_str(&format!("LOCATION:{}\r\n", escape_ics_text(&ev.location)));
    }
    if !ev.description.is_empty() {
        out.push_str(&format!(
            "DESCRIPTION:{}\r\n",
            escape_ics_text(&ev.description)
        ));
    }
    if ev.reminder_mins > 0 {
        out.push_str(&format!(
            "BEGIN:VALARM\r\nACTION:DISPLAY\r\nDESCRIPTION:Reminder\r\nTRIGGER:-PT{}M\r\nEND:VALARM\r\n",
            ev.reminder_mins
        ));
    }
    out.push_str("END:VEVENT\r\nEND:VCALENDAR\r\n");
    out
}

/// Parse user-friendly date/time strings: `YYYY-MM-DD HH:MM`, `YYYY-MM-DDTHH:MM`,
/// or `YYYY-MM-DD` (all-day).
pub fn parse_user_datetime(s: &str) -> Result<(i64, bool), String> {
    let t = s.trim();
    if let Ok(d) = NaiveDate::parse_from_str(t, "%Y-%m-%d") {
        let dt = d.and_hms_opt(0, 0, 0).unwrap();
        let ts = Local
            .from_local_datetime(&dt)
            .single()
            .map(|x| x.timestamp())
            .unwrap_or_else(|| dt.and_utc().timestamp());
        return Ok((ts, true));
    }
    for fmt in ["%Y-%m-%d %H:%M", "%Y-%m-%dT%H:%M", "%Y-%m-%d %H:%M:%S", "%Y-%m-%dT%H:%M:%S"] {
        if let Ok(dt) = NaiveDateTime::parse_from_str(t, fmt) {
            let ts = Local
                .from_local_datetime(&dt)
                .single()
                .map(|x| x.timestamp())
                .unwrap_or_else(|| dt.and_utc().timestamp());
            return Ok((ts, false));
        }
    }
    Err(format!(
        "Could not parse date/time {t:?} (use YYYY-MM-DD or YYYY-MM-DD HH:MM)"
    ))
}
