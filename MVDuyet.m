#import "MVDuyet.h"
#import "MVStore.h"
#import "MVShared.h"
#import "MVToast.h"
#import <PhotosUI/PhotosUI.h>
#import <Vision/Vision.h>
#import <CoreImage/CoreImage.h>
#import <UserNotifications/UserNotifications.h>

// ---- Dữ liệu -------------------------------------------------------------
// thành viên: { id, name, fb, zalo, note, reg (NSDate), exp (NSDate), pays: [ { d: NSDate, a: số tiền (đồng), m: số tháng, n: ghi chú } ] }

static NSMutableArray<NSMutableDictionary *> *gDBook;

static UIColor *DHex(uint32_t h, CGFloat a) { return [UIColor colorWithRed:((h >> 16) & 255) / 255.0 green:((h >> 8) & 255) / 255.0 blue:(h & 255) / 255.0 alpha:a]; }

static NSString *DMoney(double v) {   // 1800000 → "1.800.000đ"
    NSNumberFormatter *f = [NSNumberFormatter new];
    f.numberStyle = NSNumberFormatterDecimalStyle; f.groupingSeparator = @"."; f.maximumFractionDigits = 0;
    return [[f stringFromNumber:@(llround(v))] stringByAppendingString:@"đ"];
}
static NSString *DShort(double v) {   // 4200000 → "4,2tr" · 300000 → "300k"
    if (v >= 1e6) {
        NSString *s = [NSString stringWithFormat:@"%.1f", v / 1e6];
        if ([s hasSuffix:@".0"]) s = [s substringToIndex:s.length - 2];
        return [[s stringByReplacingOccurrencesOfString:@"." withString:@","] stringByAppendingString:@"tr"];
    }
    if (v >= 1000) return [NSString stringWithFormat:@"%.0fk", v / 1000];
    return [NSString stringWithFormat:@"%.0fđ", v];
}
static double DParseMoney(NSString *s) {   // "300" = 300k · "300k" · "1tr5" · "1.500.000"
    NSString *t = [[s ?: @"" lowercaseString] stringByReplacingOccurrencesOfString:@" " withString:@""];
    if (!t.length) return 0;
    NSRange tr = [t rangeOfString:@"tr"];
    if (tr.location != NSNotFound) {
        double a = [[[t substringToIndex:tr.location] stringByReplacingOccurrencesOfString:@"," withString:@"."] doubleValue];
        NSString *rest = [t substringFromIndex:NSMaxRange(tr)];
        rest = [rest stringByReplacingOccurrencesOfString:@"iệu" withString:@""];
        double b = rest.length ? [rest doubleValue] : 0;
        if (b > 0) { while (b >= 1) b /= 10; }
        return (a + b) * 1e6;
    }
    if ([t hasSuffix:@"k"]) return [[t substringToIndex:t.length - 1] doubleValue] * 1000;
    NSString *digits = [[t componentsSeparatedByCharactersInSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet] componentsJoinedByString:@""];
    double v = digits.doubleValue;
    if (v > 0 && v < 10000) v *= 1000;   // gõ "300" = 300k
    return v;
}
static NSDateFormatter *DFmt(NSString *f) { NSDateFormatter *d = [NSDateFormatter new]; d.dateFormat = f; return d; }
static NSString *DDate(NSDate *d) { return d ? [DFmt(@"dd/MM/yyyy") stringFromDate:d] : @"—"; }
static NSDate *DStartOfDay(NSDate *d) { return [NSCalendar.currentCalendar startOfDayForDate:d ?: [NSDate date]]; }
static NSDate *DAddMonths(NSDate *d, NSInteger m) {
    NSDateComponents *c = [NSDateComponents new]; c.month = m;
    return [NSCalendar.currentCalendar dateByAddingComponents:c toDate:d options:0];
}
static NSInteger DDaysLeft(NSDictionary *m) {   // còn bao nhiêu ngày (âm = đã hết hạn)
    NSDate *e = m[@"exp"];
    if (![e isKindOfClass:NSDate.class]) return -9999;
    return [NSCalendar.currentCalendar components:NSCalendarUnitDay fromDate:DStartOfDay(nil) toDate:DStartOfDay(e) options:0].day;
}
// giá 1 tháng của lần chuyển gần nhất (để tự điền số tiền)
static NSMutableArray<NSMutableDictionary *> *DBook(void);
static double DLastRate(void) {
    NSDate *best = nil; double rate = 0;
    for (NSDictionary *m in DBook()) for (NSDictionary *p in m[@"pays"]) {
        double a = [p[@"a"] doubleValue]; NSInteger mo = MAX(1, [p[@"m"] integerValue]);
        if (a <= 0 || ![p[@"d"] isKindOfClass:NSDate.class]) continue;
        if (!best || [p[@"d"] compare:best] != NSOrderedAscending) { best = p[@"d"]; rate = a / mo; }
    }
    return rate;
}
static double DTotal(NSDictionary *m) { double t = 0; for (NSDictionary *p in m[@"pays"]) t += [p[@"a"] doubleValue]; return t; }
static NSString *DDigits(NSString *s) { return [[s ?: @"" componentsSeparatedByCharactersInSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet] componentsJoinedByString:@""]; }
static void DOpen(NSString *url) {
    NSURL *u = [NSURL URLWithString:url];
    if (u) [UIApplication.sharedApplication openURL:u options:@{} completionHandler:nil];
}

static NSMutableArray<NSMutableDictionary *> *DBook(void) { return [MVDuyet book]; }

// trạng thái: 0 đang dùng · 1 tạm ngưng · 2 đã rời nhóm
static NSInteger DStatus(NSDictionary *m) { return [m[@"status"] integerValue]; }
// màu theo số ngày còn lại: > 30 xanh · 15–30 cam · < 15 (và hết hạn) đỏ
static UIColor *DDaysColor(NSInteger left) {
    if (left == -9999) return UIColor.systemGrayColor;
    return left < 15 ? UIColor.systemRedColor : left <= 30 ? UIColor.systemOrangeColor : UIColor.systemGreenColor;
}
// nhóm lọc: 1 còn hạn (> 30 ngày) · 2 sắp hết (0–30) · 3 hết hạn · 4 tạm ngưng / đã rời
static NSInteger DGroup(NSDictionary *m) {
    if (DStatus(m)) return 4;
    NSInteger d = DDaysLeft(m);
    return d < 0 ? 3 : d <= 30 ? 2 : 1;
}
static NSString *DLeftText(NSDictionary *m) {
    if (DStatus(m) == 1) return @"tạm ngưng";
    if (DStatus(m) == 2) return @"đã rời nhóm";
    NSInteger l = DDaysLeft(m);
    return l == -9999 ? @"chưa có hạn" : l < 0 ? [NSString stringWithFormat:@"hết hạn %ld ngày", (long)-l] : l == 0 ? @"hết hạn hôm nay" : [NSString stringWithFormat:@"còn %ld ngày", (long)l];
}
static NSString *DFold(NSString *s) {   // bỏ dấu tiếng Việt
    NSString *t = [[s ?: @"" stringByReplacingOccurrencesOfString:@"đ" withString:@"d"] stringByReplacingOccurrencesOfString:@"Đ" withString:@"D"];
    return [t stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:[NSLocale localeWithLocaleIdentifier:@"vi_VN"]];
}
// link FB rút gọn để hiện: bỏ https://, www., m., đoạn ?… phía sau
static NSString *DFBShort(NSString *u) {
    NSString *t = u ?: @"";
    NSRange q = [t rangeOfString:@"?"]; if (q.location != NSNotFound) t = [t substringToIndex:q.location];
    for (NSString *p in @[ @"https://", @"http://", @"www.", @"m.", @"web." ]) if ([t.lowercaseString hasPrefix:p]) t = [t substringFromIndex:p.length];
    while ([t hasSuffix:@"/"]) t = [t substringToIndex:t.length - 1];
    return t;
}
static NSString *DFBKey(NSString *u) { return DFBShort(u).lowercaseString; }
static NSString *DRemindText(NSDictionary *m) {
    NSInteger left = DDaysLeft(m);
    return left >= 0
        ? [NSString stringWithFormat:@"Chào %@, gói duyệt bài tự động trong nhóm của bạn sẽ hết hạn ngày %@ (còn %ld ngày). Bạn gia hạn thêm để bài vẫn được duyệt tự động nhé!", m[@"name"], DDate(m[@"exp"]), (long)left]
        : [NSString stringWithFormat:@"Chào %@, gói duyệt bài tự động trong nhóm của bạn đã hết hạn ngày %@. Bạn gia hạn thêm để bài tiếp tục được duyệt tự động nhé!", m[@"name"], DDate(m[@"exp"])];
}
static NSString *DZaloPhone(NSDictionary *m) {
    NSString *ph = DDigits(m[@"zalo"]);
    if ([ph hasPrefix:@"84"]) ph = [@"0" stringByAppendingString:[ph substringFromIndex:2]];
    return ph;
}

// ---- VietQR (chuẩn EMVCo / NAPAS, tự tạo không cần mạng) -------------------

