TARGET := iphone:clang:16.5:12.0
ARCHS := arm64
DEBUG := 0
FINALPACKAGE := 1

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME := XboxControl

XboxControl_FILES := main.m AppDelegate.m
XboxControl_CFLAGS := -fobjc-arc -Wall -Wextra
XboxControl_FRAMEWORKS := UIKit Foundation CoreBluetooth GameController
XboxControl_PRIVATE_FRAMEWORKS := BluetoothManager
XboxControl_CODESIGN_FLAGS := -Sentitlements.plist

include $(THEOS_MAKE_PATH)/application.mk
