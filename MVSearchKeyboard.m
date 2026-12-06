#import "MVSearchKeyboard.h"

@implementation MVSearchKeyboard {
    UIImpactFeedbackGenerator *_haptic;
    NSTimer *_repeat;   // hold ⌫ to keep deleting
}

static UIButton *MVKey(NSString *title, CGFloat fontSize) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:fontSize + 3];
    b.layer.cornerRadius = 8;
    b.backgroundColor = UIColor.tertiarySystemFillColor;
    b.layer.cornerRadius = 6;
    b.exclusiveTouch = NO;
    return b;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.backgroundColor = UIColor.secondarySystemBackgroundColor;
    _haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [_haptic prepare];

    NSArray *rows = @[@"1234567890", @"qwertyuiop", @"asdfghjkl", @"zxcvbnm"];
    UIStackView *v = [UIStackView new];
    v.axis = UILayoutConstraintAxisVertical;
    v.spacing = 8;
    v.distribution = UIStackViewDistributionFillEqually;
    v.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:v];

    for (NSUInteger r = 0; r < rows.count; r++) {
        UIStackView *h = [UIStackView new];
        h.spacing = 6;
        h.distribution = UIStackViewDistributionFillEqually;
        NSString *row = rows[r];
        for (NSUInteger i = 0; i < row.length; i++) {
            UIButton *k = MVKey([row substringWithRange:NSMakeRange(i, 1)], 19);
            // fire on touch-down: no waiting for finger lift
            [k addTarget:self action:@selector(_key:) forControlEvents:UIControlEventTouchDown];
            [h addArrangedSubview:k];
        }
        if (r == 3) {
            UIButton *del = MVKey(@"⌫", 19);
            del.backgroundColor = UIColor.systemFillColor;
            [del addTarget:self action:@selector(_deleteDown) forControlEvents:UIControlEventTouchDown];
            [del addTarget:self action:@selector(_deleteUp) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
            [h addArrangedSubview:del];
        }
        [v addArrangedSubview:h];
    }

    UIStackView *bottom = [UIStackView new];
    bottom.spacing = 5;
    UIButton *accent = MVKey(@"Gõ có dấu", 14);
    accent.backgroundColor = UIColor.systemFillColor;
    [accent addTarget:self action:@selector(_accent) forControlEvents:UIControlEventTouchUpInside];
    UIButton *clear = MVKey(@"Xoá", 15);
    clear.backgroundColor = UIColor.systemFillColor;
    [clear addTarget:self action:@selector(_clear) forControlEvents:UIControlEventTouchDown];
    UIButton *space = MVKey(@"dấu cách", 15);
    [space addTarget:self action:@selector(_space) forControlEvents:UIControlEventTouchDown];
    UIButton *done = MVKey(@"Xong", 15);
    done.backgroundColor = UIColor.systemBlueColor;
    [done setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    [done addTarget:self action:@selector(_done) forControlEvents:UIControlEventTouchUpInside];
    for (UIButton *b in @[accent, clear, space, done]) [bottom addArrangedSubview:b];
    [accent.widthAnchor constraintEqualToConstant:84].active = YES;
    [clear.widthAnchor constraintEqualToConstant:52].active = YES;
    [done.widthAnchor constraintEqualToConstant:64].active = YES;
    [v addArrangedSubview:bottom];

    [NSLayoutConstraint activateConstraints:@[
        [v.topAnchor constraintEqualToAnchor:self.topAnchor constant:10],
        [v.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:12],
        [v.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-12],
        // lifted clear of the rounded screen corners
        [v.bottomAnchor constraintEqualToAnchor:self.safeAreaLayoutGuide.bottomAnchor constant:-22],
        [v.heightAnchor constraintEqualToConstant:5 * 50 + 4 * 8],
    ]];
    return self;
}

- (void)_tick { [_haptic impactOccurred]; [_haptic prepare]; }

- (void)_key:(UIButton *)b { [self _tick]; if (self.onInsert) self.onInsert(b.currentTitle); }
- (void)_space { [self _tick]; if (self.onInsert) self.onInsert(@" "); }
- (void)_clear { [self _tick]; if (self.onClear) self.onClear(); }
- (void)_done  { if (self.onDone) self.onDone(); }
- (void)_accent { if (self.onAccentInput) self.onAccentInput(); }

- (void)_deleteDown {
    [self _tick];
    if (self.onDelete) self.onDelete();
    [_repeat invalidate];
    __weak typeof(self) ws = self;
    _repeat = [NSTimer scheduledTimerWithTimeInterval:0.35 repeats:NO block:^(NSTimer *t) {
        __strong typeof(ws) s = ws;
        if (!s) return;
        s->_repeat = [NSTimer scheduledTimerWithTimeInterval:0.06 repeats:YES block:^(NSTimer *t2) {
            if (ws.onDelete) ws.onDelete();
        }];
    }];
}

- (void)_deleteUp { [_repeat invalidate]; _repeat = nil; }

- (void)removeFromSuperview { [_repeat invalidate]; _repeat = nil; [super removeFromSuperview]; }

@end
