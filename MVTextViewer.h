// Xem toàn bộ chữ của tin (giá tô cam) + nút Dán · Chép · Sửa · 💰 Giá.
// MVPresentInOwnWindow: hiện 1 màn trong cửa sổ riêng trên cùng (dùng được cả khi đang ở khung đè bàn phím).
#import <UIKit/UIKit.h>
@class MVItem;

FOUNDATION_EXPORT void MVPresentInOwnWindow(UIViewController *vc);
// mở cửa sổ riêng rồi gọi run(host): trong run hãy present 1 màn từ host (đóng màn đó = bỏ cửa sổ)
FOUNDATION_EXPORT void MVRunInOwnWindow(void (^run)(UIViewController *host));
FOUNDATION_EXPORT void MVOwnWindowNext(UIWindowLevel level, void (^onClose)(void));   // cửa sổ riêng lần mở tới: tầng (0 = mặc định) + báo khi đóng

@interface MVTextViewer : UIViewController
// paste: nil = ẩn nút Dán. from: nil = tự mở trong cửa sổ riêng
+ (void)showItem:(MVItem *)item from:(UIViewController *)from paste:(void (^)(void))paste;
@end
