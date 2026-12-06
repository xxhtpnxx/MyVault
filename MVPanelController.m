#import "MVPanelController.h"
#import "MVStore.h"
#import "MVItemCell.h"
#import "MVShared.h"
#import <notify.h>

// Sidebar rows: 4 built-in filters, then user folders, then "+ Thư mục mới"
static const NSInteger kBuiltInCount = 4;

@interface MVPanelController () <UITableViewDataSource, UITableViewDelegate, UISearchResultsUpdating,
                                 UITableViewDragDelegate, UITableViewDropDelegate>
@end

@implementation MVPanelController {
    UISegmentedControl *_segment;     // 0 = Lịch sử, 1 = Yêu thích
    UISearchController *_search;
    UITableView *_sidebar;
    UITableView *_list;
    NSLayoutConstraint *_sidebarWidth;
    BOOL _sidebarVisible;
    NSInteger _selectedRow;           // selected sidebar row
    NSArray<MVItem *> *_data;
}

#pragma mark Setup

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;

    _segment = [[UISegmentedControl alloc] initWithItems:@[@"Lịch sử", @"Yêu thích"]];
    _segment.selectedSegmentIndex = 0;
    [_segment addTarget:self action:@selector(_reload) forControlEvents:UIControlEventValueChanged];
    self.navigationItem.titleView = _segment;

    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"list.bullet.circle"]
                                         style:UIBarButtonItemStylePlain target:self action:@selector(_toggleSidebar)];
    UIBarButtonItem *done = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                                          target:self action:@selector(_close)];
    UIBarButtonItem *clear = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"trash"]
                                         style:UIBarButtonItemStylePlain target:self action:@selector(_clear)];
    self.navigationItem.rightBarButtonItems = @[done, clear];

    _search = [[UISearchController alloc] initWithSearchResultsController:nil];
    _search.searchResultsUpdater = self;
    _search.obscuresBackgroundDuringPresentation = NO;
    _search.searchBar.placeholder = @"Tìm nội dung, app, thư mục";
    self.navigationItem.searchController = _search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;

    // Sidebar
    _sidebar = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _sidebar.backgroundColor = UIColor.secondarySystemBackgroundColor;
    _sidebar.dataSource = self; _sidebar.delegate = self;
    _sidebar.dropDelegate = self;
    _sidebar.dragDelegate = self;          // reorder folders by drag
    _sidebar.dragInteractionEnabled = YES;
    _sidebar.separatorStyle = UITableViewCellSeparatorStyleNone;
    _sidebar.rowHeight = 50;
    _sidebar.layer.cornerRadius = 12;

    // Item list
    _list = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _list.dataSource = self; _list.delegate = self;
    _list.dragDelegate = self;             // drag items onto a folder
    _list.dragInteractionEnabled = YES;
    _list.rowHeight = UITableViewAutomaticDimension;
    _list.estimatedRowHeight = 90;
    [_list registerClass:MVItemCell.class forCellReuseIdentifier:@"item"];

    for (UIView *v in @[_sidebar, _list]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:v];
    }
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    _sidebarVisible = YES;
    _sidebarWidth = [_sidebar.widthAnchor constraintEqualToAnchor:self.view.widthAnchor multiplier:0.36];
    [NSLayoutConstraint activateConstraints:@[
        [_sidebar.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:6],
        [_sidebar.topAnchor constraintEqualToAnchor:g.topAnchor constant:4],
        [_sidebar.bottomAnchor constraintEqualToAnchor:g.bottomAnchor],
        _sidebarWidth,
        [_list.leadingAnchor constraintEqualToAnchor:_sidebar.trailingAnchor constant:4],
        [_list.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [_list.topAnchor constraintEqualToAnchor:g.topAnchor],
        [_list.bottomAnchor constraintEqualToAnchor:g.bottomAnchor],
    ]];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_storeChanged)
                                                 name:MVStoreDidChangeNotification object:nil];
    [self _reload];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

#pragma mark State

- (NSArray<MVFolder *> *)_folders { return [MVStore shared].folders; }

- (MVFolder *)_folderAtSidebarRow:(NSInteger)row {
    NSInteger idx = row - kBuiltInCount;
    NSArray *f = [self _folders];
    return (idx >= 0 && idx < (NSInteger)f.count) ? f[idx] : nil;
}

- (BOOL)_isAddRow:(NSInteger)row { return row == kBuiltInCount + (NSInteger)[self _folders].count; }

