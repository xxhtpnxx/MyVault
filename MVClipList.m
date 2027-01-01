#import "MVClipList.h"
#import <objc/runtime.h>
#import "MVStore.h"
#import "MVDockBar.h"
#import "MVKeyBar.h"
#import "MVEditorController.h"
#import "MVExtras.h"
#import "MVPriceChange.h"
#import "MVTextViewer.h"
#import "MVToast.h"
#import "MVAutoSort.h"
#import "MVShared.h"
#import "MVFilterSheet.h"
#import "MVListingUI.h"
#import "MVScriptRunner.h"

// màu kiểu Ⓐ (dễ đọc): nền khung gần đen, thẻ xám vừa, chữ trắng tinh hơi đậm
#define kCLCardBG  0x101012
#define kCLRowBG   0x2e2e35
#define kCLRowDown 0x3a3a43
#define kCLRowLine 0x4b4b55

static UIView *gCLOverlay;
static __weak UIView *gCLAnchor;
// "thời gian  📣 N": số lần đăng FB (cam khi ≥ 10)
static NSAttributedString *CLPostBadge(NSString *t, NSUInteger n) {
    UIColor *bc = n >= 10 ? [UIColor colorWithRed:1 green:0.62 blue:0.26 alpha:1] : [UIColor colorWithRed:0.29 green:0.64 blue:1 alpha:1];
    NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:t ?: @""
        attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:11.5], NSForegroundColorAttributeName: [UIColor colorWithWhite:0.72 alpha:1] }];
    [a appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"  📣 %lu ", (unsigned long)n]
        attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:11.5 weight:UIFontWeightBold], NSForegroundColorAttributeName: bc,
                      NSBackgroundColorAttributeName: [bc colorWithAlphaComponent:0.18] }]];
    return a;
}
static BOOL gCLBrowse;
static MVFilterState *gCLFilt;              // 🎨 Lọc trong khung T.mục NC / CC (nil = không lọc)
static NSString *gCLQ;                      // chữ đang tìm
static BOOL gCLShareKeep;                   // chia sẻ từ khung: giữ khung
static MVFilterSheet *gCLSheet;             // bảng lọc đang mở trong khung
static __weak UIResponder *gCLFR;           // ô chat đang gõ (trả lại sau khi đóng bảng lọc)
static MVFolder *gCLCurF, *gCLCurG;         // thư mục / nhóm đang xem
static NSMutableSet<NSString *> *gCLOpen;   // tin đang xổ dàn ảnh (🖼 N)
static BOOL gCLQuiet;                       // vẽ lại tại chỗ (đổi kiểu / xổ ảnh): không rung, không hiệu ứng
static CGFloat gCLKeepY = -1;               // giữ vị trí cuộn khi vẽ lại
@interface UIResponder (MVCLFR)
- (void)mvcl_fr:(id)s;
@end
@implementation UIResponder (MVCLFR)
- (void)mvcl_fr:(id)s { gCLFR = self; }
@end
static BOOL gCLChipsAll;   // ô thư mục con: đã bấm +N ▾ (hiện hết)   // bảng chọn thư mục: YES = chọn để xem (▾ ở tên thư mục), NO = gán cho nút 📁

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


// ---- Màn nổi NGAY TRONG cửa sổ bàn phím (cùng cửa sổ với khung T.mục) → luôn nằm trên khung, không mất bàn phím ----
@interface MVCLFloatVC : UIViewController
@property (nonatomic, copy) void (^run)(UIViewController *host);
@property (nonatomic, strong) UIViewController *embed;      // màn gõ chữ (Sửa): tự thu lên trên bàn phím
@property (nonatomic, copy) void (^onClose)(void);
@property (nonatomic, weak) UIResponder *prevFR;
@property (nonatomic, strong) NSTimer *poll;
@property (nonatomic) BOOL started, closing, hidOverlay;
@property (nonatomic) CGRect kb;
@end
@implementation MVCLFloatVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = self.embed ? [UIColor colorWithWhite:0 alpha:0.45] : UIColor.clearColor;
    if (self.embed) {
        [self addChildViewController:self.embed];
        self.embed.view.layer.cornerRadius = 14; self.embed.view.clipsToBounds = YES;
        [self.view addSubview:self.embed.view];
        [self.embed didMoveToParentViewController:self];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_kb:) name:UIKeyboardWillChangeFrameNotification object:nil];
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_kbHide:) name:UIKeyboardWillHideNotification object:nil];
    }
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; [_poll invalidate]; }
- (BOOL)_typingHere {
    UIResponder *fr = MVCurrentFirstResponder();
    return [fr isKindOfClass:UIView.class] && [(UIView *)fr isDescendantOfView:self.view];
}
- (void)_kb:(NSNotification *)n { self.kb = [n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue]; [self _relayout:YES]; }
- (void)_kbHide:(NSNotification *)n { self.kb = CGRectZero; [self _relayout:YES]; }
- (void)viewDidLayoutSubviews { [super viewDidLayoutSubviews]; [self _relayout:NO]; }
- (void)_relayout:(BOOL)anim {
    if (!self.embed) return;
    CGRect b = self.view.bounds;
    CGFloat top = MAX(self.view.safeAreaInsets.top, 20) + 4, bottom = b.size.height - 6;
    BOOL typing = self.kb.size.height > 40 && [self _typingHere];
    if (typing) bottom = MIN(bottom, [self.view convertRect:self.kb fromView:nil].origin.y - 4);
    gCLOverlay.hidden = typing;   // đang gõ: khung T.mục (đè bàn phím) tạm lùi để thấy bàn phím
    CGRect fr = CGRectMake(6, top, b.size.width - 12, MAX(180, bottom - top));
    if (CGRectEqualToRect(fr, self.embed.view.frame)) return;
    if (anim) [UIView animateWithDuration:0.25 animations:^{ self.embed.view.frame = fr; [self.embed.view layoutIfNeeded]; }];
    else self.embed.view.frame = fr;
}
// Đưa các lớp màn (lớp nổi + màn con) lên TRÊN khung T.mục. Nếu màn nằm ở cửa sổ khác (không kéo lên được) → tạm ẩn khung.
- (void)_raise {
    UIView *ov = gCLOverlay; UIWindow *w = ov.window;
    if (!ov || !w || self.closing) return;
    BOOL other = NO;
    for (UIViewController *vc = self; vc; vc = vc.presentedViewController) {
        if (!vc.isViewLoaded) continue;
        UIView *v = vc.view;
        while (v.superview && v.superview != v.window) v = v.superview;
        if (!v.window) continue;
        if (v.window == w) { if (w.subviews.lastObject != v) [w bringSubviewToFront:v]; }
        else other = YES;
    }
    if (other && !ov.hidden) { ov.hidden = YES; self.hidOverlay = YES; }
}
- (void)viewDidAppear:(BOOL)a {
    [super viewDidAppear:a];
    [self _raise];
    if (self.started) return;
    self.started = YES;
    __weak typeof(self) ws = self;
    if (self.run) self.run(self);
    static const double ds[4] = { 0.02, 0.1, 0.3, 0.6 };
    for (int k = 0; k < 4; k++)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(ds[k] * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [ws _raise]; });
    self.poll = [NSTimer scheduledTimerWithTimeInterval:0.15 repeats:YES block:^(NSTimer *t) {
        MVCLFloatVC *me = ws; if (!me) { [t invalidate]; return; }
        [me _raise];   // màn con mở thêm (ảnh, cảnh báo, chia sẻ…) cũng kéo lên trên
        if (me.run && !me.presentedViewController && me.started) { [t invalidate]; [me close]; }   // màn con đã đóng → bỏ lớp nổi
    }];
}
- (void)close {
    if (self.closing) return;
    self.closing = YES;
    [self.poll invalidate];
    gCLOverlay.hidden = NO;
    UIResponder *prev = self.prevFR;
    void (^cb)(void) = self.onClose;
    void (^done)(void) = ^{
        gCLOverlay.hidden = NO;
        if (prev && !prev.isFirstResponder) [prev becomeFirstResponder];   // trả bàn phím về ô gõ của app: khung vẫn mở
        if (cb) cb();
    };
    UIViewController *pv = self.presentingViewController;
    if (pv && !self.isBeingDismissed) [pv dismissViewControllerAnimated:NO completion:done];
    else dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), done);   // màn sửa đã tự đóng cả lớp nổi
}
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

+ (NSArray<MVItem *> *)_itemsInFolder:(MVFolder *)f {
    NSMutableSet *ids = [NSMutableSet setWithObject:f.uid];
    for (MVFolder *c in [self _store].folders) if ([c.parentID isEqualToString:f.uid]) [ids addObject:c.uid];   // gồm cả thư mục con
    NSMutableArray *a = [NSMutableArray array];
    for (MVItem *it in [self _store].items) if (it.folderID && [ids containsObject:it.folderID]) [a addObject:it];
    [a sortUsingComparator:^NSComparisonResult(MVItem *x, MVItem *y) { return [(y.favoritedAt ?: y.date) compare:(x.favoritedAt ?: x.date)]; }];
    return a;
}

+ (void)showFolder:(NSString *)fid from:(UIView *)anchor {
    if (!fid) fid = [self _folderID];
    MVFolder *f = [self _folder:fid];
    if (!f) { gCLBrowse = NO; [self showFolderPicker:anchor]; return; }   // chưa chọn: mở luôn bảng chọn thư mục
    [self _listFolder:f from:anchor picking:NO];
}

// tin trong 1 thư mục, kiểu FBMagic: ảnh đầu bên trái (số thứ tự + số ảnh), chữ bên phải, Dán + ⋯
+ (void)_listFolder:(MVFolder *)f from:(UIView *)anchor picking:(BOOL)picking { [self _listFolder:f from:anchor picking:picking group:nil]; }

static void (^gCLOpenFull)(void);
static NSString *CLNorm(NSString *s) {
    s = [[s ?: @"" stringByReplacingOccurrencesOfString:@"đ" withString:@"d"] stringByReplacingOccurrencesOfString:@"Đ" withString:@"d"];
    return [[s stringByApplyingTransform:NSStringTransformStripCombiningMarks reverse:NO] lowercaseString];
}

// nút T.mục CC / T.mục NC: mở nhanh thư mục con xem lần trước trong nhóm CHUNG CƯ / NGUYÊN CĂN
+ (BOOL)showGroup:(BOOL)cc from:(UIView *)anchor openFull:(void (^)(void))openFull {
    gCLOpenFull = [openFull copy];
    NSString *want = cc ? @"chung cu" : @"nguyen can";
    MVFolder *group = nil;
    for (MVFolder *f in [self _store].folders) if (!f.parentID && [CLNorm(f.name) containsString:want]) { group = f; break; }
    if (!group) for (MVFolder *f in [self _store].folders) if ([CLNorm(f.name) containsString:want]) { group = f; break; }
    if (!group) return NO;                                   // không thấy nhóm: để nút mở bảng như cũ
    NSMutableArray<MVFolder *> *kids = [NSMutableArray array];
    for (MVFolder *c in [self _store].folders) if ([c.parentID isEqualToString:group.uid]) [kids addObject:c];
    MVFolder *pick = [self _folder:[MVKeyBar prefString:cc ? @"kbLastCC" : @"kbLastNC"]];
    if (pick && ![pick.parentID isEqualToString:group.uid] && pick != group) pick = nil;
    if (!pick) {   // chưa mở lần nào: thư mục con có tin mới nhất
        NSDate *best = nil;
        for (MVFolder *c in kids) { MVItem *n = [self _itemsInFolder:c].firstObject; NSDate *d = n.favoritedAt ?: n.date; if (d && (!best || [d compare:best] == NSOrderedDescending)) { best = d; pick = c; } }
    }
    [self _listFolder:pick ?: group from:anchor picking:NO group:group];
    return YES;
}

+ (void)_groupChip:(UIButton *)b {
    MVFolder *f = [self _folder:b.accessibilityIdentifier];
    MVFolder *g = [self _folder:f.parentID];
    if (!f || !g) return;
    BOOL cc = [CLNorm(g.name) containsString:@"chung cu"];
    NSString *k = cc ? @"kbLastCC" : @"kbLastNC";
    [[MVStore shared] setSharedPref:k value:f.uid];
    [MVKeyBar rememberPref:k value:f.uid];
    [[UISelectionFeedbackGenerator new] selectionChanged];
    gCLFilt = nil; gCLQ = nil;                               // chọn thư mục: bỏ lọc
    [self _listFolder:f from:gCLAnchor ?: [MVKeyBar barView] picking:NO group:g];
}

+ (void)_chipsAll:(UIButton *)b {
    gCLChipsAll = YES;
    MVFolder *f = [self _folder:b.accessibilityIdentifier];
    MVFolder *g = [self _folder:f.parentID];
    if (f && g) [self _listFolder:f from:gCLAnchor ?: [MVKeyBar barView] picking:NO group:g];
}

+ (void)_loadThumb:(UIImageView *)iv item:(MVItem *)it tries:(NSUInteger)tries {
    UIImage *now = MVListingThumbCached(it);          // đã từng hiện: lấy ngay từ bộ nhớ / đĩa, không chờ
    if (now) { iv.image = now; return; }
    __weak UIImageView *wiv = iv;
    MVListingThumbLoad(it, ^(UIImage *img) { UIImageView *v = wiv; if (v) v.image = img; });
}

+ (void)_redrawKeepingScroll:(UIView *)from {
    UIView *v = from;
    while (v && ![v isKindOfClass:UIScrollView.class]) v = v.superview;
    while (v && [v isKindOfClass:MVListingStrip.class]) { v = v.superview; while (v && ![v isKindOfClass:UIScrollView.class]) v = v.superview; }
    gCLKeepY = [v isKindOfClass:UIScrollView.class] ? ((UIScrollView *)v).contentOffset.y : -1;
    gCLQuiet = YES;
    if (gCLCurF) [self _listFolder:gCLCurF from:gCLAnchor ?: [MVKeyBar barView] picking:NO group:gCLCurG];
    gCLQuiet = NO;
}