static NSArray<NSArray<NSString *> *> *DBanks(void) {   // tên hiện · mã BIN
    return @[ @[ @"Vietcombank", @"970436" ], @[ @"VietinBank", @"970415" ], @[ @"BIDV", @"970418" ], @[ @"Agribank", @"970405" ],
              @[ @"MB Bank", @"970422" ], @[ @"Techcombank", @"970407" ], @[ @"ACB", @"970416" ], @[ @"VPBank", @"970432" ],
              @[ @"TPBank", @"970423" ], @[ @"Sacombank", @"970403" ], @[ @"VIB", @"970441" ], @[ @"SHB", @"970443" ],
              @[ @"HDBank", @"970437" ], @[ @"OCB", @"970448" ], @[ @"MSB", @"970426" ], @[ @"SeABank", @"970440" ],
              @[ @"Eximbank", @"970431" ], @[ @"LPBank", @"970449" ], @[ @"Nam A Bank", @"970428" ], @[ @"Bac A Bank", @"970409" ],
              @[ @"Cake by VPBank", @"546034" ], @[ @"Timo", @"963388" ], @[ @"KienlongBank", @"970452" ], @[ @"PVcomBank", @"970412" ] ];
}
static NSString *DTLV(NSString *tag, NSString *v) { return [NSString stringWithFormat:@"%@%02lu%@", tag, (unsigned long)v.length, v]; }
static NSString *DVietQR(NSString *bin, NSString *acc, double amount, NSString *info) {
    NSString *acct = [DTLV(@"00", bin) stringByAppendingString:DTLV(@"01", acc)];
    NSString *mai = [[DTLV(@"00", @"A000000727") stringByAppendingString:DTLV(@"01", acct)] stringByAppendingString:DTLV(@"02", @"QRIBFTTA")];
    NSMutableString *s = [NSMutableString string];
    [s appendString:DTLV(@"00", @"01")];
    [s appendString:DTLV(@"01", amount > 0 ? @"12" : @"11")];
    [s appendString:DTLV(@"38", mai)];
    [s appendString:DTLV(@"53", @"704")];
    if (amount > 0) [s appendString:DTLV(@"54", [NSString stringWithFormat:@"%.0f", amount])];
    [s appendString:DTLV(@"58", @"VN")];
    if (info.length) [s appendString:DTLV(@"62", DTLV(@"08", info))];
    [s appendString:@"6304"];
    NSData *d = [s dataUsingEncoding:NSUTF8StringEncoding];
    const uint8_t *b = d.bytes; uint16_t crc = 0xFFFF;
    for (NSUInteger i = 0; i < d.length; i++) {
        crc ^= (uint16_t)b[i] << 8;
        for (int k = 0; k < 8; k++) crc = (crc & 0x8000) ? (uint16_t)((crc << 1) ^ 0x1021) : (uint16_t)(crc << 1);
    }
    [s appendFormat:@"%04X", crc];
    return s;
}
static UIImage *DQRImage(NSString *payload, CGFloat side) {
    CIFilter *f = [CIFilter filterWithName:@"CIQRCodeGenerator"];
    [f setValue:[payload dataUsingEncoding:NSUTF8StringEncoding] forKey:@"inputMessage"];
    [f setValue:@"M" forKey:@"inputCorrectionLevel"];
    CIImage *ci = f.outputImage;
    if (!ci) return nil;
    CGFloat sc = floor(side / ci.extent.size.width);
    ci = [ci imageByApplyingTransform:CGAffineTransformMakeScale(sc, sc)];
    CGImageRef cg = [[CIContext contextWithOptions:nil] createCGImage:ci fromRect:ci.extent];
    UIImage *img = cg ? [UIImage imageWithCGImage:cg] : nil;
    if (cg) CGImageRelease(cg);
    return img;
}
// nội dung CK: chữ không dấu, tối đa 25 ký tự
static NSString *DQRInfo(NSString *s) {
    NSString *t = [[DFold(s) componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 "].invertedSet] componentsJoinedByString:@""];
    return t.length > 25 ? [t substringToIndex:25] : t;
}

// ---- Đọc ảnh bill chuyển khoản ------------------------------------------

static void DReadBill(UIImage *img, void (^done)(double amount, NSDate *date)) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        __block NSMutableArray<NSString *> *lines = [NSMutableArray array];
        VNRecognizeTextRequest *rq = [[VNRecognizeTextRequest alloc] initWithCompletionHandler:^(VNRequest *r, NSError *e) {
            for (VNRecognizedTextObservation *o in r.results) { NSString *t = [o topCandidates:1].firstObject.string; if (t) [lines addObject:t]; }
        }];
        rq.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
        rq.usesLanguageCorrection = NO;
        CGImageRef cg = img.CGImage;
        if (cg) [[[VNImageRequestHandler alloc] initWithCGImage:cg options:@{}] performRequests:@[ rq ] error:nil];
        double best = 0; NSInteger bestScore = -1; NSDate *date = nil;
        NSRegularExpression *num = [NSRegularExpression regularExpressionWithPattern:@"([+-]?\\s?\\d{1,3}(?:[.,]\\d{3})+|\\d{4,9})\\s*(VND|VNĐ|vnd|vnđ|đ|d\\b)?" options:0 error:nil];
        NSRegularExpression *dt = [NSRegularExpression regularExpressionWithPattern:@"(\\d{1,2})[/.-](\\d{1,2})[/.-](\\d{4})" options:0 error:nil];
        for (NSString *ln in lines) {
            NSString *low = DFold(ln).lowercaseString;
            if (!date) {
                NSTextCheckingResult *m = [dt firstMatchInString:ln options:0 range:NSMakeRange(0, ln.length)];
                if (m) {
                    NSDateComponents *c = [NSDateComponents new];
                    c.day = [ln substringWithRange:[m rangeAtIndex:1]].integerValue; c.month = [ln substringWithRange:[m rangeAtIndex:2]].integerValue;
                    c.year = [ln substringWithRange:[m rangeAtIndex:3]].integerValue;
                    if (c.month >= 1 && c.month <= 12 && c.day >= 1 && c.day <= 31) date = [NSCalendar.currentCalendar dateFromComponents:c];
                }
            }
            BOOL moneyLine = [low containsString:@"so tien"] || [low containsString:@"amount"] || [low containsString:@"vnd"] || [low containsString:@"chuyen"];
            for (NSTextCheckingResult *m in [num matchesInString:ln options:0 range:NSMakeRange(0, ln.length)]) {
                NSString *raw = [ln substringWithRange:[m rangeAtIndex:1]];
                BOOL grouped = [raw rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@".,"]].location != NSNotFound;
                BOOL cur = [m rangeAtIndex:2].location != NSNotFound;
                if (!grouped && !cur) continue;   // số tài khoản, mã giao dịch…
                double v = DDigits(raw).doubleValue;
                if (v < 1000 || v > 1e9) continue;
                NSInteger score = (cur ? 2 : 0) + (moneyLine ? 1 : 0) + ([raw hasPrefix:@"+"] || [raw hasPrefix:@"-"] ? 1 : 0);
                if (score > bestScore || (score == bestScore && v > best)) { bestScore = score; best = v; }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{ done(best, date); });
    });
}

@implementation MVDuyet

+ (void)setBook:(id)raw {
    NSMutableArray *b = [NSMutableArray array];
    if ([raw isKindOfClass:NSArray.class])
        for (NSDictionary *d in raw) {
            if (![d isKindOfClass:NSDictionary.class]) continue;
            NSMutableDictionary *m = [d mutableCopy];
            NSMutableArray *pays = [NSMutableArray array];
            for (NSDictionary *p in [d[@"pays"] isKindOfClass:NSArray.class] ? d[@"pays"] : @[]) if ([p isKindOfClass:NSDictionary.class]) [pays addObject:[p mutableCopy]];
            m[@"pays"] = pays;
            if (!m[@"id"]) m[@"id"] = NSUUID.UUID.UUIDString;
            [b addObject:m];
        }
    gDBook = b;
}

+ (NSMutableArray<NSMutableDictionary *> *)book {
    if (!gDBook) {   // trong app: đọc settings.plist (SpringBoard ghi khi mở bảng)
        NSString *p = [MVClientHome() stringByAppendingPathComponent:@"tmp/" kMVClientDirName "/settings.plist"];
        [self setBook:[NSDictionary dictionaryWithContentsOfFile:p][@"allPrefs"][@"duyetBook"]];
    }
    return gDBook;
}

+ (void)save {
    NSMutableArray *plain = [NSMutableArray array];
    for (NSDictionary *m in [self book]) {
        NSMutableDictionary *d = [m mutableCopy];
        NSMutableArray *pays = [NSMutableArray array];
        for (NSDictionary *p in m[@"pays"]) [pays addObject:[p copy]];
        d[@"pays"] = pays;
        for (NSString *k in d.allKeys) if ([d[k] isKindOfClass:NSNull.class]) [d removeObjectForKey:k];
        [plain addObject:d];
    }
    [[MVStore shared] setSharedPref:@"duyetBook" value:plain];
    [self refreshReminders];
}

+ (NSUInteger)expiringSoonCount {
    NSUInteger n = 0;
    for (NSDictionary *m in [self book]) { NSInteger g = DGroup(m); if (g == 2 || g == 3) n++; }
    return n;
}

static NSDictionary *gDBank;
+ (void)setBank:(id)raw { gDBank = [raw isKindOfClass:NSDictionary.class] ? raw : @{}; }
+ (NSDictionary *)bank {
    if (!gDBank) {
        NSString *p = [MVClientHome() stringByAppendingPathComponent:@"tmp/" kMVClientDirName "/settings.plist"];
        [self setBank:[NSDictionary dictionaryWithContentsOfFile:p][@"allPrefs"][@"duyetBank"]];
    }
    return gDBank;
}

// Thông báo nhắc hạn: 30 / 15 / 7 / 3 / 1 ngày trước, ngày hết hạn và 1 ngày sau, lúc 9 giờ sáng.
// Mỗi thông báo mang số đỏ trên icon = số người sắp hết / hết hạn vào ngày đó.
// Chỉ hỏi quyền khi iOS chưa ghi nhận (và chỉ hỏi 1 lần): đã cho phép thì đặt lịch luôn, không hỏi lại.
+ (void)refreshReminders {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:kMVDuyetAppID]) return;
    UNUserNotificationCenter *c = UNUserNotificationCenter.currentNotificationCenter;
    [c getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *st) {
        dispatch_async(dispatch_get_main_queue(), ^{
            UNAuthorizationStatus s = st.authorizationStatus;
            BOOL ok = s == UNAuthorizationStatusAuthorized || s == UNAuthorizationStatusProvisional;
            [self _setNotifOK:ok];
            if (ok) { [self _schedule]; return; }
            if (s == UNAuthorizationStatusDenied) return;
            NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
            if ([ud boolForKey:@"duyetNotifAsked"]) return;   // đã hỏi rồi: không hỏi lại mỗi lần mở
            [ud setBool:YES forKey:@"duyetNotifAsked"];
            [c requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound | UNAuthorizationOptionBadge
                             completionHandler:^(BOOL granted, NSError *e) {
                dispatch_async(dispatch_get_main_queue(), ^{ [self _setNotifOK:granted]; if (granted) [self _schedule]; });
            }];
        });
    }];
}
// báo cho SpringBoard biết app có gửi được thông báo không (không được thì SB báo thay)
+ (void)_setNotifOK:(BOOL)ok {
    static int last = -1;
    if (last == ok) return;
    last = ok;
    [[MVStore shared] setSharedPref:@"duyetNotifOK" value:@(ok)];
}

// SpringBoard: mỗi giờ. Đặt số đỏ trên icon app Phê duyệt; nếu app không gửi được thông báo
// thì từ 8 giờ sáng hiện 1 toast/ngày khi có người tới mốc 30 / 15 / 7 / 3 / 1 / 0 ngày hoặc vừa hết hạn.
static BOOL gDNotifOK;
+ (void)setNotifOK:(BOOL)ok { gDNotifOK = ok; }
+ (void)sbDailyCheck {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSUInteger n = [self expiringSoonCount];
        Class ac = NSClassFromString(@"SBApplicationController");
        id ctl = [ac respondsToSelector:@selector(sharedInstance)] ? [ac performSelector:@selector(sharedInstance)] : nil;
        id app = [ctl respondsToSelector:@selector(applicationWithBundleIdentifier:)] ? [ctl performSelector:@selector(applicationWithBundleIdentifier:) withObject:kMVDuyetAppID] : nil;
        if (!gDNotifOK && [app respondsToSelector:@selector(setBadgeValue:)]) [app performSelector:@selector(setBadgeValue:) withObject:n ? @(n) : nil];
        if (gDNotifOK) return;
        NSCalendar *cal = NSCalendar.currentCalendar;
        if ([cal component:NSCalendarUnitHour fromDate:[NSDate date]] < 8) return;
        NSString *today = [DFmt(@"yyyy-MM-dd") stringFromDate:[NSDate date]];
        NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
        if ([[ud stringForKey:@"duyetToastDay"] isEqualToString:today]) return;
        NSMutableArray *names = [NSMutableArray array];
        for (NSDictionary *m in [self book]) {
            if (DStatus(m)) continue;
            NSInteger l = DDaysLeft(m);
            if (l == 30 || l == 15 || l == 7 || l == 3 || l == 1 || l == 0 || l == -1)
                [names addObject:[NSString stringWithFormat:@"%@ (%@)", m[@"name"], DLeftText(m)]];
        }
        if (!names.count) return;
        [ud setObject:today forKey:@"duyetToastDay"];
        [MVToast showMessage:[NSString stringWithFormat:@"📣 Hạn duyệt bài: %@", [names componentsJoinedByString:@", "]]];
    });
}
+ (void)_schedule {
    UNUserNotificationCenter *c = UNUserNotificationCenter.currentNotificationCenter;
    [c removeAllPendingNotificationRequests];
    NSCalendar *cal = NSCalendar.currentCalendar;
    NSDate *today = DStartOfDay(nil);
    NSArray *active = [[self book] filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *m, id b) {
        return !DStatus(m) && [m[@"exp"] isKindOfClass:NSDate.class]; }]];
    [UIApplication sharedApplication].applicationIconBadgeNumber = [self expiringSoonCount];
    NSMutableArray *reqs = [NSMutableArray array];   // {date, m, before}
    for (NSDictionary *m in active) {
        NSDate *exp = DStartOfDay(m[@"exp"]);
        for (NSNumber *b in @[ @30, @15, @7, @3, @1, @0, @-1 ]) {
            NSDate *d = [cal dateByAddingUnit:NSCalendarUnitDay value:-b.integerValue toDate:exp options:0];
            NSDate *fire = [cal dateBySettingHour:9 minute:0 second:0 ofDate:d options:0];
            if ([fire compare:[NSDate date]] != NSOrderedDescending) continue;
            [reqs addObject:@{ @"d": fire, @"day": d, @"m": m, @"b": b }];
        }
    }
    [reqs sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [a[@"d"] compare:b[@"d"]]; }];
    if (reqs.count > 60) [reqs removeObjectsInRange:NSMakeRange(60, reqs.count - 60)];   // iOS giữ tối đa 64
    for (NSDictionary *r in reqs) {
        NSDictionary *m = r[@"m"]; NSInteger b = [r[@"b"] integerValue];
        NSInteger badge = 0;
        for (NSDictionary *x in active)
            if ([cal components:NSCalendarUnitDay fromDate:r[@"day"] toDate:DStartOfDay(x[@"exp"]) options:0].day <= 30) badge++;
        UNMutableNotificationContent *ct = [UNMutableNotificationContent new];
        ct.title = b < 0 ? @"🔴 Đã hết hạn duyệt bài" : b < 15 ? @"🔴 Sắp hết hạn duyệt bài" : @"🟠 Sắp hết hạn duyệt bài";
        ct.body = b < 0 ? [NSString stringWithFormat:@"%@ đã hết hạn từ %@. Mở để nhắc gia hạn.", m[@"name"], DDate(m[@"exp"])]
                : b == 0 ? [NSString stringWithFormat:@"%@ hết hạn hôm nay (%@).", m[@"name"], DDate(m[@"exp"])]
                : [NSString stringWithFormat:@"%@ còn %ld ngày (hết hạn %@).", m[@"name"], (long)b, DDate(m[@"exp"])];
        ct.sound = UNNotificationSound.defaultSound;
        ct.badge = @(badge);
        NSDateComponents *dc = [cal components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay | NSCalendarUnitHour | NSCalendarUnitMinute fromDate:r[@"d"]];
        UNCalendarNotificationTrigger *t = [UNCalendarNotificationTrigger triggerWithDateMatchingComponents:dc repeats:NO];
        [c addNotificationRequest:[UNNotificationRequest requestWithIdentifier:[NSString stringWithFormat:@"duyet-%@-%ld", m[@"id"], (long)b] content:ct trigger:t] withCompletionHandler:nil];
    }
    (void)today;
}
@end

