# pengyos-rgb

Light shows on a PengyOS Desktop's RGB devices: keyboards, mice, GPUs, RAM,
motherboards, LED strips, fans: whatever OpenRGB supports. A person or an agent
describes the show in a small TOML scene file; `pengyos-rgb play` plays it.

    pengyos-rgb devices                       what lights up here
    pengyos-rgb set purple --target keyboard  one colour
    pengyos-rgb play aurora                   an example scene
    pengyos-rgb play show.toml --keep         a scene, also after a restart
    pengyos-rgb off

[`scenes.md`](scenes.md) is the scene-file reference (shipped as
`/usr/share/doc/pengyos-rgb/scenes.md`); [`spec.md`](spec.md) is the contract;
[`examples/`](examples/) are the example scenes, built into the binary.

## How it fits together

    pengyos-rgb (CLI) ──/run/pengyos-rgb.sock──▶ pengyos-rgb serve ──TCP 127.0.0.1:6742──▶ openrgb --server ──▶ devices
                         (pengyos-rgb.socket)     (pengyos-rgb.service)                     (openrgb.service)

The socket is enabled by default; the first request starts the daemon, which
starts OpenRGB. Nothing runs, and no SMBus is probed, until something asks for
lighting.

## Build and test

    cargo test --locked
    cargo build --release --locked

`scripts/build-cosmic.sh` builds it for the image; the Desktop's `post-build.sh`
installs the binary and `scenes.md`.
