#import "MVCopyVaultUI.h"
#import "MVStore.h"
#import "MVShared.h"

// chạy 1 lệnh ở SpringBoard (trong app: qua tệp lệnh), hiện "Đang…" trên chính màn này
static void MVCVRun(UIViewController *host, NSString *action, NSDictionary *args, NSString *title, void (^then)(NSDictionary *r)) {
    UIAlertController *p = [UIAlertController alertControllerWithTitle:title message:@"Vui lòng chờ…" preferredStyle:UIAlertControllerStyleAlert];
    [host presentViewController:p animated:YES completion:^{
        [[MVStore shared] runAction:action args:args completion:^(NSDictionary *r) {
            [p dismissViewControllerAnimated:YES completion:^{ then(r ?: @{}); }];
        }];
    }];
}

static void MVCVSay(UIViewController *host, NSString *title, NSString *text) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:text preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [host presentViewController:a animated:YES completion:nil];
}

static BOOL gCVSkip = YES, gCVMerge = YES;   // nhớ trong lúc mở bảng

#pragma mark - Chọn thư mục CopyHTPN (Gom vào…)

@interface MVCVFolderPicker : UITableViewController
@property (nonatomic, copy) void (^onPick)(MVFolder *f);
@end
@implementation MVCVFolderPicker {
    NSMutableArray<NSArray *> *_rows;   // [folder, depth]
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Gom vào thư mục";
    self.tableView.backgroundColor = MVColorCard;
    _rows = [NSMutableArray array];
    MVStore *st = [MVStore shared];
    __block __weak void (^weakWalk)(MVFolder *, NSInteger);
    void (^walk)(MVFolder *, NSInteger);
    weakWalk = walk = ^(MVFolder *parent, NSInteger depth) {
        for (MVFolder *f in [st childrenOfFolder:parent]) {
            [self->_rows addObject:@[ f, @(depth) ]];
            if (depth < 3) weakWalk(f, depth + 1);
        }
    };
    walk(nil, 0);
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return _rows.count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.backgroundColor = MVColorItemCard;
    MVFolder *f = _rows[ip.row][0];
    NSInteger d = [_rows[ip.row][1] integerValue];
    c.indentationLevel = d * 2;
    c.textLabel.text = f.name;
    c.textLabel.font = [UIFont systemFontOfSize:16 weight:d ? UIFontWeightRegular : UIFontWeightSemibold];
    c.imageView.image = [UIImage systemImageNamed:@"folder.fill"];
    c.imageView.tintColor = d ? UIColor.systemTealColor : UIColor.systemYellowColor;
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    MVFolder *f = _rows[ip.row][0];
    void (^pick)(MVFolder *) = self.onPick;
    [self.navigationController popViewControllerAnimated:YES];
    if (pick) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ pick(f); });
}
@end

#pragma mark - Cách B: chọn từng tin trong 1 nhóm CopyVault

@interface MVCVItemsController : UITableViewController
@property (nonatomic, copy) NSString *key, *name;
@property (nonatomic, copy) NSArray<NSDictionary *> *items;
@property (nonatomic, copy) void (^onFinished)(NSString *message);
@end
@implementation MVCVItemsController {
    UISegmentedControl *_seg;
    NSMutableArray<NSString *> *_chosen;   // theo thứ tự tick
    UIBarButtonItem *_toHist, *_toFolder;
}
- (NSArray<NSDictionary *> *)_shown {
    NSInteger m = _seg.selectedSegmentIndex;
    if (m == 0) return self.items;
    NSMutableArray *a = [NSMutableArray array];
    for (NSDictionary *d in self.items) if ([d[@"have"] boolValue] == (m == 2)) [a addObject:d];
    return a;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.name;
    self.tableView.backgroundColor = MVColorCard;
    self.tableView.rowHeight = 72;
    _chosen = [NSMutableArray array];
    NSUInteger have = 0;
    for (NSDictionary *d in self.items) if ([d[@"have"] boolValue]) have++;
    _seg = [[UISegmentedControl alloc] initWithItems:@[ [NSString stringWithFormat:@"Tất cả %lu", (unsigned long)self.items.count],
                                                        [NSString stringWithFormat:@"Chưa có %lu", (unsigned long)(self.items.count - have)],
                                                        [NSString stringWithFormat:@"Đã có %lu", (unsigned long)have] ]];
    _seg.selectedSegmentIndex = 0;
    [_seg addTarget:self.tableView action:@selector(reloadData) forControlEvents:UIControlEventValueChanged];
    _seg.frame = CGRectMake(0, 0, 300, 32);
    UIView *head = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 48)];
    _seg.translatesAutoresizingMaskIntoConstraints = NO;
    [head addSubview:_seg];
    [NSLayoutConstraint activateConstraints:@[ [_seg.leadingAnchor constraintEqualToAnchor:head.leadingAnchor constant:16],
                                               [_seg.trailingAnchor constraintEqualToAnchor:head.trailingAnchor constant:-16],
                                               [_seg.centerYAnchor constraintEqualToAnchor:head.centerYAnchor] ]];
    self.tableView.tableHeaderView = head;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Chọn hết" style:UIBarButtonItemStylePlain
                                                                             target:self action:@selector(_all)];
    _toHist = [[UIBarButtonItem alloc] initWithTitle:@"Vào Lịch sử" style:UIBarButtonItemStyleDone target:self action:@selector(_toHistory)];
    _toFolder = [[UIBarButtonItem alloc] initWithTitle:@"Gom vào…" style:UIBarButtonItemStylePlain target:self action:@selector(_toFolderPick)];
    _toFolder.tintColor = UIColor.systemOrangeColor;
    UIBarButtonItem *flex = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
    self.toolbarItems = @[ _toHist, flex, _toFolder ];
    [self _update];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self.navigationController setToolbarHidden:NO animated:a]; }
