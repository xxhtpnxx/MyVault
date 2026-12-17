#import "MVSnipPopup.h"
#import "MVKeyBar.h"
#import "MVShared.h"
#import "MVSettingsController.h"
#import "MVStore.h"

// cài đặt: trong app đọc settings.plist (SpringBoard chép sang), trong SpringBoard đọc thẳng
static id MVSPPref(NSString *key) {
    NSDictionary *all = nil;
    if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) all = [MVSettingsController currentPrefs];
    else {
        NSString *p = [MVClientHome() stringByAppendingPathComponent:@"tmp/" kMVClientDirName "/settings.plist"];
        all = [NSDictionary dictionaryWithContentsOfFile:p][@"allPrefs"];
    }
    return [all isKindOfClass:NSDictionary.class] ? all[key] : nil;
}
// ---- bộ mẫu 1–4 (tab đầu bảng), tên đổi được (cài đặt "snipNames") ----
static NSArray<NSString *> *MVSPKeys(void) { return @[ @"keyBarSnippets", @"keyBarSnippets2", @"keyBarSnippets3", @"keyBarSnippets4" ]; }
static NSMutableDictionary *gSPNames;   // tên vừa đổi (chưa kịp về settings.plist)
static NSString *MVSPName(NSString *key) {
    NSString *n = gSPNames[key];
    if (!n.length) { id all = MVSPPref(@"snipNames"); n = [all isKindOfClass:NSDictionary.class] ? all[key] : nil; }
    if ([n isKindOfClass:NSString.class] && n.length) return n;
    NSUInteger i = [MVSPKeys() indexOfObject:key];
    return [NSString stringWithFormat:@"Mẫu %lu", (unsigned long)(i == NSNotFound ? 1 : i + 1)];
}
static uint32_t MVSPColor(NSString *key, uint32_t def) {
    uint32_t c = MVParseHexColor(MVSPPref(key));
    return c ? (c & 0xFFFFFF) : def;
}

// Bảng câu mẫu 2 khung: đổ dọc (nửa đầu khung trái, phần còn lại khung phải),
// mỗi câu 1 bong bóng nền #222222, vạch neon ở mép ngoài, số thứ tự tròn cùng màu.

static UIColor *MVSPHex(uint32_t h) {
    return [UIColor colorWithRed:((h >> 16) & 0xFF) / 255.0 green:((h >> 8) & 0xFF) / 255.0 blue:(h & 0xFF) / 255.0 alpha:1];
}
static uint32_t const kMVSPNeon[] = { 0x7F77DD, 0x1D9E75, 0xD85A30, 0xD4537E, 0xEF9F27, 0x378ADD, 0x97C459 };

@interface MVSnipBubble : UIControl
@property (nonatomic, copy) NSString *snippet;
@end
@implementation MVSnipBubble
- (void)setHighlighted:(BOOL)h { [super setHighlighted:h]; self.alpha = h ? 0.55 : 1; }
@end

static __weak UIView *gMVSPBackdrop;
static BOOL gSPAdding;   // đang hiện hộp Thêm: bàn phím ẩn/hiện không đóng bảng
static NSString *gSPKey, *gSPTitle;
static NSMutableArray<NSString *> *gSPList;
static __weak UIView *gSPAnchor;
static __weak UIWindow *gSPWin;   // cửa sổ đang hiện bảng (nút mở bảng nằm trong bàn phím có thể tạm biến mất)
static BOOL gSPSorting;
static NSInteger gSPSel = -1;   // Sắp xếp: ô đang chọn
static NSInteger gSPEdit = -2;  // ô nhập trong bảng: -2 không · -1 thêm câu mới · ≥0 sửa câu số i
static NSMutableArray<NSString *> *gSPEditTexts;   // các ô nhập (Thêm: mỗi ô 1 câu · Sửa: 1 ô)
static NSInteger gSPEditActive;                    // ô đang gõ
static NSMutableArray<UITextView *> *gSPEditViews;
static __weak UIButton *gSPSaveBtn;
static __weak UIResponder *gSPPrevResponder;   // ô đang gõ trước khi mở ô nhập
static __weak UITextView *gSPEditView;

