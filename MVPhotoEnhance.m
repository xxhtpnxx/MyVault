#import "MVPhotoEnhance.h"
#import <CoreImage/CoreImage.h>
#import <ImageIO/ImageIO.h>
#import "MVStore.h"
#import "MVSnapshot.h"
#import "MVToast.h"
#import <objc/message.h>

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

// ---- Tuỳ chọn: bright 0 tắt / 1–3 · sharp 0 tắt / 1–3 · denoise khử nhiễu trước khi làm nét · fb chuẩn Facebook ----
static NSInteger MVPEOpt(NSDictionary *o, NSString *k) { id v = o[k]; return [v respondsToSelector:@selector(integerValue)] ? [v integerValue] : 0; }

NSDictionary *MVPEOptionsFromLevel(NSInteger level) { return @{ @"bright": @(MAX(1, MIN(3, level))) }; }

// Làm nét chỉ kênh độ sáng (CISharpenLuminance): viền không bị lem / viền màu
static CIImage *MVPESharpen(CIImage *ci, double amount, double radius) {
    CIFilter *s = [CIFilter filterWithName:@"CISharpenLuminance"];
    if (!s) return ci;
    [s setValue:ci forKey:kCIInputImageKey];
    [s setValue:@(amount) forKey:kCIInputSharpnessKey];
    if ([s.inputKeys containsObject:kCIInputRadiusKey]) [s setValue:@(radius) forKey:kCIInputRadiusKey];
    return s.outputImage ?: ci;
}

// Thứ tự: làm sáng → khử nhiễu → thu về 2048px (Facebook) → làm nét. Trả về ảnh đã cắt đúng khung mới.
// scaleHint: ảnh xem trước nhỏ hơn ảnh thật bao nhiêu lần (để bán kính làm nét trông giống ảnh thật)
static CIImage *MVPEApplyOptions(CIImage *ci, NSDictionary *o, double scaleHint) {
    if (!ci) return nil;
    CGRect ext = ci.extent;
    NSInteger bright = MVPEOpt(o, @"bright"), sharp = MVPEOpt(o, @"sharp");
    BOOL denoise = MVPEOpt(o, @"denoise") != 0, fb = MVPEOpt(o, @"fb") != 0;
    if (bright > 0) ci = [MVPEApply(ci, bright) imageByCroppingToRect:ext];
    if (denoise && (sharp > 0 || fb)) {               // hạt nhiễu (phòng tối / vừa làm sáng): khử trước, làm nét sau
        CIFilter *n = [CIFilter filterWithName:@"CINoiseReduction"];
        [n setValue:ci forKey:kCIInputImageKey];
        [n setValue:@0.025 forKey:@"inputNoiseLevel"];
        [n setValue:@0.35 forKey:kCIInputSharpnessKey];
        if (n.outputImage) ci = [n.outputImage imageByCroppingToRect:ext];
    }
    if (fb) {                                         // Facebook nén lại ảnh > 2048px: tự thu về đúng 2048px
        CGFloat side = MAX(ext.size.width, ext.size.height);
        if (side > 2048) {
            CGFloat k = 2048.0 / side;
            CIFilter *l = [CIFilter filterWithName:@"CILanczosScaleTransform"];
            [l setValue:[ci imageByClampingToExtent] forKey:kCIInputImageKey];
            [l setValue:@(k) forKey:kCIInputScaleKey];
            [l setValue:@1.0 forKey:kCIInputAspectRatioKey];
            ext = CGRectIntegral(CGRectMake(ext.origin.x * k, ext.origin.y * k, ext.size.width * k, ext.size.height * k));
            if (l.outputImage) ci = [l.outputImage imageByCroppingToRect:ext];
        }
    }
    // nét: Nhẹ / Vừa / Mạnh; Chuẩn Facebook có sẵn nét nhẹ sau khi thu (nếu không chọn mức cao hơn)
    double amt[] = { 0, 0.30, 0.50, 0.75 }, rad[] = { 0, 1.2, 1.6, 2.0 };
    NSInteger lv = MAX(sharp, fb ? 1 : 0);
    if (lv > 0) {
        double r = MAX(0.5, rad[MIN(lv, 3)] / MAX(1.0, scaleHint));
        ci = [MVPESharpen(ci, amt[MIN(lv, 3)] * (fb && !sharp ? 0.8 : 1.0), r) imageByCroppingToRect:ext];
    }
    return [ci imageByCroppingToRect:ext];
}

