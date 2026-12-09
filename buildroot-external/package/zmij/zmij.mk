################################################################################
#
# zmij
#
################################################################################

# A Ladybird dependency Buildroot does not ship (POS-050); Ladybird's vcpkg pin,
# with the one patch Ladybird's own port carries (0001).
ZMIJ_VERSION = 1.2
ZMIJ_SITE = $(call github,vitaut,zmij,v$(ZMIJ_VERSION))
ZMIJ_LICENSE = MIT
ZMIJ_LICENSE_FILES = LICENSE
ZMIJ_INSTALL_STAGING = YES
ZMIJ_CONF_OPTS = -DZMIJ_TEST=OFF -DZMIJ_EXAMPLE=OFF

$(eval $(cmake-package))
