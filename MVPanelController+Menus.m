// Menu nhấn giữ, preview tối, kéo thả tin vào thư mục
#import "MVCompactCard.h"
#import "MVListingScore.h"
#import "MVPanelController+Private.h"
#import "MVPhotoEnhance.h"
#import "MVHopDong.h"
#import "MVPriceChange.h"
#import "MVItemMenu.h"

BOOL gMVMenuNoCustom = NO;   // đang chỉ lấy UIMenu (nút ⋯ trên thẻ): không mở menu riêng

@implementation MVPanelController (Menus)

#pragma mark - Long-press menus

- (UIContextMenuConfiguration *)tableView:(UITableView *)tv contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)ip point:(CGPoint)pt {
    __weak typeof(self) ws = self;

    if ([self _selecting]) return nil;
    if (tv == _list && [self _inKho]) return nil;                      // kho: giữ lâu = xem tin gốc
    if (tv == _list) {                                                 // ô vuông đầu tin chữ có menu riêng (gọi / mở / chép)
        UITableViewCell *cell = [tv cellForRowAtIndexPath:ip];
        if ([cell isKindOfClass:MVCompactCard.class] && [(MVCompactCard *)cell kindTileContainsPoint:[tv convertPoint:pt toView:cell]]) return nil;
    }
    // Sidebar folder: rename / delete
    if (tv == _sidebar) {
        MVFolder *f = [self _folderAtRow:ip.row];
        if (!f || tv.isEditing) return nil;
        return [UIContextMenuConfiguration configurationWithIdentifier:ip previewProvider:nil
            actionProvider:^UIMenu *(NSArray *s) {
                MVStore *store = [MVStore shared];
                NSMutableArray *menu = [NSMutableArray array];
                BOOL starred = MVIsStar(f);
                [menu addObject:[UIAction actionWithTitle:starred ? @"Bỏ ⭐ hay dùng" : @"⭐ Đánh dấu hay dùng" image:[UIImage systemImageNamed:starred ? @"star.slash" : @"star.fill"]
                    identifier:nil handler:^(id _) { MVToggleStar(f); __strong typeof(ws) s2 = ws; [s2->_sidebar reloadData]; }]];
                [menu addObject:[UIAction actionWithTitle:@"Đổi tên" image:[UIImage systemImageNamed:@"pencil"]
                    identifier:nil handler:^(id _) { [ws _promptFolderName:f completion:nil]; }]];
                NSUInteger kwn = [MVAutoSort keywordsForFolder:f].count;
                [menu addObject:[UIAction actionWithTitle:(kwn ? [NSString stringWithFormat:@"Từ khoá… (%lu)", (unsigned long)kwn] : @"Từ khoá…")
                    image:[UIImage systemImageNamed:@"tag"] identifier:nil handler:^(id _) { [ws _editKeywords:f]; }]];
                BOOL isChild = f.parentID && [store folderWithID:f.parentID];
                BOOL isGroup = [store childrenOfFolder:f].count > 0;
                if (!isChild) {
                    [menu addObject:[UIAction actionWithTitle:@"Thư mục con mới…" image:[UIImage systemImageNamed:@"folder.badge.plus"]
                        identifier:nil handler:^(id _) {
                            [MVExpanded() addObject:f.uid];
                            [ws _promptFolderName:nil parent:f completion:^(MVFolder *nf) { gLastFolderID = nf.uid; [ws _reload]; }];
                        }]];
                }
                if (!isGroup) {
                    // put this folder inside a group (or take it out)
                    NSMutableArray *targets = [NSMutableArray array];
                    for (MVFolder *g in [store childrenOfFolder:nil]) {
                        if (g == f) continue;
                        UIAction *a = [UIAction actionWithTitle:g.name image:[UIImage systemImageNamed:@"folder"] identifier:nil
                            handler:^(id _) { [MVExpanded() addObject:g.uid]; [store setParent:g forFolder:f]; }];
                        if ([f.parentID isEqualToString:g.uid]) a.state = UIMenuElementStateOn;
                        [targets addObject:a];
                    }
                    [targets addObject:[UIAction actionWithTitle:@"Nhóm mới…" image:[UIImage systemImageNamed:@"folder.badge.plus"]
                        identifier:nil handler:^(id _) {
                            [ws _promptFolderName:nil parent:nil completion:^(MVFolder *g) {
                                [MVExpanded() addObject:g.uid]; [store setParent:g forFolder:f];
                            }];
                        }]];
                    if (isChild) {
                        [targets addObject:[UIAction actionWithTitle:@"Ra ngoài (cấp trên cùng)" image:[UIImage systemImageNamed:@"arrow.up.left"]
                            identifier:nil handler:^(id _) { [store setParent:nil forFolder:f]; }]];
                    }
                    [menu addObject:[UIMenu menuWithTitle:@"Đưa vào nhóm" image:[UIImage systemImageNamed:@"folder.fill.badge.plus"]
                                               identifier:nil options:0 children:targets]];
                }
                if (!isChild) {
                    NSMutableArray *colors = [NSMutableArray array];
                    UIAction *autoC = [UIAction actionWithTitle:@"Tự động" image:nil identifier:nil
                        handler:^(id _) { [store setColorIndex:-1 forFolder:f]; }];
                    if (f.colorIndex < 0) autoC.state = UIMenuElementStateOn;
                    [colors addObject:autoC];
                    for (NSInteger k = 0; k < 8; k++) {
                        UIImage *dotImg = [[UIImage systemImageNamed:@"circle.fill"] imageWithTintColor:MVGroupColor(k) renderingMode:UIImageRenderingModeAlwaysOriginal];
                        UIAction *a = [UIAction actionWithTitle:MVGroupColorNames()[k] image:dotImg identifier:nil
                            handler:^(id _) { [store setColorIndex:k forFolder:f]; }];
                        if (f.colorIndex == k) a.state = UIMenuElementStateOn;
                        [colors addObject:a];
                    }
                    UIImage *cur = [[UIImage systemImageNamed:@"paintpalette"] imageWithTintColor:([store colorForFolderID:f.uid] ?: UIColor.whiteColor) renderingMode:UIImageRenderingModeAlwaysOriginal];
                    [menu addObject:[UIMenu menuWithTitle:@"Đổi màu" image:cur identifier:nil options:0 children:colors]];
                }
                [menu addObject:[ws _scriptMenuForFolder:f]];
                [menu addObject:[UIAction actionWithTitle:@"Chuyển tin sang thư mục khác…" image:[UIImage systemImageNamed:@"arrow.right.doc.on.clipboard"]
                    identifier:nil handler:^(id _) { [ws _transferFromFolder:f fromView:tv]; }]];
                [menu addObject:[UIAction actionWithTitle:@"Sao lưu / gửi thư mục này" image:[UIImage systemImageNamed:@"square.and.arrow.up"]
                    identifier:nil handler:^(id _) { [ws _shareFolder:f]; }]];
                if (!isChild) {
                    [menu addObject:[UIAction actionWithTitle:(f.locked ? @"Bỏ khoá" : @"Khoá bằng mã")
                        image:[UIImage systemImageNamed:(f.locked ? @"lock.open" : @"lock")] identifier:nil handler:^(id _) {
                            if (!gLockPIN) {
                                UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Chưa đặt mã khoá"
                                    message:@"Vào Cài đặt → CopyHTPN → Khoá thư mục, nhập mã (VD 4 số) rồi quay lại khoá thư mục."
                                    preferredStyle:UIAlertControllerStyleAlert];
                                [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
                                [ws presentViewController:a animated:YES completion:nil];
                                return;
                            }
                            if (f.locked && ![MVUnlocked() containsObject:f.uid]) {
                                [ws _askPINFor:f then:^{ [store setLocked:NO forFolder:f]; }];
                            } else {
                                [store setLocked:!f.locked forFolder:f];
                                if (f.locked) { [MVUnlocked() removeObject:f.uid]; gLastFolderID = nil; [ws _reload]; }
                            }
                        }]];
                }
                UIAction *del = [UIAction actionWithTitle:(isGroup ? @"Xoá nhóm" : @"Xoá thư mục") image:[UIImage systemImageNamed:@"trash"]
                    identifier:nil handler:^(id _) { [ws _confirmDeleteFolder:f]; }];
                del.attributes = UIMenuElementAttributesDestructive;
                [menu addObject:del];
                return [UIMenu menuWithTitle:f.name children:menu];
            }];
    }

    // Item: copy / save to folder / pin / delete
    MVItem *item = _data[ip.row];
    BOOL fav = [self _isFavorites];
    // photos: long-press shows the photo big (tap it to open the viewer)
    UIContextMenuContentPreviewProvider preview = nil;
    if (item.type == MVItemTypeImage) {
        preview = ^UIViewController *{
            UIImage *img = [[MVStore shared] fullImageForItem:item index:0] ?: item.image;
            if (!img) return nil;
            UIViewController *vc = [UIViewController new];
            UIImageView *iv = [[UIImageView alloc] initWithImage:img];
            iv.contentMode = UIViewContentModeScaleAspectFit;
            iv.backgroundColor = UIColor.blackColor;
            vc.view = iv;
            CGFloat w = UIScreen.mainScreen.bounds.size.width - 40;
            CGFloat h = img.size.width > 0 ? w * img.size.height / img.size.width : w;
            vc.preferredContentSize = CGSizeMake(w, MIN(h, UIScreen.mainScreen.bounds.size.height * 0.6));
            return vc;
        };
        [[MVStore shared] requestFullImagesForItem:item];
    }
    UIContextMenuConfiguration *itemCfg = [UIContextMenuConfiguration configurationWithIdentifier:ip previewProvider:preview
        actionProvider:^UIMenu *(NSArray *s) {
            UIAction *copy = [UIAction actionWithTitle:@"Sao chép" image:[UIImage systemImageNamed:@"doc.on.doc"]
                identifier:nil handler:^(id _) { [[MVStore shared] copyItemToPasteboard:item]; }];

            MVStore *store = [MVStore shared];
            UIAction *(^folderAction)(MVFolder *, NSString *) = ^UIAction *(MVFolder *f, NSString *title) {
                UIAction *a = [UIAction actionWithTitle:title image:[UIImage systemImageNamed:@"folder"]
                    identifier:nil handler:^(id _) { [store moveItem:item toFolder:f]; }];
                if ([item.folderID isEqualToString:f.uid]) a.state = UIMenuElementStateOn;
                return a;
            };
            NSMutableArray *folderActions = [NSMutableArray array];
            for (MVFolder *top in [store childrenOfFolder:nil]) {
                NSArray *subs = [store childrenOfFolder:top];
                if (!subs.count) { [folderActions addObject:folderAction(top, top.name)]; continue; }
                NSMutableArray *inner = [NSMutableArray array];
                for (MVFolder *c in subs) [inner addObject:folderAction(c, c.name)];
                [inner addObject:folderAction(top, [NSString stringWithFormat:@"%@ (chung)", top.name])];
                [folderActions addObject:[UIMenu menuWithTitle:top.name image:[UIImage systemImageNamed:@"folder.fill"]
                                                    identifier:nil options:0 children:inner]];
            }
            NSArray *stars = MVStarFolders();
            if (stars.count) {
                NSMutableArray *sa = [NSMutableArray array];
                for (MVFolder *f in stars) {
                    UIAction *a = folderAction(f, f.name);
                    a.image = [UIImage systemImageNamed:@"star.fill"];
                    [sa addObject:a];
                }
                [folderActions insertObject:[UIMenu menuWithTitle:@"⭐ Hay dùng" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:sa] atIndex:0];
            }
            MVFolder *sug = [store suggestedFolderForItem:item];
            if (sug && ![sug.uid isEqualToString:item.folderID]) {
                UIAction *a = [UIAction actionWithTitle:[@"Gợi ý: " stringByAppendingString:sug.name]
                    image:[UIImage systemImageNamed:@"sparkles"] identifier:nil handler:^(id _) { [store moveItem:item toFolder:sug]; }];
                [folderActions insertObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil
                    options:UIMenuOptionsDisplayInline children:@[a]] atIndex:0];
            }
            [folderActions addObject:[UIAction actionWithTitle:@"Thư mục mới…"
                image:[UIImage systemImageNamed:@"folder.badge.plus"] identifier:nil handler:^(id _) {
                    [ws _promptFolderName:nil completion:^(MVFolder *f) { [[MVStore shared] moveItem:item toFolder:f]; }];
                }]];
            NSString *moveTitle = item.folderID ? @"Chuyển thư mục" : @"Lưu vào Yêu thích";
            UIMenu *move = [UIMenu menuWithTitle:moveTitle image:[UIImage systemImageNamed:@"star"]
                                      identifier:nil options:0 children:folderActions];

            NSMutableArray *children = [NSMutableArray arrayWithObject:copy];
            [children addObject:[UIAction actionWithTitle:(item.title.length ? @"Đổi tên" : @"Đặt tên")
                image:[UIImage systemImageNamed:@"tag"] identifier:nil handler:^(id _) { [ws _nameItem:item]; }]];
            if (item.type != MVItemTypeImage) {
                [children addObject:[UIAction actionWithTitle:@"Sửa nội dung" image:[UIImage systemImageNamed:@"square.and.pencil"]
                    identifier:nil handler:^(id _) { [ws _editItem:item]; }]];
            }
            [children addObject:move];
            if (item.type != MVItemTypeImage) {
                [children addObject:[UIAction actionWithTitle:@"📄 Soạn hợp đồng" image:nil
                    identifier:nil handler:^(id _) { dispatch_async(dispatch_get_main_queue(), ^{ [MVHopDong presentForItem:item from:ws]; }); }]];
            }
            if (!item.isBundle) {
                UIView *cellView3 = [tv cellForRowAtIndexPath:ip];
                [children addObject:[UIAction actionWithTitle:(item.type == MVItemTypeImage ? @"Gom với tin chữ vào thư mục…" : @"Gom tin + ảnh vào thư mục…")
                    image:[UIImage systemImageNamed:@"square.stack.3d.down.right"] identifier:nil handler:^(id _) {
                        dispatch_async(dispatch_get_main_queue(), ^{ [ws _gatherItem:item fromView:cellView3 ?: ws.view]; });
                    }]];
            }
            if ([MVScriptRunner scriptForItem:item]) {
                [children insertObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[
                    [UIAction actionWithTitle:@"Xem trước bản random" image:[UIImage systemImageNamed:@"wand.and.stars"]
                        identifier:nil handler:^(id _) { [ws _previewScript:item]; }],
                    [UIAction actionWithTitle:@"Dán bản gốc" image:[UIImage systemImageNamed:@"doc.plaintext"]
                        identifier:nil handler:^(id _) { [ws _finishPick:item text:item.text]; }]]] atIndex:0];
            }
            if (item.imageCount) {
                UIView *cellView2 = [tv cellForRowAtIndexPath:ip];
                [children insertObject:[UIAction actionWithTitle:@"Chia sẻ ảnh…" image:[UIImage systemImageNamed:@"square.and.arrow.up"]
                    identifier:nil handler:^(id _) { [ws _shareItem:item fromView:cellView2]; }] atIndex:1];
                [children insertObject:[UIAction actionWithTitle:@"Xem ảnh lớn" image:[UIImage systemImageNamed:@"photo.on.rectangle.angled"]
                    identifier:nil handler:^(id _) { [MVImageViewer presentForItem:item from:ws]; }] atIndex:1];
                [children insertObject:[UIAction actionWithTitle:@"🖼 Đóng dấu ảnh" image:nil
                    identifier:nil handler:^(id _) { [MVWatermarkController presentForItem:item from:ws]; }] atIndex:MIN((NSUInteger)2, children.count)];
                if (item.imageCount > 1) {
                    UIAction *trim = [UIAction actionWithTitle:@"Xoá bớt ảnh…" image:[UIImage systemImageNamed:@"photo.badge.minus"]
                        identifier:nil handler:^(id _) { [MVImageTrimController presentForItem:item from:ws]; }];
                    trim.attributes = UIMenuElementAttributesDestructive;
                    [children insertObject:trim atIndex:MIN((NSUInteger)3, children.count)];
                }
            }
            if ([ws _canReorderList]) {
                [children addObject:[UIAction actionWithTitle:@"Đưa lên đầu" image:[UIImage systemImageNamed:@"arrow.up.to.line"]
                    identifier:nil handler:^(id _) {
                        __strong typeof(ws) s = ws;
                        NSUInteger k = [s->_data indexOfObject:item];
                        if (k != NSNotFound) [s _moveListItemFrom:k to:0];
                    }]];
                [children addObject:[UIAction actionWithTitle:@"Di chuyển lên / xuống…" image:[UIImage systemImageNamed:@"arrow.up.arrow.down"]
                    identifier:nil handler:^(id _) {
                        __strong typeof(ws) s = ws;
                        NSUInteger k = [s->_data indexOfObject:item];
                        if (k == NSNotFound) return;
                        NSIndexPath *ip2 = [NSIndexPath indexPathForRow:k inSection:0];
                        dispatch_async(dispatch_get_main_queue(), ^{ [s _moveItemSheet:item fromView:[s->_list cellForRowAtIndexPath:ip2]]; });
                    }]];
            }
            UIMenu *phoneMenu = item.type != MVItemTypeImage ? [ws _phoneMenuFor:item] : nil;
            if (item.type != MVItemTypeImage && item.text.length > 20)
                [children addObject:[UIAction actionWithTitle:@"⭐ Chấm điểm tin (Claude)" image:nil identifier:nil
                    handler:^(id _) { [MVListingScore presentForItem:item from:ws]; }]];
            [children addObject:[UIAction actionWithTitle:(item.note.length ? @"Sửa ghi chú" : @"Ghi chú riêng")
                image:[UIImage systemImageNamed:@"note.text"] identifier:nil handler:^(id _) { [ws _noteItem:item]; }]];
            NSMutableArray *more = [NSMutableArray array];
            UIView *cellView = [tv cellForRowAtIndexPath:ip];
            if (item.isBundle) {
                [more addObject:[UIAction actionWithTitle:@"Chỉ copy ảnh" image:[UIImage systemImageNamed:@"photo.on.rectangle"]
                    identifier:nil handler:^(id _) { [[MVStore shared] copyImagesOfItem:item]; }]];
                [more addObject:[UIAction actionWithTitle:@"Chỉ copy chữ" image:[UIImage systemImageNamed:@"text.alignleft"]
                    identifier:nil handler:^(id _) { MVOwnSetString(item.text ?: @"");
                        if ([MVStore shared].isClient) [[MVStore shared] syncChangeCount]; }]];
                if (fav) [more addObject:[UIAction actionWithTitle:@"Gộp thêm ảnh…" image:[UIImage systemImageNamed:@"photo.badge.plus"]
                    identifier:nil handler:^(id _) { [ws _attachFor:item fromView:cellView]; }]];
                [more addObject:[UIAction actionWithTitle:@"✂︎ Tách tin (chữ / ảnh riêng)" image:[UIImage systemImageNamed:@"rectangle.split.2x1"]
                    identifier:nil handler:^(id _) { [[MVStore shared] detachImagesFrom:item]; }]];
            } else if (fav && item.type == MVItemTypeImage) {   // bundles are made in Yêu thích only
                [more addObject:[UIAction actionWithTitle:@"Gộp vào tin chữ…" image:[UIImage systemImageNamed:@"rectangle.stack.badge.plus"]
                    identifier:nil handler:^(id _) { [ws _attachFor:item fromView:cellView]; }]];
            } else if (fav && item.type != MVItemTypeImage) {
                [more addObject:[UIAction actionWithTitle:@"Gộp ảnh vào tin…" image:[UIImage systemImageNamed:@"photo.badge.plus"]
                    identifier:nil handler:^(id _) { [ws _attachFor:item fromView:cellView]; }]];
            }
            if (item.type != MVItemTypeImage && item.templateFields.count) {
                [more addObject:[UIAction actionWithTitle:@"Copy nguyên mẫu" image:[UIImage systemImageNamed:@"curlybraces"]
                    identifier:nil handler:^(id _) { [[MVStore shared] copyItemToPasteboard:item]; }]];
            }
            [more addObject:[UIAction actionWithTitle:(item.shortcut.length ? [NSString stringWithFormat:@"Cụm dán nhanh: %@", item.shortcut] : @"Cụm từ dán nhanh…")
                image:[UIImage systemImageNamed:@"bolt"] identifier:nil handler:^(id _) { [ws _shortcutItem:item]; }]];
            [children addObject:[UIMenu menuWithTitle:@"Thêm" image:[UIImage systemImageNamed:@"ellipsis.circle"]
                                           identifier:nil options:0 children:more]];
            if (item.imageCount) {
                [children addObject:[UIMenu menuWithTitle:@"✨ Làm sáng ảnh" image:nil identifier:nil options:0 children:@[
                    [UIAction actionWithTitle:@"✨ Làm sáng (xem trước)…" image:nil identifier:nil handler:^(id _) { [MVPhotoEnhance presentForItems:@[ item ] from:ws]; }],
                    [UIAction actionWithTitle:@"↩ Lấy lại ảnh gốc" image:nil identifier:nil handler:^(id _) {
                        MVStore *st = [MVStore shared];
                        if (st.isClient) [st sendCommand:@{ @"op": @"unenhance", @"uid": item.uid }];
                        else [MVPhotoEnhance restoreItemUID:item.uid];
                    }]]]];
                [children addObject:[UIAction actionWithTitle:[NSString stringWithFormat:@"Tải %lu ảnh về máy", (unsigned long)item.imageCount]
                    image:[UIImage systemImageNamed:@"square.and.arrow.down"] identifier:nil
                    handler:^(id _) { [[MVStore shared] savePhotosOfItems:@[ item ] indexes:@[ NSNull.null ]]; }]];
            }
            if (item.folderID) {
                [children addObject:[UIAction actionWithTitle:@"Bỏ khỏi Yêu thích" image:[UIImage systemImageNamed:@"star.slash"]
                    identifier:nil handler:^(id _) { [[MVStore shared] moveItem:item toFolder:nil]; }]];
            }
            if (!fav) {
                [children addObject:[UIAction actionWithTitle:(item.pinned ? @"Bỏ ghim" : @"Ghim lên đầu")
                    image:[UIImage systemImageNamed:@"pin"] identifier:nil
                    handler:^(id _) { [[MVStore shared] togglePin:item]; }]];
            }
            [children addObject:[UIAction actionWithTitle:@"Chọn nhiều" image:[UIImage systemImageNamed:@"checkmark.circle"]
                identifier:nil handler:^(id _) { [ws _beginSelectItems:item]; }]];
            UIAction *del = [UIAction actionWithTitle:@"Xoá" image:[UIImage systemImageNamed:@"trash"]
                identifier:nil handler:^(id _) { [[MVStore shared] deleteItem:item]; }];
            del.attributes = UIMenuElementAttributesDestructive;
            [children addObject:del];
            // lên đầu: Lưu vào Yêu thích · Tách số điện thoại · Đổi giá
            [children removeObject:move];
            NSMutableArray *topGroup = [NSMutableArray arrayWithObject:move];
            if (phoneMenu) [topGroup addObject:phoneMenu];
            if (item.type != MVItemTypeImage && item.text.length) {
                [topGroup addObject:[UIAction actionWithTitle:@"Đổi giá" image:[UIImage systemImageNamed:@"dollarsign.circle"]
                    identifier:nil handler:^(id _) { dispatch_async(dispatch_get_main_queue(), ^{ [MVPriceChange presentForItem:item from:ws]; }); }]];
            }
            [children insertObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:topGroup] atIndex:0];
            return [UIMenu menuWithTitle:@"" children:children];
        }];
    // menu riêng (icon màu bên trái, nằm giữa màn hình) thay menu iOS
    if (gMVCustomMenu && !gMVMenuNoCustom && tv == _list) {
        UIMenu *(^prov)(NSArray *) = nil;
        @try { prov = [itemCfg valueForKey:@"actionProvider"]; } @catch (id e) { prov = nil; }
        UIMenu *m = prov ? prov(@[]) : nil;
        if (m) {
            UITableViewCell *cell = [tv cellForRowAtIndexPath:ip];
            UIView *src = [cell isKindOfClass:MVCompactCard.class] ? (((MVCompactCard *)cell).cardView ?: cell.contentView) : cell.contentView;
            dispatch_async(dispatch_get_main_queue(), ^{ [MVItemMenu showMenu:m preview:src inView:ws.view]; });
            return nil;
        }
    }
    return itemCfg;
}

