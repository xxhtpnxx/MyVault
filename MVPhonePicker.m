#import "MVPhonePicker.h"
#import "MVShared.h"
#import "MVToast.h"
#import "MVKho.h"
#import "MVKhach.h"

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
    [MVToast showMessage:[@"📞 Đang gọi " stringByAppendingString:[self pretty:p]]];
    [self dismiss];
    [self dial:p];
}

+ (void)_rowHold:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    NSString *p = ((MVPPRow *)g.view).phone;
    MVOwnSetString(p);
    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
    [MVToast showMessage:[@"📋 Đã chép " stringByAppendingString:[self pretty:p]]];
    [self dismiss];
}

+ (void)_copyTap:(UIButton *)b {
    NSString *p = b.accessibilityValue;
    MVOwnSetString(p);
    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
    [MVToast showMessage:[@"📋 Đã chép " stringByAppendingString:[self pretty:p]]];
    [self dismiss];
}

+ (void)_zaloTap:(UIButton *)b {
    NSString *p = b.accessibilityValue;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [MVToast showMessage:[@"💬 Mở Zalo " stringByAppendingString:[self pretty:p]]];
    [self dismiss];
    [MVKho zalo:p];
}

+ (void)_callTap:(UIButton *)b {
    NSString *p = b.accessibilityValue;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [MVToast showMessage:[@"📞 Đang gọi " stringByAppendingString:[self pretty:p]]];
    [self dismiss];
    [self dial:p];
}

static NSString *gPPNote;
+ (void)_saveTap:(UIButton *)b {
    NSString *p = b.accessibilityValue;
    BOOL ok = [MVKhach addQuickPhone:p note:gPPNote];
    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:ok ? UINotificationFeedbackTypeSuccess : UINotificationFeedbackTypeWarning];
    [MVToast showMessage:ok ? [NSString stringWithFormat:@"👥 Đã lưu %@ vào Sổ khách", [self pretty:p]] : @"Số này đã có trong Sổ khách"];
    [b setTitle:(ok ? @"✓ Đã lưu vào Sổ khách" : @"Đã có trong Sổ khách") forState:UIControlStateNormal];
    b.enabled = NO;
}

// "Chủ nhà · Tên" / "Khách · Tên" / nil (số lạ)
+ (NSString *)_whoFor:(NSString *)p {
    NSDictionary *o = [MVKho ownerForPhone:p];
    if (o) {
        NSString *n = [o[@"name"] isKindOfClass:NSString.class] && [o[@"name"] length] ? o[@"name"] : nil;
        NSString *role = [o[@"role"] integerValue] == 1 ? @"Chủ nhà" : @"Môi giới";
        return n ? [NSString stringWithFormat:@"%@ · %@", role, n] : role;
    }
    NSDictionary *c = [MVKhach customerForPhone:p];
    if (c) {
        NSString *n = [c[@"name"] isKindOfClass:NSString.class] && ![c[@"name"] isEqualToString:p] ? c[@"name"] : nil;
        return n.length ? [@"Khách · " stringByAppendingString:n] : @"Khách trong Sổ khách";
    }
    return nil;
}

static UIButton *MVPPBtn(CGRect f, UIColor *fill, UIColor *border, UIColor *tint, NSString *sym, NSString *title) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = f;
    b.backgroundColor = fill;
    b.layer.cornerRadius = 12;
    b.layer.cornerCurve = kCACornerCurveContinuous;
    b.layer.borderWidth = 1.5;
    b.layer.borderColor = border.CGColor;
    b.tintColor = tint;
    if (sym) [b setImage:[UIImage systemImageNamed:sym withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
    if (title) { [b setTitle:title forState:UIControlStateNormal]; b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold]; }
    return b;
}

static UIColor *MVPPC(unsigned h) { return [UIColor colorWithRed:((h >> 16) & 255) / 255.0 green:((h >> 8) & 255) / 255.0 blue:(h & 255) / 255.0 alpha:1]; }

