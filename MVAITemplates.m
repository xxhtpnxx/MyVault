#import "MVAITemplates.h"

NSArray<NSDictionary *> *MVAIDefaultTemplates(void) {
    return @[
        @{ @"name": @"Chuẩn (🏠 📍 💰)", @"body":
            @"✨ Cho Thuê <loại nhà> <tên dự án/phố/khu> [<diện tích> - <số phòng ngủ hoặc số tầng>] | <điểm nổi bật> 📌\n\n"
            @"🏠 Tổng quan căn <hộ/nhà>:\n• <ý 1>\n• <ý 2>\n• <…>\n\n"
            @"📍 Khu vực & Vị trí:\n• <vị trí, đường, tiện ích quanh>\n\n"
            @"💰 Giá thuê: <giá>\n\n"
            @"📞 Hẹn xem thực tế: {SĐT}\n\n"
            @"<3-5 hashtag viết thường không dấu>" },
        @{ @"name": @"Ngắn gọn", @"body":
            @"🏡 <loại nhà> <khu vực> – <diện tích>, <số tầng/phòng ngủ>\n"
            @"✔️ <2-3 ý nổi bật, mỗi ý 1 dòng>\n"
            @"💵 <giá>\n"
            @"☎️ {SĐT}\n"
            @"<3 hashtag viết thường không dấu>" },
        @{ @"name": @"Chủ nhà tự đăng", @"body":
            @"Nhà mình cần cho thuê <loại nhà> ở <khu vực> 🙏\n"
            @"- <diện tích, số tầng/phòng>\n- <nội thất, tiện ích>\n- <vị trí, đi lại>\n"
            @"Giá <giá>, ai cần liên hệ mình nhé: {SĐT}\n"
            @"<3 hashtag viết thường không dấu>" },
        @{ @"name": @"Văn phòng · kinh doanh", @"body":
            @"🏢 CHO THUÊ <loại nhà> LÀM VĂN PHÒNG / KINH DOANH – <khu vực>\n\n"
            @"📐 Quy mô: <diện tích> x <số tầng>, mặt tiền <m>\n"
            @"🎯 Phù hợp: <công năng phù hợp>\n"
            @"📍 Vị trí: <đường, khu, kết nối>\n"
            @"💰 Giá: <giá>\n"
            @"📞 {SĐT}\n\n"
            @"<3-5 hashtag viết thường không dấu>" },
    ];
}

NSArray<NSDictionary *> *MVAITemplatesFrom(id raw) {
    NSMutableArray *o = [NSMutableArray array];
    if ([raw isKindOfClass:NSArray.class])
        for (NSDictionary *d in raw)
            if ([d isKindOfClass:NSDictionary.class] && [d[@"name"] isKindOfClass:NSString.class] && [d[@"body"] isKindOfClass:NSString.class] && [d[@"body"] length])
                [o addObject:@{ @"name": d[@"name"], @"body": d[@"body"] }];
    return o.count ? o : MVAIDefaultTemplates();
}

