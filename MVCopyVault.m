#import "MVCopyVault.h"
#import "MVStore.h"
#import <CommonCrypto/CommonDigest.h>
#import <ImageIO/ImageIO.h>

static NSString *const kMVCopyVaultUncategorized = @"Lưu trữ (CopyVault)";

@implementation MVCopyVault

+ (NSString *)findDirectory {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    for (NSString *root in @[@"", @"/var/jb"]) {
        for (NSString *p in @[@"/var/mobile/Library/CopyVault", @"/var/mobile/Library/Application Support/CopyVault",
                              @"/var/mobile/Library/Preferences/CopyVault", @"/var/mobile/Documents/CopyVault",
                              @"/var/mobile/CopyVault", @"/Library/CopyVault"])
            [candidates addObject:[root stringByAppendingString:p]];
    }
    for (NSString *c in candidates)
        if ([fm fileExistsAtPath:[c stringByAppendingPathComponent:@"CopyVault.plist"]]) return c;
    // look two levels down in the usual places
    for (NSString *base in @[@"/var/mobile/Library", @"/var/mobile/Documents", @"/var/jb/var/mobile/Library"]) {
        for (NSString *a in [fm contentsOfDirectoryAtPath:base error:nil] ?: @[]) {
            NSString *pa = [base stringByAppendingPathComponent:a];
            if ([fm fileExistsAtPath:[pa stringByAppendingPathComponent:@"CopyVault/CopyVault.plist"]])
                return [pa stringByAppendingPathComponent:@"CopyVault"];
        }
    }
    return nil;
}

static id MVReadPlist(NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
    if (!data) return nil;
    id o = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil];
    if (o) return o;
    // CopyVault sometimes stores control characters XML does not allow (e.g. 0x0B): clean and retry
    NSMutableData *m = [data mutableCopy];
    uint8_t *b = m.mutableBytes;
    for (NSUInteger i = 0; i < m.length; i++)
        if (b[i] < 0x20 && b[i] != 9 && b[i] != 10 && b[i] != 13) b[i] = (b[i] == 0x0B || b[i] == 0x0C) ? 10 : 32;
    return [NSPropertyListSerialization propertyListWithData:m options:0 format:NULL error:nil];
}

static NSDate *MVParseTime(NSString *s) {
    // "2026-12-06 19:58:41814" = seconds followed by 3 digits of milliseconds, local time
    static NSDateFormatter *f;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        f = [NSDateFormatter new];
        f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        f.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    });
    if (s.length < 19) return [NSDate date];
    NSDate *d = [f dateFromString:[s substringToIndex:19]];
    if (!d) return [NSDate date];
    if (s.length >= 22) d = [d dateByAddingTimeInterval:[[s substringWithRange:NSMakeRange(19, 3)] integerValue] / 1000.0];
    return d;
}

static NSString *MVImageExt(NSString *key, NSData *data) {
    NSString *k = key.lowercaseString;
    if ([k containsString:@"jpeg"] || [k containsString:@"jpg"]) return @"jpg";
    if ([k containsString:@"png"]) return @"png";
    if ([k containsString:@"heic"] || [k containsString:@"heif"]) return @"heic";
    if ([k containsString:@"gif"]) return @"gif";
    if ([k containsString:@"tiff"]) return @"tiff";
    if ([k containsString:@"webp"]) return @"webp";
    const uint8_t *b = data.bytes;
    if (data.length > 12) {
        if (b[0] == 0xFF && b[1] == 0xD8) return @"jpg";
        if (b[0] == 0x89 && b[1] == 'P') return @"png";
        if (b[0] == 'G' && b[1] == 'I') return @"gif";
        if (memcmp(b + 4, "ftyp", 4) == 0) return @"heic";
    }
    return nil;
}

static NSString *MVTextOf(NSDictionary *d) {
    for (NSString *k in @[@"public.utf8-plain-text", @"public.plain-text", @"public.text", @"public.utf16-plain-text"]) {
        id v = d[k];
        if ([v isKindOfClass:NSString.class] && [v length]) return v;
        if ([v isKindOfClass:NSData.class] && [v length]) {
            NSString *s = [[NSString alloc] initWithData:v encoding:NSUTF8StringEncoding];
            if (s.length) return s;
        }
    }
    return nil;
}

static NSString *MVURLOf(NSDictionary *d) {
    id v = d[@"public.url"];
    if ([v isKindOfClass:NSString.class]) return v;
    if ([v isKindOfClass:NSURL.class]) return [v absoluteString];
    if ([v isKindOfClass:NSData.class]) {
        id o = [NSPropertyListSerialization propertyListWithData:v options:0 format:NULL error:nil];
        if ([o isKindOfClass:NSArray.class] && [o count] && [[o firstObject] isKindOfClass:NSString.class]) return [o firstObject];
        NSString *s = [[NSString alloc] initWithData:v encoding:NSUTF8StringEncoding];
        if ([s hasPrefix:@"http"]) return s;
    }
    return nil;
}

