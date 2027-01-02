#import "KBStore.h"
#import <ImageIO/ImageIO.h>
#import "kbvn.h"

@implementation KBItem
- (NSString *)title {
    NSString *t = [self.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSRange nl = [t rangeOfString:@"\n"];
    if (nl.location != NSNotFound) t = [t substringToIndex:nl.location];
    if (t.length > 80) t = [t substringToIndex:80];
    if (!t.length) t = self.images.count ? [NSString stringWithFormat:@"%lu ảnh", (unsigned long)self.images.count] : @"(trống)";
    return t;
}
- (NSDictionary *)dict {
    NSMutableDictionary *d = [@{ @"uid": self.uid ?: @"", @"text": self.text ?: @"", @"date": self.date ?: NSDate.date } mutableCopy];
    if (self.folder) d[@"folder"] = self.folder;
    if (self.images.count) d[@"images"] = self.images;
    return d;
}
+ (instancetype)from:(NSDictionary *)d {
    if (![d isKindOfClass:NSDictionary.class]) return nil;
    KBItem *it = [KBItem new];
    it.uid = d[@"uid"] ?: NSUUID.UUID.UUIDString;
    it.text = [d[@"text"] isKindOfClass:NSString.class] ? d[@"text"] : @"";
    it.folder = [d[@"folder"] isKindOfClass:NSString.class] ? d[@"folder"] : nil;
    it.images = [d[@"images"] isKindOfClass:NSArray.class] ? d[@"images"] : @[];
    it.date = [d[@"date"] isKindOfClass:NSDate.class] ? d[@"date"] : NSDate.date;
    return it;
}
@end

@implementation KBFolder
@end

@implementation KBStore {
    NSURL *_root;
    NSDate *_loadedMTime;
    NSCache *_thumbs;
}

+ (instancetype)shared {
    static KBStore *s; static dispatch_once_t o;
    dispatch_once(&o, ^{ s = [KBStore new]; });
    return s;
}

- (instancetype)init {
    if ((self = [super init])) {
        NSFileManager *fm = NSFileManager.defaultManager;
        NSURL *g = [fm containerURLForSecurityApplicationGroupIdentifier:KB_GROUP];
        // thử ghi: bàn phím chưa bật "Cho phép truy cập đầy đủ" thì không ghi được vào nhóm
        if (g) {
            NSURL *probe = [g URLByAppendingPathComponent:@".probe"];
            if (![@"1" writeToURL:probe atomically:NO encoding:NSUTF8StringEncoding error:nil]) g = nil;
        }
        _sharedContainer = g != nil;
        _root = g ?: [fm URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
        [fm createDirectoryAtURL:[self imagesDir] withIntermediateDirectories:YES attributes:nil error:nil];
        _thumbs = [NSCache new];
        _thumbs.countLimit = 60;
        [self _load];
    }
    return self;
}

- (NSURL *)dataURL { return [_root URLByAppendingPathComponent:@"copykb.plist"]; }
- (NSURL *)imagesDir { return [_root URLByAppendingPathComponent:@"images" isDirectory:YES]; }

- (NSDate *)_mtime {
    return [[NSFileManager.defaultManager attributesOfItemAtPath:self.dataURL.path error:nil] fileModificationDate];
}

- (void)_load {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfURL:self.dataURL] ?: @{};
    _loadedMTime = [self _mtime];
    self.items = [NSMutableArray array];
    for (NSDictionary *x in ([d[@"items"] isKindOfClass:NSArray.class] ? d[@"items"] : @[])) { KBItem *it = [KBItem from:x]; if (it) [self.items addObject:it]; }
    self.folders = [NSMutableArray array];
    NSArray *fs = [d[@"folders"] isKindOfClass:NSArray.class] ? d[@"folders"] : nil;
    if (!fs) fs = @[ @{ @"uid": @"cc", @"name": @"CC" }, @{ @"uid": @"nc", @"name": @"NC" }, @{ @"uid": @"khach", @"name": @"Khách cần" } ];
    for (NSDictionary *x in fs) {
        if (![x isKindOfClass:NSDictionary.class]) continue;
        KBFolder *f = [KBFolder new]; f.uid = x[@"uid"]; f.name = x[@"name"];
        if (f.uid && f.name) [self.folders addObject:f];
    }
    self.snippets = [NSMutableArray array];
    NSArray *sn = [d[@"snippets"] isKindOfClass:NSArray.class] ? d[@"snippets"] : nil;
    if (!sn) sn = @[ @[ @"Dạ em chào anh/chị, căn này vẫn còn ạ 🏠", @"Anh/chị muốn xem nhà giờ nào để em hẹn chủ ạ?", @"Em gửi thêm ảnh thực tế anh/chị xem nhé 📸" ],
                     @[ @"Cọc 1 tháng, đóng 1 tháng, hợp đồng 1 năm ạ", @"Giá đã gồm phí dịch vụ, điện nước theo giá dân ạ" ],
                     @[ @"🏠 CHO THUÊ", @"📍 Địa chỉ: ", @"💰 Giá: ", @"📞 Liên hệ: " ], @[] ];
    for (NSUInteger i = 0; i < 4; i++) {
        NSArray *a = i < sn.count && [sn[i] isKindOfClass:NSArray.class] ? sn[i] : @[];
        [self.snippets addObject:[a mutableCopy]];
    }
    NSArray *nm = [d[@"snipNames"] isKindOfClass:NSArray.class] ? d[@"snipNames"] : @[ @"Chào khách", @"Chốt lịch", @"Đăng bài", @"Mẫu 4" ];
    self.snipNames = [NSMutableArray array];
    for (NSUInteger i = 0; i < 4; i++) [self.snipNames addObject:i < nm.count ? nm[i] : [NSString stringWithFormat:@"Mẫu %lu", (unsigned long)i + 1]];
    self.shortcuts = [([d[@"shortcuts"] isKindOfClass:NSDictionary.class] ? d[@"shortcuts"]
                       : @{ @"ko": @"không", @"dc": @"được", @"lhe": @"📞 Liên hệ em: ", @"xn": @"Xem nhà 24/7, báo trước giúp em ạ" }) mutableCopy];
    self.settings = [([d[@"settings"] isKindOfClass:NSDictionary.class] ? d[@"settings"] : @{}) mutableCopy];
}

- (void)reload {
    NSDate *m = [self _mtime];
    if (m && (!_loadedMTime || ![m isEqualToDate:_loadedMTime])) [self _load];
}

- (void)save {
    NSMutableArray *items = [NSMutableArray array];
    for (KBItem *it in self.items) [items addObject:[it dict]];
    NSMutableArray *fs = [NSMutableArray array];
    for (KBFolder *f in self.folders) [fs addObject:@{ @"uid": f.uid, @"name": f.name }];
    NSDictionary *d = @{ @"items": items, @"folders": fs, @"snippets": self.snippets, @"snipNames": self.snipNames,
                         @"shortcuts": self.shortcuts, @"settings": self.settings };
    [d writeToURL:self.dataURL atomically:YES];
    _loadedMTime = [self _mtime];
}

#pragma mark - Tin

- (NSArray<KBItem *> *)_sorted:(NSArray<KBItem *> *)a {
    return [a sortedArrayUsingComparator:^NSComparisonResult(KBItem *x, KBItem *y) { return [y.date compare:x.date]; }];
}
- (NSArray<KBItem *> *)history {
    return [self _sorted:[self.items filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"folder == nil"]]];
}
- (NSArray<KBItem *> *)itemsInFolder:(NSString *)fid {
    NSPredicate *p = fid ? [NSPredicate predicateWithFormat:@"folder == %@", fid] : [NSPredicate predicateWithFormat:@"folder != nil"];
    return [self _sorted:[self.items filteredArrayUsingPredicate:p]];
}
- (NSArray<KBItem *> *)search:(NSString *)q in:(NSArray<KBItem *> *)list {
    NSArray *words = [[KBStore fold:q] componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    NSMutableArray *out = [NSMutableArray array];
    for (KBItem *it in list) {
        NSString *t = [KBStore fold:it.text];
        BOOL ok = YES;
        for (NSString *w in words) if (w.length && [t rangeOfString:w].location == NSNotFound) { ok = NO; break; }
        if (ok) [out addObject:it];
    }
    return out;
}
- (KBFolder *)folderWithID:(NSString *)fid {
    for (KBFolder *f in self.folders) if ([f.uid isEqualToString:fid]) return f;
    return nil;
}

- (NSString *)_saveImage:(UIImage *)img {
    NSData *d = UIImageJPEGRepresentation(img, 0.85);
    if (!d) return nil;
    NSString *name = [NSUUID.UUID.UUIDString stringByAppendingString:@".jpg"];
    return [d writeToURL:[self.imagesDir URLByAppendingPathComponent:name] atomically:YES] ? name : nil;
}

- (KBItem *)addText:(NSString *)text images:(NSArray<UIImage *> *)images folder:(NSString *)fid {
    KBItem *it = [KBItem new];
    it.uid = NSUUID.UUID.UUIDString;
    it.text = text ?: @"";
    it.folder = fid;
    it.date = NSDate.date;
    NSMutableArray *names = [NSMutableArray array];
    for (UIImage *im in images) { NSString *n = [self _saveImage:im]; if (n) [names addObject:n]; }
    it.images = names;
    [self.items addObject:it];
    if (!fid) [self _trimHistory];
    [self save];
    return it;
}

- (void)_removeImagesOf:(KBItem *)it {
    for (NSString *n in it.images) [NSFileManager.defaultManager removeItemAtURL:[self.imagesDir URLByAppendingPathComponent:n] error:nil];
}

- (void)_trimHistory {
    NSArray *h = [self history];
    for (NSUInteger i = 300; i < h.count; i++) { [self _removeImagesOf:h[i]]; [self.items removeObject:h[i]]; }
}

- (void)deleteItem:(KBItem *)it {
    if (!it) return;
    [self _removeImagesOf:it];
    [self.items removeObject:it];
    [self save];
}
- (void)updateItem:(KBItem *)it text:(NSString *)text addImages:(NSArray<UIImage *> *)add removeImages:(NSArray<NSString *> *)remove {
    it.text = text ?: @"";
    NSMutableArray *names = [it.images mutableCopy] ?: [NSMutableArray array];
    for (NSString *n in remove) {
        [names removeObject:n];
        [NSFileManager.defaultManager removeItemAtURL:[self.imagesDir URLByAppendingPathComponent:n] error:nil];
    }
    for (UIImage *im in add) { NSString *n = [self _saveImage:im]; if (n) [names addObject:n]; }
    it.images = names;
    [self save];
}
- (void)clearHistory {
    for (KBItem *it in [self history]) { [self _removeImagesOf:it]; [self.items removeObject:it]; }
    [self save];
}
- (void)moveItem:(KBItem *)it toFolder:(NSString *)fid {
    it.folder = fid;
    it.date = NSDate.date;
    [self save];
}
- (KBItem *)mergeText:(KBItem *)t images:(KBItem *)i folder:(NSString *)fid {
    if (!t && !i) return nil;
    KBItem *n = [KBItem new];
    n.uid = NSUUID.UUID.UUIDString;
    n.text = t.text ?: i.text ?: @"";
    NSMutableArray *imgs = [NSMutableArray array];
    if (t.images.count) [imgs addObjectsFromArray:t.images];
    if (i && i != t) [imgs addObjectsFromArray:i.images ?: @[]];
    n.images = imgs;
    n.folder = fid;
    n.date = NSDate.date;
    if (t) [self.items removeObject:t];   // không xoá file ảnh: căn mới dùng lại
    if (i && i != t) [self.items removeObject:i];
    [self.items addObject:n];
    [self save];
    return n;
}

- (KBFolder *)suggestFolderForText:(NSString *)text {
    NSString *ft = [KBStore fold:text ?: @""];
    if (!ft.length) return nil;
    KBFolder *best = nil; NSUInteger bestLen = 0;
    NSArray *noise = @[ @"nc - ", @"nc-", @"nc ", @"cc - ", @"cc-", @"cc ", @"kdt ", @"kdt - ", @"- " ];
    BOOL saysCC = [ft containsString:@"chung cu"] || [ft containsString:@"can ho"] || [ft rangeOfString:@"\\bcc\\b" options:NSRegularExpressionSearch].location != NSNotFound;
    for (KBFolder *f in self.folders) {
        NSString *fn = [KBStore fold:f.name];
        BOOL isCC = [fn hasPrefix:@"cc"], isNC = [fn hasPrefix:@"nc"];
        NSString *core = fn;
        for (NSInteger r = 0; r < 3; r++) for (NSString *p in noise) if ([core hasPrefix:p]) core = [core substringFromIndex:p.length];
        core = [core stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (core.length < 3 || ![ft containsString:core]) continue;
        NSUInteger score = core.length * 10 + ((isCC && saysCC) || (isNC && !saysCC) ? 5 : 0);
        if (score > bestLen) { bestLen = score; best = f; }
    }
    return best;
}

- (KBFolder *)addFolder:(NSString *)name {
    KBFolder *f = [KBFolder new];
    f.uid = NSUUID.UUID.UUIDString; f.name = name;
    [self.folders addObject:f];
    [self save];
    return f;
}
- (void)deleteFolder:(KBFolder *)f {
    for (KBItem *it in [self itemsInFolder:f.uid]) { [self _removeImagesOf:it]; [self.items removeObject:it]; }
    [self.folders removeObject:f];
    [self save];
}

#pragma mark - Bộ nhớ tạm

- (BOOL)captureClipboard {
    UIPasteboard *pb = UIPasteboard.generalPasteboard;
    NSInteger cc = pb.changeCount;
    if (cc == [self intFor:@"lastCC" def:-1]) return NO;
    self.settings[@"lastCC"] = @(cc);
    NSArray<UIImage *> *imgs = pb.hasImages ? pb.images : nil;
    if (imgs.count > 10) imgs = [imgs subarrayWithRange:NSMakeRange(0, 10)];
    NSString *s = pb.hasStrings ? pb.string : nil;
    if (pb.hasURLs && !s.length) s = pb.URL.absoluteString;
    s = [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!s.length && !imgs.count) { [self save]; return NO; }
    KBItem *top = [self history].firstObject;
    if (!imgs.count && top && !top.images.count && [top.text isEqualToString:s]) { top.date = NSDate.date; [self save]; return NO; }
    [self addText:s ?: @"" images:imgs folder:nil];
    return YES;
}

- (void)markPasteboardSeen {
    self.settings[@"lastCC"] = @(UIPasteboard.generalPasteboard.changeCount);
    [self save];
}

#pragma mark - Ảnh

- (UIImage *)imageNamed:(NSString *)name {
    return [UIImage imageWithContentsOfFile:[self.imagesDir URLByAppendingPathComponent:name].path];
}
- (UIImage *)thumbNamed:(NSString *)name {
    if (!name) return nil;
    UIImage *c = [_thumbs objectForKey:name];
    if (c) return c;
    NSURL *u = [self.imagesDir URLByAppendingPathComponent:name];
    CGImageSourceRef src = CGImageSourceCreateWithURL((__bridge CFURLRef)u, NULL);
    if (!src) return nil;
    NSDictionary *o = @{ (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES, (id)kCGImageSourceThumbnailMaxPixelSize: @120,
                         (id)kCGImageSourceCreateThumbnailWithTransform: @YES };
    CGImageRef cg = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)o);
    CFRelease(src);
    if (!cg) return nil;
    UIImage *im = [UIImage imageWithCGImage:cg];
    CGImageRelease(cg);
    [_thumbs setObject:im forKey:name];
    return im;
}

#pragma mark - Cài đặt

- (BOOL)boolFor:(NSString *)key def:(BOOL)def { id v = self.settings[key]; return v ? [v boolValue] : def; }
- (NSInteger)intFor:(NSString *)key def:(NSInteger)def { id v = self.settings[key]; return v ? [v integerValue] : def; }
- (void)set:(id)value for:(NSString *)key { if (value) self.settings[key] = value; else [self.settings removeObjectForKey:key]; [self save]; }

#pragma mark - Tiện ích chữ

+ (NSString *)fold:(NSString *)s {
    NSMutableString *o = [NSMutableString stringWithCapacity:s.length];
    [s enumerateSubstringsInRange:NSMakeRange(0, s.length) options:NSStringEnumerationByComposedCharacterSequences
                       usingBlock:^(NSString *sub, NSRange r, NSRange er, BOOL *stop) {
        NSString *pre = sub.precomposedStringWithCanonicalMapping;
        if (pre.length == 1) {
            uint32_t c = [pre characterAtIndex:0];
            uint32_t f = kbvn_fold(c);
            unichar u = (unichar)f;
            [o appendString:[NSString stringWithCharacters:&u length:1].lowercaseString];
        } else [o appendString:sub.lowercaseString];
    }];
    return o;
}

+ (NSArray<NSString *> *)phonesIn:(NSString *)text {
    if (!text.length) return @[];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"(?:\\+?84|0)(?:[\\s.\\-]?\\d){8,10}" options:0 error:nil];
    NSMutableArray *out = [NSMutableArray array];
    for (NSTextCheckingResult *m in [re matchesInString:text options:0 range:NSMakeRange(0, text.length)]) {
        NSString *d = [[[text substringWithRange:m.range] componentsSeparatedByCharactersInSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet] componentsJoinedByString:@""];
        if ([d hasPrefix:@"84"]) d = [@"0" stringByAppendingString:[d substringFromIndex:2]];
        if (d.length == 10 && [d hasPrefix:@"0"] && ![out containsObject:d]) [out addObject:d];
    }
    return out;
}

