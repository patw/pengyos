# pengyos-screen

An agent (or any program of the user) sees and drives the PengyOS Desktop, after
the person allowed it. See `spec.md` for why and for the consent model.

    pengyos-screen allow                  # at the desktop: COSMIC asks (pick the screen, Allow)
    pengyos-screen allow --output HDMI-A-1   # over SSH, nobody at the screen
    pengyos-screen shot                   # ~/.cache/pengyos-screen/shot.png 1920x1080
    pengyos-screen click 794 338          # pixels of that picture
    pengyos-screen type "hello"           # text as written, any layout
    pengyos-screen key ctrl+s             # keys and combos
    pengyos-screen drag 900 177 600 400
    pengyos-screen scroll 1100 600 --down 5
    pengyos-screen windows                # app id, title, and which has the focus
    pengyos-screen version                # this binary's version
    pengyos-screen shot --crop 410 150 1100 650 --scale 0.5   # a part, half size
    pengyos-screen shot --crop 280 40 460 34 --scale 2        # a part, twice as big
                                                             # (for reading small text)
    pengyos-screen wait                   # until the screen stops changing (0.3 s)
    pengyos-screen wait --change --region 986 220 500 80 --timeout 15
                                          # until that part changes, then settles
    pengyos-screen status [--json]
    pengyos-screen revoke

## How it works

    pengyos-screen CMD  --(one JSON line)-->  $XDG_RUNTIME_DIR/pengyos-screen/sock
        pengyos-screen.socket (user unit, enabled by `allow`) starts
        pengyos-screen serve: RemoteDesktop + ScreenCast portal session
            picture: the session's PipeWire stream, latest frame -> PNG
            input:   the portal's Notify* calls (cosmic-portal -> cosmic-comp, libei)
            windows: ext-foreign-toplevel-list-v1
        exits after 10 idle minutes (PENGYOS_SCREEN_IDLE seconds, for tests)

The grant is the portal's restore token in `~/.local/state/pengyos-screen/`
(renewed at every start) and its permission-store entry; `serve.log` is next to
it. The capture loop is adapted from `tools/pengyos-rdp-server`.

## Things learned on real hardware (behobasement, 26.11.33, 2026-11-28)

- **The first event of each libei device is lost**: cosmic-portal starts the
  device emulating on it and cosmic-comp drops it. A new session primes both
  devices (a Shift tap, a pointer move of 0,0) before any request.
- **COSMIC does not set logind's LockedHint.** The lock screen is
  cosmic-greeter's `$XDG_RUNTIME_DIR/cosmic-greeter-SESSION.lock`, which exists
  only while locked; input is refused while it does. Portal input otherwise
  reaches the lock screen.
- **COSMIC's dialog accepts Allow with no screen picked**, and then stores a
  keyboard-and-pointer grant with no output: the session has no picture. That grant
  is deleted and the message says to pick the screen.
- The dialog names the requester "Unknown Application": programs outside Flatpak
  have no app id for the portal.
- No screen-sharing indicator appeared in the COSMIC panel during a session.
- **`shot --json`'s `input` is not the cursor.** It is the coordinate space a
  pointer is sent in (it differs from `screen` when the desktop is scaled). It was
  named `pointer`, which every agent that read it took for the cursor's position;
  renamed in 0.3.0 after one did (2026-12-01, beholaptop).
- **COSMIC answers toplevel-info at version 1 only, and sends no geometry.** The
  v2+ path (`get_cosmic_toplevel`, the only one that carries a window's rectangle)
  gets no events back for a plain binary, with or without `wl_compositor` bound:
  cosmic-comp filters that protocol through `client_not_sandboxed`, and a program
  outside Flatpak has no security context to satisfy it. Binding **version 1** does
  work, and that is where `windows`' `focused` comes from. Consequence: no window
  geometry, so where a window is still comes from the picture.
- **Apps repaint on their own**: Machines' 3-second refresh changed pixels on a
  screen that looked still, so a whole-screen `wait --change` returned. Give
  `wait` the `--region` that matters. The settle time (0.3 s) is under a text
  cursor's 0.5 s blink, so a blinking cursor does not keep `wait` from returning.

## Build

Host-built like the RDP server (`scripts/build-cosmic.sh pengyos-screen`, into the
libcosmic apps' target dir; it links the host's libpipewire) and installed by the
Desktop post-build to `/usr/bin/pengyos-screen`. Tests: `cargo test --locked`.
