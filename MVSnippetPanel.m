#import "MVSnippetPanel.h"
#import "MVKeyBar.h"
#import "MVShared.h"
#import "MVSettingsController.h"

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

@implementation MVSnippetPanel

+ (void)dismiss {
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

+ (void)showSnippets:(NSArray<NSString *> *)snippets title:(NSString *)title fromView:(UIView *)anchor {
    [self dismiss];
    if (!anchor.window) return;
    UIWindow *win = [self _hostWindowFor:anchor];
    id<UICoordinateSpace> scr = win.screen.coordinateSpace ?: UIScreen.mainScreen.coordinateSpace;
    CGFloat kbTop = [win convertPoint:CGPointMake(0, [self _keyboardTopFor:anchor space:scr]) fromCoordinateSpace:scr].y;

    UIControl *back = [[UIControl alloc] initWithFrame:win.bounds];
    back.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    back.backgroundColor = [UIColor colorWithWhite:0 alpha:0.18];
    [back addTarget:self action:@selector(dismiss) forControlEvents:UIControlEventTouchDown];

    CGFloat W = win.bounds.size.width, side = 6, pad = 10, gap = 8;
    CGFloat colW = floor((W - 2 * side - 2 * pad - gap) / 2);
    UIFont *font = [UIFont systemFontOfSize:14];
    UIFont *numFont = [UIFont systemFontOfSize:11 weight:UIFontWeightSemibold];
    CGFloat bubbleH = ceil(font.lineHeight * 2) + 16;

    uint32_t panelC = MVSPColor(@"snipPanelColor", 0x222222), bubbleC = MVSPColor(@"snipBubbleColor", 0x222222);
    BOOL oneColor = [MVSPPref(@"snipAccentMode") integerValue] == 1;
    uint32_t accentC = MVSPColor(@"snipAccentColor", 0x7F77DD);
    // viền ô: sáng hơn nền ô một chút
    uint32_t edgeC = 0;
    for (int sh = 0; sh < 24; sh += 8) edgeC |= (uint32_t)MIN(255, ((bubbleC >> sh) & 0xFF) + 0x18) << sh;
    UIView *panel = [[MVSnippetPanel alloc] initWithFrame:CGRectZero];
    panel.backgroundColor = MVSPHex(panelC);
    panel.layer.cornerRadius = 18;
    panel.layer.borderWidth = 1;
    panel.layer.borderColor = MVSPHex(0x3a3a3a).CGColor;
    panel.clipsToBounds = YES;

    // tiêu đề: "Mẫu câu" + số mẫu
    UILabel *hd = [UILabel new];
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightMedium];
    NSMutableAttributedString *ht = [NSMutableAttributedString new];
    NSTextAttachment *ic = [NSTextAttachment new];
    ic.image = [[UIImage systemImageNamed:@"text.bubble" withConfiguration:cfg] imageWithTintColor:MVSPHex(0xAFA9EC) renderingMode:UIImageRenderingModeAlwaysOriginal];
    [ht appendAttributedString:[NSAttributedString attributedStringWithAttachment:ic]];
    [ht appendAttributedString:[[NSAttributedString alloc] initWithString:[@"  " stringByAppendingString:title ?: @"Mẫu câu"]
        attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold], NSForegroundColorAttributeName: MVSPHex(0xAFA9EC) }]];
    hd.attributedText = ht;
    hd.frame = CGRectMake(pad + 2, 8, W - 2 * side - 120, 24);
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
    cnt.frame = CGRectMake(W - 2 * side - pad - cw, 10, cw, 20);
    [panel addSubview:cnt];

    UIScrollView *sv = [UIScrollView new];
    sv.showsVerticalScrollIndicator = NO;
    sv.alwaysBounceVertical = NO;
    [panel addSubview:sv];

    NSUInteger n = snippets.count, half = (n + 1) / 2;
    CGFloat ys[2] = { 0, 0 };
    if (!n) {
        UILabel *e = [UILabel new];
        e.text = @"Chưa có câu mẫu · thêm ở Cài đặt › Thanh nút › Câu mẫu";
        e.font = [UIFont systemFontOfSize:13];
        e.textColor = MVSPHex(0x8e8e93);
        e.numberOfLines = 0;
        e.frame = CGRectMake(pad, 0, W - 2 * side - 2 * pad, 40);
        [sv addSubview:e];
        ys[0] = 40;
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
        // góc nhọn kiểu bong bóng chat: trái nhọn dưới-trái, phải nhọn dưới-phải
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

        UILabel *t = [UILabel new];
        // câu mẫu nhiều dòng: hiện liền 2 dòng đầu (bỏ xuống dòng / dòng trống)
        NSArray *parts = [snippets[i] componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
        NSMutableArray *keep = [NSMutableArray array];
        for (NSString *p in parts) {
            NSString *q = [p stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if (q.length) [keep addObject:q];
        }
        t.text = [keep componentsJoinedByString:@" "];
        t.font = font;
        CGFloat lum = (0.299 * ((bubbleC >> 16) & 0xFF) + 0.587 * ((bubbleC >> 8) & 0xFF) + 0.114 * (bubbleC & 0xFF)) / 255.0;
        t.textColor = MVSPHex(lum > 0.6 ? 0x1c1c1e : 0xf2f2f2);
        t.numberOfLines = 2;
        t.lineBreakMode = NSLineBreakByTruncatingTail;
        CGFloat tx = x0 + 18 + 7;
        t.frame = CGRectMake(tx, 8, colW - tx - (left ? 8 : 10), bubbleH - 16);
        t.userInteractionEnabled = NO;
        [b addSubview:t];

        [b addTarget:self action:@selector(_pick:) forControlEvents:UIControlEventTouchUpInside];
        [sv addSubview:b];
        ys[c] += bubbleH + 8;
    }
    CGFloat contentH = MAX(ys[0], ys[1]) - (n ? 8 : 0);
    sv.contentSize = CGSizeMake(W - 2 * side, contentH + pad);

    CGFloat headH = 40;
    CGFloat bottom = kbTop - 6;
    CGFloat topLimit = win.safeAreaInsets.top + 6;
    CGFloat ph = MIN(headH + contentH + pad, bottom - topLimit);
    panel.frame = CGRectMake(side, bottom - ph, W - 2 * side, ph);
    sv.frame = CGRectMake(0, headH, W - 2 * side, ph - headH);
    [back addSubview:panel];

    [win addSubview:back];
    gMVSPBackdrop = back;
    back.alpha = 0;
    panel.transform = CGAffineTransformMakeTranslation(0, 12);
    [UIView animateWithDuration:0.2 animations:^{ back.alpha = 1; panel.transform = CGAffineTransformIdentity; }];
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];

    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [NSNotificationCenter.defaultCenter addObserverForName:UIKeyboardWillHideNotification object:nil queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(__unused NSNotification *x) { [MVSnippetPanel dismiss]; }];
    });
}

+ (void)_pick:(MVSnipBubble *)b {
    NSString *s = b.snippet;
    [self dismiss];
    if (s.length) [MVKeyBar insertText:s];
}

@end