+ (void)_modeSeg:(UISegmentedControl *)seg {
    MVListingSetStripMode(@"cl", seg.selectedSegmentIndex == 1);
    [gCLOpen removeAllObjects];
    [[UISelectionFeedbackGenerator new] selectionChanged];
    gCLKeepY = 0; gCLQuiet = YES;
    if (gCLCurF) [self _listFolder:gCLCurF from:gCLAnchor ?: [MVKeyBar barView] picking:NO group:gCLCurG];
    gCLQuiet = NO;
}

+ (void)_actAll:(UIButton *)b {      // 🖼 N: xổ / thu dàn ảnh của tin
    MVItem *it = ((MVCLRow *)objc_getAssociatedObject(b, "row")).item;
    if (!it.uid) return;
    if (!gCLOpen) gCLOpen = [NSMutableSet set];
    if ([gCLOpen containsObject:it.uid]) [gCLOpen removeObject:it.uid]; else [gCLOpen addObject:it.uid];
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [self _redrawKeepingScroll:b];
}

+ (void)_openPhotos:(MVItem *)it index:(NSUInteger)k {
    if (!it.imageCount) return;
    [self dismiss];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MVRunInOwnWindow(^(UIViewController *host) { [MVImageViewer presentForItem:it from:host index:k]; });
    });
}

// "Dán chữ": chỉ dán chữ của tin (chạy script thư mục / nút NC·CC), không dán ảnh
+ (void)_pasteTextBtn:(UIButton *)b {
    MVCLRow *r = objc_getAssociatedObject(b, "row");
    MVItem *it = r.item;
    if (!it.text.length || it.type == MVItemTypeImage) { if (r) [self _rowTap:r]; return; }
    [[UIImpactFeedbackGenerator new] impactOccurred];
    MVStore *st = [self _store] ?: [MVStore shared];
    NSString *name = [MVScriptRunner scriptForItem:it];
    if (!name) {
        BOOL cc = [MVKeyBar textLooksCC:it.text folder:[st folderWithID:it.folderID]];
        NSString *bs = [MVScriptRunner buttonScript:cc];
        if (bs.length && [[NSFileManager defaultManager] fileExistsAtPath:[[MVScriptRunner scriptsDirectory] stringByAppendingPathComponent:bs]]) name = bs;
    }
    NSString *err = nil, *out = name ? [MVScriptRunner freshOutput:name forItem:it error:&err] : nil;
    if (out.length) [MVScriptRunner recordOutput:out forItemUID:it.uid];
    [st pasteLocally:it text:out.length ? out : it.text];   // chỉ chữ (app tự dán)
    [MVToast showMessage:out.length ? [@"✨ Dán chữ qua script " stringByAppendingString:name.stringByDeletingPathExtension] : @"Đã dán chữ"];
}

+ (void)_commentBtn:(UIButton *)b {
    MVCLRow *r = objc_getAssociatedObject(b, "row");
    MVItem *it = r.item;
    if (!it.imageCount) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    NSString *text = nil;
    if (it.type != MVItemTypeImage && it.text.length) {
        if (MVCommentShort()) text = MVCommentShortText(it);
        else {
            NSString *err = nil;
            text = [MVScriptRunner scriptForItem:it] ? [MVScriptRunner freshOutputForItem:it error:&err] : nil;
            if (text.length) [MVScriptRunner recordOutput:text forItemUID:it.uid];
            if (!text.length) text = it.text;
        }
    }
    MVStore *st = [self _store] ?: [MVStore shared];
    [self dismiss];   // bình luận: đóng bảng để dán vào ô bình luận
    // cho phép app này nhận 2 lần dán liền nhau (chữ rồi ảnh ghép) trong 20 giây
    [[NSNotificationCenter defaultCenter] postNotificationName:@"MVArmPasteMulti" object:nil];
    if (text.length) [st pasteLocally:it text:text];          // chữ: app tự dán ngay
    MVItem *ii = it;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:@"MVArmPasteMulti" object:nil];
        [st pasteComment:nil item:ii caption:ii];              // ảnh ghép: SpringBoard dựng xong rồi báo app dán
    });
}

+ (void)_relist {
    [[UISelectionFeedbackGenerator new] selectionChanged];
    gCLKeepY = 0; gCLQuiet = YES;
    if (gCLCurF) [self _listFolder:gCLCurF from:gCLAnchor ?: [MVKeyBar barView] picking:NO group:gCLCurG];
    gCLQuiet = NO;
}

// Kiểu mới (1 = Ảnh to: ảnh 92 + nhãn thông số, thanh nút dưới cùng · 2 = Thanh nút: ảnh 72, thanh nút cạnh chữ)
// Không khung, đường kẻ mảnh; nút đơn sắc, chỉ Dán có màu. Trả về chiều cao hàng.
+ (CGFloat)_lookRow:(MVItem *)it no:(NSUInteger)no_ look:(NSInteger)look width:(CGFloat)cw y:(CGFloat)y in:(UIScrollView *)sc {
    MVCLRow *row = [MVCLRow buttonWithType:UIButtonTypeCustom];
    row.item = it;
    row.backgroundColor = UIColor.clearColor;
    NSUInteger n = it.imageCount;
    BOOL opened = n && [gCLOpen containsObject:it.uid];
    CGFloat th = look == 1 ? 92 : 72, x0 = 6;
    if (n) {
        UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(6, 10, th, th)];
        iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; iv.layer.cornerRadius = 10;
        iv.backgroundColor = CLHex(0x3a3f4a, 1); iv.userInteractionEnabled = NO;
        [row addSubview:iv];
        [self _loadThumb:iv item:it tries:0];
        UIButton *tt = [UIButton buttonWithType:UIButtonTypeCustom];
        tt.frame = iv.frame;
        objc_setAssociatedObject(tt, "row", row, OBJC_ASSOCIATION_ASSIGN);
        [tt addTarget:self action:@selector(_thumbTap:) forControlEvents:UIControlEventTouchUpInside];
        [row addSubview:tt];
        UILabel *nb = [self _badge:[NSString stringWithFormat:@"%lu", (unsigned long)no_]];
        nb.frame = CGRectMake(10, 14, MAX(20, nb.bounds.size.width), 17);
        [row addSubview:nb];
        UILabel *cn = [self _badge:[NSString stringWithFormat:@"%lu ảnh", (unsigned long)n]];
        cn.frame = CGRectMake(6 + th - cn.bounds.size.width - 4, 10 + th - 21, cn.bounds.size.width, 17);
        [row addSubview:cn];
        x0 = 6 + th + 10;
    }
    CGFloat tw = cw - x0 - 6, ry = 10;
    NSString *t = [it.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (t.length) {
        NSString *first = [t componentsSeparatedByString:@"\n"].firstObject;
        UILabel *l = [UILabel new];
        l.numberOfLines = 2; l.lineBreakMode = NSLineBreakByTruncatingTail;
        l.text = n ? MVListingCleanTitle(first) : [NSString stringWithFormat:@"#%lu · %@", (unsigned long)no_, MVListingCleanTitle(first)];
        l.font = [UIFont systemFontOfSize:14]; l.textColor = CLHex(0xf2f2f4, 1);
        CGFloat lh = ceil([l sizeThatFits:CGSizeMake(tw, CGFLOAT_MAX)].height);
        l.frame = CGRectMake(x0, ry, tw, lh); l.userInteractionEnabled = NO;
        [row addSubview:l];
        ry += lh + 5;
    }
    NSString *ago = CLAgo(it.date);
    NSString *st = it.postLog.count ? [NSString stringWithFormat:@"%@ · đăng %lu lần", ago, (unsigned long)it.postLog.count] : [ago stringByAppendingString:@" · chưa đăng"];
    if (look == 1) {
        MVListingChips *ch = [[MVListingChips alloc] initWithFrame:CGRectMake(x0, ry, tw, 20)];
        [ch showItem:it];
        ch.userInteractionEnabled = NO;
        if ([ch sizeThatFits:CGSizeMake(tw, 20)].height > 0) { [row addSubview:ch]; ry += 26; }
        UILabel *sl = [[UILabel alloc] initWithFrame:CGRectMake(x0, ry, tw, 16)];
        sl.attributedText = MVListingStatus(nil, it.postLog.count, st);
        sl.userInteractionEnabled = NO;
        [row addSubview:sl];
        ry += 18;
    } else {
        NSMutableAttributedString *as = [MVListingStatus(nil, it.postLog.count, ago) mutableCopy];
        NSAttributedString *sp = MVListingSpecsMuted(it, [UIFont systemFontOfSize:11.5]);
        if (sp.length) {
            [as appendAttributedString:[[NSAttributedString alloc] initWithString:@" · " attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:11.5], NSForegroundColorAttributeName: CLHex(0x6a6a70, 1) }]];
            [as appendAttributedString:sp];
        }
        UILabel *sl = [[UILabel alloc] initWithFrame:CGRectMake(x0, ry, tw, 16)];
        sl.attributedText = as; sl.lineBreakMode = NSLineBreakByTruncatingTail;
        sl.userInteractionEnabled = NO;
        [row addSubview:sl];
        ry += 20;
    }
    // thanh nút: 🖼 N · Giá · Xem · Sửa · Lưu · Xoá · chia sẻ · ⋯ · Dán
    MVListingBar *bar = [MVListingBar new];
    bar.showText = MVListingBarText();
    BOOL isText = it.type != MVItemTypeImage && it.text.length;
    NSArray *defs = @[ @[ @"photo", [NSString stringWithFormat:opened ? @"%lu ▴" : @"%lu", (unsigned long)n], @66, @"_actAll:", @(n > 0) ],
                       @[ @"dollarsign.circle", @"Giá", @64, @"_actPrice:", @(isText && [MVPriceChange mainPriceOfText:it.text] > 0) ],
                       @[ @"eye", @"Xem", @65, @"_actView:", @(isText) ],
                       @[ @"pencil", @"Sửa", @61, @"_actEdit:", @(it.type != MVItemTypeImage) ],
                       @[ @"arrow.down.to.line", @"Lưu", @62, @"_actSave:", @(n > 0) ],
                       @[ @"trash", @"Xoá", @63, @"_actDel:", @YES ],
                       @[ @"square.and.arrow.up", @"", @67, @"_shareTap:", @YES ] ];
    for (NSArray *d in defs) {
        if (![d[4] boolValue]) continue;
        UIButton *b = [bar addSym:d[0] title:d[1] tag:[d[2] integerValue] danger:[d[2] integerValue] == 63];
        objc_setAssociatedObject(b, "row", row, OBJC_ASSOCIATION_ASSIGN);
        [b addTarget:self action:NSSelectorFromString(d[3]) forControlEvents:UIControlEventTouchUpInside];
    }
    UIButton *dots = [bar addSym:@"ellipsis" title:@"" tag:68 danger:NO];   // ⋯ = menu đầy đủ như nhấn giữ
    objc_setAssociatedObject(dots, "row", row, OBJC_ASSOCIATION_ASSIGN);
    [dots addTarget:self action:@selector(_dotsTap:) forControlEvents:UIControlEventTouchUpInside];
    if (n) {   // 💬 Bình luận: dán chữ + 1 ảnh ghép tất cả ảnh
        UIButton *cm = [bar addSym:@"bubble.left" title:@"Bình luận" tag:69 danger:NO];
        objc_setAssociatedObject(cm, "row", row, OBJC_ASSOCIATION_ASSIGN);
        [cm addTarget:self action:@selector(_commentBtn:) forControlEvents:UIControlEventTouchUpInside];
    }
    UIButton *paste = [bar addPaste];
    objc_setAssociatedObject(paste, "row", row, OBJC_ASSOCIATION_ASSIGN);
    [paste addTarget:self action:@selector(_pasteTextBtn:) forControlEvents:UIControlEventTouchUpInside];
    if (look == 1) {
        CGFloat by = MAX(ry, n ? 10 + th : ry) + 8;
        bar.frame = CGRectMake(6, by, cw - 12, kMVBarH);
        ry = by + kMVBarH;
    } else {
        CGFloat by = MAX(ry, n ? 10 + th - kMVBarH : ry);
        bar.frame = CGRectMake(x0, by, tw, kMVBarH);
        ry = by + kMVBarH;
    }
    [row addSubview:bar];
    if (opened) {
        MVListingStrip *strip = [[MVListingStrip alloc] initWithFrame:CGRectMake(6, ry + 8, cw - 12, 80)];
        MVItem *ii = it;
        strip.onTap = ^(NSUInteger k) { [MVClipList _openPhotos:ii index:k]; };
        [strip showItem:it];
        [row addSubview:strip];
        ry += 8 + 80;
    }
    CGFloat rh = ry + 10;
    UIView *ln = [[UIView alloc] initWithFrame:CGRectMake(6, rh - 0.5, cw - 12, 0.5)];
    ln.backgroundColor = CLHex(0x2e2e33, 1); ln.userInteractionEnabled = NO;
    [row addSubview:ln];
    row.frame = CGRectMake(8, y, cw, rh);
    [row addTarget:self action:@selector(_rowTap:) forControlEvents:UIControlEventTouchUpInside];
    [row addTarget:self action:@selector(_rowDown:) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [row addTarget:self action:@selector(_rowUp:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
    [row addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_rowLong:)]];
    [sc addSubview:row];
    return rh;
}

// hàng nút 1 dòng, không nền, vạch ngăn: 🖼 N · 💰 Giá · 📄 Xem · ✏️ Sửa · ⬇ Lưu · 🗑 Xoá
+ (CGFloat)_addActions2:(MVCLRow *)row item:(MVItem *)it x:(CGFloat)x y:(CGFloat)y width:(CGFloat)w all:(BOOL)all opened:(BOOL)opened {
    NSMutableArray *defs = [NSMutableArray array];
    if (all) [defs addObject:@[ [NSString stringWithFormat:opened ? @"🖼 %lu ▴" : @"🖼 %lu", (unsigned long)it.imageCount], @0x85B7EB, @"_actAll:" ]];
    if (it.type != MVItemTypeImage && it.text.length && [MVPriceChange mainPriceOfText:it.text]) [defs addObject:@[ @"💰 Giá", @0xffd166, @"_actPrice:" ]];
    if (it.type != MVItemTypeImage && it.text.length) [defs addObject:@[ @"📄 Xem", @0xffffff, @"_actView:" ]];
    if (it.type != MVItemTypeImage) [defs addObject:@[ @"✏️ Sửa", @0x9cc8ff, @"_actEdit:" ]];
    if (it.imageCount) [defs addObject:@[ @"⬇ Lưu", @0x7CF2B0, @"_actSave:" ]];
    [defs addObject:@[ @"🗑 Xoá", @0xff6b6b, @"_actDel:" ]];
    CGFloat h = 24;
    NSUInteger cnt = defs.count;
    CGFloat bw = floor(w / MAX(cnt, 1));
    CGFloat bx = x;
    BOOL first = YES;
    for (NSArray *d in defs) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        [b setTitle:d[0] forState:UIControlStateNormal];
        MVListingStyleButton(b, CLHex((uint32_t)[d[1] unsignedIntValue], 1), !first);
        first = NO;
        b.frame = CGRectMake(bx, y, bw, h);
        objc_setAssociatedObject(b, "row", row, OBJC_ASSOCIATION_ASSIGN);
        [b addTarget:self action:NSSelectorFromString(d[2]) forControlEvents:UIControlEventTouchUpInside];
        [row addSubview:b];
        bx += bw;
    }
    return h;
}

