#import "MVPanelController.h"
#import "MVBubbleWindow.h"
#import "MVStore.h"
#import "MVItemCell.h"
#import "MVCardCell.h"
#import "MVShared.h"
#import "MVTextPrompt.h"
#import "MVEditSession.h"
#import "MVSearchKeyboard.h"
#import "MVCardContainer.h"
#import <notify.h>
#import "MVScriptRunner.h"
#import "MVExtras.h"
#import "MVBackup.h"
#import "MVSettingsController.h"
#import "MVAppHost.h"
#import "MVKho.h"
#import "MVAutoSort.h"
#import "MVKhach.h"
#import "MVWatermark.h"
#import "MVStats.h"
#import "MVImageTrim.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

// Two tabs:
//  - Lịch sử:   full-width list of everything copied, filter menu on the ☰ button
//  - Yêu thích: folder sidebar ("Tất cả" + your folders + "+/-") and the items saved in folders
static const NSInteger kTabHistory = 0;
static const NSInteger kTabFavorites = 1;

// Remember where the user was between openings
static NSInteger    gLastTab = kTabHistory;
static NSString    *gLastFolderID = nil;
static NSInteger    gForceTab = -1;      // nút L.Sử / Thích / Kho vừa bấm: tab bắt buộc khi bảng hiện
static NSString    *gForceFolder;
static CFAbsoluteTime gForceAt;
static MVFilterKind gHistoryKind = MVFilterAll;
static BOOL         gSidebarHidden = NO;
static CGFloat      gSidebarWidth = 140;
static CGFloat      gSidebarRowHeight = 46;   // "Chiều cao dòng thư mục"
static BOOL         gHideFavoritesInHistory = YES; // items saved to a folder leave Lịch sử
static const CGFloat kSidebarMin = 90, kSidebarMax = 260;

@interface MVPanelController () <UITableViewDataSource, UITableViewDelegate, UISearchBarDelegate, UIDocumentPickerDelegate,
                                 UITableViewDragDelegate, UITableViewDropDelegate>
@end

// Folder row: the name gets all the width left of the count, aligned as set in Settings
// ("Căn chữ thư mục"), and is cut with … before it reaches the count.
static NSInteger gSidebarAlign = 0;   // 0 trái, 1 giữa, 2 phải


// ⭐ Thư mục hay dùng: ngôi sao thay chấm tròn, đứng đầu các danh sách chọn thư mục để lưu / gom
static NSMutableOrderedSet<NSString *> *gStars;
static NSMutableOrderedSet<NSString *> *MVStars(void) {
    if (!gStars) {
        id raw = nil;
        if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"])
            raw = CFBridgingRelease(CFPreferencesCopyAppValue(CFSTR("starFolders"), (__bridge CFStringRef)kMVPrefsDomain));
        else {
            NSString *p = [NSHomeDirectory() stringByAppendingPathComponent:@"tmp/" kMVClientDirName "/settings.plist"];
            raw = [NSDictionary dictionaryWithContentsOfFile:p][@"allPrefs"][@"starFolders"];
        }
        gStars = [NSMutableOrderedSet orderedSet];
        if ([raw isKindOfClass:NSArray.class]) for (id x in raw) if ([x isKindOfClass:NSString.class]) [gStars addObject:x];
    }
    return gStars;
}
static BOOL MVIsStar(MVFolder *f) { return f.uid && [MVStars() containsObject:f.uid]; }
static void MVToggleStar(MVFolder *f) {
    if (!f.uid) return;
    NSMutableOrderedSet *st = MVStars();
    if ([st containsObject:f.uid]) [st removeObject:f.uid]; else [st addObject:f.uid];
    [[MVStore shared] setSharedPref:@"starFolders" value:st.array];
}
static NSArray<MVFolder *> *MVStarFolders(void) {
    NSMutableArray *o = [NSMutableArray array];
    MVStore *st = [MVStore shared];
    for (NSString *u in MVStars()) { MVFolder *f = [st folderWithID:u]; if (f && ![st isFolderLocked:f]) [o addObject:f]; }
    return o;
}

@interface MVSidebarCell : UITableViewCell
@property (nonatomic, strong) UIView *dot;   // group colour, on top-level folders
@end
@implementation MVSidebarCell
- (UIView *)dot {
    if (!_dot) {
        _dot = [UIView new];
        _dot.layer.cornerRadius = 4;
        [self.contentView addSubview:_dot];
    }
    return _dot;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    UILabel *t = self.textLabel, *d = self.detailTextLabel;
    CGRect cb = self.contentView.bounds;
    CGFloat left = 8 + self.indentationLevel * self.indentationWidth;    // sát trái: nội dung bên phải rộng hơn
    if (_dot && !_dot.hidden) {
        _dot.frame = CGRectMake(left, round((cb.size.height - 8) / 2), 8, 8);
        left += 13;
    }
    CGFloat right = cb.size.width - 6;
    if (d.text.length) {
        [d sizeToFit];
        CGRect df = d.frame;
        df.origin.x = right - df.size.width;
        df.origin.y = round((cb.size.height - df.size.height) / 2);
        d.frame = df;
        right = df.origin.x - 6;
    }
    CGFloat h = t.font.lineHeight + 2;
    t.frame = CGRectMake(left, round((cb.size.height - h) / 2), MAX(0, right - left), h);
    t.lineBreakMode = NSLineBreakByTruncatingTail;
    t.textAlignment = gSidebarAlign == 1 ? NSTextAlignmentCenter : (gSidebarAlign == 2 ? NSTextAlignmentRight : NSTextAlignmentLeft);
}
@end

static NSString *MVFold(NSString *s);
static NSString *MVStripFolderPrefix(NSString *name);
// Chọn những thư mục được ghép cặp tự động
@interface MVPairFolderPicker : UITableViewController
@property (nonatomic) BOOL all;
@property (nonatomic, strong) NSMutableSet<NSString *> *picked;
@property (nonatomic, copy) void (^onDone)(BOOL all, NSSet<NSString *> *picked);
@end

@implementation MVPairFolderPicker {
    NSArray<MVFolder *> *_rows;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Thư mục ghép cặp";
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.navigationController.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    MVStore *store = [MVStore shared];
    NSMutableArray *rows = [NSMutableArray array];
    for (MVFolder *f in [store childrenOfFolder:nil]) {
        [rows addObject:f];
        [rows addObjectsFromArray:[store childrenOfFolder:f]];
    }
    _rows = rows;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(_done)];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(_cancel)];
}
- (void)_done { if (self.onDone) self.onDone(self.all, self.picked); [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)_cancel { [self dismissViewControllerAnimated:YES completion:nil]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return s == 0 ? 1 : (NSInteger)_rows.count; }
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return s == 0 ? @"Tắt \"Tất cả thư mục\" rồi tick những thư mục muốn ghép cặp chữ + ảnh. Chọn nhóm = chọn cả thư mục con." : nil;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"f"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"f"];
    if (ip.section == 0) {
        c.textLabel.text = @"🗂 Tất cả thư mục";
        c.textLabel.textColor = UIColor.labelColor;
        c.indentationLevel = 0;
        c.accessoryType = self.all ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        return c;
    }
    MVFolder *f = _rows[ip.row];
    BOOL child = f.parentID != nil;
    BOOL group = !child && [[MVStore shared] childrenOfFolder:f].count > 0;
    c.textLabel.text = [NSString stringWithFormat:@"%@📁 %@", group ? @"▾ " : @"", child ? MVStripFolderPrefix(f.name) : f.name];
    c.indentationLevel = child ? 2 : 0;
    BOOL on = self.all || [self.picked containsObject:f.uid];
    c.accessoryType = on ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    c.textLabel.textColor = self.all ? UIColor.tertiaryLabelColor : UIColor.labelColor;
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0) { self.all = !self.all; [tv reloadData]; return; }
    if (self.all) return;
    MVFolder *f = _rows[ip.row];
    BOOL on = ![self.picked containsObject:f.uid];
    NSMutableArray *ids = [NSMutableArray arrayWithObject:f.uid];
    for (MVFolder *ch in [[MVStore shared] childrenOfFolder:f]) [ids addObject:ch.uid];
    for (NSString *u in ids) { if (on) [self.picked addObject:u]; else [self.picked removeObject:u]; }
    [tv reloadData];
}
@end

@implementation MVPanelController {
    UISegmentedControl *_segment;
    UIBarButtonItem *_menuButton;
    UISearchBar *_searchBar;
    UILabel *_folderTitle;
    UITableView *_sidebar;
    UIView *_sideBG;                      // sidebar background; bottom-left follows the screen curve
    CAShapeLayer *_sideMask;
    UITableView *_list;
    NSLayoutConstraint *_sidebarWidth;
    NSArray<MVItem *> *_data;
    UIView *_resizeHandle;
    CGFloat _resizeStart;
    MVSearchKeyboard *_keyboard;          // in-panel search keyboard
    NSDictionary<NSString *, NSNumber *> *_numbers; // uid -> sequence number (older = smaller)
    MVItem *_pasteItem;
    NSArray<MVItem *> *_pasteMulti;       // dán nhiều tin đã tick
    NSString *_pasteText;                 // filled template to paste instead of the item text
    MVFolder *_newFolderParent;           // group the folder(s) being created go into
    MVFolder *_scriptFolder;              // folder waiting for a picked .js
    BOOL _sortMode;                       // "Sắp xếp thư mục": ≡ handles only, no delete buttons
    NSUInteger _favCount;
    NSArray *_sideRows;                   // sidebar model (see -_rebuildSidebarRows)                   // in-app: item to paste once the panel is closed
    NSLayoutConstraint *_listBottom;
    BOOL _selectItems;                    // "Chọn nhiều tin": checkboxes on the list
    BOOL _selectFolders;                  // "Chọn nhiều thư mục": checkboxes on the sidebar
    NSMutableSet<NSString *> *_selectedUIDs;
    UIView *_selectBar;                   // bottom bar: Chọn tất cả · Huỷ · Xoá (n)
    UIButton *_selAllButton, *_selDeleteButton, *_selCancelButton;
    BOOL _sortItems;                      // "Sắp xếp tin": ≡ handles on the list, tap = move sheet
    NSMutableArray<NSString *> *_gatherUIDs;   // ô tick cạnh cột giờ (Lịch sử), theo thứ tự tick
    UIView *_gatherBar;                   // nút nổi "📦 Gom (n) vào thư mục…" · ✕
    UIButton *_gatherButton;
    // bộ lọc tìm kiếm
    BOOL _searchMode;
    UIButton *_cancelSearch, *_clearAllBtn;
    UIStackView *_filterGrid, *_titleRow;
    NSMutableDictionary<NSString *, UIView *> *_fChipViews;
    NSMutableDictionary<NSString *, UIButton *> *_fLabelBtns, *_fXBtns;
    NSInteger _fDays;                     // -1 = tắt, 0 = hôm nay, n = n ngày
    BOOL _fAllFolders, _fPOn, _fAOn;
    double _fPMin, _fPMax, _fAMin, _fAMax;
    NSInteger _fFloors;
    NSMutableArray<NSString *> *_fPlaces;
    NSDictionary<NSString *, NSString *> *_pairOf;   // uid -> uid tin cùng cặp (chữ ↔ ảnh)
    NSSet<NSString *> *_issueUIDs;                  // tin ở chỗ lệch cặp (viền đỏ)
    id _kbObserver;
    NSArray<UIButton *> *_tabButtons;
    UIStackView *_tabBar;
    NSMutableSet<NSString *> *_khoExpanded;   // căn kho đang mở tin gốc (giữ lâu)
    NSDictionary<NSString *, NSArray *> *_khoPhotos;
    BOOL _kbShown;
}

+ (void)setHideFavoritesInHistory:(BOOL)hide { gHideFavoritesInHistory = hide; }

+ (void)setSidebarTextAlignment:(NSInteger)a { gSidebarAlign = MIN(MAX(a, 0), 2); }

static NSString *gLockPIN = nil;
+ (void)setLockPIN:(NSString *)pin {
    NSString *p = [pin isKindOfClass:NSString.class] ? pin : ([pin respondsToSelector:@selector(stringValue)] ? [(id)pin stringValue] : nil);
    p = [p stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    gLockPIN = p.length ? p : nil;
}
// folders unlocked with the PIN while the panel is open
static NSMutableSet<NSString *> *MVUnlocked(void) {
    static NSMutableSet *s; static dispatch_once_t o;
    dispatch_once(&o, ^{ s = [NSMutableSet set]; });
    return s;
}
// last values typed into template fields, offered next time
static NSMutableDictionary<NSString *, NSString *> *MVFieldMemory(void) {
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
static UIColor *MVHex(unsigned int h) { return [UIColor colorWithRed:((h >> 16) & 0xFF) / 255.0 green:((h >> 8) & 0xFF) / 255.0 blue:(h & 0xFF) / 255.0 alpha:1]; }
typedef struct { unsigned int bg, border, fg; } MVTint;
static const MVTint kTintBlue   = { 0x0B1E3A, 0x2F6FE0, 0x6AA3FF };
static const MVTint kTintYellow = { 0x2A1E05, 0xD39A1C, 0xF5C04A };
static const MVTint kTintTeal   = { 0x0F2E2A, 0x1D8F7E, 0x3FE0C5 };
static const MVTint kTintOrange = { 0x2B1606, 0xD9772A, 0xFFA45C };
static const MVTint kTintGold   = { 0x2A2305, 0xCFAE2A, 0xF3D257 };
static const MVTint kTintRed    = { 0x2A0B10, 0xC23A4E, 0xFF6B80 };
static const MVTint kTintChipOff = { 0x161618, 0x3A3A3E, 0xD0D0D4 };

static void MVStyleTile(UIButton *b, MVTint t, CGFloat radius) {
    b.backgroundColor = MVHex(t.bg);
    b.layer.borderColor = MVHex(t.border).CGColor;
    b.layer.borderWidth = 1.5;
    b.layer.cornerRadius = radius;
    b.layer.cornerCurve = kCACornerCurveContinuous;
    b.tintColor = MVHex(t.fg);
    [b setTitleColor:MVHex(t.fg) forState:UIControlStateNormal];
}

static UIButton *MVTileButton(NSString *symbol, NSString *title, MVTint t) {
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

- (void)viewDidLoad {
    [super viewDidLoad];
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
    NSArray *tabTitles = @[@"↺ Lịch sử", @"★ Yêu thích", @"📦 Kho"];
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
    tabBar.translatesAutoresizingMaskIntoConstraints = NO;
    _tabBar = tabBar;
    UILabel *navTitle = [UILabel new];
    navTitle.text = @"CopyHTPN";
    navTitle.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    navTitle.textColor = [UIColor colorWithWhite:0.85 alpha:1];
    self.navigationItem.titleView = navTitle;
    [self _updateTabButtons];

    UIButton *menuTile = MVTileButton(@"list.bullet", nil, kTintBlue);
    [menuTile.widthAnchor constraintEqualToConstant:36].active = YES;
    [menuTile.heightAnchor constraintEqualToConstant:34].active = YES;
    _menuButton = [[UIBarButtonItem alloc] initWithCustomView:menuTile];
    self.navigationItem.leftBarButtonItem = _menuButton;
    UIButton *doneTile = MVTileButton(nil, @"Xong", kTintTeal);
    doneTile.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 12);
    [doneTile.heightAnchor constraintEqualToConstant:34].active = YES;
    [doneTile addTarget:self action:@selector(_close) forControlEvents:UIControlEventTouchUpInside];
    UIButton *gearTile = MVTileButton(@"gearshape", nil, kTintYellow);
    [gearTile.widthAnchor constraintEqualToConstant:36].active = YES;
    [gearTile.heightAnchor constraintEqualToConstant:34].active = YES;
    [gearTile addTarget:self action:@selector(_showSettings) forControlEvents:UIControlEventTouchUpInside];
    UIBarButtonItem *done = [[UIBarButtonItem alloc] initWithCustomView:doneTile];
    UIBarButtonItem *gear = [[UIBarButtonItem alloc] initWithCustomView:gearTile];
    self.navigationItem.rightBarButtonItems = @[done, gear];   // first = rightmost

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
    [_searchBar.heightAnchor constraintEqualToConstant:42].active = YES;   // slimmer than the default 56

    // ô tìm kiếm dài hết phần danh sách, tên thư mục nằm ngay dưới
    _fDays = -1;
    _fPlaces = [NSMutableArray array];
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
    UIStackView *searchRow = [[UIStackView alloc] initWithArrangedSubviews:@[_searchBar, _cancelSearch]];
    searchRow.spacing = 0;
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
    _titleRow = [[UIStackView alloc] initWithArrangedSubviews:@[_folderTitle, _clearAllBtn]];
    _titleRow.alignment = UIStackViewAlignmentCenter;
    _titleRow.spacing = 6;
    _titleRow.layoutMarginsRelativeArrangement = YES;
    _titleRow.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(0, 0, 2, 8);
    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[searchRow, _filterGrid, _titleRow]];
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
    [self.view addSubview:_tabBar];
    [NSLayoutConstraint activateConstraints:@[
        [_tabBar.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:6],
        [_tabBar.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-6],
        [_tabBar.topAnchor constraintEqualToAnchor:g.topAnchor constant:4],
        [_tabBar.heightAnchor constraintEqualToConstant:34],
    ]];
    _sidebarWidth = [_sidebar.widthAnchor constraintEqualToConstant:0];
    [NSLayoutConstraint activateConstraints:@[
        [_sidebar.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:6],
        [_sidebar.topAnchor constraintEqualToAnchor:header.bottomAnchor constant:4],
        [_sidebar.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-6],
        _sidebarWidth,

        [header.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:6],   // ô tìm kiếm dài hết bảng
        [header.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-6],
        [header.topAnchor constraintEqualToAnchor:_tabBar.bottomAnchor constant:4],

        [_list.leadingAnchor constraintEqualToAnchor:_sidebar.trailingAnchor constant:2],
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

    [self _buildSelectBar];
    [self _buildGatherBar];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_storeChanged)
                                                 name:MVStoreDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_openTabNow)
                                                 name:@"MVOpenTabNow" object:nil];
    [self _applyMode];
}

#pragma mark - Gom (ô tick cạnh cột giờ)

- (void)_buildGatherBar {
    _gatherUIDs = [NSMutableArray array];
    _gatherBar = [UIView new];                             // nút ✕ tròn phía trên, 3 nút bằng nhau bên dưới
    _gatherBar.translatesAutoresizingMaskIntoConstraints = NO;
    _gatherBar.hidden = YES;
    _gatherButton = MVTileButton(@"square.stack.3d.up", @"Gom", kTintOrange);
    [_gatherButton addTarget:self action:@selector(_gatherTapped) forControlEvents:UIControlEventTouchUpInside];
    UIButton *share = MVTileButton(@"square.and.arrow.up", @"Chia sẻ", kTintBlue);
    [share addTarget:self action:@selector(_shareGatherTapped) forControlEvents:UIControlEventTouchUpInside];
    UIButton *paste = MVTileButton(@"doc.on.clipboard", @"Dán", kTintGold);
    [paste addTarget:self action:@selector(_pasteGatherTapped) forControlEvents:UIControlEventTouchUpInside];
    for (UIButton *b in @[_gatherButton, share, paste]) {   // nút gọn, nhỏ
        b.layer.cornerRadius = 9;
        b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
        [b setImage:[[b imageForState:UIControlStateNormal] imageWithConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
        b.titleEdgeInsets = UIEdgeInsetsMake(0, 4, 0, -4);
        b.titleLabel.adjustsFontSizeToFitWidth = YES;
        b.titleLabel.minimumScaleFactor = 0.7;
        b.contentEdgeInsets = UIEdgeInsetsMake(0, 6, 0, 10);
    }
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[_gatherButton, share, paste]];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    row.distribution = UIStackViewDistributionFillEqually;  // 3 nút rộng bằng nhau
    row.spacing = 8;
    UIButton *x = MVTileButton(@"xmark", nil, kTintRed);
    x.translatesAutoresizingMaskIntoConstraints = NO;
    x.layer.cornerRadius = 13;
    [x addTarget:self action:@selector(_clearGather) forControlEvents:UIControlEventTouchUpInside];
    [_gatherBar addSubview:row];
    [_gatherBar addSubview:x];
    [self.view addSubview:_gatherBar];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *gw = [_gatherBar.widthAnchor constraintEqualToConstant:300];   // gọn giữa bảng
    gw.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        gw,
        [_gatherBar.centerXAnchor constraintEqualToAnchor:g.centerXAnchor],
        [_gatherBar.leadingAnchor constraintGreaterThanOrEqualToAnchor:g.leadingAnchor constant:12],
        [_gatherBar.trailingAnchor constraintLessThanOrEqualToAnchor:g.trailingAnchor constant:-12],
        [_gatherBar.bottomAnchor constraintEqualToAnchor:_list.bottomAnchor constant:-10],
        [x.topAnchor constraintEqualToAnchor:_gatherBar.topAnchor],
        [x.centerXAnchor constraintEqualToAnchor:_gatherBar.centerXAnchor],
        [x.widthAnchor constraintEqualToConstant:26],
        [x.heightAnchor constraintEqualToConstant:26],
        [row.topAnchor constraintEqualToAnchor:x.bottomAnchor constant:6],                // ✕ tách hẳn lên trên
        [row.leadingAnchor constraintEqualToAnchor:_gatherBar.leadingAnchor],
        [row.trailingAnchor constraintEqualToAnchor:_gatherBar.trailingAnchor],
        [row.bottomAnchor constraintEqualToAnchor:_gatherBar.bottomAnchor],
        [row.heightAnchor constraintEqualToConstant:34],
    ]];
}

- (BOOL)_showsGatherChecks { return !_selectItems && !_sortItems && !_selectFolders; }

- (void)_updateGatherBar {
    BOOL show = _gatherUIDs.count > 0 && [self _showsGatherChecks];
    _gatherBar.hidden = !show;
    if (show) {
        [_gatherButton setTitle:[NSString stringWithFormat:@"Gom (%lu)", (unsigned long)_gatherUIDs.count] forState:UIControlStateNormal];
        [self.view bringSubviewToFront:_gatherBar];
        [self.view bringSubviewToFront:_gatherBar];
    }
}

- (void)_toggleGather:(MVItem *)i {
    // tick từng ô (cả khi tin nằm trong cặp chữ + ảnh); Gom / Dán vẫn xếp chữ trước ảnh
    if ([_gatherUIDs containsObject:i.uid]) [_gatherUIDs removeObject:i.uid]; else [_gatherUIDs addObject:i.uid];
    [[UISelectionFeedbackGenerator new] selectionChanged];
    for (NSIndexPath *ip in _list.indexPathsForVisibleRows) {        // cập nhật số thứ tự tick của các dòng đang thấy
        if (ip.row >= (NSInteger)_data.count) continue;
        id c = [_list cellForRowAtIndexPath:ip];
        if (![c isKindOfClass:MVItemCell.class] && ![c isKindOfClass:MVCardCell.class]) continue;
        NSUInteger k = [_gatherUIDs indexOfObject:_data[ip.row].uid];
        [c setCheckState:(k == NSNotFound ? 1 : 2) order:(k == NSNotFound ? 0 : (NSInteger)k + 1)];
    }
    [self _updateGatherBar];
}

- (void)_clearGather {
    [_gatherUIDs removeAllObjects];
    [self _updateGatherBar];
    [_list reloadData];
}

// Dán các tin đã tick vào ô đang gõ: chữ (nối lại) dán trước, rồi lần lượt từng tin ảnh
- (void)_pasteGatherTapped {
    NSArray<MVItem *> *ordered = [self _gatherOrdered];
    if (!ordered.count) return;
    _pasteMulti = ordered;
    [_gatherUIDs removeAllObjects];
    [self _updateGatherBar];
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    [self _closePasting:YES];
}

// Chia sẻ các tin đã tick: chữ (gộp) + mọi ảnh, theo thứ tự tick
- (void)_shareGatherTapped {
    MVStore *store = [MVStore shared];
    NSMutableArray<MVItem *> *items = [NSMutableArray array];
    for (NSString *uid in _gatherUIDs) { MVItem *i = [store itemWithUID:uid]; if (i) [items addObject:i]; }
    if (items.count) [self _shareItems:items fromView:_gatherBar];
}

