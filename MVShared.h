// Shared constants between the tweak (SpringBoard + apps) and the Settings bundle.
#pragma once
#import <Foundation/Foundation.h>

#define kMVPrefsDomain      @"com.htpn.copyhtpn"

// Darwin notifications (work across sandboxed processes)
#define kMVNotifyPrefs      "com.htpn.copyhtpn/prefs"    // Settings changed      (Settings -> SpringBoard)
#define kMVNotifyClear      "com.htpn.copyhtpn/clear"    // Clear history button  (Settings -> SpringBoard)
#define kMVNotifyOpenKB     "com.htpn.copyhtpn/open-kb"  // Keyboard button tap   (App -> SpringBoard)
#define kMVNotifyOpenDuyetSB "com.htpn.copyhtpn/open-duyet-sb" // icon copyhtpn://duyet bắt trong app -> SB mở Phê duyệt bài
#define kMVNotifyOpenKhachSB "com.htpn.copyhtpn/open-khach-sb" // icon copyhtpn://khach bắt trong app -> SB mở Sổ khách
#define kMVNotifyPaste      "com.htpn.copyhtpn/paste"    // Item picked, paste it (SpringBoard -> App)
#define kMVNotifyKBState    "com.htpn.copyhtpn/kbstate"  // Keyboard settings carried in notify state (SpringBoard -> Apps)

// In-app panel (the panel runs inside the frontmost app so it gets the real keyboard)
#define kMVNotifyShowPrefix "com.htpn.copyhtpn/show"       // + "/<bundle id>"  (SpringBoard -> app)
#define kMVNotifyShowAck    "com.htpn.copyhtpn/show-ack"   // app is showing the panel (App -> SpringBoard)
#define kMVNotifyClosed     "com.htpn.copyhtpn/closed"     // app closed the panel     (App -> SpringBoard)
#define kMVNotifyCmd        "com.htpn.copyhtpn/cmd"        // command files waiting    (App -> SpringBoard)
#define kMVNotifyOpenInApp  "com.htpn.copyhtpn/open-inapp" // app opened its panel from its own snapshot (App -> SpringBoard)
#define kMVNotifyRefreshedPrefix "com.htpn.copyhtpn/refreshed" // + "/<bundle id>": fresh snapshot written (SpringBoard -> app)
#define kMVHopDongAppID     @"com.htpn.hopdong"           // app "Hợp Đồng" riêng ngoài màn hình chính
#define kMVKhachAppID       @"com.htpn.copyhtpn.khach"    // app "Sổ khách" riêng ngoài màn hình chính
#define kMVDuyetAppID       @"com.htpn.copyhtpn.duyet"    // app "Phê duyệt" riêng ngoài màn hình chính
#define kMVNotifyDuyetApp   "com.htpn.copyhtpn/duyet-app" // app Phê duyệt mở: SpringBoard chép dữ liệu sang
#define kMVNotifyKhachApp   "com.htpn.copyhtpn/khach-app" // app Sổ khách mở: SpringBoard chép dữ liệu sang
#define kMVNotifyHDApp      "com.htpn.copyhtpn/hdapp"     // app Hợp Đồng mở: SpringBoard chép dữ liệu sang
// Đường dẫn trong thư mục jailbreak: rootless = /var/jb/…, roothide = jbroot(…) (thư mục ngẫu nhiên)
#if __has_include(<roothide.h>)
#include <roothide.h>
static inline NSString *MVJBPath(NSString *p) { const char *r = jbroot(p.fileSystemRepresentation); return r ? [NSString stringWithUTF8String:r] : p; }
#else
static inline NSString *MVJBPath(NSString *p) { return [@"/var/jb" stringByAppendingString:p]; }
#endif
#define kMVClientDirName    @"CopyHTPN"                    // <app home>/tmp/CopyHTPN
// Thư mục "nhà" của app mà SpringBoard ghi bảng vào (<container>/tmp/CopyHTPN).
// App chạy trong Crane (nhiều nick) bị đổi NSHomeDirectory sang thư mục khác → tìm ngược lên
// thư mục cha đang có tmp/CopyHTPN/settings.plist (SpringBoard luôn ghi vào container gốc).
static inline NSString *MVClientHome(void) {
    static NSString *found;
    if (found) return found;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<NSString *> *starts = [NSMutableArray arrayWithObject:NSHomeDirectory()];
    NSDictionary *env = NSProcessInfo.processInfo.environment;
    for (NSString *k in @[ @"HOME", @"CFFIXED_USER_HOME" ]) if ([env[k] length]) [starts addObject:env[k]];
    [starts addObject:NSTemporaryDirectory().stringByStandardizingPath.stringByDeletingLastPathComponent];
    for (NSString *start in starts) {
        NSString *d = start.stringByStandardizingPath;
        for (int up = 0; up < 8 && d.pathComponents.count > 3; up++, d = d.stringByDeletingLastPathComponent) {
            NSString *probe = [d stringByAppendingPathComponent:@"tmp/" kMVClientDirName "/settings.plist"];
            if ([fm fileExistsAtPath:probe]) { found = d; return found; }
        }
    }
    return NSHomeDirectory();      // chưa có (chưa mở bảng lần nào): dùng thư mục thường, lần sau tìm lại
}

// Backup / restore (Settings <-> SpringBoard); results travel in preferences
#define kMVNotifyBackup      "com.htpn.copyhtpn/backup"
#define kMVNotifyBackupDone  "com.htpn.copyhtpn/backup-done"
#define kMVNotifyRestore     "com.htpn.copyhtpn/restore"
#define kMVNotifyRestoreDone "com.htpn.copyhtpn/restore-done"
#define kMVNotifyICloud      "com.htpn.copyhtpn/icloud"       // "Sao lưu lên iCloud ngay" (Settings -> SpringBoard)
#define kMVNotifyICloudDone  "com.htpn.copyhtpn/icloud-done"
#define kMVNotifyDebugExport     "com.htpn.copyhtpn/debug-export"
#define kMVNotifyDebugExportDone "com.htpn.copyhtpn/debug-export-done"
#define kMVNotifyDebugClear      "com.htpn.copyhtpn/debug-clear"   // xoá nhật ký lỗi (SB + mọi app)
#define kMVNotifyTapAt           "com.htpn.copyhtpn/tap-at"        // SpringBoard giả 1 cú chạm: state = x*10 << 32 | y*10 (pt màn hình)
#define kMVNotifyFBMApps         "com.htpn.fbmagic/apps"           // FBMagic: bit0 tắt Facebook · bit1 tắt Messenger · bit2 tắt Zalo · bit8 đã có cài đặt
#define kMVNotifyTapZalo         "com.htpn.copyhtpn/tap-zalo"      // SB dò icon Zalo trên màn hình rồi chạm; state = điểm dự phòng như tap-at
#define kMVNotifyScriptImport     "com.htpn.copyhtpn/script-import"      // Settings picked a .js (path in prefs)
#define kMVNotifyScriptImportDone "com.htpn.copyhtpn/script-import-done"
#define kMVNotifyScriptAssign     "com.htpn.copyhtpn/script-assign"      // Settings: gắn script cho nút CC / NC (pref scriptAssign = "cc:<tên>" / "nc:<tên>")
#define kMVNotifyScriptDelete     "com.htpn.copyhtpn/script-delete"      // Settings: xoá script (tên trong pref scriptDeleteName)
#define kMVNotifyKhachSave        "com.htpn.copyhtpn/khach-save"         // 📒 nút Lưu khách: SpringBoard lấy bài vừa chép (+ link) lưu vào Sổ khách
#define kMVNotifyKhachOpenFB      "com.htpn.copyhtpn/khach-open-fb"      // trong app nhờ SpringBoard mở link bằng Facebook chính
#define kMVNotifyKhachFBDeliver   "com.htpn.copyhtpn/khach-fb-deliver"   // SpringBoard -> CopyHTPN trong FB chính: mở link bài đang chờ
#define kMVNotifyScriptRead       "com.htpn.copyhtpn/script-read"        // Settings: SpringBoard đưa nội dung script (scriptReadName → scriptReadText / scriptReadBak)
#define kMVNotifyScriptReadDone   "com.htpn.copyhtpn/script-read-done"
#define kMVNotifyScriptSave       "com.htpn.copyhtpn/script-save"        // Settings: lưu im lặng (scriptSaveName / scriptSaveText), SB giữ bản cũ .bak
#define kMVNotifyScriptSaveDone   "com.htpn.copyhtpn/script-save-done"
#define kMVNotifyCopyVault        "com.htpn.copyhtpn/copyvault-import"      // "Nhập từ CopyVault" (Settings -> SpringBoard)
#define kMVNotifyCopyVaultDone    "com.htpn.copyhtpn/copyvault-import-done"
#define kMVNotifyCopyVaultList    "com.htpn.copyhtpn/copyvault-list"        // list CopyVault's groups (result in prefs)
#define kMVNotifyCopyVaultListDone "com.htpn.copyhtpn/copyvault-list-done"

