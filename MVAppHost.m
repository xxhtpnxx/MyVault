#import "MVAppHost.h"
#import "MVStore.h"
#import "MVShared.h"
#import "MVPanelController.h"
#import "MVItemCell.h"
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

@interface MVAppHostDelegate : NSObject <UIAdaptivePresentationControllerDelegate>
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
    if (s[@"thumbHeight"]) [MVItemCell setThumbnailHeight:[s[@"thumbHeight"] doubleValue]];
    if (s[@"showNumbers"]) [MVItemCell setShowNumbers:[s[@"showNumbers"] boolValue]];
    if (s[@"sidebarWidth"])[MVPanelController setSidebarWidth:[s[@"sidebarWidth"] doubleValue]];
}

+ (BOOL)_autoPaste {
    NSDictionary *s = [NSDictionary dictionaryWithContentsOfFile:[[self _root] stringByAppendingPathComponent:@"settings.plist"]];
    return s[@"autoPaste"] ? [s[@"autoPaste"] boolValue] : YES;
}

+ (void)show {
    if (gHostWindow) return;

    MVStore *store = [MVStore shared];
    if (!store.isClient) [MVStore enterClientModeWithRoot:[self _root]];
    else [store reloadFromSnapshot];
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
    UIViewController *root = [UIViewController new];
    root.view.backgroundColor = UIColor.clearColor;
    gHostWindow.rootViewController = root;
    [gHostWindow makeKeyAndVisible];

    MVPanelController *panel = [MVPanelController new];
    panel.pasteOnSelect = [self _autoPaste];
    panel.onDismiss = ^{ [MVAppHost _cleanup]; };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:panel];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    if (@available(iOS 15.0, *)) {
        nav.sheetPresentationController.detents = @[UISheetPresentationControllerDetent.mediumDetent,
                                                    UISheetPresentationControllerDetent.largeDetent];
        nav.sheetPresentationController.prefersGrabberVisible = YES;
        nav.sheetPresentationController.selectedDetentIdentifier = UISheetPresentationControllerDetentIdentifierLarge;
    }
    static MVAppHostDelegate *delegate;
    if (!delegate) delegate = [MVAppHostDelegate new];
    nav.presentationController.delegate = delegate; // swipe-down dismiss
    [root presentViewController:nav animated:YES completion:nil];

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

@implementation MVAppHostDelegate
- (void)presentationControllerDidDismiss:(UIPresentationController *)pc { [MVAppHost _cleanup]; }
@end
