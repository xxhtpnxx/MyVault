#import "MVAIVoice.h"

NSArray<NSString *> *MVAIVoiceClean(id v) {
    if (![v isKindOfClass:NSArray.class]) return @[];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *s in v) {
        if (![s isKindOfClass:NSString.class]) continue;
        NSString *t = [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (t.length >= 20) [out addObject:t];
        if (out.count >= kMVAIVoiceMax) break;
    }
    return out;
}

// Màn gõ / sửa 1 bài mẫu
@interface MVAIVoiceText : UIViewController
@property (nonatomic, copy) NSString *text;
@property (nonatomic, copy) void (^done)(NSString *text);
@end
@implementation MVAIVoiceText { UITextView *_tv; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.title = self.text.length ? @"Sửa bài mẫu" : @"Bài mẫu mới";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(_save)];
    _tv = [UITextView new];
    _tv.font = [UIFont systemFontOfSize:15];
    _tv.text = self.text;
    _tv.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    _tv.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_tv];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_tv.topAnchor constraintEqualToAnchor:g.topAnchor constant:8],
        [_tv.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:12],
        [_tv.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-12],
        [_tv.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-8],
    ]];
}
- (void)viewDidAppear:(BOOL)a { [super viewDidAppear:a]; if (!self.text.length) [_tv becomeFirstResponder]; }
- (void)_save {
    NSString *t = [_tv.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (t.length < 20) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Bài mẫu quá ngắn" message:@"Dán 1 bài đăng hoàn chỉnh bạn tự viết (ít nhất vài dòng)." preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    if (self.done) self.done(t);
    [self.navigationController popViewControllerAnimated:YES];
}
@end

@implementation MVAIVoiceEditor {
    NSMutableArray<NSString *> *_s;
    void (^_save)(NSArray<NSString *> *);
}

+ (instancetype)editorWithSamples:(NSArray<NSString *> *)samples save:(void (^)(NSArray<NSString *> *))save {
    MVAIVoiceEditor *e = [[MVAIVoiceEditor alloc] initWithStyle:UITableViewStyleInsetGrouped];
    e->_s = [MVAIVoiceClean(samples) mutableCopy];
    e->_save = [save copy];
    return e;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"✍️ Giọng viết của bạn";
}

- (void)_commit { if (_save) _save([_s copy]); [self.tableView reloadData]; }

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)sec { return sec == 0 ? (NSInteger)_s.count : 2; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)sec {
    return sec == 0 ? [NSString stringWithFormat:@"Bài mẫu (%lu/%d)", (unsigned long)_s.count, kMVAIVoiceMax] : @"Thêm bài mẫu";
}
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)sec {
    return sec == 1 ? @"Dán những bài bạn TỰ VIẾT và ưng nhất. AI chỉ học cách viết (bố cục, emoji, câu chữ, hashtag), không lấy thông tin nhà trong bài mẫu. Bật/tắt dùng giọng này ở Cài đặt → CopyHTPN → Facebook. Trong bảng 💬 Chat AI có nút ⭐ để lưu bản AI vừa ưng làm mẫu." : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"C"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"C"];
    c.textLabel.numberOfLines = ip.section == 0 ? 3 : 1;
    c.textLabel.font = [UIFont systemFontOfSize:ip.section == 0 ? 13 : 15];
    c.textLabel.textColor = ip.section == 0 ? UIColor.labelColor : UIColor.systemBlueColor;
    c.accessoryType = ip.section == 0 ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    if (ip.section == 0) c.textLabel.text = _s[ip.row];
    else c.textLabel.text = ip.row == 0 ? @"📋 Dán bài từ bộ nhớ tạm" : @"✏️ Gõ / dán bài mới…";
    return c;
}

- (void)_pushText:(NSString *)text row:(NSInteger)row {
    MVAIVoiceText *t = [MVAIVoiceText new];
    t.text = text;
    __weak typeof(self) ws = self;
    t.done = ^(NSString *s) {
        typeof(self) me = ws; if (!me) return;
        if (row >= 0 && row < (NSInteger)me->_s.count) me->_s[row] = s;
        else { [me->_s addObject:s]; while (me->_s.count > kMVAIVoiceMax) [me->_s removeObjectAtIndex:0]; }
        [me _commit];
    };
    [self.navigationController pushViewController:t animated:YES];
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0) { [self _pushText:_s[ip.row] row:ip.row]; return; }
    if (_s.count >= kMVAIVoiceMax) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Đã đủ 5 bài mẫu" message:@"Thêm bài mới sẽ thay bài cũ nhất. Hoặc vuốt trái để xoá bớt." preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        NSInteger r = ip.row;
        __weak typeof(self) ws = self;
        [a addAction:[UIAlertAction actionWithTitle:@"Thay bài cũ nhất" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [ws _addRow:r]; }]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    [self _addRow:ip.row];
}

- (void)_addRow:(NSInteger)row {
    if (row == 0) {
        NSString *p = [UIPasteboard.generalPasteboard.string stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (p.length < 20) {
            UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Bộ nhớ tạm trống" message:@"Chép 1 bài đăng bạn ưng rồi bấm lại." preferredStyle:UIAlertControllerStyleAlert];
            [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
            [self presentViewController:a animated:YES completion:nil];
            return;
        }
        [_s addObject:p];
        while (_s.count > kMVAIVoiceMax) [_s removeObjectAtIndex:0];
        [self _commit];
        return;
    }
    [self _pushText:@"" row:-1];
}

- (BOOL)tableView:(UITableView *)tv canEditRowAtIndexPath:(NSIndexPath *)ip { return ip.section == 0; }
- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)ip {
    if (style != UITableViewCellEditingStyleDelete || ip.section != 0) return;
    [_s removeObjectAtIndex:ip.row];
    [self _commit];
}
@end
