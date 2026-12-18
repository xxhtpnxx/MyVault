#import "MVClipList.h"
#import <objc/runtime.h>
#import "MVStore.h"
#import "MVDockBar.h"
#import "MVKeyBar.h"

static UIView *gCLOverlay;

static UIColor *CLHex(uint32_t h, CGFloat a) {
    return [UIColor colorWithRed:((h >> 16) & 0xFF) / 255.0 green:((h >> 8) & 0xFF) / 255.0 blue:(h & 0xFF) / 255.0 alpha:a];
}

static NSString *CLAgo(NSDate *d) {
    if (!d) return @"";
    NSTimeInterval s = -[d timeIntervalSinceNow];
    if (s < 60) return @"vừa xong";
    if (s < 3600) return [NSString stringWithFormat:@"%d phút trước", (int)(s / 60)];
    if (s < 86400) return [NSString stringWithFormat:@"%d giờ trước", (int)(s / 3600)];
    if (s < 172800) return @"hôm qua";
    NSDateFormatter *f = [NSDateFormatter new]; f.dateFormat = @"dd/MM";
    return [f stringFromDate:d];
}

@interface MVCLRow : UIButton
@property (nonatomic, strong) MVItem *item;
@end
@implementation MVCLRow
@end

@implementation MVClipList

+ (MVStore *)_store {
    // bàn phím trong app: dùng dữ liệu chụp từ SpringBoard (đọc lại nếu vừa đổi, giống icon chân bàn phím)
    return [MVDockBar clientStore];
}

+ (NSArray<MVItem *> *)_history {
    return [MVDockBar recentHistory:400];
}

+ (void)showRecentText:(UIView *)anchor {
    NSMutableArray *a = [NSMutableArray array];
    for (MVItem *it in [self _history]) { if (!it.imageCount && it.text.length) [a addObject:it]; if (a.count == 5) break; }
    [self _show:@"📝 5 tin chữ gần nhất" items:a from:anchor empty:@"Lịch sử chưa có tin chữ"];
}

+ (void)showRecentImages:(UIView *)anchor {
    NSMutableArray *a = [NSMutableArray array];
    for (MVItem *it in [self _history]) { if (it.imageCount) [a addObject:it]; if (a.count == 5) break; }
    [self _show:@"🖼 5 tin ảnh gần nhất" items:a from:anchor empty:@"Lịch sử chưa có tin ảnh"];
}

+ (NSString *)_folderID {
    NSString *p = [MVKeyBar prefString:@"kbFolderBtn"];
    return p.length ? p : nil;
}

+ (MVFolder *)_folder:(NSString *)fid {
    for (MVFolder *f in [self _store].folders) if ([f.uid isEqualToString:fid]) return f;
    return nil;
}

+ (NSString *)folderButtonTitle {
    MVFolder *f = [self _folder:[self _folderID]];
    return f ? [@"📁 " stringByAppendingString:f.name] : @"📁 Chọn thư mục";
}

+ (void)showFolder:(NSString *)fid from:(UIView *)anchor {
    if (!fid) fid = [self _folderID];
    MVFolder *f = [self _folder:fid];
    if (!f) { [self _show:@"📁 Chưa chọn thư mục" items:@[] from:anchor empty:@"Nhấn giữ nút 📁 để chọn thư mục"]; return; }
    NSMutableSet *ids = [NSMutableSet setWithObject:f.uid];
    for (MVFolder *c in [self _store].folders) if ([c.parentID isEqualToString:f.uid]) [ids addObject:c.uid];   // gồm cả thư mục con
    NSMutableArray *a = [NSMutableArray array];
    for (MVItem *it in [self _store].items) if (it.folderID && [ids containsObject:it.folderID]) [a addObject:it];
    [a sortUsingComparator:^NSComparisonResult(MVItem *x, MVItem *y) { return [(y.favoritedAt ?: y.date) compare:(x.favoritedAt ?: x.date)]; }];
    [self _show:[NSString stringWithFormat:@"📁 %@ · %lu tin", f.name, (unsigned long)a.count] items:a from:anchor empty:@"Thư mục trống"];
}

+ (UIMenu *)folderPickMenu {
    return [MVDockBar folderMenuPick:^(MVFolder *f) {
        [[MVStore shared] setSharedPref:@"kbFolderBtn" value:f.uid];
        [MVKeyBar rememberPref:@"kbFolderBtn" value:f.uid];
        [MVKeyBar rebuildButtons];
    }];
}

+ (void)dismiss {
    UIView *o = gCLOverlay; gCLOverlay = nil;
    [UIView animateWithDuration:0.15 animations:^{ o.alpha = 0; } completion:^(BOOL d) { [o removeFromSuperview]; }];
}

