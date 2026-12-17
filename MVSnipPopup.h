#import <UIKit/UIKit.h>

// Bảng câu mẫu 2 khung (kiểu bong bóng · vạch neon, nền #222222).
// Hiện phía trên bàn phím; chạm 1 câu là chèn vào ô đang gõ rồi đóng.
// Nút Thêm / Sắp xếp / Đóng: kiểu 0 = 3 icon giữa dòng tiêu đề, kiểu 1 = hàng nút có chữ dưới tiêu đề (cài đặt snipButtonsStyle).
@interface MVSnipPopup : UIView
+ (void)showKey:(NSString *)key title:(NSString *)title fromView:(UIView *)anchor;   // key: keyBarSnippets / keyBarSnippets2–4
+ (void)dismiss;
+ (UITextView *)editingView;
+ (BOOL)editorAction:(NSString *)act;   // paste / copy / all trên ô nhập câu mẫu (YES = đã làm)   // ô nhập câu mẫu đang mở (nút Dán / chèn chữ của thanh bàn phím vào ô này)
@end
