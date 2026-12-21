#import "MVListingScore.h"
#import "MVStore.h"
#import "MVShared.h"

static id MVLSPref(NSString *k) {
    NSString *p = [MVClientHome() stringByAppendingPathComponent:@"tmp/" kMVClientDirName @"/settings.plist"];
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:p];
    id v = d[k] ?: d[@"allPrefs"][k];
    if (v) return v;
    CFPropertyListRef r = CFPreferencesCopyAppValue((__bridge CFStringRef)k, (__bridge CFStringRef)kMVPrefsDomain);
    return r ? CFBridgingRelease(r) : nil;
}

static NSString *const kMVLSSystem =
    @"Bạn là chuyên gia viết tin cho thuê nhà ở Hà Nội đăng trong các nhóm Facebook. Người dùng là môi giới. "
    "Hãy chấm tin họ gửi theo thang 10 dựa trên: tiêu đề có thu hút không, có đủ thông tin khách hay hỏi không "
    "(giá, diện tích, số phòng ngủ / WC, tầng, nội thất, hướng / ban công, phí dịch vụ, điện nước, cọc mấy tháng, giờ giấc, để xe / ô tô, "
    "thú cưng, khu vực / tiện ích gần), có rõ ràng dễ đọc không, có SĐT / cách liên hệ không. "
    "Không chấm theo chính tả lặt vặt. Viết tiếng Việt, ngắn gọn.\n"
    "Sau đó viết lại tin cho đủ ý, giữ đúng giọng và mọi thông tin có thật trong tin gốc (giá, SĐT, địa chỉ, emoji, hashtag giữ nguyên). "
    "TUYỆT ĐỐI KHÔNG BỊA số liệu: thông tin nào tin gốc không có thì để dạng [điền diện tích], [điền tầng]… cho người dùng tự điền. "
    "Không thêm câu quảng cáo sáo rỗng.\n"
    "TRẢ VỀ DUY NHẤT một JSON, không kèm chữ nào khác:\n"
    "{\"score\": 6.5, \"verdict\": \"1 câu nhận xét chung\", \"good\": [\"điểm tốt\", …], \"missing\": [\"thiếu gì / nên sửa gì\", …], "
    "\"rewrite\": \"tin viết lại\", \"rewriteScore\": 9}";

@interface MVListingScore () <UITextViewDelegate>
@property (nonatomic, strong) MVItem *item;
@end

@implementation MVListingScore {
    UIScrollView *_sc;
    UIStackView *_stack;
    UIActivityIndicatorView *_spin;
    UILabel *_status;
    UITextView *_rewrite;
}

+ (void)presentForItem:(MVItem *)item from:(UIViewController *)host {
    if (!item.text.length) return;
    MVListingScore *vc = [MVListingScore new];
    vc.item = item;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    UIViewController *h = host;
    while (h.presentedViewController) h = h.presentedViewController;
    [h presentViewController:nav animated:YES completion:nil];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"⭐ Chấm điểm tin";
    self.view.backgroundColor = [UIColor colorWithWhite:0.08 alpha:1];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Đóng" style:UIBarButtonItemStylePlain target:self action:@selector(_close)];
    _sc = [UIScrollView new];
    _sc.translatesAutoresizingMaskIntoConstraints = NO;
    _sc.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    [self.view addSubview:_sc];
    _stack = [UIStackView new];
    _stack.axis = UILayoutConstraintAxisVertical;
    _stack.spacing = 12;
    _stack.translatesAutoresizingMaskIntoConstraints = NO;
    [_sc addSubview:_stack];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_sc.topAnchor constraintEqualToAnchor:g.topAnchor],
        [_sc.leadingAnchor constraintEqualToAnchor:g.leadingAnchor], [_sc.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [_stack.topAnchor constraintEqualToAnchor:_sc.contentLayoutGuide.topAnchor constant:14],
        [_stack.bottomAnchor constraintEqualToAnchor:_sc.contentLayoutGuide.bottomAnchor constant:-20],
        [_stack.leadingAnchor constraintEqualToAnchor:_sc.frameLayoutGuide.leadingAnchor constant:16],
        [_stack.trailingAnchor constraintEqualToAnchor:_sc.frameLayoutGuide.trailingAnchor constant:-16],
    ]];
    if (@available(iOS 15.0, *)) [_sc.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor].active = YES;
    else [_sc.bottomAnchor constraintEqualToAnchor:g.bottomAnchor].active = YES;
    [_stack addArrangedSubview:[self _box:self.item.text color:[UIColor colorWithWhite:0.16 alpha:1] textColor:[UIColor colorWithWhite:0.75 alpha:1] lines:8]];
    _spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
    _spin.color = UIColor.systemTealColor;
    [_stack addArrangedSubview:_spin];
    _status = [self _label:@"Claude đang đọc tin…" size:14 color:UIColor.secondaryLabelColor bold:NO];
    _status.textAlignment = NSTextAlignmentCenter;
    [_stack addArrangedSubview:_status];
    [self _ask];
}