+ (void)_openFilter {
    UIView *card = gCLOverlay.subviews.firstObject;
    MVFolder *g = gCLCurG;
    if (!card || !g) return;
    gCLFR = nil;
    [[UIApplication sharedApplication] sendAction:@selector(mvcl_fr:) to:nil from:nil forEvent:nil];   // nhớ ô chat đang gõ
    MVFilterSheet *vc = [MVFilterSheet new];
    vc.st = [MVFilterState fromDict:(gCLFilt ?: [MVFilterState new]).dict];
    vc.showSearch = YES;
    vc.query = gCLQ;
    vc.inApp = YES;
    NSMutableArray *rows = [NSMutableArray arrayWithObject:@[ g.uid, g.name ?: @"?", @0 ]];
    for (MVFolder *c in [self _store].folders) if ([c.parentID isEqualToString:g.uid]) [rows addObject:@[ c.uid, c.name ?: @"?", @1 ]];
    vc.folderRows = rows;
    __weak MVFilterSheet *wv = vc;
    vc.apply = ^NSUInteger(MVFilterState *x) {
        NSString *q = [[MVFold(wv.query ?: @"") lowercaseString] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        [x prepare];
        NSUInteger n = 0;
        for (MVItem *it in [MVClipList _itemsInFolder:g]) if (it.type != MVItemTypeImage && [x matches:it query:q]) n++;
        return n;
    };
    vc.onClose = ^{
        MVFilterSheet *v = wv;
        gCLFilt = v.st.isEmpty ? nil : v.st;
        NSString *q = [v.query stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        gCLQ = q.length ? q : nil;
        [v.view removeFromSuperview];
        gCLSheet = nil;
        UIResponder *fr = gCLFR;
        if ([fr isKindOfClass:UIView.class] && ((UIView *)fr).window) [fr becomeFirstResponder];   // trả bàn phím cho ô chat
        if (gCLCurF) [MVClipList _listFolder:gCLCurF from:gCLAnchor ?: [MVKeyBar barView] picking:NO group:gCLCurG];
    };
    // nằm ngay trong khung, phía trên thanh nút / bàn phím
    CGRect fr = card.bounds;
    UIView *bar = [MVKeyBar barView];
    if (bar.window == card.window && bar.window) {
        CGFloat by = [bar convertRect:bar.bounds toView:card].origin.y - 4;
        if (by > 260 && by < fr.size.height) fr.size.height = by;
    }
    vc.view.frame = fr;
    vc.view.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    vc.view.layer.cornerRadius = 16; vc.view.clipsToBounds = YES;
    gCLSheet = vc;
    [card addSubview:vc.view];
    vc.view.alpha = 0;
    [UIView animateWithDuration:0.18 animations:^{ vc.view.alpha = 1; }];
}

+ (void)_openFull {
    void (^b)(void) = gCLOpenFull;
    [self dismiss];
    if (b) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), b);
}