- (void)viewWillDisappear:(BOOL)a { [super viewWillDisappear:a]; [self.navigationController setToolbarHidden:YES animated:a]; }
- (void)_update {
    NSUInteger n = _chosen.count;
    _toHist.title = n ? [NSString stringWithFormat:@"Vào Lịch sử %lu", (unsigned long)n] : @"Vào Lịch sử";
    _toFolder.title = n ? [NSString stringWithFormat:@"Gom vào… %lu", (unsigned long)n] : @"Gom vào…";
    _toHist.enabled = _toFolder.enabled = n > 0;
}
- (void)_all {
    NSArray *shown = [self _shown];
    BOOL every = shown.count > 0;
    for (NSDictionary *d in shown) if (![_chosen containsObject:d[@"uid"]]) { every = NO; break; }
    if (every) for (NSDictionary *d in shown) [_chosen removeObject:d[@"uid"]];
    else for (NSDictionary *d in shown) if (![_chosen containsObject:d[@"uid"]]) [_chosen addObject:d[@"uid"]];
    [self.tableView reloadData];
    [self _update];
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return [self _shown].count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"cv"];
    if (!c) {
        c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"cv"];
        c.backgroundColor = MVColorItemCard;
        UILabel *num = [[UILabel alloc] initWithFrame:CGRectMake(12, 23, 26, 26)];
        num.tag = 1; num.textAlignment = NSTextAlignmentCenter; num.layer.cornerRadius = 7; num.layer.borderWidth = 2;
        num.clipsToBounds = YES; num.font = [UIFont systemFontOfSize:14 weight:UIFontWeightHeavy];
        UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectMake(48, 8, 56, 56)];
        iv.tag = 2; iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; iv.layer.cornerRadius = 8;
        iv.backgroundColor = [UIColor colorWithWhite:0.28 alpha:1]; iv.tintColor = [UIColor colorWithWhite:0.75 alpha:1];
        UILabel *t = [UILabel new];
        t.tag = 3; t.numberOfLines = 2; t.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold]; t.textColor = UIColor.whiteColor;
        UILabel *sub = [UILabel new];
        sub.tag = 4; sub.font = [UIFont systemFontOfSize:12.5];
        t.translatesAutoresizingMaskIntoConstraints = sub.translatesAutoresizingMaskIntoConstraints = NO;
        for (UIView *v in @[ num, iv, t, sub ]) [c.contentView addSubview:v];
        [NSLayoutConstraint activateConstraints:@[
            [t.leadingAnchor constraintEqualToAnchor:c.contentView.leadingAnchor constant:114],
            [t.trailingAnchor constraintEqualToAnchor:c.contentView.trailingAnchor constant:-12],
            [t.topAnchor constraintEqualToAnchor:c.contentView.topAnchor constant:9],
            [sub.leadingAnchor constraintEqualToAnchor:t.leadingAnchor],
            [sub.trailingAnchor constraintEqualToAnchor:t.trailingAnchor],
            [sub.bottomAnchor constraintEqualToAnchor:c.contentView.bottomAnchor constant:-8] ]];
    }
    NSDictionary *d = [self _shown][ip.row];
    NSUInteger at = [_chosen indexOfObject:d[@"uid"]];
    UILabel *num = [c.contentView viewWithTag:1];
    num.text = at == NSNotFound ? @"" : [NSString stringWithFormat:@"%lu", (unsigned long)at + 1];
    num.backgroundColor = at == NSNotFound ? UIColor.clearColor : MVColorAccent;
    num.textColor = MVColorAccentText;
    num.layer.borderColor = (at == NSNotFound ? [UIColor colorWithWhite:0.55 alpha:1] : MVColorAccent).CGColor;
    UIImageView *iv = [c.contentView viewWithTag:2];
    NSData *th = [d[@"thumb"] isKindOfClass:NSData.class] ? d[@"thumb"] : nil;
    iv.image = th ? [UIImage imageWithData:th] : [UIImage systemImageNamed:@"text.alignleft"];
    iv.contentMode = th ? UIViewContentModeScaleAspectFill : UIViewContentModeCenter;
    ((UILabel *)[c.contentView viewWithTag:3]).text = d[@"title"];
    static NSDateFormatter *df;
    if (!df) { df = [NSDateFormatter new]; df.dateFormat = @"dd/MM HH:mm"; }
    UILabel *sub = [c.contentView viewWithTag:4];
    NSString *when = [d[@"date"] isKindOfClass:NSDate.class] ? [df stringFromDate:d[@"date"]] : @"";
    NSUInteger ph = [d[@"photos"] unsignedIntegerValue];
    NSString *base = ph ? [NSString stringWithFormat:@"%@ · %lu ảnh", when, (unsigned long)ph] : when;
    if ([d[@"have"] boolValue]) {
        sub.text = [NSString stringWithFormat:@"%@ · ✓ đã có ở %@", base, d[@"where"] ?: @""];
        sub.textColor = UIColor.systemGreenColor;
    } else { sub.text = base; sub.textColor = [UIColor colorWithWhite:0.62 alpha:1]; }
    c.contentView.alpha = ([d[@"have"] boolValue] && at == NSNotFound) ? 0.6 : 1;
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:NO];
    NSString *uid = [self _shown][ip.row][@"uid"];
    if (!uid) return;
    if ([_chosen containsObject:uid]) [_chosen removeObject:uid]; else [_chosen addObject:uid];
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [tv reloadData];   // số thứ tự các ô khác đổi theo
    [self _update];
}
- (void)_import:(MVFolder *)f {
    __weak typeof(self) ws = self;
    NSMutableDictionary *args = [@{ @"uids": [_chosen copy], @"merge": @(gCVMerge), @"skip": @NO } mutableCopy];
    if (f.uid) args[@"folder"] = f.uid;
    MVCVRun(self, @"cvImport", args, f ? [NSString stringWithFormat:@"Đang gom vào %@", f.name] : @"Đang chép vào Lịch sử", ^(NSDictionary *r) {
        NSString *msg = [r[@"result"] length] ? r[@"result"] : (r[@"error"] ?: @"Xong.");
        if ([msg hasPrefix:@"❌"] || [r[@"error"] length]) { MVCVSay(ws, @"CopyVault", msg); return; }
        if (ws.onFinished) ws.onFinished(msg);
    });
}
- (void)_toHistory { [self _import:nil]; }
- (void)_toFolderPick {
    MVCVFolderPicker *p = [[MVCVFolderPicker alloc] initWithStyle:UITableViewStyleInsetGrouped];
    __weak typeof(self) ws = self;
    p.onPick = ^(MVFolder *f) { [ws _import:f]; };
    [self.navigationController pushViewController:p animated:YES];
}
@end

