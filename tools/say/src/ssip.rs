//! A small SSIP client, so the `say` command speaks through speech-dispatcher
//! when it runs: the model is then loaded once in `sd_kitten` and kept warm
//! between calls, and speech from several programs is queued instead of
//! talking over each other.
//!
//! Only what `say` needs: name the client, pick the kitten module, voice and
//! rate, send one message, and wait for its END (or CANCELED) event so the
//! command returns when the speech is over, as it does when it plays itself.
//! The protocol is speechd's `doc/ssip.texi`: CRLF lines, replies `NNN-...`
//! continued and `NNN ...` final, a message body ending in `.` with leading
//! dots doubled, and events as `7NN-msg_id` / `7NN-client_id` / `7NN NAME`.

use std::io::{BufRead, BufReader, Read, Write};
use std::path::PathBuf;

/// Where speech-dispatcher listens: `$SPEECHD_ADDRESS` when it names a unix
/// socket (`unix_socket:/path`), else `$XDG_RUNTIME_DIR/speech-dispatcher/
/// speechd.sock`. `None` when neither gives a unix socket (an `inet_socket`
/// address is not supported; the command then synthesises itself).
pub fn socket_path(address: Option<&str>, runtime_dir: Option<&str>) -> Option<PathBuf> {
    let default = || runtime_dir.filter(|d| !d.is_empty()).map(|d| PathBuf::from(d).join("speech-dispatcher/speechd.sock"));
    match address.map(str::trim).filter(|a| !a.is_empty()) {
        None => default(),
        Some(a) => match a.split_once(':') {
            Some(("unix_socket", p)) if !p.is_empty() => Some(PathBuf::from(p)),
            None if a == "unix_socket" => default(),
            _ => None,
        },
    }
}

/// speech-dispatcher's `RATE` (-100..100) for a speed factor: the inverse of
/// sd_kitten's 2^(rate/100), so `-s 1.5` through speechd is `-s 1.5` played
/// directly.
pub fn speed_to_rate(speed: f32) -> i32 {
    if !(speed > 0.0) {
        return 0;
    }
    (100.0 * speed.log2()).round().clamp(-100.0, 100.0) as i32
}

/// A message body as SSIP wants it: CRLF lines, a leading `.` doubled, and the
/// `.` line that ends it.
pub fn body(text: &str) -> String {
    let mut out = String::new();
    for line in text.lines() {
        if line.starts_with('.') {
            out.push('.');
        }
        out.push_str(line);
        out.push_str("\r\n");
    }
    out.push_str(".\r\n");
    out
}

/// How a message ended.
#[derive(Debug, PartialEq, Eq)]
pub enum Ended {
    /// Spoken to the end.
    Spoken,
    /// Cancelled, by another client or a `spd-say -C`.
    Canceled,
}

/// Why speaking through speech-dispatcher did not work. `Setup` errors
/// happen before anything was queued, so the caller can still speak itself;
/// a `Lost` connection after the message was queued must not be retried, or
/// the text could be heard twice.
#[derive(Debug)]
pub enum Error {
    Setup(String),
    Lost(String),
}

struct Conn<S: Read + Write> {
    r: BufReader<S>,
}

impl<S: Read + Write> Conn<S> {
    fn send(&mut self, s: &str) -> std::io::Result<()> {
        let w = self.r.get_mut();
        w.write_all(s.as_bytes())?;
        w.flush()
    }

    /// One reply or event: its code, the text of the `NNN-` lines, and the
    /// final line's text.
    fn reply(&mut self) -> std::io::Result<(u16, Vec<String>, String)> {
        let mut lines = Vec::new();
        loop {
            let mut l = String::new();
            if self.r.read_line(&mut l)? == 0 {
                return Err(std::io::Error::new(std::io::ErrorKind::UnexpectedEof, "speech-dispatcher closed the connection"));
            }
            let l = l.trim_end_matches(['\r', '\n']);
            let code: u16 = l.get(..3).and_then(|c| c.parse().ok()).ok_or_else(|| {
                std::io::Error::new(std::io::ErrorKind::InvalidData, format!("not an SSIP reply: {l:?}"))
            })?;
            let rest = l.get(4..).unwrap_or("").to_string();
            match l.as_bytes().get(3) {
                Some(b'-') => lines.push(rest),
                _ => return Ok((code, lines, rest)),
            }
        }
    }

    /// Send a command and expect a 2xx reply.
    fn command(&mut self, cmd: &str) -> Result<Vec<String>, String> {
        self.send(&format!("{cmd}\r\n")).map_err(|e| e.to_string())?;
        let (code, lines, last) = self.reply().map_err(|e| e.to_string())?;
        if (200..300).contains(&code) {
            Ok(lines)
        } else {
            Err(format!("{cmd}: {code} {last}"))
        }
    }
}

