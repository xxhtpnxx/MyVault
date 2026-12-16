// Dữ liệu bảng (ô tin, ô thư mục), chạm chọn, script thư mục, sửa sidebar, kéo đổi thứ tự, vuốt
#import "MVPanelController+Private.h"
#import "MVCompactCard.h"

@interface MVSidebarCell : UITableViewCell
@property (nonatomic, strong) UIView *dot;   // group colour, on top-level folders
@end
@implementation MVSidebarCell
- (UIView *)dot {
    if (!_dot) {
        _dot = [UIView new];
        _dot.layer.cornerRadius = 4;
        [self.contentView addSubview:_dot];
    }
    return _dot;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    UILabel *t = self.textLabel, *d = self.detailTextLabel;
    CGRect cb = self.contentView.bounds;
    CGFloat left = 8 + self.indentationLevel * self.indentationWidth;    // sát trái: nội dung bên phải rộng hơn
    if (_dot && !_dot.hidden) {
        _dot.frame = CGRectMake(left, round((cb.size.height - 8) / 2), 8, 8);
        left += 13;
    }
    CGFloat right = cb.size.width - 6;
    if (d.text.length) {
        [d sizeToFit];
        CGRect df = d.frame;
        df.origin.x = right - df.size.width;
        df.origin.y = round((cb.size.height - df.size.height) / 2);
        d.frame = df;
        right = df.origin.x - 6;
    }
    CGFloat h = t.font.lineHeight + 2;
    t.frame = CGRectMake(left, round((cb.size.height - h) / 2), MAX(0, right - left), h);
    t.lineBreakMode = NSLineBreakByTruncatingTail;
    t.textAlignment = gSidebarAlign == 1 ? NSTextAlignmentCenter : (gSidebarAlign == 2 ? NSTextAlignmentRight : NSTextAlignmentLeft);
}
@end

@implementation MVPanelController (Table)

