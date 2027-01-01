#include <sys/stat.h>
// MVFBPicker - bảng chọn tin cho FBMagic (chỉ dùng trong app Facebook).
// FBMagic bấm nút nổi -> gửi "MVFBPickRequest" trong cùng app -> chọn nhóm (CHUNG CƯ)
// -> thư mục (CC - Mỗ Lao) -> căn (tin chữ + tin ảnh ngay sau) -> dán chữ rồi ảnh
// -> báo FBMagic ("com.htpn.fbmagic/picked") để nó mở "Thêm nhóm" và tích nhóm.

#import "MVZaloShare.h"
#import "MVAITemplates.h"
#import "MVShared.h"
#import "MVStore.h"
#import "MVClipList.h"
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <mach/mach_time.h>
#import "MVScriptRunner.h"
#import "MVSendScript.h"
#import "MVKeyBar.h"
#import "MVToast.h"
#import "MVEditorController.h"
#import "MVExtras.h"
#import "MVPriceChange.h"
#import "MVTextViewer.h"
#import "MVFilterSheet.h"
#import "MVListingUI.h"

NSString *const MVFBPickRequestNotification = @"MVFBPickRequest";
NSString *const MVArmPasteNotification      = @"MVArmPaste";       // Tweak.x: cho phép tiến trình này dán

static NSString *const kPostedKey = @"FBMagicPosted";   // uid -> lần chọn đăng gần nhất
static NSString *const kRentedKey = @"FBMagicRented";   // uid các căn đã cho thuê (ẩn khỏi bảng)
static NSString *const kLogKey    = @"FBMagicLog";      // nhật ký: [{date, title, folder, uid, groups}]

#define UD NSUserDefaults.standardUserDefaults

// Đọc 1 lần rồi giữ trong bộ nhớ; chỉ đọc lại khi file đổi (trước đây mỗi ô tin đọc file 2–3 lần → mở bảng / cuộn bị chậm)
static NSDictionary *MVFBSettings(void) {
    static NSDictionary *cache; static struct timespec mt; static off_t sz; static CFAbsoluteTime lastCheck;
    static NSString *path;
    @synchronized (NSNull.null) {
        if (!path) path = [MVClientHome() stringByAppendingPathComponent:@"tmp/" kMVClientDirName @"/settings.plist"];
        CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
        if (cache && now - lastCheck < 0.6) return cache;
        lastCheck = now;
        struct stat st;
        if (stat(path.fileSystemRepresentation, &st) != 0) { cache = @{}; mt = (struct timespec){ 0, 0 }; sz = 0; return cache; }
        if (cache && st.st_size == sz && st.st_mtimespec.tv_sec == mt.tv_sec && st.st_mtimespec.tv_nsec == mt.tv_nsec) return cache;
        cache = [NSDictionary dictionaryWithContentsOfFile:path] ?: @{};
        mt = st.st_mtimespec; sz = st.st_size;
        return cache;
    }
}
static NSInteger MVFBInt(NSString *k, NSInteger def) { id v = MVFBSettings()[k]; return v ? [v integerValue] : def; }

static NSString *MVFBKey(NSDictionary *L) { return ((MVItem *)(L[@"text"] ?: L[@"img"])).uid; }
static BOOL MVFBRented(NSDictionary *L) { return [[UD arrayForKey:kRentedKey] containsObject:MVFBKey(L)]; }
static void MVFBSetRented(NSDictionary *L, BOOL on) {
    NSMutableArray *a = [([UD arrayForKey:kRentedKey] ?: @[]) mutableCopy];
    [a removeObject:MVFBKey(L)];
    if (on) [a addObject:MVFBKey(L)];
    [UD setObject:a forKey:kRentedKey];
}

static NSString *MVFBAgo(NSDate *d) {
    NSTimeInterval t = -d.timeIntervalSinceNow;
    if (t < 3600) return [NSString stringWithFormat:@"%d phút trước", MAX(1, (int)(t / 60))];
    NSCalendar *c = NSCalendar.currentCalendar;
    if ([c isDateInToday:d]) return @"hôm nay";
    if ([c isDateInYesterday:d]) return @"hôm qua";
    return [NSString stringWithFormat:@"%d ngày trước", (int)ceil(t / 86400)];
}

static __weak UIResponder *gFBResponder;
static NSString *MVResponderText(UIResponder *r);
static __weak UINavigationController *gFBPushNav;   // bảng thư mục đang mở: danh sách căn đẩy vào luôn (không đóng / mở lại)
static NSString *gFBReturnFID;   // Quay lại: mở bảng thư mục, xổ sẵn nhóm của thư mục vừa xem
static BOOL gBatchOpening = NO;
static BOOL gBatchPick = NO;                        // 🚀 Nhiều bài: chọn căn giống Tự chọn, tích nhiều căn
static NSMutableArray<NSDictionary *> *gBatchSel;   // [{L, folder, title, fname, uid}] theo thứ tự tích
static const NSUInteger kBatchMax = 5;
static NSUInteger MVFBBatchIndex(NSDictionary *L) {
    NSString *k = MVFBKey(L);
    for (NSUInteger i = 0; i < gBatchSel.count; i++) if ([gBatchSel[i][@"uid"] isEqualToString:k]) return i;
    return NSNotFound;
}
static void MVFBBatchStart(void) {
    NSArray *items = [gBatchSel copy];
    gBatchPick = NO; gBatchSel = nil;
    if (items.count) [[NSNotificationCenter defaultCenter] postNotificationName:@"MVFBBatchStart" object:nil userInfo:@{ @"items": items }];
}
static BOOL gForceSend = NO;   // nút "Gửi căn" trên bàn phím: chế độ gửi kể cả trong Facebook
static BOOL gSendFromKey = NO; // lần gửi này mở từ nút "Gửi căn" (công tắc script chỉ áp cho nút này, không cho cây đũa)
static BOOL gSendMode = NO;
static BOOL gHDReq = NO, gHDMode = NO;   // nút "Gửi HD" trong Zalo: giao diện Gửi căn, gửi ảnh gốc qua màn Chia sẻ của Zalo
static NSMutableArray<NSDictionary *> *gSendSel;   // Gửi căn: [{L, uid}] theo thứ tự tích (chọn được ở nhiều thư mục)
static NSUInteger MVFBSendIndex(NSDictionary *L) {
    NSString *k = MVFBKey(L);
    for (NSUInteger i = 0; i < gSendSel.count; i++) if ([gSendSel[i][@"uid"] isEqualToString:k]) return i;
    return NSNotFound;
}   // Messenger / Zalo: chỉ dán chữ + ảnh của căn để gửi khách, không tích nhóm
static CFAbsoluteTime gMultiUntil = 0;   // Zalo: lần dán ảnh tới sẽ dán từng ảnh một

// Zalo chỉ nhận ảnh đầu tiên khi dán nhiều ảnh một lúc -> dán lần lượt từng ảnh.
// Tweak.x gọi hàm này trước khi tự dán; trả YES = đã lo phần dán.
BOOL MVFBHandlePaste(void) {
    if (CFAbsoluteTimeGetCurrent() > gMultiUntil) return NO;
    UIPasteboard *pb = UIPasteboard.generalPasteboard;
    NSArray<UIImage *> *imgs = pb.images;
    if (imgs.count < 2) return NO;                       // chữ / 1 ảnh: dán bình thường
    gMultiUntil = 0;
    [imgs enumerateObjectsUsingBlock:^(UIImage *img, NSUInteger i, __unused BOOL *stop) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((0.05 + 0.8 * i) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            MVOwnSetItems(@[ @{ @"public.png": img } ]);
            [[UIApplication sharedApplication] sendAction:@selector(paste:) to:nil from:nil forEvent:nil];
        });
    }];
    return YES;
}

@interface UIResponder (MVFBCapture)
- (void)mvfb_capture:(id)sender;
@end

// Chữ trong bảng chọn nép trái cho dễ nhìn
static UIAlertAction *MVLeft(UIAlertAction *a) {
    @try { [a setValue:@(NSTextAlignmentLeft) forKey:@"titleTextAlignment"]; } @catch (__unused id e) {}
    return a;
}

@interface MVFBPicker : NSObject
+ (void)_commentListing:(NSDictionary *)L;   // 💬 dán chữ + 1 ảnh ghép
+ (void)_pasteTextOnly:(NSDictionary *)L;    // chỉ dán chữ
@end

@interface MVFBPicker (Multi)
+ (void)_stopQueue;
+ (NSString *)_titleForListing:(NSDictionary *)L number:(NSUInteger)n;
+ (void)_sendListings:(NSArray<NSDictionary *> *)Ls;
+ (void)_showFolder:(MVFolder *)folder;
+ (void)_showListingsIn:(MVFolder *)folder;
+ (void)_guard:(NSDictionary *)L then:(void (^)(void))ok;
+ (void)_pasteListing:(NSDictionary *)L folder:(MVFolder *)folder;
+ (void)_pasteText:(NSString *)t item:(MVItem *)item then:(void (^)(void))next;
+ (void)_showRentedIn:(MVFolder *)folder mark:(BOOL)mark;
+ (NSArray<NSDictionary *> *)_allListingsIn:(MVFolder *)folder;
+ (UIViewController *)_topVC;
+ (NSArray<MVFolder *> *)_childrenOf:(MVFolder *)parent;
+ (NSDictionary *)_statsFor:(MVFolder *)f;
+ (void)_openFolder:(MVFolder *)f;
+ (NSString *)_usageLine;
+ (void)_showLog;
+ (void)_showFolderSheet;
+ (void)_backToFolders:(MVFolder *)parent;
+ (void)_showBatchSheet;
+ (NSString *)_firstLine:(MVItem *)i;
@end

// ---- Gửi khách (Messenger / Zalo): tích nhiều căn rồi bấm Gửi ----
@interface MVFBMultiPickController : UITableViewController
@property (nonatomic, strong) MVFolder *folder;
@property (nonatomic, strong) MVFolder *parent;
@property (nonatomic, copy) NSArray<NSDictionary *> *listings;
@property (nonatomic, copy) NSArray<NSDictionary *> *all;
@end

@implementation MVFBMultiPickController {
    NSMutableIndexSet *_picked;
    NSMutableArray<NSNumber *> *_order;   // thứ tự bạn tích = thứ tự gửi
}

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    _picked = [NSMutableIndexSet indexSet];
    _order = [NSMutableArray array];
    self.title = self.folder.name;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"‹ Quay lại" style:UIBarButtonItemStylePlain
                                                                            target:self action:@selector(_back)];
    [self _refresh];
}

- (void)_refresh {
    UIBarButtonItem *send = [[UIBarButtonItem alloc] initWithTitle:_order.count ? [NSString stringWithFormat:@"Gửi (%lu)", (unsigned long)_order.count] : @"Gửi"
                                                             style:UIBarButtonItemStyleDone target:self action:@selector(_send)];
    send.enabled = _order.count > 0;
    self.navigationItem.rightBarButtonItem = send;
}

- (void)_back {
    MVFolder *parent = self.parent;
    gFBReturnFID = self.folder.uid;
    [self dismissViewControllerAnimated:YES completion:^{ [MVFBPicker _backToFolders:parent]; }];
}

- (void)_send {
    NSMutableArray *sel = [NSMutableArray array];
    for (NSNumber *n in _order) [sel addObject:self.listings[n.unsignedIntegerValue]];
    [self dismissViewControllerAnimated:YES completion:^{ [MVFBPicker _sendListings:sel]; }];
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return self.listings.count; }

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    return self.listings.count ? @"Tích một hoặc nhiều căn. Mỗi lần dán 1 căn, bạn bấm Gửi xong thì tự dán căn tiếp theo" : @"Thư mục này chưa có tin";
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"c"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"c"];
    NSDictionary *L = self.listings[ip.row];
    c.textLabel.text = [MVFBPicker _titleForListing:L number:[self.all indexOfObject:L] + 1];
    c.textLabel.numberOfLines = 2;
    c.textLabel.font = [UIFont systemFontOfSize:15];
    NSUInteger pos = [_order indexOfObject:@(ip.row)];
    c.accessoryType = pos != NSNotFound ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSNumber *n = @(ip.row);
    if ([_order containsObject:n]) [_order removeObject:n]; else [_order addObject:n];
    [tv reloadRowsAtIndexPaths:@[ ip ] withRowAnimation:UITableViewRowAnimationNone];
    [self _refresh];
}

@end
// ---- Tự chọn: mỗi căn 1 dòng, ảnh đầu tiên bên trái, dòng tiêu đề hiện đầy đủ. Chạm = FBMagic chạy như thường ----
@interface MVFBListingPickController : UITableViewController
@property (nonatomic, strong) MVFolder *folder;
@property (nonatomic, strong) MVFolder *parent;
@property (nonatomic, copy) NSArray<NSDictionary *> *listings;
@property (nonatomic, copy) NSArray<NSDictionary *> *all;
@property (nonatomic, copy) NSString *searchTitle;   // kết quả tìm / lọc (nhiều thư mục; folder = nil)
@end

@implementation MVFBListingPickController {
    UIBarButtonItem *_closeItem;
    NSCache *_thumbs;
    NSMutableSet<NSString *> *_open;   // tin đang xổ dàn ảnh (🖼 N)
    CGFloat _hdW;                      // bề ngang khung tên đang dựng
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

// số thứ tự của căn trong thư mục của nó (kết quả tìm gồm nhiều thư mục)
- (NSUInteger)_numberOf:(NSDictionary *)L {
    if (self.folder) return [self.all indexOfObject:L] + 1;
    MVItem *i = L[@"text"] ?: L[@"img"];
    MVFolder *f = i.folderID ? [[MVStore shared] folderWithID:i.folderID] : nil;
    if (!f) return 0;
    static NSMutableDictionary *cache; if (!cache) cache = [NSMutableDictionary dictionary];
    NSArray *all = cache[f.uid] ?: (cache[f.uid] = [MVFBPicker _allListingsIn:f]);
    NSUInteger k = [all indexOfObject:L];
    return k == NSNotFound ? 0 : k + 1;
}
- (MVFolder *)_folderOf:(NSDictionary *)L {
    if (self.folder) return self.folder;
    MVItem *i = L[@"text"] ?: L[@"img"];
    return i.folderID ? [[MVStore shared] folderWithID:i.folderID] : nil;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    _thumbs = [NSCache new];
    {   // làm nóng ảnh nhỏ: mở danh sách là hiện ảnh ngay
        NSMutableArray *ph = [NSMutableArray array];
        for (NSDictionary *L in self.listings) { MVItem *p = L[@"img"] ?: L[@"text"]; if (p.imageCount) [ph addObject:p]; }
        MVListingThumbPrefetch(ph);
    }
    self.title = self.folder ? self.folder.name : self.searchTitle;
    [self _headerView];
    if (![UD boolForKey:@"FBMagicPostLogMigrated"]) {   // lần đầu: căn đã từng đăng (chỉ có ngày gần nhất) bắt đầu ở 1 lần
        [UD setBool:YES forKey:@"FBMagicPostLogMigrated"];
        // lấy từ nhật ký FBMagic (mỗi lượt đăng 1 dòng); căn không có trong nhật ký mà có ngày "đã đăng" → 1 lần
        NSMutableDictionary<NSString *, NSMutableArray *> *byUID = [NSMutableDictionary dictionary];
        for (NSDictionary *e in [UD arrayForKey:kLogKey] ?: @[]) {
            if (![e[@"uid"] isKindOfClass:NSString.class] || ![e[@"date"] isKindOfClass:NSDate.class]) continue;
            NSMutableArray *a = byUID[e[@"uid"]] ?: (byUID[e[@"uid"]] = [NSMutableArray array]);
            [a addObject:e[@"date"]];
        }
        NSDictionary *posted = [UD dictionaryForKey:kPostedKey] ?: @{};
        for (NSString *uid in posted) if (!byUID[uid] && [posted[uid] isKindOfClass:NSDate.class]) byUID[uid] = [NSMutableArray arrayWithObject:posted[uid]];
        MVStore *st = [MVStore shared];
        for (NSString *uid in byUID) {
            MVItem *i = [st itemWithUID:uid];
            if (i && !i.postLog.count) [st setFacebookPostLog:[byUID[uid] sortedArrayUsingSelector:@selector(compare:)] forItem:i];
        }
    }
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 104;
    [self _modeButton];
    if (gSendMode) [self _sendButton];
    else if (gBatchPick) [self _batchButton];
    else if (self.folder) self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"tag"] style:UIBarButtonItemStylePlain target:self action:@selector(_rented)];
}

- (void)_batchButton {
    UIBarButtonItem *b = [[UIBarButtonItem alloc] initWithTitle:[NSString stringWithFormat:@"Bắt đầu (%lu)", (unsigned long)gBatchSel.count]
                                                          style:UIBarButtonItemStyleDone target:self action:@selector(_batchGo)];
    b.enabled = gBatchSel.count > 0;
    [self _rightItems:b];
}

- (void)_batchGo {
    [self dismissViewControllerAnimated:YES completion:^{ MVFBBatchStart(); }];
}

// Gửi căn: tích nhiều căn → Gửi: dán căn 1 (chữ → ảnh), bạn bấm Gửi trong app chat, tự dán căn tiếp theo
- (void)_sendButton {
    UIBarButtonItem *b = [[UIBarButtonItem alloc] initWithTitle:gSendSel.count ? [NSString stringWithFormat:@"Gửi (%lu)", (unsigned long)gSendSel.count] : @"Gửi"
                                                          style:UIBarButtonItemStyleDone target:self action:@selector(_sendGo)];
    b.enabled = gSendSel.count > 0;
    [self _rightItems:b];
}
- (void)_sendGo {
    NSArray *Ls = [gSendSel valueForKey:@"L"];
    gSendSel = nil;
    [self dismissViewControllerAnimated:YES completion:^{ [MVFBPicker _sendListings:Ls]; }];
}

- (void)_back {
    if (self.navigationController.viewControllers.count > 1) { [self.navigationController popViewControllerAnimated:YES]; return; }   // về bảng thư mục, mượt
    MVFolder *parent = self.parent;
    gFBReturnFID = self.folder.uid;
    [self dismissViewControllerAnimated:YES completion:^{ [MVFBPicker _backToFolders:parent]; }];
}

- (void)_rented {
    MVFolder *f = self.folder;
    [self dismissViewControllerAnimated:YES completion:^{ [MVFBPicker _showRentedIn:f mark:YES]; }];
}

+ (NSString *)_fullFirstLine:(MVItem *)i {
    NSString *t = i.title.length ? i.title : i.text ?: @"";
    for (NSString *line in [t componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *x = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (x.length) return x;
    }
    return t;
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return self.listings.count; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (gSendMode && self.listings.count)
        return [NSString stringWithFormat:@"📨 Tích một hoặc nhiều căn (được chọn ở nhiều thư mục) · đã chọn %lu · mỗi căn dán chữ trước, ảnh sau", (unsigned long)gSendSel.count];
    if (gBatchPick && self.listings.count)
        return [NSString stringWithFormat:@"🚀 Tích tối đa %lu căn (chọn được ở nhiều thư mục) · đã chọn %lu", (unsigned long)kBatchMax, (unsigned long)gBatchSel.count];
    if (!self.folder) return self.listings.count ? [NSString stringWithFormat:@"🔍 %lu căn hợp · trong mọi thư mục", (unsigned long)self.listings.count] : @"Không có căn nào hợp — quay lại nới bớt điều kiện";
    return self.listings.count ? @"Chạm căn để FBMagic dán chữ + ảnh và tự tích nhóm · số lớn = mới hơn" : @"Thư mục này chưa có tin";
}

- (NSString *)_place { return gHDMode ? @"hd" : gSendMode ? @"send" : gBatchPick ? @"batch" : @"fb"; }
- (BOOL)_strip { return MVListingStripMode([self _place]); }

- (void)_toggleMode {
    MVListingSetStripMode([self _place], ![self _strip]);
    [_open removeAllObjects];
    [self _modeButton];
    [self.tableView reloadData];
    [[UISelectionFeedbackGenerator new] selectionChanged];
}
- (void)_modeButton {      // hàng 1: [‹ Quay lại] ……… [Gửi] [✕]  (Ảnh ngang, Kiểu nằm ở hàng công tắc bên dưới)
    UIButton *bk = [UIButton buttonWithType:UIButtonTypeSystem];
    [bk setImage:[UIImage systemImageNamed:@"chevron.left" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
    [bk setTitle:@" Quay lại" forState:UIControlStateNormal];
    bk.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightMedium];
    bk.backgroundColor = [UIColor colorWithWhite:0.14 alpha:1]; bk.layer.cornerRadius = 7;
    bk.contentEdgeInsets = UIEdgeInsetsMake(5, 10, 5, 13);
    [bk addTarget:self action:@selector(_back) forControlEvents:UIControlEventTouchUpInside];
    [bk sizeToFit];
    bk.frame = CGRectMake(0, 0, MAX(bk.bounds.size.width, 96), 30);
    self.navigationItem.leftBarButtonItems = @[ [[UIBarButtonItem alloc] initWithCustomView:bk] ];
    UIBarButtonItem *main = nil;
    for (UIBarButtonItem *it in self.navigationItem.rightBarButtonItems) if (it != _closeItem) main = it;
    [self _rightItems:main];
}
- (void)_rightItems:(UIBarButtonItem *)main {   // [Gửi / Bắt đầu] + [✕ đóng bảng]
    if (!_closeItem) {
        UIButton *x = [UIButton buttonWithType:UIButtonTypeSystem];
        [x setImage:[UIImage systemImageNamed:@"xmark" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightBold]] forState:UIControlStateNormal];
        x.tintColor = [UIColor colorWithRed:1 green:0.54 blue:0.54 alpha:1];
        x.backgroundColor = [UIColor colorWithWhite:0.14 alpha:1]; x.layer.cornerRadius = 7;
        x.frame = CGRectMake(0, 0, 32, 30);
        [x addTarget:self action:@selector(_closeAll) forControlEvents:UIControlEventTouchUpInside];
        _closeItem = [[UIBarButtonItem alloc] initWithCustomView:x];
    }
    self.navigationItem.rightBarButtonItems = main ? @[ _closeItem, main ] : @[ _closeItem ];
}
- (void)_closeAll { [self.navigationController dismissViewControllerAnimated:YES completion:nil]; }

// khung tên (nhãn bảng + tên thư mục + số tin) và hàng công tắc: Ngang · Kiểu · Bìa · Đảo · Ghép · All · ⚙︎
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect lf = self.tableView.layoutMarginsGuide.layoutFrame;   // khung tên theo đúng lề của các tin bên dưới
    CGFloat key = self.tableView.bounds.size.width * 10000 + lf.origin.x * 100 + lf.size.width;
    if (self.tableView.bounds.size.width > 0 && fabs(key - _hdW) > 0.5) [self _headerView];
}
- (void)_headerView {
    CGFloat W = self.tableView.bounds.size.width ?: (self.view.bounds.size.width ?: UIScreen.mainScreen.bounds.size.width);
    CGRect lf = self.tableView.layoutMarginsGuide.layoutFrame;
    _hdW = W * 10000 + lf.origin.x * 100 + lf.size.width;
    CGFloat X = lf.size.width > 120 ? MAX(8, lf.origin.x) : 16;
    CGFloat IW = lf.size.width > 120 ? MIN(lf.size.width, W - 2 * X) : W - 32;   // không vượt quá mép bảng
    UIView *hd = [[UIView alloc] initWithFrame:CGRectMake(0, 0, W, 102)];
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(X, 6, IW, 34)];
    box.backgroundColor = [UIColor colorWithWhite:0.14 alpha:1]; box.layer.cornerRadius = 8;
    NSString *bn = gHDMode ? @"📄 Gửi HD" : gSendMode ? @"📨 Gửi căn" : gBatchPick ? @"🚀 FBMagic nhiều bài" : @"🪄 FBMagic";
    UIColor *bc = gHDMode ? [UIColor colorWithRed:0.69 green:0.66 blue:0.93 alpha:1] : gSendMode ? [UIColor colorWithRed:0.52 green:0.72 blue:0.92 alpha:1]
                                                                                   : [UIColor colorWithRed:0.94 green:0.62 blue:0.15 alpha:1];
    UILabel *b1 = [UILabel new];
    b1.text = [NSString stringWithFormat:@" %@ ", bn];
    b1.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightSemibold];
    b1.textColor = bc; b1.backgroundColor = [bc colorWithAlphaComponent:0.16];
    b1.layer.cornerRadius = 4; b1.clipsToBounds = YES;
    [b1 sizeToFit];
    b1.frame = CGRectMake(9, (34 - 18) / 2, b1.bounds.size.width + 2, 18);
    UILabel *ct = [UILabel new];
    ct.text = [NSString stringWithFormat:@"%lu tin", (unsigned long)self.listings.count];
    ct.font = [UIFont systemFontOfSize:11]; ct.textColor = [UIColor colorWithWhite:0.56 alpha:1];
    [ct sizeToFit];
    ct.frame = CGRectMake(box.bounds.size.width - ct.bounds.size.width - 10, 0, ct.bounds.size.width, 34);
    ct.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    UILabel *nm = [UILabel new];
    nm.text = self.folder ? self.folder.name : (self.searchTitle ?: @"");
    nm.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    nm.textColor = UIColor.labelColor;
    nm.adjustsFontSizeToFitWidth = YES; nm.minimumScaleFactor = 0.72;
    CGFloat nx = CGRectGetMaxX(b1.frame) + 8;
    nm.frame = CGRectMake(nx, 0, CGRectGetMinX(ct.frame) - nx - 8, 34);
    nm.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [box addSubview:b1]; [box addSubview:nm]; [box addSubview:ct];
    [hd addSubview:box];
    __weak typeof(self) ws = self;
    MVListTools *tl = [[MVListTools alloc] initWithFrame:CGRectMake(X, 46, IW, 48) strip:[self _strip]
                                                 onStrip:^{ [ws _toggleMode]; }
                                                  onLook:^{ [ws.tableView reloadData]; }];
    [hd addSubview:tl];
    self.tableView.tableHeaderView = hd;
    self.navigationItem.titleView = [UIView new];
}

- (void)_allPhotos:(UIButton *)b {     // 🖼 N: xổ / thu dàn ảnh
    NSDictionary *L = [self _listingFor:b];
    MVItem *it = L[@"img"] ?: L[@"text"];
    if (!it.uid) return;
    if (!_open) _open = [NSMutableSet set];
    if ([_open containsObject:it.uid]) [_open removeObject:it.uid]; else [_open addObject:it.uid];
    NSIndexPath *ip = [self.tableView indexPathForCell:(UITableViewCell *)[self _cellOf:b]];
    if (ip) [self.tableView reloadRowsAtIndexPaths:@[ ip ] withRowAnimation:UITableViewRowAnimationAutomatic];
}

