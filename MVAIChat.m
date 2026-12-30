#import "MVAIChat.h"
#import "MVToast.h"
#import "MVAIChips.h"
#import "MVAIVoice.h"
#import "MVStore.h"

extern void MVKBAIChat(NSString *orig, NSArray<NSDictionary *> *turns, NSString *cmd, void (^done)(NSString *out, NSString *warn, NSString *err));
extern NSString *MVKBAIName(void);
extern NSDictionary *MVKBAISettings(void);

// Nút lệnh: lấy bản mới hơn giữa cài đặt (SpringBoard) và bản vừa sửa trong app này
static NSArray<NSDictionary *> *MVChatLoadChips(void) {
    NSDictionary *st = MVKBAISettings();
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    NSArray *snap = MVAIChipsClean(st[@"kbAIChips"]);
    double snapT = [st[@"kbAIChipsT"] doubleValue];
    NSArray *loc = MVAIChipsClean([ud objectForKey:@"MVAIChipsLocal"]);
    double locT = [ud doubleForKey:@"MVAIChipsLocalT"];
    if (loc && (locT > snapT || !snap)) return loc;
    return snap ?: MVAIChipsDefault();
}
static void MVChatSaveChips(NSArray<NSDictionary *> *chips) {
    double now = NSDate.date.timeIntervalSince1970;
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    [ud setObject:chips forKey:@"MVAIChipsLocal"];
    [ud setDouble:now forKey:@"MVAIChipsLocalT"];
    if ([MVStore shared].isClient) [[MVStore shared] sendCommand:@{ @"op": @"setAIChips", @"chips": chips, @"t": @(now) }];
}

static NSString *const kMVAIChatCmdKey = @"MVAIChatCmd";

// Bài mẫu giọng viết: bản mới hơn giữa cài đặt (SpringBoard) và bản vừa sửa trong app này
NSArray<NSString *> *MVAIVoiceSamplesNow(void) {
    NSDictionary *st = MVKBAISettings();
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    double snapT = [st[@"aiVoiceSamplesT"] doubleValue], locT = [ud doubleForKey:@"MVAIVoiceLocalT"];
    if ([ud objectForKey:@"MVAIVoiceLocal"] && locT > snapT) return MVAIVoiceClean([ud objectForKey:@"MVAIVoiceLocal"]);
    return MVAIVoiceClean(st[@"aiVoiceSamples"]);
}
static void MVChatSaveVoice(NSArray<NSString *> *samples) {
    double now = NSDate.date.timeIntervalSince1970;
    NSUserDefaults *ud = NSUserDefaults.standardUserDefaults;
    [ud setObject:samples forKey:@"MVAIVoiceLocal"];
    [ud setDouble:now forKey:@"MVAIVoiceLocalT"];
    if ([MVStore shared].isClient) [[MVStore shared] sendCommand:@{ @"op": @"setVoiceSamples", @"samples": samples, @"t": @(now) }];
}

@interface UIViewController (MVAIVoiceClose)
- (void)mv_close;
@end

@interface MVAIChat () <UITextFieldDelegate>
@end

@implementation MVAIChat {
    NSString *_src;
    void (^_use)(NSString *);
    NSMutableArray<NSDictionary *> *_turns;     // [{cmd, out}]
    UIScrollView *_scroll;
    UIStackView *_stack;
    UIStackView *_chipRow;
    NSMutableArray<NSDictionary *> *_chipData;
    UITextField *_field;
    UIButton *_send;
    BOOL _busy;
    NSLayoutConstraint *_bottom;
    NSString *_autoCmd;
}

+ (UIViewController *)_top {
    UIWindow *win = nil;
    for (UIScene *sc in UIApplication.sharedApplication.connectedScenes) {
        if (![sc isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *w in ((UIWindowScene *)sc).windows) if (w.isKeyWindow) { win = w; break; }
        if (win) break;
    }
    UIViewController *vc = win.rootViewController;
    while (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed) vc = vc.presentedViewController;
    return vc;
}

+ (void)presentVoiceEditor {
    MVAIVoiceEditor *e = [MVAIVoiceEditor editorWithSamples:MVAIVoiceSamplesNow() save:^(NSArray<NSString *> *samples) { MVChatSaveVoice(samples); }];
    e.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:e action:@selector(mv_close)];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:e];
    UIViewController *top = [self _top];
    if (top) [top presentViewController:nav animated:YES completion:nil];
}

