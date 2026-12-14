#import "MVZaloShare.h"
#import "MVStore.h"
#import <dlfcn.h>
#import <objc/message.h>
#import <notify.h>

// "Gửi HD" – mở thẳng màn Chia sẻ của app đang dùng (Zalo…) với ảnh gốc + chữ, rồi trong màn đó
// tự gõ tên cuộc trò chuyện vào ô Tìm kiếm và tick đúng người. Nút Gửi để người dùng tự bấm.
//
// App và màn Chia sẻ (share extension) là 2 tiến trình khác nhau, cùng 1 nhà phát triển, nên tên người nhận
// được chuyển qua thư mục nhóm (app group) của app, kèm pasteboard riêng của nhà phát triển phòng hờ.

typedef struct __SecTask *SecTaskRef;
extern SecTaskRef SecTaskCreateFromSelf(CFAllocatorRef allocator);
extern CFTypeRef SecTaskCopyValueForEntitlement(SecTaskRef task, CFStringRef entitlement, CFErrorRef *error);

@protocol MVSLCompose <NSObject>
+ (id)composeViewControllerForServiceType:(NSString *)type;
- (BOOL)setInitialText:(NSString *)text;
- (BOOL)addImage:(UIImage *)image;
@end

static NSString *const kChatFile = @"Library/Caches/CopyHTPN-sharechat.plist";
static NSString *const kChatBoard = @"com.htpn.copyhtpn.sharechat";

@implementation MVZaloShare

#pragma mark - Chuyển tên người nhận giữa app và màn Chia sẻ

static NSArray<NSURL *> *MVGroupDirs(void) {
    NSMutableArray *out = [NSMutableArray array];
    SecTaskRef t = SecTaskCreateFromSelf(NULL);
    if (!t) return out;
    CFTypeRef v = SecTaskCopyValueForEntitlement(t, CFSTR("com.apple.security.application-groups"), NULL);
    CFRelease(t);
    NSArray *groups = (__bridge_transfer id)v;
    if (![groups isKindOfClass:NSArray.class]) return out;
    for (NSString *g in groups) {
        NSURL *u = [[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:g];
        if (u) [out addObject:u];
    }
    return out;
}

+ (void)rememberChat:(NSString *)chat {
    if (!chat.length) return;
    NSString *sp = [NSHomeDirectory() stringByAppendingPathComponent:@"tmp/CopyHTPN/settings.plist"];
    NSDictionary *pr = [NSDictionary dictionaryWithContentsOfFile:sp][@"allPrefs"];
    NSDictionary *d = @{ @"chat": chat, @"at": @(CFAbsoluteTimeGetCurrent()),
                         @"sdy": pr[@"zaloSearchDY"] ?: @0, @"rdy": pr[@"zaloResultDY"] ?: @0 };
    for (NSURL *dir in MVGroupDirs()) {
        NSString *p = [dir.path stringByAppendingPathComponent:kChatFile];
        [[NSFileManager defaultManager] createDirectoryAtPath:p.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        [d writeToFile:p atomically:YES];
    }
    [MVStore log:@"Gửi HD: ghi tên người nhận vào %lu thư mục nhóm + pasteboard", (unsigned long)MVGroupDirs().count];
    UIPasteboard *pb = [UIPasteboard pasteboardWithName:kChatBoard create:YES];
    [pb setData:[NSPropertyListSerialization dataWithPropertyList:d format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil] ?: [NSData data]
forPasteboardType:@"com.htpn.copyhtpn.chat"];
}

// tên người nhận vừa ghi (trong 2 phút); xoá sau khi đọc để không gõ nhầm lần sau
static double gSearchDY, gResultDY;
static NSString *MVTakeChat(void) {
    NSString *chat = nil; double at = 0;
    for (NSURL *dir in MVGroupDirs()) {
        NSString *p = [dir.path stringByAppendingPathComponent:kChatFile];
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:p];
        if ([d[@"at"] doubleValue] > at) { at = [d[@"at"] doubleValue]; chat = d[@"chat"]; gSearchDY = [d[@"sdy"] doubleValue]; gResultDY = [d[@"rdy"] doubleValue]; }
        [[NSFileManager defaultManager] removeItemAtPath:p error:nil];
    }
    UIPasteboard *pb = [UIPasteboard pasteboardWithName:kChatBoard create:NO];
    NSData *data = [pb dataForPasteboardType:@"com.htpn.copyhtpn.chat"];
    if (data.length) {
        NSDictionary *d = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil];
        if ([d isKindOfClass:NSDictionary.class] && [d[@"at"] doubleValue] > at) { at = [d[@"at"] doubleValue]; chat = d[@"chat"]; gSearchDY = [d[@"sdy"] doubleValue]; gResultDY = [d[@"rdy"] doubleValue]; }
        [pb setData:[NSData data] forPasteboardType:@"com.htpn.copyhtpn.chat"];
    }
    if (!chat.length || CFAbsoluteTimeGetCurrent() - at > 120) return nil;
    return chat;
}

