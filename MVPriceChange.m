// Đổi giá một chạm (nhấn giữ tin → 💰 Đổi giá)
#import "MVPriceChange.h"
#import "MVStore.h"
#import "MVShared.h"
#import "MVToast.h"

NSDictionary *gMVPriceHist = nil;

#pragma mark - Tìm / đổi giá trong chữ

// mỗi chỗ ghi giá: range, value (đồng), kind (trx / unit / full / ty), num (chuỗi số gốc), sep, space, unit
static NSArray<NSDictionary *> *MVPriceMatches(NSString *text) {
    if (!text.length) return @[];
    static NSArray<NSArray *> *rules;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSRegularExpression *(^re)(NSString *) = ^(NSString *p) {
            return [NSRegularExpression regularExpressionWithPattern:p options:NSRegularExpressionCaseInsensitive error:nil];
        };
        rules = @[
            @[ @"trx", re(@"(?<![\\d.,])(\\d{1,4})(\\s?)(tr)\\s?(\\d)(?![\\d.,])") ],                                   // 1tr8 · 9tr5
            @[ @"unit", re(@"(?<![\\d.,])(\\d{1,4}(?:[.,]\\d{1,3})?)(\\s*)(triệu|trieu|tr|củ)(?![a-zà-ỹđ\\d])") ],      // 10tr · 9,5 triệu
            @[ @"ty", re(@"(?<![\\d.,])(\\d{1,3}(?:[.,]\\d{1,3})?)(\\s*)(tỷ|tỉ|ty)(?![a-zà-ỹđ\\d])") ],                // 1,2 tỷ
            @[ @"full", re(@"(?<![\\d.,])(\\d{1,3}(?:[.,]\\d{3}){2,})(\\s*)(vnđ|vnd|đồng|đ)?(?![a-zà-ỹ\\d])") ],      // 10.000.000đ
        ];
    });
    NSMutableArray *out = [NSMutableArray array];
    NSMutableIndexSet *used = [NSMutableIndexSet indexSet];
    for (NSArray *rule in rules) {
        NSString *kind = rule[0];
        NSRegularExpression *r = rule[1];
        if (!r) continue;
        for (NSTextCheckingResult *m in [r matchesInString:text options:0 range:NSMakeRange(0, text.length)]) {
            if ([used intersectsIndexesInRange:m.range]) continue;
            NSString *num = [text substringWithRange:[m rangeAtIndex:1]];
            NSString *space = [m rangeAtIndex:2].location != NSNotFound ? [text substringWithRange:[m rangeAtIndex:2]] : @"";
            NSString *unit = [m rangeAtIndex:3].location != NSNotFound ? [text substringWithRange:[m rangeAtIndex:3]] : @"";
            double v = 0;
            NSString *sep = @"";
            if ([kind isEqualToString:@"trx"]) {
                v = (num.doubleValue + [text substringWithRange:[m rangeAtIndex:4]].doubleValue / 10.0) * 1e6;
            } else if ([kind isEqualToString:@"full"]) {
                sep = [num rangeOfString:@"."].location != NSNotFound ? @"." : @",";
                v = [[num stringByReplacingOccurrencesOfString:sep withString:@""] doubleValue];
                if (v < 300000 || v > 1e11) continue;                       // không phải giá (số nhà, mã…)
            } else {
                if ([num rangeOfString:@","].location != NSNotFound) sep = @",";
                else if ([num rangeOfString:@"."].location != NSNotFound) sep = @".";
                v = [[num stringByReplacingOccurrencesOfString:@"," withString:@"."] doubleValue] * ([kind isEqualToString:@"ty"] ? 1e9 : 1e6);
            }
            if (v <= 0) continue;
            [used addIndexesInRange:m.range];
            [out addObject:@{ @"range": [NSValue valueWithRange:m.range], @"value": @(v), @"kind": kind,
                              @"num": num, @"sep": sep, @"space": space, @"unit": unit }];
        }
    }
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        NSUInteger x = [a[@"range"] rangeValue].location, y = [b[@"range"] rangeValue].location;
        return x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
    }];
    return out;
}

// số thập phân gọn: 9.5 → "9,5" (sep), 10 → "10"
static NSString *MVDec(double x, NSString *sep) {
    NSString *s = [NSString stringWithFormat:@"%.2f", x];
    while ([s hasSuffix:@"0"]) s = [s substringToIndex:s.length - 1];
    if ([s hasSuffix:@"."]) s = [s substringToIndex:s.length - 1];
    return [s stringByReplacingOccurrencesOfString:@"." withString:sep.length ? sep : @","];
}

