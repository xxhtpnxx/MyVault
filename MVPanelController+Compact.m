// Giao diện gọn: thư mục trên thanh tiêu đề (chạm = mở cây thư mục), tab + tìm kiếm 1 hàng,
// 3 thư mục ⭐ hay dùng + thư mục con 1 hàng, thẻ tin gọn chọn riêng ảnh. Màu theo "Màu riêng".
#import "MVPhonePicker.h"
#import "MVPhotoEnhance.h"
#import "MVScriptArea.h"
#import "MVToast.h"
#import "MVPanelController+Private.h"
#import "MVCompactCard.h"

// nền thanh nổi cho chạm xuyên qua (chỉ các nút nhận chạm) → vẫn tick được tin nằm bên dưới
@interface MVPassThroughView : UIView
@end
@implementation MVPassThroughView
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e { UIView *v = [super hitTest:p withEvent:e]; return v == self ? nil : v; }
@end

// ---- Bảng xem trước khi gộp: mỗi cặp 1 dòng (ảnh nhỏ, đầu tin, số ảnh, ⚠ ảnh trùng), bỏ tick cặp sai ----
@implementation MVMergePreview {
    NSMutableSet<NSNumber *> *_off;
    BOOL _autoSort;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"🧩 Tự gộp chữ + ảnh";
    _off = [NSMutableSet set];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Đóng" style:UIBarButtonItemStylePlain target:self action:@selector(_close)];
    [self _refreshButton];
}
- (void)_close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (NSUInteger)_count { return self.plan.count - _off.count; }
- (void)_refreshButton {
    UIBarButtonItem *b = [[UIBarButtonItem alloc] initWithTitle:[NSString stringWithFormat:@"Gộp (%lu)", (unsigned long)[self _count]]
                                                          style:UIBarButtonItemStyleDone target:self action:@selector(_go)];
    b.enabled = [self _count] > 0;
    self.navigationItem.rightBarButtonItem = b;
}
- (void)_go {
    NSMutableArray *chosen = [NSMutableArray array];
    [self.plan enumerateObjectsUsingBlock:^(NSDictionary *p, NSUInteger k, BOOL *stop) { if (![self->_off containsObject:@(k)]) [chosen addObject:p]; }];
    void (^done)(NSArray *, BOOL) = self.onMerge;
    BOOL sort = _autoSort;
    [self dismissViewControllerAnimated:YES completion:^{ if (done) done(chosen, sort); }];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 3; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return s == 0 ? (self.history ? 0 : 1) : (s == 1 ? (NSInteger)self.plan.count : (NSInteger)MIN(self.issues.count, (NSUInteger)30));
}
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (s == 0) return [@"Phạm vi: " stringByAppendingString:self.scopeName ?: @""];
    if (s == 1) return self.plan.count ? [NSString stringWithFormat:@"%lu cặp · chạm để bỏ / chọn lại", (unsigned long)self.plan.count] : @"Không có cặp chữ + ảnh nào để gộp";
    return self.issues.count ? [NSString stringWithFormat:@"⚠ %lu chỗ lệch thứ tự · chạm để tới sửa", (unsigned long)self.issues.count] : nil;
}
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 1 && self.plan.count && self.history) return @"Ảnh chép trong 3 phút sau tin chữ (mỗi ảnh cách nhau ≤ 3 phút) được gắn vào tin chữ đó. Muốn tách lại: nhấn giữ tin → Thêm → Tách tin.";
    return s == 1 && self.plan.count ? @"Nhiều tin ảnh liền nhau được gắn hết vào tin chữ ngay trên. Tin ảnh cũ vào Thùng rác 7 ngày; muốn tách lại: nhấn giữ tin → Thêm → Tách tin." : nil;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    if (ip.section == 0) {
        c.textLabel.text = @"Gộp xong tự xếp vào thư mục CC / NC hợp nhất";
        c.textLabel.font = [UIFont systemFontOfSize:14];
        c.textLabel.numberOfLines = 2;
        UISwitch *sw = [UISwitch new];
        sw.on = _autoSort;
        [sw addTarget:self action:@selector(_sortSwitch:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    if (ip.section == 2) {
        NSDictionary *d = self.issues[ip.row];
        MVFolder *f = [[MVStore shared] folderWithID:d[@"folder"]];
        c.textLabel.text = [NSString stringWithFormat:@"⚠ %@", d[@"desc"]];
        c.textLabel.font = [UIFont systemFontOfSize:14];
        c.detailTextLabel.text = f.name;
        c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }
    NSDictionary *p = self.plan[ip.row];
    MVItem *t = p[@"t"];
    NSArray<MVItem *> *imgs = p[@"imgs"];
    NSUInteger nImg = 0;
    for (MVItem *im in imgs) nImg += MAX((NSUInteger)1, im.imageCount);
    NSString *line = [[t.text stringByReplacingOccurrencesOfString:@"\n" withString:@" "] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    c.textLabel.text = line.length > 80 ? [[line substringToIndex:80] stringByAppendingString:@"…"] : line;
    c.textLabel.numberOfLines = 2;
    c.textLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    MVFolder *f = p[@"folder"];
    NSDateFormatter *df = [NSDateFormatter new];
    df.dateFormat = @"dd/MM HH:mm";
    NSMutableString *sub = [NSMutableString stringWithFormat:@"🖼 %lu ảnh%@ · %@", (unsigned long)nImg, imgs.count > 1 ? [NSString stringWithFormat:@" (%lu tin ảnh)", (unsigned long)imgs.count] : @"", f.name ?: [df stringFromDate:t.date]];
    if ([p[@"dup"] boolValue]) [sub appendString:@" · ⚠ ảnh trùng tin khác"];
    c.detailTextLabel.text = sub;
    c.detailTextLabel.textColor = [p[@"dup"] boolValue] ? UIColor.systemOrangeColor : UIColor.secondaryLabelColor;
    MVStore *store = [MVStore shared];
    NSString *path = [store thumbnailPathForItem:imgs.firstObject];
    UIImage *thumb = path ? [UIImage imageWithContentsOfFile:path] : nil;
    if (!thumb) thumb = [imgs.firstObject imageAtIndex:0];
    if (thumb) {
        c.imageView.image = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(44, 44)] imageWithActions:^(UIGraphicsImageRendererContext *x) {
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 44, 44) cornerRadius:7] addClip];
            CGSize s0 = thumb.size; CGFloat k = MAX(44 / MAX(s0.width, 1), 44 / MAX(s0.height, 1));
            [thumb drawInRect:CGRectMake((44 - s0.width * k) / 2, (44 - s0.height * k) / 2, s0.width * k, s0.height * k)];
        }];
    }
    BOOL on = ![_off containsObject:@(ip.row)];
    c.accessoryType = on ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    c.contentView.alpha = on ? 1 : 0.4;
    return c;
}
- (void)_sortSwitch:(UISwitch *)sw { _autoSort = sw.on; }
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 1) {
        NSNumber *k = @(ip.row);
        if ([_off containsObject:k]) [_off removeObject:k]; else [_off addObject:k];
        [[UISelectionFeedbackGenerator new] selectionChanged];
        [tv reloadRowsAtIndexPaths:@[ ip ] withRowAnimation:UITableViewRowAnimationNone];
        [self _refreshButton];
    } else if (ip.section == 2) {
        NSDictionary *d = self.issues[ip.row];
        void (^go)(NSDictionary *) = self.onIssue;
        [self dismissViewControllerAnimated:YES completion:^{ if (go) go(d); }];
    }
}
// vuốt sang trái để bỏ cặp
- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section != 1) return nil;
    UIContextualAction *a = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Bỏ"
        handler:^(UIContextualAction *x, UIView *v, void (^done)(BOOL)) {
            [self->_off addObject:@(ip.row)];
            [tv reloadRowsAtIndexPaths:@[ ip ] withRowAnimation:UITableViewRowAnimationNone];
            [self _refreshButton];
            done(YES);
        }];
    a.backgroundColor = UIColor.systemGrayColor;
    return [UISwipeActionsConfiguration configurationWithActions:@[ a ]];
}
@end

@implementation MVPanelController (Compact)

#pragma mark - Kiểu nút

- (void)_compactStyleTile:(UIButton *)b color:(UIColor *)c filled:(BOOL)filled {
    b.layer.cornerRadius = gMVRadius + 2;
    b.layer.cornerCurve = kCACornerCurveContinuous;
    b.layer.borderWidth = gMVBorderW;
    b.layer.borderColor = (filled ? [UIColor colorWithWhite:1 alpha:0.85] : c).CGColor;
    b.backgroundColor = filled ? c : MVBtnBG(c);
    b.tintColor = filled ? UIColor.whiteColor : MVBtnFG(c);
    [b setTitleColor:(filled ? UIColor.whiteColor : MVBtnFG(c)) forState:UIControlStateNormal];
    MVKeyfy(b, filled ? c : nil);
}

// "NGUYÊN CĂN" -> "NC", "Khách hàng" -> "Khách hàng" (ngắn thì giữ nguyên)
static NSString *MVShortName(NSString *name) {
    NSString *n = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] ?: @"";
    NSArray *words = [n componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    NSMutableArray *w = [NSMutableArray array];
    for (NSString *x in words) if (x.length) [w addObject:x];
    if (n.length <= 7 || w.count < 2) return n;
    if ([n isEqualToString:n.uppercaseString]) {
        NSMutableString *o = [NSMutableString string];
        for (NSString *x in w) [o appendString:[x substringToIndex:1]];
        return o;
    }
    return n.length > 12 ? [[n substringToIndex:11] stringByAppendingString:@"…"] : n;
}

// tên thư mục con bỏ tiền tố "NC - " / "CC - "
static NSString *MVChildName(NSString *name) {
    static NSRegularExpression *pre;
    if (!pre) pre = [NSRegularExpression regularExpressionWithPattern:@"^\\s*[A-ZĐ]{1,4}\\s*-\\s+(?=\\S)" options:0 error:nil];
    NSString *s = name ?: @"";
    NSString *cut = [pre stringByReplacingMatchesInString:s options:0 range:NSMakeRange(0, s.length) withTemplate:@""];
    return cut.length >= 2 ? cut : s;
}

static UIImage *MVFolderGlyph(UIColor *c, CGFloat pt) {
    return [[UIImage systemImageNamed:@"folder.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:pt weight:UIImageSymbolWeightBold]]
            imageWithTintColor:c renderingMode:UIImageRenderingModeAlwaysOriginal];
}

#pragma mark - Thanh tiêu đề

- (UIButton *)_compactFolderButton {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    b.contentEdgeInsets = UIEdgeInsetsMake(0, 9, 0, 14);
    b.titleEdgeInsets = UIEdgeInsetsMake(0, 7, 0, -7);
    [self _compactStyleTile:b color:MVColorBtnFolder filled:NO];
    b.translatesAutoresizingMaskIntoConstraints = NO;
    [b.heightAnchor constraintEqualToConstant:30].active = YES;
    NSLayoutConstraint *w = [b.widthAnchor constraintEqualToConstant:UIScreen.mainScreen.bounds.size.width];
    w.priority = 250;                         // chiếm hết chỗ trống giữa ☰ và ⚙︎ Xong
    w.active = YES;
    b.accessibilityHint = @"Mở cây thư mục";
    [b addTarget:self action:@selector(_compactToggleDropdown) forControlEvents:UIControlEventTouchUpInside];
    _folderBtn = b;
    return b;
}

- (void)_compactUpdateFolderButton {
    if (!_folderBtn) return;
    MVStore *store = [MVStore shared];
    UIColor *acc = MVColorAccent, *txt = MVColorText, *sub = MVColorSubText;
    NSMutableAttributedString *t = [NSMutableAttributedString new];
    void (^add)(NSString *, UIFont *, UIColor *) = ^(NSString *s, UIFont *f, UIColor *c) {
        if (s.length) [t appendAttributedString:[[NSAttributedString alloc] initWithString:s attributes:@{ NSFontAttributeName: f, NSForegroundColorAttributeName: c }]];
    };
    UIFont *small = [UIFont systemFontOfSize:10 weight:UIFontWeightHeavy], *big = [UIFont systemFontOfSize:13 weight:UIFontWeightBold],
           *cnt = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightSemibold];
    if (![self _isFavorites]) {
        add(@"Lịch sử", big, txt);
        add([NSString stringWithFormat:@"  %lu", (unsigned long)_data.count], cnt, sub);
    } else {
        MVFolder *f = [store folderWithID:gLastFolderID];
        MVFolder *parent = f.parentID ? [store folderWithID:f.parentID] : nil;
        if (parent) add([MVShortName(parent.name) stringByAppendingString:@" › "], small, acc);
        add(f ? (parent ? MVChildName(f.name) : f.name) : @"Tất cả thư mục", big, txt);
        NSInteger n = f ? ([self _folderNeedsPIN:f] ? 0 : [store countInFolder:f]) : (NSInteger)_favCount;
        if (n) add([NSString stringWithFormat:@"  %ld", (long)n], cnt, sub);
    }
    add(gSidebarHidden ? @"  ▾" : @"  ▴", small, acc);
    [_folderBtn setAttributedTitle:t forState:UIControlStateNormal];
    [_folderBtn setImage:MVFolderGlyph(acc, 11) forState:UIControlStateNormal];
    _folderBtn.layer.borderColor = MVColorBtnFolder.CGColor;
    _folderBtn.backgroundColor = gSidebarHidden ? MVBtnBG(MVColorBtnFolder) : MVDeep(acc);
    _folderBtn.layer.borderWidth = gMVBorderW;
    _folderBtn.layer.cornerRadius = gMVRadius + 2;
    MVKeyfy(_folderBtn, nil);
}

- (void)_compactToggleDropdown {
    [[UISelectionFeedbackGenerator new] selectionChanged];
    if (![self _isFavorites]) {                     // Lịch sử: sang Yêu thích, mở luôn cây thư mục
        if ([self _inKho]) gLastFolderID = nil;
        _segment.selectedSegmentIndex = kTabFavorites;
        gSidebarHidden = NO;
        [self _applyMode];
        [self _updateTabButtons];
        return;
    }
    if (_searchMode) [self _setSearchMode:NO];
    gSidebarHidden = !gSidebarHidden;
    [self _layoutSidebarAnimated:YES];
    [self _compactUpdateFolderButton];
}

// đầu bảng 2 hàng: 🔍 = hiện ô tìm + bàn phím
- (void)_compactSearchTapped {
    [[UISelectionFeedbackGenerator new] selectionChanged];
    if (_searchMode) { [self _setSearchMode:NO]; return; }
    [self _setSearchMode:YES];
    [_searchBar becomeFirstResponder];
}