static uint32_t MVSPNeonAt(NSUInteger i);
// ô nhập: chép chữ về mảng, đổi ô đang gõ, cập nhật nút Lưu
@interface MVSPEditDelegate : NSObject <UITextViewDelegate>
+ (instancetype)shared;
@end
@implementation MVSPEditDelegate
+ (instancetype)shared { static MVSPEditDelegate *d; static dispatch_once_t o; dispatch_once(&o, ^{ d = [self new]; }); return d; }
+ (void)refreshSave {
    NSUInteger n = 0;
    for (NSString *t in gSPEditTexts) if ([t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length) n++;
    UIButton *b = gSPSaveBtn;
    NSString *t = gSPEdit == -1 && n > 1 ? [NSString stringWithFormat:@" Lưu %lu câu", (unsigned long)n] : @" Lưu";
    [UIView performWithoutAnimation:^{ [b setTitle:t forState:UIControlStateNormal]; [b layoutIfNeeded]; }];
}
- (void)textViewDidChange:(UITextView *)tv {
    if (tv.tag >= 0 && tv.tag < (NSInteger)gSPEditTexts.count) gSPEditTexts[tv.tag] = tv.text ?: @"";
    [MVSPEditDelegate refreshSave];
}
- (void)textViewDidBeginEditing:(UITextView *)tv {
    gSPEditActive = tv.tag;
    gSPEditView = tv;
    for (UITextView *v in gSPEditViews) v.layer.borderColor = (v == tv ? [UIColor colorWithRed:0.5 green:0.47 blue:0.87 alpha:1] : [UIColor colorWithWhite:0.23 alpha:1]).CGColor;
}
@end

@implementation MVSnipPopup

+ (void)dismiss {
    [MVStore log:@"[câu mẫu] đóng bảng (đang sửa=%d)", (int)(gSPEdit != -2)];
    if (gSPEdit != -2) { gSPEdit = -2; gSPEditTexts = nil; gSPEditViews = nil; gSPAdding = NO; [gSPPrevResponder becomeFirstResponder]; }
    if (gSPSorting) { gSPSorting = NO; [MVKeyBar saveSnippets:gSPList forKey:gSPKey]; }
    UIView *b = gMVSPBackdrop;
    if (!b) return;
    gMVSPBackdrop = nil;
    [UIView animateWithDuration:0.15 animations:^{ b.alpha = 0; } completion:^(BOOL f) { [b removeFromSuperview]; }];
}

// cửa sổ app (không phải cửa sổ bàn phím) để bảng nằm phía trên bàn phím mà không che phím
+ (UIWindow *)_hostWindowFor:(UIView *)anchor {
    UIWindowScene *sc = anchor.window.windowScene;
    UIWindow *best = nil;
    for (UIWindow *w in sc.windows) {
        if (w.hidden || w.alpha < 0.01) continue;
        NSString *cn = NSStringFromClass(w.class);
        if ([cn containsString:@"Keyboard"] || [cn containsString:@"TextEffects"]) continue;
        if (w.isKeyWindow) return w;
        if (!best || w.windowLevel > best.windowLevel) best = w;
    }
    return best ?: anchor.window;
}

// mép trên của bàn phím (nút ở chân bàn phím thì bảng vẫn phải nằm trên bàn phím)
+ (CGFloat)_keyboardTopFor:(UIView *)anchor space:(id<UICoordinateSpace>)scr {
    CGFloat top = CGRectGetMinY([anchor convertRect:anchor.bounds toCoordinateSpace:scr]);
    for (UIView *v = anchor.superview; v; v = v.superview)
        if ([NSStringFromClass(v.class) containsString:@"InputSetHostView"]) {
            for (UIView *s in v.subviews) {   // phần có nội dung thật (bỏ khoảng trống trong suốt phía trên)
                if (s.hidden || s.alpha < 0.01 || s.bounds.size.height < 30) continue;
                top = MIN(top, CGRectGetMinY([s convertRect:s.bounds toCoordinateSpace:scr]));
            }
            break;
        }
    return top;
}

static uint32_t MVSPNeonAt(NSUInteger i) { return kMVSPNeon[i % (sizeof(kMVSPNeon) / sizeof(kMVSPNeon[0]))]; }

// ---- trạng thái bảng đang mở (để dựng lại khi Thêm / Sắp xếp) ----

+ (void)showKey:(NSString *)key title:(NSString *)title fromView:(UIView *)anchor {
    gSPKey = key ?: @"keyBarSnippets";
    gSPTitle = @"Mẫu câu";
    gSPList = [[MVKeyBar snippetsForKey:gSPKey] mutableCopy] ?: [NSMutableArray array];
    gSPAnchor = anchor;
    gSPSorting = NO;
    gSPSel = -1;
    gSPEdit = -2;
    [self _build:YES];
}

+ (UIButton *)_headBtn:(NSString *)sym text:(NSString *)text color:(uint32_t)c edge:(uint32_t)e action:(SEL)sel {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightSemibold];
    [b setImage:[UIImage systemImageNamed:sym withConfiguration:cfg] forState:UIControlStateNormal];
    if (text.length) {
        [b setTitle:[@" " stringByAppendingString:text] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    }
    b.tintColor = MVSPHex(c);
    b.backgroundColor = MVSPHex(0x2a2a2a);
    b.layer.cornerRadius = 10;
    b.layer.borderWidth = 1;
    b.layer.borderColor = MVSPHex(e).CGColor;
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

+ (void)_build:(BOOL)animated {
    UIView *anchor = gSPAnchor;
    UIView *old = gMVSPBackdrop;
    UIWindow *keepWin = old.window ?: gSPWin;
    if (!anchor.window && !keepWin) { if (old) { gMVSPBackdrop = nil; [old removeFromSuperview]; } return; }
    if (old) { gMVSPBackdrop = nil; [old removeFromSuperview]; }
    NSArray<NSString *> *snippets = gSPList;
    NSString *title = gSPTitle;
    BOOL sorting = gSPSorting;
    NSInteger btnStyle = [MVSPPref(@"snipButtonsStyle") integerValue];   // 0 icon giữa tiêu đề · 1 hàng nút có chữ

    static CGFloat gSPKbTop = 0;
    UIWindow *win = anchor.window ? [self _hostWindowFor:anchor] : keepWin;
    id<UICoordinateSpace> scr = win.screen.coordinateSpace ?: UIScreen.mainScreen.coordinateSpace;
    CGFloat kbTop = anchor.window ? [win convertPoint:CGPointMake(0, [self _keyboardTopFor:anchor space:scr]) fromCoordinateSpace:scr].y : gSPKbTop;
    if (kbTop < 100) kbTop = gSPKbTop > 100 ? gSPKbTop : win.bounds.size.height * 0.55;
    gSPKbTop = kbTop;
    gSPWin = win;

    // nền mờ chỉ phủ phía trên bàn phím: chạm thanh nút / bàn phím (L.Sử, Thích…) không đóng bảng
    UIControl *back = [[UIControl alloc] initWithFrame:CGRectMake(0, 0, win.bounds.size.width, MAX(0, kbTop))];
    back.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    back.backgroundColor = [UIColor colorWithWhite:0 alpha:0.18];
    [back addTarget:self action:@selector(_backTap) forControlEvents:UIControlEventTouchDown];

    CGFloat W = win.bounds.size.width, side = 6, pad = 10, gap = 8, PW = W - 2 * side;
    CGFloat colW = floor((PW - 2 * pad - gap) / 2);
    UIFont *font = [UIFont systemFontOfSize:14];
    UIFont *numFont = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
    CGFloat bubbleH = ceil(font.lineHeight * 2) + 16;

    uint32_t panelC = MVSPColor(@"snipPanelColor", 0x222222), bubbleC = MVSPColor(@"snipBubbleColor", 0x222222);
    BOOL oneColor = [MVSPPref(@"snipAccentMode") integerValue] == 1;
    uint32_t accentC = MVSPColor(@"snipAccentColor", 0x7F77DD);
    uint32_t edgeC = 0;   // viền ô: sáng hơn nền ô một chút
    for (int sh = 0; sh < 24; sh += 8) edgeC |= (uint32_t)MIN(255, ((bubbleC >> sh) & 0xFF) + 0x18) << sh;
    CGFloat lum = (0.299 * ((bubbleC >> 16) & 0xFF) + 0.587 * ((bubbleC >> 8) & 0xFF) + 0.114 * (bubbleC & 0xFF)) / 255.0;

    UIView *panel = [[MVSnipPopup alloc] initWithFrame:CGRectZero];
    panel.backgroundColor = MVSPHex(panelC);
    panel.layer.cornerRadius = 18;
    panel.layer.borderWidth = 1;
    panel.layer.borderColor = MVSPHex(edgeC).CGColor;
    panel.clipsToBounds = YES;

    // ---- tiêu đề ----
    UILabel *hd = [UILabel new];
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightMedium];
    NSMutableAttributedString *ht = [NSMutableAttributedString new];
    NSTextAttachment *ic = [NSTextAttachment new];
    ic.image = [[UIImage systemImageNamed:@"text.bubble" withConfiguration:cfg] imageWithTintColor:MVSPHex(0xAFA9EC) renderingMode:UIImageRenderingModeAlwaysOriginal];
    [ht appendAttributedString:[NSAttributedString attributedStringWithAttachment:ic]];
    [ht appendAttributedString:[[NSAttributedString alloc] initWithString:[@"  " stringByAppendingString:title]
        attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold], NSForegroundColorAttributeName: MVSPHex(0xAFA9EC) }]];
    if (sorting) [ht appendAttributedString:[[NSAttributedString alloc] initWithString:@"  · sắp xếp"
        attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:11], NSForegroundColorAttributeName: MVSPHex(0xF5B03F) }]];
    hd.attributedText = ht;
    hd.adjustsFontSizeToFitWidth = YES;
    hd.minimumScaleFactor = 0.7;
    [panel addSubview:hd];

    UILabel *cnt = [UILabel new];
    cnt.text = [NSString stringWithFormat:@"%lu mẫu", (unsigned long)snippets.count];
    cnt.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    cnt.textColor = MVSPHex(0xCECBF6);
    cnt.textAlignment = NSTextAlignmentCenter;
    cnt.layer.borderWidth = 1;
    cnt.layer.borderColor = MVSPHex(0x7F77DD).CGColor;
    cnt.layer.cornerRadius = 10;
    CGFloat cw = ceil([cnt.text sizeWithAttributes:@{ NSFontAttributeName: cnt.font }].width) + 18;
    cnt.frame = CGRectMake(PW - pad - cw, 10, cw, 20);
    [panel addSubview:cnt];

    // ---- nút Thêm / Sắp xếp (Xong) / Đóng, căn giữa bảng ----
    NSArray *defs = @[ @[ @"plus", @"Thêm", @0x97C459, @0x3B6D11, NSStringFromSelector(@selector(_add)) ],
                       @[ sorting ? @"checkmark" : @"arrow.up.arrow.down", sorting ? @"Xong" : @"Sắp xếp", @0xF5B03F, @0x854F0B, NSStringFromSelector(@selector(_toggleSort)) ],
                       @[ @"xmark", @"Đóng", @0xF09595, @0xA32D2D, NSStringFromSelector(@selector(dismiss)) ] ];
    CGFloat headH;
    if (btnStyle == 1) {   // cách 2: hàng nút có chữ dưới tiêu đề
        hd.frame = CGRectMake(pad + 2, 8, PW - 2 * pad - cw - 8, 24);
        CGFloat bw = 92, bh = 30, bg = 8, total = 3 * bw + 2 * bg, x = (PW - total) / 2;
        for (NSArray *d in defs) {
            UIButton *b = [self _headBtn:d[0] text:d[1] color:[d[2] unsignedIntValue] edge:[d[3] unsignedIntValue] action:NSSelectorFromString(d[4])];
            b.frame = CGRectMake(x, 38, bw, bh);
            [panel addSubview:b];
            x += bw + bg;
        }
        headH = 38 + bh + 8;
    } else {               // cách 1: 3 icon nhỏ giữa dòng tiêu đề
        CGFloat bw = 34, bh = 26, bg = 6, total = 3 * bw + 2 * bg, x = (PW - total) / 2;
        hd.frame = CGRectMake(pad + 2, 8, x - pad - 6, 24);
        for (NSArray *d in defs) {
            UIButton *b = [self _headBtn:d[0] text:nil color:[d[2] unsignedIntValue] edge:[d[3] unsignedIntValue] action:NSSelectorFromString(d[4])];
            b.frame = CGRectMake(x, 7, bw, bh);
            b.layer.cornerRadius = 9;
            [panel addSubview:b];
            x += bw + bg;
        }
        headH = 40;
    }

    // ---- tab bộ mẫu: Mẫu 1–4 (chạm = đổi bộ, nhấn giữ = đổi tên) ----
    if (gSPEdit == -2) {
        NSArray *keys = MVSPKeys();
        CGFloat tg = 6, tx = pad, th = 30, ty = headH;
        UIScrollView *tabs = [[UIScrollView alloc] initWithFrame:CGRectMake(0, ty, PW, th)];
        tabs.showsHorizontalScrollIndicator = NO;
        for (NSUInteger k = 0; k < keys.count; k++) {
            NSString *kk = keys[k];
            BOOL on = [kk isEqualToString:gSPKey];
            UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
            NSUInteger c = [MVKeyBar snippetsForKey:kk].count;
            [b setTitle:[NSString stringWithFormat:@"%@%@", MVSPName(kk), c && !on ? [NSString stringWithFormat:@" · %lu", (unsigned long)c] : @""] forState:UIControlStateNormal];
            b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
            [b setTitleColor:on ? UIColor.whiteColor : MVSPHex(0xAEAEB2) forState:UIControlStateNormal];
            b.backgroundColor = on ? MVSPHex(0x0A84FF) : MVSPHex(0x2c2c2e);
            b.layer.cornerRadius = 10;
            b.layer.borderWidth = 1;
            b.layer.borderColor = (on ? MVSPHex(0x0A84FF) : MVSPHex(0x3a3a3c)).CGColor;
            CGFloat w = ceil([b.currentTitle sizeWithAttributes:@{ NSFontAttributeName: b.titleLabel.font }].width) + 22;
            b.frame = CGRectMake(tx, 0, MAX(w, 58), th);
            b.tag = k;
            [b addTarget:self action:@selector(_tabTap:) forControlEvents:UIControlEventTouchUpInside];
            [b addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_tabHold:)]];
            [tabs addSubview:b];
            tx += b.frame.size.width + tg;
        }
        tabs.contentSize = CGSizeMake(tx + pad - tg, th);
        [panel addSubview:tabs];
        headH += th + 8;
    }

    if (gSPEdit != -2) {   // ---- ô nhập ngay trong bảng (Thêm / Sửa): bàn phím chuyển sang ô này, không đóng/mở lại ----
        for (UIView *v in panel.subviews) if ([v isKindOfClass:UIButton.class] || [v isKindOfClass:UIScrollView.class]) v.hidden = YES;   // ẩn Thêm / Sắp xếp / Đóng / tab
        cnt.hidden = YES;
        BOOL multi = gSPEdit == -1;
        if (!gSPEditTexts.count) gSPEditTexts = [NSMutableArray arrayWithObject:@""];
        if (gSPEditActive < 0 || gSPEditActive >= (NSInteger)gSPEditTexts.count) gSPEditActive = gSPEditTexts.count - 1;
        NSUInteger nb = gSPEditTexts.count;
        NSString *head = multi ? [@"Thêm vào " stringByAppendingString:MVSPName(gSPKey)] : [NSString stringWithFormat:@"Sửa câu %ld", (long)gSPEdit + 1];
        hd.attributedText = [[NSAttributedString alloc] initWithString:head
            attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold], NSForegroundColorAttributeName: MVSPHex(0xAFA9EC) }];
        hd.frame = CGRectMake(pad + 2, 8, PW - 2 * pad, 24);

        UIScrollView *es = [UIScrollView new];
        es.showsVerticalScrollIndicator = YES;
        gSPEditViews = [NSMutableArray array];
        CGFloat y = 0, numW = multi ? 24 : 0, xW = (multi && nb > 1) ? 28 : 0, boxH = multi ? 66 : 104;
        CGFloat tvX = pad + (numW ? numW + 6 : 0), tvW = PW - tvX - pad - xW;
        for (NSUInteger k = 0; k < nb; k++) {
            if (multi) {
                UILabel *num = [[UILabel alloc] initWithFrame:CGRectMake(pad, y + 8, 22, 22)];
                num.text = [NSString stringWithFormat:@"%lu", (unsigned long)k + 1];
                num.font = [UIFont systemFontOfSize:11 weight:UIFontWeightHeavy];
                num.textAlignment = NSTextAlignmentCenter;
                num.textColor = MVSPHex(0x111111);
                num.backgroundColor = MVSPHex(MVSPNeonAt(k));
                num.layer.cornerRadius = 11;
                num.clipsToBounds = YES;
                [es addSubview:num];
            }
            UITextView *tv = [[UITextView alloc] initWithFrame:CGRectMake(tvX, y, tvW, boxH)];
            tv.text = gSPEditTexts[k];
            tv.tag = k;
            tv.delegate = [MVSPEditDelegate shared];
            tv.font = [UIFont systemFontOfSize:15];
            tv.textColor = MVSPHex(lum > 0.6 ? 0x1c1c1e : 0xf2f2f2);
            tv.backgroundColor = MVSPHex(bubbleC);
            tv.tintColor = MVSPHex(0xAFA9EC);
            tv.keyboardAppearance = UIKeyboardAppearanceDark;
            tv.layer.cornerRadius = 12;
            tv.layer.borderWidth = 1.5;
            tv.layer.borderColor = ((NSInteger)k == gSPEditActive ? MVSPHex(0x7F77DD) : MVSPHex(0x3a3a3a)).CGColor;
            tv.textContainerInset = UIEdgeInsetsMake(7, 5, 7, 5);
            [es addSubview:tv];
            [gSPEditViews addObject:tv];
            if (xW) {
                UIButton *x = [UIButton buttonWithType:UIButtonTypeSystem];
                [x setImage:[UIImage systemImageNamed:@"xmark"] forState:UIControlStateNormal];
                x.tintColor = MVSPHex(0xF09595);
                x.frame = CGRectMake(PW - pad - xW + 2, y + 4, 26, 28);
                x.tag = k;
                [x addTarget:self action:@selector(_editRemove:) forControlEvents:UIControlEventTouchUpInside];
                [es addSubview:x];
            }
            y += boxH + 8;
        }
        if (multi) {   // ＋ Câu tiếp: thêm 1 ô trống, bàn phím nhảy sang ô mới
            UIButton *nx = [UIButton buttonWithType:UIButtonTypeSystem];
            [nx setTitle:@"＋ Câu tiếp" forState:UIControlStateNormal];
            nx.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightHeavy];
            [nx setTitleColor:MVSPHex(0x30D158) forState:UIControlStateNormal];
            nx.layer.cornerRadius = 12;
            CAShapeLayer *dash = [CAShapeLayer layer];
            CGRect fr = CGRectMake(0, 0, PW - 2 * pad, 40);
            dash.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(fr, 0.75, 0.75) cornerRadius:12].CGPath;
            dash.strokeColor = MVSPHex(0x30D158).CGColor;
            dash.fillColor = UIColor.clearColor.CGColor;
            dash.lineWidth = 1.5;
            dash.lineDashPattern = @[ @6, @4 ];
            [nx.layer addSublayer:dash];
            nx.frame = CGRectMake(pad, y, PW - 2 * pad, 40);
            [nx addTarget:self action:@selector(_editNext) forControlEvents:UIControlEventTouchUpInside];
            [es addSubview:nx];
            y += 40 + 8;
        }
        CGFloat listH = y - 8;
        es.contentSize = CGSizeMake(PW, listH);

        CGFloat bottom = kbTop - 6, topLimit = win.safeAreaInsets.top + 6;
        CGFloat toolsH = 34, btnH = 38;
        CGFloat fixedH = 40 + 8 + toolsH + 8 + btnH + pad;
        CGFloat esH = MAX(MIN(listH, bottom - topLimit - fixedH), MIN(listH, 80));
        es.frame = CGRectMake(0, 40, PW, esH);
        [panel addSubview:es];

        CGFloat ty = 40 + esH + 8;
        UIButton *paste = [self _headBtn:@"doc.on.clipboard" text:@"Dán vào ô đang gõ" color:0x5AA6F0 edge:0x185FA5 action:@selector(_editPaste)];
        paste.frame = CGRectMake(pad, ty, 170, toolsH);
        [panel addSubview:paste];
        UIButton *clr = [self _headBtn:@"delete.left" text:@"Xoá ô" color:0xF09595 edge:0xA32D2D action:@selector(_editClear)];
        clr.frame = CGRectMake(pad + 178, ty, 92, toolsH);
        [panel addSubview:clr];

        CGFloat bw = floor((PW - 2 * pad - gap) / 2), by = ty + toolsH + 8;
        UIButton *cancel = [self _headBtn:@"xmark" text:@"Huỷ" color:0xF09595 edge:0xA32D2D action:@selector(_editCancel)];
        cancel.frame = CGRectMake(pad, by, bw, btnH);
        UIButton *ok = [self _headBtn:@"checkmark" text:@"Lưu" color:0x97C459 edge:0x3B6D11 action:@selector(_editSave)];
        ok.frame = CGRectMake(pad + bw + gap, by, bw, btnH);
        cancel.layer.cornerRadius = ok.layer.cornerRadius = 12;
        [panel addSubview:cancel];
        [panel addSubview:ok];
        gSPSaveBtn = ok;
        [MVSPEditDelegate refreshSave];
        CGFloat ph = by + btnH + pad;
        panel.frame = CGRectMake(side, MAX(topLimit, bottom - ph), PW, ph);
        [back addSubview:panel];
        [win addSubview:back];
        gMVSPBackdrop = back;
        UITextView *act = gSPEditViews[gSPEditActive];
        gSPEditView = act;
        [es scrollRectToVisible:CGRectInset(act.frame, 0, -8) animated:NO];
        [self _focusEditor:act];
        return;
    }
    UIScrollView *sv = [UIScrollView new];
    sv.showsVerticalScrollIndicator = NO;
    [panel addSubview:sv];

    NSUInteger n = snippets.count, half = (n + 1) / 2;
    CGFloat ys[2] = { 0, 0 };
    if (!n) {
        UILabel *e = [UILabel new];
        e.text = @"Chưa có câu mẫu · bấm Thêm để tạo câu đầu tiên";
        e.font = [UIFont systemFontOfSize:13];
        e.textColor = MVSPHex(0x8e8e93);
        e.numberOfLines = 0;
        e.textAlignment = NSTextAlignmentCenter;
        e.frame = CGRectMake(pad, 0, PW - 2 * pad, 40);
        [sv addSubview:e];
        ys[0] = 48;
    }
    for (NSUInteger i = 0; i < n; i++) {
        BOOL left = i < half;
        int c = left ? 0 : 1;
        UIColor *neon = MVSPHex(oneColor ? accentC : kMVSPNeon[i % (sizeof(kMVSPNeon) / sizeof(kMVSPNeon[0]))]);
        MVSnipBubble *b = [[MVSnipBubble alloc] initWithFrame:CGRectMake(pad + c * (colW + gap), ys[c], colW, bubbleH)];
        b.snippet = snippets[i];
        b.backgroundColor = MVSPHex(bubbleC);
        b.layer.cornerRadius = 15;
        b.layer.borderWidth = 1;
        b.layer.borderColor = MVSPHex(edgeC).CGColor;
        b.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | (left ? kCALayerMaxXMaxYCorner : kCALayerMinXMaxYCorner);
        b.clipsToBounds = YES;

        UIView *bar = [[UIView alloc] initWithFrame:CGRectMake(left ? 0 : colW - 3, 0, 3, bubbleH)];
        bar.backgroundColor = neon;
        bar.userInteractionEnabled = NO;
        [b addSubview:bar];

        CGFloat x0 = left ? 11 : 8;
        UILabel *num = [[UILabel alloc] initWithFrame:CGRectMake(x0, 9, 18, 18)];
        num.text = [NSString stringWithFormat:@"%lu", (unsigned long)(i + 1)];
        num.font = numFont;
        num.adjustsFontSizeToFitWidth = YES;
        num.minimumScaleFactor = 0.7;
        num.textAlignment = NSTextAlignmentCenter;
        num.textColor = MVSPHex(0x111111);
        num.backgroundColor = neon;
        num.layer.cornerRadius = 9;
        num.clipsToBounds = YES;
        num.userInteractionEnabled = NO;
        [b addSubview:num];

        CGFloat rightPad = left ? 8 : 10;
        if (sorting && (NSInteger)i == gSPSel) {   // ô đang chọn: sáng viền tím
            b.backgroundColor = MVSPHex(0x2e2a45);
            b.layer.borderColor = MVSPHex(0xAFA9EC).CGColor;
            b.layer.borderWidth = 1.5;
        }

        UILabel *t = [UILabel new];
        NSMutableArray *keep = [NSMutableArray array];
        for (NSString *p in [snippets[i] componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
            NSString *q = [p stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if (q.length) [keep addObject:q];
        }
        t.text = [keep componentsJoinedByString:@" "];
        t.font = font;
        t.textColor = MVSPHex(lum > 0.6 ? 0x1c1c1e : 0xf2f2f2);
        t.numberOfLines = 2;
        t.lineBreakMode = NSLineBreakByTruncatingTail;
        CGFloat tx = x0 + 18 + 7;
        t.frame = CGRectMake(tx, 8, colW - tx - rightPad, bubbleH - 16);
        t.userInteractionEnabled = NO;
        [b addSubview:t];

        b.tag = i;
        [b addTarget:self action:(sorting ? @selector(_select:) : @selector(_pick:)) forControlEvents:UIControlEventTouchUpInside];
        [sv addSubview:b];
        ys[c] += bubbleH + 8;
    }
    CGFloat contentH = MAX(ys[0], ys[1]) - (n ? 8 : 0);
    sv.contentSize = CGSizeMake(PW, contentH + pad);

    CGFloat footH = sorting ? 52 : 0;   // Sắp xếp: hàng nút lớn ▲ Lên · ▼ Xuống · Xoá
    CGFloat bottom = kbTop - 6;
    CGFloat topLimit = win.safeAreaInsets.top + 6;
    CGFloat ph = MIN(headH + contentH + pad + footH, bottom - topLimit);
    panel.frame = CGRectMake(side, bottom - ph, PW, ph);
    sv.frame = CGRectMake(0, headH, PW, ph - headH - footH);
    if (sorting) {
        BOOL has = gSPSel >= 0 && gSPSel < (NSInteger)n;
        NSArray *fd = @[ @[ @"chevron.up", @"Lên", @0xCECBF6, @0x48484a, NSStringFromSelector(@selector(_selUp)) ],
                         @[ @"chevron.down", @"Xuống", @0xCECBF6, @0x48484a, NSStringFromSelector(@selector(_selDown)) ],
                         @[ @"pencil", @"Sửa", @0x5AA6F0, @0x185FA5, NSStringFromSelector(@selector(_selEdit)) ],
                         @[ @"trash", @"Xoá", @0xF09595, @0xA32D2D, NSStringFromSelector(@selector(_selDel)) ] ];
        CGFloat fw = floor((PW - 2 * pad - 3 * gap) / 4), fx = pad;
        for (NSArray *d in fd) {
            UIButton *fb = [self _headBtn:d[0] text:d[1] color:[d[2] unsignedIntValue] edge:[d[3] unsignedIntValue] action:NSSelectorFromString(d[4])];
            fb.frame = CGRectMake(fx, ph - footH + 6, fw, 38);
            fb.layer.cornerRadius = 12;
            fb.alpha = has ? 1 : 0.4;
            fb.enabled = has;
            [panel addSubview:fb];
            fx += fw + gap;
        }
        if (has) {   // giữ ô đang chọn trong tầm nhìn
            UIView *selV = nil;
            for (UIView *v in sv.subviews) if ([v isKindOfClass:MVSnipBubble.class] && v.tag == gSPSel) selV = v;
            if (selV) [sv scrollRectToVisible:CGRectInset(selV.frame, 0, -8) animated:NO];
        }
    }
    [back addSubview:panel];

    [win addSubview:back];
    gMVSPBackdrop = back;
    if (animated) {
        back.alpha = 0;
        panel.transform = CGAffineTransformMakeTranslation(0, 12);
        [UIView animateWithDuration:0.2 animations:^{ back.alpha = 1; panel.transform = CGAffineTransformIdentity; }];
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    }

    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardWillHideNotification object:nil queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *x) { if (!gSPAdding) [MVSnipPopup dismiss]; }];
        // giữ chữ đang gõ trong ô Thêm / Sửa (để dựng lại được)
        [NSNotificationCenter.defaultCenter addObserverForName:UITextViewTextDidChangeNotification object:nil queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(NSNotification *x) { UITextView *v = x.object; if ([gSPEditViews containsObject:v] && v.tag < (NSInteger)gSPEditTexts.count) gSPEditTexts[v.tag] = v.text ?: @""; }];
        // mở L.Sử / Thích khi đang ở ô Thêm / Sửa: bảng CopyHTPN đóng thì gắn bàn phím lại vào ô này để dán vào
        [NSNotificationCenter.defaultCenter addObserverForName:@"MVAppHostDidClose" object:nil queue:NSOperationQueue.mainQueue usingBlock:^(__unused NSNotification *x) {
            if (gSPEdit == -2) return;
            UITextView *tv = gSPEditView;
            [MVStore log:@"[câu mẫu] bảng CopyHTPN đóng, ô sửa %@", tv ? @"còn" : @"mất → dựng lại"];
            if (!tv || !gMVSPBackdrop) { [MVSnipPopup _build:NO]; return; }
            gMVSPBackdrop.hidden = NO;
            if (!tv.isFirstResponder) [tv becomeFirstResponder];
        }];
    });
}

