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

// màu kiểu Ⓐ (dễ đọc): nền khung gần đen, thẻ xám vừa, chữ trắng tinh hơi đậm
#define kCLCardBG  0x101012
#define kCLRowBG   0x2e2e35
#define kCLRowDown 0x3a3a43
#define kCLRowLine 0x4b4b55

// khung nổi chung: trả về thẻ chứa (đã gắn vào overlay), y bắt đầu nội dung = 45
+ (UIView *)_cardWithTitle:(NSString *)title from:(UIView *)anchor {
    UIWindow *win = anchor.window;
    if (!win) return nil;
    if (gCLOverlay) [gCLOverlay removeFromSuperview];
    [[UIImpactFeedbackGenerator new] impactOccurred];
    // khung: từ dưới tai thỏ xuống sát thanh nút
    UIView *bar = [MVKeyBar barView] ?: anchor;
    BOOL full = [MVKeyBar prefBool:@"kbClipFull" def:YES];   // mở dài: đè lên cả thanh nút + bàn phím
    CGFloat bottom = full ? win.bounds.size.height - MAX(win.safeAreaInsets.bottom, 6) - 4
                          : [bar convertRect:bar.bounds toView:win].origin.y - 6;
    CGFloat top = MAX(win.safeAreaInsets.top, 20) + 2;
    if (bottom - top < 160) bottom = top + 160;
    UIView *ov = [[UIView alloc] initWithFrame:CGRectMake(0, 0, win.bounds.size.width, bottom + 6)];
    ov.backgroundColor = UIColor.clearColor;
    UITapGestureRecognizer *tg = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_bgTap:)];
    tg.cancelsTouchesInView = NO;
    [ov addGestureRecognizer:tg];

    CGFloat W = win.bounds.size.width - 12;
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(6, top, W, bottom - top)];
    card.backgroundColor = CLHex(kCLCardBG, 0.985);
    card.layer.cornerRadius = 16;
    card.layer.borderWidth = 1; card.layer.borderColor = CLHex(0x3a3a3e, 1).CGColor;
    card.layer.shadowColor = UIColor.blackColor.CGColor; card.layer.shadowOpacity = 0.5; card.layer.shadowRadius = 14; card.layer.shadowOffset = CGSizeMake(0, 6);
    [ov addSubview:card];

    UILabel *h = [[UILabel alloc] initWithFrame:CGRectMake(14, 0, W - 70, 44)];
    h.text = title; h.textColor = UIColor.whiteColor; h.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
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
    if (full) {   // vạch kéo + vuốt xuống ở đầu khung để đóng
        UIView *grab = [[UIView alloc] initWithFrame:CGRectMake(W / 2 - 18, 4, 36, 4)];
        grab.backgroundColor = CLHex(0x5a5a60, 1); grab.layer.cornerRadius = 2;
        [card addSubview:grab];
        UIView *drag = [[UIView alloc] initWithFrame:CGRectMake(0, 0, W - 60, 44)];
        [drag addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(_drag:)]];
        [card addSubview:drag];
        ov.frame = win.bounds;
    }
    [win addSubview:ov];
    gCLOverlay = ov;
    return card;
}

+ (void)_present:(UIView *)card {
    UIView *ov = card.superview;
    ov.alpha = 0;
    card.transform = CGAffineTransformMakeTranslation(0, 14);
    [UIView animateWithDuration:0.18 animations:^{ ov.alpha = 1; card.transform = CGAffineTransformIdentity; }];
}

