#import "MVFilterSheet.h"

static NSString *const kMVLastFilter = @"mvLastFilterSheet";

@implementation MVFilterState
- (instancetype)init {
    if ((self = [super init])) { _beds = [NSMutableSet set]; _folders = [NSMutableArray array]; _pMax = 1e9; _aMax = 1e9; }
    return self;
}
- (NSDictionary *)dict {
    return @{ @"kind": @(_kind), @"beds": _beds.allObjects ?: @[], @"pOn": @(_pOn), @"aOn": @(_aOn),
              @"pMin": @(_pMin), @"pMax": @(_pMax), @"aMin": @(_aMin), @"aMax": @(_aMax), @"folders": [_folders copy] ?: @[] };
}
+ (instancetype)fromDict:(NSDictionary *)d {
    MVFilterState *s = [MVFilterState new];
    if (![d isKindOfClass:NSDictionary.class]) return s;
    s.kind = [d[@"kind"] integerValue];
    for (id b in d[@"beds"]) if ([b isKindOfClass:NSNumber.class]) [s.beds addObject:b];
    s.pOn = [d[@"pOn"] boolValue]; s.aOn = [d[@"aOn"] boolValue];
    s.pMin = [d[@"pMin"] doubleValue]; s.pMax = d[@"pMax"] ? [d[@"pMax"] doubleValue] : 1e9;
    s.aMin = [d[@"aMin"] doubleValue]; s.aMax = d[@"aMax"] ? [d[@"aMax"] doubleValue] : 1e9;
    for (id f in d[@"folders"]) if ([f isKindOfClass:NSString.class]) [s.folders addObject:f];
    return s;
}
- (BOOL)isEmpty { return (_kind == 0 || _kind == 3) && !_beds.count && !_pOn && !_aOn && !_folders.count; }
@end

// ===== hàng nút tự xuống dòng =====
@interface MVFlow : UIView
@end
@implementation MVFlow
- (CGFloat)_layout:(CGFloat)w apply:(BOOL)apply {
    CGFloat x = 0, y = 0, rowH = 0, gap = 7;
    for (UIView *v in self.subviews) {
        CGSize s = [v sizeThatFits:CGSizeMake(w, 40)];
        s.width = MIN(ceil(s.width), w); s.height = 34;
        if (x > 0 && x + s.width > w) { x = 0; y += rowH + gap; rowH = 0; }
        if (apply) v.frame = CGRectMake(x, y, s.width, s.height);
        x += s.width + gap; rowH = MAX(rowH, s.height);
    }
    return self.subviews.count ? y + rowH : 0;
}
- (void)layoutSubviews { [super layoutSubviews]; [self _layout:self.bounds.size.width apply:YES]; [self invalidateIntrinsicContentSize]; }
- (CGSize)intrinsicContentSize {
    CGFloat w = self.bounds.size.width > 10 ? self.bounds.size.width : UIScreen.mainScreen.bounds.size.width - 32;
    return CGSizeMake(UIViewNoIntrinsicMetric, [self _layout:w apply:NO]);
}
@end

static UIColor *MVFHex(unsigned v, CGFloat a) { return [UIColor colorWithRed:((v >> 16) & 255) / 255.0 green:((v >> 8) & 255) / 255.0 blue:(v & 255) / 255.0 alpha:a]; }
typedef struct { unsigned on, lt; } MVFRamp;          // màu đậm (đang chọn) · màu nhạt (chữ khi chưa chọn)
static const MVFRamp kCoral = { 0xD85A30, 0xF0997B }, kBlue = { 0x378ADD, 0x85B7EB }, kGreen = { 0x639922, 0x97C459 },
                     kTeal = { 0x1D9E75, 0x5DCAA5 }, kPurple = { 0x7F77DD, 0xAFA9EC }, kAmber = { 0xBA7517, 0xEF9F27 },
                     kPink = { 0xD4537E, 0xED93B1 }, kRed = { 0xE24B4A, 0xF09595 };