// "Sửa nội dung" hand-off (text travels through the clipboard)
#define kMVNotifyEditRequestPrefix "com.htpn.copyhtpn/edit"  // + "/<bundle id>"  (SpringBoard -> frontmost app)
#define kMVNotifyEditAck    "com.htpn.copyhtpn/edit-ack"     // app opened the editor  (App -> SpringBoard)
#define kMVNotifyEditSaved  "com.htpn.copyhtpn/edit-saved"   // edited text on clipboard (App -> SpringBoard)
#define kMVNotifyEditCancel "com.htpn.copyhtpn/edit-cancel"  // editing cancelled      (App -> SpringBoard)

typedef NS_ENUM(NSInteger, MVKeyboardMode) {
    MVKeyboardModeOff = 0,
    MVKeyboardModeReplaceMic = 1,   // replace the dictation (mic) button
    MVKeyboardModeBesideMic = 2,    // add next to the mic button
};

// Sandboxed apps cannot read our preferences file, so SpringBoard packs the
// keyboard-related settings into a 64-bit notify state that any app can read.
#define MVKBPublished   (1ULL << 0)
#define MVKBEnabled     (1ULL << 1)
#define MVKBLongPress   (1ULL << 2)
#define MVKBSwipe       (1ULL << 3)
#define MVKBInstant     (1ULL << 4)   // activated + in-app panel on: apps may open the panel themselves
#define MVKBBar         (1ULL << 44)  // thanh nút trên bàn phím (Cài đặt → Thanh nút trên bàn phím)
// Màu thanh nút (mỗi mục 3 bit = 8 màu): nền thanh · nền nút · viền · chữ
static inline uint64_t MVEncodeKeyBarColors(int bar, int btn, int border, int text) {
    return ((uint64_t)(bar & 7) << 45) | ((uint64_t)(btn & 7) << 48) | ((uint64_t)(border & 7) << 51) | ((uint64_t)(text & 7) << 54);
}
static inline uint64_t MVEncodeKeyBarSize(int idx) { return (uint64_t)(idx & 7) << 57; }
static inline uint64_t MVEncodeKeyBarWidth(int idx) { return (uint64_t)(idx & 7) << 60; }   // bề ngang nút
#define MVKBModeShift   8
#define MVKBSensShift   10

// Swipe-up sensitivity on the keyboard bottom bar
typedef NS_ENUM(NSInteger, MVSwipeSensitivity) {
    MVSwipeSlow = 0,      // Chậm
    MVSwipeMedium = 1,    // Vừa
    MVSwipeFast = 2,      // Nhanh
    MVSwipeVeryFast = 3,  // Rất nhanh
};

// Keyboard button position/size (Settings → "Nút bàn phím"): X/Y offset in pt (-60…60), icon size in pt (0 = default)
static inline uint64_t MVEncodeKBLayout(int dx, int dy, int size) {
    return ((uint64_t)((dx + 128) & 0xFF) << 16) | ((uint64_t)((dy + 128) & 0xFF) << 24) | ((uint64_t)(size & 0xFF) << 32);
}
static inline int MVKBOffsetX(uint64_t s) { int v = (int)((s >> 16) & 0xFF); return v ? v - 128 : 0; }
static inline int MVKBOffsetY(uint64_t s) { int v = (int)((s >> 24) & 0xFF); return v ? v - 128 : 0; }
static inline int MVKBIconSize(uint64_t s) { return (int)((s >> 32) & 0xFF); }
// Button look ("Màu nút bàn phím"): 0 follows the keyboard, 1 blue circle, 2 icon only
static inline uint64_t MVEncodeKBStyle(int style) { return ((uint64_t)(style & 0x3)) << 40; }
static inline int MVKBIconStyle(uint64_t s) { return (int)((s >> 40) & 0x3); }

static inline uint64_t MVEncodeKBState(BOOL enabled, MVKeyboardMode mode, BOOL longPress,
                                       BOOL swipe, MVSwipeSensitivity sens, BOOL instant) {
    uint64_t s = MVKBPublished;
    if (instant)   s |= MVKBInstant;
    if (enabled)   s |= MVKBEnabled;
    if (longPress) s |= MVKBLongPress;
    if (swipe)     s |= MVKBSwipe;
    s |= ((uint64_t)(mode & 0x3)) << MVKBModeShift;
    s |= ((uint64_t)(sens & 0x3)) << MVKBSensShift;
    return s;
}