+ (UITextView *)editingView { return gSPEdit != -2 && gSPEditView.window ? gSPEditView : nil; }

// Dán / Chép / Chọn hết của thanh bàn phím khi đang ở ô nhập câu mẫu: làm thẳng trên ô này
// (không gửi lệnh qua bàn phím, vì app có thể vẫn giữ bàn phím ở ô của nó)
+ (BOOL)editorAction:(NSString *)act {
    UITextView *tv = [self editingView];
    if (!tv) return NO;
    NSString *text = tv.text ?: @"";
    NSRange sel = tv.selectedRange;
    if (sel.location == NSNotFound || NSMaxRange(sel) > text.length) sel = NSMakeRange(text.length, 0);
    if ([act isEqualToString:@"paste"] || [act isEqualToString:@"again"]) {
        NSString *p = UIPasteboard.generalPasteboard.string;
        if (!p.length) return YES;
        tv.text = [text stringByReplacingCharactersInRange:sel withString:p];
        tv.selectedRange = NSMakeRange(sel.location + p.length, 0);
        [[MVSPEditDelegate shared] textViewDidChange:tv];
        [tv scrollRangeToVisible:tv.selectedRange];
        return YES;
    }
    if ([act isEqualToString:@"copy"]) {
        NSString *t = sel.length ? [text substringWithRange:sel] : text;
        if (t.length) UIPasteboard.generalPasteboard.string = t;
        return YES;
    }
    if ([act isEqualToString:@"all"]) {
        if (!tv.isFirstResponder) [tv becomeFirstResponder];
        tv.selectedRange = NSMakeRange(0, text.length);
        return YES;
    }
    return NO;
}

