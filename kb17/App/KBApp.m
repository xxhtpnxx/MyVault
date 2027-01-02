// App đi kèm bàn phím CopyHTPN: Thư mục · Lịch sử · Mẫu câu · Gõ tắt · Cài đặt
#import <UIKit/UIKit.h>
#import <PhotosUI/PhotosUI.h>
#import "KBStore.h"
#import "kbvn.h"

static NSString *const KBReloadNote = @"KBReload";

static UIColor *KBGreen(void) { return [UIColor colorWithRed:0.18 green:0.62 blue:0.37 alpha:1]; }

static void KBAlert(UIViewController *vc, NSString *title, NSString *msg) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:msg preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [vc presentViewController:a animated:YES completion:nil];
}

static void KBAsk(UIViewController *vc, NSString *title, NSString *value, NSString *placeholder, void (^done)(NSString *)) {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.text = value; tf.placeholder = placeholder; tf.clearButtonMode = UITextFieldViewModeWhileEditing; }];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(id _) {
        NSString *t = [a.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (t.length) done(t);
    }]];
    [vc presentViewController:a animated:YES completion:nil];
}

#pragma mark - Soạn tin (chữ + ảnh)

@interface KBEditVC : UIViewController <PHPickerViewControllerDelegate>
@property (nonatomic, strong) KBItem *item;            // nil = tin mới
@property (nonatomic, copy) NSString *folder;
@end

@implementation KBEditVC {
    UITextView *_tv;
    UIScrollView *_strip;
    NSMutableArray *_imgs;          // NSString (ảnh đã lưu) hoặc UIImage (ảnh mới)
    NSMutableArray<NSString *> *_removed;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.title = self.item ? @"Sửa tin" : @"Tin mới";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(_save)];
    _imgs = [NSMutableArray arrayWithArray:self.item.images ?: @[]];
    _removed = [NSMutableArray array];
    _tv = [[UITextView alloc] init];
    _tv.font = [UIFont systemFontOfSize:16];
    _tv.text = self.item.text;
    _tv.layer.cornerRadius = 10;
    _tv.textContainerInset = UIEdgeInsetsMake(10, 8, 10, 8);
    _tv.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_tv];
    _strip = [[UIScrollView alloc] init];
    _strip.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_strip];
    UIButton *add = [UIButton buttonWithType:UIButtonTypeSystem];
    [add setTitle:@"＋ Thêm ảnh" forState:UIControlStateNormal];
    add.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    [add addTarget:self action:@selector(_pick) forControlEvents:UIControlEventTouchUpInside];
    add.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:add];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_tv.topAnchor constraintEqualToAnchor:g.topAnchor constant:12], [_tv.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:14],
        [_tv.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-14], [_tv.heightAnchor constraintEqualToAnchor:g.heightAnchor multiplier:0.45],
        [add.topAnchor constraintEqualToAnchor:_tv.bottomAnchor constant:10], [add.leadingAnchor constraintEqualToAnchor:_tv.leadingAnchor],
        [_strip.topAnchor constraintEqualToAnchor:add.bottomAnchor constant:6], [_strip.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
        [_strip.trailingAnchor constraintEqualToAnchor:g.trailingAnchor], [_strip.heightAnchor constraintEqualToConstant:96],
    ]];
    [self _renderStrip];
}
- (void)_renderStrip {
    for (UIView *v in _strip.subviews.copy) [v removeFromSuperview];
    CGFloat x = 14;
    for (NSUInteger i = 0; i < _imgs.count; i++) {
        id o = _imgs[i];
        UIImage *im = [o isKindOfClass:UIImage.class] ? o : [[KBStore shared] thumbNamed:o];
        UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
        [b setImage:im forState:UIControlStateNormal];
        b.imageView.contentMode = UIViewContentModeScaleAspectFill;
        b.clipsToBounds = YES; b.layer.cornerRadius = 8;
        b.frame = CGRectMake(x, 4, 88, 88);
        b.tag = (NSInteger)i;
        [b addTarget:self action:@selector(_imgTap:) forControlEvents:UIControlEventTouchUpInside];
        UILabel *xl = [[UILabel alloc] initWithFrame:CGRectMake(66, 2, 20, 20)];
        xl.text = @"✕"; xl.textAlignment = NSTextAlignmentCenter; xl.font = [UIFont boldSystemFontOfSize:12];
        xl.textColor = UIColor.whiteColor; xl.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
        xl.layer.cornerRadius = 10; xl.clipsToBounds = YES;
        [b addSubview:xl];
        [_strip addSubview:b];
        x += 96;
    }
    _strip.contentSize = CGSizeMake(x + 8, 96);
}
- (void)_imgTap:(UIButton *)b {
    id o = _imgs[b.tag];
    if ([o isKindOfClass:NSString.class]) [_removed addObject:o];
    [_imgs removeObjectAtIndex:b.tag];
    [self _renderStrip];
}
- (void)_pick {
    PHPickerConfiguration *c = [[PHPickerConfiguration alloc] init];
    c.filter = PHPickerFilter.imagesFilter;
    c.selectionLimit = 10;
    PHPickerViewController *p = [[PHPickerViewController alloc] initWithConfiguration:c];
    p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
}
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    for (PHPickerResult *r in results) {
        if (![r.itemProvider canLoadObjectOfClass:UIImage.class]) continue;
        [r.itemProvider loadObjectOfClass:UIImage.class completionHandler:^(id obj, NSError *e) {
            if (![obj isKindOfClass:UIImage.class]) return;
            dispatch_async(dispatch_get_main_queue(), ^{ [self->_imgs addObject:obj]; [self _renderStrip]; });
        }];
    }
}
- (void)_save {
    KBStore *st = [KBStore shared];
    NSString *t = _tv.text ?: @"";
    NSMutableArray *newImgs = [NSMutableArray array];
    for (id o in _imgs) if ([o isKindOfClass:UIImage.class]) [newImgs addObject:o];
    if (!t.length && !_imgs.count) { [self.navigationController popViewControllerAnimated:YES]; return; }
    if (self.item) [st updateItem:self.item text:t addImages:newImgs removeImages:_removed];
    else [st addText:t images:newImgs folder:self.folder];
    [[NSNotificationCenter defaultCenter] postNotificationName:KBReloadNote object:nil];
    [self.navigationController popViewControllerAnimated:YES];
}
@end