+ (void)_listFolder:(MVFolder *)f from:(UIView *)anchor picking:(BOOL)picking group:(MVFolder *)group {
    if (!f) return;
    gCLAnchor = anchor;
    gCLCurF = f; gCLCurG = group;
    NSArray<MVItem *> *items = [self _itemsInFolder:f];
    BOOL filt = group && (gCLFilt || gCLQ.length);
    if (filt) {                                             // 🎨 Lọc / 🔍 tìm: trong cả nhóm (CHUNG CƯ / NGUYÊN CĂN)
        NSString *q = [[MVFold(gCLQ ?: @"") lowercaseString] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        MVFilterState *st = gCLFilt ?: [MVFilterState new];
        [st prepare];
        NSMutableArray *a = [NSMutableArray array];
        for (MVItem *it in [self _itemsInFolder:group]) if ([st matches:it query:q]) [a addObject:it];
        items = a;
    }
    UIView *card = [self _cardWithTitle:filt ? [NSString stringWithFormat:@"🎨 Lọc · %lu căn", (unsigned long)items.count]
                                             : [NSString stringWithFormat:@"🏠 T.mục · %@ · %lu tin", f.name, (unsigned long)items.count] from:anchor];
    if (!card) return;
    CGFloat W = card.bounds.size.width, H = card.bounds.size.height;
    // nút trên đầu: ‹ Thư mục (đổi thư mục)
    CGFloat hy = 0;   // T.mục NC/CC: đầu bảng 2 hàng → mọi thứ bên dưới lùi xuống
    if (group) {
        // Kiểu A: hàng 1 = khung tên rộng hết cỡ [🏠 T.mục] tên thư mục ··· N tin ▾ · hàng 2 = 🎨 Lọc | ⤢ Mở bảng đầy đủ | ✕
        hy = 36;
        for (UIView *v in card.subviews) {
            if ([v isKindOfClass:UIButton.class] && [[(UIButton *)v titleForState:UIControlStateNormal] isEqualToString:@"✕"]) v.frame = CGRectMake(W - 48, 44, 38, 30);
            else if (v.frame.size.height < 1 && fabs(v.frame.origin.y - 44) < 1) v.frame = CGRectMake(0, 44 + hy, W, 0.5);
        }
        if ([card.subviews[0] isKindOfClass:UILabel.class]) card.subviews[0].hidden = YES;
        UIButton *box = [UIButton buttonWithType:UIButtonTypeCustom];
        box.frame = CGRectMake(10, 6, W - 20, 32);
        box.backgroundColor = CLHex(0x232327, 1); box.layer.cornerRadius = 9;
        [box addTarget:self action:@selector(_browse) forControlEvents:UIControlEventTouchUpInside];   // chạm: chọn thư mục khác
        UILabel *bd = [UILabel new];
        bd.text = filt ? @" 🎨 Lọc " : @" 🏠 T.mục ";
        bd.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightSemibold];
        bd.textColor = CLHex(0x7CF2B0, 1); bd.backgroundColor = [CLHex(0x7CF2B0, 1) colorWithAlphaComponent:0.14];
        bd.layer.cornerRadius = 4; bd.clipsToBounds = YES;
        [bd sizeToFit]; bd.frame = CGRectMake(8, 7, bd.bounds.size.width + 2, 18);
        UILabel *ct = [UILabel new];
        ct.text = [NSString stringWithFormat:filt ? @"%lu căn ▾" : @"%lu tin ▾", (unsigned long)items.count];
        ct.font = [UIFont systemFontOfSize:11.5]; ct.textColor = CLHex(0x8e8e93, 1);
        [ct sizeToFit]; ct.frame = CGRectMake(box.bounds.size.width - ct.bounds.size.width - 10, 0, ct.bounds.size.width, 32);
        UILabel *nm = [UILabel new];
        nm.text = filt ? (gCLQ.length ? [@"🔍 " stringByAppendingString:gCLQ] : @"Kết quả lọc") : f.name;
        nm.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightSemibold]; nm.textColor = UIColor.whiteColor;
        nm.adjustsFontSizeToFitWidth = YES; nm.minimumScaleFactor = 0.72; nm.lineBreakMode = NSLineBreakByTruncatingMiddle;
        CGFloat nx = CGRectGetMaxX(bd.frame) + 8;
        nm.frame = CGRectMake(nx, 0, CGRectGetMinX(ct.frame) - nx - 8, 32);
        for (UILabel *l in @[ bd, nm, ct ]) { l.userInteractionEnabled = NO; [box addSubview:l]; }
        [card addSubview:box];
        CGFloat bw = W - 20 - 38 - 12, lw = floor(bw / 3);
        UIButton *fb = [self _pill:filt ? @"🎨 ✓ Lọc" : @"🎨 Lọc" color:0x1D9E75];
        fb.layer.cornerRadius = 7;
        fb.frame = CGRectMake(10, 44, lw, 30);
        [fb addTarget:self action:@selector(_openFilter) forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:fb];
        UIButton *chg = [self _pill:@"⤢ Mở bảng đầy đủ" color:0x0A84FF];
        chg.layer.cornerRadius = 7;
        chg.frame = CGRectMake(10 + lw + 6, 44, bw - lw, 30);
        [chg addTarget:self action:@selector(_openFull) forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:chg];
    } else {
    UIButton *chg = [self _pill:picking ? @"‹ Quay lại" : @"Đổi 📁" color:0x0A84FF];
    chg.layer.cornerRadius = 5;
    chg.frame = CGRectMake(W - 50 - 92, 7, 86, 30);
    objc_setAssociatedObject(chg, "anchor", anchor, OBJC_ASSOCIATION_ASSIGN);
    [chg addTarget:self action:@selector(_openPicker:) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:chg];
    UILabel *hl = (UILabel *)card.subviews[0];
    if ([hl isKindOfClass:UILabel.class]) {   // tên thư mục + ▾: chạm để chọn thư mục khác
        CGFloat hw = W - 166;
        hl.hidden = YES;
        UIButton *tb = [UIButton buttonWithType:UIButtonTypeCustom];
        tb.frame = CGRectMake(10, 4, hw, 36);
        tb.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        tb.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        tb.titleLabel.adjustsFontSizeToFitWidth = YES; tb.titleLabel.minimumScaleFactor = 0.7;
        tb.titleLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
        [tb setTitle:[hl.text stringByAppendingString:@"  ▾"] forState:UIControlStateNormal];
        [tb setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        tb.backgroundColor = CLHex(0x1f1f24, 1); tb.layer.cornerRadius = 10;
        tb.contentEdgeInsets = UIEdgeInsetsMake(0, 8, 0, 8);
        [tb addTarget:self action:@selector(_browse) forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:tb];
    }
    }
    CGFloat top = 45 + hy;
    if (group) {   // ô thư mục con: lưới 4 cột, ô bằng nhau, tên + số tin cùng dòng, tối đa 3 hàng (+N ▾ để mở hết)
        NSMutableArray<MVFolder *> *kids = [NSMutableArray array];
        for (MVFolder *c in [self _store].folders) if ([c.parentID isEqualToString:group.uid]) [kids addObject:c];
        NSUInteger cur = [kids indexOfObjectPassingTest:^BOOL(MVFolder *c, NSUInteger i, BOOL *st) { return [c.uid isEqualToString:f.uid]; }];
        if (kids.count) {   // giữ nguyên thứ tự: ô đang mở chỉ đổi màu xanh, không nhảy lên đầu
            const NSUInteger cols = 4, maxRows = 3;
            BOOL clip = !gCLChipsAll && kids.count > cols * maxRows && !(cur != NSNotFound && cur >= cols * maxRows - 1);   // ô đang mở nằm sau +N: hiện hết
            NSUInteger shown = clip ? cols * maxRows - 1 : kids.count, cells = shown + (clip ? 1 : 0);
            CGFloat gx = 10, gap = 4, ch = 22, cwid = floor((W - 2 * gx - (cols - 1) * gap) / cols);
            NSUInteger rows = (cells + cols - 1) / cols;
            UIView *grid = [[UIView alloc] initWithFrame:CGRectMake(0, 50 + hy, W, rows * ch + (rows - 1) * gap)];
            for (NSUInteger k = 0; k < cells; k++) {
                CGRect fr = CGRectMake(gx + (k % cols) * (cwid + gap), (k / cols) * (ch + gap), cwid, ch);
                UIButton *bt = [UIButton buttonWithType:UIButtonTypeCustom];
                bt.frame = fr;
                bt.layer.cornerRadius = 4; bt.layer.borderWidth = 1;
                bt.titleLabel.adjustsFontSizeToFitWidth = YES; bt.titleLabel.minimumScaleFactor = 0.68;
                bt.titleLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
                bt.contentEdgeInsets = UIEdgeInsetsMake(0, 4, 0, 4);
                if (k == shown) {   // +N ▾
                    [bt setTitle:[NSString stringWithFormat:@"+%lu ▾", (unsigned long)(kids.count - shown)] forState:UIControlStateNormal];
                    [bt setTitleColor:CLHex(0x4aa3ff, 1) forState:UIControlStateNormal];
                    bt.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
                    bt.backgroundColor = CLHex(0x1c2a3d, 1); bt.layer.borderColor = CLHex(0x264a75, 1).CGColor;
                    bt.accessibilityIdentifier = f.uid;
                    [bt addTarget:self action:@selector(_chipsAll:) forControlEvents:UIControlEventTouchUpInside];
                    [grid addSubview:bt];
                    continue;
                }
                MVFolder *c = kids[k];
                BOOL on = !filt && [c.uid isEqualToString:f.uid];
                NSString *nm = c.name;
                NSString *gp = [group.name stringByAppendingString:@" - "];
                for (NSString *pre in @[ @"NC - ", @"CC - ", @"NC ", @"CC ", gp ]) if ([nm hasPrefix:pre] && nm.length > pre.length) { nm = [nm substringFromIndex:pre.length]; break; }
                NSUInteger cnt = [self _itemsInFolder:c].count;
                UIColor *tc = on ? CLHex(0x7CF2B0, 1) : UIColor.whiteColor;
                NSMutableAttributedString *t = [[NSMutableAttributedString alloc] initWithString:[(on ? @"✓ " : @"") stringByAppendingString:nm]
                    attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold], NSForegroundColorAttributeName: tc }];
                [t appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@" %lu", (unsigned long)cnt]
                    attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:11], NSForegroundColorAttributeName: on ? CLHex(0x5fae84, 1) : CLHex(0x8e8e93, 1) }]];
                [bt setAttributedTitle:t forState:UIControlStateNormal];
                bt.backgroundColor = on ? CLHex(0x13261b, 1) : CLHex(0x2c2c32, 1);
                bt.layer.borderColor = (on ? CLHex(0x2f6b47, 1) : CLHex(0x3a3a42, 1)).CGColor;
                bt.accessibilityIdentifier = c.uid;
                [bt addTarget:self action:@selector(_groupChip:) forControlEvents:UIControlEventTouchUpInside];
                [grid addSubview:bt];
            }
            if (gCLChipsAll && rows > maxRows) {   // mở hết mà quá dài: cho cuộn trong tối đa ~6 hàng
                UIScrollView *gs = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 50 + hy, W, MIN(grid.bounds.size.height, 6 * (ch + gap) - gap))];
                grid.frame = CGRectMake(0, 0, W, grid.bounds.size.height);
                [gs addSubview:grid]; gs.contentSize = grid.bounds.size;
                [card addSubview:gs];
                top = CGRectGetMaxY(gs.frame) + 8;
            } else {
                [card addSubview:grid];
                top = CGRectGetMaxY(grid.frame) + 8;
            }
            UIView *ln = [[UIView alloc] initWithFrame:CGRectMake(0, top - 1, W, 0.5)];
            ln.backgroundColor = CLHex(0x2a2a2d, 1);
            [card addSubview:ln];
        }
    }
    CGFloat bottomBtn = picking ? 58 : 0;
    UIScrollView *sc = [[UIScrollView alloc] initWithFrame:CGRectMake(0, top, W, H - top - bottomBtn)];
    sc.alwaysBounceVertical = YES; sc.indicatorStyle = UIScrollViewIndicatorStyleWhite;
    [card addSubview:sc];
    CGFloat y = 8, cw = W - 16;
    if (items.count) {   // kiểu hiển thị: ☰ Danh sách · 🖼 Ảnh trải ngang (nhớ lần chọn)
        // hàng công tắc chung: Ngang · Kiểu · Bìa · Đảo · Ghép · 🖼 All · ⚙︎
        MVListTools *tl = [[MVListTools alloc] initWithFrame:CGRectMake(8, y, cw, 22) strip:MVListingStripMode(@"cl")
            onStrip:^{
                MVListingSetStripMode(@"cl", !MVListingStripMode(@"cl"));
                [gCLOpen removeAllObjects];
                dispatch_async(dispatch_get_main_queue(), ^{ [MVClipList _relist]; });
            }
            onLook:^{ dispatch_async(dispatch_get_main_queue(), ^{ [MVClipList _relist]; }); }];
        [sc addSubview:tl];
        y += 30;
    }
    if (!items.count) {
        UILabel *e = [[UILabel alloc] initWithFrame:CGRectMake(14, 24, W - 28, 40)];
        e.text = @"Thư mục trống"; e.textColor = CLHex(0xb4b4bc, 1); e.font = [UIFont systemFontOfSize:14]; e.textAlignment = NSTextAlignmentCenter;
        [sc addSubview:e];
    }
    NSUInteger total = items.count, idx = 0;
    UIFont *tf = [UIFont systemFontOfSize:14.5 weight:UIFontWeightRegular];   // chữ thường cho dễ đọc
    NSInteger look = MVListingLook();
    MVListingThumbPrefetch(items);
    for (MVItem *it in items) {
        idx++;
        if (look && !(MVListingStripMode(@"cl") && it.imageCount)) {   // kiểu mới: Ảnh to / Thanh nút
            y += [self _lookRow:it no:total - idx + 1 look:look width:cw y:y in:sc] + 0;
            continue;
        }
        MVCLRow *row = [MVCLRow buttonWithType:UIButtonTypeCustom];
        row.item = it;
        row.backgroundColor = CLHex(kCLRowBG, 1);
        row.layer.cornerRadius = 13; row.layer.borderWidth = 1; row.layer.borderColor = CLHex(kCLRowLine, 1).CGColor;
        NSUInteger n = it.imageCount;
        CGFloat th = 80, x0 = 10, ry0 = 10;
        BOOL stripMode = MVListingStripMode(@"cl") && n;
        BOOL opened = n && [gCLOpen containsObject:it.uid];
        NSUInteger no_ = total - idx + 1;
        if (stripMode) {   // 🖼 Ảnh trải ngang: dàn ảnh trên đầu, vuốt ngang
            MVListingStrip *strip = [[MVListingStrip alloc] initWithFrame:CGRectMake(10, 10, cw - 20, th)];
            MVItem *ii = it;
            strip.onTap = ^(NSUInteger k) { [MVClipList _openPhotos:ii index:k]; };
            [strip showItem:it];
            [row addSubview:strip];
            UILabel *nb = [self _badge:[NSString stringWithFormat:@"%lu", (unsigned long)no_]];
            nb.frame = CGRectMake(14, 14, MAX(20, nb.bounds.size.width), 18);
            [row addSubview:nb];
            ry0 = 10 + th + 8;
        } else if (n) {   // ảnh đầu + số thứ tự (số lớn = mới hơn) + "N ảnh"
            UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(10, 10, th, th)];
            iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; iv.layer.cornerRadius = 9;
            iv.backgroundColor = CLHex(0x3a3f4a, 1); iv.userInteractionEnabled = NO;
            [row addSubview:iv];
            [self _loadThumb:iv item:it tries:0];   // ảnh nhỏ có thể tới chậm (đang lọc / vừa mở): thử lại
            UIButton *tt = [UIButton buttonWithType:UIButtonTypeCustom];   // chạm ảnh: xem ảnh to
            tt.frame = iv.frame;
            objc_setAssociatedObject(tt, "row", row, OBJC_ASSOCIATION_ASSIGN);
            [tt addTarget:self action:@selector(_thumbTap:) forControlEvents:UIControlEventTouchUpInside];
            [row addSubview:tt];
            UILabel *nb = [self _badge:[NSString stringWithFormat:@"%lu", (unsigned long)no_]];
            nb.frame = CGRectMake(14, 14, MAX(20, nb.bounds.size.width), 18);
            [row addSubview:nb];
            UILabel *cnt = [self _badge:[NSString stringWithFormat:@"%lu ảnh", (unsigned long)n]];
            cnt.frame = CGRectMake(10 + th - cnt.bounds.size.width - 4, 10 + th - 22, cnt.bounds.size.width, 18);
            [row addSubview:cnt];
            x0 = 10 + th + 9;
        }
        CGFloat tw = cw - x0 - 10;
        // dòng trên: thời gian · 📣 ......... [↗] [⋯] [Dán]
        UILabel *meta = [[UILabel alloc] initWithFrame:CGRectMake(x0, ry0 - 1, tw - 144, 22)];
        meta.font = [UIFont systemFontOfSize:11.5]; meta.textColor = CLHex(0xb4b4bc, 1);
        meta.text = (n && !stripMode) ? CLAgo(it.date) : [NSString stringWithFormat:@"#%lu · %@", (unsigned long)no_, CLAgo(it.date)];
        if (it.postLog.count) meta.attributedText = CLPostBadge(meta.text, it.postLog.count);
        meta.userInteractionEnabled = NO;
        [row addSubview:meta];
        UIButton *paste = [self _pill:@"Dán" color:0x7CF2B0];
        paste.frame = CGRectMake(cw - 66, ry0 - 2, 56, 24);
        objc_setAssociatedObject(paste, "row", row, OBJC_ASSOCIATION_ASSIGN);
        [paste addTarget:self action:@selector(_pasteBtn:) forControlEvents:UIControlEventTouchUpInside];
        [row addSubview:paste];
        UIButton *dots = [UIButton buttonWithType:UIButtonTypeSystem];
        [dots setTitle:@"⋯" forState:UIControlStateNormal];
        dots.tintColor = UIColor.whiteColor; dots.titleLabel.font = [UIFont systemFontOfSize:18 weight:UIFontWeightBold];
        dots.backgroundColor = CLHex(0x3a3a43, 1); dots.layer.cornerRadius = 12;
        dots.frame = CGRectMake(cw - 66 - 40, ry0 - 2, 34, 24);
        UIButton *shr = [self _shareBtnFor:row];
        shr.frame = CGRectMake(cw - 66 - 40 - 40, ry0 - 2, 34, 24);
        [row addSubview:shr];
        dots.menu = [MVDockBar clipMenuForItem:it]; dots.showsMenuAsPrimaryAction = YES;   // Dán / ★ Thích / Xoá
        [row addSubview:dots];
        CGFloat ry = ry0 + 26;
        NSString *t = [it.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (t.length) {   // tiêu đề tối đa 2 dòng
            UILabel *l = [UILabel new];
            l.numberOfLines = 2; l.lineBreakMode = NSLineBreakByTruncatingTail;
            l.attributedText = [[NSAttributedString alloc] initWithString:t attributes:@{ NSFontAttributeName: tf, NSForegroundColorAttributeName: CLHex(0xf7f7f9, 1) }];
            CGFloat lh = ceil([l sizeThatFits:CGSizeMake(tw, CGFLOAT_MAX)].height);
            l.frame = CGRectMake(x0, ry, tw, lh); l.userInteractionEnabled = NO;
            [row addSubview:l];
            ry += lh + 3;
            NSAttributedString *spec = MVListingSpecs(it, [UIFont systemFontOfSize:12]);
            if (spec.length > 5) {   // giá · m² · tầng · PN (bỏ dấu " · " đầu)
                UILabel *sp = [UILabel new];
                sp.attributedText = [spec attributedSubstringFromRange:NSMakeRange(5, spec.length - 5)];
                sp.frame = CGRectMake(x0, ry, tw, 16); sp.userInteractionEnabled = NO;
                [row addSubview:sp];
                ry += 18;
            }
            ry += 2;
        }
        if (!stripMode) ry = MAX(ry, n ? th + 10 - 24 : ry);   // hàng nút sát đáy ảnh nếu chữ ngắn
        ry += [self _addActions2:row item:it x:x0 y:ry width:tw all:!stripMode && n opened:opened] + 8;
        if (opened && !stripMode) {   // 🖼 N: dàn ảnh xổ dưới tin
            MVListingStrip *strip = [[MVListingStrip alloc] initWithFrame:CGRectMake(10, ry, cw - 20, th)];
            MVItem *ii = it;
            strip.onTap = ^(NSUInteger k) { [MVClipList _openPhotos:ii index:k]; };
            [strip showItem:it];
            [row addSubview:strip];
            ry += th + 8;
        }
        CGFloat rh = MAX(ry, (n && !stripMode) ? th + 20 : 46);
        row.frame = CGRectMake(8, y, cw, rh);
        [row addTarget:self action:@selector(_rowTap:) forControlEvents:UIControlEventTouchUpInside];
        [row addTarget:self action:@selector(_rowDown:) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
        [row addTarget:self action:@selector(_rowUp:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
        [row addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_rowLong:)]];   // nhấn giữ: menu đầy đủ
        [sc addSubview:row];
        y += rh + 8;
    }
    sc.contentSize = CGSizeMake(W, y + 8);
    if (gCLKeepY >= 0) { sc.contentOffset = CGPointMake(0, MIN(gCLKeepY, MAX(0, sc.contentSize.height - sc.bounds.size.height))); gCLKeepY = -1; }
    if (picking) {   // nút xanh: chọn thư mục này cho nút 📁
        UIButton *ok = [self _pill:[NSString stringWithFormat:@"✓ Chọn \"%@\" cho nút 📁", f.name] color:0x7CF2B0];
        ok.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightHeavy];
        ok.layer.cornerRadius = 13;
        ok.frame = CGRectMake(10, H - 52, W - 20, 44);
        ok.accessibilityIdentifier = f.uid;
        [ok addTarget:self action:@selector(_choose:) forControlEvents:UIControlEventTouchUpInside];
        [card addSubview:ok];
    }
    [self _present:card];
}

// nút ↗ chia sẻ (bảng chia sẻ mặc định của iOS)
+ (UIButton *)_shareBtnFor:(MVCLRow *)row {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setImage:[UIImage systemImageNamed:@"square.and.arrow.up" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightBold]] forState:UIControlStateNormal];
    b.tintColor = UIColor.whiteColor;
    b.backgroundColor = CLHex(0x3a3a43, 1); b.layer.cornerRadius = 12;
    b.layer.borderWidth = 1; b.layer.borderColor = CLHex(0x55555f, 1).CGColor;
    objc_setAssociatedObject(b, "row", row, OBJC_ASSOCIATION_ASSIGN);
    [b addTarget:self action:@selector(_shareTap:) forControlEvents:UIControlEventTouchUpInside];
    return b;
}

+ (UIViewController *)_appTopVC {
    UIWindow *w = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes)
        if ([sc isKindOfClass:UIWindowScene.class]) for (UIWindow *x in ((UIWindowScene *)sc).windows)
            if (!x.hidden && x.windowLevel == UIWindowLevelNormal && ![NSStringFromClass(x.class) hasPrefix:@"MV"] && (x.isKeyWindow || !w)) w = x;
    UIViewController *top = w.rootViewController;
    while (top.presentedViewController && !top.presentedViewController.isBeingDismissed) top = top.presentedViewController;
    return top;
}

+ (void)_shareTap:(UIButton *)b {
    MVCLRow *r = objc_getAssociatedObject(b, "row");
    gCLShareKeep = gCLOverlay != nil;   // chia sẻ từ khung: khung giữ nguyên, bảng chia sẻ nằm trên
    [self shareItem:r.item];
    gCLShareKeep = NO;
}

// ---- Menu nhấn giữ (giống menu ở Yêu thích) ----------------------------------

+ (void)_rowLong:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    MVCLRow *row = (MVCLRow *)g.view;
    MVItem *it = row.item;
    UIView *host = gCLOverlay;
    if (!it || !host) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    __weak MVCLRow *wr = row;
    // bảng KHÔNG đóng: menu nổi ngay trên bảng; xoá / chuyển thư mục thì ẩn tin khỏi danh sách
    [self _menuFor:it photo:nil host:host vc:nil anchor:[row convertRect:row.bounds toView:host] gone:^{
        MVCLRow *r = wr; if (!r) return;
        [UIView animateWithDuration:0.2 animations:^{ r.alpha = 0; r.transform = CGAffineTransformMakeScale(0.96, 0.96); }
                         completion:^(BOOL d) { r.hidden = YES; }];
    } changed:nil];
}

