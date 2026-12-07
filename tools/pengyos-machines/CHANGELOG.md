# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed
- **New box** offers Ubuntu 26.04 LTS first, keeps Ubuntu 24.04 LTS, and Fedora
  45 replaces Fedora 43 (end of life 2026-12). Debian 13 and Arch unchanged.

### Added
- **Edit a VM's settings** (operator, 2026-11-28: no way to go from 2 processors
  to 4): Settings ends with *Change processors, memory, network or port forwards*
  and an *Edit…* button. The form starts from the VM's values and runs `pengyos-vm
  set` with only what changed (a changed forward is an `--unforward` and a
  `--forward`); Save stays off until something changed and is valid (processors 1
  to this computer's count). On a running VM it says the values apply from its next
  start. Tested on behobasement: 1 -> 2 CPUs and 512M -> 1G saved, and after a
  restart QEMU ran with the values set while it was running.

### Fixed
- The VM's buttons wrap onto a second line: a running VM with an ISO has six, and
  Delete was cut off at the window's edge.

## [0.2.0] - 2026-11-28

### Added
- **The serial console view**: *Console* (or *Console log* when the VM is off)
  shows its serial output live, cleaned of terminal escapes, with a line to type
  into, Send, Ctrl+C and *Open in a terminal* (`pengyos-vm console`). Each send
  connects to the VM's `serial.sock`, writes and closes, so it does not hold the
  console. Tested on behobasement: Alpine logged in as root and ran a command over
  the socket, the output landing in `console.log`.
- **Progress while a VM is created**: under *Creating NAME…* the list shows
  "downloading 120 of 700 MiB", then "unpacking the image" and "writing the disk"
  (`pengyos-vm create --progress`, read line by line). The result panel still shows
  the command without `--progress`, as you would type it.
- **Pods and Kubernetes YAML in Services**: `.pod` and `.kube` Quadlet files are
  listed with the `.container` ones, with Start, Stop, Restart, Logs and Edit. A
  pod shows its containers ("pod of app, db"), a container its pod ("in web").
  Units follow Quadlet's names (`web.pod` is `web-pod.service`, `ServiceName=`
  wins), and the buttons act on that unit. Remove stays `.container`-only.
  `--list` prints the services too. Tested on behobasement: a pod of nginx + ubuntu
  and a `.kube` nginx, both started by systemd and answering on their ports.

## [0.1.0] - 2026-11-27

### Added
- **Dev boxes** (distrobox) and **Containers** (podman, Quadlet services, images):
  see spec.md. Keep running at boot rewrites a container as a Quadlet service and
  rolls back (file removed, container renamed back and restarted) when the service
  does not start, quoting the service's journal. `keep-at-boot NAME` on the command
  line does the same. Tested on behobasement: nginx kept its port and environment
  (not the image's own), and a port clash rolled back cleanly.
- `--screen NAME`, `--page boxes|containers`.
- The screen draws through an allocated image (iced 0.14 uploads new images
  asynchronously, which made it flicker or stay black), and SSH waits for the
  guest's SSH greeting before opening a terminal.
- The window, step 2 of spec.md: **virtual machines**. A list of your VMs; for
  each, Start, Shut down, Force off (asks), SSH in a terminal, Eject ISO, Delete
  (asks), start at boot, its settings, and **disk snapshots** (take with a label,
  roll back and delete, both ask). **New VM** picks an installer ISO from the
  library (or adds one with a file chooser) or a disk image file or URL, with
  CPUs, memory, disk, bridge, forwards, SSH key and BIOS, and shows the
  `pengyos-vm create` line it will run. Every result shows the command that ran.
- **The screen**, built in: an RFB 3.8 client of our own (security None, Raw,
  DesktopSize, QEMU extended key events) over the VM's private `vnc.sock`,
  drawn on a canvas scaled to fit or 1:1. Keys are sent by physical position
  (scancodes), so the guest's layout decides what they type; the first click
  gives the screen the keyboard and a click outside gives it back. Ctrl+Alt+Del
  and Reconnect buttons.
- `pengyos-machines --list [--json]`: the VMs and ISOs, no window.
