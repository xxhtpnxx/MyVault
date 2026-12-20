// ✅ Phê duyệt bài (thu phí): sổ thành viên trả tiền để được auto duyệt bài trong nhóm Facebook.
// Mỗi người: Stt, tên, link FB, Zalo, ngày đăng ký, ngày hết hạn, các lần chuyển khoản.
// Gia hạn 1–12 tháng · thống kê tiền theo tháng / năm / từng người.
// Lưu ở cài đặt "duyetBook" (SpringBoard), trong app đọc từ settings.plist như Sổ khách.
#import <UIKit/UIKit.h>

@interface MVDuyet : NSObject
+ (void)setBook:(id)raw;                                   // từ cài đặt (SpringBoard) / settings.plist (trong app)
+ (NSMutableArray<NSMutableDictionary *> *)book;
+ (void)save;
+ (NSUInteger)expiringSoonCount;                           // đang dùng, còn ≤ 30 ngày hoặc đã hết hạn
+ (void)setBank:(id)raw;                                   // tài khoản nhận tiền (VietQR): {bin, bank, acc, name}
+ (NSDictionary *)bank;
+ (void)sbDailyCheck;
+ (void)setNotifOK:(BOOL)ok;                                      // SpringBoard (mỗi giờ): app chưa được phép thông báo thì báo bằng toast + số trên icon
+ (void)refreshReminders;                                  // chỉ trong app Phê duyệt: đặt lại thông báo nhắc hạn + số trên icon
@end

@interface MVDuyetController : UITableViewController
@end
