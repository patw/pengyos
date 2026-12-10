################################################################################
#
# svt-av1
#
################################################################################

# The AV1 software encoder FFmpeg uses (libsvtav1), POS-053. Buildroot 2026.11
# ships none (dav1d is a decoder). Chosen over rav1e: several times faster at
# equal quality and a plain CMake build, not a cargo one. Only the library is
# built: FFmpeg is the front end, so SvtAv1EncApp is left out.
SVT_AV1_VERSION = 4.3.0
SVT_AV1_SOURCE = SVT-AV1-v$(SVT_AV1_VERSION).tar.gz
SVT_AV1_SITE = https://gitlab.com/AOMediaCodec/SVT-AV1/-/archive/v$(SVT_AV1_VERSION)
SVT_AV1_LICENSE = BSD-3-Clause-Clear, BSD-2-Clause, AOM Patent License 1.0
SVT_AV1_LICENSE_FILES = LICENSE.md LICENSE-BSD2.md PATENTS.md
SVT_AV1_CPE_ID_VENDOR = aomedia
SVT_AV1_CPE_ID_PRODUCT = svt-av1
SVT_AV1_INSTALL_STAGING = YES
SVT_AV1_DEPENDENCIES = host-nasm
# LTO off: Buildroot's toolchain wrapper and the static archives it would need
# are not set up for it, and the encoder's hot paths are hand-written asm.
SVT_AV1_CONF_OPTS = \
	-DBUILD_APPS=OFF \
	-DBUILD_TESTING=OFF \
	-DSVT_AV1_LTO=OFF \
	-DNATIVE=OFF \
	-DREPRODUCIBLE_BUILDS=ON \
	-DCMAKE_ASM_NASM_COMPILER=$(HOST_DIR)/bin/nasm

$(eval $(cmake-package))
