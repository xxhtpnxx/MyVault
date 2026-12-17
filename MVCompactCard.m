#import "MVCompactCard.h"
#import "MVPriceChange.h"
#import "MVCardCell.h"
#import "MVStore.h"
#import "MVShared.h"

// Cỡ chỉnh trong Cài đặt → Giao diện gọn
static CGFloat gCCChip = 11, gCCAct = 34, gCCIcon = 24, gCCThumb = 84;

// Nút nhìn nhỏ nhưng vùng chạm rộng hơn cho dễ bấm
@interface MVHitButton : UIButton
@property (nonatomic) CGFloat hitOutset;
@end
@implementation MVHitButton
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)e {
    if (self.hidden || !self.enabled || self.alpha < 0.05) return NO;
    CGFloat o = MAX(self.hitOutset, (40 - MIN(self.bounds.size.width, self.bounds.size.height)) / 2);   // chạm ít nhất ~40pt
    return CGRectContainsPoint(CGRectInset(self.bounds, -o, -o), p);
}
@end

static UILabel *MVCCLabel(CGFloat size, UIFontWeight w) {
    UILabel *l = [UILabel new];
    l.font = [UIFont systemFontOfSize:size weight:w];
    return l;
}

// icon nút xem nhiều ảnh: ô ảnh 8 màu xoay quanh tâm + núi trắng, khung neon xanh ngọc → hồng phía sau
static UIImage *MVCCPhotoIcon(CGFloat side) {
    static NSCache *cache;
    if (!cache) cache = [NSCache new];
    NSNumber *key = @(round(side * 2));
    UIImage *hit = [cache objectForKey:key];
    if (hit) return hit;
    UIImage *img = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef cg = ctx.CGContext;
        CGFloat k = side / 20.0;
        CGContextScaleCTM(cg, k, k);
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        // khung neon phía sau
        UIBezierPath *back = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(5, 1, 14, 13) cornerRadius:3.5];
        NSArray *neon = @[ (id)[UIColor colorWithRed:0 green:0.94 blue:1 alpha:1].CGColor, (id)[UIColor colorWithRed:1 green:0.30 blue:0.85 alpha:1].CGColor ];
        CGGradientRef ng = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)neon, NULL);
        CGContextSaveGState(cg);
        CGContextSetShadowWithColor(cg, CGSizeZero, 1.6, [UIColor colorWithRed:0.4 green:0.6 blue:1 alpha:0.9].CGColor);
        CGContextSetLineWidth(cg, 1.5);
        CGContextAddPath(cg, back.CGPath);
        CGContextReplacePathWithStrokedPath(cg);
        CGContextClip(cg);
        CGContextDrawLinearGradient(cg, ng, CGPointMake(5, 1), CGPointMake(19, 14), 0);
        CGContextRestoreGState(cg);
        CGGradientRelease(ng);
        CGColorSpaceRelease(cs);
        [[UIColor colorWithRed:0 green:0.94 blue:1 alpha:1] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(14.2, 3.5, 2.2, 2.2)] fill];
        // ô ảnh phía trước: 8 lát màu quanh tâm
        UIBezierPath *front = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(1, 5, 14, 14) cornerRadius:3.5];
        CGContextSaveGState(cg);
        [front addClip];
        unsigned int cols[8] = { 0xE5484D, 0xF0913A, 0xF2D04A, 0x8BC34A, 0x4CB08F, 0x4A8FE0, 0x6B57C8, 0xB455A8 };
        for (int n = 0; n < 8; n++) {
            CGFloat a0 = 2 * M_PI * n / 8 - M_PI_2, a1 = 2 * M_PI * (n + 1) / 8 - M_PI_2;
            UIBezierPath *w = [UIBezierPath bezierPath];
            [w moveToPoint:CGPointMake(8, 12)];
            [w addArcWithCenter:CGPointMake(8, 12) radius:11 startAngle:a0 endAngle:a1 clockwise:YES];
            [w closePath];
            unsigned int c = cols[n];
            [[UIColor colorWithRed:((c >> 16) & 0xFF) / 255.0 green:((c >> 8) & 0xFF) / 255.0 blue:(c & 0xFF) / 255.0 alpha:1] setFill];
            [w fill];
        }
        [UIColor.whiteColor setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(9, 7.8, 3, 3)] fill];
        UIBezierPath *m = [UIBezierPath bezierPath];
        [m moveToPoint:CGPointMake(3.2, 17)];
        [m addLineToPoint:CGPointMake(6.7, 13.2)];
        [m addLineToPoint:CGPointMake(9, 15.6)];
        [m addLineToPoint:CGPointMake(10.4, 14.2)];
        [m addLineToPoint:CGPointMake(13.6, 17)];
        [m closePath];
        [m fill];
        CGContextRestoreGState(cg);
    }];
    img = [img imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    [cache setObject:img forKey:key];
    return img;
}


// ---- ô đầu tin chữ: nhận ra loại nội dung (số điện thoại, link, địa chỉ, OTP, số TK, hẹn giờ, email, khách cần thuê, giá, mẫu) ----
static NSString *MVKFirst(NSString *pat, NSString *t, NSUInteger group, NSRegularExpressionOptions opt) {
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pat options:opt error:nil];
    NSTextCheckingResult *m = [re firstMatchInString:t options:0 range:NSMakeRange(0, t.length)];
    if (!m || [m rangeAtIndex:group].location == NSNotFound) return nil;
    return [t substringWithRange:[m rangeAtIndex:group]];
}
static BOOL MVKHas(NSString *pat, NSString *t) { return MVKFirst(pat, t, 0, NSRegularExpressionCaseInsensitive) != nil; }
static NSString *MVKDigits(NSString *s) {
    return [[s componentsSeparatedByCharactersInSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet] componentsJoinedByString:@""];
}
// {kind, value, label, sym, color}
static NSDictionary *MVKindOf(NSString *t) {
    if (!t.length) return nil;
    NSRegularExpressionOptions ci = NSRegularExpressionCaseInsensitive;
    NSString *v;
    if (MVKHas(@"\\b(otp|mã xác (nhận|thực)|ma xac nhan|verification|code)\\b", t) && (v = MVKFirst(@"\\b(\\d{4,8})\\b", t, 1, 0)))
        return @{ @"kind": @"otp", @"value": v, @"label": v, @"sym": @"key.fill", @"color": @0xF5E04A };
    if (MVKHas(@"(stk|số tài khoản|so tai khoan|ngân hàng|bank|vietcombank|techcombank|mb ?bank|bidv|agribank|vpbank|tpbank|acb)", t)
        && (v = MVKFirst(@"\\b(\\d[\\d ]{6,18}\\d)\\b", t, 1, 0)) && MVKDigits(v).length >= 8 && MVKDigits(v).length <= 19) {
        NSString *d = MVKDigits(v);
        return @{ @"kind": @"bank", @"value": d, @"label": [@"…" stringByAppendingString:[d substringFromIndex:d.length - 4]], @"sym": @"building.columns.fill", @"color": @0x7FE3F0 };
    }
    if ((v = MVKFirst(@"(?:\\+84|0)[\\s.-]?\\d(?:[\\s.-]?\\d){7,9}", t, 0, 0))) {
        NSString *d = MVKDigits(v);
        if ([d hasPrefix:@"84"]) d = [@"0" stringByAppendingString:[d substringFromIndex:2]];
        if (d.length >= 9 && d.length <= 11)
            return @{ @"kind": @"phone", @"value": d, @"label": [@"…" stringByAppendingString:[d substringFromIndex:d.length - 4]], @"sym": @"phone.fill", @"color": @0x7CF2B0 };
    }
    if ((v = MVKFirst(@"(https?://|www\\.)[^\\s]+", t, 0, ci))) {
        NSString *host = MVKFirst(@"(?:https?://)?(?:www\\.|m\\.)?([^/\\s:]+)", v, 1, ci) ?: v;
        NSArray *parts = [host componentsSeparatedByString:@"."];
        NSString *name = parts.count >= 2 ? parts[parts.count - 2] : host;
        if ([name isEqualToString:@"com"] && parts.count >= 3) name = parts[parts.count - 3];
        return @{ @"kind": @"link", @"value": v, @"label": name, @"sym": @"link", @"color": @0x9EC5FF };
    }
    if ((v = MVKFirst(@"[A-Z0-9._%+-]+@[A-Z0-9.-]+\\.[A-Z]{2,}", t, 0, ci))) {
        NSString *dom = [[v componentsSeparatedByString:@"@"].lastObject componentsSeparatedByString:@"."].firstObject;
        return @{ @"kind": @"email", @"value": v, @"label": dom ?: @"email", @"sym": @"envelope.fill", @"color": @0xB8D4F0 };
    }
    if (MVKHas(@"(hẹn|hen|lúc|luc|xem nhà|xem nha|đi xem|di xem)", t) && (v = MVKFirst(@"\\b(\\d{1,2})\\s?(?:h|giờ|:)\\s?(\\d{2})?\\b", t, 0, ci)))
        return @{ @"kind": @"date", @"value": v, @"label": [v stringByReplacingOccurrencesOfString:@" " withString:@""], @"sym": @"calendar", @"color": @0xD9B8FF };
    if (MVKHas(@"(khách|khach)\\s*(cần|can|tìm|tim|muốn|muon)|(cần|can|tìm|tim)\\s*thuê", t)) {
        NSString *price = MVKFirst(@"(\\d+(?:[.,]\\d+)?)\\s*(tr|triệu|trieu)", t, 0, ci);
        return @{ @"kind": @"client", @"value": t, @"label": price ? [MVKDigits(price) stringByAppendingString:@"tr"] : @"khách", @"sym": @"person.fill", @"color": @0x7FD8FF };
    }
    if ((v = MVKFirst(@"(ngõ|ngo|ngách|ngach|hẻm|kiệt|số nhà|so nha)\\s*\\d+[^,\\n]{0,24}", t, 0, ci))) {
        NSString *lab = MVKFirst(@"^(\\S+\\s*\\d+)", v, 1, 0) ?: v;
        return @{ @"kind": @"map", @"value": v, @"label": lab.capitalizedString, @"sym": @"mappin.and.ellipse", @"color": @0xFFC38A };
    }
    if ([t rangeOfString:@"{"].location != NSNotFound && [t rangeOfString:@"}"].location != NSNotFound)
        return @{ @"kind": @"template", @"value": t, @"label": @"Mẫu", @"sym": @"pencil", @"color": @0xF5D78A };
    if ((v = MVKFirst(@"(\\d+(?:[.,]\\d+)?)\\s*(tr|triệu|trieu)\\b", t, 0, ci)))
        return @{ @"kind": @"price", @"value": v, @"label": [MVKDigits(MVKFirst(@"\\d+(?:[.,]\\d+)?", v, 0, 0) ?: v) stringByAppendingString:@"tr"], @"sym": @"tag.fill", @"color": @0xFF6B6B };
    NSString *first = [[t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] substringToIndex:MIN((NSUInteger)1, t.length)].uppercaseString;
    return @{ @"kind": @"note", @"value": t, @"label": first ?: @"", @"sym": @"", @"color": @0xC9A6FF };
}
static UIColor *MVKColor(NSNumber *n) {
    unsigned int c = n.unsignedIntValue;
    return [UIColor colorWithRed:((c >> 16) & 0xFF) / 255.0 green:((c >> 8) & 0xFF) / 255.0 blue:(c & 0xFF) / 255.0 alpha:1];
}

static UIImage *MVCCSym(NSString *name, CGFloat pt, UIImageSymbolWeight w) {
    UIImage *i = [UIImage systemImageNamed:name withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:pt weight:w]];
    return i ?: [UIImage systemImageNamed:@"circle.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:pt * 0.6 weight:w]];
}

// nút viền neon vuông góc: nền tối pha màu, viền + biểu tượng cùng màu
static MVHitButton *MVCCIcon(NSString *sym) {
    MVHitButton *b = [MVHitButton buttonWithType:UIButtonTypeCustom];
    b.layer.cornerRadius = 5;
    b.layer.cornerCurve = kCACornerCurveContinuous;
    b.layer.borderWidth = 1.5;
    b.accessibilityIdentifier = sym;
    b.translatesAutoresizingMaskIntoConstraints = NO;
    return b;
}

static void MVCCTint(UIButton *b, UIColor *c) {
    b.tintColor = MVBtnFG(c);
    b.layer.borderColor = c.CGColor;
    b.backgroundColor = MVBtnBG(c);
    [b setTitleColor:MVBtnFG(c) forState:UIControlStateNormal];
    MVKeyfy(b, nil);
}

static MVHitButton *MVCCAct(void) {
    MVHitButton *b = [MVHitButton buttonWithType:UIButtonTypeCustom];
    b.hitOutset = 4;
    b.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    b.titleLabel.minimumScaleFactor = 0.7;
    b.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    b.contentEdgeInsets = UIEdgeInsetsMake(0, 4, 0, 4);
    b.layer.cornerRadius = 6;
    b.layer.cornerCurve = kCACornerCurveContinuous;
    b.layer.borderWidth = 1.5;
    b.translatesAutoresizingMaskIntoConstraints = NO;
    return b;
}

#pragma mark - Nội dung tin khi mở (chỉ hiển thị, không đổi tin gốc)

// các dòng có chữ (bỏ dòng trống) — dán vẫn dùng tin gốc nguyên vẹn
static NSArray<NSString *> *MVCCLines(NSString *text) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *l in [text ?: @"" componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *t = [l stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (t.length) [out addObject:[l stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \t\r"]]];
    }
    return out;
}

// tô màu giá · m² · tầng · PN · số điện thoại, giữ nguyên chữ
static NSAttributedString *MVCCColoredBody(NSString *s, UIColor *txt) {
    UIFont *f = [UIFont systemFontOfSize:13], *bf = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
    NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:s ?: @""
        attributes:@{ NSFontAttributeName: f, NSForegroundColorAttributeName: txt }];
    NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
    ps.lineSpacing = 2;
    [a addAttribute:NSParagraphStyleAttributeName value:ps range:NSMakeRange(0, a.length)];
    static NSArray *rules;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSRegularExpressionOptions o = NSRegularExpressionCaseInsensitive;
        NSRegularExpression *(^R)(NSString *) = ^(NSString *p) { return [NSRegularExpression regularExpressionWithPattern:p options:o error:nil]; };
        rules = @[
            @[ R(@"(?:\\+?84|\\b0)(?:[ .\\-]?\\d){9}\\b"), @0 ],
            @[ R(@"\\d+(?:[.,]\\d+)?\\s*(?:tr|triệu|trieu|tỷ|tỉ|ty|k)(?![\\p{L}])"), @1 ],
            @[ R(@"\\d+(?:[.,]\\d+)?\\s*(?:m2|m²)"), @2 ],
            @[ R(@"\\d+(?:[.,]\\d+)?\\s*(?:tầng|tang|lầu)(?![\\p{L}])"), @3 ],
            @[ R(@"\\d+\\s*(?:pn|phòng ngủ|ngủ)(?![\\p{L}])"), @4 ],
        ];
    });
    NSArray *colors = @[ [UIColor colorWithRed:0.52 green:0.72 blue:0.92 alpha:1], MVColorSpecPrice, MVColorSpecArea, MVColorSpecFloor, MVColorSpecPN ];
    NSMutableIndexSet *used = [NSMutableIndexSet indexSet];
    for (NSArray *r in rules) {
        NSRegularExpression *re = r[0];
        if (!re) continue;
        UIColor *c = colors[[r[1] integerValue]];
        for (NSTextCheckingResult *m in [re matchesInString:a.string options:0 range:NSMakeRange(0, a.length)]) {
            if ([used intersectsIndexesInRange:m.range]) continue;   // số điện thoại không bị tô nhầm thành giá
            [used addIndexesInRange:m.range];
            [a addAttributes:@{ NSForegroundColorAttributeName: c, NSFontAttributeName: bf } range:m.range];
        }
    }
    return a;
}