// Kiểu mới: 1 = Ảnh to (ảnh 92 + nhãn thông số, thanh nút ở dưới) · 2 = Thanh nút (ảnh 72, thanh nút cạnh chữ)
- (UITableViewCell *)_lookCell:(UITableView *)tv ip:(NSIndexPath *)ip look:(NSInteger)look {
    BOOL showText = MVListingBarText();
    NSString *rid = [NSString stringWithFormat:@"K%ld%d", (long)look, showText];
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:rid];
    CGFloat side = look == 1 ? 92 : 72;
    if (!c) {
        c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:rid];
        c.backgroundColor = UIColor.clearColor;
        UIImageView *iv = [UIImageView new]; iv.tag = 1;
        iv.userInteractionEnabled = YES;
        [iv addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_thumbTap:)]];
        iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; iv.layer.cornerRadius = 10;
        iv.backgroundColor = UIColor.tertiarySystemFillColor;
        UILabel *num = [UILabel new], *pics = [UILabel new]; num.tag = 2; pics.tag = 3;
        for (UILabel *bl in @[ num, pics ]) {
            bl.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightSemibold]; bl.textColor = UIColor.whiteColor;
            bl.backgroundColor = [UIColor colorWithWhite:0 alpha:0.6]; bl.layer.cornerRadius = 4; bl.clipsToBounds = YES;
            bl.textAlignment = NSTextAlignmentCenter; bl.translatesAutoresizingMaskIntoConstraints = NO;
            [iv addSubview:bl];
        }
        UILabel *title = [UILabel new]; title.tag = 4; title.numberOfLines = 2; title.font = [UIFont systemFontOfSize:14];
        title.textColor = [UIColor colorWithWhite:0.95 alpha:1];
        UILabel *state = [UILabel new]; state.tag = 5; state.font = [UIFont systemFontOfSize:11.5];
        state.lineBreakMode = NSLineBreakByTruncatingTail;
        state.userInteractionEnabled = YES;
        [state addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_postHistory:)]];
        [c addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_rowLong:)]];
        MVListingChips *chips = [MVListingChips new]; chips.tag = 10;
        MVListingBar *bar = [MVListingBar new]; bar.tag = 6; bar.showText = showText;
        NSArray *defs = @[ @[ @"photo", @"", @66, @"_allPhotos:" ], @[ @"dollarsign.circle", @"Giá", @64, @"_rowPrice:" ], @[ @"eye", @"Xem", @65, @"_rowView:" ],
                           @[ @"pencil", @"Sửa", @61, @"_rowEdit:" ], @[ @"arrow.down.to.line", @"Lưu", @62, @"_rowSave:" ], @[ @"trash", @"Xoá", @63, @"_rowDel:" ],
                           @[ @"square.and.arrow.up", @"", @67, @"_rowShare:" ], @[ @"ellipsis", @"", @68, @"_rowMore:" ],
                           @[ @"bubble.left", @"Bình luận", @69, @"_rowComment:" ] ];
        for (NSArray *d in defs) {
            UIButton *b = [bar addSym:d[0] title:d[1] tag:[d[2] integerValue] danger:[d[2] integerValue] == 63];
            [b addTarget:self action:NSSelectorFromString(d[3]) forControlEvents:UIControlEventTouchUpInside];
            if (b.tag == 70) [b addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_rowXoalogoLong:)]];
        }
        UIButton *pt = [bar addPaste];
        [pt addTarget:self action:@selector(_rowPasteText:) forControlEvents:UIControlEventTouchUpInside];
        [bar.heightAnchor constraintEqualToConstant:kMVBarH].active = YES;
        MVListingStrip *strip = [MVListingStrip new]; strip.tag = 7;
        [strip.heightAnchor constraintEqualToConstant:80].active = YES;
        __weak typeof(self) ws = self; __weak UITableViewCell *wc = c;
        strip.onTap = ^(NSUInteger k) {
            __strong typeof(ws) s = ws; if (!s || !wc) return;
            NSDictionary *L = [s _listingFor:wc];
            MVItem *photo = L[@"img"] ?: ([L[@"text"] imageCount] ? L[@"text"] : nil);
            if (photo) [MVImageViewer presentForItem:photo from:s index:k];
        };
        NSArray *rows = look == 1 ? @[ title, chips, state ] : @[ title, state, bar ];
        UIStackView *txt = [[UIStackView alloc] initWithArrangedSubviews:rows];
        txt.axis = UILayoutConstraintAxisVertical; txt.spacing = look == 1 ? 5 : 4; txt.alignment = UIStackViewAlignmentFill;
        if (look == 1) [txt setCustomSpacing:6 afterView:chips];
        UIView *top = [UIView new];
        for (UIView *v in @[ iv, txt ]) { v.translatesAutoresizingMaskIntoConstraints = NO; [top addSubview:v]; }
        NSArray *outerRows = look == 1 ? @[ top, bar, strip ] : @[ top, strip ];
        UIStackView *outer = [[UIStackView alloc] initWithArrangedSubviews:outerRows];
        outer.axis = UILayoutConstraintAxisVertical; outer.spacing = 8;
        outer.translatesAutoresizingMaskIntoConstraints = NO;
        [c.contentView addSubview:outer];
        UILayoutGuide *m = c.contentView.layoutMarginsGuide;
        NSLayoutConstraint *bot = [outer.bottomAnchor constraintEqualToAnchor:c.contentView.bottomAnchor constant:-10];
        bot.priority = UILayoutPriorityDefaultHigh;
        [NSLayoutConstraint activateConstraints:@[
            [outer.leadingAnchor constraintEqualToAnchor:m.leadingAnchor], [outer.trailingAnchor constraintEqualToAnchor:m.trailingAnchor],
            [outer.topAnchor constraintEqualToAnchor:c.contentView.topAnchor constant:10], bot,
            [iv.leadingAnchor constraintEqualToAnchor:top.leadingAnchor], [iv.topAnchor constraintEqualToAnchor:top.topAnchor],
            [iv.widthAnchor constraintEqualToConstant:side], [iv.heightAnchor constraintEqualToConstant:side],
            [iv.bottomAnchor constraintLessThanOrEqualToAnchor:top.bottomAnchor],
            [top.heightAnchor constraintGreaterThanOrEqualToConstant:side],
            [txt.leadingAnchor constraintEqualToAnchor:iv.trailingAnchor constant:10],
            [txt.trailingAnchor constraintEqualToAnchor:top.trailingAnchor],
            [txt.topAnchor constraintEqualToAnchor:top.topAnchor],
            [txt.bottomAnchor constraintLessThanOrEqualToAnchor:top.bottomAnchor],
            [num.leadingAnchor constraintEqualToAnchor:iv.leadingAnchor constant:4], [num.topAnchor constraintEqualToAnchor:iv.topAnchor constant:4],
            [num.heightAnchor constraintEqualToConstant:15], [num.widthAnchor constraintGreaterThanOrEqualToConstant:20],
            [pics.trailingAnchor constraintEqualToAnchor:iv.trailingAnchor constant:-4], [pics.bottomAnchor constraintEqualToAnchor:iv.bottomAnchor constant:-4],
            [pics.heightAnchor constraintEqualToConstant:15], [pics.widthAnchor constraintGreaterThanOrEqualToConstant:32],
        ]];
    }
    UIImageView *iv = [c.contentView viewWithTag:1];
    UILabel *num = [iv viewWithTag:2], *pics = [iv viewWithTag:3];
    UILabel *title = [c.contentView viewWithTag:4], *state = [c.contentView viewWithTag:5];
    MVListingChips *chips = [c.contentView viewWithTag:10];
    MVListingBar *bar = [c.contentView viewWithTag:6];
    MVListingStrip *strip = [c.contentView viewWithTag:7];

    NSDictionary *L = self.listings[ip.row];
    MVItem *text = L[@"text"], *img = L[@"img"];
    MVItem *photo = img ?: (text.imageCount ? text : nil);
    NSUInteger photos = photo.imageCount;
    NSUInteger number = [self _numberOf:L];
    num.text = [NSString stringWithFormat:@" %lu ", (unsigned long)number];
    pics.text = photos ? [NSString stringWithFormat:@" %lu ảnh ", (unsigned long)photos] : nil;
    pics.hidden = !photos;
    NSString *tt = text ? MVListingCleanTitle([MVFBListingPickController _fullFirstLine:text]) : @"(chỉ có ảnh)";
    if (!self.folder) {
        MVFolder *lf = [self _folderOf:L];
        if (lf.name.length) tt = [NSString stringWithFormat:@"📁 %@ · %@", lf.name, tt];
    }
    title.text = tt;
    NSDate *when = ([UD dictionaryForKey:kPostedKey] ?: @{})[(text ?: img).uid];
    NSUInteger posts = (text ?: img).postLog.count;
    NSString *st = when ? [NSString stringWithFormat:@"%@ · đăng %lu lần", MVFBAgo(when), (unsigned long)MAX(posts, 1)] : @"chưa đăng";
    NSUInteger pick = gSendMode ? MVFBSendIndex(L) : gBatchPick ? MVFBBatchIndex(L) : NSNotFound;
    if (pick != NSNotFound) st = [NSString stringWithFormat:gSendMode ? @"📨 căn %lu · %@" : @"🚀 bài %lu · %@", (unsigned long)pick + 1, st];
    c.accessoryType = pick != NSNotFound ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    NSMutableAttributedString *as = [MVListingStatus(when, when ? MAX(posts, 1) : 0, st) mutableCopy];
    if (look == 2 && text) {
        NSAttributedString *sp = MVListingSpecsMuted(text, [UIFont systemFontOfSize:11.5]);
        if (sp.length) {
            [as appendAttributedString:[[NSAttributedString alloc] initWithString:@" · " attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:11.5], NSForegroundColorAttributeName: [UIColor colorWithWhite:0.42 alpha:1] }]];
            [as appendAttributedString:sp];
        }
    }
    state.attributedText = as;
    [chips showItem:text];
    chips.hidden = look != 1 || !text;
    [bar viewWithTag:61].hidden = !text;
    [bar viewWithTag:64].hidden = !text || ![MVPriceChange mainPriceOfText:text.text];
    [bar viewWithTag:65].hidden = !text;
    [bar viewWithTag:62].hidden = photos == 0;
    [bar viewWithTag:66].hidden = photos == 0;
    [bar viewWithTag:70].hidden = photos == 0;
    [bar viewWithTag:69].hidden = photos == 0 || gBatchPick;
    BOOL opened = photo.uid && [_open containsObject:photo.uid];
    [bar setTitle:[NSString stringWithFormat:opened ? @"%lu ▴" : @"%lu", (unsigned long)photos] forTag:66];
    [bar setNeedsLayout];
    BOOL showStrip = photos > 0 && opened;
    strip.hidden = !showStrip;
    if (showStrip) [strip showItem:photo]; else [strip showItem:nil];
    NSString *key = photo.uid;
    UIImage *cached = photo ? MVListingThumbCached(photo) : nil;
    iv.image = cached;
    c.accessibilityIdentifier = key;
    if (photo && !cached) [self _loadThumb:photo key:key cell:c tries:0];
    return c;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    BOOL stripMode = [self _strip];
    NSInteger look = MVListingLook();
    if (!stripMode && look) return [self _lookCell:tv ip:ip look:look];
    NSString *rid = stripMode ? @"S" : @"L";
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:rid];
    UIImageView *iv; UILabel *num, *pics, *title, *state;
    if (!c) {
        c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:rid];
        iv = [UIImageView new]; iv.tag = 1;
        iv.userInteractionEnabled = YES;   // chạm ảnh: xem ảnh to
        [iv addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_thumbTap:)]];
        iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; iv.layer.cornerRadius = 8;
        iv.backgroundColor = UIColor.tertiarySystemFillColor;
        num = [UILabel new]; num.tag = 2; pics = [UILabel new]; pics.tag = 3;
        for (UILabel *bl in @[ num, pics ]) {
            bl.font = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold]; bl.textColor = UIColor.whiteColor;
            bl.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55]; bl.layer.cornerRadius = 5; bl.clipsToBounds = YES;
            bl.textAlignment = NSTextAlignmentCenter; bl.translatesAutoresizingMaskIntoConstraints = NO;
            [iv addSubview:bl];
        }
        title = [UILabel new]; title.tag = 4; title.numberOfLines = 2; title.font = [UIFont systemFontOfSize:14.5];
        state = [UILabel new]; state.tag = 5; state.font = [UIFont systemFontOfSize:12];
        state.lineBreakMode = NSLineBreakByTruncatingTail;
        [c addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_rowLong:)]];   // nhấn giữ: menu đầy đủ như Yêu thích
        state.userInteractionEnabled = YES;   // chạm "📣 N lần": lịch sử đăng
        [state addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_postHistory:)]];
        // hàng nút 1 dòng, không nền: 🖼 N · 💰 Giá · 📄 Xem · ✏️ Sửa · ⬇ Lưu · 🗑 Xoá
        UIStackView *acts = [UIStackView new]; acts.tag = 6; acts.axis = UILayoutConstraintAxisHorizontal; acts.alignment = UIStackViewAlignmentCenter;
        NSMutableArray *defs = [NSMutableArray arrayWithArray:@[ @[ @"💰 Giá", UIColor.systemYellowColor, @"_rowPrice:", @64 ], @[ @"📄 Xem", UIColor.labelColor, @"_rowView:", @65 ],
                           @[ @"✏️ Sửa", UIColor.systemBlueColor, @"_rowEdit:", @61 ], @[ @"⬇ Lưu", UIColor.systemGreenColor, @"_rowSave:", @62 ],
                           @[ @"🗑 Xoá", UIColor.systemRedColor, @"_rowDel:", @63 ] ]];
        if (!stripMode) [defs insertObject:@[ @"🖼", [UIColor colorWithRed:0.52 green:0.72 blue:0.92 alpha:1], @"_allPhotos:", @66 ] atIndex:0];
        acts.spacing = 0;
        acts.distribution = UIStackViewDistributionFillEqually;
        BOOL first = YES;
        for (NSArray *d in defs) {
            UIButton *bt = [UIButton buttonWithType:UIButtonTypeSystem];
            bt.tag = [d[3] integerValue];
            [bt setTitle:d[0] forState:UIControlStateNormal];
            MVListingStyleButton(bt, d[1], !first);
            first = NO;
            [bt.heightAnchor constraintEqualToConstant:24].active = YES;
            [bt addTarget:self action:NSSelectorFromString(d[2]) forControlEvents:UIControlEventTouchUpInside];
            [acts addArrangedSubview:bt];
        }
        UIStackView *txt = [[UIStackView alloc] initWithArrangedSubviews:@[ title, state, acts ]];
        txt.axis = UILayoutConstraintAxisVertical; txt.spacing = 4;
        txt.tag = 8;
        MVListingStrip *strip = [MVListingStrip new]; strip.tag = 7;
        [strip.heightAnchor constraintEqualToConstant:80].active = YES;
        __weak typeof(self) ws = self; __weak UITableViewCell *wc = c;
        strip.onTap = ^(NSUInteger k) {
            __strong typeof(ws) s = ws; if (!s || !wc) return;
            NSDictionary *L = [s _listingFor:wc];
            MVItem *photo = L[@"img"] ?: ([L[@"text"] imageCount] ? L[@"text"] : nil);
            if (photo) [MVImageViewer presentForItem:photo from:s index:k];
        };
        UIView *top = [UIView new];
        for (UIView *v in stripMode ? @[ txt ] : @[ iv, txt ]) { v.translatesAutoresizingMaskIntoConstraints = NO; [top addSubview:v]; }
        UIStackView *outer = [[UIStackView alloc] initWithArrangedSubviews:stripMode ? @[ strip, top ] : @[ top, strip ]];
        outer.axis = UILayoutConstraintAxisVertical; outer.spacing = 7; outer.tag = 9;
        outer.translatesAutoresizingMaskIntoConstraints = NO;
        [c.contentView addSubview:outer];
        UILayoutGuide *m = c.contentView.layoutMarginsGuide;
        NSLayoutConstraint *bot = [outer.bottomAnchor constraintEqualToAnchor:c.contentView.bottomAnchor constant:-9];
        bot.priority = UILayoutPriorityDefaultHigh;
        NSMutableArray *cs = [NSMutableArray arrayWithArray:@[
            [outer.leadingAnchor constraintEqualToAnchor:m.leadingAnchor], [outer.trailingAnchor constraintEqualToAnchor:m.trailingAnchor],
            [outer.topAnchor constraintEqualToAnchor:c.contentView.topAnchor constant:9], bot,
            [txt.trailingAnchor constraintEqualToAnchor:top.trailingAnchor],
            [txt.topAnchor constraintEqualToAnchor:top.topAnchor],
            [txt.bottomAnchor constraintLessThanOrEqualToAnchor:top.bottomAnchor],
        ]];
        if (stripMode) {
            [cs addObjectsFromArray:@[ [txt.leadingAnchor constraintEqualToAnchor:top.leadingAnchor], [txt.bottomAnchor constraintEqualToAnchor:top.bottomAnchor] ]];
        } else {
            [cs addObjectsFromArray:@[
                [iv.leadingAnchor constraintEqualToAnchor:top.leadingAnchor], [iv.topAnchor constraintEqualToAnchor:top.topAnchor],
                [iv.widthAnchor constraintEqualToConstant:80], [iv.heightAnchor constraintEqualToConstant:80],
                [iv.bottomAnchor constraintLessThanOrEqualToAnchor:top.bottomAnchor],
                [top.heightAnchor constraintGreaterThanOrEqualToConstant:80],
                [num.leadingAnchor constraintEqualToAnchor:iv.leadingAnchor constant:4], [num.topAnchor constraintEqualToAnchor:iv.topAnchor constant:4],
                [num.heightAnchor constraintEqualToConstant:16], [num.widthAnchor constraintGreaterThanOrEqualToConstant:22],
                [pics.trailingAnchor constraintEqualToAnchor:iv.trailingAnchor constant:-4], [pics.bottomAnchor constraintEqualToAnchor:iv.bottomAnchor constant:-4],
                [pics.heightAnchor constraintEqualToConstant:16], [pics.widthAnchor constraintGreaterThanOrEqualToConstant:34],
                [txt.leadingAnchor constraintEqualToAnchor:iv.trailingAnchor constant:9],
            ]];
        }
        [NSLayoutConstraint activateConstraints:cs];
    }
    iv = [c.contentView viewWithTag:1]; num = [iv viewWithTag:2]; pics = [iv viewWithTag:3];
    title = [c.contentView viewWithTag:4]; state = [c.contentView viewWithTag:5];
    MVListingStrip *strip = [c.contentView viewWithTag:7];

    NSDictionary *L = self.listings[ip.row];
    MVItem *text = L[@"text"], *img = L[@"img"];
    MVItem *photo = img ?: (text.imageCount ? text : nil);
    NSUInteger photos = photo.imageCount;
    NSUInteger number = [self _numberOf:L];
    num.text = [NSString stringWithFormat:@" %lu ", (unsigned long)number];
    pics.text = photos ? [NSString stringWithFormat:@" %lu ảnh ", (unsigned long)photos] : nil;
    pics.hidden = !photos;
    NSString *tt = text ? [MVFBListingPickController _fullFirstLine:text] : @"(chỉ có ảnh)";
    if (stripMode) tt = [NSString stringWithFormat:@"%lu. %@", (unsigned long)number, tt];
    if (!self.folder) {                                  // kết quả tìm: ghi thư mục ở đầu
        MVFolder *lf = [self _folderOf:L];
        if (lf.name.length) tt = [NSString stringWithFormat:@"📁 %@ · %@", lf.name, tt];
    }
    title.text = tt;
    NSDate *when = ([UD dictionaryForKey:kPostedKey] ?: @{})[(text ?: img).uid];
    NSInteger days = MAX(MVFBInt(@"fbmRepostDays", 3), 1);
    BOOL recent = when && -when.timeIntervalSinceNow < days * 86400.0;
    NSString *stTxt = when ? [@"✓ " stringByAppendingString:MVFBAgo(when)] : @"chưa đăng";
    UIColor *stCol = recent ? UIColor.systemGreenColor : UIColor.secondaryLabelColor;
    NSUInteger pick = gSendMode ? MVFBSendIndex(L) : gBatchPick ? MVFBBatchIndex(L) : NSNotFound;
    if (pick != NSNotFound) {
        stTxt = [NSString stringWithFormat:gSendMode ? @"📨 căn %lu · %@" : @"🚀 bài %lu · %@", (unsigned long)pick + 1, stTxt];
        stCol = UIColor.systemBlueColor;
    }
    c.accessoryType = pick != NSNotFound ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    {   // trạng thái · 📣 số lần đăng (cam khi ≥ 10) · giá · m² · tầng · PN — chữ màu, không nền
        NSUInteger posts = (text ?: img).postLog.count;
        NSMutableAttributedString *as = [[NSMutableAttributedString alloc] initWithString:stTxt
            attributes:@{ NSFontAttributeName: state.font, NSForegroundColorAttributeName: stCol }];
        UIColor *bc = posts >= 10 ? UIColor.systemOrangeColor : posts ? [UIColor colorWithRed:0.52 green:0.72 blue:0.92 alpha:1] : UIColor.secondaryLabelColor;
        [as appendAttributedString:[[NSAttributedString alloc] initWithString:@"  ·  " attributes:@{ NSFontAttributeName: state.font, NSForegroundColorAttributeName: [UIColor colorWithWhite:0.4 alpha:1] }]];
        [as appendAttributedString:[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"📣 %lu", (unsigned long)posts]
            attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold], NSForegroundColorAttributeName: bc }]];
        if (text) [as appendAttributedString:MVListingSpecs(text, state.font)];
        state.attributedText = as;
    }
    UIView *acts = [c.contentView viewWithTag:6];
    [acts viewWithTag:61].hidden = !text;          // Sửa: cần tin chữ
    [acts viewWithTag:64].hidden = !text || ![MVPriceChange mainPriceOfText:text.text];   // Giá: tin có ghi giá
    [acts viewWithTag:65].hidden = !text;
    [acts viewWithTag:62].hidden = photos == 0;    // Lưu ảnh: cần có ảnh
    UIButton *all = (UIButton *)[acts viewWithTag:66];
    all.hidden = photos == 0;
    BOOL opened = photo.uid && [_open containsObject:photo.uid];
    [all setTitle:[NSString stringWithFormat:opened ? @"🖼 %lu ▴" : @"🖼 %lu", (unsigned long)photos] forState:UIControlStateNormal];
    BOOL showStrip = photos > 0 && (stripMode || opened);
    strip.hidden = !showStrip;
    if (showStrip) [strip showItem:photo]; else [strip showItem:nil];

    NSString *key = photo.uid;
    UIImage *cached = photo ? MVListingThumbCached(photo) : nil;
    iv.image = cached;
    c.accessibilityIdentifier = key;
    if (photo && !cached && !stripMode) [self _loadThumb:photo key:key cell:c tries:0];
    return c;
}

// ảnh nhỏ do SpringBoard chép sang có thể tới chậm vài giây sau khi mở: chưa có thì thử lại
- (void)_loadThumb:(MVItem *)photo key:(NSString *)key cell:(UITableViewCell *)c tries:(NSUInteger)tries {
    __weak UITableViewCell *wc = c;
    MVListingThumbLoad(photo, ^(UIImage *img) {
        UITableViewCell *cc = wc;
        if (cc && [cc.accessibilityIdentifier isEqualToString:key]) ((UIImageView *)[cc.contentView viewWithTag:1]).image = img;
    });
}

- (NSDictionary *)_listingFor:(UIView *)v {
    while (v && ![v isKindOfClass:UITableViewCell.class]) v = v.superview;
    NSIndexPath *ip = v ? [self.tableView indexPathForCell:(UITableViewCell *)v] : nil;
    return ip && ip.row < (NSInteger)self.listings.count ? self.listings[ip.row] : nil;
}

- (void)_postHistory:(UITapGestureRecognizer *)g {
    NSDictionary *L = [self _listingFor:g.view];
    MVItem *it = L[@"text"] ?: L[@"img"];
    if (!it) return;
    NSArray<NSDate *> *log = it.postLog ?: @[];
    NSInteger week = 0;
    for (NSDate *d in log) if (-d.timeIntervalSinceNow < 7 * 86400) week++;
    NSDateFormatter *df = [NSDateFormatter new]; df.dateFormat = @"dd/MM HH:mm";
    NSMutableString *m = [NSMutableString stringWithFormat:@"%lu lần · 7 ngày qua: %ld lần\n", (unsigned long)log.count, (long)week];
    NSUInteger shown = 0;
    for (NSDate *d in log.reverseObjectEnumerator) { if (++shown > 12) { [m appendFormat:@"\n… %lu lần trước", (unsigned long)(log.count - 12)]; break; } [m appendFormat:@"\n%@", [df stringFromDate:d]]; }
    if (!log.count) [m appendString:@"\nChưa đăng lần nào (tính khi đăng bằng FBMagic, hoặc Gửi căn / Gửi HD trong app Facebook)"];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"📣 Đã đăng %lu lần", (unsigned long)log.count]
                                                               message:m preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) ws = self;
    if (log.count) {
        [a addAction:[UIAlertAction actionWithTitle:@"− 1 (đếm nhầm)" style:UIAlertActionStyleDefault handler:^(id _) {
            [[MVStore shared] setFacebookPostLog:[log subarrayWithRange:NSMakeRange(0, log.count - 1)] forItem:it]; [ws.tableView reloadData]; }]];
        [a addAction:[UIAlertAction actionWithTitle:@"Đặt lại 0" style:UIAlertActionStyleDestructive handler:^(id _) {
            [[MVStore shared] setFacebookPostLog:@[] forItem:it]; [ws.tableView reloadData]; }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"+ 1 (đăng tay)" style:UIAlertActionStyleDefault handler:^(id _) {
        [[MVStore shared] logFacebookPostForItem:it]; [ws.tableView reloadData]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_thumbTap:(UITapGestureRecognizer *)g {
    NSDictionary *L = [self _listingFor:g.view];
    MVItem *t = L[@"text"], *img = L[@"img"];
    MVItem *photo = img ?: (t.imageCount ? t : nil);
    if (!photo) { [self tableView:self.tableView didSelectRowAtIndexPath:[self.tableView indexPathForCell:(UITableViewCell *)[self _cellOf:g.view]]]; return; }
    [MVImageViewer presentForItem:photo from:self];
}
- (UIView *)_cellOf:(UIView *)v { while (v && ![v isKindOfClass:UITableViewCell.class]) v = v.superview; return v; }

- (void)_rowView:(UIButton *)b {
    NSDictionary *L = [self _listingFor:b];
    MVItem *t = L[@"text"];
    if (!t) return;
    __weak typeof(self) ws = self;
    NSIndexPath *ip = [self.tableView indexPathForCell:(UITableViewCell *)[self _cellOf:b]];
    [MVTextViewer showItem:t from:self paste:^{   // Dán = như chạm căn
        __strong typeof(ws) s = ws; if (s && ip) [s tableView:s.tableView didSelectRowAtIndexPath:ip];
    }];
}

- (void)_rowShare:(UIButton *)b {
    NSDictionary *L = [self _listingFor:b];
    MVItem *t = L[@"text"] ?: L[@"img"];
    if (!t) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [MVClipList shareItem:t];
}
- (void)_rowXoalogo:(UIButton *)b {   // ✨ sửa ảnh bằng XoalogoHTPN · nhấn giữ: lấy lại ảnh gốc
    NSDictionary *L = [self _listingFor:b];
    MVListingSendXoalogo(L[@"img"] ?: L[@"text"]);
}
- (void)_rowXoalogoLong:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    NSDictionary *L = [self _listingFor:g.view];
    MVListingRestoreOrig(L[@"img"] ?: L[@"text"]);
}
- (void)_rowMore:(UIButton *)b { [self _rowMenuFor:b]; }   // ⋯ = menu đầy đủ như nhấn giữ

- (void)_rowLong:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    [self _rowMenuFor:g.view];
}
- (void)_rowMenuFor:(UIView *)v {
    NSDictionary *L = [self _listingFor:v];
    MVItem *t = L[@"text"], *img = L[@"img"];
    if (!t && !img) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    __weak typeof(self) ws = self;
    [MVClipList showItemMenu:t ?: img photo:img from:self changed:^{
        __strong typeof(ws) s = ws; if (!s) return;
        NSArray *items = [MVStore shared].items;
        if (![items containsObject:t ?: img]) {   // đã xoá: bỏ căn khỏi danh sách
            NSMutableArray *ls = [s.listings mutableCopy]; [ls removeObject:L]; s.listings = ls;
            NSMutableArray *al = [s.all mutableCopy]; [al removeObject:L]; s.all = al;
        }
        [s.tableView reloadData];
    }];
}

// "Dán chữ": đóng bảng, chỉ dán chữ của tin (chạy script nếu có), không ảnh, không tự tích nhóm
- (void)_rowPasteText:(UIButton *)b {
    NSDictionary *L = [self _listingFor:b];
    MVItem *t = L[@"text"];
    if (!t.text.length) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [self dismissViewControllerAnimated:YES completion:^{ [MVFBPicker _pasteTextOnly:L]; }];
}

// 💬 Bình luận: đóng bảng, dán chữ (đầy đủ / ngắn) rồi tự dán 1 ảnh ghép tất cả ảnh vào ô đang gõ
- (void)_rowComment:(UIButton *)b {
    NSDictionary *L = [self _listingFor:b];
    if (!L) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [self dismissViewControllerAnimated:YES completion:^{ [MVFBPicker _commentListing:L]; }];
}

- (void)_rowPrice:(UIButton *)b {
    MVItem *t = [self _listingFor:b][@"text"];
    if (t) [MVPriceChange presentForItem:t from:self];
}

- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self.tableView reloadData]; }   // sau Đổi giá / Sửa