#pragma mark - Danh sách tin (Lịch sử / 1 thư mục)

@interface KBItemsVC : UITableViewController
@property (nonatomic, copy) NSString *folder;     // nil = Lịch sử
@property (nonatomic) BOOL isHistory;
@end

@implementation KBItemsVC {
    NSArray<KBItem *> *_rows;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.rowHeight = 64;
    NSMutableArray *items = [NSMutableArray arrayWithObject:[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(_add)]];
    if (self.isHistory) {
        [items addObject:[[UIBarButtonItem alloc] initWithTitle:@"Dán" style:UIBarButtonItemStylePlain target:self action:@selector(_pasteFromClipboard)]];
        self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Xoá hết" style:UIBarButtonItemStylePlain target:self action:@selector(_clear)];
    }
    self.navigationItem.rightBarButtonItems = items;
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_reload) name:KBReloadNote object:nil];
}
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self _reload]; }
- (void)_reload {
    KBStore *st = [KBStore shared];
    _rows = self.isHistory ? [st history] : [st itemsInFolder:self.folder];
    [self.tableView reloadData];
    if (!_rows.count) {
        UILabel *l = [[UILabel alloc] init];
        l.text = self.isHistory ? @"Chưa có tin.\nChép chữ / ảnh rồi mở bàn phím CopyHTPN,\nhoặc bấm \"Dán\" ở trên." : @"Thư mục trống.\nBấm ＋ để thêm tin, hoặc trong bàn phím\nnhấn giữ 1 tin → ★ Lưu vào thư mục.";
        l.numberOfLines = 0; l.textAlignment = NSTextAlignmentCenter; l.textColor = UIColor.secondaryLabelColor;
        self.tableView.backgroundView = l;
    } else self.tableView.backgroundView = nil;
}
- (void)_add {
    KBEditVC *e = [KBEditVC new];
    e.folder = self.isHistory ? nil : self.folder;
    [self.navigationController pushViewController:e animated:YES];
}
- (void)_pasteFromClipboard {
    UIPasteboard *pb = UIPasteboard.generalPasteboard;
    NSArray *imgs = pb.hasImages ? pb.images : @[];
    NSString *s = pb.hasStrings ? pb.string : nil;
    if (!s.length && !imgs.count) { KBAlert(self, @"Bộ nhớ tạm trống", nil); return; }
    [[KBStore shared] addText:s ?: @"" images:imgs folder:nil];
    [[KBStore shared] markPasteboardSeen];
    [self _reload];
}
- (void)_clear {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Xoá hết Lịch sử?" message:@"Tin trong các thư mục vẫn giữ nguyên." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá hết" style:UIAlertActionStyleDestructive handler:^(id _) { [[KBStore shared] clearHistory]; [self _reload]; }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_rows.count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"c"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"c"];
    KBItem *it = _rows[ip.row];
    c.textLabel.text = it.title;
    c.textLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    NSString *when = [NSDateFormatter localizedStringFromDate:it.date dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterShortStyle];
    c.detailTextLabel.text = it.images.count ? [NSString stringWithFormat:@"%lu ảnh · %@", (unsigned long)it.images.count, when] : when;
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    c.imageView.image = it.images.count ? [[KBStore shared] thumbNamed:it.images.firstObject] : [UIImage systemImageNamed:@"text.alignleft"];
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    KBEditVC *e = [KBEditVC new];
    e.item = _rows[ip.row];
    [self.navigationController pushViewController:e animated:YES];
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    KBItem *it = _rows[ip.row];
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Xoá" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
        [[KBStore shared] deleteItem:it]; [self _reload]; done(YES);
    }];
    UIContextualAction *mv = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Chuyển" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
        [self _move:it]; done(YES);
    }];
    mv.backgroundColor = KBGreen();
    return [UISwipeActionsConfiguration configurationWithActions:@[ del, mv ]];
}
- (void)_move:(KBItem *)it {
    KBStore *st = [KBStore shared];
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Chuyển vào thư mục" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    for (KBFolder *f in st.folders)
        [a addAction:[UIAlertAction actionWithTitle:f.name style:UIAlertActionStyleDefault handler:^(id _) { [st moveItem:it toFolder:f.uid]; [self _reload]; }]];
    if (it.folder) [a addAction:[UIAlertAction actionWithTitle:@"Trả về Lịch sử" style:UIAlertActionStyleDefault handler:^(id _) { [st moveItem:it toFolder:nil]; [self _reload]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = self.view;
    [self presentViewController:a animated:YES completion:nil];
}
@end

#pragma mark - Thư mục

@interface KBFoldersVC : UITableViewController
@end
@implementation KBFoldersVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Thư mục";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(_add)];
    self.navigationItem.leftBarButtonItem = self.editButtonItem;
    [[NSNotificationCenter defaultCenter] addObserver:self.tableView selector:@selector(reloadData) name:KBReloadNote object:nil];
}
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [self.tableView reloadData]; }
- (void)_add {
    KBAsk(self, @"Thư mục mới", @"", @"Ví dụ: CC Hà Đông", ^(NSString *t) { [[KBStore shared] addFolder:t]; [self.tableView reloadData]; });
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)[KBStore shared].folders.count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"f"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"f"];
    KBFolder *f = [KBStore shared].folders[ip.row];
    c.textLabel.text = f.name;
    c.detailTextLabel.text = [NSString stringWithFormat:@"%lu tin", (unsigned long)[[KBStore shared] itemsInFolder:f.uid].count];
    c.imageView.image = [UIImage systemImageNamed:@"folder.fill"];
    c.imageView.tintColor = KBGreen();
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    KBFolder *f = [KBStore shared].folders[ip.row];
    KBItemsVC *v = [[KBItemsVC alloc] initWithStyle:UITableViewStyleInsetGrouped];
    v.folder = f.uid; v.title = f.name;
    [self.navigationController pushViewController:v animated:YES];
}
- (BOOL)tableView:(UITableView *)tv canMoveRowAtIndexPath:(NSIndexPath *)ip { return YES; }
- (void)tableView:(UITableView *)tv moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    KBStore *st = [KBStore shared];
    KBFolder *f = st.folders[from.row];
    [st.folders removeObjectAtIndex:from.row];
    [st.folders insertObject:f atIndex:to.row];
    [st save];
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    KBFolder *f = [KBStore shared].folders[ip.row];
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Xoá" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
        UIAlertController *c = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Xoá thư mục %@?", f.name] message:@"Các tin trong thư mục cũng bị xoá." preferredStyle:UIAlertControllerStyleAlert];
        [c addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:^(id _) { done(NO); }]];
        [c addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) { [[KBStore shared] deleteFolder:f]; [tv reloadData]; done(YES); }]];
        [self presentViewController:c animated:YES completion:nil];
    }];
    UIContextualAction *ren = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal title:@"Đổi tên" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
        KBAsk(self, @"Đổi tên thư mục", f.name, nil, ^(NSString *t) { f.name = t; [[KBStore shared] save]; [tv reloadData]; });
        done(YES);
    }];
    ren.backgroundColor = UIColor.systemBlueColor;
    return [UISwipeActionsConfiguration configurationWithActions:@[ del, ren ]];
}
@end

