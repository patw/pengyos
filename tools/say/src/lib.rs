//! `say`: text to speech with the KittenTTS 2 models (see spec.md).
//!
//! Everything but [`synth`] and [`engine`] is the model-free front end:
//! normalisation, phonemisation and the speech-dispatcher module protocol,
//! which the tests exercise with no model. [`synth`] runs the ONNX graph with
//! tract, in pure Rust.

pub mod assets;
pub mod bart;
pub mod engine;
pub mod espeak;
pub mod g2p;
pub mod norm;
pub mod npz;
pub mod num2words;
pub mod speechd;
pub mod ssip;
pub mod synth;

/// Where the image installs the model.
pub const DEFAULT_MODEL: &str = "/usr/share/say/kitten_tts_2_mini.onnx";

/// Why there is no model at `path`, for the user: what was looked for, and
/// how to point `say` elsewhere.
pub fn missing_model_message(path: &str) -> String {
    format!(
        "no model at {path} (the Desktop image installs it there; elsewhere, \
         point -m or $SAY_MODEL at kitten_tts_2_mini.onnx)"
    )
}

/// The model path: `-m` if given, else `$SAY_MODEL`, else [`DEFAULT_MODEL`].
pub fn model_path(flag: Option<&str>, env: Option<&str>) -> String {
    flag.filter(|s| !s.is_empty())
        .or(env.filter(|s| !s.is_empty()))
        .unwrap_or(DEFAULT_MODEL)
        .to_string()
}
