#import <UIKit/UIKit.h>

// Ô chọn số để gọi: nổi ngay trong view đang mở (không tắt bảng). Mỗi số có nút Chép.
@interface MVPhonePicker : NSObject
+ (NSString *)pretty:(NSString *)phone;                    // 0977003393 → 0977 003 393
+ (void)dial:(NSString *)phone;
// anchor: khung (toạ độ của host) mà ô bám vào; header: dòng xám phía trên (có thể nil)
+ (void)showPhones:(NSArray<NSString *> *)phones header:(NSString *)header inView:(UIView *)host anchor:(CGRect)anchor preferAbove:(BOOL)above;
+ (void)dismiss;
@end