@implementation MVPhotoEnhance
+ (UIImage *)adjust:(UIImage *)img light:(NSInteger)light color:(NSInteger)color {
    if (!img.CGImage || (light <= 0 && color <= 0)) return img;
    CIImage *ci = [CIImage imageWithCGImage:img.CGImage];
    CGRect ext = ci.extent;
    NSArray<CIFilter *> *autos = [ci autoAdjustmentFiltersWithOptions:@{ kCIImageAutoAdjustRedEye: @NO }];
    if (light > 0) {   // ☀️ chỉ độ sáng: đường cong sáng + vùng tối của iOS, thêm phơi sáng theo mức (không đụng màu)
        light = MIN(light, 3);
        for (CIFilter *f in autos) {
            NSString *n = f.name;
            if (![n isEqualToString:@"CIToneCurve"] && ![n isEqualToString:@"CIHighlightShadowAdjust"]) continue;
            [f setValue:ci forKey:kCIInputImageKey]; if (f.outputImage) ci = f.outputImage;
        }
        double ev[] = { 0, 0.08, 0.18, 0.3 }, sh[] = { 0, 0.12, 0.22, 0.35 };
        CIFilter *e = [CIFilter filterWithName:@"CIExposureAdjust"];
        [e setValue:ci forKey:kCIInputImageKey]; [e setValue:@(ev[light]) forKey:kCIInputEVKey];
        if (e.outputImage) ci = e.outputImage;
        CIFilter *h = [CIFilter filterWithName:@"CIHighlightShadowAdjust"];
        [h setValue:ci forKey:kCIInputImageKey]; [h setValue:@(sh[light]) forKey:@"inputShadowAmount"]; [h setValue:@0.92 forKey:@"inputHighlightAmount"];
        if (h.outputImage) ci = h.outputImage;
    }
    if (color > 0) {   // 🎨 chỉ màu: 1 cân màu (khử ám) · 2 tươi · 3 tươi đậm
        color = MIN(color, 3);
        for (CIFilter *f in autos) {   // cân trắng / da của iOS
            if (![f.name isEqualToString:@"CIFaceBalance"] && ![f.name isEqualToString:@"CITemperatureAndTint"] && ![f.name isEqualToString:@"CIWhitePointAdjust"]) continue;
            [f setValue:ci forKey:kCIInputImageKey]; if (f.outputImage) ci = f.outputImage;
        }
        double vib[] = { 0, 0.08, 0.2, 0.34 }, sat[] = { 1, 1.0, 1.06, 1.14 };
        CIFilter *v = [CIFilter filterWithName:@"CIVibrance"];
        [v setValue:ci forKey:kCIInputImageKey]; [v setValue:@(vib[color]) forKey:@"inputAmount"];
        if (v.outputImage) ci = v.outputImage;
        if (sat[color] != 1.0) {
            CIFilter *c = [CIFilter filterWithName:@"CIColorControls"];
            [c setValue:ci forKey:kCIInputImageKey]; [c setValue:@(sat[color]) forKey:kCIInputSaturationKey];
            if (c.outputImage) ci = c.outputImage;
        }
    }
    CGImageRef cg = [MVPECtx() createCGImage:[ci imageByCroppingToRect:ext] fromRect:ext];
    if (!cg) return img;
    UIImage *out = [UIImage imageWithCGImage:cg scale:img.scale orientation:UIImageOrientationUp];
    CGImageRelease(cg);
    return out;
}

+ (UIImage *)enhance:(UIImage *)img level:(NSInteger)level {
    return [self enhance:img options:MVPEOptionsFromLevel(level) scaleHint:1];
}

