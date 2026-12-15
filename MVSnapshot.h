#import <UIKit/UIKit.h>

// SpringBoard side of the in-app panel.
// Apps are sandboxed and cannot read CopyHTPN's data folder, so before the panel
// opens in an app, SpringBoard writes a snapshot (history, folders, thumbnails,
// app icons, display settings) into that app's own tmp folder. Changes made in
// the app come back as small command files in the same folder.
@interface MVSnapshot : NSObject
// Returns the folder written to (<app home>/tmp/CopyHTPN), or nil if not possible.
+ (NSString *)exportForBundleID:(NSString *)bundleID settings:(NSDictionary *)settings;
// Applies and deletes pending command files from the last exported app.
+ (void)processCommands;
+ (void)syncScriptsToAllApps;
+ (void)dropClientThumbsForUID:(NSString *)uid count:(NSUInteger)n;   // ảnh trong tin vừa đổi: xoá ảnh nhỏ cũ trong các app  // thêm / xoá script: chép ngay sang mọi app đã mở bảng (không cần mở lại bảng)
+ (void)collectAllAppLogs;   // pull in app logs (and pending changes) from every app seen so far
@end
