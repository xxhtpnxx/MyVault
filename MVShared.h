// Shared constants between the tweak (SpringBoard + apps) and the Settings bundle.
#pragma once
#import <Foundation/Foundation.h>

#define kMVPrefsDomain      @"com.htpn.copyhtpn"

// Darwin notifications (work across sandboxed processes)
#define kMVNotifyPrefs      "com.htpn.copyhtpn/prefs"    // Settings changed      (Settings -> SpringBoard)
#define kMVNotifyClear      "com.htpn.copyhtpn/clear"    // Clear history button  (Settings -> SpringBoard)
#define kMVNotifyOpenKB     "com.htpn.copyhtpn/open-kb"  // Keyboard button tap   (App -> SpringBoard)
#define kMVNotifyPaste      "com.htpn.copyhtpn/paste"    // Item picked, paste it (SpringBoard -> App)
#define kMVNotifyKBState    "com.htpn.copyhtpn/kbstate"  // Keyboard settings carried in notify state (SpringBoard -> Apps)

// In-app panel (the panel runs inside the frontmost app so it gets the real keyboard)
#define kMVNotifyShowPrefix "com.htpn.copyhtpn/show"       // + "/<bundle id>"  (SpringBoard -> app)
#define kMVNotifyShowAck    "com.htpn.copyhtpn/show-ack"   // app is showing the panel (App -> SpringBoard)
#define kMVNotifyClosed     "com.htpn.copyhtpn/closed"     // app closed the panel     (App -> SpringBoard)
#define kMVNotifyCmd        "com.htpn.copyhtpn/cmd"        // command files waiting    (App -> SpringBoard)
#define kMVNotifyOpenInApp  "com.htpn.copyhtpn/open-inapp" // app opened its panel from its own snapshot (App -> SpringBoard)
#define kMVNotifyRefreshedPrefix "com.htpn.copyhtpn/refreshed" // + "/<bundle id>": fresh snapshot written (SpringBoard -> app)
#define kMVClientDirName    @"CopyHTPN"                    // <app home>/tmp/CopyHTPN

// Backup / restore (Settings <-> SpringBoard); results travel in preferences
#define kMVNotifyBackup      "com.htpn.copyhtpn/backup"
#define kMVNotifyBackupDone  "com.htpn.copyhtpn/backup-done"
#define kMVNotifyRestore     "com.htpn.copyhtpn/restore"
#define kMVNotifyRestoreDone "com.htpn.copyhtpn/restore-done"
#define kMVNotifyICloud      "com.htpn.copyhtpn/icloud"       // "Sao lưu lên iCloud ngay" (Settings -> SpringBoard)
#define kMVNotifyICloudDone  "com.htpn.copyhtpn/icloud-done"
#define kMVNotifyDebugExport     "com.htpn.copyhtpn/debug-export"
#define kMVNotifyDebugExportDone "com.htpn.copyhtpn/debug-export-done"
#define kMVNotifyScriptImport     "com.htpn.copyhtpn/script-import"      // Settings picked a .js (path in prefs)
#define kMVNotifyScriptImportDone "com.htpn.copyhtpn/script-import-done"

// "Sửa nội dung" hand-off (text travels through the clipboard)
#define kMVNotifyEditRequestPrefix "com.htpn.copyhtpn/edit"  // + "/<bundle id>"  (SpringBoard -> frontmost app)
#define kMVNotifyEditAck    "com.htpn.copyhtpn/edit-ack"     // app opened the editor  (App -> SpringBoard)
#define kMVNotifyEditSaved  "com.htpn.copyhtpn/edit-saved"   // edited text on clipboard (App -> SpringBoard)
#define kMVNotifyEditCancel "com.htpn.copyhtpn/edit-cancel"  // editing cancelled      (App -> SpringBoard)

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
#define MVKBInstant     (1ULL << 4)   // activated + in-app panel on: apps may open the panel themselves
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
                                       BOOL swipe, MVSwipeSensitivity sens, BOOL instant) {
    uint64_t s = MVKBPublished;
    if (instant)   s |= MVKBInstant;
    if (enabled)   s |= MVKBEnabled;
    if (longPress) s |= MVKBLongPress;
    if (swipe)     s |= MVKBSwipe;
    s |= ((uint64_t)(mode & 0x3)) << MVKBModeShift;
    s |= ((uint64_t)(sens & 0x3)) << MVKBSensShift;
    return s;
}

// CopyHTPN dark palette (charcoal, like the reference design)
#import <UIKit/UIKit.h>
#define MVRGB(r, g, b) [UIColor colorWithRed:(r) / 255.0 green:(g) / 255.0 blue:(b) / 255.0 alpha:1]
#define MVColorCard       MVRGB(44, 44, 46)    // panel background
#define MVColorSidebar    MVRGB(58, 58, 60)    // folder column
#define MVColorField      MVRGB(64, 64, 68)    // search field
#define MVColorSeparator  MVRGB(72, 72, 74)
#define MVColorBadge      MVRGB(78, 78, 82)
