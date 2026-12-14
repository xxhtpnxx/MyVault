#import <UIKit/UIKit.h>

// Bảng câu mẫu 2 khung (kiểu bong bóng · vạch neon, nền #222222).
// Hiện phía trên nút vừa bấm; chạm 1 câu là chèn vào ô đang gõ rồi đóng.
@interface MVSnippetPanel : UIView
+ (void)showSnippets:(NSArray<NSString *> *)snippets title:(NSString *)title fromView:(UIView *)anchor;
+ (void)dismiss;
@end
