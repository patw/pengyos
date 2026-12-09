################################################################################
#
# fast-float
#
################################################################################

# Header-only Ladybird dependency (POS-050); Ladybird's vcpkg pin.
FAST_FLOAT_VERSION = 8.3.3
FAST_FLOAT_SITE = $(call github,fastfloat,fast_float,v$(FAST_FLOAT_VERSION))
FAST_FLOAT_LICENSE = Apache-2.0 or BSL-1.0 or MIT
FAST_FLOAT_LICENSE_FILES = LICENSE-APACHE LICENSE-BOOST LICENSE-MIT
FAST_FLOAT_INSTALL_STAGING = YES
FAST_FLOAT_INSTALL_TARGET = NO
FAST_FLOAT_CONF_OPTS = -DFASTFLOAT_INSTALL=ON -DFASTFLOAT_TEST=OFF

$(eval $(cmake-package))