static NSString *MVFNum(double v) {
    return fabs(v - round(v)) < 0.01 ? [NSString stringWithFormat:@"%.0f", v] : [[NSString stringWithFormat:@"%.1f", v] stringByReplacingOccurrencesOfString:@"." withString:@","];
}

@implementation MVFilterSheet {
    UIStackView *_stack;
    UIButton *_go;
    NSUInteger _count;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = MVFHex(0x141416, 1);
    if (!self.st) self.st = [MVFilterState new];

    UILabel *title = [UILabel new];
    title.text = @"🎨 Lọc căn";
    title.font = [UIFont systemFontOfSize:20 weight:UIFontWeightBold];
    title.textColor = UIColor.whiteColor;
    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"Xong" forState:UIControlStateNormal];
    close.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    [close addTarget:self action:@selector(_done) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:@[title, close]];
    head.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:head];

    UIScrollView *sc = [UIScrollView new];
    sc.translatesAutoresizingMaskIntoConstraints = NO;
    sc.alwaysBounceVertical = YES;
    [self.view addSubview:sc];
    _stack = [UIStackView new];
    _stack.axis = UILayoutConstraintAxisVertical;
    _stack.spacing = 8;
    _stack.translatesAutoresizingMaskIntoConstraints = NO;
    [sc addSubview:_stack];

    UIButton *clear = [self _bar:@"✕ Xoá lọc" color:kRed solid:NO];
    [clear addTarget:self action:@selector(_clear) forControlEvents:UIControlEventTouchUpInside];
    UIButton *last = [self _bar:@"↺ Lần trước" color:kPurple solid:NO];
    [last addTarget:self action:@selector(_last) forControlEvents:UIControlEventTouchUpInside];
    _go = [self _bar:@"Xem" color:kTeal solid:YES];
    [_go addTarget:self action:@selector(_done) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *bar = [[UIStackView alloc] initWithArrangedSubviews:@[clear, last, _go]];
    bar.spacing = 8;
    bar.distribution = UIStackViewDistributionFill;
    [_go setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:bar];

    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [head.topAnchor constraintEqualToAnchor:g.topAnchor constant:14],
        [head.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:16],
        [head.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-16],
        [sc.topAnchor constraintEqualToAnchor:head.bottomAnchor constant:6],
        [sc.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
        [sc.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [sc.bottomAnchor constraintEqualToAnchor:bar.topAnchor constant:-8],
        [_stack.topAnchor constraintEqualToAnchor:sc.contentLayoutGuide.topAnchor constant:4],
        [_stack.bottomAnchor constraintEqualToAnchor:sc.contentLayoutGuide.bottomAnchor constant:-12],
        [_stack.leadingAnchor constraintEqualToAnchor:sc.frameLayoutGuide.leadingAnchor constant:16],
        [_stack.trailingAnchor constraintEqualToAnchor:sc.frameLayoutGuide.trailingAnchor constant:-16],
        [bar.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:16],
        [bar.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-16],
        [bar.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-10],
        [bar.heightAnchor constraintEqualToConstant:44],
    ]];
    [self _changed];
}

- (UIButton *)_bar:(NSString *)t color:(MVFRamp)c solid:(BOOL)solid {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:t forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    b.layer.cornerRadius = 12;
    b.layer.borderWidth = 1;
    b.layer.borderColor = MVFHex(c.on, solid ? 1 : 0.7).CGColor;
    b.backgroundColor = solid ? MVFHex(c.on, 1) : MVFHex(c.on, 0.15);
    [b setTitleColor:solid ? UIColor.whiteColor : MVFHex(c.lt, 1) forState:UIControlStateNormal];
    b.contentEdgeInsets = UIEdgeInsetsMake(0, 14, 0, 14);
    return b;
}

