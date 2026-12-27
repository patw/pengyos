################################################################################
#
# syncthing
#
################################################################################

SYNCTHING_VERSION = 2.2.0
SYNCTHING_SITE = https://github.com/syncthing/syncthing/releases/download/v$(SYNCTHING_VERSION)
SYNCTHING_SOURCE = syncthing-source-v$(SYNCTHING_VERSION).tar.gz
SYNCTHING_GOMOD = github.com/syncthing/syncthing
SYNCTHING_LICENSE = MPL-2.0
SYNCTHING_LICENSE_FILES = LICENSE
SYNCTHING_CPE_ID_VENDOR = syncthing
SYNCTHING_BUILD_TARGETS = cmd/syncthing
# Updates come with the PengyOS image, not Syncthing's built-in updater.
SYNCTHING_TAGS = noupgrade
SYNCTHING_LDFLAGS = -X github.com/syncthing/syncthing/lib/build.Version=v$(SYNCTHING_VERSION)
# Pure Go (Syncthing v2 uses modernc.org/sqlite, no cgo needed).
SYNCTHING_GO_ENV = CGO_ENABLED=no

$(eval $(golang-package))
