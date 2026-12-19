// Khung danh sách tin nổi trên bàn phím (5 tin chữ / 5 tin ảnh / 1 thư mục): hiện trọn nội dung, chạm để dán
#import <UIKit/UIKit.h>

@interface MVClipList : NSObject
+ (void)showRecentText:(UIView *)anchor;
+ (void)showRecentImages:(UIView *)anchor;
+ (void)showRecentBoth:(UIView *)anchor;     // nút "Gần đây": 2 cột chữ | ảnh
+ (void)showFolder:(NSString *)folderID from:(UIView *)anchor;
+ (NSString *)folderButtonTitle;            // "📁 tên thư mục" (hoặc "📁 Chọn thư mục")
+ (UIMenu *)folderPickMenu;                 // (cũ) menu chọn thư mục
+ (void)showFolderPicker:(UIView *)anchor;   // nhấn giữ nút 📁: bảng chọn thư mục kiểu FBMagic
+ (BOOL)showGroup:(BOOL)cc from:(UIView *)anchor openFull:(void (^)(void))openFull;   // T.mục CC / NC: mở nhanh thư mục con lần trước
+ (void)shareItem:(id)item;                 // bảng chia sẻ mặc định iOS: chữ + ảnh gốc
+ (void)dismiss;
@end