+ (void)_tabTap:(UIButton *)b {
    NSArray *keys = MVSPKeys();
    if (b.tag < 0 || b.tag >= (NSInteger)keys.count || [keys[b.tag] isEqualToString:gSPKey]) return;
    gSPKey = keys[b.tag];
    gSPList = [[MVKeyBar snippetsForKey:gSPKey] mutableCopy] ?: [NSMutableArray array];
    gSPSorting = NO;
    gSPSel = -1;
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [self _build:NO];
}

+ (void)_tabHold:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    NSArray *keys = MVSPKeys();
    NSInteger k = g.view.tag;
    if (k < 0 || k >= (NSInteger)keys.count) return;
    NSString *key = keys[k];
    UIViewController *top = g.view.window.rootViewController;
    while (top.presentedViewController) top = top.presentedViewController;
    if (!top) return;
    [[UIImpactFeedbackGenerator new] impactOccurred];
    gSPAdding = YES;   // bàn phím ẩn/hiện khi gõ tên: không đóng bảng
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Đổi tên bộ mẫu" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *t) {
        t.text = MVSPName(key);
        t.clearButtonMode = UITextFieldViewModeAlways;
        t.autocapitalizationType = UITextAutocapitalizationTypeSentences;
    }];
    __weak UIAlertController *wa = a;
    void (^finish)(NSString *) = ^(NSString *name) {
        gSPAdding = NO;
        if (name) {
            if (!gSPNames) gSPNames = [NSMutableDictionary dictionary];
            NSMutableDictionary *all = [([MVSPPref(@"snipNames") isKindOfClass:NSDictionary.class] ? MVSPPref(@"snipNames") : @{}) mutableCopy];
            [all addEntriesFromDictionary:gSPNames];
            if (name.length) { all[key] = name; gSPNames[key] = name; }
            else { [all removeObjectForKey:key]; [gSPNames removeObjectForKey:key]; gSPNames[key] = @""; }
            [[MVStore shared] setSharedPref:@"snipNames" value:all];
        }
        [self _build:NO];
    };
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:^(id _) { finish(nil); }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(id _) {
        finish([wa.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] ?: @"");
    }]];
    [top presentViewController:a animated:YES completion:nil];
}

