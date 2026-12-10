#import <UIKit/UIKit.h>

// Floating card that holds the CopyHTPN panel: rounded on all four corners,
// inset from the screen edges, always dark, height from Settings, and it
// shrinks to stay above the keyboard. Tap outside or drag the grabber down to close.
@interface MVCardContainer : UIViewController
@property (nonatomic, copy) void (^onRequestClose)(void);   // outside tap / drag down
@property (nonatomic) BOOL instant;                          // hiện / tắt ngay, không trượt (đè lên bàn phím)
@property (nonatomic, copy) void (^onWillHide)(void);        // ngay trước khi bảng biến mất
- (instancetype)initWithContent:(UIViewController *)content;
- (void)dismissCardWithCompletion:(void (^)(void))completion;
+ (void)setHeightRatio:(CGFloat)ratio;                       // 0.5 – 0.95 of the screen
@end
