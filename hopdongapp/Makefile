TARGET := iphone:clang:16.5:14.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = HopDong
HopDong_FILES = main.m
HopDong_FRAMEWORKS = UIKit
HopDong_CFLAGS = -fobjc-arc
HopDong_CODESIGN_FLAGS = -Sentitlements.plist

include $(THEOS_MAKE_PATH)/application.mk