+ (void)_backTap {
    if (gSPEdit != -2) return;   // đang Thêm / Sửa: chỉ đóng bằng Huỷ / Lưu
    [MVStore log:@"[câu mẫu] chạm ra ngoài"];
    [self dismiss];
}

+ (void)_pick:(MVSnipBubble *)b {
    NSString *s = b.snippet;
    [self dismiss];
    if (s.length) [MVKeyBar insertText:s];
}

+ (void)_save { [MVKeyBar saveSnippets:gSPList forKey:gSPKey]; }

+ (void)_toggleSort {
    if (gSPSorting) [self _save];
    gSPSorting = !gSPSorting;
    gSPSel = -1;
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [self _build:NO];
}

+ (void)_select:(MVSnipBubble *)b {
    gSPSel = (gSPSel == b.tag) ? -1 : b.tag;
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [self _build:NO];
}

+ (void)_moveSel:(NSInteger)d {
    NSInteger i = gSPSel, j = i + d;
    if (i < 0 || j < 0 || j >= (NSInteger)gSPList.count) return;
    [gSPList exchangeObjectAtIndex:i withObjectAtIndex:j];
    gSPSel = j;   // ô đi theo câu vừa chuyển
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [self _build:NO];
}
+ (void)_selUp { [self _moveSel:-1]; }
+ (void)_selDown { [self _moveSel:1]; }
+ (void)_selDel {
    if (gSPSel < 0 || gSPSel >= (NSInteger)gSPList.count) return;
    [gSPList removeObjectAtIndex:gSPSel];
    gSPSel = -1;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
    [self _save];
    [self _build:NO];
}

