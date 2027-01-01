#import <UIKit/UIKit.h>

// ✨ Làm sáng ảnh (giống nút "Tự động" của app Ảnh) — Core Image, chạy trên máy, không cần mạng.
// level: 1 nhẹ · 2 vừa · 3 mạnh
@interface MVPhotoEnhance : NSObject
+ (UIImage *)enhance:(UIImage *)img level:(NSInteger)level;
// Khi đăng: làm sáng (0 tắt / 1–3) và chỉnh màu (0 tắt / 1 cân màu / 2 tươi / 3 tươi đậm) tách riêng
+ (UIImage *)adjust:(UIImage *)img light:(NSInteger)light color:(NSInteger)color;
// Tuỳ chọn: @{ bright 0–3, sharp 0–3, denoise BOOL, fb BOOL } — làm sáng → khử nhiễu → thu 2048px (Facebook) → làm nét độ sáng
+ (UIImage *)enhance:(UIImage *)img options:(NSDictionary *)opts scaleHint:(double)hint;
+ (NSData *)enhanceFile:(NSString *)path options:(NSDictionary *)opts;
+ (void)enhanceItemUIDs:(NSArray<NSString *> *)uids options:(NSDictionary *)opts only:(NSArray<NSNumber *> *)idx done:(void (^)(NSUInteger n))done;
+ (void)enhanceAllFavoritesOptions:(NSDictionary *)opts done:(void (^)(NSUInteger photos, NSUInteger items, NSUInteger skipped))done;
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

// ✨ XoalogoHTPN (xoá logo, vật thể…): SpringBoard gửi ảnh của tin sang app, nhận ảnh đã sửa về thay vào tin (ảnh gốc giữ 30 ngày, lấy lại được)
@interface MVPhotoEnhance (Xoalogo)
+ (NSString *)sendItemUID:(NSString *)uid toXoalogoFrom:(NSString *)bundle;   // nil = ok, khác nil = lỗi để báo
+ (void)collectXoalogoReturns;
@end

// báo kết quả "làm sáng tất cả Yêu thích" (toast)
FOUNDATION_EXPORT void MVPEReportRestore(NSUInteger photos, NSUInteger items);
FOUNDATION_EXPORT void MVPEReportAll(NSUInteger photos, NSUInteger items, NSUInteger skipped);
FOUNDATION_EXPORT void MVPEReportDone(NSDictionary *opts, NSUInteger n);
FOUNDATION_EXPORT NSDictionary *MVPEOptionsFromLevel(NSInteger level);
