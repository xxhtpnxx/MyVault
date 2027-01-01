#import <UIKit/UIKit.h>
#import <notify.h>
#import <CoreText/CoreText.h>
#include <substrate.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "MVShared.h"
#import "MVSettingsController.h"
#import "MVStore.h"
#import "MVKeyFx.h"
#import <UIKit/UIGestureRecognizerSubclass.h>
#import "MVBubbleWindow.h"
#import "MVItemCell.h"
#import "MVCardCell.h"
#import "MVCompactCard.h"
#import "MVPanelController.h"
#import "MVKho.h"
#import "MVAutoSort.h"
#import "MVKhach.h"
#import "MVDuyet.h"
#import "MVKeyBar.h"
#import "MVDockBar.h"
#import "MVZaloShare.h"
#import "MVToast.h"
#import "MVPhotoEnhance.h"
#import "MVEditSession.h"
#import "MVEditorController.h"
#import "MVSnapshot.h"
#import "MVAppHost.h"
#import "MVCardContainer.h"
#import "MVLicense.h"
#import "MVBackup.h"
#import "MVCopyVault.h"
#import "MVScriptRunner.h"
#import <dlfcn.h>
#import <mach/mach_time.h>

@interface SpringBoard : UIApplication
@end

@interface UIKeyboardDockView : UIView
@end

static void MVReadKBState(void);

// ============================================================================
#pragma mark - SpringBoard side: history, bubble, panel, preferences
// ============================================================================

static int  gStateToken = 0;
static BOOL gAutoPaste = YES;
static BOOL gInAppPanel = YES;
static BOOL gDeviceLocked = NO;   // đang khoá máy: không bật bảng dự phòng
static BOOL gShowAcked = NO;
static BOOL gSearchHandoffPending = NO;   // bảng SpringBoard chờ app mở bảng tìm kiếm rồi tự đóng
static BOOL gClientShowingFlag = NO;   // an app is showing its own panel right now
static CFAbsoluteTime gClientShownAt = 0;
#define gClientShowing (gClientShowingFlag && CFAbsoluteTimeGetCurrent() - gClientShownAt < 600)

static NSDictionary *MVPanelSettings(void);
static CFAbsoluteTime gOpenTabAt; static NSInteger gOpenTab; static NSString *gOpenFolder;   // nút script: tab cần mở (gửi kèm sang app)

// Keep the frontmost app's snapshot fresh in the background, so the panel can open
// instantly inside the app (no round trip to SpringBoard first)
static void MVScheduleSnapshot(void) {
    static BOOL pending = NO;
    if (pending) return;
    pending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        pending = NO;
        if (!gInAppPanel || gClientShowing) return;
        NSString *bid = [MVStore frontmostBundleID];
        if (!bid || [bid isEqualToString:@"com.apple.springboard"]) return;
        [MVSnapshot exportForBundleID:bid settings:MVPanelSettings()];
    });
}

static id MVPref(NSString *key, id fallback) {
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)kMVPrefsDomain);
    return v ? CFBridgingRelease(v) : fallback;
}

