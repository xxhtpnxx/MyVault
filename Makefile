TARGET := iphone:clang:16.5:14.0
ARCHS = arm64 arm64e
THEOS_PACKAGE_SCHEME = rootless
INSTALL_TARGET_PROCESSES = SpringBoard Preferences

include $(THEOS)/makefiles/common.mk

TWEAK_NAME = CopyHTPN

CopyHTPN_FILES = Tweak.x MVStore.m MVPriceChange.m MVItemMenu.m MVPhonePicker.m MVKeyFx.m MVClipList.m MVTextViewer.m MVPanelController.m MVPanelController+Compact.m MVCompactCard.m MVCompactPreview.m MVColorSheet.m MVPanelController+Select.m MVPanelController+KhoPair.m MVPanelController+Filter.m MVPanelController+Actions.m MVPanelController+Table.m MVPanelController+Menus.m MVItemCell.m MVCardCell.m MVBubbleWindow.m MVTextPrompt.m MVEditorController.m MVEditSession.m MVSearchKeyboard.m MVSnapshot.m MVAppHost.m MVCardContainer.m MVLicense.m MVBackup.m MVScriptRunner.m MVScriptText.m MVScriptArea.m MVExtras.m MVFBPicker.m MVCopyVault.m MVCopyVaultUI.m MVSettingsController.m MVSendScript.m MVKho.m MVToast.m MVAutoSort.m MVImageTrim.m MVKeyBar.m MVDockBar.m MVSnipPopup.m MVZaloShare.m MVAITemplates.m MVKhach.m MVDuyet.m MVWatermark.m MVStats.m MVHopDong.m MVFBBatch.m MVPhotoEnhance.m MVScriptAIEdit.m MVFilterSheet.m MVListingUI.m MVListingScore.m MVAIChat.m MVAIChips.m MVAIVoice.m MVAIDictate.m MVPostSession.m Style.cpp Dehaze.cpp
CopyHTPN_CFLAGS = -fobjc-arc
CopyHTPN_CCFLAGS = -std=c++14 -O3
CopyHTPN_LIBRARIES += c++
Style.cpp_CFLAGS = -Wno-error -O3
Dehaze.cpp_CFLAGS = -Wno-error -O3
CopyHTPN_LDFLAGS = -lz
CopyHTPN_WEAK_FRAMEWORKS = PhotosUI Contacts PDFKit Speech
CopyHTPN_FRAMEWORKS = AVFoundation UserNotifications UIKit CoreImage Vision CoreText UniformTypeIdentifiers Security JavaScriptCore ImageIO QuickLook

include $(THEOS_MAKE_PATH)/tweak.mk

SUBPROJECTS += copyhtpnprefs hopdongapp khachapp duyetapp
include $(THEOS_MAKE_PATH)/aggregate.mk
