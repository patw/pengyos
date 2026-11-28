# pengyos-screen — an agent can see and drive the desktop

Status: **built** (0.1.0, 2026-11-28), tested on behobasement (Desktop 26.11.33). Decided with the operator: screen and
mouse/keyboard control is a first-class part of the Desktop, because PengyOS is a
human/agent distro; it is off until the person allows it.

## Why
On 2026-11-28 an agent checking a Machines dialog on behobasement had no supported
way to look at or click the screen. It got there through two side doors that are
already open to every program the user runs: a hand-built `grim` (COSMIC lets any
client copy the screen through ext-image-copy-capture, with no prompt) and raw
`/dev/uinput` (the Steam controller rule gives the seat user write access, and that
input behaves like real hardware, lock screen included). Each agent would
rediscover that, or give up. The supported path already exists inside
`pengyos-rdp-server`: the RemoteDesktop portal, which COSMIC backs with libei for
input and a PipeWire stream for the picture, behind a consent the person gives.

## What it is
`pengyos-screen`, one binary on the Desktop editions:

    pengyos-screen status [--json]      allowed? a session open? locked? the output, its size
    pengyos-screen allow [--output NAME] the person's consent (below)
    pengyos-screen revoke               withdraw it: token and permission deleted, daemon stopped
    pengyos-screen shot [FILE]          PNG of the shared output (default
                                        ~/.cache/pengyos-screen/shot.png); prints path and size
    pengyos-screen click X Y [--right|--middle] [--double]
    pengyos-screen move X Y
    pengyos-screen drag X1 Y1 X2 Y2
    pengyos-screen scroll X Y [--up N|--down N]
    pengyos-screen type TEXT            text, layout-independent (keysyms)
    pengyos-screen key COMBO...         ctrl+s, Return, alt+F4, super, shift+Tab
    pengyos-screen windows [--json]     open windows: title, app id (ext-foreign-toplevel-list)
    pengyos-screen shot --crop X Y W H --scale 0.5   a part, smaller (0.2.0)
    pengyos-screen wait [--change] [--region X Y W H]  until it settles (0.2.0)

Coordinates are pixels of `shot`'s picture: the shared output in logical pixels,
top-left 0,0. `--json` where a program reads the answer.

## How
- **A daemon holds the portal session.** Starting one takes about a second, too
  slow for a look-click-look loop. `pengyos-screen.socket` (user unit, socket in
  `$XDG_RUNTIME_DIR/pengyos-screen/` 0700) starts `pengyos-screen serve` on the
  first request. It opens a RemoteDesktop + ScreenCast session (keyboard,
  pointer, one monitor) with the stored restore token, answers requests (one JSON
  line each way), and closes the session and exits after 10 idle minutes, so the
  capture (and COSMIC's indicator, if it shows one) lasts only while an agent works.
- **Picture**: the session's PipeWire stream, one frame on demand (SHM, RGBA or
  BGRx as the RDP server takes it), written as PNG.
- **Input**: the portal's Notify* calls, as the RDP server makes them: absolute
  pointer motion on the stream, buttons by evdev code, discrete scroll, keys by
  evdev keycode (`key`) and by keysym (`type`, so text does not depend on the
  keyboard layout).
- **Windows**: ext-foreign-toplevel-list-v1 (titles and app ids; Wayland gives no
  window geometry to clients, so positions come from the picture).

## Consent and its limits
- **Off by default.** Until `allow`, the socket unit is disabled and every command
  says how to allow it.
- **`allow` at the desktop** asks the portal, which shows COSMIC's own dialog to the
  person ("Allow remote control?", naming the requester "Unknown Application":
  programs outside Flatpak have no app id). They pick the screen's picture, then
  Allow; their answer is the grant (restore token in
  `~/.local/state/pengyos-screen/restore-token`, 0600). **Over SSH**, with nobody at
  the screen, `allow --output NAME` writes the same permission the portal stores
  for Allow, as `pengyos-remote approve` does for RDP (one connected output).
- **`revoke`** deletes the token and the permission entry and stops the daemon.
- **Locked session: input refused.** Before any input the daemon checks
  cosmic-greeter's `$XDG_RUNTIME_DIR/cosmic-greeter-SESSION.lock` (COSMIC does not
  set logind's `LockedHint`: it stayed "no" on the lock screen) and LockedHint as
  well; locked means "a person unlocks it". The
  portal itself would deliver the input to the lock screen (RDP depends on that to
  unlock), so the refusal is ours. `shot` still works (it shows the lock screen).
- **What it does not claim.** Any program running as this user can already write
  the user's permission store, open the socket, or use the side doors above. The
  grant records the person's consent and gives one supported, visible, revocable
  path; it is not a wall against the user's own programs. Closing the side doors
  (uinput is Steam Input's) is out of scope for v1.

## Found on hardware
See README.md: the first libei event of each device is lost (a new session primes
them), COSMIC's dialog takes Allow with no screen picked (that grant is deleted with
the reason), and no screen-sharing indicator showed in the panel.

## Not in v1
Several outputs at once (one, as RDP); window geometry, focus or raise by title;
the accessibility tree (AT-SPI: "click the button named Run" — worth a look once
libcosmic's accessibility is checked in our apps); clipboard; sound.

## Tests
Unit: key-combo and text parsing, the request/response codec, PNG of known pixels,
status JSON. On behobasement (Desktop, 26.11.33+): allow over SSH, shot, click a
known button, type into a field, key combo, windows, idle exit, revoke, and input
refused while locked.
