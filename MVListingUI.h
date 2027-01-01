#import <UIKit/UIKit.h>
@class MVItem;

// Phần dùng chung cho danh sách tin (Gửi căn / Gửi HD / FBMagic / khung T.mục NC·CC):
// thông số chữ màu không nền, dải ảnh vuốt ngang, nút không nền có vạch ngăn.
NSAttributedString *MVListingSpecs(MVItem *text, UIFont *font);   // " · 18tr · 60m² · 7T · 4PN" (rỗng nếu không đọc được)
void MVListingStyleButton(UIButton *b, UIColor *color, BOOL separatorLeft);
NSString *MVListingModeKey(NSString *place);                    // khoá nhớ kiểu hiển thị theo nơi
BOOL MVListingStripMode(NSString *place);                       // YES = 🖼 Ảnh trải ngang
void MVListingSetStripMode(NSString *place, BOOL on);

@interface MVListingStrip : UIScrollView
@property (nonatomic, copy) void (^onTap)(NSUInteger index);
@property (nonatomic) CGFloat side;            // cạnh ô ảnh (mặc định 80)
- (void)showItem:(MVItem *)photo;              // nil = trống
@end

// ---- Kiểu hiển thị tin (chung cho Gửi căn / Gửi HD / FBMagic / T.mục NC·CC) ----
// 0 = cũ · 1 = Ảnh to (ảnh 92, nhãn thông số, thanh nút ở dưới) · 2 = Thanh nút (ảnh 72, thanh nút cạnh chữ)
NSInteger MVListingLook(void);
BOOL MVListingBarText(void);                 // YES = nút có chữ, NO = chỉ icon
void MVListingSetLook(NSInteger look, BOOL barText);
UIMenu *MVListingLookMenu(void (^changed)(void));
UIMenu *MVListingLogoMenu(void (^changed)(void));
void MVListingSendXoalogo(MVItem *item);      // ✨ gửi ảnh của tin sang XoalogoHTPN
void MVListingRestoreOrig(MVItem *item);      // ↩ lấy lại ảnh gốc (trước khi sửa / làm sáng)
UIMenu *MVListingLogoStylesMenu(void (^changed)(void));
UIMenu *MVListingImgMenu(void (^changed)(void));      // 🖼 Ảnh khi đăng: đổi ảnh bìa · đảo thứ tự · ghép ảnh bìa   // menu chọn kiểu (gắn vào nút trên thanh tiêu đề)
NSString *MVListingCleanTitle(NSString *line);     // bỏ emoji / ký hiệu ở đầu và cuối dòng tiêu đề
NSAttributedString *MVListingStatus(NSDate *posted, NSUInteger posts, NSString *extra);   // "● hôm nay · đăng 3 lần"
NSAttributedString *MVListingSpecsMuted(MVItem *t, UIFont *font);                         // "18tr · 60m² · 7T" xám, giá xanh

// Nhãn thông số nhỏ: [18tr] [60m²] [7T] [4PN] (giá màu xanh)
@interface MVListingChips : UIView
- (void)showItem:(MVItem *)t;
@end

#define kMVBarH 20   // chiều cao thanh nút (vùng chạm vẫn 30)
// Thanh nút chia vạch: nền tối bo góc, nút icon xám (Xoá đỏ), Dán xanh ở cuối
@interface MVListingBar : UIView
@property (nonatomic) BOOL showText;
- (UIButton *)addSym:(NSString *)sym title:(NSString *)title tag:(NSInteger)tag danger:(BOOL)danger;
- (UIButton *)addPaste;                                  // nút "Dán" xanh ở cuối
- (void)setTitle:(NSString *)title forTag:(NSInteger)tag; // đổi chữ (vd số ảnh)
@end

// ---- Ảnh nhỏ của tin: nhớ trong bộ nhớ + lưu đĩa (mở lại danh sách là hiện ngay, không chờ SpringBoard chép ảnh) ----
UIImage *MVListingThumbCached(MVItem *it);                       // có sẵn thì trả ngay (đọc nhanh), không thì nil
void MVListingThumbLoad(MVItem *it, void (^done)(UIImage *img));  // tải nền + tự thử lại; done gọi trên main (chỉ khi có ảnh)
void MVListingThumbPrefetch(NSArray<MVItem *> *items);           // làm nóng trước cho các tin sắp hiện

// Hàng công tắc nhanh 🖼 Ảnh khi đăng (đặt ngay trên danh sách tin): [🔀 Đổi bìa] [↕️ Đảo] [🧩 Ghép] [⚙︎]
@interface MVImgVaryBar : UIView
@end

// 💬 Bình luận: chữ dán kèm ảnh ghép (đầy đủ = nguyên tin / script; ngắn = theo mẫu "cmtShortTpl")
BOOL MVCommentShort(void);
NSString *MVCommentShortText(MVItem *t);
BOOL MVListingGridCaption(void);   // 🧩 chữ trên ảnh ghép tất cả: đang bật?

// Hàng công tắc chung trên danh sách tin: Ngang · Kiểu · Bìa · Đảo · Ghép · 🖼 All · ⚙︎
@interface MVListTools : UIView
- (instancetype)initWithFrame:(CGRect)f strip:(BOOL)strip onStrip:(void (^)(void))onStrip onLook:(void (^)(void))onLook;
@end
UIMenu *MVListingAllMenu(void (^changed)(void));   // 🖼 All: cách dán bình luận (chữ ngắn / đầy đủ, mẫu, chữ trên ảnh ghép)
UIViewController *MVListingTopVC(void);
