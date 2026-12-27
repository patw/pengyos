//! Local SQLite event cache, calendars configuration, and `pengyos-secrets` lookup.

use std::fs;
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};

use chrono::{DateTime, Local, TimeZone, Utc};
use rusqlite::{params, Connection};
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct CalendarConfig {
    pub id: String,
    pub name: String,
    #[serde(default = "default_color")]
    pub color: String,
    /// `None` for local-only calendars; `Some(url)` for CalDAV collections.
    #[serde(default)]
    pub caldav_url: Option<String>,
    #[serde(default)]
    pub username: String,
    /// Optional `pengyos-secrets` entry name for CalDAV password.
    #[serde(default)]
    pub secret_key: Option<String>,
}

fn default_color() -> String {
    "#3584e4".into()
}

impl CalendarConfig {
    pub fn local_default() -> Self {
        Self {
            id: "personal".into(),
            name: "Personal".into(),
            color: "#3584e4".into(),
            caldav_url: None,
            username: String::new(),
            secret_key: None,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Event {
    pub uid: String,
    pub calendar_id: String,
    pub summary: String,
    pub location: String,
    pub description: String,
    pub start_ts: i64,
    pub end_ts: i64,
    pub all_day: bool,
    pub reminder_mins: i64,
    pub notified: bool,
}

/// Follow the PengyOS / COSMIC 12h vs 24h clock preference (`military_time`).
/// Defaults to `false` (12-hour AM/PM) when unset.
pub fn use_24h_time() -> bool {
    let base = std::env::var("XDG_CONFIG_HOME")
        .ok()
        .filter(|s| !s.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            PathBuf::from(std::env::var("HOME").unwrap_or_else(|_| "/tmp".into())).join(".config")
        });
    let path = base.join("cosmic/com.system76.CosmicAppletTime/v1/military_time");
    fs::read_to_string(path)
        .map(|s| s.trim().eq_ignore_ascii_case("true"))
        .unwrap_or(false)
}

impl Event {
    pub fn start_local_str(&self) -> String {
        let dt = DateTime::from_timestamp(self.start_ts, 0)
            .unwrap_or_else(Utc::now)
            .with_timezone(&Local);
        if self.all_day {
            dt.format("%Y-%m-%d (all day)").to_string()
        } else if use_24h_time() {
            dt.format("%Y-%m-%d %H:%M").to_string()
        } else {
            dt.format("%Y-%m-%d %-I:%M %p").to_string()
        }
    }

    pub fn time_range_str(&self) -> String {
        if self.all_day {
            return "All day".into();
        }
        let s = DateTime::from_timestamp(self.start_ts, 0)
            .unwrap_or_else(Utc::now)
            .with_timezone(&Local);
        let e = DateTime::from_timestamp(self.end_ts, 0)
            .unwrap_or_else(Utc::now)
            .with_timezone(&Local);
        if use_24h_time() {
            format!("{} – {}", s.format("%H:%M"), e.format("%H:%M"))
        } else {
            format!("{} – {}", s.format("%-I:%M %p"), e.format("%-I:%M %p"))
        }
    }
}

pub fn default_config_path() -> PathBuf {
    let base = std::env::var("XDG_CONFIG_HOME")
        .ok()
        .filter(|s| !s.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            PathBuf::from(std::env::var("HOME").unwrap_or_else(|_| "/tmp".into())).join(".config")
        });
    base.join("pengyos-calendar/calendars.json")
}

pub fn default_db_path() -> PathBuf {
    let base = std::env::var("XDG_DATA_HOME")
        .ok()
        .filter(|s| !s.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| {
            PathBuf::from(std::env::var("HOME").unwrap_or_else(|_| "/tmp".into()))
                .join(".local/share")
        });
    base.join("pengyos-calendar/calendar.db")
}

pub fn load_calendars(path: &Path) -> Result<Vec<CalendarConfig>, String> {
    if !path.exists() {
        return Ok(vec![CalendarConfig::local_default()]);
    }
    let text = fs::read_to_string(path)
        .map_err(|e| format!("Could not read {}: {e}", path.display()))?;
    let mut list: Vec<CalendarConfig> = serde_json::from_str(&text)
        .map_err(|e| format!("Could not parse {}: {e}", path.display()))?;
    if list.is_empty() {
        list.push(CalendarConfig::local_default());
    }
    Ok(list)
}

pub fn save_calendars(path: &Path, list: &[CalendarConfig]) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)
            .map_err(|e| format!("Could not create {}: {e}", parent.display()))?;
    }
    let json = serde_json::to_string_pretty(list).map_err(|e| e.to_string())?;
    let tmp = path.with_extension(format!("json.tmp-{}", std::process::id()));
    fs::write(&tmp, json.as_bytes()).map_err(|e| format!("Could not write {}: {e}", tmp.display()))?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = fs::set_permissions(&tmp, fs::Permissions::from_mode(0o600));
    }
    fs::rename(&tmp, path).map_err(|e| format!("Could not save {}: {e}", path.display()))
}