static CGSize MVPixelSize(NSData *data) {
    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!src) return CGSizeZero;
    CGSize s = CGSizeZero;
    NSDictionary *p = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(src, 0, NULL));
    if (p) {
        s = CGSizeMake([p[(NSString *)kCGImagePropertyPixelWidth] doubleValue], [p[(NSString *)kCGImagePropertyPixelHeight] doubleValue]);
        NSInteger o = [p[(NSString *)kCGImagePropertyOrientation] integerValue];
        if (o >= 5 && o <= 8) s = CGSizeMake(s.height, s.width);
    }
    CFRelease(src);
    return s;
}

+ (NSArray<NSDictionary *> *)categoriesError:(NSString **)error {
    NSString *cv = [self findDirectory];
    if (!cv) { if (error) *error = @"Không tìm thấy thư mục CopyVault (CopyVault.plist)."; return nil; }
    NSDictionary *index = MVReadPlist([cv stringByAppendingPathComponent:@"CopyVault.plist"]);
    if (![index isKindOfClass:NSDictionary.class]) { if (error) *error = @"Không đọc được CopyVault.plist."; return nil; }
    NSMutableArray<NSString *> *order = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSNumber *> *counts = [NSMutableDictionary dictionary];
    NSUInteger uncat = 0;
    for (NSDictionary *e in [index[@"Archive"] isKindOfClass:NSArray.class] ? index[@"Archive"] : @[]) {
        if (![e isKindOfClass:NSDictionary.class]) continue;
        NSString *cat = [e[@"category"] isKindOfClass:NSString.class] ? e[@"category"] : @"";
        if (!cat.length) { uncat++; continue; }
        if (!counts[cat]) [order addObject:cat];
        counts[cat] = @(counts[cat].integerValue + 1);
    }
    [order sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) { return [a localizedStandardCompare:b]; }];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *c in order) [out addObject:@{ @"name": c, @"key": c, @"count": counts[c] }];
    if (uncat) [out addObject:@{ @"name": kMVCopyVaultUncategorized, @"key": kMVCopyVaultUncatKey, @"count": @(uncat) }];
    NSArray *hist = [index[@"History"] isKindOfClass:NSArray.class] ? index[@"History"] : @[];
    if (hist.count) [out addObject:@{ @"name": @"Lịch sử CopyVault", @"key": kMVCopyVaultHistoryKey, @"count": @(hist.count) }];
    return out;
}

+ (NSString *)importError:(NSString **)error { return [self importOnly:nil error:error]; }

