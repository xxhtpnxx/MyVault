// Bàn phím CopyHTPN (app extension) — iPhone không jailbreak
// Bố cục thường: [hàng tin vừa chép] [2 hàng nút] [phím]. Kho / Thích / Mẫu / ⚙︎ thay phần nút + phím.
// Tìm kiếm / thêm câu mẫu: gõ bằng chính bàn phím vào ô riêng (không gõ vào app).
#import "KBViewController.h"
#import "KBKeysView.h"
#import "KBStore.h"
#import "kbvn.h"
#import <AudioToolbox/AudioToolbox.h>
#import <objc/message.h>

typedef NS_ENUM(NSInteger, KBMode) { KBModeNormal, KBModePanel, KBModeInput };
typedef NS_ENUM(NSInteger, KBPanel) { KBPanelKho, KBPanelThich, KBPanelMau, KBPanelSettings };
typedef NS_ENUM(NSInteger, KBInput) { KBInputSearch, KBInputSnippet };

static const CGFloat kTopH = 34, kBarRowH = 34, kPad = 2;   // 2 hàng trên (tin · nút) + 4 hàng phím = vừa chỗ iOS cho

static UIColor *KBC(uint32_t h) {
    return [UIColor colorWithRed:((h >> 16) & 0xFF) / 255.0 green:((h >> 8) & 0xFF) / 255.0 blue:(h & 0xFF) / 255.0 alpha:1];
}

