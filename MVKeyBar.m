#import <notify.h>
#import <objc/runtime.h>
#import "MVPostSession.h"
#import "MVSendScript.h"
#import "MVShared.h"
#import "MVKeyBar.h"
#import "MVAIChat.h"
#import "MVAIDictate.h"
#import "MVDockBar.h"
#import "MVClipList.h"
#import "MVScriptRunner.h"
#import "MVAppHost.h"
#import "MVAutoSort.h"
#import "MVStore.h"
#import "MVAITemplates.h"
#import "MVZaloShare.h"
#import "MVPanelController.h"
#import "MVSnipPopup.h"
#import "MVToast.h"
#import "MVPhonePicker.h"
#import <objc/runtime.h>
static char kMVSnipKey;
extern void MVKBAIRewrite(NSString *orig, NSString *templateBody, void (^done)(NSString *out, NSString *err));
extern NSString *MVKBAIName(void);   // "Claude" / "Gemini" theo Cài đặt

static BOOL gOn = NO, gStarted = NO;
static BOOL gHideLand = NO;                 // công tắc: xoay ngang thì ẩn thanh nút
static BOOL MVKBLandscape(void) { CGRect b = UIScreen.mainScreen.bounds; return b.size.width > b.size.height; }
static BOOL MVKBOnNow(void) { return gOn && !(gHideLand && MVKBLandscape()); }
static BOOL gInsideNow = NO;   // thanh đang nằm TRONG bàn phím hệ thống (như SquidExtender)
static BOOL gInsideFailed = NO; // bàn phím không cao thêm được -> quay về thanh phụ
static CFAbsoluteTime gInsideSince;
extern CGFloat MVKBBaseHeight(void);
static UIWindow *gWin;          // dự phòng khi không tìm thấy khung bàn phím
static UIView *gBar;            // thanh nút: gắn thẳng lên khung bàn phím để đi liền cùng bàn phím
static NSMutableArray<UIButton *> *gBtns;
static __weak UIResponder *gResp;
static void (^gOpenTab)(NSInteger);
static __weak UIButton *gLastBtn;     // nút vừa bấm: thông báo nổi ngay phía trên
static __weak UILabel *gFlashLabel;
static CGFloat gBtnH = 32;
static CGFloat gWidthPct = 1.0;     // phần bề ngang màn hình dành cho 5 nút (Cài đặt → Bề ngang nút)          // cao mỗi nút (Cài đặt → Cỡ nút)
static NSArray<NSString *> *gOrder;  // mã nút theo thứ tự (Cài đặt → Sắp xếp nút)
// Tự co giãn: luôn 2 hàng, số cột = nửa số nút (làm tròn lên)
static NSInteger MVKBCount(void) { return gOrder.count ? (NSInteger)gOrder.count : 10; }
static id MVKBGeneralPref(NSString *key);
// số hàng nút: 2 (mặc định) hoặc 3 (⚙︎ → Thanh nút 3 hàng, nút nhỏ hơn)
static NSInteger MVKBRowPref(void) { id v = MVKBGeneralPref(@"kbBarRows"); NSInteger r = [v respondsToSelector:@selector(integerValue)] ? [v integerValue] : 2; return r == 3 ? 3 : 2; }
static NSInteger MVKBRows(void) { NSInteger n = MVKBCount(); if (n <= 1) return 1; return MIN(MVKBRowPref(), n); }
static NSInteger MVKBCols(void) { NSInteger n = MVKBCount(), r = MVKBRows(); return MAX(1, (n + r - 1) / r); }
static CGFloat MVKBBtnH(void);
static CGFloat gClipH = 0;       // hàng tin vừa chép trên cùng (0 = ẩn)
static const CGFloat kClipRowH = 36;
#define kBarH (gClipH + MVKBRows() * (MVKBBtnH() + MVKBGap()) + 5)
static CGFloat MVKBGap(void) { return MVKBRows() >= 3 ? 4 : 5; }
static CGFloat MVKBBtnH(void) { return MVKBRows() >= 3 ? round(gBtnH * 0.72) : gBtnH; }   // 3 hàng: nút thấp hơn ~28%

@interface UIResponder (MVKeyBar)
- (void)mvkb_capture:(id)sender;
@end
@implementation UIResponder (MVKeyBar)
- (void)mvkb_capture:(id)sender { gResp = self; }
@end

@interface MVKeyBarWindow : UIWindow
@end
@implementation MVKeyBarWindow
- (BOOL)canBecomeKeyWindow { return NO; }   // không lấy mất ô đang gõ
- (BOOL)_canBecomeKeyWindow { return NO; }
@end

static UIColor *MVKBHex(unsigned h, CGFloat a) {
    return [UIColor colorWithRed:((h >> 16) & 0xFF) / 255.0 green:((h >> 8) & 0xFF) / 255.0 blue:(h & 0xFF) / 255.0 alpha:a];
}

static int gCBar, gCBtn, gCBorder, gCText;
static uint32_t gXBar, gXBtn, gXBorder, gXText;   // màu riêng (0x01RRGGBB), ưu tiên hơn bảng màu
static const unsigned kBarColors[8]    = { 0x1c1c1e, 0x000000, 0x000000, 0x2c2c2e, 0x0d1b2a, 0x2b1d14, 0xf2f2f7, 0xd1d3d9 };   // 2 = trong suốt
static const unsigned kBtnColors[8]    = { 0x2c2c2e, 0x000000, 0x3a3a3c, 0x000000, 0x1f3324, 0x1d2b45, 0xffffff, 0xe5e5ea };   // 3 = trong suốt
static const unsigned kBorderColors[8] = { 0x3a3a3c, 0x000000, 0x7cfc7c, 0x0a84ff, 0xffffff, 0x8e8e93, 0xff6fae, 0xffd60a };   // 1 = không viền
static const unsigned kTextColors[8]   = { 0x7cfc7c, 0xffffff, 0x64d2ff, 0xffd60a, 0xff6fae, 0xff9f0a, 0x000000, 0x8e8e93 };


// ---- Nút kiểu phím BroadHTPN: viền kim loại, mặt lõm, thân phím + bóng đổ ----
static NSInteger gStyle = 0;   // 0 = giống bàn phím (3D), 1 = phẳng
static NSDictionary *MVKBBroadPrefs(void) {
    static NSDictionary *d; static CFAbsoluteTime at;
    if (!d || CFAbsoluteTimeGetCurrent() - at > 5) {
        d = [NSDictionary dictionaryWithContentsOfFile:MVJBPath(@"/Library/BroadHTPN/prefs.plist")] ?: @{};
        at = CFAbsoluteTimeGetCurrent();
    }
    return d;
}
// Tuỳ chỉnh phím 3D của CopyHTPN (SpringBoard ghi ra file để app đọc được)
static NSDictionary *gKB3DSB;   // SpringBoard: đặt thẳng từ cài đặt
static NSDictionary *gKB3DFile; static CFAbsoluteTime gKB3DAt;
// Gói tuỳ chỉnh vào 4 trạng thái notify (64 bit) để mọi app đọc được. Trường "chưa đặt" = toàn bit 1.
typedef struct { const char *key; int bits; double scale; } MVKB3DField;
static const MVKB3DField kKB3DA[] = {
    { "kbTextSize", 7, 0.5 }, { "kbBarIconSize", 7, 0.5 }, { "kb3dDepth", 4, 1 }, { "kb3dRing", 4, 2 }, { "kb3dPress", 4, 2 },
    { "kb3dRound", 7, 1 }, { "kb3dConcave", 7, 1 }, { "kb3dShadow", 7, 1 }, { "kb3dGloss", 2, 1 }, { "kb3dFollow", 2, 1 },
    { "kb3dFont", 3, 1 }, { "kb3dIcons", 2, 1 } };   // 56 bit
