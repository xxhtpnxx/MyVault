// 📣 Phiên đăng (trong app Facebook): chuẩn bị (chọn tin · chọn nhóm · nghỉ giữa nhóm) → thanh nổi dẫn từng nhóm.
// KHÔNG tự đăng: bạn mở nhóm, dán, xem lại và tự bấm Đăng; CopyHTPN chỉ chia tin, dán đúng tin, nhớ nhật ký nhóm.
#import "MVPostSession.h"
#import "MVStore.h"
#import "MVDockBar.h"
#import "MVToast.h"
#import "MVKhach.h"
#import "MVListingUI.h"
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
+ (NSArray *)planForItems:(NSArray<NSString *> *)uids groups:(NSArray<NSString *> *)gids;
+ (void)beginWithPlan:(NSArray *)plan gap:(NSInteger)gap;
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
    if ([self isRunning] && gPSWin.hidden) { [self _showBar]; [MVToast showMessage:@"📣 Tiếp tục phiên đăng đang dở · bấm Nhóm lần nữa để mở danh sách nhóm"]; return; }
    UIViewController *top = PSTopVC();
    if (!top) return;
    [[UIApplication sharedApplication] sendAction:@selector(resignFirstResponder) to:nil from:nil forEvent:nil];
    Class c = NSClassFromString(@"MVPSGroupsVC");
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


// ===================== 👥 Nhóm: thư mục nhóm (Văn Quán → link nhóm 1, 2…) =====================
static NSString *const kPSFolders = @"MVPSFolders";   // [{id, name}]
static NSMutableArray<NSMutableDictionary *> *PSFolders(void) {
    NSMutableArray *r = [NSMutableArray array];
    for (NSDictionary *f in [PSUD arrayForKey:kPSFolders] ?: @[]) if ([f isKindOfClass:NSDictionary.class]) [r addObject:[f mutableCopy]];
    // nhóm cũ chưa có thư mục → thư mục "Chung"
    NSMutableArray *gs = PSGroups(); BOOL mig = NO; NSString *common = nil;
    for (NSMutableDictionary *g in gs) if (![g[@"folder"] length]) {
        if (!common) { for (NSDictionary *f in r) if ([f[@"name"] isEqualToString:@"Chung"]) common = f[@"id"];
            if (!common) { common = NSUUID.UUID.UUIDString; [r addObject:[@{ @"id": common, @"name": @"Chung" } mutableCopy]]; } }
        g[@"folder"] = common; mig = YES;
    }
    if (mig) { PSSaveGroups(gs); [PSUD setObject:r forKey:kPSFolders]; }
    return r;
}
static void PSSaveFolders(NSArray *f) { [PSUD setObject:f forKey:kPSFolders]; }
static NSArray<NSDictionary *> *PSGroupsIn(NSString *fid) {
    NSMutableArray *r = [NSMutableArray array];
    for (NSDictionary *g in PSGroups()) if ([g[@"folder"] isEqualToString:fid]) [r addObject:g];
    return r;
}
static NSString *PSShortURL(NSString *u) {
    NSString *x = [u stringByReplacingOccurrencesOfString:@"https://" withString:@""];
    x = [x stringByReplacingOccurrencesOfString:@"www." withString:@""];
    return [x stringByReplacingOccurrencesOfString:@"m.facebook.com" withString:@"facebook.com"];
}
static void PSAsk(UIViewController *vc, NSString *title, NSString *msg, NSString *ph, NSString *text, void (^done)(NSString *)) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = ph; f.text = text; f.autocapitalizationType = UITextAutocapitalizationTypeSentences; f.clearButtonMode = UITextFieldViewModeWhileEditing; }];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *wa = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(id x) {
        NSString *t = [wa.textFields[0].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (t.length) done(t); }]];
    [vc presentViewController:a animated:YES completion:nil];
}