+ (void)showPhones:(NSArray<NSString *> *)phones header:(NSString *)header inView:(UIView *)host anchor:(CGRect)anchor preferAbove:(BOOL)above {
    if (!phones.count || !host) return;
    if (gPPDim) [gPPDim removeFromSuperview];
    gPPNote = [header hasPrefix:@"Tin mới nhất: "] ? [@"Từ tin: " stringByAppendingString:[header substringFromIndex:14]] : header;
    UIView *dim = [[UIView alloc] initWithFrame:host.bounds];
    dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];
    UITapGestureRecognizer *t = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_dimTap:)];
    t.cancelsTouchesInView = NO;
    [dim addGestureRecognizer:t];

    CGFloat W = MIN(340, host.bounds.size.width - 20), rowH = 66, pad = 10, bs = 42, gap = 8, y = 8;
    UIView *box = [[UIView alloc] init];
    box.backgroundColor = MVPPC(0x1F1F26);
    box.layer.cornerRadius = 18;
    box.layer.cornerCurve = kCACornerCurveContinuous;
    box.layer.borderWidth = 1;
    box.layer.borderColor = MVPPC(0x33333D).CGColor;
    box.layer.shadowColor = UIColor.blackColor.CGColor;
    box.layer.shadowOpacity = 0.55; box.layer.shadowRadius = 16; box.layer.shadowOffset = CGSizeMake(0, 6);
    UIColor *sep = MVPPC(0x2C2C35), *grey = MVPPC(0x9A9AA8);

    if (header.length) {
        UIImageView *hi = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"text.bubble" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightMedium]]];
        hi.tintColor = grey; hi.frame = CGRectMake(pad + 4, y + 2, 16, 16); hi.contentMode = UIViewContentModeCenter;
        [box addSubview:hi];
        UILabel *h = [[UILabel alloc] initWithFrame:CGRectMake(pad + 24, y, W - pad * 2 - 28, 20)];
        h.text = header;
        h.font = [UIFont systemFontOfSize:12]; h.textColor = grey;
        h.lineBreakMode = NSLineBreakByTruncatingTail;
        [box addSubview:h];
        y += 24;
    }
    NSUInteger i = 0;
    for (NSString *p in phones) {
        MVPPRow *r = [[MVPPRow alloc] initWithFrame:CGRectMake(0, y, W, rowH)];
        r.phone = p;
        [r addTarget:self action:@selector(_rowTap:) forControlEvents:UIControlEventTouchUpInside];
        [r addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_rowHold:)]];
        CGFloat bx = W - pad - bs * 3 - gap * 2, by = (rowH - bs) / 2;
        UILabel *n = [[UILabel alloc] initWithFrame:CGRectMake(pad + 6, 10, bx - pad - 12, 26)];
        n.text = [self pretty:p]; n.textColor = MVPPC(0xECECF1); n.userInteractionEnabled = NO;
        n.font = [UIFont monospacedDigitSystemFontOfSize:19 weight:UIFontWeightSemibold];
        n.adjustsFontSizeToFitWidth = YES; n.minimumScaleFactor = 0.7;
        [r addSubview:n];
        NSString *who = [self _whoFor:p];
        if (who) {
            UILabel *w = [[UILabel alloc] initWithFrame:CGRectMake(pad + 6, 38, bx - pad - 12, 16)];
            w.text = who; w.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
            w.textColor = [who hasPrefix:@"Chủ nhà"] ? MVPPC(0xFAC775) : MVPPC(0x85B7EB);
            w.userInteractionEnabled = NO;
            [r addSubview:w];
        } else {
            UIButton *sv = [UIButton buttonWithType:UIButtonTypeSystem];
            sv.frame = CGRectMake(pad + 2, 36, bx - pad - 6, 20);
            sv.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
            [sv setTitle:@"Số lạ · ＋ Lưu vào Sổ khách" forState:UIControlStateNormal];
            sv.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
            sv.tintColor = grey;
            sv.titleLabel.adjustsFontSizeToFitWidth = YES;
            sv.accessibilityValue = p;
            [sv addTarget:self action:@selector(_saveTap:) forControlEvents:UIControlEventTouchUpInside];
            [r addSubview:sv];
        }
        UIButton *cp = MVPPBtn(CGRectMake(bx, by, bs, bs), MVPPC(0x24242C), MVPPC(0x3A3A44), MVPPC(0xD0D0DC), @"doc.on.doc", nil);
        cp.accessibilityLabel = @"Sao chép"; cp.accessibilityValue = p;
        [cp addTarget:self action:@selector(_copyTap:) forControlEvents:UIControlEventTouchUpInside];
        UIButton *zl = MVPPBtn(CGRectMake(bx + bs + gap, by, bs, bs), MVPPC(0x071D36), MVPPC(0x185FA5), MVPPC(0x85B7EB), nil, @"Zalo");
        zl.accessibilityLabel = @"Zalo"; zl.accessibilityValue = p;
        [zl addTarget:self action:@selector(_zaloTap:) forControlEvents:UIControlEventTouchUpInside];
        UIButton *cl = MVPPBtn(CGRectMake(bx + (bs + gap) * 2, by, bs, bs), MVPPC(0x0F3D24), MVPPC(0x1D9E75), MVPPC(0x7CF2B0), @"phone.fill", nil);
        cl.accessibilityLabel = @"Gọi"; cl.accessibilityValue = p;
        [cl addTarget:self action:@selector(_callTap:) forControlEvents:UIControlEventTouchUpInside];
        for (UIButton *x in @[ cp, zl, cl ]) [r addSubview:x];
        [box addSubview:r];
        y += rowH;
        if (++i < phones.count) { UIView *l = [[UIView alloc] initWithFrame:CGRectMake(pad + 6, y - 0.5, W - pad * 2 - 6, 0.5)]; l.backgroundColor = sep; [box addSubview:l]; }
    }
    UILabel *ft = [[UILabel alloc] initWithFrame:CGRectMake(pad + 6, y + 2, W - pad * 2 - 12, 16)];
    ft.text = @"Chạm số = gọi · nhấn giữ = sao chép";
    ft.font = [UIFont systemFontOfSize:11]; ft.textColor = MVPPC(0x77777F);
    [box addSubview:ft];
    y += 24;

    CGRect hb = host.bounds;
    CGFloat H = y, x = CGRectGetMidX(anchor) - W / 2;
    x = MAX(10, MIN(x, hb.size.width - W - 10));
    CGFloat below = CGRectGetMaxY(anchor) + 8, aboveY = CGRectGetMinY(anchor) - 8 - H;
    BOOL fitsBelow = below + H <= hb.size.height - 8, fitsAbove = aboveY >= 8;
    CGFloat top = (above && fitsAbove) || !fitsBelow ? (fitsAbove ? aboveY : MAX(8, hb.size.height - 8 - H)) : below;
    box.frame = CGRectMake(x, top, W, H);
    [dim addSubview:box];
    [host addSubview:dim];
    gPPDim = dim;
    dim.alpha = 0; box.transform = CGAffineTransformMakeScale(0.94, 0.94);
    [UIView animateWithDuration:0.22 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0.4 options:0 animations:^{
        dim.alpha = 1; box.transform = CGAffineTransformIdentity;
    } completion:nil];
}
@end