// ---- tiện ích chuỗi (đếm / cắt theo ký tự ghép) ----
static NSArray<NSString *> *KBChars(NSString *s) {
    NSMutableArray *a = [NSMutableArray array];
    [s enumerateSubstringsInRange:NSMakeRange(0, s.length) options:NSStringEnumerationByComposedCharacterSequences
                       usingBlock:^(NSString *c, NSRange r, NSRange er, BOOL *stop) { [a addObject:c]; }];
    return a;
}
static BOOL KBIsLetter(NSString *c) {
    NSString *p = c.precomposedStringWithCanonicalMapping;
    return p.length == 1 && kbvn_is_letter([p characterAtIndex:0]);
}
static NSString *KBWordAtEnd(NSString *before) {   // chữ đang gõ (chỉ chữ cái)
    NSArray *cs = KBChars(before ?: @"");
    NSInteger i = (NSInteger)cs.count;
    while (i > 0 && KBIsLetter(cs[i - 1]) && (NSInteger)cs.count - i < 40) i--;
    return [[cs subarrayWithRange:NSMakeRange(i, cs.count - i)] componentsJoinedByString:@""];
}
static NSString *KBTokenAtEnd(NSString *before) {  // từ cuối (chữ + số) cho gõ tắt
    NSArray *cs = KBChars(before ?: @"");
    NSInteger i = (NSInteger)cs.count;
    while (i > 0) {
        NSString *c = cs[i - 1];
        BOOL ok = KBIsLetter(c) || [c rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet].location != NSNotFound;
        if (!ok) break;
        i--;
    }
    return [[cs subarrayWithRange:NSMakeRange(i, cs.count - i)] componentsJoinedByString:@""];
}
static NSString *KBLastWords(NSString *s, NSInteger n) {   // n từ cuối (kèm khoảng trắng sau)
    NSArray *cs = KBChars(s ?: @"");
    NSInteger i = (NSInteger)cs.count;
    for (NSInteger w = 0; w < n && i > 0; w++) {
        while (i > 0 && [cs[i - 1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length == 0) i--;
        while (i > 0 && [cs[i - 1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length > 0) i--;
    }
    return [[cs subarrayWithRange:NSMakeRange(i, cs.count - i)] componentsJoinedByString:@""];
}
static NSString *KBApplyKey(NSString *word, unichar key, NSInteger method, BOOL oldStyle) {
    uint32_t in[KBVN_MAX], out[KBVN_MAX]; int n = 0, on = 0;
    for (NSString *c in KBChars(word)) {
        NSString *p = c.precomposedStringWithCanonicalMapping;
        if (n < KBVN_MAX - 2 && p.length == 1) in[n++] = [p characterAtIndex:0];
    }
    kbvn_apply(in, n, key, (int)method, oldStyle ? 1 : 0, out, &on);
    NSMutableString *s = [NSMutableString string];
    for (int i = 0; i < on; i++) { unichar u = (unichar)out[i]; [s appendString:[NSString stringWithCharacters:&u length:1]]; }
    return s;
}

#pragma mark - Ô tin trong Kho / Thích

@interface KBRowCell : UITableViewCell
@property (nonatomic, strong) UIImageView *thumb;
@property (nonatomic, strong) UILabel *aa, *title, *sub;
@property (nonatomic, strong) UIButton *imgBtn;
@end
@implementation KBRowCell
- (instancetype)initWithStyle:(UITableViewCellStyle)s reuseIdentifier:(NSString *)r {
    if ((self = [super initWithStyle:s reuseIdentifier:r])) {
        self.backgroundColor = UIColor.clearColor;
        UIView *bg = [[UIView alloc] init];
        bg.backgroundColor = KBC(0x1a1a1d);
        bg.layer.cornerRadius = 10; bg.layer.borderWidth = 1; bg.layer.borderColor = KBC(0x2c2c30).CGColor;
        bg.tag = 7;
        [self.contentView addSubview:bg];
        _thumb = [[UIImageView alloc] init];
        _thumb.contentMode = UIViewContentModeScaleAspectFill; _thumb.clipsToBounds = YES; _thumb.layer.cornerRadius = 7;
        _thumb.backgroundColor = KBC(0x2c3440);
        [self.contentView addSubview:_thumb];
        _aa = [[UILabel alloc] init];
        _aa.text = @"Aa"; _aa.textAlignment = NSTextAlignmentCenter; _aa.textColor = KBC(0x7CF2B0);
        _aa.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
        _aa.backgroundColor = KBC(0x1d2a22); _aa.layer.cornerRadius = 7; _aa.clipsToBounds = YES;
        [self.contentView addSubview:_aa];
        _title = [[UILabel alloc] init];
        _title.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold]; _title.textColor = KBC(0xeeeeee);
        [self.contentView addSubview:_title];
        _sub = [[UILabel alloc] init];
        _sub.font = [UIFont systemFontOfSize:11]; _sub.textColor = KBC(0x8e8e93);
        [self.contentView addSubview:_sub];
        _imgBtn = [UIButton buttonWithType:UIButtonTypeSystem];
        [_imgBtn setTitle:@"Chép ảnh" forState:UIControlStateNormal];
        _imgBtn.titleLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
        _imgBtn.tintColor = KBC(0x7CF2B0);
        _imgBtn.layer.cornerRadius = 9; _imgBtn.layer.borderWidth = 1; _imgBtn.layer.borderColor = KBC(0x2f6b47).CGColor;
        [self.contentView addSubview:_imgBtn];
        UIView *sel = [[UIView alloc] init]; sel.backgroundColor = UIColor.clearColor;
        self.selectedBackgroundView = sel;
    }
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat W = self.contentView.bounds.size.width, H = self.contentView.bounds.size.height;
    [self.contentView viewWithTag:7].frame = CGRectMake(6, 3, W - 12, H - 6);
    _thumb.frame = _aa.frame = CGRectMake(13, (H - 36) / 2, 36, 36);
    CGFloat right = _imgBtn.hidden ? W - 16 : W - 92;
    _imgBtn.frame = CGRectMake(W - 86, (H - 26) / 2, 72, 26);
    _title.frame = CGRectMake(58, H / 2 - 17, right - 58, 18);
    _sub.frame = CGRectMake(58, H / 2 + 2, right - 58, 15);
}
@end

#pragma mark - Bàn phím

@interface KBViewController () <KBKeysDelegate, UITableViewDataSource, UITableViewDelegate>
@end

@implementation KBViewController {
    KBStore *_st;
    KBKeysView *_keys;
    UIView *_top;                    // hàng tin vừa chép / tiêu đề panel
    UIScrollView *_clips;
    UIView *_info;                   // dải thông báo (đè lên hàng trên)
    UILabel *_infoLbl;
    UIStackView *_infoActs;
    NSTimer *_infoTimer;
    UIScrollView *_bar;              // 1 hàng nút, vuốt ngang
    UIView *_save;                   // khung "Vừa chép: chữ + ảnh → 💾 Lưu" (đè 2 hàng trên)
    KBItem *_saveText, *_saveImgs;
    KBFolder *_saveFolder;
    UIView *_panel;                  // nội dung Kho / Thích / Mẫu / ⚙︎
    UIScrollView *_panelHead;
    UITableView *_table;
    UIScrollView *_grid;
    UIView *_inputBox;
    UILabel *_inputLbl;
    UIButton *_inputSave;
    NSLayoutConstraint *_heightC;
    UIButton *_globeBtn;

    KBMode _mode;
    KBPanel _panelKind;
    NSString *_panelFolder;          // Thích: thư mục đang chọn (nil = tất cả)
    NSInteger _snipSet;
    KBInput _inputKind;
    NSMutableString *_inputText;
    NSArray<KBItem *> *_rows;
    NSArray<KBItem *> *_searchScope;

    NSMutableArray<NSDictionary *> *_undo;
    NSString *_delRestore;
    NSString *_dragText;
    NSTimer *_pbTimer;
    NSInteger _lastCC;
    BOOL _confirmClear;
    UIImpactFeedbackGenerator *_haptic;
    UISelectionFeedbackGenerator *_selHaptic;
}

#pragma mark Vòng đời

- (void)viewDidLoad {
    [super viewDidLoad];
    _st = [KBStore shared];
    _undo = [NSMutableArray array];
    _inputText = [NSMutableString string];
    self.view.backgroundColor = KBC(0x08080a);

    _top = [[UIView alloc] init];
    [self.view addSubview:_top];
    _clips = [[UIScrollView alloc] init];
    _clips.showsHorizontalScrollIndicator = NO; _clips.alwaysBounceHorizontal = YES;
    [_top addSubview:_clips];
    _panelHead = [[UIScrollView alloc] init];
    _panelHead.showsHorizontalScrollIndicator = NO;
    _panelHead.hidden = YES;
    [_top addSubview:_panelHead];

    _info = [[UIView alloc] init];
    _info.backgroundColor = KBC(0x141417);
    _info.hidden = YES;
    _infoLbl = [[UILabel alloc] init];
    _infoLbl.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    _infoLbl.textColor = KBC(0xe8e8ea);
    _infoLbl.numberOfLines = 2;
    [_info addSubview:_infoLbl];
    _infoActs = [[UIStackView alloc] init];
    _infoActs.spacing = 6;
    [_info addSubview:_infoActs];
    [self.view addSubview:_info];

    _bar = [[UIScrollView alloc] init];
    _bar.showsHorizontalScrollIndicator = NO; _bar.alwaysBounceHorizontal = YES;
    [self.view addSubview:_bar];
    [self _buildBar];

    _keys = [[KBKeysView alloc] init];
    _keys.delegate = self;
    [self.view addSubview:_keys];

    _globeBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    [_globeBtn addTarget:self action:@selector(handleInputModeListFromView:withEvent:) forControlEvents:UIControlEventAllTouchEvents];
    [self.view addSubview:_globeBtn];

    _panel = [[UIView alloc] init];
    _panel.backgroundColor = KBC(0x0f0f11);
    _panel.hidden = YES;
    [self.view addSubview:_panel];
    _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _table.backgroundColor = UIColor.clearColor;
    _table.separatorStyle = UITableViewCellSeparatorStyleNone;
    _table.rowHeight = 56;
    _table.dataSource = self; _table.delegate = self;
    [_table registerClass:KBRowCell.class forCellReuseIdentifier:@"r"];
    [self.view addSubview:_table];
    _table.hidden = YES;
    _grid = [[UIScrollView alloc] init];
    _grid.hidden = YES;
    [_panel addSubview:_grid];

    _inputBox = [[UIView alloc] init];
    _inputBox.backgroundColor = KBC(0x16161a);
    _inputBox.hidden = YES;
    _inputLbl = [[UILabel alloc] init];
    _inputLbl.numberOfLines = 0;
    _inputLbl.font = [UIFont systemFontOfSize:14];
    _inputLbl.textColor = UIColor.whiteColor;
    [_inputBox addSubview:_inputLbl];
    _inputSave = [self _pill:@"Lưu" action:@selector(_inputSaveTap)];
    [_inputBox addSubview:_inputSave];
    UIButton *x = [self _pill:@"✕" action:@selector(_closeAll)];
    x.tag = 31;
    [_inputBox addSubview:x];
    [self.view addSubview:_inputBox];

    // bàn phím tự quyết chiều cao (cao hơn bàn phím chuẩn vì có hàng tin + 2 hàng nút)
    if ([self.inputView respondsToSelector:@selector(setAllowsSelfSizing:)]) self.inputView.allowsSelfSizing = YES;
}

- (void)_ensureHeight {
    if (!_heightC) {
        _heightC = [self.view.heightAnchor constraintEqualToConstant:[self _height]];
        _heightC.priority = UILayoutPriorityRequired - 1;
        _heightC.active = YES;
    }
    if (_heightC.constant != [self _height]) _heightC.constant = [self _height];
}

- (void)updateViewConstraints {
    [super updateViewConstraints];
    [self _ensureHeight];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self _ensureHeight];
    [_st reload];
    if (!_st.settings[@"clipRowMig"]) { _st.settings[@"clipRow"] = @NO; [_st set:@YES for:@"clipRowMig"]; }   // 1.0.6: ẩn hàng tin cho gọn (bật lại trong ⚙︎)
    [self _applySettings];
    [self _closeAll];
    [self _capture];
    [self _buildClips];
    [self _checkSave];
    [self _autoCap];
    [_pbTimer invalidate];
    __weak typeof(self) ws = self;
    _pbTimer = [NSTimer scheduledTimerWithTimeInterval:1.5 repeats:YES block:^(NSTimer *t) { [ws _poll]; }];
    if (!self.hasFullAccess) [self _info:@"Bật \"Cho phép truy cập đầy đủ\" trong Cài đặt → Bàn phím để dùng Kho và tin vừa chép" acts:nil sticky:YES];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [_pbTimer invalidate]; _pbTimer = nil;
}

- (void)textDidChange:(id<UITextInput>)textInput {
    [super textDidChange:textInput];
    [self _updateReturn];
    [self _autoCap];
}

- (void)_applySettings {
    _keys.swipeCursor = [_st boolFor:@"swipeCursor" def:YES];
    _keys.deleteDrag = [_st boolFor:@"delDrag" def:YES];
    _keys.showGlobe = self.needsInputModeSwitchKey;
    NSInteger m = [_st intFor:@"method" def:KBVN_TELEX];
    _keys.spaceLabel = m == KBVN_VNI ? @"Tiếng Việt · VNI" : @"Tiếng Việt · Telex";
    [self _updateReturn];
    _haptic = [_st boolFor:@"haptic" def:YES] && self.hasFullAccess ? [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] : nil;
    [_haptic prepare];
    _selHaptic = [UISelectionFeedbackGenerator new];
}

- (void)_updateReturn {
    NSString *r = @"↵";
    switch (self.textDocumentProxy.returnKeyType) {
        case UIReturnKeySend: r = @"Gửi"; break;
        case UIReturnKeySearch: case UIReturnKeyGoogle: case UIReturnKeyYahoo: r = @"Tìm"; break;
        case UIReturnKeyGo: r = @"Đi"; break;
        case UIReturnKeyDone: r = @"Xong"; break;
        case UIReturnKeyNext: r = @"Tiếp"; break;
        default: break;
    }
    if (![r isEqualToString:_keys.returnLabel] || _keys.showGlobe != self.needsInputModeSwitchKey) {
        _keys.returnLabel = r;
        _keys.showGlobe = self.needsInputModeSwitchKey;
        [_keys rebuild];
    } else if (!_keys.subviews.count) [_keys rebuild];
    [self.view setNeedsLayout];
}

- (void)_autoCap {
    if (_mode == KBModeInput || ![_st boolFor:@"autoCap" def:YES] || _keys.plane != 0 || _keys.shift == 2) return;
    if (self.textDocumentProxy.autocapitalizationType == UITextAutocapitalizationTypeNone) return;
    NSString *b = self.textDocumentProxy.documentContextBeforeInput ?: @"";
    NSString *t = [b stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    BOOL start = !t.length || [t hasSuffix:@"."] || [t hasSuffix:@"!"] || [t hasSuffix:@"?"] || [b hasSuffix:@"\n"];
    BOOL want = start && (!b.length || [b hasSuffix:@" "] || [b hasSuffix:@"\n"]);
    NSInteger s = want ? 1 : 0;
    if (_keys.shift != s) { _keys.shift = s; [_keys rebuild]; }
}

#pragma mark Bố cục

// iOS 26: thanh 🌐/🎤 của hệ thống đè lên đáy bàn phím (vùng an toàn dưới) → cộng thêm phần đó vào chiều cao,
// nội dung chỉ vẽ phía trên. Hàng phím cao 47 như bàn phím gốc (trước 44 + bị che → trông lùn).
// Chiều cao bàn phím (⚙︎): Thấp · Vừa · Cao · Rất cao = hàng phím 50 · 54 · 58 · 62 điểm (mặc định Cao)
#define kWantRowH ([self _wantRowH])
- (CGFloat)_wantRowH {
    NSInteger lv = MAX(0, MIN(3, [_st intFor:@"kbHeight" def:2]));
    return (CGFloat[]){ 50, 54, 58, 62 }[lv];
}
- (CGFloat)_insetTop { return self.view.safeAreaInsets.top; }
- (CGFloat)_insetBottom { return self.view.safeAreaInsets.bottom; }
// Hàng tin vừa chép: mặc định TẮT cho gọn (bật lại trong app: "Hàng tin vừa chép")
- (CGFloat)_topH { return [_st boolFor:@"clipRow" def:NO] ? kTopH : 0; }
- (CGFloat)_contentHeight {
    CGFloat keys = 4 * kWantRowH;
    if (_mode == KBModeInput) return (_inputKind == KBInputSearch ? kTopH + 150 : 84) + keys + kPad;
    return [self _topH] + kBarRowH + keys + kPad;
}
- (CGFloat)_height { return [self _contentHeight] + [self _insetTop] + [self _insetBottom]; }
- (void)viewSafeAreaInsetsDidChange {
    [super viewSafeAreaInsetsDidChange];
    [self _ensureHeight];
    [self.view setNeedsLayout];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    CGFloat W = self.view.bounds.size.width;
    if (_heightC && _heightC.constant != [self _height]) _heightC.constant = [self _height];
    // chỗ thật iOS cho (trừ thanh hệ thống trên / dưới) → co hàng phím cho vừa, không bao giờ bị che
    CGFloat avail = self.view.bounds.size.height - [self _insetTop] - [self _insetBottom];
    CGFloat T = [self _topH];
    CGFloat fixedH = _mode == KBModeInput ? (_inputKind == KBInputSearch ? kTopH + 150 : 84) + kPad : T + kBarRowH + kPad;
    CGFloat rowH = avail > 100 ? floor((avail - fixedH) / 4) : kWantRowH;
    rowH = MIN(kWantRowH + 4, rowH);
    if (fabs(rowH - [KBKeysView rowHeight]) > 0.5) { [KBKeysView setRowHeight:rowH]; [_keys setNeedsLayout]; }
    CGFloat keysH = 4 * [KBKeysView rowHeight];
    CGFloat y0 = [self _insetTop];
    _info.frame = CGRectMake(0, 0, W, kTopH);
    _infoLbl.frame = CGRectMake(12, 0, W - 24 - [_infoActs systemLayoutSizeFittingSize:UILayoutFittingCompressedSize].width - 8, kTopH);
    CGSize as = [_infoActs systemLayoutSizeFittingSize:UILayoutFittingCompressedSize];
    _infoActs.frame = CGRectMake(W - 8 - as.width, (kTopH - 28) / 2, as.width, 28);

    BOOL normal = _mode == KBModeNormal, panel = _mode == KBModePanel, input = _mode == KBModeInput;
    _top.hidden = input || (normal && T == 0);
    _bar.hidden = !normal;
    _keys.hidden = panel;
    _panel.hidden = !panel;
    _inputBox.hidden = !input;
    _clips.hidden = !normal;
    _panelHead.hidden = !panel;
    _top.frame = CGRectMake(0, 0, W, kTopH);
    _clips.frame = _top.bounds;
    _panelHead.frame = _top.bounds;
    _bar.frame = CGRectMake(0, T, W, kBarRowH);
    _save.frame = CGRectMake(0, 0, W, T + kBarRowH);
    _save.hidden = !normal || !(_saveText || _saveImgs);
    if (!_save.hidden) { [self.view bringSubviewToFront:_save]; [self _layoutSave]; }
    [self _layoutBar];
    if (input) {
        CGFloat fh = _inputKind == KBInputSearch ? kTopH : 84;
        _inputBox.frame = CGRectMake(0, 0, W, fh);
        _inputSave.hidden = _inputKind != KBInputSnippet;
        UIView *x = [_inputBox viewWithTag:31];
        x.frame = CGRectMake(W - 44, 6, 36, 28);
        _inputSave.frame = CGRectMake(W - 96, 6, 46, 28);
        CGFloat lw = W - 24 - (_inputKind == KBInputSnippet ? 104 : 52);
        _inputLbl.frame = CGRectMake(12, 4, lw, fh - 8);
        CGFloat resH = _inputKind == KBInputSearch ? 150 : 0;
        _table.hidden = _inputKind != KBInputSearch;
        _table.frame = CGRectMake(0, fh, W, resH);
        _keys.frame = CGRectMake(0, fh + resH, W, keysH);
    } else {
        _keys.frame = CGRectMake(0, T + kBarRowH, W, keysH);
        _panel.frame = CGRectMake(0, kTopH, W, T + kBarRowH + keysH + kPad - kTopH);
        BOOL list = panel && (_panelKind == KBPanelKho || _panelKind == KBPanelThich);
        _table.hidden = !list;
        _table.frame = _panel.frame;
        _grid.hidden = !panel || list;
        _grid.frame = _panel.bounds;
    }
    if (y0 > 0) for (UIView *v in @[ _info, _top, _bar, _inputBox, _table, _keys, _panel ]) v.frame = CGRectOffset(v.frame, 0, y0);
    if (y0 > 0 && _save) _save.frame = CGRectOffset(_save.frame, 0, y0);
    CGRect g = _keys.globeFrame;
    _globeBtn.hidden = _keys.hidden || CGRectIsEmpty(g);
    _globeBtn.frame = [_keys convertRect:g toView:self.view];
    [self.view bringSubviewToFront:_globeBtn];
    [self.view bringSubviewToFront:_info];
}

#pragma mark Thanh nút

- (NSArray<NSArray *> *)_barDefs {
    // Dán · Chép hết · Cắt hết luôn đứng đầu (thấy ngay, không phải vuốt)
    return @[ @[ @"paste", @"📋 Dán" ], @[ @"copy", @"⧉ Chép hết" ], @[ @"cut", @"✂︎ Cắt hết" ], @[ @"kho", @"🕘 Gần đây" ], @[ @"thich", @"★ Thích" ], @[ @"cc", @"🏢 CC" ], @[ @"nc", @"🏠 NC" ], @[ @"mau", @"💬 Mẫu" ], @[ @"undo", @"↶ Hoàn tác" ],
              @[ @"call", @"📞 Gọi" ], @[ @"find", @"🔎 Tìm" ], @[ @"clear", @"⌫ Xoá hết" ], @[ @"aa", @"Aa" ], @[ @"set", @"⚙︎" ], @[ @"hide", @"⌄ Ẩn" ] ];
}

- (UIButton *)_pill:(NSString *)title action:(SEL)sel {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:KBC(0x7CFC7C) forState:UIControlStateNormal];
    [b setTitleColor:KBC(0x3c8c3c) forState:UIControlStateHighlighted];
    b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    b.titleLabel.adjustsFontSizeToFitWidth = YES; b.titleLabel.minimumScaleFactor = 0.7;
    b.backgroundColor = KBC(0x1c1c1e);
    b.layer.borderWidth = 1; b.layer.borderColor = KBC(0x3a3a3c).CGColor;
    b.layer.shadowColor = UIColor.blackColor.CGColor; b.layer.shadowOpacity = 1; b.layer.shadowRadius = 0; b.layer.shadowOffset = CGSizeMake(0, 2);
    if (sel) [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)_buildBar {
    for (UIView *v in _bar.subviews.copy) [v removeFromSuperview];
    for (NSArray *d in [self _barDefs]) {
        UIButton *b = [self _pill:d[1] action:@selector(_barTap:)];
        b.accessibilityIdentifier = d[0];
        if ([d[0] isEqualToString:@"aa"]) {
            NSMutableArray *acts = [NSMutableArray array];
            for (NSArray *o in @[ @[ @"VIẾT HOA", @"up" ], @[ @"viết thường", @"low" ], @[ @"Viết Hoa Đầu Từ", @"title" ], @[ @"Viết hoa đầu câu", @"sent" ],
                                  @[ @"Gọn khoảng trắng & dòng thừa", @"tidy" ], @[ @"Xoá hết dòng trống", @"nolines" ] ]) {
                NSString *mode = o[1];
                __weak typeof(self) ws = self;
                [acts addObject:[UIAction actionWithTitle:o[0] image:nil identifier:nil handler:^(id _) { [ws _transform:mode]; }]];
            }
            b.menu = [UIMenu menuWithTitle:@"Đổi đoạn đang chọn (không chọn = cả ô)" children:acts];
            b.showsMenuAsPrimaryAction = YES;
            [b removeTarget:self action:@selector(_barTap:) forControlEvents:UIControlEventTouchUpInside];
        }
        [_bar addSubview:b];
    }
}

- (void)_layoutBar {
    NSArray *bs = _bar.subviews;
    if (!bs.count) return;
    CGFloat x = 6, gap = 6, h = kBarRowH - 7;
    for (UIButton *b in bs) {
        if (![b isKindOfClass:UIButton.class]) continue;
        CGFloat w = MAX(40, ceil([[b titleForState:UIControlStateNormal] sizeWithAttributes:@{ NSFontAttributeName: b.titleLabel.font }].width) + 24);
        b.frame = CGRectMake(x, 3, w, h);
        b.layer.cornerRadius = h / 2;
        x += w + gap;
    }
    _bar.contentSize = CGSizeMake(x, kBarRowH);
}

- (void)_barTap:(UIButton *)b {
    [self keysTap];
    NSString *a = b.accessibilityIdentifier;
    if ([a isEqualToString:@"kho"]) [self _openPanel:KBPanelKho folder:nil];
    else if ([a isEqualToString:@"thich"]) [self _openPanel:KBPanelThich folder:nil];
    else if ([a isEqualToString:@"mau"]) [self _openPanel:KBPanelMau folder:nil];
    else if ([a isEqualToString:@"set"]) [self _openPanel:KBPanelSettings folder:nil];
    else if ([a isEqualToString:@"cc"] || [a isEqualToString:@"nc"]) {
        NSString *want = [a isEqualToString:@"cc"] ? @"cc" : @"nc";
        KBFolder *hit = nil;
        for (KBFolder *f in _st.folders) if ([[KBStore fold:f.name] containsString:want]) { hit = f; break; }
        [self _openPanel:KBPanelThich folder:hit.uid];
    }
    else if ([a isEqualToString:@"copy"]) [self _copyAll];
    else if ([a isEqualToString:@"paste"]) [self _pasteClipboard];
    else if ([a isEqualToString:@"cut"]) {   // bàn phím không bôi đen được chữ của app → chép hết rồi xoá (Hoàn tác được)
        NSString *all = [NSString stringWithFormat:@"%@%@%@", self.textDocumentProxy.documentContextBeforeInput ?: @"", self.textDocumentProxy.selectedText ?: @"", self.textDocumentProxy.documentContextAfterInput ?: @""];
        if (!all.length) { [self _info:@"Ô đang trống" acts:nil sticky:NO]; return; }
        [self _copyAll];
        [self _doClear];
        [self _info:@"✂︎ Đã cắt hết · bấm ↶ Hoàn tác để lấy lại" acts:nil sticky:NO];
    }
    else if ([a isEqualToString:@"undo"]) [self _doUndo];
    else if ([a isEqualToString:@"call"]) [self _call];
    else if ([a isEqualToString:@"find"]) { _searchScope = nil; [self _openInput:KBInputSearch]; }
    else if ([a isEqualToString:@"clear"]) [self _clearAll];
    else if ([a isEqualToString:@"hide"]) [self dismissKeyboard];
}

#pragma mark Dải thông báo

- (void)_info:(NSString *)text acts:(NSArray<NSArray *> *)acts sticky:(BOOL)sticky {
    [_infoTimer invalidate];
    _infoLbl.text = text;
    for (UIView *v in _infoActs.arrangedSubviews.copy) [v removeFromSuperview];
    for (NSArray *a in acts) {
        UIButton *b = [self _pill:a[0] action:@selector(_infoAct:)];
        objc_setAssociatedObject(b, "blk", a[1], OBJC_ASSOCIATION_COPY_NONATOMIC);
        [b.widthAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
        b.contentEdgeInsets = UIEdgeInsetsMake(0, 10, 0, 10);
        b.layer.cornerRadius = 14;
        [_infoActs addArrangedSubview:b];
    }
    _info.hidden = NO;
    [self.view setNeedsLayout];
    if (!sticky) {
        __weak typeof(self) ws = self;
        _infoTimer = [NSTimer scheduledTimerWithTimeInterval:acts.count ? 6 : 2.4 repeats:NO block:^(NSTimer *t) { [ws _hideInfo]; }];
    }
}
- (void)_infoAct:(UIButton *)b {
    void (^blk)(void) = objc_getAssociatedObject(b, "blk");
    [self _hideInfo];
    if (blk) blk();
}
- (void)_hideInfo { [_infoTimer invalidate]; _info.hidden = YES; _confirmClear = NO; }

#pragma mark Hàng tin vừa chép

- (void)_capture {
    if (!self.hasFullAccess) return;
    if ([_st captureClipboard]) { [self _buildClips]; [self _checkSave]; }
    _lastCC = UIPasteboard.generalPasteboard.changeCount;
}

#pragma mark Khung lưu nhanh (vừa chép chữ + ảnh → 1 chạm Lưu)

static NSMutableSet<NSString *> *gKBSaveSkip;   // tin đã bấm ✕ (không hỏi lại)

- (void)_checkSave {
    if (!gKBSaveSkip) gKBSaveSkip = [NSMutableSet set];
    KBItem *t = nil, *i = nil;
    NSArray<KBItem *> *h = [_st history];
    for (KBItem *it in h) {
        if (-[it.date timeIntervalSinceNow] > 600) break;   // chỉ tin chép trong 10 phút
        if ([gKBSaveSkip containsObject:it.uid]) continue;
        if (it.images.count) { if (!i) i = it; }
        else if (it.text.length > 20 && !t) t = it;           // chữ ngắn (số điện thoại, 1 từ) không hỏi lưu
        if (t && i) break;
    }
    // khung chỉ hiện khi tin MỚI NHẤT là một trong hai (vừa chép xong)
    KBItem *newest = h.firstObject;
    if (!newest || (newest != t && newest != i)) t = i = nil;
    _saveText = t; _saveImgs = i;
    _saveFolder = t ? [_st suggestFolderForText:t.text] : nil;
    if (!_saveFolder) { NSString *last = _st.settings[@"lastSaveFolder"]; if (last) _saveFolder = [_st folderWithID:last]; }
    [self _buildSave];
    [self.view setNeedsLayout];
}

- (void)_buildSave {
    [_save removeFromSuperview]; _save = nil;
    if (!_saveText && !_saveImgs) return;
    _save = [[UIView alloc] init];
    _save.backgroundColor = KBC(0x08080a);
    UIView *box = [[UIView alloc] init];
    box.backgroundColor = KBC(0x15291c); box.layer.cornerRadius = 11; box.layer.borderWidth = 1; box.layer.borderColor = KBC(0x2f6b40).CGColor;
    box.tag = 1;
    [_save addSubview:box];
    UIImageView *th = [[UIImageView alloc] init];
    th.contentMode = UIViewContentModeScaleAspectFill; th.clipsToBounds = YES; th.layer.cornerRadius = 7;
    th.backgroundColor = KBC(0x1d2a22); th.tag = 2;
    if (_saveImgs.images.count) th.image = [_st thumbNamed:_saveImgs.images.firstObject];
    else { UILabel *aa = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 48, 48)]; aa.text = @"Aa"; aa.textAlignment = NSTextAlignmentCenter; aa.textColor = KBC(0x7CF2B0); aa.font = [UIFont boldSystemFontOfSize:15]; [th addSubview:aa]; }
    [box addSubview:th];
    UILabel *l = [[UILabel alloc] init];
    l.numberOfLines = 3; l.tag = 3;
    NSMutableAttributedString *a = [[NSMutableAttributedString alloc] init];
    NSString *what = _saveText && _saveImgs ? [NSString stringWithFormat:@"Vừa chép: chữ + %lu ảnh", (unsigned long)_saveImgs.images.count]
                   : _saveImgs ? [NSString stringWithFormat:@"Vừa chép: %lu ảnh", (unsigned long)_saveImgs.images.count] : @"Vừa chép: chữ";
    [a appendAttributedString:[[NSAttributedString alloc] initWithString:[what stringByAppendingString:@"\n"] attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:12 weight:UIFontWeightBold], NSForegroundColorAttributeName: KBC(0x9fe3a8) }]];
    NSString *first = (_saveText ?: _saveImgs).title ?: @"";
    [a appendAttributedString:[[NSAttributedString alloc] initWithString:[first stringByAppendingString:@"\n"] attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:12], NSForegroundColorAttributeName: KBC(0xd8eedf) }]];
    [a appendAttributedString:[[NSAttributedString alloc] initWithString:_saveFolder ? @"Vào: " : @"Chưa chọn thư mục" attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:12], NSForegroundColorAttributeName: KBC(0x9aa59e) }]];
    if (_saveFolder) [a appendAttributedString:[[NSAttributedString alloc] initWithString:_saveFolder.name ?: @"" attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:12 weight:UIFontWeightBold], NSForegroundColorAttributeName: KBC(0x9fe3a8) }]];
    l.attributedText = a;
    [box addSubview:l];
    UIButton *sv = [UIButton buttonWithType:UIButtonTypeCustom];
    [sv setTitle:_saveText && _saveImgs ? @"💾 Lưu" : _saveImgs ? @"💾 Lưu ảnh" : @"💾 Lưu chữ" forState:UIControlStateNormal];
    sv.titleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightSemibold];
    sv.backgroundColor = KBC(0x2f8f4a); sv.layer.cornerRadius = 8; sv.tag = 4;
    [sv addTarget:self action:@selector(_saveTap) forControlEvents:UIControlEventTouchUpInside];
    [box addSubview:sv];
    UIButton *fm = [UIButton buttonWithType:UIButtonTypeCustom];
    [fm setTitle:@"▾" forState:UIControlStateNormal];
    fm.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
    fm.backgroundColor = KBC(0x2c2c33); fm.layer.cornerRadius = 8; fm.tag = 5;
    fm.menu = [self _saveFolderMenu];
    fm.showsMenuAsPrimaryAction = YES;
    [box addSubview:fm];
    UIButton *x = [UIButton buttonWithType:UIButtonTypeCustom];
    [x setTitle:@"✕" forState:UIControlStateNormal];
    [x setTitleColor:KBC(0x9aa59e) forState:UIControlStateNormal];
    x.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold]; x.tag = 6;
    [x addTarget:self action:@selector(_saveSkip) forControlEvents:UIControlEventTouchUpInside];
    [box addSubview:x];
    [self.view addSubview:_save];
}

