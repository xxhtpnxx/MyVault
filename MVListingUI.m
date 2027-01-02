#import "MVListingUI.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import "MVStore.h"
#import "MVFilterSheet.h"
#import "MVToast.h"
#import "MVClipList.h"
#import "MVPhotoEnhance.h"
#import "Style.h"

static UIColor *LSHex(unsigned v) { return [UIColor colorWithRed:((v >> 16) & 255) / 255.0 green:((v >> 8) & 255) / 255.0 blue:(v & 255) / 255.0 alpha:1]; }

static NSString *LSNum(double v) {
    NSString *s = fabs(v - round(v)) < 0.05 ? [NSString stringWithFormat:@"%.0f", v] : [NSString stringWithFormat:@"%.1f", v];
    return [s stringByReplacingOccurrencesOfString:@"." withString:@","];
}

NSAttributedString *MVListingSpecs(MVItem *t, UIFont *font) {
    NSMutableAttributedString *a = [NSMutableAttributedString new];
    if (!t.text.length || t.type == MVItemTypeImage) return a;
    double p = NAN, ar = NAN; NSInteger fl = 0;
    MVParseListing(t, &p, &ar, &fl);
    NSInteger beds = MVBeds(t);
    NSMutableArray *parts = [NSMutableArray array];
    if (!isnan(p) && p > 0) [parts addObject:@[ p >= 1000 ? [LSNum(p / 1000) stringByAppendingString:@" tỷ"] : [LSNum(p) stringByAppendingString:@"tr"], LSHex(0x5DCAA5) ]];
    if (!isnan(ar) && ar > 0) [parts addObject:@[ [LSNum(ar) stringByAppendingString:@"m²"], LSHex(0xAFA9EC) ]];
    if (fl > 0) [parts addObject:@[ [NSString stringWithFormat:@"%ldT", (long)fl], LSHex(0xEF9F27) ]];
    else {
        NSString *f = [MVFold(t.text) lowercaseString];
        if ([f containsString:@"cap 4"] || [f containsString:@"cap4"]) [parts addObject:@[ @"C4", LSHex(0xEF9F27) ]];
    }
    if (beds > 0) [parts addObject:@[ [NSString stringWithFormat:@"%ldPN", (long)beds], LSHex(0xED93B1) ]];
    UIFont *bold = [UIFont systemFontOfSize:font.pointSize weight:UIFontWeightSemibold];
    for (NSArray *x in parts) {
        [a appendAttributedString:[[NSAttributedString alloc] initWithString:@"  ·  " attributes:@{ NSFontAttributeName: font, NSForegroundColorAttributeName: LSHex(0x55555c) }]];
        [a appendAttributedString:[[NSAttributedString alloc] initWithString:x[0] attributes:@{ NSFontAttributeName: bold, NSForegroundColorAttributeName: x[1] }]];
    }
    return a;
}

void MVListingStyleButton(UIButton *b, UIColor *color, BOOL sep) {
    b.backgroundColor = UIColor.clearColor;
    b.tintColor = color;
    [b setTitleColor:color forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
    b.titleLabel.adjustsFontSizeToFitWidth = YES; b.titleLabel.minimumScaleFactor = 0.6;
    b.titleLabel.lineBreakMode = NSLineBreakByClipping;
    b.contentEdgeInsets = UIEdgeInsetsMake(3, 1, 3, 1);
    if (sep && ![b viewWithTag:9090]) {
        UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 1, 12)];
        v.tag = 9090;
        v.backgroundColor = [UIColor colorWithWhite:1 alpha:0.14];
        v.userInteractionEnabled = NO;
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [b addSubview:v];
        [NSLayoutConstraint activateConstraints:@[
            [v.leadingAnchor constraintEqualToAnchor:b.leadingAnchor], [v.centerYAnchor constraintEqualToAnchor:b.centerYAnchor],
            [v.widthAnchor constraintEqualToConstant:1], [v.heightAnchor constraintEqualToConstant:12]]];
    }
}

NSString *MVListingModeKey(NSString *place) { return [@"MVListingStrip-" stringByAppendingString:place ?: @"x"]; }
BOOL MVListingStripMode(NSString *place) { return [NSUserDefaults.standardUserDefaults boolForKey:MVListingModeKey(place)]; }
void MVListingSetStripMode(NSString *place, BOOL on) { [NSUserDefaults.standardUserDefaults setBool:on forKey:MVListingModeKey(place)]; }

@implementation MVListingStrip {
    MVItem *_item;
    NSUInteger _gen, _tries;
}

- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) { self.showsHorizontalScrollIndicator = NO; self.alwaysBounceHorizontal = YES; _side = 80; }
    return self;
}

- (void)showItem:(MVItem *)photo {
    _gen++; _tries = 0;
    _item = photo;
    for (UIView *v in self.subviews.copy) [v removeFromSuperview];
    NSUInteger n = photo.imageCount;
    CGFloat s = _side, gap = 5;
    for (NSUInteger k = 0; k < n; k++) {
        UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(k * (s + gap), 0, s, s)];
        iv.tag = 100 + k;
        iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; iv.layer.cornerRadius = 8;
        iv.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
        iv.userInteractionEnabled = YES;
        [iv addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_tap:)]];
        UILabel *l = [UILabel new];
        l.text = [NSString stringWithFormat:@" %lu/%lu ", (unsigned long)k + 1, (unsigned long)n];
        l.font = [UIFont systemFontOfSize:10 weight:UIFontWeightSemibold];
        l.textColor = UIColor.whiteColor;
        l.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
        l.layer.cornerRadius = 4; l.clipsToBounds = YES;
        [l sizeToFit];
        l.frame = CGRectMake(s - l.bounds.size.width - 4, s - 18, l.bounds.size.width, 15);
        [iv addSubview:l];
        [self addSubview:iv];
    }
    self.contentSize = CGSizeMake(n ? n * (s + gap) - gap : 0, s);
    if (n) { [[MVStore shared] requestFullImagesForItem:photo]; [self _load:_gen]; }
}

- (void)_load:(NSUInteger)gen {
    if (gen != _gen || !_item) return;
    MVItem *it = _item;
    NSUInteger n = it.imageCount;
    NSMutableArray *need = [NSMutableArray array];
    for (NSUInteger k = 0; k < n; k++) { UIImageView *iv = (UIImageView *)[self viewWithTag:100 + k]; if (!iv.image) [need addObject:@(k)]; }
    if (!need.count) return;
    CGFloat side = _side * UIScreen.mainScreen.scale;
    __weak typeof(self) ws = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableDictionary *got = [NSMutableDictionary dictionary];
        for (NSNumber *kk in need) {
            NSUInteger k = kk.unsignedIntegerValue;
            UIImage *im = [[MVStore shared] fullImageForItem:it index:k] ?: [it imageAtIndex:k];
            if (!im) continue;
            CGFloat sc = MAX(side / MAX(im.size.width, 1), side / MAX(im.size.height, 1));
            CGSize sz = CGSizeMake(im.size.width * sc, im.size.height * sc);
            UIGraphicsImageRendererFormat *fm = [UIGraphicsImageRendererFormat defaultFormat]; fm.scale = 1;
            UIImage *small = [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:fm] imageWithActions:^(__unused id c) { [im drawInRect:CGRectMake(0, 0, sz.width, sz.height)]; }];
            got[kk] = small;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(ws) s = ws; if (!s || gen != s->_gen) return;
            [got enumerateKeysAndObjectsUsingBlock:^(NSNumber *k, UIImage *im, BOOL *st) { ((UIImageView *)[s viewWithTag:100 + k.unsignedIntegerValue]).image = im; }];
            if (got.count < need.count && ++s->_tries < 20)   // ảnh to từ SpringBoard tới sau: thử lại
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [ws _load:gen]; });
        });
    });
}

- (void)_tap:(UITapGestureRecognizer *)g { if (self.onTap) self.onTap((NSUInteger)(g.view.tag - 100)); }
@end

#pragma mark - Kiểu hiển thị (Ảnh to / Thanh nút)

extern NSDictionary *MVKBAISettings(void);

// đọc thẳng cài đặt SpringBoard (chậm trong app: phải hỏi hệ thống) → nhớ 3 giây, kể cả khi không có
static id LSCFPref(NSString *k) {
    static NSMutableDictionary *cache; static CFAbsoluteTime t0;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    @synchronized (NSNull.null) {
        if (!cache || now - t0 > 3) { cache = [NSMutableDictionary dictionary]; t0 = now; }
        id v = cache[k];
        if (v) return v == NSNull.null ? nil : v;
        CFPropertyListRef r = CFPreferencesCopyAppValue((__bridge CFStringRef)k, CFSTR("com.htpn.copyhtpn"));
        v = r ? CFBridgingRelease(r) : nil;
        cache[k] = v ?: NSNull.null;
        return v;
    }
}
// Cài đặt chung mọi app: bản mới hơn giữa cài đặt (SpringBoard) và lần vừa đổi trong app này
static id LSLookPref(NSString *key) {
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    NSDictionary *st = MVKBAISettings();
    double snapT = [st[@"listLookT"] doubleValue], locT = [ud doubleForKey:@"MVListLookLocalT"];
    if ([ud objectForKey:[@"MVLocal_" stringByAppendingString:key]] && locT >= snapT) return [ud objectForKey:[@"MVLocal_" stringByAppendingString:key]];
    if (st[key]) return st[key];
    return LSCFPref(key);   // SpringBoard
}
NSInteger MVListingLook(void) { id v = LSLookPref(@"listLook"); return v ? MIN(MAX([v integerValue], 0), 2) : 1; }
BOOL MVListingBarText(void) { id v = LSLookPref(@"listBarText"); return v ? [v boolValue] : NO; }

void MVListingSetLook(NSInteger look, BOOL text) {
    double now = NSDate.date.timeIntervalSince1970;
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    [ud setObject:@(look) forKey:@"MVLocal_listLook"];
    [ud setObject:@(text) forKey:@"MVLocal_listBarText"];
    [ud setDouble:now forKey:@"MVListLookLocalT"];
    MVStore *s = [MVStore shared];
    if (s.isClient) [s sendCommand:@{ @"op": @"setListLook", @"look": @(look), @"text": @(text), @"t": @(now) }];
    else {
        CFStringRef d = CFSTR("com.htpn.copyhtpn");
        CFPreferencesSetAppValue(CFSTR("listLook"), (__bridge CFNumberRef)@(look), d);
        CFPreferencesSetAppValue(CFSTR("listBarText"), (__bridge CFBooleanRef)@(text), d);
        CFPreferencesSetAppValue(CFSTR("listLookT"), (__bridge CFNumberRef)@(now), d);
        CFPreferencesAppSynchronize(d);
    }
}

