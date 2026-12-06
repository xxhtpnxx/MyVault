#import <UIKit/UIKit.h>
@class MVItem;

// Row layout like: [app icon + date] | [text (3 lines) or image thumbnail] with folder badge top-right
@interface MVItemCell : UITableViewCell
- (void)configureWithItem:(MVItem *)item folderName:(NSString *)folderName;
// Thumbnail height from Settings ("Cỡ ảnh"): Nhỏ 44 / Vừa 64 / Lớn 110
+ (void)setThumbnailHeight:(CGFloat)height;
// Text size from Settings ("Cỡ chữ"), 13–24pt
+ (void)setFontSize:(CGFloat)size;
+ (CGFloat)fontSize;
@end