// Thứ tự vào thư mục: mỗi tin chữ, ngay sau là (các) tin ảnh của nó.
// Ảnh tick trước khi có tin chữ nào thì đi theo tin chữ tick kế tiếp.
- (NSArray<MVItem *> *)_gatherOrdered {
    MVStore *store = [MVStore shared];
    NSMutableArray<NSMutableArray<MVItem *> *> *groups = [NSMutableArray array];
    NSMutableArray<MVItem *> *waiting = [NSMutableArray array];
    for (NSString *uid in _gatherUIDs) {
        MVItem *i = [store itemWithUID:uid];
        if (!i) continue;
        if (i.type == MVItemTypeImage) {
            if (groups.count) [groups.lastObject addObject:i]; else [waiting addObject:i];
        } else {
            NSMutableArray *g = [NSMutableArray arrayWithObject:i];
            [g addObjectsFromArray:waiting];
            [waiting removeAllObjects];
            [groups addObject:g];
        }
    }
    NSMutableArray<MVItem *> *ordered = [NSMutableArray array];
    for (NSArray *g in groups) [ordered addObjectsFromArray:g];
    [ordered addObjectsFromArray:waiting];                            // chỉ toàn ảnh
    return ordered;
}

- (void)_gatherTapped {
    NSArray<MVItem *> *ordered = [self _gatherOrdered];
    if (!ordered.count) { [self _clearGather]; return; }
    MVItem *firstText = nil;
    for (MVItem *i in ordered) if (i.type != MVItemTypeImage) { firstText = i; break; }
    [self _pickFolderForItems:ordered suggestFrom:(firstText ?: ordered.firstObject) fromView:_gatherBar];
}

#pragma mark - Chọn nhiều (tin / thư mục)

- (void)_buildSelectBar {
    _selectedUIDs = [NSMutableSet set];
    _selectBar = [UIView new];
    _selectBar.translatesAutoresizingMaskIntoConstraints = NO;
    _selectBar.backgroundColor = MVColorSidebar;
    _selectBar.layer.cornerRadius = 6;
    _selectBar.hidden = YES;
    UIButton *(^button)(NSString *, UIColor *, SEL) = ^UIButton *(NSString *title, UIColor *color, SEL action) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:title forState:UIControlStateNormal];
        [b setTitleColor:color forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        b.titleLabel.adjustsFontSizeToFitWidth = YES;
        [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
        return b;
    };
    _selAllButton = button(@"Chọn tất cả", UIColor.systemBlueColor, @selector(_selectAllTapped));
    UIButton *cancel = button(@"Huỷ", UIColor.secondaryLabelColor, @selector(_endSelection));
    _selCancelButton = cancel;
    _selDeleteButton = button(@"Xoá", UIColor.systemRedColor, @selector(_deleteSelectedTapped));
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[_selAllButton, cancel, _selDeleteButton]];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    row.distribution = UIStackViewDistributionFillEqually;
    [_selectBar addSubview:row];
    [self.view addSubview:_selectBar];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_selectBar.leadingAnchor constraintEqualToAnchor:_sidebar.leadingAnchor],
        [_selectBar.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-6],
        [_selectBar.bottomAnchor constraintEqualToAnchor:_list.bottomAnchor constant:-8],
        [_selectBar.heightAnchor constraintEqualToConstant:48],
        [row.leadingAnchor constraintEqualToAnchor:_selectBar.leadingAnchor constant:8],
        [row.trailingAnchor constraintEqualToAnchor:_selectBar.trailingAnchor constant:-8],
        [row.topAnchor constraintEqualToAnchor:_selectBar.topAnchor],
        [row.bottomAnchor constraintEqualToAnchor:_selectBar.bottomAnchor],
    ]];
}

- (BOOL)_selecting { return _selectItems || _selectFolders || _sortItems; }

#pragma mark - Sắp xếp tin (move items up / down)

- (void)_setSortItems:(BOOL)on {
    if (on && (_selectItems || _selectFolders)) [self _endSelection];
    if (on && _searchBar.text.length) { _searchBar.text = @""; }
    [self.view endEditing:YES];
    [self _hideSearchKeyboard];
    _sortItems = on;
    _list.allowsMultipleSelectionDuringEditing = NO;
    _list.dragInteractionEnabled = !on;          // ≡ handles use the classic reorder
    [_list setEditing:on animated:YES];
    _list.allowsSelectionDuringEditing = on;     // tap a row = move sheet
    [self _showSelectBar:on];
    [self _setNavMenu:([self _isFavorites] ? [self _favoritesMenu] : [self _historyMenu])];
    [self _reloadListOnly];
}