- (void)_rowEdit:(UIButton *)b {
    NSDictionary *L = [self _listingFor:b];
    MVItem *t = L[@"text"];
    if (!t) return;
    __weak typeof(self) ws = self;
    [MVEditorController presentInOwnWindowWithText:t.text ?: @"" onSave:^(NSString *nt) {
        if (!nt || [nt isEqualToString:t.text]) return;
        [[MVStore shared] updateItem:t text:nt];
        [ws.tableView reloadData];
        [MVToast showMessage:@"✏️ Đã lưu nội dung"];
    } onCancel:nil];
}

- (void)_rowSave:(UIButton *)b {
    NSDictionary *L = [self _listingFor:b];
    MVItem *t = L[@"text"], *img = L[@"img"];
    MVItem *photo = img ?: (t.imageCount ? t : nil);
    if (!photo) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [[MVStore shared] savePhotosOfItems:@[ photo ] indexes:@[ NSNull.null ]];
}

- (void)_rowDel:(UIButton *)b {
    NSDictionary *L = [self _listingFor:b];
    if (!L) return;
    MVItem *t = L[@"text"], *img = L[@"img"];
    NSString *name = t ? [MVFBListingPickController _fullFirstLine:t] : @"căn chỉ có ảnh";
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Xoá tin này?"
        message:[NSString stringWithFormat:@"%@\n\nChữ và ảnh vào Thùng rác (giữ 7 ngày, lấy lại được).", name] preferredStyle:UIAlertControllerStyleActionSheet];
    a.popoverPresentationController.sourceView = b;
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) ws = self;
    NSIndexPath *delIP = [self.tableView indexPathForCell:(UITableViewCell *)[self _cellOf:b]];
    [a addAction:[UIAlertAction actionWithTitle:@"🗑 Xoá tin" style:UIAlertActionStyleDestructive handler:^(id _) {
        NSMutableArray *del = [NSMutableArray array];
        if (t) [del addObject:t];
        if (img && img != t) [del addObject:img];
        [[MVStore shared] deleteItems:del];
        __strong typeof(ws) s = ws; if (!s) return;
        NSMutableArray *ls = [s.listings mutableCopy]; [ls removeObject:L]; s.listings = ls;
        NSMutableArray *al = [s.all mutableCopy]; [al removeObject:L]; s.all = al;
        if (gSendMode) { NSUInteger k = MVFBSendIndex(L); if (k != NSNotFound) [gSendSel removeObjectAtIndex:k]; [s _sendButton]; }
        if (gBatchPick) { NSUInteger k = MVFBBatchIndex(L); if (k != NSNotFound) [gBatchSel removeObjectAtIndex:k]; [s _batchButton]; }
        if (delIP && delIP.row < [s.tableView numberOfRowsInSection:delIP.section]
            && [s.tableView numberOfRowsInSection:delIP.section] == (NSInteger)s.listings.count + 1)
            [s.tableView deleteRowsAtIndexPaths:@[ delIP ] withRowAnimation:UITableViewRowAnimationFade];   // các tin dưới dồn lên
        else [s.tableView reloadData];
        [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
        [MVToast showMessage:@"🗑 Đã xoá (vào Thùng rác 7 ngày)"];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSDictionary *L = self.listings[ip.row];
    MVFolder *f = [self _folderOf:L];
    if (gSendMode) {                                                // Gửi căn: tích / bỏ tích (thứ tự tích = thứ tự gửi)
        NSUInteger k = MVFBSendIndex(L);
        if (k != NSNotFound) [gSendSel removeObjectAtIndex:k];
        else { if (!gSendSel) gSendSel = [NSMutableArray array]; [gSendSel addObject:@{ @"L": L, @"uid": MVFBKey(L) }]; }
        [[UISelectionFeedbackGenerator new] selectionChanged];
        [tv reloadData];
        [self _sendButton];
        return;
    }
    if (gBatchPick) {                                               // 🚀 Nhiều bài: tích / bỏ tích
        NSUInteger k = MVFBBatchIndex(L);
        if (k != NSNotFound) [gBatchSel removeObjectAtIndex:k];
        else if (gBatchSel.count >= kBatchMax) { [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeWarning]; return; }
        else {
            MVItem *t = L[@"text"];
            MVFolder *par = f.parentID ? [[MVStore shared] folderWithID:f.parentID] : nil;
            [gBatchSel addObject:@{ @"L": L, @"folder": f, @"uid": MVFBKey(L),
                                    @"title": t ? [MVFBPicker _firstLine:t] : @"(chỉ có ảnh)",
                                    @"fname": par ? [NSString stringWithFormat:@"%@ › %@", par.name, f.name] : (f.name ?: @"") }];
        }
        [[UISelectionFeedbackGenerator new] selectionChanged];
        [tv reloadData];
        [self _batchButton];
        return;
    }
    [self dismissViewControllerAnimated:YES completion:^{
        [MVFBPicker _guard:L then:^{ [MVFBPicker _pasteListing:L folder:f]; }];
    }];
}
@end

@implementation UIResponder (MVFBCapture)
- (void)mvfb_capture:(id)sender { gFBResponder = self; }
@end


// ============================================================================
// Claude AI viết lại tin (gọi Claude API ngay trong Facebook)
// ============================================================================
static NSString *const kAICacheKey = @"FBMagicAICache";   // uid -> {src, variants[]} (bản viết sẵn)
static NSString *const kAIErrKey   = @"FBMagicAIError";   // lỗi gần nhất (hiện ở bảng đầu)

// kb = nút AI trên bàn phím / Sổ khách (chọn AI riêng, "kbAIProvider"); không = FBMagic tự viết khi dán tin
static BOOL MVAIGeminiFor(NSDictionary *st, BOOL kb) {
    id v = kb ? (st[@"kbAIProvider"] ?: st[@"fbmAIProvider"]) : st[@"fbmAIProvider"];
    return [v integerValue] == 1;
}
static NSString *MVAINameFor(BOOL kb) {
    NSDictionary *st = MVFBSettings();
    if (!st[@"fbmAIProvider"]) {   // SpringBoard / chưa có bản chụp: đọc thẳng cài đặt
        CFPropertyListRef v = CFPreferencesCopyAppValue(kb ? CFSTR("kbAIProvider") : CFSTR("fbmAIProvider"), CFSTR("com.htpn.copyhtpn"));
        if (!v && kb) v = CFPreferencesCopyAppValue(CFSTR("fbmAIProvider"), CFSTR("com.htpn.copyhtpn"));
        NSNumber *n = v ? CFBridgingRelease(v) : nil;
        return [n respondsToSelector:@selector(integerValue)] && n.integerValue == 1 ? @"Gemini" : @"Claude";
    }
    return MVAIGeminiFor(st, kb) ? @"Gemini" : @"Claude";
}
static NSString *MVAIName(void) { return MVAINameFor(NO); }
static BOOL MVAIHasKey(NSDictionary *st, BOOL kb) { return [st[MVAIGeminiFor(st, kb) ? @"fbmGeminiKey" : @"fbmAIKey"] length] > 10; }
static BOOL MVAIOn(void) {                     // FBMagic: cần bật công tắc + có khoá
    NSDictionary *st = MVFBSettings();
    return [st[@"fbmAIEnabled"] boolValue] && MVAIHasKey(st, NO);
}
static BOOL MVAIOnKB(void) { return MVAIHasKey(MVFBSettings(), YES); }   // nút AI: chỉ cần có khoá

static NSString *MVAIHash(NSString *t) { return [NSString stringWithFormat:@"%lu-%lu", (unsigned long)t.hash, (unsigned long)t.length]; }

static NSString *MVAISystemPrompt(void) {
    NSDictionary *st = MVFBSettings();
    NSArray *styles = @[
        @"Viết như một người bình thường tự đăng bài: câu ngắn, kể chuyện tự nhiên như đang nói với hàng xóm, không giật tít, không dùng từ quảng cáo (siêu phẩm, hot, giá sốc, cực rẻ...), ít emoji (0-2 cái), không gạch đầu dòng kiểu tin rao, có thể có một chi tiết đời thường lấy từ bản gốc. Xưng \"mình\".",
        @"Ngắn gọn, súc tích, gạch đầu dòng rõ ràng, bỏ câu thừa.",
        @"Sinh động, dùng nhiều emoji phù hợp ở đầu mỗi ý.",
        @"Đầy đủ chi tiết, gạch đầu dòng gọn gàng, rõ ràng từng mục (vị trí, diện tích, phòng, nội thất, giá, liên hệ).",
    ];
    NSInteger i = MIN(MAX([st[@"fbmAIStyle"] integerValue], 0), 3);
    NSString *tags = [st[@"fbmAIHashtags"] boolValue]
        ? @"Cuối bài thêm 3-5 hashtag tiếng Việt không dấu về khu vực và loại nhà (vd #HaDong #ChoThueChungCu)."
        : @"Không thêm hashtag.";
    NSString *cmd = [st[@"fbmAICmd"] isKindOfClass:NSString.class]
        ? [st[@"fbmAICmd"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : @"";   // lệnh riêng (Cài đặt)
    return [NSString stringWithFormat:
        @"Bạn viết lại tin đăng cho thuê nhà bằng tiếng Việt để đăng Facebook.\n"
        @"QUY TẮC BẮT BUỘC:\n"
        @"1. Giữ CHÍNH XÁC mọi con số và thông tin: giá, diện tích, số phòng ngủ/WC, số tầng, tên dự án, tên đường, khu vực, nội thất, số điện thoại (viết số điện thoại y hệt bản gốc).\n"
        @"2. Không bịa thêm tiện ích, thông tin hay lời hứa không có trong bản gốc. Không bỏ thông tin nào. "
        @"Không tự thêm các chữ \"chính chủ\", \"miễn trung gian\", \"không qua môi giới\", \"nhà mình cho thuê\" nếu bản gốc không ghi.\n"
        @"%@"
        @"Chỉ trả về nội dung bài đăng, không giải thích, không lời chào.",
        cmd.length
          ? [NSString stringWithFormat:@"3. Không dùng markdown (không **, không #tiêu đề).\n4. %@\nYÊU CẦU RIÊNG CỦA NGƯỜI DÙNG (làm đúng theo, ưu tiên hơn cách viết mặc định nhưng vẫn giữ quy tắc 1-2): %@\n", tags, cmd]
          : [NSString stringWithFormat:@"3. Đổi câu mở đầu, cách diễn đạt, thứ tự câu trong từng phần và emoji để bài khác bản gốc rõ rệt nhưng vẫn tự nhiên.\n"
                                       @"4. Độ dài tương đương bản gốc. Không dùng markdown (không **, không #tiêu đề).\n5. %@ %@\n", styles[i], tags]];
}

// Các con số trong bản gốc mà bản AI làm mất (số điện thoại so theo dãy chữ số, +84 = 0;
// bỏ qua số nằm trong hashtag vì chỉ là nhắc lại). Rỗng = đủ.
static NSArray<NSString *> *MVAIMissing(NSString *orig, NSString *out) {
    NSString *(^digits)(NSString *) = ^NSString *(NSString *x) {
        return [[x componentsSeparatedByCharactersInSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet] componentsJoinedByString:@""];
    };
    NSString *(^phone)(NSString *) = ^NSString *(NSString *d) {   // 84xxxxxxxxx -> 0xxxxxxxxx
        return (d.length == 11 && [d hasPrefix:@"84"]) ? [@"0" stringByAppendingString:[d substringFromIndex:2]] : d;
    };
    NSString *outDigits = digits(out);
    NSRegularExpression *tagRe = [NSRegularExpression regularExpressionWithPattern:@"#[^\\s#]+" options:0 error:nil];
    NSMutableIndexSet *tagged = [NSMutableIndexSet indexSet];
    for (NSTextCheckingResult *m in [tagRe matchesInString:orig options:0 range:NSMakeRange(0, orig.length)]) {
        NSString *tag = [orig substringWithRange:m.range];
        if ([tag rangeOfCharacterFromSet:NSCharacterSet.letterCharacterSet].location != NSNotFound
            && [out containsString:[tag substringFromIndex:1]]) continue;   // mã tin (#NHT…) vẫn phải giữ
        if ([tag rangeOfString:@"^#[A-Za-z]+\\d*[A-Za-z]*$" options:NSRegularExpressionSearch].location != NSNotFound
            && digits(tag).length <= 2) [tagged addIndexesInRange:m.range];
    }
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"\\d+(?:[.,]\\d+)?" options:0 error:nil];
    NSMutableArray *miss = [NSMutableArray array];
    for (NSTextCheckingResult *m in [re matchesInString:orig options:0 range:NSMakeRange(0, orig.length)]) {
        if ([tagged containsIndex:m.range.location]) continue;
        NSString *tok = [orig substringWithRange:m.range];
        NSString *alt = [tok containsString:@"."] ? [tok stringByReplacingOccurrencesOfString:@"." withString:@","]
                                                  : [tok stringByReplacingOccurrencesOfString:@"," withString:@"."];
        if ([out containsString:tok] || [out containsString:alt]) continue;
        NSString *d = digits(tok);
        if (d.length >= 3 && ([outDigits containsString:d] || [phone(outDigits) containsString:phone(d)]
                              || [[outDigits stringByReplacingOccurrencesOfString:@"84" withString:@"0"] containsString:phone(d)])) continue;
        if (d.length >= 9 && [outDigits containsString:phone(d)]) continue;
        if (![miss containsObject:tok]) [miss addObject:tok];
    }
    return miss;
}
static BOOL MVAIValid(NSString *orig, NSString *out) {
    if (out.length < orig.length * 0.25) return NO;
    return MVAIMissing(orig, out).count == 0;
}

// Chi phí Claude ước tính trên máy (USD / 1 triệu token), cộng dồn theo ngày
static NSString *const kAIUsageKey = @"FBMagicAIUsage";   // "yyyy-MM-dd" -> {n, in, out, usd}
static NSString *MVAIDay(NSDate *d) { NSDateFormatter *f = [NSDateFormatter new]; f.dateFormat = @"yyyy-MM-dd"; return [f stringFromDate:d]; }

static void MVAIRecordUsage(NSString *model, NSDictionary *usage) {
    if (![usage isKindOfClass:NSDictionary.class]) return;
    BOOL haiku = [model containsString:@"haiku"];
    double inRate = haiku ? 0.10 : 2.0, outRate = haiku ? 0.50 : 10.0;
    if ([model hasPrefix:@"gemini"]) { BOOL pro = [model containsString:@"pro"]; inRate = pro ? 2.0 : 0.5; outRate = pro ? 12.0 : 3.0; }
    double tin = [usage[@"input_tokens"] doubleValue], tout = [usage[@"output_tokens"] doubleValue];
    double usd = (tin * inRate + tout * outRate) / 1e6;
    NSMutableDictionary *all = [([UD dictionaryForKey:kAIUsageKey] ?: @{}) mutableCopy];
    NSString *k = MVAIDay([NSDate date]);
    NSDictionary *d = all[k] ?: @{};
    all[k] = @{ @"n": @([d[@"n"] integerValue] + 1), @"in": @([d[@"in"] doubleValue] + tin),
                @"out": @([d[@"out"] doubleValue] + tout), @"usd": @([d[@"usd"] doubleValue] + usd) };
    // chỉ giữ 62 ngày gần nhất
    NSArray *keys = [all.allKeys sortedArrayUsingSelector:@selector(compare:)];
    for (NSUInteger i = 0; i + 62 < keys.count; i++) [all removeObjectForKey:keys[i]];
    [UD setObject:all forKey:kAIUsageKey];
}

static NSString *MVAIUsageLine(void) {
    NSDictionary *all = [UD dictionaryForKey:kAIUsageKey] ?: @{};
    NSString *today = MVAIDay([NSDate date]), *month = [today substringToIndex:7];
    double monthUSD = 0; NSInteger monthN = 0;
    for (NSString *k in all) if ([k hasPrefix:month]) { monthUSD += [all[k][@"usd"] doubleValue]; monthN += [all[k][@"n"] integerValue]; }
    NSDictionary *t = all[today] ?: @{};
    return [NSString stringWithFormat:@"✨ AI hôm nay: %ld lần viết · ~$%.3f\nTháng này: %ld lần · ~$%.2f (ước tính, số dư thật xem ở Console)",
            (long)[t[@"n"] integerValue], [t[@"usd"] doubleValue], (long)monthN, monthUSD];
}

static void MVAICallRawOpt(NSString *user, NSString *system, BOOL lowThink, int attempt, BOOL kb, void (^done)(NSString *out, NSString *err));
static void MVAICallRaw(NSString *user, NSString *system, BOOL kb, void (^done)(NSString *out, NSString *err)) {
    MVAICallRawOpt(user, system, YES, 0, kb, done);
}
// lowThink: Gemini nghĩ ít (nhanh hơn nhiều, viết tin không cần suy luận sâu); mẫu không nhận tham số này thì gửi lại không có
static void MVAICallRawOpt(NSString *user, NSString *system, BOOL lowThink, int attempt, BOOL kb, void (^done)(NSString *out, NSString *err)) {
    NSDictionary *st = MVFBSettings();
    BOOL gem = MVAIGeminiFor(st, kb);
    NSString *model;
    NSMutableURLRequest *r;
    if (gem) {
        // Gemini: tên mẫu "-latest" luôn trỏ bản mới nhất của Google
        // mẫu đang quá tải / hết lượt: lần sau tự đổi sang mẫu nhẹ hơn
        NSMutableArray *chain = [NSMutableArray arrayWithObject:[st[@"fbmGeminiModel"] integerValue] == 1 ? @"gemini-flash-latest" : @"gemini-pro-latest"];
        for (NSString *m in @[ @"gemini-flash-latest", @"gemini-flash-lite-latest" ]) if (![chain containsObject:m]) [chain addObject:m];
        model = chain[MIN((NSUInteger)attempt, chain.count - 1)];
        r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:
             [NSString stringWithFormat:@"https://generativelanguage.googleapis.com/v1beta/models/%@:generateContent", model]]];
        [r setValue:st[@"fbmGeminiKey"] forHTTPHeaderField:@"x-goog-api-key"];
        r.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{
            @"system_instruction": @{ @"parts": @[ @{ @"text": system } ] },
            @"contents": @[ @{ @"role": @"user", @"parts": @[ @{ @"text": user } ] } ],
            @"generationConfig": lowThink ? @{ @"maxOutputTokens": @8000, @"temperature": @0.9, @"thinkingConfig": @{ @"thinkingLevel": @"low" } }
                                          : @{ @"maxOutputTokens": @8000, @"temperature": @0.9 }
        } options:0 error:nil];
    } else {
        model = [st[@"fbmAIModel"] integerValue] == 1 ? @"claude-haiku-5-5" : @"claude-sonnet-5-5";
        r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://api.anthropic.com/v1/messages"]];
        [r setValue:st[@"fbmAIKey"] forHTTPHeaderField:@"x-api-key"];
        [r setValue:@"2023-06-01" forHTTPHeaderField:@"anthropic-version"];
        r.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{
            @"model": model, @"max_tokens": @2000, @"system": system,
            @"messages": @[ @{ @"role": @"user", @"content": user } ]
        } options:0 error:nil];
    }
    r.HTTPMethod = @"POST";
    r.timeoutInterval = gem ? 150 : 90;
    [r setValue:@"application/json" forHTTPHeaderField:@"content-type"];
    [[NSURLSession.sharedSession dataTaskWithRequest:r completionHandler:^(NSData *data, NSURLResponse *resp, NSError *error) {
        NSString *out = nil, *err = error.localizedDescription;
        NSDictionary *j = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if ([j isKindOfClass:NSDictionary.class]) {
            NSMutableString *t = [NSMutableString string];
            NSDictionary *usage = nil;
            if (gem) {
                NSDictionary *um = j[@"usageMetadata"];
                if ([um isKindOfClass:NSDictionary.class])
                    usage = @{ @"input_tokens": um[@"promptTokenCount"] ?: @0,
                               @"output_tokens": @([um[@"candidatesTokenCount"] integerValue] + [um[@"thoughtsTokenCount"] integerValue]) };
                if ([j[@"error"] isKindOfClass:NSDictionary.class]) err = [NSString stringWithFormat:@"%@", j[@"error"][@"message"] ?: j[@"error"]];
                NSArray *cands = j[@"candidates"];
                NSDictionary *c0 = [cands isKindOfClass:NSArray.class] ? cands.firstObject : nil;
                NSArray *parts = [c0 isKindOfClass:NSDictionary.class] ? c0[@"content"][@"parts"] : nil;
                if ([parts isKindOfClass:NSArray.class])
                    for (NSDictionary *pt in parts) if ([pt isKindOfClass:NSDictionary.class] && ![pt[@"thought"] boolValue] && [pt[@"text"] isKindOfClass:NSString.class]) [t appendString:pt[@"text"]];
                if (!t.length && !j[@"error"] && [c0 isKindOfClass:NSDictionary.class]) err = [NSString stringWithFormat:@"Gemini dừng: %@", c0[@"finishReason"] ?: @"?"];
            } else {
                usage = j[@"usage"];
                if (j[@"error"]) err = [NSString stringWithFormat:@"%@", j[@"error"][@"message"] ?: j[@"error"]];
                for (NSDictionary *b in j[@"content"]) if ([b[@"type"] isEqualToString:@"text"]) [t appendString:b[@"text"] ?: @""];
            }
            if (usage) dispatch_async(dispatch_get_main_queue(), ^{ MVAIRecordUsage(model, usage); });
            if (t.length) out = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        }
        if (!out && gem && lowThink && err && ([err rangeOfString:@"think" options:NSCaseInsensitiveSearch].location != NSNotFound
                                                || [err rangeOfString:@"Unknown name" options:NSCaseInsensitiveSearch].location != NSNotFound)) {
            MVAICallRawOpt(user, system, NO, attempt, kb, done);
            return;
        }
        NSInteger code = [resp isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)resp).statusCode : 0;
        BOOL busy = code == 503 || code == 429 || code == 529 || code == 500
                 || (err && ([err rangeOfString:@"demand" options:NSCaseInsensitiveSearch].location != NSNotFound
                          || [err rangeOfString:@"overloaded" options:NSCaseInsensitiveSearch].location != NSNotFound
                          || [err rangeOfString:@"quota" options:NSCaseInsensitiveSearch].location != NSNotFound));
        BOOL netDrop = error && (error.code == NSURLErrorNetworkConnectionLost || error.code == NSURLErrorNotConnectedToInternet);
        if (!out && (busy || netDrop) && attempt < 2) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                MVAICallRawOpt(user, system, lowThink, attempt + 1, kb, done);
            });
            return;
        }
        if (!out && busy) err = [NSString stringWithFormat:@"%@ đang quá tải hoặc hết lượt dùng miễn phí, đã thử lại 3 lần. Chờ 1–2 phút rồi bấm lại", gem ? @"Gemini" : @"Claude"];
        if (!out && netDrop) err = @"Mạng chập chờn, đã thử lại 3 lần. Kiểm tra mạng rồi bấm lại";
        if (!out && error.code == NSURLErrorTimedOut) err = gem ? @"Gemini trả lời quá lâu (mạng chậm hoặc mẫu Pro). Thử lại hoặc chọn Gemini Flash" : @"Claude trả lời quá lâu, thử lại";
        dispatch_async(dispatch_get_main_queue(), ^{ done(out, out ? nil : (err ?: @"không rõ lỗi")); });
    }] resume];
}

// Gọi AI + kiểm đủ số liệu; thiếu thì nhắc đúng số bị thiếu và cho viết lại 1 lần
static void MVAIRequestWith(NSString *orig, NSString *system, NSString *checkAgainst, BOOL kb, void (^done)(NSString *out, NSString *err)) {
    NSString *user = [@"Bản gốc:\n\n" stringByAppendingString:orig];
    BOOL check = !(checkAgainst && !checkAgainst.length);          // "" = không kiểm số liệu
    NSString *ref = checkAgainst ?: orig;
    MVAICallRaw(user, system, kb, ^(NSString *out, NSString *err) {
        if (!out || !check || MVAIValid(ref, out)) { done(out, err); return; }
        NSArray *miss = MVAIMissing(ref, out);
        NSString *again = [NSString stringWithFormat:@"%@\n\nBản bạn vừa viết bị THIẾU các số sau: %@. Viết lại, giữ ĐỦ và ĐÚNG y nguyên các số này (cả mã tin, số điện thoại).",
                           user, miss.count ? [miss componentsJoinedByString:@", "] : @"(bài quá ngắn)"];
        MVAICallRaw(again, system, kb, ^(NSString *out2, NSString *err2) {
            if (out2 && MVAIValid(ref, out2)) { done(out2, nil); return; }
            NSArray *m2 = out2 ? MVAIMissing(ref, out2) : miss;
            done(nil, out2 ? [NSString stringWithFormat:@"AI làm mất số %@, đã bỏ bản này", m2.count ? [m2 componentsJoinedByString:@", "] : @"(bài quá ngắn)"] : err2);
        });
    });
}

static NSString *MVAIVoiceBlock(BOOL kb);
static void MVAIRequest(NSString *orig, void (^done)(NSString *out, NSString *err)) {
    MVAIRequestWith(orig, [MVAISystemPrompt() stringByAppendingString:MVAIVoiceBlock(NO)], nil, NO, done);
}

