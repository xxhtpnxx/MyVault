#import <UIKit/UIKit.h>

// Thông báo nhỏ kiểu "đảo động" (nở ra từ Dynamic Island) khi sao chép / dán. Chỉ chạy trong SpringBoard.
@interface MVToast : NSObject
+ (void)setEnabled:(BOOL)on copy:(BOOL)copy paste:(BOOL)paste haptic:(BOOL)haptic;
+ (void)setWidth:(CGFloat)w height:(CGFloat)h border:(BOOL)border borderColor:(NSInteger)mode glow:(CGFloat)glow;
+ (void)suppressCopy;
+ (void)showCopyText:(NSString *)text images:(NSUInteger)images;
+ (void)showPaste:(NSString *)text images:(NSUInteger)images;
@end
