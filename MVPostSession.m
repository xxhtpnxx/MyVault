// 📣 Phiên đăng (trong app Facebook): chuẩn bị (chọn tin · chọn nhóm · nghỉ giữa nhóm) → thanh nổi dẫn từng nhóm.
// KHÔNG tự đăng: bạn mở nhóm, dán, xem lại và tự bấm Đăng; CopyHTPN chỉ chia tin, dán đúng tin, nhớ nhật ký nhóm.
#import "MVPostSession.h"
#import "MVStore.h"
#import "MVDockBar.h"
#import "MVToast.h"
#import "MVKhach.h"
#import <objc/runtime.h>

#define PSUD NSUserDefaults.standardUserDefaults
static NSString *const kPSGroups = @"MVPSGroups";     // [{id, name, url, noPhone, noLogo, log: {uid: ts}}]
static NSString *const kPSState = @"MVPSState";       // phiên đang chạy: {plan: [{g, t}], cur, gap, nextAt, done}
static const NSTimeInterval kPSRecent = 3 * 86400;    // tin đã đăng ở nhóm trong 3 ngày → chia tin khác

static UIColor *PSHex(unsigned h) { return [UIColor colorWithRed:((h >> 16) & 255) / 255.0 green:((h >> 8) & 255) / 255.0 blue:(h & 255) / 255.0 alpha:1]; }
static NSMutableArray<NSMutableDictionary *> *PSGroups(void) {
    NSMutableArray *r = [NSMutableArray array];
    for (NSDictionary *g in [PSUD arrayForKey:kPSGroups] ?: @[]) if ([g isKindOfClass:NSDictionary.class]) {
        NSMutableDictionary *m = [g mutableCopy];
        m[@"log"] = [([g[@"log"] isKindOfClass:NSDictionary.class] ? g[@"log"] : @{}) mutableCopy];
        [r addObject:m];
    }
    return r;
}
static void PSSaveGroups(NSArray *g) { [PSUD setObject:g forKey:kPSGroups]; }
static NSString *PSItemTitle(MVItem *it) {
    NSString *t = it.title.length ? it.title : [[it.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsSeparatedByString:@"\n"].firstObject;
    return t.length ? t : @"(tin ảnh)";
}
static UIViewController *PSTopVC(void) {
    UIWindow *win = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) if (w.isKeyWindow) { win = w; break; }
        if (win) break;
    }
    UIViewController *vc = win.rootViewController;
    while (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) vc = vc.presentedViewController;
    return vc;
}
// link nhóm FB trong 1 chuỗi (dán / bộ nhớ tạm)
static NSString *PSGroupURL(NSString *s) {
    if (!s.length) return nil;
    NSDataDetector *d = [NSDataDetector dataDetectorWithTypes:NSTextCheckingTypeLink error:nil];
    for (NSTextCheckingResult *m in [d matchesInString:s options:0 range:NSMakeRange(0, s.length)]) {
        NSString *u = m.URL.absoluteString;
        if ([u.lowercaseString containsString:@"facebook.com/groups/"] || [u.lowercaseString containsString:@"fb.com/groups/"]) return u;
        if ([u.lowercaseString containsString:@"facebook.com/share/g/"]) return u;
    }
    return nil;
}

// ===================== Thanh nổi dẫn từng nhóm =====================
@interface MVPSPassWindow : UIWindow
@property (nonatomic, weak) UIView *card;
@end
@implementation MVPSPassWindow
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
    UIView *v = [super hitTest:p withEvent:e];
    return (v && self.card && [v isDescendantOfView:self.card]) ? v : nil;   // chỉ thanh nhận chạm, còn lại xuyên xuống app
}
@end

@interface MVPostSession ()
@end
static MVPSPassWindow *gPSWin;
static UIView *gPSCard;
static UILabel *gPSTop, *gPSGroup, *gPSItem, *gPSWait;
static NSTimer *gPSTimer;

@implementation MVPostSession