// Lấy 1 bản viết sẵn (nếu bản gốc chưa đổi)
static NSString *MVAITakeCached(MVItem *item) {
    NSMutableDictionary *all = [([UD dictionaryForKey:kAICacheKey] ?: @{}) mutableCopy];
    NSDictionary *c = all[item.uid];
    if (![c[@"src"] isEqual:MVAIHash(item.text ?: @"")] || ![c[@"variants"] count]) return nil;
    NSMutableArray *v = [c[@"variants"] mutableCopy];
    NSString *out = v.firstObject;
    [v removeObjectAtIndex:0];
    all[item.uid] = @{ @"src": c[@"src"], @"variants": v };
    [UD setObject:all forKey:kAICacheKey];
    return out;
}

// Viết sẵn 1 bản cho lần sau (chạy nền)
static void MVAIPrefetch(MVItem *item) {
    if (!MVAIOn() || !item.text.length) return;
    NSString *src = MVAIHash(item.text), *uid = item.uid, *orig = item.text;
    MVAIRequest(orig, ^(NSString *out, NSString *err) {
        if (!out) return;
        NSMutableDictionary *all = [([UD dictionaryForKey:kAICacheKey] ?: @{}) mutableCopy];
        NSDictionary *c = all[uid];
        NSMutableArray *v = [c[@"src"] isEqual:src] ? [c[@"variants"] mutableCopy] : [NSMutableArray array];
        if (v.count < 2) [v addObject:out];
        all[uid] = @{ @"src": src, @"variants": v };
        [UD setObject:all forKey:kAICacheKey];
    });
}

// ============================================================================
// Zalo: gửi căn qua bảng Chia sẻ (đủ chữ + mọi ảnh), tự gõ tên người nhận
// ============================================================================
static NSString *const kZaloApp = @"vn.com.vng.zingalo";
static NSString *const kShareFile = @"FBMagicShareTarget.plist";

typedef struct __SecTask *MVSecTaskRef;
extern MVSecTaskRef SecTaskCreateFromSelf(CFAllocatorRef allocator);
extern CFTypeRef SecTaskCopyValueForEntitlement(MVSecTaskRef task, CFStringRef entitlement, CFErrorRef *error);

// Thư mục chung (App Group) giữa Zalo và tiện ích chia sẻ của Zalo
static NSArray<NSURL *> *MVGroupDirs(void) {
    NSMutableArray *out = [NSMutableArray array];
    MVSecTaskRef t = SecTaskCreateFromSelf(NULL);
    if (!t) return out;
    CFTypeRef v = SecTaskCopyValueForEntitlement(t, CFSTR("com.apple.security.application-groups"), NULL);
    CFRelease(t);
    NSArray *groups = (__bridge_transfer NSArray *)v;
    if (![groups isKindOfClass:NSArray.class]) return out;
    for (NSString *g in groups) {
        NSURL *u = [[NSFileManager defaultManager] containerURLForSecurityApplicationGroupIdentifier:g];
        if (u) [out addObject:u];
    }
    return out;
}

static NSString *const kTargetPBType = @"com.htpn.fbmagic.target";

static void MVWriteShareTarget(NSString *name) {
    NSDictionary *d = @{ @"name": name ?: @"", @"date": [NSDate date] };
    for (NSURL *u in MVGroupDirs()) [d writeToURL:[u URLByAppendingPathComponent:kShareFile] atomically:YES];
    // dự phòng: gắn thêm tên vào bộ nhớ tạm (kiểu riêng, chữ vừa dán vẫn giữ nguyên)
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:d format:NSPropertyListBinaryFormat_v1_0 options:0 error:nil];
    if (data) { [[MVStore shared] noteOwnCopy]; [UIPasteboard.generalPasteboard addItems:@[ @{ kTargetPBType: data } ]]; }
}

static NSString *MVReadShareTarget(void) {
    for (NSURL *u in MVGroupDirs()) {                                   // 1. file trong thư mục chung của Zalo
        NSURL *f = [u URLByAppendingPathComponent:kShareFile];
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfURL:f];
        if (!d) continue;
        [[NSFileManager defaultManager] removeItemAtURL:f error:nil];       // dùng 1 lần
        if ([d[@"date"] isKindOfClass:NSDate.class] && -[d[@"date"] timeIntervalSinceNow] < 180 && [d[@"name"] length]) return d[@"name"];
    }
    UIPasteboard *pb = UIPasteboard.generalPasteboard;                  // 2. dự phòng: bộ nhớ tạm
    if ([NSBundle.mainBundle.bundlePath.pathExtension isEqualToString:@"appex"]) return nil;  // trong tiện ích: không đọc (iOS hỏi "Cho phép dán?")
    if ([pb containsPasteboardTypes:@[ kTargetPBType ]]) {
        for (NSData *data in [pb dataForPasteboardType:kTargetPBType inItemSet:nil] ?: @[]) {
            NSDictionary *d = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil];
            if ([d[@"date"] isKindOfClass:NSDate.class] && -[d[@"date"] timeIntervalSinceNow] < 180 && [d[@"name"] length]) return d[@"name"];
        }
    }
    return nil;
}

static void MVCollectViews(UIView *v, Class cls, NSMutableArray *out) {
    if (v.hidden || v.alpha < 0.01) return;
    if ([v isKindOfClass:cls]) [out addObject:v];
    for (UIView *s in v.subviews) MVCollectViews(s, cls, out);
}

// Mọi cửa sổ của tiến trình. Trong tiện ích chia sẻ (appex) và màn Chia sẻ của iOS
// cửa sổ thường không nằm trong connectedScenes, nên lấy thêm bằng các cách khác.
static NSArray<UIWindow *> *MVAllWindows(void) {
    NSMutableArray *out = [NSMutableArray array];
    UIApplication *app = UIApplication.sharedApplication;
    for (UIScene *sc in app.connectedScenes)
        if ([sc isKindOfClass:UIWindowScene.class])
            for (UIWindow *w in ((UIWindowScene *)sc).windows) if (![out containsObject:w]) [out addObject:w];
    SEL all = NSSelectorFromString(@"allWindowsIncludingInternalWindows:onlyVisibleWindows:");
    if ([UIWindow respondsToSelector:all]) {
        NSArray *ws = ((NSArray *(*)(id, SEL, BOOL, BOOL))objc_msgSend)(UIWindow.class, all, YES, NO);
        for (UIWindow *w in ws) if ([w isKindOfClass:UIWindow.class] && ![out containsObject:w]) [out addObject:w];
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    for (UIWindow *w in app.windows ?: @[]) if (![out containsObject:w]) [out addObject:w];
    if (app.keyWindow && ![out containsObject:app.keyWindow]) [out addObject:app.keyWindow];
#pragma clang diagnostic pop
    return out;
}

static UIWindow *MVKeyWindow(void);

// Dòng báo nhỏ trong màn Chia sẻ của Zalo (để biết tweak đang làm gì)
static void MVExtToast(NSString *msg) {
    NSLog(@"[FBMagic] %@", msg);
    static UILabel *lbl;
    UIWindow *w = MVKeyWindow();
    if (!w) for (UIWindow *x in MVAllWindows()) if (!x.hidden && x.bounds.size.height > 300) { w = x; break; }
    if (!w) return;
    if (!lbl) {
        lbl = [UILabel new];
        lbl.font = [UIFont boldSystemFontOfSize:11];
        lbl.textColor = UIColor.whiteColor;
        lbl.textAlignment = NSTextAlignmentCenter;
        lbl.backgroundColor = [UIColor colorWithRed:0.1 green:0.4 blue:0.95 alpha:0.9];
        lbl.layer.cornerRadius = 6; lbl.clipsToBounds = YES;
    }
    if (lbl.superview != w) [w addSubview:lbl];
    lbl.numberOfLines = 0;
    CGFloat lw = w.bounds.size.width - 24;
    CGFloat lh = MAX(20, ceil([[@"FBMagic: " stringByAppendingString:msg] boundingRectWithSize:CGSizeMake(lw - 8, 400)
                    options:NSStringDrawingUsesLineFragmentOrigin attributes:@{ NSFontAttributeName: lbl.font } context:nil].size.height) + 6);
    lbl.frame = CGRectMake(12, w.safeAreaInsets.top + 2, lw, lh);
    lbl.text = [@"FBMagic: " stringByAppendingString:msg];
    [w bringSubviewToFront:lbl];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(10 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if ([lbl.text hasSuffix:msg]) [lbl removeFromSuperview];
    });
}

static UIWindow *MVKeyWindow(void) {
    for (UIWindow *w in MVAllWindows()) if (w.isKeyWindow) return w;
    return nil;
}

// Tên cuộc trò chuyện đang mở trong Zalo: chữ to nhất ở thanh tiêu đề
static NSString *MVZaloChatTitle(void) {
    UIWindow *w = MVKeyWindow();
    NSMutableArray *labels = [NSMutableArray array];
    MVCollectViews(w, UILabel.class, labels);
    UILabel *best = nil;
    for (UILabel *l in labels) {
        CGRect f = [l convertRect:l.bounds toView:nil];
        if (!l.text.length || f.origin.y < 30 || f.origin.y > 140 || f.origin.x < 40) continue;
        if (!best || l.font.pointSize > best.font.pointSize) best = l;
    }
    return best.text;
}

// Trong tiện ích chia sẻ của Zalo: gõ tên vào ô tìm kiếm, nếu đúng 1 người khớp thì tích chọn luôn
static NSString *MVNormName(NSString *s) {
    return [[s stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch locale:nil]
            stringByReplacingOccurrencesOfString:@" " withString:@""];
}

static void MVAskSBTap(CGPoint p);

// Số người đã chọn trong màn Chia sẻ của Zalo: tiêu đề "Chia sẻ (n)"
static NSInteger MVZaloShareCount(void) {
    NSMutableArray *labels = [NSMutableArray array];
    for (UIWindow *w in MVAllWindows()) MVCollectViews(w, UILabel.class, labels);
    for (UILabel *l in labels) {
        if (![l.text hasPrefix:@"Chia sẻ"] || [l convertRect:l.bounds toView:nil].origin.y > 160) continue;
        NSScanner *sc = [NSScanner scannerWithString:l.text];
        [sc scanUpToCharactersFromSet:NSCharacterSet.decimalDigitCharacterSet intoString:nil];
        NSInteger n = 0;
        return [sc scanInteger:&n] ? n : 0;
    }
    return -1;
}

static BOOL MVZaloPickResult(NSString *name, int attempt) {
    UIWindow *w = MVKeyWindow() ?: MVAllWindows().firstObject;
    NSMutableArray *cells = [NSMutableArray array];
    for (UIWindow *x in MVAllWindows()) {
        MVCollectViews(x, UITableViewCell.class, cells);
        MVCollectViews(x, UICollectionViewCell.class, cells);
    }
    NSMutableArray *hits = [NSMutableArray array];
    for (UIView *c in cells) {
        NSMutableArray *ls = [NSMutableArray array];
        MVCollectViews(c, UILabel.class, ls);
        for (UILabel *l in ls) if ([MVNormName(l.text) isEqualToString:MVNormName(name)]) { [hits addObject:c]; break; }
    }
    if (hits.count != 1) {
        if (attempt < 0) return NO;                                // chỉ thử 1 lần, không báo
        if (attempt == 8) MVExtToast(hits.count ? @"nhiều kết quả trùng tên, bạn tự chọn" : @"không thấy ai khớp tên, bạn tự chọn");
        if (attempt < 8) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ MVZaloPickResult(name, attempt + 1); });
        return NO;                                                 // không khớp / nhiều người trùng tên: để bạn tự chọn
    }
    UIView *cell = hits.firstObject;
    UIView *sv = cell.superview;
    while (sv && ![sv isKindOfClass:UITableView.class] && ![sv isKindOfClass:UICollectionView.class]) sv = sv.superview;
    [w endEditing:YES];
    NSInteger before = MVZaloShareCount();
    CGPoint mid = [cell convertPoint:CGPointMake(CGRectGetMidX(cell.bounds), CGRectGetMidY(cell.bounds)) toView:nil];
    if (cell.window) mid = [cell.window convertPoint:mid toCoordinateSpace:cell.window.screen.fixedCoordinateSpace];
    MVExtToast([@"đã chọn " stringByAppendingString:name]);
    // Zalo không nhận lệnh chọn (số người trên tiêu đề không tăng): nhờ SpringBoard chạm thật vào dòng đó
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSInteger after = MVZaloShareCount();
        if (before >= 0 && after == before) { MVExtToast([@"chạm chọn " stringByAppendingString:name]); MVAskSBTap(mid); }
    });
    if ([sv isKindOfClass:UITableView.class]) {
        UITableView *tv = (UITableView *)sv;
        NSIndexPath *ip = [tv indexPathForCell:(UITableViewCell *)cell];
        if (ip && [tv.delegate respondsToSelector:@selector(tableView:didSelectRowAtIndexPath:)]) {
            [tv selectRowAtIndexPath:ip animated:YES scrollPosition:UITableViewScrollPositionNone];
            [tv.delegate tableView:tv didSelectRowAtIndexPath:ip];
        }
    } else if ([sv isKindOfClass:UICollectionView.class]) {
        UICollectionView *cv = (UICollectionView *)sv;
        NSIndexPath *ip = [cv indexPathForCell:(UICollectionViewCell *)cell];
        if (ip && [cv.delegate respondsToSelector:@selector(collectionView:didSelectItemAtIndexPath:)]) {
            [cv selectItemAtIndexPath:ip animated:YES scrollPosition:UICollectionViewScrollPositionNone];
            [cv.delegate collectionView:cv didSelectItemAtIndexPath:ip];
        }
    }
    return YES;
}

// Bấm vào một view như ngón tay: UIControl -> action; có cử chỉ chạm -> gọi target của nó
static BOOL MVTapView(UIView *v) {
    for (UIView *x = v; x; x = x.superview) {
        if ([x isKindOfClass:UIControl.class] && ((UIControl *)x).enabled) {
            [(UIControl *)x sendActionsForControlEvents:UIControlEventTouchUpInside];
            return YES;
        }
        for (UIGestureRecognizer *g in x.gestureRecognizers) {
            if (![g isKindOfClass:UITapGestureRecognizer.class] || !g.enabled) continue;
            NSArray *targets = nil;
            @try { targets = [g valueForKey:@"_targets"]; } @catch (__unused id e) {}
            BOOL fired = NO;
            for (id t in targets) {
                id target = nil; SEL action = NULL;
                @try { target = [t valueForKey:@"_target"]; } @catch (__unused id e) {}
                Ivar iv = class_getInstanceVariable(object_getClass(t), "_action");
                if (iv) action = *(SEL *)((char *)(__bridge void *)t + ivar_getOffset(iv));
                if (target && action) { ((void (*)(id, SEL, id))objc_msgSend)(target, action, g); fired = YES; }
            }
            if (fired) return YES;
        }
        if ([x isKindOfClass:UITableViewCell.class] || [x isKindOfClass:UICollectionViewCell.class]) break;
    }
    return [v accessibilityActivate];
}

// Ô "Tìm kiếm" của Zalo có thể chỉ là nhãn giả: bấm vào để hiện ô gõ thật
static BOOL MVTapSearchPlaceholder(void) {
    NSMutableArray *labels = [NSMutableArray array];
    for (UIWindow *w in MVAllWindows()) MVCollectViews(w, UILabel.class, labels);
    for (UILabel *l in labels) {
        if (![MVNormName(l.text) isEqualToString:MVNormName(@"Tìm kiếm")]) continue;
        if ([l convertRect:l.bounds toView:nil].origin.y > 300) continue;
        return MVTapView(l);
    }
    return NO;
}

static BOOL gWandZalo = NO;   // TẮT hẳn cây đũa FBMagic trong Zalo (màn Chia sẻ Zalo do Gửi HD lo)
static void MVZaloExtensionStart(void) {
    __block int tries = 0;
    __block NSString *name = nil;
    [NSTimer scheduledTimerWithTimeInterval:0.4 repeats:YES block:^(NSTimer *t) {
        if (++tries > 40) { [t invalidate]; MVExtToast(@"không thấy ô tìm kiếm"); return; }   // ~16 giây
        if (!name) {
            name = MVReadShareTarget();
            if (!name) {
                if (tries == 3) { [t invalidate]; MVExtToast([NSString stringWithFormat:@"không nhận được tên (nhóm chung: %lu)", (unsigned long)MVGroupDirs().count]); }
                return;                                               // không phải gửi từ cây đũa
            }
            MVExtToast([@"đang tìm: " stringByAppendingString:name]);
        }
        NSMutableArray *fields = [NSMutableArray array];
        for (UIWindow *w in MVAllWindows()) MVCollectViews(w, UITextField.class, fields);
        UITextField *tf = nil;                                        // ô tìm kiếm: ô nhập chữ cao nhất màn hình
        for (UITextField *f in fields) {
            if (!f.window) continue;
            if (!tf || [f convertRect:f.bounds toView:nil].origin.y < [tf convertRect:tf.bounds toView:nil].origin.y) tf = f;
        }
        if (!tf) {
            if (tries == 4 && MVZaloPickResult(name, -1)) { [t invalidate]; return; }   // tên có sẵn trong "Trò chuyện gần đây"
            if (tries == 5 || tries == 12) MVTapSearchPlaceholder();                     // ô tìm kiếm là nhãn giả: bấm vào
            return;
        }
        [t invalidate];
        [tf becomeFirstResponder];
        // chờ ô tìm kiếm vào trạng thái gõ rồi mới điền tên
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [tf insertText:name];                                     // như bạn tự gõ
            if (![tf.text containsString:name]) {                     // ô không nhận insertText: điền thẳng
                tf.text = name;
                [tf sendActionsForControlEvents:UIControlEventEditingChanged];
                [[NSNotificationCenter defaultCenter] postNotificationName:UITextFieldTextDidChangeNotification object:tf];
            }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ MVZaloPickResult(name, 0); });
        });
    }];
}

// Tìm ô "Zalo" trong danh sách app của bảng Chia sẻ và chọn nó
static NSString *gTapZaloInfo;                                       // để báo lỗi: thấy gì trên màn
static BOOL MVIsZaloText(NSString *t) { return [t isEqualToString:@"Zalo"]; }
static BOOL MVTapZaloCell(UIView *root) {
    NSArray *roots = root ? @[ root ] : MVAllWindows();
    NSMutableArray *cells = [NSMutableArray array], *labels = [NSMutableArray array];
    for (UIView *r in roots) {
        MVCollectViews(r, UICollectionViewCell.class, cells);
        MVCollectViews(r, UITableViewCell.class, cells);
        MVCollectViews(r, UILabel.class, labels);
    }
    BOOL airdrop = NO; NSUInteger zaloLabels = 0;
    for (UILabel *l in labels) { if ([l.text isEqualToString:@"AirDrop"]) airdrop = YES; if (MVIsZaloText(l.text)) zaloLabels++; }
    NSUInteger remote = 0;
    NSMutableArray *all = [NSMutableArray array];
    for (UIView *r in roots) MVCollectViews(r, UIView.class, all);
    for (UIView *v in all) if ([NSStringFromClass(v.class) containsString:@"Remote"]) remote++;
    gTapZaloInfo = [NSString stringWithFormat:@"[%@] %lu cửa sổ, %lu ô, %lu nhãn, Zalo:%lu, AirDrop:%@, view từ xa:%lu",
                    NSProcessInfo.processInfo.processName, (unsigned long)roots.count, (unsigned long)cells.count, (unsigned long)labels.count,
                    (unsigned long)zaloLabels, airdrop ? @"có" : @"không", (unsigned long)remote];
    if (!root && !airdrop) return NO;                                // không phải bảng Chia sẻ
    // 1. ô có chữ "Zalo"
    for (UIView *c in cells) {
        NSMutableArray *ls = [NSMutableArray array];
        MVCollectViews(c, UILabel.class, ls);
        BOOL zalo = MVIsZaloText(c.accessibilityLabel);
        for (UILabel *l in ls) if (MVIsZaloText(l.text)) { zalo = YES; break; }
        if (!zalo) continue;
        if ([c isKindOfClass:UICollectionViewCell.class]) {
            UIView *v = c.superview;
            while (v && ![v isKindOfClass:UICollectionView.class]) v = v.superview;
            UICollectionView *cv = (UICollectionView *)v;
            NSIndexPath *ip = [cv indexPathForCell:(UICollectionViewCell *)c];
            if (ip) {
                if ([c accessibilityActivate]) return YES;                       // như VoiceOver bấm
                [cv selectItemAtIndexPath:ip animated:NO scrollPosition:UICollectionViewScrollPositionNone];
                if ([cv.delegate respondsToSelector:@selector(collectionView:didSelectItemAtIndexPath:)]) {
                    [cv.delegate collectionView:cv didSelectItemAtIndexPath:ip];
                    return YES;
                }
            }
        }
        if (MVTapView(c)) return YES;
    }
    // 2. không nằm trong ô: bấm thẳng vào nhãn / nút chứa nó
    for (UILabel *l in labels) if (MVIsZaloText(l.text) && MVTapView(l)) return YES;
    return NO;
}

// Chạy trong tiến trình hiện bảng Chia sẻ của iOS: Zalo báo "tapzalo" thì bấm ô Zalo
static CFAbsoluteTime gTapZaloDone;
static BOOL gTapZaloBusy;
static void MVShareSheetTry(int n) {
    if (MVTapZaloCell(nil)) {
        gTapZaloBusy = NO; gTapZaloDone = CFAbsoluteTimeGetCurrent();
        NSLog(@"[FBMagic] sharesheet: đã bấm Zalo");
        MVExtToast([@"đã bấm Zalo · " stringByAppendingString:gTapZaloInfo ?: @""]);
        return;
    }
    if (n >= 12) {
        gTapZaloBusy = NO;
        if ([gTapZaloInfo containsString:@"AirDrop:có"]) MVExtToast([@"chưa bấm được Zalo · " stringByAppendingString:gTapZaloInfo]);
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ MVShareSheetTry(n + 1); });
}
static void MVShareSheetListen(void) {
    int tok;
    notify_register_dispatch("com.htpn.fbmagic/tapzalo", &tok, dispatch_get_main_queue(), ^(__unused int t) {
        if (gTapZaloBusy || CFAbsoluteTimeGetCurrent() - gTapZaloDone < 3) return;   // 1 lần mỗi lượt gửi
        if (UIApplication.sharedApplication.applicationState == UIApplicationStateBackground &&
            ![NSBundle.mainBundle.bundlePath.pathExtension isEqualToString:@"appex"] &&
            ![NSBundle.mainBundle.bundleIdentifier hasPrefix:@"com.apple."]) return;      // app khác đang chạy nền
        gTapZaloBusy = YES;
        MVShareSheetTry(0);
    });
}

// ============================================================================
// SpringBoard: giả một cú chạm thật của ngón tay vào toạ độ cố định (icon Zalo trong bảng Chia sẻ)
// Vị trí icon Zalo: tìm theo màu trên ảnh chụp màn hình (hàng gợi ý người nhận làm hàng app xê dịch).
// ============================================================================
typedef struct __IOHIDEvent *MVHIDEventRef;
typedef struct __IOHIDEventSystemClient *MVHIDClientRef;
static MVHIDEventRef (*pCreateDigitizer)(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t,
                                         double, double, double, double, double, Boolean, Boolean, uint32_t);
static MVHIDEventRef (*pCreateFinger)(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t,
                                      double, double, double, double, double, Boolean, Boolean, uint32_t);
static void (*pAppend)(MVHIDEventRef, MVHIDEventRef, uint32_t);
static void (*pSetInt)(MVHIDEventRef, uint32_t, long);
static void (*pSetSender)(MVHIDEventRef, uint64_t);
static MVHIDClientRef (*pClientCreate)(CFAllocatorRef);
static void (*pDispatch)(MVHIDClientRef, MVHIDEventRef);

static BOOL MVHIDLoad(void) {
    static BOOL ok, tried;
    if (tried) return ok;
    tried = YES;
    void *h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW);
    if (!h) return NO;
    pCreateDigitizer = dlsym(h, "IOHIDEventCreateDigitizerEvent");
    pCreateFinger    = dlsym(h, "IOHIDEventCreateDigitizerFingerEvent");
    pAppend          = dlsym(h, "IOHIDEventAppendEvent");
    pSetInt          = dlsym(h, "IOHIDEventSetIntegerValue");
    pSetSender       = dlsym(h, "IOHIDEventSetSenderID");
    pClientCreate    = dlsym(h, "IOHIDEventSystemClientCreate");
    pDispatch        = dlsym(h, "IOHIDEventSystemClientDispatchEvent");
    ok = pCreateDigitizer && pCreateFinger && pAppend && pSetInt && pSetSender && pClientCreate && pDispatch;
    return ok;
}

// touching: YES = đặt ngón xuống, NO = nhấc lên. x, y: 0..1 theo màn hình dọc
static void MVHIDTouch(double x, double y, BOOL touching) {
    static MVHIDClientRef client;
    if (!client) client = pClientCreate(kCFAllocatorDefault);
    if (!client) return;
    uint64_t now = mach_absolute_time();
    uint32_t mask = 1 | 2;                                           // range | touch
    MVHIDEventRef parent = pCreateDigitizer(kCFAllocatorDefault, now, 3 /* hand */, 0, 0, mask, 0, 0, 0, 0, 0, 0,
                                            touching, touching, 0);
    pSetInt(parent, 0xB0019 /* DigitizerIsDisplayIntegrated */, 1);
    MVHIDEventRef finger = pCreateFinger(kCFAllocatorDefault, now, 1, 2, mask, x, y, 0, touching ? 1 : 0, 0,
                                         touching, touching, 0);
    pAppend(parent, finger, 0);
    pSetSender(parent, 0x000000010000027F);
    pDispatch(client, parent);
    CFRelease(finger);
    CFRelease(parent);
}

// Chụp màn hình và tìm icon Zalo theo màu xanh đặc trưng (khoảng 25% điểm ảnh trong khung icon;
// AirDrop ~10%, Telegram / ảnh đại diện gần 0%). Trả về tâm icon theo điểm màn hình, không thấy -> NO.
extern UIImage *_UICreateScreenUIImage(void);
static BOOL MVFindZaloIcon(CGPoint *out) {
    UIImage *shot = _UICreateScreenUIImage();
    CGImageRef cg = shot.CGImage;
    if (!cg) return NO;
    size_t W = CGImageGetWidth(cg), H = CGImageGetHeight(cg);
    uint8_t *buf = calloc(W * H, 4);
    if (!buf) return NO;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(buf, W, H, 8, W * 4, cs, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) { free(buf); return NO; }
    CGContextDrawImage(ctx, CGRectMake(0, 0, W, H), cg);
    CGContextRelease(ctx);
    CGFloat pts = MIN(UIScreen.mainScreen.bounds.size.width, UIScreen.mainScreen.bounds.size.height);
    double k = (double)MIN(W, H) / pts;                              // điểm ảnh / điểm
    long half = (long)(28 * k), step = MAX(2, (long)(2 * k)), move = (long)(6 * k);
    double best = 0; long bx = 0, by = 0;
    for (long cy = (long)(H * 0.35); cy < (long)(H * 0.92); cy += move)
        for (long cx = half; cx < (long)W - half; cx += move) {
            long n = 0, hit = 0;
            for (long y = cy - half; y < cy + half; y += step)
                for (long x = cx - half; x < cx + half; x += step) {
                    uint8_t *p = buf + (y * W + x) * 4;
                    n++;
                    if (p[0] < 45 && p[1] >= 80 && p[1] <= 128 && p[2] > 220) hit++;
                }
            double sc = n ? (double)hit / n : 0;
            if (sc > best) { best = sc; bx = cx; by = cy; }
        }
    free(buf);
    NSLog(@"[FBMagic] SB: icon Zalo điểm %.2f tại %ld,%ld", best, bx, by);
    if (best < 0.17) return NO;
    *out = CGPointMake(bx / k, by / k);
    return YES;
}