- (void)_layoutSave {
    if (!_save) return;
    CGFloat W = _save.bounds.size.width, H = _save.bounds.size.height;
    UIView *box = [_save viewWithTag:1];
    BOOL slim = H < 50;   // chỉ 1 hàng (tắt hàng tin): khung gọn 1 dòng
    box.frame = slim ? CGRectMake(4, 2, W - 8, H - 4) : CGRectMake(6, 4, W - 12, H - 8);
    CGFloat bw = box.bounds.size.width, bh = box.bounds.size.height;
    CGFloat ts = slim ? bh - 6 : 48;
    [box viewWithTag:2].frame = CGRectMake(slim ? 3 : 7, (bh - ts) / 2, ts, ts);
    UIButton *x = [box viewWithTag:6], *fm = [box viewWithTag:5], *sv = [box viewWithTag:4];
    CGFloat bhh = slim ? bh - 6 : 32;
    x.frame = slim ? CGRectMake(bw - 24, (bh - 20) / 2, 22, 20) : CGRectMake(bw - 24, 2, 22, 20);
    fm.frame = CGRectMake((slim ? CGRectGetMinX(x.frame) - 4 : bw - 8) - 30, (bh - bhh) / 2 + (slim ? 0 : 4), 30, bhh);
    CGFloat svw = ceil([[sv titleForState:UIControlStateNormal] sizeWithAttributes:@{ NSFontAttributeName: sv.titleLabel.font }].width) + 20;
    sv.frame = CGRectMake(CGRectGetMinX(fm.frame) - 6 - svw, (bh - bhh) / 2 + (slim ? 0 : 4), svw, bhh);
    UILabel *l = [box viewWithTag:3];
    l.numberOfLines = slim ? 1 : 3;
    l.frame = CGRectMake(ts + (slim ? 8 : 14), slim ? 0 : 2, CGRectGetMinX(sv.frame) - ts - (slim ? 12 : 18), slim ? bh : bh - 4);
}