#pragma mark - Mẫu câu

@interface KBSnipsVC : UITableViewController
@end
@implementation KBSnipsVC {
    UISegmentedControl *_seg;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Mẫu câu";
    _seg = [[UISegmentedControl alloc] initWithItems:[KBStore shared].snipNames];
    _seg.selectedSegmentIndex = 0;
    [_seg addTarget:self.tableView action:@selector(reloadData) forControlEvents:UIControlEventValueChanged];
    self.navigationItem.titleView = _seg;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(_add)];
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Đổi tên" style:UIBarButtonItemStylePlain target:self action:@selector(_rename)];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    [[NSNotificationCenter defaultCenter] addObserver:self.tableView selector:@selector(reloadData) name:KBReloadNote object:nil];
}
- (NSMutableArray *)_list { return [KBStore shared].snippets[_seg.selectedSegmentIndex]; }
- (void)_add {
    KBAsk(self, @"Câu mẫu mới", @"", @"Gõ câu mẫu", ^(NSString *t) { [[self _list] addObject:t]; [[KBStore shared] save]; [self.tableView reloadData]; });
}
- (void)_rename {
    NSInteger i = _seg.selectedSegmentIndex;
    KBAsk(self, @"Tên bộ mẫu", [KBStore shared].snipNames[i], nil, ^(NSString *t) {
        [KBStore shared].snipNames[i] = t; [[KBStore shared] save];
        [self->_seg setTitle:t forSegmentAtIndex:i];
    });
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)[self _list].count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"s"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"s"];
    c.textLabel.text = [self _list][ip.row];
    c.textLabel.numberOfLines = 0;
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    KBAsk(self, @"Sửa câu mẫu", [self _list][ip.row], nil, ^(NSString *t) { [self _list][ip.row] = t; [[KBStore shared] save]; [tv reloadData]; });
}
- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
    if (st != UITableViewCellEditingStyleDelete) return;
    [[self _list] removeObjectAtIndex:ip.row];
    [[KBStore shared] save];
    [tv deleteRowsAtIndexPaths:@[ ip ] withRowAnimation:UITableViewRowAnimationAutomatic];
}
@end

