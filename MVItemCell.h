#import <UIKit/UIKit.h>
@class MVItem;

// Row layout like: [app icon + date] | [text (3 lines) or image thumbnail] with folder badge top-right
@interface MVItemCell : UITableViewCell
- (void)configureWithItem:(MVItem *)item folderName:(NSString *)folderName;
// "Chia sẻ" button on photo rows (and bundles); nil hides it
@property (nonatomic, copy) void (^onShare)(UIView *sourceView);
// Group colour of the item's folder: stripe on the left of the card, tinted folder label (nil = none)
@property (nonatomic, strong) UIColor *accentColor;
- (void)configureWithItem:(MVItem *)item folderName:(NSString *)folderName number:(NSInteger)number;
// Ô tick cạnh cột giờ: 0 = ẩn, 1 = chưa tick, 2 = đã tick (số thứ tự tick hiện trong ô)
- (void)setCheckState:(NSInteger)state order:(NSInteger)order;
@property (nonatomic, copy) void (^onCheck)(void);
// ▲▼ trong khung bên phải (luôn hiện): dir -1 = lên, +1 = xuống
@property (nonatomic, copy) void (^onMove)(NSInteger dir);
- (void)setMoveUp:(BOOL)up down:(BOOL)down;
// Settings: "Hiện số thứ tự"
+ (void)setShowNumbers:(BOOL)show;
// Settings: "Vị trí ngày giờ" — 0 small line at the bottom right (default), 1 column on the left
+ (void)setMetaStyle:(NSInteger)style;
+ (void)setContentLines:(NSInteger)n;   // "Số dòng nội dung" (default 4)
// Thumbnail height from Settings ("Cỡ ảnh"): Nhỏ 44 / Vừa 64 / Lớn 110
+ (void)setThumbnailHeight:(CGFloat)height;
// "Ảnh hiển thị": số ảnh / cao / rộng mỗi ảnh, riêng Lịch sử và Yêu thích
+ (void)setPhotoCount:(NSInteger)count height:(CGFloat)h width:(CGFloat)w favorites:(BOOL)fav;
+ (void)setGridOnLeft:(BOOL)left;
+ (void)setGridPosition:(NSInteger)pos;
+ (void)setGridPosition:(NSInteger)pos favorites:(BOOL)fav;     // 0 phải · 1 trái · 2 trên · 3 dưới
+ (void)setTitleStyle:(NSInteger)style favorites:(BOOL)fav;   // "Kiểu tiêu đề" từng tab
+ (void)setPlaceNames:(NSArray<NSString *> *)names;            // tên khu vực để tô 📍        // "Vị trí khung": trái / phải
+ (void)setGridCellSize:(CGFloat)size;   // "Cỡ ô khung bên phải" (20–34)
@property (nonatomic) NSInteger pairState;      // 0 thường, 1/2 trên/dưới của cặp chữ + ảnh, 3 lệch cặp
@property (nonatomic) BOOL favoritesLayout;   // đặt trước configure: dùng cài đặt ảnh của Yêu thích
// Text size from Settings ("Cỡ chữ"), 7–15pt
+ (void)setFontSize:(CGFloat)size;
+ (CGFloat)fontSize;
// Settings: "Cỡ chữ tên mục" (7–18pt)
+ (void)setTitleFontSize:(CGFloat)size;
+ (void)setFontSize:(CGFloat)size favorites:(BOOL)fav;
+ (void)setTitleFontSize:(CGFloat)size favorites:(BOOL)fav;
// Settings: "Chiều cao ô tên" (14–40pt) and "Độ đậm nền ô tên" (10–100%)
+ (void)setTitleHeight:(CGFloat)height;
+ (void)setTitleOpacity:(CGFloat)percent;
@end
