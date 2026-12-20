TARGET := iphone:clang:16.5:14.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME = rootless

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = PheDuyet
PheDuyet_FILES = main.m
PheDuyet_FRAMEWORKS = UIKit
PheDuyet_CFLAGS = -fobjc-arc
PheDuyet_CODESIGN_FLAGS = -Sentitlements.plist

include $(THEOS_MAKE_PATH)/application.mk
