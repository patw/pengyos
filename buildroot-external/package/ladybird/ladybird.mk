################################################################################
#
# ladybird
#
################################################################################

# Ladybird, the backup browser that is always in the image (operator decision
# 2026-12-09; Firefox stays the default), shipped as Waddle (2026-12-11). Carried like COSMIC: we follow Ladybird's
# releases closely, alpha included, with our patches on top (divergence.toml).
# Built without vcpkg: every dependency is a Buildroot package, as Ladybird's own
# Flatpak manifest does it (POS-050 has the spike that proved the set).
LADYBIRD_VERSION = 2026.53.0
# The release tag's archive (tag 2026.53.0). Not download.ladybird.org's
# .tar.xz: Buildroot's cargo vendoring only unpacks gzip archives.
LADYBIRD_SITE = $(call github,LadybirdBrowser,ladybird,$(LADYBIRD_VERSION))
LADYBIRD_LICENSE = BSD-2-Clause
LADYBIRD_LICENSE_FILES = LICENSE
LADYBIRD_CPE_ID_VENDOR = ladybird

# The Rust half (a cargo workspace, Cargo.toml at the top) is vendored at download
# time, so the build is offline. cargo runs in the CMake build dir, which is inside
# the source tree (SUPPORTS_IN_SOURCE_BUILD = NO -> buildroot-build/), so it finds
# the .cargo/config.toml the vendoring writes.
LADYBIRD_DOWNLOAD_POST_PROCESS = cargo
LADYBIRD_DL_ENV = $(PKG_CARGO_ENV)

# What Ladybird's CMake would download (ENABLE_NETWORK_DOWNLOADS=OFF): the HSTS
# preload list, pinned to a Chromium commit (upstream fetches Chromium main,
# unpinned), and the FFmpeg release headers it compiles against for system
# libavcodec 60-62 (their CMake pins these by SHA-256).
LADYBIRD_HSTS_COMMIT = aa04f175415addb04bb78936b0d8b973fbd8ea61
LADYBIRD_NOTO_EMOJI_COMMIT = 8998f5dd683424a73e2314a8c1f1e359c19e8742
LADYBIRD_EXTRA_DOWNLOADS = \
	https://raw.githubusercontent.com/chromium/chromium/$(LADYBIRD_HSTS_COMMIT)/net/http/transport_security_state_static.json \
	https://raw.githubusercontent.com/googlefonts/noto-emoji/$(LADYBIRD_NOTO_EMOJI_COMMIT)/fonts/Noto-COLRv1.ttf \
	https://raw.githubusercontent.com/googlefonts/noto-emoji/$(LADYBIRD_NOTO_EMOJI_COMMIT)/fonts/LICENSE?/noto-emoji-LICENSE \
	https://github.com/FFmpeg/FFmpeg/archive/refs/tags/n6.1.6.tar.gz?/ffmpeg-6.1.6.tar.gz \
	https://github.com/FFmpeg/FFmpeg/archive/refs/tags/n7.1.5.tar.gz?/ffmpeg-7.1.5.tar.gz \
	https://github.com/FFmpeg/FFmpeg/archive/refs/tags/n8.1.3.tar.gz?/ffmpeg-8.1.3.tar.gz \
	https://github.com/FFmpeg/FFmpeg/archive/refs/tags/n9.1.tar.gz?/ffmpeg-9.1.tar.gz

