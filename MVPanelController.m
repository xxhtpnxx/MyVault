#import "MVPanelController+Private.h"
#import "MVPhotoEnhance.h"
#import "MVScriptArea.h"
#import "MVKhach.h"
#import "MVDuyet.h"
#import "MVHopDong.h"

// Two tabs:
//  - Lịch sử:   full-width list of everything copied, filter menu on the ☰ button
//  - Yêu thích: folder sidebar ("Tất cả" + your folders + "+/-") and the items saved in folders

// Remember where the user was between openings
static NSInteger    gLastTab = kTabHistory;
NSString    *gLastFolderID = nil;
static NSInteger    gForceTab = -1;      // nút L.Sử / Thích / Kho vừa bấm: tab bắt buộc khi bảng hiện
static CFAbsoluteTime gOpenDuyetAt = 0;  // icon màn hình chính copyhtpn://duyet
static CFAbsoluteTime gOpenKhachAt = 0;  // icon màn hình chính copyhtpn://khach: mở bảng xong nhảy vào Sổ khách
static NSString    *gForceFolder;
static CFAbsoluteTime gForceAt;
static MVFilterKind gHistoryKind = MVFilterAll;
BOOL         gSidebarHidden = NO;
static CGFloat      gSidebarWidth = 140;
static CGFloat      gSidebarRowHeight = 46;   // "Chiều cao dòng thư mục"
static BOOL         gHideFavoritesInHistory = YES; // items saved to a folder leave Lịch sử
static BOOL         gHideMergedInHistory = YES;    // tin gộp (chữ + ảnh) không hiện ở Lịch sử
static const CGFloat kSidebarMin = 90, kSidebarMax = 260;

// Folder row: the name gets all the width left of the count, aligned as set in Settings
// ("Căn chữ thư mục"), and is cut with … before it reaches the count.
NSInteger gSidebarAlign = 0;   // 0 trái, 1 giữa, 2 phải

// ⭐ Thư mục hay dùng: ngôi sao thay chấm tròn, đứng đầu các danh sách chọn thư mục để lưu / gom
static NSMutableOrderedSet<NSString *> *gStars;
static NSMutableOrderedSet<NSString *> *MVStars(void) {
    if (!gStars) {
        id raw = nil;
        if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"])
            raw = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("starFolders"), (__bridge CFStringRef)kMVPrefsDomain));
        else {
            NSString *p = [MVClientHome() stringByAppendingPathComponent:@"tmp/" kMVClientDirName "/settings.plist"];
            raw = [NSDictionary dictionaryWithContentsOfFile:p][@"allPrefs"][@"starFolders"];
        }
        gStars = [NSMutableOrderedSet orderedSet];
        if ([raw isKindOfClass:NSArray.class]) for (id x in raw) if ([x isKindOfClass:NSString.class]) [gStars addObject:x];
    }
    return gStars;
}
BOOL MVIsStar(MVFolder *f) { return f.uid && [MVStars() containsObject:f.uid]; }
void MVToggleStar(MVFolder *f) {
    if (!f.uid) return;
    NSMutableOrderedSet *st = MVStars();
    if ([st containsObject:f.uid]) [st removeObject:f.uid]; else [st addObject:f.uid];
    [[MVStore shared] setSharedPref:@"starFolders" value:st.array];
}
NSArray<MVFolder *> *MVStarFolders(void) {
    NSMutableArray *o = [NSMutableArray array];
    MVStore *st = [MVStore shared];
    for (NSString *u in MVStars()) { MVFolder *f = [st folderWithID:u]; if (f && ![st isFolderLocked:f]) [o addObject:f]; }
    return o;
}

@implementation MVPanelController

+ (void)setHideFavoritesInHistory:(BOOL)hide { gHideFavoritesInHistory = hide; }
+ (void)setHideMergedInHistory:(BOOL)hide { gHideMergedInHistory = hide; }

+ (void)setSidebarTextAlignment:(NSInteger)a { gSidebarAlign = MIN(MAX(a, 0), 2); }

NSString *gLockPIN = nil;
+ (void)setLockPIN:(NSString *)pin {
    NSString *p = [pin isKindOfClass:NSString.class] ? pin : ([pin respondsToSelector:@selector(stringValue)] ? [(id)pin stringValue] : nil);
    p = [p stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    gLockPIN = p.length ? p : nil;
}
// folders unlocked with the PIN while the panel is open
NSMutableSet<NSString *> *MVUnlocked(void) {
    static NSMutableSet *s; static dispatch_once_t o;
    dispatch_once(&o, ^{ s = [NSMutableSet set]; });
    return s;
}
// last values typed into template fields, offered next time
NSMutableDictionary<NSString *, NSString *> *MVFieldMemory(void) {
    static NSMutableDictionary *d; static dispatch_once_t o;
    dispatch_once(&o, ^{ d = [NSMutableDictionary dictionary]; });
    return d;
}

+ (void)setSidebarRowHeight:(CGFloat)h { gSidebarRowHeight = MIN(MAX(h, 26), 80); }

+ (void)setSidebarWidth:(CGFloat)width { gSidebarWidth = MIN(MAX(width, kSidebarMin), kSidebarMax); }

#pragma mark - Setup

// Sidebar background: 12pt corners, except bottom-left which, when the panel sits on the
// bottom edge, is concentric with the screen's corner (so it isn't cut by the card's curve).
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self _shapeSidebar];
}

- (void)_shapeSidebar {
    if (!_sideBG) return;
    CGRect b = _sideBG.bounds;
    CGFloat r = 5, bl = 5;
    static CGFloat screenR = -1;
    if (screenR < 0) { screenR = 0; @try { screenR = [[UIScreen.mainScreen valueForKey:@"_displayCornerRadius"] doubleValue]; } @catch (id e) {} }
    if (screenR > 0 && _sideBG.window) {
        CGRect inScreen = [_sideBG convertRect:b toCoordinateSpace:UIScreen.mainScreen.coordinateSpace];
        CGFloat left = CGRectGetMinX(inScreen);
        CGFloat bottom = UIScreen.mainScreen.bounds.size.height - CGRectGetMaxY(inScreen);
        if (bottom < screenR) bl = MAX(r, screenR - MAX(left, bottom));
    }
    bl = MIN(bl, MIN(b.size.width, b.size.height) / 2);
    r = MIN(r, MIN(b.size.width, b.size.height) / 2);
    CGFloat x0 = CGRectGetMinX(b), x1 = CGRectGetMaxX(b), y0 = CGRectGetMinY(b), y1 = CGRectGetMaxY(b);
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(x0 + r, y0)];
    [p addLineToPoint:CGPointMake(x1 - r, y0)];
    [p addArcWithCenter:CGPointMake(x1 - r, y0 + r) radius:r startAngle:-M_PI_2 endAngle:0 clockwise:YES];
    [p addLineToPoint:CGPointMake(x1, y1 - r)];
    [p addArcWithCenter:CGPointMake(x1 - r, y1 - r) radius:r startAngle:0 endAngle:M_PI_2 clockwise:YES];
    [p addLineToPoint:CGPointMake(x0 + bl, y1)];
    [p addArcWithCenter:CGPointMake(x0 + bl, y1 - bl) radius:bl startAngle:M_PI_2 endAngle:M_PI clockwise:YES];
    [p addLineToPoint:CGPointMake(x0, y0 + r)];
    [p addArcWithCenter:CGPointMake(x0 + r, y0 + r) radius:r startAngle:M_PI endAngle:-M_PI_2 clockwise:YES];
    [p closePath];
    _sideMask.frame = b;
    _sideMask.path = p.CGPath;
}

// Màu kiểu icon chức năng: nền tối pha màu, viền mảnh cùng màu, chữ / biểu tượng sáng
UIColor *MVHex(unsigned int h) { return [UIColor colorWithRed:((h >> 16) & 0xFF) / 255.0 green:((h >> 8) & 0xFF) / 255.0 blue:(h & 0xFF) / 255.0 alpha:1]; }
static const MVTint kTintYellow = { 0x2A1E05, 0xD39A1C, 0xF5C04A };

void MVStyleTile(UIButton *b, MVTint t, CGFloat radius) {
    b.backgroundColor = MVHex(t.bg);
    b.layer.borderColor = MVHex(t.border).CGColor;
    b.layer.borderWidth = 1.5;
    b.layer.cornerRadius = radius;
    b.layer.cornerCurve = kCACornerCurveContinuous;
    b.tintColor = MVHex(t.fg);
    [b setTitleColor:MVHex(t.fg) forState:UIControlStateNormal];
}

