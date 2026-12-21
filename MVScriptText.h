#import <Foundation/Foundation.h>

@interface MVScriptText : NSObject
+ (NSArray<NSString *> *)keysInText:(NSString *)text dict:(NSString *)dict;      // tên các mục đang có
+ (NSString *)text:(NSString *)text addKey:(NSString *)name dict:(NSString *)dict cc:(BOOL)cc;     // nil nếu trùng / không thấy dict
+ (NSString *)text:(NSString *)text removeKey:(NSString *)name dict:(NSString *)dict;
+ (NSString *)text:(NSString *)text insertKey:(NSString *)name dict:(NSString *)dict syn:(NSArray<NSString *> *)syn;   // mục mảng, synonyms tự đưa
+ (NSString *)text:(NSString *)text setTitleArea:(NSString *)area forKey:(NSString *)name;    // PROJECT_TITLE_AREAS "Tên":"Khu vực"
+ (NSString *)titleAreaFor:(NSString *)name inText:(NSString *)text;
+ (NSString *)mapValueFor:(NSString *)name dict:(NSString *)dict inText:(NSString *)text;          // STREET_AREAS…
+ (NSString *)text:(NSString *)text setMapValue:(NSString *)value forKey:(NSString *)name dict:(NSString *)dict;
+ (NSString *)ensureHighlightHook:(NSString *)text;   // thêm HL_EXTRA + móc vào tiêu đề (chỉ script CC); nil nếu không móc được
@end
