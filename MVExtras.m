#import "MVExtras.h"
#import "MVStore.h"
#import "MVShared.h"

#pragma mark - Photo viewer

@interface MVZoomPage : UIScrollView <UIScrollViewDelegate>
@property (nonatomic, strong) UIImageView *imageView;
- (void)setImage:(UIImage *)image;
@end

@implementation MVZoomPage
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) {
        self.delegate = self;
        self.minimumZoomScale = 1;
        self.maximumZoomScale = 4;
        self.showsVerticalScrollIndicator = NO;
        self.showsHorizontalScrollIndicator = NO;
        _imageView = [[UIImageView alloc] initWithFrame:self.bounds];
        _imageView.contentMode = UIViewContentModeScaleAspectFit;
        _imageView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [self addSubview:_imageView];
        UITapGestureRecognizer *dbl = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_double:)];
        dbl.numberOfTapsRequired = 2;
        [self addGestureRecognizer:dbl];
    }
    return self;
}
- (void)setImage:(UIImage *)image { _imageView.image = image; }
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)s { return _imageView; }
- (void)_double:(UITapGestureRecognizer *)g {
    if (self.zoomScale > 1) [self setZoomScale:1 animated:YES];
    else {
        CGPoint p = [g locationInView:_imageView];
        [self zoomToRect:CGRectMake(p.x - 60, p.y - 60, 120, 120) animated:YES];
    }
}
@end

@interface MVImageViewer () <UIScrollViewDelegate>
@end

@implementation MVImageViewer {
    MVItem *_item;
    UIScrollView *_pager;
    NSMutableArray<MVZoomPage *> *_pages;
    UILabel *_counter;
    NSTimer *_poll;
    NSInteger _tries;
    NSInteger _start;     // mở ở ảnh này (-1 = đã cuộn tới)
}

+ (void)presentForItem:(MVItem *)item from:(UIViewController *)presenter { [self presentForItem:item from:presenter index:0]; }
+ (void)presentForItem:(MVItem *)item from:(UIViewController *)presenter index:(NSUInteger)index {
    if (!item.imageCount) return;
    MVImageViewer *v = [MVImageViewer new];
    v->_item = item;
    v->_start = index < item.imageCount ? (NSInteger)index : 0;
    v.modalPresentationStyle = UIModalPresentationOverFullScreen;
    v.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    [[MVStore shared] requestFullImagesForItem:item];
    [presenter presentViewController:v animated:YES completion:nil];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;
    _pager = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    _pager.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _pager.pagingEnabled = YES;
    _pager.showsHorizontalScrollIndicator = NO;
    _pager.delegate = self;
    [self.view addSubview:_pager];

    _pages = [NSMutableArray array];
    UIImage *thumb = _item.image;   // small copy, shown until the big one is ready
    for (NSUInteger k = 0; k < _item.imageCount; k++) {
        MVZoomPage *p = [[MVZoomPage alloc] initWithFrame:CGRectZero];
        [p setImage:(k == 0 ? thumb : nil)];
        [_pager addSubview:p];
        [_pages addObject:p];
    }

    _counter = [UILabel new];
    _counter.textColor = UIColor.whiteColor;
    _counter.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightSemibold];
    _counter.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_counter];
    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setImage:[UIImage systemImageNamed:@"xmark.circle.fill"] forState:UIControlStateNormal];
    close.tintColor = [UIColor colorWithWhite:1 alpha:0.85];
    close.transform = CGAffineTransformMakeScale(1.4, 1.4);
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [close addTarget:self action:@selector(_close) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:close];
    // ⬇︎ tải ảnh đang xem về Thư viện (nhấn giữ: tải tất cả)
    UIButton *dl = [UIButton buttonWithType:UIButtonTypeSystem];
    [dl setImage:[UIImage systemImageNamed:@"square.and.arrow.down.fill"] forState:UIControlStateNormal];
    [dl setTitle:@" Tải về" forState:UIControlStateNormal];
    dl.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    dl.tintColor = UIColor.whiteColor;
    dl.backgroundColor = [UIColor colorWithWhite:1 alpha:0.16];
    dl.layer.cornerRadius = 15;
    dl.contentEdgeInsets = UIEdgeInsetsMake(5, 10, 5, 12);
    dl.translatesAutoresizingMaskIntoConstraints = NO;
    [dl addTarget:self action:@selector(_saveCurrent) forControlEvents:UIControlEventTouchUpInside];
    [dl addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_saveAll:)]];
    [self.view addSubview:dl];
    UIButton *all = nil;   // ⬇︎ tải cả N ảnh (dưới đáy)
    if (_item.imageCount > 1) {
        all = [UIButton buttonWithType:UIButtonTypeSystem];
        [all setTitle:[NSString stringWithFormat:@"⬇︎ Tải cả %lu ảnh", (unsigned long)_item.imageCount] forState:UIControlStateNormal];
        all.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        all.tintColor = [UIColor colorWithRed:0.49 green:0.95 blue:0.69 alpha:1];
        all.backgroundColor = [UIColor colorWithWhite:1 alpha:0.16];
        all.layer.cornerRadius = 8;
        all.contentEdgeInsets = UIEdgeInsetsMake(9, 18, 9, 18);
        all.translatesAutoresizingMaskIntoConstraints = NO;
        [all addTarget:self action:@selector(_saveAllTap) forControlEvents:UIControlEventTouchUpInside];
        [self.view addSubview:all];
    }
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    if (all) [NSLayoutConstraint activateConstraints:@[
        [all.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [all.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-14],
    ]];
    [NSLayoutConstraint activateConstraints:@[
        [dl.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:16],
        [dl.centerYAnchor constraintEqualToAnchor:_counter.centerYAnchor],
        [_counter.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
        [_counter.topAnchor constraintEqualToAnchor:g.topAnchor constant:10],
        [close.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-18],
        [close.centerYAnchor constraintEqualToAnchor:_counter.centerYAnchor],
    ]];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_close)];
    for (MVZoomPage *p in _pages) [tap requireGestureRecognizerToFail:p.gestureRecognizers.lastObject];
    [_pager addGestureRecognizer:tap];
    UISwipeGestureRecognizer *down = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(_close)];
    down.direction = UISwipeGestureRecognizerDirectionDown;
    [self.view addGestureRecognizer:down];

    [self _load];
    _poll = [NSTimer scheduledTimerWithTimeInterval:0.25 target:self selector:@selector(_load) userInfo:nil repeats:YES];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGSize s = _pager.bounds.size;
    for (NSUInteger k = 0; k < _pages.count; k++) _pages[k].frame = CGRectMake(k * s.width, 0, s.width, s.height);
    _pager.contentSize = CGSizeMake(s.width * _pages.count, s.height);
    if (_start > 0 && s.width > 0) { _pager.contentOffset = CGPointMake(_start * s.width, 0); _start = -1; }
    [self _updateCounter];
}

