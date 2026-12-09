################################################################################
#
# simdjson
#
################################################################################

# A Ladybird dependency Buildroot does not ship (POS-050). Version = Ladybird's
# vcpkg pin (vcpkg.json overrides) for the Ladybird release in package/ladybird.
SIMDJSON_VERSION = 5.1.1
SIMDJSON_SITE = $(call github,simdjson,simdjson,v$(SIMDJSON_VERSION))
SIMDJSON_LICENSE = Apache-2.0 or MIT
SIMDJSON_LICENSE_FILES = LICENSE LICENSE-MIT
SIMDJSON_CPE_ID_VENDOR = simdjson
SIMDJSON_INSTALL_STAGING = YES
SIMDJSON_CONF_OPTS = -DSIMDJSON_DEVELOPER_MODE=OFF

$(eval $(cmake-package))