// Tap an item while sorting (or "Di chuyển…" in its menu): move it with buttons
- (void)_moveItemSheet:(MVItem *)item fromView:(UIView *)source {
    NSUInteger k = [_data indexOfObject:item];
    if (k == NSNotFound) return;
    __weak typeof(self) ws = self;
    NSInteger n = (NSInteger)_data.count;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:(item.title.length ? item.title : @"Di chuyển tin")
        message:[NSString stringWithFormat:@"Vị trí %lu / %ld", (unsigned long)k + 1, (long)n] preferredStyle:UIAlertControllerStyleActionSheet];
    void (^place)(NSInteger) = ^(NSInteger to) {
        __strong typeof(ws) s = ws;
        if (!s) return;
        [s _moveListItemFrom:(NSInteger)k to:to];
        [[UIImpactFeedbackGenerator new] impactOccurred];
        [s _reloadListOnly];
        NSUInteger row = [s->_data indexOfObject:item];
        if (row == NSNotFound) return;
        NSIndexPath *ip = [NSIndexPath indexPathForRow:row inSection:0];
        [s->_list scrollToRowAtIndexPath:ip atScrollPosition:UITableViewScrollPositionMiddle animated:NO];
        // keep going: the sheet comes back for the same item
        dispatch_async(dispatch_get_main_queue(), ^{ [s _moveItemSheet:item fromView:[s->_list cellForRowAtIndexPath:ip]]; });
    };
    NSInteger i = (NSInteger)k;
    if (i > 0) {
        [a addAction:[UIAlertAction actionWithTitle:@"⏫ Lên đầu" style:UIAlertActionStyleDefault handler:^(id _) { place(0); }]];
        if (i >= 5) [a addAction:[UIAlertAction actionWithTitle:@"⬆︎ Lên 5 bậc" style:UIAlertActionStyleDefault handler:^(id _) { place(i - 5); }]];
        [a addAction:[UIAlertAction actionWithTitle:@"⬆︎ Lên 1 bậc" style:UIAlertActionStyleDefault handler:^(id _) { place(i - 1); }]];
    }
    if (i + 1 < n) {
        [a addAction:[UIAlertAction actionWithTitle:@"⬇︎ Xuống 1 bậc" style:UIAlertActionStyleDefault handler:^(id _) { place(i + 1); }]];
        if (i + 5 < n) [a addAction:[UIAlertAction actionWithTitle:@"⬇︎ Xuống 5 bậc" style:UIAlertActionStyleDefault handler:^(id _) { place(i + 5); }]];
        [a addAction:[UIAlertAction actionWithTitle:@"⏬ Xuống cuối" style:UIAlertActionStyleDefault handler:^(id _) { place(n - 1); }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Xong" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = source ?: self.view;
    a.popoverPresentationController.sourceRect = (source ?: self.view).bounds;
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_showSelectBar:(BOOL)show {
    _selectBar.hidden = !show;
    _selAllButton.hidden = _selDeleteButton.hidden = _sortItems;
    [_selCancelButton setTitle:(_sortItems ? @"✓ Xong sắp xếp" : @"Huỷ") forState:UIControlStateNormal];
    [_selCancelButton setTitleColor:(_sortItems ? UIColor.systemBlueColor : UIColor.secondaryLabelColor) forState:UIControlStateNormal];
    UIEdgeInsets in = _list.contentInset;
    in.bottom = show ? 64 : 0;
    _list.contentInset = in;
    if (show) [self.view bringSubviewToFront:_selectBar];
}

- (void)_beginSelectItems:(MVItem *)first {
    if (_selectFolders) [self _endSelection];
    [self.view endEditing:YES];
    [self _hideSearchKeyboard];
    if (_sortItems) [self _setSortItems:NO];
    _selectItems = YES;
    _list.allowsMultipleSelectionDuringEditing = YES;
    [_selectedUIDs removeAllObjects];
    if (first.uid) [_selectedUIDs addObject:first.uid];
    _list.dragInteractionEnabled = NO;
    [_list setEditing:YES animated:YES];
    [self _showSelectBar:YES];
    [self _reloadListOnly];
}

- (void)_beginSelectFolders {
    if (_selectItems) [self _endSelection];
    if (_sortMode) [self _setSortMode:NO];
    if (gSidebarHidden) { gSidebarHidden = NO; [self _layoutSidebarAnimated:YES]; }
    _selectFolders = YES;
    [_selectedUIDs removeAllObjects];
    _sidebar.dragInteractionEnabled = NO;
    _sidebar.allowsMultipleSelectionDuringEditing = YES;
    [_sidebar setEditing:YES animated:YES];
    [self _showSelectBar:YES];
    [self _rebuildSidebarRows];       // every sub-folder is listed while choosing
    [_sidebar reloadData];
    [self _updateSelectBar];
}

- (void)_endSelection {
    if (_sortItems) { [self _setSortItems:NO]; return; }
    BOOL folders = _selectFolders;
    _selectItems = NO;
    _selectFolders = NO;
    [_selectedUIDs removeAllObjects];
    [self _showSelectBar:NO];
    if (_list.isEditing) [_list setEditing:NO animated:YES];
    _list.dragInteractionEnabled = YES;
    if (folders) {
        [_sidebar setEditing:NO animated:YES];
        _sidebar.allowsMultipleSelectionDuringEditing = NO;
        _sidebar.dragInteractionEnabled = YES;
    }
    [self _reload];
}

// rows on screen follow _selectedUIDs (reloadData forgets the table's own selection)
- (void)_restoreListSelection {
    if (!_selectItems) return;
    [_data enumerateObjectsUsingBlock:^(MVItem *i, NSUInteger k, BOOL *stop) {
        if ([self->_selectedUIDs containsObject:i.uid])
            [self->_list selectRowAtIndexPath:[NSIndexPath indexPathForRow:k inSection:0] animated:NO scrollPosition:UITableViewScrollPositionNone];
    }];
    [self _updateSelectBar];
}

- (NSArray<MVItem *> *)_selectedItems {
    NSMutableArray *out = [NSMutableArray array];
    for (MVItem *i in [MVStore shared].items) if ([_selectedUIDs containsObject:i.uid]) [out addObject:i];
    return out;
}

- (NSArray<MVFolder *> *)_selectedFolders {
    NSMutableArray *out = [NSMutableArray array];
    for (MVFolder *f in [MVStore shared].folders) if ([_selectedUIDs containsObject:f.uid]) [out addObject:f];
    return out;
}

- (void)_updateSelectBar {
    NSUInteger n = _selectFolders ? [self _selectedFolders].count : [self _selectedItems].count;
    [_selDeleteButton setTitle:(n ? [NSString stringWithFormat:@"Xoá (%lu)", (unsigned long)n] : @"Xoá") forState:UIControlStateNormal];
    _selDeleteButton.enabled = n > 0;
    NSUInteger total = 0;
    if (_selectFolders) total = [MVStore shared].folders.count;
    else for (MVItem *i in _data) if ([_selectedUIDs containsObject:i.uid]) total++;
    BOOL all = _selectFolders ? (n > 0 && n == total) : (_data.count > 0 && total == _data.count);
    [_selAllButton setTitle:(all ? @"Bỏ chọn" : @"Chọn tất cả") forState:UIControlStateNormal];
}

- (void)_selectAllTapped {
    if (_selectFolders) {
        NSArray *folders = [MVStore shared].folders;
        if ([self _selectedFolders].count == folders.count) [_selectedUIDs removeAllObjects];
        else for (MVFolder *f in folders) [_selectedUIDs addObject:f.uid];
        [_sidebar reloadData];
        [self _updateSelectBar];
        return;
    }
    // "Chọn tất cả" = everything shown now (current filter / folder / search)
    BOOL all = _data.count > 0;
    for (MVItem *i in _data) if (![_selectedUIDs containsObject:i.uid]) { all = NO; break; }
    if (all) for (MVItem *i in _data) [_selectedUIDs removeObject:i.uid];
    else for (MVItem *i in _data) [_selectedUIDs addObject:i.uid];
    [_list reloadData];
    [self _restoreListSelection];
}

- (void)_sidebarToggle:(MVFolder *)f selected:(BOOL)on {
    // a group takes its sub-folders along
    NSMutableArray *all = [NSMutableArray arrayWithObject:f];
    [all addObjectsFromArray:[[MVStore shared] childrenOfFolder:f]];
    for (MVFolder *x in all) { if (on) [_selectedUIDs addObject:x.uid]; else [_selectedUIDs removeObject:x.uid]; }
    if (!on && f.parentID) [_selectedUIDs removeObject:f.parentID];
    [_sidebar reloadData];
    [self _updateSelectBar];
}

- (void)_deleteSelectedTapped {
    if (_selectFolders) { [self _confirmDeleteFolders:[self _selectedFolders]]; return; }
    NSArray<MVItem *> *items = [self _selectedItems];
    if (!items.count) return;
    NSUInteger photos = 0;
    for (MVItem *i in items) if (i.type == MVItemTypeImage) photos++;
    __weak typeof(self) ws = self;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Xoá %lu tin?", (unsigned long)items.count]
        message:[NSString stringWithFormat:@"%@Có thể khôi phục trong Thùng rác (7 ngày).",
                 photos ? [NSString stringWithFormat:@"Trong đó có %lu tin ảnh. ", (unsigned long)photos] : @""]
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
        [[MVStore shared] deleteItems:items];
        [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
        [ws _endSelection];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_confirmDeleteFolders:(NSArray<MVFolder *> *)folders {
    if (!folders.count) return;
    for (MVFolder *f in folders) {
        if ([self _folderNeedsPIN:f]) {
            UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Thư mục đang khoá"
                message:[NSString stringWithFormat:@"Mở khoá \"%@\" trước khi xoá.", f.name] preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
            [self presentViewController:a animated:YES completion:nil];
            return;
        }
    }
    MVStore *store = [MVStore shared];
    NSInteger inside = 0;
    for (MVItem *i in store.items) for (MVFolder *f in folders) if ([i.folderID isEqualToString:f.uid]) { inside++; break; }
    __weak typeof(self) ws = self;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Xoá %lu thư mục?", (unsigned long)folders.count]
        message:[NSString stringWithFormat:@"Bên trong có %ld tin.", (long)inside] preferredStyle:UIAlertControllerStyleActionSheet];
    [a addAction:[UIAlertAction actionWithTitle:@"Chỉ xoá thư mục (tin về Lịch sử)" style:UIAlertActionStyleDefault handler:^(id _) {
        [store deleteFolders:folders deleteContent:NO];
        [ws _endSelection];
    }]];
    if (inside) {
        [a addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"Xoá cả thư mục và %ld tin", (long)inside]
                                              style:UIAlertActionStyleDestructive handler:^(id _) {
            [store deleteFolders:folders deleteContent:YES];
            [ws _endSelection];
        }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = _selDeleteButton;
    a.popoverPresentationController.sourceRect = _selDeleteButton.bounds;
    [self presentViewController:a animated:YES completion:nil];
}

// ☰ Lịch sử → "Xoá ảnh trong lịch sử": every photo item not pinned and not in Yêu thích
- (void)_confirmDeleteHistoryPhotos {
    NSMutableArray *photos = [NSMutableArray array];
    for (MVItem *i in [MVStore shared].items)
        if (i.type == MVItemTypeImage && !i.pinned && !i.isFavorite) [photos addObject:i];
    if (!photos.count) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Không có ảnh" message:@"Lịch sử không có ảnh nào (ngoài mục đã ghim / Yêu thích)."
                                                            preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Xoá %lu ảnh trong Lịch sử?", (unsigned long)photos.count]
        message:@"Ảnh đã ghim hoặc đã lưu vào Yêu thích được giữ lại. Có thể khôi phục trong Thùng rác (7 ngày)."
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
        [[MVStore shared] deleteItems:photos];
        [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)tableView:(UITableView *)tv didDeselectRowAtIndexPath:(NSIndexPath *)ip {
    if (tv == _list && _selectItems && ip.row < (NSInteger)_data.count) {
        [_selectedUIDs removeObject:_data[ip.row].uid];
        [self _updateSelectBar];
    } else if (tv == _sidebar && _selectFolders) {
        MVFolder *f = [self _folderAtRow:ip.row];
        if (f) [self _sidebarToggle:f selected:NO];
    }
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

#pragma mark - Mode / state

- (BOOL)_isFavorites { return _segment.selectedSegmentIndex == kTabFavorites; }

- (NSArray<MVFolder *> *)_folders { return [MVStore shared].folders; }

// Sidebar rows: "Tất cả", then groups (top-level folders) each followed by their
// sub-folders when expanded, then "+/-". Rebuilt by -_rebuildSidebarRows.
static NSMutableSet<NSString *> *MVExpanded(void) {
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
    [self _updateFilterChips];
    _searchBar.placeholder = fav ? @"Tìm trong yêu thích" : @"Tìm trong lịch sử";
    [self _layoutSidebarAnimated:NO];
    [self _reload];
}

- (void)_layoutSidebarAnimated:(BOOL)animated {
    BOOL show = [self _isFavorites] && !gSidebarHidden && !_searchMode;   // đang tìm: ẩn cột thư mục cho rộng
    _sidebarWidth.active = NO;
    _sidebarWidth = [_sidebar.widthAnchor constraintEqualToConstant:(show ? gSidebarWidth : 0)];
    _sidebarWidth.active = YES;
    _sidebar.hidden = !show;
    _resizeHandle.hidden = !show;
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
                options:UIMenuOptionsDisplayInline children:@[toggle, sort, sortItems, pairs,
                    [UIAction actionWithTitle:@"🗂 Tự xếp vào thư mục…" image:nil identifier:nil handler:^(id _) { [ws _showAutoSort]; }],
                    [UIAction actionWithTitle:@"👥 Sổ khách" image:nil identifier:nil handler:^(id _) { [ws _showKhach]; }],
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
    UIMenu *pick = [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[khach, [UIAction actionWithTitle:@"📊 Thống kê & dung lượng" image:nil identifier:nil handler:^(id _) { [ws _showStats]; }], gomKho, autoSort, sortItems, pickItems, delPhotos]];
    return [UIMenu menuWithTitle:@"" children:@[filterMenu, pick, purge, [self _trashAction]]];
}

- (void)_storeChanged {
    if (_sidebar.isEditing) { [self _updateCounts]; [self _rebuildSidebarRows]; [self _reloadListOnly]; [_sidebar reloadData]; return; }
    [self _reload];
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
        if (_searchMode && _fAllFolders) kind = MVFilterAll;    // bộ lọc "Tất cả thư mục"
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
        NSString *where = ![self _isFavorites] ? @"Lịch sử" : (_fAllFolders || !folder ? @"tất cả thư mục" : [@"📁 " stringByAppendingString:folder.name]);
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
    [self _restoreListSelection];
    [self _updateGatherBar];
    [self _updateTabButtons];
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

#pragma mark - Kho hàng (chế độ riêng)

- (void)_tabTapped:(UIButton *)b {
    NSInteger t = b.tag;
    BOOL wasKho = [self _inKho];
    if (t == 2) {
        MVFolder *k = [self _khoFolder] ?: [[MVStore shared] addFolderNamed:@"KHO HÀNG"];
        _segment.selectedSegmentIndex = kTabFavorites;
        gLastFolderID = k.uid;
    } else {
        _segment.selectedSegmentIndex = t == 0 ? kTabHistory : kTabFavorites;
        if (t == 1 && wasKho) gLastFolderID = nil;
    }
    [_khoExpanded removeAllObjects];
    _list.dragInteractionEnabled = YES;
    [self _applyMode];
    [self _updateTabButtons];
}

- (void)_updateTabButtons {
    NSInteger cur = [self _inKho] ? 2 : ([self _isFavorites] ? 1 : 0);
    MVTint tints[3] = { kTintBlue, kTintTeal, kTintGold };
    for (UIButton *b in _tabButtons) {
        BOOL on = b.tag == cur;
        MVStyleTile(b, on ? tints[b.tag] : kTintChipOff, 5);
        b.layer.borderWidth = on ? 1.5 : 1;
        b.alpha = on ? 1 : 0.8;
    }
}

- (NSUInteger)_photoCount:(NSArray<MVItem *> *)items {
    NSUInteger n = 0;
    for (MVItem *i in items) n += i.imageCount;
    return n;
}

- (MVFolder *)_khoFolder {
    for (MVFolder *f in [[MVStore shared] childrenOfFolder:nil]) {
        NSString *n = MVFold(f.name);
        if ([n containsString:@"kho hang"]) return f;
    }
    return nil;
}

- (NSSet<NSString *> *)_khoIDs {
    MVFolder *k = [self _khoFolder];
    if (!k) return [NSSet set];
    NSMutableSet *s = [NSMutableSet setWithObject:k.uid];
    for (MVFolder *c in [[MVStore shared] childrenOfFolder:k]) [s addObject:c.uid];
    return s;
}

- (BOOL)_inKho {
    if (![self _isFavorites] || !gLastFolderID) return NO;
    return [[self _khoIDs] containsObject:gLastFolderID];
}

// Ảnh của 1 căn: ảnh trong chính tin (cả bộ) + các tin ảnh nằm ngay sau nó trong thư mục
- (NSArray<MVItem *> *)_khoPhotosFor:(MVItem *)item {
    NSMutableArray *out = [NSMutableArray array];
    if (item.imageCount) [out addObject:item];
    NSMutableArray<MVItem *> *L = [NSMutableArray array];
    for (MVItem *i in [MVStore shared].items) if ([i.folderID isEqualToString:item.folderID]) [L addObject:i];
    [L sortUsingComparator:^NSComparisonResult(MVItem *a, MVItem *b) { return MVCompareFavOrder(a, b); }];
    NSUInteger k = [L indexOfObject:item];
    if (k == NSNotFound) return out;
    for (NSUInteger j = k + 1; j < L.count && L[j].type == MVItemTypeImage; j++) [out addObject:L[j]];
    return out;
}

- (void)_khoLongPress:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan || ![self _inKho]) return;
    NSIndexPath *ip = [_list indexPathForRowAtPoint:[g locationInView:_list]];
    if (!ip || ip.row >= (NSInteger)_data.count) return;
    NSString *uid = _data[ip.row].uid;
    if (!_khoExpanded) _khoExpanded = [NSMutableSet set];
    if ([_khoExpanded containsObject:uid]) [_khoExpanded removeObject:uid]; else [_khoExpanded addObject:uid];
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [_list reloadRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationAutomatic];
}

- (void)_showKhoOwners {
    MVKhoOwnersController *o = [[MVKhoOwnersController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    NSMutableArray *items = [NSMutableArray array];
    NSSet *ids = [self _khoIDs];
    for (MVItem *i in [MVStore shared].items) if (i.folderID && [ids containsObject:i.folderID] && i.type != MVItemTypeImage) [items addObject:i];
    o.khoItems = items;
    __weak typeof(self) ws = self;
    o.onShowItemsOfPhone = ^(NSString *phone) {
        __strong typeof(ws) s = ws; if (!s) return;
        gLastFolderID = [s _khoFolder].uid;
        if (!s->_searchMode) [s _setSearchMode:YES];
        [s _setQuery:phone.length > 6 ? [phone substringFromIndex:phone.length - 6] : phone];
    };
    [self.navigationController pushViewController:o animated:YES];
}

#pragma mark - Ghép cặp tin chữ + ảnh (Yêu thích)

static NSString *MVStripFolderPrefix(NSString *name);

static BOOL gAutoPair = YES;
static BOOL gPairAll = YES;                   // ghép cặp ở mọi thư mục, hay chỉ các thư mục đã chọn
static NSSet<NSString *> *gPairFolders;
+ (void)setAutoPair:(BOOL)on { gAutoPair = on; }
+ (void)setPairAllFolders:(BOOL)all picked:(NSArray<NSString *> *)ids {
    gPairAll = all;
    gPairFolders = [ids isKindOfClass:NSArray.class] ? [NSSet setWithArray:ids] : [NSSet set];
}

static NSInteger gSearchKeyboard = 0;          // 0 = bàn phím máy, 1 = bàn phím CopyHTPN
+ (void)setSearchKeyboard:(NSInteger)k { gSearchKeyboard = k; }

// Bảng SpringBoard đè lên app không lấy được bàn phím iOS: khi bấm tìm, chuyển bảng vào trong app
// (app đang mở) với ô tìm kiếm đã bật — bàn phím iOS lên như bình thường.
static BOOL (^gSearchHandoff)(NSInteger tab, NSString *folderID);
static BOOL gStartSearch = NO;
+ (void)setSearchHandoff:(BOOL (^)(NSInteger, NSString *))h { gSearchHandoff = [h copy]; }
static NSString *MVOTFold(NSString *s) {
    NSMutableString *m = [[s ?: @"" lowercaseString] mutableCopy];
    [m replaceOccurrencesOfString:@"đ" withString:@"d" options:0 range:NSMakeRange(0, m.length)];
    return [[m stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:nil] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
}
+ (void)requestOpenTab:(NSInteger)tab folderName:(NSString *)name {
    gForceTab = tab; gForceFolder = name; gForceAt = CFAbsoluteTimeGetCurrent();
    [self _applyRequestedTab:tab folderName:name];
}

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

+ (void)requestStartSearchTab:(NSInteger)tab folder:(NSString *)fid {
    gStartSearch = YES;
    gLastTab = tab;
    gLastFolderID = [fid isKindOfClass:NSString.class] && fid.length ? fid : nil;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (gForceTab >= 0 && CFAbsoluteTimeGetCurrent() - gForceAt < 4) {   // mở bằng nút L.Sử / Thích / Kho: chắc chắn đúng tab
        NSInteger t = gForceTab; gForceTab = -1;
        [MVPanelController _applyRequestedTab:t folderName:gForceFolder];
        [self _openTabNow];
    }
    if (gStartSearch) {
        gStartSearch = NO;
        [self _setSearchMode:YES];
        [_searchBar becomeFirstResponder];
    }
}

- (void)_pickPairFolders {
    MVPairFolderPicker *p = [[MVPairFolderPicker alloc] initWithStyle:UITableViewStyleInsetGrouped];
    p.all = gPairAll;
    p.picked = [NSMutableSet setWithSet:gPairFolders ?: [NSSet set]];
    __weak typeof(self) ws = self;
    p.onDone = ^(BOOL all, NSSet<NSString *> *picked) {
        gPairAll = all; gPairFolders = [picked copy];
        [[MVStore shared] setSharedPref:@"pairAllFolders" value:@(all)];
        [[MVStore shared] setSharedPref:@"pairFolders" value:picked.allObjects ?: @[]];
        [ws _reloadListOnly];
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:p];
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [self presentViewController:nav animated:YES completion:nil];
}

// Quét mọi thư mục (theo thứ tự trong thư mục, cũ → mới): chữ ngay trước ảnh = 1 cặp.
// Báo lệch: ảnh đứng đầu thư mục, 2 tin chữ liền nhau, 2 ảnh liền nhau.
- (void)_scanPairs:(NSMutableDictionary<NSString *, NSString *> *)pairs issues:(NSMutableArray<NSDictionary *> *)issues bad:(NSMutableSet<NSString *> *)bad {
    NSMutableDictionary<NSString *, NSMutableArray<MVItem *> *> *byFolder = [NSMutableDictionary dictionary];
    for (MVItem *i in [MVStore shared].items) {
        if (!i.folderID) continue;
        NSMutableArray *a = byFolder[i.folderID];
        if (!a) byFolder[i.folderID] = a = [NSMutableArray array];
        [a addObject:i];
    }
    NSArray *folderOrder = [MVStore shared].folders;
    NSSet *khoIDs = [self _khoIDs];
    for (MVFolder *f in folderOrder) {
        if (!gPairAll && ![gPairFolders containsObject:f.uid]) continue;   // thư mục không chọn ghép cặp
        if ([khoIDs containsObject:f.uid]) continue;                        // kho hàng: không ghép / báo lệch
        NSArray<MVItem *> *L = [byFolder[f.uid] sortedArrayUsingComparator:^NSComparisonResult(MVItem *a, MVItem *b) { return MVCompareFavOrder(a, b); }];
        NSInteger n = (NSInteger)L.count;
        if (!n) continue;
        // 't' chữ, 'i' ảnh, 'b' cả bộ (chữ có sẵn ảnh) — 'b' đứng riêng, không tính lệch
        char (^kind)(MVItem *) = ^char(MVItem *i) { return i.type == MVItemTypeImage ? 'i' : (i.isBundle ? 'b' : 't'); };
        for (NSInteger k = 0; k < n; ) {
            if (k + 1 < n && kind(L[k]) == 't' && kind(L[k + 1]) == 'i') {
                pairs[L[k].uid] = L[k + 1].uid; pairs[L[k + 1].uid] = L[k].uid;
                k += 2;
            } else k += 1;
        }
        void (^report)(NSInteger, NSInteger, NSString *) = ^(NSInteger a, NSInteger b, NSString *what) {
            NSString *desc = b > a ? [NSString stringWithFormat:@"tin %ld–%ld: %@", (long)a + 1, (long)b + 1, what]
                                   : [NSString stringWithFormat:@"tin %ld: %@", (long)a + 1, what];
            [issues addObject:@{ @"folder": f.uid, @"uid": L[a].uid, @"desc": desc }];
            [bad addObject:L[a].uid]; [bad addObject:L[b].uid];
        };
        if (kind(L[0]) == 'i') report(0, 0, @"ảnh đứng đầu, chưa có chữ");
        for (NSInteger k = 0; k + 1 < n; k++) {
            char a = kind(L[k]), b = kind(L[k + 1]);
            if (a == 't' && b == 't') report(k, k + 1, @"2 tin chữ liền nhau");
            else if (a == 'i' && b == 'i') report(k, k + 1, @"2 ảnh liền nhau");
        }
    }
}

- (void)_refreshPairs {
    if (![self _isFavorites] || !gAutoPair) { _pairOf = nil; _issueUIDs = nil; return; }
    NSMutableDictionary *p = [NSMutableDictionary dictionary];
    NSMutableSet *bad = [NSMutableSet set];
    [self _scanPairs:p issues:[NSMutableArray array] bad:bad];
    _pairOf = p; _issueUIDs = bad;
}

// Kết quả tìm / lọc: có chữ thì kéo theo ảnh của nó (và ngược lại), trong cùng phạm vi
- (NSArray<MVItem *> *)_withPartners:(NSArray<MVItem *> *)data scope:(NSArray<MVItem *> *)scope {
    if (!_pairOf.count) return data;
    NSMutableSet<NSString *> *inScope = [NSMutableSet setWithCapacity:scope.count];
    for (MVItem *i in scope) [inScope addObject:i.uid];
    NSMutableOrderedSet<MVItem *> *out = [NSMutableOrderedSet orderedSetWithArray:data];
    MVStore *store = [MVStore shared];
    for (MVItem *i in data) {
        NSString *pu = _pairOf[i.uid];
        if (!pu || ![inScope containsObject:pu]) continue;
        MVItem *p = [store itemWithUID:pu];
        if (p) [out addObject:p];
    }
    if (out.count == data.count) return data;
    return [out.array sortedArrayUsingComparator:^NSComparisonResult(MVItem *a, MVItem *b) { return MVCompareFavOrder(b, a); }];
}

// ---- Kiểu thẻ (Thẻ ngang / Gọn / Ảnh lớn): cặp chữ + ảnh gộp thành một thẻ ----
- (NSInteger)_cardStyle { return [self _inKho] ? 0 : [MVCardCell styleForFavorites:[self _isFavorites]]; }
// mục kia của cặp (nằm ngay cạnh, một chữ một ảnh), nil nếu không có
- (MVItem *)_cardPartnerAt:(NSInteger)row {
    NSInteger st = [self _pairStateAt:row];
    NSInteger k = st == 1 ? row + 1 : st == 2 ? row - 1 : -1;
    if (k < 0 || k >= (NSInteger)_data.count) return nil;
    MVItem *a = _data[row], *b = _data[k];
    if ((a.type == MVItemTypeImage) == (b.type == MVItemTypeImage)) return nil;
    return b;
}
- (BOOL)_cardHidesRow:(NSInteger)row {
    if (row >= (NSInteger)_data.count || ![self _cardStyle]) return NO;
    return _data[row].type == MVItemTypeImage && [self _cardPartnerAt:row] != nil;
}
- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    if (tv == _list && [self _cardHidesRow:ip.row]) return 0;
    return tv.rowHeight;
}

- (NSInteger)_pairStateAt:(NSInteger)row {
    MVItem *i = _data[row];
    NSString *pu = _pairOf[i.uid];
    if (pu) {
        if (row > 0 && [_data[row - 1].uid isEqualToString:pu]) return 2;
        if (row + 1 < (NSInteger)_data.count && [_data[row + 1].uid isEqualToString:pu]) return 1;
    }
    return [_issueUIDs containsObject:i.uid] ? 3 : 0;
}

// ▲▼: cặp đi cùng nhau, tin lẻ nhảy qua cả cặp (không tách cặp)
- (NSRange)_unitAt:(NSInteger)k {
    NSInteger s = [self _pairStateAt:k];
    if (s == 1) return NSMakeRange(k, 2);
    if (s == 2) return NSMakeRange(k - 1, 2);
    return NSMakeRange(k, 1);
}

- (NSInteger)_rowOfUID:(NSString *)uid {
    for (NSInteger r = 0; r < (NSInteger)_data.count; r++) if ([_data[r].uid isEqualToString:uid]) return r;
    return NSNotFound;
}

- (void)_moveUnitAt:(NSInteger)k dir:(NSInteger)dir {
    NSRange u = [self _unitAt:k];
    NSInteger count = (NSInteger)_data.count;
    if (dir < 0) {
        if (u.location == 0) return;
        NSRange v = [self _unitAt:(NSInteger)u.location - 1];
        NSString *lastU = _data[NSMaxRange(u) - 1].uid;
        NSMutableArray *vids = [NSMutableArray array];
        for (NSUInteger r = v.location; r < NSMaxRange(v); r++) [vids addObject:_data[r].uid];
        for (NSString *vid in vids.reverseObjectEnumerator) {          // đưa khối phía trên xuống dưới khối đang chuyển
            NSInteger from = [self _rowOfUID:vid], at = [self _rowOfUID:lastU];
            if (from == NSNotFound || at == NSNotFound) return;
            [self _moveListItemFrom:from to:at];
        }
    } else {
        if ((NSInteger)NSMaxRange(u) >= count) return;
        NSRange v = [self _unitAt:(NSInteger)NSMaxRange(u)];
        NSString *firstU = _data[u.location].uid;
        NSMutableArray *vids = [NSMutableArray array];
        for (NSUInteger r = v.location; r < NSMaxRange(v); r++) [vids addObject:_data[r].uid];
        for (NSString *vid in vids) {                                    // đưa khối phía dưới lên trên
            NSInteger from = [self _rowOfUID:vid], at = [self _rowOfUID:firstU];
            if (from == NSNotFound || at == NSNotFound) return;
            [self _moveListItemFrom:from to:at];
        }
    }
}


// Tin có hoa hồng (HH 50, 50%, HH 1/2, HH 3tr, HH100%, H1/4…) = tin kho hàng
static BOOL MVLooksLikeKho(NSString *text) {
    if (!text.length) return NO;
    static NSArray<NSRegularExpression *> *res;
    if (!res) {
        NSMutableArray *a = [NSMutableArray array];
        for (NSString *p in @[ @"(^|[^a-z0-9])hh\\s*[:\\-=]?\\s*\\d",                       // hh 50, hh2, hh 1/2, hh100%, hh 3tr
                               @"(^|[^a-z0-9])hoa\\s*hong\\s*[:\\-=]?\\s*\\d",              // hoa hồng 50%
                               @"(^|[^a-z0-9])h\\s*\\d+\\s*/\\s*\\d",                        // h1/4, h 1/3
                               @"(^|[^0-9])(50|100)\\s*%" ])                                // 50%, 100%
            [a addObject:[NSRegularExpression regularExpressionWithPattern:p options:NSRegularExpressionAnchorsMatchLines error:nil]];
        res = a;
    }
    NSString *f = MVFold(text);
    for (NSRegularExpression *re in res) if ([re firstMatchInString:f options:0 range:NSMakeRange(0, f.length)]) return YES;
    return NO;
}

- (void)_autoGomKho {
    MVStore *store = [MVStore shared];
    NSMutableArray<MVItem *> *hits = [NSMutableArray array];
    for (MVItem *i in store.items) {
        if (i.isFavorite || i.type == MVItemTypeImage) continue;
        if (MVLooksLikeKho(i.text)) [hits addObject:i];
    }
    if (!hits.count) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"📦 Auto gom Kho hàng" message:@"Không có tin nào trong Lịch sử có hoa hồng (HH 50, 50%, HH 1/2, HH 3tr, H1/4…)." preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    NSMutableString *msg = [NSMutableString stringWithFormat:@"Tìm thấy %lu tin có hoa hồng. Gom vào KHO HÀNG (kèm tin ảnh ngay sau)?\n", (unsigned long)hits.count];
    for (MVItem *i in [hits subarrayWithRange:NSMakeRange(0, MIN(hits.count, (NSUInteger)6))]) {
        NSString *t = [[i.text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] firstObject] ?: @"";
        if (t.length > 46) t = [[t substringToIndex:44] stringByAppendingString:@"…"];
        [msg appendFormat:@"\n• %@", t];
    }
    if (hits.count > 6) [msg appendFormat:@"\n… và %lu tin nữa", (unsigned long)(hits.count - 6)];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"📦 Auto gom Kho hàng" message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    __weak typeof(self) ws = self;
    [a addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"Gom %lu tin", (unsigned long)hits.count] style:UIAlertActionStyleDefault handler:^(id _) {
        __strong typeof(ws) s = ws; if (!s) return;
        MVFolder *kho = [s _khoFolder] ?: [store addFolderNamed:@"KHO HÀNG"];
        if (!kho) return;
        NSUInteger n = 0;
        for (MVItem *i in hits) if (!i.isFavorite) n += [MVAutoSort moveItem:i toFolder:kho].count;
        [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
        [s _reload];
        UIAlertController *ok = [UIAlertController alertControllerWithTitle:nil message:[NSString stringWithFormat:@"✅ Đã gom %lu tin vào %@", (unsigned long)n, kho.name] preferredStyle:UIAlertControllerStyleAlert];
        [s presentViewController:ok animated:YES completion:^{
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [ok dismissViewControllerAnimated:YES completion:nil]; });
        }];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_showStats {
    [self.navigationController pushViewController:[MVStatsController new] animated:YES];
}

- (void)_showKhach {
    [self.navigationController pushViewController:[MVKhachController new] animated:YES];
}

- (void)_showAutoSort {
    [self.navigationController pushViewController:[MVAutoSortController new] animated:YES];
}

- (void)_showPairReport {
    NSMutableArray<NSDictionary *> *issues = [NSMutableArray array];
    [self _scanPairs:[NSMutableDictionary dictionary] issues:issues bad:[NSMutableSet set]];
    MVStore *store = [MVStore shared];
    NSMutableOrderedSet *badFolders = [NSMutableOrderedSet orderedSet];
    for (NSDictionary *d in issues) [badFolders addObject:d[@"folder"]];
    NSString *scopeNote = gPairAll ? @"Áp dụng: tất cả thư mục" : [NSString stringWithFormat:@"Áp dụng: %lu thư mục đã chọn", (unsigned long)gPairFolders.count];
    NSString *msg = !gAutoPair ? @"Đang tắt. Bật lên để tin chữ và ảnh đi liền nhau thành cặp (tìm, tick, ▲▼ cả cặp)."
                  : issues.count ? [NSString stringWithFormat:@"⚠ %lu chỗ lệch ở %lu thư mục — chọn để tới chỗ cần sửa (dùng ▲▼ hoặc chuyển tin)", (unsigned long)issues.count, (unsigned long)badFolders.count]
                  : @"✓ Tất cả thư mục đã đúng cặp chữ – ảnh";
    if (gAutoPair) msg = [NSString stringWithFormat:@"%@\n%@", scopeNote, msg];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"🔗 Ghép cặp tin + ảnh" message:msg preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) ws = self;
    if (gAutoPair) {
        NSUInteger shown = 0;
        for (NSDictionary *d in issues) {
            if (++shown > 20) break;
            MVFolder *f = [store folderWithID:d[@"folder"]];
            NSString *t = [NSString stringWithFormat:@"📁 %@ · %@", MVStripFolderPrefix(f.name), d[@"desc"]];
            UIAlertAction *act = [UIAlertAction actionWithTitle:t style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
                [ws _goToFolder:f uid:d[@"uid"]];
            }];
            [act setValue:[NSNumber numberWithInteger:NSTextAlignmentLeft] forKey:@"titleTextAlignment"];
            [a addAction:act];
        }
    }
    if (gAutoPair) [a addAction:[UIAlertAction actionWithTitle:@"📁 Chọn thư mục được ghép cặp…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [ws _pickPairFolders]; }]];
    [a addAction:[UIAlertAction actionWithTitle:(gAutoPair ? @"Tắt ghép cặp tự động" : @"Bật ghép cặp tự động")
                                          style:(gAutoPair ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault) handler:^(UIAlertAction *x) {
        gAutoPair = !gAutoPair;
        [[MVStore shared] setSharedPref:@"autoPair" value:@(gAutoPair)];
        [ws _reloadListOnly];
        if (gAutoPair) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [ws _showPairReport]; });
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_goToFolder:(MVFolder *)f uid:(NSString *)uid {
    if (!f) return;
    __weak typeof(self) ws = self;
    void (^open)(void) = ^{
        __strong typeof(ws) s = ws; if (!s) return;
        if (s->_searchMode) [s _setSearchMode:NO];
        if (f.parentID) [MVExpanded() addObject:f.parentID];
        gLastFolderID = f.uid;
        [s _reload];
        NSInteger r = [s _rowOfUID:uid];
        if (r == NSNotFound) return;
        NSIndexPath *ip = [NSIndexPath indexPathForRow:r inSection:0];
        [s->_list scrollToRowAtIndexPath:ip atScrollPosition:UITableViewScrollPositionMiddle animated:YES];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UITableViewCell *c = [s->_list cellForRowAtIndexPath:ip];
            [c setHighlighted:YES animated:YES];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.9 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [c setHighlighted:NO animated:YES]; });
        });
    };
    if ([self _folderNeedsPIN:f]) [self _askPINFor:f then:open]; else open();
}

#pragma mark - Bộ lọc tìm kiếm (2 hàng, hiện khi bấm ô tìm kiếm)

static NSArray<NSString *> *MVFilterKeys(void) { return @[@"time", @"scope", @"place", @"price", @"area", @"floor"]; }
static NSMutableArray<NSString *> *gCustomPlaces;   // khu vực tự nhập (giữ đến khi SpringBoard khởi động lại)

static NSString *MVFold(NSString *s) {
    if (!s.length) return @"";
    s = [s stringByReplacingOccurrencesOfString:@"đ" withString:@"d"];
    s = [s stringByReplacingOccurrencesOfString:@"Đ" withString:@"d"];
    return [s stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch locale:nil];
}

static NSString *MVStripFolderPrefix(NSString *name) {
    static NSRegularExpression *pre;
    if (!pre) pre = [NSRegularExpression regularExpressionWithPattern:@"^\\s*[A-ZĐ]{1,4}\\s*-\\s+(?=\\S)" options:0 error:nil];
    NSString *cut = [pre stringByReplacingMatchesInString:name ?: @"" options:0 range:NSMakeRange(0, name.length) withTemplate:@""];
    return cut.length >= 2 ? cut : (name ?: @"");
}

static double MVNum(NSString *s) { return [[s stringByReplacingOccurrencesOfString:@"," withString:@"."] doubleValue]; }

// Đọc giá (triệu), diện tích (m²), số tầng trong chữ của tin; NAN / 0 = không thấy
static void MVParseListing(MVItem *i, double *price, double *area, NSInteger *floors) {
    static NSCache *cache;
    static NSRegularExpression *rePrice, *reArea, *reArea2, *reFloor;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSCache new];
        rePrice = [NSRegularExpression regularExpressionWithPattern:@"(\\d+(?:[.,]\\d+)?)\\s*(trieu|tr|ty|ti)(\\d)?(?![a-z0-9])" options:0 error:nil];
        reArea  = [NSRegularExpression regularExpressionWithPattern:@"(\\d+(?:[.,]\\d+)?)\\s*(?:m2|m²|m\\^2|met vuong)(?![a-z0-9])" options:0 error:nil];
        reArea2 = [NSRegularExpression regularExpressionWithPattern:@"(?:^|[^a-z])(?:dt|dien tich)\\s*[:=]?\\s*(\\d+(?:[.,]\\d+)?)" options:0 error:nil];
        reFloor = [NSRegularExpression regularExpressionWithPattern:@"(?:^|[^0-9.,])(\\d{1,2})\\s*(?:tang|t)(?![a-z0-9])" options:0 error:nil];
    });
    *price = NAN; *area = NAN; *floors = 0;
    if (i.type == MVItemTypeImage || !i.text.length) return;
    NSString *key = [NSString stringWithFormat:@"%@|%lu", i.uid, (unsigned long)i.text.hash];
    NSArray *hit = [cache objectForKey:key];
    if (!hit) {
        NSString *t = MVFold(i.text);
        NSRange all = NSMakeRange(0, t.length);
        double p = NAN, a = NAN; NSInteger f = 0;
        NSTextCheckingResult *m = [rePrice firstMatchInString:t options:0 range:all];
        if (m) {
            p = MVNum([t substringWithRange:[m rangeAtIndex:1]]);
            NSString *u = [t substringWithRange:[m rangeAtIndex:2]];
            if ([m rangeAtIndex:3].location != NSNotFound) p += [[t substringWithRange:[m rangeAtIndex:3]] doubleValue] / 10;   // "1tr5" = 1,5 triệu
            if ([u isEqualToString:@"ty"] || [u isEqualToString:@"ti"]) p *= 1000;
        }
        m = [reArea firstMatchInString:t options:0 range:all] ?: [reArea2 firstMatchInString:t options:0 range:all];
        if (m) a = MVNum([t substringWithRange:[m rangeAtIndex:1]]);
        m = [reFloor firstMatchInString:t options:0 range:all];
        if (m) f = [[t substringWithRange:[m rangeAtIndex:1]] integerValue];
        hit = @[@(p), @(a), @(f)];
        [cache setObject:hit forKey:key];
    }
    *price = [hit[0] doubleValue]; *area = [hit[1] doubleValue]; *floors = [hit[2] integerValue];
}

static NSString *MVFmt(double v) {
    return fabs(v - round(v)) < 0.01 ? [NSString stringWithFormat:@"%.0f", v] : [[NSString stringWithFormat:@"%.1f", v] stringByReplacingOccurrencesOfString:@"." withString:@","];
}

- (void)_pushPlaceNames {
    NSMutableOrderedSet<NSString *> *names = [NSMutableOrderedSet orderedSet];
    for (NSString *p in gCustomPlaces) [names addObject:p];
    for (MVFolder *f in [MVStore shared].folders) {
        NSString *n = MVStripFolderPrefix(f.name);
        if (n.length >= 3) [names addObject:n];
    }
    [MVItemCell setPlaceNames:names.array];
}

- (BOOL)_filterOn:(NSString *)k {
    if ([k isEqualToString:@"time"])  return _fDays >= 0;
    if ([k isEqualToString:@"scope"]) return _fAllFolders;
    if ([k isEqualToString:@"place"]) return _fPlaces.count > 0;
    if ([k isEqualToString:@"price"]) return _fPOn;
    if ([k isEqualToString:@"area"])  return _fAOn;
    return _fFloors > 0;
}

- (NSUInteger)_activeFilterCount {
    NSUInteger n = 0;
    for (NSString *k in MVFilterKeys()) if ([self _filterOn:k]) n++;
    return n;
}

- (BOOL)_filtersActive { return [self _activeFilterCount] > 0; }

- (void)_clearFilter:(NSString *)k {
    if ([k isEqualToString:@"time"])  _fDays = -1;
    if ([k isEqualToString:@"scope"]) _fAllFolders = NO;
    if ([k isEqualToString:@"place"]) [_fPlaces removeAllObjects];
    if ([k isEqualToString:@"price"]) _fPOn = NO;
    if ([k isEqualToString:@"area"])  _fAOn = NO;
    if ([k isEqualToString:@"floor"]) _fFloors = 0;
}

- (void)_resetFilters { for (NSString *k in MVFilterKeys()) [self _clearFilter:k]; }

- (NSString *)_filterLabel:(NSString *)k {
    BOOL on = [self _filterOn:k];
    if ([k isEqualToString:@"time"])
        return !on ? @"⏱ Thời gian" : (_fDays == 0 ? @"⏱ Hôm nay" : [NSString stringWithFormat:@"⏱ %ld ngày", (long)_fDays]);
    if ([k isEqualToString:@"scope"]) return on ? @"📁 Tất cả" : @"📁 Thư mục này";
    if ([k isEqualToString:@"place"]) {
        if (!on) return @"📍 Khu vực";
        return _fPlaces.count == 1 ? [@"📍 " stringByAppendingString:_fPlaces[0]]
                                   : [NSString stringWithFormat:@"📍 %@ +%lu", _fPlaces[0], (unsigned long)_fPlaces.count - 1];
    }
    if ([k isEqualToString:@"price"]) {
        if (!on) return @"💰 Giá";
        if (_fPMax >= 1e8) return [NSString stringWithFormat:@"💰 > %@tr", MVFmt(_fPMin)];
        if (_fPMin <= 0) return [NSString stringWithFormat:@"💰 < %@tr", MVFmt(_fPMax)];
        return [NSString stringWithFormat:@"💰 %@–%@tr", MVFmt(_fPMin), MVFmt(_fPMax)];
    }
    if ([k isEqualToString:@"area"]) {
        if (!on) return @"📐 Diện tích";
        if (_fAMax >= 1e8) return [NSString stringWithFormat:@"📐 ≥ %@m²", MVFmt(_fAMin)];
        return [NSString stringWithFormat:@"📐 %@–%@m²", MVFmt(_fAMin), MVFmt(_fAMax)];
    }
    return on ? [NSString stringWithFormat:@"🏢 ≥ %ld tầng", (long)_fFloors] : @"🏢 Số tầng";
}

- (void)_filterChanged {
    [self _updateFilterChips];
    [self _reloadListOnly];
}

- (UIAction *)_opt:(NSString *)title on:(BOOL)on handler:(void (^)(void))h {
    __weak typeof(self) ws = self;
    UIAction *a = [UIAction actionWithTitle:title image:nil identifier:nil handler:^(UIAction *x) { h(); [ws _filterChanged]; }];
    a.state = on ? UIMenuElementStateOn : UIMenuElementStateOff;
    return a;
}

- (void)_askRange:(NSString *)title unit:(NSString *)unit done:(void (^)(double lo, double hi))done {
    [MVTextPrompt showWithTitle:title message:[NSString stringWithFormat:@"Để trống một ô = không giới hạn (%@)", unit]
                         fields:@[@"Từ", @"Đến"] values:@[@"", @""] secure:NO okButton:@"Lọc"
                     hideWindow:self.view.window completion:^(NSInteger button, NSArray<NSString *> *texts) {
        if (button != 0 || texts.count < 2) return;
        NSString *a = [texts[0] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        NSString *b = [texts[1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (!a.length && !b.length) return;
        double lo = a.length ? MVNum(a) : 0, hi = b.length ? MVNum(b) : 1e9;
        if (hi < lo) { double t = lo; lo = hi; hi = t; }
        dispatch_async(dispatch_get_main_queue(), ^{ done(lo, hi); });
    }];
}

- (UIMenu *)_filterMenu:(NSString *)k {
    __weak typeof(self) ws = self;
    NSMutableArray *els = [NSMutableArray array];
    if ([k isEqualToString:@"time"]) {
        NSArray *d = @[@0, @3, @7, @30];
        for (NSNumber *n in d) {
            NSInteger v = n.integerValue;
            [els addObject:[self _opt:(v == 0 ? @"Hôm nay" : [NSString stringWithFormat:@"%ld ngày gần đây", (long)v]) on:_fDays == v handler:^{
                __strong typeof(ws) s = ws; if (s) s->_fDays = s->_fDays == v ? -1 : v; }]];
        }
        return [UIMenu menuWithTitle:@"Thời gian lưu tin" children:els];
    }
    if ([k isEqualToString:@"scope"]) {
        [els addObject:[self _opt:@"Thư mục đang mở" on:!_fAllFolders handler:^{ __strong typeof(ws) s = ws; if (s) s->_fAllFolders = NO; }]];
        [els addObject:[self _opt:@"Tất cả thư mục" on:_fAllFolders handler:^{ __strong typeof(ws) s = ws; if (s) s->_fAllFolders = YES; }]];
        return [UIMenu menuWithTitle:@"Tìm trong" children:els];
    }
    if ([k isEqualToString:@"place"]) {
        NSMutableOrderedSet<NSString *> *names = [NSMutableOrderedSet orderedSet];
        for (NSString *p in gCustomPlaces) [names addObject:p];
        for (MVFolder *f in [MVStore shared].folders) {
            if ([[MVStore shared] childrenOfFolder:f].count) continue;   // nhóm: chỉ lấy thư mục con
            NSString *n = MVStripFolderPrefix(f.name);
            if (n.length) [names addObject:n];
        }
        for (NSString *p in _fPlaces) [names addObject:p];
        NSMutableArray *places = [NSMutableArray array];
        for (NSString *n in names) {
            [places addObject:[self _opt:n on:[_fPlaces containsObject:n] handler:^{
                __strong typeof(ws) s = ws; if (!s) return;
                if ([s->_fPlaces containsObject:n]) [s->_fPlaces removeObject:n]; else [s->_fPlaces addObject:n];
            }]];
        }
        UIAction *type = [UIAction actionWithTitle:@"Nhập tên phố / khu vực…" image:[UIImage systemImageNamed:@"keyboard"] identifier:nil handler:^(UIAction *x) {
            [MVTextPrompt showWithTitle:@"Lọc theo khu vực" message:@"VD: Chiến Thắng, Văn Quán (không cần dấu)" placeholder:@"Tên phố / khu vực"
                                   text:nil okButton:@"Lọc" otherButton:nil hideWindow:ws.view.window completion:^(NSInteger button, NSString *text) {
                NSString *t = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                if (button != 0 || !t.length) return;
                dispatch_async(dispatch_get_main_queue(), ^{
                    __strong typeof(ws) s = ws; if (!s) return;
                    if (!gCustomPlaces) gCustomPlaces = [NSMutableArray array];
                    if (![gCustomPlaces containsObject:t]) [gCustomPlaces insertObject:t atIndex:0];
                    if (![s->_fPlaces containsObject:t]) [s->_fPlaces addObject:t];
                    [s _filterChanged];
                });
            }];
        }];
        UIMenu *list = [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:places];
        return [UIMenu menuWithTitle:@"Khu vực (chọn nhiều — tìm trong nội dung và tên thư mục)" children:@[[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[type]], list]];
    }
    if ([k isEqualToString:@"price"]) {
        double r[][2] = {{0, 10}, {10, 20}, {20, 30}, {30, 50}, {50, 1e9}};
        NSArray *t = @[@"Dưới 10 triệu", @"10 – 20 triệu", @"20 – 30 triệu", @"30 – 50 triệu", @"Trên 50 triệu"];
        for (int j = 0; j < 5; j++) {
            double lo = r[j][0], hi = r[j][1];
            BOOL on = _fPOn && _fPMin == lo && _fPMax == hi;
            [els addObject:[self _opt:t[j] on:on handler:^{
                __strong typeof(ws) s = ws; if (!s) return;
                if (on) s->_fPOn = NO; else { s->_fPOn = YES; s->_fPMin = lo; s->_fPMax = hi; }
            }]];
        }
        [els addObject:[UIAction actionWithTitle:@"Tự nhập khoảng giá…" image:[UIImage systemImageNamed:@"keyboard"] identifier:nil handler:^(UIAction *x) {
            [ws _askRange:@"Giá (triệu)" unit:@"triệu; 1 tỷ = 1000" done:^(double lo, double hi) {
                __strong typeof(ws) s = ws; if (!s) return;
                s->_fPOn = YES; s->_fPMin = lo; s->_fPMax = hi; [s _filterChanged];
            }];
        }]];
        return [UIMenu menuWithTitle:@"Giá — đọc \"15tr\", \"15 triệu\", \"3,5 tỷ\"" children:els];
    }
    if ([k isEqualToString:@"area"]) {
        for (NSNumber *n in @[@30, @40, @50, @80, @100]) {
            double v = n.doubleValue;
            BOOL on = _fAOn && _fAMin == v && _fAMax >= 1e8;
            [els addObject:[self _opt:[NSString stringWithFormat:@"Từ %.0f m²", v] on:on handler:^{
                __strong typeof(ws) s = ws; if (!s) return;
                if (on) s->_fAOn = NO; else { s->_fAOn = YES; s->_fAMin = v; s->_fAMax = 1e9; }
            }]];
        }
        [els addObject:[UIAction actionWithTitle:@"Tự nhập khoảng m²…" image:[UIImage systemImageNamed:@"keyboard"] identifier:nil handler:^(UIAction *x) {
            [ws _askRange:@"Diện tích (m²)" unit:@"m²" done:^(double lo, double hi) {
                __strong typeof(ws) s = ws; if (!s) return;
                s->_fAOn = YES; s->_fAMin = lo; s->_fAMax = hi; [s _filterChanged];
            }];
        }]];
        return [UIMenu menuWithTitle:@"Diện tích — đọc \"45m2\", \"65m²\", \"DT 50\"" children:els];
    }
    for (NSInteger v = 2; v <= 7; v++) {
        [els addObject:[self _opt:[NSString stringWithFormat:@"Từ %ld tầng", (long)v] on:_fFloors == v handler:^{
            __strong typeof(ws) s = ws; if (s) s->_fFloors = s->_fFloors == v ? 0 : v;
        }]];
    }
    return [UIMenu menuWithTitle:@"Số tầng — đọc \"5 tầng\", \"4T\"" children:els];
}

- (UIStackView *)_buildFilterGrid {
    _fLabelBtns = [NSMutableDictionary dictionary];
    _fXBtns = [NSMutableDictionary dictionary];
    _fChipViews = [NSMutableDictionary dictionary];
    NSMutableArray *rows = [NSMutableArray array];
    NSArray *keys = MVFilterKeys();
    for (int r = 0; r < 2; r++) {
        NSMutableArray *chips = [NSMutableArray array];
        for (int c = 0; c < 3; c++) {
            NSString *k = keys[r * 3 + c];
            UIView *box = [UIView new];
            box.layer.cornerRadius = 3;
            box.layer.borderWidth = 1.2;
            box.clipsToBounds = YES;
            UIButton *lb = [UIButton buttonWithType:UIButtonTypeSystem];
            lb.titleLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
            lb.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
            lb.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
            lb.contentEdgeInsets = UIEdgeInsetsMake(0, 6, 0, 2);
            lb.showsMenuAsPrimaryAction = YES;
            UIButton *x = [UIButton buttonWithType:UIButtonTypeSystem];
            [x setTitle:@"✕" forState:UIControlStateNormal];
            x.titleLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightBold];
            __weak typeof(self) ws = self;
            [x addAction:[UIAction actionWithHandler:^(UIAction *a) { [ws _clearFilter:k]; [ws _filterChanged]; }] forControlEvents:UIControlEventTouchUpInside];
            UIView *sep = [UIView new];
            sep.backgroundColor = [MVHex(kTintTeal.border) colorWithAlphaComponent:0.6];
            UIStackView *h = [[UIStackView alloc] initWithArrangedSubviews:@[lb, sep, x]];
            h.translatesAutoresizingMaskIntoConstraints = NO;
            [box addSubview:h];
            [NSLayoutConstraint activateConstraints:@[
                [h.leadingAnchor constraintEqualToAnchor:box.leadingAnchor], [h.trailingAnchor constraintEqualToAnchor:box.trailingAnchor],
                [h.topAnchor constraintEqualToAnchor:box.topAnchor], [h.bottomAnchor constraintEqualToAnchor:box.bottomAnchor],
                [box.heightAnchor constraintEqualToConstant:26],
                [sep.widthAnchor constraintEqualToConstant:1],
                [x.widthAnchor constraintEqualToConstant:24],
            ]];
            [lb setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
            _fLabelBtns[k] = lb; _fXBtns[k] = x; _fChipViews[k] = box;
            [chips addObject:box];
        }
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:chips];
        row.distribution = UIStackViewDistributionFillEqually;
        row.spacing = 4;
        [rows addObject:row];
    }
    UIStackView *grid = [[UIStackView alloc] initWithArrangedSubviews:rows];
    grid.axis = UILayoutConstraintAxisVertical;
    grid.spacing = 4;
    grid.layoutMarginsRelativeArrangement = YES;
    grid.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(2, 8, 4, 8);
    return grid;
}

- (void)_updateFilterChips {
    if (!_fChipViews) return;
    BOOL fav = [self _isFavorites];
    for (NSString *k in MVFilterKeys()) {
        BOOL on = [self _filterOn:k];
        MVTint t = on ? kTintTeal : kTintChipOff;
        UIView *box = _fChipViews[k];
        box.backgroundColor = on ? [MVHex(kTintTeal.fg) colorWithAlphaComponent:0.13] : MVHex(t.bg);
        box.layer.borderColor = (on ? MVHex(kTintTeal.fg) : MVHex(t.border)).CGColor;
        UIButton *lb = _fLabelBtns[k];
        [lb setTitle:[self _filterLabel:k] forState:UIControlStateNormal];
        [lb setTitleColor:(on ? MVHex(kTintTeal.fg) : MVHex(t.fg)) forState:UIControlStateNormal];
        lb.menu = [self _filterMenu:k];
        _fXBtns[k].hidden = !on;
        [_fXBtns[k] setTitleColor:MVHex(kTintTeal.fg) forState:UIControlStateNormal];
        UIView *sep = lb.superview.subviews.count > 1 ? ((UIStackView *)lb.superview).arrangedSubviews[1] : nil;
        sep.hidden = !on;
        BOOL usable = ![k isEqualToString:@"scope"] || fav;      // Lịch sử không có thư mục
        box.alpha = usable ? 1 : 0.35;
        box.userInteractionEnabled = usable;
    }
    NSUInteger n = [self _activeFilterCount];
    _clearAllBtn.hidden = !(_searchMode && n);
    [_clearAllBtn setTitle:[NSString stringWithFormat:@"✕ Xoá hết (%lu)", (unsigned long)n] forState:UIControlStateNormal];
}

- (BOOL)_passesFilters:(MVItem *)i favorites:(BOOL)fav {
    if (_fDays >= 0) {
        NSDate *d = fav ? (i.favoritedAt ?: i.date) : i.date;
        NSDate *from = _fDays == 0 ? [NSCalendar.currentCalendar startOfDayForDate:NSDate.date]
                                   : [NSDate dateWithTimeIntervalSinceNow:-(double)_fDays * 86400];
        if ([d compare:from] == NSOrderedAscending) return NO;
    }
    if (_fPOn || _fAOn || _fFloors) {
        double p, a; NSInteger f;
        MVParseListing(i, &p, &a, &f);
        if (_fPOn && (isnan(p) || p < _fPMin || p > _fPMax)) return NO;
        if (_fAOn && (isnan(a) || a < _fAMin || a > _fAMax)) return NO;
        if (_fFloors && (f == 0 || f < _fFloors)) return NO;
    }
    if (_fPlaces.count) {
        NSString *hay = [NSString stringWithFormat:@"%@ %@", i.searchKey, MVFold([[MVStore shared] folderWithID:i.folderID].name)];
        BOOL any = NO;
        for (NSString *p in _fPlaces) if ([hay containsString:MVFold(p)]) { any = YES; break; }
        if (!any) return NO;
    }
    return YES;
}

- (void)_setSearchMode:(BOOL)on {
    if (_searchMode == on) return;
    _searchMode = on;
    if (!on) {
        [self _resetFilters];
        _searchBar.text = @"";
        [self _hideSearchKeyboard];
        [_searchBar resignFirstResponder];
    }
    [UIView performWithoutAnimation:^{
        self->_cancelSearch.hidden = !on;
        self->_filterGrid.hidden = !on;
        self->_titleRow.hidden = !([self _isFavorites] || on);
    }];
    [self _updateFilterChips];
    [self _layoutSidebarAnimated:YES];
    [self _reloadListOnly];
}

#pragma mark - Search

- (void)searchBar:(UISearchBar *)sb textDidChange:(NSString *)text { [self _reloadListOnly]; }

// SpringBoard overlay text fields can't get the system keyboard over an app,
// so search uses CopyHTPN's own keyboard inside the panel (search-as-you-type).
- (BOOL)searchBarShouldBeginEditing:(UISearchBar *)sb {
    if (!_searchMode) [self _setSearchMode:YES];     // hiện bộ lọc, thu cột thư mục
    if ([MVStore shared].isClient) return YES; // inside an app: the real keyboard works
    // Bàn phím máy gõ thẳng vào ô tìm kiếm: xin quyền bàn phím cho cửa sổ SpringBoard.
    // Nếu sau 0,8 giây bàn phím máy không lên (app đang mở giữ bàn phím) thì dùng bàn phím CopyHTPN.
    static NSMutableSet<NSString *> *noKB;
    if (!noKB) noKB = [NSMutableSet set];
    NSString *front = [MVStore frontmostBundleID] ?: @"com.apple.springboard";
    if (gSearchKeyboard == 1) { [self _showSearchKeyboard]; return NO; }
    if (gSearchHandoff && ![front isEqualToString:@"com.apple.springboard"] && ![noKB containsObject:front]
        && gSearchHandoff(_segment.selectedSegmentIndex, gLastFolderID)) {
        __weak typeof(self) wh = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            __strong typeof(wh) s = wh;
            if (!s || !s.view.window || s->_keyboard) return;      // đã chuyển vào app (bảng này đóng)
            [noKB addObject:front];                                  // app không nhận: dùng bàn phím CopyHTPN
            [s _showSearchKeyboard];
        });
        return NO;
    }
    if ([noKB containsObject:front]) { [self _showSearchKeyboard]; return NO; }
    if (!_kbObserver) {
        __weak typeof(self) wk = self;
        _kbObserver = [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardWillShowNotification object:nil queue:NSOperationQueue.mainQueue
                                                                 usingBlock:^(NSNotification *n) { __strong typeof(wk) s = wk; if (s) s->_kbShown = YES; }];
    }
    _kbShown = NO;
    [self.view.window makeKeyWindow];
    [MVBubbleWindow requestKeyboardFocusFor:self.view.window];
    __weak typeof(self) ws = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(ws) s = ws;
        if (!s || s->_kbShown || s->_keyboard) return;
        [noKB addObject:front];
        [s->_searchBar resignFirstResponder];
        [s _showSearchKeyboard];
    });
    return YES;
}

- (void)_setQuery:(NSString *)q {
    _searchBar.text = q;
    [self _reloadListOnly];
}

- (void)_showSearchKeyboard {
    if (_keyboard) return;
    __weak typeof(self) ws = self;
    _keyboard = [MVSearchKeyboard new];
    _keyboard.translatesAutoresizingMaskIntoConstraints = NO;
    _keyboard.onInsert = ^(NSString *c) { __strong typeof(ws) s = ws; [s _setQuery:[(s->_searchBar.text ?: @"") stringByAppendingString:c]]; };
    _keyboard.onDelete = ^{
        __strong typeof(ws) s = ws;
        NSString *t = s->_searchBar.text;
        if (t.length) [s _setQuery:[t substringToIndex:[t rangeOfComposedCharacterSequenceAtIndex:t.length - 1].location]];
    };
    _keyboard.onClear = ^{ [ws _setQuery:@""]; };
    _keyboard.onDone = ^{ [ws _hideSearchKeyboard]; };
    _keyboard.onAccentInput = ^{
        __strong typeof(ws) s = ws;
        [MVTextPrompt showWithTitle:([s _isFavorites] ? @"Tìm trong yêu thích" : @"Tìm trong lịch sử")
                            message:nil placeholder:@"Nội dung, app, thư mục"
                               text:s->_searchBar.text okButton:@"Tìm" otherButton:nil
                         hideWindow:s.view.window
                         completion:^(NSInteger button, NSString *text) {
            if (button == 0) [ws _setQuery:text ?: @""];
        }];
    };
    [self.view addSubview:_keyboard];
    [NSLayoutConstraint activateConstraints:@[
        [_keyboard.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_keyboard.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_keyboard.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];
    _listBottom.active = NO;
    _listBottom = [_list.bottomAnchor constraintEqualToAnchor:_keyboard.topAnchor];
    _listBottom.active = YES;
    _searchBar.searchTextField.layer.borderColor = UIColor.systemBlueColor.CGColor;
    _searchBar.searchTextField.layer.borderWidth = 1;
    _searchBar.searchTextField.layer.cornerRadius = 4;

    [self.view layoutIfNeeded];
}

- (void)_hideSearchKeyboard {
    if (!_keyboard) return;
    [_keyboard removeFromSuperview];
    _keyboard = nil;
    _listBottom.active = NO;
    _listBottom = [_list.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor];
    _listBottom.active = YES;
    _searchBar.searchTextField.layer.borderWidth = 0;
}

#pragma mark - Actions

- (void)_close { [self _closePasting:NO]; }
- (void)closePanel { [self _close]; }

// Dán nhiều tin: chữ nối lại dán 1 lần, sau đó từng tin ảnh (cách nhau ~2,5 giây để kịp dán)
static void MVPasteMany(NSArray<MVItem *> *items, BOOL client) {
    MVStore *store = [MVStore shared];
    NSMutableArray<NSString *> *texts = [NSMutableArray array];
    NSMutableArray<MVItem *> *photos = [NSMutableArray array];
    MVItem *firstText = nil;
    for (MVItem *i in items) {
        if (i.type == MVItemTypeImage || i.isBundle) { [photos addObject:i]; continue; }
        if (!i.text.length) continue;
        if (!firstText) firstText = i;
        [texts addObject:i.text];
    }
    NSString *joined = [texts componentsJoinedByString:@"\n\n"];
    double t = 0;
    if (texts.count) {
        if (client) [store pasteLocally:firstText text:joined];
        else { [UIPasteboard generalPasteboard].string = joined; notify_post(kMVNotifyPaste); }
        t = 1.2;
    }
    for (MVItem *img in photos) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(t * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (client) {
                [[NSNotificationCenter defaultCenter] postNotificationName:@"MVArmPaste" object:nil];
                [store pasteItem:img text:nil];
            } else {
                [store copyItemToPasteboard:img text:nil completion:^{ notify_post(kMVNotifyPaste); }];
            }
        });
        t += 2.5;
    }
}

- (void)_closePasting:(BOOL)paste {
    [self.view endEditing:YES];
    MVItem *pending = _pasteItem;
    NSString *pendingText = _pasteText;
    NSArray<MVItem *> *multi = _pasteMulti;
    _pasteItem = nil; _pasteText = nil; _pasteMulti = nil;
    [MVUnlocked() removeAllObjects];      // locked folders lock again when the panel closes
    BOOL client = [MVStore shared].isClient;
    void (^finish)(void) = ^{
        if (self.onDismiss) self.onDismiss();   // in-app: restores the text field first
        if (!paste) return;
        if (multi.count) { MVPasteMany(multi, client); return; }
        if (client) {
            if (!pending) return;
            // Text: the app pastes it itself right away. Photos need SpringBoard (full-size files).
            if (pending.type != MVItemTypeImage && !pending.isBundle) [[MVStore shared] pasteLocally:pending text:pendingText];
            else [[MVStore shared] pasteItem:pending text:pendingText];
        }
        else notify_post(kMVNotifyPaste);       // the app that tapped the keyboard button pastes
    };
    UIViewController *card = self.navigationController.parentViewController;
    if ([card isKindOfClass:MVCardContainer.class]) [(MVCardContainer *)card dismissCardWithCompletion:finish];
    else [self.navigationController dismissViewControllerAnimated:YES completion:finish];
}

// days 0 = everything (history: except pinned; favourites: all of them)
- (void)_confirmPurgeFavorites:(BOOL)fav days:(NSInteger)days {
    MVStore *store = [MVStore shared];
    NSUInteger n = fav ? [store countFavoritesUnusedForDays:days] : [store countHistoryOlderThanDays:days];
    NSString *what = fav ? @"tin Yêu thích" : @"mục Lịch sử";
    if (!n) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Không có gì để xoá"
            message:(days ? [NSString stringWithFormat:@"Không có %@ nào cũ hơn %ld ngày.", what, (long)days] : nil)
            preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    NSString *title = days ? [NSString stringWithFormat:@"Xoá %lu %@ cũ hơn %ld ngày?", (unsigned long)n, what, (long)days]
                           : [NSString stringWithFormat:@"Xoá toàn bộ %lu %@?", (unsigned long)n, what];
    NSString *msg = fav ? @"Tính từ lần cuối tin được lưu hoặc dán. Không thể hoàn tác."
                        : @"Mục đã ghim và mục trong Yêu thích được giữ lại. Không thể hoàn tác.";
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
        if (fav) [store purgeFavoritesUnusedForDays:days];
        else if (days) [store purgeHistoryOlderThanDays:days];
        else [store clearUnpinned];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_clear {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Xoá lịch sử?"
        message:@"Mục đã ghim và mục trong Yêu thích sẽ được giữ lại." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
        [[MVStore shared] clearUnpinned];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

// "+/-" row: add a folder, or enter edit mode to delete / reorder folders
- (void)_folderActionsFromView:(UIView *)source {
    if (_selectFolders) { [self _endSelection]; return; }
    if (_sidebar.isEditing) {
        if (_sortMode) { [self _setSortMode:NO]; [self _reload]; return; }
        [_sidebar setEditing:NO animated:YES];
        [self _reload];
        return;
    }
    __weak typeof(self) ws = self;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:nil message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"＋ Thư mục / nhóm mới" style:UIAlertActionStyleDefault handler:^(id _) {
        [ws _promptFolderName:nil completion:^(MVFolder *f) { gLastFolderID = f.uid; [ws _reload]; }];
    }]];
    // "+ Thư mục con trong …" for every top-level folder (Chung Cư, Nguyên Căn, MBKD…)
    for (MVFolder *group in [[MVStore shared] childrenOfFolder:nil]) {
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"＋ Thư mục con trong “%@”", group.name]
                                                  style:UIAlertActionStyleDefault handler:^(id _) {
            [MVExpanded() addObject:group.uid];
            [ws _promptFolderName:nil parent:group completion:^(MVFolder *f) { gLastFolderID = f.uid; [ws _reload]; }];
        }]];
    }
    if ([self _folders].count) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"☑︎ Chọn nhiều thư mục để xoá" style:UIAlertActionStyleDefault handler:^(id _) {
            [ws _beginSelectFolders];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"− Sắp xếp / xoá thư mục" style:UIAlertActionStyleDefault handler:^(id _) {
            __strong typeof(ws) s = ws;
            if (!s) return;
            [s->_sidebar setEditing:YES animated:YES];
            [s _rebuildSidebarRows];
            [s->_sidebar reloadData];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = source;
    sheet.popoverPresentationController.sourceRect = source.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

// ---- Gom tin chữ + tin ảnh vào cùng thư mục: chữ trước, ảnh ngay sau ----
static BOOL MVIsPhotoItem(MVItem *i) { return i.type == MVItemTypeImage; }

- (void)_gatherItem:(MVItem *)item fromView:(UIView *)source {
    BOOL wantImage = !MVIsPhotoItem(item);
    MVStore *store = [MVStore shared];
    NSMutableArray<MVItem *> *pool = [NSMutableArray array];
    for (MVItem *o in store.items) {
        if (o == item || [self _isHidden:o]) continue;
        if (wantImage ? !MVIsPhotoItem(o) : (MVIsPhotoItem(o) || o.isBundle)) continue;
        [pool addObject:o];
    }
    NSDate *t0 = item.date ?: [NSDate date];
    [pool sortUsingComparator:^NSComparisonResult(MVItem *a, MVItem *b) {   // gần lúc chép nhất trước
        double da = fabs([a.date ?: NSDate.distantPast timeIntervalSinceDate:t0]), db = fabs([b.date ?: NSDate.distantPast timeIntervalSinceDate:t0]);
        return da < db ? NSOrderedAscending : da > db ? NSOrderedDescending : NSOrderedSame;
    }];
    if (pool.count > 12) [pool removeObjectsInRange:NSMakeRange(12, pool.count - 12)];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:(wantImage ? @"Gom với tin ảnh nào?" : @"Gom với tin chữ nào?")
        message:@"Rồi chọn thư mục: chữ vào trước, ảnh ngay sau" preferredStyle:UIAlertControllerStyleActionSheet];
    static NSDateFormatter *df;
    if (!df) { df = [NSDateFormatter new]; df.dateFormat = @"HH:mm dd/MM"; }
    __weak typeof(self) ws = self;
    [pool enumerateObjectsUsingBlock:^(MVItem *o, NSUInteger idx, BOOL *stop) {
        NSNumber *n = self->_numbers[o.uid];
        NSString *what;
        if (wantImage) what = [NSString stringWithFormat:@"🖼 %lu ảnh", (unsigned long)o.imageCount];
        else {
            NSString *t = o.title.length ? o.title : [[o.text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] firstObject];
            if (t.length > 34) t = [[t substringToIndex:34] stringByAppendingString:@"…"];
            what = t ?: @"";
        }
        NSString *label = [NSString stringWithFormat:@"%@%@%@ · %@%@", idx == 0 ? @"✨ " : @"", n ? [NSString stringWithFormat:@"#%@ ", n] : @"",
                           what, [df stringFromDate:o.date], o.folderID ? @" (đã trong thư mục)" : @""];
        [sheet addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(id _) {
            MVItem *text = wantImage ? item : o, *img = wantImage ? o : item;
            dispatch_async(dispatch_get_main_queue(), ^{ [ws _pickFolderForText:text image:img fromView:source]; });
        }]];
    }];
    if (!pool.count) sheet.message = wantImage ? @"Không có tin ảnh nào" : @"Không có tin chữ nào";
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = source;
    sheet.popoverPresentationController.sourceRect = source.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)_pickFolderForText:(MVItem *)text image:(MVItem *)img fromView:(UIView *)source {
    [self _pickFolderForItems:@[ text, img ] suggestFrom:text fromView:source];
}

// Đưa các tin vào thư mục theo đúng thứ tự (cách nhau 1 giây): số thứ tự liền nhau, FBMagic ghép chữ + ảnh thành 1 căn
- (void)_pickFolderForItems:(NSArray<MVItem *> *)items suggestFrom:(MVItem *)text fromView:(UIView *)source {
    __weak typeof(self) ws = self;
    MVStore *store = [MVStore shared];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Gom %lu tin vào thư mục", (unsigned long)items.count]
        message:@"Tin chữ trước, ảnh ngay sau" preferredStyle:UIAlertControllerStyleActionSheet];
    void (^go)(MVFolder *) = ^(MVFolder *f) {
        if (!f) return;
        NSTimeInterval t = floor([NSDate date].timeIntervalSinceReferenceDate);
        [items enumerateObjectsUsingBlock:^(MVItem *i, NSUInteger k, BOOL *stop) {
            [store moveItem:i toFolder:f];
            [store setFavoriteDate:[NSDate dateWithTimeIntervalSinceReferenceDate:t + k] forItem:i];
        }];
        [[UIImpactFeedbackGenerator new] impactOccurred];
        __strong typeof(ws) s = ws;
        if (s) { [s->_gatherUIDs removeAllObjects]; [s _updateGatherBar]; [s _reloadListOnly]; }
    };
    void (^add)(MVFolder *, NSString *) = ^(MVFolder *f, NSString *label) {
        [sheet addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(id _) { go(f); }]];
    };
    MVItem *probe = text.type == MVItemTypeImage ? nil : text;
    if (!probe) for (MVItem *i in items) if (i.type != MVItemTypeImage) { probe = i; break; }
    NSArray *sugs = probe ? [MVAutoSort suggestionsFor:probe limit:3] : @[];
    if (sugs.count) {
        NSMutableString *msg = [NSMutableString stringWithString:@"Tin chữ trước, ảnh ngay sau\n"];
        for (NSDictionary *g in sugs) [msg appendFormat:@"\n✨ %@ — %@", [g[@"folder"] name], g[@"why"]];
        sheet.message = msg;
    }
    for (NSDictionary *g in sugs)
        add(g[@"folder"], [NSString stringWithFormat:@"✨ %@  ·  %@%%", [g[@"folder"] name], g[@"score"]]);
    for (MVFolder *f in MVStarFolders()) add(f, [@"⭐ " stringByAppendingString:f.name]);
    if (!sugs.count) {
        MVFolder *sug = [store suggestedFolderForItem:text];
        if (sug) add(sug, [@"✨ Gợi ý: " stringByAppendingString:sug.name]);
    }
    for (MVFolder *top in [store childrenOfFolder:nil]) {
        add(top, top.name);
        for (MVFolder *c in [store childrenOfFolder:top]) add(c, [@"    ↳ " stringByAppendingString:c.name]);
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"＋ Thư mục mới…" style:UIAlertActionStyleDefault handler:^(id _) {
        [ws _promptFolderName:nil completion:^(MVFolder *f) { go(f); }];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = source;
    sheet.popoverPresentationController.sourceRect = source.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

// Pick a folder for an item (used by swipe "Lưu" in Lịch sử)
- (void)_pickFolderForItem:(MVItem *)item fromView:(UIView *)source {
    __weak typeof(self) ws = self;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"Lưu vào Yêu thích" message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    MVStore *store = [MVStore shared];
    void (^add)(MVFolder *, NSString *) = ^(MVFolder *f, NSString *label) {
        NSString *title = [item.folderID isEqualToString:f.uid] ? [@"✓ " stringByAppendingString:label] : label;
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(id _) {
            [store moveItem:item toFolder:f];
        }]];
    };
    MVFolder *sug = [store suggestedFolderForItem:item];
    if (sug) add(sug, [@"✨ Gợi ý: " stringByAppendingString:sug.name]);
    for (MVFolder *f in MVStarFolders()) add(f, [@"⭐ " stringByAppendingString:f.name]);
    for (MVFolder *top in [store childrenOfFolder:nil]) {
        add(top, top.name);
        for (MVFolder *c in [store childrenOfFolder:top]) add(c, [@"    ↳ " stringByAppendingString:c.name]);
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"＋ Thư mục mới…" style:UIAlertActionStyleDefault handler:^(id _) {
        [ws _promptFolderName:nil completion:^(MVFolder *f) { [[MVStore shared] moveItem:item toFolder:f]; }];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = source;
    sheet.popoverPresentationController.sourceRect = source.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

// New folder inside a group (parent nil = top level)
- (void)_promptFolderName:(MVFolder *)folder parent:(MVFolder *)parent completion:(void (^)(MVFolder *))completion {
    _newFolderParent = parent;
    __weak typeof(self) ws = self;
    [self _promptFolderName:folder completion:^(MVFolder *f) {
        __strong typeof(ws) s = ws;
        if (s) s->_newFolderParent = nil;
        if (completion) completion(f);
    }];
}

// "NC - Trung Văn, Nguyễn Văn Lộc, Hà Trì" -> NC - Trung Văn, NC - Nguyễn Văn Lộc, NC - Hà Trì.
// The prefix ("NC - ") is taken from the first name; names that have their own " - " keep it.
// Returns the first folder created.
- (MVFolder *)_createFoldersFrom:(NSString *)input {
    MVStore *store = [MVStore shared];
    MVFolder *parent = _newFolderParent;
    _newFolderParent = nil;
    NSMutableArray *names = [NSMutableArray array];
    for (NSString *part in [input componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@",;\n"]]) {
        NSString *t = [part stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (t.length) [names addObject:t];
    }
    if (!names.count) return nil;
    NSString *prefix = @"";
    NSRange dash = [names[0] rangeOfString:@" - "];
    if (dash.location != NSNotFound && dash.location > 0) prefix = [names[0] substringToIndex:NSMaxRange(dash)];
    MVFolder *first = nil;
    for (NSUInteger k = 0; k < names.count; k++) {
        NSString *name = names[k];
        if (k > 0 && prefix.length && [name rangeOfString:@" - "].location == NSNotFound) name = [prefix stringByAppendingString:name];
        // skip a name that already exists in the same place
        BOOL exists = NO;
        for (MVFolder *f in [store childrenOfFolder:parent])
            if ([[MVStore normalize:f.name] isEqualToString:[MVStore normalize:name]]) { exists = YES; if (!first) first = f; }
        if (exists) continue;
        MVFolder *f = [store addFolderNamed:name];
        if (f && parent) [store setParent:parent forFolder:f];
        if (!first) first = f;
    }
    return first;
}

// "Chia sẻ": the photos (and the text of a bundle) to any app through the share sheet.
// In an app the full-size photos come from SpringBoard first.
- (void)_shareItem:(MVItem *)item fromView:(UIView *)source { [self _shareItems:@[ item ] fromView:source]; }

// Chia sẻ 1 hoặc nhiều tin: chữ (tin chữ / tin gộp) nối lại, rồi ảnh của tất cả theo thứ tự
- (void)_shareItems:(NSArray<MVItem *> *)items fromView:(UIView *)source {
    MVStore *store = [MVStore shared];
    for (MVItem *i in items) if (i.imageCount) [store requestFullImagesForItem:i];
    UIAlertController *wait = nil;
    if (store.isClient) {
        wait = [UIAlertController alertControllerWithTitle:@"Đang chuẩn bị ảnh…" message:nil preferredStyle:UIAlertControllerStyleAlert];
        [self presentViewController:wait animated:YES completion:nil];
    }
    __weak typeof(self) ws = self;
    __block NSInteger tries = 0;
    __block void (^step)(void);
    __block __weak void (^weakStep)(void);
    step = ^{
        __strong typeof(ws) s = ws;
        if (!s) return;
        NSMutableArray *files = [NSMutableArray array];
        BOOL ready = YES;
        NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"CopyHTPN-share"];
        if (tries == 0) [[NSFileManager defaultManager] removeItemAtPath:dir error:nil];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        NSUInteger num = 0;
        for (MVItem *item in items) {
            for (NSUInteger k = 0; k < item.imageCount && ready; k++) @autoreleasepool {
                NSString *p = [dir stringByAppendingFormat:@"/anh-%02lu.jpg", (unsigned long)++num];
                if (![[NSFileManager defaultManager] fileExistsAtPath:p]) {
                    UIImage *img = [store fullImageForItem:item index:k];
                    if (!img) { ready = NO; break; }
                    [UIImageJPEGRepresentation(img, 0.9) writeToFile:p atomically:YES];
                }
                [files addObject:[NSURL fileURLWithPath:p]];
            }
            if (!ready) break;
        }
        if (!ready && ++tries < 60) {   // up to ~15 s
            void (^again)(void) = weakStep;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (again) again(); });
            return;
        }
        void (^present)(void) = ^{
            NSMutableArray<NSString *> *texts = [NSMutableArray array];
            for (MVItem *item in items) if (item.type != MVItemTypeImage && item.text.length) [texts addObject:item.text];
            if (!files.count && !texts.count) {
                UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Không lấy được ảnh" message:@"Thử lại sau giây lát."
                                                                    preferredStyle:UIAlertControllerStyleAlert];
                [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
                [s presentViewController:a animated:YES completion:nil];
                return;
            }
            NSMutableArray *things = [NSMutableArray array];
            if (texts.count) [things addObject:[texts componentsJoinedByString:@"\n\n"]];
            [things addObjectsFromArray:files];
            UIActivityViewController *sh = [[UIActivityViewController alloc] initWithActivityItems:things applicationActivities:nil];
            sh.popoverPresentationController.sourceView = source ?: s.view;
            sh.popoverPresentationController.sourceRect = (source ?: s.view).bounds;
            [s presentViewController:sh animated:YES completion:nil];
        };
        if (s.presentedViewController) [s.presentedViewController dismissViewControllerAnimated:NO completion:present];
        else present();
    };
    weakStep = step;
    dispatch_async(dispatch_get_main_queue(), step);
    (void)wait;
}

