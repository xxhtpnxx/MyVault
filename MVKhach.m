#import "MVKhach.h"
#import <objc/message.h>
#import <notify.h>
#import "MVStore.h"
#import "MVShared.h"
#import "MVKho.h"
#import "MVPanelController.h"
#import "MVToast.h"

// Từ MVFBPicker.m
extern BOOL MVKHAIAvailable(void);
extern NSString *MVKBAIName(void);   // "Claude" / "Gemini"
extern void MVKHAIExtract(NSString *chat, void (^done)(NSDictionary *need, NSString *err));
extern BOOL MVFBSendItemsHere(NSArray<MVItem *> *texts, NSString *greeting);

#pragma mark - Dữ liệu

static NSMutableArray<NSMutableDictionary *> *gBook;

static NSTimeInterval KHNow(void) { return NSDate.date.timeIntervalSince1970; }

static NSString *KHFold(NSString *s) {
    if (!s.length) return @"";
    s = [s stringByReplacingOccurrencesOfString:@"đ" withString:@"d"];
    s = [s stringByReplacingOccurrencesOfString:@"Đ" withString:@"d"];
    s = [s stringByFoldingWithOptions:NSDiacriticInsensitiveSearch | NSCaseInsensitiveSearch locale:nil];
    return s.lowercaseString;
}

static double KHNum(NSString *s) { return [[s stringByReplacingOccurrencesOfString:@"," withString:@"."] doubleValue]; }

static NSString *KHNumStr(double v) {
    if (v <= 0) return @"";
    if (fabs(v - round(v)) < 0.05) return [NSString stringWithFormat:@"%.0f", v];
    return [[NSString stringWithFormat:@"%.1f", v] stringByReplacingOccurrencesOfString:@"." withString:@","];
}

static NSString *KHDate(NSTimeInterval t, NSString *fmt) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = fmt;
    return [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:t]];
}

// Số đầu tiên khớp mẫu (nhóm 1), trong khoảng [lo, hi]
static double KHFirst(NSString *text, NSString *pattern, double lo, double hi) {
    if (!text.length) return 0;
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pattern options:NSRegularExpressionCaseInsensitive error:nil];
    for (NSTextCheckingResult *m in [re matchesInString:text options:0 range:NSMakeRange(0, text.length)]) {
        double v = KHNum([text substringWithRange:[m rangeAtIndex:1]]);
        if (v >= lo && v <= hi) return v;
    }
    return 0;
}

static double KHPrice(NSString *t) {
    double v = KHFirst(t, @"(\\d+(?:[.,]\\d+)?)\\s*(?:tr|triệu|trieu|củ)(?![a-zà-ỹ])", 0.5, 500);
    if (!v) v = KHFirst(t, @"giá[^\\d\\n]{0,12}(\\d+(?:[.,]\\d+)?)", 0.5, 500);
    return v;
}
static double KHArea(NSString *t) {
    double v = KHFirst(t, @"(\\d+(?:[.,]\\d+)?)\\s*(?:m2|m²|㎡|m\\s*vuông)", 8, 3000);
    if (!v) v = KHFirst(t, @"(\\d+(?:[.,]\\d+)?)\\s*m(?![a-zà-ỹ0-9])", 8, 3000);
    return v;
}
static double KHFloors(NSString *t) {
    double v = KHFirst(t, @"(\\d+)\\s*(?:tầng|tang|lầu)(?![a-zà-ỹ])", 1, 30);
    if (!v) v = KHFirst(t, @"(\\d+)\\s*t(?![a-zà-ỹ0-9])", 1, 15);
    return v;
}

static NSString *KHTypeFromText(NSString *f) {   // f đã fold
    if ([f containsString:@"phong tro"] || [f containsString:@"ccmn"] || [f containsString:@"chung cu mini"]) return @"Phòng trọ";
    if ([f containsString:@"chung cu"] || [f containsString:@"can ho"]) return @"Chung cư";
    if ([f containsString:@"mat bang"] || [f containsString:@"mbkd"] || [f containsString:@"kinh doanh"] || [f containsString:@"van phong"]) return @"MBKD";
    if ([f containsString:@"kho xuong"] || [f containsString:@"nha xuong"]) return @"Kho xưởng";
    if ([f containsString:@"nguyen can"] || [f containsString:@"nha "] || [f containsString:@"lien ke"]) return @"Nguyên căn";
    return @"";
}


static NSString *KHFirstLine(NSString *t) {
    for (NSString *line in [t ?: @"" componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *x = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (x.length) return x;
    }
    return @"";
}

static NSString *KHShortFolder(NSString *n) {   // "NC - KĐT Văn Quán" -> "KĐT Văn Quán", "CC Mỗ Lao" -> "Mỗ Lao"
    for (NSString *p in @[ @"NC - ", @"CC - ", @"NC ", @"CC " ]) if ([n hasPrefix:p]) return [n substringFromIndex:p.length];
    return n ?: @"";
}

#pragma mark - Căn (từ Yêu thích)

// [{ text, img?, folder, title, price, m2, floors, type, hay (chuỗi fold để dò khu), fav (epoch) }]
static NSArray<NSDictionary *> *KHListings(void) {
    MVStore *st = [MVStore shared];
    NSMutableDictionary<NSString *, NSMutableArray *> *by = [NSMutableDictionary dictionary];
    for (MVItem *i in st.items) {
        if (!i.isFavorite || !i.folderID) continue;
        NSMutableArray *arr = by[i.folderID];
        if (!arr) by[i.folderID] = arr = [NSMutableArray array];
        [arr addObject:i];
    }
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *fid in by) {
        MVFolder *f = [st folderWithID:fid];
        if (!f || [st isFolderLocked:f]) continue;
        NSString *chain = f.name ?: @"";
        for (MVFolder *p = f.parentID ? [st folderWithID:f.parentID] : nil; p; p = p.parentID ? [st folderWithID:p.parentID] : nil)
            chain = [NSString stringWithFormat:@"%@ %@", p.name ?: @"", chain];
        NSString *chainF = KHFold(chain);
        if ([chainF containsString:@"khach"]) continue;                              // thư mục khách, không phải căn
        NSArray *items = [by[fid] sortedArrayUsingComparator:^NSComparisonResult(MVItem *a, MVItem *b) { return MVCompareFavOrder(a, b); }];
        for (NSUInteger k = 0; k < items.count; k++) {
            MVItem *i = items[k];
            if (i.type == MVItemTypeImage) continue;                                   // ảnh lẻ: bỏ
            MVItem *next = k + 1 < items.count ? items[k + 1] : nil;
            MVItem *img = next.type == MVItemTypeImage ? next : nil;
            if (img) k++;
            NSString *t = i.text ?: @"";
            NSString *head = [t substringToIndex:MIN(t.length, (NSUInteger)400)];
            NSString *type = KHTypeFromText(chainF);
            if (!type.length) type = KHTypeFromText(KHFold(head));
            NSMutableDictionary *L = [@{ @"text": i, @"folder": f,
                                         @"title": i.title.length ? i.title : KHFirstLine(t),
                                         @"price": @(KHPrice(t)), @"m2": @(KHArea(t)), @"floors": @(KHFloors(t)),
                                         @"type": type, @"hay": [NSString stringWithFormat:@" %@ %@ ", chainF, KHFold(head)],
                                         @"fav": @((i.favoritedAt ?: i.date).timeIntervalSince1970) } mutableCopy];
            if (img) L[@"img"] = img;
            [out addObject:L];
        }
    }
    return out;
}

// {score 0–100, reasons:[[kind 0 ✓ / 1 ~ / 2 ✗, text]]}
static NSDictionary *KHMatch(NSDictionary *c, NSDictionary *L) {
    double score = 0;
    NSMutableArray *why = [NSMutableArray array];
    // khu vực 35
    NSArray *areas = c[@"areas"];
    if (areas.count) {
        NSString *hit = nil;
        for (NSString *a in areas) { NSString *fa = KHFold(a); if (fa.length && [L[@"hay"] containsString:fa]) { hit = a; break; } }
        if (hit) { score += 35; [why addObject:@[ @0, hit ]]; } else [why addObject:@[ @2, @"khác khu" ]];
    } else score += 35;
    // giá 30 — tôn trọng cả cận dưới (khoảng 12–15 thì 10tr / dưới 10 / chưa rõ KHÔNG được full điểm)
    double pmin = [c[@"pmin"] doubleValue], pmax = [c[@"pmax"] doubleValue], p = [L[@"price"] doubleValue];
    if (pmax > 0 || pmin > 0) {
        double hi = pmax > 0 ? pmax : 1e9;
        double lo = pmin > 0 ? pmin : 0;
        if (p <= 0) { score += 4; [why addObject:@[ @1, @"chưa rõ giá" ]]; }               // chưa rõ: điểm thấp, xuống cuối
        else if (p >= lo && p <= hi) { score += 30; [why addObject:@[ @0, [NSString stringWithFormat:@"giá %@ tr", KHNumStr(p)] ]]; }   // trong khoảng ✓
        else if (p > hi && p <= hi * 1.1) { score += 15; [why addObject:@[ @1, [NSString stringWithFormat:@"giá %@ tr (vượt ít)", KHNumStr(p)] ]]; }
        else if (p > hi) [why addObject:@[ @2, [NSString stringWithFormat:@"%@ tr vượt ngân sách", KHNumStr(p)] ]];
        else if (p >= lo * 0.9) { score += 18; [why addObject:@[ @1, [NSString stringWithFormat:@"giá %@ tr (dưới khoảng)", KHNumStr(p)] ]]; }   // rẻ hơn 1 chút
        else { score += 6; [why addObject:@[ @1, [NSString stringWithFormat:@"giá %@ tr (thấp hơn khoảng)", KHNumStr(p)] ]]; }               // rẻ hơn nhiều: khác phân khúc
    } else score += 30;
    // m² 15
    double m = [c[@"m2"] doubleValue], lm = [L[@"m2"] doubleValue];
    if (m > 0) {
        if (lm <= 0) { score += 7; [why addObject:@[ @1, @"chưa rõ m²" ]]; }
        else if (lm >= m) { score += 15; [why addObject:@[ @0, [NSString stringWithFormat:@"%@m²", KHNumStr(lm)] ]]; }
        else if (lm >= m * 0.9) { score += 8; [why addObject:@[ @1, [NSString stringWithFormat:@"thiếu %@m²", KHNumStr(m - lm)] ]]; }
        else [why addObject:@[ @2, [NSString stringWithFormat:@"chỉ %@m²", KHNumStr(lm)] ]];
    } else score += 15;
    // tầng 10
    double fl = [c[@"floors"] doubleValue], lf = [L[@"floors"] doubleValue];
    if (fl > 0) {
        if (lf <= 0) { score += 5; [why addObject:@[ @1, @"chưa rõ tầng" ]]; }
        else if (lf >= fl) { score += 10; [why addObject:@[ @0, [NSString stringWithFormat:@"%@ tầng", KHNumStr(lf)] ]]; }
        else [why addObject:@[ @2, [NSString stringWithFormat:@"chỉ %@ tầng", KHNumStr(lf)] ]];
    } else score += 10;
    // loại 10 (bắt buộc: sai loại thì không tính là căn hợp)
    NSString *ty = c[@"type"];
    BOOL wrongType = NO;
    if (ty.length) {
        if ([L[@"type"] isEqualToString:ty]) { score += 10; [why addObject:@[ @0, ty ]]; }
        else if (![L[@"type"] length]) { score += 5; [why addObject:@[ @1, @"chưa rõ loại" ]]; }
        else { wrongType = YES; [why addObject:@[ @2, L[@"type"] ]]; }
    } else score += 10;
    // mục đích kinh doanh: ưu tiên mặt phố / mặt bằng
    if ([c[@"purpose"] isEqualToString:@"Kinh doanh"]) {
        NSString *h = L[@"hay"];
        BOOL kd = [L[@"type"] isEqualToString:@"MBKD"];
        for (NSString *k in @[ @"mat pho", @"mat duong", @"kinh doanh", @"mat bang", @"via he", @"mat tien", @"vp ", @"van phong" ]) if ([h containsString:k]) kd = YES;
        if (kd) [why addObject:@[ @0, @"kinh doanh được" ]];
        else { score -= 10; [why addObject:@[ @1, @"chưa rõ KD được" ]]; }
    }
    if (wrongType) score = MIN(score, 40);
    return @{ @"score": @((NSInteger)round(score)), @"reasons": why };
}

// Các căn hợp ≥ min, cao nhất trước: [{L, score, reasons}]
static NSArray<NSDictionary *> *KHMatches(NSDictionary *c, NSArray *listings, NSInteger min) {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *L in listings) {
        NSDictionary *m = KHMatch(c, L);
        if ([m[@"score"] integerValue] < min) continue;
        [out addObject:@{ @"L": L, @"score": m[@"score"], @"reasons": m[@"reasons"] }];
    }
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSComparisonResult r = [b[@"score"] compare:a[@"score"]];
        return r != NSOrderedSame ? r : [b[@"L"][@"fav"] compare:a[@"L"][@"fav"]];
    }];
    return out;
}


static NSString *KHNeedLine(NSDictionary *c) {
    NSMutableArray *b = [NSMutableArray array];
    double pmin = [c[@"pmin"] doubleValue], pmax = [c[@"pmax"] doubleValue];
    if (pmin > 0 && pmax > 0) [b addObject:[NSString stringWithFormat:@"%@–%@ tr", KHNumStr(pmin), KHNumStr(pmax)]];
    else if (pmax > 0) [b addObject:[NSString stringWithFormat:@"≤ %@ tr", KHNumStr(pmax)]];
    else if (pmin > 0) [b addObject:[NSString stringWithFormat:@"≥ %@ tr", KHNumStr(pmin)]];
    if ([c[@"m2"] doubleValue] > 0) [b addObject:[NSString stringWithFormat:@"≥%@m²", KHNumStr([c[@"m2"] doubleValue])]];
    if ([c[@"floors"] doubleValue] > 0) [b addObject:[NSString stringWithFormat:@"≥%@ tầng", KHNumStr([c[@"floors"] doubleValue])]];
    if ([c[@"type"] length]) [b addObject:c[@"type"]];
    if ([c[@"due"] doubleValue] > 0) [b addObject:[@"cần trước " stringByAppendingString:KHDate([c[@"due"] doubleValue], @"dd/MM")]];
    return [b componentsJoinedByString:@" · "];
}

static NSString *KHListingLine(NSDictionary *L) {
    NSMutableArray *b = [NSMutableArray array];
    if ([L[@"price"] doubleValue] > 0) [b addObject:[NSString stringWithFormat:@"%@ tr", KHNumStr([L[@"price"] doubleValue])]];
    if ([L[@"m2"] doubleValue] > 0) [b addObject:[NSString stringWithFormat:@"%@m²", KHNumStr([L[@"m2"] doubleValue])]];
    if ([L[@"floors"] doubleValue] > 0) [b addObject:[NSString stringWithFormat:@"%@T", KHNumStr([L[@"floors"] doubleValue])]];
    [b addObject:((MVFolder *)L[@"folder"]).name ?: @""];
    return [b componentsJoinedByString:@" · "];
}

static NSArray *KHSrcNames(void) { return @[ @"Zalo", @"Mess", @"Gọi" ]; }

// Nhắc chăm khách: nil nếu không cần nhắc
static NSString *KHReminder(NSDictionary *c) {
    if ([c[@"status"] integerValue] != 0) return nil;
    NSTimeInterval now = KHNow();
    double due = [c[@"due"] doubleValue];
    if (due > 0 && due - now < 2 * 86400) return due < now ? @"⌛ đã quá hạn cần nhà" : [@"⌛ sắp tới hạn " stringByAppendingString:KHDate(due, @"dd/MM")];
    double last = MAX([c[@"contact"] doubleValue], [c[@"created"] doubleValue]);
    int days = (int)((now - last) / 86400);
    if (days >= 3) return [NSString stringWithFormat:@"⏰ %d ngày chưa liên hệ", days];
    return nil;
}

static NSString *KHGreeting(NSDictionary *c, NSArray<NSDictionary *> *Ls) {
    NSString *name = [c[@"name"] length] ? c[@"name"] : @"anh/chị";
    NSMutableString *s = [NSMutableString stringWithFormat:@"Chào %@ ạ, em vừa có %@ hợp nhu cầu %@ tìm:\n",
                          name, Ls.count > 1 ? [NSString stringWithFormat:@"%lu căn", (unsigned long)Ls.count] : @"căn", name];
    for (NSDictionary *L in Ls) {
        [s appendFormat:@"\n🏠 %@", L[@"title"]];
        NSMutableArray *b = [NSMutableArray array];
        if ([L[@"price"] doubleValue] > 0) [b addObject:[NSString stringWithFormat:@"%@ tr/tháng", KHNumStr([L[@"price"] doubleValue])]];
        if ([L[@"m2"] doubleValue] > 0) [b addObject:[NSString stringWithFormat:@"%@m²", KHNumStr([L[@"m2"] doubleValue])]];
        if ([L[@"floors"] doubleValue] > 0) [b addObject:[NSString stringWithFormat:@"%@ tầng", KHNumStr([L[@"floors"] doubleValue])]];
        if (b.count) [s appendFormat:@"\n💰 %@", [b componentsJoinedByString:@" · "]];
        [s appendFormat:@"\n📍 %@", KHShortFolder(((MVFolder *)L[@"folder"]).name)];
        [s appendString:@"\n"];
    }
    [s appendFormat:@"\n%@ có muốn đi xem không ạ? Em gửi thêm ảnh nhé.", name];
    return s;
}

static void KHToast(NSString *msg) {
    UIWindow *key = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes)
        if ([sc isKindOfClass:UIWindowScene.class]) for (UIWindow *w in ((UIWindowScene *)sc).windows) if (w.isKeyWindow) key = w;
    UIViewController *vc = key.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    if (!vc) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:nil message:msg preferredStyle:UIAlertControllerStyleAlert];
    [vc presentViewController:a animated:YES completion:^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [a dismissViewControllerAnimated:YES completion:nil]; });
    }];
}

static void KHCopy(NSString *s) { MVOwnSetString(s); }

