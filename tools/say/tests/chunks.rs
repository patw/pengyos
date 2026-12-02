//! Streaming chunks: one per sentence, long sentences cut at clauses, every
//! chunk within the limit, and nothing lost or reordered.

use say::assets::Lexicon;
use say::bart::Bart;
use say::g2p::{self, split_chunks, Frontend, GAP_CLAUSE, GAP_SENTENCE, STREAM_PHON};

fn len(s: &str) -> usize {
    s.chars().count()
}

fn rejoin(chunks: &[String]) -> String {
    chunks.join(" ")
}

fn words(s: &str) -> String {
    s.split_whitespace().collect::<Vec<_>>().join(" ")
}

#[test]
fn one_chunk_per_sentence() {
    let ps = "hˈɛloʊ. hˌaʊ ɑɹ ju? ˈaɪm fˈaɪn!";
    assert_eq!(split_chunks(ps, 100), ["hˈɛloʊ.", "hˌaʊ ɑɹ ju?", "ˈaɪm fˈaɪn!"]);
}

#[test]
fn a_long_sentence_is_cut_after_clauses_and_packed() {
    let ps = "aaaa bbbb, cccc dddd, eeee ffff; gggg hhhh.";
    let c = split_chunks(ps, 22);
    assert_eq!(c, ["aaaa bbbb, cccc dddd,", "eeee ffff; gggg hhhh."]);
    assert!(c.iter().all(|x| len(x) <= 22));
    assert_eq!(g2p::gap_after(&c[0]), GAP_CLAUSE);
    assert_eq!(g2p::gap_after(&c[1]), GAP_SENTENCE);
}

#[test]
fn a_clause_without_punctuation_is_cut_at_spaces() {
    let ps = "one two three four five six seven eight nine ten.";
    let c = split_chunks(ps, 15);
    assert!(c.iter().all(|x| len(x) <= 15), "{c:?}");
    assert_eq!(words(&rejoin(&c)), words(ps));
    // A single word longer than the limit stays whole.
    assert_eq!(split_chunks("abcdefghij.", 4), ["abcdefghij."]);
}

#[test]
fn empty_and_unterminated_text() {
    assert!(split_chunks("", 100).is_empty());
    assert!(split_chunks("   ", 100).is_empty());
    assert_eq!(split_chunks("no full stop", 100), ["no full stop"]);
    assert_eq!(g2p::gap_after("no full stop"), GAP_CLAUSE);
}

#[test]
fn real_sentences_stay_within_the_limit_and_lose_nothing() {
    let lex = Lexicon::load();
    let bart = Bart::load();
    let fe = Frontend { lex: &lex, bart: &bart, reduced: true };
    let text = "This is a much longer paragraph of text, so that the decoder has to produce a great \
                deal more audio in a single chunk, which shows how its working memory grows with the \
                length of what it says, and whether that growth is linear. Short one. And a third!";
    let (ps, _) = fe.phonemize(text);
    let chunks = fe.chunks(text);
    // One chunk per sentence: the long first one is under the limit, and a
    // clause cut would slow the pace.
    assert_eq!(chunks.len(), 3, "{chunks:?}");
    for c in &chunks {
        assert!(len(c) <= STREAM_PHON, "{} phonemes: {c}", len(c));
    }
    assert_eq!(words(&rejoin(&chunks)), words(&ps));
    assert_eq!(chunks.last().map(|c| g2p::gap_after(c)), Some(GAP_SENTENCE));
}
