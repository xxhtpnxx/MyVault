#import "MVPhotoEnhance.h"
#import <CoreImage/CoreImage.h>
#import <ImageIO/ImageIO.h>
#import "MVStore.h"
#import "MVSnapshot.h"
#import "MVToast.h"

static CIContext *MVPECtx(void) {
    static CIContext *c;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ c = [CIContext contextWithOptions:@{ kCIContextUseSoftwareRenderer: @NO }]; });
    return c;
}

static CIImage *MVPEApply(CIImage *ci, NSInteger level) {
    if (!ci) return nil;
    level = MAX(1, MIN(3, level));
    // 1) bộ tự chỉnh của iOS (cân màu, phơi sáng, vùng tối) — bỏ khử mắt đỏ
    for (CIFilter *f in [ci autoAdjustmentFiltersWithOptions:@{ kCIImageAutoAdjustRedEye: @NO }]) {
        [f setValue:ci forKey:kCIInputImageKey];
        if (f.outputImage) ci = f.outputImage;
    }
    // 2) thêm theo mức: sáng hơn, kéo vùng tối, màu tươi (ảnh nhà / phòng thường chụp thiếu sáng)
    // mức nhẹ tay hơn: kéo vùng tối mạnh làm nổi hạt / nhoè ảnh
    double ev[] = { 0, 0.08, 0.18, 0.3 }, sh[] = { 0, 0.12, 0.22, 0.35 }, vib[] = { 0, 0.10, 0.18, 0.26 };
    CIFilter *e = [CIFilter filterWithName:@"CIExposureAdjust"];
    [e setValue:ci forKey:kCIInputImageKey]; [e setValue:@(ev[level]) forKey:kCIInputEVKey];
    if (e.outputImage) ci = e.outputImage;
    CIFilter *h = [CIFilter filterWithName:@"CIHighlightShadowAdjust"];
    [h setValue:ci forKey:kCIInputImageKey]; [h setValue:@(sh[level]) forKey:@"inputShadowAmount"]; [h setValue:@0.92 forKey:@"inputHighlightAmount"];
    if (h.outputImage) ci = h.outputImage;
    CIFilter *v = [CIFilter filterWithName:@"CIVibrance"];
    [v setValue:ci forKey:kCIInputImageKey]; [v setValue:@(vib[level]) forKey:@"inputAmount"];
    if (v.outputImage) ci = v.outputImage;
    return ci;
}

@implementation MVPhotoEnhance

+ (UIImage *)enhance:(UIImage *)img level:(NSInteger)level {
    if (!img) return nil;
    CIImage *ci = img.CIImage ?: (img.CGImage ? [CIImage imageWithCGImage:img.CGImage] : nil);
    if (!ci) return img;
    CGRect ext = ci.extent;
    ci = MVPEApply(ci, level);
    CGImageRef cg = [MVPECtx() createCGImage:ci fromRect:ext];
    if (!cg) return img;
    UIImage *out = [UIImage imageWithCGImage:cg scale:img.scale orientation:img.imageOrientation];
    CGImageRelease(cg);
    return out;
}

+ (NSData *)enhanceFile:(NSString *)path level:(NSInteger)level {
    CIImage *ci = [CIImage imageWithContentsOfURL:[NSURL fileURLWithPath:path] options:@{ kCIImageApplyOrientationProperty: @YES }];
    if (!ci) return nil;
    CGRect ext = ci.extent;
    CIImage *out = [MVPEApply(ci, level) imageByCroppingToRect:ext];
    // giữ đúng không gian màu của ảnh gốc (P3 của iPhone) — không bị nhạt / bệt màu
    CGColorSpaceRef cs = ci.colorSpace ?: CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    BOOL own = ci.colorSpace == NULL;
    NSData *data = nil;
    if ([path.pathExtension.lowercaseString isEqualToString:@"png"]) {   // ảnh chụp màn hình: không nén mất chất lượng
        data = [MVPECtx() PNGRepresentationOfImage:out format:kCIFormatRGBA8 colorSpace:cs options:@{}];
    } else {
        data = [MVPECtx() JPEGRepresentationOfImage:out colorSpace:cs
            options:@{ (__bridge NSString *)kCGImageDestinationLossyCompressionQuality: @0.97 }];
    }
    if (own) CGColorSpaceRelease(cs);
    return data;
}

