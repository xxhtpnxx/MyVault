// MVFBPicker - bảng chọn tin cho FBMagic (chỉ dùng trong app Facebook).
// FBMagic bấm nút nổi -> gửi "MVFBPickRequest" trong cùng app -> bảng hiện 2 tin
// lâu chưa đăng nhất của thư mục CHUNG CƯ / NGUYÊN CĂN -> chọn 1 -> CopyHTPN dán chữ + ảnh
// như khi chọn từ bảng thường -> báo FBMagic ("com.htpn.fbmagic/picked") để nó tích nhóm.

#import "MVShared.h"
#import "MVStore.h"
#import <notify.h>

NSString *const MVFBPickRequestNotification = @"MVFBPickRequest";
NSString *const MVArmPasteNotification      = @"MVArmPaste";       // Tweak.x: cho phép tiến trình này dán

static NSArray<NSString *> *MVFBFolders(void) { return @[ @"CHUNG CƯ", @"NGUYÊN CĂN" ]; }
static NSString *const kPostedKey = @"FBMagicPosted";   // uid -> lần chọn đăng gần nhất
static NSString *const kFolderKey = @"FBMagicFolder";   // thư mục đang chọn

static __weak UIResponder *gFBResponder;

@interface UIResponder (MVFBCapture)
- (void)mvfb_capture:(id)sender;
@end
@implementation UIResponder (MVFBCapture)
- (void)mvfb_capture:(id)sender { gFBResponder = self; }
@end

@interface MVFBPicker : NSObject
@end

@implementation MVFBPicker

+ (NSString *)_root { return [NSHomeDirectory() stringByAppendingPathComponent:@"tmp/" kMVClientDirName]; }

+ (UIViewController *)_topVC {
    UIWindow *key = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)s).windows) if (w.isKeyWindow) { key = w; break; }
        if (key) break;
    }
    UIViewController *vc = key.rootViewController;
    while (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) vc = vc.presentedViewController;
    return vc;
}

+ (MVFolder *)_folderNamed:(NSString *)name {
    NSString *want = [MVStore normalize:name];
    for (MVFolder *f in [MVStore shared].folders)
        if (!f.parentID && [[MVStore normalize:f.name] isEqualToString:want]) return f;
    for (MVFolder *f in [MVStore shared].folders)
        if ([[MVStore normalize:f.name] isEqualToString:want]) return f;
    return nil;
}

// 2 tin lâu chưa đăng nhất (chưa đăng bao giờ đứng đầu, theo thứ tự lưu)
+ (NSArray<MVItem *> *)_candidatesIn:(MVFolder *)folder {
    NSDictionary *posted = [NSUserDefaults.standardUserDefaults dictionaryForKey:kPostedKey] ?: @{};
    NSArray *items = [[MVStore shared] itemsWithFilter:MVFilterFolder folder:folder favoritesOnly:YES query:nil];
    items = [items sortedArrayUsingComparator:^NSComparisonResult(MVItem *a, MVItem *b) {
        NSDate *pa = posted[a.uid] ?: NSDate.distantPast, *pb = posted[b.uid] ?: NSDate.distantPast;
        NSComparisonResult r = [pa compare:pb];
        if (r != NSOrderedSame) return r;
        NSDate *fa = a.favoritedAt ?: a.date ?: NSDate.distantPast, *fb = b.favoritedAt ?: b.date ?: NSDate.distantPast;
        return [fa compare:fb];
    }];
    return [items subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)2, items.count))];
}

+ (NSString *)_titleFor:(MVItem *)i {
    NSString *t = i.title.length ? i.title : i.text ?: @"";
    t = [[t componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] firstObject] ?: @"";
    t = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (t.length > 60) t = [[t substringToIndex:58] stringByAppendingString:@"…"];
    if (!t.length) t = @"(không có chữ)";
    NSUInteger n = i.imageCount;
    return n ? [NSString stringWithFormat:@"%@  · %lu ảnh", t, (unsigned long)n] : t;
}

