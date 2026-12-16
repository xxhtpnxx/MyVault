#import "MVSnapshot.h"
#import "MVStore.h"
#import "MVShared.h"
#import "MVScriptRunner.h"
#import <objc/message.h>

static NSString *gActiveRoot;   // folder of the app currently showing the panel

// <app data container> via LSApplicationProxy (private, available in SpringBoard)
static NSString *MVContainerForBundleID(NSString *bid) {
    Class ls = NSClassFromString(@"LSApplicationProxy");
    SEL make = NSSelectorFromString(@"applicationProxyForIdentifier:");
    if (!bid || ![ls respondsToSelector:make]) return nil;
    id proxy = ((id (*)(id, SEL, id))objc_msgSend)(ls, make, bid);
    SEL dc = NSSelectorFromString(@"dataContainerURL");
    if (![proxy respondsToSelector:dc]) return nil;
    NSURL *url = ((id (*)(id, SEL))objc_msgSend)(proxy, dc);
    return url.path;
}

@interface MVSnapshot ()
+ (void)_processIn:(NSString *)root;
@end

@implementation MVSnapshot

static NSMutableDictionary<NSString *, NSString *> *MVHomes(void) {
    static NSMutableDictionary *d; static dispatch_once_t o;
    dispatch_once(&o, ^{ d = [NSMutableDictionary dictionary]; });
    return d;
}
static NSString *MVHomeFor(NSString *bid) {
    if (!bid) return nil;
    NSString *h = MVHomes()[bid];
    if (!h) { h = MVContainerForBundleID(bid); if (h.length) MVHomes()[bid] = h; }
    // app "Hợp Đồng" đi kèm tweak: có thư mục dữ liệu riêng (bản mới) hoặc không (bản cũ: nhà = /var/mobile)
    if (!h.length && [bid isEqualToString:kMVHopDongAppID]) h = @"/var/mobile";
    return h;
}
// Ảnh nhỏ của 1 tin vào thư mục của app: ảnh đầu trước (được làm ngay, tối đa 40 lần mỗi lần mở),
// ảnh 2–5 chỉ chép nếu đã có sẵn, chưa có thì làm nền và có ở lần mở sau. Trả về số đã làm ngay.
static NSUInteger MVSyncThumbs(MVItem *i, NSString *root, NSUInteger generated) {
    NSFileManager *fm = [NSFileManager defaultManager];
    MVStore *store = [MVStore shared];
    for (NSUInteger k = 0; k < MIN(i.imageCount, (NSUInteger)5); k++) {
        NSString *name = k ? [NSString stringWithFormat:@"%@-%lu.jpg", i.uid, (unsigned long)k] : [i.uid stringByAppendingString:@".jpg"];
        NSString *dest = [root stringByAppendingFormat:@"/thumbs/%@", name];
        if ([fm fileExistsAtPath:dest]) continue;
        NSString *cached = [[MVStore dataDirectory] stringByAppendingFormat:@"/thumbs/%@", name];
        NSString *src = nil;
        if ([fm fileExistsAtPath:cached]) src = cached;
        else if (k == 0 && generated < 40) { src = [store thumbnailPathForItem:i]; generated++; }
        else {
            MVItem *later = i;
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [store thumbnailPathForItem:later index:k]; });
        }
        if (src) [fm copyItemAtPath:src toPath:dest error:nil];
    }
    return generated;
}

// Tin có ảnh (cả tin gộp chữ + ảnh), tin trong Yêu thích trước để FBMagic / thẻ gọn có ảnh ngay
static NSArray<MVItem *> *MVThumbOrder(NSArray<MVItem *> *all) {
    NSMutableArray *fav = [NSMutableArray array], *rest = [NSMutableArray array];
    for (MVItem *i in all) if (i.imageCount) [(i.folderID ? fav : rest) addObject:i];
    [fav addObjectsFromArray:rest];
    return fav;
}

// root -> what it last got (store version + settings): unchanged -> nothing to write
static NSMutableDictionary<NSString *, NSArray *> *MVExported(void) {
    static NSMutableDictionary *d; static dispatch_once_t o;
    dispatch_once(&o, ^{ d = [NSMutableDictionary dictionary]; });
    return d;
}