// ---- Lưới chọn tháng 1–12 -------------------------------------------------

@interface MVDMonthGrid : UIView
@property (nonatomic) NSInteger months;
@property (nonatomic, copy) void (^onChange)(NSInteger m);
@end
@implementation MVDMonthGrid {
    NSMutableArray<UIButton *> *_b;
}
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        _b = [NSMutableArray array];
        _months = 1;
        for (NSInteger k = 1; k <= 12; k++) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
            b.titleLabel.numberOfLines = 2; b.titleLabel.textAlignment = NSTextAlignmentCenter;
            b.layer.cornerRadius = 10; b.tag = k;
            [b addTarget:self action:@selector(_tap:) forControlEvents:UIControlEventTouchUpInside];
            [self addSubview:b]; [_b addObject:b];
        }
        [self.heightAnchor constraintEqualToConstant:44 * 2 + 8].active = YES;
        [self _paint];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat gap = 8, w = (self.bounds.size.width - 5 * gap) / 6, h = 44;
    for (UIButton *b in _b) { NSInteger k = b.tag - 1; b.frame = CGRectMake((k % 6) * (w + gap), (k / 6) * (h + gap), w, h); }
}
- (void)setMonths:(NSInteger)m { _months = MAX(1, MIN(12, m)); [self _paint]; }
- (void)_tap:(UIButton *)b { self.months = b.tag; [[UISelectionFeedbackGenerator new] selectionChanged]; if (self.onChange) self.onChange(self.months); }
- (void)_paint {
    for (UIButton *b in _b) {
        BOOL on = b.tag == _months;
        UIColor *fg = on ? UIColor.whiteColor : UIColor.labelColor, *sub = on ? [UIColor colorWithWhite:1 alpha:0.8] : UIColor.secondaryLabelColor;
        NSMutableAttributedString *t = [[NSMutableAttributedString alloc] initWithString:[NSString stringWithFormat:@"%ld\n", (long)b.tag]
            attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:17 weight:UIFontWeightBold], NSForegroundColorAttributeName: fg }];
        [t appendAttributedString:[[NSAttributedString alloc] initWithString:@"tháng" attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:9 weight:UIFontWeightMedium], NSForegroundColorAttributeName: sub }]];
        [b setAttributedTitle:t forState:UIControlStateNormal];
        b.backgroundColor = on ? UIColor.systemGreenColor : UIColor.tertiarySystemFillColor;
        b.layer.shadowColor = UIColor.systemGreenColor.CGColor; b.layer.shadowOpacity = on ? 0.35 : 0; b.layer.shadowRadius = 5; b.layer.shadowOffset = CGSizeMake(0, 2);
    }
}
@end

// ---- Form chung: thẻ + hàng có icon --------------------------------------

static UIView *DIconTile(NSString *sf, UIColor *c) {
    UIView *t = [UIView new];
    t.backgroundColor = c; t.layer.cornerRadius = 7;
    UIImageView *iv = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:sf withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightSemibold]]];
    iv.tintColor = UIColor.whiteColor; iv.contentMode = UIViewContentModeCenter;
    iv.translatesAutoresizingMaskIntoConstraints = NO; t.translatesAutoresizingMaskIntoConstraints = NO;
    [t addSubview:iv];
    [NSLayoutConstraint activateConstraints:@[ [t.widthAnchor constraintEqualToConstant:30], [t.heightAnchor constraintEqualToConstant:30],
        [iv.centerXAnchor constraintEqualToAnchor:t.centerXAnchor], [iv.centerYAnchor constraintEqualToAnchor:t.centerYAnchor] ]];
    return t;
}
static UIStackView *DRow(NSArray<UIView *> *views) {
    UIStackView *r = [[UIStackView alloc] initWithArrangedSubviews:views];
    r.spacing = 12; r.alignment = UIStackViewAlignmentCenter;
    r.layoutMarginsRelativeArrangement = YES; r.layoutMargins = UIEdgeInsetsMake(8, 14, 8, 14);
    [r.heightAnchor constraintGreaterThanOrEqualToConstant:52].active = YES;
    return r;
}
static UITextField *DField(NSString *ph, NSString *val, UIKeyboardType kt) {
    UITextField *f = [UITextField new];
    f.placeholder = ph; f.text = val; f.keyboardType = kt;
    f.font = [UIFont systemFontOfSize:16];
    f.clearButtonMode = UITextFieldViewModeWhileEditing;
    [f setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    return f;
}
static UILabel *DLabel(NSString *t, CGFloat size, UIFontWeight w, UIColor *c) {
    UILabel *l = [UILabel new]; l.text = t; l.font = [UIFont systemFontOfSize:size weight:w]; l.textColor = c; l.numberOfLines = 0;
    return l;
}
static UIDatePicker *DPicker(NSDate *val) {
    UIDatePicker *p = [UIDatePicker new];
    p.datePickerMode = UIDatePickerModeDate;
    if (@available(iOS 14.0, *)) p.preferredDatePickerStyle = UIDatePickerStyleCompact;
    p.locale = [NSLocale localeWithLocaleIdentifier:@"vi_VN"];
    p.tintColor = UIColor.systemGreenColor;
    p.date = val ?: [NSDate date];
    return p;
}

@interface MVDFormController : UIViewController <PHPickerViewControllerDelegate>
@property (nonatomic, strong) UIStackView *stack;
@property (nonatomic, strong) UIDatePicker *billDate;   // ngày điền từ ảnh bill
@property (nonatomic, strong) UITextField *amt;
@property (nonatomic) BOOL amtTouched;
@property (nonatomic, strong) UIStackView *summary;   // thẻ tóm tắt (xanh)
- (UIStackView *)section:(NSString *)title;           // thẻ trắng bo góc dưới tiêu đề nhỏ; trả về chỗ thêm hàng
- (void)addRow:(UIView *)row to:(UIStackView *)card;
- (UITextField *)fieldIn:(UIStackView *)card icon:(NSString *)sf color:(UIColor *)c placeholder:(NSString *)ph value:(NSString *)v kb:(UIKeyboardType)kt;
- (UIDatePicker *)dateIn:(UIStackView *)card icon:(NSString *)sf color:(UIColor *)c title:(NSString *)t value:(NSDate *)d;
- (void)amountIn:(UIStackView *)card;                 // ô tiền + nút nhanh 100k…1tr
- (void)billIn:(UIStackView *)card;                   // nút 📷 Đọc ảnh bill chuyển khoản
- (void)addSummary;
- (void)setSummaryRows:(NSArray<NSArray<NSString *> *> *)rows;   // [[nhãn, giá trị, nổi?]]
- (void)addSaveButton:(NSString *)title;
- (void)refresh;                                      // lớp con: tính lại tóm tắt
- (void)save;
@end
@implementation MVDFormController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Huỷ" style:UIBarButtonItemStylePlain target:self action:@selector(_cancel)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(save)];
    self.navigationItem.rightBarButtonItem.tintColor = UIColor.systemGreenColor;
    UIScrollView *sc = [UIScrollView new];
    sc.translatesAutoresizingMaskIntoConstraints = NO;
    sc.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    sc.alwaysBounceVertical = YES;
    [self.view addSubview:sc];
    _stack = [UIStackView new];
    _stack.axis = UILayoutConstraintAxisVertical; _stack.spacing = 6;
    _stack.translatesAutoresizingMaskIntoConstraints = NO;
    [sc addSubview:_stack];
    [NSLayoutConstraint activateConstraints:@[
        [sc.topAnchor constraintEqualToAnchor:self.view.topAnchor], [sc.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [sc.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor], [sc.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_stack.topAnchor constraintEqualToAnchor:sc.contentLayoutGuide.topAnchor constant:6],
        [_stack.bottomAnchor constraintEqualToAnchor:sc.contentLayoutGuide.bottomAnchor constant:-30],
        [_stack.leadingAnchor constraintEqualToAnchor:sc.frameLayoutGuide.leadingAnchor constant:16],
        [_stack.trailingAnchor constraintEqualToAnchor:sc.frameLayoutGuide.trailingAnchor constant:-16],
    ]];
}
- (UIStackView *)section:(NSString *)title {
    if (title.length) {
        UILabel *h = DLabel(title.uppercaseString, 12, UIFontWeightSemibold, UIColor.secondaryLabelColor);
        UIStackView *wrap = [[UIStackView alloc] initWithArrangedSubviews:@[ h ]];
        wrap.layoutMarginsRelativeArrangement = YES; wrap.layoutMargins = UIEdgeInsetsMake(14, 14, 0, 14);
        [_stack addArrangedSubview:wrap];
    }
    UIStackView *card = [UIStackView new];
    card.axis = UILayoutConstraintAxisVertical;
    UIView *bg = [UIView new]; bg.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor; bg.layer.cornerRadius = 14;
    bg.translatesAutoresizingMaskIntoConstraints = NO;
    if (@available(iOS 14.0, *)) {}
    [card insertSubview:bg atIndex:0];
    [NSLayoutConstraint activateConstraints:@[ [bg.topAnchor constraintEqualToAnchor:card.topAnchor], [bg.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],
        [bg.leadingAnchor constraintEqualToAnchor:card.leadingAnchor], [bg.trailingAnchor constraintEqualToAnchor:card.trailingAnchor] ]];
    [_stack addArrangedSubview:card];
    return card;
}
- (void)addRow:(UIView *)row to:(UIStackView *)card {
    if (card.arrangedSubviews.count) {   // đường kẻ mảnh giữa các hàng (thụt vào sau icon)
        UIView *line = [UIView new];
        UIView *hair = [UIView new]; hair.backgroundColor = UIColor.separatorColor; hair.translatesAutoresizingMaskIntoConstraints = NO;
        [line addSubview:hair];
        [NSLayoutConstraint activateConstraints:@[ [line.heightAnchor constraintEqualToConstant:0.5], [hair.topAnchor constraintEqualToAnchor:line.topAnchor],
            [hair.bottomAnchor constraintEqualToAnchor:line.bottomAnchor], [hair.trailingAnchor constraintEqualToAnchor:line.trailingAnchor],
            [hair.leadingAnchor constraintEqualToAnchor:line.leadingAnchor constant:56] ]];
        [card addArrangedSubview:line];
    }
    [card addArrangedSubview:row];
}
- (UITextField *)fieldIn:(UIStackView *)card icon:(NSString *)sf color:(UIColor *)c placeholder:(NSString *)ph value:(NSString *)v kb:(UIKeyboardType)kt {
    UITextField *f = DField(ph, v, kt);
    [self addRow:DRow(@[ DIconTile(sf, c), f ]) to:card];
    return f;
}
- (UIDatePicker *)dateIn:(UIStackView *)card icon:(NSString *)sf color:(UIColor *)c title:(NSString *)t value:(NSDate *)d {
    UIDatePicker *p = DPicker(d);
    [p addTarget:self action:@selector(refresh) forControlEvents:UIControlEventValueChanged];
    UILabel *l = DLabel(t, 16, UIFontWeightRegular, UIColor.labelColor);
    [l setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [self addRow:DRow(@[ DIconTile(sf, c), l, p ]) to:card];
    return p;
}
- (void)amountIn:(UIStackView *)card {
    _amt = DField(@"Số tiền (300 = 300k, 1tr5…)", nil, UIKeyboardTypeDefault);
    _amt.font = [UIFont systemFontOfSize:20 weight:UIFontWeightSemibold];
    _amt.autocorrectionType = UITextAutocorrectionTypeNo;
    [_amt addTarget:self action:@selector(_amtEdited) forControlEvents:UIControlEventEditingChanged];
    [self addRow:DRow(@[ DIconTile(@"banknote.fill", UIColor.systemGreenColor), _amt ]) to:card];
    UIStackView *chips = [UIStackView new];
    chips.spacing = 8; chips.distribution = UIStackViewDistributionFillEqually;
    chips.layoutMarginsRelativeArrangement = YES; chips.layoutMargins = UIEdgeInsetsMake(0, 14, 12, 14);
    for (NSString *t in @[ @"100k", @"200k", @"300k", @"500k", @"1tr" ]) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:t forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
        b.tintColor = UIColor.systemGreenColor;
        b.backgroundColor = [UIColor.systemGreenColor colorWithAlphaComponent:0.13]; b.layer.cornerRadius = 8;
        [b.heightAnchor constraintEqualToConstant:32].active = YES;
        [b addTarget:self action:@selector(_chip:) forControlEvents:UIControlEventTouchUpInside];
        [chips addArrangedSubview:b];
    }
    [card addArrangedSubview:chips];
}
- (void)_chip:(UIButton *)b {
    _amt.text = [b titleForState:UIControlStateNormal]; _amtTouched = YES;
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [self refresh];
}
- (void)_amtEdited { _amtTouched = YES; [self refresh]; }
- (void)addSummary {
    _summary = [UIStackView new];
    _summary.axis = UILayoutConstraintAxisVertical; _summary.spacing = 8;
    _summary.layoutMarginsRelativeArrangement = YES; _summary.layoutMargins = UIEdgeInsetsMake(14, 16, 14, 16);
    UIView *bg = [UIView new];
    bg.backgroundColor = [UIColor.systemGreenColor colorWithAlphaComponent:0.12]; bg.layer.cornerRadius = 14;
    bg.layer.borderWidth = 1; bg.layer.borderColor = [UIColor.systemGreenColor colorWithAlphaComponent:0.35].CGColor;
    bg.translatesAutoresizingMaskIntoConstraints = NO;
    [_summary insertSubview:bg atIndex:0];
    [NSLayoutConstraint activateConstraints:@[ [bg.topAnchor constraintEqualToAnchor:_summary.topAnchor], [bg.bottomAnchor constraintEqualToAnchor:_summary.bottomAnchor],
        [bg.leadingAnchor constraintEqualToAnchor:_summary.leadingAnchor], [bg.trailingAnchor constraintEqualToAnchor:_summary.trailingAnchor] ]];
    [_stack setCustomSpacing:18 afterView:_stack.arrangedSubviews.lastObject];
    [_stack addArrangedSubview:_summary];
}
- (void)setSummaryRows:(NSArray<NSArray<NSString *> *> *)rows {
    for (UIView *v in _summary.arrangedSubviews.copy) [v removeFromSuperview];
    for (NSArray *r in rows) {
        BOOL big = r.count > 2;
        UILabel *k = DLabel(r[0], 15, UIFontWeightRegular, UIColor.secondaryLabelColor);
        UILabel *v = DLabel(r[1], big ? 19 : 15, big ? UIFontWeightBold : UIFontWeightSemibold, big ? UIColor.systemGreenColor : UIColor.labelColor);
        v.textAlignment = NSTextAlignmentRight;
        [k setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[ k, v ]];
        row.alignment = UIStackViewAlignmentFirstBaseline;
        [_summary addArrangedSubview:row];
    }
}
- (void)addSaveButton:(NSString *)title {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightBold];
    b.tintColor = UIColor.whiteColor; b.backgroundColor = UIColor.systemGreenColor; b.layer.cornerRadius = 14;
    [b.heightAnchor constraintEqualToConstant:52].active = YES;
    [b addTarget:self action:@selector(save) forControlEvents:UIControlEventTouchUpInside];
    [_stack setCustomSpacing:16 afterView:_stack.arrangedSubviews.lastObject];
    [_stack addArrangedSubview:b];
}
- (void)billIn:(UIStackView *)card {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:@"Đọc ảnh bill chuyển khoản (tự điền tiền + ngày)" forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    b.titleLabel.adjustsFontSizeToFitWidth = YES; b.titleLabel.minimumScaleFactor = 0.75;
    b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    b.tintColor = UIColor.systemBlueColor;
    [b addTarget:self action:@selector(_pickBill) forControlEvents:UIControlEventTouchUpInside];
    [self addRow:DRow(@[ DIconTile(@"doc.text.viewfinder", UIColor.systemIndigoColor), b ]) to:card];
}
- (void)_pickBill {
    PHPickerConfiguration *cf = [PHPickerConfiguration new];
    cf.filter = PHPickerFilter.imagesFilter; cf.selectionLimit = 1;
    PHPickerViewController *pk = [[PHPickerViewController alloc] initWithConfiguration:cf];
    pk.delegate = self;
    [self presentViewController:pk animated:YES completion:nil];
}
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    NSItemProvider *ip = results.firstObject.itemProvider;
    if (![ip canLoadObjectOfClass:UIImage.class]) return;
    [MVToast showMessage:@"📷 Đang đọc ảnh bill…"];
    __weak typeof(self) ws = self;
    [ip loadObjectOfClass:UIImage.class completionHandler:^(UIImage *img, NSError *e) {
        if (![img isKindOfClass:UIImage.class]) return;
        DReadBill(img, ^(double amount, NSDate *date) {
            __strong typeof(ws) s = ws; if (!s) return;
            if (amount > 0) { s.amt.text = DMoney(amount); s.amtTouched = YES; }
            if (date && s.billDate) s.billDate.date = date;
            [s refresh];
            [MVToast showMessage:amount > 0 ? [NSString stringWithFormat:@"✅ Đọc được %@%@", DMoney(amount), date ? [@" · " stringByAppendingString:DDate(date)] : @""]
                                            : @"⚠️ Không đọc được số tiền, nhập tay giúp mình"];
        });
    }];
}
- (void)refresh {}
- (void)save {}
- (void)_cancel { [self.view endEditing:YES]; [self dismissViewControllerAnimated:YES completion:nil]; }
@end