+ (NSMutableDictionary *)_state { NSDictionary *s = [PSUD dictionaryForKey:kPSState]; return s ? [s mutableCopy] : nil; }
+ (void)_setState:(NSDictionary *)s { if (s) [PSUD setObject:s forKey:kPSState]; else [PSUD removeObjectForKey:kPSState]; }
+ (BOOL)isRunning { NSDictionary *s = [self _state]; return s && [s[@"cur"] integerValue] < (NSInteger)[s[@"plan"] count]; }

+ (void)start {
    if ([self isRunning]) { [self _showBar]; [MVToast showMessage:@"📣 Tiếp tục phiên đăng đang dở"]; return; }
    [self _setState:nil];
    UIViewController *top = PSTopVC();
    if (!top) return;
    [[UIApplication sharedApplication] sendAction:@selector(resignFirstResponder) to:nil from:nil forEvent:nil];
    Class c = NSClassFromString(@"MVPSPickItemsVC");
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[c new]];
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    [top presentViewController:nav animated:YES completion:nil];
}

// lập kế hoạch: mỗi nhóm 1 tin, xoay vòng; bỏ tin đã đăng ở nhóm đó trong 3 ngày (hết cách thì chọn tin đăng lâu nhất)
+ (NSArray *)planForItems:(NSArray<NSString *> *)uids groups:(NSArray<NSString *> *)gids {
    NSMutableArray *plan = [NSMutableArray array];
    NSArray *groups = PSGroups();
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    NSUInteger k = 0;
    for (NSString *gid in gids) {
        NSDictionary *g = nil; for (NSDictionary *x in groups) if ([x[@"id"] isEqualToString:gid]) g = x;
        if (!g || !uids.count) continue;
        NSDictionary *log = g[@"log"];
        NSString *pick = nil, *oldest = nil; double oldT = DBL_MAX;
        for (NSUInteger i = 0; i < uids.count; i++) {
            NSString *u = uids[(k + i) % uids.count];
            double t = [log[u] doubleValue];
            if (now - t > kPSRecent) { pick = u; k = k + i + 1; break; }
            if (t < oldT) { oldT = t; oldest = u; }
        }
        if (!pick) { pick = oldest ?: uids[k % uids.count]; k++; }
        [plan addObject:@{ @"g": gid, @"t": pick }];
    }
    return plan;
}
+ (void)beginWithPlan:(NSArray *)plan gap:(NSInteger)gap {
    if (!plan.count) return;
    [self _setState:@{ @"plan": plan, @"cur": @0, @"gap": @(gap), @"nextAt": @0, @"done": @0 }];
    [self _showBar];
    [MVToast showMessage:[NSString stringWithFormat:@"📣 Bắt đầu phiên · %lu nhóm\n① Mở nhóm → ② Dán → tự bấm Đăng → ③ Đã đăng", (unsigned long)plan.count]];
}

+ (NSDictionary *)_groupFor:(NSString *)gid { for (NSDictionary *g in PSGroups()) if ([g[@"id"] isEqualToString:gid]) return g; return nil; }