- (void)_storeChanged {
    // If the selected folder was deleted, fall back to "Tất cả"
    if (_selectedRow >= kBuiltInCount && ![self _folderAtSidebarRow:_selectedRow]) _selectedRow = 0;
    [self _reload];
}

- (void)_reload {
    MVFilterKind kind = _selectedRow < kBuiltInCount ? (MVFilterKind)_selectedRow : MVFilterFolder;
    _data = [[MVStore shared] itemsWithFilter:kind
                                       folder:[self _folderAtSidebarRow:_selectedRow]
                                favoritesOnly:_segment.selectedSegmentIndex == 1
                                        query:_search.searchBar.text];
    [_sidebar reloadData];
    [_list reloadData];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)sc { [self _reload]; }

#pragma mark Actions

- (void)_toggleSidebar {
    _sidebarVisible = !_sidebarVisible;
    _sidebarWidth.active = NO;
    _sidebarWidth = [_sidebar.widthAnchor constraintEqualToAnchor:self.view.widthAnchor
                                                       multiplier:(_sidebarVisible ? 0.36 : 0.0)];
    _sidebarWidth.active = YES;
    [UIView animateWithDuration:0.25 animations:^{ [self.view layoutIfNeeded]; }];
}

- (void)_close { [self _closePasting:NO]; }

- (void)_closePasting:(BOOL)paste {
    [self.navigationController dismissViewControllerAnimated:YES completion:^{
        if (paste) notify_post(kMVNotifyPaste); // the app that tapped the keyboard button pastes
        if (self.onDismiss) self.onDismiss();
    }];
}

- (void)_clear {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Xoá lịch sử?"
        message:@"Mục đã ghim hoặc nằm trong thư mục sẽ được giữ lại." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
        [[MVStore shared] clearUnpinned];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

// Asks for a folder name. folder == nil -> create; otherwise rename. completion gets the folder.
- (void)_promptFolderName:(MVFolder *)folder completion:(void (^)(MVFolder *))completion {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:(folder ? @"Đổi tên thư mục" : @"Thư mục mới")
                                                               message:nil preferredStyle:UIAlertControllerStyleAlert];
    [a addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"VD: CC - MỖ LAO";
        tf.text = folder.name;
        tf.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
    }];
    void (^save)(NSString *) = ^(NSString *name) {
        MVFolder *f = folder;
        if (f) [[MVStore shared] renameFolder:f to:name];
        else f = [[MVStore shared] addFolderNamed:name];
        if (f && completion) completion(f);
    };
    [a addAction:[UIAlertAction actionWithTitle:@"Lưu" style:UIAlertActionStyleDefault handler:^(id _) {
        save(a.textFields.firstObject.text);
    }]];

    // Fallback when the keyboard cannot appear over an app: use the copied text as the name
    NSString *clip = [self _clipboardName];
    if (clip.length) {
        NSString *title = [NSString stringWithFormat:@"Dùng chữ đã copy: \"%@\"", clip];
        [a addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(id _) { save(clip); }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:a animated:YES completion:^{
        [a.textFields.firstObject becomeFirstResponder];
    }];
}