+ (NSString *)exportForBundleID:(NSString *)bid settings:(NSDictionary *)settings {
    NSString *home = MVHomeFor(bid);
    if (!home.length) return nil;
    NSString *quickRoot = [home stringByAppendingPathComponent:@"tmp/" kMVClientDirName];
    [self _processIn:quickRoot];   // changes made in the app that weren't applied yet come first
    NSArray *last = MVExported()[quickRoot];
    if (last && [last[0] unsignedIntegerValue] == [MVStore shared].version && [last[1] isEqual:settings ?: @{}] &&
        [[NSFileManager defaultManager] fileExistsAtPath:[quickRoot stringByAppendingPathComponent:@"snapshot.plist"]]) {
        [MVScriptRunner exportToClientRoot:quickRoot];
        // ảnh nhỏ làm nền lần trước giờ đã xong: chép sang (chỉ chép, không làm mới ngay)
        [[NSFileManager defaultManager] createDirectoryAtPath:[quickRoot stringByAppendingPathComponent:@"thumbs"] withIntermediateDirectories:YES attributes:nil error:nil];
        NSArray *imgs = [[MVStore shared].items copy];   // chép ảnh nhỏ sau khi báo app mở bảng (mở nhanh hơn)
        dispatch_async(dispatch_get_main_queue(), ^{
            for (MVItem *i in MVThumbOrder(imgs)) MVSyncThumbs(i, quickRoot, 40);
        });
        gActiveRoot = quickRoot;
        return quickRoot;   // already up to date
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *root = [home stringByAppendingPathComponent:@"tmp/" kMVClientDirName];
    for (NSString *sub in @[@"thumbs", @"icons"]) {
        if (![fm createDirectoryAtPath:[root stringByAppendingPathComponent:sub]
           withIntermediateDirectories:YES attributes:nil error:nil]) return nil;
    }

    MVStore *store = [MVStore shared];
    NSMutableArray *items = [NSMutableArray array];
    NSMutableSet *apps = [NSMutableSet set];
    NSUInteger generated = 0;
    for (MVItem *i in store.items) {
        if (i.sourceApp) [apps addObject:i.sourceApp];
        [items addObject:[i dictionary]];
    }
    for (MVItem *i in MVThumbOrder(store.items)) generated = MVSyncThumbs(i, root, generated);
    NSMutableArray *folders = [NSMutableArray array];
    for (MVFolder *f in store.folders) [folders addObject:[f dictionary]];

    NSData *snap = [NSPropertyListSerialization dataWithPropertyList:@{ @"items": items, @"folders": folders, @"trash": store.trash ?: @[] }
                                                              format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if (![snap writeToFile:[root stringByAppendingPathComponent:@"snapshot.plist"] atomically:YES]) return nil;
    [settings writeToFile:[root stringByAppendingPathComponent:@"settings.plist"] atomically:YES];

    // App icons (apps can't render other apps' icons themselves)
    for (NSString *app in apps) {
        NSString *dest = [root stringByAppendingFormat:@"/icons/%@.png", app];
        if ([fm fileExistsAtPath:dest]) continue;
        UIImage *icon = [MVStore iconForBundleID:app];
        if (icon) [UIImagePNGRepresentation(icon) writeToFile:dest atomically:YES];
    }

    MVExported()[root] = @[ @(store.version), settings ?: @{} ];
    [MVStore log:@"export %@: %lu items, %lu folders", bid, (unsigned long)items.count, (unsigned long)folders.count];

    [MVScriptRunner exportToClientRoot:root];   // "Script khi dán" runs inside the app too
    gActiveRoot = root;
    return root;
}

+ (void)dropClientThumbsForUID:(NSString *)uid count:(NSUInteger)n {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *home in MVHomes().allValues) {
        NSString *td = [home stringByAppendingPathComponent:@"tmp/" kMVClientDirName "/thumbs"];
        for (NSUInteger k = 0; k < MAX((NSUInteger)1, n); k++)
            [fm removeItemAtPath:[td stringByAppendingPathComponent:k ? [NSString stringWithFormat:@"%@-%lu.jpg", uid, (unsigned long)k] : [uid stringByAppendingString:@".jpg"]] error:nil];
    }
}

+ (void)syncScriptsToAllApps {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *home in MVHomes().allValues) {
        NSString *root = [home stringByAppendingPathComponent:@"tmp/" kMVClientDirName];
        if ([fm fileExistsAtPath:[root stringByAppendingPathComponent:@"scripts"]]) [MVScriptRunner exportToClientRoot:root];
    }
}