- (void)_compactSearchMode:(BOOL)on {
    if (!gMVCompactUI) return;
    if (gMVHeader2) {
        _searchRow.hidden = !on;
        _pinsRow.hidden = on;
        _titleRow.hidden = !on;
        return;
    }
    _tabBar.hidden = on;
    _pinsRow.hidden = on;
    _titleRow.hidden = !on;
}

- (void)_compactStyleTabs {
    UIColor *acc = MVColorAccent, *accText = MVColorAccentText, *sub = MVColorSubText;
    NSInteger cur = [self _inKho] ? 2 : ([self _isFavorites] ? 1 : 0);
    NSArray *titles = @[@"Lịch sử", @"★ Thích", @"Kho"];
    for (UIButton *b in _tabButtons) {
        if (b.tag == 2) { b.hidden = YES; continue; }   // Kho chuyển xuống nút tắt ở hàng thư mục
        BOOL on = b.tag == cur;
        [b setTitle:titles[b.tag] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:11 weight:(on ? UIFontWeightHeavy : UIFontWeightSemibold)];
        b.contentEdgeInsets = UIEdgeInsetsMake(0, 7, 0, 7);
        b.backgroundColor = on ? acc : UIColor.clearColor;
        b.layer.cornerRadius = gMVRadius + 2;
        b.layer.cornerCurve = kCACornerCurveContinuous;
        b.layer.borderWidth = on ? gMVBorderW : 0;
        b.layer.borderColor = UIColor.whiteColor.CGColor;
        b.tintColor = on ? accText : sub;
        [b setTitleColor:(on ? accText : sub) forState:UIControlStateNormal];
        b.alpha = 1;
        MVKeyfy(b, on ? acc : nil);
        if (gMVBtnStyle == 3 && !on) [b setTitleColor:MVColorText forState:UIControlStateNormal];
    }
    _tabBar.backgroundColor = MVColorField;
}

#pragma mark - Hàng nút tắt tự chọn (Kho · Sổ khách · Thống kê… thêm/bớt bằng +/−)

static BOOL gQuickEdit = NO;

// Danh mục nút: key → {icon(SF), nhãn, màu}
+ (NSArray<NSDictionary *> *)_quickCatalog {
    return @[
        @{ @"k": @"kho",    @"i": @"shippingbox.fill",        @"t": @"Kho",        @"c": @0xEF9F27 },
        @{ @"k": @"khach",  @"i": @"person.2.fill",           @"t": @"Sổ khách",   @"c": @0x5DCAA5 },
        @{ @"k": @"duyet",  @"i": @"checkmark.seal.fill",     @"t": @"Phê duyệt",  @"c": @0x30D158 },
        @{ @"k": @"stats",  @"i": @"chart.bar.fill",          @"t": @"Thống kê",   @"c": @0xAFA9EC },
        @{ @"k": @"enh",    @"i": @"wand.and.stars",          @"t": @"Làm sáng YT", @"c": @0x5DCAA5 },
        @{ @"k": @"gom",    @"i": @"sparkles",                @"t": @"Gom Kho HH", @"c": @0xEF9F27 },
        @{ @"k": @"nhatky", @"i": @"book.closed.fill",        @"t": @"Nhật ký",    @"c": @0xED93B1 },
        @{ @"k": @"area",   @"i": @"map.fill",                @"t": @"Khu vực/CC", @"c": @0x85B7EB },
    ];
}
+ (NSDictionary *)_quickInfo:(NSString *)key {
    for (NSDictionary *d in [self _quickCatalog]) if ([d[@"k"] isEqualToString:key]) return d;
    return nil;
}
- (NSArray<NSString *> *)_quickKeys {
    id raw = [NSUserDefaults.standardUserDefaults arrayForKey:@"quickBar"];
    if (![raw isKindOfClass:NSArray.class]) return @[ @"kho", @"khach", @"stats" ];   // mặc định
    return raw;
}
- (void)_setQuickKeys:(NSArray<NSString *> *)keys {
    [[MVStore shared] setSharedPref:@"quickBar" value:keys];
    [NSUserDefaults.standardUserDefaults setObject:keys forKey:@"quickBar"];
}

- (UIButton *)_quickButton:(NSString *)key {
    NSDictionary *info = [MVPanelController _quickInfo:key];
    if (!info) return nil;
    UIColor *c = MVHex([info[@"c"] unsignedIntValue]);
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.accessibilityIdentifier = key;
    b.accessibilityLabel = info[@"t"];
    [b setImage:[UIImage systemImageNamed:info[@"i"] withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightBold]] forState:UIControlStateNormal];
    b.tintColor = MVBtnFG(c);
    b.backgroundColor = MVBtnBG(c);
    b.layer.borderColor = c.CGColor;
    b.layer.borderWidth = gMVBorderW;
    b.layer.cornerRadius = gMVRadius + 2;
    b.layer.cornerCurve = kCACornerCurveContinuous;
    b.translatesAutoresizingMaskIntoConstraints = NO;
    [b.widthAnchor constraintEqualToConstant:36].active = YES;
    [b.heightAnchor constraintEqualToConstant:28].active = YES;
    MVKeyfy(b, nil);
    [b addTarget:self action:@selector(_quickTapped:) forControlEvents:UIControlEventTouchUpInside];
    [b addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_quickLongPress:)]];
    if (gQuickEdit) {                                  // chế độ sửa: chấm − góc trên, rung nhẹ
        UILabel *dot = [UILabel new];
        dot.tag = 9911;
        dot.text = @"−";
        dot.font = [UIFont systemFontOfSize:15 weight:UIFontWeightHeavy];
        dot.textColor = UIColor.whiteColor;
        dot.textAlignment = NSTextAlignmentCenter;
        dot.backgroundColor = MVHex(0xE24B4A);
        dot.layer.cornerRadius = 9; dot.clipsToBounds = YES;
        dot.frame = CGRectMake(28, -6, 18, 18);
        [b addSubview:dot];
        CABasicAnimation *w = [CABasicAnimation animationWithKeyPath:@"transform.rotation"];
        w.fromValue = @(-0.03); w.toValue = @(0.03); w.duration = 0.18;
        w.autoreverses = YES; w.repeatCount = HUGE_VALF;
        [b.layer addAnimation:w forKey:@"wob"];
    }
    return b;
}

- (UIButton *)_quickAddButton {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setImage:[UIImage systemImageNamed:(gQuickEdit ? @"checkmark" : @"plus") withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightBold]] forState:UIControlStateNormal];
    b.accessibilityLabel = gQuickEdit ? @"Xong" : @"Thêm nút";
    b.tintColor = gQuickEdit ? MVHex(0x5DCAA5) : MVColorSubText;
    b.backgroundColor = UIColor.clearColor;
    b.layer.borderColor = (gQuickEdit ? MVHex(0x5DCAA5) : MVHex(0x5E5E5E)).CGColor;
    b.layer.borderWidth = gMVBorderW;
    if (!gQuickEdit) { b.layer.borderColor = MVHex(0x5E5E5E).CGColor; }
    b.layer.cornerRadius = gMVRadius + 2;
    b.layer.cornerCurve = kCACornerCurveContinuous;
    b.translatesAutoresizingMaskIntoConstraints = NO;
    [b.widthAnchor constraintEqualToConstant:34].active = YES;
    [b.heightAnchor constraintEqualToConstant:28].active = YES;
    [b addTarget:self action:@selector(_quickAddTapped) forControlEvents:UIControlEventTouchUpInside];
    return b;
}

// chèn nút tắt + nút ＋ vào đầu hàng thư mục
- (void)_addQuickButtons {
    for (NSString *key in [self _quickKeys]) {
        UIButton *b = [self _quickButton:key];
        if (b) [_quickStack addArrangedSubview:b];
    }
    [_quickStack addArrangedSubview:[self _quickAddButton]];
}

- (void)_quickTapped:(UIButton *)b {
    NSString *key = b.accessibilityIdentifier;
    if (gQuickEdit) {                                 // đang sửa: chạm = bỏ nút
        NSMutableArray *keys = [[self _quickKeys] mutableCopy];
        [keys removeObject:key];
        [self _setQuickKeys:keys];
        [self _refreshCompactHeader];
        return;
    }
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [self _runQuick:key];
}

- (void)_quickLongPress:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    gQuickEdit = !gQuickEdit;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    [self _refreshCompactHeader];
}

- (void)_quickAddTapped {
    if (gQuickEdit) { gQuickEdit = NO; [self _refreshCompactHeader]; return; }
    NSArray<NSString *> *have = [self _quickKeys];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Thêm nút tắt" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *d in [MVPanelController _quickCatalog]) {
        if ([have containsObject:d[@"k"]]) continue;
        [a addAction:[UIAlertAction actionWithTitle:d[@"t"] style:UIAlertActionStyleDefault handler:^(id _) {
            NSMutableArray *keys = [have mutableCopy];
            [keys addObject:d[@"k"]];
            [self _setQuickKeys:keys];
            [self _refreshCompactHeader];
        }]];
    }
    if (a.actions.count == 0) [a addAction:[UIAlertAction actionWithTitle:@"Đã thêm hết các nút" style:UIAlertActionStyleDefault handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = _pinsScroll;
    a.popoverPresentationController.sourceRect = _pinsScroll.bounds;
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_runQuick:(NSString *)key {
    if ([key isEqualToString:@"kho"]) {
        MVFolder *k = [self _khoFolder] ?: [[MVStore shared] addFolderNamed:@"KHO HÀNG"];
        _segment.selectedSegmentIndex = kTabFavorites;
        gLastFolderID = k.uid;
        [_khoExpanded removeAllObjects];
        [self _applyMode];
        [self _refreshCompactHeader];
        return;
    }
    if ([key isEqualToString:@"khach"])  { [self _showKhach]; return; }
    if ([key isEqualToString:@"duyet"])  { [self _showDuyet]; return; }
    if ([key isEqualToString:@"stats"])  { [self _showStats]; return; }
    if ([key isEqualToString:@"gom"])    { [self _autoGomKho]; return; }
    if ([key isEqualToString:@"enh"])    { [MVPhotoEnhance presentAllFavoritesFrom:self]; return; }
    if ([key isEqualToString:@"area"]) {
        MVScriptAreaController *vc = [MVScriptAreaController new];
        [self.navigationController pushViewController:vc animated:YES];
        return;
    }
    if ([key isEqualToString:@"nhatky"]) {
        if ([self respondsToSelector:@selector(_showNhatKy)]) [self performSelector:@selector(_showNhatKy)];
        else [MVToast showMessage:@"Nhật ký đăng xem trong app Facebook"];
        return;
    }
}

#pragma mark - Hàng thư mục hay dùng + thư mục con

- (UIView *)_compactPinsRow {
    UIScrollView *sv = [UIScrollView new];
    sv.showsHorizontalScrollIndicator = NO;
    sv.alwaysBounceHorizontal = YES;
    sv.translatesAutoresizingMaskIntoConstraints = NO;
    UIStackView *st = [UIStackView new];
    st.spacing = 5;
    st.alignment = UIStackViewAlignmentCenter;
    st.translatesAutoresizingMaskIntoConstraints = NO;
    [sv addSubview:st];
    [NSLayoutConstraint activateConstraints:@[
        [sv.heightAnchor constraintEqualToConstant:32],
        [st.leadingAnchor constraintEqualToAnchor:sv.contentLayoutGuide.leadingAnchor constant:2],
        [st.trailingAnchor constraintEqualToAnchor:sv.contentLayoutGuide.trailingAnchor constant:-2],
        [st.topAnchor constraintEqualToAnchor:sv.contentLayoutGuide.topAnchor],
        [st.bottomAnchor constraintEqualToAnchor:sv.contentLayoutGuide.bottomAnchor],
        [st.heightAnchor constraintEqualToAnchor:sv.frameLayoutGuide.heightAnchor],
    ]];
    _pinsScroll = sv;
    _pinsStack = st;
    // 3 nút ghim bên phải: lên tin đầu · tin giữa · xuống tin cuối
    NSMutableArray *js = [NSMutableArray array];
    NSArray *syms = @[ @"arrow.up.to.line", @"arrow.up.and.down", @"arrow.down.to.line" ];
    for (NSInteger k = 0; k < 3; k++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.tag = k;
        [b setImage:[UIImage systemImageNamed:syms[k] withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:9.5 weight:UIImageSymbolWeightBold]]
           forState:UIControlStateNormal];
        b.accessibilityLabel = @[ @"Lên tin đầu", @"Tới tin giữa", @"Xuống tin cuối" ][k];
        b.translatesAutoresizingMaskIntoConstraints = NO;
        [b.widthAnchor constraintEqualToConstant:24].active = YES;
        [b.heightAnchor constraintEqualToConstant:22].active = YES;
        [b addTarget:self action:@selector(_compactJump:) forControlEvents:UIControlEventTouchUpInside];
        [js addObject:b];
    }
    _jumpStack = [[UIStackView alloc] initWithArrangedSubviews:js];
    _jumpStack.spacing = 3;
    _jumpStack.alignment = UIStackViewAlignmentCenter;
    [_jumpStack setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_jumpStack setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    // đầu bảng 2 hàng: nút 📁 ghim bên trái = mở cả cây thư mục (chọn mọi thư mục, không chỉ 3 chip)
    UIButton *all = [UIButton buttonWithType:UIButtonTypeSystem];
    [all setImage:[UIImage systemImageNamed:@"folder.fill.badge.gearshape" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightBold]] forState:UIControlStateNormal];
    if (![all imageForState:UIControlStateNormal]) [all setImage:[UIImage systemImageNamed:@"folder.fill"] forState:UIControlStateNormal];
    [all setTitle:@" ▾" forState:UIControlStateNormal];
    all.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    all.contentEdgeInsets = UIEdgeInsetsMake(0, 7, 0, 7);
    all.accessibilityLabel = @"Chọn thư mục";
    all.translatesAutoresizingMaskIntoConstraints = NO;
    [all.heightAnchor constraintEqualToConstant:28].active = YES;
    [all setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [all setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [all addTarget:self action:@selector(_compactToggleDropdown) forControlEvents:UIControlEventTouchUpInside];
    all.tintColor = MVColorAccent;
    [all setTitleColor:MVColorAccent forState:UIControlStateNormal];
    all.layer.borderColor = MVColorAccent.CGColor;
    all.layer.borderWidth = gMVBorderW + 0.5;
    all.layer.cornerRadius = gMVRadius + 2;
    all.layer.cornerCurve = kCACornerCurveContinuous;
    all.backgroundColor = [MVColorAccent colorWithAlphaComponent:0.15];
    _compactAllBtn = all;
    all.hidden = !gMVHeader2;
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[ sv, _jumpStack ]];
    row.spacing = 6;
    row.alignment = UIStackViewAlignmentCenter;
    _pinsRow = row;
    [self _compactStyleJump];
    return row;
}

// Hàng nút tắt riêng (trên hàng NC/CC): [📁▾ chọn thư mục] + [Kho · Sổ khách · Thống kê … ＋]
- (UIView *)_compactQuickRow {
    UIScrollView *sv = [UIScrollView new];
    sv.showsHorizontalScrollIndicator = NO;
    sv.alwaysBounceHorizontal = YES;
    sv.translatesAutoresizingMaskIntoConstraints = NO;
    UIStackView *st = [UIStackView new];
    st.spacing = 5;
    st.alignment = UIStackViewAlignmentCenter;
    st.translatesAutoresizingMaskIntoConstraints = NO;
    [sv addSubview:st];
    [NSLayoutConstraint activateConstraints:@[
        [sv.heightAnchor constraintEqualToConstant:32],
        [st.leadingAnchor constraintEqualToAnchor:sv.contentLayoutGuide.leadingAnchor constant:2],
        [st.trailingAnchor constraintEqualToAnchor:sv.contentLayoutGuide.trailingAnchor constant:-2],
        [st.topAnchor constraintEqualToAnchor:sv.contentLayoutGuide.topAnchor],
        [st.bottomAnchor constraintEqualToAnchor:sv.contentLayoutGuide.bottomAnchor],
        [st.heightAnchor constraintEqualToAnchor:sv.frameLayoutGuide.heightAnchor],
    ]];
    _quickScroll = sv;
    _quickStack = st;
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:(_compactAllBtn ? @[ _compactAllBtn, sv ] : @[ sv ])];
    row.spacing = 6;
    row.alignment = UIStackViewAlignmentCenter;
    _quickRow = row;
    return row;
}

- (void)_compactStyleJump {
    _jumpStack.hidden = !gMVJumpBtns;
    UIColor *c = MVColorIconShare;   // cùng màu nút chia sẻ
    for (UIButton *b in _jumpStack.arrangedSubviews) {
        b.tintColor = c;
        b.backgroundColor = UIColor.clearColor;
        b.layer.cornerRadius = gMVRadius + 2;
        b.layer.cornerCurve = kCACornerCurveContinuous;
        b.layer.borderWidth = gMVBorderW;
        b.layer.borderColor = c.CGColor;
        MVKeyfy(b, nil);
    }
}

// lên hẳn đầu danh sách: chiều cao ô ước lượng làm lần cuộn đầu dừng sớm (sót 1–2 tin) → đặt lại vài lần khi ô đã đo xong
- (void)_compactScrollTop:(BOOL)animated {
    UITableView *tv = _list;
    if (!tv) return;
    void (^top)(BOOL) = ^(BOOL anim) {
        if (tv.isDragging || tv.isDecelerating) return;
        CGFloat y = -tv.adjustedContentInset.top;
        if (!anim && fabs(tv.contentOffset.y - y) < 0.5) return;
        [tv setContentOffset:CGPointMake(tv.contentOffset.x, y) animated:anim];
    };
    if (animated && [tv numberOfSections] && [tv numberOfRowsInSection:0]) {
        [tv scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0] atScrollPosition:UITableViewScrollPositionTop animated:YES];
    } else top(animated);
    for (NSNumber *d in @[ @0.35, @0.6, @0.9 ])
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(d.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [tv layoutIfNeeded]; top(NO); });
}