// giá mới viết theo đúng kiểu của chỗ cũ
static NSString *MVFormatLike(NSDictionary *m, double v) {
    NSString *kind = m[@"kind"];
    if ([kind isEqualToString:@"full"]) {
        NSString *sep = m[@"sep"];
        long long n = llround(v);
        NSMutableString *s = [NSMutableString stringWithFormat:@"%lld", n];
        for (NSInteger i = (NSInteger)s.length - 3; i > 0; i -= 3) [s insertString:sep atIndex:i];
        NSString *unit = m[@"unit"];
        return unit.length ? [NSString stringWithFormat:@"%@%@%@", s, m[@"space"], unit] : s;
    }
    if ([kind isEqualToString:@"ty"]) return [NSString stringWithFormat:@"%@%@%@", MVDec(v / 1e9, m[@"sep"]), m[@"space"], m[@"unit"]];
    double tr = v / 1e6;
    if ([kind isEqualToString:@"trx"]) {
        double i = floor(tr + 1e-9), d = (tr - i) * 10;
        if (fabs(d) < 0.01) return [NSString stringWithFormat:@"%.0f%@", i, m[@"unit"]];
        if (fabs(d - round(d)) < 0.01) return [NSString stringWithFormat:@"%.0f%@%@%.0f", i, m[@"space"], m[@"unit"], round(d)];
        return [NSString stringWithFormat:@"%@%@", MVDec(tr, @","), m[@"unit"]];
    }
    return [NSString stringWithFormat:@"%@%@%@", MVDec(tr, [m[@"sep"] length] ? m[@"sep"] : @","), m[@"space"], m[@"unit"]];
}

@implementation MVPriceChange

+ (double)mainPriceOfText:(NSString *)text {
    for (NSDictionary *m in MVPriceMatches(text)) {
        double v = [m[@"value"] doubleValue];
        if (v >= 500000) return v;                              // bỏ các số lẻ như "điện 4k"
    }
    return 0;
}

+ (NSString *)replacePrice:(double)oldP with:(double)newP inText:(NSString *)text count:(NSUInteger *)n {
    NSMutableString *s = [text mutableCopy] ?: [NSMutableString string];
    NSUInteger c = 0;
    for (NSDictionary *m in [MVPriceMatches(text) reverseObjectEnumerator]) {
        if (fabs([m[@"value"] doubleValue] - oldP) > 1000) continue;   // chỉ đổi chỗ bằng đúng giá cũ
        [s replaceCharactersInRange:[m[@"range"] rangeValue] withString:MVFormatLike(m, newP)];
        c++;
    }
    if (n) *n = c;
    return s;
}

+ (NSString *)shortPrice:(double)p {
    if (p >= 1e9) return [MVDec(p / 1e9, @",") stringByAppendingString:@" tỷ"];
    if (p < 1e6) return [NSString stringWithFormat:@"%.0fk", p / 1000];
    double tr = p / 1e6, i = floor(tr + 1e-9), d = (tr - i) * 10;
    if (fabs(d) < 0.01) return [NSString stringWithFormat:@"%.0ftr", i];
    if (fabs(d - round(d)) < 0.01) return [NSString stringWithFormat:@"%.0ftr%.0f", i, round(d)];
    return [MVDec(tr, @",") stringByAppendingString:@"tr"];
}

+ (NSArray *)historyForUID:(NSString *)uid {
    id h = uid ? gMVPriceHist[uid] : nil;
    return [h isKindOfClass:NSArray.class] ? h : @[];
}

+ (NSString *)recentChangeLabelForUID:(NSString *)uid up:(BOOL *)up {
    NSArray *h = [self historyForUID:uid];
    if (h.count < 2) return nil;
    NSDictionary *a = h[h.count - 2], *b = h.lastObject;
    NSDate *d = [b[@"d"] isKindOfClass:NSDate.class] ? b[@"d"] : nil;
    if (!d || -d.timeIntervalSinceNow > 30 * 86400) return nil;
    double diff = [b[@"p"] doubleValue] - [a[@"p"] doubleValue];
    if (fabs(diff) < 1000) return nil;
    if (up) *up = diff > 0;
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"dd/MM";
    return [NSString stringWithFormat:@"%@ %@ %@ · %@", diff > 0 ? @"🔺" : @"🔻", diff > 0 ? @"tăng" : @"giảm", [self shortPrice:fabs(diff)], [f stringFromDate:d]];
}

