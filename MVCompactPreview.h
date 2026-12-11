#import <UIKit/UIKit.h>

// Xem trước giao diện gọn trong ⚙︎ Cài đặt của bảng: thanh trên cùng, tab, ô NC/CC, 2 thẻ tin mẫu
// (thường + đang chọn ảnh). Đổi màu / cỡ / viền / bo góc là thấy ngay.
@interface MVCompactPreview : UIView
// dựng lại theo cài đặt hiện tại; trả về chiều cao cần
- (CGFloat)rebuildForWidth:(CGFloat)width;
// đọc cài đặt giao diện gọn (màu, cỡ, viền…) từ bảng giá trị vào biến dùng chung của tweak
+ (void)applyPrefs:(NSDictionary *)values;
// khoá cài đặt có ảnh hưởng tới phần xem trước
+ (BOOL)affectsPreview:(NSString *)key;
@end
