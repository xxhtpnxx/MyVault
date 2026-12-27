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