// CopyHTPN dark palette (charcoal, like the reference design)
#import <UIKit/UIKit.h>
#define MVRGB(r, g, b) [UIColor colorWithRed:(r) / 255.0 green:(g) / 255.0 blue:(b) / 255.0 alpha:1]
// Bộ màu nền ("Màu nền" in Settings): 0 Than chì, 1 Đen OLED, 2 Xanh đêm, 3 Nâu cà phê
extern int gMVTheme;
// Own colours ("Màu riêng" in Settings), per role: 0 = use the theme, else 0x01RRGGBB
// 0–5: nền (theo "Màu nền"); 6–21: giao diện gọn (mặc định tông bàn phím: xanh ngọc, chữ đỏ, viền neon)
#define MV_COLOR_ROLES 41
extern uint32_t gMVCustomColor[MV_COLOR_ROLES];
static inline UIColor *MVThemeColor(int role) {
    if (role < 0 || role >= MV_COLOR_ROLES) role = 0;
    uint32_t c = gMVCustomColor[role];
    if (c & 0x01000000) return [UIColor colorWithRed:((c >> 16) & 0xFF) / 255.0 green:((c >> 8) & 0xFF) / 255.0 blue:(c & 0xFF) / 255.0 alpha:1];
    if (role >= 6) {
        static const unsigned int ui[MV_COLOR_ROLES - 6] = {
            // bộ "Xám dịu": nền xám, nút trung tính, nhấn xanh #0A7C7D · băng giá · xanh da trời · đỏ
            0x0A7C7D, 0xFFFFFF, 0xF4F4F7, 0x9C9CA8,             // màu chọn, chữ trên màu chọn, chữ chính, chữ phụ
            0xECECEF, 0xECECEF, 0xECECEF, 0x0A7C7D,             // ☰ / ▲▼👁, ô thư mục, ⚙︎, nút Xong / Gom
            0x9EE7FF, 0x6CB8FF, 0xFF6B6B,                       // 3 thư mục hay dùng (chấm màu)
            0x0A7C7D, 0x6CB8FF, 0x9EE7FF, 0xFF6B6B,             // ô tick, chia sẻ, đóng dấu, xoá / Dán
            0x444447,                                           // viền thẻ tin
            0xFF6B6B, 0x6CB8FF, 0x9EE7FF, 0x8AB4FF,             // thông số: giá, m², tầng, thông số phụ (chung)
            0xC9C9CF,                                           // ô "🖼 n" (số ảnh)
            0xFF6B6B, 0x6CB8FF, 0xC7C7CC,                       // dòng dưới thẻ: số thứ tự, ngày, giờ
            0x9EE7FF, 0x6CB8FF, 0xF5B8D0, 0xC9A6FF, 0xFFC38A,   // thông số phụ từng chữ: thang máy, ô tô, full đồ, mặt tiền, phòng ngủ
            0xECECEF,                                           // nút ▲ ▼ 👁
            0x2F7FE0, 0xFF7A1A, 0x0A7C7D, 0xE0464E,             // thanh nút khi tick: Chia sẻ, Gộp, Gom, Dán
            0x4FD8FF,                                           // viền phát sáng tin đã tick
        };
        unsigned int h = ui[role - 6];
        return [UIColor colorWithRed:((h >> 16) & 0xFF) / 255.0 green:((h >> 8) & 0xFF) / 255.0 blue:(h & 0xFF) / 255.0 alpha:1];
    }
    static const unsigned char t[4][6][3] = {
        {{44,44,46}, {58,58,60}, {64,64,68}, {72,72,74}, {78,78,82}, {54,54,57}},   // than chì
        {{0,0,0},    {24,24,26}, {34,34,36}, {44,44,46}, {52,52,56}, {20,20,22}},   // đen OLED
        {{16,24,40}, {27,39,62}, {35,49,76}, {45,59,86}, {52,68,98}, {25,36,57}},   // xanh đêm
        {{38,30,26}, {55,45,38}, {63,52,45}, {75,63,55}, {84,70,60}, {49,40,35}},   // nâu cà phê
    };
    int th = (gMVTheme >= 0 && gMVTheme < 4) ? gMVTheme : 0;
    return [UIColor colorWithRed:t[th][role][0] / 255.0 green:t[th][role][1] / 255.0 blue:t[th][role][2] / 255.0 alpha:1];
}
#define MVColorCard       MVThemeColor(0)   // panel background
#define MVColorSidebar    MVThemeColor(1)   // folder column
#define MVColorField      MVThemeColor(2)   // search field
#define MVColorSeparator  MVThemeColor(3)
#define MVColorBadge      MVThemeColor(4)
#define MVColorItemCard   MVThemeColor(5)   // each item's card
#define MVColorAccent     MVThemeColor(6)   // giao diện gọn: tab / thư mục đang chọn, vòng tick ảnh
#define MVColorAccentText MVThemeColor(7)   // chữ trên màu chọn
#define MVColorText       MVThemeColor(8)
#define MVColorSubText    MVThemeColor(9)
#define MVColorBtnMenu    MVThemeColor(10)
#define MVColorBtnFolder  MVThemeColor(11)
#define MVColorBtnGear    MVThemeColor(12)
#define MVColorBtnDone    MVThemeColor(13)
#define MVColorPin(k)     MVThemeColor(14 + ((k) % 3))
#define MVColorIconCheck  MVThemeColor(17)
#define MVColorIconShare  MVThemeColor(18)
#define MVColorIconStamp  MVThemeColor(19)
#define MVColorIconDelete MVThemeColor(20)
#define MVColorCardBorder MVThemeColor(21)
#define MVColorSpecPrice  MVThemeColor(22)
#define MVColorSpecArea   MVThemeColor(23)
#define MVColorSpecFloor  MVThemeColor(24)
#define MVColorSpecExtra  MVThemeColor(25)   // thông số phụ: chỉ dùng khi tự chọn màu, không thì mỗi loại 1 màu
#define MVColorPhotoBtn   MVThemeColor(26)
#define MVColorMetaNum    MVThemeColor(27)
#define MVColorMetaDate   MVThemeColor(28)
#define MVColorMetaTime   MVThemeColor(29)
#define MVColorSpecLift   MVThemeColor(30)
#define MVColorSpecCar    MVThemeColor(31)
#define MVColorSpecSofa   MVThemeColor(32)
#define MVColorSpecMT     MVThemeColor(33)
#define MVColorSpecPN     MVThemeColor(34)
#define MVColorMoveBtn    MVThemeColor(35)
#define MVColorBarShare   MVThemeColor(36)
#define MVColorBarMerge   MVThemeColor(37)
#define MVColorBarGom     MVThemeColor(38)
#define MVColorBarPaste   MVThemeColor(39)
#define MVColorTickGlow   MVThemeColor(40)
static inline BOOL MVHasCustomColor(int role) { return role >= 0 && role < MV_COLOR_ROLES && (gMVCustomColor[role] & 0x01000000); }
// nền tối pha màu cho nút viền neon
static inline UIColor *MVDeep(UIColor *c) {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    if (![c getRed:&r green:&g blue:&b alpha:&a]) return [UIColor colorWithWhite:0.06 alpha:1];
    return [UIColor colorWithRed:r * 0.13 green:g * 0.13 blue:b * 0.13 alpha:1];
}
// Giao diện gọn (thư mục trên thanh tiêu đề, thẻ tin gọn). Cài đặt "compactUI", mặc định bật
extern BOOL gMVCompactUI;
// Giao diện gọn: chạm vào tin = mở toàn bộ nội dung (có nút Dán tin). Tắt (mặc định): chạm = dán ngay. Cài đặt "ccTapToView"
extern BOOL gMVTapToView;
// Giao diện gọn — hình dáng chỉnh trong Cài đặt (mục "Giao diện gọn · khung & viền")
extern CGFloat gMVBorderW;      // viền nút / ô / chip ("ccBorder", 0,5–3)
extern CGFloat gMVCardBorderW;  // viền khung thẻ tin ("ccCardBorder", 0,5–3)
extern CGFloat gMVRadius;       // bo góc nút, chip ("ccRadius", 0–14)
extern CGFloat gMVCardRadius;   // bo góc thẻ tin ("ccCardRadius", 0–22)
extern CGFloat gMVThumbRadius;  // bo góc ảnh ("ccThumbRadius", 0–22)
extern CGFloat gMVCardPad;      // đệm trong thẻ ("ccCardPad", 4–16)
extern CGFloat gMVCardGap;      // khoảng cách giữa 2 thẻ ("ccCardGap", 0–16)
extern NSInteger gMVBtnStyle;   // kiểu nút ("ccBtnStyle"): 0 viền neon nền tối · 1 đặc màu · 2 chỉ viền nền trong · 3 3D phím · 4 dịu (mặc định)
extern BOOL gMVShowDate;        // dòng dưới thẻ có ngày ("ccShowDate", mặc định bật)
extern NSInteger gMVChipStyle;
// viền từng loại nút (bật/tắt trong Cài đặt): số thứ tự · số ảnh · khối tick · ▲▼👁 · ··· · chia sẻ
enum { MVBorderNum = 1, MVBorderCount = 2, MVBorderSeg = 4, MVBorderMove = 8, MVBorderMore = 16, MVBorderShare = 32 };
extern NSInteger gMVBorderMask;
extern BOOL gMVGomMergePairs;   // Gom vào Yêu thích: tự gộp theo cặp tick 1-2, 3-4… ("ccGomMergePairs")
extern BOOL gMVJumpBtns;
extern BOOL gMVHDPicker;
extern BOOL gMVSendPicker;   // Gửi căn: bảng thư mục (bật) / bảng CopyHTPN (tắt)   // Gửi HD trong Zalo: bảng thư mục như Gửi căn
extern BOOL gMVPlainText;  // thẻ gọn: tin chữ chữ thường, đủ 4 dòng, không thông số ("ccPlainText")
extern BOOL gMVStrip4;     // thẻ gọn: tin ảnh 4 ảnh trải ngang, ảnh 4 "+N" ("ccStrip4")
extern BOOL gMVCallBtn;    // nút 📞 khi tin có SĐT ("ccCallBtn")
extern BOOL gMVFlatMove;   // ▲ 👁 ▼ 📞 không khung, vùng chạm rộng ("ccFlatMove")
extern BOOL gMVPasteZone;
extern BOOL gMVBigIcons;
extern BOOL gMVSkipOwnCopy;
extern BOOL gMVCustomMenu;   // menu nhấn giữ tự vẽ: icon màu bên trái, giữa màn hình ("ccCustomMenu")   // không ghi Lịch sử các lần CopyHTPN tự chép (Gửi căn / Gửi HD / dán) ("ccSkipOwnCopy")
extern NSString *const kMVOwnPBType;
void MVOwnSetString(NSString *s);                       // CopyHTPN tự chép chữ (không ghi Lịch sử)
void MVOwnSetItems(NSArray<NSDictionary *> *items);      // CopyHTPN tự chép nhiều mục / ảnh (không ghi Lịch sử)   // icon hàng nút thẻ to hơn, cách xa hơn ("ccBigIcons")  // chỉ dán khi chạm vùng chữ / ảnh / cột trống ("ccPasteZone")
extern BOOL gMVCardSlim;   // thẻ gọn kiểu mới: # trên ảnh, 1 hàng nút, tin chữ / tin ảnh thu nhỏ, nhóm theo ngày ("ccCardSlim")
extern NSInteger gMVCardLayout;   // thẻ gọn: 0 kiểu cũ (▲👁▼ cột phải) · 1 kiểu A (▲👁▼ dưới ảnh) ("ccCardLayout")
extern BOOL gMVHeader2;
extern BOOL gMVKhoFull;           // Kho: hiện hết nội dung tin, chữ thường ("ccKhoFull")          // đầu bảng gọn 2 hàng: tab lên thanh trên, 🔍 thành nút ("ccHeader2")   // 3 nút ⤒ ½ ⤓ cuối hàng thư mục ("ccJumpBtns")
extern BOOL gMVAutoMergeOpen;   // Yêu thích: mở thư mục là tự gộp các cặp chữ + ảnh ("ccAutoMergeOpen")
extern CGFloat gMVSegW, gMVSegH, gMVNumFont;   // khối tick: ngang mỗi nấc, cao · cỡ chữ số thứ tự  // ô thông số giá / m² / tầng ("ccChipStyle"): 0 nền + viền · 1 chỉ viền · 2 chỉ chữ màu (mặc định)
extern CGFloat gMVTickSize;     // cỡ ô tick chọn chữ / ảnh ("ccTickSize", 16–34)
extern CGFloat gMVExtraFont;    // cỡ chữ thông số phụ ("ccExtraFont", 9–16)
extern NSInteger gMVCloseArea;  // chạm nền để đóng bảng ("ccCloseArea"): 0 tắt · 1 nền dưới · 2 nền trên · 3 cả hai
extern NSInteger gMVCloseTaps;  // số lần chạm để đóng ("ccCloseTaps", 1–2)
static inline void MVApplyCompactPrefs(id (^get)(NSString *key)) {
    CGFloat (^num)(NSString *, CGFloat, CGFloat, CGFloat) = ^CGFloat(NSString *k, CGFloat d, CGFloat lo, CGFloat hi) {
        id v = get(k);
        CGFloat x = [v respondsToSelector:@selector(doubleValue)] ? [v doubleValue] : d;
        return MIN(MAX(x, lo), hi);
    };
    gMVBorderW = num(@"ccBorder", 1.5, 0.5, 3);
    gMVCardBorderW = num(@"ccCardBorder", 1, 0.5, 3);
    gMVRadius = num(@"ccRadius", 3, 0, 14);
    gMVCardRadius = num(@"ccCardRadius", 12, 0, 22);
    gMVThumbRadius = num(@"ccThumbRadius", 7, 0, 22);
    if (num(@"ccRadiusLink", 1, 0, 1) > 0.5) {          // bo góc đồng bộ: thẻ, ảnh theo thanh "bo góc nút"
        gMVCardRadius = MIN(22, round(gMVRadius * 1.6 + 4));
        gMVThumbRadius = MIN(22, round(gMVRadius * 1.2 + 1));
    }
    gMVCardPad = num(@"ccCardPad", 9, 4, 16);
    gMVCardGap = num(@"ccCardGap", 8, 0, 16);
    gMVBtnStyle = (NSInteger)num(@"ccBtnStyle", 4, 0, 4);
    gMVTickSize = num(@"ccTickSize", 22, 16, 34);
    gMVChipStyle = (NSInteger)num(@"ccChipStyle", 2, 0, 2);
    NSInteger bm = 0;
    if (num(@"ccBorderNum", 0, 0, 1) > 0.5) bm |= MVBorderNum;
    if (num(@"ccBorderCount", 1, 0, 1) > 0.5) bm |= MVBorderCount;
    if (num(@"ccBorderSeg", 1, 0, 1) > 0.5) bm |= MVBorderSeg;
    if (num(@"ccBorderMove", 1, 0, 1) > 0.5) bm |= MVBorderMove;
    if (num(@"ccBorderMore", 1, 0, 1) > 0.5) bm |= MVBorderMore;
    if (num(@"ccBorderShare", 1, 0, 1) > 0.5) bm |= MVBorderShare;
    gMVBorderMask = bm;
    gMVAutoMergeOpen = num(@"ccAutoMergeOpen", 0, 0, 1) > 0.5;
    gMVJumpBtns = num(@"ccJumpBtns", 1, 0, 1) > 0.5;
    gMVHDPicker = num(@"hdPicker", 1, 0, 1) > 0.5;
    gMVSendPicker = num(@"sendPicker", 1, 0, 1) > 0.5;
    gMVCardLayout = (NSInteger)lround(num(@"ccCardLayout", 1, 0, 1));
    gMVCardSlim = num(@"ccCardSlim", 1, 0, 1) > 0.5;
    gMVPlainText = num(@"ccPlainText", 1, 0, 1) > 0.5;
    gMVStrip4 = num(@"ccStrip4", 1, 0, 1) > 0.5;
    gMVCallBtn = num(@"ccCallBtn", 1, 0, 1) > 0.5;
    gMVFlatMove = num(@"ccFlatMove", 1, 0, 1) > 0.5;
    gMVPasteZone = num(@"ccPasteZone", 1, 0, 1) > 0.5;
    gMVBigIcons = num(@"ccBigIcons", 1, 0, 1) > 0.5;
    gMVSkipOwnCopy = num(@"ccSkipOwnCopy", 1, 0, 1) > 0.5;
    gMVCustomMenu = num(@"ccCustomMenu", 1, 0, 1) > 0.5;
    { id ph = get(@"priceHist"); extern NSDictionary *gMVPriceHist; gMVPriceHist = [ph isKindOfClass:NSDictionary.class] ? ph : nil; }
    gMVHeader2 = num(@"ccHeader2", 1, 0, 1) > 0.5;
    gMVKhoFull = num(@"ccKhoFull", 1, 0, 1) > 0.5;
    gMVGomMergePairs = num(@"ccGomMergePairs", 1, 0, 1) > 0.5;
    gMVSegW = num(@"ccSegW", 30, 20, 48);
    gMVSegH = num(@"ccSegH", 26, 18, 40);
    gMVNumFont = num(@"ccNumFont", 12, 9, 16);
    gMVExtraFont = num(@"ccExtraFont", 12, 9, 16);
    gMVCloseArea = (NSInteger)num(@"ccCloseArea2", 0, 0, 3);   // mặc định: chỉ nút Xong đóng bảng
    gMVCloseTaps = (NSInteger)num(@"ccCloseTaps", 1, 1, 2);
    gMVShowDate = num(@"ccShowDate", 1, 0, 1) > 0.5;
    gMVTapToView = num(@"ccTapToView", 0, 0, 1) > 0.5;
}
// màu nút theo kiểu nút: nền, chữ / biểu tượng
static inline UIColor *MVBtnBG(UIColor *c) {
    if (gMVBtnStyle == 1) return c;
    if (gMVBtnStyle == 4) return [UIColor colorWithRed:0.227 green:0.227 blue:0.239 alpha:1];   // dịu: nền xám nút
    if (gMVBtnStyle >= 2) return UIColor.clearColor;
    return MVDeep(c);
}
static inline UIColor *MVBtnFG(UIColor *c) {
    if (gMVBtnStyle != 1) return c;
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [c getRed:&r green:&g blue:&b alpha:&a];
    return (0.299 * r + 0.587 * g + 0.114 * b) > 0.6 ? [UIColor colorWithWhite:0.08 alpha:1] : UIColor.whiteColor;
}