// "Số điện thoại": the numbers in the text, each with copy / call / Zalo
- (UIMenu *)_phoneMenuFor:(MVItem *)item {
    NSArray *phones = [MVStore phoneNumbersInText:item.text];
    NSMutableArray *kids = [NSMutableArray array];
    for (NSString *p in phones) {
        NSString *pretty = p.length == 10 ? [NSString stringWithFormat:@"%@ %@ %@", [p substringToIndex:4], [p substringWithRange:NSMakeRange(4, 3)], [p substringFromIndex:7]] : p;
        UIAction *copy = [UIAction actionWithTitle:@"Sao chép" image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(id _) {
            [UIPasteboard generalPasteboard].string = p;
        }];
        UIAction *call = [UIAction actionWithTitle:@"Gọi" image:[UIImage systemImageNamed:@"phone"] identifier:nil handler:^(id _) {
            [[UIApplication sharedApplication] openURL:[NSURL URLWithString:[@"tel:" stringByAppendingString:p]] options:@{} completionHandler:nil];
        }];
        UIAction *zalo = [UIAction actionWithTitle:@"Mở Zalo" image:[UIImage systemImageNamed:@"message"] identifier:nil handler:^(id _) {
            [[UIApplication sharedApplication] openURL:[NSURL URLWithString:[@"https://zalo.me/" stringByAppendingString:p]] options:@{} completionHandler:nil];
        }];
        [kids addObject:[UIMenu menuWithTitle:pretty image:[UIImage systemImageNamed:@"phone.circle"] identifier:nil options:0 children:@[copy, call, zalo]]];
    }
    if (phones.count) {
        [kids addObject:[UIAction actionWithTitle:@"Lưu số vào Ghi chú" image:[UIImage systemImageNamed:@"note.text.badge.plus"] identifier:nil
            handler:^(id _) { [[MVStore shared] addPhonesToNote:item]; }]];
    } else {
        UIAction *none = [UIAction actionWithTitle:@"Không thấy số điện thoại" image:nil identifier:nil handler:^(id _) {}];
        none.attributes = UIMenuElementAttributesDisabled;
        [kids addObject:none];
    }
    NSString *title = phones.count ? [NSString stringWithFormat:@"Tách số điện thoại (%lu)", (unsigned long)phones.count] : @"Tách số điện thoại";
    return [UIMenu menuWithTitle:title image:[UIImage systemImageNamed:@"phone.badge.plus"] identifier:nil options:0 children:kids];
}

