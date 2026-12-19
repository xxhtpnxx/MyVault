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
    if (self.mode == 2) {                                   // Nổi bật: áp cho cả NC lẫn CC
        NSString *cc = [MVScriptRunner readScriptText:[MVKeyBar buttonScriptName:YES]];
        NSString *nc = [MVScriptRunner readScriptText:[MVKeyBar buttonScriptName:NO]];
        NSMutableArray *k = [[MVScriptRunner keysInText:(cc ?: @"") dict:@"HL_EXTRA"] mutableCopy];
        for (NSString *x in [MVScriptRunner keysInText:(nc ?: @"") dict:@"HL_EXTRA"]) if (![k containsObject:x]) [k addObject:x];
        self.scriptName = nil;
        self.text = (cc || nc) ? @"ok" : nil;
        self.keys = k;
        [self.tableView reloadData];
        return;
    }
    self.scriptName = [MVKeyBar buttonScriptName:[self _cc]];
    self.text = self.scriptName ? [MVScriptRunner readScriptText:self.scriptName] : nil;
    self.keys = self.text ? [MVScriptRunner keysInText:self.text dict:[self _dict]] : @[];
    [self.tableView reloadData];
}

// ghi 1 script: móc hook + thêm/bớt cụm nổi bật, lưu + đồng bộ
- (BOOL)_applyHighlight:(NSString *)scriptName add:(BOOL)add name:(NSString *)name syn:(NSArray *)syn {
    NSString *txt = [MVScriptRunner readScriptText:scriptName];
    if (!txt) return NO;
    if (add) {
        NSString *hooked = [MVScriptRunner ensureHighlightHook:txt];
        if (!hooked) return NO;
        NSString *r = [MVScriptRunner text:hooked insertKey:name dict:@"HL_EXTRA" syn:syn];
        txt = r ?: hooked;                                 // r nil = đã có; vẫn lưu hook
    } else {
        txt = [MVScriptRunner text:txt removeKey:name dict:@"HL_EXTRA"];
    }
    NSString *e = nil;
    [MVScriptRunner importScriptText:txt name:scriptName error:&e];
    [[MVStore shared] sendCommand:@{ @"op": @"saveScriptText", @"name": scriptName ?: @"", @"text": txt }];
    return YES;
}

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return (NSInteger)self.keys.count; }

- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    return [NSString stringWithFormat:@"Đang có (%lu) — bấm + để thêm", (unsigned long)self.keys.count];
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (!self.text) return @"Chưa gán script cho nút này. Vào ⚙︎ › Script để chọn file, rồi quay lại.";
    if (self.mode == 0) return @"Tên phố. Script tự nhận: phố X, ngõ X, đường X. Có khu vực đi kèm (bên phải) thì mọi chỗ có tên này trong bài tự thêm khu vực ngay sau. Bấm + với tên đã có để đổi khu vực. Vuốt trái để xoá.";
    if (self.mode == 1) return @"Tên chung cư kèm khu vực hiện trên tiêu đề (vd Mỗ Lao). Vuốt trái để xoá.";
    return @"Cụm hiện trên tiêu đề (vd Có PCCC) + chữ để nhận (vd pccc, phong chay). Áp cho cả NC và CC. Vuốt trái để xoá.";
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    NSString *name = self.keys[ip.row];
    c.textLabel.text = name;
    if (self.mode == 1) c.detailTextLabel.text = [MVScriptRunner titleAreaFor:name inText:self.text] ?: @"Hà Đông";
    if (self.mode == 0) c.detailTextLabel.text = [MVScriptRunner mapValueFor:name dict:@"STREET_AREAS" inText:self.text] ?: @"";
    c.detailTextLabel.textColor = [UIColor colorWithRed:0.52 green:0.72 blue:0.92 alpha:1];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    return c;
}

- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip { return YES; }
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)e forRowAtIndexPath:(NSIndexPath *)ip {
    if (e != UITableViewCellEditingStyleDelete) return;
    NSString *name = self.keys[ip.row];
    if (self.mode == 2) {
        [self _applyHighlight:[MVKeyBar buttonScriptName:YES] add:NO name:name syn:nil];
        [self _applyHighlight:[MVKeyBar buttonScriptName:NO] add:NO name:name syn:nil];
        [MVToast showMessage:[@"Đã bỏ: " stringByAppendingString:name]];
        [self _reload];
        return;
    }
    NSString *nt = [MVScriptRunner text:self.text removeKey:name dict:[self _dict]];
    if (self.mode == 1) nt = [MVScriptRunner text:nt removeKey:name dict:@"PROJECT_TITLE_AREAS"];
    if (self.mode == 0) nt = [MVScriptRunner text:nt removeKey:name dict:@"STREET_AREAS"];
    [self _save:nt note:[@"Đã bỏ: " stringByAppendingString:name]];
}

