#import <UIKit/UIKit.h>

// Compact on-screen keyboard that lives inside the CopyHTPN panel, used for
// search-as-you-type. SpringBoard overlays can't summon the system keyboard
// while an app is in front, and search ignores accents ("mo lao" finds "Mỗ Lao"),
// so plain letters/digits are enough.
@interface MVSearchKeyboard : UIView
@property (nonatomic, copy) void (^onInsert)(NSString *s);
@property (nonatomic, copy) void (^onDelete)(void);
@property (nonatomic, copy) void (^onClear)(void);
@property (nonatomic, copy) void (^onDone)(void);
@property (nonatomic, copy) void (^onAccentInput)(void);   // "Gõ có dấu" -> system prompt
@end
