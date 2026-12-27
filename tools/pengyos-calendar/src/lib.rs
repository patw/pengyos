//! `pengyos-calendar` — Desktop Calendar with CalDAV, `.ics`, reminders, and agent CLI.

#[cfg(feature = "cosmic")]
pub mod app;
pub mod caldav;
pub mod ics;
pub mod store;

pub const APP_ID: &str = "io.catbee.pengyos.Calendar";

#[cfg(test)]
mod tests {
    use super::caldav::extract_calendar_data_blocks;
    use super::ics::{parse_ics, parse_user_datetime, to_ics};
    use super::store::{CalendarDb, Event};

    #[test]
    fn roundtrips_ics_events() {
        let sample = "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\nUID:ev-1\r\nDTSTART:20261228T150000Z\r\nDTEND:20261228T160000Z\r\nSUMMARY:Team Sync\\, Weekly\r\nLOCATION:Basement\r\nDESCRIPTION:Line 1\\nLine 2\r\nBEGIN:VALARM\r\nTRIGGER:-PT30M\r\nEND:VALARM\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n";
        let parsed = parse_ics(sample);
        assert_eq!(parsed.len(), 1);
        assert_eq!(parsed[0].uid, "ev-1");
        assert_eq!(parsed[0].summary, "Team Sync, Weekly");
        assert_eq!(parsed[0].location, "Basement");
        assert_eq!(parsed[0].description, "Line 1\nLine 2");
        assert_eq!(parsed[0].reminder_mins, 30);

        let exported = to_ics(&parsed[0]);
        let reparsed = parse_ics(&exported);
        assert_eq!(reparsed.len(), 1);
        assert_eq!(reparsed[0].summary, "Team Sync, Weekly");
        assert_eq!(reparsed[0].reminder_mins, 30);
    }

    #[test]
    fn sqlite_crud_search_and_reminders() {
        let dir = std::env::temp_dir().join(format!("pengyos-cal-test-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let db = CalendarDb::open(&dir.join("cal.db")).unwrap();
        let (start, all_day) = parse_user_datetime("2026-12-28 14:00").unwrap();
        assert!(!all_day);
        let ev = Event {
            uid: "u1".into(),
            calendar_id: "personal".into(),
            summary: "Dentist Appointment".into(),
            location: "Main St".into(),
            description: "Bring card".into(),
            start_ts: start,
            end_ts: start + 3600,
            all_day: false,
            reminder_mins: 15,
            notified: false,
        };
        db.upsert_event(&ev).unwrap();
        assert_eq!(db.search("Dentist").unwrap().len(), 1);
        assert_eq!(db.due_reminders(start - 10 * 60).unwrap().len(), 1);
        db.mark_notified("u1").unwrap();
        assert_eq!(db.due_reminders(start - 10 * 60).unwrap().len(), 0);
        assert!(db.delete_event("u1").unwrap());
        let _ = std::fs::remove_dir_all(&dir);
    }

    #[test]
    fn extracts_caldav_xml_calendar_data() {
        let xml = r#"<D:multistatus><D:response><D:propstat><D:prop><C:calendar-data>BEGIN:VCALENDAR
BEGIN:VEVENT
UID:x1
DTSTART:20261229T100000Z
SUMMARY:Hello
END:VEVENT
END:VCALENDAR</C:calendar-data></D:prop></D:propstat></D:response></D:multistatus>"#;
        let blocks = extract_calendar_data_blocks(xml);
        assert_eq!(blocks.len(), 1);
        let evs = parse_ics(&blocks[0]);
        assert_eq!(evs[0].summary, "Hello");
    }
}
