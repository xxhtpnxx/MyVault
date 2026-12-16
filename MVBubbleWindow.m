#import "MVBubbleWindow.h"
#import "MVPanelController.h"
#import "MVCardContainer.h"
#import <objc/message.h>

@interface UIWindow (MVPrivate)
- (void)_setSecure:(BOOL)secure; // allows showing above lock screen / secure contexts
@end

// SpringBoard decides which scene owns the keyboard. When an app is in front,
// a SpringBoard window must ask for keyboard focus or text fields get no keyboard.
static void MVRequestSpringBoardKeyboardFocus(UIWindow *window) {
    id app = UIApplication.sharedApplication;
    id coordinator = nil;
    for (NSString *name in @[@"keyboardFocusCoordinator", @"keyboardFocusController"]) {
        SEL sel = NSSelectorFromString(name);
        if ([app respondsToSelector:sel]) { coordinator = ((id (*)(id, SEL))objc_msgSend)(app, sel); break; }
    }
    if (!coordinator) {
        for (NSString *cls in @[@"SBKeyboardFocusCoordinator", @"SBKeyboardFocusController"]) {
            Class c = NSClassFromString(cls);
            if ([c respondsToSelector:NSSelectorFromString(@"sharedInstance")]) { coordinator = ((id (*)(id, SEL))objc_msgSend)(c, NSSelectorFromString(@"sharedInstance")); break; }
        }
    }
    SEL arbitrate = NSSelectorFromString(@"requestArbitrationForSBWindowScene:forReason:");
    if ([coordinator respondsToSelector:arbitrate])
        ((void (*)(id, SEL, id, id))objc_msgSend)(coordinator, arbitrate, window.windowScene, @"CopyHTPN");
    NSLog(@"[CopyHTPN] keyboard focus coordinator: %@", coordinator);
}

@implementation MVBubbleWindow {
    UIButton *_bubble;
    __weak UIWindow *_previousKeyWindow;
}

// Allow this overlay window to become key so its text fields can show the keyboard
+ (void)requestKeyboardFocusFor:(UIWindow *)window { if (window) MVRequestSpringBoardKeyboardFocus(window); }
- (BOOL)canBecomeKeyWindow { return YES; }
- (BOOL)_canBecomeKeyWindow { return YES; }

+ (instancetype)shared {
    static MVBubbleWindow *w; static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIWindowScene *scene = nil;
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
            if ([s isKindOfClass:UIWindowScene.class]) { scene = (UIWindowScene *)s; break; }
        w = scene ? [[MVBubbleWindow alloc] initWithWindowScene:scene]
                  : [[MVBubbleWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    });
    return w;
}

- (void)_mvSetup {
    self.windowLevel = UIWindowLevelAlert + 100;
    self.backgroundColor = UIColor.clearColor;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark; // CopyHTPN is always dark
    if ([self respondsToSelector:@selector(_setSecure:)]) [self _setSecure:YES];
    _bubbleEnabled = YES;

    UIViewController *root = [UIViewController new];
    root.view.backgroundColor = UIColor.clearColor;
    self.rootViewController = root;

    _bubble = [UIButton buttonWithType:UIButtonTypeSystem];
    _bubble.frame = CGRectMake(UIScreen.mainScreen.bounds.size.width - 60, 200, 48, 48);
    _bubble.backgroundColor = [UIColor.systemBlueColor colorWithAlphaComponent:0.85];
    _bubble.tintColor = UIColor.whiteColor;
    _bubble.layer.cornerRadius = 24;
    _bubble.layer.shadowOpacity = 0.25;
    _bubble.layer.shadowRadius = 6;
    _bubble.layer.shadowPath = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 48, 48)].CGPath;   // bóng đổ vẽ sẵn: không tốn khung hình
    [_bubble setImage:[UIImage systemImageNamed:@"doc.on.clipboard"] forState:UIControlStateNormal];
    [_bubble addTarget:self action:@selector(showPanel) forControlEvents:UIControlEventTouchUpInside];
    [_bubble addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(_drag:)]];
    _bubble.hidden = YES;   // chờ đọc cài đặt "Hiện bong bóng nổi" rồi mới hiện (tránh hiện thoáng qua sau respring)
    [root.view addSubview:_bubble];

    self.hidden = NO;
}

