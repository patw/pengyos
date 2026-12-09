################################################################################
#
# ffmpeg-ladybird
#
################################################################################

# Ladybird requires its own FFmpeg: CMake looks up libavcodec-ladybird (and avutil,
# swresample) by pkg-config and LibMediaCodecs loads them at run time. Built as
# Ladybird's vcpkg port builds it (Meta/CMake/vcpkg/overlay-ports/ffmpeg): its
# patches (0050-0104; 0100 gives the libraries their own symbol versions; 0040
# is left out: it adds a Chromium accessor to libavformat, which is not built), the
# -ladybird build suffix, and only the components and codecs LibMedia uses. Same
# release and tarball as ffmpeg-pengyos (9.0.2, GPG-verified), and the same carried
# avutil fix (0001). LGPL only: no GPL or nonfree component is enabled.
FFMPEG_LADYBIRD_VERSION = 9.0.2
FFMPEG_LADYBIRD_SOURCE = ffmpeg-$(FFMPEG_LADYBIRD_VERSION).tar.xz
FFMPEG_LADYBIRD_SITE = https://ffmpeg.org/releases
FFMPEG_LADYBIRD_INSTALL_STAGING = YES
FFMPEG_LADYBIRD_LICENSE = LGPL-2.1+
FFMPEG_LADYBIRD_LICENSE_FILES = LICENSE.md COPYING.LGPLv2.1
FFMPEG_LADYBIRD_CPE_ID_VENDOR = ffmpeg
FFMPEG_LADYBIRD_CPE_ID_PRODUCT = ffmpeg
# 0001 (as ffmpeg-pengyos)
FFMPEG_LADYBIRD_IGNORE_CVES += CVE-2026-107678
# libavformat is not built (--disable-avformat), so the RTSP redirect bug
# ffmpeg-pengyos patches is not in this package.
FFMPEG_LADYBIRD_IGNORE_CVES += CVE-2026-107696

FFMPEG_LADYBIRD_DEPENDENCIES = host-pkgconf dav1d libvpx opus zlib

FFMPEG_LADYBIRD_DECODERS = vp8,vp9,libdav1d,theora,vorbis,opus,flac,mp3float,pcm_u8,pcm_s16le,pcm_s24le,pcm_s32le,pcm_f32le,pcm_alaw,pcm_mulaw,av1
FFMPEG_LADYBIRD_HWACCELS =

FFMPEG_LADYBIRD_CONF_OPTS = \
	--prefix=/usr \
	--enable-pic --disable-doc --enable-runtime-cpudetect \
	--disable-autodetect --build-suffix=-ladybird \
	--enable-pthreads --enable-shared --disable-static \
	--disable-programs --disable-avdevice --disable-avfilter \
	--disable-avformat --disable-swscale \
	--enable-avcodec --enable-swresample \
	--enable-zlib --enable-libdav1d --enable-libopus --enable-libvpx \
	--disable-everything --disable-network \
	--enable-parser=vp8,vp9,av1,mpegaudio \
	--enable-encoder=libopus,libvpx_vp8

ifeq ($(BR2_PACKAGE_VULKAN_LOADER)$(BR2_PACKAGE_LIBDRM),yy)
FFMPEG_LADYBIRD_CONF_OPTS += --enable-vulkan --enable-libdrm
FFMPEG_LADYBIRD_DEPENDENCIES += vulkan-headers vulkan-loader libdrm
FFMPEG_LADYBIRD_HWACCELS += vp9_vulkan av1_vulkan
endif
ifeq ($(BR2_PACKAGE_LIBVA)$(BR2_PACKAGE_LIBDRM),yy)
FFMPEG_LADYBIRD_CONF_OPTS += --enable-vaapi --enable-libdrm
FFMPEG_LADYBIRD_DEPENDENCIES += libva libdrm
FFMPEG_LADYBIRD_HWACCELS += vp9_vaapi av1_vaapi
endif
FFMPEG_LADYBIRD_CONF_OPTS += \
	--enable-decoder=$(FFMPEG_LADYBIRD_DECODERS) \
	$(if $(strip $(FFMPEG_LADYBIRD_HWACCELS)),--enable-hwaccel=$(subst $(space),$(comma),$(strip $(FFMPEG_LADYBIRD_HWACCELS))))

# FFmpeg's configure is not autoconf (as package/ffmpeg).
define FFMPEG_LADYBIRD_CONFIGURE_CMDS
	(cd $(@D) && rm -rf config.cache && \
	$(TARGET_CONFIGURE_OPTS) \
	$(TARGET_CONFIGURE_ARGS) \
	./configure \
		--enable-cross-compile \
		--cross-prefix=$(TARGET_CROSS) \
		--sysroot=$(STAGING_DIR) \
		--host-cc="$(HOSTCC)" \
		--arch=$(BR2_ARCH) \
		--target-os="linux" \
		--disable-stripping \
		--pkg-config="$(PKG_CONFIG_HOST_BINARY)" \
		$(FFMPEG_LADYBIRD_CONF_OPTS) \
	)
endef

$(eval $(autotools-package))