static NSString *MVPEImageDir(void)  { return [[MVStore dataDirectory] stringByAppendingPathComponent:@"images"]; }
static NSString *MVPEBackupDir(void) { return [[MVStore dataDirectory] stringByAppendingPathComponent:@"images-goc"]; }

// tin đã làm sáng (giữ mãi, kể cả khi ảnh gốc đã xoá sau 30 ngày) — chỉ SpringBoard ghi
static NSString *MVPEDonePath(void) { return [[MVStore dataDirectory] stringByAppendingPathComponent:@"enhanced.plist"]; }
static NSMutableSet<NSString *> *MVPEDone(void) {
    static NSMutableSet *s;
    if (!s) { NSArray *a = [NSArray arrayWithContentsOfFile:MVPEDonePath()]; s = [NSMutableSet setWithArray:[a isKindOfClass:NSArray.class] ? a : @[]]; }
    return s;
}
static void MVPEDoneSave(void) { [MVPEDone().allObjects writeToFile:MVPEDonePath() atomically:YES]; }
static BOOL MVPEHasBackup(MVItem *item) {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *name in item.imageNames ?: (item.imageName ? @[ item.imageName ] : @[]))
        if ([fm fileExistsAtPath:[MVPEBackupDir() stringByAppendingPathComponent:name]]) return YES;
    return NO;
}
static NSArray<MVItem *> *MVPEFavoritePhotoItems(void) {
    MVStore *st = [MVStore shared];
    NSMutableArray *out = [NSMutableArray array];
    for (MVItem *i in st.items) {
        if (!i.folderID || !i.imageCount) continue;
        MVFolder *f = [st folderWithID:i.folderID];
        if (!f || [st isFolderLocked:f]) continue;
        [out addObject:i];
    }
    return out;
}

static void MVPEPurgeOld(void) {                 // ảnh gốc giữ 30 ngày
    NSFileManager *fm = [NSFileManager defaultManager];
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:-30 * 86400];
    for (NSString *f in [fm contentsOfDirectoryAtPath:MVPEBackupDir() error:nil]) {
        NSString *p = [MVPEBackupDir() stringByAppendingPathComponent:f];
        NSDate *d = [fm attributesOfItemAtPath:p error:nil].fileModificationDate;
        if (d && [d compare:limit] == NSOrderedAscending) [fm removeItemAtPath:p error:nil];
    }
}

static void MVPEDropThumbs(MVItem *item) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *td = [[MVStore dataDirectory] stringByAppendingPathComponent:@"thumbs"];
    for (NSUInteger k = 0; k < MAX((NSUInteger)1, item.imageCount); k++) {
        NSString *name = k ? [NSString stringWithFormat:@"%@-%lu.jpg", item.uid, (unsigned long)k] : [item.uid stringByAppendingString:@".jpg"];
        [fm removeItemAtPath:[td stringByAppendingPathComponent:name] error:nil];
    }
    [MVSnapshot dropClientThumbsForUID:item.uid count:item.imageCount];
    [[MVStore shared] thumbnailPathForItem:item];
}

+ (void)enhanceItemUIDs:(NSArray<NSString *> *)uids level:(NSInteger)level done:(void (^)(NSUInteger))done {
    [self enhanceItemUIDs:uids level:level only:nil done:done];
}