- (UIMenu *)_saveFolderMenu {
    __weak typeof(self) ws = self;
    NSMutableArray *kids = [NSMutableArray array];
    for (KBFolder *f in _st.folders) {
        UIAction *a = [UIAction actionWithTitle:f.name image:[UIImage systemImageNamed:@"folder"] identifier:nil handler:^(id _) {
            __strong typeof(ws) s = ws; if (!s) return;
            s->_saveFolder = f; [s _saveTap];
        }];
        if (f == _saveFolder) a.state = UIMenuElementStateOn;
        [kids addObject:a];
    }
    if (!kids.count) [kids addObject:[UIAction actionWithTitle:@"Chưa có thư mục · tạo trong app CopyHTPN-KB" image:nil identifier:nil handler:^(id _) {}]];
    return [UIMenu menuWithTitle:@"Lưu vào thư mục" children:kids];
}

- (void)_saveTap {
    [self keysTap];
    if (!_saveFolder) {   // chưa biết thư mục: mở danh sách chọn
        [self _info:@"Bấm ▾ để chọn thư mục lưu" acts:nil sticky:NO];
        return;
    }
    KBItem *n = [_st mergeText:_saveText images:_saveImgs folder:_saveFolder.uid];
    [_st set:_saveFolder.uid for:@"lastSaveFolder"];
    NSString *name = _saveFolder.name ?: @"";
    _saveText = _saveImgs = nil;
    [self _buildSave];
    [self _buildClips];
    [self.view setNeedsLayout];
    [self _info:[NSString stringWithFormat:@"★ Đã lưu%@ vào %@", n.images.count ? [NSString stringWithFormat:@" (%lu ảnh)", (unsigned long)n.images.count] : @"", name] acts:nil sticky:NO];
}