UIButton *MVTileButton(NSString *symbol, NSString *title, MVTint t) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    if (symbol) [b setImage:[UIImage systemImageNamed:symbol withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
    if (title) [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
    if (symbol && title) b.titleEdgeInsets = UIEdgeInsetsMake(0, 6, 0, -6);
    b.contentEdgeInsets = UIEdgeInsetsMake(0, title ? 12 : 0, 0, title ? 16 : 0);
    MVStyleTile(b, t, 4);             // bo ít
    return b;
}

- (void)_setNavMenu:(UIMenu *)m {
    UIButton *b = (UIButton *)_menuButton.customView;
    if ([b isKindOfClass:UIButton.class]) { b.menu = m; b.showsMenuAsPrimaryAction = YES; }
    else _menuButton.menu = m;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.navigationController.navigationBar.prefersLargeTitles = NO;   // Zalo bật tiêu đề lớn cho cả app
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
}

static CFAbsoluteTime gMVOpenT0;   // đo thời gian mở bảng (ghi vào Nhật ký) để biết chỗ nào chậm
- (void)viewDidLoad {
    gMVOpenT0 = CFAbsoluteTimeGetCurrent();
    [super viewDidLoad];
    // trong app: vuốt sang đa nhiệm / ra màn hình chính → đóng bảng cho gọn (không đóng khi đang hiện ô nhập)
    if ([MVStore shared].isClient) {
        __weak typeof(self) ws = self;
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:NSOperationQueue.mainQueue
                                                      usingBlock:^(NSNotification *n) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                __strong typeof(ws) s = ws;
                if (!s || gMVPromptOpen > 0 || UIApplication.sharedApplication.applicationState == UIApplicationStateActive) return;
                if (!s.view.window) return;
                [s _close];
            });
        }];
    }
    gStars = nil;   // đọc lại thư mục ⭐ mỗi lần mở bảng
    self.view.backgroundColor = MVColorCard;

    // Một số app (Zalo) bật tiêu đề lớn cho cả app: tắt để không chừa trống phía trên ô tìm kiếm
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.navigationController.navigationBar.prefersLargeTitles = NO;
    // Navigation bar blends into the card (no black bar)
    UINavigationBarAppearance *nb = [UINavigationBarAppearance new];
    [nb configureWithTransparentBackground];
    nb.backgroundColor = MVColorCard;
    self.navigationItem.standardAppearance = nb;
    self.navigationItem.scrollEdgeAppearance = nb;
    self.navigationItem.compactAppearance = nb;

    _segment = [[UISegmentedControl alloc] initWithItems:@[@"Lịch sử", @"Yêu thích"]];
    _segment.selectedSegmentIndex = gLastTab;
    _segment.backgroundColor = MVColorSidebar;
    _segment.selectedSegmentTintColor = MVHex(0x124A43);
    [_segment setTitleTextAttributes:@{ NSForegroundColorAttributeName: MVHex(kTintTeal.fg),
                                        NSFontAttributeName: [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold] } forState:UIControlStateSelected];
    [_segment setTitleTextAttributes:@{ NSForegroundColorAttributeName: [UIColor colorWithWhite:0.72 alpha:1] } forState:UIControlStateNormal];
    [_segment addTarget:self action:@selector(_applyMode) forControlEvents:UIControlEventValueChanged];
    // 3 nút riêng: Lịch sử · Yêu thích · Kho hàng (_segment chỉ giữ trạng thái tab)
    NSMutableArray *tabs = [NSMutableArray array];
    NSArray *tabTitles = gMVCompactUI ? @[@"Lịch sử", @"★ Thích", @"Kho"] : @[@"↺ Lịch sử", @"★ Yêu thích", @"📦 Kho"];
    for (NSInteger t = 0; t < 3; t++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:tabTitles[t] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        b.titleLabel.lineBreakMode = NSLineBreakByClipping;
        b.tag = t;
        [b addTarget:self action:@selector(_tabTapped:) forControlEvents:UIControlEventTouchUpInside];
        [tabs addObject:b];
    }
    _tabButtons = tabs;
    // dòng thứ 2 dưới thanh trên: 3 tab rộng đều (khung cố định, không tự co giãn theo chữ)
    UIStackView *tabBar = [[UIStackView alloc] initWithArrangedSubviews:tabs];
    tabBar.distribution = UIStackViewDistributionFillEqually;
    tabBar.spacing = 6;
    if (gMVCompactUI) {                // gọn: 3 tab nhỏ nằm cùng hàng với ô tìm kiếm
        tabBar.distribution = UIStackViewDistributionFill;
        tabBar.spacing = 2;
        tabBar.layoutMargins = UIEdgeInsetsMake(3, 3, 3, 3);
        tabBar.layoutMarginsRelativeArrangement = YES;
        tabBar.layer.cornerRadius = 10;
        tabBar.layer.cornerCurve = kCACornerCurveContinuous;
        for (UIButton *b in tabs) b.contentEdgeInsets = UIEdgeInsetsMake(0, 8, 0, 8);
        [tabBar setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [tabBar setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    }
    tabBar.translatesAutoresizingMaskIntoConstraints = NO;
    _tabBar = tabBar;
    UILabel *navTitle = [UILabel new];
    navTitle.text = @"CopyHTPN";
    navTitle.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    navTitle.textColor = [UIColor colorWithWhite:0.85 alpha:1];
    BOOL head2 = gMVCompactUI && gMVHeader2;   // đầu bảng 2 hàng: 3 tab nằm giữa thanh trên, tên thư mục + số tin ở chip
    self.navigationItem.titleView = head2 ? _tabBar : (gMVCompactUI ? [self _compactFolderButton] : navTitle);
    if (gMVCompactUI) gSidebarHidden = YES;   // cây thư mục mở khi chạm tên thư mục
    [self _updateTabButtons];

    UIButton *menuTile = MVTileButton(@"list.bullet", nil, kTintBlue);
    [menuTile.widthAnchor constraintEqualToConstant:(gMVCompactUI ? 30 : 36)].active = YES;   // gọn: nút trên cùng nhỏ
    [menuTile.heightAnchor constraintEqualToConstant:(gMVCompactUI ? 30 : 34)].active = YES;
    _menuButton = [[UIBarButtonItem alloc] initWithCustomView:menuTile];
    self.navigationItem.leftBarButtonItem = _menuButton;
    UIButton *doneTile = MVTileButton(nil, @"Xong", kTintTeal);
    doneTile.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 12);
    [doneTile.heightAnchor constraintEqualToConstant:(gMVCompactUI ? 30 : 34)].active = YES;
    [doneTile addTarget:self action:@selector(_close) forControlEvents:UIControlEventTouchUpInside];
    UIButton *gearTile = MVTileButton(@"gearshape", nil, kTintYellow);
    [gearTile.widthAnchor constraintEqualToConstant:(gMVCompactUI ? 30 : 36)].active = YES;
    [gearTile.heightAnchor constraintEqualToConstant:(gMVCompactUI ? 30 : 34)].active = YES;
    [gearTile addTarget:self action:@selector(_showSettings) forControlEvents:UIControlEventTouchUpInside];
    UIBarButtonItem *done = [[UIBarButtonItem alloc] initWithCustomView:doneTile];
    UIBarButtonItem *gear = [[UIBarButtonItem alloc] initWithCustomView:gearTile];
    UIButton *findTile = nil;
    if (head2) {
        findTile = MVTileButton(@"magnifyingglass", nil, kTintBlue);
        [findTile.widthAnchor constraintEqualToConstant:30].active = YES;
        [findTile.heightAnchor constraintEqualToConstant:30].active = YES;
        [findTile addTarget:self action:@selector(_compactSearchTapped) forControlEvents:UIControlEventTouchUpInside];
        self.navigationItem.rightBarButtonItems = @[done, gear, [[UIBarButtonItem alloc] initWithCustomView:findTile]];
    } else
    self.navigationItem.rightBarButtonItems = @[done, gear];   // first = rightmost
    if (gMVCompactUI) {
        [self _compactStyleTile:menuTile color:MVColorBtnMenu filled:NO];
        [self _compactStyleTile:gearTile color:MVColorBtnGear filled:NO];
        [self _compactStyleTile:doneTile color:MVColorBtnDone filled:YES];
        doneTile.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightHeavy];
        doneTile.contentEdgeInsets = UIEdgeInsetsMake(0, 9, 0, 9);
        if (findTile) [self _compactStyleTile:findTile color:MVColorBtnMenu filled:NO];
        for (UIButton *t in (findTile ? @[menuTile, gearTile, findTile] : @[menuTile, gearTile])) {
            UIImage *im = [t imageForState:UIControlStateNormal];
            [t setImage:[im imageWithConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
        }
    }

    // Header: [folder title] [search bar]
    _folderTitle = [UILabel new];
    _folderTitle.font = [UIFont systemFontOfSize:[MVItemCell fontSize] weight:UIFontWeightMedium];
    _folderTitle.textColor = UIColor.secondaryLabelColor;
    _folderTitle.lineBreakMode = NSLineBreakByTruncatingTail;
    [_folderTitle setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    _folderTitle.textColor = [UIColor colorWithRed:0.79 green:0.76 blue:1.0 alpha:1];   // tên thư mục dưới ô tìm kiếm

    _searchBar = [UISearchBar new];
    _searchBar.searchBarStyle = UISearchBarStyleMinimal;
    _searchBar.delegate = self;
    _searchBar.returnKeyType = UIReturnKeyDone;
    _searchBar.searchTextField.backgroundColor = MVColorField;
    [_searchBar.heightAnchor constraintEqualToConstant:(gMVCompactUI ? 36 : 42)].active = YES;   // slimmer than the default 56

    // ô tìm kiếm dài hết phần danh sách, tên thư mục nằm ngay dưới
    _fDays = -1;
    _fPlaces = [NSMutableArray array];
    _fFolderIDs = [NSMutableArray array];
    _cancelSearch = [UIButton buttonWithType:UIButtonTypeSystem];
    [_cancelSearch setTitle:@"Huỷ" forState:UIControlStateNormal];
    _cancelSearch.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    [_cancelSearch setTitleColor:MVHex(kTintTeal.fg) forState:UIControlStateNormal];
    _cancelSearch.contentEdgeInsets = UIEdgeInsetsMake(0, 4, 0, 6);
    [_cancelSearch setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_cancelSearch setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    _cancelSearch.hidden = YES;
    __weak typeof(self) wsSearch = self;
    [_cancelSearch addAction:[UIAction actionWithHandler:^(UIAction *a) { [wsSearch _setSearchMode:NO]; }] forControlEvents:UIControlEventTouchUpInside];
    UIStackView *searchRow = [[UIStackView alloc] initWithArrangedSubviews:((gMVCompactUI && !head2) ? @[_tabBar, _searchBar, _cancelSearch] : @[_searchBar, _cancelSearch])];
    _searchRow = searchRow;
    if (head2) searchRow.hidden = YES;   // bấm 🔍 mới hiện
    searchRow.spacing = gMVCompactUI ? 4 : 0;
    searchRow.alignment = gMVCompactUI ? UIStackViewAlignmentCenter : UIStackViewAlignmentFill;
    if (gMVCompactUI) [_tabBar.heightAnchor constraintEqualToConstant:30].active = YES;
    _filterGrid = [self _buildFilterGrid];
    _filterGrid.hidden = YES;
    _clearAllBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    _clearAllBtn.titleLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
    MVStyleTile(_clearAllBtn, kTintRed, 3);
    _clearAllBtn.layer.borderWidth = 1;
    _clearAllBtn.contentEdgeInsets = UIEdgeInsetsMake(2, 7, 2, 7);
    [_clearAllBtn setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_clearAllBtn setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    _clearAllBtn.hidden = YES;
    [_clearAllBtn addAction:[UIAction actionWithHandler:^(UIAction *a) { [wsSearch _resetFilters]; [wsSearch _filterChanged]; }] forControlEvents:UIControlEventTouchUpInside];
    [_folderTitle setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [_folderTitle setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    _fBeds = [NSMutableSet set];
    _fSheetBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    _fSheetBtn.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    [_fSheetBtn setTitle:@"🎨 Lọc căn" forState:UIControlStateNormal];
    [_fSheetBtn setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    _fSheetBtn.backgroundColor = [UIColor colorWithRed:0.11 green:0.62 blue:0.46 alpha:1];
    _fSheetBtn.layer.cornerRadius = 11;
    _fSheetBtn.contentEdgeInsets = UIEdgeInsetsMake(3, 9, 3, 9);
    [_fSheetBtn setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_fSheetBtn setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_fSheetBtn addAction:[UIAction actionWithHandler:^(UIAction *a) { [wsSearch _showFilterSheet]; }] forControlEvents:UIControlEventTouchUpInside];
    _titleRow = [[UIStackView alloc] initWithArrangedSubviews:@[_folderTitle, _fSheetBtn, _clearAllBtn]];
    _titleRow.alignment = UIStackViewAlignmentCenter;
    _titleRow.spacing = 6;
    _titleRow.layoutMarginsRelativeArrangement = YES;
    _titleRow.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(0, 0, 2, 8);
    UIView *pinsRowV = gMVCompactUI ? [self _compactPinsRow] : nil;         // dựng trước (đặt _compactAllBtn)
    UIView *quickRowV = gMVCompactUI ? [self _compactQuickRow] : nil;       // hàng nút tắt nằm TRÊN hàng NC/CC
    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:(gMVCompactUI ? @[searchRow, _filterGrid, quickRowV, pinsRowV, _titleRow]
                                                                                       : @[searchRow, _filterGrid, _titleRow])];
    header.axis = UILayoutConstraintAxisVertical;
    header.alignment = UIStackViewAlignmentFill;
    header.spacing = 0;

    // Sidebar (Yêu thích only)
    _sidebar = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _sidebar.backgroundColor = UIColor.clearColor;   // colour comes from _sideBG (shaped)
    _sidebar.dataSource = self; _sidebar.delegate = self;
    _sidebar.dropDelegate = self;           // drop items onto a folder
    _sidebar.dragDelegate = self;           // drag folders to reorder them / put them into a group
    _sidebar.dragInteractionEnabled = YES;
    // thin lines between folders
    _sidebar.separatorStyle = UITableViewCellSeparatorStyleSingleLine;
    _sidebar.separatorColor = MVColorSeparator;
    _sidebar.separatorInset = UIEdgeInsetsMake(0, 12, 0, 12);
    _sidebar.tableFooterView = [UIView new]; // no lines under the last row
    _sidebar.rowHeight = gSidebarRowHeight;
    _sidebar.layer.cornerRadius = 5;
    _sidebar.allowsSelectionDuringEditing = YES;

    // Item list
    _list = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _list.dataSource = self; _list.delegate = self;
    _list.prefetchDataSource = (id<UITableViewDataSourcePrefetching>)self;   // nạp sẵn ảnh dòng sắp cuộn tới
    _list.backgroundColor = UIColor.clearColor;
    _list.separatorColor = MVColorSeparator;
    _list.separatorStyle = UITableViewCellSeparatorStyleNone;   // items are cards now
    _list.dragDelegate = self;              // drag items onto a folder
    _list.dragInteractionEnabled = YES;
    _list.allowsMultipleSelectionDuringEditing = YES;
    _list.rowHeight = UITableViewAutomaticDimension;
    _list.estimatedRowHeight = 90;
    _list.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [_list registerClass:MVItemCell.class forCellReuseIdentifier:@"item"];
    [_list registerClass:MVCardCell.class forCellReuseIdentifier:@"card"];
    [_list registerClass:MVCompactCard.class forCellReuseIdentifier:@"compact"];
    [_list registerClass:UITableViewCell.class forCellReuseIdentifier:@"blank"];
    [_list registerClass:MVKhoCell.class forCellReuseIdentifier:@"kho"];
    UILongPressGestureRecognizer *khoLP = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_khoLongPress:)];
    khoLP.minimumPressDuration = 0.45;
    [_list addGestureRecognizer:khoLP];

    _sideBG = [UIView new];
    _sideBG.backgroundColor = MVColorSidebar;
    _sideBG.userInteractionEnabled = NO;
    _sideMask = [CAShapeLayer layer];
    _sideBG.layer.mask = _sideMask;
    for (UIView *v in @[_sideBG, _sidebar, header, _list]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:v];
    }
    [NSLayoutConstraint activateConstraints:@[
        [_sideBG.leadingAnchor constraintEqualToAnchor:_sidebar.leadingAnchor],
        [_sideBG.trailingAnchor constraintEqualToAnchor:_sidebar.trailingAnchor],
        [_sideBG.topAnchor constraintEqualToAnchor:_sidebar.topAnchor],
        [_sideBG.bottomAnchor constraintEqualToAnchor:_sidebar.bottomAnchor],
    ]];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    if (!gMVCompactUI) {
        [self.view addSubview:_tabBar];
        [NSLayoutConstraint activateConstraints:@[
            [_tabBar.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:6],
            [_tabBar.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-6],
            [_tabBar.topAnchor constraintEqualToAnchor:g.topAnchor constant:4],
            [_tabBar.heightAnchor constraintEqualToConstant:34],
        ]];
    }
    _sidebarWidth = [_sidebar.widthAnchor constraintEqualToConstant:0];
    [NSLayoutConstraint activateConstraints:@[
        [_sidebar.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:6],
        [_sidebar.topAnchor constraintEqualToAnchor:header.bottomAnchor constant:4],
        [_sidebar.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-6],
        _sidebarWidth,

        [header.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:6],   // ô tìm kiếm dài hết bảng
        [header.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-6],
        (gMVCompactUI ? [header.topAnchor constraintEqualToAnchor:g.topAnchor constant:4]
                      : [header.topAnchor constraintEqualToAnchor:_tabBar.bottomAnchor constant:4]),

        (gMVCompactUI ? [_list.leadingAnchor constraintEqualToAnchor:g.leadingAnchor]   // gọn: cây thư mục đè lên danh sách
                      : [_list.leadingAnchor constraintEqualToAnchor:_sidebar.trailingAnchor constant:2]),
        [_list.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [_list.topAnchor constraintEqualToAnchor:header.bottomAnchor constant:0],
    ]];
    _listBottom = [_list.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor];
    _listBottom.active = YES;

    // Drag handle on the sidebar's right edge to resize it
    _resizeHandle = [UIView new];
    _resizeHandle.translatesAutoresizingMaskIntoConstraints = NO;
    UIView *grip = [UIView new];
    grip.translatesAutoresizingMaskIntoConstraints = NO;
    grip.backgroundColor = [UIColor.tertiaryLabelColor colorWithAlphaComponent:0.6];
    grip.layer.cornerRadius = 2;
    [_resizeHandle addSubview:grip];
    [self.view addSubview:_resizeHandle];
    [NSLayoutConstraint activateConstraints:@[
        [_resizeHandle.centerXAnchor constraintEqualToAnchor:_sidebar.trailingAnchor constant:2],
        [_resizeHandle.centerYAnchor constraintEqualToAnchor:_sidebar.centerYAnchor],
        [_resizeHandle.widthAnchor constraintEqualToConstant:22],
        [_resizeHandle.heightAnchor constraintEqualToConstant:90],
        [grip.centerXAnchor constraintEqualToAnchor:_resizeHandle.centerXAnchor],
        [grip.centerYAnchor constraintEqualToAnchor:_resizeHandle.centerYAnchor],
        [grip.widthAnchor constraintEqualToConstant:4],
        [grip.heightAnchor constraintEqualToConstant:44],
    ]];
    [_resizeHandle addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(_resize:)]];

    if (gMVCompactUI) {
        [self.view bringSubviewToFront:_sideBG];
        [self.view bringSubviewToFront:_sidebar];
        _sideBG.layer.shadowOpacity = 0;
        [self _compactInstallTapToClose];
    }
    [self _buildSelectBar];
    [self _buildGatherBar];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_storeChanged)
                                                 name:MVStoreDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_openTabNow)
                                                 name:@"MVOpenTabNow" object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_startSearchNow)
                                                 name:@"MVPanelStartSearch" object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_showFilterSheet)
                                                 name:@"MVPanelShowFilter" object:nil];   // icon "Mở bảng ở ô tìm" khi bảng đang mở
    [self _applyMode];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