// ⤒ tin đầu · ½ tin giữa · ⤓ tin cuối
- (void)_compactJump:(UIButton *)b {
    UITableView *tv = _list;
    NSInteger secs = [tv numberOfSections];
    NSMutableArray<NSIndexPath *> *all = [NSMutableArray array];
    for (NSInteger s = 0; s < secs; s++) {
        NSInteger n = [tv numberOfRowsInSection:s];
        if (n) { [all addObject:[NSIndexPath indexPathForRow:0 inSection:s]]; if (n > 1) [all addObject:[NSIndexPath indexPathForRow:n - 1 inSection:s]]; }
    }
    if (!all.count) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    if (b.tag == 0) { [self _compactScrollTop:YES]; return; }
    if (b.tag == 2) { [tv scrollToRowAtIndexPath:all.lastObject atScrollPosition:UITableViewScrollPositionBottom animated:YES]; return; }
    // giữa: hàng ở giữa của mục có nhiều tin nhất
    NSInteger best = 0, bestN = 0;
    for (NSInteger s = 0; s < secs; s++) { NSInteger n = [tv numberOfRowsInSection:s]; if (n > bestN) { bestN = n; best = s; } }
    [tv scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:bestN / 2 inSection:best] atScrollPosition:UITableViewScrollPositionMiddle animated:YES];
}

- (UIButton *)_compactChip:(NSString *)title count:(NSInteger)n color:(UIColor *)c filled:(BOOL)filled outline:(BOOL)outline folder:(MVFolder *)f {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    BOOL soft = gMVBtnStyle == 4 && !filled;               // kiểu dịu: chấm màu trước tên, chữ trắng, viền xám
    NSMutableAttributedString *t = [NSMutableAttributedString new];
    if (soft) [t appendAttributedString:[[NSAttributedString alloc] initWithString:@"● " attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:9 weight:UIFontWeightHeavy], NSForegroundColorAttributeName: c, NSBaselineOffsetAttributeName: @1 }]];
    [t appendAttributedString:[[NSAttributedString alloc] initWithString:title attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:11 weight:UIFontWeightHeavy],
        NSForegroundColorAttributeName: filled ? MVColorAccentText : (soft ? MVColorText : c) }]];
    if (n > 0) [t appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@" %ld", (long)n] attributes:@{
        NSFontAttributeName: [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightSemibold],
        NSForegroundColorAttributeName: [(filled ? MVColorAccentText : c) colorWithAlphaComponent:0.7] }]];
    [b setAttributedTitle:t forState:UIControlStateNormal];
    [b setImage:MVFolderGlyph(filled ? MVColorAccentText : c, 10) forState:UIControlStateNormal];
    b.titleEdgeInsets = UIEdgeInsetsMake(0, 4, 0, -4);
    b.contentEdgeInsets = UIEdgeInsetsMake(0, 8, 0, 12);
    b.layer.cornerRadius = gMVRadius + 1;
    b.layer.cornerCurve = kCACornerCurveContinuous;
    b.layer.borderWidth = (filled || outline) ? gMVBorderW : 0;
    b.layer.borderColor = (filled ? UIColor.whiteColor : c).CGColor;
    b.backgroundColor = filled ? MVColorAccent : (outline ? MVBtnBG(c) : MVColorField);
    MVKeyfy(b, filled ? MVColorAccent : nil);
    b.translatesAutoresizingMaskIntoConstraints = NO;
    [b.heightAnchor constraintEqualToConstant:26].active = YES;
    b.accessibilityIdentifier = f.uid;
    [b addTarget:self action:@selector(_compactChipTapped:) forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)_compactChipTapped:(UIButton *)b {
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [self _compactPickFolder:[[MVStore shared] folderWithID:b.accessibilityIdentifier]];
}

- (void)_compactPickFolder:(MVFolder *)f {
    if (!f) return;
    __weak typeof(self) ws = self;
    void (^go)(void) = ^{
        __strong typeof(ws) s = ws;
        if (!s) return;
        if ([[MVStore shared] childrenOfFolder:f].count) [MVExpanded() addObject:f.uid];
        gLastFolderID = f.uid;
        gSidebarHidden = YES;
        [s->_khoExpanded removeAllObjects];
        if (![s _isFavorites]) { s->_segment.selectedSegmentIndex = kTabFavorites; [s _applyMode]; }
        else { [s _layoutSidebarAnimated:YES]; [s _reload]; }
        [s _updateTabButtons];
    };
    if ([self _folderNeedsPIN:f]) { [self _askPINFor:f then:go]; return; }
    go();
}

- (void)_refreshCompactHeader {
    if (!gMVCompactUI) return;
    _closeTap.numberOfTapsRequired = (NSUInteger)MAX(1, gMVCloseTaps);
    if (!_navCloseTap) [self _compactInstallNavTap];
    [self _compactAutoMergeOnOpen];
    _navCloseTap.numberOfTapsRequired = (NSUInteger)MAX(1, gMVCloseTaps);
    [self _compactUpdateFolderButton];
    [self _compactStyleTabs];
    if (!_pinsStack) return;
    for (UIView *v in _pinsStack.arrangedSubviews) { [_pinsStack removeArrangedSubview:v]; [v removeFromSuperview]; }
    for (UIView *v in _quickStack.arrangedSubviews) { [_quickStack removeArrangedSubview:v]; [v removeFromSuperview]; }
    [self _addQuickButtons];                      // nút tắt tự chọn (Kho · Sổ khách…) ở hàng riêng phía trên
    _quickRow.hidden = _searchMode;
    MVStore *store = [MVStore shared];
    MVFolder *kho = [self _khoFolder];
    MVFolder *cur = [self _isFavorites] ? [store folderWithID:gLastFolderID] : nil;

    // 3 thư mục ⭐ hay dùng (chưa gắn ⭐ thì lấy 3 nhóm đầu)
    NSMutableArray<MVFolder *> *pins = [NSMutableArray array];
    for (MVFolder *f in MVStarFolders()) { if (f != kho) [pins addObject:f]; if (pins.count == 3) break; }
    if (!pins.count) for (MVFolder *f in [store childrenOfFolder:nil]) {
        if (f == kho || [store isFolderLocked:f]) continue;
        [pins addObject:f];
        if (pins.count == 3) break;
    }
    // mỗi ô (NC, CC…) chứa luôn danh sách thư mục con: chạm ô = chọn thư mục con trong menu
    UIButton *selected = nil;
    BOOL head2 = gMVHeader2;   // đầu bảng 2 hàng: tên thư mục + số tin nằm ở chip (không còn nút tên thư mục)
    NSInteger curCount = cur ? ([self _folderNeedsPIN:cur] ? 0 : [store countInFolder:cur]) : (NSInteger)_favCount;
    BOOL curInPins = NO;
    for (MVFolder *f in pins) if (cur && (cur == f || [cur.parentID isEqualToString:f.uid])) curInPins = YES;
    if (head2 && [self _isFavorites] && !curInPins) {
        // đang xem thư mục ngoài 3 chip (hoặc Tất cả): thêm 1 chip đầu hàng, chạm = mở cây thư mục
        NSString *t = cur ? MVShortName(cur.name) : @"Tất cả";
        if (curCount) t = [t stringByAppendingFormat:@" %ld", (long)curCount];
        UIButton *b = [self _compactChip:[t stringByAppendingString:@" ▾"] count:0 color:MVColorAccent filled:NO outline:YES folder:cur];
        [b removeTarget:nil action:NULL forControlEvents:UIControlEventAllEvents];
        [b addTarget:self action:@selector(_compactToggleDropdown) forControlEvents:UIControlEventTouchUpInside];
        b.layer.borderWidth = gMVBorderW + 1;
        b.backgroundColor = [MVColorAccent colorWithAlphaComponent:0.28];
        [_pinsStack addArrangedSubview:b];
        selected = b;
    }
    for (NSUInteger k = 0; k < pins.count; k++) {
        MVFolder *f = pins[k];
        UIColor *pc = MVColorPin(k);
        BOOL on = cur && (cur == f || [cur.parentID isEqualToString:f.uid]);
        NSString *title = MVShortName(f.name);
        if (on && cur != f) title = [NSString stringWithFormat:@"%@ › %@", title, MVChildName(cur.name)];
        if (on && head2 && curCount) title = [title stringByAppendingFormat:@" %ld", (long)curCount];
        NSArray<MVFolder *> *kids = [store childrenOfFolder:f];
        if (kids.count) title = [title stringByAppendingString:@" ▾"];
        UIButton *b = [self _compactChip:title count:0 color:pc filled:NO outline:YES folder:f];
        if (on) { b.layer.borderWidth = gMVBorderW + 1; b.backgroundColor = [pc colorWithAlphaComponent:0.28]; selected = b; }
        if (kids.count) {                                  // chạm = bảng thư mục con 2 cột
            [b removeTarget:nil action:NULL forControlEvents:UIControlEventAllEvents];
            [b addTarget:self action:@selector(_compactChipGrid:) forControlEvents:UIControlEventTouchUpInside];
        }
        [_pinsStack addArrangedSubview:b];
    }
    _pinsScroll.hidden = NO;
    _pinsRow.hidden = _searchMode;
    [self _compactStyleJump];
    if (selected) {
        [_pinsScroll layoutIfNeeded];
        CGRect r = [_pinsScroll convertRect:selected.bounds fromView:selected];
        [_pinsScroll scrollRectToVisible:CGRectInset(r, -40, 0) animated:NO];
    }
}

#pragma mark - Bảng thư mục con 2 cột (chạm NC ▾ / CC ▾ …)

