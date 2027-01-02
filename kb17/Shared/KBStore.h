// Dữ liệu dùng chung giữa app CopyHTPN và bàn phím (App Group)
#import <UIKit/UIKit.h>

#define KB_GROUP @"group.com.htpn.copykb"

@interface KBItem : NSObject
@property (nonatomic, copy) NSString *uid;
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) NSString *folder;            // nil = Lịch sử
@property (nonatomic, copy) NSArray<NSString *> *images; // tên file trong thư mục images
@property (nonatomic, strong) NSDate *date;
- (NSString *)title;                                     // dòng đầu, gọn
@end

@interface KBFolder : NSObject
@property (nonatomic, copy) NSString *uid;
@property (nonatomic, copy) NSString *name;
@end

@interface KBStore : NSObject
+ (instancetype)shared;
@property (nonatomic, readonly) BOOL sharedContainer;    // NO: không có App Group (dữ liệu riêng từng bên)
@property (nonatomic, strong) NSMutableArray<KBItem *> *items;
@property (nonatomic, strong) NSMutableArray<KBFolder *> *folders;
@property (nonatomic, strong) NSMutableArray<NSMutableArray<NSString *> *> *snippets;   // 4 bộ mẫu câu
@property (nonatomic, strong) NSMutableArray<NSString *> *snipNames;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *shortcuts;   // gõ tắt → câu
@property (nonatomic, strong) NSMutableDictionary *settings;

- (void)reload;                       // đọc lại nếu file đổi (bên kia vừa lưu)
- (void)save;

- (NSArray<KBItem *> *)history;                           // mới nhất trước
- (NSArray<KBItem *> *)itemsInFolder:(NSString *)fid;     // nil = mọi thư mục
- (NSArray<KBItem *> *)search:(NSString *)q in:(NSArray<KBItem *> *)list;
- (KBFolder *)folderWithID:(NSString *)fid;
- (KBItem *)addText:(NSString *)text images:(NSArray<UIImage *> *)images folder:(NSString *)fid;
- (void)deleteItem:(KBItem *)it;
- (void)updateItem:(KBItem *)it text:(NSString *)text addImages:(NSArray<UIImage *> *)add removeImages:(NSArray<NSString *> *)remove;
- (void)clearHistory;
- (void)moveItem:(KBItem *)it toFolder:(NSString *)fid;
// Ghép tin chữ + tin ảnh (vừa chép) thành 1 căn trong thư mục; dùng lại file ảnh, không giải nén ảnh lớn
- (KBItem *)mergeText:(KBItem *)t images:(KBItem *)i folder:(NSString *)fid;
- (KBFolder *)suggestFolderForText:(NSString *)text;      // đoán thư mục theo tên khu vực có trong tin
- (KBFolder *)addFolder:(NSString *)name;
- (void)deleteFolder:(KBFolder *)f;

// bộ nhớ tạm: lưu vào Lịch sử nếu có nội dung mới (chữ / ảnh). Trả YES nếu vừa thêm.
- (BOOL)captureClipboard;
- (void)markPasteboardSeen;            // vừa tự chép (không ghi vào Lịch sử)

- (UIImage *)imageNamed:(NSString *)name;
- (UIImage *)thumbNamed:(NSString *)name;                 // ảnh nhỏ (bàn phím ít bộ nhớ)

- (BOOL)boolFor:(NSString *)key def:(BOOL)def;
- (NSInteger)intFor:(NSString *)key def:(NSInteger)def;
- (void)set:(id)value for:(NSString *)key;

+ (NSString *)fold:(NSString *)s;                         // bỏ dấu, chữ thường
+ (NSArray<NSString *> *)phonesIn:(NSString *)text;       // số điện thoại VN trong tin
+ (NSString *)transform:(NSString *)s mode:(NSString *)mode;   // up low title sent tidy nolines
@end