// Kiểu nút 3 "3D phím": mặt phím bóng, viền bạc, đáy đổ bóng như bàn phím. face nil = mặt tối
static inline UIImage *MVKeyImage(UIColor *face, CGFloat r) {
    static NSCache *cache;
    if (!cache) cache = [NSCache new];
    r = MAX(2, round(r));
    CGFloat fr = 0, fg = 0, fb = 0, fa = 1;
    if (face) [face getRed:&fr green:&fg blue:&fb alpha:&fa];
    NSString *key = face ? [NSString stringWithFormat:@"%.3f-%.3f-%.3f-%g", fr, fg, fb, r] : [NSString stringWithFormat:@"d-%g", r];
    UIImage *hit = [cache objectForKey:key];
    if (hit) return hit;
    CGFloat w = r * 2 + 3, h = r * 2 + 12;
    UIGraphicsImageRenderer *rd = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(w, h)];
    UIImage *img = [rd imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef cg = ctx.CGContext;
        CGRect body = CGRectMake(0.75, 0.75, w - 1.5, h - 3.5);
        // đáy: bóng đen dày 2,5pt
        [[UIColor colorWithWhite:0 alpha:0.85] setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectOffset(body, 0, 2.5) cornerRadius:r] fill];
        UIBezierPath *bp = [UIBezierPath bezierPathWithRoundedRect:body cornerRadius:r];
        CGContextSaveGState(cg);
        [bp addClip];
        NSArray *cols;
        if (face) {
            UIColor *top = [UIColor colorWithRed:fr + (1 - fr) * 0.45 green:fg + (1 - fg) * 0.45 blue:fb + (1 - fb) * 0.45 alpha:1];
            UIColor *bot = [UIColor colorWithRed:fr * 0.55 green:fg * 0.55 blue:fb * 0.55 alpha:1];
            cols = @[ (id)top.CGColor, (id)face.CGColor, (id)face.CGColor, (id)bot.CGColor ];
        } else {
            cols = @[ (id)[UIColor colorWithWhite:0.29 alpha:1].CGColor, (id)[UIColor colorWithWhite:0.15 alpha:1].CGColor,
                      (id)[UIColor colorWithWhite:0.12 alpha:1].CGColor, (id)[UIColor colorWithWhite:0.06 alpha:1].CGColor ];
        }
        CGFloat locs[4] = { 0, 0.45, 0.6, 1 };
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGGradientRef gr = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)cols, locs);
        CGContextDrawLinearGradient(cg, gr, CGPointMake(0, body.origin.y), CGPointMake(0, CGRectGetMaxY(body)), 0);
        CGGradientRelease(gr);
        CGColorSpaceRelease(cs);
        // ánh sáng mép trên
        [[UIColor colorWithWhite:1 alpha:face ? 0.6 : 0.35] setStroke];
        UIBezierPath *hl = [UIBezierPath bezierPath];
        [hl moveToPoint:CGPointMake(r, body.origin.y + 1)];
        [hl addLineToPoint:CGPointMake(w - r, body.origin.y + 1)];
        hl.lineWidth = 1;
        [hl stroke];
        CGContextRestoreGState(cg);
        // viền kim loại
        [(face ? [UIColor colorWithWhite:1 alpha:0.9] : [UIColor colorWithWhite:0.6 alpha:1]) setStroke];
        bp.lineWidth = 1.5;
        [bp stroke];
    }];
    img = [img resizableImageWithCapInsets:UIEdgeInsetsMake(r + 3, r + 1, r + 7, r + 1) resizingMode:UIImageResizingModeStretch];
    [cache setObject:img forKey:key];
    return img;
}
// gọi SAU khi tô màu xong: kiểu 3D thì phủ mặt phím lên view (nút, chip, ô tick…), kiểu khác thì gỡ ra
// Kiểu 4 "dịu": nút thường viền xám mảnh, nút tô màu thì viền cùng màu
static inline void MVKeyfy(UIView *v, UIColor *face) {
    if (!v) return;
    if (gMVBtnStyle != 3) {
        if ([[v.layer valueForKey:@"mvKey"] boolValue]) {
            v.layer.contents = nil;
            v.layer.shadowOpacity = 0;
            [v.layer setValue:@NO forKey:@"mvKey"];
        }
        if (gMVBtnStyle == 4) {
            v.layer.borderWidth = MAX(0.5, MIN(gMVBorderW, 1.5));
            v.layer.borderColor = (face ?: [UIColor colorWithRed:0.36 green:0.36 blue:0.38 alpha:1]).CGColor;
        }
        return;
    }
    UIImage *img = MVKeyImage(face, v.layer.cornerRadius);
    CGSize s = img.size;
    UIEdgeInsets in = img.capInsets;
    v.backgroundColor = UIColor.clearColor;
    v.layer.borderWidth = 0;
    v.layer.contents = (id)img.CGImage;
    v.layer.contentsScale = img.scale;
    v.layer.contentsCenter = CGRectMake(in.left / s.width, in.top / s.height,
                                        MAX(0, s.width - in.left - in.right) / s.width, MAX(0, s.height - in.top - in.bottom) / s.height);
    v.layer.shadowColor = UIColor.blackColor.CGColor;
    v.layer.shadowOpacity = 0.6;
    v.layer.shadowRadius = 2.5;
    v.layer.shadowOffset = CGSizeMake(0, 2);
    v.layer.masksToBounds = NO;
    [v.layer setValue:@YES forKey:@"mvKey"];
}
// chữ trên mặt phím màu (3D): trắng hoặc đen tuỳ độ sáng
static inline UIColor *MVOnColor(UIColor *c) {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [c getRed:&r green:&g blue:&b alpha:&a];
    return (0.299 * r + 0.587 * g + 0.114 * b) > 0.6 ? [UIColor colorWithWhite:0.08 alpha:1] : UIColor.whiteColor;
}

