#import "MVBubbleWindow.h"
#import "MVPanelController.h"

@interface UIWindow (MVPrivate)
- (void)_setSecure:(BOOL)secure; // allows showing above lock screen / secure contexts
@end

@implementation MVBubbleWindow {
    UIButton *_bubble;
}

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
    [_bubble setImage:[UIImage systemImageNamed:@"doc.on.clipboard"] forState:UIControlStateNormal];
    [_bubble addTarget:self action:@selector(showPanel) forControlEvents:UIControlEventTouchUpInside];
    [_bubble addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(_drag:)]];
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
        [UIView animateWithDuration:0.25 animations:^{ self->_bubble.center = CGPointMake(x, y); }];
    }
}

- (void)showPanel { [self showPanelPasting:NO]; }

- (void)showPanelPasting:(BOOL)paste {
    UIViewController *root = self.rootViewController;
    if (root.presentedViewController) return;

    MVPanelController *panel = [MVPanelController new];
    panel.pasteOnSelect = paste;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:panel];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    if (@available(iOS 15.0, *)) {
        nav.sheetPresentationController.detents = @[UISheetPresentationControllerDetent.mediumDetent,
                                                    UISheetPresentationControllerDetent.largeDetent];
        nav.sheetPresentationController.prefersGrabberVisible = YES;
        nav.sheetPresentationController.selectedDetentIdentifier = UISheetPresentationControllerDetentIdentifierLarge;
    }
    _bubble.hidden = YES;
    __weak typeof(self) ws = self;
    panel.onDismiss = ^{ __strong typeof(ws) s = ws; if (s) s->_bubble.hidden = !s->_bubbleEnabled; };
    [root presentViewController:nav animated:YES completion:nil];
}

// Only grab touches on the bubble, or anywhere while the panel is open.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (self.rootViewController.presentedViewController) return hit;
    if (hit == self || hit == self.rootViewController.view) return nil;
    return hit;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    // If the sheet was dismissed by swiping down, bring the bubble back
    if (!self.rootViewController.presentedViewController) _bubble.hidden = !_bubbleEnabled;
}

@end
