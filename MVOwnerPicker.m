#import "MVOwnerPicker.h"
#import "MVStore.h"
#import "MVTextPrompt.h"

@interface MVOwnerPicker () <UISearchBarDelegate>
@end

// Sections
enum { kSecOwners = 0, kSecFound, kSecActions, kSecCount };

@implementation MVOwnerPicker {
    MVItem *_item;
    NSArray<MVOwner *> *_owners;       // after the search filter
    NSArray<NSString *> *_found;       // numbers in the text / note not saved as an owner yet
    NSArray<NSString *> *_actions;     // ids of the rows in kSecActions
    UISearchBar *_search;
}

- (instancetype)initWithItem:(MVItem *)item {
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) _item = item;
    return self;
}

#pragma mark - Calling

+ (void)call:(MVOwner *)owner {
    if (!owner.phone.length) return;
    [[UIApplication sharedApplication] openURL:[NSURL URLWithString:[@"tel:" stringByAppendingString:owner.phone]] options:@{} completionHandler:nil];
}

+ (void)zalo:(MVOwner *)owner {
    if (!owner.phone.length) return;
    [[UIApplication sharedApplication] openURL:[NSURL URLWithString:[@"https://zalo.me/" stringByAppendingString:owner.phone]] options:@{} completionHandler:nil];
}

#pragma mark - Life cycle

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.title = @"Đầu chủ của tin";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                                                           target:self action:@selector(_close)];
    // Inside an app the search bar gets the real keyboard; in SpringBoard it would not, so it is left out there.
    if ([MVStore shared].isClient) {
        _search = [UISearchBar new];
        _search.searchBarStyle = UISearchBarStyleMinimal;
        _search.placeholder = @"Tìm tên hoặc số đầu chủ";
        _search.delegate = self;
        [_search sizeToFit];
        self.tableView.tableHeaderView = _search;
    }
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_reload)
                                                 name:MVStoreDidChangeNotification object:nil];
    [self _reload];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)_close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)searchBar:(UISearchBar *)sb textDidChange:(NSString *)text { [self _reload]; }
- (void)searchBarSearchButtonClicked:(UISearchBar *)sb { [sb resignFirstResponder]; }

static NSString *MVFold(NSString *s) {
    if (!s.length) return @"";
    s = [s stringByReplacingOccurrencesOfString:@"đ" withString:@"d"];
    s = [s stringByReplacingOccurrencesOfString:@"Đ" withString:@"d"];
    return [s stringByFoldingWithOptions:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch locale:nil];
}

