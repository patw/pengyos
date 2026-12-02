# say

Text to speech for PengyOS with the [KittenTTS 2 mini](https://huggingface.co/KittenML/kitten-tts-2-mini)
model: CPU only, offline. One binary, two faces:

- **`say`**, a command for agents and people;
- **`sd_kitten`**, the speech-dispatcher output module, which makes it the
  Desktop's system voice (Firefox's Web Speech API, `spd-say`, Chromium, …).

```sh
say "Build finished"                  # speak it
echo "piped text" | say               # from stdin
say -v max -s 1.2 "Faster, in Max's voice"
say -o hello.wav "Hello"              # write a 24 kHz mono WAV instead
say --voices                          # eleanor martha serena iris grace edith diana otis vincent max danny
spd-say "Hello"                       # the same voice, through speech-dispatcher
```

When speech-dispatcher is listening (on the Desktop it always is, socket
activated), `say` hands the text to it: the model is loaded once in
`sd_kitten` and stays warm between calls (a second call speaks in about the
time the speech takes), and speech from several agents is queued instead of
overlapping. `say` still returns only when its speech has ended. `-o`, `-m`,
`--threads`, `--keep`, `-l` and `--direct` synthesise in the command itself.

`say --help` lists every option. Exit codes: 0 done, 1 runtime error, 2 usage error.

## How it fits together

- The **front end** (text normalisation, the misaki/CMU lexicon cascade, a
  char-level BART G2P for unknown words) and the **voices** are embedded in the
  binary (`assets/`, see `NOTICE`).
- The **model** is `/usr/share/say/kitten_tts_2_mini.onnx` (82 MB, from
  `package/say`); `-m` or `$SAY_MODEL` override it.
- **Inference** is [tract](https://github.com/sonos/tract), pure Rust, with two
  small fixes carried in `vendor/` (`vendor/pengyos.diff`; divergence.toml ->
  `tract-0.23.11-fork`). Loading and optimising the model takes about 3 s; the
  speech-dispatcher module pays that once per burst of speech, the command on
  every run.
- As **`sd_kitten`** it speaks speech-dispatcher's module protocol and hands
  the audio back to speech-dispatcher, which plays it through PipeWire and owns
  queueing and stop. The model loads on the first message, stays loaded while
  speech keeps coming, and is let go after 2 idle minutes (424 MB to 43 MB).

English only on PengyOS: other languages need `espeak-ng`, which the image does
not ship.

Speech streams sentence by sentence, so it starts after the first sentence is
synthesised; only a sentence over ~15 s is cut at its commas, since every cut
slows the pace. Measured on beholaptop (Ryzen 6800H, 8 threads): 1.2-1.5x
realtime, 2.9 s for the command to load the model, and a peak of ~800 MB for
short sentences, ~1.3 GB for a long one.

## Building and testing

```sh
cargo test -q --locked        # no model, no audio device needed
cargo build --release --locked
```

The tests compare the front end with the official Python pipeline's outputs
(`tests/fixtures/`) and drive the module protocol with a fake engine.

`assets/` is regenerated from the model's Hugging Face snapshot and misaki with
`prep_assets.py` (see its `--help`).

## History

Imported from kitten-say (2026-12-02), a Rust port of the model's official
Python/ONNX front end. See `CHANGELOG.md`.

## Licence

MIT (see `LICENSE`). The embedded assets keep their sources' licences:
KittenTTS 2 (Apache-2.0), misaki (MIT), the CMU dictionary (BSD-2-Clause); see
`NOTICE`.
