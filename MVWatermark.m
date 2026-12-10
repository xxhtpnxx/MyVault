#import "MVWatermark.h"
#import "MVStore.h"
#import "MVShared.h"
#import <Vision/Vision.h>
#import <PhotosUI/PhotosUI.h>

#pragma mark - Cài đặt

static NSMutableDictionary *gWMLocal;   // giá trị vừa lưu trong tiến trình này

static BOOL WMIsSB(void) { return [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]; }

static id WMPref(NSString *key) {
    if (gWMLocal[key]) return gWMLocal[key];
    if (WMIsSB()) return CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)kMVPrefsDomain));
    NSString *p = [NSHomeDirectory() stringByAppendingPathComponent:@"tmp/" kMVClientDirName "/settings.plist"];
    return [NSDictionary dictionaryWithContentsOfFile:p][@"allPrefs"][key];
}

static void WMSave(NSString *key, id value) {
    if (!gWMLocal) gWMLocal = [NSMutableDictionary dictionary];
    gWMLocal[key] = value;
    [[MVStore shared] setSharedPref:key value:value];
}

static NSArray *WMColors(void) { return @[ UIColor.whiteColor, [UIColor colorWithRed:1 green:0.82 blue:0.1 alpha:1], [UIColor colorWithRed:0.95 green:0.2 blue:0.2 alpha:1], UIColor.blackColor ]; }

static NSString *WMDefaultText(void) {
    id ph = WMPref(@"keyBarPhone");
    return [NSString stringWithFormat:@"KHOHANG BĐS · %@", [ph isKindOfClass:NSString.class] && [ph length] ? ph : @"0977.003.393"];
}

// 3 mẫu dấu: {name, text, pos 0 phải dưới / 1 trái dưới / 2 giữa / 3 chéo khắp ảnh, size, alpha, color, bg, logo, cover}
static NSMutableArray<NSMutableDictionary *> *WMPresets(void) {
    NSMutableArray *out = [NSMutableArray array];
    id raw = WMPref(@"wmPresets");
    if ([raw isKindOfClass:NSArray.class]) for (NSDictionary *d in raw) if ([d isKindOfClass:NSDictionary.class]) [out addObject:[d mutableCopy]];
    NSArray *defs = @[
        @{ @"name": @"Kín đáo", @"pos": @0, @"size": @0.035, @"alpha": @0.85, @"color": @0, @"bg": @YES, @"logo": @NO, @"cover": @NO },
        @{ @"name": @"Chéo khắp ảnh", @"pos": @3, @"size": @0.04, @"alpha": @0.28, @"color": @0, @"bg": @NO, @"logo": @NO, @"cover": @NO },
        @{ @"name": @"Giữa + logo", @"pos": @2, @"size": @0.05, @"alpha": @0.6, @"color": @1, @"bg": @YES, @"logo": @YES, @"cover": @YES } ];
    while (out.count < 3) { NSMutableDictionary *d = [defs[out.count] mutableCopy]; d[@"text"] = WMDefaultText(); [out addObject:d]; }
    return out;
}

static UIImage *WMLogo(void) {
    id b64 = WMPref(@"wmLogo");
    if (![b64 isKindOfClass:NSString.class] || ![b64 length]) return nil;
    NSData *d = [[NSData alloc] initWithBase64EncodedString:b64 options:0];
    return d ? [UIImage imageWithData:d] : nil;
}

#pragma mark - Vẽ

static UIImage *WMUpright(UIImage *img, CGFloat maxSide) {   // xoay đúng chiều, thu về tối đa maxSide px
    CGSize px = CGSizeMake(img.size.width * img.scale, img.size.height * img.scale);
    CGFloat k = MIN(1, maxSide / MAX(px.width, px.height));
    CGSize sz = CGSizeMake(floor(px.width * k), floor(px.height * k));
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat];
    f.scale = 1; f.opaque = YES; f.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:f] imageWithActions:^(__unused UIGraphicsImageRendererContext *c) {
        [img drawInRect:CGRectMake(0, 0, sz.width, sz.height)];
    }];
}

@implementation MVWatermark

