#import <UIKit/UIKit.h>
@class MVItem;

// Thẻ tin gọn (giao diện gọn): ảnh vuông · tiêu đề · thông số · [🖼 n ▾] giá · #số · giờ · ✓ chia sẻ ···
// Chạm ảnh = chọn cả ảnh (hiện hàng nút cho ảnh). Chạm "🖼 n ▾" = mở lưới ảnh để tick từng ảnh
// (đánh số theo thứ tự dán) hoặc ⤢ xem ảnh lớn. Màu lấy từ "Màu riêng" (MVColorAccent…).
// mode: 0 bình thường · 1 đã chọn cả ảnh · 2 đang chọn từng ảnh
typedef NS_ENUM(NSInteger, MVCompactAction) {
    MVCompactActionPaste = 0,    // Dán ảnh (cả / đã tick)
    MVCompactActionShare,        // Chia sẻ ảnh
    MVCompactActionStamp,        // Đóng dấu
    MVCompactActionPickOrDelete, // mode 1: "Chọn ảnh…" · mode 2: "Xoá k"
};

@interface MVCompactCard : UITableViewCell
- (void)configureText:(MVItem *)text photos:(MVItem *)photos number:(NSInteger)number
               folder:(NSString *)folderName mode:(NSInteger)mode picked:(NSArray<NSNumber *> *)picked;
- (void)setCheckState:(NSInteger)state order:(NSInteger)order;   // 0 ẩn · 1 chưa tick · 2 đã tick (số thứ tự)
@property (nonatomic, copy) void (^onThumb)(void);
@property (nonatomic, copy) void (^onCount)(void);               // mở / thu gọn lưới ảnh
@property (nonatomic, copy) void (^onTick)(NSInteger index);
@property (nonatomic, copy) void (^onZoom)(NSInteger index);
@property (nonatomic, copy) void (^onPickAll)(void);             // "Chọn tất cả" / "Bỏ chọn"
@property (nonatomic, copy) void (^onAction)(MVCompactAction action, UIView *source);
@property (nonatomic, copy) void (^onCheck)(void);
@property (nonatomic, copy) void (^onShare)(UIView *source);
@property (nonatomic, copy) UIMenu *(^moreMenu)(void);           // nút ··· (cùng menu như nhấn giữ)
@end