// ---- 🖼 Ảnh khi đăng (cài đặt chung, lưu ở SpringBoard) ----
static id LSImgPref(NSString *k, id def) {
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    id loc = [ud objectForKey:[@"MVImgLocal_" stringByAppendingString:k]];
    double locT = [ud doubleForKey:@"MVImgLocalT"];
    NSDictionary *st = MVKBAISettings();
    if (loc && NSDate.date.timeIntervalSince1970 - locT < 600) return loc;   // vừa đổi trong app: tin bản này
    if (st[k]) return st[k];
    id v = LSCFPref(k);
    return v ?: (loc ?: def);
}
static void LSImgSet(NSDictionary *vals) {
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    for (NSString *k in vals) [ud setObject:vals[k] forKey:[@"MVImgLocal_" stringByAppendingString:k]];
    [ud setDouble:NSDate.date.timeIntervalSince1970 forKey:@"MVImgLocalT"];
    MVStore *s = [MVStore shared];
    if (s.isClient) [s sendCommand:@{ @"op": @"setImgPrefs", @"vals": vals }];
    else {
        for (NSString *k in vals) CFPreferencesSetAppValue((__bridge CFStringRef)k, (__bridge CFPropertyListRef)vals[k], CFSTR("com.htpn.copyhtpn"));
        CFPreferencesAppSynchronize(CFSTR("com.htpn.copyhtpn"));
    }
}

static UIViewController *LSTopVC(void) {
    UIWindow *win = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) if (w.isKeyWindow) { win = w; break; }
        if (win) break;
    }
    UIViewController *vc = win.rootViewController;
    while (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) vc = vc.presentedViewController;
    return vc;
}

#define kMVCmtTplDef @"{tieude} · {gia}\nIb hoặc gọi {sdt} xem nhà ạ"
BOOL MVListingGridCaption(void) { return [LSImgPref(@"imgAllCaption", @YES) boolValue]; }
BOOL MVCommentShort(void) { return [LSImgPref(@"cmtShort", @NO) boolValue]; }
NSString *MVCommentShortText(MVItem *t) {
    NSString *tpl = LSImgPref(@"cmtShortTpl", kMVCmtTplDef);
    if (![tpl isKindOfClass:NSString.class] || !tpl.length) tpl = kMVCmtTplDef;
    double p = NAN, ar = NAN; NSInteger fl = 0;
    MVParseListing(t, &p, &ar, &fl);
    NSInteger beds = MVBeds(t);
    NSString *first = [[t.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsSeparatedByString:@"\n"].firstObject ?: @"";
    NSDictionary *st = MVKBAISettings();
    id ph = [st[@"allPrefs"] isKindOfClass:NSDictionary.class] ? st[@"allPrefs"][@"keyBarPhone"] : nil;
    if (![ph isKindOfClass:NSString.class]) ph = LSCFPref(@"keyBarPhone") ?: @"";
    NSDictionary *vals = @{
        @"tieude": MVListingCleanTitle(first),
        @"gia": !isnan(p) && p > 0 ? (p >= 1000 ? [LSNum(p / 1000) stringByAppendingString:@" tỷ"] : [LSNum(p) stringByAppendingString:@" triệu"]) : @"",
        @"tang": fl > 0 ? [NSString stringWithFormat:@"%ld tầng", (long)fl] : @"",
        @"dt": !isnan(ar) && ar > 0 ? [LSNum(ar) stringByAppendingString:@"m²"] : @"",
        @"pn": beds > 0 ? [NSString stringWithFormat:@"%ld PN", (long)beds] : @"",
        @"sdt": [ph isKindOfClass:NSString.class] ? ph : @"",
    };
    NSMutableArray *lines = [NSMutableArray array];
    for (NSString *ln in [tpl componentsSeparatedByString:@"\n"]) {
        NSString *o = ln;
        for (NSString *k in vals) o = [o stringByReplacingOccurrencesOfString:[NSString stringWithFormat:@"{%@}", k] withString:vals[k]];
        while ([o containsString:@"·  ·"]) o = [o stringByReplacingOccurrencesOfString:@"·  ·" withString:@"·"];
        while ([o containsString:@"· ·"]) o = [o stringByReplacingOccurrencesOfString:@"· ·" withString:@"·"];
        o = [o stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" ·"]];
        if (o.length) [lines addObject:o];
    }
    return [lines componentsJoinedByString:@"\n"];
}

// 🏷 Logo SĐT: bật tắt · chọn mẫu · gắn vào đâu · cỡ · độ rõ · sửa số / chữ
UIMenu *MVListingLogoMenu(void (^changed)(void)) {
    void (^set)(NSString *, id) = ^(NSString *k, id v) { LSImgSet(@{ k: v }); if (changed) changed(); };
    BOOL on = [LSImgPref(@"imgLogoOn", @NO) boolValue];
    NSArray *all = @[ @"V1", @"V2", @"V3", @"V5", @"T1", @"T2", @"T3", @"T4", @"T5" ];
    NSDictionary *nm = @{ @"V1": @"V1 · Thẻ xanh", @"V2": @"V2 · Cam nổi", @"V3": @"V3 · Trắng viền", @"V5": @"V5 · Ngôi nhà",
                          @"T1": @"T1 · Tem cam", @"T2": @"T2 · Con dấu xanh", @"T3": @"T3 · Tròn đêm", @"T4": @"T4 · Vòng đỏ", @"T5": @"T5 · Kính mờ" };
    NSMutableArray *sel = [NSMutableArray array];
    for (NSString *x in [LSImgPref(@"logoStyles", @"") componentsSeparatedByString:@","]) if ([all containsObject:x]) [sel addObject:x];
    if (!sel.count) sel = [all mutableCopy];
    NSMutableArray *st = [NSMutableArray array];
    for (NSString *x in all) {
        BOOL has = [sel containsObject:x];
        static NSMutableDictionary *cache; static NSString *cacheKey;   // ảnh mẫu logo (vẽ theo số / chữ đang lưu)
        NSString *ph = LSImgPref(@"logoPhone", @"0977 003 393"), *l1 = LSImgPref(@"logoText1", @"Cho thuê nhà"), *l2 = LSImgPref(@"logoText2", @"Hà Đông");
        NSString *ck = [NSString stringWithFormat:@"%@|%@|%@", ph, l1, l2];
        if (![ck isEqualToString:cacheKey]) { cache = [NSMutableDictionary dictionary]; cacheKey = ck; }
        UIImage *pv = cache[x];
        if (!pv) { pv = [MVLogoPreview(x, 132, ph, l1, l2) imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal]; if (pv) cache[x] = pv; }
        UIAction *a = [UIAction actionWithTitle:nm[x] image:pv identifier:nil handler:^(id y) {
            NSMutableArray *n = [sel mutableCopy];
            if (has) { if (n.count > 1) [n removeObject:x]; } else [n addObject:x];
            NSMutableArray *ord = [NSMutableArray array]; for (NSString *z in all) if ([n containsObject:z]) [ord addObject:z];
            set(@"logoStyles", [ord componentsJoinedByString:@","]);
        }];
        a.state = has ? UIMenuElementStateOn : UIMenuElementStateOff;
        if (@available(iOS 16.0, *)) a.attributes = UIMenuElementAttributesKeepsMenuPresented;
        [st addObject:a];
    }
    [st insertObject:[UIAction actionWithTitle:sel.count == all.count ? @"✅ Đang dùng tất cả 9 mẫu" : @"✅ Dùng tất cả 9 mẫu" image:nil identifier:nil handler:^(id y) {
        set(@"logoStyles", [all componentsJoinedByString:@","]); }] atIndex:0];
    NSInteger where = [LSImgPref(@"logoWhere", @0) integerValue], sz = [LSImgPref(@"logoSize", @18) integerValue], al = [LSImgPref(@"logoAlpha", @88) integerValue];
    NSArray *wn = @[ @"Ảnh bìa", @"Bìa + 1 ảnh ngẫu nhiên", @"Tất cả ảnh" ];
    NSMutableArray *ws = [NSMutableArray array];
    for (NSInteger i = 0; i < 3; i++) { UIAction *a = [UIAction actionWithTitle:wn[i] image:nil identifier:nil handler:^(id y) { set(@"logoWhere", @(i)); }];
        a.state = where == i ? UIMenuElementStateOn : UIMenuElementStateOff; [ws addObject:a]; }
    NSMutableArray *zs = [NSMutableArray array];
    for (NSNumber *v in @[ @14, @18, @22, @26 ]) { UIAction *a = [UIAction actionWithTitle:[NSString stringWithFormat:@"%@%% chiều ngang", v] image:nil identifier:nil handler:^(id y) { set(@"logoSize", v); }];
        a.state = sz == v.integerValue ? UIMenuElementStateOn : UIMenuElementStateOff; [zs addObject:a]; }
    NSMutableArray *as = [NSMutableArray array];
    for (NSNumber *v in @[ @70, @85, @100 ]) { UIAction *a = [UIAction actionWithTitle:[NSString stringWithFormat:@"Rõ %@%%", v] image:nil identifier:nil handler:^(id y) { set(@"logoAlpha", v); }];
        a.state = labs(al - v.integerValue) <= 3 ? UIMenuElementStateOn : UIMenuElementStateOff; [as addObject:a]; }
    UIAction *tg = [UIAction actionWithTitle:@"🏷 Gắn logo SĐT khi đăng" image:nil identifier:nil handler:^(id y) { set(@"imgLogoOn", @(!on)); }];
    tg.state = on ? UIMenuElementStateOn : UIMenuElementStateOff;
    UIAction *ed = [UIAction actionWithTitle:@"✏️ Số điện thoại / chữ trên logo…" image:nil identifier:nil handler:^(id y) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Logo SĐT" message:@"Số có dấu cách sẽ tách 2 dòng (vd 0977 003 393 → 0977 / 003 393)." preferredStyle:UIAlertControllerStyleAlert];
        [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = @"Số điện thoại"; f.keyboardType = UIKeyboardTypeNumbersAndPunctuation; f.text = LSImgPref(@"logoPhone", @"0977 003 393"); }];
        [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = @"Chữ 1 (V1, T2)"; f.text = LSImgPref(@"logoText1", @"Cho thuê nhà"); }];
        [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = @"Chữ 2 – khu vực (V3, T3)"; f.text = LSImgPref(@"logoText2", @"Hà Đông"); }];
        [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        __weak UIAlertController *wa = a;
        [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(id z) {
            LSImgSet(@{ @"logoPhone": wa.textFields[0].text ?: @"", @"logoText1": wa.textFields[1].text ?: @"", @"logoText2": wa.textFields[2].text ?: @"" }); if (changed) changed(); }]];
        [LSTopVC() presentViewController:a animated:YES completion:nil];
    }];
    return [UIMenu menuWithTitle:on ? [NSString stringWithFormat:@"🏷 Logo SĐT · %lu mẫu xoay", (unsigned long)sel.count] : @"🏷 Logo SĐT (đang tắt)" children:@[
        tg,
        [UIMenu menuWithTitle:[NSString stringWithFormat:@"Mẫu đang dùng (%lu)", (unsigned long)sel.count] children:st],
        [UIMenu menuWithTitle:[@"Gắn vào: " stringByAppendingString:wn[MIN(MAX(where, 0), 2)]] children:ws],
        [UIMenu menuWithTitle:[NSString stringWithFormat:@"Cỡ: %ld%%", (long)sz] children:zs],
        [UIMenu menuWithTitle:[NSString stringWithFormat:@"Độ rõ: %ld%%", (long)al] children:as],
        ed ]];
}

