#import "MVColorSheet.h"

@interface MVColorSheet ()
@property (nonatomic, copy) NSString *titleText;
@property (nonatomic, copy) void (^done)(NSString *hex);
@end

@implementation MVColorSheet {
    CGFloat _h, _s, _b;
    UIView *_preview;
    UILabel *_hexLabel;
    UISlider *_hue, *_sat, *_bri;
}

static UIColor *MVCSColor(unsigned int x) {
    return [UIColor colorWithRed:((x >> 16) & 0xFF) / 255.0 green:((x >> 8) & 0xFF) / 255.0 blue:(x & 0xFF) / 255.0 alpha:1];
}

// dải màu: tông giao diện (băng giá, xanh da trời, đỏ, xanh #00696A…) + màu tươi + xám
static NSArray<NSNumber *> *MVCSPalette(void) {
    return @[ @0x9EE7FF, @0x6CB8FF, @0x3D7BFF, @0x0A7C7D, @0x00696A, @0x14C8C0, @0x5CC9D1, @0x7DD3C0,
              @0x3BE05A, @0xA3E635, @0xD4FF3A, @0xF5C02E, @0xFFB938, @0xFF8A2A, @0xFF6B6B, @0xE0262E,
              @0xFF4D8D, @0xF5B8D0, @0xC9A6FF, @0xB58CFF, @0x8AB4FF, @0xFFC38A, @0xE8C766, @0xD4AF37,
              @0xFFFFFF, @0xECECEF, @0xC7C7CC, @0x9C9CA8, @0x5C5C61, @0x444447, @0x3A3A3C, @0x2C2C2E, @0x1C1C1E, @0x000000 ];
}

+ (void)presentFrom:(UIViewController *)host title:(NSString *)title hex:(NSString *)hex onDone:(void (^)(NSString *))done {
    MVColorSheet *vc = [MVColorSheet new];
    vc.titleText = title;
    vc.done = done;
    unsigned int x = 0;
    NSString *h = [[hex ?: @"" stringByReplacingOccurrencesOfString:@"#" withString:@""] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    BOOL has = h.length == 6 && [[NSScanner scannerWithString:h] scanHexInt:&x];
    [vc _setColor:(has ? MVCSColor(x) : MVCSColor(0x9EE7FF))];
    vc.modalPresentationStyle = UIModalPresentationPageSheet;
    if (@available(iOS 15.0, *)) {
        UISheetPresentationController *sp = vc.sheetPresentationController;
        sp.detents = @[ UISheetPresentationControllerDetent.mediumDetent, UISheetPresentationControllerDetent.largeDetent ];
        sp.prefersGrabberVisible = YES;
    }
    [host presentViewController:vc animated:YES completion:nil];
}

- (void)_setColor:(UIColor *)c {
    CGFloat a = 1;
    if (![c getHue:&_h saturation:&_s brightness:&_b alpha:&a]) { _h = 0; _s = 0; _b = 0.5; }
}

- (UIColor *)_color { return [UIColor colorWithHue:_h saturation:_s brightness:_b alpha:1]; }

- (NSString *)_hex {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [[self _color] getRed:&r green:&g blue:&b alpha:&a];
    return [NSString stringWithFormat:@"%02X%02X%02X", (int)lround(MIN(MAX(r, 0), 1) * 255), (int)lround(MIN(MAX(g, 0), 1) * 255), (int)lround(MIN(MAX(b, 0), 1) * 255)];
}

// thanh trượt có rãnh tô dải màu
static UIImage *MVCSTrack(NSArray<UIColor *> *cols, CGFloat w) {
    CGSize sz = CGSizeMake(MAX(w, 40), 12);
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:sz];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, sz.width, sz.height) cornerRadius:6];
        [p addClip];
        NSMutableArray *cg = [NSMutableArray array];
        for (UIColor *c in cols) [cg addObject:(id)c.CGColor];
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGGradientRef gr = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)cg, NULL);
        CGContextDrawLinearGradient(ctx.CGContext, gr, CGPointZero, CGPointMake(sz.width, 0), 0);
        CGGradientRelease(gr);
        CGColorSpaceRelease(cs);
        [[UIColor colorWithWhite:1 alpha:0.25] setStroke];
        p.lineWidth = 1;
        [p stroke];
    }];
}

