// Đóng / dán, chọn thư mục để lưu, chia sẻ, thư mục khoá, mẫu / ghi chú, chuyển tin giữa thư mục
#import "MVZaloShare.h"
#import "MVPanelController+Private.h"
#import "MVToast.h"

@implementation MVPanelController (Actions)

// Dán nhiều tin: chữ nối lại dán 1 lần, sau đó từng tin ảnh (cách nhau ~2,5 giây để kịp dán)
static void MVPasteMany(NSArray<MVItem *> *items, BOOL client) {
    MVStore *store = [MVStore shared];
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    NSMutableArray<MVItem *> *photos = [NSMutableArray array];
    MVItem *firstText = nil;
    for (MVItem *i in items) {
        if (i.type == MVItemTypeImage) { [photos addObject:i]; continue; }
        if (i.imageCount > 0) [photos addObject:i];       // tin đã gộp (chữ + ảnh): dán chữ trước, ảnh sau
        if (!i.text.length) continue;
        if (!firstText) firstText = i;
        [texts addObject:i.text];
    }
    NSString *joined = [texts componentsJoinedByString:@"\n\n"];
    double t = 0;
    if (texts.count) {
        if (client) [store pasteLocally:firstText text:joined];
        else { [UIPasteboard generalPasteboard].string = joined; notify_post(kMVNotifyPaste); }
        t = 1.2;
    }
    for (MVItem *img in photos) {
        // tin đã gộp: chỉ lấy phần ảnh (chữ đã dán ở trên), nếu không app chỉ nhận chữ
        NSMutableArray<NSNumber *> *idx = nil;
        if (img.type != MVItemTypeImage) {
            idx = [NSMutableArray array];
            for (NSUInteger k = 0; k < img.imageCount; k++) [idx addObject:@(k)];
        }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (client) {
                [[NSNotificationCenter defaultCenter] postNotificationName:@"MVArmPaste" object:nil];
                if (idx) [store pasteItem:img imageIndexes:idx]; else [store pasteItem:img text:nil];
            } else if (idx) {
                [store copyItem:img imageIndexes:idx completion:^{ notify_post(kMVNotifyPaste); }];
            } else {
                [store copyItemToPasteboard:img text:nil completion:^{ notify_post(kMVNotifyPaste); }];
            }
        });
        t += 2.5;
    }
}

- (void)_closePasting:(BOOL)paste {
    [self.view endEditing:YES];
    MVItem *pending = _pasteItem;
    NSString *pendingText = _pasteText;
    NSArray<MVItem *> *multi = _pasteMulti;
    NSArray<NSNumber *> *pendingIdx = _pasteIdx;
    _pasteItem = nil; _pasteText = nil; _pasteMulti = nil; _pasteIdx = nil;
    [MVUnlocked() removeAllObjects];      // locked folders lock again when the panel closes
    BOOL client = [MVStore shared].isClient;
    void (^finish)(void) = ^{
        if (self.onDismiss) self.onDismiss();   // in-app: restores the text field first
        if (!paste) return;
        if (multi.count) { MVPasteMany(multi, client); return; }
        if (client) {
            if (!pending) return;
            if (pendingIdx.count) { [[MVStore shared] pasteItem:pending imageIndexes:pendingIdx]; return; }   // vài ảnh đã tick
            // Text: the app pastes it itself right away. Photos need SpringBoard (full-size files).
            if (pending.type != MVItemTypeImage && !pending.isBundle) [[MVStore shared] pasteLocally:pending text:pendingText];
            else [[MVStore shared] pasteItem:pending text:pendingText];
        }
        else notify_post(kMVNotifyPaste);       // the app that tapped the keyboard button pastes
    };
    UIViewController *card = self.navigationController.parentViewController;
    if ([card isKindOfClass:MVCardContainer.class]) [(MVCardContainer *)card dismissCardWithCompletion:finish];
    else [self.navigationController dismissViewControllerAnimated:YES completion:finish];
}