// chung cư / căn hộ: thư mục CC… hoặc tin có chữ chung cư / căn hộ (thư mục NC… thì không)
static BOOL MVCCIsApartment(NSString *folder, NSString *text) {
    NSString *f = [folder.uppercaseString stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if ([f hasPrefix:@"CC"]) return YES;
    if ([f hasPrefix:@"NC"] || [f hasPrefix:@"MB"]) return NO;
    if (!text.length) return NO;
    static NSRegularExpression *re;
    if (!re) re = [NSRegularExpression regularExpressionWithPattern:@"chung\\s*c[ưu]|căn\\s*hộ|can\\s*ho|chcc|\\bccmn\\b|\\bcc\\b|studio|duplex|penthouse|officetel|tòa|toà"
                                                             options:NSRegularExpressionCaseInsensitive error:nil];
    return [re firstMatchInString:text options:0 range:NSMakeRange(0, text.length)] != nil;
}

#pragma mark - Đọc thông số

// [[loại, chữ]] — loại: price area floor | lift car sofa mt pn
static NSArray<NSArray<NSString *> *> *MVCCSpecs(NSString *text, NSArray **extrasOut) {
    if (extrasOut) *extrasOut = @[];
    if (!text.length) return @[];
    static NSArray<NSArray *> *mainRules, *extraRules;
    static dispatch_once_t o;
    dispatch_once(&o, ^{
        NSRegularExpressionOptions ci = NSRegularExpressionCaseInsensitive;
        NSRegularExpression *(^re)(NSString *) = ^(NSString *p) { return [NSRegularExpression regularExpressionWithPattern:p options:ci error:nil]; };
        mainRules = @[
            @[@"price", re(@"(\\d+(?:[.,]\\d+)?)\\s*(?:tr|triệu|trieu|củ)(?![a-zà-ỹ])"), @"%@tr"],
            @[@"price", re(@"(\\d+(?:[.,]\\d+)?)\\s*(?:tỷ|tỉ)(?![a-zà-ỹ])"), @"%@ tỷ"],
            @[@"area", re(@"(\\d+(?:[.,]\\d+)?)\\s*(?:m²|m2)"), @"%@m²"],
            @[@"floor", re(@"(\\d+)\\s*(?:tầng|tang|tấm)(?![a-zà-ỹ])"), @"%@ tầng"],
        ];
        extraRules = @[
            @[@"lift", re(@"(?<!không\\s)(?<!ko\\s)thang\\s*máy|(?<!không\\s)thang may"), @"Thang máy"],
            @[@"car", re(@"(?:slot|chỗ\\s*(?:để|đỗ)|đỗ|để)\\s*(?:xe\\s*)?(?:ô\\s*tô|ôtô|oto|o\\s*to|xe\\s*hơi)|(?:ô\\s*tô|ôtô|oto)\\s*(?:đỗ|vào|tránh|đỗ cửa)|gara|garage"), @"Slot ô tô"],
            @[@"sofa", re(@"full\\s*(?:đồ|nội\\s*thất|nt)|đủ\\s*đồ|(?:nội\\s*thất|nt)\\s*(?:đầy\\s*đủ|full)|đầy\\s*đủ\\s*nội\\s*thất"), @"Full đồ"],
            @[@"mt", re(@"(?:mặt\\s*tiền|mt)\\s*(?:rộng\\s*)?(\\d+(?:[.,]\\d+)?)\\s*m(?![a-zà-ỹ²2])"), @"MT %@m"],
            @[@"pn", re(@"(\\d+)\\s*(?:pn|phòng\\s*ngủ|ngủ)(?![a-zà-ỹ])"), @"%@PN"],
        ];
    });
    NSRange all = NSMakeRange(0, text.length);
    NSMutableArray *main = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    for (NSArray *r in mainRules) {
        if ([seen containsObject:r[0]]) continue;
        NSTextCheckingResult *m = [r[1] firstMatchInString:text options:0 range:all];
        if (!m || m.numberOfRanges < 2 || [m rangeAtIndex:1].location == NSNotFound) continue;
        NSString *v = [[text substringWithRange:[m rangeAtIndex:1]] stringByReplacingOccurrencesOfString:@"," withString:@"."];
        [main addObject:@[r[0], [NSString stringWithFormat:r[2], v]]];
        [seen addObject:r[0]];
    }
    // thứ tự: giá · m² · tầng
    [main sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) {
        NSArray *ord = @[@"price", @"area", @"floor"];
        return [@([ord indexOfObject:a[0]]) compare:@([ord indexOfObject:b[0]])];
    }];
    NSMutableArray *extra = [NSMutableArray array];
    for (NSArray *r in extraRules) {
        NSTextCheckingResult *m = [r[1] firstMatchInString:text options:0 range:all];
        if (!m) continue;
        NSString *label = r[2];
        if ([label containsString:@"%@"]) {
            if (m.numberOfRanges < 2 || [m rangeAtIndex:1].location == NSNotFound) continue;
            label = [NSString stringWithFormat:label, [text substringWithRange:[m rangeAtIndex:1]]];
        }
        [extra addObject:@[r[0], label]];
    }
    if (extrasOut) *extrasOut = extra;
    return main;
}

static NSString *MVCCSymFor(NSString *kind) {
    static NSDictionary *d;
    if (!d) d = @{ @"price": @"tag.fill", @"area": @"arrow.up.left.and.arrow.down.right", @"floor": @"square.stack.3d.up.fill",
                   @"lift": @"arrow.up.arrow.down.square.fill", @"car": @"car.fill", @"sofa": @"sofa.fill",
                   @"mt": @"arrow.left.and.right", @"pn": @"bed.double.fill" };
    return d[kind] ?: @"circle.fill";
}

static UIColor *MVCCColorFor(NSString *kind) {
    if ([kind isEqualToString:@"price"]) return MVColorSpecPrice;
    if ([kind isEqualToString:@"area"]) return MVColorSpecArea;
    if ([kind isEqualToString:@"floor"]) return MVColorSpecFloor;
    // thông số phụ: màu riêng từng chữ (Cài đặt) > 1 màu chung cho tất cả > mặc định từng chữ
    static NSDictionary *roles;
    if (!roles) roles = @{ @"lift": @30, @"car": @31, @"sofa": @32, @"mt": @33, @"pn": @34 };
    NSNumber *r = roles[kind];
    if (r && MVHasCustomColor(r.intValue)) return MVThemeColor(r.intValue);
    if (MVHasCustomColor(25)) return MVColorSpecExtra;
    return r ? MVThemeColor(r.intValue) : MVColorSubText;
}

#pragma mark - Ô ảnh trong lưới

@interface MVCCTile : UIView
@property (nonatomic, strong) UIImageView *image;
@property (nonatomic, strong) MVHitButton *tick, *zoom;
@end
@implementation MVCCTile
- (instancetype)init {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.layer.cornerRadius = MIN(gMVThumbRadius, 10);
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.clipsToBounds = YES;
    self.backgroundColor = [UIColor colorWithWhite:0.16 alpha:1];
    _image = [UIImageView new];
    _image.contentMode = UIViewContentModeScaleAspectFill;
    _image.clipsToBounds = YES;
    _image.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_image];
    _tick = [MVHitButton buttonWithType:UIButtonTypeCustom];
    _tick.hitOutset = 10;
    _tick.layer.cornerRadius = 12;
    _tick.layer.borderWidth = 2;
    _tick.layer.borderColor = UIColor.whiteColor.CGColor;
    _tick.titleLabel.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightHeavy];
    _tick.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_tick];
    _zoom = [MVHitButton buttonWithType:UIButtonTypeCustom];
    _zoom.hitOutset = 6;
    _zoom.layer.cornerRadius = 5;
    _zoom.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
    _zoom.tintColor = UIColor.whiteColor;
    [_zoom setImage:MVCCSym(@"arrow.up.left.and.arrow.down.right", 10, UIImageSymbolWeightBold) forState:UIControlStateNormal];
    _zoom.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_zoom];
    NSLayoutConstraint *h = [self.heightAnchor constraintEqualToConstant:74];
    h.priority = 999;
    [NSLayoutConstraint activateConstraints:@[
        h,
        [_image.topAnchor constraintEqualToAnchor:self.topAnchor], [_image.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [_image.leadingAnchor constraintEqualToAnchor:self.leadingAnchor], [_image.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_tick.topAnchor constraintEqualToAnchor:self.topAnchor constant:4], [_tick.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-4],
        [_tick.widthAnchor constraintEqualToConstant:24], [_tick.heightAnchor constraintEqualToConstant:24],
        [_zoom.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:4], [_zoom.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-4],
        [_zoom.widthAnchor constraintEqualToConstant:24], [_zoom.heightAnchor constraintEqualToConstant:24],
    ]];
    return self;
}
@end

#pragma mark - Thẻ

@implementation MVCompactCard {
    UIView *_card, *_thumbBox, *_textZone;
    MVHitButton *_photoTick, *_up, *_down, *_view;
    UIStackView *_moveCol;
    UIImageView *_thumb, *_ph;
    UILabel *_title, *_extra, *_meta, *_pickLabel, *_body, *_preview;
    MVHitButton *_linesBtn;
    UIStackView *_headRow;
    NSLayoutConstraint *_linesH;
    MVHitButton *_countBtn, *_check, *_share, *_more, *_pickAll, *_collapse, *_textTick;
    UIStackView *_vstack, *_chips, *_gridHead, *_grid, *_actions;
    NSArray<MVHitButton *> *_actBtns;
    NSMutableArray<NSLayoutConstraint *> *_iconSizes, *_actHeights;
    NSLayoutConstraint *_thumbW, *_thumbH, *_countH, *_textTickW, *_textTickH, *_photoTickW, *_photoTickH;
    UIStackView *_strip;
    UIView *_metaLine;                                     // đường kẻ ngăn dòng thư mục · ngày · giờ với nội dung tin
    UIView *_seg;                                          // khối 3 nấc: ☰ chữ · 🖼 ảnh · ✓✓ tất cả
    MVHitButton *_segText, *_segPhoto, *_segAll;
    UILabel *_numBox;                                      // số thứ tự dưới ảnh
    NSLayoutConstraint *_numH, *_segH, *_segW, *_numWrapH;
    BOOL _hasText, _tickT, _tickP;
    UIView *_kindBubble;                                   // ô đầu tin chữ: icon trong ô màu nhạt + 1 chữ
    UIImageView *_kindIcon;
    UILabel *_kindLetter, *_kindLabel;
    NSDictionary *_kind;
    MVHitButton *_mergeBtn;
    NSArray<MVHitButton *> *_stripBtns;
    NSArray<NSLayoutConstraint *> *_pads;     // đệm trong thẻ: trên, dưới, trái, phải
    NSArray<NSLayoutConstraint *> *_gaps;     // khoảng cách thẻ: trên, dưới
    NSString *_photoUID;
    NSInteger _mode;
    NSUInteger _n;
    // thẻ gọn kiểu mới (gMVCardSlim)
    BOOL _slim;
    UIView *_thumbCol;
    UILabel *_kindChip, *_numHead, *_dayLabel;
    UIStackView *_imgStrip;
    NSArray<UIImageView *> *_stripIVs;
    NSLayoutConstraint *_cardTopDay;
    MVHitButton *_call;                                    // 📞 gọi (tin có SĐT)
    UIView *_rowGap;                                       // khoảng trống giữa hàng nút (chạm = dán)
    UILabel *_moreLbl;                                     // "+N" trên ảnh thứ 4
    NSArray<NSString *> *_phones;
    BOOL _plain;                                           // tin chữ kiểu thường (gMVPlainText)
    UIStackView *_metaRow;
    CGFloat _ic;                                           // cỡ icon hàng nút (to hơn khi gMVBigIcons)
}

