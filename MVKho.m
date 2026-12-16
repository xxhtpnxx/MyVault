#import "MVKho.h"
#import "MVStore.h"
#import "MVShared.h"
#import "MVTextPrompt.h"
#import "MVItemCell.h"
#import <PhotosUI/PhotosUI.h>
#import <Contacts/Contacts.h>
#import "MVSearchKeyboard.h"
#import "MVBubbleWindow.h"
#import <objc/message.h>

static NSMutableArray<NSDictionary *> *gOwners;

static UIColor *MVKHex(unsigned int h) { return [UIColor colorWithRed:((h >> 16) & 0xFF) / 255.0 green:((h >> 8) & 0xFF) / 255.0 blue:(h & 0xFF) / 255.0 alpha:1]; }

static NSString *MVKFold(NSString *s) {
    if (!s.length) return @"";
    s = [s stringByReplacingOccurrencesOfString:@"đ" withString:@"d"];
    s = [s stringByReplacingOccurrencesOfString:@"Đ" withString:@"d"];
    return [s stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch locale:nil];
}

static NSString *MVKDigits(NSString *s) {
    NSMutableString *o = [NSMutableString string];
    for (NSUInteger i = 0; i < s.length; i++) { unichar c = [s characterAtIndex:i]; if (c >= '0' && c <= '9') [o appendFormat:@"%C", c]; }
    return o;
}

@implementation MVKho

+ (void)setOwners:(NSArray<NSDictionary *> *)owners {
    gOwners = [NSMutableArray array];
    if (![owners isKindOfClass:NSArray.class]) return;
    for (NSDictionary *d in owners) if ([d isKindOfClass:NSDictionary.class] && [d[@"phones"] isKindOfClass:NSArray.class]) [gOwners addObject:d];
}

+ (NSArray<NSDictionary *> *)owners { if (!gOwners) gOwners = [NSMutableArray array]; return gOwners; }

+ (void)saveOwners:(NSArray<NSDictionary *> *)owners {
    gOwners = [owners mutableCopy];
    [[MVStore shared] setSharedPref:@"khoOwners" value:owners ?: @[]];
}

+ (NSArray<NSString *> *)phonesInText:(NSString *)text {
    if (!text.length) return @[];
    static NSRegularExpression *re;
    if (!re) re = [NSRegularExpression regularExpressionWithPattern:@"(?<!\\d)(?:\\+?84|0)(?:[\\s.\\-]?\\d){9}(?!\\d)" options:0 error:nil];
    NSMutableOrderedSet *out = [NSMutableOrderedSet orderedSet];
    for (NSTextCheckingResult *m in [re matchesInString:text options:0 range:NSMakeRange(0, text.length)]) {
        NSString *d = MVKDigits([text substringWithRange:m.range]);
        if ([d hasPrefix:@"84"]) d = [@"0" stringByAppendingString:[d substringFromIndex:2]];
        if (d.length == 10) [out addObject:d];
    }
    return out.array;
}

+ (NSString *)nameInText:(NSString *)text {
    if (!text.length) return nil;
    static NSArray<NSRegularExpression *> *res;
    if (!res) res = @[
        [NSRegularExpression regularExpressionWithPattern:@"Nguồn\\s*:\\s*([^\\d\\n:]{2,30}?)\\s*[\\(\\-–:]?\\s*(?:\\+?84|0)\\d" options:NSRegularExpressionCaseInsensitive error:nil],
        [NSRegularExpression regularExpressionWithPattern:@"(?:\\+?84|0)[\\d\\s.\\-]{9,13}\\s*[–\\-]\\s*([\\p{Lu}][\\p{L} ]{1,24})\\s*$" options:NSRegularExpressionAnchorsMatchLines error:nil],
        [NSRegularExpression regularExpressionWithPattern:@"(?:LH|Liên hệ|Lh)\\s*:?\\s*((?:anh|chị|cô|chú|bác|em|a|c)\\s+[\\p{L}]+(?:\\s[\\p{Lu}][\\p{L}]+)?)" options:NSRegularExpressionCaseInsensitive error:nil],
    ];
    for (NSRegularExpression *re in res) {
        NSTextCheckingResult *m = [re firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
        if (!m) continue;
        NSString *n = [[text substringWithRange:[m rangeAtIndex:1]] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" \t-–:(),."]];
        if ([n.lowercaseString hasPrefix:@"a "]) n = [@"Anh " stringByAppendingString:[n substringFromIndex:2]];
        else if ([n.lowercaseString hasPrefix:@"c "]) n = [@"Chị " stringByAppendingString:[n substringFromIndex:2]];
        if (n.length) n = [[n substringToIndex:1].uppercaseString stringByAppendingString:[n substringFromIndex:1]];
        if (n.length >= 2) return n;
    }
    return nil;
}

+ (NSDictionary *)ownerForPhone:(NSString *)phone {
    if (!phone.length) return nil;
    for (NSDictionary *o in [self owners]) if ([o[@"phones"] containsObject:phone]) return o;
    return nil;
}

+ (BOOL)registerItems:(NSArray<MVItem *> *)items {
    static NSMutableSet<NSString *> *seen;
    if (!seen) seen = [NSMutableSet set];
    NSMutableArray *owners = [[self owners] mutableCopy];
    BOOL changed = NO;
    for (MVItem *i in items) {
        if (i.type == MVItemTypeImage || !i.text.length) continue;
        NSString *key = [NSString stringWithFormat:@"%@|%lu", i.uid, (unsigned long)i.text.hash];
        if ([seen containsObject:key]) continue;
        [seen addObject:key];
        NSArray *phones = [self phonesInText:i.text];
        if (!phones.count) continue;
        NSInteger idx = NSNotFound;
        for (NSString *p in phones) {
            for (NSUInteger k = 0; k < owners.count && idx == NSNotFound; k++) if ([owners[k][@"phones"] containsObject:p]) idx = (NSInteger)k;
            if (idx != NSNotFound) break;
        }
        if (idx == NSNotFound) {
            BOOL owner = [MVKFold(i.text) rangeOfString:@"chinh chu"].location != NSNotFound || [MVKFold(i.text) rangeOfString:@"(chu)"].location != NSNotFound;
            [owners addObject:@{ @"name": [self nameInText:i.text] ?: @"Chưa đặt tên", @"phones": phones, @"role": @(owner ? 1 : 0) }];
            changed = YES;
        } else {
            NSMutableDictionary *o = [owners[idx] mutableCopy];
            NSMutableOrderedSet *ps = [NSMutableOrderedSet orderedSetWithArray:o[@"phones"]];
            NSUInteger before = ps.count;
            [ps addObjectsFromArray:phones];
            if (ps.count != before) { o[@"phones"] = ps.array; owners[idx] = o; changed = YES; }
        }
    }
    if (changed) [self saveOwners:owners];
    return changed;
}

+ (NSString *)formatPhone:(NSString *)p {
    if (p.length != 10) return p ?: @"";
    return [NSString stringWithFormat:@"%@ %@ %@", [p substringToIndex:4], [p substringWithRange:NSMakeRange(4, 3)], [p substringFromIndex:7]];
}