// Renamed from MyVault: copy the old settings once
static void MVMigrateLegacyPrefs(void) {
    CFStringRef newDomain = (__bridge CFStringRef)kMVPrefsDomain;
    CFStringRef oldDomain = CFSTR("com.yourname.myvault");
    CFArrayRef have = CFPreferencesCopyKeyList(newDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    if (have) { BOOL any = CFArrayGetCount(have) > 0; CFRelease(have); if (any) return; }
    CFArrayRef keys = CFPreferencesCopyKeyList(oldDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    if (!keys) return;
    CFDictionaryRef old = CFPreferencesCopyMultiple(keys, oldDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    if (old) {
        CFPreferencesSetMultiple(old, NULL, newDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
        CFPreferencesSynchronize(newDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
        CFRelease(old);
    }
    CFRelease(keys);
}

static void MVHousekeeping(void);

static void MVLoadPrefs(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
    BOOL enabled       = [MVPref(@"enabled", @YES) boolValue];
    BOOL showBubble    = [MVPref(@"showBubble", @YES) boolValue];
    NSInteger maxItems = [MVPref(@"maxItems", @200) integerValue];
    NSInteger kbMode   = [MVPref(@"keyboardMode", @(MVKeyboardModeReplaceMic)) integerValue];
    BOOL longPress     = [MVPref(@"longPressDictation", @YES) boolValue];
    BOOL swipe         = [MVPref(@"swipeToOpen", @YES) boolValue];
    NSInteger sens     = [MVPref(@"swipeSensitivity", @(MVSwipeVeryFast)) integerValue];
    gAutoPaste         = [MVPref(@"autoPaste", @YES) boolValue];
    gInAppPanel        = [MVPref(@"inAppPanel", @YES) boolValue];
    NSInteger thumb    = [MVPref(@"thumbSize", @1) integerValue];
    static const CGFloat thumbHeights[] = { 44, 64, 110 };   // Nhỏ / Vừa / Lớn
    [MVItemCell setThumbnailHeight:thumbHeights[MIN(MAX(thumb, 0), 2)]];
    for (int fav = 0; fav < 2; fav++) {
        NSString *k = fav ? @"fav" : @"hist";
        [MVItemCell setPhotoCount:[MVPref([k stringByAppendingString:@"PhotoCount"], fav ? @3 : @4) integerValue]
                           height:[MVPref([k stringByAppendingString:@"PhotoH"], @64) doubleValue]
                            width:[MVPref([k stringByAppendingString:@"PhotoW"], @66) doubleValue] favorites:fav];
    }
    [MVItemCell setGridCellSize:[MVPref(@"gridCellSize", @26) doubleValue]];
    [MVItemCell setTitleStyle:[MVPref(@"titleStyleHist", @3) integerValue] favorites:NO];
    [MVItemCell setTitleStyle:[MVPref(@"titleStyleFav", @3) integerValue] favorites:YES];
    [MVItemCell setGridPosition:[MVPref(@"gridSide", @0) integerValue] favorites:NO];
    [MVItemCell setGridPosition:[MVPref(@"gridSideFav", MVPref(@"gridSide", @0)) integerValue] favorites:YES];
    [MVCardContainer setHeightRatio:[MVPref(@"panelHeight", @85) doubleValue] / 100.0];
    [MVItemCell setShowNumbers:[MVPref(@"showNumbers", @YES) boolValue]];
    [MVItemCell setFontSize:[MVPref(@"fontSize", @13) doubleValue]];
    [MVItemCell setTitleFontSize:[MVPref(@"titleFontSize", @12) doubleValue]];
    [MVItemCell setFontSize:[MVPref(@"fontSizeFav", MVPref(@"fontSize", @13)) doubleValue] favorites:YES];
    [MVItemCell setTitleFontSize:[MVPref(@"titleFontSizeFav", MVPref(@"titleFontSize", @12)) doubleValue] favorites:YES];
    [MVItemCell setTitleHeight:[MVPref(@"titleHeight", @22) doubleValue]];
    [MVItemCell setTitleOpacity:[MVPref(@"titleOpacity", @72) doubleValue]];
    [MVPanelController setHideFavoritesInHistory:[MVPref(@"hideFavoritesInHistory", @YES) boolValue]];
    [MVPanelController setHideMergedInHistory:[MVPref(@"hideMergedInHistory", @YES) boolValue]];
    [MVPanelController setAutoPair:[MVPref(@"autoPair", @YES) boolValue]];
    [MVKho setOwners:MVPref(@"khoOwners", @[])];
    [MVAutoSort setFolderKeywords:MVPref(@"folderKeywords", @{})];
    [MVStore setVaryPhotos:[MVPref(@"wmVary", @YES) boolValue]];
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) { [MVKhach setBook:MVPref(@"khachBook", @[])]; [MVDuyet setBook:MVPref(@"duyetBook", @[])]; [MVDuyet setBank:MVPref(@"duyetBank", @{})]; [MVDuyet setNotifOK:[MVPref(@"duyetNotifOK", @NO) boolValue]]; }
    [MVAutoSort setAutoEnabled:[MVPref(@"autoSort", @NO) boolValue] threshold:[MVPref(@"autoSortMin", @85) integerValue]];
    [MVToast setEnabled:[MVPref(@"toastOn", @YES) boolValue] copy:[MVPref(@"toastCopy", @YES) boolValue]
                  paste:[MVPref(@"toastPaste", @YES) boolValue] haptic:[MVPref(@"toastHaptic", @YES) boolValue]];
    [MVToast setBorderHex:MVParseHexColor(MVPref(@"toastBorderHex", @""))];
    [MVToast setWidth:[MVPref(@"toastW", @82) doubleValue] height:[MVPref(@"toastH", @24) doubleValue]
               border:[MVPref(@"toastBorder", @YES) boolValue] borderColor:[MVPref(@"toastBorderColor", @0) integerValue]
                 glow:[MVPref(@"toastGlow", @90) doubleValue] / 100.0];
    [MVPanelController setPairAllFolders:[MVPref(@"pairAllFolders", @YES) boolValue] picked:MVPref(@"pairFolders", @[])];
    [MVPanelController setSearchKeyboard:[MVPref(@"searchKeyboard", @0) integerValue]];
    [MVPanelController setSearchHandoff:^BOOL(NSInteger tab, NSString *folderID) {
        if (!gInAppPanel || [MVStore shared].isClient) return NO;
        NSString *bid = [MVStore frontmostBundleID];
        if (!bid || [bid isEqualToString:@"com.apple.springboard"]) return NO;
        NSMutableDictionary *s = [MVPanelSettings() mutableCopy];
        s[@"startSearchAt"] = @(CFAbsoluteTimeGetCurrent());
        s[@"startTab"] = @(tab);
        if (folderID) s[@"startFolder"] = folderID;
        if (![MVSnapshot exportForBundleID:bid settings:s]) return NO;
        gShowAcked = NO;
        gSearchHandoffPending = YES;
        notify_post([NSString stringWithFormat:@"%s/%@", kMVNotifyShowPrefix, bid].UTF8String);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ gSearchHandoffPending = NO; });
        return YES;
    }];
    [MVPanelController setSidebarRowHeight:[MVPref(@"sidebarRowHeight", @40) doubleValue]];
    [MVPanelController setSidebarTextAlignment:[MVPref(@"sidebarAlign", @0) integerValue]];
    gMVTheme = [MVPref(@"theme", @0) intValue];
    for (int k = 0; k < MV_COLOR_ROLES; k++) gMVCustomColor[k] = MVParseHexColor(MVPref(MVCustomColorKeys()[k], @""));
    gMVCompactUI = [MVPref(@"compactUI", @YES) boolValue];
    MVApplyCompactPrefs(^id(NSString *k) { return MVPref(k, nil); });
    [MVCompactCard setChipFont:[MVPref(@"ccChipFont", @11) doubleValue] actionHeight:[MVPref(@"ccActHeight", @34) doubleValue]
                      iconSize:[MVPref(@"ccIconSize", @24) doubleValue] thumbSize:[MVPref(@"ccThumbSize", @84) doubleValue]];
    [MVItemCell setMetaStyle:[MVPref(@"metaStyle", @2) integerValue]];
    [MVItemCell setContentLines:[MVPref(@"contentLines", @4) integerValue]];
    [MVCardCell setStyle:[MVPref(@"cardStyleHist", @1) integerValue] favorites:NO];
    [MVCardCell setStyle:[MVPref(@"cardStyleFav", @1) integerValue] favorites:YES];
    [MVCardCell setLines:[MVPref(@"cardLines", @4) integerValue]];
    [MVPanelController setSidebarWidth:[MVPref(@"sidebarWidth", @140) doubleValue]];
    [MVPanelController setLockPIN:MVPref(@"lockPIN", @"")];

    // Activation: valid key, or still inside the 3-day trial
    [MVLicense refreshWithKey:MVPref(@"licenseKey", @"")];
    BOOL usable = [MVLicense isUsable];

    MVStore *store = [MVStore shared];
    store.paused = !enabled || !usable;
    store.maxItems = MAX(10, maxItems);
    [MVBubbleWindow shared].bubbleEnabled = enabled && showBubble;
    store.bundlePasteMode = [MVPref(@"bundlePasteMode", @0) integerValue];
    store.refreshImages = [MVPref(@"refreshImages", @YES) boolValue];
    store.autoPhoneNotes = [MVPref(@"autoPhoneNotes", @YES) boolValue];
    store.ownPhones = [MVStore phoneNumbersInText:[NSString stringWithFormat:@"%@", MVPref(@"myPhone", @"0977003393")]];
    MVHousekeeping();

    // Trước đây "cỡ icon thanh nút (%)" dùng chung khoá kbIconSize với "cỡ icon nút trên bàn phím (pt)" → đè nhau.
    // Tách thành kbBarIconSize; giá trị > 40 là % của thanh nút: chuyển sang khoá mới, trả nút bàn phím về 26 pt.
    {
        id old = MVPref(@"kbIconSize", nil);
        if (old && [old intValue] > 40) {
            if (!MVPref(@"kbBarIconSize", nil)) [[MVStore shared] setSharedPref:@"kbBarIconSize" value:old];
            [[MVStore shared] setSharedPref:@"kbIconSize" value:@26];
        }
    }
    // Publish keyboard settings to every app
    if (!gStateToken) notify_register_check(kMVNotifyKBState, &gStateToken);
    notify_set_state(gStateToken, MVEncodeKBState(enabled, (MVKeyboardMode)kbMode, longPress, swipe, (MVSwipeSensitivity)sens,
                                                  enabled && usable && gInAppPanel)
                                  | MVEncodeKBLayout([MVPref(@"kbOffsetX", @0) intValue], [MVPref(@"kbOffsetY", @0) intValue],
                                                     [MVPref(@"kbIconSize", @26) intValue])
                                  | MVEncodeKBStyle([MVPref(@"kbIconStyle", @0) intValue])
                                  | ([MVPref(@"keyBar", @YES) boolValue] && enabled && usable ? MVKBBar : 0)
                                  | MVEncodeKeyBarColors([MVPref(@"keyBarBg", @0) intValue], [MVPref(@"keyBarBtn", @0) intValue],
                                                         [MVPref(@"keyBarBorder", @0) intValue], [MVPref(@"keyBarText", @0) intValue])
                                  | MVEncodeKeyBarSize([MVPref(@"keyBarSize", @0) intValue])
                                  | MVEncodeKeyBarWidth([MVPref(@"keyBarWidth", @0) intValue]));
    {   // màu riêng thanh nút -> 2 trạng thái notify (app sandbox không đọc được file cài đặt)
        static int t1, t2;
        if (!t1) notify_register_check(kMVNotifyKBColors1, &t1);
        if (!t2) notify_register_check(kMVNotifyKBColors2, &t2);
        NSArray *ks = MVKeyBarColorKeys();
        uint64_t c[4];
        for (int k = 0; k < 4; k++) c[k] = MVParseHexColor(MVPref(ks[k], @""));
        notify_set_state(t1, c[0] | (c[1] << 32));
        uint64_t style = (uint64_t)([MVPref(@"keyBarStyle", @0) intValue] & 3);
        notify_set_state(t2, c[2] | (style << 28) | (c[3] << 32));
        [MVKeyBar setStyle:(NSInteger)style];
        // tuỳ chỉnh phím 3D: ghi ra file cho app (sandbox) đọc
        NSMutableDictionary *k3 = [NSMutableDictionary dictionary];
        for (NSString *k in @[ @"kb3dFollow", @"kb3dBg", @"kb3dFaceTop", @"kb3dFaceBot", @"kb3dRingTop", @"kb3dRingBot", @"kb3dBase",
                               @"kb3dDepth", @"kb3dRing", @"kb3dPress", @"kb3dRound", @"kb3dConcave", @"kb3dShadow", @"kb3dGloss", @"kb3dFont", @"kb3dIcons", @"kb3dGlossWidth", @"kb3dGlossHeight", @"kb3dGlossAlpha", @"kbTextSize", @"kbBarIconSize", @"keyBarMount" ]) {
            id v = MVPref(k, nil);
            if (v) k3[k] = v;
        }
        [MVKeyBar set3DSettings:k3];
        {   // đăng cho mọi app (sandbox không đọc file được)
            static int a3, b3, c3, d3;
            if (!a3) { notify_register_check(kMVNotifyKB3DA, &a3); notify_register_check(kMVNotifyKB3DB, &b3); notify_register_check(kMVNotifyKB3DC, &c3); notify_register_check(kMVNotifyKB3DD, &d3); }
            NSArray *st = [MVKeyBar encode3D:k3];
            notify_set_state(a3, [st[0] unsignedLongLongValue]); notify_set_state(b3, [st[1] unsignedLongLongValue]);
            notify_set_state(c3, [st[2] unsignedLongLongValue]); notify_set_state(d3, [st[3] unsignedLongLongValue]);
        }
        [[NSFileManager defaultManager] createDirectoryAtPath:MVJBPath(@"/Library/CopyHTPN") withIntermediateDirectories:YES attributes:nil error:nil];
        [k3 writeToFile:MVJBPath(@"/Library/CopyHTPN/keybar3d.plist") atomically:YES];
        {   // công tắc thanh nút (số hàng, khung dài…) cho mọi app, kể cả app chưa từng mở bảng (chưa có settings.plist)
            static int tf;
            if (!tf) notify_register_check(kMVNotifyKBFlags, &tf);
            notify_set_state(tf, MVKBFlagsEncode(^id(NSString *k) { return MVPref(k, nil); }));
        }
        [MVKeyBar setCustomColors:(uint32_t)c[0] button:(uint32_t)c[1] border:(uint32_t)c[2] text:(uint32_t)c[3]];
    }
    {   // thứ tự + số nút trên thanh
        static int to;
        if (!to) notify_register_check(kMVNotifyKBOrder, &to);
        NSArray *ord = MVPref(@"keyBarOrder", MVKeyBarDefaultOrder());
        if (![ord isKindOfClass:NSArray.class] || !ord.count) ord = MVKeyBarDefaultOrder();
        static int to2;
        if (!to2) notify_register_check(kMVNotifyKBOrder2, &to2);
        notify_set_state(to2, MVEncodeKeyBarOrder(ord, 1));            // ô 13+ trước, ô 1–12 sau (app đọc khi ô đầu đổi)
        notify_set_state(to, MVEncodeKeyBarOrder(ord, 0));
        static int tland;
        if (!tland) notify_register_check(kMVNotifyLandscape, &tland);
        notify_set_state(tland, ([MVPref(@"keyBarHideLandscape", @NO) boolValue] ? 1 : 0) | ([MVPref(@"dockHideLandscape", @NO) boolValue] ? 2 : 0) | 4);
        [MVKeyBar setOrder:ord];
        [MVKeyBar setSnippets:MVPref(@"keyBarSnippets", MVKeyBarDefaultSnippets())];
        for (NSString *sk in @[ @"keyBarSnippets2", @"keyBarSnippets3", @"keyBarSnippets4", @"dockSnippets", @"dockSnippets2", @"dockSnippets3", @"dockSnippets4" ]) [MVKeyBar setSnippets:MVPref(sk, @"") forKey:sk];
    }
    {   // dải icon chân bàn phím: icon (2–10) + cỡ + bật/tắt
        static int td;
        if (!td) notify_register_check(kMVNotifyDockOrder, &td);
        NSArray *dk = MVPref(@"dockIcons", MVDockDefaultOrder());
        if (![dk isKindOfClass:NSArray.class] || dk.count < 1) dk = MVDockDefaultOrder();
        static int td2;
        if (!td2) notify_register_check(kMVNotifyDockOrder2, &td2);
        notify_set_state(td2, MVEncodeDock2(dk, [MVPref(@"dockFull", @NO) boolValue]));   // icon 11–14 + trải hết chân bàn phím
        notify_set_state(td, MVEncodeDock(dk, 1, [MVPref(@"dockBar", @YES) boolValue]));
        static int ts;
        if (!ts) notify_register_check(kMVNotifyDockStyle, &ts);
        // "Màu riêng · icon" (hex): có màu riêng mà đang để "Nhiều màu" thì dùng màu riêng; chọn 1 màu có sẵn thì màu đó thắng
        uint32_t dc = MVParseHexColor(MVPref(@"dockColor", @"")), dhex = dc & 0xFFFFFF;
        NSInteger dmode = [MVPref(@"dockColorMode", @0) integerValue];
        if (dc && dmode == 0) dmode = 8;
        notify_set_state(ts, MVEncodeDockStyle(dhex, dmode, [MVPref(@"dockIconSet", @0) integerValue],
                                               [MVPref(@"dockArrange", @0) integerValue], [MVPref(@"dockRowGap", @6) doubleValue], [MVPref(@"dockOffsetX", @0) doubleValue],
                                               [MVPref(@"dockRoundD", @0) doubleValue], [MVPref(@"dockRadius", @0) doubleValue],
                                               [MVPref(@"dockGroupStyle", @0) integerValue]));
        {   // FBMagic: bật / tắt theo từng app (FBMagic đọc lúc app khởi động)
            static int tf;
            if (!tf) notify_register_check(kMVNotifyFBMApps, &tf);
            uint64_t fv = 1ULL << 8;
            if (![MVPref(@"fbmAppFacebook", @YES) boolValue])  fv |= 1;
            if (![MVPref(@"fbmAppMessenger", @YES) boolValue]) fv |= 2;
            if (![MVPref(@"fbmAppZalo", @YES) boolValue])      fv |= 4;
            notify_set_state(tf, fv);
        }
        static int tl;
        if (!tl) notify_register_check(kMVNotifyDockLayout, &tl);
        notify_set_state(tl, MVEncodeDockLayout([MVPref(@"dockIconPt", @18) doubleValue], [MVPref(@"dockIconGap", @0) doubleValue], [MVPref(@"dockOffsetY", @0) doubleValue],
                                               [MVPref(@"dockFrame", @NO) boolValue], [MVPref(@"dockRows", @1) integerValue] == 2,
                                               [MVPref(@"dockBoxW", @0) doubleValue], [MVPref(@"dockBoxH", @0) doubleValue],
                                               [MVPref(@"dockWellDepth", @0) doubleValue], [MVPref(@"dockWellRadius", @12) doubleValue], [MVPref(@"dockWellMargin", @4) doubleValue]));
    }
    // màn hình chính (ô Tìm kiếm) cũng có thanh nút
    [MVKeyBar setEnabled:[MVPref(@"keyBar", @YES) boolValue] && enabled && usable];
    [MVKeyBar setButtonSize:[MVPref(@"keyBarSize", @0) intValue]];
    [MVKeyBar setButtonWidth:[MVPref(@"keyBarWidth", @0) intValue]];
    [MVKeyBar setColorsBar:[MVPref(@"keyBarBg", @0) intValue] button:[MVPref(@"keyBarBtn", @0) intValue]
                    border:[MVPref(@"keyBarBorder", @0) intValue] text:[MVPref(@"keyBarText", @0) intValue]];
    notify_post(kMVNotifyKBState);
}

// Display settings handed to the in-app panel (apps can't read our preferences)
static NSDictionary *MVPanelSettings(void) {
    static const CGFloat thumbHeights[] = { 44, 64, 110 };
    NSInteger thumb = MIN(MAX([MVPref(@"thumbSize", @1) integerValue], 0), 2);
    return @{
        // FBMagic (đọc trong Facebook)
        @"fbmEnabled":    MVPref(@"fbmEnabled", @YES),
        @"fbmGroupCount": MVPref(@"fbmGroupCount", @8),
        @"fbmAutoSave":   MVPref(@"fbmAutoSave", @YES),
        @"fbmShowStatus": MVPref(@"fbmShowStatus", @NO),
        @"fbmPasteDelay": MVPref(@"fbmPasteDelay", @3.5),
        @"fbmMaxPerHour": MVPref(@"fbmMaxPerHour", @6),
        @"fbmMaxPerDay":  MVPref(@"fbmMaxPerDay", @30),
        @"fbmRepostDays": MVPref(@"fbmRepostDays", @3),
        @"fbmAIEnabled":  MVPref(@"fbmAIEnabled", @NO),
        @"fbmAIKey":      MVPref(@"fbmAIKey", @""),
        @"hdAI":          MVPref(@"hdAI", @YES),           // Hợp đồng: bật / tắt AI
        @"fbmAIModel":    MVPref(@"fbmAIModel", @0),
        @"fbmAIProvider": MVPref(@"fbmAIProvider", @0),      // FBMagic tự viết: 0 Claude · 1 Gemini
        @"kbAIProvider":  MVPref(@"kbAIProvider", MVPref(@"fbmAIProvider", @0)),   // nút AI bàn phím / Sổ khách: chọn riêng
        @"fbmGeminiKey":  MVPref(@"fbmGeminiKey", @""),
        @"fbmGeminiModel": MVPref(@"fbmGeminiModel", @1),    // 0 Pro · 1 Flash
        @"fbmAIStyle":    MVPref(@"fbmAIStyle", @0),
        @"fbmAICmd":      MVPref(@"fbmAICmd", @""),
        @"kbAIChips":     MVPref(@"kbAIChips", @[]),         // nút lệnh nhanh bảng Chat AI
        @"kbAIChipsT":    MVPref(@"kbAIChipsT", @0),
        @"aiVoiceSamples":  MVPref(@"aiVoiceSamples", @[]),     // ✍️ bài mẫu giọng viết
        @"aiVoiceSamplesT": MVPref(@"aiVoiceSamplesT", @0),
        @"aiVoiceKB":     MVPref(@"aiVoiceKB", @YES),
        @"listLook":      MVPref(@"listLook", @1),            // kiểu danh sách tin: 0 cũ · 1 Ảnh to · 2 Thanh nút
        @"listBarText":   MVPref(@"listBarText", @NO),
        @"listLookT":     MVPref(@"listLookT", @0),
        @"imgRotCover":   MVPref(@"imgRotCover", @NO),        // 🖼 Ảnh khi đăng (để menu trong app hiện đúng trạng thái)
        @"imgShuffle":    MVPref(@"imgShuffle", @NO),
        @"imgCollage":    MVPref(@"imgCollage", @NO),
        @"imgCollageN":   MVPref(@"imgCollageN", @1),
        @"imgCollagePhone": MVPref(@"imgCollagePhone", @YES),
        @"imgCollageL1":  MVPref(@"imgCollageL1", @"{tieude}"),
        @"imgAllCaption": MVPref(@"imgAllCaption", @YES),
        @"imgCollageL2":  MVPref(@"imgCollageL2", @"{gia} · {tang} · {dt} · {sdt}"),
        @"aiVoiceFB":     MVPref(@"aiVoiceFB", @NO),          // lệnh riêng cho FBMagic (có thì thay giọng văn)
        @"fbmAIHashtags": MVPref(@"fbmAIHashtags", @NO),
        @"fontSize":     MVPref(@"fontSize", @13),
        @"titleFontSize": MVPref(@"titleFontSize", @12),
        @"fontSizeFav":  MVPref(@"fontSizeFav", MVPref(@"fontSize", @13)),
        @"titleFontSizeFav": MVPref(@"titleFontSizeFav", MVPref(@"titleFontSize", @12)),
        @"titleHeight":  MVPref(@"titleHeight", @22),
        @"titleOpacity": MVPref(@"titleOpacity", @72),
        @"thumbHeight":  @(thumbHeights[thumb]),
        @"gridCellSize": MVPref(@"gridCellSize", @26),
        @"titleStyleHist": MVPref(@"titleStyleHist", @3),
        @"titleStyleFav": MVPref(@"titleStyleFav", @3),
        @"gridSide":     MVPref(@"gridSide", @0),
        @"gridSideFav":  MVPref(@"gridSideFav", MVPref(@"gridSide", @0)),
        @"autoSortMin":  MVPref(@"autoSortMin", @85),
        @"fbHideApproval": MVPref(@"fbHideApproval", @YES),
        @"histPhotoCount": MVPref(@"histPhotoCount", @4),
        @"histPhotoH":   MVPref(@"histPhotoH", @64),
        @"histPhotoW":   MVPref(@"histPhotoW", @66),
        @"favPhotoCount": MVPref(@"favPhotoCount", @3),
        @"favPhotoH":    MVPref(@"favPhotoH", @64),
        @"favPhotoW":    MVPref(@"favPhotoW", @66),
        @"showNumbers":  MVPref(@"showNumbers", @YES),
        @"sidebarWidth": MVPref(@"sidebarWidth", @140),
        @"sidebarRowHeight": MVPref(@"sidebarRowHeight", @40),
        @"sidebarAlign": MVPref(@"sidebarAlign", @0),
        @"theme":        MVPref(@"theme", @0),
        @"metaStyle":    MVPref(@"metaStyle", @2),
        @"contentLines": MVPref(@"contentLines", @4),
        @"colorCard":    MVPref(@"colorCard", @""),
        @"colorSidebar": MVPref(@"colorSidebar", @""),
        @"colorField":   MVPref(@"colorField", @""),
        @"colorItem":    MVPref(@"colorItem", @""),
        @"hideFavoritesInHistory": MVPref(@"hideFavoritesInHistory", @YES),
        @"hideMergedInHistory": MVPref(@"hideMergedInHistory", @YES),
        @"autoPair": MVPref(@"autoPair", @YES),
        @"khoOwners": MVPref(@"khoOwners", @[]),
        @"folderKeywords": MVPref(@"folderKeywords", @{}),
        @"pairAllFolders": MVPref(@"pairAllFolders", @YES),
        @"pairFolders": MVPref(@"pairFolders", @[]),
        @"autoPaste":    @(gAutoPaste),
        @"heightRatio":  @([MVPref(@"panelHeight", @85) doubleValue] / 100.0),
        @"lockPIN":      MVPref(@"lockPIN", @""),
        // "⚙︎ Cài đặt" inside the panel
        @"prefSpec":     [MVSettingsController bundleSpec],
        @"allPrefs":     [MVSettingsController currentPrefs],
        @"openTabAt":    @(gOpenTabAt),
        @"openTab":      @(gOpenTab),
        @"openFolder":   gOpenFolder ?: @"",
    };
}

// 📊 Thống kê: dung lượng thư mục dữ liệu CopyHTPN (chạy nền)
static void MVStorageStats(MVActionDone done) {
    NSMutableDictionary<NSString *, NSArray *> *itemImgs = [NSMutableDictionary dictionary];   // folderID ("" = Lịch sử) -> tên ảnh
    for (MVItem *i in [MVStore shared].items) {
        NSArray *names = i.imageNames ?: (i.imageName ? @[ i.imageName ] : @[]);
        if (!names.count) continue;
        NSString *k = i.folderID ?: @"";
        itemImgs[k] = [(itemImgs[k] ?: @[]) arrayByAddingObjectsFromArray:names];
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSString *root = @"/var/mobile/Library/CopyHTPN";
        NSFileManager *fm = [NSFileManager defaultManager];
        NSMutableDictionary *dirs = [NSMutableDictionary dictionary];
        NSMutableDictionary *imgSize = [NSMutableDictionary dictionary];
        unsigned long long total = 0;
        NSDirectoryEnumerator *en = [fm enumeratorAtURL:[NSURL fileURLWithPath:root] includingPropertiesForKeys:@[ NSURLFileSizeKey, NSURLIsRegularFileKey ] options:0 errorHandler:nil];
        for (NSURL *u in en) @autoreleasepool {
            NSNumber *isFile = nil, *sz = nil;
            [u getResourceValue:&isFile forKey:NSURLIsRegularFileKey error:nil];
            if (!isFile.boolValue) continue;
            [u getResourceValue:&sz forKey:NSURLFileSizeKey error:nil];
            NSRange r = [u.path rangeOfString:@"/Library/CopyHTPN/"];
            NSString *rel = r.location == NSNotFound ? u.lastPathComponent : [u.path substringFromIndex:NSMaxRange(r)];
            NSArray *comps = rel.pathComponents;
            NSString *top = comps.count > 1 ? comps[0] : @"data";
            dirs[top] = @([dirs[top] unsignedLongLongValue] + sz.unsignedLongLongValue);
            if ([top isEqualToString:@"images"]) imgSize[u.lastPathComponent] = sz;
            total += sz.unsignedLongLongValue;
        }
        NSMutableDictionary *folders = [NSMutableDictionary dictionary];
        for (NSString *k in itemImgs) {
            unsigned long long b = 0;
            for (NSString *n in itemImgs[k]) b += [imgSize[n] unsignedLongLongValue];
            folders[k] = @(b);
        }
        NSDictionary *fs = [fm attributesOfFileSystemForPath:@"/var" error:nil];
        if (done) done(@{ @"total": @(total), @"dirs": dirs, @"folders": folders,
                          @"free": fs[NSFileSystemFreeSize] ?: @0, @"disk": fs[NSFileSystemSize] ?: @0 });
    });
}


// ---- Thanh nút gắn TRONG bàn phím hệ thống (như SquidExtender): bàn phím cao thêm đúng bằng thanh,
//      phím dời xuống, thanh nằm ở phần trên cùng của chính bàn phím -> đi liền một khối, app không thấy thanh phụ
// Chiều cao bàn phím: hook mọi hàm tính cỡ, chỉ lời gọi ngoài cùng cộng thêm chiều cao thanh (không cộng 2 lần)
static int gKBSizeDepth;
static CGFloat gKBBaseH;   // chiều cao gốc gần nhất (để biết bàn phím đã thật sự cao thêm chưa)
#define MV_SIZE_HOOK(name) \
static CGSize (*orig_##name)(id, SEL, long long); \
static CGSize mv_##name(id self, SEL _cmd, long long o) { \
    gKBSizeDepth++; CGSize s = orig_##name(self, _cmd, o); gKBSizeDepth--; \
    if (gKBSizeDepth == 0 && s.height > 100) { gKBBaseH = s.height; if ([MVKeyBar insideActive]) s.height += [MVKeyBar barHeight]; } \
    return s; }
MV_SIZE_HOOK(kbSize1)
MV_SIZE_HOOK(kbSize2)
MV_SIZE_HOOK(kbSize3)
MV_SIZE_HOOK(kbSize4)
MV_SIZE_HOOK(kbSize5)
CGFloat MVKBBaseHeight(void) { return gKBBaseH; }
static void MVSwipeAttach(UIView *impl);
static void (*orig_kbImplLayout)(id, SEL);
static void mv_kbImplLayout(id self, SEL _cmd) {
    orig_kbImplLayout(self, _cmd);
    [MVKeyBar placeInsideKeyboard:(UIView *)self];
    MVSwipeAttach((UIView *)self);
}
// Giữ bàn số: iOS tự quay về bàn chữ sau khi gõ 1 số / dấu. Chặn lần tự quay đó; chỉ về bàn chữ khi bấm nút ABC.
static CFAbsoluteTime gKPTouchT;
static BOOL gKPTouchChar;              // lần chạm vừa rồi là phím ký tự (số, dấu, cách)
static BOOL MVKPIsNumbers(NSString *n) {
    n = n.lowercaseString;
    return [n containsString:@"number"] || [n containsString:@"symbol"] || [n containsString:@"punctuation"] || [n containsString:@"alternate"];
}
static BOOL MVKPIsLetters(NSString *n) {
    n = n.lowercaseString;
    return !MVKPIsNumbers(n) && ([n containsString:@"letter"] || [n containsString:@"capital"] || [n containsString:@"small"]);
}
static void (*orig_kpTouchesBegan)(id, SEL, NSSet *, UIEvent *);
static void mv_kpTouchesBegan(UIView *self, SEL _cmd, NSSet *touches, UIEvent *e) {
    gKPTouchT = CFAbsoluteTimeGetCurrent();
    gKPTouchChar = NO;
    @try {
        UITouch *t = touches.anyObject;
        CGPoint p = [t locationInView:self];
        id key = nil;
        if ([self respondsToSelector:@selector(keyHitTest:)]) key = ((id (*)(id, SEL, CGPoint))objc_msgSend)(self, @selector(keyHitTest:), p);
        NSString *name = [key respondsToSelector:@selector(name)] ? [[key valueForKey:@"name"] description] : nil;
        NSString *rep = [key respondsToSelector:@selector(representedString)] ? [key valueForKey:@"representedString"] : nil;
        if (key) {
            NSString *ln = name.lowercaseString ?: @"";
            BOOL modifier = [ln containsString:@"more"] || [ln containsString:@"shift"] || [ln containsString:@"international"]
                         || [ln containsString:@"dictation"] || [ln containsString:@"delete"] || [ln containsString:@"return"]
                         || [ln containsString:@"keyplane"] || [ln containsString:@"emoji"] || [ln containsString:@"dismiss"];
            gKPTouchChar = !modifier && [rep isKindOfClass:NSString.class] && rep.length > 0;
        } else {
            // không đọc được phím: coi là phím ký tự trừ góc dưới bên trái (nút ABC)
            CGSize s = self.bounds.size;
            gKPTouchChar = !(p.x < s.width * 0.26 && p.y > s.height * 0.75);
        }
    } @catch (__unused id x) { gKPTouchChar = NO; }
    orig_kpTouchesBegan(self, _cmd, touches, e);
}
static void (*orig_kpSetName)(id, SEL, NSString *);
static void mv_kpSetName(id self, SEL _cmd, NSString *name) {
    if (gKPTouchChar && CFAbsoluteTimeGetCurrent() - gKPTouchT < 1.2 && [self respondsToSelector:@selector(keyplaneName)]) {
        NSString *cur = [self valueForKey:@"keyplaneName"];
        if ([cur isKindOfClass:NSString.class] && MVKPIsNumbers(cur) && MVKPIsLetters(name) && [MVKeyBar prefBool:@"kbKeepNumbers" def:YES]) return;
    }
    orig_kpSetName(self, _cmd, name);
}

// tên phím dưới ngón tay ("Delete-Key", "More-Key"…), nil nếu không đọc được
static NSString *MVKBKeyNameAt(UITouch *t) {
    UIView *star = nil;
    for (UIView *v = t.view; v; v = v.superview) if ([NSStringFromClass(v.class) containsString:@"KeyboardLayoutStar"]) { star = v; break; }
    if (!star || ![star respondsToSelector:@selector(keyHitTest:)]) return nil;
    @try {
        id key = ((id (*)(id, SEL, CGPoint))objc_msgSend)(star, @selector(keyHitTest:), [t locationInView:star]);
        id n = [key respondsToSelector:@selector(name)] ? [key valueForKey:@"name"] : nil;
        return [n isKindOfClass:NSString.class] ? n : nil;
    } @catch (__unused id x) { return nil; }
}
static BOOL MVKBIsDeleteTouch(UITouch *t) { return [MVKBKeyNameAt(t).lowercaseString containsString:@"delete"]; }

// Giữ ⌫ rồi kéo: chọn dần đoạn chữ phía trước con trỏ (trái: từng chữ, kéo nhanh: từng từ, lên: thêm dòng). Không kéo = xoá như thường.
@interface MVDelSelect : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic, copy) NSString *before;     // chữ trong ô lúc chạm ⌫ (để trả lại ký tự iOS vừa xoá)
@property (nonatomic) NSInteger caret;            // vị trí con trỏ lúc chạm
@property (nonatomic) NSInteger lastLen;
@property (nonatomic, strong) UISelectionFeedbackGenerator *fb;
+ (instancetype)shared;
@end
@implementation MVDelSelect
+ (instancetype)shared { static MVDelSelect *s; static dispatch_once_t o; dispatch_once(&o, ^{ s = [MVDelSelect new]; }); return s; }
- (id<UITextInput>)_input {
    UIResponder *r = [MVKeyBar currentResponder];
    return [r conformsToProtocol:@protocol(UITextInput)] ? (id<UITextInput>)r : nil;
}
- (NSString *)_all:(id<UITextInput>)ti {
    UITextRange *a = [ti textRangeFromPosition:ti.beginningOfDocument toPosition:ti.endOfDocument];
    return a ? ([ti textInRange:a] ?: @"") : @"";
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)t {
    if (![MVKeyBar prefBool:@"kbDelSelect" def:YES] || !MVKBIsDeleteTouch(t)) return NO;
    id<UITextInput> ti = [self _input];
    UITextRange *sel = ti.selectedTextRange;
    if (!ti || !sel || !sel.isEmpty) return NO;                    // đang chọn sẵn: để ⌫ xoá đoạn đó
    self.before = [self _all:ti];
    self.caret = [ti offsetFromPosition:ti.beginningOfDocument toPosition:sel.start];
    return YES;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)o { return NO; }
