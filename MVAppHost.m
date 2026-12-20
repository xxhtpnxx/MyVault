#import <objc/message.h>
#import "MVAppHost.h"
#import "MVKeyBar.h"
#import "MVCompactCard.h"
#import "MVStore.h"
#import "MVShared.h"
#import "MVPanelController.h"
#import "MVKho.h"
#import "MVItemCell.h"
#import "MVAutoSort.h"
#import "MVKhach.h"
#import "MVDuyet.h"
#import "MVCardContainer.h"
#import <notify.h>
#import <dlfcn.h>

static UIWindow *gHostWindow;
static __weak UIWindow *gPreviousKey;
static __weak MVPanelController *gPanel;
static __weak UIResponder *gSavedResponder;   // the text field the user was typing in

@interface UIResponder (MVCapture)
- (void)mv_captureFirstResponder:(id)sender;
@end
@implementation UIResponder (MVCapture)
- (void)mv_captureFirstResponder:(id)sender { gSavedResponder = self; }
@end

@interface MVAppHost ()
+ (void)_cleanup;
@end

// Photos is loaded only when needed (this code runs inside every app)
@interface NSObject (MVPhotos)
+ (instancetype)sharedPhotoLibrary;
+ (NSInteger)authorizationStatusForAccessLevel:(NSInteger)level;
+ (void)requestAuthorizationForAccessLevel:(NSInteger)level handler:(void (^)(NSInteger))handler;
- (void)performChanges:(dispatch_block_t)changes completionHandler:(void (^)(BOOL, NSError *))done;
+ (id)creationRequestForAssetFromImageAtFileURL:(NSURL *)url;
- (void)setCreationDate:(NSDate *)date;
@end

static void MVToast(NSString *text) {
    UIWindow *w = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes)
        if ([sc isKindOfClass:UIWindowScene.class])
            for (UIWindow *x in ((UIWindowScene *)sc).windows) if (x.isKeyWindow) w = x;
    if (!w) return;
    UILabel *l = [UILabel new];
    l.text = text;
    l.numberOfLines = 0;
    l.textAlignment = NSTextAlignmentCenter;
    l.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    l.textColor = UIColor.whiteColor;
    l.backgroundColor = [UIColor colorWithWhite:0.12 alpha:0.92];
    l.layer.cornerRadius = 14;
    l.clipsToBounds = YES;
    CGSize sz = [l sizeThatFits:CGSizeMake(w.bounds.size.width - 80, 200)];
    l.frame = CGRectMake(0, 0, sz.width + 28, sz.height + 18);
    l.center = CGPointMake(CGRectGetMidX(w.bounds), w.safeAreaInsets.top + 60);
    l.alpha = 0;
    [w addSubview:l];
    [UIView animateWithDuration:0.15 animations:^{ l.alpha = 1; }];
    [UIView animateWithDuration:0.3 delay:2.5 options:0 animations:^{ l.alpha = 0; } completion:^(BOOL f) { [l removeFromSuperview]; }];
}


