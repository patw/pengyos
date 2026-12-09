################################################################################
#
# wuffs
#
################################################################################

# Ladybird compiles release/c/wuffs-v0.3.c into LibGfx (POS-050); nothing to build
# here, only the file to install. Ladybird's vcpkg pin, from Google's release mirror.
WUFFS_VERSION = 0.3.5
WUFFS_SITE = $(call github,google,wuffs-mirror-release-c,v$(WUFFS_VERSION))
WUFFS_LICENSE = Apache-2.0 or MIT
WUFFS_LICENSE_FILES = LICENSE LICENSE-APACHE LICENSE-MIT
WUFFS_INSTALL_STAGING = YES
WUFFS_INSTALL_TARGET = NO

define WUFFS_INSTALL_STAGING_CMDS
	$(INSTALL) -D -m 0644 $(@D)/release/c/wuffs-v0.3.c \
		$(STAGING_DIR)/usr/include/wuffs/wuffs-v0.3.c
endef

$(eval $(generic-package))
