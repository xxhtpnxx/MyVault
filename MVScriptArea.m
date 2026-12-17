#import "MVScriptArea.h"
#import "MVScriptRunner.h"
#import "MVKeyBar.h"
#import "MVStore.h"
#import "MVShared.h"
#import "MVToast.h"

// Mode: 0 = NC phố, 1 = CC chung cư (kèm khu vực tiêu đề), 2 = Nổi bật (CC, HL_EXTRA)
@interface MVScriptAreaController ()
@property (nonatomic) NSInteger mode;
@property (nonatomic, copy) NSString *scriptName;
@property (nonatomic, copy) NSString *text;
@property (nonatomic, strong) NSArray<NSString *> *keys;
@end

@implementation MVScriptAreaController

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (BOOL)_cc { return self.mode != 0; }
- (NSString *)_dict { return self.mode == 0 ? @"STREET_SYNONYMS" : (self.mode == 1 ? @"APARTMENT_PROJECTS" : @"HL_EXTRA"); }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Khu vực · Chung cư · Nổi bật";
    self.view.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[ @"🏠 Phố", @"🏢 Chung cư", @"✨ Nổi bật" ]];
    seg.selectedSegmentIndex = 0;
    [seg addTarget:self action:@selector(_switch:) forControlEvents:UIControlEventValueChanged];
    self.navigationItem.titleView = seg;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(_addTapped)];
    [self _reload];
}

- (void)_switch:(UISegmentedControl *)s { self.mode = s.selectedSegmentIndex; [self _reload]; }

- (void)_reload {
    self.scriptName = [MVKeyBar buttonScriptName:[self _cc]];   // Nổi bật dùng script CC
    self.text = self.scriptName ? [MVScriptRunner readScriptText:self.scriptName] : nil;
    self.keys = self.text ? [MVScriptRunner keysInText:self.text dict:[self _dict]] : @[];
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return (NSInteger)self.keys.count; }

- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return [NSString stringWithFormat:@"Đang có (%lu) — bấm + để thêm", (unsigned long)self.keys.count];
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (!self.text) return @"Chưa gán script cho nút này. Vào ⚙︎ › Script để chọn file, rồi quay lại.";
    if (self.mode == 0) return @"Tên phố. Script tự nhận: phố X, ngõ X, đường X. Vuốt trái để xoá.";
    if (self.mode == 1) return @"Tên chung cư kèm khu vực hiện trên tiêu đề (vd Mỗ Lao). Vuốt trái để xoá.";
    return @"Cụm hiện trên tiêu đề (vd Có PCCC) + chữ để nhận (vd pccc, phong chay). Vuốt trái để xoá.";
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    NSString *name = self.keys[ip.row];
    c.textLabel.text = name;
    if (self.mode == 1) c.detailTextLabel.text = [MVScriptRunner titleAreaFor:name inText:self.text] ?: @"Hà Đông";
    c.detailTextLabel.textColor = [UIColor colorWithRed:0.52 green:0.72 blue:0.92 alpha:1];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    return c;
}

- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip { return YES; }
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)e forRowAtIndexPath:(NSIndexPath *)ip {
    if (e != UITableViewCellEditingStyleDelete) return;
    NSString *name = self.keys[ip.row];
    NSString *nt = [MVScriptRunner text:self.text removeKey:name dict:[self _dict]];
    if (self.mode == 1) nt = [MVScriptRunner text:nt removeKey:name dict:@"PROJECT_TITLE_AREAS"];
    [self _save:nt note:[@"Đã bỏ: " stringByAppendingString:name]];
}

- (void)_addTapped {
    if (!self.text) { [MVToast showMessage:@"Chưa gán script cho nút này"]; return; }
    NSString *title = self.mode == 0 ? @"Thêm phố / khu vực" : (self.mode == 1 ? @"Thêm chung cư" : @"Thêm cụm nổi bật");
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = self.mode == 0 ? @"Tên phố (vd Yên Bình)" : (self.mode == 1 ? @"Tên chung cư (vd The K Park)" : @"Cụm hiện trên tiêu đề (vd Có PCCC)"); f.autocapitalizationType = UITextAutocapitalizationTypeWords; }];
    if (self.mode == 1) [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = @"Khu vực trên tiêu đề (vd Mỗ Lao)"; f.autocapitalizationType = UITextAutocapitalizationTypeWords; }];
    if (self.mode == 2) [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = @"Chữ để nhận (vd pccc, phong chay)"; }];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Thêm" style:UIAlertActionStyleDefault handler:^(id _) {
        NSString *name = [a.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!name.length) return;
        NSString *second = a.textFields.count > 1 ? [a.textFields[1].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] : nil;
        [self _add:name second:second];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_add:(NSString *)name second:(NSString *)second {
    NSString *nt = self.text;
    if (self.mode == 2) {                                  // Nổi bật: cần móc HL_EXTRA vào script
        nt = [MVScriptRunner ensureHighlightHook:nt];
        if (!nt) { [MVToast showMessage:@"Script này chưa hỗ trợ cụm nổi bật (chỉ dùng cho script Chung cư)"]; return; }
        NSMutableArray *syn = [NSMutableArray array];
        for (NSString *p in [(second.length ? second : name) componentsSeparatedByString:@","]) {
            NSString *s = [p stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if (s.length) [syn addObject:s];
        }
        NSString *r = [MVScriptRunner text:nt insertKey:name dict:@"HL_EXTRA" syn:syn];
        if (!r) { [MVToast showMessage:[name stringByAppendingString:@" đã có"]]; return; }
        [self _save:r note:[@"Đã thêm: " stringByAppendingString:name]];
        return;
    }
    NSString *r = [MVScriptRunner text:nt addKey:name dict:[self _dict] cc:[self _cc]];
    if (!r) { [MVToast showMessage:[name stringByAppendingString:@" đã có trong danh sách"]]; return; }
    if (self.mode == 1 && second.length) r = [MVScriptRunner text:r setTitleArea:second forKey:name];
    [self _save:r note:[@"Đã thêm: " stringByAppendingString:name]];
}

- (void)_save:(NSString *)newText note:(NSString *)note {
    if (!newText) return;
    self.text = newText;
    self.keys = [MVScriptRunner keysInText:newText dict:[self _dict]];
    NSString *err = nil;
    [MVScriptRunner importScriptText:newText name:self.scriptName error:&err];
    [[MVStore shared] sendCommand:@{ @"op": @"saveScriptText", @"name": self.scriptName ?: @"", @"text": newText }];
    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
    [MVToast showMessage:note];
    [self.tableView reloadData];
}

@end