// Cửa sổ bàn phím của app (bàn phím + thanh phía trên): ẩn tạm khi bảng mở đè lên
static NSMapTable<UIWindow *, NSNumber *> *gKBHidden;
static NSArray<UIWindow *> *MVAllWindows(void) {
    NSMutableOrderedSet *o = [NSMutableOrderedSet orderedSet];
    SEL sel = NSSelectorFromString(@"allWindowsIncludingInternalWindows:onlyVisibleWindows:");
    if ([UIWindow respondsToSelector:sel]) {
        NSArray *a = ((NSArray *(*)(id, SEL, BOOL, BOOL))objc_msgSend)(UIWindow.class, sel, YES, NO);
        if ([a isKindOfClass:NSArray.class]) [o addObjectsFromArray:a];
    }
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes)
        if ([sc isKindOfClass:UIWindowScene.class]) [o addObjectsFromArray:((UIWindowScene *)sc).windows];
    return o.array;
}
static BOOL MVIsKeyboardWindow(UIWindow *w) {
    NSString *n = NSStringFromClass(w.class);
    return [n containsString:@"Keyboard"] || [n containsString:@"TextEffects"];
}
static void MVHideKeyboardWindows(BOOL hide) {
    if (hide) {
        if (!gKBHidden) gKBHidden = [NSMapTable weakToStrongObjectsMapTable];
        for (UIWindow *w in MVAllWindows()) {
            if (w == gHostWindow || !MVIsKeyboardWindow(w) || [gKBHidden objectForKey:w]) continue;
            [gKBHidden setObject:@(w.alpha) forKey:w];
            w.alpha = 0;
        }
    } else {
        for (UIWindow *w in gKBHidden.keyEnumerator.allObjects) w.alpha = [[gKBHidden objectForKey:w] doubleValue] ?: 1;
        [gKBHidden removeAllObjects];
    }
}

@implementation MVAppHost

+ (void)saveOutgoingPhotos {
    NSString *out = [[self _root] stringByAppendingPathComponent:@"out"];
    NSString *readyPath = [out stringByAppendingPathComponent:@"ready.plist"];
    NSDictionary *ready = [NSDictionary dictionaryWithContentsOfFile:readyPath];
    if (!ready) return;
    [[NSFileManager defaultManager] removeItemAtPath:readyPath error:nil];   // once
    NSDate *at = ready[@"at"];
    NSArray *files = ready[@"files"];
    if (!files.count || ([at isKindOfClass:NSDate.class] && -[at timeIntervalSinceNow] > 60)) return;

    dlopen("/System/Library/Frameworks/Photos.framework/Photos", RTLD_LAZY);
    Class lib = NSClassFromString(@"PHPhotoLibrary");
    Class req = NSClassFromString(@"PHAssetChangeRequest");
    if (!lib || !req) { MVToast(@"Không lưu được ảnh (thiếu Photos)"); return; }

    void (^save)(void) = ^{
        NSDate *base = [NSDate date];
        [[lib sharedPhotoLibrary] performChanges:^{
            for (NSUInteger k = 0; k < files.count; k++) {
                id r = [req creationRequestForAssetFromImageAtFileURL:[NSURL fileURLWithPath:[out stringByAppendingPathComponent:files[k]]]];
                // first photo = newest, so it shows first in the photo picker
                if ([r respondsToSelector:@selector(setCreationDate:)]) [r setCreationDate:[base dateByAddingTimeInterval:-(NSTimeInterval)k]];
            }
        } completionHandler:^(BOOL ok, NSError *e) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [[NSFileManager defaultManager] removeItemAtPath:out error:nil];
                if (ok) {
                    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
                    MVToast([NSString stringWithFormat:@"📷 Đã lưu %lu ảnh vào Thư viện\nBấm Ảnh/Video để chọn (ảnh đầu tiên ở trên cùng)", (unsigned long)files.count]);
                } else {
                    MVToast(@"Không lưu được ảnh. Cho phép app truy cập Ảnh trong Cài đặt.");
                }
            });
        }];
    };
    NSInteger st = [lib authorizationStatusForAccessLevel:1];   // add-only
    if (st == 0) [lib requestAuthorizationForAccessLevel:1 handler:^(NSInteger s2) { if (s2 == 3 || s2 == 4) save(); }];
    else save();
}

+ (BOOL)isShowing { return gHostWindow != nil; }

+ (void)reapplySettings { [self _applySettings]; }

+ (NSString *)_root { return [MVClientHome() stringByAppendingPathComponent:@"tmp/" kMVClientDirName]; }

