#import <notify.h>
#import "MVColorSheet.h"
#import "MVAITemplates.h"
#import "MVSettingsController.h"
#import "MVStore.h"
#import "MVShared.h"
#import "MVTextPrompt.h"
#import "MVCompactPreview.h"
#import "MVCopyVaultUI.h"
#import "MVScriptRunner.h"
#import "MVScriptAIEdit.h"
#import "MVScriptArea.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

// Buttons of the Settings app that also work here (the rest are skipped)
static NSSet<NSString *> *MVKnownActions(void) {
    return [NSSet setWithArray:@[@"copyDeviceCode:", @"activate:", @"pickColor:", @"resetColors:", @"resetKeyBarColors:", @"backupNow:", @"restoreFromFile:",
                                 @"importCopyVault:", @"importCopyVaultFolders:", @"icloudNow:", @"shareDebugLog:", @"clearDebugLog:", @"importScript:", @"manageScripts:", @"editAreas:",
                                 @"clearHistory:", @"contactAuthor:", @"saveSettings:", @"restoreSettings:"]];
}
// Read-only rows: getter → preference holding the value
static NSDictionary<NSString *, NSString *> *MVKnownGetters(void) {
    return @{ @"licenseStatus:": @"licenseStatus", @"deviceCode:": @"deviceCode", @"icloudStatus:": @"icloudStatus", @"authorName:": @"" };
}

// "Nhập từ CopyVault theo thư mục…": tick the CopyVault groups to bring over
@interface MVPanelCopyVaultPicker : UITableViewController
@property (nonatomic, copy) NSArray<NSDictionary *> *groups;   // { name, key, count }
@property (nonatomic, copy) void (^onImport)(NSArray<NSString *> *keys);
@end

@implementation MVPanelCopyVaultPicker {
    NSMutableSet<NSString *> *_chosen;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Chọn thư mục CopyVault";
    self.tableView.backgroundColor = MVColorCard;
    _chosen = [NSMutableSet set];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Nhập" style:UIBarButtonItemStyleDone
                                                                             target:self action:@selector(_import)];
    [self _update];
}
- (void)_update {
    NSUInteger items = 0;
    for (NSDictionary *g in self.groups) if ([_chosen containsObject:g[@"key"]]) items += [g[@"count"] unsignedIntegerValue];
    self.navigationItem.rightBarButtonItem.title = _chosen.count ? [NSString stringWithFormat:@"Nhập (%lu)", (unsigned long)_chosen.count] : @"Nhập";
    self.navigationItem.rightBarButtonItem.enabled = _chosen.count > 0;
    self.navigationItem.prompt = _chosen.count ? [NSString stringWithFormat:@"%lu thư mục · %lu tin", (unsigned long)_chosen.count, (unsigned long)items] : nil;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return s == 0 ? 1 : self.groups.count; }
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return s == 1 ? @"Mỗi nhóm CopyVault thành một thư mục Yêu thích cùng tên (trùng tên thì gộp vào). Kèm ảnh gốc, không xoá dữ liệu đang có." : nil;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    c.backgroundColor = MVColorItemCard;
    if (ip.section == 0) {
        BOOL all = _chosen.count == self.groups.count && self.groups.count;
        c.textLabel.text = all ? @"Bỏ chọn tất cả" : @"Chọn tất cả";
        c.textLabel.textColor = UIColor.systemBlueColor;
        return c;
    }
    NSDictionary *g = self.groups[ip.row];
    c.textLabel.text = g[@"name"];
    c.detailTextLabel.text = [NSString stringWithFormat:@"%@ tin", g[@"count"]];
    c.accessoryType = [_chosen containsObject:g[@"key"]] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0) {
        if (_chosen.count == self.groups.count) [_chosen removeAllObjects];
        else for (NSDictionary *g in self.groups) if (g[@"key"]) [_chosen addObject:g[@"key"]];
    } else {
        NSString *k = self.groups[ip.row][@"key"];
        if (!k) return;
        if ([_chosen containsObject:k]) [_chosen removeObject:k]; else [_chosen addObject:k];
    }
    [tv reloadData];
    [self _update];
}
- (void)_import {
    NSArray *keys = _chosen.allObjects;
    void (^done)(NSArray *) = self.onImport;
    [self.navigationController popViewControllerAnimated:YES];
    if (done) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ done(keys); });
}
@end

// Keys never handed to apps (the key itself; big one-off results)
static NSSet<NSString *> *MVPrivateKeys(void) {
    return [NSSet setWithArray:@[@"licenseKey", @"debugLogText", @"copyVaultCategories", @"copyVaultResult", @"restoreResult"]];
}

@interface MVSettingsSection : NSObject
@property (nonatomic, copy) NSString *header;
@property (nonatomic, copy) NSString *footer;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *rows;
@end
@implementation MVSettingsSection
@end

@interface MVSettingsController () <UIDocumentPickerDelegate, UIColorPickerViewControllerDelegate>
@end


// Câu mẫu (nút Mẫu) dạng bảng: thêm / sửa / xoá / kéo đổi thứ tự
@interface MVSnippetPanel : UITableViewController
@property (nonatomic, copy) NSString *raw;
@property (nonatomic, copy) void (^onSave)(NSString *raw);
@end
@implementation MVSnippetPanel {
    NSMutableArray<NSString *> *_list;
}
- (instancetype)init {
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) _list = [NSMutableArray array];
    return self;
}
- (void)setRaw:(NSString *)raw {
    _raw = [raw copy];
    [_list removeAllObjects];
        for (NSString *x in [raw ?: @"" componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"|\n"]]) {   // câu mẫu cách nhau | (bản cũ lưu xuống dòng)
            NSString *t = [x stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (t.length) [_list addObject:t];
        }
}
- (void)_styleCell:(UITableViewCell *)c { c.backgroundColor = MVColorItemCard; }
- (void)_save { if (self.onSave) self.onSave([_list componentsJoinedByString:@" | "]); [self.tableView reloadData]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Câu mẫu";
    self.navigationItem.rightBarButtonItems = @[
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(_add)],
        self.editButtonItem];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 1; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return _list.count; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s { return [NSString stringWithFormat:@"%lu câu · nút Mẫu trên bàn phím", (unsigned long)_list.count]; }
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s { return @"Chạm để sửa, ＋ để thêm, Sửa để kéo đổi thứ tự hoặc xoá."; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.textLabel.text = [NSString stringWithFormat:@"%ld.  %@", (long)ip.row + 1, _list[ip.row]];
    c.textLabel.numberOfLines = 0;
    c.imageView.image = [UIImage systemImageNamed:@"text.bubble"];
    c.imageView.tintColor = UIColor.systemGreenColor;
    [self _styleCell:c];
    return c;
}
- (void)_ask:(NSString *)title value:(NSString *)v then:(void (^)(NSString *))done {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *t) { t.text = v; t.placeholder = @"Vd: Còn trống ạ"; t.clearButtonMode = UITextFieldViewModeWhileEditing; }];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(id _) {
        NSString *x = [[a.textFields.firstObject.text stringByReplacingOccurrencesOfString:@"|" withString:@"/"] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (x.length) done(x);
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)_add { [self _ask:@"Thêm câu mẫu" value:@"" then:^(NSString *x) { [self->_list addObject:x]; [self _save]; }]; }
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSInteger r = ip.row;
    [self _ask:@"Sửa câu mẫu" value:_list[r] then:^(NSString *x) { self->_list[r] = x; [self _save]; }];
}
- (BOOL)tableView:(UITableView *)tv canMoveRowAtIndexPath:(NSIndexPath *)ip { return YES; }
- (void)tableView:(UITableView *)tv moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    NSString *x = _list[from.row]; [_list removeObjectAtIndex:from.row]; [_list insertObject:x atIndex:to.row];
    dispatch_async(dispatch_get_main_queue(), ^{ [self _save]; });
}
- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
    if (st == UITableViewCellEditingStyleDelete) { [_list removeObjectAtIndex:ip.row]; [self _save]; }
}

@end

