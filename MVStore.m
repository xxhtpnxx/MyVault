#import "MVStore.h"
#import "MVKhach.h"
#import "MVToast.h"
#import "MVAutoSort.h"
#import <CommonCrypto/CommonDigest.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <notify.h>
#import <ImageIO/ImageIO.h>
#import <dlfcn.h>

@interface NSObject (MVStorePhotos)   // Photos nạp khi cần (dlopen)
+ (instancetype)sharedPhotoLibrary;
+ (instancetype)creationRequestForAssetFromImage:(UIImage *)image;
+ (NSInteger)authorizationStatusForAccessLevel:(NSInteger)level;
+ (void)requestAuthorizationForAccessLevel:(NSInteger)level handler:(void (^)(NSInteger))handler;
- (void)performChanges:(dispatch_block_t)changes completionHandler:(void (^)(BOOL, NSError *))done;
- (void)setCreationDate:(NSDate *)date;
@end
#import "MVShared.h"
#import "MVScriptRunner.h"
#import "MVSnapshot.h"
#import "MVPhotoEnhance.h"
#import "Style.h"
#import "Dehaze.h"
#import "MVBackup.h"
#import "MVFilterSheet.h"
#import "MVListingUI.h"

int gMVTheme = 0;
uint32_t gMVCustomColor[MV_COLOR_ROLES] = {0};
BOOL gMVCompactUI = YES;
BOOL gMVTapToView = NO;
BOOL gMVShowDate = YES;
CGFloat gMVBorderW = 1.5, gMVCardBorderW = 1, gMVRadius = 3, gMVCardRadius = 9, gMVThumbRadius = 7, gMVCardPad = 9, gMVCardGap = 8;
NSInteger gMVBtnStyle = 0;
CGFloat gMVTickSize = 22, gMVExtraFont = 12;
NSInteger gMVChipStyle = 2;
BOOL gMVAutoMergeOpen = NO;
BOOL gMVJumpBtns = YES;
BOOL gMVHDPicker = YES;
BOOL gMVSendPicker = YES;
NSInteger gMVCardLayout = 1;
BOOL gMVCardSlim = YES;
BOOL gMVPlainText = YES, gMVStrip4 = YES, gMVCallBtn = YES, gMVFlatMove = YES, gMVPasteZone = YES, gMVBigIcons = YES, gMVSkipOwnCopy = YES, gMVCustomMenu = YES;
BOOL gMVHeader2 = YES;
BOOL gMVKhoFull = YES;
BOOL gMVGomMergePairs = YES;
NSInteger gMVBorderMask = MVBorderCount | MVBorderSeg | MVBorderMove | MVBorderMore | MVBorderShare;
CGFloat gMVSegW = 30, gMVSegH = 26, gMVNumFont = 12;
NSInteger gMVCloseArea = 0, gMVCloseTaps = 1;

// In the app process (in-app panel) the store is a client of SpringBoard
static BOOL gClient = NO;
static NSString *gClientRoot = nil;

NSString *const MVStoreDidChangeNotification = @"MVStoreDidChangeNotification";

// Rootless-safe location (writable by SpringBoard / mobile user)
static NSString *MVDir(void)        { return @"/var/mobile/Library/CopyHTPN"; }
static NSString *MVImageDir(void)   { return [MVDir() stringByAppendingPathComponent:@"images"]; }
static NSString *MVDataPath(void)   { return [MVDir() stringByAppendingPathComponent:@"history.plist"]; }
// Image bytes kept in memory until the background write finishes
static NSCache *MVPendingImages(void) {
    static NSCache *c; static dispatch_once_t o;
    dispatch_once(&o, ^{ c = [NSCache new]; });
    return c;
}
static NSData *MVImageData(NSString *name) {
    NSData *d = [MVPendingImages() objectForKey:name];
    return d ?: [NSData dataWithContentsOfFile:[@"/var/mobile/Library/CopyHTPN/images" stringByAppendingPathComponent:name]];
}
static NSString *MVHexHash(CC_SHA256_CTX *ctx) {
    unsigned char h[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256_Final(h, ctx);
    NSMutableString *hex = [NSMutableString stringWithCapacity:64];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [hex appendFormat:@"%02x", h[i]];
    return hex;
}

static NSString *MVHashOfDatas(NSArray<NSData *> *datas) {
    CC_SHA256_CTX ctx; CC_SHA256_Init(&ctx);
    for (NSData *d in datas) CC_SHA256_Update(&ctx, d.bytes, (CC_LONG)d.length);
    return MVHexHash(&ctx);
}

// Key that makes two items "100% the same"
static NSString *MVDuplicateKey(MVItem *i) {
    if (i.type == MVItemTypeImage) return i.imageHash ? [@"I:" stringByAppendingString:i.imageHash] : nil;
    NSString *t = [i.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return t.length ? [@"T:" stringByAppendingString:t] : nil;
}

static NSString *MVFolderPath(void) { return [MVDir() stringByAppendingPathComponent:@"folders.plist"]; }
static NSString *MVThumbDir(void)   { return [MVDir() stringByAppendingPathComponent:@"thumbs"]; }
static NSString *MVTrashPath(void)  { return [MVDir() stringByAppendingPathComponent:@"trash.plist"]; }

// Private APIs
@interface SBApplication : NSObject
@property (nonatomic, readonly) NSString *bundleIdentifier;
@end
@interface UIApplication (MVPrivate)
- (SBApplication *)_accessibilityFrontMostApplication;
@end
@interface UIImage (MVPrivate)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bundleID format:(int)format scale:(CGFloat)scale;
@end

#pragma mark - MVFolder

static void MVWritePlist(id obj, NSString *path);

@implementation MVFolder
// Same folder = same uid, even when the object was re-made from a newer snapshot
- (instancetype)init { if ((self = [super init])) _colorIndex = -1; return self; }
- (BOOL)isEqual:(id)o { return self == o || ([o isKindOfClass:MVFolder.class] && [((MVFolder *)o).uid isEqualToString:self.uid]); }
- (NSUInteger)hash { return self.uid.hash; }
- (NSDictionary *)dictionary {
    NSMutableDictionary *d = [@{ @"uid": self.uid ?: @"", @"name": self.name ?: @"" } mutableCopy];
    if (self.parentID) d[@"parentID"] = self.parentID;
    if (self.locked) d[@"locked"] = @YES;
    if (self.scriptName.length) d[@"script"] = self.scriptName;
    if (self.colorIndex >= 0) d[@"color"] = @(self.colorIndex);
    return d;
}
+ (instancetype)folderWithDictionary:(NSDictionary *)d {
    if (![d isKindOfClass:NSDictionary.class] || !d[@"uid"] || !d[@"name"]) return nil;
    MVFolder *f = [MVFolder new];
    f.uid = d[@"uid"]; f.name = d[@"name"]; f.parentID = d[@"parentID"]; f.locked = [d[@"locked"] boolValue]; f.scriptName = d[@"script"];
    f.colorIndex = d[@"color"] ? [d[@"color"] integerValue] : -1;
    return f;
}
@end

#pragma mark - MVItem

// Lower-case, accents removed, "đ" -> "d": "Văn Khê" -> "van khe"
static NSString *MVNormalize(NSString *s) {
    if (!s.length) return @"";
    s = [s stringByReplacingOccurrencesOfString:@"đ" withString:@"d"];
    s = [s stringByReplacingOccurrencesOfString:@"Đ" withString:@"d"];
    return [s stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch locale:nil];
}

@implementation MVItem {
    NSString *_searchKey;   // cached normalized text for fast search
}

- (void)setText:(NSString *)text { _text = [text copy]; _searchKey = nil; }
- (void)setTitle:(NSString *)title { _title = [title copy]; _searchKey = nil; }
- (void)setNote:(NSString *)note { _note = [note copy]; _searchKey = nil; }

- (NSString *)searchKey {
    if (!_searchKey) {
        NSMutableArray *parts = [NSMutableArray array];
        if (self.title.length) [parts addObject:self.title];
        if (self.type == MVItemTypeImage || self.isBundle) [parts addObject:@"hinh anh"];
        if (self.type != MVItemTypeImage && self.text) [parts addObject:self.text];
        if (self.note.length) [parts addObject:self.note];         // search by ghi chú too
        _searchKey = MVNormalize([parts componentsJoinedByString:@" "]);
    }
    return _searchKey;
}

- (BOOL)isBundle { return self.type != MVItemTypeImage && self.imageCount > 0; }

- (NSArray<NSString *> *)templateFields {
    if (self.type == MVItemTypeImage || ![self.text containsString:@"{"]) return @[];
    static NSRegularExpression *re;
    if (!re) re = [NSRegularExpression regularExpressionWithPattern:@"\\{([^{}\\n]{1,30})\\}" options:0 error:nil];
    NSMutableArray *out = [NSMutableArray array];
    for (NSTextCheckingResult *m in [re matchesInString:self.text options:0 range:NSMakeRange(0, self.text.length)]) {
        NSString *f = [self.text substringWithRange:[m rangeAtIndex:1]];
        if (![out containsObject:f]) [out addObject:f];
    }
    return out;
}

- (NSDictionary *)dictionary {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    d[@"uid"] = self.uid;
    d[@"type"] = @(self.type);
    d[@"date"] = self.date ?: [NSDate date];
    d[@"pinned"] = @(self.pinned);
    if (self.text) d[@"text"] = self.text;
    if (self.title.length) d[@"title"] = self.title;
    if (self.imageHash) d[@"imageHash"] = self.imageHash;
    if (self.imageName) d[@"imageName"] = self.imageName;
    if (self.imageNames.count) d[@"imageNames"] = self.imageNames;
    if (self.sourceApp) d[@"sourceApp"] = self.sourceApp;
    if (self.folderID) d[@"folderID"] = self.folderID;
    if (self.favoritedAt) d[@"favoritedAt"] = self.favoritedAt;
    if (self.pixelSize.width > 0) { d[@"pw"] = @(self.pixelSize.width); d[@"ph"] = @(self.pixelSize.height); }
    if (self.note.length) d[@"note"] = self.note;
    if (self.shortcut.length) d[@"shortcut"] = self.shortcut;
    if (self.mergedAt) d[@"mergedAt"] = self.mergedAt;
    if (self.unfavAt) d[@"unfavAt"] = self.unfavAt;
    if (self.postLog.count) d[@"postLog"] = self.postLog;
    return d;
}

+ (instancetype)itemWithDictionary:(NSDictionary *)d {
    MVItem *i = [MVItem new];
    i.uid = d[@"uid"] ?: [NSUUID UUID].UUIDString;
    i.type = [d[@"type"] integerValue];
    i.text = d[@"text"];
    i.title = d[@"title"];
    i.imageHash = d[@"imageHash"];
    i.imageName = d[@"imageName"];
    i.imageNames = d[@"imageNames"] ?: (i.imageName ? @[i.imageName] : nil);
    i.date = d[@"date"] ?: [NSDate date];
    i.pinned = [d[@"pinned"] boolValue];
    i.sourceApp = d[@"sourceApp"];
    i.folderID = d[@"folderID"];
    i.favoritedAt = d[@"favoritedAt"];
    i.pixelSize = CGSizeMake([d[@"pw"] doubleValue], [d[@"ph"] doubleValue]);
    i.note = d[@"note"];
    i.shortcut = d[@"shortcut"];
    i.mergedAt = [d[@"mergedAt"] isKindOfClass:NSDate.class] ? d[@"mergedAt"] : nil;
    i.unfavAt = [d[@"unfavAt"] isKindOfClass:NSDate.class] ? d[@"unfavAt"] : nil;
    i.postLog = [d[@"postLog"] isKindOfClass:NSArray.class] ? d[@"postLog"] : nil;
    return i;
}

- (UIImage *)image {
    if (gClient) // the app only gets a small thumbnail
        return [UIImage imageWithContentsOfFile:[gClientRoot stringByAppendingFormat:@"/thumbs/%@.jpg", self.uid]];
    NSString *name = self.imageNames.firstObject ?: self.imageName;
    if (!name) return nil;
    NSData *d = MVImageData(name);
    return d ? [UIImage imageWithData:d] : nil;
}

- (UIImage *)imageAtIndex:(NSUInteger)k {
    if (k == 0) return self.image;
    if (gClient) return [UIImage imageWithContentsOfFile:[gClientRoot stringByAppendingFormat:@"/thumbs/%@-%lu.jpg", self.uid, (unsigned long)k]];
    if (k >= self.imageNames.count) return nil;
    NSData *d = MVImageData(self.imageNames[k]);
    return d ? [UIImage imageWithData:d] : nil;
}

- (NSUInteger)imageCount { return self.imageNames.count ?: (self.imageName ? 1 : 0); }

- (BOOL)isFavorite { return self.folderID != nil; } // Yêu thích = saved into a folder

@end

#pragma mark - MVStore

static __weak UIResponder *gMVFirstResp;
@interface UIResponder (MVFindFirst)
- (void)mv_findFirst:(id)sender;
@end
@implementation UIResponder (MVFindFirst)
- (void)mv_findFirst:(id)sender { gMVFirstResp = self; }
@end

// Đang thêm câu mẫu (bảng Mẫu câu): chữ dán vào ô nhập của bảng, không vào ô của app
static BOOL MVInsertIntoSnipEditor(NSString *t) {
    Class sp = NSClassFromString(@"MVSnipPopup");
    UITextView *ev = [sp respondsToSelector:@selector(editingView)] ? [sp performSelector:@selector(editingView)] : nil;
    if (!ev || !t.length) return NO;
    NSString *cur = ev.text ?: @"";
    NSRange sel = ev.selectedRange;
    if (sel.location == NSNotFound || NSMaxRange(sel) > cur.length) sel = NSMakeRange(cur.length, 0);
    ev.text = [cur stringByReplacingCharactersInRange:sel withString:t];
    ev.selectedRange = NSMakeRange(sel.location + t.length, 0);
    [[NSNotificationCenter defaultCenter] postNotificationName:UITextViewTextDidChangeNotification object:ev];
    return YES;
}

void MVSmartPaste(NSString *text) {
    if (MVInsertIntoSnipEditor(text ?: [UIPasteboard generalPasteboard].string)) return;
    UIApplication *app = [UIApplication sharedApplication];
    UIPasteboard *pb = [UIPasteboard generalPasteboard];
    BOOL fb = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.facebook.Facebook"];
    if (fb && !pb.hasImages) {
        NSString *t = text ?: pb.string;
        gMVFirstResp = nil;
        [app sendAction:@selector(mv_findFirst:) to:nil from:nil forEvent:nil];
        UIResponder *r = gMVFirstResp;
        if (t.length && r && ![r isKindOfClass:UIApplication.class] && ![r isKindOfClass:UIWindow.class]
            && [r conformsToProtocol:@protocol(UIKeyInput)]) {
            if ([r isKindOfClass:UITextView.class]) {              // bỏ kiểu đậm / nghiêng đang gõ
                UITextView *tv = (UITextView *)r;
                NSMutableDictionary *ta = [tv.typingAttributes mutableCopy] ?: [NSMutableDictionary dictionary];
                UIFont *f = ta[NSFontAttributeName] ?: tv.font;
                UIFontDescriptorSymbolicTraits tr = f.fontDescriptor.symbolicTraits;
                if (f && (tr & (UIFontDescriptorTraitBold | UIFontDescriptorTraitItalic))) {
                    ta[NSFontAttributeName] = [UIFont fontWithDescriptor:[f.fontDescriptor fontDescriptorWithSymbolicTraits:(tr & ~(UIFontDescriptorTraitBold | UIFontDescriptorTraitItalic))] size:f.pointSize] ?: f;
                    tv.typingAttributes = ta;
                }
            }
            [MVStore log:@"[dán] Facebook: gõ thẳng %lu ký tự vào %@", (unsigned long)t.length, NSStringFromClass(r.class)];
            [(id<UIKeyInput>)r insertText:t];
            return;
        }
    }
    [app sendAction:@selector(paste:) to:nil from:nil forEvent:nil];
}

@implementation MVStore {
    NSMutableArray<MVItem *> *_items;
    NSMutableArray<MVFolder *> *_folders;
    NSInteger _lastChangeCount;
    NSInteger _selfChangeCount;
    NSTimer *_timer;
    dispatch_queue_t _ioQueue;
    NSUInteger _cmdCounter;
    NSString *_expectText;   // text the in-app panel just pasted itself (not a new copy)
    CFAbsoluteTime _ownUntil;   // tới lúc này: thay đổi bộ nhớ tạm là do CopyHTPN tự chép (Gửi căn / Gửi HD / dán) → không ghi Lịch sử
    NSMutableArray<NSDictionary *> *_trash;
}

+ (instancetype)shared {
    static MVStore *s; static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [MVStore new]; });
    return s;
}

+ (void)enterClientModeWithRoot:(NSString *)root {
    gClient = YES;
    gClientRoot = [root copy];
    [[NSFileManager defaultManager] createDirectoryAtPath:[root stringByAppendingPathComponent:@"outbox"]
                              withIntermediateDirectories:YES attributes:nil error:nil];
    [[self shared] reloadFromSnapshot];
#if __has_include(<roothide.h>)
    // roothide: SpringBoard đọc bộ nhớ tạm không tin cậy (changeCount đứng yên, loại dữ liệu trống, đọc bị treo).
    // App nơi bạn chép tự đọc (dữ liệu của chính nó nên rất nhanh) rồi gửi sang SpringBoard ghi vào Lịch sử.
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [[NSNotificationCenter defaultCenter] addObserverForName:UIPasteboardChangedNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            static NSUInteger gen = 0;
            NSUInteger my = ++gen;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (my == gen) [[MVStore shared] _rhAppCapture]; });
        }];
    });
#endif
}

#if __has_include(<roothide.h>)
- (void)_rhAppCapture {
    UIPasteboard *pb = [UIPasteboard generalPasteboard];
    static NSInteger lastCC = -1;
    NSInteger cc = pb.changeCount;
    if (cc == lastCC) return;
    lastCC = cc;
    if ([pb containsPasteboardTypes:@[ kMVOwnPBType, @"com.htpn.fbmagic.target" ] inItemSet:nil]) return;   // CopyHTPN tự chép
    NSMutableDictionary *c = [@{ @"op": @"appCapture", @"src": NSBundle.mainBundle.bundleIdentifier ?: @"" } mutableCopy];
    if (pb.hasImages) {
        NSString *dir = [gClientRoot stringByAppendingPathComponent:@"incoming"];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        NSMutableArray *files = [NSMutableArray array];
        NSArray<NSArray<NSString *> *> *typesPerItem = [pb pasteboardTypesForItemSet:nil];
        for (NSUInteger i = 0; i < typesPerItem.count; i++) {
            NSString *type = nil;
            for (NSString *t in @[ @"public.jpeg", @"public.png", @"com.compuserve.gif", @"public.heic" ]) if ([typesPerItem[i] containsObject:t]) { type = t; break; }
            NSData *d = nil; NSString *ext = @"jpg";
            if (type) {
                d = [[pb dataForPasteboardType:type inItemSet:[NSIndexSet indexSetWithIndex:i]] firstObject];
                ext = [UTType typeWithIdentifier:type].preferredFilenameExtension ?: @"jpg";
            }
            if (!d.length) {
                UIImage *img = [[pb valuesForPasteboardType:@"public.image" inItemSet:[NSIndexSet indexSetWithIndex:i]] firstObject];
                if ([img isKindOfClass:UIImage.class]) { d = UIImageJPEGRepresentation(img, 0.92); ext = @"jpg"; }
            }
            if (!d.length) continue;
            NSString *f = [[NSUUID UUID].UUIDString stringByAppendingPathExtension:ext];
            if ([d writeToFile:[dir stringByAppendingPathComponent:f] atomically:YES]) [files addObject:f];
        }
        if (!files.count) for (UIImage *img in pb.images) {
            NSData *d = UIImageJPEGRepresentation(img, 0.92);
            NSString *f = [[NSUUID UUID].UUIDString stringByAppendingPathExtension:@"jpg"];
            if (d && [d writeToFile:[dir stringByAppendingPathComponent:f] atomically:YES]) [files addObject:f];
        }
        if (!files.count) return;
        c[@"files"] = files;
    } else if (pb.hasURLs && pb.URL) {
        c[@"url"] = pb.URL.absoluteString;
    } else if (pb.hasStrings) {
        NSString *t = pb.string;
        if (![t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) return;
        c[@"text"] = t;
    } else return;
    [self _send:c];
}
#endif

+ (NSString *)dataDirectory { return MVDir(); }

- (BOOL)isClient { return gClient; }

static NSDate *gSnapshotDate;   // client: modification date of the snapshot last read

// Đọc sẵn snapshot ở luồng nền (mỗi khi SpringBoard ghi bản mới) → bấm mở bảng chỉ cần gắn dữ liệu đã đọc
static NSDate *gPreDate; static NSArray *gPreItems, *gPreFolders, *gPreTrash; static BOOL gPreBusy;
static dispatch_queue_t MVPreQueue(void) { static dispatch_queue_t q; static dispatch_once_t o; dispatch_once(&o, ^{ q = dispatch_queue_create("copyhtpn.snapshot", DISPATCH_QUEUE_SERIAL); }); return q; }
- (void)preloadSnapshot {
    if (!gClient || gPreBusy) return;
    NSString *path = [gClientRoot stringByAppendingPathComponent:@"snapshot.plist"];
    NSDate *mod = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil].fileModificationDate;
    if (!mod || (gSnapshotDate && [mod isEqualToDate:gSnapshotDate]) || (gPreDate && [mod isEqualToDate:gPreDate])) return;
    gPreBusy = YES;
    dispatch_async(MVPreQueue(), ^{
        CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
        NSData *data = [NSData dataWithContentsOfFile:path];
        NSDictionary *snap = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil] : nil;
        NSMutableArray *items = [NSMutableArray array], *folders = [NSMutableArray array];
        for (NSDictionary *d in snap[@"items"]) { MVItem *it = [MVItem itemWithDictionary:d]; if (it) [items addObject:it]; }
        for (NSDictionary *d in snap[@"folders"]) { MVFolder *f = [MVFolder folderWithDictionary:d]; if (f) [folders addObject:f]; }
        NSArray *trash = [snap[@"trash"] isKindOfClass:NSArray.class] ? snap[@"trash"] : @[];
        double ms = (CFAbsoluteTimeGetCurrent() - t0) * 1000;
        dispatch_async(dispatch_get_main_queue(), ^{
            gPreBusy = NO;
            if (!snap) return;
            gPreDate = mod; gPreItems = items; gPreFolders = folders; gPreTrash = trash;
            [MVStore log:@"đọc sẵn snapshot: %lu tin, %.0f ms (luồng nền)", (unsigned long)items.count, ms];
        });
    });
}

- (BOOL)reloadFromSnapshotIfChanged {
    if (!gClient) return NO;
    NSString *path = [gClientRoot stringByAppendingPathComponent:@"snapshot.plist"];
    NSDate *mod = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil].fileModificationDate;
    if (mod && gSnapshotDate && [mod isEqualToDate:gSnapshotDate]) return NO;
    if (mod && gPreDate && [mod isEqualToDate:gPreDate] && gPreItems) {   // đã đọc sẵn: gắn ngay
        gSnapshotDate = gPreDate;
        _items = [gPreItems mutableCopy]; _folders = [gPreFolders mutableCopy]; _trash = [gPreTrash mutableCopy];
        gPreDate = nil; gPreItems = gPreFolders = gPreTrash = nil;
        [self _notify];
        return YES;
    }
    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    [self reloadFromSnapshot];
    [MVStore log:@"đọc snapshot ngay lúc mở: %lu tin, %.0f ms", (unsigned long)_items.count, (CFAbsoluteTimeGetCurrent() - t0) * 1000];
    return YES;
}

// Chép chữ vào bộ nhớ tạm. Trong Facebook kèm bản RTF (có định dạng, như chép từ Ghi chú):
// ô viết bài FB bản mới đang kẹt chữ đậm chỉ nhận chữ có định dạng
// kiểu dữ liệu đánh dấu "CopyHTPN tự chép" (Lịch sử bỏ qua)
NSString *const kMVOwnPBType = @"com.htpn.copyhtpn.own";
static void MVSetPasteboardText(NSString *t) {
    UIPasteboard *pb = [UIPasteboard generalPasteboard];
    NSData *own = [@"1" dataUsingEncoding:NSUTF8StringEncoding];
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.facebook.Facebook"]) { pb.items = @[ @{ @"public.utf8-plain-text": t, kMVOwnPBType: own } ]; return; }
    NSAttributedString *as = [[NSAttributedString alloc] initWithString:t attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:17] }];
    NSData *rtf = [as dataFromRange:NSMakeRange(0, as.length) documentAttributes:@{ NSDocumentTypeDocumentAttribute: NSRTFTextDocumentType } error:nil];
    pb.items = rtf ? @[ @{ @"public.utf8-plain-text": t, @"public.rtf": rtf, kMVOwnPBType: own } ] : @[ @{ @"public.utf8-plain-text": t, kMVOwnPBType: own } ];
}

// Mọi lần CopyHTPN tự ghi bộ nhớ tạm (nút Chép, script, AI viết lại, số điện thoại, đóng dấu ảnh…):
// báo SpringBoard + gắn dấu "của CopyHTPN" → Lịch sử không ghi thêm tin
void MVOwnSetString(NSString *s) {
    [[MVStore shared] noteOwnCopy];
    MVSetPasteboardText(s ?: @"");
    if (!gClient) [[MVStore shared] syncChangeCount];
}
void MVOwnSetItems(NSArray<NSDictionary *> *items) {
    if (!items.count) return;
    [[MVStore shared] noteOwnCopy];
    NSMutableArray *m = [items mutableCopy];
    NSMutableDictionary *first = [m[0] mutableCopy];
    first[kMVOwnPBType] = [@"1" dataUsingEncoding:NSUTF8StringEncoding];
    m[0] = first;
    UIPasteboard.generalPasteboard.items = m;
    if (!gClient) [[MVStore shared] syncChangeCount];
}

- (void)pasteLocally:(MVItem *)item text:(NSString *)text {
    if (!gClient || !item) return;
    NSString *t = text ?: item.text ?: @"";
    // tell SpringBoard first, so it doesn't record this clipboard change as a new copy
    [self _send:@{ @"op": @"selfCopy", @"uid": item.uid, @"text": t }];
    MVSetPasteboardText(t);
    item.date = [NSDate date];
    dispatch_async(dispatch_get_main_queue(), ^{ MVSmartPaste(t); });
}

- (void)reloadFromSnapshot {
    if (!gClient) return;
    gSnapshotDate = [[NSFileManager defaultManager] attributesOfItemAtPath:[gClientRoot stringByAppendingPathComponent:@"snapshot.plist"] error:nil].fileModificationDate;
    NSData *data = [NSData dataWithContentsOfFile:[gClientRoot stringByAppendingPathComponent:@"snapshot.plist"]];
    NSDictionary *snap = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil] : nil;
    _items = [NSMutableArray array];
    for (NSDictionary *d in snap[@"items"]) [_items addObject:[MVItem itemWithDictionary:d]];
    _folders = [NSMutableArray array];
    for (NSDictionary *d in snap[@"folders"]) {
        MVFolder *f = [MVFolder folderWithDictionary:d];
        if (f) [_folders addObject:f];
    }
    _trash = [([snap[@"trash"] isKindOfClass:NSArray.class] ? snap[@"trash"] : @[]) mutableCopy];
    [self _notify];
}