static void MVSpringBoardTapAt(CGPoint pt) {
    if (!MVHIDLoad()) { NSLog(@"[FBMagic] SB: không nạp được IOHID"); return; }
    CGSize scr = UIScreen.mainScreen.bounds.size;
    CGFloat w = MIN(scr.width, scr.height), h = MAX(scr.width, scr.height);
    double x = pt.x / w, y = pt.y / h;
    NSLog(@"[FBMagic] SB: chạm tại %.1f, %.1f", pt.x, pt.y);
    MVHIDTouch(x, y, YES);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MVHIDTouch(x, y, NO);
    });
}

static void MVSpringBoardListen(void) {
    int tok;
    notify_register_dispatch("com.htpn.fbmagic/tapxy", &tok, dispatch_get_main_queue(), ^(int t) {
        static CFAbsoluteTime last;
        if (CFAbsoluteTimeGetCurrent() - last < 0.8) return;           // chống chạm đúp
        last = CFAbsoluteTimeGetCurrent();
        uint64_t st = 0;
        notify_get_state(t, &st);
        notify_set_state(t, 0);
        if (st) { MVSpringBoardTapAt(CGPointMake((st >> 32) / 10.0, (st & 0xffffffff) / 10.0)); return; }   // toạ độ được gửi kèm
        CGPoint p;
        if (MVFindZaloIcon(&p)) MVSpringBoardTapAt(p);                 // icon Zalo trong bảng Chia sẻ
    });
}

// Nhờ SpringBoard chạm thật vào 1 điểm (toạ độ màn hình, đơn vị điểm)
static void MVAskSBTap(CGPoint p) {
    int t = 0;
    if (notify_register_check("com.htpn.fbmagic/tapxy", &t) != NOTIFY_STATUS_OK) return;
    uint64_t st = ((uint64_t)llround(MAX(p.x, 0) * 10) << 32) | (uint64_t)llround(MAX(p.y, 0) * 10);
    notify_set_state(t, st);
    notify_cancel(t);
    notify_post("com.htpn.fbmagic/tapxy");
}


// ---- Nhật ký đăng: nhóm theo ngày, mới nhất trên cùng ----
@interface MVFBLogController : UITableViewController
@end

@implementation MVFBLogController {
    NSArray<NSString *> *_days;
    NSDictionary<NSString *, NSArray<NSDictionary *> *> *_byDay;
}

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Nhật ký đăng";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(_done)];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Xoá hết" style:UIBarButtonItemStylePlain target:self action:@selector(_clear)];
    self.navigationItem.leftBarButtonItem.tintColor = UIColor.systemRedColor;
    [self _load];
}

- (void)_load {
    NSDateFormatter *df = [NSDateFormatter new];
    df.locale = [NSLocale localeWithLocaleIdentifier:@"vi_VN"];
    df.dateFormat = @"EEEE, dd/MM/yyyy";
    NSMutableArray *days = [NSMutableArray array];
    NSMutableDictionary *by = [NSMutableDictionary dictionary];
    for (NSDictionary *e in [([UD arrayForKey:kLogKey] ?: @[]) reverseObjectEnumerator]) {
        if (![e[@"date"] isKindOfClass:NSDate.class]) continue;
        NSString *k = [df stringFromDate:e[@"date"]];
        if (!by[k]) { by[k] = [NSMutableArray array]; [days addObject:k]; }
        [by[k] addObject:e];
    }
    _days = days; _byDay = by;
    [self.tableView reloadData];
}

- (void)_done { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)_clear {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Xoá toàn bộ nhật ký?" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *x) {
        [UD removeObjectForKey:kLogKey];
        [self _load];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return MAX((NSInteger)_days.count, 1); }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    return _days.count ? [NSString stringWithFormat:@"%@ · %lu lượt", _days[s], (unsigned long)_byDay[_days[s]].count] : nil;
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return _days.count ? _byDay[_days[s]].count : 1; }

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"c"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"c"];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    c.textLabel.numberOfLines = 2;
    c.detailTextLabel.numberOfLines = 0;
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    if (!_days.count) { c.textLabel.text = @"Chưa có lượt đăng nào"; c.detailTextLabel.text = nil; return c; }
    NSDictionary *e = _byDay[_days[ip.section]][ip.row];
    NSDateFormatter *tf = [NSDateFormatter new]; tf.dateFormat = @"HH:mm";
    c.textLabel.text = [NSString stringWithFormat:@"%@  %@", [tf stringFromDate:e[@"date"]], e[@"title"] ?: @""];
    NSArray *g = e[@"groups"];
    NSString *groups = g.count ? [NSString stringWithFormat:@"%lu nhóm: %@", (unsigned long)g.count, [g componentsJoinedByString:@"; "]] : @"(chưa ghi nhận nhóm)";
    c.detailTextLabel.text = [NSString stringWithFormat:@"%@\n%@", e[@"folder"] ?: @"", groups];
    return c;
}
@end

@implementation MVFBPicker

+ (NSString *)_root { return [MVClientHome() stringByAppendingPathComponent:@"tmp/" kMVClientDirName]; }

+ (UIViewController *)_topVC {
    UIWindow *key = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)s).windows) if (w.isKeyWindow) { key = w; break; }
        if (key) break;
    }
    UIViewController *vc = key.rootViewController;
    while (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) vc = vc.presentedViewController;
    return vc;
}

// ---- Dữ liệu: nhóm (CHUNG CƯ) -> thư mục con (CC - Mỗ Lao) -> các căn ----
// Trong thư mục, tin xếp theo số thứ tự như bảng CopyHTPN (1 = lưu sớm nhất).
// Một căn = 1 tin chữ + tin ảnh ngay sau nó (vd 1-2, 3-4).

+ (NSArray<MVFolder *> *)_childrenOf:(MVFolder *)parent {
    MVStore *st = [MVStore shared];
    NSMutableArray *out = [NSMutableArray array];
    for (MVFolder *f in st.folders) {
        BOOL match = parent ? [f.parentID isEqualToString:parent.uid] : (f.parentID == nil);
        if (match && ![st isFolderLocked:f]) [out addObject:f];
    }
    return out;
}

+ (NSArray<MVItem *> *)_directItemsIn:(MVFolder *)folder {
    NSMutableArray *out = [NSMutableArray array];
    for (MVItem *i in [MVStore shared].items) if (i.isFavorite && [i.folderID isEqualToString:folder.uid]) [out addObject:i];
    [out sortUsingComparator:^NSComparisonResult(MVItem *a, MVItem *b) {
        return MVCompareFavOrder(a, b);
    }];
    return out;
}

+ (NSArray<NSDictionary *> *)_listingsIn:(MVFolder *)folder {
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *L in [self _allListingsIn:folder]) if (!MVFBRented(L)) [out addObject:L];
    return out;
}

// [{ @"text": MVItem?, @"img": MVItem? }] (cả căn đã cho thuê)
+ (NSArray<NSDictionary *> *)_allListingsIn:(MVFolder *)folder {
    NSArray<MVItem *> *items = [self _directItemsIn:folder];
    NSMutableArray *out = [NSMutableArray array];
    for (NSUInteger k = 0; k < items.count; k++) {
        MVItem *i = items[k];
        if (i.type == MVItemTypeImage) { [out addObject:@{ @"img": i }]; continue; }
        MVItem *next = k + 1 < items.count ? items[k + 1] : nil;
        if (next && next.type == MVItemTypeImage && !i.isBundle) { [out addObject:@{ @"text": i, @"img": next }]; k++; }
        else [out addObject:@{ @"text": i }];
    }
    return out;
}

+ (NSString *)_firstLine:(MVItem *)i {
    NSString *t = i.title.length ? i.title : i.text ?: @"";
    for (NSString *line in [t componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *x = [line stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (x.length) { t = x; break; }
    }
    if (t.length > 55) t = [[t substringToIndex:53] stringByAppendingString:@"…"];
    return t;
}

+ (NSString *)_titleForListing:(NSDictionary *)L number:(NSUInteger)n {
    MVItem *text = L[@"text"], *img = L[@"img"];
    NSUInteger photos = img ? img.imageCount : text.imageCount;
    NSString *t = text ? [self _firstLine:text] : @"(chỉ có ảnh)";
    NSDate *when = ([UD dictionaryForKey:kPostedKey] ?: @{})[(text ?: img).uid];
    NSInteger days = MVFBInt(@"fbmRepostDays", 3);
    NSString *mark = (when && -when.timeIntervalSinceNow < MAX(days, 1) * 86400.0) ? [@"  ✓ " stringByAppendingString:MVFBAgo(when)] : @"";
    NSString *pic = photos ? [NSString stringWithFormat:@" · %lu ảnh", (unsigned long)photos] : @"";
    return [NSString stringWithFormat:@"%lu. %@%@%@", (unsigned long)n, t, pic, mark];
}

+ (void)_alert:(NSString *)msg {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"FBMagic" message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [[self _topVC] presentViewController:a animated:YES completion:nil];
}

+ (void)show {
    BOOL forceSend = gForceSend; gForceSend = NO;                    // "Gửi căn": chỉ áp cho lần mở này
    gSendFromKey = forceSend;
    gHDMode = gHDReq && forceSend; gHDReq = NO;
    if (!gBatchOpening) { gBatchPick = NO; gBatchSel = nil; }       // vuốt đóng bảng lúc trước: bấm cây đũa lại là chế độ thường
    gBatchOpening = NO;
    MVStore *store = [MVStore shared];
    if (!store.isClient) {
        if (![[NSFileManager defaultManager] fileExistsAtPath:[[self _root] stringByAppendingPathComponent:@"snapshot.plist"]]) {
            [self _alert:@"Mở bảng CopyHTPN trong Facebook 1 lần trước để có danh sách tin."];
            return;
        }
        [MVStore enterClientModeWithRoot:[self _root]];
    } else {
        [store reloadFromSnapshotIfChanged];
    }
    [self _stopQueue];                                                // mở lại bảng: huỷ hàng chờ gửi
    gFBResponder = nil;
    [[UIApplication sharedApplication] sendAction:@selector(mvfb_capture:) to:nil from:nil forEvent:nil];
    gSendMode = forceSend || ![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.facebook.Facebook"];
    gShowEmpty = NO;
    if (gSendMode) { gSendSel = [NSMutableArray array]; [self _showFolderSheet]; return; }   // Gửi căn: bảng thư mục như FBMagic, tích nhiều căn
    [self _showFolderSheet];   // bảng thư mục giống cột thư mục của CopyHTPN
}

+ (void)_next:(void (^)(void))block {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), block);
}

+ (void)_present:(UIAlertController *)sheet {
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *a) {
        [gFBResponder becomeFirstResponder];
    }]];
    UIViewController *top = [self _topVC];
    sheet.popoverPresentationController.sourceView = top.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(top.view.bounds), CGRectGetMaxY(top.view.bounds) - 40, 1, 1);
    [top presentViewController:sheet animated:YES completion:nil];
}

// ---- Thống kê thư mục: số căn, chưa đăng, lượt hôm nay, lần cuối, 🔥 ----
static NSString *const kRecentKey = @"FBMagicRecentFolders";   // [uid] thư mục vừa dùng, mới nhất trước
static NSString *const kLastUseKey = @"FBMagicLastUse";        // {fid, date}: mở lại trong 30′ thì vào thẳng
static BOOL gShowEmpty = NO;

static BOOL gAutoMode = NO;       // chọn ở bước đầu (mặc định Tự chọn): Auto (bấm thư mục là dán) / Tự chọn (xem ảnh từng căn)
+ (BOOL)_quick { return gAutoMode; }
BOOL MVFBAutoMode(void) { return gAutoMode; }
void MVFBSetAutoMode(BOOL on) { gAutoMode = on; }
BOOL MVFBShowEmpty(void) { return gShowEmpty; }
void MVFBSetShowEmpty(BOOL on) { gShowEmpty = on; }
NSArray<NSString *> *MVFBRecentIDs(void) { return [UD arrayForKey:kRecentKey] ?: @[]; }
NSString *MVFBLastUsedID(void) { id d = [UD dictionaryForKey:kLastUseKey]; return [d[@"date"] isKindOfClass:NSDate.class] && -[d[@"date"] timeIntervalSinceNow] < 1800 ? d[@"fid"] : nil; }

+ (BOOL)_log:(NSDictionary *)e isFolder:(MVFolder *)f {
    if ([e[@"fid"] length]) return [e[@"fid"] isEqualToString:f.uid];
    NSString *n = e[@"folder"];                                   // bản ghi cũ: "Nhóm › Thư mục"
    return [n isKindOfClass:NSString.class] && ([n isEqualToString:f.name] || [n hasSuffix:[@" › " stringByAppendingString:f.name]]);
}

// Căn đăng lâu nhất (chưa đăng bao giờ đứng trước), bỏ căn đã cho thuê
+ (NSDictionary *)_nextListingIn:(MVFolder *)f {
    NSDictionary *posted = [UD dictionaryForKey:kPostedKey] ?: @{};
    NSDictionary *best = nil; NSDate *bestD = nil;
    for (NSDictionary *L in [self _listingsIn:f].reverseObjectEnumerator) {   // mới lưu trước khi bằng nhau
        NSDate *d = posted[MVFBKey(L)];
        if (!d) return L;
        if (!bestD || [d compare:bestD] == NSOrderedAscending) { best = L; bestD = d; }
    }
    return best;
}

// {n: số căn, fresh: chưa đăng (trong số ngày đăng lại), today: lượt hôm nay, last: NSDate}
+ (NSDictionary *)_statsFor:(MVFolder *)f {
    NSArray *kids = [self _childrenOf:f];
    if (kids.count) {
        NSUInteger n = 0, fresh = 0, today = 0; NSDate *last = nil;
        for (MVFolder *k in kids) {
            NSDictionary *x = [self _statsFor:k];
            n += [x[@"n"] unsignedIntegerValue]; fresh += [x[@"fresh"] unsignedIntegerValue]; today += [x[@"today"] unsignedIntegerValue];
            if (x[@"last"] && (!last || [x[@"last"] compare:last] == NSOrderedDescending)) last = x[@"last"];
        }
        NSMutableDictionary *o = [@{ @"n": @(n), @"fresh": @(fresh), @"today": @(today) } mutableCopy];
        if (last) o[@"last"] = last;
        return o;
    }
    NSDictionary *posted = [UD dictionaryForKey:kPostedKey] ?: @{};
    NSInteger days = MAX(MVFBInt(@"fbmRepostDays", 3), 1);
    NSArray *Ls = [self _listingsIn:f];
    NSUInteger fresh = 0;
    for (NSDictionary *L in Ls) { NSDate *d = posted[MVFBKey(L)]; if (!d || -d.timeIntervalSinceNow >= days * 86400.0) fresh++; }
    NSUInteger today = 0; NSDate *last = nil;
    for (NSDictionary *e in [self _log]) {
        if (![e[@"date"] isKindOfClass:NSDate.class] || ![self _log:e isFolder:f]) continue;
        if ([NSCalendar.currentCalendar isDateInToday:e[@"date"]]) today++;
        if (!last || [e[@"date"] compare:last] == NSOrderedDescending) last = e[@"date"];
    }
    NSMutableDictionary *o = [@{ @"n": @(Ls.count), @"fresh": @(fresh), @"today": @(today) } mutableCopy];
    if (last) o[@"last"] = last;
    return o;
}

+ (NSString *)_rowTitle:(MVFolder *)f stats:(NSDictionary *)x prefix:(NSString *)pre {
    NSUInteger n = [x[@"n"] unsignedIntegerValue], fresh = [x[@"fresh"] unsignedIntegerValue], today = [x[@"today"] unsignedIntegerValue];
    NSDate *last = x[@"last"];
    BOOL fire = n && (!last || -last.timeIntervalSinceNow >= 3 * 86400.0);          // 🔥 3 ngày chưa đăng gì
    NSMutableArray *bits = [NSMutableArray arrayWithObject:[NSString stringWithFormat:@"%lu căn", (unsigned long)n]];
    if (n && fresh) [bits addObject:fresh == n ? @"chưa đăng" : [NSString stringWithFormat:@"%lu chưa đăng", (unsigned long)fresh]];
    if (today) [bits addObject:[NSString stringWithFormat:@"hôm nay %lu", (unsigned long)today]];
    else if (last) [bits addObject:MVFBAgo(last)];
    BOOL hasKids = [self _childrenOf:f].count > 0;
    return [NSString stringWithFormat:@"%@%@%@%@  (%@)", pre ?: @"", fire ? @"🔥 " : @"", f.name, hasKids ? @" ›" : @"",
            [bits componentsJoinedByString:@" · "]];
}

+ (void)_noteRecent:(MVFolder *)f {
    if (!f.uid) return;
    NSMutableArray *r = [([UD arrayForKey:kRecentKey] ?: @[]) mutableCopy];
    [r removeObject:f.uid]; [r insertObject:f.uid atIndex:0];
    if (r.count > 3) [r removeObjectsInRange:NSMakeRange(3, r.count - 3)];
    [UD setObject:r forKey:kRecentKey];
    [UD setObject:@{ @"fid": f.uid, @"date": [NSDate date] } forKey:kLastUseKey];
}

// Bấm thư mục: dán nhanh căn tiếp theo, hoặc mở danh sách căn / thư mục con
+ (void)_openFolder:(MVFolder *)f {
    if ([self _childrenOf:f].count || ![self _quick] || gSendMode || gBatchPick) { [self _showFolder:f]; return; }
    NSDictionary *L = [self _nextListingIn:f];
    if (!L) { [self _showFolder:f]; return; }
    [self _guard:L then:^{ [self _pasteListing:L folder:f]; }];
}

+ (void)_addFolderAction:(MVFolder *)f to:(UIAlertController *)sheet prefix:(NSString *)pre stats:(NSDictionary *)x {
    [sheet addAction:MVLeft([UIAlertAction actionWithTitle:[self _rowTitle:f stats:x prefix:pre] style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        [self _next:^{ [self _openFolder:f]; }];
    }])];
}

// Bước đầu khi bấm cây đũa: Auto / Tự chọn
+ (void)_showModes {
    NSString *aiErr = [UD stringForKey:kAIErrKey];
    NSString *msg = aiErr.length ? [NSString stringWithFormat:@"%@\n⚠️ %@ lỗi lần trước: %@ (đã dùng script/bản gốc)", [self _usageLine], MVAIName(), aiErr]
                                 : [NSString stringWithFormat:@"%@%@", [self _usageLine], MVAIOn() ? [@"\n" stringByAppendingString:MVAIUsageLine()] : @""];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"FBMagic" message:msg preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:MVLeft([UIAlertAction actionWithTitle:@"🖼  Tự chọn · xem ảnh + tiêu đề từng căn" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        gAutoMode = NO; [self _next:^{ [self _enterFolders]; }];
    }])];
    [sheet addAction:MVLeft([UIAlertAction actionWithTitle:@"⚡  Auto · bấm thư mục là dán căn lâu chưa đăng" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        gAutoMode = YES; [self _next:^{ [self _enterFolders]; }];
    }])];
    [sheet addAction:MVLeft([UIAlertAction actionWithTitle:@"🚀  Đăng liền nhiều bài · chọn 2–5 căn, bạn bấm Đăng" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        [self _next:^{ [[NSNotificationCenter defaultCenter] postNotificationName:@"MVFBBatchRequest" object:nil]; }];   // MVFBBatch.m
    }])];
    [sheet addAction:[UIAlertAction actionWithTitle:@"📒 Nhật ký đăng" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        [self _next:^{ [self _showLog]; }];
    }]];
    [self _present:sheet];
}

// Mở lại trong 30′ sau khi đăng: vào thẳng nhóm của thư mục vừa dùng
+ (void)_enterFolders {
    NSDictionary *lu = [UD dictionaryForKey:kLastUseKey];
    MVFolder *lf = [lu[@"fid"] isKindOfClass:NSString.class] ? [[MVStore shared] folderWithID:lu[@"fid"]] : nil;
    if (lf && [lu[@"date"] isKindOfClass:NSDate.class] && -[lu[@"date"] timeIntervalSinceNow] < 30 * 60 && ![[MVStore shared] isFolderLocked:lf]) {
        [self _showFolder:lf.parentID ? [[MVStore shared] folderWithID:lf.parentID] : nil];
        return;
    }
    [self _showFolder:nil];
}

// folder nil = danh sách nhóm trên cùng. Thư mục có thư mục con -> chọn tiếp, không có -> hiện các căn.
+ (void)_showFolder:(MVFolder *)folder {
    MVStore *st = [MVStore shared];
    NSArray<MVFolder *> *kids = [self _childrenOf:folder];
    MVFolder *parent = folder.parentID ? [st folderWithID:folder.parentID] : nil;

    if (folder && !kids.count) { [self _showListingsIn:folder]; return; }

    NSString *modeName = gSendMode ? @"" : (gAutoMode ? @" · Auto" : @" · Tự chọn");
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:[(folder ? [@"FBMagic · " stringByAppendingString:folder.name] : @"FBMagic") stringByAppendingString:modeName]
                                                                   message:gSendMode ? @"Chọn thư mục" : (gAutoMode ? @"Bấm thư mục là dán luôn căn lâu chưa đăng nhất" : @"Chọn thư mục để xem ảnh từng căn")
                                                                preferredStyle:UIAlertControllerStyleActionSheet];
    // Gần đây: 3 thư mục vừa dùng
    if (!folder) {
        for (NSString *fid in [UD arrayForKey:kRecentKey]) {
            MVFolder *f = [st folderWithID:fid];
            if (!f || [st isFolderLocked:f] || [self _childrenOf:f].count) continue;
            [self _addFolderAction:f to:sheet prefix:@"🕘 " stats:[self _statsFor:f]];
        }
    }
    NSUInteger hidden = 0;
    NSString *lastFid = folder ? [UD dictionaryForKey:kLastUseKey][@"fid"] : nil;   // trong nhóm: thư mục vừa dùng có 🕘
    for (MVFolder *f in kids) {
        NSDictionary *x = [self _statsFor:f];
        if (!gShowEmpty && ![x[@"n"] unsignedIntegerValue]) { hidden++; continue; }   // ẩn thư mục trống
        [self _addFolderAction:f to:sheet prefix:[f.uid isEqual:lastFid] ? @"🕘 " : nil stats:x];
    }
    if (hidden) {
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"👁 Hiện %lu thư mục trống", (unsigned long)hidden] style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            gShowEmpty = YES;
            [self _next:^{ [self _showFolder:folder]; }];
        }]];
    }
    if (folder && [self _directItemsIn:folder].count) {   // tin để thẳng trong nhóm, ngoài thư mục con
        [sheet addAction:MVLeft([UIAlertAction actionWithTitle:[NSString stringWithFormat:@"Tin trong %@", folder.name] style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [self _next:^{ [self _showListingsIn:folder]; }];
        }])];
    }
    if (folder) {
        [sheet addAction:[UIAlertAction actionWithTitle:parent ? @"‹ Quay lại" : @"‹ Tất cả thư mục" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [self _next:^{ [self _showFolder:parent]; }];
        }]];
    } else if (gSendMode) {
        sheet.title = @"FBMagic · Gửi thông tin căn cho khách";
        sheet.message = @"Chọn căn: dán chữ + ảnh vào ô chat, bạn tự bấm Gửi";
    } else {
        [sheet addAction:[UIAlertAction actionWithTitle:@"‹ Tất cả thư mục" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [self _next:^{ [self _showFolderSheet]; }];
        }]];
    }
    [self _present:sheet];
}

// ---- Bảo vệ tài khoản ----
+ (NSArray<NSDictionary *> *)_log { return [UD arrayForKey:kLogKey] ?: @[]; }

+ (NSUInteger)_postsWithin:(NSTimeInterval)secs {
    NSUInteger n = 0;
    for (NSDictionary *e in [self _log]) if ([e[@"date"] isKindOfClass:NSDate.class] && -[e[@"date"] timeIntervalSinceNow] < secs) n++;
    return n;
}

+ (NSString *)_usageLine {
    NSMutableSet *uids = [NSMutableSet set], *folders = [NSMutableSet set];
    NSUInteger n = 0;
    for (NSDictionary *e in [self _log]) {
        if (![e[@"date"] isKindOfClass:NSDate.class] || ![NSCalendar.currentCalendar isDateInToday:e[@"date"]]) continue;
        n++;
        if (e[@"uid"]) [uids addObject:e[@"uid"]];
        id f = [e[@"fid"] length] ? e[@"fid"] : e[@"folder"];
        if (f) [folders addObject:f];
    }
    return [NSString stringWithFormat:@"📊 Hôm nay: %lu lượt · %lu căn · %lu thư mục\nTrong 1 giờ qua: %lu lượt",
            (unsigned long)n, (unsigned long)uids.count, (unsigned long)folders.count, (unsigned long)[self _postsWithin:3600]];
}

+ (NSUInteger)_postsToday {
    NSUInteger n = 0;
    for (NSDictionary *e in [self _log]) if ([e[@"date"] isKindOfClass:NSDate.class] && [NSCalendar.currentCalendar isDateInToday:e[@"date"]]) n++;
    return n;
}

// Hỏi lại nếu đăng quá dày hoặc căn vừa đăng gần đây. ok() chạy khi bạn đồng ý.
+ (void)_guard:(NSDictionary *)L then:(void (^)(void))ok {
    NSMutableArray<NSString *> *warn = [NSMutableArray array];
    NSInteger perHour = MVFBInt(@"fbmMaxPerHour", 6), perDay = MVFBInt(@"fbmMaxPerDay", 30), days = MVFBInt(@"fbmRepostDays", 3);
    NSUInteger h = [self _postsWithin:3600], d = [self _postsToday];
    if (perHour > 0 && h >= (NSUInteger)perHour)
        [warn addObject:[NSString stringWithFormat:@"Bạn đã đăng %lu lượt trong 1 giờ qua (giới hạn %ld). Nên nghỉ một lúc để tránh bị Facebook hạn chế.", (unsigned long)h, (long)perHour]];
    if (perDay > 0 && d >= (NSUInteger)perDay)
        [warn addObject:[NSString stringWithFormat:@"Hôm nay đã đăng %lu lượt (giới hạn %ld).", (unsigned long)d, (long)perDay]];
    NSDate *when = ([UD dictionaryForKey:kPostedKey] ?: @{})[MVFBKey(L)];
    if (days > 0 && when && -when.timeIntervalSinceNow < days * 86400.0)
        [warn addObject:[NSString stringWithFormat:@"Căn này đã đăng %@. Đăng lại liên tục dễ bị báo spam.", MVFBAgo(when)]];
    if (!warn.count) { ok(); return; }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"FBMagic · Bảo vệ tài khoản"
                                                               message:[warn componentsJoinedByString:@"\n\n"] preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *x) {
        [gFBResponder becomeFirstResponder];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Vẫn đăng" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *x) { ok(); }]];
    [[self _topVC] presentViewController:a animated:YES completion:nil];
}