+ (UIImage *)stamp:(UIImage *)img style:(NSDictionary *)st logo:(UIImage *)logo {
    if (!img) return nil;
    CGSize S = img.size;
    CGFloat base = MIN(S.width, S.height);
    NSInteger pos = [st[@"pos"] integerValue];
    CGFloat alpha = MAX(0.1, MIN([st[@"alpha"] doubleValue] ?: 0.85, 1));
    CGFloat fs = MAX(10, base * ([st[@"size"] doubleValue] ?: 0.035));
    NSArray *cols = WMColors();
    UIColor *col = cols[MIN(MAX([st[@"color"] integerValue], 0), 3)];
    BOOL dark = [col isEqual:UIColor.blackColor];
    NSString *text = [st[@"text"] length] ? st[@"text"] : WMDefaultText();
    BOOL bg = [st[@"bg"] boolValue];
    if (![st[@"logo"] boolValue]) logo = nil;
    NSShadow *sh = [NSShadow new];
    sh.shadowColor = [(dark ? UIColor.whiteColor : UIColor.blackColor) colorWithAlphaComponent:0.6 * alpha];
    sh.shadowBlurRadius = fs * 0.15; sh.shadowOffset = CGSizeZero;
    NSDictionary *at = @{ NSFontAttributeName: [UIFont systemFontOfSize:fs weight:UIFontWeightBold],
                          NSForegroundColorAttributeName: [col colorWithAlphaComponent:alpha], NSShadowAttributeName: sh };
    CGSize ts = [text sizeWithAttributes:at];
    CGFloat lh = logo ? fs * 1.6 : 0, lw = logo ? lh * logo.size.width / MAX(logo.size.height, 1) : 0, gap = logo ? fs * 0.4 : 0;
    CGSize box = CGSizeMake(lw + gap + ts.width, MAX(ts.height, lh));
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat];
    f.scale = img.scale; f.opaque = YES; f.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:S format:f] imageWithActions:^(UIGraphicsImageRendererContext *rc) {
        [img drawAtPoint:CGPointZero];
        CGContextRef cx = rc.CGContext;
        void (^drawBox)(CGPoint) = ^(CGPoint o) {   // o = góc trên trái của khối logo + chữ
            if (bg) {
                CGFloat p = fs * 0.35;
                [[(dark ? UIColor.whiteColor : UIColor.blackColor) colorWithAlphaComponent:0.42 * alpha] setFill];
                [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(o.x - p, o.y - p * 0.6, box.width + 2 * p, box.height + 1.2 * p) cornerRadius:fs * 0.35] fill];
            }
            if (logo) [logo drawInRect:CGRectMake(o.x, o.y + (box.height - lh) / 2, lw, lh) blendMode:kCGBlendModeNormal alpha:alpha];
            [text drawAtPoint:CGPointMake(o.x + lw + gap, o.y + (box.height - ts.height) / 2) withAttributes:at];
        };
        CGFloat m = base * 0.035;
        if (pos == 3) {                                // chéo lặp khắp ảnh: khó cắt bỏ
            CGContextSaveGState(cx);
            CGContextTranslateCTM(cx, S.width / 2, S.height / 2);
            CGContextRotateCTM(cx, -M_PI / 6);
            CGFloat diag = hypot(S.width, S.height);
            CGFloat stepX = box.width + fs * 3, stepY = box.height + fs * 3.2;
            NSInteger row = 0;
            for (CGFloat y = -diag / 2; y < diag / 2; y += stepY, row++)
                for (CGFloat x = -diag / 2 - (row % 2) * stepX / 2; x < diag / 2; x += stepX) drawBox(CGPointMake(x, y));
            CGContextRestoreGState(cx);
        } else if (pos == 2) drawBox(CGPointMake((S.width - box.width) / 2, (S.height - box.height) / 2));
        else if (pos == 1) drawBox(CGPointMake(m, S.height - box.height - m));
        else drawBox(CGPointMake(S.width - box.width - m, S.height - box.height - m));
    }];
}