// Client: queue a command for SpringBoard (one small file each, processed in order).
// Written into "outbox", a folder the app creates itself: folders SpringBoard creates inside
// the app's container can be read-only for the app (that silently lost changes before).
- (void)_send:(NSDictionary *)cmd {
    if (!gClient) return;
    if (!cmd[@"t"]) { NSMutableDictionary *m = [cmd mutableCopy]; m[@"t"] = @(NSDate.date.timeIntervalSince1970); cmd = m; }
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *name = [NSString stringWithFormat:@"%015.0f-%05lu.plist",
                      [NSDate date].timeIntervalSince1970 * 1000, (unsigned long)(++_cmdCounter % 100000)];
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:cmd format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    NSString *outbox = [gClientRoot stringByAppendingPathComponent:@"outbox"];
    NSError *err = nil;
    BOOL ok = NO;
    for (int attempt = 0; attempt < 2 && !ok; attempt++) {
        if (attempt == 1) { [fm removeItemAtPath:outbox error:nil]; }   // make it again, as ours
        [fm createDirectoryAtPath:outbox withIntermediateDirectories:YES attributes:nil error:nil];
        ok = [data writeToFile:[outbox stringByAppendingPathComponent:name] options:0 error:&err];
    }
    if (!ok) {   // last resort: next to the snapshot (the app can always write there)
        ok = [data writeToFile:[gClientRoot stringByAppendingPathComponent:[@"cmd-" stringByAppendingString:name]] options:0 error:&err];
    }
    if (![cmd[@"op"] isEqualToString:@"syncState"] || !ok)
        [MVStore log:@"send %@ %@%@", cmd[@"op"], cmd[@"name"] ?: cmd[@"uid"] ?: @"",
            ok ? @"" : [@" WRITE FAILED: " stringByAppendingString:err.localizedDescription ?: @"?"]];
    notify_post(kMVNotifyCmd);
}

- (MVItem *)itemWithUID:(NSString *)uid {
    if (!uid) return nil;
    for (MVItem *i in _items) if ([i.uid isEqualToString:uid]) return i;
    return nil;
}

- (void)pasteItem:(MVItem *)item { [self pasteItem:item text:nil]; }

- (void)markOwnCopy { _ownUntil = MAX(_ownUntil, CFAbsoluteTimeGetCurrent() + 3); }
- (void)noteOwnCopy { if (gClient) [self _send:@{ @"op": @"ownCopy" }]; else [self markOwnCopy]; }

static BOOL MVImgVaryOn(void);
static NSString *gPasteNote;
static double gPSNoLogoUntil, gPSNoPhoneUntil;   // 📣 Phiên đăng: nhóm cấm logo / SĐT trên ảnh → lần dán tới bỏ   // tên script của lượt dán đang chạy (SpringBoard)
- (void)pasteItem:(MVItem *)item text:(NSString *)text { [self pasteItem:item text:text note:nil]; }
- (void)pasteItem:(MVItem *)item text:(NSString *)text note:(NSString *)note {
    if (gClient) {
        NSMutableDictionary *c = [@{ @"op": @"paste", @"uid": item.uid ?: @"" } mutableCopy];
        if (text) c[@"text"] = text;
        if (note.length) c[@"note"] = note;
        [self _send:c]; return;
    }
    [self _pasteItem:item text:text];
    if (note.length && item) {
        if (item.imageCount > 0 && MVImgVaryOn()) gPasteNote = [note copy];   // kiểu ảnh / logo chọn xong mới báo (cùng 1 dòng)
        else { gPasteNote = nil; [MVToast showMessage:[@"✨ Dán qua script " stringByAppendingString:note]]; }
    }
}
- (void)_pasteItem:(MVItem *)item text:(NSString *)text {
    if (!gClient) [self markOwnCopy];
    if (!gClient && item) [MVToast suppressCopy];
    if (!gClient && item) [MVToast showPaste:(text ?: (item.type == MVItemTypeImage ? nil : item.text)) images:item.imageCount];
    if (gClient) {
        NSMutableDictionary *c = [@{ @"op": @"paste", @"uid": item.uid } mutableCopy];
        if (text) c[@"text"] = text;
        [self _send:c]; return;
    }
    [self _copyItem:item text:text pasting:YES completion:^{ notify_post(kMVNotifyPaste); }];
}

// Tin ảnh tạm chỉ gồm các ảnh đã chọn (cùng file ảnh, không lưu vào danh sách)
- (MVItem *)_subsetOf:(MVItem *)item indexes:(NSArray<NSNumber *> *)idx {
    NSArray *names = item.imageNames ?: (item.imageName ? @[item.imageName] : @[]);
    NSMutableArray *pick = [NSMutableArray array];
    for (NSNumber *n in idx) {
        if (![n isKindOfClass:NSNumber.class]) continue;
        NSInteger k = n.integerValue;
        if (k >= 0 && k < (NSInteger)names.count) [pick addObject:names[k]];
    }
    if (!pick.count) return nil;
    MVItem *sub = [MVItem new];
    sub.uid = [NSUUID UUID].UUIDString;
    sub.type = MVItemTypeImage;
    sub.imageNames = pick;
    sub.imageName = pick.firstObject;
    sub.folderID = item.folderID;
    sub.sourceApp = item.sourceApp;
    sub.date = item.date;
    return sub;
}

- (void)pasteItem:(MVItem *)item imageIndexes:(NSArray<NSNumber *> *)idx {
    if (!item) return;
    if (gClient) { [self _send:@{ @"op": @"pasteIdx", @"uid": item.uid, @"idx": idx ?: @[] }]; return; }
    [self markOwnCopy];
    MVItem *sub = [self _subsetOf:item indexes:idx];
    if (!sub) return;
    [MVToast suppressCopy];
    [MVToast showPaste:nil images:sub.imageCount];
    [self _copyItem:sub text:nil pasting:YES completion:^{ notify_post(kMVNotifyPaste); }];
}

// ⬇︎ Tải ảnh về máy: CHỈ làm trong app (app có quyền Ảnh). SpringBoard không được đụng Thư viện Ảnh
// (thiếu mô tả quyền trong Info.plist → iOS tắt SpringBoard → Safe Mode).
- (void)savePhotosOfItems:(NSArray<MVItem *> *)items indexes:(NSArray *)idxs {
    if (!items.count) return;
    if (!gClient) { [MVToast showMessage:@"Tải ảnh chỉ dùng được khi mở bảng trong app (Facebook, Zalo…)"]; return; }
    NSDictionary *info = NSBundle.mainBundle.infoDictionary;
    if (!info[@"NSPhotoLibraryAddUsageDescription"] && !info[@"NSPhotoLibraryUsageDescription"]) {
        [MVToast showMessage:@"App này không có quyền lưu ảnh. Mở bảng trong Facebook / Zalo để tải"]; return;
    }
    // từng tin một (SpringBoard chỉ giữ ảnh gốc của tin xin sau cùng), giữ đúng thứ tự
    NSMutableArray<NSArray *> *jobs = [NSMutableArray array];   // [tin, [chỉ số]]
    NSUInteger total = 0;
    for (NSUInteger k = 0; k < items.count; k++) {
        MVItem *it = items[k];
        if (!it.imageCount) continue;
        id v = k < idxs.count ? idxs[k] : nil;
        NSMutableArray *ix = [NSMutableArray array];
        if ([v isKindOfClass:NSArray.class] && [v count]) {
            for (NSNumber *n in v) if ([n isKindOfClass:NSNumber.class] && n.unsignedIntegerValue < it.imageCount) [ix addObject:n];
        } else for (NSUInteger j = 0; j < it.imageCount; j++) [ix addObject:@(j)];
        if (ix.count) { [jobs addObject:@[ it, ix ]]; total += ix.count; }
    }
    if (!jobs.count) { [MVToast showMessage:@"Không có ảnh để tải về"]; return; }
    [MVToast showMessage:[NSString stringWithFormat:@"Đang lấy %lu ảnh…", (unsigned long)total]];
    [MVStore log:@"tải ảnh: %lu tin, %lu ảnh (app %@)", (unsigned long)jobs.count, (unsigned long)total, NSBundle.mainBundle.bundleIdentifier];
    NSMutableArray<UIImage *> *imgs = [NSMutableArray array];
    __block NSUInteger job = 0, tries = 0;
    __block void (^poll)(void) = nil;
    __weak typeof(self) ws = self;
    [self _requestSaveImagesForItem:jobs[0][0]];
    poll = ^{
        if (job < jobs.count) {
            MVItem *it = jobs[job][0];
            NSMutableArray *got = [NSMutableArray array];
            for (NSNumber *n in jobs[job][1]) {
                UIImage *im = [ws _saveImageForItem:it index:n.unsignedIntegerValue];
                if (!im) break;
                [got addObject:im];
            }
            BOOL done = got.count == [jobs[job][1] count];
            if (!done && tries % 20 == 19) [ws _requestSaveImagesForItem:it];   // 3 giây chưa đủ: xin lại
            if (!done && ++tries < 160) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), poll);
                return;
            }
            [imgs addObjectsFromArray:got];
            [MVStore log:@"tải ảnh: tin %lu/%lu lấy được %lu/%lu ảnh gốc%@", (unsigned long)job + 1, (unsigned long)jobs.count,
                (unsigned long)got.count, (unsigned long)[jobs[job][1] count], done ? @"" : @" (hết giờ chờ)"];
            job++; tries = 0;
            if (job < jobs.count) {
                [ws _requestSaveImagesForItem:jobs[job][0]];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), poll);
                return;
            }
        }
        poll = nil;
        if (!imgs.count) { [MVStore log:@"tải ảnh: không có ảnh gốc nào"]; [MVToast showMessage:@"Không lấy được ảnh gốc, thử lại"]; return; }
        dlopen("/System/Library/Frameworks/Photos.framework/Photos", RTLD_LAZY);
        Class lib = NSClassFromString(@"PHPhotoLibrary"), req = NSClassFromString(@"PHAssetChangeRequest");
        if (!lib || !req) { [MVToast showMessage:@"Không lưu được ảnh (thiếu Photos)"]; return; }
        void (^save)(void) = ^{
            NSDate *base = [NSDate date];
            [[lib sharedPhotoLibrary] performChanges:^{
                for (NSUInteger k = 0; k < imgs.count; k++) {
                    id r = [req creationRequestForAssetFromImage:imgs[k]];
                    if ([r respondsToSelector:@selector(setCreationDate:)]) [r setCreationDate:[base dateByAddingTimeInterval:-(NSTimeInterval)k]];
                }
            } completionHandler:^(BOOL ok, NSError *e) {
                [MVStore log:@"tải ảnh: lưu %lu ảnh vào Thư viện %@ %@", (unsigned long)imgs.count, ok ? @"OK" : @"LỖI", e ?: @""];
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (ok) [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
                    [MVToast showMessage:ok ? [NSString stringWithFormat:@"📷 Đã tải %lu ảnh về Thư viện", (unsigned long)imgs.count]
                                            : [NSString stringWithFormat:@"Không lưu được ảnh: %@. Cho phép app truy cập Ảnh trong Cài đặt.", e.localizedDescription ?: @"lỗi không rõ"]];
                });
            }];
        };
        NSInteger st = [lib authorizationStatusForAccessLevel:1];   // chỉ thêm ảnh
        [MVStore log:@"tải ảnh: quyền Ảnh = %ld (0 chưa hỏi · 1 hạn chế · 2 từ chối · 3 cho phép · 4 giới hạn)", (long)st];
        if (st == 1 || st == 2) {
            NSString *app = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleName"] ?: @"app này";
            [MVToast showMessage:[NSString stringWithFormat:@"%@ chưa được phép lưu ảnh: vào Cài đặt › %@ › Ảnh, chọn \"Chỉ thêm ảnh\" hoặc \"Toàn bộ ảnh\"", app, app]];
            return;
        }
        if (st == 0) [lib requestAuthorizationForAccessLevel:1 handler:^(NSInteger s2) {
            if (s2 == 3 || s2 == 4) dispatch_async(dispatch_get_main_queue(), save);
            else dispatch_async(dispatch_get_main_queue(), ^{ [MVToast showMessage:@"Chưa cho phép lưu ảnh"]; });
        }];
        else save();
    };
    poll();
}

- (void)copyItem:(MVItem *)item imageIndexes:(NSArray<NSNumber *> *)idx completion:(void (^)(void))done {
    if (!item) { if (done) done(); return; }
    if (gClient) { [self _send:@{ @"op": @"copyIdx", @"uid": item.uid, @"idx": idx ?: @[] }]; if (done) done(); return; }
    MVItem *sub = [self _subsetOf:item indexes:idx];
    if (!sub) { if (done) done(); return; }
    [self _copyItem:sub text:nil pasting:NO completion:done];
}

- (void)runAction:(NSString *)name args:(NSDictionary *)args completion:(MVActionDone)done {
    MVActionDone finish = ^(NSDictionary *r) {
        if (!done) return;
        if ([NSThread isMainThread]) done(r ?: @{});
        else dispatch_async(dispatch_get_main_queue(), ^{ done(r ?: @{}); });
    };
    if (!gClient) {
        if (self.actionHandler) self.actionHandler(name, args ?: @{}, nil, finish);
        else finish(@{ @"error": @"SpringBoard chưa sẵn sàng." });
        return;
    }
    NSString *token = [NSUUID UUID].UUIDString;
    [self _send:@{ @"op": @"action", @"name": name, @"args": args ?: @{}, @"token": token }];
    NSString *path = [gClientRoot stringByAppendingPathComponent:[NSString stringWithFormat:@"result-%@.plist", token]];
    [self _pollResult:path since:[NSDate date] done:finish];
}

// SpringBoard writes the result next to the snapshot; look for it a few times a second
// (CopyVault with many photos can take minutes)
- (void)_pollResult:(NSString *)path since:(NSDate *)start done:(MVActionDone)finish {
    NSDictionary *r = [NSDictionary dictionaryWithContentsOfFile:path];
    if (r) { [[NSFileManager defaultManager] removeItemAtPath:path error:nil]; finish(r); return; }
    if (-[start timeIntervalSinceNow] > 15 * 60) {
        finish(@{ @"error": @"Không nhận được kết quả từ SpringBoard. Thử lại hoặc dùng Cài đặt → CopyHTPN." });
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self _pollResult:path since:start done:finish];
    });
}

- (void)setSharedPref:(NSString *)key value:(id)value {
    if (gClient) { [self _send:@{ @"op": @"pref", @"key": key, @"value": value }]; return; }
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value, (__bridge CFStringRef)kMVPrefsDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
    notify_post(kMVNotifyPrefs);   // SpringBoard reloads its settings (same as a change in the Settings app)
}

- (void)setSharedPrefs:(NSDictionary *)prefs {
    if (![prefs isKindOfClass:NSDictionary.class] || !prefs.count) return;
    if (gClient) { [self _send:@{ @"op": @"prefsBulk", @"prefs": prefs }]; return; }
    for (NSString *k in prefs)
        if ([k isKindOfClass:NSString.class]) CFPreferencesSetAppValue((__bridge CFStringRef)k, (__bridge CFPropertyListRef)prefs[k], (__bridge CFStringRef)kMVPrefsDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
    notify_post(kMVNotifyPrefs);
}

// SpringBoard: apply a change made in the in-app panel
- (void)applyCommand:(NSDictionary *)c {
    // lệnh cũ (gửi lúc máy khoá / SpringBoard bận, giờ mới đọc): làm nhưng không hiện thông báo đảo
    NSNumber *t = c[@"t"];
    BOOL stale = ![t isKindOfClass:NSNumber.class] || NSDate.date.timeIntervalSince1970 - t.doubleValue > 4;
    [MVToast setMuted:stale];
    [self _applyCommandBody:c];
    [MVToast setMuted:NO];
}

- (void)_applyCommandBody:(NSDictionary *)c {
    NSString *op = c[@"op"];
    if (![op isEqualToString:@"syncState"])
        [MVStore log:@"apply %@ %@ (folders before: %lu)", op, c[@"name"] ?: c[@"uid"] ?: @"", (unsigned long)_folders.count];
    if ([op isEqualToString:@"syncState"]) { [self _applyStateSync:c]; return; }
    MVItem *item = [self itemWithUID:c[@"uid"]];
    MVFolder *folder = [self folderWithID:c[@"folder"]];
    if ([@[ @"paste", @"copy", @"pasteIdx", @"copyIdx", @"selfCopy", @"ownCopy" ] containsObject:op ?: @""]) [self markOwnCopy];
    if ([op isEqualToString:@"setImgPrefs"]) {       // 🖼 Ảnh khi đăng: bật / tắt ngay từ danh sách tin
        NSDictionary *v = [c[@"vals"] isKindOfClass:NSDictionary.class] ? c[@"vals"] : @{};
        NSSet *ok = [NSSet setWithArray:@[ @"imgRotCover", @"imgShuffle", @"imgCollage", @"imgAllOn", @"imgCollageN", @"imgCollagePhone", @"imgCollageL1", @"imgCollageL2", @"imgAllCaption", @"cmtShort", @"cmtShortTpl", @"imgLogoOn", @"logoStyles", @"logoWhere", @"logoSize", @"logoAlpha", @"logoPhone", @"logoText1", @"logoText2", @"imgLightOn", @"imgLightLvl", @"imgColorOn", @"imgColorLvl", @"imgCrop45", @"imgLite", @"imgHazeOn", @"imgHazeLvl", @"imgStyleAmt" ]];
        for (NSString *k in v) if ([ok containsObject:k]) CFPreferencesSetAppValue((__bridge CFStringRef)k, (__bridge CFPropertyListRef)v[k], (__bridge CFStringRef)kMVPrefsDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
        notify_post(kMVNotifyPrefs);
        return;
    }
    if ([op isEqualToString:@"setListLook"]) {       // kiểu hiển thị tin đổi trong app -> lưu cài đặt chung
        CFStringRef d = (__bridge CFStringRef)kMVPrefsDomain;
        CFPreferencesSetAppValue(CFSTR("listLook"), (__bridge CFNumberRef)(c[@"look"] ?: @1), d);
        CFPreferencesSetAppValue(CFSTR("listBarText"), (__bridge CFBooleanRef)([c[@"text"] boolValue] ? @YES : @NO), d);
        CFPreferencesSetAppValue(CFSTR("listLookT"), (__bridge CFNumberRef)(c[@"t"] ?: @(NSDate.date.timeIntervalSince1970)), d);
        CFPreferencesAppSynchronize(d);
        notify_post(kMVNotifyPrefs);
        return;
    }
    if ([op isEqualToString:@"setVoiceSamples"]) {   // bài mẫu giọng viết sửa trong app -> lưu vào cài đặt
        if ([c[@"samples"] isKindOfClass:NSArray.class]) {
            CFPreferencesSetAppValue(CFSTR("aiVoiceSamples"), (__bridge CFArrayRef)c[@"samples"], (__bridge CFStringRef)kMVPrefsDomain);
            CFPreferencesSetAppValue(CFSTR("aiVoiceSamplesT"), (__bridge CFNumberRef)(c[@"t"] ?: @(NSDate.date.timeIntervalSince1970)), (__bridge CFStringRef)kMVPrefsDomain);
            CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
            notify_post(kMVNotifyPrefs);
        }
        return;
    }
    if ([op isEqualToString:@"setAIChips"]) {     // nút lệnh AI sửa trong app -> lưu vào cài đặt
        if ([c[@"chips"] isKindOfClass:NSArray.class]) {
            CFPreferencesSetAppValue(CFSTR("kbAIChips"), (__bridge CFArrayRef)c[@"chips"], (__bridge CFStringRef)kMVPrefsDomain);
            CFPreferencesSetAppValue(CFSTR("kbAIChipsT"), (__bridge CFNumberRef)(c[@"t"] ?: @(NSDate.date.timeIntervalSince1970)), (__bridge CFStringRef)kMVPrefsDomain);
            CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
            notify_post(kMVNotifyPrefs);
        }
        return;
    }
    if ([op isEqualToString:@"openMainFB"])       { if ([c[@"url"] isKindOfClass:NSString.class]) MVKhachOpenInMainFB(c[@"url"]); return; }
    if ([op isEqualToString:@"paste"])            { if (item) [self pasteItem:item text:c[@"text"] note:[c[@"note"] isKindOfClass:NSString.class] ? c[@"note"] : nil]; }
    else if ([op isEqualToString:@"copy"])        { if (item) [self copyItemToPasteboard:item text:c[@"text"] completion:nil]; }
    else if ([op isEqualToString:@"pasteComment"]) { if (item) { gGridCap = c[@"capOn"] ? [c[@"capOn"] boolValue] : -1; [self pasteComment:c[@"text"] item:item caption:[self itemWithUID:c[@"cap"]] ?: item]; } }
    else if ([op isEqualToString:@"copyCollage"]) { if (item) { gGridCap = c[@"capOn"] ? [c[@"capOn"] boolValue] : -1; [self copyCollageOfItem:item caption:[self itemWithUID:c[@"cap"]] ?: item]; } }
    else if ([op isEqualToString:@"pasteIdx"])    { if (item && [c[@"idx"] isKindOfClass:NSArray.class]) [self pasteItem:item imageIndexes:c[@"idx"]]; }
    else if ([op isEqualToString:@"copyIdx"])     { if (item && [c[@"idx"] isKindOfClass:NSArray.class]) [self copyItem:item imageIndexes:c[@"idx"] completion:nil]; }
    else if ([op isEqualToString:@"folderBackup"]) {
        NSString *root = _commandRoot, *fid = c[@"folder"];
        if (root && fid) dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSString *dir = [root stringByAppendingPathComponent:@"share"];
            [[NSFileManager defaultManager] removeItemAtPath:dir error:nil];
            NSString *err = nil;
            if (![MVBackup createFolderBackup:fid inDirectory:dir error:&err]) [MVStore log:@"folder backup failed: %@", err];
        });
    }
    else if ([op isEqualToString:@"trashRestore"]) { [self restoreTrashEntry:c[@"tid"]]; }
    else if ([op isEqualToString:@"trashDelete"]) { [self deleteTrashEntry:c[@"tid"]]; }
    else if ([op isEqualToString:@"trashEmpty"])  { [self emptyTrash]; }
    else if ([op isEqualToString:@"favDate"])     { if (item && [c[@"date"] isKindOfClass:NSDate.class]) [self setFavoriteDate:c[@"date"] forItem:item]; }
    else if ([op isEqualToString:@"itemDate"])    { if (item && [c[@"date"] isKindOfClass:NSDate.class]) [self setDate:c[@"date"] forItem:item]; }
    else if ([op isEqualToString:@"fullImages"])  {
        if (item) [self _writeFullImages:item toRoot:_commandRoot save:[c[@"save"] boolValue]];
        else [MVStore log:@"ảnh gốc: không thấy tin %@", c[@"uid"]];
    }
    else if ([op isEqualToString:@"selfCopy"])    {
        _expectText = c[@"text"];
        if (item) { item.date = [NSDate date]; [self _saveItems]; [MVToast showPaste:(c[@"text"] ?: item.text) images:0]; }   // bảng trong app tự dán
    }
    else if ([op isEqualToString:@"folderColor"]) { if (folder) [self setColorIndex:[c[@"value"] integerValue] forFolder:folder]; }
    else if ([op isEqualToString:@"folderScript"]) { if (folder) [self setScript:c[@"name"] forFolder:folder]; }
    else if ([op isEqualToString:@"scriptUsed"])  { [MVScriptRunner recordOutput:c[@"text"] forItemUID:c[@"uid"]]; }
    else if ([op isEqualToString:@"setButtonScript"]) { [MVScriptRunner setButtonScript:c[@"name"] cc:[c[@"cc"] boolValue]]; }
    else if ([op isEqualToString:@"saveScriptText"]) {   // app sửa khu vực/chung cư → ghi vào Scripts gốc, đồng bộ lại
        NSString *nm = c[@"name"], *tx = c[@"text"];
        if ([nm isKindOfClass:NSString.class] && nm.length && [tx isKindOfClass:NSString.class]) {
            NSString *e = nil;
            [MVScriptRunner importScriptText:tx name:nm error:&e];
            [MVSnapshot syncScriptsToAllApps];
        }
    }
    else if ([op isEqualToString:@"deleteScript"]) { [MVScriptRunner deleteScript:c[@"name"]]; }
    else if ([op isEqualToString:@"restoreScript"]) { [MVScriptRunner restoreBackup:c[@"name"]]; }
    else if ([op isEqualToString:@"importScript"]) {
        NSString *err = nil;
        NSString *name = [MVScriptRunner importScriptText:c[@"text"] name:c[@"name"] error:&err];
        if (name && folder) [self setScript:name forFolder:folder];
        [MVScriptRunner publishList];
    }
    else if ([op isEqualToString:@"purge"])       { [self _purge:[c[@"fav"] boolValue] days:[c[@"days"] integerValue]]; }
    else if ([op isEqualToString:@"enhance"])     {   // ✨ Làm sáng / làm nét / chuẩn Facebook (MVPhotoEnhance.m)
        NSArray *uids = [c[@"uids"] isKindOfClass:NSArray.class] ? c[@"uids"] : @[];
        NSDictionary *o = [c[@"opts"] isKindOfClass:NSDictionary.class] ? c[@"opts"] : MVPEOptionsFromLevel([c[@"level"] integerValue]);
        [MVPhotoEnhance enhanceItemUIDs:uids options:o only:c[@"idx"] done:^(NSUInteger n) { MVPEReportDone(o, n); }];
    }
    else if ([op isEqualToString:@"enhanceAllFav"]) {   // ✨ tất cả Yêu thích, bỏ qua tin đã làm
        NSDictionary *o = [c[@"opts"] isKindOfClass:NSDictionary.class] ? c[@"opts"] : MVPEOptionsFromLevel([c[@"level"] integerValue]);
        [MVPhotoEnhance enhanceAllFavoritesOptions:o done:^(NSUInteger n, NSUInteger it, NSUInteger sk) { MVPEReportAll(n, it, sk); }];
    }
    else if ([op isEqualToString:@"unenhanceAll"]) {    // ↩ lấy lại ảnh gốc tất cả
        [MVPhotoEnhance restoreAllDone:^(NSUInteger n, NSUInteger it) { MVPEReportRestore(n, it); }];
    }
    else if ([op isEqualToString:@"pasteOverride"]) {   // 📣 Phiên đăng: luật nhóm cho lần dán tới (30 giây)
        double t = NSDate.date.timeIntervalSince1970 + 30;
        gPSNoLogoUntil = [c[@"noLogo"] boolValue] ? t : 0;
        gPSNoPhoneUntil = [c[@"noPhone"] boolValue] ? t : 0;
    }
    else if ([op isEqualToString:@"xoalogo"])     {   // ✨ gửi ảnh của tin sang XoalogoHTPN
        NSString *err = [MVPhotoEnhance sendItemUID:c[@"uid"] toXoalogoFrom:[c[@"from"] isKindOfClass:NSString.class] ? c[@"from"] : nil];
        [MVToast showMessage:err ? [@"⚠️ " stringByAppendingString:err] : @"✨ Đã gửi ảnh sang XoalogoHTPN · sửa xong ảnh tự về tin"];
    }
    else if ([op isEqualToString:@"unenhance"])   {
        NSUInteger n = [MVPhotoEnhance restoreItemUID:c[@"uid"]];
        [MVToast showMessage:n ? [NSString stringWithFormat:@"↩ Đã lấy lại %lu ảnh gốc", (unsigned long)n] : @"Không còn ảnh gốc (quá 30 ngày hoặc chưa làm sáng)"];
    }
    else if ([op isEqualToString:@"copyImages"])  { if (item) [self copyImagesOfItem:item]; }
    else if ([op isEqualToString:@"note"])        { if (item) [self updateItem:item note:c[@"note"]]; }
    else if ([op isEqualToString:@"shortcut"])    { if (item) [self updateItem:item shortcut:c[@"shortcut"]]; }
    else if ([op isEqualToString:@"fbPost"])      { if (item) [self logFacebookPostForItem:item]; }
    else if ([op isEqualToString:@"fbPostSet"])   { if (item) [self setFacebookPostLog:[c[@"log"] isKindOfClass:NSArray.class] ? c[@"log"] : @[] forItem:item]; }
    else if ([op isEqualToString:@"attach"])      { MVItem *img = [self itemWithUID:c[@"image"]]; if (item && img) [self _attachImagesOf:img toItem:item tag:c[@"tag"]]; }
    else if ([op isEqualToString:@"addImages"])   {
        NSMutableArray *datas = [NSMutableArray array];
        NSString *dir = [_commandRoot stringByAppendingPathComponent:@"incoming"];
        for (NSString *f in c[@"files"]) {
            if (![f isKindOfClass:NSString.class] || [f containsString:@"/"]) continue;
            NSString *p = [dir stringByAppendingPathComponent:f];
            NSData *d = [NSData dataWithContentsOfFile:p];
            if (d) [datas addObject:d];
            [[NSFileManager defaultManager] removeItemAtPath:p error:nil];
        }
        if (item) [self _appendImageData:datas toItem:item];
    }
    else if ([op isEqualToString:@"appCapture"]) { [self _applyAppCapture:c]; }
    else if ([op isEqualToString:@"openZalo"])    { if (self.actionHandler) self.actionHandler(@"openZalo", @{ @"phone": c[@"phone"] ?: @"" }, _commandRoot, nil); }
    else if ([op isEqualToString:@"detach"])      { if (item) [self _detachImagesFrom:item newUID:c[@"new"]]; }
    else if ([op isEqualToString:@"folderLock"])  { if (folder) [self setLocked:[c[@"value"] boolValue] forFolder:folder]; }
    else if ([op isEqualToString:@"pin"])         { if (item && item.pinned != [c[@"value"] boolValue]) [self togglePin:item]; }
    else if ([op isEqualToString:@"delete"])      { if (item) [self deleteItem:item]; }
    else if ([op isEqualToString:@"pasteLatest"]) { [self _pasteLatestPair]; }
    else if ([op isEqualToString:@"moveImage"]) {
        if (item) [self moveImageOfItem:item from:[c[@"from"] unsignedIntegerValue] to:[c[@"to"] unsignedIntegerValue]];
    }
    else if ([op isEqualToString:@"removeImages"]) {
        NSMutableIndexSet *ix = [NSMutableIndexSet indexSet];
        for (NSNumber *n in c[@"idx"]) if ([n isKindOfClass:NSNumber.class]) [ix addIndex:n.unsignedIntegerValue];
        if (item) [self removeImagesAtIndexes:ix fromItem:item];
    }
    else if ([op isEqualToString:@"deleteMany"])  {
        NSMutableArray *list = [NSMutableArray array];
        for (NSString *u in c[@"uids"]) { MVItem *i = [self itemWithUID:u]; if (i) [list addObject:i]; }
        [self deleteItems:list];
    }
    else if ([op isEqualToString:@"deleteFolders"]) {
        NSMutableArray *list = [NSMutableArray array];
        for (NSString *u in c[@"uids"]) { MVFolder *f = [self folderWithID:u]; if (f) [list addObject:f]; }
        [self deleteFolders:list deleteContent:[c[@"content"] boolValue]];
    }
    else if ([op isEqualToString:@"clear"])       { [self clearUnpinned]; }
    else if ([op isEqualToString:@"edit"])        { if (item) [self updateItem:item text:c[@"text"]]; }
    else if ([op isEqualToString:@"title"])       { if (item) [self updateItem:item title:c[@"title"]]; }
    else if ([op isEqualToString:@"move"])        { if (item) [self moveItem:item toFolder:folder]; }
    else if ([op isEqualToString:@"action"])      {
        NSString *root = _commandRoot, *token = c[@"token"];
        NSDictionary *args = [c[@"args"] isKindOfClass:NSDictionary.class] ? c[@"args"] : @{};
        void (^reply)(NSDictionary *) = ^(NSDictionary *r) {
            if (!root.length || ![token isKindOfClass:NSString.class] || !token.length) return;
            NSString *path = [root stringByAppendingPathComponent:[NSString stringWithFormat:@"result-%@.plist", token]];
            if (![r ?: @{} writeToFile:path atomically:YES]) [MVStore log:@"action %@: result not written", c[@"name"]];
        };
        if (self.actionHandler) self.actionHandler(c[@"name"], args, root, reply);
        else reply(@{ @"error": @"SpringBoard chưa sẵn sàng." });
    }
    else if ([op isEqualToString:@"transfer"])    {
        NSArray *uids = [c[@"uids"] isKindOfClass:NSArray.class] ? c[@"uids"] : nil;
        NSArray *nu = [c[@"new"] isKindOfClass:NSArray.class] ? c[@"new"] : nil;
        NSDate *base = [c[@"date"] isKindOfClass:NSDate.class] ? c[@"date"] : [NSDate date];
        [self _transferItems:uids newUIDs:nu toFolder:[self folderWithID:c[@"to"]] base:base];
    }
    else if ([op isEqualToString:@"addFolder"])   { [self addFolderNamed:c[@"name"] uid:c[@"uid"]]; }
    else if ([op isEqualToString:@"renameFolder"]){ if (folder) [self renameFolder:folder to:c[@"name"]]; }
    else if ([op isEqualToString:@"deleteFolder"]){ if (folder) [self deleteFolder:folder]; }
    else if ([op isEqualToString:@"folderParent"]){ if (folder) [self setParent:[self folderWithID:c[@"parent"]] forFolder:folder]; }
    else if ([op isEqualToString:@"orderFolders"]){
        NSMutableArray *list = [NSMutableArray array];
        for (NSString *u in c[@"uids"]) { MVFolder *f = [self folderWithID:u]; if (f) [list addObject:f]; }
        [self orderFolders:list];
    }
    else if ([op isEqualToString:@"moveFolder"])  { [self moveFolderFromIndex:[c[@"from"] integerValue] toIndex:[c[@"to"] integerValue]]; }
    else if ([op isEqualToString:@"pref"])        { if (c[@"key"] && c[@"value"]) [self setSharedPref:c[@"key"] value:c[@"value"]]; }
    else if ([op isEqualToString:@"prefsBulk"])   { [self setSharedPrefs:c[@"prefs"]]; }
}

