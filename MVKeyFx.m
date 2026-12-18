#import "MVKeyFx.h"

static UIColor *FxHex(uint32_t h, CGFloat a) {
    return [UIColor colorWithRed:((h >> 16) & 0xFF) / 255.0 green:((h >> 8) & 0xFF) / 255.0 blue:(h & 0xFF) / 255.0 alpha:a];
}
static CGFloat FxRand(CGFloat lo, CGFloat hi) { return lo + (hi - lo) * (CGFloat)arc4random_uniform(10001) / 10000.0; }

// lớp vẽ hiệu ứng nằm trên cùng bàn phím, không nhận chạm
static UIView *FxHost(UIView *kb) {
    static const NSInteger kTag = 0x4D5646;
    UIView *h = [kb viewWithTag:kTag];
    if (!h) {
        h = [[UIView alloc] initWithFrame:kb.bounds];
        h.tag = kTag;
        h.userInteractionEnabled = NO;
        h.clipsToBounds = NO;
        h.backgroundColor = UIColor.clearColor;
        h.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [kb addSubview:h];
    }
    if (kb.subviews.lastObject != h) [kb bringSubviewToFront:h];
    if (h.layer.sublayers.count > 120) for (CALayer *l in h.layer.sublayers.copy) [l removeFromSuperlayer];   // gõ cực nhanh: dọn bớt
    return h;
}

static void FxRun(CALayer *l, CALayer *parent, NSArray<CAAnimation *> *anims, CFTimeInterval dur, CFTimeInterval delay) {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    l.opacity = 0;
    [parent addSublayer:l];
    [CATransaction commit];
    CAAnimationGroup *g = [CAAnimationGroup animation];
    g.animations = anims;
    g.duration = dur;
    g.beginTime = CACurrentMediaTime() + delay;
    g.fillMode = kCAFillModeBoth;
    g.removedOnCompletion = NO;
    g.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{ [l removeFromSuperlayer]; }];
    [l addAnimation:g forKey:@"fx"];
    [CATransaction commit];
}

static CABasicAnimation *FxAnim(NSString *path, id from, id to) {
    CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:path];
    a.fromValue = from; a.toValue = to;
    return a;
}

// ④ gợn sóng
static void FxRipple(CALayer *p, CGPoint at, CGFloat r1, uint32_t color, CFTimeInterval delay) {
    CAShapeLayer *s = [CAShapeLayer layer];
    CGFloat r = r1;
    s.bounds = CGRectMake(0, 0, r * 2, r * 2);
    s.position = at;
    s.path = [UIBezierPath bezierPathWithOvalInRect:s.bounds].CGPath;
    s.fillColor = FxHex(color, 0.08).CGColor;
    s.strokeColor = FxHex(color, 1).CGColor;
    s.lineWidth = 2.2;
    FxRun(s, p, @[ FxAnim(@"transform.scale", @(8.0 / r), @1.0), FxAnim(@"opacity", @1.0, @0.0), FxAnim(@"lineWidth", @3.0, @0.6) ], 0.45, delay);
}

// ⑥ sao lấp lánh
static UIBezierPath *FxStarPath(CGFloat R) {
    UIBezierPath *b = [UIBezierPath bezierPath];
    for (int i = 0; i < 8; i++) {
        CGFloat rr = (i % 2) ? R * 0.32 : R;
        CGPoint q = CGPointMake(R + cos(i * M_PI / 4 - M_PI_2) * rr, R + sin(i * M_PI / 4 - M_PI_2) * rr);
        if (i == 0) [b moveToPoint:q]; else [b addLineToPoint:q];
    }
    [b closePath];
    return b;
}
static void FxStars(CALayer *p, CGPoint at, NSInteger n, CGFloat spread) {
    for (NSInteger i = 0; i < n; i++) {
        CGFloat R = spread > 40 ? FxRand(4, 8) : FxRand(3, 5.5);
        CAShapeLayer *s = [CAShapeLayer layer];
        s.bounds = CGRectMake(0, 0, R * 2, R * 2);
        CGFloat a = FxRand(0, 2 * M_PI), d = FxRand(spread * 0.35, spread);
        s.position = CGPointMake(at.x + cos(a) * d, at.y - 6 + sin(a) * d * 0.8);
        s.path = FxStarPath(R).CGPath;
        s.fillColor = [UIColor colorWithHue:FxRand(0.11, 0.16) saturation:0.85 brightness:1 alpha:1].CGColor;
        s.shadowColor = FxHex(0xFFD54A, 1).CGColor; s.shadowOpacity = 0.9; s.shadowRadius = 3; s.shadowOffset = CGSizeZero;
        CAKeyframeAnimation *sc = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
        sc.values = @[ @0.2, @1.25, @0.7, @1.0, @0.0 ];
        CAKeyframeAnimation *op = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
        op.values = @[ @0.0, @1.0, @0.6, @1.0, @0.0 ];
        FxRun(s, p, @[ sc, op, FxAnim(@"transform.rotation", @0, @(FxRand(-1.6, 1.6))) ], FxRand(0.45, 0.7), FxRand(0, 0.1));
    }
}

