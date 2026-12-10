#import <UIKit/UIKit.h>

// "⚙︎ Cài đặt" inside the panel: the same settings as Cài đặt → CopyHTPN, built from the
// Settings bundle's Root.plist (switches, sliders, choices, text). Buttons that need the
// Settings app (kích hoạt, sao lưu, màu riêng…) stay there.
@interface MVSettingsController : UITableViewController
// SpringBoard: Root.plist items and current values (handed to apps inside the snapshot settings)
+ (NSArray<NSDictionary *> *)bundleSpec;
+ (NSDictionary *)currentPrefs;
// Called after each change (the panel refreshes its look)
@property (nonatomic, copy) void (^onChange)(NSString *key, id value);
// The data behind the panel was replaced (khôi phục, CopyVault) in an app: close so it reopens fresh
@property (nonatomic, copy) void (^onNeedsReopen)(void);
// Trang đang hiện: "root" (mặc định) hoặc trang con (Bảng, Bàn phím…)
@property (nonatomic, copy) NSString *pageID;
@end