static UIImage *MVCSThumb(void) {
    static UIImage *img;
    if (img) return img;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(28, 28)];
    img = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextSetShadowWithColor(ctx.CGContext, CGSizeMake(0, 1), 3, [UIColor colorWithWhite:0 alpha:0.6].CGColor);
        [UIColor.whiteColor setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(3, 3, 22, 22)] fill];
    }];
    return img;
}

- (UISlider *)_slider:(SEL)act {
    UISlider *s = [UISlider new];
    s.minimumValue = 0; s.maximumValue = 1;
    [s setThumbImage:MVCSThumb() forState:UIControlStateNormal];
    [s addTarget:self action:act forControlEvents:UIControlEventValueChanged];
    s.translatesAutoresizingMaskIntoConstraints = NO;
    return s;
}

- (UILabel *)_caption:(NSString *)t {
    UILabel *l = [UILabel new];
    l.text = t;
    l.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    l.textColor = [UIColor colorWithWhite:0.62 alpha:1];
    return l;
}

- (UIButton *)_btn:(NSString *)t fill:(UIColor *)fill text:(UIColor *)tc act:(SEL)act {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:t forState:UIControlStateNormal];
    [b setTitleColor:tc forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    b.backgroundColor = fill;
    b.layer.cornerRadius = 10;
    b.layer.cornerCurve = kCACornerCurveContinuous;
    b.layer.borderWidth = 1;
    b.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.12].CGColor;
    [b.heightAnchor constraintEqualToConstant:42].active = YES;
    [b addTarget:self action:act forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = [UIColor colorWithRed:0.11 green:0.11 blue:0.12 alpha:1];

    UILabel *title = [UILabel new];
    title.text = self.titleText.length ? self.titleText : @"Chọn màu";
    title.font = [UIFont systemFontOfSize:17 weight:UIFontWeightBold];
    title.textColor = UIColor.whiteColor;
    title.numberOfLines = 2;

    // xem trước + mã màu (chạm mã = nhập tay)
    _preview = [UIView new];
    _preview.layer.cornerRadius = 12;
    _preview.layer.cornerCurve = kCACornerCurveContinuous;
    _preview.layer.borderWidth = 1;
    _preview.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.2].CGColor;
    [_preview.widthAnchor constraintEqualToConstant:64].active = YES;
    [_preview.heightAnchor constraintEqualToConstant:44].active = YES;
    _hexLabel = [UILabel new];
    _hexLabel.font = [UIFont monospacedSystemFontOfSize:17 weight:UIFontWeightSemibold];
    _hexLabel.textColor = UIColor.whiteColor;
    _hexLabel.userInteractionEnabled = YES;
    [_hexLabel addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_typeHex)]];
    UILabel *hint = [self _caption:@"chạm mã để nhập"];
    UIStackView *hexCol = [[UIStackView alloc] initWithArrangedSubviews:@[ _hexLabel, hint ]];
    hexCol.axis = UILayoutConstraintAxisVertical;
    hexCol.spacing = 1;
    UIStackView *head = [[UIStackView alloc] initWithArrangedSubviews:@[ _preview, hexCol ]];
    head.spacing = 12;
    head.alignment = UIStackViewAlignmentCenter;

    // dải màu: 2 hàng cuộn ngang
    UIScrollView *sv = [UIScrollView new];
    sv.showsHorizontalScrollIndicator = NO;
    sv.translatesAutoresizingMaskIntoConstraints = NO;
    UIStackView *rows = [UIStackView new];
    rows.axis = UILayoutConstraintAxisVertical;
    rows.spacing = 8;
    rows.translatesAutoresizingMaskIntoConstraints = NO;
    NSArray *pal = MVCSPalette();
    NSUInteger half = (pal.count + 1) / 2;
    for (NSUInteger r = 0; r < 2; r++) {
        UIStackView *row = [UIStackView new];
        row.spacing = 8;
        for (NSUInteger k = r * half; k < MIN(pal.count, (r + 1) * half); k++) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
            b.backgroundColor = MVCSColor([pal[k] unsignedIntValue]);
            b.layer.cornerRadius = 15;
            b.layer.borderWidth = 1;
            b.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.25].CGColor;
            b.tag = (NSInteger)[pal[k] unsignedIntValue];
            [b.widthAnchor constraintEqualToConstant:30].active = YES;
            [b.heightAnchor constraintEqualToConstant:30].active = YES;
            [b addTarget:self action:@selector(_swatch:) forControlEvents:UIControlEventTouchUpInside];
            [row addArrangedSubview:b];
        }
        [rows addArrangedSubview:row];
    }
    [sv addSubview:rows];
    [NSLayoutConstraint activateConstraints:@[
        [rows.leadingAnchor constraintEqualToAnchor:sv.contentLayoutGuide.leadingAnchor],
        [rows.trailingAnchor constraintEqualToAnchor:sv.contentLayoutGuide.trailingAnchor],
        [rows.topAnchor constraintEqualToAnchor:sv.contentLayoutGuide.topAnchor],
        [rows.bottomAnchor constraintEqualToAnchor:sv.contentLayoutGuide.bottomAnchor],
        [rows.heightAnchor constraintEqualToAnchor:sv.frameLayoutGuide.heightAnchor],
        [sv.heightAnchor constraintEqualToConstant:68],
    ]];

    _hue = [self _slider:@selector(_slid)];
    _sat = [self _slider:@selector(_slid)];
    _bri = [self _slider:@selector(_slid)];

    UIButton *cancel = [self _btn:@"Huỷ" fill:[UIColor colorWithWhite:0.2 alpha:1] text:UIColor.whiteColor act:@selector(_cancel)];
    UIButton *clear = [self _btn:@"Bỏ màu" fill:[UIColor colorWithWhite:0.2 alpha:1] text:[UIColor colorWithRed:1 green:0.42 blue:0.42 alpha:1] act:@selector(_clear)];
    UIButton *save = [self _btn:@"Lưu" fill:[UIColor colorWithRed:0.04 green:0.49 blue:0.49 alpha:1] text:UIColor.whiteColor act:@selector(_save)];
    UIStackView *btns = [[UIStackView alloc] initWithArrangedSubviews:@[ cancel, clear, save ]];
    btns.spacing = 8;
    btns.distribution = UIStackViewDistributionFillEqually;

    UIStackView *st = [[UIStackView alloc] initWithArrangedSubviews:@[ title, head, [self _caption:@"Dải màu"], sv,
                                                                       [self _caption:@"Thanh màu"], _hue, [self _caption:@"Đậm / nhạt"], _sat,
                                                                       [self _caption:@"Sáng / tối"], _bri, btns ]];
    st.axis = UILayoutConstraintAxisVertical;
    st.spacing = 8;
    [st setCustomSpacing:14 afterView:head];
    [st setCustomSpacing:14 afterView:sv];
    [st setCustomSpacing:14 afterView:_hue];
    [st setCustomSpacing:14 afterView:_sat];
    [st setCustomSpacing:20 afterView:_bri];
    st.translatesAutoresizingMaskIntoConstraints = NO;
    UIScrollView *outer = [UIScrollView new];
    outer.translatesAutoresizingMaskIntoConstraints = NO;
    outer.alwaysBounceVertical = YES;
    [outer addSubview:st];
    [self.view addSubview:outer];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [outer.topAnchor constraintEqualToAnchor:g.topAnchor],
        [outer.bottomAnchor constraintEqualToAnchor:g.bottomAnchor],
        [outer.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
        [outer.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [st.topAnchor constraintEqualToAnchor:outer.contentLayoutGuide.topAnchor constant:22],
        [st.bottomAnchor constraintEqualToAnchor:outer.contentLayoutGuide.bottomAnchor constant:-16],
        [st.leadingAnchor constraintEqualToAnchor:outer.frameLayoutGuide.leadingAnchor constant:18],
        [st.trailingAnchor constraintEqualToAnchor:outer.frameLayoutGuide.trailingAnchor constant:-18],
    ]];
    [self _refresh:YES];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self _refreshTracks];
}