- (void)_close { [self.view endEditing:YES]; [self dismissViewControllerAnimated:YES completion:nil]; }

- (UILabel *)_label:(NSString *)t size:(CGFloat)sz color:(UIColor *)c bold:(BOOL)b {
    UILabel *l = [UILabel new];
    l.text = t; l.numberOfLines = 0; l.textColor = c;
    l.font = [UIFont systemFontOfSize:sz weight:b ? UIFontWeightSemibold : UIFontWeightRegular];
    return l;
}

- (UIView *)_box:(NSString *)t color:(UIColor *)bg textColor:(UIColor *)tc lines:(NSInteger)lines {
    UIView *v = [UIView new];
    v.backgroundColor = bg; v.layer.cornerRadius = 12;
    UILabel *l = [self _label:t size:13 color:tc bold:NO];
    l.numberOfLines = lines;
    l.translatesAutoresizingMaskIntoConstraints = NO;
    [v addSubview:l];
    [NSLayoutConstraint activateConstraints:@[
        [l.topAnchor constraintEqualToAnchor:v.topAnchor constant:10], [l.bottomAnchor constraintEqualToAnchor:v.bottomAnchor constant:-10],
        [l.leadingAnchor constraintEqualToAnchor:v.leadingAnchor constant:12], [l.trailingAnchor constraintEqualToAnchor:v.trailingAnchor constant:-12]]];
    return v;
}

- (void)_ask {
    NSString *key = MVLSPref(@"fbmAIKey");
    if ([key length] < 10) { [_spin stopAnimating]; _status.text = @"Chưa có API key Claude (Cài đặt → CopyHTPN → FBMagic · Claude AI)."; _status.textColor = UIColor.systemRedColor; return; }
    [_spin startAnimating];
    NSString *model = [MVLSPref(@"fbmAIModel") integerValue] == 1 ? @"claude-haiku-5-5" : @"claude-sonnet-5-5";
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://api.anthropic.com/v1/messages"]];
    r.HTTPMethod = @"POST";
    r.timeoutInterval = 90;
    [r setValue:key forHTTPHeaderField:@"x-api-key"];
    [r setValue:@"2023-06-01" forHTTPHeaderField:@"anthropic-version"];
    [r setValue:@"application/json" forHTTPHeaderField:@"content-type"];
    r.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{ @"model": model, @"max_tokens": @2500, @"system": kMVLSSystem,
        @"messages": @[ @{ @"role": @"user", @"content": self.item.text } ] } options:0 error:nil];
    __weak typeof(self) ws = self;
    [[NSURLSession.sharedSession dataTaskWithRequest:r completionHandler:^(NSData *data, NSURLResponse *resp, NSError *error) {
        NSString *out = nil, *err = error.localizedDescription;
        NSDictionary *j = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if ([j isKindOfClass:NSDictionary.class]) {
            if (j[@"error"]) err = [NSString stringWithFormat:@"%@", j[@"error"][@"message"] ?: j[@"error"]];
            NSMutableString *t = [NSMutableString string];
            for (NSDictionary *b in j[@"content"]) if ([b[@"type"] isEqualToString:@"text"]) [t appendString:b[@"text"] ?: @""];
            if (t.length) out = t;
        }
        dispatch_async(dispatch_get_main_queue(), ^{ [ws _got:out error:err]; });
    }] resume];
}

