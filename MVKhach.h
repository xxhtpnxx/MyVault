#import <UIKit/UIKit.h>
@class MVItem;

// 👥 Sổ khách ghép căn: lưu khách + nhu cầu, tự ghép với các căn trong Yêu thích (có % hợp và lý do),
// tin mẫu, gửi nhiều căn qua Zalo, nhắc chăm khách, hẹn đi xem. Dữ liệu lưu ở cài đặt "khachBook".
@interface MVKhach : NSObject
+ (void)setBook:(id)raw;                       // từ cài đặt (SpringBoard) hoặc settings.plist (trong app)
+ (NSArray<NSMutableDictionary *> *)book;
+ (void)saveBook:(NSArray<NSDictionary *> *)book;
+ (NSDictionary *)parseNeed:(NSString *)chat;
+ (NSDictionary *)summary;                    // {active, paused, done, views (sắp tới), listings}  // đọc nhu cầu từ đoạn chat (khu, giá, m², tầng, loại, SĐT)
+ (UIViewController *)appHome;                 // app Sổ khách riêng: màn chính bọc navigation
@end

@interface MVKhach (Quick)
+ (NSDictionary *)customerForPhone:(NSString *)phone;    // khách có SĐT này (nil nếu chưa có)
+ (BOOL)addQuickPhone:(NSString *)phone note:(NSString *)note;  // lưu nhanh số lạ; NO nếu đã có
// 📒 Bài khách tìm nhà trên Facebook: chép nội dung + link bài (trong 2 phút) → hỏi lưu vào Sổ khách (SpringBoard)
+ (void)itemCaptured:(MVItem *)item;
+ (void)saveRecentFromHistory;   // 📒 nút Lưu khách (SpringBoard): bài chép trong 5 phút (+ link) → Sổ khách; nhiều bài thì cho chọn
@end

// Màn hình chính (đẩy vào navigation của bảng CopyHTPN)
@interface MVKhachController : UITableViewController
@end

#ifdef __cplusplus
extern "C"
#endif
void MVKhachOpenInMainFB(NSString *url);   // mở URL trong Facebook CHÍNH (không vào FB clone)
