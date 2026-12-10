#import <UIKit/UIKit.h>
@class MVItem;

// "Xoá bớt ảnh…": chọn 1 hay vài ảnh trong tin ảnh (chép nhầm) để xoá, các ảnh còn lại giữ nguyên thứ tự.
@interface MVImageTrimController : UICollectionViewController
+ (void)presentForItem:(MVItem *)item from:(UIViewController *)host;
@end
