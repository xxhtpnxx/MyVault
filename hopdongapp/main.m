// App "Hợp Đồng" – icon riêng ngoài màn hình chính. Màn soạn hợp đồng nằm trong tweak CopyHTPN
// (MVHopDong, được nạp vào app này như mọi app khác); app chỉ xin dữ liệu từ SpringBoard rồi mở màn đó.
#import <UIKit/UIKit.h>
#import <notify.h>
#import <objc/message.h>

// Nơi SpringBoard chép tin cho app: thư mục dữ liệu riêng của app (nếu iOS cấp) hoặc /var/mobile — lấy chỗ có bản mới nhất
static NSDate *HDMod(NSString *root) { return [[NSFileManager defaultManager] attributesOfItemAtPath:[root stringByAppendingPathComponent:@"snapshot.plist"] error:nil].fileModificationDate; }
static NSString *HDRoot(void) {
    NSMutableOrderedSet *c = [NSMutableOrderedSet orderedSet];
    [c addObject:[NSHomeDirectory() stringByAppendingPathComponent:@"tmp/CopyHTPN"]];
    NSString *env = NSProcessInfo.processInfo.environment[@"HOME"];
    if (env.length) [c addObject:[env stringByAppendingPathComponent:@"tmp/CopyHTPN"]];
    [c addObject:@"/var/mobile/tmp/CopyHTPN"];
    NSString *best = c.firstObject; NSDate *bd = nil;
    for (NSString *r in c) { NSDate *d = HDMod(r); if (d && (!bd || [d compare:bd] == NSOrderedDescending)) { bd = d; best = r; } }
    return best;
}
#define kRoot HDRoot()

@interface HDHome : UIViewController
- (void)openNew;
- (void)openHistory;
- (void)openClipboard;
@end

@implementation HDHome {
    UILabel *_status;
    BOOL _opened;
}

static UIButton *HDButton(NSString *title, NSString *sub, UIColor *c, id target, SEL sel) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    NSMutableAttributedString *t = [[NSMutableAttributedString alloc] initWithString:title
        attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:19 weight:UIFontWeightBold], NSForegroundColorAttributeName: UIColor.whiteColor }];
    if (sub) [t appendAttributedString:[[NSAttributedString alloc] initWithString:[@"\n" stringByAppendingString:sub]
        attributes:@{ NSFontAttributeName: [UIFont systemFontOfSize:13], NSForegroundColorAttributeName: [UIColor colorWithWhite:1 alpha:0.8] }]];
    [b setAttributedTitle:t forState:UIControlStateNormal];
    b.titleLabel.numberOfLines = 2;
    b.titleLabel.textAlignment = NSTextAlignmentCenter;
    b.backgroundColor = c;
    b.layer.cornerRadius = 14;
    b.layer.cornerCurve = kCACornerCurveContinuous;
    [b.heightAnchor constraintEqualToConstant:74].active = YES;
    [b addTarget:target action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    UIImageView *logo = [[UIImageView alloc] initWithImage:[UIImage imageNamed:@"AppIcon60x60"]];
    logo.layer.cornerRadius = 22; logo.clipsToBounds = YES;
    [logo.widthAnchor constraintEqualToConstant:96].active = YES;
    [logo.heightAnchor constraintEqualToConstant:96].active = YES;
    UILabel *title = [UILabel new];
    title.text = @"Hợp Đồng";
    title.font = [UIFont systemFontOfSize:30 weight:UIFontWeightHeavy];
    _status = [UILabel new];
    _status.font = [UIFont systemFontOfSize:13];
    _status.textColor = UIColor.secondaryLabelColor;
    _status.numberOfLines = 0;
    _status.textAlignment = NSTextAlignmentCenter;
    UIStackView *st = [[UIStackView alloc] initWithArrangedSubviews:@[ logo, title, _status,
        HDButton(@"📝 Soạn hợp đồng mới", @"Dán tin + ảnh CCCD, hoặc điền tay", UIColor.systemBlueColor, self, @selector(openNew)),
        HDButton(@"📋 Từ nội dung đang chép", @"Dùng tin căn / tin nhắn vừa sao chép", [UIColor colorWithRed:0.12 green:0.56 blue:0.49 alpha:1], self, @selector(openClipboard)),
        HDButton(@"🗂 Hợp đồng đã soạn", @"Xem lại, sửa, gửi lại", [UIColor colorWithRed:0.45 green:0.33 blue:0.85 alpha:1], self, @selector(openHistory)) ]];
    st.axis = UILayoutConstraintAxisVertical;
    st.spacing = 14;
    st.alignment = UIStackViewAlignmentFill;
    [st setCustomSpacing:4 afterView:title];
    [st setCustomSpacing:26 afterView:_status];
    st.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:st];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [st.centerYAnchor constraintEqualToAnchor:g.centerYAnchor constant:-20],
        [st.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:28],
        [st.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-28],
    ]];
    st.alignment = UIStackViewAlignmentFill;
    logo.contentMode = UIViewContentModeScaleAspectFit;
    title.textAlignment = NSTextAlignmentCenter;
}

