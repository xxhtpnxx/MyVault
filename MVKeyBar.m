#import "MVKeyBar.h"
#import "MVScriptRunner.h"
#import "MVAppHost.h"

static BOOL gOn = NO, gStarted = NO;
static UIWindow *gWin;
static NSMutableArray<UIButton *> *gBtns;
static __weak UIResponder *gResp;
static void (^gOpenTab)(NSInteger);
static CGFloat gBtnH = 32;          // cao mỗi nút (Cài đặt → Cỡ nút)
#define kBarH (2 * gBtnH + 15)       // 2 hàng + lề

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

@implementation MVKeyBar

+ (void)setButtonSize:(int)idx {
    static const CGFloat hs[8] = { 32, 26, 28, 30, 34, 36, 40, 44 };
    CGFloat h = hs[idx & 7];
    if (h == gBtnH) return;
    gBtnH = h;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIFont *f = [UIFont systemFontOfSize:MAX(10, round(gBtnH * 0.38)) weight:UIFontWeightSemibold];
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:MAX(10, round(gBtnH * 0.38)) weight:UIImageSymbolWeightSemibold];
        NSArray *defs = [self _buttons];
        for (UIButton *b in gBtns) {
            b.titleLabel.font = f;
            [b setImage:[UIImage systemImageNamed:defs[b.tag][1] withConfiguration:cfg] forState:UIControlStateNormal];
        }
        if (gWin && !gWin.hidden) { CGRect fr = gWin.frame; fr.origin.y = CGRectGetMaxY(fr) - kBarH; fr.size.height = kBarH; gWin.frame = fr; }
        [self _layout];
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

+ (void)_applyColors {
    if (!gWin) return;
    gWin.rootViewController.view.backgroundColor = [self _barColor];
    for (UIButton *b in gBtns) {
        b.backgroundColor = gXBtn ? MVKBHex(gXBtn & 0xFFFFFF, 1) : (gCBtn == 3 ? UIColor.clearColor : MVKBHex(kBtnColors[gCBtn], 1));
        b.layer.borderWidth = (!gXBorder && gCBorder == 1) ? 0 : 1;
        b.layer.borderColor = (gXBorder ? MVKBHex(gXBorder & 0xFFFFFF, 1) : MVKBHex(kBorderColors[gCBorder], 1)).CGColor;
        b.tintColor = [self _textColor];
    }
}

+ (void)setOpenTab:(void (^)(NSInteger))b { gOpenTab = [b copy]; }
+ (void (^)(NSInteger))openTab { return gOpenTab; }

+ (void)setEnabled:(BOOL)on {
    gOn = on;
    if (!on) dispatch_async(dispatch_get_main_queue(), ^{ gWin.hidden = YES; });
}

+ (BOOL)isActive { return gOn && gStarted; }
+ (CGFloat)barHeight { return kBarH; }

