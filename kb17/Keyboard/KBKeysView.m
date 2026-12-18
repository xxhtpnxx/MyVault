#import "KBKeysView.h"

@interface KBKey : NSObject
@property (nonatomic) KBKeyKind kind;
@property (nonatomic, copy) NSString *label;
@property (nonatomic, copy) NSString *value;
@property (nonatomic, copy) NSString *digit;      // vuốt lên ra số (hàng trên)
@property (nonatomic) CGFloat units;
@property (nonatomic) CGRect frame;               // ô chạm
@property (nonatomic, strong) UIView *cap;
@property (nonatomic, strong) UILabel *lbl;
@end
@implementation KBKey
@end

@interface KBTouch : NSObject
@property (nonatomic, strong) KBKey *key;
@property (nonatomic) CGPoint start, last;
@property (nonatomic) NSInteger mode;             // 0 gõ, 1 di con trỏ, 2 vuốt ra số, 3 kéo ⌫
@property (nonatomic) CGFloat accX, accY;
@property (nonatomic) NSInteger dragN;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic) NSInteger repeats;
@end
@implementation KBTouch
@end

static UIColor *KBHex(uint32_t h) {
    return [UIColor colorWithRed:((h >> 16) & 0xFF) / 255.0 green:((h >> 8) & 0xFF) / 255.0 blue:(h & 0xFF) / 255.0 alpha:1];
}

@implementation KBKeysView {
    NSArray<NSArray<KBKey *> *> *_rows;
    NSMapTable<UITouch *, KBTouch *> *_touches;
    UIView *_popup;
    UILabel *_popupLbl;
    NSTimeInterval _lastShiftTap;
}

+ (CGFloat)rowHeight { return 52; }

- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        self.multipleTouchEnabled = YES;
        self.backgroundColor = UIColor.clearColor;
        _touches = [NSMapTable strongToStrongObjectsMapTable];
        _returnLabel = @"↵"; _spaceLabel = @"Tiếng Việt";
        _popup = [[UIView alloc] init];
        _popup.backgroundColor = KBHex(0x2c2c30);
        _popup.layer.cornerRadius = 12;
        _popup.layer.borderWidth = 1; _popup.layer.borderColor = KBHex(0x55555a).CGColor;
        _popup.layer.shadowColor = UIColor.blackColor.CGColor; _popup.layer.shadowOpacity = 0.6; _popup.layer.shadowRadius = 6;
        _popup.hidden = YES; _popup.userInteractionEnabled = NO;
        _popupLbl = [[UILabel alloc] init];
        _popupLbl.textAlignment = NSTextAlignmentCenter;
        _popupLbl.textColor = UIColor.whiteColor;
        _popupLbl.font = [UIFont fontWithName:@"Georgia" size:30] ?: [UIFont systemFontOfSize:30];
        [_popup addSubview:_popupLbl];
        [self rebuild];
    }
    return self;
}

- (KBKey *)k:(KBKeyKind)kind label:(NSString *)l value:(NSString *)v units:(CGFloat)u {
    KBKey *k = [KBKey new]; k.kind = kind; k.label = l; k.value = v; k.units = u;
    return k;
}

- (NSArray<KBKey *> *)_chars:(NSString *)s digits:(NSString *)d {
    NSMutableArray *a = [NSMutableArray array];
    [s enumerateSubstringsInRange:NSMakeRange(0, s.length) options:NSStringEnumerationByComposedCharacterSequences
                       usingBlock:^(NSString *c, NSRange r, NSRange er, BOOL *stop) {
        KBKey *k = [self k:KBKChar label:c value:c units:1];
        if (d && r.location < d.length) k.digit = [d substringWithRange:NSMakeRange(r.location, 1)];
        [a addObject:k];
    }];
    return a;
}