// nhật ký từ màn Chia sẻ (tiến trình riêng): ghi vào thư mục nhóm, app đọc lại và chuyển vào nhật ký chung
static void MVExtLog(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *line = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSDateFormatter *df = [NSDateFormatter new]; df.dateFormat = @"HH:mm:ss.SSS";
    line = [NSString stringWithFormat:@"%@ [share-ext] %@\n", [df stringFromDate:[NSDate date]], line];
    // cách 2: pasteboard riêng của nhà phát triển (phòng khi không có thư mục nhóm)
    UIPasteboard *pb = [UIPasteboard pasteboardWithName:@"com.htpn.copyhtpn.extlog" create:YES];
    NSString *old = [[NSString alloc] initWithData:[pb dataForPasteboardType:@"public.utf8-plain-text"] ?: [NSData data] encoding:NSUTF8StringEncoding] ?: @"";
    [pb setData:[[old stringByAppendingString:line] dataUsingEncoding:NSUTF8StringEncoding] forPasteboardType:@"public.utf8-plain-text"];
    for (NSURL *dir in [MVGroupDirs() subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)1, MVGroupDirs().count))]) {   // 1 nơi là đủ (tránh lặp)
        NSString *p = [dir.path stringByAppendingPathComponent:@"Library/Caches/CopyHTPN-ext.log"];
        [[NSFileManager defaultManager] createDirectoryAtPath:p.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:p];
        if (!h) { [line writeToFile:p atomically:YES encoding:NSUTF8StringEncoding error:nil]; continue; }
        [h seekToEndOfFile]; [h writeData:[line dataUsingEncoding:NSUTF8StringEncoding]]; [h closeFile];
    }
}

+ (void)flushExtensionLog {
    NSMutableOrderedSet *lines = [NSMutableOrderedSet orderedSet];
    UIPasteboard *pb = [UIPasteboard pasteboardWithName:@"com.htpn.copyhtpn.extlog" create:NO];
    NSString *pt = [[NSString alloc] initWithData:[pb dataForPasteboardType:@"public.utf8-plain-text"] ?: [NSData data] encoding:NSUTF8StringEncoding];
    if (pt.length) {
        [pb setData:[NSData data] forPasteboardType:@"public.utf8-plain-text"];
        for (NSString *l in [pt componentsSeparatedByString:@"\n"]) if (l.length) [lines addObject:l];
    }
    for (NSURL *dir in MVGroupDirs()) {
        NSString *p = [dir.path stringByAppendingPathComponent:@"Library/Caches/CopyHTPN-ext.log"];
        NSString *t = [NSString stringWithContentsOfFile:p encoding:NSUTF8StringEncoding error:nil];
        if (!t.length) continue;
        [[NSFileManager defaultManager] removeItemAtPath:p error:nil];
        for (NSString *l in [t componentsSeparatedByString:@"\n"]) if (l.length) [lines addObject:l];
    }
    for (NSString *l in lines) [MVStore log:@"%@", l];
}

+ (void)load {
    if (![NSBundle.mainBundle.bundlePath hasSuffix:@".app"]) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue
                                                      usingBlock:^(__unused NSNotification *n) { [MVZaloShare flushExtensionLog]; }];
    });
}

#pragma mark - Trong app: đọc tên cuộc trò chuyện

