#import "MVCompactCard.h"
#import "MVCardCell.h"
#import "MVStore.h"
#import "MVShared.h"

// Nút nhìn nhỏ (28pt) nhưng vùng chạm rộng hơn cho dễ bấm
@interface MVHitButton : UIButton
@property (nonatomic) CGFloat hitOutset;
@end
@implementation MVHitButton
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)e {
    if (self.hidden || !self.enabled || self.alpha < 0.05) return NO;
    CGFloat o = self.hitOutset;
    return CGRectContainsPoint(CGRectInset(self.bounds, -o, -o), p);
}
@end

static UILabel *MVCCLabel(CGFloat size, UIFontWeight w) {
    UILabel *l = [UILabel new];
    l.font = [UIFont systemFontOfSize:size weight:w];
    return l;
}

// nút viền neon: nền tối pha màu, viền + biểu tượng cùng màu
static MVHitButton *MVCCIcon(NSString *sym) {
    MVHitButton *b = [MVHitButton buttonWithType:UIButtonTypeCustom];
    b.hitOutset = 6;
    b.layer.cornerRadius = 8;
    b.layer.cornerCurve = kCACornerCurveContinuous;
    b.layer.borderWidth = 1.5;
    [b setImage:[UIImage systemImageNamed:sym withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightBold]]
       forState:UIControlStateNormal];
    b.translatesAutoresizingMaskIntoConstraints = NO;
    [b.widthAnchor constraintEqualToConstant:28].active = YES;
    [b.heightAnchor constraintEqualToConstant:28].active = YES;
    return b;
}

static void MVCCTint(UIButton *b, UIColor *c) {
    b.tintColor = c;
    b.layer.borderColor = c.CGColor;
    b.backgroundColor = MVDeep(c);
    [b setTitleColor:c forState:UIControlStateNormal];
}

static MVHitButton *MVCCAct(void) {
    MVHitButton *b = [MVHitButton buttonWithType:UIButtonTypeCustom];
    b.hitOutset = 4;
    b.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    b.titleLabel.minimumScaleFactor = 0.75;
    b.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    b.contentEdgeInsets = UIEdgeInsetsMake(0, 4, 0, 4);
    b.layer.cornerRadius = 9;
    b.layer.cornerCurve = kCACornerCurveContinuous;
    b.layer.borderWidth = 1.5;
    b.translatesAutoresizingMaskIntoConstraints = NO;
    [b.heightAnchor constraintEqualToConstant:34].active = YES;
    return b;
}

#pragma mark - Ô ảnh trong lưới

