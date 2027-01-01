#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, MVItemType) {
    MVItemTypeText = 0,
    MVItemTypeURL,
    MVItemTypeImage,
};

// What the sidebar row is filtering by
typedef NS_ENUM(NSInteger, MVFilterKind) {
    MVFilterAll = 0,
    MVFilterText,
    MVFilterImage,
    MVFilterURL,
    MVFilterFolder,
};

extern NSString *const MVStoreDidChangeNotification;

@interface MVFolder : NSObject
@property (nonatomic, copy) NSString *uid;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *parentID;   // nil = top level (a group when it has sub-folders)
@property (nonatomic) BOOL locked;                // needs the PIN before its content is shown
@property (nonatomic, copy) NSString *scriptName; // "Script khi dán" (file in Scripts), sub-folders inherit it
@property (nonatomic) NSInteger colorIndex;       // group colour 0–7, -1 = automatic
- (NSDictionary *)dictionary;
+ (instancetype)folderWithDictionary:(NSDictionary *)d;
@end

// Dán chữ vào ô đang gõ. Facebook bản mới (ô viết bài có H1 / chữ đậm) bỏ qua lệnh Dán: ở Facebook,
// bộ nhớ tạm chỉ có chữ thì gõ thẳng chữ vào ô (như bàn phím). Có ảnh / app khác: Dán như thường.
FOUNDATION_EXPORT void MVSmartPaste(NSString *text);

@interface MVItem : NSObject
@property (nonatomic, copy) NSString *uid;
@property (nonatomic) MVItemType type;
@property (nonatomic, copy) NSString *text;       // text / URL string
@property (nonatomic, copy) NSString *title;      // optional name given by the user ("Đặt tên")
@property (nonatomic, copy) NSString *imageHash;  // SHA-256 of all image bytes (duplicate check)
@property (nonatomic, copy) NSString *imageName;  // first image file (kept for older data)
@property (nonatomic, copy) NSArray<NSString *> *imageNames; // all image files of this copy (several photos at once)
@property (nonatomic, strong) NSDate *date;
@property (nonatomic) BOOL pinned;
@property (nonatomic, copy) NSString *sourceApp;  // bundle id of the app it was copied from
@property (nonatomic, copy) NSString *folderID;   // nil = not in any folder
@property (nonatomic, strong) NSDate *favoritedAt; // when it was put into its folder
@property (nonatomic) CGSize pixelSize;           // first image size in pixels (0 if unknown)
@property (nonatomic, copy) NSString *note;       // private note, never pasted
@property (nonatomic, copy) NSString *shortcut;   // quick-paste abbreviation ("sdt")
@property (nonatomic, strong) NSDate *unfavAt;    // bỏ Thích lúc nào: hiện lại ở Lịch sử (kể cả tin gộp), không tự vào Thùng rác
@property (nonatomic, strong) NSDate *mergedAt;
@property (nonatomic, copy) NSArray<NSDate *> *postLog;   // các lần đăng lên Facebook (FBMagic / Gửi căn, Gửi HD trong app Facebook)   // tin gộp (chữ + ảnh) tạo lúc nào: chưa vào thư mục sau 5 phút → Thùng rác
- (BOOL)isBundle;            // text with photos attached ("cả bộ tin")
- (NSArray<NSString *> *)templateFields; // {ô} names in the text, in order, unique
- (NSDictionary *)dictionary;
+ (instancetype)itemWithDictionary:(NSDictionary *)d;
- (UIImage *)image;          // first image
- (UIImage *)imageAtIndex:(NSUInteger)k;   // ảnh thứ k (trong app: ảnh nhỏ, chỉ 4 ảnh đầu)
- (NSUInteger)imageCount;
- (BOOL)isFavorite; // saved into a folder (shown in the Yêu thích tab)
- (NSString *)searchKey; // normalized text used by search
@end

// Thứ tự trong Yêu thích (cũ -> mới): lúc cho vào thư mục, trùng thì theo lúc chép, rồi theo uid
FOUNDATION_EXPORT NSComparisonResult MVCompareFavOrder(MVItem *a, MVItem *b);

