#import "MVDuyet.h"
#import "MVStore.h"
#import "MVShared.h"
#import "MVToast.h"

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
}

+ (NSUInteger)expiringSoonCount {
    NSUInteger n = 0;
    for (NSDictionary *m in [self book]) if (DDaysLeft(m) <= 3) n++;
    return n;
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
            [b setTitle:[NSString stringWithFormat:@"%ld", (long)k] forState:UIControlStateNormal];
            b.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
            b.layer.cornerRadius = 6; b.tag = k;
            [b addTarget:self action:@selector(_tap:) forControlEvents:UIControlEventTouchUpInside];
            [self addSubview:b]; [_b addObject:b];
        }
        [self _paint];
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat gap = 6, w = (self.bounds.size.width - 5 * gap) / 6, h = 38;
    for (UIButton *b in _b) { NSInteger k = b.tag - 1; b.frame = CGRectMake((k % 6) * (w + gap), (k / 6) * (h + gap), w, h); }
}
- (CGSize)intrinsicContentSize { return CGSizeMake(UIViewNoIntrinsicMetric, 38 * 2 + 6); }
- (void)setMonths:(NSInteger)m { _months = MAX(1, MIN(12, m)); [self _paint]; }
- (void)_tap:(UIButton *)b { self.months = b.tag; [[UISelectionFeedbackGenerator new] selectionChanged]; if (self.onChange) self.onChange(self.months); }
- (void)_paint {
    for (UIButton *b in _b) {
        BOOL on = b.tag == _months;
        b.backgroundColor = on ? UIColor.systemBlueColor : UIColor.tertiarySystemFillColor;
        [b setTitleColor:on ? UIColor.whiteColor : UIColor.labelColor forState:UIControlStateNormal];
    }
}
@end

// ---- Form chung: hàng nhập liệu ------------------------------------------

static UITextField *DField(NSString *ph, NSString *val, UIKeyboardType kt) {
    UITextField *f = [UITextField new];
    f.placeholder = ph; f.text = val; f.keyboardType = kt;
    f.borderStyle = UITextBorderStyleNone;
    f.backgroundColor = UIColor.tertiarySystemFillColor;
    f.layer.cornerRadius = 8;
    f.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 10)]; f.leftViewMode = UITextFieldViewModeAlways;
    f.clearButtonMode = UITextFieldViewModeWhileEditing;
    [f.heightAnchor constraintEqualToConstant:42].active = YES;
    return f;
}
static UILabel *DCap(NSString *t) {
    UILabel *l = [UILabel new]; l.text = t; l.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold]; l.textColor = UIColor.secondaryLabelColor;
    return l;
}
static UIView *DDateRow(NSString *cap, UIDatePicker **out, NSDate *val) {
    UIDatePicker *p = [UIDatePicker new];
    p.datePickerMode = UIDatePickerModeDate;
    if (@available(iOS 14.0, *)) p.preferredDatePickerStyle = UIDatePickerStyleCompact;
    p.locale = [NSLocale localeWithLocaleIdentifier:@"vi_VN"];
    p.date = val ?: [NSDate date];
    UILabel *l = DCap(cap); l.font = [UIFont systemFontOfSize:15]; l.textColor = UIColor.labelColor;
    UIStackView *s = [[UIStackView alloc] initWithArrangedSubviews:@[ l, p ]];
    s.alignment = UIStackViewAlignmentCenter;
    *out = p;
    return s;
}
static UILabel *DPreview(void) {
    UILabel *l = [UILabel new]; l.numberOfLines = 0; l.font = [UIFont systemFontOfSize:14];
    l.backgroundColor = DHex(0x13261b, 1); l.textColor = DHex(0xcfeedd, 1);
    l.layer.cornerRadius = 8; l.layer.borderWidth = 1; l.layer.borderColor = DHex(0x2f6b47, 1).CGColor; l.clipsToBounds = YES;
    return l;
}