+ (UIImage *)enhance:(UIImage *)img options:(NSDictionary *)opts scaleHint:(double)hint {
    if (!img) return nil;
    CIImage *ci = img.CIImage ?: (img.CGImage ? [CIImage imageWithCGImage:img.CGImage] : nil);
    if (!ci) return img;
    ci = MVPEApplyOptions(ci, opts, hint);
    CGRect ext = ci.extent;
    CGImageRef cg = [MVPECtx() createCGImage:ci fromRect:ext];
    if (!cg) return img;
    UIImage *out = [UIImage imageWithCGImage:cg scale:img.scale orientation:img.imageOrientation];
    CGImageRelease(cg);
    return out;
}

+ (NSData *)enhanceFile:(NSString *)path level:(NSInteger)level {
    return [self enhanceFile:path options:MVPEOptionsFromLevel(level)];
}

+ (NSData *)enhanceFile:(NSString *)path options:(NSDictionary *)opts {
    CIImage *ci = [CIImage imageWithContentsOfURL:[NSURL fileURLWithPath:path] options:@{ kCIImageApplyOrientationProperty: @YES }];
    if (!ci) return nil;
    CIImage *out = MVPEApplyOptions(ci, opts, 1);
    if (CGRectIsEmpty(out.extent) || CGRectIsInfinite(out.extent)) return nil;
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
    [self enhanceItemUIDs:uids options:MVPEOptionsFromLevel(level) only:only done:done];
}

+ (void)enhanceItemUIDs:(NSArray<NSString *> *)uids options:(NSDictionary *)opts only:(NSArray<NSNumber *> *)only done:(void (^)(NSUInteger))done {
    if (![opts isKindOfClass:NSDictionary.class]) opts = MVPEOptionsFromLevel(2);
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
                    NSData *jpg = [self enhanceFile:src options:opts];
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
    [self enhanceAllFavoritesOptions:MVPEOptionsFromLevel(level) done:done];
}

+ (void)enhanceAllFavoritesOptions:(NSDictionary *)opts done:(void (^)(NSUInteger, NSUInteger, NSUInteger))done {
    NSMutableArray *uids = [NSMutableArray array];
    NSUInteger skipped = 0;
    for (MVItem *i in MVPEFavoritePhotoItems()) {
        if ([MVPEDone() containsObject:i.uid] || MVPEHasBackup(i)) { skipped++; continue; }
        [uids addObject:i.uid];
    }
    if (!uids.count) { if (done) done(0, 0, skipped); return; }
    NSUInteger count = uids.count;
    [self enhanceItemUIDs:uids options:opts only:nil done:^(NSUInteger n) { if (done) done(n, count, skipped); }];
}

void MVPEReportAll(NSUInteger photos, NSUInteger items, NSUInteger skipped) {
    NSString *t = items ? [NSString stringWithFormat:@"✨ Đã làm sáng %lu ảnh (%lu tin)%@", (unsigned long)photos, (unsigned long)items,
                              skipped ? [NSString stringWithFormat:@" · bỏ qua %lu tin đã làm", (unsigned long)skipped] : @""]
                        : [NSString stringWithFormat:@"✨ Tất cả %lu tin ảnh Yêu thích đã được làm sáng rồi", (unsigned long)skipped];
    [MVToast showMessage:t];
}

// "✨ Đã làm sáng / làm nét / chuẩn Facebook n ảnh"
void MVPEReportDone(NSDictionary *o, NSUInteger n) {
    NSMutableArray *what = [NSMutableArray array];
    if ([o[@"bright"] integerValue]) [what addObject:@"làm sáng"];
    if ([o[@"sharp"] integerValue]) [what addObject:[o[@"denoise"] boolValue] ? @"khử nhiễu + làm nét" : @"làm nét"];
    if ([o[@"fb"] boolValue]) [what addObject:@"chuẩn Facebook"];
    NSString *w = what.count ? [what componentsJoinedByString:@", "] : @"xử lý";
    [MVToast showMessage:[NSString stringWithFormat:@"✨ Đã %@ %lu ảnh", w, (unsigned long)n]];
}

