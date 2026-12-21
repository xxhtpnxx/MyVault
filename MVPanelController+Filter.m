// Bộ lọc tìm kiếm (2 hàng) + tìm kiếm, bàn phím tìm
#import "MVPanelController+Private.h"
#import "MVKeyBar.h"
#import "MVFilterSheet.h"

@implementation MVPanelController (Filter)

#pragma mark - Bộ lọc tìm kiếm (2 hàng, hiện khi bấm ô tìm kiếm)

static NSArray<NSString *> *MVFilterKeys(void) { return @[@"time", @"scope", @"place", @"price", @"area", @"floor"]; }
static NSMutableArray<NSString *> *gCustomPlaces;   // khu vực tự nhập (giữ đến khi SpringBoard khởi động lại)

NSString *MVFold(NSString *s) {
    if (!s.length) return @"";
    s = [s stringByReplacingOccurrencesOfString:@"đ" withString:@"d"];
    s = [s stringByReplacingOccurrencesOfString:@"Đ" withString:@"d"];
    return [s stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch locale:nil];
}

NSString *MVStripFolderPrefix(NSString *name) {
    static NSRegularExpression *pre;
    if (!pre) pre = [NSRegularExpression regularExpressionWithPattern:@"^\\s*[A-ZĐ]{1,4}\\s*-\\s+(?=\\S)" options:0 error:nil];
    NSString *cut = [pre stringByReplacingMatchesInString:name ?: @"" options:0 range:NSMakeRange(0, name.length) withTemplate:@""];
    return cut.length >= 2 ? cut : (name ?: @"");
}

static double MVNum(NSString *s) { return [[s stringByReplacingOccurrencesOfString:@"," withString:@"."] doubleValue]; }

// Đọc giá (triệu), diện tích (m²), số tầng trong chữ của tin; NAN / 0 = không thấy
static void MVParseListing(MVItem *i, double *price, double *area, NSInteger *floors) {
    static NSCache *cache;
    static NSRegularExpression *rePrice, *reArea, *reArea2, *reFloor;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
        rePrice = [NSRegularExpression regularExpressionWithPattern:@"(\\d+(?:[.,]\\d+)?)\\s*(trieu|tr|ty|ti)(\\d)?(?![a-z0-9])" options:0 error:nil];
        reArea  = [NSRegularExpression regularExpressionWithPattern:@"(\\d+(?:[.,]\\d+)?)\\s*(?:m2|m²|m\\^2|met vuong)(?![a-z0-9])" options:0 error:nil];
        reArea2 = [NSRegularExpression regularExpressionWithPattern:@"(?:^|[^a-z])(?:dt|dien tich)\\s*[:=]?\\s*(\\d+(?:[.,]\\d+)?)" options:0 error:nil];
        reFloor = [NSRegularExpression regularExpressionWithPattern:@"(?:^|[^0-9.,])(\\d{1,2})\\s*(?:tang|t)(?![a-z0-9])" options:0 error:nil];
    });
    *price = NAN; *area = NAN; *floors = 0;
    if (i.type == MVItemTypeImage || !i.text.length) return;
    NSString *key = [NSString stringWithFormat:@"%@|%lu", i.uid, (unsigned long)i.text.hash];
    NSArray *hit = [cache objectForKey:key];
    if (!hit) {
        NSString *t = MVFold(i.text);
        NSRange all = NSMakeRange(0, t.length);
        double p = NAN, a = NAN; NSInteger f = 0;
        NSTextCheckingResult *m = [rePrice firstMatchInString:t options:0 range:all];
        if (m) {
            p = MVNum([t substringWithRange:[m rangeAtIndex:1]]);
            NSString *u = [t substringWithRange:[m rangeAtIndex:2]];
            if ([m rangeAtIndex:3].location != NSNotFound) p += [[t substringWithRange:[m rangeAtIndex:3]] doubleValue] / 10;   // "1tr5" = 1,5 triệu
            if ([u isEqualToString:@"ty"] || [u isEqualToString:@"ti"]) p *= 1000;
        }
        m = [reArea firstMatchInString:t options:0 range:all] ?: [reArea2 firstMatchInString:t options:0 range:all];
        if (m) a = MVNum([t substringWithRange:[m rangeAtIndex:1]]);
        m = [reFloor firstMatchInString:t options:0 range:all];
        if (m) f = [[t substringWithRange:[m rangeAtIndex:1]] integerValue];
        hit = @[@(p), @(a), @(f)];
        [cache setObject:hit forKey:key];
    }
    *price = [hit[0] doubleValue]; *area = [hit[1] doubleValue]; *floors = [hit[2] integerValue];
}