// The app's view of folders + favourites when its panel closed. Anything SpringBoard
// is missing (a lost command) is added back; nothing is deleted here.
- (void)_applyStateSync:(NSDictionary *)c {
    NSUInteger added = 0, moved = 0, fixed = 0;
    NSMutableArray *pendingParents = [NSMutableArray array];
    for (NSDictionary *d in c[@"folders"]) {
        MVFolder *incoming = [MVFolder folderWithDictionary:d];
        if (!incoming) continue;
        MVFolder *mine = [self folderWithID:incoming.uid];
        if (!mine) {
            mine = [MVFolder new]; mine.uid = incoming.uid; mine.name = incoming.name;
            mine.locked = incoming.locked; mine.scriptName = incoming.scriptName;
            [_folders addObject:mine];
            added++;
        }
        if (incoming.parentID) [pendingParents addObject:@[mine, incoming.parentID]];
    }
    for (NSArray *pp in pendingParents) {
        MVFolder *f = pp[0]; MVFolder *parent = [self folderWithID:pp[1]];
        if (parent && !f.parentID && ![parent.uid isEqualToString:f.uid] && !parent.parentID) { f.parentID = parent.uid; fixed++; }
    }
    NSDictionary *favs = c[@"favs"];
    for (NSString *uid in favs) {
        MVItem *i = [self itemWithUID:uid];
        NSString *fid = favs[uid];
        if (!i || ![self folderWithID:fid] || [i.folderID isEqualToString:fid]) continue;
        if (!i.folderID) { i.folderID = fid; i.favoritedAt = i.favoritedAt ?: [NSDate date]; moved++; }
    }
    [MVStore log:@"sync: +%lu folders, %lu parents fixed, %lu favourites restored (now %lu folders)",
        (unsigned long)added, (unsigned long)fixed, (unsigned long)moved, (unsigned long)_folders.count];
    if (added || fixed) [self _saveFolders];
    if (moved) [self _saveItems];
}

// Small JPEG thumbnail of the first image (SpringBoard), also records the pixel size
- (NSString *)thumbnailPathForItem:(MVItem *)item { return [self thumbnailPathForItem:item index:0]; }

- (NSString *)thumbnailPathForItem:(MVItem *)item index:(NSUInteger)k {
    if (item.imageCount <= k) return nil;
    NSString *path = k ? [MVThumbDir() stringByAppendingFormat:@"/%@-%lu.jpg", item.uid, (unsigned long)k]
                       : [MVThumbDir() stringByAppendingFormat:@"/%@.jpg", item.uid];
    if ([[NSFileManager defaultManager] fileExistsAtPath:path]) return path;
    UIImage *full = [item imageAtIndex:k];
    if (!full) return nil;
    CGSize px = CGSizeMake(full.size.width * full.scale, full.size.height * full.scale);
    CGFloat r = MIN(1.0, 360.0 / MAX(px.width, px.height));
    UIImage *small = nil;
    if (@available(iOS 15.0, *)) small = [full imageByPreparingThumbnailOfSize:CGSizeMake(px.width * r, px.height * r)];
    if (!small) {
        UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat];
        fmt.scale = 1;
        CGSize sz = CGSizeMake(px.width * r, px.height * r);
        small = [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:fmt] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [full drawInRect:CGRectMake(0, 0, sz.width, sz.height)];
        }];
    }
    NSData *jpg = UIImageJPEGRepresentation(small, 0.75);
    [[NSFileManager defaultManager] createDirectoryAtPath:MVThumbDir() withIntermediateDirectories:YES attributes:nil error:nil];
    if (![jpg writeToFile:path atomically:YES]) return nil;
    if (k == 0 && item.pixelSize.width <= 0) {
        dispatch_async(dispatch_get_main_queue(), ^{ item.pixelSize = px; });
    }
    return path;
}

- (instancetype)init {
    if ((self = [super init])) {
        _maxItems = 200;
        _items = [NSMutableArray array];
        _folders = [NSMutableArray array];
        _trash = [NSMutableArray array];
        if (gClient) return self; // filled by -reloadFromSnapshot
        _ioQueue = dispatch_queue_create("com.htpn.copyhtpn.io", DISPATCH_QUEUE_SERIAL);
        // Renamed from MyVault: carry the old history, folders and images over once
        NSFileManager *fm = [NSFileManager defaultManager];
        NSString *legacy = @"/var/mobile/Library/MyVault";
        if (![fm fileExistsAtPath:MVDir()] && [fm fileExistsAtPath:legacy])
            [fm moveItemAtPath:legacy toPath:MVDir() error:nil];
        [[NSFileManager defaultManager] createDirectoryAtPath:MVImageDir()
                                  withIntermediateDirectories:YES attributes:nil error:nil];
        _items = [NSMutableArray array];
        for (NSDictionary *d in [NSArray arrayWithContentsOfFile:MVDataPath()] ?: @[])
            [_items addObject:[MVItem itemWithDictionary:d]];

        _folders = [NSMutableArray array];
        for (NSDictionary *d in [NSArray arrayWithContentsOfFile:MVFolderPath()] ?: @[]) {
            MVFolder *f = [MVFolder folderWithDictionary:d];
            if (f) [_folders addObject:f];
        }
        _selfChangeCount = -1;
        _trash = [([NSArray arrayWithContentsOfFile:MVTrashPath()] ?: @[]) mutableCopy];
    }
    return self;
}

- (void)mergeDuplicatesInBackground {
    if (gClient) return;
    NSArray *snapshot = [_items copy];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        // 1. hash images that don't have one yet (older versions)
        NSMutableDictionary<NSString *, NSString *> *hashes = [NSMutableDictionary dictionary];
        for (MVItem *i in snapshot) {
            if (i.type != MVItemTypeImage || i.imageHash) continue;
            @autoreleasepool {
                NSMutableArray *datas = [NSMutableArray array];
                for (NSString *n in (i.imageNames ?: (i.imageName ? @[i.imageName] : @[]))) {
                    NSData *d = MVImageData(n);
                    if (d) [datas addObject:d];
                }
                if (datas.count) hashes[i.uid] = MVHashOfDatas(datas);
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            for (MVItem *i in self->_items) if (hashes[i.uid]) i.imageHash = hashes[i.uid];
            // 2. merge groups of identical items, keeping the most "important" one
            NSMutableDictionary<NSString *, NSMutableArray<MVItem *> *> *groups = [NSMutableDictionary dictionary];
            for (MVItem *i in self->_items) {
                NSString *k = MVDuplicateKey(i);
                if (!k) continue;
                if (!groups[k]) groups[k] = [NSMutableArray array];
                [groups[k] addObject:i];
            }
            BOOL changed = hashes.count > 0;
            for (NSMutableArray<MVItem *> *g in groups.allValues) {
                if (g.count < 2) continue;
                [g sortUsingComparator:^NSComparisonResult(MVItem *a, MVItem *b) {
                    #define MVRANK(x) ((x.folderID ? 8 : 0) + (x.title.length ? 4 : 0) + (x.pinned ? 2 : 0))
                    if (MVRANK(a) != MVRANK(b)) return MVRANK(a) > MVRANK(b) ? NSOrderedAscending : NSOrderedDescending;
                    return [b.date compare:a.date];
                }];
                MVItem *keep = g.firstObject;
                NSMutableSet *keptFolders = [NSMutableSet set];
                if (keep.folderID) [keptFolders addObject:keep.folderID];
                BOOL merged = NO;
                for (NSUInteger n = 1; n < g.count; n++) {
                    MVItem *dup = g[n];
                    // the same content saved in another folder on purpose ("Sao chép" between folders): keep it
                    if (dup.folderID && ![keptFolders containsObject:dup.folderID]) { [keptFolders addObject:dup.folderID]; continue; }
                    merged = YES;
                    if ([dup.date compare:keep.date] == NSOrderedDescending) keep.date = dup.date;
                    keep.pinned = keep.pinned || dup.pinned;
                    if (!keep.title.length && dup.title.length) keep.title = dup.title;
                    if (!keep.folderID && dup.folderID) { keep.folderID = dup.folderID; keep.favoritedAt = dup.favoritedAt; }
                    [self _removeFiles:dup];
                    [self->_items removeObject:dup];
                }
                if (merged) changed = YES;
            }
            if (changed) [self _saveItems];
        });
    });
}

- (void)flushToDisk {
    if (_ioQueue) dispatch_sync(_ioQueue, ^{});
}

- (void)reloadFromDisk {
    _trash = [([NSArray arrayWithContentsOfFile:MVTrashPath()] ?: @[]) mutableCopy];
    if (gClient) return;
    if (![NSThread isMainThread]) { dispatch_sync(dispatch_get_main_queue(), ^{ [self reloadFromDisk]; }); return; }
    NSMutableArray *items = [NSMutableArray array];
    for (NSDictionary *d in [NSArray arrayWithContentsOfFile:MVDataPath()] ?: @[])
        [items addObject:[MVItem itemWithDictionary:d]];
    NSMutableArray *folders = [NSMutableArray array];
    for (NSDictionary *d in [NSArray arrayWithContentsOfFile:MVFolderPath()] ?: @[]) {
        MVFolder *f = [MVFolder folderWithDictionary:d];
        if (f) [folders addObject:f];
    }
    _items = items;
    _folders = folders;
    [MVPendingImages() removeAllObjects];
    [self syncChangeCount]; // whatever is on the clipboard now is not a new copy
    [[NSNotificationCenter defaultCenter] postNotificationName:MVStoreDidChangeNotification object:self];
}

- (NSArray<MVFolder *> *)folders { return [_folders copy]; }

- (NSArray<MVItem *> *)items {
    return [_items sortedArrayUsingComparator:^NSComparisonResult(MVItem *a, MVItem *b) {
        if (a.pinned != b.pinned) return a.pinned ? NSOrderedAscending : NSOrderedDescending;
        return [b.date compare:a.date];
    }];
}

- (NSSet<NSString *> *)_idsWithin:(MVFolder *)folder {
    if (!folder) return [NSSet set];
    NSMutableSet *ids = [NSMutableSet setWithObject:folder.uid];
    for (MVFolder *c in _folders) if ([c.parentID isEqualToString:folder.uid]) [ids addObject:c.uid];
    return ids;
}

- (NSArray<MVItem *> *)itemsWithFilter:(MVFilterKind)kind folder:(MVFolder *)folder
                         favoritesOnly:(BOOL)fav query:(NSString *)q {
    NSSet<NSString *> *folderIDs = [self _idsWithin:folder];   // a group includes its sub-folders
    NSMutableArray<NSString *> *terms = [NSMutableArray array];
    for (NSString *t in [MVNormalize(q) componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet])
        if (t.length) [terms addObject:t];
    NSMutableArray *out = [NSMutableArray array];
    for (MVItem *i in self.items) {
        if (fav && !i.isFavorite) continue;
        switch (kind) {
            case MVFilterText:   if (i.type != MVItemTypeText)  continue; break;
            case MVFilterImage:  if (i.type != MVItemTypeImage) continue; break;
            case MVFilterURL:    if (i.type != MVItemTypeURL)   continue; break;
            case MVFilterFolder: if (!i.folderID || ![folderIDs containsObject:i.folderID]) continue; break;
            default: break;
        }
        if (terms.count) {
            // every word must appear (any order), in the text, the app id or the folder name
            NSString *hay = [NSString stringWithFormat:@"%@ %@ %@", i.searchKey,
                             MVNormalize(i.sourceApp), MVNormalize([self folderWithID:i.folderID].name)];
            BOOL all = YES;
            for (NSString *t in terms) {
                BOOL exclude = t.length > 1 && [t hasPrefix:@"-"];      // "-ban": bỏ các tin có chữ "bán"
                if (exclude ? [hay containsString:[t substringFromIndex:1]] : ![hay containsString:t]) { all = NO; break; }
            }
            if (!all) continue;
        }
        [out addObject:i];
    }
    // Nhiều chữ: ưu tiên tin có đúng cụm liền nhau ("trung van" → Trung Văn, không ra Quang Trung … Văn Phú).
    // Có tin khớp đúng cụm thì chỉ hiện các tin đó; không có mới hiện tin chứa đủ các chữ rời.
    NSMutableArray<NSString *> *plus = [NSMutableArray array];
    for (NSString *t in terms) if (!(t.length > 1 && [t hasPrefix:@"-"])) [plus addObject:t];
    if (plus.count > 1 && out.count) {
        NSString *phrase = [plus componentsJoinedByString:@" "];
        NSMutableArray *exact = [NSMutableArray array];
        for (MVItem *i in out) {
            NSString *hay = [NSString stringWithFormat:@" %@ %@ ", [i.searchKey stringByReplacingOccurrencesOfString:@"\n" withString:@" "],
                             MVNormalize([self folderWithID:i.folderID].name)];
            hay = [[hay componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsJoinedByString:@" "];
            if ([hay containsString:phrase]) [exact addObject:i];
        }
        if (exact.count) out = exact;
    }
    // "Cụm từ dán nhanh": an exact abbreviation match jumps to the top
    NSString *nq = [MVNormalize(q) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (nq.length) {
        NSMutableArray *hits = [NSMutableArray array];
        for (MVItem *i in self.items) {
            if (i.shortcut.length && [MVNormalize(i.shortcut) isEqualToString:nq]) [hits addObject:i];
        }
        if (hits.count) {
            [out removeObjectsInArray:hits];
            [out insertObjects:hits atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, hits.count)]];
        }
    }
    return out;
}

#pragma mark Monitoring

// Tiết kiệm pin: nghe tín hiệu "bộ nhớ tạm đổi" của iOS (bắt ngay), hỏi dự phòng thưa 1 giây,
// và dừng hẳn khi màn hình tắt / khoá (không ai chép gì lúc đó).
// Tín hiệu iOS có thể tới TRƯỚC khi bộ nhớ tạm cập nhật xong (và không phải lần chép nào cũng có),
// nên: nhận tín hiệu thì xem ngay + xem lại vài lần ngắn; vẫn giữ hỏi dự phòng 1 giây cho chắc.
static CFAbsoluteTime gMVSuspendAt;   // lúc bắt đầu tạm ngừng ghi (sửa tin): kẹt quá 15 giây thì tự mở lại
static CFAbsoluteTime gMVPBSignalAt;  // lúc nhận tín hiệu "bộ nhớ tạm đổi" gần nhất (để ghi log khi không thấy đổi)
static void MVPBChanged(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef info) {
    dispatch_async(dispatch_get_main_queue(), ^{
        gMVPBSignalAt = CFAbsoluteTimeGetCurrent();
        NSInteger before = [UIPasteboard generalPasteboard].changeCount;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            NSInteger now = [UIPasteboard generalPasteboard].changeCount;
            if (now == before && now == [MVStore shared].lastSeenChangeCount) {
#if __has_include(<roothide.h>)
                // roothide: changeCount trong SpringBoard có lúc đứng yên dù đã chép → đọc thẳng nội dung (ở luồng nền trước)
                [MVStore log:@"[chép] changeCount đứng yên (%ld) → đọc thẳng bộ nhớ tạm", (long)now];
                [[MVStore shared] _rhForceRead];
#else
                [MVStore log:@"[chép] có tín hiệu đổi bộ nhớ tạm nhưng SpringBoard không thấy đổi (changeCount=%ld)", (long)now];
#endif
            }
        });
        for (NSNumber *d in @[ @0, @0.25, @0.6 ])
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(d.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [[MVStore shared] pollNow]; });
    });
}

static void MVScreenBlank(CFNotificationCenterRef c, void *o, CFStringRef n, const void *obj, CFDictionaryRef info) {
    dispatch_async(dispatch_get_main_queue(), ^{
        static int token = -1;
        if (token == -1) notify_register_check("com.apple.springboard.hasBlankedScreen", &token);
        uint64_t blank = 0;
        notify_get_state(token, &blank);
        [[MVStore shared] _setScreenOn:!blank];
    });
}

- (void)_startTimer {
    [_timer invalidate];
    _timer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self selector:@selector(_poll) userInfo:nil repeats:YES];
    _timer.tolerance = 0.3;                     // cho iOS gộp lần thức dậy với việc khác
}

- (void)_setScreenOn:(BOOL)on {
    if (on) { if (!_timer.isValid) [self _startTimer]; [self _poll]; }
    else { [_timer invalidate]; _timer = nil; }
}

- (void)pollNow { [self _poll]; }

- (void)startMonitoring {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self sweepMergedUnfiled]; });   // sau respring
    _lastChangeCount = [UIPasteboard generalPasteboard].changeCount;
    CFNotificationCenterRef dc = CFNotificationCenterGetDarwinNotifyCenter();
    CFNotificationCenterAddObserver(dc, NULL, MVPBChanged, CFSTR("com.apple.pasteboard.notify.changed"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(dc, NULL, MVScreenBlank, CFSTR("com.apple.springboard.hasBlankedScreen"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    [self _startTimer];
}

- (NSInteger)lastSeenChangeCount { return _lastChangeCount; }
- (void)setCaptureSuspended:(BOOL)v {
    _captureSuspended = v;
    gMVSuspendAt = v ? CFAbsoluteTimeGetCurrent() : 0;
}

#if __has_include(<roothide.h>)
// Bản roothide: bộ nhớ tạm có thể đổi liên tục khi gõ (app ghi dữ liệu riêng, không phải chữ/ảnh).
// Đọc nội dung ngay trên luồng chính làm SpringBoard chờ app kia trả dữ liệu → đơ máy, treo bàn phím.
// Nên: gộp các lần đổi sát nhau (0,35 giây), xem loại dữ liệu ở luồng nền, chỉ đọc khi có chữ / ảnh / link.
static NSInteger gRHPendingCC = -1;
static CFAbsoluteTime gRHTypesLogAt;
static BOOL gRHBusy;              // đang đọc bộ nhớ tạm ở luồng nền (app nguồn có thể trả chậm / không trả)
static CFAbsoluteTime gRHBusyAt;
- (void)_poll {
    NSInteger cc = [UIPasteboard generalPasteboard].changeCount;
    if (cc == _lastChangeCount || cc == gRHPendingCC) return;
    if (gRHBusy) {   // lần đọc trước còn kẹt ở luồng nền: KHÔNG đọc trên luồng chính (đó là chỗ làm SpringBoard đơ / bị iOS tắt)
        if (CFAbsoluteTimeGetCurrent() - gRHBusyAt > 4) {
            [MVStore log:@"[chép] app nguồn chưa trả dữ liệu bộ nhớ tạm sau %.0f giây → bỏ qua lần chép này", CFAbsoluteTimeGetCurrent() - gRHBusyAt];
            gRHBusyAt = CFAbsoluteTimeGetCurrent();
        }
        return;
    }
    gRHPendingCC = cc;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if ([UIPasteboard generalPasteboard].changeCount != cc) { gRHPendingCC = -1; [self _poll]; return; }   // còn đổi tiếp: chờ lần cuối
        gRHBusy = YES; gRHBusyAt = CFAbsoluteTimeGetCurrent();
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            // Mọi việc có thể phải CHỜ app khác (loại dữ liệu, chữ, ảnh) làm ở đây, luồng nền.
            // Đọc xong một lần thì máy chủ bộ nhớ tạm đã có sẵn dữ liệu → luồng chính đọc lại rất nhanh.
            UIPasteboard *pb = [UIPasteboard generalPasteboard];
            NSArray<NSString *> *types = pb.pasteboardTypes;
            BOOL useful = NO, own = NO;
            for (NSString *t in types) {
                UTType *ut = [UTType typeWithIdentifier:t];
                NSString *l = t.lowercaseString;
                if ([t isEqualToString:kMVOwnPBType] || [t isEqualToString:@"com.htpn.fbmagic.target"]) own = YES;
                if ((ut && ([ut conformsToType:UTTypeText] || [ut conformsToType:UTTypeImage] || [ut conformsToType:UTTypeURL]))
                    || [l containsString:@"text"] || [l containsString:@"string"] || [l containsString:@"image"] || [l containsString:@"url"]) useful = YES;
            }
            if (useful && !own) {
                if (pb.hasStrings) (void)pb.string;
                if (pb.hasImages) (void)pb.items;
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                gRHBusy = NO; gRHPendingCC = -1;
                if ([UIPasteboard generalPasteboard].changeCount != cc) { [self _poll]; return; }   // đã đổi tiếp trong lúc đọc
                if (!useful && !own) {
                    self->_lastChangeCount = cc;
                    if (CFAbsoluteTimeGetCurrent() - gRHTypesLogAt > 30) {
                        gRHTypesLogAt = CFAbsoluteTimeGetCurrent();
                        [MVStore log:@"[chép] bỏ qua: bộ nhớ tạm đổi nhưng không có chữ/ảnh (%@) từ %@", [types componentsJoinedByString:@","] ?: @"trống",
                            [[UIApplication sharedApplication] _accessibilityFrontMostApplication].bundleIdentifier ?: @"?"];
                    }
                    return;
                }
                [self _pollRead];
            });
        });
    });
}
// Đọc thẳng khi changeCount không đổi: tải dữ liệu ở luồng nền rồi ghi như bình thường (trùng thì chỉ đưa tin cũ lên đầu)
- (void)_rhForceRead {
    if (gRHBusy) return;
    gRHBusy = YES; gRHBusyAt = CFAbsoluteTimeGetCurrent();
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIPasteboard *pb = [UIPasteboard generalPasteboard];
        if (pb.hasStrings) (void)pb.string;
        if (pb.hasImages) (void)pb.items;
        dispatch_async(dispatch_get_main_queue(), ^{
            gRHBusy = NO;
            [self _pollReadForce:YES];
        });
    });
}
- (void)_pollRead { [self _pollReadForce:NO]; }
- (void)_pollReadForce:(BOOL)force {
#else
- (void)_poll {
    BOOL force = NO;
#endif
    UIPasteboard *pb = [UIPasteboard generalPasteboard];
    NSInteger cc = pb.changeCount;
    if (cc == _lastChangeCount && !force) return;
    _lastChangeCount = cc;
    if (_captureSuspended && gMVSuspendAt > 0 && CFAbsoluteTimeGetCurrent() - gMVSuspendAt > 15) {   // sửa tin bị kẹt: mở lại ghi
        [MVStore log:@"[chép] tạm ngừng ghi bị kẹt %.0f giây → mở lại", CFAbsoluteTimeGetCurrent() - gMVSuspendAt];
        self.captureSuspended = NO;
    }
    if (cc == _selfChangeCount && !force) return;   // ours
    if (_paused || _captureSuspended) {   // recording off, or edit hand-off
        [MVStore log:@"[chép] bỏ qua: %@ (changeCount=%ld)", _paused ? @"đang TẠM DỪNG ghi (công tắc / key)" : @"đang sửa tin", (long)cc];
        return;
    }
    // Gửi căn / Gửi HD / dán từ bảng: CopyHTPN tự chép (kể cả bản script viết lại, ảnh dán sau, nhãn tên Zalo) → không ghi thêm tin
    if (gMVSkipOwnCopy && (CFAbsoluteTimeGetCurrent() < _ownUntil
                           || [pb containsPasteboardTypes:@[ kMVOwnPBType, @"com.htpn.fbmagic.target" ] inItemSet:nil])) {
        _selfChangeCount = cc;
        [MVStore log:@"bỏ qua bản chép của CopyHTPN"];
        return;
    }
    if (_beforeCapture) _beforeCapture();
    if (pb.hasStrings && ([pb.string hasPrefix:@"§HTPN:"] || [pb.string.lowercaseString hasPrefix:@"copyhtpn://"])) {
        // mã mở bảng (nút script) lọt tới đây: không lưu, trả lại tin chép gần nhất, mở bảng
        NSString *cmd = pb.string;
        MVItem *last = nil;
        for (MVItem *i in _items) if (!last || [i.date compare:last.date] == NSOrderedDescending) last = i;
        if (last) [self copyItemToPasteboard:last];
        [[NSNotificationCenter defaultCenter] postNotificationName:@"MVOpenCommandSB" object:cmd];
        return;
    }
    if (_expectText) {
        NSString *t = _expectText;
        _expectText = nil;
        if (pb.hasStrings && [pb.string isEqualToString:t]) { _selfChangeCount = cc; return; } // pasted from the panel
    }
    // Licence checked at the moment of copying: an expired key stops recording right away
    if (_captureAllowed && !_captureAllowed()) { _paused = YES; [MVStore log:@"[chép] bỏ qua: key / dùng thử hết hạn"]; return; }
    [self _captureFrom:pb];
}

static NSString *MVAnyTextFromPasteboard(UIPasteboard *pb) {
    for (NSDictionary *it in pb.items) {
        for (NSString *type in it) {
            UTType *ut = [UTType typeWithIdentifier:type];
            BOOL texty = (ut && [ut conformsToType:UTTypeText]) || [type.lowercaseString containsString:@"text"] || [type.lowercaseString containsString:@"string"];
            if (!texty || [type containsString:@"html"] || [type containsString:@"rtf"]) continue;
            id v = it[type];
            NSString *s = [v isKindOfClass:NSString.class] ? v
                        : [v isKindOfClass:NSData.class] ? [[NSString alloc] initWithData:v encoding:NSUTF8StringEncoding]
                        : [v isKindOfClass:NSAttributedString.class] ? [(NSAttributedString *)v string] : nil;
            s = [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length ? s : nil;
            if (s) return s;
        }
    }
    return nil;
}

- (void)_captureFrom:(UIPasteboard *)pb {
    MVItem *item = [MVItem new];
    item.uid = [NSUUID UUID].UUIDString;
    item.date = [NSDate date];
    item.sourceApp = [[UIApplication sharedApplication] _accessibilityFrontMostApplication].bundleIdentifier ?: @"com.apple.springboard";

    if (pb.hasImages) {
        NSString *hash = nil;
        NSArray *names = [self _saveImagesFromPasteboard:pb uid:item.uid hash:&hash];
        if (!names.count) return;
        item.type = MVItemTypeImage;
        item.imageNames = names;
        item.imageName = names.firstObject;
        item.imageHash = hash;
        // small thumbnail for the in-app panel, made in the background
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [self thumbnailPathForItem:item]; });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self _warmPasteCopies:item]; });
    } else if (pb.hasURLs && pb.URL) {
        item.type = MVItemTypeURL;
        item.text = pb.URL.absoluteString;
    } else if (pb.hasStrings) {
        NSString *s = pb.string;
        if ([s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length == 0) return;
        item.type = MVItemTypeText;
        item.text = s;
    } else {
        // Có app (vd SquidExtender) ghi chữ bằng kiểu dữ liệu riêng (public.text / NSData...) nên hasStrings = NO:
        // tìm trong mọi kiểu có dạng văn bản
        NSString *s = MVAnyTextFromPasteboard(pb);
        if (!s.length) { [MVStore log:@"capture skip types=%@", pb.pasteboardTypes]; return; }
        item.type = MVItemTypeText;
        item.text = s;
    }

    [self _finishCapture:item];
}

