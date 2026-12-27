//! CalDAV sync over HTTPS using `curl` (credentials passed via stdin `-K -`,
//! never on the command line).

use std::io::Write;
use std::process::{Command, Stdio};

use crate::ics::{parse_ics, to_ics, IcsEvent};
use crate::store::{lookup_secret, CalendarConfig, CalendarDb, Event};

const REPORT_BODY: &str = r#"<?xml version="1.0" encoding="utf-8" ?>
<C:calendar-query xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav">
  <D:prop>
    <D:getetag/>
    <C:calendar-data/>
  </D:prop>
  <C:filter>
    <C:comp-filter name="VCALENDAR">
      <C:comp-filter name="VEVENT"/>
    </C:comp-filter>
  </C:filter>
</C:calendar-query>"#;

/// Pull all `VEVENT`s from a CalDAV collection URL into the local SQLite cache.
pub fn sync_calendar(db: &CalendarDb, cal: &CalendarConfig) -> Result<usize, String> {
    let Some(ref url) = cal.caldav_url else {
        return Ok(0);
    };
    let password = match &cal.secret_key {
        Some(k) if !k.trim().is_empty() => lookup_secret(k)?,
        _ => String::new(),
    };
    let mut cmd = Command::new("curl");
    cmd.args([
        "-sS",
        "--fail-with-body",
        "--max-time",
        "20",
        "-X",
        "REPORT",
        "-H",
        "Depth: 1",
        "-H",
        "Content-Type: application/xml; charset=utf-8",
        "-K",
        "-",
        "--data",
        REPORT_BODY,
        url,
    ])
    .stdin(Stdio::piped())
    .stdout(Stdio::piped())
    .stderr(Stdio::piped());

    let mut child = cmd
        .spawn()
        .map_err(|e| format!("Could not run curl for CalDAV: {e}"))?;
    if let Some(mut stdin) = child.stdin.take() {
        if !cal.username.is_empty() {
            let escaped_u = cal.username.replace('"', "\\\"");
            let escaped_p = password.replace('"', "\\\"");
            let _ = writeln!(stdin, "user = \"{escaped_u}:{escaped_p}\"");
        }
    }
    let out = child
        .wait_with_output()
        .map_err(|e| format!("CalDAV curl failed: {e}"))?;
    if !out.status.success() {
        let err = String::from_utf8_lossy(&out.stderr).trim().to_string();
        return Err(format!("CalDAV sync failed for {}: {err}", cal.name));
    }
    let xml = String::from_utf8_lossy(&out.stdout);
    let mut count = 0usize;
    let mut seen_uids: Vec<String> = Vec::new();
    for ics_blob in extract_calendar_data_blocks(&xml) {
        for ev in parse_ics(&ics_blob) {
            seen_uids.push(ev.uid.clone());
            db.upsert_event(&Event {
                uid: ev.uid,
                calendar_id: cal.id.clone(),
                summary: ev.summary,
                location: ev.location,
                description: ev.description,
                start_ts: ev.start_ts,
                end_ts: ev.end_ts,
                all_day: ev.all_day,
                reminder_mins: ev.reminder_mins,
                notified: false,
            })?;
            count += 1;
        }
    }
    let _ = db.prune_missing_for_calendar(&cal.id, &seen_uids);
    Ok(count)
}

/// Delete a single event from a CalDAV collection (`DELETE <url>/<uid>.ics`).
/// Treats 404/410 as success (already deleted on the server).
pub fn delete_remote_event(cal: &CalendarConfig, uid: &str) -> Result<(), String> {
    let Some(ref base_url) = cal.caldav_url else {
        return Ok(());
    };
    let password = match &cal.secret_key {
        Some(k) if !k.trim().is_empty() => lookup_secret(k)?,
        _ => String::new(),
    };
    let del_url = format!("{}/{}.ics", base_url.trim_end_matches('/'), uid);
    let mut cmd = Command::new("curl");
    cmd.args([
        "-sS",
        "--max-time",
        "15",
        "-X",
        "DELETE",
        "-K",
        "-",
        "-o",
        "/dev/null",
        "-w",
        "%{http_code}",
        &del_url,
    ])
    .stdin(Stdio::piped())
    .stdout(Stdio::piped())
    .stderr(Stdio::piped());

    let mut child = cmd
        .spawn()
        .map_err(|e| format!("Could not run curl: {e}"))?;
    if let Some(mut stdin) = child.stdin.take() {
        if !cal.username.is_empty() {
            let escaped_u = cal.username.replace('"', "\\\"");
            let escaped_p = password.replace('"', "\\\"");
            let _ = writeln!(stdin, "user = \"{escaped_u}:{escaped_p}\"");
        }
    }
    let out = child
        .wait_with_output()
        .map_err(|e| format!("CalDAV DELETE failed: {e}"))?;
    if !out.status.success() {
        let err = String::from_utf8_lossy(&out.stderr).trim().to_string();
        return Err(format!("CalDAV DELETE failed for {uid}: {err}"));
    }
    let code: u16 = String::from_utf8_lossy(&out.stdout)
        .trim()
        .parse()
        .unwrap_or(0);
    if matches!(code, 200 | 202 | 204 | 404 | 410) {
        Ok(())
    } else {
        Err(format!("CalDAV DELETE returned HTTP {code} for {del_url}"))
    }
}