void MVPEReportRestore(NSUInteger photos, NSUInteger items) {
    [MVToast showMessage:photos ? [NSString stringWithFormat:@"↩ Đã lấy lại %lu ảnh gốc (%lu tin)", (unsigned long)photos, (unsigned long)items]
                                : @"Không còn ảnh gốc nào để lấy lại (quá 30 ngày hoặc chưa làm sáng)"];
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
    vc.title = only ? [NSString stringWithFormat:@"✨ %lu ảnh đã chọn", (unsigned long)only.count]
             : all ? [NSString stringWithFormat:@"✨ Tất cả Yêu thích · %lu tin", (unsigned long)list.count]
             : list.count == 1 ? @"✨ Làm sáng · làm nét" : [NSString stringWithFormat:@"✨ %lu ảnh · %lu tin", (unsigned long)photos, (unsigned long)list.count];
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
    // ---- Làm sáng (Tắt / Nhẹ / Vừa / Mạnh) · Làm nét (công tắc + mức) · Khử nhiễu · Chuẩn Facebook — nhớ lựa chọn lần trước ----
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    NSInteger b0 = [ud objectForKey:@"MVPEBright"] ? [ud integerForKey:@"MVPEBright"] : 2;
    NSInteger s0 = [ud objectForKey:@"MVPESharp"] ? [ud integerForKey:@"MVPESharp"] : 2;
    UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[ @"Tắt", @"Nhẹ", @"Vừa", @"Mạnh" ]];
    seg.selectedSegmentIndex = MAX(0, MIN(3, b0));
    UISegmentedControl *sharpSeg = [[UISegmentedControl alloc] initWithItems:@[ @"Nhẹ", @"Vừa", @"Mạnh" ]];
    sharpSeg.selectedSegmentIndex = MAX(0, MIN(2, s0 - 1));
    UISwitch *sharpSw = [UISwitch new], *noiseSw = [UISwitch new], *fbSw = [UISwitch new];
    sharpSw.on = [ud boolForKey:@"MVPESharpOn"];
    noiseSw.on = [ud boolForKey:@"MVPEDenoise"];
    fbSw.on = [ud boolForKey:@"MVPEFacebook"];
    UIView *(^row)(NSString *, NSString *, UIView *) = ^UIView *(NSString *title, NSString *sub, UIView *ctl) {
        UILabel *t = [UILabel new];
        t.numberOfLines = 0;
        NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:title
            attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold], NSForegroundColorAttributeName: UIColor.labelColor }];
        if (sub.length) [a appendAttributedString:[[NSAttributedString alloc] initWithString:[@"\n" stringByAppendingString:sub]
            attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:12], NSForegroundColorAttributeName: UIColor.secondaryLabelColor }]];
        t.attributedText = a;
        [ctl setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [ctl setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        UIStackView *r = [[UIStackView alloc] initWithArrangedSubviews:@[ t, ctl ]];
        r.alignment = UIStackViewAlignmentCenter; r.spacing = 10;
        return r;
    };
    UILabel *brightTitle = [UILabel new];
    brightTitle.text = @"Làm sáng"; brightTitle.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    UIView *sharpRow = row(@"Làm nét", @"Chỉ làm nét độ sáng: viền không lem màu", sharpSw);
    UIView *noiseRow = row(@"Khử nhiễu trước khi làm nét", @"Ảnh phòng tối / vừa làm sáng bị nổi hạt", noiseSw);
    UIView *fbRow = row(@"Chuẩn đăng Facebook", @"Thu về đúng 2048px rồi làm nét nhẹ: FB không nén lại, đăng lên vẫn nét", fbSw);
    UIButton *go = [UIButton buttonWithType:UIButtonTypeSystem];
    NSDictionary *(^opts)(void) = ^NSDictionary *{
        return @{ @"bright": @(seg.selectedSegmentIndex), @"sharp": @(sharpSw.on ? sharpSeg.selectedSegmentIndex + 1 : 0),
                  @"denoise": @(noiseSw.on), @"fb": @(fbSw.on) };
    };
    // ảnh xem trước nhỏ hơn ảnh thật: bán kính làm nét thu nhỏ theo, nhìn giống kết quả thật
    CGFloat thumbSide = MAX(thumb.size.width, thumb.size.height) * thumb.scale;
    double hint = thumbSide > 0 ? MAX(1.0, 2048.0 / thumbSide) : 1.0;
    void (^update)(void) = ^{
        sharpSeg.enabled = sharpSw.on;
        noiseSw.enabled = sharpSw.on || fbSw.on;
        NSDictionary *o = opts();
        [ud setInteger:seg.selectedSegmentIndex forKey:@"MVPEBright"];
        [ud setInteger:sharpSeg.selectedSegmentIndex + 1 forKey:@"MVPESharp"];
        [ud setBool:sharpSw.on forKey:@"MVPESharpOn"];
        [ud setBool:noiseSw.on forKey:@"MVPEDenoise"];
        [ud setBool:fbSw.on forKey:@"MVPEFacebook"];
        BOOL any = [o[@"bright"] integerValue] || [o[@"sharp"] integerValue] || [o[@"fb"] boolValue];
        go.enabled = any;
        go.alpha = any ? 1 : 0.4;
        after.image = any ? [MVPhotoEnhance enhance:thumb options:o scaleHint:hint] : thumb;
    };
    for (UIControl *c in @[ seg, sharpSeg, sharpSw, noiseSw, fbSw ])
        [c addAction:[UIAction actionWithHandler:^(id _) { update(); }] forControlEvents:UIControlEventValueChanged];

    UILabel *note = [UILabel new];
    note.numberOfLines = 0; note.font = [UIFont systemFontOfSize:12]; note.textColor = UIColor.secondaryLabelColor;
    note.text = all ? [NSString stringWithFormat:@"Làm sáng ảnh của %lu tin trong mọi thư mục Yêu thích. Tin đã làm sáng trước đó tự bỏ qua, thư mục có khoá PIN không đụng tới. Chạy ngầm, xong sẽ báo.\nẢnh gốc giữ 30 ngày — nhấn giữ tin › ↩ Lấy lại ảnh gốc.", (unsigned long)list.count]
                    : @"Ảnh trong tin được thay bằng ảnh đã làm sáng (ảnh trong app Ảnh không đổi). Ảnh gốc giữ 30 ngày — nhấn giữ tin › ↩ Lấy lại ảnh gốc.";

    [go setTitle:(all ? @"✨ Áp dụng (bỏ qua tin đã làm)" : @"✨ Áp dụng") forState:UIControlStateNormal];
    go.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightBold];
    go.backgroundColor = UIColor.systemBlueColor; [go setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    go.layer.cornerRadius = 12;
    __weak UIViewController *wvc = vc;
    [go addAction:[UIAction actionWithHandler:^(id _) {
        NSDictionary *o = opts();
        NSInteger level = MAX(1, seg.selectedSegmentIndex);   // bản cũ của SpringBoard chỉ hiểu "level"
        NSMutableArray *uids = [NSMutableArray array];
        for (MVItem *i in list) [uids addObject:i.uid];
        MVStore *st = [MVStore shared];
        if (all) {
            if (st.isClient) [st sendCommand:@{ @"op": @"enhanceAllFav", @"level": @(level), @"opts": o }];
            else [MVPhotoEnhance enhanceAllFavoritesOptions:o done:^(NSUInteger n, NSUInteger it, NSUInteger sk) { MVPEReportAll(n, it, sk); }];
            [MVToast showMessage:@"✨ Đang xử lý ảnh Yêu thích… xong sẽ báo"];
            [wvc dismissViewControllerAnimated:YES completion:nil];
            return;
        }
        if (st.isClient) [st sendCommand:@{ @"op": @"enhance", @"uids": uids, @"level": @(level), @"idx": only ?: @[], @"opts": o }];
        else [MVPhotoEnhance enhanceItemUIDs:uids options:o only:only done:^(NSUInteger n) { MVPEReportDone(o, n); }];
        [wvc dismissViewControllerAnimated:YES completion:nil];
    }] forControlEvents:UIControlEventTouchUpInside];

    UIStackView *pics = [[UIStackView alloc] initWithArrangedSubviews:@[
        [[UIStackView alloc] initWithArrangedSubviews:@[ lb, before ]], [[UIStackView alloc] initWithArrangedSubviews:@[ la, after ]] ]];
    for (UIStackView *s in pics.arrangedSubviews) { s.axis = UILayoutConstraintAxisVertical; s.spacing = 4; }
    pics.distribution = UIStackViewDistributionFillEqually; pics.spacing = 8;
    UIStackView *col = [[UIStackView alloc] initWithArrangedSubviews:@[ pics, brightTitle, seg, sharpRow, sharpSeg, noiseRow, fbRow, note, go ]];
    col.axis = UILayoutConstraintAxisVertical; col.spacing = 12;
    [col setCustomSpacing:4 afterView:brightTitle];
    [col setCustomSpacing:6 afterView:sharpRow];
    col.translatesAutoresizingMaskIntoConstraints = NO;
    UIScrollView *scroll = [UIScrollView new];   // nhiều lựa chọn: cuộn được trên máy màn hình nhỏ
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.alwaysBounceVertical = YES;
    [vc.view addSubview:scroll];
    [scroll addSubview:col];
    UILayoutGuide *g = vc.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:g.topAnchor], [scroll.bottomAnchor constraintEqualToAnchor:g.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:g.leadingAnchor], [scroll.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [col.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:12],
        [col.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-16],
        [col.leadingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.leadingAnchor constant:16],
        [col.trailingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.trailingAnchor constant:-16],
        [before.heightAnchor constraintEqualToConstant:200], [after.heightAnchor constraintEqualToConstant:200],
        [go.heightAnchor constraintEqualToConstant:50],
    ]];
    update();
    vc.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose primaryAction:[UIAction actionWithHandler:^(id _) {
        [wvc dismissViewControllerAnimated:YES completion:nil];
    }] ];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    if (@available(iOS 15.0, *)) { nav.sheetPresentationController.detents = @[ UISheetPresentationControllerDetent.largeDetent ]; }
    [host presentViewController:nav animated:YES completion:nil];
}

