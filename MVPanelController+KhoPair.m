// Kho hàng, ghép cặp tin chữ + ảnh, gom kho, thống kê / sổ khách
#import "MVPanelController+Private.h"
#import "MVDuyet.h"

// Chọn những thư mục được ghép cặp tự động
@interface MVPairFolderPicker : UITableViewController
@property (nonatomic) BOOL all;
@property (nonatomic, strong) NSMutableSet<NSString *> *picked;
@property (nonatomic, copy) void (^onDone)(BOOL all, NSSet<NSString *> *picked);
@end

@implementation MVPairFolderPicker {
    NSArray<MVFolder *> *_rows;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Thư mục ghép cặp";
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.navigationController.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    MVStore *store = [MVStore shared];
    NSMutableArray *rows = [NSMutableArray array];
    for (MVFolder *f in [store childrenOfFolder:nil]) {
        [rows addObject:f];
        [rows addObjectsFromArray:[store childrenOfFolder:f]];
    }
    _rows = rows;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(_done)];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(_cancel)];
}
- (void)_done { if (self.onDone) self.onDone(self.all, self.picked); [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)_cancel { [self dismissViewControllerAnimated:YES completion:nil]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return s == 0 ? 1 : (NSInteger)_rows.count; }
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return s == 0 ? @"Tắt \"Tất cả thư mục\" rồi tick những thư mục muốn ghép cặp chữ + ảnh. Chọn nhóm = chọn cả thư mục con." : nil;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"f"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"f"];
    if (ip.section == 0) {
        c.textLabel.text = @"🗂 Tất cả thư mục";
        c.textLabel.textColor = UIColor.labelColor;
        c.indentationLevel = 0;
        c.accessoryType = self.all ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        return c;
    }
    MVFolder *f = _rows[ip.row];
    BOOL child = f.parentID != nil;
    BOOL group = !child && [[MVStore shared] childrenOfFolder:f].count > 0;
    c.textLabel.text = [NSString stringWithFormat:@"%@📁 %@", group ? @"▾ " : @"", child ? MVStripFolderPrefix(f.name) : f.name];
    c.indentationLevel = child ? 2 : 0;
    BOOL on = self.all || [self.picked containsObject:f.uid];
    c.accessoryType = on ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    c.textLabel.textColor = self.all ? UIColor.tertiaryLabelColor : UIColor.labelColor;
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0) { self.all = !self.all; [tv reloadData]; return; }
    if (self.all) return;
    MVFolder *f = _rows[ip.row];
    BOOL on = ![self.picked containsObject:f.uid];
    NSMutableArray *ids = [NSMutableArray arrayWithObject:f.uid];
    for (MVFolder *ch in [[MVStore shared] childrenOfFolder:f]) [ids addObject:ch.uid];
    for (NSString *u in ids) { if (on) [self.picked addObject:u]; else [self.picked removeObject:u]; }
    [tv reloadData];
}
@end

@implementation MVPanelController (KhoPair)

#pragma mark - Kho hàng (chế độ riêng)

// vị trí cuộn của từng tab (Lịch sử / Thích theo thư mục / Kho): đổi tab rồi quay lại vẫn đúng chỗ cũ
static NSMutableDictionary<NSString *, NSValue *> *gTabScroll;
- (NSString *)_tabScrollKey {
    if (![self _isFavorites]) return @"h";
    return [NSString stringWithFormat:@"%@:%@", [self _inKho] ? @"k" : @"f", gLastFolderID ?: @"*"];
}

