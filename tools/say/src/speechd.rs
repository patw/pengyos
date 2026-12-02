//! The speech-dispatcher output module protocol (speechd 0.12), so `say` can be
//! the system voice. speech-dispatcher starts the module (`sd_kitten`) and talks
//! to it over stdin/stdout; this is a port of the C helpers in speechd's
//! `src/modules/module_main.c` and `module_process.c`, with the replies they
//! send, byte for byte.
//!
//! Audio goes back to the server (`audio_output_method=server`) as `705`
//! frames, so speech-dispatcher plays it through its own PipeWire output and
//! owns queueing, priorities and stop. The protocol logic is generic over an
//! [`Engine`], so the tests drive it with a fake one: no model needed.

use std::collections::VecDeque;
use std::io::Write;
use std::sync::mpsc::{Receiver, RecvTimeoutError, TryRecvError};

/// Sample rate of the audio an [`Engine`] renders.
pub const SAMPLE_RATE: u32 = 24_000;
/// Bytes of PCM per `705` frame (speechd's MAX_CHUNK): small enough that a
/// STOP is noticed quickly, large enough to be efficient.
pub const FRAME_BYTES: usize = 10_000;

/// What the module needs from the synthesiser.
pub trait Engine {
    /// Voice names, lowercase.
    fn voices(&self) -> Vec<String>;
    /// Split `text` into token chunks to synthesise one after another, each
    /// with the samples of silence to leave after it.
    fn chunks(&mut self, text: &str) -> Result<Vec<(Vec<i64>, usize)>, String>;
    /// Render one chunk to samples in -1..1 at [`SAMPLE_RATE`]. `first` keeps
    /// the chunk's leading pause trimmed the way the reference does.
    fn render(&mut self, chunk: &[i64], voice: &str, speed: f32, first: bool) -> Result<Vec<f32>, String>;
    /// Nothing has been asked for [`IDLE_UNLOAD`]: free what can be loaded
    /// again on the next message.
    fn idle(&mut self) {}
}

/// How long the module waits without a command before it calls
/// [`Engine::idle`]. speech-dispatcher keeps a module running for as long as
/// the server runs (with a browser open, all day), and the model holds
/// hundreds of MB, so it is let go between bursts of speech.
pub const IDLE_UNLOAD: std::time::Duration = std::time::Duration::from_secs(120);

/// The kinds of message speech-dispatcher asks a module to speak.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MessageKind {
    Text,
    Char,
    Key,
    SoundIcon,
}

/// Map speech-dispatcher's `rate` (-100..100, 0 normal) to a speed factor:
/// 2^(rate/100), so -100 is half speed and 100 double.
pub fn rate_to_speed(rate: i32) -> f32 {
    2f32.powf(rate.clamp(-100, 100) as f32 / 100.0)
}