// days 0 = everything (history: except pinned; favourites: all of them)
- (void)_confirmPurgeFavorites:(BOOL)fav days:(NSInteger)days {
    MVStore *store = [MVStore shared];
    NSUInteger n = fav ? [store countFavoritesUnusedForDays:days] : [store countHistoryOlderThanDays:days];
    NSString *what = fav ? @"tin Yêu thích" : @"mục Lịch sử";
    if (!n) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Không có gì để xoá"
            message:(days ? [NSString stringWithFormat:@"Không có %@ nào cũ hơn %ld ngày.", what, (long)days] : nil)
            preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    NSString *title = days ? [NSString stringWithFormat:@"Xoá %lu %@ cũ hơn %ld ngày?", (unsigned long)n, what, (long)days]
                           : [NSString stringWithFormat:@"Xoá toàn bộ %lu %@?", (unsigned long)n, what];
    NSString *msg = fav ? @"Tính từ lần cuối tin được lưu hoặc dán. Không thể hoàn tác."
                        : @"Mục đã ghim và mục trong Yêu thích được giữ lại. Không thể hoàn tác.";
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
        if (fav) [store purgeFavoritesUnusedForDays:days];
        else if (days) [store purgeHistoryOlderThanDays:days];
        else [store clearUnpinned];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_clear {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Xoá lịch sử?"
        message:@"Mục đã ghim và mục trong Yêu thích sẽ được giữ lại." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
        [[MVStore shared] clearUnpinned];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

// "+/-" row: add a folder, or enter edit mode to delete / reorder folders
- (void)_folderActionsFromView:(UIView *)source {
    if (_selectFolders) { [self _endSelection]; return; }
    if (_sidebar.isEditing) {
        if (_sortMode) { [self _setSortMode:NO]; [self _reload]; return; }
        [_sidebar setEditing:NO animated:YES];
        [self _reload];
        return;
    }
    __weak typeof(self) ws = self;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:nil message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"＋ Thư mục / nhóm mới" style:UIAlertActionStyleDefault handler:^(id _) {
        [ws _promptFolderName:nil completion:^(MVFolder *f) { gLastFolderID = f.uid; [ws _reload]; }];
    }]];
    // "+ Thư mục con trong …" for every top-level folder (Chung Cư, Nguyên Căn, MBKD…)
    for (MVFolder *group in [[MVStore shared] childrenOfFolder:nil]) {
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"＋ Thư mục con trong “%@”", group.name]
                                                  style:UIAlertActionStyleDefault handler:^(id _) {
            [MVExpanded() addObject:group.uid];
            [ws _promptFolderName:nil parent:group completion:^(MVFolder *f) { gLastFolderID = f.uid; [ws _reload]; }];
        }]];
    }
    if ([self _folders].count) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"☑︎ Chọn nhiều thư mục để xoá" style:UIAlertActionStyleDefault handler:^(id _) {
            [ws _beginSelectFolders];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"− Sắp xếp / xoá thư mục" style:UIAlertActionStyleDefault handler:^(id _) {
            __strong typeof(ws) s = ws;
            if (!s) return;
            [s->_sidebar setEditing:YES animated:YES];
            [s _rebuildSidebarRows];
            [s->_sidebar reloadData];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = source;
    sheet.popoverPresentationController.sourceRect = source.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

// ---- Gom tin chữ + tin ảnh vào cùng thư mục: chữ trước, ảnh ngay sau ----
static BOOL MVIsPhotoItem(MVItem *i) { return i.type == MVItemTypeImage; }

- (void)_gatherItem:(MVItem *)item fromView:(UIView *)source {
    BOOL wantImage = !MVIsPhotoItem(item);
    MVStore *store = [MVStore shared];
    NSMutableArray<MVItem *> *pool = [NSMutableArray array];
    for (MVItem *o in store.items) {
        if (o == item || [self _isHidden:o]) continue;
        if (wantImage ? !MVIsPhotoItem(o) : (MVIsPhotoItem(o) || o.isBundle)) continue;
        [pool addObject:o];
    }
    NSDate *t0 = item.date ?: [NSDate date];
    [pool sortUsingComparator:^NSComparisonResult(MVItem *a, MVItem *b) {   // gần lúc chép nhất trước
        double da = fabs([a.date ?: NSDate.distantPast timeIntervalSinceDate:t0]), db = fabs([b.date ?: NSDate.distantPast timeIntervalSinceDate:t0]);
        return da < db ? NSOrderedAscending : da > db ? NSOrderedDescending : NSOrderedSame;
    }];
    if (pool.count > 12) [pool removeObjectsInRange:NSMakeRange(12, pool.count - 12)];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:(wantImage ? @"Gom với tin ảnh nào?" : @"Gom với tin chữ nào?")
        message:@"Rồi chọn thư mục: chữ vào trước, ảnh ngay sau" preferredStyle:UIAlertControllerStyleActionSheet];
    static NSDateFormatter *df;
    if (!df) { df = [NSDateFormatter new]; df.dateFormat = @"HH:mm dd/MM"; }
    __weak typeof(self) ws = self;
    [pool enumerateObjectsUsingBlock:^(MVItem *o, NSUInteger idx, BOOL *stop) {
        NSNumber *n = self->_numbers[o.uid];
        NSString *what;
        if (wantImage) what = [NSString stringWithFormat:@"🖼 %lu ảnh", (unsigned long)o.imageCount];
        else {
            NSString *t = o.title.length ? o.title : [[o.text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] firstObject];
            if (t.length > 34) t = [[t substringToIndex:34] stringByAppendingString:@"…"];
            what = t ?: @"";
        }
        NSString *label = [NSString stringWithFormat:@"%@%@%@ · %@%@", idx == 0 ? @"✨ " : @"", n ? [NSString stringWithFormat:@"#%@ ", n] : @"",
                           what, [df stringFromDate:o.date], o.folderID ? @" (đã trong thư mục)" : @""];
        [sheet addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(id _) {
            MVItem *text = wantImage ? item : o, *img = wantImage ? o : item;
            dispatch_async(dispatch_get_main_queue(), ^{ [ws _pickFolderForText:text image:img fromView:source]; });
        }]];
    }];
    if (!pool.count) sheet.message = wantImage ? @"Không có tin ảnh nào" : @"Không có tin chữ nào";
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = source;
    sheet.popoverPresentationController.sourceRect = source.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)_pickFolderForText:(MVItem *)text image:(MVItem *)img fromView:(UIView *)source {
    [self _pickFolderForItems:@[ text, img ] suggestFrom:text fromView:source];
}

