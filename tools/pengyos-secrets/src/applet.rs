//! COSMIC panel applet (`pengyos-secrets --applet`):
//! Shows a locked/unlocked padlock icon reflecting the daemon state, with a
//! quick popup for Copy, Lock, and Open Pengy Secrets.

use std::time::Duration;

use cosmic::app::{Core, Task};
use cosmic::iced::window::Id;
use cosmic::iced::{Length, Limits, Subscription, clipboard, time};
use cosmic::widget::{button, column, row, scrollable, text};
use cosmic::{Application, Element};

use crate::{daemon, vault::Entry};

pub const APPLET_ID: &str = "io.catbee.pengyos.SecretsApplet";
const ICON_LOCKED: &str = "io.catbee.pengyos.PengySecrets-symbolic";
const ICON_UNLOCKED: &str = "io.catbee.pengyos.PengySecrets-unlocked-symbolic";

pub fn run() -> Result<(), String> {
    cosmic::applet::run::<SecretsApplet>(()).map_err(|e| e.to_string())
}

struct SecretsApplet {
    core: cosmic::Core,
    popup: Option<Id>,
    unlocked: bool,
    entries: Vec<Entry>,
    status: String,
}

#[derive(Clone, Debug)]
enum Message {
    TogglePopup,
    PopupClosed(Id),
    Tick,
    CopyPassword(usize),
    Lock,
    OpenWindow,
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
            unlocked: false,
            entries: Vec::new(),
            status: String::new(),
        };
        app.refresh();
        (app, Task::none())
    }

    fn on_close_requested(&self, id: Id) -> Option<Message> {
        Some(Message::PopupClosed(id))
    }

    fn subscription(&self) -> Subscription<Message> {
        time::every(Duration::from_secs(2)).map(|_| Message::Tick)
    }

    fn update(&mut self, msg: Message) -> Task<Message> {
        match msg {
            Message::Tick => {
                self.refresh();
                Task::none()
            }
            Message::TogglePopup => {
                if let Some(id) = self.popup.take() {
                    return cosmic::surface::surface_task(
                        cosmic::surface::action::destroy_popup(id),
                    );
                }
                self.refresh();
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
                            .min_width(300.0)
                            .max_width(360.0)
                            .min_height(140.0)
                            .max_height(460.0);
                        popup_settings
                    },
                    None,
                ))
            }
            Message::PopupClosed(id) => {
                if self.popup == Some(id) {
                    self.popup = None;
                }
                Task::none()
            }
            Message::CopyPassword(i) => {
                if let Some(e) = self.entries.get(i) {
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
                self.status = "Locked".into();
                Task::none()
            }
            Message::OpenWindow => {
                if let Ok(exe) = std::env::current_exe() {
                    let _ = std::process::Command::new(exe).spawn();
                }
                if let Some(id) = self.popup.take() {
                    return cosmic::surface::surface_task(
                        cosmic::surface::action::destroy_popup(id),
                    );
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
            let mut rows: Vec<Element<'_, Message>> = Vec::new();
            for (i, e) in self.entries.iter().take(12).enumerate() {
                rows.push(
                    row![
                        column![
                            text(e.title.clone()).size(13),
                            text(e.username.clone()).size(11),
                        ]
                        .width(Length::Fill),
                        button::standard("Copy").on_press(Message::CopyPassword(i)),
                    ]
                    .spacing(6)
                    .into(),
                );
            }
            let list: Element<'_, Message> = if rows.is_empty() {
                text("No entries yet.").size(12).into()
            } else {
                scrollable(column(rows).spacing(6))
                    .height(Length::Fixed(240.0))
                    .into()
            };
            column![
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
            .popup_container(content.width(Length::Fixed(320.0)))
            .into()
    }

    fn style(&self) -> Option<cosmic::iced::theme::Style> {
        Some(cosmic::applet::style())
    }
}

impl SecretsApplet {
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