#pragma mark - Gõ tắt

@interface KBShortVC : UITableViewController
@end
@implementation KBShortVC {
    NSArray<NSString *> *_keys;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Gõ tắt";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(_add)];
    [self _reload];
}
- (void)_reload {
    _keys = [[KBStore shared].shortcuts.allKeys sortedArrayUsingSelector:@selector(compare:)];
    [self.tableView reloadData];
}
- (void)_edit:(NSString *)key {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:key ? @"Sửa gõ tắt" : @"Gõ tắt mới"
        message:@"Gõ từ tắt rồi dấu cách trong bàn phím, chữ sẽ đổi thành câu đầy đủ." preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"Từ tắt, ví dụ: lhe"; tf.text = key; tf.autocapitalizationType = UITextAutocapitalizationTypeNone; tf.autocorrectionType = UITextAutocorrectionTypeNo; }];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) { tf.placeholder = @"Câu đầy đủ"; tf.text = key ? [KBStore shared].shortcuts[key] : nil; }];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(id _) {
        NSString *k = [[a.textFields[0].text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] lowercaseString];
        NSString *v = a.textFields[1].text;
        if (!k.length || !v.length) return;
        if (key) [[KBStore shared].shortcuts removeObjectForKey:key];
        [KBStore shared].shortcuts[k] = v;
        [[KBStore shared] save];
        [self _reload];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)_add { [self _edit:nil]; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return (NSInteger)_keys.count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"k"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"k"];
    c.textLabel.text = _keys[ip.row];
    c.textLabel.font = [UIFont monospacedSystemFontOfSize:16 weight:UIFontWeightSemibold];
    c.detailTextLabel.text = [KBStore shared].shortcuts[_keys[ip.row]];
    c.detailTextLabel.numberOfLines = 2;
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip { [tv deselectRowAtIndexPath:ip animated:YES]; [self _edit:_keys[ip.row]]; }
- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
    if (st != UITableViewCellEditingStyleDelete) return;
    [[KBStore shared].shortcuts removeObjectForKey:_keys[ip.row]];
    [[KBStore shared] save];
    [self _reload];
}
@end

