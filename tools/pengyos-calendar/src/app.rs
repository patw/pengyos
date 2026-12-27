//! Libcosmic GUI for `pengyos-calendar` (Month grid, Agenda, New Event, and CalDAV Calendars).

use std::path::PathBuf;

use chrono::{Datelike, Local, NaiveDate, TimeZone, Timelike, Utc};
use cosmic::iced::alignment::Horizontal;
use cosmic::iced::Length;
use cosmic::prelude::*;
use cosmic::widget::settings::{item, section};
use cosmic::widget::{self, button, column, container, icon, nav_bar, row, text};

use crate::caldav::{delete_remote_event, push_event, sync_calendar};
use crate::ics::parse_ics;
use crate::store::{
    default_config_path, default_db_path, load_calendars, save_calendars, slug, use_24h_time,
    CalendarConfig, CalendarDb, Event,
};

const HOURS_12: [&str; 24] = [
    "12 AM", "1 AM", "2 AM", "3 AM", "4 AM", "5 AM", "6 AM", "7 AM", "8 AM", "9 AM", "10 AM",
    "11 AM", "12 PM", "1 PM", "2 PM", "3 PM", "4 PM", "5 PM", "6 PM", "7 PM", "8 PM", "9 PM",
    "10 PM", "11 PM",
];
const HOURS_24: [&str; 24] = [
    "00", "01", "02", "03", "04", "05", "06", "07", "08", "09", "10", "11", "12", "13", "14", "15",
    "16", "17", "18", "19", "20", "21", "22", "23",
];
const MINUTES: [&str; 4] = [":00", ":15", ":30", ":45"];

fn default_time_for_day(day: NaiveDate) -> (usize, usize, usize, usize) {
    let now = Local::now();
    if day == now.date_naive() {
        let sh = (now.hour() as usize + 1).min(23);
        if sh == 23 {
            (23, 0, 23, 3)
        } else {
            (sh, 0, sh + 1, 0)
        }
    } else {
        (9, 0, 10, 0)
    }
}

#[derive(Debug, Clone, Default)]
pub struct Flags {
    pub import_file: Option<PathBuf>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Page {
    Month,
    Agenda,
    Calendars,
}

#[derive(Debug, Clone)]
pub enum Message {
    PrevMonth,
    NextMonth,
    GoToday,
    SelectDay(NaiveDate),
    ToggleNewEvent,
    EvCalendar(usize),
    EvSummary(String),
    EvDate(String),
    EvAllDay(bool),
    EvStartHour(usize),
    EvStartMin(usize),
    EvEndHour(usize),
    EvEndMin(usize),
    EvLocation(String),
    EvNotes(String),
    SaveEvent,
    DeleteEvent(String),

    CalName(String),
    CalUrl(String),
    CalUser(String),
    CalSecret(String),
    AddCalendar,
    DeleteCalendar(String),

    SyncNow,
    SyncDone(Result<String, String>),
}

pub struct App {
    core: cosmic::Core,
    nav: nav_bar::Model,
    page: Page,

    year: i32,
    month: u32,
    selected_day: NaiveDate,
    use_24h: bool,

    calendars: Vec<CalendarConfig>,
    calendar_names: Vec<String>,
    month_events: Vec<Event>,
    upcoming_events: Vec<Event>,

    show_new_event: bool,
    ev_calendar_idx: usize,
    ev_summary: String,
    ev_date: String,
    ev_all_day: bool,
    ev_start_hour: usize,
    ev_start_min: usize,
    ev_end_hour: usize,
    ev_end_min: usize,
    ev_location: String,
    ev_notes: String,

    cal_name: String,
    cal_url: String,
    cal_user: String,
    cal_secret: String,