@interface MVStore : NSObject
@property (nonatomic, readonly) NSArray<MVItem *> *items;     // pinned first, then newest
@property (nonatomic, readonly) NSArray<MVFolder *> *folders; // user order
@property (nonatomic) NSInteger maxItems;                     // limit for items not pinned / not in a folder
@property (nonatomic) BOOL paused;                            // master switch off -> stop recording
@property (nonatomic) BOOL captureSuspended;                  // temporarily ignore clipboard changes (edit hand-off)
@property (nonatomic, readonly) NSInteger lastSeenChangeCount; // changeCount bộ nhớ tạm đã xem lần cuối
@property (nonatomic, copy) BOOL (^captureAllowed)(void);     // checked on every copy (activation / expiry)
+ (instancetype)shared;
- (void)startMonitoring;
- (void)pollNow;                                             // xem ngay bộ nhớ tạm (vd lúc mở bảng)
- (void)_setScreenOn:(BOOL)on;

// ---- In-app panel support ----
// App process: the store reads a snapshot SpringBoard wrote into <root> and sends
// every change back to SpringBoard as a command file (root/cmds) + darwin notification.
+ (void)enterClientModeWithRoot:(NSString *)root;
@property (nonatomic, readonly) BOOL isClient;
- (void)reloadFromSnapshot;                                   // client
- (BOOL)reloadFromSnapshotIfChanged;                          // client: only when the file is newer
- (void)preloadSnapshot;                                      // client: đọc sẵn bản mới ở luồng nền
- (void)pasteLocally:(MVItem *)item text:(NSString *)text;    // client: text pasted by the app itself (instant)
@property (nonatomic, copy) void (^beforeCapture)(void);      // SpringBoard: run before reading a new clipboard
- (void)pasteItem:(MVItem *)item;                             // client: SpringBoard copies it, then the app pastes
- (void)markOwnCopy;   // SpringBoard: vài giây tới, bộ nhớ tạm đổi là do CopyHTPN tự chép → không ghi Lịch sử
- (void)noteOwnCopy;   // app hoặc SpringBoard: sắp tự ghi bộ nhớ tạm (không phải bạn chép)
- (void)setSharedPref:(NSString *)key value:(id)value;        // writes a CopyHTPN setting (via SpringBoard in client)
- (void)setSharedPrefs:(NSDictionary *)prefs;                 // nhiều cài đặt một lần (khôi phục cài đặt đã lưu)
// SpringBoard side
@property (nonatomic, readonly) NSUInteger version;           // bumps on every change
- (MVItem *)itemWithUID:(NSString *)uid;
- (void)applyCommand:(NSDictionary *)cmd;
- (NSString *)thumbnailPathForItem:(MVItem *)item;            // small JPEG, generated on demand
- (NSString *)thumbnailPathForItem:(MVItem *)item index:(NSUInteger)k;   // k >= 1: "<uid>-k.jpg"
+ (NSString *)dataDirectory;

