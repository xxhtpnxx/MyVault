// Giao diện gọn: thư mục trên thanh tiêu đề (chạm = mở cây thư mục), tab + tìm kiếm 1 hàng,
// 3 thư mục ⭐ hay dùng + thư mục con 1 hàng, thẻ tin gọn chọn riêng ảnh. Màu theo "Màu riêng".
#import "MVPanelController+Private.h"
#import "MVCompactCard.h"

@implementation MVPanelController (Compact)

#pragma mark - Kiểu nút

- (void)_compactStyleTile:(UIButton *)b color:(UIColor *)c filled:(BOOL)filled {
    b.layer.cornerRadius = 10;
    b.layer.cornerCurve = kCACornerCurveContinuous;
    b.layer.borderWidth = 2;
    b.layer.borderColor = (filled ? [UIColor colorWithWhite:1 alpha:0.85] : c).CGColor;
    b.backgroundColor = filled ? c : MVDeep(c);
    b.tintColor = filled ? UIColor.whiteColor : c;
    [b setTitleColor:(filled ? UIColor.whiteColor : c) forState:UIControlStateNormal];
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
    [b.heightAnchor constraintEqualToConstant:36].active = YES;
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
    UIFont *small = [UIFont systemFontOfSize:11 weight:UIFontWeightHeavy], *big = [UIFont systemFontOfSize:14 weight:UIFontWeightBold],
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
    [_folderBtn setImage:MVFolderGlyph(acc, 13) forState:UIControlStateNormal];
    _folderBtn.layer.borderColor = MVColorBtnFolder.CGColor;
    _folderBtn.backgroundColor = gSidebarHidden ? MVDeep(MVColorBtnFolder) : MVDeep(acc);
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

- (void)_compactSearchMode:(BOOL)on {
    if (!gMVCompactUI) return;
    _tabBar.hidden = on;
    _pinsScroll.hidden = on;
    _titleRow.hidden = !on;
}

- (void)_compactStyleTabs {
    UIColor *acc = MVColorAccent, *accText = MVColorAccentText, *sub = MVColorSubText;
    NSInteger cur = [self _inKho] ? 2 : ([self _isFavorites] ? 1 : 0);
    NSArray *titles = @[@"Lịch sử", @"★ Thích", @"Kho"];
    for (UIButton *b in _tabButtons) {
        BOOL on = b.tag == cur;
        [b setTitle:titles[b.tag] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:12 weight:(on ? UIFontWeightHeavy : UIFontWeightSemibold)];
        b.backgroundColor = on ? acc : UIColor.clearColor;
        b.layer.cornerRadius = 8;
        b.layer.cornerCurve = kCACornerCurveContinuous;
        b.layer.borderWidth = on ? 1.5 : 0;
        b.layer.borderColor = UIColor.whiteColor.CGColor;
        b.tintColor = on ? accText : sub;
        [b setTitleColor:(on ? accText : sub) forState:UIControlStateNormal];
        b.alpha = 1;
    }
    _tabBar.backgroundColor = MVColorField;
}

#pragma mark - Hàng thư mục hay dùng + thư mục con

- (UIScrollView *)_compactPinsRow {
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
        [sv.heightAnchor constraintEqualToConstant:38],
        [st.leadingAnchor constraintEqualToAnchor:sv.contentLayoutGuide.leadingAnchor constant:2],
        [st.trailingAnchor constraintEqualToAnchor:sv.contentLayoutGuide.trailingAnchor constant:-2],
        [st.topAnchor constraintEqualToAnchor:sv.contentLayoutGuide.topAnchor],
        [st.bottomAnchor constraintEqualToAnchor:sv.contentLayoutGuide.bottomAnchor],
        [st.heightAnchor constraintEqualToAnchor:sv.frameLayoutGuide.heightAnchor],
    ]];
    _pinsScroll = sv;
    _pinsStack = st;
    return sv;
}