static const MVKB3DField kKB3DGW[] = { { "kb3dGlossWidth", 7, 1 } };   // nằm ở bit 25–31 của trạng thái B
static const MVKB3DField kKB3DMT[] = { { "keyBarMount", 2, 1 } };      // bit 25–26 của trạng thái C
static uint64_t MVKB3DPack(NSDictionary *d, const MVKB3DField *f, int n) {
    uint64_t v = 0; int sh = 0;
    for (int i = 0; i < n; i++) {
        uint64_t mx = (1ULL << f[i].bits) - 1, x = mx;
        id o = d[@(f[i].key)];
        if ([o isKindOfClass:NSNumber.class]) x = MIN((uint64_t)MAX(0, llround([o doubleValue] * f[i].scale)), mx - 1);
        v |= x << sh; sh += f[i].bits;
    }
    return v;
}
static void MVKB3DUnpack(uint64_t v, const MVKB3DField *f, int n, NSMutableDictionary *out) {
    int sh = 0;
    for (int i = 0; i < n; i++) {
        uint64_t mx = (1ULL << f[i].bits) - 1, x = (v >> sh) & mx;
        if (x != mx) out[@(f[i].key)] = @(x / f[i].scale);
        sh += f[i].bits;
    }
}
static NSString *MVKBHexOf(uint32_t c) { return (c & 0x01000000) ? [NSString stringWithFormat:@"%06X", c & 0xFFFFFF] : nil; }
static uint32_t MVKBColorOf(id v) {
    if (![v isKindOfClass:NSString.class]) return 0;
    NSString *h = [[v stringByReplacingOccurrencesOfString:@"#" withString:@""] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    unsigned x = 0;
    return h.length == 6 && [[NSScanner scannerWithString:h] scanHexInt:&x] ? (0x01000000 | x) : 0;
}
static NSArray<NSNumber *> *MVKB3DEncode(NSDictionary *d) {   // SpringBoard
    uint64_t a = MVKB3DPack(d, kKB3DA, sizeof(kKB3DA) / sizeof(kKB3DA[0]));
    uint64_t b = (MVKBColorOf(d[@"kb3dBg"]) & 0x01FFFFFF) | (MVKB3DPack(d, kKB3DGW, 1) << 25) | ((uint64_t)MVKBColorOf(d[@"kb3dFaceTop"]) << 32);
    uint64_t c = (MVKBColorOf(d[@"kb3dFaceBot"]) & 0x01FFFFFF) | (MVKB3DPack(d, kKB3DMT, 1) << 25) | ((uint64_t)MVKBColorOf(d[@"kb3dRingTop"]) << 32);
    static const MVKB3DField g[] = { { "kb3dGlossHeight", 7, 1 }, { "kb3dGlossAlpha", 7, 1 } };
    uint64_t dd = (MVKBColorOf(d[@"kb3dRingBot"]) & 0x01FFFFFF) | ((uint64_t)(MVKBColorOf(d[@"kb3dBase"]) & 0x01FFFFFF) << 25) | (MVKB3DPack(d, g, 2) << 50);
    return @[ @(a), @(b), @(c), @(dd) ];
}
static NSDictionary *MVKB3DFromStates(void) {
    static int ta, tb, tc, td;
    if (!ta) { notify_register_check(kMVNotifyKB3DA, &ta); notify_register_check(kMVNotifyKB3DB, &tb); notify_register_check(kMVNotifyKB3DC, &tc); notify_register_check(kMVNotifyKB3DD, &td); }
    uint64_t a = 0, b = 0, c = 0, d = 0;
    notify_get_state(ta, &a); notify_get_state(tb, &b); notify_get_state(tc, &c); notify_get_state(td, &d);
    if (!a && !b && !c && !d) return nil;   // SpringBoard chưa đăng
    NSMutableDictionary *o = [NSMutableDictionary dictionary];
    MVKB3DUnpack(a, kKB3DA, sizeof(kKB3DA) / sizeof(kKB3DA[0]), o);
    NSString *(^put)(NSString *, uint32_t) = ^NSString *(NSString *k, uint32_t col) { NSString *h = MVKBHexOf(col); if (h) o[k] = h; return h; };
    put(@"kb3dBg", (uint32_t)(b & 0x01FFFFFF)); put(@"kb3dFaceTop", (uint32_t)(b >> 32));
    put(@"kb3dFaceBot", (uint32_t)(c & 0x01FFFFFF)); put(@"kb3dRingTop", (uint32_t)(c >> 32));
    MVKB3DUnpack(b >> 25, kKB3DGW, 1, o);
    MVKB3DUnpack(c >> 25, kKB3DMT, 1, o);
    put(@"kb3dRingBot", (uint32_t)(d & 0x01FFFFFF)); put(@"kb3dBase", (uint32_t)((d >> 25) & 0x01FFFFFF));
    static const MVKB3DField g[] = { { "kb3dGlossHeight", 7, 1 }, { "kb3dGlossAlpha", 7, 1 } };
    MVKB3DUnpack(d >> 50, g, 2, o);
    return o;
}
static NSDictionary *MVKB3D(void) {
    if (gKB3DSB) return gKB3DSB;
    if (!gKB3DFile || CFAbsoluteTimeGetCurrent() - gKB3DAt > 5) {
        gKB3DFile = MVKB3DFromStates()
                 ?: [NSDictionary dictionaryWithContentsOfFile:MVJBPath(@"/Library/CopyHTPN/keybar3d.plist")] ?: @{};
        gKB3DAt = CFAbsoluteTimeGetCurrent();
    }
    return gKB3DFile;
}
static BOOL MVKB3DFollow(void) { id v = MVKB3D()[@"kb3dFollow"]; return [v isKindOfClass:NSNumber.class] ? [v boolValue] : YES; }
static NSDictionary *MVKBBroadPrefs(void);
// Số / bật-tắt: cài đặt riêng của CopyHTPN (nếu đã chỉnh) > cài đặt bàn phím BroadHTPN (nếu "theo bàn phím") > mặc định
static id MVKBFromBroad(NSString *k) {
    if (!MVKB3DFollow()) return nil;
    NSDictionary *b = MVKBBroadPrefs();
    id (^num)(NSString *) = ^id(NSString *x) { id v = b[x]; return [v isKindOfClass:NSNumber.class] || [v isKindOfClass:NSString.class] ? @([v doubleValue]) : nil; };
    // phím bàn phím cao ~46pt, nút thanh chỉ ~32pt: thu nhỏ độ dày theo tỉ lệ cho cân
    CGFloat sc = MVKBBtnH() / 46.0;
    if ([k isEqualToString:@"kb3dDepth"]) { NSNumber *v = num(@"depth"); return v ? @(v.doubleValue * sc) : nil; }
    if ([k isEqualToString:@"kb3dRing"]) { NSNumber *v = num(@"ring"); return v ? @(v.doubleValue * sc) : nil; }
    if ([k isEqualToString:@"kb3dPress"]) { NSNumber *v = num(@"press"); return v ? @(v.doubleValue * sc) : nil; }
    if ([k isEqualToString:@"kb3dShadow"]) { NSNumber *v = num(@"shadow"); return v ? @(v.doubleValue * 100) : nil; }
    if ([k isEqualToString:@"kb3dConcave"]) {
        id on = b[@"concave"];
        if ([on isKindOfClass:NSNumber.class] && ![on boolValue]) return @0;
        return num(@"concaveAmt");
    }
    if ([k isEqualToString:@"kb3dFont"]) return @4;   // phông theo bàn phím
    if ([k isEqualToString:@"kb3dGloss"]) { id v = b[@"gloss"]; return [v isKindOfClass:NSNumber.class] ? v : nil; }
    return nil;
}
static CGFloat MVKB3DNum(NSString *k, CGFloat def) {
    id v = MVKB3D()[k];
    if (![v isKindOfClass:NSNumber.class]) v = MVKBFromBroad(k);
    return [v isKindOfClass:NSNumber.class] ? [v doubleValue] : def;
}
static BOOL MVKB3DBool(NSString *k, BOOL def) {
    id v = MVKB3D()[k];
    if (![v isKindOfClass:NSNumber.class]) v = MVKBFromBroad(k);
    return [v isKindOfClass:NSNumber.class] ? [v boolValue] : def;
}
static UIColor *MVKBHexStr(id v) {
    if (![v isKindOfClass:NSString.class]) return nil;
    NSString *h = [[v stringByReplacingOccurrencesOfString:@"#" withString:@""] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    unsigned x = 0;
    if (h.length == 6 && [[NSScanner scannerWithString:h] scanHexInt:&x]) return MVKBHex(x, 1);
    return nil;
}
// màu: màu riêng của CopyHTPN (nếu đặt) > màu bàn phím BroadHTPN (nếu bật "theo bàn phím") > mặc định
static UIColor *MVKBBH(NSString *key, unsigned def) {
    NSDictionary *own = @{ @"bgColor": @"kb3dBg", @"faceTop": @"kb3dFaceTop", @"faceBot": @"kb3dFaceBot", @"ringTop": @"kb3dRingTop", @"ringBot": @"kb3dRingBot", @"baseColor": @"kb3dBase" };
    UIColor *c = MVKBHexStr(MVKB3D()[own[key] ?: @""]);
    if (c) return c;
    if (MVKB3DFollow() && (c = MVKBHexStr(MVKBBroadPrefs()[key]))) return c;
    return MVKBHex(def, 1);
}
static UIColor *MVKBDarker(UIColor *c, CGFloat f) {
    CGFloat r, g, b, a;
    if (![c getRed:&r green:&g blue:&b alpha:&a]) return c;
    return [UIColor colorWithRed:r * (1 - f) green:g * (1 - f) blue:b * (1 - f) alpha:a];
}

@interface MVKB3DButton : UIButton
@property (nonatomic) BOOL deco;
@property (nonatomic) CGFloat cornerOverride;   // >= 0: bo góc riêng (pt), < 0: theo cài đặt 3D
@end
@implementation MVKB3DButton {
    CALayer *_shadow;
    CAGradientLayer *_base, *_ring, *_face, *_gloss;
    CAShapeLayer *_inner;
    CALayer *_decoL;
}
#define kDepth MIN(MVKB3DNum(@"kb3dDepth", 3), round(MVKBBtnH() * 0.16))   // thân phím không quá 16% chiều cao nút
// mặc định bo góc theo cài đặt 3D (nút thanh trên giữ nguyên như cũ)
- (instancetype)initWithFrame:(CGRect)f {
    if ((self = [super initWithFrame:f])) _cornerOverride = -1;
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
    if ((self = [super initWithCoder:c])) _cornerOverride = -1;
    return self;
}
#define kRing MVKB3DNum(@"kb3dRing", 2)
#define kPress MIN(MVKB3DNum(@"kb3dPress", 2.5), kDepth)
- (void)_ensure {
    if (_face) return;
    _shadow = [CALayer layer]; _shadow.shadowColor = UIColor.blackColor.CGColor;
    _base = [CAGradientLayer layer]; _base.masksToBounds = YES;
    _ring = [CAGradientLayer layer]; _ring.masksToBounds = YES;
    _ring.borderWidth = 0.6; _ring.borderColor = [UIColor colorWithWhite:1 alpha:0.18].CGColor;
    _face = [CAGradientLayer layer]; _face.masksToBounds = YES;
    _face.borderWidth = 1; _face.borderColor = [UIColor colorWithWhite:0 alpha:0.75].CGColor;
    _face.locations = @[ @0, @0.45, @1 ];
    _inner = [CAShapeLayer layer]; _inner.masksToBounds = YES; _inner.fillRule = kCAFillRuleEvenOdd;
    _inner.fillColor = UIColor.blackColor.CGColor; _inner.shadowColor = UIColor.blackColor.CGColor;
    _gloss = [CAGradientLayer layer];
    _decoL = [CALayer layer];   // mọi lớp vẽ phím gom vào 1 lớp, luôn nằm dưới icon + chữ
    for (CALayer *l in @[ _shadow, _base, _ring, _face, _inner ]) [_decoL addSublayer:l];
    [_face addSublayer:_gloss];   // nằm trong mặt phím: phủ đầy vẫn bo theo mặt phím
    [self.layer insertSublayer:_decoL atIndex:0];
}
- (void)setDeco:(BOOL)d {
    _deco = d;
    if (d) [self _ensure];
    _decoL.hidden = !d;
    [self setNeedsLayout];
}
- (void)setHighlighted:(BOOL)h { [super setHighlighted:h]; if (_deco) [self setNeedsLayout]; }
- (void)layoutSubviews {
    if (_deco) {
        BOOL p = self.highlighted;
        UIEdgeInsets want = UIEdgeInsetsMake(p ? kPress : 0, 6, p ? kDepth - kPress : kDepth, 6);
        if (!UIEdgeInsetsEqualToEdgeInsets(self.contentEdgeInsets, want)) self.contentEdgeInsets = want;
    }
    [super layoutSubviews];
    if (!_deco) return;
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    if (self.layer.sublayers.firstObject != _decoL) [self.layer insertSublayer:_decoL atIndex:0];
    _decoL.frame = self.bounds;
    if (self.imageView) [self bringSubviewToFront:self.imageView];
    if (self.titleLabel) [self bringSubviewToFront:self.titleLabel];
    BOOL p = self.highlighted;
    CGRect b = self.bounds;
    CGRect shape = CGRectMake(0, 0, b.size.width, b.size.height - kDepth);
    CGFloat r = _cornerOverride >= 0 ? MIN(_cornerOverride, shape.size.height / 2)
                                     : shape.size.height / 2 * MVKB3DNum(@"kb3dRound", 100) / 100.0;
    CGFloat conc = MVKB3DNum(@"kb3dConcave", 70) / 100.0, shad = MVKB3DNum(@"kb3dShadow", 90) / 100.0;
    CGRect baseR = CGRectOffset(shape, 0, kDepth);
    _shadow.frame = baseR;
    _shadow.shadowPath = [UIBezierPath bezierPathWithRoundedRect:_shadow.bounds cornerRadius:r].CGPath;
    _shadow.shadowOffset = CGSizeMake(0, p ? 1.5 : 4);
    _shadow.shadowRadius = p ? 2 : 4;
    _shadow.shadowOpacity = shad * (p ? 0.75 : 1);
    UIColor *base = MVKBBH(@"baseColor", 0x2A2A2E);
    _base.frame = baseR; _base.cornerRadius = r; _base.hidden = kDepth <= 0;
    _base.colors = @[ (id)base.CGColor, (id)MVKBDarker(base, 0.12).CGColor ];
    CGRect moved = CGRectOffset(shape, 0, p ? kPress : 0);
    _ring.frame = moved; _ring.cornerRadius = r;
    _ring.colors = @[ (id)MVKBBH(@"ringTop", 0x9A9AA0).CGColor, (id)MVKBBH(@"ringBot", 0x2A2A2D).CGColor ];
    CGRect faceR = CGRectInset(moved, kRing, kRing);
    CGFloat fr = MAX(0, r - kRing);
    UIColor *top = MVKBBH(@"faceTop", 0x3A3A3F), *bot = MVKBBH(@"faceBot", 0x1E1E21);
    _face.frame = faceR; _face.cornerRadius = fr;
    _face.colors = conc > 0.01 ? @[ (id)MVKBDarker(bot, 1 - 0.5 * conc).CGColor, (id)bot.CGColor, (id)top.CGColor ]
                               : @[ (id)top.CGColor, (id)bot.CGColor, (id)bot.CGColor ];
    _face.opacity = p ? 0.9 : 1;
    _inner.frame = faceR; _inner.cornerRadius = fr;
    UIBezierPath *ip = [UIBezierPath bezierPathWithRect:CGRectInset(_inner.bounds, -20, -20)];
    [ip appendPath:[UIBezierPath bezierPathWithRoundedRect:_inner.bounds cornerRadius:fr]];
    _inner.path = ip.CGPath; _inner.shadowPath = ip.CGPath;
    CGFloat k = p ? 0.6 : 1;
    _inner.hidden = conc <= 0.01;
    _inner.shadowOffset = CGSizeMake(0, (1 + 3.5 * conc) * k); _inner.shadowRadius = (1.5 + 3.5 * conc) * k; _inner.shadowOpacity = 0.3 + 0.65 * conc;
    // vệt sáng: bề ngang theo cài đặt (100% = phủ đầy mặt phím), cắt gọn theo viền mặt phím
    CGFloat gw = MAX(0, MIN(MVKB3DNum(@"kb3dGlossWidth", 70), 100)) / 100.0;
    CGFloat gh = MAX(0, MIN(MVKB3DNum(@"kb3dGlossHeight", 34), 100)) / 100.0;
    CGFloat ga = MAX(0, MIN(MVKB3DNum(@"kb3dGlossAlpha", 14), 60)) / 100.0;
    _gloss.frame = CGRectMake(faceR.size.width * (1 - gw) / 2, faceR.size.height * (1 - gh), faceR.size.width * gw, faceR.size.height * gh);
    _gloss.colors = @[ (id)[UIColor colorWithWhite:1 alpha:0].CGColor, (id)[UIColor colorWithWhite:1 alpha:ga].CGColor ];
    _gloss.cornerRadius = gw >= 0.99 ? 0 : MIN(_gloss.bounds.size.width, _gloss.bounds.size.height) / 2;
    _gloss.hidden = !MVKB3DBool(@"kb3dGloss", YES);
    [CATransaction commit];
}
@end

@interface MVKeyBar (Private)
+ (NSArray *)_clipEntries:(NSArray *)items;
+ (void)_clipMerged:(NSDictionary *)e then:(void (^)(MVItem *))then;
+ (MVFolder *)_clipBestFolder:(MVItem *)it;
+ (void)_clipSaveEntry:(NSDictionary *)e to:(MVFolder *)f badge:(UIButton *)badge;
+ (UIMenu *)_clipMenu:(NSDictionary *)e;
+ (void)_layout;
+ (void)_aiChat;
+ (void)_aiDictate;
@end

@interface MVKBWrap : UIView        // thanh của mình + thanh phụ sẵn có của app (nếu có) xếp chồng
@property (nonatomic, weak) UIView *orig;
@end
@implementation MVKBWrap
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window && gBar && gBar.superview != self) { [gBar removeFromSuperview]; [self addSubview:gBar]; gBar.hidden = NO; [self setNeedsLayout]; }
}
- (CGSize)intrinsicContentSize {
    CGFloat oh = 0;
    if (self.orig) { CGSize is = self.orig.intrinsicContentSize; oh = is.height > 0 ? is.height : self.orig.bounds.size.height; }
    return CGSizeMake(UIViewNoIntrinsicMetric, kBarH + oh);
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat W = self.bounds.size.width;
    for (UIView *v in self.subviews) {
        if (v == gBar) v.frame = CGRectMake(0, 0, W, kBarH);
        else v.frame = CGRectMake(0, kBarH, W, MAX(0, self.bounds.size.height - kBarH));
    }
    [MVKeyBar _layout];
}
@end

@interface MVKBHolder : UIView
@end
@implementation MVKBHolder
// Thanh nút chỉ có 1: khung nào đang hiện trên màn hình thì kéo thanh về khung đó
// (sau khi đăng bài, ô bình luận khác hỏi thanh nhưng thanh còn kẹt ở khung cũ -> chỉ thấy khoảng trống)
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window && gBar && gBar.superview != self) { [gBar removeFromSuperview]; [self addSubview:gBar]; gBar.hidden = NO; [self setNeedsLayout]; }
}
- (CGSize)intrinsicContentSize { return CGSizeMake(UIViewNoIntrinsicMetric, kBarH); }
- (void)layoutSubviews { [super layoutSubviews]; gBar.frame = self.bounds; [MVKeyBar _layout]; }
@end

@implementation MVKeyBar

+ (void)setButtonWidth:(int)idx {
    static const CGFloat ps[8] = { 1.0, 0.95, 0.90, 0.85, 0.80, 0.75, 0.70, 0.60 };
    CGFloat p = ps[idx & 7];
    if (p == gWidthPct) return;
    gWidthPct = p;
    dispatch_async(dispatch_get_main_queue(), ^{ [self _layout]; });
}

+ (void)setButtonSize:(int)idx {
    static const CGFloat hs[8] = { 32, 26, 28, 30, 34, 36, 40, 44 };
    CGFloat h = hs[idx & 7];
    if (h == gBtnH) return;
    gBtnH = h;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIFont *f = [UIFont systemFontOfSize:MAX(MVKBRows() >= 3 ? 8 : 10, round(MVKBBtnH() * 0.38)) weight:UIFontWeightSemibold];
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:MAX(MVKBRows() >= 3 ? 8 : 10, round(MVKBBtnH() * 0.38)) weight:UIImageSymbolWeightSemibold];
        NSArray *defs = [self _buttons];
        for (UIButton *b in gBtns) {
            b.titleLabel.font = f;
            [b setImage:[UIImage systemImageNamed:defs[b.tag][1] withConfiguration:cfg] forState:UIControlStateNormal];
        }
        [self _relayoutAccessory];
        [self _layout];
        [self _applyColors];   // áp lại cỡ chữ / icon tuỳ chỉnh
    });
}

+ (void)setColorsBar:(int)bar button:(int)btn border:(int)border text:(int)text {
    gCBar = bar & 7; gCBtn = btn & 7; gCBorder = border & 7; gCText = text & 7;
    dispatch_async(dispatch_get_main_queue(), ^{ [self _applyColors]; });
}

+ (void)setCustomColors:(uint32_t)bar button:(uint32_t)btn border:(uint32_t)border text:(uint32_t)text {
    gXBar = bar; gXBtn = btn; gXBorder = border; gXText = text;
    dispatch_async(dispatch_get_main_queue(), ^{ [self _applyColors]; });
}

+ (UIColor *)_textColor { return gXText ? MVKBHex(gXText & 0xFFFFFF, 1) : MVKBHex(kTextColors[gCText], 1); }
+ (UIColor *)_barColor {
    if (gXBar) return MVKBHex(gXBar & 0xFFFFFF, 0.97);
    return gCBar == 2 ? UIColor.clearColor : MVKBHex(kBarColors[gCBar], 0.97);
}

+ (NSArray<NSNumber *> *)encode3D:(NSDictionary *)d { return MVKB3DEncode(d); }

+ (void)set3DSettings:(NSDictionary *)d {   // SpringBoard
    gKB3DSB = [d copy];
    dispatch_async(dispatch_get_main_queue(), ^{ [self _applyColors]; });
}

+ (void)reload3D {   // trong app: đọc lại file tuỳ chỉnh
    gKB3DAt = 0;
    dispatch_async(dispatch_get_main_queue(), ^{ [self _applyColors]; });
}

