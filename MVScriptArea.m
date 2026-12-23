#import "MVScriptArea.h"
#import "MVScriptText.h"
#ifndef MV_PREFS_BUILD
#import "MVScriptRunner.h"
#import "MVKeyBar.h"
#import "MVStore.h"
#import "MVToast.h"
#endif

// Mode: 0 = NC phố, 1 = CC chung cư (kèm khu vực tiêu đề), 2 = Nổi bật (CC, HL_EXTRA)
@interface MVScriptAreaController () <UISearchBarDelegate>
@property (nonatomic, strong) UISearchBar *search;
@property (nonatomic, copy) NSString *query;
@property (nonatomic, strong) NSArray<NSString *> *shown;   // keys sau khi lọc theo ô tìm
@property (nonatomic) NSInteger mode;
@property (nonatomic, copy) NSString *scriptName;
@property (nonatomic, copy) NSString *text;
@property (nonatomic, strong) NSArray<NSString *> *keys;
@end

@implementation MVScriptAreaController

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

#pragma mark Đọc / ghi (bảng CopyHTPN mặc định; app Cài đặt tự gán)

- (NSString *)_read:(NSString *)name {
    if (!name.length) return nil;
    if (self.readScript) return self.readScript(name);
#ifndef MV_PREFS_BUILD
    return [MVScriptRunner readScriptText:name];
#else
    return nil;
#endif
}
- (NSString *)_button:(BOOL)cc {
    if (self.buttonScript) return self.buttonScript(cc);
#ifndef MV_PREFS_BUILD
    return [MVKeyBar buttonScriptName:cc];
#else
    return nil;
#endif
}
- (void)_write:(NSString *)name text:(NSString *)text {
    if (!name.length || !text) return;
    if (self.writeScript) { self.writeScript(name, text); return; }
#ifndef MV_PREFS_BUILD
    NSString *e = nil;
    [MVScriptRunner importScriptText:text name:name error:&e];
    [[MVStore shared] sendCommand:@{ @"op": @"saveScriptText", @"name": name, @"text": text }];
#endif
}
- (void)_toast:(NSString *)msg {
#ifndef MV_PREFS_BUILD
    [MVToast showMessage:msg];
#else
    UIView *host = self.navigationController.view ?: self.view;
    UILabel *l = [UILabel new];
    l.text = msg; l.numberOfLines = 0; l.textAlignment = NSTextAlignmentCenter;
    l.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    l.textColor = UIColor.whiteColor;
    l.backgroundColor = [UIColor colorWithWhite:0.15 alpha:0.95];
    l.layer.cornerRadius = 14; l.clipsToBounds = YES;
    CGFloat w = MIN(host.bounds.size.width - 40, 340);
    CGSize sz = [l sizeThatFits:CGSizeMake(w - 28, 400)];
    l.frame = CGRectMake((host.bounds.size.width - w) / 2, host.bounds.size.height - sz.height - 140, w, sz.height + 24);
    [host addSubview:l];
    [UIView animateWithDuration:0.3 delay:1.8 options:0 animations:^{ l.alpha = 0; } completion:^(BOOL f) { [l removeFromSuperview]; }];
#endif
}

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
    self.search = [[UISearchBar alloc] initWithFrame:CGRectMake(0, 0, 320, 52)];
    self.search.searchBarStyle = UISearchBarStyleMinimal;
    self.search.placeholder = @"Tìm tên hoặc khu vực";
    self.search.delegate = self;
    self.search.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.tableView.tableHeaderView = self.search;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [self _reload];
}

- (void)_switch:(UISegmentedControl *)s { self.mode = s.selectedSegmentIndex; [self _reload]; }

