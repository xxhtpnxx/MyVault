#import <UIKit/UIKit.h>

// ✨ Làm sáng ảnh (giống nút "Tự động" của app Ảnh) — Core Image, chạy trên máy, không cần mạng.
// level: 1 nhẹ · 2 vừa · 3 mạnh
@interface MVPhotoEnhance : NSObject
+ (UIImage *)enhance:(UIImage *)img level:(NSInteger)level;
+ (NSData *)enhanceFile:(NSString *)path level:(NSInteger)level;   // JPEG đã làm sáng (nil = lỗi)
// SpringBoard: làm sáng mọi ảnh của các tin (giữ ảnh gốc 30 ngày để lấy lại), xong gọi done(số ảnh) trên main
+ (void)enhanceItemUIDs:(NSArray<NSString *> *)uids level:(NSInteger)level done:(void (^)(NSUInteger n))done;
+ (NSUInteger)restoreItemUID:(NSString *)uid;                       // lấy lại ảnh gốc, trả về số ảnh
// SpringBoard: lấy lại ảnh gốc của MỌI tin đã làm sáng (còn trong 30 ngày), done(số ảnh, số tin)
+ (void)restoreAllDone:(void (^)(NSUInteger photos, NSUInteger items))done;
// Bảng: hỏi lại rồi lấy lại ảnh gốc tất cả
+ (void)confirmRestoreAllFrom:(UIViewController *)host;
// Bảng trong app: xem trước (ảnh nhỏ) rồi gửi lệnh cho SpringBoard
+ (void)presentForItems:(NSArray *)items from:(UIViewController *)host;
// một tin, chỉ các ảnh idx (nil = cả tin)
+ (void)presentForItem:(id)item indexes:(NSArray<NSNumber *> *)idx from:(UIViewController *)host;
+ (void)enhanceItemUIDs:(NSArray<NSString *> *)uids level:(NSInteger)level only:(NSArray<NSNumber *> *)idx done:(void (^)(NSUInteger n))done;
// ✨ Làm sáng ảnh tất cả thư mục Yêu thích, bỏ qua tin đã làm sáng (thư mục có khoá PIN không đụng tới)
+ (void)presentAllFavoritesFrom:(UIViewController *)host;
// SpringBoard: làm hết, xong báo số ảnh / số tin / số tin bỏ qua
+ (void)enhanceAllFavoritesLevel:(NSInteger)level done:(void (^)(NSUInteger photos, NSUInteger items, NSUInteger skipped))done;
@end

// báo kết quả "làm sáng tất cả Yêu thích" (toast)
FOUNDATION_EXPORT void MVPEReportRestore(NSUInteger photos, NSUInteger items);
FOUNDATION_EXPORT void MVPEReportAll(NSUInteger photos, NSUInteger items, NSUInteger skipped);