// First line of the current clipboard text, trimmed to a folder-name length
- (NSString *)_clipboardName {
    NSString *t = [UIPasteboard generalPasteboard].string;
    t = [[t componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet] firstObject];
    t = [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (t.length > 40) t = [[t substringToIndex:40] stringByAppendingString:@"…"];
    return t;
}

- (void)_confirmDeleteFolder:(MVFolder *)folder {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"Xoá \"%@\"?", folder.name]
        message:@"Nội dung bên trong không bị xoá, chỉ trở về Lịch sử." preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Huỷ" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Xoá" style:UIAlertActionStyleDestructive handler:^(id _) {
        [[MVStore shared] deleteFolder:folder];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}

#pragma mark Table data

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    if (tv == _sidebar) return kBuiltInCount + [self _folders].count + 1;
    return _data.count;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    if (tv == _list) {
        MVItemCell *c = [tv dequeueReusableCellWithIdentifier:@"item" forIndexPath:ip];
        MVItem *i = _data[ip.row];
        [c configureWithItem:i folderName:[[MVStore shared] folderWithID:i.folderID].name];
        return c;
    }

    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"side"]
        ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"side"];
    c.backgroundColor = UIColor.clearColor;
    c.textLabel.font = [UIFont systemFontOfSize:15];
    c.textLabel.numberOfLines = 1;
    c.detailTextLabel.font = [UIFont systemFontOfSize:12];
    c.detailTextLabel.text = nil;
    c.textLabel.textColor = UIColor.labelColor;

    NSInteger r = ip.row;
    if (r < kBuiltInCount) {
        c.textLabel.text = @[@"Tất cả", @"Văn bản", @"H. Ảnh", @"URL"][r];
    } else if ([self _isAddRow:r]) {
        c.textLabel.text = @"＋ Thư mục mới";
        c.textLabel.textColor = UIColor.systemBlueColor;
    } else {
        MVFolder *f = [self _folderAtSidebarRow:r];
        c.textLabel.text = f.name;
        NSInteger n = [[MVStore shared] countInFolder:f];
        c.detailTextLabel.text = n ? [NSString stringWithFormat:@"%ld", (long)n] : nil;
    }

    UIView *sel = [UIView new];
    sel.backgroundColor = UIColor.systemBlueColor;
    c.selectedBackgroundView = sel;
    c.textLabel.highlightedTextColor = UIColor.whiteColor;
    if (r == _selectedRow) [tv selectRowAtIndexPath:ip animated:NO scrollPosition:UITableViewScrollPositionNone];
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    if (tv == _sidebar) {
        if ([self _isAddRow:ip.row]) {
            [tv deselectRowAtIndexPath:ip animated:YES];
            [self _promptFolderName:nil completion:nil];
            return;
        }
        _selectedRow = ip.row;
        [self _reload];
        return;
    }
    [tv deselectRowAtIndexPath:ip animated:YES];
    [[MVStore shared] copyItemToPasteboard:_data[ip.row]];
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    [self _closePasting:self.pasteOnSelect];
}

#pragma mark Swipe actions (item list)

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tv trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)ip {
    if (tv != _list) return nil;
    MVItem *i = _data[ip.row];
    UIContextualAction *del = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
        title:@"Xoá" handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            [[MVStore shared] deleteItem:i]; done(YES);
        }];
    UIContextualAction *pin = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
        title:(i.pinned ? @"Bỏ ghim" : @"Ghim") handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
            [[MVStore shared] togglePin:i]; done(YES);
        }];
    pin.backgroundColor = UIColor.systemOrangeColor;
    return [UISwipeActionsConfiguration configurationWithActions:@[del, pin]];
}

#pragma mark Long-press menus

- (UIContextMenuConfiguration *)tableView:(UITableView *)tv contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)ip point:(CGPoint)pt {
    __weak typeof(self) ws = self;

    // Sidebar: rename / delete folder
    if (tv == _sidebar) {
        MVFolder *f = [self _folderAtSidebarRow:ip.row];
        if (!f) return nil;
        return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil
            actionProvider:^UIMenu *(NSArray *s) {
                UIAction *rename = [UIAction actionWithTitle:@"Đổi tên" image:[UIImage systemImageNamed:@"pencil"]
                    identifier:nil handler:^(id _) { [ws _promptFolderName:f completion:nil]; }];
                UIAction *del = [UIAction actionWithTitle:@"Xoá thư mục" image:[UIImage systemImageNamed:@"trash"]
                    identifier:nil handler:^(id _) { [ws _confirmDeleteFolder:f]; }];
                del.attributes = UIMenuElementAttributesDestructive;
                return [UIMenu menuWithTitle:f.name children:@[rename, del]];
            }];
    }

    // Item: copy / pin / move to folder / delete
    MVItem *item = _data[ip.row];
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil
        actionProvider:^UIMenu *(NSArray *s) {
            UIAction *copy = [UIAction actionWithTitle:@"Sao chép" image:[UIImage systemImageNamed:@"doc.on.doc"]
                identifier:nil handler:^(id _) { [[MVStore shared] copyItemToPasteboard:item]; }];
            UIAction *pin = [UIAction actionWithTitle:(item.pinned ? @"Bỏ ghim" : @"Ghim")
                image:[UIImage systemImageNamed:@"pin"] identifier:nil
                handler:^(id _) { [[MVStore shared] togglePin:item]; }];

            NSMutableArray *folderActions = [NSMutableArray array];
            for (MVFolder *f in [MVStore shared].folders) {
                UIAction *a = [UIAction actionWithTitle:f.name image:[UIImage systemImageNamed:@"folder"]
                    identifier:nil handler:^(id _) { [[MVStore shared] moveItem:item toFolder:f]; }];
                if ([item.folderID isEqualToString:f.uid]) a.state = UIMenuElementStateOn;
                [folderActions addObject:a];
            }
            [folderActions addObject:[UIAction actionWithTitle:@"Thư mục mới…"
                image:[UIImage systemImageNamed:@"folder.badge.plus"] identifier:nil handler:^(id _) {
                    [ws _promptFolderName:nil completion:^(MVFolder *f) { [[MVStore shared] moveItem:item toFolder:f]; }];
                }]];
            if (item.folderID) {
                UIAction *out = [UIAction actionWithTitle:@"Bỏ khỏi thư mục" image:[UIImage systemImageNamed:@"folder.badge.minus"]
                    identifier:nil handler:^(id _) { [[MVStore shared] moveItem:item toFolder:nil]; }];
                [folderActions addObject:out];
            }
            UIMenu *move = [UIMenu menuWithTitle:@"Chuyển vào thư mục" image:[UIImage systemImageNamed:@"folder"]
                                      identifier:nil options:0 children:folderActions];

            UIAction *del = [UIAction actionWithTitle:@"Xoá" image:[UIImage systemImageNamed:@"trash"]
                identifier:nil handler:^(id _) { [[MVStore shared] deleteItem:item]; }];
            del.attributes = UIMenuElementAttributesDestructive;
            return [UIMenu menuWithTitle:@"" children:@[copy, pin, move, del]];
        }];
}

