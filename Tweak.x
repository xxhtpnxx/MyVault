#import <UIKit/UIKit.h>
#import <notify.h>
#import <objc/runtime.h>
#import "MVShared.h"
#import "MVStore.h"
#import "MVBubbleWindow.h"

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

static id MVPref(NSString *key, id fallback) {
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)kMVPrefsDomain);
    return v ? CFBridgingRelease(v) : fallback;
}

static void MVLoadPrefs(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
    BOOL enabled       = [MVPref(@"enabled", @YES) boolValue];
    BOOL showBubble    = [MVPref(@"showBubble", @YES) boolValue];
    NSInteger maxItems = [MVPref(@"maxItems", @200) integerValue];
    NSInteger kbMode   = [MVPref(@"keyboardMode", @(MVKeyboardModeReplaceMic)) integerValue];
    BOOL longPress     = [MVPref(@"longPressDictation", @YES) boolValue];
    gAutoPaste         = [MVPref(@"autoPaste", @YES) boolValue];

    MVStore *store = [MVStore shared];
    store.paused = !enabled;
    store.maxItems = MAX(10, maxItems);
    [MVBubbleWindow shared].bubbleEnabled = enabled && showBubble;

    // Publish keyboard settings to every app
    if (!gStateToken) notify_register_check(kMVNotifyKBState, &gStateToken);
    notify_set_state(gStateToken, MVEncodeKBState(enabled, (MVKeyboardMode)kbMode, longPress));
    notify_post(kMVNotifyKBState);
}

static void MVSpringBoardNotified(CFNotificationCenterRef c, void *o, CFStringRef name, const void *obj, CFDictionaryRef info) {
    NSString *n = (__bridge NSString *)name;
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([n isEqualToString:@kMVNotifyPrefs]) {
            MVLoadPrefs();
        } else if ([n isEqualToString:@kMVNotifyClear]) {
            [[MVStore shared] clearUnpinned];
        } else if ([n isEqualToString:@kMVNotifyOpenKB]) {
            if ([MVStore shared].paused) return;
            [[MVBubbleWindow shared] showPanelPasting:gAutoPaste];
        }
    });
}

%group SB

%hook SpringBoard
- (void)applicationDidFinishLaunching:(id)application {
    %orig;
    [[MVStore shared] startMonitoring];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [MVBubbleWindow shared];
        MVLoadPrefs();
    });
}
%end

%end // SB

// ============================================================================
#pragma mark - App side: keyboard button
// ============================================================================

static uint64_t       gKBState = 0;
static int            gKBToken = 0;
static CFAbsoluteTime gPendingPaste = 0;   // set when THIS process asked SpringBoard to open the panel
static const void    *kMVButtonKey = &kMVButtonKey;
static const void    *kMVMicKey    = &kMVMicKey;

static void MVReadKBState(void) {
    if (!gKBToken) notify_register_check(kMVNotifyKBState, &gKBToken);
    notify_get_state(gKBToken, &gKBState);
}

static MVKeyboardMode MVCurrentKBMode(void) {
    if (!(gKBState & MVKBPublished)) return MVKeyboardModeReplaceMic;   // SpringBoard not ready: default
    if (!(gKBState & MVKBEnabled))   return MVKeyboardModeOff;
    return (MVKeyboardMode)((gKBState >> MVKBModeShift) & 0x3);
}

static BOOL MVLongPressDictation(void) {
    return !(gKBState & MVKBPublished) || (gKBState & MVKBLongPress);
}

@interface MVKeyboardTarget : NSObject
+ (instancetype)shared;
@end

@implementation MVKeyboardTarget
+ (instancetype)shared { static id s; static dispatch_once_t o; dispatch_once(&o, ^{ s = [self new]; }); return s; }

- (void)tap:(UIButton *)sender {
    [[UIImpactFeedbackGenerator new] impactOccurred];
    gPendingPaste = CFAbsoluteTimeGetCurrent();
    notify_post(kMVNotifyOpenKB);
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

static void MVAppNotified(CFNotificationCenterRef c, void *o, CFStringRef name, const void *obj, CFDictionaryRef info) {
    NSString *n = (__bridge NSString *)name;
    dispatch_async(dispatch_get_main_queue(), ^{
        if ([n isEqualToString:@kMVNotifyKBState]) {
            MVReadKBState();
            return;
        }
        // kMVNotifyPaste: only the process that opened the panel pastes
        if (gPendingPaste == 0 || CFAbsoluteTimeGetCurrent() - gPendingPaste > 300) return;
        gPendingPaste = 0;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [[UIApplication sharedApplication] sendAction:@selector(paste:) to:nil from:nil forEvent:nil];
        });
    });
}

static void MVCollectDockButtons(UIView *v, Class cls, NSMutableArray *out) {
    for (UIView *s in v.subviews) {
        if ([s isKindOfClass:cls]) [out addObject:s];
        else MVCollectDockButtons(s, cls, out);
    }
}

%group Keyboard

// Bottom bar under the keyboard on Face ID iPhones (🌐/😀 on the left, 🎤 on the right)
%hook UIKeyboardDockView
- (void)layoutSubviews {
    %orig;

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

    if (mode == MVKeyboardModeOff) { mine.hidden = YES; return; }

    CGRect slot;
    if (mic) {
        slot = [mic convertRect:mic.bounds toView:self];
    } else if (left) {
        // Dictation turned off: mirror the globe/emoji button on the right side
        CGRect lf = [left convertRect:left.bounds toView:self];
        slot = CGRectMake(self.bounds.size.width - CGRectGetMaxX(lf), lf.origin.y, lf.size.width, lf.size.height);
    } else {
        mine.hidden = YES;
        return;
    }

    if (!mine) {
        mine = [UIButton buttonWithType:UIButtonTypeSystem];
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:21 weight:UIImageSymbolWeightRegular];
        [mine setImage:[UIImage systemImageNamed:@"doc.on.clipboard" withConfiguration:cfg] forState:UIControlStateNormal];
        [mine addTarget:[MVKeyboardTarget shared] action:@selector(tap:) forControlEvents:UIControlEventTouchUpInside];
        [mine addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:[MVKeyboardTarget shared]
                                                                                  action:@selector(longPress:)]];
        mine.accessibilityLabel = @"MyVault";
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
    mine.hidden = NO;
    [self bringSubviewToFront:mine];
}
%end

%end // Keyboard

// ============================================================================
%ctor {
    NSBundle *main = NSBundle.mainBundle;
    BOOL isSB  = [main.bundleIdentifier isEqualToString:@"com.apple.springboard"];
    BOOL isApp = [main.bundlePath hasSuffix:@".app"];
    if (!isSB && !isApp) return; // skip daemons and extensions

    CFNotificationCenterRef dc = CFNotificationCenterGetDarwinNotifyCenter();

    %init(Keyboard);
    MVReadKBState();
    CFNotificationCenterAddObserver(dc, NULL, MVAppNotified, CFSTR(kMVNotifyKBState), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(dc, NULL, MVAppNotified, CFSTR(kMVNotifyPaste),   NULL, CFNotificationSuspensionBehaviorDeliverImmediately);

    if (isSB) {
        %init(SB);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyPrefs),  NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyClear),  NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
        CFNotificationCenterAddObserver(dc, NULL, MVSpringBoardNotified, CFSTR(kMVNotifyOpenKB), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    }
}
