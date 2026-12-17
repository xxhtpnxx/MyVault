#import "MVScriptArea.h"
#import "MVScriptRunner.h"
#import "MVKeyBar.h"
#import "MVStore.h"
#import "MVShared.h"
#import "MVToast.h"

@interface MVScriptAreaController ()
@property (nonatomic) BOOL cc;                 // NO = NC (phố), YES = CC (chung cư)
@property (nonatomic, copy) NSString *scriptName;
@property (nonatomic, copy) NSString *text;    // nội dung file đang sửa
@property (nonatomic, strong) NSArray<NSString *> *keys;
@property (nonatomic, strong) UITextField *field;
@end

@implementation MVScriptAreaController

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (NSString *)_dict { return self.cc ? @"APARTMENT_PROJECTS" : @"STREET_SYNONYMS"; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Khu vực & Chung cư";
    self.view.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[ @"🏠 NC — Phố", @"🏢 CC — Chung cư" ]];
    seg.selectedSegmentIndex = 0;
    [seg addTarget:self action:@selector(_switch:) forControlEvents:UIControlEventValueChanged];
    self.navigationItem.titleView = seg;
    [self _reload];
}

- (void)_switch:(UISegmentedControl *)s { self.cc = s.selectedSegmentIndex == 1; [self _reload]; }

- (void)_reload {
    self.scriptName = [MVKeyBar buttonScriptName:self.cc];
    self.text = self.scriptName ? [MVScriptRunner readScriptText:self.scriptName] : nil;
    self.keys = self.text ? [MVScriptRunner keysInText:self.text dict:[self _dict]] : @[];
    [self.tableView reloadData];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)t { return 2; }
- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s {
    return s == 0 ? 1 : (NSInteger)self.keys.count;
}
- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    if (s == 0) return self.cc ? @"Thêm tên chung cư" : @"Thêm tên phố / khu vực";
    return [NSString stringWithFormat:@"Đang có (%lu)", (unsigned long)self.keys.count];
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (s != 0) return nil;
    if (!self.text) return @"Chưa gán script cho nút này. Vào ⚙︎ › Script để chọn file, rồi quay lại.";
    return self.cc ? @"Gõ tên chung cư rồi bấm Thêm. Script sẽ tự nhận các kiểu viết (chung cư X, cc X, toà X)."
                   : @"Gõ tên phố rồi bấm Thêm. Script sẽ tự nhận các kiểu viết (phố X, ngõ X, đường X).";
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section == 0) {
        UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        UITextField *f = [[UITextField alloc] initWithFrame:CGRectInset(c.contentView.bounds, 16, 0)];
        f.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        f.placeholder = self.cc ? @"Vd: The K Park" : @"Vd: Yên Bình";
        f.returnKeyType = UIReturnKeyDone;
        f.delegate = (id)self;
        f.clearButtonMode = UITextFieldViewModeWhileEditing;
        f.enabled = self.text != nil;
        [c.contentView addSubview:f];
        self.field = f;
        UIButton *add = [UIButton buttonWithType:UIButtonTypeSystem];
        [add setTitle:@"Thêm" forState:UIControlStateNormal];
        add.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        [add addTarget:self action:@selector(_add) forControlEvents:UIControlEventTouchUpInside];
        [add sizeToFit];
        c.accessoryView = add;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
        return c;
    }
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.textLabel.text = self.keys[ip.row];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    return c;
}

- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip { return ip.section == 1; }
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)e forRowAtIndexPath:(NSIndexPath *)ip {
    if (e != UITableViewCellEditingStyleDelete) return;
    NSString *name = self.keys[ip.row];
    NSString *nt = [MVScriptRunner text:self.text removeKey:name dict:[self _dict]];
    [self _save:nt note:[@"Đã bỏ: " stringByAppendingString:name]];
}

- (BOOL)textFieldShouldReturn:(UITextField *)f { [self _add]; return NO; }

- (void)_add {
    NSString *name = [self.field.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!name.length || !self.text) return;
    NSString *nt = [MVScriptRunner text:self.text addKey:name dict:[self _dict] cc:self.cc];
    if (!nt) { [MVToast showMessage:[name stringByAppendingString:@" đã có trong danh sách"]]; return; }
    self.field.text = @"";
    [self.field resignFirstResponder];
    [self _save:nt note:[@"Đã thêm: " stringByAppendingString:name]];
}

- (void)_save:(NSString *)newText note:(NSString *)note {
    if (!newText) return;
    self.text = newText;
    self.keys = [MVScriptRunner keysInText:newText dict:[self _dict]];
    // ghi bản local (hiện ngay) + nhờ SpringBoard lưu vào Scripts gốc rồi đồng bộ lại cho mọi app
    NSString *err = nil;
    [MVScriptRunner importScriptText:newText name:self.scriptName error:&err];
    [[MVStore shared] sendCommand:@{ @"op": @"saveScriptText", @"name": self.scriptName ?: @"", @"text": newText }];
    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
    [MVToast showMessage:note];
    [self.tableView reloadData];
}

@end