static UIWindow *MVAppWindow(void) {
    UIWindow *best = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            if (w.hidden || w.alpha < 0.01 || w.windowLevel != UIWindowLevelNormal) continue;
            NSString *cn = NSStringFromClass(w.class);
            if ([cn hasPrefix:@"MV"] || [cn containsString:@"Keyboard"] || [cn containsString:@"TextEffects"]) continue;
            if (w.isKeyWindow) return w;
            if (!best) best = w;
        }
    }
    return best;
}

static UIViewController *MVTopVC(UIViewController *vc) {
    while (vc) {
        if (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) vc = vc.presentedViewController;
        else if ([vc isKindOfClass:UINavigationController.class] && ((UINavigationController *)vc).visibleViewController) vc = ((UINavigationController *)vc).visibleViewController;
        else if ([vc isKindOfClass:UITabBarController.class] && ((UITabBarController *)vc).selectedViewController) vc = ((UITabBarController *)vc).selectedViewController;
        else break;
    }
    return vc;
}

static void MVCollectLabels(UIView *v, UIWindow *w, NSMutableArray *out) {
    if (v.hidden || v.alpha < 0.01) return;
    if ([v isKindOfClass:UILabel.class]) {
        UILabel *l = (UILabel *)v;
        NSString *t = [l.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (t.length >= 2) {
            CGRect r = [l convertRect:l.bounds toView:w];
            if (CGRectGetMinY(r) > 20 && CGRectGetMaxY(r) < 150 && r.size.width > 20) [out addObject:l];
        }
    }
    for (UIView *s in v.subviews) MVCollectLabels(s, w, out);
}

+ (NSString *)currentChatTitle {
    UIWindow *w = MVAppWindow();
    if (!w) return nil;
    // tiêu đề trên cùng màn hình: chữ to nhất trong ~150pt phía trên (Zalo tự vẽ thanh tiêu đề)
    NSMutableArray<UILabel *> *ls = [NSMutableArray array];
    MVCollectLabels(w, w, ls);
    UILabel *best = nil;
    for (UILabel *l in ls) {
        CGFloat a = l.font.pointSize, b = best.font.pointSize;
        if (!best || a > b + 0.5 || (fabs(a - b) <= 0.5 && [l convertRect:l.bounds toView:w].origin.y < [best convertRect:best.bounds toView:w].origin.y)) best = l;
    }
    NSString *t = [best.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (t.length) return t;
    UIViewController *top = MVTopVC(w.rootViewController);
    NSString *nt = top.navigationItem.title ?: top.title;
    return nt.length ? nt : nil;
}

#pragma mark - Trong app: mở thẳng màn Chia sẻ

static NSString *MVShareExtID(void) {
    static NSString *cached;
    static BOOL done;
    if (done) return cached;
    done = YES;
    NSString *dir = NSBundle.mainBundle.builtInPlugInsPath;
    for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil]) {
        if (![f hasSuffix:@".appex"]) continue;
        NSBundle *b = [NSBundle bundleWithPath:[dir stringByAppendingPathComponent:f]];
        NSDictionary *ext = b.infoDictionary[@"NSExtension"];
        if ([ext[@"NSExtensionPointIdentifier"] isEqual:@"com.apple.share-services"] && b.bundleIdentifier.length) { cached = b.bundleIdentifier; break; }
    }
    return cached;
}

+ (BOOL)available { return MVShareExtID() != nil; }