- (void)rebuild {
    for (NSArray *row in _rows) for (KBKey *k in row) [k.cap removeFromSuperview];
    NSMutableArray *rows = [NSMutableArray array];
    BOOL up = self.shift > 0;
    if (self.plane == 0) {
        NSString *r1 = up ? @"QWERTYUIOP" : @"qwertyuiop", *r2 = up ? @"ASDFGHJKL" : @"asdfghjkl", *r3 = up ? @"ZXCVBNM" : @"zxcvbnm";
        [rows addObject:[self _chars:r1 digits:@"1234567890"]];
        [rows addObject:[self _chars:r2 digits:nil]];
        NSMutableArray *row3 = [NSMutableArray arrayWithObject:[self k:KBKShift label:@"⇧" value:nil units:1.45]];
        [row3 addObjectsFromArray:[self _chars:r3 digits:nil]];
        [row3 addObject:[self k:KBKDel label:@"⌫" value:nil units:1.45]];
        [rows addObject:row3];
    } else if (self.plane == 1) {
        [rows addObject:[self _chars:@"1234567890" digits:nil]];
        [rows addObject:[self _chars:@"-/:;()đ&@\"" digits:nil]];
        NSMutableArray *row3 = [NSMutableArray arrayWithObject:[self k:KBKSym label:@"#+=" value:nil units:1.45]];
        for (KBKey *k in [self _chars:@".,?!'" digits:nil]) { k.units = 1.38; [row3 addObject:k]; }
        [row3 addObject:[self k:KBKDel label:@"⌫" value:nil units:1.45]];
        [rows addObject:row3];
    } else {
        [rows addObject:[self _chars:@"[]{}#%^*+=" digits:nil]];
        [rows addObject:[self _chars:@"_\\|~<>€£¥•" digits:nil]];
        NSMutableArray *row3 = [NSMutableArray arrayWithObject:[self k:KBKNum label:@"123" value:nil units:1.45]];
        for (KBKey *k in [self _chars:@".,?!'" digits:nil]) { k.units = 1.38; [row3 addObject:k]; }
        [row3 addObject:[self k:KBKDel label:@"⌫" value:nil units:1.45]];
        [rows addObject:row3];
    }
    NSMutableArray *row4 = [NSMutableArray array];
    [row4 addObject:self.plane == 0 ? [self k:KBKNum label:@"123" value:nil units:1.45] : [self k:KBKAbc label:@"ABC" value:nil units:1.45]];
    if (self.showGlobe) [row4 addObject:[self k:KBKGlobe label:@"🌐" value:nil units:1.2]];
    [row4 addObject:[self k:KBKSpace label:self.spaceLabel value:@" " units:0]];   // 0 = phần còn lại
    [row4 addObject:[self k:KBKRet label:self.returnLabel value:@"\n" units:2.2]];
    [rows addObject:row4];
    _rows = rows;
    for (NSArray *row in _rows) for (KBKey *k in row) [self _makeCap:k];
    [self bringSubviewToFront:_popup];
    if (!_popup.superview) [self addSubview:_popup];
    [self setNeedsLayout];
}

