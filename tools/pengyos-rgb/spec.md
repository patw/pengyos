# pengyos-rgb — light shows from a description

Status: **built** (0.1.0, 2026-12-08). Asked for by the operator on 2026-12-05 and
2026-12-08: out of the box, without the OpenRGB Flatpak, a person can ask the agent
for a light show from a description and get it.

## Why
26.12.14 shipped OpenRGB (1.1) as a system service, off by default, with udev
rules that give its devices to the `openrgb` account only. That made the hardware
reachable but gave nobody a way to use it: the service is off, its CLI client also
grabs the devices itself whenever the user can open them, nothing restores the
lighting after a restart, and an agent knew none of it. Devices that only offer a
Direct mode (Corsair's K100 and M65) cannot animate at all without software
driving every frame.

## What it is
One binary, `/usr/bin/pengyos-rgb`, on the Desktop editions:

    pengyos-rgb devices [--json] [--rescan]
    pengyos-rgb set COLOR [--target T]... [--keep] [--for S]
    pengyos-rgb play FILE|-|EXAMPLE [--keep] [--for S] [--json]
    pengyos-rgb validate FILE|-
    pengyos-rgb off [--target T]... [--keep]
    pengyos-rgb stop | status [--json] | current | forget
    pengyos-rgb resize DEVICE/ZONE COUNT
    pengyos-rgb effects | example [NAME] | version
    pengyos-rgb serve [--socket PATH] [--openrgb HOST:PORT] [--state DIR]

Scene files are TOML, described in [`scenes.md`](scenes.md), which ships as
`/usr/share/doc/pengyos-rgb/scenes.md` and is what the pengyos skill and
pengyos.txt point an agent at.

## How
- **Units** (Desktop overlay): `pengyos-rgb.socket` (`/run/pengyos-rgb.sock`, 0666,
  preset-enabled) starts `pengyos-rgb.service` (`serve`, DynamicUser, StateDirectory
  `pengyos-rgb`, loopback-only IP, no capabilities, no devices), which `Wants=` and
  orders after `openrgb.service`. `openrgb.service` stays preset-disabled: it runs
  only once something asks for lighting, so the SMBus probing that made 26.12.14 a
  bad default happens only on machines where someone wants lights.
  `pengyos-rgb-restore.service` (preset-enabled, `ConditionPathExists=` the kept
  scene) plays a `--keep` scene at boot; with none kept it does nothing.
- **Socket mode 0666** grants nothing new: OpenRGB's SDK port on 127.0.0.1 already
  lets any local program drive the lights, with no authentication.
- **The daemon**: one engine thread owns the OpenRGB connection and the frame loop;
  a thread per control connection reads one JSON request line and writes one JSON
  answer line. It exits after ten idle minutes when nothing animates (only when
  socket-activated); the LEDs keep their colours.
- **OpenRGB SDK client**: written from OpenRGB's protocol document
  (`Documentation/OpenRGBSDK.md`, release 1.1), not the `openrgb2` crate, which is
  GPL-2.0 (this tool is MIT, like the rest of tools/). It asks for protocol 5, the
  last with index-based device ids; the 1.1 server speaks 6 and serves 5. It reads
  the device list, sets a mode (UpdateMode) and sends colours (UpdateLEDs). A reader
  thread watches for DEVICE_LIST_UPDATED (hotplug), which re-reads the devices and
  redraws.
- **Fresh starts**: the first request may start OpenRGB; the daemon retries the
  connection for 30 s and then waits until the device list has been quiet for 2 s
  (25 s at most), since detection continues after the server starts listening.
- **Driving a device**: its `Direct` mode, else any per-LED mode: every LED its own
  colour. Else a `Static`-like mode with one colour: the average of its LEDs, at most
  4 times a second. Else it is reported `unsupported` and left alone.
- **Frame rates**: the scene's `fps` (default 30) for USB/HID devices, at most 10 for
  I2C/SMBus ones (GPUs, RAM, many boards: slow buses), and a device is only written
  when its colours changed.
- **Addressable headers** (zones whose LED count can change) start at 0 LEDs every
  time OpenRGB starts: it cannot see what is plugged in. `resize` sends ResizeZone,
  keeps the count in `zones.json` (keyed by device name, location and zone name) and
  the daemon re-applies it on every connection.
- **Rendering** is pure (`render.rs`): each LED gets a place on its device (matrix
  zones keep rows and columns, strips lie on a line), layers paint over each other
  with a blend and opacity, steps crossfade. Random effects (twinkle, fire) hash a
  per-device seed, so a scene looks the same every run.
- **Untargeted devices are never touched**; within a targeted device, LEDs no layer
  covers are dark.
- **Flashing**: strobe faster than 3 Hz, or breathe or fade changing more than 3
  times a second, is refused with the reason (WCAG 2.3.1, three flashes).

## Not in 0.1
- A Desktop app or applet (the same socket will serve it).
- Reacting to the machine (temperatures, notifications, audio).
- Per-key effects addressed by key name (`keyboard/W`): LED names are read but not
  exposed as targets yet.
- Restoring the devices' own hardware mode on `stop`.

## Tests
- `cargo test` (verify.toml): packet framing, protocol-5 controller data built as the
  document lays it out, mode round trip, truncated data, colour parsing, scene parsing
  and every error message, layout of a matrix, targeting by type/name/zone, layer
  order, opacity and brightness, breathe timing, crossfades, looping and holding,
  span = all, every effect finite at several times, deterministic twinkle.
- Hardware, 2026-12-08, behobasement (Desktop 26.12.15, OpenRGB 1.1 service): the
  protocol-5 parse of a real server (Razer Ornata V3 X: 1 LED; Corsair M65 Pro: 15
  LEDs, Direct only); aurora, campfire, party, a breathe and a chase played; `--for`
  held its last colours; unknown effects and unmatched targets reported. CPU while
  animating: daemon ~1% of a core, OpenRGB ~3%. The real units (socket activation,
  DynamicUser, Wants=openrgb.service): cold start to a device list 3.3 s; a `--keep`
  scene playing again 6.2 s into a reboot.
- Hardware, 2026-12-08, behopc (26.12.15; image OpenRGB run as the user): ASUS TUF RTX
  3060 Ti (I2C, 4 LEDs), Corsair K100 (173 LEDs, 24x12 grid), ASUS PRIME Z790-P (Aura
  2 LEDs + three ARGB headers at 0 LEDs; `resize "motherboard/header 1" 10` lit the
  case fans). All six examples and a keyboard ripple (`direction = "out"`) played, with
  no kernel errors.
