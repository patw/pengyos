################################################################################
#
# angle
#
################################################################################

# Ladybird's GPU process draws through ANGLE's EGL/GLES on the system GL (POS-050).
# ANGLE's own build is GN plus ~17 Chromium sub-repositories; this builds it the way
# Ladybird's vcpkg port does instead: WebKit's CMake build system for ANGLE. The
# port's CMake files are vendored in buildsystem/ (from Ladybird 2026.50.0,
# Meta/CMake/vcpkg/overlay-ports/angle, which took them from WebKit); the two WebKit
# files the port downloads (gni-to-cmake.py, include/CMakeLists.txt) are extra
# downloads at the same WebKit commit. Commit = chromium/7258, Ladybird's pin.
ANGLE_VERSION = d9fc4a372074b1079c193c422fc4a180e79b6636
ANGLE_SITE = $(call github,google,angle,$(ANGLE_VERSION))
ANGLE_WEBKIT_COMMIT = 0742522b24152262b04913242cb0b3c48de92ba0
ANGLE_EXTRA_DOWNLOADS = \
	https://github.com/WebKit/WebKit/raw/$(ANGLE_WEBKIT_COMMIT)/Source/ThirdParty/ANGLE/gni-to-cmake.py \
	https://github.com/WebKit/WebKit/raw/$(ANGLE_WEBKIT_COMMIT)/Source/ThirdParty/ANGLE/include/CMakeLists.txt
ANGLE_LICENSE = BSD-3-Clause
ANGLE_LICENSE_FILES = LICENSE
ANGLE_CPE_ID_VENDOR = google
ANGLE_INSTALL_STAGING = YES
ANGLE_SUPPORTS_IN_SOURCE_BUILD = NO
ANGLE_CMAKE_BACKEND = ninja
ANGLE_DEPENDENCIES = host-python3 host-python-ply angle-zlib zlib

ANGLE_BUILDSYSTEM = $(ANGLE_PKGDIR)/buildsystem
ANGLE_SHORT_COMMIT = $(shell echo $(ANGLE_VERSION) | cut -c1-12)

# portfile.cmake, step by step: generated version headers, the .gni files turned
# into CMake source lists, WebKit's CMake files, and Chromium's zlib in third_party.
define ANGLE_ASSEMBLE_BUILDSYSTEM
	for f in angle_commit.h src/common/angle_commit.h; do \
		sed -e 's/#cmakedefine/#define/; s/@ANGLE_COMMIT_HASH@/$(ANGLE_SHORT_COMMIT)/g' \
			-e 's/@ANGLE_COMMIT_HASH_SIZE@/12/g; s/@ANGLE_COMMIT_DATE@/invalid-date/g' \
			-e 's/@ANGLE_REVISION@/7258/g' \
			$(ANGLE_BUILDSYSTEM)/angle_commit.h.in > $(@D)/$$f || exit 1; \
	done
	for f in ANGLEShaderProgramVersion.h src/common/ANGLEShaderProgramVersion.h; do \
		sed -e 's/#cmakedefine/#define/; s/@ANGLE_PROGRAM_VERSION@/$(ANGLE_SHORT_COMMIT)/g' \
			-e 's/@ANGLE_PROGRAM_VERSION_HASH_SIZE@/12/g' \
			$(ANGLE_BUILDSYSTEM)/ANGLEShaderProgramVersion.h.in > $(@D)/$$f || exit 1; \
	done
	cp $(ANGLE_BUILDSYSTEM)/unofficial-angle-config.cmake $(@D)/
	cd $(@D) && \
		$(HOST_DIR)/bin/python3 $(ANGLE_DL_DIR)/gni-to-cmake.py src/compiler.gni Compiler.cmake && \
		$(HOST_DIR)/bin/python3 $(ANGLE_DL_DIR)/gni-to-cmake.py src/libGLESv2.gni GLESv2.cmake && \
		for x in "d3d D3D" "gl GL" "metal Metal"; do set -- $$x; \
			$(HOST_DIR)/bin/python3 $(ANGLE_DL_DIR)/gni-to-cmake.py \
				src/libANGLE/renderer/$$1/BUILD.gn $$2.cmake \
				--prepend src/libANGLE/renderer/$$1/ || exit 1; \
		done
	cp $(ANGLE_DL_DIR)/CMakeLists.txt $(@D)/include/CMakeLists.txt
	cp $(ANGLE_BUILDSYSTEM)/CMakeLists.txt $(ANGLE_BUILDSYSTEM)/*.cmake $(@D)/
	mkdir -p $(@D)/cmake
	cp $(ANGLE_BUILDSYSTEM)/cmake/*.cmake $(@D)/cmake/
	rm -rf $(@D)/third_party/zlib
	cp -a $(ANGLE_ZLIB_SRCDIR) $(@D)/third_party/zlib
endef
ANGLE_PRE_CONFIGURE_HOOKS += ANGLE_ASSEMBLE_BUILDSYSTEM

ANGLE_CONF_OPTS = \
	-DANGLE_IS_64_BIT_CPU=1 \
	-DPORT=Linux \
	-DANGLE_USE_D3D11_COMPOSITOR_NATIVE_WINDOW=OFF \
	-DVCPKG_TARGET_IS_WINDOWS=OFF \
	-DUSE_METAL=OFF

# ANGLE.a is the build's static archive of the code in the shared libraries
# Ladybird loads. Staging keeps it: the exported unofficial-angle CMake config
# names it, and find_package() fails when a listed file is missing. The image
# does not need it.
define ANGLE_REMOVE_STATIC_ARCHIVE
	rm -f $(TARGET_DIR)/usr/lib/ANGLE.a
endef
ANGLE_POST_INSTALL_TARGET_HOOKS += ANGLE_REMOVE_STATIC_ARCHIVE

$(eval $(cmake-package))