+ (void)setStyle:(NSInteger)st {
    if (st == gStyle) return;
    gStyle = st;
    dispatch_async(dispatch_get_main_queue(), ^{ [self _applyColors]; });
}

+ (void)_applyColors {
    if (!gBar) return;
    if (gStyle == 0) {   // giống bàn phím BroadHTPN
        gBar.backgroundColor = gXBar ? MVKBHex(gXBar & 0xFFFFFF, 0.97) : MVKBBH(@"bgColor", 0x141416);
        NSInteger fi = (NSInteger)MVKB3DNum(@"kb3dFont", 0);
        NSString *fname = fi == 1 ? @"Georgia-Bold" : fi == 2 ? @"AvenirNext-Bold" : fi == 3 ? @"Menlo-Bold" : nil;
        if (fi == 4) { id bf = MVKBBroadPrefs()[@"font"]; fname = [bf isKindOfClass:NSString.class] && [bf length] ? bf : @"Georgia"; }
        CGFloat fs = MAX(8, round(MVKBBtnH() * 0.38 * MVKB3DNum(@"kbTextSize", 100) / 100.0));
        CGFloat is = MAX(8, round(MVKBBtnH() * 0.38 * MVKB3DNum(@"kbBarIconSize", 100) / 100.0));
        UIFont *font = fname ? ([UIFont fontWithName:fname size:fs] ?: [UIFont systemFontOfSize:fs weight:UIFontWeightSemibold]) : [UIFont systemFontOfSize:fs weight:UIFontWeightSemibold];
        BOOL icons = MVKB3DBool(@"kb3dIcons", YES);
        NSArray *defs = [self _buttons];
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:is weight:UIImageSymbolWeightSemibold];
        for (UIButton *b in gBtns) {
            b.backgroundColor = UIColor.clearColor;
            b.layer.borderWidth = 0;
            UIColor *bhText = (!gXText && gCText == 0 && MVKB3DFollow()) ? MVKBHexStr(MVKBBroadPrefs()[@"textColor"]) : nil;
            b.tintColor = bhText ?: [self _textColor];
            [b setTitleColor:b.tintColor forState:UIControlStateNormal];
            b.titleLabel.font = font;
            if (b.tag < (NSInteger)defs.count)
                [b setImage:icons ? [UIImage systemImageNamed:defs[b.tag][1] withConfiguration:cfg] : nil forState:UIControlStateNormal];
            if ([b isKindOfClass:MVKB3DButton.class]) { ((MVKB3DButton *)b).deco = YES; [b setNeedsLayout]; }
        }
        return;
    }
    gBar.backgroundColor = [self _barColor];
    for (UIButton *b in gBtns) {
        if ([b isKindOfClass:MVKB3DButton.class]) { ((MVKB3DButton *)b).deco = NO; b.contentEdgeInsets = UIEdgeInsetsZero; }
        [b setTitleColor:nil forState:UIControlStateNormal];
        {   // cỡ chữ / icon cũng áp cho kiểu phẳng
            CGFloat fs2 = MAX(8, round(MVKBBtnH() * 0.38 * MVKB3DNum(@"kbTextSize", 100) / 100.0));
            CGFloat is2 = MAX(8, round(MVKBBtnH() * 0.38 * MVKB3DNum(@"kbBarIconSize", 100) / 100.0));
            b.titleLabel.font = [UIFont systemFontOfSize:fs2 weight:UIFontWeightSemibold];
            NSArray *defs2 = [self _buttons];
            if (b.tag < (NSInteger)defs2.count)
                [b setImage:[UIImage systemImageNamed:defs2[b.tag][1] withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:is2 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
        }
        b.backgroundColor = gXBtn ? MVKBHex(gXBtn & 0xFFFFFF, 1) : (gCBtn == 3 ? UIColor.clearColor : MVKBHex(kBtnColors[gCBtn], 1));
        b.layer.borderWidth = (!gXBorder && gCBorder == 1) ? 0 : 1;
        b.layer.borderColor = (gXBorder ? MVKBHex(gXBorder & 0xFFFFFF, 1) : MVKBHex(kBorderColors[gCBorder], 1)).CGColor;
        b.tintColor = [self _textColor];
    }
}

+ (void)setOpenTab:(void (^)(NSInteger))b { gOpenTab = [b copy]; }
static NSString *gWantFolder;
+ (NSString *)takeOpenFolder { NSString *f = gWantFolder; gWantFolder = nil; return f; }
+ (void (^)(NSInteger))openTab { return gOpenTab; }

+ (void)setHideLandscape:(BOOL)h { gHideLand = h; }
+ (void)setEnabled:(BOOL)on {
    gOn = on;
    if (!on) dispatch_async(dispatch_get_main_queue(), ^{ gWin.hidden = YES; });
}

+ (BOOL)isActive { return NO; }   // gắn vào bàn phím bằng inputAccessoryView: không cần sửa thông báo bàn phím
+ (CGFloat)barHeight { [self _syncClipH]; return kBarH; }
// bàn phím đo chiều cao: quyết định hiện / ẩn hàng tin ngay lúc này để bàn phím cao thêm đúng phần đó (không đè hàng phím)
+ (void)_syncClipH {
    static CFAbsoluteTime last;
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - last < 1.0 || [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;
    last = now;
    gClipH = [self _clipWanted:[MVDockBar recentHistory:14]] ? kClipRowH : 0;
}

+ (NSDictionary *)adjustKeyboardInfo:(NSDictionary *)info {
    if (!MVKBOnNow() || !gStarted || ![info isKindOfClass:NSDictionary.class]) return info;
    NSValue *ev = info[UIKeyboardFrameEndUserInfoKey];
    if (![ev isKindOfClass:NSValue.class] || [info[@"MVKeyBarAdjusted"] boolValue]) return info;
    CGRect scr = UIScreen.mainScreen.bounds;
    NSMutableDictionary *m = [info mutableCopy];
    for (NSString *k in @[UIKeyboardFrameEndUserInfoKey, UIKeyboardFrameBeginUserInfoKey]) {
        NSValue *v = info[k];
        if (![v isKindOfClass:NSValue.class]) continue;
        CGRect r = v.CGRectValue;
        BOOL docked = r.size.height > 120 && r.origin.y < scr.size.height - 40 && CGRectGetMaxY(r) >= scr.size.height - 1;
        if (!docked) continue;
        r.origin.y -= kBarH; r.size.height += kBarH;
        m[k] = [NSValue valueWithCGRect:r];
    }
    m[@"MVKeyBarAdjusted"] = @YES;
    return m;
}

+ (void)start {
    gStarted = YES;
    if ((YES)) return;     // thanh là inputAccessoryView của ô gõ: hệ thống tự gắn liền với bàn phím
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(_kb:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [nc addObserver:self selector:@selector(_kbHide:) name:UIKeyboardWillHideNotification object:nil];
    [nc addObserver:self selector:@selector(_kbHide:) name:UIApplicationWillResignActiveNotification object:nil];
    [nc addObserver:self selector:@selector(_kbHide:) name:UIKeyboardDidHideNotification object:nil];
}

+ (NSArray *)_buttons {
    NSArray *ids = gOrder.count ? gOrder : MVKeyBarDefaultOrder();
    NSMutableArray *o = [NSMutableArray array];
    for (NSString *x in ids) for (NSArray *d in MVKeyBarAllButtons()) if ([d[2] isEqualToString:x]) { [o addObject:d]; break; }
    return o;
}

+ (void)setOrder:(NSArray<NSString *> *)ids {
    NSArray *n = ids.count ? ids : nil;
    if ((n == nil && gOrder == nil) || [n isEqualToArray:gOrder]) return;
    gOrder = [n copy];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!gBar) return;
        for (UIButton *b in gBtns) [b removeFromSuperview];
        [self _makeButtons];
        [self _relayoutAccessory];
        [self _layout];
        [self _applyColors];
    });
}

// Số hàng đổi -> chiều cao thanh đổi: báo bàn phím đo lại thanh phụ
// cài đặt chung của CopyHTPN (⚙︎): SpringBoard đọc thẳng, trong app đọc bản chụp settings.plist (đọc lại sau 2 giây)
static NSMutableDictionary *gKBPrefOverride;
static id MVKBGeneralPref(NSString *key) {
    if (gKBPrefOverride[key]) return gKBPrefOverride[key];
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) {
        CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key, CFSTR("com.htpn.copyhtpn"));
        return v ? CFBridgingRelease(v) : nil;
    }
    static NSDictionary *cache; static CFAbsoluteTime at;
    if (!cache || CFAbsoluteTimeGetCurrent() - at > 2) {
        NSString *p = [MVClientHome() stringByAppendingPathComponent:@"tmp/" kMVClientDirName "/settings.plist"];
        id all = [NSDictionary dictionaryWithContentsOfFile:p][@"allPrefs"];
        NSMutableDictionary *m = [NSMutableDictionary dictionary];
        static int tf;   // app chưa có settings.plist (chưa mở bảng lần nào): lấy công tắc SpringBoard đăng qua notify
        if (!tf) notify_register_check(kMVNotifyKBFlags, &tf);
        uint64_t fv = 0; notify_get_state(tf, &fv);
        NSDictionary *fl = MVKBFlagsDecode(fv);
        if ([all isKindOfClass:NSDictionary.class]) [m addEntriesFromDictionary:all];
        if (fl) [m addEntriesFromDictionary:fl];   // trạng thái notify luôn mới nhất: đè lên bản chụp cũ
        cache = m;
        at = CFAbsoluteTimeGetCurrent();
    }
    return cache[key];
}
+ (NSString *)prefString:(NSString *)key { id v = MVKBGeneralPref(key); return [v isKindOfClass:NSString.class] ? v : nil; }
+ (void)rememberPref:(NSString *)key value:(id)value {
    if (!gKBPrefOverride) gKBPrefOverride = [NSMutableDictionary dictionary];
    if (key && value) gKBPrefOverride[key] = value;
}
+ (void)rebuildButtons { if (!gBar) return; [self _makeButtons]; [self _layout]; [self _applyColors]; }
+ (BOOL)prefBool:(NSString *)key def:(BOOL)def {
    id v = MVKBGeneralPref(key);
    if ([v isKindOfClass:NSNumber.class] || [v isKindOfClass:NSString.class]) return [v boolValue];
    return MVKB3DBool(key, def);
}
+ (NSInteger)prefInt:(NSString *)key def:(NSInteger)def {
    id v = MVKBGeneralPref(key);
    if ([v isKindOfClass:NSNumber.class] || [v isKindOfClass:NSString.class]) return [v integerValue];
    return (NSInteger)MVKB3DNum(key, def);
}
+ (UIView *)barView { return gBar; }

+ (void)_relayoutAccessory {
    UIView *h = gBar.superview;
    if (!h) return;
    if (![h isKindOfClass:MVKBWrap.class] && ![h isKindOfClass:MVKBHolder.class]) {   // nằm trong bàn phím: chỉ báo đo lại
        gInsideSince = CFAbsoluteTimeGetCurrent();
        UIResponder *r = [self _responder];
        if ([r respondsToSelector:@selector(reloadInputViews)]) [r reloadInputViews];
        return;
    }
    CGRect fr = h.frame;
    CGFloat extra = [h isKindOfClass:MVKBWrap.class] ? MAX(0, fr.size.height - gBar.frame.size.height) : 0;
    fr.size.height = kBarH + extra;
    h.frame = fr;
    [h invalidateIntrinsicContentSize];
    [h setNeedsLayout];
    UIResponder *r = [self _responder];
    if ([r respondsToSelector:@selector(reloadInputViews)]) [r reloadInputViews];
}

+ (void)_build {
    if (gBar) return;
    gBar = [[UIView alloc] initWithFrame:CGRectMake(0, 0, UIScreen.mainScreen.bounds.size.width, kBarH)];
    gBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    UIView *root = gBar;
    root.backgroundColor = MVKBHex(0x1c1c1e, 0.97);
    [self _makeButtons];
    [self _layout];
    [self _applyColors];
    dispatch_async(dispatch_get_main_queue(), ^{ [self refreshClips]; });
}