// app gửi sang nội dung vừa chép (bản roothide): ghi vào Lịch sử như khi SpringBoard tự đọc bộ nhớ tạm
- (void)_applyAppCapture:(NSDictionary *)c {
    NSString *dir = [_commandRoot stringByAppendingPathComponent:@"incoming"];
    NSMutableArray<NSData *> *datas = [NSMutableArray array]; NSMutableArray *exts = [NSMutableArray array];
    for (NSString *f in c[@"files"]) {
        if (![f isKindOfClass:NSString.class] || [f containsString:@"/"]) continue;
        NSString *p = [dir stringByAppendingPathComponent:f];
        NSData *d = [NSData dataWithContentsOfFile:p];
        if (d.length) { [datas addObject:d]; [exts addObject:f.pathExtension.length ? f.pathExtension : @"jpg"]; }
        [[NSFileManager defaultManager] removeItemAtPath:p error:nil];
    }
    if (gMVSkipOwnCopy && CFAbsoluteTimeGetCurrent() < _ownUntil) { [MVStore log:@"bỏ qua bản chép của CopyHTPN"]; return; }
    if (_paused || _captureSuspended) { [MVStore log:@"[chép] bỏ qua (app gửi): %@", _paused ? @"đang TẠM DỪNG ghi" : @"đang sửa tin"]; return; }
    if (_captureAllowed && !_captureAllowed()) { [MVStore log:@"[chép] bỏ qua: key / dùng thử hết hạn"]; return; }
    if (_expectText && [c[@"text"] isEqualToString:_expectText]) { _expectText = nil; return; }   // dán từ bảng
    MVItem *item = [MVItem new];
    item.uid = [NSUUID UUID].UUIDString;
    item.date = [NSDate date];
    item.sourceApp = [c[@"src"] length] ? c[@"src"] : @"com.apple.springboard";
    if (datas.count) {
        [[NSFileManager defaultManager] createDirectoryAtPath:MVImageDir() withIntermediateDirectories:YES attributes:nil error:nil];
        NSMutableArray *names = [NSMutableArray array];
        for (NSUInteger i = 0; i < datas.count; i++) {
            NSString *name = [NSString stringWithFormat:@"%@-%lu.%@", item.uid, (unsigned long)i, exts[i]];
            if ([datas[i] writeToFile:[MVImageDir() stringByAppendingPathComponent:name] atomically:YES]) [names addObject:name];
        }
        if (!names.count) return;
        item.type = MVItemTypeImage;
        item.imageNames = names; item.imageName = names.firstObject;
        item.imageHash = MVHashOfDatas(datas);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [self thumbnailPathForItem:item]; });
    } else if ([c[@"url"] length]) {
        item.type = MVItemTypeURL; item.text = c[@"url"];
    } else if ([c[@"text"] length]) {
        item.type = MVItemTypeText; item.text = c[@"text"];
    } else return;
    [MVStore log:@"[chép] app %@ gửi sang", item.sourceApp];
    [self _finishCapture:item];
}

// Lưu tin vừa chép (dùng chung: SpringBoard đọc bộ nhớ tạm / app gửi sang ở bản roothide)
- (void)_finishCapture:(MVItem *)item {
    // 100% duplicate (same text, or byte-identical image set): don't store it again,
    // the existing item just becomes the latest copy
    // Trùng với tin đã lưu trong thư mục (Yêu thích / Kho) thì vẫn ghi 1 bản vào Lịch sử,
    // vì Lịch sử ẩn tin yêu thích: không thì chép xong không thấy đâu.
    NSString *key = MVDuplicateKey(item);
    BOOL favDup = NO;
    if (key) {
        for (MVItem *old in _items) {
            if (![MVDuplicateKey(old) isEqualToString:key]) continue;
            if (old.isFavorite) { favDup = YES; continue; }
            if (item.type == MVItemTypeImage) [self _removeFiles:item]; // drop the copy just written
            old.date = item.date;
            [MVStore log:@"[chép] trùng tin cũ → đưa lên đầu (%@)", item.sourceApp];
            [self _saveItems];
            if (!gClient) [MVToast showCopyText:old.text images:old.imageCount];
            if (!gClient) [MVKhach itemCaptured:old];
            return;
        }
    }

    [_items addObject:item];
    [MVStore log:@"[chép] đã ghi %@ từ %@", item.type == MVItemTypeImage ? [NSString stringWithFormat:@"%lu ảnh", (unsigned long)item.imageCount] : [NSString stringWithFormat:@"%lu ký tự", (unsigned long)item.text.length], item.sourceApp];
    [self _trim];
    [self _saveItems];
    if (!gClient) [MVToast showCopyText:item.text images:item.imageCount];
    if (!gClient && !favDup) [MVAutoSort itemCaptured:item];
    if (!gClient) [MVKhach itemCaptured:item];                    // 📒 bài khách tìm nhà (nội dung + link FB)
    if (_autoPhoneNotes && item.type != MVItemTypeImage) [self addPhonesToNote:item];
}

- (void)setMaxItems:(NSInteger)maxItems {
    _maxItems = maxItems;
    if (_items) { [self _trim]; [self _saveItems]; }
}

// Save every image of the copy (5 photos copied together -> 5 files), keeping the
// original bytes (HEIC/JPEG/PNG/GIF) instead of re-encoding, which is faster and lossless.
- (NSArray<NSString *> *)_saveImagesFromPasteboard:(UIPasteboard *)pb uid:(NSString *)uid hash:(NSString **)hashOut {
    NSMutableArray *names = [NSMutableArray array];
    NSMutableArray<NSData *> *datas = [NSMutableArray array];
    NSArray<NSArray<NSString *> *> *typesPerItem = [pb pasteboardTypesForItemSet:nil];
    // JPEG first: it pastes everywhere (HEIC is dropped by some apps, e.g. Facebook)
    NSArray *preferred = @[@"public.jpeg", @"public.png", @"com.compuserve.gif", @"public.heic", @"public.tiff"];

    void (^store)(NSData *, NSString *) = ^(NSData *data, NSString *ext) {
        NSString *name = [NSString stringWithFormat:@"%@-%lu.%@", uid, (unsigned long)names.count, ext];
        [datas addObject:data];
        [MVPendingImages() setObject:data forKey:name];
        NSString *path = [MVImageDir() stringByAppendingPathComponent:name];
        dispatch_async(self->_ioQueue, ^{
            [data writeToFile:path atomically:YES];
            [MVPendingImages() removeObjectForKey:name];
        });
        [names addObject:name];
    };

    for (NSUInteger i = 0; i < typesPerItem.count; i++) {
        NSArray<NSString *> *types = typesPerItem[i];
        NSString *type = nil;
        for (NSString *t in preferred) if ([types containsObject:t]) { type = t; break; }
        if (!type) {
            for (NSString *t in types) {
                UTType *u = [UTType typeWithIdentifier:t];
                if (u && [u conformsToType:UTTypeImage]) { type = t; break; }
            }
        }
        if (!type) continue;
        id value = [[pb valuesForPasteboardType:type inItemSet:[NSIndexSet indexSetWithIndex:i]] firstObject];
        NSData *data = nil;
        NSString *ext = [UTType typeWithIdentifier:type].preferredFilenameExtension ?: @"png";
        if ([value isKindOfClass:NSData.class]) data = value;
        else if ([value isKindOfClass:UIImage.class]) { data = UIImagePNGRepresentation(value); ext = @"png"; }
        if (!data.length) data = [[pb dataForPasteboardType:type inItemSet:[NSIndexSet indexSetWithIndex:i]] firstObject];
        if (data.length) store(data, ext);
    }

    // Fallback: apps that only expose UIImage objects
    if (!names.count) {
        for (UIImage *img in pb.images) {
            NSData *png = UIImagePNGRepresentation(img);
            if (png) store(png, @"png");
        }
    }
    if (hashOut) *hashOut = datas.count ? MVHashOfDatas(datas) : nil;
    return names;
}

- (void)_trim {
    // Only plain history is trimmed; pinned items and items in folders are kept forever
    NSArray *plain = [self.items filteredArrayUsingPredicate:
                      [NSPredicate predicateWithFormat:@"pinned == NO AND folderID == nil"]];
    if ((NSInteger)plain.count <= _maxItems) return;
    for (MVItem *i in [plain subarrayWithRange:NSMakeRange(_maxItems, plain.count - _maxItems)]) {
        [self _removeFiles:i];
        [_items removeObject:i];
    }
}

#pragma mark Item actions

- (void)copyItemToPasteboard:(MVItem *)item { [self copyItemToPasteboard:item text:nil]; }

// Photo bytes as apps accept them when pasting. Many apps (Facebook among them) take
// JPEG/PNG/GIF but silently drop HEIC, so HEIC/TIFF/WebP photos are pasted as a JPEG
// copy (made once, kept in pastejpg/).
static NSString *MVPasteJPEGDir(void) { return [MVDir() stringByAppendingPathComponent:@"pastejpg"]; }
static BOOL MVPasteFriendly(NSString *ext) {
    ext = ext.lowercaseString;
    return [@[@"jpg", @"jpeg", @"png", @"gif"] containsObject:ext];
}
static NSData *MVPasteData(NSString *name, NSString **utiOut) {
    NSData *d = MVImageData(name);
    if (!d) return nil;
    if (MVPasteFriendly(name.pathExtension)) {
        if (utiOut) *utiOut = [UTType typeWithFilenameExtension:name.pathExtension].identifier ?: @"public.jpeg";
        return d;
    }
    NSString *cache = [MVPasteJPEGDir() stringByAppendingPathComponent:[[name stringByDeletingPathExtension] stringByAppendingPathExtension:@"jpg"]];
    NSData *j = [NSData dataWithContentsOfFile:cache];
    if (!j) {
        @autoreleasepool {
            UIImage *img = [UIImage imageWithData:d];
            j = img ? UIImageJPEGRepresentation(img, 0.92) : nil;
        }
        if (j) {
            [[NSFileManager defaultManager] createDirectoryAtPath:MVPasteJPEGDir() withIntermediateDirectories:YES attributes:nil error:nil];
            [j writeToFile:cache atomically:YES];
        }
    }
    if (!j) { if (utiOut) *utiOut = [UTType typeWithFilenameExtension:name.pathExtension].identifier ?: @"public.heic"; return d; }
    if (utiOut) *utiOut = @"public.jpeg";
    return j;
}

// Make the JPEG copies ahead of time so pasting stays instant
- (void)_warmPasteCopies:(MVItem *)item {
    NSArray *names = [item.imageNames copy] ?: (item.imageName ? @[item.imageName] : @[]);
    BOOL need = NO;
    for (NSString *n in names) if (!MVPasteFriendly(n.pathExtension)) need = YES;
    if (!need) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        for (NSString *n in names) @autoreleasepool {
            if (MVPasteFriendly(n.pathExtension)) continue;
            NSString *cache = [MVPasteJPEGDir() stringByAppendingPathComponent:[[n stringByDeletingPathExtension] stringByAppendingPathExtension:@"jpg"]];
            if (![[NSFileManager defaultManager] fileExistsAtPath:cache]) MVPasteData(n, NULL);
        }
    });
}

- (void)warmAllPasteCopies {
    if (gClient) return;
    for (MVItem *i in _items) if (i.imageCount && (i.isFavorite || i.isBundle)) [self _warmPasteCopies:i];
}

- (NSArray *)_pasteboardImageItems:(MVItem *)item {
    NSMutableArray *items = [NSMutableArray array];
    NSArray *names = item.imageNames ?: (item.imageName ? @[item.imageName] : @[]);
    for (NSString *name in names) {
        NSString *uti = nil;
        NSData *d = MVPasteData(name, &uti);
        if (!d) continue;
        [items addObject:@{ uti: d }];
    }
    return items;
}

// Same photo, new file: crop 1–2 px from the edges and re-save as JPEG with a slightly
// different quality, so every post carries photos that aren't byte-identical.
static BOOL gVaryPhotos = YES;
+ (void)setVaryPhotos:(BOOL)on { gVaryPhotos = on; }

static NSData *MVFreshJPEG(NSData *src) {
    UIImage *img = [UIImage imageWithData:src];
    CGImageRef cg = img.CGImage;
    if (!cg) return nil;
    size_t w = CGImageGetWidth(cg), h = CGImageGetHeight(cg);
    if (w < 50 || h < 50) return nil;
    CGFloat l = arc4random_uniform(3), t = arc4random_uniform(3), r = 1 + arc4random_uniform(2), b = 1 + arc4random_uniform(2);
    CGImageRef cut = CGImageCreateWithImageInRect(cg, CGRectMake(l, t, w - l - r, h - t - b));
    if (!cut) return nil;
    UIImage *out = [UIImage imageWithCGImage:cut scale:img.scale orientation:img.imageOrientation];
    CGImageRelease(cut);
    CGFloat q = 0.86 + arc4random_uniform(9) / 100.0;   // 0.86–0.94
    return UIImageJPEGRepresentation(out, q);
}

// ---- 🖼 Ảnh khi đăng: đổi ảnh bìa xoay vòng · đảo thứ tự · ghép ảnh bìa (chỉ lúc dán, ảnh trong kho giữ nguyên) ----
static BOOL MVImgPref(CFStringRef k, BOOL def) {
    CFPropertyListRef v = CFPreferencesCopyAppValue(k, (__bridge CFStringRef)kMVPrefsDomain);
    if (!v) return def;
    BOOL b = [(__bridge id)v respondsToSelector:@selector(boolValue)] ? [(__bridge id)v boolValue] : def;
    CFRelease(v);
    return b;
}
static NSInteger MVImgPrefInt(CFStringRef k, NSInteger def) {
    CFPropertyListRef v = CFPreferencesCopyAppValue(k, (__bridge CFStringRef)kMVPrefsDomain);
    if (!v) return def;
    NSInteger n = [(__bridge id)v respondsToSelector:@selector(integerValue)] ? [(__bridge id)v integerValue] : def;
    CFRelease(v);
    return n;
}
static BOOL MVImgVaryOn(void) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);   // SpringBoard giữ bản cũ trong bộ nhớ: đọc lại cài đặt vừa đổi
    return MVImgPref(CFSTR("imgRotCover"), NO) || MVImgPref(CFSTR("imgShuffle"), NO) || MVImgPref(CFSTR("imgCollage"), NO) || MVImgPref(CFSTR("imgAllOn"), NO) || MVImgPref(CFSTR("imgLogoOn"), NO) || MVImgPref(CFSTR("imgLightOn"), NO)
        || MVImgPref(CFSTR("imgColorOn"), NO) || MVImgPref(CFSTR("imgCrop45"), NO) || MVImgPref(CFSTR("imgLite"), NO) || MVImgPref(CFSTR("imgHazeOn"), NO); }

// Chữ trên ảnh ghép: 2 dòng tuỳ chỉnh, có thể dùng {tieude} {gia} {tang} {dt} {pn} {sdt}
static NSString *MVImgPrefStr(CFStringRef k, NSString *def) {
    CFPropertyListRef v = CFPreferencesCopyAppValue(k, (__bridge CFStringRef)kMVPrefsDomain);
    NSString *s = v ? CFBridgingRelease(v) : nil;
    return [s isKindOfClass:NSString.class] ? s : def;
}
static NSString *MVCollageFill(NSString *tpl, NSDictionary *vals) {
    NSString *out = tpl ?: @"";
    for (NSString *k in vals) out = [out stringByReplacingOccurrencesOfString:[NSString stringWithFormat:@"{%@}", k] withString:vals[k]];
    // dọn dấu ngăn thừa khi có ô trống: "8 triệu ·  · 4 tầng" -> "8 triệu · 4 tầng"
    for (NSString *sep in @[ @"·", @"|", @"-", @"•" ]) {
        NSString *dbl = [NSString stringWithFormat:@"%@ %@", sep, sep];
        while ([out containsString:[NSString stringWithFormat:@"%@  %@", sep, sep]]) out = [out stringByReplacingOccurrencesOfString:[NSString stringWithFormat:@"%@  %@", sep, sep] withString:sep];
        while ([out containsString:dbl]) out = [out stringByReplacingOccurrencesOfString:dbl withString:sep];
    }
    NSCharacterSet *trim = [NSCharacterSet characterSetWithCharactersInString:@" ·|-•"];
    return [out stringByTrimmingCharactersInSet:trim];
}
static NSString *MVCollageCaption(MVItem *it, NSString **line2) {
    NSString *t = [it.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] ?: @"";
    NSString *first = [t componentsSeparatedByString:@"\n"].firstObject ?: @"";
    NSMutableString *f = [first mutableCopy];   // bỏ emoji / ký hiệu đầu, cuối
    while (f.length) { NSRange r = [f rangeOfComposedCharacterSequenceAtIndex:0]; unichar c = [f characterAtIndex:0];
        if ([NSCharacterSet.alphanumericCharacterSet characterIsMember:c]) break; [f deleteCharactersInRange:r]; }
    while (f.length) { NSRange r = [f rangeOfComposedCharacterSequenceAtIndex:f.length - 1]; unichar c = [f characterAtIndex:r.location];
        if ([NSCharacterSet.alphanumericCharacterSet characterIsMember:c] || c == ']' || c == ')' || c == 0xB2) break; [f deleteCharactersInRange:r]; }
    double p = NAN, ar = NAN; NSInteger fl = 0;
    MVParseListing(it, &p, &ar, &fl);
    NSInteger beds = MVBeds(it);
    NSString *phone = MVImgPref(CFSTR("imgCollagePhone"), YES) && NSDate.date.timeIntervalSince1970 > gPSNoPhoneUntil ? MVImgPrefStr(CFSTR("keyBarPhone"), @"") : @"";
    NSDictionary *vals = @{
        @"tieude": f.length > 58 ? [[f substringToIndex:56] stringByAppendingString:@"…"] : f,
        @"gia": !isnan(p) && p > 0 ? (p >= 1000 ? [NSString stringWithFormat:@"%.3g tỷ", p / 1000] : [NSString stringWithFormat:@"%.3g triệu", p]) : @"",
        @"tang": fl > 0 ? [NSString stringWithFormat:@"%ld tầng", (long)fl] : @"",
        @"dt": !isnan(ar) && ar > 0 ? [NSString stringWithFormat:@"%.4gm²", ar] : @"",
        @"pn": beds > 0 ? [NSString stringWithFormat:@"%ld PN", (long)beds] : @"",
        @"sdt": phone.length ? [@"☎ " stringByAppendingString:phone] : @"",
    };
    NSString *l1 = MVCollageFill(MVImgPrefStr(CFSTR("imgCollageL1"), @"{tieude}"), vals);
    NSString *l2 = MVCollageFill(MVImgPrefStr(CFSTR("imgCollageL2"), @"{gia} · {tang} · {dt} · {sdt}"), vals);
    if (line2) *line2 = l2;
    return l1;
}

static NSData *MVCollageJPEG(NSArray<NSData *> *datas, NSUInteger cnt, MVItem *it) {
    NSMutableArray<UIImage *> *ims = [NSMutableArray array];
    for (NSData *d in datas) { UIImage *im = [UIImage imageWithData:d]; if (im) [ims addObject:im]; if (ims.count >= cnt) break; }
    if (ims.count < 2) return nil;
    cnt = ims.count;
    CGSize S = CGSizeMake(1440, 1080);
    CGFloat g = 6;
    NSMutableArray<NSValue *> *rs = [NSMutableArray array];
    if (cnt == 2) { CGFloat w = (S.width - g) / 2; [rs addObject:@(CGRectMake(0, 0, w, S.height))]; [rs addObject:@(CGRectMake(w + g, 0, w, S.height))]; }
    else if (cnt == 3) { CGFloat w = S.width * 0.62, h = (S.height - g) / 2;
        [rs addObject:@(CGRectMake(0, 0, w, S.height))]; [rs addObject:@(CGRectMake(w + g, 0, S.width - w - g, h))]; [rs addObject:@(CGRectMake(w + g, h + g, S.width - w - g, h))]; }
    else { CGFloat w = (S.width - g) / 2, h = (S.height - g) / 2;
        for (int k = 0; k < 4; k++) [rs addObject:@(CGRectMake((k % 2) * (w + g), (k / 2) * (h + g), w, h))]; }
    NSString *l2 = nil, *l1 = MVCollageCaption(it, &l2);
    UIGraphicsImageRendererFormat *fm = [UIGraphicsImageRendererFormat preferredFormat];
    fm.scale = 1; fm.opaque = YES;
    UIImage *out = [[[UIGraphicsImageRenderer alloc] initWithSize:S format:fm] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [UIColor.blackColor setFill]; UIRectFill(CGRectMake(0, 0, S.width, S.height));
        for (NSUInteger k = 0; k < rs.count && k < ims.count; k++) {
            CGRect r = rs[k].CGRectValue; UIImage *im = ims[k];
            CGFloat sc = MAX(r.size.width / MAX(im.size.width, 1), r.size.height / MAX(im.size.height, 1));
            CGSize d = CGSizeMake(im.size.width * sc, im.size.height * sc);
            CGContextSaveGState(ctx.CGContext);
            UIRectClip(r);
            [im drawInRect:CGRectMake(CGRectGetMidX(r) - d.width / 2, CGRectGetMidY(r) - d.height / 2, d.width, d.height)];
            CGContextRestoreGState(ctx.CGContext);
        }
        if (l1.length || l2.length) {   // dải chữ dưới cùng
            CGFloat bh = l2.length ? 190 : 130;
            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
            CGFloat comps[] = { 0, 0, 0, 0, 0, 0, 0, 0.78 };
            CGGradientRef gr = CGGradientCreateWithColorComponents(cs, comps, NULL, 2);
            CGContextDrawLinearGradient(ctx.CGContext, gr, CGPointMake(0, S.height - bh - 60), CGPointMake(0, S.height), 0);
            CGGradientRelease(gr); CGColorSpaceRelease(cs);
            NSShadow *sh = [NSShadow new]; sh.shadowColor = [UIColor colorWithWhite:0 alpha:0.6]; sh.shadowBlurRadius = 6;
            NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new]; ps.lineBreakMode = NSLineBreakByTruncatingTail;
            [l1 drawInRect:CGRectMake(40, S.height - bh + 20, S.width - 80, 70)
            withAttributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:52 weight:UIFontWeightBold], NSForegroundColorAttributeName: UIColor.whiteColor, NSShadowAttributeName: sh, NSParagraphStyleAttributeName: ps }];
            if (l2.length)
                [l2 drawInRect:CGRectMake(40, S.height - bh + 100, S.width - 80, 60)
                withAttributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:40 weight:UIFontWeightSemibold], NSForegroundColorAttributeName: [UIColor colorWithRed:1 green:0.86 blue:0.45 alpha:1], NSShadowAttributeName: sh, NSParagraphStyleAttributeName: ps }];
        }
    }];
    return UIImageJPEGRepresentation(out, 0.9);
}

