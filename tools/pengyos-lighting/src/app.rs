//! The "Lighting" window (libcosmic).
//!
//! The built-in patterns as cards (click one to play it), a brightness slider,
//! "keep after a restart", Off, a colour-and-motion row for a look of your own,
//! and the devices, where the LED count of a fan or strip header is set. Every
//! request to pengyos-rgb's daemon runs off the UI thread.

use std::collections::HashMap;
use std::time::Duration;

use cosmic::iced::{Alignment, Color, Length, Subscription};
use cosmic::prelude::*;
use cosmic::widget::settings::{item, section};
use cosmic::widget::{self, button, column, container, nav_bar, row, slider, text};
use serde_json::json;

use crate::{
    custom_scene, hex_rgb, kind_label, led_count_problem, off_scene, parse_devices, parse_status,
    play_request, request, resize_request, with_brightness, zone_target, Device, Motion, Rival,
    Status, COLORS, MOTIONS, PRESETS,
};

#[derive(Debug, Clone)]
pub enum Message {
    Refresh,
    Loaded(Result<(Status, Vec<Device>), String>),
    StatusLoaded(Result<Status, String>),
    RivalChecked(Rival),
    DisableRivalAutostart,
    LookAgain,
    Play(usize),
    PickColor(usize),
    PickMotion(usize),
    PlayCustom,
    Brightness(f32),
    BrightnessDone,
    Keep(bool),
    Off,
    TypeLeds(String, String),
    SetLeds(String),
    /// A change finished: Ok(what to say) or Err(why not).
    Done(Result<String, String>),
}

pub struct App {
    core: cosmic::Core,
    status: Option<Status>,
    /// The person's own OpenRGB, which fights the system's for the devices.
    rival: Rival,
    devices: Option<Vec<Device>>,
    /// 5..100: how bright the window plays scenes.
    brightness: u8,
    keep: bool,
    /// The last scene the window played, before brightness: what the slider and
    /// "keep" replay.
    base: Option<String>,
    color: usize,
    motion: usize,
    /// LED counts being typed, by zone target.
    typed: HashMap<String, String>,
    busy: bool,
    error: Option<String>,
    note: Option<String>,
}

/// Looks for the person's own OpenRGB off the UI thread.
fn check_rival() -> Task<cosmic::Action<Message>> {
    cosmic::task::future(async move { Message::RivalChecked(off_thread(crate::find_rival)) })
}

/// Runs blocking socket work on its own thread; a panic there reads as `T::default()`.
fn off_thread<T: Send + Default + 'static>(f: impl FnOnce() -> T + Send + 'static) -> T {
    std::thread::spawn(f).join().unwrap_or_default()
}

impl App {
    fn load(&self, rescan: bool) -> Task<cosmic::Action<Message>> {
        cosmic::task::future(async move {
            let r = off_thread(move || -> Option<Result<(Status, Vec<Device>), String>> {
                Some((|| {
                    let d = request(&json!({"cmd": "devices", "rescan": rescan}))?;
                    let s = request(&json!({"cmd": "status"}))?;
                    Ok((parse_status(&s), parse_devices(&d)))
                })())
            });
            Message::Loaded(r.unwrap_or(Err("the lighting request stopped unexpectedly".into())))
        })
    }

    fn load_status(&self) -> Task<cosmic::Action<Message>> {
        cosmic::task::future(async move {
            let r =
                off_thread(|| Some(request(&json!({"cmd": "status"})).map(|s| parse_status(&s))));
            Message::StatusLoaded(
                r.unwrap_or(Err("the lighting request stopped unexpectedly".into())),
            )
        })
    }

    /// Plays `scene` at the window's brightness (and keeps it if asked), off the UI thread.
    fn play(&mut self, scene: String, said: String) -> Task<cosmic::Action<Message>> {
        self.base = Some(scene.clone());
        let text = with_brightness(&scene, self.brightness);
        let keep = self.keep;
        self.run(move || request(&play_request(&text, keep)).map(|_| said))
    }

    fn run(
        &mut self,
        f: impl FnOnce() -> Result<String, String> + Send + 'static,
    ) -> Task<cosmic::Action<Message>> {
        self.busy = true;
        self.error = None;
        self.note = None;
        cosmic::task::future(async move {
            let r = off_thread(move || Some(f()));
            Message::Done(r.unwrap_or(Err("the lighting request stopped unexpectedly".into())))
        })
    }

