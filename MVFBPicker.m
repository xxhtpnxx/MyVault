// MVFBPicker - bảng chọn tin cho FBMagic (chỉ dùng trong app Facebook).
// FBMagic bấm nút nổi -> gửi "MVFBPickRequest" trong cùng app -> chọn nhóm (CHUNG CƯ)
// -> thư mục (CC - Mỗ Lao) -> căn (tin chữ + tin ảnh ngay sau) -> dán chữ rồi ảnh
// -> báo FBMagic ("com.htpn.fbmagic/picked") để nó mở "Thêm nhóm" và tích nhóm.

#import "MVShared.h"
#import "MVStore.h"
#import <notify.h>
#import "MVScriptRunner.h"

NSString *const MVFBPickRequestNotification = @"MVFBPickRequest";
NSString *const MVArmPasteNotification      = @"MVArmPaste";       // Tweak.x: cho phép tiến trình này dán

static NSString *const kPostedKey = @"FBMagicPosted";   // uid -> lần chọn đăng gần nhất
static NSString *const kRentedKey = @"FBMagicRented";   // uid các căn đã cho thuê (ẩn khỏi bảng)
static NSString *const kLogKey    = @"FBMagicLog";      // nhật ký: [{date, title, folder, uid, groups}]

#define UD NSUserDefaults.standardUserDefaults

static NSDictionary *MVFBSettings(void) {
    NSString *p = [NSHomeDirectory() stringByAppendingPathComponent:@"tmp/" kMVClientDirName @"/settings.plist"];
    return [NSDictionary dictionaryWithContentsOfFile:p] ?: @{};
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

@interface UIResponder (MVFBCapture)
- (void)mvfb_capture:(id)sender;
@end
@implementation UIResponder (MVFBCapture)
- (void)mvfb_capture:(id)sender { gFBResponder = self; }
@end

@interface MVFBPicker : NSObject
@end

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

+ (NSString *)_root { return [NSHomeDirectory() stringByAppendingPathComponent:@"tmp/" kMVClientDirName]; }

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
        return [(a.favoritedAt ?: a.date ?: NSDate.distantPast) compare:(b.favoritedAt ?: b.date ?: NSDate.distantPast)];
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
        if (next && next.type == MVItemTypeImage) { [out addObject:@{ @"text": i, @"img": next }]; k++; }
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
    gFBResponder = nil;
    [[UIApplication sharedApplication] sendAction:@selector(mvfb_capture:) to:nil from:nil forEvent:nil];
    [self _showFolder:nil];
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

// folder nil = danh sách nhóm trên cùng. Thư mục có thư mục con -> chọn tiếp, không có -> hiện các căn.
+ (void)_showFolder:(MVFolder *)folder {
    MVStore *st = [MVStore shared];
    NSArray<MVFolder *> *kids = [self _childrenOf:folder];
    MVFolder *parent = folder.parentID ? [st folderWithID:folder.parentID] : nil;

    if (folder && !kids.count) { [self _showListingsIn:folder]; return; }

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:folder ? [@"FBMagic · " stringByAppendingString:folder.name] : @"FBMagic"
                                                                   message:@"Chọn thư mục" preferredStyle:UIAlertControllerStyleActionSheet];
    for (MVFolder *f in kids) {
        NSUInteger n = [self _listingsIn:f].count;
        BOOL hasKids = [self _childrenOf:f].count > 0;
        NSString *title = hasKids ? [f.name stringByAppendingString:@"  ›"]
                                  : [NSString stringWithFormat:@"%@  (%lu căn)", f.name, (unsigned long)n];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [self _next:^{ [self _showFolder:f]; }];
        }]];
    }
    if (folder && [self _directItemsIn:folder].count) {   // tin để thẳng trong nhóm, ngoài thư mục con
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"Tin trong %@", folder.name] style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [self _next:^{ [self _showListingsIn:folder]; }];
        }]];
    }
    if (folder) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"‹ Quay lại" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [self _next:^{ [self _showFolder:parent]; }];
        }]];
    } else {
        sheet.message = [self _usageLine];
        [sheet addAction:[UIAlertAction actionWithTitle:@"📒 Nhật ký đăng" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [self _next:^{ [self _showLog]; }];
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
    return [NSString stringWithFormat:@"Đã đăng: %lu lượt trong 1 giờ · %lu lượt hôm nay",
            (unsigned long)[self _postsWithin:3600], (unsigned long)[self _postsToday]];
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
    [[self _topVC] presentViewController:nav animated:YES completion:nil];
}

+ (void)_showListingsIn:(MVFolder *)folder {
    NSArray<NSDictionary *> *listings = [self _listingsIn:folder];
    MVFolder *parent = folder.parentID ? [[MVStore shared] folderWithID:folder.parentID] : nil;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:[@"FBMagic · " stringByAppendingString:folder.name]
        message:listings.count ? @"Chọn căn để dán chữ + ảnh và tự tích nhóm (✓ = đã đăng trong 24 giờ)" : @"Thư mục này chưa có tin"
        preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray *all = [self _allListingsIn:folder];
    for (NSDictionary *L in listings) {
        NSUInteger num = [all indexOfObject:L] + 1;
        [sheet addAction:[UIAlertAction actionWithTitle:[self _titleForListing:L number:num] style:UIAlertActionStyleDefault
                                                handler:^(__unused UIAlertAction *a) {
            [self _next:^{ [self _guard:L then:^{ [self _pasteListing:L folder:folder]; }]; }];
        }]];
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
        [self _next:^{ [self _showFolder:parent]; }];
    }]];
    [self _present:sheet];
}