+ (UIButton *)_btn:(NSString *)t color:(unsigned)c action:(SEL)a {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:t forState:UIControlStateNormal];
    [b setTitleColor:PSHex(c) forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    b.titleLabel.adjustsFontSizeToFitWidth = YES; b.titleLabel.minimumScaleFactor = 0.7;
    b.backgroundColor = [PSHex(c) colorWithAlphaComponent:0.14];
    b.layer.cornerRadius = 8;
    [b addTarget:self action:a forControlEvents:UIControlEventTouchUpInside];
    return b;
}
+ (void)_showBar {
    if (!gPSWin) {
        UIWindowScene *scene = nil;
        for (UIScene *sc in UIApplication.sharedApplication.connectedScenes)
            if ([sc isKindOfClass:UIWindowScene.class] && sc.activationState == UISceneActivationStateForegroundActive) { scene = (UIWindowScene *)sc; break; }
        if (!scene) return;
        gPSWin = [[MVPSPassWindow alloc] initWithWindowScene:scene];
        gPSWin.frame = scene.coordinateSpace.bounds;
        gPSWin.windowLevel = UIWindowLevelAlert - 2;
        gPSWin.backgroundColor = UIColor.clearColor;
        UIViewController *root = [UIViewController new];
        root.view.backgroundColor = UIColor.clearColor;
        gPSWin.rootViewController = root;
        CGFloat W = gPSWin.bounds.size.width, top = MAX(gPSWin.safeAreaInsets.top, 44);
        UIView *card = [[UIView alloc] initWithFrame:CGRectMake(8, top + 2, W - 16, 118)];
        card.backgroundColor = [PSHex(0x1c1c1e) colorWithAlphaComponent:0.97];
        card.layer.cornerRadius = 14; card.layer.borderWidth = 1; card.layer.borderColor = PSHex(0x3a3a3e).CGColor;
        card.layer.shadowColor = UIColor.blackColor.CGColor; card.layer.shadowOpacity = 0.4; card.layer.shadowRadius = 10; card.layer.shadowOffset = CGSizeMake(0, 4);
        card.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        [root.view addSubview:card];
        gPSWin.card = card; gPSCard = card;
        CGFloat cw = card.bounds.size.width;
        gPSTop = [[UILabel alloc] initWithFrame:CGRectMake(12, 6, cw - 60, 16)];
        gPSTop.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold]; gPSTop.textColor = PSHex(0xEF9F27);
        gPSGroup = [[UILabel alloc] initWithFrame:CGRectMake(12, 22, cw - 24, 18)];
        gPSGroup.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold]; gPSGroup.textColor = UIColor.whiteColor;
        gPSItem = [[UILabel alloc] initWithFrame:CGRectMake(12, 40, cw - 24, 16)];
        gPSItem.font = [UIFont systemFontOfSize:12]; gPSItem.textColor = PSHex(0x7CF2B0);
        gPSWait = [[UILabel alloc] initWithFrame:CGRectMake(cw - 160, 6, 148, 16)];
        gPSWait.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightSemibold]; gPSWait.textAlignment = NSTextAlignmentRight;
        for (UILabel *l in @[ gPSTop, gPSGroup, gPSItem, gPSWait ]) [card addSubview:l];
        NSArray *bs = @[ [self _btn:@"① Mở nhóm" color:0x4A9CFF action:@selector(_open)], [self _btn:@"② Dán tin" color:0xEF9F27 action:@selector(_paste)],
                         [self _btn:@"③ Đã đăng ✓" color:0x7CF2B0 action:@selector(_posted)], [self _btn:@"⋯" color:0xcfcfd4 action:@selector(_more:)] ];
        CGFloat bw = (cw - 24 - 18 - 36) / 3, x = 12;
        for (NSUInteger i = 0; i < bs.count; i++) {
            UIButton *b = bs[i];
            CGFloat w = i == 3 ? 36 : bw;
            b.frame = CGRectMake(x, 64, w, 44); x += w + 6;
            [card addSubview:b];
        }
        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(_pan:)];   // kéo thanh lên / xuống
        [card addGestureRecognizer:pan];
    }
    gPSWin.hidden = NO;
    [self _refreshBar];
    [gPSTimer invalidate];
    gPSTimer = [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *t) { [MVPostSession _tick]; }];
}
+ (void)_pan:(UIPanGestureRecognizer *)g {
    CGPoint d = [g translationInView:gPSCard.superview];
    CGRect f = gPSCard.frame;
    f.origin.y = MIN(MAX(f.origin.y + d.y, 20), gPSCard.superview.bounds.size.height - f.size.height - 20);
    gPSCard.frame = f;
    [g setTranslation:CGPointZero inView:gPSCard.superview];
}
+ (void)_hideBar { [gPSTimer invalidate]; gPSTimer = nil; gPSWin.hidden = YES; }
+ (void)_refreshBar {
    NSDictionary *s = [self _state];
    NSArray *plan = s[@"plan"];
    NSInteger cur = [s[@"cur"] integerValue];
    if (!s || cur >= (NSInteger)plan.count) { [self _finish]; return; }
    NSDictionary *p = plan[cur];
    NSDictionary *g = [self _groupFor:p[@"g"]];
    MVItem *it = [[MVStore shared] itemWithUID:p[@"t"]];
    NSMutableArray *rules = [NSMutableArray array];
    if ([g[@"noPhone"] boolValue]) [rules addObject:@"bỏ SĐT trên ảnh"];
    if ([g[@"noLogo"] boolValue]) [rules addObject:@"bỏ logo"];
    gPSTop.text = [NSString stringWithFormat:@"📣 PHIÊN ĐĂNG · NHÓM %ld/%lu%@", (long)cur + 1, (unsigned long)plan.count, rules.count ? [@" · " stringByAppendingString:[rules componentsJoinedByString:@", "]] : @""];
    gPSGroup.text = [@"👥 " stringByAppendingString:g[@"name"] ?: @"(nhóm đã xoá)"];
    gPSItem.text = [@"🏠 " stringByAppendingString:it ? PSItemTitle(it) : @"(tin đã xoá)"];
    [self _tick];
}
+ (void)_tick {
    NSDictionary *s = [self _state];
    double left = [s[@"nextAt"] doubleValue] - NSDate.date.timeIntervalSince1970;
    if (left > 0) { gPSWait.text = [NSString stringWithFormat:@"⏳ nên chờ %d:%02d", (int)left / 60, (int)left % 60]; gPSWait.textColor = PSHex(0xFAC775); }
    else { gPSWait.text = [s[@"cur"] integerValue] > 0 ? @"✅ đăng được" : @""; gPSWait.textColor = PSHex(0x7CF2B0); }
}

