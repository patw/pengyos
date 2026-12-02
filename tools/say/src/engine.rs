//! The real [`speechd::Engine`](crate::speechd::Engine): the front end plus
//! the model, loaded on the first message and let go when the module has been
//! idle for [`IDLE_UNLOAD`](crate::speechd::IDLE_UNLOAD).

use crate::assets::{Lexicon, Vocab};
use crate::bart::Bart;
use crate::g2p::{self, Frontend};
use crate::synth::{self, Synth};

pub struct Kitten {
    model: String,
    threads: usize,
    voices: Vec<String>,
    loaded: Option<Loaded>,
}

/// What takes the memory: the front end's tables and the optimised model.
struct Loaded {
    vocab: Vocab,
    lex: Lexicon,
    bart: Bart,
    synth: Synth,
}

impl Kitten {
    /// Check that the model at `model` exists and read the embedded voice
    /// names. The model itself is loaded (and optimised with tract) when the
    /// first message comes, so a speech-dispatcher that is running but silent
    /// costs a few MB, not hundreds.
    pub fn load(model: &str, threads: usize) -> Result<Kitten, String> {
        if !std::path::Path::new(model).exists() {
            return Err(crate::missing_model_message(model));
        }
        let names: Vec<String> = embedded_voices().iter().map(|(k, _, _)| k.clone()).collect();
        if names.is_empty() {
            return Err("the embedded voice packs could not be parsed".into());
        }
        Ok(Kitten { model: model.to_string(), threads, voices: names, loaded: None })
    }

    fn loaded(&mut self) -> Result<&mut Loaded, String> {
        if self.loaded.is_none() {
            let synth = Synth::new(&self.model, embedded_voices(), self.threads).map_err(|e| e.to_string())?;
            self.loaded = Some(Loaded { vocab: Vocab::load(), lex: Lexicon::load(), bart: Bart::load(), synth });
        }
        Ok(self.loaded.as_mut().expect("just loaded"))
    }
}

fn embedded_voices() -> Vec<(String, Vec<f32>, usize)> {
    crate::npz::voices_from_npz(&crate::assets::gunzip(crate::assets::VOICES_GZ))
}

impl crate::speechd::Engine for Kitten {
    fn voices(&self) -> Vec<String> {
        self.voices.clone()
    }

    fn chunks(&mut self, text: &str) -> Result<Vec<(Vec<i64>, usize)>, String> {
        let l = self.loaded()?;
        let fe = Frontend { lex: &l.lex, bart: &l.bart, reduced: true };
        Ok(fe
            .chunks(text)
            .iter()
            .map(|c| (g2p::tokens_for(c, &l.vocab), g2p::gap_after(c)))
            .collect())
    }

    fn render(&mut self, chunk: &[i64], voice: &str, speed: f32, first: bool) -> Result<Vec<f32>, String> {
        self.loaded()?.synth.render_chunk(chunk, voice, speed, first).map_err(|e| e.to_string())
    }

    fn idle(&mut self) {
        if self.loaded.take().is_some() {
            synth::release_heap();
        }
    }
}
