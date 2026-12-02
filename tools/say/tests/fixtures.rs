//! The front end against the official KittenTTS 2 Python pipeline. The
//! fixtures in tests/fixtures/ are that pipeline's outputs (see NOTICE); none
//! of these tests needs the model or ONNX Runtime.

use say::assets::{Lexicon, Vocab};
use say::bart::Bart;
use say::g2p::{self, Frontend};
use say::norm;
use serde_json::Value;

fn fixture(name: &str) -> Value {
    let path = format!("{}/tests/fixtures/{name}", env!("CARGO_MANIFEST_DIR"));
    serde_json::from_str(&std::fs::read_to_string(&path).unwrap()).unwrap()
}

/// Character-level similarity in 0..1 (1 - edit distance / longer length).
fn similarity(a: &str, b: &str) -> f64 {
    let a: Vec<char> = a.chars().collect();
    let b: Vec<char> = b.chars().collect();
    let mut prev: Vec<usize> = (0..=b.len()).collect();
    for (i, ca) in a.iter().enumerate() {
        let mut cur = vec![i + 1; b.len() + 1];
        for (j, cb) in b.iter().enumerate() {
            cur[j + 1] = (prev[j] + usize::from(ca != cb)).min(prev[j + 1] + 1).min(cur[j] + 1);
        }
        prev = cur;
    }
    1.0 - prev[b.len()] as f64 / a.len().max(b.len()).max(1) as f64
}

#[test]
fn normalisation_matches_the_reference_exactly() {
    let cases = fixture("norm.json");
    let cases = cases.as_array().unwrap();
    assert_eq!(cases.len(), 22);
    for c in cases {
        let input = c["in"].as_str().unwrap();
        assert_eq!(norm::normalize(input), c["out"].as_str().unwrap(), "input: {input}");
    }
}

#[test]
fn phoneme_chunks_track_the_reference_and_stay_in_the_vocabulary() {
    let vocab = Vocab::load();
    let lex = Lexicon::load();
    let bart = Bart::load();
    let fe = Frontend { lex: &lex, bart: &bart, reduced: true };
    let cases = fixture("phonemes.json");
    let cases = cases.as_array().unwrap();
    let (mut exact, mut sim_sum, mut n) = (0, 0.0, 0);
    for c in cases {
        let text = c["text"].as_str().unwrap();
        let ours = fe.chunks(text);
        let theirs: Vec<&str> = c["chunks"].as_array().unwrap().iter().map(|v| v.as_str().unwrap()).collect();
        // Every phoneme the front end emits must be one the model knows:
        // tokens_for drops unknown symbols, so the counts would differ.
        for chunk in &ours {
            let tokens = g2p::tokens_for(chunk, &vocab);
            let known = chunk.chars().filter(|ch| vocab.map.contains_key(ch)).count();
            assert_eq!(known, chunk.chars().count(), "out-of-vocabulary phoneme in {chunk:?} ({text})");
            assert_eq!(tokens.len(), known + 3, "{chunk:?}");
        }
        let (a, b) = (ours.join(" "), theirs.join(" "));
        if a == b {
            exact += 1;
        }
        sim_sum += similarity(&a, &b);
        n += 1;
    }
    let mean = sim_sum / n as f64;
    eprintln!("phonemes: {exact}/{n} exact, mean similarity {mean:.3}");
    // kitten-say measured 14/22 exact, mean 0.991; the rest are dictionary
    // and stress-placement choices (README, "Checks against the reference").
    assert!(exact >= 14, "only {exact}/{n} sentences match exactly");
    assert!(mean >= 0.985, "mean similarity {mean:.3}");
}

#[test]
fn bart_g2p_matches_the_reference_on_nine_words_in_ten() {
    let bart = Bart::load();
    let words = fixture("bart.json");
    let words = words.as_object().unwrap();
    let exact = words
        .iter()
        .filter(|(w, ps)| bart.phonemes(w) == ps.as_str().unwrap())
        .count();
    eprintln!("bart: {exact}/{} exact", words.len());
    // kitten-say measured 47/51 against the transformers greedy decode.
    assert!(exact * 10 >= words.len() * 9, "only {exact}/{} words", words.len());
}

#[test]
fn word_pronunciations_track_the_reference() {
    let lex = Lexicon::load();
    let bart = Bart::load();
    let fe = Frontend { lex: &lex, bart: &bart, reduced: true };
    let words = fixture("say.json");
    let words = words.as_object().unwrap();
    let mut exact = 0;
    let mut sim = 0.0;
    for (w, v) in words {
        let ours = fe.word(w, &None, "");
        let theirs = v["phonemes"].as_str().unwrap();
        if ours == theirs {
            exact += 1;
        }
        sim += similarity(&ours, theirs);
    }
    let mean = sim / words.len() as f64;
    eprintln!("words: {exact}/{} exact, mean similarity {mean:.3}", words.len());
    assert!(mean >= THRESHOLD_WORD_SIM, "mean similarity {mean:.3}");
}

/// Measured 0.915 (39/51 exact) on import, 2026-12-02; the misses are
/// dictionary-variant and stress choices, as for sentences.
const THRESHOLD_WORD_SIM: f64 = 0.90;

#[test]
fn every_embedded_voice_loads() {
    let voices = say::npz::voices_from_npz(&say::assets::gunzip(say::assets::VOICES_GZ));
    let names: Vec<&str> = voices.iter().map(|(k, _, _)| k.as_str()).collect();
    assert_eq!(
        names,
        ["eleanor", "martha", "serena", "iris", "grace", "edith", "diana", "otis", "vincent", "max", "danny"]
    );
    for (name, data, cols) in &voices {
        assert!(*cols > 0 && data.len() % cols == 0 && !data.is_empty(), "{name}");
    }
}

#[test]
fn a_missing_model_says_how_to_point_at_one() {
    let m = say::missing_model_message("/usr/share/say/kitten_tts_2_mini.onnx");
    assert!(m.starts_with("no model at /usr/share/say/kitten_tts_2_mini.onnx"));
    assert!(m.contains("-m") && m.contains("$SAY_MODEL"));
}

#[test]
fn model_and_runtime_paths() {
    assert_eq!(say::model_path(None, None), say::DEFAULT_MODEL);
    assert_eq!(say::model_path(Some(""), Some("/m.onnx")), "/m.onnx");
    assert_eq!(say::model_path(Some("/a.onnx"), Some("/m.onnx")), "/a.onnx");
    assert_eq!(say::synth::thread_count(3), 3);
    assert!((1..=8).contains(&say::synth::thread_count(0)));
}