+ (void)_open {
    NSDictionary *s = [self _state];
    NSDictionary *p = s[@"plan"][[s[@"cur"] integerValue]];
    NSString *u = [self _groupFor:p[@"g"]][@"url"];
    if (!u.length) { [MVToast showMessage:@"Nhóm này chưa có link · sửa nhóm ở bảng chuẩn bị"]; return; }
    [[UIImpactFeedbackGenerator new] impactOccurred];
    MVKhachOpenInMainFB(u);
}
+ (void)_paste {
    NSDictionary *s = [self _state];
    NSInteger cur = [s[@"cur"] integerValue];
    NSDictionary *p = s[@"plan"][cur];
    MVItem *it = [[MVStore shared] itemWithUID:p[@"t"]];
    if (!it) { [MVToast showMessage:@"Tin đã bị xoá · bấm ⋯ › Bỏ qua"]; return; }
    double left = [s[@"nextAt"] doubleValue] - NSDate.date.timeIntervalSince1970;
    if (left > 30) [MVToast showMessage:[NSString stringWithFormat:@"⏳ Vừa đăng nhóm trước · nên chờ thêm %d phút", (int)ceil(left / 60)]];
    NSDictionary *g = [self _groupFor:p[@"g"]];
    if ([g[@"noPhone"] boolValue] || [g[@"noLogo"] boolValue])   // luật nhóm: lần dán này bỏ logo / SĐT trên ảnh
    {
        NSDictionary *c = @{ @"op": @"pasteOverride", @"noLogo": @([g[@"noLogo"] boolValue] || [g[@"noPhone"] boolValue]), @"noPhone": @([g[@"noPhone"] boolValue]) };
        MVStore *st = [MVStore shared];
        if (st.isClient) [st sendCommand:c]; else [st applyCommand:c];
    }
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [MVDockBar pasteItemWithScript:it];
}
+ (void)_posted {
    NSMutableDictionary *s = [self _state];
    NSInteger cur = [s[@"cur"] integerValue];
    NSArray *plan = s[@"plan"];
    if (cur >= (NSInteger)plan.count) return;
    NSDictionary *p = plan[cur];
    NSMutableArray *gs = PSGroups();   // 📒 nhật ký nhóm: tin này vừa đăng ở nhóm này
    for (NSMutableDictionary *g in gs) if ([g[@"id"] isEqualToString:p[@"g"]]) g[@"log"][p[@"t"]] = @(NSDate.date.timeIntervalSince1970);
    PSSaveGroups(gs);
    MVItem *it = [[MVStore shared] itemWithUID:p[@"t"]];
    if (it) [[MVStore shared] logFacebookPostForItem:it];
    s[@"cur"] = @(cur + 1); s[@"done"] = @([s[@"done"] integerValue] + 1);
    s[@"nextAt"] = @(NSDate.date.timeIntervalSince1970 + [s[@"gap"] integerValue] * 60);
    [self _setState:s];
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    [self _refreshBar];
}
+ (void)_skip {
    NSMutableDictionary *s = [self _state];
    s[@"cur"] = @([s[@"cur"] integerValue] + 1);
    [self _setState:s];
    [self _refreshBar];
}
+ (void)_more:(UIButton *)b {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"📣 Phiên đăng" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [a addAction:[UIAlertAction actionWithTitle:@"⏭ Bỏ qua nhóm này" style:UIAlertActionStyleDefault handler:^(id x) { [MVPostSession _skip]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"🫥 Ẩn thanh (bấm nút Phiên để hiện lại)" style:UIAlertActionStyleDefault handler:^(id x) { [MVPostSession _hideBar]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"⏹ Kết thúc phiên" style:UIAlertActionStyleDestructive handler:^(id x) { [MVPostSession _finish]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = b; a.popoverPresentationController.sourceRect = b.bounds;
    [gPSWin.rootViewController presentViewController:a animated:YES completion:nil];
}
+ (void)_finish {
    NSDictionary *s = [self _state];
    [self _hideBar];
    if (s) [MVToast showMessage:[NSString stringWithFormat:@"🎉 Xong phiên đăng · đã đăng %ld/%lu nhóm · nhật ký nhóm đã lưu", (long)[s[@"done"] integerValue], (unsigned long)[s[@"plan"] count]]];
    [self _setState:nil];
}
@end

// ===================== Chuẩn bị: 1 · chọn tin =====================
@interface MVPSPickItemsVC : UITableViewController
@property (nonatomic, strong) NSArray<MVFolder *> *folders;
@property (nonatomic, strong) NSMutableOrderedSet<NSString *> *sel;
@property (nonatomic, copy) NSString *folderID;   // nil = danh sách thư mục
@end
@interface MVPSPickGroupsVC : UITableViewController
@property (nonatomic, copy) NSArray<NSString *> *items;
@property (nonatomic, strong) NSMutableOrderedSet<NSString *> *sel;
@property (nonatomic) NSInteger gap;
@end

static NSArray<MVItem *> *PSItemsIn(NSString *fid) {
    NSMutableArray *r = [NSMutableArray array];
    for (MVItem *it in [MVStore shared].items) if ([it.folderID isEqualToString:fid] && (it.isBundle || it.text.length)) [r addObject:it];
    return r;
}
static NSString *PSFolderName(MVFolder *f) {
    if (!f.parentID) return f.name;
    for (MVFolder *p in [MVStore shared].folders) if ([p.uid isEqualToString:f.parentID]) return [NSString stringWithFormat:@"%@ › %@", p.name, f.name];
    return f.name;
}

@implementation MVPSPickItemsVC
- (void)viewDidLoad {
    [super viewDidLoad];
    if (!self.sel) self.sel = [NSMutableOrderedSet orderedSet];
    if (self.folderID) {
        for (MVFolder *f in [MVStore shared].folders) if ([f.uid isEqualToString:self.folderID]) self.title = f.name;
    } else {
        self.title = @"1 · Chọn tin";
        NSMutableArray *fs = [NSMutableArray array];
        for (MVFolder *f in [MVStore shared].folders) if (!f.locked && PSItemsIn(f.uid).count) [fs addObject:f];
        self.folders = fs;
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Đóng" style:UIBarButtonItemStylePlain target:self action:@selector(_close)];
    }
    self.tableView.rowHeight = 52;
    [self _next];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self.tableView reloadData]; [self _next]; }
- (void)_close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)_next {
    UIBarButtonItem *b = [[UIBarButtonItem alloc] initWithTitle:[NSString stringWithFormat:@"Tiếp · %lu tin ›", (unsigned long)self.sel.count] style:UIBarButtonItemStyleDone target:self action:@selector(_go)];
    b.enabled = self.sel.count > 0;
    self.navigationItem.rightBarButtonItem = b;
}
- (void)_go {
    MVPSPickGroupsVC *g = [MVPSPickGroupsVC new];
    g.items = self.sel.array;
    [self.navigationController pushViewController:g animated:YES];
}
- (NSArray<MVItem *> *)_items { return self.folderID ? PSItemsIn(self.folderID) : @[]; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return self.folderID ? @"Chạm để chọn / bỏ tin" : @"Chọn thư mục rồi tích tin (chọn ở nhiều thư mục được)";
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return (NSInteger)(self.folderID ? [self _items].count : self.folders.count); }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.textLabel.font = [UIFont systemFontOfSize:14.5]; c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    if (self.folderID) {
        MVItem *it = [self _items][ip.row];
        c.textLabel.text = PSItemTitle(it);
        c.detailTextLabel.text = [NSString stringWithFormat:@"%lu ảnh · đăng %lu lần", (unsigned long)it.imageCount, (unsigned long)it.postLog.count];
        c.accessoryType = [self.sel containsObject:it.uid] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    } else {
        MVFolder *f = self.folders[ip.row];
        NSArray *its = PSItemsIn(f.uid);
        NSUInteger n = 0; for (MVItem *it in its) n += [self.sel containsObject:it.uid];
        c.textLabel.text = PSFolderName(f);
        c.detailTextLabel.text = n ? [NSString stringWithFormat:@"%lu tin · đã chọn %lu", (unsigned long)its.count, (unsigned long)n] : [NSString stringWithFormat:@"%lu tin", (unsigned long)its.count];
        if (n) c.detailTextLabel.textColor = PSHex(0x1D9E75);
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (!self.folderID) {
        MVPSPickItemsVC *v = [MVPSPickItemsVC new];
        v.folderID = self.folders[ip.row].uid; v.sel = self.sel;
        [self.navigationController pushViewController:v animated:YES];
        return;
    }
    NSString *u = [self _items][ip.row].uid;
    if ([self.sel containsObject:u]) [self.sel removeObject:u]; else [self.sel addObject:u];
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [t reloadRowsAtIndexPaths:@[ ip ] withRowAnimation:UITableViewRowAnimationNone];
    [self _next];
}
@end

// ===================== Chuẩn bị: 2 · chọn nhóm =====================
@implementation MVPSPickGroupsVC
- (instancetype)init { if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) { _gap = 5; } return self; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"2 · Chọn nhóm";
    NSInteger g = [PSUD integerForKey:@"MVPSGap"]; if (g > 0) self.gap = g;
    NSArray *last = [PSUD arrayForKey:@"MVPSLastGroups"];
    self.sel = [NSMutableOrderedSet orderedSet];
    for (NSDictionary *x in PSGroups()) if (!last || [last containsObject:x[@"id"]]) [self.sel addObject:x[@"id"]];
    [self _next];
}
- (void)_next {
    UIBarButtonItem *b = [[UIBarButtonItem alloc] initWithTitle:[NSString stringWithFormat:@"Bắt đầu · %lu nhóm", (unsigned long)[self _selGroups].count] style:UIBarButtonItemStyleDone target:self action:@selector(_begin)];
    b.enabled = [self _selGroups].count > 0;
    self.navigationItem.rightBarButtonItem = b;
}
- (NSArray<NSString *> *)_selGroups { NSMutableArray *r = [NSMutableArray array]; for (NSDictionary *g in PSGroups()) if ([self.sel containsObject:g[@"id"]]) [r addObject:g[@"id"]]; return r; }
- (void)_begin {
    NSArray *gs = [self _selGroups];
    [PSUD setObject:gs forKey:@"MVPSLastGroups"]; [PSUD setInteger:self.gap forKey:@"MVPSGap"];
    NSArray *plan = [MVPostSession planForItems:self.items groups:gs];
    NSInteger gap = self.gap;
    [self.navigationController dismissViewControllerAnimated:YES completion:^{ [MVPostSession beginWithPlan:plan gap:gap]; }];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 3; }
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return s == 0 ? @"Nghỉ giữa 2 nhóm" : s == 1 ? @"Nhóm (chạm chọn · vuốt trái để sửa / xoá)" : @"CopyHTPN chia tin cho từng nhóm";
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    return s == 1 ? @"Thêm nhóm: trong Facebook mở nhóm › Chia sẻ › Sao chép liên kết, rồi bấm \"＋ Thêm nhóm từ link đã chép\"." : s == 2 ? @"Tin đã đăng ở nhóm trong 3 ngày qua sẽ được đổi sang tin khác." : nil;
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    if (s == 0) return 1;
    if (s == 1) return (NSInteger)PSGroups().count + 1;
    return (NSInteger)[MVPostSession planForItems:self.items groups:[self _selGroups]].count;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.textLabel.font = [UIFont systemFontOfSize:14.5]; c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    if (ip.section == 0) {
        UISegmentedControl *sg = [[UISegmentedControl alloc] initWithItems:@[ @"Không nghỉ", @"3 phút", @"5 phút", @"10 phút" ]];
        NSArray *v = @[ @0, @3, @5, @10 ];
        sg.selectedSegmentIndex = MAX(0, (NSInteger)[v indexOfObject:@(self.gap)]);
        [sg addTarget:self action:@selector(_gap:) forControlEvents:UIControlEventValueChanged];
        sg.frame = CGRectMake(16, 8, t.bounds.size.width - 64, 32);
        sg.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [c.contentView addSubview:sg];
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    if (ip.section == 1) {
        NSArray *gs = PSGroups();
        if ((NSUInteger)ip.row >= gs.count) { c.textLabel.text = @"＋ Thêm nhóm từ link đã chép"; c.textLabel.textColor = PSHex(0x4A9CFF); return c; }
        NSDictionary *g = gs[ip.row];
        c.textLabel.text = g[@"name"];
        NSMutableArray *d = [NSMutableArray array];
        if ([g[@"noPhone"] boolValue]) [d addObject:@"🚫 SĐT trên ảnh"];
        if ([g[@"noLogo"] boolValue]) [d addObject:@"🚫 logo"];
        NSUInteger recent = 0; for (NSNumber *x in [g[@"log"] allValues]) recent += NSDate.date.timeIntervalSince1970 - x.doubleValue < kPSRecent;
        if (recent) [d addObject:[NSString stringWithFormat:@"3 ngày qua đã đăng %lu tin", (unsigned long)recent]];
        if (![g[@"url"] length]) [d addObject:@"⚠️ chưa có link"];
        c.detailTextLabel.text = d.count ? [d componentsJoinedByString:@" · "] : @"không có luật riêng";
        c.accessoryType = [self.sel containsObject:g[@"id"]] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        return c;
    }
    NSDictionary *p = [MVPostSession planForItems:self.items groups:[self _selGroups]][ip.row];
    NSDictionary *g = nil; for (NSDictionary *x in PSGroups()) if ([x[@"id"] isEqualToString:p[@"g"]]) g = x;
    MVItem *it = [[MVStore shared] itemWithUID:p[@"t"]];
    c.textLabel.text = [@"👥 " stringByAppendingString:g[@"name"] ?: @""];
    c.detailTextLabel.text = [@"🏠 " stringByAppendingString:it ? PSItemTitle(it) : @""];
    c.detailTextLabel.textColor = PSHex(0x1D9E75);
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    return c;
}
- (void)_gap:(UISegmentedControl *)sg { self.gap = [@[ @0, @3, @5, @10 ][sg.selectedSegmentIndex] integerValue]; }
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (ip.section != 1) return;
    NSArray *gs = PSGroups();
    if ((NSUInteger)ip.row >= gs.count) { [self _editGroup:nil]; return; }
    NSString *gid = gs[ip.row][@"id"];
    if ([self.sel containsObject:gid]) [self.sel removeObject:gid]; else [self.sel addObject:gid];
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [t reloadSections:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(1, 2)] withRowAnimation:UITableViewRowAnimationNone];
    [self _next];
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)t trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    NSArray *gs = PSGroups();
    if (ip.section != 1 || (NSUInteger)ip.row >= gs.count) return nil;
    NSDictionary *g = gs[ip.row];
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Xoá" handler:^(id a, id v, void (^done)(BOOL)) {
        NSMutableArray *n = PSGroups(); NSMutableArray *keep = [NSMutableArray array];
        for (NSDictionary *x in n) if (![x[@"id"] isEqualToString:g[@"id"]]) [keep addObject:x];
        PSSaveGroups(keep); [self.sel removeObject:g[@"id"]];
        [t reloadData]; [self _next]; done(YES);
    }];
    UIContextualAction *ed = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Sửa" handler:^(id a, id v, void (^done)(BOOL)) { [self _editGroup:g]; done(YES); }];
    ed.backgroundColor = PSHex(0x4A9CFF);
    return [UISwipeActionsConfiguration configurationWithActions:@[ del, ed ]];
}
// thêm (g = nil: lấy link từ bộ nhớ tạm) / sửa nhóm: tên · link · luật
- (void)_editGroup:(NSDictionary *)g {
    NSString *url = g[@"url"];
    if (!g) {
        url = PSGroupURL(UIPasteboard.generalPasteboard.string);
        if (!url) {
            UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Chưa có link nhóm" message:@"Trong Facebook: mở nhóm › Chia sẻ › Sao chép liên kết, rồi bấm lại. Hoặc dán link vào ô dưới." preferredStyle:UIAlertControllerStyleAlert];
            [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = @"https://www.facebook.com/groups/…"; f.keyboardType = UIKeyboardTypeURL; }];
            [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
            __weak UIAlertController *wa = a;
            [a addAction:[UIAlertAction actionWithTitle:@"Tiếp" style:UIAlertActionStyleDefault handler:^(id x) {
                NSString *u = PSGroupURL(wa.textFields[0].text);
                if (u) [self _nameGroup:nil url:u]; else [MVToast showMessage:@"Link không phải nhóm Facebook"];
            }]];
            [self presentViewController:a animated:YES completion:nil];
            return;
        }
    }
    [self _nameGroup:g url:url];
}
- (void)_nameGroup:(NSDictionary *)g url:(NSString *)url {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:g ? @"Sửa nhóm" : @"Thêm nhóm" message:url preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = @"Tên nhóm (để nhớ)"; f.text = g[@"name"]; f.autocapitalizationType = UITextAutocapitalizationTypeSentences; }];
    __weak UIAlertController *wa = a;
    void (^save)(BOOL, BOOL) = ^(BOOL noPhone, BOOL noLogo) {
        NSString *name = [wa.textFields[0].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (!name.length) name = @"Nhóm";
        NSMutableArray *gs = PSGroups();
        NSMutableDictionary *m = nil; for (NSMutableDictionary *x in gs) if (g && [x[@"id"] isEqualToString:g[@"id"]]) m = x;
        if (!m) { m = [@{ @"id": NSUUID.UUID.UUIDString, @"log": [NSMutableDictionary dictionary] } mutableCopy]; [gs addObject:m]; [self.sel addObject:m[@"id"]]; }
        m[@"name"] = name; m[@"url"] = url ?: @""; m[@"noPhone"] = @(noPhone); m[@"noLogo"] = @(noLogo);
        PSSaveGroups(gs);
        [self.tableView reloadData]; [self _next];
    };
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu · nhóm không có luật riêng" style:UIAlertActionStyleDefault handler:^(id x) { save(NO, NO); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu · nhóm cấm SĐT trên ảnh" style:UIAlertActionStyleDefault handler:^(id x) { save(YES, NO); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu · nhóm cấm logo" style:UIAlertActionStyleDefault handler:^(id x) { save(NO, YES); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
@end
