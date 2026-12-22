//! COSMIC panel applet (`pengyos-secrets --applet`):
//! Shows a locked/unlocked padlock icon reflecting the daemon state, with a
//! quick popup for Copy, Lock, and Open Pengy Secrets.

use std::time::Duration;

use cosmic::app::{Core, Task};
use cosmic::applet::token::subscription::{
    TokenRequest, TokenUpdate, activation_token_subscription,
};
use cosmic::cctk::sctk::reexports::calloop::channel;
use cosmic::iced::widget::{Id as WidgetId, text_input};
use cosmic::iced::window::Id;
use cosmic::iced::{Alignment, Length, Limits, Subscription, clipboard, time};
use cosmic::widget::{button, column, row, scrollable, text};
use cosmic::{Application, Element};

use crate::{daemon, vault::Entry};

pub const APPLET_ID: &str = "io.catbee.pengyos.SecretsApplet";
const ICON_LOCKED: &str = "io.catbee.pengyos.PengySecrets-symbolic";
const ICON_UNLOCKED: &str = "io.catbee.pengyos.PengySecrets-unlocked-symbolic";
const MAX_VISIBLE_ROWS: usize = 50;

fn search_id() -> WidgetId {
    WidgetId::new("pengyos-secrets-applet-search")
}

fn truncate_chars(s: &str, max: usize) -> String {
    let mut chars = s.chars();
    let head: String = chars.by_ref().take(max).collect();
    if chars.next().is_some() {
        format!("{head}…")
    } else {
        head
    }
}

pub fn run() -> Result<(), String> {
    cosmic::applet::run::<SecretsApplet>(()).map_err(|e| e.to_string())
}

struct SecretsApplet {
    core: cosmic::Core,
    popup: Option<Id>,
    token_tx: Option<channel::Sender<TokenRequest>>,
    unlocked: bool,
    entries: Vec<Entry>,
    search: String,
    status: String,
}

#[derive(Clone, Debug)]
enum Message {
    TogglePopup,
    PopupClosed(Id),
    Tick,
    SearchChanged(String),
    SearchSubmit,
    CopyPassword(String),
    Lock,
    OpenWindow,
    Token(TokenUpdate),
}

impl Application for SecretsApplet {
    type Executor = cosmic::executor::Default;
    type Flags = ();
    type Message = Message;
    const APP_ID: &'static str = APPLET_ID;

    fn core(&self) -> &Core {
        &self.core
    }
    fn core_mut(&mut self) -> &mut Core {
        &mut self.core
    }

    fn init(core: Core, _flags: ()) -> (Self, Task<Message>) {
        let mut app = Self {
            core,
            popup: None,
            token_tx: None,
            unlocked: false,
            entries: Vec::new(),
            search: String::new(),
            status: String::new(),
        };
        app.refresh();
        (app, Task::none())
    }

    fn on_close_requested(&self, id: Id) -> Option<Message> {
        Some(Message::PopupClosed(id))
    }

    fn subscription(&self) -> Subscription<Message> {
        Subscription::batch([
            time::every(Duration::from_secs(2)).map(|_| Message::Tick),
            activation_token_subscription(0).map(Message::Token),
        ])
    }

    fn update(&mut self, msg: Message) -> Task<Message> {
        match msg {
            Message::Tick => {
                self.refresh();
                Task::none()
            }
            Message::TogglePopup => {
                if let Some(id) = self.popup.take() {
                    self.search.clear();
                    return cosmic::surface::surface_task(
                        cosmic::surface::action::destroy_popup(id),
                    );
                }
                self.refresh();
                self.search.clear();
                self.status.clear();
                let open_task =
                    cosmic::surface::surface_task(cosmic::surface::action::app_popup(
                        |_| Default::default(),
                        |app: &mut SecretsApplet| {
                            let new_id = Id::unique();
                            app.popup = Some(new_id);
                            let mut popup_settings = app.core.applet.get_popup_settings(
                                app.core.main_window_id().unwrap(),
                                new_id,
                                None,
                                None,
                                None,
                            );
                            popup_settings.positioner.size_limits = Limits::NONE
                                .min_width(340.0)
                                .max_width(400.0)
                                .min_height(140.0)
                                .max_height(520.0);
                            popup_settings
                        },
                        None,
                    ));
                if self.unlocked {
                    Task::batch([
                        open_task,
                        cosmic::widget::text_input::focus(search_id()),
                    ])
                } else {
                    open_task
                }
            }
            Message::PopupClosed(id) => {
                if self.popup == Some(id) {
                    self.popup = None;
                    self.search.clear();
                }
                Task::none()
            }
            Message::SearchChanged(q) => {
                self.search = q;
                Task::none()
            }
            Message::SearchSubmit => {
                if let Some(first) = self.filtered_entries().into_iter().next() {
                    let pw = first.password.clone();
                    self.status = format!("Copied {}", first.title);
                    daemon::client_touch();
                    return clipboard::write(pw);
                }
                Task::none()
            }
            Message::CopyPassword(id) => {
                if let Some(e) = self.entries.iter().find(|e| e.id == id) {
                    let pw = e.password.clone();
                    self.status = format!("Copied {}", e.title);
                    daemon::client_touch();
                    return clipboard::write(pw);
                }
                Task::none()
            }
            Message::Lock => {
                daemon::client_lock();
                self.unlocked = false;
                self.entries.clear();
                self.search.clear();
                self.status = "Locked".into();
                Task::none()
            }
            Message::OpenWindow => {
                let requested = self.token_tx.as_ref().is_some_and(|tx| {
                    tx.send(TokenRequest {
                        app_id: Self::APP_ID.to_string(),
                        exec: "pengyos-secrets".to_string(),
                    })
                    .is_ok()
                });
                if !requested {
                    if let Ok(exe) = std::env::current_exe() {
                        let _ = std::process::Command::new(exe).spawn();
                    }
                }
                if let Some(id) = self.popup.take() {
                    return cosmic::surface::surface_task(
                        cosmic::surface::action::destroy_popup(id),
                    );
                }
                Task::none()
            }
            Message::Token(u) => {
                match u {
                    TokenUpdate::Init(tx) => self.token_tx = Some(tx),
                    TokenUpdate::Finished => self.token_tx = None,
                    TokenUpdate::ActivationToken { token, .. } => {
                        if let Ok(exe) = std::env::current_exe() {
                            let mut cmd = std::process::Command::new(exe);
                            if let Some(t) = token {
                                cmd.env("XDG_ACTIVATION_TOKEN", &t);
                                cmd.env("DESKTOP_STARTUP_ID", &t);
                            }
                            let _ = cmd.spawn();
                        }
                    }
                }
                Task::none()
            }
        }
    }

