# pengyos-lighting — spec

**Goal:** a person at the Desktop puts a light show on their keyboard, mouse,
fans and other RGB lights with a click, without a terminal and without the
OpenRGB app.

**Must:**
- Offer the built-in patterns as cards with a colour preview, and show which
  one is playing (also when it was started by `pengyos-rgb` or an agent).
- The cards are pengyos-rgb's example scenes, compiled in, so the window, the
  CLI and an agent offer one set (a test fails if an example has no card).
- Brightness (5–100%), applied by replaying the scene with a scaled
  `brightness`; "Keep after a restart" (keep / forget); Off.
- A colour of your own (fifteen swatches) with a motion: still, breathe, wave,
  twinkle, chase.
- List the devices and, for an addressable header (fans or strips on the
  motherboard), set its LED count; the playing scene is replayed so the new LEDs
  join in.
- Every request is one JSON line to `/run/pengyos-rgb.sock`, off the UI thread;
  errors are sentences that say what to check.
- Notice the person's own OpenRGB (a process of theirs named `openrgb`, or a login
  autostart entry that runs it), say that it fights Lighting for the devices, and
  offer to stop it starting at login (the entry is renamed, never deleted).
- Hold no privileges: the daemon (socket-activated, DynamicUser) does the work.

**Won't:** edit scene files (an agent or a text editor does that), per-key
painting, or run alongside the OpenRGB app (both would drive the devices).

## Tests

- `cargo test` (verify.toml): requests and answers, every preset parses as a
  named scene, every pengyos-rgb example has a card, brightness scaling, custom
  scenes, status and device parsing, LED counts.
- `scripts/tests/test_cosmic_app_wiring.py`: built, installed, launcher.
- By hand on a Desktop with RGB devices (done on behobasement 2026-12-08): a card
  plays, the custom row plays, the slider replays at the new brightness, Off,
  the keep toggle forgets and keeps, state started from the CLI shows up.