- (void)pan:(UIPanGestureRecognizer *)g {
    id<UITextInput> ti = [self _input];
    if (!ti) return;
    if (g.state == UIGestureRecognizerStateBegan) {
        // iOS xoá 1 ký tự ngay lúc chạm ⌫ (có thể thêm vài ký tự nếu giữ lâu): trả lại đúng phần đó
        NSString *now = [self _all:ti], *b = self.before ?: @"";
        NSInteger lost = (NSInteger)b.length - (NSInteger)now.length;
        if (lost > 0 && lost <= self.caret && self.caret <= (NSInteger)b.length
            && [now hasPrefix:[b substringToIndex:(NSUInteger)(self.caret - lost)]] && [now hasSuffix:[b substringFromIndex:(NSUInteger)self.caret]]) {
            NSString *back = [b substringWithRange:NSMakeRange((NSUInteger)(self.caret - lost), (NSUInteger)lost)];
            UITextPosition *p = [ti positionFromPosition:ti.beginningOfDocument offset:self.caret - lost];
            if (p) [ti replaceRange:[ti textRangeFromPosition:p toPosition:p] withText:back];
        }
        self.lastLen = 0;
        self.fb = [UISelectionFeedbackGenerator new];
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    }
    if (g.state != UIGestureRecognizerStateBegan && g.state != UIGestureRecognizerStateChanged) return;
    UITextPosition *anchor = [ti positionFromPosition:ti.beginningOfDocument offset:self.caret];
    if (!anchor) return;
    CGPoint t = [g translationInView:g.view];
    NSInteger chars = (NSInteger)MAX(0, floor(-t.x / 8.0));
    UITextPosition *start = chars ? ([ti positionFromPosition:anchor offset:-chars] ?: ti.beginningOfDocument) : anchor;
    NSInteger lines = (NSInteger)MAX(0, floor(-t.y / 26.0));
    if (lines) start = [ti positionFromPosition:start inDirection:UITextLayoutDirectionUp offset:lines] ?: ti.beginningOfDocument;
    if (fabs([g velocityInView:g.view].x) > 520 && [start isKindOfClass:UITextPosition.class] && chars) {   // kéo nhanh: bắt theo từ
        UITextPosition *w = [ti.tokenizer positionFromPosition:start toBoundary:UITextGranularityWord inDirection:UITextStorageDirectionBackward];
        if (w && [ti comparePosition:w toPosition:anchor] != NSOrderedDescending) start = w;
    }
    // không cắt đôi ký tự ghép (emoji, dấu tổ hợp)
    NSString *all = self.before ?: @"";
    NSInteger so = [ti offsetFromPosition:ti.beginningOfDocument toPosition:start];
    if (so > 0 && so < (NSInteger)all.length) {
        NSRange cr = [all rangeOfComposedCharacterSequenceAtIndex:(NSUInteger)so];
        if ((NSInteger)cr.location != so) start = [ti positionFromPosition:ti.beginningOfDocument offset:(NSInteger)cr.location] ?: start;
    }
    if ([ti comparePosition:start toPosition:anchor] == NSOrderedDescending) start = anchor;
    NSInteger len = [ti offsetFromPosition:start toPosition:anchor];
    if (len == self.lastLen && g.state != UIGestureRecognizerStateBegan) return;
    self.lastLen = len;
    ti.selectedTextRange = [ti textRangeFromPosition:start toPosition:anchor];
    [self.fb selectionChanged]; [self.fb prepare];
}
@end

// Vuốt trên bàn phím để di con trỏ (trái/phải theo ký tự, lên/xuống theo dòng). Chạm gõ bình thường không ảnh hưởng.
@interface MVSwipeCursor : NSObject <UIGestureRecognizerDelegate>
@property (nonatomic) CGPoint last;
@property (nonatomic) CGFloat accX, accY;
@property (nonatomic, strong) UISelectionFeedbackGenerator *fb;
+ (instancetype)shared;
@end
@implementation MVSwipeCursor
+ (instancetype)shared { static MVSwipeCursor *s; static dispatch_once_t o; dispatch_once(&o, ^{ s = [MVSwipeCursor new]; }); return s; }
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)t {
    UIView *bar = [MVKeyBar barView];
    if (bar && [t.view isDescendantOfView:bar]) return NO;                    // thanh nút CopyHTPN
    if (MVKBIsDeleteTouch(t)) return NO;                                      // ⌫: kéo để chọn chữ (MVDelSelect)
    for (UIView *v = t.view; v; v = v.superview) {
        NSString *n = NSStringFromClass(v.class);
        if ([n hasPrefix:@"MV"]) return NO;                                     // nút / bảng của tweak
        if ([n containsString:@"KeyboardLayout"] || [n containsString:@"UIKBKeyView"] || [n containsString:@"KBKeyplane"]) return YES;
        if ([n isEqualToString:@"UIKeyboardImpl"] || [n containsString:@"InputSetHost"]) break;
    }
    // chạm trên phần phím (không phải thanh nút / icon chân bàn phím)
    return ![NSStringFromClass(t.view.class) containsString:@"Dock"];
}
- (BOOL)gestureRecognizerShouldBegin:(UIPanGestureRecognizer *)g {
    return [MVKeyBar prefBool:@"kbSwipeCursor" def:YES];   // pan tự bắt đầu sau ~10pt: chạm gõ không tới
}
// bàn phím có cử chỉ riêng (nhấn giữ phím cách, gõ lướt…): cho chạy cùng, không để chúng giành mất
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)o { return YES; }
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)o { return NO; }
- (id<UITextInput>)_input {
    UIResponder *r = [MVKeyBar currentResponder];
    return [r conformsToProtocol:@protocol(UITextInput)] ? (id<UITextInput>)r : nil;
}
- (void)pan:(UIPanGestureRecognizer *)g {
    CGPoint t = [g translationInView:g.view];
    if (g.state == UIGestureRecognizerStateBegan) {
        static int logged; if (logged++ < 3) [MVStore log:@"vuốt con trỏ: bắt đầu, ô=%@", NSStringFromClass([[MVKeyBar currentResponder] class])];
        self.last = CGPointZero; self.accX = self.accY = 0;
        self.fb = [UISelectionFeedbackGenerator new]; [self.fb prepare];
        id<UITextInput> ti = [self _input];
        UITextRange *sel = ti.selectedTextRange;
        if (sel && !sel.isEmpty) ti.selectedTextRange = [ti textRangeFromPosition:(t.x < 0 || t.y < 0 ? sel.start : sel.end) toPosition:(t.x < 0 || t.y < 0 ? sel.start : sel.end)];
    }
    if (g.state != UIGestureRecognizerStateBegan && g.state != UIGestureRecognizerStateChanged) return;
    self.accX += t.x - self.last.x; self.accY += t.y - self.last.y; self.last = t;
    const CGFloat stepX = 9, stepY = 24;
    NSInteger nx = (NSInteger)(self.accX / stepX), ny = (NSInteger)(self.accY / stepY);
    if (!nx && !ny) return;
    // đang vuốt ngang thì bỏ rung lên xuống nhỏ (và ngược lại)
    if (labs(nx) && fabs(self.accY) < stepY * 1.2) ny = 0;
    if (labs(ny) && fabs(self.accX) < stepX * 2.5) nx = 0;
    self.accX -= nx * stepX; self.accY -= ny * stepY;
    id<UITextInput> ti = [self _input];
    UITextRange *sel = ti.selectedTextRange;
    if (!ti || !sel) return;
    UITextPosition *p = sel.end, *q = nil;
    if (nx) {
        q = [ti positionFromPosition:p offset:nx];
        if (!q) q = nx < 0 ? ti.beginningOfDocument : ti.endOfDocument;
        // không đứng giữa ký tự ghép (emoji, dấu tiếng Việt tổ hợp)
        NSInteger off = [ti offsetFromPosition:ti.beginningOfDocument toPosition:q];
        UITextRange *all = [ti textRangeFromPosition:ti.beginningOfDocument toPosition:ti.endOfDocument];
        NSString *txt = all ? [ti textInRange:all] : nil;
        if (txt.length && off > 0 && off < (NSInteger)txt.length) {
            NSRange cr = [txt rangeOfComposedCharacterSequenceAtIndex:(NSUInteger)off];
            if ((NSInteger)cr.location != off) q = [ti positionFromPosition:ti.beginningOfDocument offset:(NSInteger)(nx > 0 ? NSMaxRange(cr) : cr.location)] ?: q;
        }
        p = q;
    }
    if (ny) {
        q = [ti positionFromPosition:p inDirection:(ny < 0 ? UITextLayoutDirectionUp : UITextLayoutDirectionDown) offset:labs(ny)];
        if (!q) q = ny < 0 ? ti.beginningOfDocument : ti.endOfDocument;
        p = q;
    }
    if ([ti comparePosition:p toPosition:sel.end] == NSOrderedSame && sel.isEmpty) return;
    ti.selectedTextRange = [ti textRangeFromPosition:p toPosition:p];
    [self.fb selectionChanged]; [self.fb prepare];
}
@end
// Hiệu ứng bấm phím: nhận dạng cử chỉ chỉ để "nghe" lần chạm (không giành, không huỷ chạm của bàn phím)
@interface MVFxTouchGR : UIGestureRecognizer <UIGestureRecognizerDelegate>
@end
@implementation MVFxTouchGR
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)e {
    NSInteger fx = [MVKeyBar prefInt:@"kbFx" def:0];
    if (fx > 0) for (UITouch *t in touches) {
        @try {
            UIView *star = nil;
            for (UIView *v = t.view; v; v = v.superview) if ([NSStringFromClass(v.class) containsString:@"KeyboardLayout"]) { star = v; break; }
            if (!star) {   // chạm không đi qua view phím: tìm phần phím trong bàn phím, chỉ nhận chạm nằm trên đó
                NSMutableArray *q = [NSMutableArray arrayWithObject:self.view];
                while (q.count && !star) {
                    UIView *v = q.firstObject; [q removeObjectAtIndex:0];
                    if ([NSStringFromClass(v.class) containsString:@"KeyboardLayoutStar"]) star = v; else [q addObjectsFromArray:v.subviews];
                }
                UIView *bar = [MVKeyBar barView];
                if (!star || ![star pointInside:[t locationInView:star] withEvent:nil] || (bar && [t.view isDescendantOfView:bar])) continue;
            }
            CGPoint p = [t locationInView:star];
            id key = [star respondsToSelector:@selector(keyHitTest:)] ? ((id (*)(id, SEL, CGPoint))objc_msgSend)(star, @selector(keyHitTest:), p) : nil;
            CGPoint at = p;
            if ([key respondsToSelector:@selector(frame)]) {
                CGRect kf = ((CGRect (*)(id, SEL))objc_msgSend)(key, @selector(frame));
                if (kf.size.width > 4 && CGRectContainsPoint(CGRectInset(kf, -8, -8), p)) at = CGPointMake(CGRectGetMidX(kf), CGRectGetMidY(kf));
            }
            NSString *name = [key respondsToSelector:@selector(name)] ? [[key valueForKey:@"name"] description] : @"";
            NSString *rep = [key respondsToSelector:@selector(representedString)] ? [key valueForKey:@"representedString"] : nil;
            BOOL ret = [name.lowercaseString containsString:@"return"];
            NSString *txt = [rep isKindOfClass:NSString.class] && rep.length && ![rep isEqualToString:@" "] ? rep : nil;
            if (!txt && [name.lowercaseString containsString:@"space"]) txt = @"␣";
            static int logged;
            if (logged++ < 2) [MVStore log:@"hiệu ứng phím: kiểu %ld, phím %@", (long)fx, name];
            MVKeyFxPlay(self.view, [star convertPoint:at toView:self.view], txt, ret, fx);
        } @catch (__unused id x) {}
    }
    self.state = UIGestureRecognizerStateFailed;               // không bao giờ "nhận" cử chỉ
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)o { return YES; }
- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)o { return NO; }
- (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer *)o { return NO; }
@end

static const char kMVCurSwipeKey = 0;
static void MVSwipeAttach(UIView *impl) {
    if (!impl || objc_getAssociatedObject(impl, &kMVCurSwipeKey)) return;
    UIPanGestureRecognizer *pg = [[UIPanGestureRecognizer alloc] initWithTarget:[MVSwipeCursor shared] action:@selector(pan:)];
    pg.delegate = [MVSwipeCursor shared];
    pg.maximumNumberOfTouches = 1;
    pg.cancelsTouchesInView = YES;       // đã vuốt thì phím dưới tay không gõ ra chữ
    pg.delaysTouchesBegan = NO; pg.delaysTouchesEnded = NO;
    [impl addGestureRecognizer:pg];
    objc_setAssociatedObject(impl, &kMVCurSwipeKey, pg, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    MVFxTouchGR *fxg = [[MVFxTouchGR alloc] initWithTarget:nil action:nil];
    fxg.delegate = fxg;
    fxg.cancelsTouchesInView = NO; fxg.delaysTouchesBegan = NO; fxg.delaysTouchesEnded = NO;
    [impl addGestureRecognizer:fxg];
    UIPanGestureRecognizer *dg = [[UIPanGestureRecognizer alloc] initWithTarget:[MVDelSelect shared] action:@selector(pan:)];
    dg.delegate = [MVDelSelect shared];
    dg.maximumNumberOfTouches = 1;
    dg.cancelsTouchesInView = YES;       // đã kéo: phím ⌫ ngừng xoá
    dg.delaysTouchesBegan = NO; dg.delaysTouchesEnded = NO;
    [impl addGestureRecognizer:dg];
    [MVStore log:@"vuốt con trỏ: gắn vào %@", NSStringFromClass(impl.class)];
}

static void MVKBInstallInsideHooks(void) {
    Class star = NSClassFromString(@"UIKeyboardLayoutStar");
    if (star) {
        if (class_getInstanceMethod(star, @selector(setKeyplaneName:)))
            MSHookMessageEx(star, @selector(setKeyplaneName:), (IMP)mv_kpSetName, (IMP *)&orig_kpSetName);
        if (class_getInstanceMethod(star, @selector(touchesBegan:withEvent:)))
            MSHookMessageEx(star, @selector(touchesBegan:withEvent:), (IMP)mv_kpTouchesBegan, (IMP *)&orig_kpTouchesBegan);
    }
    Class impl = NSClassFromString(@"UIKeyboardImpl");
    if (!impl) return;
    Class meta = object_getClass(impl), kmeta = object_getClass(NSClassFromString(@"UIKeyboard"));
    SEL sz = @selector(sizeForInterfaceOrientation:), ds = @selector(defaultSizeForInterfaceOrientation:), ks = @selector(keyboardSizeForInterfaceOrientation:);
    if (class_getInstanceMethod(meta, sz)) MSHookMessageEx(meta, sz, (IMP)mv_kbSize1, (IMP *)&orig_kbSize1);
    if (class_getInstanceMethod(meta, ds)) MSHookMessageEx(meta, ds, (IMP)mv_kbSize2, (IMP *)&orig_kbSize2);
    if (class_getInstanceMethod(meta, ks)) MSHookMessageEx(meta, ks, (IMP)mv_kbSize3, (IMP *)&orig_kbSize3);
    if (kmeta && class_getInstanceMethod(kmeta, sz)) MSHookMessageEx(kmeta, sz, (IMP)mv_kbSize4, (IMP *)&orig_kbSize4);
    if (kmeta && class_getInstanceMethod(kmeta, ds)) MSHookMessageEx(kmeta, ds, (IMP)mv_kbSize5, (IMP *)&orig_kbSize5);
    SEL ls = @selector(layoutSubviews);
    if (class_getInstanceMethod(impl, ls)) MSHookMessageEx(impl, ls, (IMP)mv_kbImplLayout, (IMP *)&orig_kbImplLayout);
}

// Plain system notice (no text field)
static void MVShowLockedNotice(void) {
    typedef SInt32 (*NoticeFn)(CFTimeInterval, CFOptionFlags, CFURLRef, CFURLRef, CFURLRef, CFStringRef, CFStringRef, CFStringRef);
    NoticeFn notice = (NoticeFn)dlsym(RTLD_DEFAULT, "CFUserNotificationDisplayNotice");
    if (!notice) return;
    notice(0, 0, NULL, NULL, NULL, CFSTR("CopyHTPN đã hết hạn"),
           (__bridge CFStringRef)[NSString stringWithFormat:@"Vào Cài đặt → CopyHTPN → Kích hoạt, gửi mã máy %@ để nhận key mới.",
                                  [MVLicense deviceCode] ?: @""],
           CFSTR("OK"));
}

// Locked? tell the user instead of opening
static BOOL MVCheckUsable(void) {
    if ([MVLicense isUsable]) return YES;
    [MVStore shared].paused = YES;
    MVShowLockedNotice();
    return NO;
}

// Open the panel: inside the frontmost app when possible, otherwise in SpringBoard
static void MVOpenPanelFromKeyboard(void) {
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"])
        [[MVStore shared] pollNow];                // SpringBoard: tin vừa chép trước khi mở bảng không bị sót
    if (!MVCheckUsable()) return;
    NSString *bid = [MVStore frontmostBundleID];
    if (gInAppPanel && bid && ![bid isEqualToString:@"com.apple.springboard"]
        && [MVSnapshot exportForBundleID:bid settings:MVPanelSettings()]) {
        gShowAcked = NO;
        notify_post([NSString stringWithFormat:@"%s/%@", kMVNotifyShowPrefix, bid].UTF8String);
        // App didn't answer (not injected, or snapshot unreadable): use the SpringBoard panel
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (!gShowAcked && !gDeviceLocked) [[MVBubbleWindow shared] showPanelPasting:gAutoPaste];
        });
        return;
    }
    [[MVBubbleWindow shared] showPanelPasting:gAutoPaste];
}

static void MVSetPref(NSString *key, id value) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value, (__bridge CFStringRef)kMVPrefsDomain);
}

// Settings asked for a backup / restore: do the file work off the main thread
static void MVRunBackup(void) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *err = nil;
        NSString *path = [MVBackup createBackupError:&err];
        MVSetPref(@"backupPath", path ?: @"");
        MVSetPref(@"backupError", err ?: @"");
        CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
        notify_post(kMVNotifyBackupDone);
    });
}

// ---- iCloud Drive backup (auto once a day, or "Sao lưu lên iCloud ngay") ----
static NSString *MVICloudDir(void) {
    return @"/var/mobile/Library/Mobile Documents/com~apple~CloudDocs/CopyHTPN";
}

// ---- Sao lưu tự động: chọn phần nào (bkP_*), lưu chỗ nào (bkToICloud / bkToPhone), giữ mấy bản (bkKeep) ----
static NSString *MVPhoneBackupDir(void) { return [[MVStore dataDirectory] stringByAppendingPathComponent:@"Backups/TuDong"]; }

static void MVPruneAuto(NSString *dir, NSInteger keep) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *old = [[[fm contentsOfDirectoryAtPath:dir error:nil]
                     filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"self BEGINSWITH 'CopyHTPN-tudong-' AND self ENDSWITH '.copyhtpn'"]]
                    sortedArrayUsingSelector:@selector(compare:)];
    for (NSUInteger i = 0; (NSInteger)(old.count - i) > keep; i++)
        [fm removeItemAtPath:[dir stringByAppendingPathComponent:old[i]] error:nil];
}

