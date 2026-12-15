#import <UIKit/UIKit.h>

// ✨ Làm sáng ảnh (giống nút "Tự động" của app Ảnh) — Core Image, chạy trên máy, không cần mạng.
// level: 1 nhẹ · 2 vừa · 3 mạnh
@interface MVPhotoEnhance : NSObject
+ (UIImage *)enhance:(UIImage *)img level:(NSInteger)level;
+ (NSData *)enhanceFile:(NSString *)path level:(NSInteger)level;   // JPEG đã làm sáng (nil = lỗi)
// SpringBoard: làm sáng mọi ảnh của các tin (giữ ảnh gốc 7 ngày để lấy lại), xong gọi done(số ảnh) trên main
+ (void)enhanceItemUIDs:(NSArray<NSString *> *)uids level:(NSInteger)level done:(void (^)(NSUInteger n))done;
+ (NSUInteger)restoreItemUID:(NSString *)uid;                       // lấy lại ảnh gốc, trả về số ảnh
// Bảng trong app: xem trước (ảnh nhỏ) rồi gửi lệnh cho SpringBoard
+ (void)presentForItems:(NSArray *)items from:(UIViewController *)host;
@end