// đổ các thẻ tin vào 1 cột cuộn. grid = ảnh xếp lưới 2 cột (cột hẹp), blue = số thứ tự màu xanh dương (cột ảnh)
+ (void)_fill:(UIScrollView *)sc items:(NSArray<MVItem *> *)items empty:(NSString *)empty grid:(BOOL)grid blue:(BOOL)blue {
    CGFloat W = sc.bounds.size.width, pad = grid ? 4 : 8;
    UIFont *tf = [UIFont systemFontOfSize:grid ? 13.5 : 14.5 weight:UIFontWeightMedium];
    CGFloat y = grid ? 4 : 8, cw = W - 2 * pad, tw = cw - 22;
    if (!items.count) {
        UILabel *e = [[UILabel alloc] initWithFrame:CGRectMake(6, 20, W - 12, 40)];
        e.text = empty; e.textColor = CLHex(0xb4b4bc, 1); e.font = [UIFont systemFontOfSize:13.5]; e.textAlignment = NSTextAlignmentCenter;
        e.numberOfLines = 2;
        [sc addSubview:e];
    }
    uint32_t nc = blue ? 0x9cc8ff : 0x7CF2B0, nb = blue ? 0x14233a : 0x13261b, nl = blue ? 0x2d5a8c : 0x2f6b47;
    NSUInteger idx = 0;
    for (MVItem *it in items) {
        idx++;
        // thẻ tách rời: [số] thời gian ............ [Dán]  /  nội dung đầy đủ  /  ảnh
        MVCLRow *row = [MVCLRow buttonWithType:UIButtonTypeCustom];
        row.item = it;
        row.backgroundColor = CLHex(kCLRowBG, 1);
        row.layer.cornerRadius = 13;
        row.layer.borderWidth = 1; row.layer.borderColor = CLHex(kCLRowLine, 1).CGColor;
        CGFloat ry = 9;
        UILabel *num = [[UILabel alloc] initWithFrame:CGRectMake(10, ry, 22, 22)];
        num.text = [NSString stringWithFormat:@"%lu", (unsigned long)idx];
        num.textAlignment = NSTextAlignmentCenter; num.textColor = CLHex(nc, 1);
        num.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightBold];
        num.backgroundColor = CLHex(nb, 1); num.layer.cornerRadius = 11; num.clipsToBounds = YES;
        num.layer.borderWidth = 1; num.layer.borderColor = CLHex(nl, 1).CGColor;
        num.userInteractionEnabled = NO;
        [row addSubview:num];
        NSUInteger n = it.imageCount;
        CGFloat pw = grid ? 46 : 56;
        UILabel *meta = [[UILabel alloc] initWithFrame:CGRectMake(37, ry, cw - 37 - pw - 14, 22)];
        meta.font = [UIFont systemFontOfSize:11.5]; meta.textColor = CLHex(0xb4b4bc, 1);
        meta.adjustsFontSizeToFitWidth = YES; meta.minimumScaleFactor = 0.8;
        meta.text = (n && !grid) ? [NSString stringWithFormat:@"🖼 %lu ảnh · %@", (unsigned long)n, CLAgo(it.date)] : CLAgo(it.date);
        meta.userInteractionEnabled = NO;
        [row addSubview:meta];
        UIButton *paste = [UIButton buttonWithType:UIButtonTypeCustom];
        [paste setTitle:@"Dán" forState:UIControlStateNormal];
        [paste setTitleColor:CLHex(0x0b0b0c, 1) forState:UIControlStateNormal];
        paste.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
        paste.backgroundColor = CLHex(0x7CF2B0, 1);
        paste.layer.cornerRadius = 12;
        paste.layer.shadowColor = CLHex(0x1d5a38, 1).CGColor; paste.layer.shadowOpacity = 1; paste.layer.shadowRadius = 0; paste.layer.shadowOffset = CGSizeMake(0, 2);
        paste.frame = CGRectMake(cw - pw - 9, ry - 1, pw, 24);
        objc_setAssociatedObject(paste, "row", row, OBJC_ASSOCIATION_ASSIGN);
        [paste addTarget:self action:@selector(_pasteBtn:) forControlEvents:UIControlEventTouchUpInside];
        [row addSubview:paste];
        ry += 22 + 7;
        NSString *t = [it.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (t.length) {
            UILabel *l = [[UILabel alloc] init];
            l.numberOfLines = 0; l.font = tf; l.textColor = CLHex(0xf7f7f9, 1);
            NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new]; ps.lineSpacing = 2.5;
            l.attributedText = [[NSAttributedString alloc] initWithString:t attributes:@{ NSFontAttributeName: tf, NSForegroundColorAttributeName: CLHex(0xf7f7f9, 1), NSParagraphStyleAttributeName: ps, NSKernAttributeName: @0.15 }];
            CGFloat lh = ceil([l sizeThatFits:CGSizeMake(tw, CGFLOAT_MAX)].height);
            l.frame = CGRectMake(11, ry, tw, lh);
            l.userInteractionEnabled = NO;
            [row addSubview:l];
            ry += lh + 7;
        }
        if (n) {
            NSUInteger per = grid ? 2 : 4, show = MIN((NSUInteger)4, n);
            CGFloat gap = 6, s2 = grid ? floor((tw - gap) / 2) : MIN(66, (tw - 3 * gap) / 4);
            CGFloat ih = grid ? round(s2 * 0.78) : s2;
            for (NSUInteger k = 0; k < show; k++) {
                CGRect fr = CGRectMake(11 + (k % per) * (s2 + gap), ry + (k / per) * (ih + gap), s2, ih);
                UIImageView *iv = [[UIImageView alloc] initWithFrame:fr];
                iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; iv.layer.cornerRadius = 8;
                iv.backgroundColor = CLHex(0x3a3f4a, 1); iv.userInteractionEnabled = NO;
                [row addSubview:iv];
                MVItem *ii = it;
                dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                    UIImage *im = [ii imageAtIndex:k];
                    if (im) dispatch_async(dispatch_get_main_queue(), ^{ iv.image = im; });
                });
                if (k == show - 1 && n > show) {   // ô cuối đè "+N"
                    UILabel *more = [[UILabel alloc] initWithFrame:fr];
                    more.text = [NSString stringWithFormat:@"+%lu", (unsigned long)(n - show)];
                    more.textAlignment = NSTextAlignmentCenter; more.textColor = UIColor.whiteColor;
                    more.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
                    more.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55]; more.layer.cornerRadius = 8; more.clipsToBounds = YES;
                    more.userInteractionEnabled = NO;
                    [row addSubview:more];
                }
            }
            NSUInteger rows = (show + per - 1) / per;
            ry += rows * ih + (rows - 1) * gap + 8;
        }
        ry += 3;
        row.frame = CGRectMake(pad, y, cw, ry);
        [row addTarget:self action:@selector(_rowTap:) forControlEvents:UIControlEventTouchUpInside];
        [row addTarget:self action:@selector(_rowDown:) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
        [row addTarget:self action:@selector(_rowUp:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
        row.menu = [MVDockBar clipMenuForItem:it];      // nhấn giữ: xem trước + Dán / ★ / Xoá
        row.showsMenuAsPrimaryAction = NO;
        [sc addSubview:row];
        y += ry + (grid ? 6 : 8);
    }
    sc.contentSize = CGSizeMake(W, y + 8);
}

+ (void)_show:(NSString *)title items:(NSArray<MVItem *> *)items from:(UIView *)anchor empty:(NSString *)empty {
    UIView *card = [self _cardWithTitle:title from:anchor];
    if (!card) return;
    CGFloat W = card.bounds.size.width;
    UIScrollView *sc = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 45, W, card.bounds.size.height - 45)];
    sc.alwaysBounceVertical = YES;
    sc.indicatorStyle = UIScrollViewIndicatorStyleWhite;
    [card addSubview:sc];
    [self _fill:sc items:items empty:empty grid:NO blue:NO];
    [self _present:card];
}