// Group colours ("Đổi màu" on a group); sub-folders use their group's colour
static inline UIColor *MVGroupColor(NSInteger idx) {
    static const unsigned int hex[8] = { 0x5DCAA5, 0xF0997B, 0xAFA9EC, 0xEF9F27, 0xED93B1, 0x85B7EB, 0x97C459, 0xF09595 };
    unsigned int h = hex[((idx % 8) + 8) % 8];
    return [UIColor colorWithRed:((h >> 16) & 0xFF) / 255.0 green:((h >> 8) & 0xFF) / 255.0 blue:(h & 0xFF) / 255.0 alpha:1];
}
// pref keys of the own colours, in role order (card, sidebar, field, separator, badge, item card)
static inline NSArray<NSString *> *MVCustomColorKeys(void) {
    return @[@"colorCard", @"colorSidebar", @"colorField", @"colorSeparator", @"colorBadge", @"colorItem",
             @"colorAccent", @"colorAccentText", @"colorText", @"colorSubText",
             @"colorBtnMenu", @"colorBtnFolder", @"colorBtnGear", @"colorBtnDone",
             @"colorPin1", @"colorPin2", @"colorPin3",
             @"colorIconCheck", @"colorIconShare", @"colorIconStamp", @"colorIconDelete", @"colorCardBorder",
             @"colorSpecPrice", @"colorSpecArea", @"colorSpecFloor", @"colorSpecExtra", @"colorPhotoBtn",
             @"colorMetaNum", @"colorMetaDate", @"colorMetaTime",
             @"colorSpecLift", @"colorSpecCar", @"colorSpecSofa", @"colorSpecMT", @"colorSpecPN", @"colorMoveBtn",
             @"colorBarShare", @"colorBarMerge", @"colorBarGom", @"colorBarPaste", @"colorTickGlow"];
}
static inline uint32_t MVParseHexColor(id v) {
    if (![v isKindOfClass:NSString.class] || [(NSString *)v length] < 6) return 0;
    unsigned int x = 0;
    [[NSScanner scannerWithString:[(NSString *)v stringByReplacingOccurrencesOfString:@"#" withString:@""]] scanHexInt:&x];
    return 0x01000000 | (x & 0xFFFFFF);
}