- (void)_addTapped {
    if (!self.text) { [MVToast showMessage:@"Chưa gán script cho nút này"]; return; }
    NSString *title = self.mode == 0 ? @"Thêm phố / khu vực" : (self.mode == 1 ? @"Thêm chung cư" : @"Thêm cụm nổi bật");
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = self.mode == 0 ? @"Tên phố, nhiều tên cách nhau dấu phẩy" : (self.mode == 1 ? @"Tên chung cư, nhiều tên cách nhau dấu phẩy" : @"Cụm hiện trên tiêu đề (vd Có PCCC)"); f.autocapitalizationType = UITextAutocapitalizationTypeWords; }];
    if (self.mode == 1) [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = @"Khu vực trên tiêu đề (vd Mỗ Lao)"; f.autocapitalizationType = UITextAutocapitalizationTypeWords; }];
    if (self.mode == 0) { a.message = @"Ô 2: khu vực tự thêm ngay sau tên này ở mọi chỗ trong bài (để trống = không thêm)";
        [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.placeholder = @"Khu vực đi kèm (vd Văn Phú)"; f.autocapitalizationType = UITextAutocapitalizationTypeWords; }]; }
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
    if (self.mode == 2) {                                  // Nổi bật: áp cho cả NC lẫn CC
        NSMutableArray *syn = [NSMutableArray array];
        for (NSString *p in [(second.length ? second : name) componentsSeparatedByString:@","]) {
            NSString *s = [p stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if (s.length) [syn addObject:s];
        }
        BOOL any = NO;
        any |= [self _applyHighlight:[MVKeyBar buttonScriptName:YES] add:YES name:name syn:syn];
        any |= [self _applyHighlight:[MVKeyBar buttonScriptName:NO] add:YES name:name syn:syn];
        if (!any) { [MVToast showMessage:@"Chưa gán script NC/CC để thêm cụm nổi bật"]; return; }
        [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
        [MVToast showMessage:[@"Đã thêm: " stringByAppendingString:name]];
        [self _reload];
        return;
    }
    // nhiều tên cùng lúc, cách nhau bằng dấu phẩy; CC dùng chung 1 khu vực
    NSMutableArray<NSString *> *names = [NSMutableArray array];
    for (NSString *p in [name componentsSeparatedByString:@","]) {
        NSString *s = [p stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (s.length) [names addObject:s];
    }
    if (!names.count) return;
    NSString *r = nt;
    NSUInteger ok = 0, dup = 0;
    for (NSString *one in names) {
        NSString *nx = [MVScriptRunner text:r addKey:one dict:[self _dict] cc:[self _cc]];
        if (!nx && self.mode == 0 && second.length) {   // phố đã có: chỉ đặt / đổi khu vực đi kèm
            NSString *key = one;   // dùng đúng tên đang có trong danh sách
            for (NSString *k in [MVScriptRunner keysInText:r dict:@"STREET_SYNONYMS"])
                if ([k compare:one options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch] == NSOrderedSame) { key = k; break; }
            r = [MVScriptRunner text:r setMapValue:second forKey:key dict:@"STREET_AREAS"];
            ok++; continue;
        }
        if (!nx) { dup++; continue; }
        if (self.mode == 0 && second.length) nx = [MVScriptRunner text:nx setMapValue:second forKey:one dict:@"STREET_AREAS"];
        r = nx;
        if (self.mode == 1 && second.length) r = [MVScriptRunner text:r setTitleArea:second forKey:one];
        ok++;
    }
    if (!ok) { [MVToast showMessage:@"Các tên này đã có trong danh sách"]; return; }
    NSString *note = names.count > 1 ? [NSString stringWithFormat:@"Đã thêm %lu mục%@", (unsigned long)ok, dup ? [NSString stringWithFormat:@" · bỏ qua %lu trùng", (unsigned long)dup] : @""]
                                     : [@"Đã thêm: " stringByAppendingString:names.firstObject];
    [self _save:r note:note];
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