// ---- Gia hạn --------------------------------------------------------------

@interface MVDRenewController : MVDFormController
@property (nonatomic, strong) NSMutableDictionary *m;
@property (nonatomic, copy) void (^done)(void);
@end
@implementation MVDRenewController {
    MVDMonthGrid *_grid; UITextField *_note; UIDatePicker *_paid;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Gia hạn";
    // đầu trang: tên + hạn hiện tại
    NSInteger left = DDaysLeft(self.m);
    UIColor *col = DDaysColor(left);
    UIStackView *card = [self section:nil];
    UILabel *nm = DLabel(self.m[@"name"] ?: @"", 18, UIFontWeightBold, UIColor.labelColor);
    UILabel *st = DLabel(left == -9999 ? @"Chưa có hạn" : left >= 0 ? [NSString stringWithFormat:@"Hết hạn %@ · còn %ld ngày", DDate(self.m[@"exp"]), (long)left]
                                                    : [NSString stringWithFormat:@"Đã hết hạn %@ · gia hạn sẽ tính từ hôm nay", DDate(self.m[@"exp"])], 13, UIFontWeightMedium, col);
    UIStackView *txt = [[UIStackView alloc] initWithArrangedSubviews:@[ nm, st ]]; txt.axis = UILayoutConstraintAxisVertical; txt.spacing = 2;
    [self addRow:DRow(@[ DIconTile(@"person.crop.circle.fill", col), txt ]) to:card];

    card = [self section:@"Gia hạn thêm"];
    _grid = [MVDMonthGrid new];
    __weak typeof(self) ws = self;
    _grid.onChange = ^(NSInteger mo) { [ws _autoAmount]; [ws refresh]; };
    UIStackView *g = [[UIStackView alloc] initWithArrangedSubviews:@[ _grid ]];
    g.layoutMarginsRelativeArrangement = YES; g.layoutMargins = UIEdgeInsetsMake(14, 14, 14, 14);
    [card addArrangedSubview:g];

    card = [self section:@"Thanh toán"];
    [self amountIn:card];
    _paid = [self dateIn:card icon:@"calendar" color:UIColor.systemBlueColor title:@"Ngày nhận tiền" value:[NSDate date]];
    _note = [self fieldIn:card icon:@"note.text" color:UIColor.systemGrayColor placeholder:@"Ghi chú (vd CK Vietcombank)" value:nil kb:UIKeyboardTypeDefault];
    self.billDate = _paid;
    [self billIn:card];

    [self addSummary];
    [self addSaveButton:@"Gia hạn"];
    UIButton *qr = [UIButton buttonWithType:UIButtonTypeSystem];
    [qr setTitle:@"💳 Gửi mã QR chuyển khoản với số tiền này" forState:UIControlStateNormal];
    qr.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    [qr.heightAnchor constraintEqualToConstant:44].active = YES;
    [qr addTarget:self action:@selector(_qr) forControlEvents:UIControlEventTouchUpInside];
    [self.stack addArrangedSubview:qr];
    [self _autoAmount];
    [self refresh];
}
- (void)_qr {
    Class q = NSClassFromString(@"MVDQRController");
    UIViewController *vc = [q new];
    [vc setValue:self.m forKey:@"m"];
    [vc setValue:@(_grid.months) forKey:@"months"];
    [vc setValue:@(DParseMoney(self.amt.text)) forKey:@"amount"];
    [self.navigationController pushViewController:vc animated:YES];
}
- (void)_autoAmount {   // tự điền theo giá 1 tháng gần nhất (chưa gõ tay)
    if (self.amtTouched) return;
    double rate = DLastRate();
    self.amt.text = rate > 0 ? DShort(rate * _grid.months) : @"";
}
- (NSDate *)_newExp {
    NSDate *base = self.m[@"exp"];
    if (![base isKindOfClass:NSDate.class] || DDaysLeft(self.m) < 0) base = DStartOfDay(nil);
    return DAddMonths(base, _grid.months);
}
- (void)refresh {
    double a = DParseMoney(self.amt.text), tot = DTotal(self.m);
    [self setSummaryRows:@[ @[ @"Hết hạn mới", DDate([self _newExp]), @"" ],
                            @[ @"Số tiền lần này", a > 0 ? DMoney(a) : @"—" ],
                            @[ @"Tổng đã chuyển", [NSString stringWithFormat:@"%@ · %lu lần", DMoney(tot + a), (unsigned long)[self.m[@"pays"] count] + (a > 0)] ] ]];
}
- (void)save {
    double a = DParseMoney(self.amt.text);
    self.m[@"exp"] = [self _newExp];
    NSMutableArray *pays = self.m[@"pays"] ?: (self.m[@"pays"] = [NSMutableArray array]);
    [pays addObject:[@{ @"d": _paid.date, @"a": @(a), @"m": @(_grid.months), @"n": _note.text ?: @"" } mutableCopy]];
    [MVDuyet save];
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    void (^d)(void) = self.done;
    [self.view endEditing:YES];
    [self dismissViewControllerAnimated:YES completion:^{ if (d) d(); }];
}
@end

// ---- Thêm / Sửa thành viên ----------------------------------------------

