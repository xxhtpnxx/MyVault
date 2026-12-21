#import "MVScriptAIEdit.h"
#import "MVShared.h"
#import <JavaScriptCore/JavaScriptCore.h>

static id MVSAPref(NSString *k) {
    NSString *p = [MVClientHome() stringByAppendingPathComponent:@"tmp/" kMVClientDirName @"/settings.plist"];
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:p];
    id v = d[k] ?: d[@"allPrefs"][k];                                           // trong app: bản SpringBoard chép sang
    if (v) return v;
    CFPropertyListRef r = CFPreferencesCopyAppValue((__bridge CFStringRef)k, (__bridge CFStringRef)kMVPrefsDomain);
    return r ? CFBridgingRelease(r) : nil;                                     // trong SpringBoard
}

static NSString *const kMVSASystem =
    @"Bạn là lập trình viên sửa script JavaScript định dạng tin cho thuê nhà (kiểu SquidExtender, có hàm main(text) trả về chuỗi). "
    "Người dùng là môi giới, viết tiếng Việt, mô tả điều muốn đổi. Chỉ sửa đúng phần được yêu cầu, giữ nguyên mọi thứ khác, không đổi tên hay cách gọi hàm main. "
    "TRẢ VỀ DUY NHẤT một JSON, không kèm chữ nào khác:\n"
    "{\"summary\": \"tóm tắt ngắn bằng tiếng Việt các thay đổi\", \"edits\": [{\"find\": \"đoạn NGUYÊN VĂN có trong file\", \"replace\": \"đoạn thay thế\"}]}\n"
    "Quy tắc: mỗi \"find\" phải khớp chính xác từng ký tự (kể cả khoảng trắng, dấu) và chỉ xuất hiện MỘT lần trong file — lấy đủ dài (thường 1–3 dòng nguyên) để là duy nhất. "
    "Muốn thêm mới thì chọn một đoạn neo có sẵn làm find và đặt replace = đoạn neo + phần thêm. Ít chỗ sửa nhất có thể. "
    "Nếu yêu cầu không rõ hoặc không làm được thì trả edits rỗng và giải thích trong summary.";

@interface MVScriptAIEdit () <UITextViewDelegate>
@property (nonatomic, copy) NSString *name, *source, *proposed, *sampleText;
@property (nonatomic, copy) void (^saveBlock)(NSString *text);
@end

@implementation MVScriptAIEdit {
    UITextView *_req, *_sample;
    UILabel *_result;
    UIButton *_send, *_save;
    UIActivityIndicatorView *_spin;
}

+ (void)presentForScript:(NSString *)name source:(NSString *)src sample:(NSString *)sample
                    from:(UIViewController *)host save:(void (^)(NSString *))save {
    if (!src.length) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Sửa script" message:@"Không đọc được script này. Mở bảng CopyHTPN (⚙︎ › Tiện ích & Script) rồi thử lại." preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [host presentViewController:a animated:YES completion:nil];
        return;
    }
    MVScriptAIEdit *vc = [MVScriptAIEdit new];
    vc.name = name; vc.source = src; vc.sampleText = sample; vc.saveBlock = save;
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    nav.modalPresentationStyle = UIModalPresentationFormSheet;
    [host presentViewController:nav animated:YES completion:nil];
}

+ (void)shareScript:(NSString *)name text:(NSString *)src from:(UIViewController *)host {
    if (!src.length) return;
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:@"script-xuat"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *fn = [name.pathExtension.lowercaseString isEqualToString:@"js"] ? name : [name.stringByDeletingPathExtension stringByAppendingPathExtension:@"js"];
    NSString *p = [dir stringByAppendingPathComponent:fn];
    [src writeToFile:p atomically:YES encoding:NSUTF8StringEncoding error:nil];
    UIActivityViewController *av = [[UIActivityViewController alloc] initWithActivityItems:@[ [NSURL fileURLWithPath:p] ] applicationActivities:nil];
    av.popoverPresentationController.sourceView = host.view;
    av.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(host.view.bounds), CGRectGetMidY(host.view.bounds), 1, 1);
    [host presentViewController:av animated:YES completion:nil];
}

