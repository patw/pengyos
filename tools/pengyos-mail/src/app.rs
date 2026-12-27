//! 3-pane Libcosmic GUI for `pengyos-mail` (Inbox/Unread/Sent/Accounts,
//! searchable message list, reader with Reply & Open-in-Waddle, and Compose).

use std::process::{Command, Stdio};

use cosmic::iced::alignment::Horizontal;
use cosmic::iced::widget::text::Wrapping;
use cosmic::iced::Length;
use cosmic::prelude::*;
use cosmic::widget::settings::{item, section};
use cosmic::widget::{self, button, column, container, divider, icon, nav_bar, row, text};

use crate::net::{send_message, sync_account};
use crate::store::{
    default_config_path, default_db_path, load_accounts, save_accounts, slug, Account, MailDb,
    Message as MailMsg,
};

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Page {
    Inbox,
    Unread,
    Sent,
    Compose,
    Accounts,
}

#[derive(Debug, Clone)]
pub enum Message {
    Search(String),
    SelectMessage(i64),
    ToggleUnread(i64, bool),
    DeleteMessage(i64),
    OpenHtmlInWaddle(i64),
    ReplyTo(i64),

    // Compose
    ComposeTo(String),
    ComposeSubject(String),
    ComposeBody(String),
    SendMail,

    // Accounts
    AccName(String),
    AccEmail(String),
    AccImap(String),
    AccSmtp(String),
    AccUser(String),
    AccSecret(String),
    AddAccount,
    RemoveAccount(String),

    SyncNow,
    BgDone(Result<String, String>),
}

pub struct App {
    core: cosmic::Core,
    nav: nav_bar::Model,
    page: Page,

    accounts: Vec<Account>,
    messages: Vec<MailMsg>,
    selected_id: Option<i64>,
    search: String,

    compose_to: String,
    compose_subject: String,
    compose_body: String,

    acc_name: String,
    acc_email: String,
    acc_imap: String,
    acc_smtp: String,
    acc_user: String,
    acc_secret: String,

    busy: bool,
    error: Option<String>,
    note: Option<String>,
}

impl App {
    fn reload(&mut self) {
        self.accounts = load_accounts(&default_config_path()).unwrap_or_default();
        if let Ok(db) = MailDb::open(&default_db_path()) {
            self.messages = if !self.search.trim().is_empty() {
                db.search(&self.search, 100).unwrap_or_default()
            } else {
                match self.page {
                    Page::Inbox => db.list(Some("INBOX"), false, 100).unwrap_or_default(),
                    Page::Unread => db.list(None, true, 100).unwrap_or_default(),
                    Page::Sent => db.list(Some("Sent"), false, 100).unwrap_or_default(),
                    _ => Vec::new(),
                }
            };
        }
    }
}

