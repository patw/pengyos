//! Opaque modal/popup container styles for libcosmic (rev 03d7dcb).

use cosmic::iced::{Background, Border, Color, Shadow, Vector};
use cosmic::widget::container;
use cosmic::Theme;

pub fn card_style(theme: &Theme) -> container::Style {
    let c = theme.cosmic();
    let mut bg: Color = c.bg_component_color().into();
    bg.a = 1.0;
    let border: Color = c.bg_divider().into();
    container::Style {
        background: Some(Background::Color(bg)),
        border: Border {
            color: border,
            width: 1.0,
            radius: 12.0.into(),
        },
        shadow: Shadow {
            color: Color::from_rgba(0.0, 0.0, 0.0, 0.35),
            offset: Vector::new(0.0, 4.0),
            blur_radius: 16.0,
        },
        text_color: Some(c.on_bg_color().into()),
        ..Default::default()
    }
}

pub fn selected_row_style(theme: &Theme) -> container::Style {
    let c = theme.cosmic();
    let mut bg: Color = c.accent.base.into();
    bg.a = 0.22;
    let border: Color = c.accent.base.into();
    container::Style {
        background: Some(Background::Color(bg)),
        border: Border {
            color: border,
            width: 1.0,
            radius: 8.0.into(),
        },
        text_color: Some(c.on_bg_color().into()),
        ..Default::default()
    }
}

pub fn pill_style(theme: &Theme) -> container::Style {
    let c = theme.cosmic();
    let mut bg: Color = c.bg_component_color().into();
    bg.a = 0.9;
    container::Style {
        background: Some(Background::Color(bg)),
        border: Border {
            color: c.bg_divider().into(),
            width: 1.0,
            radius: 999.0.into(),
        },
        text_color: Some(c.on_bg_color().into()),
        ..Default::default()
    }
}