// Làm mờ dạng ô vuông (pixelate) một vùng
static void WMPixelate(CGContextRef cx, CGImageRef src, CGRect r, CGSize S) {
    r = CGRectIntersection(CGRectInset(r, -r.size.width * 0.12, -r.size.height * 0.2), CGRectMake(0, 0, S.width, S.height));
    if (CGRectIsEmpty(r) || r.size.width < 4 || r.size.height < 4) return;
    CGImageRef part = CGImageCreateWithImageInRect(src, r);
    if (!part) return;
    CGFloat cell = MAX(6, MIN(r.size.width, r.size.height) / 6);
    size_t tw = MAX(1, (size_t)(r.size.width / cell)), th = MAX(1, (size_t)(r.size.height / cell));
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef tiny = CGBitmapContextCreate(NULL, tw, th, 8, 0, cs, kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(cs);
    if (tiny) {
        CGContextDrawImage(tiny, CGRectMake(0, 0, tw, th), part);
        CGImageRef small = CGBitmapContextCreateImage(tiny);
        CGContextRelease(tiny);
        if (small) {
            CGContextSaveGState(cx);
            CGContextSetInterpolationQuality(cx, kCGInterpolationNone);
            // UIKit lật trục y: vẽ ảnh CG đúng chiều trong vùng r
            CGContextTranslateCTM(cx, r.origin.x, r.origin.y + r.size.height);
            CGContextScaleCTM(cx, 1, -1);
            CGContextDrawImage(cx, CGRectMake(0, 0, r.size.width, r.size.height), small);
            CGContextRestoreGState(cx);
            CGImageRelease(small);
        }
    }
    CGImageRelease(part);
}

+ (UIImage *)coverSensitive:(UIImage *)img {
    CGImageRef cg = img.CGImage;
    if (!cg) return img;
    CGSize S = CGSizeMake(CGImageGetWidth(cg), CGImageGetHeight(cg));
    NSMutableArray<NSValue *> *rects = [NSMutableArray array];
    VNImageRequestHandler *h = [[VNImageRequestHandler alloc] initWithCGImage:cg options:@{}];
    VNRecognizeTextRequest *tr = [VNRecognizeTextRequest new];
    tr.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
    tr.usesLanguageCorrection = NO;
    VNDetectFaceRectanglesRequest *fr = [VNDetectFaceRectanglesRequest new];
    [h performRequests:@[ tr, fr ] error:nil];
    CGRect (^toRect)(CGRect) = ^CGRect(CGRect b) { return CGRectMake(b.origin.x * S.width, (1 - b.origin.y - b.size.height) * S.height, b.size.width * S.width, b.size.height * S.height); };
    NSRegularExpression *num = [NSRegularExpression regularExpressionWithPattern:@"\\d" options:0 error:nil];
    for (VNRecognizedTextObservation *o in tr.results) {
        NSString *t = [o topCandidates:1].firstObject.string ?: @"";
        NSUInteger digits = [num numberOfMatchesInString:t options:0 range:NSMakeRange(0, t.length)];
        // số nhà / biển số: chuỗi ngắn có số ("12", "29A-123.45", "Số 8"); bỏ chữ dài (bảng hiệu, giá)
        if (digits >= 1 && t.length <= 14 && digits * 2 >= t.length / 2) [rects addObject:[NSValue valueWithCGRect:toRect(o.boundingBox)]];
    }
    for (VNFaceObservation *o in fr.results) [rects addObject:[NSValue valueWithCGRect:toRect(o.boundingBox)]];
    if (!rects.count) return img;
    UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat];
    f.scale = 1; f.opaque = YES; f.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    return [[[UIGraphicsImageRenderer alloc] initWithSize:S format:f] imageWithActions:^(UIGraphicsImageRendererContext *rc) {
        [img drawInRect:CGRectMake(0, 0, S.width, S.height)];
        for (NSValue *v in rects) WMPixelate(rc.CGContext, cg, v.CGRectValue, S);
    }];
}

@end

#pragma mark - Màn hình

@interface MVWatermarkController () <PHPickerViewControllerDelegate, UITextFieldDelegate>
@property (nonatomic, strong) MVItem *item;
@end