// Đưa các tin vào thư mục theo đúng thứ tự (cách nhau 1 giây): số thứ tự liền nhau, FBMagic ghép chữ + ảnh thành 1 căn
- (void)_pickFolderForItems:(NSArray<MVItem *> *)items suggestFrom:(MVItem *)text fromView:(UIView *)source {
    __weak typeof(self) ws = self;
    MVStore *store = [MVStore shared];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Gom %lu tin vào thư mục", (unsigned long)items.count]
        message:@"Tin chữ trước, ảnh ngay sau" preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray *tickOrder = items.count >= 2 ? [_gatherUIDs copy] : nil;
    if (tickOrder) {   // chỉ khi đúng là các tin đang tick
        NSMutableSet *want = [NSMutableSet set];
        for (MVItem *i in items) if (i.uid) [want addObject:i.uid];
        if (![want isEqualToSet:[NSSet setWithArray:tickOrder]]) tickOrder = nil;
    }
    void (^go)(MVFolder *) = ^(MVFolder *f) {
        if (!f) return;
        NSArray<MVItem *> *list = items;
        // tự gộp theo thứ tự tick: 1-2, 3-4, 5-6… (1 tin chữ + 1 tin ảnh trong mỗi cặp → 1 tin gộp)
        if (gMVGomMergePairs && tickOrder.count >= 2) {
            NSMutableSet *gone = [NSMutableSet set];
            NSUInteger merged = 0;
            for (NSUInteger k = 0; k + 1 < tickOrder.count; k += 2) {
                MVItem *a = [store itemWithUID:tickOrder[k]], *b = [store itemWithUID:tickOrder[k + 1]];
                if (!a || !b) continue;
                MVItem *txt = a.type != MVItemTypeImage ? a : b, *img = txt == a ? b : a;
                if (txt.type == MVItemTypeImage || img.type != MVItemTypeImage || !img.imageCount) continue;
                if ([ws _compactMergeText:txt images:@[ img ]]) { [gone addObject:img.uid]; merged++; }
            }
            if (gone.count) {
                NSMutableArray *keep = [NSMutableArray array];
                for (NSString *uid in tickOrder) {   // giữ thứ tự tick
                    MVItem *i = [gone containsObject:uid] ? nil : [store itemWithUID:uid];
                    if (i) [keep addObject:i];
                }
                list = keep;
            }
            if (merged) [MVToast showCopyText:[NSString stringWithFormat:@"🧩 Đã gộp %lu cặp chữ + ảnh", (unsigned long)merged] images:0];
        }
        NSTimeInterval t = floor([NSDate date].timeIntervalSinceReferenceDate);
        [list enumerateObjectsUsingBlock:^(MVItem *i, NSUInteger k, BOOL *stop) {
            [store moveItem:i toFolder:f];
            [store setFavoriteDate:[NSDate dateWithTimeIntervalSinceReferenceDate:t + k] forItem:i];
        }];
        [[UIImpactFeedbackGenerator new] impactOccurred];
        __strong typeof(ws) s = ws;
        if (s) { [s->_gatherUIDs removeAllObjects]; [s _updateGatherBar]; [s _reloadListOnly]; }
    };
    void (^add)(MVFolder *, NSString *) = ^(MVFolder *f, NSString *label) {
        [sheet addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(id _) { go(f); }]];
    };
    MVItem *probe = text.type == MVItemTypeImage ? nil : text;
    if (!probe) for (MVItem *i in items) if (i.type != MVItemTypeImage) { probe = i; break; }
    NSArray *sugs = probe ? [MVAutoSort suggestionsFor:probe limit:3] : @[];
    if (sugs.count) {
        NSMutableString *msg = [NSMutableString stringWithString:@"Tin chữ trước, ảnh ngay sau\n"];
        for (NSDictionary *g in sugs) [msg appendFormat:@"\n✨ %@ — %@", [g[@"folder"] name], g[@"why"]];
        sheet.message = msg;
    }
    for (NSDictionary *g in sugs)
        add(g[@"folder"], [NSString stringWithFormat:@"✨ %@  ·  %@%%", [g[@"folder"] name], g[@"score"]]);
    for (MVFolder *f in MVStarFolders()) add(f, [@"⭐ " stringByAppendingString:f.name]);
    if (!sugs.count) {
        MVFolder *sug = [store suggestedFolderForItem:text];
        if (sug) add(sug, [@"✨ Gợi ý: " stringByAppendingString:sug.name]);
    }
    for (MVFolder *top in [store childrenOfFolder:nil]) {
        add(top, top.name);
        for (MVFolder *c in [store childrenOfFolder:top]) add(c, [@"    ↳ " stringByAppendingString:c.name]);
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"＋ Thư mục mới…" style:UIAlertActionStyleDefault handler:^(id _) {
        [ws _promptFolderName:nil completion:^(MVFolder *f) { go(f); }];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = source;
    sheet.popoverPresentationController.sourceRect = source.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

// Pick a folder for an item (used by swipe "Lưu" in Lịch sử)
- (void)_pickFolderForItem:(MVItem *)item fromView:(UIView *)source {
    __weak typeof(self) ws = self;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Lưu vào Yêu thích" message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    MVStore *store = [MVStore shared];
    void (^add)(MVFolder *, NSString *) = ^(MVFolder *f, NSString *label) {
        NSString *title = [item.folderID isEqualToString:f.uid] ? [@"✓ " stringByAppendingString:label] : label;
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(id _) {
            [store moveItem:item toFolder:f];
        }]];
    };
    MVFolder *sug = [store suggestedFolderForItem:item];
    if (sug) add(sug, [@"✨ Gợi ý: " stringByAppendingString:sug.name]);
    for (MVFolder *f in MVStarFolders()) add(f, [@"⭐ " stringByAppendingString:f.name]);
    for (MVFolder *top in [store childrenOfFolder:nil]) {
        add(top, top.name);
        for (MVFolder *c in [store childrenOfFolder:top]) add(c, [@"    ↳ " stringByAppendingString:c.name]);
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"＋ Thư mục mới…" style:UIAlertActionStyleDefault handler:^(id _) {
        [ws _promptFolderName:nil completion:^(MVFolder *f) { [[MVStore shared] moveItem:item toFolder:f]; }];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = source;
    sheet.popoverPresentationController.sourceRect = source.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

// New folder inside a group (parent nil = top level)
- (void)_promptFolderName:(MVFolder *)folder parent:(MVFolder *)parent completion:(void (^)(MVFolder *))completion {
    _newFolderParent = parent;
    __weak typeof(self) ws = self;
    [self _promptFolderName:folder completion:^(MVFolder *f) {
        __strong typeof(ws) s = ws;
        if (s) s->_newFolderParent = nil;
        if (completion) completion(f);
    }];
}

// "NC - Trung Văn, Nguyễn Văn Lộc, Hà Trì" -> NC - Trung Văn, NC - Nguyễn Văn Lộc, NC - Hà Trì.
// The prefix ("NC - ") is taken from the first name; names that have their own " - " keep it.
// Returns the first folder created.
- (MVFolder *)_createFoldersFrom:(NSString *)input {
    MVStore *store = [MVStore shared];
    MVFolder *parent = _newFolderParent;
    _newFolderParent = nil;
    NSMutableArray *names = [NSMutableArray array];
    for (NSString *part in [input componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@",;\n"]]) {
        NSString *t = [part stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (t.length) [names addObject:t];
    }
    if (!names.count) return nil;
    NSString *prefix = @"";
    NSRange dash = [names[0] rangeOfString:@" - "];
    if (dash.location != NSNotFound && dash.location > 0) prefix = [names[0] substringToIndex:NSMaxRange(dash)];
    MVFolder *first = nil;
    for (NSUInteger k = 0; k < names.count; k++) {
        NSString *name = names[k];
        if (k > 0 && prefix.length && [name rangeOfString:@" - "].location == NSNotFound) name = [prefix stringByAppendingString:name];
        // skip a name that already exists in the same place
        BOOL exists = NO;
        for (MVFolder *f in [store childrenOfFolder:parent])
            if ([[MVStore normalize:f.name] isEqualToString:[MVStore normalize:name]]) { exists = YES; if (!first) first = f; }
        if (exists) continue;
        MVFolder *f = [store addFolderNamed:name];
        if (f && parent) [store setParent:parent forFolder:f];
        if (!first) first = f;
    }
    return first;
}

// "Chia sẻ": the photos (and the text of a bundle) to any app through the share sheet.
// In an app the full-size photos come from SpringBoard first.
- (void)_shareItem:(MVItem *)item fromView:(UIView *)source { [self _shareItems:@[ item ] fromView:source]; }

// Chia sẻ 1 hoặc nhiều tin: chữ (tin chữ / tin gộp) nối lại, rồi ảnh của tất cả theo thứ tự
- (void)_shareItems:(NSArray<MVItem *> *)items fromView:(UIView *)source { [self _shareItems:items fromView:source toChat:nil]; }

// toChat: "Gửi HD" — mở thẳng màn Chia sẻ của app (Zalo…), tự gõ tên cuộc trò chuyện
- (void)_shareItems:(NSArray<MVItem *> *)items fromView:(UIView *)source toChat:(NSString *)chat {
    MVStore *store = [MVStore shared];
    for (MVItem *i in items) if (i.imageCount) [store requestFullImagesForItem:i];
    UIAlertController *wait = nil;
    if (store.isClient) {
        wait = [UIAlertController alertControllerWithTitle:@"Đang chuẩn bị ảnh…" message:nil preferredStyle:UIAlertControllerStyleAlert];
        [self presentViewController:wait animated:YES completion:nil];
    }
    __weak typeof(self) ws = self;
    __block NSInteger tries = 0;
    __block void (^step)(void);
    __block __weak void (^weakStep)(void);
    step = ^{
        __strong typeof(ws) s = ws;
        if (!s) return;
        NSMutableArray *files = [NSMutableArray array];
        BOOL ready = YES;
        NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"CopyHTPN-share"];
        if (tries == 0) [[NSFileManager defaultManager] removeItemAtPath:dir error:nil];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        NSUInteger num = 0;
        for (MVItem *item in items) {
            for (NSUInteger k = 0; k < item.imageCount && ready; k++) @autoreleasepool {
                NSString *p = [dir stringByAppendingFormat:@"/anh-%02lu.jpg", (unsigned long)++num];
                if (![[NSFileManager defaultManager] fileExistsAtPath:p]) {
                    UIImage *img = [store fullImageForItem:item index:k];
                    if (!img) { ready = NO; break; }
                    [UIImageJPEGRepresentation(img, 0.9) writeToFile:p atomically:YES];
                }
                [files addObject:[NSURL fileURLWithPath:p]];
            }
            if (!ready) break;
        }
        if (!ready && ++tries < 60) {   // up to ~15 s
            void (^again)(void) = weakStep;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (again) again(); });
            return;
        }
        void (^present)(void) = ^{
            NSMutableArray<NSString *> *texts = [NSMutableArray array];
            for (MVItem *item in items) if (item.type != MVItemTypeImage && item.text.length) [texts addObject:item.text];
            if (!files.count && !texts.count) {
                UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Không lấy được ảnh" message:@"Thử lại sau giây lát."
                                                                    preferredStyle:UIAlertControllerStyleAlert];
                [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
                [s presentViewController:a animated:YES completion:nil];
                return;
            }
            if (chat) {   // Gửi HD: đóng bảng, mở thẳng màn Chia sẻ của app trên màn hình chat
                NSString *joined = [texts componentsJoinedByString:@"\n\n"];
                NSArray *fs = [files copy];
                UIViewController *host = s.view.window.rootViewController ?: s;
                [s closePanel];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    UIWindow *w = nil;
                    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes)
                        if ([sc isKindOfClass:UIWindowScene.class]) for (UIWindow *x in ((UIWindowScene *)sc).windows)
                            if (!x.hidden && x.windowLevel == UIWindowLevelNormal && ![NSStringFromClass(x.class) hasPrefix:@"MV"] && (x.isKeyWindow || !w)) w = x;
                    UIViewController *top = w.rootViewController ?: host;
                    while (top.presentedViewController && !top.presentedViewController.isBeingDismissed) top = top.presentedViewController;
                    if ([MVZaloShare presentText:joined files:fs toChat:chat from:top]) return;
                    // không mở thẳng được: bảng chia sẻ thường, phần tự gõ tên vẫn chạy khi chọn app
                    [MVZaloShare rememberChat:chat];
                    NSMutableArray *th = [NSMutableArray array];
                    if (joined.length) [th addObject:joined];
                    [th addObjectsFromArray:fs];
                    UIActivityViewController *sh = [[UIActivityViewController alloc] initWithActivityItems:th applicationActivities:nil];
                    sh.popoverPresentationController.sourceView = top.view;
                    sh.popoverPresentationController.sourceRect = top.view.bounds;
                    [top presentViewController:sh animated:YES completion:nil];
                });
                return;
            }
            NSMutableArray *things = [NSMutableArray array];
            if (texts.count) [things addObject:[texts componentsJoinedByString:@"\n\n"]];
            [things addObjectsFromArray:files];
            UIActivityViewController *sh = [[UIActivityViewController alloc] initWithActivityItems:things applicationActivities:nil];
            sh.popoverPresentationController.sourceView = source ?: s.view;
            sh.popoverPresentationController.sourceRect = (source ?: s.view).bounds;
            [s presentViewController:sh animated:YES completion:nil];
        };
        if (s.presentedViewController) [s.presentedViewController dismissViewControllerAnimated:NO completion:present];
        else present();
    };
    weakStep = step;
    dispatch_async(dispatch_get_main_queue(), step);
    (void)wait;
}

