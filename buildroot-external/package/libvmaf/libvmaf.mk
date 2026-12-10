################################################################################
#
# libvmaf
#
################################################################################

# Netflix's VMAF, the perceptual video-quality score (POS-053): FFmpeg's
# libvmaf filter, to judge a transcode against its source. (FFmpeg's own
# vmafmotion filter is only one of VMAF's features, not the score.) The
# default models are compiled into the library, which needs xxd at build time:
# host-vim provides it, rather than whatever the build host has.
LIBVMAF_VERSION = 3.2.1
LIBVMAF_SOURCE = vmaf-$(LIBVMAF_VERSION).tar.gz
LIBVMAF_SITE = https://github.com/Netflix/vmaf/archive/v$(LIBVMAF_VERSION)
LIBVMAF_SUBDIR = libvmaf
LIBVMAF_LICENSE = BSD-2-Clause-Patent
LIBVMAF_LICENSE_FILES = LICENSE
LIBVMAF_CPE_ID_VENDOR = netflix
LIBVMAF_CPE_ID_PRODUCT = vmaf
LIBVMAF_INSTALL_STAGING = YES
LIBVMAF_DEPENDENCIES = host-nasm host-vim
LIBVMAF_CONF_OPTS = \
	-Denable_tests=false \
	-Denable_docs=false \
	-Denable_tools=false \
	-Denable_asm=true \
	-Dbuilt_in_models=true \
	-Denable_float=false \
	-Denable_cuda=false \
	-Denable_nvtx=false

$(eval $(meson-package))
