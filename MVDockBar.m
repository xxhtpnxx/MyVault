#import "MVDockBar.h"
#import "MVClipList.h"
#import "MVToast.h"
#import "MVPhonePicker.h"
#import "MVShared.h"
#import "MVKeyBar.h"
#import "MVStore.h"
#import "MVAppHost.h"
#import "MVPanelController.h"
#import "MVAutoSort.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import "MVSnipPopup.h"
#import "MVSendScript.h"
#import "MVScriptRunner.h"

// Dải icon chân bàn phím (giữa 😊 và nút CopyHTPN). Mã chức năng: MVDockAllButtons() trong MVShared.h

static NSArray<NSString *> *gIDs;          // icon đang hiện, theo thứ tự
static BOOL gOn = YES;
static NSUInteger gVersion = 1;            // đổi cài đặt -> dựng lại nút
static NSInteger gNextIdx = 0;             // "Dán tin kế tiếp trong Thích"
static CGFloat gPt = 18, gGap = 0, gDY = 0;   // cỡ icon · khoảng cách ngang (0 = chia đều) · lên xuống
static BOOL gFrame = NO, gTwoRows = NO;       // khung quanh icon · 2 dòng
static CGFloat gBoxW = 0, gBoxH = 0;          // cỡ ô icon ngang / dọc (0 = tự động)
// kiểu: 0 đặc · 1 nét mảnh · 2 ô vuông · 3 tròn viền · 4 tròn nền tối · 5 tròn nền màu · 6 tròn 3D · 7 chữ nhật 3D (như thanh nút)
static NSInteger gSet = 0, gArrange = 0;      // xếp: 0 thẳng hàng · 1 hai nhóm · 2 khay nền
static NSInteger gColorMode = 0;              // 0 nhiều màu · 1–7 màu có sẵn · 8 màu riêng
static uint32_t gColorHex = 0;
static CGFloat gRowGap = 6, gDX = 0;          // cách 2 dòng · trái / phải
static CGFloat gRoundD = 0;                   // đường kính nút tròn (0 = tự động)
static CGFloat gRadius = 0;                   // bo góc nút chữ nhật 3D (0 = theo phím 3D)
static NSInteger gGroupStyle = 0;             // 0 vạch ngăn mảnh · 1 vạch ngăn 3D nổi · 2 nút có cả chữ
static const void *kDiv3DKey = &kDiv3DKey;
static const void *kWellKey = &kWellKey;
static CGFloat gWellDepth = 0, gWellRadius = 12, gWellMargin = 4;   // hốc lõm (0 = tắt)
static __weak UIView *gActiveRow;              // hàng icon đang hiện (để giành điểm chạm trước mọi lớp)
static const void *kRowKey = &kRowKey;
static const void *kVerKey = &kVerKey;
static const void *kTrayKey = &kTrayKey;
static const void *kDivKey = &kDivKey;

@interface MVDockButton : UIButton
@end
@implementation MVDockButton
// vùng chạm rộng hơn hình
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)e { return CGRectContainsPoint(CGRectInset(self.bounds, -2, -6), p); }
@end

@interface MVDockBar ()
+ (void)_tap:(UIButton *)b;
+ (void)_pan:(UIPanGestureRecognizer *)g;
+ (NSArray<UIMenuElement *> *)_folderMenu:(NSString *)a;
+ (UIMenu *)_menuFor:(NSString *)a;
@end

static UIColor *MVDockHex(unsigned h) {
    return [UIColor colorWithRed:((h >> 16) & 0xFF) / 255.0 green:((h >> 8) & 0xFF) / 255.0 blue:(h & 0xFF) / 255.0 alpha:1];
}

// màu icon: nhiều màu (mỗi chức năng 1 màu) / 1 màu có sẵn / màu riêng
static UIColor *MVDockColor(NSString *a, UIColor *tint) {
    static const unsigned preset[8] = { 0, 0xFFFFFF, 0xAEAEB2, 0x7CFC7C, 0x64D2FF, 0xFFD60A, 0xFF6FAE, 0xFF9F0A };
    if (gColorMode == 8 && gColorHex) return MVDockHex(gColorHex);
    if (gColorMode >= 1 && gColorMode <= 7) return MVDockHex(preset[gColorMode]);
    static NSDictionary *c;
    if (!c) c = @{ @"pimg": @0xF0997B, @"ptext": @0x85B7EB, @"again": @0x85B7EB, @"myphone": @0x97C459, @"scr": @0xFAC775,
                   @"clear": @0xF09595, @"search": @0x85B7EB, @"fav": @0xFAC775, @"kho": @0xC0DD97, @"bundle": @0xED93B1,
                   @"snip": @0x97C459, @"snip2": @0x97C459, @"snip3": @0x97C459, @"snip4": @0x97C459, @"all": @0x85B7EB, @"copyall": @0x5DCAA5, @"ls": @0xFAC775, @"yt": @0xFAC775,
                   @"next": @0xF0997B, @"clean": @0xED93B1, @"merge": @0xEF9F27, @"gom": @0x5DCAA5, @"pfolder": @0x85B7EB, @"fcc": @0x64D2FF, @"fnc": @0xFF9F0A, @"call": @0x7CF2B0, @"mergeall": @0xEF9F27, @"khach": @0xEF9F27 };
    NSNumber *n = c[a];
    return n ? MVDockHex(n.unsignedIntValue) : (tint ?: UIColor.labelColor);
}

// chữ ngắn trên nút (kiểu "nút có cả chữ")
static NSString *MVDockShort(NSString *a) {
    static NSDictionary *d;
    if (!d) d = @{ @"pimg": @"Ảnh", @"ptext": @"Chữ", @"merge": @"Gộp", @"gom": @"Gom", @"pfolder": @"TM", @"again": @"Dán lại",
                   @"myphone": @"SĐT", @"scr": @"Script", @"undo": @"Hoàn", @"clear": @"Xoá", @"search": @"Tìm", @"fav": @"Lưu",
                   @"kho": @"Kho", @"cursor": @"Trỏ", @"bundle": @"Tin gộp", @"snip": @"Mẫu", @"snip2": @"Mẫu 2", @"snip3": @"Mẫu 3", @"snip4": @"Mẫu 4", @"all": @"All", @"copyall": @"Chép",
                   @"ls": @"L.Sử", @"yt": @"Thích", @"next": @"Tiếp", @"clean": @"Gọn", @"newline": @"Xuống", @"hide": @"Ẩn", @"panel": @"Bảng", @"emoji": @"Emoji", @"zshare": @"Gửi HD", @"send": @"Gửi căn", @"fcc": @"CC", @"fnc": @"NC", @"call": @"Gọi", @"mergeall": @"Gộp hết", @"khach": @"Khách", @"phien": @"Phiên" };
    return d[a] ?: @"";
}