@interface MVDEditController : MVDFormController
@property (nonatomic, strong) NSMutableDictionary *m;   // nil = thêm mới
@property (nonatomic, copy) NSString *prefillFB;        // thêm nhanh từ link vừa chép
@property (nonatomic, copy) void (^done)(void);
@end
@implementation MVDEditController {
    UISegmentedControl *_status;
    UITextField *_name, *_fb, *_zalo, *_note;
    UIDatePicker *_reg, *_exp;
    MVDMonthGrid *_grid;
    UIStackView *_payCard;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    BOOL add = !self.m;
    self.title = add ? @"Thêm thành viên" : @"Sửa thành viên";
    UIStackView *card = [self section:@"Thông tin"];
    _name = [self fieldIn:card icon:@"person.fill" color:UIColor.systemBlueColor placeholder:@"Tên thành viên" value:self.m[@"name"] kb:UIKeyboardTypeDefault];
    _name.autocapitalizationType = UITextAutocapitalizationTypeWords;
    _fb = [self fieldIn:card icon:@"link" color:DHex(0x1877F2, 1) placeholder:@"Link Facebook" value:self.m[@"fb"] ?: self.prefillFB kb:UIKeyboardTypeURL];
    _fb.autocapitalizationType = UITextAutocapitalizationTypeNone; _fb.autocorrectionType = UITextAutocorrectionTypeNo;
    _zalo = [self fieldIn:card icon:@"phone.fill" color:DHex(0x0068FF, 1) placeholder:@"Zalo (số điện thoại)" value:self.m[@"zalo"] kb:UIKeyboardTypePhonePad];
    _note = [self fieldIn:card icon:@"note.text" color:UIColor.systemGrayColor placeholder:@"Ghi chú" value:self.m[@"note"] kb:UIKeyboardTypeDefault];

    card = [self section:@"Thời hạn"];
    _reg = [self dateIn:card icon:@"calendar.badge.plus" color:UIColor.systemOrangeColor title:@"Ngày đăng ký" value:self.m[@"reg"]];
    if (add) {
        _grid = [MVDMonthGrid new];
        __weak typeof(self) ws = self;
        _grid.onChange = ^(NSInteger mo) { [ws _autoAmount]; [ws refresh]; };
        UIStackView *g = [[UIStackView alloc] initWithArrangedSubviews:@[ _grid ]];
        g.layoutMarginsRelativeArrangement = YES; g.layoutMargins = UIEdgeInsetsMake(12, 14, 14, 14);
        [self addRow:g to:card];
        card = [self section:@"Số tiền đã chuyển khoản"];
        [self amountIn:card];
        self.billDate = _reg;
        [self billIn:card];
        [self addSummary];
        [self addSaveButton:@"Thêm thành viên"];
        [self _autoAmount];
        [self refresh];
    } else {
        _exp = [self dateIn:card icon:@"calendar.badge.clock" color:UIColor.systemRedColor title:@"Ngày hết hạn" value:self.m[@"exp"]];
        card = [self section:@"Trạng thái"];
        _status = [[UISegmentedControl alloc] initWithItems:@[ @"Đang dùng", @"Tạm ngưng", @"Đã rời nhóm" ]];
        _status.selectedSegmentIndex = MIN(2, MAX(0, DStatus(self.m)));
        UIStackView *sg = [[UIStackView alloc] initWithArrangedSubviews:@[ _status ]];
        sg.layoutMarginsRelativeArrangement = YES; sg.layoutMargins = UIEdgeInsetsMake(12, 14, 12, 14);
        [self addRow:sg to:card];
        [self addSaveButton:@"Lưu thay đổi"];
        [self _payHistory];
    }
}
- (void)_autoAmount {
    if (self.amtTouched) return;
    double rate = DLastRate();
    self.amt.text = rate > 0 ? DShort(rate * _grid.months) : @"";
}
- (void)refresh {
    if (!_grid) return;
    double a = DParseMoney(self.amt.text);
    [self setSummaryRows:@[ @[ @"Hết hạn", DDate(DAddMonths(DStartOfDay(_reg.date), _grid.months)), @"" ],
                            @[ @"Số tiền", a > 0 ? DMoney(a) : @"—" ],
                            @[ @"Giá 1 tháng", a > 0 ? DMoney(a / _grid.months) : @"—" ] ]];
}

// lịch sử chuyển khoản (sửa thành viên): chạm 1 lần để xoá lần chuyển nhập nhầm
- (void)_payHistory {
    NSArray *pays = self.m[@"pays"];
    _payCard = [self section:[NSString stringWithFormat:@"Các lần chuyển khoản · %@", DMoney(DTotal(self.m))]];
    [pays enumerateObjectsWithOptions:NSEnumerationReverse usingBlock:^(NSDictionary *p, NSUInteger i, BOOL *st) {
        UILabel *l = DLabel([NSString stringWithFormat:@"%@ · %@ tháng%@", DDate(p[@"d"]), p[@"m"] ?: @"?", [p[@"n"] length] ? [@" · " stringByAppendingString:p[@"n"]] : @""],
                            14, UIFontWeightRegular, UIColor.secondaryLabelColor);
        [l setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
        UILabel *v = DLabel(DMoney([p[@"a"] doubleValue]), 15, UIFontWeightSemibold, UIColor.systemGreenColor);
        UIButton *x = [UIButton buttonWithType:UIButtonTypeSystem];
        [x setImage:[UIImage systemImageNamed:@"minus.circle.fill"] forState:UIControlStateNormal];
        x.tintColor = UIColor.systemRedColor; x.tag = i;
        [x addTarget:self action:@selector(_delPay:) forControlEvents:UIControlEventTouchUpInside];
        [self addRow:DRow(@[ DIconTile(@"arrow.down.circle.fill", UIColor.systemGreenColor), l, v, x ]) to:_payCard];
    }];
    if (!pays.count) [self addRow:DRow(@[ DLabel(@"Chưa có lần chuyển nào", 14, UIFontWeightRegular, UIColor.secondaryLabelColor) ]) to:_payCard];
}
- (void)_delPay:(UIButton *)b {
    NSMutableArray *pays = self.m[@"pays"];
    if (b.tag >= (NSInteger)pays.count) return;
    NSDictionary *p = pays[b.tag];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Xoá lần chuyển này?"
        message:[NSString stringWithFormat:@"%@ · %@", DDate(p[@"d"]), DMoney([p[@"a"] doubleValue])] preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) ws = self;
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
        __strong typeof(ws) s = ws; if (!s) return;
        [pays removeObjectAtIndex:b.tag]; [MVDuyet save];
        // dựng lại thẻ (chỉ số các hàng đổi)
        NSUInteger idx = [s.stack.arrangedSubviews indexOfObject:s->_payCard];
        if (idx != NSNotFound && idx > 0) [s.stack.arrangedSubviews[idx - 1] removeFromSuperview];
        [s->_payCard removeFromSuperview];
        [s _payHistory];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)save {
    NSString *name = [_name.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (!name.length) {
        NSString *fb = _fb.text.lastPathComponent;   // không có tên: lấy đuôi link FB
        name = fb.length ? fb : @"(chưa đặt tên)";
    }
    NSMutableDictionary *m = self.m;
    if (!m) {
        m = [@{ @"id": NSUUID.UUID.UUIDString, @"pays": [NSMutableArray array] } mutableCopy];
        double a = DParseMoney(self.amt.text);
        m[@"exp"] = DAddMonths(DStartOfDay(_reg.date), _grid.months);
        [m[@"pays"] addObject:[@{ @"d": _reg.date, @"a": @(a), @"m": @(_grid.months), @"n": @"đăng ký" } mutableCopy]];
        [[MVDuyet book] addObject:m];
    } else { m[@"exp"] = DStartOfDay(_exp.date); m[@"status"] = @(_status.selectedSegmentIndex); }
    m[@"name"] = name; m[@"fb"] = _fb.text ?: @""; m[@"zalo"] = _zalo.text ?: @""; m[@"note"] = _note.text ?: @"";
    m[@"reg"] = DStartOfDay(_reg.date);
    [MVDuyet save];
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    void (^d)(void) = self.done;
    [self.view endEditing:YES];
    [self dismissViewControllerAnimated:YES completion:^{ if (d) d(); }];
}
@end

// ---- Thống kê -------------------------------------------------------------

@interface MVDStatsController : UITableViewController
@end
@implementation MVDStatsController {
    NSInteger _mode, _year;   // 0 tháng · 1 năm · 2 từng người
    NSArray *_rows;           // [{t, v, n, who}]
    UIView *_chart;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"📊 Thống kê tiền";
    _year = [NSCalendar.currentCalendar component:NSCalendarUnitYear fromDate:[NSDate date]];
    UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[ @"Theo tháng", @"Theo năm", @"Từng người" ]];
    seg.selectedSegmentIndex = 0;
    [seg addTarget:self action:@selector(_seg:) forControlEvents:UIControlEventValueChanged];
    self.navigationItem.titleView = seg;
    [self _build];
}
- (void)_seg:(UISegmentedControl *)s { _mode = s.selectedSegmentIndex; [self _build]; }
- (void)_prevYear { _year--; [self _build]; }
- (void)_nextYear { _year++; [self _build]; }

- (void)_build {
    NSCalendar *cal = NSCalendar.currentCalendar;
    NSMutableArray *rows = [NSMutableArray array];
    if (_mode == 0) {
        double v[13] = {0}; NSInteger n[13] = {0}; NSMutableArray *who[13];
        for (int k = 0; k < 13; k++) who[k] = [NSMutableArray array];
        for (NSDictionary *m in [MVDuyet book]) for (NSDictionary *p in m[@"pays"]) {
            if (![p[@"d"] isKindOfClass:NSDate.class]) continue;
            NSDateComponents *c = [cal components:NSCalendarUnitYear | NSCalendarUnitMonth fromDate:p[@"d"]];
            if (c.year != _year) continue;
            v[c.month] += [p[@"a"] doubleValue]; n[c.month]++;
            [who[c.month] addObject:[NSString stringWithFormat:@"%@ · %@ (%@ th) · %@", m[@"name"] ?: @"?", DMoney([p[@"a"] doubleValue]), p[@"m"] ?: @"?", [DFmt(@"dd/MM") stringFromDate:p[@"d"]]]];
        }
        for (NSInteger k = 12; k >= 1; k--) if (n[k] || k <= [cal component:NSCalendarUnitMonth fromDate:[NSDate date]])
            [rows addObject:@{ @"t": [NSString stringWithFormat:@"Tháng %ld/%ld", (long)k, (long)_year], @"v": @(v[k]), @"n": @(n[k]), @"who": who[k], @"k": @(k) }];
    } else if (_mode == 1) {
        NSMutableDictionary<NSNumber *, NSMutableArray *> *by = [NSMutableDictionary dictionary];
        for (NSDictionary *m in [MVDuyet book]) for (NSDictionary *p in m[@"pays"]) {
            if (![p[@"d"] isKindOfClass:NSDate.class]) continue;
            NSNumber *y = @([cal component:NSCalendarUnitYear fromDate:p[@"d"]]);
            NSMutableArray *a = by[y] ?: (by[y] = [NSMutableArray arrayWithObjects:@0.0, @0, nil]);
            a[0] = @([a[0] doubleValue] + [p[@"a"] doubleValue]); a[1] = @([a[1] integerValue] + 1);
        }
        for (NSNumber *y in [by.allKeys sortedArrayUsingSelector:@selector(compare:)].reverseObjectEnumerator)
            [rows addObject:@{ @"t": [NSString stringWithFormat:@"Năm %@", y], @"v": by[y][0], @"n": by[y][1] }];
    } else {
        for (NSDictionary *m in [MVDuyet book])
            [rows addObject:@{ @"t": m[@"name"] ?: @"?", @"v": @(DTotal(m)), @"n": @([m[@"pays"] count]),
                               @"sub": [NSString stringWithFormat:@"hết hạn %@", DDate(m[@"exp"])] }];
        [rows sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [b[@"v"] compare:a[@"v"]]; }];
    }
    _rows = rows;
    self.tableView.tableHeaderView = [self _header];
    [self.tableView reloadData];
}

