################################################################################
#
# llvmlibc-headers
#
################################################################################

# Ladybird's AK compiles LLVM libc's header-only math (POS-050). Ladybird pins a
# commit of llvm-project main (double sinh/cosh/tanh are not in a release yet;
# its port says LLVM 24's release tarball can replace it). The archive is all of
# llvm-project (309 MB); only libc/ is extracted, and only its headers installed,
# at the paths Ladybird's vcpkg port (llvm-libc) installs them. Not named
# llvm-libc-headers: pengyos-build would read BR2_PACKAGE_LLVM_LIBC_HEADERS as an
# option of the llvm package and rebuild LLVM (pengyos_build/stale.py, owning_package).
LLVMLIBC_HEADERS_VERSION = e54169423e7ee5d8b41c2f1b6f7a59000c901ee0
LLVMLIBC_HEADERS_SITE = $(call github,llvm,llvm-project,$(LLVMLIBC_HEADERS_VERSION))
LLVMLIBC_HEADERS_LICENSE = Apache-2.0 with LLVM exception
LLVMLIBC_HEADERS_LICENSE_FILES = libc/LICENSE.TXT
LLVMLIBC_HEADERS_INSTALL_STAGING = YES
LLVMLIBC_HEADERS_INSTALL_TARGET = NO

define LLVMLIBC_HEADERS_EXTRACT_CMDS
	$(call suitable-extractor,$(LLVMLIBC_HEADERS_SOURCE)) \
		$(LLVMLIBC_HEADERS_DL_DIR)/$(LLVMLIBC_HEADERS_SOURCE) | \
		$(TAR) --strip-components=1 -C $(@D) $(TAR_OPTIONS) - \
		llvm-project-$(LLVMLIBC_HEADERS_VERSION)/libc
endef

define LLVMLIBC_HEADERS_INSTALL_STAGING_CMDS
	cd $(@D)/libc && for d in hdr include shared src/__support src/string/memory_utils; do \
		find $$d -name '*.h' -exec $(INSTALL) -D -m 0644 {} \
			$(STAGING_DIR)/usr/include/llvm-libc/{} \; || exit 1; \
	done
endef

$(eval $(generic-package))
