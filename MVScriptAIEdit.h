#import <UIKit/UIKit.h>

// ✨ Sửa script bằng Claude: nhập yêu cầu → Claude trả về các chỗ sửa (tìm/thay) → chạy thử với tin mẫu → lưu (giữ bản cũ để hoàn tác)
@interface MVScriptAIEdit : UIViewController
+ (void)presentForScript:(NSString *)name from:(UIViewController *)host;
@end