static void KHOpenURL(NSString *u) {
    NSURL *url = [NSURL URLWithString:u];
    if (url) [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
}

// Rút tên đăng nhập (hoặc id) để mở Messenger: facebook.com/<tên> | facebook.com/profile.php?id=<id>.
// Trả nil cho link không phải trang cá nhân (bài viết, nhóm, share, photo…).
static NSString *KHMessengerUserFromFB(NSString *link) {
    NSURLComponents *cp = [NSURLComponents componentsWithString:link];
    NSString *host = cp.host.lowercaseString ?: @"";
    if (![host containsString:@"facebook.com"] && ![host containsString:@"fb.com"]) return nil;
    NSString *path = cp.path ?: @"";                       // ví dụ "/john.doe" hoặc "/profile.php"
    while ([path hasPrefix:@"/"]) path = [path substringFromIndex:1];
    while ([path hasSuffix:@"/"]) path = [path substringToIndex:path.length - 1];
    // profile.php?id=<id>
    if ([path.lowercaseString isEqualToString:@"profile.php"]) {
        for (NSURLQueryItem *q in cp.queryItems) if ([q.name isEqualToString:@"id"] && q.value.length) return q.value;
        return nil;
    }
    if (!path.length || [path containsString:@"/"]) return nil;   // chỉ nhận đúng 1 đoạn = tên trang cá nhân
    NSArray *skip = @[ @"profile.php", @"groups", @"watch", @"share", @"photo", @"photo.php", @"story.php", @"events", @"marketplace", @"pages", @"messages", @"people", @"pg", @"reel", @"gaming", @"help", @"settings" ];
    if ([skip containsObject:path.lowercaseString]) return nil;
    return path;
}

// Mở URL ĐÚNG app Facebook chính (com.facebook.Facebook), không để FB clone (fb2) giành scheme fb://.
// SpringBoard: FBSSystemService mở theo bundle id kèm URL. Trong app: nhờ SpringBoard mở qua notify.
#define KH_MAIN_FB @"com.facebook.Facebook"
void MVKhachOpenInMainFB(NSString *u) {
    if (!u.length) return;
    BOOL sb = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"];
    if (!sb && [MVStore shared].isClient) { [[MVStore shared] sendCommand:@{ @"op": @"openMainFB", @"url": u }]; return; }
    if (!sb) {
        CFPreferencesSetAppValue(CFSTR("khachOpenFBURL"), (__bridge CFStringRef)u, (__bridge CFStringRef)kMVPrefsDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
        notify_post(kMVNotifyKhachOpenFB);
        return;
    }
    NSURL *url = [NSURL URLWithString:u];
    if (!url) { [MVToast showMessage:@"❌ Link bài không hợp lệ"]; return; }
    // FB chính đã cài chưa?
    Class P = NSClassFromString(@"LSApplicationProxy");
    id px = P ? ((id (*)(id, SEL, id))objc_msgSend)(P, NSSelectorFromString(@"applicationProxyForIdentifier:"), KH_MAIN_FB) : nil;
    SEL inst = NSSelectorFromString(@"isInstalled");
    if (px && [px respondsToSelector:inst] && !((BOOL (*)(id, SEL))objc_msgSend)(px, inst)) {
        [MVToast showMessage:@"❌ Không thấy app Facebook chính (com.facebook.Facebook)"]; return;
    }
    // Gửi link cho CopyHTPN đang chạy BÊN TRONG FB chính: nó tự đưa link vào FB như khi bấm link ngoài web
    CFPreferencesSetAppValue(CFSTR("khachFBPending"), (__bridge CFStringRef)u, (__bridge CFStringRef)kMVPrefsDomain);
    CFPreferencesSetAppValue(CFSTR("khachFBPendingT"), (__bridge CFNumberRef)@(NSDate.date.timeIntervalSince1970), (__bridge CFStringRef)kMVPrefsDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
    // kênh 2: bảng nhớ tạm (link + dấu riêng) — FB chính đọc được kể cả khi không đọc được cài đặt
    {
        NSString *mark = [NSString stringWithFormat:@"%.3f|%@", NSDate.date.timeIntervalSince1970, u];
        MVOwnSetItems(@[ @{ @"public.utf8-plain-text": u, @"com.htpn.fbopen": [mark dataUsingEncoding:NSUTF8StringEncoding] } ]);
    }
    notify_post(kMVNotifyKhachFBDeliver);
    Class S = NSClassFromString(@"FBSSystemService");
    id svc = S ? ((id (*)(id, SEL))objc_msgSend)(S, NSSelectorFromString(@"sharedService")) : nil;
    BOOL https = [u.lowercaseString hasPrefix:@"http"];
    NSDictionary *o = https ? @{ @"__UnlockDevice": @YES, @"__PromptUnlockDevice": @YES }
                            : @{ @"__PayloadURL": url, @"__UnlockDevice": @YES, @"__PromptUnlockDevice": @YES };
    void (^done)(NSError *) = ^(NSError *e) {
        if (!e) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            // không mở được kèm link: chép link + mở FB chính để bạn dán
            NSString *plain = [[u componentsSeparatedByString:@"href="].lastObject stringByRemovingPercentEncoding];
            MVOwnSetString(plain ?: u);
            id ws = ((id (*)(id, SEL))objc_msgSend)(NSClassFromString(@"LSApplicationWorkspace"), NSSelectorFromString(@"defaultWorkspace"));
            ((BOOL (*)(id, SEL, id))objc_msgSend)(ws, NSSelectorFromString(@"openApplicationWithBundleID:"), KH_MAIN_FB);
            [MVToast showMessage:[NSString stringWithFormat:@"⚠️ FB chưa nhận link (%ld) — đã chép link, dán vào FB nhé", (long)e.code]];
        });
    };
    SEL op4 = NSSelectorFromString(@"openApplication:options:clientPort:withResult:");
    SEL op3 = NSSelectorFromString(@"openApplication:options:withResult:");
    SEL mk = NSSelectorFromString(@"createClientPort");
    if (svc && [svc respondsToSelector:op4] && [svc respondsToSelector:mk]) {
        unsigned int port = ((unsigned int (*)(id, SEL))objc_msgSend)(svc, mk);
        ((void (*)(id, SEL, id, id, unsigned int, id))objc_msgSend)(svc, op4, KH_MAIN_FB, o, port, done);
        return;
    }
    if (svc && [svc respondsToSelector:op3]) {
        ((void (*)(id, SEL, id, id, id))objc_msgSend)(svc, op3, KH_MAIN_FB, o, done);
        return;
    }
    done([NSError errorWithDomain:@"KH" code:-1 userInfo:nil]);
}

// ===== Bên trong app Facebook chính: nhận link SpringBoard gửi, đưa vào FB như bấm 1 link facebook.com ngoài web =====
static NSString *gKHFBLastURL; static double gKHFBLastT;
static void KHFBDeliverNow(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
    CFPropertyListRef pu = CFPreferencesCopyAppValue(CFSTR("khachFBPending"), (__bridge CFStringRef)kMVPrefsDomain);
    CFPropertyListRef pt = CFPreferencesCopyAppValue(CFSTR("khachFBPendingT"), (__bridge CFStringRef)kMVPrefsDomain);
    NSString *u = pu ? CFBridgingRelease(pu) : nil; NSNumber *t = pt ? CFBridgingRelease(pt) : nil;
    BOOL fromPB = NO;
    if (![u isKindOfClass:NSString.class] || ![t isKindOfClass:NSNumber.class] || !u.length) {
        u = nil; t = nil;
        UIPasteboard *pb = UIPasteboard.generalPasteboard;
        if ([pb containsPasteboardTypes:@[ @"com.htpn.fbopen" ]]) {
            NSData *d = [pb dataForPasteboardType:@"com.htpn.fbopen"];
            NSString *m = d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil;
            NSRange bar = m ? [m rangeOfString:@"|"] : NSMakeRange(NSNotFound, 0);
            if (bar.location != NSNotFound) { t = @([m substringToIndex:bar.location].doubleValue); u = [m substringFromIndex:bar.location + 1]; fromPB = YES; }
        }
        if (!u.length) return;
    }
    if (NSDate.date.timeIntervalSince1970 - t.doubleValue > 25) return;                 // link cũ
    if ([u isEqualToString:gKHFBLastURL] && t.doubleValue == gKHFBLastT) return;          // đã đưa rồi
    UIApplication *app = UIApplication.sharedApplication;
    if (app.applicationState != UIApplicationStateActive) return;                         // chờ FB lên màn hình
    gKHFBLastURL = u; gKHFBLastT = t.doubleValue;
    NSURL *url = [NSURL URLWithString:u];
    if (!url) return;
    [MVToast showMessage:fromPB ? @"📥 FB 1 nhận link (bảng nhớ) — đang mở bài…" : @"📥 FB 1 nhận link — đang mở bài…"];
    UIScene *scene = nil;
    {
        for (UIScene *sc in app.connectedScenes) if (sc.activationState == UISceneActivationStateForegroundActive) { scene = sc; break; }
        if (!scene) scene = app.connectedScenes.anyObject;
    }
    if ([url.scheme.lowercaseString hasPrefix:@"http"]) {
        NSUserActivity *ua = [[NSUserActivity alloc] initWithActivityType:NSUserActivityTypeBrowsingWeb];
        ua.webpageURL = url;
        {
            id<UISceneDelegate> d = scene.delegate;
            if ([d respondsToSelector:@selector(scene:continueUserActivity:)]) { [(id)d scene:scene continueUserActivity:ua]; [MVToast showMessage:@"✅ Đã đưa link vào FB (cách 1)"]; return; }
        }
        id<UIApplicationDelegate> ad = app.delegate;
        if ([ad respondsToSelector:@selector(application:continueUserActivity:restorationHandler:)]) {
            BOOL ok = [ad application:app continueUserActivity:ua restorationHandler:^(NSArray *r) {}];
            [MVToast showMessage:ok ? @"✅ Đã đưa link vào FB (cách 2)" : @"⚠️ FB từ chối link (cách 2)"];
            if (ok) return;
            url = [NSURL URLWithString:[@"fb://facewebmodal/f?href=" stringByAppendingString:[u stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.alphanumericCharacterSet] ?: u]];
            if (!url) return;
        }
    }
    // link fb://… : giả lập mở URL vào chính FB
    {
        id<UISceneDelegate> d = scene.delegate;
        Class C = NSClassFromString(@"UIOpenURLContext");
        if (C && [d respondsToSelector:@selector(scene:openURLContexts:)]) {
            id ctx = [C new];
            @try { [ctx setValue:url forKey:@"URL"]; } @catch (__unused id e) { ctx = nil; }
            if (ctx) { [(id)d scene:scene openURLContexts:[NSSet setWithObject:ctx]]; [MVToast showMessage:@"✅ Đã đưa link vào FB (cách 3)"]; return; }
        }
    }
    id<UIApplicationDelegate> ad = app.delegate;
    if ([ad respondsToSelector:@selector(application:openURL:options:)]) {
        BOOL ok = [ad application:app openURL:url options:@{}];
        [MVToast showMessage:ok ? @"✅ Đã đưa link vào FB (cách 4)" : @"⚠️ FB từ chối link (cách 4)"];
    } else [MVToast showMessage:@"⚠️ Không tìm được chỗ đưa link vào FB"];
}
static void KHFBDeliverNote(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef ui) {
    dispatch_async(dispatch_get_main_queue(), ^{ KHFBDeliverNow(); });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ KHFBDeliverNow(); });
}
__attribute__((constructor)) static void KHFBReceiverInit(void) {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:KH_MAIN_FB]) return;
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, KHFBDeliverNote, CFSTR(kMVNotifyKhachFBDeliver), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ KHFBDeliverNow(); });
    }];
}


// Link thật của bài sau khi share link chuyển hướng. Bị đẩy về trang đăng nhập thì lấy tham số next=,
// không thì tìm og:url / canonical trong trang. Trả nil nếu vẫn là link share.
static NSString *KHRealPostURL(NSString *finalURL, NSData *d) {
    NSString *cand = finalURL;
    if (cand.length) {
        NSURLComponents *cp = [NSURLComponents componentsWithString:cand];
        for (NSURLQueryItem *q in cp.queryItems)
            if ([q.name isEqualToString:@"next"] && q.value.length) { cand = q.value; break; }
    }
    NSString *lc = cand.lowercaseString;
    BOOL bad = !lc.length || [lc containsString:@"/share/"] || [lc containsString:@"login"] || [lc containsString:@"checkpoint"];
    if (!bad) return cand;
    NSString *h = d.length ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil;
    for (NSString *pat in @[ @"property=\"og:url\" content=\"([^\"]+)\"", @"rel=\"canonical\" href=\"([^\"]+)\"" ]) {
        if (!h) break;
        NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pat options:0 error:nil];
        NSTextCheckingResult *m = [re firstMatchInString:h options:0 range:NSMakeRange(0, h.length)];
        if (m) {
            NSString *v = [[h substringWithRange:[m rangeAtIndex:1]] stringByReplacingOccurrencesOfString:@"&amp;" withString:@"&"];
            if (![v.lowercaseString containsString:@"/share/"] && ![v.lowercaseString containsString:@"login"]) return v;
        }
    }
    return nil;
}

// 🔗 Bài FB của khách: mở trong app Facebook chính
static void KHOpenPost(NSString *link) {
    link = [link stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!link.length) return;
    if ([link.lowercaseString hasPrefix:@"fb://"]) { MVKhachOpenInMainFB(link); return; }
    if (![link.lowercaseString hasPrefix:@"http"]) link = [@"https://" stringByAppendingString:link];
    NSString *low = link.lowercaseString;
    BOOL shortLink = [low containsString:@"/share/"] || [low containsString:@"fb.me/"] || [low containsString:@"fb.watch/"];
    if (!shortLink) { MVKhachOpenInMainFB(link); return; }
    // Link dạng share: FB không mở thẳng được -> hỏi Facebook link thật của bài rồi mới mở
    [MVToast showMessage:@"🔗 Đang mở bài…"];
    NSURL *u = [NSURL URLWithString:link];
    if (!u) return;
    NSMutableURLRequest *rq = [NSMutableURLRequest requestWithURL:u cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:7];
    [rq setValue:@"facebookexternalhit/1.1 (+http://www.facebook.com/externalhit_uatext.php)" forHTTPHeaderField:@"User-Agent"];
    [rq setValue:@"vi-VN,vi;q=0.9" forHTTPHeaderField:@"Accept-Language"];
    [[NSURLSession.sharedSession dataTaskWithRequest:rq completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        NSString *real = KHRealPostURL(r.URL.absoluteString, d);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (real.length) {
                NSString *show = [real stringByReplacingOccurrencesOfString:@"https://" withString:@""];
                [MVToast showMessage:[@"🔗 Mở: " stringByAppendingString:show]];
                MVKhachOpenInMainFB(real);
            } else {
                // chưa lấy được link thật: đưa thẳng link share cho FB chính tự xử lý
                [MVToast showMessage:@"🔗 Mở link share trong FB…"];
                MVKhachOpenInMainFB(link);
            }
        });
    }] resume];
}

