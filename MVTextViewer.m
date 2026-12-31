#import <objc/runtime.h>
#import "MVTextViewer.h"
#import "MVStore.h"
#import "MVToast.h"
#import "MVEditorController.h"
#import "MVPriceChange.h"

#pragma mark - Cửa sổ riêng

// ---- bàn phím: nhớ khung bàn phím hiện tại (toạ độ màn hình) ----
static CGRect gKBFrame;
__attribute__((constructor)) static void MVKBWatchInit(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
        [nc addObserverForName:UIKeyboardWillChangeFrameNotification object:nil queue:nil usingBlock:^(NSNotification *n) { gKBFrame = [n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue]; }];
        [nc addObserverForName:UIKeyboardDidShowNotification object:nil queue:nil usingBlock:^(NSNotification *n) { gKBFrame = [n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue]; }];
        [nc addObserverForName:UIKeyboardWillHideNotification object:nil queue:nil usingBlock:^(NSNotification *n) { gKBFrame = CGRectZero; }];
    });
}
static __weak UIResponder *gFR;
@interface UIResponder (MVFR) - (void)mv_captureFR:(id)s; @end
@implementation UIResponder (MVFR) - (void)mv_captureFR:(id)s { gFR = self; } @end
UIResponder *MVCurrentFirstResponder(void) {
    gFR = nil;
    [UIApplication.sharedApplication sendAction:@selector(mv_captureFR:) to:nil from:nil forEvent:nil];
    return gFR;
}

