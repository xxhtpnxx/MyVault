#import <UIKit/UIKit.h>
@class MVItem;

// Thẻ tin kiểu mới cho Lịch sử / Yêu thích: 1 Thẻ ngang · 2 Gọn · 3 Ảnh lớn (0 = ô cũ MVItemCell)
// Một thẻ gộp cặp chữ + ảnh: text = tin chữ (có thể nil), photos = mục ảnh (có thể nil)
@interface MVCardCell : UITableViewCell
+ (void)setStyle:(NSInteger)style favorites:(BOOL)fav;
+ (NSInteger)styleForFavorites:(BOOL)fav;
+ (void)setLines:(NSInteger)lines;          // "Số dòng nội dung" của thẻ, 1–8
- (void)configureText:(MVItem *)text photos:(MVItem *)photos style:(NSInteger)style
               folder:(NSString *)folderName number:(NSInteger)number;
@property (nonatomic, strong) UIColor *accentColor;
@property (nonatomic, copy) void (^onShare)(UIView *sourceView);
@property (nonatomic, copy) void (^onDownload)(void);   // ⬇︎ tải ảnh của thẻ về máy
@property (nonatomic, copy) void (^onCheck)(void);
@property (nonatomic, copy) void (^onMove)(NSInteger dir);
@property (nonatomic, copy) void (^onPhotoTap)(void);   // bấm vùng ảnh = chọn mục ảnh của cặp
@property (nonatomic, copy) void (^onMore)(void);       // "Xem thêm" / "Thu gọn": cần tải lại dòng
- (void)setCheckState:(NSInteger)state order:(NSInteger)order;
- (void)setMoveUp:(BOOL)up down:(BOOL)down;
// dùng chung với thẻ gọn (MVCompactCard)
+ (NSString *)cardTitleForItem:(MVItem *)item;               // tên đặt / dòng đầu bỏ emoji
+ (NSArray<NSString *> *)cardSpecsForText:(NSString *)text;  // "4 tầng", "1PN", "45m²", "MT 5m", "22tr"
+ (UIImage *)cachedThumbForKey:(NSString *)key;
+ (void)cacheThumb:(UIImage *)img forKey:(NSString *)key;
@end