/// Turn the SSML speech-dispatcher sends into the plain text the model reads:
/// drop tags, decode the five XML entities, collapse whitespace.
pub fn strip_ssml(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    let mut in_tag = false;
    for c in s.chars() {
        match (in_tag, c) {
            (false, '<') => {
                in_tag = true;
                out.push(' ');
            }
            (true, '>') => in_tag = false,
            (true, _) => {}
            (false, c) => out.push(c),
        }
    }
    let decoded = out
        .replace("&lt;", "<")
        .replace("&gt;", ">")
        .replace("&quot;", "\"")
        .replace("&apos;", "'")
        .replace("&amp;", "&");
    decoded.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// speech-dispatcher's symbolic voice types mapped onto KittenTTS voices.
/// The male/female split follows the voice names (eleanor..diana, otis..danny);
/// it has not been checked by ear.
pub fn voice_for_type(voice_type: &str, voices: &[String]) -> Option<String> {
    const FEMALE: [&str; 3] = ["eleanor", "martha", "serena"];
    const MALE: [&str; 3] = ["max", "otis", "vincent"];
    const CHILD: [&str; 2] = ["iris", "danny"];
    let t = voice_type.to_ascii_uppercase();
    let pick = |list: &[&str], n: usize| list.get(n.saturating_sub(1)).map(|s| s.to_string());
    let n = t
        .trim_start_matches(|c: char| !c.is_ascii_digit())
        .parse::<usize>()
        .unwrap_or(1);
    let name = if t.starts_with("CHILD_FEMALE") {
        pick(&CHILD[..1], 1)
    } else if t.starts_with("CHILD_MALE") {
        pick(&CHILD[1..], 1)
    } else if t.starts_with("FEMALE") {
        pick(&FEMALE, n)
    } else if t.starts_with("MALE") {
        pick(&MALE, n)
    } else {
        None
    }?;
    voices.iter().any(|v| *v == name).then_some(name)
}

/// One `705` frame: the header lines, then the PCM after `705-AUDIO\0` with
/// HDLC escaping (each `\n` or 0x7d becomes 0x7d and the byte with bit 5
/// flipped), then `\n705 AUDIO\n`. Little-endian 16-bit mono.
pub fn audio_frame(samples: &[i16]) -> Vec<u8> {
    let mut out = format!(
        "705-bits=16\n705-num_channels=1\n705-sample_rate={SAMPLE_RATE}\n705-num_samples={}\n705-big_endian=0\n705-AUDIO",
        samples.len()
    )
    .into_bytes();
    out.push(0);
    for s in samples {
        for b in s.to_le_bytes() {
            if b == b'\n' || b == 0x7d {
                out.push(0x7d);
                out.push(b ^ 0x20);
            } else {
                out.push(b);
            }
        }
    }
    out.extend_from_slice(b"\n705 AUDIO\n");
    out
}

/// Float samples to 16-bit PCM, scaled the way the WAV writer does.
pub fn to_pcm16(samples: &[f32]) -> Vec<i16> {
    samples
        .iter()
        .map(|s| (s.clamp(-1.0, 1.0) * 32768.0).round().clamp(-32768.0, 32767.0) as i16)
        .collect()
}

/// Lines from speech-dispatcher (without their `\n`), and lines put back to be
/// handled after an utterance.
struct Input {
    rx: Receiver<String>,
    pending: VecDeque<String>,
}

impl Input {
    fn next(&mut self) -> Option<String> {
        self.pending.pop_front().or_else(|| self.rx.recv().ok())
    }

    /// The next line, calling `on_idle` once if none comes within `idle`.
    fn next_or_idle(&mut self, idle: std::time::Duration, on_idle: impl FnOnce()) -> Option<String> {
        if let Some(l) = self.pending.pop_front() {
            return Some(l);
        }
        match self.rx.recv_timeout(idle) {
            Ok(l) => Some(l),
            Err(RecvTimeoutError::Disconnected) => None,
            Err(RecvTimeoutError::Timeout) => {
                on_idle();
                self.rx.recv().ok()
            }
        }
    }

    /// A line already waiting, without blocking.
    fn poll(&mut self) -> Option<String> {
        if let Some(l) = self.pending.pop_front() {
            return Some(l);
        }
        match self.rx.try_recv() {
            Ok(l) => Some(l),
            Err(TryRecvError::Empty | TryRecvError::Disconnected) => None,
        }
    }

    /// A `key=value` block ending in `.`. `None` at end of input.
    fn params(&mut self) -> Option<Vec<(String, String)>> {
        let mut out = Vec::new();
        loop {
            let line = self.next()?;
            if line == "." {
                return Some(out);
            }
            match line.split_once('=') {
                Some((k, v)) => out.push((k.to_string(), v.to_string())),
                None => out.push((line, String::new())),
            }
        }
    }

    /// A message body ending in `.`, with the leading-dot escape undone.
    /// Returns the text and its line count. `None` at end of input.
    fn body(&mut self) -> Option<(String, usize)> {
        let mut lines = Vec::new();
        loop {
            let line = self.next()?;
            if line == "." {
                return Some((lines.join("\n"), lines.len()));
            }
            lines.push(line.strip_prefix('.').map(str::to_string).unwrap_or(line));
        }
    }
}

/// The module's state between commands.
pub struct Module<E: Engine> {
    engine: E,
    voice: String,
    speed: f32,
}

impl<E: Engine> Module<E> {
    pub fn new(engine: E) -> Self {
        let voice = engine.voices().into_iter().next().unwrap_or_default();
        Module { engine, voice, speed: 1.0 }
    }

    pub fn voice(&self) -> &str {
        &self.voice
    }

    pub fn speed(&self) -> f32 {
        self.speed
    }

    /// Apply one `SET` parameter. Unknown or unsupported settings are
    /// accepted and ignored (the model has no pitch or volume control), so
    /// speech-dispatcher never sees an error for them.
    pub fn set(&mut self, key: &str, value: &str) -> Result<(), ()> {
        match key {
            "rate" => {
                let r: i32 = value.trim().parse().map_err(|_| ())?;
                self.speed = rate_to_speed(r);
            }
            "synthesis_voice" => {
                let v = value.trim().to_lowercase();
                if self.engine.voices().contains(&v) {
                    self.voice = v;
                }
            }
            "voice" => {
                if let Some(v) = voice_for_type(value.trim(), &self.engine.voices()) {
                    self.voice = v;
                }
            }
            _ => {}
        }
        Ok(())
    }
}

/// Run the module: `lines` are speech-dispatcher's lines (a reader thread
/// feeds them), replies go to `out`. `init` loads the engine when `INIT`
/// arrives. Returns the process exit code.
pub fn run<E: Engine>(
    lines: Receiver<String>,
    out: &mut impl Write,
    init: impl FnOnce() -> Result<E, String>,
) -> i32 {
    run_with_idle(lines, out, init, IDLE_UNLOAD)
}

/// [`run`] with the idle delay given (the tests shorten it).
pub fn run_with_idle<E: Engine>(
    lines: Receiver<String>,
    out: &mut impl Write,
    init: impl FnOnce() -> Result<E, String>,
    idle: std::time::Duration,
) -> i32 {
    let mut input = Input { rx: lines, pending: VecDeque::new() };
    match input.next() {
        Some(l) if l == "INIT" => {}
        _ => {
            eprintln!("sd_kitten: the server did not start with INIT");
            return 3;
        }
    }
    let mut module = match init() {
        Ok(engine) => {
            send(out, "299-say: KittenTTS 2 loaded\n299 OK LOADED SUCCESSFULLY\n");
            Module::new(engine)
        }
        Err(e) => {
            let e = e.replace('\n', " ");
            send(out, &format!("399-{e}\n399 ERR CANT INIT MODULE\n"));
            return 1;
        }
    };

    loop {
        let Some(line) = input.next_or_idle(idle, || module.engine.idle()) else { break };
        let kind = match line.as_str() {
            "SPEAK" => Some(MessageKind::Text),
            "CHAR" => Some(MessageKind::Char),
            "KEY" => Some(MessageKind::Key),
            "SOUND_ICON" => Some(MessageKind::SoundIcon),
            _ => None,
        };
        if let Some(kind) = kind {
            send(out, "202 OK RECEIVING MESSAGE\n");
            let Some((text, nlines)) = input.body() else { break };
            if text.is_empty() {
                send(out, "301 ERROR CANT SPEAK\n");
            } else if kind != MessageKind::Text && nlines > 1 {
                send(out, "305 DATA MORE THAN ONE LINE\n");
            } else {
                speak(&mut module, &mut input, out, kind, &text);
            }
            continue;
        }
        match line.as_str() {
            // Nothing is playing between utterances: nothing to report.
            "STOP" | "PAUSE" => {}
            "SET" => {
                send(out, "203 OK RECEIVING SETTINGS\n");
                let Some(params) = input.params() else { break };
                let bad = params.iter().any(|(k, v)| module.set(k, v).is_err());
                if bad {
                    send(out, "303 ERROR INVALID PARAMETER OR VALUE\n");
                } else {
                    send(out, "203 OK SETTINGS RECEIVED\n");
                }
            }
            "AUDIO" => {
                send(out, "207 OK RECEIVING AUDIO SETTINGS\n");
                let Some(params) = input.params() else { break };
                // Only server-side audio: speechd plays what we render.
                let ok = params
                    .iter()
                    .all(|(k, v)| k == "audio_output_method" && v == "server");
                if ok {
                    send(out, "203 OK AUDIO INITIALIZED\n");
                } else {
                    send(out, "303 ERROR INVALID PARAMETER OR VALUE\n");
                }
            }
            "LOGLEVEL" => {
                send(out, "207 OK RECEIVING LOGLEVEL SETTINGS\n");
                if input.params().is_none() {
                    break;
                }
                send(out, "203 OK LOGLEVEL SET\n");
            }
            "QUIT" => {
                send(out, "210 OK QUIT\n");
                return 0;
            }
            l if l.starts_with("LIST VOICES") => {
                send(out, &list_voices(l, &module.engine.voices()));
            }
            l if l.starts_with("DEBUG") => {
                let mut w = l.split_whitespace().skip(1);
                let reply = match (w.next(), w.next()) {
                    (Some("ON"), Some(_)) => "200 OK DEBUGGING ON\n",
                    (Some("OFF"), _) => "200 OK DEBUGGING OFF\n",
                    _ => "302 ERROR BAD SYNTAX\n",
                };
                send(out, reply);
            }
            _ => send(out, "300 ERR UNKNOWN COMMAND\n"),
        }
    }
    0
}

/// `LIST VOICES [lang [variant]]`: every voice is English, variant none.
fn list_voices(line: &str, voices: &[String]) -> String {
    let mut w = line.split_whitespace().skip(2);
    let lang = w.next();
    let variant = w.next();
    let lang_ok = lang.is_none_or(|l| {
        let l = l.to_ascii_lowercase();
        l == "en" || l.starts_with("en-") || l.starts_with("en_")
    });
    let variant_ok = variant.is_none_or(|v| v.eq_ignore_ascii_case("none"));
    if !lang_ok || !variant_ok || voices.is_empty() {
        return "304 CANT LIST VOICES\n".to_string();
    }
    let mut s = String::new();
    for v in voices {
        s.push_str(&format!("200-{v}\ten\tnone\n"));
    }
    s.push_str("200 OK VOICE LIST SENT\n");
    s
}

/// Speak one message: `200 OK SPEAKING`, `701 BEGIN`, the audio frames, then
/// `702 END`, or `703 STOP` / `704 PAUSE` if told to between frames.
fn speak<E: Engine>(
    module: &mut Module<E>,
    input: &mut Input,
    out: &mut impl Write,
    kind: MessageKind,
    text: &str,
) {
    send(out, "200 OK SPEAKING\n701 BEGIN\n");
    let text = match kind {
        MessageKind::Text => strip_ssml(text),
        MessageKind::Char | MessageKind::Key if text == "space" => "space".to_string(),
        MessageKind::Char | MessageKind::Key => text.replace('_', " "),
        // No sound files to play: an icon is silent.
        MessageKind::SoundIcon => String::new(),
    };
    let chunks = if text.trim().is_empty() {
        Vec::new()
    } else {
        match module.engine.chunks(&text) {
            Ok(c) => c,
            Err(e) => {
                eprintln!("sd_kitten: {e}");
                Vec::new()
            }
        }
    };
    let (voice, speed) = (module.voice.clone(), module.speed);
    let mut gap = 0;
    for (i, (chunk, gap_after)) in chunks.iter().enumerate() {
        if let Some(stop) = interrupted(input) {
            send(out, stop);
            return;
        }
        let samples = match module.engine.render(chunk, &voice, speed, i == 0) {
            Ok(s) => s,
            Err(e) => {
                eprintln!("sd_kitten: synthesis failed: {e}");
                break;
            }
        };
        // The previous chunk's pause goes in front of this one, so nothing
        // trails the last chunk.
        let mut pcm = vec![0i16; gap];
        pcm.extend(to_pcm16(&samples));
        gap = *gap_after;
        for frame in pcm.chunks(FRAME_BYTES / 2) {
            if let Some(stop) = interrupted(input) {
                send(out, stop);
                return;
            }
            send_bytes(out, &audio_frame(frame));
        }
    }
    send(out, "702 END\n");
}

/// A STOP or PAUSE waiting on stdin, as the event to report. Any other line
/// is kept for after the utterance.
fn interrupted(input: &mut Input) -> Option<&'static str> {
    let mut kept = Vec::new();
    let mut event = None;
    while let Some(l) = input.poll() {
        match l.as_str() {
            "STOP" => event = Some("703 STOP\n"),
            "PAUSE" => event = event.or(Some("704 PAUSE\n")),
            _ => {
                kept.push(l);
                break;
            }
        }
    }
    for l in kept.into_iter().rev() {
        input.pending.push_front(l);
    }
    event
}