#pragma mark Drag & drop

// Drag items from the list, or folders within the sidebar (to reorder)
- (NSArray<UIDragItem *> *)tableView:(UITableView *)tv itemsForBeginningDragSession:(id<UIDragSession>)session atIndexPath:(NSIndexPath *)ip {
    if (tv == _sidebar) {
        MVFolder *f = [self _folderAtSidebarRow:ip.row];
        if (!f) return @[];
        UIDragItem *d = [[UIDragItem alloc] initWithItemProvider:[[NSItemProvider alloc] initWithObject:f.name]];
        d.localObject = f;
        return @[d];
    }
    MVItem *item = _data[ip.row];
    NSItemProvider *p = item.text ? [[NSItemProvider alloc] initWithObject:item.text] : [NSItemProvider new];
    UIDragItem *d = [[UIDragItem alloc] initWithItemProvider:p];
    d.localObject = item;
    return @[d];
}

- (BOOL)tableView:(UITableView *)tv canHandleDropSession:(id<UIDropSession>)session {
    return tv == _sidebar && session.localDragSession != nil;
}

- (UITableViewDropProposal *)tableView:(UITableView *)tv dropSessionDidUpdate:(id<UIDropSession>)session
                withDestinationIndexPath:(NSIndexPath *)ip {
    id obj = session.localDragSession.items.firstObject.localObject;
    NSInteger folderCount = [self _folders].count;

    if ([obj isKindOfClass:MVFolder.class]) { // reorder folders
        BOOL ok = ip && ip.row >= kBuiltInCount && ip.row < kBuiltInCount + folderCount;
        return [[UITableViewDropProposal alloc] initWithDropOperation:(ok ? UIDropOperationMove : UIDropOperationForbidden)
                                                               intent:UITableViewDropIntentInsertAtDestinationIndexPath];
    }
    // Item dropped onto a folder row
    BOOL onFolder = ip && [self _folderAtSidebarRow:ip.row] != nil;
    return [[UITableViewDropProposal alloc] initWithDropOperation:(onFolder ? UIDropOperationMove : UIDropOperationForbidden)
                                                           intent:UITableViewDropIntentInsertIntoDestinationIndexPath];
}

- (void)tableView:(UITableView *)tv performDropWithCoordinator:(id<UITableViewDropCoordinator>)co {
    NSIndexPath *ip = co.destinationIndexPath;
    id obj = co.session.localDragSession.items.firstObject.localObject;
    if (!ip) return;

    if ([obj isKindOfClass:MVFolder.class]) {
        NSInteger from = [[self _folders] indexOfObject:obj];
        [[MVStore shared] moveFolderFromIndex:from toIndex:ip.row - kBuiltInCount];
        return;
    }
    MVFolder *f = [self _folderAtSidebarRow:ip.row];
    if ([obj isKindOfClass:MVItem.class] && f) {
        [[MVStore shared] moveItem:obj toFolder:f];
        [[UIImpactFeedbackGenerator new] impactOccurred];
    }
}

@end