+ (void)_applySettings {
    NSDictionary *s = [NSDictionary dictionaryWithContentsOfFile:[[self _root] stringByAppendingPathComponent:@"settings.plist"]];
    NSNumber *searchAt = s[@"startSearchAt"];               // bảng SpringBoard vừa chuyển vào để tìm kiếm
    if ([searchAt isKindOfClass:NSNumber.class] && CFAbsoluteTimeGetCurrent() - searchAt.doubleValue < 4)
        [MVPanelController requestStartSearchTab:[s[@"startTab"] integerValue] folder:s[@"startFolder"]];
    NSNumber *openAt = s[@"openTabAt"];                     // nút script (chạy ngoài app) muốn mở 1 tab
    static double lastOpenAt;
    if ([openAt isKindOfClass:NSNumber.class] && openAt.doubleValue != lastOpenAt && CFAbsoluteTimeGetCurrent() - openAt.doubleValue < 5) {
        lastOpenAt = openAt.doubleValue;
        NSString *fn = [s[@"openFolder"] isKindOfClass:NSString.class] && [s[@"openFolder"] length] ? s[@"openFolder"] : nil;
        [MVPanelController requestOpenTab:[s[@"openTab"] integerValue] folderName:fn];
        [[NSNotificationCenter defaultCenter] postNotificationName:@"MVOpenTabNow" object:nil];
    }
    if (s[@"fontSize"])    [MVItemCell setFontSize:[s[@"fontSize"] doubleValue]];
    if (s[@"titleFontSize"]) [MVItemCell setTitleFontSize:[s[@"titleFontSize"] doubleValue]];
    if (s[@"fontSizeFav"]) [MVItemCell setFontSize:[s[@"fontSizeFav"] doubleValue] favorites:YES];
    if (s[@"titleFontSizeFav"]) [MVItemCell setTitleFontSize:[s[@"titleFontSizeFav"] doubleValue] favorites:YES];
    if (s[@"titleHeight"])   [MVItemCell setTitleHeight:[s[@"titleHeight"] doubleValue]];
    if (s[@"titleOpacity"])  [MVItemCell setTitleOpacity:[s[@"titleOpacity"] doubleValue]];
    if (s[@"thumbHeight"]) [MVItemCell setThumbnailHeight:[s[@"thumbHeight"] doubleValue]];
    if (s[@"gridCellSize"]) [MVItemCell setGridCellSize:[s[@"gridCellSize"] doubleValue]];
    if (s[@"titleStyleHist"]) [MVItemCell setTitleStyle:[s[@"titleStyleHist"] integerValue] favorites:NO];
    if (s[@"titleStyleFav"]) [MVItemCell setTitleStyle:[s[@"titleStyleFav"] integerValue] favorites:YES];
    if (s[@"autoSortMin"]) [MVAutoSort setAutoEnabled:NO threshold:[s[@"autoSortMin"] integerValue]];
    if (s[@"gridSide"]) [MVItemCell setGridPosition:[s[@"gridSide"] integerValue] favorites:NO];
    if (s[@"gridSideFav"] ?: s[@"gridSide"]) [MVItemCell setGridPosition:[(s[@"gridSideFav"] ?: s[@"gridSide"]) integerValue] favorites:YES];
    for (int fav = 0; fav < 2; fav++) {
        NSString *k = fav ? @"fav" : @"hist";
        id c = s[[k stringByAppendingString:@"PhotoCount"]], h = s[[k stringByAppendingString:@"PhotoH"]], w = s[[k stringByAppendingString:@"PhotoW"]];
        if (c || h || w) [MVItemCell setPhotoCount:(c ? [c integerValue] : (fav ? 3 : 4)) height:(h ? [h doubleValue] : 64)
                                             width:(w ? [w doubleValue] : 66) favorites:fav];
    }
    if (s[@"showNumbers"]) [MVItemCell setShowNumbers:[s[@"showNumbers"] boolValue]];
    if (s[@"sidebarWidth"])[MVPanelController setSidebarWidth:[s[@"sidebarWidth"] doubleValue]];
    if (s[@"sidebarRowHeight"]) [MVPanelController setSidebarRowHeight:[s[@"sidebarRowHeight"] doubleValue]];
    if (s[@"sidebarAlign"]) [MVPanelController setSidebarTextAlignment:[s[@"sidebarAlign"] integerValue]];
    if (s[@"theme"]) gMVTheme = [s[@"theme"] intValue];
    NSDictionary *allP = [s[@"allPrefs"] isKindOfClass:NSDictionary.class] ? s[@"allPrefs"] : nil;
    for (int k = 0; k < MV_COLOR_ROLES; k++) { NSString *ck = MVCustomColorKeys()[k]; gMVCustomColor[k] = MVParseHexColor(s[ck] ?: allP[ck]); }
    gMVCompactUI = allP[@"compactUI"] ? [allP[@"compactUI"] boolValue] : YES;
    MVApplyCompactPrefs(^id(NSString *k) { return s[k] ?: allP[k]; });
    [MVCompactCard setChipFont:[allP[@"ccChipFont"] doubleValue] actionHeight:[allP[@"ccActHeight"] doubleValue]
                      iconSize:[allP[@"ccIconSize"] doubleValue] thumbSize:[allP[@"ccThumbSize"] doubleValue]];   // 0 = giữ mặc định
    if (s[@"metaStyle"]) [MVItemCell setMetaStyle:[s[@"metaStyle"] integerValue]];
    if (s[@"contentLines"]) [MVItemCell setContentLines:[s[@"contentLines"] integerValue]];
    if (s[@"khoOwners"]) [MVKho setOwners:s[@"khoOwners"]];
    if (s[@"folderKeywords"]) [MVAutoSort setFolderKeywords:s[@"folderKeywords"]];
    if ([s[@"allPrefs"] isKindOfClass:NSDictionary.class] && s[@"allPrefs"][@"khachBook"]) [MVKhach setBook:s[@"allPrefs"][@"khachBook"]];
    if ([s[@"allPrefs"] isKindOfClass:NSDictionary.class] && s[@"allPrefs"][@"duyetBook"]) [MVDuyet setBook:s[@"allPrefs"][@"duyetBook"]];
    if ([s[@"allPrefs"] isKindOfClass:NSDictionary.class] && s[@"allPrefs"][@"duyetBank"]) [MVDuyet setBank:s[@"allPrefs"][@"duyetBank"]];
    if (s[@"autoPair"]) [MVPanelController setAutoPair:[s[@"autoPair"] boolValue]];
    if (s[@"pairAllFolders"]) [MVPanelController setPairAllFolders:[s[@"pairAllFolders"] boolValue] picked:s[@"pairFolders"]];
    if (s[@"hideFavoritesInHistory"]) [MVPanelController setHideFavoritesInHistory:[s[@"hideFavoritesInHistory"] boolValue]];
    if (s[@"hideMergedInHistory"]) [MVPanelController setHideMergedInHistory:[s[@"hideMergedInHistory"] boolValue]];
    if (s[@"heightRatio"]) [MVCardContainer setHeightRatio:[s[@"heightRatio"] doubleValue]];
    [MVPanelController setLockPIN:s[@"lockPIN"]];
}