    fn playing(&self) -> Option<&str> {
        self.status.as_ref().and_then(|s| s.playing.as_deref())
    }

    fn idle(&self) -> bool {
        !self.busy && self.devices.as_ref().is_some_and(|d| !d.is_empty())
    }
}

fn filled<'a>(c: [f32; 3], radius: f32) -> cosmic::theme::Container<'a> {
    cosmic::theme::Container::custom(move |_| cosmic::iced::widget::container::Style {
        background: Some(Color::from_rgb(c[0], c[1], c[2]).into()),
        border: cosmic::iced::Border {
            radius: radius.into(),
            ..Default::default()
        },
        ..Default::default()
    })
}

fn ring<'a>(radius: f32) -> cosmic::theme::Container<'a> {
    cosmic::theme::Container::custom(move |t| cosmic::iced::widget::container::Style {
        border: cosmic::iced::Border {
            radius: radius.into(),
            width: 3.0,
            color: t.cosmic().accent_color().into(),
        },
        ..Default::default()
    })
}

/// A preset's colours as a strip of blocks: what the card will look like.
fn preview<'a>(colors: &[&str]) -> Element<'a, Message> {
    let blocks: Vec<Element<'a, Message>> = colors
        .iter()
        .filter_map(|c| hex_rgb(c))
        .map(|c| {
            container(
                widget::Space::new()
                    .width(Length::Fill)
                    .height(Length::Fixed(36.0)),
            )
            .width(Length::Fill)
            .class(filled(c, 6.0))
            .into()
        })
        .collect();
    row::with_children(blocks)
        .spacing(3)
        .width(Length::Fill)
        .into()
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
        None
    }

    fn header_center(&self) -> Vec<Element<'_, Message>> {
        vec![text::heading("Lighting").into()]
    }

    fn init(core: cosmic::Core, _flags: ()) -> (Self, Task<cosmic::Action<Message>>) {
        let mut app = App {
            core,
            status: None,
            rival: Rival::default(),
            devices: None,
            brightness: 100,
            keep: false,
            base: None,
            color: 7,
            motion: 1,
            typed: HashMap::new(),
            busy: false,
            error: None,
            note: None,
        };
        let title = match app.core.main_window_id() {
            Some(id) => app.set_window_title("Lighting".into(), id),
            None => Task::none(),
        };
        let load = app.load(false);
        (app, Task::batch([title, load, check_rival()]))
    }

    fn update(&mut self, msg: Message) -> Task<cosmic::Action<Message>> {
        match msg {
            Message::Refresh => {
                if !self.busy && self.devices.is_some() {
                    return Task::batch([self.load_status(), check_rival()]);
                }
            }
            Message::Loaded(Ok((s, d))) => {
                self.keep = s.kept.is_some();
                self.status = Some(s);
                self.devices = Some(d);
            }
            Message::Loaded(Err(e)) => {
                self.devices = Some(Vec::new());
                self.error = Some(e);
            }
            Message::StatusLoaded(Ok(s)) => {
                self.keep = s.kept.is_some();
                self.status = Some(s);
            }
            Message::StatusLoaded(Err(_)) => {}
            Message::RivalChecked(r) => self.rival = r,
            Message::DisableRivalAutostart => {
                let entries = self.rival.autostart.clone();
                return self.run(move || crate::disable_autostart(&entries));
            }
            Message::LookAgain => {
                self.error = None;
                self.devices = None;
                return self.load(true);
            }
            Message::Play(i) => {
                if let Some(p) = PRESETS.get(i) {
                    return self.play(p.scene.to_string(), format!("Playing {}.", p.title));
                }
            }
            Message::PickColor(i) => self.color = i,
            Message::PickMotion(i) => self.motion = i,
            Message::PlayCustom => {
                let (name, hex) = COLORS[self.color.min(COLORS.len() - 1)];
                let m = Motion::from_index(self.motion);
                let said = format!(
                    "Playing {} ({}).",
                    name.to_lowercase(),
                    MOTIONS[m.index()].to_lowercase()
                );
                return self.play(custom_scene(hex, m), said);
            }
            Message::Brightness(v) => self.brightness = v.round().clamp(5.0, 100.0) as u8,
            Message::BrightnessDone => {
                let pct = self.brightness;
                if let Some(base) = self.base.clone() {
                    return self.play(base, format!("Brightness {pct}%."));
                }
                // Something started elsewhere (pengyos-rgb, an agent): replay what is on.
                if self.playing().is_some() {
                    let keep = self.keep;
                    return self.run(move || {
                        let cur = request(&json!({"cmd": "current"}))?;
                        let text = cur["scene"]
                            .as_str()
                            .ok_or("Nothing is playing.")?
                            .to_string();
                        request(&play_request(&with_brightness(&text, pct), keep))?;
                        Ok(format!("Brightness {pct}%."))
                    });
                }
            }
            Message::Keep(on) => {
                self.keep = on;
                if !on {
                    return self.run(|| {
                        request(&json!({"cmd": "forget"}))?;
                        Ok("After a restart the lights show their own default again.".into())
                    });
                }
                if let Some(base) = self.base.clone() {
                    return self.play(base, "Kept: this plays again after a restart.".into());
                }
                if self.playing().is_some() {
                    return self.run(|| {
                        let cur = request(&json!({"cmd": "current"}))?;
                        let text = cur["scene"]
                            .as_str()
                            .ok_or("Nothing is playing.")?
                            .to_string();
                        request(&play_request(&text, true))?;
                        Ok("Kept: this plays again after a restart.".into())
                    });
                }
                self.note = Some("Pick a pattern: it will play again after a restart.".into());
            }
            Message::Off => {
                self.base = Some(off_scene().to_string());
                let keep = self.keep;
                return self.run(move || {
                    request(&play_request(off_scene(), keep))?;
                    Ok("Lights off.".into())
                });
            }
            Message::TypeLeds(target, v) => {
                self.typed.insert(target, v);
            }
            Message::SetLeds(target) => {
                let typed = self.typed.get(&target).cloned().unwrap_or_default();
                let max = self
                    .devices
                    .iter()
                    .flatten()
                    .flat_map(|d| {
                        d.zones
                            .iter()
                            .map(move |z| (zone_target(&d.name, &z.name), z.max))
                    })
                    .find(|(t, _)| *t == target)
                    .map(|(_, m)| m)
                    .unwrap_or(0);
                if let Some(p) = led_count_problem(&typed, max) {
                    self.error = Some(p);
                    return Task::none();
                }
                let n: u64 = typed.trim().parse().unwrap_or(0);
                let base = self
                    .base
                    .clone()
                    .map(|b| with_brightness(&b, self.brightness));
                let keep = self.keep;
                return self.run(move || {
                    request(&resize_request(&target, n))?;
                    // Replay so the new LEDs join in.
                    if let Some(text) = base {
                        request(&play_request(&text, keep))?;
                    }
                    Ok(format!(
                        "{} on that header. Kept for next time.",
                        crate::leds(n)
                    ))
                });
            }
            Message::Done(r) => {
                self.busy = false;
                match r {
                    Ok(said) => self.note = Some(said),
                    Err(e) => self.error = Some(e),
                }
                self.typed.clear();
                return self.load(false);
            }
        }
        Task::none()
    }

    fn view(&self) -> Element<'_, Message> {
        let spacing = cosmic::theme::spacing();
        let mut body: Vec<Element<'_, Message>> = Vec::new();
        if let Some(e) = &self.error {
            body.push(
                text::body(e.clone())
                    .class(cosmic::theme::Text::Accent)
                    .into(),
            );
        }
        if let Some(n) = &self.note {
            body.push(text::body(n.clone()).into());
        }
        if self.rival.any() {
            body.push(self.view_rival());
        }
        match &self.devices {
            None => body.push(
                section()
                    .add(
                        item::builder("Looking for lights…")
                            .description(
                                "The first look starts OpenRGB and can take a few seconds.",
                            )
                            .control(text::body("")),
                    )
                    .into(),
            ),
            Some(d) if d.is_empty() => body.push(self.view_none()),
            Some(_) => {
                body.push(self.view_now());
                body.push(self.view_presets());
                body.push(self.view_custom());
                body.push(self.view_devices());
                body.push(
                    text::caption(
                        "Want something else? Ask your agent: \"make my lights look like a thunderstorm\". \
                         From a terminal: pengyos-rgb --help.",
                    )
                    .into(),
                );
            }
        }
        let content = column::with_children(body)
            .spacing(spacing.space_m)
            .max_width(860);
        container(widget::scrollable(content))
            .width(Length::Fill)
            .height(Length::Fill)
            .padding(spacing.space_m)
            .align_x(cosmic::iced::alignment::Horizontal::Center)
            .into()
    }

    fn subscription(&self) -> Subscription<Message> {
        // A scene started from a terminal or by an agent shows up here too.
        cosmic::iced::time::every(Duration::from_secs(5)).map(|_| Message::Refresh)
    }
}