+ (void)setChipFont:(CGFloat)font actionHeight:(CGFloat)actH iconSize:(CGFloat)icon thumbSize:(CGFloat)thumb {
    if (font > 0) gCCChip = MIN(MAX(font, 8), 16);
    if (actH > 0) gCCAct = MIN(MAX(actH, 24), 48);
    if (icon > 0) gCCIcon = MIN(MAX(icon, 18), 36);
    if (thumb > 0) gCCThumb = MIN(MAX(thumb, 56), 120);
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid {
    if (!(self = [super initWithStyle:style reuseIdentifier:rid])) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    UIView *cv = self.contentView;
    _iconSizes = [NSMutableArray array];
    _actHeights = [NSMutableArray array];

    _card = [UIView new];
    _card.layer.cornerRadius = 12;
    _card.layer.cornerCurve = kCACornerCurveContinuous;
    _card.layer.borderWidth = 1;
    _card.translatesAutoresizingMaskIntoConstraints = NO;
    [cv addSubview:_card];

    // ảnh đại diện: chạm = chọn cả ảnh
    _thumbBox = [UIView new];
    _thumbBox.translatesAutoresizingMaskIntoConstraints = NO;
    _thumbBox.layer.cornerRadius = 7;
    _thumbBox.layer.cornerCurve = kCACornerCurveContinuous;
    _thumbBox.clipsToBounds = YES;
    _thumbBox.backgroundColor = [UIColor colorWithWhite:0.16 alpha:1];
    _thumb = [UIImageView new];
    _thumb.contentMode = UIViewContentModeScaleAspectFill;
    // cỡ ảnh gốc không được đẩy cỡ ô (ô ảnh ẩn ở tin chỉ có ảnh từng bị kéo cao theo ảnh)
    for (NSInteger ax = 0; ax < 2; ax++) {
        [_thumb setContentCompressionResistancePriority:1 forAxis:(UILayoutConstraintAxis)ax];
        [_thumb setContentHuggingPriority:1 forAxis:(UILayoutConstraintAxis)ax];
    }
    _thumb.clipsToBounds = YES;
    _thumb.translatesAutoresizingMaskIntoConstraints = NO;
    [_thumbBox addSubview:_thumb];
    _ph = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"text.alignleft"]];
    _ph.contentMode = UIViewContentModeCenter;
    _ph.translatesAutoresizingMaskIntoConstraints = NO;
    [_thumbBox addSubview:_ph];
    _kindBubble = [UIView new];
    _kindBubble.layer.cornerRadius = 10;
    _kindBubble.layer.cornerCurve = kCACornerCurveContinuous;
    _kindBubble.translatesAutoresizingMaskIntoConstraints = NO;
    _kindIcon = [UIImageView new];
    _kindIcon.contentMode = UIViewContentModeCenter;
    _kindIcon.translatesAutoresizingMaskIntoConstraints = NO;
    _kindLetter = [UILabel new];
    _kindLetter.font = [UIFont systemFontOfSize:20 weight:UIFontWeightHeavy];
    _kindLetter.textAlignment = NSTextAlignmentCenter;
    _kindLetter.translatesAutoresizingMaskIntoConstraints = NO;
    _kindLabel = [UILabel new];
    _kindLabel.font = [UIFont systemFontOfSize:10 weight:UIFontWeightHeavy];
    _kindLabel.textAlignment = NSTextAlignmentCenter;
    _kindLabel.adjustsFontSizeToFitWidth = YES;
    _kindLabel.minimumScaleFactor = 0.7;
    _kindLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [_thumbBox addSubview:_kindBubble];
    [_kindBubble addSubview:_kindIcon];
    [_kindBubble addSubview:_kindLetter];
    [_thumbBox addSubview:_kindLabel];
    [NSLayoutConstraint activateConstraints:@[
        [_kindBubble.centerXAnchor constraintEqualToAnchor:_thumbBox.centerXAnchor],
        [_kindBubble.centerYAnchor constraintEqualToAnchor:_thumbBox.centerYAnchor constant:-7],
        [_kindBubble.widthAnchor constraintEqualToAnchor:_thumbBox.widthAnchor multiplier:0.46],
        [_kindBubble.heightAnchor constraintEqualToAnchor:_kindBubble.widthAnchor],
        [_kindIcon.centerXAnchor constraintEqualToAnchor:_kindBubble.centerXAnchor], [_kindIcon.centerYAnchor constraintEqualToAnchor:_kindBubble.centerYAnchor],
        [_kindLetter.centerXAnchor constraintEqualToAnchor:_kindBubble.centerXAnchor], [_kindLetter.centerYAnchor constraintEqualToAnchor:_kindBubble.centerYAnchor],
        [_kindLabel.topAnchor constraintEqualToAnchor:_kindBubble.bottomAnchor constant:4],
        [_kindLabel.leadingAnchor constraintEqualToAnchor:_thumbBox.leadingAnchor constant:4],
        [_kindLabel.trailingAnchor constraintEqualToAnchor:_thumbBox.trailingAnchor constant:-4],
    ]];
    UILongPressGestureRecognizer *hold = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_thumbHeld:)];
    hold.minimumPressDuration = 0.4;
    [_thumbBox addGestureRecognizer:hold];
    // ô tick phần ảnh ở góc ảnh (chạm phần còn lại của ảnh = dán ảnh)
    _photoTick = [MVHitButton buttonWithType:UIButtonTypeCustom];
    _photoTick.hitOutset = 10;
    _photoTick.layer.cornerCurve = kCACornerCurveContinuous;
    _photoTick.translatesAutoresizingMaskIntoConstraints = NO;
    _photoTick.accessibilityLabel = @"Chọn phần ảnh";
    [_photoTick addTarget:self action:@selector(_photoTickTapped) forControlEvents:UIControlEventTouchUpInside];
    [_thumbBox addSubview:_photoTick];
    _thumbW = [_thumbBox.widthAnchor constraintEqualToConstant:gCCThumb];
    _thumbH = [_thumbBox.heightAnchor constraintEqualToConstant:gCCThumb];
    _thumbH.priority = 999;
    [NSLayoutConstraint activateConstraints:@[
        _thumbW, _thumbH,
        [_thumb.topAnchor constraintEqualToAnchor:_thumbBox.topAnchor], [_thumb.bottomAnchor constraintEqualToAnchor:_thumbBox.bottomAnchor],
        [_thumb.leadingAnchor constraintEqualToAnchor:_thumbBox.leadingAnchor], [_thumb.trailingAnchor constraintEqualToAnchor:_thumbBox.trailingAnchor],
        [_ph.centerXAnchor constraintEqualToAnchor:_thumbBox.centerXAnchor], [_ph.centerYAnchor constraintEqualToAnchor:_thumbBox.centerYAnchor],
        [_photoTick.bottomAnchor constraintEqualToAnchor:_thumbBox.bottomAnchor constant:-5], [_photoTick.trailingAnchor constraintEqualToAnchor:_thumbBox.trailingAnchor constant:-5],
        _photoTickW = [_photoTick.widthAnchor constraintEqualToConstant:gMVTickSize], _photoTickH = [_photoTick.heightAnchor constraintEqualToConstant:gMVTickSize],
    ]];
    [_thumbBox addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_thumbTapped)]];

    // tiêu đề + ○ chọn phần chữ
    _title = MVCCLabel(14, UIFontWeightBold);
    _title.numberOfLines = 2;
    [_title setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    _textTick = [MVHitButton buttonWithType:UIButtonTypeCustom];
    _textTick.hitOutset = 10;
    _textTick.layer.cornerRadius = 5;
    _textTick.layer.cornerCurve = kCACornerCurveContinuous;
    _textTick.layer.borderWidth = 1.5;
    _textTick.translatesAutoresizingMaskIntoConstraints = NO;
    _textTick.accessibilityLabel = @"Chọn phần chữ";
    _textTickW = [_textTick.widthAnchor constraintEqualToConstant:30];
    _textTickH = [_textTick.heightAnchor constraintEqualToConstant:30];
    _textTickW.active = _textTickH.active = YES;
    [_textTick addTarget:self action:@selector(_textTickTapped) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *titleRow = [[UIStackView alloc] initWithArrangedSubviews:@[ _title ]];
    titleRow.spacing = 6;
    titleRow.alignment = UIStackViewAlignmentTop;

    // thông số chính (có khung) + phụ (nhỏ)
    _chips = [UIStackView new];
    _chips.spacing = 4;
    _chips.alignment = UIStackViewAlignmentCenter;
    _extra = [UILabel new];
    _extra.numberOfLines = 2;
    // 1 dòng xem trước nội dung tin chữ (dưới thông số)
    _preview = [UILabel new];
    _preview.numberOfLines = 2;
    _preview.lineBreakMode = NSLineBreakByTruncatingTail;
    _preview.font = [UIFont systemFontOfSize:12];
    _preview.hidden = YES;
    [_preview setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

    // 🖼 n ▾ · #số · giờ · ✓ · chia sẻ · ···
    _countBtn = [MVHitButton buttonWithType:UIButtonTypeCustom];
    _countBtn.layer.cornerRadius = 5;
    _countBtn.layer.borderWidth = 1.5;
    _countBtn.titleLabel.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightBold];
    _countBtn.contentEdgeInsets = UIEdgeInsetsMake(0, 6, 0, 8);
    _countBtn.titleEdgeInsets = UIEdgeInsetsMake(0, 3, 0, -3);
    _countBtn.translatesAutoresizingMaskIntoConstraints = NO;
    _countH = [_countBtn.heightAnchor constraintEqualToConstant:gCCIcon];
    _countH.active = YES;
    [_countBtn setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_countBtn addTarget:self action:@selector(_countTapped) forControlEvents:UIControlEventTouchUpInside];
    // ≡ n dòng ▾ — mở / thu gọn toàn bộ nội dung chữ (tin chữ và tin đã gộp)
    _linesBtn = [MVHitButton buttonWithType:UIButtonTypeCustom];
    _linesBtn.layer.cornerRadius = 5;
    _linesBtn.layer.borderWidth = 1;
    _linesBtn.titleLabel.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightBold];
    _linesBtn.contentEdgeInsets = UIEdgeInsetsMake(0, 6, 0, 8);
    _linesBtn.titleEdgeInsets = UIEdgeInsetsMake(0, 3, 0, -3);
    _linesBtn.translatesAutoresizingMaskIntoConstraints = NO;
    _linesH = [_linesBtn.heightAnchor constraintEqualToConstant:gCCIcon];
    _linesH.active = YES;
    [_linesBtn setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_linesBtn setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_linesBtn addTarget:self action:@selector(_linesTapped) forControlEvents:UIControlEventTouchUpInside];
    _meta = [UILabel new];
    _meta.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightMedium];
    _meta.lineBreakMode = NSLineBreakByTruncatingTail;
    [_meta setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [_meta setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisHorizontal];
    _check = MVCCIcon(@"checkmark");
    [_check addTarget:self action:@selector(_checkTapped) forControlEvents:UIControlEventTouchUpInside];
    _share = MVCCIcon(@"square.and.arrow.up");
    [_share addTarget:self action:@selector(_shareTapped) forControlEvents:UIControlEventTouchUpInside];
    _more = MVCCIcon(@"ellipsis");
    _more.showsMenuAsPrimaryAction = YES;
    for (UIButton *b in @[ _check, _share, _more ]) {
        NSLayoutConstraint *w = [b.widthAnchor constraintEqualToConstant:gCCIcon], *h = [b.heightAnchor constraintEqualToConstant:gCCIcon];
        w.active = h.active = YES;
        [_iconSizes addObjectsFromArray:@[ w, h ]];
    }
    _check.hidden = YES;                                   // ✓ gom cũ: thay bằng khối 3 nấc
    // khối 3 nấc vuông góc: ☰ chữ · 🖼 ảnh · ✓✓ tất cả
    _seg = [UIView new];
    _seg.layer.borderWidth = 1;
    _seg.layer.cornerCurve = kCACornerCurveContinuous;
    _seg.clipsToBounds = YES;
    _segText = [MVHitButton buttonWithType:UIButtonTypeCustom];
    _segPhoto = [MVHitButton buttonWithType:UIButtonTypeCustom];
    _segAll = [MVHitButton buttonWithType:UIButtonTypeCustom];
    _segText.accessibilityLabel = @"Chọn phần chữ";
    _segPhoto.accessibilityLabel = @"Chọn phần ảnh";
    _segAll.accessibilityLabel = @"Chọn tất cả";
    [_segText addTarget:self action:@selector(_textTickTapped) forControlEvents:UIControlEventTouchUpInside];
    [_segPhoto addTarget:self action:@selector(_photoTickTapped) forControlEvents:UIControlEventTouchUpInside];
    [_segAll addTarget:self action:@selector(_checkTapped) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *segRow = [[UIStackView alloc] initWithArrangedSubviews:@[ _segText, _segPhoto, _segAll ]];
    segRow.spacing = 1;
    segRow.distribution = UIStackViewDistributionFillEqually;
    segRow.translatesAutoresizingMaskIntoConstraints = NO;
    [_seg addSubview:segRow];
    _segH = [_seg.heightAnchor constraintEqualToConstant:gCCIcon];
    [NSLayoutConstraint activateConstraints:@[
        [segRow.topAnchor constraintEqualToAnchor:_seg.topAnchor], [segRow.bottomAnchor constraintEqualToAnchor:_seg.bottomAnchor],
        [segRow.leadingAnchor constraintEqualToAnchor:_seg.leadingAnchor], [segRow.trailingAnchor constraintEqualToAnchor:_seg.trailingAnchor],
        _segH,
    ]];
    // khối 3 nấc co lại trước khi nút 📷 n / ≡ n bị cắt thành "…"
    _segW = [_seg.widthAnchor constraintEqualToConstant:gMVSegW * 3 + 2];
    _segW.priority = 700;
    _segW.active = YES;
    [_seg.widthAnchor constraintGreaterThanOrEqualToConstant:3 * 22 + 2].active = YES;
    [_seg setContentCompressionResistancePriority:700 forAxis:UILayoutConstraintAxisHorizontal];
    UIView *rowGap = [UIView new];
    [rowGap setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisHorizontal];
    [rowGap setContentCompressionResistancePriority:1 forAxis:UILayoutConstraintAxisHorizontal];
    _mergeBtn = [MVHitButton buttonWithType:UIButtonTypeCustom];
    _mergeBtn.titleLabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightHeavy];
    _mergeBtn.titleLabel.lineBreakMode = NSLineBreakByClipping;
    _mergeBtn.contentEdgeInsets = UIEdgeInsetsMake(0, 5, 0, 7);
    _mergeBtn.titleEdgeInsets = UIEdgeInsetsMake(0, 2, 0, -2);
    [_mergeBtn setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_mergeBtn setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    _mergeBtn.layer.cornerRadius = 5;
    _mergeBtn.layer.borderWidth = 1;
    _mergeBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [_mergeBtn.heightAnchor constraintEqualToConstant:17].active = YES;
    _mergeBtn.hitOutset = 8;
    _mergeBtn.accessibilityLabel = @"Gộp chữ + ảnh thành 1 tin";
    [_mergeBtn setTitle:@"Gộp" forState:UIControlStateNormal];
    [_mergeBtn setImage:[UIImage systemImageNamed:@"link" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:9 weight:UIImageSymbolWeightBold]] forState:UIControlStateNormal];
    [_mergeBtn addTarget:self action:@selector(_mergeTapped) forControlEvents:UIControlEventTouchUpInside];
    _mergeBtn.hidden = YES;
    // kiểu A (gMVCardLayout = 1): ▲ 👁 ▼ nằm ngang dưới ảnh, nút chia sẻ ra cuối hàng nút
    _slim = gMVCardSlim;
    BOOL layoutA = gMVCardLayout == 1 || _slim;
    UIStackView *metaRow = [[UIStackView alloc] initWithArrangedSubviews:(layoutA ? @[ _countBtn, _linesBtn, rowGap, _seg, _more, _share ]
                                                                                    : @[ _countBtn, _linesBtn, rowGap, _seg, _more ])];
    metaRow.spacing = 5;
    metaRow.alignment = UIStackViewAlignmentCenter;
    _rowGap = rowGap;
    _metaRow = metaRow;
    // 📞 gọi: đứng riêng sau khoảng trống, cách xa nhóm ☰ 🖼 ✓✓ ··· chia sẻ
    _call = MVCCIcon(@"phone.fill");
    _call.accessibilityLabel = @"Gọi";
    _call.hidden = YES;
    [_call addTarget:self action:@selector(_callTapped) forControlEvents:UIControlEventTouchUpInside];
    {
        NSLayoutConstraint *w = [_call.widthAnchor constraintEqualToConstant:gCCIcon], *h = [_call.heightAnchor constraintEqualToConstant:gCCIcon];
        w.active = h.active = YES;
        [_iconSizes addObjectsFromArray:@[ w, h ]];
    }
    [metaRow insertArrangedSubview:_call atIndex:[metaRow.arrangedSubviews indexOfObject:rowGap] + 1];
    [metaRow setCustomSpacing:16 afterView:_call];
    // dòng trên tiêu đề: THƯ MỤC · ngày · giờ · [🔗 Gộp] nhỏ sát nút ▲
    _meta.numberOfLines = 1;
    // thẻ gọn: nhãn loại tin chữ (📞 …3393 / 📝 ghi chú) + #số khi không có ảnh, nằm cùng dòng giờ
    _kindChip = [UILabel new];
    _kindChip.font = [UIFont systemFontOfSize:11 weight:UIFontWeightBold];
    _kindChip.layer.cornerRadius = 5;
    _kindChip.clipsToBounds = YES;
    _kindChip.hidden = YES;
    _kindChip.userInteractionEnabled = YES;
    [_kindChip setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_kindChip setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UILongPressGestureRecognizer *kh = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_chipHeld:)];
    kh.minimumPressDuration = 0.4;
    [_kindChip addGestureRecognizer:kh];
    _numHead = [UILabel new];
    _numHead.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightHeavy];
    _numHead.hidden = YES;
    [_numHead setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_numHead setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_meta setContentCompressionResistancePriority:UILayoutPriorityDefaultHigh forAxis:UILayoutConstraintAxisHorizontal];
    _headRow = [[UIStackView alloc] initWithArrangedSubviews:(_slim ? @[ _meta, _kindChip, _numHead, _mergeBtn ] : @[ _meta, _mergeBtn ])];
    _headRow.spacing = 4;
    _headRow.alignment = UIStackViewAlignmentCenter;
    UIView *pushDown = [UIView new];                       // đẩy hàng nút xuống sát đáy thẻ
    [pushDown setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisVertical];
    [pushDown setContentCompressionResistancePriority:1 forAxis:UILayoutConstraintAxisVertical];

    _metaLine = [UIView new];
    _metaLine.translatesAutoresizingMaskIntoConstraints = NO;
    [_metaLine.heightAnchor constraintEqualToConstant:1].active = YES;
    UIStackView *right = [[UIStackView alloc] initWithArrangedSubviews:@[ _headRow, _metaLine, titleRow, _chips, _extra, _preview, pushDown, metaRow ]];
    right.axis = UILayoutConstraintAxisVertical;
    right.spacing = 4;
    right.alignment = UIStackViewAlignmentFill;
    [right setCustomSpacing:4 afterView:_headRow];
    [right setCustomSpacing:5 afterView:_metaLine];
    [right setCustomSpacing:0 afterView:pushDown];
    _textZone = right;
    // cột phải: ▲ · 👁 xem toàn bộ · ▼
    _up = MVCCIcon(@"chevron.up");
    _view = MVCCIcon(@"eye");
    _down = MVCCIcon(@"chevron.down");
    _up.accessibilityLabel = @"Lên"; _down.accessibilityLabel = @"Xuống"; _view.accessibilityLabel = @"Xem toàn bộ nội dung";
    [_up addTarget:self action:@selector(_upTapped) forControlEvents:UIControlEventTouchUpInside];
    [_down addTarget:self action:@selector(_downTapped) forControlEvents:UIControlEventTouchUpInside];
    [_view addTarget:self action:@selector(_viewTapped) forControlEvents:UIControlEventTouchUpInside];
    for (UIButton *b in @[ _up, _view, _down ]) {
        NSLayoutConstraint *w = [b.widthAnchor constraintEqualToConstant:gCCIcon], *h = [b.heightAnchor constraintEqualToConstant:gCCIcon];
        w.active = h.active = YES;
        [_iconSizes addObjectsFromArray:@[ w, h ]];
    }
    // cột phải: ▲ · 👁 · ▼ · ··· (··· sát đáy, ngang hàng khối tick)
    UIView *colGap = [UIView new];
    [colGap setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisVertical];
    [colGap setContentCompressionResistancePriority:1 forAxis:UILayoutConstraintAxisVertical];
    UIView *colGap2 = [UIView new];                        // khoảng dưới = khoảng trên → ▲ 👁 ▼ nằm giữa đầu thẻ và nút ⇪
    [colGap2 setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisVertical];
    [colGap2 setContentCompressionResistancePriority:1 forAxis:UILayoutConstraintAxisVertical];
    if (layoutA) {
        _moveCol = [[UIStackView alloc] initWithArrangedSubviews:@[ _up, _view, _down ]];
        _moveCol.axis = UILayoutConstraintAxisHorizontal;
        _moveCol.distribution = UIStackViewDistributionEqualSpacing;
        _moveCol.alignment = UIStackViewAlignmentCenter;
        _moveCol.spacing = 3;
    } else {
        _moveCol = [[UIStackView alloc] initWithArrangedSubviews:@[ colGap, _up, _view, _down, colGap2, _share ]];
        [colGap.heightAnchor constraintEqualToAnchor:colGap2.heightAnchor].active = YES;
        _moveCol.axis = UILayoutConstraintAxisVertical;
        _moveCol.spacing = 5;
    }
    // cột ảnh: ảnh · (khoảng trống) · #số thứ tự sát đáy
    _numBox = [UILabel new];
    _numBox.textAlignment = NSTextAlignmentCenter;
    _numBox.font = [UIFont monospacedDigitSystemFontOfSize:13 weight:UIFontWeightHeavy];
    _numBox.adjustsFontSizeToFitWidth = YES;
    _numBox.minimumScaleFactor = 0.6;
    _numBox.layer.borderWidth = 1;
    _numBox.layer.cornerCurve = kCACornerCurveContinuous;
    _numBox.clipsToBounds = YES;
    _numBox.translatesAutoresizingMaskIntoConstraints = NO;
    _numH = [_numBox.heightAnchor constraintEqualToConstant:gCCIcon];
    _numH.active = YES;
    UIView *thumbGap = [UIView new];
    [thumbGap setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisVertical];
    [thumbGap setContentCompressionResistancePriority:1 forAxis:UILayoutConstraintAxisVertical];
    UIView *numWrap = [UIView new];
    numWrap.translatesAutoresizingMaskIntoConstraints = NO;
    [numWrap addSubview:_numBox];
    _numWrapH = [numWrap.heightAnchor constraintEqualToConstant:gCCIcon];
    [NSLayoutConstraint activateConstraints:@[
        _numWrapH, [_numBox.centerYAnchor constraintEqualToAnchor:numWrap.centerYAnchor],
        [_numBox.leadingAnchor constraintEqualToAnchor:numWrap.leadingAnchor], [_numBox.trailingAnchor constraintEqualToAnchor:numWrap.trailingAnchor],
    ]];
    if (_slim) {                                           // thẻ gọn: #số nằm góc trên ảnh
        [NSLayoutConstraint deactivateConstraints:numWrap.constraints];
        [_numBox removeFromSuperview];
        _numWrapH.active = NO;
        [_thumbBox addSubview:_numBox];
        [NSLayoutConstraint activateConstraints:@[
            [_numBox.topAnchor constraintEqualToAnchor:_thumbBox.topAnchor constant:4],
            [_numBox.leadingAnchor constraintEqualToAnchor:_thumbBox.leadingAnchor constant:4],
            [_numBox.trailingAnchor constraintLessThanOrEqualToAnchor:_thumbBox.trailingAnchor constant:-4],
        ]];
    }
    UIStackView *thumbCol = [[UIStackView alloc] initWithArrangedSubviews:(_slim ? @[ _thumbBox ]
                                                                          : layoutA ? @[ _thumbBox, _moveCol, thumbGap, numWrap ]
                                                                                    : @[ _thumbBox, thumbGap, numWrap ])];
    _thumbCol = thumbCol;
    // vùng chạm to dưới ảnh (cả khoảng trống + ô số thứ tự): chạm = tick cả tin
    UIButton *numTap = [UIButton buttonWithType:UIButtonTypeCustom];
    numTap.translatesAutoresizingMaskIntoConstraints = NO;
    numTap.accessibilityLabel = @"Chọn cả tin";
    [numTap addTarget:self action:@selector(_checkTapped) forControlEvents:UIControlEventTouchUpInside];
    if (!_slim) [thumbCol addSubview:numTap];
    if (!_slim) [NSLayoutConstraint activateConstraints:@[
        [numTap.topAnchor constraintEqualToAnchor:(layoutA ? _moveCol.bottomAnchor : _thumbBox.bottomAnchor)],
        [numTap.bottomAnchor constraintEqualToAnchor:thumbCol.bottomAnchor constant:6],
        [numTap.leadingAnchor constraintEqualToAnchor:thumbCol.leadingAnchor constant:-6],
        [numTap.trailingAnchor constraintEqualToAnchor:thumbCol.trailingAnchor constant:4],
    ]];
    thumbCol.axis = UILayoutConstraintAxisVertical;
    thumbCol.spacing = 6;
    thumbCol.alignment = UIStackViewAlignmentFill;
    UIStackView *top = [[UIStackView alloc] initWithArrangedSubviews:(layoutA ? @[ thumbCol, right ] : @[ thumbCol, right, _moveCol ])];
    top.spacing = 8;
    top.alignment = UIStackViewAlignmentFill;

    // lưới ảnh: "Đã chọn k/n ảnh" · Chọn tất cả · Thu gọn
    _pickLabel = MVCCLabel(12, UIFontWeightBold);
    _pickAll = [MVHitButton buttonWithType:UIButtonTypeCustom];
    _pickAll.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    _pickAll.contentEdgeInsets = UIEdgeInsetsMake(4, 10, 4, 10);
    _pickAll.layer.cornerRadius = 6;
    _pickAll.layer.borderWidth = 1.5;
    [_pickAll addTarget:self action:@selector(_pickAllTapped) forControlEvents:UIControlEventTouchUpInside];
    _collapse = [MVHitButton buttonWithType:UIButtonTypeCustom];
    _collapse.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    [_collapse setTitle:@"Thu gọn" forState:UIControlStateNormal];
    _collapse.contentEdgeInsets = UIEdgeInsetsMake(4, 8, 4, 4);
    [_collapse addTarget:self action:@selector(_countTapped) forControlEvents:UIControlEventTouchUpInside];
    UIView *sp = [UIView new];
    [sp setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisHorizontal];
    _gridHead = [[UIStackView alloc] initWithArrangedSubviews:@[ _pickLabel, sp, _pickAll, _collapse ]];
    _gridHead.alignment = UIStackViewAlignmentCenter;
    _gridHead.spacing = 6;
    _grid = [UIStackView new];
    _grid.axis = UILayoutConstraintAxisVertical;
    _grid.spacing = 6;

    // hàng nút cho ảnh / chữ
    NSMutableArray *acts = [NSMutableArray array];
    for (NSInteger k = 0; k < 8; k++) {
        MVHitButton *b = MVCCAct();
        b.tag = k;
        if (k >= 4) {                                           // ⬇︎ Tải về · ✨ Làm sáng · ◀ ▶ dời ảnh: ô vuông chỉ có icon
            [b.widthAnchor constraintEqualToAnchor:b.heightAnchor multiplier:1.15].active = YES;
            b.accessibilityLabel = @[ @"Tải ảnh về máy", @"Làm sáng ảnh", @"Dời ảnh sang trái", @"Dời ảnh sang phải" ][k - 4];
        }
        NSLayoutConstraint *h = [b.heightAnchor constraintEqualToConstant:gCCAct];
        h.active = YES;
        [_actHeights addObject:h];
        [b addTarget:self action:@selector(_actTapped:) forControlEvents:UIControlEventTouchUpInside];
        [acts addObject:b];
    }
    _actBtns = acts;
    // ◀ ▶ đứng đầu hàng (chỉ hiện khi chọn đúng 1 ảnh)
    NSArray *ordered = @[ acts[6], acts[7], acts[0], acts[1], acts[2], acts[3], acts[4], acts[5] ];
    _actions = [[UIStackView alloc] initWithArrangedSubviews:ordered];
    _actions.distribution = UIStackViewDistributionFill;
    for (NSInteger k = 1; k < 4; k++) [((UIView *)acts[k]).widthAnchor constraintEqualToAnchor:((UIView *)acts[0]).widthAnchor].active = YES;
    _actions.spacing = 6;

    // toàn bộ nội dung tin (chạm vào tin)
    _body = [UILabel new];
    _body.numberOfLines = 0;
    _body.font = [UIFont systemFontOfSize:13];

    // thanh nút khi đã tick: Dán · Chia sẻ · Gộp · Gom n · ✕
    NSMutableArray *sb = [NSMutableArray array];
    for (NSInteger k = 0; k < 5; k++) {
        MVHitButton *b = MVCCAct();
        b.tag = k;
        NSLayoutConstraint *h = [b.heightAnchor constraintEqualToConstant:gCCAct];
        h.active = YES;
        [_actHeights addObject:h];
        if (k == 4) {
            [b.widthAnchor constraintEqualToAnchor:b.heightAnchor].active = YES;
            b.accessibilityLabel = @"Bỏ chọn";
        }
        [b addTarget:self action:@selector(_stripTapped:) forControlEvents:UIControlEventTouchUpInside];
        [sb addObject:b];
    }
    _stripBtns = sb;
    UIStackView *stripMain = [[UIStackView alloc] initWithArrangedSubviews:[sb subarrayWithRange:NSMakeRange(0, 4)]];
    stripMain.distribution = UIStackViewDistributionFillProportionally;
    stripMain.spacing = 6;
    _strip = [[UIStackView alloc] initWithArrangedSubviews:@[ stripMain, sb[4] ]];
    _strip.spacing = 8;
    _strip.hidden = YES;

    // thẻ gọn: dải ảnh nhỏ (tin chỉ có ảnh) + 1 hàng nút chung: ▲ 👁 ▼ · 🖼 n · ≡ n · ☰ 🖼 ✓✓ · ··· · chia sẻ
    NSMutableArray *ivs = [NSMutableArray array];
    for (NSInteger k = 0; k < 5; k++) {
        UIImageView *iv = [UIImageView new];
        iv.contentMode = UIViewContentModeScaleAspectFill;
        iv.clipsToBounds = YES;
        iv.layer.cornerRadius = 6;
        iv.layer.cornerCurve = kCACornerCurveContinuous;
        iv.backgroundColor = [UIColor colorWithWhite:0.16 alpha:1];
        iv.translatesAutoresizingMaskIntoConstraints = NO;
        [iv.heightAnchor constraintEqualToAnchor:iv.widthAnchor].active = YES;
        [ivs addObject:iv];
    }
    _stripIVs = ivs;
    _moreLbl = [UILabel new];
    _moreLbl.font = [UIFont systemFontOfSize:20 weight:UIFontWeightHeavy];
    _moreLbl.textColor = UIColor.whiteColor;
    _moreLbl.textAlignment = NSTextAlignmentCenter;
    _moreLbl.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5];
    _moreLbl.hidden = YES;
    _moreLbl.translatesAutoresizingMaskIntoConstraints = NO;
    UIImageView *iv3 = ivs[3];
    [iv3 addSubview:_moreLbl];
    [NSLayoutConstraint activateConstraints:@[
        [_moreLbl.topAnchor constraintEqualToAnchor:iv3.topAnchor], [_moreLbl.bottomAnchor constraintEqualToAnchor:iv3.bottomAnchor],
        [_moreLbl.leadingAnchor constraintEqualToAnchor:iv3.leadingAnchor], [_moreLbl.trailingAnchor constraintEqualToAnchor:iv3.trailingAnchor] ]];
    _imgStrip = [[UIStackView alloc] initWithArrangedSubviews:ivs];
    _imgStrip.spacing = 5;
    _imgStrip.distribution = UIStackViewDistributionFillEqually;
    _imgStrip.hidden = YES;
    [_imgStrip addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_stripTappedG:)]];
    NSArray *rows = @[ top, _body, _gridHead, _grid, _actions, _strip ];
    if (_slim) {
        [right removeArrangedSubview:metaRow]; [metaRow removeFromSuperview];
        [right removeArrangedSubview:pushDown]; [pushDown removeFromSuperview];
        [right removeArrangedSubview:_metaLine]; [_metaLine removeFromSuperview];
        UIView *mvGap = [UIView new];
        [mvGap.widthAnchor constraintEqualToConstant:4].active = YES;
        [metaRow insertArrangedSubview:_moveCol atIndex:0];
        [metaRow insertArrangedSubview:mvGap atIndex:1];
        rows = @[ top, _imgStrip, metaRow, _body, _gridHead, _grid, _actions, _strip ];
    }
    _vstack = [[UIStackView alloc] initWithArrangedSubviews:rows];
    _vstack.axis = UILayoutConstraintAxisVertical;
    _vstack.spacing = 9;
    _vstack.translatesAutoresizingMaskIntoConstraints = NO;
    [_card addSubview:_vstack];

    _dayLabel = [UILabel new];
    _dayLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightHeavy];
    _dayLabel.textColor = MVColorSubText;
    _dayLabel.hidden = YES;
    _dayLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [cv addSubview:_dayLabel];
    [NSLayoutConstraint activateConstraints:@[
        [_dayLabel.topAnchor constraintEqualToAnchor:cv.topAnchor constant:8],
        [_dayLabel.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor constant:14],
        [_dayLabel.trailingAnchor constraintLessThanOrEqualToAnchor:cv.trailingAnchor constant:-14],
    ]];
    _cardTopDay = [_card.topAnchor constraintEqualToAnchor:_dayLabel.bottomAnchor constant:6];
    NSLayoutConstraint *bottom = [_card.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-4];
    bottom.priority = 999;
    NSLayoutConstraint *topC = [_card.topAnchor constraintEqualToAnchor:cv.topAnchor constant:4];
    _gaps = @[ topC, bottom ];
    _pads = @[ [_vstack.topAnchor constraintEqualToAnchor:_card.topAnchor constant:9],
               [_vstack.bottomAnchor constraintEqualToAnchor:_card.bottomAnchor constant:-9],
               [_vstack.leadingAnchor constraintEqualToAnchor:_card.leadingAnchor constant:9],
               [_vstack.trailingAnchor constraintEqualToAnchor:_card.trailingAnchor constant:-9] ];
    [NSLayoutConstraint activateConstraints:_gaps];
    [NSLayoutConstraint activateConstraints:_pads];
    [NSLayoutConstraint activateConstraints:@[
        [_card.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor constant:6],
        [_card.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-6],
    ]];
    return self;
}