// ---- Thêm / Sửa: ô nhập ngay trong bảng ----
+ (void)_openEditor:(NSInteger)idx text:(NSString *)text {
    UIResponder *prev = [MVKeyBar currentResponder];
    if (![gSPEditViews containsObject:(id)prev]) gSPPrevResponder = prev;
    gSPEdit = idx;
    gSPEditTexts = [NSMutableArray arrayWithObject:text ?: @""];
    gSPEditActive = 0;
    gSPAdding = YES;   // bàn phím chuyển ô: không đóng bảng
    [self _build:NO];
}

// Chuyển hẳn bàn phím sang ô nhập của bảng: ô của app nhả bàn phím trước,
// nếu bàn phím vẫn gõ vào ô cũ (app giữ ô) thì gắn thẳng bàn phím vào ô này
+ (void)_focusEditor:(UITextView *)tv {
    if (!tv) return;
    [tv becomeFirstResponder];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (gSPEditView != tv || !tv.window) return;
        if (!tv.isFirstResponder) [tv becomeFirstResponder];
        Class ki = NSClassFromString(@"UIKeyboardImpl");
        id impl = [ki respondsToSelector:@selector(activeInstance)] ? [ki performSelector:@selector(activeInstance)] : nil;
        id del = [impl respondsToSelector:@selector(delegate)] ? [impl performSelector:@selector(delegate)] : nil;
        if (impl && del != tv && [impl respondsToSelector:@selector(setDelegate:)]) {
            [MVStore log:@"[câu mẫu] bàn phím vẫn gõ vào %@ → chuyển sang ô của bảng", NSStringFromClass([del class])];
            [impl performSelector:@selector(setDelegate:) withObject:tv];
        }
    });
}