@interface MVCCTile : UIView
@property (nonatomic, strong) UIImageView *image;
@property (nonatomic, strong) MVHitButton *tick, *zoom;
@end
@implementation MVCCTile
- (instancetype)init {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.layer.cornerRadius = 9;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.clipsToBounds = YES;
    self.backgroundColor = [UIColor colorWithWhite:0.16 alpha:1];
    _image = [UIImageView new];
    _image.contentMode = UIViewContentModeScaleAspectFill;
    _image.clipsToBounds = YES;
    _image.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_image];
    _tick = [MVHitButton buttonWithType:UIButtonTypeCustom];
    _tick.hitOutset = 10;
    _tick.layer.cornerRadius = 12;
    _tick.layer.borderWidth = 2;
    _tick.layer.borderColor = UIColor.whiteColor.CGColor;
    _tick.titleLabel.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightHeavy];
    _tick.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_tick];
    _zoom = [MVHitButton buttonWithType:UIButtonTypeCustom];
    _zoom.hitOutset = 6;
    _zoom.layer.cornerRadius = 7;
    _zoom.backgroundColor = [UIColor colorWithWhite:0 alpha:0.55];
    _zoom.tintColor = UIColor.whiteColor;
    [_zoom setImage:[UIImage systemImageNamed:@"arrow.up.left.and.arrow.down.right"
                           withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:10 weight:UIImageSymbolWeightBold]]
           forState:UIControlStateNormal];
    _zoom.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:_zoom];
    NSLayoutConstraint *h = [self.heightAnchor constraintEqualToConstant:74];
    h.priority = 999;
    [NSLayoutConstraint activateConstraints:@[
        h,
        [_image.topAnchor constraintEqualToAnchor:self.topAnchor], [_image.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [_image.leadingAnchor constraintEqualToAnchor:self.leadingAnchor], [_image.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [_tick.topAnchor constraintEqualToAnchor:self.topAnchor constant:4], [_tick.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-4],
        [_tick.widthAnchor constraintEqualToConstant:24], [_tick.heightAnchor constraintEqualToConstant:24],
        [_zoom.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:4], [_zoom.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-4],
        [_zoom.widthAnchor constraintEqualToConstant:24], [_zoom.heightAnchor constraintEqualToConstant:24],
    ]];
    return self;
}
@end

#pragma mark - Thẻ

@implementation MVCompactCard {
    UIView *_card, *_thumbBox, *_badge;
    UIImageView *_thumb, *_ph;
    UILabel *_title, *_spec, *_meta, *_price, *_pickLabel;
    MVHitButton *_countBtn, *_check, *_share, *_more, *_pickAll, *_collapse;
    UIStackView *_vstack, *_gridHead, *_grid, *_actions;
    NSArray<MVHitButton *> *_actBtns;
    NSString *_photoUID;
    NSInteger _mode;
    NSUInteger _n;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)rid {
    if (!(self = [super initWithStyle:style reuseIdentifier:rid])) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.selectionStyle = UITableViewCellSelectionStyleNone;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    UIView *cv = self.contentView;

    _card = [UIView new];
    _card.layer.cornerRadius = 14;
    _card.layer.cornerCurve = kCACornerCurveContinuous;
    _card.layer.borderWidth = 1;
    _card.translatesAutoresizingMaskIntoConstraints = NO;
    [cv addSubview:_card];

    // ảnh đại diện: chạm = chọn cả ảnh
    _thumbBox = [UIView new];
    _thumbBox.translatesAutoresizingMaskIntoConstraints = NO;
    _thumbBox.layer.cornerRadius = 10;
    _thumbBox.layer.cornerCurve = kCACornerCurveContinuous;
    _thumbBox.clipsToBounds = YES;
    _thumbBox.backgroundColor = [UIColor colorWithWhite:0.16 alpha:1];
    _thumb = [UIImageView new];
    _thumb.contentMode = UIViewContentModeScaleAspectFill;
    _thumb.clipsToBounds = YES;
    _thumb.translatesAutoresizingMaskIntoConstraints = NO;
    [_thumbBox addSubview:_thumb];
    _ph = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"text.alignleft"]];
    _ph.contentMode = UIViewContentModeCenter;
    _ph.translatesAutoresizingMaskIntoConstraints = NO;
    [_thumbBox addSubview:_ph];
    _badge = [UIView new];
    _badge.layer.cornerRadius = 11;
    _badge.layer.borderWidth = 2;
    _badge.layer.borderColor = UIColor.whiteColor.CGColor;
    _badge.translatesAutoresizingMaskIntoConstraints = NO;
    UIImageView *ck = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"checkmark"
        withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:10 weight:UIImageSymbolWeightHeavy]]];
    ck.tag = 7;
    ck.translatesAutoresizingMaskIntoConstraints = NO;
    [_badge addSubview:ck];
    [_thumbBox addSubview:_badge];
    [NSLayoutConstraint activateConstraints:@[
        [_thumbBox.widthAnchor constraintEqualToConstant:78],
        [_thumbBox.heightAnchor constraintEqualToConstant:78],
        [_thumb.topAnchor constraintEqualToAnchor:_thumbBox.topAnchor], [_thumb.bottomAnchor constraintEqualToAnchor:_thumbBox.bottomAnchor],
        [_thumb.leadingAnchor constraintEqualToAnchor:_thumbBox.leadingAnchor], [_thumb.trailingAnchor constraintEqualToAnchor:_thumbBox.trailingAnchor],
        [_ph.centerXAnchor constraintEqualToAnchor:_thumbBox.centerXAnchor], [_ph.centerYAnchor constraintEqualToAnchor:_thumbBox.centerYAnchor],
        [_badge.topAnchor constraintEqualToAnchor:_thumbBox.topAnchor constant:5], [_badge.leadingAnchor constraintEqualToAnchor:_thumbBox.leadingAnchor constant:5],
        [_badge.widthAnchor constraintEqualToConstant:22], [_badge.heightAnchor constraintEqualToConstant:22],
        [ck.centerXAnchor constraintEqualToAnchor:_badge.centerXAnchor], [ck.centerYAnchor constraintEqualToAnchor:_badge.centerYAnchor],
    ]];
    [_thumbBox addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_thumbTapped)]];

    _title = MVCCLabel(14, UIFontWeightBold);
    _title.numberOfLines = 2;
    _spec = MVCCLabel(12, UIFontWeightRegular);
    _spec.lineBreakMode = NSLineBreakByTruncatingTail;

    // 🖼 n ▾ · giá · #số · giờ · ✓ · chia sẻ · ···
    _countBtn = [MVHitButton buttonWithType:UIButtonTypeCustom];
    _countBtn.hitOutset = 6;
    _countBtn.layer.cornerRadius = 7;
    _countBtn.layer.borderWidth = 1;
    _countBtn.titleLabel.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightBold];
    _countBtn.contentEdgeInsets = UIEdgeInsetsMake(0, 6, 0, 7);
    _countBtn.titleEdgeInsets = UIEdgeInsetsMake(0, 3, 0, -3);
    _countBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [_countBtn.heightAnchor constraintEqualToConstant:24].active = YES;
    [_countBtn setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [_countBtn addTarget:self action:@selector(_countTapped) forControlEvents:UIControlEventTouchUpInside];
    _price = MVCCLabel(11, UIFontWeightHeavy);
    _price.textAlignment = NSTextAlignmentCenter;
    _price.layer.cornerRadius = 7;
    _price.layer.borderWidth = 1;
    _price.clipsToBounds = YES;
    _price.translatesAutoresizingMaskIntoConstraints = NO;
    [_price.heightAnchor constraintEqualToConstant:24].active = YES;
    [_price setContentCompressionResistancePriority:UILayoutPriorityRequired - 1 forAxis:UILayoutConstraintAxisHorizontal];
    _meta = [UILabel new];
    _meta.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightMedium];
    _meta.lineBreakMode = NSLineBreakByTruncatingTail;
    [_meta setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [_meta setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisHorizontal];
    _check = MVCCIcon(@"checkmark");
    [_check addTarget:self action:@selector(_checkTapped) forControlEvents:UIControlEventTouchUpInside];
    _share = MVCCIcon(@"square.and.arrow.up");
    [_share addTarget:self action:@selector(_shareTapped) forControlEvents:UIControlEventTouchUpInside];
    _more = MVCCIcon(@"ellipsis");
    _more.showsMenuAsPrimaryAction = YES;
    UIStackView *metaRow = [[UIStackView alloc] initWithArrangedSubviews:@[ _countBtn, _price, _meta, _check, _share, _more ]];
    metaRow.spacing = 5;
    metaRow.alignment = UIStackViewAlignmentCenter;

    UIStackView *right = [[UIStackView alloc] initWithArrangedSubviews:@[ _title, _spec, metaRow ]];
    right.axis = UILayoutConstraintAxisVertical;
    right.spacing = 3;
    [right setCustomSpacing:6 afterView:_spec];
    UIStackView *top = [[UIStackView alloc] initWithArrangedSubviews:@[ _thumbBox, right ]];
    top.spacing = 10;
    top.alignment = UIStackViewAlignmentTop;

    // lưới ảnh: "Đã chọn k/n ảnh" · Chọn tất cả · Thu gọn
    _pickLabel = MVCCLabel(12, UIFontWeightBold);
    _pickAll = [MVHitButton buttonWithType:UIButtonTypeCustom];
    _pickAll.hitOutset = 6;
    _pickAll.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    _pickAll.contentEdgeInsets = UIEdgeInsetsMake(4, 10, 4, 10);
    _pickAll.layer.cornerRadius = 8;
    _pickAll.layer.borderWidth = 1.5;
    [_pickAll addTarget:self action:@selector(_pickAllTapped) forControlEvents:UIControlEventTouchUpInside];
    _collapse = [MVHitButton buttonWithType:UIButtonTypeCustom];
    _collapse.hitOutset = 6;
    _collapse.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    [_collapse setTitle:@"Thu gọn" forState:UIControlStateNormal];
    _collapse.contentEdgeInsets = UIEdgeInsetsMake(4, 8, 4, 4);
    [_collapse addTarget:self action:@selector(_countTapped) forControlEvents:UIControlEventTouchUpInside];
    UIView *sp = [UIView new];
    [sp setContentHuggingPriority:1 forAxis:UILayoutConstraintAxisHorizontal];
    _gridHead = [[UIStackView alloc] initWithArrangedSubviews:@[ _pickLabel, sp, _pickAll, _collapse ]];
    _gridHead.alignment = UIStackViewAlignmentCenter;
    _gridHead.spacing = 6;
    _grid = [UIStackView new];
    _grid.axis = UILayoutConstraintAxisVertical;
    _grid.spacing = 6;

    // hàng nút cho ảnh
    NSMutableArray *acts = [NSMutableArray array];
    for (NSInteger k = 0; k < 4; k++) {
        MVHitButton *b = MVCCAct();
        b.tag = k;
        [b addTarget:self action:@selector(_actTapped:) forControlEvents:UIControlEventTouchUpInside];
        [acts addObject:b];
    }
    _actBtns = acts;
    _actions = [[UIStackView alloc] initWithArrangedSubviews:acts];
    _actions.distribution = UIStackViewDistributionFillEqually;
    _actions.spacing = 6;

    _vstack = [[UIStackView alloc] initWithArrangedSubviews:@[ top, _gridHead, _grid, _actions ]];
    _vstack.axis = UILayoutConstraintAxisVertical;
    _vstack.spacing = 9;
    _vstack.translatesAutoresizingMaskIntoConstraints = NO;
    [_card addSubview:_vstack];

    NSLayoutConstraint *bottom = [_card.bottomAnchor constraintEqualToAnchor:cv.bottomAnchor constant:-4];
    bottom.priority = 999;
    [NSLayoutConstraint activateConstraints:@[
        [_card.topAnchor constraintEqualToAnchor:cv.topAnchor constant:4], bottom,
        [_card.leadingAnchor constraintEqualToAnchor:cv.leadingAnchor constant:6],
        [_card.trailingAnchor constraintEqualToAnchor:cv.trailingAnchor constant:-6],
        [_vstack.topAnchor constraintEqualToAnchor:_card.topAnchor constant:9],
        [_vstack.bottomAnchor constraintEqualToAnchor:_card.bottomAnchor constant:-9],
        [_vstack.leadingAnchor constraintEqualToAnchor:_card.leadingAnchor constant:9],
        [_vstack.trailingAnchor constraintEqualToAnchor:_card.trailingAnchor constant:-9],
    ]];
    return self;
}

