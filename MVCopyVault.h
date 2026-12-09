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
@interface MVCopyVault : NSObject
+ (NSString *)findDirectory;   // folder holding CopyVault.plist, nil if not found
+ (NSString *)importError:(NSString **)error;
@end
