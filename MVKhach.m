#import "MVKhach.h"
#import "MVStore.h"
#import "MVShared.h"
#import "MVKho.h"
#import "MVPanelController.h"

// Từ MVFBPicker.m
extern BOOL MVKHAIAvailable(void);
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

static NSArray<NSString *> *KHTypes(void) { return @[ @"", @"Nguyên căn", @"Chung cư", @"MBKD", @"Phòng trọ" ]; }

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
    // giá 30
    double pmin = [c[@"pmin"] doubleValue], pmax = [c[@"pmax"] doubleValue], p = [L[@"price"] doubleValue];
    if (pmax > 0 || pmin > 0) {
        double hi = pmax > 0 ? pmax : 1e9;
        if (p <= 0) { score += 15; [why addObject:@[ @1, @"chưa rõ giá" ]]; }
        else if (p <= hi) { score += 30; [why addObject:@[ @0, [NSString stringWithFormat:@"giá %@ tr", KHNumStr(p)] ]]; }
        else if (p <= hi * 1.1) { score += 15; [why addObject:@[ @1, [NSString stringWithFormat:@"giá %@ tr (vượt ít)", KHNumStr(p)] ]]; }
        else [why addObject:@[ @2, [NSString stringWithFormat:@"%@ tr vượt ngân sách", KHNumStr(p)] ]];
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
    // loại 10
    NSString *ty = c[@"type"];
    if (ty.length) {
        if ([L[@"type"] isEqualToString:ty]) { score += 10; [why addObject:@[ @0, ty ]]; }
        else if (![L[@"type"] length]) score += 5;
        else [why addObject:@[ @2, L[@"type"] ]];
    } else score += 10;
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

static NSAttributedString *KHReasons(NSArray *why, CGFloat size) {
    NSMutableAttributedString *s = [NSMutableAttributedString new];
    NSArray *marks = @[ @"✓ ", @"~ ", @"✗ " ];
    NSArray *colors = @[ UIColor.systemGreenColor, UIColor.systemOrangeColor, UIColor.systemRedColor ];
    for (NSArray *r in why) {
        NSInteger k = [r[0] integerValue];
        if (s.length) [s appendAttributedString:[[NSAttributedString alloc] initWithString:@"   "]];
        [s appendAttributedString:[[NSAttributedString alloc] initWithString:[marks[k] stringByAppendingString:r[1]]
            attributes:@{ NSForegroundColorAttributeName: colors[k], NSFontAttributeName: [UIFont systemFontOfSize:size weight:UIFontWeightMedium] }]];
    }
    return s;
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

static void KHCopy(NSString *s) { UIPasteboard.generalPasteboard.string = s; }

static void KHOpenURL(NSString *u) {
    NSURL *url = [NSURL URLWithString:u];
    if (url) [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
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
        NSString *p = [NSHomeDirectory() stringByAppendingPathComponent:@"tmp/" kMVClientDirName "/settings.plist"];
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

#pragma mark - Sửa / thêm khách

@interface MVKhachEditController : UITableViewController <UITextFieldDelegate, UITextViewDelegate>
@property (nonatomic, strong) NSMutableDictionary *c;
@property (nonatomic, copy) void (^onSave)(NSMutableDictionary *c);
@end

@implementation MVKhachEditController {
    NSArray *_listings;
    UILabel *_live;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    if (!self.c) self.c = [@{ @"id": NSUUID.UUID.UUIDString, @"areas": @[], @"status": @0, @"src": @0, @"created": @(KHNow()),
                              @"sent": [NSMutableDictionary dictionary], @"views": [NSMutableArray array] } mutableCopy];
    self.title = [self.c[@"name"] length] ? @"Sửa khách" : @"Khách mới";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(_save)];
    _listings = KHListings();
    _live = [UILabel new];
    _live.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    _live.textColor = UIColor.systemGreenColor;
    _live.textAlignment = NSTextAlignmentCenter;
    _live.frame = CGRectMake(0, 0, 300, 44);
    self.tableView.tableFooterView = _live;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    [self _updateLive];
}

- (void)_updateLive {
    NSUInteger n = KHMatches(self.c, _listings, 70).count;
    _live.text = n ? [NSString stringWithFormat:@"🏠 Đang có %lu căn hợp", (unsigned long)n] : @"Chưa có căn hợp (≥70%)";
    _live.textColor = n ? UIColor.systemGreenColor : UIColor.secondaryLabelColor;
}

- (void)_save {
    [self.view endEditing:YES];
    if (![self.c[@"name"] length]) self.c[@"name"] = [self.c[@"phone"] length] ? self.c[@"phone"] : @"Khách";
    if (self.onSave) self.onSave(self.c);
    [self.navigationController popViewControllerAnimated:YES];
}

// rows: 0 tên, 1 SĐT, 2 nguồn | 0 khu, 1 chọn khu | 0 giá từ, 1 giá đến, 2 m², 3 tầng, 4 loại | 0 cần trước | 0 ghi chú
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 5; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return [@[ @3, @2, @5, @1, @1 ][s] integerValue]; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s { return @[ @"Khách", @"Khu vực", @"Nhu cầu", @"Thời gian", @"Ghi chú" ][s]; }
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return s == 1 ? @"Nhiều khu cách nhau bằng dấu phẩy, vd: Văn Quán, Văn Phú" : s == 2 ? @"Giá theo triệu/tháng. Bỏ trống = không giới hạn." : nil;
}

- (UITextField *)_field:(NSString *)key placeholder:(NSString *)ph number:(BOOL)num {
    UITextField *t = [UITextField new];
    t.placeholder = ph;
    t.textAlignment = NSTextAlignmentRight;
    t.clearButtonMode = UITextFieldViewModeWhileEditing;
    id v = self.c[key];
    if ([key isEqualToString:@"areas"]) t.text = [v componentsJoinedByString:@", "];
    else if (num) t.text = KHNumStr([v doubleValue]);
    else t.text = v;
    t.keyboardType = num ? UIKeyboardTypeDecimalPad : ([key isEqualToString:@"phone"] ? UIKeyboardTypePhonePad : UIKeyboardTypeDefault);
    t.accessibilityIdentifier = key;
    t.tag = num;
    [t addTarget:self action:@selector(_changed:) forControlEvents:UIControlEventEditingChanged];
    t.frame = CGRectMake(0, 0, 200, 34);
    return t;
}

- (void)_changed:(UITextField *)t {
    NSString *k = t.accessibilityIdentifier;
    if ([k isEqualToString:@"areas"]) {
        NSMutableArray *a = [NSMutableArray array];
        for (NSString *x in [t.text componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@",;"]]) {
            NSString *y = [x stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if (y.length) [a addObject:y];
        }
        self.c[k] = a;
    } else if (t.tag) self.c[k] = @(KHNum(t.text));
    else self.c[k] = t.text ?: @"";
    [self _updateLive];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    NSInteger s = ip.section, r = ip.row;
    if (s == 0 && r < 2) {
        c.textLabel.text = r == 0 ? @"Tên" : @"SĐT";
        c.accessoryView = [self _field:r == 0 ? @"name" : @"phone" placeholder:r == 0 ? @"Anh Long" : @"09xx xxx xxx" number:NO];
    } else if (s == 0) {
        c.textLabel.text = @"Nhắn qua";
        UISegmentedControl *sg = [[UISegmentedControl alloc] initWithItems:KHSrcNames()];
        sg.selectedSegmentIndex = [self.c[@"src"] integerValue];
        [sg addTarget:self action:@selector(_src:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sg;
    } else if (s == 1 && r == 0) {
        UITextField *t = [self _field:@"areas" placeholder:@"Văn Quán, Văn Phú" number:NO];
        t.textAlignment = NSTextAlignmentLeft;
        t.translatesAutoresizingMaskIntoConstraints = NO;
        [c.contentView addSubview:t];
        [NSLayoutConstraint activateConstraints:@[
            [t.leadingAnchor constraintEqualToAnchor:c.contentView.layoutMarginsGuide.leadingAnchor],
            [t.trailingAnchor constraintEqualToAnchor:c.contentView.layoutMarginsGuide.trailingAnchor],
            [t.topAnchor constraintEqualToAnchor:c.contentView.topAnchor constant:6],
            [t.bottomAnchor constraintEqualToAnchor:c.contentView.bottomAnchor constant:-6],
            [t.heightAnchor constraintGreaterThanOrEqualToConstant:32] ]];
    } else if (s == 1) {
        c.textLabel.text = @"＋ Chọn khu từ thư mục…";
        c.textLabel.textColor = self.view.tintColor;
        c.selectionStyle = UITableViewCellSelectionStyleDefault;
    } else if (s == 2 && r < 4) {
        NSArray *keys = @[ @"pmin", @"pmax", @"m2", @"floors" ];
        c.textLabel.text = @[ @"Giá từ (tr)", @"Giá đến (tr)", @"Diện tích từ (m²)", @"Số tầng từ" ][r];
        c.accessoryView = [self _field:keys[r] placeholder:@"—" number:YES];
    } else if (s == 2) {
        UISegmentedControl *sg = [[UISegmentedControl alloc] initWithItems:@[ @"Bất kỳ", @"N.căn", @"C.cư", @"MBKD", @"P.trọ" ]];
        NSUInteger k = [KHTypes() indexOfObject:self.c[@"type"] ?: @""];
        sg.selectedSegmentIndex = k == NSNotFound ? 0 : k;
        [sg addTarget:self action:@selector(_type:) forControlEvents:UIControlEventValueChanged];
        sg.translatesAutoresizingMaskIntoConstraints = NO;
        [c.contentView addSubview:sg];
        [NSLayoutConstraint activateConstraints:@[
            [sg.leadingAnchor constraintEqualToAnchor:c.contentView.layoutMarginsGuide.leadingAnchor],
            [sg.trailingAnchor constraintEqualToAnchor:c.contentView.layoutMarginsGuide.trailingAnchor],
            [sg.topAnchor constraintEqualToAnchor:c.contentView.topAnchor constant:8],
            [sg.bottomAnchor constraintEqualToAnchor:c.contentView.bottomAnchor constant:-8] ]];
    } else if (s == 3) {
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
        UITextView *tvw = [UITextView new];
        tvw.text = self.c[@"note"];
        tvw.font = [UIFont systemFontOfSize:15];
        tvw.backgroundColor = UIColor.clearColor;
        tvw.delegate = self;
        tvw.translatesAutoresizingMaskIntoConstraints = NO;
        [c.contentView addSubview:tvw];
        [NSLayoutConstraint activateConstraints:@[
            [tvw.leadingAnchor constraintEqualToAnchor:c.contentView.layoutMarginsGuide.leadingAnchor],
            [tvw.trailingAnchor constraintEqualToAnchor:c.contentView.layoutMarginsGuide.trailingAnchor],
            [tvw.topAnchor constraintEqualToAnchor:c.contentView.topAnchor constant:4],
            [tvw.bottomAnchor constraintEqualToAnchor:c.contentView.bottomAnchor constant:-4],
            [tvw.heightAnchor constraintEqualToConstant:90] ]];
    }
    return c;
}

- (void)textViewDidChange:(UITextView *)tv { self.c[@"note"] = tv.text ?: @""; }
- (void)_src:(UISegmentedControl *)sg { self.c[@"src"] = @(sg.selectedSegmentIndex); }
- (void)_type:(UISegmentedControl *)sg { self.c[@"type"] = KHTypes()[sg.selectedSegmentIndex]; [self _updateLive]; }
- (void)_dueOn:(UISwitch *)sw {
    UIDatePicker *dp = [sw.superview viewWithTag:77];
    dp.hidden = !sw.on;
    self.c[@"due"] = sw.on ? @(dp.date.timeIntervalSince1970) : @0;
}
- (void)_due:(UIDatePicker *)dp { self.c[@"due"] = @(dp.date.timeIntervalSince1970); }

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section != 1 || ip.row != 1) return;
    // Khu từ tên thư mục con của CHUNG CƯ / NGUYÊN CĂN…
    MVStore *st = [MVStore shared];
    NSMutableOrderedSet *names = [NSMutableOrderedSet orderedSet];
    for (MVFolder *f in st.folders) {
        if (!f.parentID || [KHFold(f.name) containsString:@"khach"]) continue;
        NSString *core = KHShortFolder(f.name);
        for (NSString *p in @[ @"KĐT - ", @"KĐT " ]) if ([core hasPrefix:p]) core = [core substringFromIndex:p.length];
        [names addObject:core];
    }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Thêm khu" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) ws = self;
    for (NSString *n in names) {
        BOOL has = [self.c[@"areas"] containsObject:n];
        [a addAction:[UIAlertAction actionWithTitle:has ? [@"✓ " stringByAppendingString:n] : n style:UIAlertActionStyleDefault handler:^(id _) {
            __strong typeof(ws) s = ws; if (!s) return;
            NSMutableArray *ar = [s.c[@"areas"] mutableCopy] ?: [NSMutableArray array];
            if (has) [ar removeObject:n]; else [ar addObject:n];
            s.c[@"areas"] = ar;
            [s.tableView reloadSections:[NSIndexSet indexSetWithIndex:1] withRowAnimation:UITableViewRowAnimationNone];
            [s _updateLive];
        }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Xong" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = [tv cellForRowAtIndexPath:ip];
    [self presentViewController:a animated:YES completion:nil];
}
@end

#pragma mark - Hẹn đi xem

@interface MVKhachViewingController : UIViewController
@property (nonatomic, strong) NSMutableDictionary *c;
@property (nonatomic, copy) NSArray<NSDictionary *> *matches;   // để chọn căn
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
    self.title = @"Hẹn đi xem";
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
        [_note.heightAnchor constraintEqualToConstant:40] ]];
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
    // tin hẹn để gửi khách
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

@interface MVKhachDetailController : UITableViewController
@property (nonatomic, strong) NSMutableDictionary *c;
@end

@implementation MVKhachDetailController {
    NSArray<NSDictionary *> *_matches;
    NSMutableOrderedSet<NSString *> *_picked;   // uid tin chữ, theo thứ tự tích
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    _picked = [NSMutableOrderedSet orderedSet];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 90;
}
- (void)viewWillAppear:(BOOL)a {
    [super viewWillAppear:a];
    self.title = self.c[@"name"];
    _matches = KHMatches(self.c, KHListings(), 60);
    [self _refreshSend];
    [self.tableView reloadData];
}
- (void)_persist { [MVKhach saveBook:[MVKhach book]]; }

- (void)_refreshSend {
    UIBarButtonItem *b = [[UIBarButtonItem alloc] initWithTitle:_picked.count ? [NSString stringWithFormat:@"Gửi (%lu)", (unsigned long)_picked.count] : @"Sửa"
                                                          style:_picked.count ? UIBarButtonItemStyleDone : UIBarButtonItemStylePlain
                                                         target:self action:_picked.count ? @selector(_send) : @selector(_edit)];
    self.navigationItem.rightBarButtonItem = b;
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
    self.c[@"contact"] = @(KHNow());
    [self _persist];
    if (how == 0) [MVKho call:phone];
    else if (how == 1) [MVKho zalo:phone];
    else KHOpenURL(@"fb-messenger://");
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

// Gửi nhiều căn: trong Zalo / Messenger thì dán lần lượt từng căn (chữ + ảnh) vào cuộc trò chuyện đang mở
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
    [a addAction:[UIAlertAction actionWithTitle:@"Chép tin mẫu + mở Zalo" style:UIAlertActionStyleDefault handler:^(id _) {
        __strong typeof(ws) s = ws; if (!s) return;
        KHCopy(greet); [s _markSent:Ls]; [s _closePanel];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ KHOpenURL(@"zalo://"); });
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Chỉ chép tin mẫu" style:UIAlertActionStyleDefault handler:^(id _) {
        __strong typeof(ws) s = ws; KHCopy(greet); [s _markSent:Ls]; KHToast(@"Đã chép tin mẫu");
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
    [self presentViewController:a animated:YES completion:nil];
}

// 0 thông tin, 1 hẹn xem, 2 căn hợp
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 3; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    if (s == 0) return 3;
    if (s == 1) return [self.c[@"views"] count] + 1;
    return MAX(_matches.count, (NSUInteger)1);
}
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (s == 1) return @"📅 Hẹn đi xem";
    if (s == 2) return [NSString stringWithFormat:@"🏠 %lu căn hợp · chạm để tích, rồi Gửi", (unsigned long)_matches.count];
    return nil;
}
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return s == 2 && _matches.count ? @"Vuốt trái một căn: 💬 Tin mẫu / 📅 Hẹn xem. Mở Sổ khách ngay trong cuộc trò chuyện Zalo để dán cả chữ + ảnh từng căn." : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.textLabel.numberOfLines = 0; c.detailTextLabel.numberOfLines = 0;
    if (ip.section == 0 && ip.row == 0) {
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        NSString *ph = [self.c[@"phone"] length] ? [MVKho formatPhone:self.c[@"phone"]] : @"chưa có SĐT";
        c.textLabel.text = [NSString stringWithFormat:@"%@ · nhắn qua %@", ph, KHSrcNames()[MIN(MAX([self.c[@"src"] integerValue], 0), 2)]];
        c.textLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
        NSMutableArray *lines = [NSMutableArray array];
        if ([self.c[@"areas"] count]) [lines addObject:[@"📍 " stringByAppendingString:[self.c[@"areas"] componentsJoinedByString:@", "]]];
        NSString *need = KHNeedLine(self.c);
        if (need.length) [lines addObject:[@"🎯 " stringByAppendingString:need]];
        if ([self.c[@"note"] length]) [lines addObject:[@"📝 " stringByAppendingString:self.c[@"note"]]];
        NSString *rem = KHReminder(self.c);
        if (rem) [lines addObject:rem];
        if ([self.c[@"contact"] doubleValue] > 0) [lines addObject:[@"Liên hệ lần cuối " stringByAppendingString:KHDate([self.c[@"contact"] doubleValue], @"HH:mm dd/MM")]];
        c.detailTextLabel.text = [lines componentsJoinedByString:@"\n"];
        c.detailTextLabel.font = [UIFont systemFontOfSize:14];
        return c;
    }
    if (ip.section == 0 && ip.row == 1) {
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        UIStackView *h = [UIStackView new];
        h.distribution = UIStackViewDistributionFillEqually; h.spacing = 8;
        NSArray *titles = @[ @"📞 Gọi", @"Zalo", @"Mess", @"✏️ Sửa" ];
        NSArray *colors = @[ UIColor.systemGreenColor, UIColor.systemBlueColor, UIColor.systemPurpleColor, UIColor.systemGrayColor ];
        for (NSUInteger k = 0; k < 4; k++) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
            [b setTitle:titles[k] forState:UIControlStateNormal];
            [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
            b.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
            b.backgroundColor = colors[k]; b.layer.cornerRadius = 10; b.tag = k;
            [b addTarget:self action:@selector(_btn:) forControlEvents:UIControlEventTouchUpInside];
            [h addArrangedSubview:b];
        }
        h.translatesAutoresizingMaskIntoConstraints = NO;
        [c.contentView addSubview:h];
        [NSLayoutConstraint activateConstraints:@[
            [h.leadingAnchor constraintEqualToAnchor:c.contentView.layoutMarginsGuide.leadingAnchor],
            [h.trailingAnchor constraintEqualToAnchor:c.contentView.layoutMarginsGuide.trailingAnchor],
            [h.topAnchor constraintEqualToAnchor:c.contentView.topAnchor constant:8],
            [h.bottomAnchor constraintEqualToAnchor:c.contentView.bottomAnchor constant:-8],
            [h.heightAnchor constraintEqualToConstant:40] ]];
        return c;
    }
    if (ip.section == 0) {
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        UISegmentedControl *sg = [[UISegmentedControl alloc] initWithItems:@[ @"Đang tìm", @"Tạm dừng", @"Đã chốt" ]];
        sg.selectedSegmentIndex = [self.c[@"status"] integerValue];
        [sg addTarget:self action:@selector(_status:) forControlEvents:UIControlEventValueChanged];
        sg.translatesAutoresizingMaskIntoConstraints = NO;
        [c.contentView addSubview:sg];
        [NSLayoutConstraint activateConstraints:@[
            [sg.leadingAnchor constraintEqualToAnchor:c.contentView.layoutMarginsGuide.leadingAnchor],
            [sg.trailingAnchor constraintEqualToAnchor:c.contentView.layoutMarginsGuide.trailingAnchor],
            [sg.topAnchor constraintEqualToAnchor:c.contentView.topAnchor constant:8],
            [sg.bottomAnchor constraintEqualToAnchor:c.contentView.bottomAnchor constant:-8] ]];
        return c;
    }
    if (ip.section == 1) {
        NSArray *views = self.c[@"views"];
        if (ip.row == (NSInteger)views.count) {
            c.textLabel.text = @"＋ Hẹn đi xem…";
            c.textLabel.textColor = self.view.tintColor;
            return c;
        }
        NSDictionary *v = views[ip.row];
        BOOL past = [v[@"t"] doubleValue] < KHNow() - 3600;
        c.textLabel.text = [NSString stringWithFormat:@"%@%@", past ? @"✓ " : @"📅 ", KHDate([v[@"t"] doubleValue], @"HH:mm · EEEE dd/MM")];
        c.textLabel.textColor = past ? UIColor.secondaryLabelColor : UIColor.labelColor;
        NSMutableArray *d = [NSMutableArray array];
        if ([v[@"title"] length]) [d addObject:v[@"title"]];
        if ([v[@"note"] length]) [d addObject:v[@"note"]];
        c.detailTextLabel.text = [d componentsJoinedByString:@"\n"];
        c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
        return c;
    }
    if (!_matches.count) {
        c.textLabel.text = @"Chưa có căn hợp ≥ 60%";
        c.textLabel.textColor = UIColor.secondaryLabelColor;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    NSDictionary *m = _matches[ip.row], *L = m[@"L"];
    NSString *uid = ((MVItem *)L[@"text"]).uid;
    NSInteger pos = [_picked indexOfObject:uid];
    NSMutableAttributedString *t = [[NSMutableAttributedString alloc] initWithString:[NSString stringWithFormat:@"%@%%  ", m[@"score"]]
        attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:17 weight:UIFontWeightBold],
                      NSForegroundColorAttributeName: [m[@"score"] integerValue] >= 85 ? UIColor.systemGreenColor : UIColor.systemOrangeColor }];
    [t appendAttributedString:[[NSAttributedString alloc] initWithString:L[@"title"] attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:15 weight:UIFontWeightMedium] }]];
    c.textLabel.attributedText = t;
    NSMutableAttributedString *d = [[NSMutableAttributedString alloc] initWithString:[KHListingLine(L) stringByAppendingString:@"\n"]
        attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:13], NSForegroundColorAttributeName: UIColor.secondaryLabelColor }];
    [d appendAttributedString:KHReasons(m[@"reasons"], 12)];
    NSNumber *sent = self.c[@"sent"][uid];
    if (sent) [d appendAttributedString:[[NSAttributedString alloc] initWithString:[@"\n📤 đã gửi " stringByAppendingString:KHDate(sent.doubleValue, @"dd/MM")]
        attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:12], NSForegroundColorAttributeName: UIColor.systemBlueColor }]];
    c.detailTextLabel.attributedText = d;
    MVItem *photo = L[@"img"] ?: (((MVItem *)L[@"text"]).imageCount ? L[@"text"] : nil);
    if (photo) {
        UIImage *im = [photo image];
        if (im) {
            UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(56, 56)];
            c.imageView.image = [r imageWithActions:^(__unused UIGraphicsImageRendererContext *x) {
                [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 56, 56) cornerRadius:8] addClip];
                CGFloat sc = MAX(56 / MAX(im.size.width, 1), 56 / MAX(im.size.height, 1));
                CGSize sz = CGSizeMake(im.size.width * sc, im.size.height * sc);
                [im drawInRect:CGRectMake((56 - sz.width) / 2, (56 - sz.height) / 2, sz.width, sz.height)];
            }];
        }
    }
    if (pos != NSNotFound) {
        UILabel *n = [UILabel new];
        n.text = [NSString stringWithFormat:@"%ld", (long)pos + 1];
        n.font = [UIFont systemFontOfSize:14 weight:UIFontWeightBold];
        n.textColor = UIColor.whiteColor; n.textAlignment = NSTextAlignmentCenter;
        n.backgroundColor = UIColor.systemBlueColor; n.layer.cornerRadius = 13; n.clipsToBounds = YES;
        n.frame = CGRectMake(0, 0, 26, 26);
        c.accessoryView = n;
    } else {
        UIImageView *o = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"circle"]];
        o.tintColor = UIColor.tertiaryLabelColor;
        c.accessoryView = o;
    }
    return c;
}