static NSData *MVGridAllJPEG(NSArray<NSData *> *datas, MVItem *capItem);
static int gGridCap;
static NSString *gVaryLbl;
// Áp dụng lên bộ ảnh sắp dán. Bật nhiều cách thì mỗi lần đăng chọn ngẫu nhiên 1 cách, không trùng cách lần trước của tin đó.
// 0 = đổi ảnh bìa (xoay vòng) · 1 = đảo thứ tự ảnh sau bìa · 2 = ghép ảnh bìa (ảnh đã ghép không lặp lại phía sau)
static void MVVaryPhotos(MVItem *item, NSMutableArray *pbItems, NSMutableArray *datas, NSMutableArray *exts) {
    NSUInteger N = datas.count;
    if (N < 2 || !item.uid) return;
    NSMutableArray *modes = [NSMutableArray array];
    if (MVImgPref(CFSTR("imgRotCover"), NO)) [modes addObject:@0];
    if (MVImgPref(CFSTR("imgShuffle"), NO) && N > 2) [modes addObject:@1];
    if (MVImgPref(CFSTR("imgCollage"), NO)) [modes addObject:@2];
    if (MVImgPref(CFSTR("imgAllOn"), NO)) [modes addObject:@3];
    if (!modes.count) return;
    // xoay vòng: mỗi tin đi hết các cách đang bật theo thứ tự ngẫu nhiên rồi mới lặp, 2 lần liền nhau không trùng
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *cnt = [[ud dictionaryForKey:@"MVImgVaryCount"] ?: @{} mutableCopy];
    NSMutableDictionary *last = [[ud dictionaryForKey:@"MVImgVaryLast"] ?: @{} mutableCopy];
    NSMutableDictionary *bags = [[ud dictionaryForKey:@"MVImgVaryBag"] ?: @{} mutableCopy];
    NSUInteger n = [cnt[item.uid] unsignedIntegerValue];
    NSNumber *prev = last[item.uid];
    NSMutableArray *bag = [NSMutableArray array];
    for (NSNumber *m in ([bags[item.uid] isKindOfClass:NSArray.class] ? bags[item.uid] : @[])) if ([modes containsObject:m]) [bag addObject:m];
    if (!bag.count) {
        bag = [modes mutableCopy];
        for (NSUInteger i = bag.count; i > 1; i--) [bag exchangeObjectAtIndex:i - 1 withObjectAtIndex:arc4random_uniform((uint32_t)i)];
        if (bag.count > 1 && prev && [bag.firstObject isEqual:prev]) { [bag addObject:bag.firstObject]; [bag removeObjectAtIndex:0]; }
    }
    NSInteger mode = [bag.firstObject integerValue];
    [bag removeObjectAtIndex:0];
    cnt[item.uid] = @(n + 1); last[item.uid] = @(mode); bags[item.uid] = bag;
    if (cnt.count > 3000) { [cnt removeAllObjects]; [last removeAllObjects]; [bags removeAllObjects]; }
    [ud setObject:cnt forKey:@"MVImgVaryCount"]; [ud setObject:last forKey:@"MVImgVaryLast"]; [ud setObject:bags forKey:@"MVImgVaryBag"];
    gVaryLbl = @[ @"🔀 Đổi ảnh bìa", @"⇅ Đảo thứ tự ảnh", @"▦ Ghép ảnh bìa", @"🖼 Ghép tất cả ảnh" ][MIN(MAX(mode, 0), 3)];   // báo cùng logo ở MVVaryAll
    if (mode == 3) {   // 🖼 All: thay cả bộ bằng 1 ảnh ghép tất cả ảnh (như bình luận)
        gGridCap = -1;
        NSData *j = MVGridAllJPEG(datas, item);
        if (!j) return;
        [pbItems removeAllObjects]; [datas removeAllObjects]; [exts removeAllObjects];
        [pbItems addObject:@{ @"public.jpeg": j }]; [datas addObject:j]; [exts addObject:@"jpg"];
        return;
    }

    NSMutableArray *order = [NSMutableArray array];
    for (NSUInteger k = 0; k < N; k++) [order addObject:@(k)];
    NSUInteger shift = (n / MAX(modes.count, 1)) % N;               // vòng bìa riêng của tin, chạy dần theo số lần đăng
    if (mode == 0 || mode == 2) {
        NSUInteger c0 = mode == 0 ? (shift == 0 && N > 1 ? 1 : shift) : shift;   // cách 0 luôn đổi bìa khác ảnh gốc
        NSArray *rot = [[order subarrayWithRange:NSMakeRange(c0, N - c0)] arrayByAddingObjectsFromArray:[order subarrayWithRange:NSMakeRange(0, c0)]];
        if (mode == 0) { NSNumber *cover = rot.firstObject; [order removeObject:cover]; [order insertObject:cover atIndex:0]; }
        else order = [rot mutableCopy];
    }
    if (mode == 1) {   // giữ bìa, xáo phần sau (hạt giống theo lần đăng: mỗi lần một thứ tự)
        srand48((long)(n * 7919 + item.uid.hash % 10007 + arc4random_uniform(997)));
        for (NSUInteger i = N - 1; i > 1; i--) { NSUInteger j = 1 + (NSUInteger)(drand48() * i); [order exchangeObjectAtIndex:i withObjectAtIndex:j]; }
    }
    NSArray *p0 = [pbItems copy], *d0 = [datas copy], *e0 = [exts copy];
    [pbItems removeAllObjects]; [datas removeAllObjects]; [exts removeAllObjects];
    for (NSNumber *k in order) { [pbItems addObject:p0[k.unsignedIntegerValue]]; [datas addObject:d0[k.unsignedIntegerValue]]; [exts addObject:e0[k.unsignedIntegerValue]]; }
    if (mode == 2) {   // ghép: 0 = 2 ảnh · 1 = 3 · 2 = 4 · 3 = xen kẽ (lần ghép, lần ảnh đơn)
        NSInteger lay = MVImgPrefInt(CFSTR("imgCollageN"), 1);
        if (lay == 3 && (n / MAX(modes.count, 1)) % 2 == 1) return;  // lượt ảnh đơn
        NSUInteger c = MIN((NSUInteger)(lay == 0 ? 2 : lay == 2 ? 4 : 3), N);
        NSData *j = MVCollageJPEG(datas, c, item);
        if (!j) return;
        NSRange used = NSMakeRange(0, c);                            // ảnh đã nằm trong ảnh ghép: bỏ, không lặp lại phía sau
        [pbItems removeObjectsInRange:used]; [datas removeObjectsInRange:used]; [exts removeObjectsInRange:used];
        [pbItems insertObject:@{ @"public.jpeg": j } atIndex:0]; [datas insertObject:j atIndex:0]; [exts insertObject:@"jpg" atIndex:0];
    }
}


// ================= 🏷 LOGO SĐT trên ảnh khi đăng =================
// 9 mẫu (V1 V2 V3 V5 vuông · T1–T5 tròn), xoay mẫu mỗi lượt đăng; góc đổi theo lượt, luôn tránh 2 góc nhiều chi tiết nhất.
static NSArray<NSString *> *MVLogoAllIDs(void) { return @[ @"V1", @"V2", @"V3", @"V5", @"T1", @"T2", @"T3", @"T4", @"T5" ]; }
static UIColor *LGc(unsigned h, CGFloat a) { return [UIColor colorWithRed:((h >> 16) & 255) / 255.0 green:((h >> 8) & 255) / 255.0 blue:(h & 255) / 255.0 alpha:a]; }
// chữ canh giữa, y = đường chân chữ (như SVG)
static void LGText(NSString *t, CGFloat cx, CGFloat y, CGFloat size, UIFontWeight w, UIColor *c, CGFloat kern) {
    if (!t.length) return;
    UIFont *f = [UIFont systemFontOfSize:size weight:w];
    NSDictionary *at = @{ NSFontAttributeName: f, NSForegroundColorAttributeName: c, NSKernAttributeName: @(kern) };
    CGSize z = [t sizeWithAttributes:at];
    CGFloat maxW = 108;
    if (z.width > maxW) { f = [UIFont systemFontOfSize:size * maxW / z.width weight:w];
        at = @{ NSFontAttributeName: f, NSForegroundColorAttributeName: c, NSKernAttributeName: @(kern * maxW / z.width) }; z = [t sizeWithAttributes:at]; }
    [t drawAtPoint:CGPointMake(cx - z.width / 2, y - f.ascender) withAttributes:at];
}
static void LGSym(NSString *name, CGRect r, UIColor *c) {
    UIImage *im = [[UIImage systemImageNamed:name withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:r.size.height weight:UIImageSymbolWeightBold]] imageWithTintColor:c renderingMode:UIImageRenderingModeAlwaysOriginal];
    if (!im) return;
    CGFloat s = MIN(r.size.width / im.size.width, r.size.height / im.size.height);
    CGSize d = CGSizeMake(im.size.width * s, im.size.height * s);
    [im drawInRect:CGRectMake(CGRectGetMidX(r) - d.width / 2, CGRectGetMidY(r) - d.height / 2, d.width, d.height)];
}
static void LGArcText(NSString *t, CGFloat cx, CGFloat cy, CGFloat r, CGFloat size, UIColor *c) {   // chữ uốn cong phía trên vòng tròn
    CGContextRef g = UIGraphicsGetCurrentContext();
    UIFont *f = [UIFont systemFontOfSize:size weight:UIFontWeightBold];
    NSDictionary *at = @{ NSFontAttributeName: f, NSForegroundColorAttributeName: c };
    CGFloat total = 0; NSMutableArray *ws = [NSMutableArray array];
    for (NSUInteger i = 0; i < t.length; i++) { CGFloat w = [[t substringWithRange:NSMakeRange(i, 1)] sizeWithAttributes:at].width + size * 0.22; [ws addObject:@(w)]; total += w; }
    CGFloat ang = -M_PI_2 - (total / r) / 2;
    for (NSUInteger i = 0; i < t.length; i++) {
        CGFloat w = [ws[i] doubleValue], a = ang + (w / 2) / r;
        CGContextSaveGState(g);
        CGContextTranslateCTM(g, cx + r * cos(a), cy + r * sin(a));
        CGContextRotateCTM(g, a + M_PI_2);
        NSString *ch = [t substringWithRange:NSMakeRange(i, 1)];
        CGSize z = [ch sizeWithAttributes:at];
        [ch drawAtPoint:CGPointMake(-z.width / 2, -f.ascender) withAttributes:at];
        CGContextRestoreGState(g);
        ang += w / r;
    }
}
static UIImage *MVLogoImage(NSString *sid, CGFloat px, NSString *phone, NSString *t1, NSString *t2) {
    NSString *p1 = phone, *p2 = @"";
    NSRange sp = [phone rangeOfString:@" "];
    if (sp.location != NSNotFound) { p1 = [phone substringToIndex:sp.location]; p2 = [phone substringFromIndex:sp.location + 1]; }
    else if (phone.length > 6) { p1 = [phone substringToIndex:4]; p2 = [phone substringFromIndex:4]; }
    UIGraphicsImageRendererFormat *fm = [UIGraphicsImageRendererFormat preferredFormat]; fm.scale = 1; fm.opaque = NO;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(px, px) format:fm] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef g = ctx.CGContext;
        CGContextScaleCTM(g, px / 120.0, px / 120.0);
        UIFontWeight H = UIFontWeightHeavy, B = UIFontWeightBold;
        UIColor *W = UIColor.whiteColor, *K = LGc(0x1c1c1e, 1);
        if ([sid isEqualToString:@"V1"]) {
            UIBezierPath *r = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(2, 2, 116, 116) cornerRadius:18];
            [LGc(0x0F3D2E, 1) setFill]; [r fill]; [LGc(0x7CF2B0, 1) setStroke]; r.lineWidth = 3; [r stroke];
            LGSym(@"house.fill", CGRectMake(44, 14, 32, 32), LGc(0x7CF2B0, 1));
            LGText(t1.uppercaseString, 60, 70, 9.5, UIFontWeightSemibold, LGc(0xcfe9dc, 1), 1.2);
            LGText(p1, 60, 88, 15, H, W, 0); LGText(p2, 60, 105, 15, H, LGc(0x7CF2B0, 1), 0);
        } else if ([sid isEqualToString:@"V2"]) {
            [LGc(0xEF9F27, 1) setFill]; [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(2, 2, 116, 116) cornerRadius:14] fill];
            UIBezierPath *d = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(10, 10, 100, 100) cornerRadius:9];
            CGFloat dash[] = { 4, 3 }; [d setLineDash:dash count:2 phase:0]; d.lineWidth = 2; [K setStroke]; [d stroke];
            LGSym(@"phone.fill", CGRectMake(46, 18, 28, 28), K);
            LGText(p1, 60, 76, 17, UIFontWeightBlack, K, 0); LGText(p2, 60, 96, 17, UIFontWeightBlack, K, 0);
        } else if ([sid isEqualToString:@"V3"]) {
            [W setFill]; [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(2, 2, 116, 116) cornerRadius:10] fill];
            [LGc(0x185FA5, 1) setFill]; [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(2, 2, 116, 36) byRoundingCorners:UIRectCornerTopLeft | UIRectCornerTopRight cornerRadii:CGSizeMake(10, 10)] fill];
            LGText(@"XEM NHÀ", 60, 25, 11, B, W, 1);
            LGText(p1, 60, 66, 18, H, LGc(0x185FA5, 1), 0); LGText(p2, 60, 88, 18, H, LGc(0x185FA5, 1), 0);
            LGText(t2, 60, 106, 8.5, UIFontWeightRegular, LGc(0x666666, 1), 0);
        } else if ([sid isEqualToString:@"V5"]) {
            UIBezierPath *h = [UIBezierPath bezierPath];
            [h moveToPoint:CGPointMake(60, 6)]; [h addLineToPoint:CGPointMake(114, 48)]; [h addLineToPoint:CGPointMake(114, 114)];
            [h addLineToPoint:CGPointMake(6, 114)]; [h addLineToPoint:CGPointMake(6, 48)]; [h closePath];
            [LGc(0xA32D2D, 1) setFill]; [h fill]; h.lineWidth = 3; h.lineJoinStyle = kCGLineJoinRound; [W setStroke]; [h stroke];
            LGText(@"☎ GỌI NGAY", 60, 58, 10, UIFontWeightSemibold, LGc(0xfcd9d9, 1), 1);
            LGText(p1, 60, 80, 16, H, W, 0); LGText(p2, 60, 100, 16, H, W, 0);
        } else if ([sid isEqualToString:@"T1"]) {
            [LGc(0xEF9F27, 1) setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(3, 3, 114, 114)] fill];
            UIBezierPath *o = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(11, 11, 98, 98)]; o.lineWidth = 2; [W setStroke]; [o stroke];
            LGSym(@"phone.fill", CGRectMake(48, 18, 24, 24), K);
            LGText(p1, 60, 68, 16, UIFontWeightBlack, K, 0); LGText(p2, 60, 86, 16, UIFontWeightBlack, K, 0);
        } else if ([sid isEqualToString:@"T2"]) {
            [W setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(3, 3, 114, 114)] fill];
            UIColor *gr = LGc(0x1D9E75, 1); [gr setStroke];
            UIBezierPath *o1 = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(6, 6, 108, 108)]; o1.lineWidth = 4; [o1 stroke];
            UIBezierPath *o2 = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(20, 20, 80, 80)]; o2.lineWidth = 1.5; [o2 stroke];
            LGArcText(t1.uppercaseString, 60, 60, 44, 8.5, gr);
            LGText(p1, 60, 60, 14, H, LGc(0x0F3D2E, 1), 0); LGText(p2, 60, 77, 14, H, LGc(0x0F3D2E, 1), 0);
            LGText(@"★ ★ ★", 60, 95, 9, UIFontWeightRegular, gr, 0);
        } else if ([sid isEqualToString:@"T3"]) {
            UIBezierPath *o = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(3, 3, 114, 114)];
            [LGc(0x0d1b2a, 1) setFill]; [o fill]; o.lineWidth = 3; [LGc(0x4A9CFF, 1) setStroke]; [o stroke];
            LGSym(@"house.fill", CGRectMake(46, 14, 28, 28), LGc(0x4A9CFF, 1));
            LGText(p1, 60, 68, 15, H, W, 0); LGText(p2, 60, 86, 15, H, LGc(0x85B7EB, 1), 0);
            LGText(t2.uppercaseString, 60, 101, 7.5, UIFontWeightSemibold, LGc(0x85B7EB, 1), 1.2);
        } else if ([sid isEqualToString:@"T4"]) {
            [LGc(0xA32D2D, 1) setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(3, 3, 114, 114)] fill];
            [W setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(16, 16, 88, 88)] fill];
            LGText(@"XEM NHÀ", 60, 54, 9, B, LGc(0xA32D2D, 1), 1);
            LGText(p1, 60, 71, 14, UIFontWeightBlack, K, 0); LGText(p2, 60, 87, 14, UIFontWeightBlack, K, 0);
        } else {   // T5 kính mờ
            UIBezierPath *o = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(3, 3, 114, 114)];
            [[UIColor colorWithWhite:0 alpha:0.45] setFill]; [o fill]; o.lineWidth = 2.5; [[UIColor colorWithWhite:1 alpha:0.85] setStroke]; [o stroke];
            LGSym(@"phone.fill", CGRectMake(49, 20, 22, 22), LGc(0xFAC775, 1));
            LGText(p1, 60, 68, 16, B, W, 0); LGText(p2, 60, 86, 16, B, W, 0);
        }
    }];
}
UIImage *MVLogoPreview(NSString *sid, CGFloat px, NSString *phone, NSString *t1, NSString *t2) {   // ảnh xem trước (menu chọn mẫu)
    return MVLogoImage(sid, px, phone.length ? phone : @"0977 003 393", t1 ?: @"Cho thuê nhà", t2 ?: @"Hà Đông");
}
// độ "nhiều chi tiết" của 4 góc (0 TL, 1 TR, 2 BL, 3 BR): tổng chênh sáng giữa các điểm cạnh nhau trên ảnh thu nhỏ
static void MVLogoBusy(UIImage *im, CGFloat frac, double out[4]) {
    const int GW = 48, GH = 36;
    uint8_t px[GW * GH];
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceGray();
    CGContextRef c = CGBitmapContextCreate(px, GW, GH, 8, GW, cs, (CGBitmapInfo)kCGImageAlphaNone);
    CGColorSpaceRelease(cs);
    for (int k = 0; k < 4; k++) out[k] = 0;
    if (!c) return;
    CGContextDrawImage(c, CGRectMake(0, 0, GW, GH), im.CGImage);
    CGContextRelease(c);
    int bw = MAX(4, (int)(GW * frac * 1.3)), bh = MAX(4, (int)(GW * frac * 1.3 * 1.0));
    bh = MIN(bh, GH / 2);
    for (int k = 0; k < 4; k++) {
        int x0 = (k % 2) ? GW - bw : 0, y0 = (k < 2) ? 0 : GH - bh;   // bitmap: hàng 0 = trên
        double sum = 0;
        for (int y = y0; y < y0 + bh; y++) for (int x = x0; x < x0 + bw; x++) {
            int v = px[y * GW + x];
            if (x + 1 < x0 + bw) sum += abs(v - px[y * GW + x + 1]);
            if (y + 1 < y0 + bh) sum += abs(v - px[(y + 1) * GW + x]);
        }
        out[k] = sum / (bw * bh);
    }
}
static NSString *gLogoLbl;
static void MVLogoApply(MVItem *item, NSMutableArray *pbItems, NSMutableArray *datas, NSMutableArray *exts) {
    gLogoLbl = nil;
    NSUInteger N = datas.count;
    if (!N || !MVImgPref(CFSTR("imgLogoOn"), NO)) return;
    if (NSDate.date.timeIntervalSince1970 < gPSNoLogoUntil) { gPSNoLogoUntil = 0; gLogoLbl = @"🏷 Nhóm cấm logo · đã bỏ logo"; return; }
    NSString *phone = MVImgPrefStr(CFSTR("logoPhone"), @"0977 003 393");
    if (!phone.length) return;
    NSString *t1 = MVImgPrefStr(CFSTR("logoText1"), @"Cho thuê nhà"), *t2 = MVImgPrefStr(CFSTR("logoText2"), @"Hà Đông");
    NSMutableArray *ids = [NSMutableArray array];
    for (NSString *x in [MVImgPrefStr(CFSTR("logoStyles"), @"") componentsSeparatedByString:@","])
        if ([MVLogoAllIDs() containsObject:x]) [ids addObject:x];
    if (!ids.count) ids = [MVLogoAllIDs() mutableCopy];
    NSInteger where = MVImgPrefInt(CFSTR("logoWhere"), 0);
    CGFloat frac = MIN(MAX(MVImgPrefInt(CFSTR("logoSize"), 18), 10), 35) / 100.0;
    CGFloat alpha = MIN(MAX(MVImgPrefInt(CFSTR("logoAlpha"), 88), 40), 100) / 100.0;
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    NSInteger turn = [ud integerForKey:@"MVLogoTurn"];
    [ud setInteger:turn + 1 forKey:@"MVLogoTurn"];
    NSString *sid = ids[(NSUInteger)turn % ids.count];   // xoay mẫu mỗi lượt đăng
    NSMutableDictionary *lastC = [[ud dictionaryForKey:@"MVLogoLastCorner"] ?: @{} mutableCopy];
    NSMutableIndexSet *targets = [NSMutableIndexSet indexSetWithIndex:0];
    if (where == 2) [targets addIndexesInRange:NSMakeRange(0, N)];
    else if (where == 1 && N > 1) [targets addIndex:1 + arc4random_uniform((uint32_t)(N - 1))];
    NSArray *cn = @[ @"trên trái", @"trên phải", @"dưới trái", @"dưới phải" ];
    __block NSString *coverCorner = nil;
    [targets enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) { @autoreleasepool {
        UIImage *im = [UIImage imageWithData:datas[i]];
        if (!im.CGImage) return;
        double busy[4]; MVLogoBusy(im, frac, busy);
        int order[4] = { 0, 1, 2, 3 };
        for (int a = 0; a < 4; a++) for (int b = a + 1; b < 4; b++) if (busy[order[b]] < busy[order[a]]) { int t = order[a]; order[a] = order[b]; order[b] = t; }
        NSString *key = [NSString stringWithFormat:@"%@#%lu", item.uid ?: @"", (unsigned long)MIN(i, 1)];
        NSNumber *prev = lastC[key];
        int corner = order[0];                                   // 2 góc ít chi tiết nhất: đổi qua lại mỗi lượt
        if (prev && prev.intValue == order[0] && busy[order[1]] < busy[order[0]] * 1.8 + 4) corner = order[1];
        lastC[key] = @(corner);
        CGSize S = im.size;
        CGFloat side = MIN(S.width, S.height), lw = ceil(S.width * frac);
        lw = MIN(lw, side * 0.42);
        CGFloat pad = ceil(side * 0.03);
        UIImage *logo = MVLogoImage(sid, lw, phone, t1, t2);
        CGRect r = CGRectMake((corner % 2) ? S.width - lw - pad : pad, corner < 2 ? pad : S.height - lw - pad, lw, lw);
        UIGraphicsImageRendererFormat *fm = [UIGraphicsImageRendererFormat preferredFormat]; fm.scale = im.scale; fm.opaque = YES;
        UIImage *out = [[[UIGraphicsImageRenderer alloc] initWithSize:S format:fm] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [im drawInRect:CGRectMake(0, 0, S.width, S.height)];
            [logo drawInRect:r blendMode:kCGBlendModeNormal alpha:alpha];
        }];
        NSData *j = UIImageJPEGRepresentation(out, 0.9);
        if (!j) return;
        pbItems[i] = @{ @"public.jpeg": j }; datas[i] = j; exts[i] = @"jpg";
        if (i == 0) coverCorner = cn[corner];
    } }];
    if (lastC.count > 3000) [lastC removeAllObjects];
    [ud setObject:lastC forKey:@"MVLogoLastCorner"];
    gLogoLbl = [NSString stringWithFormat:@"🏷 Logo %@ · %@%@", sid, coverCorner ?: @"", targets.count > 1 ? [NSString stringWithFormat:@" · %lu ảnh", (unsigned long)targets.count] : @""];
}
// Tất cả xử lý ảnh khi đăng: kiểu ảnh (xoay vòng) rồi logo, báo 1 dòng
static void MVVaryAll(MVItem *item, NSMutableArray *pbItems, NSMutableArray *datas, NSMutableArray *exts) {
    gVaryLbl = nil;
    MVVaryPhotos(item, pbItems, datas, exts);
    NSString *lightLbl = nil;
    // ảnh đã upright (ảnh chụp dọc có hướng) → vẽ lại đúng chiều, cỡ tối đa maxSide (0 = giữ cỡ)
    UIImage *(^upright)(UIImage *, CGFloat) = ^UIImage *(UIImage *im, CGFloat maxSide) {
        CGSize z = im.size; CGFloat m = MAX(z.width, z.height);
        CGFloat k = maxSide > 0 && m > maxSide ? maxSide / m : 1;
        if (k == 1 && im.imageOrientation == UIImageOrientationUp) return im;
        CGSize d = CGSizeMake(round(z.width * k), round(z.height * k));
        UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat]; f.scale = 1; f.opaque = YES;
        return [[[UIGraphicsImageRenderer alloc] initWithSize:d format:f] imageWithActions:^(__unused id c) { [im drawInRect:CGRectMake(0, 0, d.width, d.height)]; }];
    };
    BOOL lite = MVImgPref(CFSTR("imgLite"), NO);
    NSInteger L = MVImgPref(CFSTR("imgLightOn"), NO) ? MIN(MAX(MVImgPrefInt(CFSTR("imgLightLvl"), 1), 1), 3) : 0;
    NSInteger Cl = MVImgPref(CFSTR("imgColorOn"), NO) ? MIN(MAX(MVImgPrefInt(CFSTR("imgColorLvl"), 1), 1), 3 + HTPNStyleCount) : 0;
    NSInteger C = Cl <= 3 ? Cl : 0;                      // 1–3: cân / tươi / đậm (Core Image)
    int styleID = Cl > 3 ? (int)(Cl - 3) : 0;           // 4…: 20 kiểu màu của XoalogoHTPN
    float styleAmt = MIN(MAX(MVImgPrefInt(CFSTR("imgStyleAmt"), 80), 10), 100) / 100.f;
    NSInteger Hz = MVImgPref(CFSTR("imgHazeOn"), NO) ? MIN(MAX(MVImgPrefInt(CFSTR("imgHazeLvl"), 1), 1), 4) : 0;
    // chạy bộ lọc điểm ảnh (khử mờ / kiểu màu) trên bản RGBA của ảnh
    UIImage *(^rgba)(UIImage *, void (^)(uint8_t *, int, int, int)) = ^UIImage *(UIImage *im, void (^fx)(uint8_t *, int, int, int)) {
        CGImageRef cg = im.CGImage; if (!cg) return im;
        int w = (int)CGImageGetWidth(cg), h = (int)CGImageGetHeight(cg), st = w * 4;
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGContextRef c = CGBitmapContextCreate(NULL, w, h, 8, st, cs, kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big);
        CGColorSpaceRelease(cs);
        if (!c) return im;
        CGContextDrawImage(c, CGRectMake(0, 0, w, h), cg);
        fx((uint8_t *)CGBitmapContextGetData(c), w, h, st);
        CGImageRef o = CGBitmapContextCreateImage(c); CGContextRelease(c);
        if (!o) return im;
        UIImage *r = [UIImage imageWithCGImage:o]; CGImageRelease(o);
        return r;
    };
    __block NSUInteger hazed = 0;
    NSUInteger shrunk = 0, lit = 0;
    if (lite || L || C || styleID || Hz) for (NSUInteger i = 0; i < datas.count; i++) @autoreleasepool {   // 🪶 thu 2048 trước cho các bước sau nhanh · ☀️ 🎨
        UIImage *im = [UIImage imageWithData:datas[i]];
        if (!im) continue;
        UIImage *u = lite ? upright(im, 2048) : im;
        BOOL changed = u != im;
        if (Hz) {   // 🌫 khử mờ trước (sương / chói trắng), rồi mới sáng / màu
            __block float used = 0;
            UIImage *d = rgba(upright(u, 0), ^(uint8_t *p, int w, int h, int st) { used = HTPNDehaze(p, w, h, st, (int)Hz); });
            if (used > 0 && d) { u = d; changed = YES; hazed++; }
        }
        if (L || C) { UIImage *a2 = [MVPhotoEnhance adjust:upright(u, 0) light:L color:C]; if (a2) { u = a2; changed = YES; lit++; } }
        if (styleID) { UIImage *s2 = rgba(upright(u, 0), ^(uint8_t *p, int w, int h, int st) { HTPNApplyStyle(p, w, h, st, styleID, styleAmt); }); if (s2) { u = s2; changed = YES; lit++; } }
        if (!changed) continue;
        NSData *j = UIImageJPEGRepresentation(u, 0.9);
        if (!j) continue;
        if (lite && u.size.width * u.scale <= 2048.5 && u.size.height * u.scale <= 2048.5 && MAX(im.size.width, im.size.height) > 2048) shrunk++;
        pbItems[i] = @{ @"public.jpeg": j }; datas[i] = j; exts[i] = @"jpg";
    }
    NSMutableArray *fx = [NSMutableArray array];
    if (L && lit) [fx addObject:[@"☀️ sáng " stringByAppendingString:@[ @"nhẹ", @"vừa", @"mạnh" ][L - 1]]];
    if (C && lit) [fx addObject:[@"🎨 màu " stringByAppendingString:@[ @"cân", @"tươi", @"đậm" ][C - 1]]];
    if (styleID && lit) [fx addObject:[NSString stringWithFormat:@"🎨 %s %d%%", HTPNStyleName(styleID), (int)lroundf(styleAmt * 100)]];
    if (hazed) [fx addObject:[NSString stringWithFormat:@"🌫 khử mờ %lu ảnh", (unsigned long)hazed]];
    if (shrunk) [fx addObject:[NSString stringWithFormat:@"🪶 %lu ảnh về 2048px", (unsigned long)shrunk]];
    if (MVImgPref(CFSTR("imgCrop45"), NO) && datas.count) @autoreleasepool {   // 📐 ảnh bìa: cắt giữa thành khung dọc 4:5
        UIImage *im = [UIImage imageWithData:datas[0]];
        if (im) {
            im = upright(im, 0);
            CGSize z = im.size; CGRect r;
            if (z.width / z.height > 0.8) { CGFloat w = round(z.height * 0.8); r = CGRectMake(round((z.width - w) / 2), 0, w, z.height); }
            else { CGFloat h = round(z.width / 0.8); r = CGRectMake(0, round((z.height - h) / 2), z.width, h); }
            if (fabs(z.width / z.height - 0.8) > 0.01) {
                UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat]; f.scale = 1; f.opaque = YES;
                UIImage *c = [[[UIGraphicsImageRenderer alloc] initWithSize:r.size format:f] imageWithActions:^(__unused id x) { [im drawAtPoint:CGPointMake(-r.origin.x, -r.origin.y)]; }];
                NSData *j = UIImageJPEGRepresentation(c, 0.9);
                if (j) { pbItems[0] = @{ @"public.jpeg": j }; datas[0] = j; exts[0] = @"jpg"; [fx addObject:@"📐 bìa 4:5"]; }
            }
        }
    }
    if (fx.count) lightLbl = [fx componentsJoinedByString:@" · "];
    MVLogoApply(item, pbItems, datas, exts);
    NSString *note = gPasteNote; gPasteNote = nil;
    NSMutableArray *ln = [NSMutableArray array];
    if (note.length) [ln addObject:[@"✨ Dán qua script " stringByAppendingString:note]];
    if (gVaryLbl) [ln addObject:[@"🖼 Ảnh: " stringByAppendingString:gVaryLbl]];
    if (lightLbl) [ln addObject:lightLbl];
    if (gLogoLbl) [ln addObject:gLogoLbl];
    if (!ln.count) return;
    NSString *msg = [ln componentsJoinedByString:@"\n"];
    dispatch_async(dispatch_get_main_queue(), ^{ [MVToast showMessage:msg]; });
}