+ (NSString *)importOnly:(NSSet<NSString *> *)only error:(NSString **)error {
    NSString *cv = [self findDirectory];
    if (!cv) { if (error) *error = @"Không tìm thấy thư mục CopyVault (CopyVault.plist)."; return nil; }
    NSDictionary *index = MVReadPlist([cv stringByAppendingPathComponent:@"CopyVault.plist"]);
    if (![index isKindOfClass:NSDictionary.class]) { if (error) *error = @"Không đọc được CopyVault.plist."; return nil; }

    MVStore *store = [MVStore shared];
    [store flushToDisk];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *stage = [[MVStore dataDirectory] stringByAppendingPathComponent:@".copyvault"];
    [fm removeItemAtPath:stage error:nil];
    [fm createDirectoryAtPath:stage withIntermediateDirectories:YES attributes:nil error:nil];

    NSMutableArray *folders = [NSMutableArray array];
    NSMutableDictionary<NSString *, NSString *> *folderByName = [NSMutableDictionary dictionary];
    NSMutableArray *items = [NSMutableArray array];
    NSMutableSet *seen = [NSMutableSet set];
    NSUInteger photos = 0, fullFiles = 0;

    for (NSString *section in @[@"Archive", @"History"]) {
        BOOL favorite = [section isEqualToString:@"Archive"];
        if (!favorite && only && ![only containsObject:kMVCopyVaultHistoryKey]) continue;
        NSArray *entries = [index[section] isKindOfClass:NSArray.class] ? index[section] : @[];
        NSString *sectionDir = [cv stringByAppendingPathComponent:section];
        for (NSDictionary *e in entries) {
            @autoreleasepool {
                if (![e isKindOfClass:NSDictionary.class]) continue;
                if (favorite && only) {
                    NSString *cat = [e[@"category"] isKindOfClass:NSString.class] ? e[@"category"] : @"";
                    if (![only containsObject:(cat.length ? cat : kMVCopyVaultUncatKey)]) continue;
                }
                NSString *uid = [e[@"unique"] isKindOfClass:NSString.class] && [e[@"unique"] length] ? e[@"unique"] : [NSUUID UUID].UUIDString;
                if ([seen containsObject:uid]) continue;
                [seen addObject:uid];
                NSString *type = e[@"type"];
                NSString *time = [e[@"time"] isKindOfClass:NSString.class] ? e[@"time"] : @"";
                NSDate *date = MVParseTime(time);

                // full content from Archive/<time>.plist (falls back to the index preview)
                NSDictionary *full = time.length ? MVReadPlist([sectionDir stringByAppendingFormat:@"/%@.plist", time]) : nil;
                NSArray *contents = [full isKindOfClass:NSDictionary.class] && [full[@"contents"] isKindOfClass:NSArray.class] ? full[@"contents"] : @[];
                if (contents.count) fullFiles++;

                NSMutableDictionary *it = [@{ @"uid": uid, @"date": date, @"pinned": @NO } mutableCopy];
                if ([e[@"bundleID"] length]) it[@"sourceApp"] = e[@"bundleID"];
                if ([e[@"notes"] isKindOfClass:NSString.class] && [e[@"notes"] length]) it[@"note"] = e[@"notes"];

                if ([type isEqualToString:@"img"]) {
                    NSMutableArray *names = [NSMutableArray array];
                    __block CC_SHA256_CTX ctx; CC_SHA256_Init(&ctx);
                    CGSize firstSize = CGSizeZero;
                    void (^add)(NSData *, NSString *) = ^(NSData *data, NSString *ext) {
                        NSString *name = [NSString stringWithFormat:@"%@-%lu.%@", uid, (unsigned long)names.count, ext];
                        if (![data writeToFile:[stage stringByAppendingPathComponent:name] atomically:NO]) return;
                        CC_SHA256_Update(&ctx, data.bytes, (CC_LONG)data.length);
                        [names addObject:name];
                    };
                    for (NSDictionary *c in contents) {
                        if (![c isKindOfClass:NSDictionary.class]) continue;
                        for (NSString *k in c) {
                            NSData *v = c[k];
                            if (![v isKindOfClass:NSData.class] || v.length < 64 || [k containsString:@"localidentifier"]) continue;
                            NSString *ext = MVImageExt(k, v);
                            if (!ext) continue;
                            if (!names.count) firstSize = MVPixelSize(v);
                            add(v, ext);
                            break;   // one photo per pasteboard item
                        }
                    }
                    if (!names.count && [e[@"previewData"] isKindOfClass:NSData.class] && [e[@"previewData"] length]) {
                        firstSize = MVPixelSize(e[@"previewData"]);
                        add(e[@"previewData"], @"jpg");
                    }
                    if (!names.count) continue;
                    unsigned char h[CC_SHA256_DIGEST_LENGTH]; CC_SHA256_Final(h, &ctx);
                    NSMutableString *hex = [NSMutableString string];
                    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", h[i]];
                    it[@"type"] = @2;
                    it[@"imageNames"] = names; it[@"imageName"] = names.firstObject; it[@"imageHash"] = hex;
                    if (firstSize.width > 0) { it[@"pw"] = @(firstSize.width); it[@"ph"] = @(firstSize.height); }
                    photos += names.count;
                } else {
                    NSString *text = nil;
                    BOOL isURL = [type isEqualToString:@"url"];
                    for (NSDictionary *c in contents) {
                        if (![c isKindOfClass:NSDictionary.class]) continue;
                        text = MVTextOf(c);
                        if (!text && isURL) text = MVURLOf(c);
                        if (text) break;
                    }
                    if (!text.length) text = [e[@"previewString"] isKindOfClass:NSString.class] ? e[@"previewString"] : nil;
                    if (![text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) continue;
                    it[@"type"] = @(isURL ? 1 : 0);
                    it[@"text"] = text;
                }

                if (favorite) {
                    NSString *cat = [e[@"category"] isKindOfClass:NSString.class] && [e[@"category"] length] ? e[@"category"] : kMVCopyVaultUncategorized;
                    NSString *fid = folderByName[cat];
                    if (!fid) {
                        fid = [NSUUID UUID].UUIDString;
                        folderByName[cat] = fid;
                        [folders addObject:@{ @"uid": fid, @"name": cat }];
                    }
                    it[@"folderID"] = fid;
                    it[@"favoritedAt"] = date;
                }
                [items addObject:it];
            }
        }
    }

    NSString *summary = [store importFolders:folders items:items imagesFrom:stage];
    [fm removeItemAtPath:stage error:nil];
    [MVStore log:@"CopyVault import: %lu items, %lu photos, %lu full files from %@", (unsigned long)items.count, (unsigned long)photos, (unsigned long)fullFiles, cv];
    return [NSString stringWithFormat:@"%@\n%lu ảnh gốc.", summary, (unsigned long)photos];
}

@end