@end

// ================= ✨ XoalogoHTPN =================
static NSString *const kXLInbox = @"/var/mobile/Library/XoalogoInbox";
static NSString *const kXLReturn = @"/var/mobile/Library/XoalogoReturn";
@implementation MVPhotoEnhance (Xoalogo)
+ (NSString *)sendItemUID:(NSString *)uid toXoalogoFrom:(NSString *)bundle {
    MVItem *item = [[MVStore shared] itemWithUID:uid];
    NSArray *names = item.imageNames ?: (item.imageName ? @[ item.imageName ] : @[]);
    if (!names.count) return @"Tin này không có ảnh";
    id ws = ((id (*)(id, SEL))objc_msgSend)(NSClassFromString(@"LSApplicationWorkspace"), NSSelectorFromString(@"defaultWorkspace"));
    SEL inst = NSSelectorFromString(@"applicationIsInstalled:");
    if ([ws respondsToSelector:inst] && !((BOOL (*)(id, SEL, id))objc_msgSend)(ws, inst, @"com.htpn.xoalogohtpn")) return @"Chưa cài app XoalogoHTPN";
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *ts = [NSString stringWithFormat:@"%013.0f", NSDate.date.timeIntervalSince1970 * 1000];
    NSString *tmp = [kXLInbox stringByAppendingPathComponent:[@"tmp-cp" stringByAppendingString:ts]];
    [fm createDirectoryAtPath:tmp withIntermediateDirectories:YES attributes:@{ NSFilePosixPermissions: @0777 } error:nil];
    [fm setAttributes:@{ NSFilePosixPermissions: @0777 } ofItemAtPath:kXLInbox error:nil];
    NSUInteger n = 0;
    for (NSUInteger k = 0; k < names.count; k++) {
        NSString *src = [MVPEImageDir() stringByAppendingPathComponent:names[k]];
        NSString *ext = [names[k] pathExtension].length ? [names[k] pathExtension] : @"jpg";
        NSString *dst = [tmp stringByAppendingPathComponent:[NSString stringWithFormat:@"cp~%@~%lu.%@", uid, (unsigned long)k, ext]];
        if ([fm copyItemAtPath:src toPath:dst error:nil]) n++;
    }
    if (!n) { [fm removeItemAtPath:tmp error:nil]; return @"Không đọc được ảnh của tin"; }
    // ghi nhớ app đang dùng để XoalogoHTPN có nút quay lại
    NSString *rd = [kXLReturn stringByAppendingPathComponent:uid];
    [fm createDirectoryAtPath:rd withIntermediateDirectories:YES attributes:@{ NSFilePosixPermissions: @0777 } error:nil];
    [fm setAttributes:@{ NSFilePosixPermissions: @0777 } ofItemAtPath:kXLReturn error:nil];
    [(bundle ?: @"") writeToFile:[rd stringByAppendingPathComponent:@"from.txt"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [fm moveItemAtPath:tmp toPath:[kXLInbox stringByAppendingPathComponent:[@"cp" stringByAppendingString:ts]] error:nil];
    SEL open = NSSelectorFromString(@"openApplicationWithBundleID:");
    if ([ws respondsToSelector:open]) ((BOOL (*)(id, SEL, id))objc_msgSend)(ws, open, @"com.htpn.xoalogohtpn");
    return nil;
}
+ (void)collectXoalogoReturns {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSFileManager *fm = NSFileManager.defaultManager;
        [fm createDirectoryAtPath:MVPEBackupDir() withIntermediateDirectories:YES attributes:nil error:nil];
        NSUInteger photos = 0; NSMutableArray<MVItem *> *items = [NSMutableArray array];
        for (NSString *uid in [fm contentsOfDirectoryAtPath:kXLReturn error:nil]) @autoreleasepool {
            NSString *rd = [kXLReturn stringByAppendingPathComponent:uid];
            NSArray *files = [fm contentsOfDirectoryAtPath:rd error:nil];
            BOOL any = NO;
            for (NSString *f in files) if (![f hasPrefix:@"tmp"] && ![f isEqualToString:@"from.txt"] && [f.stringByDeletingPathExtension integerValue] >= 0 && f.pathExtension.length) { any = YES; break; }
            if (!any) continue;
            MVItem *item = [[MVStore shared] itemWithUID:uid];
            NSArray *names = item.imageNames ?: (item.imageName ? @[ item.imageName ] : @[]);
            NSUInteger got = 0;
            for (NSString *f in files) {
                if ([f hasPrefix:@"tmp"] || [f isEqualToString:@"from.txt"] || !f.pathExtension.length) continue;
                NSString *fp = [rd stringByAppendingPathComponent:f];
                NSInteger k = [f.stringByDeletingPathExtension integerValue];
                if (k >= 0 && (NSUInteger)k < names.count) @autoreleasepool {
                    UIImage *im = [UIImage imageWithContentsOfFile:fp];
                    NSData *jpg = im ? UIImageJPEGRepresentation(im, 0.92) : nil;
                    NSString *p = [MVPEImageDir() stringByAppendingPathComponent:names[k]];
                    NSString *bak = [MVPEBackupDir() stringByAppendingPathComponent:names[k]];
                    if (jpg) {
                        if (![fm fileExistsAtPath:bak]) [fm copyItemAtPath:p toPath:bak error:nil];   // ảnh gốc: lấy lại được
                        [fm setAttributes:@{ NSFileModificationDate: [NSDate date] } ofItemAtPath:bak error:nil];
                        if ([jpg writeToFile:p atomically:YES]) got++;
                    }
                }
                [fm removeItemAtPath:fp error:nil];
            }
            if (got && item) { photos += got; [items addObject:item]; MVPEDropThumbs(item); }
        }
        if (!photos) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            [[MVStore shared] touchItemsForRefresh];
            [MVToast showMessage:[NSString stringWithFormat:@"✨ Đã nhận %lu ảnh đã sửa từ XoalogoHTPN · %lu tin\\n↩ Nhấn giữ ✨ ở tin để lấy lại ảnh gốc", (unsigned long)photos, (unsigned long)items.count]];
        });
    });
}
@end