- (void)_tabTapped:(UIButton *)b {
    NSInteger t = b.tag;
    BOOL wasKho = [self _inKho];
    // đầu bảng 2 hàng (không còn nút tên thư mục): bấm lại "★ Thích" đang chọn = mở cây thư mục
    if (gMVCompactUI && gMVHeader2 && t == 1 && [self _isFavorites] && !wasKho) { [self _compactToggleDropdown]; return; }
    if (!gTabScroll) gTabScroll = [NSMutableDictionary dictionary];
    gTabScroll[[self _tabScrollKey]] = [NSValue valueWithCGPoint:_list.contentOffset];
    if (t == 2) {
        MVFolder *k = [self _khoFolder] ?: [[MVStore shared] addFolderNamed:@"KHO HÀNG"];
        _segment.selectedSegmentIndex = kTabFavorites;
        gLastFolderID = k.uid;
    } else {
        _segment.selectedSegmentIndex = t == 0 ? kTabHistory : kTabFavorites;
        if (t == 1 && wasKho) gLastFolderID = nil;
    }
    [_khoExpanded removeAllObjects];
    _list.dragInteractionEnabled = YES;
    [self _applyMode];
    [self _updateTabButtons];
    NSValue *saved = gTabScroll[[self _tabScrollKey]];
    if (t == 0) {                                   // Lịch sử: luôn lên tin mới nhất
        __weak typeof(self) ws = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [ws _compactScrollTop:NO]; });
    } else if (saved) {
        __weak typeof(self) ws = self;
        void (^restore)(void) = ^{
            typeof(self) s = ws;
            if (!s) return;
            UITableView *tv = s->_list;
            [tv layoutIfNeeded];
            CGFloat maxY = MAX(-tv.adjustedContentInset.top, tv.contentSize.height - tv.bounds.size.height + tv.adjustedContentInset.bottom);
            CGPoint p = saved.CGPointValue;
            p.y = MIN(MAX(p.y, -tv.adjustedContentInset.top), maxY);
            [tv setContentOffset:p animated:NO];
        };
        dispatch_async(dispatch_get_main_queue(), restore);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), restore);   // sau khi ảnh / chiều cao ô ổn định
    }
}

- (void)_updateTabButtons {
    if (gMVCompactUI) { [self _compactStyleTabs]; return; }
    NSInteger cur = [self _inKho] ? 2 : ([self _isFavorites] ? 1 : 0);
    MVTint tints[3] = { kTintBlue, kTintTeal, kTintGold };
    for (UIButton *b in _tabButtons) {
        BOOL on = b.tag == cur;
        MVStyleTile(b, on ? tints[b.tag] : kTintChipOff, 5);
        b.layer.borderWidth = on ? 1.5 : 1;
        b.alpha = on ? 1 : 0.8;
    }
}

- (NSUInteger)_photoCount:(NSArray<MVItem *> *)items {
    NSUInteger n = 0;
    for (MVItem *i in items) n += i.imageCount;
    return n;
}

- (MVFolder *)_khoFolder {
    for (MVFolder *f in [[MVStore shared] childrenOfFolder:nil]) {
        NSString *n = MVFold(f.name);
        if ([n containsString:@"kho hang"]) return f;
    }
    return nil;
}

- (NSSet<NSString *> *)_khoIDs {
    MVFolder *k = [self _khoFolder];
    if (!k) return [NSSet set];
    NSMutableSet *s = [NSMutableSet setWithObject:k.uid];
    for (MVFolder *c in [[MVStore shared] childrenOfFolder:k]) [s addObject:c.uid];
    return s;
}

- (BOOL)_inKho {
    if (![self _isFavorites] || !gLastFolderID) return NO;
    return [[self _khoIDs] containsObject:gLastFolderID];
}

// Ảnh của 1 căn: ảnh trong chính tin (cả bộ) + các tin ảnh nằm ngay sau nó trong thư mục
- (NSArray<MVItem *> *)_khoPhotosFor:(MVItem *)item {
    NSMutableArray *out = [NSMutableArray array];
    if (item.imageCount) [out addObject:item];
    NSMutableArray<MVItem *> *L = [NSMutableArray array];
    for (MVItem *i in [MVStore shared].items) if ([i.folderID isEqualToString:item.folderID]) [L addObject:i];
    [L sortUsingComparator:^NSComparisonResult(MVItem *a, MVItem *b) { return MVCompareFavOrder(a, b); }];
    NSUInteger k = [L indexOfObject:item];
    if (k == NSNotFound) return out;
    for (NSUInteger j = k + 1; j < L.count && L[j].type == MVItemTypeImage; j++) [out addObject:L[j]];
    return out;
}