#pragma mark - Long-press preview (dark background instead of iOS's white platter)

- (UITargetedPreview *)_previewIn:(UITableView *)tv configuration:(UIContextMenuConfiguration *)config {
    NSIndexPath *ip = (NSIndexPath *)config.identifier;
    if (![ip isKindOfClass:NSIndexPath.class]) return nil;
    UITableViewCell *cell = [tv cellForRowAtIndexPath:ip];
    if (!cell) return nil;
    UIPreviewParameters *p = [UIPreviewParameters new];
    p.backgroundColor = (tv == _sidebar) ? MVColorSidebar : MVColorCard;
    p.visiblePath = [UIBezierPath bezierPathWithRoundedRect:cell.bounds cornerRadius:12];
    return [[UITargetedPreview alloc] initWithView:cell parameters:p];
}

- (void)tableView:(UITableView *)tv willPerformPreviewActionForMenuWithConfiguration:(UIContextMenuConfiguration *)config
        animator:(id<UIContextMenuInteractionCommitAnimating>)animator {
    NSIndexPath *ip = (NSIndexPath *)config.identifier;
    if (tv != _list || ![ip isKindOfClass:NSIndexPath.class] || ip.row >= (NSInteger)_data.count) return;
    MVItem *item = _data[ip.row];
    if (!item.imageCount) return;
    __weak typeof(self) ws = self;
    [animator addCompletion:^{ [MVImageViewer presentForItem:item from:ws]; }];
}