#pragma mark Actions

- (void)_thumbTapped { if (self.onThumb) self.onThumb(); }
- (void)_countTapped { if (self.onCount) self.onCount(); }
- (void)_pickAllTapped { if (self.onPickAll) self.onPickAll(); }
- (void)_checkTapped { if (self.onCheck) self.onCheck(); }
- (void)_shareTapped { if (self.onShare) self.onShare(_share); }
- (void)_actTapped:(UIButton *)b { if (self.onAction) self.onAction((MVCompactAction)b.tag, b); }
- (void)_tickTapped:(UIButton *)b { if (self.onTick) self.onTick(b.tag); }
- (void)_zoomTapped:(UIButton *)b { if (self.onZoom) self.onZoom(b.tag); }

- (void)setHighlighted:(BOOL)h animated:(BOOL)a {
    [super setHighlighted:h animated:a];
    _card.alpha = h ? 0.8 : 1;
}

- (void)prepareForReuse {
    [super prepareForReuse];
    _thumb.image = nil;
    self.onThumb = nil; self.onCount = nil; self.onTick = nil; self.onZoom = nil; self.onPickAll = nil;
    self.onAction = nil; self.onCheck = nil; self.onShare = nil; self.moreMenu = nil;
}

- (void)setCheckState:(NSInteger)state order:(NSInteger)order {
    _check.hidden = state == 0;
    BOOL on = state == 2;
    UIColor *c = MVColorIconCheck;
    _check.layer.borderColor = c.CGColor;
    _check.backgroundColor = on ? c : MVDeep(c);
    _check.tintColor = on ? UIColor.blackColor : c;
    if (on && order > 0) {
        [_check setImage:nil forState:UIControlStateNormal];
        [_check setTitle:[NSString stringWithFormat:@"%ld", (long)order] forState:UIControlStateNormal];
        [_check setTitleColor:UIColor.blackColor forState:UIControlStateNormal];
        _check.titleLabel.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightHeavy];
    } else {
        [_check setTitle:nil forState:UIControlStateNormal];
        [_check setImage:[UIImage systemImageNamed:@"checkmark" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:12 weight:UIImageSymbolWeightBold]]
                forState:UIControlStateNormal];
    }
}