+ (void)_makeButtons {
    UIView *root = gBar;
    gBtns = [NSMutableArray array];
    NSInteger tag = 0;
    UIFont *f = [UIFont systemFontOfSize:MAX(MVKBRows() >= 3 ? 8 : 10, round(MVKBBtnH() * 0.38)) weight:UIFontWeightSemibold];
    for (NSArray *b in [self _buttons]) {
        UIButton *btn = [MVKB3DButton buttonWithType:UIButtonTypeSystem];
        btn.tag = tag++;
        [btn setTitle:[@" " stringByAppendingString:b[0]] forState:UIControlStateNormal];
        [btn setImage:[UIImage systemImageNamed:b[1] withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:MAX(MVKBRows() >= 3 ? 8 : 10, round(MVKBBtnH() * 0.38)) weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
        btn.titleLabel.font = f;
        btn.titleLabel.adjustsFontSizeToFitWidth = YES;
        btn.titleLabel.minimumScaleFactor = 0.6;
        btn.tintColor = MVKBHex(0x7CFC7C, 1);
        btn.backgroundColor = MVKBHex(0x2c2c2e, 1);
        btn.layer.cornerRadius = 8;
        btn.layer.borderWidth = 1;
        btn.layer.borderColor = MVKBHex(0x3a3a3c, 1).CGColor;
        if ([b[2] hasPrefix:@"snip"]) {       // Mẫu / Mẫu 2–4: bấm là hiện bảng câu mẫu 2 khung (không làm mất ô gõ)
            NSString *num = [b[2] substringFromIndex:4];                    // "" / "2" / "3" / "4"
            objc_setAssociatedObject(btn, &kMVSnipKey, [@"keyBarSnippets" stringByAppendingString:num], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [btn addTarget:self action:@selector(_snipTap:) forControlEvents:UIControlEventTouchUpInside];
        } else if ([b[2] isEqualToString:@"ai"] && ![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) {
            // AI: bấm là hiện danh sách mẫu bài, chọn mẫu nào AI viết theo khung đó
            if (@available(iOS 15.0, *)) {
                btn.menu = [UIMenu menuWithTitle:@"✨ Viết lại theo mẫu" children:@[[UIDeferredMenuElement elementWithUncachedProvider:^(void (^done)(NSArray<UIMenuElement *> *)) {
                    NSMutableArray *acts = [NSMutableArray array];
                    [acts addObject:[UIAction actionWithTitle:[NSString stringWithFormat:@"💬 Chat với %@ (tự gõ lệnh)", MVKBAIName()] image:[UIImage systemImageNamed:@"bubble.left.and.bubble.right"] identifier:nil handler:^(id _) { [MVKeyBar _aiChat]; }]];
                    [acts addObject:[UIAction actionWithTitle:@"🎙 Nói ra tin" image:[UIImage systemImageNamed:@"mic"] identifier:nil handler:^(id _) { [MVKeyBar _aiDictate]; }]];
                    [acts addObject:[UIAction actionWithTitle:@"✍️ Giọng viết của bạn (bài mẫu)…" image:[UIImage systemImageNamed:@"signature"] identifier:nil handler:^(id _) { [MVAIChat presentVoiceEditor]; }]];
                    for (NSDictionary *t in [MVKeyBar _aiTemplates]) {
                        NSString *body = t[@"body"];
                        [acts addObject:[UIAction actionWithTitle:t[@"name"] image:[UIImage systemImageNamed:@"sparkles"] identifier:nil handler:^(id _) { [MVKeyBar _aiWith:body]; }]];
                    }
                    done(acts);
                }]]];
                btn.showsMenuAsPrimaryAction = YES;
            } else {
                [btn addTarget:self action:@selector(_tap:) forControlEvents:UIControlEventTouchUpInside];
            }
        } else if ([b[2] isEqualToString:@"fold"]) {       // 📁 thư mục tự chọn: bấm = xem tin, nhấn giữ = đổi thư mục
            NSString *ft = [MVClipList folderButtonTitle];
            [btn setTitle:[@" " stringByAppendingString:[ft substringFromIndex:MIN((NSUInteger)3, ft.length)]] forState:UIControlStateNormal];
            UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_foldLong:)];
            lp.minimumPressDuration = 0.4;
            [btn addGestureRecognizer:lp];                                                                // nhấn giữ = bảng chọn thư mục
            [btn addTarget:self action:@selector(_tap:) forControlEvents:UIControlEventTouchUpInside];   // bấm = xem tin trong thư mục
        } else if ([b[2] isEqualToString:@"case"]) {       // Aa: biến đổi chữ đoạn đang chọn (không chọn = cả ô)
            NSArray *opts = @[@[@"VIẾT HOA", @"textformat.size.larger", @"up"], @[@"viết thường", @"textformat.size.smaller", @"low"],
                              @[@"Viết Hoa Đầu Từ", @"textformat", @"title"], @[@"Viết hoa đầu câu", @"text.cursor", @"sent"],
                              @[@"Gọn khoảng trắng & dòng thừa", @"text.justify.left", @"tidy"], @[@"Xoá hết dòng trống", @"text.append", @"nolines"]];
            NSMutableArray *acts = [NSMutableArray array];
            for (NSArray *o in opts) {
                NSString *mode = o[2];
                [acts addObject:[UIAction actionWithTitle:o[0] image:[UIImage systemImageNamed:o[1]] identifier:nil handler:^(id _) { [MVKeyBar transformText:mode]; }]];
            }
            btn.menu = [UIMenu menuWithTitle:@"Biến đổi đoạn đang chọn (không chọn = cả ô)" children:acts];
            btn.showsMenuAsPrimaryAction = YES;
        } else if ([b[2] isEqualToString:@"clear"]) {      // Xoá: bấm là xoá hết chữ trong ô
            [btn addTarget:self action:@selector(_clearTap:) forControlEvents:UIControlEventTouchUpInside];
        } else {
            [btn addTarget:self action:@selector(_tap:) forControlEvents:UIControlEventTouchUpInside];
            if ([b[2] isEqualToString:@"send"]) MVSendScriptAttach(btn);   // nhấn giữ: bật / tắt script khi gửi
        }
        [root addSubview:btn];
        [gBtns addObject:btn];
    }
}

+ (UIWindowScene *)_scene {
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class] && s.activationState == UISceneActivationStateForegroundActive) return (UIWindowScene *)s;
    return nil;
}

// Khung chứa bàn phím (UIInputSetHostView) trong cửa sổ bàn phím của app
static UIView *MVKBFindHost(UIView *v, Class cls, int depth) {
    if (depth > 6) return nil;
    if ([v isKindOfClass:cls] && v.bounds.size.height > 100 && !v.hidden) return v;
    for (UIView *c in v.subviews) { UIView *h = MVKBFindHost(c, cls, depth + 1); if (h) return h; }
    return nil;
}

+ (UIView *)_host {
    Class cls = NSClassFromString(@"UIInputSetHostView");
    if (!cls) return nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) {
            if (w == gWin) continue;
            UIView *h = MVKBFindHost(w, cls, 0);
            if (h) return h;
        }
    }
    return nil;
}

// Đặt thanh ngay trên đỉnh khung bàn phím: bàn phím trượt lên/xuống thì thanh đi theo đúng nhịp
+ (BOOL)_place {
    UIView *host = [self _host];
    if (!host) return NO;
    if (gBar.superview != host) { [gBar removeFromSuperview]; [host addSubview:gBar]; }
    gWin.hidden = YES;
    gBar.hidden = NO;
    gBar.frame = CGRectMake(0, -kBarH, host.bounds.size.width, kBarH);
    [host bringSubviewToFront:gBar];
    [self _layout];
    return YES;
}

static MVKBHolder *gHolder;

// Bàn phím hệ thống (không phải bàn phím bên thứ ba như Laban, Gboard)
static BOOL MVKBSystemKeyboard(UIResponder *r) {
    id mode = nil;
    @try { mode = r.textInputMode; } @catch (__unused id e) {}
    if (!mode) {
        Class c = NSClassFromString(@"UIKeyboardInputModeController");
        @try { mode = [[c valueForKey:@"sharedInputModeController"] valueForKey:@"currentInputMode"]; } @catch (__unused id e) {}
    }
    @try { if ([[mode valueForKey:@"isExtensionInputMode"] boolValue]) return NO; } @catch (__unused id e) {}
    return YES;
}

+ (BOOL)insideActive { return MVKBOnNow() && gStarted && gInsideNow; }