- (void)_compactChipGrid:(UIButton *)b {
    MVStore *store = [MVStore shared];
    MVFolder *f = [store folderWithID:b.accessibilityIdentifier];
    if (!f) return;
    [[UISelectionFeedbackGenerator new] selectionChanged];
    MVFolder *cur = [self _isFavorites] ? [store folderWithID:gLastFolderID] : nil;
    NSArray<MVFolder *> *kids = [store childrenOfFolder:f];
    // Bảng nổi tự vẽ ngay trong bảng (không dùng popover: popover bị bàn phím của app che mất nửa dưới → phải kéo mới thấy hết)
    UIView *host = self.view;
    CGRect br = [b convertRect:b.bounds toView:host];
    CGFloat W = MIN(host.bounds.size.width - 20, 420);
    CGFloat top = CGRectGetMaxY(br) + 6, avail = host.bounds.size.height - top - 10;
    NSInteger hRows = ((NSInteger)[store childrenOfFolder:f].count + 1) / 2;
    // hàng tự thấp lại cho vừa hết thư mục (50 → tối thiểu 40), vẫn không vừa thì cuộn
    CGFloat rowH = MAX(40, MIN(50, floor((avail - 34 - 54) / MAX(hRows, 1))));
    UIControl *dim = [[UIControl alloc] initWithFrame:host.bounds];
    dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];
    UIView *root = [UIView new];
    root.backgroundColor = [UIColor colorWithRed:0.16 green:0.16 blue:0.17 alpha:0.98];
    root.layer.cornerRadius = 12;
    root.layer.cornerCurve = kCACornerCurveContinuous;
    root.layer.borderWidth = 1;
    root.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.12].CGColor;
    root.clipsToBounds = YES;
    [dim addSubview:root];
    __weak UIControl *wdim = dim;
    void (^closeGrid)(void (^)(void)) = ^(void (^then)(void)) {
        UIControl *d = wdim;
        [UIView animateWithDuration:0.15 animations:^{ d.alpha = 0; } completion:^(BOOL x) { [d removeFromSuperview]; if (then) then(); }];
    };
    [dim addAction:[UIAction actionWithHandler:^(id _) { closeGrid(nil); }] forControlEvents:UIControlEventTouchUpInside];
    UIScrollView *sv = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, W, 10)];
    [root addSubview:sv];
    __weak typeof(self) ws = self;
    UIColor *line = [UIColor colorWithWhite:1 alpha:0.09];
    UIColor *numC = [UIColor colorWithRed:0.62 green:0.91 blue:1 alpha:1];
    UIColor *icon = MVColorIconShare;
    CGFloat y = 0;
    // tên nhóm + số thư mục
    UILabel *hd = [[UILabel alloc] initWithFrame:CGRectMake(14, 0, W - 28, 34)];
    hd.text = [NSString stringWithFormat:@"%@ · %lu thư mục", f.name.uppercaseString, (unsigned long)kids.count];
    hd.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    hd.textColor = [UIColor colorWithWhite:0.62 alpha:1];
    [sv addSubview:hd];
    y = 34;
    UIView *(^sep)(CGRect) = ^UIView *(CGRect r) { UIView *v = [[UIView alloc] initWithFrame:r]; v.backgroundColor = line; [sv addSubview:v]; return v; };
    sep(CGRectMake(0, y, W, 1));
    // một ô: [📁] [số] tên / số tin
    UIButton *(^cell)(CGRect, MVFolder *, NSInteger, NSString *) = ^UIButton *(CGRect r, MVFolder *x, NSInteger num, NSString *title) {
        UIButton *c = [UIButton buttonWithType:UIButtonTypeCustom];
        c.frame = r;
        BOOL on = (cur == x);
        c.backgroundColor = on ? [MVColorAccent colorWithAlphaComponent:0.30] : UIColor.clearColor;
        UIImageView *iv = [[UIImageView alloc] initWithImage:[[UIImage systemImageNamed:(num ? @"folder.fill" : @"square.stack.3d.up.fill")
                              withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightSemibold]]
                              imageWithTintColor:icon renderingMode:UIImageRenderingModeAlwaysOriginal]];
        iv.contentMode = UIViewContentModeCenter;
        iv.frame = CGRectMake(8, 0, 22, r.size.height);
        [c addSubview:iv];
        CGFloat tx = 34;
        if (num) {
            UILabel *n = [[UILabel alloc] initWithFrame:CGRectMake(34, (r.size.height - 22) / 2, 24, 22)];
            n.text = [NSString stringWithFormat:@"%ld", (long)num];
            n.font = [UIFont monospacedDigitSystemFontOfSize:11.5 weight:UIFontWeightHeavy];
            n.adjustsFontSizeToFitWidth = YES;
            n.textAlignment = NSTextAlignmentCenter;
            n.textColor = numC;
            n.backgroundColor = [UIColor colorWithWhite:1 alpha:0.10];
            n.layer.cornerRadius = 6;
            n.clipsToBounds = YES;
            [c addSubview:n];
            tx = 64;
        }
        BOOL tight = r.size.height < 46;   // hàng thấp: tên + số tin trên 1 dòng
        UILabel *nm = [[UILabel alloc] initWithFrame:tight ? CGRectMake(tx, 0, r.size.width - tx - 44, r.size.height) : CGRectMake(tx, 7, r.size.width - tx - 6, 19)];
        nm.text = title;
        nm.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
        nm.textColor = UIColor.whiteColor;
        [c addSubview:nm];
        UILabel *ct = [[UILabel alloc] initWithFrame:tight ? CGRectMake(r.size.width - 42, 0, 36, r.size.height) : CGRectMake(tx, 26, r.size.width - tx - 6, 16)];
        if (tight) ct.textAlignment = NSTextAlignmentRight;
        NSInteger cnt = [self _folderNeedsPIN:x] ? -1 : [store countInFolder:x];
        ct.text = cnt < 0 ? @"🔒" : [NSString stringWithFormat:tight ? @"%ld" : @"%ld tin", (long)cnt];
        ct.font = [UIFont systemFontOfSize:11.5];
        ct.textColor = [UIColor colorWithWhite:0.56 alpha:1];
        [c addSubview:ct];
        for (UIView *v in c.subviews) v.userInteractionEnabled = NO;
        [c addAction:[UIAction actionWithHandler:^(id _) {
            closeGrid(^{ [ws _compactPickFolder:x]; });
        }] forControlEvents:UIControlEventTouchUpInside];
        [sv addSubview:c];
        return c;
    };
    // Tất cả <nhóm>
    UIButton *all = cell(CGRectMake(0, y + 1, W, rowH + 2), f, 0, [@"Tất cả " stringByAppendingString:MVShortName(f.name)]);
    if (cur != f) all.backgroundColor = [UIColor colorWithWhite:1 alpha:0.04];
    y += rowH + 3;
    sep(CGRectMake(0, y, W, 1));
    // 2 cột chia đều, đánh số từ trên xuống: cột trái 1…h, cột phải h+1…n
    NSInteger n = (NSInteger)kids.count, h = (n + 1) / 2;
    CGFloat colW = W / 2;
    for (NSInteger k = 0; k < n; k++) {
        NSInteger col = k < h ? 0 : 1, row = k < h ? k : k - h;
        CGRect r = CGRectMake(col * colW, y + 1 + row * rowH, colW, rowH);
        cell(r, kids[k], k + 1, MVChildName(kids[k].name));
        sep(CGRectMake(col * colW, CGRectGetMaxY(r), colW, 1));
    }
    sep(CGRectMake(colW, y, 1, h * rowH + 1));
    y += h * rowH + 2;
    sv.contentSize = CGSizeMake(W, y);
    // khung theo đúng nội dung, ngay dưới nút thư mục, dài tới đáy bảng (không vừa mới cuộn)
    CGFloat H = MIN(y, MAX(avail, 200));
    if (top + H > host.bounds.size.height - 10) top = MAX(10, host.bounds.size.height - 10 - H);
    root.frame = CGRectMake((host.bounds.size.width - W) / 2, top, W, H);
    sv.frame = root.bounds;
    sv.alwaysBounceVertical = y > H;
    dim.alpha = 0;
    [host addSubview:dim];
    [UIView animateWithDuration:0.15 animations:^{ dim.alpha = 1; }];
}

// iPhone: popover vẫn nổi tại chỗ, không bung toàn màn hình
- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)c traitCollection:(UITraitCollection *)t {
    return UIModalPresentationNone;
}

#pragma mark - Thẻ tin gọn

- (UIMenu *)_compactMenuForCell:(UITableViewCell *)cell {
    NSIndexPath *ip = cell ? [_list indexPathForCell:cell] : nil;
    if (!ip) return nil;
    gMVMenuNoCustom = YES;
    UIContextMenuConfiguration *cfg = [self tableView:_list contextMenuConfigurationForRowAtIndexPath:ip point:CGPointZero];
    gMVMenuNoCustom = NO;
    UIMenu *(^prov)(NSArray *) = nil;
    @try { prov = [cfg valueForKey:@"actionProvider"]; } @catch (id e) { prov = nil; }
    return prov ? prov(@[]) : nil;
}

- (void)_compactReloadCell:(UITableViewCell *)cell {
    NSIndexPath *now = cell ? [_list indexPathForCell:cell] : nil;
    if (!now) { [_list reloadData]; return; }
    [_list reloadRowsAtIndexPaths:@[now] withRowAnimation:UITableViewRowAnimationFade];
}

- (void)_compactSetMode:(NSInteger)mode forKey:(NSString *)key photos:(MVItem *)photos {
    if (!_photoMode) _photoMode = [NSMutableDictionary dictionary];
    if (!_photoPicked) _photoPicked = [NSMutableDictionary dictionary];
    if (mode) _photoMode[key] = @(mode); else [_photoMode removeObjectForKey:key];
    if (mode != 2) [_photoPicked removeObjectForKey:key];
    else if (!_photoPicked[key]) _photoPicked[key] = [NSMutableArray array];
    // trong app chỉ có sẵn ảnh nhỏ của 4 ảnh đầu: xin SpringBoard ảnh lớn cho lưới / chia sẻ
    if (mode && [MVStore shared].isClient && photos.imageCount) [[MVStore shared] requestFullImagesForItem:photos];
}

- (void)_compactPastePhotos:(MVItem *)photos indexes:(NSArray<NSNumber *> *)idx {
    if (!photos || !idx.count) return;
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    MVStore *store = [MVStore shared];
    if (store.isClient && self.pasteOnSelect) {        // SpringBoard chép rồi dán sau khi đóng bảng
        _pasteItem = photos; _pasteIdx = idx; _pasteText = nil;
        [self _closePasting:YES];
        return;
    }
    BOOL paste = self.pasteOnSelect;
    __weak typeof(self) ws = self;
    [store copyItem:photos imageIndexes:idx completion:^{ [ws _closePasting:paste]; }];
}

- (void)_compactSharePhotos:(MVItem *)photos indexes:(NSArray<NSNumber *> *)idx from:(UIView *)src {
    MVStore *store = [MVStore shared];
    NSMutableArray *imgs = [NSMutableArray array];
    for (NSNumber *n in idx) {
        NSUInteger k = n.unsignedIntegerValue;
        UIImage *im = [store fullImageForItem:photos index:k];
        if (!im && !store.isClient) im = k == 0 ? photos.image : [photos imageAtIndex:k];
        if (im) [imgs addObject:im];
    }
    if (imgs.count < idx.count) {
        if (store.isClient) [store requestFullImagesForItem:photos];
        [self _alert:@"Đang tải ảnh gốc" message:@"Ảnh gốc đang được chuyển sang, thử lại sau giây lát."];
        return;
    }
    UIActivityViewController *sh = [[UIActivityViewController alloc] initWithActivityItems:imgs applicationActivities:nil];
    sh.popoverPresentationController.sourceView = src ?: self.view;
    sh.popoverPresentationController.sourceRect = src ? src.bounds : CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
    [self presentViewController:sh animated:YES completion:nil];
}

- (void)_compactDeletePhotos:(MVItem *)photos indexes:(NSArray<NSNumber *> *)idx key:(NSString *)key {
    if (!photos || !idx.count || idx.count >= photos.imageCount) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Xoá %lu ảnh khỏi tin?", (unsigned long)idx.count]
        message:@"Các ảnh còn lại giữ nguyên thứ tự." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) ws = self;
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
        __strong typeof(ws) s = ws;
        if (!s) return;
        NSMutableIndexSet *set = [NSMutableIndexSet indexSet];
        for (NSNumber *n in idx) [set addIndex:n.unsignedIntegerValue];
        [s _compactSetMode:0 forKey:key photos:nil];
        [[MVStore shared] removeImagesAtIndexes:set fromItem:photos];
        [s _reloadListOnly];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

// Tin chữ không kèm ảnh (cùng uid để cập nhật "lúc dán"), dùng khi chỉ muốn phần chữ của tin có ảnh
static MVItem *MVTextOnly(MVItem *text) {
    MVItem *t = [MVItem new];
    t.uid = text.uid;
    t.type = MVItemTypeText;
    t.text = text.text;
    t.folderID = text.folderID;
    t.sourceApp = text.sourceApp;
    t.date = text.date;
    return t;
}

