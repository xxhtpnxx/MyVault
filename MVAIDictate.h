#import <UIKit/UIKit.h>

// 🎙 Nói ra tin: ghi âm lời bạn nói -> chép thành chữ (Gemini nếu có khoá, không thì nhận giọng nói của iPhone)
// -> mở bảng 💬 Chat AI và viết thành bài đăng
@interface MVAIDictate : UIViewController
+ (void)presentUse:(void (^)(NSString *text))use;
@end