// hình icon theo bộ: đặc (.fill nếu có) hoặc nét mảnh (bỏ .fill)
static UIImage *MVDockSymbol(NSString *name, BOOL line, UIImageSymbolConfiguration *cfg) {
    NSString *fill = [name hasSuffix:@".fill"] ? name : [name stringByAppendingString:@".fill"];
    NSString *thin = [name hasSuffix:@".fill"] ? [name substringToIndex:name.length - 5] : name;
    UIImage *img = nil;
    for (NSString *n in line ? @[thin, name] : @[fill, name]) if ((img = [UIImage systemImageNamed:n withConfiguration:cfg])) break;
    return [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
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
    NSString *p = [MVClientHome() stringByAppendingPathComponent:@"tmp/" kMVClientDirName "/settings.plist"];
    id v = [NSDictionary dictionaryWithContentsOfFile:p][@"allPrefs"][@"myPhone"];
    NSString *s = [v isKindOfClass:NSString.class] ? [v stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : nil;
    return s.length ? s : @"0977003393";
}

// Gộp xong: tin ảnh riêng vào Thùng rác 7 ngày (giống nút Gộp trong bảng). Tắt ở Cài đặt › mergeTrashImg
static BOOL MVDockMergeTrash(void) {
    NSString *p = [MVClientHome() stringByAppendingPathComponent:@"tmp/" kMVClientDirName "/settings.plist"];
    id v = [NSDictionary dictionaryWithContentsOfFile:p][@"allPrefs"][@"mergeTrashImg"];
    if (!v) v = [[NSUserDefaults alloc] initWithSuiteName:@"com.htpn.copyhtpn"].dictionaryRepresentation[@"mergeTrashImg"];
    return v ? [v boolValue] : YES;
}
static void MVDockMerge(MVStore *st, MVItem *im, MVItem *t) {
    [st attachImagesOf:im toItem:t];
    if (im.type == MVItemTypeImage && im != t && MVDockMergeTrash()) [st deleteItems:@[im]];
}

static void MVDockPaste(MVItem *it) {
    MVStore *st = [MVStore shared];
    if (!it || !st.isClient) return;
    UITextView *ev = [MVSnipPopup editingView];
    if (ev && it.text.length) {                                    // đang thêm câu mẫu: chữ vào ô đó
        NSString *t = ev.text ?: @"";
        NSRange sel = ev.selectedRange;
        if (sel.location == NSNotFound || NSMaxRange(sel) > t.length) sel = NSMakeRange(t.length, 0);
        ev.text = [t stringByReplacingCharactersInRange:sel withString:it.text];
        ev.selectedRange = NSMakeRange(sel.location + it.text.length, 0);
        [[NSNotificationCenter defaultCenter] postNotificationName:UITextViewTextDidChangeNotification object:ev];
        return;
    }
    if (it.type != MVItemTypeImage && !it.isBundle) { [st pasteLocally:it text:nil]; return; }   // chữ: app tự dán, tức thì
    [[NSNotificationCenter defaultCenter] postNotificationName:@"MVArmPaste" object:nil];        // ảnh: SpringBoard chép rồi báo app dán
    [st pasteItem:it text:nil];
}

@implementation MVDockBar

+ (NSArray *)recentHistory:(NSUInteger)n {
    MVStore *st = MVDockStore();
    if (!st) return @[];
    NSMutableArray *a = [NSMutableArray array];
    for (MVItem *it in st.items) if (!it.folderID.length && (it.text.length || it.imageCount)) [a addObject:it];
    [a sortUsingComparator:^NSComparisonResult(MVItem *x, MVItem *y) { return [y.date compare:x.date]; }];
    return a.count > n ? [a subarrayWithRange:NSMakeRange(0, n)] : a;
}
+ (void)pasteItem:(id)item { if ([item isKindOfClass:MVItem.class]) MVDockPaste(item); }

// Dán từ khung thư mục (nút T.mục CC / NC…): chạy script — của thư mục nếu có, không thì script nút CC / NC theo nhóm thư mục
// (CHUNG CƯ → CC, còn lại → NC). Mỗi lần ra bản khác 10–30 lần dán gần nhất của tin đó.
+ (void)pasteItemWithScript:(id)item {
    if (![item isKindOfClass:MVItem.class]) return;
    MVItem *it = item;
    MVStore *st = MVDockStore() ?: [MVStore shared];
    if (!it.folderID.length || !it.text.length || it.type == MVItemTypeImage || [MVSnipPopup editingView]) { MVDockPaste(it); return; }
    [MVAppHost prepareScripts];
    NSString *name = [MVScriptRunner scriptForItem:it];
    if (!name) {
        BOOL cc = [MVKeyBar textLooksCC:it.text folder:[st folderWithID:it.folderID]];
        NSString *b = [MVScriptRunner buttonScript:cc];
        if (b.length && [[NSFileManager defaultManager] fileExistsAtPath:[[MVScriptRunner scriptsDirectory] stringByAppendingPathComponent:b]]) name = b;
    }
    if (!name) { MVDockPaste(it); return; }
    NSString *err = nil;
    NSString *out = [MVScriptRunner freshOutput:name forItem:it error:&err];
    if (!out.length) {
        [MVToast showMessage:[NSString stringWithFormat:@"⚠️ Script %@ lỗi, dán bản gốc%@", name.stringByDeletingPathExtension, err.length ? [@": " stringByAppendingString:err] : @""]];
        MVDockPaste(it);
        return;
    }
    [MVScriptRunner recordOutput:out forItemUID:it.uid];
    if (it.isBundle) {   // chữ + ảnh: SpringBoard báo 1 dòng "script … · ảnh: kiểu lần này"
        [[NSNotificationCenter defaultCenter] postNotificationName:@"MVArmPaste" object:nil];
        [st pasteItem:it text:out note:name.stringByDeletingPathExtension];
    } else {
        [st pasteLocally:it text:out];
        [MVToast showMessage:[@"✨ Dán qua script " stringByAppendingString:name.stringByDeletingPathExtension]];
    }
}
+ (MVStore *)clientStore { return MVDockStore() ?: [MVStore shared]; }
+ (UIMenu *)folderMenuPick:(void (^)(id folder))pick {
    MVStore *st = MVDockStore() ?: [MVStore shared];
    return [UIMenu menuWithTitle:@"Chọn thư mục cho nút 📁" children:MVDockFolderTree(st, ^(MVFolder *f) { if (pick) pick(f); })];
}
+ (UIMenu *)clipMenuForItem:(id)item {
    MVStore *st = MVDockStore();
    if (!st || ![item isKindOfClass:MVItem.class]) return nil;
    MVItem *it = item;
    NSString *t = [it.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (t.length > 160) t = [[t substringToIndex:160] stringByAppendingString:@"…"];
    if (it.imageCount) t = [NSString stringWithFormat:@"%@%@🖼 %lu ảnh", t ?: @"", t.length ? @"\n" : @"", (unsigned long)it.imageCount];
    UIAction *paste = [UIAction actionWithTitle:@"Dán" image:[UIImage systemImageNamed:@"doc.on.clipboard"] identifier:nil handler:^(id _) { MVDockPaste(it); }];
    UIMenu *fav = [UIMenu menuWithTitle:@"★ Thích (lưu vào thư mục)" image:[UIImage systemImageNamed:@"star"] identifier:nil options:0
                               children:MVDockFolderTree(st, ^(MVFolder *f) { [MVAutoSort moveItem:it toFolder:f]; [MVToast showMessage:[@"★ Đã lưu vào 📁 " stringByAppendingString:f.name]]; })];
    UIAction *share = [UIAction actionWithTitle:@"Chia sẻ" image:[UIImage systemImageNamed:@"square.and.arrow.up"] identifier:nil handler:^(id _) { [MVClipList shareItem:it]; }];
    UIAction *grid = [UIAction actionWithTitle:@"🧩 Ghép tất cả ảnh thành 1 (bình luận)" image:[UIImage systemImageNamed:@"square.grid.3x3.fill"] identifier:nil handler:^(id _) { [st copyCollageOfItem:it caption:it]; }];
    UIAction *del = [UIAction actionWithTitle:@"Xoá khỏi Lịch sử" image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(id _) { [st deleteItems:@[it]]; }];
    del.attributes = UIMenuElementAttributesDestructive;
    return [UIMenu menuWithTitle:t ?: @"" children:it.imageCount >= 2 ? @[paste, grid, share, fav, del] : @[paste, share, fav, del]];
}

static BOOL gFull = NO;
static void (^gOpenPanel)(void);
static __weak UIView *gEmojiBtn;
static BOOL gHideLand = NO;
+ (void)setHideLandscape:(BOOL)h { if (h != gHideLand) { gHideLand = h; gVersion++; } }
static BOOL MVDockLandscapeHidden(void) { CGRect b = UIScreen.mainScreen.bounds; return gHideLand && b.size.width > b.size.height; }
+ (BOOL)fullWidth { return gFull && gOn && !MVDockLandscapeHidden(); }
+ (void)setOpenPanel:(void (^)(void))open { gOpenPanel = [open copy]; }
+ (void)setEmojiButton:(UIView *)b { if (b) gEmojiBtn = b; }

+ (void)setState:(uint64_t)v extra:(uint64_t)v2 {
    NSMutableArray *ids = [MVDecodeDockAll(v, v2) mutableCopy];
    BOOL on = !((v >> 53) & 1), full = (v2 >> 21) & 1 ? (v2 >> 20) & 1 : NO;
    if ([ids isEqualToArray:gIDs] && on == gOn && full == gFull) return;
    gIDs = ids; gOn = on; gFull = full;
    gVersion++;
}

// Icon "Emoji": bấm hộ nút 😊 gốc (đang ẩn); không có thì đổi thẳng sang bàn phím emoji
// Icon "Emoji": bấm hộ nút 😊 gốc (không gọi API ẩn đổi bàn phím: làm văng app)
static void MVDockEmoji(void) {
    UIView *b = gEmojiBtn;
    UIControl *c = [b isKindOfClass:UIControl.class] ? (UIControl *)b : nil;
    if (!c) for (UIView *s in b.subviews) if ([s isKindOfClass:UIControl.class]) { c = (UIControl *)s; break; }
    if (c) {
        [c sendActionsForControlEvents:UIControlEventTouchDown];
        [c sendActionsForControlEvents:UIControlEventTouchUpInside];
    }
}

+ (void)setLayout:(uint64_t)v {
    if (!((v >> 20) & 1)) return;   // chưa có cài đặt: giữ mặc định
    CGFloat pt = v & 0x3F, gap = (v >> 6) & 0x3F, dy = (CGFloat)((NSInteger)((v >> 12) & 0x3F) - 32);
    BOOL fr = (v >> 21) & 1, two = (v >> 22) & 1;
    CGFloat bw = (v >> 23) & 0x7F, bh = (v >> 30) & 0x7F;
    CGFloat wd = gWellDepth, wr = gWellRadius, wm = gWellMargin;
    if ((v >> 44) & 1) {   // bản mới: lên xuống rộng hơn + hốc lõm
        dy = (CGFloat)((NSInteger)((v >> 37) & 0x7F) - 64);
        wd = (v >> 45) & 0x7F; wr = (v >> 52) & 0x1F; wm = (v >> 57) & 0xF;
    }
    if (pt == gPt && gap == gGap && dy == gDY && fr == gFrame && two == gTwoRows && bw == gBoxW && bh == gBoxH
        && wd == gWellDepth && wr == gWellRadius && wm == gWellMargin) return;
    gPt = pt; gGap = gap; gDY = dy; gFrame = fr; gTwoRows = two; gBoxW = bw; gBoxH = bh;
    gWellDepth = wd; gWellRadius = wr; gWellMargin = wm;
    gVersion++;
}

+ (void)setStyle:(uint64_t)v {
    if (!((v >> 46) & 1)) return;
    uint32_t hex = (uint32_t)(v & 0xFFFFFF);
    NSInteger cm = (NSInteger)((v >> 25) & 0xF), set = (NSInteger)((v >> 29) & 7), ar = (NSInteger)((v >> 32) & 3);
    CGFloat rg = (v >> 34) & 0x1F, dx = (CGFloat)((NSInteger)((v >> 39) & 0x7F) - 64), rd = (v >> 47) & 0x3F, ra = (v >> 53) & 0x3F;
    NSInteger gs = (NSInteger)((v >> 59) & 3);
    if (hex == gColorHex && cm == gColorMode && set == gSet && ar == gArrange && rg == gRowGap && dx == gDX && rd == gRoundD && ra == gRadius && gs == gGroupStyle) return;
    gColorHex = hex; gColorMode = cm; gSet = set; gArrange = ar; gRowGap = rg; gDX = dx; gRoundD = rd; gRadius = ra; gGroupStyle = gs;
    gVersion++;
}

// Điểm chạm rơi vào 1 nút ở chân bàn phím: trả về nút đó, vượt mọi lớp phím / bóng / nút khác
+ (UIView *)hitInView:(UIView *)v point:(CGPoint)p {
    UIView *row = gActiveRow;
    if (!row || row.hidden || !row.window || row.window != v.window || row.alpha < 0.01) return nil;
    CGPoint q = [row convertPoint:p fromView:v];
    if (!CGRectContainsPoint(CGRectInset(row.bounds, -4, -8), q)) return nil;
    UIView *best = nil; CGFloat bestD = CGFLOAT_MAX;
    for (UIView *b in row.subviews) {
        if (![b isKindOfClass:UIButton.class] || b.hidden || b.tag == 7799) continue;   // 7799 = vạch ngăn 3D
        CGRect r = CGRectInset(b.frame, -4, -6);
        if (!CGRectContainsPoint(r, q)) continue;
        CGFloat dx = q.x - CGRectGetMidX(b.frame), dy = q.y - CGRectGetMidY(b.frame), d = dx * dx + dy * dy;
        if (d < bestD) { bestD = d; best = b; }          // vùng nới rộng chồng nhau: lấy nút gần nhất
    }
    return best;
}

+ (BOOL)dock:(UIView *)dock containsPoint:(CGPoint)p {
    UIView *row = objc_getAssociatedObject(dock, kRowKey);
    if (!row || row.hidden || !row.window) return NO;
    return CGRectContainsPoint(CGRectInset(row.frame, -2, -6), p);
}

+ (void)hideInDock:(UIView *)dock {
    UIView *row = objc_getAssociatedObject(dock, kRowKey);
    row.hidden = YES;
}

+ (void)_buildIn:(UIView *)row {
    for (UIView *v in [row.subviews copy]) [v removeFromSuperview];
    objc_setAssociatedObject(row, kDiv3DKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    BOOL line = gSet == 1 || gSet == 2 || gSet == 3;
    CGFloat pt = gPt;                                   // cỡ icon riêng, cỡ nút tròn riêng (icon luôn nằm giữa nút)
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:pt weight:UIImageSymbolWeightSemibold];
    for (NSString *a in gIDs) {
        NSArray *d = MVDockDef(a);
        if (!d) continue;
        UIButton *b = gSet >= 6 ? [MVKeyBar make3DButton] : [MVDockButton buttonWithType:UIButtonTypeSystem];
        b.accessibilityIdentifier = a;
        b.accessibilityLabel = d[0];
        if (gSet >= 3) {
            // nút tròn: icon là lớp riêng, giữ tỷ lệ, đặt giữa mặt nút (không để nút kéo giãn hình)
            UIImageView *iv = [[UIImageView alloc] initWithImage:MVDockSymbol(d[1], line, cfg)];
            iv.contentMode = UIViewContentModeScaleAspectFit;
            iv.userInteractionEnabled = NO;
            iv.tag = 7701;
            [b addSubview:iv];
            if (gGroupStyle == 2 && gSet == 7) {      // nút chữ nhật 3D có cả chữ, như thanh nút phía trên
                UILabel *lb = [UILabel new];
                lb.tag = 7702;
                lb.text = MVDockShort(a);
                lb.font = [UIFont systemFontOfSize:MAX(9, gPt * 0.62) weight:UIFontWeightSemibold];
                lb.userInteractionEnabled = NO;
                [b addSubview:lb];
            }
        } else {
            [b setImage:MVDockSymbol(d[1], line, cfg) forState:UIControlStateNormal];
        }
        if ([a hasPrefix:@"snip"]) {       // Câu mẫu 1–4 của chân bàn phím (khác thanh nút trên): bảng 2 khung
            [b addTarget:self action:@selector(_snipTap:) forControlEvents:UIControlEventTouchUpInside];
        } else if ([@[@"fav", @"gom", @"pfolder", @"merge"] containsObject:a]) {
            b.showsMenuAsPrimaryAction = YES;     // chạm là hiện menu (thư mục / câu mẫu)
            b.menu = [self _menuFor:a];
        } else if ([a isEqualToString:@"cursor"]) {
            [b addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(_pan:)]];
        } else {
            [b addTarget:self action:@selector(_tap:) forControlEvents:UIControlEventTouchUpInside];
            if ([a isEqualToString:@"send"]) MVSendScriptAttach(b);   // nhấn giữ: bật / tắt script khi gửi
        }
        [row addSubview:b];
    }
    objc_setAssociatedObject(row, kVerKey, @(gVersion), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

+ (void)layoutInDock:(UIView *)dock left:(CGRect)left rightX:(CGFloat)rightX tint:(UIColor *)tint {
    if (!gIDs) gIDs = MVDockDefaultOrder();
    UIView *row = objc_getAssociatedObject(dock, kRowKey);
    CGFloat x0 = CGRectGetMaxX(left) + 6, x1 = rightX - 6;
    if (!gOn || MVDockLandscapeHidden() || x1 - x0 < 60 || CGRectIsEmpty(left)) { row.hidden = YES; return; }
    if (!row) {
        row = [UIView new];
        row.backgroundColor = UIColor.clearColor;
        [dock addSubview:row];
        objc_setAssociatedObject(dock, kRowKey, row, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if ([objc_getAssociatedObject(row, kVerKey) unsignedIntegerValue] != gVersion) [self _buildIn:row];
    NSMutableArray<UIButton *> *btns = [NSMutableArray array];
    for (UIView *v in row.subviews) if ([v isKindOfClass:UIButton.class] && v.tag != 7799) [btns addObject:(UIButton *)v];
    NSUInteger n = btns.count;
    if (!n) { row.hidden = YES; return; }

    // ---- cỡ ô ----
    BOOL round = gSet >= 3 && gSet <= 6, k3d = gSet >= 6, rect3d = gSet == 7, framed = !round && !rect3d && (gFrame || gSet == 2);
    CGFloat depth = k3d ? [MVKeyBar depth3D] : 0;
    CGFloat cellH = round ? (gRoundD > 0 ? gRoundD : MAX(gPt + 10, 20))
                          : (gBoxH > 0 ? gBoxH : MAX(gPt + (framed || rect3d ? 14 : 10), 16));
    BOOL labeled = rect3d && gGroupStyle == 2;
    NSUInteger rows0 = (gTwoRows && n > 1) ? 2 : 1;
    // vùng được dùng: từ mép trên khung chân bàn phím (ngay dưới hàng phím) xuống tới trên vạch Home
    // (đo theo màn hình: cửa sổ bàn phím không cao bằng màn hình)
    CGFloat limit = dock.bounds.size.height;
    UIScreen *scr = dock.window.screen ?: UIScreen.mainScreen;
    CGPoint sb = [dock convertPoint:CGPointMake(0, scr.bounds.size.height - 3) fromCoordinateSpace:scr.coordinateSpace];   // xuống sát mép màn hình
    if (sb.y > 20) limit = sb.y;   // tới sát mép màn hình (ngoài khung chân bàn phím vẫn chạm được nhờ hitTest)
    {   // to quá không vừa: thu nhỏ ô cho vừa vùng đó
        CGFloat dep = k3d ? [MVKeyBar depth3D] : 0, padY = gArrange == 2 ? 10 : 0;
        CGFloat maxCell = (limit - padY - (rows0 - 1) * gRowGap) / rows0 - dep;
        if (maxCell > 8 && cellH > maxCell) cellH = maxCell;
    }
    // nút tròn: "bề ngang ô" > đường kính thì thành viên thuốc (trước đây tròn luôn bỏ qua bề ngang)
    CGFloat cellW = round ? (gBoxW > cellH ? gBoxW : cellH) : (gBoxW > 0 ? gBoxW : (rect3d ? floor(cellH * (labeled ? 2.4 : 1.6)) : (framed || gArrange == 1 ? cellH + 8 : 0)));   // 0 = cả phần chia
    CGFloat bh = cellH + depth;                                // nút 3D: thêm thân phím phía dưới
    NSUInteger rows = (gTwoRows && n > 1) ? 2 : 1;
    CGFloat blockH = rows * bh + (rows - 1) * gRowGap;
    CGFloat pad = gArrange == 2 ? 5 : 0;                       // khay nền: lề trong
    CGFloat rowH = blockH + 2 * pad;

    // ---- vị trí: căn giữa theo nút 😊, lên / xuống chỉ trong vùng dưới hàng phím → trên vạch Home ----
    // lên / xuống: chỉ chặn đáy (trên vạch Home); được vượt lên trên mép khung chân bàn phím
    // (chạm vẫn ăn nhờ -[UIKeyboardDockView pointInside:] trong Tweak.x)
    CGFloat y = CGRectGetMidY(left) - rowH / 2 + gDY;
    y = MAX(0, MIN(y, limit - rowH));
    row.frame = CGRectMake(x0 + gDX, y, x1 - x0, rowH);
    CGFloat W = row.bounds.size.width - 2 * pad;

    // ---- khung từng nút theo kiểu xếp ----
    CGRect frames[20];
    CGRect *fp = frames;                                       // khối (block) không dùng thẳng mảng C được
    CGFloat divX = -1;
    CGRect groupL = CGRectNull, groupR = CGRectNull;
    // khoảng cách icon: tính từ mép icon nhìn thấy (icon trơn chỉ rộng bằng cỡ hình, không phải cả ô cao)
    CGFloat seenW = cellW > 0 ? cellW : (round ? cellH : gPt + 4);
    void (^grid)(NSUInteger, NSUInteger, CGFloat, CGFloat, CGFloat) = ^(NSUInteger from, NSUInteger count, CGFloat gx0, CGFloat gw, CGFloat slot) {
        NSUInteger cols = (count + rows - 1) / rows;
        for (NSUInteger k = 0; k < count && from + k < 16; k++) {
            NSUInteger r = k / cols, c = k % cols, inRow = MIN(cols, count - r * cols);
            CGFloat sw = slot > 0 ? slot : gw / MAX((NSUInteger)1, cols);
            CGFloat start = gx0 + (gw - inRow * sw) / 2;          // dòng ít icon hơn vẫn căn giữa
            CGFloat gp = gGap > 0 ? gGap : 2;                      // khoảng hở thật giữa 2 nút (hết chỗ thì nút hẹp lại)
            CGFloat w = cellW > 0 ? MAX(10, MIN(cellW, sw - gp)) : sw, hh = bh;
            if (round) {                                     // nút tròn: vuông (rộng = cao), ô hẹp thì thu nhỏ cả 2 chiều
                CGFloat dd = MAX(10, MIN(cellH, sw - gp));
                w = dd; hh = dd + depth;
                if (gBoxW > cellH) w = MAX(dd, MIN(gBoxW, sw - gp));   // có chỉnh bề ngang: viên thuốc
            }
            fp[from + k] = CGRectMake(start + c * sw + (sw - w) / 2, pad + r * (bh + gRowGap) + (bh - hh) / 2, w, hh);
        }
    };
    if (gArrange == 1 && n >= 2) {                              // 2 nhóm: nửa đầu bên trái, nửa sau bên phải
        NSUInteger nl = (n + 1) / 2, nr = n - nl;
        NSUInteger cl = (nl + rows - 1) / rows, cr = (nr + rows - 1) / rows;
        CGFloat mid = 14;
        CGFloat slot = seenW + (gGap > 0 ? gGap : 6);
        slot = MIN(slot, (W - mid) / MAX((NSUInteger)1, cl + cr));
        CGFloat lw = cl * slot, rw = cr * slot, sx = pad + (W - lw - mid - rw) / 2;
        grid(0, nl, sx, lw, slot);
        grid(nl, nr, sx + lw + mid, rw, slot);
        divX = sx + lw + mid / 2;
        groupL = CGRectNull; groupR = CGRectNull;
        for (NSUInteger i = 0; i < n && i < 16; i++) { if (i < nl) groupL = CGRectUnion(groupL, frames[i]); else groupR = CGRectUnion(groupR, frames[i]); }
    } else {
        NSUInteger cols = (n + rows - 1) / rows;
        CGFloat slot = gGap > 0 ? MIN(seenW + gGap, W / MAX((NSUInteger)1, cols)) : 0;   // 0 = chia đều cả bề ngang
        grid(0, n, pad, W, slot);
    }

    // ---- khay nền (D) + vạch ngăn (C) ----
    CALayer *tray = objc_getAssociatedObject(row, kTrayKey), *div = objc_getAssociatedObject(row, kDivKey);
    if (!tray) { tray = [CALayer layer]; [row.layer insertSublayer:tray atIndex:0]; objc_setAssociatedObject(row, kTrayKey, tray, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    if (!div) { div = [CALayer layer]; [row.layer insertSublayer:div atIndex:0]; objc_setAssociatedObject(row, kDivKey, div, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    UIColor *ink = tint ?: UIColor.labelColor;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    tray.hidden = gArrange != 2;
    if (!tray.hidden) {
        CGRect bb = CGRectNull;
        for (NSUInteger i = 0; i < n && i < 16; i++) bb = CGRectUnion(bb, frames[i]);
        tray.frame = CGRectInset(bb, -pad - 2, -pad);
        tray.cornerRadius = MIN(16, tray.frame.size.height / 2);
        tray.backgroundColor = [ink colorWithAlphaComponent:0.07].CGColor;
        tray.borderWidth = 1; tray.borderColor = [ink colorWithAlphaComponent:0.22].CGColor;
    }
    div.hidden = divX < 0 || gGroupStyle == 1;
    if (!div.hidden) {   // rãnh lõm: đường tối + đường sáng sát bên
        div.frame = CGRectMake(divX - 1, pad + 2, 2.5, blockH - 4);
        div.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35 + 0.5 * gWellDepth / 100.0].CGColor;
        div.cornerRadius = 1.2;
        div.borderWidth = 0;
        div.shadowColor = UIColor.whiteColor.CGColor; div.shadowOpacity = 0.18; div.shadowRadius = 0; div.shadowOffset = CGSizeMake(1, 0);
    }
    // 2 nhóm: mỗi nhóm nằm trong 1 hốc lõm (nền tối + bóng đổ vào trong) cho có chiều sâu
    NSArray *wells = objc_getAssociatedObject(row, kWellKey);
    if (!wells) {
        NSMutableArray *w = [NSMutableArray array];
        for (int k = 0; k < 2; k++) {
            CALayer *well = [CALayer layer];
            well.masksToBounds = YES;
            CAShapeLayer *inner = [CAShapeLayer layer];
            inner.fillRule = kCAFillRuleEvenOdd;
            inner.fillColor = UIColor.blackColor.CGColor;
            inner.shadowColor = UIColor.blackColor.CGColor;
            inner.shadowOpacity = 0.9; inner.shadowRadius = 3.5; inner.shadowOffset = CGSizeMake(0, 2.5);
            [well addSublayer:inner];
            [row.layer insertSublayer:well atIndex:0];
            [w addObject:well];
        }
        wells = w;
        objc_setAssociatedObject(row, kWellKey, wells, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGRect gr[2] = { groupL, groupR };
    for (int k = 0; k < 2; k++) {
        CALayer *well = wells[k];
        well.hidden = CGRectIsNull(gr[k]) || divX < 0 || gWellDepth <= 0;
        if (well.hidden) continue;
        CGFloat dd = gWellDepth / 100.0;
        CGRect f = CGRectInset(gr[k], -gWellMargin, -gWellMargin);
        well.frame = f;
        CGFloat cr = MIN(gWellRadius, f.size.height / 2);
        well.cornerRadius = cr;
        well.backgroundColor = [UIColor colorWithWhite:0 alpha:0.10 + 0.55 * dd].CGColor;
        well.borderWidth = 0.75;
        well.borderColor = [UIColor colorWithWhite:1 alpha:0.03 + 0.12 * dd].CGColor;      // mép sáng nhẹ
        CAShapeLayer *inner = well.sublayers.firstObject;
        inner.shadowOpacity = 0.3 + 0.65 * dd; inner.shadowRadius = 1.5 + 5 * dd; inner.shadowOffset = CGSizeMake(0, 1 + 3.5 * dd);
        CGRect b0 = CGRectMake(0, 0, f.size.width, f.size.height);
        UIBezierPath *path = [UIBezierPath bezierPathWithRect:CGRectInset(b0, -20, -20)];
        [path appendPath:[UIBezierPath bezierPathWithRoundedRect:b0 cornerRadius:cr]];
        inner.frame = b0;
        inner.path = path.CGPath;
    }
    [CATransaction commit];
    // vạch ngăn 3D nổi: một phím 3D hẹp (cùng chất liệu nút thanh trên), không nhận chạm
    UIButton *d3 = objc_getAssociatedObject(row, kDiv3DKey);
    if (divX >= 0 && gGroupStyle == 1) {
        if (!d3) {
            d3 = [MVKeyBar make3DButton];
            d3.userInteractionEnabled = NO;
            d3.tag = 7799;
            [row insertSubview:d3 atIndex:0];
            objc_setAssociatedObject(row, kDiv3DKey, d3, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        d3.hidden = NO;
        d3.frame = CGRectMake(divX - 4, pad, 8, blockH);
        [MVKeyBar set3DButton:d3 corner:4];
    } else d3.hidden = YES;

    // ---- màu + kiểu từng nút ----
    for (NSUInteger i = 0; i < n && i < 16; i++) {
        UIButton *b = btns[i];
        b.frame = frames[i];
        UIColor *c = MVDockColor(b.accessibilityIdentifier, tint);
        b.tintColor = c;
        b.layer.borderWidth = 0; b.backgroundColor = nil; b.layer.cornerRadius = 0;
        UIImageView *iv = [b viewWithTag:7701];
        UILabel *lb = [b viewWithTag:7702];
        if (iv) {   // icon giữa mặt nút: cỡ theo "cỡ icon", không quá ~70% mặt nút
            CGFloat fw = b.bounds.size.width, fh = b.bounds.size.height - (k3d ? depth : 0);   // nút 3D: thân phím nằm dưới mặt
            CGFloat sz = MIN(gPt, MIN(fw, fh) * 0.7);
            if (lb) {   // icon + chữ, cả cặp căn giữa
                sz = MIN(sz, fh * 0.6);
                lb.textColor = c;
                CGFloat lw = MIN([lb sizeThatFits:CGSizeMake(200, fh)].width, fw - sz - 9);
                CGFloat sx = (fw - sz - 3 - lw) / 2;
                iv.frame = CGRectMake(sx, (fh - sz) / 2, sz, sz);
                lb.frame = CGRectMake(sx + sz + 3, 0, lw, fh);
                [b bringSubviewToFront:lb];
            } else {
                iv.frame = CGRectMake((fw - sz) / 2, (fh - sz) / 2, sz, sz);
            }
            [b bringSubviewToFront:iv];
        }
        // nút 3D: tròn luôn tròn; chữ nhật theo "bo góc" (0 = theo cài đặt phím 3D)
        if (k3d) [MVKeyBar set3DButton:b corner:(round ? MIN(b.bounds.size.width, b.bounds.size.height) / 2 : (gRadius > 0 ? gRadius : -1))];
        if (k3d) continue;                                     // nút 3D tự vẽ theo cài đặt phím 3D của thanh nút
        CGFloat r = round ? MIN(b.frame.size.width, b.frame.size.height) / 2 : 7;
        if (framed && gArrange != 2) {
            b.layer.cornerRadius = r; b.layer.borderWidth = 1;
            b.layer.borderColor = (gSet == 2 ? [c colorWithAlphaComponent:0.8] : [ink colorWithAlphaComponent:0.35]).CGColor;
            if (gSet != 2) b.backgroundColor = [ink colorWithAlphaComponent:0.08];
        } else if (gSet == 3) {
            b.layer.cornerRadius = r; b.layer.borderWidth = 1.5; b.layer.borderColor = [c colorWithAlphaComponent:0.65].CGColor;
        } else if (gSet == 4) {
            b.layer.cornerRadius = r; b.layer.borderWidth = 1; b.layer.borderColor = [UIColor colorWithWhite:0.29 alpha:1].CGColor;
            b.backgroundColor = [UIColor colorWithRed:0.165 green:0.165 blue:0.18 alpha:1];
        } else if (gSet == 5) {
            b.layer.cornerRadius = r; b.backgroundColor = c;
            b.tintColor = [UIColor colorWithRed:0.08 green:0.08 blue:0.09 alpha:1];
        }
    }
    row.hidden = NO;
    gActiveRow = row;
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

+ (void)_snipTap:(UIButton *)b {
    NSString *num = [b.accessibilityIdentifier substringFromIndex:4];          // "" / "2" / "3" / "4"
    [MVSnipPopup showKey:[@"dockSnippets" stringByAppendingString:num]
                   title:[NSString stringWithFormat:@"Mẫu câu%@%@ · chân bàn phím", num.length ? @" " : @"", num] fromView:b];
}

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
    if ([a isEqualToString:@"merge"]) {   // gộp tin chữ mới nhất + ảnh mới nhất, rồi lưu luôn vào thư mục
        MVItem *t = MVDockNewest(^BOOL(MVItem *x) { return x.type != MVItemTypeImage && !x.isBundle && x.text.length; });
        MVItem *im = MVDockNewest(^BOOL(MVItem *x) { return x.type == MVItemTypeImage; });
        if (!t || !im) return @[MVDockInfo(!t ? @"Chưa có tin chữ để gộp" : @"Chưa có tin ảnh để gộp")];
        void (^done)(MVFolder *) = ^(MVFolder *f) {
            MVDockMerge(st, im, t);
            if (f) [MVAutoSort moveItem:t toFolder:f];
            [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
        };
        NSMutableArray *top = [NSMutableArray array];
        for (NSDictionary *g in [MVAutoSort suggestionsFor:t limit:3]) {
            MVFolder *f = g[@"folder"];
            if (![f isKindOfClass:MVFolder.class]) continue;
            [top addObject:[UIAction actionWithTitle:[NSString stringWithFormat:@"✨ %@  ·  %@%%", f.name, g[@"score"]] image:nil identifier:nil handler:^(__kindof UIAction *x) { done(f); }]];
        }
        if (!top.count) {
            MVFolder *sug = [st suggestedFolderForItem:t];
            if (sug) [top addObject:[UIAction actionWithTitle:[@"✨ Gợi ý: " stringByAppendingString:sug.name] image:nil identifier:nil handler:^(__kindof UIAction *x) { done(sug); }]];
        }
        NSString *title = [NSString stringWithFormat:@"Gộp %@ + ảnh → lưu vào…", MVDockHead(t)];
        return @[[UIMenu menuWithTitle:title image:nil identifier:nil options:UIMenuOptionsDisplayInline children:top],
                 [UIMenu menuWithTitle:@"Thư mục khác" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:MVDockFolderTree(st, done)]];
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

+ (void)_tap:(UIButton *)b {
    NSString *a = b.accessibilityIdentifier;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    UIApplication *app = UIApplication.sharedApplication;
    if ([@[@"undo", @"all", @"hide", @"kho", @"ls", @"yt", @"clear", @"zshare", @"send", @"fcc", @"fnc", @"khach"] containsObject:a]) { [MVKeyBar performAction:a]; return; }
    if ([MVAppHost isShowing] && [@[@"panel", @"search", @"ls", @"yt", @"kho"] containsObject:a]) {
        // bảng đang mở (bàn phím của ô tìm trong bảng): không mở bảng chồng lên nữa
        if ([a isEqualToString:@"search"]) [[NSNotificationCenter defaultCenter] postNotificationName:@"MVPanelStartSearch" object:nil];
        else if (![a isEqualToString:@"panel"]) {
            [MVPanelController requestOpenTab:[a isEqualToString:@"kho"] ? 2 : [a isEqualToString:@"yt"] ? 1 : 0 folderName:nil];
            [[NSNotificationCenter defaultCenter] postNotificationName:@"MVOpenTabNow" object:nil];
        }
        return;
    }
    if ([a isEqualToString:@"panel"]) { if (gOpenPanel) gOpenPanel(); else [MVKeyBar performAction:@"ls"]; return; }
    if ([a isEqualToString:@"emoji"]) { MVDockEmoji(); return; }
    if ([a isEqualToString:@"again"]) { (void)app; if (![MVSnipPopup editorAction:@"paste"]) MVSmartPaste(nil); return; }
    if ([a isEqualToString:@"myphone"]) { [MVKeyBar insertText:MVDockMyPhone()]; return; }
    if ([a isEqualToString:@"call"]) {      // gọi SĐT trong tin chữ mới nhất ở Lịch sử
        if (!MVDockStore()) { [MVKeyBar performAction:@"ls"]; return; }
        MVItem *t = MVDockNewest(^BOOL(MVItem *x) { return x.type != MVItemTypeImage && x.text.length; });
        NSArray *ph = t ? [MVStore phoneNumbersInText:t.text] : nil;
        if (!ph.count) { [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeWarning]; [MVToast showMessage:@"Tin mới nhất không có SĐT"]; return; }
        UIView *host = b.window ?: b.superview;
        if (!host) { [MVPhonePicker dial:ph.firstObject]; return; }
        NSString *head = [NSString stringWithFormat:@"Tin mới nhất: “%@”", MVDockHead(t)];
        [MVPhonePicker showPhones:ph header:head inView:host anchor:[b convertRect:b.bounds toView:host] preferAbove:YES];
        return;
    }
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
        if ([a isEqualToString:@"copyall"]) { MVOwnSetString(t); return; }
        NSMutableArray *keep = [NSMutableArray array];   // bỏ dòng trống
        for (NSString *l in [t componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet])
            if ([l stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].length) [keep addObject:l];
        NSString *clean = [keep componentsJoinedByString:@"\n"];
        if (![clean isEqualToString:t]) [ti replaceRange:all withText:clean];
        return;
    }
    if ([a isEqualToString:@"merge"] || [a isEqualToString:@"mergeall"]) {   // gộp tin chữ mới nhất + ảnh (mới nhất / tất cả ảnh chép sau nó)
        if (!MVDockStore()) { [MVKeyBar performAction:@"ls"]; return; }
        MVItem *t = MVDockNewest(^BOOL(MVItem *x) { return x.type != MVItemTypeImage && !x.isBundle && x.text.length; });
        NSMutableArray<MVItem *> *ims = [NSMutableArray array];
        if ([a isEqualToString:@"mergeall"]) {
            for (MVItem *x in MVDockStore().items)
                if (t && x.type == MVItemTypeImage && !x.folderID.length && [x.date compare:t.date] == NSOrderedDescending) [ims addObject:x];
            [ims sortUsingComparator:^NSComparisonResult(MVItem *p, MVItem *q) { return [p.date compare:q.date]; }];   // đúng thứ tự đã chép
        } else {
            MVItem *im = MVDockNewest(^BOOL(MVItem *x) { return x.type == MVItemTypeImage; });
            if (im) [ims addObject:im];
        }
        if (!t || !ims.count) {
            [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeWarning];
            [MVToast showMessage:!t ? @"Chưa có tin chữ để gộp" : @"Không có tin ảnh nào chép sau tin chữ mới nhất"];
            return;
        }
        MVStore *st = [MVStore shared];
        NSUInteger nImg = 0;
        for (MVItem *x in ims) nImg += MAX((NSUInteger)1, x.imageCount);
        void (^mergeAll)(void) = ^{ for (MVItem *x in ims) MVDockMerge(st, x, t); };
        // gộp xong đưa luôn vào thư mục (tin gộp không nằm lại ở Lịch sử): thư mục gợi ý tốt nhất, không có thì hỏi
        MVFolder *best = nil;
        for (NSDictionary *g in [MVAutoSort suggestionsFor:t limit:1]) if ([g[@"folder"] isKindOfClass:MVFolder.class]) { best = g[@"folder"]; break; }
        if (!best) best = [st suggestedFolderForItem:t];
        if (best) {
            mergeAll();
            [MVAutoSort moveItem:t toFolder:best];
            [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
            [MVToast showMessage:[NSString stringWithFormat:@"🔗 Đã gộp chữ + %lu ảnh → 📁 %@", (unsigned long)nImg, best.name]];
            return;
        }
        UIWindow *kw = nil;
        for (UIScene *sc in UIApplication.sharedApplication.connectedScenes)
            if ([sc isKindOfClass:UIWindowScene.class]) for (UIWindow *w in ((UIWindowScene *)sc).windows) if (w.isKeyWindow) kw = w;
        UIViewController *top = kw.rootViewController;
        while (top.presentedViewController) top = top.presentedViewController;
        UIAlertController *a2 = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Gộp %@ + %lu ảnh", MVDockHead(t), (unsigned long)nImg]
                                                                     message:@"Lưu tin gộp vào thư mục nào?" preferredStyle:UIAlertControllerStyleActionSheet];
        void (^add)(MVFolder *, NSString *) = ^(MVFolder *f, NSString *name) {
            [a2 addAction:[UIAlertAction actionWithTitle:name style:UIAlertActionStyleDefault handler:^(id _) {
                mergeAll();
                [MVAutoSort moveItem:t toFolder:f];
                [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
            }]];
        };
        for (MVFolder *g in [st childrenOfFolder:nil]) {
            NSArray *kids = [st childrenOfFolder:g];
            if (!kids.count) { add(g, [@"📁 " stringByAppendingString:g.name]); continue; }
            for (MVFolder *c in kids) add(c, [NSString stringWithFormat:@"📁 %@ › %@", g.name, c.name]);
        }
        [a2 addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        if (!top || a2.actions.count < 2) { [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeWarning]; return; }
        a2.popoverPresentationController.sourceView = top.view;
        a2.popoverPresentationController.sourceRect = CGRectMake(top.view.bounds.size.width / 2, top.view.bounds.size.height / 2, 1, 1);
        [top presentViewController:a2 animated:YES completion:nil];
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
