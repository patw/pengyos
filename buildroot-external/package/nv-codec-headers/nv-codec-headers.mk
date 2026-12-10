################################################################################
#
# nv-codec-headers
#
################################################################################

# FFmpeg's headers for NVIDIA's video engines (ffnvcodec), POS-053: with them
# FFmpeg builds h264/hevc/av1_nvenc and the NVDEC hwaccels. Headers and a .pc
# file only; nothing is linked. FFmpeg dlopens libnvidia-encode.so and
# libnvcuvid.so from the driver (nvidia-open ships both) at run time, so the
# encoders fail to open, harmlessly, on a machine without an NVIDIA GPU.
# Staging only: nothing goes into the image.
NV_CODEC_HEADERS_VERSION = 13.1.15.0
NV_CODEC_HEADERS_SITE = $(call github,FFmpeg,nv-codec-headers,n$(NV_CODEC_HEADERS_VERSION))
# MIT, stated in each header (the archive has no license file).
NV_CODEC_HEADERS_LICENSE = MIT
NV_CODEC_HEADERS_LICENSE_FILES = include/ffnvcodec/nvEncodeAPI.h
NV_CODEC_HEADERS_INSTALL_STAGING = YES
NV_CODEC_HEADERS_INSTALL_TARGET = NO

define NV_CODEC_HEADERS_BUILD_CMDS
	$(TARGET_MAKE_ENV) $(MAKE) -C $(@D) PREFIX=/usr
endef

define NV_CODEC_HEADERS_INSTALL_STAGING_CMDS
	$(TARGET_MAKE_ENV) $(MAKE) -C $(@D) PREFIX=/usr DESTDIR=$(STAGING_DIR) install
endef

$(eval $(generic-package))