#pragma mark - Mode / state

- (BOOL)_isFavorites { return _segment.selectedSegmentIndex == kTabFavorites; }

- (NSArray<MVFolder *> *)_folders { return [MVStore shared].folders; }

// Sidebar rows: "Tất cả", then groups (top-level folders) each followed by their
// sub-folders when expanded, then "+/-". Rebuilt by -_rebuildSidebarRows.
NSMutableSet<NSString *> *MVExpanded(void) {
    static NSMutableSet *s; static dispatch_once_t o;
    dispatch_once(&o, ^{ s = [NSMutableSet set]; });
    return s;
}

- (void)_rebuildSidebarRows {
    MVStore *store = [MVStore shared];
    NSMutableArray *rows = [NSMutableArray arrayWithObject:NSNull.null];
    // keep the selected sub-folder visible
    MVFolder *sel = [store folderWithID:gLastFolderID];
    if (sel.parentID) [MVExpanded() addObject:sel.parentID];
    MVFolder *kho = [self _khoFolder];
    if ([self _inKho] && !_sidebar.isEditing) {           // chế độ Kho hàng: chỉ hiện khu vực của kho
        rows = [NSMutableArray arrayWithObjects:kho, nil];
        [rows addObjectsFromArray:[store childrenOfFolder:kho]];
        [rows addObject:@"👤"];
        [rows addObject:@"+"];
        _sideRows = rows;
        return;
    }
    for (MVFolder *top in [store childrenOfFolder:nil]) {
        if (top == kho && !_sidebar.isEditing) continue;   // kho hàng có nút riêng trên thanh trên
        [rows addObject:top];
        if (_sidebar.isEditing || [MVExpanded() containsObject:top.uid])
            [rows addObjectsFromArray:[store childrenOfFolder:top]];
    }
    [rows addObject:@"+"];
    _sideRows = rows;
}

