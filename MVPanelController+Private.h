// Phần dùng chung giữa MVPanelController.m và các file MVPanelController+*.m (chỉ import trong các file đó).
// Biến instance, hằng số, biến toàn cục và khai báo method nội bộ của bảng CopyHTPN.
#pragma once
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
#import "MVCompactCard.h"

static const NSInteger kTabHistory = 0;
static const NSInteger kTabFavorites = 1;
typedef struct { unsigned int bg, border, fg; } MVTint;
static const MVTint kTintBlue   = { 0x0B1E3A, 0x2F6FE0, 0x6AA3FF };
static const MVTint kTintTeal   = { 0x0F2E2A, 0x1D8F7E, 0x3FE0C5 };
static const MVTint kTintOrange = { 0x2B1606, 0xD9772A, 0xFFA45C };
static const MVTint kTintGold   = { 0x2A2305, 0xCFAE2A, 0xF3D257 };
static const MVTint kTintRed    = { 0x2A0B10, 0xC23A4E, 0xFF6B80 };
static const MVTint kTintChipOff = { 0x161618, 0x3A3A3E, 0xD0D0D4 };

extern NSString    *gLastFolderID;
extern BOOL         gSidebarHidden;
extern NSInteger gSidebarAlign;
BOOL MVIsStar(MVFolder *f);
void MVToggleStar(MVFolder *f);
NSArray<MVFolder *> *MVStarFolders(void);
extern NSString *gLockPIN;
NSMutableSet<NSString *> *MVUnlocked(void);
NSMutableDictionary<NSString *, NSString *> *MVFieldMemory(void);
UIColor *MVHex(unsigned int h);
void MVStyleTile(UIButton *b, MVTint t, CGFloat radius);
UIButton *MVTileButton(NSString *symbol, NSString *title, MVTint t);
NSMutableSet<NSString *> *MVExpanded(void);
extern BOOL gAutoPair;
extern BOOL gPairAll;
extern NSSet<NSString *> *gPairFolders;
extern NSInteger gSearchKeyboard;
extern BOOL (^gSearchHandoff)(NSInteger tab, NSString *folderID);
NSString *MVFold(NSString *s);
NSString *MVStripFolderPrefix(NSString *name);

// bảng xem trước Tự gộp (MVPanelController+Compact.m)
@interface MVMergePreview : UITableViewController
@property (nonatomic, copy) NSArray<NSDictionary *> *plan;      // {t, imgs, dup, folder}
@property (nonatomic, copy) NSArray<NSDictionary *> *issues;    // {folder, uid, desc}
@property (nonatomic, copy) NSString *scopeName;
@property (nonatomic) BOOL history;                              // Lịch sử: không có tuỳ chọn tự xếp
@property (nonatomic, copy) void (^onMerge)(NSArray<NSDictionary *> *chosen, BOOL autoSort);
@property (nonatomic, copy) void (^onIssue)(NSDictionary *issue);
@end