+ (NSString *)firstLine:(NSString *)text {
    NSString *t = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    NSRange r = [t rangeOfString:@"\n"];
    return r.location == NSNotFound ? t : [t substringToIndex:r.location];
}

static NSString *MVKExpandArea(NSString *s) {
    NSDictionary *ab = @{ @"HĐ": @"Hà Đông", @"HD": @"Hà Đông", @"NTL": @"Nam Từ Liêm", @"BTL": @"Bắc Từ Liêm", @"CG": @"Cầu Giấy", @"TX": @"Thanh Xuân",
                          @"ĐĐ": @"Đống Đa", @"HBT": @"Hai Bà Trưng", @"HM": @"Hoàng Mai", @"LB": @"Long Biên", @"TH": @"Tây Hồ", @"BĐ": @"Ba Đình", @"HK": @"Hoàn Kiếm" };
    return ab[s] ?: s;
}

static NSTextAttachment *MVKPill(NSString *s, unsigned int fg, unsigned int bg, unsigned int border, UIFont *font) {
    static NSCache *cache;
    if (!cache) cache = [NSCache new];
    NSString *key = [NSString stringWithFormat:@"%@|%x|%.1f|%d", s, fg, font.pointSize, (int)gMVKhoFull];
    UIImage *img = [cache objectForKey:key];
    if (!img) {
        UIFont *f = [UIFont systemFontOfSize:font.pointSize weight:(gMVKhoFull ? UIFontWeightRegular : UIFontWeightBold)];
        NSDictionary *at = @{ NSFontAttributeName: f, NSForegroundColorAttributeName: MVKHex(fg) };
        CGSize ts = [s sizeWithAttributes:at];
        CGSize size = CGSizeMake(ceil(ts.width) + 10, ceil(f.lineHeight) + 3);
        img = [[[UIGraphicsImageRenderer alloc] initWithSize:size format:[UIGraphicsImageRendererFormat preferredFormat]] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectInset((CGRect){CGPointZero, size}, 0.5, 0.5) cornerRadius:3];
            [MVKHex(bg) setFill]; [p fill];
            [MVKHex(border) setStroke]; p.lineWidth = 1; [p stroke];
            [s drawAtPoint:CGPointMake(5, (size.height - ts.height) / 2) withAttributes:at];
        }];
        [cache setObject:img forKey:key];
    }
    NSTextAttachment *a = [NSTextAttachment new];
    a.image = img;
    a.bounds = CGRectMake(0, round((font.capHeight - img.size.height) / 2), img.size.width, img.size.height);
    return a;
}