// Mess: mở theo link FB đã lưu, ÉP vào Facebook CHÍNH (không để FB clone giành).
// Mẹo: clone giành universal link https (m.me / facebook.com), nhưng app chính giữ scheme fb://.
// Nên đổi link https -> fb://facewebmodal/f?href=<link> để iOS mở bằng FB chính, vào đúng người.
static void KHOpenMess(NSDictionary *c) {
    NSString *link = [c[@"fbLink"] isKindOfClass:NSString.class] ? [c[@"fbLink"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : nil;
    if (!link.length) { KHOpenURL(@"fb-messenger://"); return; }

    NSString *low = link.lowercaseString;
    // Đã là scheme tùy biến (fb://, fb-messenger://) thì mở thẳng — vốn đã vào app chính
    if ([low hasPrefix:@"fb://"]) { MVKhachOpenInMainFB(link); return; }
    if ([low hasPrefix:@"fb-messenger://"]) { KHOpenURL(link); return; }

    if (![low hasPrefix:@"http"]) { link = [@"https://" stringByAppendingString:link]; low = link.lowercaseString; }

    // Mọi link facebook / m.me: mở TRỰC TIẾP trong app Facebook CHÍNH (fb:// -> app chính, clone dùng scheme khác nên không giành).
    BOOL isFB = [low containsString:@"facebook.com"] || [low containsString:@"fb.com"] || [low containsString:@"fb.watch"] || [low containsString:@"m.me/"] || [low containsString:@"messenger.com"];
    if (isFB) {
        // m.me/<tên> -> facebook.com/<tên> để FB chính mở đúng trang cá nhân
        NSString *user = KHMessengerUserFromFB(link);
        NSString *target = link;
        if (!user && ([low containsString:@"m.me/"])) {
            NSString *u2 = [[link componentsSeparatedByString:@"m.me/"].lastObject componentsSeparatedByString:@"?"].firstObject;
            u2 = [u2 stringByReplacingOccurrencesOfString:@"/" withString:@""];
            if (u2.length) user = u2;
        }
        if (user.length) target = [@"https://www.facebook.com/" stringByAppendingString:user];
        NSCharacterSet *safe = [NSCharacterSet alphanumericCharacterSet];
        NSString *enc = [target stringByAddingPercentEncodingWithAllowedCharacters:safe] ?: target;
        MVKhachOpenInMainFB([@"fb://facewebmodal/f?href=" stringByAppendingString:enc]);
        return;
    }
    KHOpenURL(link);
}

// Thư mục ảnh đính kèm của khách. Ưu tiên /var/mobile (SB + app no-sandbox dùng chung);
// nếu app bị chặn ghi thì lùi về thư mục riêng của app để vẫn chụp/xem được.
static NSArray<NSString *> *KHPhotoDirs(void) {
    return @[ @"/var/mobile/Library/CopyHTPN/KhachPhotos",
              [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/KhachPhotos"] ];
}
static NSString *KHPhotoDir(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *d in KHPhotoDirs()) {
        [fm createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];
        if ([fm isWritableFileAtPath:d]) return d;
    }
    NSString *d = KHPhotoDirs().lastObject;
    [fm createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];
    return d;
}
static NSString *KHPhotoPath(NSString *name) {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *d in KHPhotoDirs()) {   // đọc: tìm ở mọi chỗ có thể đã lưu
        NSString *q = [d stringByAppendingPathComponent:name];
        if ([fm fileExistsAtPath:q]) return q;
    }
    return [KHPhotoDir() stringByAppendingPathComponent:name];   // chưa có: trả chỗ ghi được
}

@implementation MVKhach

+ (void)setBook:(id)raw {
    NSMutableDictionary *old = [NSMutableDictionary dictionary];   // giữ nguyên đối tượng cũ (màn hình đang mở vẫn trỏ đúng)
    for (NSMutableDictionary *d in gBook) if (d[@"id"]) old[d[@"id"]] = d;
    NSMutableArray *b = [NSMutableArray array];
    if ([raw isKindOfClass:NSArray.class])
        for (NSDictionary *d in raw) {
            if (![d isKindOfClass:NSDictionary.class]) continue;
            NSMutableDictionary *m = [d mutableCopy];
            m[@"sent"] = [([d[@"sent"] isKindOfClass:NSDictionary.class] ? d[@"sent"] : @{}) mutableCopy];
            m[@"views"] = [([d[@"views"] isKindOfClass:NSArray.class] ? d[@"views"] : @[]) mutableCopy];
            if (![m[@"areas"] isKindOfClass:NSArray.class]) m[@"areas"] = @[];
            if (!m[@"id"]) m[@"id"] = NSUUID.UUID.UUIDString;
            NSMutableDictionary *keep = old[m[@"id"]];
            if (keep) { if (keep != (id)d) [keep setDictionary:m]; m = keep; }
            [b addObject:m];
        }
    gBook = b;
}

+ (NSArray<NSMutableDictionary *> *)book {
    if (!gBook) {   // trong app: đọc settings.plist (SpringBoard ghi khi mở bảng)
        NSString *p = [MVClientHome() stringByAppendingPathComponent:@"tmp/" kMVClientDirName "/settings.plist"];
        [self setBook:[NSDictionary dictionaryWithContentsOfFile:p][@"allPrefs"][@"khachBook"]];
    }
    return gBook;
}

+ (void)saveBook:(NSArray<NSDictionary *> *)book {
    if (book != gBook) [self setBook:book];
    NSMutableArray *plain = [NSMutableArray array];
    for (NSDictionary *d in gBook) [plain addObject:[d copy]];
    [[MVStore shared] setSharedPref:@"khachBook" value:plain];
}

+ (UIViewController *)appHome {
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[MVKhachController new]];
    nav.navigationBar.prefersLargeTitles = NO;
    return nav;
}

+ (NSDictionary *)summary {
    NSInteger a = 0, p = 0, d = 0, v = 0;
    NSTimeInterval now = KHNow();
    for (NSDictionary *c in [self book]) {
        NSInteger st = [c[@"status"] integerValue];
        if (st == 0) a++; else if (st == 1) p++; else d++;
        for (NSDictionary *x in c[@"views"]) if ([x[@"t"] doubleValue] > now - 3600) v++;
    }
    return @{ @"active": @(a), @"paused": @(p), @"done": @(d), @"views": @(v), @"listings": @(KHListings().count) };
}

+ (NSDictionary *)parseNeed:(NSString *)chat {
    NSMutableDictionary *n = [NSMutableDictionary dictionary];
    NSString *f = KHFold(chat);
    // giá: "12-18tr", "tầm 15tr", "dưới 20 triệu", "15tr"
    NSRegularExpression *rng = [NSRegularExpression regularExpressionWithPattern:@"(\\d+(?:[.,]\\d+)?)\\s*(?:tr|trieu)?\\s*(?:-|–|den|toi)\\s*(\\d+(?:[.,]\\d+)?)\\s*(?:tr|trieu|cu)" options:0 error:nil];
    NSTextCheckingResult *m = [rng firstMatchInString:f options:0 range:NSMakeRange(0, f.length)];
    if (m) { n[@"pmin"] = @(KHNum([f substringWithRange:[m rangeAtIndex:1]])); n[@"pmax"] = @(KHNum([f substringWithRange:[m rangeAtIndex:2]])); }
    else {
        double p = KHPrice(f);
        if (p > 0) {
            if ([f containsString:@"duoi"] || [f containsString:@"toi da"] || [f containsString:@"khong qua"]) n[@"pmax"] = @(p);
            else if ([f containsString:@"tren"] || [f containsString:@"tu "]) n[@"pmin"] = @(p);
            else { n[@"pmin"] = @(MAX(p - 2, 0)); n[@"pmax"] = @(p + 2); }    // "tầm 15tr" -> 13–17
        }
    }
    double a = KHArea(f); if (a > 0) n[@"m2"] = @(a);
    double fl = KHFloors(f); if (fl > 0) n[@"floors"] = @(fl);
    NSString *ty = KHTypeFromText(f); if (ty.length) n[@"type"] = ty;
    if ([f containsString:@"kinh doanh"] || [f containsString:@"mo quan"] || [f containsString:@"spa"] || [f containsString:@"lam van phong"] || [f containsString:@"ban hang"]) n[@"purpose"] = @"Kinh doanh";
    else if ([f containsString:@"sinh vien"] || [f containsString:@"o ghep"] || [f containsString:@"nhom"] || [f containsString:@"may ban"] || [f containsString:@"cong nhan"]) n[@"purpose"] = @"Ở nhóm";
    else if ([f containsString:@"gia dinh"] || [f containsString:@"vo chong"] || [f containsString:@"con nho"] || [f containsString:@"em be"]) n[@"purpose"] = @"Gia đình";
    NSArray *phones = [MVKho phonesInText:chat];
    if (phones.count) n[@"phone"] = phones.firstObject;
    // khu: tên các thư mục căn (bỏ tiền tố NC/CC/KĐT) có trong đoạn chat
    NSMutableOrderedSet *areas = [NSMutableOrderedSet orderedSet];
    for (MVFolder *fd in [MVStore shared].folders) {
        NSString *core = KHShortFolder(fd.name);
        for (NSString *p in @[ @"KĐT - ", @"KĐT " ]) if ([core hasPrefix:p]) core = [core substringFromIndex:p.length];
        NSString *cf = KHFold(core);
        if (cf.length >= 4 && ![cf containsString:@"khach"] && [f containsString:cf]) [areas addObject:core];
    }
    if (areas.count) n[@"areas"] = areas.array;
    NSString *note = [chat stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (note.length > 160) note = [[note substringToIndex:158] stringByAppendingString:@"…"];
    n[@"note"] = note;
    return n;
}

@end

#pragma mark - Giao diện: thẻ, nhãn, ảnh

static UIColor *KHCardBG(void) { return UIColor.secondarySystemGroupedBackgroundColor; }
static UIColor *KHGreen(void) { return [UIColor colorWithRed:0.25 green:0.85 blue:0.55 alpha:1]; }

// nhãn: @[chữ, màu chữ, màu nền]
static NSArray *KHPill(NSString *t, UIColor *fg) { return @[ t ?: @"", fg, [fg colorWithAlphaComponent:0.16] ]; }

static NSArray<NSArray *> *KHReasonPills(NSArray *why) {
    NSMutableArray *o = [NSMutableArray array];
    NSArray *marks = @[ @"✓ ", @"~ ", @"✗ " ];
    NSArray *cols = @[ KHGreen(), UIColor.systemOrangeColor, UIColor.systemRedColor ];
    for (NSArray *r in why) { NSInteger k = [r[0] integerValue]; [o addObject:KHPill([marks[k] stringByAppendingString:r[1]], cols[k])]; }
    return o;
}

static NSString *KHPurposeIcon(NSString *p) { return [p isEqualToString:@"Kinh doanh"] ? @"🏪" : [p isEqualToString:@"Ở nhóm"] ? @"👥" : @"🏠"; }

static NSArray<NSArray *> *KHCustomerPills(NSDictionary *c) {
    NSMutableArray *o = [NSMutableArray array];
    for (NSString *a in c[@"areas"]) [o addObject:KHPill(a, UIColor.systemIndigoColor)];
    NSString *p = c[@"purpose"];
    if ([p length]) {
        NSString *t = [NSString stringWithFormat:@"%@ %@%@", KHPurposeIcon(p), p, [c[@"pnote"] length] ? [@": " stringByAppendingString:c[@"pnote"]] : @""];
        UIColor *col = [p isEqualToString:@"Kinh doanh"] ? UIColor.systemOrangeColor : [p isEqualToString:@"Ở nhóm"] ? UIColor.systemYellowColor : KHGreen();
        [o addObject:KHPill(t, col)];
    }
    return o;
}

// Xếp các view (đã có kích thước) thành dòng, tự xuống dòng; trả về chiều cao
static CGFloat KHFlow(NSArray<UIView *> *views, CGFloat x0, CGFloat y0, CGFloat maxW, CGFloat gap) {
    CGFloat x = x0, y = y0, lineH = 0;
    for (UIView *v in views) {
        CGSize sz = v.bounds.size;
        if (x > x0 && x + sz.width > x0 + maxW) { x = x0; y += lineH + gap; lineH = 0; }
        v.frame = CGRectMake(x, y, MIN(sz.width, maxW), sz.height);
        x += sz.width + gap; lineH = MAX(lineH, sz.height);
    }
    return views.count ? y + lineH - y0 : 0;
}

static NSArray<UIView *> *KHPillViews(NSArray<NSArray *> *pills, CGFloat font) {
    NSMutableArray *o = [NSMutableArray array];
    for (NSArray *p in pills) {
        UILabel *l = [UILabel new];
        l.text = p[0]; l.textColor = p[1]; l.backgroundColor = p[2];
        l.font = [UIFont systemFontOfSize:font weight:UIFontWeightSemibold];
        l.textAlignment = NSTextAlignmentCenter; l.layer.cornerRadius = 7; l.clipsToBounds = YES;
        CGSize sz = [l.text sizeWithAttributes:@{ NSFontAttributeName: l.font }];
        l.bounds = CGRectMake(0, 0, ceil(sz.width) + 14, ceil(sz.height) + 6);
        [o addObject:l];
    }
    return o;
}

static CGFloat KHTextH(NSString *t, UIFont *f, CGFloat w) {
    if (!t.length) return 0;
    return ceil([t boundingRectWithSize:CGSizeMake(w, CGFLOAT_MAX) options:NSStringDrawingUsesLineFragmentOrigin attributes:@{ NSFontAttributeName: f } context:nil].size.height);
}

static UILabel *KHLabel(UIView *in, NSString *t, UIFont *f, UIColor *c, CGRect r) {
    UILabel *l = [[UILabel alloc] initWithFrame:r];
    l.text = t; l.font = f; l.textColor = c; l.numberOfLines = 0;
    [in addSubview:l];
    return l;
}

// Ảnh nhỏ của tin: trong app lấy ảnh nhỏ có sẵn, ở SpringBoard lấy ảnh thu nhỏ
static NSCache *KHThumbCache(void) { static NSCache *c; static dispatch_once_t o; dispatch_once(&o, ^{ c = [NSCache new]; c.countLimit = 300; }); return c; }
static void KHLoadThumb(MVItem *item, NSUInteger k, UIImageView *iv) {
    NSString *key = [NSString stringWithFormat:@"%@-%lu", item.uid, (unsigned long)k];
    iv.accessibilityIdentifier = key;
    UIImage *c = [KHThumbCache() objectForKey:key];
    if (c) { iv.image = c; return; }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *im = nil;
        if ([MVStore shared].isClient) im = [item imageAtIndex:k];
        else { NSString *p = [[MVStore shared] thumbnailPathForItem:item index:k]; im = p ? [UIImage imageWithContentsOfFile:p] : nil; }
        if (!im) return;
        CGFloat side = 240, sc = MAX(side / MAX(im.size.width, 1), side / MAX(im.size.height, 1));
        if (sc < 1) {
            CGSize sz = CGSizeMake(im.size.width * sc, im.size.height * sc);
            UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat]; f.scale = 1; f.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
            im = [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:f] imageWithActions:^(__unused UIGraphicsImageRendererContext *x) { [im drawInRect:CGRectMake(0, 0, sz.width, sz.height)]; }];
        }
        [KHThumbCache() setObject:im forKey:key];
        dispatch_async(dispatch_get_main_queue(), ^{ if ([iv.accessibilityIdentifier isEqualToString:key]) iv.image = im; });
    });
}

#pragma mark - Xem ảnh lớn

@interface KHViewer : UIViewController <UIScrollViewDelegate>
@property (nonatomic, strong) MVItem *item;
@property (nonatomic) NSUInteger start;
@property (nonatomic, copy) NSString *caption;
@end

@implementation KHViewer {
    UIScrollView *_sv;
    UILabel *_lb;
    NSMutableArray<UIImageView *> *_ivs;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;
    _sv = [UIScrollView new];
    _sv.pagingEnabled = YES; _sv.delegate = self; _sv.showsHorizontalScrollIndicator = NO;
    [self.view addSubview:_sv];
    _ivs = [NSMutableArray array];
    for (NSUInteger k = 0; k < self.item.imageCount; k++) {
        UIImageView *iv = [UIImageView new];
        iv.contentMode = UIViewContentModeScaleAspectFit;
        [_sv addSubview:iv]; [_ivs addObject:iv];
        KHLoadThumb(self.item, k, iv);
    }
    _lb = [UILabel new];
    _lb.textColor = UIColor.whiteColor; _lb.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium]; _lb.textAlignment = NSTextAlignmentCenter;
    _lb.numberOfLines = 2;
    [self.view addSubview:_lb];
    UIButton *x = [UIButton buttonWithType:UIButtonTypeSystem];
    [x setTitle:@"Đóng" forState:UIControlStateNormal];
    [x setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    x.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    x.frame = CGRectMake(0, 0, 70, 44); x.tag = 9;
    [x addTarget:self action:@selector(_close) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:x];
    [[MVStore shared] requestFullImagesForItem:self.item];
    [self _loadFull:0];
}
- (void)_close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIEdgeInsets in = self.view.safeAreaInsets;
    CGRect b = self.view.bounds;
    [self.view viewWithTag:9].frame = CGRectMake(b.size.width - 80, in.top + 4, 70, 44);
    _lb.frame = CGRectMake(16, b.size.height - in.bottom - 54, b.size.width - 32, 44);
    _sv.frame = CGRectMake(0, in.top + 50, b.size.width, b.size.height - in.top - in.bottom - 110);
    CGFloat W = _sv.bounds.size.width, H = _sv.bounds.size.height;
    for (NSUInteger k = 0; k < _ivs.count; k++) _ivs[k].frame = CGRectMake(k * W + 4, 0, W - 8, H);
    _sv.contentSize = CGSizeMake(W * _ivs.count, H);
    if (self.start) { _sv.contentOffset = CGPointMake(W * self.start, 0); self.start = 0; }
    [self _page];
}
- (void)scrollViewDidScroll:(UIScrollView *)s { [self _page]; }
- (void)_page {
    NSUInteger k = (NSUInteger)round(_sv.contentOffset.x / MAX(_sv.bounds.size.width, 1));
    _lb.text = [NSString stringWithFormat:@"%lu / %lu  ·  %@", (unsigned long)MIN(k + 1, _ivs.count), (unsigned long)_ivs.count, self.caption ?: @""];
}
// ảnh gốc: trong app chờ SpringBoard gửi bản lớn
- (void)_loadFull:(int)tries {
    BOOL all = YES;
    for (NSUInteger k = 0; k < _ivs.count; k++) {
        if (_ivs[k].tag) continue;
        UIImage *im = [[MVStore shared] fullImageForItem:self.item index:k];
        if (im) { _ivs[k].image = im; _ivs[k].tag = 1; } else all = NO;
    }
    if (all || tries > 60 || (!self.view.window && tries > 2)) return;
    __weak typeof(self) ws = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [ws _loadFull:tries + 1]; });
}
@end

static void KHShowPhotos(UIViewController *from, MVItem *item, NSUInteger k, NSString *caption) {
    if (!item.imageCount) return;
    KHViewer *v = [KHViewer new];
    v.item = item; v.start = MIN(k, item.imageCount - 1); v.caption = caption;
    v.modalPresentationStyle = UIModalPresentationFullScreen;
    [from presentViewController:v animated:YES completion:nil];
}

static NSInteger KHPhotoMode(void) { return [NSUserDefaults.standardUserDefaults integerForKey:@"KHPhotoMode"]; }   // 0 dải ngang, 1 bìa + lưới

#pragma mark - Ô thẻ căn hợp

@interface KHMatchCell : UITableViewCell
@property (nonatomic, copy) void (^onPhoto)(NSUInteger k);
@property (nonatomic, copy) void (^onCheck)(void);
@property (nonatomic, copy) void (^onMsg)(void);
@property (nonatomic, copy) void (^onView)(void);
+ (CGFloat)heightFor:(NSDictionary *)m width:(CGFloat)w;
- (void)configure:(NSDictionary *)m order:(NSInteger)order sent:(NSNumber *)sent;
@end

@implementation KHMatchCell {
    UIView *_card;
}
static MVItem *KHPhotoItem(NSDictionary *L) { return L[@"img"] ?: (((MVItem *)L[@"text"]).imageCount ? L[@"text"] : nil); }
static UIFont *KHTitleFont(void) { return [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold]; }