    busy: bool,
    error: Option<String>,
    note: Option<String>,
}

impl App {
    fn reload(&mut self) {
        self.use_24h = use_24h_time();
        self.calendars = load_calendars(&default_config_path()).unwrap_or_default();
        self.calendar_names = self.calendars.iter().map(|c| c.name.clone()).collect();
        if self.ev_calendar_idx >= self.calendars.len() {
            self.ev_calendar_idx = self
                .calendars
                .iter()
                .position(|c| c.caldav_url.is_some())
                .unwrap_or(0);
        }
        if let Ok(db) = CalendarDb::open(&default_db_path()) {
            let first = NaiveDate::from_ymd_opt(self.year, self.month, 1).unwrap();
            let (ny, nm) = if self.month == 12 {
                (self.year + 1, 1)
            } else {
                (self.year, self.month + 1)
            };
            let next_first = NaiveDate::from_ymd_opt(ny, nm, 1).unwrap();
            let s_ts = Local
                .from_local_datetime(&first.and_hms_opt(0, 0, 0).unwrap())
                .single()
                .map(|t| t.timestamp())
                .unwrap_or(0);
            let e_ts = Local
                .from_local_datetime(&next_first.and_hms_opt(0, 0, 0).unwrap())
                .single()
                .map(|t| t.timestamp())
                .unwrap_or(i64::MAX);
            self.month_events = db.range(s_ts, e_ts).unwrap_or_default();
            let now = Utc::now().timestamp();
            self.upcoming_events = db.range(now - 3600, now + 30 * 86400).unwrap_or_default();
        }
    }

    fn events_on_day(&self, day: NaiveDate) -> Vec<&Event> {
        let s = Local
            .from_local_datetime(&day.and_hms_opt(0, 0, 0).unwrap())
            .single()
            .map(|t| t.timestamp())
            .unwrap_or(0);
        let e = s + 86399;
        self.month_events
            .iter()
            .filter(|ev| ev.end_ts >= s && ev.start_ts <= e)
            .collect()
    }
}

impl cosmic::Application for App {
    type Executor = cosmic::executor::Default;
    type Flags = Flags;
    type Message = Message;
    const APP_ID: &'static str = crate::APP_ID;

    fn core(&self) -> &cosmic::Core {
        &self.core
    }

    fn core_mut(&mut self) -> &mut cosmic::Core {
        &mut self.core
    }

    fn nav_model(&self) -> Option<&nav_bar::Model> {
        Some(&self.nav)
    }

    fn on_nav_select(&mut self, id: nav_bar::Id) -> Task<cosmic::Action<Message>> {
        self.nav.activate(id);
        if let Some(p) = self.nav.data::<Page>(id) {
            self.page = *p;
        }
        Task::none()
    }

    fn header_center(&self) -> Vec<Element<'_, Message>> {
        vec![text::heading("Calendar").into()]
    }