#pragma mark - Table data

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    if (tv == _sidebar) { if (!_sideRows) [self _rebuildSidebarRows]; return _sideRows.count; }
    return _data.count;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (tv == _list && [self _inKho]) {
        MVKhoCell *k = [tv dequeueReusableCellWithIdentifier:@"kho" forIndexPath:ip];
        MVItem *i = _data[ip.row];
        [k configureWithItem:i photos:[self _photoCount:_khoPhotos[i.uid]] expanded:[_khoExpanded containsObject:i.uid]];
        NSString *phone = [MVKho phonesInText:i.text].firstObject;
        k.onCall = ^{ [MVKho call:phone]; };
        k.onZalo = ^{ [MVKho zalo:phone]; };
        return k;
    }
    if (tv == _list && [self _cardStyle]) {
        if ([self _cardHidesRow:ip.row]) {                       // ảnh của cặp đã nằm trong thẻ tin chữ
            UITableViewCell *b = [tv dequeueReusableCellWithIdentifier:@"blank" forIndexPath:ip];
            b.backgroundColor = UIColor.clearColor;
            b.selectionStyle = UITableViewCellSelectionStyleNone;
            b.clipsToBounds = YES;
            b.contentView.hidden = YES;
            return b;
        }
        if (gMVCompactUI) return [self _compactCellFor:tv at:ip];
        MVCardCell *c = [tv dequeueReusableCellWithIdentifier:@"card" forIndexPath:ip];
        MVItem *i = _data[ip.row];
        MVItem *p = [self _cardPartnerAt:ip.row];
        MVItem *text = i.type == MVItemTypeImage ? nil : i;
        MVItem *photos = i.type == MVItemTypeImage ? i : (p ?: (i.imageCount ? i : nil));
        NSInteger photoRow = p ? [_data indexOfObject:p] : NSNotFound;
        MVFolder *fo = gLastFolderID == nil ? [[MVStore shared] folderWithID:i.folderID] : nil;
        [c configureText:text photos:photos style:[self _cardStyle] folder:fo.name number:[_numbers[i.uid] integerValue]];
        __weak typeof(self) ws = self;
        c.onShare = (i.imageCount || i.text.length) ? ^(UIView *src) { [ws _shareItem:i fromView:src]; } : nil;
        c.accentColor = [[MVStore shared] colorForFolderID:i.folderID];
        c.onDownload = photos.imageCount ? ^{
            [[UIImpactFeedbackGenerator new] impactOccurred];
            [[MVStore shared] savePhotosOfItems:@[ photos ] indexes:@[ NSNull.null ]];
        } : nil;
        c.onPhotoTap = photoRow != NSNotFound ? ^{
            __strong typeof(ws) s = ws;
            if (!s || photoRow >= (NSInteger)s->_data.count) return;
            NSIndexPath *pi = [NSIndexPath indexPathForRow:photoRow inSection:0];
            [s tableView:s->_list didSelectRowAtIndexPath:pi];
        } : nil;
        __weak MVCardCell *wc = c;
        c.onMore = ^{
            __strong typeof(ws) s = ws;
            MVCardCell *sc = wc;
            NSIndexPath *now = (s && sc) ? [s->_list indexPathForCell:sc] : nil;
            if (now) [s->_list reloadRowsAtIndexPaths:@[now] withRowAnimation:UITableViewRowAnimationAutomatic];
        };
        BOOL canMove = [self _canReorderList] && !_selectItems && !_selectFolders;
        NSRange unit = [self _unitAt:ip.row];
        [c setMoveUp:(canMove && unit.location > 0) down:(canMove && (NSInteger)NSMaxRange(unit) < (NSInteger)_data.count)];
        c.onMove = ^(NSInteger dir) {
            __strong typeof(ws) s = ws;
            if (!s || ![s _canReorderList]) return;
            NSUInteger k = [s->_data indexOfObject:i];
            if (k == NSNotFound) return;
            NSInteger to = (NSInteger)k + dir;
            if (to < 0 || to >= (NSInteger)s->_data.count) return;
            [[UIImpactFeedbackGenerator new] impactOccurred];
            [s _moveUnitAt:(NSInteger)k dir:dir];
        };
        if ([self _showsGatherChecks] && !i.isBundle) {
            NSUInteger k = [_gatherUIDs indexOfObject:i.uid];
            [c setCheckState:(k == NSNotFound ? 1 : 2) order:(k == NSNotFound ? 0 : (NSInteger)k + 1)];
            c.onCheck = ^{                                         // tick cả cặp chữ + ảnh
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
    if (tv == _list) {
        MVItemCell *c = [tv dequeueReusableCellWithIdentifier:@"item" forIndexPath:ip];
        MVItem *i = _data[ip.row];
        c.favoritesLayout = [self _isFavorites];
        // Folder badge only in Yêu thích → Tất cả (inside a folder it's obvious)
        BOOL badge = [self _isFavorites] && gLastFolderID == nil;
        [c configureWithItem:i folderName:(badge ? [[MVStore shared] folderWithID:i.folderID].name : nil)
                      number:[_numbers[i.uid] integerValue]];
        __weak typeof(self) ws = self;
        c.onShare = (i.imageCount || i.text.length) ? ^(UIView *src) { [ws _shareItem:i fromView:src]; } : nil;
        c.accentColor = [[MVStore shared] colorForFolderID:i.folderID];
        c.pairState = [self _pairStateAt:ip.row];
        BOOL canMove = [self _canReorderList] && !_selectItems && !_selectFolders;
        NSRange unit = [self _unitAt:ip.row];
        [c setMoveUp:(canMove && unit.location > 0) down:(canMove && (NSInteger)NSMaxRange(unit) < (NSInteger)_data.count)];
        c.onMove = ^(NSInteger dir) {                        // ▲▼ trong khung: đổi chỗ với tin bên cạnh
            __strong typeof(ws) s = ws;
            if (!s || ![s _canReorderList]) return;
            NSUInteger k = [s->_data indexOfObject:i];
            if (k == NSNotFound) return;
            NSInteger to = (NSInteger)k + dir;
            if (to < 0 || to >= (NSInteger)s->_data.count) return;
            [[UIImpactFeedbackGenerator new] impactOccurred];
            [s _moveUnitAt:(NSInteger)k dir:dir];                 // cặp chữ + ảnh đi cùng nhau
        };
        if ([self _showsGatherChecks] && !i.isBundle) {
            NSUInteger k = [_gatherUIDs indexOfObject:i.uid];
            [c setCheckState:(k == NSNotFound ? 1 : 2) order:(k == NSNotFound ? 0 : (NSInteger)k + 1)];
            c.onCheck = ^{ [ws _toggleGather:i]; };
        } else {
            [c setCheckState:0 order:0];
            c.onCheck = nil;
        }
        return c;
    }

    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"side"]
        ?: [[MVSidebarCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"side"];
    c.backgroundColor = UIColor.clearColor;
    c.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    c.textLabel.font = [UIFont systemFontOfSize:MAX(7, [MVItemCell fontSize])];
    c.textLabel.textColor = UIColor.labelColor;
    c.detailTextLabel.font = [UIFont systemFontOfSize:MAX(6, [MVItemCell fontSize] - 3)];
    c.detailTextLabel.text = nil;
    c.indentationLevel = 0;

    NSInteger r = ip.row;
    id rowObj = r < (NSInteger)_sideRows.count ? _sideRows[r] : nil;
    if ([rowObj isEqual:@"<"] || [rowObj isEqual:@"👤"]) {
        BOOL back = [rowObj isEqual:@"<"];
        c.textLabel.text = back ? @"‹ Yêu thích" : @"👤 Đầu chủ";
        c.textLabel.textColor = back ? UIColor.systemBlueColor : [UIColor colorWithRed:0.50 green:0.94 blue:0.86 alpha:1];
        c.detailTextLabel.text = back ? nil : [NSString stringWithFormat:@"%lu", (unsigned long)[MVKho owners].count];
        if ([c isKindOfClass:MVSidebarCell.class]) ((MVSidebarCell *)c).dot.hidden = YES;
        c.selectedBackgroundView = nil;
        return c;
    }
    if (r == 0) {
        c.textLabel.text = @"🗂 Tất cả";
        c.detailTextLabel.text = _favCount ? [NSString stringWithFormat:@"%lu", (unsigned long)_favCount] : nil;
    } else if ([self _isActionRow:r]) {
        c.textLabel.text = tv.isEditing ? (_sortMode ? @"✓ Xong sắp xếp" : @"Xong") : ([self _inKho] ? @"＋ Khu vực" : @"＋ Thư mục");
        if (_selectFolders) c.textLabel.text = @"Huỷ chọn";
        c.textLabel.textColor = UIColor.systemBlueColor;
    } else {
        MVFolder *f = [self _folderAtRow:r];
        MVStore *store = [MVStore shared];
        BOOL child = f.parentID && [store folderWithID:f.parentID];
        BOOL group = !child && [store childrenOfFolder:f].count > 0;
        // groups: ▸/▾ in front; sub-folders: indented, slightly dimmer
        NSString *prefix = group ? ([MVExpanded() containsObject:f.uid] || tv.isEditing ? @"▾ " : @"▸ ") : @"";
        NSString *lock = (gLockPIN && f.locked) ? ([MVUnlocked() containsObject:f.uid] ? @"🔓 " : @"🔒 ") : @"";
        // thư mục con: bỏ tiền tố "NC - " / "CC - " khi hiển thị (tên thật không đổi)
        NSString *shown = f.name ?: @"";
        if (child) {
            static NSRegularExpression *pre;
            if (!pre) pre = [NSRegularExpression regularExpressionWithPattern:@"^\\s*[A-ZĐ]{1,4}\\s*-\\s+(?=\\S)" options:0 error:nil];
            NSString *cut = [pre stringByReplacingMatchesInString:shown options:0 range:NSMakeRange(0, shown.length) withTemplate:@""];
            if (cut.length >= 2) shown = cut;
        }
        c.textLabel.text = [NSString stringWithFormat:@"%@%@%@ %@", prefix, lock, MVIsStar(f) ? @"⭐" : @"📁", shown];
        if (f == [self _khoFolder]) {                                   // Kho hàng: vào chế độ riêng
            c.textLabel.text = [self _inKho] ? @"📦 Tất cả" : [NSString stringWithFormat:@"%@📦 %@ ›", lock, f.name];
            c.textLabel.textColor = [UIColor colorWithRed:0.96 green:0.75 blue:0.29 alpha:1];
        }
        c.indentationLevel = child ? 1 : 0;
        c.indentationWidth = 8;
        if (child) c.textLabel.textColor = [UIColor colorWithWhite:0.88 alpha:1];
        NSInteger n = [self _folderNeedsPIN:f] ? 0 : [store countInFolder:f];
        c.detailTextLabel.text = n ? [NSString stringWithFormat:@"%ld", (long)n] : nil;
    }

    // group colour: dot on the group, soft tinted selection with a stripe
    MVFolder *rowFolder = [self _folderAtRow:r];
    UIColor *gc = rowFolder ? [[MVStore shared] colorForFolderID:rowFolder.uid] : nil;
    BOOL topLevel = rowFolder && !(rowFolder.parentID && [[MVStore shared] folderWithID:rowFolder.parentID]);
    if ([c isKindOfClass:MVSidebarCell.class]) {
        UIView *dot = ((MVSidebarCell *)c).dot;
        dot.hidden = !(topLevel && gc) || MVIsStar(rowFolder);   // thư mục hay dùng: ngôi sao thay chấm
        dot.backgroundColor = gc;
    }
    if (topLevel && gc && !tv.isEditing) {
        CGFloat rr, gg, bb, al; [gc getRed:&rr green:&gg blue:&bb alpha:&al];
        c.textLabel.textColor = [UIColor colorWithRed:rr + (1 - rr) * 0.45 green:gg + (1 - gg) * 0.45 blue:bb + (1 - bb) * 0.45 alpha:1];
    }
    UIColor *selColor = gc ?: UIColor.systemBlueColor;
    UIView *sel = [UIView new];
    sel.backgroundColor = [selColor colorWithAlphaComponent:0.28];
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 3, 1)];
    bar.autoresizingMask = UIViewAutoresizingFlexibleHeight;
    bar.backgroundColor = selColor;
    [sel addSubview:bar];
    sel.clipsToBounds = YES;
    c.selectedBackgroundView = sel;
    c.textLabel.highlightedTextColor = UIColor.whiteColor;
    if (r == [self _selectedSidebarRow] && !tv.isEditing)
        [tv selectRowAtIndexPath:ip animated:NO scrollPosition:UITableViewScrollPositionNone];
    if (_selectFolders) {
        BOOL on = rowFolder && [_selectedUIDs containsObject:rowFolder.uid];
        if (on) [tv selectRowAtIndexPath:ip animated:NO scrollPosition:UITableViewScrollPositionNone];
        else [tv deselectRowAtIndexPath:ip animated:NO];
    }
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    if (tv == _sidebar) {
        id rowObj = ip.row < (NSInteger)_sideRows.count ? _sideRows[ip.row] : nil;
        if ([rowObj isEqual:@"<"]) {                                    // rời Kho hàng
            gLastFolderID = nil;
            [_khoExpanded removeAllObjects];
            _list.dragInteractionEnabled = YES;
            [self _reload];
            return;
        }
        if ([rowObj isEqual:@"👤"]) {
            [tv deselectRowAtIndexPath:ip animated:YES];
            [self _showKhoOwners];
            return;
        }
        if ([self _isActionRow:ip.row] && [self _inKho] && !tv.isEditing) {
            [tv deselectRowAtIndexPath:ip animated:YES];
            __weak typeof(self) ws = self;
            [self _promptFolderName:nil parent:[self _khoFolder] completion:^(MVFolder *f) { gLastFolderID = f.uid; [ws _reload]; }];
            return;
        }
        if ([self _isActionRow:ip.row]) {
            [tv deselectRowAtIndexPath:ip animated:YES];
            [self _folderActionsFromView:[tv cellForRowAtIndexPath:ip]];
            return;
        }
        if (_selectFolders) {
            MVFolder *f = [self _folderAtRow:ip.row];
            if (f) [self _sidebarToggle:f selected:YES];
            else [tv deselectRowAtIndexPath:ip animated:NO];   // "Tất cả"
            return;
        }
        if (tv.isEditing) {
            [tv deselectRowAtIndexPath:ip animated:NO];
            MVFolder *f = [self _folderAtRow:ip.row];
            if (_sortMode && f) [self _moveSheetFor:f fromView:[tv cellForRowAtIndexPath:ip]];
            return;
        }
        MVFolder *f = [self _folderAtRow:ip.row];       // row 0 -> nil (Tất cả)
        if ([self _folderNeedsPIN:f]) {
            __weak typeof(self) ws = self;
            [tv deselectRowAtIndexPath:ip animated:NO];
            [self _reload];   // keep the old selection highlighted
            [self _askPINFor:f then:^{
                if ([[MVStore shared] childrenOfFolder:f].count) [MVExpanded() addObject:f.uid];
                gLastFolderID = f.uid;
                [ws _reload];
            }];
            return;
        }
        if (f && [[MVStore shared] childrenOfFolder:f].count) {
            // group: first tap selects + opens, tapping it again while selected closes it
            BOOL wasSelected = [gLastFolderID isEqualToString:f.uid];
            if (wasSelected && [MVExpanded() containsObject:f.uid]) [MVExpanded() removeObject:f.uid];
            else [MVExpanded() addObject:f.uid];
        }
        gLastFolderID = f.uid;
        // gọn: chọn xong thư mục thì đóng cây (nhóm có thư mục con: để mở cho chọn tiếp)
        if (gMVCompactUI && !(f && [[MVStore shared] childrenOfFolder:f].count)) {
            gSidebarHidden = YES;
            [self _layoutSidebarAnimated:YES];
        }
        [self _reload];
        return;
    }
    if (_sortItems) {
        [tv deselectRowAtIndexPath:ip animated:YES];
        if (ip.row < (NSInteger)_data.count) [self _moveItemSheet:_data[ip.row] fromView:[tv cellForRowAtIndexPath:ip]];
        return;
    }
    if (_selectItems) {
        if (ip.row < (NSInteger)_data.count) [_selectedUIDs addObject:_data[ip.row].uid];
        [self _updateSelectBar];
        return;
    }
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (tv == _list && [self _compactTapOutsideZone:ip]) return;   // chạm ngoài chữ / ảnh / cột trống: không dán
    MVItem *picked = _data[ip.row];
    // gọn: chạm tin = mở / thu gọn toàn bộ nội dung (dán bằng nút "Dán tin")
    if (gMVCompactUI && gMVTapToView && ![self _inKho] && [self _cardStyle] && picked.type != MVItemTypeImage && picked.text.length && !picked.isBundle) {   // tin đã gộp: chạm = dán cả chữ + ảnh
        [self _compactToggleView:picked];
        return;
    }
    if ([self _inKho]) {                                                // Kho: mở chi tiết căn (ảnh, tin gốc, đầu chủ)
        MVKhoDetailController *d = [[MVKhoDetailController alloc] initWithItem:picked photoItems:_khoPhotos[picked.uid] ?: [self _khoPhotosFor:picked]];
        [self.navigationController pushViewController:d animated:YES];
        return;
    }
    if (picked.templateFields.count) {
        __weak typeof(self) ws = self;
        [self _fillTemplate:picked completion:^(NSString *filled) { [ws _usePicked:picked text:filled]; }];
        return;
    }
    [self _usePicked:picked text:nil];
}