- (UIButton *)_chip:(NSString *)t color:(MVFRamp)c on:(BOOL)on tap:(void (^)(void))tap {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setTitle:(on ? [@"✓ " stringByAppendingString:t] : t) forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:14 weight:on ? UIFontWeightBold : UIFontWeightMedium];
    b.contentEdgeInsets = UIEdgeInsetsMake(0, 13, 0, 13);
    b.layer.cornerRadius = 17;
    b.layer.borderWidth = 1.2;
    b.layer.borderColor = MVFHex(c.on, on ? 1 : 0.65).CGColor;
    b.backgroundColor = on ? MVFHex(c.on, 1) : MVFHex(c.on, 0.16);
    [b setTitleColor:on ? UIColor.whiteColor : MVFHex(c.lt, 1) forState:UIControlStateNormal];
    __weak typeof(self) ws = self;
    [b addAction:[UIAction actionWithHandler:^(UIAction *a) {
        [[UISelectionFeedbackGenerator new] selectionChanged];
        tap(); [ws _changed];
    }] forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)_section:(NSString *)title chips:(NSArray<UIButton *> *)chips {
    UILabel *l = [UILabel new];
    l.text = title;
    l.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    l.textColor = [UIColor colorWithWhite:0.65 alpha:1];
    [_stack addArrangedSubview:l];
    [_stack setCustomSpacing:8 afterView:l];
    MVFlow *f = [MVFlow new];
    for (UIButton *b in chips) [f addSubview:b];
    [_stack addArrangedSubview:f];
    [_stack setCustomSpacing:18 afterView:f];
}