// "Số điện thoại": the numbers in the text, each with copy / call / Zalo
- (UIMenu *)_phoneMenuFor:(MVItem *)item {
    NSArray *phones = [MVStore phoneNumbersInText:item.text];
    NSMutableArray *kids = [NSMutableArray array];
    for (NSString *p in phones) {
        NSString *pretty = p.length == 10 ? [NSString stringWithFormat:@"%@ %@ %@", [p substringToIndex:4], [p substringWithRange:NSMakeRange(4, 3)], [p substringFromIndex:7]] : p;
        UIAction *copy = [UIAction actionWithTitle:@"Sao chép" image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(id _) {
            [UIPasteboard generalPasteboard].string = p;
        }];
        UIAction *call = [UIAction actionWithTitle:@"Gọi" image:[UIImage systemImageNamed:@"phone"] identifier:nil handler:^(id _) {
            [[UIApplication sharedApplication] openURL:[NSURL URLWithString:[@"tel:" stringByAppendingString:p]] options:@{} completionHandler:nil];
        }];
        UIAction *zalo = [UIAction actionWithTitle:@"Mở Zalo" image:[UIImage systemImageNamed:@"message"] identifier:nil handler:^(id _) {
            [[UIApplication sharedApplication] openURL:[NSURL URLWithString:[@"https://zalo.me/" stringByAppendingString:p]] options:@{} completionHandler:nil];
        }];
        [kids addObject:[UIMenu menuWithTitle:pretty image:[UIImage systemImageNamed:@"phone.circle"] identifier:nil options:0 children:@[copy, call, zalo]]];
    }
    if (phones.count) {
        [kids addObject:[UIAction actionWithTitle:@"Lưu số vào Ghi chú" image:[UIImage systemImageNamed:@"note.text.badge.plus"] identifier:nil
            handler:^(id _) { [[MVStore shared] addPhonesToNote:item]; }]];
    } else {
        UIAction *none = [UIAction actionWithTitle:@"Không thấy số điện thoại" image:nil identifier:nil handler:^(id _) {}];
        none.attributes = UIMenuElementAttributesDisabled;
        [kids addObject:none];
    }
    NSString *title = phones.count ? [NSString stringWithFormat:@"Tách số điện thoại (%lu)", (unsigned long)phones.count] : @"Tách số điện thoại";
    return [UIMenu menuWithTitle:title image:[UIImage systemImageNamed:@"phone.badge.plus"] identifier:nil options:0 children:kids];
}

