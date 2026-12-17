TARGET := iphone:clang:16.5:14.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = SoKhach
SoKhach_FILES = main.m
SoKhach_FRAMEWORKS = UIKit
SoKhach_CFLAGS = -fobjc-arc
SoKhach_CODESIGN_FLAGS = -Sentitlements.plist

include $(THEOS_MAKE_PATH)/application.mk
