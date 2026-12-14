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
    NSDictionary *d = @{ @"chat": chat, @"at": @(CFAbsoluteTimeGetCurrent()) };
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
static NSString *MVTakeChat(void) {
    NSString *chat = nil; double at = 0;
    for (NSURL *dir in MVGroupDirs()) {
        NSString *p = [dir.path stringByAppendingPathComponent:kChatFile];
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:p];
        if ([d[@"at"] doubleValue] > at) { at = [d[@"at"] doubleValue]; chat = d[@"chat"]; }
        [[NSFileManager defaultManager] removeItemAtPath:p error:nil];
    }
    UIPasteboard *pb = [UIPasteboard pasteboardWithName:kChatBoard create:NO];
    NSData *data = [pb dataForPasteboardType:@"com.htpn.copyhtpn.chat"];
    if (data.length) {
        NSDictionary *d = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil];
        if ([d isKindOfClass:NSDictionary.class] && [d[@"at"] doubleValue] > at) { at = [d[@"at"] doubleValue]; chat = d[@"chat"]; }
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

static void MVFindLabels(UIView *v, NSString *want, NSMutableArray *out) {
    if (v.hidden || v.alpha < 0.01) return;
    if ([v isKindOfClass:UILabel.class] && [MVFold(((UILabel *)v).text ?: @"") isEqualToString:want]) [out addObject:v];
    for (UIView *s in v.subviews) MVFindLabels(s, want, out);
}