- (void)_btn:(UIButton *)b { if (b.tag == 3) [self _edit]; else [self _contact:b.tag]; }
- (void)_status:(UISegmentedControl *)sg { self.c[@"status"] = @(sg.selectedSegmentIndex); [self _persist]; }

- (void)_addViewing:(NSDictionary *)L {
    MVKhachViewingController *v = [MVKhachViewingController new];
    v.c = self.c;
    NSMutableArray *ms = [_matches mutableCopy];
    if (L) {   // căn đã chọn lên đầu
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
    if (ip.section == 1 && ip.row == (NSInteger)[self.c[@"views"] count]) { [self _addViewing:nil]; return; }
    if (ip.section != 2 || !_matches.count) return;
    NSString *uid = ((MVItem *)_matches[ip.row][@"L"][@"text"]).uid;
    if ([_picked containsObject:uid]) [_picked removeObject:uid]; else [_picked addObject:uid];
    [self _refreshSend];
    [tv reloadSections:[NSIndexSet indexSetWithIndex:2] withRowAnimation:UITableViewRowAnimationNone];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    __weak typeof(self) ws = self;
    if (ip.section == 1 && ip.row < (NSInteger)[self.c[@"views"] count]) {
        UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Xoá" handler:^(id a, id v, void (^done)(BOOL)) {
            __strong typeof(ws) s = ws;
            [s.c[@"views"] removeObjectAtIndex:ip.row]; [s _persist];
            [s.tableView reloadSections:[NSIndexSet indexSetWithIndex:1] withRowAnimation:UITableViewRowAnimationAutomatic];
            done(YES);
        }];
        return [UISwipeActionsConfiguration configurationWithActions:@[ del ]];
    }
    if (ip.section != 2 || !_matches.count) return nil;
    NSDictionary *L = _matches[ip.row][@"L"];
    UIContextualAction *msg = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"💬 Tin mẫu" handler:^(id a, id v, void (^done)(BOOL)) {
        __strong typeof(ws) s = ws;
        KHCopy(KHGreeting(s.c, @[ L ]));
        [s _markSent:@[ L ]];
        KHToast(@"Đã chép tin mẫu");
        [s.tableView reloadData];
        done(YES);
    }];
    msg.backgroundColor = UIColor.systemBlueColor;
    UIContextualAction *view = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"📅 Hẹn xem" handler:^(id a, id v, void (^done)(BOOL)) {
        [ws _addViewing:L]; done(YES);
    }];
    view.backgroundColor = UIColor.systemOrangeColor;
    return [UISwipeActionsConfiguration configurationWithActions:@[ msg, view ]];
}
@end