@interface MVDFormController : UIViewController
@property (nonatomic, strong) UIStackView *stack;
@end
@implementation MVDFormController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    UIScrollView *sc = [UIScrollView new];
    sc.translatesAutoresizingMaskIntoConstraints = NO;
    sc.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    [self.view addSubview:sc];
    _stack = [UIStackView new];
    _stack.axis = UILayoutConstraintAxisVertical; _stack.spacing = 10;
    _stack.translatesAutoresizingMaskIntoConstraints = NO;
    [sc addSubview:_stack];
    [NSLayoutConstraint activateConstraints:@[
        [sc.topAnchor constraintEqualToAnchor:self.view.topAnchor], [sc.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [sc.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor], [sc.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_stack.topAnchor constraintEqualToAnchor:sc.contentLayoutGuide.topAnchor constant:14],
        [_stack.bottomAnchor constraintEqualToAnchor:sc.contentLayoutGuide.bottomAnchor constant:-30],
        [_stack.leadingAnchor constraintEqualToAnchor:sc.frameLayoutGuide.leadingAnchor constant:16],
        [_stack.trailingAnchor constraintEqualToAnchor:sc.frameLayoutGuide.trailingAnchor constant:-16],
    ]];
}
@end

// ---- Gia hạn --------------------------------------------------------------

@interface MVDRenewController : MVDFormController
@property (nonatomic, strong) NSMutableDictionary *m;
@property (nonatomic, copy) void (^done)(void);
@end
@implementation MVDRenewController {
    MVDMonthGrid *_grid; UITextField *_amt, *_note; UIDatePicker *_paid; UILabel *_prev;
    BOOL _amtTouched;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = [NSString stringWithFormat:@"🔄 Gia hạn · %@", self.m[@"name"] ?: @""];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(_cancel)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(_save)];
    NSInteger left = DDaysLeft(self.m);
    UILabel *cur = DCap(left >= 0 ? [NSString stringWithFormat:@"Đang hết hạn %@ (còn %ld ngày)", DDate(self.m[@"exp"]), (long)left]
                                  : [NSString stringWithFormat:@"Đã hết hạn %@ (%ld ngày trước) → tính từ hôm nay", DDate(self.m[@"exp"]), (long)-left]);
    cur.numberOfLines = 0;
    [self.stack addArrangedSubview:cur];
    [self.stack addArrangedSubview:DCap(@"Số tháng gia hạn")];
    _grid = [MVDMonthGrid new];
    __weak typeof(self) ws = self;
    _grid.onChange = ^(NSInteger mo) { [ws _autoAmount]; [ws _update]; };
    [self.stack addArrangedSubview:_grid];
    [self.stack addArrangedSubview:DCap(@"Số tiền đã chuyển khoản (gõ 300 = 300k, 1tr5…)")];
    _amt = DField(@"300k", nil, UIKeyboardTypeDefault);
    [_amt addTarget:self action:@selector(_amtEdited) forControlEvents:UIControlEventEditingChanged];
    [self.stack addArrangedSubview:_amt];
    UIDatePicker *p; [self.stack addArrangedSubview:DDateRow(@"Ngày nhận tiền", &p, [NSDate date])]; _paid = p;
    _note = DField(@"Ghi chú (vd CK Vietcombank)", nil, UIKeyboardTypeDefault);
    [self.stack addArrangedSubview:_note];
    _prev = DPreview();
    [self.stack addArrangedSubview:_prev];
    [self _autoAmount];
    [self _update];
}
- (void)_amtEdited { _amtTouched = YES; [self _update]; }
- (void)_autoAmount {   // tự điền theo giá 1 tháng gần nhất (chưa gõ tay)
    if (_amtTouched) return;
    double rate = DLastRate();
    _amt.text = rate > 0 ? DShort(rate * _grid.months) : @"";
}
- (NSDate *)_newExp {
    NSDate *base = self.m[@"exp"];
    if (![base isKindOfClass:NSDate.class] || DDaysLeft(self.m) < 0) base = DStartOfDay(nil);
    return DAddMonths(base, _grid.months);
}
- (void)_update {
    double a = DParseMoney(_amt.text), tot = DTotal(self.m);
    _prev.text = [NSString stringWithFormat:@"  Hết hạn mới: %@ (+%ld tháng)\n  Tổng đã chuyển: %@ → %@ · %lu lần  ",
                  DDate([self _newExp]), (long)_grid.months, DMoney(tot), DMoney(tot + a), (unsigned long)[self.m[@"pays"] count] + (a > 0)];
}
- (void)_cancel { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)_save {
    double a = DParseMoney(_amt.text);
    self.m[@"exp"] = [self _newExp];
    NSMutableArray *pays = self.m[@"pays"] ?: (self.m[@"pays"] = [NSMutableArray array]);
    [pays addObject:[@{ @"d": _paid.date, @"a": @(a), @"m": @(_grid.months), @"n": _note.text ?: @"" } mutableCopy]];
    [MVDuyet save];
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    void (^d)(void) = self.done;
    [self dismissViewControllerAnimated:YES completion:^{ if (d) d(); }];
}
@end

