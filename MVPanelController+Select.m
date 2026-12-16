// Gom (ô tick cạnh cột giờ), chọn nhiều tin / thư mục, sắp xếp tin
#import "MVPanelController+Private.h"
#import "MVKeyBar.h"
#import "MVToast.h"

@implementation MVPanelController (Select)

#pragma mark - Gom (ô tick cạnh cột giờ)

- (void)_buildGatherBar {
    _gatherUIDs = [NSMutableArray array];
    _gatherBar = [UIView new];                             // nút ✕ tròn phía trên, 3 nút bằng nhau bên dưới
    _gatherBar.translatesAutoresizingMaskIntoConstraints = NO;
    _gatherBar.hidden = YES;
    _gatherButton = MVTileButton(@"square.stack.3d.up", @"Gom", kTintOrange);
    [_gatherButton addTarget:self action:@selector(_gatherTapped) forControlEvents:UIControlEventTouchUpInside];
    UIButton *share = MVTileButton(@"square.and.arrow.up", @"Chia sẻ", kTintBlue);
    [share addTarget:self action:@selector(_shareGatherTapped) forControlEvents:UIControlEventTouchUpInside];
    UIButton *paste = MVTileButton(@"doc.on.clipboard", @"Dán", kTintGold);
    [paste addTarget:self action:@selector(_pasteGatherTapped) forControlEvents:UIControlEventTouchUpInside];
    UIButton *merge = MVTileButton(@"rectangle.stack.badge.plus", @"Gộp", kTintTeal);   // gộp chữ + ảnh đã tick thành 1 tin
    [merge addTarget:self action:@selector(_mergeGathered) forControlEvents:UIControlEventTouchUpInside];
    for (UIButton *b in @[_gatherButton, share, paste, merge]) {   // nút gọn, nhỏ
        b.layer.cornerRadius = 9;
        b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
        [b setImage:[[b imageForState:UIControlStateNormal] imageWithConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
        b.titleEdgeInsets = UIEdgeInsetsMake(0, 4, 0, -4);
        b.titleLabel.adjustsFontSizeToFitWidth = YES;
        b.titleLabel.minimumScaleFactor = 0.7;
        b.contentEdgeInsets = UIEdgeInsetsMake(0, 6, 0, 10);
    }
    _gatherScriptBtn = MVTileButton(@"wand.and.stars", @"Script", kTintGold);   // tick 1 chữ + 1 ảnh: dán chữ đã chạy script + ảnh
    [_gatherScriptBtn addTarget:self action:@selector(_pasteScriptTapped) forControlEvents:UIControlEventTouchUpInside];
    _gatherScriptBtn.hidden = YES;
    for (UIButton *b in @[_gatherScriptBtn]) {
        b.layer.cornerRadius = 9;
        b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
        b.titleLabel.adjustsFontSizeToFitWidth = YES;
        b.titleLabel.minimumScaleFactor = 0.7;
    }
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[_gatherButton, merge, share, paste, _gatherScriptBtn]];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    row.distribution = UIStackViewDistributionFillEqually;  // 3 nút rộng bằng nhau
    row.spacing = 6;
    UIButton *x = MVTileButton(@"xmark", nil, kTintRed);
    x.translatesAutoresizingMaskIntoConstraints = NO;
    x.layer.cornerRadius = 13;
    [x addTarget:self action:@selector(_clearGather) forControlEvents:UIControlEventTouchUpInside];
    [_gatherBar addSubview:row];
    [_gatherBar addSubview:x];
    [self.view addSubview:_gatherBar];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *gw = [_gatherBar.widthAnchor constraintEqualToConstant:360];   // gọn giữa bảng
    gw.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        gw,
        [_gatherBar.centerXAnchor constraintEqualToAnchor:g.centerXAnchor],
        [_gatherBar.leadingAnchor constraintGreaterThanOrEqualToAnchor:g.leadingAnchor constant:12],
        [_gatherBar.trailingAnchor constraintLessThanOrEqualToAnchor:g.trailingAnchor constant:-12],
        [_gatherBar.bottomAnchor constraintEqualToAnchor:_list.bottomAnchor constant:-10],
        [x.topAnchor constraintEqualToAnchor:_gatherBar.topAnchor],
        [x.centerXAnchor constraintEqualToAnchor:_gatherBar.centerXAnchor],
        [x.widthAnchor constraintEqualToConstant:26],
        [x.heightAnchor constraintEqualToConstant:26],
        [row.topAnchor constraintEqualToAnchor:x.bottomAnchor constant:6],                // ✕ tách hẳn lên trên
        [row.leadingAnchor constraintEqualToAnchor:_gatherBar.leadingAnchor],
        [row.trailingAnchor constraintEqualToAnchor:_gatherBar.trailingAnchor],
        [row.bottomAnchor constraintEqualToAnchor:_gatherBar.bottomAnchor],
        [row.heightAnchor constraintEqualToConstant:34],
    ]];
}