+ (CGFloat)_build:(NSDictionary *)m width:(CGFloat)w into:(UIView *)card cell:(KHMatchCell *)cell order:(NSInteger)order sent:(NSNumber *)sent {
    NSDictionary *L = m[@"L"];
    CGFloat cw = w - 24, pad = 12, iw = cw - 2 * pad;
    CGFloat y = pad;
    NSString *pct = [NSString stringWithFormat:@"%@%%", m[@"score"]];
    UIFont *pf = [UIFont systemFontOfSize:19 weight:UIFontWeightBold];
    CGFloat pw = ceil([pct sizeWithAttributes:@{ NSFontAttributeName: pf }].width) + 4;
    CGFloat th = KHTextH(L[@"title"], KHTitleFont(), iw - pw - 8);
    if (card) {
        KHLabel(card, L[@"title"], KHTitleFont(), UIColor.labelColor, CGRectMake(pad, y, iw - pw - 8, th));
        UILabel *p = KHLabel(card, pct, pf, [m[@"score"] integerValue] >= 85 ? KHGreen() : UIColor.systemOrangeColor, CGRectMake(cw - pad - pw, y - 2, pw, 24));
        p.textAlignment = NSTextAlignmentRight;
    }
    y += MAX(th, 22) + 4;
    NSString *sub = KHListingLine(L);
    if (card) KHLabel(card, sub, [UIFont systemFontOfSize:12], UIColor.secondaryLabelColor, CGRectMake(pad, y, iw, 16));
    y += 20;
    NSMutableArray *pills = [KHReasonPills(m[@"reasons"]) mutableCopy];
    if (sent) [pills addObject:KHPill([@"📤 đã gửi " stringByAppendingString:KHDate(sent.doubleValue, @"dd/MM")], UIColor.systemBlueColor)];
    NSArray *pv = KHPillViews(pills, 11);
    if (card) for (UIView *v in pv) [card addSubview:v];
    y += KHFlow(pv, pad, y, iw, 5) + 8;
    // ảnh
    MVItem *photo = KHPhotoItem(L);
    NSUInteger n = photo.imageCount;
    if (n) {
        BOOL client = [MVStore shared].isClient;
        NSUInteger avail = client ? MIN(n, (NSUInteger)4) : n;   // trong app chỉ có sẵn 4 ảnh nhỏ đầu
        if (KHPhotoMode() == 0) {
            if (card) {
                UIScrollView *sv = [[UIScrollView alloc] initWithFrame:CGRectMake(pad, y, iw, 78)];
                sv.showsHorizontalScrollIndicator = NO;
                CGFloat x = 0;
                NSUInteger show = MIN(avail, (NSUInteger)12);
                for (NSUInteger k = 0; k < show; k++) {
                    UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(x, 0, 78, 78)];
                    iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; iv.layer.cornerRadius = 9;
                    iv.backgroundColor = UIColor.tertiarySystemFillColor; iv.userInteractionEnabled = YES; iv.tag = (NSInteger)k;
                    [iv addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:cell action:@selector(_tapPhoto:)]];
                    KHLoadThumb(photo, k, iv);
                    if (k == show - 1 && n > show) {
                        UILabel *more = [[UILabel alloc] initWithFrame:iv.bounds];
                        more.text = [NSString stringWithFormat:@"+%lu", (unsigned long)(n - show)];
                        more.textColor = UIColor.whiteColor; more.font = [UIFont systemFontOfSize:18 weight:UIFontWeightBold];
                        more.textAlignment = NSTextAlignmentCenter; more.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5];
                        [iv addSubview:more];
                    }
                    [sv addSubview:iv];
                    x += 83;
                }
                sv.contentSize = CGSizeMake(x - 5, 78);
                [card addSubview:sv];
            }
            y += 78 + 8;
        } else {
            CGFloat bigH = round(iw * 0.56);
            if (card) {
                UIImageView *big = [[UIImageView alloc] initWithFrame:CGRectMake(pad, y, iw, bigH)];
                big.contentMode = UIViewContentModeScaleAspectFill; big.clipsToBounds = YES; big.layer.cornerRadius = 12;
                big.backgroundColor = UIColor.tertiarySystemFillColor; big.userInteractionEnabled = YES; big.tag = 0;
                [big addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:cell action:@selector(_tapPhoto:)]];
                KHLoadThumb(photo, 0, big);
                UILabel *cnt = [UILabel new];
                cnt.text = [NSString stringWithFormat:@" %lu ảnh ", (unsigned long)n];
                cnt.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold]; cnt.textColor = UIColor.whiteColor;
                cnt.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55]; cnt.layer.cornerRadius = 6; cnt.clipsToBounds = YES;
                [cnt sizeToFit];
                cnt.frame = CGRectMake(iw - cnt.bounds.size.width - 8, bigH - 26, cnt.bounds.size.width, 18);
                [big addSubview:cnt];
                [card addSubview:big];
            }
            y += bigH + 5;
            if (n > 1) {
                CGFloat gw = (iw - 15) / 4;
                if (card) for (NSUInteger k = 1; k <= 4 && k < n; k++) {
                    UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(pad + (k - 1) * (gw + 5), y, gw, 60)];
                    iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; iv.layer.cornerRadius = 8;
                    iv.backgroundColor = UIColor.tertiarySystemFillColor; iv.userInteractionEnabled = YES; iv.tag = (NSInteger)k;
                    [iv addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:cell action:@selector(_tapPhoto:)]];
                    if (k < avail) KHLoadThumb(photo, k, iv);
                    if (k == 4 && n > 5) {
                        UILabel *more = [[UILabel alloc] initWithFrame:iv.bounds];
                        more.text = [NSString stringWithFormat:@"+%lu", (unsigned long)(n - 5)];
                        more.textColor = UIColor.whiteColor; more.font = [UIFont systemFontOfSize:17 weight:UIFontWeightBold];
                        more.textAlignment = NSTextAlignmentCenter; more.backgroundColor = [UIColor colorWithWhite:0 alpha:0.5];
                        [iv addSubview:more];
                    }
                    [card addSubview:iv];
                }
                y += 60 + 8;
            } else y += 3;
        }
    }
    // hàng dưới: tin mẫu · hẹn xem · ô tích
    if (card) {
        UIButton *(^btn)(NSString *, CGFloat, SEL) = ^UIButton *(NSString *t, CGFloat x, SEL sel) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
            [b setTitle:t forState:UIControlStateNormal];
            b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
            b.backgroundColor = UIColor.tertiarySystemFillColor; b.layer.cornerRadius = 9;
            b.frame = CGRectMake(x, y, 104, 32);
            [b addTarget:cell action:sel forControlEvents:UIControlEventTouchUpInside];
            [card addSubview:b];
            return b;
        };
        btn(@"💬 Tin mẫu", pad, @selector(_msg));
        btn(@"📅 Hẹn xem", pad + 112, @selector(_view));
        UIButton *chk = [UIButton buttonWithType:UIButtonTypeCustom];
        chk.frame = CGRectMake(cw - pad - 34, y, 34, 34);
        chk.layer.cornerRadius = 17;
        if (order >= 0) {
            chk.backgroundColor = UIColor.systemBlueColor;
            [chk setTitle:[NSString stringWithFormat:@"%ld", (long)order + 1] forState:UIControlStateNormal];
            chk.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
        } else { chk.layer.borderWidth = 2; chk.layer.borderColor = UIColor.tertiaryLabelColor.CGColor; }
        [chk addTarget:cell action:@selector(_check) forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:chk];
        card.layer.borderColor = (order >= 0 ? KHGreen() : UIColor.separatorColor).CGColor;
        card.layer.borderWidth = order >= 0 ? 1.5 : 0.5;
    }
    y += 34 + pad;
    if (card) card.frame = CGRectMake(12, 5, cw, y);
    return y + 10;
}
+ (CGFloat)heightFor:(NSDictionary *)m width:(CGFloat)w { return [self _build:m width:w into:nil cell:nil order:-1 sent:nil]; }
- (instancetype)initWithStyle:(UITableViewCellStyle)s reuseIdentifier:(NSString *)r {
    if ((self = [super initWithStyle:s reuseIdentifier:r])) {
        self.backgroundColor = UIColor.clearColor; self.selectionStyle = UITableViewCellSelectionStyleNone;
        _card = [UIView new]; _card.backgroundColor = KHCardBG(); _card.layer.cornerRadius = 16;
        [self.contentView addSubview:_card];
    }
    return self;
}
- (void)configure:(NSDictionary *)m order:(NSInteger)order sent:(NSNumber *)sent {
    for (UIView *v in _card.subviews.copy) [v removeFromSuperview];
    [KHMatchCell _build:m width:self.bounds.size.width ?: UIScreen.mainScreen.bounds.size.width into:_card cell:self order:order sent:sent];
}
- (void)_tapPhoto:(UITapGestureRecognizer *)g { if (self.onPhoto) self.onPhoto((NSUInteger)g.view.tag); }
- (void)_check { if (self.onCheck) self.onCheck(); }
- (void)_msg { if (self.onMsg) self.onMsg(); }
- (void)_view { if (self.onView) self.onView(); }
@end

#pragma mark - Ô thẻ khách / thông báo

@interface KHCustomerCell : UITableViewCell
+ (CGFloat)heightFor:(NSDictionary *)c width:(CGFloat)w;
- (void)configure:(NSDictionary *)c count:(NSUInteger)n;
@end

static NSMutableSet<NSString *> *KHOpenNotes(void) { static NSMutableSet *s; static dispatch_once_t o; dispatch_once(&o, ^{ s = [NSMutableSet set]; }); return s; }
static NSString *KHCardText(NSDictionary *c) {
    NSString *t = [c[@"postText"] isKindOfClass:NSString.class] && [c[@"postText"] length] ? c[@"postText"] : ([c[@"note"] isKindOfClass:NSString.class] ? c[@"note"] : nil);
    t = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return t.length ? [@"📝 " stringByAppendingString:t] : nil;
}
static NSString *KHAgoShort(NSDictionary *c) {
    double t = [c[@"created"] doubleValue];
    if (t <= 0) return nil;
    double s = MAX(KHNow() - t, 0);
    if (s < 3600) return [NSString stringWithFormat:@"%.0f phút", MAX(1, floor(s / 60))];
    if (s < 86400) return [NSString stringWithFormat:@"%.0f giờ", floor(s / 3600)];
    return [NSString stringWithFormat:@"%.0f ngày", floor(s / 86400)];
}

@implementation KHCustomerCell {
    UIView *_card;
    NSDictionary *_cust;
}
+ (UIImage *)avatar:(NSString *)name size:(CGFloat)d {
    NSString *ini = @"?";
    for (NSString *w in [name componentsSeparatedByString:@" "].reverseObjectEnumerator) if (w.length) { ini = [w substringToIndex:1].uppercaseString; break; }
    NSArray *cols = @[ UIColor.systemOrangeColor, UIColor.systemTealColor, UIColor.systemPinkColor, UIColor.systemIndigoColor, UIColor.systemGreenColor, UIColor.systemPurpleColor ];
    UIColor *bg = cols[(NSUInteger)labs((long)name.hash) % cols.count];
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(d, d)] imageWithActions:^(__unused UIGraphicsImageRendererContext *x) {
        [bg setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, d, d)] fill];
        NSDictionary *at = @{ NSFontAttributeName: [UIFont systemFontOfSize:d * 0.42 weight:UIFontWeightBold], NSForegroundColorAttributeName: UIColor.whiteColor };
        CGSize sz = [ini sizeWithAttributes:at];
        [ini drawAtPoint:CGPointMake((d - sz.width) / 2, (d - sz.height) / 2) withAttributes:at];
    }];
}
// thẻ gọn: avatar nhỏ · tên + nguồn · nhu cầu · 📝 nội dung (3 dòng, chạm xem hết) · nhãn · nút nhỏ Mess / Zalo / Gọi / Bài FB
+ (CGFloat)_build:(NSDictionary *)c width:(CGFloat)w into:(UIView *)card count:(NSUInteger)n {
    CGFloat cw = w - 24, pad = 11, av = 38, x0 = pad + av + 9, iw = cw - x0 - 58, fw = cw - 2 * pad;
    CGFloat y = pad;
    NSString *name = [c[@"name"] length] ? c[@"name"] : @"Khách";
    NSInteger src = MIN(MAX([c[@"src"] integerValue], 0), 2);
    if (card) {
        UIImageView *a = [[UIImageView alloc] initWithFrame:CGRectMake(pad, pad, av, av)];
        a.image = [self avatar:name size:av];
        [card addSubview:a];
        NSMutableAttributedString *t = [[NSMutableAttributedString alloc] initWithString:name attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:15 weight:UIFontWeightBold] }];
        UIColor *sc = @[ UIColor.systemBlueColor, UIColor.systemPurpleColor, UIColor.systemGreenColor ][src];
        [t appendAttributedString:[[NSAttributedString alloc] initWithString:[@"  " stringByAppendingString:KHSrcNames()[src]]
            attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:11 weight:UIFontWeightBold], NSForegroundColorAttributeName: sc }]];
        if (KHReminder(c)) [t appendAttributedString:[[NSAttributedString alloc] initWithString:@"  🔴"]];
        UILabel *l = KHLabel(card, nil, nil, nil, CGRectMake(x0, y, iw, 19));
        l.attributedText = t; l.numberOfLines = 1;
        UILabel *num = KHLabel(card, [NSString stringWithFormat:@"%lu", (unsigned long)n], [UIFont systemFontOfSize:20 weight:UIFontWeightBold], n ? KHGreen() : UIColor.tertiaryLabelColor, CGRectMake(cw - 58 - 4, pad, 58, 22));
        num.textAlignment = NSTextAlignmentCenter;
        UILabel *cap = KHLabel(card, @"căn hợp", [UIFont systemFontOfSize:10], UIColor.secondaryLabelColor, CGRectMake(cw - 58 - 4, pad + 22, 58, 12));
        cap.textAlignment = NSTextAlignmentCenter;
    }
    y += 20;
    NSString *need = KHNeedLine(c);
    UIFont *nf = [UIFont systemFontOfSize:12.5];
    CGFloat nh = need.length ? MIN(KHTextH(need, nf, iw), ceil(nf.lineHeight) * 2 + 1) : 0;
    if (card && nh) { UILabel *nl = KHLabel(card, need, nf, UIColor.secondaryLabelColor, CGRectMake(x0, y, iw, nh)); nl.numberOfLines = 2; }
    y += nh ? nh + 2 : 0;
    y = MAX(y, pad + av) + 6;
    NSString *txt = KHCardText(c);
    if (txt) {
        UIFont *tf = [UIFont systemFontOfSize:13];
        BOOL open = c[@"id"] && [KHOpenNotes() containsObject:c[@"id"]];
        CGFloat full = KHTextH(txt, tf, fw), three = ceil(tf.lineHeight) * 3 + 2;
        CGFloat th = open ? full : MIN(full, three);
        if (card) {
            UILabel *tl = KHLabel(card, txt, tf, [UIColor colorWithWhite:0.86 alpha:1], CGRectMake(pad, y, fw, th));
            tl.numberOfLines = open ? 0 : 3; tl.lineBreakMode = NSLineBreakByTruncatingTail;
            tl.tag = 777;
        }
        y += th + 6;
    }
    NSMutableArray *pills = [KHCustomerPills(c) mutableCopy];
    NSString *rem = KHReminder(c);
    if (rem) [pills addObject:KHPill(rem, UIColor.systemRedColor)];
    NSString *ago = KHAgoShort(c);
    if (ago) [pills addObject:KHPill([@"🕒 " stringByAppendingString:ago], UIColor.systemGrayColor)];
    if (pills.count) {
        NSArray *pv = KHPillViews(pills, 10.5);
        if (card) for (UIView *v in pv) [card addSubview:v];
        y += KHFlow(pv, pad, y, fw, 5) + 6;
    }
    y += 26 + pad;                       // hàng nút nhỏ
    if (card) card.frame = CGRectMake(12, 4, cw, y);
    return y + 8;
}
+ (CGFloat)heightFor:(NSDictionary *)c width:(CGFloat)w { return [self _build:c width:w into:nil count:0]; }
- (instancetype)initWithStyle:(UITableViewCellStyle)s reuseIdentifier:(NSString *)r {
    if ((self = [super initWithStyle:s reuseIdentifier:r])) {
        self.backgroundColor = UIColor.clearColor;
        UIView *sel = [UIView new]; sel.backgroundColor = UIColor.clearColor; self.selectedBackgroundView = sel;
        _card = [UIView new]; _card.backgroundColor = KHCardBG(); _card.layer.cornerRadius = 14;
        _card.layer.borderWidth = 0.5; _card.layer.borderColor = UIColor.separatorColor.CGColor;
        [self.contentView addSubview:_card];
    }
    return self;
}
- (void)configure:(NSDictionary *)c count:(NSUInteger)n {
    _cust = c;
    for (UIView *v in _card.subviews.copy) [v removeFromSuperview];
    CGFloat w = self.bounds.size.width ?: UIScreen.mainScreen.bounds.size.width;
    [KHCustomerCell _build:c width:w into:_card count:n];
    UIView *tl = [_card viewWithTag:777];   // chạm nội dung: xem hết / thu gọn
    if (tl) { tl.userInteractionEnabled = YES; [tl addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_toggleText)]]; }
    // nút nhỏ 1 hàng: Mess · Zalo · Gọi · Bài FB (ẩn nút không dùng được)
    CGFloat pad = 11, cw = _card.bounds.size.width, iw = cw - 2 * pad, by = _card.bounds.size.height - 26 - pad;
    BOOL phone = [c[@"phone"] isKindOfClass:NSString.class] && [c[@"phone"] length];
    BOOL post = [c[@"postLink"] isKindOfClass:NSString.class] && [c[@"postLink"] length];
    NSArray *defs = @[ @[ @0, @" Mess", @"ellipsis.bubble.fill", UIColor.systemPurpleColor, @YES ], @[ @1, @" Zalo", @"message.fill", UIColor.systemBlueColor, @(phone) ],
                       @[ @2, @" Gọi", @"phone.fill", [UIColor colorWithRed:0.18 green:0.64 blue:0.42 alpha:1], @(phone) ], @[ @3, @" Bài FB", @"link", UIColor.systemOrangeColor, @(post) ] ];
    NSMutableArray *show = [NSMutableArray array];
    for (NSArray *d in defs) if ([d[4] boolValue]) [show addObject:d];
    CGFloat bw = (iw - 6 * (show.count - 1)) / MAX(show.count, 1);
    CGFloat bx = pad;
    for (NSArray *d in show) {
        UIColor *col = d[3];
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.tag = [d[0] integerValue];
        [b setTitle:d[1] forState:UIControlStateNormal];
        [b setImage:[UIImage systemImageNamed:d[2] withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:10.5 weight:UIImageSymbolWeightBold]] forState:UIControlStateNormal];
        [b setTitleColor:col forState:UIControlStateNormal];
        b.tintColor = col;
        b.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
        b.backgroundColor = [col colorWithAlphaComponent:0.13];
        b.layer.cornerRadius = 7; b.layer.borderWidth = 1; b.layer.borderColor = [col colorWithAlphaComponent:0.45].CGColor;
        b.frame = CGRectMake(bx, by, bw, 26);
        [b addTarget:self action:@selector(_linkTap:) forControlEvents:UIControlEventTouchUpInside];
        [_card addSubview:b];
        bx += bw + 6;
    }
}
- (void)_toggleText {
    NSString *cid = _cust[@"id"];
    if (!cid) return;
    if ([KHOpenNotes() containsObject:cid]) [KHOpenNotes() removeObject:cid]; else [KHOpenNotes() addObject:cid];
    [[UISelectionFeedbackGenerator new] selectionChanged];
    UIView *v = self.superview;
    while (v && ![v isKindOfClass:UITableView.class]) v = v.superview;
    UITableView *tv = (UITableView *)v;
    NSIndexPath *ip = [tv indexPathForCell:self];
    if (ip) [tv reloadRowsAtIndexPaths:@[ ip ] withRowAnimation:UITableViewRowAnimationFade];
}
- (void)_linkTap:(UIButton *)b {
    [[UIImpactFeedbackGenerator new] impactOccurred];
    NSString *phone = [_cust[@"phone"] isKindOfClass:NSString.class] ? _cust[@"phone"] : nil;
    if (b.tag == 0) { KHOpenMess(_cust); return; }
    if (b.tag == 3) { KHOpenPost(_cust[@"postLink"]); return; }
    if (!phone.length) { KHToast(@"Khách chưa có SĐT — thêm số ở nút Sửa"); return; }
    if (b.tag == 1) [MVKho zalo:phone];
    else [MVKho call:phone];
}
@end