#pragma mark Ảnh

// ảnh k của tin: ảnh nhỏ có sẵn (trong app chỉ 4 ảnh đầu), không có thì ảnh lớn SpringBoard gửi sang
- (void)_load:(MVItem *)item index:(NSUInteger)k into:(UIImageView *)iv side:(CGFloat)side {
    if (!item) return;
    NSString *key = [NSString stringWithFormat:@"%@#%lu#%.0f", item.uid, (unsigned long)k, side];
    UIImage *hit = [MVCardCell cachedThumbForKey:key];
    if (hit) { iv.image = hit; return; }
    NSString *want = item.uid;
    __weak typeof(self) ws = self;
    __weak UIImageView *wiv = iv;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        UIImage *full = k == 0 ? item.image : [item imageAtIndex:k];
        if (!full) full = [[MVStore shared] fullImageForItem:item index:k];
        if (!full) return;
        UIImage *thumb = full;
        if (@available(iOS 15.0, *)) {
            CGFloat px = side * UIScreen.mainScreen.scale;
            CGSize s = CGSizeMake(full.size.width * full.scale, full.size.height * full.scale);
            CGFloat r = MIN(1, MAX(px / MAX(s.width, 1), px / MAX(s.height, 1)));
            thumb = [full imageByPreparingThumbnailOfSize:CGSizeMake(s.width * r, s.height * r)] ?: full;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [MVCardCell cacheThumb:thumb forKey:key];
            __strong typeof(ws) s = ws;
            if (s && [s->_photoUID isEqualToString:want]) wiv.image = thumb;
        });
    });
}