- (instancetype)initWithWindowScene:(UIWindowScene *)scene {
    if ((self = [super initWithWindowScene:scene])) [self _mvSetup];
    return self;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) [self _mvSetup];
    return self;
}

- (void)setBubbleEnabled:(BOOL)enabled {
    _bubbleEnabled = enabled;
    _bubble.hidden = !enabled || self.rootViewController.presentedViewController != nil;
}

- (void)_drag:(UIPanGestureRecognizer *)g {
    CGPoint t = [g translationInView:self];
    _bubble.center = CGPointMake(_bubble.center.x + t.x, _bubble.center.y + t.y);
    [g setTranslation:CGPointZero inView:self];
    if (g.state == UIGestureRecognizerStateEnded) {
        // snap to nearest screen edge
        CGFloat w = self.bounds.size.width;
        CGFloat x = _bubble.center.x < w / 2 ? 34 : w - 34;
        CGFloat y = MIN(MAX(_bubble.center.y, 80), self.bounds.size.height - 80);
        [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.8 initialSpringVelocity:0
                            options:UIViewAnimationOptionAllowUserInteraction animations:^{ self->_bubble.center = CGPointMake(x, y); } completion:nil];
    }
}

static MVPanelController *MVFindPanel(UIViewController *vc) {
    if (!vc) return nil;
    if ([vc isKindOfClass:MVPanelController.class]) return (MVPanelController *)vc;
    for (UIViewController *c in vc.childViewControllers) { MVPanelController *p = MVFindPanel(c); if (p) return p; }
    return MVFindPanel(vc.presentedViewController);
}

- (void)closePanelQuietly {
    MVPanelController *p = MVFindPanel(self.rootViewController.presentedViewController);
    if (p) [p closePanel];
}

- (void)showPanel {
    if (self.canOpen && !self.canOpen()) return;
    if (self.openInApp && self.openInApp()) return;      // ưu tiên bảng trong app: gõ được bằng bàn phím iOS
    [self showPanelPasting:NO];
}

- (void)showPanelPasting:(BOOL)paste {
    UIViewController *root = self.rootViewController;
    UIViewController *old = root.presentedViewController;
    if (old && (old.isBeingDismissed || old.view.hidden || !old.view.window)) {   // bảng cũ đóng dở: bỏ hẳn rồi mở bảng mới
        [root dismissViewControllerAnimated:NO completion:nil];
        old = nil;
    }
    if (old) return;

    MVPanelController *panel = [MVPanelController new];
    panel.pasteOnSelect = paste;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:panel];
    MVCardContainer *card = [[MVCardContainer alloc] initWithContent:nav];
    __weak MVPanelController *wp = panel;
    card.onRequestClose = ^{ [wp closePanel]; };
    _bubble.hidden = YES;
    __weak typeof(self) ws = self;
    panel.onDismiss = ^{
        __strong typeof(ws) s = ws;
        if (!s) return;
        s->_bubble.hidden = !s->_bubbleEnabled;
        [s _giveBackKeyWindow];
    };

    // Take key window + keyboard focus while the panel is open
    UIWindow *prev = nil;
    for (UIWindow *w in self.windowScene.windows) if (w.isKeyWindow && w != self) prev = w;
    _previousKeyWindow = prev;
    [self makeKeyWindow];
    MVRequestSpringBoardKeyboardFocus(self);

    [root presentViewController:card animated:NO completion:nil];
}

- (void)_giveBackKeyWindow {
    if (!self.isKeyWindow) return;
    UIWindow *prev = _previousKeyWindow;
    if (prev && !prev.hidden) [prev makeKeyWindow];
    else [self resignKeyWindow];
}

// Only grab touches on the bubble, or anywhere while the panel is open.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIViewController *pv = self.rootViewController.presentedViewController;
    if (pv && (pv.isBeingDismissed || pv.view.hidden || !pv.view.window)) return nil;   // bảng đã đóng: không chặn chạm của màn hình chính
    UIView *hit = [super hitTest:point withEvent:event];
    if (pv) return hit;
    if (hit == self || hit == self.rootViewController.view) return nil;
    return hit;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    // If the sheet was dismissed by swiping down, bring the bubble back
    if (!self.rootViewController.presentedViewController) {
        _bubble.hidden = !_bubbleEnabled;
        [self _giveBackKeyWindow]; // sheet was swiped away
    }
}

@end
