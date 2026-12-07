################################################################################
#
# openrgb
#
################################################################################

OPENRGB_VERSION = release_1.1
OPENRGB_SITE = https://gitlab.com/CalcProgrammer1/OpenRGB.git
OPENRGB_SITE_METHOD = git
OPENRGB_LICENSE = GPL-2.0
OPENRGB_LICENSE_FILES = LICENSE
OPENRGB_DEPENDENCIES = qt6base hidapi libusb mbedtls host-pkgconf host-qt6tools
OPENRGB_CONF_OPTS = PREFIX=/usr

# qmake needs host/bin/qt.conf. Buildroot 2026.11 writes it when qt6base installs to
# staging (QT6BASE_POST_INSTALL_STAGING_HOOKS); 2026.08 did not, and a tree whose
# qt6base was built then keeps no qt.conf (qt6base's version did not move, so it is
# not reinstalled): qmake then knows no Qt modules ("Unknown module(s) in QT:
# widgets"). Writing it again here is the same command and idempotent.
OPENRGB_PRE_CONFIGURE_HOOKS += QT6_INSTALL_QT_CONF

# OpenRGB's .pro installs to its own PREFIX paths (target.path = $$PREFIX/bin, ...),
# not to Qt's sysroot-prefixed ones, so pkg-qmake's target install (INSTALL_ROOT to a
# temporary dir, then rsync of only <tmp>/$(STAGING_DIR)/) finds nothing and fails:
# "rsync: change_dir .../tmp-target-install/.../sysroot failed" (desktop-nvidia 12-07).
# Install straight into the target instead.
define OPENRGB_INSTALL_TARGET_CMDS
	$(TARGET_MAKE_ENV) $(OPENRGB_MAKE_ENV) $(MAKE) -C $(@D) INSTALL_ROOT=$(TARGET_DIR) install
endef

# makeusers: the service account. Its devices come from 60-openrgb.rules below.
define OPENRGB_USERS
	openrgb -1 openrgb -1 * /var/lib/openrgb - - OpenRGB SDK server
endef

# Upstream installs a root service and a tmpfiles line for /etc/openrgb; ours runs
# as openrgb with its state in /var/lib/openrgb. The desktop entry, icon and
# metainfo go too: a GUI started from the app grid would run its own detection
# beside the service (the lighting UI comes later, over the service).
#
# The udev rules are printed by the binary just built, run with the target's own
# loader and libraries (same architecture). --print-udev-rules exits before Qt or
# device detection starts. Each `TAG+="uaccess"` becomes group openrgb: hidraw
# nodes of keyboards and mice are keystroke-readable, so they go to the service
# account, not to every seat user and app (70-pengyos-rgb.rules still gives the
# seat user i2c and /dev/port, as before, for an OpenRGB Flatpak).
define OPENRGB_PENGYOS_INSTALL
	rm -f $(TARGET_DIR)/usr/lib/systemd/system/openrgb.service \
		$(TARGET_DIR)/usr/lib/tmpfiles.d/openrgb.conf \
		$(TARGET_DIR)/usr/share/applications/org.openrgb.OpenRGB.desktop \
		$(TARGET_DIR)/usr/share/icons/hicolor/128x128/apps/org.openrgb.OpenRGB.png \
		$(TARGET_DIR)/usr/share/metainfo/org.openrgb.OpenRGB.metainfo.xml
	$(INSTALL) -D -m 0644 $(OPENRGB_PKGDIR)/openrgb.service \
		$(TARGET_DIR)/usr/lib/systemd/system/openrgb.service
	mkdir -p $(TARGET_DIR)/usr/lib/udev/rules.d
	$(TARGET_DIR)/lib/ld-linux-x86-64.so.2 \
		--library-path $(TARGET_DIR)/usr/lib:$(TARGET_DIR)/lib \
		$(TARGET_DIR)/usr/bin/openrgb --print-udev-rules \
		> $(@D)/60-openrgb.rules.generated
	grep -q 'TAG+="uaccess"' $(@D)/60-openrgb.rules.generated
	sed -e 's/TAG+="uaccess"/GROUP="openrgb", MODE="0660"/' \
		$(@D)/60-openrgb.rules.generated \
		> $(TARGET_DIR)/usr/lib/udev/rules.d/60-openrgb.rules
	! grep -q uaccess $(TARGET_DIR)/usr/lib/udev/rules.d/60-openrgb.rules
endef
OPENRGB_POST_INSTALL_TARGET_HOOKS += OPENRGB_PENGYOS_INSTALL

$(eval $(qmake-package))
