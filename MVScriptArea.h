#import <UIKit/UIKit.h>

// Sửa nhanh: thêm / bớt khu vực (phố) cho script NC, tên chung cư cho script CC.
// Chỉ gõ tên là script tự nhận diện; không phải sửa code.
// Bảng CopyHTPN dùng mặc định; app Cài đặt gán các khối đọc / ghi / tên script bên dưới.
@interface MVScriptAreaController : UITableViewController
@property (nonatomic, copy) NSString *(^readScript)(NSString *name);
@property (nonatomic, copy) void (^writeScript)(NSString *name, NSString *text);
@property (nonatomic, copy) NSString *(^buttonScript)(BOOL cc);
@end