#pragma mark - Cài đặt

@interface KBSettingsVC : UITableViewController
@end
@implementation KBSettingsVC
- (NSArray *)_toggles {
    return @[ @[ @"oldStyle", @"Dấu kiểu cũ (hòa, thủy)", @NO ], @[ @"autoCap", @"Tự viết hoa đầu câu", @YES ],
              @[ @"swipeCursor", @"Vuốt trên phím để di con trỏ", @YES ], @[ @"delDrag", @"Giữ ⌫ kéo trái để xoá từng từ", @YES ],
              @[ @"clipRow", @"Hàng tin vừa chép", @NO ], @[ @"haptic", @"Rung nhẹ khi gõ", @YES ], @[ @"sound", @"Tiếng phím", @NO ] ];
}
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"Cài đặt"; }
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; [[KBStore shared] reload]; [self.tableView reloadData]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 4; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s { return @[ @"Bật bàn phím", @"Kiểu gõ & chiều cao", @"Bàn phím", @"Dữ liệu" ][s]; }
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 0) return [KBStore shared].sharedContainer ? @"✓ App và bàn phím dùng chung dữ liệu." : @"⚠︎ App chưa có App Group nên bàn phím không thấy dữ liệu của app. Ký lại app bằng Sideloadly / eSign có bật App Group.";
    if (s == 3) return [NSString stringWithFormat:@"CopyHTPN Bàn phím %@", [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"]];
    return nil;
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return s == 0 ? 2 : s == 1 ? 2 : s == 2 ? (NSInteger)[self _toggles].count : 1; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    KBStore *st = [KBStore shared];
    if (ip.section == 0) {
        if (ip.row == 0) {
            c.textLabel.text = @"Mở Cài đặt của app";
            c.detailTextLabel.text = @"Bàn phím → bật CopyHTPN và \"Cho phép truy cập đầy đủ\"";
            c.detailTextLabel.numberOfLines = 0;
            c.textLabel.textColor = UIColor.systemBlueColor;
        } else {
            c.textLabel.text = @"Cách dùng";
            c.detailTextLabel.text = @"Gõ ở app bất kỳ, nhấn giữ 🌐 (hoặc nút bàn phím dưới cùng) → chọn CopyHTPN.";
            c.detailTextLabel.numberOfLines = 0;
            c.selectionStyle = UITableViewCellSelectionStyleNone;
        }
    } else if (ip.section == 1 && ip.row == 1) {
        UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[ @"Thấp", @"Vừa", @"Cao", @"Rất cao" ]];
        seg.selectedSegmentIndex = MAX(0, MIN(3, [st intFor:@"kbHeight" def:2]));
        [seg addTarget:self action:@selector(_height:) forControlEvents:UIControlEventValueChanged];
        c.textLabel.text = @"Chiều cao";
        c.accessoryView = seg;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (ip.section == 1) {
        UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[ @"Telex", @"VNI" ]];
        seg.selectedSegmentIndex = [st intFor:@"method" def:KBVN_TELEX];
        [seg addTarget:self action:@selector(_method:) forControlEvents:UIControlEventValueChanged];
        c.textLabel.text = @"Kiểu gõ tiếng Việt";
        c.accessoryView = seg;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    } else if (ip.section == 2) {
        NSArray *t = [self _toggles][ip.row];
        c.textLabel.text = t[1];
        UISwitch *sw = [[UISwitch alloc] init];
        sw.on = [st boolFor:t[0] def:[t[2] boolValue]];
        sw.onTintColor = KBGreen();
        sw.accessibilityIdentifier = t[0];
        [sw addTarget:self action:@selector(_toggle:) forControlEvents:UIControlEventValueChanged];
        c.accessoryView = sw;
        c.selectionStyle = UITableViewCellSelectionStyleNone;
    } else {
        c.textLabel.text = @"Xoá toàn bộ Lịch sử";
        c.textLabel.textColor = UIColor.systemRedColor;
    }
    return c;
}
- (void)_height:(UISegmentedControl *)s { [[KBStore shared] set:@(s.selectedSegmentIndex) for:@"kbHeight"]; }
- (void)_method:(UISegmentedControl *)s { [[KBStore shared] set:@(s.selectedSegmentIndex) for:@"method"]; }
- (void)_toggle:(UISwitch *)s { [[KBStore shared] set:@(s.on) for:s.accessibilityIdentifier]; }
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0 && ip.row == 0)
        [UIApplication.sharedApplication openURL:[NSURL URLWithString:UIApplicationOpenSettingsURLString] options:@{} completionHandler:nil];
    if (ip.section == 3) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Xoá toàn bộ Lịch sử?" message:@"Tin trong thư mục vẫn giữ nguyên." preferredStyle:UIAlertControllerStyleAlert];
        [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
        [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) { [[KBStore shared] clearHistory]; }]];
        [self presentViewController:a animated:YES completion:nil];
    }
}
@end