// ---- 🔎 Tự lấy tên nhóm · ảnh nhóm · link chuẩn · số thành viên (đọc phần xem trước của link như Messenger) ----
static NSString *PSAvatarDir(void) {
    NSString *d = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:@"MVPSAvatars"];
    [NSFileManager.defaultManager createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];
    return d;
}
static UIImage *PSAvatar(NSDictionary *g) {
    static NSCache *cache; if (!cache) cache = [NSCache new];
    NSString *f = g[@"avatar"]; if (![f length]) return nil;
    UIImage *im = [cache objectForKey:f];
    if (!im) { im = [UIImage imageWithContentsOfFile:[PSAvatarDir() stringByAppendingPathComponent:f]]; if (im) [cache setObject:im forKey:f]; }
    return im;
}
static NSString *PSHTMLDecode(NSString *s) {
    if (![s containsString:@"&"]) return s;
    NSMutableString *m = [s mutableCopy];
    NSDictionary *ent = @{ @"&amp;": @"&", @"&quot;": @"\"", @"&#039;": @"'", @"&#39;": @"'", @"&lt;": @"<", @"&gt;": @">", @"&nbsp;": @" " };
    for (NSString *k in ent) [m replaceOccurrencesOfString:k withString:ent[k] options:0 range:NSMakeRange(0, m.length)];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"&#(x?)([0-9a-fA-F]+);" options:0 error:nil];
    NSArray *ms = [re matchesInString:m options:0 range:NSMakeRange(0, m.length)];
    for (NSTextCheckingResult *r in ms.reverseObjectEnumerator) {
        BOOL hex = [r rangeAtIndex:1].length > 0;
        unsigned v = 0; NSString *num = [m substringWithRange:[r rangeAtIndex:2]];
        if (hex) [[NSScanner scannerWithString:num] scanHexInt:&v]; else v = (unsigned)num.integerValue;
        NSString *ch = v > 0xFFFF ? [[NSString alloc] initWithBytes:&v length:4 encoding:NSUTF32LittleEndianStringEncoding] : [NSString stringWithFormat:@"%C", (unichar)v];
        if (ch) [m replaceCharactersInRange:r.range withString:ch];
    }
    return m;
}
static NSString *PSMeta(NSString *html, NSString *prop) {
    for (NSString *pat in @[ [NSString stringWithFormat:@"<meta[^>]+(?:property|name)=\"%@\"[^>]+content=\"([^\"]*)\"", prop],
                             [NSString stringWithFormat:@"<meta[^>]+content=\"([^\"]*)\"[^>]+(?:property|name)=\"%@\"", prop] ]) {
        NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pat options:NSRegularExpressionCaseInsensitive error:nil];
        NSTextCheckingResult *r = [re firstMatchInString:html options:0 range:NSMakeRange(0, html.length)];
        if (r) return PSHTMLDecode([html substringWithRange:[r rangeAtIndex:1]]);
    }
    return nil;
}
// done(info) trên main: {name, url, members, avatar (tên file)} — thiếu gì thì không có khoá đó
static void PSFetchGroupInfo1(NSString *link, NSString *avatarID, void (^done)(NSDictionary *info));
static NSString *PSGroupKey(NSString *u);
// thử lần lượt: link gốc → www…/groups/<mã> → m.facebook…/groups/<mã>; gộp bản đủ nhất
static void PSFetchChain(NSMutableArray *tries, NSUInteger i, NSDictionary *best, NSString *avatarID, void (^done)(NSDictionary *info)) {
    if (i >= tries.count) { done(best ?: @{}); return; }
    NSString *link = tries[i];
    PSFetchGroupInfo1(link, avatarID, ^(NSDictionary *info) {
        NSMutableDictionary *m = [(best ?: @{}) mutableCopy];
        for (NSString *k in info) if (!m[k]) m[k] = info[k];
        if (i == 0) {
            NSString *key = PSGroupKey(m[@"url"] ?: link);
            if (key.length && ![key hasPrefix:@"share:"] && ![key containsString:@"http"]) {
                [tries addObject:[@"https://www.facebook.com/groups/" stringByAppendingString:key]];
                [tries addObject:[@"https://m.facebook.com/groups/" stringByAppendingString:key]];
            }
        }
        if (m[@"name"] && m[@"avatar"] && m[@"members"]) { done(m); return; }
        PSFetchChain(tries, i + 1, m, avatarID, done);
    });
}
static void PSFetchGroupInfo(NSString *link, NSString *avatarID, void (^done)(NSDictionary *info)) {
    PSFetchChain([NSMutableArray arrayWithObject:link], 0, nil, avatarID, done);
}
static void PSFetchGroupInfo1(NSString *link, NSString *avatarID, void (^done)(NSDictionary *info)) {
    NSURL *u = [NSURL URLWithString:link];
    if (!u) { done(@{}); return; }
    NSMutableURLRequest *rq = [NSMutableURLRequest requestWithURL:u cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:9];
    [rq setValue:@"facebookexternalhit/1.1 (+http://www.facebook.com/externalhit_uatext.php)" forHTTPHeaderField:@"User-Agent"];
    [rq setValue:@"vi-VN,vi;q=0.9" forHTTPHeaderField:@"Accept-Language"];
    [[NSURLSession.sharedSession dataTaskWithRequest:rq completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        NSString *html = d ? ([[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding]) : @"";
        NSMutableDictionary *info = [NSMutableDictionary dictionary];
        NSString *title = PSMeta(html, @"og:title");
        if (!title.length) {
            NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"<title[^>]*>([^<]+)</title>" options:NSRegularExpressionCaseInsensitive error:nil];
            NSTextCheckingResult *m = [re firstMatchInString:html options:0 range:NSMakeRange(0, html.length)];
            if (m) title = PSHTMLDecode([html substringWithRange:[m rangeAtIndex:1]]);
        }
        title = [[title stringByReplacingOccurrencesOfString:@" | Facebook" withString:@""] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (title.length && ![title.lowercaseString isEqualToString:@"facebook"] && ![title.lowercaseString containsString:@"log in"] && ![title.lowercaseString containsString:@"đăng nhập"]) info[@"name"] = title;
        NSString *canon = PSMeta(html, @"og:url");
        if ([canon.lowercaseString containsString:@"/groups/"]) info[@"url"] = canon;
        else if ([r.URL.absoluteString.lowercaseString containsString:@"/groups/"]) info[@"url"] = r.URL.absoluteString;
        NSString *desc = [NSString stringWithFormat:@"%@ %@", PSMeta(html, @"og:description") ?: @"", PSMeta(html, @"description") ?: @""];
        NSRegularExpression *mr = [NSRegularExpression regularExpressionWithPattern:@"([0-9][0-9.,]*\\s?[KkMm]?)\\s+(thành viên|members)" options:NSRegularExpressionCaseInsensitive error:nil];
        NSString *src = desc;
        NSTextCheckingResult *mm = [mr firstMatchInString:src options:0 range:NSMakeRange(0, src.length)];
        if (!mm && html.length) { src = html.length > 400000 ? [html substringToIndex:400000] : html; mm = [mr firstMatchInString:src options:0 range:NSMakeRange(0, src.length)]; }
        if (mm) {
            NSString *num = [[src substringWithRange:[mm rangeAtIndex:1]] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if (num.length && num.length < 14) info[@"members"] = [num stringByAppendingString:@" thành viên"];
        }
        NSString *img = PSMeta(html, @"og:image") ?: PSMeta(html, @"twitter:image");
        if ([img hasPrefix:@"//"]) img = [@"https:" stringByAppendingString:img];
        void (^finish)(void) = ^{ dispatch_async(dispatch_get_main_queue(), ^{ done(info); }); };
        if (!img.length) { finish(); return; }
        [[NSURLSession.sharedSession dataTaskWithURL:[NSURL URLWithString:img] completionHandler:^(NSData *id2, NSURLResponse *r2, NSError *e2) {
            UIImage *im = id2 ? [UIImage imageWithData:id2] : nil;
            if (im) {   // cắt vuông giữa ảnh bìa, 160px
                CGFloat S = 160, side = MIN(im.size.width, im.size.height);
                UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat]; f.scale = 1;
                UIImage *sq = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(S, S) format:f] imageWithActions:^(__unused id c) {
                    CGFloat k = S / side;
                    [im drawInRect:CGRectMake(-(im.size.width - side) / 2 * k, -(im.size.height - side) / 2 * k, im.size.width * k, im.size.height * k)];
                }];
                NSString *fn = [NSString stringWithFormat:@"%@-%ld.jpg", avatarID, (long)NSDate.date.timeIntervalSince1970];
                if ([UIImageJPEGRepresentation(sq, 0.85) writeToFile:[PSAvatarDir() stringByAppendingPathComponent:fn] atomically:YES]) info[@"avatar"] = fn;
            }
            finish();
        }] resume];
    }] resume];
}
static NSString *PSFold(NSString *s) {
    return [[s stringByFoldingWithOptions:NSDiacriticInsensitiveSearch | NSCaseInsensitiveSearch locale:[NSLocale localeWithLocaleIdentifier:@"vi_VN"]] stringByReplacingOccurrencesOfString:@"đ" withString:@"d"];
}
static NSString *PSGroupKey(NSString *u) {   // so trùng: phần sau /groups/ (hoặc /share/g/)
    NSRange r = [u.lowercaseString rangeOfString:@"/groups/"];
    if (r.location == NSNotFound) { NSRange r2 = [u.lowercaseString rangeOfString:@"/share/g/"];
        if (r2.location != NSNotFound) { NSString *k = [u substringFromIndex:NSMaxRange(r2)];
            return [@"share:" stringByAppendingString:[k componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/?#"]].firstObject ?: k]; } }
    NSString *k = r.location != NSNotFound ? [u.lowercaseString substringFromIndex:NSMaxRange(r)] : u.lowercaseString;
    return [[k componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/?#"]].firstObject ?: k copy];
}

@interface MVPSGroupsVC : UITableViewController
@property (nonatomic, copy) NSString *folderID;   // nil = danh sách thư mục
@end
@interface MVPSPickVC : UIViewController <UITableViewDataSource, UITableViewDelegate>
@property (nonatomic, copy) NSString *groupFolderID;
@end

@implementation MVPSGroupsVC
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (NSDictionary *)_folder { for (NSDictionary *f in PSFolders()) if ([f[@"id"] isEqualToString:self.folderID]) return f; return nil; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.rowHeight = 58;
    if (!self.folderID) self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Đóng" style:UIBarButtonItemStylePlain target:self action:@selector(_close)];
    [self _titles];
}
- (void)viewWillAppear:(BOOL)a {
    [super viewWillAppear:a]; [self _titles]; [self.tableView reloadData];
    if (self.folderID) {   // nhóm chưa có ảnh / số thành viên / tên là link → tự lấy (mỗi nhóm thử lại sau 6 giờ)
        NSTimeInterval now = NSDate.date.timeIntervalSince1970;
        NSMutableArray *need = [NSMutableArray array];
        NSMutableArray *all = PSGroups();
        for (NSMutableDictionary *g in all) if ([g[@"folder"] isEqualToString:self.folderID] && [g[@"url"] length]
            && (![g[@"avatar"] length] || ![g[@"members"] length] || [g[@"name"] hasPrefix:@"http"]) && now - [g[@"infoTry"] doubleValue] > 6 * 3600) {
            g[@"infoTry"] = @(now); [need addObject:g];
        }
        if (need.count) { PSSaveGroups(all); [self _refreshInfo:need quiet:YES]; }
    }
}
- (void)_titles {
    self.title = self.folderID ? [@"📁 " stringByAppendingString:[self _folder][@"name"] ?: @""] : @"👥 Nhóm";
    UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"plus.circle.fill"] style:UIBarButtonItemStylePlain target:self action:@selector(_addMenu:)];
    if (@available(iOS 14.0, *)) {
        __weak typeof(self) ws = self;
        NSMutableArray *k = [NSMutableArray arrayWithObject:[UIAction actionWithTitle:@"＋ Nhóm từ link đã chép" image:[UIImage systemImageNamed:@"link.badge.plus"] identifier:nil handler:^(id x) { [ws _addGroup]; }]];
        if (!self.folderID) [k addObject:[UIAction actionWithTitle:@"＋ Thư mục" image:[UIImage systemImageNamed:@"folder.badge.plus"] identifier:nil handler:^(id x) { [ws _addFolder]; }]];
        [k addObject:[UIAction actionWithTitle:self.folderID ? @"🔄 Cập nhật ảnh & tên cả thư mục" : @"🔄 Cập nhật ảnh & tên mọi nhóm" image:nil identifier:nil handler:^(id x) {
            typeof(self) s2 = ws; [s2 _refreshInfo:s2.folderID ? PSGroupsIn(s2.folderID) : PSGroups()]; }]];
        add = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"plus.circle.fill"] menu:[UIMenu menuWithTitle:@"" children:k]];
    }
    self.navigationItem.rightBarButtonItem = add;
}
- (void)_addMenu:(id)s { [self _addGroup]; }
- (void)_close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return self.folderID ? 2 : 1; }
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (!self.folderID) return @"Nhấn giữ thư mục để đổi tên / xoá. Thêm nhóm: trong Facebook mở nhóm › Chia sẻ › Sao chép liên kết, rồi bấm ＋.";
    return s == 1 ? @"Chạm nhóm: mở · chép link · sửa · chuyển thư mục · xoá." : nil;
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    if (!self.folderID) return (NSInteger)PSFolders().count;
    return s == 0 ? 1 : (NSInteger)PSGroupsIn(self.folderID).count;
}
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.textLabel.font = [UIFont systemFontOfSize:15]; c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    if (!self.folderID) {
        NSDictionary *f = PSFolders()[ip.row];
        c.imageView.image = [UIImage systemImageNamed:@"folder.fill"]; c.imageView.tintColor = PSHex(0x85B7EB);
        c.textLabel.text = f[@"name"];
        c.detailTextLabel.text = [NSString stringWithFormat:@"%lu nhóm", (unsigned long)PSGroupsIn(f[@"id"]).count];
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }
    if (ip.section == 0) {
        NSUInteger n = PSGroupsIn(self.folderID).count;
        c.textLabel.text = n ? [NSString stringWithFormat:@"📣 Đăng cả thư mục · %lu nhóm", (unsigned long)n] : @"📣 Đăng cả thư mục (chưa có nhóm)";
        c.textLabel.textColor = n ? PSHex(0xEF9F27) : UIColor.secondaryLabelColor;
        c.textLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        c.detailTextLabel.text = @"Chọn tin → mỗi nhóm 1 tin, thanh nổi dẫn từng nhóm";
        return c;
    }
    NSDictionary *g = PSGroupsIn(self.folderID)[ip.row];
    UIImage *av = PSAvatar(g);   // ảnh nhóm (bo góc), chưa có thì icon
    if (av) {
        CGFloat S = 42;
        c.imageView.image = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(S, S)] imageWithActions:^(__unused id x) {
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, S, S) cornerRadius:10] addClip]; [av drawInRect:CGRectMake(0, 0, S, S)]; }];
    } else { c.imageView.image = [UIImage systemImageNamed:@"person.3.fill"]; c.imageView.tintColor = PSHex(0x4A9CFF); }
    NSMutableString *n = [NSMutableString stringWithString:g[@"name"] ?: @"Nhóm"];
    if ([g[@"noPhone"] boolValue]) [n appendString:@"  🚫SĐT"];
    if ([g[@"noLogo"] boolValue]) [n appendString:@"  🚫logo"];
    c.textLabel.text = n;
    NSString *lk = [g[@"url"] length] ? [@"🔗 " stringByAppendingString:PSShortURL(g[@"url"])] : @"⚠️ chưa có link";
    c.detailTextLabel.text = [g[@"members"] length] ? [NSString stringWithFormat:@"👥 %@ · %@", g[@"members"], lk] : lk;
    UIButton *open = [UIButton buttonWithType:UIButtonTypeSystem];
    [open setTitle:@"Mở" forState:UIControlStateNormal];
    open.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    [open setTitleColor:PSHex(0x7CF2B0) forState:UIControlStateNormal];
    open.backgroundColor = [PSHex(0x1D9E75) colorWithAlphaComponent:0.2]; open.layer.cornerRadius = 8;
    open.frame = CGRectMake(0, 0, 52, 30); open.tag = ip.row;
    [open addTarget:self action:@selector(_openTap:) forControlEvents:UIControlEventTouchUpInside];
    c.accessoryView = open;
    return c;
}
- (void)_openTap:(UIButton *)b {
    NSArray *gs = PSGroupsIn(self.folderID);
    if ((NSUInteger)b.tag >= gs.count) return;
    [self _openGroup:gs[b.tag]];
}
- (void)_openGroup:(NSDictionary *)g {
    if (![g[@"url"] length]) { [MVToast showMessage:@"Nhóm chưa có link · chạm nhóm › Sửa"]; return; }
    [[UIImpactFeedbackGenerator new] impactOccurred];
    NSString *u = g[@"url"];
    [self dismissViewControllerAnimated:YES completion:^{ MVKhachOpenInMainFB(u); }];
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    if (!self.folderID) {
        MVPSGroupsVC *v = [MVPSGroupsVC new]; v.folderID = PSFolders()[ip.row][@"id"];
        [self.navigationController pushViewController:v animated:YES];
        return;
    }
    if (ip.section == 0) {
        if (!PSGroupsIn(self.folderID).count) { [self _addGroup]; return; }
        MVPSPickVC *p = [MVPSPickVC new]; p.groupFolderID = self.folderID;
        [self.navigationController pushViewController:p animated:YES];
        return;
    }
    NSDictionary *g = PSGroupsIn(self.folderID)[ip.row];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:g[@"name"] message:[g[@"url"] length] ? PSShortURL(g[@"url"]) : nil preferredStyle:UIAlertControllerStyleActionSheet];
    [a addAction:[UIAlertAction actionWithTitle:@"📱 Mở nhóm" style:UIAlertActionStyleDefault handler:^(id x) { [self _openGroup:g]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"📋 Chép link" style:UIAlertActionStyleDefault handler:^(id x) { UIPasteboard.generalPasteboard.string = g[@"url"] ?: @""; [MVToast showMessage:@"📋 Đã chép link nhóm"]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"🔄 Cập nhật ảnh & tên" style:UIAlertActionStyleDefault handler:^(id x) { [self _refreshInfo:@[ g ]]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"✏️ Sửa tên" style:UIAlertActionStyleDefault handler:^(id x) {
        PSAsk(self, @"Tên nhóm", nil, @"Tên nhóm", g[@"name"], ^(NSString *v) { [self _update:g[@"id"] key:@"name" value:v]; }); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"🔗 Sửa link" style:UIAlertActionStyleDefault handler:^(id x) {
        PSAsk(self, @"Link nhóm", nil, @"https://www.facebook.com/groups/…", g[@"url"], ^(NSString *v) {
            NSString *u = PSGroupURL(v); if (u) [self _update:g[@"id"] key:@"url" value:u]; else [MVToast showMessage:@"Link không phải nhóm Facebook"]; }); }]];
    [a addAction:[UIAlertAction actionWithTitle:[g[@"noPhone"] boolValue] ? @"✓ Nhóm cấm SĐT trên ảnh (bỏ)" : @"Nhóm cấm SĐT trên ảnh" style:UIAlertActionStyleDefault handler:^(id x) { [self _update:g[@"id"] key:@"noPhone" value:@(![g[@"noPhone"] boolValue])]; }]];
    [a addAction:[UIAlertAction actionWithTitle:[g[@"noLogo"] boolValue] ? @"✓ Nhóm cấm logo (bỏ)" : @"Nhóm cấm logo" style:UIAlertActionStyleDefault handler:^(id x) { [self _update:g[@"id"] key:@"noLogo" value:@(![g[@"noLogo"] boolValue])]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"📁 Chuyển sang thư mục khác" style:UIAlertActionStyleDefault handler:^(id x) { [self _pickFolder:^(NSString *fid) { [self _update:g[@"id"] key:@"folder" value:fid]; }]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"🗑 Xoá nhóm" style:UIAlertActionStyleDestructive handler:^(id x) {
        NSMutableArray *keep = [NSMutableArray array]; for (NSDictionary *y in PSGroups()) if (![y[@"id"] isEqualToString:g[@"id"]]) [keep addObject:y];
        PSSaveGroups(keep); [self.tableView reloadData]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    UITableViewCell *cell = [t cellForRowAtIndexPath:ip];
    a.popoverPresentationController.sourceView = cell ?: t; a.popoverPresentationController.sourceRect = cell.bounds;
    [self presentViewController:a animated:YES completion:nil];
}
- (void)_refreshInfo:(NSArray<NSDictionary *> *)gs { [self _refreshInfo:gs quiet:NO]; }
- (void)_refreshInfo:(NSArray<NSDictionary *> *)gs quiet:(BOOL)quiet {
    __block NSUInteger left = 0, ok = 0;
    for (NSDictionary *g in gs) if ([g[@"url"] length]) left++;
    if (!left) return;
    if (!quiet) [MVToast showMessage:[NSString stringWithFormat:@"🔄 Đang lấy ảnh & tên %lu nhóm…", (unsigned long)left]];
    for (NSDictionary *g in gs) if ([g[@"url"] length]) {
        NSString *gid = g[@"id"];
        PSFetchGroupInfo(g[@"url"], gid, ^(NSDictionary *info) {
            NSMutableArray *all = PSGroups();
            for (NSMutableDictionary *x in all) if ([x[@"id"] isEqualToString:gid]) {
                if (info[@"name"] && (!quiet || ![x[@"name"] length] || [x[@"name"] hasPrefix:@"http"] || [x[@"name"] isEqualToString:@"Nhóm"])) x[@"name"] = info[@"name"];
                if (info[@"members"]) x[@"members"] = info[@"members"];
                if (info[@"avatar"]) { if ([x[@"avatar"] length]) [NSFileManager.defaultManager removeItemAtPath:[PSAvatarDir() stringByAppendingPathComponent:x[@"avatar"]] error:nil]; x[@"avatar"] = info[@"avatar"]; }
                if (info.count) ok++;
            }
            PSSaveGroups(all); [self.tableView reloadData];
            if (--left == 0 && (!quiet || ok)) [MVToast showMessage:ok ? [NSString stringWithFormat:@"✅ Đã cập nhật ảnh & tên %lu nhóm", (unsigned long)ok] : @"⚠️ Không lấy được ảnh & tên (nhóm riêng tư / mạng)"];
        });
    }
}
- (void)_update:(NSString *)gid key:(NSString *)k value:(id)v {
    NSMutableArray *gs = PSGroups();
    for (NSMutableDictionary *g in gs) if ([g[@"id"] isEqualToString:gid]) g[k] = v;
    PSSaveGroups(gs); [self.tableView reloadData];
}
- (void)_pickFolder:(void (^)(NSString *fid))done {
    NSArray *fs = PSFolders();
    if (fs.count == 0) { PSAsk(self, @"Tạo thư mục nhóm", @"Vd: Văn Quán, Mỗ Lao…", @"Tên thư mục", nil, ^(NSString *n) {
        NSMutableArray *f = PSFolders(); NSString *fid = NSUUID.UUID.UUIDString; [f addObject:@{ @"id": fid, @"name": n }]; PSSaveFolders(f); done(fid); }); return; }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Vào thư mục nào?" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *f in fs) [a addAction:[UIAlertAction actionWithTitle:[@"📁 " stringByAppendingString:f[@"name"]] style:UIAlertActionStyleDefault handler:^(id x) { done(f[@"id"]); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"＋ Thư mục mới…" style:UIAlertActionStyleDefault handler:^(id x) {
        PSAsk(self, @"Thư mục mới", @"Vd: Văn Quán, Mỗ Lao…", @"Tên thư mục", nil, ^(NSString *n) {
            NSMutableArray *f = PSFolders(); NSString *fid = NSUUID.UUID.UUIDString; [f addObject:@{ @"id": fid, @"name": n }]; PSSaveFolders(f); done(fid); }); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = self.view; a.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2, 80, 1, 1);
    [self presentViewController:a animated:YES completion:nil];
}
- (void)_addFolder {
    PSAsk(self, @"Thư mục nhóm mới", @"Vd: Văn Quán, Mỗ Lao…", @"Tên thư mục", nil, ^(NSString *n) {
        NSMutableArray *f = PSFolders(); [f addObject:@{ @"id": NSUUID.UUID.UUIDString, @"name": n }]; PSSaveFolders(f); [self.tableView reloadData]; });
}
- (void)_addGroup {
    NSString *url = PSGroupURL(UIPasteboard.generalPasteboard.string);
    void (^withURL)(NSString *) = ^(NSString *u) {
        void (^save)(NSString *) = ^(NSString *fid) {
            NSString *gid = NSUUID.UUID.UUIDString;
            [MVToast showMessage:@"🔎 Đang lấy tên & ảnh nhóm…"];
            PSFetchGroupInfo(u, gid, ^(NSDictionary *info) {
                void (^store)(NSString *) = ^(NSString *name) {
                    NSMutableArray *gs = PSGroups();
                    NSMutableDictionary *g = [@{ @"id": gid, @"name": name, @"url": info[@"url"] ?: u, @"folder": fid, @"noPhone": @NO, @"noLogo": @NO, @"log": @{} } mutableCopy];
                    if (info[@"members"]) g[@"members"] = info[@"members"];
                    if (info[@"avatar"]) g[@"avatar"] = info[@"avatar"];
                    [gs addObject:g]; PSSaveGroups(gs); [self.tableView reloadData];
                    [MVToast showMessage:@"✅ Đã lưu nhóm · chạm nhóm để đặt luật (cấm SĐT / logo)"];
                };
                if (info[@"name"]) store(info[@"name"]);
                else PSAsk(self, @"Tên nhóm", @"Không tự lấy được tên · gõ tên để nhớ", @"Tên nhóm", nil, store);
            });
        };
        if (self.folderID) save(self.folderID); else [self _pickFolder:save];
    };
    if (url) { withURL(url); return; }
    PSAsk(self, @"Chưa có link nhóm", @"Trong Facebook: mở nhóm › Chia sẻ › Sao chép liên kết, rồi bấm lại. Hoặc dán link vào đây.", @"https://www.facebook.com/groups/…", nil, ^(NSString *v) {
        NSString *u = PSGroupURL(v); if (u) withURL(u); else [MVToast showMessage:@"Link không phải nhóm Facebook"]; });
}
// nhấn giữ thư mục: đổi tên / xoá
- (UIContextMenuConfiguration *)tableView:(UITableView *)t contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)ip point:(CGPoint)pt {
    if (self.folderID) return nil;
    NSDictionary *f = PSFolders()[ip.row];
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray *s) {
        UIAction *rn = [UIAction actionWithTitle:@"Đổi tên" image:[UIImage systemImageNamed:@"pencil"] identifier:nil handler:^(id x) {
            PSAsk(self, @"Đổi tên thư mục", nil, @"Tên thư mục", f[@"name"], ^(NSString *n) {
                NSMutableArray *fs = PSFolders(); for (NSMutableDictionary *y in fs) if ([y[@"id"] isEqualToString:f[@"id"]]) y[@"name"] = n; PSSaveFolders(fs); [self.tableView reloadData]; }); }];
        UIAction *del = [UIAction actionWithTitle:@"Xoá thư mục (xoá cả nhóm trong đó)" image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(id x) {
            NSMutableArray *fs = [NSMutableArray array]; for (NSDictionary *y in PSFolders()) if (![y[@"id"] isEqualToString:f[@"id"]]) [fs addObject:y];
            NSMutableArray *gs = [NSMutableArray array]; for (NSDictionary *y in PSGroups()) if (![y[@"folder"] isEqualToString:f[@"id"]]) [gs addObject:y];
            PSSaveFolders(fs); PSSaveGroups(gs); [self.tableView reloadData]; }];
        del.attributes = UIMenuElementAttributesDestructive;
        return [UIMenu menuWithTitle:f[@"name"] children:@[ rn, del ]];
    }];
}
@end

// ===================== 📣 Chọn tin (giống khung T.mục NC/CC) =====================
static NSArray<MVItem *> *PSListings(NSString *fid) {
    NSMutableArray *r = [NSMutableArray array];
    for (MVItem *it in [MVStore shared].items) if ([it.folderID isEqualToString:fid] && it.text.length && it.imageCount) [r addObject:it];
    return r;
}
@implementation MVPSPickVC {
    UITableView *_tv; UIView *_grid; UIButton *_go; UILabel *_name, *_count; UISegmentedControl *_gapSeg;
    NSArray<MVFolder *> *_folders; NSString *_cur; NSMutableOrderedSet<NSString *> *_sel; NSArray<MVItem *> *_items;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = PSHex(0x151517);
    NSString *gname = @""; for (NSDictionary *f in PSFolders()) if ([f[@"id"] isEqualToString:self.groupFolderID]) gname = f[@"name"];
    self.title = [@"📣 Đăng · " stringByAppendingString:gname];
    _sel = [NSMutableOrderedSet orderedSet];
    NSMutableArray *fs = [NSMutableArray array];
    for (MVFolder *f in [MVStore shared].folders) if (!f.locked && PSListings(f.uid).count) [fs addObject:f];
    _folders = fs;
    NSString *last = [PSUD stringForKey:@"MVPSLastItemFolder"];
    for (MVFolder *f in fs) if ([f.uid isEqualToString:last]) _cur = f.uid;
    if (!_cur) _cur = ((MVFolder *)fs.firstObject).uid;
    _tv = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    _tv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _tv.backgroundColor = UIColor.clearColor; _tv.dataSource = self; _tv.delegate = self;
    _tv.separatorColor = PSHex(0x2a2a2e); _tv.rowHeight = 92;
    _tv.contentInset = UIEdgeInsetsMake(0, 0, 70, 0);
    [self.view addSubview:_tv];
    _go = [UIButton buttonWithType:UIButtonTypeSystem];
    _go.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    _go.layer.cornerRadius = 12;
    [_go addTarget:self action:@selector(_begin) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:_go];
    [self _build];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat W = self.view.bounds.size.width, b = self.view.safeAreaInsets.bottom;
    _go.frame = CGRectMake(12, self.view.bounds.size.height - b - 54, W - 24, 46);
    if (fabs(_tv.tableHeaderView.bounds.size.width - W) > 1) [self _build];
}
- (NSString *)_folderName:(NSString *)fid { for (MVFolder *f in _folders) if ([f.uid isEqualToString:fid]) return f.name; return @""; }
// đầu bảng giống T.mục: khung tên · nghỉ giữa nhóm + Chọn hết · lưới thư mục
- (void)_build {
    CGFloat W = self.view.bounds.size.width ?: UIScreen.mainScreen.bounds.size.width;
    _items = _cur ? PSListings(_cur) : @[];
    UIView *hd = [[UIView alloc] initWithFrame:CGRectMake(0, 0, W, 10)];
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(10, 8, W - 20, 34)];
    box.backgroundColor = PSHex(0x232327); box.layer.cornerRadius = 9;
    UILabel *bd = [UILabel new]; bd.text = @" 📣 Đăng "; bd.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightSemibold];
    bd.textColor = PSHex(0xEF9F27); bd.backgroundColor = [PSHex(0xEF9F27) colorWithAlphaComponent:0.14]; bd.layer.cornerRadius = 4; bd.clipsToBounds = YES;
    [bd sizeToFit]; bd.frame = CGRectMake(8, 8, bd.bounds.size.width + 2, 18);
    _count = [UILabel new]; _count.font = [UIFont systemFontOfSize:11.5]; _count.textColor = PSHex(0x8e8e93);
    _count.text = [NSString stringWithFormat:@"%lu tin", (unsigned long)_items.count]; [_count sizeToFit];
    _count.frame = CGRectMake(box.bounds.size.width - _count.bounds.size.width - 10, 0, _count.bounds.size.width, 34);
    _name = [UILabel new]; _name.text = [self _folderName:_cur]; _name.textColor = UIColor.whiteColor;
    _name.font = [UIFont systemFontOfSize:14.5 weight:UIFontWeightSemibold]; _name.adjustsFontSizeToFitWidth = YES; _name.minimumScaleFactor = 0.72;
    CGFloat nx = CGRectGetMaxX(bd.frame) + 8; _name.frame = CGRectMake(nx, 0, CGRectGetMinX(_count.frame) - nx - 8, 34);
    for (UIView *v in @[ bd, _name, _count ]) [box addSubview:v];
    [hd addSubview:box];
    CGFloat y = 48;
    // nghỉ giữa nhóm + chọn hết
    NSInteger gap = [PSUD objectForKey:@"MVPSGap"] ? [PSUD integerForKey:@"MVPSGap"] : 5;
    _gapSeg = [[UISegmentedControl alloc] initWithItems:@[ @"Không nghỉ", @"3′", @"5′", @"10′" ]];
    NSUInteger gi = [@[ @0, @3, @5, @10 ] indexOfObject:@(gap)];
    _gapSeg.selectedSegmentIndex = gi == NSNotFound ? 2 : (NSInteger)gi;
    _gapSeg.frame = CGRectMake(10, y, W - 20 - 118, 30);
    [_gapSeg addTarget:self action:@selector(_gapChanged) forControlEvents:UIControlEventValueChanged];
    [hd addSubview:_gapSeg];
    UIButton *all = [UIButton buttonWithType:UIButtonTypeSystem];
    [all setTitle:@"☑ Chọn hết" forState:UIControlStateNormal];
    all.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
    [all setTitleColor:PSHex(0xcfcfd4) forState:UIControlStateNormal];
    all.backgroundColor = PSHex(0x2c2c2e); all.layer.cornerRadius = 7;
    all.frame = CGRectMake(W - 10 - 110, y, 110, 30);
    [all addTarget:self action:@selector(_all) forControlEvents:UIControlEventTouchUpInside];
    [hd addSubview:all];
    y += 36;
    UILabel *inf = [[UILabel alloc] initWithFrame:CGRectMake(10, y, W - 20, 30)];
    inf.text = [NSString stringWithFormat:@"  👥 %lu nhóm · mỗi nhóm 1 tin, không lặp tin vừa đăng ở nhóm", (unsigned long)PSGroupsIn(self.groupFolderID).count];
    inf.font = [UIFont systemFontOfSize:11.5]; inf.textColor = PSHex(0x85B7EB); inf.backgroundColor = PSHex(0x1c2a3d);
    inf.layer.cornerRadius = 8; inf.clipsToBounds = YES; inf.adjustsFontSizeToFitWidth = YES; inf.minimumScaleFactor = 0.8;
    [hd addSubview:inf];
    y += 36;
    // lưới thư mục 4 cột
    CGFloat g = 4, cw = floor((W - 20 - g * 3) / 4), ch = 24;
    for (NSUInteger i = 0; i < _folders.count; i++) {
        MVFolder *f = _folders[i];
        NSUInteger n = 0; for (MVItem *it in PSListings(f.uid)) n += [_sel containsObject:it.uid];
        BOOL on = [f.uid isEqualToString:_cur];
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        NSMutableAttributedString *t = [[NSMutableAttributedString alloc] initWithString:[NSString stringWithFormat:@"%@%@", on ? @"✓ " : @"", f.name]
            attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold], NSForegroundColorAttributeName: on ? PSHex(0x7CF2B0) : UIColor.whiteColor }];
        [t appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@" %lu", (unsigned long)PSListings(f.uid).count] attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:10], NSForegroundColorAttributeName: PSHex(0x777777) }]];
        if (n) [t appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@" ·%lu", (unsigned long)n] attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:10.5 weight:UIFontWeightBold], NSForegroundColorAttributeName: PSHex(0xEF9F27) }]];
        [b setAttributedTitle:t forState:UIControlStateNormal];
        b.titleLabel.adjustsFontSizeToFitWidth = YES; b.titleLabel.minimumScaleFactor = 0.6; b.titleLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
        b.backgroundColor = on ? [PSHex(0x7CF2B0) colorWithAlphaComponent:0.08] : PSHex(0x232327);
        b.layer.cornerRadius = 5; b.layer.borderWidth = on ? 1 : 0; b.layer.borderColor = [PSHex(0x7CF2B0) colorWithAlphaComponent:0.35].CGColor;
        b.frame = CGRectMake(10 + (i % 4) * (cw + g), y + (i / 4) * (ch + g), cw, ch);
        b.tag = (NSInteger)i;
        [b addTarget:self action:@selector(_folderTap:) forControlEvents:UIControlEventTouchUpInside];
        [hd addSubview:b];
    }
    y += ((_folders.count + 3) / 4) * (ch + g) + 6;
    hd.frame = CGRectMake(0, 0, W, y);
    _tv.tableHeaderView = hd;
    [_tv reloadData];
    [self _refreshGo];
    MVListingThumbPrefetch(_items);
}
- (void)_gapChanged { [PSUD setInteger:[@[ @0, @3, @5, @10 ][_gapSeg.selectedSegmentIndex] integerValue] forKey:@"MVPSGap"]; }
- (void)_folderTap:(UIButton *)b { _cur = _folders[b.tag].uid; [PSUD setObject:_cur forKey:@"MVPSLastItemFolder"]; [[UISelectionFeedbackGenerator new] selectionChanged]; [self _build]; [_tv setContentOffset:CGPointZero animated:NO]; }
- (void)_all { for (MVItem *it in _items) [_sel addObject:it.uid]; [[UISelectionFeedbackGenerator new] selectionChanged]; [self _build]; }
- (void)_refreshGo {
    NSUInteger ng = PSGroupsIn(self.groupFolderID).count;
    BOOL ok = _sel.count > 0 && ng > 0;
    [_go setTitle:ok ? [NSString stringWithFormat:@"📣 Bắt đầu · %lu tin → %lu nhóm", (unsigned long)_sel.count, (unsigned long)ng] : @"Chọn tin để đăng" forState:UIControlStateNormal];
    [_go setTitleColor:ok ? UIColor.whiteColor : PSHex(0x777777) forState:UIControlStateNormal];
    _go.backgroundColor = ok ? PSHex(0x4A9CFF) : PSHex(0x2c2c2e);
    _go.enabled = ok;
}
- (void)_begin {
    NSMutableArray *gids = [NSMutableArray array]; for (NSDictionary *g in PSGroupsIn(self.groupFolderID)) [gids addObject:g[@"id"]];
    NSArray *plan = [MVPostSession planForItems:_sel.array groups:gids];
    NSInteger gap = [@[ @0, @3, @5, @10 ][_gapSeg.selectedSegmentIndex] integerValue];
    [PSUD setInteger:gap forKey:@"MVPSGap"];
    [self.navigationController dismissViewControllerAnimated:YES completion:^{ [MVPostSession beginWithPlan:plan gap:gap]; }];
}
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return (NSInteger)_items.count; }
- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [t dequeueReusableCellWithIdentifier:@"ps"];
    if (!c) {
        c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"ps"];
        c.backgroundColor = UIColor.clearColor; c.selectionStyle = UITableViewCellSelectionStyleNone;
        UILabel *ck = [[UILabel alloc] initWithFrame:CGRectMake(10, 35, 22, 22)]; ck.tag = 1;
        ck.layer.cornerRadius = 6; ck.layer.borderWidth = 1.5; ck.clipsToBounds = YES; ck.textAlignment = NSTextAlignmentCenter;
        ck.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold]; ck.textColor = UIColor.whiteColor;
        UIImageView *th = [[UIImageView alloc] initWithFrame:CGRectMake(40, 10, 72, 72)]; th.tag = 2;
        th.contentMode = UIViewContentModeScaleAspectFill; th.clipsToBounds = YES; th.layer.cornerRadius = 9; th.backgroundColor = PSHex(0x2a2a2e);
        UILabel *pc = [UILabel new]; pc.tag = 6; pc.font = [UIFont systemFontOfSize:9.5 weight:UIFontWeightSemibold]; pc.textColor = UIColor.whiteColor;
        pc.backgroundColor = [UIColor colorWithWhite:0 alpha:0.6]; pc.layer.cornerRadius = 4; pc.clipsToBounds = YES; pc.textAlignment = NSTextAlignmentCenter;
        [th addSubview:pc];
        UILabel *tt = [UILabel new]; tt.tag = 3; tt.numberOfLines = 2; tt.font = [UIFont systemFontOfSize:13.5]; tt.textColor = UIColor.whiteColor;
        MVListingChips *chips = [MVListingChips new]; chips.tag = 4;
        UILabel *stt = [UILabel new]; stt.tag = 5;
        for (UIView *v in @[ ck, th, tt, chips, stt ]) [c.contentView addSubview:v];
    }
    MVItem *it = _items[ip.row];
    BOOL on = [_sel containsObject:it.uid];
    CGFloat W = t.bounds.size.width, x = 122;
    UILabel *ck = [c.contentView viewWithTag:1];
    ck.text = on ? @"✓" : @""; ck.backgroundColor = on ? PSHex(0x1D9E75) : UIColor.clearColor;
    ck.layer.borderColor = (on ? PSHex(0x1D9E75) : PSHex(0x555555)).CGColor;
    c.backgroundColor = on ? [PSHex(0x1D9E75) colorWithAlphaComponent:0.08] : UIColor.clearColor;
    UIImageView *th = [c.contentView viewWithTag:2];
    th.image = MVListingThumbCached(it);
    if (!th.image) {
        NSString *u = it.uid; __weak UIImageView *wth = th;
        objc_setAssociatedObject(th, "uid", u, OBJC_ASSOCIATION_COPY_NONATOMIC);
        MVListingThumbLoad(it, ^(UIImage *img) { UIImageView *v = wth; if ([objc_getAssociatedObject(v, "uid") isEqualToString:u]) v.image = img; });
    } else objc_setAssociatedObject(th, "uid", it.uid, OBJC_ASSOCIATION_COPY_NONATOMIC);
    UILabel *pc = [th viewWithTag:6];
    pc.text = [NSString stringWithFormat:@" %lu ảnh ", (unsigned long)it.imageCount]; [pc sizeToFit];
    pc.frame = CGRectMake(72 - pc.bounds.size.width - 3, 72 - 16 - 3, pc.bounds.size.width, 16);
    UILabel *tt = [c.contentView viewWithTag:3];
    NSString *first = [[it.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsSeparatedByString:@"\n"].firstObject ?: @"";
    tt.text = it.title.length ? it.title : MVListingCleanTitle(first);
    tt.frame = CGRectMake(x, 8, W - x - 12, 36);
    MVListingChips *chips = [c.contentView viewWithTag:4];
    [chips showItem:it]; chips.frame = CGRectMake(x, 46, W - x - 12, 18);
    UILabel *stt = [c.contentView viewWithTag:5];
    stt.attributedText = MVListingStatus(it.postLog.lastObject, it.postLog.count, nil);
    stt.frame = CGRectMake(x, 66, W - x - 12, 16);
    return c;
}
- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    NSString *u = _items[ip.row].uid;
    if ([_sel containsObject:u]) [_sel removeObject:u]; else [_sel addObject:u];
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [t reloadRowsAtIndexPaths:@[ ip ] withRowAnimation:UITableViewRowAnimationNone];
    [self _refreshGo];
    // cập nhật số đã chọn trên ô thư mục (không dựng lại cả đầu bảng cho mượt)
    for (UIView *v in _tv.tableHeaderView.subviews) if ([v isKindOfClass:UIButton.class] && v.tag >= 0 && (NSUInteger)v.tag < _folders.count && [_folders[v.tag].uid isEqualToString:_cur]) {
        CGPoint off = _tv.contentOffset; [self _build]; _tv.contentOffset = off; break;
    }
}
@end