static void MVRunICloudBackup(BOOL manual) {
    static BOOL busy = NO;
    if (busy) return;
    busy = YES;
    NSMutableSet *parts = [NSMutableSet set];
    NSDictionary *defOn = @{ @"tin": @YES, @"anh": @YES, @"khach": @YES, @"script": @YES, @"hopdong": @YES, @"caidat": @YES };
    for (NSString *p in [MVBackup allParts])
        if ([MVPref([@"bkP_" stringByAppendingString:p], defOn[p]) boolValue]) [parts addObject:p];
    BOOL toCloud = [MVPref(@"bkToICloud", @YES) boolValue], toPhone = [MVPref(@"bkToPhone", @NO) boolValue];
    NSInteger keep = MAX(1, [MVPref(@"bkKeep", @3) integerValue]);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        NSMutableArray *done = [NSMutableArray array], *fails = [NSMutableArray array];
        if (!parts.count) [fails addObject:@"chưa chọn phần nào để sao lưu"];
        else if (!toCloud && !toPhone) [fails addObject:@"chưa chọn nơi lưu (iCloud / trên máy)"];
        else {
            NSDateFormatter *nf = [NSDateFormatter new]; nf.dateFormat = @"yyyy-MM-dd_HH-mm";
            NSString *name = [NSString stringWithFormat:@"CopyHTPN-tudong-%@.copyhtpn", [nf stringFromDate:[NSDate date]]];
            NSString *tmp = [[MVStore dataDirectory] stringByAppendingPathComponent:[@"Backups/" stringByAppendingString:name]];
            NSString *err = nil;
            if (![MVBackup writeBackupParts:parts toPath:tmp error:&err]) [fails addObject:err ?: @"không tạo được bản sao lưu"];
            else {
                unsigned long long size = [[fm attributesOfItemAtPath:tmp error:nil] fileSize];
                if (toCloud) {
                    NSString *root = [MVICloudDir() stringByDeletingLastPathComponent];
                    if (![fm fileExistsAtPath:root]) [fails addObject:@"iCloud Drive chưa bật (Cài đặt → Apple ID → iCloud → iCloud Drive)"];
                    else {
                        [fm createDirectoryAtPath:MVICloudDir() withIntermediateDirectories:YES attributes:nil error:nil];
                        NSString *dest = [MVICloudDir() stringByAppendingPathComponent:name];
                        NSError *e = nil;
                        if ([fm copyItemAtPath:tmp toPath:dest error:&e]) { MVPruneAuto(MVICloudDir(), keep); [done addObject:@"iCloud"]; }
                        else [fails addObject:[@"iCloud: " stringByAppendingString:e.localizedDescription ?: @"không ghi được"]];
                    }
                }
                if (toPhone) {
                    [fm createDirectoryAtPath:MVPhoneBackupDir() withIntermediateDirectories:YES attributes:nil error:nil];
                    NSString *dest = [MVPhoneBackupDir() stringByAppendingPathComponent:name];
                    NSError *e = nil;
                    if ([fm copyItemAtPath:tmp toPath:dest error:&e]) { MVPruneAuto(MVPhoneBackupDir(), keep); [done addObject:@"trên máy"]; }
                    else [fails addObject:[@"Trên máy: " stringByAppendingString:e.localizedDescription ?: @"không ghi được"]];
                }
                [fm removeItemAtPath:tmp error:nil];
                if (done.count) [done addObject:[NSByteCountFormatter stringFromByteCount:(long long)size countStyle:NSByteCountFormatterCountStyleFile]];
            }
        }
        NSDateFormatter *df = [NSDateFormatter new]; df.dateFormat = @"HH:mm dd/MM";
        NSString *status = done.count
            ? [NSString stringWithFormat:@"✅ %@ · %@%@", [df stringFromDate:[NSDate date]], [done componentsJoinedByString:@" · "],
               fails.count ? [@" · ⚠️ " stringByAppendingString:[fails componentsJoinedByString:@"; "]] : @""]
            : [@"❌ " stringByAppendingString:[fails componentsJoinedByString:@"; "]];
        BOOL ok = done.count > 0;
        dispatch_async(dispatch_get_main_queue(), ^{
            busy = NO;
            if (ok) MVSetPref(@"icloudLast", [NSDate date]);
            else MVSetPref(@"bkLastTry", [NSDate date]);
            MVSetPref(@"icloudStatus", status);
            CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
            if (manual) notify_post(kMVNotifyICloudDone);
        });
    });
}

// Runs at launch, on every settings change and hourly
static void MVHousekeeping(void) {
    MVStore *store = [MVStore shared];
    // Tự dọn Lịch sử
    NSInteger days = [MVPref(@"autoCleanDays", @0) integerValue];
    if (days > 0) [store purgeHistoryOlderThanDays:days];
    [store warmAllPasteCopies];
    [store purgeTrashOlderThanDays:7];   // Thùng rác keeps things 7 days
    NSInteger favDays = [MVPref(@"favCleanDays", @0) integerValue];
    if (favDays > 0 && !store.isClient) [store purgeFavoritesUnusedForDays:favDays];
    // iCloud: once a day
    // Sao lưu tự động: bkFreq 0 tắt · 1 mỗi ngày · 2 mỗi tuần (bản cũ: icloudAuto = mỗi ngày); bkNight = chỉ chạy 0–6h
    NSInteger freq = [MVPref(@"bkFreq", [MVPref(@"icloudAuto", @NO) boolValue] ? @1 : @0) integerValue];
    if (freq > 0) {
        NSDate *last = MVPref(@"icloudLast", nil), *tried = MVPref(@"bkLastTry", nil);
        double gap = freq == 2 ? 7 * 24 * 3600 - 3600 : 23 * 3600;
        BOOL due = ![last isKindOfClass:NSDate.class] || -[last timeIntervalSinceNow] > gap;
        BOOL backoff = [tried isKindOfClass:NSDate.class] && -[tried timeIntervalSinceNow] < 3 * 3600;   // lỗi thì 3 tiếng sau thử lại
        NSInteger hour = [[NSCalendar currentCalendar] component:NSCalendarUnitHour fromDate:[NSDate date]];
        BOOL timeOK = ![MVPref(@"bkNight", @NO) boolValue] || hour < 6;
        if (due && !backoff && timeOK) MVRunICloudBackup(NO);
    }
}

static void MVRunRestore(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
    NSString *file = MVPref(@"restorePath", @"");
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *err = nil;
        NSString *result = file.length ? [MVBackup restoreFromFile:file error:&err] : nil;
        if (!file.length) err = @"Không tìm thấy file đã chọn.";
        MVSetPref(@"restoreResult", result ?: [@"❌ " stringByAppendingString:err ?: @"Lỗi không rõ."]);
        MVSetPref(@"restorePath", @"");
        CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
        dispatch_async(dispatch_get_main_queue(), ^{
            MVLoadPrefs();                // apply restored display settings
            notify_post(kMVNotifyRestoreDone);
        });
    });
}

// ---- Giả 1 cú chạm thật (cấp hệ thống) tại toạ độ màn hình: chạm được cả bảng chia sẻ của iOS (tiến trình khác) ----
typedef struct __IOHIDEvent *MVHIDEventRef;
typedef struct __IOHIDEventSystemClient *MVHIDClientRef;
static void MVDispatchTouch(CGPoint p, BOOL down) {
    static void *iokit;
    static MVHIDClientRef client;
    static MVHIDClientRef (*createClient)(CFAllocatorRef);
    static void (*dispatch)(MVHIDClientRef, MVHIDEventRef);
    static MVHIDEventRef (*hand)(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, double, double, double, double, double, Boolean, Boolean, uint32_t);
    static MVHIDEventRef (*finger)(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t, double, double, double, double, double, Boolean, Boolean, uint32_t);
    static void (*append)(MVHIDEventRef, MVHIDEventRef, uint32_t);
    static void (*setSender)(MVHIDEventRef, uint64_t);
    static void (*setInt)(MVHIDEventRef, uint32_t, int);
    if (!iokit) {
        iokit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW);
        createClient = dlsym(iokit, "IOHIDEventSystemClientCreate");
        dispatch = dlsym(iokit, "IOHIDEventSystemClientDispatchEvent");
        hand = dlsym(iokit, "IOHIDEventCreateDigitizerEvent");
        finger = dlsym(iokit, "IOHIDEventCreateDigitizerFingerEvent");
        append = dlsym(iokit, "IOHIDEventAppendEvent");
        setSender = dlsym(iokit, "IOHIDEventSetSenderID");
        setInt = dlsym(iokit, "IOHIDEventSetIntegerValue");
    }
    if (!createClient || !dispatch || !hand || !finger || !append) { [MVStore log:@"tap: thiếu hàm IOHID"]; return; }
    if (!client) client = createClient(kCFAllocatorDefault);
    CGSize sz = UIScreen.mainScreen.bounds.size;
    double x = p.x / sz.width, y = p.y / sz.height;          // toạ độ chuẩn hoá 0–1
    uint64_t t = mach_absolute_time();
    uint32_t mask = 0x1 | 0x2;                               // range + touch đổi trạng thái
    MVHIDEventRef parent = hand(kCFAllocatorDefault, t, 3 /* tay */, 0, 0, mask, 0, x, y, 0, 0, 0, down, down, 0);
    MVHIDEventRef f = finger(kCFAllocatorDefault, t, 1, 2, mask, x, y, 0, down ? 1.0 : 0, 0, down, down, 0);
    if (setInt) setInt(parent, (11 << 16) | 25, 1);          // kIOHIDEventFieldDigitizerIsDisplayIntegrated
    append(parent, f, 0);
    if (setSender) setSender(parent, 0xDEFACEDBEEFFECE5ULL);
    dispatch(client, parent);
    CFRelease(f); CFRelease(parent);
}

// Dò icon Zalo (nền xanh #0068FF) trong bảng chia sẻ: chụp màn hình, chấm điểm từng ô app theo tỉ lệ điểm ảnh xanh Zalo
static BOOL MVFindZaloIcon(CGPoint *out) {
    UIImage *(*shot)(void) = (UIImage *(*)(void))dlsym(RTLD_DEFAULT, "_UICreateScreenUIImage");
    if (!shot) return NO;
    UIImage *img = shot();
    CGImageRef cg = img.CGImage;
    if (!cg) return NO;
    size_t W = CGImageGetWidth(cg), H = CGImageGetHeight(cg);
    CGSize scr = UIScreen.mainScreen.bounds.size;
    CGFloat sc = (CGFloat)W / scr.width;
    uint8_t *px = calloc(W * H, 4);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px, W, H, 8, W * 4, cs, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) { free(px); return NO; }
    CGContextDrawImage(ctx, CGRectMake(0, 0, W, H), cg);
    CGContextRelease(ctx);
    double best = 0; CGPoint bp = CGPointZero;
    for (int slot = 0; slot < 4; slot++) {
        CGFloat cx = scr.width * (140.0 + 270.0 * slot) / 1188.0;
        for (CGFloat cy = scr.height * 0.40; cy < scr.height * 0.92; cy += 4) {
            int hit = 0, tot = 0;
            for (CGFloat dy = -27; dy <= 27; dy += 3) for (CGFloat dx = -27; dx <= 27; dx += 3) {   // cả ô icon (~59pt): huy hiệu Zalo nhỏ trên ảnh đại diện chỉ chiếm ~10%
                long x = lround((cx + dx) * sc), y = lround((cy + dy) * sc);
                if (x < 0 || y < 0 || x >= (long)W || y >= (long)H) continue;
                uint8_t *p = px + (y * W + x) * 4;
                tot++;
                if (p[0] < 60 && p[1] > 70 && p[1] < 135 && p[2] > 200) hit++;   // xanh Zalo; Telegram / Filza / Messenger xanh nhạt hơn
            }
            double f = tot ? (double)hit / tot : 0;
            if (f > best) { best = f; bp = CGPointMake(cx, cy); }
        }
    }
    free(px);
    [MVStore log:@"tap: dò icon Zalo: %.0f%% xanh tại (%.0f, %.0f)", best * 100, bp.x, bp.y];
    if (best < 0.25) return NO;
    *out = bp;
    return YES;
}

static void MVTapScreenAt(CGPoint p) {
    [MVStore log:@"tap: chạm tại (%.0f, %.0f)", p.x, p.y];
    MVDispatchTouch(p, YES);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.06 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ MVDispatchTouch(p, NO); });
}

#if __has_include(<roothide.h>)
// Bản roothide: theo dõi SpringBoard bị đơ (luồng chính không trả lời > 1,5 giây) → ghi nhật ký để tìm chỗ treo
static void MVStartHangWatch(void) {
    static dispatch_source_t t;
    if (t) return;
    static volatile CFAbsoluteTime pingAt = 0, worst = 0;
    t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_timer(t, DISPATCH_TIME_NOW, 1 * NSEC_PER_SEC, 200 * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(t, ^{
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        if (pingAt > 0) {   // lần hỏi trước chưa được trả lời
            if (now - pingAt > worst) worst = now - pingAt;
            return;
        }
        pingAt = now;
        dispatch_async(dispatch_get_main_queue(), ^{
            CFAbsoluteTime lag = CFAbsoluteTimeGetCurrent() - pingAt;
            pingAt = 0;
            if (lag > 1.5) [MVStore log:@"[roothide] SpringBoard ĐƠ %.1f giây (luồng chính không trả lời)", lag];
            worst = 0;
        });
    });
    dispatch_resume(t);
    [MVStore log:@"[roothide] bật theo dõi đơ máy"];
}
#endif

static void MVSpringBoardNotified(CFNotificationCenterRef c, void *o, CFStringRef name, const void *obj, CFDictionaryRef info) {
    NSString *n = (__bridge NSString *)name;
#if __has_include(<roothide.h>)
    CFAbsoluteTime heardAt = CFAbsoluteTimeGetCurrent();
#endif
    dispatch_async(dispatch_get_main_queue(), ^{
#if __has_include(<roothide.h>)
        if (CFAbsoluteTimeGetCurrent() - heardAt > 1) [MVStore log:@"[roothide] nhận %@ trễ %.1f giây", n, CFAbsoluteTimeGetCurrent() - heardAt];
#endif
        if ([n isEqualToString:@kMVNotifyPrefs]) {
            MVLoadPrefs();
        } else if ([n isEqualToString:@kMVNotifyClear]) {
            [[MVStore shared] clearUnpinned];
        } else if ([n isEqualToString:@kMVNotifyEditAck]) {
            [MVEditSession appAcknowledged];
        } else if ([n isEqualToString:@kMVNotifyEditSaved]) {
            [MVEditSession appFinished:YES];
        } else if ([n isEqualToString:@kMVNotifyEditCancel]) {
            [MVEditSession appFinished:NO];
        } else if ([n isEqualToString:@kMVNotifyOpenKB]) {
            if ([MVStore shared].paused) return;
            MVOpenPanelFromKeyboard();
        } else if ([n isEqualToString:@kMVNotifyBackup]) {
            MVRunBackup();
        } else if ([n isEqualToString:@kMVNotifyRestore]) {
            MVRunRestore();
        } else if ([n isEqualToString:@kMVNotifyCopyVaultList]) {
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                NSString *err = nil;
                NSArray *cats = [MVCopyVault categoriesError:&err];
                MVSetPref(@"copyVaultCategories", cats ?: @[]);
                MVSetPref(@"copyVaultListError", cats ? @"" : (err ?: @"Lỗi không rõ."));
                CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
                notify_post(kMVNotifyCopyVaultListDone);
            });
        } else if ([n isEqualToString:@kMVNotifyHDApp]) {               // app Hợp Đồng vừa mở: chép tin + cài đặt sang cho nó
            if ([MVSnapshot exportForBundleID:kMVHopDongAppID settings:MVPanelSettings()])
                notify_post([NSString stringWithFormat:@"%s/%@", kMVNotifyRefreshedPrefix, kMVHopDongAppID].UTF8String);
        } else if ([n isEqualToString:@kMVNotifyDuyetApp]) {            // app Phê duyệt vừa mở: chép cài đặt (gồm duyetBook)
            if ([MVSnapshot exportForBundleID:kMVDuyetAppID settings:MVPanelSettings()])
                notify_post([NSString stringWithFormat:@"%s/%@", kMVNotifyRefreshedPrefix, kMVDuyetAppID].UTF8String);
        } else if ([n isEqualToString:@kMVNotifyKhachApp]) {            // app Sổ khách vừa mở: chép tin + cài đặt (gồm khachBook)
            if ([MVSnapshot exportForBundleID:kMVKhachAppID settings:MVPanelSettings()])
                notify_post([NSString stringWithFormat:@"%s/%@", kMVNotifyRefreshedPrefix, kMVKhachAppID].UTF8String);
        } else if ([n isEqualToString:@kMVNotifyCopyVault]) {
            static BOOL running = NO;
            if (running) return;
            running = YES;
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                NSString *err = nil;
                CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
                id only = MVPref(@"copyVaultOnly", nil);   // chosen groups ("Nhập theo thư mục"), one-shot
                MVSetPref(@"copyVaultOnly", nil);
                NSSet *filter = [only isKindOfClass:NSArray.class] ? [NSSet setWithArray:only] : nil;
                // theo thư mục (Cài đặt › CopyHTPN): chép vào Lịch sử như trong bảng ⚙︎; không chọn = nhập toàn bộ kiểu cũ
                NSString *result = filter ? [MVCopyVault importKeys:filter uids:nil folder:nil merge:YES skip:YES error:&err]
                                          : [MVCopyVault importOnly:nil error:&err];
                MVSetPref(@"copyVaultResult", result ? [@"✅ " stringByAppendingString:result] : [@"❌ " stringByAppendingString:err ?: @"Lỗi không rõ."]);
                CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
                dispatch_async(dispatch_get_main_queue(), ^{ running = NO; notify_post(kMVNotifyCopyVaultDone); });
            });
        } else if ([n isEqualToString:@kMVNotifyScriptImport]) {
            CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
            NSString *path = MVPref(@"scriptImportPath", @"");
            NSString *text = MVPref(@"scriptImportText", @""), *tname = MVPref(@"scriptImportName", @"");
            NSString *err = nil;
            // từ app Cài đặt: nội dung gửi kèm (SpringBoard không mở được file trong hộp riêng của Cài đặt)
            NSString *name = [text isKindOfClass:NSString.class] && text.length
                ? [MVScriptRunner importScriptText:text name:(tname.length ? tname : path.lastPathComponent) error:&err]
                : (path.length ? [MVScriptRunner importScriptAtPath:path name:nil error:&err] : nil);
            MVSetPref(@"scriptImportText", @"");
            MVSetPref(@"scriptImportName", @"");
            MVSetPref(@"scriptImportResult", name ? (err ? [NSString stringWithFormat:@"⚠️ Đã lưu %@ nhưng: %@", name, err]
                                                         : [NSString stringWithFormat:@"✅ Đã thêm %@", name])
                                                  : [@"❌ " stringByAppendingString:err ?: @"Không đọc được file."]);
            MVSetPref(@"scriptImportPath", @"");
            CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
            [MVScriptRunner publishList];
            notify_post(kMVNotifyScriptImportDone);
        } else if ([n isEqualToString:@kMVNotifyScriptAssign]) {          // Cài đặt › Script đã thêm › Dùng cho nút CC / NC
            CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
            NSString *v = MVPref(@"scriptAssign", @"");
            if (v.length > 3) {
                BOOL cc = [v hasPrefix:@"cc:"];
                NSString *name = [v substringFromIndex:3];
                [MVScriptRunner setButtonScript:name cc:cc];
                MVSetPref(@"scriptImportResult", [NSString stringWithFormat:@"🔘 Nút %@ dùng %@", cc ? @"CC" : @"NC", name]);
            }
            MVSetPref(@"scriptAssign", @"");
            CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
            notify_post(kMVNotifyScriptImportDone);
        } else if ([n isEqualToString:@kMVNotifyKhachOpenFB]) {           // mở link bằng Facebook chính
            CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
            NSString *u = MVPref(@"khachOpenFBURL", @"");
            if (u.length) { MVSetPref(@"khachOpenFBURL", @""); MVKhachOpenInMainFB(u); }
        } else if ([n isEqualToString:@kMVNotifyKhachSave]) {             // 📒 nút Lưu khách
            [MVKhach saveRecentFromHistory];
        } else if ([n isEqualToString:@kMVNotifyScriptRead]) {            // Cài đặt cần đọc script (hộp riêng không vào được thư mục SB)
            CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
            NSString *name = MVPref(@"scriptReadName", @"");
            NSString *dir = [MVScriptRunner scriptsDirectory];
            NSString *t = name.length ? [NSString stringWithContentsOfFile:[dir stringByAppendingPathComponent:name] encoding:NSUTF8StringEncoding error:nil] : nil;
            NSString *bak = name.length ? [NSString stringWithContentsOfFile:[[dir stringByAppendingPathComponent:name] stringByAppendingString:@".bak"] encoding:NSUTF8StringEncoding error:nil] : nil;
            MVSetPref(@"scriptReadText", t ?: @"");
            MVSetPref(@"scriptReadBak", bak ?: @"");
            CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
            notify_post(kMVNotifyScriptReadDone);
        } else if ([n isEqualToString:@kMVNotifyScriptSave]) {            // Cài đặt › sửa khu vực / sửa bằng Claude / lấy lại bản trước
            CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
            NSString *name = MVPref(@"scriptSaveName", @""), *text = MVPref(@"scriptSaveText", @"");
            NSString *err = nil, *saved = nil;
            if (name.length && [text isKindOfClass:NSString.class] && text.length) saved = [MVScriptRunner importScriptText:text name:name error:&err];
            MVSetPref(@"scriptSaveText", @"");
            MVSetPref(@"scriptSaveResult", saved ? @"ok" : (err ?: @"Không lưu được"));
            CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
            [MVScriptRunner publishList];
            notify_post(kMVNotifyScriptSaveDone);
        } else if ([n isEqualToString:@kMVNotifyScriptDelete]) {          // Cài đặt › Script đã thêm › Xoá
            CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
            NSString *name = MVPref(@"scriptDeleteName", @"");
            BOOL ok = [MVScriptRunner deleteScript:name];
            MVSetPref(@"scriptDeleteName", @"");
            MVSetPref(@"scriptImportResult", ok ? [@"🗑 Đã xoá " stringByAppendingString:name] : [@"❌ Không xoá được " stringByAppendingString:name]);
            CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
            notify_post(kMVNotifyScriptImportDone);
        } else if ([n isEqualToString:@kMVNotifyDebugExport]) {
            [MVSnapshot collectAllAppLogs];
            NSString *path = [[MVStore dataDirectory] stringByAppendingPathComponent:@"debug.log"];
            NSString *t = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] ?: @"(trống)";
            if (t.length > 60000) t = [t substringFromIndex:t.length - 60000];
            NSMutableString *info = [NSMutableString stringWithFormat:@"Thư mục trong SpringBoard: %lu\n", (unsigned long)[MVStore shared].folders.count];
            for (MVFolder *f in [MVStore shared].folders) [info appendFormat:@"  %@%@\n", f.parentID ? @"  └ " : @"", f.name];
            MVSetPref(@"debugLogText", [NSString stringWithFormat:@"%@\n%@", info, t]);
            CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
            notify_post(kMVNotifyDebugExportDone);
        } else if ([n isEqualToString:@kMVNotifyTapZalo]) {
            static int tz; uint64_t v = 0;
            if (!tz) notify_register_check(kMVNotifyTapZalo, &tz);
            notify_get_state(tz, &v);
            CGPoint p = CGPointMake((double)(v >> 32) / 10.0, (double)(v & 0xFFFFFFFF) / 10.0);
            CGPoint found;
            if (MVFindZaloIcon(&found)) p = found;          // thấy icon Zalo: chạm đúng nó, dù hàng gợi ý có hiện hay không
            if (p.x > 0 && p.y > 0) MVTapScreenAt(p);
        } else if ([n isEqualToString:@kMVNotifyTapAt]) {
            static int tt; uint64_t v = 0;
            if (!tt) notify_register_check(kMVNotifyTapAt, &tt);
            notify_get_state(tt, &v);
            CGPoint p = CGPointMake((double)(v >> 32) / 10.0, (double)(v & 0xFFFFFFFF) / 10.0);
            if (p.x > 0 && p.y > 0) MVTapScreenAt(p);
        } else if ([n isEqualToString:@kMVNotifyDebugClear]) {
            [MVSnapshot collectAllAppLogs];   // gom luôn nhật ký đang chờ của các app (xoá file của app) rồi xoá hết
            [[NSFileManager defaultManager] removeItemAtPath:[[MVStore dataDirectory] stringByAppendingPathComponent:@"debug.log"] error:nil];
            MVSetPref(@"debugLogText", @"");
            CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
            [MVStore log:@"Đã xoá nhật ký lỗi"];
        } else if ([n isEqualToString:@kMVNotifyICloud]) {
            MVRunICloudBackup(YES);
        } else if ([n isEqualToString:@kMVNotifyShowAck]) {
            gShowAcked = YES;
            if (gSearchHandoffPending) { gSearchHandoffPending = NO; [[MVBubbleWindow shared] closePanelQuietly]; }
            gClientShowingFlag = YES; gClientShownAt = CFAbsoluteTimeGetCurrent();
        } else if ([n isEqualToString:@kMVNotifyClosed]) {
            gClientShowingFlag = NO;
            MVScheduleSnapshot();   // ready for the next open
        } else if ([n isEqualToString:@kMVNotifyOpenInApp]) {
            // The app is already showing its panel from the last snapshot: bring it up to date
            gClientShowingFlag = YES; gClientShownAt = CFAbsoluteTimeGetCurrent();
            NSString *bid = [MVStore frontmostBundleID];
            if (bid && [MVSnapshot exportForBundleID:bid settings:MVPanelSettings()])
                notify_post([NSString stringWithFormat:@"%s/%@", kMVNotifyRefreshedPrefix, bid].UTF8String);
        } else if ([n isEqualToString:@kMVNotifyCmd]) {
            [MVSnapshot processCommands];
        } else if ([n isEqualToString:@kMVNotifyOpenDuyetSB]) {   // icon màn hình chính: mở bảng + Phê duyệt bài
            [MVPanelController requestOpenDuyet];
            [[MVBubbleWindow shared] showPanelPasting:NO];
        } else if ([n isEqualToString:@kMVNotifyOpenKhachSB]) {   // icon màn hình chính: mở bảng + Sổ khách
            [MVPanelController requestOpenKhach];
            [[MVBubbleWindow shared] showPanelPasting:NO];
        }
    });
}

