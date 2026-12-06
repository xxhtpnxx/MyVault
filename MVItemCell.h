#import <UIKit/UIKit.h>
@class MVItem;

// Row layout like: [app icon + date] | [text (3 lines) or image thumbnail] with folder badge top-right
@interface MVItemCell : UITableViewCell
- (void)configureWithItem:(MVItem *)item folderName:(NSString *)folderName;
@end
