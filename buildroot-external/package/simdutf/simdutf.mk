################################################################################
#
# simdutf
#
################################################################################

# A Ladybird dependency Buildroot does not ship (POS-050); Ladybird's vcpkg pin.
SIMDUTF_VERSION = 9.5.1
SIMDUTF_SITE = $(call github,simdutf,simdutf,v$(SIMDUTF_VERSION))
SIMDUTF_LICENSE = Apache-2.0 or MIT
SIMDUTF_LICENSE_FILES = LICENSE-APACHE LICENSE-MIT
SIMDUTF_CPE_ID_VENDOR = simdutf
SIMDUTF_INSTALL_STAGING = YES
SIMDUTF_CONF_OPTS = \
	-DSIMDUTF_TESTS=OFF \
	-DSIMDUTF_BENCHMARKS=OFF \
	-DSIMDUTF_TOOLS=OFF

$(eval $(cmake-package))