+ (NSDictionary *)adjustKeyboardInfo:(NSDictionary *)info {
    if (!gOn || !gStarted || ![info isKindOfClass:NSDictionary.class]) return info;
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
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(_kb:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [nc addObserver:self selector:@selector(_kbHide:) name:UIKeyboardWillHideNotification object:nil];
}

+ (NSArray *)_buttons {
    // tiêu đề, icon, thao tác
    // 5 cột × 2 hàng, nút trên thẳng cột với nút dưới
    return @[@[@"L.Sử", @"clock.arrow.circlepath", @"ls"], @[@"Thích", @"star.fill", @"yt"], @[@"Kho", @"shippingbox.fill", @"kho"],
             @[@"CC", @"building.2", @"cc"], @[@"NC", @"house", @"nc"],
             @[@"Dán", @"doc.on.clipboard", @"paste"], @[@"All", @"selection.pin.in.out", @"all"], @[@"Chép", @"doc.on.doc", @"copy"],
             @[@"Xoá", @"eraser", @"clear"], @[@"Ẩn", @"keyboard.chevron.compact.down", @"hide"]];
}

+ (void)_build:(UIWindowScene *)scene {
    if (gWin) return;
    gWin = scene ? [[MVKeyBarWindow alloc] initWithWindowScene:scene] : [[MVKeyBarWindow alloc] initWithFrame:CGRectZero];
    BOOL sb = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"];
    gWin.windowLevel = sb ? UIWindowLevelAlert + 10 : UIWindowLevelStatusBar - 1;   // màn hình chính (Tìm kiếm): nằm trên lớp Spotlight
    gWin.backgroundColor = UIColor.clearColor;
    gWin.rootViewController = [UIViewController new];
    UIView *root = gWin.rootViewController.view;
    root.backgroundColor = MVKBHex(0x1c1c1e, 0.97);
    gBtns = [NSMutableArray array];
    NSInteger tag = 0;
    UIFont *f = [UIFont systemFontOfSize:MAX(10, round(gBtnH * 0.38)) weight:UIFontWeightSemibold];
    for (NSArray *b in [self _buttons]) {
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
        btn.tag = tag++;
        [btn setTitle:[@" " stringByAppendingString:b[0]] forState:UIControlStateNormal];
        [btn setImage:[UIImage systemImageNamed:b[1] withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:MAX(10, round(gBtnH * 0.38)) weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
        btn.titleLabel.font = f;
        btn.titleLabel.adjustsFontSizeToFitWidth = YES;
        btn.titleLabel.minimumScaleFactor = 0.75;
        btn.tintColor = MVKBHex(0x7CFC7C, 1);
        btn.backgroundColor = MVKBHex(0x2c2c2e, 1);
        btn.layer.cornerRadius = 8;
        btn.layer.borderWidth = 1;
        btn.layer.borderColor = MVKBHex(0x3a3a3c, 1).CGColor;
        if ([b[2] isEqualToString:@"clear"]) {      // Xoá: phải giữ lâu, tránh lỡ tay
            UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_clearHold:)];
            lp.minimumPressDuration = 0.5;
            [btn addGestureRecognizer:lp];
            [btn addTarget:self action:@selector(_clearTap) forControlEvents:UIControlEventTouchUpInside];
        } else {
            [btn addTarget:self action:@selector(_tap:) forControlEvents:UIControlEventTouchUpInside];
        }
        [root addSubview:btn];
        [gBtns addObject:btn];
    }
    [self _layout];
    [self _applyColors];
}

+ (UIWindowScene *)_scene {
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class] && s.activationState == UISceneActivationStateForegroundActive) return (UIWindowScene *)s;
    return nil;
}