static UIColor *MVLSColor(double s) {
    return s >= 8 ? [UIColor colorWithRed:0.36 green:0.79 blue:0.65 alpha:1] : s >= 6 ? [UIColor colorWithRed:0.94 green:0.62 blue:0.15 alpha:1]
                  : [UIColor colorWithRed:0.89 green:0.29 blue:0.29 alpha:1];
}

- (UIView *)_scoreRow:(double)score text:(NSString *)t {
    UILabel *n = [UILabel new];
    n.text = fabs(score - round(score)) < 0.05 ? [NSString stringWithFormat:@"%.0f", score] : [[NSString stringWithFormat:@"%.1f", score] stringByReplacingOccurrencesOfString:@"." withString:@","];
    n.font = [UIFont systemFontOfSize:26 weight:UIFontWeightBold];
    n.textColor = MVLSColor(score);
    n.textAlignment = NSTextAlignmentCenter;
    n.layer.cornerRadius = 34; n.layer.borderWidth = 3; n.layer.borderColor = MVLSColor(score).CGColor;
    [n.widthAnchor constraintEqualToConstant:68].active = YES;
    [n.heightAnchor constraintEqualToConstant:68].active = YES;
    UILabel *l = [self _label:t size:15 color:UIColor.labelColor bold:NO];
    UIStackView *h = [[UIStackView alloc] initWithArrangedSubviews:@[n, l]];
    h.spacing = 14; h.alignment = UIStackViewAlignmentCenter;
    return h;
}

- (void)_got:(NSString *)out error:(NSString *)err {
    [_spin stopAnimating];
    NSDictionary *j = nil;
    if (out) {
        NSRange a = [out rangeOfString:@"{"], b = [out rangeOfString:@"}" options:NSBackwardsSearch];
        if (a.location != NSNotFound && b.location != NSNotFound && b.location > a.location) {
            id x = [NSJSONSerialization JSONObjectWithData:[[out substringWithRange:NSMakeRange(a.location, b.location - a.location + 1)] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
            if ([x isKindOfClass:NSDictionary.class]) j = x;
        }
    }
    if (!j) { _status.text = [@"❌ " stringByAppendingString:err ?: @"Claude trả lời không đúng dạng, thử lại."]; _status.textColor = UIColor.systemRedColor; return; }
    [_status removeFromSuperview]; [_spin removeFromSuperview];
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    double score = [j[@"score"] doubleValue];
    [_stack addArrangedSubview:[self _scoreRow:score text:[j[@"verdict"] isKindOfClass:NSString.class] ? j[@"verdict"] : @""]];
    for (id g in ([j[@"good"] isKindOfClass:NSArray.class] ? j[@"good"] : @[]))
        if ([g isKindOfClass:NSString.class]) [_stack addArrangedSubview:[self _label:[@"✅  " stringByAppendingString:g] size:14 color:UIColor.labelColor bold:NO]];
    for (id m in ([j[@"missing"] isKindOfClass:NSArray.class] ? j[@"missing"] : @[]))
        if ([m isKindOfClass:NSString.class]) [_stack addArrangedSubview:[self _label:[@"⚠️  " stringByAppendingString:m] size:14 color:UIColor.labelColor bold:NO]];
    NSString *rw = [j[@"rewrite"] isKindOfClass:NSString.class] ? j[@"rewrite"] : nil;
    if (!rw.length) return;
    double rs = [j[@"rewriteScore"] doubleValue];
    UILabel *h = [self _label:(rs > 0 ? [NSString stringWithFormat:@"✨ Bản viết lại · %@/10", fabs(rs - round(rs)) < 0.05 ? [NSString stringWithFormat:@"%.0f", rs] : [NSString stringWithFormat:@"%.1f", rs]] : @"✨ Bản viết lại")
                         size:16 color:MVLSColor(rs > 0 ? rs : 8) bold:YES];
    [_stack addArrangedSubview:h];
    [_stack setCustomSpacing:4 afterView:h];
    UILabel *hint = [self _label:@"Chỗ [điền …] là thông tin tin gốc chưa có: chạm vào để sửa trước khi lưu. Claude không tự bịa số liệu." size:12 color:UIColor.secondaryLabelColor bold:NO];
    [_stack addArrangedSubview:hint];
    _rewrite = [UITextView new];
    _rewrite.text = rw;
    _rewrite.font = [UIFont systemFontOfSize:15];
    _rewrite.textColor = UIColor.labelColor;
    _rewrite.backgroundColor = [UIColor colorWithWhite:0.14 alpha:1];
    _rewrite.layer.cornerRadius = 12;
    _rewrite.layer.borderWidth = 1;
    _rewrite.layer.borderColor = [MVLSColor(8) colorWithAlphaComponent:0.6].CGColor;
    _rewrite.textContainerInset = UIEdgeInsetsMake(10, 8, 10, 8);
    _rewrite.scrollEnabled = NO;
    _rewrite.delegate = self;
    [_stack addArrangedSubview:_rewrite];
    [self _highlightBlanks];
    UIButton *copy = [self _btn:@"📋 Copy bản sửa" color:UIColor.systemBlueColor action:@selector(_copy)];
    UIButton *save = [self _btn:@"💾 Lưu vào tin" color:[UIColor colorWithRed:0.11 green:0.62 blue:0.46 alpha:1] action:@selector(_save)];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[copy, save]];
    row.spacing = 10; row.distribution = UIStackViewDistributionFillEqually;
    [row.heightAnchor constraintEqualToConstant:46].active = YES;
    [_stack addArrangedSubview:row];
}

- (void)_highlightBlanks {                     // tô vàng các chỗ [điền …]
    NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:_rewrite.text ?: @""
        attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:15], NSForegroundColorAttributeName: UIColor.labelColor }];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"\\[[^\\]\\n]{1,40}\\]" options:0 error:nil];
    for (NSTextCheckingResult *m in [re matchesInString:a.string options:0 range:NSMakeRange(0, a.length)]) {
        [a addAttributes:@{ NSForegroundColorAttributeName: UIColor.blackColor, NSBackgroundColorAttributeName: [UIColor colorWithRed:0.98 green:0.78 blue:0.46 alpha:1] } range:m.range];
    }
    _rewrite.attributedText = a;
}