- (BOOL)_showsGatherChecks { return !_selectItems && !_sortItems && !_selectFolders; }

- (void)_updateGatherBar {
    BOOL show = _gatherUIDs.count > 0 && [self _showsGatherChecks];
    if (gMVCompactUI && [self _compactUpdateStrips]) show = NO;   // đã hiện thanh nút ngay dưới tin
    _gatherBar.hidden = !show;
    if (show) {
        [_gatherButton setTitle:[NSString stringWithFormat:@"Gom (%lu)", (unsigned long)_gatherUIDs.count] forState:UIControlStateNormal];
        _gatherScriptBtn.hidden = ![self _gatherScriptPair:NULL image:NULL];
        [self.view bringSubviewToFront:_gatherBar];
        [self.view bringSubviewToFront:_gatherBar];
    }
}

- (void)_toggleGather:(MVItem *)i {
    // tick từng ô (cả khi tin nằm trong cặp chữ + ảnh); Gom / Dán vẫn xếp chữ trước ảnh
    if ([_gatherUIDs containsObject:i.uid]) { [_gatherUIDs removeObject:i.uid]; [_gatherRole removeObjectForKey:i.uid]; } else [_gatherUIDs addObject:i.uid];
    [[UISelectionFeedbackGenerator new] selectionChanged];
    for (NSIndexPath *ip in _list.indexPathsForVisibleRows) {        // cập nhật số thứ tự tick của các dòng đang thấy
        if (ip.row >= (NSInteger)_data.count) continue;
        id c = [_list cellForRowAtIndexPath:ip];
        if (![c isKindOfClass:MVItemCell.class] && ![c isKindOfClass:MVCardCell.class] && ![c isKindOfClass:MVCompactCard.class]) continue;
        NSUInteger k = [_gatherUIDs indexOfObject:_data[ip.row].uid];
        [c setCheckState:(k == NSNotFound ? 1 : 2) order:(k == NSNotFound ? 0 : (NSInteger)k + 1)];
    }
    [self _updateGatherBar];
}

- (void)_clearGather {
    [_gatherUIDs removeAllObjects];
    for (NSString *k in _photoMode.allKeys) if ([_photoMode[k] integerValue] != 4) [_photoMode removeObjectForKey:k];   // bỏ chọn chữ / ảnh
    [_photoPicked removeAllObjects];
    [_gatherRole removeAllObjects];
    [self _updateGatherBar];
    [_list reloadData];
}

// Dán các tin đã tick vào ô đang gõ: chữ (nối lại) dán trước, rồi lần lượt từng tin ảnh
- (void)_pasteGatherTapped {
    NSArray<MVItem *> *ordered = [self _gatherOrdered];
    if (!ordered.count) return;
    _pasteMulti = ordered;
    [_gatherUIDs removeAllObjects];
    [self _updateGatherBar];
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    [self _closePasting:YES];
}

// Tick đúng 1 tin chữ + 1 tin ảnh → nút "Script": chữ chạy script chống trùng rồi dán, sau đó dán ảnh
- (BOOL)_gatherScriptPair:(MVItem **)text image:(MVItem **)img {
    if (_gatherUIDs.count != 2) return NO;
    MVStore *store = [MVStore shared];
    MVItem *t = nil, *p = nil;
    for (NSString *uid in _gatherUIDs) {
        MVItem *i = [store itemWithUID:uid];
        NSInteger role = [_gatherRole[uid] integerValue];            // tin gộp: 1 = chỉ phần chữ, 2 = chỉ phần ảnh
        if (!i) return NO;
        if (i.type == MVItemTypeImage) { if (p) return NO; p = i; }
        else if (role == 2) return NO;                                    // chỉ tick phần ảnh của tin gộp: dùng Dán thường
        else if (i.text.length) { if (t) return NO; t = i; }
        else return NO;
    }
    if (!t || !p) return NO;
    if (text) *text = t;
    if (img) *img = p;
    return YES;
}

