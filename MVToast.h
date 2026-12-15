#import <UIKit/UIKit.h>

// Thông báo nhỏ kiểu "đảo động" (nở ra từ Dynamic Island) khi sao chép / dán. Chỉ chạy trong SpringBoard.
@interface MVToast : NSObject
+ (void)setEnabled:(BOOL)on copy:(BOOL)copy paste:(BOOL)paste haptic:(BOOL)haptic;
+ (void)setWidth:(CGFloat)w height:(CGFloat)h border:(BOOL)border borderColor:(NSInteger)mode glow:(CGFloat)glow;
+ (void)suppressCopy;
+ (void)setBorderHex:(uint32_t)c;   // 0x01RRGGBB, 0 = theo bảng màu
+ (void)setMuted:(BOOL)m;
+ (void)muteFor:(double)seconds;          // vd ngay sau khi mở khoá máy
+ (void)showCopyText:(NSString *)text images:(NSUInteger)images;
+ (void)showPaste:(NSString *)text images:(NSUInteger)images;
// Báo trạng thái (cả câu, vd "Đang lấy 5 ảnh…", lỗi): khung chữ ở đầu màn hình, chạy cả trong app lẫn SpringBoard,
// không phụ thuộc công tắc "báo khi sao chép / dán"
+ (void)showMessage:(NSString *)text;
@end
