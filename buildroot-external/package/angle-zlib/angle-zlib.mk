################################################################################
#
# angle-zlib
#
################################################################################

# ANGLE builds Chromium's zlib wrapper (third_party/zlib, google/compression_utils)
# into libGLESv2 for its program cache. Source only: angle copies this tree into
# its own third_party/zlib before configuring. Commit = ANGLE_THIRDPARTY_ZLIB_COMMIT
# of Ladybird's ANGLE port (chromium/7258). googlesource has no stable archives, so
# it is a git download, made reproducible by Buildroot.
ANGLE_ZLIB_VERSION = 4028ebf8710ee39d2286cb0f847f9b95c59f84d8
ANGLE_ZLIB_SITE = https://chromium.googlesource.com/chromium/src/third_party/zlib
ANGLE_ZLIB_SITE_METHOD = git
ANGLE_ZLIB_LICENSE = Zlib
ANGLE_ZLIB_LICENSE_FILES = LICENSE
ANGLE_ZLIB_INSTALL_TARGET = NO

$(eval $(generic-package))