@implementation MVWatermarkController {
    NSMutableArray<UIImage *> *_src;           // ảnh gốc đã xoay đúng, ≤ 2048px
    NSMutableDictionary<NSNumber *, UIImage *> *_covered;
    NSMutableArray<NSMutableDictionary *> *_presets;
    NSInteger _cur, _page;
    UIImage *_logo;
    UIImageView *_preview;
    UILabel *_pageLabel;
    UISegmentedControl *_presetSeg, *_posSeg, *_colorSeg;
    UISlider *_size, *_alpha;
    UISwitch *_bg, *_logoSw, *_cover;
    UITextField *_text;
    UIButton *_go;
    UIActivityIndicatorView *_spin;
    NSUInteger _renderToken;
}

+ (void)presentForItem:(MVItem *)item from:(UIViewController *)host {
    MVWatermarkController *vc = [MVWatermarkController new];
    vc.item = item;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    [host presentViewController:nav animated:YES completion:nil];
}

- (NSMutableDictionary *)_st { return _presets[_cur]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"🖼 Đóng dấu ảnh";
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(_closeVC)];
    _presets = WMPresets();
    id ci = WMPref(@"wmPreset");
    _cur = MIN(MAX([ci integerValue], 0), 2);
    _logo = WMLogo();
    _src = [NSMutableArray array];
    _covered = [NSMutableDictionary dictionary];

    _preview = [UIImageView new];
    _preview.contentMode = UIViewContentModeScaleAspectFit;
    _preview.backgroundColor = UIColor.secondarySystemBackgroundColor;
    _preview.layer.cornerRadius = 10; _preview.clipsToBounds = YES;
    _preview.userInteractionEnabled = YES;
    UISwipeGestureRecognizer *l = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(_next)]; l.direction = UISwipeGestureRecognizerDirectionLeft;
    UISwipeGestureRecognizer *r = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(_prev)]; r.direction = UISwipeGestureRecognizerDirectionRight;
    [_preview addGestureRecognizer:l]; [_preview addGestureRecognizer:r];
    _spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    _spin.translatesAutoresizingMaskIntoConstraints = NO;
    [_preview addSubview:_spin];
    [_spin.centerXAnchor constraintEqualToAnchor:_preview.centerXAnchor].active = YES;
    [_spin.centerYAnchor constraintEqualToAnchor:_preview.centerYAnchor].active = YES;
    [_spin startAnimating];
    _pageLabel = [UILabel new];
    _pageLabel.font = [UIFont systemFontOfSize:12]; _pageLabel.textColor = UIColor.secondaryLabelColor; _pageLabel.textAlignment = NSTextAlignmentCenter;

    _presetSeg = [[UISegmentedControl alloc] initWithItems:@[ @"Mẫu 1", @"Mẫu 2", @"Mẫu 3" ]];
    [_presetSeg addTarget:self action:@selector(_presetChanged) forControlEvents:UIControlEventValueChanged];
    _text = [UITextField new];
    _text.borderStyle = UITextBorderStyleRoundedRect; _text.placeholder = @"Tên · SĐT trên ảnh";
    _text.clearButtonMode = UITextFieldViewModeWhileEditing; _text.returnKeyType = UIReturnKeyDone; _text.delegate = self;
    [_text addTarget:self action:@selector(_changed) forControlEvents:UIControlEventEditingChanged];
    _posSeg = [[UISegmentedControl alloc] initWithItems:@[ @"Góc phải", @"Góc trái", @"Giữa", @"Chéo khắp" ]];
    [_posSeg addTarget:self action:@selector(_changed) forControlEvents:UIControlEventValueChanged];
    _colorSeg = [[UISegmentedControl alloc] initWithItems:@[ @"Trắng", @"Vàng", @"Đỏ", @"Đen" ]];
    [_colorSeg addTarget:self action:@selector(_changed) forControlEvents:UIControlEventValueChanged];
    _size = [UISlider new]; _size.minimumValue = 0.02; _size.maximumValue = 0.09;
    _alpha = [UISlider new]; _alpha.minimumValue = 0.15; _alpha.maximumValue = 1;
    for (UISlider *s in @[ _size, _alpha ]) [s addTarget:self action:@selector(_changed) forControlEvents:UIControlEventValueChanged];
    _bg = [UISwitch new]; _logoSw = [UISwitch new]; _cover = [UISwitch new];
    for (UISwitch *s in @[ _bg, _logoSw, _cover ]) [s addTarget:self action:@selector(_changed) forControlEvents:UIControlEventValueChanged];
    UIButton *pickLogo = [UIButton buttonWithType:UIButtonTypeSystem];
    [pickLogo setTitle:@"Chọn logo…" forState:UIControlStateNormal];
    [pickLogo addTarget:self action:@selector(_pickLogo) forControlEvents:UIControlEventTouchUpInside];

    _go = [UIButton buttonWithType:UIButtonTypeSystem];
    _go.backgroundColor = UIColor.systemGreenColor; _go.layer.cornerRadius = 12;
    [_go setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    _go.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    [_go addTarget:self action:@selector(_export) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *(^row)(NSString *, UIView *) = ^UIStackView *(NSString *t, UIView *v) {
        UILabel *lb = [UILabel new]; lb.text = t; lb.font = [UIFont systemFontOfSize:15];
        [lb setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        UIStackView *h = [[UIStackView alloc] initWithArrangedSubviews:@[ lb, v ]];
        h.spacing = 12; h.alignment = UIStackViewAlignmentCenter;
        return h;
    };
    UIStackView *logoRow = row(@"Logo", _logoSw); [logoRow insertArrangedSubview:pickLogo atIndex:1];
    UIStackView *v = [[UIStackView alloc] initWithArrangedSubviews:@[
        _preview, _pageLabel, _presetSeg, _text, _posSeg, row(@"Cỡ chữ", _size), row(@"Độ rõ", _alpha), _colorSeg,
        row(@"Nền tối sau chữ", [UIView new]), logoRow, row(@"🙈 Che số nhà, biển số, mặt", [UIView new]), _go ]];
    // gắn công tắc vào 2 hàng có ô trống
    UIStackView *bgRow = v.arrangedSubviews[8], *covRow = v.arrangedSubviews[10];
    [bgRow.arrangedSubviews.lastObject removeFromSuperview]; [bgRow addArrangedSubview:_bg];
    [covRow.arrangedSubviews.lastObject removeFromSuperview]; [covRow addArrangedSubview:_cover];
    for (UIStackView *h in @[ bgRow, covRow, logoRow ]) ((UILabel *)h.arrangedSubviews.firstObject).font = [UIFont systemFontOfSize:15];
    v.axis = UILayoutConstraintAxisVertical; v.spacing = 12;
    v.translatesAutoresizingMaskIntoConstraints = NO;
    UIScrollView *sc = [UIScrollView new];
    sc.translatesAutoresizingMaskIntoConstraints = NO;
    sc.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    [self.view addSubview:sc]; [sc addSubview:v];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [sc.leadingAnchor constraintEqualToAnchor:g.leadingAnchor], [sc.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [sc.topAnchor constraintEqualToAnchor:g.topAnchor], [sc.bottomAnchor constraintEqualToAnchor:g.bottomAnchor],
        [v.leadingAnchor constraintEqualToAnchor:sc.contentLayoutGuide.leadingAnchor constant:16],
        [v.trailingAnchor constraintEqualToAnchor:sc.contentLayoutGuide.trailingAnchor constant:-16],
        [v.topAnchor constraintEqualToAnchor:sc.contentLayoutGuide.topAnchor constant:12],
        [v.bottomAnchor constraintEqualToAnchor:sc.contentLayoutGuide.bottomAnchor constant:-24],
        [v.widthAnchor constraintEqualToAnchor:sc.frameLayoutGuide.widthAnchor constant:-32],
        [_preview.heightAnchor constraintEqualToAnchor:_preview.widthAnchor multiplier:0.75],
        [_text.heightAnchor constraintEqualToConstant:40], [_go.heightAnchor constraintEqualToConstant:50] ]];
    [self _loadControls];
    [self _loadImages:0];
}

- (void)_closeVC { [self dismissViewControllerAnimated:YES completion:nil]; }
- (BOOL)textFieldShouldReturn:(UITextField *)t { [t resignFirstResponder]; return YES; }

- (void)_loadControls {
    NSDictionary *st = [self _st];
    _presetSeg.selectedSegmentIndex = _cur;
    _text.text = [st[@"text"] length] ? st[@"text"] : WMDefaultText();
    _posSeg.selectedSegmentIndex = MIN(MAX([st[@"pos"] integerValue], 0), 3);
    _colorSeg.selectedSegmentIndex = MIN(MAX([st[@"color"] integerValue], 0), 3);
    _size.value = [st[@"size"] floatValue] ?: 0.035;
    _alpha.value = [st[@"alpha"] floatValue] ?: 0.85;
    _bg.on = [st[@"bg"] boolValue]; _logoSw.on = [st[@"logo"] boolValue]; _cover.on = [st[@"cover"] boolValue];
}

- (void)_presetChanged {
    _cur = _presetSeg.selectedSegmentIndex;
    WMSave(@"wmPreset", @(_cur));
    [self _loadControls];
    [self _render];
}

- (void)_changed {
    NSMutableDictionary *st = [self _st];
    st[@"text"] = _text.text ?: @""; st[@"pos"] = @(_posSeg.selectedSegmentIndex); st[@"color"] = @(_colorSeg.selectedSegmentIndex);
    st[@"size"] = @(_size.value); st[@"alpha"] = @(_alpha.value);
    st[@"bg"] = @(_bg.on); st[@"logo"] = @(_logoSw.on); st[@"cover"] = @(_cover.on);
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(_persist) object:nil];
    [self performSelector:@selector(_persist) withObject:nil afterDelay:0.8];   // mẫu tự lưu
    [self _render];
}