// Items
- (void)copyItemToPasteboard:(MVItem *)item;
- (void)togglePin:(MVItem *)item;
- (void)deleteItem:(MVItem *)item;
- (void)removeImagesAtIndexes:(NSIndexSet *)indexes fromItem:(MVItem *)item;
- (void)moveImageOfItem:(MVItem *)item from:(NSUInteger)from to:(NSUInteger)to;   // đổi thứ tự ảnh (◀ ▶)   // xoá bớt ảnh chép nhầm (giữ lại ít nhất 1)
- (void)clearUnpinned;
- (void)deleteItems:(NSArray<MVItem *> *)items;
- (void)sweepMergedUnfiled;                                  // tin gộp chưa vào thư mục sau 5 phút → Thùng rác              // "Chọn nhiều" → Xoá (all go to the trash)
- (void)deleteFolders:(NSArray<MVFolder *> *)folders deleteContent:(BOOL)content; // content NO = items back to Lịch sử
- (void)moveItem:(MVItem *)item toFolder:(MVFolder *)folder; // folder nil = remove from folder
- (void)updateItem:(MVItem *)item text:(NSString *)text;     // "Sửa nội dung"
- (void)updateItem:(MVItem *)item title:(NSString *)title;   // "Đặt tên" (empty = remove)
- (void)updateItem:(MVItem *)item note:(NSString *)note;     // private note (empty = remove)
- (void)updateItem:(MVItem *)item shortcut:(NSString *)sc;
- (void)logFacebookPostForItem:(MVItem *)item;                  // 📣 +1 lần đăng FB
- (void)setFacebookPostLog:(NSArray<NSDate *> *)log forItem:(MVItem *)item;   // − 1 / đặt lại 0   // abbreviation (empty = remove)
- (void)attachImagesOf:(MVItem *)imageItem toItem:(MVItem *)textItem; // makes a bundle
- (void)detachImagesFrom:(MVItem *)bundle;
- (void)copyImagesOfItem:(MVItem *)item;
- (void)copyCollageOfItem:(MVItem *)item caption:(MVItem *)capItem;
- (void)pasteComment:(NSString *)text item:(MVItem *)item caption:(MVItem *)capItem;   // 💬 dán chữ rồi tự dán 1 ảnh ghép tất cả ảnh   // 🧩 ghép tất cả ảnh thành 1 ảnh, chép vào bộ nhớ tạm
- (void)addImages:(NSArray<UIImage *> *)images toItem:(MVItem *)item;   // Kho: thêm ảnh (nén nhẹ) vào 1 tin
- (void)warmAllPasteCopies;                                  // JPEG copies of HEIC photos, made ahead of time                     // only the photos of a bundle                   // photos become their own item again
- (void)copyItemToPasteboard:(MVItem *)item text:(NSString *)text; // text = filled template (nil = as is)
- (void)copyItemToPasteboard:(MVItem *)item text:(NSString *)text completion:(void (^)(void))done; // may re-make photos first
- (void)pasteItem:(MVItem *)item text:(NSString *)text;
- (void)pasteItem:(MVItem *)item text:(NSString *)text note:(NSString *)note;   // note = tên script (hiện cùng kiểu ảnh lần này)
// Chỉ một vài ảnh của tin (thứ tự = thứ tự trong idx): dán / chép. Trong app: gửi lệnh cho SpringBoard
- (void)pasteItem:(MVItem *)item imageIndexes:(NSArray<NSNumber *> *)idx;
- (void)savePhotosOfItems:(NSArray<MVItem *> *)items indexes:(NSArray *)idxs;   // tải ảnh (bản gốc) về Thư viện Ảnh; idxs[k] = NSArray chỉ số ảnh hoặc NSNull = tất cả
- (void)copyItem:(MVItem *)item imageIndexes:(NSArray<NSNumber *> *)idx completion:(void (^)(void))done;
- (NSUInteger)purgeHistoryOlderThanDays:(NSInteger)days;     // plain history only
- (NSUInteger)purgeFavoritesUnusedForDays:(NSInteger)days;   // Yêu thích not saved/pasted for that long (0 = all)
- (NSUInteger)countHistoryOlderThanDays:(NSInteger)days;     // 0 = all not pinned
- (NSUInteger)countFavoritesUnusedForDays:(NSInteger)days;
@property (nonatomic) NSInteger bundlePasteMode;             // see -_copyItem: 0 together, 1 text then photos, 2 save photos (Facebook), 3 auto second paste
@property (nonatomic, copy) NSString *commandRoot;            // SpringBoard: app folder of the command being applied
- (MVFolder *)suggestedFolderForItem:(MVItem *)item;         // folder whose name appears in the text
- (void)setLocked:(BOOL)locked forFolder:(MVFolder *)folder;
- (BOOL)isFolderLocked:(MVFolder *)folder;                   // itself or its group
+ (NSString *)normalize:(NSString *)s;
+ (NSString *)clientRoot;
+ (void)log:(NSString *)format, ... NS_FORMAT_FUNCTION(1,2);   // debug log (SpringBoard: data folder, app: its tmp)
- (void)sendStateSync;                                       // app: full folder list + where each favourite is                                    // app side: <tmp>/CopyHTPN
- (void)touchItemsForRefresh;                                // lưu + báo bảng vẽ lại (ảnh trong tin vừa đổi)
- (void)sendCommand:(NSDictionary *)cmd;                     // app side: queue a command for SpringBoard
- (void)setScript:(NSString *)name forFolder:(MVFolder *)folder; // nil = none
- (void)setColorIndex:(NSInteger)idx forFolder:(MVFolder *)folder;  // -1 = automatic
- (UIColor *)colorForFolderID:(NSString *)uid;               // the group's colour (nil = no folder)
@property (nonatomic) BOOL refreshImages;                    // re-encode photos of scripted bundles on each paste
- (void)syncChangeCount;                                     // treat the current clipboard as already seen
- (NSArray<MVItem *> *)itemsWithFilter:(MVFilterKind)kind
                                folder:(MVFolder *)folder
                         favoritesOnly:(BOOL)favoritesOnly
                                 query:(NSString *)query;

