// 📣 Phiên đăng: chọn tin + nhóm → chia mỗi nhóm 1 tin (không lặp tin vừa đăng ở nhóm đó),
// thanh nổi dẫn từng bước: Mở nhóm · Dán tin · Đã đăng ✓ (bạn tự bấm Đăng trên Facebook), nghỉ giữa các nhóm.
#import <UIKit/UIKit.h>

@interface MVPostSession : NSObject
+ (void)start;          // nút "Phiên" trên thanh nút: có phiên dở thì hiện lại thanh, không thì mở bảng chuẩn bị
+ (BOOL)isRunning;
@end
