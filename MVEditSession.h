#import <UIKit/UIKit.h>
@class MVItem;

// SpringBoard side of "Sửa nội dung".
//  - Home screen in front: edit right in the CopyHTPN panel.
//  - An app in front: hand the text to that app via the clipboard, the app shows
//    the editor (keyboard works there), and sends the edited text back the same way.
//  - App doesn't answer (not injected): fall back to a one-line system prompt.
@interface MVEditSession : NSObject
+ (void)editItem:(MVItem *)item hostWindow:(UIWindow *)window presenter:(UIViewController *)presenter;
+ (void)appAcknowledged;
+ (void)appFinished:(BOOL)saved;
@end
