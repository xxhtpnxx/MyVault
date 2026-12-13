#import "MVDockBar.h"
#import "MVShared.h"
#import "MVKeyBar.h"
#import "MVStore.h"
#import "MVAppHost.h"
#import "MVPanelController.h"
#import "MVAutoSort.h"
#import <objc/runtime.h>

// Dải icon chân bàn phím (giữa 😊 và nút CopyHTPN). Mã chức năng: MVDockAllButtons() trong MVShared.h

static NSArray<NSString *> *gIDs;          // icon đang hiện, theo thứ tự
static NSInteger gSize = 1;                // 0 nhỏ · 1 vừa · 2 lớn · 3 rất lớn · 4 to nhất
static BOOL gOn = YES;
static NSUInteger gVersion = 1;            // đổi cài đặt -> dựng lại nút
static NSInteger gNextIdx = 0;             // "Dán tin kế tiếp trong Thích"
static CGFloat gPt = 18, gGap = 0, gDY = 0;   // cỡ icon · khoảng cách (0 = chia đều) · lên xuống
static BOOL gFrame = NO, gTwoRows = NO;       // khung quanh icon · 2 dòng
static CGFloat gBoxW = 0, gBoxH = 0;          // cỡ ô icon ngang / dọc (0 = tự động)
static const void *kRowKey = &kRowKey;
static const void *kVerKey = &kVerKey;

@interface MVDockButton : UIButton
@property (nonatomic, copy) NSString *act;
@end
@implementation MVDockButton
// vùng chạm rộng hơn hình (icon chỉ ~18pt)
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)e { return CGRectContainsPoint(CGRectInset(self.bounds, -2, -8), p); }
@end

@interface MVDockBar ()
+ (void)_tap:(MVDockButton *)b;
+ (void)_pan:(UIPanGestureRecognizer *)g;
+ (NSArray<UIMenuElement *> *)_folderMenu:(NSString *)a;
+ (UIMenu *)_menuFor:(NSString *)a;
@end

static UIColor *MVDockColor(NSString *a) {
    static NSDictionary *c;
    if (!c) c = @{ @"pimg": @0xF0997B, @"ptext": @0x85B7EB, @"again": @0x85B7EB, @"myphone": @0x97C459, @"scr": @0xFAC775,
                   @"clear": @0xF09595, @"search": @0x85B7EB, @"fav": @0xFAC775, @"kho": @0xC0DD97, @"bundle": @0xED93B1,
                   @"snip": @0x97C459, @"all": @0x85B7EB, @"copyall": @0x5DCAA5, @"ls": @0xFAC775, @"yt": @0xFAC775,
                   @"next": @0xF0997B, @"clean": @0xED93B1, @"merge": @0xEF9F27, @"gom": @0x5DCAA5, @"pfolder": @0x85B7EB };
    NSNumber *n = c[a];
    if (!n) return nil;   // không có màu riêng: theo màu phím
    unsigned h = n.unsignedIntValue;
    return [UIColor colorWithRed:((h >> 16) & 0xFF) / 255.0 green:((h >> 8) & 0xFF) / 255.0 blue:(h & 0xFF) / 255.0 alpha:1];
}

static NSArray *MVDockDef(NSString *a) {
    for (NSArray *d in MVDockAllButtons()) if ([d[2] isEqualToString:a]) return d;
    return nil;
}

#pragma mark - Dữ liệu (snapshot SpringBoard chép vào app)

static MVStore *MVDockStore(void) {
    [MVAppHost prepareScripts];
    MVStore *st = [MVStore shared];
    if (!st.isClient) return nil;
    [st reloadFromSnapshotIfChanged];
    return st;
}

static MVItem *MVDockNewest(BOOL (^ok)(MVItem *)) {
    MVItem *best = nil;
    for (MVItem *it in MVDockStore().items) if (ok(it) && (!best || [it.date compare:best.date] == NSOrderedDescending)) best = it;
    return best;
}