// Sắp xếp nút trên bàn phím (trong bảng CopyHTPN): kéo đổi thứ tự, ẩn / thêm nút, 1–24 nút
@interface MVKeyOrderPanel : UITableViewController
@property (nonatomic, copy) NSArray<NSString *> *order;
@property (nonatomic, copy) void (^onSave)(NSArray<NSString *> *order);
@property (nonatomic) BOOL dock;   // YES = icon chân bàn phím (2–10), NO = thanh nút (1–15)
@end
@implementation MVKeyOrderPanel {
    NSMutableArray<NSString *> *_on, *_off;
}
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (NSArray *)_all { return self.dock ? MVDockAllButtons() : MVKeyBarAllButtons(); }
- (NSArray *)_def { return self.dock ? MVDockDefaultOrder() : MVKeyBarDefaultOrder(); }
- (NSUInteger)_min { return self.dock ? 2 : 1; }
- (NSUInteger)_max { return self.dock ? 14 : 24; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.dock ? @"Icon chân bàn phím" : @"Sắp xếp nút";
    self.tableView.backgroundColor = MVColorCard;
    _on = [self.order mutableCopy];
    _off = [NSMutableArray array];
    for (NSArray *d in [self _all]) if (![_on containsObject:d[2]]) [_off addObject:d[2]];
    self.tableView.editing = YES;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Mặc định" style:UIBarButtonItemStylePlain target:self action:@selector(_reset)];
}
- (void)_reset {
    _on = [[self _def] mutableCopy];
    _off = [NSMutableArray array];
    for (NSArray *d in [self _all]) if (![_on containsObject:d[2]]) [_off addObject:d[2]];
    [self _save];
}
- (void)_save { if (self.onSave) self.onSave([_on copy]); [self.tableView reloadData]; }
static NSArray *MVKODef(NSString *x) { for (NSArray *d in [MVKeyBarAllButtons() arrayByAddingObjectsFromArray:MVDockAllButtons()]) if ([d[2] isEqualToString:x]) return d; return @[x, @"questionmark", x]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return s == 0 ? _on.count : _off.count; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    return s == 0 ? [NSString stringWithFormat:@"Đang hiện · %lu nút", (unsigned long)_on.count] : @"Nút khác — chạm ＋ để thêm";
}
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s != 0) return nil;
    if (self.dock) return [NSString stringWithFormat:@"Đang hiện %lu icon (2–14), chia đều giữa nút 😊 và nút CopyHTPN (hoặc cả chân bàn phím nếu bật Trải hết). Nên chọn tối đa 7 icon / hàng. Kéo ≡ để đổi thứ tự, chạm ⊖ để bỏ, ＋ để thêm.", (unsigned long)_on.count];
    return [NSString stringWithFormat:@"Kéo ≡ để đổi thứ tự, chạm ⊖ để ẩn. %lu nút → %lu nút mỗi hàng (theo Số hàng thanh nút). Tối đa 24 nút.", (unsigned long)_on.count, (unsigned long)MVKBPerRow(_on.count)];
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    c.backgroundColor = MVColorItemCard;
    NSArray *d = MVKODef((ip.section == 0 ? _on : _off)[ip.row]);
    c.textLabel.text = ip.section == 0 ? [NSString stringWithFormat:@"%ld.  %@", (long)ip.row + 1, d[0]] : d[0];
    c.imageView.image = [UIImage systemImageNamed:d[1]];
    c.imageView.tintColor = ip.section == 0 ? UIColor.systemGreenColor : UIColor.secondaryLabelColor;
    return c;
}
- (UITableViewCellEditingStyle)tableView:(UITableView *)tv editingStyleForRowAtIndexPath:(NSIndexPath *)ip {
    return ip.section == 0 ? (_on.count > [self _min] ? UITableViewCellEditingStyleDelete : UITableViewCellEditingStyleNone)
                           : (_on.count < [self _max] ? UITableViewCellEditingStyleInsert : UITableViewCellEditingStyleNone);
}
- (NSString *)tableView:(UITableView *)tv titleForDeleteConfirmationButtonForRowAtIndexPath:(NSIndexPath *)ip { return @"Ẩn"; }
- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
    if (st == UITableViewCellEditingStyleDelete && ip.section == 0 && _on.count > [self _min]) { [_off insertObject:_on[ip.row] atIndex:0]; [_on removeObjectAtIndex:ip.row]; }
    else if (st == UITableViewCellEditingStyleInsert && ip.section == 1 && _on.count < [self _max]) { [_on addObject:_off[ip.row]]; [_off removeObjectAtIndex:ip.row]; }
    [self _save];
}
- (BOOL)tableView:(UITableView *)tv canMoveRowAtIndexPath:(NSIndexPath *)ip { return ip.section == 0; }
- (NSIndexPath *)tableView:(UITableView *)tv targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)from toProposedIndexPath:(NSIndexPath *)to {
    return to.section != 0 ? [NSIndexPath indexPathForRow:_on.count - 1 inSection:0] : to;
}
- (void)tableView:(UITableView *)tv moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    NSString *x = _on[from.row];
    [_on removeObjectAtIndex:from.row];
    [_on insertObject:x atIndex:to.row];
    dispatch_async(dispatch_get_main_queue(), ^{ [self _save]; });
}
@end

@implementation MVSettingsController {
    NSArray<MVSettingsSection *> *_sections;
    NSMutableDictionary *_values;
    UIAlertController *_progress;
    NSString *_colorKey;      // which "Màu riêng" is being picked
    BOOL _pickingScript;      // document picker: script (YES) or backup file (NO)
    MVCompactPreview *_preview;   // trang có cài đặt giao diện gọn: xem trước ở đầu trang
    CGFloat _previewWidth;
}

#pragma mark Spec and values

+ (NSArray<NSDictionary *> *)bundleSpec {
    static NSArray *spec;
    if (spec) return spec;
    for (NSString *root in @[@"/var/jb", @""]) {
        NSString *p = [root stringByAppendingString:@"/Library/PreferenceBundles/CopyHTPNPrefs.bundle/Root.plist"];
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:p];
        if ([d[@"items"] isKindOfClass:NSArray.class]) { spec = d[@"items"]; break; }
    }
    return spec ?: @[];
}

