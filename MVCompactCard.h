#import <UIKit/UIKit.h>
@class MVItem;

// Thẻ tin gọn (giao diện gọn): ảnh vuông · tiêu đề · thông số · [🖼 n ▾] giá · #số · giờ · ✓ chia sẻ ···
// Chạm ảnh = chọn cả ảnh (hiện hàng nút cho ảnh). Chạm "🖼 n ▾" = mở lưới ảnh để tick từng ảnh
// (đánh số theo thứ tự dán) hoặc ⤢ xem ảnh lớn. Màu lấy từ "Màu riêng" (MVColorAccent…).
// mode: 0 bình thường · 1 đã chọn cả ảnh · 2 đang chọn từng ảnh · 3 đã chọn phần chữ (tick ○ cạnh tiêu đề)
// Thông số: hàng chính (giá · m² · số tầng, có khung) + hàng phụ nhỏ (thang máy · slot ô tô · full đồ · MT · PN)
typedef NS_ENUM(NSInteger, MVCompactAction) {
    MVCompactActionPaste = 0,    // Dán ảnh (cả / đã tick)
    MVCompactActionShare,        // Chia sẻ ảnh
    MVCompactActionStamp,        // Đóng dấu
    MVCompactActionPickOrDelete, // mode 1: "Chọn ảnh…" · mode 2: "Xoá k"
    MVCompactActionDownload,     // ⬇︎ tải ảnh (cả / đã tick) về Thư viện Ảnh
    MVCompactActionEnhance,      // ✨ làm sáng ảnh (cả / đã tick), có xem trước
    MVCompactActionMoveLeft,     // ◀ chọn đúng 1 ảnh: dời ảnh sang trái
    MVCompactActionMoveRight,    // ▶ dời sang phải
};
// mode 3 (chữ): 0 Dán chữ · 1 Sao chép · 2 Sửa · 3 Chia sẻ
// mode 4 (chạm tin = xem toàn bộ nội dung): 0 Dán tin · 1 Sao chép · 2 Sửa · 3 Thu gọn

@interface MVCompactCard : UITableViewCell
// Cài đặt "Giao diện gọn": cỡ chữ thông số, cao nút Dán / Chia sẻ…, cỡ nút ✓ chia sẻ ···, cỡ ảnh đại diện
+ (void)setChipFont:(CGFloat)font actionHeight:(CGFloat)actH iconSize:(CGFloat)icon thumbSize:(CGFloat)thumb;
+ (void)prefetchThumbFor:(MVItem *)photos;   // nạp trước ảnh đại diện (cuộn mượt)
- (void)configureText:(MVItem *)text photos:(MVItem *)photos number:(NSInteger)number
               folder:(NSString *)folderName mode:(NSInteger)mode picked:(NSArray<NSNumber *> *)picked;
- (void)setCheckState:(NSInteger)state order:(NSInteger)order;   // 0 ẩn · 1 chưa tick · 2 đã tick (số thứ tự)
// nhấn giữ ô đầu tin chữ: kind = phone/link/map/otp/bank/date/email/client/price/template/note, value = phần nhận ra
@property (nonatomic, copy) void (^onKindHold)(NSString *kind, NSString *value, UIView *source);
@property (nonatomic, copy) void (^onThumb)(void);              // chạm ảnh: dán ảnh luôn (tin chữ: chạm ô trái = dán)
@property (nonatomic, copy) void (^onPhotoTick)(void);         // ô tick góc ảnh: chọn phần ảnh
@property (nonatomic, copy) void (^onView)(void);              // nút 👁: xem toàn bộ nội dung
@property (nonatomic, copy) void (^onMove)(NSInteger dir);     // ▲ -1 · ▼ +1
- (void)setMoveUp:(BOOL)up down:(BOOL)down;
@property (nonatomic, copy) void (^onTextTick)(void);            // ○ cạnh tiêu đề: chọn phần chữ
@property (nonatomic, copy) void (^onCount)(void);               // mở / thu gọn lưới ảnh
@property (nonatomic, copy) void (^onTick)(NSInteger index);
@property (nonatomic, copy) void (^onZoom)(NSInteger index);
@property (nonatomic, copy) void (^onPickAll)(void);             // "Chọn tất cả" / "Bỏ chọn"
@property (nonatomic, copy) void (^onAction)(MVCompactAction action, UIView *source);
@property (nonatomic, copy) void (^onCheck)(void);
@property (nonatomic, copy) void (^onShare)(UIView *source);
// thanh nút ngay dưới tin vừa tick (thay thanh Gom ở đáy bảng): 0 Dán · 1 Chia sẻ · 2 Gộp · 3 Gom · 4 Bỏ chọn
@property (nonatomic, copy) void (^onStrip)(NSInteger which, UIView *source);
- (BOOL)kindTileContainsPoint:(CGPoint)p;   // p theo toạ độ ô: nằm trong ô vuông đầu tin chữ (có nhận diện)?
- (void)setMergeHint:(BOOL)on;            // hiện nút "🔗 Gộp" (cặp chữ + ảnh chưa gộp)
@property (nonatomic, copy) void (^onMerge)(void);
@property (nonatomic) BOOL plainWithPhotos;   // Lịch sử: tin có ảnh cũng hiện chữ thường, không thông số
@property (nonatomic, copy) void (^onCall)(NSArray<NSString *> *phones, UIView *source);   // 📞 (tin có SĐT)
- (BOOL)pasteZoneContainsPoint:(CGPoint)p;
- (UIView *)cardView;   // khung thẻ (để chụp làm ảnh xem trước của menu nhấn giữ)   // p theo toạ độ ô: chạm ở đây mới dán (chữ dòng 1–3 / vùng ảnh / cột trống hàng nút)
- (void)setStripCount:(NSInteger)count;   // 0 = ẩn thanh, n = số tin đang tick
- (void)setAllTicked:(BOOL)on;            // nấc ✓✓ "tất cả" (cả chữ + ảnh đã vào nhóm Gom)
- (void)setTickText:(BOOL)t photo:(BOOL)p; // phần chữ / phần ảnh đang nằm trong nhóm Gom
@property (nonatomic, readonly) NSInteger stripCount;
@property (nonatomic, copy) NSArray<NSString *> *unitUIDs;      // uid phần chữ + phần ảnh của thẻ (để biết thẻ nào hiện thanh nút)
@property (nonatomic, copy) UIMenu *(^moreMenu)(void);           // nút ··· (cùng menu như nhấn giữ)
@property (nonatomic, copy) NSString *dayTitle;                   // thẻ gọn: tiêu đề ngày phía trên thẻ (nil = không có)
@property (nonatomic) BOOL dayGrouped;                            // đang nhóm theo ngày: dòng trên tiêu đề chỉ ghi giờ
@property (nonatomic, strong) UIImage *previewImage;              // xem trước trong Cài đặt: ảnh mẫu, không đọc file
@end
