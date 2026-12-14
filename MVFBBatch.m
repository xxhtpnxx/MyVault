// MVFBBatch - "Đăng liền nhiều bài" trong Facebook (cùng FBMagic).
// Bạn chọn 1–5 căn trong bảng thư mục Tự chọn (MVFBPicker, nút 🚀 Nhiều bài). FBMagic lần lượt mở ô viết bài, gọi ở đây để dán
// từng căn (chữ + ảnh, qua _pasteListing như cây đũa), tích nhóm, bấm Lưu rồi CHỜ BẠN BẤM ĐĂNG.
// Không bao giờ tự bấm Đăng.
//
// Nói chuyện với FBMagic (cùng tiến trình Facebook) bằng NSNotification:
//   FBMagic -> đây:  MVFBBatchRequest (mở bảng chọn), MVFBBatchPasteNext, MVFBBatchPosted, MVFBBatchSkip, MVFBBatchStop
//   đây -> FBMagic:  FBMBatchState { active, index (0-based), total, title, next, done, posted }

#import "MVShared.h"
#import "MVStore.h"

#define UD NSUserDefaults.standardUserDefaults

@interface MVFBPicker : NSObject
@end
@interface MVFBPicker (BatchAccess)
+ (NSString *)_root;
+ (UIViewController *)_topVC;
+ (NSArray<MVFolder *> *)_childrenOf:(MVFolder *)parent;
+ (NSArray<NSDictionary *> *)_listingsIn:(MVFolder *)folder;
+ (NSString *)_firstLine:(MVItem *)i;
+ (void)_pasteListing:(NSDictionary *)L folder:(MVFolder *)folder;
+ (NSUInteger)_postsToday;
+ (void)_showBatchSheet;
@end
@interface UIResponder (MVFBCaptureDecl)
- (void)mvfb_capture:(id)sender;
@end

// một căn trong lượt: { L = {text,img}, folder, title, fname }
static NSMutableArray<NSDictionary *> *gBatch;
static NSUInteger gBatchIdx = 0, gBatchPosted = 0;
static BOOL gBatchActive = NO;

static void MVFBBState(BOOL done) {
    NSMutableDictionary *s = [@{ @"active": @(gBatchActive && !done), @"index": @(gBatchIdx), @"total": @(gBatch.count),
                                 @"posted": @(gBatchPosted), @"done": @(done) } mutableCopy];
    if (gBatchIdx < gBatch.count) s[@"title"] = gBatch[gBatchIdx][@"title"];
    if (gBatchIdx + 1 < gBatch.count) s[@"next"] = gBatch[gBatchIdx + 1][@"title"];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"FBMBatchState" object:nil userInfo:s];
}

#pragma mark - Điều khiển lượt

@interface MVFBBatch : NSObject
@end

@implementation MVFBBatch

// Bảng chọn căn = bảng thư mục Tự chọn của cây đũa (MVFBPicker _showBatchSheet): có ảnh + tiêu đề, tích nhiều căn
+ (void)_showPicker { [MVFBPicker _showBatchSheet]; }

+ (void)_pasteCurrent {
    if (!gBatchActive || gBatchIdx >= gBatch.count) return;
    NSDictionary *d = gBatch[gBatchIdx];
    [[UIApplication sharedApplication] sendAction:@selector(mvfb_capture:) to:nil from:nil forEvent:nil];   // ô đang gõ
    [MVFBPicker _pasteListing:d[@"L"] folder:d[@"folder"]];                 // chữ (Claude/script) + ảnh, báo FBMagic tích nhóm
}

+ (void)_advance:(BOOL)posted {
    if (!gBatchActive) return;
    if (posted) gBatchPosted++;
    gBatchIdx++;
    if (gBatchIdx >= gBatch.count) { gBatchActive = NO; MVFBBState(YES); return; }
    MVFBBState(NO);
}

+ (void)load {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.facebook.Facebook"]) return;
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    NSOperationQueue *q = NSOperationQueue.mainQueue;
    [nc addObserverForName:@"MVFBBatchRequest" object:nil queue:q usingBlock:^(NSNotification *n) {
        if (gBatchActive) { MVFBBState(NO); return; }                        // đang có lượt: báo lại trạng thái
        [self _showPicker];
    }];
    [nc addObserverForName:@"MVFBBatchStart" object:nil queue:q usingBlock:^(NSNotification *n) {   // MVFBPicker: đã tích xong
        NSArray *items = n.userInfo[@"items"];
        if (!items.count) return;
        gBatch = [items mutableCopy];
        gBatchIdx = 0; gBatchPosted = 0; gBatchActive = YES;
        MVFBBState(NO);                                                      // FBMagic nhận và bắt đầu căn 1
    }];
    [nc addObserverForName:@"MVFBBatchPasteNext" object:nil queue:q usingBlock:^(NSNotification *n) { [self _pasteCurrent]; }];
    [nc addObserverForName:@"MVFBBatchPosted" object:nil queue:q usingBlock:^(NSNotification *n) { [self _advance:YES]; }];
    [nc addObserverForName:@"MVFBBatchSkip" object:nil queue:q usingBlock:^(NSNotification *n) { [self _advance:NO]; }];
    [nc addObserverForName:@"MVFBBatchStop" object:nil queue:q usingBlock:^(NSNotification *n) {
        if (!gBatchActive) return;
        gBatchActive = NO;
        MVFBBState(YES);
    }];
}
@end