// đầu trang: tổng + biểu đồ 12 tháng (chế độ theo tháng)
- (UIView *)_header {
    CGFloat W = self.view.bounds.size.width ?: UIScreen.mainScreen.bounds.size.width;
    double total = 0; NSInteger cnt = 0;
    for (NSDictionary *r in _rows) { total += [r[@"v"] doubleValue]; cnt += [r[@"n"] integerValue]; }
    UIView *h = [[UIView alloc] initWithFrame:CGRectMake(0, 0, W, _mode == 0 ? 240 : 80)];
    UILabel *sum = [[UILabel alloc] initWithFrame:CGRectMake(20, 10, W - 40, 50)];
    sum.numberOfLines = 2; sum.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    NSString *scope = _mode == 0 ? [NSString stringWithFormat:@"năm %ld", (long)_year] : _mode == 1 ? @"tất cả các năm" : @"tất cả thành viên";
    sum.text = [NSString stringWithFormat:@"Tổng %@: %@\n%ld lượt chuyển · %lu người", scope, DMoney(total), (long)cnt, (unsigned long)[MVDuyet book].count];
    [h addSubview:sum];
    if (_mode != 0) return h;
    UIButton *pv = [UIButton buttonWithType:UIButtonTypeSystem], *nx = [UIButton buttonWithType:UIButtonTypeSystem];
    [pv setTitle:@"‹ năm trước" forState:UIControlStateNormal]; [nx setTitle:@"năm sau ›" forState:UIControlStateNormal];
    pv.frame = CGRectMake(14, 62, 110, 26); nx.frame = CGRectMake(W - 124, 62, 110, 26);
    [pv addTarget:self action:@selector(_prevYear) forControlEvents:UIControlEventTouchUpInside];
    [nx addTarget:self action:@selector(_nextYear) forControlEvents:UIControlEventTouchUpInside];
    [h addSubview:pv]; [h addSubview:nx];
    double v[13] = {0}, mx = 1;
    for (NSDictionary *r in _rows) { NSInteger k = [r[@"k"] integerValue]; v[k] = [r[@"v"] doubleValue]; mx = MAX(mx, v[k]); }
    UIView *chart = [[UIView alloc] initWithFrame:CGRectMake(20, 94, W - 40, 136)];
    chart.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor; chart.layer.cornerRadius = 10;
    CGFloat cw = (chart.bounds.size.width - 16) / 12, ch = 100;
    NSInteger nowM = [NSCalendar.currentCalendar component:NSCalendarUnitMonth fromDate:[NSDate date]];
    BOOL thisYear = _year == [NSCalendar.currentCalendar component:NSCalendarUnitYear fromDate:[NSDate date]];
    for (NSInteger k = 1; k <= 12; k++) {
        CGFloat bh = v[k] > 0 ? MAX(3, ch * v[k] / mx) : 0;
        UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(8 + (k - 1) * cw + 3, 8 + ch - bh, cw - 6, bh)];
        bar.backgroundColor = (thisYear && k == nowM) ? DHex(0x7CF2B0, 1) : UIColor.systemBlueColor;
        bar.layer.cornerRadius = 2;
        [chart addSubview:bar];
        UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(8 + (k - 1) * cw, 112, cw, 16)];
        l.text = [NSString stringWithFormat:@"T%ld", (long)k]; l.font = [UIFont systemFontOfSize:9]; l.textAlignment = NSTextAlignmentCenter;
        l.textColor = UIColor.secondaryLabelColor;
        [chart addSubview:l];
    }
    [h addSubview:chart];
    return h;
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return _rows.count; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    return _mode == 0 ? @"Chạm 1 tháng để xem ai đã chuyển" : _mode == 2 ? @"Đóng nhiều nhất" : nil;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"s"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"s"];
    NSDictionary *r = _rows[ip.row];
    c.textLabel.text = _mode == 2 ? [NSString stringWithFormat:@"%ld. %@", (long)ip.row + 1, r[@"t"]] : r[@"t"];
    c.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@ lượt", DMoney([r[@"v"] doubleValue]), r[@"n"]];
    c.detailTextLabel.textColor = [r[@"v"] doubleValue] > 0 ? DHex(0x30d158, 1) : UIColor.secondaryLabelColor;
    c.accessoryType = (_mode == 0 && [r[@"who"] count]) ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    c.selectionStyle = _mode == 0 ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSDictionary *r = _rows[ip.row];
    if (_mode != 0 || ![r[@"who"] count]) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"%@ · %@", r[@"t"], DMoney([r[@"v"] doubleValue])]
                                                               message:[r[@"who"] componentsJoinedByString:@"\n"] preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
@end

// ---- Mã QR chuyển khoản (VietQR) ----------------------------------------

@interface MVDQRController : MVDFormController
@property (nonatomic, strong) NSMutableDictionary *m;
@property (nonatomic) NSInteger months;
@property (nonatomic) double amount;
@end
@implementation MVDQRController {
    MVDMonthGrid *_grid; UITextField *_info, *_acc, *_holder;
    UIButton *_bankBtn; NSString *_bin, *_bankName;
    UIImageView *_qr; UILabel *_qrCap;
    BOOL _infoTouched;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Mã QR chuyển khoản";
    self.navigationItem.rightBarButtonItem.title = @"Gửi";
    if (self.navigationController.viewControllers.firstObject != self) self.navigationItem.leftBarButtonItem = nil;   // mở từ Gia hạn: giữ nút ‹
    NSDictionary *bk = [MVDuyet bank];
    _bin = bk[@"bin"]; _bankName = bk[@"bank"];

    // thẻ mã QR
    UIStackView *card = [self section:nil];
    _qr = [UIImageView new]; _qr.contentMode = UIViewContentModeScaleAspectFit;
    _qr.layer.magnificationFilter = kCAFilterNearest;
    [_qr.heightAnchor constraintEqualToConstant:230].active = YES;
    _qrCap = DLabel(@"", 13, UIFontWeightMedium, UIColor.secondaryLabelColor); _qrCap.textAlignment = NSTextAlignmentCenter;
    UIStackView *qv = [[UIStackView alloc] initWithArrangedSubviews:@[ _qr, _qrCap ]];
    qv.axis = UILayoutConstraintAxisVertical; qv.spacing = 8;
    qv.layoutMarginsRelativeArrangement = YES; qv.layoutMargins = UIEdgeInsetsMake(16, 14, 14, 14);
    [card addArrangedSubview:qv];

    card = [self section:@"Số tháng gia hạn"];
    _grid = [MVDMonthGrid new];
    _grid.months = self.months ?: 1;
    __weak typeof(self) ws = self;
    _grid.onChange = ^(NSInteger mo) { [ws _autoAmount]; [ws refresh]; };
    UIStackView *g = [[UIStackView alloc] initWithArrangedSubviews:@[ _grid ]];
    g.layoutMarginsRelativeArrangement = YES; g.layoutMargins = UIEdgeInsetsMake(14, 14, 14, 14);
    [card addArrangedSubview:g];

    card = [self section:@"Số tiền & nội dung"];
    [self amountIn:card];
    _info = [self fieldIn:card icon:@"text.bubble.fill" color:UIColor.systemTealColor placeholder:@"Nội dung chuyển khoản" value:nil kb:UIKeyboardTypeASCIICapable];
    _info.autocorrectionType = UITextAutocorrectionTypeNo;
    [_info addTarget:self action:@selector(_infoEdited) forControlEvents:UIControlEventEditingChanged];

    card = [self section:@"Tài khoản nhận tiền (lưu lại cho lần sau)"];
    _bankBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    _bankBtn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    _bankBtn.titleLabel.font = [UIFont systemFontOfSize:16];
    _bankBtn.showsMenuAsPrimaryAction = YES;
    [self _bankMenu];
    [self addRow:DRow(@[ DIconTile(@"building.columns.fill", UIColor.systemBlueColor), _bankBtn ]) to:card];
    _acc = [self fieldIn:card icon:@"number" color:UIColor.systemIndigoColor placeholder:@"Số tài khoản" value:bk[@"acc"] kb:UIKeyboardTypeNumberPad];
    _holder = [self fieldIn:card icon:@"person.text.rectangle.fill" color:UIColor.systemGrayColor placeholder:@"Tên chủ tài khoản" value:bk[@"name"] kb:UIKeyboardTypeDefault];
    _holder.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
    for (UITextField *f in @[ _acc, _holder ]) {
        [f addTarget:self action:@selector(refresh) forControlEvents:UIControlEventEditingChanged];
        [f addTarget:self action:@selector(_saveBank) forControlEvents:UIControlEventEditingDidEnd];
    }
    [self addSaveButton:@"📤 Gửi mã QR"];

    if (self.amount > 0) { self.amt.text = DMoney(self.amount); self.amtTouched = YES; } else [self _autoAmount];
    [self _autoInfo];
    [self refresh];
}
- (void)_bankMenu {
    NSMutableArray *acts = [NSMutableArray array];
    __weak typeof(self) ws = self;
    for (NSArray *b in DBanks()) {
        UIAction *a = [UIAction actionWithTitle:b[0] image:nil identifier:nil handler:^(id _) {
            __strong typeof(ws) s = ws; if (!s) return;
            s->_bin = b[1]; s->_bankName = b[0];
            [s _bankMenu]; [s _saveBank]; [s refresh];
        }];
        if ([b[1] isEqualToString:_bin]) a.state = UIMenuElementStateOn;
        [acts addObject:a];
    }
    _bankBtn.menu = [UIMenu menuWithTitle:@"Chọn ngân hàng" children:acts];
    [_bankBtn setTitle:_bankName.length ? [_bankName stringByAppendingString:@"  ▾"] : @"Chọn ngân hàng  ▾" forState:UIControlStateNormal];
    _bankBtn.tintColor = _bankName.length ? UIColor.labelColor : UIColor.systemBlueColor;
}
- (void)_saveBank {
    NSDictionary *b = @{ @"bin": _bin ?: @"", @"bank": _bankName ?: @"", @"acc": DDigits(_acc.text), @"name": _holder.text ?: @"" };
    if ([b isEqualToDictionary:[MVDuyet bank]]) return;
    [MVDuyet setBank:b];
    [[MVStore shared] setSharedPref:@"duyetBank" value:b];
}
- (void)_infoEdited { _infoTouched = YES; [self refresh]; }
- (void)_autoInfo {
    if (_infoTouched) return;
    _info.text = DQRInfo([NSString stringWithFormat:@"GH %@ %ldT", self.m[@"name"] ?: @"", (long)_grid.months]);
}
- (void)_autoAmount {
    [self _autoInfo];
    if (self.amtTouched) return;
    double rate = 0;   // giá 1 tháng của chính người này (lần chuyển gần nhất), không có thì lấy chung
    for (NSDictionary *p in self.m[@"pays"]) if ([p[@"a"] doubleValue] > 0) rate = [p[@"a"] doubleValue] / MAX(1, [p[@"m"] integerValue]);
    if (rate <= 0) rate = DLastRate();
    self.amt.text = rate > 0 ? DShort(rate * _grid.months) : @"";
}
- (NSString *)_payload {
    NSString *acc = DDigits(_acc.text);
    if (!_bin.length || !acc.length) return nil;
    return DVietQR(_bin, acc, DParseMoney(self.amt.text), DQRInfo(_info.text));
}
- (void)refresh {
    NSString *pl = [self _payload];
    _qr.image = pl ? DQRImage(pl, 600) : nil;
    _qr.alpha = pl ? 1 : 0.2;
    double a = DParseMoney(self.amt.text);
    _qrCap.text = pl ? [NSString stringWithFormat:@"%@ · %@ · %@\n%@ · %@", _bankName, DDigits(_acc.text), _holder.text.uppercaseString ?: @"", a > 0 ? DMoney(a) : @"(khách tự nhập tiền)", DQRInfo(_info.text)]
                     : @"⬇︎ Chọn ngân hàng và nhập số tài khoản nhận tiền ở dưới";
}
// ảnh gửi khách: nền trắng, mã QR to + thông tin
- (UIImage *)_shareImage {
    NSString *pl = [self _payload];
    if (!pl) return nil;
    CGFloat W = 720, H = 980;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(W, H)];
    double a = DParseMoney(self.amt.text);
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [UIColor.whiteColor setFill]; UIRectFill(CGRectMake(0, 0, W, H));
        [[UIColor colorWithRed:0.05 green:0.6 blue:0.35 alpha:1] setFill]; UIRectFill(CGRectMake(0, 0, W, 110));
        NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new]; ps.alignment = NSTextAlignmentCenter;
        [@"Chuyển khoản gia hạn duyệt bài" drawInRect:CGRectMake(20, 34, W - 40, 50) withAttributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:34 weight:UIFontWeightBold], NSForegroundColorAttributeName: UIColor.whiteColor, NSParagraphStyleAttributeName: ps }];
        CGContextSetInterpolationQuality(ctx.CGContext, kCGInterpolationNone);
        [DQRImage(pl, 600) drawInRect:CGRectMake((W - 520) / 2, 140, 520, 520)];
        NSArray *lines = @[ @[ self->_bankName ?: @"", @28, @NO ], @[ DDigits(self->_acc.text), @40, @YES ], @[ self->_holder.text.uppercaseString ?: @"", @28, @NO ],
                            @[ a > 0 ? [NSString stringWithFormat:@"Số tiền: %@", DMoney(a)] : @"", @32, @YES ], @[ [@"Nội dung: " stringByAppendingString:DQRInfo(self->_info.text)], @26, @NO ] ];
        CGFloat y = 685;
        for (NSArray *l in lines) {
            if (![l[0] length]) continue;
            UIColor *c = [l[2] boolValue] ? [UIColor colorWithRed:0.05 green:0.55 blue:0.3 alpha:1] : [UIColor colorWithWhite:0.2 alpha:1];
            [l[0] drawInRect:CGRectMake(20, y, W - 40, [l[1] doubleValue] + 14) withAttributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:[l[1] doubleValue] weight:[l[2] boolValue] ? UIFontWeightBold : UIFontWeightMedium], NSForegroundColorAttributeName: c, NSParagraphStyleAttributeName: ps }];
            y += [l[1] doubleValue] + 22;
        }
    }];
}
- (void)save {   // nút Gửi: chia sẻ ảnh QR (Zalo, Messenger, Lưu ảnh…)
    [self.view endEditing:YES];
    [self _saveBank];
    UIImage *img = [self _shareImage];
    if (!img) { [MVToast showMessage:@"⚠️ Chọn ngân hàng và nhập số tài khoản trước"]; return; }
    UIActivityViewController *av = [[UIActivityViewController alloc] initWithActivityItems:@[ img ] applicationActivities:nil];
    av.popoverPresentationController.sourceView = self.view;
    av.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2, self.view.bounds.size.height - 80, 1, 1);
    [self presentViewController:av animated:YES completion:nil];
}
@end

