#import "MVBackup.h"
#import "MVStore.h"
#import "MVShared.h"
#import "MVKhach.h"

// Settings that must stay with the device
static NSSet *MVDevicePrefKeys(void) {
    return [NSSet setWithArray:@[@"licenseKey", @"licenseStatus", @"deviceCode", @"trialStart", @"lastSeen"]];
}

#pragma mark - Minimal tar (ustar) writer / reader

static void MVOctal(char *field, size_t len, unsigned long long value) {
    snprintf(field, len, "%0*llo", (int)len - 1, value);
}

static NSData *MVTarHeader(NSString *name, unsigned long long size) {
    char h[512];
    memset(h, 0, sizeof h);
    const char *n = name.fileSystemRepresentation;
    strncpy(h, n, 99);
    memcpy(h + 100, "0000644", 7);
    memcpy(h + 108, "0000000", 7);
    memcpy(h + 116, "0000000", 7);
    MVOctal(h + 124, 12, size);
    MVOctal(h + 136, 12, (unsigned long long)[[NSDate date] timeIntervalSince1970]);
    h[156] = '0';
    memcpy(h + 257, "ustar", 6);
    memcpy(h + 263, "00", 2);
    memset(h + 148, ' ', 8);
    unsigned int sum = 0;
    for (int i = 0; i < 512; i++) sum += (unsigned char)h[i];
    snprintf(h + 148, 8, "%06o", sum);
    h[155] = ' ';
    return [NSData dataWithBytes:h length:512];
}

static void MVTarAdd(NSFileHandle *out, NSString *name, NSData *data) {
    [out writeData:MVTarHeader(name, data.length)];
    [out writeData:data];
    NSUInteger pad = (512 - data.length % 512) % 512;
    if (pad) [out writeData:[NSMutableData dataWithLength:pad]];
}

static unsigned long long MVParseOctal(const char *f, size_t len) {
    unsigned long long v = 0;
    for (size_t i = 0; i < len && f[i]; i++) {
        if (f[i] == ' ') continue;
        if (f[i] < '0' || f[i] > '7') break;
        v = v * 8 + (unsigned long long)(f[i] - '0');
    }
    return v;
}

@implementation MVBackup

+ (NSArray<NSString *> *)allParts { return @[ @"tin", @"anh", @"khach", @"script", @"hopdong", @"caidat" ]; }

// Phần nào của cài đặt thuộc nhóm nào (cài đặt nằm chung 1 chỗ, sao lưu thì tách ra)
static NSString *MVPartOfPref(NSString *k) {
    if ([k hasPrefix:@"khach"]) return @"khach";
    if ([k hasPrefix:@"script"]) return @"script";
    if ([k hasPrefix:@"hopDong"] || [k hasPrefix:@"hd"] || [k hasPrefix:@"duyet"]) return @"hopdong";
    return @"caidat";
}
// Thư mục file đi kèm từng phần: tên gọi trong bản sao lưu -> chỗ thật trên máy
static NSDictionary<NSString *, NSString *> *MVFileRoots(void) {
    NSString *d = [MVStore dataDirectory];
    return @{ @"Scripts":     [d stringByAppendingPathComponent:@"Scripts"],
              @"KhachPhotos": @"/var/mobile/Library/CopyHTPN/KhachPhotos",
              @"HopDongMau":  @"/var/mobile/Library/CopyHTPN/HopDongMau",
              @"HopDong":     @"/var/mobile/Library/CopyHTPN/HopDong" };
}
static NSString *MVPartOfRoot(NSString *alias) {
    if ([alias isEqualToString:@"Scripts"]) return @"script";
    if ([alias isEqualToString:@"KhachPhotos"]) return @"khach";
    return @"hopdong";
}

+ (NSString *)createBackupError:(NSString **)error {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *backups = [[MVStore dataDirectory] stringByAppendingPathComponent:@"Backups"];
    [fm createDirectoryAtPath:backups withIntermediateDirectories:YES attributes:nil error:nil];
    // keep only the 3 newest backups
    NSArray *old = [[[fm contentsOfDirectoryAtPath:backups error:nil]
                     filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"self BEGINSWITH 'CopyHTPN-2' AND self ENDSWITH '.copyhtpn'"]]
                    sortedArrayUsingSelector:@selector(compare:)];
    for (NSUInteger i = 0; i + 2 < old.count; i++)
        [fm removeItemAtPath:[backups stringByAppendingPathComponent:old[i]] error:nil];
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"yyyy-MM-dd_HH-mm";
    NSString *path = [backups stringByAppendingFormat:@"/CopyHTPN-%@.copyhtpn", [f stringFromDate:[NSDate date]]];
    return [self writeBackupParts:[NSSet setWithArray:[self allParts]] toPath:path error:error] ? path : nil;
}