void MVListingSendXoalogo(MVItem *item) {
    if (!item.uid || !item.imageCount) { [MVToast showMessage:@"Tin này không có ảnh"]; return; }
    [[UIImpactFeedbackGenerator new] impactOccurred];
    MVStore *st = [MVStore shared];
    NSDictionary *c = @{ @"op": @"xoalogo", @"uid": item.uid, @"from": NSBundle.mainBundle.bundleIdentifier ?: @"" };
    if (st.isClient) { [st sendCommand:c]; [MVToast showMessage:@"✨ Đang mở XoalogoHTPN…"]; }
    else if ([st respondsToSelector:NSSelectorFromString(@"_applyCommandBody:")]) ((void (*)(id, SEL, id))objc_msgSend)(st, NSSelectorFromString(@"_applyCommandBody:"), c);
}
void MVListingRestoreOrig(MVItem *item) {
    if (!item.uid) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    MVStore *st = [MVStore shared];
    NSDictionary *c = @{ @"op": @"unenhance", @"uid": item.uid };
    if (st.isClient) [st sendCommand:c];
    else if ([st respondsToSelector:NSSelectorFromString(@"_applyCommandBody:")]) ((void (*)(id, SEL, id))objc_msgSend)(st, NSSelectorFromString(@"_applyCommandBody:"), c);
}

// nhấn giữ nút Logo: chọn mẫu (tất cả / chỉ mẫu đã chọn)
UIMenu *MVListingLogoStylesMenu(void (^changed)(void)) {
    UIMenu *m = MVListingLogoMenu(changed);
    for (UIMenuElement *e in m.children) if ([e isKindOfClass:UIMenu.class] && [e.title hasPrefix:@"Mẫu"])
        return [UIMenu menuWithTitle:[@"🏷 Logo · " stringByAppendingString:e.title] children:((UIMenu *)e).children];
    return m;
}

static UIMenu *LSLevelMenu(BOOL color, void (^changed)(void));
static NSString *LSLevelName(BOOL color);
static UIMenu *LSHazeMenu(void (^changed)(void));
UIMenu *MVListingImgMenu(void (^changed)(void)) {
    BOOL rot = [LSImgPref(@"imgRotCover", @NO) boolValue], shu = [LSImgPref(@"imgShuffle", @NO) boolValue];
    BOOL col = [LSImgPref(@"imgCollage", @NO) boolValue], ph = [LSImgPref(@"imgCollagePhone", @YES) boolValue];
    NSInteger lay = [LSImgPref(@"imgCollageN", @1) integerValue];
    void (^set)(NSString *, id) = ^(NSString *k, id v) { LSImgSet(@{ k: v }); if (changed) changed(); };
    UIAction *a = [UIAction actionWithTitle:@"🔀 Đổi ảnh bìa mỗi lần đăng" image:nil identifier:nil handler:^(id x) { set(@"imgRotCover", @(!rot)); }];
    UIAction *b = [UIAction actionWithTitle:@"↕️ Đảo thứ tự ảnh còn lại" image:nil identifier:nil handler:^(id x) { set(@"imgShuffle", @(!shu)); }];
    UIAction *c = [UIAction actionWithTitle:@"🧩 Ghép ảnh bìa" image:nil identifier:nil handler:^(id x) { set(@"imgCollage", @(!col)); }];
    a.state = rot ? UIMenuElementStateOn : UIMenuElementStateOff;
    b.state = shu ? UIMenuElementStateOn : UIMenuElementStateOff;
    c.state = col ? UIMenuElementStateOn : UIMenuElementStateOff;
    BOOL all = [LSImgPref(@"imgAllOn", @NO) boolValue];
    UIAction *d = [UIAction actionWithTitle:@"🖼 Ghép tất cả ảnh thành 1 (All)" image:nil identifier:nil handler:^(id x) { set(@"imgAllOn", @(!all)); }];
    d.state = all ? UIMenuElementStateOn : UIMenuElementStateOff;
    NSMutableArray *kids = [NSMutableArray arrayWithObjects:a, b, c, d, nil];
    if (rot + shu + col + all > 1)
        { UIAction *info = [UIAction actionWithTitle:@"🔄 Đang bật nhiều cách: mỗi tin xoay vòng ngẫu nhiên" image:nil identifier:nil handler:^(id x) {}];
          info.attributes = UIMenuElementAttributesDisabled; [kids addObject:info]; }
    if (col) {
        NSArray *ln = @[ @"Ghép 2 ảnh", @"Ghép 3 ảnh", @"Ghép 4 ảnh", @"Xen kẽ (ghép / ảnh đơn)" ];
        NSMutableArray *ls = [NSMutableArray array];
        for (NSInteger i = 0; i < 4; i++) {
            UIAction *x = [UIAction actionWithTitle:ln[i] image:nil identifier:nil handler:^(id y) { set(@"imgCollageN", @(i)); }];
            x.state = lay == i ? UIMenuElementStateOn : UIMenuElementStateOff;
            [ls addObject:x];
        }
        [kids addObject:[UIMenu menuWithTitle:[@"Kiểu ghép: " stringByAppendingString:ln[MIN(MAX(lay, 0), 3)]] children:ls]];
        UIAction *p = [UIAction actionWithTitle:@"☎ Ghi SĐT trên ảnh ghép" image:nil identifier:nil handler:^(id x) { set(@"imgCollagePhone", @(!ph)); }];
        p.state = ph ? UIMenuElementStateOn : UIMenuElementStateOff;
        [kids addObject:p];
        [kids addObject:[UIAction actionWithTitle:@"✏️ Chữ trên ảnh ghép…" image:nil identifier:nil handler:^(id x) {
            UIAlertController *al = [UIAlertController alertControllerWithTitle:@"Chữ trên ảnh ghép"
                message:@"Dùng được: {tieude} {gia} {tang} {dt} {pn} {sdt}. Để trống 1 dòng = bỏ dòng đó." preferredStyle:UIAlertControllerStyleAlert];
            [al addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = @"Dòng 1, vd: {tieude}"; f.text = LSImgPref(@"imgCollageL1", @"{tieude}"); }];
            [al addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = @"Dòng 2, vd: {gia} · {tang} · {sdt}"; f.text = LSImgPref(@"imgCollageL2", @"{gia} · {tang} · {dt} · {sdt}"); }];
            [al addAction:[UIAlertAction actionWithTitle:@"Mặc định" style:UIAlertActionStyleDestructive handler:^(id y) {
                LSImgSet(@{ @"imgCollageL1": @"{tieude}", @"imgCollageL2": @"{gia} · {tang} · {dt} · {sdt}" }); if (changed) changed(); }]];
            [al addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
            __weak UIAlertController *wa = al;
            [al addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(id y) {
                LSImgSet(@{ @"imgCollageL1": wa.textFields[0].text ?: @"", @"imgCollageL2": wa.textFields[1].text ?: @"" }); if (changed) changed(); }]];
            [LSTopVC() presentViewController:al animated:YES completion:nil];
        }]];
    }
    [kids addObject:MVListingLogoMenu(changed)];
    {   // ☀️ sáng · 🎨 màu · 📐 bìa 4:5 · 🪶 nhẹ ảnh (cũng có ở hàng nút thứ 2)
        BOOL lon = [LSImgPref(@"imgLightOn", @NO) boolValue], con = [LSImgPref(@"imgColorOn", @NO) boolValue];
        BOOL k45 = [LSImgPref(@"imgCrop45", @NO) boolValue], lite = [LSImgPref(@"imgLite", @NO) boolValue];
        UIAction *t1 = [UIAction actionWithTitle:@"☀️ Làm sáng khi đăng" image:nil identifier:nil handler:^(id x) { set(@"imgLightOn", @(!lon)); }];
        t1.state = lon ? UIMenuElementStateOn : UIMenuElementStateOff;
        UIAction *t2 = [UIAction actionWithTitle:@"🎨 Chỉnh màu khi đăng" image:nil identifier:nil handler:^(id x) { set(@"imgColorOn", @(!con)); }];
        t2.state = con ? UIMenuElementStateOn : UIMenuElementStateOff;
        UIAction *t3 = [UIAction actionWithTitle:@"📐 Cắt ảnh bìa khung dọc 4:5" image:nil identifier:nil handler:^(id x) { set(@"imgCrop45", @(!k45)); }];
        t3.state = k45 ? UIMenuElementStateOn : UIMenuElementStateOff;
        UIAction *t4 = [UIAction actionWithTitle:@"🪶 Nhẹ ảnh: thu về 2048px" image:nil identifier:nil handler:^(id x) { set(@"imgLite", @(!lite)); }];
        t4.state = lite ? UIMenuElementStateOn : UIMenuElementStateOff;
        [kids addObject:[UIMenu menuWithTitle:@"☀️ Sáng · 🎨 Màu · 📐 4:5 · 🪶 Nhẹ" children:@[ t1,
            [UIMenu menuWithTitle:[@"Mức sáng: " stringByAppendingString:LSLevelName(NO)] children:LSLevelMenu(NO, changed).children], t2,
            [UIMenu menuWithTitle:[@"Mức màu: " stringByAppendingString:LSLevelName(YES)] children:LSLevelMenu(YES, changed).children],
            LSHazeMenu(changed), t3, t4 ]]];
    }
    BOOL capAll = [LSImgPref(@"imgAllCaption", @YES) boolValue];
    UIAction *ca = [UIAction actionWithTitle:@"🧩 Ghi chữ trên ảnh ghép tất cả (bình luận)" image:nil identifier:nil handler:^(id x) { set(@"imgAllCaption", @(!capAll)); }];
    ca.state = capAll ? UIMenuElementStateOn : UIMenuElementStateOff;
    BOOL csh = MVCommentShort();
    UIAction *cs = [UIAction actionWithTitle:@"💬 Bình luận: chữ ngắn gọn (tắt = chữ đầy đủ)" image:nil identifier:nil handler:^(id x) { set(@"cmtShort", @(!csh)); }];
    cs.state = csh ? UIMenuElementStateOn : UIMenuElementStateOff;
    UIAction *ct = [UIAction actionWithTitle:@"✏️ Mẫu chữ bình luận ngắn…" image:nil identifier:nil handler:^(id x) {
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"Mẫu chữ bình luận ngắn"
            message:@"Dùng được: {tieude} {gia} {tang} {dt} {pn} {sdt}. Xuống dòng: gõ \\n" preferredStyle:UIAlertControllerStyleAlert];
        [al addTextFieldWithConfigurationHandler:^(UITextField *f) {
            NSString *cur = LSImgPref(@"cmtShortTpl", kMVCmtTplDef);
            f.text = [[cur isKindOfClass:NSString.class] ? cur : kMVCmtTplDef stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"];
        }];
        [al addAction:[UIAlertAction actionWithTitle:@"Mặc định" style:UIAlertActionStyleDestructive handler:^(id y) { LSImgSet(@{ @"cmtShortTpl": kMVCmtTplDef }); if (changed) changed(); }]];
        [al addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        __weak UIAlertController *wa = al;
        [al addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(id y) {
            NSString *v = [wa.textFields[0].text ?: @"" stringByReplacingOccurrencesOfString:@"\\n" withString:@"\n"];
            LSImgSet(@{ @"cmtShortTpl": v.length ? v : kMVCmtTplDef }); if (changed) changed(); }]];
        [LSTopVC() presentViewController:al animated:YES completion:nil];
    }];
    [kids addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[ ca, cs, ct ]]];
    return [UIMenu menuWithTitle:@"🖼 Ảnh khi đăng" children:kids];
}