// Thông báo màu (🔔 vàng, 📅 xanh, ⏰ đỏ)
static UITableViewCell *KHAlertCell(NSDictionary *a, CGFloat w) {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.backgroundColor = UIColor.clearColor;
    UIView *sel = [UIView new]; c.selectedBackgroundView = sel;
    UIColor *col = [a[@"icon"] isEqualToString:@"🔔"] ? UIColor.systemYellowColor : [a[@"icon"] isEqualToString:@"📅"] ? UIColor.systemBlueColor : UIColor.systemRedColor;
    NSString *t = [NSString stringWithFormat:@"%@%@", [a[@"icon"] length] ? [a[@"icon"] stringByAppendingString:@" "] : @"", a[@"text"]];
    UIFont *f = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    CGFloat h = KHTextH(t, f, w - 24 - 24 - 20);
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(12, 4, w - 24, h + 20)];
    card.backgroundColor = [col colorWithAlphaComponent:0.16]; card.layer.cornerRadius = 14;
    card.layer.borderWidth = 1; card.layer.borderColor = [col colorWithAlphaComponent:0.5].CGColor;
    KHLabel(card, t, f, [col isEqual:UIColor.systemYellowColor] ? UIColor.labelColor : col, CGRectMake(12, 10, w - 24 - 24 - 20, h));
    UIImageView *chev = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right"]];
    chev.tintColor = UIColor.tertiaryLabelColor; chev.frame = CGRectMake(w - 24 - 24, (h + 20 - 14) / 2, 9, 14);
    [card addSubview:chev];
    [c.contentView addSubview:card];
    return c;
}
static CGFloat KHAlertHeight(NSDictionary *a, CGFloat w) {
    NSString *t = [NSString stringWithFormat:@"%@ %@", a[@"icon"], a[@"text"]];
    return KHTextH(t, [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold], w - 24 - 24 - 20) + 28;
}

// Hàng nút chọn (chip) dùng trong form: chạm để chọn 1 (hoặc bật/tắt khi multi)
@interface KHChips : UIView
@property (nonatomic, copy) NSArray<NSString *> *titles;
@property (nonatomic, strong) NSMutableSet<NSString *> *on;
@property (nonatomic, copy) void (^onTap)(NSString *t);
- (CGFloat)layoutForWidth:(CGFloat)w;
@end
@implementation KHChips
- (CGFloat)layoutForWidth:(CGFloat)w {
    for (UIView *v in self.subviews.copy) [v removeFromSuperview];
    NSMutableArray *bs = [NSMutableArray array];
    for (NSString *t in self.titles) {
        BOOL sel = [self.on containsObject:t];
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:t forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:14 weight:sel ? UIFontWeightSemibold : UIFontWeightRegular];
        [b setTitleColor:sel ? KHGreen() : UIColor.labelColor forState:UIControlStateNormal];
        b.backgroundColor = sel ? [KHGreen() colorWithAlphaComponent:0.16] : UIColor.tertiarySystemFillColor;
        b.layer.cornerRadius = 16; b.layer.borderWidth = sel ? 1 : 0; b.layer.borderColor = KHGreen().CGColor;
        CGSize sz = [t sizeWithAttributes:@{ NSFontAttributeName: b.titleLabel.font }];
        b.bounds = CGRectMake(0, 0, ceil(sz.width) + 24, 32);
        [b addTarget:self action:@selector(_tap:) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:b]; [bs addObject:b];
    }
    return KHFlow(bs, 0, 0, w, 7);
}
- (void)_tap:(UIButton *)b { if (self.onTap) self.onTap([b titleForState:UIControlStateNormal]); }
@end

#pragma mark - Sửa / thêm khách

static NSMutableDictionary *KHNewCustomer(void);

#pragma mark 📒 Lưu bài khách tìm nhà (nội dung + link Facebook)

static BOOL KHIsFBPostLink(NSString *t) {
    NSString *s = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].lowercaseString;
    if (!s.length || s.length > 500 || [s rangeOfCharacterFromSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].location != NSNotFound) return NO;
    if (!([s containsString:@"facebook.com"] || [s containsString:@"fb.com"] || [s containsString:@"fb.me/"] || [s containsString:@"fb.watch"])) return NO;
    for (NSString *k in @[ @"/posts/", @"/permalink", @"story.php", @"/share/", @"/groups/", @"fbid=", @"/p/", @"/videos/", @"/photo" ]) if ([s containsString:k]) return YES;
    return NO;
}

static BOOL KHLooksSeeking(NSString *t) {   // bài khách cần thuê / tìm nhà
    if (t.length < 20 || KHIsFBPostLink(t)) return NO;
    NSString *f = KHFold(t);
    for (NSString *k in @[ @"can thue", @"tim thue", @"muon thue", @"tim nha", @"tim phong", @"tim can", @"can tim", @"can nha", @"can phong", @"can can ho",
                           @"tim chung cu", @"can chung cu", @"can mat bang", @"tim mat bang", @"ai co nha", @"ai co can", @"ai co phong", @"nho moi nguoi", @"inbox giup", @"ib minh" ])
        if ([f containsString:k]) return YES;
    return NO;
}

static NSString *gKHText, *gKHLink;
static CFAbsoluteTime gKHTextAt, gKHLinkAt;
static UIWindow *gKHWin;

static void KHHideBanner(void) {
    UIWindow *w = gKHWin; gKHWin = nil;
    if (!w) return;
    [UIView animateWithDuration:0.2 animations:^{ w.alpha = 0; } completion:^(BOOL f) { w.hidden = YES; }];
}

static void KHSaveFBPost(NSString *text, NSString *link) {
    NSDictionary *need = text.length ? [MVKhach parseNeed:text] : @{};
    NSString *ph0 = [need[@"phone"] isKindOfClass:NSString.class] ? need[@"phone"] : nil;
    for (NSMutableDictionary *c in [MVKhach book]) {     // đã có (cùng link hoặc cùng SĐT): bổ sung vào khách cũ
        BOOL sameLink = link.length && [c[@"postLink"] isKindOfClass:NSString.class] && [c[@"postLink"] isEqualToString:link];
        BOOL samePhone = ph0.length && [c[@"phone"] isKindOfClass:NSString.class] && [c[@"phone"] isEqualToString:ph0];
        if (!sameLink && !samePhone) continue;
        BOOL changed = NO;
        if (link.length && ![c[@"postLink"] length]) { c[@"postLink"] = link; changed = YES; }
        if (text.length && ![c[@"postText"] isEqual:text]) {
            c[@"postText"] = text; changed = YES;
            for (NSString *k in need) if (!c[k] || ([c[k] isKindOfClass:NSArray.class] && ![c[k] count]) || ([c[k] isKindOfClass:NSString.class] && ![c[k] length])) c[k] = need[k];
        }
        if (changed) [MVKhach saveBook:[MVKhach book]];
        [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
        [MVToast showMessage:changed ? [NSString stringWithFormat:@"📒 Đã bổ sung vào khách %@", c[@"name"]] : @"📒 Bài này đã có trong Sổ khách"];
        return;
    }
    NSMutableDictionary *c = KHNewCustomer();
    [c addEntriesFromDictionary:need ?: @{}];
    if (link.length) c[@"postLink"] = link;
    if (text.length) { c[@"postText"] = text; if (![c[@"note"] length]) c[@"note"] = text; }
    c[@"src"] = @1;   // Mess (Facebook)
    NSString *phone = [c[@"phone"] isKindOfClass:NSString.class] ? c[@"phone"] : nil;
    NSDateFormatter *df = [NSDateFormatter new]; df.dateFormat = @"dd/MM HH:mm";
    c[@"name"] = phone.length ? phone : [@"Khách FB " stringByAppendingString:[df stringFromDate:NSDate.date]];
    NSMutableArray *b = [[MVKhach book] mutableCopy] ?: [NSMutableArray array];
    [b insertObject:c atIndex:0];
    [MVKhach saveBook:b];
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    [MVToast showMessage:[NSString stringWithFormat:@"📒 Đã lưu %@ vào Sổ khách", c[@"name"]]];
}

@interface KHFBBanner : NSObject
@end
@implementation KHFBBanner
+ (void)save:(UIButton *)b {
    NSString *t = gKHText, *l = gKHLink;
    gKHText = nil; gKHLink = nil;
    KHHideBanner();
    if (t.length && l.length) KHSaveFBPost(t, l);
}
+ (void)skip:(UIButton *)b { gKHText = nil; gKHLink = nil; KHHideBanner(); }
@end

static void KHShowBanner(NSString *text) {
    KHHideBanner();
    UIWindowScene *scene = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) if ([sc isKindOfClass:UIWindowScene.class]) { scene = (UIWindowScene *)sc; break; }
    CGRect scr = UIScreen.mainScreen.bounds;
    CGFloat w = MIN(scr.size.width - 20, 380), h = 104;
    CGRect fr = CGRectMake((scr.size.width - w) / 2, 54, w, h);
    UIWindow *win = scene ? [[UIWindow alloc] initWithWindowScene:scene] : [[UIWindow alloc] initWithFrame:fr];
    win.frame = fr;
    win.windowLevel = UIWindowLevelStatusBar + 190;
    win.backgroundColor = UIColor.clearColor;
    UIView *card = [[UIView alloc] initWithFrame:win.bounds];
    card.backgroundColor = [UIColor colorWithRed:0.17 green:0.18 blue:0.23 alpha:0.98];
    card.layer.cornerRadius = 16; card.layer.borderWidth = 1;
    card.layer.borderColor = [UIColor colorWithRed:0.22 green:0.54 blue:0.87 alpha:1].CGColor;
    [win addSubview:card];
    NSDictionary *n = [MVKhach parseNeed:text];
    NSMutableArray *got = [NSMutableArray array];
    if ([n[@"phone"] length]) [got addObject:@"SĐT"];
    if ([n[@"areas"] count]) [got addObject:@"khu vực"];
    if ([n[@"pmax"] doubleValue] > 0 || [n[@"pmin"] doubleValue] > 0) [got addObject:@"giá"];
    UILabel *t1 = [[UILabel alloc] initWithFrame:CGRectMake(14, 10, w - 28, 20)];
    t1.text = @"📒 Bài khách tìm nhà — lưu vào Sổ khách?";
    t1.font = [UIFont systemFontOfSize:14 weight:UIFontWeightBold]; t1.textColor = UIColor.whiteColor;
    [card addSubview:t1];
    UILabel *t2 = [[UILabel alloc] initWithFrame:CGRectMake(14, 31, w - 28, 18)];
    t2.text = got.count ? [@"Đã có nội dung + link bài · đọc được: " stringByAppendingString:[got componentsJoinedByString:@", "]] : @"Đã có nội dung + link bài Facebook";
    t2.font = [UIFont systemFontOfSize:12]; t2.textColor = [UIColor colorWithWhite:0.7 alpha:1];
    [card addSubview:t2];
    NSArray *defs = @[ @[ @"Lưu khách", @"save:", [UIColor colorWithRed:0.06 green:0.43 blue:0.34 alpha:1] ], @[ @"Bỏ qua", @"skip:", [UIColor colorWithWhite:0.3 alpha:1] ] ];
    CGFloat bx = 14;
    for (NSArray *d in defs) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:d[0] forState:UIControlStateNormal];
        [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightBold];
        b.backgroundColor = d[2]; b.layer.cornerRadius = 9;
        b.frame = CGRectMake(bx, 58, (w - 28 - 10) / 2, 34);
        [b addTarget:KHFBBanner.class action:NSSelectorFromString(d[1]) forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:b];
        bx += (w - 28 - 10) / 2 + 10;
    }
    win.hidden = NO; win.alpha = 0;
    gKHWin = win;
    [UIView animateWithDuration:0.22 animations:^{ win.alpha = 1; }];
    [[UIImpactFeedbackGenerator new] impactOccurred];
    UIWindow *mine = win;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (gKHWin == mine) KHHideBanner(); });
}

static NSArray<NSString *> *gKHPick;   // bài để chọn (nút Lưu khách)
static NSString *gKHPickLink;

static NSString *KHAgo(NSTimeInterval s) { return s < 45 ? @"vừa xong" : [NSString stringWithFormat:@"%.0f phút trước", ceil(s / 60)]; }

@interface KHPickBanner : NSObject
@end
@implementation KHPickBanner
+ (void)pick:(UIButton *)b {
    NSString *t = b.tag >= 0 && b.tag < (NSInteger)gKHPick.count ? gKHPick[b.tag] : nil;
    NSString *l = gKHPickLink;
    gKHPick = nil; gKHPickLink = nil;
    KHHideBanner();
    if (t) KHSaveFBPost(t, l);
}
+ (void)cancel:(UIButton *)b { gKHPick = nil; gKHPickLink = nil; KHHideBanner(); }
@end

static void KHShowPicker(NSArray<NSString *> *texts, NSArray<NSNumber *> *ages, NSString *link) {
    KHHideBanner();
    gKHPick = texts; gKHPickLink = link;
    UIWindowScene *scene = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) if ([sc isKindOfClass:UIWindowScene.class]) { scene = (UIWindowScene *)sc; break; }
    CGRect scr = UIScreen.mainScreen.bounds;
    CGFloat w = MIN(scr.size.width - 20, 380), rowH = 66, h = 54 + texts.count * (rowH + 6) + 40;
    CGRect fr = CGRectMake((scr.size.width - w) / 2, 54, w, h);
    UIWindow *win = scene ? [[UIWindow alloc] initWithWindowScene:scene] : [[UIWindow alloc] initWithFrame:fr];
    win.frame = fr; win.windowLevel = UIWindowLevelStatusBar + 190; win.backgroundColor = UIColor.clearColor;
    UIView *card = [[UIView alloc] initWithFrame:win.bounds];
    card.backgroundColor = [UIColor colorWithRed:0.14 green:0.15 blue:0.19 alpha:0.98];
    card.layer.cornerRadius = 16; card.layer.borderWidth = 1; card.layer.borderColor = [UIColor colorWithRed:0.22 green:0.54 blue:0.87 alpha:1].CGColor;
    [win addSubview:card];
    UILabel *t1 = [[UILabel alloc] initWithFrame:CGRectMake(14, 10, w - 28, 20)];
    t1.text = @"📒 Lưu bài nào vào Sổ khách?";
    t1.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold]; t1.textColor = UIColor.whiteColor;
    [card addSubview:t1];
    UILabel *t2 = [[UILabel alloc] initWithFrame:CGRectMake(14, 31, w - 28, 16)];
    t2.text = link.length ? @"Mới nhất ở trên · link vừa chép sẽ gắn vào bài bạn chọn" : @"Mới nhất ở trên · chạm để lưu";
    t2.font = [UIFont systemFontOfSize:11.5]; t2.textColor = [UIColor colorWithWhite:0.65 alpha:1];
    [card addSubview:t2];
    CGFloat y = 54;
    for (NSUInteger k = 0; k < texts.count; k++) {
        NSString *tx = texts[k];
        NSDictionary *n = [MVKhach parseNeed:tx];
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.tag = (NSInteger)k;
        b.frame = CGRectMake(10, y, w - 20, rowH);
        b.backgroundColor = [UIColor colorWithRed:0.17 green:0.18 blue:0.21 alpha:1];
        b.layer.cornerRadius = 10; b.layer.borderWidth = 1; b.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.12].CGColor;
        [b addTarget:KHPickBanner.class action:@selector(pick:) forControlEvents:UIControlEventTouchUpInside];
        UILabel *hd = [[UILabel alloc] initWithFrame:CGRectMake(10, 5, w - 40, 14)];
        NSString *ph = [n[@"phone"] isKindOfClass:NSString.class] && [n[@"phone"] length] ? [@"📞 " stringByAppendingString:n[@"phone"]] : @"chưa có SĐT";
        hd.text = [NSString stringWithFormat:@"%@%@  ·  %@", k == 0 ? @"🆕 " : @"", KHAgo(ages[k].doubleValue), ph];
        hd.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold]; hd.textColor = [UIColor colorWithWhite:0.65 alpha:1];
        hd.userInteractionEnabled = NO;
        [b addSubview:hd];
        UILabel *tl = [[UILabel alloc] initWithFrame:CGRectMake(10, 20, w - 40, 40)];
        tl.text = [tx stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
        tl.numberOfLines = 2; tl.font = [UIFont systemFontOfSize:12.5]; tl.textColor = UIColor.whiteColor;
        tl.userInteractionEnabled = NO;
        [b addSubview:tl];
        [card addSubview:b];
        y += rowH + 6;
    }
    UIButton *x = [UIButton buttonWithType:UIButtonTypeSystem];
    [x setTitle:@"Huỷ" forState:UIControlStateNormal];
    [x setTitleColor:[UIColor colorWithWhite:0.7 alpha:1] forState:UIControlStateNormal];
    x.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    x.frame = CGRectMake(10, y, w - 20, 32);
    [x addTarget:KHPickBanner.class action:@selector(cancel:) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:x];
    win.hidden = NO; win.alpha = 0;
    gKHWin = win;
    [UIView animateWithDuration:0.2 animations:^{ win.alpha = 1; }];
    UIWindow *mine = win;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (gKHWin == mine) KHHideBanner(); });
}

@implementation MVKhach (Quick)
+ (NSDictionary *)customerForPhone:(NSString *)phone {
    if (!phone.length) return nil;
    for (NSDictionary *c in [self book]) if ([c[@"phone"] isKindOfClass:NSString.class] && [c[@"phone"] isEqualToString:phone]) return c;
    return nil;
}
+ (void)saveRecentFromHistory {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSDate *now = NSDate.date;
        NSMutableArray<NSString *> *texts = [NSMutableArray array];
        NSMutableArray<NSNumber *> *ages = [NSMutableArray array];
        NSString *link = nil;
        NSArray *items = [[MVStore shared].items sortedArrayUsingComparator:^NSComparisonResult(MVItem *a, MVItem *b) { return [b.date compare:a.date]; }];
        for (MVItem *it in items) {
            NSTimeInterval age = [now timeIntervalSinceDate:it.date];
            if (age > 300) break;
            if (age < -5 || it.type == MVItemTypeImage || !it.text.length) continue;
            NSString *t = [it.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (KHIsFBPostLink(t)) { if (!link) link = t; continue; }
            if (t.length < 20 || [texts containsObject:t]) continue;
            if (texts.count < 3) { [texts addObject:t]; [ages addObject:@(MAX(age, 0))]; }
        }
        if (!texts.count && !link) { [MVToast showMessage:@"📒 Chưa thấy nội dung hay link nào chép trong 5 phút qua"]; return; }
        if (texts.count <= 1) { KHSaveFBPost(texts.firstObject, link); return; }
        [[UIImpactFeedbackGenerator new] impactOccurred];
        KHShowPicker(texts, ages, link);
    });
}

