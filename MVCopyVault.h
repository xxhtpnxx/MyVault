#import <Foundation/Foundation.h>

// One-time import from the CopyVault tweak (SpringBoard side).
// CopyVault keeps an index (CopyVault.plist: "Archive" + "History", each entry with
// type / category / notes / time / unique) and one file per entry in Archive/ or
// History/ named "<time>.plist" whose "contents" array holds the full text or
// every original photo ("copyvault.public.jpeg" …).
//   Archive with a category → folder of that name (Yêu thích)
//   Archive without one     → folder "Lưu trữ (CopyVault)"
//   History                 → plain history
// Nothing is removed: items already in CopyHTPN with the same id only get the full photos.
#define kMVCopyVaultHistoryKey  @"__history__"   // CopyVault's Lịch sử
#define kMVCopyVaultUncatKey    @"__uncat__"     // Lưu trữ without a group

@interface MVCopyVault : NSObject
+ (NSString *)findDirectory;   // folder holding CopyVault.plist, nil if not found
+ (NSString *)importError:(NSString **)error;
// "Nhập theo thư mục": the groups CopyVault has, each @{ name, count } — plus the two
// special keys below. Import only the chosen ones (nil = everything).
+ (NSArray<NSDictionary *> *)categoriesError:(NSString **)error;
+ (NSString *)importOnly:(NSSet<NSString *> *)names error:(NSString **)error;
// Chọn từng tin: các mục trong 1 nhóm (mới trước): @{ uid, title, date, photos, thumb(NSData), have, where }
+ (NSArray<NSDictionary *> *)entriesForKey:(NSString *)key error:(NSString **)error;
// Chép vào Lịch sử (folderID nil) hoặc 1 thư mục có sẵn: theo nhóm (keys) hoặc từng tin (uids).
// merge: ảnh chép ngay sau tin chữ (≤ 3 phút) gộp thành 1 tin; skip: bỏ tin đã có (cùng mã / cùng chữ)
+ (NSString *)importKeys:(NSSet<NSString *> *)keys uids:(NSSet<NSString *> *)uids folder:(NSString *)folderID
                   merge:(BOOL)merge skip:(BOOL)skip error:(NSString **)error;
@end