@interface MVKBFitter : NSObject
@property (nonatomic, weak) UIWindow *win;
@property (nonatomic, strong) NSMutableArray *tokens;
@property (nonatomic, weak) UIResponder *prevFR;
@end
@implementation MVKBFitter
- (void)fit {
    UIWindow *w = self.win; if (!w) return;
    CGRect full = w.screen.bounds;
    CGRect kb = gKBFrame;
    BOOL typing = w.isKeyWindow && kb.size.height > 40 && kb.origin.y < full.size.height - 40;
    CGRect fr = typing ? CGRectMake(0, 0, full.size.width, MAX(200, kb.origin.y)) : full;
    if (CGRectEqualToRect(fr, w.frame)) return;
    [UIView animateWithDuration:0.25 animations:^{ w.frame = fr; [w layoutIfNeeded]; }];
}
- (void)dealloc { for (id t in self.tokens) [NSNotificationCenter.defaultCenter removeObserver:t]; }
@end
void MVWindowFloatAbove(UIWindow *w) {
    if (!w) return;
    MVKBFitter *f = [MVKBFitter new]; f.win = w; f.tokens = [NSMutableArray array];
    f.prevFR = MVCurrentFirstResponder();   // ô gõ của app: đóng cửa sổ thì trả lại (bàn phím + khung T.mục vẫn còn)
    __weak MVKBFitter *wf = f;
    for (NSString *nm in @[ UIKeyboardDidChangeFrameNotification, UIKeyboardDidShowNotification, UIKeyboardDidHideNotification, UIWindowDidBecomeKeyNotification, UIWindowDidResignKeyNotification ])
        [f.tokens addObject:[NSNotificationCenter.defaultCenter addObserverForName:nm object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *n) {
            dispatch_async(dispatch_get_main_queue(), ^{ [wf fit]; }); }]];
    objc_setAssociatedObject(w, "mvFit", f, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    w.hidden = NO;   // hiện nhưng KHÔNG makeKey
}
static void MVWindowFloatEnd(UIWindow *w) {
    MVKBFitter *f = objc_getAssociatedObject(w, "mvFit");
    if (!f) return;
    UIResponder *prev = f.prevFR;
    objc_setAssociatedObject(w, "mvFit", nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (prev && !prev.isFirstResponder) dispatch_async(dispatch_get_main_queue(), ^{ [prev becomeFirstResponder]; });
}

@interface MVOwnHostVC : UIViewController
@property (nonatomic, assign) BOOL shown;
@end
static UIWindow *gOwnWin;
static __weak UIWindow *gOwnPrevKey;
static UIWindowLevel gOwnNextLevel;           // 0 = mặc định (Alert + 1)
static void (^gOwnNextClose)(void), (^gOwnOnClose)(void);
void MVOwnWindowNext(UIWindowLevel level, void (^onClose)(void)) { gOwnNextLevel = level; gOwnNextClose = [onClose copy]; }
static void MVOwnClose(void) {
    if (!gOwnWin) return;
    BOOL floated = objc_getAssociatedObject(gOwnWin, "mvFit") != nil;
    MVWindowFloatEnd(gOwnWin);
    gOwnWin.hidden = YES; gOwnWin.rootViewController = nil; gOwnWin = nil;
    if (!floated) [gOwnPrevKey makeKeyWindow];
    void (^cb)(void) = gOwnOnClose; gOwnOnClose = nil;
    if (cb) cb();
}
@implementation MVOwnHostVC
- (void)viewDidAppear:(BOOL)a {
    [super viewDidAppear:a];
    if (self.shown && !self.presentedViewController) MVOwnClose();   // màn con đã đóng → bỏ cửa sổ
}
@end

void MVRunInOwnWindow(void (^run)(UIViewController *host)) {
    if (!run) return;
    UIWindowLevel lvl = gOwnNextLevel; void (^oc)(void) = gOwnNextClose;
    gOwnNextLevel = 0; gOwnNextClose = nil;
    if (gOwnWin) {
        if (oc) { void (^prev)(void) = gOwnOnClose; gOwnOnClose = ^{ if (prev) prev(); oc(); }; }   // đang có cửa sổ: dùng màn trên cùng
        UIViewController *top = gOwnWin.rootViewController;
        while (top.presentedViewController) top = top.presentedViewController;
        run(top);
        return;
    }
    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        if (s.activationState == UISceneActivationStateForegroundActive) { scene = (UIWindowScene *)s; break; }
        if (!scene) scene = (UIWindowScene *)s;
    }
    for (UIWindow *w in scene.windows) if (w.isKeyWindow) gOwnPrevKey = w;
    gOwnWin = scene ? [[UIWindow alloc] initWithWindowScene:scene] : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    gOwnWin.windowLevel = lvl > 0 ? lvl : UIWindowLevelAlert + 1;
    gOwnOnClose = oc;
    gOwnWin.backgroundColor = UIColor.clearColor;
    gOwnWin.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    MVOwnHostVC *root = [MVOwnHostVC new];
    root.view.backgroundColor = UIColor.clearColor;
    gOwnWin.rootViewController = root;
    if (lvl > 0) MVWindowFloatAbove(gOwnWin);   // nổi trên khung bàn phím, không làm mất bàn phím
    else [gOwnWin makeKeyAndVisible];
    dispatch_async(dispatch_get_main_queue(), ^{
        run(root);
        if (!root.presentedViewController) { MVOwnClose(); return; }   // không mở gì: bỏ cửa sổ
        root.shown = YES;
        // màn kiểu sheet đóng không báo viewDidAppear cho màn dưới → tự kiểm tra, đóng xong là bỏ cửa sổ (không để cửa sổ trong suốt chặn chạm)
        [NSTimer scheduledTimerWithTimeInterval:0.3 repeats:YES block:^(NSTimer *t) {
            if (gOwnWin.rootViewController != root) { [t invalidate]; return; }
            if (!root.presentedViewController) { [t invalidate]; MVOwnClose(); }
        }];
    });
}

void MVPresentInOwnWindow(UIViewController *vc) {
    if (!vc) return;
    MVRunInOwnWindow(^(UIViewController *host) { [host presentViewController:vc animated:YES completion:nil]; });
}

#pragma mark - Xem chữ

@implementation MVTextViewer {
    MVItem *_item;
    void (^_paste)(void);
    UITextView *_tv;
}

