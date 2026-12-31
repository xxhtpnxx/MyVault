#import "../MVAIChips.h"
#import "../MVAIVoice.h"
#import "../MVColorSheet.h"
#import "MVRootListController.h"
#import <Preferences/PSSpecifier.h>
#import <Preferences/PSViewController.h>
#import <notify.h>
#import "MVShared.h"
#import "MVAITemplates.h"
#import "../MVScriptAIEdit.h"
#import "../MVScriptArea.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface MVRootListController () <UIDocumentPickerDelegate, UIColorPickerViewControllerDelegate>
- (void)_backupFinished:(NSString *)name;
@end

static void MVBackupFinished(CFNotificationCenterRef c, void *observer, CFStringRef name, const void *o, CFDictionaryRef i);

// "Nhập từ CopyVault theo thư mục…": tick the CopyVault groups to bring over
@interface MVCopyVaultPicker : UITableViewController
@property (nonatomic, copy) NSArray<NSDictionary *> *groups;   // { name, key, count }
@property (nonatomic, copy) void (^onImport)(NSArray<NSString *> *keys);
@end

@implementation MVCopyVaultPicker {
    NSMutableSet<NSString *> *_chosen;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Chọn thư mục CopyVault";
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
    return s == 1 ? @"Chép vào đầu Lịch sử (bỏ tin đã có, tự gộp chữ + ảnh), kèm ảnh gốc. Xong tick rồi Gom vào thư mục. Chọn từng tin: dùng ⚙︎ trong bảng." : nil;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"g"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"g"];
    if (ip.section == 0) {
        BOOL all = _chosen.count == self.groups.count && self.groups.count;
        c.textLabel.text = all ? @"Bỏ chọn tất cả" : @"Chọn tất cả";
        c.textLabel.textColor = UIColor.systemBlueColor;
        c.detailTextLabel.text = nil;
        c.accessoryType = UITableViewCellAccessoryNone;
        return c;
    }
    NSDictionary *g = self.groups[ip.row];
    c.textLabel.text = g[@"name"];
    c.textLabel.textColor = UIColor.labelColor;
    c.detailTextLabel.text = [NSString stringWithFormat:@"%@ tin", g[@"count"]];
    c.accessoryType = [_chosen containsObject:g[@"key"]] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0) {
        if (_chosen.count == self.groups.count) [_chosen removeAllObjects];
        else for (NSDictionary *g in self.groups) [_chosen addObject:g[@"key"]];
    } else {
        NSString *k = self.groups[ip.row][@"key"];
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

@implementation MVRootListController {
    UIAlertController *_progress;
    BOOL _pickingScript;
    NSString *_replaceScript;   // 🔄 thay nội dung script này bằng file mới chọn
    NSString *_colorKey;   // which "Màu riêng" is being picked
}

- (NSString *)pageID { return @"root"; }

static UIImage *MVIconTile(NSString *sym, NSString *hex) {
    uint32_t v = MVParseHexColor(hex);
    UIColor *bg = v ? [UIColor colorWithRed:((v >> 16) & 0xFF) / 255.0 green:((v >> 8) & 0xFF) / 255.0 blue:(v & 0xFF) / 255.0 alpha:1] : UIColor.systemBlueColor;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(29, 29)];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [bg setFill];
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 29, 29) cornerRadius:7] fill];
        UIImage *g = [[UIImage systemImageNamed:sym withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightSemibold]]
                      imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
        if (g) [g drawInRect:CGRectMake((29 - g.size.width) / 2, (29 - g.size.height) / 2, g.size.width, g.size.height)];
    }];
}

- (NSArray *)specifiers {
    if (!_specifiers) {
        NSArray *all = [self loadSpecifiersFromPlistName:@"Root" target:self];
        NSString *pid = [self pageID];
        NSMutableArray *mine = [NSMutableArray array];
        for (PSSpecifier *sp in all) {
            NSString *pg = [sp propertyForKey:@"page"] ?: @"root";
            if (![pg isEqualToString:pid]) continue;
            NSString *sym = [sp propertyForKey:@"sfIcon"];
            if (sym) [sp setProperty:MVIconTile(sym, [sp propertyForKey:@"iconColor"]) forKey:@"iconImage"];
            if ([sp propertyForKey:@"pageLink"] || [sp propertyForKey:@"customController"]) {
                NSString *cls = [sp propertyForKey:@"customController"] ?: @"MVPageListController";
                sp.detailControllerClass = NSClassFromString(cls);
                sp.cellType = PSLinkCell;
            }
            [mine addObject:sp];
        }
        _specifiers = mine;
        [self _updateColorSwatches];
    }
    return _specifiers;
}

// Thẻ đầu trang (kiểu GhostBoard)
- (UIView *)_headerCard {
    CGFloat W = UIScreen.mainScreen.bounds.size.width;
    UIView *wrap = [[UIView alloc] initWithFrame:CGRectMake(0, 0, W, 150)];
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(16, 10, W - 32, 130)];
    card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    card.layer.cornerRadius = 18;
    card.clipsToBounds = YES;
    CAGradientLayer *g = [CAGradientLayer layer];
    g.frame = CGRectMake(0, 0, 1000, 130);
    g.colors = @[(id)[UIColor colorWithRed:0.12 green:0.20 blue:0.55 alpha:1].CGColor, (id)[UIColor colorWithRed:0.30 green:0.36 blue:0.95 alpha:1].CGColor];
    g.startPoint = CGPointMake(0, 0); g.endPoint = CGPointMake(1, 1);
    [card.layer addSublayer:g];
    [wrap addSubview:card];
    UIImageView *ic = [[UIImageView alloc] initWithFrame:CGRectMake(16, 18, 64, 64)];
    ic.image = MVIconTile(@"doc.on.clipboard.fill", @"0A84FF");
    ic.layer.cornerRadius = 15; ic.clipsToBounds = YES;
    [card addSubview:ic];
    UILabel *t = [[UILabel alloc] initWithFrame:CGRectMake(92, 16, W - 140, 34)];
    t.text = @"CopyHTPN"; t.textColor = UIColor.whiteColor; t.font = [UIFont systemFontOfSize:28 weight:UIFontWeightHeavy];
    [card addSubview:t];
    UILabel *st = [[UILabel alloc] initWithFrame:CGRectMake(92, 50, W - 140, 20)];
    st.text = @"Lịch sử chép · Yêu thích · Kho hàng · FBMagic";
    st.textColor = [UIColor colorWithWhite:1 alpha:0.85]; st.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    st.adjustsFontSizeToFitWidth = YES;
    [card addSubview:st];
    UILabel *dv = [[UILabel alloc] initWithFrame:CGRectMake(16, 96, W - 64, 20)];
    dv.text = [NSString stringWithFormat:@"%@ · iOS %@", UIDevice.currentDevice.model, UIDevice.currentDevice.systemVersion];
    dv.textColor = [UIColor colorWithWhite:1 alpha:0.75]; dv.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightRegular];
    [card addSubview:dv];
    return wrap;
}


