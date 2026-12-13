#import <UIKit/UIKit.h>

// Dải icon chân bàn phím: nằm giữa nút 😊 (trái) và nút CopyHTPN / micro (phải), chỉ có hình.
// 2–10 icon chọn trong Cài đặt, căn giữa đều hai bên. Chạy trong app (bàn phím của app).
@interface MVDockBar : NSObject
+ (void)setState:(uint64_t)v;   // MVEncodeDock(...)
+ (void)setLayout:(uint64_t)v;  // MVEncodeDockLayout(...)
+ (void)setStyle:(uint64_t)v;   // MVEncodeDockStyle(...)
// dock: UIKeyboardDockView · left: khung nút trái · rightX: mép trái của nút bên phải · tint: màu phím
+ (void)layoutInDock:(UIView *)dock left:(CGRect)left rightX:(CGFloat)rightX tint:(UIColor *)tint;
+ (void)hideInDock:(UIView *)dock;
+ (BOOL)dock:(UIView *)dock containsPoint:(CGPoint)p;
+ (UIView *)hitInView:(UIView *)v point:(CGPoint)p;   // nút chân bàn phím dưới điểm chạm (ưu tiên hơn mọi lớp)   // hàng icon nằm (một phần) ngoài khung chân bàn phím vẫn chạm được
@end