+ (NSAttributedString *)pillsForLine:(NSString *)line fontSize:(CGFloat)size {
    NSMutableArray<NSArray *> *pills = [NSMutableArray array];   // [text, kind]
    NSArray<NSString *> *parts = [line componentsSeparatedByString:@"|"];
    // 📍 khu vực: các phần sau dấu phẩy ở đoạn đầu ("…110 Trần Phú, Mỗ Lao, HĐ" → Mỗ Lao, Hà Đông)
    NSArray *commas = [parts.firstObject componentsSeparatedByString:@","];
    if (commas.count > 1) {
        NSMutableArray *area = [NSMutableArray array];
        for (NSUInteger k = 1; k < commas.count; k++) {
            NSString *a = [commas[k] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if (a.length) [area addObject:MVKExpandArea(a)];
        }
        if (area.count) [pills addObject:@[[@"📍 " stringByAppendingString:[area componentsJoinedByString:@", "]], @3]];
    }
    NSRegularExpressionOptions o = NSRegularExpressionCaseInsensitive;
    NSArray *specs = @[
        @[@"\\btầng\\s*(\\d{1,2})\\b", @"🏢 Tầng %@", @2],
        @[@"(?<![\\d.,])(\\d{1,2}(?:[.,]5)?)\\s*(?:tầng|t)(?![\\p{L}\\d])", @"🏢 %@ tầng", @2],
        @[@"(\\d+(?:[.,]\\d+)?)\\s*(?:m²|m2)(?![\\p{L}\\d])", @"📐 %@m²", @1],
        @[@"(\\d)\\s*(?:pn|phòng ngủ)(?![\\p{L}\\d])", @"🛏 %@PN", @4],
        @[@"(\\d+(?:[.,]\\d+)?\\s*(?:triệu|tr|tỷ|tỉ)\\d?)(?![\\p{L}\\d])", @"💰 %@", @0],
        @[@"\\bHH\\s*:?\\s*([^|\\n]{1,14})", @"🤝 HH %@", @5],
    ];
    BOOL floorDone = NO;
    for (NSArray *sp in specs) {
        int kind = [sp[2] intValue];
        if (kind == 2 && floorDone) continue;
        NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:sp[0] options:o error:nil];
        NSTextCheckingResult *m = [re firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
        if (!m) continue;
        NSString *v = [[line substringWithRange:[m rangeAtIndex:1]] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        [pills addObject:@[[NSString stringWithFormat:sp[1], v], @(kind)]];
        if (kind == 2) floorDone = YES;
    }
    static const unsigned int FG[6] = { 0x8FE39B, 0x6AA3FF, 0xC9C2FF, 0xFFA45C, 0x3FE0C5, 0xF3D257 };
    static const unsigned int BG[6] = { 0x0D2410, 0x0B1E3A, 0x1D1A35, 0x2B1606, 0x0F2E2A, 0x2A2305 };
    static const unsigned int BD[6] = { 0x3AA04A, 0x2F6FE0, 0x5B4FD6, 0xD9772A, 0x1D8F7E, 0xCFAE2A };
    // thứ tự hiển thị: khu vực, tầng, m², PN, giá, HH
    NSArray *order = @[@3, @2, @1, @4, @0, @5];
    UIFont *font = [UIFont systemFontOfSize:size];
    NSMutableAttributedString *out = [NSMutableAttributedString new];
    for (NSNumber *k in order) for (NSArray *p in pills) {
        if ([p[1] intValue] != k.intValue) continue;
        int kind = k.intValue;
        [out appendAttributedString:[NSAttributedString attributedStringWithAttachment:MVKPill(p[0], FG[kind], BG[kind], BD[kind], font)]];
        [out appendAttributedString:[[NSAttributedString alloc] initWithString:@" " attributes:@{ NSFontAttributeName: font }]];
    }
    NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
    ps.lineSpacing = 4;
    [out addAttribute:NSParagraphStyleAttributeName value:ps range:NSMakeRange(0, out.length)];
    return out;
}

+ (BOOL)item:(MVItem *)item matchesQuery:(NSString *)q {
    NSString *nq = [MVKFold(q) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (!nq.length) return YES;
    NSString *hay = item.searchKey ?: @"";
    NSMutableString *names = [NSMutableString string];
    for (NSString *p in [self phonesInText:item.text]) {
        NSDictionary *o = [self ownerForPhone:p];
        if (o[@"name"]) [names appendFormat:@" %@", MVKFold(o[@"name"])];
    }
    NSString *all = [hay stringByAppendingString:names];
    BOOL words = YES;
    for (NSString *t in [nq componentsSeparatedByString:@" "]) if (t.length && ![all containsString:t]) { words = NO; break; }
    if (words) return YES;
    NSString *dq = MVKDigits(nq);
    return dq.length >= 3 && dq.length == [nq stringByReplacingOccurrencesOfString:@" " withString:@""].length
        && [MVKDigits(item.text ?: @"") containsString:dq];
}

+ (void)call:(NSString *)phone {
    if (!phone.length) return;
    [UIApplication.sharedApplication openURL:[NSURL URLWithString:[@"tel:" stringByAppendingString:phone]] options:@{} completionHandler:nil];
}

+ (void)zalo:(NSString *)phone {
    if (!phone.length) return;
    MVStore *store = [MVStore shared];
    UIPasteboard.generalPasteboard.string = phone;        // có sẵn số để dán nếu Zalo chưa tự mở đúng cuộc trò chuyện
    [store syncChangeCount];
    if (store.isClient) { [store sendCommand:@{ @"op": @"openZalo", @"phone": phone }]; return; }
    [self openZaloInSpringBoard:phone];
}

// Mở đúng app Zalo chính (com.vng.zalo) kèm link zalo.me/<sđt> — không để iOS chọn "Zalo 2"
+ (void)openZaloInSpringBoard:(NSString *)phone {
    if (![phone isKindOfClass:NSString.class] || !phone.length) return;
    NSURL *url = [NSURL URLWithString:[@"https://zalo.me/" stringByAppendingString:phone]];
    NSString *bid = @"com.vng.zalo";
    id ws = ((id (*)(id, SEL))objc_msgSend)(NSClassFromString(@"LSApplicationWorkspace"), NSSelectorFromString(@"defaultWorkspace"));
    BOOL installed = [ws respondsToSelector:NSSelectorFromString(@"applicationIsInstalled:")]
        && ((BOOL (*)(id, SEL, id))objc_msgSend)(ws, NSSelectorFromString(@"applicationIsInstalled:"), bid);
    // Mở app Zalo chính (SĐT đã chép sẵn để dán vào ô tìm) — không gọi dịch vụ hệ thống từ chính SpringBoard
    SEL openApp = NSSelectorFromString(@"openApplicationWithBundleID:");
    if (installed && [ws respondsToSelector:openApp]) {
        ((BOOL (*)(id, SEL, id))objc_msgSend)(ws, openApp, bid);
        return;
    }
    [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
}
@end

#pragma mark - Thẻ căn trong kho

@implementation MVKhoCell {
    UIView *_card;
    UILabel *_titleL, *_pillsL, *_infoL, *_rawL, *_ownerL;
    UIButton *_callB, *_zaloB;
    UIView *_ownerBar;
}

static UIButton *MVKBtn(NSString *title, unsigned int bg, unsigned int border, unsigned int fg) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    [b setTitleColor:MVKHex(fg) forState:UIControlStateNormal];
    b.backgroundColor = MVKHex(bg);
    b.layer.borderColor = MVKHex(border).CGColor;
    b.layer.borderWidth = 1.3;
    b.layer.cornerRadius = 5;
    [b.widthAnchor constraintEqualToConstant:40].active = YES;
    [b.heightAnchor constraintEqualToConstant:30].active = YES;
    return b;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid {
    if (!(self = [super initWithStyle:style reuseIdentifier:rid])) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    UIView *cv = self.contentView;
    _card = [UIView new];
    _card.translatesAutoresizingMaskIntoConstraints = NO;
    _card.backgroundColor = MVColorItemCard;
    _card.layer.cornerRadius = 8;
    _card.layer.borderWidth = 1;
    _card.layer.borderColor = [MVKHex(0xF5C04A) colorWithAlphaComponent:0.35].CGColor;
    _card.clipsToBounds = YES;
    [cv addSubview:_card];

    _titleL = [UILabel new]; _titleL.numberOfLines = 3; _titleL.textColor = UIColor.whiteColor;
    _pillsL = [UILabel new]; _pillsL.numberOfLines = 0;
    _infoL = [UILabel new]; _infoL.font = [UIFont systemFontOfSize:11]; _infoL.textColor = UIColor.secondaryLabelColor;
    _rawL = [UILabel new]; _rawL.numberOfLines = 0; _rawL.font = [UIFont systemFontOfSize:12]; _rawL.textColor = [UIColor colorWithWhite:0.82 alpha:1];
    // kiểu "hiện hết nội dung" (gMVKhoFull): ngày lên nguồn nhỏ · toàn bộ tin (chữ thường) · thông số nhãn mảnh ở cuối
    UIStackView *top = [[UIStackView alloc] initWithArrangedSubviews:(gMVKhoFull ? @[_titleL, _rawL, _pillsL, _infoL] : @[_titleL, _pillsL, _infoL, _rawL])];
    top.axis = UILayoutConstraintAxisVertical; top.spacing = 4;
    top.layoutMarginsRelativeArrangement = YES;
    top.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(7, 8, 7, 8);

    _ownerL = [UILabel new]; _ownerL.numberOfLines = 2; _ownerL.font = [UIFont systemFontOfSize:12];
    _callB = MVKBtn(@"📞", 0x0D2410, 0x3AA04A, 0x8FE39B);
    _zaloB = MVKBtn(@"Zalo", 0x0B1E3A, 0x2F6FE0, 0x6AA3FF);
    [_callB addTarget:self action:@selector(_call) forControlEvents:UIControlEventTouchUpInside];
    [_zaloB addTarget:self action:@selector(_zalo) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *ob = [[UIStackView alloc] initWithArrangedSubviews:@[_ownerL, _callB, _zaloB]];
    ob.spacing = 6; ob.alignment = UIStackViewAlignmentCenter;
    ob.layoutMarginsRelativeArrangement = YES;
    ob.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(5, 8, 5, 6);
    _ownerBar = [UIView new];
    _ownerBar.backgroundColor = MVKHex(0x101A1E);
    ob.translatesAutoresizingMaskIntoConstraints = NO;
    [_ownerBar addSubview:ob];
    [NSLayoutConstraint activateConstraints:@[
        [ob.leadingAnchor constraintEqualToAnchor:_ownerBar.leadingAnchor], [ob.trailingAnchor constraintEqualToAnchor:_ownerBar.trailingAnchor],
        [ob.topAnchor constraintEqualToAnchor:_ownerBar.topAnchor], [ob.bottomAnchor constraintEqualToAnchor:_ownerBar.bottomAnchor],
    ]];
    UIStackView *all = [[UIStackView alloc] initWithArrangedSubviews:@[top, _ownerBar]];
    all.axis = UILayoutConstraintAxisVertical;
    all.translatesAutoresizingMaskIntoConstraints = NO;
    [_card addSubview:all];
    [NSLayoutConstraint activateConstraints:@[
        [_card.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor constant:3],
        [_card.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-4],
        [_card.topAnchor constraintEqualToAnchor:cv.topAnchor constant:3],
        [_card.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-3],
        [all.leadingAnchor constraintEqualToAnchor:_card.leadingAnchor], [all.trailingAnchor constraintEqualToAnchor:_card.trailingAnchor],
        [all.topAnchor constraintEqualToAnchor:_card.topAnchor], [all.bottomAnchor constraintEqualToAnchor:_card.bottomAnchor],
    ]];
    return self;
}

- (void)_call { if (self.onCall) self.onCall(); }

// Kho kiểu A: hiện hết nội dung tin, chữ thường; "Ngày lên nguồn" thành dòng nhỏ trên đầu; thông số nhãn mảnh ở cuối
- (void)_configureFull:(MVItem *)item photos:(NSUInteger)photos fontSize:(CGFloat)fs line:(NSString *)line {
    static NSRegularExpression *dateRe;
    if (!dateRe) dateRe = [NSRegularExpression regularExpressionWithPattern:@"ng[aà]y\\s*l[eê]n\\s*ngu[oồ]n\\s*:?\\s*(\\d{1,2}/\\d{1,2})" options:NSRegularExpressionCaseInsensitive error:nil];
    NSString *date = nil;
    NSMutableArray *keep = [NSMutableArray array];
    for (NSString *l in [item.text ?: @"" componentsSeparatedByString:@"\n"]) {
        NSTextCheckingResult *m = [dateRe firstMatchInString:l options:0 range:NSMakeRange(0, l.length)];
        if (m) { if (!date) date = [l substringWithRange:[m rangeAtIndex:1]]; continue; }   // bỏ dòng "Ngày lên nguồn"
        [keep addObject:l];
    }
    while (keep.count && ![[keep.firstObject stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] length]) [keep removeObjectAtIndex:0];
    NSString *body = [[keep componentsJoinedByString:@"\n"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    _titleL.font = [UIFont systemFontOfSize:fs - 3];
    _titleL.textColor = [UIColor colorWithWhite:0.6 alpha:1];
    _titleL.numberOfLines = 1;
    _titleL.text = date ? [@"📅 lên nguồn " stringByAppendingString:date] : nil;
    _titleL.hidden = date == nil;
    NSMutableAttributedString *raw = [MVKRawText(body, fs) mutableCopy];
    [raw addAttribute:NSForegroundColorAttributeName value:[UIColor colorWithWhite:0.9 alpha:1] range:NSMakeRange(0, raw.length)];
    NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
    ps.lineSpacing = 2;
    [raw addAttribute:NSParagraphStyleAttributeName value:ps range:NSMakeRange(0, raw.length)];
    _rawL.attributedText = raw;
    _rawL.hidden = body.length == 0;
    // thông số lấy từ cả tin (mỗi dòng một đoạn), chữ thường
    NSString *src = [[keep componentsJoinedByString:@" | "] stringByReplacingOccurrencesOfString:@"\r" withString:@""];
    _pillsL.attributedText = [MVKho pillsForLine:(src.length ? src : line) fontSize:MAX(10, fs - 2)];
    _pillsL.hidden = _pillsL.attributedText.length == 0;
    _infoL.text = photos ? [NSString stringWithFormat:@"📷 %lu ảnh · chạm để xem", (unsigned long)photos] : nil;
    _infoL.hidden = photos == 0;
}
- (void)_zalo { if (self.onZalo) self.onZalo(); }

static NSAttributedString *MVKRawText(NSString *text, CGFloat size) {
    NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:text ?: @"" attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:size], NSForegroundColorAttributeName: [UIColor colorWithWhite:0.82 alpha:1] }];
    static NSRegularExpression *re;
    if (!re) re = [NSRegularExpression regularExpressionWithPattern:@"(?<!\\d)(?:\\+?84|0)(?:[\\s.\\-]?\\d){9}(?!\\d)" options:0 error:nil];
    for (NSTextCheckingResult *m in [re matchesInString:a.string options:0 range:NSMakeRange(0, a.length)]) {
        [a addAttributes:@{ NSForegroundColorAttributeName: MVKHex(0xFF9AB3), NSBackgroundColorAttributeName: [MVKHex(0xE0567A) colorWithAlphaComponent:0.22],
                            NSFontAttributeName: [UIFont systemFontOfSize:size weight:UIFontWeightBold] } range:m.range];
    }
    return a;
}

- (void)configureWithItem:(MVItem *)item photos:(NSUInteger)photos expanded:(BOOL)expanded {
    CGFloat fs = MAX(11, [MVItemCell fontSize]);
    NSString *line = [MVKho firstLine:item.text];
    if (gMVKhoFull) [self _configureFull:item photos:photos fontSize:fs line:line];
    else {
    _titleL.font = [UIFont systemFontOfSize:fs + 1 weight:UIFontWeightBold];
    _titleL.textColor = UIColor.whiteColor;
    _titleL.hidden = NO;
    _infoL.hidden = NO;
    _titleL.text = line;
    _titleL.numberOfLines = expanded ? 0 : 3;
    _pillsL.attributedText = [MVKho pillsForLine:line fontSize:MAX(10, fs - 2)];
    _pillsL.hidden = _pillsL.attributedText.length == 0;
    _infoL.text = photos ? [NSString stringWithFormat:@"📷 %lu ảnh · chạm để xem · giữ lâu để xem tin gốc", (unsigned long)photos] : @"Chạm để xem chi tiết · giữ lâu để xem tin gốc";
    _rawL.hidden = !expanded;
    _rawL.attributedText = expanded ? MVKRawText(item.text, fs - 1) : nil;
    }
    NSArray *phones = [MVKho phonesInText:item.text];
    NSString *phone = phones.firstObject;
    NSDictionary *o = [MVKho ownerForPhone:phone];
    NSString *name = o[@"name"] ?: [MVKho nameInText:item.text] ?: @"—";
    static NSDateFormatter *df;
    if (!df) { df = [NSDateFormatter new]; df.dateFormat = @"dd/MM"; }
    NSMutableAttributedString *ow = [[NSMutableAttributedString alloc] initWithString:[NSString stringWithFormat:@"👤 %@%@ · ", [o[@"role"] intValue] == 1 ? @"Chủ: " : @"Nguồn: ", name]
        attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:fs - 1], NSForegroundColorAttributeName: MVKHex(0xBBEEEE) }];
    [ow appendAttributedString:[[NSAttributedString alloc] initWithString:(phone ? [MVKho formatPhone:phone] : @"chưa có SĐT")
        attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:fs - 1 weight:UIFontWeightBold], NSForegroundColorAttributeName: UIColor.whiteColor }]];
    if (phones.count > 1) [ow appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@" +%lu", (unsigned long)phones.count - 1]
        attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:fs - 2], NSForegroundColorAttributeName: UIColor.secondaryLabelColor }]];
    [ow appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"\nLưu %@", [df stringFromDate:item.favoritedAt ?: item.date]]
        attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:fs - 3], NSForegroundColorAttributeName: UIColor.tertiaryLabelColor }]];
    _ownerL.attributedText = ow;
    _callB.hidden = _zaloB.hidden = phone == nil;
}
@end