+ (BOOL)presentText:(NSString *)text files:(NSArray<NSURL *> *)files toChat:(NSString *)chat from:(UIViewController *)vc {
    NSString *eid = MVShareExtID();
    if (!eid) return NO;
    dlopen("/System/Library/Frameworks/Social.framework/Social", RTLD_LAZY);
    Class SL = NSClassFromString(@"SLComposeViewController");
    if (!SL) return NO;
    UIViewController<MVSLCompose> *c = [(id<MVSLCompose>)SL composeViewControllerForServiceType:eid];
    if (!c) return NO;
    [self rememberChat:chat];
    if (text.length) [c setInitialText:text];
    for (NSURL *u in files) @autoreleasepool {
        UIImage *img = [UIImage imageWithContentsOfFile:u.path];
        if (img) [c addImage:img];
    }
    [MVStore log:@"Gửi HD: mở màn chia sẻ %@ cho \"%@\" (%lu ảnh) từ %@ (cửa sổ %@)", eid, chat, (unsigned long)files.count,
        NSStringFromClass(vc.class), vc.view.window ? NSStringFromClass(vc.view.window.class) : @"KHÔNG có"];
    if (!vc.view.window) return NO;
    __weak UIViewController *wc = c;
    __weak UIViewController *wvc = vc;
    [vc presentViewController:c animated:YES completion:^{ [MVStore log:@"Gửi HD: đã trình bày màn chia sẻ"]; }];
    // kiểm tra: màn Chia sẻ của app không hiện được (iOS từ chối) → bảng chia sẻ thường
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIViewController *cc = wc;
        BOOL shown = cc && cc.viewIfLoaded.window && !cc.isBeingDismissed && cc.presentingViewController;
        CGSize sz = cc.viewIfLoaded.bounds.size;
        NSUInteger subs = cc.viewIfLoaded.subviews.count;
        [MVStore log:@"Gửi HD: kiểm tra màn chia sẻ: %@ (khung %.0fx%.0f, %lu lớp con)", shown ? @"đang hiện" : @"KHÔNG hiện", sz.width, sz.height, (unsigned long)subs];
        if (shown && subs > 0) return;
        UIViewController *host = wvc;
        if (!host) return;
        void (^fallback)(void) = ^{
            [MVStore log:@"Gửi HD: chuyển sang bảng chia sẻ của iOS"];
            NSMutableArray *th = [NSMutableArray array];
            if (text.length) [th addObject:text];
            [th addObjectsFromArray:files];
            UIActivityViewController *sh = [[UIActivityViewController alloc] initWithActivityItems:th applicationActivities:nil];
            sh.popoverPresentationController.sourceView = host.view;
            sh.popoverPresentationController.sourceRect = host.view.bounds;
            [host presentViewController:sh animated:YES completion:nil];
        };
        if (host.presentedViewController) [host dismissViewControllerAnimated:NO completion:fallback];
        else fallback();
    });
    return YES;
}

#pragma mark - Trong màn Chia sẻ: tự gõ tên + tick

// mọi cửa sổ đang hiện (trong share extension có thể không có UIApplication đầy đủ)
static NSArray<UIWindow *> *MVAllWindows(void) {
    NSMutableArray *out = [NSMutableArray array];
    UIApplication *app = [UIApplication respondsToSelector:@selector(sharedApplication)] ? [UIApplication performSelector:@selector(sharedApplication)] : nil;
    for (UIScene *sc in app.connectedScenes)
        if ([sc isKindOfClass:UIWindowScene.class]) for (UIWindow *w in ((UIWindowScene *)sc).windows) if (!w.hidden) [out addObject:w];
    if (!out.count && [UIWindow respondsToSelector:NSSelectorFromString(@"allWindowsIncludingInternalWindows:onlyVisibleWindows:")]) {
        NSArray *ws = ((NSArray *(*)(id, SEL, BOOL, BOOL))objc_msgSend)(UIWindow.class, NSSelectorFromString(@"allWindowsIncludingInternalWindows:onlyVisibleWindows:"), NO, YES);
        for (UIWindow *w in ws) if (!w.hidden) [out addObject:w];
    }
    return out;
}