- (void)_buildGridFor:(MVItem *)photos picked:(NSArray<NSNumber *> *)picked {
    for (UIView *v in _grid.arrangedSubviews) { [_grid removeArrangedSubview:v]; [v removeFromSuperview]; }
    UIColor *acc = MVColorAccent, *accText = MVColorAccentText;
    UIStackView *row = nil;
    for (NSUInteger k = 0; k < _n; k++) {
        if (k % 4 == 0) {
            row = [UIStackView new];
            row.distribution = UIStackViewDistributionFillEqually;
            row.spacing = 6;
            [_grid addArrangedSubview:row];
        }
        MVCCTile *t = [MVCCTile new];
        NSUInteger at = [picked indexOfObject:@(k)];
        BOOL on = at != NSNotFound;
        t.layer.borderWidth = on ? 3 : 0;
        t.layer.borderColor = acc.CGColor;
        t.tick.tag = (NSInteger)k;
        t.tick.backgroundColor = on ? acc : [UIColor colorWithWhite:0 alpha:0.35];
        [t.tick setTitle:(on ? [NSString stringWithFormat:@"%lu", (unsigned long)at + 1] : nil) forState:UIControlStateNormal];
        [t.tick setTitleColor:accText forState:UIControlStateNormal];
        [t.tick addTarget:self action:@selector(_tickTapped:) forControlEvents:UIControlEventTouchUpInside];
        t.zoom.tag = (NSInteger)k;
        [t.zoom addTarget:self action:@selector(_zoomTapped:) forControlEvents:UIControlEventTouchUpInside];
        [self _load:photos index:k into:t.image side:90];
        [row addArrangedSubview:t];
    }
    // hàng cuối thiếu ô: thêm ô trống cho các ô cùng cỡ
    if (_n % 4) for (NSUInteger k = _n % 4; k < 4; k++) {
        UIView *pad = [UIView new];
        [row addArrangedSubview:pad];
    }
}

#pragma mark Configure

