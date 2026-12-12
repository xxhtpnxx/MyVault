#import <UIKit/UIKit.h>

// System text prompt (CFUserNotification, the same kind of alert iOS uses for
// Apple ID passwords). Unlike a text field inside a SpringBoard overlay window,
// it always gets the keyboard, even while another app is in front.
//
// button: 0 = OK, 1 = Cancel, 2 = Other
extern volatile NSInteger gMVPromptOpen;   // đang hiện ô nhập hệ thống (app tạm mất focus)

@interface MVTextPrompt : NSObject
+ (void)showWithTitle:(NSString *)title
              message:(NSString *)message
          placeholder:(NSString *)placeholder
                 text:(NSString *)text
             okButton:(NSString *)ok
          otherButton:(NSString *)other     // may be nil
           hideWindow:(UIWindow *)window    // hidden while the prompt is up, may be nil
           completion:(void (^)(NSInteger button, NSString *text))completion;

// Same, but keeps `window` on screen: it is only lowered under the system alert
// while the prompt is up, so the CopyHTPN panel stays visible behind it.
+ (void)showWithTitle:(NSString *)title
              message:(NSString *)message
          placeholder:(NSString *)placeholder
                 text:(NSString *)text
             okButton:(NSString *)ok
          otherButton:(NSString *)other
          lowerWindow:(UIWindow *)window
           completion:(void (^)(NSInteger button, NSString *text))completion;
// Several text fields at once (template fields). secure = hide the typing (PIN).
+ (void)showWithTitle:(NSString *)title
              message:(NSString *)message
               fields:(NSArray<NSString *> *)placeholders
               values:(NSArray<NSString *> *)values
               secure:(BOOL)secure
             okButton:(NSString *)ok
           hideWindow:(UIWindow *)window
           completion:(void (^)(NSInteger button, NSArray<NSString *> *texts))completion;
@end
