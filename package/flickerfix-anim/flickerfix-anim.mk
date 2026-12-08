################################################################################
#
# flickerfix-anim
#
################################################################################

FLICKERFIX_ANIM_VERSION = 1
FLICKERFIX_ANIM_SITE = $(BR2_EXTERNAL_FLICKERFIX_PATH)/package/flickerfix-anim/src
FLICKERFIX_ANIM_SITE_METHOD = local
FLICKERFIX_ANIM_LICENSE = GPL-2.0

define FLICKERFIX_ANIM_BUILD_CMDS
	$(TARGET_CC) $(TARGET_CFLAGS) -Wall -o $(@D)/flickerfix-anim \
		$(@D)/flickerfix-anim.c $(TARGET_LDFLAGS)
endef

define FLICKERFIX_ANIM_INSTALL_TARGET_CMDS
	$(INSTALL) -D -m 0755 $(@D)/flickerfix-anim $(TARGET_DIR)/usr/bin/flickerfix-anim
endef

$(eval $(generic-package))
