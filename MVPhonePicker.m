#import "MVPhonePicker.h"
#import "MVShared.h"
#import "MVToast.h"

static UIView *gPPDim;

@interface MVPPRow : UIControl
@property (nonatomic, copy) NSString *phone;
@end
@implementation MVPPRow
@end

@implementation MVPhonePicker

+ (NSString *)pretty:(NSString *)p {
    if (p.length == 10) return [NSString stringWithFormat:@"%@ %@ %@", [p substringToIndex:4], [p substringWithRange:NSMakeRange(4, 3)], [p substringFromIndex:7]];
    return p ?: @"";
}

+ (void)dial:(NSString *)p {
    NSURL *u = [NSURL URLWithString:[@"tel:" stringByAppendingString:p ?: @""]];
    if (u) [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
}

+ (void)dismiss {
    UIView *d = gPPDim; gPPDim = nil;
    if (!d) return;
    [UIView animateWithDuration:0.15 animations:^{ d.alpha = 0; } completion:^(BOOL f) { [d removeFromSuperview]; }];
}

+ (void)_dimTap:(UITapGestureRecognizer *)g {
    UIView *box = g.view.subviews.firstObject;
    if (box && CGRectContainsPoint(box.frame, [g locationInView:g.view])) return;
    [self dismiss];
}

+ (void)_rowTap:(MVPPRow *)r {
    NSString *p = r.phone;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [self dismiss];
    [self dial:p];
}

+ (void)_copyTap:(UIButton *)b {
    NSString *p = b.accessibilityValue;
    MVOwnSetString(p);
    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
    [MVToast showMessage:[@"📋 Đã chép " stringByAppendingString:[self pretty:p]]];
    [self dismiss];
}

+ (void)showPhones:(NSArray<NSString *> *)phones header:(NSString *)header inView:(UIView *)host anchor:(CGRect)anchor preferAbove:(BOOL)above {
    if (!phones.count || !host) return;
    if (gPPDim) [gPPDim removeFromSuperview];
    UIView *dim = [[UIView alloc] initWithFrame:host.bounds];
    dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];
    UITapGestureRecognizer *t = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_dimTap:)];
    t.cancelsTouchesInView = NO;
    [dim addGestureRecognizer:t];

    CGFloat W = MIN(300, host.bounds.size.width - 24), rowH = 54, y = 0;
    UIView *box = [[UIView alloc] init];
    box.backgroundColor = [UIColor colorWithRed:0.18 green:0.18 blue:0.2 alpha:1];
    box.layer.cornerRadius = 14;
    box.layer.borderWidth = 1;
    box.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.12].CGColor;
    box.layer.shadowColor = UIColor.blackColor.CGColor;
    box.layer.shadowOpacity = 0.55; box.layer.shadowRadius = 14; box.layer.shadowOffset = CGSizeMake(0, 6);
    UIColor *sep = [UIColor colorWithWhite:1 alpha:0.1], *blue = [UIColor colorWithRed:0.36 green:0.66 blue:1 alpha:1];

    if (header.length) {
        UILabel *h = [[UILabel alloc] initWithFrame:CGRectMake(14, 9, W - 28, 32)];
        h.text = header; h.numberOfLines = 2;
        h.font = [UIFont systemFontOfSize:12]; h.textColor = [UIColor colorWithWhite:0.62 alpha:1];
        [h sizeToFit]; h.frame = CGRectMake(14, 9, W - 28, MIN(32, h.frame.size.height));
        [box addSubview:h];
        y = CGRectGetMaxY(h.frame) + 9;
        UIView *l = [[UIView alloc] initWithFrame:CGRectMake(0, y - 0.5, W, 0.5)]; l.backgroundColor = sep; [box addSubview:l];
    }
    NSUInteger i = 0;
    for (NSString *p in phones) {
        MVPPRow *r = [[MVPPRow alloc] initWithFrame:CGRectMake(0, y, W, rowH)];
        r.phone = p;
        [r addTarget:self action:@selector(_rowTap:) forControlEvents:UIControlEventTouchUpInside];
        UIImageView *ic = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"phone.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightSemibold]]];
        ic.tintColor = blue; ic.contentMode = UIViewContentModeCenter; ic.frame = CGRectMake(12, 0, 26, rowH); ic.userInteractionEnabled = NO;
        [r addSubview:ic];
        UILabel *n = [[UILabel alloc] initWithFrame:CGRectMake(44, 0, W - 44 - 78, rowH)];
        n.text = [self pretty:p]; n.textColor = blue; n.userInteractionEnabled = NO;
        n.font = [UIFont monospacedDigitSystemFontOfSize:18 weight:UIFontWeightSemibold];
        n.adjustsFontSizeToFitWidth = YES; n.minimumScaleFactor = 0.7;
        [r addSubview:n];
        UIButton *c = [UIButton buttonWithType:UIButtonTypeSystem];
        c.frame = CGRectMake(W - 70, (rowH - 30) / 2, 58, 30);
        [c setTitle:@"Chép" forState:UIControlStateNormal];
        c.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
        c.tintColor = [UIColor colorWithWhite:0.85 alpha:1];
        c.layer.cornerRadius = 7; c.layer.borderWidth = 1; c.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.28].CGColor;
        c.accessibilityValue = p;
        [c addTarget:self action:@selector(_copyTap:) forControlEvents:UIControlEventTouchUpInside];
        [r addSubview:c];
        [box addSubview:r];
        y += rowH;
        if (++i < phones.count) { UIView *l = [[UIView alloc] initWithFrame:CGRectMake(44, y - 0.5, W - 44, 0.5)]; l.backgroundColor = sep; [box addSubview:l]; }
    }
    CGRect hb = host.bounds;
    CGFloat H = y, x = CGRectGetMaxX(anchor) - W;
    x = MAX(12, MIN(x, hb.size.width - W - 12));
    CGFloat below = CGRectGetMaxY(anchor) + 6, aboveY = CGRectGetMinY(anchor) - 6 - H;
    BOOL fitsBelow = below + H <= hb.size.height - 8, fitsAbove = aboveY >= 8;
    CGFloat top = (above && fitsAbove) || !fitsBelow ? (fitsAbove ? aboveY : MAX(8, hb.size.height - 8 - H)) : below;
    box.frame = CGRectMake(x, top, W, H);
    [dim addSubview:box];
    [host addSubview:dim];
    gPPDim = dim;
    dim.alpha = 0; box.transform = CGAffineTransformMakeScale(0.92, 0.92);
    [UIView animateWithDuration:0.18 animations:^{ dim.alpha = 1; box.transform = CGAffineTransformIdentity; }];
}
@end
