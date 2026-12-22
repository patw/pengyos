################################################################################
#
# godot
#
################################################################################

# Godot Engine 4.x (GDScript editor + runtime) for PengyOS Desktop.
# One binary serves both as the runtime for the pack-in PengyOS games
# (`godot --path /usr/share/pengyos-games/<game>`) and as a first-class 2D/3D
# game development IDE for users and Pengy agents (`godot --editor`).
GODOT_VERSION = 4.8-stable
GODOT_SOURCE = godot-$(GODOT_VERSION).tar.xz
GODOT_SITE = https://github.com/godotengine/godot/releases/download/$(GODOT_VERSION)
GODOT_LICENSE = MIT
GODOT_LICENSE_FILES = LICENSE.txt
GODOT_CPE_ID_VENDOR = godotengine
GODOT_CPE_ID_PRODUCT = godot_engine

GODOT_DEPENDENCIES = \
	host-pkgconf \
	host-scons \
	host-wayland \
	alsa-lib \
	dbus \
	fontconfig \
	freetype \
	libglvnd \
	libxkbcommon \
	mesa3d \
	pulseaudio \
	systemd \
	vulkan-headers \
	vulkan-loader \
	wayland \
	wayland-protocols \
	xlib_libX11 \
	xlib_libXcursor \
	xlib_libXext \
	xlib_libXi \
	xlib_libXinerama \
	xlib_libXrandr \
	xlib_libXrender

# Use Buildroot's cross-toolchain wrapper (which carries --sysroot=$(STAGING_DIR))
# and Buildroot's host pkg-config + wayland-scanner.
# production=yes enables release optimizations; lto=none keeps rebuilds fast and
# predictable while Buildroot strips the installed binary.
GODOT_SCONS_OPTS = \
	-j$(PARALLEL_JOBS) \
	platform=linuxbsd \
	arch=x86_64 \
	target=editor \
	production=yes \
	lto=none \
	debug_symbols=no \
	use_volk=yes \
	vulkan=yes \
	opengl3=yes \
	wayland=yes \
	x11=yes \
	pulseaudio=yes \
	alsa=yes \
	dbus=yes \
	fontconfig=yes \
	udev=yes \
	speechd=no \
	tests=no \
	CC="$(TARGET_CC)" \
	CXX="$(TARGET_CXX)" \
	AR="$(TARGET_AR)" \
	RANLIB="$(TARGET_RANLIB)" \
	LINKFLAGS="$(TARGET_LDFLAGS)" \
	ccflags="$(TARGET_CFLAGS)" \
	cxxflags="$(TARGET_CXXFLAGS)"

define GODOT_BUILD_CMDS
	cd $(@D) && \
		$(TARGET_MAKE_ENV) \
		PKG_CONFIG="$(PKG_CONFIG_HOST_BINARY)" \
		$(SCONS) $(GODOT_SCONS_OPTS)
endef

define GODOT_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/bin/godot.linuxbsd.editor.x86_64 \
		$(TARGET_DIR)/usr/bin/godot
	ln -sfn godot $(TARGET_DIR)/usr/bin/godot4
endef

$(eval $(generic-package))
