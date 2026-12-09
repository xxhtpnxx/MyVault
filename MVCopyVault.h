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
@end