static NSString *MVSAFold(NSString *s) {
    NSString *f = [[s ?: @"" stringByApplyingTransform:NSStringTransformStripCombiningMarks reverse:NO] lowercaseString];
    return [f stringByReplacingOccurrencesOfString:@"đ" withString:@"d"];
}
- (NSString *)_detailFor:(NSString *)name {
    if (self.mode == 1) return [MVScriptText titleAreaFor:name inText:self.text] ?: @"Hà Đông";
    if (self.mode == 0) return [MVScriptText mapValueFor:name dict:@"STREET_AREAS" inText:self.text] ?: @"";
    return @"";
}
- (void)_filter {
    NSString *q = MVSAFold([self.query stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]);
    if (!q.length) { self.shown = self.keys; return; }
    NSMutableArray *a = [NSMutableArray array];
    for (NSString *k in self.keys)
        if ([MVSAFold(k) containsString:q] || [MVSAFold([self _detailFor:k]) containsString:q]) [a addObject:k];
    self.shown = a;
}
- (void)searchBar:(UISearchBar *)sb textDidChange:(NSString *)t { self.query = t; [self _filter]; [self.tableView reloadData]; }
- (void)searchBarSearchButtonClicked:(UISearchBar *)sb { [sb resignFirstResponder]; }

- (void)_reload {
    if (self.mode == 2) {                                   // Nổi bật: áp cho cả NC lẫn CC
        NSString *cc = [self _read:[self _button:YES]];
        NSString *nc = [self _read:[self _button:NO]];
        NSMutableArray *k = [[MVScriptText keysInText:(cc ?: @"") dict:@"HL_EXTRA"] mutableCopy];
        for (NSString *x in [MVScriptText keysInText:(nc ?: @"") dict:@"HL_EXTRA"]) if (![k containsObject:x]) [k addObject:x];
        self.scriptName = nil;
        self.text = (cc || nc) ? @"ok" : nil;
        self.keys = k;
        [self _filter];
        [self.tableView reloadData];
        return;
    }
    self.scriptName = [self _button:[self _cc]];
    self.text = self.scriptName ? [self _read:self.scriptName] : nil;
    self.keys = self.text ? [MVScriptText keysInText:self.text dict:[self _dict]] : @[];
    [self _filter];
    [self.tableView reloadData];
}

// ghi 1 script: móc hook + thêm/bớt cụm nổi bật, lưu + đồng bộ
- (BOOL)_applyHighlight:(NSString *)scriptName add:(BOOL)add name:(NSString *)name syn:(NSArray *)syn {
    NSString *txt = [self _read:scriptName];
    if (!txt) return NO;
    if (add) {
        NSString *hooked = [MVScriptText ensureHighlightHook:txt];
        if (!hooked) return NO;
        NSString *r = [MVScriptText text:hooked insertKey:name dict:@"HL_EXTRA" syn:syn];
        txt = r ?: hooked;                                 // r nil = đã có; vẫn lưu hook
    } else {
        txt = [MVScriptText text:txt removeKey:name dict:@"HL_EXTRA"];
    }
    [self _write:scriptName text:txt];
    return YES;
}

- (NSInteger)tableView:(UITableView *)t numberOfRowsInSection:(NSInteger)s { return (NSInteger)self.shown.count; }

- (NSString *)tableView:(UITableView *)t titleForHeaderInSection:(NSInteger)s {
    if (self.shown.count != self.keys.count) return [NSString stringWithFormat:@"Tìm thấy %lu / %lu — chạm để sửa", (unsigned long)self.shown.count, (unsigned long)self.keys.count];
    return [NSString stringWithFormat:@"Đang có (%lu) — chạm để sửa · + để thêm", (unsigned long)self.keys.count];
}
- (NSString *)tableView:(UITableView *)t titleForFooterInSection:(NSInteger)s {
    if (!self.text) return @"Chưa gán script cho nút này. Vào ⚙︎ › Script để chọn file, rồi quay lại.";
    if (self.mode == 0) return @"Tên phố. Script tự nhận: phố X, ngõ X, đường X. Có khu vực đi kèm (bên phải) thì mọi chỗ có tên này trong bài tự thêm khu vực ngay sau. Bấm + với tên đã có để đổi khu vực. Vuốt trái để xoá.";
    if (self.mode == 1) return @"Tên chung cư kèm khu vực hiện trên tiêu đề (vd Mỗ Lao). Vuốt trái để xoá.";
    return @"Cụm hiện trên tiêu đề (vd Có PCCC) + chữ để nhận (vd pccc, phong chay). Áp cho cả NC và CC. Vuốt trái để xoá.";
}