- (void)_reload {
    MVStore *store = [MVStore shared];
    // the item may have been re-made from a newer snapshot: follow it by uid
    MVItem *fresh = [store itemWithUID:_item.uid];
    if (fresh) _item = fresh;

    NSString *q = MVFold([_search.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]);
    NSString *qDigits = [MVStore phoneDigits:_search.text];
    NSMutableArray *owners = [NSMutableArray array];
    MVOwner *current = [store ownerForItem:_item fromFolder:NULL];
    if (current) [owners addObject:current];   // the one in use always first
    for (MVOwner *o in store.owners) {
        if ([o isEqual:current]) continue;
        if (q.length && ![MVFold(o.name) containsString:q] && !(qDigits.length && [o.phone containsString:qDigits])) continue;
        [owners addObject:o];
    }
    _owners = owners;

    NSMutableArray *found = [NSMutableArray array];
    if (_item.type != MVItemTypeImage || _item.note.length) {
        NSMutableArray *phones = [[MVStore phoneNumbersInText:_item.text] mutableCopy];
        for (NSString *p in [MVStore phoneNumbersInText:_item.note]) if (![phones containsObject:p]) [phones addObject:p];
        for (NSString *p in phones) {
            if ([store.ownPhones containsObject:p] || [store ownerWithPhone:p]) continue;
            [found addObject:p];
        }
    }
    _found = found;

    NSMutableArray *actions = [NSMutableArray arrayWithObject:@"add"];
    if ([store folderWithID:_item.folderID]) [actions addObject:@"default"];
    if (_item.ownerID.length) [actions addObject:@"remove"];
    _actions = actions;
    [self.tableView reloadData];
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return kSecCount; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    if (s == kSecOwners) return MAX(_owners.count, 1);
    if (s == kSecFound) return _found.count;
    return _actions.count;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (s == kSecOwners) {
        NSString *t = _item.title.length ? _item.title : [[_item.text ?: @"" componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] firstObject];
        if (t.length > 60) t = [[t substringToIndex:60] stringByAppendingString:@"…"];
        return t.length ? t : @"Danh bạ đầu chủ";
    }
    if (s == kSecFound) return _found.count ? @"Số tìm thấy trong tin" : nil;
    return nil;
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    MVStore *store = [MVStore shared];
    if (s == kSecOwners) {
        MVFolder *from = nil;
        MVOwner *o = [store ownerForItem:_item fromFolder:&from];
        if (o && from) return [NSString stringWithFormat:@"Tin này đang theo đầu chủ mặc định của thư mục \"%@\". Chạm người khác để gán riêng cho tin.", from.name];
        if (!store.owners.count) return @"Chưa có đầu chủ nào. Bấm \"Thêm đầu chủ mới\" hoặc chạm một số tìm thấy trong tin.";
        return @"Chạm để gán cho tin. Vuốt sang trái để sửa hoặc xoá. Nút 📞 để gọi ngay.";
    }
    if (s == kSecFound && _found.count) return @"Chạm một số để lưu thành đầu chủ và gán cho tin này.";
    if (s == kSecActions && [_actions containsObject:@"default"])
        return @"Mặc định cho thư mục: mọi tin trong thư mục chưa gán riêng sẽ theo đầu chủ này. Thông tin đầu chủ không bao giờ bị dán kèm tin.";
    return nil;
}

static UIImage *MVAvatar(NSString *name, BOOL on) {
    NSString *word = [[[name ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]
                       componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet] lastObject];
    NSString *letter = word.length ? [[word substringToIndex:1] uppercaseString] : @"#";
    static NSArray *palette;
    if (!palette) palette = @[UIColor.systemBlueColor, UIColor.systemPurpleColor, UIColor.systemOrangeColor,
                              UIColor.systemTealColor, UIColor.systemPinkColor, UIColor.systemIndigoColor];
    UIColor *bg = on ? UIColor.systemGreenColor : palette[(NSUInteger)labs((long)name.hash) % palette.count];
    CGFloat side = 34;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side)];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [bg setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(0, 0, side, side)] fill];
        NSDictionary *a = @{ NSFontAttributeName: [UIFont systemFontOfSize:16 weight:UIFontWeightBold],
                             NSForegroundColorAttributeName: UIColor.whiteColor };
        CGSize sz = [letter sizeWithAttributes:a];
        [letter drawAtPoint:CGPointMake((side - sz.width) / 2, (side - sz.height) / 2) withAttributes:a];
    }];
}

