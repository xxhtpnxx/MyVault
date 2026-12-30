#import "MVAIChips.h"

NSArray<NSDictionary *> *MVAIChipsDefault(void) {
    return @[
        @{ @"t": @"Người thật",   @"c": @"Viết như người thật đăng" },
        @{ @"t": @"Kiểu Gemini",  @"c": @"Viết kiểu app Gemini: tiêu đề in hoa, 1 câu giới thiệu, gạch đầu dòng từng mục" },
        @{ @"t": @"Ngắn hơn",     @"c": @"Ngắn hơn nữa" },
        @{ @"t": @"Thêm cảm xúc", @"c": @"Thêm cảm xúc" },
        @{ @"t": @"Bỏ emoji",     @"c": @"Bỏ hết emoji" },
        @{ @"t": @"Kiểu khác",    @"c": @"Viết kiểu khác hẳn" },
        @{ @"t": @"Thêm hashtag", @"c": @"Thêm hashtag" },
    ];
}

NSArray<NSDictionary *> *MVAIChipsClean(id v) {
    if (![v isKindOfClass:NSArray.class]) return nil;
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *d in v) {
        if (![d isKindOfClass:NSDictionary.class]) continue;
        NSString *t = d[@"t"], *c = d[@"c"];
        if (![t isKindOfClass:NSString.class] || ![c isKindOfClass:NSString.class] || !t.length || !c.length) continue;
        [out addObject:@{ @"t": t, @"c": c }];
    }
    return out.count ? out : nil;
}

void MVAIChipEditAlert(UIViewController *from, NSDictionary *chip, void (^done)(NSDictionary *chip)) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:chip ? @"Sửa nút lệnh" : @"Thêm nút lệnh"
                                                               message:@"Tên nút ngắn gọn; câu lệnh là yêu cầu gửi cho AI"
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = @"Tên nút, vd: Người thật"; f.text = chip[@"t"]; }];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = @"Câu lệnh, vd: Viết như người thật đăng, xưng mình"; f.text = chip[@"c"]; }];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *wa = a;
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSCharacterSet *ws = NSCharacterSet.whitespaceAndNewlineCharacterSet;
        NSString *t = [wa.textFields[0].text stringByTrimmingCharactersInSet:ws] ?: @"";
        NSString *c = [wa.textFields[1].text stringByTrimmingCharactersInSet:ws] ?: @"";
        if (!c.length) return;
        if (!t.length) t = c.length > 14 ? [[c substringToIndex:14] stringByAppendingString:@"…"] : c;
        done(@{ @"t": t, @"c": c });
    }]];
    [from presentViewController:a animated:YES completion:nil];
}

@implementation MVAIChipsEditor {
    NSMutableArray<NSDictionary *> *_chips;
    void (^_save)(NSArray<NSDictionary *> *);
}

+ (instancetype)editorWithChips:(NSArray<NSDictionary *> *)chips save:(void (^)(NSArray<NSDictionary *> *))save {
    MVAIChipsEditor *e = [[MVAIChipsEditor alloc] initWithStyle:UITableViewStyleInsetGrouped];
    e->_chips = [(MVAIChipsClean(chips) ?: MVAIChipsDefault()) mutableCopy];
    e->_save = [save copy];
    return e;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Nút lệnh AI";
    UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(_add)];
    self.navigationItem.rightBarButtonItems = @[ add, self.editButtonItem ];
}

- (void)_commit { if (_save) _save([_chips copy]); [self.tableView reloadData]; }

- (void)_add {
    __weak typeof(self) ws = self;
    MVAIChipEditAlert(self, nil, ^(NSDictionary *chip) {
        typeof(self) s = ws; if (!s) return;
        [s->_chips addObject:chip]; [s _commit];
    });
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)sec { return sec == 0 ? (NSInteger)_chips.count : 1; }
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)sec {
    return sec == 0 ? @"Chạm để sửa · vuốt trái để xoá · bấm Sửa để kéo đổi thứ tự · ＋ để thêm. Nút hiện ở bảng 💬 Chat AI (nút AI trên bàn phím)." : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"C"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"C"];
    if (ip.section == 1) {
        c.textLabel.text = @"↺ Khôi phục nút mặc định";
        c.textLabel.textColor = UIColor.systemRedColor;
        c.detailTextLabel.text = nil;
        return c;
    }
    NSDictionary *d = _chips[ip.row];
    c.textLabel.text = d[@"t"];
    c.textLabel.textColor = UIColor.labelColor;
    c.detailTextLabel.text = d[@"c"];
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    c.detailTextLabel.numberOfLines = 2;
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    __weak typeof(self) ws = self;
    if (ip.section == 1) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Khôi phục nút mặc định?" message:@"Các nút bạn tự thêm/sửa sẽ mất" preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        [a addAction:[UIAlertAction actionWithTitle:@"Khôi phục" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
            typeof(self) s = ws; if (!s) return;
            s->_chips = [MVAIChipsDefault() mutableCopy]; [s _commit];
        }]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    NSInteger row = ip.row;
    MVAIChipEditAlert(self, _chips[row], ^(NSDictionary *chip) {
        typeof(self) s = ws; if (!s || row >= (NSInteger)s->_chips.count) return;
        s->_chips[row] = chip; [s _commit];
    });
}

- (BOOL)tableView:(UITableView *)tv canEditRowAtIndexPath:(NSIndexPath *)ip { return ip.section == 0; }
- (BOOL)tableView:(UITableView *)tv canMoveRowAtIndexPath:(NSIndexPath *)ip { return ip.section == 0; }
- (NSIndexPath *)tableView:(UITableView *)tv targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)from toProposedIndexPath:(NSIndexPath *)to {
    return to.section == 0 ? to : [NSIndexPath indexPathForRow:(NSInteger)_chips.count - 1 inSection:0];
}
- (void)tableView:(UITableView *)tv moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    NSDictionary *d = _chips[from.row];
    [_chips removeObjectAtIndex:from.row];
    [_chips insertObject:d atIndex:to.row];
    if (_save) _save([_chips copy]);
}
- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)ip {
    if (style != UITableViewCellEditingStyleDelete || ip.section != 0) return;
    [_chips removeObjectAtIndex:ip.row];
    if (_save) _save([_chips copy]);
    [tv deleteRowsAtIndexPaths:@[ ip ] withRowAnimation:UITableViewRowAnimationAutomatic];
}
@end