@interface MVPanelController () {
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
    NSMutableArray<NSString *> *_fFolderIDs;      // tìm trong Yêu thích: chỉ các thư mục này (kể cả thư mục con)
    NSInteger _fKind;                     // 🎨 Lọc căn: bit0 Nguyên căn, bit1 Chung cư (0 / 3 = không lọc)
    NSMutableSet<NSNumber *> *_fBeds;     // số phòng ngủ (4 = 4+)
    UIButton *_fSheetBtn;
    NSDictionary<NSString *, NSString *> *_pairOf;   // uid -> uid tin cùng cặp (chữ ↔ ảnh)
    NSSet<NSString *> *_issueUIDs;                  // tin ở chỗ lệch cặp (viền đỏ)
    id _kbObserver;
    NSArray<UIButton *> *_tabButtons;
    UIStackView *_tabBar;
    NSMutableSet<NSString *> *_khoExpanded;   // căn kho đang mở tin gốc (giữ lâu)
    NSDictionary<NSString *, NSArray *> *_khoPhotos;
    BOOL _kbShown;
    // giao diện gọn
    UIButton *_folderBtn;                     // thư mục đang xem trên thanh tiêu đề
    UIScrollView *_pinsScroll;                // 3 thư mục hay dùng + thư mục con
    UIView *_pinsRow;
    UIView *_searchRow;                       // hàng ô tìm (đầu bảng 2 hàng: chỉ hiện khi đang tìm)                         // hàng chứa _pinsScroll + 3 nút ⤒ ½ ⤓
    UIStackView *_jumpStack;
    UIStackView *_pinsStack;
    UIButton *_compactAllBtn;
    UIView *_quickRow;                         // hàng nút tắt (Kho · Sổ khách…) trên hàng NC/CC
    UIScrollView *_quickScroll;
    UIStackView *_quickStack;
    NSMutableDictionary<NSString *, NSNumber *> *_photoMode;            // uid -> 1 chọn cả ảnh · 2 chọn từng ảnh
    NSMutableDictionary<NSString *, NSMutableArray<NSNumber *> *> *_photoPicked;   // uid -> ảnh đã tick (thứ tự dán)
    NSArray<NSNumber *> *_pasteIdx;           // dán vài ảnh của _pasteItem
    NSMutableDictionary<NSString *, NSNumber *> *_gatherRole;
    UITapGestureRecognizer *_closeTap;          // chạm nền để đóng bảng
    UITapGestureRecognizer *_navCloseTap;       // chạm nền thanh tiêu đề để đóng bảng
    NSString *_autoMergedFolder;                // tự gộp khi mở thư mục: thư mục đã gộp lần này
    UIView *_floatBar;                          // thanh nút nổi khi tick (Chia sẻ · Gộp · Gom · Dán · ✕)
    UIButton *_gatherScriptBtn;          // tick 1 chữ + 1 ảnh: Dán chữ qua script + ảnh
    NSArray<UIButton *> *_floatBtns;   // uid -> 1 phần chữ · 2 phần ảnh (Gộp)
}
- (void)_shapeSidebar;
- (void)_setNavMenu:(UIMenu *)m;
- (BOOL)_isFavorites;
- (NSArray<MVFolder *> *)_folders;
- (void)_rebuildSidebarRows;
- (MVFolder *)_folderAtRow:(NSInteger)row;
- (BOOL)_isActionRow:(NSInteger)row;
- (NSInteger)_selectedSidebarRow;
- (void)_applyMode;
- (void)_layoutSidebarAnimated:(BOOL)animated;
- (void)_resize:(UIPanGestureRecognizer *)g;
- (void)_moveSheetFor:(MVFolder *)f fromView:(UIView *)source;
- (void)_setSortMode:(BOOL)on;
- (void)_toggleSidebar;
- (UIMenu *)_purgeMenu;
- (UIAction *)_trashAction;
- (void)_showTrash;
- (void)_dismissPresented;
- (void)_showSettings;
- (void)_settingsDone;
- (void)_shareFolder:(MVFolder *)f;
- (UIMenu *)_favoritesMenu;
- (UIMenu *)_historyMenu;
- (void)_storeChanged;
- (void)_reloadListOnly;
- (void)_updateCounts;
- (void)_reload;
+ (void)_applyRequestedTab:(NSInteger)tab folderName:(NSString *)name;
- (void)_openTabNow;
- (void)_close;
@end

// MVPanelController+Select.m — Gom (ô tick cạnh cột giờ), chọn nhiều tin / thư mục, sắp xếp tin
@interface MVPanelController (Select)
- (void)_buildGatherBar;
- (BOOL)_showsGatherChecks;
- (void)_updateGatherBar;
- (void)_toggleGather:(MVItem *)i;
- (void)_clearGather;
- (void)_pasteGatherTapped;
- (BOOL)_gatherScriptPair:(MVItem **)text image:(MVItem **)img;   // tick đúng 1 chữ + 1 ảnh
- (void)_pasteScriptTapped;
- (void)_shareGatherTapped;
- (NSArray<MVItem *> *)_gatherOrdered;
- (void)_gatherTapped;
- (void)_buildSelectBar;
- (BOOL)_selecting;
- (void)_setSortItems:(BOOL)on;
- (void)_moveItemSheet:(MVItem *)item fromView:(UIView *)source;
- (void)_showSelectBar:(BOOL)show;
- (void)_beginSelectItems:(MVItem *)first;
- (void)_beginSelectFolders;
- (void)_endSelection;
- (void)_restoreListSelection;
- (NSArray<MVItem *> *)_selectedItems;
- (NSArray<MVFolder *> *)_selectedFolders;
- (void)_updateSelectBar;
- (void)_selectAllTapped;
- (void)_sidebarToggle:(MVFolder *)f selected:(BOOL)on;
- (void)_deleteSelectedTapped;
- (void)_confirmDeleteFolders:(NSArray<MVFolder *> *)folders;
- (void)_confirmDeleteHistoryPhotos;
@end

