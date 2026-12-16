#import "MVCardContainer.h"
#import "MVShared.h"

static CGFloat gHeightRatio = 0.85;

@implementation MVCardContainer {
    UIViewController *_content;
    UIView *_dim;
    UIView *_card;
    UIView *_grabber;
    BOOL _shown;
    NSLayoutConstraint *_bottom;
    CAShapeLayer *_mask;
    CAShapeLayer *_border;
}

static const CGFloat kEdge = 8;   // gap to the screen edges (sides and bottom)

+ (void)setHeightRatio:(CGFloat)ratio { gHeightRatio = MIN(MAX(ratio, 0.5), 0.95); }

- (instancetype)initWithContent:(UIViewController *)content {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _content = content;
        self.modalPresentationStyle = UIModalPresentationOverFullScreen;
        self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark; // always dark
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;

    _dim = [UIView new];
    _dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.25];
    _dim.alpha = 0;
    _dim.translatesAutoresizingMaskIntoConstraints = NO;
    [_dim addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_dimTapped)]];
    [self.view addSubview:_dim];

    _card = [UIView new];
    _card.backgroundColor = MVColorCard;
    // Shape (top corners 26pt, bottom corners follow the screen's curve) is set in -viewDidLayoutSubviews
    _mask = [CAShapeLayer layer];
    _card.layer.mask = _mask;
    _border = [CAShapeLayer layer];
    _border.fillColor = UIColor.clearColor.CGColor;
    _border.strokeColor = [UIColor colorWithWhite:1 alpha:0.12].CGColor;
    _border.lineWidth = 1;
    _card.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_card];

    [self addChildViewController:_content];
    _content.view.translatesAutoresizingMaskIntoConstraints = NO;
    [_card addSubview:_content.view];
    [_content didMoveToParentViewController:self];

    _grabber = [UIView new];
    _grabber.backgroundColor = [UIColor colorWithWhite:1 alpha:0.3];
    _grabber.layer.cornerRadius = 2.5;
    _grabber.translatesAutoresizingMaskIntoConstraints = NO;
    [_card addSubview:_grabber];
    UIView *grabArea = [UIView new]; // bigger touch target for dragging
    grabArea.translatesAutoresizingMaskIntoConstraints = NO;
    [_card addSubview:grabArea];
    [grabArea addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(_drag:)]];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    const CGFloat inset = kEdge;
    NSLayoutConstraint *height = [_card.heightAnchor constraintEqualToAnchor:self.view.heightAnchor multiplier:gHeightRatio];
    height.priority = UILayoutPriorityDefaultHigh;   // gives way to the keyboard / screen limits
    NSMutableArray *cs = [@[
        [_dim.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_dim.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [_dim.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_dim.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],

        [_card.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:inset],
        [_card.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-inset],
        [_card.topAnchor constraintGreaterThanOrEqualToAnchor:safe.topAnchor constant:4],
        height,

        [_content.view.topAnchor constraintEqualToAnchor:_card.topAnchor constant:6],
        [_content.view.leadingAnchor constraintEqualToAnchor:_card.leadingAnchor],
        [_content.view.trailingAnchor constraintEqualToAnchor:_card.trailingAnchor],
        [_content.view.bottomAnchor constraintEqualToAnchor:_card.bottomAnchor],

        [_grabber.topAnchor constraintEqualToAnchor:_card.topAnchor constant:5],
        [_grabber.centerXAnchor constraintEqualToAnchor:_card.centerXAnchor],
        [_grabber.widthAnchor constraintEqualToConstant:38],
        [_grabber.heightAnchor constraintEqualToConstant:5],
        [grabArea.topAnchor constraintEqualToAnchor:_card.topAnchor],
        [grabArea.centerXAnchor constraintEqualToAnchor:_card.centerXAnchor],
        [grabArea.widthAnchor constraintEqualToConstant:140],
        [grabArea.heightAnchor constraintEqualToConstant:18],
    ] mutableCopy];
    // Close to the bottom edge; moves up above the keyboard when it shows
    _bottom = [_card.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-kEdge];
    [cs addObject:_bottom];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_keyboardWillChange:)
                                                 name:UIKeyboardWillChangeFrameNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(_keyboardWillChange:)
                                                 name:UIKeyboardWillHideNotification object:nil];
    [NSLayoutConstraint activateConstraints:cs];
}

- (void)dealloc { [[NSNotificationCenter defaultCenter] removeObserver:self]; }

// Radius of the physical screen corners (private, iOS 13+); 0 on Home-button iPhones
static CGFloat MVDisplayCornerRadius(void) {
    static CGFloat r = -1;
    if (r < 0) {
        r = 0;
        @try { r = [[UIScreen.mainScreen valueForKey:@"_displayCornerRadius"] doubleValue]; } @catch (id e) {}
    }
    return r;
}