- (void)_saveSkip {
    [self keysTap];
    if (_saveText.uid) [gKBSaveSkip addObject:_saveText.uid];
    if (_saveImgs.uid) [gKBSaveSkip addObject:_saveImgs.uid];
    _saveText = _saveImgs = nil;
    [self _buildSave];
    [self.view setNeedsLayout];
}
- (void)_poll {
    if (!self.hasFullAccess || UIPasteboard.generalPasteboard.changeCount == _lastCC) return;
    [self _capture];
}

- (UIButton *)_chipFor:(KBItem *)it {
    UIButton *c = [UIButton buttonWithType:UIButtonTypeCustom];
    CAGradientLayer *bg = [CAGradientLayer layer];
    bg.colors = @[(id)KBC(0x29292c).CGColor, (id)KBC(0x141416).CGColor];
    bg.cornerRadius = 9; bg.borderWidth = 1; bg.borderColor = KBC(0x3b3b3f).CGColor;
    [c.layer insertSublayer:bg atIndex:0];
    c.layer.cornerRadius = 9;
    c.layer.shadowColor = UIColor.blackColor.CGColor; c.layer.shadowOpacity = 1; c.layer.shadowRadius = 0; c.layer.shadowOffset = CGSizeMake(0, 2);
    CGFloat ch = kTopH - 10, th = ch - 8;
    UIView *icon;
    if (it.images.count) {
        UIImageView *iv = [[UIImageView alloc] initWithImage:[_st thumbNamed:it.images.firstObject]];
        iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; iv.layer.cornerRadius = 6;
        iv.backgroundColor = KBC(0x2c3440);
        icon = iv;
    } else {
        UILabel *aa = [[UILabel alloc] init];
        aa.text = @"Aa"; aa.textAlignment = NSTextAlignmentCenter; aa.textColor = KBC(0x7CF2B0);
        aa.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightBold];
        aa.backgroundColor = KBC(0x1d2a22); aa.layer.cornerRadius = 6; aa.clipsToBounds = YES;
        icon = aa;
    }
    icon.frame = CGRectMake(4, 4, th, th);
    icon.userInteractionEnabled = NO;
    [c addSubview:icon];
    NSString *t = it.title;
    if (it.images.count && it.text.length) t = [NSString stringWithFormat:@"%lu ảnh · %@", (unsigned long)it.images.count, t];
    UIFont *f = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    CGFloat tw = MIN(ceil([t sizeWithAttributes:@{ NSFontAttributeName: f }].width), 130);
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(th + 10, 0, tw, ch)];
    l.text = t; l.font = f; l.textColor = KBC(0xe8e8ea); l.userInteractionEnabled = NO;
    [c addSubview:l];
    c.frame = CGRectMake(0, 5, th + 10 + tw + 10, ch);
    bg.frame = c.bounds;
    [c addTarget:self action:@selector(_chipTap:) forControlEvents:UIControlEventTouchUpInside];
    objc_setAssociatedObject(c, "item", it, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    c.menu = [self _menuFor:it];
    c.showsMenuAsPrimaryAction = NO;   // nhấn giữ: menu
    return c;
}

- (void)_buildClips {
    for (UIView *v in _clips.subviews.copy) [v removeFromSuperview];
    if (![_st boolFor:@"clipRow" def:NO]) return;
    CGFloat x = 6;
    NSArray *h = [_st history];
    for (NSUInteger i = 0; i < MIN((NSUInteger)15, h.count); i++) {
        UIButton *c = [self _chipFor:h[i]];
        c.frame = CGRectOffset(c.frame, x, 0);
        [_clips addSubview:c];
        x += c.frame.size.width + 6;
    }
    if (!h.count) {
        UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(12, 0, 360, kTopH)];
        l.text = @"Chép chữ / ảnh ở app bất kỳ, tin sẽ hiện ở đây";
        l.font = [UIFont systemFontOfSize:12]; l.textColor = KBC(0x6e6e73);
        [_clips addSubview:l];
    }
    _clips.contentSize = CGSizeMake(x + 4, kTopH);
    _clips.contentOffset = CGPointZero;
}

- (void)_chipTap:(UIButton *)b {
    [self keysTap];
    [self _pasteItem:objc_getAssociatedObject(b, "item")];
}

- (UIMenu *)_menuFor:(KBItem *)it {
    __weak typeof(self) ws = self;
    NSMutableArray *kids = [NSMutableArray array];
    if (it.text.length) [kids addObject:[UIAction actionWithTitle:@"Dán chữ" image:[UIImage systemImageNamed:@"text.insert"] identifier:nil handler:^(id _) { [ws _insert:it.text]; }]];
    if (it.images.count) [kids addObject:[UIAction actionWithTitle:[NSString stringWithFormat:@"Chép %lu ảnh", (unsigned long)it.images.count] image:[UIImage systemImageNamed:@"photo.on.rectangle"] identifier:nil handler:^(id _) { [ws _copyImages:it]; }]];
    if (it.text.length) [kids addObject:[UIAction actionWithTitle:@"Chép chữ" image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(id _) {
        UIPasteboard.generalPasteboard.string = it.text; [ws _ownCopy]; [ws _info:@"📋 Đã chép chữ" acts:nil sticky:NO];
    }]];
    NSMutableArray *fs = [NSMutableArray array];
    for (KBFolder *f in _st.folders) {
        UIAction *a = [UIAction actionWithTitle:f.name image:[UIImage systemImageNamed:@"folder"] identifier:nil handler:^(id _) {
            [ws.st moveItem:it toFolder:f.uid]; [ws _refreshAll]; [ws _info:[@"★ Đã lưu vào " stringByAppendingString:f.name] acts:nil sticky:NO];
        }];
        if ([it.folder isEqualToString:f.uid]) a.state = UIMenuElementStateOn;
        [fs addObject:a];
    }
    if (it.folder) [fs addObject:[UIAction actionWithTitle:@"Trả về Lịch sử" image:[UIImage systemImageNamed:@"clock"] identifier:nil handler:^(id _) {
        [ws.st moveItem:it toFolder:nil]; [ws _refreshAll];
    }]];
    [kids addObject:[UIMenu menuWithTitle:@"★ Lưu vào thư mục" image:[UIImage systemImageNamed:@"star"] identifier:nil options:0 children:fs]];
    UIAction *del = [UIAction actionWithTitle:@"Xoá" image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(id _) { [ws.st deleteItem:it]; [ws _refreshAll]; }];
    del.attributes = UIMenuElementAttributesDestructive;
    [kids addObject:del];
    NSString *t = it.text.length > 160 ? [[it.text substringToIndex:160] stringByAppendingString:@"…"] : it.text;
    return [UIMenu menuWithTitle:t ?: @"" children:kids];
}

- (KBStore *)st { return _st; }

- (void)_refreshAll {
    [self _buildClips];
    if (_mode == KBModePanel) [self _openPanel:_panelKind folder:_panelFolder];
    if (_mode == KBModeInput && _inputKind == KBInputSearch) [self _updateSearch];
}

#pragma mark Dán / chép

- (void)_ownCopy { [_st markPasteboardSeen]; _lastCC = UIPasteboard.generalPasteboard.changeCount; }

- (void)_insert:(NSString *)t {
    if (!t.length) return;
    [self.textDocumentProxy insertText:t];
    [_undo addObject:@{ @"ins": t, @"del": @"" }];
}

- (void)_copyImages:(KBItem *)it {
    NSMutableArray *imgs = [NSMutableArray array];
    for (NSString *n in it.images) { UIImage *im = [_st imageNamed:n]; if (im) [imgs addObject:im]; }
    if (!imgs.count) return;
    UIPasteboard.generalPasteboard.images = imgs;
    [self _ownCopy];
    [self _info:[NSString stringWithFormat:@"📋 Đã chép %lu ảnh: nhấn giữ ô nhập → Dán", (unsigned long)imgs.count] acts:nil sticky:NO];
}

- (void)_pasteItem:(KBItem *)it {
    if (!it) return;
    if (it.text.length) [self _insert:it.text];
    if (it.images.count) [self _copyImages:it];
}

- (void)_pasteClipboard {
    UIPasteboard *pb = UIPasteboard.generalPasteboard;
    if (pb.hasStrings && pb.string.length) { [self _insert:pb.string]; return; }
    if (pb.hasImages) { [self _info:@"Bộ nhớ tạm là ảnh: nhấn giữ ô nhập → Dán" acts:nil sticky:NO]; return; }
    [self _info:@"Bộ nhớ tạm đang trống" acts:nil sticky:NO];
}