// 🧩 Ghép TẤT CẢ ảnh của tin thành 1 ảnh lớn (lưới), kèm dải chữ dưới cùng — để đi bình luận (bình luận chỉ gửi được 1 ảnh)
static int gGridCap = -1;   // -1: theo cài đặt · 0/1: app gửi kèm (bật/tắt chữ trên ảnh ghép, đúng như menu đang hiện)
static NSData *MVGridAllJPEG(NSArray<NSData *> *datas, MVItem *capItem) {
    NSMutableArray<UIImage *> *ims = [NSMutableArray array];
    for (NSData *d in datas) @autoreleasepool {
        UIImage *im = [UIImage imageWithData:d];
        if (!im) continue;
        CGFloat side = 720, sc = MIN(1, side / MAX(MIN(im.size.width, im.size.height), 1));   // thu nhỏ trước cho nhẹ máy
        CGSize z = CGSizeMake(ceil(im.size.width * sc), ceil(im.size.height * sc));
        UIGraphicsImageRendererFormat *f0 = [UIGraphicsImageRendererFormat preferredFormat]; f0.scale = 1;
        UIImage *sm = [[[UIGraphicsImageRenderer alloc] initWithSize:z format:f0] imageWithActions:^(__unused UIGraphicsImageRendererContext *c) { [im drawInRect:CGRectMake(0, 0, z.width, z.height)]; }];
        [ims addObject:sm];
        if (ims.count >= 16) break;
    }
    NSUInteger N = ims.count;
    if (N < 2) return nil;
    NSUInteger cols = N <= 4 ? 2 : N <= 9 ? 3 : 4, rows = (N + cols - 1) / cols;
    CGFloat W = 1800, g = 6, cw = floor((W - g * (cols - 1)) / cols), ch = cw;
    if (N == 2) ch = cw * 1.3;   // 2 ảnh: ô cao hơn cho đỡ trống
    BOOL capOn = gGridCap >= 0 ? gGridCap == 1 : MVImgPref(CFSTR("imgAllCaption"), YES);
    NSString *l2 = nil, *l1 = capOn ? MVCollageCaption(capItem, &l2) : nil;
    CGFloat band = (l1.length || l2.length) ? (l2.length ? 200 : 130) : 0;
    CGSize S = CGSizeMake(W, rows * ch + (rows - 1) * g + band);
    UIGraphicsImageRendererFormat *fm = [UIGraphicsImageRendererFormat preferredFormat];
    fm.scale = 1; fm.opaque = YES;
    UIImage *out = [[[UIGraphicsImageRenderer alloc] initWithSize:S format:fm] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [[UIColor colorWithWhite:0.08 alpha:1] setFill]; UIRectFill(CGRectMake(0, 0, S.width, S.height));
        for (NSUInteger k = 0; k < N; k++) {
            NSUInteger r = k / cols, inRow = (r == rows - 1) ? N - r * cols : cols, c = k % cols;
            CGFloat w = inRow == cols ? cw : floor((W - g * (inRow - 1)) / inRow);   // hàng cuối thiếu ảnh: giãn cho kín
            CGRect rc = CGRectMake(c * (w + g), r * (ch + g), w, ch);
            UIImage *im = ims[k];
            CGFloat sc = MAX(rc.size.width / MAX(im.size.width, 1), rc.size.height / MAX(im.size.height, 1));
            CGSize d = CGSizeMake(im.size.width * sc, im.size.height * sc);
            CGContextSaveGState(ctx.CGContext);
            UIRectClip(rc);
            [im drawInRect:CGRectMake(CGRectGetMidX(rc) - d.width / 2, CGRectGetMidY(rc) - d.height / 2, d.width, d.height)];
            CGContextRestoreGState(ctx.CGContext);
        }
        if (band > 0) {
            CGFloat y0 = S.height - band;
            [[UIColor colorWithWhite:0.05 alpha:1] setFill]; UIRectFill(CGRectMake(0, y0, W, band));
            NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new]; ps.lineBreakMode = NSLineBreakByTruncatingTail;
            if (l1.length) [l1 drawInRect:CGRectMake(44, y0 + 26, W - 88, 76) withAttributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:60 weight:UIFontWeightBold], NSForegroundColorAttributeName: UIColor.whiteColor, NSParagraphStyleAttributeName: ps }];
            if (l2.length) [l2 drawInRect:CGRectMake(44, y0 + (l1.length ? 112 : 30), W - 88, 64) withAttributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:46 weight:UIFontWeightSemibold], NSForegroundColorAttributeName: [UIColor colorWithRed:1 green:0.86 blue:0.45 alpha:1], NSParagraphStyleAttributeName: ps }];
        }
    }];
    return UIImageJPEGRepresentation(out, 0.88);
}

// 💬 Bình luận: dán chữ, rồi tự dán 1 ảnh ghép tất cả ảnh (ảnh dựng song song trong lúc dán chữ)
- (void)pasteComment:(NSString *)text item:(MVItem *)item caption:(MVItem *)capItem {
    if (gClient) { [self _send:@{ @"op": @"pasteComment", @"uid": item.uid ?: @"", @"cap": capItem.uid ?: item.uid ?: @"", @"text": text ?: @"", @"capOn": @(MVListingGridCaption()) }]; return; }
    NSArray *names = item.imageNames ?: (item.imageName ? @[item.imageName] : @[]);
    MVItem *cap = capItem ?: item;
    CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
    __block NSData *grid = nil; __block BOOL built = NO, textDone = NO;
    void (^finish)(void) = ^{
        if (!built || !textDone) return;
        UIPasteboard *pb = [UIPasteboard generalPasteboard];
        if (grid) pb.items = @[ @{ @"public.jpeg": grid } ];
        else if (names.count == 1) { [self copyImagesOfItem:item]; }
        self->_selfChangeCount = pb.changeCount; self->_lastChangeCount = self->_selfChangeCount;
        [self markOwnCopy];
        if (grid || names.count == 1) notify_post(kMVNotifyPaste);
    };
    if (names.count >= 2) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSMutableArray *datas = [NSMutableArray array];
            for (NSString *n in names) { NSString *u = nil; NSData *d = MVPasteData(n, &u); if (d) [datas addObject:d]; if (datas.count >= 16) break; }
            NSData *j = MVGridAllJPEG(datas, cap);
            dispatch_async(dispatch_get_main_queue(), ^{ grid = j; built = YES; finish(); });
        });
    } else built = YES;
    if (text.length) {
        [self markOwnCopy];
        MVOwnSetString(text);
        self->_selfChangeCount = [UIPasteboard generalPasteboard].changeCount; self->_lastChangeCount = self->_selfChangeCount;
        notify_post(kMVNotifyPaste);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ textDone = YES; finish(); });
    } else { textDone = YES; finish(); }
    [MVToast showMessage:names.count >= 2 ? [NSString stringWithFormat:@"💬 Dán chữ + 1 ảnh ghép %lu ảnh…", (unsigned long)MIN(names.count, 16)] : @"💬 Đang dán…"];
}

- (void)copyCollageOfItem:(MVItem *)item caption:(MVItem *)capItem {
    if (!item.imageCount) return;
    if (gClient) { [self _send:@{ @"op": @"copyCollage", @"uid": item.uid ?: @"", @"cap": capItem.uid ?: item.uid ?: @"", @"capOn": @(MVListingGridCaption()) }]; [MVToast showMessage:@"🧩 Đang ghép ảnh…"]; return; }
    if (item.imageCount < 2) { [self copyImagesOfItem:item]; [MVToast showMessage:@"Tin chỉ có 1 ảnh: đã chép ảnh đó"]; return; }
    NSArray *names = item.imageNames ?: (item.imageName ? @[item.imageName] : @[]);
    MVItem *cap = capItem ?: item;
    CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
    [MVToast showMessage:[NSString stringWithFormat:@"🧩 Đang ghép %lu ảnh…", (unsigned long)MIN(names.count, 16)]];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray *datas = [NSMutableArray array];
        for (NSString *n in names) { NSString *u = nil; NSData *d = MVPasteData(n, &u); if (d) [datas addObject:d]; if (datas.count >= 16) break; }
        NSData *j = MVGridAllJPEG(datas, cap);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!j) { [MVToast showMessage:@"Không ghép được ảnh, thử lại"]; return; }
            [UIPasteboard generalPasteboard].items = @[ @{ @"public.jpeg": j } ];
            self->_selfChangeCount = [UIPasteboard generalPasteboard].changeCount; self->_lastChangeCount = self->_selfChangeCount;
            [self markOwnCopy];
            [MVToast showMessage:[NSString stringWithFormat:@"🧩 Đã chép 1 ảnh ghép %lu ảnh: vào bình luận bấm giữ → Dán", (unsigned long)MIN(datas.count, 16)]];
        });
    });
}


- (void)copyItemToPasteboard:(MVItem *)item text:(NSString *)override completion:(void (^)(void))done {
    [self _copyItem:item text:override pasting:NO completion:done];
}

// Photos of an item as pasteboard items (+ raw bytes and file extensions), re-made when asked
- (void)_photosOf:(MVItem *)item fresh:(BOOL)fresh completion:(void (^)(NSArray *pbItems, NSArray *datas, NSArray *exts))done {
    [self _photosOf:item fresh:fresh vary:NO completion:done];
}
- (void)_photosOf:(MVItem *)item fresh:(BOOL)fresh vary:(BOOL)vary completion:(void (^)(NSArray *pbItems, NSArray *datas, NSArray *exts))done {
    NSArray *names = item.imageNames ?: (item.imageName ? @[item.imageName] : @[]);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray *pbItems = [NSMutableArray array], *datas = [NSMutableArray array], *exts = [NSMutableArray array];
        for (NSString *n in names) {
            @autoreleasepool {
                NSString *pUti = nil;
                NSData *d = MVPasteData(n, &pUti);
                if (!d) continue;
                NSData *j = fresh ? MVFreshJPEG(d) : nil;
                NSString *ext = j ? @"jpg" : ([pUti isEqualToString:@"public.jpeg"] ? @"jpg" : (n.pathExtension.length ? n.pathExtension : @"png"));
                NSData *use = j ?: d;
                NSString *uti = j ? @"public.jpeg" : pUti;
                [pbItems addObject:@{ uti: use }];
                [datas addObject:use];
                [exts addObject:ext];
            }
        }
        if (vary) @autoreleasepool { MVVaryAll(item, pbItems, datas, exts); }
        dispatch_async(dispatch_get_main_queue(), ^{ done(pbItems, datas, exts); });
    });
}

// Bundles (text + photos) and re-made photos. Modes ("Dán tin gộp"):
//  0 text + photos in one clipboard (Zalo, Messages)
//  1 text now, photos on the clipboard a moment later (paste them yourself)
//  2 text pasted, photos saved into the Photos library by the app (Facebook)
//  3 text pasted, then photos put on the clipboard and pasted automatically
- (void)_copyItem:(MVItem *)item text:(NSString *)override pasting:(BOOL)pasting completion:(void (^)(void))done {
    BOOL scripted = [MVScriptRunner scriptForItem:item] != nil;
    BOOL fresh = (_refreshImages && scripted && item.imageCount > 0) || (pasting && gVaryPhotos && item.imageCount > 0);   // đổi nhẹ ảnh mỗi lần dán
    BOOL vary = pasting && item.imageCount > 0 && MVImgVaryOn();   // 🖼 đổi ảnh bìa / đảo thứ tự / ghép ảnh bìa
    if (gClient || (!item.isBundle && !fresh && !vary)) { [self copyItemToPasteboard:item text:override]; if (done) done(); return; }
    NSString *text = override ?: item.text ?: @"";
    NSInteger mode = _bundlePasteMode;
    NSString *appRoot = pasting ? _commandRoot : nil;           // set while applying a command from an app
    if (mode == 2) mode = 0;                                     // "save to Photos" mode was removed
    if (item.type == MVItemTypeImage) mode = -1;                 // plain photo item, just re-made
    [self _photosOf:item fresh:fresh vary:vary completion:^(NSArray *imgs, NSArray *datas, NSArray *exts) {
        UIPasteboard *pb = [UIPasteboard generalPasteboard];
        void (^mark)(void) = ^{ self->_selfChangeCount = [UIPasteboard generalPasteboard].changeCount; self->_lastChangeCount = self->_selfChangeCount; [self markOwnCopy]; };
        if (mode == -1) { if (imgs.count) pb.items = imgs; mark(); }
        else if (mode == 0) {
            NSMutableArray *all = [NSMutableArray arrayWithObject:@{ @"public.utf8-plain-text": text }];
            [all addObjectsFromArray:imgs];
            pb.items = all; mark();
        } else {
            pb.string = text; mark();
            if (mode == 2) {
                // hand the full photos to the app, it saves them into Photos after pasting the text
                NSFileManager *fm = [NSFileManager defaultManager];
                NSString *out = [appRoot stringByAppendingPathComponent:@"out"];
                [fm removeItemAtPath:out error:nil];
                [fm createDirectoryAtPath:out withIntermediateDirectories:YES attributes:nil error:nil];
                NSMutableArray *files = [NSMutableArray array];
                for (NSUInteger k = 0; k < datas.count; k++) {
                    NSString *f = [NSString stringWithFormat:@"%02lu.%@", (unsigned long)k, exts[k]];
                    if ([datas[k] writeToFile:[out stringByAppendingPathComponent:f] atomically:NO]) [files addObject:f];
                }
                [@{ @"files": files, @"at": [NSDate date] } writeToFile:[out stringByAppendingPathComponent:@"ready.plist"] atomically:YES];
            } else {
                NSInteger mine = pb.changeCount;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((mode == 3 ? 0.7 : 1.2) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    UIPasteboard *p = [UIPasteboard generalPasteboard];
                    if (p.changeCount != mine || !imgs.count) return;   // something else was copied meanwhile
                    p.items = imgs; mark();
                    if (mode == 3 && pasting) notify_post(kMVNotifyPaste);  // second paste: the photos
                });
            }
        }
        item.date = [NSDate date];
        [self _saveItems];
        if (done) done();
    }];
}

- (void)copyItemToPasteboard:(MVItem *)item text:(NSString *)override {
    if (gClient) {
        // Facebook: tin chữ thì chép ngay trong app (kèm bản có định dạng), báo SpringBoard đừng ghi lại
        if (!item.isBundle && item.type != MVItemTypeImage && (override ?: item.text).length
            && [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.facebook.Facebook"]) {
            NSString *t = override ?: item.text;
            [self _send:@{ @"op": @"selfCopy", @"uid": item.uid, @"text": t }];
            MVSetPasteboardText(t);
            item.date = [NSDate date];
            return;
        }
        NSMutableDictionary *c = [@{ @"op": @"copy", @"uid": item.uid } mutableCopy];
        if (override) c[@"text"] = override;
        [self _send:c]; return;
    }
    if (item.isBundle) { [self _copyItem:item text:override pasting:NO completion:nil]; return; }
    UIPasteboard *pb = [UIPasteboard generalPasteboard];
    if (item.isBundle && _bundlePasteMode == 0) {
        // "Chữ + ảnh cùng lúc": one clipboard with the text first, then every photo.
        // Apps that accept several items (Facebook, Zalo, Messages, Notes…) get all of it in one paste.
        NSMutableArray *items = [NSMutableArray arrayWithObject:@{ @"public.utf8-plain-text": override ?: item.text ?: @"" }];
        [items addObjectsFromArray:[self _pasteboardImageItems:item]];
        pb.items = items;
        _selfChangeCount = pb.changeCount; [self markOwnCopy]; _lastChangeCount = pb.changeCount;
        item.date = [NSDate date];
        [self _saveItems];
        return;
    }
    if (override || item.isBundle) {
        // text first (it gets pasted); for a bundle in "Chữ trước, ảnh sau" mode the photos
        // replace it on the clipboard a moment later, ready for the next paste
        pb.string = override ?: item.text ?: @"";
        _selfChangeCount = pb.changeCount; [self markOwnCopy]; _lastChangeCount = pb.changeCount;
        item.date = [NSDate date];
        [self _saveItems];
        if (item.isBundle) {
            NSInteger mine = pb.changeCount;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                UIPasteboard *p = [UIPasteboard generalPasteboard];
                if (p.changeCount != mine) return;         // something else was copied meanwhile
                NSArray *imgs = [self _pasteboardImageItems:item];
                if (!imgs.count) return;
                p.items = imgs;
                self->_selfChangeCount = p.changeCount; [self markOwnCopy]; self->_lastChangeCount = p.changeCount;
            });
        }
        return;
    }
    switch (item.type) {
        case MVItemTypeImage: {
            // Put every image back, each as its own pasteboard item, so all of them paste
            NSArray *items = [self _pasteboardImageItems:item];
            if (items.count) pb.items = items;
            break;
        }
        case MVItemTypeURL: {
            NSURL *u = [NSURL URLWithString:item.text];
            if (u) pb.URL = u; else pb.string = item.text;
            break;
        }
        case MVItemTypeText: pb.string = item.text; break;
    }
    _selfChangeCount = pb.changeCount; [self markOwnCopy];
    _lastChangeCount = pb.changeCount;
    item.date = [NSDate date];
    [self _saveItems];
}

- (void)togglePin:(MVItem *)item {
    item.pinned = !item.pinned;
    [self _send:@{ @"op": @"pin", @"uid": item.uid, @"value": @(item.pinned) }];
    [self _saveItems];
}

- (void)deleteItem:(MVItem *)item {
    [self _send:@{ @"op": @"delete", @"uid": item.uid }];
    [self _trashItem:item];          // files stay until the trash is emptied
    [_items removeObject:item];
    [self _saveItems];
}

- (void)deleteItems:(NSArray<MVItem *> *)items {
    if (!items.count) return;
    NSMutableArray *uids = [NSMutableArray arrayWithCapacity:items.count];
    for (MVItem *i in items) [uids addObject:i.uid];
    [self _send:@{ @"op": @"deleteMany", @"uids": uids }];
    [self _deleteItemsLocally:items uids:uids];
}

- (void)_deleteItemsLocally:(NSArray<MVItem *> *)items uids:(NSArray<NSString *> *)uids {
    NSSet *gone = [NSSet setWithArray:uids];
    NSDate *now = [NSDate date];
    NSMutableSet *tids = [NSMutableSet set];
    for (NSString *u in uids) [tids addObject:[@"i-" stringByAppendingString:u]];
    for (NSDictionary *e in [_trash copy]) if ([tids containsObject:e[@"tid"]]) [_trash removeObject:e];
    for (MVItem *i in items)   // files stay until the trash is emptied
        [_trash addObject:@{ @"tid": [@"i-" stringByAppendingString:i.uid], @"kind": @"item", @"at": now, @"item": [i dictionary] }];
    [_items filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(MVItem *i, id b) { return ![gone containsObject:i.uid]; }]];
    [self _saveTrash];
    [self _saveItems];
}

- (void)deleteFolders:(NSArray<MVFolder *> *)folders deleteContent:(BOOL)content {
    if (!folders.count) return;
    NSMutableArray *uids = [NSMutableArray array];
    for (MVFolder *f in folders) [uids addObject:f.uid];
    [self _send:@{ @"op": @"deleteFolders", @"uids": uids, @"content": @(content) }];
    NSSet *gone = [NSSet setWithArray:uids];
    if (content) {
        NSMutableArray *inside = [NSMutableArray array];
        for (MVItem *i in _items) if (i.folderID && [gone containsObject:i.folderID]) [inside addObject:i];
        NSMutableArray *iu = [NSMutableArray array];
        for (MVItem *i in inside) [iu addObject:i.uid];
        if (inside.count) [self _deleteItemsLocally:inside uids:iu];   // already sent as one command
    }
    // sub-folders that were not chosen stay (at top level), as with a single delete
    for (MVFolder *f in [folders copy]) if ([self folderWithID:f.uid]) [self _deleteFolderQuietly:f];
    [self _saveItems];
    [self _saveFolders];
}

- (void)_deleteFolderQuietly:(MVFolder *)folder {
    NSMutableArray *members = [NSMutableArray array], *children = [NSMutableArray array];
    for (MVItem *i in _items) if ([i.folderID isEqualToString:folder.uid]) [members addObject:i.uid];
    for (MVFolder *c in _folders) if ([c.parentID isEqualToString:folder.uid]) [children addObject:c.uid];
    NSString *tid = [@"f-" stringByAppendingString:folder.uid];
    for (NSDictionary *e in [_trash copy]) if ([e[@"tid"] isEqualToString:tid]) [_trash removeObject:e];
    [_trash addObject:@{ @"tid": tid, @"kind": @"folder", @"at": [NSDate date],
                         @"folder": [folder dictionary], @"members": members, @"children": children }];
    for (MVItem *i in _items) if ([i.folderID isEqualToString:folder.uid]) i.folderID = nil;
    for (MVFolder *c in _folders) if ([c.parentID isEqualToString:folder.uid]) c.parentID = nil;
    [_folders removeObject:folder];
    [self _saveTrash];
}

- (void)clearUnpinned {
    [self _send:@{ @"op": @"clear" }];
    for (MVItem *i in [_items copy])
        if (!i.isFavorite && !i.pinned) { [self _removeFiles:i]; [_items removeObject:i]; }
    [self _saveItems];
}