// Folders
- (MVFolder *)addFolderNamed:(NSString *)name;
- (MVFolder *)addFolderNamed:(NSString *)name uid:(NSString *)uid;
- (void)renameFolder:(MVFolder *)folder to:(NSString *)name;
- (void)deleteFolder:(MVFolder *)folder;                     // items inside go back to plain history
- (void)moveFolderFromIndex:(NSInteger)from toIndex:(NSInteger)to;
- (MVFolder *)folderWithID:(NSString *)uid;
// Nested folders (one level: group -> sub-folders)
- (NSArray<MVFolder *> *)childrenOfFolder:(MVFolder *)parent;    // nil = top-level folders
- (MVFolder *)addFolderNamed:(NSString *)name parent:(MVFolder *)parent;
- (void)setParent:(MVFolder *)parent forFolder:(MVFolder *)folder; // nil = move to top level
- (void)orderFolders:(NSArray<MVFolder *> *)siblings;            // new order among siblings
- (NSInteger)countInFolder:(MVFolder *)folder;
- (NSArray<MVItem *> *)itemsDirectlyInFolder:(MVFolder *)folder; // not counting its sub-folders
// "Chuyển tin sang thư mục khác": every item directly in `from` goes to `to` (keeps their order).
// copy NO = move; copy YES = `from` keeps its items and `to` gets copies (own uid and photo files)
- (NSUInteger)transferItemsFromFolder:(MVFolder *)from toFolder:(MVFolder *)to copy:(BOOL)copy;

// Phone numbers ("Tách số điện thoại")
+ (NSArray<NSString *> *)phoneNumbersInText:(NSString *)text;   // 0xxxxxxxxx, unique, in order
@property (nonatomic) BOOL autoPhoneNotes;                    // put numbers of new copies into Ghi chú
@property (nonatomic, copy) NSArray<NSString *> *ownPhones;  // never extracted (your own number)
- (void)addPhonesToNote:(MVItem *)item;

// Manual order in Yêu thích (the list is sorted by this date)
- (void)setFavoriteDate:(NSDate *)date forItem:(MVItem *)item;
- (void)setDate:(NSDate *)date forItem:(MVItem *)item;          // "Sắp xếp tin" in Lịch sử

// Large photos for the viewer
+ (void)setVaryPhotos:(BOOL)on;   // đổi nhẹ ảnh (cắt 1–2px, sáng/tối 1–2%) mỗi lần dán từ app
- (void)requestFullImagesForItem:(MVItem *)item;             // app: ask SpringBoard for big copies
- (UIImage *)fullImageForItem:(MVItem *)item index:(NSUInteger)k;   // nil while not ready (app)

// Thùng rác (7 days): deleted items, purged favourites and deleted folders
@property (nonatomic, readonly) NSArray<NSDictionary *> *trash;   // newest first
- (void)restoreTrashEntry:(NSString *)tid;
- (void)deleteTrashEntry:(NSString *)tid;
- (void)emptyTrash;
- (void)purgeTrashOlderThanDays:(NSInteger)days;

// Helpers
+ (UIImage *)iconForBundleID:(NSString *)bundleID;
+ (NSString *)frontmostBundleID;
- (void)flushToDisk;      // wait for pending background writes
- (void)mergeDuplicatesInBackground; // one pass: hash old images, merge 100% duplicates
- (NSString *)mergeFolders:(NSArray *)folders items:(NSArray *)items imagesFrom:(NSString *)dir; // folder backup import
// CopyVault import: folders are matched by name; items already here (same uid) get their photos replaced
- (NSString *)importFolders:(NSArray *)folders items:(NSArray *)items imagesFrom:(NSString *)dir;
- (NSString *)importFolders:(NSArray *)folders items:(NSArray *)items imagesFrom:(NSString *)dir allowDuplicates:(BOOL)dup;
- (MVItem *)existingItemWithUID:(NSString *)uid text:(NSString *)text;   // tin đã có: cùng mã, hoặc cùng nội dung chữ
// Settings-app buttons run from "⚙︎ Cài đặt" in the panel (sao lưu, kích hoạt, CopyVault…).
// SpringBoard does the work (Tweak.x sets actionHandler); an app sends a command and waits for the result file.
typedef void (^MVActionDone)(NSDictionary *result);
@property (nonatomic, copy) void (^actionHandler)(NSString *name, NSDictionary *args, NSString *appRoot, MVActionDone done);
- (void)runAction:(NSString *)name args:(NSDictionary *)args completion:(MVActionDone)done;   // done on the main queue
- (void)reloadFromDisk;   // re-read history/folders (after a restore)                             // nil on the home screen
@end

FOUNDATION_EXPORT UIImage *MVLogoPreview(NSString *sid, CGFloat px, NSString *phone, NSString *t1, NSString *t2);   // 🏷 ảnh mẫu logo SĐT
