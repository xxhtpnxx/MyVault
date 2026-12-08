// MVFBPicker - bảng chọn tin cho FBMagic (chỉ dùng trong app Facebook).
// FBMagic bấm nút nổi -> gửi "MVFBPickRequest" trong cùng app -> chọn nhóm (CHUNG CƯ)
// -> thư mục (CC - Mỗ Lao) -> căn (tin chữ + tin ảnh ngay sau) -> dán chữ rồi ảnh
// -> báo FBMagic ("com.htpn.fbmagic/picked") để nó mở "Thêm nhóm" và tích nhóm.

#import "MVShared.h"
#import "MVStore.h"
#import <notify.h>

NSString *const MVFBPickRequestNotification = @"MVFBPickRequest";
NSString *const MVArmPasteNotification      = @"MVArmPaste";       // Tweak.x: cho phép tiến trình này dán

static NSString *const kPostedKey = @"FBMagicPosted";   // uid -> lần chọn đăng gần nhất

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

// ---- Dữ liệu: nhóm (CHUNG CƯ) -> thư mục con (CC - Mỗ Lao) -> các căn ----
// Trong thư mục, tin xếp theo số thứ tự như bảng CopyHTPN (1 = lưu sớm nhất).
// Một căn = 1 tin chữ + tin ảnh ngay sau nó (vd 1-2, 3-4).

+ (NSArray<MVFolder *> *)_childrenOf:(MVFolder *)parent {
    MVStore *st = [MVStore shared];
    NSMutableArray *out = [NSMutableArray array];
    for (MVFolder *f in st.folders) {
        BOOL match = parent ? [f.parentID isEqualToString:parent.uid] : (f.parentID == nil);
        if (match && ![st isFolderLocked:f]) [out addObject:f];
    }
    return out;
}

+ (NSArray<MVItem *> *)_directItemsIn:(MVFolder *)folder {
    NSMutableArray *out = [NSMutableArray array];
    for (MVItem *i in [MVStore shared].items) if (i.isFavorite && [i.folderID isEqualToString:folder.uid]) [out addObject:i];
    [out sortUsingComparator:^NSComparisonResult(MVItem *a, MVItem *b) {
        return [(a.favoritedAt ?: a.date ?: NSDate.distantPast) compare:(b.favoritedAt ?: b.date ?: NSDate.distantPast)];
    }];
    return out;
}

// [{ @"text": MVItem?, @"img": MVItem? }]
+ (NSArray<NSDictionary *> *)_listingsIn:(MVFolder *)folder {
    NSArray<MVItem *> *items = [self _directItemsIn:folder];
    NSMutableArray *out = [NSMutableArray array];
    for (NSUInteger k = 0; k < items.count; k++) {
        MVItem *i = items[k];
        if (i.type == MVItemTypeImage) { [out addObject:@{ @"img": i }]; continue; }
        MVItem *next = k + 1 < items.count ? items[k + 1] : nil;
        if (next && next.type == MVItemTypeImage) { [out addObject:@{ @"text": i, @"img": next }]; k++; }
        else [out addObject:@{ @"text": i }];
    }
    return out;
}

+ (NSString *)_firstLine:(MVItem *)i {
    NSString *t = i.title.length ? i.title : i.text ?: @"";
    for (NSString *line in [t componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *x = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (x.length) { t = x; break; }
    }
    if (t.length > 55) t = [[t substringToIndex:53] stringByAppendingString:@"…"];
    return t;
}

+ (NSString *)_titleForListing:(NSDictionary *)L number:(NSUInteger)n {
    MVItem *text = L[@"text"], *img = L[@"img"];
    NSUInteger photos = img ? img.imageCount : text.imageCount;
    NSString *t = text ? [self _firstLine:text] : @"(chỉ có ảnh)";
    NSDictionary *posted = [NSUserDefaults.standardUserDefaults dictionaryForKey:kPostedKey] ?: @{};
    NSDate *when = posted[(text ?: img).uid];
    NSString *mark = (when && -when.timeIntervalSinceNow < 24 * 3600) ? @" ✓" : @"";
    NSString *pic = photos ? [NSString stringWithFormat:@" · %lu ảnh", (unsigned long)photos] : @"";
    return [NSString stringWithFormat:@"%lu. %@%@%@", (unsigned long)n, t, pic, mark];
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
    gFBResponder = nil;
    [[UIApplication sharedApplication] sendAction:@selector(mvfb_capture:) to:nil from:nil forEvent:nil];
    [self _showFolder:nil];
}

+ (void)_next:(void (^)(void))block {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
}

+ (void)_present:(UIAlertController *)sheet {
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *a) {
        [gFBResponder becomeFirstResponder];
    }]];
    UIViewController *top = [self _topVC];
    sheet.popoverPresentationController.sourceView = top.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(top.view.bounds), CGRectGetMaxY(top.view.bounds) - 40, 1, 1);
    [top presentViewController:sheet animated:YES completion:nil];
}