+ (BOOL)_autoPaste {
    NSDictionary *s = [NSDictionary dictionaryWithContentsOfFile:[[self _root] stringByAppendingPathComponent:@"settings.plist"]];
    return s[@"autoPaste"] ? [s[@"autoPaste"] boolValue] : YES;
}

+ (void)prepareScripts {
    if ([MVStore shared].isClient) return;
    if (![[NSFileManager defaultManager] fileExistsAtPath:[[self _root] stringByAppendingPathComponent:@"snapshot.plist"]]) return;
    [MVStore enterClientModeWithRoot:[self _root]];
}

+ (BOOL)canShowInstantly {
    return [[NSFileManager defaultManager] fileExistsAtPath:[[self _root] stringByAppendingPathComponent:@"snapshot.plist"]];
}

+ (void)snapshotRefreshed {
    MVStore *store = [MVStore shared];
    if (!store.isClient) return;
    [self _applySettings];
    if (!gHostWindow) { [store preloadSnapshot]; return; }   // bảng chưa mở: đọc sẵn ở luồng nền
    [store reloadFromSnapshotIfChanged];   // the open panel updates through the store notification
}

+ (void)show {
    if (gHostWindow) return;
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;   // SpringBoard dùng bảng riêng
    [MVStore log:@"show (instant=%d)", (int)[MVStore shared].isClient];

    CFAbsoluteTime tShow = CFAbsoluteTimeGetCurrent();
    MVStore *store = [MVStore shared];
    if (!store.isClient) [MVStore enterClientModeWithRoot:[self _root]];
    else [store reloadFromSnapshotIfChanged];
    [self _applySettings];
    double msData = (CFAbsoluteTimeGetCurrent() - tShow) * 1000;

    // Remember where the user was typing so we can paste back into it
    gSavedResponder = nil;
    [[UIApplication sharedApplication] sendAction:@selector(mv_captureFirstResponder:) to:nil from:nil forEvent:nil];

    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        if (s.activationState == UISceneActivationStateForegroundActive) { scene = (UIWindowScene *)s; break; }
        if (!scene) scene = (UIWindowScene *)s;
    }
    gPreviousKey = nil;
    for (UIWindow *w in scene.windows) if (w.isKeyWindow) gPreviousKey = w;

    gHostWindow = scene ? [[UIWindow alloc] initWithWindowScene:scene] : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    // Đè lên bàn phím (như CopyVault): cửa sổ cao hơn bàn phím và KHÔNG thành cửa sổ chính,
    // nên ô đang gõ của app giữ bàn phím, không bị hạ xuống rồi hiện lại (nhanh, không giật)
    gHostWindow.windowLevel = 10000001;
    gHostWindow.backgroundColor = UIColor.clearColor;
    gHostWindow.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    UIViewController *root = [UIViewController new];
    root.view.backgroundColor = UIColor.clearColor;
    gHostWindow.rootViewController = root;
    gHostWindow.hidden = NO;

    MVPanelController *panel = [MVPanelController new];
    NSDictionary *st = [NSDictionary dictionaryWithContentsOfFile:[[self _root] stringByAppendingPathComponent:@"settings.plist"]];
    NSNumber *copyOnly = st[@"copyOnlyAt"];             // mở từ bong bóng: chọn tin chỉ chép, không dán
    BOOL fromBubble = [copyOnly isKindOfClass:NSNumber.class] && CFAbsoluteTimeGetCurrent() - copyOnly.doubleValue < 4;
    panel.pasteOnSelect = fromBubble ? NO : [self _autoPaste];
    panel.onDismiss = ^{ [MVAppHost _cleanup]; };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:panel];
    MVCardContainer *card = [[MVCardContainer alloc] initWithContent:nav];
    __weak MVPanelController *wp = panel;
    gPanel = panel;
    card.onRequestClose = ^{ [wp closePanel]; };
    card.instant = YES;
    card.onWillHide = ^{ MVHideKeyboardWindows(NO); };
    // bàn phím ẩn đúng lúc bảng đã vẽ xong (cùng một khung hình): không thấy khoảng trắng nháy
    [root presentViewController:card animated:NO completion:^{
        [MVStore log:@"mở bảng: dữ liệu %.0f ms · tổng %.0f ms", msData, (CFAbsoluteTimeGetCurrent() - tShow) * 1000];
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        MVHideKeyboardWindows(YES);
        [CATransaction commit];
    }];

    notify_post(kMVNotifyShowAck);
}

