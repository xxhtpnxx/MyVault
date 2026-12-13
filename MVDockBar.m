#import "MVDockBar.h"
#import "MVShared.h"
#import "MVKeyBar.h"
#import "MVStore.h"
#import "MVAppHost.h"
#import "MVPanelController.h"
#import <objc/runtime.h>

// Dải icon chân bàn phím (giữa 😊 và nút CopyHTPN). Mã chức năng: MVDockAllButtons() trong MVShared.h

static NSArray<NSString *> *gIDs;          // icon đang hiện, theo thứ tự
static NSInteger gSize = 1;                // 0 nhỏ · 1 vừa · 2 lớn · 3 rất lớn · 4 to nhất
static BOOL gOn = YES;
static NSUInteger gVersion = 1;            // đổi cài đặt -> dựng lại nút
static NSInteger gNextIdx = 0;             // "Dán tin kế tiếp trong Thích"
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
@end

static UIColor *MVDockColor(NSString *a) {
    static NSDictionary *c;
    if (!c) c = @{ @"pimg": @0xF0997B, @"ptext": @0x85B7EB, @"again": @0x85B7EB, @"myphone": @0x97C459, @"scr": @0xFAC775,
                   @"clear": @0xF09595, @"search": @0x85B7EB, @"fav": @0xFAC775, @"kho": @0xC0DD97, @"bundle": @0xED93B1,
                   @"snip": @0x97C459, @"all": @0x85B7EB, @"copyall": @0x5DCAA5, @"ls": @0xFAC775, @"yt": @0xFAC775,
                   @"next": @0xF0997B, @"clean": @0xED93B1 };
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

+ (CGFloat)_pointSize {
    static const CGFloat sz[] = { 15, 18, 21, 24, 27, 27, 27, 27 };
    return sz[MAX(0, MIN(7, gSize))];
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
            if ([a isEqualToString:@"fav"] || [a isEqualToString:@"snip"]) {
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
    CGFloat h = MAX(CGRectGetHeight(left), [self _pointSize] + 14);
    row.frame = CGRectMake(x0, CGRectGetMidY(left) - h / 2, x1 - x0, h);
    // chia đều bề ngang: các icon căn giữa giữa hai nút của bàn phím
    NSUInteger n = row.subviews.count;
    CGFloat w = n ? row.bounds.size.width / n : 0;
    for (NSUInteger i = 0; i < n; i++) {
        MVDockButton *b = (MVDockButton *)row.subviews[i];
        b.frame = CGRectMake(i * w, 0, w, h);
        b.tintColor = MVDockColor(b.act) ?: tint ?: UIColor.labelColor;
        if (b.menu) b.menu = [self _menuFor:b.act];   // danh sách thư mục / câu mẫu mới nhất
    }
    row.hidden = NO;
    [dock bringSubviewToFront:row];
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
    // Lưu tin vừa chép vào thư mục: dựng menu lúc chạm (dữ liệu mới nhất)
    UIDeferredMenuElement *el = [UIDeferredMenuElement elementWithProvider:^(void (^done)(NSArray<UIMenuElement *> *)) {
        MVStore *st = MVDockStore();
        MVItem *it = MVDockNewest(^BOOL(MVItem *x) { return YES; });
        if (!st || !it) { done(@[[UIAction actionWithTitle:@"Chưa có dữ liệu — mở bảng CopyHTPN 1 lần trong app này" image:nil identifier:nil handler:^(__kindof UIAction *x) {}]]); return; }
        NSString *head = it.title.length ? it.title : [[it.text ?: @"📷 Ảnh" componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] firstObject];
        if (head.length > 40) head = [[head substringToIndex:40] stringByAppendingString:@"…"];
        NSMutableArray *groups = [NSMutableArray array];
        for (MVFolder *g in st.folders) {
            if (g.parentID.length) continue;
            NSMutableArray *subs = [NSMutableArray array];
            for (MVFolder *f in st.folders) if ([f.parentID isEqualToString:g.uid]) {
                MVFolder *ff = f;
                [subs addObject:[UIAction actionWithTitle:f.name image:nil identifier:nil handler:^(__kindof UIAction *x) { [st moveItem:it toFolder:ff]; }]];
            }
            MVFolder *gg = g;
            UIAction *self_ = [UIAction actionWithTitle:subs.count ? [NSString stringWithFormat:@"Cho vào %@", g.name] : g.name
                                                  image:[UIImage systemImageNamed:@"folder"] identifier:nil
                                                handler:^(__kindof UIAction *x) { [st moveItem:it toFolder:gg]; }];
            if (subs.count) { [subs insertObject:self_ atIndex:0]; [groups addObject:[UIMenu menuWithTitle:g.name image:[UIImage systemImageNamed:@"folder.fill"] identifier:nil options:0 children:subs]]; }
            else [groups addObject:self_];
        }
        if (!groups.count) [groups addObject:[UIAction actionWithTitle:@"Chưa có thư mục" image:nil identifier:nil handler:^(__kindof UIAction *x) {}]];
        done(@[[UIMenu menuWithTitle:[NSString stringWithFormat:@"Lưu: %@", head] image:nil identifier:nil options:UIMenuOptionsDisplayInline children:groups]]);
    }];
    return [UIMenu menuWithTitle:@"" children:@[el]];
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