// Asks for a folder name. folder == nil -> create; otherwise rename. completion gets the folder.
- (void)_promptFolderName:(MVFolder *)folder completion:(void (^)(MVFolder *))completion {
    if ([MVStore shared].isClient) { [self _alertFolderName:folder completion:completion]; return; }
    NSString *clip = [self _clipboardName];
    NSString *other = clip.length ? [NSString stringWithFormat:@"Dùng chữ đã copy: \"%@\"", clip] : nil;
    [MVTextPrompt showWithTitle:(folder ? @"Đổi tên thư mục" : (_newFolderParent ? [NSString stringWithFormat:@"Thư mục con trong “%@”", _newFolderParent.name] : @"Thư mục mới"))
                        message:(folder ? nil : @"Tạo nhiều thư mục: cách nhau bằng dấu phẩy, VD: NC - Trung Văn, Nguyễn Văn Lộc, Hà Trì") placeholder:@"VD: CC - MỖ LAO"
                           text:folder.name okButton:@"Lưu" otherButton:other
                     hideWindow:self.view.window
                     completion:^(NSInteger button, NSString *text) {
        if (button == 1) return;
        NSString *name = (button == 2) ? clip : text;
        MVFolder *f = folder;
        if (f) [[MVStore shared] renameFolder:f to:name];
        else f = [self _createFoldersFrom:name];
        if (f && completion) completion(f);
    }];
}

#pragma mark - Locked folders

// Hidden: inside a locked folder (or group) that wasn't opened with the PIN yet
- (BOOL)_isHidden:(MVItem *)i {
    if (!gLockPIN || !i.folderID) return NO;
    MVStore *store = [MVStore shared];
    MVFolder *f = [store folderWithID:i.folderID];
    if (![store isFolderLocked:f]) return NO;
    MVFolder *lockedOne = f.locked ? f : [store folderWithID:f.parentID];
    return ![MVUnlocked() containsObject:lockedOne.uid];
}

- (BOOL)_folderNeedsPIN:(MVFolder *)f {
    if (!gLockPIN || !f) return NO;
    MVStore *store = [MVStore shared];
    if (![store isFolderLocked:f]) return NO;
    MVFolder *lockedOne = f.locked ? f : [store folderWithID:f.parentID];
    return ![MVUnlocked() containsObject:lockedOne.uid];
}

- (void)_askPINFor:(MVFolder *)f then:(void (^)(void))next {
    MVStore *store = [MVStore shared];
    MVFolder *lockedOne = f.locked ? f : [store folderWithID:f.parentID];
    __weak typeof(self) ws = self;
    [self _askTitle:[NSString stringWithFormat:@"🔒 %@", lockedOne.name] message:@"Nhập mã khoá thư mục"
             fields:@[@"Mã khoá"] values:@[@""] secure:YES completion:^(NSArray<NSString *> *v) {
        if ([v.firstObject isEqualToString:gLockPIN]) {
            [MVUnlocked() addObject:lockedOne.uid];
            if (next) next();
        } else if (v) {
            [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeError];
            UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Sai mã" message:nil preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
            [ws presentViewController:a animated:YES completion:nil];
        }
    }];
}

// One or more text fields; completion gets nil when cancelled.
// In an app: normal alert (real keyboard). In SpringBoard: the system prompt.
- (void)_askTitle:(NSString *)title message:(NSString *)message fields:(NSArray<NSString *> *)fields
           values:(NSArray<NSString *> *)values secure:(BOOL)secure completion:(void (^)(NSArray<NSString *> *))completion {
    if ([MVStore shared].isClient) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
        for (NSUInteger k = 0; k < fields.count; k++) {
            [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
                tf.placeholder = fields[k];
                tf.text = k < values.count ? values[k] : nil;
                tf.secureTextEntry = secure;
                if (secure) tf.keyboardType = UIKeyboardTypeNumberPad;
                tf.clearButtonMode = UITextFieldViewModeWhileEditing;
                tf.autocapitalizationType = UITextAutocapitalizationTypeSentences;
            }];
        }
        [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:^(id _) { if (completion) completion(nil); }]];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(id _) {
            NSMutableArray *out = [NSMutableArray array];
            for (UITextField *tf in a.textFields) [out addObject:tf.text ?: @""];
            if (completion) completion(out);
        }]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    [MVTextPrompt showWithTitle:title message:message fields:fields values:values secure:secure okButton:@"OK"
                     hideWindow:self.view.window completion:^(NSInteger button, NSArray<NSString *> *texts) {
        if (completion) completion(button == 0 ? texts : nil);
    }];
}

#pragma mark - Templates, notes, shortcuts, bundles

// "{ô}" fields -> asks for each value, returns the filled text
- (void)_fillTemplate:(MVItem *)item completion:(void (^)(NSString *filled))completion {
    NSArray<NSString *> *fields = item.templateFields;
    NSMutableArray *vals = [NSMutableArray array];
    for (NSString *f in fields) [vals addObject:MVFieldMemory()[f] ?: @""];
    [self _askTitle:(item.title.length ? item.title : @"Điền mẫu") message:@"Điền các ô rồi bấm OK để dán"
             fields:fields values:vals secure:NO completion:^(NSArray<NSString *> *v) {
        if (!v) return;
        NSString *text = item.text;
        for (NSUInteger k = 0; k < fields.count && k < v.count; k++) {
            MVFieldMemory()[fields[k]] = v[k];
            text = [text stringByReplacingOccurrencesOfString:[NSString stringWithFormat:@"{%@}", fields[k]] withString:v[k]];
        }
        completion(text);
    }];
}

- (void)_noteItem:(MVItem *)item {
    [self _askTitle:@"Ghi chú riêng" message:@"Chỉ bạn thấy, không bị dán ra ngoài. Để trống để xoá."
             fields:@[@"VD: Chủ nhà A. Hùng 09xx, giá gốc 7tr5"] values:@[item.note ?: @""] secure:NO
         completion:^(NSArray<NSString *> *v) { if (v) [[MVStore shared] updateItem:item note:v.firstObject]; }];
}