    fn view(&self) -> Element<'_, Message> {
        let icon = if self.unlocked {
            ICON_UNLOCKED
        } else {
            ICON_LOCKED
        };
        self.core
            .applet
            .icon_button(icon)
            .on_press_down(Message::TogglePopup)
            .into()
    }

    fn view_window(&self, id: Id) -> Element<'_, Message> {
        if self.popup != Some(id) {
            return text("").into();
        }
        let header = row![
            text("Pengy Secrets").size(15).width(Length::Fill),
            text(if self.unlocked { "Unlocked" } else { "Locked" }).size(12),
        ]
        .spacing(8);

        let body: Element<'_, Message> = if !self.unlocked {
            column![
                text("Vault is locked.").size(13),
                button::suggested("Open & Unlock")
                    .on_press(Message::OpenWindow)
                    .width(Length::Fill),
            ]
            .spacing(10)
            .into()
        } else {
            let search_box = text_input("Search title, user, URL…", &self.search)
                .id(search_id())
                .on_input(Message::SearchChanged)
                .on_submit(Message::SearchSubmit)
                .width(Length::Fill);

            let matches = self.filtered_entries();
            let total_matches = matches.len();
            let mut rows: Vec<Element<'_, Message>> = Vec::new();
            for e in matches.into_iter().take(MAX_VISIBLE_ROWS) {
                let mut label_col = column![text(truncate_chars(&e.title, 28)).size(13)]
                    .spacing(1)
                    .width(Length::Fill);
                if !e.username.is_empty() {
                    label_col =
                        label_col.push(text(truncate_chars(&e.username, 34)).size(11));
                }
                rows.push(
                    row![
                        label_col,
                        button::standard("Copy").on_press(Message::CopyPassword(e.id.clone())),
                    ]
                    .align_y(Alignment::Center)
                    .spacing(8)
                    .into(),
                );
            }
            if total_matches > MAX_VISIBLE_ROWS {
                rows.push(
                    text(format!(
                        "Showing {MAX_VISIBLE_ROWS} of {total_matches} matches — type to filter"
                    ))
                    .size(11)
                    .into(),
                );
            }

            let list: Element<'_, Message> = if rows.is_empty() {
                let msg = if self.entries.is_empty() {
                    "No entries yet."
                } else {
                    "No matching entries."
                };
                text(msg).size(12).into()
            } else {
                // Right padding reserves a clean gutter so the overlay scrollbar
                // never overlaps or squishes the Copy buttons.
                scrollable(column(rows).spacing(6).padding([0, 14, 0, 0]))
                    .height(Length::Fixed(260.0))
                    .width(Length::Fill)
                    .into()
            };
            column![
                search_box,
                list,
                row![
                    button::standard("Open App")
                        .on_press(Message::OpenWindow)
                        .width(Length::Fill),
                    button::destructive("Lock").on_press(Message::Lock),
                ]
                .spacing(8),
            ]
            .spacing(10)
            .into()
        };

        let mut content = column![header, body].spacing(10).padding(12);
        if !self.status.is_empty() {
            content = content.push(text(self.status.clone()).size(11));
        }
        self.core
            .applet
            .popup_container(content.width(Length::Fixed(360.0)))
            .into()
    }

    fn style(&self) -> Option<cosmic::iced::theme::Style> {
        Some(cosmic::applet::style())
    }
}

impl SecretsApplet {
    fn filtered_entries(&self) -> Vec<&Entry> {
        let q = self.search.trim().to_ascii_lowercase();
        self.entries
            .iter()
            .filter(|e| {
                q.is_empty()
                    || e.title.to_ascii_lowercase().contains(&q)
                    || e.username.to_ascii_lowercase().contains(&q)
                    || e.url.to_ascii_lowercase().contains(&q)
                    || e.tags
                        .iter()
                        .any(|t| t.to_ascii_lowercase().contains(&q))
            })
            .collect()
    }

    fn refresh(&mut self) {
        if let Some(st) = daemon::read_state_file() {
            if st.unlocked && daemon::pid_alive(st.pid as i32) {
                if let Ok((_, entries)) = daemon::client_list() {
                    self.unlocked = true;
                    self.entries = entries;
                    return;
                }
            }
        }
        self.unlocked = false;
        self.entries.clear();
    }
}