extern NSString *MVTakeShareChat(void);
- (void)_usePicked:(MVItem *)picked text:(NSString *)text {
    NSString *chat = MVTakeShareChat();   // "Gửi HD": chia sẻ thẳng tin này cho cuộc trò chuyện đang mở
    if (chat) { [self _shareItems:@[ picked ] fromView:nil toChat:chat]; return; }
    // "Script khi dán": a new random version of the post every time
    if (!text && [MVScriptRunner scriptForItem:picked]) {
        NSString *err = nil;
        NSString *out = [MVScriptRunner freshOutputForItem:picked error:&err];
        if (!out) { [self _scriptFailed:err item:picked]; return; }
        [MVScriptRunner recordOutput:out forItemUID:picked.uid];
        text = out;
    }
    [self _finishPick:picked text:text];
}

- (void)_finishPick:(MVItem *)picked text:(NSString *)text {
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    if ([MVStore shared].isClient && self.pasteOnSelect) { // SpringBoard copies + pastes after closing
        _pasteItem = picked; _pasteText = text;
        [self _closePasting:YES];
        return;
    }
    // SpringBoard may re-make photos first: close (and paste) once the clipboard is ready
    BOOL paste = self.pasteOnSelect;
    __weak typeof(self) ws = self;
    [[MVStore shared] copyItemToPasteboard:picked text:text completion:^{ [ws _closePasting:paste]; }];
}

