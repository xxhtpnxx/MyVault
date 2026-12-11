// Shared constants between the tweak (SpringBoard + apps) and the Settings bundle.
#pragma once
#import <Foundation/Foundation.h>

#define kMVPrefsDomain      @"com.htpn.copyhtpn"

// Darwin notifications (work across sandboxed processes)
#define kMVNotifyPrefs      "com.htpn.copyhtpn/prefs"    // Settings changed      (Settings -> SpringBoard)
#define kMVNotifyClear      "com.htpn.copyhtpn/clear"    // Clear history button  (Settings -> SpringBoard)
#define kMVNotifyOpenKB     "com.htpn.copyhtpn/open-kb"  // Keyboard button tap   (App -> SpringBoard)
#define kMVNotifyPaste      "com.htpn.copyhtpn/paste"    // Item picked, paste it (SpringBoard -> App)
#define kMVNotifyKBState    "com.htpn.copyhtpn/kbstate"  // Keyboard settings carried in notify state (SpringBoard -> Apps)

// In-app panel (the panel runs inside the frontmost app so it gets the real keyboard)
#define kMVNotifyShowPrefix "com.htpn.copyhtpn/show"       // + "/<bundle id>"  (SpringBoard -> app)
#define kMVNotifyShowAck    "com.htpn.copyhtpn/show-ack"   // app is showing the panel (App -> SpringBoard)
#define kMVNotifyClosed     "com.htpn.copyhtpn/closed"     // app closed the panel     (App -> SpringBoard)
#define kMVNotifyCmd        "com.htpn.copyhtpn/cmd"        // command files waiting    (App -> SpringBoard)
#define kMVNotifyOpenInApp  "com.htpn.copyhtpn/open-inapp" // app opened its panel from its own snapshot (App -> SpringBoard)
#define kMVNotifyRefreshedPrefix "com.htpn.copyhtpn/refreshed" // + "/<bundle id>": fresh snapshot written (SpringBoard -> app)
#define kMVClientDirName    @"CopyHTPN"                    // <app home>/tmp/CopyHTPN

