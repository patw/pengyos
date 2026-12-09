################################################################################
#
# skia
#
################################################################################

# Ladybird's 2D library (POS-050). The commit is the one Ladybird's vcpkg port pins
# (chrome/m148); Ladybird checks pkg-config's skia version against the port's
# version, so skia.pc says 148. Built with GN (host-gn) against the system libraries
# (is_official_build), with no ICU/HarfBuzz/skparagraph: Ladybird uses only core,
# effects, path ops and skcms. Installed as Ladybird's own Flatpak installs it
# (Meta/CMake/flatpak/skia/skia-install.sh): headers under include/skia with the
# "include/" prefix stripped from their #includes.
SKIA_VERSION = e7c90ecca9444fe09598f1630ab7cee2c0ee027a
SKIA_MILESTONE = 148
SKIA_SITE = $(call github,google,skia,$(SKIA_VERSION))
SKIA_LICENSE = BSD-3-Clause
SKIA_LICENSE_FILES = LICENSE
SKIA_CPE_ID_VENDOR = google
SKIA_INSTALL_STAGING = YES
SKIA_DEPENDENCIES = host-gn host-ninja host-python3 host-pkgconf \
	expat fontconfig freetype jpeg libgl webp zlib \
	vulkan-headers vulkan-memory-allocator

SKIA_GN_ARGS = \
	target_os=\"linux\" \
	target_cpu=\"$(if $(BR2_aarch64),arm64,x64)\" \
	cc=\"$(TARGET_CC)\" cxx=\"$(TARGET_CXX)\" ar=\"$(TARGET_AR)\" \
	is_official_build=true is_component_build=true is_debug=false \
	skia_use_dng_sdk=false \
	skia_use_libpng_decode=false skia_use_libpng_encode=false skia_use_no_png_encode=true \
	skia_use_wuffs=false \
	skia_use_zlib=true skia_use_system_zlib=true \
	skia_use_harfbuzz=false skia_use_icu=false \
	skia_enable_skparagraph=false skia_enable_skshaper=false skia_enable_skunicode=false \
	skia_use_vulkan=true skia_use_fontconfig=true \
	skia_vulkan_memory_allocator_dir=\"$(STAGING_DIR)/usr\" \
	skia_system_freetype2_include_path=\"$(STAGING_DIR)/usr/include/freetype2\" \
	extra_cflags=[\"-DSK_USE_EXTERNAL_VULKAN_HEADERS\",\"-Wno-psabi\"] \
	extra_cflags_cc=[\"-DSKCMS_DLL\",\"-USK_HIDE_PATH_EDIT_METHODS\"]

define SKIA_CONFIGURE_CMDS
	cd $(@D) && $(TARGET_MAKE_ENV) PKG_CONFIG=$(PKG_CONFIG_HOST_BINARY) \
		$(HOST_DIR)/bin/gn gen out --args="$(SKIA_GN_ARGS)"
endef

define SKIA_BUILD_CMDS
	$(TARGET_MAKE_ENV) $(HOST_DIR)/bin/ninja -j$(PARALLEL_JOBS) -C $(@D)/out skia
endef

define SKIA_INSTALL_STAGING_CMDS
	$(INSTALL) -D -m 0755 $(@D)/out/libskia.so $(STAGING_DIR)/usr/lib/libskia.so
	rm -rf $(STAGING_DIR)/usr/include/skia
	cd $(@D)/include && find . -name '*.h' -exec $(INSTALL) -D -m 0644 {} \
		$(STAGING_DIR)/usr/include/skia/{} \;
	cd $(@D)/modules && find . -name '*.h' -exec $(INSTALL) -D -m 0644 {} \
		$(STAGING_DIR)/usr/include/skia/modules/{} \;
	grep -rl '#include "include/' $(STAGING_DIR)/usr/include/skia | \
		xargs -r sed -i -e 's|#include "include/|#include "|g'
	mkdir -p $(STAGING_DIR)/usr/lib/pkgconfig
	printf '%s\n' 'prefix=/usr' 'libdir=$${prefix}/lib' 'includedir=$${prefix}/include/skia' \
		'Name: skia' 'Description: 2D graphics library (chrome/m$(SKIA_MILESTONE))' \
		'URL: https://skia.org/' 'Version: $(SKIA_MILESTONE)' \
		'Libs: -L$${libdir} -lskia' 'Cflags: -I$${includedir}' \
		> $(STAGING_DIR)/usr/lib/pkgconfig/skia.pc
endef

define SKIA_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/out/libskia.so $(TARGET_DIR)/usr/lib/libskia.so
endef

$(eval $(generic-package))