- (void)_makeCap:(KBKey *)k {
    UIView *cap = [[UIView alloc] init];
    cap.userInteractionEnabled = NO;
    CAGradientLayer *g = [CAGradientLayer layer];
    g.type = kCAGradientLayerRadial;
    g.startPoint = CGPointMake(0.5, 0.32);
    g.endPoint = CGPointMake(1.15, 1.15);
    BOOL del = k.kind == KBKDel;
    BOOL lit = k.kind == KBKShift && self.shift > 0;
    g.colors = del ? @[(id)KBHex(0x8a2323).CGColor, (id)KBHex(0x3d0b0b).CGColor]
             : lit ? @[(id)KBHex(0x3c5f4a).CGColor, (id)KBHex(0x132019).CGColor]
                   : @[(id)KBHex(0x323236).CGColor, (id)KBHex(0x0b0b0c).CGColor];
    g.borderWidth = 1;
    g.borderColor = (del ? KBHex(0xaa3333) : lit ? KBHex(0x7CF2B0) : KBHex(0x3d3d40)).CGColor;
    [cap.layer addSublayer:g];
    cap.layer.shadowColor = UIColor.blackColor.CGColor;
    cap.layer.shadowOpacity = 1; cap.layer.shadowRadius = 0; cap.layer.shadowOffset = CGSizeMake(0, 3);
    UILabel *l = [[UILabel alloc] init];
    l.text = k.kind == KBKShift && self.shift == 2 ? @"⇪" : k.label;
    l.textAlignment = NSTextAlignmentCenter;
    l.textColor = KBHex(0xe8e8ea);
    l.adjustsFontSizeToFitWidth = YES; l.minimumScaleFactor = 0.6;
    l.font = k.kind == KBKChar ? ([UIFont fontWithName:@"Georgia" size:21] ?: [UIFont systemFontOfSize:21])
                               : [UIFont systemFontOfSize:k.kind == KBKSpace ? 13 : 15 weight:UIFontWeightMedium];
    if (k.kind == KBKSpace) l.textColor = KBHex(0x8e8e93);
    [cap addSubview:l];
    if (k.digit) {   // số nhỏ góc phải (vuốt lên để gõ)
        UILabel *d = [[UILabel alloc] init];
        d.text = k.digit; d.font = [UIFont systemFontOfSize:8.5 weight:UIFontWeightSemibold];
        d.textColor = KBHex(0x7CF2B0); d.tag = 9;
        [cap addSubview:d];
    }
    k.cap = cap; k.lbl = l;
    [self addSubview:cap];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat W = self.bounds.size.width, H = [KBKeysView rowHeight];
    CGFloat u = (W - 6) / 10.0;
    for (NSUInteger r = 0; r < _rows.count; r++) {
        NSArray<KBKey *> *row = _rows[r];
        CGFloat fixed = 0; NSInteger flex = 0;
        for (KBKey *k in row) { if (k.units > 0) fixed += k.units; else flex++; }
        CGFloat rowW = fixed * u, x0 = (W - rowW) / 2;
        CGFloat flexW = 0;
        if (flex) { flexW = (W - 6 - fixed * u) / flex; x0 = 3; }
        CGFloat x = x0, y = r * H;
        for (KBKey *k in row) {
            CGFloat w = k.units > 0 ? k.units * u : flexW;
            k.frame = CGRectMake(x, y, w, H);
            x += w;
            BOOL round = k.kind == KBKChar;
            CGFloat d = MIN(u - 3, H - 10);
            CGRect cf = round ? CGRectMake(CGRectGetMidX(k.frame) - d / 2, y + (H - d) / 2 - 2, d, d)
                              : CGRectMake(k.frame.origin.x + 3, y + (H - d) / 2 - 2, w - 6, d);
            k.cap.frame = cf;
            CAGradientLayer *g = (CAGradientLayer *)k.cap.layer.sublayers.firstObject;
            g.frame = k.cap.bounds;
            g.cornerRadius = d / 2;
            k.cap.layer.cornerRadius = d / 2;
            k.lbl.frame = CGRectInset(k.cap.bounds, 3, 0);
            UIView *dg = [k.cap viewWithTag:9];
            dg.frame = CGRectMake(cf.size.width - 12, 1, 10, 10);
        }
        // phím rìa: ô chạm kéo dài tới mép (gõ trúng dễ hơn)
        if (row.count) {
            KBKey *f = row.firstObject, *l = row.lastObject;
            f.frame = CGRectMake(0, f.frame.origin.y, CGRectGetMaxX(f.frame), H);
            l.frame = CGRectMake(l.frame.origin.x, l.frame.origin.y, W - l.frame.origin.x, H);
        }
    }
}

- (CGRect)globeFrame {
    for (NSArray *row in _rows) for (KBKey *k in row) if (k.kind == KBKGlobe) return k.frame;
    return CGRectZero;
}

- (KBKey *)_keyAt:(CGPoint)p {
    CGFloat H = [KBKeysView rowHeight];
    NSInteger r = (NSInteger)floor(p.y / H);
    r = MAX(0, MIN((NSInteger)_rows.count - 1, r));
    KBKey *best = nil; CGFloat bd = CGFLOAT_MAX;
    for (KBKey *k in _rows[r]) {
        if (p.x >= CGRectGetMinX(k.frame) && p.x < CGRectGetMaxX(k.frame)) return k;
        CGFloat d = fabs(p.x - CGRectGetMidX(k.frame));
        if (d < bd) { bd = d; best = k; }
    }
    return best;
}

