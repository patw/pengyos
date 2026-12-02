//! The real [`speechd::Engine`](crate::speechd::Engine): the front end plus
//! the ONNX session, loaded once and kept for every utterance.

use crate::assets::{Lexicon, Vocab};
use crate::bart::Bart;
use crate::g2p::{self, Frontend};
use crate::synth::Synth;

pub struct Kitten {
    vocab: Vocab,
    lex: Lexicon,
    bart: Bart,
    synth: Synth,
    voices: Vec<String>,
}

impl Kitten {
    /// Load the embedded front end and English voices, and the model at
    /// `model`, optimised once with tract.
    pub fn load(model: &str, threads: usize) -> Result<Kitten, String> {
        if !std::path::Path::new(model).exists() {
            return Err(crate::missing_model_message(model));
        }
        let voices = crate::npz::voices_from_npz(&crate::assets::gunzip(crate::assets::VOICES_GZ));
        if voices.is_empty() {
            return Err("the embedded voice packs could not be parsed".into());
        }
        let names = voices.iter().map(|(k, _, _)| k.clone()).collect();
        let synth = Synth::new(model, voices, threads).map_err(|e| e.to_string())?;
        Ok(Kitten {
            vocab: Vocab::load(),
            lex: Lexicon::load(),
            bart: Bart::load(),
            synth,
            voices: names,
        })
    }
}

impl crate::speechd::Engine for Kitten {
    fn voices(&self) -> Vec<String> {
        self.voices.clone()
    }

    fn chunks(&self, text: &str) -> Vec<(Vec<i64>, usize)> {
        let fe = Frontend { lex: &self.lex, bart: &self.bart, reduced: true };
        fe.chunks(text)
            .iter()
            .map(|c| (g2p::tokens_for(c, &self.vocab), g2p::gap_after(c)))
            .collect()
    }

    fn render(&mut self, chunk: &[i64], voice: &str, speed: f32, first: bool) -> Result<Vec<f32>, String> {
        self.synth.render_chunk(chunk, voice, speed, first).map_err(|e| e.to_string())
    }
}