- (UITableViewCell *)tableView:(UITableView *)t cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    NSString *name = self.shown[ip.row];
    c.textLabel.text = name;
    c.detailTextLabel.text = [self _detailFor:name];
    c.detailTextLabel.textColor = [UIColor colorWithRed:0.52 green:0.72 blue:0.92 alpha:1];
    return c;
}

- (BOOL)tableView:(UITableView *)t canEditRowAtIndexPath:(NSIndexPath *)ip { return YES; }
- (void)tableView:(UITableView *)t commitEditingStyle:(UITableViewCellEditingStyle)e forRowAtIndexPath:(NSIndexPath *)ip {
    if (e != UITableViewCellEditingStyleDelete) return;
    [self _delete:self.shown[ip.row]];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)t trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    NSString *name = self.shown[ip.row];
    __weak typeof(self) ws = self;
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Xoá"
        handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) { [ws _delete:name]; done(YES); }];
    UIContextualAction *ed = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Sửa"
        handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) { [ws _edit:name]; done(YES); }];
    ed.backgroundColor = UIColor.systemBlueColor;
    return [UISwipeActionsConfiguration configurationWithActions:@[ del, ed ]];
}

- (void)tableView:(UITableView *)t didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [t deselectRowAtIndexPath:ip animated:YES];
    [self _edit:self.shown[ip.row]];
}