- (void)_copyAll {
    NSString *sel = self.textDocumentProxy.selectedText;
    NSString *t = sel.length ? sel : [NSString stringWithFormat:@"%@%@", self.textDocumentProxy.documentContextBeforeInput ?: @"", self.textDocumentProxy.documentContextAfterInput ?: @""];
    if (!t.length) { [self _info:@"Ô đang trống" acts:nil sticky:NO]; return; }
    UIPasteboard.generalPasteboard.string = t;
    [self _ownCopy];
    [self _info:[NSString stringWithFormat:@"📋 Đã chép %lu ký tự", (unsigned long)KBChars(t).count] acts:nil sticky:NO];
}

- (void)_deleteChars:(NSInteger)n {
    for (NSInteger i = 0; i < n; i++) [self.textDocumentProxy deleteBackward];
}

// xoá hết: đưa con trỏ về cuối rồi xoá (bấm 2 lần để chắc chắn)
- (void)_clearAll {
    if (!_confirmClear) {
        [self _info:@"Xoá hết chữ trong ô?" acts:@[ @[ @"Xoá hết", ^{ [self _doClear]; } ] ] sticky:NO];
        _confirmClear = YES;
        return;
    }
    [self _doClear];
}
- (void)_doClear {
    _confirmClear = NO;
    id<UITextDocumentProxy> p = self.textDocumentProxy;
    NSString *after = p.documentContextAfterInput ?: @"";
    if (after.length) [p adjustTextPositionByCharacterOffset:(NSInteger)after.length];
    __weak typeof(self) ws = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.06 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSMutableString *gone = [NSMutableString string];
        for (int round = 0; round < 6; round++) {
            NSString *b = ws.textDocumentProxy.documentContextBeforeInput ?: @"";
            if (!b.length) break;
            [gone insertString:b atIndex:0];
            [ws _deleteChars:(NSInteger)KBChars(b).count];
        }
        if (gone.length) [ws.undoStack addObject:@{ @"ins": @"", @"del": gone }];
    });
}
- (NSMutableArray *)undoStack { return _undo; }

- (void)_doUndo {
    NSDictionary *u = _undo.lastObject;
    if (!u) { [self _info:@"Không còn gì để hoàn tác" acts:nil sticky:NO]; return; }
    [_undo removeLastObject];
    [self _deleteChars:(NSInteger)KBChars(u[@"ins"]).count];
    if ([u[@"del"] length]) [self.textDocumentProxy insertText:u[@"del"]];
}

#pragma mark Aa

- (void)_transform:(NSString *)mode {
    id<UITextDocumentProxy> p = self.textDocumentProxy;
    NSString *sel = p.selectedText;
    if (sel.length) {
        NSString *o = [KBStore transform:sel mode:mode];
        [p insertText:o];   // thay đoạn đang chọn
        [_undo addObject:@{ @"ins": o, @"del": sel }];
        [self _info:@"Đã đổi đoạn đang chọn" acts:nil sticky:NO];
        return;
    }
    NSString *after = p.documentContextAfterInput ?: @"";
    if (after.length) [p adjustTextPositionByCharacterOffset:(NSInteger)after.length];
    __weak typeof(self) ws = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.06 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSString *b = ws.textDocumentProxy.documentContextBeforeInput ?: @"";
        if (!b.length) { [ws _info:@"Ô đang trống" acts:nil sticky:NO]; return; }
        NSString *o = [KBStore transform:b mode:mode];
        if ([o isEqualToString:b]) { [ws _info:@"Không có gì để đổi" acts:nil sticky:NO]; return; }
        [ws _deleteChars:(NSInteger)KBChars(b).count];
        [ws.textDocumentProxy insertText:o];
        [ws.undoStack addObject:@{ @"ins": o, @"del": b }];
        [ws _info:@"Đã đổi cả ô" acts:nil sticky:NO];
    });
}

#pragma mark Gọi

- (BOOL)_openURL:(NSURL *)url {
    SEL s1 = NSSelectorFromString(@"openURL:options:completionHandler:");
    for (UIResponder *r = self; r; r = r.nextResponder) {
        if ([r isKindOfClass:UIApplication.class] && [r respondsToSelector:s1]) {
            ((void (*)(id, SEL, id, id, id))objc_msgSend)(r, s1, url, @{}, nil);
            return YES;
        }
    }
    return NO;
}

- (void)_dial:(NSString *)num {
    NSURL *u = [NSURL URLWithString:[@"tel:" stringByAppendingString:num]];
    if (![self _openURL:u]) {
        UIPasteboard.generalPasteboard.string = num;
        [self _ownCopy];
        [self _info:[NSString stringWithFormat:@"📞 Đã chép %@: mở app Điện thoại để gọi (bàn phím không tự gọi được)", num] acts:nil sticky:NO];
    }
}

- (void)_call {
    KBItem *it = nil;
    for (KBItem *x in [_st history]) if (x.text.length) { it = x; break; }
    NSArray *ph = [KBStore phonesIn:it.text];
    if (!ph.count) { [self _info:@"Tin chữ mới nhất không có SĐT" acts:nil sticky:NO]; return; }
    if (ph.count == 1) { [self _dial:ph.firstObject]; return; }
    NSMutableArray *acts = [NSMutableArray array];
    for (NSString *p in [ph subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)3, ph.count))]) {
        __weak typeof(self) ws = self;
        [acts addObject:@[ p, ^{ [ws _dial:p]; } ]];
    }
    [self _info:@"📞 Gọi số nào?" acts:acts sticky:NO];
}

#pragma mark Panel Kho / Thích / Mẫu / ⚙︎

- (void)_closeAll {
    _mode = KBModeNormal;
    [_inputText setString:@""];
    [self _hideInfo];
    if (!self.hasFullAccess) [self _info:@"Bật \"Cho phép truy cập đầy đủ\" trong Cài đặt → Bàn phím để dùng Kho và tin vừa chép" acts:nil sticky:YES];
    [self.view setNeedsLayout];
}

- (UIButton *)_tab:(NSString *)title on:(BOOL)on action:(SEL)sel tag:(NSInteger)tag {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setTitle:title forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:12 weight:on ? UIFontWeightSemibold : UIFontWeightRegular];
    [b setTitleColor:on ? KBC(0x7CF2B0) : KBC(0xbbbbbb) forState:UIControlStateNormal];
    b.backgroundColor = on ? KBC(0x13261b) : KBC(0x1f1f22);
    b.layer.borderWidth = 1; b.layer.borderColor = (on ? KBC(0x2f6b47) : KBC(0x333336)).CGColor;
    b.contentEdgeInsets = UIEdgeInsetsMake(0, 12, 0, 12);
    [b sizeToFit];
    b.frame = CGRectMake(0, 6, MAX(b.frame.size.width, 44), kTopH - 12);
    b.layer.cornerRadius = (kTopH - 12) / 2;
    b.tag = tag;
    if (sel) [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)_setHead:(NSArray<UIButton *> *)tabs {
    for (UIView *v in _panelHead.subviews.copy) [v removeFromSuperview];
    CGFloat x = 6;
    NSMutableArray *all = [tabs mutableCopy];
    if (_panelKind == KBPanelKho || _panelKind == KBPanelThich) [all addObject:[self _tab:@"🔎" on:NO action:@selector(_panelSearch) tag:0]];
    [all addObject:[self _tab:@"⌨︎ Phím" on:NO action:@selector(_closeAll) tag:0]];
    for (UIButton *b in all) { b.frame = CGRectOffset(b.frame, x - b.frame.origin.x, 0); [_panelHead addSubview:b]; x += b.frame.size.width + 6; }
    _panelHead.contentSize = CGSizeMake(x, kTopH);
}

- (void)_openPanel:(KBPanel)kind folder:(NSString *)fid {
    [_st reload];
    _mode = KBModePanel;
    _panelKind = kind;
    _panelFolder = fid;
    [self _hideInfo];
    if (kind == KBPanelKho) {
        _rows = [_st history];
        [self _setHead:@[ [self _tab:[NSString stringWithFormat:@"🕘 Lịch sử · %lu", (unsigned long)_rows.count] on:YES action:nil tag:0] ]];
        [_table reloadData];
    } else if (kind == KBPanelThich) {
        _rows = [_st itemsInFolder:fid];
        NSMutableArray *tabs = [NSMutableArray arrayWithObject:[self _tab:@"Tất cả" on:fid == nil action:@selector(_folderTab:) tag:-1]];
        for (NSUInteger i = 0; i < _st.folders.count; i++)
            [tabs addObject:[self _tab:_st.folders[i].name on:[fid isEqualToString:_st.folders[i].uid] action:@selector(_folderTab:) tag:(NSInteger)i]];
        [self _setHead:tabs];
        [_table reloadData];
    } else if (kind == KBPanelMau) {
        NSMutableArray *tabs = [NSMutableArray array];
        for (NSUInteger i = 0; i < 4; i++) [tabs addObject:[self _tab:_st.snipNames[i] on:(NSInteger)i == _snipSet action:@selector(_snipTab:) tag:(NSInteger)i]];
        [self _setHead:tabs];
        [self _buildSnips];
    } else {
        [self _setHead:@[ [self _tab:@"⚙︎ Cài đặt bàn phím" on:YES action:nil tag:0] ]];
        [self _buildSettings];
    }
    if ((kind == KBPanelKho || kind == KBPanelThich) && !_rows.count)
        [self _info:kind == KBPanelKho ? @"Lịch sử trống: chép chữ / ảnh ở app bất kỳ" : @"Chưa có tin trong thư mục: nhấn giữ 1 tin → ★ Lưu vào thư mục" acts:nil sticky:NO];
    [self.view setNeedsLayout];
    [_table setContentOffset:CGPointZero animated:NO];
}

- (void)_folderTab:(UIButton *)b {
    NSString *fid = b.tag >= 0 && b.tag < (NSInteger)_st.folders.count ? _st.folders[b.tag].uid : nil;
    [self _openPanel:KBPanelThich folder:fid];
}
- (void)_snipTab:(UIButton *)b { _snipSet = b.tag; [self _openPanel:KBPanelMau folder:nil]; }
- (void)_panelSearch { _searchScope = _rows; [self _openInput:KBInputSearch]; }