+ (void)presentWithSource:(NSString *)source use:(void (^)(NSString *))use {
    [self presentWithSource:source autoCmd:nil use:use];
}

+ (void)presentWithSource:(NSString *)source autoCmd:(NSString *)autoCmd use:(void (^)(NSString *))use {
    MVAIChat *c = [MVAIChat new];
    c->_autoCmd = autoCmd;
    c->_src = source ?: @"";
    c->_use = [use copy];
    c->_turns = [NSMutableArray array];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:c];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    if (@available(iOS 15.0, *)) {
        UISheetPresentationController *sh = nav.sheetPresentationController;
        sh.detents = @[ UISheetPresentationControllerDetent.largeDetent ];
        sh.prefersGrabberVisible = YES;
    }
    UIViewController *top = [self _top];
    if (!top) { [MVToast showMessage:@"Không mở được bảng AI"]; return; }
    [top presentViewController:nav animated:YES completion:nil];
}

- (UILabel *)_bubble:(NSString *)t mine:(BOOL)mine dim:(BOOL)dim {
    UILabel *l = [UILabel new];
    l.numberOfLines = dim ? 3 : 0;
    l.font = [UIFont systemFontOfSize:dim ? 12 : 14];
    l.text = t;
    l.textColor = dim ? UIColor.secondaryLabelColor : UIColor.labelColor;
    return l;
}

