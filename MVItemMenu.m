// Menu nhấn giữ tự vẽ (cài đặt ccCustomMenu): icon màu bên trái, nằm giữa màn hình
#import "MVItemMenu.h"

static __weak MVItemMenu *gMVItemMenu;

// màu ô icon theo tên mục
static UIColor *MVIMColor(NSString *t, BOOL destructive) {
    if (destructive) return UIColor.systemRedColor;
    NSString *s = t.lowercaseString;
    NSArray *map = @[
        @[ @"yêu thích", UIColor.systemYellowColor ], @[ @"chuyển thư mục", UIColor.systemYellowColor ], @[ @"hay dùng", UIColor.systemYellowColor ],
        @[ @"điện thoại", UIColor.systemGreenColor ], @[ @"gọi", UIColor.systemGreenColor ], @[ @"đổi giá", UIColor.systemOrangeColor ],
        @[ @"sao chép", UIColor.systemBlueColor ], @[ @"copy", UIColor.systemBlueColor ], @[ @"chia sẻ", UIColor.systemBlueColor ],
        @[ @"đặt tên", UIColor.systemIndigoColor ], @[ @"đổi tên", UIColor.systemIndigoColor ], @[ @"sửa", UIColor.systemTealColor ],
        @[ @"hợp đồng", UIColor.systemPurpleColor ], @[ @"gom", UIColor.systemPinkColor ], @[ @"gộp", UIColor.systemPinkColor ],
        @[ @"ảnh", [UIColor colorWithRed:0.2 green:0.68 blue:0.9 alpha:1] ], @[ @"đóng dấu", UIColor.systemBrownColor ],
        @[ @"random", UIColor.systemPurpleColor ], @[ @"bản gốc", UIColor.systemPurpleColor ], @[ @"thư mục", UIColor.systemYellowColor ],
    ];
    for (NSArray *m in map) if ([s containsString:m[0]]) return m[1];
    return [UIColor colorWithWhite:0.36 alpha:1];
}

// "📄 Soạn hợp đồng" → emoji riêng, chữ riêng
static NSString *MVIMLeadingEmoji(NSString *t, NSString **rest) {
    if (!t.length) return nil;
    NSRange r = [t rangeOfComposedCharacterSequenceAtIndex:0];
    NSString *first = [t substringWithRange:r];
    unichar c = [first characterAtIndex:0];
    BOOL emoji = first.length > 1 || c >= 0x2190;
    if (!emoji || [[NSCharacterSet letterCharacterSet] characterIsMember:c]) return nil;
    if (rest) *rest = [[t substringFromIndex:NSMaxRange(r)] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    return first;
}

@interface MVIMSep : UIView
@end
@implementation MVIMSep
@end

@interface MVIMRow : UIControl
@property (nonatomic, strong) UIMenuElement *element;
@end
@implementation MVIMRow
- (void)setHighlighted:(BOOL)h { [super setHighlighted:h]; self.backgroundColor = h ? [UIColor colorWithWhite:1 alpha:0.10] : UIColor.clearColor; }
@end

@implementation MVItemMenu {
    UIView *_card, *_previewBox, *_menuBox;
    UIScrollView *_scroll;
    NSMutableArray<UIMenu *> *_stack;
    UIView *_preview;
}

+ (void)dismiss { [gMVItemMenu _dismissThen:nil]; }

+ (void)showMenu:(UIMenu *)menu preview:(UIView *)preview inView:(UIView *)host {
    UIWindow *win = host.window;
    if (!menu || !win) return;
    [gMVItemMenu removeFromSuperview];
    MVItemMenu *m = [[MVItemMenu alloc] initWithFrame:win.bounds];
    m.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    m->_stack = [NSMutableArray arrayWithObject:menu];
    m->_preview = [preview snapshotViewAfterScreenUpdates:NO];
    [win addSubview:m];
    gMVItemMenu = m;
    [m _build];
    [[UIImpactFeedbackGenerator new] impactOccurred];
    m.alpha = 0;
    m->_card.transform = CGAffineTransformMakeScale(0.94, 0.94);
    [UIView animateWithDuration:0.22 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0.4 options:0 animations:^{
        m.alpha = 1;
        m->_card.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)_build {
    for (UIView *v in self.subviews) [v removeFromSuperview];
    UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark]];
    blur.frame = self.bounds;
    blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [blur.contentView addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_bgTap)]];
    [self addSubview:blur];

    UIEdgeInsets safe = self.window.safeAreaInsets;
    CGFloat W = MIN(self.bounds.size.width - 24, 430);
    CGFloat availH = self.bounds.size.height - safe.top - safe.bottom - 24;

    _card = [[UIView alloc] init];
    [self addSubview:_card];

    // thẻ xem trước (chỉ ở menu gốc), co theo bề ngang, cao tối đa 170
    CGFloat pvH = 0;
    if (_stack.count == 1 && _preview) {
        CGSize s = _preview.bounds.size;
        CGFloat scale = s.width > 0 ? MIN(1, W / s.width) : 1;
        pvH = MIN(170, s.height * scale);
        _previewBox = [[UIView alloc] initWithFrame:CGRectMake(0, 0, W, pvH)];
        _previewBox.clipsToBounds = YES;
        _previewBox.layer.cornerRadius = 14;
        _preview.transform = CGAffineTransformMakeScale(scale, scale);
        _preview.frame = CGRectMake((W - s.width * scale) / 2, 0, s.width * scale, s.height * scale);
        [_previewBox addSubview:_preview];
        [_previewBox addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_bgTap)]];
        [_card addSubview:_previewBox];
    }

    // các dòng menu
    UIMenu *cur = _stack.lastObject;
    NSMutableArray<UIView *> *rows = [NSMutableArray array];
    CGFloat MW = MIN(W, 330);
    if (_stack.count > 1) [rows addObject:[self _rowTitle:[@"‹  " stringByAppendingString:cur.title ?: @""] icon:nil color:nil chevron:NO check:NO element:nil back:YES width:MW destructive:NO]];
    [self _addRowsFor:cur.children to:rows width:MW top:YES];

    _menuBox = [[UIView alloc] init];
    _menuBox.backgroundColor = [UIColor colorWithRed:0.17 green:0.17 blue:0.18 alpha:0.98];
    _menuBox.layer.cornerRadius = 14;
    _menuBox.clipsToBounds = YES;
    _scroll = [[UIScrollView alloc] init];
    _scroll.showsVerticalScrollIndicator = YES;
    CGFloat y = 0;
    for (UIView *r in rows) {
        CGRect f = r.frame;
        f.origin.y = y;
        r.frame = f;
        [_scroll addSubview:r];
        y += f.size.height;
    }
    CGFloat menuH = MIN(y, availH - (pvH ? pvH + 10 : 0));
    _scroll.contentSize = CGSizeMake(MW, y);
    _menuBox.frame = CGRectMake((W - MW) / 2, pvH ? pvH + 10 : 0, MW, menuH);
    _scroll.frame = _menuBox.bounds;
    [_menuBox addSubview:_scroll];
    [_card addSubview:_menuBox];

    CGFloat total = CGRectGetMaxY(_menuBox.frame);
    CGFloat top = safe.top + 12 + MAX(0, (availH - total) / 2);     // cả khung nằm giữa màn hình
    _card.frame = CGRectMake((self.bounds.size.width - W) / 2, top, W, total);
}