LADYBIRD_CACHE_DIR = $(@D)/buildroot-cache
define LADYBIRD_SEED_CACHE
	mkdir -p $(LADYBIRD_CACHE_DIR)/HSTSPreload $(LADYBIRD_CACHE_DIR)/FFmpegHeaders \
		$(LADYBIRD_CACHE_DIR)/NotoEmoji/$(LADYBIRD_NOTO_EMOJI_COMMIT)
	cp $(LADYBIRD_DL_DIR)/transport_security_state_static.json $(LADYBIRD_CACHE_DIR)/HSTSPreload/
	cp $(LADYBIRD_DL_DIR)/Noto-COLRv1.ttf $(LADYBIRD_CACHE_DIR)/NotoEmoji/$(LADYBIRD_NOTO_EMOJI_COMMIT)/
	cp $(LADYBIRD_DL_DIR)/noto-emoji-LICENSE $(LADYBIRD_CACHE_DIR)/NotoEmoji/$(LADYBIRD_NOTO_EMOJI_COMMIT)/LICENSE
	cp $(LADYBIRD_DL_DIR)/ffmpeg-6.1.6.tar.gz $(LADYBIRD_DL_DIR)/ffmpeg-7.1.5.tar.gz \
		$(LADYBIRD_DL_DIR)/ffmpeg-8.1.3.tar.gz $(LADYBIRD_DL_DIR)/ffmpeg-9.1.tar.gz \
		$(LADYBIRD_CACHE_DIR)/FFmpegHeaders/
endef
LADYBIRD_PRE_CONFIGURE_HOOKS += LADYBIRD_SEED_CACHE

LADYBIRD_DEPENDENCIES = \
	host-pkgconf host-python3 host-rustc \
	angle fast-float ffmpeg-ladybird fontconfig harfbuzz icu jpeg libavif \
	libcurl libedit libpsl llvmlibc-headers mimalloc openssl qt6base \
	qt6positioning sdl3 simdjson simdutf skia sqlite vulkan-headers \
	vulkan-loader vulkan-memory-allocator webp wuffs xcb-util-wm zlib zmij

ifeq ($(BR2_PACKAGE_LIBVA)$(BR2_PACKAGE_LIBDRM),yy)
LADYBIRD_DEPENDENCIES += libva libdrm
LADYBIRD_CONF_OPTS += -DENABLE_VAAPI=ON
else
LADYBIRD_CONF_OPTS += -DENABLE_VAAPI=OFF
endif

# Audio output goes through libpulse (PipeWire's pulse server on the Desktop);
# without it Ladybird builds with no audio backend.
ifeq ($(BR2_PACKAGE_PULSEAUDIO),y)
LADYBIRD_DEPENDENCIES += pulseaudio
endif

# The Khronos GLES2 headers (ANGLE does not install them): libglvnd's GLES
# dispatch, which Config.in selects where libglvnd is the GL provider, or Mesa's.
ifeq ($(BR2_PACKAGE_HAS_LIBGLES),y)
LADYBIRD_DEPENDENCIES += libgles
endif

# Cameras (getUserMedia) go through PipeWire. Without it (the Server) the camera
# service is built with no backend (patch 0005) and pages see no camera.
ifeq ($(BR2_PACKAGE_PIPEWIRE),y)
LADYBIRD_DEPENDENCIES += pipewire
endif

ifeq ($(BR2_PACKAGE_QT6WAYLAND),y)
LADYBIRD_DEPENDENCIES += qt6wayland
endif

ifeq ($(BR2_PACKAGE_QT6SVG),y)
LADYBIRD_DEPENDENCIES += qt6svg
endif

LADYBIRD_CMAKE_BACKEND = ninja
LADYBIRD_SUPPORTS_IN_SOURCE_BUILD = NO