- (UIView *)_wrap:(UIView *)inner color:(UIColor *)bg inset:(CGFloat)left {
    UIView *box = [UIView new];
    box.backgroundColor = bg;
    box.layer.cornerRadius = 12;
    inner.translatesAutoresizingMaskIntoConstraints = NO;
    [box addSubview:inner];
    [NSLayoutConstraint activateConstraints:@[
        [inner.topAnchor constraintEqualToAnchor:box.topAnchor constant:9],
        [inner.bottomAnchor constraintEqualToAnchor:box.bottomAnchor constant:-9],
        [inner.leadingAnchor constraintEqualToAnchor:box.leadingAnchor constant:11],
        [inner.trailingAnchor constraintEqualToAnchor:box.trailingAnchor constant:-11],
    ]];
    UIView *row = [UIView new];
    box.translatesAutoresizingMaskIntoConstraints = NO;
    [row addSubview:box];
    [NSLayoutConstraint activateConstraints:@[
        [box.topAnchor constraintEqualToAnchor:row.topAnchor],
        [box.bottomAnchor constraintEqualToAnchor:row.bottomAnchor],
        [box.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:left],
        [box.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
    ]];
    return row;
}

- (UIButton *)_btn:(NSString *)t color:(UIColor *)c action:(SEL)a {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:t forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    [b setTitleColor:c forState:UIControlStateNormal];
    b.backgroundColor = [c colorWithAlphaComponent:0.13];
    b.layer.cornerRadius = 8;
    [b.heightAnchor constraintEqualToConstant:32].active = YES;
    if (a) [b addTarget:self action:a forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.title = [NSString stringWithFormat:@"💬 %@ viết tin", MVKBAIName()];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Đóng" style:UIBarButtonItemStylePlain target:self action:@selector(_close)];

    _scroll = [UIScrollView new];
    _scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    _stack = [UIStackView new];
    _stack.axis = UILayoutConstraintAxisVertical;
    _stack.spacing = 8;

    // gợi ý lệnh nhanh
    UIScrollView *chipsSV = [UIScrollView new];
    chipsSV.showsHorizontalScrollIndicator = NO;
    UIStackView *chips = [UIStackView new];
    chips.spacing = 6;
    _chipRow = chips;
    _chipData = [MVChatLoadChips() mutableCopy];
    [self _buildChips];

    _field = [UITextField new];
    _field.placeholder = @"Gõ lệnh, vd: viết như người thật đăng, ngắn gọn";
    _field.font = [UIFont systemFontOfSize:15];
    _field.backgroundColor = UIColor.secondarySystemBackgroundColor;
    _field.layer.cornerRadius = 10;
    _field.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 10)];
    _field.leftViewMode = UITextFieldViewModeAlways;
    _field.returnKeyType = UIReturnKeySend;
    _field.delegate = self;
    _field.text = [NSUserDefaults.standardUserDefaults stringForKey:kMVAIChatCmdKey] ?: @"Viết như người thật đăng, tự nhiên, đừng như tin rao";
    _send = [UIButton buttonWithType:UIButtonTypeSystem];
    [_send setTitle:@"➤" forState:UIControlStateNormal];
    _send.titleLabel.font = [UIFont systemFontOfSize:18 weight:UIFontWeightBold];
    [_send setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    _send.backgroundColor = UIColor.systemBlueColor;
    _send.layer.cornerRadius = 10;
    [_send addTarget:self action:@selector(_sendTap) forControlEvents:UIControlEventTouchUpInside];

    UIView *bar = [UIView new];
    bar.backgroundColor = UIColor.systemBackgroundColor;
    for (UIView *v in @[ _scroll, bar ]) { v.translatesAutoresizingMaskIntoConstraints = NO; [self.view addSubview:v]; }
    for (UIView *v in @[ chipsSV, _field, _send ]) { v.translatesAutoresizingMaskIntoConstraints = NO; [bar addSubview:v]; }
    chips.translatesAutoresizingMaskIntoConstraints = NO; [chipsSV addSubview:chips];
    _stack.translatesAutoresizingMaskIntoConstraints = NO; [_scroll addSubview:_stack];

    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    _bottom = [bar.bottomAnchor constraintEqualToAnchor:g.bottomAnchor];
    [NSLayoutConstraint activateConstraints:@[
        [_scroll.topAnchor constraintEqualToAnchor:g.topAnchor],
        [_scroll.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
        [_scroll.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [_scroll.bottomAnchor constraintEqualToAnchor:bar.topAnchor],
        [_stack.topAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.topAnchor constant:10],
        [_stack.bottomAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.bottomAnchor constant:-10],
        [_stack.leadingAnchor constraintEqualToAnchor:_scroll.frameLayoutGuide.leadingAnchor constant:12],
        [_stack.trailingAnchor constraintEqualToAnchor:_scroll.frameLayoutGuide.trailingAnchor constant:-12],
        [bar.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
        [bar.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        _bottom,
        [chipsSV.topAnchor constraintEqualToAnchor:bar.topAnchor constant:6],
        [chipsSV.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:12],
        [chipsSV.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor],
        [chipsSV.heightAnchor constraintEqualToConstant:32],
        [chips.topAnchor constraintEqualToAnchor:chipsSV.contentLayoutGuide.topAnchor],
        [chips.bottomAnchor constraintEqualToAnchor:chipsSV.contentLayoutGuide.bottomAnchor],
        [chips.leadingAnchor constraintEqualToAnchor:chipsSV.contentLayoutGuide.leadingAnchor],
        [chips.trailingAnchor constraintEqualToAnchor:chipsSV.contentLayoutGuide.trailingAnchor constant:-12],
        [chips.heightAnchor constraintEqualToAnchor:chipsSV.frameLayoutGuide.heightAnchor],
        [_field.topAnchor constraintEqualToAnchor:chipsSV.bottomAnchor constant:6],
        [_field.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:12],
        [_field.heightAnchor constraintEqualToConstant:42],
        [_field.bottomAnchor constraintEqualToAnchor:bar.bottomAnchor constant:-8],
        [_send.leadingAnchor constraintEqualToAnchor:_field.trailingAnchor constant:6],
        [_send.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor constant:-12],
        [_send.centerYAnchor constraintEqualToAnchor:_field.centerYAnchor],
        [_send.widthAnchor constraintEqualToConstant:44],
        [_send.heightAnchor constraintEqualToConstant:42],
    ]];

    // tin gốc (thu gọn)
    [_stack addArrangedSubview:[self _wrap:[self _bubble:[@"Tin gốc: " stringByAppendingString:_src] mine:NO dim:YES]
                                     color:UIColor.tertiarySystemFillColor inset:0]];

    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_kb:) name:UIKeyboardWillChangeFrameNotification object:nil];
    // mở ra KHÔNG tự viết: điền sẵn lệnh lần trước, bạn sửa lệnh rồi bấm ➤ (hoặc chọn nút nhanh) mới viết
    UILabel *hint = [self _bubble:@"Gõ yêu cầu ở ô dưới (lệnh lần trước đã điền sẵn) rồi bấm ➤, hoặc chọn 1 nút nhanh." mine:NO dim:NO];
    hint.font = [UIFont systemFontOfSize:12.5];
    hint.textColor = UIColor.secondaryLabelColor;
    [_stack addArrangedSubview:[self _wrap:hint color:UIColor.clearColor inset:0]];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (_autoCmd.length) { NSString *c = _autoCmd; _autoCmd = nil; [self _run:c]; return; }
    if (!_turns.count && !_busy) {
        [_field becomeFirstResponder];
        UITextPosition *end = _field.endOfDocument;
        _field.selectedTextRange = [_field textRangeFromPosition:_field.beginningOfDocument toPosition:end];   // chọn hết: gõ là thay lệnh mới
    }
}

- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }

- (void)_kb:(NSNotification *)n {
    CGRect kb = [self.view convertRect:[n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
    CGFloat over = MAX(0, CGRectGetMaxY(self.view.bounds) - self.view.safeAreaInsets.bottom - kb.origin.y);
    _bottom.constant = -over;
    [UIView animateWithDuration:0.25 animations:^{ [self.view layoutIfNeeded]; }];
}

- (void)_close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (BOOL)textFieldShouldReturn:(UITextField *)tf { [self _sendTap]; return NO; }
- (void)_sendTap { [self _run:_field.text]; }
- (void)_chip:(UIButton *)b {
    if (b.tag >= 0 && b.tag < (NSInteger)_chipData.count) [self _run:_chipData[b.tag][@"c"]];
}

- (UIButton *)_chipButton:(NSString *)title tag:(NSInteger)tag {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    b.contentEdgeInsets = UIEdgeInsetsMake(6, 11, 6, 11);
    b.layer.cornerRadius = 8;
    b.layer.borderWidth = 1;
    b.layer.borderColor = UIColor.separatorColor.CGColor;
    b.tag = tag;
    return b;
}

// Nút lệnh nhanh: chạm = gửi lệnh · giữ = sửa / xoá / đổi chỗ · ＋ thêm · ⚙︎ quản lý cả danh sách
- (void)_buildChips {
    for (UIView *v in _chipRow.arrangedSubviews.copy) { [_chipRow removeArrangedSubview:v]; [v removeFromSuperview]; }
    for (NSUInteger i = 0; i < _chipData.count; i++) {
        UIButton *b = [self _chipButton:_chipData[i][@"t"] tag:(NSInteger)i];
        [b addTarget:self action:@selector(_chip:) forControlEvents:UIControlEventTouchUpInside];
        [b addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_chipHold:)]];
        [_chipRow addArrangedSubview:b];
    }
    UIButton *add = [self _chipButton:@"＋" tag:-1];
    [add addTarget:self action:@selector(_chipAdd) forControlEvents:UIControlEventTouchUpInside];
    [_chipRow addArrangedSubview:add];
    UIButton *mg = [self _chipButton:@"⚙︎" tag:-2];
    [mg addTarget:self action:@selector(_chipManage) forControlEvents:UIControlEventTouchUpInside];
    [_chipRow addArrangedSubview:mg];
}

- (void)_chipsChanged { MVChatSaveChips([_chipData copy]); [self _buildChips]; }

- (void)_chipAdd {
    __weak typeof(self) ws = self;
    MVAIChipEditAlert(self, nil, ^(NSDictionary *chip) {
        typeof(self) s = ws; if (!s) return;
        [s->_chipData addObject:chip]; [s _chipsChanged];
    });
}

- (void)_chipManage {
    __weak typeof(self) ws = self;
    MVAIChipsEditor *e = [MVAIChipsEditor editorWithChips:[_chipData copy] save:^(NSArray<NSDictionary *> *chips) {
        typeof(self) s = ws; if (!s) return;
        s->_chipData = [chips mutableCopy]; [s _chipsChanged];
    }];
    [self.navigationController pushViewController:e animated:YES];
}

- (void)_chipHold:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    NSInteger i = g.view.tag;
    if (i < 0 || i >= (NSInteger)_chipData.count) return;
    NSDictionary *d = _chipData[i];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:d[@"t"] message:d[@"c"] preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) ws = self;
    [a addAction:[UIAlertAction actionWithTitle:@"✏️ Sửa" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        typeof(self) s = ws; if (!s) return;
        MVAIChipEditAlert(s, d, ^(NSDictionary *chip) {
            typeof(self) s2 = ws; if (!s2 || i >= (NSInteger)s2->_chipData.count) return;
            s2->_chipData[i] = chip; [s2 _chipsChanged];
        });
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"📝 Đưa lệnh vào ô gõ" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        typeof(self) s = ws; if (!s) return;
        s->_field.text = d[@"c"]; [s->_field becomeFirstResponder];
    }]];
    if (i > 0) [a addAction:[UIAlertAction actionWithTitle:@"⬅️ Đưa lên đầu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        typeof(self) s = ws; if (!s || i >= (NSInteger)s->_chipData.count) return;
        [s->_chipData removeObjectAtIndex:i]; [s->_chipData insertObject:d atIndex:0]; [s _chipsChanged];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"🗑 Xoá nút này" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        typeof(self) s = ws; if (!s || i >= (NSInteger)s->_chipData.count) return;
        [s->_chipData removeObjectAtIndex:i]; [s _chipsChanged];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = g.view;
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_scrollEnd {
    [_scroll layoutIfNeeded];
    CGFloat y = MAX(0, _scroll.contentSize.height - _scroll.bounds.size.height + _scroll.adjustedContentInset.bottom);
    [_scroll setContentOffset:CGPointMake(0, y) animated:YES];
}

- (void)_run:(NSString *)cmd {
    cmd = [cmd stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (_busy || !cmd.length) return;
    _busy = YES;
    _send.enabled = NO;
    // lệnh gõ tay ở lượt đầu: nhớ cho lần sau
    if (!_turns.count && [cmd isEqualToString:[_field.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]])
        [NSUserDefaults.standardUserDefaults setObject:cmd forKey:kMVAIChatCmdKey];
    _field.text = @"";
    [_field resignFirstResponder];
    [_stack addArrangedSubview:[self _wrap:[self _bubble:cmd mine:YES dim:NO] color:[UIColor.systemBlueColor colorWithAlphaComponent:0.16] inset:50]];
    UILabel *waitL = [self _bubble:@"Đang viết…" mine:NO dim:NO];
    waitL.textColor = UIColor.secondaryLabelColor;
    UIView *waitRow = [self _wrap:waitL color:UIColor.secondarySystemBackgroundColor inset:0];
    [_stack addArrangedSubview:waitRow];
    [self _scrollEnd];
    __weak typeof(self) ws = self;
    MVKBAIChat(_src, [_turns copy], cmd, ^(NSString *out, NSString *warn, NSString *err) {
        typeof(self) s = ws;
        if (!s) return;
        s->_busy = NO;
        s->_send.enabled = YES;
        [waitRow removeFromSuperview];
        if (!out.length) {
            UILabel *e = [s _bubble:[@"❌ " stringByAppendingString:err ?: @"AI lỗi"] mine:NO dim:NO];
            e.textColor = UIColor.systemRedColor;
            [s->_stack addArrangedSubview:[s _wrap:e color:UIColor.secondarySystemBackgroundColor inset:0]];
            [s _scrollEnd];
            return;
        }
        [s->_turns addObject:@{ @"cmd": cmd, @"out": out }];
        [s _addResult:out warn:warn];
    });
}

- (void)_addResult:(NSString *)out warn:(NSString *)warn {
    UIStackView *v = [UIStackView new];
    v.axis = UILayoutConstraintAxisVertical;
    v.spacing = 8;
    UILabel *t = [self _bubble:out mine:NO dim:NO];
    [v addArrangedSubview:t];
    if (warn.length) {
        UILabel *w = [self _bubble:[@"⚠️ " stringByAppendingString:warn] mine:NO dim:NO];
        w.font = [UIFont systemFontOfSize:12];
        w.textColor = UIColor.systemOrangeColor;
        [v addArrangedSubview:w];
    }
    UIStackView *row = [UIStackView new];
    row.spacing = 6;
    row.distribution = UIStackViewDistributionFillEqually;
    NSInteger idx = (NSInteger)_turns.count - 1;
    UIButton *cp = [self _btn:@"📋 Copy" color:UIColor.systemGrayColor action:@selector(_copy:)];
    UIButton *ag = [self _btn:@"🔁 Viết lại" color:UIColor.systemIndigoColor action:@selector(_again:)];
    UIButton *us = [self _btn:@"✅ Dán vào ô" color:UIColor.systemGreenColor action:@selector(_useTap:)];
    UIButton *st = [self _btn:@"⭐ Mẫu" color:UIColor.systemOrangeColor action:@selector(_star:)];
    cp.tag = us.tag = ag.tag = st.tag = idx;
    for (UIButton *b in @[ cp, ag, st, us ]) [row addArrangedSubview:b];
    [v addArrangedSubview:row];
    [_stack addArrangedSubview:[self _wrap:v color:UIColor.secondarySystemBackgroundColor inset:0]];
    [self _scrollEnd];
}

- (void)_copy:(UIButton *)b {
    if (b.tag < 0 || b.tag >= (NSInteger)_turns.count) return;
    UIPasteboard.generalPasteboard.string = _turns[b.tag][@"out"];
    [MVToast showMessage:@"📋 Đã chép bản này"];
}
// ⭐ lưu bản này làm bài mẫu giọng viết (giữ 5 bài mới nhất)
- (void)_star:(UIButton *)b {
    if (b.tag < 0 || b.tag >= (NSInteger)_turns.count) return;
    NSMutableArray *s = [MVAIVoiceSamplesNow() mutableCopy];
    NSString *t = _turns[b.tag][@"out"];
    if ([s containsObject:t]) { [MVToast showMessage:@"Bản này đã là bài mẫu"]; return; }
    [s addObject:t];
    while (s.count > kMVAIVoiceMax) [s removeObjectAtIndex:0];
    MVChatSaveVoice(s);
    [b setTitle:@"⭐ Đã lưu" forState:UIControlStateNormal];
    [MVToast showMessage:[NSString stringWithFormat:@"⭐ Đã lưu làm bài mẫu (%lu/%d) — AI sẽ viết theo giọng này", (unsigned long)s.count, kMVAIVoiceMax]];
}
- (void)_again:(UIButton *)b { [self _run:@"Viết lại bản khác, cùng yêu cầu trên"]; }
- (void)_useTap:(UIButton *)b {
    if (b.tag < 0 || b.tag >= (NSInteger)_turns.count) return;
    NSString *t = _turns[b.tag][@"out"];
    void (^use)(NSString *) = _use;
    [self dismissViewControllerAnimated:YES completion:^{ if (use) use(t); }];
}
@end

@implementation UIViewController (MVAIVoiceClose)
- (void)mv_close { [self dismissViewControllerAnimated:YES completion:nil]; }
@end