+ (void)_showLog {
    MVFBLogController *vc = [MVFBLogController new];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;       // FBMagic: giao diện tối
    [[self _topVC] presentViewController:nav animated:YES completion:nil];
}

+ (void)_showListingsIn:(MVFolder *)folder {
    // Số lớn = lưu sau = căn mới hơn: hiện từ cao xuống thấp (số thứ tự giữ nguyên như CopyHTPN)
    NSArray<NSDictionary *> *listings = [self _listingsIn:folder].reverseObjectEnumerator.allObjects;
    MVFolder *parent = folder.parentID ? [[MVStore shared] folderWithID:folder.parentID] : nil;
    if (gSendMode || !gAutoMode || gBatchPick) {                    // Gửi căn / Tự chọn / 🚀 Nhiều bài: danh sách có ảnh + tiêu đề đầy đủ
        MVFBListingPickController *vc = [MVFBListingPickController new];
        vc.folder = folder; vc.parent = parent; vc.listings = listings; vc.all = [self _allListingsIn:folder];
        if (gFBPushNav) { UINavigationController *n = gFBPushNav; gFBPushNav = nil; [n pushViewController:vc animated:YES]; return; }
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
        nav.modalPresentationStyle = UIModalPresentationPageSheet;
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;       // FBMagic: giao diện tối
        nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;   // FBMagic: giao diện tối
        [[self _topVC] presentViewController:nav animated:YES completion:nil];
        return;
    }
    if (gSendMode) {                                                 // gửi khách: tích nhiều căn
        MVFBMultiPickController *vc = [MVFBMultiPickController new];
        vc.folder = folder; vc.parent = parent; vc.listings = listings; vc.all = [self _allListingsIn:folder];
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
        nav.modalPresentationStyle = UIModalPresentationPageSheet;
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;       // FBMagic: giao diện tối
        nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;   // FBMagic: giao diện tối
        if (@available(iOS 15.0, *)) {
            nav.sheetPresentationController.detents = @[ UISheetPresentationControllerDetent.mediumDetent, UISheetPresentationControllerDetent.largeDetent ];
            nav.sheetPresentationController.prefersGrabberVisible = YES;
        }
        [[self _topVC] presentViewController:nav animated:YES completion:nil];
        return;
    }
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:[@"FBMagic · " stringByAppendingString:folder.name]
        message:listings.count ? @"Chọn căn để dán chữ + ảnh và tự tích nhóm (✓ = đã đăng trong 24 giờ)" : @"Thư mục này chưa có tin"
        preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray *all = [self _allListingsIn:folder];
    for (NSDictionary *L in listings) {
        NSUInteger num = [all indexOfObject:L] + 1;
        [sheet addAction:MVLeft([UIAlertAction actionWithTitle:[self _titleForListing:L number:num] style:UIAlertActionStyleDefault
                                                handler:^(__unused UIAlertAction *a) {
            [self _next:^{ [self _guard:L then:^{ [self _pasteListing:L folder:folder]; }]; }];
        }])];
    }
    if (listings.count) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"🏷 Đánh dấu đã cho thuê…" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [self _next:^{ [self _showRentedIn:folder mark:YES]; }];
        }]];
    }
    NSUInteger rented = all.count - listings.count;
    if (rented) {
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"↩︎ Đã cho thuê (%lu)…", (unsigned long)rented] style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [self _next:^{ [self _showRentedIn:folder mark:NO]; }];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"‹ Quay lại" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        gFBReturnFID = folder.uid;
        [self _next:^{ [self _backToFolders:parent]; }];
    }]];
    [self _present:sheet];
}

// mark YES: chọn căn để đánh dấu đã cho thuê. NO: chọn căn đã cho thuê để hiện lại.
+ (void)_showRentedIn:(MVFolder *)folder mark:(BOOL)mark {
    NSArray *all = [self _allListingsIn:folder];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:folder.name
        message:mark ? @"Chọn căn đã cho thuê (sẽ ẩn khỏi danh sách, không xoá tin)" : @"Chọn căn để hiện lại trong danh sách"
        preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *L in all.reverseObjectEnumerator) {          // mới nhất trước
        if (MVFBRented(L) == mark) continue;
        [sheet addAction:MVLeft([UIAlertAction actionWithTitle:[self _titleForListing:L number:[all indexOfObject:L] + 1] style:UIAlertActionStyleDefault
                                                handler:^(__unused UIAlertAction *a) {
            MVFBSetRented(L, mark);
            [self _next:^{ [self _showListingsIn:folder]; }];
        }])];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"‹ Quay lại" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        [self _next:^{ [self _showListingsIn:folder]; }];
    }]];
    [self _present:sheet];
}

// Dán chữ trước (ngay trong app), rồi ảnh (SpringBoard chép ảnh -> báo app dán)
+ (void)_pasteListing:(NSDictionary *)L folder:(MVFolder *)folder {
    MVItem *text = L[@"text"], *img = L[@"img"];
    NSMutableDictionary *posted = [([UD dictionaryForKey:kPostedKey] ?: @{}) mutableCopy];
    posted[(text ?: img).uid] = [NSDate date];
    [UD setObject:posted forKey:kPostedKey];
    [[MVStore shared] logFacebookPostForItem:text ?: img];   // 📣 +1 lần đăng FB

    // nhật ký (FBMagic thêm tên nhóm sau khi tích xong)
    NSMutableArray *log = [[self _log] mutableCopy];
    MVFolder *parent = folder.parentID ? [[MVStore shared] folderWithID:folder.parentID] : nil;
    [log addObject:@{ @"date": [NSDate date], @"uid": MVFBKey(L), @"fid": folder.uid ?: @"",
                      @"title": text ? [self _firstLine:text] : @"(chỉ có ảnh)",
                      @"folder": parent ? [NSString stringWithFormat:@"%@ › %@", parent.name, folder.name] : (folder.name ?: @""),
                      @"groups": @[] }];
    if (log.count > 500) [log removeObjectsInRange:NSMakeRange(0, log.count - 500)];
    [UD setObject:log forKey:kLogKey];
    [self _noteRecent:folder];

    // AI: dùng bản viết sẵn, chưa có thì viết ngay (hiện "Claude/Gemini đang viết…")
    if (text && MVAIOn()) {
        NSString *cached = MVAITakeCached(text);
        if (cached) { [UD removeObjectForKey:kAIErrKey]; [self _doPaste:text image:img output:cached]; MVAIPrefetch(text); return; }
        UIAlertController *wait = [UIAlertController alertControllerWithTitle:[MVAIName() stringByAppendingString:@" đang viết…"] message:@"\n" preferredStyle:UIAlertControllerStyleAlert];
        UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        spin.translatesAutoresizingMaskIntoConstraints = NO;
        [spin startAnimating];
        [wait.view addSubview:spin];
        [spin.centerXAnchor constraintEqualToAnchor:wait.view.centerXAnchor].active = YES;
        [spin.bottomAnchor constraintEqualToAnchor:wait.view.bottomAnchor constant:-18].active = YES;
        [[self _topVC] presentViewController:wait animated:YES completion:^{
            MVAIRequest(text.text, ^(NSString *aiOut, NSString *err) {
                [wait dismissViewControllerAnimated:YES completion:^{
                    if (aiOut) { [UD removeObjectForKey:kAIErrKey]; [self _doPaste:text image:img output:aiOut]; MVAIPrefetch(text); }
                    else { [UD setObject:err forKey:kAIErrKey]; [self _scriptOrOriginal:text image:img]; }
                }];
            });
        }];
        return;
    }
    [self _scriptOrOriginal:text image:img];
}

+ (void)_scriptOrOriginal:(MVItem *)text image:(MVItem *)img {
    // "Script khi dán" của thư mục: mỗi lần dán là một bản random mới (giống bảng CopyHTPN)
    NSString *out = nil;
    if (text && [MVScriptRunner scriptForItem:text]) {
        NSString *err = nil;
        out = [MVScriptRunner freshOutputForItem:text error:&err];
        if (!out) {
            UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Script không chạy được" message:err ?: @"Lỗi không rõ."
                                                                preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *x) {
                [gFBResponder becomeFirstResponder];
            }]];
            [a addAction:[UIAlertAction actionWithTitle:@"Dán bản gốc" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x) {
                [self _doPaste:text image:img output:text.text];
            }]];
            [[self _topVC] presentViewController:a animated:YES completion:nil];
            return;
        }
        [MVScriptRunner recordOutput:out forItemUID:text.uid];   // lần sau ra bản khác
    }
    [self _doPaste:text image:img output:out];
}

// Bỏ kiểu chữ đậm / nghiêng FB còn giữ từ bài trước (kiểu gõ của ô), để lệnh Dán không bị bỏ qua
static void MVFBPlainTyping(UIResponder *r) {
    if (![r isKindOfClass:UITextView.class]) return;
    UITextView *tv = (UITextView *)r;
    NSMutableDictionary *ta = [tv.typingAttributes mutableCopy] ?: [NSMutableDictionary dictionary];
    UIFont *f = ta[NSFontAttributeName] ?: tv.font ?: [UIFont systemFontOfSize:17];
    UIFontDescriptorSymbolicTraits tr = f.fontDescriptor.symbolicTraits;
    if (!(tr & (UIFontDescriptorTraitBold | UIFontDescriptorTraitItalic))) return;
    UIFont *plain = [UIFont fontWithDescriptor:[f.fontDescriptor fontDescriptorWithSymbolicTraits:(tr & ~(UIFontDescriptorTraitBold | UIFontDescriptorTraitItalic))]
                                          size:f.pointSize] ?: [UIFont systemFontOfSize:f.pointSize];
    ta[NSFontAttributeName] = plain;
    tv.typingAttributes = ta;
    [MVStore log:@"[FBMagic] tắt kiểu chữ đậm của ô trước khi dán"];
}

// Dán chữ rồi đợi chữ thật sự vào ô gõ (tối đa ~5 giây, chưa thấy thì dán lại 1 lần), xong mới gọi next.
// Không đọc được nội dung ô (ô lạ) thì đợi cố định 1,5 giây như trước.
+ (void)_pasteText:(NSString *)t item:(MVItem *)item then:(void (^)(void))next {
    UIResponder *r = gFBResponder;
    NSUInteger before = MVResponderText(r).length;
    BOOL readable = MVResponderText(r) != nil;
    MVFBPlainTyping(r);                                            // tắt chữ đậm trước rồi mới dán
    [[MVStore shared] pasteLocally:item text:t];
    if (!readable) {
        [MVStore log:@"[FBMagic] ô gõ không đọc được, đợi 1,5s rồi dán ảnh"];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), next);
        return;
    }
    NSUInteger want = MIN((NSUInteger)8, MAX((NSUInteger)1, t.length / 2));
    __block int ticks = 0;
    __block BOOL retried = NO;
    [NSTimer scheduledTimerWithTimeInterval:0.2 repeats:YES block:^(NSTimer *timer) {
        ticks++;
        NSUInteger now = MVResponderText(gFBResponder ?: r).length;
        BOOL landed = now >= before + want;
        if (!landed && !retried && ticks == 7) {
            // 1,4 giây chưa thấy chữ: FB bản mới hay kẹt kiểu chữ đậm của bài trước, lệnh Dán bị bỏ qua
            // → bỏ kiểu đậm đang gõ rồi gõ thẳng chữ vào ô (như bàn phím gõ)
            retried = YES;
            UIResponder *cur = gFBResponder ?: r;
            [cur becomeFirstResponder];
            MVFBPlainTyping(cur);
            BOOL typed = [cur conformsToProtocol:@protocol(UIKeyInput)];
            [MVStore log:@"[FBMagic] chữ chưa vào ô sau 1,4s → %@ (%@)", typed ? @"gõ thẳng chữ" : @"dán lại", NSStringFromClass(cur.class)];
            if (typed) [(id<UIKeyInput>)cur insertText:t];
            else [[MVStore shared] pasteLocally:item text:t];
            return;
        }
        if (!landed && ticks < 26) return;
        [timer invalidate];
        [MVStore log:@"[FBMagic] chữ %@ sau %.1fs → dán ảnh", landed ? @"đã vào ô" : @"VẪN chưa vào ô", ticks * 0.2];
        // chữ vừa vào: cho FB xử lý xong rồi mới thay bộ nhớ tạm bằng ảnh
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), next);
    }];
}

// Dán chữ trước (ngay trong app), rồi ảnh (SpringBoard chép ảnh -> báo app dán)
+ (void)_doPaste:(MVItem *)text image:(MVItem *)img output:(NSString *)out {
    // ô gõ cũ (bài vừa đăng) đã biến mất: lấy lại ô đang gõ hiện tại
    UIResponder *cur = gFBResponder;
    if (!cur || ([cur isKindOfClass:UIView.class] && !((UIView *)cur).window)) {
        gFBResponder = nil;
        [[UIApplication sharedApplication] sendAction:@selector(mvfb_capture:) to:nil from:nil forEvent:nil];
        [MVStore log:@"[FBMagic] ô gõ cũ đã mất → lấy lại: %@", NSStringFromClass([gFBResponder class])];
    }
    [gFBResponder becomeFirstResponder];
    MVStore *store = [MVStore shared];
    [self _next:^{
        if (!gSendMode) notify_post("com.htpn.fbmagic/picked");     // FBMagic: chờ dán xong rồi tích nhóm
        if (text && img) {
            // chữ trước; CHỜ chữ vào ô rồi mới đưa ảnh vào bộ nhớ tạm (FB bản mới đọc bộ nhớ tạm chậm khi
            // vừa đăng bài trước còn đang tải lên → ảnh ghi đè lên chữ trước khi FB kịp đọc → mất chữ)
            NSString *t = out ?: text.text;
            [self _pasteText:t item:text then:^{
                if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"vn.com.vng.zingalo"]) gMultiUntil = CFAbsoluteTimeGetCurrent() + 60;
                [[NSNotificationCenter defaultCenter] postNotificationName:MVArmPasteNotification object:nil];
                [store pasteItem:img text:nil];
            }];
        } else if (text && text.isBundle && text.imageCount) {
            NSMutableArray *idx = [NSMutableArray array];
            for (NSUInteger k = 0; k < text.imageCount; k++) [idx addObject:@(k)];
            [self _pasteText:(out ?: text.text) item:text then:^{
                if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"vn.com.vng.zingalo"]) gMultiUntil = CFAbsoluteTimeGetCurrent() + 60;
                [[NSNotificationCenter defaultCenter] postNotificationName:MVArmPasteNotification object:nil];
                [store pasteItem:text imageIndexes:idx];               // chỉ phần ảnh của tin gộp
            }];
        } else if (text && !text.isBundle) {
            [store pasteLocally:text text:out];
        } else {
            if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"vn.com.vng.zingalo"]) gMultiUntil = CFAbsoluteTimeGetCurrent() + 60;
            [[NSNotificationCenter defaultCenter] postNotificationName:MVArmPasteNotification object:nil];
            [store pasteItem:(text ?: img) text:out];                // tin gộp: SpringBoard làm mới ảnh nếu có script
        }
    }];
}

// Gửi khách 1 hoặc nhiều căn, từng căn một: dán căn 1 -> bạn bấm Gửi -> ô chat trống lại
// -> tự dán căn tiếp theo. Mở lại bảng chọn thì huỷ hàng chờ.
static NSMutableArray<NSDictionary *> *gQueue;
static NSUInteger gQueueTotal;
static NSTimer *gQueueTimer;

static NSString *MVResponderText(UIResponder *r) {
    if ([r respondsToSelector:@selector(text)]) {
        id t = ((id (*)(id, SEL))objc_msgSend)(r, @selector(text));
        if ([t isKindOfClass:NSString.class]) return t;
        if ([t isKindOfClass:NSAttributedString.class]) return [(NSAttributedString *)t string];
    }
    if ([r conformsToProtocol:@protocol(UITextInput)]) {
        id<UITextInput> ti = (id<UITextInput>)r;
        UITextRange *all = [ti textRangeFromPosition:ti.beginningOfDocument toPosition:ti.endOfDocument];
        return all ? [ti textInRange:all] : nil;
    }
    return nil;
}

+ (void)_stopQueue {
    [gQueueTimer invalidate];
    gQueueTimer = nil;
    gQueue = nil;
    gQueueTotal = 0;
}

// Nút "Gửi căn" + công tắc script bật (nhấn giữ nút): chữ = bản random mới từ script của thư mục.
// nil = bản gốc (công tắc tắt, thư mục chưa gắn script, hoặc script lỗi)
// căn chung cư? (tên thư mục hoặc nhóm cha có "CC" / "chung cư")
static BOOL MVFBFolderIsCC(MVFolder *f) {
    MVStore *st = [MVStore shared];
    for (MVFolder *x = f; x; x = x.parentID ? [st folderWithID:x.parentID] : nil) {
        NSString *n = [[x.name stringByFoldingWithOptions:NSDiacriticInsensitiveSearch | NSCaseInsensitiveSearch locale:nil] lowercaseString];
        n = [n stringByReplacingOccurrencesOfString:@"đ" withString:@"d"];
        if ([n hasPrefix:@"cc"] || [n containsString:@"chung cu"]) return YES;
        if ([n hasPrefix:@"nc"] || [n containsString:@"nguyen can"]) return NO;
        if (!x.parentID) break;
    }
    return NO;
}

+ (NSString *)_sendOutputFor:(MVItem *)text {
    if (!MVSendScriptOn() || !text) return nil;
    MVStore *st = [MVStore shared];
    [st reloadFromSnapshotIfChanged];                                   // script vừa gắn ở bảng: lấy bản mới
    MVFolder *f = text.folderID ? [st folderWithID:text.folderID] : nil;
    NSString *name = [MVScriptRunner scriptForFolder:f];
    {   // nhật ký: cả chuỗi thư mục cha và script từng cấp
        NSMutableArray *chain = [NSMutableArray array];
        for (MVFolder *x = f; x && chain.count < 6; x = x.parentID ? [st folderWithID:x.parentID] : nil)
            [chain addObject:[NSString stringWithFormat:@"%@[%@]", x.name, x.scriptName ?: @"-"]];
        [MVStore log:@"gửi căn: chuỗi thư mục %@", [chain componentsJoinedByString:@" › "]];
    }
    NSString *dir = [MVScriptRunner scriptsDirectory];
    [MVStore log:@"gửi căn + script: fromKey=%d folder=%@ script=%@ dir=%@ có file=%d", (int)gSendFromKey, f.name ?: @"-", name ?: @"-",
                 dir, (int)(name && [[NSFileManager defaultManager] fileExistsAtPath:[dir stringByAppendingPathComponent:name]])];
    if (!gSendFromKey) return nil;
    // công tắc đang bật mà không chạy được script: báo rõ lý do (gửi bản gốc)
    if (!f) { [MVToast showMessage:@"Căn này không nằm trong thư mục nào → gửi bản gốc"]; return nil; }
    if (!name) {
        // thư mục chưa gắn script riêng: dùng script của nút CC / NC (căn CC hay NC xem theo tên thư mục)
        BOOL cc = MVFBFolderIsCC(f);
        NSString *btn = [MVKeyBar buttonScriptName:cc];
        if (!btn) { [MVToast showMessage:[NSString stringWithFormat:@"Thư mục “%@” chưa gắn script, nút %@ cũng chưa có script → gửi bản gốc", f.name, cc ? @"CC" : @"NC"]]; return nil; }
        NSString *err = nil;
        NSString *out = [MVScriptRunner run:btn input:text.text ?: @"" error:&err];
        [MVStore log:@"gửi căn + script nút %@ (%@): %@", cc ? @"CC" : @"NC", btn, out.length ? @"ok" : (err ?: @"rỗng")];
        if (!out.length) { [MVToast showMessage:[@"Script lỗi, gửi bản gốc · " stringByAppendingString:err ?: @"lỗi không rõ"]]; return nil; }
        return out;
    }
    if (![MVScriptRunner scriptForItem:text]) {
        [MVToast showMessage:[NSString stringWithFormat:@"Không thấy file script “%@” trong app này. Mở bảng CopyHTPN 1 lần rồi thử lại", name]];
        return nil;
    }
    NSString *err = nil;
    NSString *out = [MVScriptRunner freshOutputForItem:text error:&err];
    if (!out.length) { [MVToast showMessage:[@"Script lỗi, gửi bản gốc · " stringByAppendingString:err ?: @"lỗi không rõ"]]; return nil; }
    [MVScriptRunner recordOutput:out forItemUID:text.uid];   // căn sau / lần sau ra bản khác
    return out;
}

+ (void)_pasteTextOnly:(NSDictionary *)L {
    MVItem *text = L[@"text"];
    NSString *t = [self _sendOutputFor:text] ?: text.text;
    if (!t.length) return;
    UIResponder *cur = gFBResponder;
    if (!cur || ([cur isKindOfClass:UIView.class] && !((UIView *)cur).window)) {
        gFBResponder = nil;
        [[UIApplication sharedApplication] sendAction:@selector(mvfb_capture:) to:nil from:nil forEvent:nil];
    }
    [gFBResponder becomeFirstResponder];
    [self _next:^{ [self _pasteText:t item:text then:^{}]; }];
}

+ (void)_commentListing:(NSDictionary *)L {
    MVItem *text = L[@"text"], *img = L[@"img"] ?: (text.imageCount ? text : nil);
    if (!img.imageCount) return;
    BOOL fbMagic = !gSendMode && !gHDMode && !gBatchPick;   // bảng FBMagic: chạy như chạm vào tin (tự tích nhóm, tính lượt đăng)
    if (fbMagic) {
        notify_post("com.htpn.fbmagic/picked");
        if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.facebook.Facebook"]) [[MVStore shared] logFacebookPostForItem:text ?: img];
    }
    NSString *t = nil;
    if (text.text.length) t = MVCommentShort() ? MVCommentShortText(text) : ([self _sendOutputFor:text] ?: text.text);
    UIResponder *cur = gFBResponder;
    if (!cur || ([cur isKindOfClass:UIView.class] && !((UIView *)cur).window)) {
        gFBResponder = nil;
        [[UIApplication sharedApplication] sendAction:@selector(mvfb_capture:) to:nil from:nil forEvent:nil];
    }
    [gFBResponder becomeFirstResponder];
    MVItem *cap = text ?: img;
    void (^image)(void) = ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:@"MVArmPasteMulti" object:nil];   // nhận lần dán ảnh ghép (dựng mất vài giây)
        [[MVStore shared] pasteComment:nil item:img caption:cap];
    };
    [self _next:^{
        if (t.length && text) [self _pasteText:t item:text then:image];
        else image();
    }];
}

+ (void)_sendOne:(NSDictionary *)L {
    MVItem *text = L[@"text"];
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.facebook.Facebook"])   // Gửi căn / Gửi HD trong app Facebook = đăng tay → 📣 +1
        [[MVStore shared] logFacebookPostForItem:text ?: L[@"img"]];
    NSString *out = [self _sendOutputFor:text];
    BOOL inZalo = [NSBundle.mainBundle.bundleIdentifier isEqualToString:kZaloApp];
    if (gHDMode || (gWandZalo && inZalo)) {   // Gửi HD (mọi app): chữ vào ô chat, ảnh gốc qua bảng Chia sẻ (Zalo: tự chạm Zalo)
        if (!out) { [self _next:^{ [self _zaloShare:L]; }]; return; }
        MVItem *img = L[@"img"] ?: (text.imageCount ? text : nil);
        [self _next:^{ [self _zaloShareText:text text:out images:img.imageCount ? @[ img ] : @[]]; }];
        return;
    }
    [self _doPaste:text image:L[@"img"] output:out];      // không tính lượt đăng
}

// Messenger: nút gửi cạnh ô chat (nhãn "Gửi" / "Send"), tâm theo toạ độ màn hình
static BOOL MVFindSendButton(CGPoint *out) {
    UIWindow *w = MVKeyWindow();
    NSMutableArray *views = [NSMutableArray array];
    MVCollectViews(w, UIView.class, views);
    CGFloat H = w.bounds.size.height;
    UIView *best = nil;
    for (UIView *v in views) {
        NSString *a = [v.accessibilityLabel lowercaseString];
        if (![a isEqualToString:@"gửi"] && ![a isEqualToString:@"send"]) continue;
        CGRect f = [v convertRect:v.bounds toView:nil];
        if (f.size.width < 10 || f.size.width > 120 || f.origin.y < H * 0.3) continue;   // nút nhỏ, nửa dưới màn hình
        if (!best || f.origin.y > [best convertRect:best.bounds toView:nil].origin.y) best = v;
    }
    if (!best) {
        // Dự phòng: mũi tên gửi nằm sát mép phải, ngang dòng cuối ô chat
        // (đo trên 14 Pro Max: tâm ~ (404, 547) khi đáy ô chat ở ~567)
        UIView *tv = [gFBResponder isKindOfClass:UIView.class] ? (UIView *)gFBResponder : nil;
        if (!tv.window) return NO;
        CGRect r = [tv convertRect:tv.bounds toView:nil];
        CGFloat bottom = CGRectGetMaxY(r);
        for (UIView *x = tv.superview; x && x != w; x = x.superview) {           // khung ô chat bao quanh chữ
            CGRect fx = [x convertRect:x.bounds toView:nil];
            if (fx.size.width > w.bounds.size.width * 0.95 || fx.size.height > H * 0.6) break;
            bottom = MAX(bottom, CGRectGetMaxY(fx));
        }
        *out = [w convertPoint:CGPointMake(w.bounds.size.width - 26, bottom - 20) toCoordinateSpace:w.screen.fixedCoordinateSpace];
        NSLog(@"[FBMagic] nút Gửi (dự phòng) tại %.0f, %.0f", out->x, out->y);
        return YES;
    }
    CGRect f = [best convertRect:best.bounds toView:nil];
    *out = [w convertPoint:CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f)) toCoordinateSpace:w.screen.fixedCoordinateSpace];
    return YES;
}

// Tự bấm Gửi sau khi chữ + ảnh đã dán, chờ ô chat trống lại rồi gọi done
+ (void)_autoSend:(void (^)(void))done {
    __block int ticks = 0;
    __block BOOL tapped = NO;
    [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t) {
        ++ticks;
        if (!gQueueTotal) { [t invalidate]; return; }                            // đã huỷ
        if (!tapped) {
            CGPoint p;
            if (ticks >= 2 && MVFindSendButton(&p)) { tapped = YES; ticks = 0; MVAskSBTap(p); return; }
            if (ticks > 30) { [t invalidate]; MVExtToast(@"không thấy nút Gửi, bạn bấm tay giúp"); [self _watchQueue]; }
            return;
        }
        NSString *txt = [MVResponderText(gFBResponder) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (txt.length && ticks < 20) return;                                    // chưa gửi xong
        [t invalidate];
        if (txt.length) { MVExtToast(@"chưa gửi được, bạn bấm Gửi giúp"); [self _watchQueue]; return; }
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), done);
    }];
}