// Asks for a folder name. folder == nil -> create; otherwise rename. completion gets the folder.
- (void)_promptFolderName:(MVFolder *)folder completion:(void (^)(MVFolder *))completion {
    if ([MVStore shared].isClient) { [self _alertFolderName:folder completion:completion]; return; }
    NSString *clip = [self _clipboardName];
    NSString *other = clip.length ? [NSString stringWithFormat:@"Dùng chữ đã copy: \"%@\"", clip] : nil;
    [MVTextPrompt showWithTitle:(folder ? @"Đổi tên thư mục" : (_newFolderParent ? [NSString stringWithFormat:@"Thư mục con trong “%@”", _newFolderParent.name] : @"Thư mục mới"))
                        message:(folder ? nil : @"Tạo nhiều thư mục: cách nhau bằng dấu phẩy, VD: NC - Trung Văn, Nguyễn Văn Lộc, Hà Trì") placeholder:@"VD: CC - MỖ LAO"
                           text:folder.name okButton:@"Lưu" otherButton:other
                     hideWindow:self.view.window
                     completion:^(NSInteger button, NSString *text) {
        if (button == 1) return;
        NSString *name = (button == 2) ? clip : text;
        MVFolder *f = folder;
        if (f) [[MVStore shared] renameFolder:f to:name];
        else f = [self _createFoldersFrom:name];
        if (f && completion) completion(f);
    }];
}

