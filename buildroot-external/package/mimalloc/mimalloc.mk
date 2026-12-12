################################################################################
#
# mimalloc
#
################################################################################

# Ladybird's allocator (POS-050). Version and options are Ladybird's vcpkg port
# (Meta/CMake/vcpkg/overlay-ports/mimalloc): secure mode, C++ operators, no padding.
# Unpatched, as Ladybird's own Flatpak builds it: the port's medium-pages tuning is a
# behaviour change (a fork against the budget) that Ladybird's Flatpak does without.
# Shared only; the library is libmimalloc-secure.so.
# Move it only with Ladybird's vcpkg pin (vcpkg.json "mimalloc"): mimalloc 3 reworked the
# heap API Ladybird's AK/kmalloc.cpp uses (mi_heap_get_default -> mi_theap_*), and the
# nightly's 2.2.7 -> 3.7.2 bump in 26.12.22 left Ladybird linked to a stale .so.2.
MIMALLOC_VERSION = 2.2.7
MIMALLOC_SITE = $(call github,microsoft,mimalloc,v$(MIMALLOC_VERSION))
MIMALLOC_LICENSE = MIT
MIMALLOC_LICENSE_FILES = LICENSE
MIMALLOC_CPE_ID_VENDOR = microsoft
MIMALLOC_INSTALL_STAGING = YES
MIMALLOC_CONF_OPTS = \
	-DMI_SECURE=ON \
	-DMI_USE_CXX=ON \
	-DMI_BUILD_OBJECT=OFF \
	-DMI_BUILD_TESTS=OFF \
	-DMI_BUILD_STATIC=OFF \
	-DMI_BUILD_SHARED=ON \
	-DMI_INSTALL_TOPLEVEL=ON \
	-DMI_DEBUG_FULL=OFF \
	-DMI_NO_PADDING=ON

$(eval $(cmake-package))