impl cosmic::Application for App {
    type Executor = cosmic::executor::Default;
    type Flags = ();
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
            self.selected_id = None;
            self.reload();
        }
        Task::none()
    }

    fn header_center(&self) -> Vec<Element<'_, Message>> {
        vec![text::heading("Mail").into()]
    }

    fn header_end(&self) -> Vec<Element<'_, Message>> {
        vec![button::standard(if self.busy { "Syncing…" } else { "Sync" })
            .on_press_maybe((!self.busy && !self.accounts.is_empty()).then_some(Message::SyncNow))
            .into()]
    }

    fn init(core: cosmic::Core, _flags: ()) -> (Self, Task<cosmic::Action<Message>>) {
        let mut nav = nav_bar::Model::default();
        nav.insert()
            .text("Inbox")
            .icon(icon::from_name("mail-inbox-symbolic"))
            .data(Page::Inbox)
            .activate();
        nav.insert()
            .text("Unread")
            .icon(icon::from_name("mail-unread-symbolic"))
            .data(Page::Unread);
        nav.insert()
            .text("Sent")
            .icon(icon::from_name("mail-send-symbolic"))
            .data(Page::Sent);
        nav.insert()
            .text("Compose")
            .icon(icon::from_name("mail-message-new-symbolic"))
            .data(Page::Compose);
        nav.insert()
            .text("Accounts")
            .icon(icon::from_name("emblem-system-symbolic"))
            .data(Page::Accounts);

        let mut app = App {
            core,
            nav,
            page: Page::Inbox,
            accounts: Vec::new(),
            messages: Vec::new(),
            selected_id: None,
            search: String::new(),
            compose_to: String::new(),
            compose_subject: String::new(),
            compose_body: String::new(),
            acc_name: String::new(),
            acc_email: String::new(),
            acc_imap: String::new(),
            acc_smtp: String::new(),
            acc_user: String::new(),
            acc_secret: String::new(),
            busy: false,
            error: None,
            note: None,
        };
        app.reload();
        let title = match app.core.main_window_id() {
            Some(id) => app.set_window_title("Mail".into(), id),
            None => Task::none(),
        };
        (app, title)
    }

    fn update(&mut self, msg: Message) -> Task<cosmic::Action<Message>> {
        match msg {
            Message::Search(q) => {
                self.search = q;
                self.reload();
            }
            Message::SelectMessage(id) => {
                self.selected_id = Some(id);
                if let Ok(db) = MailDb::open(&default_db_path()) {
                    let _ = db.set_unread(id, false);
                }
                self.reload();
            }
            Message::ToggleUnread(id, unread) => {
                if let Ok(db) = MailDb::open(&default_db_path()) {
                    let _ = db.set_unread(id, unread);
                }
                self.reload();
            }
            Message::DeleteMessage(id) => {
                if let Ok(db) = MailDb::open(&default_db_path()) {
                    let _ = db.delete(id);
                }
                if self.selected_id == Some(id) {
                    self.selected_id = None;
                }
                self.reload();
            }
            Message::OpenHtmlInWaddle(id) => {
                if let Some(m) = self.messages.iter().find(|m| m.id == id) {
                    if !m.body_html.is_empty() {
                        let tmp = std::env::temp_dir().join(format!("pengyos-mail-{id}.html"));
                        if std::fs::write(&tmp, &m.body_html).is_ok() {
                            let _ = Command::new("waddle")
                                .arg(&tmp)
                                .stdin(Stdio::null())
                                .stdout(Stdio::null())
                                .stderr(Stdio::null())
                                .spawn();
                        }
                    }
                }
            }
            Message::ReplyTo(id) => {
                if let Some(m) = self.messages.iter().find(|m| m.id == id).cloned() {
                    let orig_body = m.display_body();
                    self.compose_to = m.from_addr;
                    self.compose_subject = if m.subject.to_ascii_lowercase().starts_with("re:") {
                        m.subject
                    } else {
                        format!("Re: {}", m.subject)
                    };
                    self.compose_body = format!("\n\n--- Original message ---\n{orig_body}");
                    self.page = Page::Compose;
                }
            }
            Message::ComposeTo(v) => self.compose_to = v,
            Message::ComposeSubject(v) => self.compose_subject = v,
            Message::ComposeBody(v) => self.compose_body = v,
            Message::SendMail => {
                let Some(acc) = self.accounts.first().cloned() else {
                    self.error = Some("Add an IMAP/SMTP account under Accounts first.".into());
                    return Task::none();
                };
                let to = self.compose_to.trim().to_string();
                let subject = self.compose_subject.trim().to_string();
                let body = self.compose_body.clone();
                if to.is_empty() || subject.is_empty() {
                    self.error = Some("Enter both To and Subject.".into());
                    return Task::none();
                }
                self.busy = true;
                self.error = None;
                self.note = None;
                return cosmic::task::future(async move {
                    let res = std::thread::spawn(move || {
                        let db = MailDb::open(&default_db_path())?;
                        send_message(&db, &acc, &to, &subject, &body)?;
                        Ok(format!("Sent to {to}."))
                    })
                    .join()
                    .unwrap_or(Err("Send crashed".into()));
                    Message::BgDone(res)
                });
            }
            Message::AccName(v) => self.acc_name = v,
            Message::AccEmail(v) => self.acc_email = v,
            Message::AccImap(v) => self.acc_imap = v,
            Message::AccSmtp(v) => self.acc_smtp = v,
            Message::AccUser(v) => self.acc_user = v,
            Message::AccSecret(v) => self.acc_secret = v,
            Message::AddAccount => {
                if self.acc_email.trim().is_empty()
                    || self.acc_imap.trim().is_empty()
                    || self.acc_smtp.trim().is_empty()
                    || self.acc_secret.trim().is_empty()
                {
                    self.error = Some("Fill in Email, IMAP host, SMTP host, and Pengy Secrets entry.".into());
                    return Task::none();
                }
                let name = if self.acc_name.trim().is_empty() {
                    self.acc_email.trim().to_string()
                } else {
                    self.acc_name.trim().to_string()
                };
                let user = if self.acc_user.trim().is_empty() {
                    self.acc_email.trim().to_string()
                } else {
                    self.acc_user.trim().to_string()
                };
                let id = slug(&name);
                self.accounts.retain(|a| a.id != id);
                self.accounts.push(Account {
                    id,
                    name,
                    email: self.acc_email.trim().to_string(),
                    imap_host: self.acc_imap.trim().to_string(),
                    imap_port: 993,
                    smtp_host: self.acc_smtp.trim().to_string(),
                    smtp_port: 587,
                    username: user,
                    secret_key: self.acc_secret.trim().to_string(),
                });
                let _ = save_accounts(&default_config_path(), &self.accounts);
                self.acc_name.clear();
                self.acc_email.clear();
                self.acc_imap.clear();
                self.acc_smtp.clear();
                self.acc_user.clear();
                self.acc_secret.clear();
                self.error = None;
                self.note = Some("Account saved. Click Sync to fetch your inbox.".into());
            }
            Message::RemoveAccount(id) => {
                self.accounts.retain(|a| a.id != id);
                let _ = save_accounts(&default_config_path(), &self.accounts);
            }
            Message::SyncNow => {
                self.busy = true;
                self.error = None;
                self.note = None;
                let accounts = self.accounts.clone();
                return cosmic::task::future(async move {
                    let res = std::thread::spawn(move || {
                        let db = MailDb::open(&default_db_path())?;
                        let mut total = 0usize;
                        let mut new_unread = 0usize;
                        for acc in &accounts {
                            let (f, n) = sync_account(&db, acc, false)?;
                            total += f;
                            new_unread += n;
                        }
                        Ok(format!("Synced {total} message(s) ({new_unread} new)."))
                    })
                    .join()
                    .unwrap_or(Err("Sync crashed".into()));
                    Message::BgDone(res)
                });
            }
            Message::BgDone(res) => {
                self.busy = false;
                match res {
                    Ok(msg) => {
                        if msg.starts_with("Sent to ") {
                            self.compose_to.clear();
                            self.compose_subject.clear();
                            self.compose_body.clear();
                            self.page = Page::Sent;
                        }
                        self.note = Some(msg);
                    }
                    Err(e) => self.error = Some(e),
                }
                self.reload();
            }
        }
        Task::none()
    }

    fn view(&self) -> Element<'_, Message> {
        let spacing = cosmic::theme::spacing();
        let mut top: Vec<Element<'_, Message>> = Vec::new();
        if let Some(e) = &self.error {
            top.push(text::body(e.clone()).class(cosmic::theme::Text::Accent).into());
        }
        if let Some(n) = &self.note {
            top.push(text::body(n.clone()).into());
        }
        let body: Element<'_, Message> = match self.page {
            Page::Inbox | Page::Unread | Page::Sent => self.view_mailbox(),
            Page::Compose => self.view_compose(),
            Page::Accounts => self.view_accounts(),
        };
        top.push(body);
        container(column::with_children(top).spacing(spacing.space_s))
            .width(Length::Fill)
            .height(Length::Fill)
            .padding(spacing.space_m)
            .into()
    }
}