// Số phòng ngủ: "2N2WC", "2PN", "2 ngủ", "3 phòng ngủ", "2n1k"; 0 = không thấy
static NSInteger MVBeds(MVItem *i) {
    static NSCache *cache;
    static NSRegularExpression *re;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
        re = [NSRegularExpression regularExpressionWithPattern:@"(?:^|[^0-9a-z.,])([1-9])\\s*(?:phong\\s*ngu|pn|ngu|n)(?=[0-9]|wc|vs|k(?![a-z])|[^a-z]|$)" options:0 error:nil];
    });
    if (i.type == MVItemTypeImage || !i.text.length) return 0;
    NSString *key = [NSString stringWithFormat:@"%@|%lu", i.uid, (unsigned long)i.text.hash];
    NSNumber *hit = [cache objectForKey:key];
    if (!hit) {
        NSString *t = [MVFold(i.text) lowercaseString];
        NSTextCheckingResult *m = [re firstMatchInString:t options:0 range:NSMakeRange(0, t.length)];
        hit = @(m ? [[t substringWithRange:[m rangeAtIndex:1]] integerValue] : 0);
        [cache setObject:hit forKey:key];
    }
    return hit.integerValue;
}

static NSString *MVFmt(double v) {
    return fabs(v - round(v)) < 0.01 ? [NSString stringWithFormat:@"%.0f", v] : [[NSString stringWithFormat:@"%.1f", v] stringByReplacingOccurrencesOfString:@"." withString:@","];
}

- (void)_pushPlaceNames {
    NSMutableOrderedSet<NSString *> *names = [NSMutableOrderedSet orderedSet];
    for (NSString *p in gCustomPlaces) [names addObject:p];
    for (MVFolder *f in [MVStore shared].folders) {
        NSString *n = MVStripFolderPrefix(f.name);
        if (n.length >= 3) [names addObject:n];
    }
    [MVItemCell setPlaceNames:names.array];
}

- (BOOL)_filterOn:(NSString *)k {
    if ([k isEqualToString:@"time"])  return _fDays >= 0;
    if ([k isEqualToString:@"scope"]) return _fAllFolders || _fFolderIDs.count > 0;
    if ([k isEqualToString:@"place"]) return _fPlaces.count > 0;
    if ([k isEqualToString:@"price"]) return _fPOn;
    if ([k isEqualToString:@"area"])  return _fAOn;
    return _fFloors > 0;
}

- (NSUInteger)_activeFilterCount {
    NSUInteger n = 0;
    for (NSString *k in MVFilterKeys()) if ([self _filterOn:k]) n++;
    if (_fKind == 1 || _fKind == 2) n++;
    if (_fBeds.count) n++;
    return n;
}

- (BOOL)_filtersActive { return [self _activeFilterCount] > 0; }

- (void)_clearFilter:(NSString *)k {
    if ([k isEqualToString:@"time"])  _fDays = -1;
    if ([k isEqualToString:@"scope"]) { _fAllFolders = NO; [_fFolderIDs removeAllObjects]; }
    if ([k isEqualToString:@"place"]) [_fPlaces removeAllObjects];
    if ([k isEqualToString:@"price"]) _fPOn = NO;
    if ([k isEqualToString:@"area"])  _fAOn = NO;
    if ([k isEqualToString:@"floor"]) _fFloors = 0;
}

- (void)_resetFilters { for (NSString *k in MVFilterKeys()) [self _clearFilter:k]; _fKind = 0; [_fBeds removeAllObjects]; }

- (NSString *)_filterLabel:(NSString *)k {
    BOOL on = [self _filterOn:k];
    if ([k isEqualToString:@"time"])
        return !on ? @"⏱ Thời gian" : (_fDays == 0 ? @"⏱ Hôm nay" : [NSString stringWithFormat:@"⏱ %ld ngày", (long)_fDays]);
    if ([k isEqualToString:@"scope"]) {
        if (_fFolderIDs.count) {
            NSString *n = MVStripFolderPrefix([[MVStore shared] folderWithID:_fFolderIDs[0]].name) ?: @"?";
            return _fFolderIDs.count == 1 ? [@"📁 " stringByAppendingString:n] : [NSString stringWithFormat:@"📁 %@ +%lu", n, (unsigned long)_fFolderIDs.count - 1];
        }
        return on ? @"📁 Tất cả" : @"📁 Thư mục này";
    }
    if ([k isEqualToString:@"place"]) {
        if (!on) return @"📍 Khu vực";
        return _fPlaces.count == 1 ? [@"📍 " stringByAppendingString:_fPlaces[0]]
                                   : [NSString stringWithFormat:@"📍 %@ +%lu", _fPlaces[0], (unsigned long)_fPlaces.count - 1];
    }
    if ([k isEqualToString:@"price"]) {
        if (!on) return @"💰 Giá";
        if (_fPMax >= 1e8) return [NSString stringWithFormat:@"💰 > %@tr", MVFmt(_fPMin)];
        if (_fPMin <= 0) return [NSString stringWithFormat:@"💰 < %@tr", MVFmt(_fPMax)];
        return [NSString stringWithFormat:@"💰 %@–%@tr", MVFmt(_fPMin), MVFmt(_fPMax)];
    }
    if ([k isEqualToString:@"area"]) {
        if (!on) return @"📐 Diện tích";
        if (_fAMax >= 1e8) return [NSString stringWithFormat:@"📐 ≥ %@m²", MVFmt(_fAMin)];
        return [NSString stringWithFormat:@"📐 %@–%@m²", MVFmt(_fAMin), MVFmt(_fAMax)];
    }
    return on ? [NSString stringWithFormat:@"🏢 ≥ %ld tầng", (long)_fFloors] : @"🏢 Số tầng";
}