// Rounded rect with different top / bottom corner radii (continuous-looking quad curves)
static UIBezierPath *MVCardPath(CGRect b, CGFloat top, CGFloat bottom) {
    top = MIN(top, b.size.width / 2); bottom = MIN(bottom, b.size.width / 2);
    CGFloat x0 = CGRectGetMinX(b), x1 = CGRectGetMaxX(b), y0 = CGRectGetMinY(b), y1 = CGRectGetMaxY(b);
    UIBezierPath *p = [UIBezierPath bezierPath];
    [p moveToPoint:CGPointMake(x0 + top, y0)];
    [p addLineToPoint:CGPointMake(x1 - top, y0)];
    [p addArcWithCenter:CGPointMake(x1 - top, y0 + top) radius:top startAngle:-M_PI_2 endAngle:0 clockwise:YES];
    [p addLineToPoint:CGPointMake(x1, y1 - bottom)];
    [p addArcWithCenter:CGPointMake(x1 - bottom, y1 - bottom) radius:bottom startAngle:0 endAngle:M_PI_2 clockwise:YES];
    [p addLineToPoint:CGPointMake(x0 + bottom, y1)];
    [p addArcWithCenter:CGPointMake(x0 + bottom, y1 - bottom) radius:bottom startAngle:M_PI_2 endAngle:M_PI clockwise:YES];
    [p addLineToPoint:CGPointMake(x0, y0 + top)];
    [p addArcWithCenter:CGPointMake(x0 + top, y0 + top) radius:top startAngle:M_PI endAngle:-M_PI_2 clockwise:YES];
    [p closePath];
    return p;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect b = _card.bounds;
    const CGFloat top = 8;          // góc trên bảng: bo ít, vuông vức hơn
    // Near the bottom edge: concentric with the screen corner so nothing gets cut off.
    // Lifted above the keyboard: ordinary corners.
    CGFloat gap = self.view.bounds.size.height - CGRectGetMaxY(_card.frame);
    CGFloat screenR = MVDisplayCornerRadius();
    CGFloat bottom = (screenR > 0 && gap < 20) ? MAX(top, screenR - kEdge) : top;
    UIBezierPath *path = MVCardPath(b, top, bottom);
    _mask.frame = b;
    _mask.path = path.CGPath;
    _border.frame = b;
    _border.path = path.CGPath;
    if (_border.superlayer != _card.layer) [_card.layer addSublayer:_border];
    _border.zPosition = 1000;
    // let the panel re-shape its sidebar corner (it depends on where the card sits)
    for (UIViewController *c in self.childViewControllers) [c.view setNeedsLayout];
}

static BOOL MVHasFirstResponder(UIView *v) {
    if (v.isFirstResponder) return YES;
    for (UIView *c in v.subviews) if (MVHasFirstResponder(c)) return YES;
    return NO;
}

- (void)_keyboardWillChange:(NSNotification *)n {
    CGRect kb = [n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect local = [self.view convertRect:kb fromCoordinateSpace:UIScreen.mainScreen.coordinateSpace];
    CGFloat overlap = MAX(0, CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(local));
    if ([n.name isEqualToString:UIKeyboardWillHideNotification] || local.size.height < 1) overlap = 0;
    if (self.instant && !MVHasFirstResponder(self.view)) overlap = 0;   // trong app: bàn phím của app bên dưới, bảng đè lên
    _bottom.constant = overlap > 0 ? -(overlap + 6) : -kEdge;
    NSTimeInterval d = [n.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    [UIView animateWithDuration:(d > 0 ? d : 0.25) animations:^{ [self.view layoutIfNeeded]; }
                     completion:^(BOOL f) { [self.view setNeedsLayout]; }];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (_shown) return;
    [self.view layoutIfNeeded];
    if (self.instant) { _shown = YES; _card.transform = CGAffineTransformIdentity; _dim.alpha = 1; return; }
    _card.transform = CGAffineTransformMakeTranslation(0, self.view.bounds.size.height);
    // chạy hiệu ứng ngay khung hình đầu (không đợi viewDidAppear trễ 1 nhịp); lò xo ngắn, 120Hz
    _shown = YES;
    [UIView animateWithDuration:0.28 delay:0 usingSpringWithDamping:0.92 initialSpringVelocity:0.4
                        options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState animations:^{
        self->_card.transform = CGAffineTransformIdentity;
        self->_dim.alpha = 1;
    } completion:nil];
}

- (void)_requestClose { if (self.onRequestClose) self.onRequestClose(); }
- (void)_dimTapped { if (gMVCloseArea != 0) [self _requestClose]; }   // "Chạm vào" = Tắt: chỉ nút Xong đóng bảng

- (void)_drag:(UIPanGestureRecognizer *)g {
    CGFloat y = MAX(0, [g translationInView:self.view].y);
    if (g.state == UIGestureRecognizerStateChanged) {
        _card.transform = CGAffineTransformMakeTranslation(0, y);
    } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
        if (y > 110 || [g velocityInView:self.view].y > 900) [self _requestClose];
        else [UIView animateWithDuration:0.3 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0
                                 options:UIViewAnimationOptionAllowUserInteraction animations:^{ self->_card.transform = CGAffineTransformIdentity; } completion:nil];
    }
}

- (void)dismissCardWithCompletion:(void (^)(void))completion {
    [self.view endEditing:YES];
    if (self.instant) {   // tắt ngay cùng lúc bàn phím hiện lại: không nháy
        if (self.onWillHide) self.onWillHide();
        self.view.hidden = YES;
        [self.presentingViewController dismissViewControllerAnimated:NO completion:completion];
        return;
    }
    [UIView animateWithDuration:0.18 delay:0 options:UIViewAnimationOptionCurveEaseIn | UIViewAnimationOptionBeginFromCurrentState animations:^{
        self->_card.transform = CGAffineTransformMakeTranslation(0, self.view.bounds.size.height);
        self->_dim.alpha = 0;
    } completion:^(BOOL f) {
        [self.presentingViewController dismissViewControllerAnimated:NO completion:completion];
    }];
}

@end
