#import "MVKeyBar.h"
#import "MVScriptRunner.h"
#import "MVAppHost.h"

static BOOL gOn = NO;
static UIWindow *gWin;
static UIScrollView *gScroll;
static __weak UIResponder *gResp;
static void (^gOpenTab)(NSInteger);
static const CGFloat kBarH = 40;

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

@implementation MVKeyBar

+ (void)setOpenTab:(void (^)(NSInteger))b { gOpenTab = [b copy]; }
+ (void (^)(NSInteger))openTab { return gOpenTab; }

+ (void)setEnabled:(BOOL)on {
    gOn = on;
    if (!on) dispatch_async(dispatch_get_main_queue(), ^{ gWin.hidden = YES; });
}

+ (void)start {
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(_kb:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [nc addObserver:self selector:@selector(_kbHide:) name:UIKeyboardWillHideNotification object:nil];
}

+ (NSArray *)_buttons {
    // tiêu đề, icon, thao tác
    return @[@[@"L.Sử", @"clock.arrow.circlepath", @"ls"], @[@"Thích", @"star.fill", @"yt"], @[@"Kho", @"shippingbox.fill", @"kho"],
             @[@"Dán", @"doc.on.clipboard", @"paste"], @[@"All", @"selection.pin.in.out", @"all"], @[@"S.Chép", @"doc.on.doc", @"copy"],
             @[@"CC", @"building.2", @"cc"], @[@"NC", @"house", @"nc"], @[@"Ẩn", @"keyboard.chevron.compact.down", @"hide"]];
}

+ (void)_build:(UIWindowScene *)scene {
    if (gWin) return;
    gWin = scene ? [[MVKeyBarWindow alloc] initWithWindowScene:scene] : [[MVKeyBarWindow alloc] initWithFrame:CGRectZero];
    gWin.windowLevel = UIWindowLevelStatusBar - 1;
    gWin.backgroundColor = UIColor.clearColor;
    gWin.rootViewController = [UIViewController new];
    UIView *root = gWin.rootViewController.view;
    root.backgroundColor = MVKBHex(0x1c1c1e, 0.97);
    gScroll = [[UIScrollView alloc] initWithFrame:root.bounds];
    gScroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    gScroll.showsHorizontalScrollIndicator = NO;
    gScroll.alwaysBounceHorizontal = YES;
    [root addSubview:gScroll];
    CGFloat x = 5;
    NSInteger tag = 0;
    UIFont *f = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    for (NSArray *b in [self _buttons]) {
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
        btn.tag = tag++;
        [btn setTitle:[@" " stringByAppendingString:b[0]] forState:UIControlStateNormal];
        [btn setImage:[UIImage systemImageNamed:b[1] withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightSemibold]] forState:UIControlStateNormal];
        btn.titleLabel.font = f;
        btn.tintColor = MVKBHex(0x7CFC7C, 1);
        btn.backgroundColor = MVKBHex(0x2c2c2e, 1);
        btn.layer.cornerRadius = 8;
        btn.layer.borderWidth = 1;
        btn.layer.borderColor = MVKBHex(0x3a3a3c, 1).CGColor;
        CGFloat w = ceil([btn.currentTitle sizeWithAttributes:@{ NSFontAttributeName: f }].width) + 32;
        btn.frame = CGRectMake(x, 5, w, kBarH - 10);
        [btn addTarget:self action:@selector(_tap:) forControlEvents:UIControlEventTouchUpInside];
        [gScroll addSubview:btn];
        x += w + 5;
    }
    gScroll.contentSize = CGSizeMake(x, kBarH);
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
    CGRect fr = CGRectMake(0, end.origin.y - kBarH, scr.size.width, kBarH);
    if (gWin.hidden || CGRectIsEmpty(gWin.frame)) {
        gWin.frame = CGRectOffset(fr, 0, end.size.height);
        gWin.hidden = NO;
    }
    [UIView animateWithDuration:MAX(dur, 0.15) animations:^{ gWin.frame = fr; }];
}

+ (void)_kbHide:(NSNotification *)n { gWin.hidden = YES; }

+ (UIResponder *)_responder {
    gResp = nil;
    [[UIApplication sharedApplication] sendAction:@selector(mvkb_capture:) to:nil from:nil forEvent:nil];
    return gResp;
}

+ (void)_flash:(NSString *)msg {
    UIView *root = gWin.rootViewController.view;
    UILabel *l = [[UILabel alloc] initWithFrame:root.bounds];
    l.backgroundColor = MVKBHex(0x1c1c1e, 0.97);
    l.textColor = MVKBHex(0x7CFC7C, 1);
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
