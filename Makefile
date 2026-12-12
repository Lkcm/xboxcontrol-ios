TARGET := iphone:clang:16.5:12.0
ARCHS := arm64
DEBUG := 0
FINALPACKAGE := 1
_THEOS_PLATFORM_DPKG_DEB_COMPRESSION := gzip

include $(THEOS)/makefiles/common.mk

SUBPROJECTS += daemon app

include $(THEOS_MAKE_PATH)/aggregate.mk