// MVPanelController+KhoPair.m — Kho hàng, ghép cặp tin chữ + ảnh, gom kho, thống kê / sổ khách
@interface MVPanelController (KhoPair)
- (void)_tabTapped:(UIButton *)b;
- (NSString *)_tabScrollKey;
- (void)_updateTabButtons;
- (NSUInteger)_photoCount:(NSArray<MVItem *> *)items;
- (MVFolder *)_khoFolder;
- (NSSet<NSString *> *)_khoIDs;
- (BOOL)_inKho;
- (NSArray<MVItem *> *)_khoPhotosFor:(MVItem *)item;
- (void)_khoLongPress:(UILongPressGestureRecognizer *)g;
- (void)_showKhoOwners;
- (void)_pickPairFolders;
- (void)_scanPairs:(NSMutableDictionary<NSString *, NSString *> *)pairs issues:(NSMutableArray<NSDictionary *> *)issues bad:(NSMutableSet<NSString *> *)bad;
- (void)_refreshPairs;
- (NSArray<MVItem *> *)_withPartners:(NSArray<MVItem *> *)data scope:(NSArray<MVItem *> *)scope;
- (NSInteger)_cardStyle;
- (MVItem *)_cardPartnerAt:(NSInteger)row;
- (BOOL)_cardHidesRow:(NSInteger)row;
- (NSInteger)_pairStateAt:(NSInteger)row;
- (NSRange)_unitAt:(NSInteger)k;
- (NSInteger)_rowOfUID:(NSString *)uid;
- (void)_moveUnitAt:(NSInteger)k dir:(NSInteger)dir;
- (void)_autoGomKho;
- (void)_showStats;
- (void)_showKhach;
- (void)_showDuyet;
- (void)_showAutoSort;
- (void)_showPairReport;
- (void)_goToFolder:(MVFolder *)f uid:(NSString *)uid;
@end

// MVPanelController+Filter.m — Bộ lọc tìm kiếm (2 hàng) + tìm kiếm, bàn phím tìm
@interface MVPanelController (Filter) <UISearchBarDelegate>
- (void)_pushPlaceNames;
- (BOOL)_filterOn:(NSString *)k;
- (NSUInteger)_activeFilterCount;
- (BOOL)_filtersActive;
- (void)_clearFilter:(NSString *)k;
- (void)_resetFilters;
- (NSString *)_filterLabel:(NSString *)k;
- (void)_filterChanged;
- (void)_showFilterSheet;
- (UIAction *)_opt:(NSString *)title on:(BOOL)on handler:(void (^)(void))h;
- (void)_askRange:(NSString *)title unit:(NSString *)unit done:(void (^)(double lo, double hi))done;
- (UIMenu *)_filterMenu:(NSString *)k;
- (UIStackView *)_buildFilterGrid;
- (void)_updateFilterChips;
- (BOOL)_passesFilters:(MVItem *)i favorites:(BOOL)fav;
- (void)_setSearchMode:(BOOL)on;
- (void)_setQuery:(NSString *)q;
- (void)_showSearchKeyboard;
- (void)_hideSearchKeyboard;
@end