- (void)_khoLongPress:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan || ![self _inKho]) return;
    NSIndexPath *ip = [_list indexPathForRowAtPoint:[g locationInView:_list]];
    if (!ip || ip.row >= (NSInteger)_data.count) return;
    NSString *uid = _data[ip.row].uid;
    if (!_khoExpanded) _khoExpanded = [NSMutableSet set];
    if ([_khoExpanded containsObject:uid]) [_khoExpanded removeObject:uid]; else [_khoExpanded addObject:uid];
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [_list reloadRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationAutomatic];
}

- (void)_showKhoOwners {
    MVKhoOwnersController *o = [[MVKhoOwnersController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    NSMutableArray *items = [NSMutableArray array];
    NSSet *ids = [self _khoIDs];
    for (MVItem *i in [MVStore shared].items) if (i.folderID && [ids containsObject:i.folderID] && i.type != MVItemTypeImage) [items addObject:i];
    o.khoItems = items;
    __weak typeof(self) ws = self;
    o.onShowItemsOfPhone = ^(NSString *phone) {
        __strong typeof(ws) s = ws; if (!s) return;
        gLastFolderID = [s _khoFolder].uid;
        if (!s->_searchMode) [s _setSearchMode:YES];
        [s _setQuery:phone.length > 6 ? [phone substringFromIndex:phone.length - 6] : phone];
    };
    [self.navigationController pushViewController:o animated:YES];
}

- (void)_pickPairFolders {
    MVPairFolderPicker *p = [[MVPairFolderPicker alloc] initWithStyle:UITableViewStyleInsetGrouped];
    p.all = gPairAll;
    p.picked = [NSMutableSet setWithSet:gPairFolders ?: [NSSet set]];
    __weak typeof(self) ws = self;
    p.onDone = ^(BOOL all, NSSet<NSString *> *picked) {
        gPairAll = all; gPairFolders = [picked copy];
        [[MVStore shared] setSharedPref:@"pairAllFolders" value:@(all)];
        [[MVStore shared] setSharedPref:@"pairFolders" value:picked.allObjects ?: @[]];
        [ws _reloadListOnly];
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:p];
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [self presentViewController:nav animated:YES completion:nil];
}

// Quét mọi thư mục (theo thứ tự trong thư mục, cũ → mới): chữ ngay trước ảnh = 1 cặp.
// Báo lệch: ảnh đứng đầu thư mục, 2 tin chữ liền nhau, 2 ảnh liền nhau.
- (void)_scanPairs:(NSMutableDictionary<NSString *, NSString *> *)pairs issues:(NSMutableArray<NSDictionary *> *)issues bad:(NSMutableSet<NSString *> *)bad {
    NSMutableDictionary<NSString *, NSMutableArray<MVItem *> *> *byFolder = [NSMutableDictionary dictionary];
    for (MVItem *i in [MVStore shared].items) {
        if (!i.folderID) continue;
        NSMutableArray *a = byFolder[i.folderID];
        if (!a) byFolder[i.folderID] = a = [NSMutableArray array];
        [a addObject:i];
    }
    NSArray *folderOrder = [MVStore shared].folders;
    NSSet *khoIDs = [self _khoIDs];
    for (MVFolder *f in folderOrder) {
        if (!gPairAll && ![gPairFolders containsObject:f.uid]) continue;   // thư mục không chọn ghép cặp
        if ([khoIDs containsObject:f.uid]) continue;                        // kho hàng: không ghép / báo lệch
        NSArray<MVItem *> *L = [byFolder[f.uid] sortedArrayUsingComparator:^NSComparisonResult(MVItem *a, MVItem *b) { return MVCompareFavOrder(a, b); }];
        NSInteger n = (NSInteger)L.count;
        if (!n) continue;
        // 't' chữ, 'i' ảnh, 'b' cả bộ (chữ có sẵn ảnh) — 'b' đứng riêng, không tính lệch
        char (^kind)(MVItem *) = ^char(MVItem *i) { return i.type == MVItemTypeImage ? 'i' : (i.isBundle ? 'b' : 't'); };
        for (NSInteger k = 0; k < n; ) {
            if (k + 1 < n && kind(L[k]) == 't' && kind(L[k + 1]) == 'i') {
                pairs[L[k].uid] = L[k + 1].uid; pairs[L[k + 1].uid] = L[k].uid;
                k += 2;
            } else k += 1;
        }
        void (^report)(NSInteger, NSInteger, NSString *) = ^(NSInteger a, NSInteger b, NSString *what) {
            NSString *desc = b > a ? [NSString stringWithFormat:@"tin %ld–%ld: %@", (long)a + 1, (long)b + 1, what]
                                   : [NSString stringWithFormat:@"tin %ld: %@", (long)a + 1, what];
            [issues addObject:@{ @"folder": f.uid, @"uid": L[a].uid, @"desc": desc }];
            [bad addObject:L[a].uid]; [bad addObject:L[b].uid];
        };
        if (kind(L[0]) == 'i') report(0, 0, @"ảnh đứng đầu, chưa có chữ");
        for (NSInteger k = 0; k + 1 < n; k++) {
            char a = kind(L[k]), b = kind(L[k + 1]);
            if (a == 't' && b == 't') report(k, k + 1, @"2 tin chữ liền nhau");
            else if (a == 'i' && b == 'i') report(k, k + 1, @"2 ảnh liền nhau");
        }
    }
}

- (void)_refreshPairs {
    if (![self _isFavorites] || !gAutoPair) { _pairOf = nil; _issueUIDs = nil; return; }
    NSMutableDictionary *p = [NSMutableDictionary dictionary];
    NSMutableSet *bad = [NSMutableSet set];
    [self _scanPairs:p issues:[NSMutableArray array] bad:bad];
    _pairOf = p; _issueUIDs = bad;
}

// Kết quả tìm / lọc: có chữ thì kéo theo ảnh của nó (và ngược lại), trong cùng phạm vi
- (NSArray<MVItem *> *)_withPartners:(NSArray<MVItem *> *)data scope:(NSArray<MVItem *> *)scope {
    if (!_pairOf.count) return data;
    NSMutableSet<NSString *> *inScope = [NSMutableSet setWithCapacity:scope.count];
    for (MVItem *i in scope) [inScope addObject:i.uid];
    NSMutableOrderedSet<MVItem *> *out = [NSMutableOrderedSet orderedSetWithArray:data];
    MVStore *store = [MVStore shared];
    for (MVItem *i in data) {
        NSString *pu = _pairOf[i.uid];
        if (!pu || ![inScope containsObject:pu]) continue;
        MVItem *p = [store itemWithUID:pu];
        if (p) [out addObject:p];
    }
    if (out.count == data.count) return data;
    return [out.array sortedArrayUsingComparator:^NSComparisonResult(MVItem *a, MVItem *b) { return MVCompareFavOrder(b, a); }];
}

// ---- Kiểu thẻ (Thẻ ngang / Gọn / Ảnh lớn): cặp chữ + ảnh gộp thành một thẻ ----
- (NSInteger)_cardStyle { return [self _inKho] ? 0 : [MVCardCell styleForFavorites:[self _isFavorites]]; }
// mục kia của cặp (nằm ngay cạnh, một chữ một ảnh), nil nếu không có
- (MVItem *)_cardPartnerAt:(NSInteger)row {
    NSInteger st = [self _pairStateAt:row];
    NSInteger k = st == 1 ? row + 1 : st == 2 ? row - 1 : -1;
    if (k < 0 || k >= (NSInteger)_data.count) return nil;
    MVItem *a = _data[row], *b = _data[k];
    if ((a.type == MVItemTypeImage) == (b.type == MVItemTypeImage)) return nil;
    return b;
}
- (BOOL)_cardHidesRow:(NSInteger)row {
    if (row >= (NSInteger)_data.count || ![self _cardStyle]) return NO;
    return _data[row].type == MVItemTypeImage && [self _cardPartnerAt:row] != nil;
}
// Chiều cao thật của từng tin (nhớ lúc hiện lên): ước lượng đúng → thanh cuộn không nhảy, cuộn nhanh không khựng
NSMutableDictionary<NSString *, NSNumber *> *gMVRowH;
- (CGFloat)tableView:(UITableView *)tv estimatedHeightForRowAtIndexPath:(NSIndexPath *)ip {
    if (tv != _list) return tv.estimatedRowHeight > 0 ? tv.estimatedRowHeight : 44;
    if ([self _cardHidesRow:ip.row]) return 0;
    NSNumber *h = ip.row < (NSInteger)_data.count ? gMVRowH[_data[ip.row].uid] : nil;
    return h ? h.doubleValue : (tv.estimatedRowHeight > 0 ? tv.estimatedRowHeight : 90);
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    if (tv == _list && [self _cardHidesRow:ip.row]) return 0;
    return tv.rowHeight;
}

- (NSInteger)_pairStateAt:(NSInteger)row {
    MVItem *i = _data[row];
    NSString *pu = _pairOf[i.uid];
    if (pu) {
        if (row > 0 && [_data[row - 1].uid isEqualToString:pu]) return 2;
        if (row + 1 < (NSInteger)_data.count && [_data[row + 1].uid isEqualToString:pu]) return 1;
    }
    return [_issueUIDs containsObject:i.uid] ? 3 : 0;
}

// ▲▼: cặp đi cùng nhau, tin lẻ nhảy qua cả cặp (không tách cặp)
- (NSRange)_unitAt:(NSInteger)k {
    NSInteger s = [self _pairStateAt:k];
    if (s == 1) return NSMakeRange(k, 2);
    if (s == 2) return NSMakeRange(k - 1, 2);
    return NSMakeRange(k, 1);
}

- (NSInteger)_rowOfUID:(NSString *)uid {
    for (NSInteger r = 0; r < (NSInteger)_data.count; r++) if ([_data[r].uid isEqualToString:uid]) return r;
    return NSNotFound;
}

- (void)_moveUnitAt:(NSInteger)k dir:(NSInteger)dir {
    NSRange u = [self _unitAt:k];
    NSInteger count = (NSInteger)_data.count;
    if (dir < 0) {
        if (u.location == 0) return;
        NSRange v = [self _unitAt:(NSInteger)u.location - 1];
        NSString *lastU = _data[NSMaxRange(u) - 1].uid;
        NSMutableArray *vids = [NSMutableArray array];
        for (NSUInteger r = v.location; r < NSMaxRange(v); r++) [vids addObject:_data[r].uid];
        for (NSString *vid in vids.reverseObjectEnumerator) {          // đưa khối phía trên xuống dưới khối đang chuyển
            NSInteger from = [self _rowOfUID:vid], at = [self _rowOfUID:lastU];
            if (from == NSNotFound || at == NSNotFound) return;
            [self _moveListItemFrom:from to:at];
        }
    } else {
        if ((NSInteger)NSMaxRange(u) >= count) return;
        NSRange v = [self _unitAt:(NSInteger)NSMaxRange(u)];
        NSString *firstU = _data[u.location].uid;
        NSMutableArray *vids = [NSMutableArray array];
        for (NSUInteger r = v.location; r < NSMaxRange(v); r++) [vids addObject:_data[r].uid];
        for (NSString *vid in vids) {                                    // đưa khối phía dưới lên trên
            NSInteger from = [self _rowOfUID:vid], at = [self _rowOfUID:firstU];
            if (from == NSNotFound || at == NSNotFound) return;
            [self _moveListItemFrom:from to:at];
        }
    }
}

// Tin có hoa hồng (HH 50, 50%, HH 1/2, HH 3tr, HH100%, H1/4…) = tin kho hàng
static BOOL MVLooksLikeKho(NSString *text) {
    if (!text.length) return NO;
    static NSArray<NSRegularExpression *> *res;
    if (!res) {
        NSMutableArray *a = [NSMutableArray array];
        for (NSString *p in @[ @"(^|[^a-z0-9])hh\\s*[:\\-=]?\\s*\\d",                       // hh 50, hh2, hh 1/2, hh100%, hh 3tr
                               @"(^|[^a-z0-9])hoa\\s*hong\\s*[:\\-=]?\\s*\\d",              // hoa hồng 50%
                               @"(^|[^a-z0-9])h\\s*\\d+\\s*/\\s*\\d",                        // h1/4, h 1/3
                               @"(^|[^0-9])(50|100)\\s*%" ])                                // 50%, 100%
            [a addObject:[NSRegularExpression regularExpressionWithPattern:p options:NSRegularExpressionAnchorsMatchLines error:nil]];
        res = a;
    }
    NSString *f = MVFold(text);
    for (NSRegularExpression *re in res) if ([re firstMatchInString:f options:0 range:NSMakeRange(0, f.length)]) return YES;
    return NO;
}

- (void)_autoGomKho {
    MVStore *store = [MVStore shared];
    NSMutableArray<MVItem *> *hits = [NSMutableArray array];
    for (MVItem *i in store.items) {
        if (i.isFavorite || i.type == MVItemTypeImage) continue;
        if (MVLooksLikeKho(i.text)) [hits addObject:i];
    }
    if (!hits.count) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"📦 Auto gom Kho hàng" message:@"Không có tin nào trong Lịch sử có hoa hồng (HH 50, 50%, HH 1/2, HH 3tr, H1/4…)." preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    NSMutableString *msg = [NSMutableString stringWithFormat:@"Tìm thấy %lu tin có hoa hồng. Gom vào KHO HÀNG (kèm tin ảnh ngay sau)?\n", (unsigned long)hits.count];
    for (MVItem *i in [hits subarrayWithRange:NSMakeRange(0, MIN(hits.count, (NSUInteger)6))]) {
        NSString *t = [[i.text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] firstObject] ?: @"";
        if (t.length > 46) t = [[t substringToIndex:44] stringByAppendingString:@"…"];
        [msg appendFormat:@"\n• %@", t];
    }
    if (hits.count > 6) [msg appendFormat:@"\n… và %lu tin nữa", (unsigned long)(hits.count - 6)];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"📦 Auto gom Kho hàng" message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) ws = self;
    [a addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"Gom %lu tin", (unsigned long)hits.count] style:UIAlertActionStyleDefault handler:^(id _) {
        __strong typeof(ws) s = ws; if (!s) return;
        MVFolder *kho = [s _khoFolder] ?: [store addFolderNamed:@"KHO HÀNG"];
        if (!kho) return;
        NSUInteger n = 0;
        for (MVItem *i in hits) if (!i.isFavorite) n += [MVAutoSort moveItem:i toFolder:kho].count;
        [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
        [s _reload];
        UIAlertController *ok = [UIAlertController alertControllerWithTitle:nil message:[NSString stringWithFormat:@"✅ Đã gom %lu tin vào %@", (unsigned long)n, kho.name] preferredStyle:UIAlertControllerStyleAlert];
        [s presentViewController:ok animated:YES completion:^{
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [ok dismissViewControllerAnimated:YES completion:nil]; });
        }];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_showStats {
    [self.navigationController pushViewController:[MVStatsController new] animated:YES];
}

- (void)_showKhach {
    [self.navigationController pushViewController:[MVKhachController new] animated:YES];
}

- (void)_showDuyet {
    [self.navigationController pushViewController:[MVDuyetController new] animated:YES];
}

- (void)_showAutoSort {
    [self.navigationController pushViewController:[MVAutoSortController new] animated:YES];
}

- (void)_showPairReport {
    NSMutableArray<NSDictionary *> *issues = [NSMutableArray array];
    [self _scanPairs:[NSMutableDictionary dictionary] issues:issues bad:[NSMutableSet set]];
    MVStore *store = [MVStore shared];
    NSMutableOrderedSet *badFolders = [NSMutableOrderedSet orderedSet];
    for (NSDictionary *d in issues) [badFolders addObject:d[@"folder"]];
    NSString *scopeNote = gPairAll ? @"Áp dụng: tất cả thư mục" : [NSString stringWithFormat:@"Áp dụng: %lu thư mục đã chọn", (unsigned long)gPairFolders.count];
    NSString *msg = !gAutoPair ? @"Đang tắt. Bật lên để tin chữ và ảnh đi liền nhau thành cặp (tìm, tick, ▲▼ cả cặp)."
                  : issues.count ? [NSString stringWithFormat:@"⚠ %lu chỗ lệch ở %lu thư mục — chọn để tới chỗ cần sửa (dùng ▲▼ hoặc chuyển tin)", (unsigned long)issues.count, (unsigned long)badFolders.count]
                  : @"✓ Tất cả thư mục đã đúng cặp chữ – ảnh";
    if (gAutoPair) msg = [NSString stringWithFormat:@"%@\n%@", scopeNote, msg];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"🔗 Ghép cặp tin + ảnh" message:msg preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) ws = self;
    if (gAutoPair) {
        NSUInteger shown = 0;
        for (NSDictionary *d in issues) {
            if (++shown > 20) break;
            MVFolder *f = [store folderWithID:d[@"folder"]];
            NSString *t = [NSString stringWithFormat:@"📁 %@ · %@", MVStripFolderPrefix(f.name), d[@"desc"]];
            UIAlertAction *act = [UIAlertAction actionWithTitle:t style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
                [ws _goToFolder:f uid:d[@"uid"]];
            }];
            [act setValue:[NSNumber numberWithInteger:NSTextAlignmentLeft] forKey:@"titleTextAlignment"];
            [a addAction:act];
        }
    }
    if (gAutoPair) [a addAction:[UIAlertAction actionWithTitle:@"📁 Chọn thư mục được ghép cặp…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [ws _pickPairFolders]; }]];
    [a addAction:[UIAlertAction actionWithTitle:(gAutoPair ? @"Tắt ghép cặp tự động" : @"Bật ghép cặp tự động")
                                          style:(gAutoPair ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault) handler:^(UIAlertAction *x) {
        gAutoPair = !gAutoPair;
        [[MVStore shared] setSharedPref:@"autoPair" value:@(gAutoPair)];
        [ws _reloadListOnly];
        if (gAutoPair) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [ws _showPairReport]; });
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_goToFolder:(MVFolder *)f uid:(NSString *)uid {
    if (!f) return;
    __weak typeof(self) ws = self;
    void (^open)(void) = ^{
        __strong typeof(ws) s = ws; if (!s) return;
        if (s->_searchMode) [s _setSearchMode:NO];
        if (f.parentID) [MVExpanded() addObject:f.parentID];
        gLastFolderID = f.uid;
        [s _reload];
        NSInteger r = [s _rowOfUID:uid];
        if (r == NSNotFound) return;
        NSIndexPath *ip = [NSIndexPath indexPathForRow:r inSection:0];
        [s->_list scrollToRowAtIndexPath:ip atScrollPosition:UITableViewScrollPositionMiddle animated:YES];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UITableViewCell *c = [s->_list cellForRowAtIndexPath:ip];
            [c setHighlighted:YES animated:YES];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [c setHighlighted:NO animated:YES]; });
        });
    };
    if ([self _folderNeedsPIN:f]) [self _askPINFor:f then:open]; else open();
}

@end