+ (void)_syncEditTexts {
    for (UITextView *v in gSPEditViews) if (v.tag >= 0 && v.tag < (NSInteger)gSPEditTexts.count) gSPEditTexts[v.tag] = v.text ?: @"";
}

+ (void)_editNext {
    [self _syncEditTexts];
    [gSPEditTexts addObject:@""];
    gSPEditActive = gSPEditTexts.count - 1;
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [self _build:NO];
}

+ (void)_editRemove:(UIButton *)b {
    [self _syncEditTexts];
    if (gSPEditTexts.count <= 1 || b.tag < 0 || b.tag >= (NSInteger)gSPEditTexts.count) return;
    [gSPEditTexts removeObjectAtIndex:b.tag];
    if (gSPEditActive >= (NSInteger)gSPEditTexts.count || gSPEditActive > b.tag) gSPEditActive = MAX(0, gSPEditActive - 1);
    [self _build:NO];
}

+ (void)_editPaste {
    NSString *p = UIPasteboard.generalPasteboard.string;
    UITextView *tv = gSPEditView;
    if (!p.length || !tv) return;
    if (tv.isFirstResponder) [tv insertText:p];
    else tv.text = [(tv.text ?: @"") stringByAppendingString:p];
    [[MVSPEditDelegate shared] textViewDidChange:tv];
}

