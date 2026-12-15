#import "MVToast.h"

static BOOL gOn = YES, gCopy = YES, gPaste = YES, gHaptic = YES;
static UIWindow *gWin;
static UIView *gPill;
static UIImageView *gIcon;
static UILabel *gLabel;
static NSLayoutConstraint *gWidthC, *gHeightC;
static UIView *gRow;
static NSInteger gGen;
static BOOL gMuted;
static NSLayoutConstraint *gIconW, *gIconH;
static CGFloat gW = 82, gH = 24, gGlow = 0.9;
static BOOL gBorder = YES;
static NSInteger gBorderMode = 0;   // 0 theo loại, 1 trắng, 2 xám, 3 xanh, 4 hồng, 5 vàng
static CFAbsoluteTime gLastPaste;

@implementation MVToast

+ (void)setEnabled:(BOOL)on copy:(BOOL)copy paste:(BOOL)paste haptic:(BOOL)haptic {
    gOn = on; gCopy = copy; gPaste = paste; gHaptic = haptic;
}

+ (void)setWidth:(CGFloat)w height:(CGFloat)h border:(BOOL)border borderColor:(NSInteger)mode glow:(CGFloat)glow {
    gW = MAX(50, MIN(w, 200)); gH = MAX(18, MIN(h, 44));
    gBorder = border; gBorderMode = mode; gGlow = MAX(0, MIN(glow, 1));
}

// Vừa dán xong: lần ghi bộ nhớ tạm ngay sau đó là của chính mình, không báo "đã chép"
+ (void)setMuted:(BOOL)m { gMuted = m; }
static uint32_t gBorderHex;
+ (void)setBorderHex:(uint32_t)c { gBorderHex = c; }
static CFAbsoluteTime gMuteUntil;
+ (void)muteFor:(double)seconds { gMuteUntil = CFAbsoluteTimeGetCurrent() + seconds; }

+ (void)suppressCopy { gLastPaste = CFAbsoluteTimeGetCurrent(); }

+ (void)_applyStyle:(UIColor *)color {
    gWidthC.constant = gW; gHeightC.constant = gH;
    gPill.layer.cornerRadius = gH / 2;
    CGFloat ic = round(gH * 0.62);
    gIconW.constant = ic; gIconH.constant = ic;
    gIcon.layer.cornerRadius = ic / 2;
    gLabel.font = [UIFont systemFontOfSize:MAX(9, round(gH * 0.44 * 2) / 2) weight:UIFontWeightSemibold];
    NSArray *bc = @[UIColor.whiteColor, [UIColor colorWithWhite:0.6 alpha:1],
                    [UIColor colorWithRed:0.2 green:0.6 blue:1 alpha:1], [UIColor colorWithRed:1 green:0.4 blue:0.65 alpha:1],
                    [UIColor colorWithRed:1 green:0.8 blue:0.2 alpha:1]];
    UIColor *border = (gBorderMode >= 1 && gBorderMode <= 5) ? bc[gBorderMode - 1] : color;
    if (gBorderHex) border = [UIColor colorWithRed:((gBorderHex >> 16) & 0xFF) / 255.0 green:((gBorderHex >> 8) & 0xFF) / 255.0 blue:(gBorderHex & 0xFF) / 255.0 alpha:1];
    gPill.layer.borderWidth = gBorder ? 1 : 0;
    gPill.layer.borderColor = border.CGColor;
    gIcon.layer.shadowColor = color.CGColor;
    gIcon.layer.shadowOpacity = gGlow;
    gIcon.layer.shadowRadius = 1 + 5 * gGlow;
    [gWin.rootViewController.view layoutIfNeeded];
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

    // Viên đen hình giống đảo, nằm ngay dưới đảo thật (đảo: top 11, cao 37)
    gPill = [UIView new];
    gPill.translatesAutoresizingMaskIntoConstraints = NO;
    gPill.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.55];
    gPill.layer.cornerRadius = 12;
    gPill.layer.borderWidth = 1;
    gPill.layer.cornerCurve = kCACornerCurveContinuous;
    gPill.clipsToBounds = YES;
    [root addSubview:gPill];
    UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
    blur.translatesAutoresizingMaskIntoConstraints = NO;
    [gPill addSubview:blur];
    [NSLayoutConstraint activateConstraints:@[[blur.leadingAnchor constraintEqualToAnchor:gPill.leadingAnchor],[blur.trailingAnchor constraintEqualToAnchor:gPill.trailingAnchor],[blur.topAnchor constraintEqualToAnchor:gPill.topAnchor],[blur.bottomAnchor constraintEqualToAnchor:gPill.bottomAnchor]]];
    [gPill sendSubviewToBack:blur];
    gIcon = [UIImageView new];
    gIcon.translatesAutoresizingMaskIntoConstraints = NO;
    gIcon.contentMode = UIViewContentModeCenter;
    gIcon.layer.cornerRadius = 7.5;
    gIcon.clipsToBounds = NO;
    gIcon.layer.shadowOffset = CGSizeZero;
    gIcon.layer.shadowRadius = 4;
    gIcon.layer.shadowOpacity = 0.9;
    gIcon.tintColor = UIColor.whiteColor;
    gLabel = [UILabel new];
    gLabel.translatesAutoresizingMaskIntoConstraints = NO;
    gLabel.textColor = UIColor.whiteColor;
    gLabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightSemibold];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[gIcon, gLabel]];
    row.spacing = 4;
    row.alignment = UIStackViewAlignmentCenter;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [gPill addSubview:row];
    gRow = row;
    CGFloat top = 11 + 37 + 5;
    if (UIApplication.sharedApplication.windows.firstObject.safeAreaInsets.top < 50) top = 6;   // máy không có đảo
    gIconW = [gIcon.widthAnchor constraintEqualToConstant:15];
    gIconH = [gIcon.heightAnchor constraintEqualToConstant:15];
    gWidthC = [gPill.widthAnchor constraintEqualToConstant:82];
    gHeightC = [gPill.heightAnchor constraintEqualToConstant:24];
    [NSLayoutConstraint activateConstraints:@[
        [gPill.centerXAnchor constraintEqualToAnchor:root.centerXAnchor],
        [gPill.topAnchor constraintEqualToAnchor:root.topAnchor constant:top],
        gWidthC, gHeightC,
        gIconW, gIconH,
        [row.centerXAnchor constraintEqualToAnchor:gPill.centerXAnchor],
        [row.centerYAnchor constraintEqualToAnchor:gPill.centerYAnchor],
        [row.widthAnchor constraintLessThanOrEqualToAnchor:gPill.widthAnchor constant:-10],
    ]];
}