- (void)_persist {
    NSMutableArray *plain = [NSMutableArray array];
    for (NSDictionary *d in _presets) [plain addObject:[d copy]];
    WMSave(@"wmPresets", plain);
}

// Ảnh gốc: trong app phải xin bản lớn từ SpringBoard (chờ tối đa ~20 giây)
- (void)_loadImages:(int)tries {
    MVStore *store = [MVStore shared];
    if (tries == 0) [store requestFullImagesForItem:self.item];
    NSMutableArray *got = [NSMutableArray array];
    for (NSUInteger k = 0; k < self.item.imageCount; k++) {
        UIImage *im = [store fullImageForItem:self.item index:k];
        if (!im) break;
        [got addObject:im];
    }
    if (got.count < self.item.imageCount && tries < 80) {
        __weak typeof(self) ws = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ [ws _loadImages:tries + 1]; });
        return;
    }
    if (!got.count) {   // dự phòng: ảnh nhỏ có sẵn
        for (NSUInteger k = 0; k < self.item.imageCount; k++) { UIImage *im = [self.item imageAtIndex:k]; if (im) [got addObject:im]; }
    }
    __weak typeof(self) ws = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray *up = [NSMutableArray array];
        for (UIImage *im in got) @autoreleasepool { [up addObject:WMUpright(im, 2048)]; }
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(ws) s = ws; if (!s) return;
            [s->_src setArray:up];
            [s->_spin stopAnimating];
            [s _render];
        });
    });
}

