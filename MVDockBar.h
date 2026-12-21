#import <UIKit/UIKit.h>
@class MVStore;

// Dải icon chân bàn phím: nằm giữa nút 😊 (trái) và nút CopyHTPN / micro (phải), chỉ có hình.
// 2–10 icon chọn trong Cài đặt, căn giữa đều hai bên. Chạy trong app (bàn phím của app).
@interface MVDockBar : NSObject
+ (void)setState:(uint64_t)v extra:(uint64_t)v2;   // MVEncodeDock(...) + MVEncodeDock2(...)
+ (BOOL)fullWidth;
+ (void)setHideLandscape:(BOOL)h;                    // xoay ngang: ẩn dàn icon                                   // bỏ nút 😊 + nút CopyHTPN, dàn icon trải hết chân bàn phím
+ (void)setOpenPanel:(void (^)(void))open;           // icon "Mở bảng CopyHTPN"
+ (void)setEmojiButton:(UIView *)b;                  // nút 😊 gốc (ẩn khi trải hết) để icon "Emoji" bấm hộ
+ (void)setLayout:(uint64_t)v;  // MVEncodeDockLayout(...)
+ (void)setStyle:(uint64_t)v;   // MVEncodeDockStyle(...)
// dock: UIKeyboardDockView · left: khung nút trái · rightX: mép trái của nút bên phải · tint: màu phím
+ (void)layoutInDock:(UIView *)dock left:(CGRect)left rightX:(CGFloat)rightX tint:(UIColor *)tint;
+ (void)hideInDock:(UIView *)dock;
+ (BOOL)dock:(UIView *)dock containsPoint:(CGPoint)p;
// hàng tin vừa chép (thanh nút trên bàn phím)
+ (NSArray *)recentHistory:(NSUInteger)n;          // MVItem trong Lịch sử, mới nhất trước (trong app)
+ (void)pasteItemWithScript:(id)item;               // khung thư mục: chạy script (thư mục / nút CC·NC), không trùng lần trước
+ (void)pasteItem:(id)item;                         // dán như icon chân bàn phím (chữ / ảnh / cả bộ)
+ (UIMenu *)clipMenuForItem:(id)item;
+ (MVStore *)clientStore;                         // dữ liệu trong app (đọc lại bản chụp nếu đổi)
+ (UIMenu *)folderMenuPick:(void (^)(id folder))pick;   // cây thư mục để chọn (nút 📁 trên thanh)               // nhấn giữ: Dán · ★ Thích vào thư mục · Xoá khỏi Lịch sử
+ (UIView *)hitInView:(UIView *)v point:(CGPoint)p;   // nút chân bàn phím dưới điểm chạm (ưu tiên hơn mọi lớp)   // hàng icon nằm (một phần) ngoài khung chân bàn phím vẫn chạm được
@end
