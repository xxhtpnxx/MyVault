#import "MVAppHost.h"
#import "MVStore.h"
#import "MVShared.h"
#import "MVPanelController.h"
#import "MVItemCell.h"
#import "MVCardContainer.h"
#import <notify.h>

static UIWindow *gHostWindow;
static __weak UIWindow *gPreviousKey;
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

@implementation MVAppHost

+ (BOOL)isShowing { return gHostWindow != nil; }

+ (NSString *)_root { return [NSHomeDirectory() stringByAppendingPathComponent:@"tmp/" kMVClientDirName]; }

+ (void)_applySettings {
    NSDictionary *s = [NSDictionary dictionaryWithContentsOfFile:[[self _root] stringByAppendingPathComponent:@"settings.plist"]];
    if (s[@"fontSize"])    [MVItemCell setFontSize:[s[@"fontSize"] doubleValue]];
    if (s[@"titleFontSize"]) [MVItemCell setTitleFontSize:[s[@"titleFontSize"] doubleValue]];
    if (s[@"titleHeight"])   [MVItemCell setTitleHeight:[s[@"titleHeight"] doubleValue]];
    if (s[@"titleOpacity"])  [MVItemCell setTitleOpacity:[s[@"titleOpacity"] doubleValue]];
    if (s[@"thumbHeight"]) [MVItemCell setThumbnailHeight:[s[@"thumbHeight"] doubleValue]];
    if (s[@"showNumbers"]) [MVItemCell setShowNumbers:[s[@"showNumbers"] boolValue]];
    if (s[@"sidebarWidth"])[MVPanelController setSidebarWidth:[s[@"sidebarWidth"] doubleValue]];
    if (s[@"sidebarRowHeight"]) [MVPanelController setSidebarRowHeight:[s[@"sidebarRowHeight"] doubleValue]];
    if (s[@"hideFavoritesInHistory"]) [MVPanelController setHideFavoritesInHistory:[s[@"hideFavoritesInHistory"] boolValue]];
    if (s[@"heightRatio"]) [MVCardContainer setHeightRatio:[s[@"heightRatio"] doubleValue]];
    [MVPanelController setLockPIN:s[@"lockPIN"]];
}

+ (BOOL)_autoPaste {
    NSDictionary *s = [NSDictionary dictionaryWithContentsOfFile:[[self _root] stringByAppendingPathComponent:@"settings.plist"]];
    return s[@"autoPaste"] ? [s[@"autoPaste"] boolValue] : YES;
}

+ (BOOL)canShowInstantly {
    return [[NSFileManager defaultManager] fileExistsAtPath:[[self _root] stringByAppendingPathComponent:@"snapshot.plist"]];
}

+ (void)snapshotRefreshed {
    MVStore *store = [MVStore shared];
    if (!store.isClient) return;
    [self _applySettings];
    [store reloadFromSnapshotIfChanged];   // the open panel updates through the store notification
}

+ (void)show {
    if (gHostWindow) return;

    MVStore *store = [MVStore shared];
    if (!store.isClient) [MVStore enterClientModeWithRoot:[self _root]];
    else [store reloadFromSnapshotIfChanged];
    [self _applySettings];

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
    gHostWindow.windowLevel = UIWindowLevelAlert + 1;
    gHostWindow.backgroundColor = UIColor.clearColor;
    gHostWindow.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    UIViewController *root = [UIViewController new];
    root.view.backgroundColor = UIColor.clearColor;
    gHostWindow.rootViewController = root;
    [gHostWindow makeKeyAndVisible];

    MVPanelController *panel = [MVPanelController new];
    panel.pasteOnSelect = [self _autoPaste];
    panel.onDismiss = ^{ [MVAppHost _cleanup]; };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:panel];
    MVCardContainer *card = [[MVCardContainer alloc] initWithContent:nav];
    __weak MVPanelController *wp = panel;
    card.onRequestClose = ^{ [wp closePanel]; };
    [root presentViewController:card animated:NO completion:nil];

    notify_post(kMVNotifyShowAck);
}

+ (void)_cleanup {
    if (!gHostWindow) return;
    gHostWindow.hidden = YES;
    gHostWindow = nil;
    [gPreviousKey makeKeyWindow];
    UIResponder *r = gSavedResponder;
    if (r && !r.isFirstResponder && [r canBecomeFirstResponder]) [r becomeFirstResponder];
    notify_post(kMVNotifyClosed);
}

@end