#pragma mark - App

@interface KBAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation KBAppDelegate
- (UINavigationController *)_nav:(UIViewController *)vc title:(NSString *)t icon:(NSString *)icon {
    UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:vc];
    n.tabBarItem = [[UITabBarItem alloc] initWithTitle:t image:[UIImage systemImageNamed:icon] tag:0];
    n.navigationBar.prefersLargeTitles = YES;
    return n;
}
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)opts {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    KBItemsVC *hist = [[KBItemsVC alloc] initWithStyle:UITableViewStyleInsetGrouped];
    hist.isHistory = YES; hist.title = @"Lịch sử";
    UITabBarController *tab = [UITabBarController new];
    tab.viewControllers = @[
        [self _nav:[[KBFoldersVC alloc] initWithStyle:UITableViewStyleInsetGrouped] title:@"Thư mục" icon:@"folder"],
        [self _nav:hist title:@"Lịch sử" icon:@"clock"],
        [self _nav:[[KBSnipsVC alloc] initWithStyle:UITableViewStyleInsetGrouped] title:@"Mẫu câu" icon:@"text.bubble"],
        [self _nav:[[KBShortVC alloc] initWithStyle:UITableViewStyleInsetGrouped] title:@"Gõ tắt" icon:@"scissors"],
        [self _nav:[[KBSettingsVC alloc] initWithStyle:UITableViewStyleInsetGrouped] title:@"Cài đặt" icon:@"gearshape"],
    ];
    tab.tabBar.tintColor = KBGreen();
    self.window.rootViewController = tab;
    self.window.tintColor = KBGreen();
    [self.window makeKeyAndVisible];
    if (![[KBStore shared] boolFor:@"guideShown" def:NO]) {
        tab.selectedIndex = 4;
        [[KBStore shared] set:@YES for:@"guideShown"];
    }
    return YES;
}
- (void)applicationDidBecomeActive:(UIApplication *)app {
    [[KBStore shared] reload];
    [[NSNotificationCenter defaultCenter] postNotificationName:KBReloadNote object:nil];
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(KBAppDelegate.class)); }
}