- (UIButton *)_callButtonForRow:(NSInteger)row {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = CGRectMake(0, 0, 44, 36);
    [b setImage:[UIImage systemImageNamed:@"phone.fill"] forState:UIControlStateNormal];
    b.tintColor = UIColor.whiteColor;
    b.backgroundColor = UIColor.systemGreenColor;
    b.layer.cornerRadius = 9;
    b.tag = row;
    [b addTarget:self action:@selector(_callTapped:) forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)_callTapped:(UIButton *)b {
    if (b.tag >= 0 && (NSUInteger)b.tag < _owners.count) [MVOwnerPicker call:_owners[b.tag]];
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    MVStore *store = [MVStore shared];
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    if (ip.section == kSecOwners) {
        if (!_owners.count) {
            c.textLabel.text = _search.text.length ? @"Không tìm thấy đầu chủ" : @"Danh bạ đầu chủ đang trống";
            c.textLabel.textColor = UIColor.secondaryLabelColor;
            c.selectionStyle = UITableViewCellSelectionStyleNone;
            return c;
        }
        MVOwner *o = _owners[ip.row];
        MVFolder *from = nil;
        BOOL on = [[store ownerForItem:_item fromFolder:&from] isEqual:o];
        c.imageView.image = MVAvatar(o.name, on);
        c.textLabel.text = o.name.length ? o.name : o.prettyPhone;
        c.textLabel.font = [UIFont systemFontOfSize:17 weight:on ? UIFontWeightBold : UIFontWeightSemibold];
        NSUInteger n = [store countItemsOfOwner:o];
        NSString *state = on ? (from ? @"✓ Theo thư mục · " : @"✓ Đang gán · ") : @"";
        c.detailTextLabel.text = [NSString stringWithFormat:@"%@%@ · %lu tin", state, o.phone.length ? o.prettyPhone : @"chưa có số", (unsigned long)n];
        if (on) {
            c.detailTextLabel.textColor = UIColor.systemGreenColor;
            c.backgroundColor = [UIColor.systemGreenColor colorWithAlphaComponent:0.18];
        }
        if (o.phone.length) c.accessoryView = [self _callButtonForRow:ip.row];
        return c;
    }
    if (ip.section == kSecFound) {
        NSString *p = _found[ip.row];
        MVOwner *tmp = [MVOwner new]; tmp.phone = p;
        c.imageView.image = [UIImage systemImageNamed:@"number.circle"];
        c.textLabel.text = tmp.prettyPhone;
        c.detailTextLabel.text = @"Lưu thành đầu chủ & gán cho tin";
        c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return c;
    }
    NSString *a = _actions[ip.row];
    if ([a isEqualToString:@"add"]) {
        c.imageView.image = [UIImage systemImageNamed:@"person.crop.circle.badge.plus"];
        c.textLabel.text = @"Thêm đầu chủ mới";
        c.textLabel.textColor = UIColor.systemBlueColor;
    } else if ([a isEqualToString:@"default"]) {
        MVFolder *f = [store folderWithID:_item.folderID];
        MVOwner *cur = [store ownerForItem:_item fromFolder:NULL];
        c.imageView.image = [UIImage systemImageNamed:@"folder.badge.person.crop"];
        c.textLabel.text = [NSString stringWithFormat:@"Mặc định cho thư mục \"%@\"", f.name];
        c.textLabel.numberOfLines = 2;
        MVOwner *def = [store ownerWithID:f.ownerID];
        c.detailTextLabel.text = def ? [NSString stringWithFormat:@"Đang là: %@", def.name] : @"Chưa có";
        UISwitch *sw = [UISwitch new];
        sw.on = cur && [f.ownerID isEqualToString:cur.uid];
        sw.enabled = cur != nil;
        sw.onTintColor = UIColor.systemGreenColor;
        [sw addTarget:self action:@selector(_defaultChanged:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if ([a isEqualToString:@"remove"]) {
        MVFolder *f = [store folderWithID:_item.folderID];
        MVOwner *def = [store ownerWithID:f.ownerID];
        c.imageView.image = [UIImage systemImageNamed:@"person.crop.circle.badge.xmark"];
        c.imageView.tintColor = UIColor.systemRedColor;
        c.textLabel.text = @"Bỏ gán đầu chủ";
        c.textLabel.textColor = UIColor.systemRedColor;
        if (def) c.detailTextLabel.text = [NSString stringWithFormat:@"Tin sẽ theo mặc định thư mục: %@", def.name];
    }
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    MVStore *store = [MVStore shared];
    if (ip.section == kSecOwners) {
        if (!_owners.count) return;
        [store setOwner:_owners[ip.row] forItem:_item];
        [[UIImpactFeedbackGenerator new] impactOccurred];
        return;
    }
    if (ip.section == kSecFound) {
        NSString *p = _found[ip.row];
        MVOwner *tmp = [MVOwner new]; tmp.phone = p;
        [self _askOwnerTitle:@"Lưu đầu chủ" name:@"" phone:tmp.prettyPhone done:^(NSString *name, NSString *phone) {
            MVOwner *o = [store addOwnerNamed:name phone:phone];
            [store setOwner:o forItem:self->_item];
        }];
        return;
    }
    NSString *a = _actions[ip.row];
    if ([a isEqualToString:@"add"]) {
        [self _askOwnerTitle:@"Thêm đầu chủ mới" name:@"" phone:@"" done:^(NSString *name, NSString *phone) {
            MVOwner *o = [store addOwnerNamed:name phone:phone];
            [store setOwner:o forItem:self->_item];
        }];
    } else if ([a isEqualToString:@"remove"]) {
        [store setOwner:nil forItem:_item];
    }
}

- (void)_defaultChanged:(UISwitch *)sw {
    MVStore *store = [MVStore shared];
    MVFolder *f = [store folderWithID:_item.folderID];
    if (!f) return;
    MVOwner *cur = [store ownerForItem:_item fromFolder:NULL];
    [store setDefaultOwner:(sw.on ? cur : nil) forFolder:f];
}

#pragma mark - Edit / delete (swipe)

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section != kSecOwners || !_owners.count) return nil;
    MVOwner *o = _owners[ip.row];
    __weak typeof(self) ws = self;
    UIContextualAction *edit = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Sửa"
        handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            [ws _askOwnerTitle:@"Sửa đầu chủ" name:o.name phone:o.prettyPhone done:^(NSString *name, NSString *phone) {
                [[MVStore shared] updateOwner:o name:name phone:phone];
            }];
            done(YES);
        }];
    edit.backgroundColor = UIColor.systemBlueColor;
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Xoá"
        handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            [ws _confirmDelete:o];
            done(NO);
        }];
    return [UISwipeActionsConfiguration configurationWithActions:@[del, edit]];
}

