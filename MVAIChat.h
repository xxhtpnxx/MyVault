#import <UIKit/UIKit.h>

// 💬 Chat với AI viết tin (giống app Gemini / Claude): tự gõ lệnh, sửa tiếp nhiều lượt, chọn bản ưng rồi dán
@interface MVAIChat : UIViewController
+ (void)presentWithSource:(NSString *)source use:(void (^)(NSString *text))use;
// autoCmd: mở ra là viết luôn với lệnh này (dùng cho 🎙 Nói ra tin)
+ (void)presentWithSource:(NSString *)source autoCmd:(NSString *)autoCmd use:(void (^)(NSString *text))use;
// ✍️ Giọng viết của bạn (bài mẫu)
+ (void)presentVoiceEditor;
@end
