// Đổi giá một chạm: tìm mọi chỗ ghi giá trong tin (10tr · 9tr5 · 10 triệu · 10.000.000đ),
// đổi sang giá mới đúng kiểu viết, xem trước, lưu + ghi lịch sử giá.
#import <UIKit/UIKit.h>
@class MVItem;

// lịch sử giá theo mã tin: [{ "d": NSDate, "p": giá (đồng) }] (cài đặt "priceHist")
FOUNDATION_EXPORT NSDictionary *gMVPriceHist;

@interface MVPriceChange : NSObject
+ (void)presentForItem:(MVItem *)item from:(UIViewController *)vc;
+ (double)mainPriceOfText:(NSString *)text;                       // giá đầu tiên trong tin (đồng), 0 = không có
+ (NSString *)replacePrice:(double)oldP with:(double)newP inText:(NSString *)text count:(NSUInteger *)n;
+ (NSString *)shortPrice:(double)p;                               // 9500000 → "9tr5"
// nhãn đổi giá gần nhất (≤ 30 ngày): "🔻 giảm 500k · 17/12" — nil nếu không có. up = tăng giá
+ (NSString *)recentChangeLabelForUID:(NSString *)uid up:(BOOL *)up;
@end