+ (void)itemCaptured:(MVItem *)item {
    if (item.type == MVItemTypeImage || !item.text.length) return;
    CFPropertyListRef pv = CFPreferencesCopyAppValue(CFSTR("khachFBAuto"), (__bridge CFStringRef)kMVPrefsDomain);
    id on = pv ? CFBridgingRelease(pv) : nil;
    if ([on isKindOfClass:NSNumber.class] && ![on boolValue]) return;
    NSString *t = [item.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (KHIsFBPostLink(t)) { gKHLink = t; gKHLinkAt = now; }
    else if (KHLooksSeeking(t)) { gKHText = t; gKHTextAt = now; }
    else return;
    if (gKHText.length && gKHLink.length && now - gKHTextAt < 120 && now - gKHLinkAt < 120) {
        dispatch_async(dispatch_get_main_queue(), ^{ KHShowBanner(gKHText); });
    }
}

+ (BOOL)addQuickPhone:(NSString *)phone note:(NSString *)note {
    if (!phone.length || [self customerForPhone:phone]) return NO;
    NSMutableDictionary *c = KHNewCustomer();
    c[@"name"] = phone;
    c[@"phone"] = phone;
    if (note.length) c[@"note"] = note;
    NSMutableArray *b = [[self book] mutableCopy] ?: [NSMutableArray array];
    [b insertObject:c atIndex:0];
    [self saveBook:b];
    return YES;
}
@end

@interface MVKhachEditController : UITableViewController <UITextViewDelegate>
@property (nonatomic, strong) NSMutableDictionary *c;
@property (nonatomic, copy) void (^onSave)(NSMutableDictionary *c);
@end

@implementation MVKhachEditController {
    NSArray *_listings;
    UILabel *_live;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }


static NSMutableDictionary *KHNewCustomer(void) {
    return [@{ @"id": NSUUID.UUID.UUIDString, @"areas": @[], @"status": @0, @"src": @0, @"created": @(KHNow()),
               @"sent": [NSMutableDictionary dictionary], @"views": [NSMutableArray array] } mutableCopy];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    if (!self.c) self.c = KHNewCustomer();
    self.title = [self.c[@"name"] length] ? @"Sửa khách" : @"Khách mới";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(_save)];
    _listings = KHListings();
    _live = [UILabel new];
    _live.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
    _live.textAlignment = NSTextAlignmentCenter;
    _live.frame = CGRectMake(0, 0, 300, 50);
    self.tableView.tableFooterView = _live;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    [self _updateLive];
}

- (void)_updateLive {
    NSUInteger n = KHMatches(self.c, _listings, 70).count;
    _live.text = n ? [NSString stringWithFormat:@"🏠 Đang có %lu căn hợp", (unsigned long)n] : @"Chưa có căn hợp (≥70%)";
    _live.textColor = n ? KHGreen() : UIColor.secondaryLabelColor;
}

- (void)_save {
    [self.view endEditing:YES];
    if (![self.c[@"name"] length]) self.c[@"name"] = [self.c[@"phone"] length] ? self.c[@"phone"] : @"Khách";
    if (self.onSave) self.onSave(self.c);
    [self.navigationController popViewControllerAnimated:YES];
}

// 0 khách (tên, SĐT, nhắn qua) | 1 khu (chips + ô gõ) | 2 loại | 3 mục đích (chips + ghi chú) | 4 giá, m², tầng | 5 cần trước | 6 ghi chú
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 7; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return [@[ @4, @2, @1, @2, @4, @1, @1 ][s] integerValue]; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    return @[ @"Khách", @"Khu vực", @"Loại nhà (bắt buộc khớp)", @"Mục đích thuê", @"Ngân sách & diện tích", @"Thời gian", @"Ghi chú" ][s];
}
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return s == 0 ? @"Link FB: dán link Messenger (m.me/…) hoặc trang cá nhân của khách — bấm nút Mess là mở đúng người. Zalo mở theo SĐT." : s == 1 ? @"Chạm khu để chọn / bỏ. Gõ thêm khu khác, cách nhau bằng dấu phẩy." : s == 4 ? @"Giá theo triệu/tháng. Bỏ trống = không giới hạn." : nil;
}

- (NSArray<NSString *> *)_areaNames {
    MVStore *st = [MVStore shared];
    NSMutableOrderedSet *names = [NSMutableOrderedSet orderedSet];
    for (MVFolder *f in st.folders) {
        if (!f.parentID || [KHFold(f.name) containsString:@"khach"]) continue;
        NSString *core = KHShortFolder(f.name);
        for (NSString *p in @[ @"KĐT - ", @"KĐT " ]) if ([core hasPrefix:p]) core = [core substringFromIndex:p.length];
        [names addObject:core];
    }
    for (NSString *a in self.c[@"areas"]) [names addObject:a];
    return names.array;
}

- (KHChips *)_chipsFor:(NSIndexPath *)ip {
    KHChips *ch = [KHChips new];
    __weak typeof(self) ws = self;
    if (ip.section == 0) {
        ch.titles = KHSrcNames();
        ch.on = [NSMutableSet setWithObject:KHSrcNames()[MIN(MAX([self.c[@"src"] integerValue], 0), 2)]];
        ch.onTap = ^(NSString *t) { ws.c[@"src"] = @([KHSrcNames() indexOfObject:t]); [ws _reload:0]; };
    } else if (ip.section == 1) {
        ch.titles = [self _areaNames];
        ch.on = [NSMutableSet setWithArray:self.c[@"areas"]];
        ch.onTap = ^(NSString *t) {
            NSMutableArray *a = [ws.c[@"areas"] mutableCopy] ?: [NSMutableArray array];
            if ([a containsObject:t]) [a removeObject:t]; else [a addObject:t];
            ws.c[@"areas"] = a; [ws _reload:1]; [ws _updateLive];
        };
    } else if (ip.section == 2) {
        ch.titles = @[ @"Bất kỳ", @"Nguyên căn", @"Chung cư", @"MBKD", @"Phòng trọ" ];
        ch.on = [NSMutableSet setWithObject:[self.c[@"type"] length] ? self.c[@"type"] : @"Bất kỳ"];
        ch.onTap = ^(NSString *t) { ws.c[@"type"] = [t isEqualToString:@"Bất kỳ"] ? @"" : t; [ws _reload:2]; [ws _updateLive]; };
    } else {
        ch.titles = @[ @"🏠 Gia đình", @"👥 Ở nhóm", @"🏪 Kinh doanh" ];
        NSString *p = self.c[@"purpose"];
        ch.on = [NSMutableSet set];
        if ([p length]) [ch.on addObject:[NSString stringWithFormat:@"%@ %@", KHPurposeIcon(p), p]];
        ch.onTap = ^(NSString *t) {
            NSString *v = [t substringFromIndex:[t rangeOfString:@" "].location + 1];
            ws.c[@"purpose"] = [ws.c[@"purpose"] isEqualToString:v] ? @"" : v;
            [ws _reload:3]; [ws _updateLive];
        };
    }
    return ch;
}

- (void)_reload:(NSInteger)s { [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:s] withRowAnimation:UITableViewRowAnimationNone]; }

- (BOOL)_isChips:(NSIndexPath *)ip {
    return (ip.section == 0 && ip.row == 3) || (ip.section == 1 && ip.row == 0) || ip.section == 2 || (ip.section == 3 && ip.row == 0);
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    if ([self _isChips:ip]) return [[self _chipsFor:ip] layoutForWidth:tv.bounds.size.width - 72] + 20;
    if (ip.section == 6) return 100;
    return 48;
}

- (UITextField *)_field:(NSString *)key placeholder:(NSString *)ph number:(BOOL)num {
    UITextField *t = [UITextField new];
    t.placeholder = ph;
    t.textAlignment = NSTextAlignmentRight;
    t.clearButtonMode = UITextFieldViewModeWhileEditing;
    id v = self.c[key];
    if ([key isEqualToString:@"areasExtra"]) t.text = nil;
    else if (num) t.text = KHNumStr([v doubleValue]);
    else t.text = v;
    t.keyboardType = num ? UIKeyboardTypeNumbersAndPunctuation : ([key isEqualToString:@"phone"] ? UIKeyboardTypeNumbersAndPunctuation : UIKeyboardTypeDefault);
    t.accessibilityIdentifier = key;
    t.tag = num;
    [t addTarget:self action:@selector(_changed:) forControlEvents:UIControlEventEditingChanged];
    if ([key isEqualToString:@"areasExtra"]) [t addTarget:self action:@selector(_addAreas:) forControlEvents:UIControlEventEditingDidEnd];
    t.frame = CGRectMake(0, 0, 200, 34);
    return t;
}

- (void)_changed:(UITextField *)t {
    NSString *k = t.accessibilityIdentifier;
    if ([k isEqualToString:@"areasExtra"]) return;
    if (t.tag) self.c[k] = @(KHNum(t.text)); else self.c[k] = t.text ?: @"";
    [self _updateLive];
}

- (void)_addAreas:(UITextField *)t {
    NSMutableArray *a = [self.c[@"areas"] mutableCopy] ?: [NSMutableArray array];
    for (NSString *x in [t.text ?: @"" componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@",;"]]) {
        NSString *y = [x stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (y.length && ![a containsObject:y]) [a addObject:y];
    }
    self.c[@"areas"] = a;
    [self _reload:1]; [self _updateLive];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    NSInteger s = ip.section, r = ip.row;
    if ([self _isChips:ip]) {
        KHChips *ch = [self _chipsFor:ip];
        CGFloat h = [ch layoutForWidth:tv.bounds.size.width - 72];
        ch.frame = CGRectMake(20, 10, tv.bounds.size.width - 72, h);
        [c.contentView addSubview:ch];
        return c;
    }
    if (s == 0) {
        c.textLabel.text = r == 0 ? @"Tên" : r == 1 ? @"SĐT" : @"Link FB";
        UITextField *f = [self _field:r == 0 ? @"name" : r == 1 ? @"phone" : @"fbLink"
                        placeholder:r == 0 ? @"Anh Long" : r == 1 ? @"09xx xxx xxx" : @"m.me/... hoặc link trang cá nhân" number:NO];
        if (r == 2) { f.keyboardType = UIKeyboardTypeURL; f.autocapitalizationType = UITextAutocapitalizationTypeNone; }
        c.accessoryView = f;
    } else if (s == 1) {
        c.textLabel.text = @"Khu khác";
        c.accessoryView = [self _field:@"areasExtra" placeholder:@"Phú Lương, Kiến Hưng" number:NO];
    } else if (s == 3) {
        NSString *p = self.c[@"purpose"];
        c.textLabel.text = [p isEqualToString:@"Kinh doanh"] ? @"Kinh doanh gì" : [p isEqualToString:@"Ở nhóm"] ? @"Mấy người" : @"Gia đình mấy người";
        c.accessoryView = [self _field:@"pnote" placeholder:[p isEqualToString:@"Kinh doanh"] ? @"Spa, quán ăn, VP…" : [p isEqualToString:@"Ở nhóm"] ? @"5 bạn nữ" : @"2 vợ chồng + 1 bé" number:NO];
    } else if (s == 4) {
        NSArray *keys = @[ @"pmin", @"pmax", @"m2", @"floors" ];
        c.textLabel.text = @[ @"Giá từ (tr)", @"Giá đến (tr)", @"Diện tích từ (m²)", @"Số tầng từ" ][r];
        c.accessoryView = [self _field:keys[r] placeholder:@"—" number:YES];
    } else if (s == 5) {
        c.textLabel.text = @"Cần trước";
        UIStackView *h = [UIStackView new];
        h.spacing = 8; h.alignment = UIStackViewAlignmentCenter;
        UISwitch *sw = [UISwitch new];
        sw.on = [self.c[@"due"] doubleValue] > 0;
        [sw addTarget:self action:@selector(_dueOn:) forControlEvents:UIControlEventValueChanged];
        UIDatePicker *dp = [UIDatePicker new];
        dp.datePickerMode = UIDatePickerModeDate;
        if (@available(iOS 13.4, *)) dp.preferredDatePickerStyle = UIDatePickerStyleCompact;
        dp.date = sw.on ? [NSDate dateWithTimeIntervalSince1970:[self.c[@"due"] doubleValue]] : [NSDate dateWithTimeIntervalSinceNow:7 * 86400];
        dp.hidden = !sw.on; dp.tag = 77;
        [dp addTarget:self action:@selector(_due:) forControlEvents:UIControlEventValueChanged];
        [h addArrangedSubview:dp]; [h addArrangedSubview:sw];
        h.frame = CGRectMake(0, 0, 220, 40);
        c.accessoryView = h;
    } else {
        UITextView *tvw = [[UITextView alloc] initWithFrame:CGRectMake(14, 4, tv.bounds.size.width - 64, 92)];
        tvw.text = self.c[@"note"];
        tvw.font = [UIFont systemFontOfSize:15];
        tvw.backgroundColor = UIColor.clearColor;
        tvw.delegate = self;
        [c.contentView addSubview:tvw];
    }
    return c;
}

- (void)textViewDidChange:(UITextView *)tv { self.c[@"note"] = tv.text ?: @""; }
- (void)_dueOn:(UISwitch *)sw {
    UIDatePicker *dp = [sw.superview viewWithTag:77];
    dp.hidden = !sw.on;
    self.c[@"due"] = sw.on ? @(dp.date.timeIntervalSince1970) : @0;
}
- (void)_due:(UIDatePicker *)dp { self.c[@"due"] = @(dp.date.timeIntervalSince1970); }
@end

#pragma mark - Hẹn đi xem

@interface MVKhachViewingController : UIViewController
@property (nonatomic, strong) NSMutableDictionary *c;
@property (nonatomic, copy) NSArray<NSDictionary *> *matches;
@property (nonatomic, copy) void (^onSave)(NSDictionary *view);
@end

@implementation MVKhachViewingController {
    UIDatePicker *_dp;
    UIButton *_pick;
    UITextField *_note;
    NSDictionary *_L;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"📅 Hẹn đi xem";
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(_save)];
    _dp = [UIDatePicker new];
    _dp.datePickerMode = UIDatePickerModeDateAndTime;
    if (@available(iOS 14.0, *)) _dp.preferredDatePickerStyle = UIDatePickerStyleInline;
    _dp.minuteInterval = 15;
    _dp.date = [NSDate dateWithTimeIntervalSinceNow:86400];
    _L = self.matches.firstObject[@"L"];
    _pick = [UIButton buttonWithType:UIButtonTypeSystem];
    _pick.titleLabel.numberOfLines = 2;
    _pick.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    _pick.backgroundColor = KHCardBG(); _pick.layer.cornerRadius = 12;
    _pick.contentEdgeInsets = UIEdgeInsetsMake(10, 12, 10, 12);
    _pick.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    [_pick addTarget:self action:@selector(_choose) forControlEvents:UIControlEventTouchUpInside];
    [self _setPickTitle];
    _note = [UITextField new];
    _note.placeholder = @"Ghi chú (gặp ở đâu, ai dẫn…)";
    _note.borderStyle = UITextBorderStyleRoundedRect;
    UIStackView *v = [[UIStackView alloc] initWithArrangedSubviews:@[ _dp, _pick, _note ]];
    v.axis = UILayoutConstraintAxisVertical; v.spacing = 12;
    v.translatesAutoresizingMaskIntoConstraints = NO;
    UIScrollView *sc = [UIScrollView new];
    sc.translatesAutoresizingMaskIntoConstraints = NO;
    sc.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    [self.view addSubview:sc];
    [sc addSubview:v];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [sc.leadingAnchor constraintEqualToAnchor:g.leadingAnchor], [sc.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [sc.topAnchor constraintEqualToAnchor:g.topAnchor], [sc.bottomAnchor constraintEqualToAnchor:g.bottomAnchor],
        [v.leadingAnchor constraintEqualToAnchor:sc.contentLayoutGuide.leadingAnchor constant:16],
        [v.trailingAnchor constraintEqualToAnchor:sc.contentLayoutGuide.trailingAnchor constant:-16],
        [v.topAnchor constraintEqualToAnchor:sc.contentLayoutGuide.topAnchor constant:12],
        [v.bottomAnchor constraintEqualToAnchor:sc.contentLayoutGuide.bottomAnchor constant:-20],
        [v.widthAnchor constraintEqualToAnchor:sc.frameLayoutGuide.widthAnchor constant:-32],
        [_note.heightAnchor constraintEqualToConstant:44] ]];
}
- (void)_setPickTitle { [_pick setTitle:_L ? [@"🏠 " stringByAppendingString:_L[@"title"]] : @"🏠 Chọn căn…" forState:UIControlStateNormal]; }
- (void)_choose {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Căn đi xem" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *m in [self.matches subarrayWithRange:NSMakeRange(0, MIN(self.matches.count, (NSUInteger)12))]) {
        NSDictionary *L = m[@"L"];
        [a addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@%% · %@", m[@"score"], L[@"title"]] style:UIAlertActionStyleDefault handler:^(id _) {
            self->_L = L; [self _setPickTitle];
        }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = _pick;
    [self presentViewController:a animated:YES completion:nil];
}
- (void)_save {
    NSMutableDictionary *v = [@{ @"t": @(_dp.date.timeIntervalSince1970), @"note": _note.text ?: @"" } mutableCopy];
    if (_L) { v[@"uid"] = ((MVItem *)_L[@"text"]).uid; v[@"title"] = _L[@"title"]; v[@"place"] = KHShortFolder(((MVFolder *)_L[@"folder"]).name); }
    if (self.onSave) self.onSave(v);
    NSString *name = [self.c[@"name"] length] ? self.c[@"name"] : @"anh/chị";
    NSString *when = KHDate(_dp.date.timeIntervalSince1970, @"HH:mm 'ngày' dd/MM");
    NSString *msg = _L ? [NSString stringWithFormat:@"Em xác nhận hẹn %@ %@ đi xem căn %@ (%@) nhé ạ. Đến nơi %@ gọi em ra đón ạ.", name, when, _L[@"title"], v[@"place"], name]
                       : [NSString stringWithFormat:@"Em xác nhận hẹn %@ %@ đi xem nhà nhé ạ.", name, when];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"📅 Đã lưu lịch hẹn" message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Chép tin hẹn" style:UIAlertActionStyleDefault handler:^(id _) {
        KHCopy(msg); [self.navigationController popViewControllerAnimated:YES];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xong" style:UIAlertActionStyleCancel handler:^(id _) { [self.navigationController popViewControllerAnimated:YES]; }]];
    [self presentViewController:a animated:YES completion:nil];
}
@end

#pragma mark - Chi tiết khách