+ (void)presentForItem:(MVItem *)item from:(UIViewController *)vc {
    if (!item || !vc) return;
    double cur = [self mainPriceOfText:item.text];
    if (cur <= 0) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Không thấy giá trong tin"
            message:@"Tin cần có giá dạng 10tr, 9tr5, 10 triệu hoặc 10.000.000đ." preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [vc presentViewController:a animated:YES completion:nil];
        return;
    }
    Class cls = NSClassFromString(@"MVPriceChangeVC");
    UIViewController *p = [cls new];
    [p setValue:item forKey:@"item"];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:p];
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    if (@available(iOS 15.0, *)) {
        nav.modalPresentationStyle = UIModalPresentationPageSheet;
        nav.sheetPresentationController.detents = @[ UISheetPresentationControllerDetent.largeDetent ];
    }
    [vc presentViewController:nav animated:YES completion:nil];
}

@end

#pragma mark - Bảng đổi giá

@interface MVPriceChangeVC : UIViewController
@property (nonatomic, strong) MVItem *item;
@end

@implementation MVPriceChangeVC {
    double _old, _new;
    UILabel *_oldL, *_newL, *_countL, *_histL;
    UITextView *_preview;
    UISwitch *_dupSw;
    NSArray<MVItem *> *_dups;
    NSMutableArray<UIButton *> *_quick;
}