// mark YES: chọn căn để đánh dấu đã cho thuê. NO: chọn căn đã cho thuê để hiện lại.
+ (void)_showRentedIn:(MVFolder *)folder mark:(BOOL)mark {
    NSArray *all = [self _allListingsIn:folder];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:folder.name
        message:mark ? @"Chọn căn đã cho thuê (sẽ ẩn khỏi danh sách, không xoá tin)" : @"Chọn căn để hiện lại trong danh sách"
        preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *L in all) {
        if (MVFBRented(L) == mark) continue;
        [sheet addAction:[UIAlertAction actionWithTitle:[self _titleForListing:L number:[all indexOfObject:L] + 1] style:UIAlertActionStyleDefault
                                                handler:^(__unused UIAlertAction *a) {
            MVFBSetRented(L, mark);
            [self _next:^{ [self _showListingsIn:folder]; }];
        }]];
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

    // nhật ký (FBMagic thêm tên nhóm sau khi tích xong)
    NSMutableArray *log = [[self _log] mutableCopy];
    MVFolder *parent = folder.parentID ? [[MVStore shared] folderWithID:folder.parentID] : nil;
    [log addObject:@{ @"date": [NSDate date], @"uid": MVFBKey(L),
                      @"title": text ? [self _firstLine:text] : @"(chỉ có ảnh)",
                      @"folder": parent ? [NSString stringWithFormat:@"%@ › %@", parent.name, folder.name] : (folder.name ?: @""),
                      @"groups": @[] }];
    if (log.count > 500) [log removeObjectsInRange:NSMakeRange(0, log.count - 500)];
    [UD setObject:log forKey:kLogKey];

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

// Dán chữ trước (ngay trong app), rồi ảnh (SpringBoard chép ảnh -> báo app dán)
+ (void)_doPaste:(MVItem *)text image:(MVItem *)img output:(NSString *)out {
    [gFBResponder becomeFirstResponder];
    MVStore *store = [MVStore shared];
    [self _next:^{
        notify_post("com.htpn.fbmagic/picked");                     // FBMagic: chờ dán xong rồi tích nhóm
        if (text && img) {
            [store pasteLocally:text text:out ?: text.text];          // chỉ phần chữ (ảnh lấy từ tin ảnh)
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [[NSNotificationCenter defaultCenter] postNotificationName:MVArmPasteNotification object:nil];
                [store pasteItem:img text:nil];
            });
        } else if (text && !text.isBundle) {
            [store pasteLocally:text text:out];
        } else {
            [[NSNotificationCenter defaultCenter] postNotificationName:MVArmPasteNotification object:nil];
            [store pasteItem:(text ?: img) text:out];                // tin gộp: SpringBoard làm mới ảnh nếu có script
        }
    }];
}

+ (void)load {
    if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.facebook.Facebook"]) return;
    [[NSNotificationCenter defaultCenter] addObserverForName:MVFBPickRequestNotification object:nil
                                                       queue:NSOperationQueue.mainQueue
                                                  usingBlock:^(__unused NSNotification *n) { [self show]; }];
}

@end