// ===== Thư viện ảnh đính kèm của khách (xem + xoá) =====
@interface KHPhotoGallery : UIViewController <UIScrollViewDelegate>
@property (nonatomic, copy) NSArray<NSString *> *names;
@property (nonatomic, copy) void (^onDelete)(NSString *name);
@end
@implementation KHPhotoGallery {
    UIScrollView *_sv;
    NSMutableArray<NSString *> *_names;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    _names = [self.names mutableCopy] ?: [NSMutableArray array];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.title = @"Ảnh đính kèm";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(_done)];
    _sv = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    _sv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _sv.alwaysBounceVertical = YES;
    [self.view addSubview:_sv];
    [self _reload];
}
- (void)_done { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)_reload {
    for (UIView *v in _sv.subviews.copy) [v removeFromSuperview];
    CGFloat W = self.view.bounds.size.width, pad = 12, y = pad;
    for (NSUInteger i = 0; i < _names.count; i++) {
        NSString *name = _names[i];
        UIImage *im = [UIImage imageWithContentsOfFile:KHPhotoPath(name)];
        if (!im) continue;
        CGFloat iw = W - 2 * pad, ih = iw * im.size.height / MAX(im.size.width, 1);
        UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(pad, y, iw, ih)];
        iv.image = im; iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES;
        iv.layer.cornerRadius = 12;
        [_sv addSubview:iv];
        UIButton *del = [UIButton buttonWithType:UIButtonTypeSystem];
        [del setImage:[UIImage systemImageNamed:@"trash.circle.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:30 weight:UIImageSymbolWeightBold]] forState:UIControlStateNormal];
        del.tintColor = UIColor.systemRedColor;
        del.backgroundColor = [UIColor.blackColor colorWithAlphaComponent:0.35];
        del.layer.cornerRadius = 18; del.clipsToBounds = YES;
        del.frame = CGRectMake(pad + iw - 44, y + 8, 36, 36);
        del.tag = (NSInteger)i;
        [del addTarget:self action:@selector(_del:) forControlEvents:UIControlEventTouchUpInside];
        [_sv addSubview:del];
        y += ih + pad;
    }
    _sv.contentSize = CGSizeMake(W, y);
}
- (void)_del:(UIButton *)b {
    if (b.tag < 0 || (NSUInteger)b.tag >= _names.count) return;
    NSString *name = _names[b.tag];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Xoá ảnh này?" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
        [_names removeObject:name];
        if (self.onDelete) self.onDelete(name);
        [self _reload];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
@end

@interface MVKhachDetailController : UITableViewController <UIImagePickerControllerDelegate, UINavigationControllerDelegate>
@property (nonatomic, strong) NSMutableDictionary *c;
@end

@implementation MVKhachDetailController {
    BOOL _noteOpen;   // 📝 xem hết nội dung
    NSArray<NSDictionary *> *_matches;
    NSMutableOrderedSet<NSString *> *_picked;
    UIButton *_sendBar;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    _picked = [NSMutableOrderedSet orderedSet];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.navigationItem.rightBarButtonItems = @[
        [[UIBarButtonItem alloc] initWithTitle:@"Sửa" style:UIBarButtonItemStylePlain target:self action:@selector(_edit)],
        [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"photo.on.rectangle"] style:UIBarButtonItemStylePlain target:self action:@selector(_photos)]
    ];
    _sendBar = [UIButton buttonWithType:UIButtonTypeSystem];
    _sendBar.backgroundColor = KHGreen(); _sendBar.layer.cornerRadius = 14;
    [_sendBar setTitleColor:[UIColor colorWithRed:0.03 green:0.18 blue:0.11 alpha:1] forState:UIControlStateNormal];
    _sendBar.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
    [_sendBar addTarget:self action:@selector(_send) forControlEvents:UIControlEventTouchUpInside];
}
- (void)viewWillAppear:(BOOL)a {
    [super viewWillAppear:a];
    self.title = self.c[@"name"];
    _matches = KHMatches(self.c, KHListings(), 60);
    [self _refreshSend];
    [self.tableView reloadData];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (!_sendBar.superview) [self.view addSubview:_sendBar];
    CGRect b = self.view.bounds;
    CGFloat bottom = self.tableView.contentOffset.y + b.size.height - self.view.safeAreaInsets.bottom;
    _sendBar.frame = CGRectMake(16, bottom - 60, b.size.width - 32, 50);
    [self.view bringSubviewToFront:_sendBar];
}
- (void)scrollViewDidScroll:(UIScrollView *)s { [self.view setNeedsLayout]; }
- (void)_persist { [MVKhach saveBook:[MVKhach book]]; }

- (void)_refreshSend {
    _sendBar.hidden = !_picked.count;
    [_sendBar setTitle:[NSString stringWithFormat:@"📤 Gửi %lu căn cho %@", (unsigned long)_picked.count, self.c[@"name"]] forState:UIControlStateNormal];
    self.tableView.contentInset = UIEdgeInsetsMake(0, 0, _picked.count ? 70 : 0, 0);
}

- (NSMutableArray *)_photoList {
    id p = self.c[@"photos"];
    return [p isKindOfClass:NSArray.class] ? [p mutableCopy] : [NSMutableArray array];
}
- (void)_photos {
    NSUInteger n = [self _photoList].count;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Ảnh đính kèm" message:n ? [NSString stringWithFormat:@"Đang có %lu ảnh", (unsigned long)n] : @"Chưa có ảnh" preferredStyle:UIAlertControllerStyleActionSheet];
    if ([UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypeCamera])
        [a addAction:[UIAlertAction actionWithTitle:@"📷 Chụp ảnh" style:UIAlertActionStyleDefault handler:^(id _) { [self _pick:UIImagePickerControllerSourceTypeCamera]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"🖼 Chọn từ thư viện" style:UIAlertActionStyleDefault handler:^(id _) { [self _pick:UIImagePickerControllerSourceTypePhotoLibrary]; }]];
    if (n) [a addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"👁 Xem %lu ảnh", (unsigned long)n] style:UIAlertActionStyleDefault handler:^(id _) { [self _viewPhotos]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItems.lastObject;
    [self presentViewController:a animated:YES completion:nil];
}
- (void)_pick:(UIImagePickerControllerSourceType)src {
    UIImagePickerController *p = [UIImagePickerController new];
    p.sourceType = src; p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
}
- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary *)info {
    UIImage *im = info[UIImagePickerControllerOriginalImage];
    [picker dismissViewControllerAnimated:YES completion:nil];
    if (!im) return;
    NSData *d = UIImageJPEGRepresentation(im, 0.85);
    if (!d) return;
    NSString *name = [NSString stringWithFormat:@"%@_%.0f.jpg", self.c[@"id"] ?: @"k", [NSDate date].timeIntervalSince1970 * 1000];
    NSString *path = [KHPhotoDir() stringByAppendingPathComponent:name];
    if (![d writeToFile:path atomically:YES] || ![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        KHToast(@"⚠️ Không lưu được ảnh (không ghi được vào bộ nhớ)");
        return;
    }
    NSMutableArray *ps = [self _photoList];
    [ps addObject:name];
    self.c[@"photos"] = ps;
    [self _persist];
    KHToast([NSString stringWithFormat:@"📷 Đã lưu ảnh (%lu)", (unsigned long)ps.count]);
}
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker { [picker dismissViewControllerAnimated:YES completion:nil]; }
- (void)_viewPhotos {
    KHPhotoGallery *g = [KHPhotoGallery new];
    g.names = [self _photoList];
    g.onDelete = ^(NSString *name) {
        [[NSFileManager defaultManager] removeItemAtPath:KHPhotoPath(name) error:nil];
        NSMutableArray *ps = [self _photoList]; [ps removeObject:name];
        self.c[@"photos"] = ps; [self _persist];
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:g];
    [self presentViewController:nav animated:YES completion:nil];
}
- (void)_edit {
    MVKhachEditController *e = [MVKhachEditController new];
    e.c = self.c;
    __weak typeof(self) ws = self;
    e.onSave = ^(NSMutableDictionary *c) { [ws _persist]; };
    [self.navigationController pushViewController:e animated:YES];
}

- (void)_contact:(NSInteger)how {
    NSString *phone = self.c[@"phone"];
    if ((how == 0 || how == 1) && ![phone isKindOfClass:NSString.class]) phone = nil;
    if ((how == 0 || how == 1) && !phone.length) { KHToast(@"Khách chưa có SĐT — thêm số ở nút Sửa"); return; }
    self.c[@"contact"] = @(KHNow());
    [self _persist];
    if (how == 0) [MVKho call:phone];
    else if (how == 1) [MVKho zalo:phone];
    else KHOpenMess(self.c);
    [self.tableView reloadData];
}

- (NSArray<NSDictionary *> *)_pickedListings {
    NSMutableArray *Ls = [NSMutableArray array];
    for (NSString *uid in _picked)
        for (NSDictionary *m in _matches) if ([((MVItem *)m[@"L"][@"text"]).uid isEqualToString:uid]) { [Ls addObject:m[@"L"]]; break; }
    return Ls;
}

- (void)_markSent:(NSArray<NSDictionary *> *)Ls {
    for (NSDictionary *L in Ls) self.c[@"sent"][((MVItem *)L[@"text"]).uid] = @(KHNow());
    self.c[@"contact"] = @(KHNow());
    [self _persist];
}

- (void)_closePanel {
    UIViewController *root = self.navigationController.viewControllers.firstObject;
    if ([root respondsToSelector:@selector(closePanel)]) [(id)root closePanel];
}

- (void)_send {
    NSArray *Ls = [self _pickedListings];
    if (!Ls.count) return;
    NSString *greet = KHGreeting(self.c, Ls);
    NSString *bid = NSBundle.mainBundle.bundleIdentifier;
    BOOL chatApp = [bid isEqualToString:@"vn.com.vng.zingalo"] || [bid isEqualToString:@"com.facebook.Messenger"];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Gửi %lu căn cho %@", (unsigned long)Ls.count, self.c[@"name"]]
                                                               message:greet preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) ws = self;
    if (chatApp) {
        [a addAction:[UIAlertAction actionWithTitle:@"📤 Dán lần lượt vào cuộc trò chuyện đang mở" style:UIAlertActionStyleDefault handler:^(id _) {
            __strong typeof(ws) s = ws; if (!s) return;
            NSMutableArray *texts = [NSMutableArray array];
            for (NSDictionary *L in Ls) [texts addObject:L[@"text"]];
            [s _markSent:Ls];
            [s _closePanel];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ MVFBSendItemsHere(texts, greet); });
        }]];
    }
    NSString *fbLink = [self.c[@"fbLink"] isKindOfClass:NSString.class] ? self.c[@"fbLink"] : nil;
    NSString *phone  = [self.c[@"phone"]  isKindOfClass:NSString.class] ? self.c[@"phone"]  : nil;
    if (fbLink.length) {
        [a addAction:[UIAlertAction actionWithTitle:@"💬 Chép tin + mở Mess khách" style:UIAlertActionStyleDefault handler:^(id _) {
            __strong typeof(ws) s = ws; if (!s) return;
            KHCopy(greet); [s _markSent:Ls]; [s _closePanel];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ KHOpenMess(s.c); });
        }]];
    }
    if (phone.length) {
        [a addAction:[UIAlertAction actionWithTitle:@"📲 Chép tin + mở Zalo khách" style:UIAlertActionStyleDefault handler:^(id _) {
            __strong typeof(ws) s = ws; if (!s) return;
            KHCopy(greet); [s _markSent:Ls]; [s _closePanel];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [MVKho zalo:phone]; });
        }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Chép tin mẫu + mở Zalo" style:UIAlertActionStyleDefault handler:^(id _) {
        __strong typeof(ws) s = ws; if (!s) return;
        KHCopy(greet); [s _markSent:Ls]; [s _closePanel];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ KHOpenURL(@"zalo://"); });
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Chỉ chép tin mẫu" style:UIAlertActionStyleDefault handler:^(id _) {
        __strong typeof(ws) s = ws; KHCopy(greet); [s _markSent:Ls]; KHToast(@"Đã chép tin mẫu");
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = _sendBar;
    [self presentViewController:a animated:YES completion:nil];
}

// 0 thẻ thông tin, 1 hẹn xem, 2 căn hợp
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 3; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    if (s == 0) return 1;
    if (s == 1) return [self.c[@"views"] count] + 1;
    return MAX(_matches.count, (NSUInteger)1);
}
- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)s {
    if (s == 0) return nil;
    UIView *v = [[UIView alloc] initWithFrame:CGRectMake(0, 0, tv.bounds.size.width, 34)];
    UILabel *l = KHLabel(v, s == 1 ? @"📅 HẸN ĐI XEM" : [NSString stringWithFormat:@"🏠 %lu CĂN HỢP · CHẠM ẢNH ĐỂ XEM TO", (unsigned long)_matches.count],
                         [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold], UIColor.secondaryLabelColor, CGRectMake(20, 10, tv.bounds.size.width - 120, 20));
    l.numberOfLines = 1;
    if (s == 2) {   // đổi kiểu xem ảnh
        UISegmentedControl *sg = [[UISegmentedControl alloc] initWithItems:@[ [UIImage systemImageNamed:@"rectangle.split.3x1"], [UIImage systemImageNamed:@"rectangle.grid.1x2"] ]];
        sg.selectedSegmentIndex = KHPhotoMode();
        sg.frame = CGRectMake(tv.bounds.size.width - 16 - 90, 4, 90, 28);
        [sg addTarget:self action:@selector(_mode:) forControlEvents:UIControlEventValueChanged];
        [v addSubview:sg];
    }
    return v;
}
- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)s { return s == 0 ? 8 : 38; }
- (CGFloat)tableView:(UITableView *)tv heightForFooterInSection:(NSInteger)s { return 4; }
- (void)_mode:(UISegmentedControl *)sg {
    [NSUserDefaults.standardUserDefaults setInteger:sg.selectedSegmentIndex forKey:@"KHPhotoMode"];
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:2] withRowAnimation:UITableViewRowAnimationFade];
}

- (CGFloat)_infoHeight:(CGFloat)w { return [self _buildInfo:nil width:w]; }
- (CGFloat)_buildInfo:(UIView *)card width:(CGFloat)w {
    CGFloat cw = w - 24, pad = 14, iw = cw - 2 * pad, y = pad;
    NSString *ph = [self.c[@"phone"] length] ? [MVKho formatPhone:self.c[@"phone"]] : @"chưa có SĐT";
    NSString *line = [NSString stringWithFormat:@"%@ · nhắn qua %@", ph, KHSrcNames()[MIN(MAX([self.c[@"src"] integerValue], 0), 2)]];
    if (card) {
        UIImageView *av = [[UIImageView alloc] initWithFrame:CGRectMake(pad, y, 44, 44)];
        av.image = [KHCustomerCell avatar:self.c[@"name"] ?: @"?" size:44];
        [card addSubview:av];
        KHLabel(card, self.c[@"name"], [UIFont systemFontOfSize:20 weight:UIFontWeightBold], UIColor.labelColor, CGRectMake(pad + 54, y, iw - 54, 24)).numberOfLines = 1;
        KHLabel(card, line, [UIFont systemFontOfSize:13], UIColor.secondaryLabelColor, CGRectMake(pad + 54, y + 25, iw - 54, 18)).numberOfLines = 1;
    }
    y += 54;
    NSMutableArray *pills = [KHCustomerPills(self.c) mutableCopy];
    NSString *need = KHNeedLine(self.c);
    if (need.length) [pills addObject:KHPill(need, UIColor.systemYellowColor)];
    NSString *rem = KHReminder(self.c);
    if (rem) [pills addObject:KHPill(rem, UIColor.systemRedColor)];
    NSArray *pv = KHPillViews(pills, 12);
    if (card) for (UIView *v in pv) [card addSubview:v];
    y += KHFlow(pv, pad, y, iw, 6) + 8;
    NSString *full = [self.c[@"postText"] isKindOfClass:NSString.class] && [self.c[@"postText"] length] ? self.c[@"postText"] : self.c[@"note"];
    if ([full length]) {   // 📝 nội dung: 4 dòng, chạm để xem hết / thu gọn
        NSString *n = [@"📝 " stringByAppendingString:full];
        UIFont *nf = [UIFont systemFontOfSize:14];
        CGFloat fullH = KHTextH(n, nf, iw), lineH = ceil(nf.lineHeight), shortH = MIN(fullH, lineH * 4 + 2);
        BOOL longText = fullH > shortH + 1;
        CGFloat h = (_noteOpen || !longText) ? fullH : shortH;
        if (card) {
            UILabel *l = KHLabel(card, n, nf, UIColor.labelColor, CGRectMake(pad, y, iw, h));
            l.numberOfLines = (_noteOpen || !longText) ? 0 : 4;
            l.lineBreakMode = NSLineBreakByTruncatingTail;
            if (longText) {
                l.userInteractionEnabled = YES;
                [l addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_toggleNote)]];
                [l addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_copyNote:)]];
            }
        }
        y += h + 2;
        if (longText) {
            if (card) {
                UIButton *more = [UIButton buttonWithType:UIButtonTypeSystem];
                [more setTitle:_noteOpen ? @"Thu gọn ▴" : @"Xem hết nội dung ▾" forState:UIControlStateNormal];
                more.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
                more.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
                more.frame = CGRectMake(pad, y, iw, 22);
                [more addTarget:self action:@selector(_toggleNote) forControlEvents:UIControlEventTouchUpInside];
                [card addSubview:more];
            }
            y += 24;
        }
        y += 6;
    }
    // nút Gọi / Zalo / Mess / Hẹn
    CGFloat bw = (iw - 18) / 4;
    if (card) {
        NSArray *titles = @[ @"📞 Gọi", @"Zalo", @"Mess", @"📅 Hẹn" ];
        NSArray *colors = @[ [UIColor colorWithRed:0.18 green:0.64 blue:0.42 alpha:1], UIColor.systemBlueColor, UIColor.systemPurpleColor, UIColor.systemGrayColor ];
        for (NSUInteger k = 0; k < 4; k++) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
            [b setTitle:titles[k] forState:UIControlStateNormal];
            [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
            b.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
            b.backgroundColor = colors[k]; b.layer.cornerRadius = 11; b.tag = (NSInteger)k;
            b.frame = CGRectMake(pad + k * (bw + 6), y, bw, 42);
            [b addTarget:self action:@selector(_btn:) forControlEvents:UIControlEventTouchUpInside];
            [card addSubview:b];
        }
    }
    y += 50;
    if ([self.c[@"postLink"] isKindOfClass:NSString.class] && [self.c[@"postLink"] length]) {   // 🔗 bài FB khách đăng tìm nhà
        if (card) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
            [b setTitle:@"🔗 Mở bài Facebook của khách" forState:UIControlStateNormal];
            [b setTitleColor:UIColor.systemOrangeColor forState:UIControlStateNormal];
            b.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
            b.backgroundColor = [UIColor.systemOrangeColor colorWithAlphaComponent:0.15];
            b.layer.cornerRadius = 11; b.layer.borderWidth = 1; b.layer.borderColor = [UIColor.systemOrangeColor colorWithAlphaComponent:0.6].CGColor;
            b.tag = 10;
            b.frame = CGRectMake(pad, y, iw, 40);
            [b addTarget:self action:@selector(_btn:) forControlEvents:UIControlEventTouchUpInside];
            [b addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_copyPost:)]];
            [card addSubview:b];
        }
        y += 48;
    }
    if (card) {
        UISegmentedControl *sg = [[UISegmentedControl alloc] initWithItems:@[ @"Đang tìm", @"Tạm dừng", @"Đã chốt" ]];
        sg.selectedSegmentIndex = [self.c[@"status"] integerValue];
        sg.frame = CGRectMake(pad, y, iw, 32);
        [sg addTarget:self action:@selector(_status:) forControlEvents:UIControlEventValueChanged];
        [card addSubview:sg];
    }
    y += 32 + pad;
    if (card) card.frame = CGRectMake(12, 4, cw, y);
    return y + 8;
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    CGFloat w = tv.bounds.size.width;
    if (ip.section == 0) return [self _infoHeight:w];
    if (ip.section == 1) return 62;
    if (!_matches.count) return 60;
    return [KHMatchCell heightFor:_matches[ip.row] width:w];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    CGFloat w = tv.bounds.size.width;
    if (ip.section == 0) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        c.backgroundColor = UIColor.clearColor; c.selectionStyle = UITableViewCellSelectionStyleNone;
        UIView *card = [UIView new]; card.backgroundColor = KHCardBG(); card.layer.cornerRadius = 18;
        [self _buildInfo:card width:w];
        [c.contentView addSubview:card];
        return c;
    }
    if (ip.section == 1) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        c.backgroundColor = UIColor.clearColor;
        UIView *selv = [UIView new]; c.selectedBackgroundView = selv;
        UIView *card = [[UIView alloc] initWithFrame:CGRectMake(12, 3, w - 24, 56)];
        card.backgroundColor = KHCardBG(); card.layer.cornerRadius = 14;
        NSArray *views = self.c[@"views"];
        if (ip.row == (NSInteger)views.count) {
            KHLabel(card, @"＋ Hẹn đi xem…", [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold], self.view.tintColor, CGRectMake(14, 0, w - 52, 56));
        } else {
            NSDictionary *v = views[ip.row];
            BOOL past = [v[@"t"] doubleValue] < KHNow() - 3600;
            KHLabel(card, [NSString stringWithFormat:@"%@%@", past ? @"✓ " : @"📅 ", KHDate([v[@"t"] doubleValue], @"HH:mm · EEEE dd/MM")],
                    [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold], past ? UIColor.secondaryLabelColor : UIColor.labelColor, CGRectMake(14, 7, w - 52, 22)).numberOfLines = 1;
            NSString *d = [@[ v[@"title"] ?: @"", v[@"note"] ?: @"" ] componentsJoinedByString:[v[@"note"] length] ? @" · " : @""];
            KHLabel(card, d, [UIFont systemFontOfSize:13], UIColor.secondaryLabelColor, CGRectMake(14, 29, w - 52, 20)).numberOfLines = 1;
        }
        [c.contentView addSubview:card];
        return c;
    }
    if (!_matches.count) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        c.backgroundColor = UIColor.clearColor; c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = @"   Chưa có căn hợp ≥ 60%"; c.textLabel.textColor = UIColor.secondaryLabelColor;
        return c;
    }
    KHMatchCell *c = [tv dequeueReusableCellWithIdentifier:@"M"] ?: [[KHMatchCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"M"];
    NSDictionary *m = _matches[ip.row], *L = m[@"L"];
    NSString *uid = ((MVItem *)L[@"text"]).uid;
    c.frame = CGRectMake(0, 0, w, 10);
    [c configure:m order:(NSInteger)[_picked indexOfObject:uid] sent:self.c[@"sent"][uid]];
    __weak typeof(self) ws = self;
    c.onCheck = ^{ [ws _toggle:uid]; };
    c.onPhoto = ^(NSUInteger k) { __strong typeof(ws) s = ws; if (s) KHShowPhotos(s, KHPhotoItem(L), k, L[@"title"]); };
    c.onMsg = ^{
        __strong typeof(ws) s = ws; if (!s) return;
        KHCopy(KHGreeting(s.c, @[ L ])); [s _markSent:@[ L ]]; KHToast(@"Đã chép tin mẫu");
        [s.tableView reloadData];
    };
    c.onView = ^{ [ws _addViewing:L]; };
    return c;
}