// folder nil = danh sách nhóm trên cùng. Thư mục có thư mục con -> chọn tiếp, không có -> hiện các căn.
+ (void)_showFolder:(MVFolder *)folder {
    MVStore *st = [MVStore shared];
    NSArray<MVFolder *> *kids = [self _childrenOf:folder];
    MVFolder *parent = folder.parentID ? [st folderWithID:folder.parentID] : nil;

    if (folder && !kids.count) { [self _showListingsIn:folder]; return; }

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:folder ? [@"FBMagic · " stringByAppendingString:folder.name] : @"FBMagic"
                                                                   message:@"Chọn thư mục" preferredStyle:UIAlertControllerStyleActionSheet];
    for (MVFolder *f in kids) {
        NSUInteger n = [self _listingsIn:f].count;
        BOOL hasKids = [self _childrenOf:f].count > 0;
        NSString *title = hasKids ? [f.name stringByAppendingString:@"  ›"]
                                  : [NSString stringWithFormat:@"%@  (%lu căn)", f.name, (unsigned long)n];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [self _next:^{ [self _showFolder:f]; }];
        }]];
    }
    if (folder && [self _directItemsIn:folder].count) {   // tin để thẳng trong nhóm, ngoài thư mục con
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"Tin trong %@", folder.name] style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [self _next:^{ [self _showListingsIn:folder]; }];
        }]];
    }
    if (folder) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"‹ Quay lại" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [self _next:^{ [self _showFolder:parent]; }];
        }]];
    }
    [self _present:sheet];
}

+ (void)_showListingsIn:(MVFolder *)folder {
    NSArray<NSDictionary *> *listings = [self _listingsIn:folder];
    MVFolder *parent = folder.parentID ? [[MVStore shared] folderWithID:folder.parentID] : nil;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:[@"FBMagic · " stringByAppendingString:folder.name]
        message:listings.count ? @"Chọn căn để dán chữ + ảnh và tự tích nhóm (✓ = đã đăng trong 24 giờ)" : @"Thư mục này chưa có tin"
        preferredStyle:UIAlertControllerStyleActionSheet];
    [listings enumerateObjectsUsingBlock:^(NSDictionary *L, NSUInteger idx, __unused BOOL *stop) {
        [sheet addAction:[UIAlertAction actionWithTitle:[self _titleForListing:L number:idx + 1] style:UIAlertActionStyleDefault
                                                handler:^(__unused UIAlertAction *a) { [self _pasteListing:L]; }]];
    }];
    [sheet addAction:[UIAlertAction actionWithTitle:@"‹ Quay lại" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        [self _next:^{ [self _showFolder:parent]; }];
    }]];
    [self _present:sheet];
}

// Dán chữ trước (ngay trong app), rồi ảnh (SpringBoard chép ảnh -> báo app dán)
+ (void)_pasteListing:(NSDictionary *)L {
    MVItem *text = L[@"text"], *img = L[@"img"];
    NSMutableDictionary *posted = [([NSUserDefaults.standardUserDefaults dictionaryForKey:kPostedKey] ?: @{}) mutableCopy];
    posted[(text ?: img).uid] = [NSDate date];
    [NSUserDefaults.standardUserDefaults setObject:posted forKey:kPostedKey];

    [gFBResponder becomeFirstResponder];
    MVStore *store = [MVStore shared];
    [self _next:^{
        notify_post("com.htpn.fbmagic/picked");                     // FBMagic: chờ dán xong rồi tích nhóm
        if (text && img) {
            [store pasteLocally:text text:text.text];                 // chỉ phần chữ (ảnh lấy từ tin ảnh)
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [[NSNotificationCenter defaultCenter] postNotificationName:MVArmPasteNotification object:nil];
                [store pasteItem:img text:nil];
            });
        } else if (text && !text.isBundle) {
            [store pasteLocally:text text:nil];
        } else {
            [[NSNotificationCenter defaultCenter] postNotificationName:MVArmPasteNotification object:nil];
            [store pasteItem:(text ?: img) text:nil];
        }
    }];
}

+ (void)load {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.facebook.Facebook"]) return;
    [[NSNotificationCenter defaultCenter] addObserverForName:MVFBPickRequestNotification object:nil
                                                       queue:NSOperationQueue.mainQueue
                                                  usingBlock:^(__unused NSNotification *n) { [self show]; }];
}

@end
