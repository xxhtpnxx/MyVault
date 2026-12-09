#import "MVToast.h"

static BOOL gOn = YES, gCopy = YES, gPaste = YES, gHaptic = YES;
static UIWindow *gWin;
static UIView *gPill;
static UIImageView *gIcon;
static UILabel *gLabel;
static NSLayoutConstraint *gWidthC, *gHeightC;
static UIView *gRow;
static NSInteger gGen;
static CFAbsoluteTime gLastPaste;

@implementation MVToast

+ (void)setEnabled:(BOOL)on copy:(BOOL)copy paste:(BOOL)paste haptic:(BOOL)haptic {
    gOn = on; gCopy = copy; gPaste = paste; gHaptic = haptic;
}


+ (void)_ensure {
    if (gWin) return;
    UIWindowScene *scene = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes)
        if ([sc isKindOfClass:UIWindowScene.class]) { scene = (UIWindowScene *)sc; break; }
    gWin = scene ? [[UIWindow alloc] initWithWindowScene:scene] : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    gWin.windowLevel = UIWindowLevelStatusBar + 200;
    gWin.userInteractionEnabled = NO;
    gWin.backgroundColor = UIColor.clearColor;
    gWin.rootViewController = [UIViewController new];
    gWin.rootViewController.view.backgroundColor = UIColor.clearColor;
    gWin.rootViewController.view.userInteractionEnabled = NO;
    gWin.hidden = YES;
    UIView *root = gWin.rootViewController.view;

    // Đúng kích thước Dynamic Island (iPhone 14 Pro / Pro Max): 126 × 37, cách mép trên 11
    gPill = [UIView new];
    gPill.translatesAutoresizingMaskIntoConstraints = NO;
    gPill.backgroundColor = UIColor.blackColor;
    gPill.layer.cornerRadius = 18.5;
    gPill.layer.cornerCurve = kCACornerCurveContinuous;
    gPill.clipsToBounds = YES;
    [root addSubview:gPill];
    gIcon = [UIImageView new];
    gIcon.translatesAutoresizingMaskIntoConstraints = NO;
    gIcon.contentMode = UIViewContentModeCenter;
    gIcon.layer.cornerRadius = 10.5;
    gIcon.clipsToBounds = YES;
    gIcon.tintColor = UIColor.whiteColor;
    gLabel = [UILabel new];
    gLabel.translatesAutoresizingMaskIntoConstraints = NO;
    gLabel.textColor = UIColor.whiteColor;
    gLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
    gLabel.textAlignment = NSTextAlignmentRight;
    gLabel.adjustsFontSizeToFitWidth = YES;
    gLabel.minimumScaleFactor = 0.7;
    [gPill addSubview:gIcon];
    [gPill addSubview:gLabel];
    gRow = [UIView new];
    CGFloat top = 11;
    gWidthC = [gPill.widthAnchor constraintEqualToConstant:126];
    gHeightC = [gPill.heightAnchor constraintEqualToConstant:37];
    [NSLayoutConstraint activateConstraints:@[
        [gPill.centerXAnchor constraintEqualToAnchor:root.centerXAnchor],
        [gPill.topAnchor constraintEqualToAnchor:root.topAnchor constant:top],
        gWidthC, gHeightC,
        [gIcon.widthAnchor constraintEqualToConstant:21], [gIcon.heightAnchor constraintEqualToConstant:21],
        // Đảo thật (126) che phần giữa: icon ở cánh trái, chữ ở cánh phải
        [gIcon.leadingAnchor constraintEqualToAnchor:gPill.leadingAnchor constant:9],
        [gIcon.centerYAnchor constraintEqualToAnchor:gPill.centerYAnchor],
        [gLabel.trailingAnchor constraintEqualToAnchor:gPill.trailingAnchor constant:-13],
        [gLabel.centerYAnchor constraintEqualToAnchor:gPill.centerYAnchor],
        [gLabel.widthAnchor constraintEqualToConstant:52],
    ]];
}

+ (void)_show:(NSString *)text symbol:(NSString *)sym color:(UIColor *)color {
    if (!gOn) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self _ensure];
        NSInteger gen = ++gGen;
        gIcon.image = [UIImage systemImageNamed:sym withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:10.5 weight:UIImageSymbolWeightBold]];
        gIcon.backgroundColor = color;
        gLabel.text = text;
        gWin.hidden = NO;
        UIView *root = gWin.rootViewController.view;
        gWidthC.constant = 126;
        gIcon.alpha = 0; gLabel.alpha = 0;
        gPill.alpha = 1;
        [root layoutIfNeeded];
        gWidthC.constant = 126 + 2 * 64;
        [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.75 initialSpringVelocity:0.6 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
            [root layoutIfNeeded];
        } completion:nil];
        [UIView animateWithDuration:0.25 delay:0.15 options:0 animations:^{
            gIcon.alpha = 1; gLabel.alpha = 1;
        } completion:nil];
        if (gHaptic) [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (gen != gGen) return;
            UIView *root2 = gWin.rootViewController.view;
            gWidthC.constant = 126;
            [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.9 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
                gIcon.alpha = 0; gLabel.alpha = 0;
                [root2 layoutIfNeeded];
            } completion:^(BOOL f) {
                if (gen == gGen) gWin.hidden = YES;
            }];
        });
    });
}

+ (void)showCopyText:(NSString *)text images:(NSUInteger)images {
    if (!gCopy) return;
    if (CFAbsoluteTimeGetCurrent() - gLastPaste < 1.2) return;     // vừa dán: không báo "đã chép" chồng lên
    if (images) [self _show:[NSString stringWithFormat:@"%lu ảnh", (unsigned long)images] symbol:@"photo.fill" color:[UIColor colorWithRed:0.85 green:0.47 blue:0.16 alpha:1]];
    else [self _show:@"Đã chép" symbol:@"doc.on.doc.fill" color:[UIColor colorWithRed:0.11 green:0.56 blue:0.49 alpha:1]];
}

+ (void)showPaste:(NSString *)text images:(NSUInteger)images {
    if (!gPaste) return;
    gLastPaste = CFAbsoluteTimeGetCurrent();
    [self _show:@"Đã dán" symbol:@"arrow.down.doc.fill" color:[UIColor colorWithRed:0.18 green:0.44 blue:0.88 alpha:1]];
}
@end
