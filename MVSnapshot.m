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
    return h;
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
        if (i.type == MVItemTypeImage) {
            NSString *dest = [root stringByAppendingFormat:@"/thumbs/%@.jpg", i.uid];
            if (![fm fileExistsAtPath:dest]) {
                NSString *src = nil;
                NSString *cached = [[MVStore dataDirectory] stringByAppendingFormat:@"/thumbs/%@.jpg", i.uid];
                if ([fm fileExistsAtPath:cached]) src = cached;
                else if (generated < 40) { src = [store thumbnailPathForItem:i]; generated++; } // keep opening fast
                else {
                    // the rest are made in the background and show up next time
                    MVItem *later = i;
                    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [store thumbnailPathForItem:later]; });
                }
                if (src) [fm copyItemAtPath:src toPath:dest error:nil];
            }
            // ảnh 2 và 3: bảng hiện 3 ảnh nằm ngang
            for (NSUInteger k = 1; k < MIN(i.imageCount, (NSUInteger)4); k++) {
                NSString *d2 = [root stringByAppendingFormat:@"/thumbs/%@-%lu.jpg", i.uid, (unsigned long)k];
                if ([fm fileExistsAtPath:d2]) continue;
                NSString *c2 = [[MVStore dataDirectory] stringByAppendingFormat:@"/thumbs/%@-%lu.jpg", i.uid, (unsigned long)k];
                NSString *s2 = nil;
                if ([fm fileExistsAtPath:c2]) s2 = c2;
                else if (generated < 40) { s2 = [store thumbnailPathForItem:i index:k]; generated++; }
                else {
                    MVItem *later = i;
                    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [store thumbnailPathForItem:later index:k]; });
                }
                if (s2) [fm copyItemAtPath:s2 toPath:d2 error:nil];
            }
        }
        [items addObject:[i dictionary]];
    }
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