#pragma mark - Chi tiết căn (ảnh, tin gốc, đầu chủ)

@interface MVKhoDetailController () <PHPickerViewControllerDelegate>
@end

@implementation MVKhoDetailController {
    MVItem *_item;
    NSArray<MVItem *> *_photoItems;
    NSMutableArray<UIImageView *> *_views;
    UIStackView *_row;
    UIScrollView *_gal;
    UILabel *_countL;
}

- (UIImageView *)_addImageView:(UIImage *)img {
    UIImageView *iv = [[UIImageView alloc] initWithImage:img];
    iv.contentMode = UIViewContentModeScaleAspectFill;
    iv.clipsToBounds = YES;
    iv.layer.cornerRadius = 6;
    iv.backgroundColor = [UIColor colorWithWhite:0.15 alpha:1];
    [iv.widthAnchor constraintEqualToConstant:150].active = YES;
    [_row addArrangedSubview:iv];
    [_views addObject:iv];
    return iv;
}

- (void)_updateCount {
    _countL.text = _views.count ? [NSString stringWithFormat:@"📷 %lu ảnh · nén nhẹ khi thêm (tối đa 1600px)", (unsigned long)_views.count]
                                : @"📷 Chưa có ảnh — Thêm từ Ảnh, hoặc chép ảnh trong CopyHTPN rồi bấm Dán ảnh";
}