// Sửa 1 mẫu: tên + khung bài
@interface MVAITemplateBody : UIViewController
@property (nonatomic, copy) NSDictionary *tpl;
@property (nonatomic, copy) void (^onDone)(NSDictionary *tpl);
@end
@implementation MVAITemplateBody {
    UITextField *_name;
    UITextView *_body;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.tpl ? @"Sửa mẫu bài" : @"Mẫu bài mới";
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(_save)];
    _name = [UITextField new];
    _name.translatesAutoresizingMaskIntoConstraints = NO;
    _name.placeholder = @"Tên mẫu, vd: Chung cư ngắn";
    _name.text = self.tpl[@"name"];
    _name.borderStyle = UITextBorderStyleRoundedRect;
    _name.clearButtonMode = UITextFieldViewModeWhileEditing;
    UILabel *hint = [UILabel new];
    hint.translatesAutoresizingMaskIntoConstraints = NO;
    hint.numberOfLines = 0;
    hint.font = [UIFont systemFontOfSize:12];
    hint.textColor = UIColor.secondaryLabelColor;
    hint.text = @"Khung bài để AI viết theo. Dùng <…> cho chỗ AI tự điền (vd <giá>, <khu vực>), giữ nguyên emoji, xuống dòng như bài thật. {SĐT} = số trong \"SĐT trong bài AI\".";
    _body = [UITextView new];
    _body.translatesAutoresizingMaskIntoConstraints = NO;
    _body.font = [UIFont systemFontOfSize:15];
    _body.layer.cornerRadius = 10;
    _body.text = self.tpl[@"body"] ?: @"✨ <tiêu đề>\n\n🏠 <tổng quan>\n\n📍 <vị trí>\n\n💰 Giá: <giá>\n\n📞 {SĐT}";
    [self.view addSubview:_name]; [self.view addSubview:hint]; [self.view addSubview:_body];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_name.topAnchor constraintEqualToAnchor:g.topAnchor constant:12],
        [_name.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:16],
        [_name.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-16],
        [_name.heightAnchor constraintEqualToConstant:40],
        [hint.topAnchor constraintEqualToAnchor:_name.bottomAnchor constant:8],
        [hint.leadingAnchor constraintEqualToAnchor:_name.leadingAnchor],
        [hint.trailingAnchor constraintEqualToAnchor:_name.trailingAnchor],
        [_body.topAnchor constraintEqualToAnchor:hint.bottomAnchor constant:8],
        [_body.leadingAnchor constraintEqualToAnchor:_name.leadingAnchor],
        [_body.trailingAnchor constraintEqualToAnchor:_name.trailingAnchor],
    ]];
    if (@available(iOS 15.0, *)) [_body.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor constant:-10].active = YES;
    else [_body.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-260].active = YES;
}
- (void)_save {
    NSString *n = [_name.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSString *b = [_body.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!b.length) return;
    if (!n.length) n = @"Mẫu mới";
    if (self.onDone) self.onDone(@{ @"name": n, @"body": b });
    [self.navigationController popViewControllerAnimated:YES];
}
@end

@implementation MVAITemplateEditor {
    NSMutableArray<NSDictionary *> *_list;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Mẫu bài AI";
    _list = [MVAITemplatesFrom(self.templates) mutableCopy];
    self.navigationItem.rightBarButtonItems = @[
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(_add)],
        self.editButtonItem];
}
- (void)_save { if (self.onSave) self.onSave([_list copy]); [self.tableView reloadData]; }
- (void)_open:(NSInteger)row {
    MVAITemplateBody *b = [MVAITemplateBody new];
    b.tpl = row >= 0 ? _list[row] : nil;
    __weak typeof(self) ws = self;
    b.onDone = ^(NSDictionary *t) {
        __strong typeof(ws) s = ws; if (!s) return;
        if (row >= 0) s->_list[row] = t; else [s->_list addObject:t];
        [s _save];
    };
    [self.navigationController pushViewController:b animated:YES];
}
- (void)_add { [self _open:-1]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return s == 0 ? _list.count : 1; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s { return s == 0 ? [NSString stringWithFormat:@"%lu mẫu · bấm nút AI để chọn", (unsigned long)_list.count] : nil; }
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return s == 0 ? @"Chạm để sửa khung bài, ＋ để thêm mẫu, Sửa để kéo đổi thứ tự / xoá. Mẫu đầu tiên đứng đầu menu nút AI." : nil;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    if (self.cellColor) c.backgroundColor = self.cellColor;
    if (ip.section == 1) {
        c.textLabel.text = @"Khôi phục mẫu mặc định";
        c.textLabel.textColor = UIColor.systemRedColor;
        return c;
    }
    NSDictionary *t = _list[ip.row];
    c.textLabel.text = [NSString stringWithFormat:@"%ld. %@", (long)ip.row + 1, t[@"name"]];
    c.detailTextLabel.text = [t[@"body"] stringByReplacingOccurrencesOfString:@"\n" withString:@"  "];
    c.detailTextLabel.numberOfLines = 2;
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    c.imageView.image = [UIImage systemImageNamed:@"sparkles"];
    c.imageView.tintColor = UIColor.systemPurpleColor;
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 1) { _list = [MVAIDefaultTemplates() mutableCopy]; [self _save]; return; }
    [self _open:ip.row];
}
- (BOOL)tableView:(UITableView *)tv canEditRowAtIndexPath:(NSIndexPath *)ip { return ip.section == 0; }
- (BOOL)tableView:(UITableView *)tv canMoveRowAtIndexPath:(NSIndexPath *)ip { return ip.section == 0; }
- (NSIndexPath *)tableView:(UITableView *)tv targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)f toProposedIndexPath:(NSIndexPath *)t {
    return t.section == 0 ? t : [NSIndexPath indexPathForRow:_list.count - 1 inSection:0];
}
- (void)tableView:(UITableView *)tv moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    NSDictionary *x = _list[from.row]; [_list removeObjectAtIndex:from.row]; [_list insertObject:x atIndex:to.row];
    dispatch_async(dispatch_get_main_queue(), ^{ [self _save]; });
}
- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
    if (st == UITableViewCellEditingStyleDelete && _list.count > 1) { [_list removeObjectAtIndex:ip.row]; [self _save]; }
}
@end