+ (NSString *)runSource:(NSString *)src input:(NSString *)text error:(NSString **)error {
    if (!src.length || !text.length) return nil;
    JSContext *ctx = [JSContext new];
    __block NSString *jsError = nil;
    ctx.exceptionHandler = ^(JSContext *c, JSValue *e) { jsError = [e toString]; };
    [ctx evaluateScript:@"var console = { log: function(){}, warn: function(){}, error: function(){} };"
                         "var $pb = { _s: '', readString: function(){ return this._s; }, writeString: function(s){ this._s = String(s); } };"];
    [ctx evaluateScript:src];
    if (jsError) { if (error) *error = [@"Script lỗi: " stringByAppendingString:jsError]; return nil; }
    if ([ctx[@"main"] isUndefined]) { if (error) *error = @"Script không có hàm main(text)."; return nil; }
    ctx[@"$pb"][@"_s"] = text;
    JSValue *ret = [ctx[@"main"] callWithArguments:@[ text ]];
    __block NSString *out = nil;
    if (ret.isObject && [ret hasProperty:@"then"]) {
        void (^ok)(JSValue *) = ^(JSValue *v) { out = v.isString ? [v toString] : nil; };
        void (^fail)(JSValue *) = ^(JSValue *v) { jsError = [v toString]; };
        [ret invokeMethod:@"then" withArguments:@[ ok, fail ]];
    } else if (ret.isString) out = [ret toString];
    if (jsError || !out.length || [out hasPrefix:@"❌"]) {
        if (error) *error = jsError ? [@"Script lỗi: " stringByAppendingString:jsError] : (out.length ? out : @"Script không trả về nội dung.");
        return nil;
    }
    return out;
}

static UITextView *MVSABox(CGFloat h) {
    UITextView *t = [UITextView new];
    t.font = [UIFont systemFontOfSize:15];
    t.backgroundColor = UIColor.secondarySystemBackgroundColor;
    t.layer.cornerRadius = 10;
    t.textContainerInset = UIEdgeInsetsMake(8, 6, 8, 6);
    [t.heightAnchor constraintEqualToConstant:h].active = YES;
    return t;
}

static UILabel *MVSALabel(NSString *s) {
    UILabel *l = [UILabel new];
    l.text = s; l.numberOfLines = 0;
    l.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    l.textColor = UIColor.secondaryLabelColor;
    return l;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.title = [@"✨ Sửa " stringByAppendingString:self.name];
    __weak typeof(self) ws = self;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose primaryAction:[UIAction actionWithHandler:^(id _) {
        [ws dismissViewControllerAnimated:YES completion:nil];
    }]];

    _req = MVSABox(90);
    _req.text = @"";
    UIStackView *chips = [UIStackView new];
    chips.spacing = 6; chips.distribution = UIStackViewDistributionFillProportionally;
    NSArray *ideas = @[ @[ @"Thêm khu vực", @"Thêm đường/phố \"…\" vào danh sách khu vực" ],
                        @[ @"Đổi SĐT", @"Đổi số điện thoại liên hệ thành …" ],
                        @[ @"Thêm câu", @"Thêm 5 câu mở đầu / câu liên hệ mới cho đa dạng" ],
                        @[ @"Sửa lỗi", @"Tin mẫu bên dưới ra sai … (ví dụ sai giá / sai khu vực), sửa giúp" ] ];
    for (NSArray *idea in ideas) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:idea[0] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
        b.backgroundColor = UIColor.tertiarySystemFillColor; b.layer.cornerRadius = 12;
        NSString *fill = idea[1];
        [b addAction:[UIAction actionWithHandler:^(id _) { typeof(self) s = ws; if (!s) return; s->_req.text = fill; [s->_req becomeFirstResponder]; }] forControlEvents:UIControlEventTouchUpInside];
        [chips addArrangedSubview:b];
    }

    _sample = MVSABox(110);
    _sample.font = [UIFont systemFontOfSize:13];
    _sample.text = self.sampleText ?: @"";                                     // tin mẫu: tin chữ mới nhất (bảng) / bộ nhớ tạm (Cài đặt)

    _send = [UIButton buttonWithType:UIButtonTypeSystem];
    [_send setTitle:@"✨ Gửi cho Claude" forState:UIControlStateNormal];
    _send.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightBold];
    _send.backgroundColor = UIColor.systemBlueColor; [_send setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    _send.layer.cornerRadius = 12;
    [_send.heightAnchor constraintEqualToConstant:48].active = YES;
    [_send addTarget:self action:@selector(_ask) forControlEvents:UIControlEventTouchUpInside];

    _spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    _spin.hidesWhenStopped = YES;

    _result = [UILabel new];
    _result.numberOfLines = 0;
    _result.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];

    _save = [UIButton buttonWithType:UIButtonTypeSystem];
    [_save setTitle:@"💾 Lưu (giữ bản cũ để hoàn tác)" forState:UIControlStateNormal];
    _save.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
    _save.backgroundColor = UIColor.systemGreenColor; [_save setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    _save.layer.cornerRadius = 12; _save.hidden = YES;
    [_save.heightAnchor constraintEqualToConstant:48].active = YES;
    [_save addTarget:self action:@selector(_saveTapped) forControlEvents:UIControlEventTouchUpInside];

    UILabel *note = MVSALabel(@"Claude chỉ gửi về những chỗ cần sửa, máy tự ghép vào script rồi chạy thử với tin mẫu. Mỗi lần gửi Claude phải đọc cả script nên tốn hơn 1 lần viết lại tin.");
    note.font = [UIFont systemFontOfSize:12];

    UIStackView *col = [[UIStackView alloc] initWithArrangedSubviews:@[
        MVSALabel(@"Bạn muốn sửa gì?"), _req, chips,
        MVSALabel(@"Tin mẫu để chạy thử (sửa được)"), _sample,
        _send, _spin, _result, _save, note ]];
    col.axis = UILayoutConstraintAxisVertical; col.spacing = 10;
    col.translatesAutoresizingMaskIntoConstraints = NO;
    UIScrollView *sc = [UIScrollView new];
    sc.translatesAutoresizingMaskIntoConstraints = NO;
    sc.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    [self.view addSubview:sc];
    [sc addSubview:col];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [sc.topAnchor constraintEqualToAnchor:g.topAnchor], [sc.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [sc.leadingAnchor constraintEqualToAnchor:g.leadingAnchor], [sc.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [col.topAnchor constraintEqualToAnchor:sc.contentLayoutGuide.topAnchor constant:12],
        [col.bottomAnchor constraintEqualToAnchor:sc.contentLayoutGuide.bottomAnchor constant:-24],
        [col.leadingAnchor constraintEqualToAnchor:sc.frameLayoutGuide.leadingAnchor constant:16],
        [col.trailingAnchor constraintEqualToAnchor:sc.frameLayoutGuide.trailingAnchor constant:-16],
    ]];
}

