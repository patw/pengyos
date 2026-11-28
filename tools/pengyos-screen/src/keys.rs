//! Key names and text for `key` and `type`. std only.
//!
//! `key` sends evdev keycodes (linux/input-event-codes.h), which is what the
//! portal's NotifyKeyboardKeycode takes: the physical key, so `ctrl+s` is the
//! same key on every layout. `type` sends keysyms instead, so the text comes
//! out as written whatever the keyboard layout is.

/// evdev keycode for a key name: `ctrl`, `Return`, `F5`, `a`, `/`... Case does
/// not matter for names; a single character is looked up as written.
pub fn keycode(name: &str) -> Option<i32> {
    let lower = name.to_ascii_lowercase();
    let code = match lower.as_str() {
        "ctrl" | "control" | "lctrl" => 29,
        "rctrl" => 97,
        "shift" | "lshift" => 42,
        "rshift" => 54,
        "alt" | "lalt" => 56,
        "altgr" | "ralt" => 100,
        "super" | "meta" | "win" | "logo" | "cmd" => 125,
        "enter" | "return" => 28,
        "esc" | "escape" => 1,
        "tab" => 15,
        "space" => 57,
        "backspace" => 14,
        "delete" | "del" => 111,
        "insert" | "ins" => 110,
        "home" => 102,
        "end" => 107,
        "pageup" | "pgup" | "prior" => 104,
        "pagedown" | "pgdn" | "next" => 109,
        "up" => 103,
        "down" => 108,
        "left" => 105,
        "right" => 106,
        "menu" | "compose" => 127,
        "print" | "printscreen" | "sysrq" => 99,
        "capslock" => 58,
        "numlock" => 69,
        "scrolllock" => 70,
        "pause" => 119,
        "minus" => 12,
        "equal" | "plus" => 13,
        "comma" => 51,
        "period" | "dot" => 52,
        "slash" => 53,
        "backslash" => 43,
        "semicolon" => 39,
        "apostrophe" | "quote" => 40,
        "grave" | "backtick" => 41,
        "bracketleft" => 26,
        "bracketright" => 27,
        _ => {
            if let Some(n) = lower.strip_prefix('f').and_then(|n| n.parse::<u32>().ok()) {
                return match n {
                    1..=10 => Some(58 + n as i32),
                    11 => Some(87),
                    12 => Some(88),
                    _ => None,
                };
            }
            let mut chars = lower.chars();
            let (Some(c), None) = (chars.next(), chars.next()) else { return None };
            return char_key(c);
        }
    };
    Some(code)
}

/// The US-layout key for a character, unshifted (for `key a`, `key ctrl+/`).
fn char_key(c: char) -> Option<i32> {
    const ROW_Q: &str = "qwertyuiop";
    const ROW_A: &str = "asdfghjkl";
    const ROW_Z: &str = "zxcvbnm";
    if let Some(i) = ROW_Q.find(c) {
        return Some(16 + i as i32);
    }
    if let Some(i) = ROW_A.find(c) {
        return Some(30 + i as i32);
    }
    if let Some(i) = ROW_Z.find(c) {
        return Some(44 + i as i32);
    }
    Some(match c {
        '1'..='9' => 2 + (c as i32 - '1' as i32),
        '0' => 11,
        '-' => 12,
        '=' => 13,
        '[' => 26,
        ']' => 27,
        ';' => 39,
        '\'' => 40,
        '`' => 41,
        '\\' => 43,
        ',' => 51,
        '.' => 52,
        '/' => 53,
        ' ' => 57,
        _ => return None,
    })
}

/// `ctrl+shift+t` -> the keycodes, pressed in order and released in reverse.
/// A `+` key is written `plus` (or `shift+equal`).
pub fn parse_combo(combo: &str) -> Result<Vec<i32>, String> {
    let parts: Vec<&str> = combo.split('+').collect();
    if parts.iter().any(|p| p.is_empty()) {
        return Err(format!("{combo:?}: an empty key (a + key is written `plus`)"));
    }
    parts
        .iter()
        .map(|p| keycode(p).ok_or_else(|| format!("{p:?} is not a key name (try ctrl, alt, super, Return, F5, a, /)")))
        .collect()
}

/// What `type` sends for one character.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Stroke {
    /// A key pressed and released (Enter for a newline, Tab).
    Key(i32),
    /// A keysym, so the character arrives whatever the layout.
    Sym(i32),
}

pub fn strokes(text: &str) -> Vec<Stroke> {
    text.chars()
        .filter_map(|c| match c {
            '\n' => Some(Stroke::Key(28)),
            '\t' => Some(Stroke::Key(15)),
            '\r' => None,
            c => Some(Stroke::Sym(keysym(c))),
        })
        .collect()
}

/// X keysym for a character: Latin-1 keysyms are the code point, the rest are
/// 0x01000000 + the code point (as the RDP server sends Unicode keys).
pub fn keysym(c: char) -> i32 {
    let cp = c as u32;
    if (0x20..=0x7e).contains(&cp) || (0xa0..=0xff).contains(&cp) {
        cp as i32
    } else {
        (0x0100_0000 | cp) as i32
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_and_combos() {
        assert_eq!(parse_combo("ctrl+s"), Ok(vec![29, 31]));
        assert_eq!(parse_combo("Ctrl+Shift+T"), Ok(vec![29, 42, 20]));
        assert_eq!(parse_combo("alt+F4"), Ok(vec![56, 62]));
        assert_eq!(parse_combo("super"), Ok(vec![125]));
        assert_eq!(parse_combo("Return"), Ok(vec![28]));
        assert_eq!(parse_combo("F11"), Ok(vec![87]));
        assert_eq!(parse_combo("ctrl+/"), Ok(vec![29, 53]));
        assert_eq!(parse_combo("1"), Ok(vec![2]));
        assert_eq!(parse_combo("0"), Ok(vec![11]));
        assert_eq!(parse_combo("m"), Ok(vec![50]));
        assert!(parse_combo("ctrl++").unwrap_err().contains("plus"));
        assert!(parse_combo("hyper").unwrap_err().contains("not a key name"));
        assert!(parse_combo("F13").is_err());
    }

    #[test]
    fn text_becomes_keysyms_with_enter_and_tab_as_keys() {
        assert_eq!(strokes("a\tB\r\n"), vec![Stroke::Sym(0x61), Stroke::Key(15), Stroke::Sym(0x42), Stroke::Key(28)]);
        assert_eq!(keysym('é'), 0xe9);
        assert_eq!(keysym('€'), 0x0100_20ac);
    }
}
