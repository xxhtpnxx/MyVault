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
@end

@interface MVItem : NSObject
@property (nonatomic, copy) NSString *uid;
@property (nonatomic) MVItemType type;
@property (nonatomic, copy) NSString *text;       // text / URL string
@property (nonatomic, copy) NSString *imageName;  // first image file (kept for older data)
@property (nonatomic, copy) NSArray<NSString *> *imageNames; // all image files of this copy (several photos at once)
@property (nonatomic, strong) NSDate *date;
@property (nonatomic) BOOL pinned;
@property (nonatomic, copy) NSString *sourceApp;  // bundle id of the app it was copied from
@property (nonatomic, copy) NSString *folderID;   // nil = not in any folder
@property (nonatomic, strong) NSDate *favoritedAt; // when it was put into its folder
- (NSDictionary *)dictionary;
+ (instancetype)itemWithDictionary:(NSDictionary *)d;
- (UIImage *)image;          // first image
- (NSUInteger)imageCount;
- (BOOL)isFavorite; // saved into a folder (shown in the Yêu thích tab)
- (NSString *)searchKey; // normalized text used by search
@end

@interface MVStore : NSObject
@property (nonatomic, readonly) NSArray<MVItem *> *items;     // pinned first, then newest
@property (nonatomic, readonly) NSArray<MVFolder *> *folders; // user order
@property (nonatomic) NSInteger maxItems;                     // limit for items not pinned / not in a folder
@property (nonatomic) BOOL paused;                            // master switch off -> stop recording
@property (nonatomic) BOOL captureSuspended;                  // temporarily ignore clipboard changes (edit hand-off)
+ (instancetype)shared;
- (void)startMonitoring;

// Items
- (void)copyItemToPasteboard:(MVItem *)item;
- (void)togglePin:(MVItem *)item;
- (void)deleteItem:(MVItem *)item;
- (void)clearUnpinned;
- (void)moveItem:(MVItem *)item toFolder:(MVFolder *)folder; // folder nil = remove from folder
- (void)updateItem:(MVItem *)item text:(NSString *)text;     // "Sửa nội dung"
- (void)syncChangeCount;                                     // treat the current clipboard as already seen
- (NSArray<MVItem *> *)itemsWithFilter:(MVFilterKind)kind
                                folder:(MVFolder *)folder
                         favoritesOnly:(BOOL)favoritesOnly
                                 query:(NSString *)query;

// Folders
- (MVFolder *)addFolderNamed:(NSString *)name;
- (void)renameFolder:(MVFolder *)folder to:(NSString *)name;
- (void)deleteFolder:(MVFolder *)folder;                     // items inside go back to plain history
- (void)moveFolderFromIndex:(NSInteger)from toIndex:(NSInteger)to;
- (MVFolder *)folderWithID:(NSString *)uid;
- (NSInteger)countInFolder:(MVFolder *)folder;

// Helpers
+ (UIImage *)iconForBundleID:(NSString *)bundleID;
+ (NSString *)frontmostBundleID;                             // nil on the home screen
@end