+ (void)_dotsTap:(UIButton *)b {
    MVCLRow *row = objc_getAssociatedObject(b, "row");
    MVItem *it = row.item;
    UIView *host = gCLOverlay;
    if (!it || !host) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    __weak MVCLRow *wr = row;
    [self _menuFor:it photo:nil host:host vc:nil anchor:[row convertRect:row.bounds toView:host] gone:^{
        MVCLRow *r = wr; if (!r) return;
        [UIView animateWithDuration:0.2 animations:^{ r.alpha = 0; r.transform = CGAffineTransformMakeScale(0.96, 0.96); }
                         completion:^(BOOL d) { r.hidden = YES; }];
    } changed:nil];
}

+ (void)showItemMenu:(id)item photo:(id)photoItem from:(UIViewController *)from changed:(void (^)(void))changed {
    if (![item isKindOfClass:MVItem.class] || !from) return;
    UIView *host = from.view.window ?: from.view;
    [self _menuFor:item photo:photoItem host:host vc:from anchor:CGRectMake(0, host.bounds.size.height * 0.3, host.bounds.size.width, 1) gone:changed changed:changed];
}

// ---- Menu nổi kiểu iOS (giống menu nhấn giữ ở Yêu thích): ô icon màu + chữ, chia nhóm, mũi tên vào menu con
static NSInteger const kCLMenuTag = 7700;
+ (void)_closeMenu:(UIView *)shield {
    [UIView animateWithDuration:0.15 animations:^{ shield.alpha = 0; } completion:^(BOOL d) { [shield removeFromSuperview]; }];
}
+ (void)_shieldTap:(UITapGestureRecognizer *)g {
    UIView *menu = [g.view viewWithTag:kCLMenuTag + 1];
    if (menu && CGRectContainsPoint(menu.frame, [g locationInView:g.view])) return;
    [self _closeMenu:g.view];
}
+ (void)_menuRowTap:(UIButton *)b {
    void (^h)(void) = objc_getAssociatedObject(b, "h");
    if (h) h();
}

// rows: mảng nhóm; mỗi hàng @{t, i(symbol), c(màu), h(block), sub(BOOL), red(BOOL)}
+ (void)_layoutMenu:(UIScrollView *)menu rows:(NSArray<NSArray<NSDictionary *> *> *)groups title:(NSString *)title {
    for (UIView *v in menu.subviews.copy) [v removeFromSuperview];
    CGFloat W = menu.bounds.size.width, y = 0, rh = 50;
    if (title.length) {
        UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(16, 8, W - 32, 36)];
        l.text = title; l.numberOfLines = 2; l.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
        l.textColor = [UIColor colorWithWhite:1 alpha:0.55];
        [menu addSubview:l];
        y = 48;
        UIView *sep = [[UIView alloc] initWithFrame:CGRectMake(0, y - 0.5, W, 0.5)]; sep.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12]; [menu addSubview:sep];
    }
    for (NSUInteger gi = 0; gi < groups.count; gi++) {
        if (gi > 0) {   // khoảng chia nhóm đậm như menu iOS
            UIView *gap = [[UIView alloc] initWithFrame:CGRectMake(0, y, W, 8)]; gap.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35]; [menu addSubview:gap];
            y += 8;
        }
        NSArray *rows = groups[gi];
        for (NSUInteger ri = 0; ri < rows.count; ri++) {
            NSDictionary *r = rows[ri];
            UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
            b.frame = CGRectMake(0, y, W, rh);
            [b setBackgroundImage:nil forState:UIControlStateNormal];
            objc_setAssociatedObject(b, "h", r[@"h"], OBJC_ASSOCIATION_COPY_NONATOMIC);
            [b addTarget:self action:@selector(_menuRowTap:) forControlEvents:UIControlEventTouchUpInside];
            [b addTarget:self action:@selector(_menuRowDown:) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
            [b addTarget:self action:@selector(_menuRowUp:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
            UIColor *col = r[@"c"] ?: UIColor.systemGrayColor;
            UIView *tile = [[UIView alloc] initWithFrame:CGRectMake(14, (rh - 32) / 2, 32, 32)];
            tile.backgroundColor = col; tile.layer.cornerRadius = 8; tile.userInteractionEnabled = NO;
            UIImageView *iv = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:r[@"i"] ?: @"circle" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightSemibold]]];
            iv.tintColor = UIColor.whiteColor; iv.contentMode = UIViewContentModeCenter; iv.frame = tile.bounds;
            [tile addSubview:iv];
            [b addSubview:tile];
            UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(58, 0, W - 58 - 34, rh)];
            l.text = r[@"t"]; l.font = [UIFont systemFontOfSize:16.5 weight:UIFontWeightMedium]; l.userInteractionEnabled = NO;
            l.textColor = [r[@"red"] boolValue] ? UIColor.systemRedColor : UIColor.whiteColor;
            l.adjustsFontSizeToFitWidth = YES; l.minimumScaleFactor = 0.75;
            [b addSubview:l];
            if ([r[@"sub"] boolValue]) {
                UIImageView *ch = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightSemibold]]];
                ch.tintColor = [UIColor colorWithWhite:1 alpha:0.6]; ch.frame = CGRectMake(W - 30, (rh - 18) / 2, 16, 18); ch.contentMode = UIViewContentModeCenter;
                [b addSubview:ch];
            }
            [menu addSubview:b];
            y += rh;
            if (ri + 1 < rows.count) {
                UIView *sep = [[UIView alloc] initWithFrame:CGRectMake(58, y - 0.5, W - 58, 0.5)]; sep.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12]; sep.userInteractionEnabled = NO;
                [menu addSubview:sep];
            }
        }
    }
    menu.contentSize = CGSizeMake(W, y);
    menu.contentOffset = CGPointZero;
}
+ (void)_menuRowDown:(UIButton *)b { b.backgroundColor = [UIColor colorWithWhite:1 alpha:0.12]; }
+ (void)_menuRowUp:(UIButton *)b { [UIView animateWithDuration:0.15 animations:^{ b.backgroundColor = UIColor.clearColor; }]; }

+ (void)_menuFor:(MVItem *)it photo:(MVItem *)photoItem host:(UIView *)host vc:(UIViewController *)vc anchor:(CGRect)anchor
            gone:(void (^)(void))gone changed:(void (^)(void))changed {
    [[host viewWithTag:kCLMenuTag] removeFromSuperview];
    MVItem *ph = photoItem && photoItem != it ? photoItem : nil;
    MVItem *pics = ph ?: (it.imageCount ? it : nil);
    MVStore *st = [self _store] ?: [MVStore shared];
    NSString *t = [it.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];

    UIView *shield = [[UIView alloc] initWithFrame:host.bounds];
    shield.tag = kCLMenuTag;
    shield.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];
    shield.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [shield addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_shieldTap:)]];
    CGFloat W = MIN(host.bounds.size.width - 40, 330);
    UIScrollView *menu = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, W, 100)];
    menu.tag = kCLMenuTag + 1;
    menu.backgroundColor = [UIColor colorWithRed:0.24 green:0.24 blue:0.27 alpha:0.98];
    menu.layer.cornerRadius = 14; menu.clipsToBounds = YES;
    menu.showsVerticalScrollIndicator = YES; menu.indicatorStyle = UIScrollViewIndicatorStyleWhite;
    [shield addSubview:menu];
    [host addSubview:shield];
    __weak UIView *ws = shield; __weak UIScrollView *wm = menu;
    void (^close)(void) = ^{ if (ws) [self _closeMenu:ws]; };
    // việc cần mở màn khác (sửa, xem, đổi giá, chia sẻ): bảng nhỏ trên bàn phím phải đóng trước
    void (^outside)(void (^)(UIViewController *)) = ^(void (^run)(UIViewController *)) {
        close();
        if (vc) { run(vc); return; }
        [self dismiss];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ MVRunInOwnWindow(run); });
    };
    void (^place)(void) = ^{   // đặt menu dưới tin vừa nhấn; không đủ chỗ thì đẩy lên
        UIScrollView *m = wm; if (!m) return;
        CGFloat maxH = host.bounds.size.height - host.safeAreaInsets.top - host.safeAreaInsets.bottom - 40;
        CGFloat h = MIN(m.contentSize.height, maxH);
        CGFloat y = CGRectGetMaxY(anchor) + 8;
        CGFloat top = host.safeAreaInsets.top + 20, bottom = host.bounds.size.height - host.safeAreaInsets.bottom - 12;
        if (y + h > bottom) y = MAX(top, bottom - h);
        m.frame = CGRectMake((host.bounds.size.width - W) / 2, y, W, h);
    };

    NSString *head = [[t componentsSeparatedByString:@"\n"] firstObject] ?: @"";
    if (head.length > 70) head = [[head substringToIndex:70] stringByAppendingString:@"…"];
    NSString *title = [NSString stringWithFormat:@"%@%@", head.length ? head : @"Tin ảnh",
                       pics ? [NSString stringWithFormat:@"\n🖼 %lu ảnh%@", (unsigned long)pics.imageCount, it.folderID ? @" · ★ đã lưu" : @""] : (it.folderID ? @"\n★ đã lưu" : @"")];

    __block void (^showMain)(void);
    void (^showFolders)(void) = ^{
        NSMutableArray *rows = [NSMutableArray arrayWithObject:@{ @"t": @"Quay lại", @"i": @"chevron.left", @"c": UIColor.systemGrayColor, @"h": ^{ showMain(); } }];
        NSMutableArray *groups = [NSMutableArray arrayWithObject:rows];
        for (MVFolder *g in [st childrenOfFolder:nil]) {
            NSMutableArray *grp = [NSMutableArray array];
            NSMutableArray *list = [NSMutableArray arrayWithObject:g]; [list addObjectsFromArray:[st childrenOfFolder:g]];
            for (MVFolder *f in list) {
                BOOL cur = [f.uid isEqualToString:it.folderID];
                [grp addObject:@{ @"t": [NSString stringWithFormat:@"%@%@%@", f == g ? @"" : @"   ", f.name ?: @"", cur ? @"  ✓" : @""],
                                  @"i": f == g ? @"folder.fill" : @"folder", @"c": cur ? UIColor.systemGreenColor : (f == g ? UIColor.systemYellowColor : UIColor.systemOrangeColor),
                                  @"h": ^{
                                      close();
                                      if (cur) return;
                                      [MVAutoSort moveItem:it toFolder:f]; if (ph) [MVAutoSort moveItem:ph toFolder:f];
                                      [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
                                      [MVToast showMessage:[@"★ Đã chuyển vào 📁 " stringByAppendingString:f.name ?: @""]];
                                      if (it.folderID && gone) gone(); else if (changed) changed();
                                  } }];
            }
            [groups addObject:grp];
        }
        UIScrollView *m = wm; if (!m) return;
        [self _layoutMenu:m rows:groups title:@"Chọn thư mục"];
        place();
    };
    showMain = ^{
        NSMutableArray *g1 = [NSMutableArray array], *g2 = [NSMutableArray array], *g3 = [NSMutableArray array], *g4 = [NSMutableArray array], *g5 = [NSMutableArray array];
        [g1 addObject:@{ @"t": it.folderID ? @"Chuyển thư mục" : @"Lưu vào thư mục", @"i": @"star", @"c": UIColor.systemYellowColor, @"sub": @YES, @"h": showFolders }];
        if (t.length && [MVPriceChange mainPriceOfText:it.text])
            [g1 addObject:@{ @"t": @"Đổi giá", @"i": @"dollarsign.circle", @"c": UIColor.systemOrangeColor,
                             @"h": ^{ outside(^(UIViewController *h) { [MVPriceChange presentForItem:it from:h]; }); } }];
        [g2 addObject:@{ @"t": @"Dán", @"i": @"doc.on.clipboard", @"c": UIColor.systemGreenColor, @"h": ^{ close(); if (!vc) [self dismiss]; [MVDockBar pasteItem:it]; } }];
        [g2 addObject:@{ @"t": pics && t.length ? @"Sao chép (chữ + ảnh)" : @"Sao chép", @"i": @"doc.on.doc", @"c": UIColor.systemBlueColor,
                         @"h": ^{ close(); [st copyItemToPasteboard:it]; if (ph) [st copyImagesOfItem:ph]; [MVToast showMessage:@"⧉ Đã chép"]; } }];
        if (t.length && pics) [g2 addObject:@{ @"t": @"Chỉ copy chữ", @"i": @"text.alignleft", @"c": UIColor.systemIndigoColor,
                         @"h": ^{ close(); MVOwnSetString(it.text ?: @""); if (st.isClient) [st syncChangeCount]; [MVToast showMessage:@"⧉ Đã chép chữ"]; } }];
        if (pics) [g2 addObject:@{ @"t": @"Chỉ copy ảnh", @"i": @"photo.on.rectangle", @"c": UIColor.systemTealColor,
                         @"h": ^{ close(); [st copyImagesOfItem:pics]; [MVToast showMessage:@"⧉ Đã chép ảnh"]; } }];
        if (pics.imageCount >= 2) [g2 addObject:@{ @"t": @"Ghép tất cả ảnh thành 1 (để bình luận)", @"i": @"square.grid.3x3.fill", @"c": UIColor.systemPinkColor,
                         @"h": ^{ close(); [st copyCollageOfItem:pics caption:it]; } }];
        if (pics) [g3 addObject:@{ @"t": @"Xem ảnh lớn", @"i": @"photo", @"c": [UIColor colorWithRed:0.35 green:0.7 blue:1 alpha:1],
                         @"h": ^{ outside(^(UIViewController *h) { [MVImageViewer presentForItem:pics from:h]; }); } }];
        if (pics) [g3 addObject:@{ @"t": @"Tải ảnh về máy", @"i": @"arrow.down.circle", @"c": UIColor.systemGreenColor,
                         @"h": ^{ close(); [st savePhotosOfItems:@[ pics ] indexes:@[ NSNull.null ]]; } }];
        [g3 addObject:@{ @"t": pics ? @"Chia sẻ ảnh…" : @"Chia sẻ…", @"i": @"square.and.arrow.up", @"c": UIColor.systemBlueColor,
                         @"h": ^{ close(); if (!vc) [self dismiss]; [self shareItem:it]; } }];
        if (t.length) [g4 addObject:@{ @"t": @"Xem toàn bộ chữ", @"i": @"doc.text", @"c": UIColor.systemGrayColor,
                         @"h": ^{ outside(^(UIViewController *h) { [MVTextViewer showItem:it from:h paste:^{ [MVDockBar pasteItem:it]; }]; }); } }];
        if (it.type != MVItemTypeImage) [g4 addObject:@{ @"t": @"Sửa nội dung", @"i": @"square.and.pencil", @"c": [UIColor colorWithRed:0.3 green:0.75 blue:0.95 alpha:1],
                         @"h": ^{ close(); if (!vc) [self dismiss];
                                  [MVEditorController presentInOwnWindowWithText:it.text ?: @"" onSave:^(NSString *nt) {
                                      if (nt && ![nt isEqualToString:it.text]) { [st updateItem:it text:nt]; [MVToast showMessage:@"✏️ Đã lưu nội dung"]; if (changed) changed(); }
                                  } onCancel:nil]; } }];
        if (it.folderID) [g5 addObject:@{ @"t": @"Bỏ khỏi Yêu thích", @"i": @"star.slash", @"c": UIColor.systemGrayColor,
                         @"h": ^{ close(); [st moveItem:it toFolder:nil]; if (ph) [st moveItem:ph toFolder:nil]; [MVToast showMessage:@"Đã bỏ khỏi Yêu thích"]; if (gone) gone(); } }];
        __block BOOL armed = NO;
        [g5 addObject:@{ @"t": @"Xoá", @"i": @"trash", @"c": UIColor.systemRedColor, @"red": @YES, @"h": ^{
            if (!armed) {   // bấm lần 1: hỏi lại ngay trên menu
                armed = YES;
                [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeWarning];
                [MVToast showMessage:@"Bấm Xoá lần nữa để xoá (vào Thùng rác 7 ngày)"];
                return;
            }
            close();
            [st deleteItems:ph ? @[ it, ph ] : @[ it ]];
            [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
            [MVToast showMessage:@"🗑 Đã xoá (vào Thùng rác 7 ngày)"];
            if (gone) gone();
        } }];
        NSMutableArray *groups = [NSMutableArray array];
        for (NSArray *g in @[ g1, g2, g3, g4, g5 ]) if (g.count) [groups addObject:g];
        UIScrollView *m = wm; if (!m) return;
        [self _layoutMenu:m rows:groups title:title];
        place();
    };
    showMain();
    shield.alpha = 0; menu.transform = CGAffineTransformMakeScale(0.92, 0.92);
    [UIView animateWithDuration:0.18 animations:^{ shield.alpha = 1; menu.transform = CGAffineTransformIdentity; }];
}

+ (void)shareItem:(MVItem *)it {
    if (![it isKindOfClass:MVItem.class]) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    BOOL keep = gCLShareKeep;
    if (!keep) [self dismiss];
    MVStore *st = [self _store] ?: [MVStore shared];
    NSUInteger n = it.imageCount;
    if (n) { [st requestFullImagesForItem:it]; [MVToast showMessage:@"Đang chuẩn bị ảnh…"]; }
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"CopyHTPN-share"];
    [[NSFileManager defaultManager] removeItemAtPath:dir error:nil];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    __block NSInteger tries = 0;
    __block void (^step)(void);
    __block __weak void (^weakStep)(void);
    step = ^{
        NSMutableArray *files = [NSMutableArray array];
        BOOL ready = YES;
        for (NSUInteger k = 0; k < n && ready; k++) @autoreleasepool {
            NSString *p = [dir stringByAppendingFormat:@"/anh-%02lu.jpg", (unsigned long)k + 1];
            if (![[NSFileManager defaultManager] fileExistsAtPath:p]) {
                UIImage *img = [st fullImageForItem:it index:k];
                if (!img && ++tries < 60) { ready = NO; break; }          // chờ SpringBoard gửi ảnh gốc (tối đa ~15 giây)
                if (!img) img = [it imageAtIndex:k];                       // quá lâu: dùng ảnh nhỏ
                if (img) [UIImageJPEGRepresentation(img, 0.9) writeToFile:p atomically:YES];
            }
            if ([[NSFileManager defaultManager] fileExistsAtPath:p]) [files addObject:[NSURL fileURLWithPath:p]];
        }
        if (!ready) {
            void (^again)(void) = weakStep;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (again) again(); });
            return;
        }
        NSMutableArray *things = [NSMutableArray array];
        NSString *t = [it.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (t.length) [things addObject:t];
        [things addObjectsFromArray:files];
        if (!things.count) { [MVToast showMessage:@"Tin này không có gì để chia sẻ"]; return; }
        UIActivityViewController *sh = [[UIActivityViewController alloc] initWithActivityItems:things applicationActivities:nil];
        if (keep && gCLOverlay && [self _liftRun:^(UIViewController *host) {
                sh.popoverPresentationController.sourceView = host.view;
                sh.popoverPresentationController.sourceRect = CGRectMake(host.view.bounds.size.width / 2, host.view.bounds.size.height - 40, 1, 1);
                [host presentViewController:sh animated:YES completion:nil];
            } onClose:nil]) return;
        UIViewController *top = [self _appTopVC];
        if (!top) return;
        sh.popoverPresentationController.sourceView = top.view;
        sh.popoverPresentationController.sourceRect = CGRectMake(top.view.bounds.size.width / 2, top.view.bounds.size.height - 40, 1, 1);
        [top presentViewController:sh animated:YES completion:nil];
    };
    weakStep = step;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), step);   // đợi khung đóng xong
}

