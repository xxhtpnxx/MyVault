#import <UIKit/UIKit.h>

// Main panel: segmented "Lịch sử / Yêu thích", folder sidebar on the left, item list on the right.
@interface MVPanelController : UIViewController
@property (nonatomic, copy) void (^onDismiss)(void);
@property (nonatomic) BOOL pasteOnSelect;
// Folder sidebar width in Yêu thích (Settings slider / drag the sidebar edge)
+ (void)setSidebarWidth:(CGFloat)width;
+ (void)setSidebarRowHeight:(CGFloat)height;
+ (void)setSidebarTextAlignment:(NSInteger)alignment; // 0 trái, 1 giữa, 2 phải   // folder row height, 26–80pt
+ (void)setLockPIN:(NSString *)pin;           // Settings: "Mã khoá thư mục" (empty = locking off)
+ (void)setAutoPair:(BOOL)on;
+ (void)setPairAllFolders:(BOOL)all picked:(NSArray<NSString *> *)ids;
+ (void)setSearchKeyboard:(NSInteger)k;
+ (void)setSearchHandoff:(BOOL (^)(NSInteger tab, NSString *folderID))handoff;   // SpringBoard: mở tìm kiếm trong app
+ (void)requestOpenTab:(NSInteger)tab folderName:(NSString *)name;
+ (void)requestOpenDuyet;                                                      // icon màn hình chính: mở thẳng Phê duyệt bài
+ (void)requestOpenKhach;                                                      // icon màn hình chính: mở thẳng Sổ khách
+ (void)requestShareToChat:(NSString *)chat;   // Gửi HD: tin chọn tiếp theo (trong 2 phút) được chia sẻ thẳng cho cuộc trò chuyện này   // 0 Lịch sử · 1 Yêu thích · 2 Kho (nút script SquidExtender)
+ (void)requestFilterSheet;   // lần mở bảng tới: hiện 🎨 Lọc căn
+ (void)requestStartSearchTab:(NSInteger)tab folder:(NSString *)folderID;        // app: mở bảng là vào tìm kiếm ngay            // 0 bàn phím máy, 1 bàn phím CopyHTPN                  // Settings: "Ghép cặp tin + ảnh tự động"
+ (void)setHideMergedInHistory:(BOOL)hide;     // ⚙︎ "Ẩn tin gộp khỏi Lịch sử"
+ (void)setHideFavoritesInHistory:(BOOL)hide;  // Settings: "Ẩn mục đã lưu Yêu thích khỏi Lịch sử"
- (void)closePanel;   // same as tapping Xong // opened from the keyboard: picking an item also pastes it
@end