// ===================== 👥 Chép link nhóm trong Facebook → bảng nhỏ "lưu vào thư mục nào?" =====================
// ---- 📸 Đọc ngay trên màn hình nhóm đang mở: tên nhóm · "142,9K thành viên" · ảnh bìa (chụp phần phía trên tên) ----
static void PSCollectTexts(UIView *v, UIWindow *w, NSMutableArray *out, int depth) {
    if (depth > 60 || v.hidden || v.alpha < 0.05) return;
    NSString *t = nil;
    if ([v isKindOfClass:UILabel.class]) t = ((UILabel *)v).text;
    if (!t.length) t = v.accessibilityLabel;
    if (t.length && t.length < 160) {
        CGRect f = [v convertRect:v.bounds toView:w];
        if (f.size.width > 20 && f.size.height > 8 && CGRectIntersectsRect(f, w.bounds)) [out addObject:@{ @"t": t, @"f": [NSValue valueWithCGRect:f] }];
    }
    for (id e in v.accessibilityElements ?: @[]) if ([e isKindOfClass:UIAccessibilityElement.class]) {
        UIAccessibilityElement *ae = e; NSString *at = ae.accessibilityLabel;
        if (at.length && at.length < 160) [out addObject:@{ @"t": at, @"f": [NSValue valueWithCGRect:[w convertRect:ae.accessibilityFrame fromWindow:nil]] }];
    }
    for (UIView *c in v.subviews) PSCollectTexts(c, w, out, depth + 1);
}
static NSDictionary *PSScreenGroupInfo(void) {
    UIWindow *w = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) if ([sc isKindOfClass:UIWindowScene.class])
        for (UIWindow *x in ((UIWindowScene *)sc).windows) if (x.isKeyWindow && ![x isKindOfClass:MVPSPassWindow.class]) w = x;
    if (!w) return @{};
    NSMutableArray *ts = [NSMutableArray array];
    PSCollectTexts(w, w, ts, 0);
    NSRegularExpression *mr = [NSRegularExpression regularExpressionWithPattern:@"([0-9][0-9.,]*\\s?[KkMmNn]?)\\s*(thành viên|members)" options:NSRegularExpressionCaseInsensitive error:nil];
    NSDictionary *mem = nil; NSString *members = nil;
    for (NSDictionary *d in ts) {   // dòng "Công khai · 142,9K thành viên" ở nửa trên màn hình
        CGRect f = [d[@"f"] CGRectValue];
        if (f.origin.y > w.bounds.size.height * 0.7) continue;
        NSTextCheckingResult *m = [mr firstMatchInString:d[@"t"] options:0 range:NSMakeRange(0, [d[@"t"] length])];
        if (m && (!mem || f.origin.y < [mem[@"f"] CGRectValue].origin.y)) { mem = d; members = [[[d[@"t"] substringWithRange:[m rangeAtIndex:1]] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] stringByAppendingString:@" thành viên"]; }
    }
    if (!mem) return @{};
    CGRect mf = [mem[@"f"] CGRectValue];
    NSDictionary *nameD = nil;   // tên nhóm: dòng ngay phía trên, gần nhất
    for (NSDictionary *d in ts) {
        CGRect f = [d[@"f"] CGRectValue];
        if (CGRectGetMaxY(f) > mf.origin.y + 4 || mf.origin.y - CGRectGetMaxY(f) > 90 || [d[@"t"] isEqualToString:mem[@"t"]]) continue;
        if ([mr firstMatchInString:d[@"t"] options:0 range:NSMakeRange(0, [d[@"t"] length])]) continue;
        if (!nameD || CGRectGetMaxY(f) > CGRectGetMaxY([nameD[@"f"] CGRectValue]) ||
            (fabs(CGRectGetMaxY(f) - CGRectGetMaxY([nameD[@"f"] CGRectValue])) < 4 && f.size.height > [nameD[@"f"] CGRectValue].size.height)) nameD = d;
    }
    NSMutableDictionary *r = [NSMutableDictionary dictionaryWithObject:members forKey:@"members"];
    NSString *name = [nameD[@"t"] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" ›>\n"]];
    if (name.length > 2 && ![name.lowercaseString hasPrefix:@"công khai"] && ![name.lowercaseString hasPrefix:@"nhóm"]) r[@"name"] = name;
    // ảnh bìa: phần màn hình phía trên tên nhóm (bỏ thanh trạng thái), cắt vuông giữa
    CGFloat top = w.safeAreaInsets.top, bottom = (nameD ? [nameD[@"f"] CGRectValue].origin.y : mf.origin.y - 40) - 8;
    if (bottom - top > 60) {
        UIGraphicsImageRendererFormat *fm = [UIGraphicsImageRendererFormat preferredFormat];
        UIImage *shot = [[[UIGraphicsImageRenderer alloc] initWithBounds:w.bounds format:fm] imageWithActions:^(__unused id c) { [w drawViewHierarchyInRect:w.bounds afterScreenUpdates:NO]; }];
        CGFloat H = bottom - top, side = MIN(H, w.bounds.size.width);
        CGRect crop = CGRectMake((w.bounds.size.width - side) / 2, top + (H - side) / 2, side, side);
        CGFloat S = 160;
        UIGraphicsImageRendererFormat *f1 = [UIGraphicsImageRendererFormat preferredFormat]; f1.scale = 1;
        r[@"image"] = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(S, S) format:f1] imageWithActions:^(__unused id c) {
            CGFloat k = S / side; [shot drawInRect:CGRectMake(-crop.origin.x * k, -crop.origin.y * k, w.bounds.size.width * k, w.bounds.size.height * k)]; }];
    }
    return r;
}
static NSString *PSSaveAvatarImage(UIImage *im, NSString *gid) {
    if (!im) return nil;
    NSString *fn = [NSString stringWithFormat:@"%@-%ld.jpg", gid, (long)NSDate.date.timeIntervalSince1970];
    return [UIImageJPEGRepresentation(im, 0.85) writeToFile:[PSAvatarDir() stringByAppendingPathComponent:fn] atomically:YES] ? fn : nil;
}

