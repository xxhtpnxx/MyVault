TARGET := iphone:clang:16.5:14.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME = rootless
INSTALL_TARGET_PROCESSES = SpringBoard Preferences

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = MyVault

MyVault_FILES = Tweak.x MVStore.m MVPanelController.m MVItemCell.m MVBubbleWindow.m MVTextPrompt.m MVEditorController.m MVEditSession.m MVSearchKeyboard.m
MyVault_CFLAGS = -fobjc-arc
MyVault_FRAMEWORKS = UIKit

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += myvaultprefs
include $(THEOS_MAKE_PATH)/aggregate.mk