// ---- Nhắc gia hạn hàng loạt -------------------------------------------

@interface MVDRemindController : UITableViewController
@end
@implementation MVDRemindController {
    NSArray<NSMutableDictionary *> *_rows;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"📣 Nhắc gia hạn";
    [self _reload];
}
- (void)_reload {
    NSMutableArray *r = [NSMutableArray array];
    for (NSMutableDictionary *m in [MVDuyet book]) { NSInteger g = DGroup(m); if (g == 2 || g == 3) [r addObject:m]; }
    [r sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [@(DDaysLeft(a)) compare:@(DDaysLeft(b))]; }];
    _rows = r;
    [self.tableView reloadData];
}
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    return _rows.count ? [NSString stringWithFormat:@"%lu người sắp hết / hết hạn · chạm 1 người: chép tin nhắc rồi mở Zalo", (unsigned long)_rows.count] : nil;
}
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return _rows.count ? @"Không có số Zalo thì mở link Facebook. Người đã nhắc sẽ hiện ngày nhắc." : @"Không có ai sắp hết hạn (≤ 30 ngày) 🎉";
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return _rows.count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    NSDictionary *m = _rows[ip.row];
    UIColor *col = DDaysColor(DDaysLeft(m));
    NSMutableAttributedString *t = [[NSMutableAttributedString alloc] initWithString:[NSString stringWithFormat:@"%@  ", m[@"name"]] attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold] }];
    [t appendAttributedString:[[NSAttributedString alloc] initWithString:DLeftText(m) attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:13 weight:UIFontWeightBold], NSForegroundColorAttributeName: col }]];
    c.textLabel.attributedText = t;
    NSDate *rm = m[@"remind"];
    c.detailTextLabel.text = [NSString stringWithFormat:@"Hết hạn %@%@", DDate(m[@"exp"]), [rm isKindOfClass:NSDate.class] ? [NSString stringWithFormat:@" · ✓ đã nhắc %@", [DFmt(@"dd/MM HH:mm") stringFromDate:rm]] : @""];
    c.detailTextLabel.textColor = [rm isKindOfClass:NSDate.class] ? UIColor.systemGreenColor : UIColor.secondaryLabelColor;
    UIImageView *iv = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:DZaloPhone(m).length ? @"message.fill" : @"link"]];
    iv.tintColor = UIColor.systemBlueColor;
    c.accessoryView = iv;
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSMutableDictionary *m = _rows[ip.row];
    UIPasteboard.generalPasteboard.string = DRemindText(m);
    m[@"remind"] = [NSDate date];
    [MVDuyet save];
    [self.tableView reloadRowsAtIndexPaths:@[ ip ] withRowAnimation:UITableViewRowAnimationNone];
    NSString *ph = DZaloPhone(m), *fb = m[@"fb"];
    [MVToast showMessage:@"💬 Đã chép tin nhắc · dán vào khung chat"];
    if (ph.length) DOpen([@"https://zalo.me/" stringByAppendingString:ph]);
    else if (fb.length) DOpen([fb hasPrefix:@"http"] ? fb : [@"https://" stringByAppendingString:fb]);
}
@end

// ---- Danh sách ------------------------------------------------------------

@interface MVDuyetController () <UISearchResultsUpdating>
@end
@implementation MVDuyetController {
    NSInteger _filter;   // 0 đang dùng · 1 còn hạn · 2 sắp hết (≤ 30 ngày) · 3 hết hạn · 4 tạm ngưng / đã rời
    NSArray<NSMutableDictionary *> *_rows;
    UISegmentedControl *_seg;
    UISearchController *_search;
    NSString *_quickLink;   // link FB vừa chép chưa có trong sổ
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

static NSInteger DSortMode(void) { return [NSUserDefaults.standardUserDefaults integerForKey:@"duyetSort"]; }   // 0 Stt · 1 hạn gần nhất · 2 mới đăng ký · 3 đóng nhiều nhất

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"✅ Phê duyệt bài";
    UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(_add)];
    UIBarButtonItem *st = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"chart.bar.fill"] style:UIBarButtonItemStylePlain target:self action:@selector(_stats)];
    UIBarButtonItem *sort = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"arrow.up.arrow.down"] menu:nil];
    self.navigationItem.rightBarButtonItems = @[ add, st, sort ];
    [self _sortMenu];
    _search = [[UISearchController alloc] initWithSearchResultsController:nil];
    _search.searchResultsUpdater = self;
    _search.obscuresBackgroundDuringPresentation = NO;
    _search.searchBar.placeholder = @"Tìm tên, số Zalo, link FB";
    self.navigationItem.searchController = _search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 140;
    [self _reload];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self _findQuickLink]; [self _reload]; }
- (void)viewDidAppear:(BOOL)a { [super viewDidAppear:a]; [MVDuyet refreshReminders]; }
- (void)updateSearchResultsForSearchController:(UISearchController *)sc { [self _reload]; }

- (void)_sortMenu {
    NSArray *names = @[ @"Theo số thứ tự", @"Hạn gần nhất trước", @"Mới đăng ký trước", @"Đóng nhiều tiền nhất" ];
    NSMutableArray *acts = [NSMutableArray array];
    __weak typeof(self) ws = self;
    for (NSInteger k = 0; k < 4; k++) {
        UIAction *a = [UIAction actionWithTitle:names[k] image:nil identifier:nil handler:^(id _) {
            [NSUserDefaults.standardUserDefaults setInteger:k forKey:@"duyetSort"];
            [ws _sortMenu]; [ws _reload];
        }];
        if (DSortMode() == k) a.state = UIMenuElementStateOn;
        [acts addObject:a];
    }
    self.navigationItem.rightBarButtonItems.lastObject.menu = [UIMenu menuWithTitle:@"Sắp xếp" children:acts];
}