// Messenger: dán căn -> chờ ảnh dán xong -> tự bấm Gửi -> căn tiếp theo
+ (void)_autoSendNext {
    if (!gQueue.count) { [self _stopQueue]; return; }
    NSDictionary *L = gQueue.firstObject;
    [gQueue removeObjectAtIndex:0];                                          // gQueue = các căn còn chờ
    NSUInteger k = gQueueTotal - gQueue.count;
    [self _sendOne:L];
    MVExtToast([NSString stringWithFormat:@"đang gửi căn %lu/%lu", (unsigned long)k, (unsigned long)gQueueTotal]);
    MVItem *img = L[@"img"];
    double wait = img.imageCount ? 3.5 + 0.3 * img.imageCount : 1.5;         // chờ ảnh dán xong
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (!gQueueTotal) return;                                            // đã huỷ
        [self _autoSend:^{
            if (gQueue.count) [self _autoSendNext];
            else { MVExtToast([NSString stringWithFormat:@"đã gửi xong %lu căn", (unsigned long)gQueueTotal]); [self _stopQueue]; }
        }];
    });
}

+ (void)_sendListings:(NSArray<NSDictionary *> *)Ls {
    [self _stopQueue];
    if (!Ls.count) { [gFBResponder becomeFirstResponder]; return; }
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.facebook.Messenger"]) {   // tự gửi từng căn
        gQueue = [Ls mutableCopy];
        gQueueTotal = Ls.count;
        [self _autoSendNext];
        return;
    }
    [self _sendOne:Ls.firstObject];
    if (Ls.count == 1) return;
    gQueue = [[Ls subarrayWithRange:NSMakeRange(1, Ls.count - 1)] mutableCopy];
    gQueueTotal = Ls.count;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        MVExtToast([NSString stringWithFormat:@"căn 1/%lu đã dán · bấm Gửi, mình dán tiếp căn 2", (unsigned long)gQueueTotal]);
    });
    [self _watchQueue];
}

// Chờ bạn gửi căn vừa dán: ô chat có chữ rồi trống lại (và không còn bảng nào đang mở)
+ (void)_watchQueue {
    __block BOOL filled = NO;
    __block int empty = 0;
    __block int ticks = 0;
    [gQueueTimer invalidate];
    gQueueTimer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *t) {
        if (!gQueue.count || ++ticks > 1200) { [self _stopQueue]; return; }      // tối đa ~10 phút mỗi căn
        if (ticks < 6) return;                                                   // chờ dán xong
        UIViewController *root = MVKeyWindow().rootViewController;
        if (root.presentedViewController) { empty = 0; return; }                 // đang mở bảng Chia sẻ / màn khác
        NSString *txt = [MVResponderText(gFBResponder) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (txt.length) { filled = YES; empty = 0; return; }
        if (!filled) return;
        if (++empty < 3) return;                                                 // trống ổn định ~1,5 giây = đã gửi
        [t invalidate];
        gQueueTimer = nil;
        NSDictionary *L = gQueue.firstObject;
        [gQueue removeObjectAtIndex:0];
        NSUInteger k = gQueueTotal - gQueue.count;
        MVExtToast(gQueue.count ? [NSString stringWithFormat:@"căn %lu/%lu · bấm Gửi, mình dán tiếp căn %lu", (unsigned long)k, (unsigned long)gQueueTotal, (unsigned long)k + 1]
                                : [NSString stringWithFormat:@"căn %lu/%lu (căn cuối)", (unsigned long)k, (unsigned long)gQueueTotal]);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self _sendOne:L];
            if (gQueue.count) [self _watchQueue]; else gQueue = nil;
        });
    }];
}

// Zalo: dán chữ vào ô chat như bình thường, rồi làm như nút Chia sẻ của CopyHTPN:
// lấy ảnh gốc từ SpringBoard -> bảng Chia sẻ (chỉ ảnh) -> bạn chọn Zalo -> tweak tự gõ tên
// cuộc trò chuyện đang mở và tích chọn -> bạn bấm Gửi.
+ (void)_zaloShare:(NSDictionary *)L {
    MVItem *text = L[@"text"], *img = L[@"img"] ?: (text.imageCount ? text : nil);
    [self _zaloShareText:text text:text.text images:img.imageCount ? @[ img ] : @[]];
}

+ (void)_zaloShareText:(MVItem *)text text:(NSString *)str images:(NSArray<MVItem *> *)imgs {
    NSString *name = MVZaloChatTitle();
    BOOL inZalo = [NSBundle.mainBundle.bundleIdentifier isEqualToString:kZaloApp];
    NSDictionary *pr = [NSDictionary dictionaryWithContentsOfFile:[NSHomeDirectory() stringByAppendingPathComponent:@"tmp/CopyHTPN/settings.plist"]][@"allPrefs"];
    id tf = [pr isKindOfClass:NSDictionary.class] ? pr[@"zaloTextFirst"] : nil;
    BOOL textFirst = inZalo && imgs.count && text && str.length && (!tf || [tf boolValue]);
    if (text && str.length) {                                                // 1. chữ vào ô chat
        [gFBResponder becomeFirstResponder];
        [self _next:^{ [[MVStore shared] pasteLocally:text text:str]; }];
    }
    if (!imgs.count) return;
    if (textFirst) {                                                         // Zalo: gửi chữ trước, xong mới mở chia sẻ ảnh
        for (MVItem *img in imgs) [[MVStore shared] requestFullImagesForItem:img];   // xin ảnh gốc sẵn trong lúc gửi chữ
        [self _sendTextThen:^{ [self _zaloShareImages:imgs name:name]; }];
        return;
    }
    [self _zaloShareImages:imgs name:name];
}

// Chữ đã dán trong ô chat: tự bấm Gửi (không thấy nút thì chờ bạn bấm), ô chat trống lại thì chạy tiếp
+ (void)_sendTextThen:(void (^)(void))next {
    __block int ticks = 0;
    __block BOOL tapped = NO, filled = NO, done = NO;
    [NSTimer scheduledTimerWithTimeInterval:0.4 repeats:YES block:^(NSTimer *t) {
        if (done) { [t invalidate]; return; }
        ++ticks;
        NSString *txt = [MVResponderText(gFBResponder) stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (txt.length) filled = YES;
        if (!tapped && filled && ticks >= 3) {
            CGPoint p;
            if (MVFindSendButton(&p)) { tapped = YES; MVAskSBTap(p); [MVStore log:@"Gửi HD: tự bấm Gửi chữ trước"]; return; }
        }
        if (filled && !txt.length) {                                         // chữ đã gửi
            done = YES; [t invalidate];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), next);
            return;
        }
        if (ticks == 15 && txt.length) MVExtToast(@"bấm Gửi chữ, mình mở ảnh ngay sau");
        if (ticks > 150 || (!filled && ticks > 12)) {                        // ~1 phút / dán chữ không được: mở ảnh luôn
            done = YES; [t invalidate];
            next();
        }
    }];
}

+ (void)_zaloShareImages:(NSArray<MVItem *> *)imgs name:(NSString *)name {
    if (name.length && [NSBundle.mainBundle.bundleIdentifier isEqualToString:kZaloApp]) {
        MVWriteShareTarget(name);
        [MVZaloShare rememberChat:name];   // màn Chia sẻ của Zalo (MVZaloShare) đọc tên ở đây để tự chạm ô Tìm kiếm + gõ tên + tick
    }
    for (MVItem *img in imgs) [[MVStore shared] requestFullImagesForItem:img];   // 2. xin ảnh gốc từ SpringBoard
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIAlertController *wait = [UIAlertController alertControllerWithTitle:@"Đang chuẩn bị ảnh…" message:nil preferredStyle:UIAlertControllerStyleAlert];
        [[self _topVC] presentViewController:wait animated:YES completion:^{ [self _shareImages:imgs tries:0 wait:wait]; }];
    });
}

// Thu nhỏ ảnh (cạnh dài tối đa maxSide px): tiện ích chia sẻ của Zalo bị iOS giới hạn bộ nhớ,
// nhiều ảnh gốc to là nó bị tắt ngay (màn tối một chút rồi trở lại).
static UIImage *MVShrink(UIImage *im, CGFloat maxSide) {
    CGSize px = CGSizeMake(im.size.width * im.scale, im.size.height * im.scale);
    CGFloat k = maxSide / MAX(px.width, px.height);
    if (k >= 1) return im;
    CGSize sz = CGSizeMake(floor(px.width * k), floor(px.height * k));
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat];
    f.scale = 1; f.opaque = YES;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:f] imageWithActions:^(__unused UIGraphicsImageRendererContext *c) {
        [im drawInRect:CGRectMake(0, 0, sz.width, sz.height)];
    }];
}

+ (void)_shareImages:(NSArray<MVItem *> *)imgs tries:(int)tries wait:(UIAlertController *)wait {
    MVStore *store = [MVStore shared];
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"FBMagic-share"];
    if (tries == 0) [fm removeItemAtPath:dir error:nil];
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSMutableArray *files = [NSMutableArray array];
    BOOL ready = YES;
    NSUInteger num = 0;
    for (MVItem *img in imgs) {
        for (NSUInteger k = 0; k < img.imageCount && ready; k++) @autoreleasepool {
            NSString *p = [dir stringByAppendingFormat:@"/anh-%02lu.jpg", (unsigned long)++num];
            if (![fm fileExistsAtPath:p]) {
                UIImage *im = [store fullImageForItem:img index:k];
                if (!im) { ready = NO; break; }
                [UIImageJPEGRepresentation(MVShrink(im, 1600), 0.8) writeToFile:p atomically:YES];
            }
            [files addObject:[NSURL fileURLWithPath:p]];
        }
        if (!ready) break;
    }
    if (!ready && tries < 80) {                                              // tối đa ~20 giây
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self _shareImages:imgs tries:tries + 1 wait:wait];
        });
        return;
    }
    [wait dismissViewControllerAnimated:YES completion:^{
        if (!ready) { [self _alert:@"Không lấy được ảnh của căn này. Thử lại sau giây lát."]; return; }
        UIViewController *top = [self _topVC];
        NSString *ext = [self _zaloShareExtensionID];
        // Bảng Chia sẻ của iOS rồi tự bấm icon Zalo
        UIActivityViewController *sh = [[UIActivityViewController alloc] initWithActivityItems:files applicationActivities:nil];
        sh.popoverPresentationController.sourceView = top.view;
        sh.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(top.view.bounds), CGRectGetMaxY(top.view.bounds) - 40, 1, 1);
        [top presentViewController:sh animated:YES completion:^{
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:kZaloApp]) [self _tapZaloIn:sh extension:ext tries:0];   // app khác: bạn tự chọn nơi gửi
            });
        }];
    }];
}

// Zalo nằm trong danh sách app của bảng Chia sẻ: chọn nó như bạn tự bấm.
// Từ iOS 16 bảng Chia sẻ chạy ở tiến trình riêng (ShareSheetUI), nên ô Zalo không nằm trong
// sh.view: nhờ CopyHTPN ở tiến trình đó bấm hộ (MVShareSheetTapZalo).
+ (void)_tapZaloIn:(UIActivityViewController *)sh extension:(NSString *)ext tries:(int)tries {
    if (!sh.view.window || sh.isBeingDismissed) return;              // đã mở Zalo / bạn đã đóng
    if (tries == 0) {
        SEL perform = NSSelectorFromString(@"_performActivityOfType:");
        if (ext && [sh respondsToSelector:perform]) ((void (*)(id, SEL, id))objc_msgSend)(sh, perform, ext);
    }
    if (tries == 1) notify_post("com.htpn.fbmagic/tapzalo");          // nhờ tiến trình bảng Chia sẻ bấm hộ
    if (tries == 3) notify_post("com.htpn.fbmagic/tapxy");            // chưa được: SpringBoard chạm thật vào toạ độ icon Zalo
    if (MVTapZaloCell(sh.view) || MVTapZaloCell(nil)) return;        // bảng nằm ngay trong app
    if (tries == 10 && sh.view.window && !sh.isBeingDismissed)   // không hiện thông báo xanh nữa (Zalo thường đã mở), chỉ ghi nhật ký
        [MVStore log:@"Gửi HD: chưa thấy tự bấm được Zalo · %@", gTapZaloInfo ?: @"?"];
    if (tries < 10) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self _tapZaloIn:sh extension:ext tries:tries + 1];
        });
    }
}

+ (NSString *)_zaloShareExtensionID {
    for (NSURL *u in [NSFileManager.defaultManager contentsOfDirectoryAtURL:NSBundle.mainBundle.builtInPlugInsURL
                                                  includingPropertiesForKeys:nil options:0 error:nil]) {
        NSBundle *b = [NSBundle bundleWithURL:u];
        if ([[b objectForInfoDictionaryKey:@"NSExtension"][@"NSExtensionPointIdentifier"] isEqualToString:@"com.apple.share-services"])
            return b.bundleIdentifier;
    }
    return nil;
}

+ (void)load {
    // Tiện ích chia sẻ của Zalo (chạy riêng): tự gõ tên người nhận nếu được gửi từ cây đũa
    NSString *bid = NSBundle.mainBundle.bundleIdentifier;
    NSString *path = NSBundle.mainBundle.bundlePath;
    // Không mở NSBundle của app khác ở đây: +load chạy rất sớm, làm vậy trong tiện ích chia sẻ làm nó bị tắt
    BOOL zaloExt = [path.pathExtension isEqualToString:@"appex"] &&
                   ([bid hasPrefix:[kZaloApp stringByAppendingString:@"."]] || [path containsString:@"/Zalo.app/PlugIns/"]);
    // Bảng Chia sẻ của iOS chạy ở tiến trình hệ thống riêng: nghe lệnh "tapzalo" để bấm hộ icon Zalo.
    // Chỉ tiến trình đang hiện bảng có "AirDrop" mới bấm. Hoãn lại, không làm gì lúc +load.
    if ([bid isEqualToString:@"com.apple.springboard"]) {
        dispatch_async(dispatch_get_main_queue(), ^{ MVSpringBoardListen(); });
        return;
    }
    if (!zaloExt && ![bid isEqualToString:kZaloApp])
        dispatch_async(dispatch_get_main_queue(), ^{ MVShareSheetListen(); });
    if (zaloExt && !gWandZalo) return;                                   // đã bỏ: luồng tự động của cây đũa trong Zalo
    if (zaloExt) {
        // Tiện ích hay được dùng lại cho lần chia sẻ sau (không nạp lại): chạy lại mỗi khi màn Chia sẻ hiện ra
        void (^kick)(void) = ^{
            static CFAbsoluteTime last;
            if (CFAbsoluteTimeGetCurrent() - last < 4) return;           // 1 lần mỗi lượt chia sẻ
            last = CFAbsoluteTimeGetCurrent();
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                @try { MVExtToast(@"đã nạp"); MVZaloExtensionStart(); } @catch (__unused id e) {}
            });
        };
        dispatch_async(dispatch_get_main_queue(), ^{
            kick();
            NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
            for (NSString *n in @[ @"NSExtensionHostDidBecomeActiveNotification", @"NSExtensionHostWillEnterForegroundNotification",
                                   UIWindowDidBecomeVisibleNotification, UIApplicationDidBecomeActiveNotification ])
                [nc addObserverForName:n object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *x) { kick(); }];
        });
        return;
    }
    // Nút "Gửi căn" trên bàn phím (mọi app): mở bảng thư mục ở chế độ gửi - chọn căn là dán chữ + ảnh
    [[NSNotificationCenter defaultCenter] addObserverForName:@"MVFBSendRequest" object:nil queue:NSOperationQueue.mainQueue
                                                  usingBlock:^(__unused NSNotification *n) { gForceSend = YES; [self show]; }];
    // Nút "Gửi HD" trong Zalo: cùng giao diện Gửi căn, ảnh gốc gửi qua màn Chia sẻ của Zalo
    [[NSNotificationCenter defaultCenter] addObserverForName:@"MVFBHDRequest" object:nil queue:NSOperationQueue.mainQueue
                                                  usingBlock:^(__unused NSNotification *n) { gForceSend = YES; gHDReq = YES; [self show]; }];
    // Facebook: đăng tin. Messenger / Zalo: gửi thông tin căn cho khách.
    NSArray *apps = @[ @"com.facebook.Facebook", @"com.facebook.Messenger", @"vn.com.vng.zingalo" ];
    if (![apps containsObject:NSBundle.mainBundle.bundleIdentifier]) return;
    [[NSNotificationCenter defaultCenter] addObserverForName:MVFBPickRequestNotification object:nil
                                                       queue:NSOperationQueue.mainQueue
                                                  usingBlock:^(__unused NSNotification *n) { [self show]; }];
}

@end

// Thanh nút bàn phím → nút "AI": viết lại theo khung bài quen thuộc (✨ tiêu đề / 🏠 / 📍 / 💰 / 📞),
// bỏ dòng hoa hồng (HH, phí môi giới), số liên hệ là số của mình, thêm hashtag thường không dấu.
static NSString *MVKBStripCommission(NSString *t) {
    NSMutableArray *keep = [NSMutableArray array];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"(^|[^a-zà-ỹ])(hh|hoa hồng|hoa hong|phí môi giới|phi moi gioi|phí:|phí\\s*\\d|commission)"
                                                                         options:NSRegularExpressionCaseInsensitive error:nil];
    for (NSString *line in [t componentsSeparatedByString:@"\n"])
        if (![re firstMatchInString:line options:0 range:NSMakeRange(0, line.length)]) [keep addObject:line];
    NSString *o = [keep componentsJoinedByString:@"\n"];
    // bỏ số điện thoại khỏi phần kiểm tra số liệu (AI dùng số của mình)
    NSRegularExpression *ph = [NSRegularExpression regularExpressionWithPattern:@"(\\+?84|0)[\\d .]{8,13}\\d" options:0 error:nil];
    return [ph stringByReplacingMatchesInString:o options:0 range:NSMakeRange(0, o.length) withTemplate:@""];
}

NSString *MVKBAIName(void) { return MVAINameFor(YES); }
NSDictionary *MVKBAISettings(void) { return MVFBSettings(); }
void MVKBAIRewrite(NSString *orig, NSString *templateBody, void (^done)(NSString *out, NSString *err)) {
    if (!MVAIOnKB()) { done(nil, @"Chưa có khoá AI cho nút AI: Cài đặt → CopyHTPN → Facebook → dán khoá Claude hoặc Gemini, rồi mở bảng CopyHTPN 1 lần trong app này"); return; }
    NSDictionary *st = MVFBSettings();
    NSString *phone = [st[@"allPrefs"][@"keyBarPhone"] isKindOfClass:NSString.class] && [st[@"allPrefs"][@"keyBarPhone"] length] ? st[@"allPrefs"][@"keyBarPhone"] : @"+84 977.003.393";
    NSString *body = templateBody.length ? templateBody : MVAIDefaultTemplates().firstObject[@"body"];
    body = [body stringByReplacingOccurrencesOfString:@"{SĐT}" withString:phone];
    body = [body stringByReplacingOccurrencesOfString:@"{SDT}" withString:phone];
    NSString *sys = [NSString stringWithFormat:
        @"Bạn là môi giới cho thuê nhà ở Hà Nội, viết lại tin đăng Facebook bằng tiếng Việt theo ĐÚNG khung sau (giữ nguyên emoji, cách xuống dòng và bố cục; chỗ <…> là phần bạn điền từ bản gốc, bỏ dòng nào bản gốc không có thông tin):\n\n"
        @"%@\n\n"
        @"QUY TẮC:\n"
        @"1. Giữ CHÍNH XÁC giá, diện tích, số tầng, số phòng, tên dự án/đường/khu, nội thất, công năng.\n"
        @"2. BỎ HẲN mọi thông tin hoa hồng/phí môi giới (HH, phí %%, hoa hồng) và số điện thoại/tên nguồn trong bản gốc; số liên hệ luôn là %@.\n"
        @"3. Không bịa thêm thông tin. Mỗi lần đổi cách diễn đạt các ý cho khác nhau nhưng tự nhiên.\n"
        @"4. Hashtag (nếu khung có) viết thường, không dấu. Không dùng markdown (**, # tiêu đề).\n"
        @"Chỉ trả về bài đăng.", body, phone];
    MVAIRequestWith(orig, sys, MVKBStripCommission(orig), YES, done);
}

// ✍️ Giọng viết của bạn: chèn bài mẫu vào lệnh cho AI (kb = nút AI / Chat; không = FBMagic)
extern NSArray<NSString *> *MVAIVoiceSamplesNow(void);
static NSString *MVAIVoiceBlock(BOOL kb) {
    NSDictionary *st = MVFBSettings();
    BOOL on = kb ? (st[@"aiVoiceKB"] ? [st[@"aiVoiceKB"] boolValue] : YES) : [st[@"aiVoiceFB"] boolValue];
    if (!on) return @"";
    NSArray *s = MVAIVoiceSamplesNow();
    if (!s.count) return @"";
    NSMutableString *b = [NSMutableString stringWithString:
        @"\n\nGIỌNG VIẾT CỦA NGƯỜI DÙNG — dưới đây là các bài họ tự viết. Hãy viết theo ĐÚNG phong cách này: bố cục, cách đặt tiêu đề, "
        @"emoji đầu dòng, độ dài câu, cách xưng hô, cách ghi giá/mã/liên hệ, hashtag. CHỈ học cách viết, KHÔNG lấy bất kỳ thông tin nhà nào "
        @"(địa chỉ, giá, số tầng, SĐT, mã) từ bài mẫu; thông tin chỉ lấy từ tin gốc. Quy tắc về \"chính chủ\" ở trên vẫn áp dụng.\n"];
    for (NSUInteger i = 0; i < s.count; i++) [b appendFormat:@"--- Bài mẫu %lu ---\n%@\n", (unsigned long)i + 1, s[i]];
    return b;
}

// 🎙 Chép lời: gửi file ghi âm cho Gemini. Không có khoá Gemini -> noGemini = YES (dùng nhận giọng nói của iPhone)
void MVKBAITranscribe(NSString *wavPath, void (^done)(NSString *text, NSString *err, BOOL noGemini)) {
    NSDictionary *st = MVFBSettings();
    NSString *key = st[@"fbmGeminiKey"];
    if (![key isKindOfClass:NSString.class] || key.length < 10) { done(nil, nil, YES); return; }
    NSData *wav = [NSData dataWithContentsOfFile:wavPath];
    if (!wav.length) { done(nil, @"Không đọc được file ghi âm", NO); return; }
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:
        @"https://generativelanguage.googleapis.com/v1beta/models/gemini-flash-latest:generateContent"]];
    r.HTTPMethod = @"POST";
    r.timeoutInterval = 90;
    [r setValue:key forHTTPHeaderField:@"x-goog-api-key"];
    [r setValue:@"application/json" forHTTPHeaderField:@"content-type"];
    r.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{
        @"contents": @[ @{ @"role": @"user", @"parts": @[
            @{ @"text": @"Chép lại chính xác lời nói tiếng Việt trong đoạn ghi âm (người Hà Nội nói về nhà cho thuê). Viết số bằng chữ số (8 triệu, 4 tầng, 3 phòng ngủ, 40m2). Chỉ trả về đúng lời đã chép, không thêm gì." },
            @{ @"inline_data": @{ @"mime_type": @"audio/wav", @"data": [wav base64EncodedStringWithOptions:0] } } ] } ],
        @"generationConfig": @{ @"temperature": @0.1, @"thinkingConfig": @{ @"thinkingLevel": @"low" } }
    } options:0 error:nil];
    [[NSURLSession.sharedSession dataTaskWithRequest:r completionHandler:^(NSData *data, NSURLResponse *resp, NSError *error) {
        NSDictionary *j = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        NSMutableString *t = [NSMutableString string];
        NSString *err = error.localizedDescription;
        if ([j isKindOfClass:NSDictionary.class]) {
            if ([j[@"error"] isKindOfClass:NSDictionary.class]) err = [NSString stringWithFormat:@"Gemini: %@", j[@"error"][@"message"] ?: @"lỗi"];
            NSArray *c = j[@"candidates"];
            NSArray *parts = [c isKindOfClass:NSArray.class] && [c.firstObject isKindOfClass:NSDictionary.class] ? c.firstObject[@"content"][@"parts"] : nil;
            if ([parts isKindOfClass:NSArray.class])
                for (NSDictionary *pt in parts) if ([pt isKindOfClass:NSDictionary.class] && ![pt[@"thought"] boolValue] && [pt[@"text"] isKindOfClass:NSString.class]) [t appendString:pt[@"text"]];
        }
        NSString *out = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        dispatch_async(dispatch_get_main_queue(), ^{ done(out.length ? out : nil, out.length ? nil : (err ?: @"Không nghe rõ, nói lại nhé"), NO); });
    }] resume];
}

// 💬 Chat với AI (MVAIChat): làm theo lệnh tự gõ, sửa tiếp nhiều lượt. Chỉ cảnh báo (không bỏ bài) khi mất số liệu.
void MVKBAIChat(NSString *orig, NSArray<NSDictionary *> *turns, NSString *cmd, void (^done)(NSString *out, NSString *warn, NSString *err)) {
    if (!MVAIOnKB()) { done(nil, nil, @"Chưa có khoá AI cho nút AI: Cài đặt → CopyHTPN → Facebook → dán khoá Claude hoặc Gemini, rồi mở bảng CopyHTPN 1 lần trong app này"); return; }
    NSDictionary *st = MVFBSettings();
    NSString *phone = [st[@"allPrefs"][@"keyBarPhone"] isKindOfClass:NSString.class] && [st[@"allPrefs"][@"keyBarPhone"] length] ? st[@"allPrefs"][@"keyBarPhone"] : @"+84 977.003.393";
    NSString *sys = [NSString stringWithFormat:
        @"Bạn là trợ lý viết tin đăng cho thuê nhà ở Hà Nội (Hà Đông) để đăng nhóm Facebook, làm việc cho một người môi giới. "
        @"Làm đúng theo yêu cầu của người dùng, viết thoải mái, tự nhiên, hay như khi chat trong app AI — không cần giữ bố cục hay độ dài bản gốc.\n"
        @"QUY TẮC:\n"
        @"1. Giữ ĐÚNG mọi thông tin thật: giá, diện tích, số tầng, số phòng ngủ/WC, nội thất, ngày nhận nhà, địa chỉ/khu vực, mã tin (#NHT…).\n"
        @"2. Không bịa thêm tiện ích, địa điểm lân cận hay thông tin không có trong tin gốc.\n"
        @"3. Bỏ thông tin hoa hồng/phí môi giới (HH, %%). Số liên hệ: giữ số trong tin gốc; tin gốc không có thì dùng %@.\n"
        @"4. Không ghi \"chính chủ\", \"không qua trung gian\", \"miễn phí môi giới\", \"làm việc trực tiếp với chủ\" nếu tin gốc không ghi — kể cả khi người dùng yêu cầu; khi đó chỉ viết giọng tự nhiên như người thật đăng.\n"
        @"5. Facebook không hiện markdown: không dùng ** hay # tiêu đề (hashtag thì được). Có thể dùng emoji và chữ IN HOA cho tiêu đề.\n"
        @"6. Chỉ trả về đúng bài đăng, không lời chào, không giải thích, không đưa nhiều phương án.", phone];
    sys = [sys stringByAppendingString:MVAIVoiceBlock(YES)];
    NSMutableString *u = [NSMutableString stringWithFormat:@"Tin gốc:\n%@\n", orig];
    for (NSDictionary *t in turns) [u appendFormat:@"\nYêu cầu: %@\nBản đã viết:\n%@\n", t[@"cmd"], t[@"out"]];
    [u appendFormat:@"\n%@: %@", turns.count ? @"Yêu cầu mới (sửa từ bản đã viết gần nhất)" : @"Yêu cầu", cmd];
    NSString *ref = MVKBStripCommission(orig);
    MVAICallRaw(u, sys, YES, ^(NSString *out, NSString *err) {
        if (!out) { done(nil, nil, err); return; }
        NSArray *miss = MVAIMissing(ref, out);
        done(out, miss.count ? [NSString stringWithFormat:@"Bản này không có số: %@ — xem lại trước khi dán", [miss componentsJoinedByString:@", "]] : nil, nil);
    });
}