+ (void)_show:(NSString *)text symbol:(NSString *)sym color:(UIColor *)color {
    if (!gOn || gMuted || CFAbsoluteTimeGetCurrent() < gMuteUntil) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [self _ensure];
        NSInteger gen = ++gGen;
        gIcon.image = [UIImage systemImageNamed:sym withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:7.5 weight:UIImageSymbolWeightBold]];
        gIcon.backgroundColor = color;
        gLabel.text = text;
        gWin.hidden = NO;
        [self _applyStyle:color];
        // Trượt ra từ đảo xuống
        gPill.alpha = 0;
        gPill.transform = CGAffineTransformScale(CGAffineTransformMakeTranslation(0, -22), 0.6, 0.6);
        [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.72 initialSpringVelocity:0.6 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
            gPill.alpha = 1;
            gPill.transform = CGAffineTransformIdentity;
        } completion:nil];
        if (gHaptic) [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (gen != gGen) return;
            [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
                gPill.alpha = 0;
                gPill.transform = CGAffineTransformScale(CGAffineTransformMakeTranslation(0, -22), 0.6, 0.6);
            } completion:^(BOOL f) {
                if (gen == gGen) gWin.hidden = YES;
            }];
        });
    });
}

+ (void)showCopyText:(NSString *)text images:(NSUInteger)images {
    if (!gCopy) return;
    if (CFAbsoluteTimeGetCurrent() - gLastPaste < 4) return;     // vừa dán: không báo "đã chép" chồng lên
    if (images) [self _show:[NSString stringWithFormat:@"%lu ảnh", (unsigned long)images] symbol:@"photo.fill" color:[UIColor colorWithRed:0.85 green:0.47 blue:0.16 alpha:1]];
    else [self _show:@"Đã chép" symbol:@"doc.on.doc.fill" color:[UIColor colorWithRed:0.11 green:0.56 blue:0.49 alpha:1]];
}

+ (void)showPaste:(NSString *)text images:(NSUInteger)images {
    if (!gPaste) return;
    gLastPaste = CFAbsoluteTimeGetCurrent();
    [self _show:@"Đã dán" symbol:@"arrow.down.doc.fill" color:[UIColor colorWithRed:0.18 green:0.44 blue:0.88 alpha:1]];
}
+ (void)showMessage:(NSString *)text {
    if (!text.length) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *w = nil;
        for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
            if (![sc isKindOfClass:UIWindowScene.class] || sc.activationState != UISceneActivationStateForegroundActive) continue;
            for (UIWindow *x in ((UIWindowScene *)sc).windows) if (x.isKeyWindow) { w = x; break; }
            if (!w) for (UIWindow *x in ((UIWindowScene *)sc).windows) if (!x.hidden && x.bounds.size.height > 300) w = x;   // lấy cửa sổ trên cùng
            if (w) break;
        }
        if (!w) return;
        static __weak UILabel *last;
        [last removeFromSuperview];
        UILabel *l = [UILabel new];
        l.text = text;
        l.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        l.textColor = UIColor.whiteColor;
        l.backgroundColor = [UIColor colorWithWhite:0.1 alpha:0.9];
        l.textAlignment = NSTextAlignmentCenter;
        l.numberOfLines = 3;
        l.layer.cornerRadius = 12;
        l.clipsToBounds = YES;
        l.layer.zPosition = 10000;
        CGFloat lw = MIN(w.bounds.size.width - 32, 340);
        CGSize fit = [l sizeThatFits:CGSizeMake(lw - 20, 200)];
        l.frame = CGRectMake((w.bounds.size.width - lw) / 2, w.safeAreaInsets.top + 8, lw, MAX(36, fit.height + 16));
        [w addSubview:l];
        last = l;
        l.alpha = 0;
        [UIView animateWithDuration:0.2 animations:^{ l.alpha = 1; }];
        [UIView animateWithDuration:0.3 delay:2.6 options:UIViewAnimationOptionAllowUserInteraction animations:^{ l.alpha = 0; }
                         completion:^(__unused BOOL f) { [l removeFromSuperview]; }];
    });
}
@end