- (void)_toggle:(NSString *)uid {
    if ([_picked containsObject:uid]) [_picked removeObject:uid]; else [_picked addObject:uid];
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    [self _refreshSend];
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:2] withRowAnimation:UITableViewRowAnimationNone];
}

- (void)_toggleNote {
    _noteOpen = !_noteOpen;
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationFade];
}
- (void)_copyNote:(UILongPressGestureRecognizer *)g {     // nhấn giữ nội dung: chép
    if (g.state != UIGestureRecognizerStateBegan) return;
    NSString *t = [self.c[@"postText"] length] ? self.c[@"postText"] : self.c[@"note"];
    if ([t length]) { KHCopy(t); KHToast(@"Đã chép nội dung"); }
}
- (void)_copyPost:(UILongPressGestureRecognizer *)g {     // nhấn giữ: chép link bài
    if (g.state != UIGestureRecognizerStateBegan) return;
    KHCopy(self.c[@"postLink"]); KHToast(@"Đã chép link bài FB");
}
- (void)_btn:(UIButton *)b {
    if (b.tag == 10) { [[UIImpactFeedbackGenerator new] impactOccurred]; KHOpenPost(self.c[@"postLink"]); return; }
    if (b.tag == 3) [self _addViewing:nil]; else [self _contact:b.tag];
}
- (void)_status:(UISegmentedControl *)sg { self.c[@"status"] = @(sg.selectedSegmentIndex); [self _persist]; }

- (void)_addViewing:(NSDictionary *)L {
    MVKhachViewingController *v = [MVKhachViewingController new];
    v.c = self.c;
    NSMutableArray *ms = [_matches mutableCopy];
    if (L) {
        NSUInteger k = [ms indexOfObjectPassingTest:^BOOL(NSDictionary *m, NSUInteger i, BOOL *stop) { return m[@"L"] == L; }];
        if (k != NSNotFound) { id x = ms[k]; [ms removeObjectAtIndex:k]; [ms insertObject:x atIndex:0]; }
    }
    v.matches = ms;
    __weak typeof(self) ws = self;
    v.onSave = ^(NSDictionary *view) {
        __strong typeof(ws) s = ws; if (!s) return;
        NSMutableArray *views = s.c[@"views"];
        [views addObject:view];
        [views sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [a[@"t"] compare:b[@"t"]]; }];
        s.c[@"contact"] = @(KHNow());
        [s _persist];
    };
    [self.navigationController pushViewController:v animated:YES];
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 1 && ip.row == (NSInteger)[self.c[@"views"] count]) [self _addViewing:nil];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section != 1 || ip.row >= (NSInteger)[self.c[@"views"] count]) return nil;
    __weak typeof(self) ws = self;
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Xoá" handler:^(id a, id v, void (^done)(BOOL)) {
        __strong typeof(ws) s = ws;
        [s.c[@"views"] removeObjectAtIndex:ip.row]; [s _persist];
        [s.tableView reloadSections:[NSIndexSet indexSetWithIndex:1] withRowAnimation:UITableViewRowAnimationAutomatic];
        done(YES);
    }];
    return [UISwipeActionsConfiguration configurationWithActions:@[ del ]];
}
@end

#pragma mark - Danh sách khách

@interface MVKhachController () <UISearchBarDelegate>
@end
@implementation MVKhachController {
    NSInteger _filter;
    NSArray<NSDictionary *> *_listings;
    NSArray<NSMutableDictionary *> *_rows;
    NSDictionary<NSString *, NSNumber *> *_counts;
    NSArray<NSDictionary *> *_alerts;
    UISegmentedControl *_seg;
    UISearchBar *_search;
    NSString *_query;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"👥 Sổ khách";
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.backgroundColor = UIColor.systemGroupedBackgroundColor;
    _search = [[UISearchBar alloc] init];
    _search.placeholder = @"Tìm tên · SĐT · khu…";
    _search.searchBarStyle = UISearchBarStyleMinimal;
    _search.delegate = self;
    _search.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _search.frame = CGRectMake(4, 4, 312, 44);
    _search.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _seg = [[UISegmentedControl alloc] initWithItems:@[ @"Đang tìm", @"Tất cả", @"Tạm dừng", @"Đã chốt" ]];
    _seg.selectedSegmentIndex = 0;
    [_seg addTarget:self action:@selector(_filterChanged) forControlEvents:UIControlEventValueChanged];
    UIView *hd = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 96)];
    _search.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _seg.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _seg.frame = CGRectMake(12, 54, 296, 34);
    [hd addSubview:_search];
    [hd addSubview:_seg];
    self.tableView.tableHeaderView = hd;
    UIButton *add = [UIButton buttonWithType:UIButtonTypeSystem];
    [add setTitle:@"＋ Thêm khách" forState:UIControlStateNormal];
    add.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightBold];
    [add setTitleColor:[UIColor colorWithRed:0.03 green:0.18 blue:0.11 alpha:1] forState:UIControlStateNormal];
    add.backgroundColor = KHGreen(); add.layer.cornerRadius = 14;
    add.frame = CGRectMake(12, 10, 296, 50); add.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self _addMenuOn:add];
    UIView *ft = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 80)];
    [ft addSubview:add];
    self.tableView.tableFooterView = ft;
    UIBarButtonItem *plus = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"plus"] menu:[self _addMenu]];
    self.navigationItem.rightBarButtonItem = plus;
}

- (UIMenu *)_addMenu {
    __weak typeof(self) ws = self;
    NSMutableArray *acts = [NSMutableArray arrayWithObjects:
        [UIAction actionWithTitle:@"Thêm khách" image:[UIImage systemImageNamed:@"person.badge.plus"] identifier:nil handler:^(id _) { [ws _addWith:nil]; }],
        [UIAction actionWithTitle:@"📋 Từ tin nhắn đã chép" image:nil identifier:nil handler:^(id _) { [ws _fromClipboard:NO]; }], nil];
    if (MVKHAIAvailable())
        [acts addObject:[UIAction actionWithTitle:[NSString stringWithFormat:@"✨ %@ đọc tin nhắn đã chép", MVKBAIName()] image:nil identifier:nil handler:^(id _) { [ws _fromClipboard:YES]; }]];
    return [UIMenu menuWithTitle:@"" children:acts];
}
- (void)_addMenuOn:(UIButton *)b { b.menu = [self _addMenu]; b.showsMenuAsPrimaryAction = YES; }

- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self _load]; }
- (void)_filterChanged { _filter = _seg.selectedSegmentIndex; [self _load]; }
- (void)searchBar:(UISearchBar *)sb textDidChange:(NSString *)t { _query = t; [self _load]; }
- (void)searchBarSearchButtonClicked:(UISearchBar *)sb { [sb resignFirstResponder]; }
- (void)searchBarCancelButtonClicked:(UISearchBar *)sb { _query = nil; sb.text = nil; [sb resignFirstResponder]; [self _load]; }
- (BOOL)_matchQuery:(NSDictionary *)c {
    NSString *q = [KHFold(_query) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (!q.length) return YES;
    NSMutableString *hay = [NSMutableString string];
    [hay appendString:KHFold(c[@"name"]) ?: @""];
    [hay appendString:@" "]; [hay appendString:[c[@"phone"] isKindOfClass:NSString.class] ? c[@"phone"] : @""];
    for (NSString *a in (c[@"areas"] ?: @[])) { [hay appendString:@" "]; [hay appendString:KHFold(a) ?: @""]; }
    for (NSString *w in [q componentsSeparatedByString:@" "]) if (w.length && ![hay containsString:w]) return NO;
    return YES;
}

- (void)_load {
    _listings = KHListings();
    NSMutableDictionary *counts = [NSMutableDictionary dictionary];
    NSMutableArray *alerts = [NSMutableArray array];
    NSTimeInterval now = KHNow();
    for (NSMutableDictionary *c in [MVKhach book]) counts[c[@"id"]] = @(KHMatches(c, _listings, 70).count);
    for (NSDictionary *L in _listings) {
        if (now - [L[@"fav"] doubleValue] > 48 * 3600) continue;
        for (NSMutableDictionary *c in [MVKhach book]) {
            if ([c[@"status"] integerValue] != 0 || c[@"sent"][((MVItem *)L[@"text"]).uid]) continue;
            NSInteger sc = [KHMatch(c, L)[@"score"] integerValue];
            if (sc >= 85) [alerts addObject:@{ @"icon": @"🔔", @"text": [NSString stringWithFormat:@"Căn mới hợp %@ · %ld%%\n%@", c[@"name"], (long)sc, L[@"title"]], @"c": c }];
        }
    }
    for (NSMutableDictionary *c in [MVKhach book])
        for (NSDictionary *v in c[@"views"]) {
            double t = [v[@"t"] doubleValue];
            if (t < now - 3600 || t > now + 48 * 3600) continue;
            NSString *day = [NSCalendar.currentCalendar isDateInToday:[NSDate dateWithTimeIntervalSince1970:t]] ? @"Hôm nay" : @"Mai";
            [alerts addObject:@{ @"icon": @"📅", @"text": [NSString stringWithFormat:@"%@ %@ · %@ đi xem\n%@", day, KHDate(t, @"HH:mm"), c[@"name"], v[@"title"] ?: @""], @"c": c }];
        }
    for (NSMutableDictionary *c in [MVKhach book]) {
        NSString *r = KHReminder(c);
        if (r) [alerts addObject:@{ @"icon": @"", @"text": [NSString stringWithFormat:@"%@ · %@", r, c[@"name"]], @"c": c }];
    }
    _alerts = alerts;
    _counts = counts;
    NSMutableArray *rows = [NSMutableArray array];
    NSInteger cnt[4] = { 0, 0, 0, 0 };
    for (NSMutableDictionary *c in [MVKhach book]) {
        NSInteger st = [c[@"status"] integerValue];
        cnt[1]++; if (st == 0) cnt[0]++; else if (st == 1) cnt[2]++; else cnt[3]++;
        if (_filter == 0 && st != 0) continue;
        if (_filter == 2 && st != 1) continue;
        if (_filter == 3 && st != 2) continue;
        if (![self _matchQuery:c]) continue;
        [rows addObject:c];
    }
    NSArray *names = @[ @"Đang tìm", @"Tất cả", @"Tạm dừng", @"Đã chốt" ];
    for (NSUInteger k = 0; k < 4; k++) [_seg setTitle:cnt[k] ? [NSString stringWithFormat:@"%@ %ld", names[k], (long)cnt[k]] : names[k] forSegmentAtIndex:k];
    [rows sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSComparisonResult r = [counts[b[@"id"]] compare:counts[a[@"id"]]];
        return r != NSOrderedSame ? r : [b[@"created"] compare:a[@"created"]];
    }];
    _rows = rows;
    [self.tableView reloadData];
}

- (void)_addWith:(NSDictionary *)need {
    MVKhachEditController *e = [MVKhachEditController new];
    if (need) { NSMutableDictionary *c = KHNewCustomer(); [c addEntriesFromDictionary:need]; e.c = c; }
    e.onSave = ^(NSMutableDictionary *c) {
        NSMutableArray *b = [[MVKhach book] mutableCopy];
        if (![b containsObject:c]) [b insertObject:c atIndex:0];
        [MVKhach saveBook:b];
    };
    [self.navigationController pushViewController:e animated:YES];
}

- (void)_fromClipboard:(BOOL)ai {
    NSString *chat = UIPasteboard.generalPasteboard.string;
    if (chat.length < 6) { KHToast(@"Chép đoạn tin nhắn của khách trước"); return; }
    if (!ai) { [self _addWith:[MVKhach parseNeed:chat]]; return; }
    UIAlertController *wait = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"✨ %@ đang đọc…", MVKBAIName()] message:nil preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:wait animated:YES completion:nil];
    __weak typeof(self) ws = self;
    MVKHAIExtract(chat, ^(NSDictionary *need, NSString *err) {
        [wait dismissViewControllerAnimated:YES completion:^{
            __strong typeof(ws) s = ws; if (!s) return;
            NSMutableDictionary *n = [[MVKhach parseNeed:chat] mutableCopy];
            for (NSString *k in need) {
                id v = need[k];
                if ([v isKindOfClass:NSString.class] && ![v length]) continue;
                if ([v isKindOfClass:NSNumber.class] && [v doubleValue] <= 0) continue;
                if ([v isKindOfClass:NSArray.class] && ![v count]) continue;
                n[k] = v;
            }
            if (err) KHToast([NSString stringWithFormat:@"%@ lỗi, dùng bản tự đọc: %@", MVKBAIName(), err]);
            [s _addWith:n];
        }];
    });
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }   // 0 = khách (lên trước), 1 = cần làm
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return s == 1 ? _alerts.count : MAX(_rows.count, (NSUInteger)1); }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (s == 1) return _alerts.count ? @"🔔 Căn gợi ý cần làm" : nil;
    return [NSString stringWithFormat:@"👥 %lu khách", (unsigned long)_rows.count];
}
- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)s { return s == 1 && !_alerts.count ? 0.1 : 32; }
- (CGFloat)tableView:(UITableView *)tv heightForFooterInSection:(NSInteger)s { return 0.1; }

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section == 1) return KHAlertHeight(_alerts[ip.row], tv.bounds.size.width);
    if (!_rows.count) return 60;
    return [KHCustomerCell heightFor:_rows[ip.row] width:tv.bounds.size.width];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section == 1) return KHAlertCell(_alerts[ip.row], tv.bounds.size.width);
    if (!_rows.count) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        c.backgroundColor = UIColor.clearColor;
        c.textLabel.text = [MVKhach book].count ? @"   Không có khách ở mục này" : @"   Bấm ＋ để thêm khách đầu tiên";
        c.textLabel.textColor = UIColor.secondaryLabelColor;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    KHCustomerCell *c = [tv dequeueReusableCellWithIdentifier:@"K"] ?: [[KHCustomerCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"K"];
    c.frame = CGRectMake(0, 0, tv.bounds.size.width, 10);
    NSMutableDictionary *k = _rows[ip.row];
    [c configure:k count:[_counts[k[@"id"]] unsignedIntegerValue]];
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSMutableDictionary *c = ip.section == 1 ? _alerts[ip.row][@"c"] : (_rows.count ? _rows[ip.row] : nil);
    if (!c) return;
    MVKhachDetailController *d = [MVKhachDetailController new];
    d.c = c;
    [self.navigationController pushViewController:d animated:YES];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section != 0 || !_rows.count) return nil;
    NSMutableDictionary *c = _rows[ip.row];
    __weak typeof(self) ws = self;
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Xoá" handler:^(id a, id v, void (^done)(BOOL)) {
        UIAlertController *al = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Xoá khách %@?", c[@"name"]] message:nil preferredStyle:UIAlertControllerStyleAlert];
        [al addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:^(id _) { done(NO); }]];
        [al addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
            NSMutableArray *b = [[MVKhach book] mutableCopy];
            [b removeObject:c];
            [MVKhach saveBook:b];
            [ws _load];
            done(YES);
        }]];
        [ws presentViewController:al animated:YES completion:nil];
    }];
    return [UISwipeActionsConfiguration configurationWithActions:@[ del ]];
}
@end