// link FB vừa chép (trong 30 phút) mà chưa có trong sổ → gợi ý thêm nhanh
- (void)_findQuickLink {
    _quickLink = nil;
    NSString *dismissed = [NSUserDefaults.standardUserDefaults stringForKey:@"duyetQuickDismissed"];
    NSMutableSet *have = [NSMutableSet set];
    for (NSDictionary *m in [MVDuyet book]) if ([m[@"fb"] length]) [have addObject:DFBKey(m[@"fb"])];
    NSArray *items = [MVStore shared].items;
    for (MVItem *it in items.count > 40 ? [items subarrayWithRange:NSMakeRange(0, 40)] : items) {
        if (!it.date || -[it.date timeIntervalSinceNow] > 1800) continue;
        NSString *t = [it.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (t.length > 300 || [t rangeOfString:@" "].location != NSNotFound) continue;
        NSString *l = t.lowercaseString;
        if (!([l containsString:@"facebook.com/"] || [l containsString:@"fb.com/"] || [l containsString:@"fb.me/"])) continue;
        if ([have containsObject:DFBKey(t)] || [DFBKey(t) isEqualToString:dismissed]) continue;
        _quickLink = t; break;
    }
}

- (void)_reload {
    NSArray *book = [MVDuyet book];
    NSInteger cnt[5] = { 0, 0, 0, 0, 0 };
    for (NSDictionary *m in book) { NSInteger g = DGroup(m); cnt[g]++; if (g < 4) cnt[0]++; }
    NSString *q = DFold(_search.searchBar.text).lowercaseString;
    NSMutableArray *rows = [NSMutableArray array];
    for (NSMutableDictionary *m in book) {
        NSInteger g = DGroup(m);
        if (q.length) {   // đang tìm: tìm trong cả sổ
            NSString *hay = DFold([NSString stringWithFormat:@"%@ %@ %@ %@ %@", m[@"name"], m[@"zalo"], DDigits(m[@"zalo"]), m[@"fb"], m[@"note"]]).lowercaseString;
            if (![hay containsString:q]) continue;
        } else if (!(_filter == 0 ? g < 4 : g == _filter)) continue;
        [rows addObject:m];
    }
    NSInteger sm = DSortMode();
    if (sm) [rows sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        if (sm == 1) return [@(DDaysLeft(a)) compare:@(DDaysLeft(b))];
        if (sm == 2) return [(b[@"reg"] ?: NSDate.distantPast) compare:(a[@"reg"] ?: NSDate.distantPast)];
        return [@(DTotal(b)) compare:@(DTotal(a))];
    }];
    _rows = rows;
    // đầu trang: lọc + tổng tiền (+ gợi ý thêm từ link vừa chép)
    CGFloat W = self.view.bounds.size.width ?: UIScreen.mainScreen.bounds.size.width;
    CGFloat top = _quickLink ? 62 : 0;
    UIView *h = [[UIView alloc] initWithFrame:CGRectMake(0, 0, W, 112 + top)];
    if (_quickLink) {
        UIButton *qb = [UIButton buttonWithType:UIButtonTypeSystem];
        qb.frame = CGRectMake(16, 6, W - 32, 50);
        qb.backgroundColor = [UIColor.systemGreenColor colorWithAlphaComponent:0.14]; qb.layer.cornerRadius = 12;
        qb.layer.borderWidth = 1; qb.layer.borderColor = [UIColor.systemGreenColor colorWithAlphaComponent:0.4].CGColor;
        qb.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        qb.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 40);
        qb.titleLabel.numberOfLines = 2;
        NSMutableAttributedString *t = [[NSMutableAttributedString alloc] initWithString:@"➕ Thêm người từ link vừa chép\n" attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:15 weight:UIFontWeightBold], NSForegroundColorAttributeName: UIColor.systemGreenColor }];
        [t appendAttributedString:[[NSAttributedString alloc] initWithString:DFBShort(_quickLink) attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:12], NSForegroundColorAttributeName: UIColor.secondaryLabelColor }]];
        [qb setAttributedTitle:t forState:UIControlStateNormal];
        qb.titleLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
        [qb addTarget:self action:@selector(_quickAdd) forControlEvents:UIControlEventTouchUpInside];
        UIButton *x = [UIButton buttonWithType:UIButtonTypeSystem];
        [x setImage:[UIImage systemImageNamed:@"xmark.circle.fill"] forState:UIControlStateNormal];
        x.tintColor = UIColor.tertiaryLabelColor; x.frame = CGRectMake(W - 32 - 36, 10, 30, 30);
        [x addTarget:self action:@selector(_quickDismiss) forControlEvents:UIControlEventTouchUpInside];
        [qb addSubview:x];
        [h addSubview:qb];
    }
    _seg = [[UISegmentedControl alloc] initWithItems:@[ [NSString stringWithFormat:@"Tất cả %ld", (long)cnt[0]], [NSString stringWithFormat:@"Còn %ld", (long)cnt[1]],
                                                        [NSString stringWithFormat:@"Sắp hết %ld", (long)cnt[2]], [NSString stringWithFormat:@"Hết %ld", (long)cnt[3]],
                                                        [NSString stringWithFormat:@"Ngưng %ld", (long)cnt[4]] ]];
    _seg.selectedSegmentIndex = _filter;
    _seg.frame = CGRectMake(16, 8 + top, W - 32, 32);
    [_seg setTitleTextAttributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:12 weight:UIFontWeightMedium] } forState:UIControlStateNormal];
    [_seg addTarget:self action:@selector(_filterChanged:) forControlEvents:UIControlEventValueChanged];
    [h addSubview:_seg];
    NSCalendar *cal = NSCalendar.currentCalendar;
    NSDateComponents *now = [cal components:NSCalendarUnitYear | NSCalendarUnitMonth fromDate:[NSDate date]];
    double mon = 0, yr = 0;
    for (NSDictionary *m in book) for (NSDictionary *p in m[@"pays"]) {
        if (![p[@"d"] isKindOfClass:NSDate.class]) continue;
        NSDateComponents *c = [cal components:NSCalendarUnitYear | NSCalendarUnitMonth fromDate:p[@"d"]];
        if (c.year == now.year) { yr += [p[@"a"] doubleValue]; if (c.month == now.month) mon += [p[@"a"] doubleValue]; }
    }
    NSInteger due = cnt[2] + cnt[3];
    NSArray *tiles = @[ @[ DShort(mon), [NSString stringWithFormat:@"tháng %ld", (long)now.month], UIColor.systemGreenColor ],
                        @[ DShort(yr), [NSString stringWithFormat:@"năm %ld", (long)now.year], UIColor.labelColor ],
                        @[ [NSString stringWithFormat:@"%ld", (long)due], due ? @"📣 bấm để nhắc" : @"sắp hết / hết hạn", due ? UIColor.systemOrangeColor : UIColor.secondaryLabelColor ] ];
    CGFloat tw = (W - 32 - 12) / 3;
    for (NSUInteger k = 0; k < 3; k++) {
        UIButton *t = [UIButton buttonWithType:UIButtonTypeCustom];
        t.frame = CGRectMake(16 + k * (tw + 6), 48 + top, tw, 56);
        t.titleLabel.numberOfLines = 2; t.titleLabel.textAlignment = NSTextAlignmentCenter;
        t.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor; t.layer.cornerRadius = 9;
        NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:[tiles[k][0] stringByAppendingString:@"\n"]
            attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:17 weight:UIFontWeightBold], NSForegroundColorAttributeName: tiles[k][2] }];
        [a appendAttributedString:[[NSAttributedString alloc] initWithString:tiles[k][1] attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:11], NSForegroundColorAttributeName: UIColor.secondaryLabelColor }]];
        [t setAttributedTitle:a forState:UIControlStateNormal];
        [t addTarget:self action:k == 2 ? @selector(_remind) : @selector(_stats) forControlEvents:UIControlEventTouchUpInside];
        [h addSubview:t];
    }
    self.tableView.tableHeaderView = h;
    [self.tableView reloadData];
}
- (void)_filterChanged:(UISegmentedControl *)s { _filter = s.selectedSegmentIndex; [self _reload]; }
- (void)_quickAdd {
    MVDEditController *e = [MVDEditController new];
    e.prefillFB = _quickLink;
    __weak typeof(self) ws = self; e.done = ^{ __strong typeof(ws) s = ws; [s _findQuickLink]; [s _reload]; };
    [self _presentNav:e];
}
- (void)_quickDismiss {
    if (_quickLink) [NSUserDefaults.standardUserDefaults setObject:DFBKey(_quickLink) forKey:@"duyetQuickDismissed"];
    _quickLink = nil; [self _reload];
}
- (void)_remind { [self.navigationController pushViewController:[MVDRemindController new] animated:YES]; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return MAX(_rows.count, 1); }

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (!_rows.count) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        c.textLabel.text = _search.searchBar.text.length ? @"Không tìm thấy ai" : [MVDuyet book].count ? @"Không có ai trong mục này" : @"Chưa có thành viên · bấm ＋ để thêm";
        c.textLabel.textColor = UIColor.secondaryLabelColor; c.textLabel.numberOfLines = 0;
        return c;
    }
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    NSMutableDictionary *m = _rows[ip.row];
    NSUInteger stt = [[MVDuyet book] indexOfObject:m] + 1;
    NSInteger left = DDaysLeft(m), g = DGroup(m);
    UIColor *col = g == 4 ? UIColor.systemGrayColor : DDaysColor(left);

    UILabel *name = [UILabel new]; name.numberOfLines = 1;
    NSMutableAttributedString *nt = [[NSMutableAttributedString alloc] initWithString:[NSString stringWithFormat:@"%lu. ", (unsigned long)stt]
        attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:16 weight:UIFontWeightBold], NSForegroundColorAttributeName: UIColor.secondaryLabelColor }];
    [nt appendAttributedString:[[NSAttributedString alloc] initWithString:m[@"name"] ?: @"" attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:16 weight:UIFontWeightBold], NSForegroundColorAttributeName: g == 4 ? UIColor.secondaryLabelColor : UIColor.labelColor }]];
    name.attributedText = nt;
    [name setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    UILabel *badge = [UILabel new];
    badge.text = [NSString stringWithFormat:@"  %@  ", DLeftText(m)];
    badge.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold]; badge.textColor = col;
    badge.backgroundColor = [col colorWithAlphaComponent:0.16]; badge.layer.cornerRadius = 5; badge.clipsToBounds = YES;
    [badge setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [badge setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [badge.heightAnchor constraintEqualToConstant:22].active = YES;
    UIView *spacer = [UIView new];
    [spacer setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *top = [[UIStackView alloc] initWithArrangedSubviews:@[ name, badge, spacer ]]; top.spacing = 8; top.alignment = UIStackViewAlignmentCenter;

    UILabel *info = [UILabel new]; info.numberOfLines = 0; info.font = [UIFont systemFontOfSize:13]; info.textColor = UIColor.secondaryLabelColor;
    NSMutableAttributedString *it = [[NSMutableAttributedString alloc] init];
    NSDictionary *sec = @{ NSFontAttributeName: [UIFont systemFontOfSize:13], NSForegroundColorAttributeName: UIColor.secondaryLabelColor };
    if ([m[@"zalo"] length]) [it appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"Zalo %@", m[@"zalo"]] attributes:sec]];
    if ([m[@"fb"] length]) [it appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"%@%@", it.length ? @" · " : @"", DFBShort(m[@"fb"])] attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:13], NSForegroundColorAttributeName: UIColor.systemBlueColor }]];
    [it appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"%@Đăng ký %@ · Hết hạn ", it.length ? @"\n" : @"", DDate(m[@"reg"])] attributes:sec]];
    [it appendAttributedString:[[NSAttributedString alloc] initWithString:DDate(m[@"exp"]) attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:13 weight:UIFontWeightBold], NSForegroundColorAttributeName: g == 1 ? UIColor.labelColor : col }]];
    [it appendAttributedString:[[NSAttributedString alloc] initWithString:@"\nĐã chuyển: " attributes:sec]];
    [it appendAttributedString:[[NSAttributedString alloc] initWithString:DMoney(DTotal(m)) attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:13 weight:UIFontWeightBold], NSForegroundColorAttributeName: UIColor.systemGreenColor }]];
    NSDate *rm = m[@"remind"];
    [it appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@" · %lu lần%@%@", (unsigned long)[m[@"pays"] count],
        [rm isKindOfClass:NSDate.class] && (g == 2 || g == 3) ? [@" · ✓ đã nhắc " stringByAppendingString:[DFmt(@"dd/MM") stringFromDate:rm]] : @"",
        [m[@"note"] length] ? [@" · " stringByAppendingString:m[@"note"]] : @""] attributes:sec]];
    info.attributedText = it;
    info.lineBreakMode = NSLineBreakByTruncatingTail;

    UIStackView *btns = [UIStackView new]; btns.spacing = 5; btns.distribution = UIStackViewDistributionFillEqually;
    NSArray *defs = @[ @[ @"🔄 Gia hạn", @"_renew:" ], @[ @"💳 QR", @"_qr:" ], @[ (g == 2 || g == 3) ? @"💬 Nhắc" : @"💬 Zalo", @"_zalo:" ], @[ @"📘 FB", @"_fb:" ], @[ @"✏️ Sửa", @"_edit:" ] ];
    for (NSArray *d in defs) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:d[0] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
        b.titleLabel.adjustsFontSizeToFitWidth = YES; b.titleLabel.minimumScaleFactor = 0.7;
        b.contentEdgeInsets = UIEdgeInsetsMake(0, 2, 0, 2);
        b.tintColor = UIColor.labelColor; b.backgroundColor = UIColor.tertiarySystemFillColor; b.layer.cornerRadius = 5;
        b.accessibilityIdentifier = m[@"id"];
        [b addTarget:self action:NSSelectorFromString(d[1]) forControlEvents:UIControlEventTouchUpInside];
        [b.heightAnchor constraintEqualToConstant:32].active = YES;
        [btns addArrangedSubview:b];
    }
    UIStackView *all = [[UIStackView alloc] initWithArrangedSubviews:@[ top, info, btns ]];
    all.axis = UILayoutConstraintAxisVertical; all.spacing = 7;
    all.translatesAutoresizingMaskIntoConstraints = NO;
    [c.contentView addSubview:all];
    UILayoutGuide *mg = c.contentView.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [all.topAnchor constraintEqualToAnchor:c.contentView.topAnchor constant:10],
        [all.bottomAnchor constraintEqualToAnchor:c.contentView.bottomAnchor constant:-10],
        [all.leadingAnchor constraintEqualToAnchor:mg.leadingAnchor], [all.trailingAnchor constraintEqualToAnchor:mg.trailingAnchor],
    ]];
    return c;
}

- (NSMutableDictionary *)_member:(UIButton *)b {
    for (NSMutableDictionary *m in [MVDuyet book]) if ([m[@"id"] isEqualToString:b.accessibilityIdentifier]) return m;
    return nil;
}
- (void)_presentNav:(UIViewController *)vc {
    UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:vc];
    UIViewController *host = self.presentedViewController == _search ? _search : self;   // đang tìm: thanh tìm đang trình bày
    [host presentViewController:n animated:YES completion:nil];
}
- (void)_add {
    MVDEditController *e = [MVDEditController new];
    __weak typeof(self) ws = self; e.done = ^{ [ws _reload]; };
    [self _presentNav:e];
}
- (void)_edit:(UIButton *)b {
    MVDEditController *e = [MVDEditController new]; e.m = [self _member:b];
    __weak typeof(self) ws = self; e.done = ^{ [ws _reload]; };
    [self _presentNav:e];
}
- (void)_renew:(UIButton *)b {
    MVDRenewController *r = [MVDRenewController new]; r.m = [self _member:b];
    if (!r.m) return;
    __weak typeof(self) ws = self; r.done = ^{ [ws _reload]; };
    [self _presentNav:r];
}
- (void)_qr:(UIButton *)b {
    MVDQRController *q = [MVDQRController new]; q.m = [self _member:b];
    if (!q.m) return;
    [self _presentNav:q];
}
- (void)_fb:(UIButton *)b {
    NSString *u = [self _member:b][@"fb"];
    if (!u.length) { [MVToast showMessage:@"Chưa có link Facebook"]; return; }
    if (![u hasPrefix:@"http"]) u = [@"https://" stringByAppendingString:u];
    DOpen(u);
}
// Zalo: mở chat; người sắp hết / hết hạn: chép sẵn câu nhắc gia hạn để dán
- (void)_zalo:(UIButton *)b {
    NSMutableDictionary *m = [self _member:b];
    NSString *ph = DZaloPhone(m);
    if (!ph.length) { [MVToast showMessage:@"Chưa có số Zalo"]; return; }
    NSInteger g = DGroup(m);
    if (g == 2 || g == 3) {
        UIPasteboard.generalPasteboard.string = DRemindText(m);
        m[@"remind"] = [NSDate date]; [MVDuyet save]; [self _reload];
        [MVToast showMessage:@"💬 Đã chép câu nhắc gia hạn · dán vào Zalo"];
    }
    DOpen([@"https://zalo.me/" stringByAppendingString:ph]);
}
- (void)_stats { [self.navigationController pushViewController:[MVDStatsController new] animated:YES]; }

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (!_rows.count) return nil;
    NSMutableDictionary *m = _rows[ip.row];
    BOOL paused = DStatus(m) != 0;
    __weak typeof(self) ws = self;
    UIContextualAction *a = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:paused ? @"Dùng lại" : @"Tạm ngưng"
                                                                  handler:^(UIContextualAction *x, UIView *v, void (^done)(BOOL)) {
        m[@"status"] = @(paused ? 0 : 1); [MVDuyet save]; [ws _reload]; done(YES);
    }];
    a.backgroundColor = paused ? UIColor.systemGreenColor : UIColor.systemGrayColor;
    return [UISwipeActionsConfiguration configurationWithActions:@[ a ]];
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (!_rows.count) return nil;
    NSMutableDictionary *m = _rows[ip.row];
    __weak typeof(self) ws = self;
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Xoá" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
        UIAlertController *al = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Xoá %@?", m[@"name"]]
                                                                    message:@"Xoá cả lịch sử chuyển khoản của người này (thống kê tiền sẽ trừ đi). Muốn giữ tiền trong thống kê thì vuốt phải → Tạm ngưng." preferredStyle:UIAlertControllerStyleAlert];
        [al addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:^(id _) { done(NO); }]];
        [al addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
            [[MVDuyet book] removeObject:m]; [MVDuyet save]; [ws _reload]; done(YES);
        }]];
        [ws presentViewController:al animated:YES completion:nil];
    }];
    return [UISwipeActionsConfiguration configurationWithActions:@[ del ]];
}
@end
