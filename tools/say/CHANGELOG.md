# Changelog

All notable changes to `say` are documented in this file.

## [0.1.0] - 2026-12-02

### Added
- Imported from kitten-say (`~/Personal/kitten-say`, 86daf65): the KittenTTS 2
  front end (normalisation, lexicon cascade, char-level BART G2P) and ONNX
  synthesis, renamed `say`.
- **speech-dispatcher module mode** (`sd_kitten`, or `--speechd-module`): the
  speechd 0.12 module protocol with server-side audio (`705` frames), so
  speech-dispatcher plays, queues and stops; the model loads on the first
  message and is let go after 2 idle minutes (a running speech-dispatcher
  holds 43 MB, not 424). `rate` maps to speed, `synthesis_voice` and the symbolic voice
  types pick a voice, SSML is stripped.
- **The command goes through speech-dispatcher** when it is listening (SSIP,
  `src/ssip.rs`), so the model stays warm in `sd_kitten` and agents' speech
  queues; it waits for the END event. `--direct` (and `-o`, `-m`, `--threads`,
  `--keep`, `-l`) synthesise in the command.
- Tests against the official Python pipeline's outputs (normalisation 22/22
  exact; sentence phonemes 14/22 exact, mean similarity 0.988; BART 51/51;
  word pronunciations mean 0.915) and of the module protocol.

- **Streaming.** Text is synthesised a sentence at a time (only a sentence
  over 250 phonemes is cut, at its clauses), and the command pipes each chunk
  to `pw-play` as it is ready, so speech starts after the first sentence. The
  module sends each chunk as it is ready too. Cutting at clauses as well
  saved memory (840 MB against 1.33 GB) but slowed the pace: the model speaks
  every cut as the end of a thought (16.25 s against 13.95 s in one pass,
  14.78 s per sentence), and the operator heard it.

### Changed (from kitten-say)
- The model defaults to `/usr/share/say/kitten_tts_2_mini.onnx` (`-m` or
  `$SAY_MODEL` override it).
- Inference is tract 0.23.11, pure Rust, instead of ONNX Runtime (whose
  source, microsoft/onnxruntime, left GitHub in November 2026): no prebuilt
  download, no C++. tract-hir and tract-core are vendored with two fixes the
  model needs (`vendor/pengyos.diff`, divergence.toml -> tract-0.23.11-fork): a
  data-dependent Range length is asserted non-negative so its derived shapes
  simplify, and CumSum sums integers tract carries as TDim. Measured on
  beholaptop (Ryzen 6800H, 8 threads): 1.5x realtime against ONNX Runtime's
  2.5x, 2.9 s to load; malloc_trim after loading and after each chunk returns
  ~110 MB of freed heap.
- Usage errors exit 2.
- A missing model is an error that says where `say` looked and how to point
  it elsewhere (`-m`, `$SAY_MODEL`); tract's own errors show their causes. A
  player that fails is reported with its error and exit 1, not silence.
- `--keep` keeps what was played as a WAV in `$TMPDIR` (the command no longer
  writes a temporary WAV to play).
