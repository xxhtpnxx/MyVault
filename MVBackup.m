#import "MVBackup.h"
#import "MVStore.h"
#import "MVShared.h"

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

+ (NSString *)createBackupError:(NSString **)error {
    MVStore *store = [MVStore shared];
    [store flushToDisk];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dir = [MVStore dataDirectory];
    NSString *backups = [dir stringByAppendingPathComponent:@"Backups"];
    [fm createDirectoryAtPath:backups withIntermediateDirectories:YES attributes:nil error:nil];

    // keep only the 3 newest backups
    NSArray *old = [[[fm contentsOfDirectoryAtPath:backups error:nil]
                     filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"self ENDSWITH '.copyhtpn'"]]
                    sortedArrayUsingSelector:@selector(compare:)];
    for (NSUInteger i = 0; i + 2 < old.count; i++)
        [fm removeItemAtPath:[backups stringByAppendingPathComponent:old[i]] error:nil];

    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"yyyy-MM-dd_HH-mm";
    NSString *path = [backups stringByAppendingFormat:@"/CopyHTPN-%@.copyhtpn", [f stringFromDate:[NSDate date]]];
    [fm createFileAtPath:path contents:nil attributes:nil];
    NSFileHandle *out = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!out) { if (error) *error = @"Không tạo được file sao lưu."; return nil; }

    NSArray *items = [NSArray arrayWithContentsOfFile:[dir stringByAppendingPathComponent:@"history.plist"]] ?: @[];
    NSArray *folders = [NSArray arrayWithContentsOfFile:[dir stringByAppendingPathComponent:@"folders.plist"]] ?: @[];
    NSMutableDictionary *prefs = [NSMutableDictionary dictionary];
    CFStringRef domain = (__bridge CFStringRef)kMVPrefsDomain;
    CFArrayRef keys = CFPreferencesCopyKeyList(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    if (keys) {
        for (NSString *k in (__bridge NSArray *)keys) {
            if ([MVDevicePrefKeys() containsObject:k]) continue;
            CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)k, domain);
            if (v) prefs[k] = CFBridgingRelease(v);
        }
        CFRelease(keys);
    }

    NSData *(^plist)(id) = ^NSData *(id o) {
        return [NSPropertyListSerialization dataWithPropertyList:o format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    };
    MVTarAdd(out, @"manifest.plist", plist(@{ @"app": @"CopyHTPN", @"format": @1, @"created": [NSDate date],
                                              @"items": @(items.count), @"folders": @(folders.count) }));
    MVTarAdd(out, @"history.plist", plist(items));
    MVTarAdd(out, @"folders.plist", plist(folders));
    MVTarAdd(out, @"owners.plist", plist([NSArray arrayWithContentsOfFile:[dir stringByAppendingPathComponent:@"owners.plist"]] ?: @[]));
    MVTarAdd(out, @"prefs.plist", plist(prefs));

    // images, one file at a time
    NSString *imgDir = [dir stringByAppendingPathComponent:@"images"];
    for (NSString *name in [fm contentsOfDirectoryAtPath:imgDir error:nil]) {
        if ([name hasPrefix:@"."]) continue;
        @autoreleasepool {
            NSData *d = [NSData dataWithContentsOfFile:[imgDir stringByAppendingPathComponent:name]
                                               options:NSDataReadingMappedIfSafe error:nil];
            if (d) MVTarAdd(out, [@"images/" stringByAppendingString:name], d);
        }
    }
    [out writeData:[NSMutableData dataWithLength:1024]]; // end of archive
    [out closeFile];
    return path;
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
    NSUInteger imageCount = 0;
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
            } else if ([@[@"manifest.plist", @"history.plist", @"folders.plist", @"owners.plist", @"prefs.plist"] containsObject:name]) {
                id o = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil];
                if (o) plists[name] = o;
            }
        }
        NSUInteger pad = (NSUInteger)((512 - size % 512) % 512);
        if (pad) [in readDataOfLength:pad];
    }
    [in closeFile];

    NSDictionary *manifest = plists[@"manifest.plist"];
    if (!ok || ![manifest[@"app"] isEqualToString:@"CopyHTPN"] || ![plists[@"history.plist"] isKindOfClass:NSArray.class]) {
        [fm removeItemAtPath:stage error:nil];
        if (error) *error = @"File không phải bản sao lưu CopyHTPN hoặc bị hỏng.";
        return nil;
    }
    NSArray *items = plists[@"history.plist"];
    NSArray *folders = [plists[@"folders.plist"] isKindOfClass:NSArray.class] ? plists[@"folders.plist"] : @[];

    if ([manifest[@"kind"] isEqualToString:@"folder"]) {
        // A shared folder: add it next to what's here, replace nothing
        NSString *summary = [store mergeFolders:folders items:items imagesFrom:[stage stringByAppendingPathComponent:@"images"]];
        [fm removeItemAtPath:stage error:nil];
        return summary;
    }

    // Swap in: history, folders, images (thumbnails are rebuilt on demand)
    [items writeToFile:[dir stringByAppendingPathComponent:@"history.plist"] atomically:YES];
    [folders writeToFile:[dir stringByAppendingPathComponent:@"folders.plist"] atomically:YES];
    if ([plists[@"owners.plist"] isKindOfClass:NSArray.class])   // bản sao lưu cũ chưa có đầu chủ: giữ danh bạ hiện tại
        [plists[@"owners.plist"] writeToFile:[dir stringByAppendingPathComponent:@"owners.plist"] atomically:YES];
    NSString *imgDir = [dir stringByAppendingPathComponent:@"images"];
    [fm removeItemAtPath:imgDir error:nil];
    [fm moveItemAtPath:[stage stringByAppendingPathComponent:@"images"] toPath:imgDir error:nil];
    [fm removeItemAtPath:[dir stringByAppendingPathComponent:@"thumbs"] error:nil];
    [fm createDirectoryAtPath:[dir stringByAppendingPathComponent:@"thumbs"] withIntermediateDirectories:YES attributes:nil error:nil];
    [fm removeItemAtPath:stage error:nil];

    // Settings (never the key / trial)
    NSDictionary *prefs = [plists[@"prefs.plist"] isKindOfClass:NSDictionary.class] ? plists[@"prefs.plist"] : @{};
    CFStringRef domain = (__bridge CFStringRef)kMVPrefsDomain;
    for (NSString *k in prefs) {
        if ([MVDevicePrefKeys() containsObject:k]) continue;
        CFPreferencesSetAppValue((__bridge CFStringRef)k, (__bridge CFPropertyListRef)prefs[k], domain);
    }
    CFPreferencesAppSynchronize(domain);

    [store reloadFromDisk];
    [store mergeDuplicatesInBackground];
    return [NSString stringWithFormat:@"Đã khôi phục %lu mục, %lu thư mục, %lu ảnh.",
            (unsigned long)items.count, (unsigned long)folders.count, (unsigned long)imageCount];
}

@end