- (void)updateItem:(MVItem *)item title:(NSString *)title {
    if (!item) return;
    title = [title stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    [self _send:@{ @"op": @"title", @"uid": item.uid, @"title": title ?: @"" }];
    item.title = title.length ? title : nil;
    [self _saveItems];
}

- (void)updateItem:(MVItem *)item text:(NSString *)text {
    if (!item || !text || item.type == MVItemTypeImage) return;
    [self _send:@{ @"op": @"edit", @"uid": item.uid, @"text": text }];
    item.text = text;
    if (item.type == MVItemTypeURL) {
        NSURL *u = [NSURL URLWithString:[text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]];
        if (!u.scheme) item.type = MVItemTypeText; // no longer a link
    }
    [self _saveItems];
}

- (void)updateItem:(MVItem *)item note:(NSString *)note {
    if (!item) return;
    note = [note stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    [self _send:@{ @"op": @"note", @"uid": item.uid, @"note": note ?: @"" }];
    item.note = note.length ? note : nil;
    [self _saveItems];
}

- (void)logFacebookPostForItem:(MVItem *)item {
    if (!item) return;
    [self _send:@{ @"op": @"fbPost", @"uid": item.uid }];
    NSMutableArray *a = [NSMutableArray arrayWithArray:item.postLog ?: @[]];
    [a addObject:[NSDate date]];
    while (a.count > 200) [a removeObjectAtIndex:0];
    item.postLog = a;
    [self _saveItems];
}

- (void)setFacebookPostLog:(NSArray<NSDate *> *)log forItem:(MVItem *)item {
    if (!item) return;
    [self _send:@{ @"op": @"fbPostSet", @"uid": item.uid, @"log": log ?: @[] }];
    item.postLog = log.count ? log : nil;
    [self _saveItems];
}

- (void)updateItem:(MVItem *)item shortcut:(NSString *)sc {
    if (!item) return;
    sc = [sc stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    [self _send:@{ @"op": @"shortcut", @"uid": item.uid, @"shortcut": sc ?: @"" }];
    item.shortcut = sc.length ? sc : nil;
    [self _saveItems];
}

- (void)attachImagesOf:(MVItem *)img toItem:(MVItem *)text {
    [self _attachImagesOf:img toItem:text tag:[[NSUUID UUID].UUIDString substringToIndex:8]];
}

- (void)_attachImagesOf:(MVItem *)img toItem:(MVItem *)text tag:(NSString *)tag {
    // nguồn: tin ảnh hoặc "cả bộ tin" (chữ có sẵn ảnh) — lấy ảnh của nó gắn vào tin chữ
    if (!img || !text || img == text || img.imageCount == 0 || text.type == MVItemTypeImage || !tag) return;
    [self _send:@{ @"op": @"attach", @"uid": text.uid, @"image": img.uid, @"tag": tag }];
    // The photo item stays as it is (still usable on its own): the bundle gets its own
    // copies of the files, named from the bundle's uid so app and SpringBoard agree.
    NSMutableArray *names = [NSMutableArray arrayWithArray:text.imageNames ?: @[]];
    NSArray *src = img.imageNames ?: (img.imageName ? @[img.imageName] : @[]);
    for (NSString *n in src) {
        NSString *copy = [NSString stringWithFormat:@"%@-%@-%lu.%@", text.uid, tag, (unsigned long)names.count, n.pathExtension];
        if (!gClient) {
            NSData *d = MVImageData(n);
            if (!d) { [names addObject:copy]; continue; }
            NSString *path = [MVImageDir() stringByAppendingPathComponent:copy];
            [MVPendingImages() setObject:d forKey:copy];
            dispatch_async(_ioQueue, ^{ [d writeToFile:path atomically:YES]; [MVPendingImages() removeObjectForKey:copy]; });
        }
        [names addObject:copy];
    }
    text.imageNames = names;
    text.imageName = names.firstObject;
    if (!gClient) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self _warmPasteCopies:text]; });
    if (text.pixelSize.width <= 0) text.pixelSize = img.pixelSize;
    if (!text.title.length && img.title.length) text.title = img.title;
    if (!gClient) {
        NSFileManager *fm = [NSFileManager defaultManager];
        NSString *from = [MVThumbDir() stringByAppendingFormat:@"/%@.jpg", img.uid];
        NSString *to = [MVThumbDir() stringByAppendingFormat:@"/%@.jpg", text.uid];
        if (![fm fileExistsAtPath:to]) [fm copyItemAtPath:from toPath:to error:nil];
        text.mergedAt = [NSDate date];   // tin gộp: 5 phút sau chưa vào thư mục nào → Thùng rác (⚙︎ mergeTrashUnfiled)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(302 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self sweepMergedUnfiled]; });
    }
    [self _saveItems];
}

// SpringBoard: tin gộp không được lưu vào thư mục nào sau 5 phút → Thùng rác (tự xoá sau 7 ngày, lấy lại được)
- (void)sweepMergedUnfiled {
    if (gClient) return;
    CFPropertyListRef v = CFPreferencesCopyAppValue(CFSTR("mergeTrashUnfiled"), (__bridge CFStringRef)kMVPrefsDomain);
    id on = v ? CFBridgingRelease(v) : nil;
    if ([on respondsToSelector:@selector(boolValue)] && ![on boolValue]) return;
    NSMutableArray *drop = [NSMutableArray array];
    for (MVItem *i in _items)
        if (i.mergedAt && !i.folderID && !i.pinned && -[i.mergedAt timeIntervalSinceNow] >= 300) [drop addObject:i];
    if (!drop.count) return;
    [MVStore log:@"tin gộp chưa vào thư mục: chuyển %lu tin vào Thùng rác", (unsigned long)drop.count];
    [self deleteItems:drop];
}

// Kho hàng: thêm ảnh vào tin (JPEG nén nhẹ, cạnh dài tối đa 1600)
static NSData *MVKhoJPEG(UIImage *img) {
    CGFloat side = MAX(img.size.width, img.size.height), scale = side > 1600 ? 1600 / side : 1;
    if (scale < 1) {
        CGSize sz = CGSizeMake(round(img.size.width * scale), round(img.size.height * scale));
        UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat]; f.scale = 1;
        img = [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) { [img drawInRect:(CGRect){CGPointZero, sz}]; }];
    }
    return UIImageJPEGRepresentation(img, 0.8);
}

- (void)_appendImageData:(NSArray<NSData *> *)datas toItem:(MVItem *)text {
    if (!datas.count || !text) return;
    NSMutableArray *names = [NSMutableArray arrayWithArray:text.imageNames ?: (text.imageName ? @[text.imageName] : @[])];
    NSString *tag = [[NSUUID UUID].UUIDString substringToIndex:6];
    [[NSFileManager defaultManager] createDirectoryAtPath:MVImageDir() withIntermediateDirectories:YES attributes:nil error:nil];
    for (NSData *d in datas) {
        NSString *name = [NSString stringWithFormat:@"%@-k%@-%lu.jpg", text.uid, tag, (unsigned long)names.count];
        [d writeToFile:[MVImageDir() stringByAppendingPathComponent:name] atomically:YES];
        [names addObject:name];
    }
    text.imageNames = names;
    text.imageName = names.firstObject;
    if (text.pixelSize.width <= 0) { UIImage *i = [UIImage imageWithData:datas.firstObject]; if (i) text.pixelSize = CGSizeMake(i.size.width * i.scale, i.size.height * i.scale); }
    [self _saveItems];
}

- (void)addImages:(NSArray<UIImage *> *)images toItem:(MVItem *)item {
    if (!images.count || !item) return;
    NSMutableArray *datas = [NSMutableArray array];
    for (UIImage *i in images) { NSData *d = MVKhoJPEG(i); if (d) [datas addObject:d]; }
    if (gClient) {   // trong app: ghi file vào thư mục chung, SpringBoard nhận và gắn vào tin
        NSString *dir = [gClientRoot stringByAppendingPathComponent:@"incoming"];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        NSMutableArray *files = [NSMutableArray array];
        for (NSData *d in datas) {
            NSString *n = [[NSUUID UUID].UUIDString stringByAppendingPathExtension:@"jpg"];
            if ([d writeToFile:[dir stringByAppendingPathComponent:n] atomically:YES]) [files addObject:n];
        }
        [self _send:@{ @"op": @"addImages", @"uid": item.uid, @"files": files }];
        return;
    }
    [self _appendImageData:datas toItem:item];
}

- (void)copyImagesOfItem:(MVItem *)item {
    if (gClient) { [self _send:@{ @"op": @"copyImages", @"uid": item.uid }]; return; }
    NSArray *imgs = [self _pasteboardImageItems:item];
    if (!imgs.count) return;
    UIPasteboard *pb = [UIPasteboard generalPasteboard];
    pb.items = imgs;
    _selfChangeCount = pb.changeCount; [self markOwnCopy]; _lastChangeCount = pb.changeCount;
}

- (void)detachImagesFrom:(MVItem *)bundle {
    NSString *uid = [NSUUID UUID].UUIDString;
    [self _send:@{ @"op": @"detach", @"uid": bundle.uid, @"new": uid }];
    [self _detachImagesFrom:bundle newUID:uid];
}

- (void)_detachImagesFrom:(MVItem *)bundle newUID:(NSString *)uid {
    if (!bundle.isBundle || !uid) return;
    MVItem *img = [MVItem new];
    img.uid = uid;
    img.type = MVItemTypeImage;
    img.imageNames = bundle.imageNames;
    img.imageName = bundle.imageNames.firstObject;
    img.pixelSize = bundle.pixelSize;
    // tách ra: tin ảnh nằm ngay sau tin chữ (cũ hơn 1 giây), không nhảy lên đầu danh sách
    img.date = bundle.date ? [bundle.date dateByAddingTimeInterval:-1] : [NSDate date];
    img.sourceApp = bundle.sourceApp;
    img.folderID = bundle.folderID;
    img.favoritedAt = bundle.folderID ? (bundle.favoritedAt ? [bundle.favoritedAt dateByAddingTimeInterval:-1] : [NSDate date]) : nil;
    bundle.imageNames = nil; bundle.imageName = nil; bundle.pixelSize = CGSizeZero;
    if (!gClient) {
        [[NSFileManager defaultManager] removeItemAtPath:[MVThumbDir() stringByAppendingFormat:@"/%@.jpg", bundle.uid] error:nil];
        // re-hash so duplicate checks keep working
        NSMutableArray *datas = [NSMutableArray array];
        for (NSString *n in img.imageNames) { NSData *d = MVImageData(n); if (d) [datas addObject:d]; }
        img.imageHash = datas.count ? MVHashOfDatas(datas) : nil;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [self thumbnailPathForItem:img]; });
    }
    [_items addObject:img];
    [self _saveItems];
}

// Which items "Xoá theo ngày" would remove. days 0 = all (history: not pinned; favourites: every one)
- (NSArray<MVItem *> *)_purgeList:(BOOL)fav days:(NSInteger)days {
    NSDate *limit = days > 0 ? [NSDate dateWithTimeIntervalSinceNow:-days * 86400.0] : nil;
    NSMutableArray *out = [NSMutableArray array];
    for (MVItem *i in _items) {
        if (fav != i.isFavorite) continue;
        if (!fav && i.pinned) continue;
        NSDate *last = i.date;
        if (fav && i.favoritedAt && [i.favoritedAt compare:last] == NSOrderedDescending) last = i.favoritedAt;
        if (limit && [last compare:limit] != NSOrderedAscending) continue;
        [out addObject:i];
    }
    return out;
}

- (NSUInteger)countHistoryOlderThanDays:(NSInteger)days { return [self _purgeList:NO days:days].count; }
- (NSUInteger)countFavoritesUnusedForDays:(NSInteger)days { return [self _purgeList:YES days:days].count; }

- (NSUInteger)_purge:(BOOL)fav days:(NSInteger)days {
    [self _send:@{ @"op": @"purge", @"fav": @(fav), @"days": @(days) }];
    NSArray *list = [self _purgeList:fav days:days];
    for (MVItem *i in list) {
        if (fav) [self _trashItem:i]; else [self _removeFiles:i];   // favourites go to the trash
        [_items removeObject:i];
    }
    if (list.count) [self _saveItems];
    return list.count;
}

- (NSUInteger)purgeHistoryOlderThanDays:(NSInteger)days { return days > 0 ? [self _purge:NO days:days] : 0; }
- (NSUInteger)purgeFavoritesUnusedForDays:(NSInteger)days { return [self _purge:YES days:days]; }

// Words in a folder name that don't identify a place ("CC", "KĐT", "Nhà"...)
static NSSet *MVFolderStopWords(void) {
    static NSSet *s;
    if (!s) s = [NSSet setWithArray:@[@"cc", @"chung", @"cu", @"kdt", @"khu", @"do", @"thi", @"nha", @"toa",
                                      @"mbkd", @"nguyen", @"can", @"du", @"an", @"-", @"–", @"|", @"/"]];
    return s;
}

- (MVFolder *)suggestedFolderForItem:(MVItem *)item {
    NSString *hay = item.searchKey;
    if (!hay.length) return nil;
    MVFolder *best = nil; NSUInteger bestScore = 0;
    for (MVFolder *f in _folders) {
        if ([self childrenOfFolder:f].count) continue;             // suggest the exact sub-folder, not a group
        NSString *name = MVNormalize(f.name);
        NSMutableArray *words = [NSMutableArray array];
        for (NSString *w in [name componentsSeparatedByCharactersInSet:
                             [NSCharacterSet characterSetWithCharactersInString:@" -–|/,.()"]])
            if (w.length && ![MVFolderStopWords() containsObject:w]) [words addObject:w];
        if (!words.count) continue;
        NSString *phrase = [words componentsJoinedByString:@" "];
        if (![hay containsString:phrase]) continue;
        // longer names win; a matching "cc"/"kdt" prefix in the text breaks ties
        NSUInteger score = phrase.length * 10;
        NSString *full = [name stringByReplacingOccurrencesOfString:@" - " withString:@" "];
        if ([hay containsString:full]) score += 5;
        if ([name hasPrefix:@"cc"] && ([hay containsString:@"chung cu"] || [hay containsString:@"cc "])) score += 3;
        if ([name hasPrefix:@"kdt"] && ([hay containsString:@"kdt"] || [hay containsString:@"lien ke"] || [hay containsString:@"khu do thi"])) score += 3;
        if (score > bestScore) { bestScore = score; best = f; }
    }
    return best;
}

- (void)setLocked:(BOOL)locked forFolder:(MVFolder *)folder {
    if (!folder) return;
    [self _send:@{ @"op": @"folderLock", @"folder": folder.uid, @"value": @(locked) }];
    folder.locked = locked;
    [self _saveFolders];
}

- (BOOL)isFolderLocked:(MVFolder *)folder {
    if (!folder) return NO;
    return folder.locked || [self folderWithID:folder.parentID].locked;
}

+ (NSString *)normalize:(NSString *)s { return MVNormalize(s); }
+ (NSString *)clientRoot { return gClientRoot; }

+ (void)log:(NSString *)format, ... {
    va_list ap; va_start(ap, format);
    NSString *msg = [[NSString alloc] initWithFormat:format arguments:ap];
    va_end(ap);
    static NSDateFormatter *df;
    if (!df) { df = [NSDateFormatter new]; df.dateFormat = @"dd/MM HH:mm:ss.SSS"; }
    NSString *line = [NSString stringWithFormat:@"%@ [%@] %@\n", [df stringFromDate:[NSDate date]],
                      gClient ? NSBundle.mainBundle.bundleIdentifier : @"SB", msg];
    NSString *path = gClient ? [gClientRoot stringByAppendingPathComponent:@"client.log"]
                             : [MVDir() stringByAppendingPathComponent:@"debug.log"];
    NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!h) { [line writeToFile:path atomically:NO encoding:NSUTF8StringEncoding error:nil]; return; }
    unsigned long long size = [h seekToEndOfFile];
    if (size > 400 * 1024) { [h closeFile]; [line writeToFile:path atomically:NO encoding:NSUTF8StringEncoding error:nil]; return; }
    [h writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
    [h closeFile];
}

- (void)sendStateSync {
    if (!gClient) return;
    NSMutableArray *folders = [NSMutableArray array];
    for (MVFolder *f in _folders) [folders addObject:[f dictionary]];
    NSMutableDictionary *favs = [NSMutableDictionary dictionary];
    for (MVItem *i in _items) if (i.folderID) favs[i.uid] = i.folderID;
    [self _send:@{ @"op": @"syncState", @"folders": folders, @"favs": favs }];
}
- (void)sendCommand:(NSDictionary *)cmd { [self _send:cmd]; }
- (void)touchItemsForRefresh { [self _saveItems]; }

- (void)setColorIndex:(NSInteger)idx forFolder:(MVFolder *)folder {
    if (!folder) return;
    [self _send:@{ @"op": @"folderColor", @"folder": folder.uid, @"value": @(idx) }];
    folder.colorIndex = idx;
    [self _saveFolders];
}

- (UIColor *)colorForFolderID:(NSString *)uid {
    MVFolder *f = [self folderWithID:uid];
    if (!f) return nil;
    MVFolder *top = f.parentID ? ([self folderWithID:f.parentID] ?: f) : f;
    if (top.colorIndex >= 0) return MVGroupColor(top.colorIndex);
    NSUInteger k = [[self childrenOfFolder:nil] indexOfObject:top];
    return MVGroupColor(k == NSNotFound ? 0 : (NSInteger)k);
}

- (void)setScript:(NSString *)name forFolder:(MVFolder *)folder {
    if (!folder) return;
    [self _send:@{ @"op": @"folderScript", @"folder": folder.uid, @"name": name ?: @"" }];
    folder.scriptName = name.length ? name : nil;
    [self _saveFolders];
}

#pragma mark Folder import

- (NSString *)mergeFolders:(NSArray *)folders items:(NSArray *)items imagesFrom:(NSString *)dir {
    if (![NSThread isMainThread]) {
        __block NSString *r;
        dispatch_sync(dispatch_get_main_queue(), ^{ r = [self mergeFolders:folders items:items imagesFrom:dir]; });
        return r;
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    NSUInteger nf = 0, ni = 0, skipped = 0;
    for (NSDictionary *d in folders) {
        MVFolder *f = [MVFolder folderWithDictionary:d];
        if (!f || [self folderWithID:f.uid]) continue;
        if (f.parentID && ![self folderWithID:f.parentID]) f.parentID = nil;
        [_folders addObject:f]; nf++;
    }
    for (NSDictionary *d in items) {
        MVItem *i = [MVItem itemWithDictionary:d];
        if ([self itemWithUID:i.uid]) { skipped++; continue; }
        NSString *key = MVDuplicateKey(i);
        BOOL dup = NO;
        if (key) for (MVItem *o in _items) if ([MVDuplicateKey(o) isEqualToString:key]) { dup = YES; break; }
        if (dup && i.type != MVItemTypeImage) { skipped++; continue; }
        for (NSString *n in i.imageNames ?: (i.imageName ? @[i.imageName] : @[])) {
            NSString *dest = [MVImageDir() stringByAppendingPathComponent:n];
            if (![fm fileExistsAtPath:dest]) [fm moveItemAtPath:[dir stringByAppendingPathComponent:n] toPath:dest error:nil];
        }
        if (i.folderID && ![self folderWithID:i.folderID]) i.folderID = nil;
        [_items addObject:i]; ni++;
    }
    [self _saveFolders];
    [self _saveItems];
    return [NSString stringWithFormat:@"Đã nhập %lu thư mục, %lu tin%@.", (unsigned long)nf, (unsigned long)ni,
            skipped ? [NSString stringWithFormat:@" (bỏ qua %lu tin đã có)", (unsigned long)skipped] : @""];
}

#pragma mark CopyVault import

- (MVItem *)existingItemWithUID:(NSString *)uid text:(NSString *)text {
    __block MVItem *hit = nil;
    void (^find)(void) = ^{
        NSString *t = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        for (MVItem *o in self->_items) {
            if (uid && [o.uid isEqualToString:uid]) { hit = o; return; }
            if (t.length && o.type != MVItemTypeImage && [[o.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] isEqualToString:t]) hit = hit ?: o;
        }
    };
    if ([NSThread isMainThread]) find(); else dispatch_sync(dispatch_get_main_queue(), find);
    return hit;
}

- (NSString *)importFolders:(NSArray *)folders items:(NSArray *)items imagesFrom:(NSString *)dir {
    return [self importFolders:folders items:items imagesFrom:dir allowDuplicates:NO];
}

- (NSString *)importFolders:(NSArray *)folders items:(NSArray *)items imagesFrom:(NSString *)dir allowDuplicates:(BOOL)dup {
    if (![NSThread isMainThread]) {
        __block NSString *r;
        dispatch_sync(dispatch_get_main_queue(), ^{ r = [self importFolders:folders items:items imagesFrom:dir allowDuplicates:dup]; });
        return r;
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    // folders: reuse one with the same name, else add
    NSMutableDictionary<NSString *, NSString *> *remap = [NSMutableDictionary dictionary];
    NSUInteger nf = 0;
    for (NSDictionary *d in folders) {
        MVFolder *f = [MVFolder folderWithDictionary:d];
        if (!f) continue;
        MVFolder *same = nil;
        for (MVFolder *o in _folders) if (!o.parentID && [o.name isEqualToString:f.name]) { same = o; break; }
        if (same) { remap[f.uid] = same.uid; continue; }
        f.parentID = nil;
        [_folders addObject:f]; nf++;
    }
    NSMutableDictionary<NSString *, MVItem *> *byUID = [NSMutableDictionary dictionaryWithCapacity:_items.count];
    NSMutableDictionary<NSString *, MVItem *> *keys = [NSMutableDictionary dictionaryWithCapacity:_items.count];
    for (MVItem *o in _items) {
        if (o.uid) byUID[o.uid] = o;
        NSString *k = MVDuplicateKey(o);
        if (k && o.type != MVItemTypeImage && (!keys[k] || o.folderID)) keys[k] = o;
    }
    NSUInteger ni = 0, nu = 0, skipped = 0, moved = 0, elsewhere = 0;
    for (NSDictionary *d in items) {
        MVItem *i = [MVItem itemWithDictionary:d];
        if (i.folderID && remap[i.folderID]) i.folderID = remap[i.folderID];
        NSArray<NSString *> *names = i.imageNames ?: (i.imageName ? @[i.imageName] : @[]);
        MVItem *old = byUID[i.uid];
        if (old) {
            // already here (earlier import with small preview photos): swap in the full photos
            if (old.type == MVItemTypeImage && names.count) {
                NSArray *oldNames = old.imageNames ?: (old.imageName ? @[old.imageName] : @[]);
                for (NSString *n in names) {
                    NSString *dest = [MVImageDir() stringByAppendingPathComponent:n];
                    [fm removeItemAtPath:dest error:nil];
                    [fm moveItemAtPath:[dir stringByAppendingPathComponent:n] toPath:dest error:nil];
                }
                for (NSString *n in oldNames) if (![names containsObject:n]) [fm removeItemAtPath:[MVImageDir() stringByAppendingPathComponent:n] error:nil];
                old.imageNames = names; old.imageName = names.firstObject;
                old.imageHash = i.imageHash; old.pixelSize = i.pixelSize;
                [fm removeItemAtPath:[MVThumbDir() stringByAppendingFormat:@"/%@.jpg", old.uid] error:nil];
                nu++;
            } else skipped++;
            continue;
        }
        if (i.folderID && ![self folderWithID:i.folderID]) i.folderID = nil;
        NSString *key = MVDuplicateKey(i);
        MVItem *same = (!dup && key && i.type != MVItemTypeImage) ? keys[key] : nil;
        if (same) {
            // the same text is already here: a plain history copy moves into the folder (one copy per text)
            if (i.folderID && !same.folderID) {
                same.folderID = i.folderID;
                same.favoritedAt = i.favoritedAt ?: i.date;
                if (!same.note.length && i.note.length) same.note = i.note;
                moved++;
            } else if (i.folderID && ![same.folderID isEqualToString:i.folderID]) elsewhere++;
            else skipped++;
            continue;
        }
        for (NSString *n in names) {
            NSString *dest = [MVImageDir() stringByAppendingPathComponent:n];
            if (![fm fileExistsAtPath:dest]) [fm moveItemAtPath:[dir stringByAppendingPathComponent:n] toPath:dest error:nil];
        }
        [_items addObject:i]; byUID[i.uid] = i; if (key && i.type != MVItemTypeImage) keys[key] = i;
        ni++;
    }
    [MVPendingImages() removeAllObjects];
    [self _saveFolders];
    [self _saveItems];
    NSMutableString *r = [NSMutableString stringWithFormat:@"Đã nhập %lu tin, %lu thư mục mới", (unsigned long)ni, (unsigned long)nf];
    if (nu) [r appendFormat:@", thay ảnh gốc cho %lu tin đã có", (unsigned long)nu];
    if (moved) [r appendFormat:@", chuyển %lu tin chữ từ Lịch sử vào đúng thư mục", (unsigned long)moved];
    if (elsewhere) [r appendFormat:@", %lu tin chữ đã nằm sẵn trong thư mục khác nên giữ nguyên", (unsigned long)elsewhere];
    if (skipped) [r appendFormat:@" (bỏ qua %lu tin trùng)", (unsigned long)skipped];
    [r appendString:@"."];
    return r;
}

#pragma mark Thùng rác

- (NSArray<NSDictionary *> *)trash {
    return [_trash sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [b[@"at"] compare:a[@"at"]]; }];
}

- (void)_saveTrash {
    if (gClient) { [self _notify]; return; }
    NSArray *copy = [_trash copy];
    dispatch_async(_ioQueue, ^{ MVWritePlist(copy, MVTrashPath()); });
    [self _notify];
}

- (void)_addTrash:(NSDictionary *)entry {
    NSString *tid = entry[@"tid"];
    for (NSDictionary *e in [_trash copy]) if ([e[@"tid"] isEqualToString:tid]) [_trash removeObject:e];
    [_trash addObject:entry];
    [self _saveTrash];
}

- (void)_trashItem:(MVItem *)item {
    [self _addTrash:@{ @"tid": [@"i-" stringByAppendingString:item.uid], @"kind": @"item", @"at": [NSDate date], @"item": [item dictionary] }];
}

- (NSDictionary *)_trashEntry:(NSString *)tid {
    for (NSDictionary *e in _trash) if ([e[@"tid"] isEqualToString:tid]) return e;
    return nil;
}

- (void)restoreTrashEntry:(NSString *)tid {
    NSDictionary *e = [self _trashEntry:tid];
    if (!e) return;
    [self _send:@{ @"op": @"trashRestore", @"tid": tid }];
    if ([e[@"kind"] isEqualToString:@"item"]) {
        MVItem *i = [MVItem itemWithDictionary:e[@"item"]];
        if (![self itemWithUID:i.uid]) {
            if (i.folderID && ![self folderWithID:i.folderID]) i.folderID = nil;   // its folder is gone
            i.mergedAt = nil;                                                       // lấy lại từ Thùng rác: không tự bỏ lần nữa
            [_items addObject:i];
            [self _saveItems];
        }
    } else {
        MVFolder *f = [MVFolder folderWithDictionary:e[@"folder"]];
        if (f && ![self folderWithID:f.uid]) {
            if (f.parentID && ![self folderWithID:f.parentID]) f.parentID = nil;
            [_folders addObject:f];
        }
        f = [self folderWithID:f.uid];
        for (NSString *u in e[@"members"]) { MVItem *i = [self itemWithUID:u]; if (i && !i.folderID) i.folderID = f.uid; }
        for (NSString *u in e[@"children"]) { MVFolder *c = [self folderWithID:u]; if (c && !c.parentID) c.parentID = f.uid; }
        [self _saveFolders];
        [self _saveItems];
    }
    [_trash removeObject:e];
    [self _saveTrash];
}

- (void)_dropTrashEntry:(NSDictionary *)e {
    if ([e[@"kind"] isEqualToString:@"item"]) {
        MVItem *i = [MVItem itemWithDictionary:e[@"item"]];
        if (![self itemWithUID:i.uid]) [self _removeFiles:i];   // only when it wasn't restored
    }
    [_trash removeObject:e];
}

- (void)deleteTrashEntry:(NSString *)tid {
    NSDictionary *e = [self _trashEntry:tid];
    if (!e) return;
    [self _send:@{ @"op": @"trashDelete", @"tid": tid }];
    [self _dropTrashEntry:e];
    [self _saveTrash];
}

- (void)emptyTrash {
    [self _send:@{ @"op": @"trashEmpty" }];
    for (NSDictionary *e in [_trash copy]) [self _dropTrashEntry:e];
    [self _saveTrash];
}

- (void)purgeTrashOlderThanDays:(NSInteger)days {
    if (gClient) return;
    NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:-days * 86400.0];
    BOOL any = NO;
    for (NSDictionary *e in [_trash copy])
        if ([e[@"at"] compare:limit] == NSOrderedAscending) { [self _dropTrashEntry:e]; any = YES; }
    if (any) [self _saveTrash];
}

#pragma mark Phone numbers

+ (NSArray<NSString *> *)phoneNumbersInText:(NSString *)text {
    if (!text.length) return @[];
    static NSRegularExpression *re;
    if (!re) re = [NSRegularExpression regularExpressionWithPattern:
        @"(?<![\\d])(?:\\(?\\+?84\\)?|0)[\\s.\\-_]?(?:\\d[\\s.\\-_]?){8,9}\\d?(?![\\d])" options:0 error:nil];
    NSMutableArray *out = [NSMutableArray array];
    for (NSTextCheckingResult *m in [re matchesInString:text options:0 range:NSMakeRange(0, text.length)]) {
        NSString *raw = [text substringWithRange:m.range];
        NSMutableString *d = [NSMutableString string];
        for (NSUInteger k = 0; k < raw.length; k++) {
            unichar c = [raw characterAtIndex:k];
            if (c >= '0' && c <= '9') [d appendFormat:@"%C", c];
        }
        if ([d hasPrefix:@"84"]) [d replaceCharactersInRange:NSMakeRange(0, 2) withString:@"0"];
        if (![d hasPrefix:@"0"]) continue;
        BOOL mobile = d.length == 10 && [@"35789" containsString:[d substringWithRange:NSMakeRange(1, 1)]];
        BOOL landline = d.length == 11 && [d hasPrefix:@"02"];
        if ((mobile || landline) && ![out containsObject:d]) [out addObject:d];
    }
    return out;
}