- (void)_refreshTracks {
    CGFloat w = _hue.bounds.size.width;
    if (w < 10) return;
    NSMutableArray *rainbow = [NSMutableArray array];
    for (int k = 0; k <= 12; k++) [rainbow addObject:[UIColor colorWithHue:k / 12.0 saturation:0.85 brightness:1 alpha:1]];
    UIImage *h = MVCSTrack(rainbow, w);
    UIImage *s = MVCSTrack(@[ [UIColor colorWithHue:_h saturation:0 brightness:MAX(_b, 0.35) alpha:1], [UIColor colorWithHue:_h saturation:1 brightness:MAX(_b, 0.35) alpha:1] ], w);
    UIImage *b = MVCSTrack(@[ UIColor.blackColor, [UIColor colorWithHue:_h saturation:_s brightness:1 alpha:1] ], w);
    for (NSArray *p in @[ @[ _hue, h ], @[ _sat, s ], @[ _bri, b ] ]) {
        UISlider *sl = p[0];
        [sl setMinimumTrackImage:p[1] forState:UIControlStateNormal];
        [sl setMaximumTrackImage:p[1] forState:UIControlStateNormal];
    }
}

- (void)_refresh:(BOOL)sliders {
    if (sliders) { _hue.value = _h; _sat.value = _s; _bri.value = _b; }
    _preview.backgroundColor = [self _color];
    _hexLabel.text = [@"#" stringByAppendingString:[self _hex]];
    [self _refreshTracks];
}

