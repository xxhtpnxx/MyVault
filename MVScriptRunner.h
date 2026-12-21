#import <Foundation/Foundation.h>
@class MVItem, MVFolder;

// "Script khi dán": a SquidExtender-style JavaScript file (function main(text) -> string,
// may be async) attached to a folder. Each paste of an item in that folder runs the
// script on the item's original text, so every paste is a new random version.
//
// Scripts live in <data>/Scripts (SpringBoard). The in-app panel gets a copy in
// <app tmp>/CopyHTPN/scripts with every snapshot.
@interface MVScriptRunner : NSObject
+ (NSString *)scriptsDirectory;                       // depends on client / SpringBoard
+ (NSArray<NSString *> *)availableScripts;            // file names, sorted
+ (NSString *)scriptForItem:(MVItem *)item;           // folder's script, or its group's; nil = none
+ (NSString *)scriptForFolder:(MVFolder *)folder;
// Runs the script on text. nil + error when the script fails or returns an error message.
+ (NSString *)run:(NSString *)scriptName input:(NSString *)text error:(NSString **)error;
+ (void)preload:(NSString *)scriptName;              // nạp + biên dịch sẵn (nút CC / NC bấm là chạy ngay)
// Runs it until the result differs from the last 10 pastes of this item (max 8 tries).
+ (NSString *)freshOutputForItem:(MVItem *)item error:(NSString **)error;
// Remember a pasted output (SpringBoard writes it; the app sends a command).
+ (void)recordOutput:(NSString *)text forItemUID:(NSString *)uid;
// SpringBoard: copy a picked .js into Scripts (returns the stored name)
+ (NSString *)importScriptAtPath:(NSString *)path name:(NSString *)name error:(NSString **)error;
+ (NSString *)importScriptText:(NSString *)text name:(NSString *)name error:(NSString **)error;
// SpringBoard: mirror Scripts into an app's panel folder
+ (void)exportToClientRoot:(NSString *)root;
// SpringBoard: xoá 1 script (bỏ luôn khỏi thư mục đang dùng nó), rồi ghi danh sách vào pref "scriptList"
+ (BOOL)deleteScript:(NSString *)name;
+ (NSString *)runSource:(NSString *)src input:(NSString *)text error:(NSString **)error;   // chạy thử mã chưa lưu
+ (BOOL)hasBackup:(NSString *)name;
+ (BOOL)restoreBackup:(NSString *)name;                    // ↩ lấy lại bản trước (bản cũ giữ ở <tên>.bak)
// Nút CC / NC trên bàn phím: script được chọn riêng (lưu ở Scripts/_nut.plist, chép theo sang app). nil = chưa chọn
+ (NSString *)buttonScript:(BOOL)cc;
// Sửa nhanh danh sách khu vực (NC) / tên chung cư (CC) trong file script
+ (NSString *)readScriptText:(NSString *)name;                                   // nội dung file
+ (NSArray<NSString *> *)keysInText:(NSString *)text dict:(NSString *)dict;      // tên các mục đang có
+ (NSString *)text:(NSString *)text addKey:(NSString *)name dict:(NSString *)dict cc:(BOOL)cc;     // nil nếu trùng / không thấy dict
+ (NSString *)text:(NSString *)text removeKey:(NSString *)name dict:(NSString *)dict;
+ (NSString *)text:(NSString *)text insertKey:(NSString *)name dict:(NSString *)dict syn:(NSArray<NSString *> *)syn;   // mục mảng, synonyms tự đưa
+ (NSString *)text:(NSString *)text setTitleArea:(NSString *)area forKey:(NSString *)name;    // PROJECT_TITLE_AREAS "Tên":"Khu vực"
+ (NSString *)titleAreaFor:(NSString *)name inText:(NSString *)text;
+ (NSString *)mapValueFor:(NSString *)name dict:(NSString *)dict inText:(NSString *)text;          // STREET_AREAS…
+ (NSString *)text:(NSString *)text setMapValue:(NSString *)value forKey:(NSString *)name dict:(NSString *)dict;
+ (NSString *)ensureHighlightHook:(NSString *)text;   // thêm HL_EXTRA + móc vào tiêu đề (chỉ script CC); nil nếu không móc được
+ (void)setButtonScript:(NSString *)name cc:(BOOL)cc;
+ (void)publishList;
@end