static id MVPrefValue(NSString *key);
static UIColor *MVPrefColor(NSString *key) {
    uint32_t c = MVParseHexColor(MVPrefValue(key));
    if (!c) return nil;
    return [UIColor colorWithRed:((c >> 16) & 0xFF) / 255.0 green:((c >> 8) & 0xFF) / 255.0 blue:(c & 0xFF) / 255.0 alpha:1];
}

// a coloured circle in front of each "Màu riêng" row (hollow = not set)
- (void)_updateColorSwatches {
    for (PSSpecifier *sp in _specifiers) {
        NSString *key = [sp propertyForKey:@"colorKey"];
        if (!key) continue;
        UIColor *c = MVPrefColor(key);
        UIImage *img = c ? [[UIImage systemImageNamed:@"circle.fill"] imageWithTintColor:c renderingMode:UIImageRenderingModeAlwaysOriginal]
                         : [[UIImage systemImageNamed:@"circle.dashed"] imageWithTintColor:UIColor.systemGrayColor renderingMode:UIImageRenderingModeAlwaysOriginal];
        [sp setProperty:img forKey:@"iconImage"];
    }
}

- (void)_saveHex:(NSString *)hex {
    if (!_colorKey) return;
    CFPreferencesSetAppValue((__bridge CFStringRef)_colorKey, (__bridge CFStringRef)hex, (__bridge CFStringRef)kMVPrefsDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
    notify_post(kMVNotifyPrefs);
    [self _updateColorSwatches];
    [self reloadSpecifiers];
}

// Chọn màu: dải màu + thanh màu (MVColorSheet)
- (void)pickColor:(PSSpecifier *)spec {
    _colorKey = [spec propertyForKey:@"colorKey"];
    if (!_colorKey) return;
    NSString *ck = _colorKey;
    id cur = MVPrefValue(ck);
    __weak typeof(self) ws = self;
    [MVColorSheet presentFrom:self title:spec.name hex:([cur isKindOfClass:NSString.class] ? cur : nil) onDone:^(NSString *hex) {
        __strong typeof(ws) s = ws;
        if (!s) return;
        s->_colorKey = ck;
        if (hex.length) { [s _saveHex:hex]; return; }
        CFPreferencesSetAppValue((__bridge CFStringRef)ck, NULL, (__bridge CFStringRef)kMVPrefsDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
        notify_post(kMVNotifyPrefs);
        [s _updateColorSwatches]; [s reloadSpecifiers];
    }];
}

- (void)_openColorPicker:(PSSpecifier *)spec {
    UIColorPickerViewController *p = [UIColorPickerViewController new];
    p.supportsAlpha = NO;
    p.title = spec.name;
    p.selectedColor = MVPrefColor(_colorKey) ?: UIColor.darkGrayColor;
    p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
}

- (void)_saveColor:(UIColor *)c {
    if (!_colorKey || !c) return;
    CGFloat r, g, b, a;
    if (![c getRed:&r green:&g blue:&b alpha:&a]) return;
    NSString *hex = [NSString stringWithFormat:@"%02X%02X%02X", (int)lround(MIN(MAX(r, 0), 1) * 255), (int)lround(MIN(MAX(g, 0), 1) * 255), (int)lround(MIN(MAX(b, 0), 1) * 255)];
    CFPreferencesSetAppValue((__bridge CFStringRef)_colorKey, (__bridge CFStringRef)hex, (__bridge CFStringRef)kMVPrefsDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
    notify_post(kMVNotifyPrefs);
    [self _updateColorSwatches];
    [self reloadSpecifiers];
}

- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)vc { [self _saveColor:vc.selectedColor]; }
- (void)colorPickerViewController:(UIColorPickerViewController *)vc didSelectColor:(UIColor *)color continuously:(BOOL)cont {
    if (!cont) [self _saveColor:color];
}

- (void)resetKeyBarColors:(PSSpecifier *)spec {
    for (NSString *k in MVKeyBarColorKeys())
        CFPreferencesSetAppValue((__bridge CFStringRef)k, NULL, (__bridge CFStringRef)kMVPrefsDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
    notify_post(kMVNotifyPrefs);
    [self _updateColorSwatches];
    [self reloadSpecifiers];
}

- (void)resetColors:(PSSpecifier *)spec {
    for (NSString *k in MVCustomColorKeys())
        CFPreferencesSetAppValue((__bridge CFStringRef)k, NULL, (__bridge CFStringRef)kMVPrefsDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
    notify_post(kMVNotifyPrefs);
    [self _updateColorSwatches];
    [self reloadSpecifiers];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = [[self pageID] isEqualToString:@"root"] ? @"CopyHTPN" : (self.specifier.name ?: @"CopyHTPN");
    if ([[self pageID] isEqualToString:@"root"]) self.table.tableHeaderView = [self _headerCard];
    CFNotificationCenterRef dc = CFNotificationCenterGetDarwinNotifyCenter();
    CFNotificationCenterAddObserver(dc, (__bridge const void *)self, MVBackupFinished, CFSTR(kMVNotifyBackupDone), NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(dc, (__bridge const void *)self, MVBackupFinished, CFSTR(kMVNotifyCopyVaultListDone), NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(dc, (__bridge const void *)self, MVBackupFinished, CFSTR(kMVNotifyCopyVaultDone), NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(dc, (__bridge const void *)self, MVBackupFinished, CFSTR(kMVNotifyRestoreDone), NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(dc, (__bridge const void *)self, MVBackupFinished, CFSTR(kMVNotifyICloudDone), NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(dc, (__bridge const void *)self, MVBackupFinished, CFSTR(kMVNotifyScriptImportDone), NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
    CFNotificationCenterAddObserver(dc, (__bridge const void *)self, MVBackupFinished, CFSTR(kMVNotifyDebugExportDone), NULL,
                                    CFNotificationSuspensionBehaviorDeliverImmediately);
}

- (void)dealloc {
    CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(), (__bridge const void *)self);
}

#pragma mark Activation

static id MVPrefValue(NSString *key) {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
    CFPropertyListRef v = CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)kMVPrefsDomain);
    return v ? CFBridgingRelease(v) : nil;
}

- (id)deviceCode:(PSSpecifier *)spec { return MVPrefValue(@"deviceCode") ?: @"Respring để lấy mã"; }
- (id)licenseStatus:(PSSpecifier *)spec { return MVPrefValue(@"licenseStatus") ?: @"—"; }

- (void)_toast:(NSString *)title message:(NSString *)msg {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)copyDeviceCode:(PSSpecifier *)spec {
    NSString *code = MVPrefValue(@"deviceCode");
    if (!code) { [self _toast:@"Chưa có mã máy" message:@"Hãy respring một lần rồi mở lại trang này."]; return; }
    [UIPasteboard generalPasteboard].string = code;
    [self _toast:@"Đã sao chép mã máy" message:[NSString stringWithFormat:@"%@\nGửi mã này cho người bán để nhận key.", code]];
}

- (void)activate:(PSSpecifier *)spec {
    [self.view endEditing:YES]; // saves the key field
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        notify_post(kMVNotifyPrefs); // SpringBoard checks the key
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self reloadSpecifiers];
            [self _toast:@"Kích hoạt" message:MVPrefValue(@"licenseStatus") ?: @"Chưa nhận được kết quả, thử lại."];
        });
    });
}

#pragma mark Backup / restore

- (void)_showProgress:(NSString *)title {
    _progress = [UIAlertController alertControllerWithTitle:title message:@"Vui lòng chờ…" preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:_progress animated:YES completion:nil];
}

- (void)_hideProgressThen:(void (^)(void))next {
    if (_progress) { UIAlertController *p = _progress; _progress = nil; [p dismissViewControllerAnimated:YES completion:next]; }
    else if (next) next();
}

// "Sao lưu ngay": SpringBoard writes the file, then we offer the share sheet
// Lưu / khôi phục cài đặt: làm trong ⚙︎ của bảng CopyHTPN
- (void)_onlyInPanel {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Dùng trong bảng CopyHTPN"
        message:@"Mở bảng CopyHTPN → ⚙︎ → Sao lưu & khôi phục để lưu / khôi phục cài đặt." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)saveSettings:(PSSpecifier *)spec { [self _onlyInPanel]; }
- (void)restoreSettings:(PSSpecifier *)spec { [self _onlyInPanel]; }

- (void)backupNow:(PSSpecifier *)spec {
    [self _showProgress:@"Đang sao lưu"];
    notify_post(kMVNotifyBackup);
}

// "Nhập từ CopyVault": SpringBoard reads CopyVault's folder (may take a few minutes with many photos)
- (void)importCopyVault:(PSSpecifier *)spec {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Nhập từ CopyVault"
        message:@"Chuyển toàn bộ Lưu trữ (theo nhóm → thư mục Yêu thích) và Lịch sử của CopyVault sang CopyHTPN, kèm ảnh gốc. Không xoá dữ liệu đang có; mục đã nhập trước đó sẽ được thay ảnh nét.\n\nNhiều ảnh có thể mất vài phút, đừng tắt máy."
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Nhập" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        CFPreferencesSetAppValue(CFSTR("copyVaultOnly"), NULL, (__bridge CFStringRef)kMVPrefsDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
        [self _showProgress:@"Đang nhập từ CopyVault"];
        notify_post(kMVNotifyCopyVault);
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

// "Nhập từ CopyVault theo thư mục…": SpringBoard lists the groups, then we let the user tick them
- (void)importCopyVaultFolders:(PSSpecifier *)spec {
    [self _showProgress:@"Đang đọc CopyVault"];
    notify_post(kMVNotifyCopyVaultList);
}

- (void)_showCopyVaultPicker {
    NSArray *groups = MVPrefValue(@"copyVaultCategories");
    NSString *err = MVPrefValue(@"copyVaultListError");
    if (![groups isKindOfClass:NSArray.class] || !groups.count) {
        [self _toast:@"CopyVault" message:[err isKindOfClass:NSString.class] && [err length] ? err : @"Không có thư mục nào để nhập."];
        return;
    }
    MVCopyVaultPicker *picker = [[MVCopyVaultPicker alloc] initWithStyle:UITableViewStyleInsetGrouped];
    picker.groups = groups;
    __weak typeof(self) ws = self;
    picker.onImport = ^(NSArray<NSString *> *keys) {
        CFPreferencesSetAppValue(CFSTR("copyVaultOnly"), (__bridge CFArrayRef)keys, (__bridge CFStringRef)kMVPrefsDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
        [ws _showProgress:@"Đang nhập từ CopyVault"];
        notify_post(kMVNotifyCopyVault);
    };
    [self.navigationController pushViewController:picker animated:YES];
}

- (id)icloudStatus:(PSSpecifier *)spec { return MVPrefValue(@"icloudStatus") ?: @"Chưa có"; }

- (void)icloudNow:(PSSpecifier *)spec {
    [self _showProgress:@"Đang sao lưu lên iCloud"];
    notify_post(kMVNotifyICloud);
}

// "Gửi nhật ký lỗi"
- (void)shareDebugLog:(PSSpecifier *)spec {
    [self _showProgress:@"Đang lấy nhật ký"];
    notify_post(kMVNotifyDebugExport);
}

// "Xoá nhật ký lỗi": xoá nhật ký của SpringBoard và mọi app cho gọn
- (void)clearDebugLog:(PSSpecifier *)spec {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Xoá nhật ký lỗi?" message:@"Nhật ký cũ sẽ bị xoá, lần gửi sau chỉ còn các dòng mới."
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
        notify_post(kMVNotifyDebugClear);
        UIAlertController *ok = [UIAlertController alertControllerWithTitle:@"🗑 Đã xoá nhật ký lỗi" message:nil preferredStyle:UIAlertControllerStyleAlert];
        [ok addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:ok animated:YES completion:nil];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

// "Thêm script (.js)…"
- (void)importScript:(PSSpecifier *)spec {
    _pickingScript = YES;
    _replaceScript = nil;
    NSArray *types = @[[UTType typeWithFilenameExtension:@"js"] ?: UTTypeSourceCode, UTTypePlainText, UTTypeData];
    UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:YES];
    p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
}

// "Script đã thêm · xem / xoá…": danh sách do SpringBoard ghi vào pref scriptList
// ===== Đọc / lưu script qua SpringBoard (app Cài đặt không vào được thư mục của SpringBoard) =====
static void MVSBCall(const char *req, const char *done, double timeout, void (^cb)(BOOL ok)) {
    __block BOOL fired = NO;
    __block int tok = 0;
    notify_register_dispatch(done, &tok, dispatch_get_main_queue(), ^(int t) {
        if (fired) return;
        fired = YES; notify_cancel(t);
        CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
        cb(YES);
    });
    notify_post(req);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(timeout * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (fired) return;
        fired = YES; notify_cancel(tok);
        cb(NO);
    });
}
static void MVReadScript(NSString *name, void (^cb)(NSString *text, NSString *bak)) {
    CFPreferencesSetAppValue(CFSTR("scriptReadName"), (__bridge CFStringRef)name, (__bridge CFStringRef)kMVPrefsDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
    MVSBCall(kMVNotifyScriptRead, kMVNotifyScriptReadDone, 4, ^(BOOL ok) {
        id t = ok ? MVPrefValue(@"scriptReadText") : nil, b = ok ? MVPrefValue(@"scriptReadBak") : nil;
        cb([t isKindOfClass:NSString.class] && [t length] ? t : nil, [b isKindOfClass:NSString.class] && [b length] ? b : nil);
    });
}
static void MVSaveScript(NSString *name, NSString *text, void (^cb)(NSString *err)) {
    CFPreferencesSetAppValue(CFSTR("scriptSaveName"), (__bridge CFStringRef)name, (__bridge CFStringRef)kMVPrefsDomain);
    CFPreferencesSetAppValue(CFSTR("scriptSaveText"), (__bridge CFStringRef)text, (__bridge CFStringRef)kMVPrefsDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
    MVSBCall(kMVNotifyScriptSave, kMVNotifyScriptSaveDone, 6, ^(BOOL ok) {
        id r = ok ? MVPrefValue(@"scriptSaveResult") : nil;
        if (!ok) { if (cb) cb(@"SpringBoard không phản hồi (respring rồi thử lại)."); return; }
        if (cb) cb([r isEqual:@"ok"] ? nil : ([r isKindOfClass:NSString.class] ? r : @"Không lưu được"));
    });
}

// "Khu vực NC · Chung cư CC · Nổi bật…": đọc 2 script của nút CC / NC qua SpringBoard rồi mở màn sửa
// ✍️ Giọng viết của bạn: bài mẫu cho AI học cách viết
- (void)editAIVoice:(PSSpecifier *)spec {
    MVAIVoiceEditor *e = [MVAIVoiceEditor editorWithSamples:MVAIVoiceClean(MVPrefValue(@"aiVoiceSamples")) save:^(NSArray<NSString *> *samples) {
        CFPreferencesSetAppValue(CFSTR("aiVoiceSamples"), (__bridge CFArrayRef)samples, (__bridge CFStringRef)kMVPrefsDomain);
        CFPreferencesSetAppValue(CFSTR("aiVoiceSamplesT"), (__bridge CFNumberRef)@(NSDate.date.timeIntervalSince1970), (__bridge CFStringRef)kMVPrefsDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
        notify_post(kMVNotifyPrefs);
    }];
    [self.navigationController pushViewController:e animated:YES];
}

// Nút lệnh nhanh của bảng 💬 Chat AI (cũng sửa được ngay trên bảng chat)
- (void)editAIChips:(PSSpecifier *)spec {
    MVAIChipsEditor *e = [MVAIChipsEditor editorWithChips:MVAIChipsClean(MVPrefValue(@"kbAIChips")) save:^(NSArray<NSDictionary *> *chips) {
        CFPreferencesSetAppValue(CFSTR("kbAIChips"), (__bridge CFArrayRef)chips, (__bridge CFStringRef)kMVPrefsDomain);
        CFPreferencesSetAppValue(CFSTR("kbAIChipsT"), (__bridge CFNumberRef)@(NSDate.date.timeIntervalSince1970), (__bridge CFStringRef)kMVPrefsDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
        notify_post(kMVNotifyPrefs);
    }];
    [self.navigationController pushViewController:e animated:YES];
}

- (void)editAreas:(PSSpecifier *)spec {
    id lv = MVPrefValue(@"scriptList"), bv = MVPrefValue(@"scriptButtons");
    NSArray *list = [lv isKindOfClass:NSArray.class] ? lv : @[];
    NSDictionary *nut = [bv isKindOfClass:NSDictionary.class] ? bv : @{};
    NSString *(^guess)(BOOL) = ^NSString *(BOOL cc) {
        NSString *n = nut[cc ? @"cc" : @"nc"];
        if ([n isKindOfClass:NSString.class] && n.length && [list containsObject:n]) return n;
        NSArray *keys = cc ? @[ @"chung cu", @"chungcu", @"apartment", @"cc" ] : @[ @"nguyen can", @"nguyencan", @"rental", @"nc" ];
        for (NSString *k in keys) for (NSString *s in list) {
            NSString *f = [[s stringByApplyingTransform:NSStringTransformStripCombiningMarks reverse:NO] lowercaseString];
            if ([f containsString:k]) return s;
        }
        return nil;
    };
    NSString *ccN = guess(YES), *ncN = guess(NO);
    if (!ccN && !ncN) { [self _toast:@"Khu vực" message:@"Chưa có script cho nút CC / NC. Thêm script rồi gắn nút ở “Script đã thêm”."]; return; }
    NSMutableDictionary *cache = [NSMutableDictionary dictionary];
    __weak typeof(self) ws = self;
    void (^open)(void) = ^{
        [ws _hideProgressThen:^{
            if (!cache.count) { [ws _toast:@"Khu vực" message:@"Không đọc được script (SpringBoard không phản hồi). Respring rồi thử lại."]; return; }
            MVScriptAreaController *vc = [MVScriptAreaController new];
            vc.buttonScript = ^NSString *(BOOL cc) { return cc ? ccN : ncN; };
            vc.readScript = ^NSString *(NSString *n) { return cache[n]; };
            vc.writeScript = ^(NSString *n, NSString *text) {
                cache[n] = text;
                MVSaveScript(n, text, ^(NSString *err) { if (err) [ws _toast:@"Không lưu được" message:err]; });
            };
            [ws.navigationController pushViewController:vc animated:YES];
        }];
    };
    [self _showProgress:@"Đang mở"];
    void (^readNC)(void) = ^{
        if (!ncN || [ncN isEqual:ccN]) { open(); return; }
        MVReadScript(ncN, ^(NSString *t, NSString *b) { if (t) cache[ncN] = t; open(); });
    };
    if (ccN) MVReadScript(ccN, ^(NSString *t, NSString *b) { if (t) cache[ccN] = t; readNC(); });
    else readNC();
}

- (void)manageScripts:(PSSpecifier *)spec {
    CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
    id v = MVPrefValue(@"scriptList");
    NSArray *list = [v isKindOfClass:NSArray.class] ? v : @[];
    id bv = MVPrefValue(@"scriptButtons");
    NSDictionary *nut = [bv isKindOfClass:NSDictionary.class] ? bv : @{};
    NSString *ccN = [nut[@"cc"] length] ? nut[@"cc"] : @"(tự đoán theo tên)", *ncN = [nut[@"nc"] length] ? nut[@"nc"] : @"(tự đoán theo tên)";
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Script đã thêm"
        message:list.count ? [NSString stringWithFormat:@"Nút CC: %@\nNút NC: %@\n\nChạm 1 script để gắn cho nút CC / NC hoặc xoá", ccN, ncN]
                           : @"Chưa có script nào (hoặc respring để cập nhật danh sách)."
        preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) ws = self;
    for (NSString *name in list) {
        if (![name isKindOfClass:NSString.class]) continue;
        NSString *tag = [nut[@"cc"] isEqual:name] ? @"  · nút CC" : [nut[@"nc"] isEqual:name] ? @"  · nút NC" : @"";
        [a addAction:[UIAlertAction actionWithTitle:[name stringByAppendingString:tag] style:UIAlertActionStyleDefault handler:^(id _) {
            [ws _showProgress:@"Đang mở script"];
            MVReadScript(name, ^(NSString *src, NSString *bak) { [ws _hideProgressThen:^{
            UIAlertController *c = [UIAlertController alertControllerWithTitle:name message:nil preferredStyle:UIAlertControllerStyleActionSheet];
            void (^assign)(NSString *) = ^(NSString *val) {
                CFPreferencesSetAppValue(CFSTR("scriptAssign"), (__bridge CFStringRef)val, (__bridge CFStringRef)kMVPrefsDomain);
                CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
                [ws _showProgress:@"Đang lưu"];
                notify_post(kMVNotifyScriptAssign);
            };
            [c addAction:[UIAlertAction actionWithTitle:@"🏢  Dùng cho nút CC" style:UIAlertActionStyleDefault handler:^(id _) { assign([@"cc:" stringByAppendingString:name]); }]];
            [c addAction:[UIAlertAction actionWithTitle:@"🏠  Dùng cho nút NC" style:UIAlertActionStyleDefault handler:^(id _) { assign([@"nc:" stringByAppendingString:name]); }]];
            void (^save)(NSString *, NSString *) = ^(NSString *text, NSString *okMsg) {      // lấy lại bản trước
                [ws _showProgress:@"Đang lưu script"];
                MVSaveScript(name, text, ^(NSString *err) {
                    [ws _hideProgressThen:^{ if (okMsg || err) [ws _toast:@"Script" message:err ? [@"❌ " stringByAppendingString:err] : okMsg]; }];
                });
            };
            [c addAction:[UIAlertAction actionWithTitle:@"✨  Sửa bằng Claude…" style:UIAlertActionStyleDefault handler:^(id _) {
                [MVScriptAIEdit presentForScript:name source:src sample:UIPasteboard.generalPasteboard.string from:ws save:^(NSString *text) {
                    MVSaveScript(name, text, ^(NSString *err) {          // màn sửa vẫn đang mở: chỉ báo khi lỗi, trên cùng
                        if (!err || !ws) return;
                        UIViewController *top = ws;
                        while (top.presentedViewController) top = top.presentedViewController;
                        UIAlertController *e = [UIAlertController alertControllerWithTitle:@"Không lưu được" message:err preferredStyle:UIAlertControllerStyleAlert];
                        [e addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
                        [top presentViewController:e animated:YES completion:nil];
                    });
                }];
            }]];
            [c addAction:[UIAlertAction actionWithTitle:@"🔄  Thay bằng file khác…" style:UIAlertActionStyleDefault handler:^(id _) {
                typeof(self) me = ws; if (!me) return;
                me->_replaceScript = name;
                me->_pickingScript = YES;
                NSArray *types = @[[UTType typeWithFilenameExtension:@"js"] ?: UTTypeSourceCode, UTTypePlainText, UTTypeData];
                UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:YES];
                p.delegate = me;
                [me presentViewController:p animated:YES completion:nil];
            }]];
            [c addAction:[UIAlertAction actionWithTitle:@"📤  Xuất file (chia sẻ)…" style:UIAlertActionStyleDefault handler:^(id _) {
                if (src.length) [MVScriptAIEdit shareScript:name text:src from:ws];
                else [ws _toast:@"Script" message:@"Không đọc được script. Respring rồi thử lại."];
            }]];
            if (bak.length)
                [c addAction:[UIAlertAction actionWithTitle:@"↩  Lấy lại bản trước" style:UIAlertActionStyleDefault handler:^(id _) {
                    save(bak, [NSString stringWithFormat:@"↩ Đã lấy lại bản trước của %@ (bấm lần nữa là đổi lại bản vừa sửa).", name]);
                }]];
            [c addAction:[UIAlertAction actionWithTitle:@"🗑  Xoá script" style:UIAlertActionStyleDestructive handler:^(id _) {
                UIAlertController *d = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Xoá %@?", name]
                    message:@"Thư mục / nút đang dùng script này sẽ trở về dán tin gốc. Không hoàn tác được." preferredStyle:UIAlertControllerStyleAlert];
                [d addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
                [d addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
                    CFPreferencesSetAppValue(CFSTR("scriptDeleteName"), (__bridge CFStringRef)name, (__bridge CFStringRef)kMVPrefsDomain);
                    CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
                    [ws _showProgress:@"Đang xoá script"];
                    notify_post(kMVNotifyScriptDelete);
                }]];
                [ws presentViewController:d animated:YES completion:nil];
            }]];
            [c addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
            c.popoverPresentationController.sourceView = ws.view;
            [ws presentViewController:c animated:YES completion:nil];
            }]; });
        }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = self.view;
    a.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
    [self presentViewController:a animated:YES completion:nil];
}

// "Khôi phục từ file…"
- (void)restoreFromFile:(PSSpecifier *)spec {
    _pickingScript = NO;
    _replaceScript = nil;
    UTType *t = [UTType typeWithFilenameExtension:@"copyhtpn"] ?: UTTypeData;
    UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[t, UTTypeData] asCopy:YES];
    p.delegate = self;
    p.allowsMultipleSelection = NO;
    [self presentViewController:p animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    if (_pickingScript) {
        _pickingScript = NO;
        // File chọn ở app Cài đặt nằm trong hộp riêng của Cài đặt: SpringBoard không đọc được.
        // Đọc nội dung ngay tại đây rồi gửi kèm (SpringBoard lưu từ chữ, không cần mở file).
        NSString *text = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:nil];
        if (!text.length) {
            UIAlertController *e = [UIAlertController alertControllerWithTitle:@"Script" message:@"❌ Không đọc được file (cần file văn bản UTF-8)." preferredStyle:UIAlertControllerStyleAlert];
            [e addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
            [self presentViewController:e animated:YES completion:nil];
            return;
        }
        NSString *target = _replaceScript;
        _replaceScript = nil;
        if (target.length) {   // 🔄 thay nội dung: giữ tên, nút CC/NC, thư mục đang dùng; bản cũ thành "bản trước"
            __weak typeof(self) ws = self;
            UIAlertController *q = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Thay %@?", target]
                message:[NSString stringWithFormat:@"Nội dung %@ sẽ được thay bằng file %@.\n\nTên script, nút CC/NC và các thư mục đang dùng script này giữ nguyên. Bản cũ được giữ lại: vào script → ↩ Lấy lại bản trước nếu muốn quay về.", target, url.lastPathComponent]
                preferredStyle:UIAlertControllerStyleAlert];
            [q addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
            [q addAction:[UIAlertAction actionWithTitle:@"Thay" style:UIAlertActionStyleDefault handler:^(id _) {
                [ws _showProgress:@"Đang thay script"];
                MVSaveScript(target, text, ^(NSString *err) {
                    [ws _hideProgressThen:^{
                        [ws _toast:@"Script" message:err ? [@"❌ " stringByAppendingString:err]
                                                         : [NSString stringWithFormat:@"🔄 Đã thay %@ bằng nội dung của %@.", target, url.lastPathComponent]];
                    }];
                });
            }]];
            [self presentViewController:q animated:YES completion:nil];
            return;
        }
        CFPreferencesSetAppValue(CFSTR("scriptImportText"), (__bridge CFStringRef)text, (__bridge CFStringRef)kMVPrefsDomain);
        CFPreferencesSetAppValue(CFSTR("scriptImportName"), (__bridge CFStringRef)url.lastPathComponent, (__bridge CFStringRef)kMVPrefsDomain);
        CFPreferencesSetAppValue(CFSTR("scriptImportPath"), (__bridge CFStringRef)url.path, (__bridge CFStringRef)kMVPrefsDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
        [self _showProgress:@"Đang thêm script"];
        notify_post(kMVNotifyScriptImport);
        return;
    }
    // a shared folder (from "Sao lưu / gửi thư mục này") is added, nothing is replaced
    NSFileHandle *peek = [NSFileHandle fileHandleForReadingFromURL:url error:nil];
    NSData *head = [peek readDataOfLength:4096];
    [peek closeFile];
    BOOL folderOnly = head && [head rangeOfData:[@"kind" dataUsingEncoding:NSUTF8StringEncoding] options:0 range:NSMakeRange(0, head.length)].location != NSNotFound
                           && [head rangeOfData:[@"folder" dataUsingEncoding:NSUTF8StringEncoding] options:0 range:NSMakeRange(0, head.length)].location != NSNotFound;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:(folderOnly ? @"Nhập thư mục?" : @"Khôi phục bản sao lưu?")
        message:(folderOnly
            ? [NSString stringWithFormat:@"%@\n\nThư mục, tin và ảnh trong file được THÊM vào Yêu thích. Dữ liệu đang có giữ nguyên.", url.lastPathComponent]
            : [NSString stringWithFormat:@"%@\n\nLịch sử, thư mục, ảnh và cài đặt hiện tại sẽ được thay bằng nội dung trong file. Key kích hoạt của máy này giữ nguyên.", url.lastPathComponent])
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:(folderOnly ? @"Nhập" : @"Khôi phục") style:(folderOnly ? UIAlertActionStyleDefault : UIAlertActionStyleDestructive) handler:^(id _) {
        CFPreferencesSetAppValue(CFSTR("restorePath"), (__bridge CFStringRef)url.path, (__bridge CFStringRef)kMVPrefsDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
        [self _showProgress:@"Đang khôi phục"];
        notify_post(kMVNotifyRestore);
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)_backupFinished:(NSString *)name {
    if ([name isEqualToString:@kMVNotifyDebugExportDone]) {
        NSString *t = MVPrefValue(@"debugLogText") ?: @"(trống)";
        [self _hideProgressThen:^{
            NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"CopyHTPN-nhat-ky.txt"];
            [t writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
            UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];
            share.popoverPresentationController.sourceView = self.view;
            share.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
            [self presentViewController:share animated:YES completion:nil];
        }];
        return;
    }
    if ([name isEqualToString:@kMVNotifyCopyVaultListDone]) {
        [self _hideProgressThen:^{ [self _showCopyVaultPicker]; }];
        return;
    }
    if ([name isEqualToString:@kMVNotifyCopyVaultDone]) {
        CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
        NSString *r = MVPrefValue(@"copyVaultResult") ?: @"Xong.";
        [self _hideProgressThen:^{ [self _toast:@"CopyVault" message:r]; }];
        return;
    }
    if ([name isEqualToString:@kMVNotifyScriptImportDone]) {
        NSString *r = MVPrefValue(@"scriptImportResult") ?: @"Xong.";
        [self _hideProgressThen:^{
            [self _toast:@"Script" message:[r hasPrefix:@"✅"] && ![r hasPrefix:@"🗑"]
                ? [r stringByAppendingString:@"\n\nGiờ mở bảng CopyHTPN → nhấn giữ thư mục (VD: NGUYÊN CĂN) → Script khi dán → chọn script này."] : r];
        }];
        return;
    }
    if ([name isEqualToString:@kMVNotifyICloudDone]) {
        NSString *status = MVPrefValue(@"icloudStatus") ?: @"Xong.";
        [self _hideProgressThen:^{
            [self reloadSpecifiers];
            [self _toast:@"iCloud Drive" message:[status hasPrefix:@"✅"]
                ? [NSString stringWithFormat:@"Đã lưu lúc %@\nFile: iCloud Drive → CopyHTPN → CopyHTPN-tu-dong.copyhtpn", [status substringFromIndex:2]]
                : status];
        }];
        return;
    }
    if ([name isEqualToString:@kMVNotifyRestoreDone]) {
        NSString *result = MVPrefValue(@"restoreResult") ?: @"Xong.";
        [self _hideProgressThen:^{
            [self reloadSpecifiers];
            [self _toast:@"Khôi phục" message:result];
        }];
        return;
    }
    NSString *path = MVPrefValue(@"backupPath");
    NSString *err = MVPrefValue(@"backupError");
    [self _hideProgressThen:^{
        if (!path.length) { [self _toast:@"Không sao lưu được" message:err.length ? err : @"Thử lại sau."]; return; }
        NSURL *url = [NSURL fileURLWithPath:path];
        if (![[NSFileManager defaultManager] isReadableFileAtPath:path]) {
            [self _toast:@"Đã sao lưu" message:[NSString stringWithFormat:@"File nằm ở:\n%@\n(mở bằng Filza để gửi đi)", path]];
            return;
        }
        UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
        share.popoverPresentationController.sourceView = self.view;
        share.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
        [self presentViewController:share animated:YES completion:nil];
    }];
}

#pragma mark Author

- (id)authorName:(PSSpecifier *)spec { return @"Phạm Tư Huynh"; }

// Tap "Liên hệ": call, open Zalo, or copy the number
- (void)contactAuthor:(PSSpecifier *)spec {
    NSString *phone = @"0977003393";
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Phạm Tư Huynh" message:phone
                                                        preferredStyle:UIAlertControllerStyleActionSheet];
    [a addAction:[UIAlertAction actionWithTitle:@"Gọi điện" style:UIAlertActionStyleDefault handler:^(id _) {
        [[UIApplication sharedApplication] openURL:[NSURL URLWithString:[@"tel:" stringByAppendingString:phone]] options:@{} completionHandler:nil];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Nhắn Zalo" style:UIAlertActionStyleDefault handler:^(id _) {
        [[UIApplication sharedApplication] openURL:[NSURL URLWithString:[@"https://zalo.me/" stringByAppendingString:phone]] options:@{} completionHandler:nil];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Sao chép số" style:UIAlertActionStyleDefault handler:^(id _) {
        [UIPasteboard generalPasteboard].string = phone;
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = self.view;
    a.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMaxY(self.view.bounds) - 40, 1, 1);
    [self presentViewController:a animated:YES completion:nil];
}

// PSButtonCell action from Root.plist
- (void)clearHistory:(PSSpecifier *)spec {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Xoá lịch sử?"
        message:@"Mục đã ghim và nội dung trong thư mục sẽ được giữ lại."
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
        notify_post(kMVNotifyClear);
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

@end

static void MVBackupFinished(CFNotificationCenterRef c, void *observer, CFStringRef name, const void *o, CFDictionaryRef i) {
    MVRootListController *ctl = (__bridge MVRootListController *)observer;
    NSString *n = [(__bridge NSString *)name copy];
    dispatch_async(dispatch_get_main_queue(), ^{ [ctl _backupFinished:n]; });
}

@implementation MVPageListController
- (NSString *)pageID { return [self.specifier propertyForKey:@"pageLink"] ?: @"root"; }
@end

// Sắp xếp nút trên bàn phím: kéo để đổi thứ tự, bật/tắt từng nút (1–24 nút; 5 nút mỗi hàng)
@interface MVKeyOrderController : PSViewController <UITableViewDataSource, UITableViewDelegate>
@end
@implementation MVKeyOrderController {
    UITableView *_tv;
    NSMutableArray<NSString *> *_on, *_off;
}
+ (NSArray *)_all { return MVKeyBarAllButtons(); }
+ (NSArray *)_def { return MVKeyBarDefaultOrder(); }
+ (NSString *)_key { return @"keyBarOrder"; }
+ (NSUInteger)_min { return 1; }
+ (NSUInteger)_max { return 24; }
+ (NSString *)_title { return @"Sắp xếp nút"; }
+ (NSString *)_footer:(NSUInteger)n { return [NSString stringWithFormat:@"Kéo ≡ để đổi thứ tự, chạm ⊖ để ẩn. %lu nút → %lu nút mỗi hàng (theo Số hàng thanh nút). Tối đa 24 nút.", (unsigned long)n, (unsigned long)MVKBPerRow(n)]; }
- (void)loadView {
    _tv = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    _tv.dataSource = self; _tv.delegate = self;
    _tv.editing = YES;
    _tv.allowsSelectionDuringEditing = YES;
    self.view = _tv;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = [self.class _title];
    NSArray *ord = MVPrefValue([self.class _key]);
    if (![ord isKindOfClass:NSArray.class] || !ord.count) ord = [self.class _def];
    _on = [ord mutableCopy];
    _off = [NSMutableArray array];
    for (NSArray *d in [self.class _all]) if (![_on containsObject:d[2]]) [_off addObject:d[2]];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Mặc định" style:UIBarButtonItemStylePlain target:self action:@selector(_reset)];
}
- (void)_reset {
    _on = [[self.class _def] mutableCopy];
    _off = [NSMutableArray array];
    for (NSArray *d in [self.class _all]) if (![_on containsObject:d[2]]) [_off addObject:d[2]];
    [self _save];
}
- (void)_save {
    CFPreferencesSetAppValue((__bridge CFStringRef)[self.class _key], (__bridge CFArrayRef)_on, (__bridge CFStringRef)kMVPrefsDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
    notify_post(kMVNotifyPrefs);
    [_tv reloadData];
}
static NSArray *MVKBDefIn(NSArray *all, NSString *x) { for (NSArray *d in all) if ([d[2] isEqualToString:x]) return d; return @[x, @"questionmark", x]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return s == 0 ? _on.count : _off.count; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    return s == 0 ? [NSString stringWithFormat:@"Đang hiện · %lu nút", (unsigned long)_on.count] : @"Nút khác (chạm + để thêm)";
}
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 1) return nil;
    return [self.class _footer:_on.count];
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"k"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"k"];
    NSString *x = (ip.section == 0 ? _on : _off)[ip.row];
    NSArray *d = MVKBDefIn([self.class _all], x);
    c.textLabel.text = ip.section == 0 ? [NSString stringWithFormat:@"%ld.  %@", (long)ip.row + 1, d[0]] : d[0];
    c.imageView.image = [UIImage systemImageNamed:d[1]];
    c.imageView.tintColor = ip.section == 0 ? UIColor.systemGreenColor : UIColor.secondaryLabelColor;
    return c;
}
- (UITableViewCellEditingStyle)tableView:(UITableView *)tv editingStyleForRowAtIndexPath:(NSIndexPath *)ip {
    return ip.section == 0 ? (_on.count > [self.class _min] ? UITableViewCellEditingStyleDelete : UITableViewCellEditingStyleNone)
                           : (_on.count < [self.class _max] ? UITableViewCellEditingStyleInsert : UITableViewCellEditingStyleNone);
}
- (NSString *)tableView:(UITableView *)tv titleForDeleteConfirmationButtonForRowAtIndexPath:(NSIndexPath *)ip { return @"Ẩn"; }
- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
    if (st == UITableViewCellEditingStyleDelete && ip.section == 0 && _on.count > [self.class _min]) { [_off insertObject:_on[ip.row] atIndex:0]; [_on removeObjectAtIndex:ip.row]; }
    else if (st == UITableViewCellEditingStyleInsert && ip.section == 1 && _on.count < [self.class _max]) { [_on addObject:_off[ip.row]]; [_off removeObjectAtIndex:ip.row]; }
    [self _save];
}
- (BOOL)tableView:(UITableView *)tv canMoveRowAtIndexPath:(NSIndexPath *)ip { return ip.section == 0; }
- (NSIndexPath *)tableView:(UITableView *)tv targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)from toProposedIndexPath:(NSIndexPath *)to {
    if (to.section != 0) return [NSIndexPath indexPathForRow:_on.count - 1 inSection:0];
    return to;
}
- (void)tableView:(UITableView *)tv moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    NSString *x = _on[from.row];
    [_on removeObjectAtIndex:from.row];
    [_on insertObject:x atIndex:to.row];
    dispatch_async(dispatch_get_main_queue(), ^{ [self _save]; });
}
- (BOOL)tableView:(UITableView *)tv shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)ip { return YES; }
@end

// Icon chân bàn phím: cùng cách chọn / sắp xếp, 2–10 icon
@interface MVDockOrderController : MVKeyOrderController
@end
@implementation MVDockOrderController
+ (NSArray *)_all { return MVDockAllButtons(); }
+ (NSArray *)_def { return MVDockDefaultOrder(); }
+ (NSString *)_key { return @"dockIcons"; }
+ (NSUInteger)_min { return 2; }
+ (NSUInteger)_max { return 14; }
+ (NSString *)_title { return @"Icon chân bàn phím"; }
+ (NSString *)_footer:(NSUInteger)n { return [NSString stringWithFormat:@"Đang hiện %lu icon (2–14), chia đều giữa nút 😊 và nút CopyHTPN (hoặc cả chân bàn phím nếu bật Trải hết). Nên chọn tối đa 7 icon / hàng. Kéo ≡ để đổi thứ tự, chạm ⊖ để bỏ, ＋ để thêm.", (unsigned long)n]; }
@end

@interface MVSnippetsController : PSViewController <UITableViewDataSource, UITableViewDelegate>
@end
@implementation MVSnippetsController {
    UITableView *_tv;
    NSMutableArray<NSString *> *_list;
}
- (UITableView *)tableView { return _tv; }
- (void)loadView {
    _tv = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStyleInsetGrouped];
    _tv.dataSource = self; _tv.delegate = self;
    self.view = _tv;
    _list = [NSMutableArray array];
    id raw = MVPrefValue([self _skey]);
    if (![raw isKindOfClass:NSString.class] || ![raw length]) raw = [[self _skey] isEqualToString:@"keyBarSnippets"] ? MVKeyBarDefaultSnippets() : @"";
        for (NSString *x in [raw componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"|\n"]]) {   // câu mẫu cách nhau | (bản cũ lưu xuống dòng)
            NSString *t = [x stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if (t.length) [_list addObject:t];
        }
}
- (void)setEditing:(BOOL)e animated:(BOOL)a { [super setEditing:e animated:a]; [_tv setEditing:e animated:a]; }
- (void)_styleCell:(UITableViewCell *)c {}
- (NSString *)_skey {                                               // Mẫu / Mẫu 2–4: khoá trong Root.plist "snippetKey"
    NSString *k = [self.specifier propertyForKey:@"snippetKey"];
    return [k isKindOfClass:NSString.class] && k.length ? k : @"keyBarSnippets";
}
- (void)_save {
    CFPreferencesSetAppValue((__bridge CFStringRef)[self _skey], (__bridge CFStringRef)[_list componentsJoinedByString:@" | "], (__bridge CFStringRef)kMVPrefsDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
    notify_post(kMVNotifyPrefs);
    [_tv reloadData];
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = [NSString stringWithFormat:@"Câu mẫu %@", [[self _skey] substringFromIndex:14]];
    self.navigationItem.rightBarButtonItems = @[
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(_add)],
        self.editButtonItem];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 1; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return _list.count; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s { return [NSString stringWithFormat:@"%lu câu · nút Mẫu %@ trên bàn phím", (unsigned long)_list.count, [[self _skey] substringFromIndex:14]]; }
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

// Mẫu bài cho nút AI (dùng chung bảng sửa với cài đặt trong bảng CopyHTPN)
@interface MVAITemplatesController : PSViewController
@end
@implementation MVAITemplatesController {
    MVAITemplateEditor *_ed;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Mẫu bài AI";
    _ed = [MVAITemplateEditor new];
    _ed.templates = MVPrefValue(@"aiTemplates");
    _ed.onSave = ^(NSArray *arr) {
        CFPreferencesSetAppValue(CFSTR("aiTemplates"), (__bridge CFArrayRef)arr, (__bridge CFStringRef)kMVPrefsDomain);
        CFPreferencesAppSynchronize((__bridge CFStringRef)kMVPrefsDomain);
        notify_post(kMVNotifyPrefs);
    };
    [self addChildViewController:_ed];
    _ed.view.frame = self.view.bounds;
    _ed.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:_ed.view];
    [_ed didMoveToParentViewController:self];
    self.navigationItem.rightBarButtonItems = _ed.navigationItem.rightBarButtonItems;
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; self.navigationItem.rightBarButtonItems = _ed.navigationItem.rightBarButtonItems; }
@end