UIMenu *MVListingLookMenu(void (^changed)(void)) {
    NSInteger cur = MVListingLook(); BOOL txt = MVListingBarText();
    void (^pick)(NSInteger, BOOL) = ^(NSInteger l, BOOL t) { MVListingSetLook(l, t); if (changed) changed(); };
    UIAction *a1 = [UIAction actionWithTitle:@"🖼 Ảnh to + thanh nút" image:nil identifier:nil handler:^(id x) { pick(1, txt); }];
    UIAction *a2 = [UIAction actionWithTitle:@"▤ Thanh nút (ảnh vừa)" image:nil identifier:nil handler:^(id x) { pick(2, txt); }];
    UIAction *a0 = [UIAction actionWithTitle:@"☰ Kiểu cũ (nhiều màu)" image:nil identifier:nil handler:^(id x) { pick(0, txt); }];
    a1.state = cur == 1 ? UIMenuElementStateOn : UIMenuElementStateOff;
    a2.state = cur == 2 ? UIMenuElementStateOn : UIMenuElementStateOff;
    a0.state = cur == 0 ? UIMenuElementStateOn : UIMenuElementStateOff;
    UIAction *t = [UIAction actionWithTitle:@"Chữ trên nút (Giá, Xem, Sửa…)" image:nil identifier:nil handler:^(id x) { pick(cur, !txt); }];
    t.state = txt ? UIMenuElementStateOn : UIMenuElementStateOff;
    UIMenu *looks = [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[ a1, a2, a0 ]];
    UIMenu *opts = [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[ t ]];
    return [UIMenu menuWithTitle:@"Kiểu hiển thị tin" children:@[ looks, opts, MVListingImgMenu(changed) ]];
}

NSString *MVListingCleanTitle(NSString *line) {
    NSString *s = line ?: @"";
    NSCharacterSet *keep = [NSCharacterSet characterSetWithCharactersInString:@"0123456789"];
    BOOL (^junk)(NSString *) = ^BOOL(NSString *ch) {
        if (!ch.length) return NO;
        unichar c = [ch characterAtIndex:0];
        if ([keep characterIsMember:c]) return NO;
        if ([NSCharacterSet.letterCharacterSet characterIsMember:c]) return NO;
        return YES;   // emoji, ký hiệu, khoảng trắng, dấu
    };
    // đầu dòng
    while (s.length) {
        NSRange r = [s rangeOfComposedCharacterSequenceAtIndex:0];
        NSString *ch = [s substringWithRange:r];
        if ([ch isEqualToString:@"["] || [ch isEqualToString:@"("] || [ch isEqualToString:@"#"]) break;
        if (!junk(ch)) break;
        s = [s substringFromIndex:NSMaxRange(r)];
    }
    // cuối dòng (giữ ] ) ² … và số)
    while (s.length) {
        NSRange r = [s rangeOfComposedCharacterSequenceAtIndex:s.length - 1];
        NSString *ch = [s substringWithRange:r];
        if ([@[ @"]", @")", @"²", @"…", @"." ] containsObject:ch]) break;
        if (!junk(ch)) break;
        s = [s substringToIndex:r.location];
    }
    return s.length ? s : line;
}

NSAttributedString *MVListingStatus(NSDate *posted, NSUInteger posts, NSString *extra) {
    UIFont *f = [UIFont systemFontOfSize:11.5];
    UIColor *grey = LSHex(0x8e8e93);
    NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:@"● "
        attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:8], NSForegroundColorAttributeName: posts ? LSHex(0x5DCAA5) : LSHex(0x5a5a60),
                      NSBaselineOffsetAttributeName: @1.5 }];
    NSString *t = extra.length ? extra : @"";
    if (!t.length) t = posts ? [NSString stringWithFormat:@"đăng %lu lần", (unsigned long)posts] : @"chưa đăng";
    [a appendAttributedString:[[NSAttributedString alloc] initWithString:t attributes:@{ NSFontAttributeName: f, NSForegroundColorAttributeName: grey }]];
    return a;
}

NSAttributedString *MVListingSpecsMuted(MVItem *t, UIFont *font) {
    NSMutableAttributedString *a = [NSMutableAttributedString new];
    if (!t.text.length || t.type == MVItemTypeImage) return a;
    double p = NAN, ar = NAN; NSInteger fl = 0;
    MVParseListing(t, &p, &ar, &fl);
    NSInteger beds = MVBeds(t);
    NSMutableArray *parts = [NSMutableArray array];
    if (!isnan(p) && p > 0) [parts addObject:@[ p >= 1000 ? [LSNum(p / 1000) stringByAppendingString:@" tỷ"] : [LSNum(p) stringByAppendingString:@"tr"], LSHex(0x7CF2B0) ]];
    if (!isnan(ar) && ar > 0) [parts addObject:@[ [LSNum(ar) stringByAppendingString:@"m²"], LSHex(0xd7d7db) ]];
    if (fl > 0) [parts addObject:@[ [NSString stringWithFormat:@"%ldT", (long)fl], LSHex(0xd7d7db) ]];
    if (beds > 0) [parts addObject:@[ [NSString stringWithFormat:@"%ldPN", (long)beds], LSHex(0xd7d7db) ]];
    UIFont *m = [UIFont systemFontOfSize:font.pointSize weight:UIFontWeightMedium];
    for (NSArray *x in parts) {
        if (a.length) [a appendAttributedString:[[NSAttributedString alloc] initWithString:@" · " attributes:@{ NSFontAttributeName: font, NSForegroundColorAttributeName: LSHex(0x6a6a70) }]];
        [a appendAttributedString:[[NSAttributedString alloc] initWithString:x[0] attributes:@{ NSFontAttributeName: m, NSForegroundColorAttributeName: x[1] }]];
    }
    return a;
}

@implementation MVListingChips { NSMutableArray<UILabel *> *_ls; }
- (void)showItem:(MVItem *)t {
    for (UILabel *l in _ls) [l removeFromSuperview];
    _ls = [NSMutableArray array];
    if (t.text.length && t.type != MVItemTypeImage) {
        double p = NAN, ar = NAN; NSInteger fl = 0;
        MVParseListing(t, &p, &ar, &fl);
        NSInteger beds = MVBeds(t);
        NSMutableArray *parts = [NSMutableArray array];
        if (!isnan(p) && p > 0) [parts addObject:@[ p >= 1000 ? [LSNum(p / 1000) stringByAppendingString:@" tỷ"] : [LSNum(p) stringByAppendingString:@"tr"], @YES ]];
        if (!isnan(ar) && ar > 0) [parts addObject:@[ [LSNum(ar) stringByAppendingString:@"m²"], @NO ]];
        if (fl > 0) [parts addObject:@[ [NSString stringWithFormat:@"%ldT", (long)fl], @NO ]];
        if (beds > 0) [parts addObject:@[ [NSString stringWithFormat:@"%ldPN", (long)beds], @NO ]];
        for (NSArray *x in parts) {
            UILabel *l = [UILabel new];
            BOOL price = [x[1] boolValue];
            l.text = x[0];
            l.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
            l.textColor = price ? LSHex(0x7CF2B0) : LSHex(0xcfcfd4);
            l.backgroundColor = price ? [LSHex(0x7CF2B0) colorWithAlphaComponent:0.12] : LSHex(0x2a2a2f);
            l.textAlignment = NSTextAlignmentCenter;
            l.layer.cornerRadius = 5; l.clipsToBounds = YES;
            [self addSubview:l];
            [_ls addObject:l];
        }
    }
    [self invalidateIntrinsicContentSize];
    [self setNeedsLayout];
}
- (CGSize)intrinsicContentSize { return CGSizeMake(UIViewNoIntrinsicMetric, _ls.count ? 20 : 0); }
- (CGSize)sizeThatFits:(CGSize)s { return CGSizeMake(s.width, _ls.count ? 20 : 0); }
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat x = 0, W = self.bounds.size.width;
    for (UILabel *l in _ls) {
        CGFloat w = ceil([l sizeThatFits:CGSizeMake(200, 20)].width) + 12;
        l.hidden = x + w > W + 0.5;
        l.frame = CGRectMake(x, 0, w, 20);
        x += w + 5;
    }
}
@end

