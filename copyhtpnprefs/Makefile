TARGET := iphone:clang:16.5:14.0
ARCHS = arm64 arm64e

include $(THEOS)/makefiles/common.mk

BUNDLE_NAME = CopyHTPNPrefs

CopyHTPNPrefs_FILES = MVRootListController.m ../MVAIChips.m ../MVAIVoice.m ../MVAITemplates.m ../MVColorSheet.m ../MVScriptAIEdit.m ../MVScriptArea.m ../MVScriptText.m
CopyHTPNPrefs_FRAMEWORKS = UIKit UniformTypeIdentifiers JavaScriptCore
CopyHTPNPrefs_PRIVATE_FRAMEWORKS = Preferences
CopyHTPNPrefs_INSTALL_PATH = /Library/PreferenceBundles
CopyHTPNPrefs_CFLAGS = -fobjc-arc -I.. -DMV_PREFS_BUILD

include $(THEOS_MAKE_PATH)/bundle.mk