+ (void)_bgTap:(UITapGestureRecognizer *)g {
    UIView *card = g.view.subviews.firstObject;
    if (card && CGRectContainsPoint(card.frame, [g locationInView:g.view])) return;
    [self dismiss];
}

+ (void)_rowTap:(MVCLRow *)r {
    MVItem *it = r.item;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [self dismiss];
    if (it) [MVDockBar pasteItem:it];
}

+ (void)_show:(NSString *)title items:(NSArray<MVItem *> *)items from:(UIView *)anchor empty:(NSString *)empty {
    UIWindow *win = anchor.window;
    if (!win) return;
    if (gCLOverlay) [gCLOverlay removeFromSuperview];
    [[UIImpactFeedbackGenerator new] impactOccurred];
    // khung: từ dưới tai thỏ xuống sát thanh nút
    UIView *bar = [MVKeyBar barView] ?: anchor;
    CGFloat bottom = [bar convertRect:bar.bounds toView:win].origin.y - 6;
    CGFloat top = MAX(win.safeAreaInsets.top, 20) + 2;
    if (bottom - top < 160) bottom = top + 160;
    UIView *ov = [[UIView alloc] initWithFrame:CGRectMake(0, 0, win.bounds.size.width, bottom + 6)];
    ov.backgroundColor = UIColor.clearColor;
    UITapGestureRecognizer *tg = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_bgTap:)];
    tg.cancelsTouchesInView = NO;
    [ov addGestureRecognizer:tg];

    CGFloat W = win.bounds.size.width - 12;
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(6, top, W, bottom - top)];
    card.backgroundColor = CLHex(0x161618, 0.98);
    card.layer.cornerRadius = 16;
    card.layer.borderWidth = 1; card.layer.borderColor = CLHex(0x3a3a3e, 1).CGColor;
    card.layer.shadowColor = UIColor.blackColor.CGColor; card.layer.shadowOpacity = 0.5; card.layer.shadowRadius = 14; card.layer.shadowOffset = CGSizeMake(0, 6);
    [ov addSubview:card];

    UILabel *h = [[UILabel alloc] initWithFrame:CGRectMake(14, 0, W - 70, 44)];
    h.text = title; h.textColor = CLHex(0xeeeeee, 1); h.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    [card addSubview:h];
    UIButton *x = [UIButton buttonWithType:UIButtonTypeSystem];
    [x setTitle:@"✕" forState:UIControlStateNormal];
    x.tintColor = CLHex(0x7CF2B0, 1);
    x.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    x.layer.cornerRadius = 13; x.layer.borderWidth = 1; x.layer.borderColor = CLHex(0x2f6b47, 1).CGColor;
    x.frame = CGRectMake(W - 50, 9, 38, 26);
    [x addTarget:self action:@selector(dismiss) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:x];
    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, 44, W, 0.5)];
    line.backgroundColor = CLHex(0x2a2a2d, 1);
    [card addSubview:line];

    UIScrollView *sc = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 45, W, card.bounds.size.height - 45)];
    sc.alwaysBounceVertical = YES;
    sc.indicatorStyle = UIScrollViewIndicatorStyleWhite;
    [card addSubview:sc];

    UIFont *tf = [UIFont systemFontOfSize:14.5];
    CGFloat y = 8, cw = W - 16, tw = cw - 24;
    if (!items.count) {
        UILabel *e = [[UILabel alloc] initWithFrame:CGRectMake(14, 20, W - 28, 40)];
        e.text = empty; e.textColor = CLHex(0x8e8e93, 1); e.font = [UIFont systemFontOfSize:14]; e.textAlignment = NSTextAlignmentCenter;
        [sc addSubview:e];
    }
    NSUInteger idx = 0;
    for (MVItem *it in items) {
        idx++;
        // thẻ tách rời: [số] thời gian ............ [Dán]  /  nội dung đầy đủ  /  dải ảnh
        MVCLRow *row = [MVCLRow buttonWithType:UIButtonTypeCustom];
        row.item = it;
        row.backgroundColor = CLHex(0x1b1b1f, 1);
        row.layer.cornerRadius = 13;
        row.layer.borderWidth = 1; row.layer.borderColor = CLHex(0x34343a, 1).CGColor;
        CGFloat ry = 9;
        UILabel *num = [[UILabel alloc] initWithFrame:CGRectMake(11, ry, 22, 22)];
        num.text = [NSString stringWithFormat:@"%lu", (unsigned long)idx];
        num.textAlignment = NSTextAlignmentCenter; num.textColor = CLHex(0x7CF2B0, 1);
        num.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightBold];
        num.backgroundColor = CLHex(0x13261b, 1); num.layer.cornerRadius = 11; num.clipsToBounds = YES;
        num.layer.borderWidth = 1; num.layer.borderColor = CLHex(0x2f6b47, 1).CGColor;
        num.userInteractionEnabled = NO;
        [row addSubview:num];
        NSUInteger n = it.imageCount;
        UILabel *meta = [[UILabel alloc] initWithFrame:CGRectMake(40, ry, cw - 40 - 74, 22)];
        meta.font = [UIFont systemFontOfSize:11.5]; meta.textColor = CLHex(0x8e8e93, 1);
        meta.text = n ? [NSString stringWithFormat:@"🖼 %lu ảnh · %@", (unsigned long)n, CLAgo(it.date)] : CLAgo(it.date);
        meta.userInteractionEnabled = NO;
        [row addSubview:meta];
        UIButton *paste = [UIButton buttonWithType:UIButtonTypeCustom];
        [paste setTitle:@"Dán" forState:UIControlStateNormal];
        [paste setTitleColor:CLHex(0x0b0b0c, 1) forState:UIControlStateNormal];
        paste.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
        paste.backgroundColor = CLHex(0x7CF2B0, 1);
        paste.layer.cornerRadius = 12;
        paste.layer.shadowColor = CLHex(0x1d5a38, 1).CGColor; paste.layer.shadowOpacity = 1; paste.layer.shadowRadius = 0; paste.layer.shadowOffset = CGSizeMake(0, 2);
        paste.frame = CGRectMake(cw - 66, ry - 1, 56, 24);
        paste.tag = (NSInteger)idx - 1;
        objc_setAssociatedObject(paste, "row", row, OBJC_ASSOCIATION_ASSIGN);
        [paste addTarget:self action:@selector(_pasteBtn:) forControlEvents:UIControlEventTouchUpInside];
        [row addSubview:paste];
        ry += 22 + 7;
        NSString *t = [it.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (t.length) {
            UILabel *l = [[UILabel alloc] init];
            l.numberOfLines = 0; l.font = tf; l.textColor = CLHex(0xe8e8ea, 1);
            l.text = t;
            CGFloat lh = ceil([l sizeThatFits:CGSizeMake(tw, CGFLOAT_MAX)].height);
            l.frame = CGRectMake(12, ry, tw, lh);
            l.userInteractionEnabled = NO;
            [row addSubview:l];
            ry += lh + 7;
        }
        if (n) {
            CGFloat s2 = MIN(66, (tw - 3 * 6) / 4);
            NSUInteger show = MIN((NSUInteger)4, n);
            for (NSUInteger k = 0; k < show; k++) {
                UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(12 + k * (s2 + 6), ry, s2, s2)];
                iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; iv.layer.cornerRadius = 8;
                iv.backgroundColor = CLHex(0x2c3440, 1); iv.userInteractionEnabled = NO;
                [row addSubview:iv];
                MVItem *ii = it;
                dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                    UIImage *im = [ii imageAtIndex:k];
                    if (im) dispatch_async(dispatch_get_main_queue(), ^{ iv.image = im; });
                });
            }
            if (n > show) {   // ô cuối đè "+N"
                UILabel *more = [[UILabel alloc] initWithFrame:CGRectMake(12 + (show - 1) * (s2 + 6), ry, s2, s2)];
                more.text = [NSString stringWithFormat:@"+%lu", (unsigned long)(n - show)];
                more.textAlignment = NSTextAlignmentCenter; more.textColor = UIColor.whiteColor;
                more.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
                more.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55]; more.layer.cornerRadius = 8; more.clipsToBounds = YES;
                more.userInteractionEnabled = NO;
                [row addSubview:more];
            }
            ry += s2 + 8;
        }
        ry += 3;
        row.frame = CGRectMake(8, y, cw, ry);
        [row addTarget:self action:@selector(_rowTap:) forControlEvents:UIControlEventTouchUpInside];
        [row addTarget:self action:@selector(_rowDown:) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
        [row addTarget:self action:@selector(_rowUp:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
        row.menu = [MVDockBar clipMenuForItem:it];      // nhấn giữ: xem trước + Dán / ★ / Xoá
        row.showsMenuAsPrimaryAction = NO;
        [sc addSubview:row];
        y += ry + 8;
    }
    sc.contentSize = CGSizeMake(W, y + 8);
    [win addSubview:ov];
    gCLOverlay = ov;
    ov.alpha = 0;
    card.transform = CGAffineTransformMakeTranslation(0, 14);
    [UIView animateWithDuration:0.18 animations:^{ ov.alpha = 1; card.transform = CGAffineTransformIdentity; }];
}
+ (void)_rowDown:(UIButton *)b { b.backgroundColor = CLHex(0x25262b, 1); }
+ (void)_rowUp:(UIButton *)b { b.backgroundColor = CLHex(0x1b1b1f, 1); }
+ (void)_pasteBtn:(UIButton *)b { MVCLRow *r = objc_getAssociatedObject(b, "row"); if (r) [self _rowTap:r]; }
@end