// Gọi sau khi bàn phím hệ thống tự xếp phím: dời phím xuống, đặt thanh nút vào phần trên cùng
+ (void)placeInsideKeyboard:(UIView *)impl {
    if (![self insideActive]) {
        if (gBar.superview == impl) [gBar removeFromSuperview];
        return;
    }
    CGFloat bh = kBarH, W = impl.bounds.size.width;
    if (impl.bounds.size.height < bh + 100) return;   // chưa đủ cao (chưa nhận chiều cao mới)
    CGFloat base = MVKBBaseHeight();
    if (base > 0 && impl.bounds.size.height < base + bh - 2) {
        // bàn phím chưa cao thêm: không dời phím (tránh che hàng dưới), quay về thanh phụ
        if (CFAbsoluteTimeGetCurrent() - gInsideSince > 1.5 && !gInsideFailed) {
            gInsideFailed = YES; gInsideNow = NO;
            if (gBar.superview == impl) [gBar removeFromSuperview];
            UIResponder *r = [self _responder];
            if ([r respondsToSelector:@selector(reloadInputViews)]) [r reloadInputViews];
        }
        return;
    }
    // chiều cao thật của khối phím (đo lúc chưa bị dời): bàn phím chưa cao thêm đủ cho thanh (vd app Tin nhắn có
    // dải ứng dụng iMessage) thì không dời phím (sẽ che nhau) mà quay về kiểu thanh phụ nằm trên bàn phím
    CGFloat nat = 0;
    for (UIView *v in impl.subviews) {
        if (v == gBar || ![NSStringFromClass(v.class) containsString:@"KeyboardLayout"]) continue;
        if (v.frame.origin.y < 0.5 && v.frame.size.height > 100) objc_setAssociatedObject(v, "mvNatH", @(v.frame.size.height), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        nat = MAX(nat, [objc_getAssociatedObject(v, "mvNatH") doubleValue]);
    }
    if (nat > 0 && impl.bounds.size.height - bh < nat - 2) {
        static CFAbsoluteTime logged;
        if (CFAbsoluteTimeGetCurrent() - logged > 5) {
            logged = CFAbsoluteTimeGetCurrent();
            [MVStore log:@"thanh nút trong bàn phím: thiếu chỗ (bàn phím %.0f, phím %.0f, thanh %.0f) ở %@", impl.bounds.size.height, nat, bh, NSBundle.mainBundle.bundleIdentifier];
        }
        if (CFAbsoluteTimeGetCurrent() - gInsideSince > 0.6 && !gInsideFailed) {
            gInsideFailed = YES; gInsideNow = NO;
            for (UIView *v in impl.subviews) if (v != gBar && [NSStringFromClass(v.class) containsString:@"KeyboardLayout"] && v.frame.origin.y > 0.5) {
                CGRect f = v.frame; f.origin.y = 0; f.size.height = nat; v.frame = f;   // trả phím về chỗ cũ
            }
            if (gBar.superview == impl) [gBar removeFromSuperview];
            UIResponder *r = [self _responder];
            if ([r respondsToSelector:@selector(reloadInputViews)]) [r reloadInputViews];
        }
        return;
    }
    for (UIView *v in impl.subviews) {
        if (v == gBar || ![NSStringFromClass(v.class) containsString:@"KeyboardLayout"]) continue;
        CGRect f = v.frame;
        if (f.origin.y < bh - 0.5) { f.origin.y = bh; f.size.height = impl.bounds.size.height - bh; v.frame = f; }
    }
    [self _build];
    if (gBar.superview != impl) { [gBar removeFromSuperview]; [impl addSubview:gBar]; }
    gBar.hidden = NO; gBar.alpha = 1;
    gBar.frame = CGRectMake(0, 0, W, bh);
    [impl bringSubviewToFront:gBar];
    [self _layout];
    [self _applyColors];
}

// Ô nhập nằm trong màn Hợp Đồng (MVHD…), kể cả hộp thoại do màn đó mở
static BOOL MVKBInHopDong(UIResponder *r) {
    for (UIResponder *x = r; x; x = x.nextResponder) {
        if ([NSStringFromClass(x.class) hasPrefix:@"MVHD"]) return YES;
        if ([x isKindOfClass:UIViewController.class]) {
            for (UIViewController *p = ((UIViewController *)x).presentingViewController; p; p = p.presentingViewController) {
                if ([NSStringFromClass(p.class) hasPrefix:@"MVHD"]) return YES;
                if ([p isKindOfClass:UINavigationController.class] && [NSStringFromClass(((UINavigationController *)p).topViewController.class) hasPrefix:@"MVHD"]) return YES;
            }
        }
    }
    return NO;
}

+ (UIView *)accessoryFor:(UIResponder *)r original:(UIView *)orig {
    if (!MVKBOnNow() || !gStarted) { gInsideNow = NO; return orig; }
    if (orig && ([orig isKindOfClass:MVKBHolder.class] || [orig isKindOfClass:MVKBWrap.class])) {
        if (gBar && gBar.superview != orig) { [gBar removeFromSuperview]; [orig addSubview:gBar]; gBar.hidden = NO; [orig setNeedsLayout]; }
        return orig;
    }
    if ([r respondsToSelector:@selector(isSecureTextEntry)] && [(id)r isSecureTextEntry]) { gInsideNow = NO; return orig; }
    // ô nhập mật mã / số (màn hình khoá, bàn phím số) không có thanh
    if ([r conformsToProtocol:@protocol(UITextInputTraits)] && [r respondsToSelector:@selector(keyboardType)]) {
        UIKeyboardType kt = [(id<UITextInputTraits>)r keyboardType];
        if (kt == UIKeyboardTypeNumberPad || kt == UIKeyboardTypePhonePad || kt == UIKeyboardTypeDecimalPad || kt == UIKeyboardTypeASCIICapableNumberPad) { gInsideNow = NO; return orig; }
    }
    // SpringBoard: chỉ ô Tìm kiếm của màn hình chính (không gắn vào ô mật mã khi mở khoá…)
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) {
        BOOL search = NO;
        for (Class c = object_getClass(r); c && !search; c = class_getSuperclass(c)) {
            NSString *n = NSStringFromClass(c);
            if ([n rangeOfString:@"Search" options:NSCaseInsensitiveSearch].location != NSNotFound
                || [n rangeOfString:@"Spotlight" options:NSCaseInsensitiveSearch].location != NSNotFound
                || [n hasPrefix:@"SPUI"]) search = YES;
        }
        if (!search) search = MVKBInHopDong(r);   // ô nhập trong màn Hợp Đồng mở từ bảng SB
        if (!search) { gInsideNow = NO; return orig; }
    }
    // Gắn trong bàn phím (mặc định) khi là bàn phím hệ thống: app không thấy thanh phụ nào
    BOOL wantInside = !gInsideFailed && MVKB3DNum(@"keyBarMount", 0) == 0 && MVKBSystemKeyboard(r)
                      && ![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"];   // màn hình chính: giữ thanh phụ
    if (wantInside) {
        if (!gInsideNow) {
            gInsideNow = YES; gInsideSince = CFAbsoluteTimeGetCurrent();
            __weak UIResponder *wr = r;
            dispatch_async(dispatch_get_main_queue(), ^{   // bàn phím tính lại chiều cao (cao thêm bằng thanh)
                UIResponder *rr = wr;
                if (rr.isFirstResponder) [rr reloadInputViews];
                Class ki = NSClassFromString(@"UIKeyboardImpl");
                UIView *impl = [ki respondsToSelector:@selector(activeInstance)] ? [ki performSelector:@selector(activeInstance)] : nil;
                [impl setNeedsLayout];
            });
        }
        if ([orig isKindOfClass:MVKBHolder.class]) return nil;
        if ([orig isKindOfClass:MVKBWrap.class]) return ((MVKBWrap *)orig).orig;
        return orig;
    }
    gInsideNow = NO;
    [self _build];
    [self _applyColors];
    CGFloat W = UIScreen.mainScreen.bounds.size.width;
    if (!orig) {
        if (!gHolder) {
            gHolder = [[MVKBHolder alloc] initWithFrame:CGRectMake(0, 0, W, kBarH)];
            gHolder.autoresizingMask = UIViewAutoresizingFlexibleWidth;
            gHolder.backgroundColor = UIColor.clearColor;
        }
        gHolder.frame = CGRectMake(0, 0, W, kBarH);
        if (gBar.superview != gHolder) { [gBar removeFromSuperview]; [gHolder addSubview:gBar]; }
        gBar.hidden = NO;
        gBar.frame = gHolder.bounds;
        [gHolder invalidateIntrinsicContentSize];
        [self _layout];
        return gHolder;
    }
    static const void *kWrapKey = &kWrapKey;
    MVKBWrap *w = objc_getAssociatedObject(orig, kWrapKey);
    if (!w) {
        w = [[MVKBWrap alloc] initWithFrame:CGRectMake(0, 0, W, kBarH + orig.bounds.size.height)];
        w.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        w.orig = orig;
        objc_setAssociatedObject(orig, kWrapKey, w, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (orig.superview != w) { [orig removeFromSuperview]; [w addSubview:orig]; }
    if (gBar.superview != w) { [gBar removeFromSuperview]; [w addSubview:gBar]; }
    gBar.hidden = NO;
    CGFloat oh = orig.intrinsicContentSize.height > 0 ? orig.intrinsicContentSize.height : orig.bounds.size.height;
    w.frame = CGRectMake(0, 0, W, kBarH + oh);
    [w invalidateIntrinsicContentSize];
    [w setNeedsLayout];
    [self _layout];
    return w;
}

+ (BOOL)coverClassOf:(UIResponder *)r base:(Class)base {
    if (!MVKBOnNow() || !gStarted || !r) return NO;
    SEL sel = @selector(inputAccessoryView);
    static NSMutableSet *done;
    if (!done) done = [NSMutableSet set];
    BOOL added = NO;
    // mọi lớp giữa lớp thật và lớp gốc có viết lại inputAccessoryView
    for (Class c = object_getClass(r); c && c != base; c = class_getSuperclass(c)) {
        NSString *name = NSStringFromClass(c);
        if ([done containsObject:name]) continue;
        Method m = class_getInstanceMethod(c, sel);
        Method sm = class_getInstanceMethod(class_getSuperclass(c), sel);
        if (!m || (sm && method_getImplementation(m) == method_getImplementation(sm))) continue;
        Method own = NULL; unsigned n = 0;
        Method *list = class_copyMethodList(c, &n);
        for (unsigned i = 0; i < n; i++) if (method_getName(list[i]) == sel) { own = list[i]; break; }
        free(list);
        if (!own) continue;
        [done addObject:name];
        IMP orig = method_getImplementation(own);
        method_setImplementation(own, imp_implementationWithBlock(^UIView *(id me) {
            UIView *o = ((UIView *(*)(id, SEL))orig)(me, sel);
            return [MVKeyBar accessoryFor:me original:o];
        }));
        added = YES;
    }
    return added;
}

+ (BOOL)containsPoint:(CGPoint)p inView:(UIView *)v {
    return gBar && !gBar.hidden && gBar.superview == v && CGRectContainsPoint(gBar.frame, p);
}

+ (void)_kb:(NSNotification *)n {
    if (!MVKBOnNow()) return;
    CGRect end = [n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect scr = UIScreen.mainScreen.bounds;
    BOOL shown = end.size.height > 120 && end.origin.y < scr.size.height - 40 && CGRectGetMaxY(end) >= scr.size.height - 1;
    if (!shown) { [self _kbHide:n]; return; }
    [self _build];
    // SpringBoard nhận cả thông báo bàn phím của app: chỉ hiện khi ô gõ nằm trong SpringBoard (ô Tìm kiếm)
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"] && ![self _responder]) { [self _kbHide:n]; return; }
    // Cửa sổ riêng nằm DƯỚI cửa sổ bàn phím: thanh trượt ra từ sau mép trên bàn phím, cùng nhịp với bàn phím
    if (!gWin) {
        UIWindowScene *scene = [self _scene];
        gWin = scene ? [[MVKeyBarWindow alloc] initWithWindowScene:scene] : [[MVKeyBarWindow alloc] initWithFrame:CGRectZero];
        BOOL sb = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"];
        gWin.windowLevel = sb ? UIWindowLevelAlert + 10 : UIWindowLevelStatusBar - 1;
        gWin.backgroundColor = UIColor.clearColor;
        gWin.rootViewController = [UIViewController new];
    }
    if (gBar.superview != gWin.rootViewController.view) { [gBar removeFromSuperview]; [gWin.rootViewController.view addSubview:gBar]; }
    gBar.frame = gWin.rootViewController.view.bounds;
    gBar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    gBar.hidden = NO;
    double dur = [n.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    // khung đã được nới cao thêm kBarH (adjustKeyboardInfo): thanh nằm ở phần nới đó
    BOOL adjusted = [n.userInfo[@"MVKeyBarAdjusted"] boolValue];
    CGRect fr = CGRectMake(0, adjusted ? end.origin.y : end.origin.y - kBarH, scr.size.width, kBarH);
    if (gWin.hidden || CGRectIsEmpty(gWin.frame)) {
        gWin.frame = CGRectMake(0, scr.size.height, scr.size.width, kBarH);   // bắt đầu ở mép dưới, sau bàn phím
        gWin.hidden = NO;
    }
    UIViewAnimationOptions curve = (UIViewAnimationOptions)([n.userInfo[UIKeyboardAnimationCurveUserInfoKey] integerValue] << 16);
    [UIView animateWithDuration:MAX(dur, 0.15) delay:0 options:curve | UIViewAnimationOptionBeginFromCurrentState animations:^{ gWin.frame = fr; } completion:nil];
    [self _layout];
}

+ (void)_kbHide:(NSNotification *)n {
    if (!gWin || gWin.hidden) return;
    if (![n.name isEqualToString:UIKeyboardWillHideNotification] && ![n.name isEqualToString:UIKeyboardWillChangeFrameNotification]) { gWin.hidden = YES; return; }
    double dur = [n.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    UIViewAnimationOptions curve = (UIViewAnimationOptions)([n.userInfo[UIKeyboardAnimationCurveUserInfoKey] integerValue] << 16);
    CGRect scr = UIScreen.mainScreen.bounds;
    // trượt xuống sau bàn phím cùng nhịp rồi ẩn
    [UIView animateWithDuration:MAX(dur, 0.15) delay:0 options:curve | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{ gWin.frame = CGRectMake(0, scr.size.height, scr.size.width, kBarH); }
                     completion:^(BOOL f) { if (f) gWin.hidden = YES; }];
}

+ (void)_layout {          // lưới đều: 5 cột, 2 hàng
    CGFloat W = gBar.bounds.size.width > 0 ? gBar.bounds.size.width : UIScreen.mainScreen.bounds.size.width;
    CGFloat pad = 5, gap = MVKBGap(), h = MVKBBtnH();
    NSUInteger cols = (NSUInteger)MVKBCols();
    CGFloat w = floor(((W - 2 * pad) * gWidthPct - (cols - 1) * gap) / cols);
    CGFloat x0 = floor((W - (cols * w + (cols - 1) * gap)) / 2);
    for (NSUInteger i = 0; i < gBtns.count; i++) {
        NSUInteger col = i % cols, row = i / cols;
        gBtns[i].frame = CGRectMake(x0 + col * (w + gap), gClipH + pad + row * (h + gap), w, h);
    }
    [self _layoutClips];
}

#pragma mark - Hàng tin vừa chép

static UIScrollView *gClipRow;
static NSString *gClipSig;
static NSArray *gClipItems;
static NSArray *gClipEntries;
static NSString *MVKBPhoneFmt(NSString *p);

+ (BOOL)_clipWanted:(NSArray *)items {
    if (![self prefBool:@"kbClipRow" def:YES] || !items.count) return NO;
    if ([self prefBool:@"kbClipRecent" def:NO]) {                       // chỉ hiện khi có tin chép trong 10 phút
        MVItem *n = items.firstObject;
        if (!n.date || -[n.date timeIntervalSinceNow] > 600) return NO;
    }
    return YES;
}

// đọc lại Lịch sử; đổi chiều cao (hiện / ẩn hàng) chỉ khi cần — báo bàn phím đo lại
+ (void)refreshClips {
    if (!gBar || [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) return;
    NSArray *items = [MVDockBar recentHistory:14];
    BOOL want = [self _clipWanted:items];
    CGFloat nh = want ? kClipRowH : 0;
    NSMutableString *sig = [NSMutableString string];
    for (MVItem *it in items) [sig appendFormat:@"%@/%lu,", it.uid, (unsigned long)it.imageCount];
    BOOL changedH = nh != gClipH;
    gClipH = nh;
    if (want && (![sig isEqualToString:gClipSig ?: @""] || !gClipRow.subviews.count)) { gClipSig = sig; gClipItems = items; [self _buildClips]; }
    gClipRow.hidden = !want;
    if (changedH) [self _relayoutAccessory];
    [self _layout];
}

+ (void)_buildClips {
    if (!gClipRow) {
        gClipRow = [[UIScrollView alloc] init];
        gClipRow.showsHorizontalScrollIndicator = NO;
        gClipRow.alwaysBounceHorizontal = YES;
        gClipRow.clipsToBounds = NO;
        [gBar addSubview:gClipRow];
        [[NSNotificationCenter defaultCenter] addObserverForName:UIPasteboardChangedNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
#if __has_include(<roothide.h>)
            // roothide: bộ nhớ tạm có thể đổi liên tục khi gõ → chỉ làm mới sau lần đổi cuối (không làm mới mỗi phím)
            static NSUInteger gen = 0;
            NSUInteger my = ++gen;
            for (NSNumber *d in @[ @1.2, @3.0 ])
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(d.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (my == gen) [MVKeyBar refreshClips]; });
#else
            for (NSNumber *d in @[ @1.2, @3.0 ])   // SpringBoard ghi Lịch sử + ảnh chụp dữ liệu xong mới đọc được
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(d.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [MVKeyBar refreshClips]; });
#endif
        }];
        [[NSNotificationCenter defaultCenter] addObserverForName:UIKeyboardWillShowNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) { [MVKeyBar refreshClips]; }];
        [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [MVKeyBar refreshClips]; });
        }];
    }
    for (UIView *v in gClipRow.subviews.copy) [v removeFromSuperview];
    gClipEntries = [self _clipEntries:gClipItems];
    CGFloat x = 6, ch = kClipRowH - 8, th = ch - 7;
    NSUInteger i = 0;
    for (NSDictionary *e in gClipEntries) {
        NSString *k = e[@"k"];
        MVItem *it = e[@"it"];
        NSArray *ims = e[@"ims"];
        UIButton *c = [UIButton buttonWithType:UIButtonTypeCustom];
        c.tag = (NSInteger)i;
        CAGradientLayer *bg = [CAGradientLayer layer];
        bg.colors = @[(id)MVKBHex(0x29292c, 1).CGColor, (id)MVKBHex(0x17171a, 1).CGColor];
        bg.cornerRadius = 8; bg.borderWidth = 1; bg.borderColor = MVKBHex(0x3b3b40, 1).CGColor;
        [c.layer insertSublayer:bg atIndex:0];
        c.layer.cornerRadius = 8;
        c.layer.shadowColor = UIColor.blackColor.CGColor;
        c.layer.shadowOpacity = 1; c.layer.shadowRadius = 0; c.layer.shadowOffset = CGSizeMake(0, 2);

        // icon / ảnh nhỏ
        UIView *icon;
        MVItem *imgSrc = it.imageCount ? it : ims.firstObject;
        if (imgSrc && ![k isEqualToString:@"phone"]) {
            UIImageView *iv = [[UIImageView alloc] init];
            iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; iv.layer.cornerRadius = 5;
            iv.backgroundColor = MVKBHex(0x2c3440, 1);
            MVItem *ii = imgSrc;
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                UIImage *im = ii.image;
                if (im) dispatch_async(dispatch_get_main_queue(), ^{ iv.image = im; });
            });
            icon = iv;
        } else {
            UILabel *aa = [[UILabel alloc] init];
            BOOL can = [k isEqualToString:@"can"], ph = [k isEqualToString:@"phone"];
            aa.text = ph ? @"📞" : can ? @"🏠" : it.type == MVItemTypeURL ? @"🔗" : @"Aa";
            aa.font = [UIFont systemFontOfSize:(ph || can) ? 12 : 10.5 weight:UIFontWeightBold];
            aa.textAlignment = NSTextAlignmentCenter;
            aa.textColor = MVKBHex(0x7CF2B0, 1);
            aa.backgroundColor = ph ? MVKBHex(0x17382b, 1) : can ? MVKBHex(0x1f2d26, 1) : [UIColor clearColor];
            aa.layer.cornerRadius = 5; aa.clipsToBounds = YES;
            icon = aa;
        }
        icon.frame = CGRectMake(3, (ch - th) / 2, th, th);
        icon.userInteractionEnabled = NO;
        [c addSubview:icon];

        // chữ: tên · giá (xanh) · m²/PN/số ảnh (xám)
        __block CGFloat tx = 3 + th + 6;
        void (^addLabel)(NSString *, UIFont *, UIColor *, CGFloat) = ^(NSString *t, UIFont *f, UIColor *col, CGFloat maxW) {
            if (!t.length) return;
            UILabel *l = [[UILabel alloc] init];
            l.text = t; l.font = f; l.textColor = col; l.userInteractionEnabled = NO;
            l.lineBreakMode = NSLineBreakByTruncatingTail;
            CGFloat w = MIN(ceil([t sizeWithAttributes:@{NSFontAttributeName: f}].width), maxW);
            l.frame = CGRectMake(tx, 0, w, ch);
            [c addSubview:l];
            tx += w + 5;
        };
        UIFont *fT = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
        UIFont *fP = [UIFont systemFontOfSize:11 weight:UIFontWeightBold];
        UIFont *fM = [UIFont systemFontOfSize:10 weight:UIFontWeightRegular];
        UIColor *green = MVKBHex(0x7CF2B0, 1), *grey = MVKBHex(0x8e8e93, 1), *white = MVKBHex(0xe8e8ea, 1);
        if ([k isEqualToString:@"phone"]) {
            NSArray *ph = e[@"ph"];
            addLabel(MVKBPhoneFmt(ph.firstObject), fT, green, 130);
            if (ph.count > 1) addLabel([NSString stringWithFormat:@"+%lu số", (unsigned long)ph.count - 1], fM, grey, 60);
        } else if ([k isEqualToString:@"can"]) {
            addLabel(e[@"title"], fT, white, 118);
            addLabel(e[@"price"], fP, green, 60);
            addLabel(e[@"meta"], fM, grey, 90);
        } else {
            NSString *t = e[@"title"];
            addLabel(t, [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium], white, 140);
            addLabel(e[@"meta"], fM, grey, 60);
        }
        // nhãn Lưu (chưa lưu) — chạm để lưu vào thư mục gợi ý
        if ([k isEqualToString:@"can"]) {
            UIButton *sv = [UIButton buttonWithType:UIButtonTypeCustom];
            sv.tag = (NSInteger)i;
            [sv setTitle:@"Lưu" forState:UIControlStateNormal];
            sv.titleLabel.font = [UIFont systemFontOfSize:9.5 weight:UIFontWeightHeavy];
            [sv setTitleColor:MVKBHex(0x1c1c1e, 1) forState:UIControlStateNormal];
            sv.backgroundColor = MVKBHex(0xEF9F27, 1);
            sv.layer.cornerRadius = 4;
            sv.frame = CGRectMake(tx, (ch - 16) / 2, 28, 16);
            [sv addTarget:self action:@selector(_clipSave:) forControlEvents:UIControlEventTouchUpInside];
            [c addSubview:sv];
            tx += 28 + 4;
        }
        CGFloat cw = tx + 3;
        c.frame = CGRectMake(x, 3, cw, ch);
        bg.frame = c.bounds;
        [c addTarget:self action:@selector(_clipTap:) forControlEvents:UIControlEventTouchUpInside];
        [c addTarget:self action:@selector(_clipDown:) forControlEvents:UIControlEventTouchDown];
        [c addTarget:self action:@selector(_clipUp:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
        c.menu = [self _clipMenu:e];          // nhấn giữ: tuỳ chọn
        c.showsMenuAsPrimaryAction = NO;
        [gClipRow addSubview:c];
        x += cw + 6;
        i++;
    }
    gClipRow.contentSize = CGSizeMake(x + 2, kClipRowH);
    gClipRow.contentOffset = CGPointZero;
}

static NSString *MVKBPhoneFmt(NSString *p) {
    if (p.length == 10) return [NSString stringWithFormat:@"%@ %@ %@", [p substringToIndex:4], [p substringWithRange:NSMakeRange(4, 3)], [p substringFromIndex:7]];
    return p ?: @"";
}