// ---- Thêm / Sửa thành viên ----------------------------------------------

@interface MVDEditController : MVDFormController
@property (nonatomic, strong) NSMutableDictionary *m;   // nil = thêm mới
@property (nonatomic, copy) void (^done)(void);
@end
@implementation MVDEditController {
    UITextField *_name, *_fb, *_zalo, *_note, *_amt;
    UIDatePicker *_reg, *_exp;
    MVDMonthGrid *_grid; UILabel *_prev; BOOL _amtTouched;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    BOOL add = !self.m;
    self.title = add ? @"Thêm thành viên" : @"Sửa thành viên";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(_cancel)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(_save)];
    [self.stack addArrangedSubview:DCap(@"Tên")];
    _name = DField(@"Tên thành viên", self.m[@"name"], UIKeyboardTypeDefault); [self.stack addArrangedSubview:_name];
    [self.stack addArrangedSubview:DCap(@"Link Facebook")];
    _fb = DField(@"facebook.com/…", self.m[@"fb"], UIKeyboardTypeURL); _fb.autocapitalizationType = UITextAutocapitalizationTypeNone; [self.stack addArrangedSubview:_fb];
    [self.stack addArrangedSubview:DCap(@"Zalo (SĐT)")];
    _zalo = DField(@"09xx xxx xxx", self.m[@"zalo"], UIKeyboardTypePhonePad); [self.stack addArrangedSubview:_zalo];
    UIDatePicker *p;
    [self.stack addArrangedSubview:DDateRow(@"Ngày đăng ký", &p, self.m[@"reg"])]; _reg = p;
    if (add) {
        [self.stack addArrangedSubview:DCap(@"Số tháng")];
        _grid = [MVDMonthGrid new];
        __weak typeof(self) ws = self;
        _grid.onChange = ^(NSInteger mo) { [ws _autoAmount]; [ws _update]; };
        [self.stack addArrangedSubview:_grid];
        [self.stack addArrangedSubview:DCap(@"Số tiền chuyển khoản (gõ 300 = 300k, 1tr5…)")];
        _amt = DField(@"300k", nil, UIKeyboardTypeDefault);
        [_amt addTarget:self action:@selector(_amtEdited) forControlEvents:UIControlEventEditingChanged];
        [self.stack addArrangedSubview:_amt];
        [_reg addTarget:self action:@selector(_update) forControlEvents:UIControlEventValueChanged];
    } else {
        [self.stack addArrangedSubview:DDateRow(@"Ngày hết hạn", &p, self.m[@"exp"])]; _exp = p;
    }
    [self.stack addArrangedSubview:DCap(@"Ghi chú")];
    _note = DField(@"", self.m[@"note"], UIKeyboardTypeDefault); [self.stack addArrangedSubview:_note];
    if (add) { _prev = DPreview(); [self.stack addArrangedSubview:_prev]; [self _autoAmount]; [self _update]; }
    else [self _payHistory];
}
- (void)_amtEdited { _amtTouched = YES; [self _update]; }
- (void)_autoAmount {
    if (_amtTouched) return;
    double rate = DLastRate();
    _amt.text = rate > 0 ? DShort(rate * _grid.months) : @"";
}
- (void)_update { _prev.text = [NSString stringWithFormat:@"  Hết hạn: %@  ", DDate(DAddMonths(DStartOfDay(_reg.date), _grid.months))]; }