// mục menu → dòng; menu "inline" → nhóm có vạch ngăn
- (void)_addRowsFor:(NSArray<UIMenuElement *> *)els to:(NSMutableArray *)rows width:(CGFloat)MW top:(BOOL)top {
    for (UIMenuElement *e in els) {
        if ([e isKindOfClass:UIMenu.class]) {
            UIMenu *m = (UIMenu *)e;
            if (m.options & UIMenuOptionsDisplayInline) {
                if (!m.children.count) continue;
                if (rows.count && ![rows.lastObject isKindOfClass:MVIMSep.class]) [rows addObject:[self _sep:MW]];
                [self _addRowsFor:m.children to:rows width:MW top:NO];
                [rows addObject:[self _sep:MW]];
                continue;
            }
            [rows addObject:[self _rowTitle:m.title icon:m.image color:MVIMColor(m.title, NO) chevron:YES check:NO element:m back:NO width:MW destructive:NO]];
        } else if ([e isKindOfClass:UIAction.class]) {
            UIAction *a = (UIAction *)e;
            BOOL destr = (a.attributes & UIMenuElementAttributesDestructive) != 0;
            UIView *r = [self _rowTitle:a.title icon:a.image color:MVIMColor(a.title, destr) chevron:NO check:a.state == UIMenuElementStateOn element:a back:NO width:MW destructive:destr];
            if (a.attributes & UIMenuElementAttributesDisabled) { r.alpha = 0.4; r.userInteractionEnabled = NO; }
            [rows addObject:r];
        }
    }
    if (rows.count && [rows.lastObject isKindOfClass:MVIMSep.class] && top) [rows removeLastObject];
}

- (UIView *)_sep:(CGFloat)w {
    UIView *v = [[MVIMSep alloc] initWithFrame:CGRectMake(0, 0, w, 7)];
    v.backgroundColor = [UIColor colorWithWhite:0 alpha:0.35];
    return v;
}