- (void)_addImages:(NSArray<UIImage *> *)imgs {
    if (!imgs.count) return;
    [[MVStore shared] addImages:imgs toItem:_item];
    for (UIImage *i in imgs) [self _addImageView:i];
    _gal.hidden = NO;
    [self _updateCount];
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
}

- (void)_pastePhotos {
    NSArray<UIImage *> *imgs = UIPasteboard.generalPasteboard.images;
    if (!imgs.count) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Bộ nhớ tạm không có ảnh"
            message:@"Chép ảnh trước (trong CopyHTPN: chạm tin ảnh / chia sẻ → Sao chép), rồi bấm Dán ảnh." preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    [self _addImages:imgs];
}

- (void)_pickPhotos {
    if (![MVStore shared].isClient || !NSClassFromString(@"PHPickerViewController")) {   // bảng SpringBoard: không mở trình chọn ảnh (dễ làm treo SpringBoard)
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Thêm ảnh từ Ảnh"
            message:@"Mở bảng CopyHTPN bên trong một app (vuốt từ bàn phím) để chọn ảnh, hoặc chép ảnh rồi bấm Dán ảnh." preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    PHPickerConfiguration *cfg = [PHPickerConfiguration new];
    cfg.filter = [PHPickerFilter imagesFilter];
    cfg.selectionLimit = 0;
    PHPickerViewController *p = [[PHPickerViewController alloc] initWithConfiguration:cfg];
    p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    if (!results.count) return;
    NSMutableArray *imgs = [NSMutableArray array];
    dispatch_group_t g = dispatch_group_create();
    NSLock *lock = [NSLock new];
    for (PHPickerResult *r in results) {
        if (![r.itemProvider canLoadObjectOfClass:UIImage.class]) continue;
        dispatch_group_enter(g);
        [r.itemProvider loadObjectOfClass:UIImage.class completionHandler:^(id obj, NSError *e) {
            if ([obj isKindOfClass:UIImage.class]) { [lock lock]; [imgs addObject:obj]; [lock unlock]; }
            dispatch_group_leave(g);
        }];
    }
    __weak typeof(self) ws = self;
    dispatch_group_notify(g, dispatch_get_main_queue(), ^{ [ws _addImages:imgs]; });
}

- (instancetype)initWithItem:(MVItem *)item photoItems:(NSArray<MVItem *> *)photoItems {
    if ((self = [super init])) { _item = item; _photoItems = photoItems; }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Chi tiết căn";
    self.view.backgroundColor = MVColorSidebar;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    UIScrollView *sv = [UIScrollView new];
    sv.translatesAutoresizingMaskIntoConstraints = NO;
    sv.alwaysBounceVertical = YES;
    [self.view addSubview:sv];
    UIStackView *st = [UIStackView new];
    st.axis = UILayoutConstraintAxisVertical; st.spacing = 10;
    st.translatesAutoresizingMaskIntoConstraints = NO;
    [sv addSubview:st];
    [NSLayoutConstraint activateConstraints:@[
        [sv.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor], [sv.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [sv.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor], [sv.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [st.leadingAnchor constraintEqualToAnchor:sv.contentLayoutGuide.leadingAnchor constant:10],
        [st.trailingAnchor constraintEqualToAnchor:sv.contentLayoutGuide.trailingAnchor constant:-10],
        [st.topAnchor constraintEqualToAnchor:sv.contentLayoutGuide.topAnchor constant:8],
        [st.bottomAnchor constraintEqualToAnchor:sv.contentLayoutGuide.bottomAnchor constant:-30],
        [st.widthAnchor constraintEqualToAnchor:sv.frameLayoutGuide.widthAnchor constant:-20],
    ]];

    // Ảnh: chỉ tải khi mở căn
    NSMutableArray<NSArray *> *refs = [NSMutableArray array];   // [item, index]
    for (MVItem *p in _photoItems) for (NSUInteger k = 0; k < p.imageCount; k++) [refs addObject:@[p, @(k)]];
    UIScrollView *gal = [UIScrollView new];
    gal.showsHorizontalScrollIndicator = NO;
    [gal.heightAnchor constraintEqualToConstant:200].active = YES;
    _row = [UIStackView new];
    _row.spacing = 6;
    _row.translatesAutoresizingMaskIntoConstraints = NO;
    [gal addSubview:_row];
    [NSLayoutConstraint activateConstraints:@[
        [_row.leadingAnchor constraintEqualToAnchor:gal.contentLayoutGuide.leadingAnchor], [_row.trailingAnchor constraintEqualToAnchor:gal.contentLayoutGuide.trailingAnchor],
        [_row.topAnchor constraintEqualToAnchor:gal.contentLayoutGuide.topAnchor], [_row.bottomAnchor constraintEqualToAnchor:gal.contentLayoutGuide.bottomAnchor],
        [_row.heightAnchor constraintEqualToAnchor:gal.frameLayoutGuide.heightAnchor],
    ]];
    _gal = gal;
    _views = [NSMutableArray array];
    for (NSUInteger n = 0; n < refs.count; n++) {
        UIImageView *iv = [self _addImageView:nil];
        MVItem *p = refs[n][0]; NSUInteger k = [refs[n][1] unsignedIntegerValue];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            UIImage *img = [[MVStore shared] fullImageForItem:p index:k] ?: [p imageAtIndex:k];
            dispatch_async(dispatch_get_main_queue(), ^{ iv.image = img; });
        });
    }
    gal.hidden = refs.count == 0;
    [st addArrangedSubview:gal];
    _countL = [UILabel new];
    _countL.font = [UIFont systemFontOfSize:12]; _countL.textColor = UIColor.secondaryLabelColor;
    [self _updateCount];
    UIButton *add = MVKBtn(@"＋ Thêm ảnh", 0x1D1A35, 0x5B4FD6, 0xC9C2FF);
    UIButton *paste = MVKBtn(@"📋 Dán ảnh", 0x2B1606, 0xD9772A, 0xFFA45C);
    UIButton *share = MVKBtn(@"↑ Chia sẻ", 0x0B1E3A, 0x2F6FE0, 0x6AA3FF);
    for (UIButton *b in @[add, paste, share]) {
        for (NSLayoutConstraint *c in b.constraints) if (c.firstAttribute == NSLayoutAttributeWidth) c.active = NO;
        b.titleLabel.adjustsFontSizeToFitWidth = YES;
    }
    [add addTarget:self action:@selector(_pickPhotos) forControlEvents:UIControlEventTouchUpInside];
    [paste addTarget:self action:@selector(_pastePhotos) forControlEvents:UIControlEventTouchUpInside];
    [share addTarget:self action:@selector(_shareImages:) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *bar = [[UIStackView alloc] initWithArrangedSubviews:@[add, paste, share]];
    bar.distribution = UIStackViewDistributionFillEqually; bar.spacing = 6;
    [st addArrangedSubview:_countL];
    [st addArrangedSubview:bar];

    // Dòng đầu + nhãn
    NSString *line = [MVKho firstLine:_item.text];
    UILabel *t = [UILabel new]; t.numberOfLines = 0; t.text = line;
    t.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold]; t.textColor = UIColor.whiteColor;
    UILabel *pl = [UILabel new]; pl.numberOfLines = 0; pl.attributedText = [MVKho pillsForLine:line fontSize:12];
    [st addArrangedSubview:t];
    [st addArrangedSubview:pl];

    // Đầu chủ
    for (NSString *p in [MVKho phonesInText:_item.text]) {
        NSDictionary *o = [MVKho ownerForPhone:p];
        UILabel *ol = [UILabel new]; ol.numberOfLines = 2;
        ol.font = [UIFont systemFontOfSize:13];
        ol.text = [NSString stringWithFormat:@"👤 %@ · %@", o[@"name"] ?: [MVKho nameInText:_item.text] ?: @"—", [MVKho formatPhone:p]];
        UIButton *c = MVKBtn(@"📞", 0x0D2410, 0x3AA04A, 0x8FE39B);
        UIButton *z = MVKBtn(@"Zalo", 0x0B1E3A, 0x2F6FE0, 0x6AA3FF);
        UIButton *cp = MVKBtn(@"📋", 0x1D1A35, 0x5B4FD6, 0xC9C2FF);
        [c addAction:[UIAction actionWithHandler:^(UIAction *a) { [MVKho call:p]; }] forControlEvents:UIControlEventTouchUpInside];
        [z addAction:[UIAction actionWithHandler:^(UIAction *a) { [MVKho zalo:p]; }] forControlEvents:UIControlEventTouchUpInside];
        [cp addAction:[UIAction actionWithHandler:^(UIAction *a) { [[MVStore shared] syncChangeCount]; UIPasteboard.generalPasteboard.string = p; [[MVStore shared] syncChangeCount]; }] forControlEvents:UIControlEventTouchUpInside];
        UIStackView *r = [[UIStackView alloc] initWithArrangedSubviews:@[ol, c, z, cp]];
        r.spacing = 6; r.alignment = UIStackViewAlignmentCenter;
        [st addArrangedSubview:r];
    }

    // Ghi chú riêng (nếu có)
    if (_item.note.length) {
        UILabel *n = [UILabel new]; n.numberOfLines = 0;
        n.text = [@"📝 " stringByAppendingString:_item.note];
        n.font = [UIFont systemFontOfSize:13]; n.textColor = MVKHex(0xF3D257);
        [st addArrangedSubview:n];
    }

    // Tin gốc đầy đủ (chọn / chép được)
    UITextView *raw = [UITextView new];
    raw.editable = NO; raw.scrollEnabled = NO;
    raw.backgroundColor = [UIColor colorWithWhite:0.06 alpha:1];
    raw.layer.cornerRadius = 6;
    raw.textContainerInset = UIEdgeInsetsMake(8, 6, 8, 6);
    raw.attributedText = MVKRawText(_item.text, 13);
    [st addArrangedSubview:raw];
}

- (void)_shareImages:(UIButton *)sender {
    NSMutableArray *imgs = [NSMutableArray array];
    for (UIImageView *iv in _views) if (iv.image) [imgs addObject:iv.image];
    if (!imgs.count) return;
    UIActivityViewController *a = [[UIActivityViewController alloc] initWithActivityItems:imgs applicationActivities:nil];
    a.popoverPresentationController.sourceView = sender;
    [self presentViewController:a animated:YES completion:nil];
}
@end


#pragma mark - Chọn đầu chủ từ Danh bạ (danh sách riêng, đọc thẳng Danh bạ iPhone)

@interface MVKhoContactsPicker : UITableViewController <UISearchBarDelegate>
@property (nonatomic, copy) void (^onPick)(NSString *name, NSArray<NSString *> *phones);
@end

@implementation MVKhoContactsPicker {
    NSArray<NSDictionary *> *_all, *_shown;   // {name, phones[], key}
    UISearchBar *_search;
    UILabel *_empty;
    MVSearchKeyboard *_kb;                    // bảng SpringBoard: bàn phím CopyHTPN
    NSArray<NSString *> *_letters;            // mục A-Z (khi không tìm)
    NSArray<NSArray<NSDictionary *> *> *_sections;
}

- (void)_regroup {
    NSMutableArray *letters = [NSMutableArray array], *secs = [NSMutableArray array];
    if (_search.text.length) { _letters = @[]; _sections = @[_shown ?: @[]]; return; }
    for (NSDictionary *d in _shown) {
        NSString *k = [d[@"key"] length] ? [[d[@"key"] substringToIndex:1] uppercaseString] : @"#";
        unichar ch = [k characterAtIndex:0];
        if (ch < 'A' || ch > 'Z') k = @"#";
        if (![letters.lastObject isEqualToString:k]) { [letters addObject:k]; [secs addObject:[NSMutableArray array]]; }
        [secs.lastObject addObject:d];
    }
    _letters = letters; _sections = secs;
}

- (BOOL)searchBarShouldBeginEditing:(UISearchBar *)sb {
    if ([MVStore shared].isClient) return YES;          // trong app: bàn phím iOS
    // SpringBoard: thử bàn phím iOS trước; không lên trong 0,8 giây thì dùng bàn phím CopyHTPN
    __block BOOL shown = NO;
    __block id obs = [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardWillShowNotification object:nil queue:NSOperationQueue.mainQueue
                                                                usingBlock:^(NSNotification *n) { shown = YES; }];
    [self.view.window makeKeyWindow];
    [MVBubbleWindow requestKeyboardFocusFor:self.view.window];
    __weak typeof(self) ws = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter removeObserver:obs];
        __strong typeof(ws) s = ws;
        if (!s || shown) return;
        [s->_search resignFirstResponder];
        [s _showKeyboard];
    });
    return YES;
}

