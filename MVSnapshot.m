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

@implementation MVSnapshot

+ (NSString *)exportForBundleID:(NSString *)bid settings:(NSDictionary *)settings {
    NSString *home = MVContainerForBundleID(bid);
    if (!home.length) return nil;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *root = [home stringByAppendingPathComponent:@"tmp/" kMVClientDirName];
    for (NSString *sub in @[@"thumbs", @"icons", @"cmds"]) {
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
        }
        [items addObject:[i dictionary]];
    }
    NSMutableArray *folders = [NSMutableArray array];
    for (MVFolder *f in store.folders) [folders addObject:[f dictionary]];

    NSData *snap = [NSPropertyListSerialization dataWithPropertyList:@{ @"items": items, @"folders": folders }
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

    // Leftover commands from an earlier session would be stale
    for (NSString *f in [fm contentsOfDirectoryAtPath:[root stringByAppendingPathComponent:@"cmds"] error:nil])
        [fm removeItemAtPath:[root stringByAppendingFormat:@"/cmds/%@", f] error:nil];

    [MVScriptRunner exportToClientRoot:root];   // "Script khi dán" runs inside the app too
    gActiveRoot = root;
    return root;
}

+ (void)processCommands {
    if (!gActiveRoot) return;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dir = [gActiveRoot stringByAppendingPathComponent:@"cmds"];
    NSArray *files = [[fm contentsOfDirectoryAtPath:dir error:nil] sortedArrayUsingSelector:@selector(compare:)];
    for (NSString *f in files) {
        if (![f.pathExtension isEqualToString:@"plist"]) continue;
        NSString *path = [dir stringByAppendingPathComponent:f];
        NSData *data = [NSData dataWithContentsOfFile:path];
        NSDictionary *cmd = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil] : nil;
        [fm removeItemAtPath:path error:nil];
        if ([cmd isKindOfClass:NSDictionary.class]) [[MVStore shared] applyCommand:cmd];
    }
}

@end