#pragma mark - Locked folders

// Hidden: inside a locked folder (or group) that wasn't opened with the PIN yet
- (BOOL)_isHidden:(MVItem *)i {
    if (!gLockPIN || !i.folderID) return NO;
    MVStore *store = [MVStore shared];
    MVFolder *f = [store folderWithID:i.folderID];
    if (![store isFolderLocked:f]) return NO;
    MVFolder *lockedOne = f.locked ? f : [store folderWithID:f.parentID];
    return ![MVUnlocked() containsObject:lockedOne.uid];
}

- (BOOL)_folderNeedsPIN:(MVFolder *)f {
    if (!gLockPIN || !f) return NO;
    MVStore *store = [MVStore shared];
    if (![store isFolderLocked:f]) return NO;
    MVFolder *lockedOne = f.locked ? f : [store folderWithID:f.parentID];
    return ![MVUnlocked() containsObject:lockedOne.uid];
}

- (void)_askPINFor:(MVFolder *)f then:(void (^)(void))next {
    MVStore *store = [MVStore shared];
    MVFolder *lockedOne = f.locked ? f : [store folderWithID:f.parentID];
    __weak typeof(self) ws = self;
    [self _askTitle:[NSString stringWithFormat:@"🔒 %@", lockedOne.name] message:@"Nhập mã khoá thư mục"
             fields:@[@"Mã khoá"] values:@[@""] secure:YES completion:^(NSArray<NSString *> *v) {
        if ([v.firstObject isEqualToString:gLockPIN]) {
            [MVUnlocked() addObject:lockedOne.uid];
            if (next) next();
        } else if (v) {
            [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeError];
            UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Sai mã" message:nil preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
            [ws presentViewController:a animated:YES completion:nil];
        }
    }];
}

// One or more text fields; completion gets nil when cancelled.
// In an app: normal alert (real keyboard). In SpringBoard: the system prompt.
- (void)_askTitle:(NSString *)title message:(NSString *)message fields:(NSArray<NSString *> *)fields
           values:(NSArray<NSString *> *)values secure:(BOOL)secure completion:(void (^)(NSArray<NSString *> *))completion {
    if ([MVStore shared].isClient) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
        for (NSUInteger k = 0; k < fields.count; k++) {
            [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
                tf.placeholder = fields[k];
                tf.text = k < values.count ? values[k] : nil;
                tf.secureTextEntry = secure;
                if (secure) tf.keyboardType = UIKeyboardTypeNumberPad;
                tf.clearButtonMode = UITextFieldViewModeWhileEditing;
                tf.autocapitalizationType = UITextAutocapitalizationTypeSentences;
            }];
        }
        [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:^(id _) { if (completion) completion(nil); }]];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(id _) {
            NSMutableArray *out = [NSMutableArray array];
            for (UITextField *tf in a.textFields) [out addObject:tf.text ?: @""];
            if (completion) completion(out);
        }]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    [MVTextPrompt showWithTitle:title message:message fields:fields values:values secure:secure okButton:@"OK"
                     hideWindow:self.view.window completion:^(NSInteger button, NSArray<NSString *> *texts) {
        if (completion) completion(button == 0 ? texts : nil);
    }];
}

#pragma mark - Templates, notes, shortcuts, bundles

// "{ô}" fields -> asks for each value, returns the filled text
- (void)_fillTemplate:(MVItem *)item completion:(void (^)(NSString *filled))completion {
    NSArray<NSString *> *fields = item.templateFields;
    NSMutableArray *vals = [NSMutableArray array];
    for (NSString *f in fields) [vals addObject:MVFieldMemory()[f] ?: @""];
    [self _askTitle:(item.title.length ? item.title : @"Điền mẫu") message:@"Điền các ô rồi bấm OK để dán"
             fields:fields values:vals secure:NO completion:^(NSArray<NSString *> *v) {
        if (!v) return;
        NSString *text = item.text;
        for (NSUInteger k = 0; k < fields.count && k < v.count; k++) {
            MVFieldMemory()[fields[k]] = v[k];
            text = [text stringByReplacingOccurrencesOfString:[NSString stringWithFormat:@"{%@}", fields[k]] withString:v[k]];
        }
        completion(text);
    }];
}