+ (void)_editClear {
    UITextView *tv = gSPEditView;
    if (!tv) return;
    tv.text = @"";
    [[MVSPEditDelegate shared] textViewDidChange:tv];
}

+ (void)_closeEditor {
    gSPEdit = -2;
    gSPEditTexts = nil;
    gSPEditViews = nil;
    UIResponder *r = gSPPrevResponder;
    [r becomeFirstResponder];   // bàn phím về lại ô đang gõ
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        gSPAdding = NO;
        [MVSnipPopup _build:NO];
    });
}

+ (void)_editCancel { [self _closeEditor]; }

+ (void)_editSave {
    [self _syncEditTexts];
    NSMutableArray *vals = [NSMutableArray array];
    for (NSString *t in gSPEditTexts) {
        NSString *v = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (v.length) [vals addObject:v];
    }
    if (vals.count) {
        if (gSPEdit >= 0 && gSPEdit < (NSInteger)gSPList.count) gSPList[gSPEdit] = vals.firstObject;
        else { [gSPList addObjectsFromArray:vals]; if (gSPSorting) gSPSel = gSPList.count - 1; }
        [self _save];
        gSPList = [[MVKeyBar snippetsForKey:gSPKey] mutableCopy] ?: gSPList;   // đọc lại (câu nhiều dòng)
    }
    [self _closeEditor];
}

// Thêm: điền sẵn chữ đang bôi đen / chữ trong ô gõ (ngắn) để lưu nhanh câu vừa viết
+ (void)_add {
    NSString *pre = @"";
    UIResponder *r = [MVKeyBar currentResponder];
    if ([r conformsToProtocol:@protocol(UITextInput)]) {
        id<UITextInput> ti = (id<UITextInput>)r;
        UITextRange *sel = ti.selectedTextRange;
        UITextRange *rg = (sel && !sel.isEmpty) ? sel : [ti textRangeFromPosition:ti.beginningOfDocument toPosition:ti.endOfDocument];
        NSString *t = rg ? [ti textInRange:rg] : nil;
        if (t.length && t.length < 400) pre = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    }
    [self _openEditor:-1 text:pre];
}

// Sửa câu đang chọn (chế độ Sắp xếp)
+ (void)_selEdit {
    if (gSPSel < 0 || gSPSel >= (NSInteger)gSPList.count) return;
    [self _openEditor:gSPSel text:gSPList[gSPSel]];
}

@end