// MVPanelController+Actions.m — Đóng / dán, chọn thư mục để lưu, chia sẻ, thư mục khoá, mẫu / ghi chú, chuyển tin giữa thư mục
@interface MVPanelController (Actions)
- (void)_closePasting:(BOOL)paste;
- (void)_confirmPurgeFavorites:(BOOL)fav days:(NSInteger)days;
- (void)_clear;
- (void)_folderActionsFromView:(UIView *)source;
- (void)_gatherItem:(MVItem *)item fromView:(UIView *)source;
- (void)_pickFolderForText:(MVItem *)text image:(MVItem *)img fromView:(UIView *)source;
- (void)_pickFolderForItems:(NSArray<MVItem *> *)items suggestFrom:(MVItem *)text fromView:(UIView *)source;
- (void)_pickFolderForItem:(MVItem *)item fromView:(UIView *)source;
- (void)_promptFolderName:(MVFolder *)folder parent:(MVFolder *)parent completion:(void (^)(MVFolder *))completion;
- (MVFolder *)_createFoldersFrom:(NSString *)input;
- (void)_shareItem:(MVItem *)item fromView:(UIView *)source;
- (void)_shareItems:(NSArray<MVItem *> *)items fromView:(UIView *)source;
- (void)_shareItems:(NSArray<MVItem *> *)items fromView:(UIView *)source toChat:(NSString *)chat;
- (UIMenu *)_phoneMenuFor:(MVItem *)item;
- (void)_promptFolderName:(MVFolder *)folder completion:(void (^)(MVFolder *))completion;
- (BOOL)_isHidden:(MVItem *)i;
- (BOOL)_folderNeedsPIN:(MVFolder *)f;
- (void)_askPINFor:(MVFolder *)f then:(void (^)(void))next;
- (void)_askTitle:(NSString *)title message:(NSString *)message fields:(NSArray<NSString *> *)fields values:(NSArray<NSString *> *)values secure:(BOOL)secure completion:(void (^)(NSArray<NSString *> *))completion;
- (void)_fillTemplate:(MVItem *)item completion:(void (^)(NSString *filled))completion;
- (void)_noteItem:(MVItem *)item;
- (void)_shortcutItem:(MVItem *)item;
- (void)_attachFor:(MVItem *)item fromView:(UIView *)source;
- (void)_nameItem:(MVItem *)item;
- (void)_alertFolderName:(MVFolder *)folder completion:(void (^)(MVFolder *))completion;
- (NSString *)_clipboardName;
- (void)_unlock:(MVFolder *)f then:(void (^)(void))next;
- (void)_alert:(NSString *)title message:(NSString *)msg;
- (void)_transferFromFolder:(MVFolder *)from fromView:(UIView *)source;
- (void)_askTransferFrom:(MVFolder *)from to:(MVFolder *)to count:(NSUInteger)n;
- (void)_confirmDeleteFolder:(MVFolder *)folder;
@end

// MVPanelController+Table.m — Dữ liệu bảng (ô tin, ô thư mục), chạm chọn, script thư mục, sửa sidebar, kéo đổi thứ tự, vuốt
@interface MVPanelController (Table) <UITableViewDataSource, UITableViewDelegate, UIDocumentPickerDelegate>
- (void)_usePicked:(MVItem *)picked text:(NSString *)text;
- (void)_finishPick:(MVItem *)picked text:(NSString *)text;
- (void)_scriptFailed:(NSString *)err item:(MVItem *)item;
- (void)_previewScript:(MVItem *)item;
- (UIMenu *)_scriptMenuForFolder:(MVFolder *)f;
- (void)_pickScriptForFolder:(MVFolder *)f;
- (BOOL)_canReorderList;
- (void)_moveListItemFrom:(NSInteger)from to:(NSInteger)to;
- (UIContextualAction *)_editActionFor:(MVItem *)item;
- (void)_editItem:(MVItem *)item;
- (void)_editKeywords:(MVFolder *)f;
@end

// MVPanelController+Menus.m — Menu nhấn giữ, preview tối, kéo thả tin vào thư mục
extern BOOL gMVMenuNoCustom;
@interface MVPanelController (Menus) <UITableViewDragDelegate, UITableViewDropDelegate>
- (UITargetedPreview *)_previewIn:(UITableView *)tv configuration:(UIContextMenuConfiguration *)config;
- (void)_dropFolder:(MVFolder *)m at:(NSIndexPath *)ip into:(BOOL)into;
@end

// MVPanelController+Compact.m — giao diện gọn: thư mục trên thanh tiêu đề, thư mục hay dùng, thẻ tin gọn, chạm chỗ trống để đóng
extern NSMutableDictionary<NSString *, NSNumber *> *gMVRowH;   // chiều cao tin đã đo (KhoPair.m)