%group SB

// ======================================================================
// Icon màn hình chính "Sổ khách": WebClip mở copyhtpn://khach
// ======================================================================

// Xử lý scheme copyhtpn:// ngay trong SpringBoard (mở bảng SB rồi nhảy vào Sổ khách)
static BOOL MVSBHandleScheme(NSURL *url) {
    if (![url.scheme.lowercaseString isEqualToString:@"copyhtpn"]) return NO;
    NSString *host = (url.host ?: [url.resourceSpecifier stringByReplacingOccurrencesOfString:@"//" withString:@""]).lowercaseString;
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([host hasPrefix:@"duyet"] || [host hasPrefix:@"pheduyet"]) {
            [MVPanelController requestOpenDuyet];
            [[MVBubbleWindow shared] showPanelPasting:NO];
        } else if ([host hasPrefix:@"khach"] || [host hasPrefix:@"sokhach"]) {
            [MVPanelController requestOpenKhach];
            [[MVBubbleWindow shared] showPanelPasting:NO];
        } else {
            NSInteger tab = [host isEqualToString:@"kho"] ? 2 : ([host hasPrefix:@"yt"] || [host hasPrefix:@"fav"] || [host hasPrefix:@"yeu"]) ? 1 : 0;
            [MVPanelController requestOpenTab:tab folderName:nil];
            [[MVBubbleWindow shared] showPanelPasting:NO];
        }
    });
    return YES;
}

// Vẽ icon (nền màu bo góc + hình SF), kích thước 180
static UIImage *MVWebClipIcon(NSString *sf, UIColor *top, UIColor *bottom) {
    CGFloat d = 180;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(d, d)];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef c = ctx.CGContext;
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGGradientRef g = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)@[ (id)top.CGColor, (id)bottom.CGColor ], NULL);
        CGContextDrawLinearGradient(c, g, CGPointZero, CGPointMake(0, d), 0);
        CGGradientRelease(g); CGColorSpaceRelease(cs);
        UIImage *img = [UIImage systemImageNamed:sf withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:100 weight:UIImageSymbolWeightSemibold]];
        if (img) {
            img = [img imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
            CGFloat gw = d * 0.56, gh = gw * img.size.height / MAX(img.size.width, 1);
            [img drawInRect:CGRectMake((d - gw) / 2, (d - gh) / 2, gw, gh)];
        }
    }];
}
static void MVEnsureWebClip(NSString *ident, NSString *title, NSString *url, UIImage *(^icon)(void)) {
    NSString *dir = [NSString stringWithFormat:@"/var/mobile/Library/WebClips/%@.webclip", ident];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *plist = [dir stringByAppendingPathComponent:@"Info.plist"];
    NSString *png = [dir stringByAppendingPathComponent:@"icon.png"];
    BOOL had = [fm fileExistsAtPath:plist];
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    [@{ @"Title": title, @"URL": url, @"IconIsScreenShotBased": @NO, @"IconIsPrecomposed": @YES, @"RemovalDisallowed": @NO, @"FullScreen": @NO }
        writeToFile:plist atomically:YES];
    if (![fm fileExistsAtPath:png]) [UIImagePNGRepresentation(icon()) writeToFile:png atomically:YES];
    if (!had) [MVStore log:@"%@", [NSString stringWithFormat:@"Đã tạo icon màn hình chính %@ (respring để hiện)", title]];
}
static void MVRemoveWebClip(NSString *ident) {
    NSString *dir = [NSString stringWithFormat:@"/var/mobile/Library/WebClips/%@.webclip", ident];
    if ([[NSFileManager defaultManager] fileExistsAtPath:dir]) {
        [[NSFileManager defaultManager] removeItemAtPath:dir error:nil];
        [MVStore log:@"Đã gỡ icon màn hình chính (respring để mất)"];
    }
}
static void MVEnsureDuyetWebClip(void) {   // đã thay bằng app "Phê duyệt" thật (duyetapp): gỡ web clip bản beta418
    if (NO)
        MVEnsureWebClip(@"com.htpn.copyhtpn.duyet", @"Phê duyệt", @"copyhtpn://duyet", ^UIImage *{
            return MVWebClipIcon(@"checkmark.seal.fill", [UIColor colorWithRed:0.25 green:0.85 blue:0.45 alpha:1], [UIColor colorWithRed:0.05 green:0.6 blue:0.35 alpha:1]);
        });
    else MVRemoveWebClip(@"com.htpn.copyhtpn.duyet");
}

// Vẽ icon (nền xanh bo góc + hình 2 người), kích thước 180
static UIImage *MVKhachIconImage(void) {
    CGFloat d = 180;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(d, d)];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        UIBezierPath *bg = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, d, d) cornerRadius:d * 0.22];
        [[UIColor colorWithRed:0.36 green:0.79 blue:0.65 alpha:1] setFill];
        [bg fill];
        UIImage *g = [UIImage systemImageNamed:@"person.2.fill"];
        if (g) {
            g = [g imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
            CGFloat gw = d * 0.56, gh = gw * g.size.height / MAX(g.size.width, 1);
            [g drawInRect:CGRectMake((d - gw) / 2, (d - gh) / 2, gw, gh)];
        }
    }];
}

static void MVEnsureKhachWebClip(void) {
    NSString *dir = @"/var/mobile/Library/WebClips/com.htpn.copyhtpn.khach.webclip";
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *plist = [dir stringByAppendingPathComponent:@"Info.plist"];
    NSString *icon  = [dir stringByAppendingPathComponent:@"icon.png"];
    BOOL had = [fm fileExistsAtPath:plist];
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSDictionary *info = @{ @"Title": @"Sổ khách",
                            @"URL": @"copyhtpn://khach",
                            @"IconIsScreenShotBased": @NO,
                            @"IconIsPrecomposed": @YES,
                            @"RemovalDisallowed": @NO,
                            @"FullScreen": @NO };
    [info writeToFile:plist atomically:YES];
    if (![fm fileExistsAtPath:icon]) {
        NSData *png = UIImagePNGRepresentation(MVKhachIconImage());
        if (png) [png writeToFile:icon atomically:YES];
    }
    if (!had) [MVStore log:@"Đã tạo icon màn hình chính Sổ khách (respring để hiện)"];
}

%hook SpringBoard
- (void)applicationDidFinishLaunching:(id)application {
    %orig;
    MVMigrateLegacyPrefs();
    [MVStore shared].captureAllowed = ^BOOL { return [MVLicense isUsable]; };
    // commands from the in-app panel are applied before looking at a new clipboard
    [MVStore shared].beforeCapture = ^{ [MVSnapshot processCommands]; };
    [[NSNotificationCenter defaultCenter] addObserverForName:MVStoreDidChangeNotification object:nil queue:nil
                                                  usingBlock:^(NSNotification *n) { MVScheduleSnapshot(); }];
    // switching apps: prepare the new app's snapshot
    [[NSNotificationCenter defaultCenter] addObserverForName:@"SBFrontmostDisplayChangedNotification" object:nil queue:nil
                                                  usingBlock:^(NSNotification *n) { MVScheduleSnapshot(); }];
    [[MVStore shared] startMonitoring];
    [MVScriptRunner publishList];                  // Cài đặt hiện danh sách script đã thêm
    [[MVStore shared] mergeDuplicatesInBackground]; // tidy up duplicates saved by older versions
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [MVBubbleWindow shared].canOpen = ^BOOL { return MVCheckUsable(); };
        // Bong bóng: mở bảng ngay trong app đang mở (bàn phím iOS dùng được), chọn tin chỉ chép
        [MVBubbleWindow shared].openInApp = ^BOOL {
            NSString *bid = [MVStore frontmostBundleID];
            if (!gInAppPanel || !bid || [bid isEqualToString:@"com.apple.springboard"]) return NO;
            NSMutableDictionary *s = [MVPanelSettings() mutableCopy];
            s[@"copyOnlyAt"] = @(CFAbsoluteTimeGetCurrent());
            if (![MVSnapshot exportForBundleID:bid settings:s]) return NO;
            gShowAcked = NO;
            notify_post([NSString stringWithFormat:@"%s/%@", kMVNotifyShowPrefix, bid].UTF8String);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (!gShowAcked) [[MVBubbleWindow shared] showPanelPasting:NO];   // app không nhận: mở ở SpringBoard
            });
            return YES;
        };
        MVLoadPrefs();
#if __has_include(<roothide.h>)
        MVStartHangWatch();
#endif
        // trial may run out while SpringBoard keeps running
        [NSTimer scheduledTimerWithTimeInterval:3600 repeats:YES block:^(NSTimer *t) { MVLoadPrefs(); [MVDuyet sbDailyCheck]; }];
        [MVDuyet sbDailyCheck];
        MVEnsureKhachWebClip();   // icon màn hình chính cho Sổ khách
        MVEnsureDuyetWebClip();   // icon màn hình chính cho Phê duyệt bài
    });
}

// Bắt khi bấm icon WebClip copyhtpn://khach (SpringBoard mở URL cho web clip)
- (void)openURL:(NSURL *)url options:(NSDictionary *)options completionHandler:(void (^)(BOOL))completion {
    if (MVSBHandleScheme(url)) { if (completion) completion(YES); return; }
    %orig;
}
- (BOOL)openURL:(NSURL *)url {
    if (MVSBHandleScheme(url)) return YES;
    return %orig;
}
- (void)applicationOpenURL:(NSURL *)url {
    if (MVSBHandleScheme(url)) return;
    %orig;
}
%end

// Lưới an toàn: bắt ở tầng mở ứng dụng của FrontBoard (scheme lạ đi qua đây)
%hook FBSOpenApplicationService
- (void)openURL:(NSURL *)url withOptions:(id)opts completion:(id)completion {
    if (MVSBHandleScheme(url)) return;
    %orig;
}
%end

// Bắt ngay khi chạm icon WebClip: web clip bị SpringBoard ném URL copyhtpn:// cho Safari,
// nên phải chặn ở tầng chạm icon. Chỉ xử lý web clip có scheme copyhtpn:// — icon khác chạy %orig như thường.
static id MVCallID(id obj, NSString *sel) {
    if (!obj) return nil;
    SEL s = NSSelectorFromString(sel);
    if (![obj respondsToSelector:s]) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(obj, s);
}
// Gom mọi chuỗi có thể nhận ra web clip của mình (URL web clip + các mã định danh) rồi dò "copyhtpn"
// Trả về URL cần mở (copyhtpn://duyet hoặc copyhtpn://khach), nil nếu không phải icon của mình
static NSString *MVIconTarget(id icon) {
    if (!icon) return nil;
    NSMutableArray<NSString *> *cands = [NSMutableArray array];
    for (NSString *wsel in @[ @"webClip", @"_webClip", @"leafWebClip" ]) {
        id wc = MVCallID(icon, wsel);
        if (!wc) continue;
        for (NSString *usel in @[ @"pageURL", @"URL", @"url", @"applicationURL" ]) {
            id u = MVCallID(wc, usel);
            if ([u isKindOfClass:NSURL.class]) [cands addObject:[(NSURL *)u absoluteString]];
            else if ([u isKindOfClass:NSString.class]) [cands addObject:u];
        }
        id ident = MVCallID(wc, @"identifier");
        if ([ident isKindOfClass:NSString.class]) [cands addObject:ident];
    }
    for (NSString *sel in @[ @"nodeIdentifier", @"leafIdentifier", @"applicationBundleIdentifier", @"webClipIdentifier", @"identifier", @"displayName" ]) {
        id v = MVCallID(icon, sel);
        if ([v isKindOfClass:NSString.class]) [cands addObject:v];
    }
    BOOL ours = NO, duyet = NO;
    for (NSString *c in cands) {
        NSString *l = c.lowercaseString;
        if ([l containsString:@"copyhtpn"]) { ours = YES; if ([l containsString:@"duyet"]) duyet = YES; }
    }
    if ([cands containsObject:@"Phê duyệt"] && ours) duyet = YES;
    return ours ? (duyet ? @"copyhtpn://duyet" : @"copyhtpn://khach") : nil;
}
static BOOL MVHandleIconTap(id iconOrView) {
    id icon = MVCallID(iconOrView, @"icon") ?: iconOrView;   // SBIconController truyền iconView; SBIcon là chính nó
    NSString *t = MVIconTarget(icon);
    return t ? MVSBHandleScheme([NSURL URLWithString:t]) : NO;
}
%hook SBIconController
- (void)iconTapped:(id)iconView { if (MVHandleIconTap(iconView)) return; %orig; }
%end
%hook SBIconView
- (void)iconTapped:(id)gr { if (MVHandleIconTap(self)) return; %orig; }
%end
// Tầng gốc: mọi icon khi được kích hoạt đều qua SBIcon launch — chắc ăn nhất
%hook SBIcon
- (void)launchFromLocation:(NSInteger)loc context:(id)ctx {
    NSString *t = MVIconTarget(self);
    if (t) { MVSBHandleScheme([NSURL URLWithString:t]); return; }
    %orig;
}
- (void)launchFromLocation:(NSInteger)loc {
    NSString *t = MVIconTarget(self);
    if (t) { MVSBHandleScheme([NSURL URLWithString:t]); return; }
    %orig;
}
%end

%end // SB

// ============================================================================
#pragma mark - App side: keyboard button
// ============================================================================

static uint64_t       gKBState = 0;
static int            gKBToken = 0;
static CFAbsoluteTime gMultiPasteUntil = 0;   // nút "Dán căn": dán mọi lần SpringBoard báo trong 20 giây
static CFAbsoluteTime gPendingPaste = 0;   // set when THIS process asked SpringBoard to open the panel
static const void    *kMVButtonKey = &kMVButtonKey;
static const void    *kMVFullHidKey = &kMVFullHidKey;   // nút 😊 / micro bị ẩn vì dàn icon trải hết
static const void    *kMVMicKey    = &kMVMicKey;
static const void    *kMVSwipeKey  = &kMVSwipeKey;

static void MVReadKBState(void) {
    if (!gKBToken) notify_register_check(kMVNotifyKBState, &gKBToken);
    notify_get_state(gKBToken, &gKBState);
    [MVKeyBar setEnabled:(gKBState & MVKBBar) != 0];
    [MVKeyBar setButtonSize:(int)((gKBState >> 57) & 7)];
    {
        static int to, to2; uint64_t ov = 0, ov2 = 0;
        if (!to) notify_register_check(kMVNotifyKBOrder, &to);
        if (!to2) notify_register_check(kMVNotifyKBOrder2, &to2);
        notify_get_state(to, &ov);
        notify_get_state(to2, &ov2);
        if (ov) [MVKeyBar setOrder:MVDecodeKeyBarOrder(ov, ov2)];
        static int tland; uint64_t lv2 = 0;
        if (!tland) notify_register_check(kMVNotifyLandscape, &tland);
        notify_get_state(tland, &lv2);
        [MVKeyBar setHideLandscape:(lv2 & 1) != 0];
        [MVDockBar setHideLandscape:(lv2 & 2) != 0];
    }
    {   // dải icon chân bàn phím
        static int td, td2; uint64_t dv = 0, dv2 = 0;
        if (!td) notify_register_check(kMVNotifyDockOrder, &td);
        if (!td2) notify_register_check(kMVNotifyDockOrder2, &td2);
        notify_get_state(td, &dv);
        notify_get_state(td2, &dv2);
        static int tl; uint64_t lv = 0;
        if (!tl) notify_register_check(kMVNotifyDockLayout, &tl);
        notify_get_state(tl, &lv);
        [MVDockBar setLayout:lv];
        static int ts; uint64_t sv = 0;
        if (!ts) notify_register_check(kMVNotifyDockStyle, &ts);
        notify_get_state(ts, &sv);
        [MVDockBar setStyle:sv];
        [MVDockBar setState:dv extra:dv2];
    }
    [MVKeyBar setButtonWidth:(int)((gKBState >> 60) & 7)];
    {
        static int t1, t2; uint64_t a = 0, b = 0;
        if (!t1) notify_register_check(kMVNotifyKBColors1, &t1);
        if (!t2) notify_register_check(kMVNotifyKBColors2, &t2);
        notify_get_state(t1, &a); notify_get_state(t2, &b);
        [MVKeyBar setCustomColors:(uint32_t)(a & 0xFFFFFFFF) button:(uint32_t)(a >> 32) border:(uint32_t)(b & 0x0FFFFFFF) text:(uint32_t)(b >> 32)];
        [MVKeyBar setStyle:(NSInteger)((b >> 28) & 3)];
        [MVKeyBar reload3D];
    }
    [MVKeyBar setColorsBar:(int)((gKBState >> 45) & 7) button:(int)((gKBState >> 48) & 7) border:(int)((gKBState >> 51) & 7) text:(int)((gKBState >> 54) & 7)];
}