impl App {
    fn view_rival(&self) -> Element<'_, Message> {
        let title = match (self.rival.running, self.rival.autostart.is_empty()) {
            (true, true) => "The OpenRGB app is running",
            (true, false) => "The OpenRGB app is running, and starts when you log in",
            (false, _) => "The OpenRGB app starts when you log in",
        };
        let about = "It drives the same lights as Lighting, so the two fight: the lights stop following \
                     Lighting, or flick between the two. Quit OpenRGB (also from its tray icon) to use Lighting; \
                     you can uninstall it too, Lighting and pengyos-rgb do not need it.";
        let control: Element<'_, Message> = if self.rival.autostart.is_empty() {
            text::body("").into()
        } else {
            button::standard("Don't start it at login")
                .on_press_maybe((!self.busy).then_some(Message::DisableRivalAutostart))
                .into()
        };
        section()
            .add(item::builder(title).description(about).control(control))
            .into()
    }

    fn view_none(&self) -> Element<'_, Message> {
        section()
            .add(
                item::builder("No RGB lights found")
                    .description(
                        "OpenRGB found nothing it can light here. If the OpenRGB app is open, close it \
                         (both cannot drive the lights at once), then look again.",
                    )
                    .control(button::standard("Look again").on_press_maybe((!self.busy).then_some(Message::LookAgain))),
            )
            .into()
    }

    fn view_now(&self) -> Element<'_, Message> {
        let spacing = cosmic::theme::spacing();
        let (title, about) = match &self.status {
            Some(Status {
                playing: Some(p),
                lit,
                ..
            }) => {
                let name = crate::preset(p)
                    .map(|x| x.title.to_string())
                    .unwrap_or_else(|| crate::capitalised(p));
                let title = if p == "off" {
                    "Lights off".to_string()
                } else {
                    format!("Playing: {name}")
                };
                (
                    title,
                    if lit.is_empty() {
                        String::new()
                    } else {
                        lit.join(", ")
                    },
                )
            }
            _ => (
                "Nothing playing".to_string(),
                "The lights show their own default. Pick a pattern below.".to_string(),
            ),
        };
        let off = button::standard("Off").on_press_maybe(self.idle().then_some(Message::Off));
        let bright = row::with_children([
            slider(5.0..=100.0, f32::from(self.brightness), Message::Brightness)
                .on_release(Message::BrightnessDone)
                .width(Length::Fixed(220.0))
                .into(),
            text::body(format!("{}%", self.brightness))
                .width(Length::Fixed(48.0))
                .into(),
        ])
        .spacing(spacing.space_s)
        .align_y(Alignment::Center);
        section()
            .add(item::builder(title).description(about).control(off))
            .add(item::builder("Brightness").control(bright))
            .add(
                item::builder("Keep after a restart")
                    .description("Play this again when the computer starts.")
                    .control(
                        widget::toggler(self.keep)
                            .on_toggle_maybe(self.idle().then_some(Message::Keep)),
                    ),
            )
            .into()
    }

    fn view_presets(&self) -> Element<'_, Message> {
        let spacing = cosmic::theme::spacing();
        let idle = self.idle();
        let playing = self.playing();
        let cards: Vec<Element<'_, Message>> = PRESETS
            .iter()
            .enumerate()
            .map(|(i, p)| {
                let on = playing == Some(p.id);
                let label = if on {
                    format!("▶ {}", p.title)
                } else {
                    p.title.to_string()
                };
                let inner = column::with_children([
                    preview(p.colors),
                    text::heading(label).into(),
                    text::caption(p.blurb).into(),
                ])
                .spacing(spacing.space_xxs)
                .width(Length::Fixed(180.0));
                // A flat card; the one playing gets the accent ring (Image style, selected).
                let face = container(inner)
                    .padding(spacing.space_xs)
                    .class(cosmic::theme::Container::Card);
                let card = button::custom(face)
                    .class(cosmic::theme::Button::Image)
                    .padding(0)
                    .selected(on)
                    .on_press_maybe(idle.then_some(Message::Play(i)));
                card.into()
            })
            .collect();
        column::with_children([
            text::title4("Patterns").into(),
            widget::flex_row(cards)
                .row_spacing(spacing.space_s)
                .column_spacing(spacing.space_s)
                .into(),
        ])
        .spacing(spacing.space_s)
        .into()
    }

    fn view_custom(&self) -> Element<'_, Message> {
        let spacing = cosmic::theme::spacing();
        let dots: Vec<Element<'_, Message>> = COLORS
            .iter()
            .enumerate()
            .map(|(i, (_, hex))| {
                let c = hex_rgb(hex).unwrap_or([1.0; 3]);
                let dot = container(
                    widget::Space::new()
                        .width(Length::Fixed(26.0))
                        .height(Length::Fixed(26.0)),
                )
                .class(filled(c, 13.0));
                let framed = container(dot).padding(3).class(if i == self.color {
                    ring(16.0)
                } else {
                    cosmic::theme::Container::Transparent
                });
                button::custom(framed)
                    .class(cosmic::theme::Button::Text)
                    .padding(0)
                    .on_press(Message::PickColor(i))
                    .into()
            })
            .collect();
        let controls = row::with_children([
            widget::dropdown(&MOTIONS[..], Some(self.motion), Message::PickMotion).into(),
            button::suggested("Play")
                .on_press_maybe(self.idle().then_some(Message::PlayCustom))
                .into(),
        ])
        .spacing(spacing.space_s)
        .align_y(Alignment::Center);
        column::with_children([
            text::title4("Your own").into(),
            widget::flex_row(dots)
                .row_spacing(spacing.space_xxs)
                .column_spacing(spacing.space_xxs)
                .into(),
            controls.into(),
        ])
        .spacing(spacing.space_s)
        .into()
    }

    fn view_devices(&self) -> Element<'_, Message> {
        let spacing = cosmic::theme::spacing();
        let mut s = section().title("Devices");
        for d in self.devices.iter().flatten() {
            let what = match d.drive.as_str() {
                "unsupported" => format!(
                    "{} · {} · cannot take colours from software",
                    kind_label(&d.kind),
                    crate::leds(d.leds)
                ),
                "single-colour" => format!("{} · one colour at a time", kind_label(&d.kind)),
                _ => format!("{} · {}", kind_label(&d.kind), crate::leds(d.leds)),
            };
            s = s.add(
                item::builder(d.name.clone())
                    .description(what)
                    .control(text::body("")),
            );
            for z in d.zones.iter().filter(|z| z.resizable) {
                let target = zone_target(&d.name, &z.name);
                let typed = self
                    .typed
                    .get(&target)
                    .cloned()
                    .unwrap_or_else(|| z.leds.to_string());
                let about = if z.leds == 0 {
                    "Fans or strips plugged in here stay dark until you say how many LEDs they have (often 8–16 a fan; chained fans add up)."
                        .to_string()
                } else {
                    format!(
                        "{}. Fans or strips plugged in here: change the count if some stay dark.",
                        crate::leds(z.leds)
                    )
                };
                let t = target.clone();
                let controls = row::with_children([
                    widget::text_input("LEDs", typed)
                        .on_input(move |v| Message::TypeLeds(t.clone(), v))
                        .on_submit({
                            let t = target.clone();
                            move |_| Message::SetLeds(t.clone())
                        })
                        .width(Length::Fixed(80.0))
                        .into(),
                    button::standard("Set")
                        .on_press_maybe((!self.busy).then(|| Message::SetLeds(target.clone())))
                        .into(),
                ])
                .spacing(spacing.space_xs)
                .align_y(Alignment::Center);
                s = s.add(
                    item::builder(format!("    {}", z.name))
                        .description(about)
                        .control(controls),
                );
            }
        }
        s.into()
    }
}