- (void)_compactTextAction:(MVCompactAction)act item:(MVItem *)text key:(NSString *)key from:(UIView *)src {
    if (!text.text.length) return;
    MVStore *store = [MVStore shared];
    switch (act) {
        case MVCompactActionPaste: {                       // Dán chữ (không kèm ảnh)
            [self _compactSetMode:0 forKey:key photos:nil];
            [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
            if (self.pasteOnSelect) { _pasteMulti = @[ MVTextOnly(text) ]; [self _closePasting:YES]; return; }
            if (store.isClient) MVOwnSetString(text.text);
            else [store copyItemToPasteboard:MVTextOnly(text) text:nil];
            [self _closePasting:NO];
            break;
        }
        case MVCompactActionShare: {                       // Sao chép, bảng vẫn mở
            if (store.isClient) MVOwnSetString(text.text);
            else [store copyItemToPasteboard:MVTextOnly(text) text:nil];
            [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
            [self _compactSetMode:0 forKey:key photos:nil];
            [self _reloadListOnly];
            break;
        }
        case MVCompactActionStamp:                         // Sửa nội dung
            [self _compactSetMode:0 forKey:key photos:nil];
            [self _editItem:text];
            break;
        case MVCompactActionDownload: break;               // không dùng ở phần chữ
        case MVCompactActionEnhance: break;
        case MVCompactActionMoveLeft: case MVCompactActionMoveRight: break;
        case MVCompactActionPickOrDelete: {                // Chia sẻ phần chữ
            UIActivityViewController *sh = [[UIActivityViewController alloc] initWithActivityItems:@[ text.text ] applicationActivities:nil];
            sh.popoverPresentationController.sourceView = src ?: self.view;
            sh.popoverPresentationController.sourceRect = src ? src.bounds : CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
            [self presentViewController:sh animated:YES completion:nil];
            break;
        }
    }
}

// Cuộn mượt: iOS báo trước các dòng sắp hiện, nạp sẵn ảnh đại diện
- (void)tableView:(UITableView *)tv prefetchRowsAtIndexPaths:(NSArray<NSIndexPath *> *)ips {
    if (tv != _list || !gMVCompactUI) return;
    for (NSIndexPath *ip in ips) {
        if (ip.section != 0 || ip.row >= (NSInteger)_data.count) continue;
        MVItem *i = _data[ip.row];
        if (![i isKindOfClass:MVItem.class]) continue;
        MVItem *p = [self _cardPartnerAt:ip.row];
        [MVCompactCard prefetchThumbFor:i.type == MVItemTypeImage ? i : (p ?: (i.imageCount ? i : nil))];
    }
}

// Thẻ gọn: "HÔM NAY · 16/12" / "HÔM QUA · 15/12" / "THỨ 2 · 14/12" khi tin đổi sang ngày khác
static NSString *MVDayKey(NSDate *d) {
    if (!d) return nil;
    NSDateComponents *c = [NSCalendar.currentCalendar components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:d];
    return [NSString stringWithFormat:@"%ld-%ld-%ld", (long)c.year, (long)c.month, (long)c.day];
}
static NSString *MVDayTitle(NSDate *d) {
    NSCalendar *cal = NSCalendar.currentCalendar;
    static NSDateFormatter *f, *fy;
    if (!f) { f = [NSDateFormatter new]; f.dateFormat = @"dd/MM"; fy = [NSDateFormatter new]; fy.dateFormat = @"dd/MM/yyyy"; }
    if ([cal isDateInToday:d]) return [@"HÔM NAY · " stringByAppendingString:[f stringFromDate:d]];
    if ([cal isDateInYesterday:d]) return [@"HÔM QUA · " stringByAppendingString:[f stringFromDate:d]];
    NSInteger wd = [cal component:NSCalendarUnitWeekday fromDate:d];   // 1 = Chủ nhật
    NSString *w = wd == 1 ? @"CHỦ NHẬT" : [NSString stringWithFormat:@"THỨ %ld", (long)wd];
    BOOL thisYear = [cal component:NSCalendarUnitYear fromDate:d] == [cal component:NSCalendarUnitYear fromDate:NSDate.date];
    return [NSString stringWithFormat:@"%@ · %@", w, [(thisYear ? f : fy) stringFromDate:d]];
}
- (NSString *)_compactDayTitleAt:(NSInteger)row {
    if (!gMVCardSlim || row >= (NSInteger)_data.count) return nil;
    NSString *k = MVDayKey(_data[row].date);
    if (!k) return nil;
    for (NSInteger r = row - 1; r >= 0; r--) {             // tin liền trên (bỏ qua dòng ảnh đã ghép vào thẻ chữ)
        if ([self _cardHidesRow:r]) continue;
        if ([MVDayKey(_data[r].date) isEqualToString:k]) return nil;
        break;
    }
    return MVDayTitle(_data[row].date);
}

- (UITableViewCell *)_compactCellFor:(UITableView *)tv at:(NSIndexPath *)ip {
    MVCompactCard *c = [tv dequeueReusableCellWithIdentifier:@"compact" forIndexPath:ip];
    MVItem *i = _data[ip.row];
    c.dayGrouped = gMVCardSlim;
    c.plainWithPhotos = ![self _isFavorites];             // Lịch sử: tin có ảnh cũng chữ thường, bỏ thông số
    c.dayTitle = [self _compactDayTitleAt:ip.row];
    MVItem *p = [self _cardPartnerAt:ip.row];
    MVItem *text = i.type == MVItemTypeImage ? nil : i;
    MVItem *photos = i.type == MVItemTypeImage ? i : (p ?: (i.imageCount ? i : nil));
    MVFolder *fo = (gLastFolderID == nil && [self _isFavorites]) ? [[MVStore shared] folderWithID:i.folderID] : nil;
    NSString *key = i.uid;
    NSInteger mode = [_photoMode[key] integerValue];
    NSArray<NSNumber *> *picked = [_photoPicked[key] copy] ?: @[];
    NSUInteger n = photos.imageCount;
    [c configureText:text photos:photos number:[_numbers[i.uid] integerValue] folder:(fo ? MVChildName(fo.name) : nil) mode:mode picked:picked];

    __weak typeof(self) ws = self;
    __weak MVCompactCard *wc = c;
    c.onThumb = ^{                                         // chạm ảnh = dán ảnh luôn · tin chỉ chữ: chạm ô vuông đầu tin = tick chữ
        __strong typeof(ws) s = ws;
        if (!s) return;
        if (!n) {
            if (!text || ![s _showsGatherChecks]) return;
            [s _compactSelectText:text key:key on:![s->_gatherUIDs containsObject:text.uid] cell:wc];
            return;
        }
        NSMutableArray<NSNumber *> *all = [NSMutableArray array];
        for (NSUInteger k = 0; k < n; k++) [all addObject:@(k)];
        [s _compactSetMode:0 forKey:key photos:nil];
        [s _compactPastePhotos:photos indexes:all];
    };
    c.onPhotoTick = ^{                                     // ô tick góc ảnh: chọn phần ảnh (vào nhóm Gom / Gộp)
        __strong typeof(ws) s = ws;
        if (!s || !n) return;
        [[UISelectionFeedbackGenerator new] selectionChanged];
        BOOL on = ![s->_gatherUIDs containsObject:photos.uid];
        [s _compactSetMode:(on ? 1 : (mode == 1 ? 0 : mode)) forKey:key photos:photos];
        [s _compactGather:photos on:on role:2];
        [s _compactReloadCell:wc];
    };
    c.onView = ^{ [ws _compactToggleView:i]; };
    c.onCall = ^(NSArray<NSString *> *phones, UIView *src) { [ws _compactCall:phones from:src]; };
    c.onKindHold = ^(NSString *kind, NSString *value, UIView *src) { [ws _compactKindMenu:kind value:value from:src]; };
    NSArray<MVItem *> *mergeImgs = nil;
    if ([self _isFavorites]) {
        if (text && photos && text != photos && photos.type == MVItemTypeImage && !text.isBundle && ![self _inKho]) mergeImgs = @[ photos ];
    } else if (text && !n) mergeImgs = [self _compactHistoryImagesAfter:text row:ip.row];   // Lịch sử: ảnh chép ngay sau chữ
    BOOL canMerge = mergeImgs.count > 0;
    [c setMergeHint:canMerge];
    c.onMerge = canMerge ? ^{
        __strong typeof(ws) s = ws;
        if (!s) return;
        [[UIImpactFeedbackGenerator new] impactOccurred];
        if ([s _compactMergeText:text images:mergeImgs]) { [s _reload]; [MVToast showMessage:@"Đã gộp chữ + ảnh thành 1 tin"]; }
    } : nil;
    BOOL canMove = [self _canReorderList] && !_selectItems && !_selectFolders;
    NSRange unit = [self _unitAt:ip.row];
    [c setMoveUp:(canMove && unit.location > 0) down:(canMove && (NSInteger)NSMaxRange(unit) < (NSInteger)_data.count)];
    c.onMove = ^(NSInteger dir) {                          // ▲▼: đổi chỗ với tin bên cạnh (cặp chữ + ảnh đi cùng)
        __strong typeof(ws) s = ws;
        if (!s || ![s _canReorderList]) return;
        NSUInteger k = [s->_data indexOfObject:i];
        if (k == NSNotFound) return;
        NSInteger to = (NSInteger)k + dir;
        if (to < 0 || to >= (NSInteger)s->_data.count) return;
        [[UIImpactFeedbackGenerator new] impactOccurred];
        [s _moveUnitAt:(NSInteger)k dir:dir];
    };
    c.onTextTick = ^{
        __strong typeof(ws) s = ws;
        if (!s || !text.text.length) return;
        [s _compactSelectText:text key:key on:![s->_gatherUIDs containsObject:text.uid] cell:wc];
    };
    c.onCount = ^{
        __strong typeof(ws) s = ws;
        if (!s || !n) return;
        [[UISelectionFeedbackGenerator new] selectionChanged];
        [s _compactSetMode:(mode == 2 ? 0 : 2) forKey:key photos:photos];
        [s _compactGather:photos on:NO role:0];
        [s _compactReloadCell:wc];
    };
    c.onTick = ^(NSInteger k) {
        __strong typeof(ws) s = ws;
        if (!s) return;
        NSMutableArray *m = s->_photoPicked[key];
        if (!m) { m = [NSMutableArray array]; s->_photoPicked[key] = m; }
        if ([m containsObject:@(k)]) [m removeObject:@(k)]; else [m addObject:@(k)];
        [[UISelectionFeedbackGenerator new] selectionChanged];
        [s _compactReloadCell:wc];
    };
    c.onPickAll = ^{
        __strong typeof(ws) s = ws;
        if (!s) return;
        NSMutableArray *m = [NSMutableArray array];
        if (picked.count != n) for (NSUInteger k = 0; k < n; k++) [m addObject:@(k)];
        s->_photoPicked[key] = m;
        [s _compactReloadCell:wc];
    };
    c.onZoom = ^(NSInteger k) { [MVImageViewer presentForItem:photos from:ws]; };
    c.onAction = ^(MVCompactAction act, UIView *src) {
        __strong typeof(ws) s = ws;
        if (!s) return;
        if (act == MVCompactActionDownload && (mode == 3 || mode == 4)) {   // ⬇︎ khi đang xem tin / phần chữ: tải hết ảnh của căn
            MVItem *pi = photos.imageCount ? photos : (i.imageCount ? i : nil);
            if (!pi) { [MVToast showMessage:@"Tin này không có ảnh để tải"]; return; }
            [[UIImpactFeedbackGenerator new] impactOccurred];
            [[MVStore shared] savePhotosOfItems:@[ pi ] indexes:@[ NSNull.null ]];
            return;
        }
        if (mode == 4) {                                   // xem toàn bộ: Dán tin · Sao chép · Sửa · Thu gọn
            [s _compactViewAction:act item:i key:key from:src];
            return;
        }
        if (mode == 3) {                                   // phần chữ: Dán chữ · Sao chép · Sửa · Chia sẻ
            [s _compactTextAction:act item:text key:key from:src];
            return;
        }
        if (!photos) return;
        NSMutableArray<NSNumber *> *all = [NSMutableArray array];
        for (NSUInteger k = 0; k < n; k++) [all addObject:@(k)];
        NSArray<NSNumber *> *use = mode == 2 ? picked : all;
        switch (act) {
            case MVCompactActionPaste:
                [s _compactSetMode:0 forKey:key photos:nil];
                [s _compactPastePhotos:photos indexes:use];
                break;
            case MVCompactActionShare:
                if (mode == 2) [s _compactSharePhotos:photos indexes:use from:src];
                else [s _shareItem:photos fromView:src];
                break;
            case MVCompactActionDownload:                      // ⬇︎ tải về Thư viện Ảnh (đang chọn ảnh: chỉ ảnh đã chọn)
                if (!use.count) break;
                [[UIImpactFeedbackGenerator new] impactOccurred];
                [[MVStore shared] savePhotosOfItems:@[ photos ] indexes:@[ mode == 2 ? use : NSNull.null ]];
                break;
            case MVCompactActionEnhance:                       // ✨ làm sáng tin này (đang chọn ảnh: chỉ ảnh đã chọn)
                if (!use.count) break;
                [MVPhotoEnhance presentForItem:photos indexes:(mode == 2 ? use : nil) from:s];
                break;
            case MVCompactActionStamp:
                [MVWatermarkController presentForItem:photos from:s];
                break;
            case MVCompactActionMoveLeft:
            case MVCompactActionMoveRight: {                   // ◀ ▶ dời ảnh đang chọn, vẫn giữ chọn để bấm tiếp
                if (mode != 2 || picked.count != 1) break;
                NSUInteger from = picked.firstObject.unsignedIntegerValue;
                NSUInteger to = act == MVCompactActionMoveLeft ? (from ? from - 1 : 0) : MIN(from + 1, n - 1);
                if (to == from) break;
                [[MVStore shared] moveImageOfItem:photos from:from to:to];
                s->_photoPicked[key] = [NSMutableArray arrayWithObject:@(to)];
                [[UISelectionFeedbackGenerator new] selectionChanged];
                [s _compactReloadCell:wc];
                break;
            }
            case MVCompactActionPickOrDelete:
                if (mode == 2) [s _compactDeletePhotos:photos indexes:use key:key];
                else { [s _compactSetMode:2 forKey:key photos:photos]; [s _compactReloadCell:wc]; }
                break;
        }
    };
    c.onShare = (i.imageCount || i.text.length) ? ^(UIView *src) { [ws _shareItem:i fromView:src]; } : nil;
    c.moreMenu = ^UIMenu *{ return [ws _compactMenuForCell:wc]; };
    [c setCheckState:0 order:0];
    // nấc ✓✓ "tất cả": cả phần chữ + phần ảnh vào nhóm Gom (Gộp biết phần nào là chữ, phần nào là ảnh)
    NSMutableArray<MVItem *> *tickUnit = [NSMutableArray array];
    for (MVItem *x in @[ text ?: i, photos ?: i ]) if (x.uid && ![tickUnit containsObject:x]) [tickUnit addObject:x];
    BOOL allIn = tickUnit.count > 0 && [self _showsGatherChecks];
    for (MVItem *x in tickUnit) if (![_gatherUIDs containsObject:x.uid]) allIn = NO;
    BOOL tT = text && [_gatherUIDs containsObject:text.uid], tP = photos && [_gatherUIDs containsObject:photos.uid];
    [c setTickText:tT photo:tP];
    if (allIn) [c setAllTicked:YES];
    c.onCheck = ^{
        __strong typeof(ws) s = ws;
        if (!s || ![s _showsGatherChecks]) return;
        [[UISelectionFeedbackGenerator new] selectionChanged];
        BOOL was = YES;
        for (MVItem *x in tickUnit) if (![s->_gatherUIDs containsObject:x.uid]) was = NO;
        if (was && [s->_photoMode[key] integerValue] == 0) {
            for (MVItem *x in tickUnit) [s _compactGather:x on:NO role:0];
        } else {
            [s _compactSetMode:0 forKey:key photos:nil];
            for (MVItem *x in tickUnit) {
                NSInteger role = tickUnit.count < 2 ? 0 : (x == text ? 1 : 2);
                [s _compactGather:x on:NO role:0];
                [s _compactGather:x on:YES role:role];
            }
        }
        [s _compactReloadCell:wc];
    };
    // thanh nút Dán · Chia sẻ · Gộp · Gom · ✕ ngay dưới tin vừa tick sau cùng
    NSMutableArray *uids = [NSMutableArray array];
    for (MVItem *x in @[ i, p ?: i ]) if (x.uid && ![uids containsObject:x.uid]) [uids addObject:x.uid];
    c.unitUIDs = uids;
    BOOL owns = _gatherUIDs.count && [self _showsGatherChecks] && [uids containsObject:_gatherUIDs.lastObject];
    [c setStripCount:(owns ? (NSInteger)_gatherUIDs.count : 0)];
    c.onStrip = ^(NSInteger which, UIView *src) {
        __strong typeof(ws) s = ws;
        if (!s) return;
        switch (which) {
            case 0: [s _pasteGatherTapped]; break;
            case 1: [s _shareGatherTapped]; break;
            case 2: [s _mergeGathered]; break;
            case 3: [s _gatherTapped]; break;
            default: [s _clearGather]; break;
        }
    };
    return c;
}

// giao diện gọn: thanh nút nằm ngay dưới tin vừa tick; tin đó không nằm trên màn hình thì dùng thanh ở đáy bảng
- (BOOL)_compactUpdateStrips {
    NSString *owner = _gatherUIDs.lastObject;
    NSInteger n = (owner && [self _showsGatherChecks]) ? (NSInteger)_gatherUIDs.count : 0;
    BOOL changed = NO, shown = NO;
    for (UITableViewCell *cell in _list.visibleCells) {
        if (![cell isKindOfClass:MVCompactCard.class]) continue;
        MVCompactCard *c = (MVCompactCard *)cell;
        NSInteger want = (n && [c.unitUIDs containsObject:owner]) ? n : 0;
        BOOL all = c.unitUIDs.count > 0 && [self _showsGatherChecks];
        for (NSString *u in c.unitUIDs) if (![_gatherUIDs containsObject:u]) all = NO;
        if (all) [c setAllTicked:YES];
        if (want) shown = YES;
        if (c.stripCount != want) { [c setStripCount:want]; changed = YES; }
    }
    if (changed) {
        [UIView performWithoutAnimation:^{ [self->_list beginUpdates]; [self->_list endUpdates]; }];
    }
    shown = [self _compactPlaceFloatBar];
    __weak typeof(self) ws = self;                         // vị trí thẻ đổi sau khi nạp lại ô → đặt lại thanh
    dispatch_async(dispatch_get_main_queue(), ^{ [ws _compactPlaceFloatBar]; });
    return shown;
}

#pragma mark - Nhấn giữ ô đầu tin chữ: chi tiết + việc cần làm

- (void)_compactKindMenu:(NSString *)kind value:(NSString *)value from:(UIView *)src {
    NSDictionary *titles = @{ @"phone": @"SỐ ĐIỆN THOẠI", @"link": @"LINK", @"map": @"ĐỊA CHỈ", @"otp": @"MÃ XÁC NHẬN", @"bank": @"SỐ TÀI KHOẢN",
                              @"date": @"HẸN GIỜ", @"email": @"EMAIL", @"client": @"KHÁCH CẦN THUÊ", @"price": @"GIÁ", @"template": @"TIN MẪU", @"note": @"GHI CHÚ" };
    NSString *shown = value;
    if ([kind isEqualToString:@"phone"] && value.length == 10)
        shown = [NSString stringWithFormat:@"%@ %@ %@", [value substringToIndex:4], [value substringWithRange:NSMakeRange(4, 3)], [value substringFromIndex:7]];
    if (shown.length > 160) shown = [[shown substringToIndex:160] stringByAppendingString:@"…"];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:titles[kind] ?: @"" message:shown preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) ws = self;
    void (^open)(NSString *) = ^(NSString *u) {
        NSURL *url = [NSURL URLWithString:u];
        if (url) [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
        [ws _close];
    };
    void (^copy)(NSString *, NSString *) = ^(NSString *t, NSString *msg) {
        MVOwnSetString(t);
        [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
        (void)msg; [MVToast showCopyText:t images:0];
    };
    NSString *enc = [value stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet] ?: @"";
    if ([kind isEqualToString:@"phone"]) {
        [a addAction:[UIAlertAction actionWithTitle:@"📞  Gọi" style:UIAlertActionStyleDefault handler:^(id _) { open([@"tel:" stringByAppendingString:value]); }]];
        [a addAction:[UIAlertAction actionWithTitle:@"💬  Mở Zalo" style:UIAlertActionStyleDefault handler:^(id _) { open([@"https://zalo.me/" stringByAppendingString:value]); }]];
        [a addAction:[UIAlertAction actionWithTitle:@"📋  Chép số" style:UIAlertActionStyleDefault handler:^(id _) { copy(value, @"Đã chép số"); }]];
    } else if ([kind isEqualToString:@"link"]) {
        NSString *u = [value hasPrefix:@"http"] ? value : [@"https://" stringByAppendingString:value];
        [a addAction:[UIAlertAction actionWithTitle:@"🌐  Mở trang" style:UIAlertActionStyleDefault handler:^(id _) { open(u); }]];
        [a addAction:[UIAlertAction actionWithTitle:@"📋  Chép link" style:UIAlertActionStyleDefault handler:^(id _) { copy(u, @"Đã chép link"); }]];
    } else if ([kind isEqualToString:@"map"]) {
        [a addAction:[UIAlertAction actionWithTitle:@"📍  Mở Bản đồ" style:UIAlertActionStyleDefault handler:^(id _) { open([@"maps://?q=" stringByAppendingString:enc]); }]];
        [a addAction:[UIAlertAction actionWithTitle:@"📋  Chép địa chỉ" style:UIAlertActionStyleDefault handler:^(id _) { copy(value, @"Đã chép địa chỉ"); }]];
    } else if ([kind isEqualToString:@"otp"]) {
        [a addAction:[UIAlertAction actionWithTitle:@"🔑  Chép mã" style:UIAlertActionStyleDefault handler:^(id _) { copy(value, @"Đã chép mã"); }]];
    } else if ([kind isEqualToString:@"bank"]) {
        [a addAction:[UIAlertAction actionWithTitle:@"🏦  Chép số tài khoản" style:UIAlertActionStyleDefault handler:^(id _) { copy(value, @"Đã chép số tài khoản"); }]];
    } else if ([kind isEqualToString:@"email"]) {
        [a addAction:[UIAlertAction actionWithTitle:@"✉️  Gửi email" style:UIAlertActionStyleDefault handler:^(id _) { open([@"mailto:" stringByAppendingString:value]); }]];
        [a addAction:[UIAlertAction actionWithTitle:@"📋  Chép email" style:UIAlertActionStyleDefault handler:^(id _) { copy(value, @"Đã chép email"); }]];
    } else if ([kind isEqualToString:@"date"]) {
        [a addAction:[UIAlertAction actionWithTitle:@"⏰  Mở Lời nhắc" style:UIAlertActionStyleDefault handler:^(id _) { open(@"x-apple-reminderkit://"); }]];
        [a addAction:[UIAlertAction actionWithTitle:@"📋  Chép giờ hẹn" style:UIAlertActionStyleDefault handler:^(id _) { copy(value, @"Đã chép giờ hẹn"); }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = src;
    a.popoverPresentationController.sourceRect = src.bounds;
    [self presentViewController:a animated:YES completion:nil];
}

#pragma mark - Thanh nút nổi khi tick (Chia sẻ · Gộp · Gom · Dán · ✕)

- (UIButton *)_compactBarButton:(NSInteger)tag {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    b.tag = tag;
    b.titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightBold];
    b.titleEdgeInsets = UIEdgeInsetsMake(0, 3, 0, -3);
    b.layer.cornerCurve = kCACornerCurveContinuous;
    b.translatesAutoresizingMaskIntoConstraints = NO;
    [b.widthAnchor constraintEqualToConstant:76].active = YES;   // 5 nút cùng một cỡ
    [b.heightAnchor constraintEqualToConstant:32].active = YES;
    [b addTarget:self action:@selector(_compactBarTapped:) forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)_compactBuildFloatBar {
    UIView *bar = [MVPassThroughView new];
    bar.layer.cornerRadius = 10;
    bar.layer.cornerCurve = kCACornerCurveContinuous;
    bar.layer.borderWidth = 1;
    bar.layer.shadowColor = UIColor.blackColor.CGColor;
    bar.layer.shadowOpacity = 0.65;
    bar.layer.shadowRadius = 12;
    bar.layer.shadowOffset = CGSizeMake(0, 8);
    NSMutableArray *bs = [NSMutableArray array];
    for (NSInteger k = 0; k < 9; k++) [bs addObject:[self _compactBarButton:k]];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:[bs subarrayWithRange:NSMakeRange(0, 4)]];
    row.spacing = 7;
    UIStackView *row2 = [[UIStackView alloc] initWithArrangedSubviews:@[ bs[8], bs[7], bs[6], bs[5], bs[4] ]];   // Script (1 chữ + 1 ảnh) ·   // Tải về · Tách · Xoá · ✕ Bỏ
    row2.spacing = 7;
    UIStackView *col = [[UIStackView alloc] initWithArrangedSubviews:@[ row, row2 ]];
    col.axis = UILayoutConstraintAxisVertical;
    col.alignment = UIStackViewAlignmentCenter;
    col.spacing = 7;
    col.translatesAutoresizingMaskIntoConstraints = NO;
    [bar addSubview:col];
    [NSLayoutConstraint activateConstraints:@[
        [col.centerXAnchor constraintEqualToAnchor:bar.centerXAnchor],
        [col.topAnchor constraintEqualToAnchor:bar.topAnchor constant:9],
    ]];
    _floatBar = bar;
    _floatBtns = bs;
}

- (void)_compactStyleFloatBar:(NSInteger)count {
    UIColor *line = MVColorAccent;
    _floatBar.backgroundColor = [MVColorCard colorWithAlphaComponent:0.97];
    _floatBar.layer.borderColor = line.CGColor;
    NSArray *titles = @[ @"Chia sẻ", @"Gộp", [NSString stringWithFormat:@"Gom %ld", (long)count], @"Dán", @"Bỏ", @"Xoá", @"Tách", @"Tải về" ];
    NSArray *syms = @[ @"square.and.arrow.up", @"square.on.square", @"checkmark", @"doc.on.clipboard", @"xmark", @"trash", @"rectangle.split.2x1", @"square.and.arrow.down" ];
    UIColor *grey = [UIColor colorWithRed:0.227 green:0.227 blue:0.239 alpha:1];
    NSArray *fills = @[ MVColorBarShare, MVColorBarMerge, MVColorBarGom, MVColorBarPaste, grey, grey, grey, grey ];
    // nút Tách (bỏ gộp) chỉ hiện khi có tin đã gộp chữ + ảnh đang được tick
    BOOL hasBundle = NO, hasPhoto = NO;
    for (NSString *uid in _gatherUIDs) {
        MVItem *i = [[MVStore shared] itemWithUID:uid];
        if (i.isBundle) hasBundle = YES;
        if (i.imageCount) hasPhoto = YES;
    }
    _floatBtns[6].hidden = !hasBundle;
    _floatBtns[7].hidden = !hasPhoto;   // ⬇︎ Tải về: có tin ảnh / tin gộp đang tick
    BOOL pair = [self _gatherScriptPair:NULL image:NULL];
    _floatBtns[8].hidden = !pair;       // ✨ Script: đúng 1 tin chữ + 1 tin ảnh
    if (pair) _floatBtns[7].hidden = YES;   // hàng dưới đủ chỗ
    {
        UIButton *b = _floatBtns[8];
        UIColor *f = MVColorBarPaste, *fg = MVOnColor(MVColorBarPaste);
        [b setTitle:@"Script" forState:UIControlStateNormal];
        [b setTitleColor:fg forState:UIControlStateNormal];
        [b setImage:[UIImage systemImageNamed:@"wand.and.stars" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:11 weight:UIImageSymbolWeightBold]] forState:UIControlStateNormal];
        b.tintColor = fg; b.backgroundColor = f;
        b.layer.cornerRadius = MAX(4, MIN(gMVRadius + 1, 8));
        b.layer.borderWidth = 1; b.layer.borderColor = f.CGColor;
    }
    for (NSInteger k = 0; k < 8; k++) {
        UIButton *b = _floatBtns[k];
        UIColor *f = fills[k];
        UIColor *fg = k == 4 ? UIColor.whiteColor : (k == 5 ? MVColorIconDelete : (k == 6 ? MVColorBarMerge : (k == 7 ? MVColorBarShare : MVOnColor(f))));
        [b setTitle:titles[k] forState:UIControlStateNormal];
        [b setTitleColor:fg forState:UIControlStateNormal];
        [b setImage:[UIImage systemImageNamed:syms[k] withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:11 weight:UIImageSymbolWeightBold]] forState:UIControlStateNormal];
        b.tintColor = fg;
        b.backgroundColor = f;
        b.layer.cornerRadius = MAX(4, MIN(gMVRadius + 1, 8));
        b.layer.borderWidth = 1;
        b.layer.borderColor = (k == 4 ? [UIColor colorWithRed:0.36 green:0.36 blue:0.38 alpha:1] : (k == 5 ? MVColorIconDelete : (k == 6 ? MVColorBarMerge : (k == 7 ? MVColorBarShare : f)))).CGColor;
    }
}

// đặt thanh nổi ngay dưới tin vừa tick (cách 1 khoảng, đè lên tin dưới, không đẩy danh sách);
// sát đáy màn hình thì đặt phía trên tin. Tin đó không nằm trên màn hình → trả NO (dùng thanh ở đáy bảng)
- (BOOL)_compactPlaceFloatBar {
    NSString *owner = _gatherUIDs.lastObject;
    MVCompactCard *own = nil;
    if (owner && [self _showsGatherChecks])
        for (UITableViewCell *cell in _list.visibleCells)
            if ([cell isKindOfClass:MVCompactCard.class] && [((MVCompactCard *)cell).unitUIDs containsObject:owner]) { own = (MVCompactCard *)cell; break; }
    if (!own) { _floatBar.hidden = YES; return NO; }
    if (!_floatBar) [self _compactBuildFloatBar];
    [self _compactStyleFloatBar:(NSInteger)_gatherUIDs.count];
    if (_floatBar.superview != _list) [_list addSubview:_floatBar];
    CGRect cf = own.frame;
    CGFloat h = 9 + 32 + 7 + 32 + 9, inset = 10, gap = 8;
    CGFloat y = CGRectGetMaxY(cf) + gap;
    CGFloat visBottom = _list.contentOffset.y + _list.bounds.size.height - _list.adjustedContentInset.bottom;
    if (y + h > visBottom) y = CGRectGetMinY(cf) - h - gap;     // gần đáy màn hình: nổi phía trên tin
    _floatBar.frame = CGRectMake(cf.origin.x + inset, y, cf.size.width - inset * 2, h);
    _floatBar.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:_floatBar.bounds cornerRadius:10].CGPath;
    _floatBar.hidden = NO;
    [_list bringSubviewToFront:_floatBar];
    return YES;
}

- (void)_compactBarTapped:(UIButton *)b {
    [[UIImpactFeedbackGenerator new] impactOccurred];
    switch (b.tag) {
        case 0: [self _shareGatherTapped]; break;
        case 1: [self _mergeGathered]; break;
        case 2: [self _gatherTapped]; break;
        case 3: [self _pasteGatherTapped]; break;
        case 8: [self _pasteScriptTapped]; return;
        case 5: [self _compactDeleteGathered]; return;
        case 6: [self _compactSplitGathered]; return;
        case 7: [self _compactSaveGatheredPhotos]; return;
        default: [self _clearGather]; break;
    }
    [self _updateGatherBar];
}

// ⬇︎ Tải về: ảnh của các tin đang tick (tin ảnh, tin gộp; tin chỉ tick phần chữ thì bỏ qua) → Thư viện Ảnh
- (void)_compactSaveGatheredPhotos {
    MVStore *store = [MVStore shared];
    NSMutableArray *its = [NSMutableArray array], *ix = [NSMutableArray array];
    for (NSString *uid in _gatherUIDs) {
        MVItem *i = [store itemWithUID:uid];
        if (!i.imageCount || [_gatherRole[uid] integerValue] == 1) continue;
        [its addObject:i];
        [ix addObject:NSNull.null];
    }
    if (!its.count) { [MVToast showMessage:@"Chưa tick phần ảnh nào"]; return; }
    [store savePhotosOfItems:its indexes:ix];
    [[UIImpactFeedbackGenerator new] impactOccurred];
}

// Tách (bỏ gộp): tin đã gộp chữ + ảnh → tin chữ riêng + tin ảnh riêng
- (void)_compactSplitGathered {
    MVStore *store = [MVStore shared];
    NSUInteger n = 0;
    for (NSString *uid in [_gatherUIDs copy]) {
        MVItem *i = [store itemWithUID:uid];
        if (!i.isBundle) continue;
        [store detachImagesFrom:i];
        n++;
    }
    [self _clearGather];
    [self _updateGatherBar];
    [self _reload];
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    if (n) [MVToast showMessage:[NSString stringWithFormat:@"Đã tách %lu tin thành chữ + ảnh riêng", (unsigned long)n]];
}

// Xoá các tin đang tick (vào Thùng rác 7 ngày), hỏi lại trước
- (void)_compactDeleteGathered {
    MVStore *store = [MVStore shared];
    NSMutableArray<MVItem *> *items = [NSMutableArray array];
    for (NSString *uid in _gatherUIDs) { MVItem *i = [store itemWithUID:uid]; if (i) [items addObject:i]; }
    if (!items.count) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Xoá %lu tin?", (unsigned long)items.count]
                                                               message:@"Tin xoá nằm trong Thùng rác 7 ngày, lấy lại được." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) ws = self;
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
        __strong typeof(ws) s = ws;
        if (!s) return;
        [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
        [store deleteItems:items];
        [s _clearGather];
        [s _updateGatherBar];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

// cuộn: tin có thanh nút ra khỏi màn hình thì hiện lại thanh ở đáy bảng
- (void)scrollViewDidScroll:(UIScrollView *)sv {
    if (sv == _list && gMVCompactUI && _gatherUIDs.count) [self _updateGatherBar];
}

#pragma mark - 📞 Gọi (tin có SĐT)

- (void)_compactCall:(NSArray<NSString *> *)phones from:(UIView *)src {
    if (!phones.count) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    // không tắt bảng: ô chọn số nổi ngay trong bảng (1 số cũng hiện để chọn Gọi / Chép)
    UIView *host = self.view;
    UIView *card = src;
    while (card && ![card isKindOfClass:UITableViewCell.class]) card = card.superview;
    CGRect r = [(src ?: host) convertRect:(src ?: host).bounds toView:host];
    if (card) { CGRect c = [card convertRect:card.bounds toView:host]; r = CGRectMake(CGRectGetMinX(c), CGRectGetMinY(r), CGRectGetWidth(c) - 8, CGRectGetHeight(r)); }
    [MVPhonePicker showPhones:phones header:nil inView:host anchor:r preferAbove:NO];
}

#pragma mark - Vùng chạm để dán

// nhớ chỗ ngón tay chạm vào danh sách (để didSelectRow biết chạm vào vùng nào của thẻ)
CGPoint gMVListTouch = { -1, -1 };
- (void)_compactInstallTouchProbe {
    for (UIGestureRecognizer *g in _list.gestureRecognizers) if ([g.name isEqualToString:@"mvTouchProbe"]) return;
    UITapGestureRecognizer *t = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_compactProbeNoop:)];
    t.name = @"mvTouchProbe";
    t.cancelsTouchesInView = NO;
    t.delaysTouchesBegan = NO;
    t.delaysTouchesEnded = NO;
    t.delegate = (id<UIGestureRecognizerDelegate>)self;
    [_list addGestureRecognizer:t];
}
- (void)_compactProbeNoop:(UIGestureRecognizer *)g {}

// chạm ngoài vùng dán của thẻ: không làm gì
- (BOOL)_compactTapOutsideZone:(NSIndexPath *)ip {
    if (!gMVCompactUI || !gMVPasteZone || gMVListTouch.x < 0) return NO;
    UITableViewCell *cell = [_list cellForRowAtIndexPath:ip];
    if (![cell isKindOfClass:MVCompactCard.class]) return NO;
    CGPoint p = [_list convertPoint:gMVListTouch toView:cell];
    if (!CGRectContainsPoint(cell.bounds, p)) return NO;
    return ![(MVCompactCard *)cell pasteZoneContainsPoint:p];
}

#pragma mark - Chạm chỗ trống trong bảng để đóng

- (void)_compactInstallTapToClose {
    UITapGestureRecognizer *t = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_compactEmptyTap:)];
    t.cancelsTouchesInView = NO;
    t.numberOfTapsRequired = (NSUInteger)MAX(1, gMVCloseTaps);
    _closeTap = t;
    t.delegate = (id<UIGestureRecognizerDelegate>)self;
    [self.view addGestureRecognizer:t];
    [self _compactInstallNavTap];
    [self _compactInstallTouchProbe];
}

