#import <UIKit/UIKit.h>

// "Gửi căn" (nút trên bàn phím) trong Messenger / Zalo / Facebook: công tắc chạy "Script khi dán" của thư mục.
// Nhấn giữ nút để bật / tắt. Mỗi app nhớ riêng (NSUserDefaults của app), mặc định tắt.
BOOL MVSendScriptApp(void);                 // đang ở Messenger, Zalo hoặc Facebook
BOOL MVSendScriptOn(void);
void MVSendScriptToggle(void);              // đổi + báo + rung + cập nhật nhãn trên mọi nút
void MVSendScriptBadge(UIButton *b);        // đổi icon nút "Gửi căn" theo công tắc (bật = cuộn giấy)
void MVSendScriptAttach(UIButton *b);       // icon + nhấn giữ để bật / tắt