- (NSInteger)_rowOf:(KBKey *)key {
    for (NSUInteger r = 0; r < _rows.count; r++) if ([_rows[r] containsObject:key]) return (NSInteger)r;
    return -1;
}

#pragma mark - Hiệu ứng

- (void)_press:(KBKey *)k down:(BOOL)down {
    [UIView animateWithDuration:down ? 0.05 : 0.12 animations:^{
        k.cap.transform = down ? CGAffineTransformMakeTranslation(0, 2) : CGAffineTransformIdentity;
        k.cap.alpha = down ? 0.82 : 1;
    }];
}

- (void)_showPopup:(KBKey *)k text:(NSString *)t {
    if (!k || k.kind != KBKChar) { _popup.hidden = YES; return; }
    CGRect c = k.cap.frame;
    CGFloat w = MAX(c.size.width * 1.35, 44), h = 50;
    _popup.frame = CGRectMake(CGRectGetMidX(c) - w / 2, c.origin.y - h - 4, w, h);
    if (_popup.frame.origin.x < 2) _popup.frame = CGRectOffset(_popup.frame, 2 - _popup.frame.origin.x, 0);
    if (CGRectGetMaxX(_popup.frame) > self.bounds.size.width - 2) _popup.frame = CGRectOffset(_popup.frame, self.bounds.size.width - 2 - CGRectGetMaxX(_popup.frame), 0);
    _popupLbl.frame = _popup.bounds;
    _popupLbl.text = t;
    _popup.hidden = NO;
    [self bringSubviewToFront:_popup];
}

#pragma mark - Chạm

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    // gõ nhanh: phím trước chưa nhả mà đã chạm phím mới → gõ luôn phím trước
    for (UITouch *t in _touches.keyEnumerator.allObjects) {
        KBTouch *s = [_touches objectForKey:t];
        if (s.mode == 0 && s.key.kind == KBKChar) { [self _commit:s]; [_touches removeObjectForKey:t]; }
    }
    for (UITouch *t in touches) {
        CGPoint p = [t locationInView:self];
        KBKey *k = [self _keyAt:p];
        if (!k || k.kind == KBKGlobe) continue;
        KBTouch *s = [KBTouch new];
        s.key = k; s.start = s.last = p;
        [_touches setObject:s forKey:t];
        [self _press:k down:YES];
        [self.delegate keysTap];
        if (k.kind == KBKChar) [self _showPopup:k text:k.label];
        if (k.kind == KBKDel) {
            [self.delegate keysDeleteOnce];
            __weak typeof(self) ws = self; __weak KBTouch *wsS = s;
            s.timer = [NSTimer scheduledTimerWithTimeInterval:0.45 repeats:NO block:^(NSTimer *tm) { [ws _startRepeat:wsS]; }];
        }
    }
}

