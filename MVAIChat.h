#import <UIKit/UIKit.h>

// 💬 Chat với AI viết tin (giống app Gemini / Claude): tự gõ lệnh, sửa tiếp nhiều lượt, chọn bản ưng rồi dán
@interface MVAIChat : UIViewController
+ (void)presentWithSource:(NSString *)source use:(void (^)(NSString *text))use;
@end