// ⑦ chữ bay lên
static void FxLetter(CALayer *p, CGPoint at, NSString *t, BOOL big) {
    if (!t.length) return;
    CATextLayer *l = [CATextLayer layer];
    UIFont *f = [UIFont fontWithName:@"Georgia-Bold" size:big ? 24 : 22] ?: [UIFont boldSystemFontOfSize:22];
    CGSize sz = [t sizeWithAttributes:@{ NSFontAttributeName: f }];
    l.bounds = CGRectMake(0, 0, ceil(sz.width) + 4, ceil(sz.height) + 2);
    l.position = CGPointMake(at.x, at.y - 22);
    l.string = [[NSAttributedString alloc] initWithString:t attributes:@{ NSFontAttributeName: f, NSForegroundColorAttributeName: FxHex(0x7CF2B0, 1) }];
    l.alignmentMode = kCAAlignmentCenter;
    l.contentsScale = UIScreen.mainScreen.scale;
    l.shadowColor = FxHex(0x2f9e5f, 1).CGColor; l.shadowOpacity = 0.9; l.shadowRadius = 4; l.shadowOffset = CGSizeZero;
    CGPoint end = CGPointMake(at.x + FxRand(-10, 10), at.y - (big ? 110 : 75));
    FxRun(l, p, @[ FxAnim(@"position", [NSValue valueWithCGPoint:l.position], [NSValue valueWithCGPoint:end]),
                   FxAnim(@"transform.scale", @1.0, @(big ? 1.5 : 1.8)),
                   FxAnim(@"opacity", @1.0, @0.0) ], big ? 0.8 : 0.6, 0);
}

// ⑧ bong bóng
static void FxBubbles(CALayer *p, CGPoint at, NSInteger n, BOOL big) {
    for (NSInteger i = 0; i < n; i++) {
        CGFloat r = big ? FxRand(5, 12) : FxRand(4, 7.5);
        CALayer *b = [CALayer layer];
        b.bounds = CGRectMake(0, 0, r * 2, r * 2);
        b.cornerRadius = r;
        b.borderWidth = 1.3;
        b.borderColor = FxHex(0x8CC8FF, 0.95).CGColor;
        b.backgroundColor = FxHex(0x8CC8FF, 0.12).CGColor;
        CALayer *hi = [CALayer layer];
        hi.frame = CGRectMake(r * 0.45, r * 0.4, r * 0.45, r * 0.45);
        hi.cornerRadius = r * 0.225;
        hi.backgroundColor = [UIColor colorWithWhite:1 alpha:0.75].CGColor;
        [b addSublayer:hi];
        CGPoint s0 = CGPointMake(at.x + FxRand(-10, 10), at.y - 10);
        CGFloat rise = big ? FxRand(90, 170) : FxRand(45, 80);
        CGPoint e = CGPointMake(s0.x + FxRand(-18, 18), s0.y - rise);
        b.position = s0;
        CAKeyframeAnimation *pos = [CAKeyframeAnimation animationWithKeyPath:@"position"];
        UIBezierPath *path = [UIBezierPath bezierPath];
        [path moveToPoint:s0];
        [path addCurveToPoint:e controlPoint1:CGPointMake(s0.x + FxRand(-14, 14), s0.y - rise * 0.35) controlPoint2:CGPointMake(e.x + FxRand(-14, 14), s0.y - rise * 0.7)];
        pos.path = path.CGPath;
        CAKeyframeAnimation *op = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
        op.values = @[ @0.0, @1.0, @0.9, @0.0 ];
        op.keyTimes = @[ @0, @0.15, @0.75, @1 ];
        FxRun(b, p, @[ pos, op, FxAnim(@"transform.scale", @0.5, @1.15) ], big ? FxRand(0.9, 1.3) : FxRand(0.7, 0.95), i * 0.04);
    }
}

void MVKeyFxPlay(UIView *kb, CGPoint at, NSString *keyText, BOOL isReturn, NSInteger style) {
    if (!kb || style <= 0) return;
    if (style >= 5) {   // ngẫu nhiên: giữ 1 kiểu cho mỗi lần mở bàn phím
        static NSInteger pick; static __weak UIView *pickFor;
        if (pickFor != kb || !pick) { pick = 1 + arc4random_uniform(4); pickFor = kb; }
        style = pick;
    }
    CALayer *p = FxHost(kb).layer;
    CGPoint c = [kb convertPoint:at toView:FxHost(kb)];
    switch (style) {
        case 1:
            FxRipple(p, c, isReturn ? 110 : 34, 0x7CF2B0, 0);
            if (isReturn) FxRipple(p, c, 75, 0x5DA9FF, 0.1);
            break;
        case 2: FxStars(p, c, isReturn ? 12 : 4, isReturn ? 110 : 26); break;
        case 3: FxLetter(p, c, isReturn ? @"Gửi ✓" : keyText, isReturn); break;
        case 4: FxBubbles(p, c, isReturn ? 10 : 2, isReturn); break;
    }
}