+ (void)enhanceItemUIDs:(NSArray<NSString *> *)uids level:(NSInteger)level only:(NSArray<NSNumber *> *)only done:(void (^)(NSUInteger))done {
    if (![only isKindOfClass:NSArray.class] || !only.count) only = nil;
    MVStore *st = [MVStore shared];
    NSMutableArray *items = [NSMutableArray array];
    for (NSString *u in uids) { MVItem *i = [st itemWithUID:u]; if (i.imageCount) [items addObject:i]; }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        [fm createDirectoryAtPath:MVPEBackupDir() withIntermediateDirectories:YES attributes:nil error:nil];
        MVPEPurgeOld();
        NSUInteger n = 0;
        for (MVItem *item in items) {
            NSArray *names = item.imageNames ?: (item.imageName ? @[ item.imageName ] : @[]);
            for (NSUInteger k = 0; k < names.count; k++) {
                if (only && ![only containsObject:@(k)]) continue;   // chỉ các ảnh đã chọn
                NSString *name = names[k];
                @autoreleasepool {
                    NSString *p = [MVPEImageDir() stringByAppendingPathComponent:name];
                    NSString *bak = [MVPEBackupDir() stringByAppendingPathComponent:name];
                    // làm lại nhiều lần: luôn làm từ ảnh gốc (không chồng hiệu ứng)
                    NSString *src = [fm fileExistsAtPath:bak] ? bak : p;
                    NSData *jpg = [self enhanceFile:src level:level];
                    if (!jpg) continue;
                    if (![fm fileExistsAtPath:bak]) [fm copyItemAtPath:p toPath:bak error:nil];
                    [fm setAttributes:@{ NSFileModificationDate: [NSDate date] } ofItemAtPath:bak error:nil];
                    if ([jpg writeToFile:p atomically:YES]) n++;
                }
            }
            MVPEDropThumbs(item);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            for (MVItem *i in items) [MVPEDone() addObject:i.uid];
            MVPEDoneSave();
            [st touchItemsForRefresh];
            if (done) done(n);
        });
    });
}

+ (NSUInteger)restoreItemUID:(NSString *)uid {
    MVItem *item = [[MVStore shared] itemWithUID:uid];
    if (!item.imageCount) return 0;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSUInteger n = 0;
    for (NSString *name in item.imageNames ?: (item.imageName ? @[ item.imageName ] : @[])) {
        NSString *bak = [MVPEBackupDir() stringByAppendingPathComponent:name];
        if (![fm fileExistsAtPath:bak]) continue;
        NSString *p = [MVPEImageDir() stringByAppendingPathComponent:name];
        [fm removeItemAtPath:p error:nil];
        if ([fm moveItemAtPath:bak toPath:p error:nil]) n++;
    }
    if (n) { MVPEDropThumbs(item); [[MVStore shared] touchItemsForRefresh]; }
    if (n && [MVPEDone() containsObject:uid]) { [MVPEDone() removeObject:uid]; MVPEDoneSave(); }
    return n;
}

+ (void)restoreAllDone:(void (^)(NSUInteger, NSUInteger))done {
    NSUInteger photos = 0, items = 0;
    for (MVItem *i in [MVStore shared].items) {
        if (!i.imageCount || !MVPEHasBackup(i)) continue;
        NSUInteger n = [self restoreItemUID:i.uid];
        if (n) { photos += n; items++; }
    }
    if (done) done(photos, items);
}

+ (void)confirmRestoreAllFrom:(UIViewController *)host {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"↩ Lấy lại ảnh gốc tất cả"
        message:@"Mọi tin đã làm sáng trong 30 ngày qua sẽ trở về ảnh gốc như lúc chép." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Lấy lại" style:UIAlertActionStyleDestructive handler:^(id _) {
        MVStore *st = [MVStore shared];
        if (st.isClient) [st sendCommand:@{ @"op": @"unenhanceAll" }];
        else [MVPhotoEnhance restoreAllDone:^(NSUInteger n, NSUInteger it) { MVPEReportRestore(n, it); }];
    }]];
    [host presentViewController:a animated:YES completion:nil];
}

+ (void)enhanceAllFavoritesLevel:(NSInteger)level done:(void (^)(NSUInteger, NSUInteger, NSUInteger))done {
    NSMutableArray *uids = [NSMutableArray array];
    NSUInteger skipped = 0;
    for (MVItem *i in MVPEFavoritePhotoItems()) {
        if ([MVPEDone() containsObject:i.uid] || MVPEHasBackup(i)) { skipped++; continue; }
        [uids addObject:i.uid];
    }
    if (!uids.count) { if (done) done(0, 0, skipped); return; }
    NSUInteger count = uids.count;
    [self enhanceItemUIDs:uids level:level done:^(NSUInteger n) { if (done) done(n, count, skipped); }];
}