- (void)_shortcutItem:(MVItem *)item {
    [self _askTitle:@"Cụm từ dán nhanh" message:@"Gõ cụm này vào ô tìm kiếm, mục sẽ hiện đầu tiên. Để trống để xoá."
             fields:@[@"VD: sdt, stk, dc"] values:@[item.shortcut ?: @""] secure:NO
         completion:^(NSArray<NSString *> *v) { if (v) [[MVStore shared] updateItem:item shortcut:v.firstObject]; }];
}

// Pick the other half of a bundle: photos for a text, or a text for photos
- (void)_attachFor:(MVItem *)item fromView:(UIView *)source {
    BOOL wantImages = item.type != MVItemTypeImage;
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:(wantImages ? @"Gộp ảnh nào vào tin này?" : @"Gộp ảnh vào tin nào?")
        message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    static NSDateFormatter *df;
    if (!df) { df = [NSDateFormatter new]; df.dateFormat = @"HH:mm dd/MM"; }
    NSUInteger n = 0;
    // Only Yêu thích, and only the folder being viewed (a group includes its sub-folders;
    // "Tất cả" = every favourite). Numbered like the list, newest first.
    MVStore *store = [MVStore shared];
    MVFolder *scopeFolder = [store folderWithID:gLastFolderID];
    NSArray *pool = [store itemsWithFilter:(scopeFolder ? MVFilterFolder : MVFilterAll) folder:scopeFolder
                             favoritesOnly:YES query:nil];
    NSArray *chrono = [pool sortedArrayUsingComparator:^NSComparisonResult(MVItem *a, MVItem *b) { return MVCompareFavOrder(a, b); }];
    NSMutableDictionary *num = [NSMutableDictionary dictionary];
    [chrono enumerateObjectsUsingBlock:^(MVItem *i, NSUInteger idx, BOOL *stop) { num[i.uid] = @(idx + 1); }];
    if (scopeFolder) sheet.title = [NSString stringWithFormat:@"%@ — %@", sheet.title, scopeFolder.name];
    for (MVItem *o in chrono.reverseObjectEnumerator) {
        if (o == item || [self _isHidden:o]) continue;
        if (wantImages ? o.type != MVItemTypeImage : (o.type == MVItemTypeImage || o.isBundle)) continue;
        NSString *label;
        if (wantImages) label = [NSString stringWithFormat:@"🖼 %@%lu ảnh · %@", o.title.length ? [o.title stringByAppendingString:@" · "] : @"",
                                 (unsigned long)o.imageCount, [df stringFromDate:o.date]];
        else {
            NSString *t = o.title.length ? o.title : [[o.text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] firstObject];
            if (t.length > 38) t = [[t substringToIndex:38] stringByAppendingString:@"…"];
            label = t ?: @"";
        }
        label = [NSString stringWithFormat:@"%@. %@", num[o.uid], label];
        MVItem *text = wantImages ? item : o, *img = wantImages ? o : item;
        [sheet addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(id _) {
            [[MVStore shared] attachImagesOf:img toItem:text];
        }]];
        if (++n >= 40) break;
    }
    if (!n) sheet.message = wantImages ? @"Thư mục này chưa có mục ảnh nào trong Yêu thích. Lưu ảnh vào thư mục trước rồi gộp."
                                       : @"Thư mục này chưa có tin chữ nào trong Yêu thích.";
    [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = source ?: self.view;
    sheet.popoverPresentationController.sourceRect = (source ?: self.view).bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

// "Đặt tên" for an item; empty name removes it
- (void)_nameItem:(MVItem *)item {
    void (^save)(NSString *) = ^(NSString *name) { [[MVStore shared] updateItem:item title:name]; };
    if ([MVStore shared].isClient) { // inside an app: normal alert, real keyboard
        UIAlertController *a = [UIAlertController alertControllerWithTitle:(item.title.length ? @"Đổi tên mục" : @"Đặt tên mục")
            message:@"Để trống để xoá tên" preferredStyle:UIAlertControllerStyleAlert];
        [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = @"VD: Nhà Ngõ 2 Quang Trung";
            tf.text = item.title;
            tf.clearButtonMode = UITextFieldViewModeWhileEditing;
            tf.autocapitalizationType = UITextAutocapitalizationTypeSentences;
        }];
        [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(id _) {
            save(a.textFields.firstObject.text);
        }]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    [MVTextPrompt showWithTitle:(item.title.length ? @"Đổi tên mục" : @"Đặt tên mục")
                        message:@"Để trống để xoá tên" placeholder:@"VD: Nhà Ngõ 2 Quang Trung"
                           text:item.title okButton:@"Lưu" otherButton:nil
                     hideWindow:self.view.window
                     completion:^(NSInteger button, NSString *text) { if (button == 0) save(text); }];
}

// Inside an app the normal alert with a text field gets the real keyboard
- (void)_alertFolderName:(MVFolder *)folder completion:(void (^)(MVFolder *))completion {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:(folder ? @"Đổi tên thư mục" : @"Thư mục mới")
        message:(folder ? nil : @"Tạo nhiều thư mục: cách nhau bằng dấu phẩy\nVD: NC - Trung Văn, Nguyễn Văn Lộc, Hà Trì") preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"VD: CC - MỖ LAO";
        tf.text = folder.name;
        tf.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(id _) {
        NSString *name = a.textFields.firstObject.text;
        MVFolder *f = folder;
        if (f) [[MVStore shared] renameFolder:f to:name];
        else f = [self _createFoldersFrom:name];
        if (f && completion) completion(f);
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

// First line of the current clipboard text, trimmed to a folder-name length
- (NSString *)_clipboardName {
    NSString *t = [UIPasteboard generalPasteboard].string;
    t = [[t componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] firstObject];
    t = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (t.length > 40) t = [[t substringToIndex:40] stringByAppendingString:@"…"];
    return t;
}

#pragma mark - Chuyển tin giữa các thư mục

// Run `next` once the folder (or its group) is open: asks the PIN if it is locked
- (void)_unlock:(MVFolder *)f then:(void (^)(void))next {
    if ([self _folderNeedsPIN:f]) [self _askPINFor:f then:next];
    else next();
}

- (void)_alert:(NSString *)title message:(NSString *)msg {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

// Folder long-press → "Chuyển tin sang thư mục khác…": pick where to, then move or copy
- (void)_transferFromFolder:(MVFolder *)from fromView:(UIView *)source {
    __weak typeof(self) ws = self;
    [self _unlock:from then:^{
        MVStore *store = [MVStore shared];
        NSUInteger n = [store itemsDirectlyInFolder:from].count;
        if (!n) {
            [ws _alert:[NSString stringWithFormat:@"“%@” không có tin nào", from.name]
               message:([store childrenOfFolder:from].count ? @"Chỉ chuyển được tin nằm trực tiếp trong nhóm. Hãy chọn từng thư mục con." : nil)];
            return;
        }
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Chuyển %lu tin từ “%@” sang…", (unsigned long)n, from.name]
            message:([store childrenOfFolder:from].count ? @"Chỉ tin nằm trực tiếp trong nhóm, không gồm thư mục con." : nil)
            preferredStyle:UIAlertControllerStyleActionSheet];
        void (^add)(MVFolder *, NSString *) = ^(MVFolder *f, NSString *label) {
            if ([f.uid isEqualToString:from.uid]) return;
            [sheet addAction:[UIAlertAction actionWithTitle:label style:UIAlertActionStyleDefault handler:^(id _) {
                [ws _unlock:f then:^{ [ws _askTransferFrom:from to:f count:n]; }];
            }]];
        };
        for (MVFolder *top in [store childrenOfFolder:nil]) {
            add(top, top.name);
            for (MVFolder *c in [store childrenOfFolder:top]) add(c, [@"    ↳ " stringByAppendingString:c.name]);
        }
        [sheet addAction:[UIAlertAction actionWithTitle:@"＋ Thư mục mới…" style:UIAlertActionStyleDefault handler:^(id _) {
            [ws _promptFolderName:nil completion:^(MVFolder *f) { if (f) [ws _askTransferFrom:from to:f count:n]; }];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        sheet.popoverPresentationController.sourceView = source;
        sheet.popoverPresentationController.sourceRect = source.bounds;
        [ws presentViewController:sheet animated:YES completion:nil];
    }];
}

// Move or copy? (asked every time)
- (void)_askTransferFrom:(MVFolder *)from to:(MVFolder *)to count:(NSUInteger)n {
    __weak typeof(self) ws = self;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"%lu tin: “%@” → “%@”", (unsigned long)n, from.name, to.name]
        message:@"Di chuyển: tin rời khỏi thư mục cũ.\nSao chép: thư mục cũ giữ nguyên, thư mục mới có thêm bản sao."
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Di chuyển" style:UIAlertActionStyleDefault handler:^(id _) {
        MVStore *store = [MVStore shared];
        NSUInteger done = [store transferItemsFromFolder:from toFolder:to copy:NO];
        gLastFolderID = to.uid; [ws _reload];
        if (!done) return;
        // the old folder is empty now: delete it?
        if ([store itemsDirectlyInFolder:from].count || ![store folderWithID:from.uid]) return;
        BOOL group = [store childrenOfFolder:from].count > 0;
        UIAlertController *q = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Đã chuyển %lu tin. Xoá thư mục “%@”?", (unsigned long)done, from.name]
            message:(group ? @"Thư mục đã trống. Các thư mục con được giữ lại (đưa ra cấp trên cùng)." : @"Thư mục đã trống. Có thể khôi phục trong Thùng rác 7 ngày.")
            preferredStyle:UIAlertControllerStyleAlert];
        [q addAction:[UIAlertAction actionWithTitle:@"Giữ lại" style:UIAlertActionStyleCancel handler:nil]];
        [q addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
            [[MVStore shared] deleteFolder:from];
            [ws _reload];
        }]];
        [ws presentViewController:q animated:YES completion:nil];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Sao chép" style:UIAlertActionStyleDefault handler:^(id _) {
        NSUInteger done = [[MVStore shared] transferItemsFromFolder:from toFolder:to copy:YES];
        gLastFolderID = to.uid; [ws _reload];
        if (done) [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_confirmDeleteFolder:(MVFolder *)folder {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Xoá \"%@\"?", folder.name]
        message:([[MVStore shared] childrenOfFolder:folder].count ? @"Các thư mục con được giữ lại (đưa ra cấp trên cùng). Mục nằm trực tiếp trong nhóm trở về Lịch sử." : @"Nội dung bên trong không bị xoá, chỉ trở về Lịch sử.") preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
        [[MVStore shared] deleteFolder:folder];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

#pragma mark - Table data

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    if (tv == _sidebar) { if (!_sideRows) [self _rebuildSidebarRows]; return _sideRows.count; }
    return _data.count;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (tv == _list && [self _inKho]) {
        MVKhoCell *k = [tv dequeueReusableCellWithIdentifier:@"kho" forIndexPath:ip];
        MVItem *i = _data[ip.row];
        [k configureWithItem:i photos:[self _photoCount:_khoPhotos[i.uid]] expanded:[_khoExpanded containsObject:i.uid]];
        NSString *phone = [MVKho phonesInText:i.text].firstObject;
        k.onCall = ^{ [MVKho call:phone]; };
        k.onZalo = ^{ [MVKho zalo:phone]; };
        return k;
    }
    if (tv == _list && [self _cardStyle]) {
        if ([self _cardHidesRow:ip.row]) {                       // ảnh của cặp đã nằm trong thẻ tin chữ
            UITableViewCell *b = [tv dequeueReusableCellWithIdentifier:@"blank" forIndexPath:ip];
            b.backgroundColor = UIColor.clearColor;
            b.selectionStyle = UITableViewCellSelectionStyleNone;
            b.clipsToBounds = YES;
            b.contentView.hidden = YES;
            return b;
        }
        MVCardCell *c = [tv dequeueReusableCellWithIdentifier:@"card" forIndexPath:ip];
        MVItem *i = _data[ip.row];
        MVItem *p = [self _cardPartnerAt:ip.row];
        MVItem *text = i.type == MVItemTypeImage ? nil : i;
        MVItem *photos = i.type == MVItemTypeImage ? i : (p ?: (i.imageCount ? i : nil));
        NSInteger photoRow = p ? [_data indexOfObject:p] : NSNotFound;
        MVFolder *fo = gLastFolderID == nil ? [[MVStore shared] folderWithID:i.folderID] : nil;
        [c configureText:text photos:photos style:[self _cardStyle] folder:fo.name number:[_numbers[i.uid] integerValue]];
        __weak typeof(self) ws = self;
        c.onShare = (i.imageCount || i.text.length) ? ^(UIView *src) { [ws _shareItem:i fromView:src]; } : nil;
        c.accentColor = [[MVStore shared] colorForFolderID:i.folderID];
        c.onPhotoTap = photoRow != NSNotFound ? ^{
            __strong typeof(ws) s = ws;
            if (!s || photoRow >= (NSInteger)s->_data.count) return;
            NSIndexPath *pi = [NSIndexPath indexPathForRow:photoRow inSection:0];
            [s tableView:s->_list didSelectRowAtIndexPath:pi];
        } : nil;
        __weak MVCardCell *wc = c;
        c.onMore = ^{
            __strong typeof(ws) s = ws;
            MVCardCell *sc = wc;
            NSIndexPath *now = (s && sc) ? [s->_list indexPathForCell:sc] : nil;
            if (now) [s->_list reloadRowsAtIndexPaths:@[now] withRowAnimation:UITableViewRowAnimationAutomatic];
        };
        BOOL canMove = [self _canReorderList] && !_selectItems && !_selectFolders;
        NSRange unit = [self _unitAt:ip.row];
        [c setMoveUp:(canMove && unit.location > 0) down:(canMove && (NSInteger)NSMaxRange(unit) < (NSInteger)_data.count)];
        c.onMove = ^(NSInteger dir) {
            __strong typeof(ws) s = ws;
            if (!s || ![s _canReorderList]) return;
            NSUInteger k = [s->_data indexOfObject:i];
            if (k == NSNotFound) return;
            NSInteger to = (NSInteger)k + dir;
            if (to < 0 || to >= (NSInteger)s->_data.count) return;
            [[UIImpactFeedbackGenerator new] impactOccurred];
            [s _moveUnitAt:(NSInteger)k dir:dir];
        };
        if ([self _showsGatherChecks] && !i.isBundle) {
            NSUInteger k = [_gatherUIDs indexOfObject:i.uid];
            [c setCheckState:(k == NSNotFound ? 1 : 2) order:(k == NSNotFound ? 0 : (NSInteger)k + 1)];
            c.onCheck = ^{                                         // tick cả cặp chữ + ảnh
                __strong typeof(ws) s = ws;
                if (!s) return;
                [s _toggleGather:i];
                if (p && [s->_gatherUIDs containsObject:i.uid] != [s->_gatherUIDs containsObject:p.uid]) [s _toggleGather:p];
            };
        } else {
            [c setCheckState:0 order:0];
            c.onCheck = nil;
        }
        return c;
    }
    if (tv == _list) {
        MVItemCell *c = [tv dequeueReusableCellWithIdentifier:@"item" forIndexPath:ip];
        MVItem *i = _data[ip.row];
        c.favoritesLayout = [self _isFavorites];
        // Folder badge only in Yêu thích → Tất cả (inside a folder it's obvious)
        BOOL badge = [self _isFavorites] && gLastFolderID == nil;
        [c configureWithItem:i folderName:(badge ? [[MVStore shared] folderWithID:i.folderID].name : nil)
                      number:[_numbers[i.uid] integerValue]];
        __weak typeof(self) ws = self;
        c.onShare = (i.imageCount || i.text.length) ? ^(UIView *src) { [ws _shareItem:i fromView:src]; } : nil;
        c.accentColor = [[MVStore shared] colorForFolderID:i.folderID];
        c.pairState = [self _pairStateAt:ip.row];
        BOOL canMove = [self _canReorderList] && !_selectItems && !_selectFolders;
        NSRange unit = [self _unitAt:ip.row];
        [c setMoveUp:(canMove && unit.location > 0) down:(canMove && (NSInteger)NSMaxRange(unit) < (NSInteger)_data.count)];
        c.onMove = ^(NSInteger dir) {                        // ▲▼ trong khung: đổi chỗ với tin bên cạnh
            __strong typeof(ws) s = ws;
            if (!s || ![s _canReorderList]) return;
            NSUInteger k = [s->_data indexOfObject:i];
            if (k == NSNotFound) return;
            NSInteger to = (NSInteger)k + dir;
            if (to < 0 || to >= (NSInteger)s->_data.count) return;
            [[UIImpactFeedbackGenerator new] impactOccurred];
            [s _moveUnitAt:(NSInteger)k dir:dir];                 // cặp chữ + ảnh đi cùng nhau
        };
        if ([self _showsGatherChecks] && !i.isBundle) {
            NSUInteger k = [_gatherUIDs indexOfObject:i.uid];
            [c setCheckState:(k == NSNotFound ? 1 : 2) order:(k == NSNotFound ? 0 : (NSInteger)k + 1)];
            c.onCheck = ^{ [ws _toggleGather:i]; };
        } else {
            [c setCheckState:0 order:0];
            c.onCheck = nil;
        }
        return c;
    }

    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"side"]
        ?: [[MVSidebarCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"side"];
    c.backgroundColor = UIColor.clearColor;
    c.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    c.textLabel.font = [UIFont systemFontOfSize:MAX(7, [MVItemCell fontSize])];
    c.textLabel.textColor = UIColor.labelColor;
    c.detailTextLabel.font = [UIFont systemFontOfSize:MAX(6, [MVItemCell fontSize] - 3)];
    c.detailTextLabel.text = nil;
    c.indentationLevel = 0;

    NSInteger r = ip.row;
    id rowObj = r < (NSInteger)_sideRows.count ? _sideRows[r] : nil;
    if ([rowObj isEqual:@"<"] || [rowObj isEqual:@"👤"]) {
        BOOL back = [rowObj isEqual:@"<"];
        c.textLabel.text = back ? @"‹ Yêu thích" : @"👤 Đầu chủ";
        c.textLabel.textColor = back ? UIColor.systemBlueColor : [UIColor colorWithRed:0.50 green:0.94 blue:0.86 alpha:1];
        c.detailTextLabel.text = back ? nil : [NSString stringWithFormat:@"%lu", (unsigned long)[MVKho owners].count];
        if ([c isKindOfClass:MVSidebarCell.class]) ((MVSidebarCell *)c).dot.hidden = YES;
        c.selectedBackgroundView = nil;
        return c;
    }
    if (r == 0) {
        c.textLabel.text = @"🗂 Tất cả";
        c.detailTextLabel.text = _favCount ? [NSString stringWithFormat:@"%lu", (unsigned long)_favCount] : nil;
    } else if ([self _isActionRow:r]) {
        c.textLabel.text = tv.isEditing ? (_sortMode ? @"✓ Xong sắp xếp" : @"Xong") : ([self _inKho] ? @"＋ Khu vực" : @"＋ Thư mục");
        if (_selectFolders) c.textLabel.text = @"Huỷ chọn";
        c.textLabel.textColor = UIColor.systemBlueColor;
    } else {
        MVFolder *f = [self _folderAtRow:r];
        MVStore *store = [MVStore shared];
        BOOL child = f.parentID && [store folderWithID:f.parentID];
        BOOL group = !child && [store childrenOfFolder:f].count > 0;
        // groups: ▸/▾ in front; sub-folders: indented, slightly dimmer
        NSString *prefix = group ? ([MVExpanded() containsObject:f.uid] || tv.isEditing ? @"▾ " : @"▸ ") : @"";
        NSString *lock = (gLockPIN && f.locked) ? ([MVUnlocked() containsObject:f.uid] ? @"🔓 " : @"🔒 ") : @"";
        // thư mục con: bỏ tiền tố "NC - " / "CC - " khi hiển thị (tên thật không đổi)
        NSString *shown = f.name ?: @"";
        if (child) {
            static NSRegularExpression *pre;
            if (!pre) pre = [NSRegularExpression regularExpressionWithPattern:@"^\\s*[A-ZĐ]{1,4}\\s*-\\s+(?=\\S)" options:0 error:nil];
            NSString *cut = [pre stringByReplacingMatchesInString:shown options:0 range:NSMakeRange(0, shown.length) withTemplate:@""];
            if (cut.length >= 2) shown = cut;
        }
        c.textLabel.text = [NSString stringWithFormat:@"%@%@%@ %@", prefix, lock, MVIsStar(f) ? @"⭐" : @"📁", shown];
        if (f == [self _khoFolder]) {                                   // Kho hàng: vào chế độ riêng
            c.textLabel.text = [self _inKho] ? @"📦 Tất cả" : [NSString stringWithFormat:@"%@📦 %@ ›", lock, f.name];
            c.textLabel.textColor = [UIColor colorWithRed:0.96 green:0.75 blue:0.29 alpha:1];
        }
        c.indentationLevel = child ? 1 : 0;
        c.indentationWidth = 8;
        if (child) c.textLabel.textColor = [UIColor colorWithWhite:0.88 alpha:1];
        NSInteger n = [self _folderNeedsPIN:f] ? 0 : [store countInFolder:f];
        c.detailTextLabel.text = n ? [NSString stringWithFormat:@"%ld", (long)n] : nil;
    }

    // group colour: dot on the group, soft tinted selection with a stripe
    MVFolder *rowFolder = [self _folderAtRow:r];
    UIColor *gc = rowFolder ? [[MVStore shared] colorForFolderID:rowFolder.uid] : nil;
    BOOL topLevel = rowFolder && !(rowFolder.parentID && [[MVStore shared] folderWithID:rowFolder.parentID]);
    if ([c isKindOfClass:MVSidebarCell.class]) {
        UIView *dot = ((MVSidebarCell *)c).dot;
        dot.hidden = !(topLevel && gc) || MVIsStar(rowFolder);   // thư mục hay dùng: ngôi sao thay chấm
        dot.backgroundColor = gc;
    }
    if (topLevel && gc && !tv.isEditing) {
        CGFloat rr, gg, bb, al; [gc getRed:&rr green:&gg blue:&bb alpha:&al];
        c.textLabel.textColor = [UIColor colorWithRed:rr + (1 - rr) * 0.45 green:gg + (1 - gg) * 0.45 blue:bb + (1 - bb) * 0.45 alpha:1];
    }
    UIColor *selColor = gc ?: UIColor.systemBlueColor;
    UIView *sel = [UIView new];
    sel.backgroundColor = [selColor colorWithAlphaComponent:0.28];
    UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 3, 1)];
    bar.autoresizingMask = UIViewAutoresizingFlexibleHeight;
    bar.backgroundColor = selColor;
    [sel addSubview:bar];
    sel.clipsToBounds = YES;
    c.selectedBackgroundView = sel;
    c.textLabel.highlightedTextColor = UIColor.whiteColor;
    if (r == [self _selectedSidebarRow] && !tv.isEditing)
        [tv selectRowAtIndexPath:ip animated:NO scrollPosition:UITableViewScrollPositionNone];
    if (_selectFolders) {
        BOOL on = rowFolder && [_selectedUIDs containsObject:rowFolder.uid];
        if (on) [tv selectRowAtIndexPath:ip animated:NO scrollPosition:UITableViewScrollPositionNone];
        else [tv deselectRowAtIndexPath:ip animated:NO];
    }
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    if (tv == _sidebar) {
        id rowObj = ip.row < (NSInteger)_sideRows.count ? _sideRows[ip.row] : nil;
        if ([rowObj isEqual:@"<"]) {                                    // rời Kho hàng
            gLastFolderID = nil;
            [_khoExpanded removeAllObjects];
            _list.dragInteractionEnabled = YES;
            [self _reload];
            return;
        }
        if ([rowObj isEqual:@"👤"]) {
            [tv deselectRowAtIndexPath:ip animated:YES];
            [self _showKhoOwners];
            return;
        }
        if ([self _isActionRow:ip.row] && [self _inKho] && !tv.isEditing) {
            [tv deselectRowAtIndexPath:ip animated:YES];
            __weak typeof(self) ws = self;
            [self _promptFolderName:nil parent:[self _khoFolder] completion:^(MVFolder *f) { gLastFolderID = f.uid; [ws _reload]; }];
            return;
        }
        if ([self _isActionRow:ip.row]) {
            [tv deselectRowAtIndexPath:ip animated:YES];
            [self _folderActionsFromView:[tv cellForRowAtIndexPath:ip]];
            return;
        }
        if (_selectFolders) {
            MVFolder *f = [self _folderAtRow:ip.row];
            if (f) [self _sidebarToggle:f selected:YES];
            else [tv deselectRowAtIndexPath:ip animated:NO];   // "Tất cả"
            return;
        }
        if (tv.isEditing) {
            [tv deselectRowAtIndexPath:ip animated:NO];
            MVFolder *f = [self _folderAtRow:ip.row];
            if (_sortMode && f) [self _moveSheetFor:f fromView:[tv cellForRowAtIndexPath:ip]];
            return;
        }
        MVFolder *f = [self _folderAtRow:ip.row];       // row 0 -> nil (Tất cả)
        if ([self _folderNeedsPIN:f]) {
            __weak typeof(self) ws = self;
            [tv deselectRowAtIndexPath:ip animated:NO];
            [self _reload];   // keep the old selection highlighted
            [self _askPINFor:f then:^{
                if ([[MVStore shared] childrenOfFolder:f].count) [MVExpanded() addObject:f.uid];
                gLastFolderID = f.uid;
                [ws _reload];
            }];
            return;
        }
        if (f && [[MVStore shared] childrenOfFolder:f].count) {
            // group: first tap selects + opens, tapping it again while selected closes it
            BOOL wasSelected = [gLastFolderID isEqualToString:f.uid];
            if (wasSelected && [MVExpanded() containsObject:f.uid]) [MVExpanded() removeObject:f.uid];
            else [MVExpanded() addObject:f.uid];
        }
        gLastFolderID = f.uid;
        [self _reload];
        return;
    }
    if (_sortItems) {
        [tv deselectRowAtIndexPath:ip animated:YES];
        if (ip.row < (NSInteger)_data.count) [self _moveItemSheet:_data[ip.row] fromView:[tv cellForRowAtIndexPath:ip]];
        return;
    }
    if (_selectItems) {
        if (ip.row < (NSInteger)_data.count) [_selectedUIDs addObject:_data[ip.row].uid];
        [self _updateSelectBar];
        return;
    }
    [tv deselectRowAtIndexPath:ip animated:YES];
    MVItem *picked = _data[ip.row];
    if ([self _inKho]) {                                                // Kho: mở chi tiết căn (ảnh, tin gốc, đầu chủ)
        MVKhoDetailController *d = [[MVKhoDetailController alloc] initWithItem:picked photoItems:_khoPhotos[picked.uid] ?: [self _khoPhotosFor:picked]];
        [self.navigationController pushViewController:d animated:YES];
        return;
    }
    if (picked.templateFields.count) {
        __weak typeof(self) ws = self;
        [self _fillTemplate:picked completion:^(NSString *filled) { [ws _usePicked:picked text:filled]; }];
        return;
    }
    [self _usePicked:picked text:nil];
}

- (void)_usePicked:(MVItem *)picked text:(NSString *)text {
    // "Script khi dán": a new random version of the post every time
    if (!text && [MVScriptRunner scriptForItem:picked]) {
        NSString *err = nil;
        NSString *out = [MVScriptRunner freshOutputForItem:picked error:&err];
        if (!out) { [self _scriptFailed:err item:picked]; return; }
        [MVScriptRunner recordOutput:out forItemUID:picked.uid];
        text = out;
    }
    [self _finishPick:picked text:text];
}

- (void)_finishPick:(MVItem *)picked text:(NSString *)text {
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    if ([MVStore shared].isClient && self.pasteOnSelect) { // SpringBoard copies + pastes after closing
        _pasteItem = picked; _pasteText = text;
        [self _closePasting:YES];
        return;
    }
    // SpringBoard may re-make photos first: close (and paste) once the clipboard is ready
    BOOL paste = self.pasteOnSelect;
    __weak typeof(self) ws = self;
    [[MVStore shared] copyItemToPasteboard:picked text:text completion:^{ [ws _closePasting:paste]; }];
}

- (void)_scriptFailed:(NSString *)err item:(MVItem *)item {
    __weak typeof(self) ws = self;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Script không chạy được"
        message:err ?: @"Lỗi không rõ." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Dán bản gốc" style:UIAlertActionStyleDefault handler:^(id _) {
        [ws _finishPick:item text:item.text];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

// Show the random version first; 🔄 makes another one
- (void)_previewScript:(MVItem *)item {
    NSString *err = nil;
    NSString *out = [MVScriptRunner freshOutputForItem:item error:&err];
    if (!out) { [self _scriptFailed:err item:item]; return; }
    __weak typeof(self) ws = self;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Bản random" message:out
                                                        preferredStyle:UIAlertControllerStyleAlert];
    NSMutableParagraphStyle *ps = [NSMutableParagraphStyle new];
    ps.alignment = NSTextAlignmentLeft;
    @try {
        [a setValue:[[NSAttributedString alloc] initWithString:out attributes:@{
            NSParagraphStyleAttributeName: ps, NSFontAttributeName: [UIFont systemFontOfSize:12] }] forKey:@"attributedMessage"];
    } @catch (id e) {}
    [a addAction:[UIAlertAction actionWithTitle:@"Dán bản này" style:UIAlertActionStyleDefault handler:^(id _) {
        [MVScriptRunner recordOutput:out forItemUID:item.uid];
        [ws _finishPick:item text:out];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"🔄 Tạo bản khác" style:UIAlertActionStyleDefault handler:^(id _) {
        [MVScriptRunner recordOutput:out forItemUID:item.uid]; // so the next one differs
        dispatch_async(dispatch_get_main_queue(), ^{ [ws _previewScript:item]; });
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

#pragma mark - Script for a folder

- (UIMenu *)_scriptMenuForFolder:(MVFolder *)f {
    __weak typeof(self) ws = self;
    MVStore *store = [MVStore shared];
    NSMutableArray *acts = [NSMutableArray array];
    NSString *inherited = f.scriptName.length ? nil : [MVScriptRunner scriptForFolder:f];
    UIAction *none = [UIAction actionWithTitle:(inherited ? [NSString stringWithFormat:@"Theo nhóm (%@)", inherited] : @"Không dùng script")
        image:nil identifier:nil handler:^(id _) { [store setScript:nil forFolder:f]; }];
    if (!f.scriptName.length) none.state = UIMenuElementStateOn;
    [acts addObject:none];
    for (NSString *name in [MVScriptRunner availableScripts]) {
        UIAction *a = [UIAction actionWithTitle:name image:[UIImage systemImageNamed:@"curlybraces"] identifier:nil
            handler:^(id _) { [store setScript:name forFolder:f]; }];
        if ([f.scriptName isEqualToString:name]) a.state = UIMenuElementStateOn;
        [acts addObject:a];
    }
    if (store.isClient) {
        [acts addObject:[UIAction actionWithTitle:@"Chọn file .js…" image:[UIImage systemImageNamed:@"doc.badge.plus"]
            identifier:nil handler:^(id _) { [ws _pickScriptForFolder:f]; }]];
    } else if (![MVScriptRunner availableScripts].count) {
        UIAction *hint = [UIAction actionWithTitle:@"Thêm script trong Cài đặt → CopyHTPN" image:nil identifier:nil handler:^(id _) {}];
        hint.attributes = UIMenuElementAttributesDisabled;
        [acts addObject:hint];
    }
    NSString *title = [MVScriptRunner scriptForFolder:f] ? @"Script khi dán ✓" : @"Script khi dán";
    return [UIMenu menuWithTitle:title image:[UIImage systemImageNamed:@"wand.and.stars"] identifier:nil options:0 children:acts];
}

- (void)_pickScriptForFolder:(MVFolder *)f {
    _scriptFolder = f;
    NSArray *types = @[[UTType typeWithFilenameExtension:@"js"] ?: UTTypeSourceCode, UTTypePlainText, UTTypeData];
    UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:YES];
    p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    MVFolder *f = _scriptFolder;
    _scriptFolder = nil;
    if (!url || !f) return;
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSString *text = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:nil];
    if (scoped) [url stopAccessingSecurityScopedResource];
    if (!text.length) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Không đọc được file" message:@"Cần file văn bản (.js / .txt) dạng UTF-8."
                                                            preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    // SpringBoard stores it in Scripts and attaches it to the folder
    [[MVStore shared] sendCommand:@{ @"op": @"importScript", @"folder": f.uid, @"name": url.lastPathComponent ?: @"script.js", @"text": text }];
    NSString *name = url.lastPathComponent.length ? url.lastPathComponent : @"script.js";
    if (![name.pathExtension.lowercaseString isEqualToString:@"js"]) name = [[name stringByDeletingPathExtension] stringByAppendingPathExtension:@"js"];
    // local copy so it works right away in this panel
    NSString *dir = [MVScriptRunner scriptsDirectory];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    [text writeToFile:[dir stringByAppendingPathComponent:name] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    f.scriptName = name;
    [self _reload];
}

#pragma mark - Sidebar editing (delete / reorder folders)

- (BOOL)tableView:(UITableView *)tv canEditRowAtIndexPath:(NSIndexPath *)ip {
    return tv == _list || [self _folderAtRow:ip.row] != nil;
}

- (UITableViewCellEditingStyle)tableView:(UITableView *)tv editingStyleForRowAtIndexPath:(NSIndexPath *)ip {
    if (tv == _sidebar) return (!_sortMode && [self _folderAtRow:ip.row]) ? UITableViewCellEditingStyleDelete : UITableViewCellEditingStyleNone;
    return _sortItems ? UITableViewCellEditingStyleNone : UITableViewCellEditingStyleDelete;
}

- (BOOL)tableView:(UITableView *)tv shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)ip {
    if (tv == _sidebar && _sortMode) return NO;
    if (tv == _list && _sortItems) return NO;
    return tv == _list || [self _folderAtRow:ip.row] != nil;
}

- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)ip {
    if (tv == _sidebar && style == UITableViewCellEditingStyleDelete) {
        MVFolder *f = [self _folderAtRow:ip.row];
        if (f) [self _confirmDeleteFolder:f];
    }
}

- (void)tableView:(UITableView *)tv willBeginReorderingRowAtIndexPath:(NSIndexPath *)ip {
    [MVStore log:@"reorder begins at row %ld", (long)ip.row];
}
- (void)tableView:(UITableView *)tv didEndReorderingRowAtIndexPath:(NSIndexPath *)ip {
    [MVStore log:@"reorder ended at row %ld", (long)ip.row];
}

- (BOOL)tableView:(UITableView *)tv canMoveRowAtIndexPath:(NSIndexPath *)ip {
    if (tv == _list && _sortItems) return [self _canReorderList];
    if ([self _selecting]) return NO;
    if (tv == _list) return [self _canReorderList];
    return tv == _sidebar && [self _folderAtRow:ip.row] != nil;
}

// Yêu thích, no search: drag a row to put it where you want (the list is ordered by
// the time each item was saved, so moving it gives it a time between its new neighbours)
// Both tabs, no search: Yêu thích is ordered by when each item was saved, Lịch sử by copy time
// (pinned first); moving an item gives it a time between its new neighbours.
- (BOOL)_canReorderList { return !_searchBar.text.length && ![self _filtersActive]; }

- (void)_moveListItemFrom:(NSInteger)from to:(NSInteger)to {
    if (from == to || from < 0 || from >= (NSInteger)_data.count) return;
    NSMutableArray<MVItem *> *order = [_data mutableCopy];
    MVItem *moving = order[from];
    [order removeObjectAtIndex:from];
    to = MIN(MAX(to, 0), (NSInteger)order.count);
    [order insertObject:moving atIndex:to];
    BOOL fav = [self _isFavorites];
    NSDate *(^when)(MVItem *) = ^NSDate *(MVItem *i) { return fav ? (i.favoritedAt ?: i.date) : i.date; };
    // Lịch sử giữ tin ghim trên cùng: chỉ xếp lại trong nhóm cùng trạng thái ghim
    NSMutableArray<MVItem *> *line = [NSMutableArray array];
    for (MVItem *i in order) if (fav || i.pinned == moving.pinned) [line addObject:i];
    NSInteger pos = [line indexOfObject:moving];
    if (pos == NSNotFound || line.count < 2) return;
    // Thời điểm mới từ dưới lên: mỗi tin mới hơn tin ngay dưới ít nhất 1 giây (giữ được cả khi
    // ngày giờ bị làm tròn về giây). Tin nào đã đúng thứ tự thì giữ nguyên, chỉ đổi những tin cần đổi.
    NSMutableDictionary<NSString *, NSDate *> *changes = [NSMutableDictionary dictionary];
    double prev = -DBL_MAX;
    for (NSInteger k = (NSInteger)line.count - 1; k >= 0; k--) {
        MVItem *i = line[k];
        double t = floor(when(i).timeIntervalSinceReferenceDate);
        if (i == moving) t = (k + 1 < (NSInteger)line.count) ? prev + 1 : t;          // ngay trên tin bên dưới
        if (i == moving && k + 1 == (NSInteger)line.count && k > 0) t = MIN(t, floor(when(line[k - 1]).timeIntervalSinceReferenceDate) - 1);  // xuống cuối
        if (prev != -DBL_MAX && t < prev + 1) t = prev + 1;
        if (i == moving || t != floor(when(i).timeIntervalSinceReferenceDate)) changes[i.uid] = [NSDate dateWithTimeIntervalSinceReferenceDate:t];
        prev = t;
    }
    MVStore *store = [MVStore shared];
    for (MVItem *i in line) {
        NSDate *d = changes[i.uid];
        if (!d) continue;
        if (fav) [store setFavoriteDate:d forItem:i]; else [store setDate:d forItem:i];
    }
    [self _reloadListOnly];                                          // số thứ tự và thứ tự mới ngay
}

// Folders can be reordered only next to their siblings (a group among groups,
// a sub-folder inside its own group). Use "Đưa vào nhóm" to change the parent.
- (NSIndexPath *)tableView:(UITableView *)tv targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)from
       toProposedIndexPath:(NSIndexPath *)to {
    if (tv == _list) return to;
    {   // anywhere between "Tất cả" and "+/-" (the level follows where it lands)
        NSInteger r = MIN(MAX(to.row, 1), (NSInteger)_sideRows.count - 2);
        return [NSIndexPath indexPathForRow:r inSection:0];
    }
    MVFolder *moving = [self _folderAtRow:from.row];
    MVFolder *target = [self _folderAtRow:to.row];
    NSString *p1 = moving.parentID ?: @"", *p2 = target.parentID ?: @"";
    if (!target || ![p1 isEqualToString:p2]) return from;
    return to;
}

- (void)tableView:(UITableView *)tv moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    if (tv == _list) { [self _moveListItemFrom:from.row to:to.row]; return; }
    {
        MVFolder *m = [self _folderAtRow:from.row];
        NSIndexPath *dest = to;
        [MVStore log:@"move row %ld -> %ld (%@)", (long)from.row, (long)to.row, m.name];
        __weak typeof(self) ws = self;
        if (m) dispatch_async(dispatch_get_main_queue(), ^{ [ws _dropFolder:m at:dest into:NO]; });
        return;
    }
    MVStore *store = [MVStore shared];
    MVFolder *moving = [self _folderAtRow:from.row];
    MVFolder *target = [self _folderAtRow:to.row];
    if (!moving || !target || moving == target) return;
    NSMutableArray *siblings = [[store childrenOfFolder:[store folderWithID:moving.parentID]] mutableCopy];
    NSUInteger targetIdx = [siblings indexOfObject:target];
    [siblings removeObject:moving];
    if (targetIdx == NSNotFound) return;
    NSUInteger insertAt = MIN(targetIdx, siblings.count);
    [siblings insertObject:moving atIndex:insertAt];
    [store orderFolders:siblings];
    [self _rebuildSidebarRows];
}

#pragma mark - Swipe actions (item list)

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (tv != _list || _selectItems) return nil;
    MVItem *i = _data[ip.row];
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
        title:@"Xoá" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            [[MVStore shared] deleteItem:i]; done(YES);
        }];
    if ([self _isFavorites]) {
        UIContextualAction *out = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
            title:@"Bỏ thích" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
                [[MVStore shared] moveItem:i toFolder:nil]; done(YES);
            }];
        out.backgroundColor = UIColor.systemGrayColor;
        UIContextualAction *edit = [self _editActionFor:i];
        return [UISwipeActionsConfiguration configurationWithActions:(edit ? @[del, out, edit] : @[del, out])];
    }
    UIContextualAction *pin = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
        title:(i.pinned ? @"Bỏ ghim" : @"Ghim") handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            [[MVStore shared] togglePin:i]; done(YES);
        }];
    pin.backgroundColor = UIColor.systemOrangeColor;
    UIContextualAction *edit = [self _editActionFor:i];
    return [UISwipeActionsConfiguration configurationWithActions:(edit ? @[del, pin, edit] : @[del, pin])];
}