- (void)_setQuery:(NSString *)q {
    _search.text = q;
    [self searchBar:_search textDidChange:q];
}

- (void)_showKeyboard {
    if (_kb) return;
    __weak typeof(self) ws = self;
    _kb = [MVSearchKeyboard new];
    _kb.translatesAutoresizingMaskIntoConstraints = NO;
    _kb.onInsert = ^(NSString *c) { __strong typeof(ws) s = ws; [s _setQuery:[(s->_search.text ?: @"") stringByAppendingString:c]]; };
    _kb.onDelete = ^{
        __strong typeof(ws) s = ws; NSString *t = s->_search.text;
        if (t.length) [s _setQuery:[t substringToIndex:[t rangeOfComposedCharacterSequenceAtIndex:t.length - 1].location]];
    };
    _kb.onClear = ^{ [ws _setQuery:@""]; };
    _kb.onDone = ^{ [ws _hideKeyboard]; };
    _kb.onAccentInput = ^{
        __strong typeof(ws) s = ws;
        [MVTextPrompt showWithTitle:@"Tìm trong danh bạ" message:nil placeholder:@"Tên hoặc số" text:s->_search.text okButton:@"Tìm" otherButton:nil
                         hideWindow:s.view.window completion:^(NSInteger b, NSString *t) { if (b == 0) dispatch_async(dispatch_get_main_queue(), ^{ [ws _setQuery:t ?: @""]; }); }];
    };
    UIView *host = self.navigationController.view ?: self.view;
    [host addSubview:_kb];
    [NSLayoutConstraint activateConstraints:@[
        [_kb.leadingAnchor constraintEqualToAnchor:host.leadingAnchor], [_kb.trailingAnchor constraintEqualToAnchor:host.trailingAnchor],
        [_kb.bottomAnchor constraintEqualToAnchor:host.bottomAnchor],
    ]];
    [host layoutIfNeeded];
    UIEdgeInsets in = self.tableView.contentInset; in.bottom = _kb.bounds.size.height;
    self.tableView.contentInset = in; self.tableView.verticalScrollIndicatorInsets = in;
}