static NSString *MVPrettyPhone(NSString *d) {
    if (d.length == 10) return [NSString stringWithFormat:@"%@ %@ %@", [d substringToIndex:4], [d substringWithRange:NSMakeRange(4, 3)], [d substringFromIndex:7]];
    return d;
}

- (void)addPhonesToNote:(MVItem *)item {
    NSMutableArray *phones = [[MVStore phoneNumbersInText:item.text] mutableCopy];
    for (NSString *own in _ownPhones) [phones removeObject:own];
    NSString *note = item.note ?: @"";
    NSString *noteDigits = [[note componentsSeparatedByCharactersInSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet] componentsJoinedByString:@""];
    NSMutableArray *add = [NSMutableArray array];
    for (NSString *p in phones) if (![noteDigits containsString:p]) [add addObject:p];
    if (!add.count) return;
    // both forms: "0977 003 393" reads well, "0977003393" is what gets searched
    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *p in add) [parts addObject:[NSString stringWithFormat:@"%@ (%@)", MVPrettyPhone(p), p]];
    NSString *line = [@"📞 " stringByAppendingString:[parts componentsJoinedByString:@", "]];
    [self updateItem:item note:(note.length ? [NSString stringWithFormat:@"%@\n%@", note, line] : line)];
}

#pragma mark Manual order

- (void)setFavoriteDate:(NSDate *)date forItem:(MVItem *)item {
    if (!item || !date) return;
    [self _send:@{ @"op": @"favDate", @"uid": item.uid, @"date": date }];
    item.favoritedAt = date;
    [self _saveItems];
}

- (void)setDate:(NSDate *)date forItem:(MVItem *)item {
    if (!item || !date) return;
    [self _send:@{ @"op": @"itemDate", @"uid": item.uid, @"date": date }];
    item.date = date;
    [self _saveItems];
}

#pragma mark Large photos

static UIImage *MVDownsample(NSData *data, CGFloat maxPixel) {
    if (!data) return nil;
    CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)data, NULL);
    if (!src) return nil;
    NSDictionary *opt = @{ (id)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
                           (id)kCGImageSourceCreateThumbnailWithTransform: @YES,
                           (id)kCGImageSourceThumbnailMaxPixelSize: @(maxPixel) };
    CGImageRef cg = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)opt);
    CFRelease(src);
    if (!cg) return nil;
    UIImage *img = [UIImage imageWithCGImage:cg];
    CGImageRelease(cg);
    return img;
}

static NSString *MVFullName(MVItem *item, NSUInteger k) { return [NSString stringWithFormat:@"%@-%lu.jpg", item.uid, (unsigned long)k]; }

- (void)requestFullImagesForItem:(MVItem *)item {
    if (gClient) [self _send:@{ @"op": @"fullImages", @"uid": item.uid }];
}

// Tải ảnh về máy: ảnh gốc vào thư mục riêng "save" (không bị dọn khi thẻ khác xin ảnh xem)
- (void)_requestSaveImagesForItem:(MVItem *)item {
    if (gClient) [self _send:@{ @"op": @"fullImages", @"uid": item.uid, @"save": @YES }];
}
- (UIImage *)_saveImageForItem:(MVItem *)item index:(NSUInteger)k {
    if (!gClient) return [self fullImageForItem:item index:k];
    NSString *p = [gClientRoot stringByAppendingFormat:@"/save/%@", MVFullName(item, k)];
    NSData *d = [NSData dataWithContentsOfFile:p];
    return d ? [UIImage imageWithData:d] : nil;
}

- (void)_writeFullImages:(MVItem *)item toRoot:(NSString *)root {
    [self _writeFullImages:item toRoot:root save:NO];
}

- (void)_writeFullImages:(MVItem *)item toRoot:(NSString *)root save:(BOOL)save {
    if (!root || !item) { [MVStore log:@"ảnh gốc: thiếu %@", root ? @"tin" : @"thư mục app"]; return; }
    NSArray *names = item.imageNames ?: (item.imageName ? @[item.imageName] : @[]);
    NSString *dir = [root stringByAppendingPathComponent:save ? @"save" : @"full"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        if (save) {                                        // thư mục tải về: chỉ ảnh của tin đang tải, luôn ghi mới
            [fm removeItemAtPath:dir error:nil];
            [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
            NSUInteger ok = 0;
            for (NSUInteger k = 0; k < names.count; k++) @autoreleasepool {
                NSString *dest = [dir stringByAppendingPathComponent:MVFullName(item, k)];
                NSData *raw = MVImageData(names[k]);
                UIImage *img = MVDownsample(raw, 3072);
                NSData *j = img ? UIImageJPEGRepresentation(img, 0.92) : nil;
                if (j && [j writeToFile:[dest stringByAppendingString:@".part"] atomically:NO]
                      && [fm moveItemAtPath:[dest stringByAppendingString:@".part"] toPath:dest error:nil]) ok++;
                else [MVStore log:@"ảnh gốc: không ghi được ảnh %lu (%@, dữ liệu %lu byte)", (unsigned long)k, names[k], (unsigned long)raw.length];
            }
            [MVStore log:@"ảnh gốc để tải: %lu/%lu ảnh → %@", (unsigned long)ok, (unsigned long)names.count, dir];
            return;
        }
        // giữ thư mục nhỏ: chỉ ảnh của 8 tin xin gần nhất (trước chỉ giữ 1 tin → thẻ khác xin ảnh là xoá mất ảnh đang tải về / đang xem)
        static NSMutableArray<NSString *> *recent;
        @synchronized (NSFileManager.class) {
            if (!recent) recent = [NSMutableArray array];
            [recent removeObject:item.uid];
            [recent addObject:item.uid];
            while (recent.count > 8) [recent removeObjectAtIndex:0];
            for (NSString *f in [fm contentsOfDirectoryAtPath:dir error:nil]) {
                BOOL keep = NO;
                for (NSString *u in recent) if ([f hasPrefix:u]) { keep = YES; break; }
                if (!keep) [fm removeItemAtPath:[dir stringByAppendingPathComponent:f] error:nil];
            }
        }
        [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        for (NSUInteger k = 0; k < names.count; k++) @autoreleasepool {
            NSString *dest = [dir stringByAppendingPathComponent:MVFullName(item, k)];
            if ([fm fileExistsAtPath:dest]) continue;
            UIImage *img = MVDownsample(MVImageData(names[k]), 2048);
            NSData *j = img ? UIImageJPEGRepresentation(img, 0.85) : nil;
            [j writeToFile:[dest stringByAppendingString:@".part"] atomically:NO];
            [fm moveItemAtPath:[dest stringByAppendingString:@".part"] toPath:dest error:nil];
        }
    });
}

- (UIImage *)fullImageForItem:(MVItem *)item index:(NSUInteger)k {
    if (gClient) {
        NSString *p = [gClientRoot stringByAppendingFormat:@"/full/%@", MVFullName(item, k)];
        NSData *d = [NSData dataWithContentsOfFile:p];
        return d ? [UIImage imageWithData:d] : nil;
    }
    NSArray *names = item.imageNames ?: (item.imageName ? @[item.imageName] : @[]);
    return k < names.count ? MVDownsample(MVImageData(names[k]), 2048) : nil;
}

- (void)syncChangeCount {
    _lastChangeCount = [UIPasteboard generalPasteboard].changeCount;
    _selfChangeCount = _lastChangeCount;
}

- (void)moveItem:(MVItem *)item toFolder:(MVFolder *)folder {
    // Putting it into a (different) folder counts as "added now" for numbering/order
    if (folder && ![folder.uid isEqualToString:item.folderID]) item.favoritedAt = [NSDate date];
    if (folder) item.unfavAt = nil;
    if (!folder) {
        item.favoritedAt = nil;
        if (item.folderID) {                            // bỏ Yêu thích → ra Lịch sử thành tin mới nhất, nằm trên cùng
            item.date = [NSDate date];
            item.unfavAt = item.date;
            item.mergedAt = nil;                        // tin gộp: không bị dọn vào Thùng rác vì "chưa vào thư mục"
            if ([_items containsObject:item] && _items.firstObject != item) { [_items removeObject:item]; [_items insertObject:item atIndex:0]; }
        }
    }
    item.folderID = folder.uid;
    NSMutableDictionary *c = [@{ @"op": @"move", @"uid": item.uid } mutableCopy];
    if (folder.uid) c[@"folder"] = folder.uid;
    [self _send:c];
    [self _saveItems];
}

#pragma mark Folders

- (MVFolder *)folderWithID:(NSString *)uid {
    if (!uid) return nil;
    for (MVFolder *f in _folders) if ([f.uid isEqualToString:uid]) return f;
    return nil;
}

- (NSInteger)countInFolder:(MVFolder *)folder {
    NSSet *ids = [self _idsWithin:folder];
    NSInteger n = 0;
    for (MVItem *i in _items) if (i.folderID && [ids containsObject:i.folderID]) n++;
    return n;
}

- (NSArray<MVItem *> *)itemsDirectlyInFolder:(MVFolder *)folder {
    NSMutableArray *out = [NSMutableArray array];
    if (!folder.uid) return out;
    for (MVItem *i in _items) if ([i.folderID isEqualToString:folder.uid]) [out addObject:i];
    return out;
}

- (NSUInteger)transferItemsFromFolder:(MVFolder *)from toFolder:(MVFolder *)to copy:(BOOL)copy {
    if (!from.uid || !to.uid || [from.uid isEqualToString:to.uid]) return 0;
    NSMutableArray<MVItem *> *list = [[self itemsDirectlyInFolder:from] mutableCopy];
    if (!list.count) return 0;
    // oldest first: each one is "added" a little later than the one before, so the
    // order inside the folder (newest on top) stays the same in the new folder
    [list sortUsingComparator:^NSComparisonResult(MVItem *a, MVItem *b) { return MVCompareFavOrder(a, b); }];
    NSMutableArray *uids = [NSMutableArray arrayWithCapacity:list.count];
    NSMutableArray *newUIDs = copy ? [NSMutableArray arrayWithCapacity:list.count] : nil;
    for (MVItem *i in list) {
        [uids addObject:i.uid];
        if (copy) [newUIDs addObject:[NSUUID UUID].UUIDString];   // made here so app and SpringBoard agree
    }
    NSDate *base = [NSDate date];
    NSMutableDictionary *c = [@{ @"op": @"transfer", @"from": from.uid, @"to": to.uid, @"uids": uids, @"date": base } mutableCopy];
    if (copy) c[@"new"] = newUIDs;
    [self _send:c];
    [self _transferItems:uids newUIDs:newUIDs toFolder:to base:base];
    return list.count;
}

- (void)_transferItems:(NSArray<NSString *> *)uids newUIDs:(NSArray<NSString *> *)newUIDs toFolder:(MVFolder *)to base:(NSDate *)base {
    if (!to || !uids.count) return;
    BOOL copy = newUIDs.count > 0;
    if (copy && newUIDs.count != uids.count) { [MVStore log:@"transfer: %lu uids but %lu new uids, skipped", (unsigned long)uids.count, (unsigned long)newUIDs.count]; return; }
    NSFileManager *fm = [NSFileManager defaultManager];
    NSUInteger k = 0;
    for (NSUInteger n = 0; n < uids.count; n++) {
        MVItem *i = [self itemWithUID:uids[n]];
        if (!i) continue;
        NSDate *when = [base dateByAddingTimeInterval:0.001 * (++k)];
        if (!copy) { i.folderID = to.uid; i.favoritedAt = when; continue; }
        if ([self itemWithUID:newUIDs[n]]) continue;   // already applied
        MVItem *dup = [MVItem itemWithDictionary:[i dictionary]];
        dup.uid = newUIDs[n];
        dup.folderID = to.uid;
        dup.favoritedAt = when;
        dup.pinned = NO;
        dup.shortcut = nil;   // one abbreviation should paste one thing
        // the copy gets its own photo files: deleting one of the two must not take the other's photos
        NSArray<NSString *> *src = i.imageNames ?: (i.imageName ? @[i.imageName] : @[]);
        if (src.count) {
            NSMutableArray *names = [NSMutableArray arrayWithCapacity:src.count];
            for (NSUInteger j = 0; j < src.count; j++) {
                NSString *name = [NSString stringWithFormat:@"%@-c%lu", dup.uid, (unsigned long)j];
                if (src[j].pathExtension.length) name = [name stringByAppendingPathExtension:src[j].pathExtension];
                if (!gClient) {
                    NSData *d = MVImageData(src[j]);
                    if (d) {
                        NSString *path = [MVImageDir() stringByAppendingPathComponent:name];
                        [MVPendingImages() setObject:d forKey:name];
                        dispatch_async(_ioQueue, ^{ [d writeToFile:path atomically:YES]; [MVPendingImages() removeObjectForKey:name]; });
                    }
                }
                [names addObject:name];
            }
            dup.imageNames = names;
            dup.imageName = names.firstObject;
            if (!gClient) {
                NSString *fromThumb = [MVThumbDir() stringByAppendingFormat:@"/%@.jpg", i.uid];
                NSString *toThumb = [MVThumbDir() stringByAppendingFormat:@"/%@.jpg", dup.uid];
                if (![fm fileExistsAtPath:toThumb]) [fm copyItemAtPath:fromThumb toPath:toThumb error:nil];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [self _warmPasteCopies:dup]; });
            }
        }
        [_items addObject:dup];
    }
    [self _saveItems];
}

- (NSArray<MVFolder *> *)childrenOfFolder:(MVFolder *)parent {
    NSMutableArray *out = [NSMutableArray array];
    for (MVFolder *f in _folders) {
        BOOL top = !f.parentID || ![self folderWithID:f.parentID]; // orphans count as top level
        if (parent ? [f.parentID isEqualToString:parent.uid] : top) [out addObject:f];
    }
    return out;
}

- (MVFolder *)addFolderNamed:(NSString *)name parent:(MVFolder *)parent {
    MVFolder *f = [self addFolderNamed:name uid:[NSUUID UUID].UUIDString];
    if (f && parent) [self setParent:parent forFolder:f];
    return f;
}

- (void)setParent:(MVFolder *)parent forFolder:(MVFolder *)folder {
    if (!folder || parent == folder) return;
    if (parent && (parent.parentID || [self childrenOfFolder:folder].count)) return; // keep it one level deep
    [self _send:@{ @"op": @"folderParent", @"folder": folder.uid, @"parent": parent.uid ?: @"" }];
    folder.parentID = parent.uid;
    [self _saveFolders];
}

- (void)orderFolders:(NSArray<MVFolder *> *)siblings {
    // put these folders, in this order, into the slots they already occupy
    NSMutableArray<NSNumber *> *slots = [NSMutableArray array];
    for (MVFolder *f in siblings) { NSUInteger k = [_folders indexOfObject:f]; if (k != NSNotFound) [slots addObject:@(k)]; }
    if (slots.count != siblings.count) { [MVStore log:@"orderFolders: %lu of %lu folders found, skipped", (unsigned long)slots.count, (unsigned long)siblings.count]; return; }
    [slots sortUsingSelector:@selector(compare:)];
    NSMutableArray *uids = [NSMutableArray array];
    for (NSUInteger k = 0; k < siblings.count; k++) {
        _folders[slots[k].unsignedIntegerValue] = siblings[k];
        [uids addObject:siblings[k].uid];
    }
    [self _send:@{ @"op": @"orderFolders", @"uids": uids }];
    [self _saveFolders];
}

- (MVFolder *)addFolderNamed:(NSString *)name {
    return [self addFolderNamed:name uid:[NSUUID UUID].UUIDString];
}

- (MVFolder *)addFolderNamed:(NSString *)name uid:(NSString *)uid {
    name = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (name.length == 0 || !uid || [self folderWithID:uid]) return nil;
    [self _send:@{ @"op": @"addFolder", @"uid": uid, @"name": name }];
    MVFolder *f = [MVFolder new];
    f.uid = uid;
    f.name = name;
    [_folders addObject:f];
    [self _saveFolders];
    return f;
}

- (void)renameFolder:(MVFolder *)folder to:(NSString *)name {
    name = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (name.length == 0) return;
    [self _send:@{ @"op": @"renameFolder", @"folder": folder.uid, @"name": name }];
    folder.name = name;
    [self _saveFolders];
}

- (void)deleteFolder:(MVFolder *)folder {
    [self _send:@{ @"op": @"deleteFolder", @"folder": folder.uid }];
    // into the trash: the folder, which items were in it, which sub-folders it had
    NSMutableArray *members = [NSMutableArray array], *children = [NSMutableArray array];
    for (MVItem *i in _items) if ([i.folderID isEqualToString:folder.uid]) [members addObject:i.uid];
    for (MVFolder *c in _folders) if ([c.parentID isEqualToString:folder.uid]) [children addObject:c.uid];
    [self _addTrash:@{ @"tid": [@"f-" stringByAppendingString:folder.uid], @"kind": @"folder", @"at": [NSDate date],
                       @"folder": [folder dictionary], @"members": members, @"children": children }];
    for (MVItem *i in _items) if ([i.folderID isEqualToString:folder.uid]) i.folderID = nil;
    for (MVFolder *c in _folders) if ([c.parentID isEqualToString:folder.uid]) c.parentID = nil; // sub-folders stay, at top level
    [_folders removeObject:folder];
    [self _saveItems];
    [self _saveFolders];
}

- (void)moveFolderFromIndex:(NSInteger)from toIndex:(NSInteger)to {
    if (from < 0 || from >= (NSInteger)_folders.count || to < 0 || to >= (NSInteger)_folders.count) return;
    [self _send:@{ @"op": @"moveFolder", @"from": @(from), @"to": @(to) }];
    MVFolder *f = _folders[from];
    [_folders removeObjectAtIndex:from];
    [_folders insertObject:f atIndex:to];
    [self _saveFolders];
}

#pragma mark Persistence

// Nút "Dán căn" (thanh nút bàn phím): dán tin chữ + bộ ảnh vừa chép (2 tin mới nhất trong 15 phút)
- (void)_pasteLatestPair {
    NSArray *sorted = [_items sortedArrayUsingComparator:^NSComparisonResult(MVItem *a, MVItem *b) { return [b.date compare:a.date]; }];
    if (!sorted.count) return;
    MVItem *a = sorted[0], *b = sorted.count > 1 ? sorted[1] : nil;
    MVItem *text = nil, *img = nil;
    BOOL near = b && fabs([a.date timeIntervalSinceDate:b.date]) < 15 * 60;
    if (a.type == MVItemTypeImage) { img = a; if (near && b.type != MVItemTypeImage) text = b; }
    else { text = a; if (near && b.type == MVItemTypeImage) img = b; }
    double t = 0;
    if (text.text.length) {
        [self copyItemToPasteboard:text text:nil completion:^{ notify_post(kMVNotifyPaste); }];
        t = 1.5;
    }
    MVItem *photos = text.isBundle ? nil : img;
    if (photos) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self copyItemToPasteboard:photos text:nil completion:^{ notify_post(kMVNotifyPaste); }];
    });
}

- (void)removeImagesAtIndexes:(NSIndexSet *)indexes fromItem:(MVItem *)item {
    NSArray *names = item.imageNames ?: (item.imageName ? @[item.imageName] : @[]);
    NSUInteger n = names.count;
    NSMutableIndexSet *ix = [NSMutableIndexSet indexSet];
    [indexes enumerateIndexesUsingBlock:^(NSUInteger k, BOOL *stop) { if (k < n) [ix addIndex:k]; }];
    if (!ix.count || ix.count >= n) return;
    NSFileManager *fm = [NSFileManager defaultManager];
    // ảnh nhỏ đặt theo vị trí (uid-k.jpg): xoá hết để tạo lại theo thứ tự mới
    for (NSUInteger k = 0; k < n; k++)
        [fm removeItemAtPath:(k ? [MVThumbDir() stringByAppendingFormat:@"/%@-%lu.jpg", item.uid, (unsigned long)k]
                                : [MVThumbDir() stringByAppendingFormat:@"/%@.jpg", item.uid]) error:nil];
    NSMutableArray *keep = [NSMutableArray array];
    for (NSUInteger k = 0; k < n; k++) {
        NSString *name = names[k];
        if (![ix containsIndex:k]) { [keep addObject:name]; continue; }
        if (gClient) continue;
        [MVPendingImages() removeObjectForKey:name];
        NSString *path = [MVImageDir() stringByAppendingPathComponent:name];
        NSString *pj = [MVPasteJPEGDir() stringByAppendingPathComponent:[[name stringByDeletingPathExtension] stringByAppendingPathExtension:@"jpg"]];
        dispatch_async(_ioQueue, ^{ [fm removeItemAtPath:pj error:nil]; [fm removeItemAtPath:path error:nil]; });
    }
    if (gClient && gClientRoot) {
        // ảnh nhỏ / ảnh lớn SpringBoard đã chép vào app đặt theo vị trí → xoá để chép lại đúng thứ tự mới
        for (NSUInteger k = 0; k < n; k++) {
            [fm removeItemAtPath:(k ? [gClientRoot stringByAppendingFormat:@"/thumbs/%@-%lu.jpg", item.uid, (unsigned long)k]
                                    : [gClientRoot stringByAppendingFormat:@"/thumbs/%@.jpg", item.uid]) error:nil];
            [fm removeItemAtPath:[gClientRoot stringByAppendingFormat:@"/full/%@", MVFullName(item, k)] error:nil];
        }
    }
    item.imageNames = keep;
    item.imageName = keep.firstObject;
    item.imageHash = nil;
    item.pixelSize = CGSizeZero;
    if (gClient) {
        NSMutableArray *list = [NSMutableArray array];
        [ix enumerateIndexesUsingBlock:^(NSUInteger k, BOOL *stop) { [list addObject:@(k)]; }];
        [self _send:@{ @"op": @"removeImages", @"uid": item.uid, @"idx": list }];
    }
    [self _saveItems];
}

- (void)moveImageOfItem:(MVItem *)item from:(NSUInteger)from to:(NSUInteger)to {
    NSArray *names = item.imageNames ?: (item.imageName ? @[item.imageName] : @[]);
    NSUInteger n = names.count;
    if (from >= n || to >= n || from == to) return;
    NSFileManager *fm = [NSFileManager defaultManager];
    // ảnh nhỏ / ảnh lớn chép theo vị trí (uid-k.jpg): xoá để làm lại đúng thứ tự mới
    NSString *root = gClient ? gClientRoot : nil;
    for (NSUInteger k = 0; k < n; k++) {
        NSString *tn = k ? [NSString stringWithFormat:@"%@-%lu.jpg", item.uid, (unsigned long)k] : [NSString stringWithFormat:@"%@.jpg", item.uid];
        if (root) {
            [fm removeItemAtPath:[root stringByAppendingFormat:@"/thumbs/%@", tn] error:nil];
            [fm removeItemAtPath:[root stringByAppendingFormat:@"/full/%@", MVFullName(item, k)] error:nil];
        } else [fm removeItemAtPath:[MVThumbDir() stringByAppendingPathComponent:tn] error:nil];
    }
    NSMutableArray *m = [names mutableCopy];
    id x = m[from];
    [m removeObjectAtIndex:from];
    [m insertObject:x atIndex:to];
    item.imageNames = m;
    item.imageName = m.firstObject;
    item.imageHash = nil;
    if (gClient) [self _send:@{ @"op": @"moveImage", @"uid": item.uid, @"from": @(from), @"to": @(to) }];
    [self _saveItems];
}

- (void)_removeFiles:(MVItem *)i {
    if (gClient) return;
    [[NSFileManager defaultManager] removeItemAtPath:[MVThumbDir() stringByAppendingFormat:@"/%@.jpg", i.uid] error:nil];
    NSArray *names = i.imageNames ?: (i.imageName ? @[i.imageName] : @[]);
    for (NSString *name in names) {
        [MVPendingImages() removeObjectForKey:name];
        NSString *path = [MVImageDir() stringByAppendingPathComponent:name];
        NSString *pj = [MVPasteJPEGDir() stringByAppendingPathComponent:[[name stringByDeletingPathExtension] stringByAppendingPathExtension:@"jpg"]];
        dispatch_async(_ioQueue, ^{ [[NSFileManager defaultManager] removeItemAtPath:pj error:nil]; });
        dispatch_async(_ioQueue, ^{ [[NSFileManager defaultManager] removeItemAtPath:path error:nil]; });
    }
}

// Lưu dạng plist nhị phân: dạng XML chỉ giữ giây chẵn của ngày giờ, làm các tin
// được xếp cách nhau dưới 1 giây (kéo thả, chuyển thư mục) bị trùng thời điểm và đảo lộn.
static void MVWritePlist(id obj, NSString *path) {
    NSData *d = [NSPropertyListSerialization dataWithPropertyList:obj format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if (d) [d writeToFile:path atomically:YES]; else [obj writeToFile:path atomically:YES];
}

NSComparisonResult MVCompareFavOrder(MVItem *a, MVItem *b) {
    NSDate *wa = a.favoritedAt ?: a.date ?: NSDate.distantPast, *wb = b.favoritedAt ?: b.date ?: NSDate.distantPast;
    NSComparisonResult r = [wa compare:wb];
    if (r == NSOrderedSame) r = [(a.date ?: NSDate.distantPast) compare:(b.date ?: NSDate.distantPast)];
    if (r == NSOrderedSame) r = [a.uid ?: @"" compare:b.uid ?: @""];
    return r;
}

- (void)_saveItems {
    if (gClient) { [self _notify]; return; }
    NSMutableArray *arr = [NSMutableArray array];
    for (MVItem *i in _items) [arr addObject:[i dictionary]];
    dispatch_async(_ioQueue, ^{ MVWritePlist(arr, MVDataPath()); });
    [self _notify];
}

- (void)_saveFolders {
    if (gClient) { [self _notify]; return; }
    if (_folders.count == 0) [MVStore log:@"saving EMPTY folder list"];
    NSMutableArray *arr = [NSMutableArray array];
    for (MVFolder *f in _folders) [arr addObject:[f dictionary]];
    dispatch_async(_ioQueue, ^{ MVWritePlist(arr, MVFolderPath()); });
    [self _notify];
}

- (void)_notify {
    _version++;
    [[NSNotificationCenter defaultCenter] postNotificationName:MVStoreDidChangeNotification object:self];
}

#pragma mark Helpers

+ (NSString *)frontmostBundleID {
    UIApplication *app = UIApplication.sharedApplication;
    if (![app respondsToSelector:@selector(_accessibilityFrontMostApplication)]) return nil;
    return [app _accessibilityFrontMostApplication].bundleIdentifier;
}

+ (UIImage *)iconForBundleID:(NSString *)bundleID {
    static NSCache *cache; static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; });
    if (!bundleID) return nil;
    UIImage *img = [cache objectForKey:bundleID];
    if (!img && gClient) { // exported by SpringBoard into the app's folder
        img = [UIImage imageWithContentsOfFile:[gClientRoot stringByAppendingFormat:@"/icons/%@.png", bundleID]];
        if (img) [cache setObject:img forKey:bundleID];
        return img;
    }
    if (!img && [UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)]) {
        img = [UIImage _applicationIconImageForBundleIdentifier:bundleID format:2 scale:UIScreen.mainScreen.scale];
        if (img) [cache setObject:img forKey:bundleID];
    }
    return img;
}

@end