static NSString *MVDockMyPhone(void) {
    NSString *p = [NSHomeDirectory() stringByAppendingPathComponent:@"tmp/" kMVClientDirName "/settings.plist"];
    id v = [NSDictionary dictionaryWithContentsOfFile:p][@"allPrefs"][@"myPhone"];
    NSString *s = [v isKindOfClass:NSString.class] ? [v stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : nil;
    return s.length ? s : @"0977003393";
}

static void MVDockPaste(MVItem *it) {
    MVStore *st = [MVStore shared];
    if (!it || !st.isClient) return;
    if (it.type != MVItemTypeImage && !it.isBundle) { [st pasteLocally:it text:nil]; return; }   // chữ: app tự dán, tức thì
    [[NSNotificationCenter defaultCenter] postNotificationName:@"MVArmPaste" object:nil];        // ảnh: SpringBoard chép rồi báo app dán
    [st pasteItem:it text:nil];
}

@implementation MVDockBar

+ (void)setState:(uint64_t)v {
    NSArray *ids = MVDecodeDock(v);
    NSInteger size = (NSInteger)((v >> 50) & 7);
    BOOL on = !((v >> 53) & 1);
    if ([ids isEqualToArray:gIDs] && size == gSize && on == gOn) return;
    gIDs = ids; gSize = size; gOn = on;
    gVersion++;
}

+ (CGFloat)_pointSize { return gPt; }

+ (void)setLayout:(uint64_t)v {
    if (!((v >> 20) & 1)) return;   // chưa có cài đặt: giữ mặc định
    CGFloat pt = v & 0x3F, gap = (v >> 6) & 0x3F, dy = (CGFloat)((NSInteger)((v >> 12) & 0x3F) - 32);
    BOOL fr = (v >> 21) & 1, two = (v >> 22) & 1;
    CGFloat bw = (v >> 23) & 0x7F, bh = (v >> 30) & 0x7F;
    if (pt == gPt && gap == gGap && dy == gDY && fr == gFrame && two == gTwoRows && bw == gBoxW && bh == gBoxH) return;
    gPt = pt; gGap = gap; gDY = dy; gFrame = fr; gTwoRows = two; gBoxW = bw; gBoxH = bh;
    gVersion++;
}

+ (void)hideInDock:(UIView *)dock {
    UIView *row = objc_getAssociatedObject(dock, kRowKey);
    row.hidden = YES;
}

+ (void)layoutInDock:(UIView *)dock left:(CGRect)left rightX:(CGFloat)rightX tint:(UIColor *)tint {
    if (!gIDs) gIDs = MVDockDefaultOrder();
    UIView *row = objc_getAssociatedObject(dock, kRowKey);
    CGFloat x0 = CGRectGetMaxX(left) + 6, x1 = rightX - 6;
    if (!gOn || x1 - x0 < 60 || CGRectIsEmpty(left)) { row.hidden = YES; return; }
    if (!row) {
        row = [UIView new];
        row.backgroundColor = UIColor.clearColor;
        [dock addSubview:row];
        objc_setAssociatedObject(dock, kRowKey, row, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if ([objc_getAssociatedObject(row, kVerKey) unsignedIntegerValue] != gVersion) {
        for (UIView *v in row.subviews) [v removeFromSuperview];
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:[self _pointSize] weight:UIImageSymbolWeightSemibold];
        for (NSString *a in gIDs) {
            NSArray *d = MVDockDef(a);
            if (!d) continue;
            MVDockButton *b = [MVDockButton buttonWithType:UIButtonTypeSystem];
            b.act = a;
            [b setImage:[UIImage systemImageNamed:d[1] withConfiguration:cfg] forState:UIControlStateNormal];
            b.accessibilityLabel = d[0];
            if (gFrame) { b.layer.cornerRadius = 8; b.layer.borderWidth = 1; }
            if ([@[@"fav", @"snip", @"gom", @"pfolder"] containsObject:a]) {
                b.showsMenuAsPrimaryAction = YES;     // chạm là hiện menu (thư mục / câu mẫu)
                b.menu = [self _menuFor:a];
            } else if ([a isEqualToString:@"cursor"]) {
                UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(_pan:)];
                [b addGestureRecognizer:pan];
            } else {
                [b addTarget:self action:@selector(_tap:) forControlEvents:UIControlEventTouchUpInside];
            }
            [row addSubview:b];
        }
        objc_setAssociatedObject(row, kVerKey, @(gVersion), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // ô mỗi icon: cỡ icon + lề; 2 dòng thì chia nửa số icon mỗi dòng
    NSUInteger n = row.subviews.count;
    NSUInteger rows = (gTwoRows && n > 1) ? 2 : 1, cols = (n + rows - 1) / MAX((NSUInteger)1, rows);
    CGFloat cell = gBoxH > 0 ? gBoxH : MAX(gPt + (gFrame ? 14 : 10), 16);   // chiều cao ô
    CGFloat cellW = gBoxW > 0 ? gBoxW : (gFrame ? cell + 6 : 0);           // bề ngang ô (0 = cả phần chia)
    CGFloat lineGap = 4;
    CGFloat h = rows * cell + (rows - 1) * lineGap;
    CGFloat y = CGRectGetMidY(left) - h / 2 + gDY;
    y = MAX(0, MIN(y, dock.bounds.size.height - h));        // không ra ngoài khung bàn phím (ngoài khung thì chạm không ăn)
    row.frame = CGRectMake(x0, y, x1 - x0, h);
    CGFloat W = row.bounds.size.width;
    // khoảng cách 0 = chia đều cả bề ngang; > 0 = giữ khoảng cách đó, cả cụm căn giữa
    CGFloat baseW = cellW > 0 ? cellW : cell;
    CGFloat slotW = gGap > 0 ? MIN(baseW + gGap, W / MAX((NSUInteger)1, cols)) : W / MAX((NSUInteger)1, cols);
    UIColor *line = [(tint ?: UIColor.labelColor) colorWithAlphaComponent:0.35];
    for (NSUInteger i = 0; i < n; i++) {
        MVDockButton *b = (MVDockButton *)row.subviews[i];
        NSUInteger r = i / cols, c = i % cols;
        NSUInteger inRow = MIN(cols, n - r * cols);          // dòng cuối có thể ít icon hơn: vẫn căn giữa
        CGFloat start = (W - inRow * slotW) / 2;
        CGFloat bw = cellW > 0 ? MIN(slotW - (gGap > 0 ? 0 : 2), cellW) : slotW;
        b.frame = CGRectMake(start + c * slotW + (slotW - bw) / 2, r * (cell + lineGap), bw, cell);
        b.tintColor = MVDockColor(b.act) ?: tint ?: UIColor.labelColor;
        if (gFrame) {
            b.layer.borderColor = line.CGColor;
            b.backgroundColor = [(tint ?: UIColor.labelColor) colorWithAlphaComponent:0.08];
        }
    }
    row.hidden = NO;
    // luôn nằm trên cùng: không bị bóng đổ / nền của bàn phím tuỳ biến (BroadHTPN…) che
    row.layer.zPosition = 10000;
    [dock bringSubviewToFront:row];
    dock.layer.zPosition = MAX(dock.layer.zPosition, 1000);
    UIView *up = dock.superview;
    for (int k = 0; up && k < 2 && ![up isKindOfClass:UIWindow.class]; k++, up = up.superview) {
        // chỉ đổi thứ tự vẽ (zPosition), không đổi thứ tự nhận chạm của các lớp bàn phím
        if (up.superview && ![up.superview isKindOfClass:UIWindow.class]) up.layer.zPosition = MAX(up.layer.zPosition, 1000);
    }
}

#pragma mark - Menu (Lưu vào Thích, Câu mẫu)

+ (UIMenu *)_menuFor:(NSString *)a {
    if ([a isEqualToString:@"snip"]) {
        NSMutableArray *acts = [NSMutableArray array];
        for (NSString *sn in [MVKeyBar snippets])
            [acts addObject:[UIAction actionWithTitle:sn image:nil identifier:nil handler:^(__kindof UIAction *x) { [MVKeyBar insertText:sn]; }]];
        if (!acts.count) [acts addObject:[UIAction actionWithTitle:@"Chưa có câu mẫu (Cài đặt → Thanh nút → Mẫu)" image:nil identifier:nil handler:^(__kindof UIAction *x) {}]];
        return [UIMenu menuWithTitle:@"Câu mẫu" children:acts];
    }
    // Lưu vào Thích / Gom tin gộp / Dán tin của thư mục: dựng menu lúc chạm (dữ liệu mới nhất)
    void (^prov)(void (^)(NSArray<UIMenuElement *> *)) = ^(void (^done)(NSArray<UIMenuElement *> *)) { done([MVDockBar _folderMenu:a]); };
    UIDeferredMenuElement *el;
    if (@available(iOS 15.0, *)) el = [UIDeferredMenuElement elementWithUncachedProvider:prov];   // mỗi lần chạm đọc dữ liệu mới
    else el = [UIDeferredMenuElement elementWithProvider:prov];
    return [UIMenu menuWithTitle:@"" children:@[el]];
}

static UIAction *MVDockInfo(NSString *t) { return [UIAction actionWithTitle:t image:nil identifier:nil handler:^(__kindof UIAction *x) {}]; }

static NSString *MVDockHead(MVItem *it) {
    NSString *h = it.title.length ? it.title : [[it.text.length ? it.text : @"📷 Ảnh" componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] firstObject];
    return h.length > 38 ? [[h substringToIndex:38] stringByAppendingString:@"…"] : h;
}

// cây thư mục (nhóm ▸ thư mục con); pick nhận thư mục được chọn
static NSArray<UIMenuElement *> *MVDockFolderTree(MVStore *st, void (^pick)(MVFolder *)) {
    NSMutableArray *out = [NSMutableArray array];
    for (MVFolder *g in [st childrenOfFolder:nil]) {
        NSArray *kids = [st childrenOfFolder:g];
        MVFolder *gg = g;
        UIAction *own = [UIAction actionWithTitle:kids.count ? [NSString stringWithFormat:@"Chính %@", g.name] : g.name
                                            image:[UIImage systemImageNamed:@"folder"] identifier:nil handler:^(__kindof UIAction *x) { pick(gg); }];
        if (!kids.count) { [out addObject:own]; continue; }
        NSMutableArray *subs = [NSMutableArray arrayWithObject:own];
        for (MVFolder *f in kids) { MVFolder *ff = f; [subs addObject:[UIAction actionWithTitle:f.name image:nil identifier:nil handler:^(__kindof UIAction *x) { pick(ff); }]]; }
        [out addObject:[UIMenu menuWithTitle:g.name image:[UIImage systemImageNamed:@"folder.fill"] identifier:nil options:0 children:subs]];
    }
    if (!out.count) [out addObject:MVDockInfo(@"Chưa có thư mục")];
    return out;
}

+ (NSArray<UIMenuElement *> *)_folderMenu:(NSString *)a {
    MVStore *st = MVDockStore();
    if (!st) return @[MVDockInfo(@"Chưa có dữ liệu — mở bảng CopyHTPN 1 lần trong app này")];
    if ([a isEqualToString:@"pfolder"]) {   // dán tin mới nhất của thư mục (nhóm: gồm cả thư mục con)
        NSArray *tree = MVDockFolderTree(st, ^(MVFolder *f) {
            NSMutableSet *ids = [NSMutableSet setWithObject:f.uid];
            for (MVFolder *c in [st childrenOfFolder:f]) [ids addObject:c.uid];
            MVItem *it = MVDockNewest(^BOOL(MVItem *x) { return x.folderID && [ids containsObject:x.folderID]; });
            if (it) MVDockPaste(it);
            else [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeWarning];
        });
        return @[[UIMenu menuWithTitle:@"Dán tin mới nhất của thư mục" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:tree]];
    }
    BOOL gom = [a isEqualToString:@"gom"];
    MVItem *it = gom ? MVDockNewest(^BOOL(MVItem *x) { return x.isBundle; }) : MVDockNewest(^BOOL(MVItem *x) { return YES; });
    if (!it) return @[MVDockInfo(gom ? @"Chưa có tin gộp — dùng icon Gộp chữ + ảnh trước" : @"Chưa có tin nào")];
    void (^put)(MVFolder *) = ^(MVFolder *f) {
        if (gom) [MVAutoSort moveItem:it toFolder:f]; else [st moveItem:it toFolder:f];
        [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
    };
    NSMutableArray *top = [NSMutableArray array];
    // gợi ý giống lúc gom trong bảng: theo từ khoá thư mục (✨ … %), không có thì theo tên thư mục trong tin
    NSArray *sugs = it.text.length ? [MVAutoSort suggestionsFor:it limit:3] : @[];
    for (NSDictionary *g in sugs) {
        MVFolder *f = g[@"folder"];
        if (![f isKindOfClass:MVFolder.class]) continue;
        [top addObject:[UIAction actionWithTitle:[NSString stringWithFormat:@"✨ %@  ·  %@%%", f.name, g[@"score"]] image:nil identifier:nil handler:^(__kindof UIAction *x) { put(f); }]];
    }
    if (!top.count) {
        MVFolder *sug = [st suggestedFolderForItem:it];
        if (sug) [top addObject:[UIAction actionWithTitle:[@"✨ Gợi ý: " stringByAppendingString:sug.name] image:nil identifier:nil handler:^(__kindof UIAction *x) { put(sug); }]];
    }
    NSMutableArray *all = [NSMutableArray array];
    NSString *title = [NSString stringWithFormat:@"%@: %@", gom ? @"Gom" : @"Lưu", MVDockHead(it)];
    if (top.count) [all addObject:[UIMenu menuWithTitle:title image:nil identifier:nil options:UIMenuOptionsDisplayInline children:top]];
    [all addObject:[UIMenu menuWithTitle:top.count ? @"Thư mục khác" : title image:nil identifier:nil options:UIMenuOptionsDisplayInline children:MVDockFolderTree(st, put)]];
    return all;
}

#pragma mark - Chạm

+ (void)_tap:(MVDockButton *)b {
    NSString *a = b.act;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    UIApplication *app = UIApplication.sharedApplication;
    if ([@[@"undo", @"all", @"hide", @"kho", @"ls", @"yt", @"clear"] containsObject:a]) { [MVKeyBar performAction:a]; return; }
    if ([a isEqualToString:@"again"]) { [app sendAction:@selector(paste:) to:nil from:nil forEvent:nil]; return; }
    if ([a isEqualToString:@"myphone"]) { [MVKeyBar insertText:MVDockMyPhone()]; return; }
    if ([a isEqualToString:@"newline"]) { [MVKeyBar insertText:@"\n"]; return; }
    if ([a isEqualToString:@"scr"]) { [MVKeyBar runScriptAuto]; return; }
    if ([a isEqualToString:@"search"]) {
        [MVPanelController requestStartSearchTab:0 folder:nil];
        if (MVKeyBar.openTab) MVKeyBar.openTab(0);
        return;
    }
    if ([a isEqualToString:@"copyall"] || [a isEqualToString:@"clean"]) {
        UIResponder *r = [MVKeyBar currentResponder];
        if (![r conformsToProtocol:@protocol(UITextInput)]) return;
        id<UITextInput> ti = (id<UITextInput>)r;
        UITextRange *all = [ti textRangeFromPosition:ti.beginningOfDocument toPosition:ti.endOfDocument];
        NSString *t = all ? [ti textInRange:all] : nil;
        if (!t.length) return;
        if ([a isEqualToString:@"copyall"]) { [UIPasteboard generalPasteboard].string = t; return; }
        NSMutableArray *keep = [NSMutableArray array];   // bỏ dòng trống
        for (NSString *l in [t componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet])
            if ([l stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length) [keep addObject:l];
        NSString *clean = [keep componentsJoinedByString:@"\n"];
        if (![clean isEqualToString:t]) [ti replaceRange:all withText:clean];
        return;
    }
    if ([a isEqualToString:@"merge"]) {      // gộp tin chữ mới nhất + tin ảnh mới nhất thành 1 tin
        if (!MVDockStore()) { [MVKeyBar performAction:@"ls"]; return; }
        MVItem *t = MVDockNewest(^BOOL(MVItem *x) { return x.type != MVItemTypeImage && !x.isBundle && x.text.length; });
        MVItem *im = MVDockNewest(^BOOL(MVItem *x) { return x.type == MVItemTypeImage; });
        if (!t || !im) { [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeWarning]; return; }
        [[MVStore shared] attachImagesOf:im toItem:t];
        [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
        return;
    }
    // dán tin từ lịch sử / Thích
    if (!MVDockStore()) { [MVKeyBar performAction:@"ls"]; return; }   // app chưa có dữ liệu: mở bảng (lần sau dùng được ngay)
    MVItem *it = nil;
    if ([a isEqualToString:@"pimg"]) it = MVDockNewest(^BOOL(MVItem *x) { return x.type == MVItemTypeImage; });
    else if ([a isEqualToString:@"ptext"]) it = MVDockNewest(^BOOL(MVItem *x) { return x.type != MVItemTypeImage && !x.isBundle && x.text.length; });
    else if ([a isEqualToString:@"bundle"]) it = MVDockNewest(^BOOL(MVItem *x) { return x.isBundle; });
    else if ([a isEqualToString:@"next"]) {
        NSMutableArray *fav = [NSMutableArray array];
        for (MVItem *x in [MVStore shared].items) if (x.isFavorite) [fav addObject:x];
        [fav sortUsingComparator:^NSComparisonResult(MVItem *x, MVItem *y) { return MVCompareFavOrder(y, x); }];   // mới nhất trước
        if (fav.count) { if (gNextIdx >= (NSInteger)fav.count) gNextIdx = 0; it = fav[gNextIdx++]; }
    }
    if (it) MVDockPaste(it);
    else [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeWarning];
}

// Kéo con trỏ: giữ icon rồi vuốt trái / phải, mỗi ~9pt một chữ
+ (void)_pan:(UIPanGestureRecognizer *)g {
    static CGFloat done;
    if (g.state == UIGestureRecognizerStateBegan) { done = 0; [[[UISelectionFeedbackGenerator alloc] init] selectionChanged]; }
    if (g.state != UIGestureRecognizerStateChanged) return;
    CGFloat dx = [g translationInView:g.view].x;
    NSInteger steps = (NSInteger)((dx - done) / 9);
    if (!steps) return;
    done += steps * 9;
    UIResponder *r = [MVKeyBar currentResponder];
    if (![r conformsToProtocol:@protocol(UITextInput)]) return;
    id<UITextInput> ti = (id<UITextInput>)r;
    UITextRange *sel = ti.selectedTextRange;
    UITextPosition *from = sel ? (steps < 0 ? sel.start : sel.end) : ti.endOfDocument;
    UITextPosition *p = [ti positionFromPosition:from offset:steps];
    if (!p) p = steps < 0 ? ti.beginningOfDocument : ti.endOfDocument;
    ti.selectedTextRange = [ti textRangeFromPosition:p toPosition:p];
    [[[UISelectionFeedbackGenerator alloc] init] selectionChanged];
}

@end