# Release build, the spike's configuration. Warnings are not errors (0002: our rustc
# is newer than Ladybird's CI). No update check (updates come with the image), no
# tests, no headers. x86-64-v2 baseline: Ladybird's portable-binary setting.
LADYBIRD_CONF_OPTS += \
	-DRUST_TARGET_TRIPLE=$(RUSTC_TARGET_NAME) \
	-DRUST_CARGO=$(HOST_DIR)/bin/cargo \
	-DRUST_RUSTC=$(HOST_DIR)/bin/rustc \
	-DPython3_EXECUTABLE=$(HOST_DIR)/bin/python3 \
	-DLADYBIRD_VERSION=$(LADYBIRD_VERSION) \
	-DLADYBIRD_ENABLE_UPDATE_CHECK=OFF \
	-DLADYBIRD_BASELINE_CPU_TARGET=ON \
	-DBUILD_TESTING=OFF \
	-DENABLE_INSTALL_HEADERS=OFF \
	-DLADYBIRD_ENABLE_CCACHE=OFF \
	-DLADYBIRD_ENABLE_CPPTRACE=OFF \
	-DLAGOM_LINK_POOL_SIZE=2 \
	-DLADYBIRD_WARNINGS_AS_ERRORS=OFF \
	-DLADYBIRD_CACHE_DIR=$(LADYBIRD_CACHE_DIR) \
	-DENABLE_NETWORK_DOWNLOADS=OFF

# LibImageDecoders links WebP::webpdecoder, the decode-only subset of libwebp.
# Buildroot's webp builds libwebp (which has every decoder symbol) but not
# libwebpdecoder, and has no option for it: point Ladybird's FindWebP at libwebp.
LADYBIRD_CONF_OPTS += -DWebP_DECODER_LIBRARY=$(STAGING_DIR)/usr/lib/libwebp.so

# Buildroot's cargo environment (package/pkg-cargo.mk): the target linker is the
# cross gcc, build scripts and proc macros are built for the host with the host gcc.
LADYBIRD_CARGO_ENV = $(PKG_CARGO_ENV) CARGO_HOST_LINKER=$(HOSTCC_NOCCACHE)
LADYBIRD_CONF_ENV = $(LADYBIRD_CARGO_ENV)
LADYBIRD_MAKE_ENV = $(LADYBIRD_CARGO_ENV)

# PengyOS ships Ladybird as Waddle (patches 0006/0007; operator decision 2026-12-11).
# Upstream's desktop entry, D-Bus service, AppStream file and icon carry the
# org.ladybird.Ladybird id; the app now reports io.catbee.pengyos.Waddle, so they
# are replaced by ours. `waddle` is the command; `ladybird` stays for scripts and
# agents (headless use, ladybird-driver). The About page shows waddle.svg, and
# app-browser.png is the icon of Ladybird's internal pages (about:settings etc.).
LADYBIRD_BRANDING = $(LADYBIRD_PKGDIR)/branding
define LADYBIRD_INSTALL_WADDLE_BRANDING
	rm -f $(TARGET_DIR)/usr/share/applications/org.ladybird.Ladybird.desktop \
		$(TARGET_DIR)/usr/share/metainfo/org.ladybird.Ladybird.metainfo.xml \
		$(TARGET_DIR)/usr/share/dbus-1/services/org.ladybird.Ladybird.service \
		$(TARGET_DIR)/usr/share/icons/hicolor/scalable/apps/org.ladybird.Ladybird.svg
	$(INSTALL) -D -m 0644 $(LADYBIRD_BRANDING)/io.catbee.pengyos.Waddle.desktop \
		$(TARGET_DIR)/usr/share/applications/io.catbee.pengyos.Waddle.desktop
	$(INSTALL) -D -m 0644 $(LADYBIRD_BRANDING)/waddle.svg \
		$(TARGET_DIR)/usr/share/icons/hicolor/scalable/apps/io.catbee.pengyos.Waddle.svg
	$(INSTALL) -D -m 0644 $(LADYBIRD_BRANDING)/waddle.svg \
		$(TARGET_DIR)/usr/share/Lagom/icons/waddle.svg
	$(INSTALL) -D -m 0644 $(LADYBIRD_BRANDING)/waddle-48.png \
		$(TARGET_DIR)/usr/share/Lagom/icons/48x48/app-browser.png
	ln -sf ladybird $(TARGET_DIR)/usr/bin/waddle
endef
LADYBIRD_POST_INSTALL_TARGET_HOOKS += LADYBIRD_INSTALL_WADDLE_BRANDING

$(eval $(cmake-package))