- (UIImage *)_coveredAt:(NSUInteger)k {   // gọi từ luồng nền
    UIImage *c, *src;
    @synchronized (self) { c = _covered[@(k)]; src = k < _src.count ? _src[k] : nil; }
    if (c || !src) return c ?: src;
    c = [MVWatermark coverSensitive:src];
    @synchronized (self) { _covered[@(k)] = c; }
    return c;
}

- (void)_render {
    NSUInteger n = _src.count;
    [_go setTitle:n ? [NSString stringWithFormat:@"Chép %lu ảnh đã đóng dấu", (unsigned long)n] : @"Đang tải ảnh…" forState:UIControlStateNormal];
    _go.enabled = n > 0;
    if (!n) return;
    _page = MIN(_page, (NSInteger)n - 1);
    _pageLabel.text = [NSString stringWithFormat:@"Ảnh %ld/%lu · vuốt để xem ảnh khác", (long)_page + 1, (unsigned long)n];
    NSUInteger token = ++_renderToken, k = _page;
    NSDictionary *st = [[self _st] copy];
    UIImage *logo = _logo, *src = _src[k];
    BOOL cover = _cover.on;
    __weak typeof(self) ws = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        __strong typeof(ws) s = ws; if (!s) return;
        UIImage *base = cover ? [s _coveredAt:k] : src;
        UIImage *out = [MVWatermark stamp:WMUpright(base, 1100) style:st logo:logo];
        dispatch_async(dispatch_get_main_queue(), ^{ if (token == s->_renderToken) s->_preview.image = out; });
    });
}

