// Hiệu ứng khi bấm phím (bàn phím iOS trong app): gợn sóng, sao lấp lánh, chữ bay lên, bong bóng
#import <UIKit/UIKit.h>

// kiểu: 0 tắt · 1 gợn sóng · 2 sao lấp lánh · 3 chữ bay lên · 4 bong bóng · 5 ngẫu nhiên (đổi mỗi lần mở bàn phím)
void MVKeyFxPlay(UIView *keyboardView, CGPoint at, NSString *keyText, BOOL isReturn, NSInteger style);