static NSString *KBWords(NSString *s, BOOL titleCase) {
    NSLocale *vi = [NSLocale localeWithLocaleIdentifier:@"vi_VN"];
    NSMutableString *o = [s mutableCopy];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:titleCase ? @"\\S+" : @"(^|[.!?…]\\s+|\\n\\s*)(\\S+)" options:0 error:nil];
    for (NSTextCheckingResult *m in [[re matchesInString:s options:0 range:NSMakeRange(0, s.length)] reverseObjectEnumerator]) {
        NSRange r = titleCase ? m.range : [m rangeAtIndex:2];
        NSString *w = [s substringWithRange:r];
        if ([w rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet].location != NSNotFound) continue;   // 2PN, 5tr: giữ nguyên
        if (titleCase && ([w hasPrefix:@"http"] || [w containsString:@"@"] || [w hasPrefix:@"#"])) continue;
        NSRange f = [w rangeOfComposedCharacterSequenceAtIndex:0];
        NSString *first = [[w substringWithRange:f] uppercaseStringWithLocale:vi];
        NSString *rest = [w substringFromIndex:NSMaxRange(f)];
        if (titleCase) rest = [rest lowercaseStringWithLocale:vi];
        [o replaceCharactersInRange:r withString:[first stringByAppendingString:rest]];
    }
    return o;
}

