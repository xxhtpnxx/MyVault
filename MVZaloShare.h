#import <UIKit/UIKit.h>

// "Gửi HD": đang chat Zalo → chọn tin → mở thẳng màn Chia sẻ của Zalo (ảnh gốc + chữ),
// tự gõ tên cuộc trò chuyện vào ô Tìm kiếm và tick đúng người. Bạn tự bấm Gửi.
@interface MVZaloShare : NSObject
// tên cuộc trò chuyện đang mở (đọc tiêu đề trên cùng màn hình chat), nil nếu không đọc được
+ (NSString *)currentChatTitle;
// đang ở trong app Zalo (có màn Chia sẻ của Zalo để mở thẳng)
+ (BOOL)available;
// mở màn Chia sẻ của Zalo với chữ + ảnh, ghi tên người nhận cho phần tự gõ; NO = không mở được (dùng bảng chia sẻ thường)
+ (BOOL)presentText:(NSString *)text files:(NSArray<NSURL *> *)files toChat:(NSString *)chat from:(UIViewController *)vc;
// ghi tên người nhận (dùng khi phải mở bảng chia sẻ thường của iOS)
+ (void)rememberChat:(NSString *)chat;
// bảng chia sẻ của iOS + tự chạm Zalo + ghi tên người nhận cho phần tự gõ
+ (void)presentShareSheetText:(NSString *)text files:(NSArray<NSURL *> *)files toChat:(NSString *)chat from:(UIViewController *)vc;
// lắng nghe lệnh "tự chạm Zalo" (gọi ở mọi tiến trình có giao diện)
+ (void)installAutoPick;
// chạy trong tiến trình màn Chia sẻ của Zalo (share extension): tự gõ tên + tick
+ (void)startInShareExtensionIfNeeded;
// chuyển nhật ký của màn Chia sẻ vào nhật ký chung (app gọi khi trở lại)
+ (void)flushExtensionLog;
@end