// đọc giá / m² / số PN trong tin chữ: có giá → là tin căn
static NSDictionary *MVKBListingInfo(NSString *t) {
    if (!t.length) return nil;
    static NSRegularExpression *rP, *rA, *rN;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        rP = [NSRegularExpression regularExpressionWithPattern:@"(?<![\\d.,])(\\d{1,3})(?:[.,](\\d))?\\s*(tr(?:iệu|ieu)?|tr)(\\d{1,3})?(?![a-zà-ỹ])" options:NSRegularExpressionCaseInsensitive error:nil];
        rA = [NSRegularExpression regularExpressionWithPattern:@"(\\d{2,4})(?:[.,]\\d)?\\s*(?:m2|m²|m\\b)" options:NSRegularExpressionCaseInsensitive error:nil];
        rN = [NSRegularExpression regularExpressionWithPattern:@"(\\d)\\s*(?:pn|p\\.n|phòng ngủ|ngủ|n\\b)" options:NSRegularExpressionCaseInsensitive error:nil];
    });
    NSRange all = NSMakeRange(0, t.length);
    NSTextCheckingResult *mp = [rP firstMatchInString:t options:0 range:all];
    if (!mp) return nil;
    NSString *a = [t substringWithRange:[mp rangeAtIndex:1]];
    NSString *dec = [mp rangeAtIndex:2].location != NSNotFound ? [t substringWithRange:[mp rangeAtIndex:2]] : ([mp rangeAtIndex:4].location != NSNotFound ? [t substringWithRange:[mp rangeAtIndex:4]] : nil);
    if (dec.length > 1 && [dec hasSuffix:@"0"]) dec = [dec substringToIndex:1];
    NSString *price = dec.length ? [NSString stringWithFormat:@"%@tr%@", a, dec] : [a stringByAppendingString:@"tr"];
    NSMutableArray *meta = [NSMutableArray array];
    NSTextCheckingResult *ma = [rA firstMatchInString:t options:0 range:all];
    if (ma) [meta addObject:[[t substringWithRange:[ma rangeAtIndex:1]] stringByAppendingString:@"m²"]];
    NSTextCheckingResult *mn = [rN firstMatchInString:t options:0 range:all];
    if (mn) [meta addObject:[[t substringWithRange:[mn rangeAtIndex:1]] stringByAppendingString:@"PN"]];
    return @{ @"price": price, @"meta": [meta componentsJoinedByString:@" · "] };
}

static NSString *MVKBTitle(MVItem *it) {
    NSString *h = it.title.length ? it.title : nil;
    if (!h) for (NSString *ln in [it.text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
        NSString *x = [ln stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (x.length) { h = x; break; }
    }
    if (h.length > 40) h = [h substringToIndex:40];
    return h ?: @"";
}

// gom Lịch sử thành ô: chữ + các ảnh chép ngay sau (≤ 3 phút) thành 1 ô căn; tách SĐT thành ô riêng
+ (NSArray *)_clipEntries:(NSArray *)items {
    NSMutableArray *out = [NSMutableArray array];
    NSMutableSet *used = [NSMutableSet set], *phonesSeen = [NSMutableSet set];
    NSUInteger phoneChips = 0;
    for (NSUInteger i = 0; i < items.count; i++) {
        MVItem *it = items[i];
        if ([used containsObject:it.uid]) continue;
        if (it.type == MVItemTypeImage) {
            // ảnh: nếu ngay sau (cũ hơn) là tin chữ chép trước ≤ 3 phút → để tin chữ đó gom
            NSUInteger j = i;
            while (j < items.count && ((MVItem *)items[j]).type == MVItemTypeImage) j++;
            MVItem *t = j < items.count ? items[j] : nil;
            if (t && !t.isBundle && t.text.length && it.date && t.date && [it.date timeIntervalSinceDate:t.date] <= 180 && [it.date timeIntervalSinceDate:t.date] >= 0) continue;
            [used addObject:it.uid];
            [out addObject:@{ @"k": @"img", @"it": it, @"ims": @[], @"title": [NSString stringWithFormat:@"%lu ảnh", (unsigned long)it.imageCount], @"meta": @"" }];
            continue;
        }
        [used addObject:it.uid];
        NSMutableArray *ims = [NSMutableArray array];
        if (!it.isBundle && it.text.length) {
            for (NSInteger j = (NSInteger)i - 1; j >= 0; j--) {          // các ảnh mới hơn ngay phía trước
                MVItem *x = items[(NSUInteger)j];
                if (x.type != MVItemTypeImage) break;
                if (!x.date || !it.date || [x.date timeIntervalSinceDate:it.date] > 180) continue;
                [ims insertObject:x atIndex:0];
            }
            for (MVItem *x in ims) [used addObject:x.uid];
            // thứ tự chép: cũ → mới
            [ims sortUsingComparator:^NSComparisonResult(MVItem *p, MVItem *q) { return [p.date compare:q.date]; }];
        }
        NSUInteger nImg = it.imageCount;
        for (MVItem *x in ims) nImg += MAX((NSUInteger)1, x.imageCount);
        NSDictionary *li = it.type == MVItemTypeURL ? nil : MVKBListingInfo(it.text);
        NSString *imgMeta = nImg ? [NSString stringWithFormat:@"%lu ảnh", (unsigned long)nImg] : @"";
        if (li) {
            NSString *meta = li[@"meta"];
            if (imgMeta.length) meta = meta.length ? [NSString stringWithFormat:@"%@ · %@", meta, imgMeta] : imgMeta;
            [out addObject:@{ @"k": @"can", @"it": it, @"ims": ims, @"title": MVKBTitle(it), @"price": li[@"price"], @"meta": meta ?: @"" }];
        } else {
            [out addObject:@{ @"k": @"text", @"it": it, @"ims": ims, @"title": MVKBTitle(it), @"meta": imgMeta }];
        }
        if (phoneChips < 2 && it.text.length && it.type != MVItemTypeURL) {
            NSMutableArray *ph = [NSMutableArray array];
            for (NSString *p in [MVStore phoneNumbersInText:it.text]) if (![phonesSeen containsObject:p]) { [ph addObject:p]; [phonesSeen addObject:p]; }
            if (ph.count) { [out addObject:@{ @"k": @"phone", @"it": it, @"ims": @[], @"ph": ph }]; phoneChips++; }
        }
    }
    return out;
}

// gộp ảnh vào tin chữ (nếu có) rồi làm tiếp
+ (void)_clipMerged:(NSDictionary *)e then:(void (^)(MVItem *))then {
    MVItem *it = e[@"it"];
    NSArray *ims = e[@"ims"];
    if (!ims.count) { then(it); return; }
    MVStore *st = [MVStore shared];
    for (MVItem *x in ims) [st attachImagesOf:x toItem:it];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ then(it); });
}

+ (MVFolder *)_clipBestFolder:(MVItem *)it {
    for (NSDictionary *g in [MVAutoSort suggestionsFor:it limit:1]) if ([g[@"folder"] isKindOfClass:MVFolder.class]) return g[@"folder"];
    return [[MVStore shared] suggestedFolderForItem:it];
}

+ (void)_clipSaveEntry:(NSDictionary *)e to:(MVFolder *)f badge:(UIButton *)badge {
    [self _clipMerged:e then:^(MVItem *it) {
        [MVAutoSort moveItem:it toFolder:f];
        [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
        [MVToast showMessage:[@"💾 Đã lưu vào 📁 " stringByAppendingString:f.name]];
        if (badge) {
            [badge setTitle:@"✓" forState:UIControlStateNormal];
            [badge setTitleColor:MVKBHex(0x7CF2B0, 1) forState:UIControlStateNormal];
            badge.backgroundColor = MVKBHex(0x1D9E75, 0.2);
            badge.userInteractionEnabled = NO;
        }
    }];
}

+ (void)_clipSave:(UIButton *)b {
    if (b.tag < 0 || b.tag >= (NSInteger)gClipEntries.count) return;
    NSDictionary *e = gClipEntries[b.tag];
    MVFolder *f = [self _clipBestFolder:e[@"it"]];
    if (f) { [self _clipSaveEntry:e to:f badge:b]; return; }
    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeWarning];
    [MVToast showMessage:@"Chưa đoán được thư mục — nhấn giữ ô → Lưu vào thư mục"];
}

+ (UIMenu *)_clipMenu:(NSDictionary *)e {
    NSString *k = e[@"k"];
    MVItem *it = e[@"it"];
    NSArray *ims = e[@"ims"];
    MVStore *st = [MVDockBar clientStore];
    if ([k isEqualToString:@"phone"]) {
        NSArray *ph = e[@"ph"];
        NSString *p = ph.firstObject;
        NSMutableArray *acts = [NSMutableArray array];
        [acts addObject:[UIAction actionWithTitle:@"Dán số" image:[UIImage systemImageNamed:@"doc.on.clipboard"] identifier:nil handler:^(id _) { [MVKeyBar insertText:p]; }]];
        [acts addObject:[UIAction actionWithTitle:[@"Gọi " stringByAppendingString:MVKBPhoneFmt(p)] image:[UIImage systemImageNamed:@"phone.fill"] identifier:nil handler:^(id _) { [MVPhonePicker dial:p]; }]];
        [acts addObject:[UIAction actionWithTitle:@"Mở Zalo" image:[UIImage systemImageNamed:@"message.fill"] identifier:nil handler:^(id _) {
            [UIApplication.sharedApplication openURL:[NSURL URLWithString:[@"https://zalo.me/" stringByAppendingString:p]] options:@{} completionHandler:nil]; }]];
        if (ph.count > 1) {
            for (NSString *q in [ph subarrayWithRange:NSMakeRange(1, ph.count - 1)])
                [acts addObject:[UIAction actionWithTitle:[@"Dán số " stringByAppendingString:MVKBPhoneFmt(q)] image:nil identifier:nil handler:^(id _) { [MVKeyBar insertText:q]; }]];
            [acts addObject:[UIAction actionWithTitle:[NSString stringWithFormat:@"Dán cả %lu số", (unsigned long)ph.count] image:nil identifier:nil handler:^(id _) { [MVKeyBar insertText:[ph componentsJoinedByString:@" - "]]; }]];
        }
        return [UIMenu menuWithTitle:[NSString stringWithFormat:@"📞 %@", MVKBPhoneFmt(p)] children:acts];
    }
    UIMenu *base = [MVDockBar clipMenuForItem:it];
    if (!ims.count && ![k isEqualToString:@"can"]) return base;
    NSMutableArray *top = [NSMutableArray array];
    if (ims.count) {
        NSUInteger n = 0; for (MVItem *x in ims) n += MAX((NSUInteger)1, x.imageCount);
        [top addObject:[UIAction actionWithTitle:[NSString stringWithFormat:@"Dán chữ + %lu ảnh", (unsigned long)n] image:[UIImage systemImageNamed:@"square.stack"] identifier:nil handler:^(id _) { [MVKeyBar _clipMerged:e then:^(MVItem *m) { [MVDockBar pasteItem:m]; }]; }]];
        [top addObject:[UIAction actionWithTitle:@"Chỉ dán chữ" image:[UIImage systemImageNamed:@"textformat"] identifier:nil handler:^(id _) { [MVDockBar pasteItem:it]; }]];
        [top addObject:[UIAction actionWithTitle:@"Chỉ dán ảnh" image:[UIImage systemImageNamed:@"photo"] identifier:nil handler:^(id _) { [MVDockBar pasteItem:ims.lastObject]; }]];
    }
    if ([k isEqualToString:@"can"] && st) {
        MVFolder *best = [self _clipBestFolder:it];
        if (best) [top addObject:[UIAction actionWithTitle:[@"💾 Lưu vào 📁 " stringByAppendingString:best.name] image:nil identifier:nil handler:^(id _) { [MVKeyBar _clipSaveEntry:e to:best badge:nil]; }]];
        NSMutableArray *tree = [NSMutableArray array];
        for (MVFolder *g in [st childrenOfFolder:nil]) {
            NSArray *kids = [st childrenOfFolder:g];
            if (!kids.count) { [tree addObject:[UIAction actionWithTitle:g.name image:[UIImage systemImageNamed:@"folder"] identifier:nil handler:^(id _) { [MVKeyBar _clipSaveEntry:e to:g badge:nil]; }]]; continue; }
            NSMutableArray *sub = [NSMutableArray array];
            for (MVFolder *c in kids) [sub addObject:[UIAction actionWithTitle:c.name image:[UIImage systemImageNamed:@"folder"] identifier:nil handler:^(id _) { [MVKeyBar _clipSaveEntry:e to:c badge:nil]; }]];
            [tree addObject:[UIMenu menuWithTitle:g.name image:[UIImage systemImageNamed:@"folder"] identifier:nil options:0 children:sub]];
        }
        if (tree.count) [top addObject:[UIMenu menuWithTitle:@"Lưu vào thư mục…" image:[UIImage systemImageNamed:@"folder.badge.plus"] identifier:nil options:0 children:tree]];
    }
    NSMutableArray *kids = [NSMutableArray arrayWithObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:top]];
    if (base) [kids addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:base.children]];
    return [UIMenu menuWithTitle:base.title ?: @"" children:kids];
}

+ (void)_clipDown:(UIButton *)b { [UIView animateWithDuration:0.08 animations:^{ b.transform = CGAffineTransformMakeTranslation(0, 1.5); }]; }
+ (void)_clipUp:(UIButton *)b { [UIView animateWithDuration:0.12 animations:^{ b.transform = CGAffineTransformIdentity; }]; }

+ (void)_clipTap:(UIButton *)b {
    if (b.tag < 0 || b.tag >= (NSInteger)gClipEntries.count) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    NSDictionary *e = gClipEntries[b.tag];
    if ([e[@"k"] isEqualToString:@"phone"]) { [MVKeyBar insertText:[e[@"ph"] firstObject]]; return; }
    [self _clipMerged:e then:^(MVItem *it) { [MVDockBar pasteItem:it]; }];
}

+ (void)_layoutClips {
    if (!gClipRow) return;
    CGFloat W = gBar.bounds.size.width > 0 ? gBar.bounds.size.width : UIScreen.mainScreen.bounds.size.width;
    gClipRow.frame = CGRectMake(0, 0, W, kClipRowH);
    gClipRow.hidden = gClipH <= 0;
}

+ (void)_clearTap:(UIButton *)b {   // bấm là xoá hết chữ trong ô
    gLastBtn = b;
    UIResponder *r = [self _responder];
    if (![r conformsToProtocol:@protocol(UITextInput)]) return;
    id<UITextInput> ti = (id<UITextInput>)r;
    UITextRange *all = [ti textRangeFromPosition:ti.beginningOfDocument toPosition:ti.endOfDocument];
    if (all) [ti replaceRange:all withText:@""];
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
}

+ (void)_clearHold:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    UIResponder *r = [self _responder];
    if (![r conformsToProtocol:@protocol(UITextInput)]) return;
    id<UITextInput> ti = (id<UITextInput>)r;
    UITextRange *all = [ti textRangeFromPosition:ti.beginningOfDocument toPosition:ti.endOfDocument];
    if (all) [ti replaceRange:all withText:@""];
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
}

+ (UIResponder *)_responder {
    UITextView *ev = [MVSnipPopup editingView];   // đang thêm / sửa câu mẫu: chữ và nút Dán vào ô đó
    if (ev) return ev;
    gResp = nil;
    [[UIApplication sharedApplication] sendAction:@selector(mvkb_capture:) to:nil from:nil forEvent:nil];
    return gResp;
}