- (UIButton *)_compactChip:(NSString *)title count:(NSInteger)n color:(UIColor *)c filled:(BOOL)filled outline:(BOOL)outline folder:(MVFolder *)f {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    NSMutableAttributedString *t = [[NSMutableAttributedString alloc] initWithString:title attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:12 weight:UIFontWeightHeavy],
        NSForegroundColorAttributeName: filled ? MVColorAccentText : c }];
    if (n > 0) [t appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@" %ld", (long)n] attributes:@{
        NSFontAttributeName: [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightSemibold],
        NSForegroundColorAttributeName: [(filled ? MVColorAccentText : c) colorWithAlphaComponent:0.7] }]];
    [b setAttributedTitle:t forState:UIControlStateNormal];
    [b setImage:MVFolderGlyph(filled ? MVColorAccentText : c, 10) forState:UIControlStateNormal];
    b.titleEdgeInsets = UIEdgeInsetsMake(0, 4, 0, -4);
    b.contentEdgeInsets = UIEdgeInsetsMake(0, 8, 0, 12);
    b.layer.cornerRadius = 9;
    b.layer.cornerCurve = kCACornerCurveContinuous;
    b.layer.borderWidth = filled ? 1.5 : (outline ? 1.5 : 0);
    b.layer.borderColor = (filled ? UIColor.whiteColor : c).CGColor;
    b.backgroundColor = filled ? MVColorAccent : (outline ? MVDeep(c) : MVColorField);
    b.translatesAutoresizingMaskIntoConstraints = NO;
    [b.heightAnchor constraintEqualToConstant:30].active = YES;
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
    [self _compactUpdateFolderButton];
    [self _compactStyleTabs];
    if (!_pinsStack) return;
    for (UIView *v in _pinsStack.arrangedSubviews) { [_pinsStack removeArrangedSubview:v]; [v removeFromSuperview]; }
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
    for (NSUInteger k = 0; k < pins.count; k++) {
        MVFolder *f = pins[k];
        BOOL on = cur && (cur == f || [cur.parentID isEqualToString:f.uid]);
        UIButton *b = [self _compactChip:MVShortName(f.name) count:0 color:MVColorPin(k) filled:NO outline:YES folder:f];
        if (on) { b.layer.borderWidth = 2.5; b.backgroundColor = [MVColorPin(k) colorWithAlphaComponent:0.28]; }
        [_pinsStack addArrangedSubview:b];
    }

    // thư mục con của nhóm đang mở
    MVFolder *group = cur.parentID ? [store folderWithID:cur.parentID] : ([store childrenOfFolder:cur].count ? cur : nil);
    NSArray *kids = group && group != kho ? [store childrenOfFolder:group] : @[];
    if (kids.count && pins.count) {
        UIView *bar = [UIView new];
        bar.backgroundColor = [UIColor colorWithWhite:1 alpha:0.16];
        bar.translatesAutoresizingMaskIntoConstraints = NO;
        [bar.widthAnchor constraintEqualToConstant:1].active = YES;
        [bar.heightAnchor constraintEqualToConstant:18].active = YES;
        [_pinsStack addArrangedSubview:bar];
    }
    UIButton *selected = nil;
    for (MVFolder *f in kids) {
        BOOL on = cur == f;
        NSInteger n = [self _folderNeedsPIN:f] ? 0 : [store countInFolder:f];
        UIButton *b = [self _compactChip:MVChildName(f.name) count:n color:MVColorText filled:on outline:NO folder:f];
        if (on) selected = b;
        [_pinsStack addArrangedSubview:b];
    }
    _pinsScroll.hidden = _searchMode || (pins.count == 0 && kids.count == 0);
    if (selected) {
        [_pinsScroll layoutIfNeeded];
        CGRect r = [_pinsScroll convertRect:selected.bounds fromView:selected];
        [_pinsScroll scrollRectToVisible:CGRectInset(r, -40, 0) animated:NO];
    }
}

#pragma mark - Thẻ tin gọn

