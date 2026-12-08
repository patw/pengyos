# Lighting (pengyos-lighting)

The RGB lights of this computer from the COSMIC desktop: click a pattern
(aurora, ocean, campfire, thunderstorm, rainbow, code rain, Christmas, ...),
set the brightness, keep it for after a restart, or pick a colour and how it
moves. Fans and strips on a motherboard header get their LED count here.

It is a window over [`pengyos-rgb`](../pengyos-rgb/): the same patterns are
`pengyos-rgb play NAME` in a terminal, and an agent can write new ones from a
description.

```
pengyos-lighting          the window
pengyos-lighting --list   the built-in patterns
```

Build: `cargo build --release --features cosmic` (scripts/build-cosmic.sh does
it with the other apps). Test: `cargo test`.
