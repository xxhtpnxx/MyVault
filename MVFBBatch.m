// MVFBBatch - "Đăng liền nhiều bài" trong Facebook (cùng FBMagic).
// Bạn chọn 2–5 căn (gợi ý: lâu chưa đăng nhất). FBMagic lần lượt mở ô viết bài, gọi ở đây để dán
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
@end
@interface UIResponder (MVFBCaptureDecl)
- (void)mvfb_capture:(id)sender;
@end

static NSDictionary *MVFBBSettings(void) {
    NSString *p = [NSHomeDirectory() stringByAppendingPathComponent:@"tmp/" kMVClientDirName @"/settings.plist"];
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:p] ?: @{};
    NSMutableDictionary *m = [([d[@"allPrefs"] isKindOfClass:NSDictionary.class] ? d[@"allPrefs"] : @{}) mutableCopy];
    [m addEntriesFromDictionary:d];
    return m;
}
static NSInteger MVFBBInt(NSString *k, NSInteger def) { id v = MVFBBSettings()[k]; return v ? [v integerValue] : def; }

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

#pragma mark - Bảng chọn căn

@interface MVFBBatchPick : UITableViewController
@end

@implementation MVFBBatchPick {
    NSArray<NSDictionary *> *_cands;
    NSMutableOrderedSet<NSNumber *> *_sel;
    NSInteger _max;
}

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

static NSString *MVFBBAgo(NSDate *d) {
    if (!d) return @"Chưa đăng lần nào";
    NSTimeInterval t = -d.timeIntervalSinceNow;
    if ([NSCalendar.currentCalendar isDateInToday:d]) return @"Đã đăng hôm nay";
    if ([NSCalendar.currentCalendar isDateInYesterday:d]) return @"Đã đăng hôm qua";
    return [NSString stringWithFormat:@"Chưa đăng %d ngày", (int)floor(t / 86400)];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Đăng liền nhiều bài";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Huỷ" style:UIBarButtonItemStylePlain target:self action:@selector(_cancel)];
    _max = 5;

    // mọi căn (chưa đánh dấu đã cho thuê) trong mọi thư mục, cũ nhất lên đầu
    NSMutableArray *all = [NSMutableArray array];
    NSDictionary *posted = [UD dictionaryForKey:@"FBMagicPosted"] ?: @{};
    NSMutableArray<MVFolder *> *stack = [[MVFBPicker _childrenOf:nil] mutableCopy];
    while (stack.count) {
        MVFolder *f = stack.firstObject; [stack removeObjectAtIndex:0];
        [stack addObjectsFromArray:[MVFBPicker _childrenOf:f]];
        MVFolder *parent = f.parentID ? [[MVStore shared] folderWithID:f.parentID] : nil;
        NSString *fname = parent ? [NSString stringWithFormat:@"%@ › %@", parent.name, f.name] : f.name;
        for (NSDictionary *L in [MVFBPicker _listingsIn:f]) {
            MVItem *text = L[@"text"], *img = L[@"img"];
            if (!text.text.length) continue;                                  // cần có chữ để đăng
            NSDate *when = posted[(text ?: img).uid];
            NSUInteger photos = img ? img.imageCount : text.imageCount;
            [all addObject:@{ @"L": L, @"folder": f, @"fname": fname ?: @"",
                              @"title": [MVFBPicker _firstLine:text] ?: @"",
                              @"when": when ?: NSDate.distantPast, @"hasWhen": @(when != nil), @"photos": @(photos) }];
        }
    }
    [all sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [a[@"when"] compare:b[@"when"]]; }];
    _cands = all;
    _sel = [NSMutableOrderedSet orderedSet];
    NSInteger want = MIN(MAX(MVFBBInt(@"fbmBatchCount", 3), 2), 5);
    for (NSUInteger i = 0; i < all.count && (NSInteger)_sel.count < want; i++) {
        if ([all[i][@"hasWhen"] boolValue] && [NSCalendar.currentCalendar isDateInToday:all[i][@"when"]]) continue;   // bỏ căn vừa đăng hôm nay
        [_sel addObject:@(i)];
    }
    [self _updateButton];
}

