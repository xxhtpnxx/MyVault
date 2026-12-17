// Menu nhấn giữ tự vẽ: icon màu bên trái, thẻ xem trước + menu nằm giữa màn hình.
// Dựng từ UIMenu có sẵn (cùng hành động với menu iOS), menu con mở tại chỗ có nút ‹ quay lại.
#import <UIKit/UIKit.h>

@interface MVItemMenu : UIView
+ (void)showMenu:(UIMenu *)menu preview:(UIView *)preview inView:(UIView *)host;
+ (void)dismiss;
@end
