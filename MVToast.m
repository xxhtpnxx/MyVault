#import "MVToast.h"

static BOOL gOn = YES, gCopy = YES, gPaste = YES, gHaptic = YES;
static UIWindow *gWin;
static UIView *gPill;
static UIImageView *gIcon;
static UILabel *gLabel;
static NSLayoutConstraint *gWidthC, *gHeightC;
static NSInteger gGen;
static CFAbsoluteTime gLastPaste;

@implementation MVToast

+ (void)setEnabled:(BOOL)on copy:(BOOL)copy paste:(BOOL)paste haptic:(BOOL)haptic {
    gOn = on; gCopy = copy; gPaste = paste; gHaptic = haptic;
}

static NSString *MVToastPreview(NSString *t) {
    t = [[t ?: @"" componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] componentsJoinedByString:@" "];
    t = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    return t.length > 22 ? [[t substringToIndex:21] stringByAppendingString:@"…"] : t;
}

+ (void)_ensure {
    if (gWin) return;
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class]) { scene = (UIWindowScene *)s; break; }
    gWin = scene ? [[UIWindow alloc] initWithWindowScene:scene] : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    gWin.windowLevel = UIWindowLevelStatusBar + 200;
    gWin.userInteractionEnabled = NO;
    gWin.backgroundColor = UIColor.clearColor;
    gWin.rootViewController = [UIViewController new];
    gWin.rootViewController.view.backgroundColor = UIColor.clearColor;
    gWin.rootViewController.view.userInteractionEnabled = NO;
    gWin.hidden = YES;
    UIView *root = gWin.rootViewController.view;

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
    gIcon.layer.cornerRadius = 11;
    gIcon.clipsToBounds = YES;
    gIcon.tintColor = UIColor.whiteColor;
    gLabel = [UILabel new];
    gLabel.translatesAutoresizingMaskIntoConstraints = NO;
    gLabel.textColor = UIColor.whiteColor;
    gLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    gLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    [gPill addSubview:gIcon];
    [gPill addSubview:gLabel];
    CGFloat top = 11;                                       // Dynamic Island (iPhone 14 Pro / Pro Max)
    if (UIApplication.sharedApplication.windows.firstObject.safeAreaInsets.top < 50) top = 6;
    gWidthC = [gPill.widthAnchor constraintEqualToConstant:126];
    [NSLayoutConstraint activateConstraints:@[
        [gPill.centerXAnchor constraintEqualToAnchor:root.centerXAnchor],
        [gPill.topAnchor constraintEqualToAnchor:root.topAnchor constant:top],
        (gHeightC = [gPill.heightAnchor constraintEqualToConstant:37]),
        gWidthC,
        [gIcon.leadingAnchor constraintEqualToAnchor:gPill.leadingAnchor constant:9],
        [gIcon.centerYAnchor constraintEqualToAnchor:gPill.bottomAnchor constant:-19],   // nội dung nằm dưới camera
        [gIcon.widthAnchor constraintEqualToConstant:22], [gIcon.heightAnchor constraintEqualToConstant:22],
        [gLabel.leadingAnchor constraintEqualToAnchor:gIcon.trailingAnchor constant:8],
        [gLabel.trailingAnchor constraintEqualToAnchor:gPill.trailingAnchor constant:-14],
        [gLabel.centerYAnchor constraintEqualToAnchor:gIcon.centerYAnchor],
    ]];
}

+ (void)_show:(NSString *)text symbol:(NSString *)sym color:(UIColor *)color {
    if (!gOn) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self _ensure];
        NSInteger gen = ++gGen;
        gIcon.image = [UIImage systemImageNamed:sym withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:11 weight:UIImageSymbolWeightBold]];
        gIcon.backgroundColor = color;
        gLabel.text = text;
        CGFloat w = MIN(MAX(ceil([text sizeWithAttributes:@{ NSFontAttributeName: gLabel.font }].width) + 9 + 22 + 8 + 16, 190), UIScreen.mainScreen.bounds.size.width - 30);
        UIView *root = gWin.rootViewController.view;
        BOOL wasHidden = gWin.hidden;
        gWin.hidden = NO;
        if (wasHidden) {                                    // nở ra từ kích thước đảo
            gWidthC.constant = 126; gHeightC.constant = 37;
            gIcon.alpha = gLabel.alpha = 0;
            gPill.alpha = 1;
            [root layoutIfNeeded];
        }
        gWidthC.constant = w; gHeightC.constant = 37 + 36;   // nở xuống dưới đảo, chữ không bị camera che
        gPill.layer.cornerRadius = 26;
        [UIView animateWithDuration:0.42 delay:0 usingSpringWithDamping:0.78 initialSpringVelocity:0.6 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
            [root layoutIfNeeded];
            gIcon.alpha = gLabel.alpha = 1;
        } completion:nil];
        if (gHaptic) [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (gen != gGen) return;
            gWidthC.constant = 126; gHeightC.constant = 37;
            [UIView animateWithDuration:0.32 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
                [root layoutIfNeeded];
                gIcon.alpha = gLabel.alpha = 0;
            } completion:^(BOOL f) {
                if (gen != gGen) return;
                [UIView animateWithDuration:0.15 animations:^{ gPill.alpha = 0; } completion:^(BOOL f2) {
                    if (gen == gGen) { gWin.hidden = YES; gPill.alpha = 1; gPill.layer.cornerRadius = 18.5; }
                }];
            }];
        });
    });
}

+ (void)showCopyText:(NSString *)text images:(NSUInteger)images {
    if (!gCopy) return;
    if (CFAbsoluteTimeGetCurrent() - gLastPaste < 1.2) return;     // vừa dán: không báo "đã chép" chồng lên
    if (images) [self _show:[NSString stringWithFormat:@"Đã sao chép %lu ảnh", (unsigned long)images] symbol:@"photo.fill" color:[UIColor colorWithRed:0.85 green:0.47 blue:0.16 alpha:1]];
    else {
        NSString *p = MVToastPreview(text);
        [self _show:(p.length ? [@"Đã chép · " stringByAppendingString:p] : @"Đã sao chép") symbol:@"doc.on.doc.fill" color:[UIColor colorWithRed:0.11 green:0.56 blue:0.49 alpha:1]];
    }
}

+ (void)showPaste:(NSString *)text images:(NSUInteger)images {
    if (!gPaste) return;
    gLastPaste = CFAbsoluteTimeGetCurrent();
    NSString *what = images && !text.length ? [NSString stringWithFormat:@"%lu ảnh", (unsigned long)images]
                   : images ? [NSString stringWithFormat:@"%@ + %lu ảnh", MVToastPreview(text), (unsigned long)images] : MVToastPreview(text);
    [self _show:(what.length ? [@"Đã dán · " stringByAppendingString:what] : @"Đã dán") symbol:@"arrow.down.doc.fill" color:[UIColor colorWithRed:0.18 green:0.44 blue:0.88 alpha:1]];
}
@end