- (MVFolder *)_folderAtRow:(NSInteger)row {
    if (row < 0 || row >= (NSInteger)_sideRows.count) return nil;
    id o = _sideRows[row];
    return [o isKindOfClass:MVFolder.class] ? o : nil;
}
- (BOOL)_isActionRow:(NSInteger)row { return row == (NSInteger)_sideRows.count - 1; }
- (NSInteger)_selectedSidebarRow {
    MVFolder *f = [[MVStore shared] folderWithID:gLastFolderID];
    NSUInteger k = f ? [_sideRows indexOfObject:f] : NSNotFound;
    return k == NSNotFound ? 0 : (NSInteger)k;
}

- (void)_applyMode {
    BOOL fav = [self _isFavorites];
    gLastTab = _segment.selectedSegmentIndex;
    if ([self _selecting]) {
        _selectItems = _selectFolders = _sortItems = NO;
        [_selectedUIDs removeAllObjects];
        [self _showSelectBar:NO];
        [_list setEditing:NO animated:NO];
        _list.dragInteractionEnabled = YES;
        _sidebar.allowsMultipleSelectionDuringEditing = NO;
        _sidebar.dragInteractionEnabled = YES;
    }
    if (_sidebar.isEditing) [_sidebar setEditing:NO animated:NO];
    _sortMode = NO;
    [self.view endEditing:YES];
    [self _hideSearchKeyboard];
    _searchBar.text = @"";

    // ☰ button: filter menu in Lịch sử, show/hide folders in Yêu thích
    if (fav) {
        _menuButton.target = nil;
        _menuButton.action = nil;
        [self _setNavMenu:[self _favoritesMenu]];
    } else {
        _menuButton.target = nil;
        _menuButton.action = nil;
        [self _setNavMenu:[self _historyMenu]];
    }
    _searchMode = NO;
    [self _resetFilters];
    _cancelSearch.hidden = YES;
    _filterGrid.hidden = YES;
    _titleRow.hidden = !fav;
    if (gMVCompactUI) [self _compactSearchMode:NO];
    [self _updateFilterChips];
    _searchBar.placeholder = fav ? @"Tìm trong yêu thích" : @"Tìm trong lịch sử";
    [self _layoutSidebarAnimated:NO];
    [self _reload];
}

- (void)_layoutSidebarAnimated:(BOOL)animated {
    BOOL show = [self _isFavorites] && !gSidebarHidden && !_searchMode;   // đang tìm: ẩn cột thư mục cho rộng
    CGFloat w = gSidebarWidth;
    if (gMVCompactUI) {                 // gọn: cây thư mục rộng hết bảng, đè lên danh sách
        CGFloat vw = self.view.bounds.size.width > 0 ? self.view.bounds.size.width : UIScreen.mainScreen.bounds.size.width;
        w = MAX(160, vw - 12);
    }
    _sidebarWidth.active = NO;
    _sidebarWidth = [_sidebar.widthAnchor constraintEqualToConstant:(show ? w : 0)];
    _sidebarWidth.active = YES;
    _sidebar.hidden = !show;
    _resizeHandle.hidden = !show || gMVCompactUI;
    if (gMVCompactUI) [self _compactUpdateFolderButton];
    if (animated) [UIView animateWithDuration:0.25 animations:^{ [self.view layoutIfNeeded]; }];
}

- (void)_resize:(UIPanGestureRecognizer *)g {
    if (g.state == UIGestureRecognizerStateBegan) _resizeStart = gSidebarWidth;
    CGFloat w = MIN(MAX(_resizeStart + [g translationInView:self.view].x, kSidebarMin), kSidebarMax);
    gSidebarWidth = round(w);
    _sidebarWidth.constant = gSidebarWidth;
    if (g.state == UIGestureRecognizerStateEnded) {
        // Save so Settings and the next opening use the same width
        [[MVStore shared] setSharedPref:@"sidebarWidth" value:@(gSidebarWidth)];
    }
}

