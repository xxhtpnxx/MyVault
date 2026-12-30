#import <UIKit/UIKit.h>

// ✍️ Giọng viết của bạn: tối đa 5 bài mẫu, AI học cách viết (bố cục, emoji, câu chữ) từ các bài này.
// Lưu ở cài đặt "aiVoiceSamples" (SpringBoard). Màn sửa dùng chung cho app (bàn phím) và Cài đặt.
#define kMVAIVoiceMax 5
NSArray<NSString *> *MVAIVoiceClean(id v);

@interface MVAIVoiceEditor : UITableViewController
+ (instancetype)editorWithSamples:(NSArray<NSString *> *)samples save:(void (^)(NSArray<NSString *> *samples))save;
@end