@implementation MVListingBar { NSMutableArray<UIButton *> *_bs; UIButton *_paste; NSMutableArray<UIView *> *_seps; }
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        self.backgroundColor = UIColor.clearColor;   // nút tách rời: mỗi nút 1 ô bo góc
        self.clipsToBounds = NO;
        _bs = [NSMutableArray array]; _seps = [NSMutableArray array];
    }
    return self;
}
- (UIButton *)addSym:(NSString *)sym title:(NSString *)title tag:(NSInteger)tag danger:(BOOL)danger {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.tag = tag;
    UIColor *c = danger ? LSHex(0xc46a6a) : LSHex(0xa0a0a6);
    b.tintColor = c;
    [b setTitleColor:c forState:UIControlStateNormal];
    [b setImage:[UIImage systemImageNamed:sym withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:8.5 weight:UIImageSymbolWeightMedium]] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:9.5 weight:UIFontWeightMedium];
    b.titleLabel.adjustsFontSizeToFitWidth = YES; b.titleLabel.minimumScaleFactor = 0.7;
    b.accessibilityLabel = title;
    objc_setAssociatedObject(b, "mvTitle", title, OBJC_ASSOCIATION_COPY_NONATOMIC);
    b.backgroundColor = LSHex(0x232327);
    b.layer.cornerRadius = 5;
    [self _applyTitle:b];
    [self addSubview:b];
    [_bs addObject:b];
    UIView *sp = [UIView new];
    sp.backgroundColor = LSHex(0x34343a);
    sp.userInteractionEnabled = NO;
    [self addSubview:sp];
    [_seps addObject:sp];
    return b;
}
- (void)_applyTitle:(UIButton *)b {
    NSString *t = objc_getAssociatedObject(b, "mvTitle");
    BOOL always = b.tag == 66;                         // nút ảnh: luôn hiện số ảnh (💬 chỉ icon)
    if (b.tag == 69) { [b setTitle:nil forState:UIControlStateNormal]; b.titleEdgeInsets = UIEdgeInsetsZero; return; }
    NSString *show = (self.showText || always) && t.length ? t : nil;
    [b setTitle:show forState:UIControlStateNormal];
    b.titleEdgeInsets = show ? UIEdgeInsetsMake(0, 2, 0, -2) : UIEdgeInsetsZero;
    b.imageEdgeInsets = show ? UIEdgeInsetsMake(0, -1, 0, 1) : UIEdgeInsetsZero;   // icon + số: cân giữa ô
}
- (void)setShowText:(BOOL)v { _showText = v; for (UIButton *b in _bs) [self _applyTitle:b]; [self setNeedsLayout]; }
- (void)setTitle:(NSString *)title forTag:(NSInteger)tag {
    for (UIButton *b in _bs) if (b.tag == tag) { objc_setAssociatedObject(b, "mvTitle", title, OBJC_ASSOCIATION_COPY_NONATOMIC); [self _applyTitle:b]; }
}
- (UIButton *)addPaste {
    _paste = [UIButton buttonWithType:UIButtonTypeSystem];
    _paste.accessibilityLabel = @"Dán chữ";    // chỉ dán chữ (chạm vào tin = dán chữ + ảnh) · đen trắng như các nút khác
    [_paste setImage:[UIImage systemImageNamed:@"doc.on.clipboard" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:8.5 weight:UIImageSymbolWeightMedium]] forState:UIControlStateNormal];
    _paste.tintColor = LSHex(0xa0a0a6);
    _paste.layer.cornerRadius = 5;
    _paste.backgroundColor = LSHex(0x232327);
    [self addSubview:_paste];
    return _paste;
}
- (CGSize)intrinsicContentSize { return CGSizeMake(UIViewNoIntrinsicMetric, kMVBarH); }
// thanh thấp 20 nhưng vùng chạm vẫn cao 30: nhận chạm lố 5 điểm trên / dưới và chuyển cho nút đúng cột
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)e {
    CGFloat pad = MAX(0, (30 - self.bounds.size.height) / 2);
    return CGRectContainsPoint(CGRectInset(self.bounds, 0, -pad), p);
}
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
    if (self.hidden || !self.userInteractionEnabled || self.alpha < 0.01 || ![self pointInside:p withEvent:e]) return nil;
    CGFloat y = MIN(MAX(p.y, 1), self.bounds.size.height - 1);
    NSMutableArray *all = [_bs mutableCopy];
    if (_paste) [all addObject:_paste];
    for (UIButton *b in all) if (!b.hidden && p.x >= CGRectGetMinX(b.frame) && p.x <= CGRectGetMaxX(b.frame))
        return [b hitTest:[self convertPoint:CGPointMake(p.x, y) toView:b] withEvent:e] ?: b;
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    // 2 nhóm: trái = nút công cụ (ảnh 34, còn lại 24), phải = 💬 + Dán chữ (48 mỗi nút), cách nhau 4
    CGFloat H = self.bounds.size.height, W = self.bounds.size.width, g = 4;
    for (UIView *sp in _seps) sp.hidden = YES;
    NSMutableArray *left = [NSMutableArray array]; UIButton *cm = nil;
    for (UIButton *b in _bs) { if (b.hidden) continue; if (b.tag == 69) cm = b; else [left addObject:b]; }
    NSMutableArray *right = [NSMutableArray array];
    if (cm) [right addObject:cm];
    if (_paste && !_paste.hidden) [right addObject:_paste];
    CGFloat rw = 48, need = 0;
    for (UIButton *b in left) need += b.tag == 66 ? 34 : 24;
    need += g * MAX((NSInteger)left.count - 1, 0);
    CGFloat rightW = right.count * rw + g * MAX((NSInteger)right.count - 1, 0);
    CGFloat sc = 1;
    if (need + rightW + 8 > W && need > 0) { sc = MAX(0.6, (W - rightW - 8) / need); if (need * sc + rightW + 8 > W) { rw = MAX(30, (W - need * sc - 8 - g) / MAX(right.count, 1)); rightW = right.count * rw + g * MAX((NSInteger)right.count - 1, 0); } }
    CGFloat x = 0;
    for (UIButton *b in left) { CGFloat w = floor((b.tag == 66 ? 34 : 24) * sc); b.frame = CGRectMake(x, 0, w, H); x += w + g * sc; }
    x = W - rightW;
    for (UIButton *b in right) { b.frame = CGRectMake(x, 0, rw, H); x += rw + g; }
}
@end

#pragma mark - Ảnh nhỏ (cache)

static NSCache *LSThumbMem(void) {
    static NSCache *c; static dispatch_once_t once;
    dispatch_once(&once, ^{ c = [NSCache new]; c.countLimit = 600; });
    return c;
}
static NSString *LSThumbKey(MVItem *it) {
    return it.uid ? [NSString stringWithFormat:@"%@-%lu", it.uid, (unsigned long)it.imageCount] : nil;
}
static NSString *LSThumbDir(void) {
    static NSString *d; static dispatch_once_t once;
    dispatch_once(&once, ^{
        d = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"MVListThumbs"];
        [NSFileManager.defaultManager createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];
    });
    return d;
}
static NSString *LSThumbFile(NSString *key) { return [LSThumbDir() stringByAppendingPathComponent:[key stringByAppendingString:@".jpg"]]; }

static UIImage *gLSLastThumb;   // ảnh tin vừa hiện: dùng làm ảnh xem trước kiểu màu
UIImage *MVListingThumbCached(MVItem *it) {
    NSString *key = LSThumbKey(it);
    if (!key) return nil;
    UIImage *m = [LSThumbMem() objectForKey:key];
    if (m) { if (!gLSLastThumb) gLSLastThumb = m; return m; }
    NSData *d = [NSData dataWithContentsOfFile:LSThumbFile(key)];   // ~10 KB: đọc ngay được
    UIImage *im = d ? [UIImage imageWithData:d scale:UIScreen.mainScreen.scale] : nil;
    if (im) { [LSThumbMem() setObject:im forKey:key]; if (!gLSLastThumb) gLSLastThumb = im; }
    return im;
}
// ảnh xem trước 132px: ảnh tin thật (nếu có) chạy đúng bộ lọc · mode 1–3 Core Image, 4… 20 kiểu màu
static UIImage *LSSampleBase(void) {
    static UIImage *base; static __weak UIImage *from;
    UIImage *src = gLSLastThumb;
    if (base && (from == src)) return base;
    CGFloat S = 132;
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat]; f.scale = 1; f.opaque = YES;
    base = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(S, S) format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        if (src) { CGSize z = src.size; CGFloat k = S / MIN(z.width, z.height);
            [src drawInRect:CGRectMake((S - z.width * k) / 2, (S - z.height * k) / 2, z.width * k, z.height * k)]; return; }
        // chưa có ảnh tin: vẽ phòng mẫu
        [[UIColor colorWithRed:.79 green:.77 blue:.72 alpha:1] setFill]; UIRectFill(CGRectMake(0, 0, S, S));
        [[UIColor colorWithRed:.56 green:.72 blue:.85 alpha:1] setFill]; UIRectFill(CGRectMake(14, 30, 44, 42));
        [[UIColor colorWithRed:.6 green:.45 blue:.32 alpha:1] setFill]; UIRectFill(CGRectMake(0, 96, S, 36));
        [[UIColor colorWithRed:.36 green:.44 blue:.48 alpha:1] setFill]; UIRectFill(CGRectMake(10, 76, 62, 28));
        [[UIColor colorWithRed:.48 green:.35 blue:.27 alpha:1] setFill]; UIRectFill(CGRectMake(80, 82, 44, 22));
        [[UIColor colorWithRed:1 green:.96 blue:.82 alpha:1] setFill]; UIRectFill(CGRectMake(58, 6, 16, 10));
    }];
    from = src;
    return base;
}
static UIImage *LSColorPreview(NSInteger lv, NSInteger amt) {
    static NSCache *cache; if (!cache) cache = [NSCache new];
    UIImage *base = LSSampleBase();
    NSString *k = [NSString stringWithFormat:@"%p-%ld-%ld", base, (long)lv, (long)amt];
    UIImage *r = [cache objectForKey:k];
    if (r) return r;
    if (lv <= 3) r = [MVPhotoEnhance adjust:base light:0 color:lv];
    else {
        CGImageRef cg = base.CGImage; int w = (int)CGImageGetWidth(cg), h = (int)CGImageGetHeight(cg);
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGContextRef c = CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs, kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(cs);
        if (c) {
            CGContextDrawImage(c, CGRectMake(0, 0, w, h), cg);
            HTPNApplyStyle((uint8_t *)CGBitmapContextGetData(c), w, h, w * 4, (int)(lv - 3), amt / 100.f);
            CGImageRef o = CGBitmapContextCreateImage(c); CGContextRelease(c);
            if (o) { r = [UIImage imageWithCGImage:o]; CGImageRelease(o); }
        }
    }
    r = [(r ?: base) imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
    [cache setObject:r forKey:k];
    return r;
}

static UIImage *LSShrink(UIImage *im) {
    CGFloat side = 96;   // điểm (≈ 288 px trên máy @3x): đủ nét cho ảnh 92
    CGFloat sc = MAX(side / MAX(im.size.width, 1), side / MAX(im.size.height, 1));
    if (sc >= 1) return im;
    CGSize sz = CGSizeMake(ceil(im.size.width * sc), ceil(im.size.height * sc));
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat];
    f.opaque = YES;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:sz format:f];
    return [r imageWithActions:^(__unused UIGraphicsImageRendererContext *ctx) { [im drawInRect:CGRectMake(0, 0, sz.width, sz.height)]; }];
}