static NSString *MVFold(NSString *s) {
    return [[s stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch locale:nil]
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
}

// chữ hiển thị của 1 view: UILabel, hoặc nhãn trợ năng (Zalo dùng Texture: chữ vẽ thẳng, không có UILabel)
static NSString *MVViewText(UIView *v) {
    if ([v isKindOfClass:UILabel.class]) return ((UILabel *)v).text ?: ((UILabel *)v).attributedText.string;
    NSString *a = v.accessibilityLabel;
    if (a.length) return a;
    if ([v respondsToSelector:@selector(attributedText)]) {
        id at = [v valueForKey:@"attributedText"];
        if ([at isKindOfClass:NSAttributedString.class]) return ((NSAttributedString *)at).string;
    }
    return nil;
}

static void MVFindLabels(UIView *v, NSString *want, NSMutableArray *out) {
    if (v.hidden) return;
    NSString *t = MVViewText(v);
    if (t.length && [MVFold(t) isEqualToString:want]) [out addObject:v];
    for (UIView *s in v.subviews) MVFindLabels(s, want, out);
}


#pragma mark - Bảng chia sẻ của iOS: tự chạm icon có chữ "Zalo" (đúng icon dù thứ tự thay đổi)

#define kMVNotifyAutoPick "com.htpn.copyhtpn/autopick-zalo"

static BOOL MVInShareUI(UIView *v) {
    for (UIView *p = v; p; p = p.superview) {
        NSString *cn = NSStringFromClass(p.class);
        if ([cn containsString:@"Activity"] || [cn containsString:@"ShareSheet"] || [cn hasPrefix:@"SH"] || [cn containsString:@"Sharing"]) return YES;
    }
    return NO;
}

static BOOL MVTapShareApp(NSString *name) {
    NSString *want = MVFold(name);
    for (UIWindow *w in MVAllWindows()) {
        NSMutableArray *ls = [NSMutableArray array];
        MVFindLabels(w, want, ls);
        for (UILabel *l in ls) {
            if (!MVInShareUI(l)) continue;
            for (UIView *p = l.superview; p; p = p.superview) {
                if ([p isKindOfClass:UICollectionViewCell.class]) {
                    UICollectionView *cv = nil;
                    for (UIView *q = p.superview; q; q = q.superview) if ([q isKindOfClass:UICollectionView.class]) { cv = (UICollectionView *)q; break; }
                    NSIndexPath *ip = [cv indexPathForCell:(UICollectionViewCell *)p];
                    if (!cv || !ip) break;
                    if ([cv.delegate respondsToSelector:@selector(collectionView:shouldSelectItemAtIndexPath:)] && ![cv.delegate collectionView:cv shouldSelectItemAtIndexPath:ip]) break;
                    [cv selectItemAtIndexPath:ip animated:NO scrollPosition:UICollectionViewScrollPositionNone];
                    if ([cv.delegate respondsToSelector:@selector(collectionView:didSelectItemAtIndexPath:)]) [cv.delegate collectionView:cv didSelectItemAtIndexPath:ip];
                    return YES;
                }
                if ([p isKindOfClass:UIControl.class]) { [(UIControl *)p sendActionsForControlEvents:UIControlEventTouchUpInside]; return YES; }
            }
        }
    }
    return NO;
}

// mọi tiến trình có giao diện: bảng chia sẻ có thể chạy trong app hoặc trong tiến trình riêng của iOS
+ (void)installAutoPick {
    static int tok;
    if (tok) return;
    notify_register_dispatch(kMVNotifyAutoPick, &tok, dispatch_get_main_queue(), ^(__unused int t) {
        __block int tries = 0;
        __block void (^step)(void);
        __block __weak void (^weakStep)(void);
        step = ^{
            if (MVTapShareApp(@"Zalo")) return;
            if (++tries >= 28) return;   // ~7 giây
            void (^again)(void) = weakStep;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (again) again(); });
        };
        weakStep = step;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), step);
    });
}