// Sort mode: tap a folder -> move it with buttons (works even when dragging is awkward)
- (void)_moveSheetFor:(MVFolder *)f fromView:(UIView *)source {
    MVStore *store = [MVStore shared];
    __weak typeof(self) ws = self;
    MVFolder *parent = [store folderWithID:f.parentID];
    NSMutableArray *siblings = [[store childrenOfFolder:parent] mutableCopy];
    NSUInteger k = [siblings indexOfObject:f];
    if (k == NSNotFound) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:f.name
        message:[NSString stringWithFormat:@"Vị trí %lu / %lu%@", (unsigned long)k + 1, (unsigned long)siblings.count,
                 parent ? [NSString stringWithFormat:@" trong %@", parent.name] : @""]
        preferredStyle:UIAlertControllerStyleActionSheet];
    void (^place)(NSInteger) = ^(NSInteger to) {
        NSMutableArray *list = [[store childrenOfFolder:[store folderWithID:f.parentID]] mutableCopy];
        [list removeObject:f];
        to = MIN(MAX(to, 0), (NSInteger)list.count);
        [list insertObject:f atIndex:to];
        [MVStore log:@"move sheet: %@ -> %ld", f.name, (long)to + 1];
        [store orderFolders:list];
        [[UIImpactFeedbackGenerator new] impactOccurred];
        __strong typeof(ws) s = ws;
        [s _rebuildSidebarRows];
        [s->_sidebar reloadData];
        // keep going: show the sheet again for the same folder
        NSUInteger row = [s->_sideRows indexOfObject:f];
        if (row != NSNotFound) {
            NSIndexPath *ip = [NSIndexPath indexPathForRow:row inSection:0];
            [s->_sidebar scrollToRowAtIndexPath:ip atScrollPosition:UITableViewScrollPositionMiddle animated:NO];
            dispatch_async(dispatch_get_main_queue(), ^{ [s _moveSheetFor:f fromView:[s->_sidebar cellForRowAtIndexPath:ip]]; });
        }
    };
    if (k > 0) {
        [a addAction:[UIAlertAction actionWithTitle:@"⬆︎ Lên 1 bậc" style:UIAlertActionStyleDefault handler:^(id _) { place((NSInteger)k - 1); }]];
        [a addAction:[UIAlertAction actionWithTitle:@"⏫ Lên đầu" style:UIAlertActionStyleDefault handler:^(id _) { place(0); }]];
    }
    if (k + 1 < siblings.count) {
        [a addAction:[UIAlertAction actionWithTitle:@"⬇︎ Xuống 1 bậc" style:UIAlertActionStyleDefault handler:^(id _) { place((NSInteger)k + 1); }]];
        [a addAction:[UIAlertAction actionWithTitle:@"⏬ Xuống cuối" style:UIAlertActionStyleDefault handler:^(id _) { place((NSInteger)siblings.count); }]];
    }
    // change group
    BOOL isGroup = [store childrenOfFolder:f].count > 0;
    if (!isGroup) {
        for (MVFolder *g in [store childrenOfFolder:nil]) {
            if (g == f || [g isEqual:parent]) continue;
            [a addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"📁 Chuyển vào %@", g.name] style:UIAlertActionStyleDefault handler:^(id _) {
                [store setParent:g forFolder:f];
                [MVExpanded() addObject:g.uid];
                __strong typeof(ws) s = ws;
                [s _rebuildSidebarRows]; [s->_sidebar reloadData];
            }]];
        }
        if (parent) {
            [a addAction:[UIAlertAction actionWithTitle:@"↖︎ Ra ngoài cùng" style:UIAlertActionStyleDefault handler:^(id _) {
                [store setParent:nil forFolder:f];
                __strong typeof(ws) s = ws;
                [s _rebuildSidebarRows]; [s->_sidebar reloadData];
            }]];
        }
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Xong" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = source ?: self.view;
    a.popoverPresentationController.sourceRect = (source ?: self.view).bounds;
    [self presentViewController:a animated:YES completion:nil];
}

// "Sắp xếp thư mục" on: every folder shows a ≡ handle, drag it up/down.
// Dropping it among a group's sub-folders puts it in that group; among the top folders takes it out.
- (void)_setSortMode:(BOOL)on {
    _sortMode = on;
    // ≡ handles use the classic reorder; drag & drop would take over the touch
    _sidebar.dragInteractionEnabled = !on;
    if (on && gSidebarHidden) { gSidebarHidden = NO; [self _layoutSidebarAnimated:YES]; }
    [_sidebar setEditing:on animated:YES];
    [self _rebuildSidebarRows];      // sub-folders of every group are shown while sorting
    [_sidebar reloadData];
    [self _setNavMenu:[self _favoritesMenu]];
}

- (void)_toggleSidebar {
    gSidebarHidden = !gSidebarHidden;
    [self _layoutSidebarAnimated:YES];
}

- (UIMenu *)_purgeMenu {
    __weak typeof(self) ws = self;
    // Xoá theo ngày: Lịch sử and Yêu thích, each "Tất cả" or older than 30–120 days
    UIMenu *(^purgeMenu)(BOOL) = ^UIMenu *(BOOL fav) {
        NSMutableArray *acts = [NSMutableArray array];
        for (NSNumber *d in @[@30, @45, @60, @90, @120]) {
            UIAction *a = [UIAction actionWithTitle:[NSString stringWithFormat:@"Cũ hơn %@ ngày", d] image:nil identifier:nil
                handler:^(id _) { [ws _confirmPurgeFavorites:fav days:d.integerValue]; }];
            a.attributes = UIMenuElementAttributesDestructive;
            [acts addObject:a];
        }
        UIAction *all = [UIAction actionWithTitle:(fav ? @"Xoá toàn bộ Yêu thích" : @"Xoá toàn bộ") image:nil identifier:nil
            handler:^(id _) { [ws _confirmPurgeFavorites:fav days:0]; }];
        all.attributes = UIMenuElementAttributesDestructive;
        [acts addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[all]]];
        UIMenu *m = [UIMenu menuWithTitle:(fav ? @"Xoá trong Yêu thích" : @"Xoá lịch sử")
                                    image:[UIImage systemImageNamed:(fav ? @"star.slash" : @"trash")]
                               identifier:nil options:UIMenuOptionsDestructive children:acts];
        return m;
    };
    return [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline
                        children:@[purgeMenu(NO), purgeMenu(YES)]];
}

- (UIAction *)_trashAction {
    __weak typeof(self) ws = self;
    NSUInteger n = [MVStore shared].trash.count;
    return [UIAction actionWithTitle:(n ? [NSString stringWithFormat:@"Thùng rác (%lu)", (unsigned long)n] : @"Thùng rác")
                               image:[UIImage systemImageNamed:@"trash.circle"] identifier:nil handler:^(id _) { [ws _showTrash]; }];
}

- (void)_showTrash {
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:[MVTrashController new]];
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    nav.topViewController.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(_dismissPresented)];
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)_dismissPresented { [self dismissViewControllerAnimated:YES completion:nil]; }

// ⚙︎ in the panel: the CopyHTPN settings without leaving for the Settings app
- (void)_showSettings {
    MVSettingsController *vc = [MVSettingsController new];
    __weak typeof(self) ws = self;
    vc.onChange = ^(NSString *key, id value) {
        typeof(self) s = ws;
        if (!s) return;
        if ([MVStore shared].isClient) [MVAppHost reapplySettings];   // SpringBoard reloads on its own
        if ([key isEqualToString:@"autoPaste"]) s.pasteOnSelect = [value boolValue];
        [s _reload];
    };
    vc.onNeedsReopen = ^{
        typeof(self) s = ws;
        [s dismissViewControllerAnimated:YES completion:^{ [s closePanel]; }];
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    vc.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(_settingsDone)];
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)_settingsDone {
    __weak typeof(self) ws = self;
    [self dismissViewControllerAnimated:YES completion:^{ [ws.view setNeedsLayout]; [ws _reload]; }];
}

// "Sao lưu / gửi thư mục này": one folder (+ sub-folders) with its items and photos
- (void)_shareFolder:(MVFolder *)f {
    MVStore *store = [MVStore shared];
    UIAlertController *wait = [UIAlertController alertControllerWithTitle:@"Đang đóng gói thư mục"
        message:f.name preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:wait animated:YES completion:nil];
    __weak typeof(self) ws = self;
    void (^share)(NSString *, NSString *) = ^(NSString *path, NSString *err) {
        [wait dismissViewControllerAnimated:YES completion:^{
            __strong typeof(ws) s = ws;
            if (!s) return;
            if (!path) {
                UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Không đóng gói được" message:err ?: @"Thử lại sau."
                                                                    preferredStyle:UIAlertControllerStyleAlert];
                [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
                [s presentViewController:a animated:YES completion:nil];
                return;
            }
            UIActivityViewController *sh = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];
            sh.popoverPresentationController.sourceView = s.view;
            sh.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(s.view.bounds), CGRectGetMidY(s.view.bounds), 1, 1);
            [s presentViewController:sh animated:YES completion:nil];
        }];
    };
    if (!store.isClient) {
        NSString *dir = [[MVStore dataDirectory] stringByAppendingPathComponent:@"Backups/ThuMuc"];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSString *err = nil;
            NSString *path = [MVBackup createFolderBackup:f.uid inDirectory:dir error:&err];
            dispatch_async(dispatch_get_main_queue(), ^{ share(path, err); });
        });
        return;
    }
    // in an app: SpringBoard writes the file next to the snapshot, we wait for it
    NSString *dir = [[MVStore clientRoot] stringByAppendingPathComponent:@"share"];
    NSDate *asked = [NSDate date];
    [store sendCommand:@{ @"op": @"folderBackup", @"folder": f.uid }];
    __block NSInteger tries = 0;
    __block void (^check)(void);
    __block __weak void (^weakCheck)(void);
    check = ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        for (NSString *name in [fm contentsOfDirectoryAtPath:dir error:nil]) {
            if (![name.pathExtension isEqualToString:@"copyhtpn"]) continue;
            NSString *p = [dir stringByAppendingPathComponent:name];
            NSDate *m = [fm attributesOfItemAtPath:p error:nil].fileModificationDate;
            if (m && [m timeIntervalSinceDate:asked] > -1) { share(p, nil); return; }
        }
        if (++tries > 240) { share(nil, @"SpringBoard chưa trả file (quá 60 giây)."); return; }
        void (^again)(void) = weakCheck;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (again) again(); });
    };
    weakCheck = check;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), check);
}