+ (void)showItem:(MVItem *)item from:(UIViewController *)from paste:(void (^)(void))paste {
    if (!item.text.length) return;
    MVTextViewer *v = [MVTextViewer new];
    v->_item = item; v->_paste = [paste copy];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:v];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    nav.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    if (from) [from presentViewController:nav animated:YES completion:nil];
    else MVPresentInOwnWindow(nav);
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Toàn bộ chữ";
    self.view.backgroundColor = UIColor.blackColor;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"✕ Đóng" style:UIBarButtonItemStylePlain target:self action:@selector(_close)];
    _tv = [UITextView new];
    _tv.editable = NO;
    _tv.backgroundColor = [UIColor colorWithWhite:0.11 alpha:1];
    _tv.layer.cornerRadius = 10;
    _tv.textContainerInset = UIEdgeInsetsMake(12, 10, 12, 10);
    _tv.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_tv];

    NSMutableArray *defs = [NSMutableArray array];
    if (_paste) [defs addObject:@[ @"Dán", @"_paste" ]];
    [defs addObjectsFromArray:@[ @[ @"⧉ Chép", @"_copy" ], @[ @"✏️ Sửa", @"_edit" ], @[ @"💰 Giá", @"_price" ] ]];
    UIStackView *bar = [UIStackView new];
    bar.axis = UILayoutConstraintAxisHorizontal; bar.spacing = 8; bar.distribution = UIStackViewDistributionFillEqually;
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    for (NSArray *d in defs) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        [b setTitle:d[0] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        BOOL main = [d[1] isEqualToString:@"_paste"];
        b.tintColor = main ? UIColor.blackColor : UIColor.whiteColor;
        b.backgroundColor = main ? [UIColor colorWithRed:0.49 green:0.95 blue:0.69 alpha:1] : [UIColor colorWithWhite:0.2 alpha:1];
        b.layer.cornerRadius = 8;
        [b addTarget:self action:NSSelectorFromString(d[1]) forControlEvents:UIControlEventTouchUpInside];
        [b.heightAnchor constraintEqualToConstant:44].active = YES;
        [bar addArrangedSubview:b];
    }
    [self.view addSubview:bar];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_tv.topAnchor constraintEqualToAnchor:g.topAnchor constant:8],
        [_tv.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:12],
        [_tv.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-12],
        [_tv.bottomAnchor constraintEqualToAnchor:bar.topAnchor constant:-12],
        [bar.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:12],
        [bar.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-12],
        [bar.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-10],
    ]];
    [self _render];
}

- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self _render]; }   // sau khi Sửa / Đổi giá

// chữ + giá tô cam (10tr · 9tr5 · 10 triệu · 10.000.000đ · 500k)
- (void)_render {
    NSString *t = _item.text ?: @"";
    NSMutableAttributedString *a = [[NSMutableAttributedString alloc] initWithString:t attributes:@{
        NSFontAttributeName: [UIFont systemFontOfSize:16], NSForegroundColorAttributeName: UIColor.whiteColor }];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:
        @"\\d+(?:[.,]\\d+)*\\s*(?:tr(?:iệu)?\\d*|triệu|k\\b|đ|vnđ|vnd)(?:\\s*/\\s*(?:tháng|th))?" options:NSRegularExpressionCaseInsensitive error:nil];
    for (NSTextCheckingResult *m in [re matchesInString:t options:0 range:NSMakeRange(0, t.length)]) {
        [a addAttributes:@{ NSForegroundColorAttributeName: [UIColor colorWithRed:1 green:0.62 blue:0.26 alpha:1],
                            NSBackgroundColorAttributeName: [UIColor colorWithRed:0.23 green:0.14 blue:0.07 alpha:1],
                            NSFontAttributeName: [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold] } range:m.range];
    }
    _tv.attributedText = a;
}

- (void)_close { [self.navigationController dismissViewControllerAnimated:YES completion:nil]; }
- (void)_paste { void (^p)(void) = _paste; [self.navigationController dismissViewControllerAnimated:YES completion:^{ if (p) p(); }]; }
- (void)_copy {
    UIPasteboard.generalPasteboard.string = _item.text ?: @"";
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
    [MVToast showMessage:@"⧉ Đã chép chữ"];
}
- (void)_edit {
    MVItem *it = _item;
    __weak typeof(self) ws = self;
    MVEditorController *ed = [[MVEditorController alloc] initWithText:it.text ?: @""];
    ed.onSave = ^(NSString *nt) {
        if (nt && ![nt isEqualToString:it.text]) [[MVStore shared] updateItem:it text:nt];
        [ws dismissViewControllerAnimated:YES completion:nil];
        [ws _render];
    };
    ed.onCancel = ^{ [ws dismissViewControllerAnimated:YES completion:nil]; };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:ed];
    [self presentViewController:nav animated:YES completion:nil];
}
- (void)_price { [MVPriceChange presentForItem:_item from:self]; }
@end