+ (void)presentShareSheetText:(NSString *)text files:(NSArray<NSURL *> *)files toChat:(NSString *)chat from:(UIViewController *)vc {
    [self rememberChat:chat];
    NSMutableArray *th = [NSMutableArray array];
    if (text.length) [th addObject:text];
    [th addObjectsFromArray:files];
    UIActivityViewController *sh = [[UIActivityViewController alloc] initWithActivityItems:th applicationActivities:nil];
    sh.popoverPresentationController.sourceView = vc.view;
    sh.popoverPresentationController.sourceRect = vc.view.bounds;
    [MVStore log:@"Gửi HD: bảng chia sẻ iOS cho \"%@\" (%lu ảnh), tự chạm Zalo", chat, (unsigned long)files.count];
    sh.completionWithItemsHandler = ^(UIActivityType type, BOOL done, NSArray *items, NSError *err) {
        [MVStore log:@"Gửi HD: bảng chia sẻ xong: %@ %@", type ?: @"-", done ? @"(đã gửi)" : @"(huỷ)"];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [MVZaloShare flushExtensionLog]; });
    };
    [vc presentViewController:sh animated:YES completion:^{
        // bảng chia sẻ của iOS là tiến trình khác: nhờ SpringBoard chạm thật vào ô Zalo (ô thứ N trong hàng app)
        NSString *sp = [NSHomeDirectory() stringByAppendingPathComponent:@"tmp/CopyHTPN/settings.plist"];
        NSDictionary *pr = [NSDictionary dictionaryWithContentsOfFile:sp][@"allPrefs"];
        NSInteger slot = MAX(1, MIN(5, [pr[@"zaloShareSlot"] ?: @4 integerValue]));
        CGFloat dy = [pr[@"zaloShareDY"] ?: @0 doubleValue];
        CGSize scr = UIScreen.mainScreen.bounds.size;
        // đo trên iPhone 14 Pro Max (396×859pt): ô 1–4 ở x ≈ 47 · 137 · 226 · 316, hàng app ở y ≈ 515
        CGFloat x = scr.width * (140.0 + 270.0 * (slot - 1)) / 1188.0;
        CGFloat y = scr.height * 515.0 / 859.0 + dy;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            int tok = 0;
            notify_register_check("com.htpn.copyhtpn/tap-zalo", &tok);   // SB dò icon Zalo; không thấy thì chạm điểm dự phòng này
            notify_set_state(tok, ((uint64_t)lround(x * 10) << 32) | (uint64_t)lround(y * 10));
            notify_post("com.htpn.copyhtpn/tap-zalo");
            [MVStore log:@"Gửi HD: nhờ dò + chạm icon Zalo (dự phòng ô %ld tại %.0f, %.0f)", (long)slot, x, y];
        });
    }];
}

// ---- ô nhập bất kỳ (Zalo tự vẽ ô tìm kiếm, không phải UITextField chuẩn) ----
static void MVWalk(UIView *v, void (^fn)(UIView *)) { fn(v); for (UIView *s in v.subviews) MVWalk(s, fn); }

static BOOL MVVisible(UIView *v) {
    for (UIView *p = v; p; p = p.superview) if (p.hidden) return NO;
    return v.window != nil;
}

static CGRect MVScreenRect(UIView *v) {
    UIWindow *w = v.window;
    CGRect r = [v convertRect:v.bounds toView:w];
    return w.screen ? [w convertRect:r toCoordinateSpace:w.screen.coordinateSpace] : r;
}

// ô nhập chữ phía trên màn hình (ô tìm kiếm), bỏ qua ô chú thích tin ở dưới
static UIView *MVSearchInput(NSMutableString *dump) {
    __block UIView *best = nil; __block CGFloat bestY = CGFLOAT_MAX;
    CGFloat half = UIScreen.mainScreen.bounds.size.height * 0.45;
    for (UIWindow *w in MVAllWindows()) MVWalk(w, ^(UIView *v) {
        if (![v conformsToProtocol:@protocol(UIKeyInput)] || [v isKindOfClass:UIWindow.class] || !MVVisible(v)) return;
        if ([v isKindOfClass:UITextField.class] && (((UITextField *)v).secureTextEntry || !((UITextField *)v).enabled)) return;
        if ([v isKindOfClass:UITextView.class] && !((UITextView *)v).editable) return;
        CGRect r = MVScreenRect(v);
        if (dump) [dump appendFormat:@" %@@%.0f,%.0f", NSStringFromClass(v.class), r.origin.x, r.origin.y];
        if (r.size.width < 40 || r.size.height < 10) return;
        if (CGRectGetMinY(r) < half && CGRectGetMinY(r) < bestY) { best = v; bestY = CGRectGetMinY(r); }
    });
    return best;
}


static void MVSBTap(CGPoint p) {
    int tok = 0;
    notify_register_check("com.htpn.copyhtpn/tap-at", &tok);
    notify_set_state(tok, ((uint64_t)lround(p.x * 10) << 32) | (uint64_t)lround(p.y * 10));
    notify_post("com.htpn.copyhtpn/tap-at");
}

static UIResponder *MVFirstResponder(void) {
    for (UIWindow *w in MVAllWindows()) {
        SEL s = NSSelectorFromString(@"firstResponder");
        if ([w respondsToSelector:s]) {
            UIResponder *r = ((UIResponder *(*)(id, SEL))objc_msgSend)(w, s);
            if (r && r != (UIResponder *)w) return r;
        }
    }
    return nil;
}