// ☰ in Yêu thích: show/hide folders + delete by date
- (UIMenu *)_favoritesMenu {
    __weak typeof(self) ws = self;
    UIAction *toggle = [UIAction actionWithTitle:@"Ẩn / hiện thư mục" image:[UIImage systemImageNamed:@"sidebar.left"]
                                      identifier:nil handler:^(id _) { [ws _toggleSidebar]; }];
    UIAction *sort = [UIAction actionWithTitle:@"Sắp xếp thư mục" image:[UIImage systemImageNamed:@"arrow.up.arrow.down"]
                                    identifier:nil handler:^(id _) { [ws _setSortMode:!self->_sortMode]; }];
    if (_sortMode) sort.state = UIMenuElementStateOn;
    UIAction *pickItems = [UIAction actionWithTitle:@"Chọn nhiều tin" image:[UIImage systemImageNamed:@"checkmark.circle"]
                                         identifier:nil handler:^(id _) { [ws _beginSelectItems:nil]; }];
    UIAction *sortItems = [UIAction actionWithTitle:@"Sắp xếp tin" image:[UIImage systemImageNamed:@"arrow.up.arrow.down.circle"]
                                         identifier:nil handler:^(id _) { __strong typeof(ws) s = ws; [s _setSortItems:!s->_sortItems]; }];
    if (_sortItems) sortItems.state = UIMenuElementStateOn;
    UIAction *pairs = [UIAction actionWithTitle:@"🔗 Ghép cặp tin + ảnh…" image:nil
                                     identifier:nil handler:^(id _) { [ws _showPairReport]; }];
    UIAction *pickFolders = [UIAction actionWithTitle:@"Chọn nhiều thư mục để xoá" image:[UIImage systemImageNamed:@"folder.badge.minus"]
                                           identifier:nil handler:^(id _) { [ws _beginSelectFolders]; }];
    return [UIMenu menuWithTitle:@"" children:@[[UIMenu menuWithTitle:@"" image:nil identifier:nil
                options:UIMenuOptionsDisplayInline children:@[toggle, sort, sortItems,
                    [UIAction actionWithTitle:@"⚡ Gộp tất cả ngay (báo chỗ lỗi)" image:nil identifier:nil handler:^(id _) { [ws _compactMergeAllNow]; }],
                    [UIAction actionWithTitle:@"✨ Làm sáng ảnh cả thư mục…" image:nil identifier:nil handler:^(id _) { __strong typeof(ws) s = ws; if (s) [MVPhotoEnhance presentForItems:s->_data from:s]; }],
                    [UIAction actionWithTitle:@"✨ Làm sáng ảnh tất cả Yêu thích…" image:nil identifier:nil handler:^(id _) { [MVPhotoEnhance presentAllFavoritesFrom:ws]; }],
                    [UIAction actionWithTitle:@"↩ Lấy lại ảnh gốc tất cả (đã làm sáng)…" image:nil identifier:nil handler:^(id _) { [MVPhotoEnhance confirmRestoreAllFrom:ws]; }],
                    [UIAction actionWithTitle:@"🧩 Tự gộp chữ + ảnh (xem trước)…" image:nil identifier:nil handler:^(id _) { [ws _compactAutoMerge]; }],
                    pairs,
                    [UIAction actionWithTitle:@"🗂 Tự xếp vào thư mục…" image:nil identifier:nil handler:^(id _) { [ws _showAutoSort]; }],
                    [UIAction actionWithTitle:@"👥 Sổ khách" image:nil identifier:nil handler:^(id _) { [ws _showKhach]; }],
                    [UIAction actionWithTitle:@"✅ Phê duyệt bài (thu phí)" image:nil identifier:nil handler:^(id _) { [ws _showDuyet]; }],
                    [UIAction actionWithTitle:@"📄 Soạn hợp đồng" image:nil identifier:nil handler:^(id _) { [MVHopDong presentForItem:nil from:ws]; }],
                    [UIAction actionWithTitle:@"📊 Thống kê & dung lượng" image:nil identifier:nil handler:^(id _) { [ws _showStats]; }]]],
                [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[pickItems, pickFolders]],
                [self _purgeMenu], [self _trashAction]]];
}

- (UIMenu *)_historyMenu {
    __weak typeof(self) ws = self;
    NSArray *titles = @[@"Tất cả", @"Văn bản", @"Hình ảnh", @"URL"];
    NSArray *icons  = @[@"tray.full", @"doc.text", @"photo", @"link"];
    NSMutableArray *filters = [NSMutableArray array];
    for (NSInteger k = 0; k < 4; k++) {
        UIAction *a = [UIAction actionWithTitle:titles[k] image:[UIImage systemImageNamed:icons[k]] identifier:nil
            handler:^(id _) {
                gHistoryKind = (MVFilterKind)k;
                __strong typeof(ws) s = ws;
                if (!s) return;
                [s _setNavMenu:[s _historyMenu]];
                [s _reload];
            }];
        if (gHistoryKind == k) a.state = UIMenuElementStateOn;
        [filters addObject:a];
    }
    UIMenu *filterMenu = [UIMenu menuWithTitle:@"Lọc" image:nil identifier:nil
                                       options:UIMenuOptionsDisplayInline children:filters];
    UIMenu *purge = [self _purgeMenu];
    UIAction *pickItems = [UIAction actionWithTitle:@"Chọn nhiều tin" image:[UIImage systemImageNamed:@"checkmark.circle"]
                                         identifier:nil handler:^(id _) { [ws _beginSelectItems:nil]; }];
    UIAction *sortItems = [UIAction actionWithTitle:@"Sắp xếp tin" image:[UIImage systemImageNamed:@"arrow.up.arrow.down.circle"]
                                         identifier:nil handler:^(id _) { __strong typeof(ws) s = ws; [s _setSortItems:!s->_sortItems]; }];
    if (_sortItems) sortItems.state = UIMenuElementStateOn;
    UIAction *delPhotos = [UIAction actionWithTitle:@"Xoá ảnh trong Lịch sử" image:[UIImage systemImageNamed:@"photo.badge.minus"]
                                         identifier:nil handler:^(id _) { [ws _confirmDeleteHistoryPhotos]; }];
    delPhotos.attributes = UIMenuElementAttributesDestructive;
    UIAction *autoSort = [UIAction actionWithTitle:@"🗂 Tự xếp vào thư mục…" image:nil identifier:nil handler:^(id _) { [ws _showAutoSort]; }];
    UIAction *gomKho = [UIAction actionWithTitle:@"📦 Auto gom tin có HH vào Kho hàng" image:nil identifier:nil handler:^(id _) { [ws _autoGomKho]; }];
    UIAction *khach = [UIAction actionWithTitle:@"👥 Sổ khách" image:nil identifier:nil handler:^(id _) { [ws _showKhach]; }];
    UIAction *duyet = [UIAction actionWithTitle:@"✅ Phê duyệt bài (thu phí)" image:nil identifier:nil handler:^(id _) { [ws _showDuyet]; }];
    UIAction *area = [UIAction actionWithTitle:@"🗺 Khu vực NC / Tên chung cư CC…" image:nil identifier:nil handler:^(id _) {
        __strong typeof(ws) s = ws; if (!s) return;
        MVScriptAreaController *vc = [MVScriptAreaController new];
        [s.navigationController pushViewController:vc animated:YES];
    }];
    UIAction *merge = [UIAction actionWithTitle:@"🧩 Tự gộp chữ + ảnh thành 1 tin…" image:nil identifier:nil handler:^(id _) { [ws _compactAutoMerge]; }];
    UIAction *mergeAll = [UIAction actionWithTitle:@"⚡ Gộp tất cả ngay (báo chỗ lỗi)" image:nil identifier:nil handler:^(id _) { [ws _compactMergeAllNow]; }];
    UIMenu *pick = [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[mergeAll, merge, khach, duyet, area, [UIAction actionWithTitle:@"📊 Thống kê & dung lượng" image:nil identifier:nil handler:^(id _) { [ws _showStats]; }], gomKho, autoSort, sortItems, pickItems, delPhotos]];
    return [UIMenu menuWithTitle:@"" children:@[filterMenu, pick, purge, [self _trashAction]]];
}

- (void)_storeChanged {
    if (_sidebar.isEditing) { [self _updateCounts]; [self _rebuildSidebarRows]; [self _reloadListOnly]; [_sidebar reloadData]; return; }
    [self _reload];
}