- (void)_pasteScriptTapped {
    MVItem *t = nil, *p = nil;
    if (![self _gatherScriptPair:&t image:&p]) return;
    NSString *name = [MVScriptRunner scriptForItem:t];              // script gắn cho thư mục của tin
    BOOL cc = NO;
    NSString *kind = @"thư mục";
    if (!name) {                                                   // không có: nút CC / NC, đoán theo thư mục rồi theo chữ
        [MVAppHost prepareScripts];
        cc = [MVKeyBar textLooksCC:t.text folder:t.folderID ? [[MVStore shared] folderWithID:t.folderID] : nil];
        name = [MVScriptRunner buttonScript:cc] ?: [MVKeyBar scriptNameForText:t.text];
        kind = cc ? @"CC" : @"NC";
    }
    NSString *err = nil;
    NSString *out = name ? [MVScriptRunner run:name input:t.text error:&err] : nil;
    if (!out.length) {
        [MVToast showMessage:name ? (err.length ? err : @"Script không trả về nội dung") : @"Chưa có script CC / NC"];
        [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeError];
        return;
    }
    MVItem *txt = [MVItem new];                                         // chữ mới (cùng uid để cập nhật "lúc dán")
    txt.uid = t.uid; txt.type = MVItemTypeText; txt.text = out;
    txt.folderID = t.folderID; txt.sourceApp = t.sourceApp; txt.date = t.date;
    _pasteMulti = @[ txt, p ];
    [_gatherUIDs removeAllObjects];
    [_gatherRole removeAllObjects];
    [self _updateGatherBar];
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    [MVToast showMessage:[NSString stringWithFormat:@"✨ %@ · %@", kind, name]];   // biết chắc script nào vừa chạy
    [self _closePasting:YES];
}

// Chia sẻ các tin đã tick: chữ (gộp) + mọi ảnh, theo thứ tự tick
- (void)_shareGatherTapped {
    MVStore *store = [MVStore shared];
    NSMutableArray<MVItem *> *items = [NSMutableArray array];
    for (NSString *uid in _gatherUIDs) { MVItem *i = [store itemWithUID:uid]; if (i) [items addObject:i]; }
    if (items.count) [self _shareItems:items fromView:_gatherBar];
}

// Thứ tự vào thư mục: mỗi tin chữ, ngay sau là (các) tin ảnh của nó.
// Ảnh tick trước khi có tin chữ nào thì đi theo tin chữ tick kế tiếp.
- (NSArray<MVItem *> *)_gatherOrdered {
    MVStore *store = [MVStore shared];
    NSMutableArray<NSMutableArray<MVItem *> *> *groups = [NSMutableArray array];
    NSMutableArray<MVItem *> *waiting = [NSMutableArray array];
    for (NSString *uid in _gatherUIDs) {
        MVItem *i = [store itemWithUID:uid];
        if (!i) continue;
        if (i.type == MVItemTypeImage) {
            if (groups.count) [groups.lastObject addObject:i]; else [waiting addObject:i];
        } else {
            NSMutableArray *g = [NSMutableArray arrayWithObject:i];
            [g addObjectsFromArray:waiting];
            [waiting removeAllObjects];
            [groups addObject:g];
        }
    }
    NSMutableArray<MVItem *> *ordered = [NSMutableArray array];
    for (NSArray *g in groups) [ordered addObjectsFromArray:g];
    [ordered addObjectsFromArray:waiting];                            // chỉ toàn ảnh
    return ordered;
}

- (void)_gatherTapped {
    NSArray<MVItem *> *ordered = [self _gatherOrdered];
    if (!ordered.count) { [self _clearGather]; return; }
    MVItem *firstText = nil;
    for (MVItem *i in ordered) if (i.type != MVItemTypeImage) { firstText = i; break; }
    [self _pickFolderForItems:ordered suggestFrom:(firstText ?: ordered.firstObject) fromView:_gatherBar];
}