- (void)_scriptFailed:(NSString *)err item:(MVItem *)item {
    __weak typeof(self) ws = self;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Script không chạy được"
        message:err ?: @"Lỗi không rõ." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Dán bản gốc" style:UIAlertActionStyleDefault handler:^(id _) {
        [ws _finishPick:item text:item.text];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

// Show the random version first; 🔄 makes another one
- (void)_previewScript:(MVItem *)item {
    NSString *err = nil;
    NSString *out = [MVScriptRunner freshOutputForItem:item error:&err];
    if (!out) { [self _scriptFailed:err item:item]; return; }
    __weak typeof(self) ws = self;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Bản random" message:out
                                                        preferredStyle:UIAlertControllerStyleAlert];
    NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
    ps.alignment = NSTextAlignmentLeft;
    @try {
        [a setValue:[[NSAttributedString alloc] initWithString:out attributes:@{
            NSParagraphStyleAttributeName: ps, NSFontAttributeName: [UIFont systemFontOfSize:12] }] forKey:@"attributedMessage"];
    } @catch (id e) {}
    [a addAction:[UIAlertAction actionWithTitle:@"Dán bản này" style:UIAlertActionStyleDefault handler:^(id _) {
        [MVScriptRunner recordOutput:out forItemUID:item.uid];
        [ws _finishPick:item text:out];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"🔄 Tạo bản khác" style:UIAlertActionStyleDefault handler:^(id _) {
        [MVScriptRunner recordOutput:out forItemUID:item.uid]; // so the next one differs
        dispatch_async(dispatch_get_main_queue(), ^{ [ws _previewScript:item]; });
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

#pragma mark - Script for a folder

- (UIMenu *)_scriptMenuForFolder:(MVFolder *)f {
    __weak typeof(self) ws = self;
    MVStore *store = [MVStore shared];
    NSMutableArray *acts = [NSMutableArray array];
    NSString *inherited = f.scriptName.length ? nil : [MVScriptRunner scriptForFolder:f];
    UIAction *none = [UIAction actionWithTitle:(inherited ? [NSString stringWithFormat:@"Theo nhóm (%@)", inherited] : @"Không dùng script")
        image:nil identifier:nil handler:^(id _) { [store setScript:nil forFolder:f]; }];
    if (!f.scriptName.length) none.state = UIMenuElementStateOn;
    [acts addObject:none];
    for (NSString *name in [MVScriptRunner availableScripts]) {
        UIAction *a = [UIAction actionWithTitle:name image:[UIImage systemImageNamed:@"curlybraces"] identifier:nil
            handler:^(id _) { [store setScript:name forFolder:f]; }];
        if ([f.scriptName isEqualToString:name]) a.state = UIMenuElementStateOn;
        [acts addObject:a];
    }
    if (store.isClient) {
        [acts addObject:[UIAction actionWithTitle:@"Chọn file .js…" image:[UIImage systemImageNamed:@"doc.badge.plus"]
            identifier:nil handler:^(id _) { [ws _pickScriptForFolder:f]; }]];
    } else if (![MVScriptRunner availableScripts].count) {
        UIAction *hint = [UIAction actionWithTitle:@"Thêm script trong Cài đặt → CopyHTPN" image:nil identifier:nil handler:^(id _) {}];
        hint.attributes = UIMenuElementAttributesDisabled;
        [acts addObject:hint];
    }
    NSString *title = [MVScriptRunner scriptForFolder:f] ? @"Script khi dán ✓" : @"Script khi dán";
    return [UIMenu menuWithTitle:title image:[UIImage systemImageNamed:@"wand.and.stars"] identifier:nil options:0 children:acts];
}

- (void)_pickScriptForFolder:(MVFolder *)f {
    _scriptFolder = f;
    NSArray *types = @[[UTType typeWithFilenameExtension:@"js"] ?: UTTypeSourceCode, UTTypePlainText, UTTypeData];
    UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:YES];
    p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    MVFolder *f = _scriptFolder;
    _scriptFolder = nil;
    if (!url || !f) return;
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSString *text = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:nil];
    if (scoped) [url stopAccessingSecurityScopedResource];
    if (!text.length) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Không đọc được file" message:@"Cần file văn bản (.js / .txt) dạng UTF-8."
                                                            preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    // SpringBoard stores it in Scripts and attaches it to the folder
    [[MVStore shared] sendCommand:@{ @"op": @"importScript", @"folder": f.uid, @"name": url.lastPathComponent ?: @"script.js", @"text": text }];
    NSString *name = url.lastPathComponent.length ? url.lastPathComponent : @"script.js";
    if (![name.pathExtension.lowercaseString isEqualToString:@"js"]) name = [[name stringByDeletingPathExtension] stringByAppendingPathExtension:@"js"];
    // local copy so it works right away in this panel
    NSString *dir = [MVScriptRunner scriptsDirectory];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    [text writeToFile:[dir stringByAppendingPathComponent:name] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    f.scriptName = name;
    [self _reload];
}

#pragma mark - Sidebar editing (delete / reorder folders)

- (BOOL)tableView:(UITableView *)tv canEditRowAtIndexPath:(NSIndexPath *)ip {
    return tv == _list || [self _folderAtRow:ip.row] != nil;
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tv editingStyleForRowAtIndexPath:(NSIndexPath *)ip {
    if (tv == _sidebar) return (!_sortMode && [self _folderAtRow:ip.row]) ? UITableViewCellEditingStyleDelete : UITableViewCellEditingStyleNone;
    return _sortItems ? UITableViewCellEditingStyleNone : UITableViewCellEditingStyleDelete;
}

- (BOOL)tableView:(UITableView *)tv shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)ip {
    if (tv == _sidebar && _sortMode) return NO;
    if (tv == _list && _sortItems) return NO;
    return tv == _list || [self _folderAtRow:ip.row] != nil;
}

- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)ip {
    if (tv == _sidebar && style == UITableViewCellEditingStyleDelete) {
        MVFolder *f = [self _folderAtRow:ip.row];
        if (f) [self _confirmDeleteFolder:f];
    }
}

- (void)tableView:(UITableView *)tv willBeginReorderingRowAtIndexPath:(NSIndexPath *)ip {
    [MVStore log:@"reorder begins at row %ld", (long)ip.row];
}
- (void)tableView:(UITableView *)tv didEndReorderingRowAtIndexPath:(NSIndexPath *)ip {
    [MVStore log:@"reorder ended at row %ld", (long)ip.row];
}

- (BOOL)tableView:(UITableView *)tv canMoveRowAtIndexPath:(NSIndexPath *)ip {
    if (tv == _list && _sortItems) return [self _canReorderList];
    if ([self _selecting]) return NO;
    if (tv == _list) return [self _canReorderList];
    return tv == _sidebar && [self _folderAtRow:ip.row] != nil;
}

// Yêu thích, no search: drag a row to put it where you want (the list is ordered by
// the time each item was saved, so moving it gives it a time between its new neighbours)
// Both tabs, no search: Yêu thích is ordered by when each item was saved, Lịch sử by copy time
// (pinned first); moving an item gives it a time between its new neighbours.
- (BOOL)_canReorderList { return !_searchBar.text.length && ![self _filtersActive]; }

- (void)_moveListItemFrom:(NSInteger)from to:(NSInteger)to {
    if (from == to || from < 0 || from >= (NSInteger)_data.count) return;
    NSMutableArray<MVItem *> *order = [_data mutableCopy];
    MVItem *moving = order[from];
    [order removeObjectAtIndex:from];
    to = MIN(MAX(to, 0), (NSInteger)order.count);
    [order insertObject:moving atIndex:to];
    BOOL fav = [self _isFavorites];
    NSDate *(^when)(MVItem *) = ^NSDate *(MVItem *i) { return fav ? (i.favoritedAt ?: i.date) : i.date; };
    // Lịch sử giữ tin ghim trên cùng: chỉ xếp lại trong nhóm cùng trạng thái ghim
    NSMutableArray<MVItem *> *line = [NSMutableArray array];
    for (MVItem *i in order) if (fav || i.pinned == moving.pinned) [line addObject:i];
    NSInteger pos = [line indexOfObject:moving];
    if (pos == NSNotFound || line.count < 2) return;
    // Thời điểm mới từ dưới lên: mỗi tin mới hơn tin ngay dưới ít nhất 1 giây (giữ được cả khi
    // ngày giờ bị làm tròn về giây). Tin nào đã đúng thứ tự thì giữ nguyên, chỉ đổi những tin cần đổi.
    NSMutableDictionary<NSString *, NSDate *> *changes = [NSMutableDictionary dictionary];
    double prev = -DBL_MAX;
    for (NSInteger k = (NSInteger)line.count - 1; k >= 0; k--) {
        MVItem *i = line[k];
        double t = floor(when(i).timeIntervalSinceReferenceDate);
        if (i == moving) t = (k + 1 < (NSInteger)line.count) ? prev + 1 : t;          // ngay trên tin bên dưới
        if (i == moving && k + 1 == (NSInteger)line.count && k > 0) t = MIN(t, floor(when(line[k - 1]).timeIntervalSinceReferenceDate) - 1);  // xuống cuối
        if (prev != -DBL_MAX && t < prev + 1) t = prev + 1;
        if (i == moving || t != floor(when(i).timeIntervalSinceReferenceDate)) changes[i.uid] = [NSDate dateWithTimeIntervalSinceReferenceDate:t];
        prev = t;
    }
    MVStore *store = [MVStore shared];
    for (MVItem *i in line) {
        NSDate *d = changes[i.uid];
        if (!d) continue;
        if (fav) [store setFavoriteDate:d forItem:i]; else [store setDate:d forItem:i];
    }
    [self _reloadListOnly];                                          // số thứ tự và thứ tự mới ngay
}

// Folders can be reordered only next to their siblings (a group among groups,
// a sub-folder inside its own group). Use "Đưa vào nhóm" to change the parent.
- (NSIndexPath *)tableView:(UITableView *)tv targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)from
       toProposedIndexPath:(NSIndexPath *)to {
    if (tv == _list) return to;
    {   // anywhere between "Tất cả" and "+/-" (the level follows where it lands)
        NSInteger r = MIN(MAX(to.row, 1), (NSInteger)_sideRows.count - 2);
        return [NSIndexPath indexPathForRow:r inSection:0];
    }
    MVFolder *moving = [self _folderAtRow:from.row];
    MVFolder *target = [self _folderAtRow:to.row];
    NSString *p1 = moving.parentID ?: @"", *p2 = target.parentID ?: @"";
    if (!target || ![p1 isEqualToString:p2]) return from;
    return to;
}

- (void)tableView:(UITableView *)tv moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    if (tv == _list) { [self _moveListItemFrom:from.row to:to.row]; return; }
    {
        MVFolder *m = [self _folderAtRow:from.row];
        NSIndexPath *dest = to;
        [MVStore log:@"move row %ld -> %ld (%@)", (long)from.row, (long)to.row, m.name];
        __weak typeof(self) ws = self;
        if (m) dispatch_async(dispatch_get_main_queue(), ^{ [ws _dropFolder:m at:dest into:NO]; });
        return;
    }
    MVStore *store = [MVStore shared];
    MVFolder *moving = [self _folderAtRow:from.row];
    MVFolder *target = [self _folderAtRow:to.row];
    if (!moving || !target || moving == target) return;
    NSMutableArray *siblings = [[store childrenOfFolder:[store folderWithID:moving.parentID]] mutableCopy];
    NSUInteger targetIdx = [siblings indexOfObject:target];
    [siblings removeObject:moving];
    if (targetIdx == NSNotFound) return;
    NSUInteger insertAt = MIN(targetIdx, siblings.count);
    [siblings insertObject:moving atIndex:insertAt];
    [store orderFolders:siblings];
    [self _rebuildSidebarRows];
}

#pragma mark - Swipe actions (item list)

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (tv != _list || _selectItems) return nil;
    MVItem *i = _data[ip.row];
    // thẻ gọn ghép chữ + tin ảnh đi kèm: vuốt là xoá / bỏ thích cả 2
    NSMutableArray<MVItem *> *unit = [NSMutableArray arrayWithObject:i];
    UITableViewCell *cell = [tv cellForRowAtIndexPath:ip];
    if ([cell isKindOfClass:MVCompactCard.class])
        for (NSString *u in ((MVCompactCard *)cell).unitUIDs) {
            MVItem *x = [[MVStore shared] itemWithUID:u];
            if (x && ![unit containsObject:x]) [unit addObject:x];
        }
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
        title:@"Xoá" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            if (unit.count > 1) [[MVStore shared] deleteItems:unit]; else [[MVStore shared] deleteItem:i];
            done(YES);
        }];
    if ([self _isFavorites]) {
        UIContextualAction *out = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
            title:@"Bỏ thích" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
                for (MVItem *x in unit) [[MVStore shared] moveItem:x toFolder:nil];
                done(YES);
            }];
        out.backgroundColor = UIColor.systemGrayColor;
        UIContextualAction *edit = [self _editActionFor:i];
        return [UISwipeActionsConfiguration configurationWithActions:(edit ? @[del, out, edit] : @[del, out])];
    }
    UIContextualAction *pin = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
        title:(i.pinned ? @"Bỏ ghim" : @"Ghim") handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            [[MVStore shared] togglePin:i]; done(YES);
        }];
    pin.backgroundColor = UIColor.systemOrangeColor;
    UIContextualAction *edit = [self _editActionFor:i];
    return [UISwipeActionsConfiguration configurationWithActions:(edit ? @[del, pin, edit] : @[del, pin])];
}

