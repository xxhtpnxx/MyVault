#import <UIKit/UIKit.h>

// Main panel: segmented "Lịch sử / Yêu thích", folder sidebar on the left, item list on the right.
@interface MVPanelController : UIViewController
@property (nonatomic, copy) void (^onDismiss)(void);
@property (nonatomic) BOOL pasteOnSelect; // opened from the keyboard: picking an item also pastes it
@end
