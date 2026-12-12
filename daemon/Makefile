TARGET := iphone:clang:16.5:12.0
ARCHS := arm64
DEBUG := 0
FINALPACKAGE := 1

include $(THEOS)/makefiles/common.mk

TOOL_NAME := xboxcontrold

xboxcontrold_FILES := main.m
xboxcontrold_CFLAGS := -fobjc-arc -Wall -Wextra
xboxcontrold_FRAMEWORKS := Foundation CoreFoundation IOKit GameController
xboxcontrold_CODESIGN_FLAGS := -Sentitlements.plist
xboxcontrold_INSTALL_PATH := /usr/bin

include $(THEOS_MAKE_PATH)/tool.mk