// tick đúng cuộc trò chuyện: ô (cell) có nhãn trùng tên → gọi như người chạm
static BOOL MVTickChat(NSString *chat) {
    NSString *want = MVFold(chat);
    for (UIWindow *w in MVAllWindows()) {
        NSMutableArray *ls = [NSMutableArray array];
        MVFindLabels(w, want, ls);
        for (UILabel *l in ls) {
            for (UIView *p = l.superview; p; p = p.superview) {
                if ([p isKindOfClass:UITableViewCell.class]) {
                    UITableView *tv = nil;
                    for (UIView *q = p.superview; q; q = q.superview) if ([q isKindOfClass:UITableView.class]) { tv = (UITableView *)q; break; }
                    NSIndexPath *ip = [tv indexPathForCell:(UITableViewCell *)p];
                    if (!tv || !ip) break;
                    if ([tv.delegate respondsToSelector:@selector(tableView:willSelectRowAtIndexPath:)]) ip = [tv.delegate tableView:tv willSelectRowAtIndexPath:ip] ?: ip;
                    [tv selectRowAtIndexPath:ip animated:YES scrollPosition:UITableViewScrollPositionNone];
                    if ([tv.delegate respondsToSelector:@selector(tableView:didSelectRowAtIndexPath:)]) [tv.delegate tableView:tv didSelectRowAtIndexPath:ip];
                    return YES;
                }
                if ([p isKindOfClass:UICollectionViewCell.class]) {
                    UICollectionView *cv = nil;
                    for (UIView *q = p.superview; q; q = q.superview) if ([q isKindOfClass:UICollectionView.class]) { cv = (UICollectionView *)q; break; }
                    NSIndexPath *ip = [cv indexPathForCell:(UICollectionViewCell *)p];
                    if (!cv || !ip) break;
                    [cv selectItemAtIndexPath:ip animated:YES scrollPosition:UICollectionViewScrollPositionNone];
                    if ([cv.delegate respondsToSelector:@selector(collectionView:didSelectItemAtIndexPath:)]) [cv.delegate collectionView:cv didSelectItemAtIndexPath:ip];
                    return YES;
                }
                if ([p isKindOfClass:UIControl.class]) { [(UIControl *)p sendActionsForControlEvents:UIControlEventTouchUpInside]; return YES; }
            }
        }
    }
    return NO;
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

// dòng chữ gợi ý "Tìm kiếm" (khi ô tự vẽ không nhận gõ trực tiếp: chạm thật vào đó)
static UIView *MVSearchHint(void) {
    __block UIView *hit = nil;
    for (UIWindow *w in MVAllWindows()) MVWalk(w, ^(UIView *v) {
        if (hit || ![v isKindOfClass:UILabel.class] || !MVVisible(v)) return;
        NSString *t = MVFold(((UILabel *)v).text ?: @"");
        if ([t hasPrefix:@"tim kiem"] || [t isEqualToString:@"search"] || [t hasPrefix:@"tim nhom"] || [t hasPrefix:@"tim ban"]) hit = v;
    });
    return hit;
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

static BOOL MVTypeInto(UIView *v, NSString *text) {
    if (![v conformsToProtocol:@protocol(UIKeyInput)]) return NO;
    [v becomeFirstResponder];
    if ([v isKindOfClass:UITextField.class] && ((UITextField *)v).text.length) ((UITextField *)v).text = @"";
    [(id<UIKeyInput>)v insertText:text];
    if ([v isKindOfClass:UITextField.class]) [(UITextField *)v sendActionsForControlEvents:UIControlEventEditingChanged];
    return YES;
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

+ (void)startInShareExtensionIfNeeded {
    NSBundle *b = NSBundle.mainBundle;
    if (![b.bundlePath hasSuffix:@".appex"]) return;
    if (![b.infoDictionary[@"NSExtension"][@"NSExtensionPointIdentifier"] isEqual:@"com.apple.share-services"]) return;
    MVExtLog(@"màn chia sẻ mở (%@), nhóm: %lu thư mục", b.bundleIdentifier, (unsigned long)MVGroupDirs().count);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSString *chat = MVTakeChat();
        if (!chat) { MVExtLog(@"không có tên người nhận (không phải lượt Gửi HD, hoặc không truyền sang được)"); return; }
        MVExtLog(@"bắt đầu, người nhận \"%@\" (%@)", chat, NSBundle.mainBundle.bundleIdentifier);
        __block int tries = 0;
        __block void (^step)(void);
        __block __weak void (^weakStep)(void);
        step = ^{
            NSMutableString *dump = tries == 0 || tries == 20 ? [NSMutableString string] : nil;
            UIView *f = MVSearchInput(dump);
            if (dump) MVExtLog(@"ô nhập thấy được:%@", dump.length ? dump : @" (không có)");
            UIView *hint = f ? nil : MVSearchHint();
            if (!f && !hint && ++tries < 40) {   // màn Chia sẻ còn đang dựng (~12 giây)
                void (^again)(void) = weakStep;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (again) again(); });
                return;
            }
            __block CGFloat searchBottom = 0;
            void (^afterTyped)(void) = ^{
                __block int tick = 0;
                __block void (^tickStep)(void);
                __block __weak void (^weakTick)(void);
                tickStep = ^{
                    if (MVTickChat(chat)) { MVExtLog(@"đã tick đúng cuộc trò chuyện"); return; }
                    if (tick == 4 && MVSBTickChat(chat, searchBottom)) return;   // chạm thường không ăn: chạm thật
                    if (++tick >= 12) { MVExtLog(@"KHÔNG thấy dòng trùng tên để tick"); return; }
                    void (^again)(void) = weakTick;
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (again) again(); });
                };
                weakTick = tickStep;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), tickStep);
            };
            if (f) {
                searchBottom = CGRectGetMaxY(MVScreenRect(f));
                MVExtLog(@"gõ vào ô %@", NSStringFromClass(f.class));
                MVTypeInto(f, chat);
                afterTyped();
                return;
            }
            if (hint) {   // chạm thật vào chữ "Tìm kiếm" để mở ô, rồi gõ vào ô đang nhận chữ
                CGRect r = MVScreenRect(hint);
                searchBottom = CGRectGetMaxY(r);
                MVExtLog(@"nhờ chạm chữ \"%@\" tại (%.0f, %.0f)", ((UILabel *)hint).text, CGRectGetMidX(r), CGRectGetMidY(r));
                MVSBTap(CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r)));
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    UIResponder *fr = MVFirstResponder();
                    UIView *g = MVSearchInput(nil);
                    UIView *target = [fr isKindOfClass:UIView.class] && [fr conformsToProtocol:@protocol(UIKeyInput)] ? (UIView *)fr : g;
                    MVExtLog(@"ô đang nhận chữ: %@", target ? NSStringFromClass(target.class) : @"KHÔNG có");
                    if (target && MVTypeInto(target, chat)) afterTyped();
                });
                return;
            }
            MVExtLog(@"KHÔNG thấy ô tìm kiếm lẫn chữ \"Tìm kiếm\" sau %d lần (%lu cửa sổ)", tries, (unsigned long)MVAllWindows().count);
        };
        weakStep = step;
        step();
    });
}

@end
