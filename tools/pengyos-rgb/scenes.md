# pengyos-rgb scene files

A scene describes what the RGB lights do: one look, or a sequence of looks over time.
It is TOML. `pengyos-rgb play FILE` plays it (`-` reads it from stdin),
`pengyos-rgb validate FILE` checks it, and every mistake is an error with the reason:
a misspelt key or effect is never silently ignored.

    pengyos-rgb devices            what this machine has (names, types, zones, LED counts)
    pengyos-rgb effects            the effects and their settings, short
    pengyos-rgb example            the example scenes; `example aurora` prints one
    pengyos-rgb play aurora        an example plays by name too

## One look

```toml
name = "calm"                  # optional; shown by `pengyos-rgb status`
brightness = 0.8               # optional, 0..1, scales everything (default 1)

[[layer]]
target = "all"
effect = "wave"
colors = ["teal", "#3a00ff"]
period = 10                    # seconds per cycle

[[layer]]                      # later layers paint over earlier ones
target = "keyboard"
effect = "breathe"
color = "white"
period = 4
opacity = 0.4
```

## A sequence

```toml
name = "wake up"
loop = false                   # default true: the steps repeat

[[step]]
duration = 30                  # seconds
[[step.layer]]
effect = "solid"
color = "#200000"

[[step]]
duration = 60
fade = 20                      # seconds of crossfade from the step before (default 0.5)
[[step.layer]]
effect = "gradient"
colors = ["orange", "gold"]
direction = "up"

[[step]]                       # no duration: the last step stays until something else plays
fade = 10
[[step.layer]]
effect = "solid"
color = "warmwhite"
```

Use `[[layer]]` or `[[step]]`, not both. Only the last step may leave out `duration`.
With `loop = false` the show holds its last look when it ends.

## Scene keys

| key | | |
|---|---|---|
| `name` | text | shown by `status` |
| `brightness` | 0..1 | default 1 |
| `loop` | true/false | repeat the steps (default true) |
| `fps` | 1..60 | frames a second (default 30; I2C devices such as GPUs and RAM get at most 10) |

## Layer keys

| key | | |
|---|---|---|
| `target` | text or list | what it lights (below); default `"all"` |
| `effect` | text | below |
| `color` / `colors` | colour / list | both may be given; `color` comes first |
| `background` | colour | behind strobe, chase, twinkle, a one-colour wave (default black) |
| `speed` | cycles a second | or `period` (seconds a cycle), not both; negative runs backwards |
| `scale` | 0..50 | how many repeats of the pattern fit across the target (default 1) |
| `direction` | right, left, down, up, out, in | which way a pattern runs (default right) |
| `span` | device, all | `all` puts the targeted devices side by side so a pattern travels from one to the next (default `device`: each device on its own) |
| `density` | 0..1 | twinkle: share of LEDs lit at once (default 0.15) |
| `length` | 0..1 | chase: tail length as a share of the target (default 0.25) |
| `duty` | 0..1 | strobe: lit share of each flash (default 0.3) |
| `min` | 0..1 | breathe: lowest brightness (default 0) |
| `opacity` | 0..1 | how much the layer covers what is under it (default 1) |
| `blend` | over, add, max, multiply | how it combines with what is under it (default over) |
| `phase` | number | shifts the cycle: two layers with phase 0 and 0.5 alternate |

## Effects

| effect | does | uses |
|---|---|---|
| `solid` | one colour | color |
| `off` | dark | |
| `fade` | the whole target fades through the colours in turn | colors (2+), period = one trip through all (default 2 s a colour) |
| `breathe` | rises and falls; with several colours, the next one each breath | color(s), period (default 4), min |
| `strobe` | flashes | color(s), background, speed (default 2, at most 3), duty |
| `rainbow` | the colour wheel moving across the LEDs | speed (default 0.2), scale (0 = all one hue), direction |
| `wave` | colours sliding across the LEDs; one colour pulses against the background | colors, speed (default 0.25), scale, direction |
| `gradient` | a still spread of colours; with speed it scrolls | colors (2+), scale, direction |
| `chase` | a lit band with a fading tail runs across, the next colour each lap | color(s), background, speed (default 0.5), length |
| `twinkle` | LEDs light and fade at random | colors, background, speed (default 0.5), density |
| `fire` | warm flicker, hotter at the bottom | colors (default deep red, orange, yellow), speed (default 1) |