#pragma mark - Cách A: tick nhóm → chép hết vào Lịch sử

@implementation MVCVGroupsController {
    NSMutableSet<NSString *> *_chosen;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Lấy từ CopyVault";
    self.tableView.backgroundColor = MVColorCard;
    _chosen = [NSMutableSet set];
}
- (NSUInteger)_count {
    NSUInteger n = 0;
    for (NSDictionary *g in self.groups) if ([_chosen containsObject:g[@"key"]]) n += [g[@"count"] unsignedIntegerValue];
    return n;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 4; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return s == 1 ? self.groups.count : (s == 2 ? 2 : 1); }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    return s == 1 ? @"Tick thư mục CopyVault cần lấy" : (s == 2 ? @"Tuỳ chọn" : nil);
}
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 1) return @"Chạm ⓘ để vào thư mục và chọn từng tin.";
    if (s == 3) return @"Tin chép lên đầu Lịch sử, giữ thứ tự cũ. Xong bạn tick rồi Gom vào thư mục như bình thường. Không xoá dữ liệu đang có.";
    return nil;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.backgroundColor = MVColorItemCard;
    c.textLabel.textColor = UIColor.whiteColor;
    c.detailTextLabel.textColor = [UIColor colorWithWhite:0.62 alpha:1];
    if (ip.section == 0) {
        BOOL all = self.groups.count && _chosen.count == self.groups.count;
        c.textLabel.text = all ? @"Bỏ chọn tất cả" : @"Chọn tất cả";
        c.textLabel.textColor = UIColor.systemBlueColor;
    } else if (ip.section == 1) {
        NSDictionary *g = self.groups[ip.row];
        BOOL on = [_chosen containsObject:g[@"key"]];
        c.textLabel.text = g[@"name"];
        c.detailTextLabel.text = [NSString stringWithFormat:@"%@ tin", g[@"count"]];
        c.imageView.image = [UIImage systemImageNamed:on ? @"checkmark.square.fill" : @"square"];
        c.imageView.tintColor = on ? MVColorAccent : [UIColor colorWithWhite:0.55 alpha:1];
        c.accessoryType = UITableViewCellAccessoryDetailButton;
    } else if (ip.section == 2) {
        UISwitch *sw = [UISwitch new];
        sw.on = ip.row == 0 ? gCVSkip : gCVMerge;
        sw.tag = ip.row;
        [sw addTarget:self action:@selector(_sw:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        c.textLabel.text = ip.row == 0 ? @"Bỏ qua tin đã có" : @"Tự gộp chữ + ảnh";
        c.detailTextLabel.text = ip.row == 0 ? @"Chữ trùng / tin đã lấy trước đó thì không chép lại" : @"Ảnh chép ngay sau tin chữ (≤ 3 phút) thành 1 tin";
    } else {
        NSUInteger n = [self _count];
        c.textLabel.text = n ? [NSString stringWithFormat:@"Chép %lu tin vào Lịch sử", (unsigned long)n] : @"Chép vào Lịch sử";
        c.textLabel.textAlignment = NSTextAlignmentCenter;
        c.textLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightBold];
        c.textLabel.textColor = n ? MVColorAccentText : [UIColor colorWithWhite:0.6 alpha:1];
        c.backgroundColor = n ? MVColorAccent : MVColorItemCard;
    }
    return c;
}
- (void)_sw:(UISwitch *)sw { if (sw.tag == 0) gCVSkip = sw.on; else gCVMerge = sw.on; }
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0) {
        if (_chosen.count == self.groups.count) [_chosen removeAllObjects];
        else for (NSDictionary *g in self.groups) if (g[@"key"]) [_chosen addObject:g[@"key"]];
    } else if (ip.section == 1) {
        NSString *k = self.groups[ip.row][@"key"];
        if (!k) return;
        if ([_chosen containsObject:k]) [_chosen removeObject:k]; else [_chosen addObject:k];
    } else if (ip.section == 3) {
        if (!_chosen.count) return;
        __weak typeof(self) ws = self;
        MVCVRun(self, @"cvImport", @{ @"keys": _chosen.allObjects, @"merge": @(gCVMerge), @"skip": @(gCVSkip) }, @"Đang chép vào Lịch sử", ^(NSDictionary *r) {
            NSString *msg = [r[@"result"] length] ? r[@"result"] : (r[@"error"] ?: @"Xong.");
            if ([msg hasPrefix:@"❌"] || [r[@"error"] length]) { MVCVSay(ws, @"CopyVault", msg); return; }
            if (ws.onFinished) ws.onFinished(msg);
        });
        return;
    } else return;
    [tv reloadData];
}
- (void)tableView:(UITableView *)tv accessoryButtonTappedForRowWithIndexPath:(NSIndexPath *)ip {
    NSDictionary *g = self.groups[ip.row];
    __weak typeof(self) ws = self;
    MVCVRun(self, @"cvItems", @{ @"key": g[@"key"] ?: @"" }, @"Đang đọc tin", ^(NSDictionary *r) {
        NSArray *items = [r[@"items"] isKindOfClass:NSArray.class] ? r[@"items"] : @[];
        if (!items.count) { MVCVSay(ws, g[@"name"], [r[@"error"] length] ? r[@"error"] : @"Thư mục này không có tin nào."); return; }
        MVCVItemsController *vc = [[MVCVItemsController alloc] initWithStyle:UITableViewStylePlain];
        vc.key = g[@"key"]; vc.name = g[@"name"]; vc.items = items;
        vc.onFinished = ws.onFinished;
        [ws.navigationController pushViewController:vc animated:YES];
    });
}
@end