static MVKeyboardMode MVCurrentKBMode(void) {
    if (!(gKBState & MVKBPublished)) return MVKeyboardModeReplaceMic;   // SpringBoard not ready: default
    if (!(gKBState & MVKBEnabled))   return MVKeyboardModeOff;
    return (MVKeyboardMode)((gKBState >> MVKBModeShift) & 0x3);
}

static BOOL MVSwipeEnabled(void) {
    if (!(gKBState & MVKBPublished)) return YES;
    return (gKBState & MVKBEnabled) && (gKBState & MVKBSwipe);
}

// Distance (pt) to travel, or a quick flick (velocity pt/s) after a shorter distance
static void MVSwipeThresholds(CGFloat *distance, CGFloat *velocity) {
    MVSwipeSensitivity s = (gKBState & MVKBPublished) ? (MVSwipeSensitivity)((gKBState >> MVKBSensShift) & 0x3) : MVSwipeVeryFast;
    static const CGFloat d[] = { 70, 45, 28, 14 };
    static const CGFloat v[] = { 900, 650, 450, 300 };
    *distance = d[s];
    *velocity = v[s];
}

static BOOL MVLongPressDictation(void) {
    return !(gKBState & MVKBPublished) || (gKBState & MVKBLongPress);
}

@interface MVKeyboardTarget : NSObject <UIGestureRecognizerDelegate>
+ (instancetype)shared;
- (void)_openPanel;
@end

@implementation MVKeyboardTarget {
    BOOL _fired;                              // one open per swipe
    UIImpactFeedbackGenerator *_haptic;
}
+ (instancetype)shared { static id s; static dispatch_once_t o; dispatch_once(&o, ^{ s = [self new]; }); return s; }

- (void)_openPanel {
    if ([MVAppHost isShowing]) return;                       // bảng đang mở trong app: không mở chồng (tránh văng app)
    gPendingPaste = CFAbsoluteTimeGetCurrent();
    // Fast path: show the panel right away from this app's last snapshot,
    // SpringBoard refreshes it in the background
    if ((gKBState & MVKBInstant) && [MVAppHost canShowInstantly]) {
        [MVAppHost show];
        notify_post(kMVNotifyOpenInApp);
        return;
    }
    notify_post(kMVNotifyOpenKB);
}

- (void)prepare:(UIButton *)sender {
    _haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [_haptic prepare]; // warm up so the tap feedback is instant
}

- (void)tap:(UIButton *)sender {
    [(_haptic ?: [UIImpactFeedbackGenerator new]) impactOccurred];
    [self _openPanel];
}

// Swipe up on the keyboard bottom bar. Fires mid-gesture as soon as the
// threshold is crossed (no need to lift the finger), so it feels instant.
- (void)swipe:(UIPanGestureRecognizer *)g {
    switch (g.state) {
        case UIGestureRecognizerStateBegan:
            _fired = NO;
            _haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
            [_haptic prepare]; // warm up the Taptic Engine to avoid lag at trigger time
            break;
        case UIGestureRecognizerStateChanged:
        case UIGestureRecognizerStateEnded: {
            if (_fired) break;
            CGFloat distance, velocity;
            MVSwipeThresholds(&distance, &velocity);
            CGPoint t = [g translationInView:g.view];
            CGPoint v = [g velocityInView:g.view];
            CGFloat up = -t.y, upSpeed = -v.y;
            BOOL mostlyVertical = up > fabs(t.x) * 1.2;
            BOOL farEnough = up >= distance;
            BOOL flick = upSpeed >= velocity && up >= distance * 0.4;
            if (mostlyVertical && (farEnough || flick)) {
                _fired = YES;
                [_haptic impactOccurred];
                [self _openPanel];
            }
            break;
        }
        default:
            break;
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)o {
    return YES; // never block the globe / emoji / mic buttons
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    if (![g isKindOfClass:UIPanGestureRecognizer.class]) return YES;
    if (!MVSwipeEnabled()) return NO;
    CGPoint v = [(UIPanGestureRecognizer *)g velocityInView:g.view];
    return -v.y > fabs(v.x); // only upward swipes
}

- (void)longPress:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan || !MVLongPressDictation()) return;
    UIView *mic = objc_getAssociatedObject(g.view, kMVMicKey);
    if ([mic isKindOfClass:UIControl.class]) {
        [[UIImpactFeedbackGenerator new] impactOccurred];
        [(UIControl *)mic sendActionsForControlEvents:UIControlEventTouchUpInside];
    }
}
@end

extern BOOL MVFBHandlePaste(void);   // MVFBPicker.m: Zalo dán từng ảnh một
static void MVAppNotified(CFNotificationCenterRef c, void *o, CFStringRef name, const void *obj, CFDictionaryRef info) {
    NSString *n = (__bridge NSString *)name;
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([n isEqualToString:@kMVNotifyKBState]) {
            MVReadKBState();
            return;
        }
        // kMVNotifyPaste: only the process that opened the panel pastes.
        // A second one within 3 s is the photos of a bundle ("Dán chữ rồi tự dán ảnh").
        static CFAbsoluteTime secondUntil = 0;
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        if (gMultiPasteUntil > now) { if (MVFBHandlePaste()) return; }     // nút "Dán căn": chữ rồi ảnh
        else if (gPendingPaste != 0 && now - gPendingPaste <= 300) {
            gPendingPaste = 0; secondUntil = now + 3;
            if (MVFBHandlePaste()) { secondUntil = 0; return; }
        }
        else if (secondUntil > now) { secondUntil = 0; if (MVFBHandlePaste()) return; }
        else return;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.03 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ MVSmartPaste(nil); });
    });
}

// SpringBoard asked this app to host the "Sửa nội dung" editor
static void MVEditRequested(CFNotificationCenterRef c, void *o, CFStringRef name, const void *obj, CFDictionaryRef info) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) return;
        notify_post(kMVNotifyEditAck);
        NSString *text = [UIPasteboard generalPasteboard].string ?: @"";
        [MVEditorController presentInOwnWindowWithText:text
            onSave:^(NSString *t) {
                MVOwnSetString(t); // send the edited text back
                notify_post(kMVNotifyEditSaved);
            }
            onCancel:^{ notify_post(kMVNotifyEditCancel); }];
    });
}

// SpringBoard wrote a fresher snapshot while our panel is open
static void MVRefreshed(CFNotificationCenterRef c, void *o, CFStringRef name, const void *obj, CFDictionaryRef info) {
    dispatch_async(dispatch_get_main_queue(), ^{ [MVAppHost snapshotRefreshed]; });
}

// SpringBoard prepared a snapshot for this app: show the panel here
static void MVShowRequested(CFNotificationCenterRef c, void *o, CFStringRef name, const void *obj, CFDictionaryRef info) {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;   // đang khoá / ở nền: không mở
        [MVAppHost show];
    });
}

static void MVCollectDockButtons(UIView *v, Class cls, NSMutableArray *out) {
    for (UIView *s in v.subviews) {
        if ([s isKindOfClass:cls]) [out addObject:s];
        else MVCollectDockButtons(s, cls, out);
    }
}

@interface UIInputSetHostView : UIView
@end

// 120Hz trong app: iOS chỉ cho app chạy hiệu ứng trên 60Hz khi Info.plist của app có
// CADisableMinimumFrameDurationOnPhone. Trả YES cho khoá đó (chỉ bundle chính của app) để bảng,
// thẻ tin, bàn phím CopyHTPN chạy đủ 120Hz trên màn ProMotion. Tắt: Cài đặt › "Mượt 120Hz trong app".
// KHÔNG gọi CFBundleGetMainBundle / NSBundle.mainBundle trong hook: CFBundle giữ khoá không lồng được,
// gọi lại từ bên trong là treo cứng (bảng Chia sẻ của iOS bị đơ ở beta334–336). Lấy sẵn 1 lần lúc cài hook.
static NSString *const kMVHiFPSKey = @"CADisableMinimumFrameDurationOnPhone";
static CFBundleRef gMVMainCF;
static NSBundle *gMVMainNS;
%group HiFPS
%hookf(CFTypeRef, CFBundleGetValueForInfoDictionaryKey, CFBundleRef b, CFStringRef key) {
    if (b && b == gMVMainCF && key && CFStringCompare(key, (__bridge CFStringRef)kMVHiFPSKey, 0) == kCFCompareEqualTo) return kCFBooleanTrue;
    return %orig;
}
%hook NSBundle
- (id)objectForInfoDictionaryKey:(NSString *)key {
    if (self == gMVMainNS && [key isEqualToString:kMVHiFPSKey]) return @YES;
    return %orig;
}
%end
%end

// đọc công tắc từ bản cài đặt SpringBoard chép vào app (chỉ Foundation, an toàn lúc dyld nạp tweak)
static BOOL MVAppWantsHiFPS(void) {
    NSString *sp = [NSHomeDirectory() stringByAppendingPathComponent:@"tmp/CopyHTPN/settings.plist"];
    NSDictionary *pr = [NSDictionary dictionaryWithContentsOfFile:sp][@"allPrefs"];
    id v = [pr isKindOfClass:NSDictionary.class] ? pr[@"fps120"] : nil;
    return v ? [v boolValue] : YES;
}

%group Keyboard

// Nút script của SquidExtender (hoặc app bất kỳ) mở thẳng 1 tab:
//   $pb.writeString("§HTPN:LS")  -> Lịch sử      $pb.writeString("§HTPN:YT")  -> Yêu thích
//   $pb.writeString("§HTPN:KHO") -> Kho          $pb.writeString("§HTPN:YT/CC Mỗ Lao") -> mở thư mục đó
//   hoặc $url.open("copyhtpn://ls") / copyhtpn://yt / copyhtpn://kho / copyhtpn://yt/CC%20Mỗ%20Lao
// Mã không được ghi vào bộ nhớ tạm (giữ nguyên nội dung đang chép).
static BOOL MVHandleOpenCommand(NSString *s) {
    if (![s isKindOfClass:NSString.class]) return NO;
    NSString *cmd = nil;
    if ([s hasPrefix:@"§HTPN:"]) cmd = [s substringFromIndex:6];
    else if ([s.lowercaseString hasPrefix:@"copyhtpn://"]) cmd = [[s substringFromIndex:11] stringByRemovingPercentEncoding] ?: [s substringFromIndex:11];
    if (!cmd) return NO;
    cmd = [cmd stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *head = cmd, *folder = nil;
    NSRange sl = [cmd rangeOfString:@"/"];
    if (sl.location != NSNotFound) { head = [cmd substringToIndex:sl.location]; folder = [cmd substringFromIndex:sl.location + 1]; }
    head = head.lowercaseString;
    if ([head isEqualToString:@"duyet"] || [head isEqualToString:@"pheduyet"]) {   // copyhtpn://duyet (icon màn hình chính)
        if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"])
            dispatch_async(dispatch_get_main_queue(), ^{ [MVPanelController requestOpenDuyet]; [[MVBubbleWindow shared] showPanelPasting:NO]; });
        else notify_post(kMVNotifyOpenDuyetSB);
        return YES;
    }
    if ([head isEqualToString:@"khach"] || [head isEqualToString:@"sokhach"]) {   // copyhtpn://khach (icon màn hình chính)
        NSString *bid = NSBundle.mainBundle.bundleIdentifier;
        if ([bid isEqualToString:@"com.apple.springboard"]) {   // chính SpringBoard: mở bảng tại chỗ
            dispatch_async(dispatch_get_main_queue(), ^{ [MVPanelController requestOpenKhach]; [[MVBubbleWindow shared] showPanelPasting:NO]; });
        } else {                                                 // trong app (kể cả Safari): báo SB mở
            notify_post(kMVNotifyOpenKhachSB);
        }
        return YES;
    }
    NSInteger tab = [head isEqualToString:@"kho"] ? 2 : ([head isEqualToString:@"yt"] || [head hasPrefix:@"fav"] || [head hasPrefix:@"yeu"]) ? 1 : 0;
    dispatch_async(dispatch_get_main_queue(), ^{
        [MVPanelController requestOpenTab:tab folderName:folder.length ? folder : nil];
        [[NSNotificationCenter defaultCenter] postNotificationName:@"MVOpenTabNow" object:nil];   // bảng đang mở: chuyển tab
        [[MVKeyboardTarget shared] _openPanel];
    });
    return YES;
}

%hook UITextField
- (UIView *)inputAccessoryView { return [MVKeyBar accessoryFor:self original:%orig]; }
- (BOOL)becomeFirstResponder {
    [MVAppHost prepareKeyFor:self];
    if ([MVKeyBar coverClassOf:self base:UITextField.class]) {
        BOOL r = %orig;
        [self reloadInputViews];
        return r;
    }
    return %orig;
}
%end
%hook UITextView
- (UIView *)inputAccessoryView { return [MVKeyBar accessoryFor:self original:%orig]; }
- (BOOL)becomeFirstResponder {
    [MVAppHost prepareKeyFor:self];
    if ([MVKeyBar coverClassOf:self base:UITextView.class]) {
        BOOL r = %orig;
        [self reloadInputViews];
        return r;
    }
    return %orig;
}
%end

%hook UIInputSetHostView
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)e {
    if ([MVKeyBar containsPoint:p inView:self]) return YES;
    if ([MVDockBar hitInView:self point:p]) return YES;
    return %orig;
}
// nút ở chân bàn phím giành điểm chạm trước mọi lớp khác (phím, bóng, nút của bàn phím tuỳ biến)
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
    UIView *mine = [MVDockBar hitInView:self point:p];
    return mine ?: %orig;
}
%end

%hook NSNotificationCenter
- (void)postNotificationName:(NSNotificationName)name object:(id)obj userInfo:(NSDictionary *)info {
    if (info && [MVKeyBar isActive] && ([name isEqualToString:UIKeyboardWillShowNotification] || [name isEqualToString:UIKeyboardDidShowNotification]
        || [name isEqualToString:UIKeyboardWillChangeFrameNotification] || [name isEqualToString:UIKeyboardDidChangeFrameNotification])) {
        info = [MVKeyBar adjustKeyboardInfo:info];
    }
    %orig(name, obj, info);
}
- (void)postNotification:(NSNotification *)n {
    if (n.userInfo && [MVKeyBar isActive] && ([n.name isEqualToString:UIKeyboardWillShowNotification] || [n.name isEqualToString:UIKeyboardDidShowNotification]
        || [n.name isEqualToString:UIKeyboardWillChangeFrameNotification] || [n.name isEqualToString:UIKeyboardDidChangeFrameNotification])) {
        NSDictionary *adj = [MVKeyBar adjustKeyboardInfo:n.userInfo];
        if (adj != n.userInfo) { %orig([NSNotification notificationWithName:n.name object:n.object userInfo:adj]); return; }
    }
    %orig;
}
%end

%hook UIPasteboard
- (void)setString:(NSString *)string { if (self == [UIPasteboard generalPasteboard] && MVHandleOpenCommand(string)) return; %orig; }
- (void)setValue:(id)value forPasteboardType:(NSString *)type {
    if (self == [UIPasteboard generalPasteboard] && [value isKindOfClass:NSString.class] && MVHandleOpenCommand(value)) return;
    %orig;
}
- (void)setItems:(NSArray *)items {
    if (self == [UIPasteboard generalPasteboard] && items.count == 1)
        for (id v in [items.firstObject allValues]) if ([v isKindOfClass:NSString.class] && MVHandleOpenCommand(v)) return;
    %orig;
}
%end

%hook UIApplication
- (void)openURL:(NSURL *)url options:(NSDictionary *)options completionHandler:(void (^)(BOOL))completion {
    if ([url.scheme.lowercaseString isEqualToString:@"copyhtpn"] && MVHandleOpenCommand(url.absoluteString)) { if (completion) completion(YES); return; }
    %orig;
}
- (BOOL)openURL:(NSURL *)url {
    if ([url.scheme.lowercaseString isEqualToString:@"copyhtpn"] && MVHandleOpenCommand(url.absoluteString)) return YES;
    return %orig;
}
%end

// Web clip nạp copyhtpn:// vào WebView của Safari như một trang -> bắt ngay tại đây (chắc nhất cho web clip)
%hook WKWebView
- (id)loadRequest:(NSURLRequest *)request {
    if ([request.URL.scheme.lowercaseString isEqualToString:@"copyhtpn"]) { MVHandleOpenCommand(request.URL.absoluteString); return nil; }
    return %orig;
}
%end

// Safari mở web clip copyhtpn:// -> thường đi qua LaunchServices, bắt luôn ở đây
%hook LSApplicationWorkspace
- (BOOL)openURL:(NSURL *)url {
    if ([url.scheme.lowercaseString isEqualToString:@"copyhtpn"] && MVHandleOpenCommand(url.absoluteString)) return YES;
    return %orig;
}
- (BOOL)openURL:(NSURL *)url withOptions:(NSDictionary *)options {
    if ([url.scheme.lowercaseString isEqualToString:@"copyhtpn"] && MVHandleOpenCommand(url.absoluteString)) return YES;
    return %orig;
}
- (BOOL)openSensitiveURL:(NSURL *)url withOptions:(NSDictionary *)options {
    if ([url.scheme.lowercaseString isEqualToString:@"copyhtpn"] && MVHandleOpenCommand(url.absoluteString)) return YES;
    return %orig;
}
%end

// Bottom bar under the keyboard on Face ID iPhones (🌐/😀 on the left, 🎤 on the right)
// Keyboard button: the Settings icon in round form (blue circle, white clipboard),
// the same size as the globe key
// Keyboard button icon. style 0: follows the keyboard (faint circle + glyph in the key colour),
// 1: blue circle like the Settings icon, 2: glyph only
static UIImage *MVKeyboardIcon(CGFloat d, int style) {
    static UIImage *img; static CGFloat madeD; static int madeS = -1;
    if (d < 14 || d > 60) d = 26;
    if (img && madeD == d && madeS == style) return img;
    madeD = d; madeS = style;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(d, d)];
    BOOL blue = style == 1;
    img = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        if (style != 2) {
            [(blue ? [UIColor colorWithRed:30 / 255.0 green:136 / 255.0 blue:255 / 255.0 alpha:1]
                   : [UIColor colorWithWhite:0 alpha:0.16]) setFill];
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, d, d)] fill];
        }
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:round(d * (style == 2 ? 0.72 : 0.5))
                                                                                          weight:UIImageSymbolWeightSemibold];
        UIImage *sym = [UIImage systemImageNamed:@"list.clipboard" withConfiguration:cfg]
                    ?: [UIImage systemImageNamed:@"doc.on.clipboard" withConfiguration:cfg];
        sym = [sym imageWithTintColor:(blue ? UIColor.whiteColor : UIColor.blackColor) renderingMode:UIImageRenderingModeAlwaysOriginal];
        CGSize s = sym.size;
        [sym drawInRect:CGRectMake((d - s.width) / 2, (d - s.height) / 2, s.width, s.height)];
    }];
    // template = drawn in the keyboard's own key colour (white on dark keyboards, black on light)
    img = [img imageWithRenderingMode:(blue ? UIImageRenderingModeAlwaysOriginal : UIImageRenderingModeAlwaysTemplate)];
    return img;
}