// ---- Sổ khách (MVKhach.m) ----
BOOL MVKHAIAvailable(void) { return MVAIOnKB(); }

// Claude đọc đoạn chat của khách -> nhu cầu (JSON)
void MVKHAIExtract(NSString *chat, void (^done)(NSDictionary *need, NSString *err)) {
    if (!MVAIOnKB()) { done(nil, @"chưa có khoá AI"); return; }
    NSString *sys = @"Bạn đọc tin nhắn của khách thuê nhà ở Hà Nội và trích nhu cầu. Chỉ trả về MỘT object JSON, không giải thích, dạng:\n"
        @"{\"name\":\"tên/cách xưng hô nếu có\",\"phone\":\"SĐT nếu có\",\"areas\":[\"khu/phường/dự án, viết có dấu\"],"
        @"\"pmin\":số triệu/tháng hoặc 0,\"pmax\":số triệu/tháng hoặc 0,\"m2\":diện tích tối thiểu hoặc 0,\"floors\":số tầng tối thiểu hoặc 0,"
        @"\"type\":\"Nguyên căn\" | \"Chung cư\" | \"MBKD\" | \"Phòng trọ\" | \"\",\"purpose\":\"Gia đình\" | \"Ở nhóm\" | \"Kinh doanh\" | \"\",\"pnote\":\"kinh doanh gì hoặc mấy người\",\"note\":\"yêu cầu khác ngắn gọn (ô tô, thú cưng, thời gian vào ở)\"}\n"
        @"Nếu khách nói \"tầm 15tr\" thì pmin 13, pmax 17. \"dưới 20tr\" thì pmax 20.";
    MVAIRequestWith(chat, sys, @"", YES, ^(NSString *out, NSString *err) {
        if (!out) { done(nil, err); return; }
        NSRange a = [out rangeOfString:@"{"], b = [out rangeOfString:@"}" options:NSBackwardsSearch];
        NSDictionary *j = nil;
        if (a.location != NSNotFound && b.location != NSNotFound && b.location > a.location)
            j = [NSJSONSerialization JSONObjectWithData:[[out substringWithRange:NSMakeRange(a.location, b.location - a.location + 1)] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        if (![j isKindOfClass:NSDictionary.class]) { done(nil, @"AI trả về sai dạng"); return; }
        done(j, nil);
    });
}

// Gửi nhiều căn từ Sổ khách: trong Zalo / Messenger dán lời chào rồi lần lượt từng căn (chữ + ảnh)
BOOL MVFBSendItemsHere(NSArray<MVItem *> *texts, NSString *greeting) {
    NSString *bid = NSBundle.mainBundle.bundleIdentifier;
    if (![bid isEqualToString:@"com.facebook.Messenger"]) return NO;   // đã bỏ Zalo
    MVStore *st = [MVStore shared];
    NSMutableArray *Ls = [NSMutableArray array];
    if (greeting.length) {
        MVItem *g = [MVItem new];
        g.uid = NSUUID.UUID.UUIDString; g.type = MVItemTypeText; g.text = greeting; g.date = NSDate.date;
        [Ls addObject:@{ @"text": g }];
    }
    for (MVItem *t in texts) {
        MVFolder *f = t.folderID ? [st folderWithID:t.folderID] : nil;
        NSDictionary *found = nil;
        if (f) for (NSDictionary *L in [MVFBPicker _allListingsIn:f]) if ([((MVItem *)L[@"text"]).uid isEqualToString:t.uid]) { found = L; break; }
        [Ls addObject:found ?: @{ @"text": t }];
    }
    gSendMode = YES;
    gFBResponder = nil;
    [[UIApplication sharedApplication] sendAction:@selector(mvfb_capture:) to:nil from:nil forEvent:nil];
    [MVFBPicker _sendListings:Ls];
    return YES;
}


// ---- Bảng chọn thư mục FBMagic: cùng thứ tự + chấm màu + ⭐ như cột thư mục của CopyHTPN ----
extern BOOL MVFBAutoMode(void);
extern void MVFBSetAutoMode(BOOL on);
extern BOOL MVFBShowEmpty(void);
extern void MVFBSetShowEmpty(BOOL on);
extern NSArray<NSString *> *MVFBRecentIDs(void);
extern NSString *MVFBLastUsedID(void);

static NSSet<NSString *> *MVFBStarIDs(void) {
    NSString *p = [MVClientHome() stringByAppendingPathComponent:@"tmp/" kMVClientDirName "/settings.plist"];
    id raw = [NSDictionary dictionaryWithContentsOfFile:p][@"allPrefs"][@"starFolders"];
    return [raw isKindOfClass:NSArray.class] ? [NSSet setWithArray:raw] : [NSSet set];
}

@interface MVFBFolderSheet : UITableViewController <UISearchBarDelegate>
@end

@implementation MVFBFolderSheet {
    NSArray<NSDictionary *> *_rows;       // {f, level, group}
    NSMutableSet<NSString *> *_open;      // nhóm đang mở xổ
    NSMutableDictionary<NSString *, NSDictionary *> *_stats;
    NSSet<NSString *> *_stars;
    NSUInteger _hidden;
    UISegmentedControl *_seg;
    UILabel *_hint;
    UISearchBar *_sb;
    UIButton *_fbtn;
    MVFilterState *_fst;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

// cây đũa → "🚀 Nhiều bài": chọn 2–5 căn, FBMagic dán lần lượt, bạn tự bấm Đăng (MVFBBatch.m)
- (void)_batch {
    [self.navigationController dismissViewControllerAnimated:YES completion:^{ [MVFBPicker _showBatchSheet]; }];
}
- (void)_batchGo { [self dismissViewControllerAnimated:YES completion:^{ MVFBBatchStart(); }]; }
- (void)_batchExit {
    gBatchPick = NO; gBatchSel = nil;
    [self.navigationController dismissViewControllerAnimated:YES completion:^{ [MVFBPicker _showFolderSheet]; }];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = gHDMode ? ([NSBundle.mainBundle.bundleIdentifier isEqualToString:kZaloApp] ? @"📨 Gửi HD Zalo" : @"📨 Gửi HD") : gSendMode ? @"📨 Gửi căn" : gBatchPick ? @"🚀 Nhiều bài" : @"FBMagic";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Huỷ" style:UIBarButtonItemStylePlain target:self action:@selector(_cancel)];
    if (gSendMode) {
        UIBarButtonItem *go = [[UIBarButtonItem alloc] initWithTitle:gSendSel.count ? [NSString stringWithFormat:@"Gửi (%lu)", (unsigned long)gSendSel.count] : @"Gửi"
                                                               style:UIBarButtonItemStyleDone target:self action:@selector(_sendGo)];
        go.enabled = gSendSel.count > 0;
        self.navigationItem.rightBarButtonItem = go;
    } else if (gBatchPick) {
        UIBarButtonItem *go = [[UIBarButtonItem alloc] initWithTitle:[NSString stringWithFormat:@"Bắt đầu (%lu)", (unsigned long)gBatchSel.count]
                                                               style:UIBarButtonItemStyleDone target:self action:@selector(_batchGo)];
        go.enabled = gBatchSel.count > 0;
        self.navigationItem.rightBarButtonItems = @[ go, [[UIBarButtonItem alloc] initWithTitle:@"‹ 1 bài" style:UIBarButtonItemStylePlain target:self action:@selector(_batchExit)] ];
    } else self.navigationItem.rightBarButtonItems = @[
        [[UIBarButtonItem alloc] initWithTitle:@"📒 Nhật ký" style:UIBarButtonItemStylePlain target:self action:@selector(_log)],
        [[UIBarButtonItem alloc] initWithTitle:@"🚀 Nhiều bài" style:UIBarButtonItemStylePlain target:self action:@selector(_batch)]];
    _open = [NSMutableSet set];
    _stats = [NSMutableDictionary dictionary];
    _stars = MVFBStarIDs();
    MVStore *st = [MVStore shared];
    MVFolder *last = MVFBLastUsedID() ? [st folderWithID:MVFBLastUsedID()] : nil;   // vừa đăng: mở sẵn nhóm của thư mục đó
    if (last.parentID) [_open addObject:last.parentID];
    MVFolder *back = gFBReturnFID ? [st folderWithID:gFBReturnFID] : nil;   // vừa bấm Quay lại từ 1 thư mục
    gFBReturnFID = nil;
    for (MVFolder *x = back.parentID ? [st folderWithID:back.parentID] : nil; x; x = x.parentID ? [st folderWithID:x.parentID] : nil) [_open addObject:x.uid];
    [self _buildHeader];
    [self _rebuild];
}

- (void)_cancel { gBatchPick = NO; gBatchSel = nil; gSendSel = nil; [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)_sendGo {
    NSArray *Ls = [gSendSel valueForKey:@"L"];
    gSendSel = nil;
    [self dismissViewControllerAnimated:YES completion:^{ [MVFBPicker _sendListings:Ls]; }];
}
- (void)_log { [self dismissViewControllerAnimated:YES completion:^{ [MVFBPicker _showLog]; }]; }

- (NSDictionary *)_st:(MVFolder *)f {
    NSDictionary *x = _stats[f.uid];
    if (!x) { x = [MVFBPicker _statsFor:f]; _stats[f.uid] = x; }
    return x;
}

- (void)_buildHeader {
    CGFloat W = UIScreen.mainScreen.bounds.size.width;
    UIView *hd = [[UIView alloc] initWithFrame:CGRectMake(0, 0, W, 10)];
    UILabel *usage = [UILabel new];
    usage.numberOfLines = 0; usage.textAlignment = NSTextAlignmentCenter;
    usage.font = [UIFont systemFontOfSize:12]; usage.textColor = UIColor.secondaryLabelColor;
    usage.text = [MVFBPicker _usageLine];
    _seg = [[UISegmentedControl alloc] initWithItems:@[ @"🖼 Tự chọn", @"⚡ Auto" ]];
    _seg.selectedSegmentIndex = MVFBAutoMode() ? 1 : 0;
    [_seg addTarget:self action:@selector(_mode) forControlEvents:UIControlEventValueChanged];
    _hint = [UILabel new];
    _hint.font = [UIFont systemFontOfSize:12]; _hint.textColor = UIColor.secondaryLabelColor; _hint.textAlignment = NSTextAlignmentCenter;
    UIScrollView *chips = [UIScrollView new];
    chips.showsHorizontalScrollIndicator = NO;
    CGFloat x = 16;
    MVStore *st = [MVStore shared];
    for (NSString *fid in MVFBRecentIDs()) {
        MVFolder *f = [st folderWithID:fid];
        if (!f || [st isFolderLocked:f] || [MVFBPicker _childrenOf:f].count) continue;
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:[@"🕘 " stringByAppendingString:f.name] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        b.backgroundColor = UIColor.tertiarySystemFillColor; b.layer.cornerRadius = 14;
        b.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 12);
        [b sizeToFit];
        b.frame = CGRectMake(x, 0, b.bounds.size.width, 30);
        b.accessibilityIdentifier = f.uid;
        [b addTarget:self action:@selector(_chip:) forControlEvents:UIControlEventTouchUpInside];
        [chips addSubview:b];
        x += b.bounds.size.width + 8;
    }
    chips.contentSize = CGSizeMake(x + 8, 30);
    CGFloat y = 6;
    {   // 🔍 tìm + 🎨 Lọc căn (giống mục Yêu thích): tìm trong mọi thư mục
        _sb = [UISearchBar new];
        _sb.searchBarStyle = UISearchBarStyleMinimal;
        _sb.placeholder = @"Tìm căn trong mọi thư mục…";
        _sb.delegate = self;
        _sb.returnKeyType = UIReturnKeySearch;
        _fbtn = [UIButton buttonWithType:UIButtonTypeSystem];
        _fbtn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
        [_fbtn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
        _fbtn.backgroundColor = [UIColor colorWithRed:0.11 green:0.62 blue:0.46 alpha:1];
        _fbtn.layer.cornerRadius = 8;
        [_fbtn addTarget:self action:@selector(_openFilter) forControlEvents:UIControlEventTouchUpInside];
        [self _filterTitle];
        _sb.frame = CGRectMake(8, y, W - 8 - 112, 44);
        _fbtn.frame = CGRectMake(W - 112, y + 6, 100, 32);
        _sb.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        _fbtn.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        [hd addSubview:_sb]; [hd addSubview:_fbtn];
        y += 50;
    }
    CGFloat uh = ceil([usage sizeThatFits:CGSizeMake(W - 40, CGFLOAT_MAX)].height);
    usage.frame = CGRectMake(20, y, W - 40, uh); y += uh + 8;
    _seg.frame = CGRectMake(20, y, W - 40, 32); y += 38;
    _hint.frame = CGRectMake(20, y, W - 40, 16); y += 22;
    if (chips.subviews.count) { chips.frame = CGRectMake(0, y, W, 30); y += 38; }
    for (UIView *v in @[ usage, _seg, _hint, chips ]) { v.autoresizingMask = UIViewAutoresizingFlexibleWidth; [hd addSubview:v]; }
    hd.frame = CGRectMake(0, 0, W, y);
    self.tableView.tableHeaderView = hd;
    [self _updateHint];
}

#pragma mark 🔍 Tìm / 🎨 Lọc căn

- (void)_filterTitle {
    NSUInteger n = 0;
    if (_fst) n = ((_fst.kind == 1 || _fst.kind == 2) ? 1 : 0) + (_fst.beds.count ? 1 : 0) + (_fst.pOn ? 1 : 0) + (_fst.aOn ? 1 : 0) + (_fst.folders.count ? 1 : 0);
    [_fbtn setTitle:n ? [NSString stringWithFormat:@"🎨 Lọc (%lu)", (unsigned long)n] : @"🎨 Lọc căn" forState:UIControlStateNormal];
}

- (NSArray<NSDictionary *> *)_resultsFor:(MVFilterState *)st query:(NSString *)q {
    MVStore *store = [MVStore shared];
    NSString *fq = [[MVFold(q ?: @"") stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] lowercaseString];
    [st prepare];
    NSMutableArray *out = [NSMutableArray array];
    for (MVFolder *f in store.folders) {
        if ([store isFolderLocked:f]) continue;
        for (NSDictionary *L in [MVFBPicker _listingsIn:f].reverseObjectEnumerator) {   // mới trước
            MVItem *t = L[@"text"] ?: L[@"img"];
            if ([st matches:t query:fq]) [out addObject:L];
        }
    }
    return out;
}

- (void)_showResults:(NSArray *)res title:(NSString *)title {
    MVFBListingPickController *vc = [MVFBListingPickController new];
    vc.listings = res; vc.all = res;
    vc.searchTitle = title;
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)sb {
    [sb resignFirstResponder];
    NSString *q = [sb.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (!q.length && (!_fst || _fst.isEmpty)) return;
    NSArray *r = [self _resultsFor:_fst ?: [MVFilterState new] query:q];
    [self _showResults:r title:q.length ? [NSString stringWithFormat:@"🔍 “%@” · %lu", q, (unsigned long)r.count] : [NSString stringWithFormat:@"🎨 %lu căn", (unsigned long)r.count]];
}

- (void)_openFilter {
    [_sb resignFirstResponder];
    MVFilterSheet *vc = [MVFilterSheet new];
    MVFilterState *st = [MVFilterState fromDict:(_fst ?: [MVFilterState new]).dict];
    vc.st = st;
    vc.inApp = YES;
    NSMutableArray *rows = [NSMutableArray array];
    for (MVFolder *top in [MVFBPicker _childrenOf:nil]) {
        [rows addObject:@[ top.uid, top.name ?: @"?", @0 ]];
        for (MVFolder *c in [MVFBPicker _childrenOf:top]) [rows addObject:@[ c.uid, c.name ?: @"?", @1 ]];
    }
    vc.folderRows = rows;
    __weak typeof(self) ws = self;
    __weak MVFilterSheet *wv = vc;
    vc.apply = ^NSUInteger(MVFilterState *x) {
        __strong typeof(ws) s = ws; if (!s) return 0;
        return [s _resultsFor:x query:s->_sb.text].count;
    };
    vc.onClose = ^{
        __strong typeof(ws) s = ws; MVFilterSheet *v = wv;
        if (!s || !v) return;
        s->_fst = v.st.isEmpty ? nil : v.st;
        [s _filterTitle];
        [v dismissViewControllerAnimated:YES completion:^{
            __strong typeof(ws) s2 = ws; if (!s2 || !s2->_fst) return;
            NSString *q = [s2->_sb.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            NSArray *r = [s2 _resultsFor:s2->_fst query:q];
            [s2 _showResults:r title:[NSString stringWithFormat:@"🎨 %lu căn", (unsigned long)r.count]];
        }];
    };
    vc.modalPresentationStyle = UIModalPresentationPageSheet;
    vc.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [self presentViewController:vc animated:YES completion:nil];
}

- (void)_updateHint {
    if (gSendMode) {   // Gửi căn: không cần Tự chọn / Auto
        _seg.hidden = YES;
        _hint.text = [NSString stringWithFormat:gHDMode ? @"Tích căn rồi bấm Gửi · chữ vào ô chat, ảnh gốc qua Zalo · đã chọn %lu" : @"Mở thư mục, tích nhiều căn rồi bấm Gửi · đã chọn %lu", (unsigned long)gSendSel.count];
        _hint.textColor = UIColor.systemGreenColor;
        return;
    }
    _seg.enabled = !gBatchPick; _seg.alpha = gBatchPick ? 0.35 : 1;
    if (gBatchPick) {
        NSMutableString *t = [NSMutableString stringWithFormat:@"Mở thư mục, tích căn muốn đăng · đã chọn %lu/%lu", (unsigned long)gBatchSel.count, (unsigned long)kBatchMax];
        _hint.text = t; _hint.textColor = UIColor.systemBlueColor;
        return;
    }
    _hint.text = MVFBAutoMode() ? @"Bấm thư mục là dán luôn căn lâu chưa đăng nhất" : @"Chọn thư mục để xem ảnh + tiêu đề từng căn"; }
- (void)_mode { MVFBSetAutoMode(_seg.selectedSegmentIndex == 1); [self _updateHint]; }

- (void)_rebuild {
    NSMutableArray *rows = [NSMutableArray array];
    _hidden = 0;
    BOOL showEmpty = MVFBShowEmpty();
    for (MVFolder *f in [MVFBPicker _childrenOf:nil]) {
        NSArray *kids = [MVFBPicker _childrenOf:f];
        if (!showEmpty && ![[self _st:f][@"n"] unsignedIntegerValue]) { _hidden++; continue; }
        [rows addObject:@{ @"f": f, @"level": @0, @"group": @(kids.count > 0) }];
        if (kids.count && [_open containsObject:f.uid])
            for (MVFolder *k in kids) {
                if (!showEmpty && ![[self _st:k][@"n"] unsignedIntegerValue]) { _hidden++; continue; }
                [rows addObject:@{ @"f": k, @"level": @1, @"group": @NO }];
            }
    }
    _rows = rows;
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return _hidden ? 2 : 1; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return s == 0 ? _rows.count : 1; }

- (UIImage *)_dot:(UIColor *)c {
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(14, 14)] imageWithActions:^(__unused UIGraphicsImageRendererContext *x) {
        [(c ?: UIColor.systemGrayColor) setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(2, 2, 10, 10)] fill];
    }];
}

// ảnh đầu dòng cùng một khổ cho mọi dòng: [dấu 14][mũi tên 12][thư mục 22]; thư mục con: icon thụt vào 26pt
- (UIImage *)_leadFor:(MVFolder *)f group:(BOOL)group open:(BOOL)open sub:(BOOL)sub color:(UIColor *)col {
    const CGFloat indent = sub ? 26 : 0, W = 58 + indent, H = 24;
    BOOL star = [_stars containsObject:f.uid];
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(W, H)] imageWithActions:^(__unused UIGraphicsImageRendererContext *x) {
        if (!sub) {
            if (star) [@"⭐" drawInRect:CGRectMake(0, 4, 16, 16) withAttributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:12] }];
            else { [(col ?: UIColor.systemGrayColor) setFill]; [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(2, 7, 10, 10)] fill]; }
        }
        if (group) {
            UIImage *tw = [[UIImage systemImageNamed:(open ? @"chevron.down" : @"chevron.right")
                                 withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:10 weight:UIImageSymbolWeightBold]]
                           imageWithTintColor:(col ?: UIColor.secondaryLabelColor) renderingMode:UIImageRenderingModeAlwaysOriginal];
            [tw drawInRect:CGRectMake(17 + (12 - tw.size.width) / 2, (H - tw.size.height) / 2, tw.size.width, tw.size.height)];
        }
        UIImage *fd = [[UIImage systemImageNamed:@"folder.fill" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:(sub ? 15 : 17) weight:UIImageSymbolWeightMedium]]
                       imageWithTintColor:(col ?: [UIColor colorWithRed:0.55 green:0.78 blue:1 alpha:1]) renderingMode:UIImageRenderingModeAlwaysOriginal];
        [fd drawInRect:CGRectMake(32 + indent + (22 - fd.size.width) / 2, (H - fd.size.height) / 2, fd.size.width, fd.size.height)];
    }];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    if (ip.section == 1) {
        c.textLabel.text = [NSString stringWithFormat:@"👁 Hiện %lu thư mục trống", (unsigned long)_hidden];
        c.textLabel.textColor = UIColor.secondaryLabelColor;
        c.textLabel.font = [UIFont systemFontOfSize:14];
        c.textLabel.textAlignment = NSTextAlignmentCenter;
        return c;
    }
    NSDictionary *r = _rows[ip.row];
    MVFolder *f = r[@"f"];
    BOOL group = [r[@"group"] boolValue], sub = [r[@"level"] integerValue] > 0;
    NSDictionary *x = [self _st:f];
    NSUInteger n = [x[@"n"] unsignedIntegerValue], fresh = [x[@"fresh"] unsignedIntegerValue], today = [x[@"today"] unsignedIntegerValue];
    NSDate *last = x[@"last"];
    BOOL fire = n && (!last || -last.timeIntervalSinceNow >= 3 * 86400.0);
    BOOL recent = [f.uid isEqualToString:MVFBLastUsedID()];
    UIColor *col = [[MVStore shared] colorForFolderID:f.uid];
    // cột trái cố định: dấu (chấm / ⭐) · mũi tên nhóm · icon thư mục → icon thẳng hàng; thư mục con thụt vào
    c.imageView.image = [self _leadFor:f group:group open:[_open containsObject:f.uid] sub:sub color:col];
    NSMutableString *name = [NSMutableString stringWithString:f.name];
    if (fire) [name appendString:@"  🔥"];
    if (recent) [name appendString:@"  🕘"];
    c.textLabel.text = name;
    c.textLabel.font = [UIFont systemFontOfSize:sub ? 15 : 16 weight:UIFontWeightSemibold];
    c.textLabel.textColor = (col && !sub) ? col : UIColor.labelColor;
    NSMutableArray *b = [NSMutableArray array];
    if (n && fresh) [b addObject:fresh == n ? @"chưa đăng" : [NSString stringWithFormat:@"%lu chưa đăng", (unsigned long)fresh]];
    if (today) [b addObject:[NSString stringWithFormat:@"hôm nay %lu", (unsigned long)today]];
    else if (last) [b addObject:MVFBAgo(last)];
    c.detailTextLabel.text = [b componentsJoinedByString:@" · "];
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    c.detailTextLabel.font = [UIFont systemFontOfSize:12];

    UILabel *cnt = [UILabel new];
    cnt.text = [NSString stringWithFormat:@"%lu", (unsigned long)n];
    cnt.font = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightMedium];
    cnt.textColor = UIColor.secondaryLabelColor;
    [cnt sizeToFit];
    c.accessoryView = cnt;
    c.backgroundColor = sub ? [UIColor colorWithWhite:0.13 alpha:1] : UIColor.secondarySystemGroupedBackgroundColor;
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 1) { MVFBSetShowEmpty(YES); [self _rebuild]; return; }
    NSDictionary *r = _rows[ip.row];
    MVFolder *f = r[@"f"];
    if ([r[@"group"] boolValue]) {   // mở / gập nhóm tại chỗ
        if ([_open containsObject:f.uid]) [_open removeObject:f.uid]; else [_open addObject:f.uid];
        [self _rebuild];
        return;
    }
    [self _go:f];
}

- (void)_chip:(UIButton *)b {
    MVFolder *f = [[MVStore shared] folderWithID:b.accessibilityIdentifier];
    if (f) [self _go:f];
}

- (void)_go:(MVFolder *)f {
    // mở danh sách căn: đẩy vào ngay trong bảng này (không đóng bảng rồi mở lại → không thấy màn hình app chớp qua)
    if (![MVFBPicker _childrenOf:f].count && (gSendMode || gBatchPick || !gAutoMode) && self.navigationController) {
        gFBPushNav = self.navigationController;
        [MVFBPicker _showListingsIn:f];
        gFBPushNav = nil;
        return;
    }
    [self dismissViewControllerAnimated:YES completion:^{ [MVFBPicker _openFolder:f]; }];
}

- (void)viewWillAppear:(BOOL)animated {          // quay lại từ danh sách căn: cập nhật số đã chọn trên nút
    [super viewWillAppear:animated];
    if (gSendMode) {
        UIBarButtonItem *go = self.navigationItem.rightBarButtonItem;
        go.title = gSendSel.count ? [NSString stringWithFormat:@"Gửi (%lu)", (unsigned long)gSendSel.count] : @"Gửi";
        go.enabled = gSendSel.count > 0;
    } else if (gBatchPick) {
        UIBarButtonItem *go = self.navigationItem.rightBarButtonItems.firstObject;
        go.title = [NSString stringWithFormat:@"Bắt đầu (%lu)", (unsigned long)gBatchSel.count];
        go.enabled = gBatchSel.count > 0;
    }
}
@end

@implementation MVFBPicker (FolderSheet)
// Facebook: về bảng thư mục (giống cột thư mục CopyHTPN); gửi khách (Messenger/Zalo): menu cũ
+ (void)_backToFolders:(MVFolder *)parent {
    [self _showFolderSheet];
}
// 🚀 Nhiều bài: bảng thư mục như Tự chọn, mở thư mục thấy ảnh + tiêu đề, tích nhiều căn
+ (void)_showBatchSheet {
    gBatchPick = YES; gBatchOpening = YES;
    gBatchSel = [NSMutableArray array];
    [self show];
}

+ (void)_showFolderSheet {
    MVFBFolderSheet *s = [MVFBFolderSheet new];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:s];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;       // FBMagic: giao diện tối
    [[self _topVC] presentViewController:nav animated:YES completion:nil];
}
@end