#pragma mark - Danh sách khách

@implementation MVKhachController {
    NSInteger _filter;                         // 0 đang tìm, 1 tất cả, 2 tạm dừng, 3 đã chốt
    NSArray<NSDictionary *> *_listings;
    NSArray<NSMutableDictionary *> *_rows;
    NSDictionary<NSString *, NSNumber *> *_counts;
    NSArray<NSDictionary *> *_alerts;          // {icon, text, c}
    UISegmentedControl *_seg;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"👥 Sổ khách";
    _seg = [[UISegmentedControl alloc] initWithItems:@[ @"Đang tìm", @"Tất cả", @"Tạm dừng", @"Đã chốt" ]];
    _seg.selectedSegmentIndex = 0;
    [_seg addTarget:self action:@selector(_filterChanged) forControlEvents:UIControlEventValueChanged];
    _seg.frame = CGRectMake(0, 0, 320, 34);
    UIView *hd = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 46)];
    _seg.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    _seg.frame = CGRectInset(hd.bounds, 16, 6);
    [hd addSubview:_seg];
    self.tableView.tableHeaderView = hd;
    [self _setupAdd];
}

- (void)_setupAdd {
    __weak typeof(self) ws = self;
    NSMutableArray *acts = [NSMutableArray arrayWithObjects:
        [UIAction actionWithTitle:@"Thêm khách" image:[UIImage systemImageNamed:@"person.badge.plus"] identifier:nil handler:^(id _) { [ws _addWith:nil]; }],
        [UIAction actionWithTitle:@"📋 Từ tin nhắn đã chép" image:nil identifier:nil handler:^(id _) { [ws _fromClipboard:NO]; }], nil];
    if (MVKHAIAvailable())
        [acts addObject:[UIAction actionWithTitle:@"✨ Claude đọc tin nhắn đã chép" image:nil identifier:nil handler:^(id _) { [ws _fromClipboard:YES]; }]];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"plus"] menu:[UIMenu menuWithTitle:@"" children:acts]];
}

- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self _load]; }

- (void)_filterChanged { _filter = _seg.selectedSegmentIndex; [self _load]; }

- (void)_load {
    _listings = KHListings();
    NSMutableDictionary *counts = [NSMutableDictionary dictionary];
    NSMutableArray *alerts = [NSMutableArray array];
    NSTimeInterval now = KHNow();
    for (NSMutableDictionary *c in [MVKhach book]) counts[c[@"id"]] = @(KHMatches(c, _listings, 70).count);
    // 🔔 căn mới (48 giờ) hợp khách đang tìm ≥ 85%
    for (NSDictionary *L in _listings) {
        if (now - [L[@"fav"] doubleValue] > 48 * 3600) continue;
        for (NSMutableDictionary *c in [MVKhach book]) {
            if ([c[@"status"] integerValue] != 0 || c[@"sent"][((MVItem *)L[@"text"]).uid]) continue;
            NSInteger sc = [KHMatch(c, L)[@"score"] integerValue];
            if (sc >= 85) [alerts addObject:@{ @"icon": @"🔔", @"text": [NSString stringWithFormat:@"Căn mới hợp %@ · %ld%%\n%@", c[@"name"], (long)sc, L[@"title"]], @"c": c }];
        }
    }
    // 📅 lịch hẹn sắp tới (48 giờ)
    for (NSMutableDictionary *c in [MVKhach book])
        for (NSDictionary *v in c[@"views"]) {
            double t = [v[@"t"] doubleValue];
            if (t < now - 3600 || t > now + 48 * 3600) continue;
            NSString *day = [NSCalendar.currentCalendar isDateInToday:[NSDate dateWithTimeIntervalSince1970:t]] ? @"Hôm nay" : @"Mai";
            [alerts addObject:@{ @"icon": @"📅", @"text": [NSString stringWithFormat:@"%@ %@ · %@ đi xem\n%@", day, KHDate(t, @"HH:mm"), c[@"name"], v[@"title"] ?: @""], @"c": c }];
        }
    // ⏰ cần chăm
    for (NSMutableDictionary *c in [MVKhach book]) {
        NSString *r = KHReminder(c);
        if (r) [alerts addObject:@{ @"icon": @"", @"text": [NSString stringWithFormat:@"%@ · %@", r, c[@"name"]], @"c": c }];
    }
    _alerts = alerts;
    _counts = counts;
    NSMutableArray *rows = [NSMutableArray array];
    for (NSMutableDictionary *c in [MVKhach book]) {
        NSInteger st = [c[@"status"] integerValue];
        if (_filter == 0 && st != 0) continue;
        if (_filter == 2 && st != 1) continue;
        if (_filter == 3 && st != 2) continue;
        [rows addObject:c];
    }
    [rows sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {   // nhiều căn hợp lên trên
        NSComparisonResult r = [counts[b[@"id"]] compare:counts[a[@"id"]]];
        return r != NSOrderedSame ? r : [b[@"created"] compare:a[@"created"]];
    }];
    _rows = rows;
    [self.tableView reloadData];
}

