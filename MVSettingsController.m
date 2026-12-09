#import "MVSettingsController.h"
#import "MVStore.h"
#import "MVShared.h"
#import "MVTextPrompt.h"

// Keys never handed to apps
static NSSet<NSString *> *MVPrivateKeys(void) { return [NSSet setWithArray:@[@"licenseKey"]]; }

@interface MVSettingsSection : NSObject
@property (nonatomic, copy) NSString *header;
@property (nonatomic, copy) NSString *footer;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *rows;
@end
@implementation MVSettingsSection
@end

@implementation MVSettingsController {
    NSArray<MVSettingsSection *> *_sections;
    NSMutableDictionary *_values;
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
    for (NSDictionary *it in spec) {
        if (![it isKindOfClass:NSDictionary.class]) continue;
        NSString *cell = it[@"cell"];
        if ([cell isEqualToString:@"PSGroupCell"]) {
            cur = [MVSettingsSection new];
            cur.header = it[@"label"];
            cur.footer = it[@"footerText"];
            cur.rows = [NSMutableArray array];
            [sections addObject:cur];
            continue;
        }
        BOOL usable = [cell isEqualToString:@"PSSwitchCell"] || [cell isEqualToString:@"PSSliderCell"]
                   || [cell isEqualToString:@"PSSegmentCell"] || [cell isEqualToString:@"PSLinkListCell"]
                   || [cell isEqualToString:@"PSEditTextCell"] || [cell isEqualToString:@"PSSecureEditTextCell"]
                   || [cell isEqualToString:@"PSStaticTextCell"];
        if (!usable) continue;   // buttons and read-only rows (kích hoạt, sao lưu…) need the Settings app
        if (![cell isEqualToString:@"PSStaticTextCell"] && ![it[@"key"] length]) continue;
        if ([MVPrivateKeys() containsObject:it[@"key"]]) continue;
        if (!cur) {
            cur = [MVSettingsSection new];
            cur.rows = [NSMutableArray array];
            [sections addObject:cur];
        }
        [cur.rows addObject:it];
    }
    [sections filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(MVSettingsSection *s, id b) { 
        for (NSDictionary *r in s.rows) if ([r[@"key"] length]) return YES;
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
}

#pragma mark View

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Cài đặt";
    self.tableView.backgroundColor = MVColorCard;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    UILabel *note = [UILabel new];
    note.numberOfLines = 0;
    note.font = [UIFont systemFontOfSize:12];
    note.textColor = UIColor.secondaryLabelColor;
    note.textAlignment = NSTextAlignmentCenter;
    note.text = @"Kích hoạt, sao lưu / khôi phục, nhập CopyVault, màu riêng và nhật ký lỗi vẫn ở Cài đặt → CopyHTPN.\nMột số thay đổi về giao diện bảng hiện đầy đủ khi mở lại bảng.";
    CGSize sz = [note sizeThatFits:CGSizeMake(UIScreen.mainScreen.bounds.size.width - 40, 200)];
    note.frame = CGRectMake(0, 0, sz.width, sz.height + 24);
    self.tableView.tableFooterView = note;
    [self _load];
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
            if (number) tf.keyboardType = UIKeyboardTypeNumberPad;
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

@end