// lịch sử chuyển khoản (sửa thành viên): chạm 1 lần để xoá lần chuyển nhập nhầm
- (void)_payHistory {
    NSArray *pays = self.m[@"pays"];
    [self.stack addArrangedSubview:DCap([NSString stringWithFormat:@"Các lần chuyển khoản (%lu) · tổng %@ · chạm để xoá lần nhập nhầm", (unsigned long)pays.count, DMoney(DTotal(self.m))])];
    [pays enumerateObjectsWithOptions:NSEnumerationReverse usingBlock:^(NSDictionary *p, NSUInteger i, BOOL *st) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        NSString *t = [NSString stringWithFormat:@"%@ · %@ · %@ tháng%@", DDate(p[@"d"]), DMoney([p[@"a"] doubleValue]), p[@"m"] ?: @"?",
                       [p[@"n"] length] ? [@" · " stringByAppendingString:p[@"n"]] : @""];
        [b setTitle:t forState:UIControlStateNormal];
        b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        b.contentEdgeInsets = UIEdgeInsetsMake(8, 10, 8, 10);
        b.backgroundColor = UIColor.tertiarySystemFillColor; b.layer.cornerRadius = 8;
        b.tintColor = UIColor.labelColor; b.tag = i;
        [b addTarget:self action:@selector(_delPay:) forControlEvents:UIControlEventTouchUpInside];
        [self.stack addArrangedSubview:b];
    }];
}
- (void)_delPay:(UIButton *)b {
    NSMutableArray *pays = self.m[@"pays"];
    if (b.tag >= (NSInteger)pays.count) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Xoá lần chuyển này?" message:[b titleForState:UIControlStateNormal] preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
        [pays removeObjectAtIndex:b.tag]; [MVDuyet save]; [b removeFromSuperview];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)_cancel { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)_save {
    NSString *name = [_name.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (!name.length) {
        NSString *fb = _fb.text.lastPathComponent;   // không có tên: lấy đuôi link FB
        name = fb.length ? fb : @"(chưa đặt tên)";
    }
    NSMutableDictionary *m = self.m;
    if (!m) {
        m = [@{ @"id": NSUUID.UUID.UUIDString, @"pays": [NSMutableArray array] } mutableCopy];
        double a = DParseMoney(_amt.text);
        m[@"exp"] = DAddMonths(DStartOfDay(_reg.date), _grid.months);
        [m[@"pays"] addObject:[@{ @"d": _reg.date, @"a": @(a), @"m": @(_grid.months), @"n": @"đăng ký" } mutableCopy]];
            [[MVDuyet book] addObject:m];
    } else m[@"exp"] = DStartOfDay(_exp.date);
    m[@"name"] = name; m[@"fb"] = _fb.text ?: @""; m[@"zalo"] = _zalo.text ?: @""; m[@"note"] = _note.text ?: @"";
    m[@"reg"] = DStartOfDay(_reg.date);
    [MVDuyet save];
    void (^d)(void) = self.done;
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

// ---- Danh sách ------------------------------------------------------------

@implementation MVDuyetController {
    NSInteger _filter;   // 0 tất cả · 1 còn hạn · 2 sắp hết (≤ 7 ngày) · 3 hết hạn
    NSArray<NSMutableDictionary *> *_rows;
    UISegmentedControl *_seg;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"✅ Phê duyệt bài";
    UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(_add)];
    UIBarButtonItem *st = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"chart.bar.fill"] style:UIBarButtonItemStylePlain target:self action:@selector(_stats)];
    self.navigationItem.rightBarButtonItems = @[ add, st ];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 150;
    [self _reload];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self _reload]; }

static NSInteger DGroup(NSDictionary *m) { NSInteger d = DDaysLeft(m); return d < 0 ? 3 : d <= 7 ? 2 : 1; }