- (void)_show:(NSString *)s color:(UIColor *)c { _result.text = s; _result.textColor = c ?: UIColor.labelColor; }

- (void)_ask {
    NSString *req = [_req.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!req.length) { [self _show:@"Nhập điều muốn sửa trước đã." color:UIColor.systemRedColor]; return; }
    NSString *key = MVSAPref(@"fbmAIKey");
    if ([key length] < 10) { [self _show:@"Chưa có API key Claude (Cài đặt → CopyHTPN → FBMagic · Claude AI)." color:UIColor.systemRedColor]; return; }
    [self.view endEditing:YES];
    _send.enabled = NO; _send.alpha = 0.5; _save.hidden = YES; self.proposed = nil;
    [_spin startAnimating];
    [self _show:@"Claude đang đọc script và sửa… (script dài có thể mất 30–90 giây)" color:UIColor.secondaryLabelColor];

    NSString *user = [NSString stringWithFormat:@"Yêu cầu: %@\n\nTin mẫu (dùng để chạy thử):\n%@\n\nFile %@:\n```js\n%@\n```", req, _sample.text ?: @"", self.name, self.source];
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:@"https://api.anthropic.com/v1/messages"]];
    r.HTTPMethod = @"POST"; r.timeoutInterval = 240;
    [r setValue:key forHTTPHeaderField:@"x-api-key"];
    [r setValue:@"2023-06-01" forHTTPHeaderField:@"anthropic-version"];
    [r setValue:@"application/json" forHTTPHeaderField:@"content-type"];
    r.HTTPBody = [NSJSONSerialization dataWithJSONObject:@{
        @"model": @"claude-sonnet-5-5", @"max_tokens": @8000, @"system": kMVSASystem,
        @"messages": @[ @{ @"role": @"user", @"content": user } ] } options:0 error:nil];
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
        dispatch_async(dispatch_get_main_queue(), ^{ [ws _gotReply:out error:err]; });
    }] resume];
}

