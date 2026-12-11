#import <UIKit/UIKit.h>

// Bảng chọn màu: ô xem trước + mã màu · dải màu có sẵn · thanh màu (sắc) · thanh đậm nhạt · thanh sáng tối
// Lưu → onDone(@"RRGGBB") · Bỏ màu → onDone(@"") · Huỷ → không gọi
@interface MVColorSheet : UIViewController
+ (void)presentFrom:(UIViewController *)host title:(NSString *)title hex:(NSString *)hex onDone:(void (^)(NSString *hex))done;
@end
