#import <UIKit/UIKit.h>

@class MVItem;

// Soạn hợp đồng thuê nhà từ mẫu Word của bạn (MVHopDongTemplate.h).
// Claude (API key ở Cài đặt → CopyHTPN → FBMagic · Claude AI) đọc tin căn, đọc ảnh CCCD,
// viết lại "thoả thuận khác" thành điều khoản. Xuất file .docx rồi mở bảng Chia sẻ.
@interface MVHopDong : NSObject
+ (void)presentForItem:(MVItem *)item from:(UIViewController *)vc;   // item có thể nil (hợp đồng trống)
+ (void)presentWithText:(NSString *)text from:(UIViewController *)vc;   // app Hợp Đồng: nội dung đang chép
+ (void)presentHistoryFrom:(UIViewController *)vc;                      // app Hợp Đồng: hợp đồng đã soạn
+ (UIViewController *)homeController;                                   // app Hợp Đồng: màn chính (soạn mới + danh sách đã soạn)
@end