#pragma mark Actions

- (void)_thumbTapped { if (self.onThumb) self.onThumb(); }
- (UIView *)cardView { return _card; }
- (void)_callTapped { if (self.onCall && _phones.count) self.onCall(_phones, _call); }

// Vùng chạm để dán (toạ độ ô): từ gần đầu chữ (cách ~14pt) sang hết bên phải, từ mép trên thẻ
// xuống tới cách hàng icon ~26pt (tin ngắn: luôn phủ hết dòng chữ đầu). Ngoài vùng: chạm không dán
- (BOOL)pasteZoneContainsPoint:(CGPoint)p {
    if (_mode != 0 || !_slim) return YES;
    CGRect card = [_card convertRect:_card.bounds toView:self];
    UIView *content = !_imgStrip.hidden ? _imgStrip : _textZone;
    CGRect c = [content convertRect:content.bounds toView:self];
    CGFloat left = CGRectGetMinX(c) + 14;
    CGFloat bottom = CGRectGetMaxY(card);
    if (_metaRow.window && !_metaRow.hidden) bottom = [_metaRow convertRect:_metaRow.bounds toView:self].origin.y - 26;
    CGFloat firstLine = CGRectGetMinY(c) + (_imgStrip.hidden ? MAX(_title.font.lineHeight, 18) + 8 : c.size.height * 0.5);
    bottom = MAX(bottom, firstLine);
    return p.x >= left && p.x <= CGRectGetMaxX(card) && p.y >= CGRectGetMinY(card) && p.y <= bottom;
}