/// Upload a single event to a CalDAV collection (`PUT <url>/<uid>.ics`).
pub fn push_event(cal: &CalendarConfig, ev: &Event) -> Result<(), String> {
    let Some(ref base_url) = cal.caldav_url else {
        return Ok(());
    };
    let password = match &cal.secret_key {
        Some(k) if !k.trim().is_empty() => lookup_secret(k)?,
        _ => String::new(),
    };
    let ics = to_ics(&IcsEvent {
        uid: ev.uid.clone(),
        summary: ev.summary.clone(),
        location: ev.location.clone(),
        description: ev.description.clone(),
        start_ts: ev.start_ts,
        end_ts: ev.end_ts,
        all_day: ev.all_day,
        reminder_mins: ev.reminder_mins,
    });
    let put_url = format!("{}/{}.ics", base_url.trim_end_matches('/'), ev.uid);
    let tmp = std::env::temp_dir().join(format!("pengyos-cal-{}.ics", std::process::id()));
    std::fs::write(&tmp, ics.as_bytes()).map_err(|e| e.to_string())?;

    let mut cmd = Command::new("curl");
    cmd.args([
        "-sS",
        "--fail-with-body",
        "--max-time",
        "15",
        "-X",
        "PUT",
        "-H",
        "Content-Type: text/calendar; charset=utf-8",
        "-K",
        "-",
        "--data-binary",
        &format!("@{}", tmp.display()),
        &put_url,
    ])
    .stdin(Stdio::piped())
    .stdout(Stdio::null())
    .stderr(Stdio::piped());

    let res = (|| {
        let mut child = cmd
            .spawn()
            .map_err(|e| format!("Could not run curl: {e}"))?;
        if let Some(mut stdin) = child.stdin.take() {
            if !cal.username.is_empty() {
                let escaped_u = cal.username.replace('"', "\\\"");
                let escaped_p = password.replace('"', "\\\"");
                let _ = writeln!(stdin, "user = \"{escaped_u}:{escaped_p}\"");
            }
        }
        let out = child.wait_with_output().map_err(|e| e.to_string())?;
        if out.status.success() {
            Ok(())
        } else {
            Err(format!(
                "CalDAV upload failed: {}",
                String::from_utf8_lossy(&out.stderr).trim()
            ))
        }
    })();
    let _ = std::fs::remove_file(&tmp);
    res
}

/// Extract `<...calendar-data...>...</...calendar-data>` payloads from a CalDAV XML response.
pub fn extract_calendar_data_blocks(xml: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut rest = xml;
    while let Some(pos) = rest.find("calendar-data") {
        let after_tag = &rest[pos..];
        let Some(gt) = after_tag.find('>') else {
            break;
        };
        let body_start = &after_tag[gt + 1..];
        let Some(end_pos) = body_start.find("calendar-data>") else {
            break;
        };
        let Some(lt) = body_start[..end_pos].rfind('<') else {
            rest = &body_start[end_pos + 14..];
            continue;
        };
        let decoded = body_start[..lt]
            .replace("&lt;", "<")
            .replace("&gt;", ">")
            .replace("&amp;", "&")
            .replace("&quot;", "\"")
            .replace("&#13;", "\r");
        if decoded.contains("BEGIN:VCALENDAR") || decoded.contains("BEGIN:VEVENT") {
            out.push(decoded);
        }
        rest = &body_start[end_pos + 14..];
    }
    out
}
