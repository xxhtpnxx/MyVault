#import <UIKit/UIKit.h>

// Thanh nút nằm ngay trên bàn phím (thay SquidExtender): Lịch sử, Thích, Kho, Dán, All, S.Chép, CC, NC, Ẩn.
// Chạy trong app (không chạy trong SpringBoard).
@interface MVKeyBar : NSObject
+ (void)start;                                         // gọi 1 lần trong %ctor của app
+ (void)setEnabled:(BOOL)on;
@property (class, nonatomic, copy) void (^openTab)(NSInteger tab);   // 0 Lịch sử · 1 Yêu thích · 2 Kho
@end
