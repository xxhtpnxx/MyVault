#import <UIKit/UIKit.h>
@class MVItem;

// Full-screen photo viewer: swipe between the photos of an item, pinch to zoom,
// tap or swipe down to close. In an app the big photos come from SpringBoard
// (thumbnail shown until they arrive).
@interface MVImageViewer : UIViewController
+ (void)presentForItem:(MVItem *)item from:(UIViewController *)presenter;
+ (void)presentForItem:(MVItem *)item from:(UIViewController *)presenter index:(NSUInteger)index;   // mở ở ảnh thứ index
@end

// "Thùng rác": what was deleted in the last 7 days, restore or delete for good.
@interface MVTrashController : UITableViewController
@end