// Màu riêng của thanh nút bàn phím (nền thanh, nền nút, viền, chữ)
// Bảng màu nhanh cho "Màu riêng" (tên, mã)
static inline NSArray<NSArray<NSString *> *> *MVQuickColors(void) {
    return @[@[@"Đen", @"000000"], @[@"Than chì", @"1C1C1E"], @[@"Xám tối", @"2C2C2E"], @[@"Xám", @"3A3A3C"], @[@"Xám nhạt", @"8E8E93"],
             @[@"Trắng", @"FFFFFF"], @[@"Xanh lá", @"7CFC7C"], @[@"Xanh ngọc", @"30D5C8"], @[@"Xanh dương", @"0A84FF"], @[@"Tím", @"BF5AF2"],
             @[@"Hồng", @"FF6FAE"], @[@"Đỏ", @"FF453A"], @[@"Cam", @"FF9F0A"], @[@"Vàng", @"FFD60A"], @[@"Nâu", @"8B5A2B"]];
}
static inline UIImage *MVSwatch(NSString *hex) {
    uint32_t v = 0; [[NSScanner scannerWithString:hex] scanHexInt:&v];
    UIColor *c = [UIColor colorWithRed:((v >> 16) & 0xFF) / 255.0 green:((v >> 8) & 0xFF) / 255.0 blue:(v & 0xFF) / 255.0 alpha:1];
    return [[UIImage systemImageNamed:@"circle.fill"] imageWithTintColor:c renderingMode:UIImageRenderingModeAlwaysOriginal];
}
// "Gửi căn": nhấn giữ để bật chạy script khi gửi (MVSendScript.m, Messenger / Zalo nhớ riêng) -> icon cuộn giấy
static inline NSString *MVSendIcon(void) {
    NSString *bid = NSBundle.mainBundle.bundleIdentifier;
    BOOL app = [bid isEqualToString:@"com.facebook.Messenger"] || [bid isEqualToString:@"vn.com.vng.zingalo"]
            || [bid isEqualToString:@"com.facebook.Facebook"];
    if (app && [NSUserDefaults.standardUserDefaults boolForKey:@"MVSendScript"])
    {   // KHÔNG gọi UIKit ở đây: hàm này chạy cả lúc dyld nạp tweak (đọc thứ tự nút) -> app treo lúc mở (0x8BADF00D)
        if (@available(iOS 15.0, *)) return @"scroll.fill";
        return @"wand.and.stars";
    }
    return @"paperplane.circle.fill";
}
// Thanh nút trên bàn phím: mọi nút có thể chọn (tên, biểu tượng, mã). Thứ tự & số nút: cài đặt "keyBarOrder"
static inline NSArray<NSArray<NSString *> *> *MVKeyBarAllButtons(void) {
    return @[@[@"L.Sử", @"clock.arrow.circlepath", @"ls"], @[@"Thích", @"star.fill", @"yt"], @[@"Kho", @"shippingbox.fill", @"kho"],
             @[@"CC", @"building.2", @"cc"], @[@"NC", @"house", @"nc"],
             @[@"T.mục CC", @"building.2.crop.circle", @"fcc"], @[@"T.mục NC", @"house.circle", @"fnc"],
             @[@"Dán", @"doc.on.clipboard", @"paste"], @[@"All", @"selection.pin.in.out", @"all"], @[@"Chép", @"doc.on.doc", @"copy"],
             @[@"Xoá", @"eraser", @"clear"], @[@"Ẩn", @"keyboard.chevron.compact.down", @"hide"],
             @[@"Mẫu", @"text.bubble", @"snip"], @[@"AI", @"sparkles", @"ai"],
             @[@"Hashtag", @"number", @"tag"], @[@"Dán căn", @"photo.on.rectangle.angled", @"can"],
             @[@"Gửi HD", @"paperplane.fill", @"zshare"],
             @[@"Gửi căn", MVSendIcon(), @"send"],                 // chọn thư mục → căn: dán chữ + ảnh để gửi (Messenger…)
             @[@"Mẫu 2", @"text.bubble.fill", @"snip2"], @[@"Mẫu 3", @"ellipsis.bubble", @"snip3"],
             @[@"Mẫu 4", @"quote.bubble", @"snip4"],
             @[@"Aa", @"textformat", @"case"],
             @[@"5 chữ", @"text.alignleft", @"rtext"],
             @[@"5 ảnh", @"photo.on.rectangle", @"rimg"],
             @[@"Thư mục", @"folder", @"fold"],
             @[@"Gần đây", @"clock.arrow.2.circlepath", @"rboth"],
             @[@"Lọc căn", @"slider.horizontal.3", @"loc"],
             @[@"Lưu khách", @"person.crop.circle.badge.plus", @"khach"],
             @[@"Phiên đăng", @"megaphone.fill", @"phien"]];   // 📣 chọn tin + nhóm, thanh nổi dẫn từng nhóm (MVPostSession)   // 📒 lưu bài vừa chép (+ link) vào Sổ khách         // mở bảng Thích + 🎨 Lọc căn      // biến đổi chữ đoạn đang chọn · tối đa 31 loại nút (5 bit / ô)
}
static inline NSString *MVKeyBarDefaultSnippets(void) {
    return @"Còn trống ạ | Inbox em gửi thêm ảnh và video ạ | Xem nhà 24/7, chủ nhà dễ tính | Mời anh chị qua xem nhà ạ | 📞 Hẹn xem nhà: 0977.003.393";
}
#define kMVNotifyLandscape "com.htpn.copyhtpn/landscape"   // state: bit 0 ẩn thanh nút khi xoay ngang · bit 1 ẩn icon chân bàn phím · bit 2 đã có cài đặt
#define kMVNotifyKBOrder  "com.htpn.copyhtpn/kborder"    // state: mỗi 5 bit = (chỉ số nút + 1), 0 = hết; ô 0–11
#define kMVNotifyKBOrder2 "com.htpn.copyhtpn/kborder2"   // ô 12–23
static inline uint64_t MVEncodeKeyBarOrder(NSArray *ids, int part) {
    NSArray *all = MVKeyBarAllButtons(); uint64_t v = 0; int slot = 0, n = 0;
    for (NSString *x in ids) {
        NSUInteger k = NSNotFound;
        for (NSUInteger i = 0; i < all.count; i++) if ([all[i][2] isEqualToString:x]) { k = i; break; }
        if (k == NSNotFound) continue;
        if (n++ < part * 12) continue;
        if (slot >= 12) break;
        v |= (uint64_t)(k + 1) << (5 * slot++);
    }
    return v;
}
static inline NSArray<NSString *> *MVDecodeKeyBarOrder(uint64_t v, uint64_t v2) {
    NSArray *all = MVKeyBarAllButtons(); NSMutableArray *o = [NSMutableArray array];
    for (int part = 0; part < 2; part++) {
        uint64_t x = part ? v2 : v;
        for (int s = 0; s < 12; s++) { NSUInteger k = (x >> (5 * s)) & 0x1F; if (!k) return o; if (k <= all.count) [o addObject:all[k - 1][2]]; }
    }
    return o;
}
// số nút mỗi hàng của thanh nút (cài đặt kbBarRows: 2 hoặc 3 hàng)
static inline NSUInteger MVKBPerRow(NSUInteger n) {
    CFPropertyListRef v = CFPreferencesCopyAppValue(CFSTR("kbBarRows"), CFSTR("com.htpn.copyhtpn"));
    NSInteger r = 2; if (v) { id o = CFBridgingRelease(v); if ([o respondsToSelector:@selector(integerValue)] && [o integerValue] == 3) r = 3; }
    if (n <= 1) return n; r = MIN(r, (NSInteger)n); return (n + r - 1) / r;
}
static inline NSArray<NSString *> *MVKeyBarDefaultOrder(void) { return @[@"ls", @"yt", @"kho", @"cc", @"nc", @"paste", @"all", @"copy", @"clear", @"hide"]; }