- (void)_updateButton {
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:[NSString stringWithFormat:@"Bắt đầu (%lu)", (unsigned long)_sel.count]
                                                                              style:UIBarButtonItemStyleDone target:self action:@selector(_start)];
    self.navigationItem.rightBarButtonItem.enabled = _sel.count > 0;
}

- (void)_cancel { [self dismissViewControllerAnimated:YES completion:nil]; }

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    return [NSString stringWithFormat:@"Chọn 1–5 căn · hôm nay đã đăng %lu lượt", (unsigned long)[MVFBPicker _postsToday]];
}
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return @"FBMagic dán sẵn từng căn (chữ + ảnh), tích nhóm, bấm Lưu rồi dừng lại. BẠN bấm Đăng. Giữa 2 bài có nghỉ ngẫu nhiên.";
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return MAX((NSInteger)_cands.count, 1); }

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    if (!_cands.count) { c.textLabel.text = @"Chưa có căn nào (cần tin chữ trong Yêu thích)"; c.textLabel.textColor = UIColor.secondaryLabelColor; return c; }
    NSDictionary *d = _cands[ip.row];
    NSUInteger k = [_sel indexOfObject:@(ip.row)];
    c.textLabel.text = k != NSNotFound ? [NSString stringWithFormat:@"%lu. %@", (unsigned long)k + 1, d[@"title"]] : d[@"title"];
    c.textLabel.numberOfLines = 2;
    NSDate *w = [d[@"hasWhen"] boolValue] ? d[@"when"] : nil;
    NSString *photos = [d[@"photos"] integerValue] ? [NSString stringWithFormat:@" · %@ ảnh", d[@"photos"]] : @"";
    c.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@%@", d[@"fname"], MVFBBAgo(w), photos];
    BOOL today = w && [NSCalendar.currentCalendar isDateInToday:w];
    c.detailTextLabel.textColor = today ? UIColor.systemOrangeColor : UIColor.secondaryLabelColor;
    c.accessoryType = k != NSNotFound ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (!_cands.count) return;
    NSNumber *n = @(ip.row);
    if ([_sel containsObject:n]) [_sel removeObject:n];
    else if ((NSInteger)_sel.count < _max) [_sel addObject:n];
    [tv reloadData];
    [self _updateButton];
}

- (void)_start {
    gBatch = [NSMutableArray array];
    for (NSNumber *n in _sel) [gBatch addObject:_cands[n.integerValue]];
    gBatchIdx = 0; gBatchPosted = 0; gBatchActive = YES;
    [self dismissViewControllerAnimated:YES completion:^{ MVFBBState(NO); }];   // FBMagic nhận và bắt đầu căn 1
}
@end

#pragma mark - Điều khiển lượt

@interface MVFBBatch : NSObject
@end

@implementation MVFBBatch

+ (void)_showPicker {
    MVStore *store = [MVStore shared];
    if (!store.isClient) {
        if (![[NSFileManager defaultManager] fileExistsAtPath:[[MVFBPicker _root] stringByAppendingPathComponent:@"snapshot.plist"]]) {
            UIAlertController *a = [UIAlertController alertControllerWithTitle:@"FBMagic" message:@"Mở bảng CopyHTPN trong Facebook 1 lần trước để có danh sách tin."
                                                                 preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
            [[MVFBPicker _topVC] presentViewController:a animated:YES completion:nil];
            return;
        }
        [MVStore enterClientModeWithRoot:[MVFBPicker _root]];
    } else {
        [store reloadFromSnapshotIfChanged];
    }
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[MVFBBatchPick new]];
    [[MVFBPicker _topVC] presentViewController:nav animated:YES completion:nil];
}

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
