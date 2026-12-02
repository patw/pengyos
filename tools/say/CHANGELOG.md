# Changelog

All notable changes to `say` are documented in this file.

## [0.1.0] - 2026-12-02

### Added
- Imported from kitten-say (`~/Personal/kitten-say`, 86daf65): the KittenTTS 2
  front end (normalisation, lexicon cascade, char-level BART G2P) and ONNX
  synthesis, renamed `say`.
- **speech-dispatcher module mode** (`sd_kitten`, or `--speechd-module`): the
  speechd 0.12 module protocol with server-side audio (`705` frames), so
  speech-dispatcher plays, queues and stops; the model stays loaded between
  utterances. `rate` maps to speed, `synthesis_voice` and the symbolic voice
  types pick a voice, SSML is stripped.
- Tests against the official Python pipeline's outputs (normalisation 22/22
  exact; sentence phonemes 14/22 exact, mean similarity 0.988; BART 51/51;
  word pronunciations mean 0.915) and of the module protocol.

### Changed (from kitten-say)
- The model defaults to `/usr/share/say/kitten_tts_2_mini.onnx` (`-m` or
  `$SAY_MODEL` override it).
- ONNX Runtime is loaded at run time (`ort` `load-dynamic`) from
  `/usr/lib/libonnxruntime.so.1` (`$ORT_DYLIB_PATH` overrides), the image's
  from-source build. The prebuilt download (`download-binaries`) is gone.
- Usage errors exit 2.