%hook UIKeyboardDockView
// hàng icon chân bàn phím có thể nhô lên trên mép khung: vẫn nhận chạm
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)e {
    return %orig || [MVDockBar dock:self containsPoint:p];
}
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
    UIView *mine = [MVDockBar hitInView:self point:p];
    return mine ?: %orig;
}
- (void)layoutSubviews {
    %orig;

    // Swipe up on the bottom bar to open CopyHTPN
    if (!objc_getAssociatedObject(self, kMVSwipeKey)) {
        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:[MVKeyboardTarget shared]
                                                                              action:@selector(swipe:)];
        pan.delegate = [MVKeyboardTarget shared];
        pan.cancelsTouchesInView = NO;
        pan.delaysTouchesBegan = NO;
        [self addGestureRecognizer:pan];
        objc_setAssociatedObject(self, kMVSwipeKey, pan, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    MVKeyboardMode mode = MVCurrentKBMode();
    UIButton *mine = objc_getAssociatedObject(self, kMVButtonKey);

    Class cls = NSClassFromString(@"UIKeyboardDockItemButton");
    if (!cls) return;
    NSMutableArray<UIView *> *buttons = [NSMutableArray array];
    MVCollectDockButtons(self, cls, buttons);

    CGFloat midW = self.bounds.size.width / 2;
    UIView *left = nil, *mic = nil;
    for (UIView *b in buttons) {
        CGRect f = [b convertRect:b.bounds toView:self];
        if (CGRectGetMidX(f) < midW) left = b;
        else if (!b.hidden) mic = b;
    }

    // Restore the mic unless we are replacing it
    if (mic && mode != MVKeyboardModeReplaceMic) { mic.alpha = 1; mic.userInteractionEnabled = YES; }

    CGRect leftF = left ? [left convertRect:left.bounds toView:self] : CGRectZero;
    [MVDockBar setEmojiButton:left];
    [MVDockBar setOpenPanel:^{ [[MVKeyboardTarget shared] _openPanel]; }];
    if ([MVDockBar fullWidth] && (left || mic)) {
        // Dàn icon trải hết chân bàn phím: giữ nút 😊 của iOS (đổi bàn phím emoji chỉ nút gốc làm được),
        // ẩn micro + nút CopyHTPN (icon "Mở bảng" thay), dàn icon chạy từ sau nút 😊 tới sát mép phải
        CGRect ref = left ? leftF : [mic convertRect:mic.bounds toView:self];
        if (left && objc_getAssociatedObject(left, kMVFullHidKey)) {   // bản trước ẩn cả 😊: hiện lại
            objc_setAssociatedObject(left, kMVFullHidKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            left.alpha = 1; left.userInteractionEnabled = YES;
        }
        for (UIView *b in @[ mic ?: NSNull.null ]) {
            if (![b isKindOfClass:UIView.class]) continue;
            b.alpha = 0; b.userInteractionEnabled = NO;
            objc_setAssociatedObject(b, kMVFullHidKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        mine.hidden = YES;
        CGFloat edge = 4;
        CGRect lref = left ? leftF : CGRectMake(edge - 7, ref.origin.y, 1, ref.size.height);
        [MVDockBar layoutInDock:self left:lref rightX:self.bounds.size.width - edge tint:left.tintColor ?: mic.tintColor];
        return;
    }
    for (UIView *b in @[ left ?: NSNull.null, mic ?: NSNull.null ]) {   // vừa tắt chế độ trải hết: hiện lại nút gốc
        if (![b isKindOfClass:UIView.class] || !objc_getAssociatedObject(b, kMVFullHidKey)) continue;
        objc_setAssociatedObject(b, kMVFullHidKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        b.alpha = 1; b.userInteractionEnabled = YES;
    }
    if (mode == MVKeyboardModeOff) {
        mine.hidden = YES;
        if (left) [MVDockBar layoutInDock:self left:leftF rightX:(mic ? [mic convertRect:mic.bounds toView:self].origin.x : self.bounds.size.width - CGRectGetMaxX(leftF)) tint:left.tintColor];
        return;
    }

    CGRect slot;
    if (mic) {
        slot = [mic convertRect:mic.bounds toView:self];
    } else if (left) {
        // Dictation turned off: mirror the globe/emoji button on the right side
        CGRect lf = [left convertRect:left.bounds toView:self];
        slot = CGRectMake(self.bounds.size.width - CGRectGetMaxX(lf), lf.origin.y, lf.size.width, lf.size.height);
    } else {
        mine.hidden = YES;
        [MVDockBar hideInDock:self];
        return;
    }

    if (!mine) {
        mine = [UIButton buttonWithType:UIButtonTypeSystem];
        [mine setImage:MVKeyboardIcon(MVKBIconSize(gKBState), MVKBIconStyle(gKBState)) forState:UIControlStateNormal];
        mine.adjustsImageWhenHighlighted = YES;
        [mine addTarget:[MVKeyboardTarget shared] action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];
        [mine addTarget:[MVKeyboardTarget shared] action:@selector(prepare:) forControlEvents:UIControlEventTouchDown];
        UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:[MVKeyboardTarget shared]
                                                                                          action:@selector(longPress:)];
        lp.minimumPressDuration = 0.2; // dictation starts quickly (default is 0.5s)
        [mine addGestureRecognizer:lp];
        mine.accessibilityLabel = @"CopyHTPN";
        [self addSubview:mine];
        objc_setAssociatedObject(self, kMVButtonKey, mine, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    mine.tintColor = left.tintColor ?: UIColor.labelColor;
    objc_setAssociatedObject(mine, kMVMicKey, mic, OBJC_ASSOCIATION_ASSIGN);

    if (mode == MVKeyboardModeReplaceMic) {
        if (mic) { mic.alpha = 0; mic.userInteractionEnabled = NO; }
        mine.frame = slot;
    } else { // beside the mic
        mine.frame = mic ? CGRectOffset(slot, -(slot.size.width + 12), 0) : slot;
    }
    // Settings: nudge the button and size the icon to line up with this keyboard's other keys
    mine.frame = CGRectOffset(mine.frame, MVKBOffsetX(gKBState), MVKBOffsetY(gKBState));
    [mine setImage:MVKeyboardIcon(MVKBIconSize(gKBState), MVKBIconStyle(gKBState)) forState:UIControlStateNormal];
    mine.hidden = NO;
    [self bringSubviewToFront:mine];
    // dải icon chân bàn phím: giữa nút trái và nút CopyHTPN (hoặc micro nếu nút nằm cạnh micro)
    CGFloat rx = mine.frame.origin.x;
    if (mic && mode != MVKeyboardModeReplaceMic) rx = MIN(rx, slot.origin.x);
    [MVDockBar layoutInDock:self left:leftF rightX:rx tint:left.tintColor];
}
%end

%end // Keyboard

// ============================================================================
// ---- "⚙︎ Cài đặt" in the panel: the Settings app's buttons, done here ----
// Same work as Cài đặt → CopyHTPN: set the inputs, start it the same way, wait for its "done"
static void MVWhenDone(const char *doneName, void (^then)(void)) {
    int token = 0;
    notify_register_dispatch(doneName, &token, dispatch_get_main_queue(), ^(int t) {
        notify_cancel(t);
        CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
        then();
    });
}

static NSString *MVPrefString(NSString *key) {
    id v = MVPref(key, @"");
    return [v isKindOfClass:NSString.class] ? v : @"";
}

static void MVPanelAction(NSString *name, NSDictionary *args, NSString *appRoot, void (^done)(NSDictionary *)) {
    NSString *path = [args[@"path"] isKindOfClass:NSString.class] ? args[@"path"] : @"";
    if ([name isEqualToString:@"activate"]) {
        MVSetPref(@"licenseKey", [args[@"key"] isKindOfClass:NSString.class] ? args[@"key"] : @"");
        CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
        MVLoadPrefs();   // checks the key, writes licenseStatus
        done(@{ @"status": MVPrefString(@"licenseStatus"), @"deviceCode": MVPrefString(@"deviceCode") });
    } else if ([name isEqualToString:@"backup"]) {
        MVWhenDone(kMVNotifyBackupDone, ^{
            NSString *file = MVPrefString(@"backupPath");
            if (file.length && appRoot.length) {   // the app can't read our folder: put a copy next to its snapshot
                NSFileManager *fm = [NSFileManager defaultManager];
                NSString *dest = [appRoot stringByAppendingPathComponent:file.lastPathComponent];
                [fm removeItemAtPath:dest error:nil];
                file = [fm copyItemAtPath:file toPath:dest error:nil] ? dest : @"";
            }
            done(@{ @"path": file, @"error": MVPrefString(@"backupError") });
        });
        MVRunBackup();
    } else if ([name isEqualToString:@"restore"]) {
        MVSetPref(@"restorePath", path);
        CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
        MVWhenDone(kMVNotifyRestoreDone, ^{ done(@{ @"result": MVPrefString(@"restoreResult") }); });
        MVRunRestore();
    } else if ([name isEqualToString:@"copyVaultList"]) {
        MVWhenDone(kMVNotifyCopyVaultListDone, ^{
            id groups = MVPref(@"copyVaultCategories", @[]);
            done(@{ @"groups": [groups isKindOfClass:NSArray.class] ? groups : @[], @"error": MVPrefString(@"copyVaultListError") });
        });
        notify_post(kMVNotifyCopyVaultList);
    } else if ([name isEqualToString:@"copyVault"]) {
        MVSetPref(@"copyVaultOnly", [args[@"keys"] isKindOfClass:NSArray.class] ? args[@"keys"] : nil);   // none = everything
        CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
        MVWhenDone(kMVNotifyCopyVaultDone, ^{ done(@{ @"result": MVPrefString(@"copyVaultResult") }); });
        notify_post(kMVNotifyCopyVault);
    } else if ([name isEqualToString:@"cvItems"]) {   // CopyVault: các tin trong 1 nhóm (chọn từng tin)
        NSString *key = [args[@"key"] isKindOfClass:NSString.class] ? args[@"key"] : @"";
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSString *err = nil;
            NSArray *list = [MVCopyVault entriesForKey:key error:&err];
            dispatch_async(dispatch_get_main_queue(), ^{ done(@{ @"items": list ?: @[], @"error": list ? @"" : (err ?: @"Lỗi không rõ.") }); });
        });
    } else if ([name isEqualToString:@"cvImport"]) {   // CopyVault → Lịch sử / 1 thư mục
        static BOOL running = NO;
        if (running) { done(@{ @"error": @"Đang chép, chờ chút." }); return; }
        running = YES;
        NSSet *keys = [args[@"keys"] isKindOfClass:NSArray.class] ? [NSSet setWithArray:args[@"keys"]] : nil;
        NSSet *uids = [args[@"uids"] isKindOfClass:NSArray.class] ? [NSSet setWithArray:args[@"uids"]] : nil;
        NSString *fid = [args[@"folder"] isKindOfClass:NSString.class] && [args[@"folder"] length] ? args[@"folder"] : nil;
        BOOL merge = [args[@"merge"] boolValue], skip = args[@"skip"] ? [args[@"skip"] boolValue] : YES;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSString *err = nil;
            NSString *r = [MVCopyVault importKeys:keys uids:uids folder:fid merge:merge skip:skip error:&err];
            dispatch_async(dispatch_get_main_queue(), ^{
                running = NO;
                done(@{ @"result": r ? [@"✅ " stringByAppendingString:r] : [@"❌ " stringByAppendingString:err ?: @"Lỗi không rõ."] });
            });
        });
    } else if ([name isEqualToString:@"icloud"]) {
        MVWhenDone(kMVNotifyICloudDone, ^{ done(@{ @"status": MVPrefString(@"icloudStatus") }); });
        MVRunICloudBackup(YES);
    } else if ([name isEqualToString:@"script"]) {
        MVSetPref(@"scriptImportPath", path);
        CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
        MVWhenDone(kMVNotifyScriptImportDone, ^{ done(@{ @"result": MVPrefString(@"scriptImportResult") }); });
        notify_post(kMVNotifyScriptImport);
    } else if ([name isEqualToString:@"debugLog"]) {
        MVWhenDone(kMVNotifyDebugExportDone, ^{ done(@{ @"text": MVPrefString(@"debugLogText") }); });
        notify_post(kMVNotifyDebugExport);
    } else {
        done(@{ @"error": [NSString stringWithFormat:@"Không có thao tác “%@”.", name] });
    }
}

// ===== Facebook: tự ẩn thông báo "Bạn đã gửi bài viết… quản trị viên phê duyệt" =====
static BOOL MVFBHideOn(void) {
    static CFAbsoluteTime last; static BOOL on = YES;
    if (CFAbsoluteTimeGetCurrent() - last > 5) {
        last = CFAbsoluteTimeGetCurrent();
        NSString *path = [MVClientHome() stringByAppendingPathComponent:@"tmp/" kMVClientDirName "/settings.plist"];
        NSNumber *v = [NSDictionary dictionaryWithContentsOfFile:path][@"fbHideApproval"];
        on = v ? v.boolValue : YES;
    }
    return on;
}

static BOOL MVFBMatch(NSString *t) {
    if (![t isKindOfClass:NSString.class] || t.length < 12 || t.length > 400) return NO;
    if ([t rangeOfString:@"duy"].location == NSNotFound && [t rangeOfString:@"pprov"].location == NSNotFound
        && [t rangeOfString:@"ubmitted"].location == NSNotFound) return NO;     // lọc nhanh
    NSStringCompareOptions o = NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch;
    return [t rangeOfString:@"quan tri vien phe duyet" options:o].location != NSNotFound
        || ([t rangeOfString:@"gui bai viet" options:o].location != NSNotFound && [t rangeOfString:@"phe duyet" options:o].location != NSNotFound)
        || [t rangeOfString:@"admin approv" options:o].location != NSNotFound
        || [t rangeOfString:@"submitted your post" options:o].location != NSNotFound;
}

// Facebook tự vẽ chữ nên không biết view nào chứa câu đó. Mỗi 0,7 giây quét các khung nổi (không nằm
// trong danh sách cuộn) ở nửa dưới màn hình, rộng gần hết màn hình; khung nào có câu "chờ duyệt"
// (hoặc vừa dựng câu đó) thì bấm nút X của nó, không được thì giấu đi.
static CFAbsoluteTime gFBTextAt;
static int gFBDumps;

static void MVFBText(UIView *v, NSMutableString *out, int depth) {
    if (depth > 12 || out.length > 2000) return;
    NSString *t = nil;
    @try { t = v.accessibilityLabel; } @catch (__unused id e) {}
    if (!t && [v isKindOfClass:UILabel.class]) t = ((UILabel *)v).text;
    if (!t && [v isKindOfClass:UITextView.class]) t = ((UITextView *)v).text;
    if (t.length) { [out appendString:t]; [out appendString:@" "]; }
    for (UIView *c in v.subviews) MVFBText(c, out, depth + 1);
}

static void MVFBCollect(UIView *v, UIWindow *win, NSMutableArray *out, int depth) {
    if (depth > 45 || v.hidden || v.alpha < 0.05) return;
    if ([v isKindOfClass:UIScrollView.class]) return;
    CGRect r = [v convertRect:v.bounds toView:nil];
    CGFloat W = win.bounds.size.width, H = win.bounds.size.height;
    if (r.size.height >= 36 && r.size.height <= 170 && r.size.width >= W * 0.75 && r.size.width <= W - 4 && r.origin.y >= H * 0.4)
        [out addObject:v];
    for (UIView *c in v.subviews) MVFBCollect(c, win, out, depth + 1);
}

static BOOL MVFBIsCloseLabel(NSString *t) {
    if (!t.length || t.length > 20) return NO;
    NSStringCompareOptions o = NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch;
    for (NSString *k in @[@"dong", @"đóng", @"close", @"dismiss", @"bo qua", @"an thong bao"])
        if ([t rangeOfString:k options:o].location != NSNotFound) return YES;
    return NO;
}

static UIView *MVFBFindClose(UIView *box) {
    CGRect br = [box convertRect:box.bounds toView:nil];
    UIView *best = nil; int bestScore = 0;
    NSMutableArray *stack = [NSMutableArray arrayWithObject:box];
    while (stack.count) {
        UIView *v = stack.lastObject; [stack removeLastObject];
        for (UIView *c in v.subviews) [stack addObject:c];
        if (v == box || v.hidden) continue;
        CGRect r = [v convertRect:v.bounds toView:nil];
        if (r.size.width > 64 || r.size.height > 64 || r.size.width < 8) continue;
        if (CGRectGetMidX(r) < CGRectGetMaxX(br) - 80) continue;           // nút X nằm sát mép phải
        int sc = 1;
        NSString *t = nil; @try { t = v.accessibilityLabel; } @catch (__unused id e) {}
        if (MVFBIsCloseLabel(t)) sc += 10;
        if ([v isKindOfClass:UIControl.class]) sc += 5;
        if (v.gestureRecognizers.count) sc += 4;
        if (sc > bestScore) { bestScore = sc; best = v; }
    }
    return best;
}

static void MVFBActivate(UIView *v) {
    if (!v) return;
    @try {
        if ([v isKindOfClass:UIControl.class]) { [(UIControl *)v sendActionsForControlEvents:UIControlEventTouchUpInside]; return; }
        for (UIView *p = v; p; p = p.superview) {
            for (UIGestureRecognizer *g in p.gestureRecognizers) {
                if (![g isKindOfClass:UITapGestureRecognizer.class]) continue;
                NSArray *targets = [g valueForKey:@"_targets"];
                for (id tg in targets) {
                    id target = [tg valueForKey:@"_target"];
                    Ivar iv = class_getInstanceVariable([tg class], "_action");
                    if (!iv || !target) continue;
                    SEL sel = *(SEL *)((__bridge void *)tg + ivar_getOffset(iv));
                    if (sel && [target respondsToSelector:sel]) {
                        ((void (*)(id, SEL, id))objc_msgSend)(target, sel, g);
                        return;
                    }
                }
            }
            if (p == v.superview.superview) break;
        }
        [v accessibilityActivate];
    } @catch (__unused id e) {}
}

static NSString *MVFBDescribe(UIView *v, int depth, int maxDepth) {
    NSMutableString *s = [NSMutableString string];
    CGRect r = [v convertRect:v.bounds toView:nil];
    NSString *t = nil; @try { t = v.accessibilityLabel; } @catch (__unused id e) {}
    [s appendFormat:@"%@%@ (%.0f,%.0f %.0fx%.0f) r%.0f%@%@%@\n", [@"" stringByPaddingToLength:depth * 2 withString:@" " startingAtIndex:0],
        NSStringFromClass(v.class), r.origin.x, r.origin.y, r.size.width, r.size.height, v.layer.cornerRadius,
        v.gestureRecognizers.count ? @" G" : @"", [v isKindOfClass:UIControl.class] ? @" C" : @"",
        t.length ? [@" «" stringByAppendingFormat:@"%@»", t.length > 60 ? [t substringToIndex:60] : t] : @""];
    if (depth < maxDepth) for (UIView *c in v.subviews) [s appendString:MVFBDescribe(c, depth + 1, maxDepth)];
    return s;
}

static void MVFBSweep(void) {
    if (!MVFBHideOn() || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    BOOL recent = CFAbsoluteTimeGetCurrent() - gFBTextAt < 3;
    NSMutableString *dump = recent && gFBDumps < 2 ? [NSMutableString stringWithString:@"[FBDEBUG] chu cho duyet vua dung\n"] : nil;
    for (UIWindow *w in UIApplication.sharedApplication.windows) {
        if (w.hidden) continue;
        NSString *wn = NSStringFromClass(w.class);
        if ([wn containsString:@"Keyboard"] || [wn containsString:@"TextEffects"]) continue;   // không đụng bàn phím / thanh nút
        NSMutableArray *found = [NSMutableArray array];
        MVFBCollect(w, w, found, 0);
        for (UIView *v in found.reverseObjectEnumerator) {
            NSMutableString *txt = [NSMutableString string];
            MVFBText(v, txt, 0);
            // Khung thông báo của Facebook: cách 2 mép ~12pt, cao 44–90pt, có nút X ở mép phải
            CGRect r = [v convertRect:v.bounds toView:nil];
            CGFloat W = w.bounds.size.width;
            BOOL shape = r.size.height >= 44 && r.size.height <= 90 && r.origin.x >= 6 && r.origin.x <= 20
                      && fabs(CGRectGetMaxX(r) - (W - r.origin.x)) < 3 && r.size.width >= W - 40;
            UIView *xb = shape ? MVFBFindClose(v) : nil;
            BOOL hit = MVFBMatch(txt) || (shape && xb && (recent || MVFBIsCloseLabel(xb.accessibilityLabel) || txt.length == 0 || [txt rangeOfString:@"duy" options:NSCaseInsensitiveSearch].location != NSNotFound));
            if (dump && dump.length < 6000) [dump appendString:MVFBDescribe(v, 0, 3)];
            if (!hit) continue;
            // Bỏ qua các bảng Facebook đang mở (Thêm nhóm, Chia sẻ lên…): không chạm X / ẩn gì trong đó,
            // nếu không sẽ làm hỏng thao tác tick nhóm của người dùng.
            UIViewController *ownerVC = nil;
            for (UIResponder *rr = v; rr; rr = rr.nextResponder)
                if ([rr isKindOfClass:UIViewController.class]) { ownerVC = (UIViewController *)rr; break; }
            if (ownerVC && (ownerVC.presentingViewController || ownerVC.navigationController.presentingViewController)) continue;
            UIView *x = xb ?: MVFBFindClose(v);
            MVFBActivate(x);
            __weak UIView *wv = v;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                UIView *b = wv;
                if (b.window && !b.hidden) { b.alpha = 0; b.hidden = YES; b.userInteractionEnabled = NO; }
            });
            dump = nil;
            break;
        }
    }
    (void)dump; (void)gFBDumps;   // bản gỡ lỗi đã xong: không ghi [FBDEBUG] vào bộ nhớ tạm nữa
}

// Chỉ dò trong 15 giây sau khi có dấu hiệu vừa đăng bài, ngoài ra không chạy gì
static CFAbsoluteTime gFBUntil;
static NSTimer *gFBTimer;
static void MVFBArm(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        gFBUntil = CFAbsoluteTimeGetCurrent() + 15;
        if (gFBTimer) return;
        gFBTimer = [NSTimer timerWithTimeInterval:0.7 repeats:YES block:^(NSTimer *tm) {
            if (CFAbsoluteTimeGetCurrent() > gFBUntil) { [tm invalidate]; gFBTimer = nil; return; }
            MVFBSweep();
        }];
        [[NSRunLoop mainRunLoop] addTimer:gFBTimer forMode:NSRunLoopCommonModes];
    });
}