- (UIView *)_rowTitle:(NSString *)title icon:(UIImage *)img color:(UIColor *)color chevron:(BOOL)chev check:(BOOL)check
              element:(UIMenuElement *)el back:(BOOL)back width:(CGFloat)MW destructive:(BOOL)destr {
    CGFloat h = 46;
    MVIMRow *r = [[MVIMRow alloc] initWithFrame:CGRectMake(0, 0, MW, h)];
    r.element = el;
    [r addTarget:self action:(back ? @selector(_back) : @selector(_rowTap:)) forControlEvents:UIControlEventTouchUpInside];
    CGFloat x = 12;
    NSString *rest = nil;
    NSString *emoji = back ? nil : MVIMLeadingEmoji(title, &rest);
    if (!back) {
        UIView *sq = [[UIView alloc] initWithFrame:CGRectMake(x, (h - 28) / 2, 28, 28)];
        sq.backgroundColor = color;
        sq.layer.cornerRadius = 7;
        sq.userInteractionEnabled = NO;
        if (img && !emoji) {
            UIImageView *iv = [[UIImageView alloc] initWithFrame:CGRectInset(sq.bounds, 6, 6)];
            iv.image = [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
            iv.tintColor = [color isEqual:UIColor.systemYellowColor] ? UIColor.blackColor : UIColor.whiteColor;
            iv.contentMode = UIViewContentModeScaleAspectFit;
            [sq addSubview:iv];
        } else {
            UILabel *e = [[UILabel alloc] initWithFrame:sq.bounds];
            e.text = emoji ?: @"•";
            e.textAlignment = NSTextAlignmentCenter;
            e.font = [UIFont systemFontOfSize:emoji ? 15 : 18 weight:UIFontWeightBold];
            e.textColor = UIColor.whiteColor;
            [sq addSubview:e];
            if (emoji) sq.backgroundColor = [color colorWithAlphaComponent:0.9];
        }
        [r addSubview:sq];
        x += 28 + 12;
    }
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(x, 0, MW - x - (chev || check ? 34 : 12), h)];
    l.text = emoji ? rest : title;
    l.font = back ? [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold] : [UIFont systemFontOfSize:16];
    l.textColor = destr ? UIColor.systemRedColor : (back ? UIColor.systemBlueColor : UIColor.whiteColor);
    l.adjustsFontSizeToFitWidth = YES;
    l.minimumScaleFactor = 0.75;
    l.userInteractionEnabled = NO;
    [r addSubview:l];
    if (chev || check) {
        UIImageView *ch = [[UIImageView alloc] initWithFrame:CGRectMake(MW - 28, (h - 16) / 2, 16, 16)];
        ch.image = [UIImage systemImageNamed:(check ? @"checkmark" : @"chevron.right")];
        ch.tintColor = check ? UIColor.systemGreenColor : [UIColor colorWithWhite:0.6 alpha:1];
        ch.contentMode = UIViewContentModeScaleAspectFit;
        [r addSubview:ch];
    }
    UIView *line = [[UIView alloc] initWithFrame:CGRectMake(back ? 0 : x, h - 0.5, MW, 0.5)];
    line.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
    line.userInteractionEnabled = NO;
    [r addSubview:line];
    return r;
}

- (void)_rowTap:(MVIMRow *)r {
    UIMenuElement *e = r.element;
    if ([e isKindOfClass:UIMenu.class]) {                 // menu con: mở tại chỗ
        [[UISelectionFeedbackGenerator new] selectionChanged];
        [_stack addObject:(UIMenu *)e];
        [self _rebuildAnimated];
        return;
    }
    UIAction *a = (UIAction *)e;
    [self _dismissThen:^{
        if (!a) return;
        if (@available(iOS 16.0, *)) {
            if ([a respondsToSelector:@selector(performWithSender:target:)]) { [a performWithSender:nil target:nil]; return; }
        }
        void (^h)(UIAction *) = nil;
        @try { h = [a valueForKey:@"handler"]; } @catch (id x) { h = nil; }
        if (h) h(a);
    }];
}

- (void)_back {
    if (_stack.count > 1) [_stack removeLastObject];
    [self _rebuildAnimated];
}

- (void)_rebuildAnimated {
    [UIView transitionWithView:self duration:0.18 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{ [self _build]; } completion:nil];
}

- (void)_bgTap { [self _dismissThen:nil]; }

- (void)_dismissThen:(void (^)(void))then {
    if (gMVItemMenu == self) gMVItemMenu = nil;
    self.userInteractionEnabled = NO;
    [UIView animateWithDuration:0.15 animations:^{
        self.alpha = 0;
        self->_card.transform = CGAffineTransformMakeScale(0.96, 0.96);
    } completion:^(BOOL f) {
        [self removeFromSuperview];
        if (then) dispatch_async(dispatch_get_main_queue(), then);
    }];
}

@end
