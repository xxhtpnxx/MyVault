TARGET := iphone:clang:latest:14.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = MyVaultPrefs

MyVaultPrefs_FILES = MVRootListController.m
MyVaultPrefs_FRAMEWORKS = UIKit
MyVaultPrefs_PRIVATE_FRAMEWORKS = Preferences
MyVaultPrefs_INSTALL_PATH = /Library/PreferenceBundles
MyVaultPrefs_CFLAGS = -fobjc-arc -I..

include $(THEOS_MAKE_PATH)/bundle.mk