// thanh tiêu đề nằm ở thanh điều hướng, ngoài self.view: gắn riêng một cử chỉ chạm cho khoảng trống giữa các nút
- (void)_compactInstallNavTap {
    UINavigationBar *bar = self.navigationController.navigationBar;
    if (!bar || _navCloseTap) return;
    UITapGestureRecognizer *t = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_compactEmptyTap:)];
    t.cancelsTouchesInView = NO;
    t.numberOfTapsRequired = (NSUInteger)MAX(1, gMVCloseTaps);
    t.delegate = (id<UIGestureRecognizerDelegate>)self;
    [bar addGestureRecognizer:t];
    _navCloseTap = t;
}

// chỉ nền trống (Cài đặt "Đóng bảng khi chạm nền"): nền phía trên quanh nút ☰ / thư mục / ⚙︎ / tab,
// và / hoặc phần dưới tin cuối. Không phải nút, ô tìm, thẻ tin, cột thư mục, thanh chọn
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    if ([g.name isEqualToString:@"mvTouchProbe"]) { gMVListTouch = [touch locationInView:_list]; return NO; }
    if (g == _navCloseTap && _navCloseTap) {               // nền thanh tiêu đề, không phải nút
        if (!gMVCompactUI || !(gMVCloseArea & 2) || !gSidebarHidden) return NO;
        for (UIView *x = touch.view; x && x != g.view; x = x.superview)
            if ([x isKindOfClass:UIControl.class] || [x isKindOfClass:UITextField.class]) return NO;
        return YES;
    }
    if (!gMVCompactUI || g != _closeTap || gMVCloseArea == 0) return NO;
    UIView *v = touch.view;
    CGPoint p = [touch locationInView:self.view];
    CGFloat listTop = [_list convertRect:_list.bounds toView:self.view].origin.y;
    if (p.y < listTop) {                                   // nền phía trên
        if (!(gMVCloseArea & 2) || !gSidebarHidden) return NO;
        for (UIView *x = v; x && x != self.view; x = x.superview) {
            if ([x isKindOfClass:UIControl.class] || [x isKindOfClass:UISearchBar.class] || [x isKindOfClass:UITextField.class]
                || x == _sidebar || x == _sideBG || x == _selectBar || x == _gatherBar || x == _filterGrid || x == _keyboard) return NO;
        }
        return YES;
    }
    if (!(gMVCloseArea & 1)) return NO;
    for (UIView *x = v; x && x != self.view; x = x.superview) {
        if ([x isKindOfClass:UIControl.class] || [x isKindOfClass:UITableViewCell.class] || [x isKindOfClass:UISearchBar.class]
            || [x isKindOfClass:UITextField.class] || x == _sidebar || x == _sideBG || x == _selectBar || x == _gatherBar
            || x == _filterGrid || x == _keyboard || x == _pinsScroll || [x isKindOfClass:UIStackView.class]) return NO;
    }
    if (v == _list) return [_list indexPathForRowAtPoint:[touch locationInView:_list]] == nil;
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)o { return YES; }