- (UIButton *)_chip:(NSString *)t action:(SEL)sel tag:(NSInteger)tag {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:t forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
    [b setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
    b.backgroundColor = UIColor.tertiarySystemFillColor;
    b.layer.cornerRadius = 10;
    b.tag = tag;
    [b.heightAnchor constraintEqualToConstant:40].active = YES;
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (UILabel *)_sec:(NSString *)t {
    UILabel *l = [UILabel new];
    l.text = t;
    l.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    l.textColor = UIColor.secondaryLabelColor;
    return l;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    NSString *name = self.item.title.length ? self.item.title : [[self.item.text componentsSeparatedByString:@"\n"].firstObject ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (name.length > 28) name = [[name substringToIndex:28] stringByAppendingString:@"…"];
    self.title = @"💰 Đổi giá";
    self.navigationItem.prompt = name;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Huỷ" style:UIBarButtonItemStylePlain target:self action:@selector(_cancel)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(_save)];
    _old = _new = [MVPriceChange mainPriceOfText:self.item.text];

    // bản giống hệt trong Lịch sử (cùng chữ) — sửa luôn cho khớp
    NSMutableArray *d = [NSMutableArray array];
    for (MVItem *i in [MVStore shared].items) {
        if (i == self.item || ![i.uid length] || [i.uid isEqualToString:self.item.uid]) continue;
        if (i.folderID || !i.text.length || ![i.text isEqualToString:self.item.text]) continue;
        [d addObject:i];
    }
    _dups = d;

    UIScrollView *sc = [UIScrollView new];
    sc.alwaysBounceVertical = YES;
    UIStackView *st = [UIStackView new];
    st.axis = UILayoutConstraintAxisVertical;
    st.spacing = 10;

    UIStackView *big = [UIStackView new];
    big.alignment = UIStackViewAlignmentLastBaseline;
    big.spacing = 12;
    _oldL = [UILabel new];
    _oldL.font = [UIFont systemFontOfSize:20 weight:UIFontWeightSemibold];
    _oldL.textColor = UIColor.secondaryLabelColor;
    _newL = [UILabel new];
    _newL.font = [UIFont systemFontOfSize:40 weight:UIFontWeightHeavy];
    _newL.textColor = UIColor.systemGreenColor;
    [big addArrangedSubview:_oldL];
    [big addArrangedSubview:_newL];
    [big addArrangedSubview:[UIView new]];
    [st addArrangedSubview:big];

    UIStackView *q = [UIStackView new];
    q.spacing = 8;
    q.distribution = UIStackViewDistributionFillEqually;
    _quick = [NSMutableArray array];
    NSArray *steps = @[ @(-1000000), @(-500000), @(500000), @(1000000) ];
    NSArray *titles = @[ @"−1tr", @"−500k", @"+500k", @"+1tr" ];
    for (NSUInteger k = 0; k < steps.count; k++) {
        UIButton *b = [self _chip:titles[k] action:@selector(_step:) tag:[steps[k] integerValue]];
        [_quick addObject:b];
        [q addArrangedSubview:b];
    }
    [st addArrangedSubview:q];
    UIButton *type = [self _chip:@"✏️ Gõ giá khác (vd 9tr5, 9,5 triệu, 9500000)" action:@selector(_type) tag:0];
    [st addArrangedSubview:type];
    [st setCustomSpacing:18 afterView:type];

    _countL = [self _sec:@"TỰ SỬA TRONG TIN"];
    [st addArrangedSubview:_countL];
    _preview = [UITextView new];
    _preview.editable = NO;
    _preview.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    _preview.layer.cornerRadius = 12;
    _preview.textContainerInset = UIEdgeInsetsMake(10, 8, 10, 8);
    [_preview.heightAnchor constraintEqualToConstant:260].active = YES;
    [st addArrangedSubview:_preview];

    if (_dups.count) {
        UIStackView *row = [UIStackView new];
        row.spacing = 10;
        row.alignment = UIStackViewAlignmentCenter;
        UILabel *l = [UILabel new];
        l.text = [NSString stringWithFormat:@"Sửa cả bản giống trong Lịch sử (%lu tin)", (unsigned long)_dups.count];
        l.font = [UIFont systemFontOfSize:15];
        l.numberOfLines = 0;
        _dupSw = [UISwitch new];
        _dupSw.on = YES;
        [row addArrangedSubview:l];
        [row addArrangedSubview:_dupSw];
        [st addArrangedSubview:row];
    }
    _histL = [UILabel new];
    _histL.numberOfLines = 0;
    _histL.font = [UIFont systemFontOfSize:13];
    _histL.textColor = UIColor.secondaryLabelColor;
    [st addArrangedSubview:_histL];
    UILabel *hint = [UILabel new];
    hint.numberOfLines = 0;
    hint.font = [UIFont systemFontOfSize:12];
    hint.textColor = UIColor.tertiaryLabelColor;
    hint.text = @"Chỉ đổi các chỗ ghi đúng bằng giá cũ (giá thuê, cọc bằng 1 tháng…). Tin đã gửi khách trước đó không bị sửa.";
    [st addArrangedSubview:hint];

    for (UIView *v in @[ sc, st ]) v.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:sc];
    [sc addSubview:st];
    [NSLayoutConstraint activateConstraints:@[
        [sc.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor], [sc.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [sc.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor], [sc.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [st.topAnchor constraintEqualToAnchor:sc.contentLayoutGuide.topAnchor constant:14], [st.bottomAnchor constraintEqualToAnchor:sc.contentLayoutGuide.bottomAnchor constant:-30],
        [st.leadingAnchor constraintEqualToAnchor:sc.frameLayoutGuide.leadingAnchor constant:16], [st.trailingAnchor constraintEqualToAnchor:sc.frameLayoutGuide.trailingAnchor constant:-16] ]];
    [self _refresh];
}

- (void)_refresh {
    NSDictionary *strike = @{ NSStrikethroughStyleAttributeName: @(NSUnderlineStyleSingle) };
    _oldL.attributedText = [[NSAttributedString alloc] initWithString:[MVPriceChange shortPrice:_old] attributes:(_new != _old ? strike : @{})];
    _oldL.hidden = _new == _old;
    _newL.text = [MVPriceChange shortPrice:_new];
    for (UIButton *b in _quick) b.enabled = _new + b.tag > 0;

    // xem trước: giá cũ đỏ gạch, giá mới xanh
    NSString *text = self.item.text ?: @"";
    UIFont *f = [UIFont systemFontOfSize:15];
    NSMutableAttributedString *as = [[NSMutableAttributedString alloc] initWithString:text attributes:@{ NSFontAttributeName: f, NSForegroundColorAttributeName: UIColor.labelColor }];
    NSUInteger n = 0;
    NSRange first = NSMakeRange(NSNotFound, 0);
    for (NSDictionary *m in [MVPriceMatches(text) reverseObjectEnumerator]) {
        if (fabs([m[@"value"] doubleValue] - _old) > 1000) continue;
        n++;
        NSRange r = [m[@"range"] rangeValue];
        first = r;
        [as addAttributes:@{ NSForegroundColorAttributeName: UIColor.systemRedColor, NSStrikethroughStyleAttributeName: @(NSUnderlineStyleSingle) } range:r];
        if (_new != _old) {
            NSAttributedString *ins = [[NSAttributedString alloc] initWithString:[@" " stringByAppendingString:MVFormatLike(m, _new)] attributes:@{
                NSFontAttributeName: [UIFont systemFontOfSize:15 weight:UIFontWeightBold], NSForegroundColorAttributeName: UIColor.systemGreenColor,
                NSBackgroundColorAttributeName: [UIColor.systemGreenColor colorWithAlphaComponent:0.15] }];
            [as insertAttributedString:ins atIndex:NSMaxRange(r)];
        }
    }
    _preview.attributedText = as;
    if (first.location != NSNotFound) [_preview scrollRangeToVisible:first];
    _countL.text = [NSString stringWithFormat:@"TỰ SỬA TRONG TIN (%lu CHỖ)", (unsigned long)n];

    NSArray *h = [MVPriceChange historyForUID:self.item.uid];
    if (h.count) {
        NSDateFormatter *df = [NSDateFormatter new];
        df.dateFormat = @"dd/MM";
        NSMutableArray *parts = [NSMutableArray array];
        for (NSDictionary *e in h) {
            NSDate *d = [e[@"d"] isKindOfClass:NSDate.class] ? e[@"d"] : nil;
            [parts addObject:[NSString stringWithFormat:@"%@%@", [MVPriceChange shortPrice:[e[@"p"] doubleValue]], d ? [NSString stringWithFormat:@" (%@)", [df stringFromDate:d]] : @""]];
        }
        _histL.text = [@"Lịch sử giá: " stringByAppendingString:[parts componentsJoinedByString:@" → "]];
    } else _histL.text = nil;
    _histL.hidden = !h.count;
    self.navigationItem.rightBarButtonItem.enabled = _new != _old && n > 0;
}

- (void)_step:(UIButton *)b {
    if (_new + b.tag <= 0) return;
    _new += b.tag;
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [self _refresh];
}

// "9tr5" · "9,5" · "9.5 triệu" · "9500000" · "9.500.000" · "1,2 tỷ"
static double MVParseTyped(NSString *s) {
    s = [[s lowercaseString] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (!s.length) return 0;
    NSArray *m = MVPriceMatches(s);
    if (m.count) return [m.firstObject[@"value"] doubleValue];
    NSString *digits = [[s componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789,."].invertedSet] componentsJoinedByString:@""];
    if (!digits.length) return 0;
    NSArray *groups = [digits componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@",."]];
    if (groups.count >= 3 || (groups.count == 2 && [groups.lastObject length] == 3 && [groups.firstObject length] <= 3 && [[digits stringByReplacingOccurrencesOfString:@"," withString:@""] stringByReplacingOccurrencesOfString:@"." withString:@""].doubleValue >= 100000))
        return [[[digits stringByReplacingOccurrencesOfString:@"," withString:@""] stringByReplacingOccurrencesOfString:@"." withString:@""] doubleValue];
    double v = [[digits stringByReplacingOccurrencesOfString:@"," withString:@"."] doubleValue];
    return v < 1000 ? v * 1e6 : v;                       // "9,5" = 9,5 triệu · "9500000" = đồng
}

- (void)_type {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Giá mới" message:@"Vd: 9tr5 · 9,5 · 9,5 triệu · 9500000"
                                                      preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *t) {
        t.placeholder = [MVPriceChange shortPrice:self->_new];
        t.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *wa = a;
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(id _) {
        double v = MVParseTyped(wa.textFields.firstObject.text);
        if (v > 0) { self->_new = round(v / 1000) * 1000; [self _refresh]; }
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_cancel { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)_save {
    MVStore *st = [MVStore shared];
    NSUInteger n = 0;
    NSString *t = [MVPriceChange replacePrice:_old with:_new inText:self.item.text count:&n];
    if (!n) { [self _cancel]; return; }
    [st updateItem:self.item text:t];
    if (_dupSw.on) for (MVItem *i in _dups) [st updateItem:i text:t];

    // lịch sử giá (giữ 10 lần gần nhất)
    NSMutableDictionary *all = [gMVPriceHist mutableCopy] ?: [NSMutableDictionary dictionary];
    NSMutableArray *h = [[MVPriceChange historyForUID:self.item.uid] mutableCopy];
    if (!h.count) [h addObject:@{ @"d": self.item.date ?: [NSDate date], @"p": @(_old) }];
    [h addObject:@{ @"d": [NSDate date], @"p": @(_new) }];
    while (h.count > 10) [h removeObjectAtIndex:0];
    all[self.item.uid] = h;
    if (all.count > 500) {                                 // dọn bớt: bỏ tin đã xoá
        NSMutableSet *live = [NSMutableSet set];
        for (MVItem *i in st.items) if (i.uid) [live addObject:i.uid];
        for (NSString *k in all.allKeys) if (![live containsObject:k]) [all removeObjectForKey:k];
    }
    gMVPriceHist = all;
    [st setSharedPref:@"priceHist" value:all];
    double diff = _new - _old;
    [MVToast showMessage:[NSString stringWithFormat:@"💰 %@ → %@ (%@%@ · %lu chỗ)", [MVPriceChange shortPrice:_old], [MVPriceChange shortPrice:_new],
                       diff > 0 ? @"+" : @"−", [MVPriceChange shortPrice:fabs(diff)], (unsigned long)n]];
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end