static NSString *KBTidy(NSString *s, BOOL dropBlank) {
    NSMutableArray *lines = [NSMutableArray array];
    NSRegularExpression *sp = [NSRegularExpression regularExpressionWithPattern:@"[ \\t\\u00A0\\u2009\\u200B]+" options:0 error:nil];
    s = [s stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
    for (NSString *ln in [s componentsSeparatedByString:@"\n"]) {
        NSString *t = [sp stringByReplacingMatchesInString:ln options:0 range:NSMakeRange(0, ln.length) withTemplate:@" "];
        t = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (!t.length && (dropBlank || !lines.count || ![lines.lastObject length])) continue;
        [lines addObject:t];
    }
    while (lines.count && ![lines.lastObject length]) [lines removeLastObject];
    return [lines componentsJoinedByString:@"\n"];
}

+ (NSString *)transform:(NSString *)s mode:(NSString *)mode {
    NSLocale *vi = [NSLocale localeWithLocaleIdentifier:@"vi_VN"];
    if ([mode isEqualToString:@"up"]) return [s uppercaseStringWithLocale:vi];
    if ([mode isEqualToString:@"low"]) return [s lowercaseStringWithLocale:vi];
    if ([mode isEqualToString:@"title"]) return KBWords(s, YES);
    if ([mode isEqualToString:@"sent"]) return KBWords([s lowercaseStringWithLocale:vi], NO);
    if ([mode isEqualToString:@"tidy"]) return KBTidy(s, NO);
    if ([mode isEqualToString:@"nolines"]) return KBTidy(s, YES);
    return s;
}
@end
