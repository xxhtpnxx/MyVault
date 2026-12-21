#import <UIKit/UIKit.h>

// ✨ Sửa script bằng Claude: nhập yêu cầu → Claude trả về các chỗ sửa (tìm/thay) → chạy thử với tin mẫu → lưu (giữ bản cũ để hoàn tác)
// Không phụ thuộc kho dữ liệu: dùng được cả trong bảng CopyHTPN lẫn app Cài đặt.
@interface MVScriptAIEdit : UIViewController
+ (void)presentForScript:(NSString *)name source:(NSString *)src sample:(NSString *)sample
                    from:(UIViewController *)host save:(void (^)(NSString *text))save;
+ (NSString *)runSource:(NSString *)src input:(NSString *)text error:(NSString **)error;   // chạy thử (JavaScriptCore)
+ (void)shareScript:(NSString *)name text:(NSString *)src from:(UIViewController *)host;  // 📤 xuất file .js
@end