static void LSThumbTry(MVItem *it, NSString *key, NSUInteger tries, void (^done)(UIImage *)) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *im = [it imageAtIndex:0] ?: [[MVStore shared] fullImageForItem:it index:0];
        if (im) {
            UIImage *small = LSShrink(im);
            NSData *jpg = UIImageJPEGRepresentation(small, 0.8);
            if (jpg) [jpg writeToFile:LSThumbFile(key) atomically:YES];
            [LSThumbMem() setObject:small forKey:key];
            if (done) dispatch_async(dispatch_get_main_queue(), ^{ done(small); });
            return;
        }
        if (tries >= 15) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (tries == 0) [[MVStore shared] requestFullImagesForItem:it];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ LSThumbTry(it, key, tries + 1, done); });
        });
    });
}

void MVListingThumbLoad(MVItem *it, void (^done)(UIImage *)) {
    NSString *key = LSThumbKey(it);
    if (!key || !it.imageCount) return;
    UIImage *m = MVListingThumbCached(it);
    if (m) { if (done) done(m); return; }
    LSThumbTry(it, key, 0, done);
}

void MVListingThumbPrefetch(NSArray<MVItem *> *items) {
    NSUInteger n = 0;
    for (MVItem *it in items) {
        if (!it.imageCount || [LSThumbMem() objectForKey:LSThumbKey(it) ?: @""]) continue;
        MVListingThumbLoad(it, nil);
        if (++n >= 40) break;
    }
}

@implementation MVImgVaryBar { NSArray<UIButton *> *_bs; UIButton *_more; }
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        NSMutableArray *bs = [NSMutableArray array];
        NSArray *t = @[ @"🔀 Đổi bìa", @"↕️ Đảo ảnh", @"🧩 Ghép bìa" ];
        for (NSUInteger i = 0; i < 3; i++) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
            b.tag = (NSInteger)i;
            [b setTitle:t[i] forState:UIControlStateNormal];
            b.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
            b.layer.cornerRadius = 8; b.layer.borderWidth = 1;
            [b addTarget:self action:@selector(_tap:) forControlEvents:UIControlEventTouchUpInside];
            [self addSubview:b];
            [bs addObject:b];
        }
        _bs = bs;
        _more = [UIButton buttonWithType:UIButtonTypeSystem];
        [_more setImage:[UIImage systemImageNamed:@"slider.horizontal.3"] forState:UIControlStateNormal];
        _more.tintColor = LSHex(0xd7d7db);
        _more.backgroundColor = LSHex(0x2c2c31); _more.layer.cornerRadius = 8;
        _more.showsMenuAsPrimaryAction = YES;
        [self addSubview:_more];
        [self _refresh];
    }
    return self;
}
- (CGSize)intrinsicContentSize { return CGSizeMake(UIViewNoIntrinsicMetric, 30); }
- (void)_refresh {
    NSArray *keys = @[ @"imgRotCover", @"imgShuffle", @"imgCollage" ];
    for (UIButton *b in _bs) {
        BOOL on = [LSImgPref(keys[b.tag], @NO) boolValue];
        UIColor *c = on ? LSHex(0x7CF2B0) : LSHex(0x8e8e93);
        [b setTitleColor:c forState:UIControlStateNormal];
        b.backgroundColor = on ? [LSHex(0x7CF2B0) colorWithAlphaComponent:0.12] : UIColor.clearColor;
        b.layer.borderColor = (on ? [LSHex(0x7CF2B0) colorWithAlphaComponent:0.5] : LSHex(0x3a3a40)).CGColor;
    }
    __weak typeof(self) ws = self;
    _more.menu = MVListingImgMenu(^{ [ws _refresh]; });
}
- (void)_tap:(UIButton *)b {
    NSArray *keys = @[ @"imgRotCover", @"imgShuffle", @"imgCollage" ];
    BOOL on = [LSImgPref(keys[b.tag], @NO) boolValue];
    LSImgSet(@{ keys[b.tag]: @(!on) });
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [self _refresh];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat W = self.bounds.size.width, H = self.bounds.size.height, g = 6, mw = 34;
    CGFloat w = floor((W - mw - g * 3) / 3);
    for (UIButton *b in _bs) b.frame = CGRectMake(b.tag * (w + g), 0, w, H);
    _more.frame = CGRectMake(W - mw, 0, mw, H);
}
@end

UIViewController *MVListingTopVC(void) { return LSTopVC(); }

UIMenu *MVListingAllMenu(void (^changed)(void)) {
    BOOL csh = MVCommentShort(), capAll = [LSImgPref(@"imgAllCaption", @YES) boolValue];
    void (^set)(NSString *, id) = ^(NSString *k, id v) { LSImgSet(@{ k: v }); if (changed) changed(); };
    UIAction *a = [UIAction actionWithTitle:@"Chữ ngắn gọn + ảnh ghép" image:nil identifier:nil handler:^(id x) { set(@"cmtShort", @YES); }];
    UIAction *b = [UIAction actionWithTitle:@"Chữ đầy đủ + ảnh ghép" image:nil identifier:nil handler:^(id x) { set(@"cmtShort", @NO); }];
    a.state = csh ? UIMenuElementStateOn : UIMenuElementStateOff;
    b.state = csh ? UIMenuElementStateOff : UIMenuElementStateOn;
    UIAction *c = [UIAction actionWithTitle:@"🧩 Ghi chữ trên ảnh ghép" image:nil identifier:nil handler:^(id x) { set(@"imgAllCaption", @(!capAll)); }];
    c.state = capAll ? UIMenuElementStateOn : UIMenuElementStateOff;
    UIMenu *img = MVListingImgMenu(changed);
    UIMenuElement *tpl = nil;   // ✏️ mẫu chữ ngắn: lấy từ menu ảnh (đã có sẵn)
    for (UIMenuElement *e in img.children) if ([e isKindOfClass:UIMenu.class])
        for (UIMenuElement *x in ((UIMenu *)e).children) if ([x.title hasPrefix:@"✏️ Mẫu chữ bình luận"]) tpl = x;
    NSMutableArray *k = [NSMutableArray arrayWithObjects:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[ a, b ]], c, nil];
    if (tpl) [k addObject:tpl];
    return [UIMenu menuWithTitle:@"🖼 All · 💬 bình luận (dán chữ + 1 ảnh ghép tất cả)" children:k];
}