+ (BOOL)writeBackupParts:(NSSet<NSString *> *)parts toPath:(NSString *)path error:(NSString **)error {
    MVStore *store = [MVStore shared];
    [store flushToDisk];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dir = [MVStore dataDirectory];
    NSString *part = [path stringByAppendingString:@".part"];
    [fm removeItemAtPath:part error:nil];
    [fm createDirectoryAtPath:[path stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:nil];
    [fm createFileAtPath:part contents:nil attributes:nil];
    NSFileHandle *out = [NSFileHandle fileHandleForWritingAtPath:part];
    if (!out) { if (error) *error = @"Không tạo được file sao lưu."; return NO; }

    BOOL tin = [parts containsObject:@"tin"];
    NSArray *items = tin ? ([NSArray arrayWithContentsOfFile:[dir stringByAppendingPathComponent:@"history.plist"]] ?: @[]) : nil;
    NSArray *folders = tin ? ([NSArray arrayWithContentsOfFile:[dir stringByAppendingPathComponent:@"folders.plist"]] ?: @[]) : nil;
    NSMutableDictionary *prefs = [NSMutableDictionary dictionary];
    CFStringRef domain = (__bridge CFStringRef)kMVPrefsDomain;
    CFArrayRef keys = CFPreferencesCopyKeyList(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    if (keys) {
        for (NSString *k in (__bridge NSArray *)keys) {
            if ([MVDevicePrefKeys() containsObject:k] || ![parts containsObject:MVPartOfPref(k)]) continue;
            CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)k, domain);
            if (v) prefs[k] = CFBridgingRelease(v);
        }
        CFRelease(keys);
    }
    // file đi kèm (script, ảnh khách, hợp đồng): đánh số, tên thật ghi trong files.plist
    NSMutableArray *files = [NSMutableArray array], *filePaths = [NSMutableArray array];
    NSDictionary *roots = MVFileRoots();
    for (NSString *alias in roots) {
        if (![parts containsObject:MVPartOfRoot(alias)]) continue;
        NSString *root = roots[alias];
        NSDirectoryEnumerator *en = [fm enumeratorAtPath:root];
        for (NSString *rel in en) {
            if ([rel.lastPathComponent hasPrefix:@"."]) continue;
            NSString *full = [root stringByAppendingPathComponent:rel];
            BOOL isDir = NO;
            if (![fm fileExistsAtPath:full isDirectory:&isDir] || isDir) continue;
            [files addObject:[alias stringByAppendingPathComponent:rel]];
            [filePaths addObject:full];
        }
    }

    NSData *(^plist)(id) = ^NSData *(id o) {
        return [NSPropertyListSerialization dataWithPropertyList:o format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    };
    MVTarAdd(out, @"manifest.plist", plist(@{ @"app": @"CopyHTPN", @"format": @2, @"created": [NSDate date],
                                              @"parts": parts.allObjects,
                                              @"items": @(items.count), @"folders": @(folders.count) }));
    if (tin) {
        MVTarAdd(out, @"history.plist", plist(items));
        MVTarAdd(out, @"folders.plist", plist(folders));
    }
    MVTarAdd(out, @"prefs.plist", plist(prefs));
    MVTarAdd(out, @"files.plist", plist(files));
    for (NSUInteger i = 0; i < filePaths.count; i++) @autoreleasepool {
        NSData *d = [NSData dataWithContentsOfFile:filePaths[i] options:NSDataReadingMappedIfSafe error:nil];
        MVTarAdd(out, [NSString stringWithFormat:@"f/%lu", (unsigned long)i], d ?: [NSData data]);
    }
    if ([parts containsObject:@"anh"]) {
        NSString *imgDir = [dir stringByAppendingPathComponent:@"images"];
        for (NSString *name in [fm contentsOfDirectoryAtPath:imgDir error:nil]) {
            if ([name hasPrefix:@"."]) continue;
            @autoreleasepool {
                NSData *d = [NSData dataWithContentsOfFile:[imgDir stringByAppendingPathComponent:name]
                                                   options:NSDataReadingMappedIfSafe error:nil];
                if (d) MVTarAdd(out, [@"images/" stringByAppendingString:name], d);
            }
        }
    }
    [out writeData:[NSMutableData dataWithLength:1024]]; // end of archive
    [out closeFile];
    [fm removeItemAtPath:path error:nil];
    if (![fm moveItemAtPath:part toPath:path error:nil]) { if (error) *error = @"Không ghi được file sao lưu."; return NO; }
    return YES;
}

+ (NSString *)createFolderBackup:(NSString *)folderUID inDirectory:(NSString *)directory error:(NSString **)error {
    MVStore *store = [MVStore shared];
    // read the store on the main thread, write the file wherever we are
    __block MVFolder *top = nil;
    NSMutableArray *folders = [NSMutableArray array], *items = [NSMutableArray array], *images = [NSMutableArray array];
    void (^collect)(void) = ^{
        top = [store folderWithID:folderUID];
        if (!top) return;
        [folders addObject:[top dictionary]];
        NSMutableSet *ids = [NSMutableSet setWithObject:top.uid];
        for (MVFolder *c in [store childrenOfFolder:top]) { [folders addObject:[c dictionary]]; [ids addObject:c.uid]; }
        // a sub-folder exported alone becomes a top-level folder on the other phone
        NSMutableDictionary *first = [folders[0] mutableCopy];
        [first removeObjectForKey:@"parentID"];
        folders[0] = first;
        for (MVItem *i in store.items) {
            if (!i.folderID || ![ids containsObject:i.folderID]) continue;
            [items addObject:[i dictionary]];
            [images addObjectsFromArray:i.imageNames ?: (i.imageName ? @[i.imageName] : @[])];
        }
    };
    if ([NSThread isMainThread]) collect(); else dispatch_sync(dispatch_get_main_queue(), collect);
    if (!top) { if (error) *error = @"Không tìm thấy thư mục."; return nil; }
    [store flushToDisk];

    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *safe = [[top.name componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/\\:*?\"<>|"]] componentsJoinedByString:@"-"];
    NSString *path = [directory stringByAppendingFormat:@"/%@.copyhtpn", safe.length ? safe : @"ThuMuc"];
    NSString *part = [path stringByAppendingString:@".part"];
    [fm removeItemAtPath:part error:nil];
    [fm createFileAtPath:part contents:nil attributes:nil];
    NSFileHandle *out = [NSFileHandle fileHandleForWritingAtPath:part];
    if (!out) { if (error) *error = @"Không tạo được file."; return nil; }
    NSData *(^plist)(id) = ^NSData *(id o) {
        return [NSPropertyListSerialization dataWithPropertyList:o format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    };
    MVTarAdd(out, @"manifest.plist", plist(@{ @"app": @"CopyHTPN", @"format": @1, @"kind": @"folder", @"name": top.name,
                                              @"created": [NSDate date], @"items": @(items.count), @"folders": @(folders.count) }));
    MVTarAdd(out, @"history.plist", plist(items));
    MVTarAdd(out, @"folders.plist", plist(folders));
    NSString *imgDir = [[MVStore dataDirectory] stringByAppendingPathComponent:@"images"];
    for (NSString *name in images) @autoreleasepool {
        NSData *d = [NSData dataWithContentsOfFile:[imgDir stringByAppendingPathComponent:name] options:NSDataReadingMappedIfSafe error:nil];
        if (d) MVTarAdd(out, [@"images/" stringByAppendingString:name], d);
    }
    [out writeData:[NSMutableData dataWithLength:1024]];
    [out closeFile];
    [fm removeItemAtPath:path error:nil];
    [fm moveItemAtPath:part toPath:path error:nil];
    return path;
}

+ (BOOL)isFolderBackup:(NSString *)path {
    NSFileHandle *in = [NSFileHandle fileHandleForReadingAtPath:path];
    NSData *hd = [in readDataOfLength:512];
    if (hd.length < 512) { [in closeFile]; return NO; }
    unsigned long long size = MVParseOctal((const char *)hd.bytes + 124, 12);
    NSData *data = size < 65536 ? [in readDataOfLength:(NSUInteger)size] : nil;
    [in closeFile];
    NSDictionary *m = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil] : nil;
    return [m isKindOfClass:NSDictionary.class] && [m[@"kind"] isEqualToString:@"folder"];
}

