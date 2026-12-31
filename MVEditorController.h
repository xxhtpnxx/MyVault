#import <UIKit/UIKit.h>

// Full-screen multi-line text editor ("Sửa nội dung").
@interface MVEditorController : UIViewController
@property (nonatomic, copy) void (^onSave)(NSString *text);
@property (nonatomic, copy) void (^onCancel)(void);
- (instancetype)initWithText:(NSString *)text;

// Used inside an app process: shows the editor in its own window on top of the app,
// where the keyboard works normally.
+ (void)setNextWindowLevel:(UIWindowLevel)level;   // lần mở tới: nổi trên khung bàn phím (0 = bình thường)
+ (void)presentInOwnWindowWithText:(NSString *)text
                            onSave:(void (^)(NSString *text))onSave
                          onCancel:(void (^)(void))onCancel;
@end