// ---- Biến đổi chữ ----
static NSString *MVTCWords(NSString *s, BOOL titleCase) {
    NSLocale *vi = [NSLocale localeWithLocaleIdentifier:@"vi_VN"];
    NSMutableString *o = [s mutableCopy];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:titleCase ? @"\\S+" : @"(^|[.!?…]\\s+|\\n\\s*)(\\S+)" options:0 error:nil];
    for (NSTextCheckingResult *m in [[re matchesInString:s options:0 range:NSMakeRange(0, s.length)] reverseObjectEnumerator]) {
        NSRange r = titleCase ? m.range : [m rangeAtIndex:2];
        NSString *w = [s substringWithRange:r];
        if ([w rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet].location != NSNotFound) continue;   // 2PN, 5tr…: giữ nguyên
        if (titleCase && ([w hasPrefix:@"http"] || [w containsString:@"@"] || [w hasPrefix:@"#"])) continue;
        NSRange f = [w rangeOfComposedCharacterSequenceAtIndex:0];
        NSString *first = [[w substringWithRange:f] uppercaseStringWithLocale:vi];
        NSString *rest = [w substringFromIndex:NSMaxRange(f)];
        if (titleCase) rest = [rest lowercaseStringWithLocale:vi];
        [o replaceCharactersInRange:r withString:[first stringByAppendingString:rest]];
    }
    return o;
}
static NSString *MVTCTidy(NSString *s, BOOL dropBlank) {
    NSMutableArray *lines = [NSMutableArray array];
    NSRegularExpression *sp = [NSRegularExpression regularExpressionWithPattern:@"[ \\t\\u00A0\\u2009\\u200B]+" options:0 error:nil];
    s = [s stringByReplacingOccurrencesOfString:@"\r\n" withString:@"\n"];
    for (NSString *ln in [s componentsSeparatedByString:@"\n"]) {
        NSString *t = [sp stringByReplacingMatchesInString:ln options:0 range:NSMakeRange(0, ln.length) withTemplate:@" "];
        t = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (!t.length && (dropBlank || !lines.count || ![lines.lastObject length])) continue;   // bỏ dòng trống đầu / liền nhau
        [lines addObject:t];
    }
    while (lines.count && ![lines.lastObject length]) [lines removeLastObject];
    return [lines componentsJoinedByString:@"\n"];
}
+ (void)transformText:(NSString *)mode {
    UIResponder *r = [self _responder];
    if (![r conformsToProtocol:@protocol(UITextInput)]) { [self _flash:@"Chưa có ô đang gõ"]; return; }
    id<UITextInput> ti = (id<UITextInput>)r;
    UITextRange *sel = ti.selectedTextRange;
    BOOL whole = !sel || sel.isEmpty;
    UITextRange *rg = whole ? [ti textRangeFromPosition:ti.beginningOfDocument toPosition:ti.endOfDocument] : sel;
    NSString *s = rg ? [ti textInRange:rg] : nil;
    if (!s.length) { [self _flash:@"Ô đang trống"]; return; }
    NSLocale *vi = [NSLocale localeWithLocaleIdentifier:@"vi_VN"];
    NSString *out = s;
    if ([mode isEqualToString:@"up"]) out = [s uppercaseStringWithLocale:vi];
    else if ([mode isEqualToString:@"low"]) out = [s lowercaseStringWithLocale:vi];
    else if ([mode isEqualToString:@"title"]) out = MVTCWords(s, YES);
    else if ([mode isEqualToString:@"sent"]) out = MVTCWords([s lowercaseStringWithLocale:vi], NO);
    else if ([mode isEqualToString:@"tidy"]) out = MVTCTidy(s, NO);
    else if ([mode isEqualToString:@"nolines"]) out = MVTCTidy(s, YES);
    if ([out isEqualToString:s]) { [self _flash:@"Không có gì để đổi"]; return; }
    NSInteger start = [ti offsetFromPosition:ti.beginningOfDocument toPosition:rg.start];
    [ti replaceRange:rg withText:out];
    UITextPosition *a = [ti positionFromPosition:ti.beginningOfDocument offset:start];
    UITextPosition *b = a ? [ti positionFromPosition:a offset:(NSInteger)out.length] : nil;
    if (a && b && !whole) ti.selectedTextRange = [ti textRangeFromPosition:a toPosition:b];   // vẫn chọn đoạn vừa đổi
    [[UIImpactFeedbackGenerator new] impactOccurred];
    [self _flash:whole ? @"Đã đổi cả ô" : @"Đã đổi đoạn đang chọn"];
}

// thông báo nhỏ nổi ngay phía trên nút vừa bấm (không có nút thì giữa mép trên thanh)
+ (void)_flash:(NSString *)msg {
    UIView *bar = gBar;
    if (!bar || !msg.length) return;
    UIView *host = bar.window ?: bar;
    [gFlashLabel removeFromSuperview];
    UILabel *l = [UILabel new];
    l.text = msg; l.numberOfLines = 2; l.textAlignment = NSTextAlignmentCenter;
    l.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    l.textColor = UIColor.whiteColor;
    l.backgroundColor = MVKBHex(0x1c1c1e, 0.96);
    l.layer.cornerRadius = 12; l.layer.borderWidth = 1; l.layer.borderColor = MVKBHex(0x7CF2B0, 0.8).CGColor; l.clipsToBounds = YES;
    CGFloat maxW = MIN(host.bounds.size.width - 16, 320);
    CGSize sz = [l sizeThatFits:CGSizeMake(maxW - 24, 60)];
    CGFloat w = MIN(maxW, ceil(sz.width) + 24), h = ceil(sz.height) + 14;
    UIButton *b = gLastBtn;
    CGRect ref = (b && b.window == bar.window && !b.hidden) ? [b convertRect:b.bounds toView:host] : [bar convertRect:CGRectMake(0, 0, bar.bounds.size.width, 1) toView:host];
    CGFloat x = MAX(8, MIN(CGRectGetMidX(ref) - w / 2, host.bounds.size.width - w - 8));
    CGFloat y = CGRectGetMinY(ref) - h - 6;
    if (y < 8) y = CGRectGetMaxY(ref) + 6;
    l.frame = CGRectMake(x, y, w, h);
    l.alpha = 0;
    [host addSubview:l];
    gFlashLabel = l;
    [UIView animateWithDuration:0.15 animations:^{ l.alpha = 1; }];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [UIView animateWithDuration:0.2 animations:^{ l.alpha = 0; } completion:^(BOOL d) { [l removeFromSuperview]; }];
    });
}

+ (NSString *)_scriptLike:(NSArray<NSString *> *)keys {
    NSArray *all = [MVScriptRunner availableScripts];
    for (int pass = 0; pass < 2; pass++)                               // lượt 1: đúng từ (cc, "chung cu"…); lượt 2: chứa chữ
        for (NSString *k in keys) for (NSString *s in all) {
            NSString *f = [[s.lowercaseString stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:nil] stringByReplacingOccurrencesOfString:@"đ" withString:@"d"];
            NSString *base = f.stringByDeletingPathExtension;
            NSString *pad = [NSString stringWithFormat:@" %@ ", [[base componentsSeparatedByCharactersInSet:NSCharacterSet.alphanumericCharacterSet.invertedSet] componentsJoinedByString:@" "]];
            if (pass == 0 ? [pad containsString:[NSString stringWithFormat:@" %@ ", k]] : [base containsString:k]) return s;
        }
    return nil;
}

+ (NSString *)buttonScriptName:(BOOL)cc {
    [MVAppHost prepareScripts];
    return [MVScriptRunner buttonScript:cc] ?:
           (cc ? [self _scriptLike:@[@"cc", @"chung cu", @"chungcu", @"apartment"]]
               : [self _scriptLike:@[@"nc", @"nguyen can", @"nguyencan", @"rental"]]);
}

+ (void)_foldLong:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    UIButton *b = (UIButton *)g.view;
    [b cancelTrackingWithEvent:nil];   // không tính thành 1 lần bấm khi nhả tay
    [MVClipList dismiss];
    [MVClipList showFolderPicker:gBar ?: b];
}

// bàn phím vừa hiện: nạp sẵn script nút CC / NC (đọc file + biên dịch JS) để bấm là chạy ngay
+ (void)warmScripts {
    BOOL want = NO;
    for (NSArray *d in [self _buttons]) if ([d[2] isEqualToString:@"cc"] || [d[2] isEqualToString:@"nc"]) want = YES;
    if (!want) return;
    [MVAppHost prepareScripts];
    for (NSNumber *c in @[ @YES, @NO ]) {
        BOOL cc = c.boolValue;
        NSString *name = [MVScriptRunner buttonScript:cc] ?: (cc ? [self _scriptLike:@[@"cc", @"chung cu", @"chungcu", @"apartment"]] : [self _scriptLike:@[@"nc", @"nguyen can", @"nguyencan", @"rental"]]);
        [MVScriptRunner preload:name];
    }
}

+ (void)_runScript:(BOOL)cc {
    [MVAppHost prepareScripts];
    NSString *name = [MVScriptRunner buttonScript:cc] ?:                // chọn riêng trong Cài đặt › Script đã thêm
                     (cc ? [self _scriptLike:@[@"cc", @"chung cu", @"chungcu", @"apartment"]]
                         : [self _scriptLike:@[@"nc", @"nguyen can", @"nguyencan", @"rental"]]);
    if (!name) { [self _flash:@"Chưa có script — mở bảng CopyHTPN 1 lần trong app này"]; return; }
    UIResponder *r = [self _responder];
    id<UITextInput> ti = [r conformsToProtocol:@protocol(UITextInput)] ? (id<UITextInput>)r : nil;
    UITextRange *all = ti ? [ti textRangeFromPosition:ti.beginningOfDocument toPosition:ti.endOfDocument] : nil;
    NSString *input = all ? [ti textInRange:all] : nil;
    if (![input stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length)
        input = [UIPasteboard generalPasteboard].string ?: @"";
    if (!input.length) { [self _flash:@"Ô gõ và bộ nhớ tạm đều trống"]; return; }
    NSString *err = nil;
    NSString *out = [MVScriptRunner run:name input:input error:&err];
    if (!out.length) { [self _flash:err.length ? err : @"Script không trả về nội dung"]; return; }
    if (ti && all) { [ti replaceRange:all withText:out]; [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred]; }   // chạy xong: không hiện thông báo
    else { MVOwnSetString(out); [self _flash:@"Đã chép bài viết lại vào bộ nhớ tạm"]; }
}

static NSMutableDictionary<NSString *, NSString *> *gSnippetsSB;
+ (void)setSnippets:(NSString *)s { [self setSnippets:s forKey:@"keyBarSnippets"]; }
+ (void)setSnippets:(NSString *)s forKey:(NSString *)key {
    if (!gSnippetsSB) gSnippetsSB = [NSMutableDictionary dictionary];
    gSnippetsSB[key] = [s isKindOfClass:NSString.class] ? s : @"";
}
+ (NSArray<NSString *> *)_snippets { return [self _snippetsFor:@"keyBarSnippets"]; }
+ (NSArray<NSString *> *)_snippetsFor:(NSString *)key {
    BOOL first = [key isEqualToString:@"keyBarSnippets"];
    NSString *raw = gSnippetsSB[key];
    if (!raw) {   // trong app: lấy từ settings.plist (SpringBoard ghi khi mở bảng)
        NSString *p = [MVClientHome() stringByAppendingPathComponent:@"tmp/" kMVClientDirName "/settings.plist"];
        id v = [NSDictionary dictionaryWithContentsOfFile:p][@"allPrefs"][key];
        raw = [v isKindOfClass:NSString.class] ? v : nil;
    }
    if (!raw.length && first) raw = MVKeyBarDefaultSnippets();
    NSMutableArray *o = [NSMutableArray array];
    for (NSString *x in [raw componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"|\n"]]) {
        NSString *t = [[x stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] stringByReplacingOccurrencesOfString:@"\\n" withString:@"\n"];
        if (t.length) [o addObject:t];
    }
    return o;
}

+ (void)_snipTap:(UIButton *)btn {
    NSString *sk = objc_getAssociatedObject(btn, &kMVSnipKey);
    NSString *num = [sk substringFromIndex:@"keyBarSnippets".length];
    [MVSnipPopup showKey:sk title:num.length ? [@"Mẫu câu " stringByAppendingString:num] : @"Mẫu câu" fromView:btn];
}