- (UITargetedPreview *)tableView:(UITableView *)tv previewForHighlightingContextMenuWithConfiguration:(UIContextMenuConfiguration *)config {
    return [self _previewIn:tv configuration:config];
}

- (UITargetedPreview *)tableView:(UITableView *)tv previewForDismissingContextMenuWithConfiguration:(UIContextMenuConfiguration *)config {
    return [self _previewIn:tv configuration:config];
}

#pragma mark - Drag & drop (item -> folder in the sidebar)

- (NSArray<UIDragItem *> *)tableView:(UITableView *)tv itemsForBeginningDragSession:(id<UIDragSession>)session atIndexPath:(NSIndexPath *)ip {
    if (tv == _sidebar) {
        // folders: drag to change their order (or drop onto a group to put them inside)
        MVFolder *f = [self _folderAtRow:ip.row];
        if (!f || tv.isEditing) return @[];
        UIDragItem *d = [[UIDragItem alloc] initWithItemProvider:[NSItemProvider new]];
        d.localObject = f;
        return @[d];
    }
    if (tv != _list) return @[];
    MVItem *item = _data[ip.row];
    NSItemProvider *p = item.text ? [[NSItemProvider alloc] initWithObject:item.text] : [NSItemProvider new];
    UIDragItem *d = [[UIDragItem alloc] initWithItemProvider:p];
    d.localObject = item;
    return @[d];
}