@interface MVPSCopyWatch : NSObject
@end
static MVPSPassWindow *gCWWin;
static NSInteger gCWCount = -1;
static NSString *gCWLastKey;
static NSDictionary *gCWScreen;   // thông tin đọc trên màn hình lúc chép link
@implementation MVPSCopyWatch
+ (void)load {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.facebook.Facebook"]) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
        [nc addObserverForName:UIPasteboardChangedNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { [MVPSCopyWatch _check]; }];
        [nc addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { [MVPSCopyWatch _check]; }];
        gCWCount = UIPasteboard.generalPasteboard.changeCount;   // bộ nhớ tạm lúc mở app: không hỏi
    });
}
+ (void)_check {
    UIPasteboard *pb = UIPasteboard.generalPasteboard;
    if (pb.changeCount == gCWCount) return;
    gCWCount = pb.changeCount;
    if (!pb.hasStrings && !pb.hasURLs) return;
    NSString *u = PSGroupURL(pb.string ?: pb.URL.absoluteString);
    if (!u) return;
    NSString *key = PSGroupKey(u);
    if ([key isEqualToString:gCWLastKey]) return;
    gCWLastKey = key;
    NSDictionary *old = nil;
    for (NSDictionary *g in PSGroups()) if ([g[@"url"] length] && [PSGroupKey(g[@"url"]) isEqualToString:key]) old = g;
    // chờ bảng Chia sẻ của FB đóng rồi đọc tên · số thành viên · ảnh bìa ngay trên màn hình nhóm
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        gCWScreen = PSScreenGroupInfo();
        [self _showFor:u existing:old];
    });
}
+ (void)_close { [UIView animateWithDuration:0.2 animations:^{ gCWWin.alpha = 0; } completion:^(BOOL f) { gCWWin.hidden = YES; gCWWin = nil; }]; }
+ (void)_showFor:(NSString *)u existing:(NSDictionary *)old {
    UIWindowScene *scene = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes)
        if ([sc isKindOfClass:UIWindowScene.class] && sc.activationState == UISceneActivationStateForegroundActive) { scene = (UIWindowScene *)sc; break; }
    if (!scene) return;
    [gCWWin setHidden:YES];
    gCWWin = [[MVPSPassWindow alloc] initWithWindowScene:scene];
    gCWWin.frame = scene.coordinateSpace.bounds; gCWWin.windowLevel = UIWindowLevelAlert - 1; gCWWin.backgroundColor = UIColor.clearColor;
    UIViewController *root = [UIViewController new]; root.view.backgroundColor = UIColor.clearColor; gCWWin.rootViewController = root;
    CGFloat W = gCWWin.bounds.size.width, top = MAX(gCWWin.safeAreaInsets.top, 44);
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(8, top + 4, W - 16, 96)];
    card.backgroundColor = [PSHex(0x2c2c2e) colorWithAlphaComponent:0.98]; card.layer.cornerRadius = 14;
    card.layer.borderWidth = 1; card.layer.borderColor = PSHex(0x444444).CGColor;
    card.layer.shadowColor = UIColor.blackColor.CGColor; card.layer.shadowOpacity = 0.45; card.layer.shadowRadius = 12; card.layer.shadowOffset = CGSizeMake(0, 6);
    card.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [root.view addSubview:card]; gCWWin.card = card;
    CGFloat cw = card.bounds.size.width;
    UILabel *hd = [[UILabel alloc] initWithFrame:CGRectMake(12, 8, cw - 24, 16)];
    hd.text = @"👥 Vừa chép link nhóm · đang lấy thông tin…"; hd.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold]; hd.textColor = PSHex(0xFAC775);
    UIImageView *av = [[UIImageView alloc] initWithFrame:CGRectMake(12, 30, 52, 52)];
    av.layer.cornerRadius = 11; av.clipsToBounds = YES; av.backgroundColor = PSHex(0x3a3a3e); av.contentMode = UIViewContentModeScaleAspectFill;
    UILabel *nm = [[UILabel alloc] initWithFrame:CGRectMake(74, 30, cw - 86, 20)];
    nm.text = @"…"; nm.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold]; nm.textColor = UIColor.whiteColor;
    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(74, 52, cw - 86, 30)];
    sub.numberOfLines = 2; sub.font = [UIFont systemFontOfSize:11]; sub.textColor = PSHex(0x8e8e93); sub.text = [@"🔗 " stringByAppendingString:PSShortURL(u)];
    for (UIView *v in @[ hd, av, nm, sub ]) [card addSubview:v];
    gCWWin.alpha = 0; gCWWin.hidden = NO;
    [UIView animateWithDuration:0.2 animations:^{ gCWWin.alpha = 1; }];
    NSString *gid = old[@"id"] ?: NSUUID.UUID.UUIDString;
    NSString *oldFolder = old[@"folder"];
    NSDictionary *scr = gCWScreen ?: @{}; gCWScreen = nil;
    if (scr[@"image"]) av.image = scr[@"image"];
    if (scr[@"name"]) nm.text = scr[@"name"];
    if (old) {
        hd.text = @"👥 Nhóm đã lưu · đang cập nhật ảnh & tên…";
        nm.text = [old[@"name"] hasPrefix:@"http"] ? @"…" : old[@"name"];
        UIImage *oi = PSAvatar(old); if (oi) av.image = oi;
    }
    __weak UIView *wc = card;
    PSFetchGroupInfo(u, gid, ^(NSDictionary *info0) {
        UIView *c = wc; if (!c) return;
        NSMutableDictionary *info = [info0 mutableCopy];   // màn hình đúng nhất: ưu tiên tên / số thành viên / ảnh đọc trên màn hình
        if (scr[@"name"]) info[@"name"] = scr[@"name"];
        if (scr[@"members"]) info[@"members"] = scr[@"members"];
        if (scr[@"image"]) { NSString *fn = PSSaveAvatarImage(scr[@"image"], gid);
            if (fn) { if (info[@"avatar"]) [NSFileManager.defaultManager removeItemAtPath:[PSAvatarDir() stringByAppendingPathComponent:info[@"avatar"]] error:nil]; info[@"avatar"] = fn; } }
        NSString *name = info[@"name"];
        if (old) {   // nhóm đã lưu: cập nhật luôn ảnh / tên / số thành viên
            NSMutableArray *all = PSGroups();
            for (NSMutableDictionary *x in all) if ([x[@"id"] isEqualToString:gid]) {
                if (name && (scr[@"name"] || ![x[@"name"] length] || [x[@"name"] hasPrefix:@"http"] || [x[@"name"] isEqualToString:@"Nhóm"])) x[@"name"] = name;
                if (info[@"members"]) x[@"members"] = info[@"members"];
                if (info[@"avatar"]) { if ([x[@"avatar"] length]) [NSFileManager.defaultManager removeItemAtPath:[PSAvatarDir() stringByAppendingPathComponent:x[@"avatar"]] error:nil]; x[@"avatar"] = info[@"avatar"]; }
                x[@"infoTry"] = @(NSDate.date.timeIntervalSince1970);
                if (!name && ![x[@"name"] hasPrefix:@"http"]) name = x[@"name"];
            }
            PSSaveGroups(all);
        }
        NSString *ofn = nil; for (NSDictionary *f in PSFolders()) if ([f[@"id"] isEqualToString:oldFolder]) ofn = f[@"name"];
        hd.text = old ? [NSString stringWithFormat:@"👥 Nhóm đã lưu ở 📁 %@%@ · chuyển thư mục?", ofn ?: @"", info.count ? @" (đã cập nhật)" : @""]
                      : name ? @"👥 Vừa chép link nhóm · lưu vào thư mục nào?" : @"👥 Không tự lấy được tên · chọn thư mục rồi gõ tên";
        hd.textColor = PSHex(0x7CF2B0);
        nm.text = name ?: @"(chưa có tên)";
        sub.text = [NSString stringWithFormat:@"%@🔗 %@", info[@"members"] ? [NSString stringWithFormat:@"👥 %@\n", info[@"members"]] : @"", PSShortURL(info[@"url"] ?: u)];
        if (info[@"avatar"]) av.image = [UIImage imageWithContentsOfFile:[PSAvatarDir() stringByAppendingPathComponent:info[@"avatar"]]];
        // nút thư mục: gợi ý thư mục có tên nằm trong tên nhóm
        NSArray *fs = PSFolders();
        NSString *fold = PSFold(name ?: @"");
        NSMutableArray *order = [NSMutableArray array];
        for (NSDictionary *f in fs) if ([f[@"name"] length] && [fold containsString:PSFold(f[@"name"])]) [order addObject:f];
        NSDictionary *sug = order.firstObject;
        for (NSDictionary *f in fs) if (![order containsObject:f]) [order addObject:f];
        CGFloat x = 12, y = 92, bh = 30;
        NSMutableArray *bs = [NSMutableArray array];
        void (^save)(NSString *) = ^(NSString *fid) {
            if (old) {   // chỉ chuyển thư mục
                NSMutableArray *all = PSGroups(); for (NSMutableDictionary *x in all) if ([x[@"id"] isEqualToString:gid]) x[@"folder"] = fid; PSSaveGroups(all);
                NSString *fn = @""; for (NSDictionary *f in PSFolders()) if ([f[@"id"] isEqualToString:fid]) fn = f[@"name"];
                [MVPSCopyWatch _close]; [MVToast showMessage:[NSString stringWithFormat:@"📁 Đã chuyển sang %@", fn]]; return;
            }
            void (^store)(NSString *) = ^(NSString *n) {
                NSMutableArray *gs = PSGroups();
                NSMutableDictionary *g = [@{ @"id": gid, @"name": n, @"url": info[@"url"] ?: u, @"folder": fid, @"noPhone": @NO, @"noLogo": @NO, @"log": @{} } mutableCopy];
                if (info[@"members"]) g[@"members"] = info[@"members"];
                if (info[@"avatar"]) g[@"avatar"] = info[@"avatar"];
                [gs addObject:g]; PSSaveGroups(gs);
                NSString *fn = @""; for (NSDictionary *f in PSFolders()) if ([f[@"id"] isEqualToString:fid]) fn = f[@"name"];
                [MVToast showMessage:[NSString stringWithFormat:@"✅ Đã lưu vào 📁 %@", fn]];
            };
            [MVPSCopyWatch _close];
            if (name) store(name);
            else PSAsk(PSTopVC(), @"Tên nhóm", nil, @"Tên nhóm", nil, store);
        };
        void (^addBtn)(NSString *, unsigned, void (^)(void)) = ^(NSString *t, unsigned col, void (^act)(void)) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
            [b setTitle:t forState:UIControlStateNormal]; [b setTitleColor:PSHex(col) forState:UIControlStateNormal];
            b.titleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightSemibold];
            b.backgroundColor = [PSHex(col) colorWithAlphaComponent:0.14]; b.layer.cornerRadius = 8;
            b.contentEdgeInsets = UIEdgeInsetsMake(0, 10, 0, 10);
            [b sizeToFit];
            objc_setAssociatedObject(b, "act", act, OBJC_ASSOCIATION_COPY_NONATOMIC);
            [b addTarget:MVPSCopyWatch.class action:@selector(_btn:) forControlEvents:UIControlEventTouchUpInside];
            [bs addObject:b];
        };
        if (old) addBtn(@"✓ Giữ nguyên", 0x7CF2B0, ^{ [MVPSCopyWatch _close]; });
        for (NSDictionary *f in order) {
            NSString *fid = f[@"id"];
            if (old && [fid isEqualToString:oldFolder]) continue;
            addBtn([NSString stringWithFormat:@"📁 %@%@", f[@"name"], f == sug ? @" (gợi ý)" : @""], f == sug ? 0x7CF2B0 : 0xdddddd, ^{ save(fid); });
        }
        addBtn(@"＋ Thư mục", 0x4A9CFF, ^{
            [MVPSCopyWatch _close];
            PSAsk(PSTopVC(), @"Thư mục nhóm mới", @"Vd: Văn Quán, Mỗ Lao…", @"Tên thư mục", nil, ^(NSString *n) {
                NSMutableArray *f2 = PSFolders(); NSString *fid = NSUUID.UUID.UUIDString; [f2 addObject:@{ @"id": fid, @"name": n }]; PSSaveFolders(f2); save(fid); });
        });
        if (!old) addBtn(@"Bỏ qua", 0x999999, ^{ [MVPSCopyWatch _close]; });
        for (UIButton *b in bs) {   // xếp nhiều hàng
            CGFloat w = MIN(b.bounds.size.width, cw - 24);
            if (x + w > cw - 12) { x = 12; y += bh + 6; }
            b.frame = CGRectMake(x, y, w, bh); x += w + 6;
            [c addSubview:b];
        }
        CGRect f = c.frame; f.size.height = y + bh + 10; c.frame = f;
        NSString *keyNow = gCWLastKey;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{   // không chọn thì tự ẩn
            if (wc && [gCWLastKey isEqualToString:keyNow]) [MVPSCopyWatch _close];
        });
    });
}
+ (void)_btn:(UIButton *)b { void (^a)(void) = objc_getAssociatedObject(b, "act"); [[UIImpactFeedbackGenerator new] impactOccurred]; if (a) a(); }
@end