// chạm dải ảnh (tin chỉ có ảnh): chỉ dán khi trong vùng dán
- (void)_stripTappedG:(UITapGestureRecognizer *)g {
    if (gMVPasteZone && ![self pasteZoneContainsPoint:[g locationInView:self]]) return;
    [self _thumbTapped];
}

- (void)setDayTitle:(NSString *)t {
    _dayTitle = [t copy];
    BOOL on = t.length > 0;
    _dayLabel.text = t;
    _dayLabel.hidden = !on;
    _dayLabel.textColor = MVColorSubText;
    if (on) { _gaps[0].active = NO; _cardTopDay.active = YES; }
    else { _cardTopDay.active = NO; _gaps[0].active = YES; }
}

- (void)_chipHeld:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan || !_kind || !self.onKindHold) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    self.onKindHold(_kind[@"kind"], _kind[@"value"], _kindChip);
}
- (void)_mergeTapped { if (self.onMerge) self.onMerge(); }

- (BOOL)kindTileContainsPoint:(CGPoint)p {
    if (_slim && _kind && !_kindChip.hidden) return CGRectContainsPoint([_kindChip convertRect:CGRectInset(_kindChip.bounds, -6, -6) toView:self], p);
    if (!_kind || _thumbBox.hidden || _thumbCol.hidden) return NO;
    return CGRectContainsPoint([_thumbBox convertRect:_thumbBox.bounds toView:self], p);
}

- (void)setMergeHint:(BOOL)on {
    if (_plain) on = NO;                                   // tin chữ kiểu thường: không nhãn Gộp
    _mergeBtn.hidden = !on;
    _headRow.hidden = _meta.hidden && !on && !_slim;
    if (!on) return;
    UIColor *c = MVColorBarMerge;
    [_mergeBtn setTitleColor:c forState:UIControlStateNormal];
    _mergeBtn.tintColor = c;
    _mergeBtn.layer.borderColor = c.CGColor;
    _mergeBtn.backgroundColor = [c colorWithAlphaComponent:0.14];
}

- (void)_thumbHeld:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan || !_kind || !self.onKindHold) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    self.onKindHold(_kind[@"kind"], _kind[@"value"], _thumbBox);
}

// ô đầu tin chữ: bình thường = icon nhỏ trong ô màu nhạt + 1 chữ · đã tick = nền màu chọn, ✓ lớn, "Đã chọn"
- (void)_styleKind:(BOOL)ticked {
    BOOL show = _kind != nil;
    _kindBubble.hidden = _kindLabel.hidden = !show;
    if (!show) { if (_n == 0) _thumbBox.backgroundColor = [UIColor colorWithWhite:0.16 alpha:1]; return; }
    UIColor *c = MVKColor(_kind[@"color"]);
    NSString *sym = _kind[@"sym"];
    if (ticked) {
        _thumbBox.backgroundColor = MVColorIconCheck;
        _thumbBox.layer.borderWidth = 2;
        _thumbBox.layer.borderColor = MVColorTickGlow.CGColor;
        _kindBubble.backgroundColor = UIColor.clearColor;
        _kindIcon.hidden = NO; _kindLetter.hidden = YES;
        _kindIcon.image = [UIImage systemImageNamed:@"checkmark" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:26 weight:UIImageSymbolWeightHeavy]];
        _kindIcon.tintColor = UIColor.whiteColor;
        _kindLabel.text = @"Đã chọn";
        _kindLabel.textColor = UIColor.whiteColor;
        return;
    }
    _thumbBox.backgroundColor = [UIColor colorWithWhite:0.185 alpha:1];
    _thumbBox.layer.borderWidth = 1;
    _thumbBox.layer.borderColor = [UIColor colorWithWhite:0.27 alpha:1].CGColor;
    _kindBubble.backgroundColor = [c colorWithAlphaComponent:0.16];
    _kindIcon.hidden = sym.length == 0;
    _kindLetter.hidden = sym.length > 0;
    if (sym.length) {
        _kindIcon.image = [UIImage systemImageNamed:sym withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightBold]];
        _kindIcon.tintColor = c;
    } else {
        _kindLetter.text = _kind[@"label"];
        _kindLetter.textColor = c;
    }
    _kindLabel.text = sym.length ? _kind[@"label"] : @"ghi chú";
    _kindLabel.textColor = c;
}
- (void)_photoTickTapped { if (self.onPhotoTick) self.onPhotoTick(); }
- (void)_upTapped { if (self.onMove) self.onMove(-1); }
- (void)_downTapped { if (self.onMove) self.onMove(1); }
- (void)_viewTapped { if (self.onView) self.onView(); }

- (void)setMoveUp:(BOOL)up down:(BOOL)down {
    _up.hidden = !up && !down;
    _down.hidden = !up && !down;
    _up.enabled = up; _down.enabled = down;
    _up.alpha = up ? 1 : 0.3; _down.alpha = down ? 1 : 0.3;
}
- (void)_textTickTapped { if (self.onTextTick) self.onTextTick(); }
- (void)_countTapped { if (self.onCount) self.onCount(); }
- (void)_linesTapped { if (self.onView) self.onView(); }   // ≡ n dòng ▾ = mở / thu gọn toàn bộ nội dung
- (void)_pickAllTapped { if (self.onPickAll) self.onPickAll(); }
- (void)_checkTapped { if (self.onCheck) self.onCheck(); }
- (void)_shareTapped { if (self.onShare) self.onShare(_share); }
- (void)_stripTapped:(UIButton *)b { if (self.onStrip) self.onStrip(b.tag, b); }

// khối 3 nấc: state 0 chưa chọn · 1 chữ · 2 ảnh · 3 tất cả
- (void)_styleSeg:(NSInteger)allState {
    // đủ mọi phần của tin → ✓✓ · chỉ chữ → ☰ · chỉ ảnh → 🖼
    BOOL needT = _hasText, needP = _n > 0;
    BOOL all = (allState == 3) || ((_tickT || !needT) && (_tickP || !needP) && (_tickT || _tickP));
    NSInteger st = all ? 3 : (_tickT ? 1 : (_tickP ? 2 : 0));
    UIColor *on = MVColorIconCheck, *line = [UIColor colorWithRed:0.36 green:0.36 blue:0.38 alpha:1];
    UIColor *off = MVBtnBG(MVColorText);
    if ([off isEqual:UIColor.clearColor]) off = [UIColor colorWithRed:0.227 green:0.227 blue:0.239 alpha:1];
    BOOL segBorder = (gMVBorderMask & MVBorderSeg) != 0;
    _seg.layer.borderColor = line.CGColor;
    _seg.layer.borderWidth = segBorder ? 1 : 0;
    _seg.backgroundColor = segBorder ? line : UIColor.clearColor;   // đường kẻ giữa 3 nấc
    _seg.layer.cornerRadius = MIN(gMVRadius, 4);
    _segH.constant = gMVSegH;
    _segW.constant = gMVSegW * 3 + 2;
    CGFloat sym = MIN(gMVSegH, gMVSegW) * 0.5;
    NSArray *defs = @[ @[ _segText, @"text.alignleft", @(st == 1), @(_hasText) ],
                       @[ _segPhoto, @"photo", @(st == 2), @(_n > 0) ],
                       @[ _segAll, @"checkmark", @(st == 3), @YES ] ];
    for (NSArray *d in defs) {
        MVHitButton *b = d[0];
        BOOL sel = [d[2] boolValue], en = [d[3] boolValue];
        b.backgroundColor = sel ? on : off;
        b.tintColor = sel ? UIColor.whiteColor : [UIColor colorWithWhite:1 alpha:0.75];
        UIImage *img = MVCCSym(d[1], sym, UIImageSymbolWeightBold);
        if (b == _segAll) {                                // ✓✓: 2 dấu tick
            UIImage *one = MVCCSym(@"checkmark", sym * 0.85, UIImageSymbolWeightHeavy);
            CGSize s1 = one.size;
            UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(s1.width * 1.55, s1.height)];
            img = [[r imageWithActions:^(UIGraphicsImageRendererContext *c) {
                [one drawAtPoint:CGPointZero];
                [one drawAtPoint:CGPointMake(s1.width * 0.55, 0)];
            }] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        }
        [b setImage:img forState:UIControlStateNormal];
        b.enabled = en;
        b.alpha = en ? 1 : 0.35;
        if (_slim) b.hidden = !en;                         // thẻ gọn: ẩn nút không dùng được
    }
    if (_slim) {
        NSInteger vis = 1 + (_hasText ? 1 : 0) + (_n > 0 ? 1 : 0);
        _segW.constant = gMVSegW * vis + (vis - 1);
    }
    [self _styleKind:(_n == 0 && st != 0)];
    // tin đã tick: viền neon phát sáng
    if (st) {
        UIColor *g = MVColorTickGlow;
        _card.layer.borderColor = g.CGColor;
        _card.layer.borderWidth = 1.5;
        _card.layer.shadowColor = g.CGColor;
        _card.layer.shadowOpacity = 0.95;
        _card.layer.shadowRadius = 7;
        _card.layer.shadowOffset = CGSizeZero;
        _card.layer.masksToBounds = NO;
    } else {
        _card.layer.shadowOpacity = 0;
    }
    // ô số thứ tự sáng lên khi đã tick cả tin
    _numBox.backgroundColor = st == 3 ? [on colorWithAlphaComponent:0.35]
                            : ((gMVBorderMask & MVBorderNum) ? MVBtnBG(MVColorMetaNum) : UIColor.clearColor);
}

- (void)setAllTicked:(BOOL)on { [self _styleSeg:on ? 3 : 0]; }
- (void)setTickText:(BOOL)t photo:(BOOL)p { _tickT = t; _tickP = p; [self _styleSeg:0]; }

- (void)setStripCount:(NSInteger)count {
    _stripCount = MAX(0, count);
    _strip.hidden = YES;                                   // thanh nút giờ nổi ngoài thẻ (bảng tự vẽ)
    // đã có thanh nút chung thì ẩn hàng nút riêng của phần chữ / ảnh vừa chọn (giữ khi đang tick từng ảnh / xem toàn bộ)
    _actions.hidden = (count > 0 && (_mode == 1 || _mode == 3)) || _mode == 0;
    if (count <= 0) return;
    [self _styleAct:_stripBtns[0] title:@"Dán" color:MVColorIconDelete filled:YES enabled:YES];
    [self _styleAct:_stripBtns[1] title:@"Chia sẻ" color:MVColorIconShare filled:NO enabled:YES];
    [self _styleAct:_stripBtns[2] title:@"Gộp" color:MVColorText filled:NO enabled:YES];
    [self _styleAct:_stripBtns[3] title:[NSString stringWithFormat:@"Gom %ld", (long)count] color:MVColorBtnDone filled:YES enabled:YES];
    [self _styleAct:_stripBtns[4] title:@"" color:MVColorText filled:NO enabled:YES];
    [_stripBtns[4] setImage:MVCCSym(@"xmark", 12, UIImageSymbolWeightBold) forState:UIControlStateNormal];
    _stripBtns[4].tintColor = MVColorText;
}

- (void)_actTapped:(UIButton *)b { if (self.onAction) self.onAction((MVCompactAction)b.tag, b); }
- (void)_tickTapped:(UIButton *)b { if (self.onTick) self.onTick(b.tag); }
- (void)_zoomTapped:(UIButton *)b { if (self.onZoom) self.onZoom(b.tag); }

- (void)setHighlighted:(BOOL)h animated:(BOOL)a {
    [super setHighlighted:h animated:a];
    _card.alpha = h ? 0.8 : 1;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    _thumb.image = nil;
    self.onKindHold = nil; self.onMerge = nil;
    _mergeBtn.hidden = YES;
    self.onThumb = nil; self.onPhotoTick = nil; self.onView = nil; self.onMove = nil; self.onTextTick = nil; self.onCount = nil; self.onTick = nil; self.onZoom = nil; self.onPickAll = nil;
    self.onAction = nil; self.onCheck = nil; self.onShare = nil; self.moreMenu = nil; self.onStrip = nil;
    _tickT = _tickP = NO;
    _strip.hidden = YES;
}