- (void)_rebuild {
    for (UIView *v in _stack.arrangedSubviews) { [_stack removeArrangedSubview:v]; [v removeFromSuperview]; }
    MVFilterState *s = self.st;
    __weak typeof(self) ws = self;

    // Loại
    [self _section:@"🏠 LOẠI" chips:@[
        [self _chip:@"🏡 Nguyên căn" color:kCoral on:(s.kind & 1) tap:^{ s.kind ^= 1; }],
        [self _chip:@"🏢 Chung cư" color:kBlue on:(s.kind & 2) tap:^{ s.kind ^= 2; }]]];

    // Giá
    NSMutableArray *pc = [NSMutableArray array];
    double pr[][2] = {{0, 5}, {5, 7}, {7, 10}, {10, 15}, {15, 20}, {20, 1e9}};
    NSArray *pt = @[@"< 5tr", @"5–7tr", @"7–10tr", @"10–15tr", @"15–20tr", @"> 20tr"];
    BOOL preset = NO;
    for (int j = 0; j < 6; j++) {
        double lo = pr[j][0], hi = pr[j][1];
        BOOL on = s.pOn && s.pMin == lo && s.pMax == hi;
        preset |= on;
        [pc addObject:[self _chip:pt[j] color:kGreen on:on tap:^{ if (on) s.pOn = NO; else { s.pOn = YES; s.pMin = lo; s.pMax = hi; } }]];
    }
    BOOL custP = s.pOn && !preset;
    NSString *cp = !custP ? @"✏️ Tự nhập…" : s.pMax >= 1e8 ? [NSString stringWithFormat:@"≥ %@tr", MVFNum(s.pMin)]
                 : s.pMin <= 0 ? [NSString stringWithFormat:@"≤ %@tr", MVFNum(s.pMax)] : [NSString stringWithFormat:@"%@–%@tr", MVFNum(s.pMin), MVFNum(s.pMax)];
    [pc addObject:[self _chip:cp color:kGreen on:custP tap:^{
        if (custP) { s.pOn = NO; return; }
        if (ws.askRange) ws.askRange(@"Giá (triệu)", @"triệu; 1 tỷ = 1000", ^(double lo, double hi) { s.pOn = YES; s.pMin = lo; s.pMax = hi; [ws _changed]; });
    }]];
    [self _section:@"💰 GIÁ" chips:pc];

    // Phòng ngủ
    NSMutableArray *bc = [NSMutableArray array];
    for (int n = 1; n <= 4; n++) {
        NSNumber *k = @(n);
        [bc addObject:[self _chip:(n == 4 ? @"4+ PN" : [NSString stringWithFormat:@"%d PN", n]) color:kTeal on:[s.beds containsObject:k]
                              tap:^{ if ([s.beds containsObject:k]) [s.beds removeObject:k]; else [s.beds addObject:k]; }]];
    }
    [self _section:@"🛏 PHÒNG NGỦ · chọn nhiều" chips:bc];

    // Thư mục
    if (self.folderRows.count) {
        NSMutableArray *fc = [NSMutableArray array];
        MVFRamp cyc[] = { kAmber, kPink, kPurple, kTeal, kCoral, kBlue };
        NSUInteger top = 0;
        for (NSArray *r in self.folderRows) {
            NSString *uid = r[0];
            BOOL child = [r[2] integerValue] > 0;
            if (!child) top++;
            MVFRamp c = cyc[(top + 5) % 6];
            [fc addObject:[self _chip:[(child ? @"↳ " : @"📁 ") stringByAppendingString:r[1]] color:c on:[s.folders containsObject:uid]
                                  tap:^{ if ([s.folders containsObject:uid]) [s.folders removeObject:uid]; else [s.folders addObject:uid]; }]];
        }
        [self _section:@"📂 THƯ MỤC · chọn nhiều" chips:fc];
    }

    // Diện tích
    NSMutableArray *ac = [NSMutableArray array];
    BOOL apre = NO;
    for (NSNumber *n in @[@30, @40, @50, @60, @80, @100]) {
        double v = n.doubleValue;
        BOOL on = s.aOn && s.aMin == v && s.aMax >= 1e8;
        apre |= on;
        [ac addObject:[self _chip:[NSString stringWithFormat:@"≥ %.0fm²", v] color:kPurple on:on tap:^{ if (on) s.aOn = NO; else { s.aOn = YES; s.aMin = v; s.aMax = 1e9; } }]];
    }
    BOOL custA = s.aOn && !apre;
    NSString *ca = !custA ? @"↔ Từ … đến …" : s.aMax >= 1e8 ? [NSString stringWithFormat:@"≥ %@m²", MVFNum(s.aMin)]
                 : [NSString stringWithFormat:@"%@–%@m²", MVFNum(s.aMin), MVFNum(s.aMax)];
    [ac addObject:[self _chip:ca color:kPurple on:custA tap:^{
        if (custA) { s.aOn = NO; return; }
        if (ws.askRange) ws.askRange(@"Diện tích (m²)", @"m²", ^(double lo, double hi) { s.aOn = YES; s.aMin = lo; s.aMax = hi; [ws _changed]; });
    }]];
    [self _section:@"📐 DIỆN TÍCH" chips:ac];

    UILabel *note = [UILabel new];
    note.numberOfLines = 0;
    note.font = [UIFont systemFontOfSize:12];
    note.textColor = [UIColor colorWithWhite:0.5 alpha:1];
    note.text = @"Máy đọc trong chữ của tin: giá (7tr5, 15 triệu), phòng ngủ (2N2WC, 2PN, 2 ngủ), diện tích (75m2, DT 50). Loại theo tên thư mục, không có thì theo chữ (chung cư, toà, tower…). Tin không ghi mục đang lọc sẽ bị ẩn.";
    [_stack addArrangedSubview:note];
}

- (void)_changed {
    _count = self.apply ? self.apply(self.st) : 0;
    [_go setTitle:[NSString stringWithFormat:@"Xem %lu căn", (unsigned long)_count] forState:UIControlStateNormal];
    [self _rebuild];
}

- (void)_clear { self.st = [MVFilterState new]; [self _changed]; }

- (void)_last {
    NSDictionary *d = [NSUserDefaults.standardUserDefaults dictionaryForKey:kMVLastFilter];
    if (!d) return;
    self.st = [MVFilterState fromDict:d];
    [self _changed];
}

- (void)_done {
    if (!self.st.isEmpty) [NSUserDefaults.standardUserDefaults setObject:self.st.dict forKey:kMVLastFilter];
    if (self.presentingViewController) { [self dismissViewControllerAnimated:YES completion:nil]; return; }
    [UIView animateWithDuration:0.18 animations:^{ self.view.alpha = 0; self.view.transform = CGAffineTransformMakeTranslation(0, 40); }
                     completion:^(BOOL f) { [self willMoveToParentViewController:nil]; [self.view removeFromSuperview]; [self removeFromParentViewController]; }];
}
@end
