#import <UIKit/UIKit.h>

// Transparent overlay window in SpringBoard holding a draggable floating bubble
// and presenting the CopyHTPN panel. Touches outside the bubble pass through.
@interface MVBubbleWindow : UIWindow
@property (nonatomic) BOOL bubbleEnabled;   // from Settings: "Hiện bong bóng nổi"
@property (nonatomic, copy) BOOL (^canOpen)(void);
@property (nonatomic, copy) BOOL (^openInApp)(void);   // mở bảng trong app đang mở (bàn phím iOS); NO = mở ở SpringBoard // activation check before opening from the bubble
+ (instancetype)shared;
+ (void)requestKeyboardFocusFor:(UIWindow *)window;
- (void)closePanelQuietly;                  // đóng bảng SpringBoard (bảng đã chuyển vào app)   // xin bàn phím máy cho cửa sổ SpringBoard
- (void)showPanel;                          // from bubble: picking an item only copies it
- (void)showPanelPasting:(BOOL)paste;       // from keyboard: picking an item also pastes it
@end