// ---- Mẫu câu ----
- (void)_buildSnips {
    for (UIView *v in _grid.subviews.copy) [v removeFromSuperview];
    CGFloat W = self.view.bounds.size.width, gap = 6, cw = (W - 14 - gap) / 2, y = 6;
    NSArray *list = _st.snippets[_snipSet];
    NSMutableArray *all = [list mutableCopy];
    [all addObject:@"＋ Thêm câu mẫu"];
    for (NSUInteger i = 0; i < all.count; i++) {
        BOOL add = i == all.count - 1;
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        b.backgroundColor = add ? KBC(0x13261b) : KBC(0x1a1a1d);
        b.layer.cornerRadius = 9; b.layer.borderWidth = 1; b.layer.borderColor = (add ? KBC(0x2f6b47) : KBC(0x2c2c30)).CGColor;
        b.titleLabel.numberOfLines = 3;
        b.titleLabel.font = [UIFont systemFontOfSize:12.5];
        b.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        b.contentEdgeInsets = UIEdgeInsetsMake(6, 9, 6, 9);
        [b setTitle:[all[i] stringByReplacingOccurrencesOfString:@"\n" withString:@" ⏎ "] forState:UIControlStateNormal];
        [b setTitleColor:add ? KBC(0x7CF2B0) : KBC(0xdddddd) forState:UIControlStateNormal];
        b.tag = add ? -1 : (NSInteger)i;
        [b addTarget:self action:@selector(_snipTap:) forControlEvents:UIControlEventTouchUpInside];
        if (!add) {
            __weak typeof(self) ws = self;
            NSInteger idx = (NSInteger)i, set = _snipSet;
            UIAction *del = [UIAction actionWithTitle:@"Xoá câu này" image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(id _) {
                [ws.st.snippets[set] removeObjectAtIndex:idx]; [ws.st save]; [ws _buildSnips];
            }];
            del.attributes = UIMenuElementAttributesDestructive;
            b.menu = [UIMenu menuWithTitle:@"" children:@[ del ]];
        }
        NSUInteger c = i % 2;
        b.frame = CGRectMake(7 + c * (cw + gap), y, cw, 58);
        if (c == 1) y += 58 + gap;
        [_grid addSubview:b];
    }
    _grid.contentSize = CGSizeMake(W, y + (all.count % 2 ? 58 + gap : 0) + 6);
}
- (void)_snipTap:(UIButton *)b {
    [self keysTap];
    if (b.tag < 0) { [self _openInput:KBInputSnippet]; return; }
    [self _insert:_st.snippets[_snipSet][b.tag]];
    [self _closeAll];
}

// ---- ⚙︎ ----
- (void)_buildSettings {
    for (UIView *v in _grid.subviews.copy) [v removeFromSuperview];
    CGFloat W = self.view.bounds.size.width, y = 4;
    UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[ @"Telex", @"VNI" ]];
    seg.selectedSegmentIndex = [_st intFor:@"method" def:KBVN_TELEX];
    [seg addTarget:self action:@selector(_setMethod:) forControlEvents:UIControlEventValueChanged];
    seg.frame = CGRectMake(12, y + 6, W - 24, 30);
    seg.selectedSegmentTintColor = KBC(0x2f6b47);
    [seg setTitleTextAttributes:@{ NSForegroundColorAttributeName: UIColor.whiteColor } forState:UIControlStateNormal];
    [_grid addSubview:seg];
    y += 42;
    UILabel *hl = [[UILabel alloc] initWithFrame:CGRectMake(14, y, 120, 34)];
    hl.text = @"Chiều cao"; hl.textColor = KBC(0xe8e8ea); hl.font = [UIFont systemFontOfSize:13.5];
    [_grid addSubview:hl];
    UISegmentedControl *hs = [[UISegmentedControl alloc] initWithItems:@[ @"Thấp", @"Vừa", @"Cao", @"Rất cao" ]];
    hs.selectedSegmentIndex = MAX(0, MIN(3, [_st intFor:@"kbHeight" def:2]));
    [hs addTarget:self action:@selector(_setHeight:) forControlEvents:UIControlEventValueChanged];
    hs.frame = CGRectMake(100, y + 3, W - 112, 28);
    hs.selectedSegmentTintColor = KBC(0x2f6b47);
    [hs setTitleTextAttributes:@{ NSForegroundColorAttributeName: UIColor.whiteColor } forState:UIControlStateNormal];
    [_grid addSubview:hs];
    y += 40;
    NSArray *rows = @[ @[ @"oldStyle", @"Dấu kiểu cũ (hòa, thủy)", @NO ], @[ @"autoCap", @"Tự viết hoa đầu câu", @YES ],
                       @[ @"swipeCursor", @"Vuốt trên phím để di con trỏ", @YES ], @[ @"delDrag", @"Giữ ⌫ kéo trái để xoá từng từ", @YES ],
                       @[ @"clipRow", @"Hàng tin vừa chép", @NO ], @[ @"haptic", @"Rung nhẹ khi gõ", @YES ], @[ @"sound", @"Tiếng phím", @NO ] ];
    for (NSArray *r in rows) {
        UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(14, y, W - 90, 36)];
        l.text = r[1]; l.textColor = KBC(0xe8e8ea); l.font = [UIFont systemFontOfSize:13.5];
        [_grid addSubview:l];
        UISwitch *s = [[UISwitch alloc] init];
        s.on = [_st boolFor:r[0] def:[r[2] boolValue]];
        s.onTintColor = KBC(0x2f9e5f);
        s.accessibilityIdentifier = r[0];
        [s addTarget:self action:@selector(_setSwitch:) forControlEvents:UIControlEventValueChanged];
        s.frame = CGRectMake(W - 14 - 51, y + 2.5, 51, 31);
        [_grid addSubview:s];
        y += 38;
    }
    UILabel *n = [[UILabel alloc] initWithFrame:CGRectMake(14, y + 4, W - 28, 44)];
    n.numberOfLines = 2; n.font = [UIFont systemFontOfSize:11.5]; n.textColor = KBC(0x8e8e93);
    n.text = self.hasFullAccess ? (_st.sharedContainer ? @"✓ Đã bật truy cập đầy đủ · dữ liệu dùng chung với app CopyHTPN" : @"⚠︎ Không dùng chung dữ liệu với app (thiếu App Group khi ký app)")
                                : @"⚠︎ Chưa bật \"Cho phép truy cập đầy đủ\": Cài đặt → Ứng dụng → CopyHTPN → Bàn phím";
    [_grid addSubview:n];
    _grid.contentSize = CGSizeMake(W, y + 56);
}
- (void)_setHeight:(UISegmentedControl *)s {
    [_st set:@(s.selectedSegmentIndex) for:@"kbHeight"];
    [self _ensureHeight];
    [self.view setNeedsLayout];
    [self _info:@"Đổi chiều cao · đóng ⚙︎ để xem phím" acts:nil sticky:NO];
}
- (void)_setMethod:(UISegmentedControl *)s { [_st set:@(s.selectedSegmentIndex) for:@"method"]; [self _applySettings]; [_keys rebuild]; }
- (void)_setSwitch:(UISwitch *)s {
    [_st set:@(s.on) for:s.accessibilityIdentifier];
    [self _applySettings];
    [self _buildClips];
}

#pragma mark Ô nhập riêng (tìm / thêm câu)

- (void)_openInput:(KBInput)kind {
    _mode = KBModeInput;
    _inputKind = kind;
    [_inputText setString:@""];
    [self _hideInfo];
    if (_keys.plane != 0) { _keys.plane = 0; }
    _keys.shift = kind == KBInputSnippet ? 1 : 0;
    [_keys rebuild];
    [self _renderInput];
    if (kind == KBInputSearch) [self _updateSearch];
    [self.view setNeedsLayout];
}

- (void)_renderInput {
    BOOL empty = !_inputText.length;
    NSString *ph = _inputKind == KBInputSearch ? @"🔎 Gõ để tìm (không cần dấu)…" : @"Gõ câu mẫu mới (↵ = xuống dòng)…";
    NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:empty ? ph : _inputText
        attributes:@{ NSForegroundColorAttributeName: empty ? KBC(0x6e6e73) : UIColor.whiteColor, NSFontAttributeName: [UIFont systemFontOfSize:14] }];
    [a appendAttributedString:[[NSAttributedString alloc] initWithString:@"|" attributes:@{ NSForegroundColorAttributeName: KBC(0x7CF2B0) }]];
    _inputLbl.attributedText = a;
}

- (void)_inputType:(NSString *)c {
    unichar u = c.length == 1 ? [c characterAtIndex:0] : 0;
    NSInteger m = [_st intFor:@"method" def:KBVN_TELEX];
    BOOL vn = u && u < 128 && (isalpha(u) || (m == KBVN_VNI && isdigit(u)));
    if (vn) {
        NSString *w = KBWordAtEnd(_inputText);
        NSString *nw = KBApplyKey(w, u, m, [_st boolFor:@"oldStyle" def:NO]);
        [_inputText replaceCharactersInRange:NSMakeRange(_inputText.length - w.length, w.length) withString:nw];
    } else [_inputText appendString:c];
    [self _renderInput];
    if (_inputKind == KBInputSearch) [self _updateSearch];
}

- (void)_updateSearch {
    NSArray *scope = _searchScope ?: [_st.items sortedArrayUsingComparator:^NSComparisonResult(KBItem *x, KBItem *y) { return [y.date compare:x.date]; }];
    _rows = _inputText.length ? [_st search:_inputText in:scope] : scope;
    [_table reloadData];
}

