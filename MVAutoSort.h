#import <UIKit/UIKit.h>
@class MVItem, MVFolder;

// Tự xếp tin vào thư mục: nhận diện chung cư (tên toà) / nguyên căn (tên phố, khu) theo từ khoá
// lấy từ 2 script CC & NC, rồi tìm thư mục con khớp tên trong nhóm CHUNG CƯ / NGUYÊN CĂN.
@interface MVAutoSort : NSObject
// { folder: MVFolder (có thể thiếu), group: MVFolder, type: @"CC"/@"NC", key: tên toà/khu, score: 0–100, why: lý do }
+ (NSDictionary *)suggestionFor:(MVItem *)item;
// Gợi ý cho nút Gom: tối đa 3 thư mục { folder, score, why } (không gồm nhóm chung CHUNG CƯ / NGUYÊN CĂN)
+ (NSArray<NSDictionary *> *)suggestionsFor:(MVItem *)item limit:(NSUInteger)limit;
// Từ khoá riêng của thư mục (uid → [từ]); lưu trong cài đặt "folderKeywords"
+ (void)setFolderKeywords:(NSDictionary *)map;
+ (NSArray<NSString *> *)keywordsForFolder:(MVFolder *)f;
+ (void)saveKeywords:(NSArray<NSString *> *)words forFolder:(MVFolder *)f;
+ (NSString *)hashtagsFor:(NSString *)text;   // vd "#chothue #nguyencan #nhuegiang #hadong"
+ (void)setAutoEnabled:(BOOL)on threshold:(NSInteger)threshold;
+ (void)itemCaptured:(MVItem *)item;   // SpringBoard: tin mới chép (tự xếp nếu bật)
+ (NSArray<MVItem *> *)moveItem:(MVItem *)item toFolder:(MVFolder *)folder;   // kèm tin ảnh ngay sau
@end

@interface MVAutoSortController : UITableViewController
@end