- (void)_gotReply:(NSString *)out error:(NSString *)err {
    [_spin stopAnimating];
    _send.enabled = YES; _send.alpha = 1;
    [_send setTitle:@"✨ Gửi lại / yêu cầu khác" forState:UIControlStateNormal];
    if (!out) { [self _show:[@"❌ Lỗi: " stringByAppendingString:err ?: @"không rõ"] color:UIColor.systemRedColor]; return; }
    NSRange a = [out rangeOfString:@"{"], b = [out rangeOfString:@"}" options:NSBackwardsSearch];
    NSDictionary *plan = nil;
    if (a.location != NSNotFound && b.location != NSNotFound && b.location > a.location) {
        id v = [NSJSONSerialization JSONObjectWithData:[[out substringWithRange:NSMakeRange(a.location, b.location - a.location + 1)] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        if ([v isKindOfClass:NSDictionary.class]) plan = v;
    }
    if (!plan) { [self _show:@"❌ Claude trả lời không đúng định dạng, bấm gửi lại." color:UIColor.systemRedColor]; return; }
    NSString *summary = [plan[@"summary"] isKindOfClass:NSString.class] ? plan[@"summary"] : @"";
    NSArray *edits = [plan[@"edits"] isKindOfClass:NSArray.class] ? plan[@"edits"] : @[];
    if (!edits.count) { [self _show:[@"Claude không sửa gì: " stringByAppendingString:summary] color:UIColor.systemOrangeColor]; return; }

    // ghép từng chỗ sửa: đoạn "find" phải có đúng 1 lần
    NSMutableString *src = [self.source mutableCopy];
    NSMutableString *report = [NSMutableString stringWithFormat:@"📝 %@\n\n", summary];
    NSUInteger k = 0;
    for (NSDictionary *e in edits) {
        k++;
        NSString *f = [e[@"find"] isKindOfClass:NSString.class] ? e[@"find"] : nil, *rp = [e[@"replace"] isKindOfClass:NSString.class] ? e[@"replace"] : nil;
        if (!f.length || !rp) { [self _show:[NSString stringWithFormat:@"❌ Chỗ sửa %lu thiếu dữ liệu, bấm gửi lại.", (unsigned long)k] color:UIColor.systemRedColor]; return; }
        NSUInteger n = [src componentsSeparatedByString:f].count - 1;
        if (n != 1) {
            [self _show:[NSString stringWithFormat:@"❌ Chỗ sửa %lu không ghép được (đoạn cần thay xuất hiện %lu lần). Bấm gửi lại.", (unsigned long)k, (unsigned long)n] color:UIColor.systemRedColor];
            return;
        }
        [src replaceOccurrencesOfString:f withString:rp options:0 range:NSMakeRange(0, src.length)];
        NSString *(^cut)(NSString *) = ^(NSString *s) { s = [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]; return s.length > 160 ? [[s substringToIndex:160] stringByAppendingString:@"…"] : s; };
        [report appendFormat:@"%lu)\n− %@\n+ %@\n\n", (unsigned long)k, cut(f), cut(rp)];
    }

    // chạy thử với tin mẫu
    NSString *testErr = nil;
    NSString *res = _sample.text.length ? [MVScriptAIEdit runSource:src input:_sample.text error:&testErr] : nil;
    if (_sample.text.length && !res) {
        [report appendFormat:@"🧪 Chạy thử: ❌ %@\nKhông lưu được bản lỗi. Bấm gửi lại hoặc ghi rõ hơn yêu cầu.", testErr ?: @"script lỗi"];
        [self _show:report color:UIColor.systemRedColor];
        return;
    }
    if (res) [report appendFormat:@"🧪 Chạy thử: ✓ chạy được\n%@", res.length > 700 ? [[res substringToIndex:700] stringByAppendingString:@"…"] : res];
    self.proposed = src;
    _save.hidden = NO;
    [self _show:report color:UIColor.labelColor];
}

- (void)_saveTapped {
    if (!self.proposed.length) return;
    if (self.saveBlock) self.saveBlock(self.proposed);
    self.source = self.proposed; self.proposed = nil;
    _save.hidden = YES;
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    [self _show:[NSString stringWithFormat:@"✓ Đã lưu %@. Nút CC / NC và thư mục dùng script này chạy bản mới ngay.\nMuốn quay lại: Script đã thêm → %@ → ↩ Lấy lại bản trước.", self.name, self.name] color:UIColor.systemGreenColor];
}

@end