- (void)_inputSaveTap {
    NSString *t = [_inputText stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (t.length) { [_st.snippets[_snipSet] addObject:t]; [_st save]; }
    [self _openPanel:KBPanelMau folder:nil];
}

#pragma mark Bảng tin

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_rows.count; }

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    KBRowCell *c = [tv dequeueReusableCellWithIdentifier:@"r" forIndexPath:ip];
    KBItem *it = _rows[ip.row];
    c.title.text = it.title;
    NSString *when = [NSDateFormatter localizedStringFromDate:it.date dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterShortStyle];
    NSString *fn = it.folder ? [_st folderWithID:it.folder].name : @"Lịch sử";
    c.sub.text = it.images.count ? [NSString stringWithFormat:@"%lu ảnh · %@ · %@", (unsigned long)it.images.count, fn ?: @"", when]
                                 : [NSString stringWithFormat:@"Chữ · %@ · %@", fn ?: @"", when];
    BOOL img = it.images.count > 0;
    c.thumb.hidden = !img; c.aa.hidden = img;
    c.thumb.image = img ? [_st thumbNamed:it.images.firstObject] : nil;
    c.imgBtn.hidden = !img;
    c.imgBtn.tag = ip.row;
    [c.imgBtn removeTarget:nil action:NULL forControlEvents:UIControlEventAllEvents];
    [c.imgBtn addTarget:self action:@selector(_rowImg:) forControlEvents:UIControlEventTouchUpInside];
    [c setNeedsLayout];
    return c;
}

- (void)_rowImg:(UIButton *)b { if (b.tag < (NSInteger)_rows.count) [self _copyImages:_rows[b.tag]]; }

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:NO];
    KBItem *it = _rows[ip.row];
    [self keysTap];
    [self _closeAll];
    [self _pasteItem:it];
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tv contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)ip point:(CGPoint)p {
    KBItem *it = _rows[ip.row];
    __weak typeof(self) ws = self;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray *s) { return [ws _menuFor:it]; }];
}

#pragma mark KBKeysDelegate

- (void)keysTap {
    [_haptic impactOccurred];
    if ([_st boolFor:@"sound" def:NO]) AudioServicesPlaySystemSound(1104);
}

- (void)keysType:(NSString *)c {
    [self _hideInfoIfTransient];
    if (_mode == KBModeInput) { [self _inputType:c]; return; }
    unichar u = c.length == 1 ? [c characterAtIndex:0] : 0;
    NSInteger m = [_st intFor:@"method" def:KBVN_TELEX];
    BOOL vn = u < 128 && u && (isalpha(u) || (m == KBVN_VNI && isdigit(u)));
    if (!vn) {
        if ([@".,!?" containsString:c]) [self _expandShortcut];
        [self.textDocumentProxy insertText:c];
        return;
    }
    NSString *before = self.textDocumentProxy.documentContextBeforeInput ?: @"";
    NSString *w = KBWordAtEnd(before);
    NSString *nw = KBApplyKey(w, u, m, [_st boolFor:@"oldStyle" def:NO]);
    // chỉ thay phần khác nhau ở cuối
    NSArray *a = KBChars(w), *b = KBChars(nw);
    NSUInteger p = 0;
    while (p < a.count && p < b.count && [a[p] isEqualToString:b[p]]) p++;
    [self _deleteChars:(NSInteger)(a.count - p)];
    NSString *tail = [[b subarrayWithRange:NSMakeRange(p, b.count - p)] componentsJoinedByString:@""];
    if (tail.length) [self.textDocumentProxy insertText:tail];
}

- (void)_hideInfoIfTransient { if (_infoTimer.isValid && !_confirmClear) [self _hideInfo]; }

// gõ tắt: từ cuối khớp → thay bằng câu đầy đủ
- (BOOL)_expandShortcut {
    if (!_st.shortcuts.count) return NO;
    NSString *tok = KBTokenAtEnd(self.textDocumentProxy.documentContextBeforeInput ?: @"");
    if (!tok.length) return NO;
    NSString *full = _st.shortcuts[tok.lowercaseString] ?: _st.shortcuts[[KBStore fold:tok]];
    if (!full.length) return NO;
    [self _deleteChars:(NSInteger)KBChars(tok).count];
    [self.textDocumentProxy insertText:full];
    [_undo addObject:@{ @"ins": full, @"del": tok }];
    [self _info:[NSString stringWithFormat:@"✂︎ %@ → %@", tok, full] acts:@[ @[ @"Huỷ", ^{ [self _doUndo]; } ] ] sticky:NO];
    return YES;
}

- (void)keysSpace {
    if (_mode == KBModeInput) { [_inputText appendString:@" "]; [self _renderInput]; if (_inputKind == KBInputSearch) [self _updateSearch]; return; }
    BOOL ex = [self _expandShortcut];
    NSString *b = self.textDocumentProxy.documentContextBeforeInput ?: @"";
    if (!(ex && ([b hasSuffix:@" "] || [b hasSuffix:@"\n"]))) [self.textDocumentProxy insertText:@" "];
    [self _autoCap];
}

- (void)keysReturn {
    if (_mode == KBModeInput) {
        if (_inputKind == KBInputSnippet) { [_inputText appendString:@"\n"]; [self _renderInput]; }
        else if (_rows.count) [self tableView:_table didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
        return;
    }
    [self _expandShortcut];
    [self.textDocumentProxy insertText:@"\n"];
    [self _autoCap];
}

- (void)keysDeleteOnce {
    if (_mode == KBModeInput) {
        if (_inputText.length) {
            NSRange r = [_inputText rangeOfComposedCharacterSequenceAtIndex:_inputText.length - 1];
            [_inputText deleteCharactersInRange:r];
        }
        [self _renderInput];
        if (_inputKind == KBInputSearch) [self _updateSearch];
        return;
    }
    NSString *b = self.textDocumentProxy.documentContextBeforeInput ?: @"";
    _delRestore = b.length ? KBChars(b).lastObject : nil;
    [self.textDocumentProxy deleteBackward];
    [self _autoCap];
}

- (void)keysDeleteWordOnce {
    if (_mode == KBModeInput) { [self keysDeleteOnce]; return; }
    NSString *w = KBLastWords(self.textDocumentProxy.documentContextBeforeInput ?: @"", 1);
    [self _deleteChars:MAX((NSInteger)1, (NSInteger)KBChars(w).count)];
}

- (void)keysDeleteDragBegan {
    if (_mode == KBModeInput) return;
    if (_delRestore.length) [self.textDocumentProxy insertText:_delRestore];   // trả lại ký tự xoá lúc chạm
    _delRestore = nil;
    [_selHaptic prepare];
    [self _info:@"⌫ Kéo sang trái để chọn từ cần xoá" acts:nil sticky:YES];
}

- (void)keysDeleteDragWords:(NSInteger)n {
    if (_mode == KBModeInput) return;
    [_selHaptic selectionChanged];
    if (n <= 0) { _dragText = nil; [self _info:@"Thả tay để huỷ" acts:nil sticky:YES]; return; }
    _dragText = KBLastWords(self.textDocumentProxy.documentContextBeforeInput ?: @"", n);
    NSString *show = [_dragText stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    show = [show stringByReplacingOccurrencesOfString:@"\n" withString:@" ⏎ "];
    if (show.length > 60) show = [@"…" stringByAppendingString:[show substringFromIndex:show.length - 60]];
    [self _info:[NSString stringWithFormat:@"⌫ Thả tay để xoá %ld từ: «%@»", (long)n, show] acts:nil sticky:YES];
}

- (void)keysDeleteDragEnd:(NSInteger)n {
    [self _hideInfo];
    if (_mode == KBModeInput || n <= 0 || !_dragText.length) { _dragText = nil; return; }
    [self _deleteChars:(NSInteger)KBChars(_dragText).count];
    [_undo addObject:@{ @"ins": @"", @"del": _dragText }];
    _dragText = nil;
    [self _autoCap];
}

- (void)keysCursorX:(NSInteger)dx y:(NSInteger)dy {
    if (_mode == KBModeInput) return;
    id<UITextDocumentProxy> p = self.textDocumentProxy;
    if (dx) [p adjustTextPositionByCharacterOffset:dx];
    if (dy) {
        // lên / xuống dòng: tính theo chữ quanh con trỏ (giữ cột)
        NSString *b = p.documentContextBeforeInput ?: @"", *a = p.documentContextAfterInput ?: @"";
        NSRange nl = [b rangeOfString:@"\n" options:NSBackwardsSearch];
        NSInteger col = nl.location == NSNotFound ? (NSInteger)b.length : (NSInteger)(b.length - nl.location - 1);
        NSInteger off = 0;
        if (dy < 0 && nl.location != NSNotFound) {
            NSString *head = [b substringToIndex:nl.location];
            NSRange nl2 = [head rangeOfString:@"\n" options:NSBackwardsSearch];
            NSInteger prevLen = nl2.location == NSNotFound ? (NSInteger)head.length : (NSInteger)(head.length - nl2.location - 1);
            off = -(col + 1 + MAX(0, prevLen - col));
        } else if (dy > 0) {
            NSRange n1 = [a rangeOfString:@"\n"];
            if (n1.location != NSNotFound) {
                NSString *rest = [a substringFromIndex:n1.location + 1];
                NSRange n2 = [rest rangeOfString:@"\n"];
                NSInteger nextLen = n2.location == NSNotFound ? (NSInteger)rest.length : (NSInteger)n2.location;
                off = (NSInteger)n1.location + 1 + MIN(col, nextLen);
            }
        }
        if (off) [p adjustTextPositionByCharacterOffset:off];
    }
    [_selHaptic selectionChanged];
}

- (void)keysCursorEnd { [self _autoCap]; }
- (void)keysShiftChanged { }
- (void)keysPlaneChanged { [self.view setNeedsLayout]; }

@end