impl App {
    fn view_mailbox(&self) -> Element<'_, Message> {
        let spacing = cosmic::theme::spacing();
        let search_bar = widget::text_input("Search mail…", &self.search).on_input(Message::Search);
        let mut rows: Vec<Element<'_, Message>> = Vec::new();
        if self.messages.is_empty() {
            rows.push(
                text::caption(if self.accounts.is_empty() {
                    "No accounts configured yet. Open Accounts to add an IMAP/SMTP mailbox."
                } else {
                    "No messages here. Click Sync to fetch mail."
                })
                .into(),
            );
        } else {
            for m in &self.messages {
                let selected = self.selected_id == Some(m.id);
                let sender = clean_sender(&m.from_addr);
                let short_date = short_date_label(&m.date_str);
                let subject_line = truncate_line(&m.subject, 88);
                let sender_line = if m.unread {
                    format!("● {}", truncate_line(&sender, 34))
                } else {
                    truncate_line(&sender, 36)
                };

                let header_row = row::with_children([
                    text::body(sender_line).width(Length::Fill).into(),
                    text::caption(short_date).into(),
                ])
                .spacing(spacing.space_xs);

                let card = column::with_children([
                    header_row.into(),
                    text::caption(subject_line)
                        .wrapping(Wrapping::WordOrGlyph)
                        .into(),
                ])
                .spacing(2)
                .width(Length::Fill);

                let btn_class = if selected {
                    cosmic::theme::Button::Custom {
                        active: Box::new(|_, theme| {
                            let c = theme.cosmic();
                            let mut s = button::Style::new();
                            s.background = Some(cosmic::iced::Background::Color(c.accent_color().into()));
                            s.text_color = Some(c.on_accent_color().into());
                            s.border_radius = [8.0; 4].into();
                            s
                        }),
                        disabled: Box::new(|theme| {
                            let c = theme.cosmic();
                            let mut s = button::Style::new();
                            s.background = Some(cosmic::iced::Background::Color(c.accent_color().into()));
                            s.text_color = Some(c.on_accent_color().into());
                            s.border_radius = [8.0; 4].into();
                            s
                        }),
                        hovered: Box::new(|_, theme| {
                            let c = theme.cosmic();
                            let mut s = button::Style::new();
                            s.background = Some(cosmic::iced::Background::Color(c.accent_color().into()));
                            s.text_color = Some(c.on_accent_color().into());
                            s.border_radius = [8.0; 4].into();
                            s
                        }),
                        pressed: Box::new(|_, theme| {
                            let c = theme.cosmic();
                            let mut s = button::Style::new();
                            s.background = Some(cosmic::iced::Background::Color(c.accent_color().into()));
                            s.text_color = Some(c.on_accent_color().into());
                            s.border_radius = [8.0; 4].into();
                            s
                        }),
                    }
                } else {
                    cosmic::theme::Button::ListItem([8.0; 4])
                };

                let btn = button::custom(container(card).padding([8, 10]).width(Length::Fill))
                    .class(btn_class)
                    .padding(0)
                    .width(Length::Fill)
                    .on_press(Message::SelectMessage(m.id));
                rows.push(btn.into());
            }
        }
        let list_pane = column::with_children([
            search_bar.into(),
            widget::scrollable(
                column::with_children(rows)
                    .spacing(4)
                    .padding([0, spacing.space_xs, 0, 0]),
            )
            .height(Length::Fill)
            .into(),
        ])
        .spacing(spacing.space_xs)
        .width(Length::FillPortion(2));