- (UIDragPreviewParameters *)tableView:(UITableView *)tv dragPreviewParametersForRowAtIndexPath:(NSIndexPath *)ip {
    UIDragPreviewParameters *p = [UIDragPreviewParameters new];
    p.backgroundColor = tv == _sidebar ? MVColorSidebar : MVColorCard;
    UITableViewCell *c = [tv cellForRowAtIndexPath:ip];
    if (c) p.visiblePath = [UIBezierPath bezierPathWithRoundedRect:c.bounds cornerRadius:10];
    return p;
}

- (BOOL)tableView:(UITableView *)tv canHandleDropSession:(id<UIDropSession>)session {
    if (tv == _list) return [session.localDragSession.items.firstObject.localObject isKindOfClass:MVItem.class] && [self _canReorderList];
    return tv == _sidebar && session.localDragSession != nil;
}

- (UITableViewDropProposal *)tableView:(UITableView *)tv dropSessionDidUpdate:(id<UIDropSession>)session
                withDestinationIndexPath:(NSIndexPath *)ip {
    id obj = session.localDragSession.items.firstObject.localObject;
    if (tv == _list) // reorder inside the list
        return [[UITableViewDropProposal alloc] initWithDropOperation:UIDropOperationMove intent:UITableViewDropIntentInsertAtDestinationIndexPath];
    if ([obj isKindOfClass:MVFolder.class]) {
        // a folder goes between rows; where it lands decides its level (inside a group or not)
        return [[UITableViewDropProposal alloc] initWithDropOperation:UIDropOperationMove intent:UITableViewDropIntentInsertAtDestinationIndexPath];
    }
    BOOL onFolder = ip && [self _folderAtRow:ip.row] != nil;
    return [[UITableViewDropProposal alloc] initWithDropOperation:(onFolder ? UIDropOperationMove : UIDropOperationForbidden)
                                                           intent:UITableViewDropIntentInsertIntoDestinationIndexPath];
}