- (void)_reload {
    NSArray *book = [MVDuyet book];
    NSInteger cnt[4] = { (NSInteger)book.count, 0, 0, 0 };
    for (NSDictionary *m in book) { NSInteger g = DGroup(m); cnt[g]++; if (g == 2) cnt[1]++; }   // sắp hết vẫn là còn hạn
    NSMutableArray *rows = [NSMutableArray array];
    for (NSMutableDictionary *m in book) {
        NSInteger g = DGroup(m);
        if (_filter == 0 || g == _filter || (_filter == 1 && g == 2)) [rows addObject:m];
    }
    _rows = rows;
    // đầu trang: lọc + tổng tiền
    CGFloat W = self.view.bounds.size.width ?: UIScreen.mainScreen.bounds.size.width;
    UIView *h = [[UIView alloc] initWithFrame:CGRectMake(0, 0, W, 112)];
    _seg = [[UISegmentedControl alloc] initWithItems:@[ [NSString stringWithFormat:@"Tất cả %ld", (long)cnt[0]], [NSString stringWithFormat:@"Còn hạn %ld", (long)cnt[1]],
                                                        [NSString stringWithFormat:@"Sắp hết %ld", (long)cnt[2]], [NSString stringWithFormat:@"Hết hạn %ld", (long)cnt[3]] ]];
    _seg.selectedSegmentIndex = _filter;
    _seg.frame = CGRectMake(16, 8, W - 32, 32);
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
    NSArray *tiles = @[ @[ DShort(mon), [NSString stringWithFormat:@"tháng %ld", (long)now.month], @0x30d158 ],
                        @[ DShort(yr), [NSString stringWithFormat:@"năm %ld", (long)now.year], @0xffffff ],
                        @[ [NSString stringWithFormat:@"%ld", (long)(cnt[2] + cnt[3])], @"sắp hết / hết hạn", @0xff9f43 ] ];
    CGFloat tw = (W - 32 - 12) / 3;
    for (NSUInteger k = 0; k < 3; k++) {
        UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(16 + k * (tw + 6), 48, tw, 56)];
        t.numberOfLines = 2; t.textAlignment = NSTextAlignmentCenter;
        t.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor; t.layer.cornerRadius = 9; t.clipsToBounds = YES;
        NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:[tiles[k][0] stringByAppendingString:@"\n"]
            attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:17 weight:UIFontWeightBold], NSForegroundColorAttributeName: DHex([tiles[k][2] unsignedIntValue], 1) }];
        [a appendAttributedString:[[NSAttributedString alloc] initWithString:tiles[k][1] attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:11], NSForegroundColorAttributeName: UIColor.secondaryLabelColor }]];
        t.attributedText = a;
        [h addSubview:t];
    }
    self.tableView.tableHeaderView = h;
    [self.tableView reloadData];
}
- (void)_filterChanged:(UISegmentedControl *)s { _filter = s.selectedSegmentIndex; [self _reload]; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return MAX(_rows.count, 1); }

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (!_rows.count) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        c.textLabel.text = [MVDuyet book].count ? @"Không có ai trong mục này" : @"Chưa có thành viên · bấm ＋ để thêm";
        c.textLabel.textColor = UIColor.secondaryLabelColor; c.textLabel.numberOfLines = 0;
        return c;
    }
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    NSMutableDictionary *m = _rows[ip.row];
    NSUInteger stt = [[MVDuyet book] indexOfObject:m] + 1;
    NSInteger left = DDaysLeft(m), g = DGroup(m);
    uint32_t col = g == 3 ? 0xff6b6b : g == 2 ? 0xff9f43 : 0x30d158;

    UILabel *name = [UILabel new]; name.numberOfLines = 1;
    NSMutableAttributedString *nt = [[NSMutableAttributedString alloc] initWithString:[NSString stringWithFormat:@"%lu. ", (unsigned long)stt]
        attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:16 weight:UIFontWeightBold], NSForegroundColorAttributeName: UIColor.secondaryLabelColor }];
    [nt appendAttributedString:[[NSAttributedString alloc] initWithString:m[@"name"] ?: @"" attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:16 weight:UIFontWeightBold] }]];
    name.attributedText = nt;
    UILabel *badge = [UILabel new];
    badge.text = [NSString stringWithFormat:@" %@ ", left == -9999 ? @"chưa có hạn" : left < 0 ? [NSString stringWithFormat:@"hết hạn %ld ngày", (long)-left] : left == 0 ? @"hết hạn hôm nay" : [NSString stringWithFormat:@"còn %ld ngày", (long)left]];
    badge.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold]; badge.textColor = DHex(col, 1);
    badge.backgroundColor = DHex(col, 0.16); badge.layer.cornerRadius = 4; badge.clipsToBounds = YES;
    [badge setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *top = [[UIStackView alloc] initWithArrangedSubviews:@[ name, badge ]]; top.spacing = 8; top.alignment = UIStackViewAlignmentCenter;

    UILabel *info = [UILabel new]; info.numberOfLines = 0; info.font = [UIFont systemFontOfSize:13]; info.textColor = UIColor.secondaryLabelColor;
    NSMutableAttributedString *it = [[NSMutableAttributedString alloc] init];
    NSDictionary *sec = @{ NSFontAttributeName: [UIFont systemFontOfSize:13], NSForegroundColorAttributeName: UIColor.secondaryLabelColor };
    if ([m[@"fb"] length]) { [it appendAttributedString:[[NSAttributedString alloc] initWithString:@"FB: " attributes:sec]];
        [it appendAttributedString:[[NSAttributedString alloc] initWithString:[m[@"fb"] stringByReplacingOccurrencesOfString:@"https://" withString:@""] attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:13], NSForegroundColorAttributeName: UIColor.systemBlueColor }]]; }
    if ([m[@"zalo"] length]) [it appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"%@Zalo: %@", it.length ? @" · " : @"", m[@"zalo"]] attributes:sec]];
    [it appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"%@Đăng ký %@ · Hết hạn ", it.length ? @"\n" : @"", DDate(m[@"reg"])] attributes:sec]];
    [it appendAttributedString:[[NSAttributedString alloc] initWithString:DDate(m[@"exp"]) attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:13 weight:UIFontWeightBold], NSForegroundColorAttributeName: g == 1 ? UIColor.labelColor : DHex(col, 1) }]];
    [it appendAttributedString:[[NSAttributedString alloc] initWithString:@"\nĐã chuyển: " attributes:sec]];
    [it appendAttributedString:[[NSAttributedString alloc] initWithString:DMoney(DTotal(m)) attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:13 weight:UIFontWeightBold], NSForegroundColorAttributeName: DHex(0x30d158, 1) }]];
    [it appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@" · %lu lần%@", (unsigned long)[m[@"pays"] count], [m[@"note"] length] ? [@" · " stringByAppendingString:m[@"note"]] : @""] attributes:sec]];
    info.attributedText = it;

    UIStackView *btns = [UIStackView new]; btns.spacing = 6; btns.distribution = UIStackViewDistributionFillEqually;
    NSArray *defs = @[ @[ @"🔄 Gia hạn", @"_renew:" ], @[ g >= 2 ? @"💬 Nhắc" : @"💬 Zalo", @"_zalo:" ], @[ @"📘 FB", @"_fb:" ], @[ @"✏️ Sửa", @"_edit:" ] ];
    for (NSArray *d in defs) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:d[0] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        b.titleLabel.adjustsFontSizeToFitWidth = YES; b.titleLabel.minimumScaleFactor = 0.7;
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
    [self presentViewController:n animated:YES completion:nil];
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
- (void)_fb:(UIButton *)b {
    NSString *u = [self _member:b][@"fb"];
    if (!u.length) { [MVToast showMessage:@"Chưa có link Facebook"]; return; }
    if (![u hasPrefix:@"http"]) u = [@"https://" stringByAppendingString:u];
    DOpen(u);
}
// Zalo: mở chat; người sắp hết / hết hạn: chép sẵn câu nhắc gia hạn để dán
- (void)_zalo:(UIButton *)b {
    NSMutableDictionary *m = [self _member:b];
    NSString *ph = DDigits(m[@"zalo"]);
    if ([ph hasPrefix:@"84"]) ph = [@"0" stringByAppendingString:[ph substringFromIndex:2]];
    if (!ph.length) { [MVToast showMessage:@"Chưa có số Zalo"]; return; }
    if (DGroup(m) >= 2) {
        NSInteger left = DDaysLeft(m);
        UIPasteboard.generalPasteboard.string = left >= 0
            ? [NSString stringWithFormat:@"Chào %@, gói duyệt bài tự động trong nhóm của bạn sẽ hết hạn ngày %@ (còn %ld ngày). Bạn gia hạn thêm để bài vẫn được duyệt tự động nhé!", m[@"name"], DDate(m[@"exp"]), (long)left]
            : [NSString stringWithFormat:@"Chào %@, gói duyệt bài tự động trong nhóm của bạn đã hết hạn ngày %@. Bạn gia hạn thêm để bài tiếp tục được duyệt tự động nhé!", m[@"name"], DDate(m[@"exp"])];
        [MVToast showMessage:@"💬 Đã chép câu nhắc gia hạn · dán vào Zalo"];
    }
    DOpen([@"https://zalo.me/" stringByAppendingString:ph]);
}
- (void)_stats { [self.navigationController pushViewController:[MVDStatsController new] animated:YES]; }

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (!_rows.count) return nil;
    NSMutableDictionary *m = _rows[ip.row];
    __weak typeof(self) ws = self;
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Xoá" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
        UIAlertController *al = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Xoá %@?", m[@"name"]]
                                                                    message:@"Xoá cả lịch sử chuyển khoản của người này (thống kê tiền sẽ trừ đi)." preferredStyle:UIAlertControllerStyleAlert];
        [al addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:^(id _) { done(NO); }]];
        [al addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
            [[MVDuyet book] removeObject:m]; [MVDuyet save]; [ws _reload]; done(YES);
        }]];
        [ws presentViewController:al animated:YES completion:nil];
    }];
    return [UISwipeActionsConfiguration configurationWithActions:@[ del ]];
}
@end
