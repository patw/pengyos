#!/bin/sh
# PengyOS Desktop - install the default Flathub apps, each once.
#
#   org.mozilla.firefox      the web browser. Every mainstream desktop ships
#                            one; without it, links, the Printers page and
#                            "Open With" for web addresses had nothing to open
#                            them. It is what Pop!_OS, Fedora and Ubuntu ship.
#   org.keepassxc.KeePassXC  the password manager (operator, 2026-12-11): one
#                            encrypted file that syncs anywhere (Syncthing),
#                            works with any browser, Waddle included; from
#                            Flathub like Firefox, so Flathub ships its fixes
#                            and the image carries nothing.
#
# They are Flatpaks (the app lane), updated with the rest by
# pengyos-flatpak-refresh. This needs the network: until every app is in, it
# fails and runs again (the service retries, and every boot until done).
#
# Each app has its own marker, written once it is installed, so an app added
# here later is installed on machines that already have the others, and an app
# the owner uninstalls is never put back. Firefox keeps its original marker,
# .pengyos-browser, which machines installed before 2026-12-11 already have.
set -e

STATE=${PENGYOS_FLATPAK_STATE:-/var/lib/flatpak}
FLATPAK=${PENGYOS_FLATPAK:-/usr/bin/flatpak}

marker() {
    case "$1" in
        org.mozilla.firefox) echo "$STATE/.pengyos-browser" ;;
        *) echo "$STATE/.pengyos-app-$1" ;;
    esac
}

todo=
for app in org.mozilla.firefox org.keepassxc.KeePassXC; do
    [ -e "$(marker "$app")" ] || todo="$todo $app"
done
[ -n "$todo" ] || exit 0

# Flathub, in case the first-boot setup ran offline (its remote-add is
# best-effort).
"$FLATPAK" --system remote-add --if-not-exists flathub \
    https://dl.flathub.org/repo/flathub.flatpakrepo

for app in $todo; do
    "$FLATPAK" --system install --noninteractive -y flathub "$app"
    touch "$(marker "$app")"
    echo "pengyos-browser-setup: $app installed"
done