+ (NSArray<NSString *> *)snippetsForKey:(NSString *)key { return [self _snippetsFor:key]; }
+ (void)saveSnippets:(NSArray<NSString *> *)list forKey:(NSString *)key {
    NSMutableArray *clean = [NSMutableArray array];
    for (NSString *x in list) {   // mỗi câu 1 dòng (dấu | và xuống dòng là ký tự tách câu)
        // câu có nhiều dòng: giữ xuống dòng (lưu dạng \n, đọc ra lại thành xuống dòng)
        NSMutableArray *ls = [NSMutableArray array];
        for (NSString *l in [[x stringByReplacingOccurrencesOfString:@"|" withString:@"/"] componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
            NSString *q = [l stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if (q.length) [ls addObject:q];
        }
        NSString *t = [ls componentsJoinedByString:@"\\n"];
        if (t.length) [clean addObject:t];
    }
    NSString *raw = [clean componentsJoinedByString:@" | "];   // cùng dạng với Cài đặt
    if (!raw.length && [key isEqualToString:@"keyBarSnippets"]) raw = @" ";   // rỗng thật sẽ quay về câu mặc định
    [self setSnippets:raw forKey:key];             // dùng ngay trong tiến trình này
    [[MVStore shared] setSharedPref:key value:raw]; // lưu lâu dài (app → SpringBoard)
}

+ (void)_insert:(NSString *)text {
    UIResponder *r = [self _responder];
    if ([r conformsToProtocol:@protocol(UIKeyInput)]) [(id<UIKeyInput>)r insertText:text];
}

+ (NSString *)_fieldText:(UITextRange **)rangeOut input:(id<UITextInput> *)tiOut {
    UIResponder *r = [self _responder];
    id<UITextInput> ti = [r conformsToProtocol:@protocol(UITextInput)] ? (id<UITextInput>)r : nil;
    UITextRange *all = ti ? [ti textRangeFromPosition:ti.beginningOfDocument toPosition:ti.endOfDocument] : nil;
    if (rangeOut) *rangeOut = all;
    if (tiOut) *tiOut = ti;
    return all ? [ti textInRange:all] : nil;
}

+ (void)_tag {
    UITextRange *all = nil; id<UITextInput> ti = nil;
    NSString *txt = [self _fieldText:&all input:&ti];
    if (![txt stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) { [self _flash:@"Ô gõ đang trống"]; return; }
    NSString *tags = [MVAutoSort hashtagsFor:txt];
    if (!tags.length) { [self _flash:@"Đã có đủ hashtag"]; return; }
    UITextPosition *end = ti.endOfDocument;
    [ti replaceRange:[ti textRangeFromPosition:end toPosition:end] withText:[([txt hasSuffix:@"\n"] ? @"\n" : @"\n\n") stringByAppendingString:tags]];
}

+ (void)_ai { [self _aiWith:nil]; }

// 🎙 Nói ra tin: viết xong thì chèn vào ô đang gõ (thay chữ đang chọn) hoặc chép vào bộ nhớ tạm
+ (void)_aiDictate {
    UITextRange *all = nil; id<UITextInput> ti = nil;
    [self _fieldText:&all input:&ti];
    id<UITextInput> keep = ti;
    [MVAIDictate presentUse:^(NSString *out) {
        id<UITextInput> t2 = keep;
        if (t2) {
            UITextRange *sel = t2.selectedTextRange ?: [t2 textRangeFromPosition:t2.endOfDocument toPosition:t2.endOfDocument];
            if (sel) [t2 replaceRange:sel withText:out];
            if ([(id)t2 isKindOfClass:UIResponder.class]) [(UIResponder *)t2 becomeFirstResponder];
            [self _flash:@"🎙 Đã dán tin vừa nói"];
        } else { MVOwnSetString(out); [self _flash:@"🎙 Đã chép tin vào bộ nhớ tạm"]; }
    }];
}

// 💬 Mở bảng chat AI với bài đang có trong ô gõ (hoặc bộ nhớ tạm); chọn bản nào thì thay vào ô gõ
+ (void)_aiChat {
    UITextRange *all = nil; id<UITextInput> ti = nil;
    NSString *txt = [self _fieldText:&all input:&ti];
    BOOL fromField = [txt stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length > 0;
    if (!fromField) txt = [UIPasteboard generalPasteboard].string ?: @"";
    if (txt.length < 20) { [self _flash:@"Cần bài viết (ô gõ hoặc bộ nhớ tạm) để AI viết lại"]; return; }
    id<UITextInput> keep = ti;
    [MVAIChat presentWithSource:txt use:^(NSString *out) {
        id<UITextInput> t2 = keep;
        if (t2) {
            UITextRange *now = [t2 textRangeFromPosition:t2.beginningOfDocument toPosition:t2.endOfDocument];
            if (fromField && now) [t2 replaceRange:now withText:out];
            else [t2 replaceRange:t2.selectedTextRange ?: now withText:out];
            if ([(id)t2 isKindOfClass:UIResponder.class]) [(UIResponder *)t2 becomeFirstResponder];
            [self _flash:@"✨ Đã dán bản AI"];
        } else { MVOwnSetString(out); [self _flash:@"✨ Đã chép bản AI vào bộ nhớ tạm"]; }
    }];
}

+ (NSArray<NSDictionary *> *)_aiTemplates {
    NSString *p = [MVClientHome() stringByAppendingPathComponent:@"tmp/" kMVClientDirName "/settings.plist"];
    return MVAITemplatesFrom([NSDictionary dictionaryWithContentsOfFile:p][@"allPrefs"][@"aiTemplates"]);
}

+ (void)_aiWith:(NSString *)body {
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) { [self _flash:@"Nút AI dùng trong app (Facebook, Zalo…)"]; return; }
    UITextRange *all = nil; id<UITextInput> ti = nil;
    NSString *txt = [self _fieldText:&all input:&ti];
    BOOL fromField = [txt stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length > 0;
    if (!fromField) txt = [UIPasteboard generalPasteboard].string ?: @"";
    if (txt.length < 20) { [self _flash:@"Cần bài viết (ô gõ hoặc bộ nhớ tạm) để AI viết lại"]; return; }
    [self _flash:[NSString stringWithFormat:@"✨ %@ đang viết lại…", MVKBAIName()]];
    MVKBAIRewrite(txt, body, ^(NSString *out, NSString *err) {
        if (!out.length) { [self _flash:err ?: @"AI lỗi"]; return; }
        UITextRange *now = nil; id<UITextInput> t2 = nil;
        [self _fieldText:&now input:&t2];
        if (t2 && now) {
            if (fromField) [t2 replaceRange:now withText:out];
            else [t2 replaceRange:t2.selectedTextRange ?: now withText:out];
            [self _flash:@"✨ Đã viết lại"];
        } else { MVOwnSetString(out); [self _flash:@"✨ Đã chép bản viết lại vào bộ nhớ tạm"]; }
    });
}

+ (void)_can {
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) { [self _flash:@"Dán căn dùng trong app"]; return; }
    [MVAppHost prepareScripts];
    MVStore *st = [MVStore shared];
    if (!st.isClient) { [self _flash:@"Mở bảng CopyHTPN 1 lần trong app này trước"]; return; }
    [[NSNotificationCenter defaultCenter] postNotificationName:@"MVArmPasteMulti" object:nil];
    [st sendCommand:@{ @"op": @"pasteLatest" }];
    [self _flash:@"Đang dán tin + ảnh vừa chép…"];
}

+ (void)_tap:(UIButton *)b {
    gLastBtn = b;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    [self performAction:[self _buttons][b.tag][2]];
}

#pragma mark - Dùng chung cho dải icon chân bàn phím

+ (NSArray<NSString *> *)snippets { return [self _snippets]; }
// nút tròn 3D cho dải icon chân bàn phím: cùng cách vẽ + cùng cài đặt phím 3D của thanh nút
+ (UIButton *)make3DButton {
    MVKB3DButton *b = [MVKB3DButton buttonWithType:UIButtonTypeSystem];
    b.cornerOverride = -1;
    b.deco = YES;
    return b;
}
+ (void)set3DButton:(UIButton *)b corner:(CGFloat)r {
    if (![b isKindOfClass:MVKB3DButton.class]) return;
    MVKB3DButton *k = (MVKB3DButton *)b;
    if (k.cornerOverride == r) return;
    k.cornerOverride = r;
    [k setNeedsLayout];
}
+ (CGFloat)depth3D { return kDepth; }
+ (void)insertText:(NSString *)text { [self _insert:text]; }
+ (UIResponder *)currentResponder { return [self _responder]; }
+ (void)clearField {
    UIResponder *r = [self _responder];
    if (![r conformsToProtocol:@protocol(UITextInput)]) return;
    id<UITextInput> ti = (id<UITextInput>)r;
    UITextRange *all = [ti textRangeFromPosition:ti.beginningOfDocument toPosition:ti.endOfDocument];
    if (all) [ti replaceRange:all withText:@""];
}
static NSString *MVFold(NSString *s) {
    s = [s.precomposedStringWithCanonicalMapping.lowercaseString stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:nil];
    return [s stringByReplacingOccurrencesOfString:@"đ" withString:@"d"];
}

+ (BOOL)textLooksCC:(NSString *)t folder:(MVFolder *)folder {
    // 1) Thư mục (và thư mục cha) tên "Chung cư" / "CC…" hay "Nguyên căn" / "NC…" → theo thư mục
    MVStore *st = [MVStore shared];
    for (MVFolder *f = folder; f; f = f.parentID ? [st folderWithID:f.parentID] : nil) {
        NSString *n = [NSString stringWithFormat:@" %@ ", [[MVFold(f.name ?: @"") componentsSeparatedByCharactersInSet:NSCharacterSet.alphanumericCharacterSet.invertedSet] componentsJoinedByString:@" "]];
        if ([n containsString:@"chung cu"] || [n containsString:@" cc "] || [n containsString:@" ccmn "] || [n containsString:@"can ho"]) return YES;
        if ([n containsString:@"nguyen can"] || [n containsString:@" nc "]) return NO;
        if (!f.parentID) break;
    }
    // 2) Theo chữ trong tin (đã bỏ dấu): chung cư, căn hộ, toà, tower, mã căn kiểu 22.x / 34.18C …
    static NSRegularExpression *re;
    if (!re) re = [NSRegularExpression regularExpressionWithPattern:
        @"chung\\s*cu|can\\s*ho|chcc|\\bcc\\b|ccmn|studio|duplex|penthouse|officetel|\\bto[a]\\s|tower|complex|residence|(^|\\s)\\d{1,2}\\.(x|\\d{1,2}[a-z]?)\\b"
                                                             options:NSRegularExpressionCaseInsensitive error:nil];
    NSString *f = MVFold(t ?: @"");
    return f.length && [re firstMatchInString:f options:0 range:NSMakeRange(0, f.length)] != nil;
}

+ (NSString *)scriptNameForText:(NSString *)t {
    [MVAppHost prepareScripts];
    BOOL cc = [self textLooksCC:t folder:nil];
    return [MVScriptRunner buttonScript:cc] ?: (cc ? [self _scriptLike:@[@"cc", @"chung cu", @"chungcu", @"apartment"]] : [self _scriptLike:@[@"nc", @"nguyen can", @"nguyencan", @"rental"]]);
}

// script chống trùng: tin chung cư / căn hộ → script CC, còn lại → NC
+ (void)runScriptAuto {
    NSString *t = [self _fieldText:NULL input:NULL];
    if (![t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) t = [UIPasteboard generalPasteboard].string ?: @"";
    [self _runScript:[self textLooksCC:t folder:nil]];
}

+ (void)performAction:(NSString *)act {
    UIApplication *app = UIApplication.sharedApplication;
    if (([act isEqualToString:@"paste"] || [act isEqualToString:@"all"] || [act isEqualToString:@"copy"]) && [MVSnipPopup editorAction:act]) return;   // đang thêm câu mẫu
    if ([act isEqualToString:@"rtext"] || [act isEqualToString:@"rimg"] || [act isEqualToString:@"rboth"] || [act isEqualToString:@"fold"]) {
        UIResponder *r = gBar ?: [self _responder];
        if (![r isKindOfClass:UIView.class]) return;
        UIView *anchor = (UIView *)r;
        if ([act isEqualToString:@"rtext"]) [MVClipList showRecentText:anchor];
        else if ([act isEqualToString:@"rimg"]) [MVClipList showRecentImages:anchor];
        else if ([act isEqualToString:@"rboth"]) [MVClipList showRecentBoth:anchor];
        else [MVClipList showFolder:nil from:anchor];
        return;
    }
    if ([act isEqualToString:@"khach"]) {               // 📒 Lưu khách: SpringBoard lấy bài vừa chép (+ link) trong 5 phút
        [[UIImpactFeedbackGenerator new] impactOccurred];
        notify_post(kMVNotifyKhachSave);
        return;
    }
    if ([act isEqualToString:@"loc"]) {                 // 🎨 Lọc căn: bảng đang mở thì hiện bảng lọc, chưa thì mở Thích rồi hiện
        if ([MVAppHost isShowing]) [[NSNotificationCenter defaultCenter] postNotificationName:@"MVPanelShowFilter" object:nil];
        else { [MVPanelController requestFilterSheet]; if (gOpenTab) gOpenTab(1); }
        return;
    }
    if ([act isEqualToString:@"phien"]) {   // 📣 Phiên đăng
        if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) { [self _flash:@"Nhóm dùng trong app Facebook"]; return; }
        [MVPostSession start];
        return;
    }
    if ([act isEqualToString:@"ls"]) { if (gOpenTab) gOpenTab(0); }
    else if ([act isEqualToString:@"yt"]) { if (gOpenTab) gOpenTab(1); }
    else if ([act isEqualToString:@"kho"]) { if (gOpenTab) gOpenTab(2); }
    else if ([act isEqualToString:@"fcc"] || [act isEqualToString:@"fnc"]) {   // mở thẳng thư mục CHUNG CƯ / NGUYÊN CĂN (Yêu thích)
        BOOL cc = [act isEqualToString:@"fcc"];
        void (^full)(void) = ^{ gWantFolder = cc ? @"chung cư" : @"nguyên căn"; if (gOpenTab) gOpenTab(1); };
        UIResponder *r = gBar ?: [self _responder];
        // mở nhanh thư mục con lần trước (khung giống 5 tin gần đây); tắt trong ⚙︎ hoặc không thấy nhóm thì mở bảng như cũ
        if (![self prefBool:@"kbFolderQuick" def:YES] || ![r isKindOfClass:UIView.class] || ![MVClipList showGroup:cc from:(UIView *)r openFull:full]) full();
    }
    else if ([act isEqualToString:@"paste"]) { (void)app; MVSmartPaste(nil); }
    else if ([act isEqualToString:@"all"]) [app sendAction:@selector(selectAll:) to:nil from:nil forEvent:nil];
    else if ([act isEqualToString:@"copy"]) { [app sendAction:@selector(copy:) to:nil from:nil forEvent:nil]; }
    else if ([act isEqualToString:@"cc"]) [self _runScript:YES];
    else if ([act isEqualToString:@"nc"]) [self _runScript:NO];
    else if ([act isEqualToString:@"hide"]) [app sendAction:@selector(resignFirstResponder) to:nil from:nil forEvent:nil];
    else if ([act isEqualToString:@"tag"]) [self _tag];
    else if ([act isEqualToString:@"ai"]) [self _ai];
    else if ([act isEqualToString:@"can"]) [self _can];
    else if ([act isEqualToString:@"clear"]) [self clearField];
    else if ([act isEqualToString:@"send"]) {     // Gửi căn: bảng thư mục → căn → dán chữ + ảnh (gửi khách trong Messenger…)
        if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) { [self _flash:@"Gửi căn dùng trong app (Messenger…)"]; return; }
        if (!gMVSendPicker) { if (self.openTab) self.openTab(1); return; }                          // tắt: mở bảng CopyHTPN (tab Thích)
        [[NSNotificationCenter defaultCenter] postNotificationName:@"MVFBSendRequest" object:nil];   // MVFBPicker.m
    }
    else if ([act isEqualToString:@"zshare"]) {   // Gửi HD: chọn tin → màn Chia sẻ của app, tự gõ tên cuộc trò chuyện đang mở
        if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) { [self _flash:@"Gửi HD dùng trong app (Zalo…)"]; return; }
        if (gMVHDPicker) {   // mọi app: giao diện như Gửi căn
            [[NSNotificationCenter defaultCenter] postNotificationName:@"MVFBHDRequest" object:nil];             // MVFBPicker.m
            return;
        }
        NSString *chat = [MVZaloShare currentChatTitle];
        if (!chat.length) { [self _flash:@"Không đọc được tên cuộc trò chuyện"]; return; }
        [MVPanelController requestShareToChat:chat];
        [self _flash:[@"Chọn tin để gửi cho: " stringByAppendingString:chat]];
        if (self.openTab) self.openTab(1);
    }
    else {
        UIResponder *r = [self _responder];
        if ([act isEqualToString:@"undo"]) { [r.undoManager undo]; return; }
        if ([act isEqualToString:@"redo"]) { [r.undoManager redo]; return; }
        if (![r conformsToProtocol:@protocol(UITextInput)]) return;
        id<UITextInput> ti = (id<UITextInput>)r;
        UITextRange *sel = ti.selectedTextRange;
        UITextPosition *p = nil;
        if ([act isEqualToString:@"left"])  p = [ti positionFromPosition:(sel ? sel.start : ti.beginningOfDocument) offset:-1];
        if ([act isEqualToString:@"right"]) p = [ti positionFromPosition:(sel ? sel.end : ti.endOfDocument) offset:1];
        if ([act isEqualToString:@"top"])   p = ti.beginningOfDocument;
        if (p) ti.selectedTextRange = [ti textRangeFromPosition:p toPosition:p];
    }
}

@end