- (void)setCheckState:(NSInteger)state order:(NSInteger)order {
    _check.hidden = YES;
    BOOL on = state == 2;
    UIColor *c = MVColorIconCheck;                         // ô tick tô xanh lá đặc
    _check.layer.borderColor = (on ? UIColor.whiteColor : c).CGColor;
    _check.layer.borderWidth = on ? gMVBorderW + 0.5 : gMVBorderW;
    _check.backgroundColor = c;
    _check.tintColor = UIColor.blackColor;
    if (on && order > 0) {
        [_check setImage:nil forState:UIControlStateNormal];
        [_check setTitle:[NSString stringWithFormat:@"%ld", (long)order] forState:UIControlStateNormal];
        [_check setTitleColor:UIColor.blackColor forState:UIControlStateNormal];
        _check.titleLabel.font = [UIFont monospacedDigitSystemFontOfSize:MAX(10, gCCIcon * 0.48) weight:UIFontWeightHeavy];
    } else {
        [_check setTitle:nil forState:UIControlStateNormal];
        [_check setImage:MVCCSym(@"checkmark", gCCIcon * 0.48, UIImageSymbolWeightBold) forState:UIControlStateNormal];
    }
    _check.layer.cornerRadius = gMVRadius;
    MVKeyfy(_check, c);
}

#pragma mark Ảnh

// ảnh k của tin: ảnh nhỏ có sẵn (trong app chỉ 4 ảnh đầu), không có thì ảnh lớn SpringBoard gửi sang
- (void)_load:(MVItem *)item index:(NSUInteger)k into:(UIImageView *)iv side:(CGFloat)side {
    if (self.previewImage) { iv.image = self.previewImage; return; }
    [self _load:item index:k into:iv side:side attempt:0];
}

// Nạp trước ảnh đại diện của các tin sắp cuộn tới (đọc + thu nhỏ ở luồng nền) để cuộn không khựng
+ (void)prefetchThumbFor:(MVItem *)photos {
    if (!photos.imageCount) return;
    NSArray *names = photos.imageNames ?: (photos.imageName ? @[ photos.imageName ] : @[]);
    CGFloat side = gCCThumb;
    NSString *key = names.count ? [NSString stringWithFormat:@"%@#%@#%.0f", photos.uid, names[0], side]
                                : [NSString stringWithFormat:@"%@#0#%.0f", photos.uid, side];
    static NSMutableSet *busy;
    if (!busy) busy = [NSMutableSet set];
    if ([busy containsObject:key] || [MVCardCell cachedThumbForKey:key]) return;
    [busy addObject:key];
    CGFloat px = side * UIScreen.mainScreen.scale;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        UIImage *full = photos.image, *thumb = nil;    // chỉ ảnh nhỏ có sẵn, không xin ảnh gốc
        if (full) {
            thumb = full;
            if (@available(iOS 15.0, *)) {
                CGSize s = CGSizeMake(full.size.width * full.scale, full.size.height * full.scale);
                CGFloat r = MIN(1, MAX(px / MAX(s.width, 1), px / MAX(s.height, 1)));
                thumb = [full imageByPreparingThumbnailOfSize:CGSizeMake(s.width * r, s.height * r)] ?: full;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [busy removeObject:key];
            if (thumb && ![MVCardCell cachedThumbForKey:key]) [MVCardCell cacheThumb:thumb forKey:key];
        });
    });
}

- (void)layoutSubviews {
    [super layoutSubviews];
    // viền sáng khi tick: bóng đổ theo khung vẽ sẵn (không phải dò hình mỗi khung hình)
    if (_card.layer.shadowOpacity > 0)
        _card.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:_card.bounds cornerRadius:_card.layer.cornerRadius].CGPath;
}

// Ảnh chưa có (trong app: ảnh nhỏ / ảnh lớn SpringBoard chưa chép sang) → xin ảnh lớn và thử lại vài lần, không để ô trống
- (void)_load:(MVItem *)item index:(NSUInteger)k into:(UIImageView *)iv side:(CGFloat)side attempt:(NSInteger)attempt {
    if (!item) return;
    // khoá theo TÊN ảnh (không theo vị trí): xoá bớt ảnh thì ảnh sau dồn lên, không hiện nhầm ảnh cũ
    NSArray *names = item.imageNames ?: (item.imageName ? @[ item.imageName ] : @[]);
    NSString *key = k < names.count ? [NSString stringWithFormat:@"%@#%@#%.0f", item.uid, names[k], side]
                                    : [NSString stringWithFormat:@"%@#%lu#%.0f", item.uid, (unsigned long)k, side];
    UIImage *hit = [MVCardCell cachedThumbForKey:key];
    if (hit) { iv.image = hit; return; }
    NSString *want = item.uid;
    __weak typeof(self) ws = self;
    __weak UIImageView *wiv = iv;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *full = k == 0 ? item.image : [item imageAtIndex:k];
        if (!full) full = [[MVStore shared] fullImageForItem:item index:k];
        if (!full) {
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(ws) s = ws;
                if (!s || ![s->_photoUID isEqualToString:want] || attempt >= 7) return;
                if (attempt == 0 && [MVStore shared].isClient) [[MVStore shared] requestFullImagesForItem:item];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * (1 << MIN(attempt, 4)) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    __strong typeof(ws) s2 = ws;
                    UIImageView *v = wiv;
                    if (s2 && v && !v.image && [s2->_photoUID isEqualToString:want]) [s2 _load:item index:k into:v side:side attempt:attempt + 1];
                });
            });
            return;
        }
        UIImage *thumb = full;
        if (@available(iOS 15.0, *)) {
            CGFloat px = side * UIScreen.mainScreen.scale;
            CGSize s = CGSizeMake(full.size.width * full.scale, full.size.height * full.scale);
            CGFloat r = MIN(1, MAX(px / MAX(s.width, 1), px / MAX(s.height, 1)));
            thumb = [full imageByPreparingThumbnailOfSize:CGSizeMake(s.width * r, s.height * r)] ?: full;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [MVCardCell cacheThumb:thumb forKey:key];
            __strong typeof(ws) s = ws;
            if (s && [s->_photoUID isEqualToString:want]) wiv.image = thumb;
        });
    });
}

- (void)_buildGridFor:(MVItem *)photos picked:(NSArray<NSNumber *> *)picked {
    for (UIView *v in _grid.arrangedSubviews) { [_grid removeArrangedSubview:v]; [v removeFromSuperview]; }
    UIColor *acc = MVColorAccent, *accText = MVColorAccentText;
    UIStackView *row = nil;
    for (NSUInteger k = 0; k < _n; k++) {
        if (k % 4 == 0) {
            row = [UIStackView new];
            row.distribution = UIStackViewDistributionFillEqually;
            row.spacing = 6;
            [_grid addArrangedSubview:row];
        }
        MVCCTile *t = [MVCCTile new];
        NSUInteger at = [picked indexOfObject:@(k)];
        BOOL on = at != NSNotFound;
        t.layer.borderWidth = on ? 3 : 0;
        t.layer.borderColor = acc.CGColor;
        t.tick.tag = (NSInteger)k;
        t.tick.backgroundColor = on ? acc : [UIColor colorWithWhite:0 alpha:0.35];
        [t.tick setTitle:(on ? [NSString stringWithFormat:@"%lu", (unsigned long)at + 1] : nil) forState:UIControlStateNormal];
        [t.tick setTitleColor:accText forState:UIControlStateNormal];
        [t.tick addTarget:self action:@selector(_tickTapped:) forControlEvents:UIControlEventTouchUpInside];
        t.zoom.tag = (NSInteger)k;
        [t.zoom addTarget:self action:@selector(_zoomTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self _load:photos index:k into:t.image side:90];
        [row addArrangedSubview:t];
    }
    if (_n % 4) for (NSUInteger k = _n % 4; k < 4; k++) [row addArrangedSubview:[UIView new]];   // ô trống cho đều cỡ
}

#pragma mark Thông số

- (UIView *)_chip:(NSString *)kind label:(NSString *)label {
    UIColor *c = MVCCColorFor(kind);
    CGFloat f = gCCChip;
    UIView *box = [UIView new];
    box.backgroundColor = MVBtnBG(c);
    box.layer.borderColor = c.CGColor;
    box.layer.borderWidth = gMVBorderW * 0.67;
    box.layer.cornerRadius = gMVRadius * 0.8;
    box.layer.cornerCurve = kCACornerCurveContinuous;
    if (gMVBtnStyle == 4) { box.backgroundColor = [c colorWithAlphaComponent:0.15]; box.layer.borderWidth = 0; }
    if (gMVChipStyle == 1) { box.backgroundColor = UIColor.clearColor; box.layer.borderWidth = MAX(1, gMVBorderW * 0.67); }   // chỉ viền
    BOOL bare = gMVChipStyle == 2;                          // chỉ chữ màu: không nền, không khung
    if (bare) { box.backgroundColor = UIColor.clearColor; box.layer.borderWidth = 0; }
    UIImageView *iv = [[UIImageView alloc] initWithImage:MVCCSym(MVCCSymFor(kind), f * 0.85, UIImageSymbolWeightBold)];
    iv.tintColor = MVBtnFG(c);
    iv.contentMode = UIViewContentModeCenter;
    UILabel *l = [UILabel new];
    l.text = label;
    l.textColor = MVBtnFG(c);
    l.font = [UIFont systemFontOfSize:f weight:UIFontWeightHeavy];
    if (bare) { iv.tintColor = c; l.textColor = c; }
    UIStackView *st = [[UIStackView alloc] initWithArrangedSubviews:@[ iv, l ]];
    st.spacing = 3;
    st.alignment = UIStackViewAlignmentCenter;
    st.translatesAutoresizingMaskIntoConstraints = NO;
    [box addSubview:st];
    [NSLayoutConstraint activateConstraints:@[
        [box.heightAnchor constraintEqualToConstant:round(f * 1.9)],
        [st.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:(bare ? 0 : 4)],
        [st.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:(bare ? -4 : -6)],
        [st.centerYAnchor constraintEqualToAnchor:box.centerYAnchor],
    ]];
    [box setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    return box;
}

- (NSAttributedString *)_extraText:(NSArray<NSArray<NSString *> *> *)extras {
    NSMutableAttributedString *o = [NSMutableAttributedString new];
    CGFloat f = gMVExtraFont;                              // cỡ chữ thông số phụ (Cài đặt)
    UIFont *font = [UIFont systemFontOfSize:f weight:UIFontWeightBold];
    for (NSArray *x in extras) {
        UIColor *c = MVCCColorFor(x[0]);
        if (o.length) [o appendAttributedString:[[NSAttributedString alloc] initWithString:@"    " attributes:@{ NSFontAttributeName: font }]];
        NSTextAttachment *a = [NSTextAttachment new];
        UIImage *img = [MVCCSym(MVCCSymFor(x[0]), f * 0.9, UIImageSymbolWeightBold) imageWithTintColor:c renderingMode:UIImageRenderingModeAlwaysOriginal];
        a.image = img;
        CGFloat h = font.capHeight + 1.5;
        CGFloat w = img.size.height > 0 ? img.size.width * h / img.size.height : h;
        a.bounds = CGRectMake(0, -0.5, w, h);
        [o appendAttributedString:[NSAttributedString attributedStringWithAttachment:a]];
        [o appendAttributedString:[[NSAttributedString alloc] initWithString:[@" " stringByAppendingString:x[1]]
                                                                  attributes:@{ NSFontAttributeName: font, NSForegroundColorAttributeName: c }]];
    }
    NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
    ps.lineSpacing = 2;
    [o addAttribute:NSParagraphStyleAttributeName value:ps range:NSMakeRange(0, o.length)];
    return o;
}

#pragma mark Configure

// ô tick kiểu hộp: chưa chọn = ô vuông trống (nền tối, viền màu), đã chọn = tô màu + ✓ trắng, viền trắng
// ô tick tròn kiểu ảnh iPhone: chưa tick = nền trắng nhạt, viền trắng mảnh · đã tick = nền màu đậm + ✓ trắng
- (void)_styleTick:(UIButton *)b on:(BOOL)on color:(UIColor *)c mark:(UIColor *)mark {
    b.layer.cornerRadius = gMVTickSize / 2;
    b.layer.borderWidth = 1.5;
    b.layer.borderColor = (on ? c : [UIColor colorWithWhite:1 alpha:0.55]).CGColor;
    b.backgroundColor = on ? c : [UIColor colorWithWhite:1 alpha:0.14];
    b.tintColor = UIColor.whiteColor;
    [b setImage:(on ? MVCCSym(@"checkmark", MAX(8, gMVTickSize * 0.45), UIImageSymbolWeightHeavy) : nil) forState:UIControlStateNormal];
    b.layer.shadowColor = (on ? c : UIColor.blackColor).CGColor;
    b.layer.shadowOpacity = on ? 0.55 : 0.35;
    b.layer.shadowRadius = on ? 3 : 1.5;
    b.layer.shadowOffset = CGSizeZero;
    b.layer.shadowPath = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, gMVTickSize, gMVTickSize)].CGPath;   // khỏi vẽ bóng ngoài màn hình mỗi ô
    if (gMVBtnStyle == 3) MVKeyfy(b, on ? c : nil);
}

- (void)_styleAct:(MVHitButton *)b title:(NSString *)title color:(UIColor *)c filled:(BOOL)filled enabled:(BOOL)en {
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:MIN(14, MAX(10, gCCAct * 0.36)) weight:UIFontWeightBold];
    b.layer.borderColor = (filled ? [UIColor colorWithWhite:1 alpha:0.85] : c).CGColor;
    b.layer.borderWidth = gMVBorderW;
    b.layer.cornerRadius = gMVRadius + 1;
    b.backgroundColor = filled ? c : MVBtnBG(c);
    [b setTitleColor:(filled ? UIColor.whiteColor : MVBtnFG(c)) forState:UIControlStateNormal];
    b.enabled = en;
    b.alpha = en ? 1 : 0.4;
    MVKeyfy(b, filled ? c : nil);
}