- (UIContextualAction *)_editActionFor:(MVItem *)item {
    if (item.type == MVItemTypeImage) return nil;
    __weak typeof(self) ws = self;
    UIContextualAction *edit = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
        title:@"Sửa" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            done(YES);
            [ws _editItem:item];
        }];
    edit.backgroundColor = UIColor.systemBlueColor;
    return edit;
}

- (void)_editItem:(MVItem *)item {
    [MVEditSession editItem:item hostWindow:self.view.window presenter:self.navigationController];
}

// Swipe right in Lịch sử: save to a folder
- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (tv != _list || [self _isFavorites] || _selectItems) return nil;
    MVItem *i = _data[ip.row];
    __weak typeof(self) ws = self;
    UIContextualAction *save = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
        title:@"⭐ Lưu" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            done(YES);
            [ws _pickFolderForItem:i fromView:v];
        }];
    save.backgroundColor = UIColor.systemYellowColor;
    if (i.isBundle) return [UISwipeActionsConfiguration configurationWithActions:@[save]];
    UIContextualAction *gather = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
        title:@"📦 Gom" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            done(YES);
            [ws _gatherItem:i fromView:v];
        }];
    gather.backgroundColor = UIColor.systemTealColor;
    return [UISwipeActionsConfiguration configurationWithActions:@[save, gather]];
}

