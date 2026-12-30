#import <Foundation/Foundation.h>

// Backup / restore of everything CopyHTPN keeps (SpringBoard side).
// File format: a plain tar archive named *.copyhtpn, written and read one file at
// a time so thousands of images don't need to sit in memory:
//   manifest.plist  history.plist  folders.plist  prefs.plist  images/<files>
// The activation key, device code and trial data are never included: keys are per device.
@interface MVBackup : NSObject
// Writes a new backup and returns its path (in <data folder>/Backups), or nil + error text.
+ (NSString *)createBackupError:(NSString **)error;
// Các phần: tin (lịch sử + thư mục), anh (ảnh của tin), khach (Sổ khách + ảnh), script, hopdong (hợp đồng + phê duyệt), caidat
+ (NSArray<NSString *> *)allParts;
// Sao lưu đúng các phần đã chọn ra file `path`
+ (BOOL)writeBackupParts:(NSSet<NSString *> *)parts toPath:(NSString *)path error:(NSString **)error;
// Replaces history, folders, images and settings with the backup's content.
// Returns a short summary ("Đã khôi phục 120 mục, 8 thư mục") or nil + error text.
+ (NSString *)restoreFromFile:(NSString *)path error:(NSString **)error;
// One folder (with its sub-folders), the items in it and their photos, to share.
// Written to `directory`; returns the file path.
+ (NSString *)createFolderBackup:(NSString *)folderUID inDirectory:(NSString *)directory error:(NSString **)error;
// Peek at a file: YES = a single-folder backup (it gets merged in, nothing is replaced)
+ (BOOL)isFolderBackup:(NSString *)path;
@end