- (void)_compactEmptyTap:(UITapGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    if (self.presentedViewController) return;
    if (_searchMode || _list.isEditing || _sidebar.isEditing || [self _selecting]) { [self.view endEditing:YES]; return; }
    if (!gSidebarHidden && [self _isFavorites]) { [self _compactToggleDropdown]; return; }   // cây thư mục đang mở: đóng nó trước
    [self _close];
}

#pragma mark - Chạm tin: xem toàn bộ nội dung

- (void)_compactToggleView:(MVItem *)item {
    if (!item.uid) return;
    NSInteger cur = [_photoMode[item.uid] integerValue];
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [self _compactSetMode:(cur == 4 ? 0 : 4) forKey:item.uid photos:nil];
    NSUInteger row = [_data indexOfObject:item];
    if (row == NSNotFound) { [_list reloadData]; return; }
    NSIndexPath *ip = [NSIndexPath indexPathForRow:(NSInteger)row inSection:0];
    [_list reloadRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationFade];
    if (cur != 4) [_list scrollToRowAtIndexPath:ip atScrollPosition:UITableViewScrollPositionNone animated:YES];
}

- (void)_compactViewAction:(MVCompactAction)act item:(MVItem *)item key:(NSString *)key from:(UIView *)src {
    switch (act) {
        case MVCompactActionPaste: {                       // Dán tin: như chạm tin kiểu cũ (mẫu {ô}, script khi dán…)
            [self _compactSetMode:0 forKey:key photos:nil];
            if (item.templateFields.count) {
                __weak typeof(self) ws = self;
                [self _fillTemplate:item completion:^(NSString *filled) { [ws _usePicked:item text:filled]; }];
            } else [self _usePicked:item text:nil];
            break;
        }
        case MVCompactActionShare:                         // Sao chép phần chữ, bảng vẫn mở
            [self _compactTextAction:MVCompactActionShare item:item key:key from:src];
            break;
        case MVCompactActionStamp:
            [self _compactSetMode:0 forKey:key photos:nil];
            [self _editItem:item];
            break;
        case MVCompactActionEnhance: break;
        case MVCompactActionMoveLeft: case MVCompactActionMoveRight: break;
        case MVCompactActionPickOrDelete:
            [self _compactToggleView:item];
            break;
        case MVCompactActionDownload:                      // ⬇︎ tải ảnh của tin về Thư viện Ảnh
            if (!item.imageCount) break;
            [[UIImpactFeedbackGenerator new] impactOccurred];
            [[MVStore shared] savePhotosOfItems:@[ item ] indexes:@[ NSNull.null ]];
            break;
    }
}

#pragma mark - Gộp tin chữ + ảnh

static void MVAlertSimple(UIViewController *host, NSString *title, NSString *msg) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [host presentViewController:a animated:YES completion:nil];
}

// Gộp: ảnh của các tin ảnh gắn vào tin chữ (thành "cả bộ tin"), tin ảnh cũ vào Thùng rác 7 ngày
- (NSUInteger)_compactMergeText:(MVItem *)text images:(NSArray<MVItem *> *)imgs {
    MVStore *store = [MVStore shared];
    NSMutableArray *done = [NSMutableArray array];
    NSMutableArray *gone = [NSMutableArray array];
    for (MVItem *img in imgs) {
        if (!img.imageCount || img == text) continue;
        [store attachImagesOf:img toItem:text];
        [done addObject:img];
        if (img.type == MVItemTypeImage) [gone addObject:img];   // tin ảnh riêng → Thùng rác; "cả bộ tin" giữ nguyên chữ của nó
    }
    if (gone.count) [store deleteItems:gone];
    return done.count;
}

// Nút "Gộp" khi đang tick: 1 tin chữ + các tin ảnh đã tick
- (void)_mergeGathered {
    MVStore *store = [MVStore shared];
    NSMutableArray<MVItem *> *texts = [NSMutableArray array], *imgs = [NSMutableArray array];
    for (NSString *uid in _gatherUIDs) {
        MVItem *i = [store itemWithUID:uid];
        if (!i) continue;
        NSInteger role = [_gatherRole[uid] integerValue];
        if (role == 2 || (!role && i.type == MVItemTypeImage)) { if (i.imageCount) [imgs addObject:i]; }   // cho ảnh (tin ảnh / cả bộ tin)
        else if (i.type != MVItemTypeImage) [texts addObject:i];                                           // nhận ảnh
    }
    // tick ✓ cả cặp chữ + ảnh của chính nó: chữ nhận, ảnh cho
    if (texts.count > 1) {
        NSMutableArray *withText = [NSMutableArray array];
        for (MVItem *t in texts) if ([_gatherRole[t.uid] integerValue] == 1) [withText addObject:t];
        if (withText.count == 1) texts = withText;
    }
    if (texts.count != 1 || !imgs.count) {
        MVAlertSimple(self, @"Gộp tin", [NSString stringWithFormat:@"Cần 1 phần chữ và ít nhất 1 phần ảnh.\nĐang chọn: %lu phần chữ, %lu phần ảnh.\n\nTick ô vuông cạnh tiêu đề để chọn chữ, ô ở góc ảnh để chọn ảnh.",
                                             (unsigned long)texts.count, (unsigned long)imgs.count]);
        return;
    }
    NSUInteger n = [self _compactMergeText:texts.firstObject images:imgs];
    [_gatherUIDs removeAllObjects];
    [_gatherRole removeAllObjects];
    for (NSString *k in _photoMode.allKeys) if ([_photoMode[k] integerValue] != 4) [_photoMode removeObjectForKey:k];
    [self _updateGatherBar];
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    [self _reload];
    if (!n) MVAlertSimple(self, @"Gộp tin", @"Không gộp được.");
}