- (void)_addWith:(NSDictionary *)need {
    MVKhachEditController *e = [MVKhachEditController new];
    if (need) {
        NSMutableDictionary *c = [@{ @"id": NSUUID.UUID.UUIDString, @"areas": @[], @"status": @0, @"src": @0, @"created": @(KHNow()),
                                     @"sent": [NSMutableDictionary dictionary], @"views": [NSMutableArray array] } mutableCopy];
        [c addEntriesFromDictionary:need];
        e.c = c;
    }
    e.onSave = ^(NSMutableDictionary *c) {
        NSMutableArray *b = [[MVKhach book] mutableCopy];
        if (![b containsObject:c]) [b insertObject:c atIndex:0];
        [MVKhach saveBook:b];
    };
    [self.navigationController pushViewController:e animated:YES];
}

// Ý 1: tạo khách từ đoạn chat đã chép
- (void)_fromClipboard:(BOOL)ai {
    NSString *chat = UIPasteboard.generalPasteboard.string;
    if (chat.length < 6) { KHToast(@"Chép đoạn tin nhắn của khách trước"); return; }
    if (!ai) { [self _addWith:[MVKhach parseNeed:chat]]; return; }
    UIAlertController *wait = [UIAlertController alertControllerWithTitle:@"✨ Claude đang đọc…" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:wait animated:YES completion:nil];
    __weak typeof(self) ws = self;
    MVKHAIExtract(chat, ^(NSDictionary *need, NSString *err) {
        [wait dismissViewControllerAnimated:YES completion:^{
            __strong typeof(ws) s = ws; if (!s) return;
            NSMutableDictionary *n = [[MVKhach parseNeed:chat] mutableCopy];   // AI ghi đè phần đọc được
            for (NSString *k in need) {
                id v = need[k];
                if ([v isKindOfClass:NSString.class] && ![v length]) continue;
                if ([v isKindOfClass:NSNumber.class] && [v doubleValue] <= 0) continue;
                if ([v isKindOfClass:NSArray.class] && ![v count]) continue;
                n[k] = v;
            }
            if (err) KHToast([@"Claude lỗi, dùng bản tự đọc: " stringByAppendingString:err]);
            [s _addWith:n];
        }];
    });
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return s == 0 ? _alerts.count : MAX(_rows.count, (NSUInteger)1); }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (s == 0) return _alerts.count ? @"Cần làm" : nil;
    return [NSString stringWithFormat:@"%lu khách", (unsigned long)_rows.count];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    if (ip.section == 0) {
        NSDictionary *a = _alerts[ip.row];
        c.textLabel.text = [NSString stringWithFormat:@"%@%@", [a[@"icon"] length] ? [a[@"icon"] stringByAppendingString:@" "] : @"", a[@"text"]];
        c.textLabel.numberOfLines = 0;
        c.textLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
        c.backgroundColor = [a[@"icon"] isEqualToString:@"🔔"] ? [UIColor.systemYellowColor colorWithAlphaComponent:0.18]
                          : [a[@"icon"] isEqualToString:@"📅"] ? [UIColor.systemBlueColor colorWithAlphaComponent:0.12]
                          : [UIColor.systemRedColor colorWithAlphaComponent:0.10];
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }
    if (!_rows.count) {
        c.textLabel.text = [MVKhach book].count ? @"Không có khách ở mục này" : @"Bấm ＋ để thêm khách đầu tiên";
        c.textLabel.textColor = UIColor.secondaryLabelColor;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    NSMutableDictionary *k = _rows[ip.row];
    NSString *name = [k[@"name"] length] ? k[@"name"] : @"Khách";
    NSMutableAttributedString *t = [[NSMutableAttributedString alloc] initWithString:name attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold] }];
    NSInteger src = MIN(MAX([k[@"src"] integerValue], 0), 2);
    UIColor *sc = @[ UIColor.systemBlueColor, UIColor.systemPurpleColor, UIColor.systemGreenColor ][src];
    [t appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"  %@", KHSrcNames()[src]]
        attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:12 weight:UIFontWeightBold], NSForegroundColorAttributeName: sc }]];
    if (KHReminder(k)) [t appendAttributedString:[[NSAttributedString alloc] initWithString:@"  🔴"]];
    c.textLabel.attributedText = t;
    NSMutableArray *d = [NSMutableArray array];
    NSString *need = KHNeedLine(k);
    if (need.length) [d addObject:need];
    if ([k[@"areas"] count]) [d addObject:[@"📍 " stringByAppendingString:[k[@"areas"] componentsJoinedByString:@", "]]];
    NSString *rem = KHReminder(k); if (rem) [d addObject:rem];
    c.detailTextLabel.text = [d componentsJoinedByString:@"\n"];
    c.detailTextLabel.numberOfLines = 0;
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    // ảnh đại diện chữ cái đầu
    NSString *ini = @"?";
    for (NSString *w in [name componentsSeparatedByString:@" "].reverseObjectEnumerator)
        if (w.length) { ini = [w substringToIndex:1].uppercaseString; break; }
    UIColor *bg = @[ UIColor.systemOrangeColor, UIColor.systemTealColor, UIColor.systemPinkColor, UIColor.systemIndigoColor, UIColor.systemGreenColor ][(NSUInteger)labs((long)name.hash) % 5];
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(42, 42)];
    c.imageView.image = [r imageWithActions:^(__unused UIGraphicsImageRendererContext *x) {
        [bg setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, 42, 42)] fill];
        NSDictionary *at = @{ NSFontAttributeName: [UIFont systemFontOfSize:18 weight:UIFontWeightBold], NSForegroundColorAttributeName: UIColor.whiteColor };
        CGSize sz = [ini sizeWithAttributes:at];
        [ini drawAtPoint:CGPointMake((42 - sz.width) / 2, (42 - sz.height) / 2) withAttributes:at];
    }];
    // số căn hợp bên phải
    UILabel *n = [UILabel new];
    n.numberOfLines = 2; n.textAlignment = NSTextAlignmentCenter;
    NSMutableAttributedString *ns = [[NSMutableAttributedString alloc] initWithString:[NSString stringWithFormat:@"%@\n", _counts[k[@"id"]] ?: @0]
        attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:22 weight:UIFontWeightBold], NSForegroundColorAttributeName: UIColor.systemGreenColor }];
    [ns appendAttributedString:[[NSAttributedString alloc] initWithString:@"căn hợp" attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:11], NSForegroundColorAttributeName: UIColor.secondaryLabelColor }]];
    n.attributedText = ns;
    n.frame = CGRectMake(0, 0, 56, 44);
    c.accessoryView = n;
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSMutableDictionary *c = ip.section == 0 ? _alerts[ip.row][@"c"] : (_rows.count ? _rows[ip.row] : nil);
    if (!c) return;
    MVKhachDetailController *d = [MVKhachDetailController new];
    d.c = c;
    [self.navigationController pushViewController:d animated:YES];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section != 1 || !_rows.count) return nil;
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