// Một ô gõ trong bảng (tìm kiếm, sửa tin…) sắp nhận bàn phím: hạ bảng xuống dưới bàn phím
// và cho cửa sổ bảng thành cửa sổ chính để gõ được
+ (void)prepareKeyFor:(UIResponder *)r {
    if (!gHostWindow || ![r isKindOfClass:UIView.class] || ((UIView *)r).window != gHostWindow) return;
    MVHideKeyboardWindows(NO);
    gHostWindow.windowLevel = UIWindowLevelAlert + 1;
    if (!gHostWindow.isKeyWindow) [gHostWindow makeKeyWindow];
}

// Mở sẵn dữ liệu (snapshot) lúc bàn phím vừa hiện, để bấm mở bảng là hiện ngay
+ (void)warmUp {
    if (gHostWindow) return;
    if ([MVStore shared].isClient) { [[MVStore shared] preloadSnapshot]; return; }
    if (![self canShowInstantly]) return;
    [MVStore enterClientModeWithRoot:[self _root]];
    [self _applySettings];
}

// Khoá máy / app xuống nền: tắt bảng ngay (không đợi hiệu ứng), mở khoá không còn thấy bảng
+ (void)forceClose:(NSString *)why {
    if (!gHostWindow) return;
    [MVStore log:@"force close (%@)", why];
    gHostWindow.hidden = YES;                 // biến mất ngay, kể cả khi đang có hộp thoại / menu đè lên
    MVPanelController *p = gPanel;
    if (p) [p closePanel];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (gHostWindow && gHostWindow.hidden) [MVAppHost _cleanup];   // đóng chưa xong (app ở nền) → dọn luôn
    });
}