// ☰ → Tự gộp: trong Yêu thích (thư mục đang mở, hoặc mọi thư mục), tin chữ ngay trên tin ảnh → gộp thành 1 tin.
// Ảnh liền ảnh / chữ liền chữ: báo để sửa trước (thứ tự đúng là chữ rồi đến ảnh).
// Tìm các cặp cần gộp: tin chữ + MỌI tin ảnh liền ngay dưới nó (tới tin chữ kế tiếp), theo thứ tự trong thư mục.
// scope nil = mọi thư mục Yêu thích (trừ kho, thư mục khoá). Kèm chỗ lệch và ảnh trùng.
- (NSArray<NSDictionary *> *)_compactMergePlanIn:(NSSet<NSString *> *)scope issues:(NSMutableArray<NSDictionary *> *)issues {
    MVStore *store = [MVStore shared];
    NSMutableDictionary<NSString *, NSMutableArray<MVItem *> *> *byFolder = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *, NSNumber *> *hashCount = [NSMutableDictionary dictionary];
    for (MVItem *i in store.items) {
        if (i.imageHash.length) hashCount[i.imageHash] = @([hashCount[i.imageHash] integerValue] + 1);
        if (!i.folderID || (scope && ![scope containsObject:i.folderID])) continue;
        NSMutableArray *arr = byFolder[i.folderID];
        if (!arr) byFolder[i.folderID] = arr = [NSMutableArray array];
        [arr addObject:i];
    }
    NSSet *kho = [self _khoIDs];
    NSMutableArray *plan = [NSMutableArray array];
    for (MVFolder *f in store.folders) {
        NSArray<MVItem *> *L = [byFolder[f.uid] sortedArrayUsingComparator:^NSComparisonResult(MVItem *x, MVItem *y) { return MVCompareFavOrder(x, y); }];
        if (!L.count || [kho containsObject:f.uid] || [self _folderNeedsPIN:f]) continue;
        char (^kind)(MVItem *) = ^char(MVItem *i) { return i.type == MVItemTypeImage ? 'i' : (i.isBundle ? 'b' : 't'); };
        NSInteger n = (NSInteger)L.count;
        if (kind(L[0]) == 'i') [issues addObject:@{ @"folder": f.uid, @"uid": L[0].uid, @"desc": @"ảnh đứng đầu, chưa có chữ" }];
        for (NSInteger k = 0; k < n; k++) {
            if (kind(L[k]) == 't' && k + 1 < n && kind(L[k + 1]) == 't')
                [issues addObject:@{ @"folder": f.uid, @"uid": L[k].uid, @"desc": [NSString stringWithFormat:@"tin %ld–%ld: 2 tin chữ liền nhau", (long)k + 1, (long)k + 2] }];
            if (kind(L[k]) != 't') continue;
            NSMutableArray<MVItem *> *imgs = [NSMutableArray array];
            NSInteger j = k + 1;
            while (j < n && kind(L[j]) == 'i') [imgs addObject:L[j++]];   // nhiều tin ảnh liên tiếp → gắn hết vào tin chữ này
            if (!imgs.count) continue;
            BOOL dup = NO;
            for (MVItem *im in imgs) if (im.imageHash.length && [hashCount[im.imageHash] integerValue] > 1) dup = YES;
            [plan addObject:@{ @"t": L[k], @"imgs": imgs, @"dup": @(dup), @"folder": f }];
            k = j - 1;
        }
    }
    return plan;
}

// Lịch sử: tin chữ + các tin ảnh chép ngay sau nó (mỗi lần cách nhau ≤ 3 phút), chỉ tin chưa lưu vào Yêu thích
static const NSTimeInterval kMVMergeGap = 180;
- (NSArray<NSDictionary *> *)_compactHistoryPlan {
    MVStore *store = [MVStore shared];
    NSMutableDictionary<NSString *, NSNumber *> *hashCount = [NSMutableDictionary dictionary];
    for (MVItem *i in store.items) if (i.imageHash.length) hashCount[i.imageHash] = @([hashCount[i.imageHash] integerValue] + 1);
    NSArray<MVItem *> *L = [[[store itemsWithFilter:MVFilterAll folder:nil favoritesOnly:NO query:nil]
                             filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"folderID == nil"]]
                            sortedArrayUsingComparator:^NSComparisonResult(MVItem *a, MVItem *b) { return [a.date compare:b.date]; }];
    NSMutableArray *plan = [NSMutableArray array];
    NSInteger n = (NSInteger)L.count;
    for (NSInteger k = 0; k < n; k++) {
        MVItem *t = L[k];
        if (t.type == MVItemTypeImage || t.isBundle || !t.text.length) continue;
        NSMutableArray<MVItem *> *imgs = [NSMutableArray array];
        NSDate *prev = t.date;
        NSInteger j = k + 1;
        while (j < n && L[j].type == MVItemTypeImage && [L[j].date timeIntervalSinceDate:prev] <= kMVMergeGap) { prev = L[j].date; [imgs addObject:L[j++]]; }
        if (!imgs.count) continue;
        BOOL dup = NO;
        for (MVItem *im in imgs) if (im.imageHash.length && [hashCount[im.imageHash] integerValue] > 1) dup = YES;
        [plan addObject:@{ @"t": t, @"imgs": imgs, @"dup": @(dup) }];
        k = j - 1;
    }
    return plan;
}

// Lịch sử: các tin ảnh chép ngay sau tin chữ này (danh sách mới → cũ nên nằm phía trên thẻ)
- (NSArray<MVItem *> *)_compactHistoryImagesAfter:(MVItem *)t row:(NSInteger)row {
    if (t.type == MVItemTypeImage || t.isBundle || t.folderID || !t.text.length) return @[];
    NSMutableArray *imgs = [NSMutableArray array];
    NSDate *prev = t.date;
    for (NSInteger r = row - 1; r >= 0 && r < (NSInteger)_data.count; r--) {
        MVItem *x = _data[r];
        if (x.type != MVItemTypeImage || x.folderID || [x.date timeIntervalSinceDate:prev] > kMVMergeGap || [x.date compare:prev] == NSOrderedAscending) break;
        [imgs addObject:x];
        prev = x.date;
    }
    return imgs;
}

- (NSSet<NSString *> *)_compactMergeScope {
    MVStore *store = [MVStore shared];
    MVFolder *cur = [self _isFavorites] ? [store folderWithID:gLastFolderID] : nil;
    if (!cur || cur == [self _khoFolder]) return nil;
    NSMutableSet *scope = [NSMutableSet setWithObject:cur.uid];
    for (MVFolder *c in [store childrenOfFolder:cur]) [scope addObject:c.uid];
    return scope;
}

// gộp theo kế hoạch; autoSort: tin nằm ở nhóm gốc CHUNG CƯ / NGUYÊN CĂN thì chuyển vào thư mục con hợp nhất
- (NSUInteger)_compactApplyMerge:(NSArray<NSDictionary *> *)plan autoSort:(BOOL)autoSort moved:(NSUInteger *)moved {
    NSUInteger n = 0, mv = 0;
    for (NSDictionary *p in plan) {
        MVItem *t = p[@"t"];
        if (![self _compactMergeText:t images:p[@"imgs"]]) continue;
        n++;
        if (!autoSort) continue;
        NSDictionary *sg = [MVAutoSort suggestionFor:t];
        MVFolder *to = sg[@"folder"], *grp = sg[@"group"];
        if (to && grp && [t.folderID isEqualToString:grp.uid] && ![to.uid isEqualToString:t.folderID] && [sg[@"score"] integerValue] >= 60) {
            [MVAutoSort moveItem:t toFolder:to];
            mv++;
        }
    }
    if (moved) *moved = mv;
    return n;
}

// Yêu thích · mở thư mục: tự gộp (Cài đặt "Tự gộp khi mở thư mục")
- (void)_compactAutoMergeOnOpen {
    if (!gMVAutoMergeOpen || [self _inKho]) return;
    BOOL fav = [self _isFavorites];
    if (fav) return;   // tự gộp chỉ lọc ở Lịch sử; Yêu thích gộp theo cặp tick khi Gom
    // Lịch sử: chạy lại khi có tin mới chép
    NSString *fid = fav ? (gLastFolderID ?: @"") : [NSString stringWithFormat:@"__hist__%lu", (unsigned long)[MVStore shared].items.count];
    if ([_autoMergedFolder isEqualToString:fid]) return;
    _autoMergedFolder = fid;
    NSArray *plan;
    if (fav) {
        NSSet *scope = [self _compactMergeScope];
        if (!scope) return;
        plan = [self _compactMergePlanIn:scope issues:[NSMutableArray array]];
    } else plan = [self _compactHistoryPlan];
    if (!plan.count) return;
    __weak typeof(self) ws = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(ws) s = ws;
        if (!s) return;
        NSUInteger n = [s _compactApplyMerge:plan autoSort:NO moved:NULL];
        if (n) { [s _reload]; [MVToast showMessage:[NSString stringWithFormat:@"Đã tự gộp %lu tin chữ + ảnh", (unsigned long)n]]; }
    });
}

// ⚡ Gộp tất cả ngay: gộp mọi cặp chữ + ảnh (thư mục đang mở, hoặc mọi thư mục), rồi liệt kê chỗ lỗi — chạm là tới tin đó
- (void)_compactMergeAllNow {
    NSMutableArray *issues = [NSMutableArray array];
    BOOL fav = [self _isFavorites];
    NSSet *scope = fav ? [self _compactMergeScope] : nil;
    NSArray *plan = fav ? [self _compactMergePlanIn:scope issues:issues] : [self _compactHistoryPlan];
    NSUInteger n = plan.count ? [self _compactApplyMerge:plan autoSort:NO moved:NULL] : 0;
    if (n) { [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess]; [self _reload]; }
    if (!issues.count) {
        MVAlertSimple(self, @"Gộp tất cả", n ? [NSString stringWithFormat:@"Đã gộp %lu căn (chữ + ảnh). Không có chỗ lỗi.\nTin ảnh cũ nằm trong Thùng rác 7 ngày.", (unsigned long)n]
                                             : @"Không có cặp chữ + ảnh nào cần gộp.");
        return;
    }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Đã gộp %lu căn · %lu chỗ lỗi", (unsigned long)n, (unsigned long)issues.count]
                                                               message:@"Chạm 1 chỗ lỗi để tới đúng tin đó sửa (thêm ảnh / thêm chữ / xoá tin thừa), xong chạy lại Gộp tất cả."
                                                        preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) ws = self;
    for (NSDictionary *d in [issues subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)15, issues.count))]) {
        [a addAction:[UIAlertAction actionWithTitle:[@"⚠ " stringByAppendingString:d[@"desc"] ?: @"Tin lệch cặp"] style:UIAlertActionStyleDefault handler:^(id _) {
            [ws _goToFolder:[[MVStore shared] folderWithID:d[@"folder"]] uid:d[@"uid"]];
        }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = self.view;
    [self presentViewController:a animated:YES completion:nil];
}

// 🧩 Tự gộp: xem trước từng cặp (ảnh nhỏ + đầu tin), bỏ tick cặp sai, rồi gộp
- (void)_compactAutoMerge {
    NSMutableArray *issues = [NSMutableArray array];
    BOOL fav = [self _isFavorites];
    NSSet *scope = fav ? [self _compactMergeScope] : nil;
    NSArray *plan = fav ? [self _compactMergePlanIn:scope issues:issues] : [self _compactHistoryPlan];
    MVFolder *cur = scope ? [[MVStore shared] folderWithID:gLastFolderID] : nil;
    MVMergePreview *vc = [MVMergePreview new];
    vc.plan = plan;
    vc.issues = issues;
    vc.history = !fav;
    vc.scopeName = !fav ? @"Lịch sử · ảnh chép ngay sau chữ (≤ 3 phút)"
                        : (cur ? [@"📁 " stringByAppendingString:MVChildName(cur.name)] : @"tất cả thư mục Yêu thích");
    __weak typeof(self) ws = self;
    vc.onMerge = ^(NSArray *chosen, BOOL autoSort) {
        __strong typeof(ws) s = ws;
        if (!s) return;
        NSUInteger moved = 0;
        NSUInteger n = [s _compactApplyMerge:chosen autoSort:autoSort moved:&moved];
        [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
        [s _reload];
        NSString *m = [NSString stringWithFormat:@"Đã gộp %lu tin chữ + ảnh. Tin ảnh cũ nằm trong Thùng rác 7 ngày.", (unsigned long)n];
        if (moved) m = [m stringByAppendingFormat:@"\nĐã xếp %lu tin vào thư mục hợp nhất.", (unsigned long)moved];
        MVAlertSimple(s, @"Đã gộp", m);
    };
    vc.onIssue = ^(NSDictionary *d) {
        __strong typeof(ws) s = ws;
        [s _goToFolder:[[MVStore shared] folderWithID:d[@"folder"]] uid:d[@"uid"]];
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    [self presentViewController:nav animated:YES completion:nil];
}

#pragma mark - Chọn chữ / ảnh = tick vào nhóm Gom · Gộp · Dán · Chia sẻ

// role: 1 phần chữ · 2 phần ảnh (để Gộp biết tin nào nhận, tin nào cho ảnh, kể cả "cả bộ tin")
- (void)_compactGather:(MVItem *)item on:(BOOL)on role:(NSInteger)role {
    if (!item.uid || !_gatherUIDs) return;
    if (!_gatherRole) _gatherRole = [NSMutableDictionary dictionary];
    BOOL has = [_gatherUIDs containsObject:item.uid];
    if (on && !has) [_gatherUIDs addObject:item.uid];
    else if (!on && has) [_gatherUIDs removeObject:item.uid];
    if (on && role) _gatherRole[item.uid] = @(role); else if (!on) [_gatherRole removeObjectForKey:item.uid];
    [self _updateGatherBar];
}

// chạm phần chữ: dán luôn (như chạm tin kiểu cũ: mẫu {ô}, script khi dán…)
- (void)_compactPasteRowAt:(NSIndexPath *)ip {
    if (ip.row >= (NSInteger)_data.count) return;
    MVItem *picked = _data[ip.row];
    if (picked.templateFields.count) {
        __weak typeof(self) ws = self;
        [self _fillTemplate:picked completion:^(NSString *filled) { [ws _usePicked:picked text:filled]; }];
        return;
    }
    [self _usePicked:picked text:nil];
}

- (void)_compactSelectText:(MVItem *)text key:(NSString *)key on:(BOOL)on cell:(UITableViewCell *)cell {
    [[UISelectionFeedbackGenerator new] selectionChanged];
    NSInteger cur = [_photoMode[key] integerValue];
    [self _compactSetMode:(on ? 3 : (cur == 3 ? 0 : cur)) forKey:key photos:nil];
    [self _compactGather:text on:on role:1];
    [self _compactReloadCell:cell];
}

@end