- (void)_noteItem:(MVItem *)item {
    [self _askTitle:@"Ghi chú riêng" message:@"Chỉ bạn thấy, không bị dán ra ngoài. Để trống để xoá."
             fields:@[@"VD: Chủ nhà A. Hùng 09xx, giá gốc 7tr5"] values:@[item.note ?: @""] secure:NO
         completion:^(NSArray<NSString *> *v) { if (v) [[MVStore shared] updateItem:item note:v.firstObject]; }];
}

- (void)_shortcutItem:(MVItem *)item {
    [self _askTitle:@"Cụm từ dán nhanh" message:@"Gõ cụm này vào ô tìm kiếm, mục sẽ hiện đầu tiên. Để trống để xoá."
             fields:@[@"VD: sdt, stk, dc"] values:@[item.shortcut ?: @""] secure:NO
         completion:^(NSArray<NSString *> *v) { if (v) [[MVStore shared] updateItem:item shortcut:v.firstObject]; }];
}

// Pick the other half of a bundle: photos for a text, or a text for photos
- (void)_attachFor:(MVItem *)item fromView:(UIView *)source {
    BOOL wantImages = item.type != MVItemTypeImage;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:(wantImages ? @"Gộp ảnh nào vào tin này?" : @"Gộp ảnh vào tin nào?")
        message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    static NSDateFormatter *df;
    if (!df) { df = [NSDateFormatter new]; df.dateFormat = @"HH:mm dd/MM"; }
    NSUInteger n = 0;
    // Only Yêu thích, and only the folder being viewed (a group includes its sub-folders;
    // "Tất cả" = every favourite). Numbered like the list, newest first.
    MVStore *store = [MVStore shared];
    MVFolder *scopeFolder = [store folderWithID:gLastFolderID];
    NSArray *pool = [store itemsWithFilter:(scopeFolder ? MVFilterFolder : MVFilterAll) folder:scopeFolder
                             favoritesOnly:YES query:nil];
    NSArray *chrono = [pool sortedArrayUsingComparator:^NSComparisonResult(MVItem *a, MVItem *b) { return MVCompareFavOrder(a, b); }];
    NSMutableDictionary *num = [NSMutableDictionary dictionary];
    [chrono enumerateObjectsUsingBlock:^(MVItem *i, NSUInteger idx, BOOL *stop) { num[i.uid] = @(idx + 1); }];
    if (scopeFolder) sheet.title = [NSString stringWithFormat:@"%@ — %@", sheet.title, scopeFolder.name];
    for (MVItem *o in chrono.reverseObjectEnumerator) {
        if (o == item || [self _isHidden:o]) continue;
        if (wantImages ? o.type != MVItemTypeImage : (o.type == MVItemTypeImage || o.isBundle)) continue;
        NSString *label;
        if (wantImages) label = [NSString stringWithFormat:@"🖼 %@%lu ảnh · %@", o.title.length ? [o.title stringByAppendingString:@" · "] : @"",
                                 (unsigned long)o.imageCount, [df stringFromDate:o.date]];
        else {
            NSString *t = o.title.length ? o.title : [[o.text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] firstObject];
            if (t.length > 38) t = [[t substringToIndex:38] stringByAppendingString:@"…"];
            label = t ?: @"";
        }
        label = [NSString stringWithFormat:@"%@. %@", num[o.uid], label];
        MVItem *text = wantImages ? item : o, *img = wantImages ? o : item;
        [sheet addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(id _) {
            [[MVStore shared] attachImagesOf:img toItem:text];
        }]];
        if (++n >= 40) break;
    }
    if (!n) sheet.message = wantImages ? @"Thư mục này chưa có mục ảnh nào trong Yêu thích. Lưu ảnh vào thư mục trước rồi gộp."
                                       : @"Thư mục này chưa có tin chữ nào trong Yêu thích.";
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = source ?: self.view;
    sheet.popoverPresentationController.sourceRect = (source ?: self.view).bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

// "Đặt tên" for an item; empty name removes it
- (void)_nameItem:(MVItem *)item {
    void (^save)(NSString *) = ^(NSString *name) { [[MVStore shared] updateItem:item title:name]; };
    if ([MVStore shared].isClient) { // inside an app: normal alert, real keyboard
        UIAlertController *a = [UIAlertController alertControllerWithTitle:(item.title.length ? @"Đổi tên mục" : @"Đặt tên mục")
            message:@"Để trống để xoá tên" preferredStyle:UIAlertControllerStyleAlert];
        [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = @"VD: Nhà Ngõ 2 Quang Trung";
            tf.text = item.title;
            tf.clearButtonMode = UITextFieldViewModeWhileEditing;
            tf.autocapitalizationType = UITextAutocapitalizationTypeSentences;
        }];
        [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(id _) {
            save(a.textFields.firstObject.text);
        }]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    [MVTextPrompt showWithTitle:(item.title.length ? @"Đổi tên mục" : @"Đặt tên mục")
                        message:@"Để trống để xoá tên" placeholder:@"VD: Nhà Ngõ 2 Quang Trung"
                           text:item.title okButton:@"Lưu" otherButton:nil
                     hideWindow:self.view.window
                     completion:^(NSInteger button, NSString *text) { if (button == 0) save(text); }];
}

