#import <UIKit/UIKit.h>
@class MVItem, MVOwner;

// "Đầu chủ" của một tin: chọn / đổi / bỏ người đưa nguồn, thêm người mới,
// lưu số tìm thấy trong tin thành đầu chủ, đặt làm mặc định cho thư mục.
// Mở từ nhấn giữ tin → Đầu chủ. Trình bày trong UINavigationController.
@interface MVOwnerPicker : UITableViewController
- (instancetype)initWithItem:(MVItem *)item;
+ (void)call:(MVOwner *)owner;      // mở cuộc gọi
+ (void)zalo:(MVOwner *)owner;      // mở Zalo
@end