void MVPEReportAll(NSUInteger photos, NSUInteger items, NSUInteger skipped) {
    NSString *t = items ? [NSString stringWithFormat:@"✨ Đã làm sáng %lu ảnh (%lu tin)%@", (unsigned long)photos, (unsigned long)items,
                              skipped ? [NSString stringWithFormat:@" · bỏ qua %lu tin đã làm", (unsigned long)skipped] : @""]
                        : [NSString stringWithFormat:@"✨ Tất cả %lu tin ảnh Yêu thích đã được làm sáng rồi", (unsigned long)skipped];
    [MVToast showCopyText:t images:0];
}

void MVPEReportRestore(NSUInteger photos, NSUInteger items) {
    [MVToast showCopyText:photos ? [NSString stringWithFormat:@"↩ Đã lấy lại %lu ảnh gốc (%lu tin)", (unsigned long)photos, (unsigned long)items]
                                 : @"Không còn ảnh gốc nào để lấy lại (quá 30 ngày hoặc chưa làm sáng)" images:0];
}

#pragma mark - Xem trước (bảng)

+ (void)presentAllFavoritesFrom:(UIViewController *)host {
    [self _present:MVPEFavoritePhotoItems() from:host all:YES only:nil];
}

+ (void)presentForItems:(NSArray *)items from:(UIViewController *)host { [self _present:items from:host all:NO only:nil]; }
+ (void)presentForItem:(id)item indexes:(NSArray<NSNumber *> *)idx from:(UIViewController *)host {
    if (!item) return;
    [self _present:@[ item ] from:host all:NO only:idx.count ? idx : nil];
}