- (UIContextualAction *)_editActionFor:(MVItem *)item {
    if (item.type == MVItemTypeImage) return nil;
    __weak typeof(self) ws = self;
    UIContextualAction *edit = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
        title:@"Sửa" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            done(YES);
            [ws _editItem:item];
        }];
    edit.backgroundColor = UIColor.systemBlueColor;
    return edit;
}

- (void)_editItem:(MVItem *)item {
    [MVEditSession editItem:item hostWindow:self.view.window presenter:self.navigationController];
}

// Swipe right in Lịch sử: save to a folder
- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (tv != _list || [self _isFavorites] || _selectItems) return nil;
    MVItem *i = _data[ip.row];
    __weak typeof(self) ws = self;
    UIContextualAction *save = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
        title:@"⭐ Lưu" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            done(YES);
            [ws _pickFolderForItem:i fromView:v];
        }];
    save.backgroundColor = UIColor.systemYellowColor;
    if (i.isBundle) return [UISwipeActionsConfiguration configurationWithActions:@[save]];
    UIContextualAction *gather = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
        title:@"📦 Gom" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            done(YES);
            [ws _gatherItem:i fromView:v];
        }];
    gather.backgroundColor = UIColor.systemTealColor;
    return [UISwipeActionsConfiguration configurationWithActions:@[save, gather]];
}

// Từ khoá riêng của thư mục: tin có các từ này được gợi ý vào thư mục khi bấm Gom / Tự xếp
- (void)_editKeywords:(MVFolder *)f {
    NSArray *cur = [MVAutoSort keywordsForFolder:f];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Từ khoá · %@", f.name]
        message:@"Mỗi từ cách nhau dấu phẩy.\nVd: Nhuệ Giang, Bưu điện Hà Đông, chợ Hà Đông\nTin có các từ này sẽ được gợi ý vào thư mục này (không cần gõ dấu)."
        preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *t) {
        t.text = [cur componentsJoinedByString:@", "];
        t.placeholder = @"từ 1, từ 2, …";
        t.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(id _) {
        NSMutableArray *w = [NSMutableArray array];
        for (NSString *p in [a.textFields.firstObject.text componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@",;\n"]]) {
            NSString *x = [p stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (x.length >= 2 && ![w containsObject:x]) [w addObject:x];
        }
        [MVAutoSort saveKeywords:w forFolder:f];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

@end