pub fn slug(s: &str) -> String {
    let mut out = String::new();
    for c in s.chars() {
        if c.is_ascii_alphanumeric() {
            out.push(c.to_ascii_lowercase());
        } else if !out.ends_with('-') && !out.is_empty() {
            out.push('-');
        }
    }
    while out.ends_with('-') {
        out.pop();
    }
    out.truncate(40);
    if out.is_empty() {
        "cal".into()
    } else {
        out
    }
}

pub fn lookup_secret(query: &str) -> Result<String, String> {
    let out = Command::new("pengyos-secrets")
        .args(["get", query.trim()])
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .output()
        .map_err(|e| format!("Could not run pengyos-secrets: {e}"))?;
    if out.status.success() {
        Ok(String::from_utf8_lossy(&out.stdout)
            .trim_end_matches(['\r', '\n'])
            .to_string())
    } else {
        Err(format!(
            "Unlock Pengy Secrets to read {query:?}: {}",
            String::from_utf8_lossy(&out.stderr).trim()
        ))
    }
}

pub struct CalendarDb {
    conn: Connection,
}

impl CalendarDb {
    pub fn open(path: &Path) -> Result<Self, String> {
        if let Some(parent) = path.parent() {
            fs::create_dir_all(parent)
                .map_err(|e| format!("Could not create {}: {e}", parent.display()))?;
        }
        let conn = Connection::open(path)
            .map_err(|e| format!("Could not open {}: {e}", path.display()))?;
        conn.execute_batch(
            "CREATE TABLE IF NOT EXISTS events (
                uid TEXT PRIMARY KEY,
                calendar_id TEXT NOT NULL,
                summary TEXT NOT NULL,
                location TEXT NOT NULL DEFAULT '',
                description TEXT NOT NULL DEFAULT '',
                start_ts INTEGER NOT NULL,
                end_ts INTEGER NOT NULL,
                all_day INTEGER NOT NULL DEFAULT 0,
                reminder_mins INTEGER NOT NULL DEFAULT 15,
                notified INTEGER NOT NULL DEFAULT 0
            );
            CREATE INDEX IF NOT EXISTS idx_events_start ON events(start_ts);",
        )
        .map_err(|e| format!("Calendar DB init failed: {e}"))?;
        Ok(Self { conn })
    }

    pub fn upsert_event(&self, ev: &Event) -> Result<(), String> {
        self.conn
            .execute(
                "INSERT INTO events (uid, calendar_id, summary, location, description, start_ts, end_ts, all_day, reminder_mins, notified)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10)
                 ON CONFLICT(uid) DO UPDATE SET
                   calendar_id=excluded.calendar_id,
                   summary=excluded.summary,
                   location=excluded.location,
                   description=excluded.description,
                   start_ts=excluded.start_ts,
                   end_ts=excluded.end_ts,
                   all_day=excluded.all_day,
                   reminder_mins=excluded.reminder_mins",
                params![
                    ev.uid,
                    ev.calendar_id,
                    ev.summary,
                    ev.location,
                    ev.description,
                    ev.start_ts,
                    ev.end_ts,
                    ev.all_day as i32,
                    ev.reminder_mins,
                    ev.notified as i32,
                ],
            )
            .map_err(|e| format!("Could not save event: {e}"))?;
        Ok(())
    }

    pub fn get_event(&self, uid: &str) -> Result<Option<Event>, String> {
        let mut stmt = self
            .conn
            .prepare(
                "SELECT uid, calendar_id, summary, location, description, start_ts, end_ts, all_day, reminder_mins, notified
                 FROM events WHERE uid = ?1",
            )
            .map_err(|e| format!("Query failed: {e}"))?;
        let mut rows = stmt
            .query_map(params![uid], row_to_event)
            .map_err(|e| format!("Query failed: {e}"))?;
        Ok(rows.next().and_then(Result::ok))
    }

    pub fn delete_event(&self, uid: &str) -> Result<bool, String> {
        let n = self
            .conn
            .execute("DELETE FROM events WHERE uid = ?1", params![uid])
            .map_err(|e| format!("Could not delete event: {e}"))?;
        Ok(n > 0)
    }

    /// Remove cached events for `calendar_id` whose UIDs are no longer on the server.
    pub fn prune_missing_for_calendar(&self, calendar_id: &str, keep_uids: &[String]) -> Result<usize, String> {
        let mut stmt = self
            .conn
            .prepare("SELECT uid FROM events WHERE calendar_id = ?1")
            .map_err(|e| format!("Query failed: {e}"))?;
        let existing: Vec<String> = stmt
            .query_map(params![calendar_id], |r| r.get::<_, String>(0))
            .map_err(|e| format!("Query failed: {e}"))?
            .filter_map(Result::ok)
            .collect();
        let mut removed = 0usize;
        for uid in existing {
            if !keep_uids.iter().any(|k| k == &uid) {
                if self.delete_event(&uid)? {
                    removed += 1;
                }
            }
        }
        Ok(removed)
    }

    pub fn range(&self, from_ts: i64, to_ts: i64) -> Result<Vec<Event>, String> {
        let mut stmt = self
            .conn
            .prepare(
                "SELECT uid, calendar_id, summary, location, description, start_ts, end_ts, all_day, reminder_mins, notified
                 FROM events
                 WHERE end_ts >= ?1 AND start_ts <= ?2
                 ORDER BY start_ts ASC, summary ASC",
            )
            .map_err(|e| e.to_string())?;
        let rows = stmt
            .query_map(params![from_ts, to_ts], row_to_event)
            .map_err(|e| e.to_string())?;
        Ok(rows.filter_map(Result::ok).collect())
    }

    pub fn search(&self, query: &str) -> Result<Vec<Event>, String> {
        let pat = format!("%{}%", query.trim());
        let mut stmt = self
            .conn
            .prepare(
                "SELECT uid, calendar_id, summary, location, description, start_ts, end_ts, all_day, reminder_mins, notified
                 FROM events
                 WHERE summary LIKE ?1 OR location LIKE ?1 OR description LIKE ?1
                 ORDER BY start_ts ASC
                 LIMIT 100",
            )
            .map_err(|e| e.to_string())?;
        let rows = stmt
            .query_map(params![pat], row_to_event)
            .map_err(|e| e.to_string())?;
        Ok(rows.filter_map(Result::ok).collect())
    }

    pub fn due_reminders(&self, now_ts: i64) -> Result<Vec<Event>, String> {
        let mut stmt = self
            .conn
            .prepare(
                "SELECT uid, calendar_id, summary, location, description, start_ts, end_ts, all_day, reminder_mins, notified
                 FROM events
                 WHERE notified = 0 AND reminder_mins > 0
                   AND start_ts >= ?1 - 300
                   AND start_ts - (reminder_mins * 60) <= ?1
                 ORDER BY start_ts ASC",
            )
            .map_err(|e| e.to_string())?;
        let rows = stmt
            .query_map(params![now_ts], row_to_event)
            .map_err(|e| e.to_string())?;
        Ok(rows.filter_map(Result::ok).collect())
    }

    pub fn mark_notified(&self, uid: &str) -> Result<(), String> {
        self.conn
            .execute("UPDATE events SET notified = 1 WHERE uid = ?1", params![uid])
            .map_err(|e| e.to_string())?;
        Ok(())
    }

    pub fn today_bounds(now: DateTime<Local>) -> (i64, i64) {
        let d = now.date_naive();
        let start = Local
            .from_local_datetime(&d.and_hms_opt(0, 0, 0).unwrap())
            .single()
            .map(|t| t.timestamp())
            .unwrap_or_else(|| now.timestamp() - 43200);
        (start, start + 86399)
    }
}

fn row_to_event(r: &rusqlite::Row<'_>) -> rusqlite::Result<Event> {
    Ok(Event {
        uid: r.get(0)?,
        calendar_id: r.get(1)?,
        summary: r.get(2)?,
        location: r.get(3)?,
        description: r.get(4)?,
        start_ts: r.get(5)?,
        end_ts: r.get(6)?,
        all_day: r.get::<_, i32>(7)? != 0,
        reminder_mins: r.get(8)?,
        notified: r.get::<_, i32>(9)? != 0,
    })
}

/// Fire a freedesktop desktop notification for a calendar reminder.
pub fn send_reminder_notification(ev: &Event) {
    let title = format!("Upcoming: {}", ev.summary);
    let mut body = ev.time_range_str();
    if !ev.location.is_empty() {
        body.push_str(&format!(" · {}", ev.location));
    }
    let _ = Command::new("notify-send")
        .args([
            "-a",
            "Calendar",
            "-i",
            "io.catbee.pengyos.Calendar",
            &title,
            &body,
        ])
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .status();
}