// hàng nút dưới chữ: ✏️ Sửa · ⬇︎ Tải ảnh · 🗑 Xoá (compact = chỉ biểu tượng, cho cột hẹp)
+ (CGFloat)_addActions:(MVCLRow *)row item:(MVItem *)it x:(CGFloat)x y:(CGFloat)y width:(CGFloat)w compact:(BOOL)compact {
    NSMutableArray *defs = [NSMutableArray array];
    if (it.type != MVItemTypeImage && it.text.length && [MVPriceChange mainPriceOfText:it.text]) [defs addObject:@[ compact ? @"💰" : @"💰Giá", @0xffd166, @"_actPrice:" ]];
    if (it.type != MVItemTypeImage && it.text.length) [defs addObject:@[ compact ? @"📄" : @"📄Xem", @0xffffff, @"_actView:" ]];
    if (it.type != MVItemTypeImage) [defs addObject:@[ compact ? @"✏️" : @"✏️Sửa", @0x9cc8ff, @"_actEdit:" ]];
    if (it.imageCount) [defs addObject:@[ compact ? @"⬇︎" : @"⬇︎Ảnh", @0x7CF2B0, @"_actSave:" ]];
    [defs addObject:@[ compact ? @"🗑" : @"🗑Xoá", @0xff6b6b, @"_actDel:" ]];
    CGFloat gap = 4, h = 26;
    NSUInteger cnt = defs.count;
    CGFloat bw = MIN(compact ? 34 : 64, floor((w - gap * (cnt - 1)) / MAX(cnt, 1)));   // các nút bằng nhau, luôn đủ 1 hàng
    CGFloat bx = x;
    for (NSArray *d in defs) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        [b setTitle:d[0] forState:UIControlStateNormal];
        [b setTitleColor:CLHex((uint32_t)[d[1] unsignedIntValue], 1) forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:compact ? 12 : 11.5 weight:UIFontWeightSemibold];
        b.titleLabel.adjustsFontSizeToFitWidth = YES; b.titleLabel.minimumScaleFactor = 0.6;
        b.titleLabel.lineBreakMode = NSLineBreakByClipping;
        b.backgroundColor = CLHex(0x4b4b55, 1);
        b.layer.cornerRadius = 4; b.layer.borderWidth = 1; b.layer.borderColor = CLHex(0x62626c, 1).CGColor;
        b.contentEdgeInsets = UIEdgeInsetsMake(0, 2, 0, 2);
        b.frame = CGRectMake(bx, y, bw, h);
        objc_setAssociatedObject(b, "row", row, OBJC_ASSOCIATION_ASSIGN);
        [b addTarget:self action:NSSelectorFromString(d[2]) forControlEvents:UIControlEventTouchUpInside];
        [row addSubview:b];
        bx += bw + gap;
    }
    return h;
}

// Xem / Giá / Sửa / Chia sẻ: mở đè lên khung, khung giữ nguyên (không đóng)
// Xem, Chia sẻ: cửa sổ nằm trên khung (khung nằm ở tầng bàn phím) · Giá, Sửa cần gõ phím: tạm ẩn khung, đóng xong hiện lại đúng chỗ
+ (UIWindowLevel)_aboveLevel { UIWindow *w = gCLOverlay.window; return w ? w.windowLevel + 1 : 0; }
// Mở màn con (Xem / Giá / Sửa / Chia sẻ) LÊN TRÊN khung T.mục, khung giữ nguyên:
// khung đang nằm ở cửa sổ bàn phím (iPhone luôn xếp cửa sổ này trên cùng, màn nào mở cũng bị khung che)
// → tạm chuyển khung xuống cửa sổ của app, mở màn con ngay trên khung, tạm cất bàn phím;
//   đóng màn con thì trả bàn phím về ô gõ cũ và đưa khung về chỗ cũ (giữ nguyên vị trí cuộn, thư mục…).
+ (BOOL)_liftRun:(void (^)(UIViewController *top))run onClose:(void (^)(void))onClose { return [self _liftRun:run typing:NO onClose:onClose]; }
+ (BOOL)_liftRun:(void (^)(UIViewController *top))run typing:(BOOL)typing onClose:(void (^)(void))onClose {
    UIView *ov = gCLOverlay;
    UIViewController *top = [self _appTopVC];
    UIWindow *aw = top.view.window, *kw = ov.window;
    if (!ov || !top || !aw || !kw || !run) return NO;
    UIResponder *fr = MVCurrentFirstResponder();
    if (aw != kw) {
        CGRect f = [kw convertRect:ov.frame toWindow:aw];
        [aw addSubview:ov];
        ov.frame = f;
    }
    // Xem / Giá / Chia sẻ: chỉ tạm ẩn lớp bàn phím (không đụng ô gõ → bàn phím không bật lên / tụt xuống)
    // Sửa: để bàn phím cho ô sửa như thường
    BOOL hidKB = !typing && aw != kw && !kw.hidden;
    if (hidKB) kw.hidden = YES;
    run(top);
    __weak UIView *wov = ov; __weak UIResponder *wfr = fr; __weak UIWindow *wkw = kw;
    __block int ticks = 0;
    [NSTimer scheduledTimerWithTimeInterval:0.2 repeats:YES block:^(NSTimer *t) {
        ticks++;
        UIView *o = wov;
        if (!o || gCLOverlay != o) { [t invalidate]; return; }   // khung đã đóng
        if (hidKB && wkw.hidden && top.presentedViewController) {   // màn con cần gõ chữ (Gõ giá khác…) → hiện lại bàn phím
            UIResponder *cur = MVCurrentFirstResponder();
            if ([cur isKindOfClass:UIView.class] && ((UIView *)cur).window && ((UIView *)cur).window != wkw) wkw.hidden = NO;
        }
        if (ticks < 4 || top.presentedViewController) return;     // màn con còn mở
        [t invalidate];
        UIResponder *p = wfr;
        UIWindow *k = wkw;
        if (hidKB && k) k.hidden = NO;
        if (typing && p && !p.isFirstResponder) [p becomeFirstResponder];   // sau khi sửa: trả ô gõ cũ
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((typing ? 0.3 : 0.0) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIView *o2 = wov; if (!o2 || gCLOverlay != o2) return;
            UIWindow *back = gCLAnchor.window ?: wkw;
            if (back && o2.window != back) {
                CGRect f = [o2.window convertRect:o2.frame toWindow:back];
                [back addSubview:o2];
                o2.frame = f;
            }
            if (onClose) onClose();
        });
    }];
    return YES;
}

// Mở màn nổi trong chính cửa sổ của khung. Trả NO nếu không mở được (gọi cách cũ).
+ (BOOL)_floatRun:(void (^)(UIViewController *host))run embed:(UIViewController *)embed onClose:(void (^)(void))onClose {
    UIViewController *top = gCLOverlay.window.rootViewController;
    if (!top) return NO;
    while (top.presentedViewController && !top.presentedViewController.isBeingDismissed) top = top.presentedViewController;
    MVCLFloatVC *f = [MVCLFloatVC new];
    f.run = run; f.embed = embed; f.onClose = onClose;
    f.prevFR = MVCurrentFirstResponder();
    f.modalPresentationStyle = UIModalPresentationOverFullScreen;
    f.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    f.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [top presentViewController:f animated:embed != nil completion:nil];
    return YES;
}
+ (void (^)(void))_hideKeep:(UIView *)from {   // không ẩn khung nữa: đóng xong chỉ cập nhật chữ / giá, giữ vị trí cuộn
    UIView *ov = gCLOverlay;
    __weak UIView *wf = from;
    return ^{
        if (gCLOverlay != ov) return;   // đã đóng / mở bảng khác
        ov.hidden = NO;
        UIView *f = wf; if (f) [self _redrawKeepingScroll:f];   // cập nhật chữ / giá vừa sửa, giữ vị trí cuộn
    };
}

+ (void)_actView:(UIButton *)b {
    MVItem *it = ((MVCLRow *)objc_getAssociatedObject(b, "row")).item;
    if (!it.text.length) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    void (^paste)(void) = ^{ [self dismiss]; [MVDockBar pasteItem:it]; };
    if ([self _liftRun:^(UIViewController *host) { [MVTextViewer showItem:it from:host paste:paste]; } onClose:nil]) return;
    [MVTextViewer showItem:it from:nil paste:paste];
}

+ (void)_actPrice:(UIButton *)b {
    MVItem *it = ((MVCLRow *)objc_getAssociatedObject(b, "row")).item;
    if (!it) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    if ([self _liftRun:^(UIViewController *host) { [MVPriceChange presentForItem:it from:host]; } onClose:[self _hideKeep:b]]) return;
    MVRunInOwnWindow(^(UIViewController *host) { [MVPriceChange presentForItem:it from:host]; });
}