Flashing is limited to 3 times a second (strobe, breathe and fade): faster flashing can
trigger seizures, and the limit is WCAG's. The scene is refused, not slowed.

## Targets

- `"all"`: every device.
- A device type: `keyboard`, `mouse`, `gpu`, `ram`, `motherboard`, `ledstrip`, `cooler`,
  `case`, `headset`, `mousemat`, `light`, `speaker`, `gamepad`, `keypad`, `monitor`, ...
  (plurals and `memory`, `mobo`, `fans` work too).
- Part of a device's name, vendor or description: `"k100"`, `"corsair"`, `"tuf"`.
- `/ZONE` narrows to zones whose name contains the text: `"motherboard/header 1"`,
  `"keyboard/logo"`. `pengyos-rgb devices` shows the zone names.
- A list: `target = ["keyboard", "mouse"]`.

A target that matches nothing here is not an error (the scene still works on another
machine); `play` notes it. Devices no layer targets are left as they are. On a device a
scene does target, LEDs no layer covers are dark.

## Layout

Each LED has a place on its device: keyboards (zones with a grid) keep their rows and
columns, so `direction = "down"` runs from the top row to the bottom and `out` from the
middle; a strip or a fan ring lies along a line; a device with one LED sits in the
middle. Every device spans 0..1, so a wave crosses all of them at once; `span = "all"`
lines them up instead.

## Colours

`#rrggbb`, `#rgb`, `hsv(H, S, V)` (H in degrees, S and V 0..1 or 0..100), or a name:
black, white, warmwhite, red, crimson, orange, amber, gold, yellow, lime, green, teal,
cyan, sky, blue, indigo, purple, violet, magenta, pink, rose (`off` = black).

## Keeping a look

`--keep` on `set`, `play` or `off` also plays it after a restart (it is saved as
/var/lib/pengyos-rgb/keep.toml and played at boot). `pengyos-rgb forget` removes it.
Without a kept scene nothing runs at boot and devices show their own default lighting.

`--for SECONDS` plays a scene that long, then holds the last colours.

## From a description to a scene

- Name the mood's colours, then pick the motion: still (solid, gradient), slow and calm
  (breathe, wave, fade with periods of 5-20 s), lively (rainbow, chase, twinkle with
  speeds around 0.5-1), intense (strobe, fast chase), natural (fire, twinkle).
- Layer a base and an accent: a dim solid or wave for everything, then twinkle with
  `blend = "max"` or `"add"` on top, or a different effect on the keyboard alone.
- A story ("sunrise", "storm passing") is `[[step]]`s with long `fade`s.
- Check `pengyos-rgb devices` first: a machine with only a keyboard and a mouse shows a
  room-sized idea differently from one with strips and fans.
- `pengyos-rgb validate` before `play`; `pengyos-rgb current` prints what is playing.

## Fans and strips on a motherboard header

OpenRGB cannot see what is plugged into an addressable (ARGB) header, so such a zone
has 0 LEDs until someone says how many there are. `pengyos-rgb devices` marks it
`(addressable: set its LED count ...)`. Ask the person (a fan usually has 8-16 LEDs;
fans chained on one header add up), then:

    pengyos-rgb resize "motherboard/header 1" 10

The count is kept and applied whenever OpenRGB starts. A wrong count is harmless:
too few leaves LEDs unlit, too many is ignored by the hardware.

## Notes

- One program at a time: the OpenRGB app (Flatpak or otherwise) drives the same devices
  and the two fight. Quit it before playing a scene.
- Some devices take only one colour for the whole device (`devices` shows
  `single-colour`): they get the average of their LEDs, a few times a second.
- `pengyos-rgb stop` stops animating and leaves the colours; `off` turns the LEDs dark.