// Nhớ chỗ chọn cuối theo từng nơi (Lịch sử · Yêu thích từng thư mục · Kho): mở lại bảng / thư mục là cuộn tới đó
static NSString *gShownKey;
static NSString *MVPlaceKey(MVPanelController *pc, BOOL fav) {
    return fav ? [@"fav:" stringByAppendingString:gLastFolderID ?: @"all"] : @"hist";
}
static NSMutableDictionary *MVLastPicked(void) {
    static NSMutableDictionary *d;
    if (!d) {
        id v = [[NSUserDefaults standardUserDefaults] objectForKey:@"MVLastPicked"];
        d = [v isKindOfClass:NSDictionary.class] ? [v mutableCopy] : [NSMutableDictionary dictionary];
    }
    return d;
}
void MVRememberPicked(MVPanelController *pc, NSString *uid) {
    if (!uid.length || !pc) return;
    MVLastPicked()[MVPlaceKey(pc, [pc _isFavorites])] = uid;
    [[NSUserDefaults standardUserDefaults] setObject:MVLastPicked() forKey:@"MVLastPicked"];
}

- (void)_scrollToLastPickedIfNewPlace {
    NSString *key = MVPlaceKey(self, [self _isFavorites]);
    if ([key isEqualToString:gShownKey]) return;                // vẫn ở chỗ cũ: giữ nguyên vị trí cuộn
    gShownKey = key;
    if (_searchMode || _searchBar.text.length) return;
    if (![self _isFavorites]) {                                   // Lịch sử: mở là lên tin mới nhất
        dispatch_async(dispatch_get_main_queue(), ^{ [self _compactScrollTop:NO]; });
        return;
    }
    NSString *uid = MVLastPicked()[key];
    if (!uid) return;
    NSUInteger k = [_data indexOfObjectPassingTest:^BOOL(MVItem *i, NSUInteger idx, BOOL *stop) { return [i.uid isEqualToString:uid]; }];
    if (k == NSNotFound || (NSInteger)k >= [_list numberOfRowsInSection:0]) return;
    NSIndexPath *ip = [NSIndexPath indexPathForRow:k inSection:0];
    dispatch_async(dispatch_get_main_queue(), ^{
        if ((NSInteger)k < [self->_list numberOfRowsInSection:0])
            [self->_list scrollToRowAtIndexPath:ip atScrollPosition:UITableViewScrollPositionMiddle animated:NO];
    });
}

- (void)_reloadListOnly {
    MVStore *store = [MVStore shared];
    NSString *q = _searchBar.text;
    NSArray<MVItem *> *scope;
    NSDate *(^when)(MVItem *);
    if ([self _isFavorites]) {
        MVFolder *folder = [store folderWithID:gLastFolderID];
        if (!folder) gLastFolderID = nil;
        _folderTitle.text = [NSString stringWithFormat:@"   📁 %@ · %lu tin", folder.name ?: @"Tất cả",
                             (unsigned long)[store itemsWithFilter:(folder ? MVFilterFolder : MVFilterAll) folder:folder favoritesOnly:YES query:nil].count];
        MVFilterKind kind = folder ? MVFilterFolder : MVFilterAll;
        if (_searchMode && (_fAllFolders || _fFolderIDs.count)) kind = MVFilterAll;    // bộ lọc "Tất cả thư mục" / thư mục đã chọn
        // Yêu thích: ordered and numbered by when each item was put into its folder
        when = ^NSDate *(MVItem *i) { return i.favoritedAt ?: i.date; };
        scope = [store itemsWithFilter:kind folder:folder favoritesOnly:YES query:nil];
        _data = [[store itemsWithFilter:kind folder:folder favoritesOnly:YES query:q]
                 sortedArrayUsingComparator:^NSComparisonResult(MVItem *a, MVItem *b) { return MVCompareFavOrder(b, a); }];
    } else {
        // Lịch sử: numbered by copy time
        when = ^NSDate *(MVItem *i) { return i.date; };
        scope = [store itemsWithFilter:MVFilterAll folder:nil favoritesOnly:NO query:nil];
        _data = [store itemsWithFilter:gHistoryKind folder:nil favoritesOnly:NO query:q];
        if (gHideFavoritesInHistory) {
            // already saved into Yêu thích -> not shown in Lịch sử
            NSPredicate *notSaved = [NSPredicate predicateWithFormat:@"folderID == nil"];
            scope = [scope filteredArrayUsingPredicate:notSaved];
            _data = [_data filteredArrayUsingPredicate:notSaved];
        }
        if (gHideMergedInHistory) {
            // tin gộp (có cả chữ lẫn ảnh) không hiện ở Lịch sử: chỉ còn tin chữ / tin ảnh gốc
            NSPredicate *notMerged = [NSPredicate predicateWithBlock:^BOOL(MVItem *i, id b) { return i.unfavAt || i.type == MVItemTypeImage || i.imageCount == 0 || !i.text.length; }];   // vừa bỏ Thích: vẫn hiện
            scope = [scope filteredArrayUsingPredicate:notMerged];
            _data = [_data filteredArrayUsingPredicate:notMerged];
        }
    }

    // Kho hàng: chỉ tin chữ (ảnh xem trong chi tiết), tìm cả theo vài số cuối SĐT / tên đầu chủ.
    // Ngoài kho: tin kho không lẫn vào Tất cả / tìm kiếm thường.
    if ([self _isFavorites]) {
        NSSet *khoIDs = [self _khoIDs];
        if ([self _inKho]) {
            MVFolder *kf = [store folderWithID:gLastFolderID];
            NSArray *base = [store itemsWithFilter:MVFilterFolder folder:kf favoritesOnly:YES query:nil];
            [MVKho registerItems:base];
            NSMutableArray *keep = [NSMutableArray array];
            NSMutableDictionary *photos = [NSMutableDictionary dictionary];
            for (MVItem *i in [base sortedArrayUsingComparator:^NSComparisonResult(MVItem *a, MVItem *b) { return MVCompareFavOrder(b, a); }]) {
                if (i.type == MVItemTypeImage) continue;
                if (q.length && ![MVKho item:i matchesQuery:q]) continue;
                [keep addObject:i];
                photos[i.uid] = [self _khoPhotosFor:i];
            }
            _data = keep;
            _khoPhotos = photos;
            _list.dragInteractionEnabled = NO;
        } else if (khoIDs.count) {
            NSPredicate *notKho = [NSPredicate predicateWithBlock:^BOOL(MVItem *i, id b) { return !i.folderID || ![khoIDs containsObject:i.folderID]; }];
            _data = [_data filteredArrayUsingPredicate:notKho];
        }
    }
    // Bộ lọc tìm kiếm: thời gian, khu vực, giá, diện tích, số tầng
    if (_searchMode && [self _filtersActive]) {
        BOOL favF = [self _isFavorites];
        NSPredicate *ok = [NSPredicate predicateWithBlock:^BOOL(MVItem *i, id b) { return [self _passesFilters:i favorites:favF]; }];
        _data = [_data filteredArrayUsingPredicate:ok];
    }
    [self _refreshPairs];
    [self _pushPlaceNames];
    if ([self _isFavorites] && _pairOf.count && (q.length || (_searchMode && [self _filtersActive])))
        _data = [self _withPartners:_data scope:scope];
    if (_searchMode) {
        MVFolder *folder = [self _isFavorites] ? [store folderWithID:gLastFolderID] : nil;
        NSString *where = ![self _isFavorites] ? @"Lịch sử" : (_fFolderIDs.count ? [NSString stringWithFormat:@"%lu thư mục", (unsigned long)_fFolderIDs.count]
                                                     : (_fAllFolders || !folder ? @"tất cả thư mục" : [@"📁 " stringByAppendingString:folder.name]));
        _folderTitle.text = [NSString stringWithFormat:@"   🔍 %lu tin · %@", (unsigned long)_data.count, where];
    }

    // Locked folders: content stays hidden until opened with the PIN
    if (gLockPIN) {
        NSPredicate *visible = [NSPredicate predicateWithBlock:^BOOL(MVItem *i, id b) { return ![self _isHidden:i]; }];
        scope = [scope filteredArrayUsingPredicate:visible];
        _data = [_data filteredArrayUsingPredicate:visible];
    }

    // Sequence numbers over the whole tab/folder (not just search results):
    // the oldest gets 1, newer ones get bigger numbers.
    BOOL favTab = [self _isFavorites];
    NSArray *chrono = [scope sortedArrayUsingComparator:^NSComparisonResult(MVItem *a, MVItem *b) {
        if (favTab) return MVCompareFavOrder(a, b);                 // cùng thứ tự với danh sách
        NSComparisonResult r = [when(a) compare:when(b)];
        return r != NSOrderedSame ? r : [a.uid compare:b.uid];
    }];
    NSMutableDictionary *nums = [NSMutableDictionary dictionaryWithCapacity:chrono.count];
    [chrono enumerateObjectsUsingBlock:^(MVItem *i, NSUInteger idx, BOOL *stop) { nums[i.uid] = @(idx + 1); }];
    _numbers = nums;
    [_list reloadData];
    [self _scrollToLastPickedIfNewPlace];
    [self _restoreListSelection];
    [self _updateGatherBar];
    [self _updateTabButtons];
    if (gMVCompactUI) [self _refreshCompactHeader];
}