+ (void)collectAllAppLogs {
    for (NSString *home in MVHomes().allValues)
        [self _processIn:[home stringByAppendingPathComponent:@"tmp/" kMVClientDirName]];
}

+ (void)processCommands {
    [MVStore log:@"cmd notify, front=%@ active=%@", [MVStore frontmostBundleID], gActiveRoot.lastPathComponent ? [[gActiveRoot stringByDeletingLastPathComponent] stringByDeletingLastPathComponent].lastPathComponent : @"-"];
    // the app may have opened its panel before SpringBoard heard about it:
    // also look in the frontmost app's folder
    NSString *front = MVHomeFor([MVStore frontmostBundleID]);
    NSString *frontRoot = front ? [front stringByAppendingPathComponent:@"tmp/" kMVClientDirName] : nil;
    if (frontRoot && ![frontRoot isEqualToString:gActiveRoot]) [self _processIn:frontRoot];
    if (gActiveRoot) [self _processIn:gActiveRoot];
}

+ (void)_processIn:(NSString *)root {
    NSFileManager *fm = [NSFileManager defaultManager];
    // the app's own log comes along
    NSString *clog = [root stringByAppendingPathComponent:@"client.log"];
    NSString *ctext = [NSString stringWithContentsOfFile:clog encoding:NSUTF8StringEncoding error:nil];
    if (ctext.length) { [fm removeItemAtPath:clog error:nil]; [MVStore log:@"--- app log ---\n%@--- end app log ---", ctext]; }

    // every queued command, wherever the app could write it: outbox/, cmds/ (older versions), cmd-*.plist
    NSMutableArray<NSArray *> *queue = [NSMutableArray array];   // [sort key, full path]
    for (NSString *sub in @[@"outbox", @"cmds"]) {
        NSString *dir = [root stringByAppendingPathComponent:sub];
        for (NSString *f in [fm contentsOfDirectoryAtPath:dir error:nil]) {
            NSString *path = [dir stringByAppendingPathComponent:f];
            if ([f.pathExtension isEqualToString:@"working"]) { [MVStore log:@"dropping unfinished %@", f]; [fm removeItemAtPath:path error:nil]; continue; }
            if ([f.pathExtension isEqualToString:@"plist"]) [queue addObject:@[f, path]];
        }
    }
    for (NSString *f in [fm contentsOfDirectoryAtPath:root error:nil])
        if ([f hasPrefix:@"cmd-"] && [f.pathExtension isEqualToString:@"plist"])
            [queue addObject:@[[f substringFromIndex:4], [root stringByAppendingPathComponent:f]]];
    if (!queue.count) return;
    [queue sortUsingComparator:^NSComparisonResult(NSArray *a, NSArray *b) { return [a[0] compare:b[0]]; }];
    [MVStore log:@"process %lu command(s) from %@", (unsigned long)queue.count, root];

    for (NSArray *q in queue) {
        NSString *path = q[1];
        NSData *data = [NSData dataWithContentsOfFile:path];
        NSDictionary *cmd = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil] : nil;
        // keep the file until the change is applied, so nothing is lost if SpringBoard restarts
        NSString *working = [path stringByAppendingPathExtension:@"working"];
        if (![fm moveItemAtPath:path toPath:working error:nil]) working = path;
        [MVStore shared].commandRoot = root;
        if ([cmd isKindOfClass:NSDictionary.class]) [[MVStore shared] applyCommand:cmd];
        [MVStore shared].commandRoot = nil;
        [fm removeItemAtPath:working error:nil];
    }
}

@end