- (void)_styleAct:(MVHitButton *)b title:(NSString *)title color:(UIColor *)c filled:(BOOL)filled enabled:(BOOL)en {
    [b setTitle:title forState:UIControlStateNormal];
    b.layer.borderColor = (filled ? [UIColor colorWithWhite:1 alpha:0.85] : c).CGColor;
    b.backgroundColor = filled ? c : MVDeep(c);
    [b setTitleColor:(filled ? UIColor.whiteColor : c) forState:UIControlStateNormal];
    b.enabled = en;
    b.alpha = en ? 1 : 0.4;
}

- (void)configureText:(MVItem *)text photos:(MVItem *)photos number:(NSInteger)number
               folder:(NSString *)folderName mode:(NSInteger)mode picked:(NSArray<NSNumber *> *)picked {
    MVItem *main = text ?: photos;
    _photoUID = photos.uid;
    _n = photos.imageCount;
    if (!_n) mode = 0;
    _mode = mode;
    picked = picked ?: @[];
    UIColor *acc = MVColorAccent, *accText = MVColorAccentText, *txt = MVColorText, *sub = MVColorSubText;

    // khung thẻ: đang chọn ảnh thì nền ánh màu chọn
    _card.backgroundColor = mode ? MVDeep(acc) : MVColorItemCard;
    _card.layer.borderColor = (mode ? acc : MVColorCardBorder).CGColor;
    _card.layer.borderWidth = mode ? 1.5 : 1;

    // ảnh đại diện
    _thumb.hidden = _n == 0;
    _ph.hidden = _n > 0;
    _ph.tintColor = sub;
    if (_n) [self _load:photos index:0 into:_thumb side:78];
    BOOL allOn = mode == 1 || (mode == 2 && picked.count == _n);
    _badge.hidden = !allOn;
    _badge.backgroundColor = acc;
    [_badge viewWithTag:7].tintColor = accText;
    _thumbBox.layer.borderWidth = mode == 1 ? 3 : 0;
    _thumbBox.layer.borderColor = acc.CGColor;

    // tiêu đề · thông số · giá
    NSString *title = [MVCardCell cardTitleForItem:text];
    if (!title.length) title = _n ? [NSString stringWithFormat:@"%lu ảnh", (unsigned long)_n] : @"(trống)";
    _title.text = title;
    _title.textColor = text.type == MVItemTypeURL ? UIColor.linkColor : txt;
    NSMutableArray *specs = [[MVCardCell cardSpecsForText:text.text] mutableCopy];
    NSString *price = nil;
    for (NSString *s in specs) if ([s hasSuffix:@"tr"]) { price = s; break; }
    if (price) [specs removeObject:price];
    NSString *specLine = [specs componentsJoinedByString:@" · "];
    if (!specLine.length) {
        if (text.note.length) specLine = [@"📝 " stringByAppendingString:text.note];
        else if (!text && _n) specLine = @"Chưa có tin chữ đi kèm";
        else {
            NSArray *lines = [text.text componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet];
            specLine = lines.count > 1 ? [lines[1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] : @"";
        }
    }
    _spec.text = specLine;
    _spec.textColor = sub;
    _spec.hidden = specLine.length == 0;
    _price.hidden = price.length == 0;
    _price.text = price.length ? [NSString stringWithFormat:@"  %@  ", price] : nil;
    UIColor *pc = MVColorIconCheck;
    _price.textColor = pc;
    _price.backgroundColor = MVDeep(pc);
    _price.layer.borderColor = pc.CGColor;

    // 🖼 n ▾
    _countBtn.hidden = _n == 0;
    [_countBtn setTitle:[NSString stringWithFormat:@"%lu %@", (unsigned long)_n, mode == 2 ? @"▴" : @"▾"] forState:UIControlStateNormal];
    [_countBtn setImage:[UIImage systemImageNamed:@"photo.on.rectangle" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:10 weight:UIImageSymbolWeightBold]]
               forState:UIControlStateNormal];
    _countBtn.semanticContentAttribute = UISemanticContentAttributeForceLeftToRight;
    BOOL open = mode == 2;
    UIColor *cc = open ? accText : txt;
    _countBtn.backgroundColor = open ? acc : [UIColor colorWithWhite:0.10 alpha:1];
    _countBtn.layer.borderColor = (open ? UIColor.whiteColor : [UIColor colorWithWhite:0.28 alpha:1]).CGColor;
    _countBtn.tintColor = cc;
    [_countBtn setTitleColor:cc forState:UIControlStateNormal];
    _countBtn.accessibilityLabel = [NSString stringWithFormat:@"%lu ảnh, %@", (unsigned long)_n, open ? @"thu gọn" : @"chọn từng ảnh"];

    // #số · giờ
    static NSDateFormatter *df;
    if (!df) { df = [NSDateFormatter new]; df.dateFormat = @"HH:mm"; }
    NSMutableArray *bits = [NSMutableArray array];
    if (number > 0) [bits addObject:[NSString stringWithFormat:@"#%ld", (long)number]];
    if (folderName.length) [bits addObject:folderName];
    if (main.date) [bits addObject:[df stringFromDate:main.date]];
    _meta.text = [bits componentsJoinedByString:@" · "];
    _meta.textColor = sub;

    // ✓ · chia sẻ · ··· (ẩn khi đang thao tác ảnh)
    MVCCTint(_share, MVColorIconShare);
    MVCCTint(_more, [UIColor colorWithWhite:0.72 alpha:1]);
    _more.layer.borderColor = [UIColor colorWithWhite:0.30 alpha:1].CGColor;
    _share.hidden = mode != 0 || !(_n || text.text.length);
    __weak typeof(self) ws = self;
    if (@available(iOS 14.0, *)) {
        _more.menu = [UIMenu menuWithTitle:@"" children:@[[UIDeferredMenuElement elementWithProvider:^(void (^done)(NSArray<UIMenuElement *> *)) {
            UIMenu *m = ws.moreMenu ? ws.moreMenu() : nil;
            done(m.children ?: @[]);
        }]]];
    }
    _more.hidden = mode != 0;
    if (mode != 0) _check.hidden = YES;

    // lưới ảnh
    _gridHead.hidden = !open;
    _grid.hidden = !open;
    if (open) {
        _pickLabel.text = [NSString stringWithFormat:@"Đã chọn %lu/%lu ảnh", (unsigned long)picked.count, (unsigned long)_n];
        _pickLabel.textColor = acc;
        BOOL all = picked.count == _n;
        [_pickAll setTitle:(all ? @"Bỏ chọn" : @"Chọn tất cả") forState:UIControlStateNormal];
        [_pickAll setTitleColor:acc forState:UIControlStateNormal];
        _pickAll.layer.borderColor = acc.CGColor;
        _pickAll.backgroundColor = MVDeep(acc);
        [_collapse setTitleColor:sub forState:UIControlStateNormal];
        [self _buildGridFor:photos picked:picked];
    } else {
        for (UIView *v in _grid.arrangedSubviews) { [_grid removeArrangedSubview:v]; [v removeFromSuperview]; }
    }

    // hàng nút cho ảnh
    _actions.hidden = mode == 0;
    if (mode == 1) {
        [self _styleAct:_actBtns[0] title:[NSString stringWithFormat:@"Dán %lu ảnh", (unsigned long)_n] color:MVColorBtnDone filled:YES enabled:YES];
        [self _styleAct:_actBtns[1] title:@"Chia sẻ" color:MVColorIconShare filled:NO enabled:YES];
        [self _styleAct:_actBtns[2] title:@"Đóng dấu" color:MVColorIconStamp filled:NO enabled:YES];
        [self _styleAct:_actBtns[3] title:@"Chọn ảnh…" color:[UIColor colorWithWhite:0.78 alpha:1] filled:NO enabled:YES];
    } else if (mode == 2) {
        NSUInteger k = picked.count;
        [self _styleAct:_actBtns[0] title:[NSString stringWithFormat:@"Dán %lu ảnh", (unsigned long)k] color:MVColorBtnDone filled:YES enabled:k > 0];
        [self _styleAct:_actBtns[1] title:[NSString stringWithFormat:@"Chia sẻ %lu", (unsigned long)k] color:MVColorIconShare filled:NO enabled:k > 0];
        [self _styleAct:_actBtns[2] title:@"Đóng dấu" color:MVColorIconStamp filled:NO enabled:YES];
        [self _styleAct:_actBtns[3] title:[NSString stringWithFormat:@"Xoá %lu", (unsigned long)k] color:MVColorIconDelete filled:NO
                enabled:(k > 0 && k < _n)];   // luôn giữ lại ít nhất 1 ảnh
    }
}
@end