// Từ khoá riêng của thư mục: tin có các từ này được gợi ý vào thư mục khi bấm Gom / Tự xếp
- (void)_editKeywords:(MVFolder *)f {
    NSArray *cur = [MVAutoSort keywordsForFolder:f];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Từ khoá · %@", f.name]
        message:@"Mỗi từ cách nhau dấu phẩy.\nVd: Nhuệ Giang, Bưu điện Hà Đông, chợ Hà Đông\nTin có các từ này sẽ được gợi ý vào thư mục này (không cần gõ dấu)."
        preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *t) {
        t.text = [cur componentsJoinedByString:@", "];
        t.placeholder = @"từ 1, từ 2, …";
        t.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(id _) {
        NSMutableArray *w = [NSMutableArray array];
        for (NSString *p in [a.textFields.firstObject.text componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@",;\n"]]) {
            NSString *x = [p stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (x.length >= 2 && ![w containsObject:x]) [w addObject:x];
        }
        [MVAutoSort saveKeywords:w forFolder:f];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

#pragma mark - Long-press menus

- (UIContextMenuConfiguration *)tableView:(UITableView *)tv contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)ip point:(CGPoint)pt {
    __weak typeof(self) ws = self;

    if ([self _selecting]) return nil;
    if (tv == _list && [self _inKho]) return nil;                      // kho: giữ lâu = xem tin gốc
    // Sidebar folder: rename / delete
    if (tv == _sidebar) {
        MVFolder *f = [self _folderAtRow:ip.row];
        if (!f || tv.isEditing) return nil;
        return [UIContextMenuConfiguration configurationWithIdentifier:ip previewProvider:nil
            actionProvider:^UIMenu *(NSArray *s) {
                MVStore *store = [MVStore shared];
                NSMutableArray *menu = [NSMutableArray array];
                BOOL starred = MVIsStar(f);
                [menu addObject:[UIAction actionWithTitle:starred ? @"Bỏ ⭐ hay dùng" : @"⭐ Đánh dấu hay dùng" image:[UIImage systemImageNamed:starred ? @"star.slash" : @"star.fill"]
                    identifier:nil handler:^(id _) { MVToggleStar(f); __strong typeof(ws) s2 = ws; [s2->_sidebar reloadData]; }]];
                [menu addObject:[UIAction actionWithTitle:@"Đổi tên" image:[UIImage systemImageNamed:@"pencil"]
                    identifier:nil handler:^(id _) { [ws _promptFolderName:f completion:nil]; }]];
                NSUInteger kwn = [MVAutoSort keywordsForFolder:f].count;
                [menu addObject:[UIAction actionWithTitle:(kwn ? [NSString stringWithFormat:@"Từ khoá… (%lu)", (unsigned long)kwn] : @"Từ khoá…")
                    image:[UIImage systemImageNamed:@"tag"] identifier:nil handler:^(id _) { [ws _editKeywords:f]; }]];
                BOOL isChild = f.parentID && [store folderWithID:f.parentID];
                BOOL isGroup = [store childrenOfFolder:f].count > 0;
                if (!isChild) {
                    [menu addObject:[UIAction actionWithTitle:@"Thư mục con mới…" image:[UIImage systemImageNamed:@"folder.badge.plus"]
                        identifier:nil handler:^(id _) {
                            [MVExpanded() addObject:f.uid];
                            [ws _promptFolderName:nil parent:f completion:^(MVFolder *nf) { gLastFolderID = nf.uid; [ws _reload]; }];
                        }]];
                }
                if (!isGroup) {
                    // put this folder inside a group (or take it out)
                    NSMutableArray *targets = [NSMutableArray array];
                    for (MVFolder *g in [store childrenOfFolder:nil]) {
                        if (g == f) continue;
                        UIAction *a = [UIAction actionWithTitle:g.name image:[UIImage systemImageNamed:@"folder"] identifier:nil
                            handler:^(id _) { [MVExpanded() addObject:g.uid]; [store setParent:g forFolder:f]; }];
                        if ([f.parentID isEqualToString:g.uid]) a.state = UIMenuElementStateOn;
                        [targets addObject:a];
                    }
                    [targets addObject:[UIAction actionWithTitle:@"Nhóm mới…" image:[UIImage systemImageNamed:@"folder.badge.plus"]
                        identifier:nil handler:^(id _) {
                            [ws _promptFolderName:nil parent:nil completion:^(MVFolder *g) {
                                [MVExpanded() addObject:g.uid]; [store setParent:g forFolder:f];
                            }];
                        }]];
                    if (isChild) {
                        [targets addObject:[UIAction actionWithTitle:@"Ra ngoài (cấp trên cùng)" image:[UIImage systemImageNamed:@"arrow.up.left"]
                            identifier:nil handler:^(id _) { [store setParent:nil forFolder:f]; }]];
                    }
                    [menu addObject:[UIMenu menuWithTitle:@"Đưa vào nhóm" image:[UIImage systemImageNamed:@"folder.fill.badge.plus"]
                                               identifier:nil options:0 children:targets]];
                }
                if (!isChild) {
                    NSMutableArray *colors = [NSMutableArray array];
                    UIAction *autoC = [UIAction actionWithTitle:@"Tự động" image:nil identifier:nil
                        handler:^(id _) { [store setColorIndex:-1 forFolder:f]; }];
                    if (f.colorIndex < 0) autoC.state = UIMenuElementStateOn;
                    [colors addObject:autoC];
                    for (NSInteger k = 0; k < 8; k++) {
                        UIImage *dotImg = [[UIImage systemImageNamed:@"circle.fill"] imageWithTintColor:MVGroupColor(k) renderingMode:UIImageRenderingModeAlwaysOriginal];
                        UIAction *a = [UIAction actionWithTitle:MVGroupColorNames()[k] image:dotImg identifier:nil
                            handler:^(id _) { [store setColorIndex:k forFolder:f]; }];
                        if (f.colorIndex == k) a.state = UIMenuElementStateOn;
                        [colors addObject:a];
                    }
                    UIImage *cur = [[UIImage systemImageNamed:@"paintpalette"] imageWithTintColor:([store colorForFolderID:f.uid] ?: UIColor.whiteColor) renderingMode:UIImageRenderingModeAlwaysOriginal];
                    [menu addObject:[UIMenu menuWithTitle:@"Đổi màu" image:cur identifier:nil options:0 children:colors]];
                }
                [menu addObject:[ws _scriptMenuForFolder:f]];
                [menu addObject:[UIAction actionWithTitle:@"Chuyển tin sang thư mục khác…" image:[UIImage systemImageNamed:@"arrow.right.doc.on.clipboard"]
                    identifier:nil handler:^(id _) { [ws _transferFromFolder:f fromView:tv]; }]];
                [menu addObject:[UIAction actionWithTitle:@"Sao lưu / gửi thư mục này" image:[UIImage systemImageNamed:@"square.and.arrow.up"]
                    identifier:nil handler:^(id _) { [ws _shareFolder:f]; }]];
                if (!isChild) {
                    [menu addObject:[UIAction actionWithTitle:(f.locked ? @"Bỏ khoá" : @"Khoá bằng mã")
                        image:[UIImage systemImageNamed:(f.locked ? @"lock.open" : @"lock")] identifier:nil handler:^(id _) {
                            if (!gLockPIN) {
                                UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Chưa đặt mã khoá"
                                    message:@"Vào Cài đặt → CopyHTPN → Khoá thư mục, nhập mã (VD 4 số) rồi quay lại khoá thư mục."
                                    preferredStyle:UIAlertControllerStyleAlert];
                                [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
                                [ws presentViewController:a animated:YES completion:nil];
                                return;
                            }
                            if (f.locked && ![MVUnlocked() containsObject:f.uid]) {
                                [ws _askPINFor:f then:^{ [store setLocked:NO forFolder:f]; }];
                            } else {
                                [store setLocked:!f.locked forFolder:f];
                                if (f.locked) { [MVUnlocked() removeObject:f.uid]; gLastFolderID = nil; [ws _reload]; }
                            }
                        }]];
                }
                UIAction *del = [UIAction actionWithTitle:(isGroup ? @"Xoá nhóm" : @"Xoá thư mục") image:[UIImage systemImageNamed:@"trash"]
                    identifier:nil handler:^(id _) { [ws _confirmDeleteFolder:f]; }];
                del.attributes = UIMenuElementAttributesDestructive;
                [menu addObject:del];
                return [UIMenu menuWithTitle:f.name children:menu];
            }];
    }

    // Item: copy / save to folder / pin / delete
    MVItem *item = _data[ip.row];
    BOOL fav = [self _isFavorites];
    // photos: long-press shows the photo big (tap it to open the viewer)
    UIContextMenuContentPreviewProvider preview = nil;
    if (item.type == MVItemTypeImage) {
        preview = ^UIViewController *{
            UIImage *img = [[MVStore shared] fullImageForItem:item index:0] ?: item.image;
            if (!img) return nil;
            UIViewController *vc = [UIViewController new];
            UIImageView *iv = [[UIImageView alloc] initWithImage:img];
            iv.contentMode = UIViewContentModeScaleAspectFit;
            iv.backgroundColor = UIColor.blackColor;
            vc.view = iv;
            CGFloat w = UIScreen.mainScreen.bounds.size.width - 40;
            CGFloat h = img.size.width > 0 ? w * img.size.height / img.size.width : w;
            vc.preferredContentSize = CGSizeMake(w, MIN(h, UIScreen.mainScreen.bounds.size.height * 0.6));
            return vc;
        };
        [[MVStore shared] requestFullImagesForItem:item];
    }
    return [UIContextMenuConfiguration configurationWithIdentifier:ip previewProvider:preview
        actionProvider:^UIMenu *(NSArray *s) {
            UIAction *copy = [UIAction actionWithTitle:@"Sao chép" image:[UIImage systemImageNamed:@"doc.on.doc"]
                identifier:nil handler:^(id _) { [[MVStore shared] copyItemToPasteboard:item]; }];

            MVStore *store = [MVStore shared];
            UIAction *(^folderAction)(MVFolder *, NSString *) = ^UIAction *(MVFolder *f, NSString *title) {
                UIAction *a = [UIAction actionWithTitle:title image:[UIImage systemImageNamed:@"folder"]
                    identifier:nil handler:^(id _) { [store moveItem:item toFolder:f]; }];
                if ([item.folderID isEqualToString:f.uid]) a.state = UIMenuElementStateOn;
                return a;
            };
            NSMutableArray *folderActions = [NSMutableArray array];
            for (MVFolder *top in [store childrenOfFolder:nil]) {
                NSArray *subs = [store childrenOfFolder:top];
                if (!subs.count) { [folderActions addObject:folderAction(top, top.name)]; continue; }
                NSMutableArray *inner = [NSMutableArray array];
                for (MVFolder *c in subs) [inner addObject:folderAction(c, c.name)];
                [inner addObject:folderAction(top, [NSString stringWithFormat:@"%@ (chung)", top.name])];
                [folderActions addObject:[UIMenu menuWithTitle:top.name image:[UIImage systemImageNamed:@"folder.fill"]
                                                    identifier:nil options:0 children:inner]];
            }
            NSArray *stars = MVStarFolders();
            if (stars.count) {
                NSMutableArray *sa = [NSMutableArray array];
                for (MVFolder *f in stars) {
                    UIAction *a = folderAction(f, f.name);
                    a.image = [UIImage systemImageNamed:@"star.fill"];
                    [sa addObject:a];
                }
                [folderActions insertObject:[UIMenu menuWithTitle:@"⭐ Hay dùng" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:sa] atIndex:0];
            }
            MVFolder *sug = [store suggestedFolderForItem:item];
            if (sug && ![sug.uid isEqualToString:item.folderID]) {
                UIAction *a = [UIAction actionWithTitle:[@"Gợi ý: " stringByAppendingString:sug.name]
                    image:[UIImage systemImageNamed:@"sparkles"] identifier:nil handler:^(id _) { [store moveItem:item toFolder:sug]; }];
                [folderActions insertObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil
                    options:UIMenuOptionsDisplayInline children:@[a]] atIndex:0];
            }
            [folderActions addObject:[UIAction actionWithTitle:@"Thư mục mới…"
                image:[UIImage systemImageNamed:@"folder.badge.plus"] identifier:nil handler:^(id _) {
                    [ws _promptFolderName:nil completion:^(MVFolder *f) { [[MVStore shared] moveItem:item toFolder:f]; }];
                }]];
            NSString *moveTitle = item.folderID ? @"Chuyển thư mục" : @"Lưu vào Yêu thích";
            UIMenu *move = [UIMenu menuWithTitle:moveTitle image:[UIImage systemImageNamed:@"star"]
                                      identifier:nil options:0 children:folderActions];

            NSMutableArray *children = [NSMutableArray arrayWithObject:copy];
            [children addObject:[UIAction actionWithTitle:(item.title.length ? @"Đổi tên" : @"Đặt tên")
                image:[UIImage systemImageNamed:@"tag"] identifier:nil handler:^(id _) { [ws _nameItem:item]; }]];
            if (item.type != MVItemTypeImage) {
                [children addObject:[UIAction actionWithTitle:@"Sửa nội dung" image:[UIImage systemImageNamed:@"square.and.pencil"]
                    identifier:nil handler:^(id _) { [ws _editItem:item]; }]];
            }
            [children addObject:move];
            if (!item.isBundle) {
                UIView *cellView3 = [tv cellForRowAtIndexPath:ip];
                [children addObject:[UIAction actionWithTitle:(item.type == MVItemTypeImage ? @"Gom với tin chữ vào thư mục…" : @"Gom tin + ảnh vào thư mục…")
                    image:[UIImage systemImageNamed:@"square.stack.3d.down.right"] identifier:nil handler:^(id _) {
                        dispatch_async(dispatch_get_main_queue(), ^{ [ws _gatherItem:item fromView:cellView3 ?: ws.view]; });
                    }]];
            }
            if ([MVScriptRunner scriptForItem:item]) {
                [children insertObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[
                    [UIAction actionWithTitle:@"Xem trước bản random" image:[UIImage systemImageNamed:@"wand.and.stars"]
                        identifier:nil handler:^(id _) { [ws _previewScript:item]; }],
                    [UIAction actionWithTitle:@"Dán bản gốc" image:[UIImage systemImageNamed:@"doc.plaintext"]
                        identifier:nil handler:^(id _) { [ws _finishPick:item text:item.text]; }]]] atIndex:0];
            }
            if (item.imageCount) {
                UIView *cellView2 = [tv cellForRowAtIndexPath:ip];
                [children insertObject:[UIAction actionWithTitle:@"Chia sẻ ảnh…" image:[UIImage systemImageNamed:@"square.and.arrow.up"]
                    identifier:nil handler:^(id _) { [ws _shareItem:item fromView:cellView2]; }] atIndex:1];
                [children insertObject:[UIAction actionWithTitle:@"Xem ảnh lớn" image:[UIImage systemImageNamed:@"photo.on.rectangle.angled"]
                    identifier:nil handler:^(id _) { [MVImageViewer presentForItem:item from:ws]; }] atIndex:1];
                [children insertObject:[UIAction actionWithTitle:@"🖼 Đóng dấu ảnh" image:nil
                    identifier:nil handler:^(id _) { [MVWatermarkController presentForItem:item from:ws]; }] atIndex:MIN((NSUInteger)2, children.count)];
                if (item.imageCount > 1) {
                    UIAction *trim = [UIAction actionWithTitle:@"Xoá bớt ảnh…" image:[UIImage systemImageNamed:@"photo.badge.minus"]
                        identifier:nil handler:^(id _) { [MVImageTrimController presentForItem:item from:ws]; }];
                    trim.attributes = UIMenuElementAttributesDestructive;
                    [children insertObject:trim atIndex:MIN((NSUInteger)3, children.count)];
                }
            }
            if ([ws _canReorderList]) {
                [children addObject:[UIAction actionWithTitle:@"Đưa lên đầu" image:[UIImage systemImageNamed:@"arrow.up.to.line"]
                    identifier:nil handler:^(id _) {
                        __strong typeof(ws) s = ws;
                        NSUInteger k = [s->_data indexOfObject:item];
                        if (k != NSNotFound) [s _moveListItemFrom:k to:0];
                    }]];
                [children addObject:[UIAction actionWithTitle:@"Di chuyển lên / xuống…" image:[UIImage systemImageNamed:@"arrow.up.arrow.down"]
                    identifier:nil handler:^(id _) {
                        __strong typeof(ws) s = ws;
                        NSUInteger k = [s->_data indexOfObject:item];
                        if (k == NSNotFound) return;
                        NSIndexPath *ip2 = [NSIndexPath indexPathForRow:k inSection:0];
                        dispatch_async(dispatch_get_main_queue(), ^{ [s _moveItemSheet:item fromView:[s->_list cellForRowAtIndexPath:ip2]]; });
                    }]];
            }
            if (item.type != MVItemTypeImage) [children addObject:[ws _phoneMenuFor:item]];
            [children addObject:[UIAction actionWithTitle:(item.note.length ? @"Sửa ghi chú" : @"Ghi chú riêng")
                image:[UIImage systemImageNamed:@"note.text"] identifier:nil handler:^(id _) { [ws _noteItem:item]; }]];
            NSMutableArray *more = [NSMutableArray array];
            UIView *cellView = [tv cellForRowAtIndexPath:ip];
            if (item.isBundle) {
                [more addObject:[UIAction actionWithTitle:@"Chỉ copy ảnh" image:[UIImage systemImageNamed:@"photo.on.rectangle"]
                    identifier:nil handler:^(id _) { [[MVStore shared] copyImagesOfItem:item]; }]];
                [more addObject:[UIAction actionWithTitle:@"Chỉ copy chữ" image:[UIImage systemImageNamed:@"text.alignleft"]
                    identifier:nil handler:^(id _) { [UIPasteboard generalPasteboard].string = item.text ?: @"";
                        if ([MVStore shared].isClient) [[MVStore shared] syncChangeCount]; }]];
                if (fav) [more addObject:[UIAction actionWithTitle:@"Gộp thêm ảnh…" image:[UIImage systemImageNamed:@"photo.badge.plus"]
                    identifier:nil handler:^(id _) { [ws _attachFor:item fromView:cellView]; }]];
                [more addObject:[UIAction actionWithTitle:@"Bỏ ảnh khỏi tin (thành mục riêng)" image:[UIImage systemImageNamed:@"rectangle.split.2x1"]
                    identifier:nil handler:^(id _) { [[MVStore shared] detachImagesFrom:item]; }]];
            } else if (fav && item.type == MVItemTypeImage) {   // bundles are made in Yêu thích only
                [more addObject:[UIAction actionWithTitle:@"Gộp vào tin chữ…" image:[UIImage systemImageNamed:@"rectangle.stack.badge.plus"]
                    identifier:nil handler:^(id _) { [ws _attachFor:item fromView:cellView]; }]];
            } else if (fav && item.type != MVItemTypeImage) {
                [more addObject:[UIAction actionWithTitle:@"Gộp ảnh vào tin…" image:[UIImage systemImageNamed:@"photo.badge.plus"]
                    identifier:nil handler:^(id _) { [ws _attachFor:item fromView:cellView]; }]];
            }
            if (item.type != MVItemTypeImage && item.templateFields.count) {
                [more addObject:[UIAction actionWithTitle:@"Copy nguyên mẫu" image:[UIImage systemImageNamed:@"curlybraces"]
                    identifier:nil handler:^(id _) { [[MVStore shared] copyItemToPasteboard:item]; }]];
            }
            [more addObject:[UIAction actionWithTitle:(item.shortcut.length ? [NSString stringWithFormat:@"Cụm dán nhanh: %@", item.shortcut] : @"Cụm từ dán nhanh…")
                image:[UIImage systemImageNamed:@"bolt"] identifier:nil handler:^(id _) { [ws _shortcutItem:item]; }]];
            [children addObject:[UIMenu menuWithTitle:@"Thêm" image:[UIImage systemImageNamed:@"ellipsis.circle"]
                                           identifier:nil options:0 children:more]];
            if (item.folderID) {
                [children addObject:[UIAction actionWithTitle:@"Bỏ khỏi Yêu thích" image:[UIImage systemImageNamed:@"star.slash"]
                    identifier:nil handler:^(id _) { [[MVStore shared] moveItem:item toFolder:nil]; }]];
            }
            if (!fav) {
                [children addObject:[UIAction actionWithTitle:(item.pinned ? @"Bỏ ghim" : @"Ghim lên đầu")
                    image:[UIImage systemImageNamed:@"pin"] identifier:nil
                    handler:^(id _) { [[MVStore shared] togglePin:item]; }]];
            }
            [children addObject:[UIAction actionWithTitle:@"Chọn nhiều" image:[UIImage systemImageNamed:@"checkmark.circle"]
                identifier:nil handler:^(id _) { [ws _beginSelectItems:item]; }]];
            UIAction *del = [UIAction actionWithTitle:@"Xoá" image:[UIImage systemImageNamed:@"trash"]
                identifier:nil handler:^(id _) { [[MVStore shared] deleteItem:item]; }];
            del.attributes = UIMenuElementAttributesDestructive;
            [children addObject:del];
            return [UIMenu menuWithTitle:@"" children:children];
        }];
}

#pragma mark - Long-press preview (dark background instead of iOS's white platter)

- (UITargetedPreview *)_previewIn:(UITableView *)tv configuration:(UIContextMenuConfiguration *)config {
    NSIndexPath *ip = (NSIndexPath *)config.identifier;
    if (![ip isKindOfClass:NSIndexPath.class]) return nil;
    UITableViewCell *cell = [tv cellForRowAtIndexPath:ip];
    if (!cell) return nil;
    UIPreviewParameters *p = [UIPreviewParameters new];
    p.backgroundColor = (tv == _sidebar) ? MVColorSidebar : MVColorCard;
    p.visiblePath = [UIBezierPath bezierPathWithRoundedRect:cell.bounds cornerRadius:12];
    return [[UITargetedPreview alloc] initWithView:cell parameters:p];
}

- (void)tableView:(UITableView *)tv willPerformPreviewActionForMenuWithConfiguration:(UIContextMenuConfiguration *)config
        animator:(id<UIContextMenuInteractionCommitAnimating>)animator {
    NSIndexPath *ip = (NSIndexPath *)config.identifier;
    if (tv != _list || ![ip isKindOfClass:NSIndexPath.class] || ip.row >= (NSInteger)_data.count) return;
    MVItem *item = _data[ip.row];
    if (!item.imageCount) return;
    __weak typeof(self) ws = self;
    [animator addCompletion:^{ [MVImageViewer presentForItem:item from:ws]; }];
}

- (UITargetedPreview *)tableView:(UITableView *)tv previewForHighlightingContextMenuWithConfiguration:(UIContextMenuConfiguration *)config {
    return [self _previewIn:tv configuration:config];
}

- (UITargetedPreview *)tableView:(UITableView *)tv previewForDismissingContextMenuWithConfiguration:(UIContextMenuConfiguration *)config {
    return [self _previewIn:tv configuration:config];
}

#pragma mark - Drag & drop (item -> folder in the sidebar)

- (NSArray<UIDragItem *> *)tableView:(UITableView *)tv itemsForBeginningDragSession:(id<UIDragSession>)session atIndexPath:(NSIndexPath *)ip {
    if (tv == _sidebar) {
        // folders: drag to change their order (or drop onto a group to put them inside)
        MVFolder *f = [self _folderAtRow:ip.row];
        if (!f || tv.isEditing) return @[];
        UIDragItem *d = [[UIDragItem alloc] initWithItemProvider:[NSItemProvider new]];
        d.localObject = f;
        return @[d];
    }
    if (tv != _list) return @[];
    MVItem *item = _data[ip.row];
    NSItemProvider *p = item.text ? [[NSItemProvider alloc] initWithObject:item.text] : [NSItemProvider new];
    UIDragItem *d = [[UIDragItem alloc] initWithItemProvider:p];
    d.localObject = item;
    return @[d];
}

- (UIDragPreviewParameters *)tableView:(UITableView *)tv dragPreviewParametersForRowAtIndexPath:(NSIndexPath *)ip {
    UIDragPreviewParameters *p = [UIDragPreviewParameters new];
    p.backgroundColor = tv == _sidebar ? MVColorSidebar : MVColorCard;
    UITableViewCell *c = [tv cellForRowAtIndexPath:ip];
    if (c) p.visiblePath = [UIBezierPath bezierPathWithRoundedRect:c.bounds cornerRadius:10];
    return p;
}

- (BOOL)tableView:(UITableView *)tv canHandleDropSession:(id<UIDropSession>)session {
    if (tv == _list) return [session.localDragSession.items.firstObject.localObject isKindOfClass:MVItem.class] && [self _canReorderList];
    return tv == _sidebar && session.localDragSession != nil;
}

- (UITableViewDropProposal *)tableView:(UITableView *)tv dropSessionDidUpdate:(id<UIDropSession>)session
                withDestinationIndexPath:(NSIndexPath *)ip {
    id obj = session.localDragSession.items.firstObject.localObject;
    if (tv == _list) // reorder inside the list
        return [[UITableViewDropProposal alloc] initWithDropOperation:UIDropOperationMove intent:UITableViewDropIntentInsertAtDestinationIndexPath];
    if ([obj isKindOfClass:MVFolder.class]) {
        // a folder goes between rows; where it lands decides its level (inside a group or not)
        return [[UITableViewDropProposal alloc] initWithDropOperation:UIDropOperationMove intent:UITableViewDropIntentInsertAtDestinationIndexPath];
    }
    BOOL onFolder = ip && [self _folderAtRow:ip.row] != nil;
    return [[UITableViewDropProposal alloc] initWithDropOperation:(onFolder ? UIDropOperationMove : UIDropOperationForbidden)
                                                           intent:UITableViewDropIntentInsertIntoDestinationIndexPath];
}

- (void)tableView:(UITableView *)tv performDropWithCoordinator:(id<UITableViewDropCoordinator>)co {
    id obj = co.session.localDragSession.items.firstObject.localObject;
    if (tv == _list) {
        NSUInteger from = [_data indexOfObject:obj];
        if ([obj isKindOfClass:MVItem.class] && from != NSNotFound && co.destinationIndexPath)
            [self _moveListItemFrom:from to:MIN(co.destinationIndexPath.row, (NSInteger)_data.count - 1)];
        return;
    }
    if ([obj isKindOfClass:MVFolder.class]) {
        [self _dropFolder:obj at:co.destinationIndexPath into:(co.proposal.intent == UITableViewDropIntentInsertIntoDestinationIndexPath)];
        return;
    }
    MVFolder *f = co.destinationIndexPath ? [self _folderAtRow:co.destinationIndexPath.row] : nil;
    if ([obj isKindOfClass:MVItem.class] && f) {
        [[MVStore shared] moveItem:obj toFolder:f];
        [[UIImpactFeedbackGenerator new] impactOccurred];
    }
}

// Folder dropped in the sidebar. `into` = dropped onto a row (put inside that group),
// otherwise it goes between rows: it takes the place there, and the level of that place
// (inside a group or top level).
- (void)_dropFolder:(MVFolder *)m at:(NSIndexPath *)ip into:(BOOL)into {
    MVStore *store = [MVStore shared];
    m = [store folderWithID:m.uid] ?: m;   // the live object
    [MVStore log:@"drop folder %@ at row %ld into=%d", m.name, (long)(ip ? ip.row : -1), into];
    BOOL isGroup = [store childrenOfFolder:m].count > 0;
    MVFolder *target = ip ? [self _folderAtRow:ip.row] : nil;

    if (into && target && target != m) {
        MVFolder *group = target.parentID ? [store folderWithID:target.parentID] : target;
        if (!isGroup && group != m && ![m.parentID isEqualToString:group.uid]) {
            [MVExpanded() addObject:group.uid];
            [store setParent:group forFolder:m];
            [[UIImpactFeedbackGenerator new] impactOccurred];
            [self _reload];
            return;
        }
    }

    // rows as they'd be without the moved folder, then where it lands
    NSMutableArray *rows = [_sideRows mutableCopy];
    NSUInteger at = [rows indexOfObject:m];
    if (at != NSNotFound) {
        [rows removeObjectAtIndex:at];
        if (isGroup) for (MVFolder *c in [store childrenOfFolder:m]) [rows removeObject:c];
    }
    NSInteger r = ip ? ip.row : (NSInteger)rows.count - 1;
    r = MIN(MAX(r, 1), (NSInteger)rows.count - 1);   // between "Tất cả" and "+/-"
    id next = rows[r];
    id prev = rows[r - 1];
    MVFolder *nextF = [next isKindOfClass:MVFolder.class] ? next : nil;
    MVFolder *prevF = [prev isKindOfClass:MVFolder.class] ? prev : nil;

    // level of the new place
    NSString *newParent = nil;
    if (!isGroup) {
        if (nextF.parentID) newParent = nextF.parentID;                         // above a sub-folder: same group
        else if (prevF.parentID && !nextF) newParent = prevF.parentID;          // after the last sub-folder, before "+/-"
        else if (prevF && !prevF.parentID && nextF.parentID) newParent = prevF.uid;
    }
    if (![newParent ?: @"" isEqualToString:m.parentID ?: @""]) {
        [store setParent:[store folderWithID:newParent] forFolder:m];
        if (newParent) [MVExpanded() addObject:newParent];
    }

    // order among the folders of that level
    NSMutableArray *siblings = [[store childrenOfFolder:[store folderWithID:newParent]] mutableCopy];
    [siblings removeObject:m];
    NSUInteger before = NSNotFound;
    if (nextF && [nextF.parentID ?: @"" isEqualToString:newParent ?: @""]) before = [siblings indexOfObject:nextF];
    else if (!newParent && nextF.parentID) before = [siblings indexOfObject:[store folderWithID:nextF.parentID]];
    if (before == NSNotFound) {
        // after prev (or prev's group) at this level
        MVFolder *anchor = prevF;
        if (anchor && ![anchor.parentID ?: @"" isEqualToString:newParent ?: @""]) anchor = [store folderWithID:anchor.parentID];
        NSUInteger k = anchor ? [siblings indexOfObject:anchor] : NSNotFound;
        before = k == NSNotFound ? (newParent ? siblings.count : 0) : k + 1;
        if (!anchor && !newParent) before = 0;
    }
    [siblings insertObject:m atIndex:MIN(before, siblings.count)];
    [MVStore log:@"  -> parent %@, position %lu of %lu", [store folderWithID:newParent].name ?: @"(ngoài cùng)", (unsigned long)MIN(before, siblings.count - 1) + 1, (unsigned long)siblings.count];
    [store orderFolders:siblings];
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [self _reload];
}
@end