- (void)_edit:(NSString *)name {
    if (!self.text) return;
    NSString *title = self.mode == 0 ? @"Sửa phố" : (self.mode == 1 ? @"Sửa chung cư" : @"Sửa cụm nổi bật");
    NSString *msg = self.mode == 0 ? @"Ô 2: khu vực tự thêm ngay sau tên phố (để trống = không thêm)"
                  : self.mode == 1 ? @"Ô 2: khu vực hiện trên tiêu đề" : @"Ô 2: chữ để nhận, cách nhau dấu phẩy (để trống = giống tên)";
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    NSString *old2 = self.mode == 1 ? [MVScriptText titleAreaFor:name inText:self.text] : self.mode == 0 ? [MVScriptText mapValueFor:name dict:@"STREET_AREAS" inText:self.text] : nil;
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.text = name; f.placeholder = @"Tên"; f.autocapitalizationType = UITextAutocapitalizationTypeWords; f.clearButtonMode = UITextFieldViewModeWhileEditing; }];
    [a addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.text = old2 ?: @""; f.clearButtonMode = UITextFieldViewModeWhileEditing;
        f.placeholder = self.mode == 2 ? @"vd pccc, phong chay" : @"Khu vực (vd Văn Phú)";
        if (self.mode != 2) f.autocapitalizationType = UITextAutocapitalizationTypeWords;
    }];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(id _) {
        NSCharacterSet *ws = NSCharacterSet.whitespaceAndNewlineCharacterSet;
        NSString *n = [a.textFields[0].text stringByTrimmingCharactersInSet:ws];
        NSString *v = [a.textFields[1].text stringByTrimmingCharactersInSet:ws];
        if (!n.length) return;
        [self _apply:name newName:n value:v oldValue:old2];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_apply:(NSString *)old newName:(NSString *)n value:(NSString *)v oldValue:(NSString *)oldV {
    BOOL renamed = ![n isEqualToString:old];
    if (self.mode == 2) {                                   // nổi bật: bỏ cũ, thêm mới vào cả NC lẫn CC
        NSMutableArray *syn = [NSMutableArray array];
        for (NSString *p in [(v.length ? v : n) componentsSeparatedByString:@","]) {
            NSString *x = [p stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if (x.length) [syn addObject:x];
        }
        for (NSNumber *cc in @[ @YES, @NO ]) {
            NSString *sn = [self _button:cc.boolValue];
            if (!sn) continue;
            [self _applyHighlight:sn add:NO name:old syn:nil];
            [self _applyHighlight:sn add:YES name:n syn:syn];
        }
        [self _toast:[@"Đã sửa: " stringByAppendingString:n]];
        [self _reload];
        return;
    }
    if (!renamed && [v isEqualToString:oldV ?: @""]) return;
    NSString *t = self.text;
    NSString *mapDict = self.mode == 0 ? @"STREET_AREAS" : @"PROJECT_TITLE_AREAS";
    if (renamed) {
        for (NSString *k in self.keys)
            if (![k isEqualToString:old] && [k compare:n options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch] == NSOrderedSame) {
                [self _toast:[NSString stringWithFormat:@"“%@” đã có trong danh sách", k]]; return;
            }
        t = [MVScriptText text:t removeKey:old dict:[self _dict]];
        t = [MVScriptText text:t removeKey:old dict:mapDict];
        NSString *nx = [MVScriptText text:t addKey:n dict:[self _dict] cc:[self _cc]];
        if (!nx) { [self _toast:@"Không sửa được tên"]; return; }
        t = nx;
    } else if (!v.length) {
        t = [MVScriptText text:t removeKey:old dict:mapDict];
    }
    if (v.length) {
        NSString *t2 = self.mode == 0 ? [MVScriptText text:t setMapValue:v forKey:n dict:mapDict] : [MVScriptText text:t setTitleArea:v forKey:n];
        if (t2) t = t2;
    }
    [self _save:t note:[@"Đã sửa: " stringByAppendingString:n]];
}

- (void)_delete:(NSString *)name {
    if (self.mode == 2) {
        [self _applyHighlight:[self _button:YES] add:NO name:name syn:nil];
        [self _applyHighlight:[self _button:NO] add:NO name:name syn:nil];
        [self _toast:[@"Đã bỏ: " stringByAppendingString:name]];
        [self _reload];
        return;
    }
    NSString *nt = [MVScriptText text:self.text removeKey:name dict:[self _dict]];
    if (self.mode == 1) nt = [MVScriptText text:nt removeKey:name dict:@"PROJECT_TITLE_AREAS"];
    if (self.mode == 0) nt = [MVScriptText text:nt removeKey:name dict:@"STREET_AREAS"];
    [self _save:nt note:[@"Đã bỏ: " stringByAppendingString:name]];
}

- (void)_addTapped {
    if (!self.text) { [self _toast:@"Chưa gán script cho nút này"]; return; }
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
        any |= [self _applyHighlight:[self _button:YES] add:YES name:name syn:syn];
        any |= [self _applyHighlight:[self _button:NO] add:YES name:name syn:syn];
        if (!any) { [self _toast:@"Chưa gán script NC/CC để thêm cụm nổi bật"]; return; }
        [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
        [self _toast:[@"Đã thêm: " stringByAppendingString:name]];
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
        NSString *nx = [MVScriptText text:r addKey:one dict:[self _dict] cc:[self _cc]];
        if (!nx && self.mode == 0 && second.length) {   // phố đã có: chỉ đặt / đổi khu vực đi kèm
            NSString *key = one;   // dùng đúng tên đang có trong danh sách
            for (NSString *k in [MVScriptText keysInText:r dict:@"STREET_SYNONYMS"])
                if ([k compare:one options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch] == NSOrderedSame) { key = k; break; }
            r = [MVScriptText text:r setMapValue:second forKey:key dict:@"STREET_AREAS"];
            ok++; continue;
        }
        if (!nx) { dup++; continue; }
        if (self.mode == 0 && second.length) nx = [MVScriptText text:nx setMapValue:second forKey:one dict:@"STREET_AREAS"];
        r = nx;
        if (self.mode == 1 && second.length) r = [MVScriptText text:r setTitleArea:second forKey:one];
        ok++;
    }
    if (!ok) { [self _toast:@"Các tên này đã có trong danh sách"]; return; }
    NSString *note = names.count > 1 ? [NSString stringWithFormat:@"Đã thêm %lu mục%@", (unsigned long)ok, dup ? [NSString stringWithFormat:@" · bỏ qua %lu trùng", (unsigned long)dup] : @""]
                                     : [@"Đã thêm: " stringByAppendingString:names.firstObject];
    [self _save:r note:note];
}

- (void)_save:(NSString *)newText note:(NSString *)note {
    if (!newText) return;
    self.text = newText;
    self.keys = [MVScriptText keysInText:newText dict:[self _dict]];
    [self _filter];
    [self _write:self.scriptName text:newText];
    [[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
    [self _toast:note];
    [self.tableView reloadData];
}

@end