- (void)_startRepeat:(KBTouch *)s {
    if (!s || s.mode != 0) return;
    __weak typeof(self) ws = self; __weak KBTouch *wsS = s;
    s.timer = [NSTimer scheduledTimerWithTimeInterval:0.075 repeats:YES block:^(NSTimer *tm) {
        KBTouch *x = wsS;
        if (!x || x.mode != 0) { [tm invalidate]; return; }
        x.repeats++;
        if (x.repeats > 14) {
            if (x.repeats % 3 == 0) [ws.delegate keysDeleteWordOnce];   // giữ lâu: xoá theo từ
        } else [ws.delegate keysDeleteOnce];
    }];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *t in touches) {
        KBTouch *s = [_touches objectForKey:t];
        if (!s) continue;
        CGPoint p = [t locationInView:self];
        CGFloat dx = p.x - s.start.x, dy = p.y - s.start.y;
        KBKey *k = s.key;
        if (s.mode == 0) {
            if (k.kind == KBKDel) {
                if (self.deleteDrag && s.repeats == 0 && dx < -14) {
                    [s.timer invalidate]; s.timer = nil;
                    s.mode = 3;
                    [self.delegate keysDeleteDragBegan];
                }
            } else if (k.digit && dy < -18 && fabs(dx) < 22) {
                s.mode = 2;
                [self _showPopup:k text:k.digit];
            } else if (self.swipeCursor && (k.kind == KBKChar || k.kind == KBKSpace) && (fabs(dx) > 16 || fabs(dy) > 22)) {
                s.mode = 1;
                _popup.hidden = YES;
                [self _press:k down:NO];
                s.last = p;
            }
        }
        if (s.mode == 1) {
            s.accX += p.x - s.last.x; s.accY += p.y - s.last.y; s.last = p;
            NSInteger nx = (NSInteger)(s.accX / 9.0), ny = (NSInteger)(s.accY / 26.0);
            if (nx && fabs(s.accY) < 26 * 1.2) ny = 0;
            if (ny && fabs(s.accX) < 9 * 2.5) nx = 0;
            if (nx || ny) {
                s.accX -= nx * 9.0; s.accY -= ny * 26.0;
                [self.delegate keysCursorX:nx y:ny];
            }
        } else if (s.mode == 3) {
            NSInteger n = dx < -14 ? (NSInteger)((-dx - 14) / 24.0) + 1 : 0;
            if (n != s.dragN) { s.dragN = n; [self.delegate keysDeleteDragWords:n]; }
        } else if (s.mode == 2 && (dy > -10 || fabs(dx) > 30)) {
            s.mode = 0;   // kéo ngược lại: thôi ra số
            [self _showPopup:k text:k.label];
        }
    }
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *t in touches) {
        KBTouch *s = [_touches objectForKey:t];
        if (!s) continue;
        [self _commit:s];
        [_touches removeObjectForKey:t];
    }
    if (!_touches.count) _popup.hidden = YES;
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    for (UITouch *t in touches) {
        KBTouch *s = [_touches objectForKey:t];
        [s.timer invalidate];
        if (s) [self _press:s.key down:NO];
        if (s.mode == 3) [self.delegate keysDeleteDragEnd:0];
        if (s.mode == 1) [self.delegate keysCursorEnd];
        [_touches removeObjectForKey:t];
    }
    _popup.hidden = YES;
}

- (void)_commit:(KBTouch *)s {
    [s.timer invalidate]; s.timer = nil;
    KBKey *k = s.key;
    [self _press:k down:NO];
    _popup.hidden = YES;
    switch (s.mode) {
        case 1: [self.delegate keysCursorEnd]; return;
        case 2: [self.delegate keysType:k.digit]; return;
        case 3: [self.delegate keysDeleteDragEnd:s.dragN]; return;
    }
    switch (k.kind) {
        case KBKChar:
            [self.delegate keysType:k.value];
            if (self.shift == 1 && self.plane == 0) { self.shift = 0; [self rebuild]; [self.delegate keysShiftChanged]; }
            break;
        case KBKSpace: [self.delegate keysSpace]; break;
        case KBKRet: [self.delegate keysReturn]; break;
        case KBKShift: {
            NSTimeInterval now = NSDate.timeIntervalSinceReferenceDate;
            if (self.shift == 2) self.shift = 0;
            else if (self.shift == 1) self.shift = (now - _lastShiftTap < 0.35) ? 2 : 0;
            else self.shift = 1;
            _lastShiftTap = now;
            [self rebuild];
            [self.delegate keysShiftChanged];
            break;
        }
        case KBKNum: self.plane = 1; [self rebuild]; [self.delegate keysPlaneChanged]; break;
        case KBKAbc: self.plane = 0; [self rebuild]; [self.delegate keysPlaneChanged]; break;
        case KBKSym: self.plane = 2; [self rebuild]; [self.delegate keysPlaneChanged]; break;
        default: break;
    }
}
@end