- (void)_filterChanged {
    [self _updateFilterChips];
    [self _reloadListOnly];
}

- (UIAction *)_opt:(NSString *)title on:(BOOL)on handler:(void (^)(void))h {
    __weak typeof(self) ws = self;
    UIAction *a = [UIAction actionWithTitle:title image:nil identifier:nil handler:^(UIAction *x) { h(); [ws _filterChanged]; }];
    a.state = on ? UIMenuElementStateOn : UIMenuElementStateOff;
    return a;
}

- (void)_askRange:(NSString *)title unit:(NSString *)unit done:(void (^)(double lo, double hi))done {
    [MVTextPrompt showWithTitle:title message:[NSString stringWithFormat:@"Để trống một ô = không giới hạn (%@)", unit]
                         fields:@[@"Từ", @"Đến"] values:@[@"", @""] secure:NO okButton:@"Lọc"
                     hideWindow:self.view.window completion:^(NSInteger button, NSArray<NSString *> *texts) {
        if (button != 0 || texts.count < 2) return;
        NSString *a = [texts[0] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        NSString *b = [texts[1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (!a.length && !b.length) return;
        double lo = a.length ? MVNum(a) : 0, hi = b.length ? MVNum(b) : 1e9;
        if (hi < lo) { double t = lo; lo = hi; hi = t; }
        dispatch_async(dispatch_get_main_queue(), ^{ done(lo, hi); });
    }];
}

- (UIMenu *)_filterMenu:(NSString *)k {
    __weak typeof(self) ws = self;
    NSMutableArray *els = [NSMutableArray array];
    if ([k isEqualToString:@"time"]) {
        NSArray *d = @[@0, @3, @7, @30];
        for (NSNumber *n in d) {
            NSInteger v = n.integerValue;
            [els addObject:[self _opt:(v == 0 ? @"Hôm nay" : [NSString stringWithFormat:@"%ld ngày gần đây", (long)v]) on:_fDays == v handler:^{
                __strong typeof(ws) s = ws; if (s) s->_fDays = s->_fDays == v ? -1 : v; }]];
        }
        return [UIMenu menuWithTitle:@"Thời gian lưu tin" children:els];
    }
    if ([k isEqualToString:@"scope"]) {
        BOOL picked = _fFolderIDs.count > 0;
        [els addObject:[self _opt:@"Thư mục đang mở" on:!_fAllFolders && !picked handler:^{ __strong typeof(ws) s = ws; if (s) { s->_fAllFolders = NO; [s->_fFolderIDs removeAllObjects]; } }]];
        [els addObject:[self _opt:@"Tất cả thư mục" on:_fAllFolders && !picked handler:^{ __strong typeof(ws) s = ws; if (s) { s->_fAllFolders = YES; [s->_fFolderIDs removeAllObjects]; } }]];
        // chọn 1 hay nhiều thư mục riêng (thư mục cha = cả thư mục con)
        MVStore *store = [MVStore shared];
        NSMutableArray *pick = [NSMutableArray array];
        void (^add)(MVFolder *, NSString *) = ^(MVFolder *f, NSString *title) {
            NSUInteger cnt = [store itemsWithFilter:MVFilterFolder folder:f favoritesOnly:YES query:nil].count;
            UIAction *a = [self _opt:[NSString stringWithFormat:@"%@  (%lu)", title, (unsigned long)cnt] on:[self->_fFolderIDs containsObject:f.uid] handler:^{
                __strong typeof(ws) s = ws; if (!s) return;
                if ([s->_fFolderIDs containsObject:f.uid]) [s->_fFolderIDs removeObject:f.uid]; else [s->_fFolderIDs addObject:f.uid];
                s->_fAllFolders = s->_fFolderIDs.count > 0;
            }];
            if (@available(iOS 16.0, *)) a.attributes |= UIMenuElementAttributesKeepsMenuPresented;   // chọn nhiều liền tay
            [pick addObject:a];
        };
        for (MVFolder *top in [store childrenOfFolder:nil]) {
            add(top, MVStripFolderPrefix(top.name) ?: top.name);
            for (MVFolder *c in [store childrenOfFolder:top]) add(c, [@"    ↳ " stringByAppendingString:(MVStripFolderPrefix(c.name) ?: c.name)]);
        }
        if (pick.count) [els addObject:[UIMenu menuWithTitle:@"Chọn thư mục (chọn được nhiều)" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:pick]];
        return [UIMenu menuWithTitle:@"Tìm trong" children:els];
    }
    if ([k isEqualToString:@"place"]) {
        NSMutableOrderedSet<NSString *> *names = [NSMutableOrderedSet orderedSet];
        for (NSString *p in gCustomPlaces) [names addObject:p];
        for (MVFolder *f in [MVStore shared].folders) {
            if ([[MVStore shared] childrenOfFolder:f].count) continue;   // nhóm: chỉ lấy thư mục con
            NSString *n = MVStripFolderPrefix(f.name);
            if (n.length) [names addObject:n];
        }
        for (NSString *p in _fPlaces) [names addObject:p];
        NSMutableArray *places = [NSMutableArray array];
        for (NSString *n in names) {
            [places addObject:[self _opt:n on:[_fPlaces containsObject:n] handler:^{
                __strong typeof(ws) s = ws; if (!s) return;
                if ([s->_fPlaces containsObject:n]) [s->_fPlaces removeObject:n]; else [s->_fPlaces addObject:n];
            }]];
        }
        UIAction *type = [UIAction actionWithTitle:@"Nhập tên phố / khu vực…" image:[UIImage systemImageNamed:@"keyboard"] identifier:nil handler:^(UIAction *x) {
            [MVTextPrompt showWithTitle:@"Lọc theo khu vực" message:@"VD: Chiến Thắng, Văn Quán (không cần dấu)" placeholder:@"Tên phố / khu vực"
                                   text:nil okButton:@"Lọc" otherButton:nil hideWindow:ws.view.window completion:^(NSInteger button, NSString *text) {
                NSString *t = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                if (button != 0 || !t.length) return;
                dispatch_async(dispatch_get_main_queue(), ^{
                    __strong typeof(ws) s = ws; if (!s) return;
                    if (!gCustomPlaces) gCustomPlaces = [NSMutableArray array];
                    if (![gCustomPlaces containsObject:t]) [gCustomPlaces insertObject:t atIndex:0];
                    if (![s->_fPlaces containsObject:t]) [s->_fPlaces addObject:t];
                    [s _filterChanged];
                });
            }];
        }];
        UIMenu *list = [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:places];
        return [UIMenu menuWithTitle:@"Khu vực (chọn nhiều — tìm trong nội dung và tên thư mục)" children:@[[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[type]], list]];
    }
    if ([k isEqualToString:@"price"]) {
        double r[][2] = {{0, 10}, {10, 20}, {20, 30}, {30, 50}, {50, 1e9}};
        NSArray *t = @[@"Dưới 10 triệu", @"10 – 20 triệu", @"20 – 30 triệu", @"30 – 50 triệu", @"Trên 50 triệu"];
        for (int j = 0; j < 5; j++) {
            double lo = r[j][0], hi = r[j][1];
            BOOL on = _fPOn && _fPMin == lo && _fPMax == hi;
            [els addObject:[self _opt:t[j] on:on handler:^{
                __strong typeof(ws) s = ws; if (!s) return;
                if (on) s->_fPOn = NO; else { s->_fPOn = YES; s->_fPMin = lo; s->_fPMax = hi; }
            }]];
        }
        [els addObject:[UIAction actionWithTitle:@"Tự nhập khoảng giá…" image:[UIImage systemImageNamed:@"keyboard"] identifier:nil handler:^(UIAction *x) {
            [ws _askRange:@"Giá (triệu)" unit:@"triệu; 1 tỷ = 1000" done:^(double lo, double hi) {
                __strong typeof(ws) s = ws; if (!s) return;
                s->_fPOn = YES; s->_fPMin = lo; s->_fPMax = hi; [s _filterChanged];
            }];
        }]];
        return [UIMenu menuWithTitle:@"Giá — đọc \"15tr\", \"15 triệu\", \"3,5 tỷ\"" children:els];
    }
    if ([k isEqualToString:@"area"]) {
        for (NSNumber *n in @[@30, @40, @50, @80, @100]) {
            double v = n.doubleValue;
            BOOL on = _fAOn && _fAMin == v && _fAMax >= 1e8;
            [els addObject:[self _opt:[NSString stringWithFormat:@"Từ %.0f m²", v] on:on handler:^{
                __strong typeof(ws) s = ws; if (!s) return;
                if (on) s->_fAOn = NO; else { s->_fAOn = YES; s->_fAMin = v; s->_fAMax = 1e9; }
            }]];
        }
        [els addObject:[UIAction actionWithTitle:@"Tự nhập khoảng m²…" image:[UIImage systemImageNamed:@"keyboard"] identifier:nil handler:^(UIAction *x) {
            [ws _askRange:@"Diện tích (m²)" unit:@"m²" done:^(double lo, double hi) {
                __strong typeof(ws) s = ws; if (!s) return;
                s->_fAOn = YES; s->_fAMin = lo; s->_fAMax = hi; [s _filterChanged];
            }];
        }]];
        return [UIMenu menuWithTitle:@"Diện tích — đọc \"45m2\", \"65m²\", \"DT 50\"" children:els];
    }
    for (NSInteger v = 2; v <= 7; v++) {
        [els addObject:[self _opt:[NSString stringWithFormat:@"Từ %ld tầng", (long)v] on:_fFloors == v handler:^{
            __strong typeof(ws) s = ws; if (s) s->_fFloors = s->_fFloors == v ? 0 : v;
        }]];
    }
    return [UIMenu menuWithTitle:@"Số tầng — đọc \"5 tầng\", \"4T\"" children:els];
}

- (UIStackView *)_buildFilterGrid {
    _fLabelBtns = [NSMutableDictionary dictionary];
    _fXBtns = [NSMutableDictionary dictionary];
    _fChipViews = [NSMutableDictionary dictionary];
    NSMutableArray *rows = [NSMutableArray array];
    NSArray *keys = MVFilterKeys();
    for (int r = 0; r < 2; r++) {
        NSMutableArray *chips = [NSMutableArray array];
        for (int c = 0; c < 3; c++) {
            NSString *k = keys[r * 3 + c];
            UIView *box = [UIView new];
            box.layer.cornerRadius = 3;
            box.layer.borderWidth = 1.2;
            box.clipsToBounds = YES;
            UIButton *lb = [UIButton buttonWithType:UIButtonTypeSystem];
            lb.titleLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
            lb.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
            lb.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
            lb.contentEdgeInsets = UIEdgeInsetsMake(0, 6, 0, 2);
            lb.showsMenuAsPrimaryAction = YES;
            UIButton *x = [UIButton buttonWithType:UIButtonTypeSystem];
            [x setTitle:@"✕" forState:UIControlStateNormal];
            x.titleLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightBold];
            __weak typeof(self) ws = self;
            [x addAction:[UIAction actionWithHandler:^(UIAction *a) { [ws _clearFilter:k]; [ws _filterChanged]; }] forControlEvents:UIControlEventTouchUpInside];
            UIView *sep = [UIView new];
            sep.backgroundColor = [MVHex(kTintTeal.border) colorWithAlphaComponent:0.6];
            UIStackView *h = [[UIStackView alloc] initWithArrangedSubviews:@[lb, sep, x]];
            h.translatesAutoresizingMaskIntoConstraints = NO;
            [box addSubview:h];
            [NSLayoutConstraint activateConstraints:@[
                [h.leadingAnchor constraintEqualToAnchor:box.leadingAnchor], [h.trailingAnchor constraintEqualToAnchor:box.trailingAnchor],
                [h.topAnchor constraintEqualToAnchor:box.topAnchor], [h.bottomAnchor constraintEqualToAnchor:box.bottomAnchor],
                [box.heightAnchor constraintEqualToConstant:26],
                [sep.widthAnchor constraintEqualToConstant:1],
                [x.widthAnchor constraintEqualToConstant:24],
            ]];
            [lb setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
            _fLabelBtns[k] = lb; _fXBtns[k] = x; _fChipViews[k] = box;
            [chips addObject:box];
        }
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:chips];
        row.distribution = UIStackViewDistributionFillEqually;
        row.spacing = 4;
        [rows addObject:row];
    }
    UIStackView *grid = [[UIStackView alloc] initWithArrangedSubviews:rows];
    grid.axis = UILayoutConstraintAxisVertical;
    grid.spacing = 4;
    grid.layoutMarginsRelativeArrangement = YES;
    grid.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(2, 8, 4, 8);
    return grid;
}

- (void)_updateFilterChips {
    if (!_fChipViews) return;
    BOOL fav = [self _isFavorites];
    for (NSString *k in MVFilterKeys()) {
        BOOL on = [self _filterOn:k];
        MVTint t = on ? kTintTeal : kTintChipOff;
        UIView *box = _fChipViews[k];
        box.backgroundColor = on ? [MVHex(kTintTeal.fg) colorWithAlphaComponent:0.13] : MVHex(t.bg);
        box.layer.borderColor = (on ? MVHex(kTintTeal.fg) : MVHex(t.border)).CGColor;
        UIButton *lb = _fLabelBtns[k];
        [lb setTitle:[self _filterLabel:k] forState:UIControlStateNormal];
        [lb setTitleColor:(on ? MVHex(kTintTeal.fg) : MVHex(t.fg)) forState:UIControlStateNormal];
        lb.menu = [self _filterMenu:k];
        _fXBtns[k].hidden = !on;
        [_fXBtns[k] setTitleColor:MVHex(kTintTeal.fg) forState:UIControlStateNormal];
        UIView *sep = lb.superview.subviews.count > 1 ? ((UIStackView *)lb.superview).arrangedSubviews[1] : nil;
        sep.hidden = !on;
        BOOL usable = ![k isEqualToString:@"scope"] || fav;      // Lịch sử không có thư mục
        box.alpha = usable ? 1 : 0.35;
        box.userInteractionEnabled = usable;
    }
    NSUInteger n = [self _activeFilterCount];
    if (_fSheetBtn) {
        NSUInteger extra = (_fKind == 1 || _fKind == 2) + (_fBeds.count > 0) + (_fPOn ? 1 : 0) + (_fAOn ? 1 : 0) + (_fFolderIDs.count ? 1 : 0);
        [_fSheetBtn setTitle:(extra ? [NSString stringWithFormat:@"🎨 Lọc căn (%lu)", (unsigned long)extra] : @"🎨 Lọc căn") forState:UIControlStateNormal];
    }
    _clearAllBtn.hidden = !(_searchMode && n);
    [_clearAllBtn setTitle:[NSString stringWithFormat:@"✕ Xoá hết (%lu)", (unsigned long)n] forState:UIControlStateNormal];
}

- (BOOL)_passesFilters:(MVItem *)i favorites:(BOOL)fav {
    if (fav && _fFolderIDs.count) {                     // thư mục đã chọn (thư mục cha gồm cả thư mục con)
        MVFolder *f = [[MVStore shared] folderWithID:i.folderID];
        BOOL in = NO;
        for (MVFolder *x = f; x && !in; x = x.parentID ? [[MVStore shared] folderWithID:x.parentID] : nil)
            if ([_fFolderIDs containsObject:x.uid]) in = YES;
        if (!in) return NO;
    }
    if (_fDays >= 0) {
        NSDate *d = fav ? (i.favoritedAt ?: i.date) : i.date;
        NSDate *from = _fDays == 0 ? [NSCalendar.currentCalendar startOfDayForDate:NSDate.date]
                                   : [NSDate dateWithTimeIntervalSinceNow:-(double)_fDays * 86400];
        if ([d compare:from] == NSOrderedAscending) return NO;
    }
    if (_fPOn || _fAOn || _fFloors) {
        double p, a; NSInteger f;
        MVParseListing(i, &p, &a, &f);
        if (_fPOn && (isnan(p) || p < _fPMin || p > _fPMax)) return NO;
        if (_fAOn && (isnan(a) || a < _fAMin || a > _fAMax)) return NO;
        if (_fFloors && (f == 0 || f < _fFloors)) return NO;
    }
    if (_fKind == 1 || _fKind == 2) {                  // Nguyên căn / Chung cư (theo thư mục, rồi theo chữ)
        if (i.type == MVItemTypeImage || !i.text.length) return NO;
        BOOL cc = [MVKeyBar textLooksCC:i.text folder:[[MVStore shared] folderWithID:i.folderID]];
        if (cc != (_fKind == 2)) return NO;
    }
    if (_fBeds.count) {
        NSInteger b = MVBeds(i);
        if (!b || ![_fBeds containsObject:@(MIN(b, 4))]) return NO;
    }
    if (_fPlaces.count) {
        NSString *hay = [NSString stringWithFormat:@"%@ %@", i.searchKey, MVFold([[MVStore shared] folderWithID:i.folderID].name)];
        BOOL any = NO;
        for (NSString *p in _fPlaces) if ([hay containsString:MVFold(p)]) { any = YES; break; }
        if (!any) return NO;
    }
    return YES;
}

- (void)_setSearchMode:(BOOL)on {
    if (_searchMode == on) return;
    _searchMode = on;
    if (!on) {
        [self _resetFilters];
        _searchBar.text = @"";
        [self _hideSearchKeyboard];
        [_searchBar resignFirstResponder];
    }
    [UIView performWithoutAnimation:^{
        self->_cancelSearch.hidden = !on;
        self->_filterGrid.hidden = !on;
        self->_titleRow.hidden = !([self _isFavorites] || on);
        if (gMVCompactUI) [self _compactSearchMode:on];
    }];
    [self _updateFilterChips];
    [self _layoutSidebarAnimated:YES];
    [self _reloadListOnly];
}

#pragma mark - 🎨 Lọc căn (bảng nút màu)

- (void)_showFilterSheet {
    if (!_fBeds) _fBeds = [NSMutableSet set];
    if (!_searchMode) [self _setSearchMode:YES];
    MVStore *store = [MVStore shared];
    MVFilterState *st = [MVFilterState new];
    st.kind = _fKind; [st.beds unionSet:_fBeds];
    st.pOn = _fPOn; st.pMin = _fPMin; st.pMax = _fPMax;
    st.aOn = _fAOn; st.aMin = _fAMin; st.aMax = _fAMax;
    [st.folders addObjectsFromArray:_fFolderIDs];
    MVFilterSheet *vc = [MVFilterSheet new];
    vc.st = st;
    if ([self _isFavorites]) {
        NSMutableArray *rows = [NSMutableArray array];
        for (MVFolder *top in [store childrenOfFolder:nil]) {
            if (top.locked) continue;
            [rows addObject:@[ top.uid, MVStripFolderPrefix(top.name) ?: @"?", @0 ]];
            for (MVFolder *c in [store childrenOfFolder:top]) if (!c.locked) [rows addObject:@[ c.uid, MVStripFolderPrefix(c.name) ?: @"?", @1 ]];
        }
        vc.folderRows = rows;
    }
    __weak typeof(self) ws = self;
    vc.apply = ^NSUInteger(MVFilterState *x) {
        __strong typeof(ws) s = ws; if (!s) return 0;
        s->_fKind = x.kind;
        [s->_fBeds removeAllObjects]; [s->_fBeds unionSet:x.beds];
        s->_fPOn = x.pOn; s->_fPMin = x.pMin; s->_fPMax = x.pMax;
        s->_fAOn = x.aOn; s->_fAMin = x.aMin; s->_fAMax = x.aMax;
        if ([s _isFavorites]) {
            [s->_fFolderIDs removeAllObjects]; [s->_fFolderIDs addObjectsFromArray:x.folders];
            s->_fAllFolders = YES;                       // lọc căn: tìm trong mọi thư mục (hoặc các thư mục đã chọn)
        }
        [s _filterChanged];
        for (UIViewController *c in s.childViewControllers) if ([c isKindOfClass:MVFilterSheet.class]) [s.view bringSubviewToFront:c.view];
        NSUInteger n = 0;
        for (MVItem *i in s->_data) if (i.type != MVItemTypeImage) n++;
        return n;
    };
    vc.inApp = store.isClient;
    vc.askRange = ^(NSString *title, NSString *unit, void (^done)(double, double)) {
        __strong typeof(ws) s = ws; if (!s) return;
        [s _askRange:title unit:unit done:done];
    };
    // nằm ngay trong bảng (không bật lên như trang riêng): bàn phím của app không che mất
    [_searchBar resignFirstResponder];
    [self _hideSearchKeyboard];
    for (UIViewController *c in self.childViewControllers) if ([c isKindOfClass:MVFilterSheet.class]) { [c.view removeFromSuperview]; [c removeFromParentViewController]; }
    [self addChildViewController:vc];
    vc.view.translatesAutoresizingMaskIntoConstraints = NO;
    vc.view.layer.cornerRadius = 8;
    vc.view.clipsToBounds = YES;
    [self.view addSubview:vc.view];
    [NSLayoutConstraint activateConstraints:@[
        [vc.view.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [vc.view.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [vc.view.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [vc.view.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];
    [vc didMoveToParentViewController:self];
    vc.view.alpha = 0;
    vc.view.transform = CGAffineTransformMakeTranslation(0, 40);
    [UIView animateWithDuration:0.22 animations:^{ vc.view.alpha = 1; vc.view.transform = CGAffineTransformIdentity; }];
}

#pragma mark - Search

- (void)searchBar:(UISearchBar *)sb textDidChange:(NSString *)text { [self _reloadListOnly]; }

// SpringBoard overlay text fields can't get the system keyboard over an app,
// so search uses CopyHTPN's own keyboard inside the panel (search-as-you-type).
- (BOOL)searchBarShouldBeginEditing:(UISearchBar *)sb {
    if (!_searchMode) [self _setSearchMode:YES];     // hiện bộ lọc, thu cột thư mục
    if ([MVStore shared].isClient) return YES; // inside an app: the real keyboard works
    // Bàn phím máy gõ thẳng vào ô tìm kiếm: xin quyền bàn phím cho cửa sổ SpringBoard.
    // Nếu sau 0,8 giây bàn phím máy không lên (app đang mở giữ bàn phím) thì dùng bàn phím CopyHTPN.
    static NSMutableSet<NSString *> *noKB;
    if (!noKB) noKB = [NSMutableSet set];
    NSString *front = [MVStore frontmostBundleID] ?: @"com.apple.springboard";
    if (gSearchKeyboard == 1) { [self _showSearchKeyboard]; return NO; }
    if (gSearchHandoff && ![front isEqualToString:@"com.apple.springboard"] && ![noKB containsObject:front]
        && gSearchHandoff(_segment.selectedSegmentIndex, gLastFolderID)) {
        __weak typeof(self) wh = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(wh) s = wh;
            if (!s || !s.view.window || s->_keyboard) return;      // đã chuyển vào app (bảng này đóng)
            [noKB addObject:front];                                  // app không nhận: dùng bàn phím CopyHTPN
            [s _showSearchKeyboard];
        });
        return NO;
    }
    if ([noKB containsObject:front]) { [self _showSearchKeyboard]; return NO; }
    if (!_kbObserver) {
        __weak typeof(self) wk = self;
        _kbObserver = [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardWillShowNotification object:nil queue:NSOperationQueue.mainQueue
                                                                 usingBlock:^(NSNotification *n) { __strong typeof(wk) s = wk; if (s) s->_kbShown = YES; }];
    }
    _kbShown = NO;
    [self.view.window makeKeyWindow];
    [MVBubbleWindow requestKeyboardFocusFor:self.view.window];
    __weak typeof(self) ws = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(ws) s = ws;
        if (!s || s->_kbShown || s->_keyboard) return;
        [noKB addObject:front];
        [s->_searchBar resignFirstResponder];
        [s _showSearchKeyboard];
    });
    return YES;
}

- (void)_setQuery:(NSString *)q {
    _searchBar.text = q;
    [self _reloadListOnly];
}

- (void)_showSearchKeyboard {
    if (_keyboard) return;
    __weak typeof(self) ws = self;
    _keyboard = [MVSearchKeyboard new];
    _keyboard.translatesAutoresizingMaskIntoConstraints = NO;
    _keyboard.onInsert = ^(NSString *c) { __strong typeof(ws) s = ws; [s _setQuery:[(s->_searchBar.text ?: @"") stringByAppendingString:c]]; };
    _keyboard.onDelete = ^{
        __strong typeof(ws) s = ws;
        NSString *t = s->_searchBar.text;
        if (t.length) [s _setQuery:[t substringToIndex:[t rangeOfComposedCharacterSequenceAtIndex:t.length - 1].location]];
    };
    _keyboard.onClear = ^{ [ws _setQuery:@""]; };
    _keyboard.onDone = ^{ [ws _hideSearchKeyboard]; };
    _keyboard.onAccentInput = ^{
        __strong typeof(ws) s = ws;
        [MVTextPrompt showWithTitle:([s _isFavorites] ? @"Tìm trong yêu thích" : @"Tìm trong lịch sử")
                            message:nil placeholder:@"Nội dung, app, thư mục"
                               text:s->_searchBar.text okButton:@"Tìm" otherButton:nil
                         hideWindow:s.view.window
                         completion:^(NSInteger button, NSString *text) {
            if (button == 0) [ws _setQuery:text ?: @""];
        }];
    };
    [self.view addSubview:_keyboard];
    [NSLayoutConstraint activateConstraints:@[
        [_keyboard.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_keyboard.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_keyboard.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];
    _listBottom.active = NO;
    _listBottom = [_list.bottomAnchor constraintEqualToAnchor:_keyboard.topAnchor];
    _listBottom.active = YES;
    _searchBar.searchTextField.layer.borderColor = UIColor.systemBlueColor.CGColor;
    _searchBar.searchTextField.layer.borderWidth = 1;
    _searchBar.searchTextField.layer.cornerRadius = 4;

    [self.view layoutIfNeeded];
}

- (void)_hideSearchKeyboard {
    if (!_keyboard) return;
    [_keyboard removeFromSuperview];
    _keyboard = nil;
    _listBottom.active = NO;
    _listBottom = [_list.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor];
    _listBottom.active = YES;
    _searchBar.searchTextField.layer.borderWidth = 0;
}

@end