+ (NSDictionary *)currentPrefs {
    CFStringRef domain = (__bridge CFStringRef)kMVPrefsDomain;
    CFPreferencesAppSynchronize(domain);
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    CFArrayRef keys = CFPreferencesCopyKeyList(domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    if (keys) {
        CFDictionaryRef all = CFPreferencesCopyMultiple(keys, domain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
        if (all) [out addEntriesFromDictionary:CFBridgingRelease(all)];
        CFRelease(keys);
    }
    for (NSString *k in MVPrivateKeys()) [out removeObjectForKey:k];
    return out;
}

static NSString *MVClientSettingsPath(void) {
    return [[MVStore clientRoot] stringByAppendingPathComponent:@"settings.plist"];
}

// Lưu cài đặt: bỏ dữ liệu riêng của máy (key, mã máy, iCloud…) và chính các bản lưu
static BOOL MVSavableSetting(NSString *k) {
    if (![k isKindOfClass:NSString.class]) return NO;
    NSString *l = k.lowercaseString;
    for (NSString *bad in @[@"license", @"devicecode", @"icloud", @"trial", @"savedsettings", @"pricehist", @"activat"])
        if ([l containsString:bad]) return NO;
    return YES;
}
static NSDictionary *MVSavedSettings(NSDictionary *values) {
    id v = values[@"savedSettings"];
    return [v isKindOfClass:NSDictionary.class] ? v : @{};
}

- (NSMutableDictionary *)values { return _values; }

- (void)_setKey:(NSString *)key value:(id)value { [self _set:value for:@{ @"key": key }]; }

// sau khi khôi phục: cập nhật bản sao trong app + bảng cài đặt đang mở
- (void)_applyLocalPrefs:(NSDictionary *)snap {
    [_values addEntriesFromDictionary:snap];
    if ([MVStore shared].isClient) {
        NSMutableDictionary *s = [[NSDictionary dictionaryWithContentsOfFile:MVClientSettingsPath()] mutableCopy] ?: [NSMutableDictionary dictionary];
        NSMutableDictionary *all = [([s[@"allPrefs"] isKindOfClass:NSDictionary.class] ? s[@"allPrefs"] : @{}) mutableCopy];
        [all addEntriesFromDictionary:snap];
        s[@"allPrefs"] = all;
        [s writeToFile:MVClientSettingsPath() atomically:YES];
    }
    if (self.onChange) for (NSString *k in snap) self.onChange(k, snap[k]);
    [self.tableView reloadData];
}

- (void)_load {
    NSArray *spec;
    NSDictionary *prefs;
    if ([MVStore shared].isClient) {   // apps can't read our preferences: SpringBoard put them in settings.plist
        NSDictionary *s = [NSDictionary dictionaryWithContentsOfFile:MVClientSettingsPath()];
        spec = [s[@"prefSpec"] isKindOfClass:NSArray.class] ? s[@"prefSpec"] : @[];
        prefs = [s[@"allPrefs"] isKindOfClass:NSDictionary.class] ? s[@"allPrefs"] : @{};
    } else {
        spec = [MVSettingsController bundleSpec];
        prefs = [MVSettingsController currentPrefs];
    }
    _values = [prefs mutableCopy];

    NSMutableArray *sections = [NSMutableArray array];
    MVSettingsSection *cur = nil;
    NSString *myPage = self.pageID ?: @"root";
    for (NSDictionary *it in spec) {
        if (![it isKindOfClass:NSDictionary.class]) continue;
        if (![(it[@"page"] ?: @"root") isEqual:myPage]) continue;
        NSString *cell = it[@"cell"];
        if ([cell isEqualToString:@"PSGroupCell"]) {
            cur = [MVSettingsSection new];
            cur.header = it[@"label"];
            cur.footer = it[@"footerText"];
            cur.rows = [NSMutableArray array];
            [sections addObject:cur];
            continue;
        }
        BOOL button = [cell isEqualToString:@"PSButtonCell"] && [MVKnownActions() containsObject:it[@"action"]];
        BOOL info = [cell isEqualToString:@"PSTitleValueCell"] && MVKnownGetters()[it[@"get"]] != nil;
        BOOL usable = button || info || [cell isEqualToString:@"PSSwitchCell"] || [cell isEqualToString:@"PSSliderCell"]
                   || [cell isEqualToString:@"PSSegmentCell"] || [cell isEqualToString:@"PSLinkListCell"]
                   || [cell isEqualToString:@"PSEditTextCell"] || [cell isEqualToString:@"PSSecureEditTextCell"]
                   || [cell isEqualToString:@"PSStaticTextCell"]
                   || ([cell isEqualToString:@"PSLinkCell"] && ([it[@"pageLink"] length] || [it[@"customController"] isEqual:@"MVKeyOrderController"] || [it[@"customController"] isEqual:@"MVSnippetsController"] || [it[@"customController"] isEqual:@"MVAITemplatesController"]));
        if (!usable) continue;
        if (!button && !info && ![cell isEqualToString:@"PSStaticTextCell"] && ![cell isEqualToString:@"PSLinkCell"] && ![it[@"key"] length]) continue;
        if ([MVPrivateKeys() containsObject:it[@"key"]]) continue;
        if (!cur) {
            cur = [MVSettingsSection new];
            cur.rows = [NSMutableArray array];
            [sections addObject:cur];
        }
        [cur.rows addObject:it];
    }
    [sections filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(MVSettingsSection *s, id b) { 
        for (NSDictionary *r in s.rows) if ([r[@"key"] length] || [r[@"action"] length] || [r[@"get"] length] || [r[@"pageLink"] length] || [r[@"customController"] length]) return YES;
        return NO;
    }]];
    _sections = sections;
}

- (id)_valueFor:(NSDictionary *)it {
    return _values[it[@"key"]] ?: it[@"default"];
}

// Save one setting: SpringBoard writes it and reloads (Settings app sends the same notification)
- (void)_set:(id)value for:(NSDictionary *)it {
    NSString *key = it[@"key"];
    if (!key || !value) return;
    _values[key] = value;
    MVStore *store = [MVStore shared];
    [store setSharedPref:key value:value];
    if (store.isClient) {
        // keep the app's copy up to date, so the panel's look changes right away
        NSMutableDictionary *s = [[NSDictionary dictionaryWithContentsOfFile:MVClientSettingsPath()] mutableCopy] ?: [NSMutableDictionary dictionary];
        NSMutableDictionary *all = [([s[@"allPrefs"] isKindOfClass:NSDictionary.class] ? s[@"allPrefs"] : @{}) mutableCopy];
        all[key] = value;
        s[@"allPrefs"] = all;
        if ([key isEqualToString:@"panelHeight"]) s[@"heightRatio"] = @([value doubleValue] / 100.0);
        else if ([key isEqualToString:@"thumbSize"]) {
            static const double h[] = { 44, 64, 110 };
            s[@"thumbHeight"] = @(h[MIN(MAX([value integerValue], 0), 2)]);
        } else if (s[key]) s[key] = value;   // display settings the app already reads
        [s writeToFile:MVClientSettingsPath() atomically:YES];
    }
    if (self.onChange) self.onChange(key, value);
    if (_preview && [MVCompactPreview affectsPreview:key]) [self _refreshPreview];
}

#pragma mark View

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    if (!self.title.length) self.title = @"Cài đặt";
    self.tableView.backgroundColor = MVColorCard;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    UILabel *note = [UILabel new];
    note.numberOfLines = 0;
    note.font = [UIFont systemFontOfSize:12];
    note.textColor = UIColor.secondaryLabelColor;
    note.textAlignment = NSTextAlignmentCenter;
    note.text = @"Màu nền, màu riêng và chiều cao bảng hiện đầy đủ khi mở lại bảng.";
    CGSize sz = [note sizeThatFits:CGSizeMake(UIScreen.mainScreen.bounds.size.width - 40, 200)];
    note.frame = CGRectMake(0, 0, sz.width, sz.height + 24);
    self.tableView.tableFooterView = note;
    [self _load];
    // trang có màu / cỡ / viền của giao diện gọn: xem trước ở đầu trang, đổi là thấy ngay
    BOOL compact = NO;
    for (MVSettingsSection *sec in _sections) for (NSDictionary *it in sec.rows) {
        NSString *k = it[@"key"] ?: it[@"colorKey"];
        if ([k isKindOfClass:NSString.class] && ([k hasPrefix:@"cc"] || [k isEqualToString:@"compactUI"] || [k isEqualToString:@"colorAccent"])) compact = YES;
    }
    if (compact) _preview = [MVCompactPreview new];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = self.tableView.bounds.size.width;
    if (_preview && w > 0 && fabs(w - _previewWidth) > 0.5) [self _refreshPreview];
}

