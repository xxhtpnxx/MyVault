// Shared constants between the tweak (SpringBoard + apps) and the Settings bundle.
#pragma once
#import <Foundation/Foundation.h>

#define kMVPrefsDomain      @"com.yourname.myvault"

// Darwin notifications (work across sandboxed processes)
#define kMVNotifyPrefs      "com.yourname.myvault/prefs"    // Settings changed      (Settings -> SpringBoard)
#define kMVNotifyClear      "com.yourname.myvault/clear"    // Clear history button  (Settings -> SpringBoard)
#define kMVNotifyOpenKB     "com.yourname.myvault/open-kb"  // Keyboard button tap   (App -> SpringBoard)
#define kMVNotifyPaste      "com.yourname.myvault/paste"    // Item picked, paste it (SpringBoard -> App)
#define kMVNotifyKBState    "com.yourname.myvault/kbstate"  // Keyboard settings carried in notify state (SpringBoard -> Apps)

// "Sửa nội dung" hand-off (text travels through the clipboard)
#define kMVNotifyEditRequestPrefix "com.yourname.myvault/edit"  // + "/<bundle id>"  (SpringBoard -> frontmost app)
#define kMVNotifyEditAck    "com.yourname.myvault/edit-ack"     // app opened the editor  (App -> SpringBoard)
#define kMVNotifyEditSaved  "com.yourname.myvault/edit-saved"   // edited text on clipboard (App -> SpringBoard)
#define kMVNotifyEditCancel "com.yourname.myvault/edit-cancel"  // editing cancelled      (App -> SpringBoard)

typedef NS_ENUM(NSInteger, MVKeyboardMode) {
    MVKeyboardModeOff = 0,
    MVKeyboardModeReplaceMic = 1,   // replace the dictation (mic) button
    MVKeyboardModeBesideMic = 2,    // add next to the mic button
};

// Sandboxed apps cannot read our preferences file, so SpringBoard packs the
// keyboard-related settings into a 64-bit notify state that any app can read.
#define MVKBPublished   (1ULL << 0)
#define MVKBEnabled     (1ULL << 1)
#define MVKBLongPress   (1ULL << 2)
#define MVKBSwipe       (1ULL << 3)
#define MVKBModeShift   8
#define MVKBSensShift   10

// Swipe-up sensitivity on the keyboard bottom bar
typedef NS_ENUM(NSInteger, MVSwipeSensitivity) {
    MVSwipeSlow = 0,      // Chậm
    MVSwipeMedium = 1,    // Vừa
    MVSwipeFast = 2,      // Nhanh
    MVSwipeVeryFast = 3,  // Rất nhanh
};

static inline uint64_t MVEncodeKBState(BOOL enabled, MVKeyboardMode mode, BOOL longPress,
                                       BOOL swipe, MVSwipeSensitivity sens) {
    uint64_t s = MVKBPublished;
    if (enabled)   s |= MVKBEnabled;
    if (longPress) s |= MVKBLongPress;
    if (swipe)     s |= MVKBSwipe;
    s |= ((uint64_t)(mode & 0x3)) << MVKBModeShift;
    s |= ((uint64_t)(sens & 0x3)) << MVKBSensShift;
    return s;
}