// Inside an app the normal alert with a text field gets the real keyboard
- (void)_alertFolderName:(MVFolder *)folder completion:(void (^)(MVFolder *))completion {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:(folder ? @"Đổi tên thư mục" : @"Thư mục mới")
        message:(folder ? nil : @"Tạo nhiều thư mục: cách nhau bằng dấu phẩy\nVD: NC - Trung Văn, Nguyễn Văn Lộc, Hà Trì") preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"VD: CC - MỖ LAO";
        tf.text = folder.name;
        tf.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(id _) {
        NSString *name = a.textFields.firstObject.text;
        MVFolder *f = folder;
        if (f) [[MVStore shared] renameFolder:f to:name];
        else f = [self _createFoldersFrom:name];
        if (f && completion) completion(f);
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

// First line of the current clipboard text, trimmed to a folder-name length
- (NSString *)_clipboardName {
    NSString *t = [UIPasteboard generalPasteboard].string;
    t = [[t componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] firstObject];
    t = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (t.length > 40) t = [[t substringToIndex:40] stringByAppendingString:@"…"];
    return t;
}

#pragma mark - Chuyển tin giữa các thư mục

// Run `next` once the folder (or its group) is open: asks the PIN if it is locked
- (void)_unlock:(MVFolder *)f then:(void (^)(void))next {
    if ([self _folderNeedsPIN:f]) [self _askPINFor:f then:next];
    else next();
}

- (void)_alert:(NSString *)title message:(NSString *)msg {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

// Folder long-press → "Chuyển tin sang thư mục khác…": pick where to, then move or copy
- (void)_transferFromFolder:(MVFolder *)from fromView:(UIView *)source {
    __weak typeof(self) ws = self;
    [self _unlock:from then:^{
        MVStore *store = [MVStore shared];
        NSUInteger n = [store itemsDirectlyInFolder:from].count;
        if (!n) {
            [ws _alert:[NSString stringWithFormat:@"“%@” không có tin nào", from.name]
               message:([store childrenOfFolder:from].count ? @"Chỉ chuyển được tin nằm trực tiếp trong nhóm. Hãy chọn từng thư mục con." : nil)];
            return;
        }
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Chuyển %lu tin từ “%@” sang…", (unsigned long)n, from.name]
            message:([store childrenOfFolder:from].count ? @"Chỉ tin nằm trực tiếp trong nhóm, không gồm thư mục con." : nil)
            preferredStyle:UIAlertControllerStyleActionSheet];
        void (^add)(MVFolder *, NSString *) = ^(MVFolder *f, NSString *label) {
            if ([f.uid isEqualToString:from.uid]) return;
            [sheet addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(id _) {
                [ws _unlock:f then:^{ [ws _askTransferFrom:from to:f count:n]; }];
            }]];
        };
        for (MVFolder *top in [store childrenOfFolder:nil]) {
            add(top, top.name);
            for (MVFolder *c in [store childrenOfFolder:top]) add(c, [@"    ↳ " stringByAppendingString:c.name]);
        }
        [sheet addAction:[UIAlertAction actionWithTitle:@"＋ Thư mục mới…" style:UIAlertActionStyleDefault handler:^(id _) {
            [ws _promptFolderName:nil completion:^(MVFolder *f) { if (f) [ws _askTransferFrom:from to:f count:n]; }];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        sheet.popoverPresentationController.sourceView = source;
        sheet.popoverPresentationController.sourceRect = source.bounds;
        [ws presentViewController:sheet animated:YES completion:nil];
    }];
}

// Move or copy? (asked every time)
- (void)_askTransferFrom:(MVFolder *)from to:(MVFolder *)to count:(NSUInteger)n {
    __weak typeof(self) ws = self;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"%lu tin: “%@” → “%@”", (unsigned long)n, from.name, to.name]
        message:@"Di chuyển: tin rời khỏi thư mục cũ.\nSao chép: thư mục cũ giữ nguyên, thư mục mới có thêm bản sao."
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Di chuyển" style:UIAlertActionStyleDefault handler:^(id _) {
        MVStore *store = [MVStore shared];
        NSUInteger done = [store transferItemsFromFolder:from toFolder:to copy:NO];
        gLastFolderID = to.uid; [ws _reload];
        if (!done) return;
        // the old folder is empty now: delete it?
        if ([store itemsDirectlyInFolder:from].count || ![store folderWithID:from.uid]) return;
        BOOL group = [store childrenOfFolder:from].count > 0;
        UIAlertController *q = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Đã chuyển %lu tin. Xoá thư mục “%@”?", (unsigned long)done, from.name]
            message:(group ? @"Thư mục đã trống. Các thư mục con được giữ lại (đưa ra cấp trên cùng)." : @"Thư mục đã trống. Có thể khôi phục trong Thùng rác 7 ngày.")
            preferredStyle:UIAlertControllerStyleAlert];
        [q addAction:[UIAlertAction actionWithTitle:@"Giữ lại" style:UIAlertActionStyleCancel handler:nil]];
        [q addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
            [[MVStore shared] deleteFolder:from];
            [ws _reload];
        }]];
        [ws presentViewController:q animated:YES completion:nil];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Sao chép" style:UIAlertActionStyleDefault handler:^(id _) {
        NSUInteger done = [[MVStore shared] transferItemsFromFolder:from toFolder:to copy:YES];
        gLastFolderID = to.uid; [ws _reload];
        if (done) [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_confirmDeleteFolder:(MVFolder *)folder {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Xoá \"%@\"?", folder.name]
        message:([[MVStore shared] childrenOfFolder:folder].count ? @"Các thư mục con được giữ lại (đưa ra cấp trên cùng). Mục nằm trực tiếp trong nhóm trở về Lịch sử." : @"Nội dung bên trong không bị xoá, chỉ trở về Lịch sử.") preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
        [[MVStore shared] deleteFolder:folder];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

@end