#pragma mark - Chọn nhiều (tin / thư mục)

- (void)_buildSelectBar {
    _selectedUIDs = [NSMutableSet set];
    _selectBar = [UIView new];
    _selectBar.translatesAutoresizingMaskIntoConstraints = NO;
    _selectBar.backgroundColor = MVColorSidebar;
    _selectBar.layer.cornerRadius = 6;
    _selectBar.hidden = YES;
    UIButton *(^button)(NSString *, UIColor *, SEL) = ^UIButton *(NSString *title, UIColor *color, SEL action) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:title forState:UIControlStateNormal];
        [b setTitleColor:color forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        b.titleLabel.adjustsFontSizeToFitWidth = YES;
        [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
        return b;
    };
    _selAllButton = button(@"Chọn tất cả", UIColor.systemBlueColor, @selector(_selectAllTapped));
    UIButton *cancel = button(@"Huỷ", UIColor.secondaryLabelColor, @selector(_endSelection));
    _selCancelButton = cancel;
    _selDeleteButton = button(@"Xoá", UIColor.systemRedColor, @selector(_deleteSelectedTapped));
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[_selAllButton, cancel, _selDeleteButton]];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    row.distribution = UIStackViewDistributionFillEqually;
    [_selectBar addSubview:row];
    [self.view addSubview:_selectBar];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_selectBar.leadingAnchor constraintEqualToAnchor:_sidebar.leadingAnchor],
        [_selectBar.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-6],
        [_selectBar.bottomAnchor constraintEqualToAnchor:_list.bottomAnchor constant:-8],
        [_selectBar.heightAnchor constraintEqualToConstant:48],
        [row.leadingAnchor constraintEqualToAnchor:_selectBar.leadingAnchor constant:8],
        [row.trailingAnchor constraintEqualToAnchor:_selectBar.trailingAnchor constant:-8],
        [row.topAnchor constraintEqualToAnchor:_selectBar.topAnchor],
        [row.bottomAnchor constraintEqualToAnchor:_selectBar.bottomAnchor],
    ]];
}

- (BOOL)_selecting { return _selectItems || _selectFolders || _sortItems; }

#pragma mark - Sắp xếp tin (move items up / down)

- (void)_setSortItems:(BOOL)on {
    if (on && (_selectItems || _selectFolders)) [self _endSelection];
    if (on && _searchBar.text.length) { _searchBar.text = @""; }
    [self.view endEditing:YES];
    [self _hideSearchKeyboard];
    _sortItems = on;
    _list.allowsMultipleSelectionDuringEditing = NO;
    _list.dragInteractionEnabled = !on;          // ≡ handles use the classic reorder
    [_list setEditing:on animated:YES];
    _list.allowsSelectionDuringEditing = on;     // tap a row = move sheet
    [self _showSelectBar:on];
    [self _setNavMenu:([self _isFavorites] ? [self _favoritesMenu] : [self _historyMenu])];
    [self _reloadListOnly];
}

