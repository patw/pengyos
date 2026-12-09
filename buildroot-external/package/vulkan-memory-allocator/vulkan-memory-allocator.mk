################################################################################
#
# vulkan-memory-allocator
#
################################################################################

# Header-only; skia (skia_vulkan_memory_allocator_dir) and Ladybird's Vulkan path
# need it (POS-050). Ladybird's vcpkg pin.
VULKAN_MEMORY_ALLOCATOR_VERSION = 3.5.0
VULKAN_MEMORY_ALLOCATOR_SITE = $(call github,GPUOpen-LibrariesAndSDKs,VulkanMemoryAllocator,v$(VULKAN_MEMORY_ALLOCATOR_VERSION))
VULKAN_MEMORY_ALLOCATOR_LICENSE = MIT
VULKAN_MEMORY_ALLOCATOR_LICENSE_FILES = LICENSE.txt
VULKAN_MEMORY_ALLOCATOR_INSTALL_STAGING = YES
VULKAN_MEMORY_ALLOCATOR_INSTALL_TARGET = NO
VULKAN_MEMORY_ALLOCATOR_DEPENDENCIES = vulkan-headers
VULKAN_MEMORY_ALLOCATOR_CONF_OPTS = -DVMA_BUILD_SAMPLES=OFF

$(eval $(cmake-package))