// Thẻ gọn: tin chữ không ảnh → bỏ ô trái, nhãn loại tin nhỏ cạnh giờ · tin chỉ có ảnh → dải ảnh nhỏ · có ảnh → #số trên góc ảnh
- (void)_slimLayoutText:(MVItem *)text photos:(MVItem *)photos number:(NSInteger)number hasText:(BOOL)hasText {
    BOOL imgOnly = _n > 0 && !hasText;
    BOOL showThumb = _n > 0 && !imgOnly;
    _thumbCol.hidden = !showThumb;
    // ảnh ẩn: bỏ hẳn ràng buộc cỡ ảnh (ô ẩn trong hàng vẫn ép chiều cao hàng → khoảng trống to / mất nội dung)
    _thumbW.active = showThumb; _thumbH.active = showThumb;
    if (!showThumb) _thumb.image = nil;
    _plain = gMVPlainText && hasText && _mode == 0 && (!_n || self.plainWithPhotos);
    _imgStrip.hidden = !imgOnly;
    NSString *num = number > 0 ? [NSString stringWithFormat:@"#%ld", (long)number] : @"";
    // #số: trên ảnh (nền tối) hoặc cạnh giờ
    _numBox.hidden = !showThumb || number <= 0;
    _numBox.text = [NSString stringWithFormat:@" %@ ", num];
    _numBox.backgroundColor = [UIColor colorWithWhite:0 alpha:0.6];
    _numBox.layer.borderWidth = 0;
    _numBox.layer.cornerRadius = 5;
    _numBox.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightHeavy];
    _numH.constant = 17;
    _numHead.hidden = showThumb || number <= 0;
    _numHead.text = num;
    _numHead.textColor = MVColorMetaNum;
    // nhãn loại tin chữ
    NSString *label = nil, *sym = nil;
    UIColor *c = MVColorSubText;
    if (!_n && hasText) {
        if (_kind) { c = MVKColor(_kind[@"color"]); sym = [_kind[@"sym"] length] ? _kind[@"sym"] : nil; label = sym ? _kind[@"label"] : @"ghi chú"; }
        else { sym = @"text.alignleft"; label = @"tin chữ"; }
    }
    if (_plain) label = nil;                               // tin chữ kiểu thường: bỏ nhãn 📞 …3393 / ghi chú
    _kindChip.hidden = label.length == 0;
    if (label.length) {
        NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:@" "];
        if (sym) {
            NSTextAttachment *at = [NSTextAttachment new];
            at.image = [[UIImage systemImageNamed:sym withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:9 weight:UIImageSymbolWeightBold]] imageWithTintColor:c renderingMode:UIImageRenderingModeAlwaysOriginal];
            [a appendAttributedString:[NSAttributedString attributedStringWithAttachment:at]];
            [a appendAttributedString:[[NSAttributedString alloc] initWithString:@" "]];
        } else if ([_kind[@"label"] length]) {
            [a appendAttributedString:[[NSAttributedString alloc] initWithString:[_kind[@"label"] stringByAppendingString:@" "]]];
        }
        [a appendAttributedString:[[NSAttributedString alloc] initWithString:[label stringByAppendingString:@" "]]];
        [a addAttributes:@{ NSForegroundColorAttributeName: c, NSFontAttributeName: [UIFont systemFontOfSize:11 weight:UIFontWeightBold] } range:NSMakeRange(0, a.length)];
        _kindChip.attributedText = a;
        _kindChip.backgroundColor = [c colorWithAlphaComponent:0.16];
    }
    _headRow.hidden = NO;
    // tin chữ kiểu thường: 4 dòng đầu, chữ thường, không thông số
    _title.font = _plain ? [UIFont systemFontOfSize:15 weight:UIFontWeightRegular] : [UIFont systemFontOfSize:14 weight:UIFontWeightBold];
    _title.hidden = NO;
    _moreLbl.hidden = YES;
    _stripIVs.lastObject.hidden = NO;
    if (_plain) {
        NSArray<NSString *> *ls = MVCCLines(text.text);
        _title.text = [[ls subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)4, ls.count))] componentsJoinedByString:@"\n"];
        _title.numberOfLines = 4;
        _title.textColor = MVColorText;
        _chips.hidden = YES;
        _extra.hidden = YES;
        _preview.hidden = YES;
        if (ls.count <= 1) _linesBtn.hidden = YES;
        _mergeBtn.hidden = YES;
        return;
    }
    // tin chỉ có ảnh: 4 ảnh vuông trải ngang, ảnh thứ 4 "+N" (gMVStrip4)
    if (imgOnly && gMVStrip4) {
        _title.hidden = YES;
        _extra.hidden = YES;
        _chips.hidden = YES;
        _preview.hidden = YES;
        NSMutableAttributedString *m = [_meta.attributedText mutableCopy] ?: [NSMutableAttributedString new];
        UIFont *mf = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightHeavy];
        if (m.length) [m appendAttributedString:[[NSAttributedString alloc] initWithString:@" · " attributes:@{ NSFontAttributeName: mf, NSForegroundColorAttributeName: MVColorSubText }]];
        [m appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"%lu ảnh", (unsigned long)_n]
                                                                  attributes:@{ NSFontAttributeName: mf, NSForegroundColorAttributeName: [UIColor colorWithRed:1 green:0.84 blue:0.04 alpha:1] }]];
        _meta.attributedText = m;
        _meta.hidden = NO;
        _stripIVs.lastObject.hidden = YES;                 // 4 ô
        CGFloat side = MAX(64, (UIScreen.mainScreen.bounds.size.width - 40) / 4);
        for (NSUInteger k = 0; k < 4; k++) {
            UIImageView *iv = _stripIVs[k];
            iv.image = nil;
            iv.alpha = k < _n ? 1 : 0;
            if (k < _n) [self _load:photos index:k into:iv side:side];
        }
        _moreLbl.hidden = _n <= 4;
        _moreLbl.text = [NSString stringWithFormat:@"+%lu", (unsigned long)(_n - 3)];
        return;
    }
    // tin chỉ có ảnh: tiêu đề 1 dòng, dải ảnh nhỏ
    if (imgOnly) {
        _title.text = [NSString stringWithFormat:@"%lu ảnh · chưa có chữ", (unsigned long)_n];
        _title.numberOfLines = 1;
        _extra.hidden = YES;
        for (NSUInteger k = 0; k < _stripIVs.count; k++) {
            UIImageView *iv = _stripIVs[k];
            iv.image = nil;
            iv.alpha = k < _n ? 1 : 0;                     // ô trống giữ chỗ để ảnh luôn cùng cỡ
            if (k < _n) [self _load:photos index:k into:iv side:64];
        }
    } else _title.numberOfLines = 2;
}

