#import "MVKho.h"
#import <notify.h>

static BOOL MVKhoIsTextual(MVItem *i) { return i.type == MVItemTypeText || i.type == MVItemTypeURL; }

NSArray<NSDictionary *> *MVKhoPairs(NSArray<MVItem *> *list, NSSet<NSString *> *sel) {
    NSMutableArray *pairs = [NSMutableArray array];
    NSMutableSet *used = [NSMutableSet set];
    for (NSUInteger k = 0; k < list.count; k++) {
        MVItem *i = list[k];
        if (![sel containsObject:i.uid] || [used containsObject:i.uid]) continue;
        if (MVKhoIsTextual(i)) {
            [used addObject:i.uid];
            NSMutableDictionary *p = [@{ @"text": i.uid } mutableCopy];
            if (i.imageCount) p[@"img"] = i.uid;                       // "cả bộ tin": chữ đã kèm ảnh
            else if (k + 1 < list.count && list[k + 1].type == MVItemTypeImage && ![used containsObject:list[k + 1].uid]) {
                p[@"img"] = list[k + 1].uid;                            // tin ảnh ngay sau tin chữ
                [used addObject:list[k + 1].uid];
            }
            [pairs addObject:p];
        } else if (i.type == MVItemTypeImage) {
            [used addObject:i.uid];
            // tin ảnh được chọn mà tin chữ ngay trước chưa dùng -> ghép với tin chữ đó
            if (k > 0 && MVKhoIsTextual(list[k - 1]) && ![used containsObject:list[k - 1].uid] && !list[k - 1].imageCount) {
                [used addObject:list[k - 1].uid];
                [pairs addObject:@{ @"text": list[k - 1].uid, @"img": i.uid }];
            } else {
                [pairs addObject:@{ @"img": i.uid }];
            }
        }
    }
    return pairs;
}

void MVKhoToast(UIView *view, NSString *text) {
    if (!view) return;
    UILabel *l = [UILabel new];
    l.text = text;
    l.numberOfLines = 2;
    l.textAlignment = NSTextAlignmentCenter;
    l.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    l.textColor = UIColor.blackColor;
    l.backgroundColor = [UIColor colorWithWhite:0.93 alpha:0.97];
    l.layer.cornerRadius = 12;
    l.layer.masksToBounds = YES;
    CGFloat w = MIN(view.bounds.size.width - 40, 320);
    CGSize fit = [l sizeThatFits:CGSizeMake(w - 24, 80)];
    l.frame = CGRectMake((view.bounds.size.width - w) / 2, view.bounds.size.height - fit.height - 110, w, fit.height + 20);
    l.alpha = 0;
    [view addSubview:l];
    [UIView animateWithDuration:0.2 animations:^{ l.alpha = 1; } completion:^(BOOL _) {
        [UIView animateWithDuration:0.3 delay:1.8 options:0 animations:^{ l.alpha = 0; } completion:^(BOOL __) { [l removeFromSuperview]; }];
    }];
}

@implementation MVStore (Kho)

- (void)sendPairsToKho:(NSArray<NSDictionary *> *)pairs {
    if (!pairs.count) return;
    if (self.isClient) [self sendCommand:@{ @"op": @"khoExport", @"pairs": pairs }];
    else [self _khoExportPairs:pairs];
}

static NSString *MVKhoStamp(void) {
    return [NSString stringWithFormat:@"%015.0f", [NSDate date].timeIntervalSince1970 * 1000];
}

- (void)_khoExportPairs:(NSArray<NSDictionary *> *)pairs {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *inbox = [kMVKhoDir stringByAppendingPathComponent:@"inbox"];
    [fm createDirectoryAtPath:inbox withIntermediateDirectories:YES attributes:@{ NSFilePosixPermissions: @0755 } error:nil];
    NSString *imgDir = [[MVStore dataDirectory] stringByAppendingPathComponent:@"images"];
    NSUInteger written = 0;
    for (NSDictionary *p in pairs) {
        if (![p isKindOfClass:NSDictionary.class]) continue;
        MVItem *t = [p[@"text"] isKindOfClass:NSString.class] ? [self itemWithUID:p[@"text"]] : nil;
        MVItem *m = [p[@"img"] isKindOfClass:NSString.class] ? [self itemWithUID:p[@"img"]] : nil;
        if (!t && !m) continue;
        MVItem *key = t ?: m;
        NSString *name = [NSString stringWithFormat:@"%@-%@", MVKhoStamp(), key.uid];
        NSString *tmp = [inbox stringByAppendingPathComponent:[@"." stringByAppendingString:name]];
        [fm removeItemAtPath:tmp error:nil];
        if (![fm createDirectoryAtPath:tmp withIntermediateDirectories:YES attributes:nil error:nil]) continue;

        NSMutableDictionary *info = [NSMutableDictionary dictionary];
        info[@"source"] = @"copyhtpn";
        info[@"version"] = @1;
        info[@"sentAt"] = [NSDate date];
        if (t) {
            info[@"textUID"] = t.uid;
            if (t.text) info[@"text"] = t.text;
            if (t.title.length) info[@"title"] = t.title;
            if (t.note.length) info[@"note"] = t.note;
            if (t.date) info[@"date"] = t.date;
            MVFolder *f = t.folderID ? [self folderWithID:t.folderID] : nil;
            if (f.name) info[@"folder"] = f.name;
            MVFolder *g = f.parentID ? [self folderWithID:f.parentID] : nil;
            if (g.name) info[@"group"] = g.name;
        }
        if (m) {
            info[@"imgUID"] = m.uid;
            if (!info[@"date"] && m.date) info[@"date"] = m.date;
            NSMutableArray *imgs = [NSMutableArray array];
            NSArray *names = m.imageNames.count ? m.imageNames : (m.imageName ? @[m.imageName] : @[]);
            for (NSUInteger k = 0; k < m.imageCount; k++) {
                NSMutableDictionary *e = [NSMutableDictionary dictionary];
                NSString *th = [self thumbnailPathForItem:m index:k];   // ảnh nhỏ ~360px
                if (th && [fm copyItemAtPath:th toPath:[tmp stringByAppendingFormat:@"/t%lu.jpg", (unsigned long)k] error:nil])
                    e[@"thumb"] = [NSString stringWithFormat:@"t%lu.jpg", (unsigned long)k];
                if (k < names.count) e[@"orig"] = [imgDir stringByAppendingPathComponent:names[k]];  // ảnh gốc, lấy sau
                if (e.count) [imgs addObject:e];
            }
            info[@"images"] = imgs;
        }
        if (![info writeToFile:[tmp stringByAppendingPathComponent:@"info.plist"] atomically:YES]) { [fm removeItemAtPath:tmp error:nil]; continue; }
        // đổi tên cuối cùng để app Kho không bao giờ đọc một căn đang ghi dở
        if ([fm moveItemAtPath:tmp toPath:[inbox stringByAppendingPathComponent:name] error:nil]) written++;
        else [fm removeItemAtPath:tmp error:nil];
    }
    [MVStore log:@"kho: %lu căn -> inbox", (unsigned long)written];
    if (written) notify_post(kMVNotifyKhoInbox);
}

@end