        let reader_pane: Element<'_, Message> =
            if let Some(m) = self.selected_id.and_then(|id| self.messages.iter().find(|x| x.id == id)) {
                let mut actions: Vec<Element<'_, Message>> = vec![
                    button::suggested("Reply")
                        .on_press(Message::ReplyTo(m.id))
                        .into(),
                    button::standard(if m.unread { "Mark Read" } else { "Mark Unread" })
                        .on_press(Message::ToggleUnread(m.id, !m.unread))
                        .into(),
                ];
                if !m.body_html.is_empty() {
                    actions.push(
                        button::standard("Open HTML in Waddle")
                            .on_press(Message::OpenHtmlInWaddle(m.id))
                            .into(),
                    );
                }
                actions.push(
                    button::destructive("Delete")
                        .on_press(Message::DeleteMessage(m.id))
                        .into(),
                );
                container(
                    column::with_children([
                        text::title3(m.subject.clone())
                            .wrapping(Wrapping::WordOrGlyph)
                            .into(),
                        text::caption(format!("From: {}  ·  {}", m.from_addr, m.date_str))
                            .wrapping(Wrapping::WordOrGlyph)
                            .into(),
                        row::with_children(actions).spacing(spacing.space_xs).into(),
                        divider::horizontal::default().into(),
                        widget::scrollable(
                            container(
                                text::body(m.display_body())
                                    .wrapping(Wrapping::WordOrGlyph)
                                    .width(Length::Fill),
                            )
                            .padding([0, spacing.space_s, 0, 0])
                            .width(Length::Fill),
                        )
                        .height(Length::Fill)
                        .into(),
                    ])
                    .spacing(spacing.space_s),
                )
                .padding(spacing.space_s)
                .width(Length::FillPortion(3))
                .height(Length::Fill)
                .into()
            } else {
                container(text::caption("Select a message to read."))
                    .width(Length::FillPortion(3))
                    .height(Length::Fill)
                    .center_x(Length::Fill)
                    .center_y(Length::Fill)
                    .into()
            };

        row::with_children([list_pane.into(), reader_pane])
            .spacing(spacing.space_m)
            .height(Length::Fill)
            .into()
    }

    fn view_compose(&self) -> Element<'_, Message> {
        let spacing = cosmic::theme::spacing();
        container(
            section().title("New Message").add(
                column::with_children([
                    widget::text_input("To (recipient@example.com)", &self.compose_to)
                        .on_input(Message::ComposeTo)
                        .into(),
                    widget::text_input("Subject", &self.compose_subject)
                        .on_input(Message::ComposeSubject)
                        .into(),
                    widget::text_input("Message body…", &self.compose_body)
                        .on_input(Message::ComposeBody)
                        .into(),
                    row::with_children([button::suggested(if self.busy { "Sending…" } else { "Send" })
                        .on_press_maybe((!self.busy).then_some(Message::SendMail))
                        .into()])
                    .into(),
                ])
                .spacing(spacing.space_xs),
            ),
        )
        .max_width(720)
        .align_x(Horizontal::Center)
        .into()
    }

    fn view_accounts(&self) -> Element<'_, Message> {
        let spacing = cosmic::theme::spacing();
        let mut list_sec = section().title("Configured Accounts");
        if self.accounts.is_empty() {
            list_sec = list_sec.add(text::caption("No IMAP/SMTP accounts configured yet."));
        } else {
            for a in &self.accounts {
                list_sec = list_sec.add(
                    item::builder(a.name.clone())
                        .description(format!(
                            "{} · IMAP {}:{} · SMTP {}:{} · Secret: {}",
                            a.email, a.imap_host, a.imap_port, a.smtp_host, a.smtp_port, a.secret_key
                        ))
                        .control(
                            button::destructive("Remove")
                                .on_press(Message::RemoveAccount(a.id.clone())),
                        ),
                );
            }
        }
        let add_sec = section().title("Add IMAP / SMTP Account").add(
            column::with_children([
                row::with_children([
                    widget::text_input("Account Name", &self.acc_name)
                        .on_input(Message::AccName)
                        .width(Length::FillPortion(2))
                        .into(),
                    widget::text_input("Email Address", &self.acc_email)
                        .on_input(Message::AccEmail)
                        .width(Length::FillPortion(3))
                        .into(),
                ])
                .spacing(spacing.space_xs)
                .into(),
                row::with_children([
                    widget::text_input("IMAP Host (port 993)", &self.acc_imap)
                        .on_input(Message::AccImap)
                        .width(Length::FillPortion(2))
                        .into(),
                    widget::text_input("SMTP Host (port 587)", &self.acc_smtp)
                        .on_input(Message::AccSmtp)
                        .width(Length::FillPortion(2))
                        .into(),
                ])
                .spacing(spacing.space_xs)
                .into(),
                row::with_children([
                    widget::text_input("Username (optional, defaults to email)", &self.acc_user)
                        .on_input(Message::AccUser)
                        .width(Length::FillPortion(2))
                        .into(),
                    widget::text_input("Pengy Secrets entry name", &self.acc_secret)
                        .on_input(Message::AccSecret)
                        .width(Length::FillPortion(2))
                        .into(),
                ])
                .spacing(spacing.space_xs)
                .into(),
                row::with_children([button::suggested("Add Account")
                    .on_press(Message::AddAccount)
                    .into()])
                .into(),
            ])
            .spacing(spacing.space_xs),
        );
        widget::scrollable(
            column::with_children([list_sec.into(), add_sec.into()])
                .spacing(spacing.space_m)
                .max_width(720),
        )
        .into()
    }
}

fn clean_sender(from: &str) -> String {
    let trimmed = from.trim();
    if let Some((name, _)) = trimmed.split_once('<') {
        let n = name.trim().trim_matches('"').trim();
        if !n.is_empty() {
            return n.to_string();
        }
    }
    trimmed.trim_matches(['<', '>', '"']).to_string()
}

fn short_date_label(date_str: &str) -> String {
    // Typical RFC 2822: "Sun, 27 Dec 2026 12:01:50 -0800" -> "27 Dec"
    let s = date_str
        .split_once(',')
        .map(|(_, rest)| rest.trim())
        .unwrap_or_else(|| date_str.trim());
    let mut parts = s.split_whitespace();
    match (parts.next(), parts.next()) {
        (Some(a), Some(b)) => format!("{a} {b}"),
        (Some(a), None) => a.to_string(),
        _ => String::new(),
    }
}

fn truncate_line(s: &str, max_chars: usize) -> String {
    let single: String = s.split_whitespace().collect::<Vec<_>>().join(" ");
    let mut chars = single.chars();
    let head: String = chars.by_ref().take(max_chars).collect();
    if chars.next().is_some() {
        format!("{head}…")
    } else {
        head
    }
}