- (void)_confirmDelete:(MVOwner *)o {
    NSUInteger n = [[MVStore shared] countItemsOfOwner:o];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Xoá đầu chủ \"%@\"?", o.name]
        message:(n ? [NSString stringWithFormat:@"%lu tin đang theo người này sẽ thành chưa gán. Nội dung tin không bị xoá.", (unsigned long)n] : nil)
        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
        [[MVStore shared] deleteOwner:o];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

#pragma mark - Name + phone prompt

// In an app: a normal alert (real keyboard). In SpringBoard: the system prompt, like the rest of the panel.
- (void)_askOwnerTitle:(NSString *)title name:(NSString *)name phone:(NSString *)phone
                  done:(void (^)(NSString *name, NSString *phone))done {
    void (^finish)(NSArray<NSString *> *) = ^(NSArray<NSString *> *v) {
        if (v.count < 2) return;
        NSString *n = [v[0] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        NSString *p = v[1];
        if (!n.length && ![MVStore phoneDigits:p].length) return;
        done(n, p);
    };
    NSString *msg = @"Tên gợi nhớ và số điện thoại. Chỉ bạn thấy, không bị dán ra ngoài.";
    if ([MVStore shared].isClient) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
        [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = @"Tên, VD: A. Tuấn Văn Quán";
            tf.text = name;
            tf.autocapitalizationType = UITextAutocapitalizationTypeWords;
            tf.clearButtonMode = UITextFieldViewModeWhileEditing;
        }];
        [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.placeholder = @"Số điện thoại";
            tf.text = phone;
            tf.keyboardType = UIKeyboardTypePhonePad;
            tf.clearButtonMode = UITextFieldViewModeWhileEditing;
        }];
        [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(id _) {
            finish(@[a.textFields[0].text ?: @"", a.textFields[1].text ?: @""]);
        }]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    [MVTextPrompt showWithTitle:title message:msg fields:@[@"Tên, VD: A. Tuấn Văn Quán", @"Số điện thoại"]
                         values:@[name ?: @"", phone ?: @""] secure:NO okButton:@"Lưu"
                     hideWindow:self.view.window completion:^(NSInteger button, NSArray<NSString *> *texts) {
        if (button == 0) finish(texts);
    }];
}

@end