- (UIButton *)_btn:(NSString *)t color:(UIColor *)c action:(SEL)sel {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:t forState:UIControlStateNormal];
    [b setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    b.backgroundColor = c; b.layer.cornerRadius = 12;
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (BOOL)_blanksLeft { return [_rewrite.text rangeOfString:@"[điền" options:NSCaseInsensitiveSearch].location != NSNotFound; }

- (void)_confirmBlanks:(NSString *)verb then:(void (^)(void))go {
    if (![self _blanksLeft]) { go(); return; }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Còn chỗ [điền …]" message:[NSString stringWithFormat:@"Bản sửa còn chỗ chưa điền. Vẫn %@?", verb] preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Quay lại điền" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Bỏ các dòng chưa điền" style:UIAlertActionStyleDefault handler:^(id _) {
        NSMutableArray *keep = [NSMutableArray array];
        for (NSString *l in [self->_rewrite.text componentsSeparatedByString:@"\n"])
            if ([l rangeOfString:@"[điền" options:NSCaseInsensitiveSearch].location == NSNotFound) [keep addObject:l];
        self->_rewrite.text = [keep componentsJoinedByString:@"\n"];
        go();
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_copy {
    [self.view endEditing:YES];
    __weak typeof(self) ws = self;
    [self _confirmBlanks:@"copy" then:^{
        __strong typeof(ws) s = ws; if (!s) return;
        MVOwnSetString(s->_rewrite.text ?: @"");
        if ([MVStore shared].isClient) [[MVStore shared] syncChangeCount];
        [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
        s.title = @"✓ Đã copy";
    }];
}

- (void)_save {
    [self.view endEditing:YES];
    __weak typeof(self) ws = self;
    [self _confirmBlanks:@"lưu" then:^{
        __strong typeof(ws) s = ws; if (!s) return;
        [[MVStore shared] updateItem:s.item text:s->_rewrite.text];
        [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
        [s dismissViewControllerAnimated:YES completion:nil];
    }];
}

- (void)textViewDidEndEditing:(UITextView *)tv { [self _highlightBlanks]; }
@end
