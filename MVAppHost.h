#import <UIKit/UIKit.h>

// App process side of the in-app panel. SpringBoard writes a snapshot of the
// history into <app home>/tmp/CopyHTPN and asks the frontmost app to show the
// panel; it then runs inside the app, so the real keyboard works everywhere.
@interface MVAppHost : NSObject
+ (void)show;
+ (BOOL)isShowing;
+ (BOOL)canShowInstantly;
+ (void)prepareScripts;        // thanh nút bàn phím: đọc script của app này (không mở bảng)      // a snapshot from SpringBoard is already here
+ (void)snapshotRefreshed;     // SpringBoard wrote a newer one
+ (void)saveOutgoingPhotos;
+ (void)reapplySettings;       // settings.plist changed (⚙︎ Cài đặt in the panel)    // "Dán tin gộp" for Facebook: photos SpringBoard left in out/ go into Photos
+ (void)prepareKeyFor:(UIResponder *)r;   // ô gõ trong bảng sắp nhận bàn phím
+ (void)warmUp;
@end