// ---- Menu dạng bảng: dùng khi nút nằm ở khung T.mục (lớp bàn phím) — menu nổi của iOS không mở được ở đó ----
static void LSRunAction(UIAction *a) {
    id h = nil;
    @try { h = [a valueForKey:@"handler"]; } @catch (__unused id e) {}
    if (!h) @try { h = [a valueForKey:@"_handler"]; } @catch (__unused id e) {}
    if (h) ((void (^)(UIAction *))h)(a);
}
@interface MVMenuTableVC : UITableViewController
@property (nonatomic, copy) UIMenu *(^make)(void);
@property (nonatomic, copy) NSArray<NSNumber *> *path;   // vị trí menu con
@property (nonatomic, strong) UIMenu *menu;
@end
@implementation MVMenuTableVC
- (UIMenu *)_resolve {
    UIMenu *m = self.make ? self.make() : nil;
    for (NSNumber *i in self.path) { if (i.unsignedIntegerValue >= m.children.count) return m; id c = m.children[i.unsignedIntegerValue]; if (![c isKindOfClass:UIMenu.class]) return m; m = c; }
    return m;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.menu = [self _resolve];
    self.title = self.menu.title.length ? self.menu.title : @"Tuỳ chọn";
    self.tableView.rowHeight = 64;
    if (!self.path.count) self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Xong" style:UIBarButtonItemStyleDone target:self action:@selector(_done)];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; self.menu = [self _resolve]; [self.tableView reloadData]; }
- (void)_done { [self.navigationController dismissViewControllerAnimated:YES completion:nil]; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return (NSInteger)self.menu.children.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"m"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"m"];
    UIMenuElement *e = self.menu.children[ip.row];
    c.textLabel.text = e.title; c.textLabel.numberOfLines = 2; c.textLabel.font = [UIFont systemFontOfSize:15];
    c.imageView.image = nil;
    if (e.image && e.image.size.width > 60) {   // ảnh mẫu (logo…): hiện to để nhìn rõ
        CGFloat s = 52;
        UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat];
        c.imageView.image = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(s, s) format:f] imageWithActions:^(__unused id ctx) { [e.image drawInRect:CGRectMake(0, 0, s, s)]; }];
    }
    c.textLabel.textColor = UIColor.labelColor; c.accessoryType = UITableViewCellAccessoryNone; c.selectionStyle = UITableViewCellSelectionStyleDefault;
    if ([e isKindOfClass:UIMenu.class]) c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    else if ([e isKindOfClass:UIAction.class]) {
        UIAction *a = (UIAction *)e;
        if (a.state == UIMenuElementStateOn) c.accessoryType = UITableViewCellAccessoryCheckmark;
        if (a.attributes & UIMenuElementAttributesDisabled) { c.textLabel.textColor = UIColor.secondaryLabelColor; c.selectionStyle = UITableViewCellSelectionStyleNone; }
    }
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    UIMenuElement *e = self.menu.children[ip.row];
    if ([e isKindOfClass:UIMenu.class]) {
        MVMenuTableVC *n = [MVMenuTableVC new]; n.make = self.make; n.path = [(self.path ?: @[]) arrayByAddingObject:@(ip.row)];
        [self.navigationController pushViewController:n animated:YES];
        return;
    }
    if (![e isKindOfClass:UIAction.class] || (((UIAction *)e).attributes & UIMenuElementAttributesDisabled)) return;
    LSRunAction((UIAction *)e);            // bảng giữ nguyên: đổi xong thấy ngay dấu ✓ mới
    [[UISelectionFeedbackGenerator new] selectionChanged];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        self.menu = [self _resolve]; [self.tableView reloadData]; });
}
@end
// menu dựng lúc mở (không dựng sẵn mỗi lần vẽ hàng nút — ảnh mẫu logo… khá nặng)
static UIMenu *LSLazyMenu(UIMenu *(^make)(void)) {
    void (^prov)(void (^)(NSArray<UIMenuElement *> *)) = ^(void (^done)(NSArray<UIMenuElement *> *)) { UIMenu *m = make(); done(m.children ?: @[]); };
    UIDeferredMenuElement *d = nil;
    if (@available(iOS 15.0, *)) d = [UIDeferredMenuElement elementWithUncachedProvider:prov];
    else d = [UIDeferredMenuElement elementWithProvider:prov];
    return [UIMenu menuWithTitle:@"" children:@[ d ]];
}
static BOOL LSInKeyboardWindow(UIView *v) {
    NSString *c = NSStringFromClass(v.window.class);
    return [c containsString:@"Keyboard"] || [c containsString:@"TextEffects"] || [c containsString:@"InputWindow"];
}
static void LSShowMenuSheet(UIMenu *(^make)(void)) {
    MVMenuTableVC *vc = [MVMenuTableVC new]; vc.make = make; vc.path = @[];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    if (@available(iOS 15.0, *)) { nav.modalPresentationStyle = UIModalPresentationPageSheet;
        nav.sheetPresentationController.detents = @[ UISheetPresentationControllerDetent.mediumDetent, UISheetPresentationControllerDetent.largeDetent ]; }
    if (![MVClipList presentAboveOverlay:nav]) [LSTopVC() presentViewController:nav animated:YES completion:nil];
}

// 20 kiểu màu (giống XoalogoHTPN · Style.cpp), mức màu 4…23
static NSArray<NSString *> *LSStyleNames(void) {
    return @[ @"Phòng sáng", @"Tường trắng", @"Sàn gỗ ấm", @"Nắng sớm", @"Căn hộ sang", @"Trong veo", @"Tự nhiên", @"Bếp sạch", @"Tươi", @"Tươi ấm",
              @"Tươi mát", @"Rực rỡ", @"Hoàng hôn", @"Kem sữa", @"Xanh cây", @"Trời xanh", @"Điện ảnh", @"Phim cũ", @"Gắt mạnh", @"Đen trắng" ];
}
static UIMenu *LSHazeMenu(void (^changed)(void)) {
    NSInteger lv = [LSImgPref(@"imgHazeLvl", @1) integerValue];
    NSArray *nm = @[ @"Tự động (ảnh trong sẵn thì để yên)", @"Nhẹ", @"Vừa", @"Mạnh" ];
    NSMutableArray *k = [NSMutableArray array];
    for (NSInteger i = 1; i <= 4; i++) {
        UIAction *x = [UIAction actionWithTitle:nm[i - 1] image:nil identifier:nil handler:^(id y) { LSImgSet(@{ @"imgHazeLvl": @(i), @"imgHazeOn": @YES }); if (changed) changed(); }];
        x.state = lv == i ? UIMenuElementStateOn : UIMenuElementStateOff; [k addObject:x];
    }
    return [UIMenu menuWithTitle:@"🌫 Khử mờ (sương, chói trắng)" children:k];
}
// mức Sáng / Màu (nhấn giữ nút ở hàng 2)
static UIMenu *LSLevelMenu(BOOL color, void (^changed)(void)) {
    NSString *onK = color ? @"imgColorOn" : @"imgLightOn", *lvK = color ? @"imgColorLvl" : @"imgLightLvl";
    NSInteger lv = [LSImgPref(lvK, @1) integerValue];
    NSArray *nm = color ? @[ @"Cân màu (khử ám vàng / xanh)", @"Tươi", @"Tươi đậm" ] : @[ @"Nhẹ", @"Vừa", @"Mạnh" ];
    NSMutableArray *k = [NSMutableArray array];
    NSInteger amtNow = [LSImgPref(@"imgStyleAmt", @80) integerValue];
    for (NSInteger i = 1; i <= 3; i++) {
        UIAction *x = [UIAction actionWithTitle:nm[i - 1] image:color ? LSColorPreview(i, amtNow) : nil identifier:nil handler:^(id y) { LSImgSet(@{ lvK: @(i), onK: @YES }); if (changed) changed(); }];
        x.state = lv == i ? UIMenuElementStateOn : UIMenuElementStateOff;
        [k addObject:x];
    }
    if (color) {   // + 20 kiểu màu và độ đậm
        NSMutableArray *st = [NSMutableArray array];
        NSArray *sn = LSStyleNames();
        for (NSInteger i = 0; i < (NSInteger)sn.count; i++) {
            UIAction *x = [UIAction actionWithTitle:sn[i] image:LSColorPreview(i + 4, amtNow) identifier:nil handler:^(id y) { LSImgSet(@{ lvK: @(i + 4), onK: @YES }); if (changed) changed(); }];
            x.state = lv == i + 4 ? UIMenuElementStateOn : UIMenuElementStateOff; [st addObject:x];
        }
        [k addObject:[UIMenu menuWithTitle:lv >= 4 ? [@"20 kiểu màu · đang dùng " stringByAppendingString:sn[MIN(lv - 4, (NSInteger)sn.count - 1)]] : @"20 kiểu màu" children:st]];
        NSInteger am = [LSImgPref(@"imgStyleAmt", @80) integerValue];
        NSMutableArray *as = [NSMutableArray array];
        for (NSNumber *v in @[ @40, @60, @80, @100 ]) {
            UIAction *x = [UIAction actionWithTitle:[NSString stringWithFormat:@"Đậm %@%%", v] image:nil identifier:nil handler:^(id y) { LSImgSet(@{ @"imgStyleAmt": v }); if (changed) changed(); }];
            x.state = am == v.integerValue ? UIMenuElementStateOn : UIMenuElementStateOff; [as addObject:x];
        }
        [k addObject:[UIMenu menuWithTitle:[NSString stringWithFormat:@"Độ đậm kiểu màu: %ld%%", (long)am] children:as]];
    }
    return [UIMenu menuWithTitle:color ? @"🎨 Mức chỉnh màu" : @"☀️ Mức làm sáng" children:k];
}
static NSString *LSLevelName(BOOL color) {
    NSInteger raw = [LSImgPref(color ? @"imgColorLvl" : @"imgLightLvl", @1) integerValue];
    if (color && raw >= 4) return LSStyleNames()[MIN(raw - 4, 19)];
    NSInteger lv = MIN(MAX(raw, 1), 3);
    return color ? @[ @"cân", @"tươi", @"đậm" ][lv - 1] : @[ @"nhẹ", @"vừa", @"mạnh" ][lv - 1];
}

// 2 hàng công tắc · hàng 1: Ngang · Kiểu · Bìa · Đảo · Ghép · All · Logo · ⚙︎ · hàng 2: ☀️ Sáng · 🎨 Màu · 📐 Bìa 4:5 · 🪶 Nhẹ 2048
@implementation MVListTools { NSMutableArray<UIButton *> *_bs; BOOL _strip; void (^_onStrip)(void); void (^_onLook)(void); }
static NSString *LSToolKey(NSInteger tag) {
    switch (tag) { case 2: return @"imgRotCover"; case 3: return @"imgShuffle"; case 4: return @"imgCollage"; case 5: return @"imgAllOn"; case 6: return @"imgLogoOn";
        case 10: return @"imgLightOn"; case 11: return @"imgColorOn"; case 12: return @"imgCrop45"; case 13: return @"imgLite"; case 14: return @"imgHazeOn"; default: return nil; }
}
- (instancetype)initWithFrame:(CGRect)f strip:(BOOL)strip onStrip:(void (^)(void))onStrip onLook:(void (^)(void))onLook {
    if ((self = [super initWithFrame:f])) {
        _strip = strip; _onStrip = [onStrip copy]; _onLook = [onLook copy];
        _bs = [NSMutableArray array];
        NSArray *defs = @[ @[ @0, @"rectangle.split.3x1", @"Ngang" ], @[ @1, @"textformat.size", @"Kiểu" ], @[ @2, @"shuffle", @"Bìa" ],
                           @[ @3, @"arrow.up.arrow.down", @"Đảo" ], @[ @4, @"square.grid.2x2", @"Ghép" ], @[ @5, @"photo.on.rectangle", @"All" ],
                           @[ @6, @"seal.fill", @"Logo" ], @[ @9, @"slider.horizontal.3", @"" ],
                           @[ @10, @"sun.max.fill", @"Sáng" ], @[ @11, @"paintpalette.fill", @"Màu" ], @[ @14, @"cloud.sun.fill", @"Khử mờ" ], @[ @12, @"rectangle.portrait", @"Bìa 4:5" ], @[ @13, @"leaf.fill", @"Nhẹ" ] ];
        for (NSArray *d in defs) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
            b.tag = [d[0] integerValue];
            [b setImage:[UIImage systemImageNamed:d[1] withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:10 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
            [b setTitle:d[2] forState:UIControlStateNormal];
            b.accessibilityLabel = d[2];
            b.titleLabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightMedium];
            b.titleLabel.adjustsFontSizeToFitWidth = YES; b.titleLabel.minimumScaleFactor = 0.7;
            b.titleLabel.lineBreakMode = NSLineBreakByClipping;
            if ([d[2] length]) b.titleEdgeInsets = UIEdgeInsetsMake(0, 2, 0, -2);
            b.layer.cornerRadius = 5; b.layer.borderWidth = 1;
            b.clipsToBounds = YES;
            [self addSubview:b];
            [_bs addObject:b];
        }
        [self _refresh];
    }
    return self;
}
- (CGSize)intrinsicContentSize { return CGSizeMake(UIViewNoIntrinsicMetric, 48); }
- (void)_style:(UIButton *)b on:(BOOL)on color:(UIColor *)c {
    UIColor *fg = on ? c : LSHex(0xcfcfd4);
    b.tintColor = fg; [b setTitleColor:fg forState:UIControlStateNormal];
    b.backgroundColor = on ? [c colorWithAlphaComponent:0.10] : LSHex(0x232327);
    b.layer.borderColor = (on ? [c colorWithAlphaComponent:0.45] : UIColor.clearColor).CGColor;
}
- (void)_longGesture:(UIButton *)b sel:(SEL)sel {
    if (objc_getAssociatedObject(b, "lp")) return;
    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:sel];
    [b addGestureRecognizer:lp]; objc_setAssociatedObject(b, "lp", lp, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}