- (void)_next { if (_page + 1 < (NSInteger)_src.count) { _page++; [self _render]; } }
- (void)_prev { if (_page > 0) { _page--; [self _render]; } }

- (void)_pickLogo {
    if (@available(iOS 14.0, *)) {
        PHPickerConfiguration *cfg = [PHPickerConfiguration new];
        cfg.filter = [PHPickerFilter imagesFilter];
        cfg.selectionLimit = 1;
        PHPickerViewController *p = [[PHPickerViewController alloc] initWithConfiguration:cfg];
        p.delegate = self;
        [self presentViewController:p animated:YES completion:nil];
    }
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results API_AVAILABLE(ios(14)) {
    [picker dismissViewControllerAnimated:YES completion:nil];
    NSItemProvider *p = results.firstObject.itemProvider;
    if (![p canLoadObjectOfClass:UIImage.class]) return;
    __weak typeof(self) ws = self;
    [p loadObjectOfClass:UIImage.class completionHandler:^(UIImage *im, NSError *err) {
        if (![im isKindOfClass:UIImage.class]) return;
        CGFloat k = MIN(1, 300 / MAX(im.size.width, im.size.height));
        CGSize sz = CGSizeMake(round(im.size.width * k), round(im.size.height * k));
        UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat preferredFormat]; f.scale = 1; f.opaque = NO; f.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
        UIImage *small = [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:f] imageWithActions:^(__unused UIGraphicsImageRendererContext *c) {
            [im drawInRect:CGRectMake(0, 0, sz.width, sz.height)];
        }];
        NSString *b64 = [UIImagePNGRepresentation(small) base64EncodedStringWithOptions:0];
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(ws) s = ws; if (!s || !b64) return;
            WMSave(@"wmLogo", b64);
            s->_logo = small;
            s->_logoSw.on = YES;
            [s _changed];
        });
    }];
}

// Đóng dấu cả loạt → bộ nhớ tạm (CopyHTPN tự lưu thành tin ảnh mới trong Lịch sử)
- (void)_export {
    NSUInteger n = _src.count;
    if (!n) return;
    _go.enabled = NO;
    [_go setTitle:@"Đang đóng dấu…" forState:UIControlStateNormal];
    NSDictionary *st = [[self _st] copy];
    UIImage *logo = _logo;
    BOOL cover = _cover.on;
    __weak typeof(self) ws = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        __strong typeof(ws) s = ws; if (!s) return;
        NSMutableArray *items = [NSMutableArray array];
        for (NSUInteger k = 0; k < n; k++) @autoreleasepool {
            UIImage *base = cover ? [s _coveredAt:k] : nil;
            if (!base) @synchronized (s) { base = s->_src[k]; }
            NSData *j = UIImageJPEGRepresentation([MVWatermark stamp:base style:st logo:logo], 0.9);
            if (j) [items addObject:@{ @"public.jpeg": j }];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            UIPasteboard.generalPasteboard.items = items;
            UIAlertController *a = [UIAlertController alertControllerWithTitle:@"✅ Đã chép ảnh đã đóng dấu"
                message:[NSString stringWithFormat:@"%lu ảnh đang ở bộ nhớ tạm và được lưu thành tin ảnh mới trong Lịch sử. Dán vào bài đăng hoặc kéo vào thư mục.", (unsigned long)items.count]
                preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:@"Xong" style:UIAlertActionStyleDefault handler:^(id _) { [s dismissViewControllerAnimated:YES completion:nil]; }]];
            [s presentViewController:a animated:YES completion:nil];
            [s _render];
        });
    });
}
@end
