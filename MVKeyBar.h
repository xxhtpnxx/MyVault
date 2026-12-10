#import <UIKit/UIKit.h>

// Thanh nút nằm ngay trên bàn phím (thay SquidExtender): Lịch sử, Thích, Kho, Dán, All, S.Chép, CC, NC, Ẩn.
// Chạy trong app (không chạy trong SpringBoard).
@interface MVKeyBar : NSObject
+ (void)start;                                         // gọi 1 lần trong %ctor của app
+ (void)setEnabled:(BOOL)on;
+ (BOOL)isActive;                                     // đang chạy trong app này + đang bật
+ (CGFloat)barHeight;
// báo cho app bàn phím cao thêm đúng bằng thanh nút -> ô nhập chữ của app tự đẩy lên, không bị che
+ (NSDictionary *)adjustKeyboardInfo:(NSDictionary *)info;
+ (void)setColorsBar:(int)bar button:(int)btn border:(int)border text:(int)text;   // chỉ số bảng màu 0–7
@property (class, nonatomic, copy) void (^openTab)(NSInteger tab);   // 0 Lịch sử · 1 Yêu thích · 2 Kho
@end