- (void)tableView:(UITableView *)tv performDropWithCoordinator:(id<UITableViewDropCoordinator>)co {
    id obj = co.session.localDragSession.items.firstObject.localObject;
    if (tv == _list) {
        NSUInteger from = [_data indexOfObject:obj];
        if ([obj isKindOfClass:MVItem.class] && from != NSNotFound && co.destinationIndexPath)
            [self _moveListItemFrom:from to:MIN(co.destinationIndexPath.row, (NSInteger)_data.count - 1)];
        return;
    }
    if ([obj isKindOfClass:MVFolder.class]) {
        [self _dropFolder:obj at:co.destinationIndexPath into:(co.proposal.intent == UITableViewDropIntentInsertIntoDestinationIndexPath)];
        return;
    }
    MVFolder *f = co.destinationIndexPath ? [self _folderAtRow:co.destinationIndexPath.row] : nil;
    if ([obj isKindOfClass:MVItem.class] && f) {
        [[MVStore shared] moveItem:obj toFolder:f];
        [[UIImpactFeedbackGenerator new] impactOccurred];
    }
}

// Folder dropped in the sidebar. `into` = dropped onto a row (put inside that group),
// otherwise it goes between rows: it takes the place there, and the level of that place
// (inside a group or top level).
- (void)_dropFolder:(MVFolder *)m at:(NSIndexPath *)ip into:(BOOL)into {
    MVStore *store = [MVStore shared];
    m = [store folderWithID:m.uid] ?: m;   // the live object
    [MVStore log:@"drop folder %@ at row %ld into=%d", m.name, (long)(ip ? ip.row : -1), into];
    BOOL isGroup = [store childrenOfFolder:m].count > 0;
    MVFolder *target = ip ? [self _folderAtRow:ip.row] : nil;

    if (into && target && target != m) {
        MVFolder *group = target.parentID ? [store folderWithID:target.parentID] : target;
        if (!isGroup && group != m && ![m.parentID isEqualToString:group.uid]) {
            [MVExpanded() addObject:group.uid];
            [store setParent:group forFolder:m];
            [[UIImpactFeedbackGenerator new] impactOccurred];
            [self _reload];
            return;
        }
    }

    // rows as they'd be without the moved folder, then where it lands
    NSMutableArray *rows = [_sideRows mutableCopy];
    NSUInteger at = [rows indexOfObject:m];
    if (at != NSNotFound) {
        [rows removeObjectAtIndex:at];
        if (isGroup) for (MVFolder *c in [store childrenOfFolder:m]) [rows removeObject:c];
    }
    NSInteger r = ip ? ip.row : (NSInteger)rows.count - 1;
    r = MIN(MAX(r, 1), (NSInteger)rows.count - 1);   // between "Tất cả" and "+/-"
    id next = rows[r];
    id prev = rows[r - 1];
    MVFolder *nextF = [next isKindOfClass:MVFolder.class] ? next : nil;
    MVFolder *prevF = [prev isKindOfClass:MVFolder.class] ? prev : nil;

    // level of the new place
    NSString *newParent = nil;
    if (!isGroup) {
        if (nextF.parentID) newParent = nextF.parentID;                         // above a sub-folder: same group
        else if (prevF.parentID && !nextF) newParent = prevF.parentID;          // after the last sub-folder, before "+/-"
        else if (prevF && !prevF.parentID && nextF.parentID) newParent = prevF.uid;
    }
    if (![newParent ?: @"" isEqualToString:m.parentID ?: @""]) {
        [store setParent:[store folderWithID:newParent] forFolder:m];
        if (newParent) [MVExpanded() addObject:newParent];
    }

    // order among the folders of that level
    NSMutableArray *siblings = [[store childrenOfFolder:[store folderWithID:newParent]] mutableCopy];
    [siblings removeObject:m];
    NSUInteger before = NSNotFound;
    if (nextF && [nextF.parentID ?: @"" isEqualToString:newParent ?: @""]) before = [siblings indexOfObject:nextF];
    else if (!newParent && nextF.parentID) before = [siblings indexOfObject:[store folderWithID:nextF.parentID]];
    if (before == NSNotFound) {
        // after prev (or prev's group) at this level
        MVFolder *anchor = prevF;
        if (anchor && ![anchor.parentID ?: @"" isEqualToString:newParent ?: @""]) anchor = [store folderWithID:anchor.parentID];
        NSUInteger k = anchor ? [siblings indexOfObject:anchor] : NSNotFound;
        before = k == NSNotFound ? (newParent ? siblings.count : 0) : k + 1;
        if (!anchor && !newParent) before = 0;
    }
    [siblings insertObject:m atIndex:MIN(before, siblings.count)];
    [MVStore log:@"  -> parent %@, position %lu of %lu", [store folderWithID:newParent].name ?: @"(ngoài cùng)", (unsigned long)MIN(before, siblings.count - 1) + 1, (unsigned long)siblings.count];
    [store orderFolders:siblings];
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [self _reload];
}

@end