- (UIMenu *)_compactMenuForCell:(UITableViewCell *)cell {
    NSIndexPath *ip = cell ? [_list indexPathForCell:cell] : nil;
    if (!ip) return nil;
    UIContextMenuConfiguration *cfg = [self tableView:_list contextMenuConfigurationForRowAtIndexPath:ip point:CGPointZero];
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
            if (store.isClient) [UIPasteboard generalPasteboard].string = text.text;
            else [store copyItemToPasteboard:MVTextOnly(text) text:nil];
            [self _closePasting:NO];
            break;
        }
        case MVCompactActionShare: {                       // Sao chép, bảng vẫn mở
            if (store.isClient) [UIPasteboard generalPasteboard].string = text.text;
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
        case MVCompactActionPickOrDelete: {                // Chia sẻ phần chữ
            UIActivityViewController *sh = [[UIActivityViewController alloc] initWithActivityItems:@[ text.text ] applicationActivities:nil];
            sh.popoverPresentationController.sourceView = src ?: self.view;
            sh.popoverPresentationController.sourceRect = src ? src.bounds : CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
            [self presentViewController:sh animated:YES completion:nil];
            break;
        }
    }
}

- (UITableViewCell *)_compactCellFor:(UITableView *)tv at:(NSIndexPath *)ip {
    MVCompactCard *c = [tv dequeueReusableCellWithIdentifier:@"compact" forIndexPath:ip];
    MVItem *i = _data[ip.row];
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
    c.onThumb = ^{
        __strong typeof(ws) s = ws;
        if (!s) return;
        if (!n) {                                          // tin chữ: chạm ảnh = chạm tin
            NSIndexPath *now = [s->_list indexPathForCell:wc];
            if (now) [s tableView:s->_list didSelectRowAtIndexPath:now];
            return;
        }
        [[UISelectionFeedbackGenerator new] selectionChanged];
        [s _compactSetMode:(mode == 1 ? 0 : 1) forKey:key photos:photos];
        [s _compactReloadCell:wc];
    };
    c.onTextTick = ^{
        __strong typeof(ws) s = ws;
        if (!s || !text.text.length) return;
        [[UISelectionFeedbackGenerator new] selectionChanged];
        [s _compactSetMode:(mode == 3 ? 0 : 3) forKey:key photos:nil];
        [s _compactReloadCell:wc];
    };
    c.onCount = ^{
        __strong typeof(ws) s = ws;
        if (!s || !n) return;
        [[UISelectionFeedbackGenerator new] selectionChanged];
        [s _compactSetMode:(mode == 2 ? 0 : 2) forKey:key photos:photos];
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
            case MVCompactActionStamp:
                [MVWatermarkController presentForItem:photos from:s];
                break;
            case MVCompactActionPickOrDelete:
                if (mode == 2) [s _compactDeletePhotos:photos indexes:use key:key];
                else { [s _compactSetMode:2 forKey:key photos:photos]; [s _compactReloadCell:wc]; }
                break;
        }
    };
    c.onShare = (i.imageCount || i.text.length) ? ^(UIView *src) { [ws _shareItem:i fromView:src]; } : nil;
    c.moreMenu = ^UIMenu *{ return [ws _compactMenuForCell:wc]; };
    if (mode == 0 && [self _showsGatherChecks] && !i.isBundle) {
        NSUInteger k = [_gatherUIDs indexOfObject:i.uid];
        [c setCheckState:(k == NSNotFound ? 1 : 2) order:(k == NSNotFound ? 0 : (NSInteger)k + 1)];
        c.onCheck = ^{                                     // tick cả cặp chữ + ảnh
            __strong typeof(ws) s = ws;
            if (!s) return;
            [s _toggleGather:i];
            if (p && [s->_gatherUIDs containsObject:i.uid] != [s->_gatherUIDs containsObject:p.uid]) [s _toggleGather:p];
        };
    } else {
        [c setCheckState:0 order:0];
        c.onCheck = nil;
    }
    return c;
}

#pragma mark - Chạm chỗ trống trong bảng để đóng

- (void)_compactInstallTapToClose {
    UITapGestureRecognizer *t = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_compactEmptyTap:)];
    t.cancelsTouchesInView = NO;
    t.delegate = (id<UIGestureRecognizerDelegate>)self;
    [self.view addGestureRecognizer:t];
}

// chỉ nền trống: phần dưới tin cuối và lề bảng. Không phải nút, ô tìm, hàng thư mục, thẻ tin, cột thư mục, thanh chọn
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g shouldReceiveTouch:(UITouch *)touch {
    if (!gMVCompactUI) return NO;
    UIView *v = touch.view;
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

@end
