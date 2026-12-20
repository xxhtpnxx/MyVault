// App "Phê duyệt" – icon riêng ngoài màn hình chính (giống app Sổ khách / Hợp Đồng).
// Màn Phê duyệt bài nằm trong tweak CopyHTPN (MVDuyet, được nạp vào app này như mọi app khác).
// App xin SpringBoard chép settings.plist (gồm duyetBook) rồi mở MVDuyetController ngay trong app.
#import <UIKit/UIKit.h>
#import <notify.h>
#import <objc/message.h>

#define kKhachAppNotify "com.htpn.copyhtpn/duyet-app"   // báo SpringBoard chép dữ liệu sang app Phê duyệt

static NSDate *SKMod(NSString *root) { return [[NSFileManager defaultManager] attributesOfItemAtPath:[root stringByAppendingPathComponent:@"snapshot.plist"] error:nil].fileModificationDate; }
static NSString *SKRoot(void) {
    NSMutableOrderedSet *c = [NSMutableOrderedSet orderedSet];
    [c addObject:[NSHomeDirectory() stringByAppendingPathComponent:@"tmp/CopyHTPN"]];
    NSString *env = NSProcessInfo.processInfo.environment[@"HOME"];
    if (env.length) [c addObject:[env stringByAppendingPathComponent:@"tmp/CopyHTPN"]];
    [c addObject:@"/var/mobile/tmp/CopyHTPN"];
    NSString *best = c.firstObject; NSDate *bd = nil;
    for (NSString *r in c) { NSDate *d = SKMod(r); if (d && (!bd || [d compare:bd] == NSOrderedDescending)) { bd = d; best = r; } }
    return best;
}
#define kRoot SKRoot()

@interface PDHome : UIViewController
@end
@implementation PDHome {
    UILabel *_status;
    BOOL _opened;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    UIImageView *logo = [[UIImageView alloc] initWithImage:[UIImage imageNamed:@"AppIcon60x60"]];
    logo.contentMode = UIViewContentModeScaleAspectFit;
    logo.layer.cornerRadius = 22; logo.clipsToBounds = YES;
    [logo.widthAnchor constraintEqualToConstant:96].active = YES;
    [logo.heightAnchor constraintEqualToConstant:96].active = YES;
    UILabel *title = [UILabel new];
    title.text = @"Phê duyệt bài";
    title.font = [UIFont systemFontOfSize:30 weight:UIFontWeightHeavy];
    title.textAlignment = NSTextAlignmentCenter;
    _status = [UILabel new];
    _status.font = [UIFont systemFontOfSize:14];
    _status.textColor = UIColor.secondaryLabelColor;
    _status.numberOfLines = 0;
    _status.textAlignment = NSTextAlignmentCenter;
    _status.text = @"Đang mở…";
    UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    [spin startAnimating];
    UIStackView *st = [[UIStackView alloc] initWithArrangedSubviews:@[ logo, title, _status, spin ]];
    st.axis = UILayoutConstraintAxisVertical; st.spacing = 14; st.alignment = UIStackViewAlignmentCenter;
    st.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:st];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [st.centerYAnchor constraintEqualToAnchor:g.centerYAnchor constant:-20],
        [st.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:28],
        [st.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-28],
    ]];
}

// Xin SpringBoard chép cài đặt (gồm duyetBook) sang app, rồi vào chế độ dùng dữ liệu đó
+ (void)prepare:(void (^)(void))done {
    notify_post(kKhachAppNotify);
    NSDate *before = SKMod(kRoot);
    __block int tries = 0;
    __block void (^wait)(void);
    __block __weak void (^weakWait)(void);
    wait = ^{
        NSDate *now = SKMod(kRoot);
        BOOL fresh = now && (!before || [now compare:before] == NSOrderedDescending);
        if (!fresh && ++tries < (now ? 4 : 15)) {
            void (^again)(void) = weakWait;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (again) again(); });
            return;
        }
        Class store = NSClassFromString(@"MVStore");
        if (store && now) {
            id shared = ((id (*)(id, SEL))objc_msgSend)(store, NSSelectorFromString(@"shared"));
            BOOL client = [shared respondsToSelector:NSSelectorFromString(@"isClient")] && ((BOOL (*)(id, SEL))objc_msgSend)(shared, NSSelectorFromString(@"isClient"));
            if (!client) ((void (*)(id, SEL, id))objc_msgSend)(store, NSSelectorFromString(@"enterClientModeWithRoot:"), kRoot);
            else if ([shared respondsToSelector:NSSelectorFromString(@"reloadFromSnapshotIfChanged")]) ((BOOL (*)(id, SEL))objc_msgSend)(shared, NSSelectorFromString(@"reloadFromSnapshotIfChanged"));
        }
        done();
    };
    weakWait = wait;
    wait();
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (_opened) return;
    _opened = YES;
    [PDHome prepare:^{
        Class dy = NSClassFromString(@"MVDuyet"), vc = NSClassFromString(@"MVDuyetController");
        if (!dy || !vc) {
            self->_status.text = @"⚠️ Chưa nạp được CopyHTPN vào app này. Kiểm tra tweak CopyHTPN đã bật, rồi mở lại app.";
            return;
        }
        // Sổ đọc từ settings.plist SpringBoard vừa ghi (nạp lại mỗi lần mở cho mới)
        NSString *sp = [kRoot stringByAppendingPathComponent:@"settings.plist"];
        NSDictionary *all = [NSDictionary dictionaryWithContentsOfFile:sp][@"allPrefs"];
        ((void (*)(id, SEL, id))objc_msgSend)(dy, NSSelectorFromString(@"setBook:"), all[@"duyetBook"] ?: @[]);
        ((void (*)(id, SEL, id))objc_msgSend)(dy, NSSelectorFromString(@"setBank:"), all[@"duyetBank"] ?: @{});
        UINavigationController *home = [[UINavigationController alloc] initWithRootViewController:[vc new]];
        if (home) self.view.window.rootViewController = home;
    }];
}
@end

@interface PDAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end
@implementation PDAppDelegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)opts {
    self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    self.window.rootViewController = [PDHome new];
    [self.window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(PDAppDelegate.class)); }
}