// tick: chạm thật vào dòng có đúng tên (nằm dưới ô tìm kiếm)
static BOOL MVSBTickChat(NSString *chat, CGFloat belowY) {
    NSString *want = MVFold(chat);
    UIView *best = nil; CGFloat by = CGFLOAT_MAX;
    for (UIWindow *w in MVAllWindows()) {
        NSMutableArray *ls = [NSMutableArray array];
        MVFindLabels(w, want, ls);
        for (UILabel *l in ls) {
            if (!MVVisible(l)) continue;
            CGRect r = MVScreenRect(l);
            if (CGRectGetMinY(r) > belowY + 4 && CGRectGetMinY(r) < by) { best = l; by = CGRectGetMinY(r); }
        }
    }
    if (!best) return NO;
    CGRect r = MVScreenRect(best);
    MVSBTap(CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r)));
    MVExtLog(@"nhờ chạm dòng \"%@\" tại (%.0f, %.0f)", chat, CGRectGetMidX(r), CGRectGetMidY(r));
    return YES;
}

// Luồng tự tìm + tick người nhận của Gửi HD (cây đũa FBMagic trong Zalo đã bỏ hẳn)

// Gõ chữ qua bàn phím hệ thống của tiến trình (đúng với mọi kiểu giao diện: UIKit, Texture, vẽ tay…)
static BOOL MVKeyboardType(NSString *text) {
    Class K = NSClassFromString(@"UIKeyboardImpl");
    id kb = [K respondsToSelector:NSSelectorFromString(@"activeInstance")] ? ((id (*)(id, SEL))objc_msgSend)(K, NSSelectorFromString(@"activeInstance")) : nil;
    id del = [kb respondsToSelector:NSSelectorFromString(@"inputDelegate")] ? [kb valueForKey:@"inputDelegate"] : nil;
    if (kb && del) {
        if ([kb respondsToSelector:@selector(insertText:)]) { [kb performSelector:@selector(insertText:) withObject:text]; MVExtLog(@"gõ qua bàn phím (%@)", NSStringFromClass([del class])); return YES; }
        if ([kb respondsToSelector:NSSelectorFromString(@"addInputString:")]) { ((void (*)(id, SEL, id))objc_msgSend)(kb, NSSelectorFromString(@"addInputString:"), text); MVExtLog(@"gõ qua bàn phím (addInputString)"); return YES; }
    }
    UIResponder *fr = MVFirstResponder();
    if ([fr conformsToProtocol:@protocol(UIKeyInput)]) { [(id<UIKeyInput>)fr insertText:text]; MVExtLog(@"gõ vào ô đang nhận chữ %@", NSStringFromClass(fr.class)); return YES; }
    MVExtLog(@"KHÔNG gõ được: bàn phím %@, ô nhận chữ %@", kb ? @"có (chưa gắn ô)" : @"không có", fr ? NSStringFromClass(fr.class) : @"không có");
    return NO;
}

// cây view (để biết màn Chia sẻ của Zalo dựng bằng gì)
static void MVDumpTree(void) {
    NSMutableString *o = [NSMutableString string];
    __block void (^walk)(UIView *, int);
    __block __weak void (^ww)(UIView *, int);
    walk = ^(UIView *v, int d) {
        if (d > 7 || o.length > 1500) return;
        CGRect r = MVScreenRect(v);
        if (d >= 2) [o appendFormat:@" %d:%@(%.0f,%.0f %.0fx%.0f)", d, NSStringFromClass(v.class), r.origin.x, r.origin.y, r.size.width, r.size.height];
        for (UIView *c in v.subviews) ww(c, d + 1);
    };
    ww = walk;
    for (UIWindow *w in MVAllWindows()) walk(w, 0);
    MVExtLog(@"cây view:%@", o);
}