// nút "Gần đây": 2 cột, trái 5 tin chữ, phải 5 tin ảnh, mỗi cột cuộn riêng
+ (void)showRecentBoth:(UIView *)anchor {
    NSMutableArray *txt = [NSMutableArray array], *img = [NSMutableArray array];
    for (MVItem *it in [self _history]) {
        if (it.imageCount) { if (img.count < 5) [img addObject:it]; }
        else if (it.text.length && txt.count < 5) [txt addObject:it];
        if (txt.count == 5 && img.count == 5) break;
    }
    UIView *card = [self _cardWithTitle:@"🕘 Tin gần đây" from:anchor];
    if (!card) return;
    CGFloat W = card.bounds.size.width, H = card.bounds.size.height, gap = 6;
    CGFloat cw = floor((W - 12 - gap) / 2);
    NSArray *cols = @[ @[ @"📝 Chữ", txt, @"Chưa có tin chữ", @NO, @0x2f6b47 ], @[ @"🖼 Ảnh", img, @"Chưa có tin ảnh", @YES, @0x2d5a8c ] ];
    for (NSUInteger c = 0; c < 2; c++) {
        NSArray *d = cols[c];
        CGFloat x0 = 6 + c * (cw + gap);
        UILabel *hl = [[UILabel alloc] initWithFrame:CGRectMake(x0 + 6, 49, cw - 12, 24)];
        hl.text = d[0]; hl.textColor = UIColor.whiteColor; hl.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
        [card addSubview:hl];
        UILabel *cnt = [[UILabel alloc] initWithFrame:hl.frame];
        cnt.text = [NSString stringWithFormat:@"%lu tin", (unsigned long)[d[1] count]];
        cnt.textAlignment = NSTextAlignmentRight; cnt.textColor = CLHex(0xb4b4bc, 1); cnt.font = [UIFont systemFontOfSize:12];
        [card addSubview:cnt];
        UIView *ul = [[UIView alloc] initWithFrame:CGRectMake(x0, 75, cw, 2)];
        ul.backgroundColor = CLHex((uint32_t)[d[4] unsignedIntValue], 1); ul.layer.cornerRadius = 1;
        [card addSubview:ul];
        UIScrollView *sc = [[UIScrollView alloc] initWithFrame:CGRectMake(x0 - 4, 81, cw + 8, H - 81)];
        sc.alwaysBounceVertical = YES;
        sc.showsVerticalScrollIndicator = NO;
        [card addSubview:sc];
        [self _fill:sc items:d[1] empty:d[2] grid:YES blue:[d[3] boolValue]];
    }
    [self _present:card];
}
+ (void)_drag:(UIPanGestureRecognizer *)g {
    UIView *card = g.view.superview;
    CGFloat dy = MAX(0, [g translationInView:card.superview].y);
    if (g.state == UIGestureRecognizerStateChanged) card.transform = CGAffineTransformMakeTranslation(0, dy);
    else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
        if (dy > 90 || [g velocityInView:card].y > 700) [self dismiss];
        else [UIView animateWithDuration:0.2 animations:^{ card.transform = CGAffineTransformIdentity; }];
    }
}
+ (void)_rowDown:(UIButton *)b { b.backgroundColor = CLHex(kCLRowDown, 1); }
+ (void)_rowUp:(UIButton *)b { b.backgroundColor = CLHex(kCLRowBG, 1); }
+ (void)_pasteBtn:(UIButton *)b { MVCLRow *r = objc_getAssociatedObject(b, "row"); if (r) [self _rowTap:r]; }
@end