- (void)_hideKeyboard {
    [_kb removeFromSuperview]; _kb = nil;
    UIEdgeInsets in = self.tableView.contentInset; in.bottom = 0;
    self.tableView.contentInset = in; self.tableView.verticalScrollIndicatorInsets = in;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"📇 Danh bạ";
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.tableView.backgroundColor = MVColorSidebar;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(_cancel)];
    _search = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, 320, 44)];
    _search.placeholder = @"Tìm tên hoặc số";
    _search.searchBarStyle = UISearchBarStyleMinimal;
    _search.delegate = self;
    self.tableView.tableHeaderView = _search;
    _empty = [UILabel new];
    _empty.textAlignment = NSTextAlignmentCenter;
    _empty.numberOfLines = 0;
    _empty.textColor = UIColor.secondaryLabelColor;
    _empty.text = @"Đang đọc danh bạ…";
    self.tableView.backgroundView = _empty;
    [self _load];
}
- (void)_cancel { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)_load {
    Class storeCls = NSClassFromString(@"CNContactStore");
    if (!storeCls) { _empty.text = @"Không mở được Danh bạ trên máy này."; return; }
    CNContactStore *store = [storeCls new];
    __weak typeof(self) ws = self;
    [store requestAccessForEntityType:CNEntityTypeContacts completionHandler:^(BOOL granted, NSError *err) {
        if (!granted) {
            dispatch_async(dispatch_get_main_queue(), ^{ __strong typeof(ws) s = ws; if (s) s->_empty.text = @"Chưa có quyền đọc Danh bạ.\nVào Cài đặt → Quyền riêng tư → Danh bạ để cho phép, hoặc dùng Tự nhập."; });
            return;
        }
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSMutableArray *rows = [NSMutableArray array];
            CNContactFetchRequest *req = [[CNContactFetchRequest alloc] initWithKeysToFetch:@[CNContactGivenNameKey, CNContactFamilyNameKey, CNContactOrganizationNameKey, CNContactPhoneNumbersKey]];
            req.sortOrder = CNContactSortOrderGivenName;
            [store enumerateContactsWithFetchRequest:req error:nil usingBlock:^(CNContact *ct, BOOL *stop) {
                NSMutableArray *ph = [NSMutableArray array];
                for (CNLabeledValue<CNPhoneNumber *> *lv in ct.phoneNumbers) {
                    NSArray *p = [MVKho phonesInText:lv.value.stringValue];
                    if (p.count) [ph addObject:p.firstObject];
                    else if (lv.value.stringValue.length) [ph addObject:lv.value.stringValue];
                }
                if (!ph.count) return;
                NSString *name = [[NSString stringWithFormat:@"%@ %@", ct.givenName ?: @"", ct.familyName ?: @""] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
                if (!name.length) name = ct.organizationName.length ? ct.organizationName : ph.firstObject;
                NSString *key = [NSString stringWithFormat:@"%@ %@", MVKFold(name), [ph componentsJoinedByString:@" "]];
                [rows addObject:@{ @"name": name, @"phones": ph, @"key": key }];
            }];
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(ws) s = ws; if (!s) return;
                s->_all = rows; s->_shown = rows;
                [s _regroup];
                s->_empty.text = rows.count ? nil : @"Danh bạ không có ai có số điện thoại.";
                s.tableView.backgroundView = rows.count ? nil : s->_empty;
                [s.tableView reloadData];
            });
        });
    }];
}
- (void)searchBar:(UISearchBar *)sb textDidChange:(NSString *)t {
    NSString *q = MVKFold([t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]);
    NSString *dq = MVKDigits(q);
    if (!q.length) _shown = _all;
    else {
        NSMutableArray *r = [NSMutableArray array];
        for (NSDictionary *d in _all) {
            if ([d[@"key"] containsString:q] || (dq.length >= 3 && [MVKDigits(d[@"key"]) containsString:dq])) [r addObject:d];
        }
        _shown = r;
    }
    [self _regroup];
    [self.tableView reloadData];
}
- (void)searchBarSearchButtonClicked:(UISearchBar *)sb { [sb resignFirstResponder]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return (NSInteger)_sections.count; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_sections[s].count; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s { return s < (NSInteger)_letters.count ? _letters[s] : nil; }
- (NSArray<NSString *> *)sectionIndexTitlesForTableView:(UITableView *)tv { return _letters.count > 1 ? _letters : nil; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"c"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"c"];
    NSDictionary *d = _sections[ip.section][ip.row];
    c.backgroundColor = MVColorItemCard;
    c.textLabel.text = d[@"name"];
    NSMutableArray *f = [NSMutableArray array];
    for (NSString *p in d[@"phones"]) [f addObject:[MVKho formatPhone:p]];
    c.detailTextLabel.text = [f componentsJoinedByString:@" · "];
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    BOOL known = NO;
    for (NSString *p in d[@"phones"]) if ([MVKho ownerForPhone:p]) { known = YES; break; }
    c.accessoryType = known ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *d = _sections[ip.section][ip.row];
    if (self.onPick) self.onPick(d[@"name"], d[@"phones"]);
    [self dismissViewControllerAnimated:YES completion:nil];
}
@end