static void MVExtRun(void) {
    NSString *chat = MVTakeChat();
    if (!chat) return;
    MVExtLog(@"bắt đầu, người nhận \"%@\" (lệch ô tìm %.0f, lệch kết quả %.0f)", chat, gSearchDY, gResultDY);
    CGSize scr = UIScreen.mainScreen.bounds.size;
    // ô "Tìm kiếm" ngay dưới tiêu đề "Chia sẻ" (đo trên 14 Pro Max: ~15.3% chiều cao)
    CGPoint searchPt = CGPointMake(scr.width * 0.42, scr.height * 0.153 + gSearchDY);
    __block int tries = 0;
    __block void (^step)(void);
    __block __weak void (^weakStep)(void);
    step = ^{
        if (tries == 2) MVDumpTree();
        // 1. tên có sẵn trong "Trò chuyện gần đây": chạm luôn
        if (tries >= 2 && MVSBTickChat(chat, 0)) { MVExtLog(@"thấy sẵn tên trong danh sách, chạm luôn"); return; }
        UIView *f = MVSearchInput(nil);
        if (!f && ++tries < 8) {    // chờ màn dựng xong (~2.4 giây)
            void (^again)(void) = weakStep;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (again) again(); });
            return;
        }
        // 2. chạm THẬT vào ô tìm kiếm (SpringBoard) → bàn phím hiện → gõ tên qua bàn phím
        CGPoint p = f ? CGPointMake(CGRectGetMidX(MVScreenRect(f)), CGRectGetMidY(MVScreenRect(f))) : searchPt;
        MVExtLog(@"nhờ chạm ô tìm kiếm tại (%.0f, %.0f)%@", p.x, p.y, f ? @" (thấy ô)" : @" (theo toạ độ)");
        MVSBTap(p);
        __block int k = 0;
        __block void (^typeStep)(void);
        __block __weak void (^weakType)(void);
        typeStep = ^{
            Class K = NSClassFromString(@"UIKeyboardImpl");
            id kb = [K respondsToSelector:NSSelectorFromString(@"activeInstance")] ? ((id (*)(id, SEL))objc_msgSend)(K, NSSelectorFromString(@"activeInstance")) : nil;
            BOOL ready = (kb && [kb valueForKey:@"inputDelegate"]) || [MVFirstResponder() conformsToProtocol:@protocol(UIKeyInput)];
            if (!ready && ++k < 10) {
                if (k == 5) MVSBTap(p);   // chạm lại 1 lần
                void (^again)(void) = weakType;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (again) again(); });
                return;
            }
            if (!MVKeyboardType(chat)) return;
            // 3. tick dòng kết quả: theo chữ nếu đọc được, không thì chạm dòng đầu tiên dưới ô tìm kiếm
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if (MVSBTickChat(chat, p.y + 15)) return;
                // dòng kết quả đầu tiên: tâm cách ô tìm ~52pt; chạm vào vòng tròn tick bên trái
                CGPoint r = CGPointMake(scr.width * 0.065, p.y + 52 + gResultDY);
                MVExtLog(@"chạm dòng kết quả đầu tiên tại (%.0f, %.0f)", r.x, r.y);
                MVSBTap(r);
            });
        };
        weakType = typeStep;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), typeStep);
    };
    weakStep = step;
    step();
}

+ (void)startInShareExtensionIfNeeded {
    NSBundle *b = NSBundle.mainBundle;
    if (![b.bundlePath hasSuffix:@".appex"]) return;
    if (![b.infoDictionary[@"NSExtension"][@"NSExtensionPointIdentifier"] isEqual:@"com.apple.share-services"]) return;
    MVExtLog(@"màn chia sẻ nạp (%@)", b.bundleIdentifier);
    // tiện ích hay được giữ lại cho lần chia sẻ sau (không nạp lại): chạy mỗi khi màn Chia sẻ hiện ra
    void (^kick)(void) = ^{
        static CFAbsoluteTime last;
        if (CFAbsoluteTimeGetCurrent() - last < 4) return;
        last = CFAbsoluteTimeGetCurrent();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ @try { MVExtRun(); } @catch (__unused id e) {} });
    };
    dispatch_async(dispatch_get_main_queue(), ^{
        kick();
        for (NSString *n in @[ @"NSExtensionHostDidBecomeActiveNotification", @"NSExtensionHostWillEnterForegroundNotification",
                               UIWindowDidBecomeVisibleNotification, UIApplicationDidBecomeActiveNotification ])
            [NSNotificationCenter.defaultCenter addObserverForName:n object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *x) { kick(); }];
    });
}

@end