static void MVFBTextSeen(void) { gFBTextAt = CFAbsoluteTimeGetCurrent(); MVFBArm(); }

static BOOL MVFBIsPostLabel(NSString *t) {
    if (!t.length || t.length > 12) return NO;
    NSString *l = t.lowercaseString;
    return [l isEqualToString:@"đăng"] || [l isEqualToString:@"post"] || [l isEqualToString:@"chia sẻ"] || [l isEqualToString:@"share"]
        || [l isEqualToString:@"gửi"] || [l isEqualToString:@"tiếp"] || [l isEqualToString:@"next"];
}

// Leo lên khung thông báo (cao tối đa ~170pt) rồi giấu nó
static void MVFBHideFrom(UIView *v, int tries) {
    if (!v) return;
    UIWindow *w = v.window;
    if (!w) {
        if (tries < 6) {
            __weak UIView *wv = v;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ MVFBHideFrom(wv, tries + 1); });
        }
        return;
    }
    NSString *wn = NSStringFromClass(w.class);
    if ([wn containsString:@"Keyboard"] || [wn containsString:@"TextEffects"]) return;
    UIView *best = nil;
    for (UIView *p = v; p && p != w && p != w.rootViewController.view; p = p.superview) {
        CGRect r = [p convertRect:p.bounds toView:nil];
        if (r.size.height > 170 || r.size.width > w.bounds.size.width + 1) break;
        best = p;
    }
    if (!best) return;
    best.alpha = 0;
    best.hidden = YES;
    best.userInteractionEnabled = NO;
}

static BOOL MVFBScan(UIView *v, int depth) {
    if (depth > 8) return NO;
    NSString *t = v.accessibilityLabel;
    if (!t && [v isKindOfClass:UILabel.class]) t = ((UILabel *)v).text;
    if (MVFBMatch(t)) return YES;
    for (UIView *c in v.subviews) if (MVFBScan(c, depth + 1)) return YES;
    return NO;
}

// Giả phiên bản iOS cho riêng app Facebook (máy jailbreak không cập nhật được → Facebook bắt "Cập nhật iPhone").
// Chỉ đổi phiên bản dạng chữ (cái Facebook gửi lên máy chủ), KHÔNG đổi operatingSystemVersion / @available
// để app không tưởng máy có API iOS mới rồi gọi tới (văng).
static NSString *gFBSpoofVer, *gFBRealVer, *gFBRealU, *gFBSpoofU;
static NSString *MVFBSpoofUA(NSString *v) {
    if (![v isKindOfClass:NSString.class] || !gFBRealVer.length) return v;
    NSString *o = v;
    o = [o stringByReplacingOccurrencesOfString:[@"FBSV/" stringByAppendingString:gFBRealVer] withString:[@"FBSV/" stringByAppendingString:gFBSpoofVer]];
    o = [o stringByReplacingOccurrencesOfString:[NSString stringWithFormat:@"OS %@ ", gFBRealU] withString:[NSString stringWithFormat:@"OS %@ ", gFBSpoofU]];
    return o;
}
%group FBSpoof
%hook UIDevice
- (NSString *)systemVersion { return gFBSpoofVer; }
%end
%hook NSProcessInfo
- (NSString *)operatingSystemVersionString { return [NSString stringWithFormat:@"Version %@ (Build 22F76)", gFBSpoofVer]; }
%end
%hook NSMutableURLRequest
- (void)setValue:(NSString *)value forHTTPHeaderField:(NSString *)field {
    if ([field caseInsensitiveCompare:@"User-Agent"] == NSOrderedSame) value = MVFBSpoofUA(value);
    %orig(value, field);
}
- (void)addValue:(NSString *)value forHTTPHeaderField:(NSString *)field {
    if ([field caseInsensitiveCompare:@"User-Agent"] == NSOrderedSame) value = MVFBSpoofUA(value);
    %orig(value, field);
}
- (void)setAllHTTPHeaderFields:(NSDictionary *)d {
    id ua = d[@"User-Agent"];
    if (ua) { NSMutableDictionary *m = [d mutableCopy]; m[@"User-Agent"] = MVFBSpoofUA(ua); d = m; }
    %orig(d);
}
%end
%hook NSURLSessionConfiguration
- (void)setHTTPAdditionalHeaders:(NSDictionary *)d {
    id ua = d[@"User-Agent"];
    if (ua) { NSMutableDictionary *m = [d mutableCopy]; m[@"User-Agent"] = MVFBSpoofUA(ua); d = m; }
    %orig(d);
}
%end
%end // FBSpoof

%group FBSnack
// Dấu hiệu vừa đăng bài: chạm nút góc trên phải (nút ĐĂNG), chạm nút có chữ Đăng/Post, hoặc trang soạn bài đóng lại
%hook UIApplication
- (void)sendEvent:(UIEvent *)event {
    %orig;
    if (event.type != UIEventTypeTouches) return;
    UITouch *t = event.allTouches.anyObject;
    if (t.phase != UITouchPhaseEnded || !t.window) return;
    CGPoint p = [t locationInView:nil];
    CGFloat W = t.window.bounds.size.width;
    if (p.y < 130 && p.x > W - 130) { MVFBArm(); return; }
    int n = 0;
    for (UIView *v = t.view; v && n < 5; v = v.superview, n++) {
        NSString *s = nil; @try { s = v.accessibilityLabel; } @catch (__unused id e) {}
        if (!s && [v isKindOfClass:UILabel.class]) s = ((UILabel *)v).text;
        if (MVFBIsPostLabel(s)) { MVFBArm(); return; }
    }
}
%end
%hook UIViewController
- (void)viewDidDisappear:(BOOL)animated {
    %orig;
    if (self.isBeingDismissed || self.navigationController.isBeingDismissed) MVFBArm();
}
%end
%hookf(CTFramesetterRef, CTFramesetterCreateWithAttributedString, CFAttributedStringRef str) {
    if (str && MVFBMatch((__bridge NSString *)CFAttributedStringGetString(str))) MVFBTextSeen();
    return %orig;
}
%hookf(CTTypesetterRef, CTTypesetterCreateWithAttributedString, CFAttributedStringRef str) {
    if (str && MVFBMatch((__bridge NSString *)CFAttributedStringGetString(str))) MVFBTextSeen();
    return %orig;
}
%hookf(CTLineRef, CTLineCreateWithAttributedString, CFAttributedStringRef str) {
    if (str && MVFBMatch((__bridge NSString *)CFAttributedStringGetString(str))) MVFBTextSeen();
    return %orig;
}
%hook NSTextStorage
- (void)setAttributedString:(NSAttributedString *)str {
    %orig;
    if (MVFBMatch(str.string)) MVFBTextSeen();
}
%end
%hook NSAttributedString
- (CGRect)boundingRectWithSize:(CGSize)size options:(NSStringDrawingOptions)options context:(NSStringDrawingContext *)context {
    if (MVFBMatch(self.string)) MVFBTextSeen();
    return %orig;
}
%end
%hook UIView
- (void)setAccessibilityLabel:(NSString *)label {
    %orig;
    if (MVFBMatch(label) && MVFBHideOn()) { MVFBHideFrom(self, 0); MVFBTextSeen(); }
}
- (void)didMoveToWindow {
    %orig;
    if (!self.window) return;
    CGSize sz = self.bounds.size;
    if (sz.height > 170 || sz.height < 30) return;
    NSString *cn = NSStringFromClass(self.class);
    if ([cn rangeOfString:@"Snack" options:NSCaseInsensitiveSearch].location == NSNotFound
        && [cn rangeOfString:@"Toast" options:NSCaseInsensitiveSearch].location == NSNotFound) return;
    __weak UIView *wv = self;
    for (NSNumber *d in @[@0.05, @0.3, @0.8]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(d.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIView *v = wv;
            if (v && !v.hidden && MVFBScan(v, 0) && MVFBHideOn()) MVFBHideFrom(v, 0);
        });
    }
}
%end
%hook UILabel
- (void)setText:(NSString *)text {
    %orig;
    if (MVFBMatch(text) && MVFBHideOn()) MVFBHideFrom(self, 0);
}
- (void)setAttributedText:(NSAttributedString *)text {
    %orig;
    if ([text isKindOfClass:NSAttributedString.class] && MVFBMatch(text.string) && MVFBHideOn()) MVFBHideFrom(self, 0);
}
%end
%end

// phần khởi động trong app (chạy sau, xem %ctor)
static void MVAppSetup(void) {
    NSBundle *main = NSBundle.mainBundle;
    CFNotificationCenterRef dc = CFNotificationCenterGetDarwinNotifyCenter();
    MVReadKBState();
    CFNotificationCenterAddObserver(dc, NULL, MVAppNotified, CFSTR(kMVNotifyKBState), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(dc, NULL, MVAppNotified, CFSTR(kMVNotifyPaste),   NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    if (!main.bundleIdentifier) return;
    [MVKeyBar start];
    MVKBInstallInsideHooks();
    [MVKeyBar setEnabled:(gKBState & MVKBBar) != 0];
    MVKeyBar.openTab = ^(NSInteger tab) {
        [MVPanelController requestOpenTab:tab folderName:[MVKeyBar takeOpenFolder]];
        [[NSNotificationCenter defaultCenter] postNotificationName:@"MVOpenTabNow" object:nil];
        [[MVKeyboardTarget shared] _openPanel];
    };
    // FBMagic (MVFBPicker): tin được chọn từ bảng của FBMagic -> tiến trình này được phép dán
    [[NSNotificationCenter defaultCenter] addObserverForName:@"MVArmPaste" object:nil queue:NSOperationQueue.mainQueue
                                                  usingBlock:^(__unused NSNotification *n) { gPendingPaste = CFAbsoluteTimeGetCurrent(); }];
    [[NSNotificationCenter defaultCenter] addObserverForName:@"MVArmPasteMulti" object:nil queue:NSOperationQueue.mainQueue
                                                  usingBlock:^(__unused NSNotification *n) { gMultiPasteUntil = CFAbsoluteTimeGetCurrent() + 20; }];
    NSString *editName = [NSString stringWithFormat:@"%s/%@", kMVNotifyEditRequestPrefix, main.bundleIdentifier];
    CFNotificationCenterAddObserver(dc, NULL, MVEditRequested, (__bridge CFStringRef)editName, NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    NSString *showName = [NSString stringWithFormat:@"%s/%@", kMVNotifyShowPrefix, main.bundleIdentifier];
    CFNotificationCenterAddObserver(dc, NULL, MVShowRequested, (__bridge CFStringRef)showName, NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    NSString *refName = [NSString stringWithFormat:@"%s/%@", kMVNotifyRefreshedPrefix, main.bundleIdentifier];
    CFNotificationCenterAddObserver(dc, NULL, MVRefreshed, (__bridge CFStringRef)refName, NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    }

%ctor {
    NSBundle *main = NSBundle.mainBundle;
    BOOL isSB  = [main.bundleIdentifier isEqualToString:@"com.apple.springboard"];
    BOOL isApp = [main.bundlePath hasSuffix:@".app"];
    if (!isSB && !isApp) {   // daemons / extensions: chỉ màn Chia sẻ (Gửi HD) cần tweak
        if ([main.bundlePath hasSuffix:@".appex"]) {
            [MVZaloShare startInShareExtensionIfNeeded];
            [MVZaloShare installAutoPick];   // bảng chia sẻ của iOS chạy ở tiến trình riêng: tự chạm Zalo
        }
        return;
    }
    if (!isSB) [MVZaloShare installAutoPick];

    CFNotificationCenterRef dc = CFNotificationCenterGetDarwinNotifyCenter();

    %init(Keyboard);
    BOOL userApp = [main.bundlePath containsString:@"/containers/Bundle/Application/"];   // chỉ app cài từ App Store, không đụng app hệ thống / bảng Chia sẻ
    if (!isSB && userApp && MVAppWantsHiFPS()) { gMVMainCF = CFBundleGetMainBundle(); gMVMainNS = main; %init(HiFPS); }   // SpringBoard đã có sẵn 120Hz
    BOOL isFBApp = [main.bundleIdentifier isEqualToString:@"com.facebook.Facebook"];
    BOOL isMsgApp = [main.bundleIdentifier isEqualToString:@"com.facebook.Messenger"];
    if (!isSB && (isFBApp || isMsgApp)) {
        if (isFBApp) %init(FBSnack);
        NSString *sp = [NSHomeDirectory() stringByAppendingPathComponent:@"tmp/CopyHTPN/settings.plist"];
        NSDictionary *pr = [NSDictionary dictionaryWithContentsOfFile:sp][@"allPrefs"];
        if (![pr isKindOfClass:NSDictionary.class]) pr = nil;
        // Messenger: cùng kiểu chặn với Facebook (Meta thấy iOS 16 → bắt "Cập nhật ứng dụng để tiếp tục gọi điện")
        id on = pr[isMsgApp ? @"msgSpoofOS" : @"fbSpoofOS"];
        NSString *ver = [pr[@"fbSpoofVer"] isKindOfClass:NSString.class] ? [pr[@"fbSpoofVer"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] : nil;
        if (!ver.length || ![[NSScanner scannerWithString:ver] scanInt:NULL]) ver = @"18.5";
        if (!on || [on boolValue]) {
            NSOperatingSystemVersion r = NSProcessInfo.processInfo.operatingSystemVersion;   // không đụng UIKit lúc nạp
            gFBRealVer = r.patchVersion ? [NSString stringWithFormat:@"%ld.%ld.%ld", (long)r.majorVersion, (long)r.minorVersion, (long)r.patchVersion]
                                        : [NSString stringWithFormat:@"%ld.%ld", (long)r.majorVersion, (long)r.minorVersion];
            gFBSpoofVer = ver;
            gFBRealU = [gFBRealVer stringByReplacingOccurrencesOfString:@"." withString:@"_"];
            gFBSpoofU = [ver stringByReplacingOccurrencesOfString:@"." withString:@"_"];
            if (![ver isEqualToString:gFBRealVer]) %init(FBSpoof);
        }
    }
    // Trong app: KHÔNG đụng UIKit (ảnh, UIScreen, bàn phím…) lúc dyld đang nạp tweak — Facebook bản mới
    // nạp cấu hình UIKit ở luồng khác cùng lúc → kẹt khoá dyld, app treo ở màn khởi động rồi bị tắt (0x8BADF00D).
    // Chỉ cài hook ở đây, phần còn lại chạy khi vòng lặp chính của app đã chạy.
    if (!isSB) {
        dispatch_async(dispatch_get_main_queue(), ^{ MVAppSetup(); });
    } else {
        MVReadKBState();
        CFNotificationCenterAddObserver(dc, NULL, MVAppNotified, CFSTR(kMVNotifyKBState), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVAppNotified, CFSTR(kMVNotifyPaste),   NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    }
    if (isSB) {
        %init(SB);
        {   // ✨ XoalogoHTPN sửa xong ảnh → nhận về thay vào tin
            int xt;
            notify_register_dispatch("com.htpn.xoalogo/returned", &xt, dispatch_get_main_queue(), ^(int t) { [MVPhotoEnhance collectXoalogoReturns]; });
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [MVPhotoEnhance collectXoalogoReturns]; });
        }
        {   // khoá / mở khoá máy: bộ nhớ tạm và lệnh tồn đọng được xử lý lúc này -> không hiện thông báo đảo
            int lt;
            notify_register_dispatch("com.apple.springboard.lockstate", &lt, dispatch_get_main_queue(), ^(int t) {
                [MVToast muteFor:4];
                uint64_t st = 0; notify_get_state(t, &st);
                if (st == 0) gDeviceLocked = NO;   // mở khoá
            });
            // khoá máy: đóng bảng SpringBoard (bảng dự phòng) để mở khoá không còn thấy bảng
            int lc;
            notify_register_dispatch("com.apple.springboard.lockcomplete", &lc, dispatch_get_main_queue(), ^(int t) { gDeviceLocked = YES; [[MVBubbleWindow shared] closePanelQuietly]; });
        }
        [MVKeyBar start];
        MVKeyBar.openTab = ^(NSInteger tab) {
            NSString *want = [MVKeyBar takeOpenFolder];
            [MVPanelController requestOpenTab:tab folderName:want];
            if ([MVAppHost isShowing]) {                         // bảng đang mở: chỉ chuyển tab, không mở chồng
                [[NSNotificationCenter defaultCenter] postNotificationName:@"MVOpenTabNow" object:nil];
                return;
            }
            gOpenTabAt = CFAbsoluteTimeGetCurrent(); gOpenTab = tab; gOpenFolder = want;
            MVOpenPanelFromKeyboard();
            void (^again)(void) = ^{   // bảng SpringBoard dùng lại: chuyển đúng tab
                [MVPanelController requestOpenTab:tab folderName:want];
                [[NSNotificationCenter defaultCenter] postNotificationName:@"MVOpenTabNow" object:nil];
            };
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), again);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), again);
        };
        [[NSNotificationCenter defaultCenter] addObserverForName:@"MVOpenCommandSB" object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            NSString *cmd = n.object;
            NSString *c = [cmd hasPrefix:@"§HTPN:"] ? [cmd substringFromIndex:6] : [[cmd substringFromIndex:11] stringByRemovingPercentEncoding];
            NSString *head = c.lowercaseString, *folder = nil;
            NSRange sl = [c rangeOfString:@"/"];
            if (sl.location != NSNotFound) { head = [c substringToIndex:sl.location].lowercaseString; folder = [c substringFromIndex:sl.location + 1]; }
            NSInteger tab = [head hasPrefix:@"kho"] ? 2 : [head hasPrefix:@"yt"] ? 1 : 0;
            [MVPanelController requestOpenTab:tab folderName:folder];
            gOpenTabAt = CFAbsoluteTimeGetCurrent(); gOpenTab = tab; gOpenFolder = folder;
            MVOpenPanelFromKeyboard();
        }];
        [MVStore shared].actionHandler = ^(NSString *name, NSDictionary *args, NSString *appRoot, MVActionDone done) {
            if ([name isEqualToString:@"openZalo"]) { [MVKho openZaloInSpringBoard:args[@"phone"]]; return; }
            if ([name isEqualToString:@"storageStats"]) { MVStorageStats(done); return; }
            if ([name isEqualToString:@"clearPasteCache"]) {
                [[NSFileManager defaultManager] removeItemAtPath:@"/var/mobile/Library/CopyHTPN/pastejpg" error:nil];
                if (done) done(@{ @"ok": @YES });
                return;
            }
            MVPanelAction(name, args, appRoot, done);
        };
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyEditAck),    NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyEditSaved),  NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyEditCancel), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyPrefs),  NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyClear),  NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyOpenKB), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyShowAck), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyClosed), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyOpenInApp), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyCmd),    NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyOpenKhachSB), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyOpenDuyetSB), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyBackup),  NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyRestore), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyCopyVault), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyHDApp), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyDuyetApp), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyKhachApp), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyCopyVaultList), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyICloud), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyScriptImport), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyScriptDelete), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyScriptRead), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyKhachSave), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyKhachOpenFB), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyScriptSave), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyScriptAssign), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyDebugExport), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyDebugClear), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyTapAt), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyTapZalo), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    }
}
