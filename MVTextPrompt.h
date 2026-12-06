#import <UIKit/UIKit.h>

// System text prompt (CFUserNotification, the same kind of alert iOS uses for
// Apple ID passwords). Unlike a text field inside a SpringBoard overlay window,
// it always gets the keyboard, even while another app is in front.
//
// button: 0 = OK, 1 = Cancel, 2 = Other
@interface MVTextPrompt : NSObject
+ (void)showWithTitle:(NSString *)title
              message:(NSString *)message
          placeholder:(NSString *)placeholder
                 text:(NSString *)text
             okButton:(NSString *)ok
          otherButton:(NSString *)other     // may be nil
           hideWindow:(UIWindow *)window    // hidden while the prompt is up, may be nil
           completion:(void (^)(NSInteger button, NSString *text))completion;
@end