// Dải icon chân bàn phím (giữa nút 😊 và nút CopyHTPN): chỉ hình, 2–10 icon, căn giữa
static inline NSArray<NSArray<NSString *> *> *MVDockAllButtons(void) {
    return @[@[@"Dán tin ảnh gần nhất", @"photo.on.rectangle", @"pimg"],
             @[@"Dán tin chữ gần nhất", @"text.alignleft", @"ptext"],
             @[@"Gộp tin chữ mới nhất + ảnh mới nhất", @"link", @"merge"],
             @[@"Gom tin gộp mới nhất vào thư mục (có gợi ý)", @"tray.and.arrow.down.fill", @"gom"],
             @[@"Dán tin mới nhất của 1 thư mục", @"folder.fill", @"pfolder"],
             @[@"Gửi HD (chia sẻ thẳng vào cuộc trò chuyện đang mở)", @"paperplane.fill", @"zshare"],
             @[@"Dán lại (bộ nhớ tạm)", @"arrow.triangle.2.circlepath", @"again"],
             @[@"Dán SĐT của mình", @"phone.fill", @"myphone"],
             @[@"Script chống trùng (tự chọn CC / NC)", @"dice.fill", @"scr"],
             @[@"Hoàn tác", @"arrow.uturn.backward", @"undo"],
             @[@"Xoá cả ô", @"eraser.fill", @"clear"],
             @[@"Mở bảng ở ô tìm", @"magnifyingglass", @"search"],
             @[@"Lưu tin vừa chép vào Thích", @"star.fill", @"fav"],
             @[@"Mở Kho", @"shippingbox.fill", @"kho"],
             @[@"Kéo con trỏ (giữ rồi vuốt)", @"arrow.left.and.right", @"cursor"],
             @[@"Dán tin gộp gần nhất", @"doc.richtext", @"bundle"],
             @[@"Câu mẫu (riêng của chân bàn phím)", @"text.bubble.fill", @"snip"],
             @[@"Chọn hết", @"selection.pin.in.out", @"all"],
             @[@"Chép cả ô", @"doc.on.doc.fill", @"copyall"],
             @[@"Mở Lịch sử", @"clock.arrow.circlepath", @"ls"],
             @[@"Mở Thích", @"star.circle.fill", @"yt"],
             @[@"Dán tin kế tiếp trong Thích", @"forward.end.fill", @"next"],
             @[@"Xoá dòng trống trong ô", @"line.3.horizontal.decrease", @"clean"],
             @[@"Xuống dòng (không gửi)", @"return", @"newline"],
             @[@"Ẩn bàn phím", @"keyboard.chevron.compact.down", @"hide"],
             @[@"Mở bảng CopyHTPN", @"doc.on.clipboard.fill", @"panel"],
             @[@"Emoji (bàn phím biểu tượng)", @"face.smiling", @"emoji"],
             @[@"Gửi căn (chọn thư mục → căn, dán chữ + ảnh)", MVSendIcon(), @"send"],
             @[@"Câu mẫu 2 (riêng của chân bàn phím)", @"bubble.left.and.bubble.right.fill", @"snip2"],
             @[@"Câu mẫu 3 (riêng của chân bàn phím)", @"ellipsis.bubble.fill", @"snip3"],
             @[@"Câu mẫu 4 (riêng của chân bàn phím)", @"quote.bubble.fill", @"snip4"],
             @[@"Mở thư mục CHUNG CƯ", @"building.2.fill", @"fcc"],
             @[@"Mở thư mục NGUYÊN CĂN", @"house.fill", @"fnc"],
             @[@"Gọi SĐT trong tin chữ mới nhất (2 số trở lên thì chọn)", @"phone.arrow.up.right", @"call"],
             @[@"Gộp tin chữ mới nhất + TẤT CẢ ảnh chép sau nó", @"square.stack.3d.up.fill", @"mergeall"],
             @[@"📒 Lưu khách (bài vừa chép + link vào Sổ khách)", @"person.crop.circle.badge.plus", @"khach"]];   // > 31 loại: bit thứ 6 của từng ô nằm ở dockorder2 << 22 (MVDecodeDockAll)
}
static inline NSArray<NSString *> *MVDockDefaultOrder(void) { return @[@"pimg", @"ptext", @"again", @"myphone", @"scr", @"undo"]; }
#define kMVNotifyDockLayout "com.htpn.copyhtpn/docklayout"   // state: cỡ pt (6 bit) | khoảng cách << 6 | (lên xuống + 32) << 12 | 1 << 20
// … | khung quanh icon << 21 | 2 dòng << 22 | bề ngang ô << 23 (7 bit, 0 = tự động) | chiều cao ô << 30 (7 bit)
// … | lên xuống rộng (+64, 7 bit) << 37 | 1 << 44 | độ lõm (0–100) << 45 | bo hốc << 52 (5 bit) | lề hốc << 57 (4 bit)
static inline uint64_t MVEncodeDockLayout(CGFloat pt, CGFloat gap, CGFloat dy, BOOL frame, BOOL twoRows, CGFloat boxW, CGFloat boxH,
                                          CGFloat wellDepth, CGFloat wellRadius, CGFloat wellMargin) {
    uint64_t p = (uint64_t)MAX(2, MIN(63, lround(pt))), g = (uint64_t)MAX(0, MIN(63, lround(gap))), y = (uint64_t)MAX(0, MIN(63, lround(dy) + 32));
    uint64_t w = (uint64_t)MAX(0, MIN(127, lround(boxW))), h = (uint64_t)MAX(0, MIN(127, lround(boxH)));
    uint64_t y2 = (uint64_t)MAX(0, MIN(127, lround(dy) + 64));
    uint64_t wd = (uint64_t)MAX(0, MIN(100, lround(wellDepth))), wr = (uint64_t)MAX(0, MIN(31, lround(wellRadius))), wm = (uint64_t)MAX(0, MIN(15, lround(wellMargin)));
    return p | (g << 6) | (y << 12) | (1ULL << 20) | ((uint64_t)(frame ? 1 : 0) << 21) | ((uint64_t)(twoRows ? 1 : 0) << 22) | (w << 23) | (h << 30)
             | (y2 << 37) | (1ULL << 44) | (wd << 45) | (wr << 52) | (wm << 57);
}
#define kMVNotifyDockStyle "com.htpn.copyhtpn/dockstyle"   // màu 24 bit | chế độ màu << 25 | kiểu nút << 29 | kiểu xếp << 32 | cách 2 dòng << 34 | trái/phải+64 << 39 | 1 << 46
static inline uint64_t MVEncodeDockStyle(uint32_t hex, NSInteger colorMode, NSInteger set, NSInteger arrange, CGFloat rowGap, CGFloat dx, CGFloat roundD, CGFloat radius, NSInteger groupStyle) {
    uint64_t v = (uint64_t)(hex & 0xFFFFFF);
    v |= (uint64_t)(MAX(0, MIN(15, colorMode))) << 25;
    v |= (uint64_t)(MAX(0, MIN(7, set))) << 29;
    v |= (uint64_t)(MAX(0, MIN(3, arrange))) << 32;
    v |= (uint64_t)(MAX(0, MIN(31, lround(rowGap)))) << 34;
    v |= (uint64_t)(MAX(0, MIN(127, lround(dx) + 64))) << 39;
    v |= (uint64_t)(MAX(0, MIN(63, lround(roundD)))) << 47;   // đường kính nút tròn (0 = tự động)
    v |= (uint64_t)(MAX(0, MIN(63, lround(radius)))) << 53;   // bo góc nút chữ nhật 3D (0 = theo phím 3D)
    v |= (uint64_t)(MAX(0, MIN(3, groupStyle))) << 59;        // 0 vạch mảnh · 1 vạch 3D nổi · 2 nút có cả chữ
    return v | (1ULL << 46);
}
#define kMVNotifyDockOrder "com.htpn.copyhtpn/dockorder"   // state: 10 ô × 5 bit (mã+1) | cỡ << 50 (3 bit) | tắt << 53
static inline uint64_t MVEncodeDock(NSArray *ids, NSInteger size, BOOL on) {
    NSArray *all = MVDockAllButtons(); uint64_t v = 0; int slot = 0;
    for (NSString *x in ids) {
        if (slot >= 10) break;
        NSUInteger k = NSNotFound;
        for (NSUInteger i = 0; i < all.count; i++) if ([all[i][2] isEqualToString:x]) { k = i; break; }
        if (k == NSNotFound) continue;
        v |= (uint64_t)((k + 1) & 0x1F) << (5 * slot++);
    }
    v |= (uint64_t)(MAX(0, MIN(7, size)) & 7) << 50;
    if (!on) v |= 1ULL << 53;
    return v;
}
#define kMVNotifyDockOrder2 "com.htpn.copyhtpn/dockorder2"   // state: ô 11–14 × 5 bit | trải hết chân bàn phím << 20 | 1 << 21 | bit thứ 6 của ô 0–13 << 22
static inline uint64_t MVEncodeDock2(NSArray *ids, BOOL full) {
    NSArray *all = MVDockAllButtons(); uint64_t v = 0; int slot = 0, n = 0;
    for (NSString *x in ids) {
        NSUInteger k = NSNotFound;
        for (NSUInteger i = 0; i < all.count; i++) if ([all[i][2] isEqualToString:x]) { k = i; break; }
        if (k == NSNotFound) continue;
        if (n < 14 && ((k + 1) >> 5)) v |= 1ULL << (22 + n);
        if (n++ < 10) continue;
        if (slot >= 4) break;
        v |= (uint64_t)((k + 1) & 0x1F) << (5 * slot++);
    }
    return v | ((uint64_t)(full ? 1 : 0) << 20) | (1ULL << 21);
}
// đọc cả 14 ô (mã 6 bit: 5 bit ở ô + bit cao ở dockorder2)
static inline NSArray<NSString *> *MVDecodeDockAll(uint64_t v, uint64_t v2) {
    NSArray *all = MVDockAllButtons(); NSMutableArray *o = [NSMutableArray array];
    BOOL ext = (v2 >> 21) & 1;
    for (int s = 0; s < 14; s++) {
        if (s >= 10 && !ext) break;
        NSUInteger k = s < 10 ? (v >> (5 * s)) & 0x1F : (v2 >> (5 * (s - 10))) & 0x1F;
        if (ext) k |= ((v2 >> (22 + s)) & 1) << 5;
        if (!k) break;
        if (k <= all.count) [o addObject:all[k - 1][2]];
    }
    return o.count ? o : MVDockDefaultOrder();
}
static inline NSArray<NSString *> *MVDecodeDock2(uint64_t v) {
    NSArray *all = MVDockAllButtons(); NSMutableArray *o = [NSMutableArray array];
    for (int s = 0; s < 4; s++) { NSUInteger k = (v >> (5 * s)) & 0x1F; if (!k) break; if (k <= all.count) [o addObject:all[k - 1][2]]; }
    return o;
}
static inline NSArray<NSString *> *MVDecodeDock(uint64_t v) {
    NSArray *all = MVDockAllButtons(); NSMutableArray *o = [NSMutableArray array];
    for (int s = 0; s < 10; s++) { NSUInteger k = (v >> (5 * s)) & 0x1F; if (!k) break; if (k <= all.count) [o addObject:all[k - 1][2]]; }
    return o.count ? o : MVDockDefaultOrder();
}