- (void)_slid {
    _h = _hue.value; _s = _sat.value; _b = _bri.value;
    [self _refresh:NO];
}

- (void)_swatch:(UIButton *)b {
    [[UISelectionFeedbackGenerator new] selectionChanged];
    [self _setColor:MVCSColor((unsigned int)b.tag)];
    [self _refresh:YES];
}

- (void)_typeHex {
    UIAlertController *t = [UIAlertController alertControllerWithTitle:@"Mã màu" message:@"Ví dụ: 9EE7FF hoặc #00696A" preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) ws = self;
    NSString *cur = [self _hex];
    [t addTextFieldWithConfigurationHandler:^(UITextField *f) { f.text = cur; f.placeholder = @"#RRGGBB"; f.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters; }];
    [t addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [t addAction:[UIAlertAction actionWithTitle:@"Dùng" style:UIAlertActionStyleDefault handler:^(id _) {
        __strong typeof(ws) s = ws;
        NSString *h = [[t.textFields.firstObject.text stringByReplacingOccurrencesOfString:@"#" withString:@""] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        unsigned int x = 0;
        if (!s || h.length != 6 || ![[NSScanner scannerWithString:h] scanHexInt:&x]) return;
        [s _setColor:MVCSColor(x)];
        [s _refresh:YES];
    }]];
    [self presentViewController:t animated:YES completion:nil];
}

- (void)_finish:(NSString *)hex {
    void (^d)(NSString *) = self.done;
    [self dismissViewControllerAnimated:YES completion:^{ if (d && hex) d(hex); }];
}
- (void)_cancel { [self _finish:nil]; }
- (void)_clear { [self _finish:@""]; }
- (void)_save { [self _finish:[self _hex]]; }

@end