    fn header_end(&self) -> Vec<Element<'_, Message>> {
        vec![
            button::suggested("+ New Event")
                .on_press(Message::ToggleNewEvent)
                .into(),
            button::standard(if self.busy { "Syncing…" } else { "Sync" })
                .on_press_maybe((!self.busy).then_some(Message::SyncNow))
                .into(),
        ]
    }

    fn init(core: cosmic::Core, flags: Flags) -> (Self, Task<cosmic::Action<Message>>) {
        let mut nav = nav_bar::Model::default();
        nav.insert()
            .text("Month")
            .icon(icon::from_name("x-office-calendar-symbolic"))
            .data(Page::Month)
            .activate();
        nav.insert()
            .text("Agenda")
            .icon(icon::from_name("view-list-symbolic"))
            .data(Page::Agenda);
        nav.insert()
            .text("Calendars")
            .icon(icon::from_name("emblem-synchronizing-symbolic"))
            .data(Page::Calendars);

        let today = Local::now().date_naive();
        let (sh, sm, eh, em) = default_time_for_day(today);
        let mut app = App {
            core,
            nav,
            page: Page::Month,
            year: today.year(),
            month: today.month(),
            selected_day: today,
            use_24h: use_24h_time(),
            calendars: Vec::new(),
            calendar_names: Vec::new(),
            month_events: Vec::new(),
            upcoming_events: Vec::new(),
            show_new_event: false,
            ev_calendar_idx: usize::MAX,
            ev_summary: String::new(),
            ev_date: today.format("%Y-%m-%d").to_string(),
            ev_all_day: false,
            ev_start_hour: sh,
            ev_start_min: sm,
            ev_end_hour: eh,
            ev_end_min: em,
            ev_location: String::new(),
            ev_notes: String::new(),
            cal_name: String::new(),
            cal_url: String::new(),
            cal_user: String::new(),
            cal_secret: String::new(),
            busy: false,
            error: None,
            note: None,
        };

        if let Some(ref p) = flags.import_file {
            if let Ok(raw) = std::fs::read_to_string(p) {
                let parsed = parse_ics(&raw);
                if let Ok(db) = CalendarDb::open(&default_db_path()) {
                    for e in &parsed {
                        let _ = db.upsert_event(&Event {
                            uid: e.uid.clone(),
                            calendar_id: "personal".into(),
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
                    app.note = Some(format!("Imported {} event(s) from {}.", parsed.len(), p.display()));
                }
            }
        }

        app.reload();
        let title = match app.core.main_window_id() {
            Some(id) => app.set_window_title("Calendar".into(), id),
            None => Task::none(),
        };
        (app, title)
    }

    fn update(&mut self, msg: Message) -> Task<cosmic::Action<Message>> {
        match msg {
            Message::PrevMonth => {
                if self.month == 1 {
                    self.year -= 1;
                    self.month = 12;
                } else {
                    self.month -= 1;
                }
                self.reload();
            }
            Message::NextMonth => {
                if self.month == 12 {
                    self.year += 1;
                    self.month = 1;
                } else {
                    self.month += 1;
                }
                self.reload();
            }
            Message::GoToday => {
                let today = Local::now().date_naive();
                self.year = today.year();
                self.month = today.month();
                self.selected_day = today;
                self.ev_date = today.format("%Y-%m-%d").to_string();
                let (sh, sm, eh, em) = default_time_for_day(today);
                self.ev_start_hour = sh;
                self.ev_start_min = sm;
                self.ev_end_hour = eh;
                self.ev_end_min = em;
                self.reload();
            }
            Message::SelectDay(d) => {
                self.selected_day = d;
                self.ev_date = d.format("%Y-%m-%d").to_string();
                let (sh, sm, eh, em) = default_time_for_day(d);
                self.ev_start_hour = sh;
                self.ev_start_min = sm;
                self.ev_end_hour = eh;
                self.ev_end_min = em;
            }
            Message::ToggleNewEvent => {
                self.show_new_event = !self.show_new_event;
                if self.show_new_event {
                    self.ev_date = self.selected_day.format("%Y-%m-%d").to_string();
                    let (sh, sm, eh, em) = default_time_for_day(self.selected_day);
                    self.ev_start_hour = sh;
                    self.ev_start_min = sm;
                    self.ev_end_hour = eh;
                    self.ev_end_min = em;
                }
                self.error = None;
            }
            Message::EvCalendar(i) => self.ev_calendar_idx = i,
            Message::EvSummary(v) => self.ev_summary = v,
            Message::EvDate(v) => self.ev_date = v,
            Message::EvAllDay(on) => self.ev_all_day = on,
            Message::EvStartHour(h) => {
                self.ev_start_hour = h.min(23);
                let s_mins = self.ev_start_hour * 60 + self.ev_start_min * 15;
                let e_mins = self.ev_end_hour * 60 + self.ev_end_min * 15;
                if e_mins <= s_mins {
                    let next = (s_mins + 60).min(23 * 60 + 45);
                    self.ev_end_hour = next / 60;
                    self.ev_end_min = (next % 60) / 15;
                }
            }
            Message::EvStartMin(m) => {
                self.ev_start_min = m.min(3);
                let s_mins = self.ev_start_hour * 60 + self.ev_start_min * 15;
                let e_mins = self.ev_end_hour * 60 + self.ev_end_min * 15;
                if e_mins <= s_mins {
                    let next = (s_mins + 60).min(23 * 60 + 45);
                    self.ev_end_hour = next / 60;
                    self.ev_end_min = (next % 60) / 15;
                }
            }
            Message::EvEndHour(h) => self.ev_end_hour = h.min(23),
            Message::EvEndMin(m) => self.ev_end_min = m.min(3),
            Message::EvLocation(v) => self.ev_location = v,
            Message::EvNotes(v) => self.ev_notes = v,
            Message::SaveEvent => {
                if self.ev_summary.trim().is_empty() {
                    self.error = Some("Enter an event title.".into());
                    return Task::none();
                }
                let date = match NaiveDate::parse_from_str(self.ev_date.trim(), "%Y-%m-%d") {
                    Ok(d) => d,
                    Err(_) => {
                        self.error = Some("Enter a valid date (YYYY-MM-DD).".into());
                        return Task::none();
                    }
                };
                let (start_ts, end_ts) = if self.ev_all_day {
                    let s = Local
                        .from_local_datetime(&date.and_hms_opt(0, 0, 0).unwrap())
                        .single()
                        .map(|t| t.timestamp())
                        .unwrap_or(0);
                    (s, s + 86400)
                } else {
                    let sh = self.ev_start_hour as u32;
                    let sm = (self.ev_start_min * 15) as u32;
                    let eh = self.ev_end_hour as u32;
                    let em = (self.ev_end_min * 15) as u32;
                    let s_dt = date.and_hms_opt(sh, sm, 0).unwrap();
                    let e_dt = date.and_hms_opt(eh, em, 0).unwrap();
                    let s = Local
                        .from_local_datetime(&s_dt)
                        .single()
                        .map(|t| t.timestamp())
                        .unwrap_or(0);
                    let mut e = Local
                        .from_local_datetime(&e_dt)
                        .single()
                        .map(|t| t.timestamp())
                        .unwrap_or(s + 3600);
                    if e <= s {
                        // End time earlier than start -> wrap to next day (e.g. 11 PM to 1 AM).
                        e += 86400;
                    }
                    (s, e)
                };
                let cal = self.calendars.get(self.ev_calendar_idx).cloned();
                let cal_id = cal
                    .as_ref()
                    .map(|c| c.id.clone())
                    .unwrap_or_else(|| "personal".into());
                let ev = Event {
                    uid: format!("pengyos-{}-{}", Utc::now().timestamp_millis(), std::process::id()),
                    calendar_id: cal_id,
                    summary: self.ev_summary.trim().to_string(),
                    location: self.ev_location.trim().to_string(),
                    description: self.ev_notes.trim().to_string(),
                    start_ts,
                    end_ts,
                    all_day: self.ev_all_day,
                    reminder_mins: 15,
                    notified: false,
                };
                if let Ok(db) = CalendarDb::open(&default_db_path()) {
                    if let Err(e) = db.upsert_event(&ev) {
                        self.error = Some(e);
                        return Task::none();
                    }
                }
                self.ev_summary.clear();
                self.ev_location.clear();
                self.ev_notes.clear();
                self.show_new_event = false;
                self.error = None;
                if let Some(cal) = cal.filter(|c| c.caldav_url.is_some()) {
                    self.busy = true;
                    let summary = ev.summary.clone();
                    return cosmic::task::future(async move {
                        let res = std::thread::spawn(move || {
                            push_event(&cal, &ev)?;
                            Ok(format!("Added {summary} and pushed to {}.", cal.name))
                        })
                        .join()
                        .unwrap_or(Err("CalDAV upload crashed".into()));
                        Message::SyncDone(res)
                    });
                }
                self.note = Some(format!("Added {}.", ev.summary));
                self.reload();
            }
            Message::DeleteEvent(uid) => {
                let cal = CalendarDb::open(&default_db_path())
                    .ok()
                    .and_then(|db| db.get_event(&uid).ok().flatten())
                    .and_then(|ev| self.calendars.iter().find(|c| c.id == ev.calendar_id).cloned())
                    .filter(|c| c.caldav_url.is_some());
                if let Some(cal) = cal {
                    self.busy = true;
                    self.error = None;
                    self.note = None;
                    return cosmic::task::future(async move {
                        let res = std::thread::spawn(move || {
                            delete_remote_event(&cal, &uid)?;
                            let db = CalendarDb::open(&default_db_path())?;
                            let _ = db.delete_event(&uid)?;
                            Ok(format!("Deleted event from {}.", cal.name))
                        })
                        .join()
                        .unwrap_or(Err("CalDAV delete crashed".into()));
                        Message::SyncDone(res)
                    });
                }
                if let Ok(db) = CalendarDb::open(&default_db_path()) {
                    let _ = db.delete_event(&uid);
                }
                self.reload();
            }
            Message::CalName(v) => self.cal_name = v,
            Message::CalUrl(v) => self.cal_url = v,
            Message::CalUser(v) => self.cal_user = v,
            Message::CalSecret(v) => self.cal_secret = v,
            Message::AddCalendar => {
                if self.cal_name.trim().is_empty() {
                    self.error = Some("Enter a calendar name.".into());
                    return Task::none();
                }
                let id = slug(&self.cal_name);
                self.calendars.retain(|c| c.id != id);
                self.calendars.push(CalendarConfig {
                    id,
                    name: self.cal_name.trim().to_string(),
                    color: "#3584e4".into(),
                    caldav_url: (!self.cal_url.trim().is_empty()).then(|| self.cal_url.trim().to_string()),
                    username: self.cal_user.trim().to_string(),
                    secret_key: (!self.cal_secret.trim().is_empty()).then(|| self.cal_secret.trim().to_string()),
                });
                let _ = save_calendars(&default_config_path(), &self.calendars);
                self.cal_name.clear();
                self.cal_url.clear();
                self.cal_user.clear();
                self.cal_secret.clear();
                self.note = Some("Calendar saved.".into());
            }
            Message::DeleteCalendar(id) => {
                if self.calendars.len() > 1 {
                    self.calendars.retain(|c| c.id != id);
                    let _ = save_calendars(&default_config_path(), &self.calendars);
                }
            }
            Message::SyncNow => {
                self.busy = true;
                self.error = None;
                self.note = None;
                let cals = self.calendars.clone();
                return cosmic::task::future(async move {
                    let res = std::thread::spawn(move || {
                        let db = CalendarDb::open(&default_db_path())?;
                        let mut total = 0usize;
                        for c in &cals {
                            if c.caldav_url.is_some() {
                                total += sync_calendar(&db, c)?;
                            }
                        }
                        Ok(format!("Synced {total} CalDAV event(s)."))
                    })
                    .join()
                    .unwrap_or(Err("Sync crashed".into()));
                    Message::SyncDone(res)
                });
            }
            Message::SyncDone(res) => {
                self.busy = false;
                match res {
                    Ok(msg) => self.note = Some(msg),
                    Err(e) => self.error = Some(e),
                }
                self.reload();
            }
        }
        Task::none()
    }

    fn view(&self) -> Element<'_, Message> {
        let spacing = cosmic::theme::spacing();
        let mut body: Vec<Element<'_, Message>> = Vec::new();
        if let Some(e) = &self.error {
            body.push(text::body(e.clone()).class(cosmic::theme::Text::Accent).into());
        }
        if let Some(n) = &self.note {
            body.push(text::body(n.clone()).into());
        }
        if self.show_new_event {
            body.push(self.view_new_event());
        }
        match self.page {
            Page::Month => body.extend(self.view_month()),
            Page::Agenda => body.extend(self.view_agenda()),
            Page::Calendars => body.extend(self.view_calendars()),
        }
        let content = column::with_children(body)
            .spacing(spacing.space_m)
            .max_width(780);
        container(widget::scrollable(content))
            .width(Length::Fill)
            .height(Length::Fill)
            .padding(spacing.space_m)
            .align_x(Horizontal::Center)
            .into()
    }
}

impl App {
    fn view_new_event(&self) -> Element<'_, Message> {
        let spacing = cosmic::theme::spacing();
        let mut fields: Vec<Element<'_, Message>> = vec![
            widget::text_input("Event title", &self.ev_summary)
                .on_input(Message::EvSummary)
                .into(),
        ];

        let mut date_row: Vec<Element<'_, Message>> = vec![
            text::caption("Date:").into(),
            widget::text_input("YYYY-MM-DD", &self.ev_date)
                .on_input(Message::EvDate)
                .width(Length::FillPortion(2))
                .into(),
            text::caption("All day:").into(),
            widget::toggler(self.ev_all_day)
                .on_toggle(Message::EvAllDay)
                .into(),
        ];
        if !self.calendar_names.is_empty() {
            date_row.push(text::caption("Calendar:").into());
            date_row.push(
                widget::dropdown(
                    &self.calendar_names,
                    Some(self.ev_calendar_idx.min(self.calendar_names.len() - 1)),
                    Message::EvCalendar,
                )
                .into(),
            );
        }
        fields.push(row::with_children(date_row).spacing(spacing.space_xs).into());

        if !self.ev_all_day {
            let hours = if self.use_24h { &HOURS_24 } else { &HOURS_12 };
            let time_row = row::with_children([
                text::caption("Start:").into(),
                widget::dropdown(hours, Some(self.ev_start_hour), Message::EvStartHour).into(),
                widget::dropdown(&MINUTES, Some(self.ev_start_min), Message::EvStartMin).into(),
                text::caption("End:").into(),
                widget::dropdown(hours, Some(self.ev_end_hour), Message::EvEndHour).into(),
                widget::dropdown(&MINUTES, Some(self.ev_end_min), Message::EvEndMin).into(),
            ])
            .spacing(spacing.space_xs);
            fields.push(time_row.into());
        }

        fields.extend([
            widget::text_input("Location (optional)", &self.ev_location)
                .on_input(Message::EvLocation)
                .into(),
            widget::text_input("Notes (optional)", &self.ev_notes)
                .on_input(Message::EvNotes)
                .on_submit(|_| Message::SaveEvent)
                .into(),
            row::with_children([
                button::suggested("Save Event")
                    .on_press_maybe((!self.busy).then_some(Message::SaveEvent))
                    .into(),
                button::standard("Cancel")
                    .on_press(Message::ToggleNewEvent)
                    .into(),
            ])
            .spacing(spacing.space_xs)
            .into(),
        ]);

        section()
            .title("New Event")
            .add(column::with_children(fields).spacing(spacing.space_xs))
            .into()
    }

    fn view_month(&self) -> Vec<Element<'_, Message>> {
        let spacing = cosmic::theme::spacing();
        let first = NaiveDate::from_ymd_opt(self.year, self.month, 1).unwrap();
        let header = row::with_children([
            button::standard("◀").on_press(Message::PrevMonth).into(),
            button::standard("Today").on_press(Message::GoToday).into(),
            button::standard("▶").on_press(Message::NextMonth).into(),
            text::title3(first.format("%B %Y").to_string()).into(),
        ])
        .spacing(spacing.space_s);

        let weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];
        let mut grid = vec![row::with_children(
            weekdays
                .iter()
                .map(|w| {
                    container(text::caption(*w))
                        .width(Length::Fill)
                        .center_x(Length::Fill)
                        .into()
                })
                .collect::<Vec<_>>(),
        )
        .spacing(4)
        .into()];

        let pad = first.weekday().num_days_from_sunday() as usize;
        let days_in_month = if self.month == 12 {
            NaiveDate::from_ymd_opt(self.year + 1, 1, 1)
        } else {
            NaiveDate::from_ymd_opt(self.year, self.month + 1, 1)
        }
        .unwrap()
        .signed_duration_since(first)
        .num_days() as u32;

        let mut week: Vec<Element<'_, Message>> = Vec::new();
        for _ in 0..pad {
            week.push(widget::Space::new().width(Length::Fill).into());
        }
        for d in 1..=days_in_month {
            let date = NaiveDate::from_ymd_opt(self.year, self.month, d).unwrap();
            let count = self.events_on_day(date).len();
            let label = if count > 0 {
                format!("{d} •{count}")
            } else {
                format!("{d}")
            };
            let btn = if date == self.selected_day {
                button::suggested(label)
            } else {
                button::standard(label)
            }
            .width(Length::Fill)
            .on_press(Message::SelectDay(date));
            week.push(btn.into());
            if week.len() == 7 {
                grid.push(row::with_children(std::mem::take(&mut week)).spacing(4).into());
            }
        }
        if !week.is_empty() {
            while week.len() < 7 {
                week.push(widget::Space::new().width(Length::Fill).into());
            }
            grid.push(row::with_children(week).spacing(4).into());
        }

        let mut day_sec = section().title(format!("Events on {}", self.selected_day.format("%A, %b %d")));
        let day_evs = self.events_on_day(self.selected_day);
        if day_evs.is_empty() {
            day_sec = day_sec.add(text::caption("No events scheduled for this day."));
        } else {
            for ev in day_evs {
                let mut desc = ev.time_range_str();
                if !ev.location.is_empty() {
                    desc.push_str(&format!(" · {}", ev.location));
                }
                day_sec = day_sec.add(
                    item::builder(ev.summary.clone())
                        .description(desc)
                        .control(
                            button::destructive("Delete")
                                .on_press(Message::DeleteEvent(ev.uid.clone())),
                        ),
                );
            }
        }

        vec![
            header.into(),
            column::with_children(grid).spacing(4).into(),
            day_sec.into(),
        ]
    }

    fn view_agenda(&self) -> Vec<Element<'_, Message>> {
        let mut sec = section().title("Upcoming (Next 30 Days)");
        if self.upcoming_events.is_empty() {
            sec = sec.add(text::caption("No upcoming events."));
        } else {
            for ev in &self.upcoming_events {
                let mut desc = ev.start_local_str();
                if !ev.location.is_empty() {
                    desc.push_str(&format!(" · {}", ev.location));
                }
                sec = sec.add(
                    item::builder(ev.summary.clone())
                        .description(desc)
                        .control(
                            button::destructive("Delete")
                                .on_press(Message::DeleteEvent(ev.uid.clone())),
                        ),
                );
            }
        }
        vec![sec.into()]
    }

    fn view_calendars(&self) -> Vec<Element<'_, Message>> {
        let spacing = cosmic::theme::spacing();
        let mut list_sec = section().title("Configured Calendars");
        for c in &self.calendars {
            let desc = c
                .caldav_url
                .as_deref()
                .unwrap_or("Local calendar (stored on this computer)");
            list_sec = list_sec.add(
                item::builder(c.name.clone())
                    .description(desc)
                    .control(
                        button::destructive("Remove")
                            .on_press_maybe((self.calendars.len() > 1).then(|| Message::DeleteCalendar(c.id.clone()))),
                    ),
            );
        }

        let add_sec = section().title("Add Local or CalDAV Calendar").add(
            column::with_children([
                widget::text_input("Calendar name (e.g. Work)", &self.cal_name)
                    .on_input(Message::CalName)
                    .into(),
                widget::text_input("CalDAV URL (optional — leave blank for local)", &self.cal_url)
                    .on_input(Message::CalUrl)
                    .into(),
                row::with_children([
                    widget::text_input("CalDAV Username", &self.cal_user)
                        .on_input(Message::CalUser)
                        .width(Length::FillPortion(2))
                        .into(),
                    widget::text_input("Pengy Secrets entry name", &self.cal_secret)
                        .on_input(Message::CalSecret)
                        .width(Length::FillPortion(2))
                        .into(),
                ])
                .spacing(spacing.space_xs)
                .into(),
                row::with_children([button::suggested("Add Calendar")
                    .on_press(Message::AddCalendar)
                    .into()])
                .into(),
            ])
            .spacing(spacing.space_xs),
        );

        vec![list_sec.into(), add_sec.into()]
    }
}