+ (void)load {
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:NSOperationQueue.mainQueue
                                                      usingBlock:^(__unused NSNotification *n) { [MVAppHost forceClose:@"background"]; }];
        int tok = 0;
        notify_register_dispatch("com.apple.springboard.lockcomplete", &tok, dispatch_get_main_queue(), ^(__unused int t) { [MVAppHost forceClose:@"lock"]; });
        // phòng hờ: quay lại app mà bảng vẫn còn (đã bị ẩn khi khoá) → dọn
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationWillEnterForegroundNotification object:nil queue:NSOperationQueue.mainQueue
                                                      usingBlock:^(__unused NSNotification *n) { if (gHostWindow && gHostWindow.hidden) [MVAppHost _cleanup]; }];
        // phòng hờ: bảng đã đóng mà cửa sổ bàn phím / thanh phía trên còn bị ẩn -> hiện lại
        [[NSNotificationCenter defaultCenter] addObserverForName:UIKeyboardWillShowNotification object:nil queue:NSOperationQueue.mainQueue
                                                      usingBlock:^(__unused NSNotification *n) {
            if (gHostWindow) return;
            MVHideKeyboardWindows(NO);
            for (UIWindow *w in MVAllWindows()) if (MVIsKeyboardWindow(w) && w.alpha < 0.01) w.alpha = 1;
        }];
        [[NSNotificationCenter defaultCenter] addObserverForName:UIKeyboardDidShowNotification object:nil queue:NSOperationQueue.mainQueue
                                                      usingBlock:^(__unused NSNotification *n) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [MVAppHost warmUp]; [MVKeyBar warmScripts]; });
        }];
    });
}

+ (void)_cleanup {
    if (!gHostWindow) return;
    gHostWindow.hidden = YES;
    gHostWindow = nil;
    MVHideKeyboardWindows(NO);
    [gPreviousKey makeKeyWindow];
    UIResponder *r = gSavedResponder;
    if (r && !r.isFirstResponder && [r canBecomeFirstResponder]) [r becomeFirstResponder];
    notify_post(kMVNotifyClosed);
    [[NSNotificationCenter defaultCenter] postNotificationName:@"MVAppHostDidClose" object:nil];   // bảng câu mẫu đang sửa: gắn lại bàn phím
}

@end

