#import <UIKit/UIKit.h>

// "Lấy từ CopyVault": Cách A tick nhóm → chép hết vào Lịch sử; chạm ⓘ một nhóm → Cách B chọn từng tin
@interface MVCVGroupsController : UITableViewController
@property (nonatomic, copy) NSArray<NSDictionary *> *groups;          // { name, key, count } (SpringBoard trả về)
@property (nonatomic, copy) void (^onFinished)(NSString *message);    // đã chép xong
@end