/// Speak `text` with the kitten module's `voice` at `rate`, and return when
/// speech-dispatcher reports it ended.
pub fn speak<S: Read + Write>(stream: S, text: &str, voice: &str, rate: i32) -> Result<Ended, Error> {
    let mut c = Conn { r: BufReader::new(stream) };
    let setup = |e: String| Error::Setup(e);
    let user = std::env::var("USER").unwrap_or_else(|_| "user".into());
    c.command(&format!("SET self CLIENT_NAME {user}:say:main")).map_err(setup)?;
    c.command("SET self OUTPUT_MODULE kitten").map_err(setup)?;
    c.command(&format!("SET self SYNTHESIS_VOICE {voice}")).map_err(setup)?;
    c.command(&format!("SET self RATE {rate}")).map_err(setup)?;
    c.command("SET self NOTIFICATION END on").map_err(setup)?;
    c.command("SET self NOTIFICATION CANCEL on").map_err(setup)?;
    c.command("SPEAK").map_err(setup)?;
    // From here the text may be queued: errors are no longer retryable.
    let lost = |e: String| Error::Lost(e);
    c.send(&body(text)).map_err(|e| lost(e.to_string()))?;
    let (code, lines, last) = c.reply().map_err(|e| lost(e.to_string()))?;
    if code != 225 {
        return Err(Error::Setup(format!("SPEAK: {code} {last}")));
    }
    let id = lines.first().cloned().unwrap_or_default();
    loop {
        let (code, lines, _) = c.reply().map_err(|e| lost(e.to_string()))?;
        if lines.first().map(String::as_str) != Some(id.as_str()) {
            continue;
        }
        match code {
            702 => break,
            703 => {
                let _ = c.command("QUIT");
                return Ok(Ended::Canceled);
            }
            _ => {}
        }
    }
    let _ = c.command("QUIT");
    Ok(Ended::Spoken)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Cursor;

    /// A canned server: replies to read, and what the client wrote.
    struct Canned {
        replies: Cursor<Vec<u8>>,
        written: Vec<u8>,
    }

    impl Read for Canned {
        fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
            self.replies.read(buf)
        }
    }

    impl Write for Canned {
        fn write(&mut self, buf: &[u8]) -> std::io::Result<usize> {
            self.written.extend_from_slice(buf);
            Ok(buf.len())
        }
        fn flush(&mut self) -> std::io::Result<()> {
            Ok(())
        }
    }

    const SETUP_OK: &str = "208 OK CLIENT NAME SET\r\n216 OK OUTPUT MODULE SET\r\n209 OK VOICE SET\r\n\
        203 OK RATE SET\r\n220 OK NOTIFICATION SET\r\n220 OK NOTIFICATION SET\r\n230 OK RECEIVING DATA\r\n";

    fn run(replies: &str, text: &str) -> (Result<Ended, Error>, String) {
        let mut c = Canned { replies: Cursor::new(replies.as_bytes().to_vec()), written: Vec::new() };
        let r = speak(&mut c, text, "max", 58);
        (r, String::from_utf8(c.written).unwrap())
    }

    #[test]
    fn speaks_and_waits_for_its_own_end() {
        let replies = format!(
            "{SETUP_OK}225-21\r\n225 OK MESSAGE QUEUED\r\n\
             701-21\r\n701-3\r\n701 BEGIN\r\n\
             702-20\r\n702-2\r\n702 END\r\n\
             702-21\r\n702-3\r\n702 END\r\n231 HAPPY HACKING\r\n"
        );
        let (r, written) = run(&replies, "Hello.\n.hidden dot");
        assert_eq!(r.unwrap(), Ended::Spoken);
        assert!(written.contains("SET self OUTPUT_MODULE kitten\r\n"));
        assert!(written.contains("SET self SYNTHESIS_VOICE max\r\nSET self RATE 58\r\n"));
        assert!(written.contains("SPEAK\r\nHello.\r\n..hidden dot\r\n.\r\nQUIT\r\n"));
    }

    #[test]
    fn a_cancel_ends_it() {
        let replies = format!("{SETUP_OK}225-7\r\n225 OK MESSAGE QUEUED\r\n703-7\r\n703-1\r\n703 CANCELED\r\n");
        assert_eq!(run(&replies, "Hi").0.unwrap(), Ended::Canceled);
    }

    #[test]
    fn a_refused_setting_is_a_setup_error() {
        let (r, _) = run("208 OK CLIENT NAME SET\r\n409 ERR RATE TOO HIGH\r\n", "Hi");
        assert!(matches!(r, Err(Error::Setup(_))));
    }

    #[test]
    fn a_connection_lost_after_speak_is_not_retryable() {
        let (r, _) = run(&format!("{SETUP_OK}225-7\r\n225 OK MESSAGE QUEUED\r\n701-7\r\n"), "Hi");
        assert!(matches!(r, Err(Error::Lost(_))));
    }

    #[test]
    fn socket_paths() {
        let p = |a, r| socket_path(a, r).map(|p| p.display().to_string());
        assert_eq!(p(None, Some("/run/user/1000")).as_deref(), Some("/run/user/1000/speech-dispatcher/speechd.sock"));
        assert_eq!(p(Some("unix_socket:/tmp/s.sock"), Some("/run/user/1000")).as_deref(), Some("/tmp/s.sock"));
        assert_eq!(p(Some("unix_socket"), Some("/run/user/1")).as_deref(), Some("/run/user/1/speech-dispatcher/speechd.sock"));
        assert_eq!(p(Some("inet_socket:localhost:6560"), Some("/run/user/1")), None);
        assert_eq!(p(None, None), None);
    }

    #[test]
    fn rates_round_trip_through_the_module() {
        for s in [0.5f32, 0.8, 1.0, 1.25, 2.0] {
            let back = crate::speechd::rate_to_speed(speed_to_rate(s));
            assert!((back - s).abs() < 0.01, "{s} -> {back}");
        }
        assert_eq!(speed_to_rate(4.0), 100);
        assert_eq!(speed_to_rate(0.0), 0);
    }
}
