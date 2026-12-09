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
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[gIcon, gLabel]];
    row.spacing = 6;
    row.alignment = UIStackViewAlignmentCenter;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [gPill addSubview:row];
    gRow = row;
    CGFloat top = 11;
    gWidthC = [gPill.widthAnchor constraintEqualToConstant:126];
    gHeightC = [gPill.heightAnchor constraintEqualToConstant:37];
    [NSLayoutConstraint activateConstraints:@[
        [gPill.centerXAnchor constraintEqualToAnchor:root.centerXAnchor],
        [gPill.topAnchor constraintEqualToAnchor:root.topAnchor constant:top],
        gWidthC, gHeightC,
        [gIcon.widthAnchor constraintEqualToConstant:21], [gIcon.heightAnchor constraintEqualToConstant:21],
        [row.centerXAnchor constraintEqualToAnchor:gPill.centerXAnchor],   // nằm giữa đảo
        [row.centerYAnchor constraintEqualToAnchor:gPill.centerYAnchor],
        [row.widthAnchor constraintLessThanOrEqualToAnchor:gPill.widthAnchor constant:-12],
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
        gPill.alpha = 1;
        gRow.alpha = 0;
        gRow.transform = CGAffineTransformMakeScale(0.7, 0.7);
        [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.7 initialSpringVelocity:0.8 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
            gRow.alpha = 1;
            gRow.transform = CGAffineTransformIdentity;
        } completion:nil];
        if (gHaptic) [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (gen != gGen) return;
            [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
                gRow.alpha = 0;
                gRow.transform = CGAffineTransformMakeScale(0.8, 0.8);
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