extern CGPoint gMVListTouch;   // chỗ chạm cuối vào danh sách (vùng dán của thẻ)
@interface MVPanelController (Compact)
- (NSString *)_compactDayTitleAt:(NSInteger)row;
- (void)tableView:(UITableView *)tv prefetchRowsAtIndexPaths:(NSArray<NSIndexPath *> *)ips;
- (void)_compactStyleTile:(UIButton *)b color:(UIColor *)c filled:(BOOL)filled;
- (UIButton *)_compactFolderButton;
- (void)_compactUpdateFolderButton;
- (void)_compactToggleDropdown;
- (void)_compactSearchMode:(BOOL)on;
- (void)_compactStyleTabs;
- (UIView *)_compactPinsRow;
- (UIView *)_compactQuickRow;
- (void)_compactJump:(UIButton *)b;
- (void)_compactScrollTop:(BOOL)animated;
- (void)_compactStyleJump;
- (void)_compactSearchTapped;
- (void)_compactPickFolder:(MVFolder *)f;
- (void)_refreshCompactHeader;
- (void)_addQuickButtons;
- (void)_runQuick:(NSString *)key;
- (void)_quickTapped:(UIButton *)b;
- (void)_quickLongPress:(UILongPressGestureRecognizer *)g;
- (void)_quickAddTapped;
- (NSArray<NSString *> *)_quickKeys;
+ (NSArray<NSDictionary *> *)_quickCatalog;
+ (NSDictionary *)_quickInfo:(NSString *)key;
- (UITableViewCell *)_compactCellFor:(UITableView *)tv at:(NSIndexPath *)ip;
- (void)_compactInstallTapToClose;
- (void)_compactInstallTouchProbe;
- (void)_compactProbeNoop:(UIGestureRecognizer *)g;
- (BOOL)_compactTapOutsideZone:(NSIndexPath *)ip;
- (void)_compactCall:(NSArray<NSString *> *)phones from:(UIView *)src;
- (void)_compactTextAction:(MVCompactAction)act item:(MVItem *)text key:(NSString *)key from:(UIView *)src;
- (void)_compactToggleView:(MVItem *)item;
- (void)_compactViewAction:(MVCompactAction)act item:(MVItem *)item key:(NSString *)key from:(UIView *)src;
- (NSUInteger)_compactMergeText:(MVItem *)text images:(NSArray<MVItem *> *)imgs;
- (void)_mergeGathered;
- (void)_compactAutoMerge;
- (void)_compactMergeAllNow;
- (void)_compactGather:(MVItem *)item on:(BOOL)on role:(NSInteger)role;
- (void)_compactPasteRowAt:(NSIndexPath *)ip;
- (BOOL)_compactUpdateStrips;
- (void)_compactInstallNavTap;
- (BOOL)_compactPlaceFloatBar;
- (void)_compactBuildFloatBar;
- (void)_compactStyleFloatBar:(NSInteger)count;
- (UIButton *)_compactBarButton:(NSInteger)tag;
- (void)_compactBarTapped:(UIButton *)b;
- (void)_compactDeleteGathered;
- (void)_compactSplitGathered;
- (void)_compactSaveGatheredPhotos;
- (void)_compactKindMenu:(NSString *)kind value:(NSString *)value from:(UIView *)src;
- (NSArray<NSDictionary *> *)_compactMergePlanIn:(NSSet<NSString *> *)scope issues:(NSMutableArray<NSDictionary *> *)issues;
- (NSSet<NSString *> *)_compactMergeScope;
- (NSUInteger)_compactApplyMerge:(NSArray<NSDictionary *> *)plan autoSort:(BOOL)autoSort moved:(NSUInteger *)moved;
- (void)_compactAutoMergeOnOpen;
- (NSArray<NSDictionary *> *)_compactHistoryPlan;
- (NSArray<MVItem *> *)_compactHistoryImagesAfter:(MVItem *)t row:(NSInteger)row;
- (void)_compactChipGrid:(UIButton *)b;
- (void)_compactSelectText:(MVItem *)text key:(NSString *)key on:(BOOL)on cell:(UITableViewCell *)cell;
@end

void MVRememberPicked(MVPanelController *pc, NSString *uid);   // MVPanelController.m: nhớ tin chọn cuối theo từng nơi