- (void)_refreshPreview {
    if (!_preview) return;
    CGFloat w = self.tableView.bounds.size.width;
    if (w <= 0) return;
    _previewWidth = w;
    [MVCompactPreview applyPrefs:_values];
    [_preview rebuildForWidth:w];
    self.tableView.tableHeaderView = _preview;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return _sections.count; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return _sections[s].rows.count; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s { return _sections[s].header; }
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s { return _sections[s].footer; }

static NSString *MVTitleFor(NSDictionary *it, id value) {
    NSArray *vals = it[@"validValues"], *titles = it[@"validTitles"];
    for (NSUInteger k = 0; k < vals.count && k < titles.count; k++) if ([vals[k] isEqual:value]) return titles[k];
    return value ? [NSString stringWithFormat:@"%@", value] : @"";
}

// Slider step: halves when the default has a fraction (e.g. 3.5 s), whole numbers otherwise
static double MVSliderRound(NSDictionary *it, double v) {
    double d = [it[@"default"] doubleValue];
    if (fabs(d - round(d)) > 0.001) return round(v * 2) / 2;
    return round(v);
}

static NSString *MVSliderText(double v) {
    return fabs(v - round(v)) > 0.001 ? [NSString stringWithFormat:@"%.1f", v] : [NSString stringWithFormat:@"%.0f", v];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    NSDictionary *it = _sections[ip.section].rows[ip.row];
    NSString *kind = it[@"cell"];
    id value = [self _valueFor:it];
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    c.backgroundColor = MVColorItemCard;
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    c.textLabel.text = it[@"label"];
    c.textLabel.numberOfLines = 0;
    c.textLabel.font = [UIFont systemFontOfSize:15];
    __weak typeof(self) ws = self;

    if ([kind isEqualToString:@"PSLinkCell"]) {
        c.selectionStyle = UITableViewCellSelectionStyleDefault;
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        uint32_t v = MVParseHexColor(it[@"iconColor"]);
        UIColor *bg = v ? [UIColor colorWithRed:((v >> 16) & 0xFF) / 255.0 green:((v >> 8) & 0xFF) / 255.0 blue:(v & 0xFF) / 255.0 alpha:1] : UIColor.systemBlueColor;
        UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(29, 29)];
        NSString *sym = it[@"sfIcon"];
        c.imageView.image = [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            [bg setFill];
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 29, 29) cornerRadius:7] fill];
            UIImage *g = sym ? [[UIImage systemImageNamed:sym withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightSemibold]]
                                imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal] : nil;
            if (g) [g drawInRect:CGRectMake((29 - g.size.width) / 2, (29 - g.size.height) / 2, g.size.width, g.size.height)];
        }];
        return c;
    }
    if ([kind isEqualToString:@"PSSwitchCell"]) {
        UISwitch *sw = [UISwitch new];
        sw.on = [value boolValue];
        [sw addAction:[UIAction actionWithHandler:^(UIAction *a) { [ws _set:@(((UISwitch *)a.sender).on) for:it]; }]
     forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
    } else if ([kind isEqualToString:@"PSSliderCell"]) {
        UISlider *sl = [UISlider new];
        sl.minimumValue = [it[@"min"] floatValue];
        sl.maximumValue = [it[@"max"] floatValue];
        sl.value = [value floatValue];
        sl.translatesAutoresizingMaskIntoConstraints = NO;
        UILabel *num = [UILabel new];
        num.font = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightMedium];
        num.textColor = UIColor.secondaryLabelColor;
        num.textAlignment = NSTextAlignmentRight;
        num.text = MVSliderText(MVSliderRound(it, sl.value));
        num.translatesAutoresizingMaskIntoConstraints = NO;
        [c.contentView addSubview:sl];
        [c.contentView addSubview:num];
        UILayoutGuide *g = c.contentView.layoutMarginsGuide;
        [NSLayoutConstraint activateConstraints:@[
            [sl.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
            [sl.centerYAnchor constraintEqualToAnchor:c.contentView.centerYAnchor],
            [sl.trailingAnchor constraintEqualToAnchor:num.leadingAnchor constant:-10],
            [num.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
            [num.centerYAnchor constraintEqualToAnchor:c.contentView.centerYAnchor],
            [num.widthAnchor constraintEqualToConstant:44],
            [c.contentView.heightAnchor constraintGreaterThanOrEqualToConstant:48],
        ]];
        c.textLabel.text = nil;
        [sl addAction:[UIAction actionWithHandler:^(UIAction *a) {
            num.text = MVSliderText(MVSliderRound(it, ((UISlider *)a.sender).value));
        }] forControlEvents:UIControlEventValueChanged];
        // save once, when the finger lifts
        [sl addAction:[UIAction actionWithHandler:^(UIAction *a) {
            UISlider *s = (UISlider *)a.sender;
            double v = MVSliderRound(it, s.value);
            s.value = v;
            [ws _set:@(v) for:it];
        }] forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    } else if ([kind isEqualToString:@"PSSegmentCell"]) {
        NSArray *vals = it[@"validValues"], *titles = it[@"validTitles"];
        UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:titles];
        NSUInteger k = [vals indexOfObject:value];
        seg.selectedSegmentIndex = k == NSNotFound ? UISegmentedControlNoSegment : (NSInteger)k;
        seg.translatesAutoresizingMaskIntoConstraints = NO;
        [c.contentView addSubview:seg];
        UILayoutGuide *g = c.contentView.layoutMarginsGuide;
        [NSLayoutConstraint activateConstraints:@[
            [seg.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
            [seg.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
            [seg.topAnchor constraintEqualToAnchor:c.contentView.topAnchor constant:8],
            [seg.bottomAnchor constraintEqualToAnchor:c.contentView.bottomAnchor constant:-8],
        ]];
        c.textLabel.text = nil;
        [seg addAction:[UIAction actionWithHandler:^(UIAction *a) {
            NSInteger i = ((UISegmentedControl *)a.sender).selectedSegmentIndex;
            if (i >= 0 && i < (NSInteger)vals.count) [ws _set:vals[i] for:it];
        }] forControlEvents:UIControlEventValueChanged];
    } else if ([kind isEqualToString:@"PSLinkListCell"]) {
        c.detailTextLabel.text = MVTitleFor(it, value);
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        c.selectionStyle = UITableViewCellSelectionStyleDefault;
    } else if ([kind isEqualToString:@"PSEditTextCell"] || [kind isEqualToString:@"PSSecureEditTextCell"]) {
        BOOL secure = [kind isEqualToString:@"PSSecureEditTextCell"];
        NSString *s = [value isKindOfClass:NSString.class] ? value : (value ? [NSString stringWithFormat:@"%@", value] : @"");
        c.detailTextLabel.text = s.length ? (secure ? @"••••" : s) : @"Chưa đặt";
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        c.selectionStyle = UITableViewCellSelectionStyleDefault;
    } else if ([kind isEqualToString:@"PSButtonCell"]) {
        c.selectionStyle = UITableViewCellSelectionStyleDefault;
        BOOL danger = [it[@"action"] isEqualToString:@"clearHistory:"] || [it[@"action"] isEqualToString:@"restoreFromFile:"];
        c.textLabel.textColor = danger ? UIColor.systemRedColor : UIColor.systemBlueColor;
        NSString *ck = it[@"colorKey"];
        if (ck) {   // "Màu riêng": a dot in the colour (hollow = not set)
            uint32_t v = MVParseHexColor(_values[ck]);
            UIColor *col = v ? [UIColor colorWithRed:((v >> 16) & 0xFF) / 255.0 green:((v >> 8) & 0xFF) / 255.0 blue:(v & 0xFF) / 255.0 alpha:1] : nil;
            c.imageView.image = col ? [[UIImage systemImageNamed:@"circle.fill"] imageWithTintColor:col renderingMode:UIImageRenderingModeAlwaysOriginal]
                                    : [[UIImage systemImageNamed:@"circle.dashed"] imageWithTintColor:UIColor.systemGrayColor renderingMode:UIImageRenderingModeAlwaysOriginal];
        }
    } else if ([kind isEqualToString:@"PSTitleValueCell"]) {
        NSString *src = MVKnownGetters()[it[@"get"]];
        NSString *v = src.length ? ([_values[src] isKindOfClass:NSString.class] ? _values[src] : nil) : @"Phạm Tư Huynh";
        if (!v.length) v = [src isEqualToString:@"deviceCode"] ? @"Respring để lấy mã" : ([src isEqualToString:@"icloudStatus"] ? @"Chưa có" : @"—");
        c.detailTextLabel.text = v;
        c.detailTextLabel.numberOfLines = 0;
    } else {   // PSStaticTextCell: label of the slider below it
        c.textLabel.textColor = UIColor.secondaryLabelColor;
        c.textLabel.font = [UIFont systemFontOfSize:13];
    }
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSDictionary *it = _sections[ip.section].rows[ip.row];
    NSString *kind = it[@"cell"];
    __weak typeof(self) ws = self;
    if ([kind isEqualToString:@"PSLinkCell"] && [it[@"customController"] isEqual:@"MVAITemplatesController"]) {
        MVAITemplateEditor *k = [MVAITemplateEditor new];
        k.templates = _values[@"aiTemplates"];
        k.cellColor = MVColorItemCard;
        k.onSave = ^(NSArray *arr) { [ws _set:arr for:@{ @"key": @"aiTemplates" }]; };
        if (self.navigationController) [self.navigationController pushViewController:k animated:YES];
        else [self presentViewController:[[UINavigationController alloc] initWithRootViewController:k] animated:YES completion:nil];
        return;
    }
    if ([kind isEqualToString:@"PSLinkCell"] && [it[@"customController"] isEqual:@"MVSnippetsController"]) {
        MVSnippetPanel *k = [MVSnippetPanel new];
        NSString *sk = [it[@"snippetKey"] length] ? it[@"snippetKey"] : @"keyBarSnippets";   // Mẫu / Mẫu 2–4
        id raw = _values[sk];
        k.raw = [raw isKindOfClass:NSString.class] && [raw length] ? raw : ([sk isEqualToString:@"keyBarSnippets"] ? MVKeyBarDefaultSnippets() : @"");
        k.onSave = ^(NSString *r) { [ws _set:r for:@{ @"key": sk }]; };
        if (self.navigationController) [self.navigationController pushViewController:k animated:YES];
        else [self presentViewController:[[UINavigationController alloc] initWithRootViewController:k] animated:YES completion:nil];
        return;
    }
    if ([kind isEqualToString:@"PSLinkCell"] && [it[@"customController"] isEqual:@"MVDockOrderController"]) {
        MVKeyOrderPanel *k = [MVKeyOrderPanel new];
        k.dock = YES;
        NSArray *ord = _values[@"dockIcons"];
        k.order = [ord isKindOfClass:NSArray.class] && ord.count >= 2 ? ord : MVDockDefaultOrder();
        k.onSave = ^(NSArray *o) { [ws _set:o for:@{ @"key": @"dockIcons" }]; };
        if (self.navigationController) [self.navigationController pushViewController:k animated:YES];
        else [self presentViewController:[[UINavigationController alloc] initWithRootViewController:k] animated:YES completion:nil];
        return;
    }
    if ([kind isEqualToString:@"PSLinkCell"] && [it[@"customController"] isEqual:@"MVKeyOrderController"]) {
        MVKeyOrderPanel *k = [MVKeyOrderPanel new];
        NSArray *ord = _values[@"keyBarOrder"];
        k.order = [ord isKindOfClass:NSArray.class] && ord.count ? ord : MVKeyBarDefaultOrder();
        k.onSave = ^(NSArray *o) { [ws _set:o for:@{ @"key": @"keyBarOrder" }]; };
        if (self.navigationController) [self.navigationController pushViewController:k animated:YES];
        else [self presentViewController:[[UINavigationController alloc] initWithRootViewController:k] animated:YES completion:nil];
        return;
    }
    if ([kind isEqualToString:@"PSLinkCell"] && [it[@"pageLink"] length]) {
        MVSettingsController *sub = [MVSettingsController new];
        sub.pageID = it[@"pageLink"];
        sub.title = it[@"label"];
        sub.onChange = self.onChange;
        sub.onNeedsReopen = self.onNeedsReopen;
        if (self.navigationController) [self.navigationController pushViewController:sub animated:YES];
        else {
            UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:sub];
            [self presentViewController:nav animated:YES completion:nil];
        }
        return;
    }
    if ([kind isEqualToString:@"PSButtonCell"]) {
        UIView *cell = [tv cellForRowAtIndexPath:ip];
        [self _runButton:it from:(cell ?: (UIView *)tv)];
        return;
    }
    if ([kind isEqualToString:@"PSLinkListCell"]) {
        NSArray *vals = it[@"validValues"], *titles = it[@"validTitles"];
        id cur = [self _valueFor:it];
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:it[@"label"] message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSUInteger k = 0; k < vals.count && k < titles.count; k++) {
            NSString *t = [vals[k] isEqual:cur] ? [@"✓ " stringByAppendingString:titles[k]] : titles[k];
            [sheet addAction:[UIAlertAction actionWithTitle:t style:UIAlertActionStyleDefault handler:^(id _) {
                [ws _set:vals[k] for:it];
                [ws.tableView reloadRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationNone];
            }]];
        }
        [sheet addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        UITableViewCell *cell = [tv cellForRowAtIndexPath:ip];
        sheet.popoverPresentationController.sourceView = cell ?: tv;
        sheet.popoverPresentationController.sourceRect = cell ? cell.bounds : tv.bounds;
        [self presentViewController:sheet animated:YES completion:nil];
    } else if ([kind isEqualToString:@"PSEditTextCell"] || [kind isEqualToString:@"PSSecureEditTextCell"]) {
        BOOL secure = [kind isEqualToString:@"PSSecureEditTextCell"];
        BOOL pin = [it[@"key"] isEqualToString:@"lockPIN"];
        id v = [self _valueFor:it];
        NSString *cur = [v isKindOfClass:NSString.class] ? v : (v ? [NSString stringWithFormat:@"%@", v] : @"");
        void (^edit)(void) = ^{
            [ws _ask:it[@"label"] message:(pin ? @"Để trống = bỏ mã khoá" : nil) value:(secure ? @"" : cur)
              secure:secure number:pin then:^(NSString *text) {
                [ws _set:[text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] for:it];
                [ws.tableView reloadRowsAtIndexPaths:@[ip] withRowAnimation:UITableViewRowAnimationNone];
            }];
        };
        // changing the folder PIN here needs the current one (the panel can be opened by anyone holding the phone)
        if (pin && cur.length) {
            [self _ask:@"Mã khoá hiện tại" message:nil value:@"" secure:YES number:YES then:^(NSString *old) {
                if ([old isEqualToString:cur]) { dispatch_async(dispatch_get_main_queue(), edit); return; }
                [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeError];
                UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Sai mã" message:nil preferredStyle:UIAlertControllerStyleAlert];
                [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
                [ws presentViewController:a animated:YES completion:nil];
            }];
        } else edit();
    }
}

// One text field. In an app: normal alert (real keyboard). In SpringBoard: the system prompt.
- (void)_ask:(NSString *)title message:(NSString *)msg value:(NSString *)value secure:(BOOL)secure number:(BOOL)number
        then:(void (^)(NSString *))done {
    if ([MVStore shared].isClient) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
        [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.text = value;
            tf.secureTextEntry = secure;
            if (number) tf.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
            tf.clearButtonMode = UITextFieldViewModeWhileEditing;
            tf.autocorrectionType = UITextAutocorrectionTypeNo;
        }];
        [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(id _) {
            if (done) done(a.textFields.firstObject.text ?: @"");
        }]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    [MVTextPrompt showWithTitle:title message:msg fields:@[title] values:@[value ?: @""] secure:secure okButton:@"Lưu"
                     hideWindow:self.view.window completion:^(NSInteger button, NSArray<NSString *> *texts) {
        if (button == 0 && done) done(texts.firstObject ?: @"");
    }];
}

#pragma mark Buttons (same as Cài đặt → CopyHTPN)

- (void)_message:(NSString *)title text:(NSString *)msg {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_confirm:(NSString *)title text:(NSString *)msg button:(NSString *)ok destructive:(BOOL)red then:(void (^)(void))then {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:ok style:(red ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault)
                                         handler:^(id _) { then(); }]];
    [self presentViewController:a animated:YES completion:nil];
}

// "Đang …" while SpringBoard works, then `then` with its answer
- (void)_run:(NSString *)action args:(NSDictionary *)args title:(NSString *)title then:(void (^)(NSDictionary *r))then {
    _progress = [UIAlertController alertControllerWithTitle:title message:@"Vui lòng chờ…" preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) ws = self;
    // start once "Đang…" is on screen, so it can always be taken down again
    [self presentViewController:_progress animated:YES completion:^{
        [[MVStore shared] runAction:action args:args completion:^(NSDictionary *r) {
            typeof(self) s = ws;
            if (!s) return;
            void (^next)(void) = ^{ then(r); };
            UIAlertController *p = s->_progress;
            s->_progress = nil;
            if (p.presentingViewController) [p dismissViewControllerAnimated:YES completion:next];
            else next();
        }];
    }];
}

- (void)_share:(NSURL *)url from:(UIView *)source {
    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
    share.popoverPresentationController.sourceView = source ?: self.view;
    share.popoverPresentationController.sourceRect = source ? source.bounds : CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
    [self presentViewController:share animated:YES completion:nil];
}

- (void)_setValue:(id)v forPref:(NSString *)key {   // read-only rows refreshed from an answer
    if (!key) return;
    if (v) _values[key] = v; else [_values removeObjectForKey:key];
    [self.tableView reloadData];
}

- (void)_runButton:(NSDictionary *)it from:(UIView *)source {
    NSString *a = it[@"action"];
    MVStore *store = [MVStore shared];
    __weak typeof(self) ws = self;

    if ([a isEqualToString:@"editAreas:"]) {                              // sửa nhanh khu vực / chung cư / cụm nổi bật
        MVScriptAreaController *vc = [MVScriptAreaController new];
        if (self.navigationController) [self.navigationController pushViewController:vc animated:YES];
        return;
    }
    if ([a isEqualToString:@"manageScripts:"]) {                          // Script đã thêm · nút CC / NC · xoá
        NSArray<NSString *> *list = [MVScriptRunner availableScripts];
        NSString *ccS = [MVScriptRunner buttonScript:YES], *ncS = [MVScriptRunner buttonScript:NO];
        UIAlertController *sh = [UIAlertController alertControllerWithTitle:@"Script đã thêm"
            message:list.count ? [NSString stringWithFormat:@"Nút CC: %@\nNút NC: %@\n\nChạm 1 script để gắn cho nút CC / NC hoặc xoá",
                                  ccS ?: @"(tự đoán theo tên)", ncS ?: @"(tự đoán theo tên)"] : @"Chưa có script nào."
            preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSString *name in list) {
            NSString *tag = [ccS isEqual:name] ? @"  · nút CC" : [ncS isEqual:name] ? @"  · nút NC" : @"";
            [sh addAction:[UIAlertAction actionWithTitle:[name stringByAppendingString:tag] style:UIAlertActionStyleDefault handler:^(id _) {
                UIAlertController *c = [UIAlertController alertControllerWithTitle:name message:nil preferredStyle:UIAlertControllerStyleActionSheet];
                [c addAction:[UIAlertAction actionWithTitle:@"🏢  Dùng cho nút CC" style:UIAlertActionStyleDefault handler:^(id _) {
                    [MVScriptRunner setButtonScript:name cc:YES]; [ws _message:@"Script" text:[@"🔘 Nút CC dùng " stringByAppendingString:name]];
                }]];
                [c addAction:[UIAlertAction actionWithTitle:@"🏠  Dùng cho nút NC" style:UIAlertActionStyleDefault handler:^(id _) {
                    [MVScriptRunner setButtonScript:name cc:NO]; [ws _message:@"Script" text:[@"🔘 Nút NC dùng " stringByAppendingString:name]];
                }]];
                [c addAction:[UIAlertAction actionWithTitle:@"✨  Sửa bằng Claude…" style:UIAlertActionStyleDefault handler:^(id _) {
                    NSString *path = [[MVScriptRunner scriptsDirectory] stringByAppendingPathComponent:name];
                    NSString *src = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
                    NSString *sample = nil;
                    for (MVItem *i in store.items) if (i.type != MVItemTypeImage && i.text.length > 60) { sample = i.text; break; }
                    [MVScriptAIEdit presentForScript:name source:src sample:sample from:ws save:^(NSString *text) {
                        if (store.isClient) {
                            [store sendCommand:@{ @"op": @"importScript", @"name": name, @"text": text }];   // SpringBoard lưu (giữ bản cũ)
                            [text writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];   // bản trong app dùng ngay
                        } else {
                            NSString *e = nil;
                            [MVScriptRunner importScriptText:text name:name error:&e];
                            [MVScriptRunner publishList];
                        }
                    }];
                }]];
                [c addAction:[UIAlertAction actionWithTitle:@"📤  Xuất file (chia sẻ)…" style:UIAlertActionStyleDefault handler:^(id _) {
                    NSString *src = [NSString stringWithContentsOfFile:[[MVScriptRunner scriptsDirectory] stringByAppendingPathComponent:name] encoding:NSUTF8StringEncoding error:nil];
                    [MVScriptAIEdit shareScript:name text:src from:ws];
                }]];
                if ([MVScriptRunner hasBackup:name])
                    [c addAction:[UIAlertAction actionWithTitle:@"↩  Lấy lại bản trước" style:UIAlertActionStyleDefault handler:^(id _) {
                        BOOL ok = [MVScriptRunner restoreBackup:name];
                        [ws _message:@"Script" text:ok ? [NSString stringWithFormat:@"↩ Đã lấy lại bản trước của %@ (bấm lần nữa là đổi lại bản vừa sửa).", name] : @"Không còn bản trước."];
                    }]];
                [c addAction:[UIAlertAction actionWithTitle:@"🗑  Xoá script" style:UIAlertActionStyleDestructive handler:^(id _) {
                    [ws _confirm:[NSString stringWithFormat:@"Xoá %@?", name] text:@"Thư mục / nút đang dùng script này sẽ trở về dán tin gốc. Không hoàn tác được."
                          button:@"Xoá" destructive:YES then:^{
                        if (store.isClient) {
                            [store sendCommand:@{ @"op": @"deleteScript", @"name": name }];   // SpringBoard xoá bản gốc
                            [[NSFileManager defaultManager] removeItemAtPath:[[MVScriptRunner scriptsDirectory] stringByAppendingPathComponent:name] error:nil];
                        } else [MVScriptRunner deleteScript:name];
                        [ws _message:@"Script" text:[@"🗑 Đã xoá " stringByAppendingString:name]];
                    }];
                }]];
                [c addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
                c.popoverPresentationController.sourceView = source ?: ws.view;
                [ws presentViewController:c animated:YES completion:nil];
            }]];
        }
        [sh addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
        sh.popoverPresentationController.sourceView = source ?: self.view;
        [self presentViewController:sh animated:YES completion:nil];
        return;
    }

    if ([a isEqualToString:@"saveSettings:"]) {                           // 💾 lưu toàn bộ cài đặt đang dùng thành 1 bản
        NSDateFormatter *df = [NSDateFormatter new]; df.dateFormat = @"dd/MM HH:mm";
        [self _ask:@"Lưu cài đặt hiện tại" message:@"Đặt tên cho bản lưu" value:[@"Cài đặt " stringByAppendingString:[df stringFromDate:NSDate.date]] secure:NO number:NO then:^(NSString *name) {
            name = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if (!name.length) return;
            NSMutableDictionary *snap = [NSMutableDictionary dictionary];
            for (NSString *k in ws.values) if (MVSavableSetting(k)) snap[k] = ws.values[k];
            NSMutableDictionary *all = [MVSavedSettings(ws.values) mutableCopy];
            all[name] = @{ @"date": NSDate.date, @"prefs": snap };
            [ws _setKey:@"savedSettings" value:all];
            [ws _message:@"💾 Đã lưu" text:[NSString stringWithFormat:@"%@\n%lu mục cài đặt.\nVào \"Khôi phục cài đặt đã lưu\" để quay lại bản này bất cứ lúc nào.", name, (unsigned long)snap.count]];
        }];
        return;
    }
    if ([a isEqualToString:@"restoreSettings:"]) {                        // ↩︎ quay lại 1 bản đã lưu / gửi file / xoá
        NSDictionary *all = MVSavedSettings(_values);
        if (!all.count) { [self _message:@"Chưa có bản lưu" text:@"Bấm \"Lưu cài đặt hiện tại\" trước."]; return; }
        UIAlertController *sh = [UIAlertController alertControllerWithTitle:@"Cài đặt đã lưu" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        NSArray *names = [all keysSortedByValueUsingComparator:^NSComparisonResult(NSDictionary *x, NSDictionary *y) { return [y[@"date"] compare:x[@"date"]]; }];
        for (NSString *name in names) {
            NSDictionary *snap = [all[name][@"prefs"] isKindOfClass:NSDictionary.class] ? all[name][@"prefs"] : @{};
            [sh addAction:[UIAlertAction actionWithTitle:name style:UIAlertActionStyleDefault handler:^(id _) {
                UIAlertController *c = [UIAlertController alertControllerWithTitle:name message:[NSString stringWithFormat:@"%lu mục cài đặt", (unsigned long)snap.count] preferredStyle:UIAlertControllerStyleActionSheet];
                [c addAction:[UIAlertAction actionWithTitle:@"↩︎  Khôi phục bản này" style:UIAlertActionStyleDefault handler:^(id _) {
                    [ws _confirm:@"Khôi phục cài đặt?" text:@"Mọi cài đặt trở về như lúc lưu bản này. Tắt mở lại app đang dùng để áp dụng hết." button:@"Khôi phục" destructive:NO then:^{
                        [[MVStore shared] setSharedPrefs:snap];
                        [ws _applyLocalPrefs:snap];
                        [ws _message:@"↩︎ Đã khôi phục" text:name];
                    }];
                }]];
                [c addAction:[UIAlertAction actionWithTitle:@"📤  Gửi file cài đặt" style:UIAlertActionStyleDefault handler:^(id _) {
                    NSString *safe = [[name componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/:\\ "]] componentsJoinedByString:@"-"];
                    NSString *p = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"CopyHTPN-%@.plist", safe]];
                    NSData *d = [NSPropertyListSerialization dataWithPropertyList:snap format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
                    if (d && [d writeToFile:p atomically:YES]) [ws _share:[NSURL fileURLWithPath:p] from:source];
                }]];
                [c addAction:[UIAlertAction actionWithTitle:@"🗑  Xoá bản lưu" style:UIAlertActionStyleDestructive handler:^(id _) {
                    NSMutableDictionary *m = [MVSavedSettings(ws.values) mutableCopy];
                    [m removeObjectForKey:name];
                    [ws _setKey:@"savedSettings" value:m];
                }]];
                [c addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
                c.popoverPresentationController.sourceView = source ?: ws.view;
                [ws presentViewController:c animated:YES completion:nil];
            }]];
        }
        [sh addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
        sh.popoverPresentationController.sourceView = source ?: self.view;
        [self presentViewController:sh animated:YES completion:nil];
        return;
    }

    if ([a isEqualToString:@"copyDeviceCode:"]) {
        NSString *code = [_values[@"deviceCode"] isKindOfClass:NSString.class] ? _values[@"deviceCode"] : nil;
        if (!code.length) { [self _message:@"Chưa có mã máy" text:@"Hãy respring một lần rồi mở lại."]; return; }
        [store syncChangeCount];
        MVOwnSetString(code);
        [store syncChangeCount];   // not a new history item
        [self _message:@"Đã sao chép mã máy" text:[NSString stringWithFormat:@"%@\nGửi mã này cho người bán để nhận key.", code]];

    } else if ([a isEqualToString:@"activate:"]) {
        [self _ask:@"Nhập key" message:@"Dán key người bán gửi rồi bấm Lưu" value:@"" secure:NO number:NO then:^(NSString *key) {
            key = [key stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (!key.length) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                [ws _run:@"activate" args:@{ @"key": key } title:@"Đang kích hoạt" then:^(NSDictionary *r) {
                    [ws _setValue:r[@"status"] forPref:@"licenseStatus"];
                    [ws _message:@"Kích hoạt" text:([r[@"status"] length] ? r[@"status"] : (r[@"error"] ?: @"Chưa nhận được kết quả, thử lại."))];
                }];
            });
        }];

    } else if ([a isEqualToString:@"pickColor:"]) {
        _colorKey = it[@"colorKey"];
        if (!_colorKey) return;
        NSString *ck = _colorKey;
        id cur = _values[ck];
        [MVColorSheet presentFrom:self title:it[@"label"] hex:([cur isKindOfClass:NSString.class] ? cur : nil) onDone:^(NSString *hex) {
            [ws _set:hex for:@{ @"key": ck }];
            [ws.tableView reloadData];
        }];

    } else if ([a isEqualToString:@"resetKeyBarColors:"]) {
        for (NSString *k in MVKeyBarColorKeys()) [self _set:@"" for:@{ @"key": k }];
        [self.tableView reloadData];

    } else if ([a isEqualToString:@"resetColors:"]) {
        for (NSString *k in MVCustomColorKeys()) [self _set:@"" for:@{ @"key": k }];
        [self.tableView reloadData];

    } else if ([a isEqualToString:@"backupNow:"]) {
        [self _run:@"backup" args:nil title:@"Đang sao lưu" then:^(NSDictionary *r) {
            NSString *path = r[@"path"];
            if (![path length]) { [ws _message:@"Không sao lưu được" text:([r[@"error"] length] ? r[@"error"] : @"Thử lại sau.")]; return; }
            if (![[NSFileManager defaultManager] isReadableFileAtPath:path]) {
                [ws _message:@"Đã sao lưu" text:[NSString stringWithFormat:@"File nằm ở:\n%@\n(mở bằng Filza để gửi đi)", path]];
                return;
            }
            [ws _share:[NSURL fileURLWithPath:path] from:source];
        }];

    } else if ([a isEqualToString:@"restoreFromFile:"] || [a isEqualToString:@"importScript:"]) {
        _pickingScript = [a isEqualToString:@"importScript:"];
        NSArray *types = _pickingScript
            ? @[[UTType typeWithFilenameExtension:@"js"] ?: UTTypeSourceCode, UTTypePlainText, UTTypeData]
            : @[[UTType typeWithFilenameExtension:@"copyhtpn"] ?: UTTypeData, UTTypeData];
        UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:YES];
        p.delegate = self;
        p.allowsMultipleSelection = NO;
        [self presentViewController:p animated:YES completion:nil];

    } else if ([a isEqualToString:@"importCopyVault:"]) {
        [self _confirm:@"Nhập từ CopyVault"
                  text:@"Chuyển toàn bộ Lưu trữ (theo nhóm → thư mục Yêu thích) và Lịch sử của CopyVault sang CopyHTPN, kèm ảnh gốc. Không xoá dữ liệu đang có; mục đã nhập trước đó sẽ được thay ảnh nét.\n\nNhiều ảnh có thể mất vài phút, đừng tắt máy."
                button:@"Nhập" destructive:NO then:^{ [ws _importCopyVault:nil]; }];

    } else if ([a isEqualToString:@"importCopyVaultFolders:"]) {
        [self _run:@"copyVaultList" args:nil title:@"Đang đọc CopyVault" then:^(NSDictionary *r) {
            NSArray *groups = [r[@"groups"] isKindOfClass:NSArray.class] ? r[@"groups"] : nil;
            if (!groups.count) {
                NSString *err = [r[@"error"] length] ? r[@"error"] : @"Không có thư mục nào để nhập.";
                [ws _message:@"CopyVault" text:err];
                return;
            }
            // Cách A: tick nhóm → chép hết vào Lịch sử; ⓘ → Cách B chọn từng tin
            MVCVGroupsController *picker = [[MVCVGroupsController alloc] initWithStyle:UITableViewStyleInsetGrouped];
            picker.groups = groups;
            picker.onFinished = ^(NSString *msg) {
                typeof(self) s = ws;
                if (!s) return;
                [s.navigationController popToViewController:s animated:YES];
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                    [ws _dataReplaced:@"CopyVault" message:msg];
                });
            };
            [ws.navigationController pushViewController:picker animated:YES];
        }];

    } else if ([a isEqualToString:@"icloudNow:"]) {
        [self _run:@"icloud" args:nil title:@"Đang sao lưu lên iCloud" then:^(NSDictionary *r) {
            NSString *status = [r[@"status"] length] ? r[@"status"] : (r[@"error"] ?: @"Xong.");
            [ws _setValue:r[@"status"] forPref:@"icloudStatus"];
            [ws _message:@"iCloud Drive" text:([status hasPrefix:@"✅"]
                ? [NSString stringWithFormat:@"Đã lưu lúc %@\nFile: iCloud Drive → CopyHTPN → CopyHTPN-tu-dong.copyhtpn", [status substringFromIndex:2]]
                : status)];
        }];

    } else if ([a isEqualToString:@"clearDebugLog:"]) {
        UIAlertController *al = [UIAlertController alertControllerWithTitle:@"Xoá nhật ký lỗi?" message:@"Nhật ký cũ sẽ bị xoá, lần gửi sau chỉ còn các dòng mới."
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [al addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        [al addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
            NSString *mine = [[NSTemporaryDirectory() stringByAppendingPathComponent:@"CopyHTPN"] stringByAppendingPathComponent:@"client.log"];
            [[NSFileManager defaultManager] removeItemAtPath:mine error:nil];
            notify_post(kMVNotifyDebugClear);
        }]];
        [self presentViewController:al animated:YES completion:nil];
    } else if ([a isEqualToString:@"shareDebugLog:"]) {
        [self _run:@"debugLog" args:nil title:@"Đang lấy nhật ký" then:^(NSDictionary *r) {
            NSString *t = [r[@"text"] length] ? r[@"text"] : (r[@"error"] ?: @"(trống)");
            NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"CopyHTPN-nhat-ky.txt"];
            [t writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
            [ws _share:[NSURL fileURLWithPath:path] from:source];
        }];

    } else if ([a isEqualToString:@"clearHistory:"]) {
        [self _confirm:@"Xoá lịch sử?" text:@"Mục đã ghim và nội dung trong thư mục sẽ được giữ lại." button:@"Xoá" destructive:YES
                  then:^{ [[MVStore shared] clearUnpinned]; if (ws.onChange) ws.onChange(@"", nil); }];

    } else if ([a isEqualToString:@"contactAuthor:"]) {
        NSString *phone = @"0977003393";
        UIAlertController *s = [UIAlertController alertControllerWithTitle:@"Phạm Tư Huynh" message:phone preferredStyle:UIAlertControllerStyleActionSheet];
        [s addAction:[UIAlertAction actionWithTitle:@"Gọi điện" style:UIAlertActionStyleDefault handler:^(id _) {
            [[UIApplication sharedApplication] openURL:[NSURL URLWithString:[@"tel:" stringByAppendingString:phone]] options:@{} completionHandler:nil];
        }]];
        [s addAction:[UIAlertAction actionWithTitle:@"Nhắn Zalo" style:UIAlertActionStyleDefault handler:^(id _) {
            [[UIApplication sharedApplication] openURL:[NSURL URLWithString:[@"https://zalo.me/" stringByAppendingString:phone]] options:@{} completionHandler:nil];
        }]];
        [s addAction:[UIAlertAction actionWithTitle:@"Sao chép số" style:UIAlertActionStyleDefault handler:^(id _) {
            MVOwnSetString(phone);
        }]];
        [s addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        s.popoverPresentationController.sourceView = source;
        s.popoverPresentationController.sourceRect = source.bounds;
        [self presentViewController:s animated:YES completion:nil];
    }
}

- (void)_importCopyVault:(NSArray<NSString *> *)keys {
    __weak typeof(self) ws = self;
    [self _run:@"copyVault" args:(keys ? @{ @"keys": keys } : nil) title:@"Đang nhập từ CopyVault" then:^(NSDictionary *r) {
        NSString *msg = [r[@"result"] length] ? r[@"result"] : (r[@"error"] ?: @"Xong.");
        [ws _dataReplaced:@"CopyVault" message:msg];
    }];
}

// Restore / import changed the data behind the panel: in an app the panel shows a copy, so reopen it
- (void)_dataReplaced:(NSString *)title message:(NSString *)msg {
    BOOL client = [MVStore shared].isClient;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title
        message:(client ? [msg stringByAppendingString:@"\n\nBảng sẽ đóng lại, mở lại để thấy dữ liệu mới."] : msg)
        preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) ws = self;
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(id _) {
        if (client) { if (ws.onNeedsReopen) ws.onNeedsReopen(); }
        else if (ws.onChange) ws.onChange(@"", nil);
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

#pragma mark Colour picker

- (void)_saveColor:(UIColor *)c {
    if (!_colorKey || !c) return;
    CGFloat r, g, b, al;
    if (![c getRed:&r green:&g blue:&b alpha:&al]) return;
    NSString *hex = [NSString stringWithFormat:@"%02X%02X%02X", (int)lround(MIN(MAX(r, 0), 1) * 255),
                     (int)lround(MIN(MAX(g, 0), 1) * 255), (int)lround(MIN(MAX(b, 0), 1) * 255)];
    [self _set:hex for:@{ @"key": _colorKey }];
    [self.tableView reloadData];
}
- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)vc { [self _saveColor:vc.selectedColor]; }
- (void)colorPickerViewController:(UIColorPickerViewController *)vc didSelectColor:(UIColor *)color continuously:(BOOL)cont {
    if (!cont) [self _saveColor:color];
}

#pragma mark Document picker (khôi phục / script)

- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    NSString *path = url.path;
    // an app's own files: put a copy next to the snapshot, where SpringBoard reads the app's commands
    if ([MVStore shared].isClient) {
        NSString *dest = [[MVStore clientRoot] stringByAppendingPathComponent:[@"incoming-" stringByAppendingString:url.lastPathComponent]];
        [[NSFileManager defaultManager] removeItemAtPath:dest error:nil];
        if ([[NSFileManager defaultManager] copyItemAtPath:path toPath:dest error:nil]) path = dest;
    }
    __weak typeof(self) ws = self;
    if (_pickingScript) {
        _pickingScript = NO;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [ws _run:@"script" args:@{ @"path": path } title:@"Đang thêm script" then:^(NSDictionary *r) {
                NSString *res = [r[@"result"] length] ? r[@"result"] : (r[@"error"] ?: @"Xong.");
                [ws _message:@"Script" text:([res hasPrefix:@"✅"]
                    ? [res stringByAppendingString:@"\n\nGiờ nhấn giữ thư mục (VD: NGUYÊN CĂN) → Script khi dán → chọn script này."] : res)];
            }];
        });
        return;
    }
    // a shared folder (from "Sao lưu / gửi thư mục này") is added, nothing is replaced
    NSFileHandle *peek = [NSFileHandle fileHandleForReadingAtPath:path];
    NSData *head = [peek readDataOfLength:4096];
    [peek closeFile];
    BOOL folderOnly = head && [head rangeOfData:[@"kind" dataUsingEncoding:NSUTF8StringEncoding] options:0 range:NSMakeRange(0, head.length)].location != NSNotFound
                           && [head rangeOfData:[@"folder" dataUsingEncoding:NSUTF8StringEncoding] options:0 range:NSMakeRange(0, head.length)].location != NSNotFound;
    NSString *msg = folderOnly
        ? [NSString stringWithFormat:@"%@\n\nThư mục, tin và ảnh trong file được THÊM vào Yêu thích. Dữ liệu đang có giữ nguyên.", url.lastPathComponent]
        : [NSString stringWithFormat:@"%@\n\nLịch sử, thư mục, ảnh và cài đặt hiện tại sẽ được thay bằng nội dung trong file. Key kích hoạt của máy này giữ nguyên.", url.lastPathComponent];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [ws _confirm:(folderOnly ? @"Nhập thư mục?" : @"Khôi phục bản sao lưu?") text:msg
              button:(folderOnly ? @"Nhập" : @"Khôi phục") destructive:!folderOnly then:^{
            [ws _run:@"restore" args:@{ @"path": path } title:@"Đang khôi phục" then:^(NSDictionary *r) {
                [ws _dataReplaced:@"Khôi phục" message:([r[@"result"] length] ? r[@"result"] : (r[@"error"] ?: @"Xong."))];
            }];
        }];
    });
}

@end
