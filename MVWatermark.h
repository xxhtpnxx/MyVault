#import <UIKit/UIKit.h>
@class MVItem;

// 🖼 Đóng dấu ảnh: tên + SĐT (+ logo) lên cả loạt ảnh của tin, 3 mẫu dấu lưu sẵn,
// tự che số nhà / biển số / khuôn mặt. Kết quả chép vào bộ nhớ tạm → thành tin ảnh mới trong Lịch sử.
@interface MVWatermark : NSObject
+ (UIImage *)stamp:(UIImage *)img style:(NSDictionary *)style logo:(UIImage *)logo;
+ (UIImage *)coverSensitive:(UIImage *)img;    // làm mờ số nhà, biển số, mặt người (Vision, chạy nền)
@end

@interface MVWatermarkController : UIViewController
+ (void)presentForItem:(MVItem *)item from:(UIViewController *)host;
@end