// Xin SpringBoard chép tin + cài đặt (API key, công tắc AI…) sang, rồi vào chế độ dùng dữ liệu đó
+ (void)prepare:(void (^)(BOOL ok))done {
    notify_post("com.htpn.copyhtpn/hdapp");
    NSDate *before = HDMod(kRoot);
    __block int tries = 0;
    __block void (^wait)(void);
    __block __weak void (^weakWait)(void);
    wait = ^{
        NSDate *now = HDMod(kRoot);
        BOOL fresh = now && (!before || [now compare:before] == NSOrderedDescending);
        if (!fresh && ++tries < (now ? 4 : 15)) {                            // chờ bản mới tối đa ~0,4 giây (chưa có bản nào: ~1,5 giây)
            void (^again)(void) = weakWait;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (again) again(); });
            return;
        }
        Class store = NSClassFromString(@"MVStore");
        BOOL ok = store && now != nil;
        if (ok) {
            id shared = ((id (*)(id, SEL))objc_msgSend)(store, NSSelectorFromString(@"shared"));
            BOOL client = [shared respondsToSelector:NSSelectorFromString(@"isClient")] && ((BOOL (*)(id, SEL))objc_msgSend)(shared, NSSelectorFromString(@"isClient"));
            if (!client) ((void (*)(id, SEL, id))objc_msgSend)(store, NSSelectorFromString(@"enterClientModeWithRoot:"), kRoot);
            else if ([shared respondsToSelector:NSSelectorFromString(@"reloadFromSnapshotIfChanged")]) ((BOOL (*)(id, SEL))objc_msgSend)(shared, NSSelectorFromString(@"reloadFromSnapshotIfChanged"));
        }
        done(store != nil);
    };
    weakWait = wait;
    wait();
}

- (BOOL)_ready {
    if (NSClassFromString(@"MVHopDong")) { _status.text = @"Dữ liệu lấy từ CopyHTPN · hợp đồng soạn ở đây và trong CopyHTPN là một."; return YES; }
    _status.text = @"⚠️ Chưa nạp được CopyHTPN vào app này. Kiểm tra tweak CopyHTPN đã bật, rồi mở lại app.";
    return NO;
}

- (void)_run:(void (^)(Class hd))block {
    [HDHome prepare:^(BOOL ok) {
        if (![self _ready]) return;
        UIViewController *top = self;
        while (top.presentedViewController) top = top.presentedViewController;
        if (top != self) [top dismissViewControllerAnimated:NO completion:nil];
        block(NSClassFromString(@"MVHopDong"));
    }];
}

- (void)openNew { [self _run:^(Class hd) { ((void (*)(id, SEL, id, id))objc_msgSend)(hd, NSSelectorFromString(@"presentForItem:from:"), nil, self); }]; }
- (void)openHistory { [self _run:^(Class hd) { ((void (*)(id, SEL, id))objc_msgSend)(hd, NSSelectorFromString(@"presentHistoryFrom:"), self); }]; }
- (void)openClipboard {
    NSString *t = UIPasteboard.generalPasteboard.string ?: @"";
    [self _run:^(Class hd) { ((void (*)(id, SEL, id, id))objc_msgSend)(hd, NSSelectorFromString(@"presentWithText:from:"), t, self); }];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (_opened) { [self _ready]; return; }
    _opened = YES;
    // màn chính nằm trong CopyHTPN (soạn mới + danh sách hợp đồng đã soạn, lưu ngay trong app)
    [HDHome prepare:^(BOOL ok) {
        Class hd = NSClassFromString(@"MVHopDong");
        if (![self _ready] || ![hd respondsToSelector:NSSelectorFromString(@"homeController")]) return;
        UIViewController *home = ((id (*)(id, SEL))objc_msgSend)(hd, NSSelectorFromString(@"homeController"));
        UIWindow *w = self.view.window;
        w.rootViewController = home;
        NSString *pending = [(id)UIApplication.sharedApplication.delegate valueForKey:@"pendingShortcut"];
        if (pending.length) {
            [(id)UIApplication.sharedApplication.delegate setValue:nil forKey:@"pendingShortcut"];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                ((void (*)(id, SEL, id))objc_msgSend)(UIApplication.sharedApplication.delegate, NSSelectorFromString(@"_shortcut:"), pending);
            });
        }
    }];
}
@end

@interface HDAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, copy) NSString *pendingShortcut;
@end

@implementation HDAppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)opts {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIApplicationShortcutItem *sc = opts[UIApplicationLaunchOptionsShortcutItemKey];
    self.pendingShortcut = sc.type;                        // mở bằng menu nhấn giữ: làm mục đó sau khi màn chính hiện
    self.window.rootViewController = [HDHome new];
    [self.window makeKeyAndVisible];
    return !sc;
}
- (void)application:(UIApplication *)app performActionForShortcutItem:(UIApplicationShortcutItem *)item completionHandler:(void (^)(BOOL))done {
    [self _shortcut:item.type];
    done(YES);
}
- (void)_shortcut:(NSString *)type {
    UIViewController *root = self.window.rootViewController;
    if ([root isKindOfClass:HDHome.class]) { self.pendingShortcut = type; return; }   // màn chính chưa sẵn sàng
    Class hd = NSClassFromString(@"MVHopDong");
    if (!hd || [type hasSuffix:@".history"]) return;                                  // màn chính đã là danh sách đã soạn
    while (root.presentedViewController) root = root.presentedViewController;
    if ([type hasSuffix:@".clip"])
        ((void (*)(id, SEL, id, id))objc_msgSend)(hd, NSSelectorFromString(@"presentWithText:from:"), UIPasteboard.generalPasteboard.string ?: @"", root);
    else ((void (*)(id, SEL, id, id))objc_msgSend)(hd, NSSelectorFromString(@"presentForItem:from:"), nil, root);
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(HDAppDelegate.class)); }
}