static inline NSArray<NSString *> *MVKeyBarColorKeys(void) { return @[@"kbColorBg", @"kbColorBtn", @"kbColorBorder", @"kbColorText"]; }
#define kMVNotifyKBColors1 "com.htpn.copyhtpn/kbcolors1"   // state: nền thanh | nền nút << 32 (mỗi màu 0x01RRGGBB, 0 = theo bảng màu)
#define kMVNotifyKBColors2 "com.htpn.copyhtpn/kbcolors2"   // state: viền | chữ << 32
#define kMVNotifyKB3DA "com.htpn.copyhtpn/kb3d-a"     // tuỳ chỉnh phím 3D (số) — app sandbox không đọc được file
#define kMVNotifyKB3DB "com.htpn.copyhtpn/kb3d-b"     // màu nền | mặt sáng
#define kMVNotifyKB3DC "com.htpn.copyhtpn/kb3d-c"     // mặt tối | viền sáng
#define kMVNotifyKB3DD "com.htpn.copyhtpn/kb3d-d"     // viền tối | thân phím | vệt sáng cao / độ sáng
#define kMVNotifyKBFlags "com.htpn.copyhtpn/kb-flags"  // công tắc thanh nút cho app chưa có settings.plist (số hàng, khung dài…)
// các công tắc gói vào kMVNotifyKBFlags: mỗi mục 2 bit (0 = chưa đặt, 1 = tắt, 2 = bật); kbBarRows, kbFx lưu số + 1 (3 bit)
static inline NSArray<NSString *> *MVKBFlagKeys(void) {
    return @[ @"kbClipFull", @"kbClipRow", @"kbClipRecent", @"kbSwipeCursor", @"kbDelSelect", @"kbKeepNumbers", @"zaloTextFirst", @"keyBarHideLandscape", @"kbFolderQuick" ];
}
static inline uint64_t MVKBFlagsEncode(id (^get)(NSString *)) {
    uint64_t v = 1ULL << 63; int s = 0;
    for (NSString *k in MVKBFlagKeys()) { id o = get(k); if ([o respondsToSelector:@selector(boolValue)]) v |= (uint64_t)([o boolValue] ? 2 : 1) << s; s += 2; }
    for (NSString *k in @[ @"kbBarRows", @"kbFx" ]) { id o = get(k); if ([o respondsToSelector:@selector(integerValue)]) v |= (uint64_t)(MIN(6, MAX(0, [o integerValue])) + 1) << s; s += 3; }
    return v;
}
static inline NSDictionary *MVKBFlagsDecode(uint64_t v) {
    if (!(v >> 63)) return nil;
    NSMutableDictionary *o = [NSMutableDictionary dictionary]; int s = 0;
    for (NSString *k in MVKBFlagKeys()) { uint64_t x = (v >> s) & 3; if (x) o[k] = @(x == 2); s += 2; }
    for (NSString *k in @[ @"kbBarRows", @"kbFx" ]) { uint64_t x = (v >> s) & 7; if (x) o[k] = @((NSInteger)x - 1); s += 3; }
    return o;
}

static inline NSArray<NSString *> *MVGroupColorNames(void) {
    return @[@"Xanh ngọc", @"Cam san hô", @"Tím", @"Vàng hổ phách", @"Hồng", @"Xanh dương", @"Xanh lá", @"Đỏ"];
}
