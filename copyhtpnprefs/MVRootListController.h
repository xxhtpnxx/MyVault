#import <Preferences/PSListController.h>

@interface MVRootListController : PSListController
- (NSString *)pageID;          // "root" hoặc trang con
@end

// Trang con (Bảng, Bàn phím, Thông báo…): cùng Root.plist, chỉ hiện các mục có "page" = trang này
@interface MVPageListController : MVRootListController
@end
