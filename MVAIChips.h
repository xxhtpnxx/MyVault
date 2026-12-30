#import <UIKit/UIKit.h>

// Nút lệnh nhanh của bảng 💬 Chat AI: [{ "t": tên nút, "c": câu lệnh }]
// Lưu ở cài đặt "kbAIChips" (SpringBoard); sửa được ngay trên bảng chat và trong Cài đặt
NSArray<NSDictionary *> *MVAIChipsDefault(void);
NSArray<NSDictionary *> *MVAIChipsClean(id v);      // lọc dữ liệu hỏng; rỗng -> nil

@interface MVAIChipsEditor : UITableViewController
+ (instancetype)editorWithChips:(NSArray<NSDictionary *> *)chips save:(void (^)(NSArray<NSDictionary *> *chips))save;
@end

// Hộp sửa 1 nút (dùng chung): chip = nil -> thêm mới
void MVAIChipEditAlert(UIViewController *from, NSDictionary *chip, void (^done)(NSDictionary *chip));