// Tap an item while sorting (or "Di chuyển…" in its menu): move it with buttons
- (void)_moveItemSheet:(MVItem *)item fromView:(UIView *)source {
    NSUInteger k = [_data indexOfObject:item];
    if (k == NSNotFound) return;
    __weak typeof(self) ws = self;
    NSInteger n = (NSInteger)_data.count;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:(item.title.length ? item.title : @"Di chuyển tin")
        message:[NSString stringWithFormat:@"Vị trí %lu / %ld", (unsigned long)k + 1, (long)n] preferredStyle:UIAlertControllerStyleActionSheet];
    void (^place)(NSInteger) = ^(NSInteger to) {
        __strong typeof(ws) s = ws;
        if (!s) return;
        [s _moveListItemFrom:(NSInteger)k to:to];
        [[UIImpactFeedbackGenerator new] impactOccurred];
        [s _reloadListOnly];
        NSUInteger row = [s->_data indexOfObject:item];
        if (row == NSNotFound) return;
        NSIndexPath *ip = [NSIndexPath indexPathForRow:row inSection:0];
        [s->_list scrollToRowAtIndexPath:ip atScrollPosition:UITableViewScrollPositionMiddle animated:NO];
        // keep going: the sheet comes back for the same item
        dispatch_async(dispatch_get_main_queue(), ^{ [s _moveItemSheet:item fromView:[s->_list cellForRowAtIndexPath:ip]]; });
    };
    NSInteger i = (NSInteger)k;
    if (i > 0) {
        [a addAction:[UIAlertAction actionWithTitle:@"⏫ Lên đầu" style:UIAlertActionStyleDefault handler:^(id _) { place(0); }]];
        if (i >= 5) [a addAction:[UIAlertAction actionWithTitle:@"⬆︎ Lên 5 bậc" style:UIAlertActionStyleDefault handler:^(id _) { place(i - 5); }]];
        [a addAction:[UIAlertAction actionWithTitle:@"⬆︎ Lên 1 bậc" style:UIAlertActionStyleDefault handler:^(id _) { place(i - 1); }]];
    }
    if (i + 1 < n) {
        [a addAction:[UIAlertAction actionWithTitle:@"⬇︎ Xuống 1 bậc" style:UIAlertActionStyleDefault handler:^(id _) { place(i + 1); }]];
        if (i + 5 < n) [a addAction:[UIAlertAction actionWithTitle:@"⬇︎ Xuống 5 bậc" style:UIAlertActionStyleDefault handler:^(id _) { place(i + 5); }]];
        [a addAction:[UIAlertAction actionWithTitle:@"⏬ Xuống cuối" style:UIAlertActionStyleDefault handler:^(id _) { place(n - 1); }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Xong" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = source ?: self.view;
    a.popoverPresentationController.sourceRect = (source ?: self.view).bounds;
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_showSelectBar:(BOOL)show {
    _selectBar.hidden = !show;
    _selAllButton.hidden = _selDeleteButton.hidden = _sortItems;
    [_selCancelButton setTitle:(_sortItems ? @"✓ Xong sắp xếp" : @"Huỷ") forState:UIControlStateNormal];
    [_selCancelButton setTitleColor:(_sortItems ? UIColor.systemBlueColor : UIColor.secondaryLabelColor) forState:UIControlStateNormal];
    UIEdgeInsets in = _list.contentInset;
    in.bottom = show ? 64 : 0;
    _list.contentInset = in;
    if (show) [self.view bringSubviewToFront:_selectBar];
}

- (void)_beginSelectItems:(MVItem *)first {
    if (_selectFolders) [self _endSelection];
    [self.view endEditing:YES];
    [self _hideSearchKeyboard];
    if (_sortItems) [self _setSortItems:NO];
    _selectItems = YES;
    _list.allowsMultipleSelectionDuringEditing = YES;
    [_selectedUIDs removeAllObjects];
    if (first.uid) [_selectedUIDs addObject:first.uid];
    _list.dragInteractionEnabled = NO;
    [_list setEditing:YES animated:YES];
    [self _showSelectBar:YES];
    [self _reloadListOnly];
}

- (void)_beginSelectFolders {
    if (_selectItems) [self _endSelection];
    if (_sortMode) [self _setSortMode:NO];
    if (gSidebarHidden) { gSidebarHidden = NO; [self _layoutSidebarAnimated:YES]; }
    _selectFolders = YES;
    [_selectedUIDs removeAllObjects];
    _sidebar.dragInteractionEnabled = NO;
    _sidebar.allowsMultipleSelectionDuringEditing = YES;
    [_sidebar setEditing:YES animated:YES];
    [self _showSelectBar:YES];
    [self _rebuildSidebarRows];       // every sub-folder is listed while choosing
    [_sidebar reloadData];
    [self _updateSelectBar];
}

- (void)_endSelection {
    if (_sortItems) { [self _setSortItems:NO]; return; }
    BOOL folders = _selectFolders;
    _selectItems = NO;
    _selectFolders = NO;
    [_selectedUIDs removeAllObjects];
    [self _showSelectBar:NO];
    if (_list.isEditing) [_list setEditing:NO animated:YES];
    _list.dragInteractionEnabled = YES;
    if (folders) {
        [_sidebar setEditing:NO animated:YES];
        _sidebar.allowsMultipleSelectionDuringEditing = NO;
        _sidebar.dragInteractionEnabled = YES;
    }
    [self _reload];
}

// rows on screen follow _selectedUIDs (reloadData forgets the table's own selection)
// Chọn nhiều tin: ô của bảng để selectionStyle None nên vòng tròn không tô → bật lại + tô nền xanh nhạt
- (void)tableView:(UITableView *)tv willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)ip {
    if (tv == _list && ip.row < (NSInteger)_data.count && cell.bounds.size.height > 1) {
        if (!gMVRowH) gMVRowH = [NSMutableDictionary dictionary];
        if (gMVRowH.count > 3000) [gMVRowH removeAllObjects];
        gMVRowH[_data[ip.row].uid] = @(cell.bounds.size.height);
    }
    if (tv != _list || !_selectItems) { cell.multipleSelectionBackgroundView = nil; return; }
    cell.selectionStyle = UITableViewCellSelectionStyleDefault;
    cell.tintColor = UIColor.systemGreenColor;
    UIView *bg = [UIView new];
    bg.backgroundColor = [UIColor.systemGreenColor colorWithAlphaComponent:0.22];
    bg.layer.cornerRadius = 12;
    cell.multipleSelectionBackgroundView = bg;
}

- (void)_restoreListSelection {
    if (!_selectItems) return;
    [_data enumerateObjectsUsingBlock:^(MVItem *i, NSUInteger k, BOOL *stop) {
        if ([self->_selectedUIDs containsObject:i.uid])
            [self->_list selectRowAtIndexPath:[NSIndexPath indexPathForRow:k inSection:0] animated:NO scrollPosition:UITableViewScrollPositionNone];
    }];
    [self _updateSelectBar];
}

- (NSArray<MVItem *> *)_selectedItems {
    NSMutableArray *out = [NSMutableArray array];
    for (MVItem *i in [MVStore shared].items) if ([_selectedUIDs containsObject:i.uid]) [out addObject:i];
    return out;
}

- (NSArray<MVFolder *> *)_selectedFolders {
    NSMutableArray *out = [NSMutableArray array];
    for (MVFolder *f in [MVStore shared].folders) if ([_selectedUIDs containsObject:f.uid]) [out addObject:f];
    return out;
}

- (void)_updateSelectBar {
    NSUInteger n = _selectFolders ? [self _selectedFolders].count : [self _selectedItems].count;
    [_selDeleteButton setTitle:(n ? [NSString stringWithFormat:@"Xoá (%lu)", (unsigned long)n] : @"Xoá") forState:UIControlStateNormal];
    _selDeleteButton.enabled = n > 0;
    NSUInteger total = 0;
    if (_selectFolders) total = [MVStore shared].folders.count;
    else for (MVItem *i in _data) if ([_selectedUIDs containsObject:i.uid]) total++;
    BOOL all = _selectFolders ? (n > 0 && n == total) : (_data.count > 0 && total == _data.count);
    [_selAllButton setTitle:(all ? @"Bỏ chọn" : @"Chọn tất cả") forState:UIControlStateNormal];
}

- (void)_selectAllTapped {
    if (_selectFolders) {
        NSArray *folders = [MVStore shared].folders;
        if ([self _selectedFolders].count == folders.count) [_selectedUIDs removeAllObjects];
        else for (MVFolder *f in folders) [_selectedUIDs addObject:f.uid];
        [_sidebar reloadData];
        [self _updateSelectBar];
        return;
    }
    // "Chọn tất cả" = everything shown now (current filter / folder / search)
    BOOL all = _data.count > 0;
    for (MVItem *i in _data) if (![_selectedUIDs containsObject:i.uid]) { all = NO; break; }
    if (all) for (MVItem *i in _data) [_selectedUIDs removeObject:i.uid];
    else for (MVItem *i in _data) [_selectedUIDs addObject:i.uid];
    [_list reloadData];
    [self _restoreListSelection];
}

- (void)_sidebarToggle:(MVFolder *)f selected:(BOOL)on {
    // a group takes its sub-folders along
    NSMutableArray *all = [NSMutableArray arrayWithObject:f];
    [all addObjectsFromArray:[[MVStore shared] childrenOfFolder:f]];
    for (MVFolder *x in all) { if (on) [_selectedUIDs addObject:x.uid]; else [_selectedUIDs removeObject:x.uid]; }
    if (!on && f.parentID) [_selectedUIDs removeObject:f.parentID];
    [_sidebar reloadData];
    [self _updateSelectBar];
}

- (void)_deleteSelectedTapped {
    if (_selectFolders) { [self _confirmDeleteFolders:[self _selectedFolders]]; return; }
    NSArray<MVItem *> *items = [self _selectedItems];
    if (!items.count) return;
    NSUInteger photos = 0;
    for (MVItem *i in items) if (i.type == MVItemTypeImage) photos++;
    __weak typeof(self) ws = self;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Xoá %lu tin?", (unsigned long)items.count]
        message:[NSString stringWithFormat:@"%@Có thể khôi phục trong Thùng rác (7 ngày).",
                 photos ? [NSString stringWithFormat:@"Trong đó có %lu tin ảnh. ", (unsigned long)photos] : @""]
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
        [[MVStore shared] deleteItems:items];
        [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
        [ws _endSelection];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_confirmDeleteFolders:(NSArray<MVFolder *> *)folders {
    if (!folders.count) return;
    for (MVFolder *f in folders) {
        if ([self _folderNeedsPIN:f]) {
            UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Thư mục đang khoá"
                message:[NSString stringWithFormat:@"Mở khoá \"%@\" trước khi xoá.", f.name] preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
            [self presentViewController:a animated:YES completion:nil];
            return;
        }
    }
    MVStore *store = [MVStore shared];
    NSInteger inside = 0;
    for (MVItem *i in store.items) for (MVFolder *f in folders) if ([i.folderID isEqualToString:f.uid]) { inside++; break; }
    __weak typeof(self) ws = self;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Xoá %lu thư mục?", (unsigned long)folders.count]
        message:[NSString stringWithFormat:@"Bên trong có %ld tin.", (long)inside] preferredStyle:UIAlertControllerStyleActionSheet];
    [a addAction:[UIAlertAction actionWithTitle:@"Chỉ xoá thư mục (tin về Lịch sử)" style:UIAlertActionStyleDefault handler:^(id _) {
        [store deleteFolders:folders deleteContent:NO];
        [ws _endSelection];
    }]];
    if (inside) {
        [a addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"Xoá cả thư mục và %ld tin", (long)inside]
                                              style:UIAlertActionStyleDestructive handler:^(id _) {
            [store deleteFolders:folders deleteContent:YES];
            [ws _endSelection];
        }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = _selDeleteButton;
    a.popoverPresentationController.sourceRect = _selDeleteButton.bounds;
    [self presentViewController:a animated:YES completion:nil];
}

// ☰ Lịch sử → "Xoá ảnh trong lịch sử": every photo item not pinned and not in Yêu thích
- (void)_confirmDeleteHistoryPhotos {
    NSMutableArray *photos = [NSMutableArray array];
    for (MVItem *i in [MVStore shared].items)
        if (i.type == MVItemTypeImage && !i.pinned && !i.isFavorite) [photos addObject:i];
    if (!photos.count) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Không có ảnh" message:@"Lịch sử không có ảnh nào (ngoài mục đã ghim / Yêu thích)."
                                                            preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Xoá %lu ảnh trong Lịch sử?", (unsigned long)photos.count]
        message:@"Ảnh đã ghim hoặc đã lưu vào Yêu thích được giữ lại. Có thể khôi phục trong Thùng rác (7 ngày)."
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
        [[MVStore shared] deleteItems:photos];
        [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)tableView:(UITableView *)tv didDeselectRowAtIndexPath:(NSIndexPath *)ip {
    if (tv == _list && _selectItems && ip.row < (NSInteger)_data.count) {
        [_selectedUIDs removeObject:_data[ip.row].uid];
        [self _updateSelectBar];
    } else if (tv == _sidebar && _selectFolders) {
        MVFolder *f = [self _folderAtRow:ip.row];
        if (f) [self _sidebarToggle:f selected:NO];
    }
}

@end
