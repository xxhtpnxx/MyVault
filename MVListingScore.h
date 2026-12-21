#import <UIKit/UIKit.h>
@class MVItem;

// ⭐ Claude chấm điểm tin đăng (thang 10): điểm tốt, chỗ thiếu, bản viết lại (chỗ chưa biết để [điền …], không bịa)
@interface MVListingScore : UIViewController
+ (void)presentForItem:(MVItem *)item from:(UIViewController *)host;
@end
