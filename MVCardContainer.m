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
    [_dim addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_requestClose)]];
    [self.view addSubview:_dim];

    _card = [UIView new];
    _card.backgroundColor = MVColorCard;
    _card.layer.cornerRadius = 26;
    _card.layer.cornerCurve = kCACornerCurveContinuous;
    _card.clipsToBounds = YES;
    _card.layer.borderWidth = 0.5;
    _card.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.10].CGColor;
    _card.layer.shadowOpacity = 0; // clipsToBounds hides shadows anyway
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

        [_content.view.topAnchor constraintEqualToAnchor:_card.topAnchor constant:10],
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

- (void)_keyboardWillChange:(NSNotification *)n {
    CGRect kb = [n.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    CGRect local = [self.view convertRect:kb fromCoordinateSpace:UIScreen.mainScreen.coordinateSpace];
    CGFloat overlap = MAX(0, CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(local));
    if ([n.name isEqualToString:UIKeyboardWillHideNotification] || local.size.height < 1) overlap = 0;
    _bottom.constant = overlap > 0 ? -(overlap + 6) : -kEdge;
    NSTimeInterval d = [n.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    [UIView animateWithDuration:(d > 0 ? d : 0.25) animations:^{ [self.view layoutIfNeeded]; }];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (_shown) return;
    [self.view layoutIfNeeded];
    _card.transform = CGAffineTransformMakeTranslation(0, self.view.bounds.size.height);
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (_shown) return;
    _shown = YES;
    [UIView animateWithDuration:0.32 delay:0 usingSpringWithDamping:0.9 initialSpringVelocity:0.4
                        options:UIViewAnimationOptionAllowUserInteraction animations:^{
        self->_card.transform = CGAffineTransformIdentity;
        self->_dim.alpha = 1;
    } completion:nil];
}

- (void)_requestClose { if (self.onRequestClose) self.onRequestClose(); }

- (void)_drag:(UIPanGestureRecognizer *)g {
    CGFloat y = MAX(0, [g translationInView:self.view].y);
    if (g.state == UIGestureRecognizerStateChanged) {
        _card.transform = CGAffineTransformMakeTranslation(0, y);
    } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
        if (y > 110 || [g velocityInView:self.view].y > 900) [self _requestClose];
        else [UIView animateWithDuration:0.2 animations:^{ self->_card.transform = CGAffineTransformIdentity; }];
    }
}

- (void)dismissCardWithCompletion:(void (^)(void))completion {
    [self.view endEditing:YES];
    [UIView animateWithDuration:0.22 animations:^{
        self->_card.transform = CGAffineTransformMakeTranslation(0, self.view.bounds.size.height);
        self->_dim.alpha = 0;
    } completion:^(BOOL f) {
        [self.presentingViewController dismissViewControllerAnimated:NO completion:completion];
    }];
}

@end
