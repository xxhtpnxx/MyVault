#import <UIKit/UIKit.h>

// Thanh nút nằm ngay trên bàn phím (thay SquidExtender): Lịch sử, Thích, Kho, Dán, All, S.Chép, CC, NC, Ẩn.
// Chạy trong app (không chạy trong SpringBoard).
@class MVFolder;
@interface MVKeyBar : NSObject
+ (void)start;
+ (void)setHideLandscape:(BOOL)h;                     // xoay ngang: ẩn thanh nút
+ (void)setSnippets:(NSString *)s forKey:(NSString *)key;     // Mẫu 2 / 3 / 4 (keyBarSnippets2…4)
+ (NSString *)scriptNameForText:(NSString *)t;
+ (BOOL)textLooksCC:(NSString *)t folder:(MVFolder *)f;    // tin chung cư? (theo tên thư mục trước, rồi theo chữ)           // script CC (chung cư / căn hộ) hoặc NC, nil = chưa có                                         // gọi 1 lần trong %ctor của app
+ (void)setEnabled:(BOOL)on;
+ (BOOL)isActive;                                     // đang chạy trong app này + đang bật
+ (CGFloat)barHeight;
+ (BOOL)insideActive;                         // đang gắn trong bàn phím hệ thống
+ (void)placeInsideKeyboard:(UIView *)impl;  // gọi sau khi bàn phím xếp phím
+ (UIView *)accessoryFor:(UIResponder *)r original:(UIView *)orig;   // gắn thanh làm inputAccessoryView của ô gõ
// Lớp con tự viết lại inputAccessoryView (vd ô Tìm kiếm của màn hình chính): gắn thêm thanh vào lớp đó.
// Trả về YES nếu vừa gắn (cần reloadInputViews).
+ (BOOL)coverClassOf:(UIResponder *)r base:(Class)base;
+ (BOOL)containsPoint:(CGPoint)p inView:(UIView *)v;   // chạm vào thanh (nằm ngoài khung bàn phím)
// báo cho app bàn phím cao thêm đúng bằng thanh nút -> ô nhập chữ của app tự đẩy lên, không bị che
+ (NSDictionary *)adjustKeyboardInfo:(NSDictionary *)info;
+ (void)setSnippets:(NSString *)s;                       // SpringBoard: câu mẫu (cách nhau |)
+ (void)setOrder:(NSArray<NSString *> *)ids;           // mã nút theo thứ tự (1–15 nút)
+ (void)setButtonWidth:(int)idx;                       // 0 = 100% · 1 95 · 2 90 · 3 85 · 4 80 · 5 75 · 6 70 · 7 60 (% bề ngang)
+ (void)setButtonSize:(int)idx;                        // 0 vừa (32) · 1 26 · 2 28 · 3 30 · 4 34 · 5 36 · 6 40 · 7 44
+ (void)setCustomColors:(uint32_t)bar button:(uint32_t)btn border:(uint32_t)border text:(uint32_t)text;   // 0x01RRGGBB, 0 = theo bảng màu
+ (void)setColorsBar:(int)bar button:(int)btn border:(int)border text:(int)text;   // chỉ số bảng màu 0–7
@property (class, nonatomic, copy) void (^openTab)(NSInteger tab);   // 0 Lịch sử · 1 Yêu thích · 2 Kho
+ (NSString *)takeOpenFolder;   // thư mục mà nút "T.mục CC / NC" muốn mở (lấy 1 lần)
+ (void)setStyle:(NSInteger)style;
+ (void)set3DSettings:(NSDictionary *)d;   // SpringBoard
+ (void)reload3D;
+ (NSArray<NSNumber *> *)encode3D:(NSDictionary *)d;   // SpringBoard: 4 trạng thái notify   // 0 giống bàn phím (3D), 1 phẳng
// dải icon chân bàn phím dùng chung các thao tác của thanh nút
+ (void)performAction:(NSString *)act;     // ls yt kho paste all copy cc nc hide clear tag ai can undo redo left right top
+ (NSArray<NSString *> *)snippets;
+ (NSArray<NSString *> *)snippetsForKey:(NSString *)key;   // keyBarSnippets / keyBarSnippets2–4
+ (void)saveSnippets:(NSArray<NSString *> *)list forKey:(NSString *)key;   // lưu (SpringBoard ghi cài đặt; trong app gửi lệnh)
+ (void)insertText:(NSString *)text;
+ (void)clearField;
+ (void)runScriptAuto;
+ (UIButton *)make3DButton;   // nút phím 3D (theo cài đặt 3D của thanh nút)
+ (CGFloat)depth3D;
+ (void)set3DButton:(UIButton *)b corner:(CGFloat)r;   // bo góc riêng (pt), < 0 = theo cài đặt 3D
+ (NSString *)buttonScriptName:(BOOL)cc;   // script nút CC / NC (đã chọn, hoặc file tên giống cc / nc)
+ (BOOL)prefBool:(NSString *)key def:(BOOL)def;
+ (void)warmScripts;                                   // nạp sẵn script nút CC / NC
+ (NSInteger)prefInt:(NSString *)key def:(NSInteger)def;
+ (NSString *)prefString:(NSString *)key;
+ (void)rememberPref:(NSString *)key value:(id)value;   // ghi đè tạm trong app (tới khi bản chụp cập nhật)
+ (void)rebuildButtons;   // cài đặt thanh bàn phím (snapshot trong app)
+ (void)transformText:(NSString *)mode;   // up / low / title / sent / tidy / nolines
+ (UIView *)barView;
+ (UIResponder *)currentResponder;
+ (void)refreshClips;   // hàng tin vừa chép trên cùng
@end
