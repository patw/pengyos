//! `say`: text to speech with the KittenTTS 2 models (see spec.md).
//!
//! Everything but [`synth`] is the model-free front end: normalisation,
//! phonemisation and the speech-dispatcher module protocol, which the tests
//! exercise with no model and no ONNX Runtime. [`synth`] runs the ONNX graph,
//! loading ONNX Runtime at run time.

pub mod assets;
pub mod bart;
pub mod engine;
pub mod espeak;
pub mod g2p;
pub mod norm;
pub mod npz;
pub mod num2words;
pub mod speechd;
pub mod synth;

/// Where the image installs the model.
pub const DEFAULT_MODEL: &str = "/usr/share/say/kitten_tts_2_mini.onnx";
/// Where the image installs ONNX Runtime (package/onnxruntime).
pub const DEFAULT_ORT: &str = "/usr/lib/libonnxruntime.so.1";

/// The model path: `-m` if given, else `$SAY_MODEL`, else [`DEFAULT_MODEL`].
pub fn model_path(flag: Option<&str>, env: Option<&str>) -> String {
    flag.filter(|s| !s.is_empty())
        .or(env.filter(|s| !s.is_empty()))
        .unwrap_or(DEFAULT_MODEL)
        .to_string()
}

/// The ONNX Runtime library: `$ORT_DYLIB_PATH` if set, else [`DEFAULT_ORT`].
pub fn ort_path(env: Option<&str>) -> String {
    env.filter(|s| !s.is_empty()).unwrap_or(DEFAULT_ORT).to_string()
}