- (void)_load {
    BOOL missing = NO;
    for (NSUInteger k = 0; k < _pages.count; k++) {
        MVZoomPage *p = _pages[k];
        if (p.tag == 1) continue;   // big one already in
        UIImage *img = [[MVStore shared] fullImageForItem:_item index:k];
        if (img) { [p setImage:img]; p.tag = 1; } else missing = YES;
    }
    if (!missing || ++_tries > 120) { [_poll invalidate]; _poll = nil; }
}

- (void)_updateCounter {
    CGFloat w = _pager.bounds.size.width;
    NSUInteger page = w > 0 ? (NSUInteger)round(_pager.contentOffset.x / w) : 0;
    _counter.text = _pages.count > 1 ? [NSString stringWithFormat:@"%lu / %lu", (unsigned long)page + 1, (unsigned long)_pages.count] : nil;
}

- (void)scrollViewDidScroll:(UIScrollView *)s { if (s == _pager) [self _updateCounter]; }

- (void)_saveCurrent {
    CGFloat w = _pager.bounds.size.width;
    NSUInteger page = w > 0 ? (NSUInteger)round(_pager.contentOffset.x / w) : 0;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [[MVStore shared] savePhotosOfItems:@[ _item ] indexes:@[ @[ @(page) ] ]];
}

- (void)_saveAllTap {
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [[MVStore shared] savePhotosOfItems:@[ _item ] indexes:@[ NSNull.null ]];
}

- (void)_saveAll:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [[MVStore shared] savePhotosOfItems:@[ _item ] indexes:@[ NSNull.null ]];
}

- (void)_close { [_poll invalidate]; [self dismissViewControllerAnimated:YES completion:nil]; }
- (BOOL)prefersStatusBarHidden { return YES; }
@end

#pragma mark - Trash