- (void)_refresh {
    __weak typeof(self) ws = self;
    void (^ch)(void) = ^{ [ws _refresh]; };
    BOOL kb = LSInKeyboardWindow(self);
    for (UIButton *b in _bs) {
        [b removeTarget:nil action:NULL forControlEvents:UIControlEventAllEvents];
        b.menu = nil; b.showsMenuAsPrimaryAction = NO;
        NSString *key = LSToolKey(b.tag);
        switch (b.tag) {
            case 0: [self _style:b on:_strip color:LSHex(0x85B7EB)]; [b addTarget:self action:@selector(_tapStrip) forControlEvents:UIControlEventTouchUpInside]; break;
            case 1: { [self _style:b on:NO color:LSHex(0xcfcfd4)];
                    [self _menu:b make:^UIMenu *{ return MVListingLookMenu(^{ typeof(self) s = ws; if (!s) return; if (s->_onLook) s->_onLook(); [s _refresh]; }); }]; break; }
            case 9: { [self _style:b on:NO color:LSHex(0xcfcfd4)]; [self _menu:b make:^UIMenu *{ return MVListingImgMenu(ch); }]; break; }
            default: {
                BOOL on = [LSImgPref(key, @NO) boolValue];
                [self _style:b on:on color:b.tag >= 6 ? LSHex(0xFAC775) : LSHex(0x7CF2B0)];
                if (b.tag == 10 || b.tag == 11)   // hiện mức đang dùng ngay trên nút
                    [b setTitle:b.tag == 11 && [LSImgPref(@"imgColorLvl", @1) integerValue] >= 4 ? LSLevelName(YES) : [NSString stringWithFormat:@"%@ %@", b.tag == 10 ? @"Sáng" : @"Màu", LSLevelName(b.tag == 11)] forState:UIControlStateNormal];
                if (b.tag == 14) [b setTitle:[LSImgPref(@"imgHazeLvl", @1) integerValue] <= 1 ? @"Khử mờ" : [@"Mờ " stringByAppendingString:@[ @"", @"", @"nhẹ", @"vừa", @"mạnh" ][MIN([LSImgPref(@"imgHazeLvl", @1) integerValue], 4)]] forState:UIControlStateNormal];
                [b addTarget:self action:@selector(_tapImg:) forControlEvents:UIControlEventTouchUpInside];
                if (b.tag == 6) {   // nhấn giữ Logo: chọn mẫu
                    if (kb) [self _longGesture:b sel:@selector(_logoLong:)];
                    else b.menu = LSLazyMenu(^UIMenu *{ return MVListingLogoStylesMenu(ch); });
                } else if (b.tag == 14) {   // nhấn giữ Khử mờ: chọn mức
                    if (kb) [self _longGesture:b sel:@selector(_hazeLong:)];
                    else b.menu = LSLazyMenu(^UIMenu *{ return LSHazeMenu(ch); });
                } else if (b.tag == 10 || b.tag == 11) {   // nhấn giữ Sáng / Màu: chọn mức
                    BOOL color = b.tag == 11;
                    if (kb) [self _longGesture:b sel:@selector(_levelLong:)];
                    else b.menu = LSLazyMenu(^UIMenu *{ return LSLevelMenu(color, ch); });
                }
                break;
            }
        }
    }
}
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window) return;
    NSNumber *kb = @(LSInKeyboardWindow(self));
    if ([objc_getAssociatedObject(self, "kbm") isEqual:kb]) return;   // cùng loại cửa sổ: không dựng lại
    objc_setAssociatedObject(self, "kbm", kb, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self _refresh];
}
// nút có menu: cửa sổ thường = menu nổi iOS · khung T.mục (lớp bàn phím) = bảng tuỳ chọn mở trên khung
- (void)_menu:(UIButton *)b make:(UIMenu *(^)(void))make {
    if (LSInKeyboardWindow(self)) {
        objc_setAssociatedObject(b, "mk", make, OBJC_ASSOCIATION_COPY_NONATOMIC);
        [b addTarget:self action:@selector(_menuTap:) forControlEvents:UIControlEventTouchUpInside];
    } else { b.menu = LSLazyMenu(make); b.showsMenuAsPrimaryAction = YES; }   // chỉ dựng menu lúc bấm mở
}
- (void)_menuTap:(UIButton *)b {
    UIMenu *(^make)(void) = objc_getAssociatedObject(b, "mk");
    if (!make) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    __weak typeof(self) ws = self;
    LSShowMenuSheet(^UIMenu *{ UIMenu *m = make(); dispatch_async(dispatch_get_main_queue(), ^{ [ws _refresh]; }); return m; });
}
- (void)_logoLong:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    [(UIButton *)g.view cancelTrackingWithEvent:nil];
    [[UIImpactFeedbackGenerator new] impactOccurred];
    __weak typeof(self) ws = self;
    LSShowMenuSheet(^UIMenu *{ dispatch_async(dispatch_get_main_queue(), ^{ [ws _refresh]; }); return MVListingLogoStylesMenu(nil); });
}
- (void)_levelLong:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    [(UIButton *)g.view cancelTrackingWithEvent:nil];
    [[UIImpactFeedbackGenerator new] impactOccurred];
    BOOL color = g.view.tag == 11;
    __weak typeof(self) ws = self;
    LSShowMenuSheet(^UIMenu *{ dispatch_async(dispatch_get_main_queue(), ^{ [ws _refresh]; }); return LSLevelMenu(color, nil); });
}
- (void)_hazeLong:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    [(UIButton *)g.view cancelTrackingWithEvent:nil];
    [[UIImpactFeedbackGenerator new] impactOccurred];
    __weak typeof(self) ws = self;
    LSShowMenuSheet(^UIMenu *{ dispatch_async(dispatch_get_main_queue(), ^{ [ws _refresh]; }); return LSHazeMenu(nil); });
}
- (void)_tapStrip { _strip = !_strip; [[UISelectionFeedbackGenerator new] selectionChanged]; if (_onStrip) _onStrip(); [self _refresh]; }
- (void)_tapImg:(UIButton *)b {
    NSString *k = LSToolKey(b.tag);
    if (!k) return;
    BOOL on = ![LSImgPref(k, @NO) boolValue];
    LSImgSet(@{ k: @(on) });
    [[UISelectionFeedbackGenerator new] selectionChanged];
    NSInteger n = 0; for (NSInteger t = 2; t <= 5; t++) n += [LSImgPref(LSToolKey(t), @NO) boolValue];
    NSString *msg = nil;
    switch (b.tag) {
        case 5: if (on) msg = n > 1 ? @"🖼 All bật · xoay vòng cùng các kiểu đang bật" : @"🖼 All bật · đăng chữ + 1 ảnh ghép tất cả ảnh"; break;
        case 6: msg = on ? @"🏷 Logo SĐT bật · nhấn giữ nút để chọn mẫu" : @"🏷 Logo tắt"; break;
        case 10: msg = on ? [NSString stringWithFormat:@"☀️ Làm sáng %@ · nhấn giữ để đổi mức", LSLevelName(NO)] : @"☀️ Làm sáng tắt"; break;
        case 11: msg = on ? [NSString stringWithFormat:@"🎨 Chỉnh màu %@ · nhấn giữ để đổi mức", LSLevelName(YES)] : @"🎨 Chỉnh màu tắt"; break;
        case 12: msg = on ? @"📐 Ảnh bìa cắt khung dọc 4:5" : @"📐 Bìa giữ khung gốc"; break;
        case 13: msg = on ? @"🪶 Thu ảnh về 2048px · dán nhanh, FB không nén lại" : @"🪶 Giữ cỡ ảnh gốc"; break;
        case 14: msg = on ? @"🌫 Khử mờ bật · nhấn giữ để chọn mức" : @"🌫 Khử mờ tắt"; break;
        default: if (on && n > 1) msg = [NSString stringWithFormat:@"🔄 %ld kiểu ảnh · mỗi tin xoay vòng ngẫu nhiên", (long)n]; break;
    }
    if (msg) [MVToast showMessage:msg];
    [self _refresh];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat W = self.bounds.size.width, g = 4, last = 24, H = 22;
    CGFloat w = floor((W - last - g * 7) / 7);             // hàng 1: 7 ô chia đều + ⚙︎
    CGFloat w2 = floor((W - g * 4) / 5);                   // hàng 2: 5 ô (Sáng · Màu · Khử mờ · 4:5 · Nhẹ)
    for (UIButton *b in _bs) {
        if (b.tag <= 6) b.frame = CGRectMake(b.tag * (w + g), 0, w, H);
        else if (b.tag == 9) b.frame = CGRectMake(W - last, 0, last, H);
        else { NSInteger col = b.tag == 10 ? 0 : b.tag == 11 ? 1 : b.tag == 14 ? 2 : b.tag == 12 ? 3 : 4;
            b.frame = CGRectMake(col * (w2 + g), H + 4, w2, H); }
    }
}
@end