- (void)configureText:(MVItem *)text photos:(MVItem *)photos number:(NSInteger)number
               folder:(NSString *)folderName mode:(NSInteger)mode picked:(NSArray<NSNumber *> *)picked {
    MVItem *main = text ?: photos;
    _photoUID = photos.uid;
    _n = photos.imageCount;
    BOOL hasText = text.text.length > 0;
    if ((mode == 1 || mode == 2) && !_n) mode = 0;
    if ((mode == 3 || mode == 4) && !hasText) mode = 0;
    _mode = mode;
    picked = picked ?: @[];
    UIColor *acc = MVColorAccent, *accText = MVColorAccentText, *txt = MVColorText, *sub = MVColorSubText;
    BOOL photoMode = mode == 1 || mode == 2, textMode = mode == 3, viewMode = mode == 4;

    // cỡ theo cài đặt
    _thumbW.constant = _thumbH.constant = gCCThumb;
    // icon hàng nút to hơn, cách xa hơn (gMVBigIcons) · tin vừa chữ vừa ảnh nhiều nút: to vừa phải cho vừa hàng
    BOOL busyRow = _n > 0 && hasText;
    _ic = (gMVBigIcons && _slim) ? round(gCCIcon * (busyRow ? 1.1 : 1.25)) : gCCIcon;
    for (NSLayoutConstraint *c in _iconSizes) c.constant = _ic;
    if (_slim) {
        _metaRow.spacing = gMVBigIcons ? (busyRow ? 6 : 12) : 5;
        _moveCol.spacing = gMVBigIcons ? (busyRow ? 6 : 12) : 3;
        [_metaRow setCustomSpacing:(gMVBigIcons ? (busyRow ? 10 : 18) : 16) afterView:_call];
    }
    for (NSLayoutConstraint *c in _actHeights) c.constant = gCCAct;
    _countH.constant = gCCIcon;
    [_share setImage:MVCCSym(@"square.and.arrow.up", _ic * 0.46, UIImageSymbolWeightBold) forState:UIControlStateNormal];
    [_more setImage:MVCCSym(@"ellipsis", _ic * 0.46, UIImageSymbolWeightBold) forState:UIControlStateNormal];

    // hình dáng theo cài đặt: viền, bo góc, đệm, khoảng cách
    for (UIView *v in @[ _share, _more, _check, _countBtn, _textTick, _pickAll, _up, _down, _view, _photoTick ]) { v.layer.borderWidth = gMVBorderW; v.layer.cornerRadius = gMVRadius; }
    for (UIView *v in _actBtns) { v.layer.borderWidth = gMVBorderW; v.layer.cornerRadius = gMVRadius + 1; }
    _card.layer.cornerRadius = gMVCardRadius;
    _thumbBox.layer.cornerRadius = gMVThumbRadius;
    _pads[0].constant = gMVCardPad; _pads[1].constant = -gMVCardPad; _pads[2].constant = gMVCardPad; _pads[3].constant = -gMVCardPad;
    _gaps[0].constant = gMVCardGap / 2; _gaps[1].constant = -gMVCardGap / 2;
    _textTickW.constant = _textTickH.constant = gMVTickSize;
    _photoTickW.constant = _photoTickH.constant = gMVTickSize;

    // khung thẻ: đang chọn ảnh thì ánh màu chọn, chọn chữ thì ánh màu chia sẻ
    UIColor *selC = textMode ? MVColorIconShare : (viewMode ? MVColorCardBorder : acc);
    _card.backgroundColor = mode ? MVDeep(selC) : MVColorItemCard;
    _card.layer.borderColor = (mode ? selC : MVColorCardBorder).CGColor;
    _card.layer.borderWidth = mode ? gMVCardBorderW + 0.5 : gMVCardBorderW;
    if (viewMode) { _card.backgroundColor = MVColorItemCard; _card.layer.borderColor = acc.CGColor; }

    // toàn bộ nội dung (chạm vào tin)
    _body.hidden = !viewMode;
    if (viewMode) {
        NSMutableString *b = [NSMutableString stringWithString:[MVCCLines(text.text) componentsJoinedByString:@"\n"]];
        if (text.note.length) [b appendFormat:@"\n📝 %@", text.note];
        _body.text = nil;
        _body.attributedText = MVCCColoredBody(b, txt);
    } else { _body.attributedText = nil; _body.text = nil; }

    // ảnh đại diện
    _thumb.hidden = _n == 0;
    _kind = (_n == 0 && hasText) ? MVKindOf(text.text) : nil;
    _ph.hidden = _n > 0 || _kind != nil;
    if (_n) [self _load:photos index:0 into:_thumb side:gCCThumb];
    BOOL allOn = mode == 1 || (mode == 2 && picked.count == _n);
    BOOL textOnly = _n == 0 && hasText;
    // ô tick phần ảnh: ô vuông trống viền trắng · đã chọn: tô màu chọn + ✓
    _photoTick.hidden = _n == 0 || mode == 2;
    [self _styleTick:_photoTick on:allOn color:MVColorIconCheck mark:UIColor.whiteColor];
    _thumbBox.layer.borderWidth = mode == 1 ? 3 : 0;
    _thumbBox.layer.borderColor = acc.CGColor;
    _thumbBox.backgroundColor = [UIColor colorWithWhite:0.16 alpha:1];
    _ph.tintColor = textOnly ? MVColorIconShare : sub;
    _thumbBox.accessibilityLabel = textOnly ? @"Dán tin" : @"Dán ảnh";

    // tiêu đề + ○ chọn chữ
    NSString *title = [MVCardCell cardTitleForItem:text];
    if (!title.length) title = _n ? [NSString stringWithFormat:@"%lu ảnh", (unsigned long)_n] : @"(trống)";
    _title.text = title;
    _title.textColor = text.type == MVItemTypeURL ? UIColor.linkColor : txt;
    _textTick.hidden = !hasText || photoMode;              // ô tick phần chữ cạnh tiêu đề
    [self _styleTick:_textTick on:textMode color:MVColorIconCheck mark:UIColor.whiteColor];

    // thông số: chính có khung, phụ nhỏ
    NSArray *extras = nil;
    NSArray *specs = MVCCSpecs(text.text, &extras);
    // PN chỉ cho chung cư / căn hộ (nhà nguyên căn hay nhận sai)
    if (extras.count && !MVCCIsApartment(folderName, text.text)) {
        NSMutableArray *ex = [NSMutableArray array];
        for (NSArray *x in extras) if (![x[0] isEqualToString:@"pn"]) [ex addObject:x];
        extras = ex;
    }
    for (UIView *v in _chips.arrangedSubviews) { [_chips removeArrangedSubview:v]; [v removeFromSuperview]; }
    _chips.spacing = gMVChipStyle == 2 ? 10 : 4;
    // thông số chính + phụ chung 1 hàng; hết chỗ thì phần phụ còn lại xuống dòng chữ nhỏ
    CGFloat rowW = self.contentView.bounds.size.width;
    if (rowW < 100) rowW = UIScreen.mainScreen.bounds.size.width;
    CGFloat avail = rowW - gCCThumb - gCCIcon - 2 * gMVCardPad - 36, used = 0;
    NSMutableArray *overflow = [NSMutableArray array];
    NSUInteger shown = 0;
    for (NSArray *sp in [specs arrayByAddingObjectsFromArray:extras ?: @[]]) {
        BOOL isMain = [specs containsObject:sp];
        UIView *chip = [self _chip:sp[0] label:sp[1]];
        CGFloat w = [chip systemLayoutSizeFittingSize:UILayoutFittingCompressedSize].width + _chips.spacing;
        if (!isMain && (overflow.count || used + w > avail)) { [overflow addObject:sp]; continue; }
        [_chips addArrangedSubview:chip];
        used += w;
        shown++;
    }
    if (shown) {
        UIView *fill = [UIView new];
        [fill setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisHorizontal];
        [_chips addArrangedSubview:fill];
    }
    _chips.hidden = shown == 0;
    _extra.attributedText = overflow.count ? [self _extraText:overflow] : nil;
    _extra.hidden = overflow.count == 0;
    if (!overflow.count) {                         // ghi chú / ảnh chưa có chữ: dòng chữ nhỏ
        NSString *line = nil;
        // ghi chú trên thẻ: bỏ dòng "📞 …" tự tách SĐT (vẫn giữ để tìm, xem khi mở ≡ n dòng)
        NSMutableArray *nl = [NSMutableArray array];
        for (NSString *x in MVCCLines(text.note)) if (![[x stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] hasPrefix:@"📞"]) [nl addObject:x];
        NSString *ownNote = [nl componentsJoinedByString:@" · "];
        if (ownNote.length) line = [@"📝 " stringByAppendingString:ownNote];
        else if (!text && _n) line = @"Chưa có tin chữ đi kèm";
        if (line.length) {
            _extra.attributedText = [[NSAttributedString alloc] initWithString:line attributes:@{
                NSFontAttributeName: [UIFont systemFontOfSize:12], NSForegroundColorAttributeName: sub }];
            _extra.hidden = NO;
        }
    }

    // tin chữ: 1 dòng xem trước dưới thông số (phần sau tiêu đề, bỏ dòng trống)
    NSArray<NSString *> *tl = hasText ? MVCCLines(text.text) : @[];
    _preview.hidden = YES;
    _preview.text = nil;
    if (hasText && !viewMode) {
        NSMutableArray *rest = [tl mutableCopy];
        if (rest.count) {
            NSString *first = [rest[0] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if ([first hasPrefix:title] || [title hasPrefix:first] || rest.count > 1) [rest removeObjectAtIndex:0];
        }
        NSString *pv = [rest componentsJoinedByString:@" "];
        if (pv.length) {
            _preview.text = pv;
            _preview.textColor = sub;
            _preview.hidden = NO;
        }
    }

    // 🖼 n ▾ — ô số ảnh có màu riêng · tin chữ: ≡ n dòng ▾ (mở toàn bộ nội dung)
    BOOL open = mode == 2;
    _countBtn.hidden = _n == 0;
    [_countBtn setTitle:[NSString stringWithFormat:@"%lu %@", (unsigned long)_n, mode == 2 ? @"▴" : @"▾"] forState:UIControlStateNormal];
    [_countBtn setImage:MVCCPhotoIcon(MAX(14, gCCIcon * 0.62)) forState:UIControlStateNormal];   // icon ảnh 8 màu + khung neon
    UIColor *pc = MVColorPhotoBtn;
    UIColor *cc = open ? accText : pc;
    _countBtn.backgroundColor = open ? acc : MVBtnBG(pc);
    _countBtn.layer.borderColor = (open ? UIColor.whiteColor : pc).CGColor;
    if (!open) cc = MVBtnFG(pc);
    _countBtn.tintColor = cc;
    [_countBtn setTitleColor:cc forState:UIControlStateNormal];
    MVKeyfy(_countBtn, open ? acc : nil);
    _countBtn.accessibilityLabel = [NSString stringWithFormat:@"%lu ảnh, %@", (unsigned long)_n, open ? @"thu gọn" : @"chọn từng ảnh"];

    // ≡ n dòng ▾ (tin đã gộp: ≡ n ▾ cho gọn)
    _linesH.constant = gCCIcon;
    _linesBtn.hidden = !hasText || (mode != 0 && mode != 4);
    if (!_linesBtn.hidden) {
        BOOL op = viewMode;
        UIColor *lc = MVColorIconShare;
        UIColor *fg = op ? accText : MVBtnFG(lc);
        NSUInteger nl = MAX((NSUInteger)1, tl.count);
        NSString *t = _n ? [NSString stringWithFormat:@"%lu %@", (unsigned long)nl, op ? @"▴" : @"▾"]
                         : [NSString stringWithFormat:@"%lu dòng %@", (unsigned long)nl, op ? @"▴" : @"▾"];
        [_linesBtn setTitle:t forState:UIControlStateNormal];
        [_linesBtn setImage:MVCCSym(@"text.alignleft", MAX(11, gCCIcon * 0.42), UIImageSymbolWeightBold) forState:UIControlStateNormal];
        _linesBtn.backgroundColor = op ? acc : MVBtnBG(lc);
        _linesBtn.layer.borderColor = (op ? UIColor.whiteColor : lc).CGColor;
        _linesBtn.layer.borderWidth = gMVBorderW * 0.67;
        _linesBtn.layer.cornerRadius = gMVRadius;
        _linesBtn.tintColor = fg;
        [_linesBtn setTitleColor:fg forState:UIControlStateNormal];
        MVKeyfy(_linesBtn, op ? acc : nil);
        _linesBtn.accessibilityLabel = op ? @"Thu gọn nội dung" : @"Xem toàn bộ nội dung";
    }

    // #số · thư mục · ngày · giờ — mỗi phần 1 màu (chỉnh trong Cài đặt)
    static NSDateFormatter *tf, *dfm;
    if (!tf) { tf = [NSDateFormatter new]; tf.dateFormat = @"HH:mm"; dfm = [NSDateFormatter new]; dfm.dateFormat = @"dd/MM"; }
    NSMutableAttributedString *meta = [NSMutableAttributedString new];
    UIFont *mf = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightSemibold];
    void (^addBit)(NSString *, UIColor *) = ^(NSString *t, UIColor *c) {
        if (!t.length) return;
        if (meta.length) [meta appendAttributedString:[[NSAttributedString alloc] initWithString:@" · " attributes:@{ NSFontAttributeName: mf, NSForegroundColorAttributeName: sub }]];
        [meta appendAttributedString:[[NSAttributedString alloc] initWithString:t attributes:@{ NSFontAttributeName: mf, NSForegroundColorAttributeName: c }]];
    };
    if (folderName.length) addBit([@"▪︎ " stringByAppendingString:folderName.uppercaseString], sub);
    if (main.date && gMVShowDate && !(_slim && self.dayGrouped)) addBit([dfm stringFromDate:main.date], MVColorMetaDate);
    if (main.date) addBit([tf stringFromDate:main.date], MVColorMetaTime);
    // nhãn đổi giá gần đây (💰 Đổi giá): 🔻 giảm 500k · 17/12
    {
        BOOL up = NO;
        NSString *pl = [MVPriceChange recentChangeLabelForUID:(text ?: photos).uid up:&up];
        if (pl.length && mode == 0) {
            if (meta.length) [meta appendAttributedString:[[NSAttributedString alloc] initWithString:@"  "]];
            [meta appendAttributedString:[[NSAttributedString alloc] initWithString:pl attributes:@{
                NSFontAttributeName: [UIFont systemFontOfSize:11 weight:UIFontWeightHeavy],
                NSForegroundColorAttributeName: up ? UIColor.systemOrangeColor : [UIColor colorWithRed:1 green:0.45 blue:0.42 alpha:1] }]];
        }
    }
    _meta.attributedText = meta;
    _meta.hidden = meta.length == 0;
    _metaLine.hidden = _meta.hidden;
    _headRow.hidden = _meta.hidden && _mergeBtn.hidden && !_slim;
    _metaLine.backgroundColor = [MVColorSubText colorWithAlphaComponent:0.28];
    // #số thứ tự dưới ảnh: ô rộng bằng ảnh, thẳng cột từ tin này sang tin khác
    _numBox.text = number > 0 ? [NSString stringWithFormat:@"#%ld", (long)number] : @"";
    _numBox.hidden = number <= 0;
    _numBox.textColor = MVColorMetaNum;
    _numBox.backgroundColor = MVBtnBG(MVColorMetaNum);
    _numBox.layer.borderColor = (gMVBtnStyle == 4 ? [UIColor colorWithRed:0.36 green:0.36 blue:0.38 alpha:1] : MVColorMetaNum).CGColor;
    _numBox.font = [UIFont monospacedDigitSystemFontOfSize:gMVNumFont weight:UIFontWeightHeavy];
    BOOL numBorder = (gMVBorderMask & MVBorderNum) != 0;
    _numBox.layer.borderWidth = numBorder ? MAX(0.5, MIN(gMVBorderW, 1.5)) : 0;
    if (!numBorder) _numBox.backgroundColor = UIColor.clearColor;
    _numBox.layer.cornerRadius = gMVRadius;
    _numWrapH.constant = MAX(gCCIcon, gMVSegH);
    _numH.constant = numBorder ? MIN(gCCIcon, gMVNumFont + 10) : gMVNumFont + 4;
    if (_slim) [self _slimLayoutText:text photos:photos number:number hasText:hasText];

    // ✓ · chia sẻ · ··· (ẩn khi đang thao tác ảnh / chữ)
    MVCCTint(_share, MVColorIconShare);
    MVCCTint(_more, [UIColor colorWithWhite:0.72 alpha:1]);
    _more.layer.borderColor = [UIColor colorWithWhite:0.30 alpha:1].CGColor;
    _share.hidden = mode != 0 || !(_n || hasText);
    __weak typeof(self) ws = self;
    if (@available(iOS 14.0, *)) {
        _more.menu = [UIMenu menuWithTitle:@"" children:@[[UIDeferredMenuElement elementWithProvider:^(void (^done)(NSArray<UIMenuElement *> *)) {
            UIMenu *m = ws.moreMenu ? ws.moreMenu() : nil;
            done(m.children ?: @[]);
        }]]];
    }
    _more.hidden = mode != 0;
    if (mode != 0) _check.hidden = YES;
    MVCCTint(_view, MVColorMoveBtn);                       // màu riêng ▲ ▼ 👁 (Cài đặt)
    MVCCTint(_up, MVColorMoveBtn);
    MVCCTint(_down, MVColorMoveBtn);
    _view.hidden = !hasText || (mode != 0 && mode != 4);
    [_view setImage:MVCCSym(mode == 4 ? @"eye.slash" : @"eye", _ic * 0.5, UIImageSymbolWeightBold) forState:UIControlStateNormal];
    [_up setImage:MVCCSym(@"chevron.up", _ic * 0.5, UIImageSymbolWeightHeavy) forState:UIControlStateNormal];
    [_down setImage:MVCCSym(@"chevron.down", _ic * 0.5, UIImageSymbolWeightHeavy) forState:UIControlStateNormal];
    _moveCol.hidden = mode == 2;
    // bỏ viền từng loại nút (Cài đặt → Viền nút)
    void (^noBorder)(NSArray *, NSInteger) = ^(NSArray *vs, NSInteger bit) {
        if (gMVBorderMask & bit) return;
        for (UIView *v in vs) { v.layer.borderWidth = 0; if (gMVBtnStyle != 1) v.backgroundColor = UIColor.clearColor; }
    };
    noBorder(@[ _countBtn, _linesBtn ], MVBorderCount);
    noBorder(@[ _up, _view, _down ], MVBorderMove);
    noBorder(@[ _more ], MVBorderMore);
    noBorder(@[ _share ], MVBorderShare);
    // 📞 gọi: chỉ tin có SĐT
    _phones = (gMVCallBtn && mode == 0 && hasText) ? [MVStore phoneNumbersInText:text.text] : nil;
    _call.hidden = _phones.count == 0;
    MVCCTint(_call, MVColorMoveBtn);                       // cùng màu ▲ 👁 ▼
    [_call setImage:MVCCSym(@"phone.fill", _ic * 0.5, UIImageSymbolWeightBold) forState:UIControlStateNormal];
    _call.layer.borderWidth = gMVBorderW; _call.layer.cornerRadius = gMVRadius;
    noBorder(@[ _call ], MVBorderMove);
    // ▲ 👁 ▼ 📞 không khung, vùng chạm rộng (~44pt)
    for (MVHitButton *b in @[ _up, _view, _down, _call ]) {
        b.hitOutset = gMVFlatMove ? 10 : 0;
        if (!gMVFlatMove) continue;
        b.layer.borderWidth = 0;
        b.backgroundColor = UIColor.clearColor;
        if ([[b.layer valueForKey:@"mvKey"] boolValue]) { b.layer.contents = nil; b.layer.shadowOpacity = 0; [b.layer setValue:@NO forKey:@"mvKey"]; }
    }
    _photoTick.hidden = YES;                               // tick chữ / ảnh / tất cả nằm ở khối 3 nấc
    _hasText = hasText;
    [self _styleSeg:0];

    // lưới ảnh
    _gridHead.hidden = !open;
    _grid.hidden = !open;
    if (open) {
        _pickLabel.text = [NSString stringWithFormat:@"Đã chọn %lu/%lu ảnh", (unsigned long)picked.count, (unsigned long)_n];
        _pickLabel.textColor = acc;
        BOOL all = picked.count == _n;
        [_pickAll setTitle:(all ? @"Bỏ chọn" : @"Chọn tất cả") forState:UIControlStateNormal];
        [_pickAll setTitleColor:acc forState:UIControlStateNormal];
        _pickAll.layer.borderColor = acc.CGColor;
        _pickAll.backgroundColor = MVBtnBG(acc);
        [_pickAll setTitleColor:MVBtnFG(acc) forState:UIControlStateNormal];
        MVKeyfy(_pickAll, nil);
        [_collapse setTitleColor:sub forState:UIControlStateNormal];
        [self _buildGridFor:photos picked:picked];
    } else {
        for (UIView *v in _grid.arrangedSubviews) { [_grid removeArrangedSubview:v]; [v removeFromSuperview]; }
    }

    // hàng nút
    _actions.hidden = mode == 0;
    _actBtns[4].hidden = !(mode == 1 || mode == 2);
    _actBtns[5].hidden = _actBtns[4].hidden;
    // chọn đúng 1 ảnh (tin nhiều ảnh): ◀ ▶ đổi thứ tự ảnh
    BOOL oneMove = mode == 2 && picked.count == 1 && _n > 1;
    _actBtns[6].hidden = _actBtns[7].hidden = !oneMove;
    if (oneMove) {
        NSUInteger at = picked.firstObject.unsignedIntegerValue;
        [self _styleAct:_actBtns[6] title:@"" color:MVColorPhotoBtn filled:NO enabled:at > 0];
        [_actBtns[6] setImage:MVCCSym(@"chevron.left", 14, UIImageSymbolWeightHeavy) forState:UIControlStateNormal];
        _actBtns[6].tintColor = MVBtnFG(MVColorPhotoBtn);
        [self _styleAct:_actBtns[7] title:@"" color:MVColorPhotoBtn filled:NO enabled:at + 1 < _n];
        [_actBtns[7] setImage:MVCCSym(@"chevron.right", 14, UIImageSymbolWeightHeavy) forState:UIControlStateNormal];
        _actBtns[7].tintColor = MVBtnFG(MVColorPhotoBtn);
    }
    if (mode == 1 || mode == 2) {
        NSUInteger k = mode == 2 ? picked.count : _n;
        [self _styleAct:_actBtns[4] title:@"" color:MVColorIconShare filled:NO enabled:k > 0];
        [_actBtns[4] setImage:MVCCSym(@"square.and.arrow.down", 14, UIImageSymbolWeightBold) forState:UIControlStateNormal];
        _actBtns[4].tintColor = MVBtnFG(MVColorIconShare);
        [self _styleAct:_actBtns[5] title:@"" color:MVColorIconStamp filled:NO enabled:k > 0];
        [_actBtns[5] setImage:MVCCSym(@"wand.and.stars", 14, UIImageSymbolWeightBold) forState:UIControlStateNormal];
        _actBtns[5].tintColor = MVBtnFG(MVColorIconStamp);
    }
    if (mode == 1) {
        [self _styleAct:_actBtns[0] title:[NSString stringWithFormat:@"Dán %lu ảnh", (unsigned long)_n] color:MVColorBtnDone filled:YES enabled:YES];
        [self _styleAct:_actBtns[1] title:@"Chia sẻ" color:MVColorIconShare filled:NO enabled:YES];
        [self _styleAct:_actBtns[2] title:@"Đóng dấu" color:MVColorIconStamp filled:NO enabled:YES];
        [self _styleAct:_actBtns[3] title:@"Chọn ảnh…" color:MVColorPhotoBtn filled:NO enabled:YES];
    } else if (mode == 2) {
        NSUInteger k = picked.count;
        [self _styleAct:_actBtns[0] title:[NSString stringWithFormat:@"Dán %lu ảnh", (unsigned long)k] color:MVColorBtnDone filled:YES enabled:k > 0];
        [self _styleAct:_actBtns[1] title:[NSString stringWithFormat:@"Chia sẻ %lu", (unsigned long)k] color:MVColorIconShare filled:NO enabled:k > 0];
        [self _styleAct:_actBtns[2] title:@"Đóng dấu" color:MVColorIconStamp filled:NO enabled:YES];
        [self _styleAct:_actBtns[3] title:[NSString stringWithFormat:@"Xoá %lu", (unsigned long)k] color:MVColorIconDelete filled:NO
                enabled:(k > 0 && k < _n)];   // luôn giữ lại ít nhất 1 ảnh
    } else if (mode == 4) {
        [self _styleAct:_actBtns[0] title:@"Dán tin" color:MVColorBtnDone filled:YES enabled:YES];
        [self _styleAct:_actBtns[1] title:@"Sao chép" color:acc filled:NO enabled:YES];
        [self _styleAct:_actBtns[2] title:@"Sửa" color:MVColorSpecFloor filled:NO enabled:YES];
        [self _styleAct:_actBtns[3] title:@"Thu gọn" color:[UIColor colorWithWhite:0.72 alpha:1] filled:NO enabled:YES];
    } else if (mode == 3) {
        [self _styleAct:_actBtns[0] title:@"Dán chữ" color:MVColorBtnDone filled:YES enabled:YES];
        [self _styleAct:_actBtns[1] title:@"Sao chép" color:acc filled:NO enabled:YES];
        [self _styleAct:_actBtns[2] title:@"Sửa" color:MVColorSpecFloor filled:NO enabled:YES];
        [self _styleAct:_actBtns[3] title:@"Chia sẻ" color:MVColorIconShare filled:NO enabled:YES];
    }
}
@end