@implementation MVTrashController {
    NSArray<NSDictionary *> *_rows;
}

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Thùng rác";
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Dọn sạch" style:UIBarButtonItemStylePlain
                                                                             target:self action:@selector(_empty)];
    self.navigationItem.rightBarButtonItem.tintColor = UIColor.systemRedColor;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_reload)
                                                 name:MVStoreDidChangeNotification object:nil];
    [self _reload];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)_reload {
    _rows = [MVStore shared].trash;
    self.navigationItem.rightBarButtonItem.enabled = _rows.count > 0;
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return MAX(_rows.count, 1); }

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return @"Tin, tin Yêu thích và thư mục đã xoá được giữ 7 ngày. Chạm vào một dòng để khôi phục hoặc xoá hẳn.";
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"t"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"t"];
    c.textLabel.numberOfLines = 2;
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    if (!_rows.count) {
        c.textLabel.text = @"Thùng rác trống";
        c.textLabel.textColor = UIColor.secondaryLabelColor;
        c.detailTextLabel.text = nil;
        c.imageView.image = nil;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    c.selectionStyle = UITableViewCellSelectionStyleDefault;
    c.textLabel.textColor = UIColor.labelColor;
    NSDictionary *e = _rows[ip.row];
    NSDate *at = e[@"at"];
    NSInteger left = MAX(0, 7 - (NSInteger)floor(-[at timeIntervalSinceNow] / 86400.0));
    static NSDateFormatter *df;
    if (!df) { df = [NSDateFormatter new]; df.dateFormat = @"HH:mm dd/MM"; }
    NSString *when = [NSString stringWithFormat:@"Xoá lúc %@ · còn %ld ngày", [df stringFromDate:at], (long)left];
    if ([e[@"kind"] isEqualToString:@"folder"]) {
        c.imageView.image = [UIImage systemImageNamed:@"folder"];
        c.textLabel.text = [NSString stringWithFormat:@"Thư mục: %@", e[@"folder"][@"name"]];
        c.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %lu tin", when, (unsigned long)[e[@"members"] count]];
    } else {
        NSDictionary *d = e[@"item"];
        MVItem *i = [MVItem itemWithDictionary:d];
        c.imageView.image = [UIImage systemImageNamed:(i.type == MVItemTypeImage ? @"photo" : (i.isBundle ? @"photo.on.rectangle" : @"doc.text"))];
        NSString *t = i.title.length ? i.title : (i.type == MVItemTypeImage ? [NSString stringWithFormat:@"%lu ảnh", (unsigned long)i.imageCount] : i.text);
        c.textLabel.text = t;
        NSString *fname = [[MVStore shared] folderWithID:i.folderID].name;
        c.detailTextLabel.text = fname ? [NSString stringWithFormat:@"%@ · 📁 %@", when, fname] : when;
    }
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (!_rows.count) return;
    NSString *tid = _rows[ip.row][@"tid"];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:nil message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [a addAction:[UIAlertAction actionWithTitle:@"Khôi phục" style:UIAlertActionStyleDefault handler:^(id _) {
        [[MVStore shared] restoreTrashEntry:tid];
        [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá hẳn" style:UIAlertActionStyleDestructive handler:^(id _) {
        [[MVStore shared] deleteTrashEntry:tid];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    UIView *cell = [tv cellForRowAtIndexPath:ip];
    a.popoverPresentationController.sourceView = cell;
    a.popoverPresentationController.sourceRect = cell.bounds;
    [self presentViewController:a animated:YES completion:nil];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (!_rows.count) return nil;
    NSString *tid = _rows[ip.row][@"tid"];
    UIContextualAction *restore = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Khôi phục"
        handler:^(UIContextualAction *x, UIView *v, void (^done)(BOOL)) { [[MVStore shared] restoreTrashEntry:tid]; done(YES); }];
    restore.backgroundColor = UIColor.systemBlueColor;
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Xoá hẳn"
        handler:^(UIContextualAction *x, UIView *v, void (^done)(BOOL)) { [[MVStore shared] deleteTrashEntry:tid]; done(YES); }];
    return [UISwipeActionsConfiguration configurationWithActions:@[del, restore]];
}

- (void)_empty {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Dọn sạch thùng rác?"
        message:@"Mọi thứ trong thùng rác sẽ bị xoá hẳn, không lấy lại được." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Dọn sạch" style:UIAlertActionStyleDestructive handler:^(id _) { [[MVStore shared] emptyTrash]; }]];
    [self presentViewController:a animated:YES completion:nil];
}
@end
