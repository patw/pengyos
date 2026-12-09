################################################################################
#
# gn
#
################################################################################

# Host tool only: skia (Ladybird's 2D library) is configured with GN. GN has no
# release tarballs, so the version is the commit Ladybird's skia port was proven
# with (the 2026-12-09 spike, POS-050). Buildroot makes the git download a
# reproducible tarball, which is what gn.hash pins.
GN_VERSION = 97b68a0bb62b7528bc3491c7949d6804223c2b82
GN_SITE = https://gn.googlesource.com/gn
GN_SITE_METHOD = git
GN_LICENSE = BSD-3-Clause
GN_LICENSE_FILES = LICENSE
HOST_GN_DEPENDENCIES = host-ninja host-python3

# gen.py derives last_commit_position.h from `git describe`, and the download has
# no .git: write the header gen.py would have written for this commit (2255).
define HOST_GN_CONFIGURE_CMDS
	mkdir -p $(@D)/out
	printf '%s\n' '#ifndef OUT_LAST_COMMIT_POSITION_H_' \
		'#define OUT_LAST_COMMIT_POSITION_H_' \
		'#define LAST_COMMIT_POSITION_NUM 2255' \
		'#define LAST_COMMIT_POSITION "2255 ($(shell echo $(GN_VERSION) | cut -c1-7))"' \
		'#endif' > $(@D)/out/last_commit_position.h
	cd $(@D) && $(HOST_CONFIGURE_OPTS) $(HOST_DIR)/bin/python3 build/gen.py \
		--no-last-commit-position --allow-warnings
endef

define HOST_GN_BUILD_CMDS
	$(HOST_MAKE_ENV) $(HOST_DIR)/bin/ninja -j$(PARALLEL_JOBS) -C $(@D)/out gn
endef

define HOST_GN_INSTALL_CMDS
	$(INSTALL) -D -m 0755 $(@D)/out/gn $(HOST_DIR)/bin/gn
endef

$(eval $(host-generic-package))