// Backup / restore (Settings <-> SpringBoard); results travel in preferences
#define kMVNotifyBackup      "com.htpn.copyhtpn/backup"
#define kMVNotifyBackupDone  "com.htpn.copyhtpn/backup-done"
#define kMVNotifyRestore     "com.htpn.copyhtpn/restore"
#define kMVNotifyRestoreDone "com.htpn.copyhtpn/restore-done"
#define kMVNotifyICloud      "com.htpn.copyhtpn/icloud"       // "Sao lưu lên iCloud ngay" (Settings -> SpringBoard)
#define kMVNotifyICloudDone  "com.htpn.copyhtpn/icloud-done"
#define kMVNotifyDebugExport     "com.htpn.copyhtpn/debug-export"
#define kMVNotifyDebugExportDone "com.htpn.copyhtpn/debug-export-done"
#define kMVNotifyScriptImport     "com.htpn.copyhtpn/script-import"      // Settings picked a .js (path in prefs)
#define kMVNotifyScriptImportDone "com.htpn.copyhtpn/script-import-done"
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
#define MV_COLOR_ROLES 30
extern uint32_t gMVCustomColor[MV_COLOR_ROLES];
static inline UIColor *MVThemeColor(int role) {
    if (role < 0 || role >= MV_COLOR_ROLES) role = 0;
    uint32_t c = gMVCustomColor[role];
    if (c & 0x01000000) return [UIColor colorWithRed:((c >> 16) & 0xFF) / 255.0 green:((c >> 8) & 0xFF) / 255.0 blue:(c & 0xFF) / 255.0 alpha:1];
    if (role >= 6) {
        static const unsigned int ui[MV_COLOR_ROLES - 6] = {
            0x5CC9D1, 0xE0262E, 0xF4F4F7, 0x9C9CA8,             // màu chọn, chữ trên màu chọn, chữ chính, chữ phụ
            0x3D7BFF, 0x2EC4CC, 0xFF8A2A, 0x2FD34B,             // viền ☰, viền ô thư mục, viền ⚙︎, nút Xong / Dán
            0xF5C02E, 0x4D8DFF, 0xFF4D6D,                       // 3 thư mục hay dùng
            0x3BE05A, 0x3D7BFF, 0xFF4D8D, 0xFF5A3C,             // nút gom, chia sẻ, đóng dấu, xoá
            0x2A2A31,                                           // viền thẻ tin
            0x3BE05A, 0x5CC9D1, 0xF5C02E, 0x8AB4FF,             // thông số: giá, m², tầng, thông số phụ
            0xB58CFF,                                           // ô "🖼 n ▾" (số ảnh)
            0xFFB938, 0x8AB4FF, 0xC9C9D3,                       // dòng dưới thẻ: số thứ tự, ngày, giờ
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
extern NSInteger gMVBtnStyle;   // kiểu nút ("ccBtnStyle"): 0 viền neon nền tối · 1 đặc màu · 2 chỉ viền nền trong
extern BOOL gMVShowDate;        // dòng dưới thẻ có ngày ("ccShowDate", mặc định bật)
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
    gMVRadius = num(@"ccRadius", 5, 0, 14);
    gMVCardRadius = num(@"ccCardRadius", 12, 0, 22);
    gMVThumbRadius = num(@"ccThumbRadius", 7, 0, 22);
    if (num(@"ccRadiusLink", 1, 0, 1) > 0.5) {          // bo góc đồng bộ: thẻ, ảnh theo thanh "bo góc nút"
        gMVCardRadius = MIN(22, round(gMVRadius * 1.6 + 4));
        gMVThumbRadius = MIN(22, round(gMVRadius * 1.2 + 1));
    }
    gMVCardPad = num(@"ccCardPad", 9, 4, 16);
    gMVCardGap = num(@"ccCardGap", 8, 0, 16);
    gMVBtnStyle = (NSInteger)num(@"ccBtnStyle", 0, 0, 3);
    gMVTickSize = num(@"ccTickSize", 22, 16, 34);
    gMVExtraFont = num(@"ccExtraFont", 12, 9, 16);
    gMVCloseArea = (NSInteger)num(@"ccCloseArea", 3, 0, 3);
    gMVCloseTaps = (NSInteger)num(@"ccCloseTaps", 1, 1, 2);
    gMVShowDate = num(@"ccShowDate", 1, 0, 1) > 0.5;
    gMVTapToView = num(@"ccTapToView", 0, 0, 1) > 0.5;
}
// màu nút theo kiểu nút: nền, chữ / biểu tượng
static inline UIColor *MVBtnBG(UIColor *c) {
    if (gMVBtnStyle == 1) return c;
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
static inline void MVKeyfy(UIView *v, UIColor *face) {
    if (!v) return;
    if (gMVBtnStyle != 3) {
        if ([[v.layer valueForKey:@"mvKey"] boolValue]) {
            v.layer.contents = nil;
            v.layer.shadowOpacity = 0;
            [v.layer setValue:@NO forKey:@"mvKey"];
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

// 15 bộ màu có sẵn ("Bộ màu có sẵn" trong Cài đặt). Bộ 1 = mặc định (bỏ hết màu riêng)
static inline NSArray<NSArray *> *MVColorPresets(void) {
    // tên, nền bảng, nền thẻ, ô tìm / thanh tab, màu chọn, chữ trên màu chọn, chữ chính, chữ phụ, giá, m², tầng, số thứ tự, ngày, viền thẻ
    NSArray *raw = @[
        @[ @"1 · Neon bàn phím (mặc định)" ],
        @[ @"2 · Xanh đêm", @"0B1220", @"131C2E", @"1C2840", @"4F8CFF", @"FFFFFF", @"E8EEFF", @"8A9BC0", @"34D399", @"60A5FA", @"FBBF24", @"F59E0B", @"93C5FD", @"2E4A7A" ],
        @[ @"3 · Hổ phách ấm", @"17120D", @"241B13", @"33271C", @"F5A524", @"2A1600", @"FFF4E0", @"C9B59A", @"9BE15D", @"F5A524", @"FF7A59", @"F5A524", @"E6C89A", @"6B4A22" ],
        @[ @"4 · Tím hồng synth", @"120C1F", @"1E1530", @"2B1F45", @"FF5FA2", @"FFFFFF", @"FFFFFF", @"B9A7D9", @"5EEAD4", @"B58CFF", @"FF5FA2", @"FF5FA2", @"B58CFF", @"7A4BD1" ],
        @[ @"5 · Rừng xanh", @"0C1510", @"14201A", @"1D2E25", @"3BE05A", @"062B10", @"EAFBEF", @"9DBFA8", @"3BE05A", @"7DD3C0", @"F5C02E", @"A3E635", @"7DD3C0", @"2F6B45" ],
        @[ @"6 · Sáng iOS", @"F2F2F7", @"FFFFFF", @"E5E5EA", @"007AFF", @"FFFFFF", @"1C1C1E", @"6E6E73", @"248A3D", @"0071A4", @"B25000", @"C93400", @"0040DD", @"D1D1D6" ],
        @[ @"7 · Đỏ bàn phím", @"140A0B", @"221214", @"331A1D", @"E0262E", @"FFFFFF", @"FFF1F1", @"C79A9D", @"3BE05A", @"5CC9D1", @"F5C02E", @"FF5A5F", @"FFB938", @"E0262E" ],
        @[ @"8 · Cam neon", @"120D08", @"1F1610", @"2E2118", @"FF8A1F", @"1F0E00", @"FFF3E6", @"C6A88A", @"3BE05A", @"38D4F5", @"FFD23F", @"FF8A1F", @"38D4F5", @"A3521A" ],
        @[ @"9 · Biển ngọc", @"071417", @"0E2226", @"163238", @"14C8C0", @"022322", @"E6FFFC", @"8FBFBB", @"A3E635", @"14C8C0", @"FFC857", @"FFC857", @"7FD8FF", @"1D6B6E" ],
        @[ @"10 · Chanh trên đen", @"0A0A0A", @"161616", @"222222", @"D4FF3A", @"1A2200", @"FAFAFA", @"9A9A9A", @"D4FF3A", @"5CC9D1", @"FF6B6B", @"D4FF3A", @"9AA4FF", @"3A3A3A" ],
        @[ @"11 · Than chì đơn sắc", @"101113", @"1A1C1F", @"26292D", @"E8EAED", @"101113", @"F4F5F6", @"8B9096", @"C8CDD2", @"C8CDD2", @"C8CDD2", @"FFFFFF", @"AEB4BA", @"3A3F45" ],
        @[ @"12 · Mint sáng", @"EEF6F3", @"FFFFFF", @"DDEDE7", @"12A37A", @"FFFFFF", @"10241D", @"5E7A70", @"12833F", @"0B7A8C", @"B85C00", @"C2410C", @"1D4ED8", @"B8D9CC" ],
        @[ @"13 · Hoàng kim", @"0E0C08", @"1A1710", @"272217", @"D4AF37", @"1A1300", @"FFF8E1", @"B8A77A", @"7BD389", @"E8C766", @"F28C28", @"D4AF37", @"E8C766", @"6E5A1E" ],
        @[ @"14 · Băng giá", @"0A1016", @"121B24", @"1B2733", @"9EE7FF", @"06202B", @"F2FAFF", @"93A8B8", @"7CF2B0", @"9EE7FF", @"C9B6FF", @"9EE7FF", @"C9B6FF", @"3B5468" ],
        @[ @"15 · Hoa anh đào sáng", @"FBF1F4", @"FFFFFF", @"F6E1E8", @"E0457B", @"FFFFFF", @"2A1620", @"7A5865", @"1F8A4C", @"0E7490", @"B45309", @"E0457B", @"7C3AED", @"F0C7D5" ],
    ];
    NSArray *keys = @[ @"colorCard", @"colorItem", @"colorField", @"colorAccent", @"colorAccentText", @"colorText", @"colorSubText",
                       @"colorSpecPrice", @"colorSpecArea", @"colorSpecFloor", @"colorMetaNum", @"colorMetaDate", @"colorCardBorder" ];
    NSMutableArray *out = [NSMutableArray array];
    for (NSArray *p in raw) {
        NSMutableDictionary *d = [NSMutableDictionary dictionary];
        if (p.count == keys.count + 1) {
            for (NSUInteger k = 0; k < keys.count; k++) d[keys[k]] = p[k + 1];
            d[@"colorSidebar"] = p[3];               // cột / cây thư mục = màu ô tìm
            d[@"colorMetaTime"] = p[7];              // giờ = chữ phụ
            d[@"colorIconCheck"] = p[4];             // nút ✓ gom = màu chọn
        }
        [out addObject:@[ p[0], d ]];
    }
    return out;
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
             @"colorMetaNum", @"colorMetaDate", @"colorMetaTime"];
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
// Thanh nút trên bàn phím: mọi nút có thể chọn (tên, biểu tượng, mã). Thứ tự & số nút: cài đặt "keyBarOrder"
static inline NSArray<NSArray<NSString *> *> *MVKeyBarAllButtons(void) {
    return @[@[@"L.Sử", @"clock.arrow.circlepath", @"ls"], @[@"Thích", @"star.fill", @"yt"], @[@"Kho", @"shippingbox.fill", @"kho"],
             @[@"CC", @"building.2", @"cc"], @[@"NC", @"house", @"nc"],
             @[@"Dán", @"doc.on.clipboard", @"paste"], @[@"All", @"selection.pin.in.out", @"all"], @[@"Chép", @"doc.on.doc", @"copy"],
             @[@"Xoá", @"eraser", @"clear"], @[@"Ẩn", @"keyboard.chevron.compact.down", @"hide"],
             @[@"Mẫu", @"text.bubble", @"snip"], @[@"AI", @"sparkles", @"ai"],
             @[@"Hashtag", @"number", @"tag"], @[@"Dán căn", @"photo.on.rectangle.angled", @"can"]];
}
static inline NSString *MVKeyBarDefaultSnippets(void) {
    return @"Còn trống ạ | Inbox em gửi thêm ảnh và video ạ | Xem nhà 24/7, chủ nhà dễ tính | Mời anh chị qua xem nhà ạ | 📞 Hẹn xem nhà: 0977.003.393";
}
#define kMVNotifyKBOrder "com.htpn.copyhtpn/kborder"   // state: mỗi 4 bit = (chỉ số nút + 1), 0 = hết; tối đa 15 nút
static inline uint64_t MVEncodeKeyBarOrder(NSArray *ids) {
    NSArray *all = MVKeyBarAllButtons(); uint64_t v = 0; int slot = 0;
    for (NSString *x in ids) {
        if (slot >= 15) break;
        NSUInteger k = NSNotFound;
        for (NSUInteger i = 0; i < all.count; i++) if ([all[i][2] isEqualToString:x]) { k = i; break; }
        if (k == NSNotFound) continue;
        v |= (uint64_t)(k + 1) << (4 * slot++);
    }
    return v;
}
static inline NSArray<NSString *> *MVDecodeKeyBarOrder(uint64_t v) {
    NSArray *all = MVKeyBarAllButtons(); NSMutableArray *o = [NSMutableArray array];
    for (int s = 0; s < 15; s++) { NSUInteger k = (v >> (4 * s)) & 0xF; if (!k) break; if (k <= all.count) [o addObject:all[k - 1][2]]; }
    return o;
}
static inline NSArray<NSString *> *MVKeyBarDefaultOrder(void) { return @[@"ls", @"yt", @"kho", @"cc", @"nc", @"paste", @"all", @"copy", @"clear", @"hide"]; }

static inline NSArray<NSString *> *MVKeyBarColorKeys(void) { return @[@"kbColorBg", @"kbColorBtn", @"kbColorBorder", @"kbColorText"]; }
#define kMVNotifyKBColors1 "com.htpn.copyhtpn/kbcolors1"   // state: nền thanh | nền nút << 32 (mỗi màu 0x01RRGGBB, 0 = theo bảng màu)
#define kMVNotifyKBColors2 "com.htpn.copyhtpn/kbcolors2"   // state: viền | chữ << 32
#define kMVNotifyKB3DA "com.htpn.copyhtpn/kb3d-a"     // tuỳ chỉnh phím 3D (số) — app sandbox không đọc được file
#define kMVNotifyKB3DB "com.htpn.copyhtpn/kb3d-b"     // màu nền | mặt sáng
#define kMVNotifyKB3DC "com.htpn.copyhtpn/kb3d-c"     // mặt tối | viền sáng
#define kMVNotifyKB3DD "com.htpn.copyhtpn/kb3d-d"     // viền tối | thân phím | vệt sáng cao / độ sáng

static inline NSArray<NSString *> *MVGroupColorNames(void) {
    return @[@"Xanh ngọc", @"Cam san hô", @"Tím", @"Vàng hổ phách", @"Hồng", @"Xanh dương", @"Xanh lá", @"Đỏ"];
}
