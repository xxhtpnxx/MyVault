#import "MVEditorController.h"
#import "MVTextViewer.h"
#import "MVShared.h"

@implementation MVEditorController {
    NSString *_original;
    UITextView *_textView;
    UILabel *_count;
}

- (instancetype)initWithText:(NSString *)text {
    if ((self = [super initWithNibName:nil bundle:nil])) _original = text ?: @"";
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Sửa nội dung";
    self.view.backgroundColor = MVColorCard;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.modalInPresentation = YES; // no accidental swipe-to-dismiss with unsaved edits

    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Huỷ" style:UIBarButtonItemStylePlain target:self action:@selector(_cancel)];
    UIBarButtonItem *save = [[UIBarButtonItem alloc] initWithTitle:@"Lưu" style:UIBarButtonItemStyleDone target:self action:@selector(_save)];
    self.navigationItem.rightBarButtonItem = save;

    _textView = [UITextView new];
    _textView.text = _original;
    _textView.font = [UIFont systemFontOfSize:17];
    _textView.alwaysBounceVertical = YES;
    _textView.textContainerInset = UIEdgeInsetsMake(12, 10, 12, 10);
    _textView.backgroundColor = MVColorSidebar;
    _textView.layer.cornerRadius = 12;
    _textView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_textView];

    _count = [UILabel new];
    _count.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightRegular];
    _count.textColor = UIColor.secondaryLabelColor;
    _count.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_count];

    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    NSLayoutYAxisAnchor *bottom = g.bottomAnchor;
    if (@available(iOS 15.0, *)) bottom = self.view.keyboardLayoutGuide.topAnchor; // stay above the keyboard
    [NSLayoutConstraint activateConstraints:@[
        [_textView.topAnchor constraintEqualToAnchor:g.topAnchor constant:8],
        [_textView.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:10],
        [_textView.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-10],
        [_count.topAnchor constraintEqualToAnchor:_textView.bottomAnchor constant:4],
        [_count.trailingAnchor constraintEqualToAnchor:_textView.trailingAnchor],
        [_count.bottomAnchor constraintEqualToAnchor:bottom constant:-6],
    ]];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_updateCount)
                                                 name:UITextViewTextDidChangeNotification object:_textView];
    [self _updateCount];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [_textView becomeFirstResponder];
}

- (void)_updateCount {
    _count.text = [NSString stringWithFormat:@"%lu ký tự", (unsigned long)_textView.text.length];
}

- (void)_save {
    NSString *t = _textView.text;
    void (^cb)(NSString *) = self.onSave;
    [self.view endEditing:YES];
    [self dismissViewControllerAnimated:YES completion:^{ if (cb) cb(t); }];
}

- (void)_cancel {
    void (^finish)(void) = ^{
        void (^cb)(void) = self.onCancel;
        [self.view endEditing:YES];
        [self dismissViewControllerAnimated:YES completion:^{ if (cb) cb(); }];
    };
    if ([_textView.text isEqualToString:_original]) { finish(); return; }
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"Bỏ thay đổi?" message:nil
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"Tiếp tục sửa" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"Bỏ" style:UIAlertActionStyleDestructive handler:^(id _) { finish(); }]];
    [self presentViewController:a animated:YES completion:nil];
}

#pragma mark - Own window (app process)

static UIWindow *gEditorWindow;
static __weak UIWindow *gPreviousKey;
static UIWindowLevel gEdNextLevel;
+ (void)setNextWindowLevel:(UIWindowLevel)level { gEdNextLevel = level; }

+ (void)presentInOwnWindowWithText:(NSString *)text onSave:(void (^)(NSString *))onSave onCancel:(void (^)(void))onCancel {
    if (gEditorWindow) return; // already editing

    UIWindowScene *scene = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
        if (![s isKindOfClass:UIWindowScene.class]) continue;
        if (s.activationState == UISceneActivationStateForegroundActive) { scene = (UIWindowScene *)s; break; }
        if (!scene) scene = (UIWindowScene *)s;
    }
    for (UIWindow *w in scene.windows) if (w.isKeyWindow) gPreviousKey = w;

    gEditorWindow = scene ? [[UIWindow alloc] initWithWindowScene:scene] : [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIWindowLevel lvl = gEdNextLevel; gEdNextLevel = 0;
    gEditorWindow.windowLevel = lvl > 0 ? lvl : UIWindowLevelAlert + 1;
    gEditorWindow.backgroundColor = UIColor.clearColor;
    gEditorWindow.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    UIViewController *root = [UIViewController new];
    root.view.backgroundColor = UIColor.clearColor;
    gEditorWindow.rootViewController = root;
    UIResponder *prevFR = lvl > 0 ? MVCurrentFirstResponder() : nil;
    if (lvl > 0) MVWindowFloatAbove(gEditorWindow);   // nổi trên khung T.mục; gõ thì tự thu lên trên bàn phím
    else [gEditorWindow makeKeyAndVisible];
    __weak UIResponder *wprev = prevFR;

    void (^close)(void) = ^{
        gEditorWindow.hidden = YES;
        gEditorWindow = nil;
        UIResponder *p = wprev;
        if (lvl > 0) { if (p && !p.isFirstResponder) [p becomeFirstResponder]; }   // trả bàn phím về ô gõ cũ: khung T.mục vẫn mở
        else [gPreviousKey makeKeyWindow];
    };
    MVEditorController *ed = [[MVEditorController alloc] initWithText:text];
    ed.onSave = ^(NSString *t) { close(); if (onSave) onSave(t); };
    ed.onCancel = ^{ close(); if (onCancel) onCancel(); };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:ed];
    nav.modalPresentationStyle = UIModalPresentationPageSheet;
    [root presentViewController:nav animated:YES completion:nil];
}

@end