fn send(out: &mut impl Write, s: &str) {
    send_bytes(out, s.as_bytes());
}

fn send_bytes(out: &mut impl Write, b: &[u8]) {
    let _ = out.write_all(b);
    let _ = out.flush();
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::mpsc::channel;

    /// Two "voices"; every chunk renders to a fixed ramp so frames are
    /// predictable. Text is split into one chunk per sentence.
    struct Fake {
        rendered: Vec<(Vec<i64>, String, f32, bool)>,
        samples: usize,
    }

    impl Engine for Fake {
        fn voices(&self) -> Vec<String> {
            vec!["eleanor".into(), "max".into()]
        }
        fn chunks(&mut self, text: &str) -> Result<Vec<(Vec<i64>, usize)>, String> {
            Ok(text
                .split('.')
                .filter(|s| !s.trim().is_empty())
                .map(|s| (vec![s.trim().len() as i64], 3600))
                .collect())
        }
        fn render(&mut self, chunk: &[i64], voice: &str, speed: f32, first: bool) -> Result<Vec<f32>, String> {
            self.rendered.push((chunk.to_vec(), voice.to_string(), speed, first));
            Ok(vec![0.25; self.samples])
        }
    }

    fn drive(script: &[&str], samples: usize) -> (i32, String) {
        let (tx, rx) = channel();
        for l in script {
            tx.send(l.to_string()).unwrap();
        }
        drop(tx);
        let mut out = Vec::new();
        let code = run(rx, &mut out, || Ok(Fake { rendered: Vec::new(), samples }));
        (code, String::from_utf8_lossy(&out).into_owned())
    }

    #[test]
    fn init_handshake_and_quit() {
        let (code, out) = drive(&["INIT", "QUIT"], 10);
        assert_eq!(code, 0);
        assert_eq!(out, "299-say: KittenTTS 2 loaded\n299 OK LOADED SUCCESSFULLY\n210 OK QUIT\n");
    }

    #[test]
    fn init_failure_is_reported_on_one_line() {
        let (tx, rx) = channel();
        tx.send("INIT".to_string()).unwrap();
        let mut out = Vec::new();
        let code = run::<Fake>(rx, &mut out, || Err("no model at /x\nreally".into()));
        assert_eq!(code, 1);
        assert_eq!(String::from_utf8(out).unwrap(), "399-no model at /x really\n399 ERR CANT INIT MODULE\n");
    }

    #[test]
    fn must_start_with_init() {
        let (code, out) = drive(&["SPEAK"], 10);
        assert_eq!(code, 3);
        assert!(out.is_empty());
    }

    #[test]
    fn audio_accepts_only_server_output() {
        let (_, out) = drive(&["INIT", "AUDIO", "audio_output_method=server", ".", "QUIT"], 10);
        assert!(out.contains("207 OK RECEIVING AUDIO SETTINGS\n203 OK AUDIO INITIALIZED\n"));
        let (_, out) = drive(&["INIT", "AUDIO", "audio_output_method=pulse", ".", "QUIT"], 10);
        assert!(out.contains("207 OK RECEIVING AUDIO SETTINGS\n303 ERROR INVALID PARAMETER OR VALUE\n"));
    }

    #[test]
    fn set_rate_and_voices() {
        let (_, out) = drive(
            &["INIT", "SET", "rate=100", "synthesis_voice=Max", "pitch=20", "punctuation_mode=some", ".",
              "SPEAK", "Hi.", ".", "QUIT"],
            4,
        );
        assert!(out.contains("203 OK RECEIVING SETTINGS\n203 OK SETTINGS RECEIVED\n"));
        // A bad rate is an invalid value.
        let (_, out) = drive(&["INIT", "SET", "rate=fast", ".", "QUIT"], 4);
        assert!(out.contains("303 ERROR INVALID PARAMETER OR VALUE"));
    }

    #[test]
    fn module_applies_settings() {
        let mut m = Module::new(Fake { rendered: Vec::new(), samples: 1 });
        assert_eq!(m.voice(), "eleanor");
        m.set("synthesis_voice", "MAX").unwrap();
        assert_eq!(m.voice(), "max");
        m.set("synthesis_voice", "nobody").unwrap();
        assert_eq!(m.voice(), "max");
        m.set("voice", "FEMALE1").unwrap();
        assert_eq!(m.voice(), "eleanor");
        m.set("rate", "-100").unwrap();
        assert!((m.speed() - 0.5).abs() < 1e-6);
        assert!(m.set("rate", "x").is_err());
    }

    #[test]
    fn speak_sends_begin_frames_end() {
        // 6000 samples = 12000 bytes: two frames (5000 + 1000 samples).
        let (_, out) = drive(&["INIT", "SPEAK", "<speak>Hello there</speak>", ".", "QUIT"], 6000);
        let i = out.find("202 OK RECEIVING MESSAGE\n200 OK SPEAKING\n701 BEGIN\n").unwrap();
        assert_eq!(out[i..].matches("705 AUDIO\n").count(), 2);
        assert!(out.contains("705-num_samples=5000\n"));
        assert!(out.contains("705-num_samples=1000\n"));
        assert!(out.ends_with("702 END\n210 OK QUIT\n"));
    }

    #[test]
    fn second_chunk_starts_with_a_gap() {
        let (_, out) = drive(&["INIT", "SPEAK", "One. Two.", ".", "QUIT"], 100);
        // chunk 1: 100 samples; chunk 2: 3600 silence + 100 = 3700.
        assert!(out.contains("705-num_samples=100\n"));
        assert!(out.contains("705-num_samples=3700\n"));
    }

    #[test]
    fn stop_between_frames_reports_stop() {
        // STOP is already waiting when speaking starts, so no frame is sent.
        let (_, out) = drive(&["INIT", "SPEAK", "Long text", ".", "STOP", "QUIT"], 50_000);
        assert!(out.contains("701 BEGIN\n703 STOP\n"));
        assert!(!out.contains("705 AUDIO"));
        assert!(!out.contains("702 END"));
        // The QUIT after it is still handled.
        assert!(out.ends_with("210 OK QUIT\n"));
    }

    #[test]
    fn empty_and_multiline_messages() {
        let (_, out) = drive(&["INIT", "SPEAK", ".", "QUIT"], 10);
        assert!(out.contains("202 OK RECEIVING MESSAGE\n301 ERROR CANT SPEAK\n"));
        let (_, out) = drive(&["INIT", "CHAR", "a", "b", ".", "QUIT"], 10);
        assert!(out.contains("305 DATA MORE THAN ONE LINE"));
        // A leading dot is escaped as two.
        let (tx, rx) = channel();
        for l in ["..hidden", "."] {
            tx.send(l.to_string()).unwrap();
        }
        drop(tx);
        let mut input = Input { rx, pending: VecDeque::new() };
        assert_eq!(input.body().unwrap(), (".hidden".to_string(), 1));
    }

    #[test]
    fn sound_icon_is_silent() {
        let (_, out) = drive(&["INIT", "SOUND_ICON", "message", ".", "QUIT"], 10);
        assert!(out.contains("200 OK SPEAKING\n701 BEGIN\n702 END\n"));
        assert!(!out.contains("705"));
    }

    #[test]
    fn list_voices_filters_by_language() {
        let (_, out) = drive(&["INIT", "LIST VOICES", "QUIT"], 1);
        assert!(out.contains("200-eleanor\ten\tnone\n200-max\ten\tnone\n200 OK VOICE LIST SENT\n"));
        let (_, out) = drive(&["INIT", "LIST VOICES en-US", "QUIT"], 1);
        assert!(out.contains("200 OK VOICE LIST SENT"));
        let (_, out) = drive(&["INIT", "LIST VOICES de", "QUIT"], 1);
        assert!(out.contains("304 CANT LIST VOICES"));
    }

    #[test]
    fn misc_commands() {
        let (_, out) = drive(&["INIT", "LOGLEVEL", "log_level=5", ".", "DEBUG OFF", "DEBUG", "BOGUS", "STOP", "QUIT"], 1);
        assert!(out.contains("207 OK RECEIVING LOGLEVEL SETTINGS\n203 OK LOGLEVEL SET\n"));
        assert!(out.contains("200 OK DEBUGGING OFF\n302 ERROR BAD SYNTAX\n300 ERR UNKNOWN COMMAND\n"));
        // STOP while idle says nothing.
        assert!(out.ends_with("300 ERR UNKNOWN COMMAND\n210 OK QUIT\n"));
    }

    #[test]
    fn frames_escape_newline_and_escape_bytes() {
        // 0x0a7d as LE bytes: 7d 0a -> 7d 5d 7d 2a.
        let f = audio_frame(&[0x0a7d]);
        let start = f.iter().position(|&b| b == 0).unwrap() + 1;
        assert_eq!(&f[start..start + 4], &[0x7d, 0x5d, 0x7d, 0x2a]);
        assert!(f.ends_with(b"\n705 AUDIO\n"));
        let head = String::from_utf8_lossy(&f[..start - 1]);
        assert_eq!(
            head,
            "705-bits=16\n705-num_channels=1\n705-sample_rate=24000\n705-num_samples=1\n705-big_endian=0\n705-AUDIO"
        );
    }

    #[test]
    fn ssml_and_rate_helpers() {
        assert_eq!(strip_ssml("<speak>Tom &amp; Jerry <mark name=\"x\"/>run</speak>"), "Tom & Jerry run");
        assert_eq!(strip_ssml("1 &lt; 2"), "1 < 2");
        assert!((rate_to_speed(0) - 1.0).abs() < 1e-6);
        assert!((rate_to_speed(100) - 2.0).abs() < 1e-6);
        assert!((rate_to_speed(-500) - 0.5).abs() < 1e-6);
        assert_eq!(to_pcm16(&[1.5, -1.5, 0.0]), vec![32767, -32768, 0]);
        let v: Vec<String> = ["eleanor", "max", "otis"].iter().map(|s| s.to_string()).collect();
        assert_eq!(voice_for_type("MALE2", &v).as_deref(), Some("otis"));
        assert_eq!(voice_for_type("male1", &v).as_deref(), Some("max"));
        assert_eq!(voice_for_type("FEMALE3", &v), None); // serena not in this list
        assert_eq!(voice_for_type("ROBOT", &v), None);
    }

    /// Counts `idle` calls; renders nothing.
    struct Idler(std::sync::Arc<std::sync::atomic::AtomicUsize>);

    impl Engine for Idler {
        fn voices(&self) -> Vec<String> {
            vec!["eleanor".into()]
        }
        fn chunks(&mut self, _: &str) -> Result<Vec<(Vec<i64>, usize)>, String> {
            Ok(Vec::new())
        }
        fn render(&mut self, _: &[i64], _: &str, _: f32, _: bool) -> Result<Vec<f32>, String> {
            Ok(Vec::new())
        }
        fn idle(&mut self) {
            self.0.fetch_add(1, std::sync::atomic::Ordering::SeqCst);
        }
    }

    #[test]
    fn idle_is_called_once_per_quiet_spell() {
        use std::sync::atomic::{AtomicUsize, Ordering};
        use std::time::Duration;
        let count = std::sync::Arc::new(AtomicUsize::new(0));
        let (tx, rx) = channel();
        let c = count.clone();
        let t = std::thread::spawn(move || {
            let mut out = Vec::new();
            run_with_idle(rx, &mut out, || Ok(Idler(c)), Duration::from_millis(20))
        });
        tx.send("INIT".to_string()).unwrap();
        std::thread::sleep(Duration::from_millis(150));
        // One quiet spell, however long: one call.
        assert_eq!(count.load(Ordering::SeqCst), 1);
        tx.send("SPEAK".to_string()).unwrap();
        tx.send("Hi.".to_string()).unwrap();
        tx.send(".".to_string()).unwrap();
        std::thread::sleep(Duration::from_millis(150));
        assert_eq!(count.load(Ordering::SeqCst), 2);
        tx.send("QUIT".to_string()).unwrap();
        assert_eq!(t.join().unwrap(), 0);
    }
}