+ (void)_thumbTap:(UIButton *)b {
    MVItem *it = ((MVCLRow *)objc_getAssociatedObject(b, "row")).item;
    if (!it.imageCount) return;
    [self dismiss];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MVRunInOwnWindow(^(UIViewController *host) { [MVImageViewer presentForItem:it from:host]; });
    });
}

+ (void)_actEdit:(UIButton *)b {
    MVItem *it = ((MVCLRow *)objc_getAssociatedObject(b, "row")).item;
    if (!it) return;
    MVStore *st = [self _store] ?: [MVStore shared];
    [[UIImpactFeedbackGenerator new] impactOccurred];
    void (^back)(void) = [self _hideKeep:b];
    {   // Sửa: mở trên khung (khung giữ nguyên phía sau), gõ chữ bàn phím hiện bình thường
        MVEditorController *ed = [[MVEditorController alloc] initWithText:it.text ?: @""];
        ed.onSave = ^(NSString *t) {
            if (t && ![t isEqualToString:it.text]) { [st updateItem:it text:t]; [MVToast showMessage:@"✏️ Đã lưu nội dung"]; }
        };
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:ed];
        nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        nav.modalPresentationStyle = UIModalPresentationPageSheet;
        if ([self _liftRun:^(UIViewController *host) { [host presentViewController:nav animated:YES completion:nil]; } typing:YES onClose:back]) return;
    }
    [MVEditorController presentInOwnWindowWithText:it.text ?: @"" onSave:^(NSString *t) {
        if (t && ![t isEqualToString:it.text]) { [st updateItem:it text:t]; [MVToast showMessage:@"✏️ Đã lưu nội dung"]; }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), back);
    } onCancel:back];
}

+ (void)_actSave:(UIButton *)b {
    MVItem *it = ((MVCLRow *)objc_getAssociatedObject(b, "row")).item;
    if (!it.imageCount) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [b setTitle:@"⏳" forState:UIControlStateNormal];
    [([self _store] ?: [MVStore shared]) savePhotosOfItems:@[ it ] indexes:@[ NSNull.null ]];
}

// Xoá: bấm lần 1 đổi thành "Xoá?" (đỏ), bấm lần 2 trong 3 giây mới xoá → Thùng rác 7 ngày
+ (void)_actDel:(UIButton *)b {
    MVCLRow *row = objc_getAssociatedObject(b, "row");
    MVItem *it = row.item;
    if (!it) return;
    NSString *t = [[it.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsSeparatedByString:@"\n"].firstObject;
    __weak MVCLRow *wr = row;
    UIView *host = row.superview.superview ?: gCLOverlay;   // khung T.mục: bảng xoá nằm ngay trên khung, khung vẫn mở
    if (!host) return;
    [self _confirmIn:host title:@"Xoá tin này?" name:t.length ? t : @"(chỉ có ảnh)" note:@"Vào Thùng rác (giữ 7 ngày, lấy lại được)" action:@"🗑 Xoá tin" done:^{
        MVCLRow *r = wr;
        [([MVClipList _store] ?: [MVStore shared]) deleteItems:@[ it ]];
        [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
        [MVToast showMessage:@"🗑 Đã xoá (vào Thùng rác 7 ngày)"];
        if (!r) return;
        UIScrollView *sc = (UIScrollView *)r.superview;
        CGFloat y0 = r.frame.origin.y, h = r.frame.size.height, nextY = CGFLOAT_MAX;
        for (UIView *v in sc.subviews) if (v != r && v.frame.origin.y > y0 + 1) nextY = MIN(nextY, v.frame.origin.y);
        if (nextY < CGFLOAT_MAX) h = nextY - y0;
        [UIView animateWithDuration:0.25 animations:^{
            r.alpha = 0;
            for (UIView *v in sc.subviews) if (v != r && v.frame.origin.y > y0 + 1) v.frame = CGRectOffset(v.frame, 0, -h);   // các tin dưới dồn lên
        } completion:^(BOOL d) {
            [r removeFromSuperview];
            if ([sc isKindOfClass:UIScrollView.class]) sc.contentSize = CGSizeMake(sc.contentSize.width, MAX(0, sc.contentSize.height - h));
        }];
    }];
}

// Bảng xác nhận nằm trong khung (không mở cửa sổ mới → khung T.mục không bị ẩn)
+ (void)_confirmIn:(UIView *)host title:(NSString *)title name:(NSString *)name note:(NSString *)note action:(NSString *)action done:(void (^)(void))done {
    UIView *dim = [[UIView alloc] initWithFrame:host.bounds];
    dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
    dim.alpha = 0;
    CGFloat W = host.bounds.size.width - 16;
    UIView *card = [UIView new];
    card.backgroundColor = CLHex(0x2c2c2e, 1); card.layer.cornerRadius = 13; card.clipsToBounds = YES;
    UILabel *tl = [UILabel new], *nl = [UILabel new], *ml = [UILabel new];
    tl.text = title; tl.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold]; tl.textColor = CLHex(0x9a9aa0, 1);
    nl.text = name.length > 90 ? [[name substringToIndex:88] stringByAppendingString:@"…"] : name;
    nl.font = [UIFont systemFontOfSize:13]; nl.textColor = UIColor.whiteColor; nl.numberOfLines = 2;
    ml.text = note; ml.font = [UIFont systemFontOfSize:11]; ml.textColor = CLHex(0x8e8e93, 1);
    CGFloat y = 12;
    for (UILabel *l in @[ tl, nl, ml ]) {
        l.textAlignment = NSTextAlignmentCenter;
        CGSize sz = [l sizeThatFits:CGSizeMake(W - 28, 60)];
        l.frame = CGRectMake(14, y, W - 28, ceil(sz.height));
        y = CGRectGetMaxY(l.frame) + 4;
        [card addSubview:l];
    }
    y += 8;
    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(0, y, W, 0.5)]; line.backgroundColor = CLHex(0x3a3a3e, 1); [card addSubview:line];
    UIButton *ok = [UIButton buttonWithType:UIButtonTypeSystem];
    [ok setTitle:action forState:UIControlStateNormal]; [ok setTitleColor:CLHex(0xff6b6b, 1) forState:UIControlStateNormal];
    ok.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    ok.frame = CGRectMake(0, y + 0.5, W, 48); [card addSubview:ok];
    card.frame = CGRectMake(8, 0, W, CGRectGetMaxY(ok.frame));
    UIButton *no = [UIButton buttonWithType:UIButtonTypeSystem];
    [no setTitle:@"Huỷ" forState:UIControlStateNormal]; [no setTitleColor:CLHex(0x4A9CFF, 1) forState:UIControlStateNormal];
    no.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
    no.backgroundColor = CLHex(0x2c2c2e, 1); no.layer.cornerRadius = 13;
    CGFloat H = host.bounds.size.height, bottom = 8;
    if (host.window) bottom = MAX(8, CGRectGetMaxY([host convertRect:host.bounds toView:nil]) - (host.window.bounds.size.height - host.window.safeAreaInsets.bottom) + 8);
    no.frame = CGRectMake(8, H - bottom - 48, W, 48);
    card.frame = CGRectOffset(card.frame, 0, CGRectGetMinY(no.frame) - 6 - card.frame.size.height);
    card.autoresizingMask = no.autoresizingMask = UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleWidth;
    [dim addSubview:card]; [dim addSubview:no];
    [host addSubview:dim];
    __weak UIView *wd = dim;
    void (^close)(void) = ^{ UIView *d = wd; [UIView animateWithDuration:0.18 animations:^{ d.alpha = 0; } completion:^(BOOL f) { [d removeFromSuperview]; }]; };
    objc_setAssociatedObject(no, "h", close, OBJC_ASSOCIATION_COPY_NONATOMIC);
    objc_setAssociatedObject(ok, "h", ^{ close(); if (done) done(); }, OBJC_ASSOCIATION_COPY_NONATOMIC);
    [no addTarget:self action:@selector(_confirmTap:) forControlEvents:UIControlEventTouchUpInside];
    [ok addTarget:self action:@selector(_confirmTap:) forControlEvents:UIControlEventTouchUpInside];
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_confirmDimTap:)];
    tap.cancelsTouchesInView = NO; [dim addGestureRecognizer:tap];
    objc_setAssociatedObject(dim, "h", close, OBJC_ASSOCIATION_COPY_NONATOMIC);
    [[UIImpactFeedbackGenerator new] impactOccurred];
    CGAffineTransform t0 = CGAffineTransformMakeTranslation(0, 40);
    card.transform = no.transform = t0;
    [UIView animateWithDuration:0.22 animations:^{ dim.alpha = 1; card.transform = no.transform = CGAffineTransformIdentity; }];
}
+ (void)_confirmTap:(UIButton *)b { void (^h)(void) = objc_getAssociatedObject(b, "h"); if (h) h(); }
+ (void)_confirmDimTap:(UITapGestureRecognizer *)g {
    UIView *d = g.view;
    CGPoint p = [g locationInView:d];
    for (UIView *v in d.subviews) if (CGRectContainsPoint(v.frame, p)) return;
    void (^h)(void) = objc_getAssociatedObject(d, "h"); if (h) h();
}

+ (UILabel *)_badge:(NSString *)t {
    UILabel *b = [UILabel new];
    b.text = t; b.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightBold]; b.textColor = UIColor.whiteColor;
    b.textAlignment = NSTextAlignmentCenter;
    b.backgroundColor = [UIColor colorWithWhite:0 alpha:0.62]; b.layer.cornerRadius = 6; b.clipsToBounds = YES;
    [b sizeToFit]; b.bounds = CGRectMake(0, 0, b.bounds.size.width + 10, 18);
    b.userInteractionEnabled = NO;
    return b;
}

+ (UIButton *)_pill:(NSString *)title color:(uint32_t)c {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setTitle:title forState:UIControlStateNormal];
    BOOL green = c == 0x7CF2B0;
    [b setTitleColor:green ? CLHex(0x0b0b0c, 1) : CLHex(c, 1) forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
    b.titleLabel.adjustsFontSizeToFitWidth = YES; b.titleLabel.minimumScaleFactor = 0.7;
    b.backgroundColor = green ? CLHex(c, 1) : CLHex(0x1c2a3d, 1);
    b.layer.cornerRadius = 12;
    if (green) { b.layer.shadowColor = CLHex(0x1d5a38, 1).CGColor; b.layer.shadowOpacity = 1; b.layer.shadowRadius = 0; b.layer.shadowOffset = CGSizeMake(0, 2); }
    return b;
}

#pragma mark Bảng chọn thư mục (giữ nút 📁)

static NSMutableSet<NSString *> *gCLOpen;      // nhóm đang mở xổ

+ (void)_openPicker:(UIButton *)b { gCLBrowse = NO; [self showFolderPicker:objc_getAssociatedObject(b, "anchor") ?: gCLAnchor]; }
+ (void)_browse { gCLBrowse = YES; [[UISelectionFeedbackGenerator new] selectionChanged]; [self showFolderPicker:gCLAnchor ?: [MVKeyBar barView]]; }

+ (NSArray<NSString *> *)_recentFolders {
    id v = [MVKeyBar prefString:@"kbFolderRecent"];
    return [v isKindOfClass:NSString.class] && [v length] ? [v componentsSeparatedByString:@"|"] : @[];
}