+ (void)_kb:(NSNotification *)n {
    if (!gOn) return;
    CGRect end = [n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect scr = UIScreen.mainScreen.bounds;
    BOOL shown = end.size.height > 120 && end.origin.y < scr.size.height - 40 && CGRectGetMaxY(end) >= scr.size.height - 1;
    if (!shown) { [self _kbHide:n]; return; }
    [self _build:[self _scene]];
    double dur = [n.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    // khung đã được nới cao thêm kBarH (adjustKeyboardInfo): thanh nằm ở phần nới đó
    BOOL adjusted = [n.userInfo[@"MVKeyBarAdjusted"] boolValue];
    CGRect fr = CGRectMake(0, adjusted ? end.origin.y : end.origin.y - kBarH, scr.size.width, kBarH);
    if (gWin.hidden || CGRectIsEmpty(gWin.frame)) {
        gWin.frame = CGRectOffset(fr, 0, end.size.height);
        gWin.hidden = NO;
    }
    [UIView animateWithDuration:MAX(dur, 0.15) animations:^{ gWin.frame = fr; }];
    [self _layout];
}

+ (void)_kbHide:(NSNotification *)n { gWin.hidden = YES; }

+ (void)_layout {          // lưới đều: 5 cột, 2 hàng
    CGFloat W = gWin.bounds.size.width > 0 ? gWin.bounds.size.width : UIScreen.mainScreen.bounds.size.width;
    CGFloat pad = 5, gap = 5, h = gBtnH;
    CGFloat w = floor((W - 2 * pad - 4 * gap) / 5);
    CGFloat x0 = floor((W - (5 * w + 4 * gap)) / 2);
    for (NSUInteger i = 0; i < gBtns.count; i++) {
        NSUInteger col = i % 5, row = i / 5;
        gBtns[i].frame = CGRectMake(x0 + col * (w + gap), pad + row * (h + gap), w, h);
    }
}

+ (void)_clearTap { [self _flash:@"Giữ lâu nút Xoá để xoá hết chữ"]; }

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
    gResp = nil;
    [[UIApplication sharedApplication] sendAction:@selector(mvkb_capture:) to:nil from:nil forEvent:nil];
    return gResp;
}

+ (void)_flash:(NSString *)msg {
    UIView *root = gWin.rootViewController.view;
    UILabel *l = [[UILabel alloc] initWithFrame:root.bounds];
    l.backgroundColor = (gCBar == 2 && !gXBar) ? MVKBHex(0x1c1c1e, 0.9) : [self _barColor];
    l.textColor = [self _textColor];
    l.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    l.textAlignment = NSTextAlignmentCenter;
    l.text = msg;
    [root addSubview:l];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [l removeFromSuperview]; });
}

+ (NSString *)_scriptLike:(NSArray<NSString *> *)keys {
    NSArray *all = [MVScriptRunner availableScripts];
    for (NSString *k in keys) for (NSString *s in all) {
        NSString *f = [[s.lowercaseString stringByFoldingWithOptions:NSDiacriticInsensitiveSearch locale:nil] stringByReplacingOccurrencesOfString:@"đ" withString:@"d"];
        NSString *base = f.stringByDeletingPathExtension;
        if ([base isEqualToString:k] || [base hasPrefix:[k stringByAppendingString:@" "]] || [base hasPrefix:k] || [f containsString:k]) return s;
    }
    return nil;
}

+ (void)_runScript:(BOOL)cc {
    [MVAppHost prepareScripts];
    NSString *name = cc ? [self _scriptLike:@[@"cc", @"chung cu", @"chungcu", @"apartment"]]
                        : [self _scriptLike:@[@"nc", @"nguyen can", @"nguyencan", @"rental"]];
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
    if (ti && all) [ti replaceRange:all withText:out];
    else { [UIPasteboard generalPasteboard].string = out; [self _flash:@"Đã chép bài viết lại vào bộ nhớ tạm"]; }
}

+ (void)_tap:(UIButton *)b {
    NSString *act = [self _buttons][b.tag][2];
    UIApplication *app = UIApplication.sharedApplication;
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    if ([act isEqualToString:@"ls"]) { if (gOpenTab) gOpenTab(0); }
    else if ([act isEqualToString:@"yt"]) { if (gOpenTab) gOpenTab(1); }
    else if ([act isEqualToString:@"kho"]) { if (gOpenTab) gOpenTab(2); }
    else if ([act isEqualToString:@"paste"]) [app sendAction:@selector(paste:) to:nil from:nil forEvent:nil];
    else if ([act isEqualToString:@"all"]) [app sendAction:@selector(selectAll:) to:nil from:nil forEvent:nil];
    else if ([act isEqualToString:@"copy"]) { [app sendAction:@selector(copy:) to:nil from:nil forEvent:nil]; [self _flash:@"Đã chép"]; }
    else if ([act isEqualToString:@"cc"]) [self _runScript:YES];
    else if ([act isEqualToString:@"nc"]) [self _runScript:NO];
    else if ([act isEqualToString:@"hide"]) [app sendAction:@selector(resignFirstResponder) to:nil from:nil forEvent:nil];
}

@end
