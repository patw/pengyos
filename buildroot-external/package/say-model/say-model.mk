################################################################################
#
# say-model
#
################################################################################

# A Hugging Face revision, not a branch: the file under it never changes, and
# the hash below is the one tools/say was tested against.
SAY_MODEL_VERSION = 8e89ae2a718ee4bb893c67d67657e520e6112faf
SAY_MODEL_SITE = https://huggingface.co/KittenML/kitten-tts-2-mini/resolve/$(SAY_MODEL_VERSION)
SAY_MODEL_SOURCE = kitten_tts_2_mini.onnx
# The model card: its front matter is where the licence is declared (the
# repository has no LICENSE file).
SAY_MODEL_EXTRA_DOWNLOADS = README.md
SAY_MODEL_LICENSE = Apache-2.0
SAY_MODEL_LICENSE_FILES = README.md

# Not an archive: copy the two files into the build dir.
define SAY_MODEL_EXTRACT_CMDS
	cp $(SAY_MODEL_DL_DIR)/$(SAY_MODEL_SOURCE) $(SAY_MODEL_DL_DIR)/README.md $(@D)/
endef

define SAY_MODEL_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0644 $(@D)/$(SAY_MODEL_SOURCE) \
		$(TARGET_DIR)/usr/share/say/$(SAY_MODEL_SOURCE)
endef

$(eval $(generic-package))