+ (void)showFolderPicker:(UIView *)anchor {
    if (!anchor) return;
    gCLAnchor = anchor;
    if (!gCLOpen) gCLOpen = [NSMutableSet set];
    MVStore *st = [self _store];
    NSString *cur = [self _folderID];
    MVFolder *curF = [self _folder:cur];
    if (curF.parentID) [gCLOpen addObject:curF.parentID];
    UIView *card = [self _cardWithTitle:gCLBrowse ? @"📁 Chọn thư mục để xem" : @"📁 Chọn thư mục cho nút" from:anchor];
    if (!card) return;
    CGFloat W = card.bounds.size.width, H = card.bounds.size.height;
    UIScrollView *sc = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 45, W, H - 45)];
    sc.alwaysBounceVertical = YES; sc.indicatorStyle = UIScrollViewIndicatorStyleWhite;
    [card addSubview:sc];
    // số tin + tin mới nhất (gồm cả thư mục con) cho từng thư mục
    NSMutableDictionary<NSString *, NSMutableArray *> *byF = [NSMutableDictionary dictionary];
    for (MVItem *it in st.items) if (it.folderID) { NSMutableArray *a = byF[it.folderID] ?: (byF[it.folderID] = [NSMutableArray array]); [a addObject:it]; }
    NSMutableDictionary<NSString *, NSArray *> *kids = [NSMutableDictionary dictionary];
    NSMutableArray<MVFolder *> *tops = [NSMutableArray array];
    for (MVFolder *f in st.folders) {
        if (f.parentID && [self _folder:f.parentID]) { NSMutableArray *k = [kids[f.parentID] mutableCopy] ?: [NSMutableArray array]; [k addObject:f]; kids[f.parentID] = k; }
        else [tops addObject:f];
    }
    NSArray *(^itemsOf)(MVFolder *) = ^NSArray *(MVFolder *f) {
        NSMutableArray *a = [NSMutableArray arrayWithArray:byF[f.uid] ?: @[]];
        for (MVFolder *k in kids[f.uid]) [a addObjectsFromArray:byF[k.uid] ?: @[]];
        [a sortUsingComparator:^NSComparisonResult(MVItem *x, MVItem *y) { return [(y.favoritedAt ?: y.date) compare:(x.favoritedAt ?: x.date)]; }];
        return a;
    };
    CGFloat y = 8;
    // hàng thư mục vừa dùng
    NSMutableArray *chipIDs = [NSMutableArray array];
    if (curF) [chipIDs addObject:curF.uid];
    for (NSString *x in [self _recentFolders]) if ([self _folder:x] && ![chipIDs containsObject:x]) [chipIDs addObject:x];
    if (chipIDs.count) {
        UIScrollView *chips = [[UIScrollView alloc] initWithFrame:CGRectMake(0, y, W, 32)];
        chips.showsHorizontalScrollIndicator = NO;
        CGFloat cx = 10;
        for (NSString *x in chipIDs) {
            MVFolder *f = [self _folder:x];
            BOOL on = [x isEqualToString:cur];
            UIButton *c = [UIButton buttonWithType:UIButtonTypeCustom];
            [c setTitle:[(on ? @"✓ " : @"🕘 ") stringByAppendingString:f.name] forState:UIControlStateNormal];
            [c setTitleColor:on ? CLHex(0x7CF2B0, 1) : UIColor.whiteColor forState:UIControlStateNormal];
            c.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
            c.backgroundColor = on ? CLHex(0x13261b, 1) : CLHex(0x2c2c32, 1);
            c.layer.cornerRadius = 15; c.layer.borderWidth = on ? 1 : 0; c.layer.borderColor = CLHex(0x2f6b47, 1).CGColor;
            c.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 12);
            [c sizeToFit];
            c.frame = CGRectMake(cx, 0, c.bounds.size.width, 30);
            c.accessibilityIdentifier = x;
            [c addTarget:self action:@selector(_choose:) forControlEvents:UIControlEventTouchUpInside];
            [chips addSubview:c];
            cx += c.bounds.size.width + 8;
        }
        chips.contentSize = CGSizeMake(cx + 4, 30);
        [sc addSubview:chips];
        y += 40;
    }
    UIView *box = nil;
    CGFloat by = 0;
    for (MVFolder *top in tops) {
        NSArray *k = kids[top.uid];
        NSMutableArray *rows = [NSMutableArray arrayWithObject:@[ top, @0 ]];
        if (k.count && [gCLOpen containsObject:top.uid]) for (MVFolder *c in k) [rows addObject:@[ c, @1 ]];
        // mỗi nhóm 1 khối bo góc
        box = [[UIView alloc] initWithFrame:CGRectMake(8, y, W - 16, 10)];
        box.backgroundColor = CLHex(kCLRowBG, 1); box.layer.cornerRadius = 13; box.clipsToBounds = YES;
        box.layer.borderWidth = 1; box.layer.borderColor = CLHex(kCLRowLine, 1).CGColor;
        by = 0;
        for (NSArray *r in rows) {
            MVFolder *f = r[0]; BOOL sub = [r[1] boolValue];
            BOOL group = !sub && k.count;
            NSArray *its = itemsOf(f);
            MVItem *withImg = nil; for (MVItem *it in its) if (it.imageCount) { withImg = it; break; }
            UIButton *row = [UIButton buttonWithType:UIButtonTypeCustom];
            row.frame = CGRectMake(0, by, box.bounds.size.width, 58);
            row.accessibilityIdentifier = f.uid;
            row.tag = group ? 1 : 0;
            [row addTarget:self action:@selector(_folderRow:) forControlEvents:UIControlEventTouchUpInside];
            if (by > 0) { UIView *ln = [[UIView alloc] initWithFrame:CGRectMake(sub ? 40 : 12, 0, box.bounds.size.width, 0.5)]; ln.backgroundColor = CLHex(0x45454e, 1); ln.userInteractionEnabled = NO; [row addSubview:ln]; }
            CGFloat lx = sub ? 40 : 10;
            UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(lx, 9, 40, 40)];
            iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; iv.layer.cornerRadius = 8;
            iv.backgroundColor = CLHex(0x3a3f4a, 1); iv.userInteractionEnabled = NO;
            [row addSubview:iv];
            if (withImg) dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                UIImage *im = [withImg imageAtIndex:0];
                if (im) dispatch_async(dispatch_get_main_queue(), ^{ iv.image = im; });
            });
            BOOL locked = [st isFolderLocked:f];
            UILabel *nm = [[UILabel alloc] initWithFrame:CGRectMake(lx + 50, 10, box.bounds.size.width - lx - 50 - 84, 20)];
            nm.text = [NSString stringWithFormat:@"%@%@%@", group ? ([gCLOpen containsObject:f.uid] ? @"▾ " : @"▸ ") : @"", locked ? @"🔒 " : @"", f.name];
            nm.font = [UIFont systemFontOfSize:14.5 weight:group ? UIFontWeightBold : UIFontWeightSemibold]; nm.textColor = UIColor.whiteColor;
            nm.userInteractionEnabled = NO;
            [row addSubview:nm];
            UILabel *sb = [[UILabel alloc] initWithFrame:CGRectMake(lx + 50, 31, nm.bounds.size.width, 16)];
            MVItem *newest = its.firstObject;
            sb.text = group ? [NSString stringWithFormat:@"%lu thư mục · %lu tin", (unsigned long)k.count, (unsigned long)its.count]
                            : [NSString stringWithFormat:@"%lu tin%@", (unsigned long)its.count, newest ? [@" · mới nhất " stringByAppendingString:CLAgo(newest.favoritedAt ?: newest.date)] : @""];
            sb.font = [UIFont systemFontOfSize:11.5]; sb.textColor = CLHex(0xb4b4bc, 1); sb.userInteractionEnabled = NO;
            [row addSubview:sb];
            if (!gCLBrowse && [f.uid isEqualToString:cur]) {
                UILabel *on = [[UILabel alloc] initWithFrame:CGRectMake(box.bounds.size.width - 80, 17, 70, 24)];
                on.text = @"đang dùng"; on.textAlignment = NSTextAlignmentCenter; on.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
                on.textColor = CLHex(0x7CF2B0, 1); on.layer.borderWidth = 1; on.layer.borderColor = CLHex(0x2f6b47, 1).CGColor; on.layer.cornerRadius = 9;
                on.userInteractionEnabled = NO;
                [row addSubview:on];
            } else {
                UIButton *pick = [self _pill:gCLBrowse ? @"Mở" : @"Chọn" color:0x7CF2B0];
                pick.frame = CGRectMake(box.bounds.size.width - 72, 16, 60, 26);
                pick.accessibilityIdentifier = f.uid;
                [pick addTarget:self action:@selector(_choose:) forControlEvents:UIControlEventTouchUpInside];
                [row addSubview:pick];
            }
            [box addSubview:row];
            by += 58;
        }
        box.frame = CGRectMake(8, y, W - 16, by);
        [sc addSubview:box];
        y += by + 10;
    }
    if (!tops.count) {
        UILabel *e = [[UILabel alloc] initWithFrame:CGRectMake(14, y + 16, W - 28, 40)];
        e.text = @"Chưa có thư mục nào"; e.textColor = CLHex(0xb4b4bc, 1); e.textAlignment = NSTextAlignmentCenter;
        [sc addSubview:e];
    }
    sc.contentSize = CGSizeMake(W, y + 10);
    [self _present:card];
}

// chạm dòng: nhóm = mở / đóng; thư mục = xem tin bên trong (có nút Chọn dưới cùng)
+ (void)_folderRow:(UIButton *)b {
    NSString *fid = b.accessibilityIdentifier;
    MVFolder *f = [self _folder:fid];
    if (!f) return;
    if (b.tag == 1) {
        if ([gCLOpen containsObject:fid]) [gCLOpen removeObject:fid]; else [gCLOpen addObject:fid];
        [self showFolderPicker:gCLAnchor];
        return;
    }
    if (gCLBrowse || [[self _store] isFolderLocked:f]) { [self _choose:b]; return; }   // chọn để xem: mở luôn; thư mục khoá: chỉ chọn
    [self _listFolder:f from:gCLAnchor picking:YES];
}

+ (void)_choose:(UIButton *)b {
    NSString *fid = b.accessibilityIdentifier;
    MVFolder *nf = [self _folder:fid];
    if (!nf) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    if (gCLBrowse) {   // ▾ ở tên thư mục: chỉ mở thư mục đó (trong nhóm CC / NC thì nhớ làm thư mục lần trước)
        gCLBrowse = NO;
        MVFolder *g = nf.parentID ? [self _folder:nf.parentID] : nil;
        NSString *gn = CLNorm(g.name);
        BOOL cc = [gn containsString:@"chung cu"], nc = [gn containsString:@"nguyen can"];
        if (g && (cc || nc)) {
            NSString *k = cc ? @"kbLastCC" : @"kbLastNC";
            [[MVStore shared] setSharedPref:k value:nf.uid]; [MVKeyBar rememberPref:k value:nf.uid];
        }
        [self _listFolder:nf from:gCLAnchor ?: [MVKeyBar barView] picking:NO group:(g && (cc || nc)) ? g : nil];
        return;
    }
    [[MVStore shared] setSharedPref:@"kbFolderBtn" value:fid];
    [MVKeyBar rememberPref:@"kbFolderBtn" value:fid];
    NSMutableArray *rec = [[self _recentFolders] mutableCopy];
    [rec removeObject:fid]; [rec insertObject:fid atIndex:0];
    while (rec.count > 6) [rec removeLastObject];
    NSString *rs = [rec componentsJoinedByString:@"|"];
    [[MVStore shared] setSharedPref:@"kbFolderRecent" value:rs];
    [MVKeyBar rememberPref:@"kbFolderRecent" value:rs];
    [MVKeyBar rebuildButtons];
    [self _listFolder:[self _folder:fid] from:gCLAnchor picking:NO];   // chọn xong: hiện luôn tin của thư mục
}

+ (UIMenu *)folderPickMenu {
    return [MVDockBar folderMenuPick:^(MVFolder *f) {
        [[MVStore shared] setSharedPref:@"kbFolderBtn" value:f.uid];
        [MVKeyBar rememberPref:@"kbFolderBtn" value:f.uid];
        [MVKeyBar rebuildButtons];
    }];
}

+ (void)dismiss {
    gCLBrowse = NO; gCLChipsAll = NO;
    gCLFilt = nil; gCLQ = nil; gCLSheet = nil;
    UIView *o = gCLOverlay; gCLOverlay = nil;
    [UIView animateWithDuration:0.15 animations:^{ o.alpha = 0; } completion:^(BOOL d) { [o removeFromSuperview]; }];
}

+ (void)_bgTap:(UITapGestureRecognizer *)g {
    if ([g.view viewWithTag:kCLMenuTag]) return;   // đang mở menu nhấn giữ: chạm ngoài chỉ đóng menu
    UIView *card = g.view.subviews.firstObject;
    if (card && CGRectContainsPoint(card.frame, [g locationInView:g.view])) return;
    [self dismiss];
}

+ (void)_rowTap:(MVCLRow *)r {
    MVItem *it = r.item;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [self dismiss];
    if (!it) return;
    if (it.folderID.length && [MVKeyBar prefBool:@"kbFolderScript" def:YES]) [MVDockBar pasteItemWithScript:it];   // tin trong thư mục: qua script
    else [MVDockBar pasteItem:it];
}


// khung nổi chung: trả về thẻ chứa (đã gắn vào overlay), y bắt đầu nội dung = 45
+ (UIView *)_cardWithTitle:(NSString *)title from:(UIView *)anchor {
    UIWindow *win = anchor.window;
    if (!win) return nil;
    if (gCLOverlay) [gCLOverlay removeFromSuperview];
    if (!gCLQuiet) [[UIImpactFeedbackGenerator new] impactOccurred];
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
    if (gCLQuiet) { gCLQuiet = NO; return; }
    ov.alpha = 0;
    card.transform = CGAffineTransformMakeTranslation(0, 14);
    [UIView animateWithDuration:0.18 animations:^{ ov.alpha = 1; card.transform = CGAffineTransformIdentity; }];
}

// đổ các thẻ tin vào 1 cột cuộn. grid = ảnh xếp lưới 2 cột (cột hẹp), blue = số thứ tự màu xanh dương (cột ảnh)
+ (void)_fill:(UIScrollView *)sc items:(NSArray<MVItem *> *)items empty:(NSString *)empty grid:(BOOL)grid blue:(BOOL)blue {
    CGFloat W = sc.bounds.size.width, pad = grid ? 4 : 8;
    UIFont *tf = [UIFont systemFontOfSize:grid ? 13.5 : 14.5 weight:UIFontWeightRegular];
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
        UILabel *meta = [[UILabel alloc] initWithFrame:CGRectMake(37, ry, cw - 37 - pw - 14 - 36, 22)];
        meta.font = [UIFont systemFontOfSize:11.5]; meta.textColor = CLHex(0xb4b4bc, 1);
        meta.adjustsFontSizeToFitWidth = YES; meta.minimumScaleFactor = 0.8;
        meta.text = (n && !grid) ? [NSString stringWithFormat:@"🖼 %lu ảnh · %@", (unsigned long)n, CLAgo(it.date)] : CLAgo(it.date);
        if (it.postLog.count) meta.attributedText = CLPostBadge(meta.text, it.postLog.count);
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
        UIButton *shr = [self _shareBtnFor:row];
        shr.frame = CGRectMake(cw - pw - 9 - 36, ry - 1, 30, 24);
        [row addSubview:shr];
        ry += 22 + 7;
        NSString *t = [it.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (t.length) {
            UILabel *l = [[UILabel alloc] init];
            l.numberOfLines = 0; l.font = tf; l.textColor = CLHex(0xf7f7f9, 1);
            NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new]; ps.lineSpacing = 2.5;
            l.attributedText = [[NSAttributedString alloc] initWithString:t attributes:@{ NSFontAttributeName: tf, NSForegroundColorAttributeName: CLHex(0xf7f7f9, 1), NSParagraphStyleAttributeName: ps, NSKernAttributeName: @0.15 }];
            CGFloat fullH = ceil([l sizeThatFits:CGSizeMake(tw, CGFLOAT_MAX)].height);
            l.numberOfLines = (grid && n) ? 3 : 4;            // tin chữ tối đa 4 dòng, còn lại …
            l.lineBreakMode = NSLineBreakByTruncatingTail;
            CGFloat lh = ceil([l sizeThatFits:CGSizeMake(tw, CGFLOAT_MAX)].height);
            l.frame = CGRectMake(11, ry, tw, lh);
            l.userInteractionEnabled = NO;
            [row addSubview:l];
            ry += lh + 7;
            if (fullH > lh + 2 && !(grid && n)) {
                UILabel *more = [[UILabel alloc] initWithFrame:CGRectMake(11, ry - 4, tw, 16)];
                more.text = @"… nhấn giữ để xem hết"; more.font = [UIFont systemFontOfSize:11]; more.textColor = CLHex(0x7CF2B0, 1);
                more.userInteractionEnabled = NO;
                [row addSubview:more];
                ry += 15;
            }
        }
        ry += [self _addActions:row item:it x:11 y:ry width:tw compact:grid] + 8;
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
        [row addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_rowLong:)]];   // nhấn giữ: menu đầy đủ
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