+ (NSString *)restoreFromFile:(NSString *)path error:(NSString **)error {
    NSFileHandle *in = [NSFileHandle fileHandleForReadingAtPath:path];
    if (!in) { if (error) *error = @"Không mở được file sao lưu."; return nil; }

    MVStore *store = [MVStore shared];
    [store flushToDisk];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dir = [MVStore dataDirectory];
    // unpack into a staging folder first; only swap in when the archive is complete
    NSString *stage = [dir stringByAppendingPathComponent:@".restore"];
    [fm removeItemAtPath:stage error:nil];
    [fm createDirectoryAtPath:[stage stringByAppendingPathComponent:@"images"] withIntermediateDirectories:YES attributes:nil error:nil];

    NSMutableDictionary *plists = [NSMutableDictionary dictionary];
    NSUInteger imageCount = 0, fileCount = 0;
    [fm createDirectoryAtPath:[stage stringByAppendingPathComponent:@"f"] withIntermediateDirectories:YES attributes:nil error:nil];
    BOOL ok = YES;
    while (YES) {
        NSData *hd = [in readDataOfLength:512];
        if (hd.length < 512) break;
        const char *h = hd.bytes;
        BOOL empty = YES;
        for (int i = 0; i < 512; i++) if (h[i]) { empty = NO; break; }
        if (empty) break;
        char nameBuf[101] = {0};
        memcpy(nameBuf, h, 100);
        NSString *name = [NSString stringWithUTF8String:nameBuf] ?: @"";
        unsigned long long size = MVParseOctal(h + 124, 12);
        if (size > 500ull * 1024 * 1024) { ok = NO; break; }
        @autoreleasepool {
            NSData *data = [in readDataOfLength:(NSUInteger)size];
            if (data.length != size) { ok = NO; break; }
            if ([name hasPrefix:@"images/"]) {
                NSString *file = name.lastPathComponent;
                if (file.length && ![file containsString:@".."] && ![file hasPrefix:@"."]) {
                    [data writeToFile:[stage stringByAppendingFormat:@"/images/%@", file] atomically:NO];
                    imageCount++;
                }
            } else if ([name hasPrefix:@"f/"]) {
                NSString *n = [name substringFromIndex:2];
                if (n.length && [n rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location == NSNotFound)
                    [data writeToFile:[stage stringByAppendingFormat:@"/f/%@", n] atomically:NO];
            } else if ([@[@"manifest.plist", @"history.plist", @"folders.plist", @"prefs.plist", @"files.plist"] containsObject:name]) {
                id o = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil];
                if (o) plists[name] = o;
            }
        }
        NSUInteger pad = (NSUInteger)((512 - size % 512) % 512);
        if (pad) [in readDataOfLength:pad];
    }
    [in closeFile];

    NSDictionary *manifest = plists[@"manifest.plist"];
    NSArray *partsArr = [manifest[@"parts"] isKindOfClass:NSArray.class] ? manifest[@"parts"] : nil;   // bản cũ: có đủ mọi phần
    NSSet *parts = [NSSet setWithArray:partsArr ?: @[ @"tin", @"anh", @"khach", @"script", @"hopdong", @"caidat" ]];
    BOOL hasTin = [plists[@"history.plist"] isKindOfClass:NSArray.class];
    if (!ok || ![manifest[@"app"] isEqualToString:@"CopyHTPN"] || (!hasTin && !partsArr)) {
        [fm removeItemAtPath:stage error:nil];
        if (error) *error = @"File không phải bản sao lưu CopyHTPN hoặc bị hỏng.";
        return nil;
    }
    NSArray *items = hasTin ? plists[@"history.plist"] : @[];
    NSArray *folders = [plists[@"folders.plist"] isKindOfClass:NSArray.class] ? plists[@"folders.plist"] : @[];

    if ([manifest[@"kind"] isEqualToString:@"folder"]) {
        // A shared folder: add it next to what's here, replace nothing
        NSString *summary = [store mergeFolders:folders items:items imagesFrom:[stage stringByAppendingPathComponent:@"images"]];
        [fm removeItemAtPath:stage error:nil];
        return summary;
    }

    // Swap in: chỉ những phần có trong bản sao lưu (phần không chọn khi sao lưu thì giữ nguyên trên máy)
    if (hasTin) {
        [items writeToFile:[dir stringByAppendingPathComponent:@"history.plist"] atomically:YES];
        [folders writeToFile:[dir stringByAppendingPathComponent:@"folders.plist"] atomically:YES];
    }
    if ([parts containsObject:@"anh"]) {
        NSString *imgDir = [dir stringByAppendingPathComponent:@"images"];
        [fm removeItemAtPath:imgDir error:nil];
        [fm moveItemAtPath:[stage stringByAppendingPathComponent:@"images"] toPath:imgDir error:nil];
        [fm removeItemAtPath:[dir stringByAppendingPathComponent:@"thumbs"] error:nil];
        [fm createDirectoryAtPath:[dir stringByAppendingPathComponent:@"thumbs"] withIntermediateDirectories:YES attributes:nil error:nil];
    }
    // file đi kèm: ghi đè từng file về đúng chỗ (không xoá file đang có)
    NSArray *fileList = [plists[@"files.plist"] isKindOfClass:NSArray.class] ? plists[@"files.plist"] : @[];
    NSDictionary *roots = MVFileRoots();
    for (NSUInteger i = 0; i < fileList.count; i++) {
        NSString *rel = fileList[i];
        if (![rel isKindOfClass:NSString.class] || [rel containsString:@".."]) continue;
        NSString *alias = rel.pathComponents.firstObject;
        NSString *root = roots[alias];
        if (!root) continue;
        NSString *dest = [root stringByAppendingPathComponent:[rel substringFromIndex:MIN(rel.length, alias.length + 1)]];
        NSString *src = [stage stringByAppendingFormat:@"/f/%lu", (unsigned long)i];
        if (![fm fileExistsAtPath:src]) continue;
        [fm createDirectoryAtPath:[dest stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:nil];
        [fm removeItemAtPath:dest error:nil];
        if ([fm moveItemAtPath:src toPath:dest error:nil]) fileCount++;
    }
    [fm removeItemAtPath:stage error:nil];

    // Settings (never the key / trial)
    NSDictionary *prefs = [plists[@"prefs.plist"] isKindOfClass:NSDictionary.class] ? plists[@"prefs.plist"] : @{};
    CFStringRef domain = (__bridge CFStringRef)kMVPrefsDomain;
    for (NSString *k in prefs) {
        if ([MVDevicePrefKeys() containsObject:k]) continue;
        CFPreferencesSetAppValue((__bridge CFStringRef)k, (__bridge CFPropertyListRef)prefs[k], domain);
    }
    CFPreferencesAppSynchronize(domain);
    if ([prefs[@"khachBook"] isKindOfClass:NSArray.class]) {      // Sổ khách đang giữ trong bộ nhớ: nạp lại bản vừa khôi phục
        NSArray *book = prefs[@"khachBook"];
        dispatch_async(dispatch_get_main_queue(), ^{ [MVKhach setBook:book]; });
    }

    [store reloadFromDisk];
    [store mergeDuplicatesInBackground];
    NSMutableArray *what = [NSMutableArray array];
    if (hasTin) [what addObject:[NSString stringWithFormat:@"%lu mục, %lu thư mục", (unsigned long)items.count, (unsigned long)folders.count]];
    if ([parts containsObject:@"anh"]) [what addObject:[NSString stringWithFormat:@"%lu ảnh", (unsigned long)imageCount]];
    if ([parts containsObject:@"khach"]) [what addObject:@"Sổ khách"];
    if ([parts containsObject:@"script"]) [what addObject:@"script"];
    if ([parts containsObject:@"hopdong"]) [what addObject:@"hợp đồng"];
    if ([parts containsObject:@"caidat"]) [what addObject:@"cài đặt"];
    if (fileCount) [what addObject:[NSString stringWithFormat:@"%lu file kèm", (unsigned long)fileCount]];
    return [@"Đã khôi phục: " stringByAppendingString:[what componentsJoinedByString:@", "]];
}

@end