- (void)_updateCounts {
    NSArray *all = [MVStore shared].items;
    NSUInteger fav = 0;
    for (MVItem *i in all) if (i.isFavorite) fav++;
    NSUInteger historyCount = gHideFavoritesInHistory ? all.count - fav : all.count;
    [_segment setTitle:[NSString stringWithFormat:@"↺ Lịch sử (%lu)", (unsigned long)historyCount] forSegmentAtIndex:kTabHistory];
    [_segment setTitle:[NSString stringWithFormat:@"★ Yêu thích (%lu)", (unsigned long)fav] forSegmentAtIndex:kTabFavorites];
    [_segment sizeToFit];
    _favCount = fav;
}

- (void)_reload {
    [self _updateCounts];
    [self _rebuildSidebarRows];
    [self _reloadListOnly];
    [_sidebar reloadData];
}

#pragma mark - Ghép cặp tin chữ + ảnh (Yêu thích)

BOOL gAutoPair = YES;
BOOL gPairAll = YES;                   // ghép cặp ở mọi thư mục, hay chỉ các thư mục đã chọn
NSSet<NSString *> *gPairFolders;
+ (void)setAutoPair:(BOOL)on { gAutoPair = on; }
+ (void)setPairAllFolders:(BOOL)all picked:(NSArray<NSString *> *)ids {
    gPairAll = all;
    gPairFolders = [ids isKindOfClass:NSArray.class] ? [NSSet setWithArray:ids] : [NSSet set];
}

NSInteger gSearchKeyboard = 0;          // 0 = bàn phím máy, 1 = bàn phím CopyHTPN
+ (void)setSearchKeyboard:(NSInteger)k { gSearchKeyboard = k; }

// Bảng SpringBoard đè lên app không lấy được bàn phím iOS: khi bấm tìm, chuyển bảng vào trong app
// (app đang mở) với ô tìm kiếm đã bật — bàn phím iOS lên như bình thường.
BOOL (^gSearchHandoff)(NSInteger tab, NSString *folderID);
static BOOL gStartSearch = NO;
static BOOL gStartFilter = NO;
+ (void)setSearchHandoff:(BOOL (^)(NSInteger, NSString *))h { gSearchHandoff = [h copy]; }
static NSString *MVOTFold(NSString *s) {
    NSMutableString *m = [[s ?: @"" lowercaseString] mutableCopy];
    [m replaceOccurrencesOfString:@"đ" withString:@"d" options:0 range:NSMakeRange(0, m.length)];
    return [[m stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:nil] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
}
static NSString *gShareChat;
static CFAbsoluteTime gShareChatAt;
+ (void)requestShareToChat:(NSString *)chat { gShareChat = chat; gShareChatAt = CFAbsoluteTimeGetCurrent(); }
NSString *MVTakeShareChat(void) {   // MVPanelController+Table.m
    NSString *c = gShareChat;
    gShareChat = nil;
    return (c && CFAbsoluteTimeGetCurrent() - gShareChatAt < 120) ? c : nil;
}

+ (void)requestOpenTab:(NSInteger)tab folderName:(NSString *)name {
    gForceTab = tab; gForceFolder = name; gForceAt = CFAbsoluteTimeGetCurrent();
    [self _applyRequestedTab:tab folderName:name];
}

+ (void)requestOpenKhach { gOpenKhachAt = CFAbsoluteTimeGetCurrent(); }
+ (void)requestOpenDuyet { gOpenDuyetAt = CFAbsoluteTimeGetCurrent(); }

+ (void)_applyRequestedTab:(NSInteger)tab folderName:(NSString *)name {
    MVStore *st = [MVStore shared];
    MVFolder *kho = nil;
    for (MVFolder *f in st.folders) if (!f.parentID && [MVOTFold(f.name) containsString:@"kho hang"]) { kho = f; break; }
    if (tab == 2) {
        if (!kho) kho = [st addFolderNamed:@"KHO HÀNG"];
        gLastTab = kTabFavorites; gLastFolderID = kho.uid;
        return;
    }
    gLastTab = tab == 1 ? kTabFavorites : kTabHistory;
    if (tab != 1) return;
    MVFolder *pick = nil;
    if (name.length) {
        NSString *want = MVOTFold(name);
        for (MVFolder *f in st.folders) if ([MVOTFold(f.name) isEqualToString:want]) { pick = f; break; }
        if (!pick) for (MVFolder *f in st.folders) if ([MVOTFold(f.name) containsString:want]) { pick = f; break; }
    }
    if (pick) gLastFolderID = pick.uid;
    else if (kho && [gLastFolderID isEqualToString:kho.uid]) gLastFolderID = nil;   // Yêu thích: thoát chế độ Kho
}

- (void)_openTabNow {
    if (!self.view.window) return;
    _segment.selectedSegmentIndex = gLastTab;
    [_khoExpanded removeAllObjects];
    [self _applyMode];
    [self _updateTabButtons];
}

+ (void)requestFilterSheet { gStartFilter = YES; }

+ (void)requestStartSearchTab:(NSInteger)tab folder:(NSString *)fid {
    gStartSearch = YES;
    gLastTab = tab;
    gLastFolderID = [fid isKindOfClass:NSString.class] && fid.length ? fid : nil;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (gMVOpenT0 > 0) { [MVStore log:@"mở bảng: %.0f ms (%lu tin)", (CFAbsoluteTimeGetCurrent() - gMVOpenT0) * 1000, (unsigned long)_data.count]; gMVOpenT0 = 0; }
    gShownKey = nil;                                              // mỗi lần mở bảng: về chỗ chọn cuối
    [self _scrollToLastPickedIfNewPlace];
    if (gForceTab >= 0 && CFAbsoluteTimeGetCurrent() - gForceAt < 4) {   // mở bằng nút L.Sử / Thích / Kho: chắc chắn đúng tab
        NSInteger t = gForceTab; gForceTab = -1;
        [MVPanelController _applyRequestedTab:t folderName:gForceFolder];
        [self _openTabNow];
    }
    if (gOpenKhachAt > 0 && CFAbsoluteTimeGetCurrent() - gOpenKhachAt < 6) {   // icon màn hình chính: nhảy vào Sổ khách
        gOpenKhachAt = 0;
        if (![self.navigationController.topViewController isKindOfClass:MVKhachController.class])
            dispatch_async(dispatch_get_main_queue(), ^{ [self _showKhach]; });
    }
    if (gOpenDuyetAt > 0 && CFAbsoluteTimeGetCurrent() - gOpenDuyetAt < 6) {   // icon màn hình chính: nhảy vào Phê duyệt bài
        gOpenDuyetAt = 0;
        if (![self.navigationController.topViewController isKindOfClass:MVDuyetController.class])
            dispatch_async(dispatch_get_main_queue(), ^{ [self _showDuyet]; });
    }
    if (gStartFilter) {
        gStartFilter = NO;
        __weak typeof(self) wf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            typeof(self) s = wf;
            if (s && s.view.window) [s _showFilterSheet];
        });
    }
    if (gStartSearch) {
        gStartSearch = NO;
        static CFAbsoluteTime kbShownAt;   // bàn phím đã lên thật thì KHÔNG gọi lại (gọi lại = bàn phím tụt xuống rồi bật lên, nháy)
        static id kbObs;
        if (!kbObs) kbObs = [[NSNotificationCenter defaultCenter] addObserverForName:UIKeyboardDidShowNotification object:nil queue:NSOperationQueue.mainQueue
                                                                         usingBlock:^(__unused NSNotification *n) { kbShownAt = CFAbsoluteTimeGetCurrent(); }];
        CFAbsoluteTime started = CFAbsoluteTimeGetCurrent();
        [self _setSearchMode:YES];
        [_searchBar becomeFirstResponder];
        // mở từ icon chân bàn phím: bàn phím cũ vừa đóng nên ô tìm có con trỏ mà không có bàn phím → gọi lại sau khi xong hiệu ứng
        __weak typeof(self) ws = self;
        for (NSNumber *d in @[ @0.45, @1.0 ]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(d.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                typeof(self) ss = ws;
                if (!ss || !ss.view.window || !ss->_searchMode) return;
                if (kbShownAt >= started) return;                  // bàn phím đã hiện: thôi
                UITextField *tf = ss->_searchBar.searchTextField;
                [tf resignFirstResponder];
                [tf becomeFirstResponder];
                [tf reloadInputViews];
            });
        }
    }
}

- (void)_startSearchNow {
    if (!self.view.window) return;
    [self _setSearchMode:YES];
    [_searchBar becomeFirstResponder];
}

#pragma mark - Actions

- (void)_close { [self _closePasting:NO]; }
- (void)closePanel { [self _close]; }
@end