+ (void)_present:(NSArray *)items from:(UIViewController *)host all:(BOOL)all only:(NSArray<NSNumber *> *)only {
    NSMutableArray<MVItem *> *list = [NSMutableArray array];
    NSUInteger photos = 0;
    for (MVItem *i in items) if ([i isKindOfClass:MVItem.class] && i.imageCount) { [list addObject:i]; photos += i.imageCount; }
    if (!list.count) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Làm sáng ảnh" message:@"Không có tin ảnh nào ở đây." preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [host presentViewController:a animated:YES completion:nil];
        return;
    }
    UIViewController *vc = [UIViewController new];
    vc.view.backgroundColor = UIColor.systemBackgroundColor;
    vc.title = only ? [NSString stringWithFormat:@"✨ Làm sáng %lu ảnh đã chọn", (unsigned long)only.count]
             : all ? [NSString stringWithFormat:@"✨ Tất cả Yêu thích · %lu tin", (unsigned long)list.count]
             : list.count == 1 ? @"✨ Làm sáng ảnh" : [NSString stringWithFormat:@"✨ Làm sáng %lu ảnh · %lu tin", (unsigned long)photos, (unsigned long)list.count];
    MVStore *st0 = [MVStore shared];
    NSUInteger firstIdx = only ? only.firstObject.unsignedIntegerValue : 0;
    UIImage *thumb = st0.isClient ? [list.firstObject imageAtIndex:firstIdx]                     // trong app: ảnh nhỏ
                                  : [UIImage imageWithContentsOfFile:[st0 thumbnailPathForItem:list.firstObject]];

    UIImageView *before = [UIImageView new], *after = [UIImageView new];
    for (UIImageView *iv in @[ before, after ]) { iv.contentMode = UIViewContentModeScaleAspectFit; iv.clipsToBounds = YES; iv.layer.cornerRadius = 8; }
    before.image = thumb;
    UILabel *lb = [UILabel new], *la = [UILabel new];
    lb.text = @"Trước"; la.text = @"Sau";
    for (UILabel *l in @[ lb, la ]) { l.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold]; l.textColor = UIColor.secondaryLabelColor; l.textAlignment = NSTextAlignmentCenter; }
    UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[ @"Nhẹ", @"Vừa", @"Mạnh" ]];
    seg.selectedSegmentIndex = 1;
    void (^update)(void) = ^{ after.image = [MVPhotoEnhance enhance:thumb level:seg.selectedSegmentIndex + 1]; };
    update();
    [seg addAction:[UIAction actionWithHandler:^(id _) { update(); }] forControlEvents:UIControlEventValueChanged];

    UILabel *note = [UILabel new];
    note.numberOfLines = 0; note.font = [UIFont systemFontOfSize:12]; note.textColor = UIColor.secondaryLabelColor;
    note.text = all ? [NSString stringWithFormat:@"Làm sáng ảnh của %lu tin trong mọi thư mục Yêu thích. Tin đã làm sáng trước đó tự bỏ qua, thư mục có khoá PIN không đụng tới. Chạy ngầm, xong sẽ báo.\nẢnh gốc giữ 30 ngày — nhấn giữ tin › ↩ Lấy lại ảnh gốc.", (unsigned long)list.count]
                    : @"Ảnh trong tin được thay bằng ảnh đã làm sáng (ảnh trong app Ảnh không đổi). Ảnh gốc giữ 30 ngày — nhấn giữ tin › ↩ Lấy lại ảnh gốc.";

    UIButton *go = [UIButton buttonWithType:UIButtonTypeSystem];
    [go setTitle:(all ? @"✨ Làm sáng (bỏ qua tin đã làm)" : @"✨ Làm sáng") forState:UIControlStateNormal];
    go.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightBold];
    go.backgroundColor = UIColor.systemBlueColor; [go setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    go.layer.cornerRadius = 12;
    __weak UIViewController *wvc = vc;
    [go addAction:[UIAction actionWithHandler:^(id _) {
        NSInteger level = seg.selectedSegmentIndex + 1;
        NSMutableArray *uids = [NSMutableArray array];
        for (MVItem *i in list) [uids addObject:i.uid];
        MVStore *st = [MVStore shared];
        if (all) {
            if (st.isClient) [st sendCommand:@{ @"op": @"enhanceAllFav", @"level": @(level) }];
            else [MVPhotoEnhance enhanceAllFavoritesLevel:level done:^(NSUInteger n, NSUInteger it, NSUInteger sk) { MVPEReportAll(n, it, sk); }];
            [MVToast showCopyText:@"✨ Đang làm sáng ảnh Yêu thích… xong sẽ báo" images:0];
            [wvc dismissViewControllerAnimated:YES completion:nil];
            return;
        }
        if (st.isClient) [st sendCommand:@{ @"op": @"enhance", @"uids": uids, @"level": @(level), @"idx": only ?: @[] }];
        else [MVPhotoEnhance enhanceItemUIDs:uids level:level only:only done:^(NSUInteger n) {
            [MVToast showCopyText:[NSString stringWithFormat:@"✨ Đã làm sáng %lu ảnh", (unsigned long)n] images:0];
        }];
        [wvc dismissViewControllerAnimated:YES completion:nil];
    }] forControlEvents:UIControlEventTouchUpInside];

    UIStackView *pics = [[UIStackView alloc] initWithArrangedSubviews:@[
        [[UIStackView alloc] initWithArrangedSubviews:@[ lb, before ]], [[UIStackView alloc] initWithArrangedSubviews:@[ la, after ]] ]];
    for (UIStackView *s in pics.arrangedSubviews) { s.axis = UILayoutConstraintAxisVertical; s.spacing = 4; }
    pics.distribution = UIStackViewDistributionFillEqually; pics.spacing = 8;
    UIStackView *col = [[UIStackView alloc] initWithArrangedSubviews:@[ pics, seg, note, go ]];
    col.axis = UILayoutConstraintAxisVertical; col.spacing = 14;
    col.translatesAutoresizingMaskIntoConstraints = NO;
    [vc.view addSubview:col];
    UILayoutGuide *g = vc.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [col.topAnchor constraintEqualToAnchor:g.topAnchor constant:12],
        [col.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:16],
        [col.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-16],
        [before.heightAnchor constraintEqualToConstant:230], [after.heightAnchor constraintEqualToConstant:230],
        [go.heightAnchor constraintEqualToConstant:50],
    ]];
    vc.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose primaryAction:[UIAction actionWithHandler:^(id _) {
        [wvc dismissViewControllerAnimated:YES completion:nil];
    }] ];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    if (@available(iOS 15.0, *)) { nav.sheetPresentationController.detents = @[ UISheetPresentationControllerDetent.largeDetent ]; }
    [host presentViewController:nav animated:YES completion:nil];
}

@end