+ (void)_alert:(NSString *)msg {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"FBMagic" message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [[self _topVC] presentViewController:a animated:YES completion:nil];
}

+ (void)show {
    MVStore *store = [MVStore shared];
    if (!store.isClient) {
        if (![[NSFileManager defaultManager] fileExistsAtPath:[[self _root] stringByAppendingPathComponent:@"snapshot.plist"]]) {
            [self _alert:@"Mở bảng CopyHTPN trong Facebook 1 lần trước để có danh sách tin."];
            return;
        }
        [MVStore enterClientModeWithRoot:[self _root]];
    } else {
        [store reloadFromSnapshotIfChanged];
    }

    // nhớ ô đang gõ để dán lại đúng chỗ
    gFBResponder = nil;
    [[UIApplication sharedApplication] sendAction:@selector(mvfb_capture:) to:nil from:nil forEvent:nil];

    NSString *name = [NSUserDefaults.standardUserDefaults stringForKey:kFolderKey] ?: MVFBFolders().firstObject;
    if (![MVFBFolders() containsObject:name]) name = MVFBFolders().firstObject;
    [self _showFolder:name];
}

+ (void)_showFolder:(NSString *)name {
    MVFolder *folder = [self _folderNamed:name];
    NSArray<MVItem *> *cands = folder ? [self _candidatesIn:folder] : @[];

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:[@"FBMagic · " stringByAppendingString:name]
        message:(folder ? (cands.count ? @"Chọn 1 tin để dán và tự tích nhóm" : @"Thư mục này chưa có tin")
                        : [NSString stringWithFormat:@"Không thấy thư mục \"%@\" trong CopyHTPN", name])
        preferredStyle:UIAlertControllerStyleActionSheet];

    for (MVItem *item in cands) {
        [sheet addAction:[UIAlertAction actionWithTitle:[self _titleFor:item] style:UIAlertActionStyleDefault
                                                handler:^(__unused UIAlertAction *a) { [self _paste:item]; }]];
    }
    for (NSString *other in MVFBFolders()) {
        if ([other isEqualToString:name]) continue;
        [sheet addAction:[UIAlertAction actionWithTitle:[@"Đổi sang " stringByAppendingString:other] style:UIAlertActionStyleDefault
                                                handler:^(__unused UIAlertAction *a) {
            [NSUserDefaults.standardUserDefaults setObject:other forKey:kFolderKey];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [self _showFolder:other];
            });
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *a) {
        [gFBResponder becomeFirstResponder];
    }]];

    UIViewController *top = [self _topVC];
    sheet.popoverPresentationController.sourceView = top.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(top.view.bounds), CGRectGetMaxY(top.view.bounds) - 40, 1, 1);
    [top presentViewController:sheet animated:YES completion:nil];
}

+ (void)_paste:(MVItem *)item {
    NSMutableDictionary *posted = [([NSUserDefaults.standardUserDefaults dictionaryForKey:kPostedKey] ?: @{}) mutableCopy];
    posted[item.uid] = [NSDate date];
    [NSUserDefaults.standardUserDefaults setObject:posted forKey:kPostedKey];

    [gFBResponder becomeFirstResponder];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        notify_post("com.htpn.fbmagic/picked");                       // FBMagic: chờ dán xong rồi tích nhóm
        [[NSNotificationCenter defaultCenter] postNotificationName:MVArmPasteNotification object:nil];
        MVStore *store = [MVStore shared];
        if (item.type != MVItemTypeImage && !item.isBundle) [store pasteLocally:item text:nil];
        else [store pasteItem:item text:nil];                          // SpringBoard chép chữ + ảnh rồi báo dán
    });
}

+ (void)load {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.facebook.Facebook"]) return;
    [[NSNotificationCenter defaultCenter] addObserverForName:MVFBPickRequestNotification object:nil
                                                       queue:NSOperationQueue.mainQueue
                                                  usingBlock:^(__unused NSNotification *n) { [self show]; }];
}

@end