#pragma mark - Danh bạ đầu chủ

@implementation MVKhoOwnersController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"👤 Đầu chủ";
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.tableView.backgroundColor = MVColorSidebar;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(_add)];
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)[MVKho owners].count; }

- (NSUInteger)_countFor:(NSDictionary *)o {
    NSUInteger n = 0;
    for (MVItem *i in self.khoItems) {
        for (NSString *p in [MVKho phonesInText:i.text]) if ([o[@"phones"] containsObject:p]) { n++; break; }
    }
    return n;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"o"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"o"];
    NSDictionary *o = [MVKho owners][ip.row];
    c.backgroundColor = MVColorItemCard;
    c.textLabel.text = [NSString stringWithFormat:@"%@  %@", o[@"name"], [o[@"role"] intValue] == 1 ? @"· Chủ nhà" : @"· Môi giới"];
    c.textLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    NSMutableArray *ps = [NSMutableArray array];
    for (NSString *p in o[@"phones"]) [ps addObject:[MVKho formatPhone:p]];
    c.detailTextLabel.text = [NSString stringWithFormat:@"📞 %@ · %lu căn", [ps componentsJoinedByString:@", "], (unsigned long)[self _countFor:o]];
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSDictionary *o = [MVKho owners][ip.row];
    NSString *phone = [o[@"phones"] firstObject];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:o[@"name"] message:[MVKho formatPhone:phone] preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) ws = self;
    [a addAction:[UIAlertAction actionWithTitle:@"📦 Xem các căn của người này" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        if (ws.onShowItemsOfPhone) ws.onShowItemsOfPhone(phone);
        [ws.navigationController popViewControllerAnimated:YES];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"📞 Gọi" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [MVKho call:phone]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"💬 Zalo" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [MVKho zalo:phone]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"✏️ Sửa tên / SĐT" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [ws _edit:(NSInteger)ip.row]; }]];
    [a addAction:[UIAlertAction actionWithTitle:([o[@"role"] intValue] == 1 ? @"Đổi thành: Môi giới" : @"Đổi thành: Chủ nhà") style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSMutableArray *all = [[MVKho owners] mutableCopy];
        NSMutableDictionary *m = [all[ip.row] mutableCopy];
        m[@"role"] = @([m[@"role"] intValue] == 1 ? 0 : 1);
        all[ip.row] = m;
        [MVKho saveOwners:all];
        [ws.tableView reloadData];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá khỏi danh bạ" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        NSMutableArray *all = [[MVKho owners] mutableCopy];
        [all removeObjectAtIndex:ip.row];
        [MVKho saveOwners:all];
        [ws.tableView reloadData];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_saveOwnerAt:(NSInteger)row name:(NSString *)nameIn phones:(NSString *)phonesIn role:(id)role {
    NSArray *phones = [MVKho phonesInText:phonesIn ?: @""];
    NSString *name = [nameIn ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (!phones.count && !name.length) return;
    NSMutableArray *all = [[MVKho owners] mutableCopy];
    NSDictionary *n = @{ @"name": name.length ? name : @"Chưa đặt tên", @"phones": phones, @"role": role ?: @0 };
    if (row >= 0 && row < (NSInteger)all.count) all[row] = n; else [all insertObject:n atIndex:0];
    [MVKho saveOwners:all];
    [self.tableView reloadData];
}

- (void)_edit:(NSInteger)row {
    NSDictionary *o = row >= 0 ? [MVKho owners][row] : nil;
    __weak typeof(self) ws = self;
    if ([MVStore shared].isClient) {                   // trong app: ô nhập thường, bàn phím iOS
        UIAlertController *a = [UIAlertController alertControllerWithTitle:(o ? @"Sửa đầu chủ" : @"Thêm đầu chủ")
                                message:@"Nhiều số: cách nhau bằng dấu phẩy" preferredStyle:UIAlertControllerStyleAlert];
        [a addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"Tên (VD: Tuấn Anh)"; tf.text = o[@"name"]; tf.autocapitalizationType = UITextAutocapitalizationTypeWords; }];
        [a addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"SĐT"; tf.text = [o[@"phones"] componentsJoinedByString:@", "]; tf.keyboardType = UIKeyboardTypeNumbersAndPunctuation; }];
        [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        __weak UIAlertController *wa = a;
        [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            [ws _saveOwnerAt:row name:wa.textFields[0].text phones:wa.textFields[1].text role:o[@"role"]];
        }]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    [MVTextPrompt showWithTitle:(o ? @"Sửa đầu chủ" : @"Thêm đầu chủ") message:@"Nhiều số: cách nhau bằng dấu phẩy"
                         fields:@[@"Tên (VD: Tuấn Anh)", @"SĐT"]
                         values:@[o[@"name"] ?: @"", [o[@"phones"] componentsJoinedByString:@", "] ?: @""]
                         secure:NO okButton:@"Lưu" hideWindow:self.view.window completion:^(NSInteger button, NSArray<NSString *> *texts) {
        if (button != 0 || texts.count < 2) return;
        dispatch_async(dispatch_get_main_queue(), ^{ [ws _saveOwnerAt:row name:texts[0] phones:texts[1] role:o[@"role"]]; });
    }];
}

- (void)_add {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Thêm đầu chủ" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) ws = self;
    [a addAction:[UIAlertAction actionWithTitle:@"📇 Chọn từ Danh bạ" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        MVKhoContactsPicker *p = [[MVKhoContactsPicker alloc] initWithStyle:UITableViewStylePlain];
        p.onPick = ^(NSString *name, NSArray<NSString *> *phones) {
            __strong typeof(ws) s = ws; if (!s) return;
            NSMutableArray *all = [[MVKho owners] mutableCopy];
            NSInteger idx = NSNotFound;
            for (NSUInteger k = 0; k < all.count && idx == NSNotFound; k++)
                for (NSString *ph in phones) if ([all[k][@"phones"] containsObject:ph]) { idx = (NSInteger)k; break; }
            if (idx != NSNotFound) {                       // đã có số này: cập nhật tên + gộp số
                NSMutableDictionary *m = [all[idx] mutableCopy];
                NSMutableOrderedSet *ps = [NSMutableOrderedSet orderedSetWithArray:m[@"phones"]];
                [ps addObjectsFromArray:phones];
                m[@"name"] = name; m[@"phones"] = ps.array;
                all[idx] = m;
            } else {
                [all insertObject:@{ @"name": name, @"phones": phones, @"role": @0 } atIndex:0];
            }
            [MVKho saveOwners:all];
            [s.tableView reloadData];
        };
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:p];
        nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        [ws presentViewController:nav animated:YES completion:nil];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"✍️ Tự nhập tên + SĐT" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [ws _edit:-1]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
@end
